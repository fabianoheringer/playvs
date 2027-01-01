// Spec 0017: aba "Pad e Click". Gera, fora do callback de áudio, uma música curta em loop com um click
// (BPM e compasso) e um pad no tom: os pads que vêm no app são sintetizados aqui (sem direitos
// autorais); pads enviados pelo usuário (WAV) ficam em `dados/pads/` e entram no mesmo loop.
// O loop tem um número inteiro de compassos e o pad é "costurado" (crossfade de potência igual) para
// emendar sem estalo; o motor repete o trecho com um pulo programado (set_jump com repeat).
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../engine/engine.dart' show Engine;
import '../storage/cloud_storage.dart' show runConvertJobs;

const int kRate = 48000;
const List<String> kKeys = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];

/// Pad enviado pelo usuário: arquivo em `dados/pads/`.
class UserPad {
  UserPad(this.name, this.path);
  final String name;
  final String path;
}

/// Formatos de pad aceitos no envio (spec 0018): WAV direto; MP3 e FLAC passam pelo conversor do motor.
const Set<String> kPadExtensions = {'.wav', '.mp3', '.flac'};

class PadClickError implements Exception {
  PadClickError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Configuração do loop.
class PadClickConfig {
  PadClickConfig({
    required this.keyIndex,
    required this.minor,
    required this.bpm,
    required this.beatsPerBar,
    this.bars = 8,
    this.padFiles = const [null],
    this.padLevelDb = 8,
    this.clickLevelDb = -8,
    this.withClick = true,
    this.trackSeconds = 0,
  });
  final int keyIndex; // índice em kKeys
  final bool minor;
  final double bpm;
  final int beatsPerBar;
  final int bars;

  /// Camadas de pad: cada item é um canal. Nulo = pad sintetizado do app; senão o WAV enviado.
  /// Lista vazia = só o click.
  final List<String?> padFiles;
  final double padLevelDb;
  final double clickLevelDb;
  final bool withClick;

  /// Para criar uma track: duração mínima do áudio gravado (o loop de [bars] compassos se repete até aí).
  /// 0 = só um loop (o motor repete por pulo).
  final int trackSeconds;

  PadClickConfig withTrackSeconds(int seconds) => PadClickConfig(
        keyIndex: keyIndex,
        minor: minor,
        bpm: bpm,
        beatsPerBar: beatsPerBar,
        bars: bars,
        padFiles: padFiles,
        padLevelDb: padLevelDb,
        clickLevelDb: clickLevelDb,
        withClick: withClick,
        trackSeconds: seconds,
      );

  /// Quadros de um loop (compassos inteiros).
  int get loopFrames => (bars * beatsPerBar * 60.0 / bpm * kRate).round();
}

const double _maxBpm = 300, _minBpm = 30;

void validateConfig(PadClickConfig c) {
  if (c.bpm < _minBpm || c.bpm > _maxBpm) throw PadClickError('BPM deve ficar entre 30 e 300.');
  if (c.beatsPerBar < 1 || c.beatsPerBar > 16) throw PadClickError('Compasso inválido.');
  if (c.keyIndex < 0 || c.keyIndex >= kKeys.length) throw PadClickError('Tom inválido.');
}

double _freq(int keyIndex, int semitones, int octave) {
  // C de oitava `octave`: 261,63 Hz na oitava 4.
  final midi = 12 * (octave + 1) + keyIndex + semitones;
  return 440.0 * math.pow(2, (midi - 69) / 12.0);
}

/// Pad sintetizado: fundamental, quinta, oitava e terça (maior ou menor), cada nota com dois
/// osciladores levemente desafinados e 4 harmônicos, mais um balanço lento de volume.
/// Devolve [frames] amostras mono (pico de -1 dBFS antes do nível final).
Float64List synthPad(int keyIndex, bool minor, int frames) {
  final notes = <double>[
    _freq(keyIndex, 0, 2),
    _freq(keyIndex, 7, 2),
    _freq(keyIndex, 0, 3),
    _freq(keyIndex, minor ? 3 : 4, 3),
    _freq(keyIndex, 7, 3),
  ];
  const weights = [1.0, 0.7, 0.8, 0.5, 0.45];
  final out = Float64List(frames);
  for (var n = 0; n < notes.length; n++) {
    for (final cents in const [-4.0, 4.0]) {
      final f = notes[n] * math.pow(2, cents / 1200.0);
      final w = 2 * math.pi * f / kRate;
      final lfoW = 2 * math.pi * (0.07 + 0.03 * n) / kRate;
      for (var h = 1; h <= 4; h++) {
        final a = weights[n] / (h * h);
        for (var i = 0; i < frames; i++) {
          final env = 0.85 + 0.15 * math.sin(lfoW * i + n);
          out[i] += a * env * math.sin(w * h * i);
        }
      }
    }
  }
  return _normalize(out, -1);
}

Float64List _normalize(Float64List x, double peakDb) {
  var pk = 0.0;
  for (final v in x) {
    if (v.abs() > pk) pk = v.abs();
  }
  if (pk == 0) return x;
  final g = math.pow(10, peakDb / 20) / pk;
  for (var i = 0; i < x.length; i++) {
    x[i] *= g;
  }
  return x;
}

/// Faz de [base] (longa, ao menos [period] + [xf] amostras) um sinal periódico de [period] amostras:
/// o começo é misturado (potência igual) com a continuação, de modo que r[period] == r[0].
/// Ganho [g] limitado para o pico do loop não passar de -0,5 dBFS.
double _limitedGain(Float64List loop, double g) {
  var pk = 0.0;
  for (final v in loop) {
    final a = v.abs();
    if (a > pk) pk = a;
  }
  if (pk <= 0) return g;
  return math.min(g, math.pow(10, -0.5 / 20) / pk);
}

Float64List makeLoop(Float64List base, int period, {int? xfade}) {
  if (base.length < period + 2) throw PadClickError('Pad curto demais para o loop.');
  final xf = math.min(xfade ?? kRate, math.min(period ~/ 2, base.length - period));
  final r = Float64List(period);
  for (var i = 0; i < period; i++) {
    if (i < xf) {
      final t = (i + 0.5) / xf * math.pi / 2;
      r[i] = base[i] * math.sin(t) + base[i + period] * math.cos(t);
    } else {
      r[i] = base[i];
    }
  }
  return r;
}

/// Lê um WAV (PCM 16/24/32 ou float 32, qualquer número de canais), mistura em mono e leva a 48 kHz.
/// Lê só o começo do arquivo: no máximo [maxSeconds] s (pads de 15 min não vão inteiros para a memória).
Float64List readWavMono48k(String path, {int maxSeconds = 60}) {
  final raf = File(path).openSync();
  try {
    final total = raf.lengthSync();
    final head = Uint8List(math.min(total, 65536));
    raf.setPositionSync(0);
    raf.readIntoSync(head);
    if (head.length < 44 || String.fromCharCodes(head.sublist(0, 4)) != 'RIFF' || String.fromCharCodes(head.sublist(8, 12)) != 'WAVE') {
      throw PadClickError('${p.basename(path)}: não é um WAV.');
    }
    final hd = ByteData.sublistView(head);
    var pos = 12;
    int? format, channels, rate, bits, dataAt, dataLen;
    while (pos + 8 <= head.length) {
      final id = String.fromCharCodes(head.sublist(pos, pos + 4));
      final len = hd.getUint32(pos + 4, Endian.little);
      final body = pos + 8;
      if (id == 'fmt ' && body + 16 <= head.length) {
        format = hd.getUint16(body, Endian.little);
        channels = hd.getUint16(body + 2, Endian.little);
        rate = hd.getUint32(body + 4, Endian.little);
        bits = hd.getUint16(body + 14, Endian.little);
        if (format == 0xFFFE && len >= 26 && body + 26 <= head.length) format = hd.getUint16(body + 24, Endian.little);
      } else if (id == 'data') {
        dataAt = body;
        dataLen = math.min(len, total - body);
        break;
      }
      pos = body + len + (len & 1);
    }
    if (format == null || dataAt == null || dataLen == null || channels == null || rate == null || bits == null) {
      throw PadClickError('${p.basename(path)}: WAV sem fmt ou data.');
    }
    final float = format == 3;
    if (!(format == 1 || float) || channels < 1 || rate < 8000 || !(bits == 16 || bits == 24 || bits == 32) || (float && bits != 32)) {
      throw PadClickError('${p.basename(path)}: formato de WAV não suportado.');
    }
    final bytes = bits ~/ 8;
    final frameBytes = bytes * channels;
    final n = math.min(dataLen ~/ frameBytes, maxSeconds * rate);
    if (n < 1) throw PadClickError('${p.basename(path)}: WAV vazio.');
    final b = Uint8List(n * frameBytes);
    raf.setPositionSync(dataAt);
    raf.readIntoSync(b);
    final bd = ByteData.sublistView(b);
    final mono = Float64List(n);
    for (var i = 0; i < n; i++) {
      var sum = 0.0;
      for (var ch = 0; ch < channels; ch++) {
        final o = (i * channels + ch) * bytes;
        double v;
        if (float) {
          v = bd.getFloat32(o, Endian.little);
        } else if (bits == 16) {
          v = bd.getInt16(o, Endian.little) / 32768.0;
        } else if (bits == 24) {
          var x = b[o] | (b[o + 1] << 8) | (b[o + 2] << 16);
          if (x & 0x800000 != 0) x -= 0x1000000;
          v = x / 8388608.0;
        } else {
          v = bd.getInt32(o, Endian.little) / 2147483648.0;
        }
        sum += v;
      }
      mono[i] = sum / channels;
    }
    if (rate == kRate) return mono;
    final outLen = (n * kRate / rate).round();
    final out = Float64List(outLen);
    for (var i = 0; i < outLen; i++) {
      final src = i * rate / kRate;
      final i0 = src.floor().clamp(0, n - 1);
      final i1 = math.min(i0 + 1, n - 1);
      final fr = src - i0;
      out[i] = mono[i0] * (1 - fr) + mono[i1] * fr;
    }
    return out;
  } finally {
    raf.closeSync();
  }
}

/// Pad de usuário repetido até ter ao menos [need] amostras (cada volta emendada com crossfade).
Float64List _tileUserPad(Float64List src, int need) {
  if (src.length >= need) return src;
  final xf = math.min(kRate ~/ 2, src.length ~/ 4);
  if (xf < 1) {
    final out = Float64List(need);
    for (var i = 0; i < need; i++) {
      out[i] = src[i % src.length];
    }
    return out;
  }
  final step = src.length - xf;
  final out = Float64List(need);
  var o = 0;
  while (o < need) {
    for (var i = 0; i < src.length && o + i < need; i++) {
      var v = src[i];
      if (o > 0 && i < xf) {
        final t = (i + 0.5) / xf * math.pi / 2;
        v = src[i] * math.sin(t) + out[o + i] * math.cos(t);
      }
      out[o + i] = v;
    }
    o += step;
  }
  return out;
}

/// Click: 30 ms de tom com queda rápida; 1º tempo mais agudo e mais forte.
Float64List renderClick(PadClickConfig c, int frames) {
  final out = Float64List(frames);
  final beat = 60.0 / c.bpm * kRate;
  final total = c.bars * c.beatsPerBar;
  final len = (0.03 * kRate).round();
  // A volta continua o padrão (frames > loopFrames traz um pedaço do começo de novo).
  for (var k = 0; k < total + c.beatsPerBar + 1; k++) {
    final start = (k * beat).round();
    if (start >= frames) break;
    final accent = k % c.beatsPerBar == 0;
    final f = accent ? 1500.0 : 1000.0;
    final a = accent ? 1.0 : 0.65;
    for (var i = 0; i < len && start + i < frames; i++) {
      final e = math.exp(-i / (0.006 * kRate));
      out[start + i] += a * e * math.sin(2 * math.pi * f * i / kRate);
    }
  }
  return out;
}

/// Os dois stems da música em loop, em float, com [extra] quadros a mais que repetem o começo
/// (o pulo do motor sai do quadro [PadClickConfig.loopFrames] e volta ao 0, sem emenda).
class PadClickAudio {
  PadClickAudio(this.click, this.pads, this.loopFrames);
  final Float32List click;

  /// Uma lista de amostras por camada de pad.
  final List<Float32List> pads;
  final int loopFrames;

  /// A primeira camada (atalho para quem só tem uma).
  Float32List get pad => pads.first;
}

PadClickAudio renderPadClick(PadClickConfig c, {int extra = kRate}) {
  validateConfig(c);
  final period = c.loopFrames;
  final laps = c.trackSeconds > 0 ? (c.trackSeconds * kRate / period).ceil() : 1;
  final total = period * laps + extra;
  final g = math.pow(10, c.padLevelDb / 20).toDouble();
  final pads = <Float32List>[];
  for (final file in c.padFiles) {
    final base = file == null
        ? synthPad(c.keyIndex, c.minor, period + kRate + 1)
        : _tileUserPad(readWavMono48k(file), period + kRate + 1);
    final loop = makeLoop(base, period);
    final gp = _limitedGain(loop, g);
    final pad = Float32List(total);
    for (var i = 0; i < total; i++) {
      pad[i] = (loop[i % period] * gp).toDouble();
    }
    pads.add(pad);
  }
  final click = Float32List(total);
  if (c.withClick) {
    final raw = renderClick(c, total);
    final cg = math.pow(10, c.clickLevelDb / 20).toDouble();
    for (var i = 0; i < total; i++) {
      click[i] = raw[i] * cg;
    }
  }
  return PadClickAudio(click, pads, period);
}

/// Pad para uma música inteira: [frames] amostras no tom [keyIndex], com entrada de 2 s e saída de 4 s
/// (a música é longa; o pad sintetizado ou enviado é um loop de ~20 s costurado e repetido).
Float32List renderPadForTrack(int keyIndex, bool minor, String? file, int frames, {double levelDb = 8}) {
  if (frames < kRate) throw PadClickError('A música é curta demais para um pad.');
  const period = 20 * kRate;
  final base = file == null ? synthPad(keyIndex, minor, period + kRate + 1) : _tileUserPad(readWavMono48k(file), period + kRate + 1);
  final loop = makeLoop(base, period);
  final g = _limitedGain(loop, math.pow(10, levelDb / 20).toDouble());
  final out = Float32List(frames);
  final fin = math.min(2 * kRate, frames ~/ 4), fout = math.min(4 * kRate, frames ~/ 4);
  for (var i = 0; i < frames; i++) {
    var v = loop[i % period] * g;
    if (i < fin) v *= i / fin;
    final left = frames - 1 - i;
    if (left < fout) v *= left / fout;
    out[i] = v;
  }
  return out;
}

/// WAV float 32 mono a 48 kHz.
Uint8List wavFloat32(Float32List x) {
  final data = x.length * 4;
  final b = BytesBuilder();
  final h = ByteData(44);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + data, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 3, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, kRate, Endian.little);
  h.setUint32(28, kRate * 4, Endian.little);
  h.setUint16(32, 4, Endian.little);
  h.setUint16(34, 32, Endian.little);
  tag(36, 'data');
  h.setUint32(40, data, Endian.little);
  b.add(h.buffer.asUint8List());
  b.add(x.buffer.asUint8List(x.offsetInBytes, data));
  return b.toBytes();
}

void _putWav(String path, Float32List x) {
  final tmp = File('$path.tmp')..writeAsBytesSync(wavFloat32(x), flush: true);
  tmp.renameSync(path);
}

/// Nome do arquivo da camada [i] (0 = `pad.wav`, 1 = `pad-2.wav`...).
String padFileName(int i) => i == 0 ? 'pad.wav' : 'pad-${i + 1}.wav';

/// Grava click.wav e pad.wav, pad-2.wav... em [folder] (pasta nova ou a da vez anterior) e devolve os
/// quadros do loop. Roda num isolate: a síntese leva alguns segundos.
Future<int> writePadClickFolder(String folder, PadClickConfig c) async {
  validateConfig(c);
  final audio = await Isolate.run(() => renderPadClick(c));
  final dir = Directory(folder)..createSync(recursive: true);
  for (final f in dir.listSync().whereType<File>()) {
    final n = p.basename(f.path);
    if (RegExp(r'^pad(-\d+)?\.wav$').hasMatch(n) || n == 'click.wav') {
      try {
        f.deleteSync();
      } catch (_) {
        // em uso pelo motor (Windows): o chamador usa uma pasta nova a cada vez
      }
    }
  }
  if (c.withClick) _putWav(p.join(folder, 'click.wav'), audio.click);
  for (var i = 0; i < audio.pads.length; i++) {
    _putWav(p.join(folder, padFileName(i)), audio.pads[i]);
  }
  // O importador reconverte quando o arquivo muda; a conversão antiga não pode ficar valendo.
  final conv = Directory(p.join(folder, 'playvs-48k'));
  try {
    if (conv.existsSync()) conv.deleteSync(recursive: true);
  } catch (_) {
    // idem
  }
  return audio.loopFrames;
}

/// Tom de uma música ("D", "Bm", "F#m", "Db") como (índice em [kKeys], menor). Nulo se não entende.
(int, bool)? parseSongKey(String? key) {
  if (key == null) return null;
  final m = RegExp(r'^\s*([A-Ga-g][#b]?)\s*(m|min|minor|menor)?\s*$').firstMatch(key);
  if (m == null) return null;
  final name = _keyName(m.group(1)!);
  if (name == null) return null;
  return (kKeys.indexOf(name), m.group(2) != null);
}

/// Grava em [dir] os pads de uma música: um arquivo por camada, na duração da música.
/// Devolve os nomes (`pad-D.wav`, `pad-D-2.wav`...). Roda num isolate.
Future<List<String>> writeTrackPads(
    String dir, List<String?> files, int keyIndex, bool minor, int frames) async {
  Directory(dir).createSync(recursive: true);
  final names = <String>[];
  for (var i = 0; i < files.length; i++) {
    final file = files[i];
    final x = await Isolate.run(() => renderPadForTrack(keyIndex, minor, file, frames));
    var n = 'pad-${kKeys[keyIndex]}${minor ? 'm' : ''}${i == 0 ? '' : '-${i + 1}'}';
    for (var k = 2; File(p.join(dir, '$n.wav')).existsSync(); k++) {
      n = 'pad-${kKeys[keyIndex]}${minor ? 'm' : ''}-${i + 1}-$k';
    }
    _putWav(p.join(dir, '$n.wav'), x);
    names.add('$n.wav');
  }
  return names;
}

/// Pasta dos pads enviados.
String padsDir(String dataDir) => p.join(dataDir, 'pads');

List<UserPad> listUserPads(String dataDir) {
  final d = Directory(padsDir(dataDir));
  if (!d.existsSync()) return const [];
  final out = [
    for (final f in d.listSync().whereType<File>())
      if (p.extension(f.path).toLowerCase() == '.wav') UserPad(p.basenameWithoutExtension(f.path), f.path),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
}

String _safeName(String v) => v.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_').trim();

/// Grava [x] (mono, 48 kHz) como pad do usuário `[nome].wav`, sem sobrescrever um que já existe.
UserPad _savePad(String dataDir, String name, Float64List x, {bool overwrite = false}) {
  final dir = Directory(padsDir(dataDir))..createSync(recursive: true);
  var n = _safeName(name);
  if (n.isEmpty) n = 'pad';
  var dst = p.join(dir.path, '$n.wav');
  for (var k = 2; !overwrite && File(dst).existsSync(); k++) {
    dst = p.join(dir.path, '$n ($k).wav');
  }
  final f32 = Float32List(x.length);
  for (var i = 0; i < x.length; i++) {
    f32[i] = x[i];
  }
  final tmp = File('$dst.tmp')..writeAsBytesSync(wavFloat32(f32), flush: true);
  tmp.renameSync(dst);
  return UserPad(p.basenameWithoutExtension(dst), dst);
}

/// Confere um WAV (lê, não é vazio) e grava um pad de 48 kHz mono de no máximo 60 s: o que passar
/// disso é cortado (um pad de 15 min não precisa ficar inteiro no loop de 8 compassos).
UserPad importUserPad(String dataDir, String source) {
  if (p.extension(source).toLowerCase() != '.wav') throw PadClickError('Envie um arquivo WAV.');
  final x = readWavMono48k(source);
  if (x.length < kRate ~/ 2) throw PadClickError('O pad é curto demais (mínimo de 0,5 s).');
  return _savePad(dataDir, p.basenameWithoutExtension(source), x);
}

String? _keyName(String token) {
  const alias = {'Db': 'C#', 'D#': 'Eb', 'Gb': 'F#', 'G#': 'Ab', 'A#': 'Bb'};
  final t = token.length > 1 ? token[0].toUpperCase() + token.substring(1) : token.toUpperCase();
  final k = alias[t] ?? t;
  return kKeys.contains(k) ? k : null;
}

/// "- C#-Solara Pads" -> (C#, Solara Pads). Nulo se o nome não começa pelo tom.
(String, String)? parsePadFileName(String base) {
  final m = RegExp(r'^[-\s]*([A-Ga-g][#b]?)[\s_-]+(.+)$').firstMatch(base.trim());
  if (m == null) return null;
  final key = _keyName(m.group(1)!);
  return key == null ? null : (key, m.group(2)!.trim());
}

/// Nome do arquivo de um pad de conjunto: `Conjunto [C#]`.
String setFileName(String set, String key) => '$set [$key]';

/// Importa uma pasta com um pad por tom (ex.: `- C#-Solara Pads.wav`) como um conjunto: o app
/// escolhe o arquivo pelo tom da aba. Procura também numa subpasta `wav`. Devolve os tons importados
/// e o que foi recusado.
({String set, List<String> keys, List<String> problems}) importPadFolder(String dataDir, String folder) {
  final d = Directory(folder);
  if (!d.existsSync()) throw PadClickError('Pasta não encontrada.');
  final wavDir = Directory(p.join(folder, 'wav'));
  final files = [
    for (final f in (wavDir.existsSync() ? wavDir : d).listSync().whereType<File>())
      if (p.extension(f.path).toLowerCase() == '.wav' && !p.basename(f.path).startsWith('._')) f,
  ];
  String? set;
  final keys = <String>[];
  final problems = <String>[];
  for (final f in files) {
    final parsed = parsePadFileName(p.basenameWithoutExtension(f.path));
    if (parsed == null) {
      problems.add('${p.basename(f.path)}: não achei o tom no nome');
      continue;
    }
    set ??= parsed.$2;
    try {
      final x = readWavMono48k(f.path);
      if (x.length < kRate ~/ 2) throw PadClickError('curto demais');
      _savePad(dataDir, setFileName(set, parsed.$1), x, overwrite: true);
      keys.add(parsed.$1);
    } on PadClickError catch (e) {
      problems.add('${p.basename(f.path)}: ${e.message}');
    }
  }
  if (set == null) throw PadClickError('Nenhum WAV com o tom no nome (ex.: "- C#-Solara Pads.wav").');
  return (set: set, keys: keys, problems: problems);
}

/// Conjuntos de pads por tom: nome -> tons presentes.
Map<String, Set<String>> listPadSets(String dataDir) {
  final out = <String, Set<String>>{};
  for (final pad in listUserPads(dataDir)) {
    final m = RegExp(r'^(.+) \[([A-G][#b]?)\]$').firstMatch(pad.name);
    if (m != null) out.putIfAbsent(m.group(1)!, () => <String>{}).add(m.group(2)!);
  }
  return out;
}

/// Arquivo do conjunto [set] para o tom [keyIndex]; nulo se o conjunto não tem esse tom.
String? padFileForSet(String dataDir, String set, int keyIndex) {
  final f = File(p.join(padsDir(dataDir), '${setFileName(set, kKeys[keyIndex])}.wav'));
  return f.existsSync() ? f.path : null;
}

void deleteUserPad(UserPad pad) {
  final f = File(pad.path);
  if (f.existsSync()) f.deleteSync();
}

/// O MP3 acrescenta um silêncio de codificador no começo e no fim (~25 a 50 ms); num loop isso vira um
/// buraco a cada volta. Tira do começo e do fim as amostras abaixo de -60 dB, até [maxFrames] de cada lado.
Float64List trimEncoderGap(Float64List x, {int maxFrames = 4800, double floor = 0.001}) {
  var a = 0;
  while (a < maxFrames && a < x.length - 1 && x[a].abs() < floor) {
    a++;
  }
  var b = x.length;
  while (x.length - b < maxFrames && b > a + 1 && x[b - 1].abs() < floor) {
    b--;
  }
  return a == 0 && b == x.length ? x : Float64List.sublistView(x, a, b);
}

/// Leva [source] (WAV, MP3 ou FLAC) a um WAV de 48 kHz dentro de [tmpDir], com o mesmo nome base (o
/// conjunto e o tom saem do nome). WAV volta como está. A leitura de MP3/FLAC é a do motor (a mesma da
/// importação de stems); no MP3 o silêncio do codificador é aparado para o loop não ter buraco.
Future<String> padSourceAsWav(Engine engine, String source, String tmpDir) async {
  final ext = p.extension(source).toLowerCase();
  if (!kPadExtensions.contains(ext)) throw PadClickError('${p.basename(source)}: envie um arquivo WAV, MP3 ou FLAC.');
  if (ext == '.wav') return source;
  Directory(tmpDir).createSync(recursive: true);
  final dst = p.join(tmpDir, '${p.basenameWithoutExtension(source)}.wav');
  final errors = await runConvertJobs(engine, [(source, dst)]);
  if (errors.isNotEmpty) throw PadClickError('${p.basename(source)}: ${errors.join('; ')}');
  if (ext == '.mp3') {
    final x = trimEncoderGap(readWavMono48k(dst));
    File(dst).writeAsBytesSync(wavFloat32(Float32List.fromList(x)));
  }
  return dst;
}

/// [importUserPad] aceitando também MP3 e FLAC.
Future<UserPad> importUserPadAny(Engine engine, String dataDir, String source, {String? tmpDir}) async {
  final tmp = tmpDir ?? p.join(dataDir, 'pad-import-tmp');
  try {
    return importUserPad(dataDir, await padSourceAsWav(engine, source, tmp));
  } finally {
    _rmTmp(tmp, tmpDir == null);
  }
}

/// [importPadFolder] aceitando também MP3 e FLAC (um arquivo por tom).
Future<({String set, List<String> keys, List<String> problems})> importPadFolderAny(
    Engine engine, String dataDir, String folder) async {
  final d = Directory(folder);
  if (!d.existsSync()) throw PadClickError('Pasta não encontrada.');
  final src = Directory(p.join(folder, 'wav')).existsSync() ? Directory(p.join(folder, 'wav')) : d;
  final tmp = p.join(dataDir, 'pad-import-tmp');
  final work = Directory(p.join(tmp, 'pasta'))..createSync(recursive: true);
  final problems = <String>[];
  try {
    for (final f in src.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      if (name.startsWith('._') || !kPadExtensions.contains(p.extension(f.path).toLowerCase())) continue;
      try {
        final w = await padSourceAsWav(engine, f.path, p.join(tmp, 'conv'));
        // WAV direto: usa o próprio arquivo; os convertidos já estão em tmp/conv.
        File(w).copySync(p.join(work.path, '${p.basenameWithoutExtension(f.path)}.wav'));
      } on PadClickError catch (e) {
        problems.add(e.message);
      }
    }
    final r = importPadFolder(dataDir, work.path);
    return (set: r.set, keys: r.keys, problems: [...problems, ...r.problems]);
  } finally {
    _rmTmp(tmp, true);
  }
}

void _rmTmp(String dir, bool remove) {
  if (!remove) return;
  try {
    Directory(dir).deleteSync(recursive: true);
  } catch (_) {}
}
