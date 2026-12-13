// Spec 0005: A2 (quando procura), A3 (tocar cancela), A6 (O que mudou), A7 (pasta sem escrita)
// e a instalação chamando o PowerShell com os caminhos certos (R8, R14).
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/update/fetch.dart';
import 'package:playvs/update/manifest.dart';
import 'package:playvs/update/platform_io.dart';
import 'package:playvs/update/release_notes.dart';
import 'package:playvs/update/semver.dart';
import 'package:playvs/update/update_controller.dart';

import 'helpers.dart';
import 'update_test_helpers.dart';

/// Rede falsa: conta as procuras e devolve o manifesto dado.
class FakeHttp extends UpdateHttp {
  FakeHttp(this.manifest) : super(policy: localOnly);
  UpdateManifest? manifest;
  UpdateError? fail;
  int checks = 0;
  Completer<void>? hold;
  List<int> zip = goodZip();

  @override
  Future<UpdateManifest> fetchManifest(Uri url, {CancelToken? token}) async {
    checks++;
    if (hold != null) await hold!.future;
    token?.throwIfCancelled();
    if (fail != null) throw fail!;
    return manifest!;
  }

  @override
  Future<File> download(UpdateManifest m, Directory dir,
      {CancelToken? token, void Function(int received, int total)? onProgress}) async {
    onProgress?.call(1, m.size);
    if (hold != null) await hold!.future;
    token?.throwIfCancelled();
    dir.createSync(recursive: true);
    return File(p.join(dir.path, 'z.zip'))..writeAsBytesSync(zip);
  }
}

final notes = parseReleaseNotes('''
## 0.2.0 – 20/12/2026
- Novidade da 0.2.0
## 0.1.1 – 15/12/2026
- Correção da 0.1.1
## 0.1.0 – 13/12/2026
- Primeira versão
''');

void main() {
  late Rig r;
  late FakePlatform plat;
  late FakeHttp http;

  UpdateController make({String current = '0.1.0'}) => UpdateController(
        show: r.c,
        platform: plat,
        bundledNotes: notes,
        http: http,
        manifestUrl: Uri.parse('http://127.0.0.1:1/m.json'),
        current: SemVer.parse(current),
      );

  setUp(() {
    r = makeRig();
    plat = FakePlatform(r.dir);
    http = FakeHttp(manifestFor(goodZip()));
  });
  tearDown(() => r.dispose());

  Future<void> startPlaying() async {
    await r.c.openDevice();
    await r.c.play();
    r.c.poll();
    expect(r.c.isPlaying, isTrue);
  }

  test('A2: procura 15 s depois de abrir e a cada 6 h; versão nova acende o aviso', () {
    fakeAsync((fa) {
      final u = make();
      u.start();
      fa.elapse(const Duration(seconds: 14));
      expect(http.checks, 0);
      fa.elapse(const Duration(seconds: 2));
      expect(http.checks, 1);
      expect(u.state, UpdateState.available);
      expect(u.hasUpdate, isTrue);
      expect(u.newNotes.map((n) => '${n.version}'), ['0.2.0', '0.1.1']);
      u.manifest = null;
      u.state = UpdateState.idle;
      fa.elapse(const Duration(hours: 6));
      expect(http.checks, 2);
      u.dispose();
    });
  });

  test('A2: versão igual ou menor não oferece nada', () async {
    http.manifest = manifestFor(goodZip(), version: '0.1.0');
    final u = make();
    await u.check();
    expect(u.state, UpdateState.upToDate);
    expect(u.hasUpdate, isFalse);
    u.dispose();
  });

  test('A2: com o ajuste desligado não procura sozinho', () {
    fakeAsync((fa) {
      r.c.data.checkForUpdates = false;
      final u = make()..start();
      fa.elapse(const Duration(hours: 13));
      expect(http.checks, 0);
      u.dispose();
    });
  });

  test('A2/R5: tocando não procura, nem sozinho nem à mão, e não baixa', () async {
    await startPlaying();
    final u = make();
    await u.check();
    expect(http.checks, 0);
    u.manifest = manifestFor(goodZip());
    u.state = UpdateState.available;
    await u.download();
    expect(u.state, UpdateState.available);
    u.dispose();
  });

  test('A3/R5: a música começar cancela o download, com aviso na faixa e sem nada pronto', () async {
    final u = make();
    await u.check();
    http.hold = Completer<void>();
    final fut = u.download();
    await Future<void>.delayed(Duration.zero);
    expect(u.state, UpdateState.downloading);
    await startPlaying();
    http.hold!.complete();
    await fut;
    expect(u.state, UpdateState.available);
    expect(r.c.alert!.text, contains('Atualização pausada'));
    u.dispose();
  });

  test('R11: sem internet o estado é erro só na janela, sem aviso vermelho na faixa', () async {
    http.fail = UpdateError('sem conexão (Network is unreachable)');
    final before = r.c.alert;
    final u = make();
    await u.check();
    expect(u.state, UpdateState.error);
    expect(u.message, contains('Não consegui procurar: sem conexão'));
    expect(r.c.alert, same(before));
    u.dispose();
  });

  test('A7/R12: pasta do app sem escrita não baixa e mostra o link', () async {
    plat.writable = false;
    final u = make();
    await u.check();
    await u.download();
    expect(u.state, UpdateState.error);
    expect(u.appDirReadOnly, isTrue);
    expect(u.message, contains('Mova a pasta do playvs para Documentos'));
    expect(Directory(plat.workDir).existsSync(), isFalse, reason: 'nada baixado');
    u.dispose();
  });

  test('R8/R14: baixar, extrair e instalar chama o PowerShell com as pastas certas e sai', () async {
    final u = make();
    await u.check();
    await u.download();
    expect(u.state, UpdateState.ready, reason: u.message);
    await u.install();
    expect(plat.launchedScript, p.join(plat.workDir, 'instalar.ps1'));
    final written = File(plat.launchedScript!).readAsBytesSync();
    expect(written.sublist(0, 3), [0xEF, 0xBB, 0xBF], reason: 'BOM para o PowerShell 5.1');
    expect(written.sublist(3, 6), isNot([0xEF, 0xBB, 0xBF]), reason: 'um BOM só');
    expect(File(plat.launchedScript!).readAsStringSync(), contains('BackupDir'));
    final a = plat.launchedArgs!;
    String arg(String k) => a[a.indexOf(k) + 1];
    expect(arg('-AppPid'), '4242');
    expect(arg('-AppDir'), plat.appDir);
    expect(arg('-NewDir'), p.join(plat.workDir, '0.2.0'));
    expect(File(p.join(arg('-NewDir'), 'playvs.exe')).existsSync(), isTrue);
    expect(arg('-BackupDir'), p.join(plat.workDir, 'anterior'));
    expect(a.join(' '), isNot(contains(r.c.store.dir)), reason: 'o instalador não recebe a pasta de dados');
    expect(plat.exited, isTrue);
    u.dispose();
  });

  test('falha ao abrir o PowerShell: o app não fecha e mostra o link', () async {
    plat.launchError = const OSError('bloqueado pela política');
    final u = make();
    await u.check();
    await u.download();
    await u.install();
    expect(plat.exited, isFalse);
    expect(u.state, UpdateState.error);
    expect(u.appDirReadOnly, isTrue);
    u.dispose();
  });

  test('A6/R10: depois de atualizar, "O que mudou" traz as notas novas e marca a versão', () {
    r.c.data.lastSeenVersion = '0.1.0';
    final u = make(current: '0.2.0');
    expect(u.takeWhatsNew().map((n) => '${n.version}'), ['0.2.0', '0.1.1']);
    expect(r.c.data.lastSeenVersion, '0.2.0');
    expect(u.takeWhatsNew(), isEmpty, reason: 'só uma vez');
    u.dispose();
  });

  test('A6/R10: na primeira abertura de todas não mostra nada, só marca', () {
    final u = make();
    expect(r.c.data.lastSeenVersion, isNull);
    expect(u.takeWhatsNew(), isEmpty);
    expect(r.c.data.lastSeenVersion, '0.1.0');
    u.dispose();
  });

  test('R16: aberto de dentro do .zip, avisa na faixa e não baixa', () async {
    plat.fromTemp = true;
    final u = make();
    u.start();
    expect(r.c.alert!.text, contains('de dentro do .zip'));
    await u.check();
    await u.download();
    expect(u.state, UpdateState.error);
    expect(u.message, contains('extraia o .zip'));
    expect(u.appDirReadOnly, isTrue, reason: 'mostra o link para baixar');
    expect(Directory(plat.workDir).existsSync(), isFalse);
    u.dispose();
  });

  test('R15: cada passo vai para o log, inclusive o motivo de não baixar', () async {
    final u = make();
    await u.check();
    await u.download();
    await u.install();
    final log = plat.logLines.join('\n');
    expect(log, contains('manifesto: versão 0.2.0'));
    expect(log, contains('download da 0.2.0 pedido'));
    expect(log, contains('pronto para instalar'));
    expect(log, contains('abrindo o instalador'));
    u.dispose();

    plat.logLines.clear();
    await startPlaying();
    final u2 = make();
    u2.manifest = manifestFor(goodZip());
    u2.state = UpdateState.available;
    await u2.download();
    expect(plat.logLines.single, contains('música tocando'));
    expect(u2.message, 'Pare a música para atualizar.', reason: 'o motivo aparece na janela');
    u2.dispose();
  });

  test('R16: pastas temporárias reconhecidas', () {
    const temp = r'C:\Users\Fabiano\AppData\Local\Temp';
    expect(isTempFolder(r'C:\Users\Fabiano\AppData\Local\Temp\Rar$DRa21348.17064.rartemp', temp: temp), isTrue);
    expect(isTempFolder(r'D:\x\Rar$EXa1.2\playvs', temp: temp), isTrue);
    expect(isTempFolder(r'C:\Users\Fabiano\AppData\Local\Temp\7zO1234\playvs', temp: temp), isTrue);
    expect(isTempFolder(r'c:\users\fabiano\appdata\local\temp\Temp1_playvs.zip\playvs', temp: temp), isTrue);
    expect(isTempFolder(r'C:\Users\Fabiano\Documents\playvs', temp: temp), isFalse);
    expect(isTempFolder(r'C:\Users\Fabiano\Desktop\playvs', temp: temp), isFalse);
    expect(isTempFolder(r'C:\Users\Fabiano\AppData\Local\Temporario\playvs', temp: temp), isFalse);
  });

  test('R15: log em arquivo com data e hora, girando acima de 1 MB', () {
    final f = File(p.join(r.dir.path, 'logs', 'atualizacao.log'));
    appendLogLine(f, 'primeira');
    appendLogLine(f, 'segunda');
    final lines = f.readAsLinesSync();
    expect(lines, hasLength(2));
    expect(lines[0], matches(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d primeira$')));
    f.writeAsStringSync('x' * ((1 << 20) + 1));
    appendLogLine(f, 'nova');
    expect(File('${f.path}.1').existsSync(), isTrue);
    expect(f.readAsLinesSync().single, endsWith('nova'));
  });
}
