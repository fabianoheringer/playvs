// Estado da atualização (spec 0005, Design): procura, download, instalação e "O que mudou".
// Nada aqui roda com a música tocando (R5): cada passo confere o transporte, e tocar cancela a
// procura ou o download em andamento.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../version.dart';
import 'fetch.dart';
import 'manifest.dart';
import 'release_notes.dart';
import 'semver.dart';

const String kTempFolderMessage = 'O playvs está aberto de dentro do .zip (pasta temporária). '
    'Feche, extraia o .zip numa pasta (ex.: Documentos\\playvs) e abra o playvs.exe de lá.';

enum UpdateState { idle, checking, upToDate, available, downloading, ready, installing, error }

/// O que depende do sistema: pastas, permissão de escrita, abrir o instalador e sair.
abstract class UpdatePlatform {
  /// A troca automática de arquivos só existe no Windows.
  bool get supported;

  /// Pasta do `playvs.exe` em execução.
  String get appDir;

  /// Pasta de trabalho: %LOCALAPPDATA%\playvs\atualizacoes.
  String get workDir;

  int get pid;

  /// A pasta do app aceita escrita? (R12)
  bool canWriteAppDir();

  /// Texto do `instalar.ps1` embutido no app.
  Future<String> installerScript();

  /// Abre o instalador desligado do app; erro se não conseguir.
  Future<void> launchInstaller(String scriptPath, List<String> args);

  /// Fecha a interface de áudio e sai do app.
  Future<void> exitApp();

  /// O app está rodando de uma pasta temporária (aberto de dentro do .zip pelo WinRAR, 7-Zip ou
  /// Explorer): atualizar ali não adianta, a pasta some (spec 0005, R16).
  bool get runningFromTemp;

  /// Uma linha no `atualizacao.log` da pasta de trabalho (spec 0005, R15). Nunca falha.
  void log(String line);
}

class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.show,
    required this.platform,
    required this.bundledNotes,
    UpdateHttp? http,
    Uri? manifestUrl,
    SemVer? current,
    this.firstDelay = const Duration(seconds: 15),
    this.period = const Duration(hours: 6),
  })  : http = http ?? UpdateHttp(),
        manifestUrl = manifestUrl ?? Uri.parse(updateManifestUrl),
        current = current ?? SemVer.parse(appVersion) {
    _wasPlaying = show.isPlaying;
    show.addListener(_onShow);
  }

  final ShowController show;
  final UpdatePlatform platform;
  final UpdateHttp http;
  final Uri manifestUrl;
  final SemVer current;
  final List<ReleaseNote> bundledNotes;
  final Duration firstDelay;
  final Duration period;

  UpdateState state = UpdateState.idle;
  UpdateManifest? manifest;

  /// Mensagem do último erro ou aviso, para a janela.
  String? message;

  /// A pasta do app não aceita escrita (R12): a janela mostra o link para baixar à mão.
  bool appDirReadOnly = false;

  DateTime? lastChecked;
  int received = 0;
  int total = 0;
  Directory? _prepared;

  Timer? _first;
  Timer? _periodic;
  CancelToken? _token;
  bool _wasPlaying = false;
  bool _disposed = false;

  bool get enabled => show.data.checkForUpdates;
  bool get hasUpdate => manifest != null && manifest!.version > current;
  bool get busy => state == UpdateState.checking || state == UpdateState.downloading || state == UpdateState.installing;

  /// Notas das versões novas do manifesto (mais novas que a instalada).
  List<ReleaseNote> get newNotes => manifest == null ? const [] : notesBetween(manifest!.notes, after: current);

  /// Notas da versão instalada, embutidas no app.
  ReleaseNote? get currentNote {
    for (final n in bundledNotes) {
      if (n.version == current) return n;
    }
    return null;
  }

  /// Liga a procura automática: [firstDelay] depois de abrir e a cada [period] (R3).
  void start() {
    _log('app $current aberto em ${platform.appDir}; procura automática ${enabled ? 'ligada' : 'desligada'}');
    if (platform.runningFromTemp) {
      _log('rodando de pasta temporária: atualização desligada');
      show.showAlert(StatusAlert(AlertLevel.warning, kTempFolderMessage));
    }
    _first?.cancel();
    _periodic?.cancel();
    _first = Timer(firstDelay, _auto);
    _periodic = Timer.periodic(period, (_) => _auto());
  }

  void _auto() {
    if (!enabled || show.isPlaying || busy || state == UpdateState.ready) return;
    check();
  }

  void setEnabled(bool on) {
    show.data.checkForUpdates = on;
    show.save();
    _notify();
  }

  void _log(String line) {
    try {
      platform.log(line);
    } catch (_) {}
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onShow() {
    final playing = show.isPlaying;
    final started = playing && !_wasPlaying;
    _wasPlaying = playing; // antes do aviso: showAlert avisa os ouvintes de novo
    if (started && (state == UpdateState.checking || state == UpdateState.downloading)) {
      final wasDownload = state == UpdateState.downloading;
      _token?.cancel();
      show.showAlert(StatusAlert(
        AlertLevel.info,
        wasDownload ? 'Atualização pausada: a música começou' : 'Procura de atualização cancelada: a música começou',
      ));
    }
  }

  /// Procura a versão nova. Tocando, não faz nada (R5).
  Future<void> check() async {
    if (show.isPlaying || busy) {
      _log('procura ignorada: ${show.isPlaying ? 'música tocando' : 'ocupado (${state.name})'}');
      return;
    }
    _log('procurando em $manifestUrl');
    final token = _token = CancelToken();
    state = UpdateState.checking;
    message = null;
    _notify();
    try {
      final m = await http.fetchManifest(manifestUrl, token: token);
      manifest = m;
      lastChecked = DateTime.now();
      state = m.version > current ? UpdateState.available : UpdateState.upToDate;
      _log('manifesto: versão ${m.version}, ${m.size} bytes, ${m.url}');
    } on UpdateCancelled {
      _log('procura cancelada');
      state = hasUpdate ? UpdateState.available : UpdateState.idle;
    } on UpdateError catch (e) {
      _log('erro na procura: ${e.message}');
      lastChecked = DateTime.now();
      state = hasUpdate ? UpdateState.available : UpdateState.error;
      message = 'Não consegui procurar: ${e.message}';
    } catch (e, st) {
      _log('erro inesperado na procura: $e\n$st');
      state = hasUpdate ? UpdateState.available : UpdateState.error;
      message = 'Não consegui procurar: $e';
    } finally {
      if (identical(_token, token)) _token = null;
      _notify();
    }
  }

  /// Baixa, confere e extrai a versão nova; no fim fica pronta para instalar.
  Future<void> download() async {
    final m = manifest;
    if (m == null || !hasUpdate || busy) {
      _log('download ignorado: ${m == null ? 'sem manifesto' : !hasUpdate ? 'sem versão nova' : 'ocupado (${state.name})'}');
      return;
    }
    if (show.isPlaying) {
      _log('download recusado: música tocando');
      message = 'Pare a música para atualizar.';
      _notify();
      return;
    }
    message = null;
    appDirReadOnly = false;
    _log('download da ${m.version} pedido; pasta do app ${platform.appDir}');
    final String? refusal;
    try {
      refusal = !platform.supported
          ? 'A atualização automática só funciona no Windows: baixe o .zip na página das versões'
          : platform.runningFromTemp
              ? kTempFolderMessage
              : !platform.canWriteAppDir()
                  ? 'A pasta do playvs não aceita escrita (${platform.appDir}). '
                      'Mova a pasta do playvs para Documentos ou baixe o .zip'
                  : null;
    } catch (e) {
      _fail('Não consegui conferir a pasta do app: $e', link: true);
      return;
    }
    if (refusal != null) {
      _fail(refusal, link: true);
      return;
    }
    final token = _token = CancelToken();
    state = UpdateState.downloading;
    received = 0;
    total = m.size;
    _notify();
    try {
      final work = Directory(platform.workDir);
      _log('baixando ${m.url} para ${work.path}');
      final zip = await http.download(m, work, token: token, onProgress: (r, t) {
        received = r;
        total = t;
        _notify();
      });
      token.throwIfCancelled();
      _log('baixado e conferido: ${zip.path}; extraindo');
      _prepared = await extractPackage(zip, Directory(p.join(work.path, '${m.version}')));
      token.throwIfCancelled();
      _log('pronto para instalar: ${_prepared!.path}');
      state = UpdateState.ready;
    } on UpdateCancelled {
      _log('download cancelado: a música começou');
      state = UpdateState.available;
      message = 'Download pausado porque a música começou. Clique em Atualizar para continuar.';
    } on UpdateError catch (e) {
      _log('erro no download: ${e.message}');
      state = UpdateState.error;
      message = e.message;
    } catch (e, st) {
      _log('erro inesperado no download: $e\n$st');
      state = UpdateState.error;
      message = 'Erro inesperado: $e';
    } finally {
      if (identical(_token, token)) _token = null;
      _notify();
    }
  }

  void _fail(String text, {bool link = false}) {
    _log('recusado: $text');
    state = UpdateState.error;
    message = text;
    appDirReadOnly = link;
    _notify();
  }

  /// Abre o instalador e fecha o app (R8). Tocando, não faz nada.
  Future<void> install() async {
    final dir = _prepared;
    if (state != UpdateState.ready || dir == null) {
      _log('instalação ignorada: ${state.name}');
      return;
    }
    if (show.isPlaying) {
      _log('instalação recusada: música tocando');
      message = 'Pare a música para instalar.';
      _notify();
      return;
    }
    state = UpdateState.installing;
    message = null;
    _notify();
    try {
      final work = platform.workDir;
      final script = File(p.join(work, 'instalar.ps1'));
      // Com BOM: o Windows PowerShell 5.1 lê script sem BOM como ANSI e estraga os acentos.
      var text = await platform.installerScript();
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      script.writeAsStringSync('\uFEFF$text', flush: true);
      final args = [
        '-AppPid', '${platform.pid}',
        '-NewDir', dir.path,
        '-AppDir', platform.appDir,
        '-BackupDir', p.join(work, 'anterior'),
        '-LogFile', p.join(work, 'instalar.log'),
      ];
      _log('abrindo o instalador ${script.path} ${args.join(' ')}');
      await platform.launchInstaller(script.path, args);
      _log('instalador aberto; fechando o app');
    } catch (e) {
      _log('não consegui abrir o instalador: $e');
      state = UpdateState.error;
      message = 'Não consegui iniciar a instalação ($e). Baixe o .zip na página das versões';
      appDirReadOnly = true;
      _notify();
      return;
    }
    await platform.exitApp();
  }

  /// Notas para a janela "O que mudou" (R10): as embutidas mais novas que a última versão aberta.
  /// Marca a versão atual como vista. Na primeira abertura de todas, não mostra nada.
  List<ReleaseNote> takeWhatsNew() {
    final seen = SemVer.tryParse(show.data.lastSeenVersion);
    if (seen == current) return const [];
    show.data.lastSeenVersion = '$current';
    show.save();
    if (seen == null || seen > current) return const [];
    return notesBetween(bundledNotes, after: seen, upTo: current);
  }

  @override
  void dispose() {
    _disposed = true;
    _first?.cancel();
    _periodic?.cancel();
    _token?.cancel();
    show.removeListener(_onShow);
    super.dispose();
  }
}
