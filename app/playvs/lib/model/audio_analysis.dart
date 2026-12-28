// Detecção de BPM, início, compasso e tom pelos WAVs da música (spec 0004, R19). Roda fora da
// tela (num isolate) e nunca com a música tocando, para não disputar o disco com o motor.
//
// - BPM, início e compasso vêm do stem de click: cada batida é achada com precisão de 1 ms, e uma
//   reta (tempo = início + n × período) passa por todas, então o BPM sai com erro bem menor que
//   1 ms por batida. O compasso é a repetição do acento (batida mais forte ou mais aguda).
// - O tom vem dos stems tonais da banda (sem bateria, click e guia): perfil de croma (energia de
//   cada nota) comparado com os perfis de Krumhansl-Kessler das 24 tonalidades.
// - Sem click, BPM e tom podem vir do nome da pasta ou dos arquivos ("72 BPM", "Tom G").
import 'tempo_map.dart';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'app_data.dart';

/// Versão do algoritmo: subir faz o app analisar de novo as músicas já analisadas.
const int kAnalysisVersion = 2; // 2: plano de andamento pelo click (spec 0014)

class SongAnalysis {
  SongAnalysis({
    this.bpm,
    this.key,
    this.beatsPerBar,
    this.startSeconds,
    this.tempoVaries = false,
    this.bpmSource = '',
    this.keySource = '',
    this.note,
    this.tempoPlan,
    this.version = kAnalysisVersion,
  });

  factory SongAnalysis.fromJson(Map<String, dynamic> j) => SongAnalysis(
    bpm: (j['bpm'] as num?)?.toDouble(),
    key: j['key'] as String?,
    beatsPerBar: (j['beatsPerBar'] as num?)?.toInt(),
    startSeconds: (j['startSeconds'] as num?)?.toDouble(),
    tempoVaries: j['tempoVaries'] == true,
    bpmSource: (j['bpmSource'] ?? '') as String,
    keySource: (j['keySource'] ?? '') as String,
    note: j['note'] as String?,
    tempoPlan: TempoPlan.fromJson(j['tempoPlan']),
    version: (j['version'] as num?)?.toInt() ?? 0,
  );

  final double? bpm;
  final String? key;
  final int? beatsPerBar;

  /// Segundos do começo dos WAVs até o primeiro tempo forte do click.
  final double? startSeconds;

  /// O click muda de andamento: o BPM é a média.
  final bool tempoVaries;

  /// 'click' ou 'nome'.
  final String bpmSource;

  /// 'audio' ou 'nome'.
  final String keySource;

  /// O que não deu para detectar, em português, para a tela.
  final String? note;

  /// Andamento por trechos achado no click (spec 0014); nulo se o andamento não muda.
  final TempoPlan? tempoPlan;
  final int version;

  Map<String, dynamic> toJson() => {
    if (bpm != null) 'bpm': bpm,
    if (key != null) 'key': key,
    if (beatsPerBar != null) 'beatsPerBar': beatsPerBar,
    if (startSeconds != null) 'startSeconds': startSeconds,
    if (tempoVaries) 'tempoVaries': true,
    'bpmSource': bpmSource,
    'keySource': keySource,
    if (note != null) 'note': note,
    if (tempoPlan != null) 'tempoPlan': tempoPlan!.toJson(),
    'version': version,
  };
}

// ------------------------------------------------------------------ pedido (vai para o isolate)

/// Só tipos simples, para atravessar para o isolate.
class AnalysisRequest {
  AnalysisRequest({
    required this.folder,
    required this.title,
    required this.clickFiles,
    required this.tonalFiles,
    this.maxSeconds,
  });

  factory AnalysisRequest.forSong(Song song) {
    String path(StemInfo s) => p.isAbsolute(s.file) ? s.file : p.join(song.folder, s.file);
    final clicks = [
      for (final s in song.stems)
        if (s.role == 'click') path(s),
    ];
    final band = [
      for (final s in song.stems)
        if (!s.isClickBus && s.role != 'click' && s.role != 'guide') s,
    ];
    var tonal = [
      for (final s in band)
        if (!_percussive.hasMatch(s.id.toLowerCase())) path(s),
    ];
    if (tonal.isEmpty) tonal = [for (final s in band) path(s)];
    return AnalysisRequest(
      folder: song.folder,
      title: song.title,
      clickFiles: clicks,
      tonalFiles: tonal.take(kMaxTonalStems).toList(),
      // Só até o fim marcado na Montagem; o áudio que sobra depois não conta.
      maxSeconds: song.playFrames < song.frames ? song.playFrames / 48000.0 : null,
    );
  }

  factory AnalysisRequest.fromList(List<Object?> l) => AnalysisRequest(
    folder: l[0] as String,
    title: l[1] as String,
    clickFiles: (l[2] as List).cast<String>(),
    tonalFiles: (l[3] as List).cast<String>(),
    maxSeconds: (l[4] as num?)?.toDouble(),
  );

  final String folder;
  final String title;
  final List<String> clickFiles;
  final List<String> tonalFiles;

  /// Limite de leitura em segundos (fim marcado); nulo = arquivo todo.
  final double? maxSeconds;

  List<Object?> toList() => [folder, title, clickFiles, tonalFiles, maxSeconds];
}

const int kMaxTonalStems = 10;
final RegExp _percussive = RegExp(
  r'drum|bateria|batera|perc|kick|bumbo|caixa|snare|hat|prato|overhead|\boh\b|room|loop|sfx|\bfx\b|efeito|ambien|shaker|pandeiro|cajon',
);

/// Faz a análise toda (síncrona: chame num isolate).
SongAnalysis analyzeSongFiles(AnalysisRequest req) {
  final notes = <String>[];
  ClickTempo? tempo;
  TempoPlan? plan;
  for (final f in req.clickFiles) {
    try {
      final env = readClickEnvelope(f, maxSeconds: req.maxSeconds ?? 1e9);
      tempo = detectClickTempo(env);
      plan = detectTempoPlan(env, startSeconds: tempo?.startSeconds, beatsPerBar: tempo?.beatsPerBar ?? 4);
    } catch (e) {
      notes.add('click: $e');
    }
    if (tempo != null || plan != null) break;
  }
  if (req.clickFiles.isEmpty) notes.add('sem stem de click');
  if (req.clickFiles.isNotEmpty && tempo == null && plan == null && notes.isEmpty) notes.add('o click não tem batidas regulares');

  String? key;
  if (req.tonalFiles.isNotEmpty) {
    try {
      key = detectKey(readTonalMix(req.tonalFiles, maxSeconds: req.maxSeconds ?? 1e9));
    } catch (e) {
      notes.add('tom: $e');
    }
  } else {
    notes.add('sem stems tonais para o tom');
  }

  final byName = guessFromNames([req.folder, req.title, ...req.clickFiles, ...req.tonalFiles]);
  double? bpm = tempo?.bpm ?? plan?.bpm;
  var bpmSource = tempo != null || plan != null ? 'click' : '';
  if (bpm == null && byName.bpm != null) {
    bpm = byName.bpm;
    bpmSource = 'nome';
  }
  var keySource = key != null ? 'audio' : '';
  // O nome escrito por quem fez a multitrack vale mais que a estimativa pelo áudio.
  if (byName.key != null) {
    key = byName.key;
    keySource = 'nome';
  }
  return SongAnalysis(
    bpm: bpm,
    key: key,
    beatsPerBar: tempo?.beatsPerBar,
    startSeconds: tempo?.startSeconds,
    tempoVaries: (tempo?.varies ?? false) || plan != null,
    tempoPlan: plan,
    bpmSource: bpmSource,
    keySource: keySource,
    note: bpm == null || key == null ? (notes.isEmpty ? null : notes.join('; ')) : null,
  );
}

/// Entrada do isolate: [SendPort, pedido].
void analysisIsolateMain(List<Object?> args) {
  final reply = args[0] as SendPort;
  try {
    reply.send(analyzeSongFiles(AnalysisRequest.fromList((args[1] as List).cast<Object?>())).toJson());
  } catch (e) {
    reply.send('$e');
  }
}

// ------------------------------------------------------------------ nomes

class NameGuess {
  NameGuess(this.bpm, this.key);
  final double? bpm;
  final String? key;
}

NameGuess guessFromNames(List<String> names) {
  double? bpm;
  String? key;
  for (final raw in names) {
    final n = p.basename(raw);
    if (bpm == null) {
      final m =
          RegExp(r'(\d{2,3}(?:[.,]\d+)?)\s*bpm', caseSensitive: false).firstMatch(n) ??
          RegExp(r'bpm\s*[:\-=_ ]?\s*(\d{2,3}(?:[.,]\d+)?)', caseSensitive: false).firstMatch(n);
      final v = m == null ? null : double.tryParse(m.group(1)!.replaceAll(',', '.'));
      if (v != null && v >= 20 && v <= 400) bpm = v;
    }
    if (key == null) {
      final m = RegExp(
        r'(?:\btom|\bkey)\s*[:\-=_ ]?\s*([A-G](?:#|b)?m?)(?![a-z#])',
        caseSensitive: false,
      ).firstMatch(n);
      if (m != null) {
        final k = m.group(1)!;
        key = k[0].toUpperCase() + k.substring(1);
      }
    }
  }
  return NameGuess(bpm, key);
}

// ------------------------------------------------------------------ WAV

class WavInfo {
  WavInfo(this.channels, this.rate, this.bits, this.isFloat, this.dataOffset, this.frames);
  final int channels;
  final int rate;
  final int bits;
  final bool isFloat;
  final int dataOffset;
  final int frames;
  int get bytesPerFrame => channels * bits ~/ 8;
}

WavInfo readWavInfo(RandomAccessFile f) {
  final len = f.lengthSync();
  f.setPositionSync(0);
  final head = f.readSync(12);
  if (head.length < 12 ||
      String.fromCharCodes(head.sublist(0, 4)) != 'RIFF' ||
      String.fromCharCodes(head.sublist(8, 12)) != 'WAVE') {
    throw const FormatException('não é WAV');
  }
  var pos = 12;
  int? channels, rate, bits, format;
  while (pos + 8 <= len) {
    f.setPositionSync(pos);
    final h = f.readSync(8);
    final id = String.fromCharCodes(h.sublist(0, 4));
    final size = ByteData.sublistView(h).getUint32(4, Endian.little);
    if (id == 'fmt ') {
      final b = ByteData.sublistView(f.readSync(math.min(size, 40)));
      format = b.getUint16(0, Endian.little);
      channels = b.getUint16(2, Endian.little);
      rate = b.getUint32(4, Endian.little);
      bits = b.getUint16(14, Endian.little);
      if (format == 0xFFFE && b.lengthInBytes >= 26) format = b.getUint16(24, Endian.little);
    } else if (id == 'data') {
      if (channels == null || rate == null || bits == null || format == null) {
        throw const FormatException('WAV sem fmt');
      }
      final isFloat = format == 3;
      if (!(format == 1 && (bits == 16 || bits == 24 || bits == 32)) && !(isFloat && (bits == 32 || bits == 64))) {
        throw FormatException('formato de WAV não suportado ($format, $bits bits)');
      }
      final dataSize = math.min(size, len - pos - 8);
      return WavInfo(channels, rate, bits, isFloat, pos + 8, dataSize ~/ (channels * bits ~/ 8));
    }
    pos += 8 + size + (size & 1);
  }
  throw const FormatException('WAV sem dados');
}

/// Lê o WAV em blocos mono (média dos canais), chamando [onBlock] com amostras de -1 a 1.
/// Lê até [maxSeconds].
WavInfo readWavMono(String path, void Function(Float64List mono, int count) onBlock, {double maxSeconds = 1e9}) {
  final f = File(path).openSync();
  try {
    final info = readWavInfo(f);
    const blockFrames = 65536;
    final mono = Float64List(blockFrames);
    final total = math.min(info.frames, (maxSeconds * info.rate).floor());
    f.setPositionSync(info.dataOffset);
    var done = 0;
    final ch = info.channels;
    final bpf = info.bytesPerFrame;
    while (done < total) {
      final n = math.min(blockFrames, total - done);
      final bytes = f.readSync(n * bpf);
      final got = bytes.length ~/ bpf;
      if (got == 0) break;
      final bd = ByteData.sublistView(bytes);
      for (var i = 0; i < got; i++) {
        var sum = 0.0;
        for (var c = 0; c < ch; c++) {
          final o = i * bpf + c * (info.bits ~/ 8);
          sum += switch ((info.isFloat, info.bits)) {
            (true, 32) => bd.getFloat32(o, Endian.little),
            (true, _) => bd.getFloat64(o, Endian.little),
            (false, 16) => bd.getInt16(o, Endian.little) / 32768.0,
            (false, 24) => ((bd.getUint8(o) | (bd.getUint8(o + 1) << 8) | (bd.getInt8(o + 2) << 16))) / 8388608.0,
            _ => bd.getInt32(o, Endian.little) / 2147483648.0,
          };
        }
        mono[i] = sum / ch;
      }
      onBlock(mono, got);
      done += got;
      if (got < n) break;
    }
    return info;
  } finally {
    f.closeSync();
  }
}

// ------------------------------------------------------------------ click

/// Pico absoluto e cruzamentos por zero de cada milissegundo do click.
class ClickEnvelope {
  ClickEnvelope(this.peak, this.zeroCrossings, this.msPerHop);
  final Float32List peak;
  final Uint16List zeroCrossings;
  final double msPerHop;
}

ClickEnvelope readClickEnvelope(String path, {double maxSeconds = 1e9}) {
  final peaks = <double>[];
  final zcs = <int>[];
  const hop = 48;
  var inHop = 0;
  var peak = 0.0;
  var zc = 0;
  var last = 0.0;
  final info = readWavMono(path, (mono, count) {
    for (var i = 0; i < count; i++) {
      final v = mono[i];
      final a = v.abs();
      if (a > peak) peak = a;
      if ((v >= 0) != (last >= 0)) zc++;
      last = v;
      if (++inHop == hop) {
        peaks.add(peak);
        zcs.add(zc);
        inHop = 0;
        peak = 0;
        zc = 0;
      }
    }
  }, maxSeconds: maxSeconds);
  return ClickEnvelope(Float32List.fromList(peaks), Uint16List.fromList(zcs), 48 * 1000 / info.rate);
}

class ClickTempo {
  ClickTempo(this.bpm, this.startSeconds, this.beatsPerBar, this.varies, this.beats);
  final double bpm;
  final double startSeconds;
  final int beatsPerBar;
  final bool varies;
  final int beats;
}

class _Onsets {
  _Onsets(this.onsets, this.strength, this.bright);
  final List<int> onsets;
  final List<double> strength;
  final List<double> bright;
}

_Onsets _findClickOnsets(ClickEnvelope env, Float32List x, double on, double quiet) {
  final refractory = (60 / env.msPerHop).round();
  final onsets = <int>[];
  final strength = <double>[];
  final bright = <double>[];
  var i = 1;
  while (i < x.length) {
    if (x[i] >= on && x[i - 1] < on) {
      // Volta até o primeiro ms acima do silêncio: é ali que a batida começa.
      var s = i;
      while (s > 0 && x[s - 1] >= quiet && i - s < 5) {
        s--;
      }
      var mx = 0.0;
      var z = 0;
      for (var k = s; k < math.min(x.length, s + 15); k++) {
        if (x[k] > mx) mx = x[k];
        z += env.zeroCrossings[k];
      }
      onsets.add(s);
      strength.add(mx);
      bright.add(z.toDouble());
      i = s + refractory;
      continue;
    }
    i++;
  }
  return _Onsets(onsets, strength, bright);
}

/// Acha as batidas no envelope do click e o andamento delas. Nulo se não houver pelo menos 8
/// batidas regulares.
ClickTempo? detectClickTempo(ClickEnvelope env) {
  final x = env.peak;
  if (x.length < 100) return null;
  final sorted = Float32List.fromList(x)..sort();
  final ref = sorted[(sorted.length * 0.995).floor().clamp(0, sorted.length - 1)];
  if (ref < 1e-4) return null;
  final on = 0.25 * ref;
  final quiet = 0.12 * ref;
  final found = _findClickOnsets(env, x, on, quiet);
  final onsets = found.onsets, strength = found.strength, bright = found.bright;
  if (onsets.length < 8) return null;

  // Período provisório: mediana dos intervalos entre 0,15 s e 3 s.
  final gaps = <double>[
    for (var k = 1; k < onsets.length; k++)
      if ((onsets[k] - onsets[k - 1]) * env.msPerHop >= 150 && (onsets[k] - onsets[k - 1]) * env.msPerHop <= 3000)
        (onsets[k] - onsets[k - 1]).toDouble(),
  ]..sort();
  if (gaps.length < 6) return null;
  var period = gaps[gaps.length ~/ 2];
  var t0 = onsets.first.toDouble();

  // Reta por mínimos quadrados: onset = t0 + n × período, tirando quem está fora da grade.
  var keep = List<bool>.filled(onsets.length, true);
  var resid = 0.0;
  List<int> idx = const [];
  for (var pass = 0; pass < 3; pass++) {
    idx = [for (final o in onsets) ((o - t0) / period).round()];
    var n = 0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (var k = 0; k < onsets.length; k++) {
      if (!keep[k]) continue;
      final xx = idx[k].toDouble(), yy = onsets[k].toDouble();
      n++;
      sx += xx;
      sy += yy;
      sxx += xx * xx;
      sxy += xx * yy;
    }
    final den = n * sxx - sx * sx;
    if (n < 8 || den == 0) return null;
    period = (n * sxy - sx * sy) / den;
    t0 = (sy - period * sx) / n;
    var ss = 0.0;
    var m = 0;
    keep = List<bool>.filled(onsets.length, true);
    for (var k = 0; k < onsets.length; k++) {
      final r = onsets[k] - (t0 + period * ((onsets[k] - t0) / period).round());
      if (r.abs() * env.msPerHop > 25) {
        keep[k] = false;
      } else {
        ss += r * r;
        m++;
      }
    }
    resid = m == 0 ? 1e9 : math.sqrt(ss / m) * env.msPerHop;
    if (m < onsets.length * 0.6) return null;
  }
  idx = [for (final o in onsets) ((o - t0) / period).round()];
  final periodMs = period * env.msPerHop;
  var bpm = 60000 / periodMs;
  if ((bpm - bpm.roundToDouble()).abs() < 0.03) bpm = bpm.roundToDouble();
  bpm = (bpm * 100).round() / 100;
  final outliers = keep.where((k) => !k).length;
  final varies = resid > 4 || outliers > onsets.length * 0.1;

  // Compasso: o acento que se repete a cada N batidas (mais forte ou mais agudo).
  var bestN = 4, bestPhase = -1;
  var bestScore = 2.0; // abaixo disso não há acento claro: fica 4/4 a partir da primeira batida
  // Acento por volume, por agudo (mais cruzamentos por zero) ou por grave.
  for (final feature in [
    strength,
    bright,
    [for (final b in bright) -b],
  ]) {
    for (final nb in [2, 3, 4, 5, 6, 7, 8, 9, 12]) {
      for (var ph = 0; ph < nb; ph++) {
        final a = <double>[], b = <double>[];
        for (var k = 0; k < onsets.length; k++) {
          if (!keep[k]) continue;
          ((idx[k] % nb + nb) % nb == ph ? a : b).add(feature[k]);
        }
        if (a.length < 3 || b.length < 3) continue;
        final ma = a.reduce((u, v) => u + v) / a.length;
        final mb = b.reduce((u, v) => u + v) / b.length;
        double variance(List<double> l, double m) => l.fold(0.0, (s, v) => s + (v - m) * (v - m)) / l.length;
        final pooled = math.sqrt((variance(a, ma) + variance(b, mb)) / 2) + 1e-6 * (mb.abs() + 1e-3);
        final score = (ma - mb) / pooled;
        // Empate (até 1%): fica o N menor, que vem antes.
        if (score > bestScore * 1.01) {
          bestScore = score;
          bestN = nb;
          bestPhase = ph;
        }
      }
    }
  }
  final firstIdx = idx.first;
  var downIdx = firstIdx;
  if (bestPhase >= 0) {
    while ((downIdx % bestN + bestN) % bestN != bestPhase) {
      downIdx++;
    }
  }
  final startMs = (t0 + period * downIdx) * env.msPerHop;
  return ClickTempo(bpm, math.max(0, startMs / 1000), bestPhase >= 0 ? bestN : 4, varies, onsets.length);
}

/// Andamento por trechos achado no click (spec 0014): o BPM do começo e as mudanças depois dele.
class TempoPlan {
  TempoPlan(this.bpm, this.changes);
  static TempoPlan? fromJson(Object? j) {
    if (j is! Map<String, dynamic> || j['bpm'] is! num) return null;
    final changes = tempoChangesFromJson(j['changes']);
    return changes.isEmpty ? null : TempoPlan((j['bpm'] as num).toDouble(), changes);
  }

  final double bpm;
  final List<TempoChange> changes;

  Map<String, dynamic> toJson() => {'bpm': bpm, 'changes': [for (final c in changes) c.toJson()]};
}

double _median(List<double> v) {
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

double _roundBpm(double bpm) {
  if ((bpm - bpm.roundToDouble()).abs() < 0.03) return bpm.roundToDouble();
  return (bpm * 100).round() / 100;
}

/// Acha trechos de andamento firme no click. Nulo se o andamento não muda (ou se não há batidas
/// suficientes). Cada trecho tem pelo menos 8 batidas e difere do anterior em mais de 3%; o
/// compasso da mudança é o da batida onde o trecho começa, contado a partir do primeiro tempo
/// forte ([startSeconds]). Só sugere: quem aplica é a pessoa.
TempoPlan? detectTempoPlan(ClickEnvelope env, {required double? startSeconds, required int beatsPerBar}) {
  final x = env.peak;
  if (x.length < 100 || beatsPerBar < 1) return null;
  final sorted = Float32List.fromList(x)..sort();
  final ref = sorted[(sorted.length * 0.995).floor().clamp(0, sorted.length - 1)];
  if (ref < 1e-4) return null;
  final found = _findClickOnsets(env, x, 0.25 * ref, 0.12 * ref);
  if (found.onsets.length < 16) return null;
  final seconds = [for (final o in found.onsets) o * env.msPerHop / 1000];

  // Batidas, preenchendo as que o click pulou (intervalo de 2, 3... períodos).
  final raw = <double>[for (var k = 1; k < seconds.length; k++) seconds[k] - seconds[k - 1]];
  var prev = _median(raw.take(8).toList());
  final beats = <double>[seconds.first];
  for (var k = 1; k < seconds.length; k++) {
    final gap = seconds[k] - seconds[k - 1];
    final n = math.max(1, (gap / prev).round());
    if (n > 1 && (gap / n - prev).abs() / prev < 0.1) {
      for (var j = 1; j <= n; j++) {
        beats.add(seconds[k - 1] + gap * j / n);
      }
      prev = gap / n;
    } else if (n == 1 && gap > 0.6 * prev && gap < 1.6 * prev) {
      beats.add(seconds[k]);
      prev = gap;
    }
    // Outro intervalo (ruído, pausa longa): a batida não entra.
  }
  if (beats.length < 16) return null;
  final d = <double>[for (var k = 1; k < beats.length; k++) beats[k] - beats[k - 1]];

  double window(int i) => _median(d.sublist(i, math.min(d.length, i + 6)));
  final starts = <int>[0]; // índice da batida onde cada trecho começa
  var cur = window(0);
  var i = 1;
  while (i + 9 < d.length) {
    final w = window(i);
    // Muda de trecho quando a janela se afasta mais de 3% e a janela 3 batidas depois confirma
    // (não está no meio da transição).
    if ((w - cur).abs() / cur > 0.03 && (window(i + 3) - w).abs() / w < 0.015) {
      starts.add(i);
      cur = w;
      i += 6;
      continue;
    }
    i++;
  }
  if (starts.length < 2) return null;

  // Trecho = batidas [starts[s], starts[s+1]); BPM pela mediana dos períodos dele.
  final segs = <({int from, double bpm})>[];
  for (var s = 0; s < starts.length; s++) {
    final from = starts[s];
    final to = s + 1 < starts.length ? starts[s + 1] : d.length;
    if (to - from < 8) continue;
    final bpm = _roundBpm(60 / _median(d.sublist(from, to)));
    if (segs.isNotEmpty && (bpm - segs.last.bpm).abs() / segs.last.bpm <= 0.03) continue;
    segs.add((from: from, bpm: bpm));
  }
  if (segs.length < 2) return null;

  // Compasso de cada trecho: batidas desde o primeiro tempo forte, em compassos inteiros.
  var down = 0;
  if (startSeconds != null) {
    var best = 1e9;
    for (var k = 0; k < beats.length; k++) {
      final dist = (beats[k] - startSeconds).abs();
      if (dist < best) {
        best = dist;
        down = k;
      }
    }
  }
  var initial = segs.first.bpm;
  final changes = <TempoChange>[];
  for (var s = 1; s < segs.length; s++) {
    final bar = ((segs[s].from - down) / beatsPerBar).round();
    if (bar < 1) {
      initial = segs[s].bpm; // já valia antes do primeiro compasso
    } else if (changes.isEmpty || changes.last.bar != bar) {
      changes.add(TempoChange(bar, segs[s].bpm));
    }
  }
  final plan = normalizeTempoChanges(changes, initial);
  return plan.isEmpty ? null : TempoPlan(initial, plan);
}

// ------------------------------------------------------------------ tom

/// Soma dos stems tonais, reduzida para ~12 kHz (média de 4 amostras), até 6 min.
class TonalMix {
  TonalMix(this.samples, this.rate);
  final Float64List samples;
  final double rate;
}

TonalMix readTonalMix(List<String> files, {double maxSeconds = 1e9}) {
  Float64List? mix;
  var rate = 12000.0;
  var read = 0;
  Object? lastError;
  for (final f in files) {
    final WavInfo info;
    try {
      final raf = File(f).openSync();
      try {
        info = readWavInfo(raf);
      } finally {
        raf.closeSync();
      }
    } catch (e) {
      lastError = e; // um stem ilegível não impede o tom pelos outros
      continue;
    }
    final secs = math.min(math.min(info.frames / info.rate, 360.0), maxSeconds);
    final out = mix ??= Float64List((secs * info.rate / 4).floor());
    rate = info.rate / 4;
    var pos = 0;
    var acc = 0.0;
    var inGroup = 0;
    readWavMono(f, (mono, count) {
      for (var i = 0; i < count; i++) {
        acc += mono[i];
        if (++inGroup == 4) {
          if (pos < out.length) out[pos] += acc / 4;
          pos++;
          acc = 0;
          inGroup = 0;
        }
      }
    }, maxSeconds: secs);
    read++;
  }
  if (read == 0 && lastError != null) throw lastError;
  return TonalMix(mix ?? Float64List(0), rate);
}

const _majorNames = ['C', 'Db', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
const _minorNames = ['Cm', 'C#m', 'Dm', 'Ebm', 'Em', 'Fm', 'F#m', 'Gm', 'G#m', 'Am', 'Bbm', 'Bm'];
const _kkMajor = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88];
const _kkMinor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17];

/// Energia de cada nota (0 = C) somada na música.
List<double> chromaOf(TonalMix m) {
  const n = 8192;
  final chroma = List<double>.filled(12, 0);
  if (m.samples.length < n) return chroma;
  final window = Float64List(n);
  for (var i = 0; i < n; i++) {
    window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1));
  }
  final binNote = Int32List(n ~/ 2);
  for (var k = 0; k < n ~/ 2; k++) {
    final f = k * m.rate / n;
    if (f < 55 || f > 2000) {
      binNote[k] = -1;
      continue;
    }
    final midi = 69 + 12 * math.log(f / 440) / math.ln2;
    binNote[k] = (midi.round() % 12 + 12) % 12;
  }
  final re = Float64List(n), im = Float64List(n);
  for (var start = 0; start + n <= m.samples.length; start += n) {
    var energy = 0.0;
    for (var i = 0; i < n; i++) {
      re[i] = m.samples[start + i] * window[i];
      im[i] = 0;
      energy += re[i] * re[i];
    }
    if (energy < 1e-8) continue;
    fft(re, im);
    final frame = List<double>.filled(12, 0);
    var total = 0.0;
    for (var k = 1; k < n ~/ 2; k++) {
      final note = binNote[k];
      if (note < 0) continue;
      final mag = math.sqrt(re[k] * re[k] + im[k] * im[k]);
      frame[note] += mag;
      total += mag;
    }
    if (total <= 0) continue;
    for (var c = 0; c < 12; c++) {
      chroma[c] += frame[c] / total;
    }
  }
  return chroma;
}

double _corr(List<double> a, List<double> b, int shift) {
  final n = a.length;
  final ma = a.reduce((x, y) => x + y) / n;
  final mb = b.reduce((x, y) => x + y) / n;
  var num = 0.0, da = 0.0, db = 0.0;
  for (var i = 0; i < n; i++) {
    final x = a[(i + shift) % n] - ma;
    final y = b[i] - mb;
    num += x * y;
    da += x * x;
    db += y * y;
  }
  return da == 0 || db == 0 ? 0 : num / math.sqrt(da * db);
}

/// Tonalidade mais provável ("G", "Em"...), ou nulo sem som tonal.
String? detectKey(TonalMix m) {
  final chroma = chromaOf(m);
  if (chroma.every((v) => v == 0)) return null;
  var best = -2.0;
  String? key;
  for (var t = 0; t < 12; t++) {
    final maj = _corr(chroma, _kkMajor, t);
    final min = _corr(chroma, _kkMinor, t);
    if (maj > best) {
      best = maj;
      key = _majorNames[t];
    }
    if (min > best) {
      best = min;
      key = _minorNames[t];
    }
  }
  return best > 0.3 ? key : null;
}

/// FFT complexa no lugar (radix 2; n potência de 2).
void fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; (j & bit) != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * math.pi / len;
    final wr = math.cos(ang), wi = math.sin(ang);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var k = 0; k < len ~/ 2; k++) {
        final a = i + k, b = i + k + len ~/ 2;
        final xr = re[b] * cr - im[b] * ci;
        final xi = re[b] * ci + im[b] * cr;
        re[b] = re[a] - xr;
        im[b] = im[a] - xi;
        re[a] += xr;
        im[a] += xi;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}
