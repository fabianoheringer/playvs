// Modelo do Whisper para as seções da guia (spec 0006, R7): baixado uma vez do repositório
// oficial do whisper.cpp e guardado em %LOCALAPPDATA%\playvs\modelos. Sem internet no show:
// a análise roda na preparação, e com o modelo baixado nada mais usa a rede.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Whisper "base" multilíngue, quantizado (q5_1): ~57 MB, entende português e inglês.
const String kSpeechModelFile = 'ggml-base-q5_1.bin';
const String kSpeechModelUrl = 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$kSpeechModelFile';

/// Faixa de tamanho aceita (o arquivo oficial tem uns 57 MB).
const int kSpeechModelMinBytes = 40 * 1024 * 1024;
const int kSpeechModelMaxBytes = 90 * 1024 * 1024;

String speechModelsDir([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  if (Platform.isWindows && (env['LOCALAPPDATA'] ?? '').isNotEmpty) {
    return p.join(env['LOCALAPPDATA']!, 'playvs', 'modelos');
  }
  return p.join(env['HOME'] ?? '.', '.playvs', 'modelos');
}

String speechModelPath([Map<String, String>? environment]) => p.join(speechModelsDir(environment), kSpeechModelFile);

/// O arquivo parece um modelo do whisper.cpp: tamanho na faixa e a marca "ggml" no começo.
bool looksLikeSpeechModel(String path) {
  final f = File(path);
  if (!f.existsSync()) return false;
  final n = f.lengthSync();
  if (n < kSpeechModelMinBytes || n > kSpeechModelMaxBytes) return false;
  final raf = f.openSync();
  try {
    final b = raf.readSync(4);
    // 0x67676d6c ("ggml") gravado em little-endian.
    return b.length == 4 && b[0] == 0x6c && b[1] == 0x6d && b[2] == 0x67 && b[3] == 0x67;
  } finally {
    raf.closeSync();
  }
}

/// Hosts aceitos no download e nos redirecionamentos (o Hugging Face manda para a CDN dele).
bool speechModelHostAllowed(Uri u) {
  if (u.scheme != 'https') return false;
  final h = u.host.toLowerCase();
  return h == 'huggingface.co' || h.endsWith('.huggingface.co') || h == 'hf.co' || h.endsWith('.hf.co');
}

/// Baixa o modelo para [dest] (via `.part` e troca no fim). [onProgress] recebe bytes e total
/// (0 se o servidor não disser).
Future<void> downloadSpeechModel(
  String dest, {
  void Function(int received, int total)? onProgress,
  Uri? url,
  Duration timeout = const Duration(seconds: 30),
}) async {
  Directory(p.dirname(dest)).createSync(recursive: true);
  final part = File('$dest.part');
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'playvs';
  try {
    var u = url ?? Uri.parse(kSpeechModelUrl);
    HttpClientResponse? res;
    for (var hop = 0; hop <= 5; hop++) {
      if (!speechModelHostAllowed(u)) throw HttpException('endereço recusado: $u');
      final req = await client.getUrl(u).timeout(timeout);
      req.followRedirects = false;
      final r = await req.close().timeout(timeout);
      if (r.statusCode >= 300 && r.statusCode < 400) {
        final loc = r.headers.value(HttpHeaders.locationHeader);
        await r.drain<void>().catchError((_) {});
        if (loc == null) throw const HttpException('redirecionamento sem destino');
        u = u.resolve(loc);
        continue;
      }
      if (r.statusCode != 200) {
        await r.drain<void>().catchError((_) {});
        throw HttpException('o servidor respondeu ${r.statusCode}');
      }
      res = r;
      break;
    }
    if (res == null) throw const HttpException('redirecionamentos demais');
    final total = res.contentLength > 0 ? res.contentLength : 0;
    if (total > kSpeechModelMaxBytes) throw HttpException('arquivo grande demais ($total bytes)');
    final sink = part.openWrite();
    var got = 0;
    try {
      await for (final chunk in res.timeout(timeout)) {
        got += chunk.length;
        if (got > kSpeechModelMaxBytes) throw const HttpException('arquivo grande demais');
        sink.add(chunk);
        onProgress?.call(got, total);
      }
    } finally {
      await sink.close();
    }
    if (total > 0 && got != total) throw HttpException('download incompleto ($got de $total bytes)');
    if (!looksLikeSpeechModel(part.path)) throw const HttpException('o arquivo baixado não é um modelo do Whisper');
    part.renameSync(dest);
  } catch (_) {
    if (part.existsSync()) part.deleteSync();
    rethrow;
  } finally {
    client.close(force: true);
  }
}
