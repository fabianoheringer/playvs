// Knob de ganho de entrada do stem (spec 0004, R35): arrastar para cima ou para baixo muda 0,5 dB
// a cada 2 px; dois toques voltam a 0 dB; a roda do mouse muda 0,5 dB por passo.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class GainKnob extends StatefulWidget {
  const GainKnob({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.size = 40,
  });
  final double value;
  final double min;
  final double max;

  /// Nulo: desligado (mix travada).
  final ValueChanged<double>? onChanged;
  final double size;

  @override
  State<GainKnob> createState() => _GainKnobState();
}

class _GainKnobState extends State<GainKnob> {
  static const double _dbPerPixel = 0.25;
  double _drag = 0;

  void _set(double db) {
    final v = ((db.clamp(widget.min, widget.max)) * 2).round() / 2;
    if (v != widget.value) widget.onChanged?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    return Listener(
      onPointerSignal: (e) {
        if (!enabled || e is! PointerScrollEvent) return;
        // Pelo resolvedor: com o ponteiro no knob, a roda muda o ganho e não rola o Mixer.
        GestureBinding.instance.pointerSignalResolver.register(e, (_) {
          _set(widget.value + (e.scrollDelta.dy < 0 ? 0.5 : -0.5));
        });
      },
      child: GestureDetector(
        onDoubleTap: enabled ? () => _set(0) : null,
        onVerticalDragStart: enabled ? (_) => _drag = widget.value : null,
        onVerticalDragUpdate: enabled
            ? (d) {
                _drag = (_drag - d.delta.dy * _dbPerPixel).clamp(widget.min, widget.max);
                _set(_drag);
              }
            : null,
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(painter: _KnobPainter(widget.value, widget.min, widget.max, enabled)),
        ),
      ),
    );
  }
}

class _KnobPainter extends CustomPainter {
  _KnobPainter(this.value, this.min, this.max, this.enabled);
  final double value, min, max;
  final bool enabled;

  // Arco de 270°, começando embaixo à esquerda.
  static const double _start = math.pi * 0.75;
  static const double _sweep = math.pi * 1.5;

  double _angle(double db) => _start + _sweep * (db - min) / (max - min);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 3;
    final rect = Rect.fromCircle(center: c, radius: r);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = PvColors.line;
    canvas.drawArc(rect, _start, _sweep, false, track);
    final color = !enabled
        ? PvColors.textDim
        : value > 0
            ? PvColors.warning
            : PvColors.chordNext;
    final zero = _angle(0);
    final now = _angle(value);
    canvas.drawArc(rect, math.min(zero, now), (now - zero).abs(), false, track..color = color);
    canvas.drawCircle(c, r - 6, Paint()..color = PvColors.surface);
    final tip = c + Offset(math.cos(now), math.sin(now)) * (r - 8);
    canvas.drawLine(c, tip, Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = color);
  }

  @override
  bool shouldRepaint(_KnobPainter old) => old.value != value || old.enabled != enabled;
}
