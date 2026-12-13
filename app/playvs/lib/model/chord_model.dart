// Rede neural BTC de reconhecimento de acordes, em Dart puro (spec 0008, ADR-008).
//
// Porte da inferência do `btc_model.py` de https://github.com/jayg996/BTC-ISMIR19 (licença MIT,
// Copyright (c) 2019 Jonggwon Park), versão de vocabulário grande: 170 classes. A entrada é um
// bloco de 108 quadros de CQT (144 bins, log e normalizado); a saída, os logits por quadro.
//
// O que o porte reproduz, e que difere de um transformer comum:
// - projeção de entrada sem viés e sinal de posição com seno e cosseno concatenados (não
//   intercalados), escala máxima 1e4;
// - 8 camadas bidirecionais: um bloco de atenção que só olha para trás (máscara causal) e outro
//   que só olha para frente, juntados por Linear(256 → 128);
// - FFN de duas Conv1d de núcleo 3 com zeros nas bordas do bloco, com ReLU depois das duas;
// - LayerNorm própria: gamma · (x − média) / (desvio sem viés + 1e-6) + beta.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Licença do BTC, que vai junto com o app (registrada em main.dart, ADR-008).
const String kBtcLicense = r'''
MIT License

Copyright (c) 2019 Jonggwon Park

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
''';

const int kBtcFrames = 108;
const int kBtcBins = 144;
const int kBtcClasses = 170;
const int _hidden = 128;
const int _heads = 4;
const int _layers = 8;
const int _headDim = _hidden ~/ _heads;

/// Duração de um quadro do BTC: 10 s divididos em 108 quadros (como no `test.py` do BTC).
const double kBtcFrameSeconds = 10.0 / kBtcFrames;

class ChordModelError implements Exception {
  ChordModelError(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Block {
  _Block(Map<String, Float32List> t, String p)
      : wq = t['$p.multi_head_attention.query_linear.weight']!,
        wk = t['$p.multi_head_attention.key_linear.weight']!,
        wv = t['$p.multi_head_attention.value_linear.weight']!,
        wo = t['$p.multi_head_attention.output_linear.weight']!,
        c1w = t['$p.positionwise_convolution.layers.0.conv.weight']!,
        c1b = t['$p.positionwise_convolution.layers.0.conv.bias']!,
        c2w = t['$p.positionwise_convolution.layers.1.conv.weight']!,
        c2b = t['$p.positionwise_convolution.layers.1.conv.bias']!,
        lnMhaG = t['$p.layer_norm_mha.gamma']!,
        lnMhaB = t['$p.layer_norm_mha.beta']!,
        lnFfnG = t['$p.layer_norm_ffn.gamma']!,
        lnFfnB = t['$p.layer_norm_ffn.beta']!,
        c1t = _convTaps(t['$p.positionwise_convolution.layers.0.conv.weight']!),
        c2t = _convTaps(t['$p.positionwise_convolution.layers.1.conv.weight']!);
  final Float32List wq, wk, wv, wo, c1w, c1b, c2w, c2b, lnMhaG, lnMhaB, lnFfnG, lnFfnB;

  /// Pesos da Conv1d separados por posição do núcleo: [k][saída][entrada], para o produto
  /// contíguo.
  final List<Float32List> c1t, c2t;
}

List<Float32List> _convTaps(Float32List w) {
  // w: [saída][entrada][3]
  return [
    for (var k = 0; k < 3; k++)
      Float32List.fromList([
        for (var o = 0; o < _hidden; o++)
          for (var i = 0; i < _hidden; i++) w[(o * _hidden + i) * 3 + k],
      ]),
  ];
}

class _Layer {
  _Layer(Map<String, Float32List> t, String p)
      : fwd = _Block(t, '$p.attn_block'),
        bwd = _Block(t, '$p.backward_attn_block'),
        linW = t['$p.linear.weight']!,
        linB = t['$p.linear.bias']!;
  final _Block fwd, bwd;
  final Float32List linW, linB;
}

class ChordModel {
  ChordModel._(this.mean, this.std, Map<String, Float32List> t)
      : _emb = t['self_attn_layers.embedding_proj.weight']!,
        _lnG = t['self_attn_layers.layer_norm.gamma']!,
        _lnB = t['self_attn_layers.layer_norm.beta']!,
        _outW = t['output_layer.output_projection.weight']!,
        _outB = t['output_layer.output_projection.bias']!,
        _layersList = [
          for (var l = 0; l < _layers; l++) _Layer(t, 'self_attn_layers.self_attn_layers.$l'),
        ],
        _timing = _timingSignal();

  /// Média e desvio da normalização da entrada (do checkpoint).
  final double mean;
  final double std;
  final Float32List _emb, _lnG, _lnB, _outW, _outB;
  final List<_Layer> _layersList;
  final Float32List _timing;

  static const List<int> magic = [0x50, 0x56, 0x42, 0x54, 0x43, 0, 0, 1]; // "PVBTC\0\0\1"

  static ChordModel loadFile(String path) => fromBytes(File(path).readAsBytesSync());

  /// Lê o formato de `tools/btc-convert/convert.py`.
  static ChordModel fromBytes(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    var o = 0;
    if (bytes.length < 28) throw ChordModelError('arquivo de pesos curto demais');
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) throw ChordModelError('não é um arquivo de pesos do BTC');
    }
    o = 8;
    final mean = bd.getFloat64(o, Endian.little);
    final std = bd.getFloat64(o + 8, Endian.little);
    o += 16;
    final n = bd.getUint32(o, Endian.little);
    o += 4;
    final tensors = <String, Float32List>{};
    try {
      for (var k = 0; k < n; k++) {
        final nl = bd.getUint16(o, Endian.little);
        o += 2;
        final name = String.fromCharCodes(bytes, o, o + nl);
        o += nl;
        final nd = bytes[o];
        o += 1;
        var count = 1;
        for (var d = 0; d < nd; d++) {
          count *= bd.getUint32(o, Endian.little);
          o += 4;
        }
        final data = Float32List(count);
        for (var i = 0; i < count; i++) {
          data[i] = bd.getFloat32(o, Endian.little);
          o += 4;
        }
        tensors[name] = data;
      }
    } on RangeError {
      throw ChordModelError('arquivo de pesos cortado');
    }
    try {
      final m = ChordModel._(mean, std, tensors);
      if (m._emb.length != _hidden * kBtcBins || m._outW.length != kBtcClasses * _hidden) {
        throw ChordModelError('pesos com tamanho inesperado');
      }
      return m;
    } on TypeError {
      throw ChordModelError('faltam tensores no arquivo de pesos');
    }
  }

  /// Logits [108 × 170] para um bloco [108 × 144] já normalizado.
  Float32List forward(Float32List input) {
    const t = kBtcFrames;
    var x = Float32List(t * _hidden);
    _matmulT(input, t, kBtcBins, _emb, _hidden, x);
    for (var i = 0; i < x.length; i++) {
      x[i] += _timing[i];
    }
    final cat = Float32List(t * 2 * _hidden);
    for (final layer in _layersList) {
      final f = _block(x, layer.fwd, causal: true);
      final b = _block(x, layer.bwd, causal: false);
      for (var r = 0; r < t; r++) {
        cat.setRange(r * 2 * _hidden, r * 2 * _hidden + _hidden, f, r * _hidden);
        cat.setRange(r * 2 * _hidden + _hidden, (r + 1) * 2 * _hidden, b, r * _hidden);
      }
      final y = Float32List(t * _hidden);
      _matmulT(cat, t, 2 * _hidden, layer.linW, _hidden, y, bias: layer.linB);
      x = y;
    }
    final xn = _layerNorm(x, _lnG, _lnB);
    final logits = Float32List(t * kBtcClasses);
    _matmulT(xn, t, _hidden, _outW, kBtcClasses, logits, bias: _outB);
    return logits;
  }

  Float32List _block(Float32List x, _Block bl, {required bool causal}) {
    const t = kBtcFrames;
    final xn = _layerNorm(x, bl.lnMhaG, bl.lnMhaB);
    final q = Float32List(t * _hidden), k = Float32List(t * _hidden), v = Float32List(t * _hidden);
    _matmulT(xn, t, _hidden, bl.wq, _hidden, q);
    _matmulT(xn, t, _hidden, bl.wk, _hidden, k);
    _matmulT(xn, t, _hidden, bl.wv, _hidden, v);
    final scale = math.pow(_headDim, -0.5).toDouble();
    for (var i = 0; i < q.length; i++) {
      q[i] *= scale;
    }
    const d4 = _headDim ~/ 4;
    final q4 = Float32x4List.view(q.buffer);
    final k4 = Float32x4List.view(k.buffer);
    final v4 = Float32x4List.view(v.buffer);
    final ctx = Float32List(t * _hidden);
    final ctx4 = Float32x4List.view(ctx.buffer);
    final w = Float64List(t);
    for (var h = 0; h < _heads; h++) {
      final off = h * _headDim;
      for (var i = 0; i < t; i++) {
        // Máscara causal: o bloco "para frente" vê só s ≤ i; o "para trás", só s ≥ i.
        final s0 = causal ? 0 : i;
        final s1 = causal ? i : t - 1;
        var mx = double.negativeInfinity;
        final qi = (i * _hidden + off) ~/ 4;
        for (var s = s0; s <= s1; s++) {
          final ks = (s * _hidden + off) ~/ 4;
          var acc = Float32x4.zero();
          for (var c = 0; c < d4; c++) {
            acc += q4[qi + c] * k4[ks + c];
          }
          final d = acc.x + acc.y + acc.z + acc.w;
          w[s] = d;
          if (d > mx) mx = d;
        }
        var sum = 0.0;
        for (var s = s0; s <= s1; s++) {
          final e = math.exp(w[s] - mx);
          w[s] = e;
          sum += e;
        }
        final ci = (i * _hidden + off) ~/ 4;
        var c0 = Float32x4.zero(), c1 = c0, c2 = c0, c3 = c0, c4 = c0, c5 = c0, c6 = c0, c7 = c0;
        for (var s = s0; s <= s1; s++) {
          final ws = Float32x4.splat(w[s] / sum);
          final vs = (s * _hidden + off) ~/ 4;
          c0 += ws * v4[vs];
          c1 += ws * v4[vs + 1];
          c2 += ws * v4[vs + 2];
          c3 += ws * v4[vs + 3];
          c4 += ws * v4[vs + 4];
          c5 += ws * v4[vs + 5];
          c6 += ws * v4[vs + 6];
          c7 += ws * v4[vs + 7];
        }
        ctx4[ci] = c0;
        ctx4[ci + 1] = c1;
        ctx4[ci + 2] = c2;
        ctx4[ci + 3] = c3;
        ctx4[ci + 4] = c4;
        ctx4[ci + 5] = c5;
        ctx4[ci + 6] = c6;
        ctx4[ci + 7] = c7;
      }
    }
    final y = Float32List(t * _hidden);
    _matmulT(ctx, t, _hidden, bl.wo, _hidden, y);
    for (var i = 0; i < y.length; i++) {
      y[i] += x[i];
    }
    final yn = _layerNorm(y, bl.lnFfnG, bl.lnFfnB);
    final h1 = _conv3(yn, bl.c1t, bl.c1b);
    final h2 = _conv3(h1, bl.c2t, bl.c2b);
    for (var i = 0; i < h2.length; i++) {
      h2[i] += y[i];
    }
    return h2;
  }

  /// Conv1d de núcleo 3, zeros nas bordas, com ReLU.
  static Float32List _conv3(Float32List x, List<Float32List> taps, Float32List bias) {
    const t = kBtcFrames;
    const n4 = _hidden ~/ 4;
    final out = Float32List(t * _hidden);
    final x4 = Float32x4List.view(x.buffer, x.offsetInBytes, x.length ~/ 4);
    final t4 = [for (final w in taps) Float32x4List.view(w.buffer, w.offsetInBytes, w.length ~/ 4)];
    for (var r = 0; r < t; r++) {
      for (var o = 0; o < _hidden; o++) {
        var acc = Float32x4.zero();
        final wo = o * n4;
        for (var k = 0; k < 3; k++) {
          final src = r + k - 1;
          if (src < 0 || src >= t) continue;
          final wk = t4[k];
          final xs = src * n4;
          for (var i = 0; i < n4; i++) {
            acc += wk[wo + i] * x4[xs + i];
          }
        }
        final v = bias[o] + acc.x + acc.y + acc.z + acc.w;
        out[r * _hidden + o] = v > 0 ? v : 0;
      }
    }
    return out;
  }

  static Float32List _layerNorm(Float32List x, Float32List g, Float32List b) {
    final rows = x.length ~/ _hidden;
    final out = Float32List(x.length);
    for (var r = 0; r < rows; r++) {
      final o = r * _hidden;
      var mean = 0.0;
      for (var c = 0; c < _hidden; c++) {
        mean += x[o + c];
      }
      mean /= _hidden;
      var varSum = 0.0;
      for (var c = 0; c < _hidden; c++) {
        final d = x[o + c] - mean;
        varSum += d * d;
      }
      final std = math.sqrt(varSum / (_hidden - 1));
      final inv = 1.0 / (std + 1e-6);
      for (var c = 0; c < _hidden; c++) {
        out[o + c] = g[c] * (x[o + c] - mean) * inv + b[c];
      }
    }
    return out;
  }

  /// out[rows × outDim] = a[rows × inDim] · wᵀ (+ bias), com w em [outDim × inDim]. Soma em
  /// Float32x4 (inDim é múltiplo de 4).
  static void _matmulT(
    Float32List a,
    int rows,
    int inDim,
    Float32List w,
    int outDim,
    Float32List out, {
    Float32List? bias,
  }) {
    final a4 = Float32x4List.view(a.buffer, a.offsetInBytes, a.length ~/ 4);
    final w4 = Float32x4List.view(w.buffer, w.offsetInBytes, w.length ~/ 4);
    final n4 = inDim ~/ 4;
    for (var r = 0; r < rows; r++) {
      final ar = r * n4;
      for (var o = 0; o < outDim; o++) {
        final wo = o * n4;
        var acc = Float32x4.zero();
        for (var i = 0; i < n4; i++) {
          acc += a4[ar + i] * w4[wo + i];
        }
        out[r * outDim + o] = (bias == null ? 0.0 : bias[o]) + acc.x + acc.y + acc.z + acc.w;
      }
    }
  }

  static Float32List _timingSignal() {
    const half = _hidden ~/ 2;
    final inc = math.log(1.0e4) / (half - 1);
    final s = Float32List(kBtcFrames * _hidden);
    for (var p = 0; p < kBtcFrames; p++) {
      for (var c = 0; c < half; c++) {
        final v = p * math.exp(-c * inc);
        s[p * _hidden + c] = math.sin(v);
        s[p * _hidden + half + c] = math.cos(v);
      }
    }
    return s;
  }
}
