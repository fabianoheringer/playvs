// playvs: app de playback de multitracks ao vivo (spec 0004). Abre a ponte nativa com o motor;
// sem ela, abre em modo de demonstração com o motor falso (R13).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:material_ui/material_ui.dart';

import 'controller/show_controller.dart';
import 'engine/engine.dart';
import 'engine/fake_engine.dart';
import 'engine/ffi_engine.dart';
import 'model/chord_compare.dart';
import 'model/chord_model.dart' show kBtcLicense;
import 'model/container_path.dart';
import 'model/store.dart';
import 'platform/window_close.dart';
import 'update/platform_io.dart';
import 'update/update_controller.dart';
import 'ui/home.dart';
import 'storage/cloud_storage.dart';
import 'ui/site_dialog.dart' show SiteDeps;
import 'ui/site_recover.dart';

Future<void> main(List<String> args) async {
  // Medida da A10 da spec 0008, sem abrir a janela: compara os acordes do áudio com a cifra da
  // pasta e grava o relatório nela.
  final cmp = args.indexOf('--comparar-acordes');
  if (cmp >= 0 && cmp + 1 < args.length) {
    try {
      compareSongFolder(args[cmp + 1]);
      exit(0);
    } on Object catch (e) {
      File('${args[cmp + 1]}${Platform.pathSeparator}playvs-acordes-comparacao.txt').writeAsStringSync('Erro: $e\n');
      exit(1);
    }
  }
  WidgetsFlutterBinding.ensureInitialized();
  // Código e pesos do BTC (acordes pelo áudio, spec 0008) são MIT: o aviso vai junto.
  LicenseRegistry.addLicense(() => Stream.value(const LicenseEntryWithLineBreaks(['BTC-ISMIR19 (acordes)'], kBtcLicense)));
  Engine engine;
  try {
    engine = await FfiEngine.start();
  } catch (e) {
    engine = FakeEngine(demoReason: 'ponte não carregou: $e', realtime: true);
  }
  final store = AppStore(defaultDataDir());
  final data = store.load();
  containerNote = noteContainerChange(store.dir);
  final controller = ShowController(engine: engine, store: store, data: data);
  // Versões e atualização pelo próprio app (spec 0005): procura 15 s depois de abrir e a cada 6 h,
  // só com a música parada.
  final updates = UpdateController(
    show: controller,
    platform: IoUpdatePlatform(onExit: controller.shutdown),
    bundledNotes: await loadBundledNotes(),
  )..start();
  // Ao fechar a janela: fecha a interface de áudio e a ponte antes de sair (libera o ASIO). O
  // runner do Windows pergunta por um canal próprio (ver platform/window_close.dart).
  installWindowCloseHandler(controller.shutdown);
  runApp(PlayvsApp(controller: controller, updates: updates, session: SiteDeps.instance.session));
  // Abre a interface escolhida da última vez, sem diálogo se falhar (a faixa de estado avisa).
  if (!engine.isDemo && data.output.deviceName.isNotEmpty) {
    await controller.openDevice();
  }
  // Música sem pasta no aparelho (iPad depois de atualizar): baixa de novo da biblioteca na nuvem.
  final session = SiteDeps.instance.session;
  session.signedInNotifier.addListener(() {
    if (session.signedIn) unawaited(_recoverSongs(controller));
  });
  unawaited(_recoverSongs(controller));
}

Future<void> _recoverSongs(ShowController c) async {
  await Future<void>.delayed(const Duration(seconds: 3));
  final session = SiteDeps.instance.session;
  if (!session.signedIn || missingSongIds(c).isEmpty) return;
  try {
    final st = CloudStorage(session, engine: c.engine);
    await recoverMissingSongs(c, list: st.listSongs, sync: (id, dest) => st.sync(id, dest), markImported: st.markImported);
  } catch (_) {
    // sem rede: o Palco avisa o que fazer ao tentar tocar
  }
}
