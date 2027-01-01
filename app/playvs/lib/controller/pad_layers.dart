// Spec 0018 (revisão 2): camadas de pad do Palco. O botão PAD abre a lista das bibliotecas de pads; cada
// uma ligada vira uma camada do motor (até [kPadLayers]), no tom da música atual (com a transposição),
// com a música tocando ou parada. A escolha fica salva na música (Song.padLayers) e volta ao
// selecionar a música; trocar de música ou de tom faz crossfade/fade. Nada aqui roda no callback.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../model/app_data.dart' show Song;
import '../model/pad_click.dart';
import 'show_controller.dart';

/// Uma biblioteca de pads que o usuário carregou: conjunto por tom ou pad único.
class PadLibrary {
  PadLibrary(this.id, this.label, {this.keys, this.downloading = false, this.pendingKeys = const {}});
  final String id; // 'set:Nome' ou o caminho do pad único
  final String label;

  /// Tons que o conjunto tem; nulo = pad único (vale em qualquer tom).
  final Set<String>? keys;

  /// Ainda nenhum tom chegou da nuvem: o conjunto aparece como "baixando".
  final bool downloading;

  /// Tons deste conjunto que ainda estão baixando.
  final Set<String> pendingKeys;
}

class PadLayers extends ChangeNotifier {
  PadLayers(this.c) {
    c.addListener(_onController);
    c.padSync.addListener(_onDownload);
  }
  final ShowController c;

  int _lastPending = 0;

  /// Chegou pad da nuvem: se a música pedia um que faltava, liga agora.
  void _onDownload() {
    final n = c.padSync.pending.length;
    final changed = n != _lastPending;
    _lastPending = n;
    if (changed || !c.padSync.running) {
      notifyListeners();
      if (chosen.isNotEmpty) sync();
    }
  }

  static const int fadeMs = 1500;
  static const int xfadeMs = 1500;

  /// Mensagem do último problema (sem o tom, camada demais...); nula se está tudo certo.
  String? note;

  // Estado do motor por camada: biblioteca e arquivo carregados, ligada ou não.
  final List<String?> _slotId = List.filled(kPadLayers, null);
  final List<String?> _slotFile = List.filled(kPadLayers, null);
  final List<bool> _slotOn = List.filled(kPadLayers, false);
  final List<double> _slotGain = List.filled(kPadLayers, 0);
  String _sig = '';
  bool _again = false;

  /// Bibliotecas disponíveis agora.
  List<PadLibrary> libraries() {
    final dir = c.store.dir;
    final setRe = RegExp(r' \[[A-G][#b]?\]$');
    final sets = listPadSets(dir);
    final sync = c.padSync;
    return [
      for (final e in sets.entries) PadLibrary('set:${e.key}', e.key, keys: e.value, pendingKeys: sync.pendingKeysOf(e.key)),
      // Conjunto que ainda não tem nenhum tom no aparelho, mas está baixando da nuvem.
      for (final n in sync.pendingSets)
        if (!sets.containsKey(n)) PadLibrary('set:$n', n, keys: const {}, downloading: true, pendingKeys: sync.pendingKeysOf(n)),
      for (final x in listUserPads(dir))
        if (!setRe.hasMatch(x.name)) PadLibrary(x.path, x.name),
    ];
  }

  Song? get song => c.currentSong;

  /// Camadas escolhidas na música atual.
  List<String> get chosen => song?.padLayers ?? const [];

  bool isOn(String id) => chosen.contains(id);

  /// Alguma camada ligada na música atual.
  bool get anyOn => chosen.isNotEmpty;

  /// Tom da música no dia (índice em [kKeys], menor); nulo se a música não tem tom.
  (int, bool)? get songKey {
    final i = c.currentIndex;
    return parseSongKey(c.dayKey(i) ?? (song == null ? null : c.keyOf(song!)));
  }

  /// Liga ou desliga a biblioteca [id] na música atual.
  Future<void> toggle(String id) async {
    final s = song;
    if (s == null) return;
    note = null;
    if (s.padLayers.contains(id)) {
      s.padLayers.remove(id);
    } else {
      if (s.padLayers.length >= kPadLayers) {
        note = 'No máximo $kPadLayers pads ao mesmo tempo.';
        notifyListeners();
        return;
      }
      s.padLayers.add(id);
    }
    c.save();
    notifyListeners();
    await sync();
  }

  /// Desliga todas as camadas da música atual (com o fade de sempre) e guarda a escolha vazia.
  Future<void> turnAllOff() async {
    final s = song;
    if (s == null || s.padLayers.isEmpty) return;
    note = null;
    s.padLayers.clear();
    c.save();
    notifyListeners();
    await sync();
  }

  /// Ganho (dB) da camada [id] na música atual; salvo na mix da música.
  double gainOf(String id) => song?.mix['pad:$id']?.gainDb ?? 0;

  Future<void> setGain(String id, double db) async {
    final s = song;
    if (s == null) return;
    s.mixOf('pad:$id').gainDb = db;
    c.saveSoon();
    notifyListeners();
    await sync();
  }

  /// Liga a escuta do controlador (uma vez, na criação dele).
  void start() => _onController();

  void _onController() {
    final s = song;
    final k = songKey;
    final sig = '${c.status.open}|${s?.id}|${s?.padLayers.join(',')}|${k?.$1}${k?.$2}';
    if (sig == _sig) return;
    _sig = sig;
    sync();
  }

  /// Leva o motor ao que a música atual pede: carrega o loop do tom, liga as camadas escolhidas e
  /// desliga (com fade) as outras. Uma de cada vez; pedidos que chegam no meio rodam depois.
  Future<void> sync() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _loop();
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        await _syncOnce();
      } while (_again && !_disposed);
    } finally {
      _running = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void>? _running;
  bool _disposed = false;

  Future<void> _syncOnce() async {
    if (!c.status.open) return;
    final s = song;
    final want = [...?s?.padLayers];
    final key = songKey;
    final libs = {for (final l in libraries()) l.id: l};
    final dir = c.store.dir;
    String? problem;

    // Camadas que saíram: desliga com fade.
    for (var i = 0; i < kPadLayers; i++) {
      final id = _slotId[i];
      if (id != null && _slotOn[i] && !want.contains(id)) {
        await c.engine.padSet(i, false, fadeMs: fadeMs);
        _slotOn[i] = false;
      }
    }
    for (final id in want) {
      final lib = libs[id];
      if (lib == null) {
        problem = 'O pad "$id" não está mais carregado.';
        continue;
      }
      String? file;
      if (id.startsWith('set:')) {
        if (key == null) {
          problem = 'A música não tem tom: não sei qual pad do conjunto "${lib.label}" tocar.';
          continue;
        }
        file = padFileForSet(dir, id.substring(4), key.$1);
        if (file == null) {
          problem = lib.pendingKeys.contains(kKeys[key.$1]) || lib.downloading
              ? 'O pad "${lib.label}" ainda está baixando da nuvem; liga sozinho quando chegar.'
              : 'O conjunto "${lib.label}" não tem o tom ${kKeys[key.$1]}.';
          continue;
        }
      } else {
        file = id;
      }
      var slot = _slotId.indexOf(id);
      if (slot < 0) slot = _slotId.indexOf(null);
      if (slot < 0) slot = _slotOn.indexOf(false); // reaproveita uma camada desligada
      if (slot < 0) {
        problem = 'No máximo $kPadLayers pads ao mesmo tempo.';
        continue;
      }
      if (_slotFile[slot] != file) {
        final r = await c.engine.padLoad(slot, file, fadeMs: _slotOn[slot] && _slotId[slot] == id ? xfadeMs : 0);
        if (!r.ok) {
          problem = 'Não consegui carregar o pad "${lib.label}": ${r.error}';
          continue;
        }
        _slotFile[slot] = file;
        _slotId[slot] = id;
      }
      final db = s!.mix['pad:$id']?.mute == true ? -120.0 : gainOf(id);
      if (_slotGain[slot] != db) {
        await c.engine.padSetGain(slot, db);
        _slotGain[slot] = db;
      }
      if (!_slotOn[slot]) {
        final r = await c.engine.padSet(slot, true, fadeMs: fadeMs);
        if (r.ok) _slotOn[slot] = true;
      }
    }
    note = problem;
  }

  @override
  void dispose() {
    _disposed = true;
    c.removeListener(_onController);
    c.padSync.removeListener(_onDownload);
    super.dispose();
  }
}
