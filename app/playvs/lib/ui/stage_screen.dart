// Tela Palco no estilo de player (spec 0011, sobre a 0003 e a 0004): controles em cima (transporte,
// loop, ir para seção, continuar e o tempo), a setlist em cartões na horizontal, o painel com abas
// Cifras, Vídeo e Lyrics (R24), uma só linha do tempo com compassos, seções, onda e acordes (R25) e
// o mixer embaixo. Tudo cabe sem rolagem em 1180x820 e 1366x768.
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../controller/stage_cues.dart';
import '../engine/engine.dart';
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/song_info.dart';
import '../model/tempo_map.dart';
import 'pad_dialog.dart';
import 'theme.dart';
import 'widgets/chord_strip.dart';
import 'widgets/hold_button.dart';
import 'mixer_screen.dart';
import 'widgets/section_timeline.dart';
import 'widgets/ticking_builder.dart';

String formatTime(double seconds) {
  final s = seconds.isFinite ? seconds.floor().clamp(0, 359999) : 0;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

class StageScreen extends StatelessWidget {
  const StageScreen({super.key, required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    final idx = c.currentIndex;
    final chart = song == null ? null : c.chartFor(song);
    final key = c.dayKey(idx);
    final transpose = c.transposeOf(idx);
    // A onda só é lida com a música parada (nunca com ela tocando); depois fica em cache.
    if (song != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => c.ensureWaveform(song));
    }
    final q = c.cues;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 64, child: _SetlistStrip(c: c)),
          const SizedBox(height: 8),
          _TopControls(c: c),
          const SizedBox(height: 8),
          _StagePanel(c: c, chart: chart, transpose: transpose, dayKey: key),
          const SizedBox(height: 8),
          Expanded(
            flex: 3,
            // Sem seções nem acordes, a linha do tempo da música inteira aparece mesmo assim (onda e compassos).
            child: SectionTimeline(
              key: const Key('stage-sections'),
              chart: chart ?? _gridOnly(song),
              positionSeconds: ([DateTime? now]) {
                c.sampleCursorLag();
                return c.positionSeconds(now);
              },
              playing: c.status.transport == Transport.playing,
              chordLabel: (ch) => chordLabel(ch, transpose, key),
              waveform: song == null ? null : c.waveformOf(song),
              pendingSection: q.pendingTarget ?? q.soloTarget,
              pendingStartBeat: q.targetBeat,
              doubleTapToSelect: q.solo,
              onSection: q.available && !q.fading ? (n, b) => q.jumpTo(n, startBeat: b) : null,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(flex: 5, child: _MixerPanel(c: c)),
        ],
      ),
    );
  }
}

/// Cifra vazia só com a grade (BPM, compasso e início detectados ou dos dados da música).
final Map<String, SongInfo?> _infoCache = {}; // evita ler o disco a cada quadro do Palco

ChordChart _gridOnly(Song? song) {
  final a = song?.analysis;
  final info = song == null ? null : _infoCache.putIfAbsent(song.folder, () => readSongInfo(song.folder));
  final ts = RegExp(r'^(\d+)/(\d+)$').firstMatch(info?.timeSignature ?? '');
  return ChordChart(
    bpm: info?.bpm?.toDouble() ?? a?.bpm ?? 120,
    key: a?.key,
    beatsPerBar: ts != null ? int.parse(ts.group(1)!) : a?.beatsPerBar ?? 4,
    beatUnit: ts == null ? 4 : int.parse(ts.group(2)!),
    startSeconds: a?.startSeconds ?? 0,
  )..tempoChanges = normalizeTempoChanges(info?.tempoChanges ?? const [], info?.bpm?.toDouble() ?? a?.bpm ?? 120);
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(10)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: PvColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: PvColors.line),
    ),
    child: child,
  );
}

/// Barra de cima: anterior, tocar, parar (segurar), próxima; loop, ir para seção, continuar e pausa
/// com fade; nome, tom e BPM; tempo. Alvos de pelo menos 52 px, para toque.
class _TopControls extends StatelessWidget {
  const _TopControls({required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    final idx = c.currentIndex;
    final chart = song == null ? null : c.chartFor(song);
    final pos = c.positionSeconds();
    final total = song?.seconds ?? 0;
    final key = c.dayKey(idx);
    final transpose = c.transposeOf(idx);
    final playing = c.isPlaying;
    final preparing = c.status.transport == Transport.preparing;
    final q = c.cues;
    final can = q.available;
    final loopOn = q.mode == CueMode.loop;
    final continuing = q.mode == CueMode.continuing;
    final loopLabel = loopOn ? 'Loop ∞' : 'Loop';
    final loopTip = switch (q.mode) {
      CueMode.loop => 'Loop sem parar, volta ${q.laps + 1}: toque para sair',
      _ => 'Loop: repete a seção que toca, sem parar. Outro toque desliga',
    };
    return _Panel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: SizedBox(
        height: 60,
        child: Row(
          children: [
            _RoundButton(
              key: const Key('btn-previous'),
              icon: Icons.skip_previous,
              tip: 'Anterior',
              enabled: !playing,
              onTap: c.previous,
            ),
            const SizedBox(width: 8),
            if (!playing)
              SizedBox(
                width: 76,
                height: 56,
                child: FilledButton(
                  key: const Key('btn-play'),
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.zero,
                    backgroundColor: PvColors.accent,
                    foregroundColor: Colors.black,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: c.play,
                  child: const Icon(Icons.play_arrow, size: 38),
                ),
              )
            else
              HoldButton(
                key: const Key('btn-play-hold'),
                semanticLabel: 'Tocando: segure 1 s para parar',
                width: 76,
                height: 56,
                color: PvColors.accent.withValues(alpha: 0.25),
                onHeld: c.stop,
                child: Icon(
                  preparing ? Icons.hourglass_top : Icons.graphic_eq,
                  size: 30,
                  color: PvColors.accent,
                ),
              ),
            const SizedBox(width: 8),
            HoldButton(
              key: const Key('btn-stop'),
              semanticLabel: 'Parar com fade (segure 1 s)',
              width: 56,
              height: 56,
              enabled: playing && !q.fading,
              onHeld: q.fadePause,
              child: const Icon(Icons.stop, size: 26),
            ),
            const SizedBox(width: 8),
            _RoundButton(
              key: const Key('btn-next'),
              icon: Icons.skip_next,
              tip: 'Próxima',
              enabled: c.nextIndex >= 0,
              onTap: c.next,
            ),
            const SizedBox(width: 14),
            _CueButton(
              key: const Key('cue-loop'),
              icon: Icons.repeat,
              label: loopLabel,
              tip: loopTip,
              highlight: loopOn,
              enabled: (can && !q.fading) || q.mode != CueMode.off,
              onTap: q.loopPress,
            ),
            const SizedBox(width: 6),
            _GotoSectionButton(
              key: const Key('cue-goto'),
              names: q.names,
              pending: q.pendingTarget ?? q.soloTarget,
              enabled: can && !q.fading,
              onSelected: (n) => n == null ? q.release() : q.jumpTo(n),
            ),
            const SizedBox(width: 6),
            _CueButton(
              key: const Key('cue-solo'),
              icon: Icons.timer_outlined,
              label: q.soloReturning ? 'Indo…' : 'Solo',
              tip: q.soloReturning
                  ? 'Indo para ${q.pendingTarget ?? q.soloTarget} no próximo compasso; a banda volta lá'
                  : q.solo
                  ? (q.soloTarget == null
                      ? 'Só o click toca: toque para a banda voltar daqui'
                      : 'Toque para pular para ${q.soloTarget} e a banda voltar')
                  : 'Banda e guia saem com fade e só o click segue. Escolha uma seção em Ir p/ Seção e toque de novo para voltar',
              highlight: q.solo && !q.soloReturning,
              pulse: q.soloReturning,
              enabled: (can && !q.fading) || (q.solo && !q.soloReturning),
              onTap: q.soloPress,
            ),
            const SizedBox(width: 6),
            _CueButton(
              key: const Key('cue-continue'),
              icon: Icons.all_inclusive,
              label: 'Continuar',
              tip: continuing
                  ? (q.laps > 0
                      ? 'Só o click e a guia seguem: toque para ir à próxima música'
                      : 'Continuar armado: toque para desfazer')
                  : 'No fim da música o click segue tocando. Toque de novo para ir à próxima',
              highlight: continuing,
              enabled: (can && !q.fading) || continuing,
              onTap: q.continuePress,
            ),
            const SizedBox(width: 6),
            Builder(
              builder: (bctx) => _CueButton(
                key: const Key('cue-pad'),
                icon: Icons.graphic_eq,
                label: 'Pad',
                tip: 'Pads por cima da música, no tom dela: escolha as camadas. Dois toques seguidos desligam todos',
                highlight: c.padLayers.anyOn,
                onTap: () {
                  final box = bctx.findRenderObject() as RenderBox?;
                  final rect = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
                  showPadDialog(context, c, button: rect);
                },
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    song?.title ?? 'Nenhuma música',
                    key: const Key('stage-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    [
                      if (key != null)
                        'Tom $key${transpose != 0 ? ' (${transpose > 0 ? '+' : ''}$transpose)' : ''}',
                      if (song != null && c.bpmOf(song) != null)
                        '${formatBpm(c.bpmOf(song)!)} BPM',
                      if (chart != null)
                        '${chart.beatsPerBar}/${chart.beatUnit}'
                      else if (song?.analysis?.beatsPerBar != null)
                        '${song!.analysis!.beatsPerBar}/4',
                      if (song != null && c.chartErrors[song.id] != null)
                        'cifra com erro',
                    ].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      color: PvColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatTime(pos),
                  key: const Key('stage-elapsed'),
                  style: const TextStyle(
                    fontSize: 28,
                    height: 1.05,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '−${formatTime(total - pos)}',
                  key: const Key('stage-remaining'),
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.05,
                    color: PvColors.textDim,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(width: 8),
            if (song != null)
              Tooltip(
                message: c.bandMuted(song) ? 'Banda toda muda: toque para voltar' : 'Mutar a banda toda',
                child: IconButton(
                  key: const Key('quick-mute-band'),
                  iconSize: 24,
                  color: c.bandMuted(song) ? PvColors.error : PvColors.textDim,
                  onPressed: c.mixLocked || !song.stems.any((s) => s.bus == 1) ? null : () => c.toggleBandMute(song),
                  icon: Icon(c.bandMuted(song) ? Icons.volume_off : Icons.volume_up),
                ),
              ),
            Tooltip(
              message: c.mixLocked ? 'Mix travada: toque para liberar' : 'Travar a mix para não mexer sem querer',
              child: IconButton(
                key: const Key('mix-lock'),
                iconSize: 26,
                color: c.mixLocked ? PvColors.warning : PvColors.textDim,
                onPressed: () => c.setMixLocked(!c.mixLocked),
                icon: Icon(c.mixLocked ? Icons.lock : Icons.lock_open),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.tip,
    required this.onTap,
    this.enabled = true,
  });
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  final bool enabled;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tip,
    child: SizedBox(
      width: 56,
      height: 56,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          foregroundColor: PvColors.text,
          side: const BorderSide(color: PvColors.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        onPressed: enabled ? onTap : null,
        child: Icon(icon, size: 30),
      ),
    ),
  );
}

/// A setlist em cartões na horizontal, com a música atual marcada e a próxima indicada. Rola
/// sozinha para manter a atual à vista.
class _SetlistStrip extends StatefulWidget {
  const _SetlistStrip({required this.c});
  final ShowController c;
  @override
  State<_SetlistStrip> createState() => _SetlistStripState();
}

class _SetlistStripState extends State<_SetlistStrip> {
  static const cardWidth = 214.0;
  final _scroll = ScrollController();
  int _shown = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _follow(int current) {
    if (current == _shown) return;
    _shown = current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final want =
          (current * (cardWidth + 8) -
                  pos.viewportDimension / 2 +
                  cardWidth / 2)
              .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      _scroll.jumpTo(want);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final entries = c.entries;
    final current = c.currentIndex;
    _follow(current);
    if (entries.isEmpty) {
      return const _Panel(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Adicione músicas na aba Setlist.',
            style: TextStyle(color: PvColors.textDim),
          ),
        ),
      );
    }
    return ReorderableListView.builder(
      key: const Key('stage-setlist'),
      scrollController: _scroll,
      scrollDirection: Axis.horizontal,
      buildDefaultDragHandles: false,
      itemCount: entries.length,
      onReorderItem: (from, to) {
        if (c.isPlaying) return;
        c.moveEntry(from, to);
      },
      itemBuilder: (context, i) {
        final song = c.songAt(i);
        final isCurrent = i == current;
        final isNext = i == current + 1;
        final key = c.dayKey(i);
        final bpm = song == null ? null : c.bpmOf(song);
        final card = InkWell(
          key: Key('stage-song-$i'),
          onTap: c.isPlaying ? null : () => c.selectSong(i),
          onDoubleTap: () => c.switchTo(i),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: cardWidth,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: isCurrent
                  ? PvColors.accent.withValues(alpha: 0.16)
                  : PvColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isCurrent ? PvColors.accent : PvColors.line,
                width: isCurrent ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Text(
                  '${i + 1}',
                  style: const TextStyle(color: PvColors.textDim, fontSize: 15),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song?.title ?? '(música sumiu)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: isCurrent
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                      Text(
                        [
                          if (isCurrent)
                            (c.isPlaying ? 'Tocando' : 'Escolhida'),
                          if (isNext) 'Próxima',
                          ?key,
                          if (bpm != null) '${formatBpm(bpm)} BPM',
                          if (song != null) formatTime(song.seconds),
                          if (song?.error != null) 'ERRO',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: song?.error != null
                              ? PvColors.error
                              : (isCurrent || isNext
                                    ? PvColors.accent
                                    : PvColors.textDim),
                        ),
                      ),
                    ],
                  ),
                ),
                if (i + 1 < entries.length)
                  Tooltip(
                    message: entries[i].transition == Transition.follow
                        ? 'Segue direto'
                        : 'Para no fim',
                    child: Icon(
                      entries[i].transition == Transition.follow
                          ? Icons.fast_forward
                          : Icons.stop_circle_outlined,
                      size: 18,
                      color: PvColors.textDim,
                    ),
                  ),
              ],
            ),
          ),
        );
        final padded = Padding(padding: const EdgeInsets.only(right: 8), child: card);
        if (c.isPlaying) return KeyedSubtree(key: ValueKey('card-${entries[i].songId}-$i'), child: padded);
        return ReorderableDelayedDragStartListener(key: ValueKey('card-${entries[i].songId}-$i'), index: i, child: padded);
      },
    );
  }
}

/// Mixer embaixo da linha do tempo: as faixas da música, com os mudos rápidos (banda toda, click
/// e guia) ao lado do título de cada grupo. O ganho de entrada fica na aba Mixer.
class _MixerPanel extends StatelessWidget {
  const _MixerPanel({required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    return _Panel(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: song == null
          ? const Center(child: Text('Escolha uma música na setlist.', style: TextStyle(color: PvColors.textDim)))
          : MixerBoard(c: c, song: song, compact: true),
    );
  }
}

/// Painel com abas do Palco (R24): Cifras, Vídeo e Lyrics. Expandido tem até 200 px; recolhido,
/// só a barra das abas com o acorde atual e o próximo.
class _StagePanel extends StatelessWidget {
  const _StagePanel({
    required this.c,
    required this.chart,
    required this.transpose,
    required this.dayKey,
  });
  final ShowController c;
  final ChordChart? chart;
  final int transpose;
  final String? dayKey;

  static const openHeight = 190.0; // a faixa de acordes precisa de ~90 px depois da barra e das linhas de texto
  static const barHeight = 50.0;

  @override
  Widget build(BuildContext context) {
    final open = c.data.stagePanelOpen;
    final tab = c.data.stageTab;
    final playing = c.status.transport == Transport.playing;
    return Container(
      key: const Key('stage-panel'),
      height: open ? openHeight : barHeight,
      decoration: BoxDecoration(
        color: PvColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PvColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: barHeight - 2,
            child: Row(
              children: [
                const SizedBox(width: 6),
                for (final (id, label, icon) in const [
                  ('cifras', 'Cifras', Icons.queue_music),
                  ('video', 'Vídeo', Icons.movie_outlined),
                  ('lyrics', 'Lyrics', Icons.notes),
                ])
                  _TabChip(
                    key: Key('stage-tab-$id'),
                    label: label,
                    icon: icon,
                    selected: tab == id,
                    onTap: () => tab == id && open
                        ? c.setStagePanelOpen(false)
                        : c.setStageTab(id),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: open || chart == null
                      ? const SizedBox()
                      : TickingBuilder(
                          playing: playing,
                          builder: (context) => _Summary(
                            chart: chart!,
                            seconds: c.positionSeconds(),
                            transpose: transpose,
                            dayKey: dayKey,
                          ),
                        ),
                ),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: IconButton(
                    key: const Key('stage-panel-toggle'),
                    tooltip: open ? 'Recolher' : 'Expandir',
                    onPressed: () => c.setStagePanelOpen(!open),
                    icon: Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      size: 28,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (open) ...[
            const Divider(height: 1),
            Expanded(child: _tabBody(tab, playing)),
          ],
        ],
      ),
    );
  }

  Widget _tabBody(String tab, bool playing) {
    switch (tab) {
      case 'video':
        return const Center(
          child: Text(
            'Vídeo sincronizado com a música: em breve.',
            style: TextStyle(fontSize: 16, color: PvColors.textDim),
          ),
        );
      case 'lyrics':
        final ch = chart;
        if (ch == null) {
          return const Center(
            child: Text(
              'Sem cifra',
              style: TextStyle(fontSize: 20, color: PvColors.textDim),
            ),
          );
        }
        return TickingBuilder(
          playing: playing,
          builder: (context) =>
              _Lyrics(chart: ch, seconds: c.positionSeconds()),
        );
      default:
        return ChordStrip(
          chart: chart,
          positionSeconds: c.positionSeconds,
          playing: playing,
          transpose: transpose,
          dayKey: dayKey,
          framed: false,
          showLyric: true,
        );
    }
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: SizedBox(
      height: 44,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: selected ? PvColors.text : PvColors.textDim,
          backgroundColor: selected ? PvColors.surfaceHigh : null,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          side: BorderSide(
            color: selected ? PvColors.accent : Colors.transparent,
            width: 1.5,
          ),
        ),
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );
}

/// Recolhido: seção, acorde atual e o próximo numa linha.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.chart,
    required this.seconds,
    required this.transpose,
    required this.dayKey,
  });
  final ChordChart chart;
  final double seconds;
  final int transpose;
  final String? dayKey;

  @override
  Widget build(BuildContext context) {
    final st = ChordStripState.at(chart, chart.timeline(), seconds);
    final beats = st.beatsToNext.isFinite ? st.beatsToNext.ceil() : null;
    return Text.rich(
      TextSpan(
        children: [
          if (st.section != null)
            TextSpan(
              text: '${st.section!.name}   ',
              style: const TextStyle(color: PvColors.textDim),
            ),
          TextSpan(
            text: chordLabel(st.current?.chord, transpose, dayKey),
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: PvColors.chordNow,
            ),
          ),
          if (st.next != null) ...[
            const TextSpan(
              text: '   próximo ',
              style: TextStyle(color: PvColors.textDim),
            ),
            TextSpan(
              text: chordLabel(st.next!.chord, transpose, dayKey),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: PvColors.chordNext,
              ),
            ),
            if (beats != null)
              TextSpan(
                text: ' em $beats',
                style: const TextStyle(color: PvColors.textDim),
              ),
          ],
        ],
      ),
      key: const Key('stage-panel-summary'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.right,
      style: const TextStyle(fontSize: 17),
    );
  }
}

/// Aba Lyrics: a linha da letra atual, grande, e a próxima embaixo.
class _Lyrics extends StatelessWidget {
  const _Lyrics({required this.chart, required this.seconds});
  final ChordChart chart;
  final double seconds;

  @override
  Widget build(BuildContext context) {
    final t = chart.timeline();
    final st = ChordStripState.at(chart, t, seconds);
    String? next;
    for (final l in t.lyrics) {
      if (l.startBeat > st.beat + 1e-9) {
        next = l.text;
        break;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            st.lyric ?? '—',
            key: const Key('lyrics-now'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            next ?? '',
            key: const Key('lyrics-next'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, color: PvColors.textDim),
          ),
        ],
      ),
    );
  }
}

/// "Ir para Seção": abre a lista das seções da música; a troca acontece quando a seção que toca
/// termina. Com uma troca marcada, a lista oferece também cancelar.
class _GotoSectionButton extends StatelessWidget {
  const _GotoSectionButton({
    super.key,
    required this.names,
    required this.pending,
    required this.enabled,
    required this.onSelected,
  });
  final List<String> names;
  final String? pending;
  final bool enabled;

  /// null = cancelar a troca marcada.
  final void Function(String? name) onSelected;

  @override
  Widget build(BuildContext context) {
    final on = pending != null;
    final on2 = enabled || on;
    return PopupMenuButton<String>(
      enabled: on2 && names.isNotEmpty,
      tooltip: 'Ir para Seção: a troca vem quando a seção atual terminar',
      onSelected: (v) => onSelected(v == '\u0000cancel' ? null : v),
      itemBuilder: (_) => [
        if (on) const PopupMenuItem(value: '\u0000cancel', child: Text('Cancelar a troca')),
        for (final n in names) PopupMenuItem(value: n, child: Text(n)),
      ],
      child: Container(
        key: const Key('cue-goto-face'),
        width: 76,
        height: 56,
        decoration: BoxDecoration(
          color: on ? PvColors.accent.withValues(alpha: 0.22) : null,
          border: Border.all(color: on ? PvColors.accent : PvColors.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Opacity(
          opacity: on2 && names.isNotEmpty ? 1 : 0.4,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.arrow_drop_down_circle_outlined, size: 20, color: on ? PvColors.accent : PvColors.text),
              Text(
                on ? pending! : 'Ir p/ Seção',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: on ? PvColors.accent : PvColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CueButton extends StatelessWidget {
  const _CueButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.icon,
    this.tip,
    this.highlight = false,
    this.pulse = false,
    this.enabled = true,
  });
  final String label;
  final String? tip;
  final IconData icon;
  final bool highlight;

  /// Pisca devagar: o comando foi aceito e está a caminho (ex.: Solo indo para a seção marcada).
  final bool pulse;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = SizedBox(
      width: 76,
      height: 56,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          backgroundColor: highlight
              ? PvColors.accent.withValues(alpha: 0.22)
              : null,
          foregroundColor: highlight ? PvColors.accent : PvColors.text,
          side: BorderSide(color: highlight ? PvColors.accent : PvColors.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: enabled ? onTap : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20),
            Text(
              label,
              maxLines: 1,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
    final shown = pulse ? _Pulse(child: b) : b;
    return tip == null ? shown : Tooltip(message: tip!, child: shown);
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});
  final Widget child;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 600))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        key: const Key('cue-pulse'),
        opacity: Tween<double>(begin: 0.35, end: 1).animate(_c),
        child: widget.child,
      );
}
