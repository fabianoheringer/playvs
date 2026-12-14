// Medidor de nível vertical (spec 0004, R34): barra do RMS, traço do pico e escala em dBFS de
// -60 a +6. Verde até -18 dBFS, amarelo até -6, vermelho acima; acima de 0 dBFS a saída corta.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../theme.dart';

const double kMeterFloorDb = -60;
const double kMeterTopDb = 6;

/// Posição de [db] na escala, de 0 (piso) a 1 (topo).
double meterFraction(double db) {
  if (db.isNaN || db <= kMeterFloorDb) return 0;
  if (db >= kMeterTopDb) return 1;
  return (db - kMeterFloorDb) / (kMeterTopDb - kMeterFloorDb);
}

/// Texto do pico: "-12.3", "-∞" no silêncio, com sinal + acima de 0.
String peakText(Level l) {
  final db = l.peakDb;
  if (db < -99) return '-∞';
  return '${db > 0 ? '+' : ''}${db.toStringAsFixed(1)}';
}

class LevelMeter extends StatelessWidget {
  const LevelMeter({super.key, required this.level, this.width = 12});
  final Level level;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: CustomPaint(painter: _MeterPainter(level), size: Size(width, double.infinity)),
      );
}

class _MeterPainter extends CustomPainter {
  _MeterPainter(this.level);
  final Level level;

  static const _green = PvColors.accent;
  static const _yellow = PvColors.warning;
  static const _red = PvColors.error;

  double _y(Size size, double db) => size.height * (1 - meterFraction(db));

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)), Paint()..color = PvColors.surface);
    // Barra do RMS em três faixas de cor.
    final top = _y(size, level.rmsDb);
    for (final (from, to, color) in [
      (kMeterFloorDb, -18.0, _green),
      (-18.0, -6.0, _yellow),
      (-6.0, kMeterTopDb, _red),
    ]) {
      final yFrom = _y(size, from);
      final yTo = math.max(_y(size, to), top);
      if (yTo < yFrom) canvas.drawRect(Rect.fromLTRB(1, yTo, size.width - 1, yFrom), Paint()..color = color);
    }
    // Traço do pico.
    if (level.peak > 0) {
      final db = level.peakDb;
      final y = _y(size, db).clamp(0.0, size.height - 2);
      final color = db > 0 ? _red : (db > -6 ? _yellow : Colors.white);
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 2), Paint()..color = color);
    }
    // Marca de 0 dBFS.
    final zero = _y(size, 0);
    canvas.drawRect(Rect.fromLTWH(0, zero, size.width, 1), Paint()..color = PvColors.textDim.withValues(alpha: 0.6));
  }

  @override
  bool shouldRepaint(_MeterPainter old) => old.level.peak != level.peak || old.level.rms != level.rms;
}
