// Importação de uma pasta de WAVs, MP3 e FLAC (spec 0004, Dados do app): confere os arquivos pela ponte,
// escolhe o papel pelo nome e grava o manifesto da spec 0002 em playvs-manifest.json. WAV em outra
// taxa (44,1 kHz, 96 kHz...) é convertido uma vez para 48 kHz em playvs-48k/ (R18); MP3 vira WAV
// de 48 kHz ali também (R33), em `<nome>.mp3.wav`; FLAC (stems da nuvem, spec 0016) idem, em `<nome>.flac.wav`.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../engine/engine.dart';
import 'app_data.dart';
import 'mix.dart';

const String kManifestName = 'playvs-manifest.json';
const String kChartName = 'playvs.cifra.txt';
const int kMaxStems = 64;

/// Subpasta da música com os WAVs convertidos para 48 kHz (spec 0004, R18).
const String kConvertedDir = 'playvs-48k';

/// Nome do convertido em playvs-48k/: o WAV mantém o nome; o MP3 ganha `.wav` no fim (R33), para não
/// colidir com um WAV de mesmo nome na pasta.
String convertedName(String file) => p.extension(file).toLowerCase() == '.wav' ? file : '$file.wav';

/// Progresso da conversão: arquivos prontos de [total].
typedef ImportProgress = void Function(int done, int total);

/// Papel pelo nome do arquivo: click e guia vão para o bus de click.
String roleForFile(String fileName) {
  final n = p.basenameWithoutExtension(fileName).toLowerCase();
  if (RegExp(r'click|clique|metr[oô]nomo|metronome').hasMatch(n)) return 'click';
  if (RegExp(r'guia|guide|\bcue|cues|vozguia').hasMatch(n)) return 'guide';
  if (RegExp(r'^pad($|[\s_-])').hasMatch(n)) return 'pad';
  return n;
}

int busForRole(String role) => role == 'click' || role == 'guide' || role == 'pad' ? 0 : 1;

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
      for (final s in j['stems'] as List) (s as Map<String, dynamic>)['file'] as String: (s['role'] ?? '') as String,
    };
  } catch (_) {
    return const {};
  }
}

/// Grava o manifesto da música com a mix atual em gainDb (spec 0004, Mix).
/// Com [path] e [fileOverrides] (stem → arquivo) grava a versão em outro tom (spec 0019) sem tocar no manifesto da música.
void writeManifest(Song song, {String? path, Map<String, String> fileOverrides = const {}}) {
  final target = path ?? song.manifestPath;
  final gains = effectiveGains(song);
  final j = {
    'format': 0,
    'title': song.title,
    'sampleRate': 48000,
    // Fim marcado na Montagem (spec 0004, R37); o motor toca até ele.
    if (song.endFrame != null) 'endSample': song.endFrame,
    'stems': [
      for (final s in song.stems) {'id': s.id, 'file': fileOverrides[s.id] ?? s.file, 'role': s.role, 'gainDb': gains[s.id] ?? 0},
    ],
  };
  final f = File(target);
  final tmp = File('$target.tmp');
  tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(j), flush: true);
  // rename troca o arquivo de uma vez (no Windows, MoveFileEx com substituição).
  tmp.renameSync(f.path);
}

/// Importa os WAV/MP3/FLAC da pasta: o que não está em 48 kHz é convertido para `playvs-48k/`.
/// Com [discardOriginals] (pastas que o próprio app administra: cache da biblioteca na nuvem), o original
/// convertido é apagado no fim: fica só o áudio no padrão do motor, o que poupa espaço e leitura.
/// Nunca use em pasta do usuário: o original dele não pode ser apagado.
Future<ImportResult> importFolder(Engine engine, String folder,
    {String? id, ImportProgress? onProgress, bool discardOriginals = false}) async {
  final scan = await engine.scanFolder(folder);
  if (!scan.ok) return ImportResult(null, [scan.error]);
  final files = [for (final f in scan.json['files'] as List) f as Map<String, dynamic>];
  final problems = <String>[];
  if (files.isEmpty) {
    // Música baixada da biblioteca: vem só com o manifesto e os convertidos (playvs-48k), sem os
    // originais. Se o manifesto lê, a música já está pronta.
    final ready = await _fromManifest(engine, folder, id);
    if (ready != null) return ImportResult(ready, problems);
  }
  final good = <Map<String, dynamic>>[];
  final toConvert = <Map<String, dynamic>>[];
  // baixo.wav e baixo.mp3 (ou .flac) na mesma pasta são quase sempre o mesmo stem: fica o WAV (R33).
  final wavNames = {
    for (final f in files)
      if (p.extension(f['file'] as String).toLowerCase() == '.wav')
        p.basenameWithoutExtension(f['file'] as String).toLowerCase(),
  };
  for (final f in files) {
    final name = f['file'] as String;
    if ((p.extension(name).toLowerCase() == '.mp3' || p.extension(name).toLowerCase() == '.flac') &&
        wavNames.contains(p.basenameWithoutExtension(name).toLowerCase())) {
      problems.add('$name: a pasta já tem ${p.basenameWithoutExtension(name)}.wav com o mesmo nome; fica o WAV');
      continue;
    }
    if (f['ok'] == true) {
      good.add(f);
    } else if (f['convertible'] == true) {
      toConvert.add(f);
    } else {
      problems.add('${f['file']}: ${f['error']}');
    }
  }
  if (good.length + toConvert.length > kMaxStems) {
    return ImportResult(null, [
      'a pasta tem ${good.length + toConvert.length} arquivos de áudio; o motor toca até $kMaxStems por música',
    ]);
  }
  if (toConvert.isNotEmpty) {
    good.addAll(await _convert(engine, folder, toConvert, problems, onProgress));
    // Na ordem da pasta, como se nada tivesse sido convertido.
    int order(Map<String, dynamic> f) => files.indexWhere((x) => x['file'] == (f['origin'] ?? f['file']));
    good.sort((a, b) => order(a).compareTo(order(b)));
  }
  if (good.isEmpty) {
    return ImportResult(null, [...problems, if (files.isEmpty) 'nenhum WAV, MP3 ou FLAC na pasta $folder']);
  }
  final pocRoles = _rolesFromPocManifest(folder);
  final used = <String>{};
  final stems = <StemInfo>[];
  var frames = 0;
  for (final f in good) {
    final file = f['file'] as String;
    // O id vem do original (baixo.mp3 -> baixo), não do convertido (baixo.mp3.wav).
    final base = p.basenameWithoutExtension((f['origin'] ?? file) as String);
    var stemId = base;
    var k = 2;
    while (!used.add(stemId)) {
      stemId = '$base-${k++}';
    }
    final role = pocRoles[f['origin'] ?? file] ?? roleForFile((f['origin'] ?? file) as String);
    stems.add(
      StemInfo(id: stemId, file: file, role: role, bus: busForRole(role), channels: (f['channels'] as num).toInt()),
    );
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
  if (discardOriginals) {
    for (final f in good) {
      final origin = f['origin'];
      if (origin is! String) continue; // já estava no padrão: o próprio arquivo é o usado
      try {
        final o = File(p.join(folder, origin));
        if (o.existsSync()) o.deleteSync();
      } catch (e) {
        problems.add('$origin: não consegui apagar o original depois de converter: $e');
      }
    }
  }
  return ImportResult(song, problems);
}

/// Monta a música a partir do playvs-manifest.json que já está na pasta, ou null se não lê.
Future<Song?> _fromManifest(Engine engine, String folder, String? id) async {
  final manifest = p.join(folder, kManifestName);
  if (!File(manifest).existsSync()) return null;
  final info = await engine.songInfo(manifest);
  if (!info.ok) return null;
  final list = info.json['stems'];
  if (list is! List || list.isEmpty) return null;
  final stems = [
    for (final raw in list)
      StemInfo(
        id: (raw as Map<String, dynamic>)['id'] as String,
        file: raw['file'] as String,
        role: (raw['role'] ?? '') as String,
        bus: (raw['bus'] as num?)?.toInt() ?? 1,
        channels: (raw['channels'] as num?)?.toInt() ?? 1,
      ),
  ];
  final chart = File(p.join(folder, kChartName));
  final title = (info.json['title'] ?? '') as String;
  return Song(
    id: id ?? newId(),
    title: title.isEmpty ? p.basename(folder) : title,
    folder: folder,
    manifestPath: manifest,
    frames: (info.json['frames'] as num).toInt(),
    stems: stems,
    chartPath: chart.existsSync() ? chart.path : null,
  );
}

/// Marca ao lado do convertido: tamanho, data e formato do original de onde ele veio.
File _originFile(String folder, String name) =>
    File(p.join(folder, kConvertedDir, '${convertedName(name)}.origem.json'));

Map<String, Object> _originOf(File src, Map<String, dynamic> f) => {
  'size': src.lengthSync(),
  'modifiedUs': src.lastModifiedSync().microsecondsSinceEpoch,
  'sampleRate': (f['sampleRate'] as num).toInt(),
  'channels': (f['channels'] as num).toInt(),
  'frames': (f['frames'] as num).toInt(),
};

/// O convertido existe e veio deste mesmo original (data mais antiga não engana: confere tudo).
bool _isFresh(String folder, String name, Map<String, Object> origin) {
  try {
    if (!File(p.join(folder, kConvertedDir, convertedName(name))).existsSync()) return false;
    final saved = jsonDecode(_originFile(folder, name).readAsStringSync()) as Map<String, dynamic>;
    return origin.entries.every((e) => saved[e.key] == e.value);
  } catch (_) {
    return false;
  }
}

/// Converte para WAV a 48 kHz o que ainda não foi convertido (ou mudou desde a última vez) e devolve
/// as entradas como se fossem WAVs bons, com file = `playvs-48k/nome.wav` (ou `nome.mp3.wav`). Só entra o convertido que
/// tem a marca do original atual: uma reconversão que falha não deixa o áudio velho passar.
Future<List<Map<String, dynamic>>> _convert(
  Engine engine,
  String folder,
  List<Map<String, dynamic>> files,
  List<String> problems,
  ImportProgress? onProgress,
) async {
  final jobs = <(String, String)>[];
  final pending = <String, Map<String, Object>>{};
  for (final f in files) {
    final name = f['file'] as String;
    final src = File(p.join(folder, name));
    final dst = File(p.join(folder, kConvertedDir, convertedName(name)));
    if (src.path.contains(RegExp(r'[\t\n\r]'))) {
      problems.add('$name: caminho com tab ou quebra de linha, não dá para converter');
      continue;
    }
    final origin = _originOf(src, f);
    if (_isFresh(folder, name, origin)) continue;
    try {
      final mark = _originFile(folder, name);
      if (mark.existsSync()) mark.deleteSync();
    } catch (e) {
      problems.add('$name: não consegui apagar a marca antiga da conversão: $e');
      continue;
    }
    jobs.add((src.path, dst.path));
    pending[name] = origin;
  }
  if (jobs.isNotEmpty) {
    final before = {
      for (final name in pending.keys)
        name: File(p.join(folder, kConvertedDir, convertedName(name))).existsSync()
            ? File(p.join(folder, kConvertedDir, convertedName(name))).lastModifiedSync()
            : null,
    };
    onProgress?.call(0, jobs.length);
    final r = await engine.convertStart(jobs);
    if (!r.ok) {
      problems.add('conversão para 48 kHz: ${r.error}');
    } else {
      var st = engine.convertStatus();
      while (st.running) {
        onProgress?.call(st.finished, st.total);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        st = engine.convertStatus();
      }
      onProgress?.call(st.finished, st.total);
      problems.addAll(st.errors.map((e) => 'conversão para 48 kHz: $e'));
      // Convertido de agora: o arquivo existe e foi trocado (o rename muda a data).
      for (final e in pending.entries) {
        final dst = File(p.join(folder, kConvertedDir, convertedName(e.key)));
        if (!dst.existsSync() || dst.lastModifiedSync() == before[e.key]) continue;
        try {
          _originFile(folder, e.key).writeAsStringSync(jsonEncode(e.value), flush: true);
        } catch (err) {
          problems.add('${e.key}: não consegui gravar a marca da conversão: $err');
        }
      }
    }
  }
  final out = <Map<String, dynamic>>[];
  for (final f in files) {
    final name = f['file'] as String;
    if (!_isFresh(folder, name, _originOf(File(p.join(folder, name)), f))) continue;
    final rate = (f['sampleRate'] as num).toInt();
    final frames = ((f['frames'] as num).toInt() * 48000 / rate).round();
    out.add({
      ...f,
      'file': '$kConvertedDir/${convertedName(name)}',
      'ok': true,
      'sampleRate': 48000,
      'frames': frames,
      'origin': name,
    });
  }
  return out;
}
