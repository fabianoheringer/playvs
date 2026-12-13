// Linha do tempo das seções no Palco (spec 0004, R25), no estilo do Playback: o agora fica parado
// a 20% da largura e as seções andam da direita para a esquerda, 16 compassos à frente, com a
// grade de compassos embaixo e uma faixa fina com a música inteira em cima.
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/chord_chart.dart';
import '../theme.dart';

class SectionBlock {
  SectionBlock(this.index, this.section, this.left, this.width, this.bars, this.isCurrent);
  final int index;
  final TimedSection section;
  final double left;
  final double width;
  final int bars;
  final bool isCurrent;
}

class ChordMark {
  ChordMark(this.chord, this.x, this.isCurrent);
  final String? chord;
  final double x;
  final bool isCurrent;
}

class BarLine {
  BarLine(this.bar, this.x, this.sectionStart);

  /// Número do compasso, a partir de 1.
  final int bar;
  final double x;
  final bool sectionStart;
}

/// Onde cada coisa fica num instante. Separado do desenho para os testes (A22).
class SectionTimelineLayout {
  SectionTimelineLayout._(
      this.beat, this.nowX, this.pxPerBeat, this.beatsPerBar, this.blocks, this.barLines, this.chords, this.current,
      this.progress);

  final double beat;
  final double nowX;
  final double pxPerBeat;
  final int beatsPerBar;
  final List<SectionBlock> blocks;
  final List<BarLine> barLines;

  /// Cada troca de acorde visível (acorde repetido não aparece de novo).
  final List<ChordMark> chords;
  final TimedSection? current;

  /// Quanto da música já passou, de 0 a 1 (faixa fina de cima).
  final double progress;

  double get pxPerBar => pxPerBeat * beatsPerBar;

  static SectionTimelineLayout compute(ChordChart chart, ChordTimeline t, double seconds, double width,
      {int barsVisible = 16, double nowFraction = 0.2}) {
    final beat = chart.secondsToBeat(seconds);
    final bpb = chart.beatsPerBar;
    final nowX = width * nowFraction;
    final pxPerBeat = (width - nowX) / (barsVisible * bpb);
    double xOf(double b) => nowX + (b - beat) * pxPerBeat;

    TimedSection? current;
    final blocks = <SectionBlock>[];
    final starts = <double>{};
    for (var i = 0; i < t.sections.length; i++) {
      final s = t.sections[i];
      starts.add(s.startBeat);
      final isCurrent = beat >= s.startBeat - 1e-9 && beat < s.endBeat - 1e-9;
      if (isCurrent) current = s;
      final left = xOf(s.startBeat);
      final w = (s.endBeat - s.startBeat) * pxPerBeat;
      if (left > width || left + w < 0) continue;
      blocks.add(SectionBlock(i, s, left, w, ((s.endBeat - s.startBeat) / bpb).round(), isCurrent));
    }

    final lines = <BarLine>[];
    final totalBars = (t.totalBeats / bpb).ceil();
    for (var bar = 0; bar <= totalBars; bar++) {
      final x = xOf(bar * bpb.toDouble());
      if (x < 0 || x > width) continue;
      lines.add(BarLine(bar + 1, x, starts.contains(bar * bpb.toDouble())));
    }
    final marks = <ChordMark>[];
    String? last;
    for (final c in t.chords) {
      final changed = c.chord != last;
      last = c.chord;
      if (!changed || c.chord == null) continue;
      final x = xOf(c.startBeat);
      if (x > width || xOf(c.endBeat) < 0) continue;
      marks.add(ChordMark(c.chord, x, beat >= c.startBeat - 1e-9 && beat < c.endBeat - 1e-9));
    }
    final total = t.totalBeats <= 0 ? 1.0 : t.totalBeats;
    return SectionTimelineLayout._(
        beat, nowX, pxPerBeat, bpb, blocks, lines, marks, current, (beat / total).clamp(0.0, 1.0));
  }
}

/// Cor de cada tipo de seção. A cor nunca é o único sinal: o nome está sempre escrito.
Color sectionColor(String name) {
  final n = name.toLowerCase();
  bool has(List<String> words) => words.any(n.contains);
  if (has(['pré', 'pre-', 'pre ', 'pré-refrão', 'pre-chorus'])) return const Color(0xFFE0B040);
  if (has(['refr', 'chorus', 'coro'])) return const Color(0xFF3DDC97);
  if (has(['verso', 'verse'])) return const Color(0xFF6EA8FE);
  if (has(['ponte', 'bridge'])) return const Color(0xFFB98CFF);
  if (has(['solo', 'instrumental', 'interl'])) return const Color(0xFFFF9F5A);
  if (has(['turn', 'tag', 'vamp'])) return const Color(0xFF45C8D8);
  return const Color(0xFF8C96A5); // intro, final e o resto
}

class SectionTimeline extends StatefulWidget {
  const SectionTimeline({
    super.key,
    required this.chart,
    required this.positionSeconds,
    required this.playing,
    this.barsVisible = 16,
    this.chordLabel,
  });

  final ChordChart chart;

  /// Lida a cada quadro enquanto toca.
  final double Function() positionSeconds;
  final bool playing;
  final int barsVisible;

  /// Nome do acorde com a transposição do dia; sem ele, os acordes não aparecem nos blocos.
  final String Function(String chord)? chordLabel;

  @override
  State<SectionTimeline> createState() => _SectionTimelineState();
}

class _SectionTimelineState extends State<SectionTimeline> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));
  ChordTimeline? _timeline;
  ChordChart? _timelineOf;

  @override
  void initState() {
    super.initState();
    if (widget.playing) _ticker.start();
  }

  @override
  void didUpdateWidget(SectionTimeline old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_ticker.isActive) _ticker.start();
    if (!widget.playing && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(_timelineOf, widget.chart)) {
      _timeline = widget.chart.timeline();
      _timelineOf = widget.chart;
    }
    final t = _timeline!;
    return Container(
      decoration: BoxDecoration(
        color: PvColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PvColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(builder: (context, box) {
        final l = SectionTimelineLayout.compute(widget.chart, t, widget.positionSeconds(), box.maxWidth,
            barsVisible: widget.barsVisible);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: 8, child: _Overview(timeline: t, progress: l.progress)),
          Expanded(
            child: Stack(clipBehavior: Clip.hardEdge, children: [
              Positioned.fill(child: CustomPaint(painter: _GridPainter(l))),
              for (final b in l.blocks)
                Positioned(
                  left: b.left,
                  width: b.width,
                  top: 8,
                  bottom: 22,
                  child: _Block(block: b, layout: l),
                ),
              if (widget.chordLabel != null && box.maxHeight >= 110)
                for (final m in l.chords)
                  Positioned(
                    left: m.x + 6,
                    bottom: 28,
                    child: IgnorePointer(
                      child: Text(widget.chordLabel!(m.chord!),
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: m.isCurrent ? FontWeight.w800 : FontWeight.w600,
                            color: m.isCurrent ? PvColors.chordNow : PvColors.textDim,
                          )),
                    ),
                  ),
              Positioned(
                left: l.nowX - 1.5,
                width: 3,
                top: 0,
                bottom: 0,
                child: const ColoredBox(color: PvColors.text),
              ),
            ]),
          ),
        ]);
      }),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.block, required this.layout});
  final SectionBlock block;
  final SectionTimelineLayout layout;

  @override
  Widget build(BuildContext context) {
    final color = sectionColor(block.section.name);
    final now = block.isCurrent;
    // Quanto da seção atual já passou: preenchido mais forte até o agora.
    final done = now
        ? ((layout.beat - block.section.startBeat) / (block.section.endBeat - block.section.startBeat)).clamp(0.0, 1.0)
        : (block.left + block.width <= layout.nowX ? 1.0 : 0.0);
    return Container(
      key: now ? const Key('section-now') : Key('section-block-${block.index}'),
      margin: const EdgeInsets.only(right: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: now ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: now ? color : color.withValues(alpha: 0.45), width: now ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        if (done > 0)
          Positioned.fill(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: done,
              child: ColoredBox(color: color.withValues(alpha: 0.18)),
            ),
          ),
        Padding(
          // O nome fica grudado na borda esquerda da tela quando o começo do bloco já passou.
          padding: EdgeInsets.fromLTRB((8 - block.left).clamp(8.0, block.width), 6, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(block.section.name,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: now ? 24 : 19,
                      fontWeight: now ? FontWeight.w800 : FontWeight.w600,
                      color: now ? PvColors.text : PvColors.textDim,
                    )),
              ),
              Flexible(
                child: Text('${block.bars} comp.',
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                    style: const TextStyle(fontSize: 13, color: PvColors.textDim)),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

/// Grade de compassos: traço em cada um, número a cada 4, embaixo dos blocos.
class _GridPainter extends CustomPainter {
  _GridPainter(this.l);
  final SectionTimelineLayout l;

  @override
  void paint(Canvas canvas, Size size) {
    final thin = Paint()
      ..color = PvColors.line
      ..strokeWidth = 1;
    final strong = Paint()
      ..color = PvColors.textDim
      ..strokeWidth = 1.5;
    for (final b in l.barLines) {
      final major = b.sectionStart || (b.bar - 1) % 4 == 0;
      canvas.drawLine(Offset(b.x, size.height - 20), Offset(b.x, size.height - (major ? 10 : 14)), major ? strong : thin);
      if ((b.bar - 1) % 4 == 0) {
        final tp = TextPainter(
          text: TextSpan(text: '${b.bar}', style: const TextStyle(fontSize: 11, color: PvColors.textDim)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(b.x + 3, size.height - tp.height - 2));
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.l.beat != l.beat || old.l.pxPerBeat != l.pxPerBeat;
}

/// A música inteira numa faixa fina, com as seções e o cursor.
class _Overview extends StatelessWidget {
  const _Overview({required this.timeline, required this.progress});
  final ChordTimeline timeline;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final total = timeline.totalBeats <= 0 ? 1.0 : timeline.totalBeats;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      return Stack(children: [
        for (final s in timeline.sections)
          Positioned(
            left: s.startBeat / total * w,
            width: (s.endBeat - s.startBeat) / total * w,
            top: 0,
            bottom: 0,
            child: Container(
              margin: const EdgeInsets.only(right: 1),
              color: sectionColor(s.name).withValues(alpha: 0.55),
            ),
          ),
        Positioned(left: progress * w - 1, width: 3, top: 0, bottom: 0, child: const ColoredBox(color: PvColors.text)),
      ]);
    });
  }
}
