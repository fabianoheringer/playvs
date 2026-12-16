// app.json gravado de forma atômica, com a versão anterior em app.json.bak (spec 0004).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_data.dart';

/// Pasta de dados do app: %APPDATA%\playvs no Windows, ~/.playvs nos outros.
String defaultDataDir() {
  final env = Platform.environment;
  if (Platform.isWindows && (env['APPDATA'] ?? '').isNotEmpty) return p.join(env['APPDATA']!, 'playvs');
  final home = env['HOME'] ?? Directory.systemTemp.path;
  if (Platform.isIOS && p.basename(home) == 'tmp') {
    // No iPad o HOME do app é a pasta tmp do contêiner, que o iOS esvazia sozinho. Os dados ficam
    // em Library/Application Support (sem apagar sozinho); o que já estava em tmp/.playvs vai junto.
    final safe = p.join(p.dirname(home), 'Library', 'Application Support', 'playvs');
    final old = Directory(p.join(home, '.playvs'));
    try {
      if (!Directory(safe).existsSync() && old.existsSync()) {
        Directory(p.dirname(safe)).createSync(recursive: true);
        old.renameSync(safe);
      }
    } catch (_) {
      // sem mover: o app abre vazio em vez de cair
    }
    return safe;
  }
  return p.join(home, '.playvs');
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
