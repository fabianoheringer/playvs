// app.json gravado de forma atômica, com a versão anterior em app.json.bak (spec 0004).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_data.dart';

/// Pasta de dados do app: %APPDATA%\playvs no Windows, ~/.playvs nos outros.
String defaultDataDir() {
  final env = Platform.environment;
  if (Platform.isWindows && (env['APPDATA'] ?? '').isNotEmpty) return p.join(env['APPDATA']!, 'playvs');
  return p.join(env['HOME'] ?? Directory.systemTemp.path, '.playvs');
}

class AppStore {
  AppStore(this.dir);
  final String dir;

  String get file => p.join(dir, 'app.json');
  String get backup => '$file.bak';

  /// Aviso da última leitura (ex.: "app.json corrompido; usei o .bak"), ou nulo.
  String? warning;

  AppData load() {
    warning = null;
    final main = File(file);
    if (!main.existsSync()) return AppData();
    try {
      return _read(main);
    } catch (e) {
      final bad = '$file.corrompido';
      try {
        main.copySync(bad);
      } catch (_) {}
      final bak = File(backup);
      if (bak.existsSync()) {
        try {
          final d = _read(bak);
          warning = 'app.json corrompido ($e); usei a cópia de reserva';
          return d;
        } catch (_) {}
      }
      warning = 'app.json corrompido ($e); comecei vazio e guardei o arquivo em $bad';
      return AppData();
    }
  }

  AppData _read(File f) => AppData.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);

  void save(AppData data) {
    Directory(dir).createSync(recursive: true);
    final text = const JsonEncoder.withIndent('  ').convert(data.toJson());
    final tmp = File('$file.tmp');
    tmp.writeAsStringSync(text, flush: true);
    final main = File(file);
    if (main.existsSync()) main.copySync(backup);
    tmp.renameSync(file);
  }
}
