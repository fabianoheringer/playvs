// Sinal sintético de acordes, a mesma fórmula do `synth` em tools/btc-convert/reference.py:
// acordes de 2,5 s (notas MIDI), 6 harmônicos com amplitude 1/h, queda exp(-0,4 τ) e ruído LCG.
import 'dart:math' as math;
import 'dart:typed_data';

Float32List synthChords(List<List<int>> chords, {int rate = 22050, double seconds = 2.5}) {
  final seg = (rate * seconds).floor();
  final n = seg * chords.length;
  final y = Float32List(n);
  for (var c = 0; c < chords.length; c++) {
    final fs = [for (final p in chords[c]) 440.0 * math.pow(2.0, (p - 69) / 12.0)];
    for (var i = 0; i < seg; i++) {
      final idx = c * seg + i;
      final t = idx / rate;
      final tau = t - c * seconds;
      var acc = 0.0;
      for (final f in fs) {
        for (var h = 1; h <= 6; h++) {
          if (h * f < rate / 2) acc += math.sin(2 * math.pi * h * f * t) / h;
        }
      }
      y[idx] = 0.08 * acc * math.exp(-0.4 * tau);
    }
  }
  var x = 1;
  for (var i = 0; i < n; i++) {
    x = (1103515245 * x + 12345) % 2147483648;
    y[i] = y[i] + (x / 2147483648.0 - 0.5) * 0.002;
  }
  return y;
}
