// Mudança de tom do áudio sem mudar andamento nem duração (spec 0019).
// Feita fora do tempo real, antes do show: WSOLA estica o áudio por 2^(n/12) e a leitura reamostrada
// devolve a duração original, com a altura mudada. Dart puro, sem biblioteca externa (nada de GPL).
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'app_data.dart';
import 'audio_analysis.dart' show readWavInfo;

/// Limite do tom do áudio (spec 0019): de −6 a +6 semitons.
const int kMaxToneShift = 6;

/// Sobe quando o algoritmo muda: versões guardadas de antes deixam de valer.
const int kToneAlgoVersion = 1;

final RegExp _drumsName =
    RegExp(r'bateria|drum|kick|bumbo|snare|caixa|hi-?hat|prato|cymbal|overhead|perc|\bkit\b|\btom\d?\b');

/// O stem muda de tom com a música? Click, guia, pad e bateria ficam como estão (spec 0019, R3).
bool stemFollowsKey(StemInfo s) {
  if (s.bus == 0) return false;
  final r = s.role.toLowerCase();
  if (r == 'click' || r == 'guide' || r == 'pad') return false;
  return !_drumsName.hasMatch(r) && !_drumsName.hasMatch(s.id.toLowerCase());
}

/// Muda a altura de [channels] (a 48 kHz) por [semitones], mantendo o tamanho exato.
List<Float32List> pitchShift(List<Float32List> channels, int semitones) {
  if (semitones == 0 || channels.isEmpty) return channels;
  final ratio = math.pow(2.0, semitones / 12.0).toDouble();
  final n = channels.first.length;
  final stretched = _wsolaStretch(channels, ratio);
  return [for (final ch in stretched) _resampleTo(ch, ratio, n)];
}

const int _win = 2048;
const int _hop = _win ~/ 2;
const int _dec = 8;
const int _seek = 512; // ±512 amostras (±10 ms) de busca em torno da posição nominal

List<Float32List> _wsolaStretch(List<Float32List> chs, double alpha) {
  final n = chs.first.length;
  final outLen = (n * alpha).ceil() + _win;
  final out = [for (final _ in chs) Float32List(outLen)];
  // Mono decimado para achar o melhor ponto de emenda; vale para todos os canais (fase coerente).
  final nd = n ~/ _dec;
  final d = Float64List(nd);
  for (var i = 0; i < nd; i++) {
    var s = 0.0;
    for (final ch in chs) {
      for (var k = 0; k < _dec; k++) {
        s += ch[i * _dec + k];
      }
    }
    d[i] = s / (_dec * chs.length);
  }
  final e = Float64List(nd + 1); // soma acumulada de d²
  for (var i = 0; i < nd; i++) {
    e[i + 1] = e[i] + d[i] * d[i];
  }
  final hann = Float64List(_win);
  for (var i = 0; i < _win; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * (i + 0.5) / _win);
  }
  final wd = _win ~/ _dec;
  final sd = _seek ~/ _dec;
  final frames = (outLen - _win) ~/ _hop;
  var prev = 0; // início, no sinal original, do trecho anterior
  for (var f = 0; f < frames; f++) {
    var pos = (f * _hop / alpha).round();
    if (f > 0) {
      // Continuação natural do trecho anterior: o que viria logo depois dele.
      final target = (prev + _hop) ~/ _dec;
      final center = pos ~/ _dec;
      var best = 0;
      var bestCost = double.infinity;
      if (target + wd <= nd) {
        for (var o = -sd; o <= sd; o++) {
          final c = center + o;
          if (c < 0 || c + wd > nd) continue;
          var dot = 0.0;
          for (var k = 0; k < wd; k++) {
            dot += d[target + k] * d[c + k];
          }
          final cost = (e[c + wd] - e[c]) - 2 * dot;
          if (cost < bestCost) {
            bestCost = cost;
            best = o;
          }
        }
      }
      // Ajuste fino em amostras inteiras (±_dec), com passo 2.
      final base = pos + best * _dec;
      final tgt = prev + _hop;
      var fine = 0;
      var fineCost = double.infinity;
      for (var o = -_dec; o <= _dec; o++) {
        final c = base + o;
        if (c < 0 || c + _win > n || tgt + _win > n) continue;
        var cost = 0.0;
        for (final ch in chs.length > 1 ? [chs[0]] : chs) {
          for (var k = 0; k < _win; k += 4) {
            final df = ch[tgt + k] - ch[c + k];
            cost += df * df;
          }
        }
        if (cost < fineCost) {
          fineCost = cost;
          fine = o;
        }
      }
      pos = base + fine;
    }
    if (pos < 0) pos = 0;
    if (pos + _win > n) pos = math.max(0, n - _win);
    prev = pos;
    final o0 = f * _hop;
    for (var c = 0; c < chs.length; c++) {
      final src = chs[c];
      final dst = out[c];
      for (var k = 0; k < _win; k++) {
        final si = pos + k;
        if (si >= n) break;
        dst[o0 + k] += src[si] * hann[k];
      }
    }
  }
  return out;
}

/// Lê [src] a passos de [step] amostras (interpolação cúbica) e devolve exatamente [n] amostras.
Float32List _resampleTo(Float32List src, double step, int n) {
  final out = Float32List(n);
  final last = src.length - 1;
  for (var i = 0; i < n; i++) {
    final t = i * step;
    final i1 = t.floor();
    final f = t - i1;
    double at(int k) => k < 0 ? src[0] : (k > last ? 0.0 : src[k]);
    final y0 = at(i1 - 1), y1 = at(i1), y2 = at(i1 + 1), y3 = at(i1 + 2);
    final a = -0.5 * y0 + 1.5 * y1 - 1.5 * y2 + 0.5 * y3;
    final b = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3;
    final c = -0.5 * y0 + 0.5 * y2;
    out[i] = (((a * f + b) * f + c) * f + y1).toDouble();
  }
  return out;
}

// ------------------------------------------------------------------ WAV

/// Lê um WAV (PCM 16/24/32 ou float) em canais float, sem mexer na taxa.
List<Float32List> readWavChannels(String path) {
  final raf = File(path).openSync();
  try {
    final info = readWavInfo(raf);
    raf.setPositionSync(info.dataOffset);
    final bytes = raf.readSync(info.frames * info.bytesPerFrame);
    final bd = ByteData.sublistView(bytes);
    final chs = [for (var c = 0; c < info.channels; c++) Float32List(info.frames)];
    final bps = info.bits ~/ 8;
    for (var i = 0; i < info.frames; i++) {
      for (var c = 0; c < info.channels; c++) {
        final o = (i * info.channels + c) * bps;
        double v;
        if (info.isFloat) {
          v = info.bits == 32 ? bd.getFloat32(o, Endian.little) : bd.getFloat64(o, Endian.little);
        } else if (info.bits == 16) {
          v = bd.getInt16(o, Endian.little) / 32768.0;
        } else if (info.bits == 24) {
          var x = bd.getUint8(o) | (bd.getUint8(o + 1) << 8) | (bd.getUint8(o + 2) << 16);
          if (x & 0x800000 != 0) x -= 0x1000000;
          v = x / 8388608.0;
        } else {
          v = bd.getInt32(o, Endian.little) / 2147483648.0;
        }
        chs[c][i] = v;
      }
    }
    return chs;
  } finally {
    raf.closeSync();
  }
}

/// WAV PCM de 24 bits a 48 kHz, na ordem dos canais.
Uint8List wavPcm24(List<Float32List> chs, {int rate = 48000}) {
  final nc = chs.length;
  final frames = chs.first.length;
  final data = frames * nc * 3;
  final b = ByteData(44 + data);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + data, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, nc, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * nc * 3, Endian.little);
  b.setUint16(32, nc * 3, Endian.little);
  b.setUint16(34, 24, Endian.little);
  tag(36, 'data');
  b.setUint32(40, data, Endian.little);
  var o = 44;
  for (var i = 0; i < frames; i++) {
    for (var c = 0; c < nc; c++) {
      var v = (chs[c][i] * 8388607.0).round();
      if (v > 8388607) v = 8388607;
      if (v < -8388608) v = -8388608;
      if (v < 0) v += 0x1000000;
      b.setUint8(o, v & 0xFF);
      b.setUint8(o + 1, (v >> 8) & 0xFF);
      b.setUint8(o + 2, (v >> 16) & 0xFF);
      o += 3;
    }
  }
  return b.buffer.asUint8List();
}

// ------------------------------------------------------------------ versão guardada no aparelho

/// Nome da pasta da versão de [semitones] dentro da pasta da música: `tom/+2`.
String toneDirName(int semitones) => p.join('tom', semitones > 0 ? '+$semitones' : '$semitones');

/// Manifesto da versão em [semitones] (ao lado do manifesto da música).
String toneManifestPath(Song song, int semitones) =>
    p.join(song.folder, 'playvs-tom${semitones > 0 ? '+' : ''}$semitones.json');

/// Caminho relativo (à pasta da música) do stem convertido.
String toneFileFor(StemInfo s, int semitones) => p.join(toneDirName(semitones), '${p.basenameWithoutExtension(s.file)}.wav');

const String _okName = 'pronto.txt';

/// Assinatura dos arquivos de origem: tamanho e data de cada stem que muda de tom.
String _signature(Song song, int semitones) {
  final b = StringBuffer('v$kToneAlgoVersion;$semitones');
  for (final s in song.stems.where(stemFollowsKey)) {
    final f = File(p.join(song.folder, s.file));
    b.write(';${s.id}:');
    if (f.existsSync()) b.write('${f.lengthSync()}:${f.lastModifiedSync().millisecondsSinceEpoch}');
  }
  return b.toString();
}

/// Há stem que precisa converter? Só conta o que tem arquivo no aparelho.
bool songNeedsTone(Song song) =>
    song.stems.any((s) => stemFollowsKey(s) && File(p.join(song.folder, s.file)).existsSync());

/// A versão em [semitones] está pronta (e é a dos arquivos de hoje)?
bool toneReady(Song song, int semitones) {
  if (semitones == 0 || !songNeedsTone(song)) return true;
  final ok = File(p.join(song.folder, toneDirName(semitones), _okName));
  if (!ok.existsSync()) return false;
  try {
    if (ok.readAsStringSync() != _signature(song, semitones)) return false;
  } catch (_) {
    return false;
  }
  for (final s in song.stems.where(stemFollowsKey)) {
    if (!File(p.join(song.folder, s.file)).existsSync()) continue;
    if (!File(p.join(song.folder, toneFileFor(s, semitones))).existsSync()) return false;
  }
  return true;
}

/// Arquivo de cada stem para a versão [semitones]: o convertido, ou o original se não muda de tom.
Map<String, String> toneFileOverrides(Song song, int semitones) {
  if (semitones == 0 || !toneReady(song, semitones)) return const {};
  return {
    for (final s in song.stems)
      if (stemFollowsKey(s) && File(p.join(song.folder, s.file)).existsSync()) s.id: toneFileFor(s, semitones),
  };
}

/// Apaga as versões de tom que não estão em [keep] (semitons).
void pruneTones(Song song, Set<int> keep) {
  final root = Directory(p.join(song.folder, 'tom'));
  if (!root.existsSync()) return;
  for (final d in root.listSync().whereType<Directory>()) {
    final n = int.tryParse(p.basename(d.path).replaceFirst('+', ''));
    if (n == null || keep.contains(n)) continue;
    try {
      d.deleteSync(recursive: true);
    } catch (_) {}
  }
}

class ToneCancelled implements Exception {}

/// Converte os stems de [song] para [semitones] e grava em `tom/<n>/`. Roda num isolate; [onProgress]
/// recebe 0 a 1. Cancelar ([cancel] completa) mata o isolate e não deixa versão parcial (spec 0019, A5).
Future<void> prepareTone(Song song, int semitones,
    {void Function(double)? onProgress, Future<void>? cancel}) async {
  if (semitones == 0 || toneReady(song, semitones)) return;
  final dir = Directory(p.join(song.folder, toneDirName(semitones)));
  if (dir.existsSync()) dir.deleteSync(recursive: true); // versão velha ou parcial
  dir.createSync(recursive: true);
  final jobs = [
    for (final s in song.stems.where(stemFollowsKey))
      if (File(p.join(song.folder, s.file)).existsSync())
        [p.join(song.folder, s.file), p.join(song.folder, toneFileFor(s, semitones))],
  ];
  final sig = _signature(song, semitones);
  final port = ReceivePort();
  final iso = await Isolate.spawn(_toneWorker, [port.sendPort, jobs, semitones]);
  var cancelled = false;
  cancel?.then((_) {
    cancelled = true;
    iso.kill(priority: Isolate.immediate);
    port.close();
  });
  String? error;
  try {
    await for (final m in port) {
      if (m is double) {
        onProgress?.call(m);
      } else if (m is String) {
        error = m;
        break;
      } else {
        break; // null: terminou
      }
    }
  } finally {
    port.close();
    iso.kill(priority: Isolate.immediate);
  }
  if (cancelled || error != null) {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
    if (cancelled) throw ToneCancelled();
    throw StateError(error!);
  }
  File(p.join(dir.path, _okName)).writeAsStringSync(sig, flush: true);
}

void _toneWorker(List<Object> a) {
  final port = a[0] as SendPort;
  final jobs = a[1] as List<List<String>>;
  final semis = a[2] as int;
  try {
    for (var i = 0; i < jobs.length; i++) {
      final chs = readWavChannels(jobs[i][0]);
      final out = pitchShift(chs, semis);
      final tmp = File('${jobs[i][1]}.tmp')..writeAsBytesSync(wavPcm24(out), flush: true);
      tmp.renameSync(jobs[i][1]);
      port.send((i + 1) / jobs.length);
    }
    port.send(null);
  } catch (e) {
    port.send('$e');
  }
}
