// Linha do tempo das seções no Palco (spec 0004, R25), no estilo do Playback: o agora fica parado
// a 20% da largura e as seções andam da direita para a esquerda, 16 compassos à frente, com a
// grade de compassos embaixo e uma faixa fina com a música inteira em cima.
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/chord_chart.dart';
import '../../model/waveform.dart';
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

  /// Quanto da música já passou, de 0 a 1.
  final double progress;

  /// De quantos em quantos compassos a régua escreve o número (os que cabem sem encostar).
  int get labelEvery {
    for (final n in const [1, 2, 4, 8, 16, 32]) {
      if (n * pxPerBar >= 30) return n;
    }
    return 64;
  }

  double get pxPerBar => pxPerBeat * beatsPerBar;

  static SectionTimelineLayout compute(ChordChart chart, ChordTimeline t, double seconds, double width,
      {int barsVisible = 16, double nowFraction = 0.2, double panBeats = 0, double? barsVisibleExact}) {
    final beat = chart.secondsToBeat(seconds);
    final bpb = chart.beatsPerBar;
    final nowX0 = width * nowFraction;
    final pxPerBeat = (width - nowX0) / ((barsVisibleExact ?? barsVisible.toDouble()) * bpb);
    // Perto do começo o início do áudio fica colado na borda esquerda (sem vazio antes dele) e o
    // cursor é que anda até a linha do agora; depois a linha do tempo rola com a música.
    final audioStartX = nowX0 + (chart.secondsToBeat(0) - beat) * pxPerBeat;
    final nowXBase = audioStartX > 0 ? nowX0 - audioStartX : nowX0;
    // Com a visão deslocada à mão (panBeats), a linha do agora sai do lugar e anda com a música.
    double xOf(double b) => nowXBase + (b - beat - panBeats) * pxPerBeat;
    final nowX = xOf(beat);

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
    this.waveform,
    this.onSection,
    this.pendingSection,
    this.pendingStartBeat,
    this.doubleTapToSelect = false,
  });

  final ChordChart chart;

  /// Onda da banda (a mesma da Montagem), desenhada atrás das seções; sem ela, só os blocos.
  final Waveform? waveform;

  /// Toque num bloco: troca para a seção quando a atual terminar. Sem isso, os blocos são só visuais.
  final void Function(String name, double startBeat)? onSection;

  /// Seção já pedida e esperando o fim do compasso.
  final String? pendingSection;

  /// Começo da repetição escolhida; sem ele, todas as seções de mesmo nome aparecem marcadas.
  final double? pendingStartBeat;

  /// Com o Solo ligado, escolher a seção pede dois toques (um só pode ser um esbarrão ao navegar).
  final bool doubleTapToSelect;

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

  /// Deslocamento da visão em tempos (0 = seguindo a música) e zoom em compassos visíveis.
  double _pan = 0;
  double? _bars;
  double _scaleStartBars = 16;
  double get _barsNow => _bars ?? widget.barsVisible.toDouble();

  void _zoom(double bars) => setState(() => _bars = bars.clamp(4.0, 64.0));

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
            barsVisible: widget.barsVisible, barsVisibleExact: _barsNow, panBeats: _pan);
        const rulerH = 18.0;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: GestureDetector(
             behavior: HitTestBehavior.translucent,
             onScaleStart: (_) => _scaleStartBars = _barsNow,
             onScaleUpdate: (d) {
               final beats = -d.focalPointDelta.dx / l.pxPerBeat;
               setState(() {
                 if (d.pointerCount > 1 && d.horizontalScale > 0) _bars = (_scaleStartBars / d.horizontalScale).clamp(4.0, 64.0);
                 _pan += beats;
               });
             },
             child: Stack(clipBehavior: Clip.hardEdge, children: [
              Positioned.fill(child: CustomPaint(painter: _GridPainter(l, {for (final ch in widget.chart.tempoChanges) ch.bar: ch.bpm}))),
              if (widget.waveform != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: rulerH,
                  bottom: 0,
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const Key('timeline-wave'),
                      painter: _WavePainter(widget.chart, widget.waveform!, l),
                    ),
                  ),
                ),
              for (final b in l.blocks)
                Positioned(
                  left: b.left,
                  width: b.width,
                  top: rulerH,
                  bottom: 0,
                  child: GestureDetector(
                    key: Key('timeline-section-${b.index}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onSection == null || widget.doubleTapToSelect ? null : () => widget.onSection!(b.section.name, b.section.startBeat),
                    onDoubleTap:
                        widget.onSection == null || !widget.doubleTapToSelect ? null : () => widget.onSection!(b.section.name, b.section.startBeat),
                    child: _Block(block: b, layout: l, pending: widget.pendingSection == b.section.name &&
                        (widget.pendingStartBeat == null || (widget.pendingStartBeat! - b.section.startBeat).abs() < 0.01)),
                  ),
                ),
              if (widget.chordLabel != null && box.maxHeight >= 110)
                for (final m in _spaced(l.chords, widget.chordLabel!))
                  Positioned(
                    left: m.x + 6,
                    bottom: 6,
                    child: IgnorePointer(
                      child: Text(widget.chordLabel!(m.chord!),
                          style: TextStyle(
                            fontSize: 14,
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
              Positioned(
                right: 6,
                top: rulerH + 4,
                child: Row(children: [
                  if (_pan != 0)
                    _MiniBtn(
                        key: const Key('timeline-follow'),
                        label: 'Seguir',
                        onTap: () => setState(() => _pan = 0)),
                  _MiniBtn(key: const Key('timeline-zoom-out'), label: '−', onTap: () => _zoom(_barsNow * 1.5)),
                  _MiniBtn(key: const Key('timeline-zoom-in'), label: '+', onTap: () => _zoom(_barsNow / 1.5)),
                ]),
              ),
            ]),
          )),
        ]);
      }),
    );
  }
}

/// Onda da banda atrás dos blocos: um traço por coluna de pixels, espelhado no meio da faixa.
class _WavePainter extends CustomPainter {
  _WavePainter(this.chart, this.wave, this.l);
  final ChordChart chart;
  final Waveform wave;
  final SectionTimelineLayout l;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = PvColors.text.withValues(alpha: 0.28)
      ..strokeWidth = 1.5;
    final mid = size.height * 0.5;
    final amp = size.height * 0.28; // 30% menor que antes (0,4), no centro
    for (var x = 0.0; x < size.width; x += 2) {
      final b0 = l.beat + (x - l.nowX) / l.pxPerBeat;
      final b1 = l.beat + (x + 2 - l.nowX) / l.pxPerBeat;
      final v = wave.peakBetween(chart.beatToSeconds(b0), chart.beatToSeconds(b1));
      if (v <= 0) continue;
      final h = math.max(1.0, v * amp);
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.l.beat != l.beat || old.wave != wave || old.l.pxPerBeat != l.pxPerBeat;
}

class _Block extends StatelessWidget {
  const _Block({required this.block, required this.layout, this.pending = false});
  final bool pending;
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
        border: Border.all(
            color: pending ? PvColors.accent : (now ? color : color.withValues(alpha: 0.45)),
            width: now || pending ? 2 : 1),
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
                      fontSize: now ? 20 : 17,
                      fontWeight: now ? FontWeight.w800 : FontWeight.w600,
                      color: now ? PvColors.text : PvColors.textDim,
                    )),
              ),
              Flexible(
                child: Text(pending ? 'no fim da seção' : '${block.bars} comp.',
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
  _GridPainter(this.l, [this.tempo = const {}]);
  final SectionTimelineLayout l;

  /// Compasso (a partir de 0) onde o BPM muda e o BPM novo: a grade mostra "BPM" nesse compasso.
  final Map<int, double> tempo;

  @override
  void paint(Canvas canvas, Size size) {
    final thin = Paint()
      ..color = PvColors.line
      ..strokeWidth = 1;
    final strong = Paint()
      ..color = PvColors.textDim
      ..strokeWidth = 1.5;
    final faint = Paint()
      ..color = PvColors.line.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    final bold = Paint()
      ..color = PvColors.textDim.withValues(alpha: 0.5)
      ..strokeWidth = 1.5;
    for (final b in l.barLines) {
      final every = l.labelEvery;
      final major = b.sectionStart || (b.bar - 1) % every == 0;
      canvas.drawLine(Offset(b.x, 18), Offset(b.x, size.height), b.sectionStart || major ? bold : faint);
      canvas.drawLine(Offset(b.x, 18), Offset(b.x, major ? 8 : 12), major ? strong : thin);
      final bpm = tempo[b.bar - 1];
      if (bpm != null) canvas.drawLine(Offset(b.x, 0), Offset(b.x, size.height), Paint()..color = PvColors.warning..strokeWidth = 2);
      if ((b.bar - 1) % every == 0 || bpm != null) {
        final tp = TextPainter(
          text: TextSpan(
              text: bpm == null ? '${b.bar}' : '${b.bar} · ${bpm.toStringAsFixed(bpm == bpm.roundToDouble() ? 0 : 1)} BPM',
              style: TextStyle(fontSize: 11, color: bpm == null ? PvColors.textDim : PvColors.warning,
                  fontWeight: bpm == null ? FontWeight.normal : FontWeight.w700)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(b.x + 3, 0));
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.tempo.toString() != tempo.toString() || old.l.beat != l.beat || old.l.pxPerBeat != l.pxPerBeat || old.l.nowX != l.nowX;
}

/// Só os acordes que cabem sem encostar no anterior (na música inteira os blocos são estreitos).
List<ChordMark> _spaced(List<ChordMark> marks, String Function(String) label) {
  final out = <ChordMark>[];
  var lastX = -1e9;
  for (final m in marks) {
    if (m.isCurrent || m.x >= lastX) {
      out.add(m);
      lastX = m.x + label(m.chord!).length * 8.5 + 16; // largura aproximada do texto

    }
  }
  return out;
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          margin: const EdgeInsets.only(left: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: PvColors.surface.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: PvColors.line),
          ),
          child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PvColors.text)),
        ),
      );
}
