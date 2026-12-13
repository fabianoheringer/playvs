// Forma de onda da Montagem (spec 0004, R23): nível da banda a cada 10 ms, calculado uma vez
// num isolate (nunca com a música tocando) e guardado em `<pasta da música>/playvs-onda.bin`.
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'app_data.dart';
import 'audio_analysis.dart';

const String kWaveformName = 'playvs-onda.bin';
const int kWaveBinsPerSecond = 100;
const int kWaveVersion = 1;

/// Nível de 0 a 1 (1 = o pico da música) a cada 1/[binsPerSecond] s.
class Waveform {
  Waveform(this.binsPerSecond, this.levels);
  final int binsPerSecond;
  final Float32List levels;

  double get seconds => levels.length / binsPerSecond;

  /// Maior nível entre [t0] e [t1] segundos (0 fora da música).
  double peakBetween(double t0, double t1) {
    var a = (t0 * binsPerSecond).floor();
    var b = (t1 * binsPerSecond).ceil();
    if (b <= a) b = a + 1;
    a = a.clamp(0, levels.length);
    b = b.clamp(0, levels.length);
    var m = 0.0;
    for (var i = a; i < b; i++) {
      if (levels[i] > m) m = levels[i];
    }
    return m;
  }
}

/// Os WAVs que entram na onda: os da banda (sem click e guia); sem banda, todos menos o click.
List<String> waveformFilesOf(Song song) {
  String path(StemInfo s) => p.isAbsolute(s.file) ? s.file : p.join(song.folder, s.file);
  final band = [
    for (final s in song.stems)
      if (!s.isClickBus && s.role != 'click' && s.role != 'guide') path(s),
  ];
  if (band.isNotEmpty) return band;
  return [
    for (final s in song.stems)
      if (s.role != 'click') path(s),
  ];
}

/// Assinatura dos WAVs (nome, tamanho e data): muda quando um stem muda, e o cache é refeito.
String waveformSignature(List<String> files) {
  final parts = <String>[];
  for (final f in files) {
    final st = File(f).statSync();
    parts.add('${p.basename(f)}:${st.size}:${st.modified.millisecondsSinceEpoch}');
  }
  return parts.join('|');
}

/// Lê os WAVs e calcula a onda: pico absoluto de cada stem em cada janela de 10 ms, somados como
/// potência (raiz da soma dos quadrados) e normalizados pelo maior.
Waveform computeWaveform(List<String> files) {
  var levels = Float64List(0);
  var used = 0;
  for (final f in files) {
    // 10 ms na taxa do arquivo (48 kHz depois da importação).
    final peaks = _peaksAt(f, (_rateOf(f) / kWaveBinsPerSecond).round());
    if (peaks.length > levels.length) {
      final grown = Float64List(peaks.length)..setAll(0, levels);
      levels = grown;
    }
    for (var i = 0; i < peaks.length; i++) {
      levels[i] += peaks[i] * peaks[i];
    }
    used++;
  }
  var max = 0.0;
  for (var i = 0; i < levels.length; i++) {
    levels[i] = math.sqrt(levels[i]);
    if (levels[i] > max) max = levels[i];
  }
  final out = Float32List(levels.length);
  if (max > 0 && used > 0) {
    for (var i = 0; i < levels.length; i++) {
      out[i] = levels[i] / max;
    }
  }
  return Waveform(kWaveBinsPerSecond, out);
}

int _rateOf(String path) {
  final f = File(path).openSync();
  try {
    return readWavInfo(f).rate;
  } finally {
    f.closeSync();
  }
}

List<double> _peaksAt(String path, int binFrames) {
  final peaks = <double>[];
  var inBin = 0;
  var peak = 0.0;
  readWavMono(path, (mono, count) {
    for (var i = 0; i < count; i++) {
      final v = mono[i].abs();
      if (v > peak) peak = v;
      if (++inBin == binFrames) {
        peaks.add(peak);
        peak = 0;
        inBin = 0;
      }
    }
  });
  if (inBin > 0) peaks.add(peak);
  return peaks;
}

// ------------------------------------------------------------------ cache em disco

const List<int> _magic = [0x50, 0x56, 0x57, 0x46]; // "PVWF"

Uint8List encodeWaveform(Waveform w, String signature) {
  final sig = Uint8List.fromList(signature.codeUnits.map((c) => c & 0xFF).toList());
  final b = BytesBuilder();
  final head = ByteData(16);
  for (var i = 0; i < 4; i++) {
    head.setUint8(i, _magic[i]);
  }
  head.setUint32(4, kWaveVersion, Endian.little);
  head.setUint32(8, w.binsPerSecond, Endian.little);
  head.setUint32(12, sig.length, Endian.little);
  b.add(head.buffer.asUint8List());
  b.add(sig);
  final n = ByteData(4)..setUint32(0, w.levels.length, Endian.little);
  b.add(n.buffer.asUint8List());
  final data = ByteData(w.levels.length * 4);
  for (var i = 0; i < w.levels.length; i++) {
    data.setFloat32(i * 4, w.levels[i], Endian.little);
  }
  b.add(data.buffer.asUint8List());
  return b.takeBytes();
}

/// Nulo se o arquivo não é uma onda desta versão ou se a assinatura não bate.
Waveform? decodeWaveform(Uint8List bytes, String signature) {
  if (bytes.length < 20) return null;
  final d = ByteData.sublistView(bytes);
  for (var i = 0; i < 4; i++) {
    if (d.getUint8(i) != _magic[i]) return null;
  }
  if (d.getUint32(4, Endian.little) != kWaveVersion) return null;
  final bps = d.getUint32(8, Endian.little);
  final sigLen = d.getUint32(12, Endian.little);
  if (16 + sigLen + 4 > bytes.length) return null;
  final sig = String.fromCharCodes(bytes.sublist(16, 16 + sigLen));
  final expected = String.fromCharCodes(signature.codeUnits.map((c) => c & 0xFF));
  if (sig != expected) return null;
  final n = d.getUint32(16 + sigLen, Endian.little);
  final at = 20 + sigLen;
  if (at + n * 4 != bytes.length || bps == 0) return null;
  final levels = Float32List(n);
  for (var i = 0; i < n; i++) {
    levels[i] = d.getFloat32(at + i * 4, Endian.little);
  }
  return Waveform(bps, levels);
}

/// Onda de [files], lida do cache [cachePath] se ainda vale; senão calculada e gravada ali
/// (falha ao gravar não impede de mostrar).
Waveform loadOrComputeWaveform(List<String> files, String cachePath) {
  final sig = waveformSignature(files);
  final cache = File(cachePath);
  if (cache.existsSync()) {
    final w = decodeWaveform(cache.readAsBytesSync(), sig);
    if (w != null) return w;
  }
  final w = computeWaveform(files);
  try {
    final tmp = File('$cachePath.tmp');
    tmp.writeAsBytesSync(encodeWaveform(w, sig), flush: true);
    tmp.renameSync(cachePath);
  } catch (_) {}
  return w;
}

/// Só tipos simples, para atravessar para o isolate.
class WaveformRequest {
  WaveformRequest(this.files, this.cachePath);
  factory WaveformRequest.forSong(Song song) =>
      WaveformRequest(waveformFilesOf(song), p.join(song.folder, kWaveformName));
  final List<String> files;
  final String cachePath;
}

/// Entrada do isolate: [SendPort, arquivos, cache]. Responde [bps, Float32List] ou o erro em texto.
void waveformIsolateMain(List<Object?> args) {
  final reply = args[0] as SendPort;
  try {
    final w = loadOrComputeWaveform((args[1] as List).cast<String>(), args[2] as String);
    reply.send([w.binsPerSecond, w.levels]);
  } catch (e) {
    reply.send('$e');
  }
}
