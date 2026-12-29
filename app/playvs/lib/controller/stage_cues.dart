// Controles de show do Palco: loop de seção, ir para uma seção, Continuar (o click segue depois do
// fim da música) e pausa com fade. O salto é sempre entre seções: a seção que toca vai até o fim e
// só então a música entra na outra. A conta é toda em quadros da música (48 kHz) com a cifra da
// música; quem faz o pulo, sem corte e na amostra exata, é o motor (pv_engine_set_jump).
// Nada aqui roda no callback de áudio.
import 'dart:async';
import 'dart:ui' show VoidCallback;

import '../engine/engine.dart';
import '../model/app_data.dart' show Song;
import '../model/chord_chart.dart';
import 'show_controller.dart';

/// O que o botão de loop está fazendo.
enum CueMode {
  /// Nada: a música anda sozinha.
  off,

  /// Repete a seção sem parar, até outro toque.
  loop,

  /// Continuar: a última seção repete sem parar, só com o click e a guia, até outro toque.
  continuing,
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
      {required this.onChanged, this.fadeMs = 1500});

  final ShowController c;

  /// Avisa a tela (o ShowController repassa para os ouvintes dele).
  final VoidCallback onChanged;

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

  /// Pausa com fade em andamento.
  bool fading = false;

  /// Música cuja banda foi calada pelo Continuar (volta ao normal ao sair).
  Song? _bandMutedSong;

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

  bool get available => c.isPlaying && c.status.transport == Transport.playing && timeline().isNotEmpty;

  // ------------------------------------------------------------ pular para uma seção

  /// Frame em que a troca começa: o fim da seção que toca agora (o salto é entre seções, não entre
  /// compassos). Se faltar menos que a folga para preparar o áudio, cai no começo do próximo
  /// compasso que dá tempo.
  int? _sectionEndFrame(List<CueSection> t) {
    final song = c.currentSong;
    final chart = song == null ? null : c.chartFor(song);
    if (chart == null) return null;
    final now = (c.positionSeconds() * ShowController.rate).round();
    final minFrame = ((c.positionSeconds() + leadSeconds) * ShowController.rate).round();
    final s = sectionAtFrame(now, t);
    if (s != null && s.endFrame >= minFrame) return s.endFrame;
    final beat = chart.secondsToBeat(c.positionSeconds() + leadSeconds);
    final bar = (beat / chart.beatsPerBar).ceil();
    return _frame(chart, (bar < 0 ? 0 : bar) * chart.beatsPerBar.toDouble());
  }

  /// Troca para a seção [name] quando a seção que toca agora terminar. Com a seção repetida na
  /// música, vai para a próxima que ainda não tocou; se não há, para a primeira.
  Future<void> jumpTo(String name) async {
    final t = timeline();
    final from = _sectionEndFrame(t);
    if (!available || from == null) return;
    final matches = [for (final s in t) if (s.name == name) s];
    if (matches.isEmpty) return;
    final target = matches.firstWhere((s) => s.startFrame >= from, orElse: () => matches.first);
    await _jump(target, from);
  }

  Future<void> _jump(CueSection target, int fromFrame) async {
    final song = c.currentSong;
    if (song != null && song.frames > 0 && fromFrame >= song.frames) return;
    await _restoreBand();
    if (fromFrame == target.startFrame) {
      // A seção que vem já é a escolhida: o pulo seria para o mesmo lugar.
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
    onChanged();
  }

  // ------------------------------------------------------------ loop e Continuar

  /// Botão de loop: um toque repete a seção que toca, sem parar; outro toque sai do loop e a
  /// música segue ao fim da volta.
  void loopPress() {
    if (mode == CueMode.loop) {
      release();
      return;
    }
    if (!available) return;
    _start(CueMode.loop);
  }

  /// Botão Continuar: no fim da música a última seção segue repetindo, só com o click e a guia
  /// (a banda é calada na primeira volta), para a preleção ou a ministração. Antes de a música
  /// chegar lá, outro toque desfaz. Com o Continuar rodando, o toque seguinte volta a banda e vai
  /// para a próxima música da lista.
  Future<void> continuePress() async {
    if (mode == CueMode.continuing) {
      final playing = laps > 0;
      await release();
      if (playing && c.nextIndex >= 0) await c.next();
      return;
    }
    if (!available) return;
    await _start(CueMode.continuing);
  }

  Future<void> _start(CueMode m) async {
    final t = timeline();
    if (t.isEmpty || !available) return;
    final CueSection? section;
    if (m == CueMode.continuing) {
      section = t.last;
    } else {
      final lead = ((c.positionSeconds() + leadSeconds) * ShowController.rate).round();
      section = sectionAtFrame(lead, t) ?? sectionAtFrame((c.positionSeconds() * ShowController.rate).round(), t);
    }
    if (section == null) return;
    final song = c.currentSong;
    var end = section.endFrame;
    if (song != null && song.frames > 0 && end >= song.frames) end = song.frames - 1;
    if (end <= section.startFrame) return;
    final r = await c.engine.setJump(end, section.startFrame, repeat: true);
    if (!r.ok) {
      _fail('O loop não foi aceito: ${r.error}');
      return;
    }
    mode = m;
    modeSection = section.name;
    pendingTarget = null;
    laps = 0;
    onChanged();
  }

  /// Sai do loop ou do Continuar e segue: a volta que está tocando termina e a música entra na
  /// próxima seção sozinha, sem corte.
  Future<void> release() async {
    final had = mode != CueMode.off || pendingTarget != null;
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = null;
    onChanged();
    await _restoreBand();
    if (had) await _clearEngine();
  }

  /// Primeira volta do Continuar: cala a banda (só click e guia seguem). Não mexe se já estava calada.
  void _muteBand() {
    final song = c.currentSong;
    if (song == null || c.mixLocked || c.bandMuted(song)) return;
    c.toggleBandMute(song);
    _bandMutedSong = song;
  }

  Future<void> _restoreBand() async {
    final song = _bandMutedSong;
    _bandMutedSong = null;
    if (song != null && c.bandMuted(song)) c.toggleBandMute(song, force: true);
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
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = null;
    onChanged();
    await _restoreBand();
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
        } else if (mode == CueMode.loop || mode == CueMode.continuing) {
          laps++;
          if (mode == CueMode.continuing && laps == 1) _muteBand();
        }
        onChanged();
      case 'JUMP_MISSED':
        final had = active;
        mode = CueMode.off;
        modeSection = null;
        pendingTarget = null;
        unawaited(_restoreBand());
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
    if (!active && !fading) return;
    _resetState();
    fading = false;
    onChanged();
  }

  void _resetState() {
    unawaited(_restoreBand());
    mode = CueMode.off;
    modeSection = null;
    pendingTarget = null;
    laps = 0;
  }

  void _fail(String text) {
    _resetState();
    c.showAlert(StatusAlert(AlertLevel.warning, text));
    onChanged();
  }

  void dispose() {}
}
