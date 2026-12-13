// CQT de entrada do BTC (spec 0008, "Entrada"; R14): o mesmo que o BTC calcula com
// `librosa.cqt(y, sr=22050, n_bins=144, bins_per_octave=24, hop_length=2048)` em blocos de 10 s.
//
// Segue o algoritmo do librosa: os filtros de cada oitava (Hann, normalizados pela soma) são
// aplicados no espectro de quadros centrados (zeros nas bordas), com 1% da energia de cada filtro
// descartada como no librosa (`sparsity=0.01`); o sinal desce uma oitava por vez (passa-baixa
// Kaiser parecido com o soxr_hq) e o resultado é dividido pela raiz do comprimento de cada filtro. Uma redução de 2x
// antes de tudo (o filtro mais agudo fica abaixo de 2,1 kHz), como o `__early_downsample` do
// librosa.
import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_analysis.dart' show fft;

const int kCqtRate = 22050;
const int kCqtHop = 2048;
const int kCqtBins = 144;
const int kCqtBinsPerOctave = 24;
const int kCqtOctaves = kCqtBins ~/ kCqtBinsPerOctave;

/// Amostras de um bloco de 10 s a 22.050 Hz.
const int kCqtBlockSamples = kCqtRate * 10;

/// Nota C1, a primeira do CQT.
const double kCqtFmin = 32.70319566257483;

class _Octave {
  _Octave(this.n, this.firstBin, this.kernels);
  final int n; // tamanho da FFT
  final int firstBin;

  /// Para cada bin: índices e valores complexos do filtro no espectro (só o que não é zero).
  final List<({Int32List idx, Float64List re, Float64List im, double scale})> kernels;
}

class ChordCqt {
  ChordCqt._(this._octaves, this._halfBand);

  factory ChordCqt() {
    final freqs = [for (var k = 0; k < kCqtBins; k++) kCqtFmin * math.pow(2.0, k / kCqtBinsPerOctave)];
    final logf = [for (final f in freqs) math.log(f) / math.ln2];
    final alpha = List<double>.filled(kCqtBins, 0);
    for (var k = 0; k < kCqtBins; k++) {
      final double bpo;
      if (k == 0) {
        bpo = 1 / (logf[1] - logf[0]);
      } else if (k == kCqtBins - 1) {
        bpo = 1 / (logf[k] - logf[k - 1]);
      } else {
        bpo = 2 / (logf[k + 1] - logf[k - 1]);
      }
      final r = math.pow(2.0, 2 / bpo).toDouble();
      alpha[k] = (r - 1) / (r + 1);
    }
    // Depois da redução inicial, a oitava mais aguda roda a 11.025 Hz.
    var sr = kCqtRate / 2.0;
    final octaves = <_Octave>[];
    for (var o = 0; o < kCqtOctaves; o++) {
      final first = kCqtBins - kCqtBinsPerOctave * (o + 1);
      final lengths = [for (var k = first; k < first + kCqtBinsPerOctave; k++) (1 / alpha[k]) * sr / freqs[k]];
      final maxLen = lengths.reduce(math.max);
      final n = math.pow(2, (math.log(maxLen) / math.ln2).ceil()).toInt();
      final kernels = <({Int32List idx, Float64List re, Float64List im, double scale})>[];
      for (var j = 0; j < kCqtBinsPerOctave; j++) {
        final k = first + j;
        final len = lengths[j];
        // np.arange(-len // 2, len // 2): floor(-len/2) até antes de floor(len/2).
        final start = (-len / 2).floor();
        final end = (len / 2).floor();
        final count = end - start;
        final re = Float64List(n), im = Float64List(n);
        final off = (n - count) ~/ 2;
        var norm = 0.0;
        final w = Float64List(count);
        for (var i = 0; i < count; i++) {
          w[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / count); // Hann periódica
          norm += w[i];
        }
        for (var i = 0; i < count; i++) {
          final ph = 2 * math.pi * freqs[k] * (start + i) / sr;
          final a = w[i] / norm * (len / n);
          re[off + i] = a * math.cos(ph);
          im[off + i] = a * math.sin(ph);
        }
        fft(re, im);
        // Só as frequências não negativas, e sem o 1% de menor magnitude (como sparsify_rows).
        final half = n ~/ 2 + 1;
        final mags = Float64List(half);
        var total = 0.0;
        for (var f = 0; f < half; f++) {
          mags[f] = math.sqrt(re[f] * re[f] + im[f] * im[f]);
          total += mags[f];
        }
        final sorted = Float64List.fromList(mags)..sort();
        var cum = 0.0;
        var th = sorted.last;
        for (var i = 0; i < half; i++) {
          cum += sorted[i] / total;
          if (cum >= 0.01) {
            th = sorted[i];
            break;
          }
        }
        final keep = <int>[for (var f = 0; f < half; f++) if (mags[f] >= th) f];
        // Escala: raiz de (22050 / taxa da oitava) / raiz do comprimento na taxa de 11.025 Hz.
        final lenAtTop = (1 / alpha[k]) * (kCqtRate / 2.0) / freqs[k];
        final scale = math.sqrt(kCqtRate / 2.0 / sr) / math.sqrt(lenAtTop);
        kernels.add((
          idx: Int32List.fromList(keep),
          re: Float64List.fromList([for (final f in keep) re[f]]),
          im: Float64List.fromList([for (final f in keep) im[f]]),
          scale: scale,
        ));
      }
      octaves.add(_Octave(n, first, kernels));
      sr /= 2;
    }
    return ChordCqt._(octaves, _makeHalfBand());
  }

  final List<_Octave> _octaves;
  final Float64List _halfBand;

  /// Número de quadros de um bloco de [samples] amostras.
  static int framesFor(int samples) => 1 + samples ~/ kCqtHop;

  /// Magnitude do CQT de um bloco (a 22.050 Hz), [quadros × 144].
  Float32List block(Float32List y) {
    final frames = framesFor(y.length);
    final out = Float32List(frames * kCqtBins);
    var sig = _down2(Float64List.fromList(y));
    var hop = kCqtHop ~/ 2;
    for (var o = 0; o < _octaves.length; o++) {
      final oct = _octaves[o];
      final n = oct.n;
      final re = Float64List(n), im = Float64List(n);
      for (var m = 0; m < frames; m++) {
        final c = m * hop;
        re.fillRange(0, n, 0);
        im.fillRange(0, n, 0);
        final s0 = c - n ~/ 2;
        for (var i = 0; i < n; i++) {
          final s = s0 + i;
          if (s >= 0 && s < sig.length) re[i] = sig[s];
        }
        fft(re, im);
        for (var j = 0; j < oct.kernels.length; j++) {
          final kr = oct.kernels[j];
          var ar = 0.0, ai = 0.0;
          for (var q = 0; q < kr.idx.length; q++) {
            final f = kr.idx[q];
            ar += kr.re[q] * re[f] - kr.im[q] * im[f];
            ai += kr.re[q] * im[f] + kr.im[q] * re[f];
          }
          out[m * kCqtBins + oct.firstBin + j] = math.sqrt(ar * ar + ai * ai) * kr.scale;
        }
      }
      if (o < _octaves.length - 1) {
        sig = _down2(sig);
        hop ~/= 2;
      }
    }
    return out;
  }

  /// Desce para a metade da taxa mantendo a energia (× √2), como o `resample(..., scale=True)`
  /// do librosa. Passa-baixa de 255 coeficientes (Kaiser β 12, corte em 0,239 da taxa de entrada):
  /// passa até ~91% da nova Nyquist e corta antes dela, perto do soxr_hq que o librosa usa.
  Float64List _down2(Float64List x) {
    final h = _halfBand;
    final half = h.length ~/ 2;
    final out = Float64List((x.length + 1) ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final c = 2 * i;
      var acc = 0.0;
      final lo = math.max(0, c - half), hi = math.min(x.length - 1, c + half);
      for (var s = lo; s <= hi; s++) {
        acc += h[s - c + half] * x[s];
      }
      out[i] = acc * math.sqrt2;
    }
    return out;
  }

  static Float64List _makeHalfBand() {
    const n = 255;
    const half = n ~/ 2;
    const fc = 0.239;
    const beta = 12.0;
    final h = Float64List(n);
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final m = (i - half).toDouble();
      final x = 2 * fc * m;
      final sinc = m == 0 ? 1.0 : math.sin(math.pi * x) / (math.pi * x);
      final r = m / half;
      final w = _besselI0(beta * math.sqrt(math.max(0, 1 - r * r))) / _besselI0(beta);
      h[i] = 2 * fc * sinc * w;
      sum += h[i];
    }
    for (var i = 0; i < n; i++) {
      h[i] /= sum;
    }
    return h;
  }

  static double _besselI0(double x) {
    var sum = 1.0, term = 1.0;
    for (var k = 1; k < 50; k++) {
      term *= (x / (2 * k)) * (x / (2 * k));
      sum += term;
      if (term < 1e-12 * sum) break;
    }
    return sum;
  }
}
