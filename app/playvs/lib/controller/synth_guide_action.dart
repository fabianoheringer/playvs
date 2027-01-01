// "Criar guia sintética" (spec 0020): fala o nome de cada seção um compasso antes dela e grava a stem
// `guia-sintetica` no pacote da música, ao lado da guia original, que não é apagada.
import 'dart:convert';
import 'dart:io';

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
  SpeakFn speak,
) async {
  if (c.isPlaying) throw const SynthGuideError('Pare a música antes de criar a guia sintética.');
  c.unifyTiming(song, chart);
  final cues = planGuideCues(chart);
  if (cues.isEmpty) throw const SynthGuideError('A música não tem seções. Crie as seções na Montagem primeiro.');
  final frames = song.frames;
  if (frames <= 0) throw const SynthGuideError('A música ainda não foi carregada.');
  final r = await renderSynthGuide(cues, speak, frames);
  final dir = Directory(p.join(song.folder, kConvertedDir))..createSync(recursive: true);
  final file = File(p.join(dir.path, '$kSyntheticGuideId.wav'));
  final tmp = File('${file.path}.tmp')..writeAsBytesSync(wavFloat32(r.samples), flush: true);
  tmp.renameSync(file.path);
  _sigFile(song).writeAsStringSync(synthGuideSignature(chart));
  c.removeStem(song, kSyntheticGuideId); // refazer substitui; nunca acumula versões (R6)
  song.syntheticGuideActive = true;
  await c.addStems(song, [
    StemInfo(id: kSyntheticGuideId, file: '$kConvertedDir/$kSyntheticGuideId.wav', role: 'guide', bus: 0, channels: 1),
  ]);
  return SynthGuideResult(r.warnings, cues.length);
}

