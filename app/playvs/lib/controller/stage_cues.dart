// Controles de show do Palco: loop de seção, pular para uma seção ou para o Final, segurar
// numa seção (vamp), seguir e pausa com fade. A conta é toda em quadros da música (48 kHz) com a
// cifra da música; quem faz o pulo, sem corte e na amostra exata, é o motor (pv_engine_set_jump).
// Nada aqui roda no callback de áudio.
import 'dart:async';
import 'dart:ui' show VoidCallback;

import '../engine/engine.dart';
import '../model/chord_chart.dart';
import 'show_controller.dart';

/// O que o botão de loop está fazendo.
enum CueMode {
  /// Nada: a música anda sozinha.
  off,

  /// Repete a seção uma vez e segue.
  once,

  /// Repete a seção sem parar, até sair.
  loop,

  /// Segura a seção (vamp) até o sinal do líder.
  hold,
}

/// Uma seção da música no tempo, em quadros a 48 kHz. [name] sem o "(2)" das repetições.
class CueSection {
  CueSection(this.name, this.startFrame, this.endFrame);
  final String name;
  final int startFrame;
  final int endFrame;
}

class StageCues {
  StageCues(this.c,
      {required this.onChanged, this.doubleTap = const Duration(milliseconds: 350), this.fadeMs = 1500});

  final ShowController c;

  /// Avisa a tela (o ShowController repassa para os ouvintes dele).
  final VoidCallback onChanged;

  /// Janela para o segundo toque do botão de loop.
  final Duration doubleTap;

  /// Duração da pausa com fade.
  final int fadeMs;

  /// Folga mínima entre agora e o ponto do pulo: o comando passa pela ponte, pela linha do
  /// cliente e pelo buffer do aparelho, e o disco ainda tem de preparar o áudio de destino.
  static const double leadSeconds = 0.35;

  CueMode mode = CueMode.off;

  /// Seção em loop ou segurada.
  String? modeSection;

  /// Voltas já feitas no loop ou no vamp.
  int laps = 0;

  /// Seção para a qual a troca está marcada, esperando o fim do compasso.
  String? pendingTarget;

  /// Primeiro toque do loop dado; esperando ver se vem o segundo.
  bool loopPending = false;

  /// Pausa com fade em andamento.
  bool fading = false;

  Timer? _tapTimer;
  bool _kindOnce = false;

  bool get active => mode != CueMode.off || pendingTarget != null;

  // ------------------------------------------------------------ seções no tempo

  /// Seções da música atual, na ordem em que tocam (repetições contam como seções separadas).
  List<CueSection> timeline() {
    final song = c.currentSong;
    if (song == null) return const [];
    final chart = c.chartFor(song);
    if (chart == null) return const [];
    final last = song.frames > 0 ? song.frames : null;
    final out = <CueSection>[];
    for (final s in chart.timeline().sections) {
      var start = _frame(chart, s.startBeat);
      var end = _frame(chart, s.endBeat);
      if (last != null) {
        if (start >= last) continue;
        end = end.clamp(start + 1, last);
      }
      if (end <= start) continue;
      out.add(CueSection(s.name.replaceFirst(RegExp(r'\s\(\d+\)$'), ''), start, end));
    }
    return out;
  }

  /// Nomes das seções, sem repetir, na ordem em que aparecem.
  List<String> get names {
    final seen = <String>{};
    return [
      for (final s in timeline())
        if (seen.add(s.name)) s.name,
    ];
  }

  static int _frame(ChordChart chart, double beat) => (chart.beatToSeconds(beat) * ShowController.rate).round();

  CueSection? sectionAtFrame(int frame, [List<CueSection>? t]) {
    for (final s in t ?? timeline()) {
      if (frame >= s.startFrame && frame < s.endFrame) return s;
    }
    return null;
  }

  /// Nome da seção que toca agora.
  String? get currentName => sectionAtFrame((c.positionSeconds() * ShowController.rate).round())?.name;

  /// A seção do Final: a última com nome de final, senão a última da música.
  CueSection? finalSection([List<CueSection>? t]) {
    final list = t ?? timeline();
    if (list.isEmpty) return null;
    final re = RegExp(r'^(final|fim|outro|coda|encerramento)\b', caseSensitive: false);
    for (final s in list.reversed) {
      if (re.hasMatch(s.name.trim())) return s;
    }
    return list.last;
  }

  bool get available => c.isPlaying && c.status.transport == Transport.playing && timeline().isNotEmpty;

  // ------------------------------------------------------------ pular para uma seção

  /// Frame do começo do próximo compasso que dá tempo de preparar.
  int? _nextBarFrame() {
    final song = c.currentSong;
    final chart = song == null ? null : c.chartFor(song);
    if (chart == null) return null;
    final beat = chart.secondsToBeat(c.positionSeconds() + leadSeconds);
    final bar = (beat / chart.beatsPerBar).ceil();
    return _frame(chart, (bar < 0 ? 0 : bar) * chart.beatsPerBar.toDouble());
  }

  /// Troca para a seção [name] no fim do compasso. Com a seção repetida na música, vai para a
  /// próxima que ainda não tocou; se não há, para a primeira.
  Future<void> jumpTo(String name) async {
    final t = timeline();
    final from = _nextBarFrame();
    if (!available || from == null) return;
    final fromFrame = from;
    final matches = [for (final s in t) if (s.name == name) s];
    if (matches.isEmpty) return;
    final target = matches.firstWhere((s) => s.startFrame >= fromFrame, orElse: () => matches.first);
    await _jump(target, fromFrame);
  }

  /// Troca para o Final no fim do compasso.
  Future<void> jumpToFinal() async {
    final t = timeline();
    final from = _nextBarFrame();
    final f = finalSection(t);
    if (!available || from == null || f == null) return;
    await _jump(f, from);
  }

  Future<void> _jump(CueSection target, int fromFrame) async {
    _cancelTap();
    final song = c.currentSong;
    if (song != null && song.frames > 0 && fromFrame >= song.frames) return;
    if (fromFrame == target.startFrame) {
      // O compasso que vem já é o começo da seção: o pulo seria para o mesmo lugar.
      await _clearEngine();
      mode = CueMode.off;
      modeSection = null;
      pendingTarget = null;
      onChanged();
      return;
    }
    final r = await c.engine.setJump(fromFrame, target.startFrame);
    if (!r.ok) {
      _fail('A troca para ${target.name} não foi aceita: ${r.error}');
      return;
    }
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = target.name;
    _kindOnce = false;
    onChanged();
  }

  // ------------------------------------------------------------ loop e vamp

  /// Botão de loop: um toque repete a seção uma vez; dois toques seguidos, sem parar; com o loop
  /// ligado, qualquer toque sai dele e a música segue ao fim da volta.
  void loopPress() {
    if (mode != CueMode.off) {
      release();
      return;
    }
    if (!available) return;
    if (loopPending) {
      _cancelTap();
      _start(CueMode.loop);
      return;
    }
    loopPending = true;
    onChanged();
    _tapTimer = Timer(doubleTap, () {
      loopPending = false;
      _tapTimer = null;
      _start(CueMode.once);
    });
  }

  /// Botão Segurar: repete a seção até o sinal do líder (Seguir). Tocar de novo também segue.
  void holdPress() {
    if (mode != CueMode.off) {
      release();
      return;
    }
    _cancelTap();
    if (!available) return;
    _start(CueMode.hold);
  }

  Future<void> _start(CueMode m) async {
    final t = timeline();
    if (t.isEmpty || !available) return;
    final lead = ((c.positionSeconds() + leadSeconds) * ShowController.rate).round();
    final section = sectionAtFrame(lead, t) ?? sectionAtFrame((c.positionSeconds() * ShowController.rate).round(), t);
    if (section == null) return;
    final song = c.currentSong;
    var end = section.endFrame;
    if (song != null && song.frames > 0 && end >= song.frames) end = song.frames - 1;
    if (end <= section.startFrame) return;
    final r = await c.engine.setJump(end, section.startFrame, repeat: m != CueMode.once);
    if (!r.ok) {
      _fail('O loop não foi aceito: ${r.error}');
      return;
    }
    mode = m;
    modeSection = section.name;
    pendingTarget = null;
    laps = 0;
    _kindOnce = m == CueMode.once;
    onChanged();
  }

  /// Sai do loop ou do vamp e segue: a volta que está tocando termina e a música entra na próxima
  /// seção sozinha, sem corte.
  Future<void> release() async {
    _cancelTap();
    final had = mode != CueMode.off || pendingTarget != null;
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = null;
    onChanged();
    if (had) await _clearEngine();
  }

  Future<void> _clearEngine() async {
    if (!c.status.open) return;
    final r = await c.engine.clearJump();
    if (!r.ok) c.showAlert(StatusAlert(AlertLevel.warning, 'Não consegui sair do loop: ${r.error}'));
  }

  // ------------------------------------------------------------ pausa com fade

  Future<void> fadePause() async {
    if (!c.isPlaying || fading) return;
    fading = true;
    _cancelTap();
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = null;
    onChanged();
    await _clearEngine();
    final r = await c.engine.fadeStop(fadeMs);
    if (!r.ok) {
      fading = false;
      c.showAlert(StatusAlert(AlertLevel.error, 'A pausa com fade não funcionou: ${r.error}'));
    }
    c.poll();
  }

  // ------------------------------------------------------------ eventos e estado do motor

  void onEvent(EngineEvent e) {
    switch (e.type) {
      case 'JUMP':
        if (pendingTarget != null) {
          pendingTarget = null;
        } else if (mode == CueMode.once && _kindOnce) {
          mode = CueMode.off;
          modeSection = null;
        } else if (mode == CueMode.loop || mode == CueMode.hold) {
          laps++;
        }
        onChanged();
      case 'JUMP_MISSED':
        final had = active;
        mode = CueMode.off;
        modeSection = null;
        pendingTarget = null;
        if (had) {
          c.showAlert(StatusAlert(AlertLevel.warning, 'A troca não deu tempo e a música seguiu: toque de novo'));
        }
        onChanged();
      case 'SONG_STARTED':
        _resetState();
    }
  }

  /// Depois de cada leitura do motor: parado, sem fade e sem loop; o motor guarda o pulo
  /// programado ao parar, então ele é cancelado para não voltar no próximo play.
  void onPoll() {
    final playing = c.status.open && c.status.transport == Transport.playing;
    if (!playing && c.status.transport != Transport.preparing) {
      final had = active;
      if (fading || had) {
        fading = false;
        _resetState();
        if (had) unawaited(_clearEngine());
        onChanged();
      }
    }
  }

  /// Lista nova no motor: o pulo programado morreu com a lista anterior.
  void reset() {
    if (!active && !fading && !loopPending) return;
    _resetState();
    fading = false;
    onChanged();
  }

  void _resetState() {
    _cancelTap();
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = null;
    laps = 0;
  }

  void _cancelTap() {
    _tapTimer?.cancel();
    _tapTimer = null;
    loopPending = false;
  }

  void _fail(String text) {
    _resetState();
    c.showAlert(StatusAlert(AlertLevel.warning, text));
    onChanged();
  }

  void dispose() {
    _tapTimer?.cancel();
  }
}
