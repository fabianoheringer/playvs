// Procura e download da atualização (spec 0005, R6, R7 e R11). Só o HttpClient do dart:io,
// sem pacote de rede. Redirecionamentos seguidos à mão para conferir o host de cada um.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'manifest.dart';

/// Erro de atualização com a mensagem que a janela mostra.
class UpdateError implements Exception {
  UpdateError(this.message);
  final String message;
  @override
  String toString() => message;
}

class UpdateCancelled implements Exception {
  @override
  String toString() => 'cancelado';
}

/// Cancela uma procura ou download em andamento (ex.: a música começou, R5).
class CancelToken {
  bool _cancelled = false;
  final List<void Function()> _hooks = [];
  bool get isCancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final h in List.of(_hooks)) {
      h();
    }
  }

  void _onCancel(void Function() f) => _hooks.add(f);
  void _off(void Function() f) => _hooks.remove(f);
  void throwIfCancelled() {
    if (_cancelled) throw UpdateCancelled();
  }
}

/// Arquivos que o pacote do Windows precisa ter (spec 0005, Design).
const List<String> kRequiredFiles = ['playvs.exe', 'playvs_bridge.dll'];

class UpdateHttp {
  UpdateHttp({this.policy = githubOnly, this.timeout = const Duration(seconds: 20)});

  final UrlPolicy policy;
  final Duration timeout;

  static const int _maxManifestBytes = 1 << 20;

  /// Abre um GET seguindo até 5 redirecionamentos, todos conferidos pela [policy].
  Future<(HttpClient, HttpClientResponse)> _open(Uri url, CancelToken? token) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = 'playvs-updater';
    void kill() => client.close(force: true);
    token?._onCancel(kill);
    try {
      var u = url;
      for (var hop = 0; hop <= 5; hop++) {
        if (!policy(u)) throw UpdateError('endereço recusado: $u');
        token?.throwIfCancelled();
        final req = await client.getUrl(u).timeout(timeout);
        req.followRedirects = false;
        final res = await req.close().timeout(timeout);
        if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
          final loc = res.headers.value(HttpHeaders.locationHeader);
          await res.drain<void>().catchError((_) {});
          if (loc == null) throw UpdateError('redirecionamento sem destino');
          u = u.resolve(loc);
          continue;
        }
        if (res.statusCode == 404) {
          await res.drain<void>().catchError((_) {});
          throw UpdateError('nenhuma versão publicada ainda (404)');
        }
        if (res.statusCode != 200) {
          await res.drain<void>().catchError((_) {});
          throw UpdateError('o servidor respondeu ${res.statusCode}');
        }
        return (client, res);
      }
      throw UpdateError('redirecionamentos demais');
    } catch (e) {
      token?._off(kill);
      client.close(force: true);
      if (token?.isCancelled ?? false) throw UpdateCancelled();
      rethrow;
    }
  }

  /// Baixa e confere o manifesto.
  Future<UpdateManifest> fetchManifest(Uri url, {CancelToken? token}) async {
    try {
      final (client, res) = await _open(url, token);
      try {
        final bytes = <int>[];
        await for (final chunk in res.timeout(timeout)) {
          bytes.addAll(chunk);
          if (bytes.length > _maxManifestBytes) throw UpdateError('manifesto grande demais');
        }
        final Object? json;
        try {
          json = jsonDecode(utf8.decode(bytes));
        } on FormatException {
          throw UpdateError('manifesto não é JSON válido');
        }
        try {
          return UpdateManifest.fromJson(json, policy: policy);
        } on FormatException catch (e) {
          throw UpdateError(e.message);
        }
      } finally {
        client.close(force: true);
      }
    } on UpdateError {
      rethrow;
    } on UpdateCancelled {
      rethrow;
    } catch (e) {
      if (token?.isCancelled ?? false) throw UpdateCancelled();
      throw UpdateError(_netMessage(e));
    }
  }

  /// Baixa o .zip para [dir], confere tamanho e SHA-256 e devolve o arquivo pronto (R6).
  /// Um arquivo já baixado e conferido é reaproveitado.
  Future<File> download(
    UpdateManifest m,
    Directory dir, {
    CancelToken? token,
    void Function(int received, int total)? onProgress,
  }) async {
    dir.createSync(recursive: true);
    final done = File(p.join(dir.path, 'playvs-windows-${m.version}.zip'));
    if (done.existsSync() && done.lengthSync() == m.size && await _sha256Of(done) == m.sha256) {
      onProgress?.call(m.size, m.size);
      return done;
    }
    final part = File('${done.path}.parcial');
    IOSink? sink;
    try {
      final (client, res) = await _open(m.url, token);
      try {
        sink = part.openWrite();
        final digest = _DigestSink();
        final hasher = sha256.startChunkedConversion(digest);
        var received = 0;
        await for (final chunk in res.timeout(timeout)) {
          token?.throwIfCancelled();
          received += chunk.length;
          if (received > m.size) throw UpdateError('Download corrompido: maior que o esperado');
          hasher.add(chunk);
          sink.add(chunk);
          onProgress?.call(received, m.size);
        }
        hasher.close();
        await sink.flush();
        await sink.close();
        sink = null;
        if (received != m.size) {
          throw UpdateError('Download corrompido: ${_mb(received)} de ${_mb(m.size)}');
        }
        if (digest.value.toString() != m.sha256) throw UpdateError('Download corrompido: SHA-256 diferente');
        if (done.existsSync()) done.deleteSync();
        part.renameSync(done.path);
        return done;
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      if (e is UpdateError && e.message.startsWith('Download corrompido')) {
        try {
          part.deleteSync();
        } catch (_) {}
      }
      if (token?.isCancelled ?? false) throw UpdateCancelled();
      if (e is UpdateError || e is UpdateCancelled) rethrow;
      throw UpdateError(_netMessage(e));
    }
  }

  static String _netMessage(Object e) => switch (e) {
        SocketException() => 'sem conexão (${e.osError?.message ?? e.message})',
        TimeoutException() => 'o servidor não respondeu a tempo',
        HandshakeException() => 'falha no HTTPS',
        HttpException() => 'erro de rede (${e.message})',
        _ => '$e',
      };
}

String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

Future<String> _sha256Of(File f) async => (await sha256.bind(f.openRead()).first).toString();

/// Extrai o .zip conferido em [outDir] (apagando o que houver) num isolate de trabalho e confere
/// que o pacote tem os arquivos obrigatórios. Devolve a pasta com o `playvs.exe`.
Future<Directory> extractPackage(File zip, Directory outDir) async {
  final zipPath = zip.path;
  final outPath = outDir.path;
  final String? error = await Isolate.run(() {
    try {
      final d = Directory(outPath);
      if (d.existsSync()) d.deleteSync(recursive: true);
      d.createSync(recursive: true);
      final input = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(input);
        for (final f in archive) {
          final n = p.normalize(f.name);
          if (p.isAbsolute(n) || n.split(RegExp(r'[\\/]')).contains('..')) {
            return 'Pacote inválido: caminho "${f.name}"';
          }
        }
        extractArchiveToDiskSync(archive, outPath, throwOnError: true);
      } finally {
        input.closeSync();
      }
      return null;
    } catch (e) {
      return 'Não consegui abrir o pacote: $e';
    }
  });
  if (error != null) throw UpdateError(error);
  // O .zip do CI tem os arquivos na raiz; aceita também uma pasta única por cima.
  var root = outDir;
  if (!File(p.join(root.path, 'playvs.exe')).existsSync()) {
    final subs = outDir.listSync().whereType<Directory>().toList();
    if (subs.length == 1) root = subs.single;
  }
  final missing = [for (final f in kRequiredFiles) if (!File(p.join(root.path, f)).existsSync()) f];
  if (missing.isNotEmpty) throw UpdateError('Pacote incompleto: falta ${missing.join(', ')}');
  return root;
}
