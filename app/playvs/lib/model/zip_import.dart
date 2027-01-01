// Spec 0013: entrada de stems por .zip. Só .wav, .mp3 e .flac entram; o que é perigoso (caminho que sai da
// pasta) ou grande demais é recusado com mensagem antes de gravar qualquer coisa.
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../storage/site_session.dart' show CancelToken;

const int kMaxZipStems = 64;
const int kMaxZipBytes = 4 * 1024 * 1024 * 1024; // 4 GiB descompactados

class ZipImportError implements Exception {
  ZipImportError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Um stem achado no zip.
class ZipStem {
  ZipStem({required this.entry, required this.name, required this.size, required this.kind});
  final String entry; // caminho dentro do zip
  final String name; // nome gravado (só o último trecho, sem caracteres proibidos)
  final int size;
  String kind; // banda, click ou guia
}

class ZipScan {
  ZipScan(this.stems, this.ignored);
  final List<ZipStem> stems;
  final List<String> ignored;
}

bool isAudioName(String name) {
  final e = p.extension(name).toLowerCase();
  return e == '.wav' || e == '.mp3' || e == '.flac';
}

/// Tipo sugerido pelo nome do arquivo: click, guia ou banda.
String suggestKind(String name) {
  final n = p.basenameWithoutExtension(name).toLowerCase();
  if (RegExp(r'(^|[^a-z])(click|clique|metronomo|metr[oô]nomo|metronome)([^a-z]|$)').hasMatch(n)) return 'click';
  if (RegExp(r'(^|[^a-z])(guia|guide|cue|cues|voz guia)([^a-z]|$)').hasMatch(n)) return 'guia';
  return 'banda';
}

/// Nome seguro de arquivo no Windows: só o último trecho, sem caracteres proibidos.
String safeStemName(String entryName) {
  final last = entryName.replaceAll('\\', '/').split('/').last;
  final n = last.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_').trim();
  return n;
}

bool _unsafePath(String name) {
  final n = name.replaceAll('\\', '/');
  return n.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(n) || n.split('/').any((s) => s == '..');
}

/// Valida as entradas de um zip (já lidas) e devolve os stems. Lança [ZipImportError] se o zip é
/// inseguro (zip slip) ou passa dos limites (64 arquivos de áudio, 4 GiB descompactados).
ZipScan scanEntries(List<({String name, int size, bool isFile})> entries) {
  for (final e in entries) {
    if (_unsafePath(e.name)) throw ZipImportError('O zip tem um caminho inválido ("${e.name}") e foi recusado.');
  }
  final total = entries.where((e) => e.isFile).fold<int>(0, (s, e) => s + e.size);
  if (total > kMaxZipBytes) throw ZipImportError('O zip passa de 4 GB descompactado e foi recusado.');
  final stems = <ZipStem>[];
  final ignored = <String>[];
  final used = <String>{};
  for (final e in entries) {
    if (!e.isFile) continue;
    final parts = e.name.replaceAll('\\', '/').split('/');
    final base = parts.last;
    if (parts.contains('__MACOSX') || base.startsWith('.') || base.toLowerCase() == 'thumbs.db' || !isAudioName(base)) {
      ignored.add(e.name);
      continue;
    }
    var name = safeStemName(base);
    // Dois arquivos com o mesmo nome em pastas diferentes: o segundo ganha " (2)".
    var k = 2;
    final stem = p.basenameWithoutExtension(name), ext = p.extension(name);
    while (!used.add(name.toLowerCase())) {
      name = '$stem ($k)$ext';
      k++;
    }
    stems.add(ZipStem(entry: e.name, name: name, size: e.size, kind: suggestKind(name)));
  }
  if (stems.length > kMaxZipStems) throw ZipImportError('O zip tem ${stems.length} arquivos de áudio (o máximo é $kMaxZipStems) e foi recusado.');
  return ZipScan(stems, ignored);
}

/// Lê o índice do zip (sem descompactar nada) e valida.
ZipScan scanZip(String path) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBuffer(InputFileStream(path));
  } catch (_) {
    throw ZipImportError('Não consegui abrir "${p.basename(path)}" como .zip.');
  }
  return scanEntries([for (final f in archive.files) (name: f.name, size: f.size, isFile: f.isFile)]);
}

/// Extrai para [destDir] só os [chosen] (um arquivo por vez, direto no disco). O nome gravado é o
/// de [ZipStem.name]; nada sai de [destDir].
Future<void> extractZipStems(String zipPath, List<ZipStem> chosen, String destDir, {CancelToken? cancel, void Function(int done, int total)? onProgress}) async {
  final archive = ZipDecoder().decodeBuffer(InputFileStream(zipPath));
  final byName = {for (final f in archive.files) f.name: f};
  Directory(destDir).createSync(recursive: true);
  final total = chosen.fold<int>(0, (s, c) => s + c.size);
  var done = 0;
  for (final c in chosen) {
    cancel?.check();
    final f = byName[c.entry];
    if (f == null) throw ZipImportError('Falta "${c.entry}" no zip.');
    final out = p.join(destDir, c.name);
    if (!p.isWithin(destDir, out)) throw ZipImportError('Caminho inválido: ${c.name}');
    final sink = OutputFileStream(out);
    try {
      f.writeContent(sink);
    } finally {
      sink.closeSync();
    }
    done += c.size;
    onProgress?.call(done, total);
    await Future<void>.delayed(Duration.zero); // deixa a tela respirar entre um arquivo e outro
  }
}
