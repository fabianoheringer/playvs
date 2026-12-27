// Acordes pelo áudio das stems (spec 0008): leitura das stems, CQT, rede BTC e baixo por YIN.
// Tudo síncrono e sem tela: roda num isolate, com a música parada (R1). A decisão por tempo e
// por compasso fica em chord_suggest.dart.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'app_data.dart';
import 'audio_analysis.dart' show readWavInfo, readWavMono;
import 'chord_cqt.dart';
import 'chord_model.dart';

/// Versão do algoritmo (sobe quando a decisão ou o modelo mudam).
const int kChordAudioVersion = 1;

/// Até quantas stems de harmonia entram (R2).
const int kMaxHarmonyStems = 10;

final RegExp _percussive = RegExp(
  r'drum|bateria|batera|perc|kick|bumbo|caixa|snare|hat|prato|overhead|\boh\b|room|loop|sfx|\bfx\b|efeito|ambien|shaker|pandeiro|cajon',
);
final RegExp _vocal = RegExp(r'voz|vocal|vox|back|coro|\bbv\b|\bbvs?\d*\b');
final RegExp _bass = RegExp(r'baixo|bass|\bsub\b');

/// Stems que o modelo ouve e as que dão o baixo (R2).
class ChordStems {
  ChordStems(this.harmony, this.bass, this.usedVocals, {this.maxSeconds});
  final List<String> harmony;
  final List<String> bass;

  /// Só havia vozes de harmonia, e elas entraram.
  final bool usedVocals;
  bool get isEmpty => harmony.isEmpty;

  /// Fim marcado na Montagem: só se analisa até aí. Nulo = arquivos inteiros.
  final double? maxSeconds;
}

ChordStems chordStemsOf(Song song) {
  String path(StemInfo s) => p.isAbsolute(s.file) ? s.file : p.join(song.folder, s.file);
  final tonal = <String>[], vocals = <String>[], bass = <String>[];
  for (final s in song.stems) {
    if (s.isClickBus || s.role == 'click' || s.role == 'guide') continue;
    final n = '${s.id} ${p.basenameWithoutExtension(s.file)}'.toLowerCase();
    if (_percussive.hasMatch(n)) continue;
    if (_bass.hasMatch(n)) {
      bass.add(path(s));
    } else if (_vocal.hasMatch(n)) {
      vocals.add(path(s));
    } else {
      tonal.add(path(s));
    }
  }
  // O modelo foi treinado com a banda toda: o baixo entra junto na harmonia.
  final usedVocals = tonal.isEmpty && vocals.isNotEmpty;
  final harmony = [...(usedVocals ? vocals : tonal), ...bass];
  return ChordStems(harmony, bass, usedVocals,
      maxSeconds: song.playFrames < song.frames ? song.playFrames / 48000.0 : null);
}

/// O que sai da análise do áudio, antes da grade: probabilidades por quadro do BTC e a nota do
/// baixo por quadro de 85 ms.
class ChordFrames {
  ChordFrames({
    required this.probs,
    required this.frames,
    required this.bassMidi,
    required this.bassHopSeconds,
    required this.durationSeconds,
    this.warnings = const [],
  });

  /// [frames × 170], probabilidades (softmax) do BTC. Quadro g em g × 10/108 s.
  final Float32List probs;
  final int frames;

  /// Nota MIDI do baixo por quadro, ou -1 sem nota clara.
  final Int16List bassMidi;
  final double bassHopSeconds;
  final double durationSeconds;
  final List<String> warnings;

  double frameSeconds(int g) => g * kBtcFrameSeconds;
}

typedef ChordProgress = void Function(String stage, double fraction);

class ChordAudioError implements Exception {
  ChordAudioError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Lê as stems, roda o CQT e o BTC e acha o baixo. [model] já carregado.
ChordFrames analyzeChordAudio(ChordStems stems, ChordModel model, {ChordProgress? onProgress}) {
  final warnings = <String>[];
  onProgress?.call('Lendo as stems', 0);
  var harmony = stems.harmony;
  final others = [for (final f in harmony) if (!stems.bass.contains(f)) f];
  if (others.length > kMaxHarmonyStems) {
    // Mais de 10 stems de harmonia: ficam as 10 de maior nível (R2).
    final level = {for (final f in others) f: _rms(f)};
    others.sort((a, b) => level[b]!.compareTo(level[a]!));
    harmony = [...others.take(kMaxHarmonyStems), ...stems.bass];
    warnings.add('${others.length - kMaxHarmonyStems} stems de harmonia mais baixas ficaram de fora');
  }
  final mix = _sumStems48k(harmony, warnings, stems.maxSeconds, (f) => onProgress?.call('Lendo as stems', f * 0.5));
  if (mix == null) throw ChordAudioError('Nenhuma stem de harmonia pôde ser lida');
  final duration = mix.length / 48000.0;
  final y = resample48kTo22050(mix);
  final bassMix = stems.bass.isEmpty
      ? null
      : _sumStems48k(stems.bass, warnings, stems.maxSeconds, (f) => onProgress?.call('Lendo as stems', 0.5 + f * 0.1));
  final cqt = ChordCqt();
  final blocks = (y.length / kCqtBlockSamples).ceil().clamp(1, 1 << 30);
  final probsList = <Float32List>[];
  var frames = 0;
  for (var b = 0; b < blocks; b++) {
    onProgress?.call('Reconhecendo os acordes', b / blocks);
    final start = b * kCqtBlockSamples;
    final end = math.min(y.length, start + kCqtBlockSamples);
    final mag = cqt.block(Float32List.sublistView(y, start, end));
    final nf = mag.length ~/ kBtcBins;
    final x = Float32List(kBtcFrames * kBtcBins);
    final take = math.min(nf, kBtcFrames);
    for (var i = 0; i < take * kBtcBins; i++) {
      x[i] = ((math.log(mag[i] + 1e-6) - model.mean) / model.std);
    }
    final logits = model.forward(x);
    final pr = Float32List(take * kBtcClasses);
    for (var f = 0; f < take; f++) {
      var mx = double.negativeInfinity;
      for (var c = 0; c < kBtcClasses; c++) {
        mx = math.max(mx, logits[f * kBtcClasses + c]);
      }
      var sum = 0.0;
      for (var c = 0; c < kBtcClasses; c++) {
        final e = math.exp(logits[f * kBtcClasses + c] - mx);
        pr[f * kBtcClasses + c] = e;
        sum += e;
      }
      for (var c = 0; c < kBtcClasses; c++) {
        pr[f * kBtcClasses + c] /= sum;
      }
    }
    probsList.add(pr);
    frames += take;
  }
  final probs = Float32List(frames * kBtcClasses);
  var at = 0;
  for (final pr in probsList) {
    probs.setRange(at, at + pr.length, pr);
    at += pr.length;
  }
  onProgress?.call('Ouvindo o baixo', 0.95);
  final bass = bassMix == null ? Int16List(0) : bassTrack(bassMix);
  onProgress?.call('Pronto', 1);
  return ChordFrames(
    probs: probs,
    frames: frames,
    bassMidi: bass,
    bassHopSeconds: kBassHopSeconds,
    durationSeconds: duration,
    warnings: warnings,
  );
}

double _rms(String path) {
  var sum = 0.0;
  var n = 0;
  try {
    readWavMono(path, (mono, count) {
      for (var i = 0; i < count; i += 8) {
        sum += mono[i] * mono[i];
        n++;
      }
    });
  } on Object {
    return -1;
  }
  return n == 0 ? 0 : sum / n;
}

/// Soma as stems a 48 kHz, uma por vez (leitura sequencial, R12). Stem ilegível fica de fora com
/// aviso (R2). Nula se nenhuma pôde ser lida.
Float32List? _sumStems48k(
    List<String> files, List<String> warnings, double? maxSeconds, void Function(double) progress) {
  Float32List? mix;
  for (var i = 0; i < files.length; i++) {
    final path = files[i];
    try {
      final raf = File(path).openSync();
      final int frames;
      try {
        final info = readWavInfo(raf);
        if (info.rate != 48000) throw FormatException('WAV a ${info.rate} Hz, não 48 kHz');
        frames = maxSeconds == null ? info.frames : math.min(info.frames, (maxSeconds * 48000).floor());
      } finally {
        raf.closeSync();
      }
      if (mix == null || mix.length < frames) {
        final bigger = Float32List(frames);
        if (mix != null) bigger.setRange(0, mix.length, mix);
        mix = bigger;
      }
      final out = mix;
      var pos = 0;
      readWavMono(path, (mono, count) {
        for (var k = 0; k < count && pos < out.length; k++) {
          out[pos++] += mono[k];
        }
      }, maxSeconds: maxSeconds ?? 1e9);
    } on Object catch (e) {
      warnings.add('${p.basename(path)} ficou de fora: $e');
    }
    progress((i + 1) / files.length);
  }
  return mix;
}

// ------------------------------------------------------------------ 48 kHz -> 22.050 Hz

/// 48.000 × 147 / 320 = 22.050. Passa-baixa em 10 kHz (Kaiser β 9, 32 coeficientes por lado na
/// taxa de 48 kHz), em fases.
Float32List resample48kTo22050(Float32List x) {
  const up = 147, down = 320;
  const halfTaps = 32;
  const cutoff = 10000.0 / 48000.0; // na taxa de entrada
  const beta = 9.0;
  final n = (x.length * up / down).floor();
  final out = Float32List(n);
  // Tabela por fase: fase = (m × down) mod up; o centro cai entre amostras.
  final table = List.generate(up, (ph) {
    final frac = ph / up;
    final taps = Float64List(2 * halfTaps);
    var sum = 0.0;
    for (var k = 0; k < 2 * halfTaps; k++) {
      final t = (k - halfTaps + 1) - frac; // distância da amostra ao ponto (em amostras de 48 kHz)
      final xx = 2 * cutoff * t;
      final sinc = t == 0 ? 1.0 : math.sin(math.pi * xx) / (math.pi * xx);
      final r = t / halfTaps;
      final w = r.abs() >= 1 ? 0.0 : _i0(beta * math.sqrt(1 - r * r)) / _i0(beta);
      taps[k] = 2 * cutoff * sinc * w;
      sum += taps[k];
    }
    for (var k = 0; k < taps.length; k++) {
      taps[k] /= sum;
    }
    return taps;
  });
  for (var m = 0; m < n; m++) {
    final pos = m * down;
    final i0 = pos ~/ up;
    final ph = pos % up;
    final taps = table[ph];
    var acc = 0.0;
    final base = i0 - halfTaps + 1;
    for (var k = 0; k < 2 * halfTaps; k++) {
      final s = base + k;
      if (s >= 0 && s < x.length) acc += taps[k] * x[s];
    }
    out[m] = acc;
  }
  return out;
}

double _i0(double x) {
  var sum = 1.0, term = 1.0;
  for (var k = 1; k < 50; k++) {
    term *= (x / (2 * k)) * (x / (2 * k));
    sum += term;
    if (term < 1e-12 * sum) break;
  }
  return sum;
}

// ------------------------------------------------------------------ baixo (YIN)

const double kBassRate = 3000;
const int _bassDecim = 16; // 48 kHz / 16
const int _yinWindow = 256; // 85 ms a 3 kHz
const int _yinHop = 128;
const double kBassHopSeconds = _yinHop / kBassRate;

/// Nota MIDI do baixo a cada 42,7 ms (janela de 85 ms), ou -1 sem periodicidade clara (R4).
Int16List bassTrack(Float32List x48k) {
  // Passa-baixa em 1,2 kHz e redução para 3 kHz.
  const half = 63;
  const fc = 1200.0 / 48000.0;
  final h = Float64List(2 * half + 1);
  var hs = 0.0;
  for (var i = 0; i < h.length; i++) {
    final m = (i - half).toDouble();
    final xx = 2 * fc * m;
    final sinc = m == 0 ? 1.0 : math.sin(math.pi * xx) / (math.pi * xx);
    final w = 0.42 - 0.5 * math.cos(2 * math.pi * i / (h.length - 1)) + 0.08 * math.cos(4 * math.pi * i / (h.length - 1));
    h[i] = sinc * w;
    hs += h[i];
  }
  final n = x48k.length ~/ _bassDecim;
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    final c = i * _bassDecim;
    var acc = 0.0;
    for (var k = 0; k < h.length; k++) {
      final s = c + k - half;
      if (s >= 0 && s < x48k.length) acc += h[k] * x48k[s];
    }
    y[i] = acc / hs;
  }
  final frames = n < _yinWindow ? 0 : 1 + (n - _yinWindow) ~/ _yinHop;
  final out = Int16List(frames);
  const minLag = 11; // 3000 / 260 Hz
  const maxLag = 100; // 3000 / 30 Hz
  final d = Float64List(maxLag + 2);
  for (var f = 0; f < frames; f++) {
    final o = f * _yinHop;
    var energy = 0.0;
    for (var i = 0; i < _yinWindow - maxLag; i++) {
      energy += y[o + i] * y[o + i];
    }
    if (energy / (_yinWindow - maxLag) < 1e-6) {
      out[f] = -1; // abaixo de -60 dBFS
      continue;
    }
    d[0] = 1;
    var run = 0.0;
    var best = -1;
    for (var tau = 1; tau <= maxLag + 1; tau++) {
      var s = 0.0;
      for (var i = 0; i < _yinWindow - maxLag - 1; i++) {
        final diff = y[o + i] - y[o + i + tau];
        s += diff * diff;
      }
      run += s;
      d[tau] = run == 0 ? 1 : s * tau / run;
    }
    for (var tau = minLag; tau <= maxLag; tau++) {
      if (d[tau] < 0.15 && d[tau] <= d[tau + 1]) {
        best = tau;
        break;
      }
    }
    if (best < 0) {
      out[f] = -1;
      continue;
    }
    // Interpolação parabólica do mínimo.
    final a = d[best - 1], b = d[best], c = d[best + 1];
    final den = a - 2 * b + c;
    final lag = den == 0 ? best.toDouble() : best + 0.5 * (a - c) / den;
    final freq = kBassRate / lag;
    out[f] = (69 + 12 * math.log(freq / 440) / math.ln2).round();
  }
  return out;
}
