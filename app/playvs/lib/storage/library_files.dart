// O que faz parte da música publicada na biblioteca (spec 0010, pedido do Fabiano em 15/12/2026):
// só os arquivos que o app usa para tocar. Os originais que foram convertidos (MP3 e WAV de
// outra taxa, que viram playvs-48k/...) ficam de fora: seriam cópias redundantes. WAV já em 48 kHz
// não é convertido, então o próprio original é o arquivo usado e entra.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../model/importer.dart' show kChartName, kManifestName;
import '../model/song_info.dart';
import '../model/waveform.dart' show kWaveformName;

/// Arquivos fixos da música, além dos stems do manifesto.
const List<String> kLibraryFixedFiles = [kManifestName, kSongInfoName, kChartName, kWaveformName];

/// Caminhos (com `/`) dos stems que o manifesto usa; nulo se o manifesto não é legível.
List<String>? manifestStemFiles(String manifestText) {
  try {
    final j = jsonDecode(manifestText);
    if (j is! Map<String, dynamic>) return null;
    return [for (final s in (j['stems'] as List? ?? const [])) ((s as Map<String, dynamic>)['file'] as String).replaceAll('\\', '/')];
  } catch (_) {
    return null;
  }
}

/// Caminhos relativos (com `/`) que a música publica, a partir do manifesto em texto.
Set<String>? publishedPaths(String manifestText) {
  final stems = manifestStemFiles(manifestText);
  return stems == null ? null : {...kLibraryFixedFiles, ...stems};
}

/// Arquivos da pasta [folder] que entram na biblioteca (só os que existem). Nulo se a pasta não
/// tem manifesto legível (música ainda não montada no app).
List<File>? localPublishedFiles(String folder) {
  final m = File(p.join(folder, kManifestName));
  if (!m.existsSync()) return null;
  final paths = publishedPaths(m.readAsStringSync());
  if (paths == null) return null;
  final files = <File>[];
  for (final rel in paths) {
    final f = File(p.join(folder, p.joinAll(rel.split('/'))));
    if (f.existsSync()) files.add(f);
  }
  return files;
}

const int _kHashBlock = 4 * 1024 * 1024;

/// `content_hash` do Dropbox (o armazenamento do site usa o mesmo): SHA-256 da junção dos SHA-256
/// de cada bloco de 4 MB.
Future<String> dropboxContentHash(File f) async {
  final parts = <int>[];
  var block = BytesBuilder(copy: false);
  var have = 0;
  Future<void> flush() async {
    parts.addAll(sha256.convert(block.takeBytes()).bytes);
    have = 0;
  }

  await for (final chunk in f.openRead()) {
    var off = 0;
    while (off < chunk.length) {
      final take = (_kHashBlock - have) < (chunk.length - off) ? _kHashBlock - have : chunk.length - off;
      block.add(chunk.sublist(off, off + take));
      have += take;
      off += take;
      if (have == _kHashBlock) await flush();
    }
  }
  if (have > 0) await flush();
  return sha256.convert(parts).toString();
}
