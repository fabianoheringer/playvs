// Ajudantes dos testes da atualização (spec 0005): plataforma falsa, pacote .zip e servidor local.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/update/manifest.dart';
import 'package:playvs/update/update_controller.dart';

bool localOnly(Uri u) => u.scheme == 'http' && u.host == '127.0.0.1';

class FakePlatform implements UpdatePlatform {
  FakePlatform(Directory root, {this.supported = true, this.writable = true})
      : appDir = p.join(root.path, 'app'),
        workDir = p.join(root.path, 'atualizacoes') {
    Directory(appDir).createSync(recursive: true);
  }
  @override
  final bool supported;
  bool writable;
  @override
  final String appDir;
  @override
  final String workDir;
  @override
  int get pid => 4242;
  String? launchedScript;
  List<String>? launchedArgs;
  bool exited = false;
  Object? launchError;
  bool fromTemp = false;
  final List<String> logLines = [];

  @override
  bool get runningFromTemp => fromTemp;
  @override
  void log(String line) => logLines.add(line);

  @override
  bool canWriteAppDir() => writable;
  @override
  Future<String> installerScript() async => File('assets/instalar.ps1').readAsStringSync();
  @override
  Future<void> launchInstaller(String scriptPath, List<String> args) async {
    if (launchError != null) throw launchError!;
    launchedScript = scriptPath;
    launchedArgs = args;
  }

  @override
  Future<void> exitApp() async => exited = true;
}

/// .zip com os arquivos dados (nome → conteúdo).
List<int> makeZip(Map<String, String> files) {
  final a = Archive();
  for (final e in files.entries) {
    final bytes = utf8.encode(e.value);
    a.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(a);
}

List<int> goodZip() => makeZip({
      'playvs.exe': 'exe nova',
      'playvs_bridge.dll': 'dll nova',
      'data/flutter_assets/NOTAS-DE-VERSAO.md': '## 0.2.0',
    });

Map<String, dynamic> manifestJson({
  String version = '0.2.0',
  required String url,
  required List<int> zip,
  String? sha,
  int? size,
}) =>
    {
      'format': 1,
      'version': version,
      'date': '2026-12-20',
      'commit': 'abc1234',
      'windows': {'url': url, 'sha256': sha ?? sha256.convert(zip).toString(), 'size': size ?? zip.length},
      'notes': [
        {'version': '0.2.0', 'date': '20/12/2026', 'items': ['Novidade da 0.2.0']},
        {'version': '0.1.1', 'date': '15/12/2026', 'items': ['Correção da 0.1.1']},
        {'version': '0.1.0', 'date': '13/12/2026', 'items': ['Primeira versão']},
      ],
    };

UpdateManifest manifestFor(List<int> zip, {String version = '0.2.0'}) => UpdateManifest.fromJson(
      manifestJson(version: version, url: 'http://127.0.0.1:1/z.zip', zip: zip),
      policy: localOnly,
    );

/// Servidor HTTP local com rotas fixas; [slow] manda o corpo em pedaços com pausa.
class TestServer {
  TestServer._(this.server);
  final HttpServer server;
  final Map<String, Future<void> Function(HttpResponse)> routes = {};
  int hits = 0;

  static Future<TestServer> start() async {
    final s = TestServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s.server.listen((req) async {
      s.hits++;
      final h = s.routes[req.uri.path];
      if (h == null) {
        req.response.statusCode = 404;
      } else {
        try {
          await h(req.response);
        } catch (_) {}
      }
      try {
        await req.response.close();
      } catch (_) {}
    });
    return s;
  }

  String url(String path) => 'http://127.0.0.1:${server.port}$path';

  void bytes(String path, List<int> body, {bool slow = false}) => routes[path] = (r) async {
        if (!slow) {
          r.add(body);
          return;
        }
        r.contentLength = body.length;
        for (var i = 0; i < body.length; i += 64) {
          r.add(body.sublist(i, i + 64 > body.length ? body.length : i + 64));
          await r.flush();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      };

  void json(String path, Object body) => bytes(path, utf8.encode(jsonEncode(body)));

  void redirect(String path, String to) => routes[path] = (r) async {
        r.statusCode = 302;
        r.headers.set(HttpHeaders.locationHeader, to);
      };

  Future<void> close() => server.close(force: true);
}
