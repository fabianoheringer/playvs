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
  Future<void> exitApp() async {
    try {
      await onExit();
    } finally {
      exit(0);
    }
  }
}

int pidOfThisProcess() => pid;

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
