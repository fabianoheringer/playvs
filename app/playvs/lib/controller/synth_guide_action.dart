// "Criar guia sintética" (spec 0020): fala o nome de cada seção um compasso antes dela e grava a stem
// `guia-sintetica` no pacote da música, ao lado da guia original, que não é apagada.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/importer.dart' show kConvertedDir;
import '../model/mix.dart' show kSyntheticGuideId;
import '../model/pad_click.dart' show wavFloat32;
import '../model/synth_guide.dart';
import 'show_controller.dart';

class SynthGuideResult {
  SynthGuideResult(this.warnings, this.cues);
  final List<String> warnings;
  final int cues;
}

/// Assinatura das falas e dos tempos: muda quando seção, nome, BPM ou compasso mudam (R6).
String synthGuideSignature(ChordChart chart) => sha1
    .convert(utf8.encode([
      for (final c in planGuideCues(chart)) '${c.text}@${(c.startSeconds * 1000).round()}-${(c.sectionSeconds * 1000).round()}'
    ].join('|')))
    .toString();

File _sigFile(Song song) => File(p.join(song.folder, kConvertedDir, '$kSyntheticGuideId.assinatura'));

bool hasSyntheticGuide(Song song) => song.stems.any((s) => s.id == kSyntheticGuideId);

/// A guia sintética existe mas foi feita com seções ou tempos diferentes dos de agora.
bool syntheticGuideStale(Song song, ChordChart chart) {
  if (!hasSyntheticGuide(song)) return false;
  final f = _sigFile(song);
  return !f.existsSync() || f.readAsStringSync().trim() != synthGuideSignature(chart);
}

/// Cria (ou refaz) a guia sintética. Não grava nada se a voz falhar (R8); a guia ativa não muda.
/// A nova entra como a guia ativa. Lança [SynthGuideError] com o motivo.
Future<SynthGuideResult> createSyntheticGuide(
  ShowController c,
  Song song,
  ChordChart chart,
  SpeakFn speak, {
  /// Voz dos números da contagem (mais rápida na origem); sem ela, vale [speak].
  SpeakFn? speakCount,
  /// Grava o WAV; trocável nos testes para simular disco cheio ou arquivo travado.
  void Function(File file, Uint8List bytes)? writeFile,
}) async {
  if (c.isPlaying) throw const SynthGuideError('Pare a música antes de criar a guia sintética.');
  c.unifyTiming(song, chart);
  final planWarnings = <String>[];
  final cues = planGuideCues(chart, warnings: planWarnings);
  if (cues.isEmpty) throw const SynthGuideError('A música não tem seções. Crie as seções na Montagem primeiro.');
  final frames = song.frames;
  if (frames <= 0) throw const SynthGuideError('A música ainda não foi carregada.');
  final r = await renderSynthGuide(cues, speak, frames, speakCount: speakCount);
  final dir = Directory(p.join(song.folder, kConvertedDir))..createSync(recursive: true);
  // Arquivo novo a cada vez: no Windows o motor mantém o arquivo da guia atual aberto e não deixa trocá-lo
  // por cima. A guia atual só sai depois que a nova está gravada e carregada; se gravar falhar, nada muda.
  final name = _freeName(dir);
  final file = File(p.join(dir.path, name));
  try {
    (writeFile ?? _atomicWrite)(file, wavFloat32(r.samples));
    _sigFile(song).writeAsStringSync(synthGuideSignature(chart));
  } on FileSystemException {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
    throw const SynthGuideError(
        'Não consegui gravar a guia sintética (disco cheio ou arquivo em uso). A guia que já existe continua como estava.');
  }
  c.removeStem(song, kSyntheticGuideId); // refazer substitui; nunca acumula versões (R6)
  song.syntheticGuideActive = true;
  await c.addStems(song, [
    StemInfo(id: kSyntheticGuideId, file: '$kConvertedDir/$name', role: 'guide', bus: 0, channels: 1),
  ]);
  _removeOldFiles(dir, keep: name);
  return SynthGuideResult([...planWarnings, ...r.warnings], cues.length);
}

/// `guia-sintetica.wav` se livre; senão `guia-sintetica-2.wav`, `-3`...
String _freeName(Directory dir) {
  var name = '$kSyntheticGuideId.wav';
  for (var i = 2; File(p.join(dir.path, name)).existsSync(); i++) {
    name = '$kSyntheticGuideId-$i.wav';
  }
  return name;
}

void _atomicWrite(File file, Uint8List bytes) {
  final tmp = File('${file.path}.tmp')..writeAsBytesSync(bytes, flush: true);
  tmp.renameSync(file.path);
}

/// Apaga as versões antigas da guia sintética. No Windows o motor pode ainda segurar a anterior: fica
/// para a próxima vez (erro ignorado).
void _removeOldFiles(Directory dir, {required String keep}) {
  for (final f in dir.listSync().whereType<File>()) {
    final n = p.basename(f.path);
    if (n != keep && RegExp('^$kSyntheticGuideId(-\\d+)?\\.wav(\\.tmp)?\$').hasMatch(n)) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }
}
