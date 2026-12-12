// Importação de uma pasta de WAVs (spec 0004, Dados do app): confere os arquivos pela ponte,
// escolhe o papel pelo nome e grava o manifesto da spec 0002 em playvs-manifest.json.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/engine.dart';
import 'app_data.dart';
import 'mix.dart';

const String kManifestName = 'playvs-manifest.json';
const String kChartName = 'playvs.cifra.txt';
const int kMaxStems = 64;

/// Papel pelo nome do arquivo: click e guia vão para o bus de click.
String roleForFile(String fileName) {
  final n = p.basenameWithoutExtension(fileName).toLowerCase();
  if (RegExp(r'click|clique|metr[oô]nomo|metronome').hasMatch(n)) return 'click';
  if (RegExp(r'guia|guide|\bcue|cues|vozguia').hasMatch(n)) return 'guide';
  return n;
}

int busForRole(String role) => role == 'click' || role == 'guide' ? 0 : 1;

class ImportResult {
  ImportResult(this.song, this.problems);
  final Song? song;

  /// Arquivos recusados (taxa, formato) ou o motivo de não importar.
  final List<String> problems;
}

/// Lê os papéis de um poc-manifest.json do gerador, se a pasta tiver um.
Map<String, String> _rolesFromPocManifest(String folder) {
  final f = File(p.join(folder, 'poc-manifest.json'));
  if (!f.existsSync()) return const {};
  try {
    final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    return {
      for (final s in j['stems'] as List) (s as Map<String, dynamic>)['file'] as String: (s['role'] ?? '') as String
    };
  } catch (_) {
    return const {};
  }
}

/// Grava o manifesto da música com a mix atual em gainDb (spec 0004, Mix).
void writeManifest(Song song) {
  final gains = effectiveGains(song);
  final j = {
    'format': 0,
    'title': song.title,
    'sampleRate': 48000,
    'stems': [
      for (final s in song.stems) {'id': s.id, 'file': s.file, 'role': s.role, 'gainDb': gains[s.id] ?? 0}
    ],
  };
  final f = File(song.manifestPath);
  final tmp = File('${song.manifestPath}.tmp');
  tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(j), flush: true);
  // rename troca o arquivo de uma vez (no Windows, MoveFileEx com substituição).
  tmp.renameSync(f.path);
}

Future<ImportResult> importFolder(Engine engine, String folder, {String? id}) async {
  final scan = await engine.scanFolder(folder);
  if (!scan.ok) return ImportResult(null, [scan.error]);
  final files = [for (final f in scan.json['files'] as List) f as Map<String, dynamic>];
  final problems = <String>[];
  final good = <Map<String, dynamic>>[];
  for (final f in files) {
    if (f['ok'] == true) {
      good.add(f);
    } else {
      problems.add('${f['file']}: ${f['error']}');
    }
  }
  if (good.isEmpty) {
    return ImportResult(null, [...problems, if (files.isEmpty) 'nenhum WAV na pasta $folder']);
  }
  if (good.length > kMaxStems) {
    return ImportResult(null, ['a pasta tem ${good.length} WAVs; o motor toca até $kMaxStems por música']);
  }
  final pocRoles = _rolesFromPocManifest(folder);
  final used = <String>{};
  final stems = <StemInfo>[];
  var frames = 0;
  for (final f in good) {
    final file = f['file'] as String;
    var stemId = p.basenameWithoutExtension(file);
    var k = 2;
    while (!used.add(stemId)) {
      stemId = '${p.basenameWithoutExtension(file)}-${k++}';
    }
    final role = pocRoles[file] ?? roleForFile(file);
    stems.add(StemInfo(id: stemId, file: file, role: role, bus: busForRole(role), channels: (f['channels'] as num).toInt()));
    frames = frames > (f['frames'] as num).toInt() ? frames : (f['frames'] as num).toInt();
  }
  final chart = File(p.join(folder, kChartName));
  final song = Song(
    id: id ?? newId(),
    title: p.basename(folder),
    folder: folder,
    manifestPath: p.join(folder, kManifestName),
    frames: frames,
    stems: stems,
    chartPath: chart.existsSync() ? chart.path : null,
  );
  try {
    writeManifest(song);
  } catch (e) {
    return ImportResult(null, [...problems, 'não consegui gravar o manifesto em $folder: $e']);
  }
  final info = await engine.songInfo(song.manifestPath);
  if (!info.ok) return ImportResult(null, [...problems, info.error]);
  return ImportResult(song, problems);
}
