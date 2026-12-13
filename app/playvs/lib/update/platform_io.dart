// Ligação da atualização com o sistema (spec 0005): pastas, permissão, PowerShell e saída.
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'release_notes.dart';
import 'update_controller.dart';

/// Notas embutidas no app (NOTAS-DE-VERSAO.md como asset).
Future<List<ReleaseNote>> loadBundledNotes() async {
  try {
    return parseReleaseNotes(await rootBundle.loadString('NOTAS-DE-VERSAO.md'));
  } catch (_) {
    return const [];
  }
}

class IoUpdatePlatform implements UpdatePlatform {
  IoUpdatePlatform({required this.onExit});

  /// Fecha a interface de áudio e a ponte antes de sair.
  final Future<void> Function() onExit;

  @override
  bool get supported => Platform.isWindows;

  @override
  String get appDir => p.dirname(Platform.resolvedExecutable);

  @override
  String get workDir {
    final env = Platform.environment;
    if (Platform.isWindows && (env['LOCALAPPDATA'] ?? '').isNotEmpty) {
      return p.join(env['LOCALAPPDATA']!, 'playvs', 'atualizacoes');
    }
    return p.join(env['HOME'] ?? Directory.systemTemp.path, '.playvs', 'atualizacoes');
  }

  @override
  int get pid => pidOfThisProcess();

  @override
  bool canWriteAppDir() => canWriteDir(appDir);

  @override
  Future<String> installerScript() => rootBundle.loadString('assets/instalar.ps1');

  @override
  Future<void> launchInstaller(String scriptPath, List<String> args) async {
    await Process.start(
      'powershell.exe',
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', scriptPath, ...args],
      mode: ProcessStartMode.detached,
      workingDirectory: p.dirname(scriptPath),
    );
  }

  @override
  bool get runningFromTemp => isTempFolder(appDir);

  @override
  void log(String line) => appendLogLine(File(p.join(workDir, 'atualizacao.log')), line);

  @override
  Future<void> exitApp() async {
    try {
      await onExit();
    } finally {
      exit(0);
    }
  }
}

int pidOfThisProcess() => pid;

/// Pasta temporária? (aberto de dentro do .zip: WinRAR usa %TEMP%\Rar$..., o Explorer e o 7-Zip
/// também extraem no %TEMP%.)
bool isTempFolder(String dir, {String? temp}) {
  String norm(String s) => p.windows.normalize(s).toLowerCase().replaceAll('/', '\\');
  final d = norm(dir);
  if (RegExp(r'\\rar\$[^\\]*').hasMatch(d) || RegExp(r'\\7zo[^\\]*').hasMatch(d)) return true;
  final t = temp ?? Platform.environment['TEMP'] ?? Platform.environment['TMP'];
  if (t == null || t.isEmpty) return false;
  final tn = norm(t);
  return d == tn || d.startsWith('$tn\\');
}

/// Uma linha com data e hora no fim de [file]; acima de 1 MB, o arquivo vira `.1` e começa de novo.
void appendLogLine(File file, String line) {
  try {
    file.parent.createSync(recursive: true);
    if (file.existsSync() && file.lengthSync() > 1 << 20) {
      final old = File('${file.path}.1');
      if (old.existsSync()) old.deleteSync();
      file.renameSync(old.path);
    }
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp = '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    file.writeAsStringSync('$stamp $line\n', mode: FileMode.append, flush: true);
  } catch (_) {}
}

/// Tenta criar e apagar um arquivo na pasta (R12).
bool canWriteDir(String dir) {
  final probe = File(p.join(dir, '.playvs-teste-de-escrita-${DateTime.now().microsecondsSinceEpoch}'));
  try {
    probe.writeAsStringSync('ok', flush: true);
    probe.deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}
