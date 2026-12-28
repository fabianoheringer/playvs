// Linha do tempo da Montagem (spec 0004, R23): forma de onda da banda, grade de compassos (e de
// tempos com zoom), seções da cifra, o compasso atual destacado e o cursor do que se ouve.
// Clique leva a música para o ponto; arrastar anda na linha; roda do mouse dá zoom (com Shift,
// anda); os botões do canto também dão zoom.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/chord_chart.dart';
import '../../model/waveform.dart';
import '../theme.dart';

/// Janela mostrada ao abrir (segundos), antes de qualquer zoom.
const double kTimelineDefaultSeconds = 30;
const double kTimelineMinSeconds = 2;

/// Trecho visível: [left] segundos na borda esquerda e [seconds] segundos na largura [width].
class TimelineView {
  const TimelineView(this.left, this.seconds, this.width);
  final double left;
  final double seconds;
  final double width;
  double get pixelsPerSecond => width / seconds;
  double xOf(double t) => (t - left) * pixelsPerSecond;
  double tOf(double x) => left + x / pixelsPerSecond;
}

class ArrangeTimeline extends StatefulWidget {
  const ArrangeTimeline({
    super.key,
    required this.totalSeconds,
    required this.position,
    required this.grid,
    required this.waveform,
    required this.waveformNote,
    required this.onSeek,
    this.endSeconds,
    this.enabled = true,
  });

  final double totalSeconds;

  /// Fim marcado da música (spec 0004, R37): o trecho depois fica apagado; nulo = sem fim marcado.
  final double? endSeconds;

  /// O que se ouve agora (segundos).
  final double position;

  /// Cifra (ou só BPM, compasso e início) que dá a grade; nula = sem grade.
  final ChordChart? grid;
  final Waveform? waveform;

  /// Texto no lugar da onda enquanto ela não existe ("lendo...", erro).
  final String? waveformNote;
  final void Function(double seconds) onSeek;
  final bool enabled;

  @override
  State<ArrangeTimeline> createState() => ArrangeTimelineState();
}

class ArrangeTimelineState extends State<ArrangeTimeline> {
  double? _seconds; // zoom; nulo = padrão
  double _left = 0;
  bool _follow = true;
  double? _lastPos;

  // Posição pedida por clique ou arraste: o cursor vai direto para onde a pessoa pôs (sem esperar o
  // motor responder) e a vista não anda por causa do próprio pedido.
  double? _scrubPos;
  DateTime _scrubAt = DateTime(2000);
  DateTime _lastSent = DateTime(2000);
  double? _pendingSend;
  bool _down = false; // botão do mouse apertado: o cursor fica no mouse, sem olhar o motor
  bool _dragActive = false;
  bool get _dragging => _down || _dragActive;

  double get _shownPosition {
    final s = _scrubPos;
    if (s != null && _dragging) return s;
    if (s != null && DateTime.now().difference(_scrubAt) < const Duration(milliseconds: 900) && (widget.position - s).abs() > 0.15) {
      return s;
    }
    return widget.position;
  }

  /// Segundos visíveis agora.
  double get visibleSeconds {
    final total = widget.totalSeconds > 0 ? widget.totalSeconds : kTimelineDefaultSeconds;
    final s = _seconds ?? math.min(kTimelineDefaultSeconds, total);
    return s.clamp(math.min(kTimelineMinSeconds, total), total).toDouble();
  }

  double get left => _left;

  void _clampLeft() {
    final total = widget.totalSeconds;
    final vis = visibleSeconds;
    _left = _left.clamp(0, math.max(0, total - vis)).toDouble();
  }

  /// Zoom por [factor] (> 1 aproxima) mantendo o instante [anchor] no mesmo lugar da tela.
  void zoom(double factor, {double? anchor}) {
    setState(() {
      final before = visibleSeconds;
      final a =
          anchor ??
          ((widget.position >= _left && widget.position <= _left + before) ? widget.position : _left + before / 2);
      final frac = (a - _left) / before;
      _seconds = before / factor;
      final after = visibleSeconds;
      _left = a - frac * after;
      _clampLeft();
    });
  }

  /// Clique ou arraste na linha: mostra o cursor ali na hora e pede o ponto ao motor, no máximo a
  /// cada 80 ms enquanto arrasta (o último ponto sempre vai, ao soltar).
  void _scrub(TimelineView view, double x, {bool last = false}) {
    final t = view.tOf(x).clamp(0, widget.totalSeconds).toDouble();
    setState(() {
      _scrubPos = t;
      _scrubAt = DateTime.now();
    });
    _pendingSend = t;
    if (last || DateTime.now().difference(_lastSent) >= const Duration(milliseconds: 80)) _flushSeek();
  }

  void _endDrag() {
    setState(() {
      _dragActive = false;
      _down = false;
      _scrubAt = DateTime.now();
    });
    _flushSeek();
  }

  void _flushSeek() {
    final t = _pendingSend;
    if (t == null) return;
    _pendingSend = null;
    _lastSent = DateTime.now();
    widget.onSeek(t);
  }

  void fit() => setState(() {
    _seconds = widget.totalSeconds > 0 ? widget.totalSeconds : null;
    _left = 0;
    _follow = true;
  });

  void _followPlayhead() {
    final pos = _shownPosition;
    final last = _lastPos;
    _lastPos = pos;
    final own = DateTime.now().difference(_scrubAt) < const Duration(seconds: 2);
    final jumped = last != null && (pos - last).abs() > 0.3;
    // Um salto que não foi da própria linha (±1 compasso, tocar desta seção) volta a seguir o cursor;
    // clique e arraste na linha nunca mexem na vista.
    if (jumped && !own) _follow = true;
    if (!_follow || own) return;
    // Só acompanha o andar da música (passos pequenos) ou um salto de fora da linha; parado, a vista fica.
    final walking = last != null && pos > last && pos - last <= 0.3;
    final vis = visibleSeconds;
    if ((walking || jumped) && (pos < _left + vis * 0.02 || pos > _left + vis * 0.9)) {
      _left = pos - vis * 0.2;
      _clampLeft();
    }
  }

  @override
  Widget build(BuildContext context) {
    _clampLeft();
    _followPlayhead();
    final grid = widget.grid;
    final currentBar = grid == null ? null : (grid.secondsToBeat(_shownPosition) / grid.beatsPerBar).floor();
    return SizedBox(
      height: 104,
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, box) {
                final view = TimelineView(_left, visibleSeconds, box.maxWidth);
                return Listener(
                  onPointerSignal: (e) {
                    if (e is! PointerScrollEvent) return;
                    final shift = HardwareKeyboard.instance.isShiftPressed;
                    if (shift || e.scrollDelta.dx.abs() > e.scrollDelta.dy.abs()) {
                      final d = shift ? e.scrollDelta.dy : e.scrollDelta.dx;
                      setState(() {
                        _follow = false;
                        _left += d / view.pixelsPerSecond;
                        _clampLeft();
                      });
                    } else if (e.scrollDelta.dy != 0) {
                      zoom(e.scrollDelta.dy < 0 ? 1.25 : 0.8, anchor: view.tOf(e.localPosition.dx));
                    }
                  },
                  child: GestureDetector(
                    key: const Key('arrange-timeline'),
                    behavior: HitTestBehavior.opaque,
                    // Apertar já põe o cursor ali e o segura enquanto o botão está apertado.
                    onTapDown: widget.enabled
                        ? (d) {
                            _down = true;
                            _scrub(view, d.localPosition.dx);
                          }
                        : null,
                    onTapUp: widget.enabled
                        ? (d) {
                            _down = false;
                            _scrub(view, d.localPosition.dx, last: true);
                          }
                        : null,
                    onTapCancel: widget.enabled
                        ? () {
                            if (!_dragActive) setState(() => _down = false);
                          }
                        : null,
                    // Segurar e arrastar leva a barra de posição (ajuste fino); Shift + roda anda a vista.
                    onHorizontalDragStart: widget.enabled
                        ? (d) {
                            _dragActive = true;
                            _scrub(view, d.localPosition.dx);
                          }
                        : null,
                    onHorizontalDragUpdate: widget.enabled ? (d) => _scrub(view, d.localPosition.dx) : null,
                    onHorizontalDragEnd: widget.enabled ? (_) => _endDrag() : null,
                    onHorizontalDragCancel: widget.enabled ? _endDrag : null,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: CustomPaint(
                        key: const Key('arrange-timeline-paint'),
                        size: Size(box.maxWidth, 104),
                        painter: TimelinePainter(
                          view: view,
                          totalSeconds: widget.totalSeconds,
                          endSeconds: widget.endSeconds,
                          position: _shownPosition,
                          grid: grid,
                          waveform: widget.waveform,
                          waveformNote: widget.waveformNote,
                          currentBar: currentBar,
                          textStyle: DefaultTextStyle.of(context).style,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          // Zoom no canto, sem roubar altura da tela.
          Positioned(
            right: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(color: const Color(0xCC0F1216), borderRadius: BorderRadius.circular(6)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      _formatSpan(visibleSeconds),
                      key: const Key('arrange-zoom-label'),
                      style: const TextStyle(color: PvColors.textDim, fontSize: 12),
                    ),
                  ),
                  IconButton(
                    key: const Key('arrange-zoom-out'),
                    tooltip: 'Afastar (roda do mouse; Shift + roda anda)',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => zoom(1 / 1.5),
                    icon: const Icon(Icons.zoom_out, size: 18),
                  ),
                  IconButton(
                    key: const Key('arrange-zoom-in'),
                    tooltip: 'Aproximar (roda do mouse; Shift + roda anda)',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => zoom(1.5),
                    icon: const Icon(Icons.zoom_in, size: 18),
                  ),
                  IconButton(
                    key: const Key('arrange-zoom-fit'),
                    tooltip: 'Ver a música toda',
                    visualDensity: VisualDensity.compact,
                    onPressed: fit,
                    icon: const Icon(Icons.fit_screen, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatSpan(double s) =>
    s >= 60 ? '${(s / 60).toStringAsFixed(1)} min' : '${s.toStringAsFixed(s < 10 ? 1 : 0)} s';

const List<Color> _sectionColors = [
  Color(0xFF2F6F5A),
  Color(0xFF34558C),
  Color(0xFF6B4C8C),
  Color(0xFF8C5A34),
  Color(0xFF7A3B4E),
  Color(0xFF3F6E7A),
];

class TimelinePainter extends CustomPainter {
  TimelinePainter({
    required this.view,
    required this.totalSeconds,
    required this.position,
    required this.grid,
    required this.waveform,
    required this.waveformNote,
    required this.currentBar,
    this.endSeconds,
    this.textStyle = const TextStyle(),
  });

  final TimelineView view;
  final double totalSeconds;
  final double? endSeconds;
  final double position;
  final ChordChart? grid;
  final Waveform? waveform;
  final String? waveformNote;

  /// Compasso (a partir de 0) onde está o cursor; destacado na grade.
  final int? currentBar;

  /// Fonte do app para os números de compasso e os nomes das seções.
  final TextStyle textStyle;

  static const double rulerHeight = 18;
  static const double sectionHeight = 20;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const top = rulerHeight + sectionHeight;
    canvas.drawRect(Offset.zero & size, Paint()..color = PvColors.surfaceHigh);
    canvas.drawRect(Rect.fromLTWH(0, 0, w, top), Paint()..color = PvColors.background);
    // Depois do fim da música.
    final endX = view.xOf(totalSeconds);
    if (endX < w) canvas.drawRect(Rect.fromLTRB(math.max(0, endX), top, w, h), Paint()..color = PvColors.background);

    final g = grid;
    if (g != null) {
      // Antes do 1º compasso, sombreado.
      final startX = view.xOf(g.startSeconds);
      if (startX > 0) {
        canvas.drawRect(Rect.fromLTRB(0, top, math.min(w, startX), h), Paint()..color = const Color(0x55000000));
      }
      // Compasso atual.
      final cb = currentBar;
      if (cb != null && cb >= 0) {
        final x0 = view.xOf(g.barStartSeconds(cb));
        final x1 = view.xOf(g.barStartSeconds(cb + 1));
        canvas.drawRect(Rect.fromLTRB(x0, top, x1, h), Paint()..color = PvColors.accent.withValues(alpha: 0.16));
        canvas.drawRect(
          Rect.fromLTRB(x0, 0, x1, rulerHeight),
          Paint()..color = PvColors.accent.withValues(alpha: 0.35),
        );
      }
      _sections(canvas, g, w);
    }

    _wave(canvas, w, top, h);
    if (g != null) _grid(canvas, g, w, top, h);

    // Depois do fim marcado (R37): apagado, com a linha do fim.
    final end = endSeconds;
    if (end != null) {
      final ex = view.xOf(end);
      if (ex < w) {
        canvas.drawRect(Rect.fromLTRB(math.max(0, ex), 0, w, h), Paint()..color = const Color(0xB30F1216));
        if (ex >= 0) {
          canvas.drawRect(Rect.fromLTWH(ex - 1, 0, 2, h), Paint()..color = const Color(0xFFE5484D));
          _text(canvas, 'Fim', Offset(ex + 4, rulerHeight + 3), maxWidth: 40, size: 12);
        }
      }
    }

    // Cursor.
    final px = view.xOf(position);
    if (px >= -2 && px <= w + 2) {
      canvas.drawRect(Rect.fromLTWH(px - 1, 0, 2, h), Paint()..color = PvColors.text);
      final tri = Path()
        ..moveTo(px - 6, 0)
        ..lineTo(px + 6, 0)
        ..lineTo(px, 8)
        ..close();
      canvas.drawPath(tri, Paint()..color = PvColors.text);
    }
  }

  void _sections(Canvas canvas, ChordChart g, double w) {
    if (g.sections.isEmpty) return;
    final t = g.timeline();
    for (var i = 0; i < t.sections.length; i++) {
      final s = t.sections[i];
      final x0 = view.xOf(g.beatToSeconds(s.startBeat));
      final x1 = view.xOf(g.beatToSeconds(s.endBeat));
      if (x1 < 0 || x0 > w) continue;
      final r = Rect.fromLTRB(x0, rulerHeight, x1, rulerHeight + sectionHeight).deflate(0.5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(3)),
        Paint()..color = _sectionColors[i % _sectionColors.length],
      );
      _text(canvas, s.name, Offset(math.max(x0, 0) + 4, rulerHeight + 3), maxWidth: x1 - math.max(x0, 0) - 6, size: 12);
    }
  }

  void _wave(Canvas canvas, double w, double top, double h) {
    final wf = waveform;
    final mid = (top + h) / 2;
    final half = (h - top) / 2 - 3;
    canvas.drawLine(Offset(0, mid), Offset(w, mid), Paint()..color = PvColors.line);
    if (wf == null) {
      if (waveformNote != null) _text(canvas, waveformNote!, Offset(8, top + 6), maxWidth: w - 16, size: 12, dim: true);
      return;
    }
    final paint = Paint()
      ..color = const Color(0xFF7FA7C9)
      ..strokeWidth = 1;
    final step = 1 / view.pixelsPerSecond;
    for (var x = 0; x < w; x++) {
      final t0 = view.tOf(x.toDouble());
      if (t0 < 0 || t0 >= totalSeconds) continue;
      final v = wf.peakBetween(t0, t0 + step);
      if (v <= 0) continue;
      // Raiz para as partes baixas aparecerem sem a alta estourar.
      final y = math.sqrt(v) * half;
      canvas.drawLine(Offset(x + 0.5, mid - y), Offset(x + 0.5, mid + y), paint);
    }
  }

  void _grid(Canvas canvas, ChordChart g, double w, double top, double h) {
    final first = math.max(0, (g.secondsToBeat(view.left) / g.beatsPerBar).floor());
    // Com mudanças de BPM (spec 0014) o compasso muda de tamanho: densidade pelo da borda esquerda.
    final barSeconds = g.barStartSeconds(first + 1) - g.barStartSeconds(first);
    if (barSeconds <= 0) return;
    final pxPerBar = barSeconds * view.pixelsPerSecond;
    final showBeats = pxPerBar / g.beatsPerBar >= 10;
    // Rótulos a cada 1, 2, 4, 8... compassos, para não encavalar.
    var labelEvery = 1;
    while (pxPerBar * labelEvery < 30) {
      labelEvery *= 2;
    }
    var lineEvery = 1;
    while (pxPerBar * lineEvery < 4) {
      lineEvery *= 2;
    }
    final last = (g.secondsToBeat(view.left + view.seconds) / g.beatsPerBar).ceil();
    final barPaint = Paint()
      ..color = const Color(0xCCDDE3EA)
      ..strokeWidth = 1;
    final beatPaint = Paint()
      ..color = const Color(0x40DDE3EA)
      ..strokeWidth = 1;
    for (var b = first; b <= last; b++) {
      final x = view.xOf(g.barStartSeconds(b));
      if (b % lineEvery == 0 && x >= 0 && x <= w) {
        canvas.drawLine(Offset(x, b % labelEvery == 0 ? 0 : rulerHeight / 2), Offset(x, h), barPaint);
        if (b % labelEvery == 0) {
          _text(canvas, '${b + 1}', Offset(x + 3, 2), maxWidth: pxPerBar * labelEvery - 4, size: 11);
        }
      }
      if (showBeats) {
        for (var k = 1; k < g.beatsPerBar; k++) {
          final bx = view.xOf(g.beatToSeconds((b * g.beatsPerBar + k).toDouble()));
          if (bx >= 0 && bx <= w) canvas.drawLine(Offset(bx, top), Offset(bx, h), beatPaint);
        }
      }
    }
    // Mudanças de BPM (spec 0014): marcador com o novo andamento.
    final tempoPaint = Paint()
      ..color = const Color(0xFFF2B84B)
      ..strokeWidth = 2;
    for (final ch in g.tempoChanges) {
      final x = view.xOf(g.barStartSeconds(ch.bar));
      if (x < 0 || x > w) continue;
      canvas.drawLine(Offset(x, 0), Offset(x, h), tempoPaint);
      _text(canvas, '♩ ${ch.bpm == ch.bpm.roundToDouble() ? ch.bpm.round() : ch.bpm}', Offset(x + 3, rulerHeight / 2),
          maxWidth: 60, size: 11);
    }
  }

  void _text(Canvas canvas, String s, Offset at, {required double maxWidth, double size = 12, bool dim = false}) {
    if (maxWidth < 8) return;
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: textStyle.copyWith(color: dim ? PvColors.textDim : PvColors.text, fontSize: size),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(TimelinePainter old) => true;
}
