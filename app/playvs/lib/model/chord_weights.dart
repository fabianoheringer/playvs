// Pesos do BTC para os acordes pelo áudio (spec 0008, R13; ADR-008): baixados uma vez dos
// Releases do playvs-releases para %LOCALAPPDATA%\playvs\modelos, conferidos por SHA-256 fixo no
// download e a cada carga. Publicados pelo workflow `modelos.yml` a partir do checkpoint do BTC
// (tools/btc-convert/fetch_and_convert.sh confere o mesmo SHA-256).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../update/fetch.dart';
import '../update/manifest.dart';
import 'speech_model.dart' show speechModelsDir;

const String kChordWeightsFile = 'btc-large-v1.bin';
const String kChordWeightsSha256 = '92cc037e338bd77b32720768282f694882865f06b44c31cc9d1b047473fcb7d5';
const int kChordWeightsBytes = 11769566;
final Uri kChordWeightsUrl =
    Uri.parse('https://github.com/fabianoheringer/playvs-releases/releases/download/modelo-btc-v1/$kChordWeightsFile');

String chordWeightsPath([Map<String, String>? environment]) =>
    p.join(speechModelsDir(environment), kChordWeightsFile);

/// Os pesos estão no disco e conferem (tamanho e SHA-256). Um arquivo diferente é apagado.
bool chordWeightsReady(String path) {
  final f = File(path);
  final part = File('$path.parcial');
  // Sobra de um download que caiu (ex.: faltou energia): apaga na abertura seguinte.
  if (part.existsSync()) {
    try {
      part.deleteSync();
    } on FileSystemException {
      // em uso por um download agora; fica para a próxima
    }
  }
  if (!f.existsSync()) return false;
  if (f.lengthSync() != kChordWeightsBytes || sha256.convert(f.readAsBytesSync()).toString() != kChordWeightsSha256) {
    try {
      f.deleteSync();
    } on FileSystemException {
      // aberto por outro programa: o download seguinte troca pelo .parcial
    }
    return false;
  }
  return true;
}

/// Baixa os pesos para [dest] (via `.parcial`, SHA-256 conferido).
Future<void> downloadChordWeights(
  String dest, {
  void Function(int received, int total)? onProgress,
  UpdateHttp? http,
  Uri? url,
}) async {
  final file = UpdateFile(url: url ?? kChordWeightsUrl, sha256: kChordWeightsSha256, size: kChordWeightsBytes);
  final got = await (http ?? UpdateHttp()).download(file, Directory(p.dirname(dest)), onProgress: onProgress);
  if (got.path != dest) got.renameSync(dest);
}
