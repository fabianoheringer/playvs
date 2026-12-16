// Tela Palco (spec 0003, tela 1; spec 0004): setlist à esquerda; no centro a música e o tempo,
// o painel com abas Cifras, Vídeo e Lyrics que expande e recolhe (R24) e a linha do tempo das
// seções (R25); transporte embaixo. A próxima música é destacada na própria lista e os mudos
// rápidos ficam sob ela; a lista recolhe para dar o máximo de espaço à linha do tempo. Sem rolagem.
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../controller/stage_cues.dart';
import '../engine/engine.dart';
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import 'theme.dart';
import 'widgets/chord_strip.dart';
import 'widgets/hold_button.dart';
import 'widgets/section_timeline.dart';
import 'widgets/ticking_builder.dart';

String formatTime(double seconds) {
  final s = seconds.isFinite ? seconds.floor().clamp(0, 359999) : 0;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

class StageScreen extends StatefulWidget {
  const StageScreen({super.key, required this.c});
  final ShowController c;

  @override
  State<StageScreen> createState() => _StageScreenState();
}

class _StageScreenState extends State<StageScreen> {
  /// Lista recolhida: só uma tira estreita, para a linha do tempo ocupar a tela (iPad).
  bool collapsed = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: collapsed ? 64 : 230,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: collapsed
                  ? _Panel(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Center(
                        child: IconButton(
                          key: const Key('stage-setlist-expand'),
                          tooltip: 'Mostrar a setlist',
                          onPressed: () => setState(() => collapsed = false),
                          icon: const Icon(Icons.queue_music, size: 30),
                        ),
                      ),
                    )
                  : _SetlistPanel(c: c, onCollapse: () => setState(() => collapsed = true)),
            ),
            const SizedBox(height: 8),
            _QuickMutes(c: c, compact: collapsed),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(child: _Center(c: c)),
      ]),
    );
  }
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

class _SetlistPanel extends StatelessWidget {
  const _SetlistPanel({required this.c, required this.onCollapse});
  final ShowController c;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    final entries = c.entries;
    final current = c.currentIndex;
    return _Panel(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 4, 2),
          child: Row(children: [
            Expanded(
              child: Text(c.setlist?.name ?? 'Sem setlist',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, color: PvColors.textDim, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              key: const Key('stage-setlist-collapse'),
              tooltip: 'Recolher a setlist',
              visualDensity: VisualDensity.compact,
              onPressed: onCollapse,
              icon: const Icon(Icons.chevron_left),
            ),
          ]),
        ),
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Adicione músicas na aba Setlist.', style: TextStyle(color: PvColors.textDim)),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final song = c.songAt(i);
              final isCurrent = i == current;
              final isNext = i == current + 1;
              final key = c.dayKey(i);
              return InkWell(
                key: Key('stage-song-$i'),
                onTap: c.isPlaying ? null : () => c.selectSong(i),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: isCurrent
                        ? PvColors.accent.withValues(alpha: 0.16)
                        : (isNext ? PvColors.warning.withValues(alpha: 0.12) : null),
                    border: Border(
                      left: BorderSide(
                        color: isCurrent ? PvColors.accent : (isNext ? PvColors.warning : Colors.transparent),
                        width: 4,
                      ),
                    ),
                  ),
                  child: Row(children: [
                    SizedBox(
                        width: 24,
                        child: Text('${i + 1}', style: const TextStyle(color: PvColors.textDim, fontSize: 14))),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (isNext)
                          const Text('PRÓXIMA',
                              style: TextStyle(fontSize: 11, color: PvColors.warning, fontWeight: FontWeight.w800)),
                        Text(song?.title ?? '(música sumiu)',
                            key: isNext ? const Key('stage-next-song') : null,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 16, fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w500)),
                        Text(
                          [
                            if (isCurrent) (c.isPlaying ? 'Tocando' : 'Escolhida'),
                            if (isNext) (current >= 0 && entries[current].transition == Transition.follow ? 'entra direto' : 'espera o tocar'),
                            ?key,
                            if (song != null) formatTime(song.seconds),
                            if (song?.error != null) 'ERRO',
                          ].join(' · '),
                          style: TextStyle(
                              fontSize: 13, color: song?.error != null ? PvColors.error : PvColors.textDim),
                        ),
                      ]),
                    ),
                    if (i + 1 < entries.length)
                      Tooltip(
                        message: entries[i].transition == Transition.follow ? 'Segue direto' : 'Para no fim',
                        child: Icon(
                            entries[i].transition == Transition.follow ? Icons.fast_forward : Icons.stop_circle_outlined,
                            size: 18,
                            color: PvColors.textDim),
                      ),
                  ]),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _Center extends StatelessWidget {
  const _Center({required this.c});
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Panel(
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(song?.title ?? 'Nenhuma música',
                  key: const Key('stage-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(
                [
                  if (key != null) 'Tom $key${transpose != 0 ? ' (${transpose > 0 ? '+' : ''}$transpose)' : ''}',
                  if (song != null && c.bpmOf(song) != null) '${formatBpm(c.bpmOf(song)!)} BPM',
                  if (chart != null)
                    '${chart.beatsPerBar}/${chart.beatUnit}'
                  else if (song?.analysis?.beatsPerBar != null)
                    '${song!.analysis!.beatsPerBar}/4',
                  if (song != null && c.chartErrors[song.id] != null) 'cifra com erro',
                ].join('  ·  '),
                style: const TextStyle(fontSize: 20, color: PvColors.textDim),
              ),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(formatTime(pos),
                key: const Key('stage-elapsed'),
                style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            Text('−${formatTime(total - pos)}',
                key: const Key('stage-remaining'),
                style: const TextStyle(
                    fontSize: 24, color: PvColors.textDim, fontFeatures: [FontFeature.tabularFigures()])),
          ]),
        ]),
      ),
      const SizedBox(height: 10),
      _StagePanel(c: c, chart: chart, transpose: transpose, dayKey: key),
      const SizedBox(height: 10),
      if (chart != null)
        Expanded(
          child: SectionTimeline(
            key: const Key('stage-sections'),
            chart: chart,
            positionSeconds: c.positionSeconds,
            playing: c.status.transport == Transport.playing,
            chordLabel: (ch) => chordLabel(ch, transpose, key),
          ),
        )
      else
        const Spacer(),
      const SizedBox(height: 10),
      _ShowControls(c: c),
      const SizedBox(height: 10),
      _Transport(c: c),
    ]);
  }
}

/// Painel com abas do Palco (R24): Cifras, Vídeo e Lyrics. Expandido tem até 200 px; recolhido,
/// só a barra das abas com o acorde atual e o próximo.
class _StagePanel extends StatelessWidget {
  const _StagePanel({required this.c, required this.chart, required this.transpose, required this.dayKey});
  final ShowController c;
  final ChordChart? chart;
  final int transpose;
  final String? dayKey;

  static const openHeight = 196.0;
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
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: barHeight - 2,
          child: Row(children: [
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
                onTap: () => tab == id && open ? c.setStagePanelOpen(false) : c.setStageTab(id),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: open || chart == null
                  ? const SizedBox()
                  : TickingBuilder(
                      playing: playing,
                      builder: (context) => _Summary(
                          chart: chart!, seconds: c.positionSeconds(), transpose: transpose, dayKey: dayKey),
                    ),
            ),
            SizedBox(
              width: 48,
              height: 48,
              child: IconButton(
                key: const Key('stage-panel-toggle'),
                tooltip: open ? 'Recolher' : 'Expandir',
                onPressed: () => c.setStagePanelOpen(!open),
                icon: Icon(open ? Icons.expand_less : Icons.expand_more, size: 28),
              ),
            ),
          ]),
        ),
        if (open) ...[
          const Divider(height: 1),
          Expanded(child: _tabBody(tab, playing)),
        ],
      ]),
    );
  }

  Widget _tabBody(String tab, bool playing) {
    switch (tab) {
      case 'video':
        return const Center(
          child: Text('Vídeo sincronizado com a música: em breve.',
              style: TextStyle(fontSize: 16, color: PvColors.textDim)),
        );
      case 'lyrics':
        final ch = chart;
        if (ch == null) {
          return const Center(child: Text('Sem cifra', style: TextStyle(fontSize: 20, color: PvColors.textDim)));
        }
        return TickingBuilder(
          playing: playing,
          builder: (context) => _Lyrics(chart: ch, seconds: c.positionSeconds()),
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
  const _TabChip(
      {super.key, required this.label, required this.icon, required this.selected, required this.onTap});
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
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              side: BorderSide(color: selected ? PvColors.accent : Colors.transparent, width: 1.5),
            ),
            onPressed: onTap,
            icon: Icon(icon, size: 18),
            label: Text(label, style: TextStyle(fontSize: 15, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ),
        ),
      );
}

/// Recolhido: seção, acorde atual e o próximo numa linha.
class _Summary extends StatelessWidget {
  const _Summary({required this.chart, required this.seconds, required this.transpose, required this.dayKey});
  final ChordChart chart;
  final double seconds;
  final int transpose;
  final String? dayKey;

  @override
  Widget build(BuildContext context) {
    final st = ChordStripState.at(chart, chart.timeline(), seconds);
    final beats = st.beatsToNext.isFinite ? st.beatsToNext.ceil() : null;
    return Text.rich(
      TextSpan(children: [
        if (st.section != null)
          TextSpan(text: '${st.section!.name}   ', style: const TextStyle(color: PvColors.textDim)),
        TextSpan(
          text: chordLabel(st.current?.chord, transpose, dayKey),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: PvColors.chordNow),
        ),
        if (st.next != null) ...[
          const TextSpan(text: '   próximo ', style: TextStyle(color: PvColors.textDim)),
          TextSpan(
            text: chordLabel(st.next!.chord, transpose, dayKey),
            style: const TextStyle(fontWeight: FontWeight.w700, color: PvColors.chordNext),
          ),
          if (beats != null) TextSpan(text: ' em $beats', style: const TextStyle(color: PvColors.textDim)),
        ],
      ]),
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(st.lyric ?? '—',
              key: const Key('lyrics-now'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(next ?? '',
              key: const Key('lyrics-next'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 20, color: PvColors.textDim)),
        ],
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final playing = c.isPlaying;
    final preparing = c.status.transport == Transport.preparing;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      _SquareButton(
        key: const Key('btn-previous'),
        icon: Icons.skip_previous,
        label: 'Anterior',
        enabled: !playing,
        onTap: c.previous,
      ),
      const SizedBox(width: 12),
      HoldButton(
        key: const Key('btn-stop'),
        semanticLabel: 'Parar (segure 1 s)',
        width: 130,
        height: 84,
        enabled: playing,
        onHeld: c.stop,
        child: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.stop, size: 34),
            Text('Segure p/ parar', style: TextStyle(fontSize: 12, color: PvColors.textDim)),
          ]),
        ),
      ),
      const SizedBox(width: 12),
      if (!playing)
        SizedBox(
          width: 230,
          height: 88,
          child: FilledButton(
            key: const Key('btn-play'),
            style: FilledButton.styleFrom(
              backgroundColor: PvColors.accent,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: c.play,
            child: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.play_arrow, size: 44),
                SizedBox(width: 6),
                Text('Tocar', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
        )
      else
        HoldButton(
          key: const Key('btn-play-hold'),
          semanticLabel: 'Tocando: segure 1 s para parar',
          width: 230,
          height: 88,
          color: PvColors.accent.withValues(alpha: 0.25),
          onHeld: c.stop,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(preparing ? Icons.hourglass_top : Icons.graphic_eq, size: 36, color: PvColors.accent),
                const SizedBox(width: 8),
                Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(preparing ? 'Preparando' : 'Tocando',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: PvColors.accent)),
                  const Text('segure para parar', style: TextStyle(fontSize: 12, color: PvColors.textDim)),
                ]),
              ]),
            ),
          ),
        ),
      const SizedBox(width: 12),
      _SquareButton(
        key: const Key('btn-next'),
        icon: Icons.skip_next,
        label: 'Próxima',
        enabled: c.nextIndex >= 0,
        onTap: c.next,
      ),
    ]);
  }
}

/// Controles de show: seções para pular, loop, segurar, seguir, Final e pausa com fade. Tudo com
/// toque simples ou duplo e alvos de pelo menos 64 px, para o iPad e o monitor touch: nada
/// depende de passar o mouse, de botão direito ou de roda.
class _ShowControls extends StatelessWidget {
  const _ShowControls({required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final q = c.cues;
    final names = q.names;
    final can = q.available;
    final current = can ? q.currentName : null;
    final (loopLabel, loopSub) = q.loopPending
        ? ('Loop…', 'toque de novo: sem parar')
        : switch (q.mode) {
            CueMode.once => ('Loop 1x', 'toque para sair'),
            CueMode.loop => ('Loop ∞', 'volta ${q.laps + 1} · toque para sair'),
            CueMode.hold => ('Loop', 'segurando'),
            CueMode.off => ('Loop', '1 toque: 1x · 2: sempre'),
          };
    final holding = q.mode == CueMode.hold;
    return _Panel(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 64,
          child: names.isEmpty
              ? const Center(
                  child: Text('Marque as seções na Montagem para pular entre elas',
                      key: Key('cue-no-sections'), style: TextStyle(fontSize: 14, color: PvColors.textDim)))
              : ListView.separated(
                  key: const Key('cue-sections'),
                  scrollDirection: Axis.horizontal,
                  itemCount: names.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => _CueButton(
                    key: Key('cue-section-${names[i]}'),
                    width: 128,
                    label: names[i],
                    sub: q.pendingTarget == names[i] ? 'no fim do compasso' : (names[i] == current ? 'tocando' : null),
                    highlight: names[i] == current || q.pendingTarget == names[i],
                    enabled: can && !q.fading,
                    onTap: () => q.jumpTo(names[i]),
                  ),
                ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 64,
          child: Row(children: [
            Expanded(
              child: _CueButton(
                key: const Key('cue-loop'),
                icon: Icons.repeat,
                label: loopLabel,
                sub: loopSub,
                highlight: q.mode == CueMode.once || q.mode == CueMode.loop || q.loopPending,
                enabled: (can && !q.fading) || q.mode != CueMode.off,
                onTap: q.loopPress,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CueButton(
                key: const Key('cue-hold'),
                icon: Icons.pause_circle_outline,
                label: 'Segurar',
                sub: holding ? 'volta ${q.laps + 1}' : 'repete até seguir',
                highlight: holding,
                enabled: (can && !q.fading) || holding,
                onTap: q.holdPress,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CueButton(
                key: const Key('cue-release'),
                icon: Icons.east,
                label: 'Seguir',
                sub: q.mode == CueMode.off ? null : 'sai no fim da volta',
                enabled: q.mode != CueMode.off || q.pendingTarget != null,
                onTap: q.release,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CueButton(
                key: const Key('cue-final'),
                icon: Icons.flag,
                label: 'Final',
                sub: q.pendingTarget != null && q.pendingTarget == q.finalSection()?.name ? 'no fim do compasso' : null,
                highlight: q.pendingTarget != null && q.pendingTarget == q.finalSection()?.name,
                enabled: can && !q.fading && names.isNotEmpty,
                onTap: q.jumpToFinal,
              ),
            ),
            const SizedBox(width: 8),
            HoldButton(
              key: const Key('cue-fade'),
              semanticLabel: 'Pausa com fade (segure)',
              width: 132,
              height: 64,
              hold: const Duration(milliseconds: 700),
              enabled: c.isPlaying && !q.fading,
              onHeld: q.fadePause,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(q.fading ? Icons.volume_down : Icons.volume_mute, size: 24),
                  Text(q.fading ? 'Fade…' : 'Pausa fade',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const Text('segure', style: TextStyle(fontSize: 11, color: PvColors.textDim)),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _CueButton extends StatelessWidget {
  const _CueButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.sub,
    this.width,
    this.highlight = false,
    this.enabled = true,
  });
  final String label;
  final String? sub;
  final IconData? icon;
  final double? width;
  final bool highlight;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 64),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        backgroundColor: highlight ? PvColors.accent.withValues(alpha: 0.22) : null,
        foregroundColor: highlight ? PvColors.accent : PvColors.text,
        side: BorderSide(color: highlight ? PvColors.accent : PvColors.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: enabled ? onTap : null,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 22), const SizedBox(width: 4)],
            Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ]),
          if (sub != null) Text(sub!, style: const TextStyle(fontSize: 11, color: PvColors.textDim)),
        ]),
      ),
    );
    return width == null ? b : SizedBox(width: width, child: b);
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({super.key, required this.icon, required this.label, required this.onTap, this.enabled = true});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 110,
        height: 84,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: PvColors.text,
            side: const BorderSide(color: PvColors.line),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: enabled ? onTap : null,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 34),
              Text(label, style: const TextStyle(fontSize: 13)),
            ]),
          ),
        ),
      );
}

/// Mudos rápidos (banda toda, click, guia) sob a setlist. Recolhido: só os ícones.
class _QuickMutes extends StatelessWidget {
  const _QuickMutes({required this.c, required this.compact});
  final ShowController c;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    final items = <(String, String, String, bool, bool, VoidCallback)>[
      ('quick-mute-band', 'Banda', 'Banda toda', song != null && c.bandMuted(song),
          song != null && !c.mixLocked && song.stems.any((s) => s.bus == 1), () => c.toggleBandMute(song!)),
      for (final (role, label) in [('click', 'Click'), ('guide', 'Guia')])
        ('quick-mute-$role', label, label, song != null && c.roleMuted(song, role),
            song != null && !c.mixLocked && song.stems.any((s) => s.role == role), () => c.toggleRoleMute(song!, role)),
    ];
    return _Panel(
      padding: const EdgeInsets.all(8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!compact)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              const Text('Mudos rápidos', style: TextStyle(fontSize: 12, color: PvColors.textDim)),
              const Spacer(),
              if (c.mixLocked) const Icon(Icons.lock, size: 14, color: PvColors.warning),
            ]),
          ),
        for (final (key, shortLabel, label, muted, enabled, onTap) in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: SizedBox(
              height: 44,
              child: _MuteToggle(
                key: Key(key),
                label: compact ? shortLabel : label,
                muted: muted,
                enabled: enabled,
                onTap: onTap,
                compact: compact,
              ),
            ),
          ),
      ]),
    );
  }
}

class _MuteToggle extends StatelessWidget {
  const _MuteToggle({
    super.key,
    required this.label,
    required this.muted,
    required this.enabled,
    required this.onTap,
    this.compact = false,
  });
  final String label;
  final bool muted;
  final bool enabled;
  final VoidCallback onTap;
  final bool compact;
  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: muted ? PvColors.error.withValues(alpha: 0.2) : null,
          foregroundColor: muted ? PvColors.error : PvColors.text,
          side: BorderSide(color: muted ? PvColors.error : PvColors.line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: enabled ? onTap : null,
        child: Tooltip(
          message: muted ? '$label mudo' : label,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
            Icon(muted ? Icons.volume_off : Icons.volume_up, size: 20),
            if (!compact) ...[
              const SizedBox(width: 6),
              Flexible(
                child: Text(muted ? '$label mudo' : label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              ),
            ],
          ]),
        ),
      );
}
