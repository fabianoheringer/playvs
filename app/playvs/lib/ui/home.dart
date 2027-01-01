// Moldura do app: barra de cima com as abas, faixa de estado em todas as telas e os atalhos de
// teclado (spec 0004, R10): espaço toca e pausa, → e Page Down próxima, ← e Page Up anterior.
// Pedais que imitam teclado usam os mesmos atalhos. Os atalhos valem em qualquer tela, mesmo com
// um botão focado (o espaço não "aperta" o último botão clicado), menos quando se digita num campo.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../storage/cloud_storage.dart';
import '../storage/pad_cloud.dart';
import '../storage/site_session.dart';
import 'site_dialog.dart' show SiteDeps;
import '../update/update_controller.dart';
import 'arrange_screen.dart';
import 'login_gate.dart';
import 'mixer_screen.dart';
import 'outputs_screen.dart';
import 'pad_click_screen.dart';
import 'pad_download_banner.dart';
import 'setlist_screen.dart';
import 'stage_screen.dart';
import 'theme.dart';
import 'update_dialog.dart';
import 'widgets/status_strip.dart';

class PlayvsApp extends StatelessWidget {
  const PlayvsApp({super.key, required this.controller, this.updates, this.session});
  final ShowController controller;
  final UpdateController? updates;

  /// Conta do PlayTracks: com ela, o app só abre depois de entrar (sem ela, abre direto: testes).
  final SiteSession? session;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'PlayTracks',
        debugShowCheckedModeBanner: false,
        // O espaço é do transporte (HomeShell): não "aperta" o botão ou item focado. Campos de
        // texto têm os próprios atalhos e continuam recebendo o espaço.
        shortcuts: {
          ...WidgetsApp.defaultShortcuts,
          const SingleActivator(LogicalKeyboardKey.space): const DoNothingAndStopPropagationIntent(),
        },
        theme: buildTheme(),
        home: session == null
            ? HomeShell(controller: controller, updates: updates)
            : LoginGate(session: session!, child: HomeShell(controller: controller, updates: updates)),
      );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller, this.updates});
  final ShowController controller;
  final UpdateController? updates;
  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  static const tabs = ['Palco', 'Mixer', 'Setlist', 'Saídas', 'Montagem', 'Pad e Click'];
  int tab = 0;

  ShowController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // Antes do foco: assim o espaço não ativa o botão que ficou focado depois de um clique.
    HardwareKeyboard.instance.addHandler(_onKey);
    if (SiteDeps.instance.session.signedIn) {
      Future<void>.delayed(const Duration(seconds: 3), () {
        if (mounted) refreshChartsFromCloud();
      });
      // Pads da nuvem (spec 0018): ao abrir com internet, baixa os de outros aparelhos e envia os novos.
      Future<void>.delayed(const Duration(seconds: 8), () async {
        if (!mounted || c.isPlaying) return;
        try {
          await _syncPads();
        } catch (_) {
          // sem rede: segue com os pads do disco
        }
      });
    }
    // "O que mudou" na primeira abertura depois de mudar de versão (spec 0005, R10).
    final u = widget.updates;
    if (u != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final notes = u.takeWhatsNew();
        if (notes.isNotEmpty && mounted) showUpdateDialog(context, u, whatsNew: notes);
      });
    }
  }

  /// Baixa e envia os pads da nuvem (a janela de progresso mostra o andamento).
  Future<void> _syncPads() async {
    final session = SiteDeps.instance.session;
    if (!session.signedIn) return;
    await c.padSync.run(PadCloud(session, c.engine, c.store.dir));
  }

  bool _asking = false;

  /// Troca de tela. Saindo da Montagem com alterações não salvas, pergunta antes (spec 0004, R26).
  DateTime? _lastCloudRefresh;
  bool _refreshing = false;

  /// Traz da nuvem as cifras salvas depois em outro aparelho, sem botão: com internet, nunca com a
  /// música tocando, no máximo a cada 2 minutos. Sem rede ou sem conta não faz nada (o app toca igual).
  Future<void> refreshChartsFromCloud() async {
    final session = SiteDeps.instance.session;
    final now = DateTime.now();
    if (_refreshing || !session.signedIn || c.isPlaying) return;
    if (_lastCloudRefresh != null && now.difference(_lastCloudRefresh!) < const Duration(minutes: 2)) return;
    _refreshing = true;
    _lastCloudRefresh = now;
    try {
      final cloud = CloudStorage(session);
      for (var i = 0; i < c.entries.length; i++) {
        final song = c.songAt(i);
        if (song == null || c.arrangeDrafts.containsKey(song.id) || c.isPlaying) continue;
        final info = c.infoOf(song);
        if (info == null) continue;
        final r = await cloud.refreshChart(song.folder, info.id);
        final timing = r != ChartSync.notInCloud && await cloud.refreshTiming(song.folder);
        if ((r == ChartSync.pulled || timing) && mounted) c.reloadChart(song);
      }
    } on SiteException {
      // sem rede ou sessão vencida: segue com o que já está no disco
    } catch (_) {
      // idem
    } finally {
      _refreshing = false;
    }
  }

  Future<void> goTo(int i) async {
    if (i == tab) return;
    if (i == 0 || i == 4) refreshChartsFromCloud();
    if (tab == 4 && c.arrangeDrafts.isNotEmpty) {
      if (_asking) return;
      _asking = true;
      final go = await confirmLeaveArrange(context, c).whenComplete(() => _asking = false);
      if (!go || !mounted) return;
    }
    setState(() => tab = i);
  }

  /// Digitando num campo (letra, nome de seção) ou mexendo numa barra com as setas: as teclas são
  /// dele.
  static bool _typing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null ||
        ctx.findAncestorWidgetOfExactType<Slider>() != null;
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || _typing()) return false;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      c.togglePlayPause();
      return true;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown) {
      c.next();
      return true;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp) {
      c.previous();
      return true;
    }
    return false;
  }

  // Barra de aviso fora de Saídas: só quando há problema; "Ocultar" a esconde até surgir outro.
  String? _hiddenProblem;

  String? _problem() {
    if (c.deviceLost) return 'Interface desconectada. Reabra em Saídas.';
    if (c.failures > 0) return 'Falhas de áudio: ${c.failures}. Veja em Saídas.';
    final a = c.alert;
    if (a != null && a.level != AlertLevel.info) return a.text;
    return null;
  }

  Widget _problemBar() {
    final t = _problem();
    if (t == null || t == _hiddenProblem) return const SizedBox.shrink();
    return Container(
      key: const Key('problem-bar'),
      height: 40,
      color: PvColors.error.withValues(alpha: 0.18),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        const Icon(Icons.warning_amber, size: 18, color: PvColors.error),
        const SizedBox(width: 8),
        // Toque no texto abre a mensagem inteira (caminhos longos ficam cortados na barra).
        Expanded(
          child: InkWell(
            key: const Key('problem-text'),
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Aviso'),
                content: SingleChildScrollView(child: SelectableText(t)),
                actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fechar'))],
              ),
            ),
            child: Text(t, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: PvColors.error)),
          ),
        ),
        TextButton(key: const Key('problem-hide'), onPressed: () => setState(() => _hiddenProblem = t), child: const Text('Ocultar')),
      ]),
    );
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // No iPad a barra de estado (hora, bateria) não pode cobrir a barra de abas.
    return Scaffold(
      body: Stack(children: [
        SafeArea(
        bottom: false,
        child: ListenableBuilder(
        listenable: Listenable.merge([c, if (widget.updates != null) widget.updates!]),
        builder: (context, _) => Column(children: [
          _TopBar(tab: tab, onTab: goTo, c: c, u: widget.updates),
          // A faixa de estado só aparece em Saídas (pedido do Fabiano, 27/12/2026).
          if (tab == 3) StatusStrip(c: c) else _problemBar(),
          Expanded(
            child: switch (tab) {
              0 => StageScreen(c: c),
              1 => MixerScreen(c: c),
              2 => SetlistScreen(c: c, onStage: () => goTo(0), onArrange: () => goTo(4)),
              3 => OutputsScreen(c: c),
              5 => PadClickScreen(c: c),
              _ => ArrangeScreen(c: c),
            },
          ),
        ]),
        ),
        ),
        Positioned(left: 16, bottom: 16, child: PadDownloadBanner(sync: c.padSync, onRetry: _syncPads)),
      ]),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.tab, required this.onTab, required this.c, this.u});
  final int tab;
  final ValueChanged<int> onTab;
  final ShowController c;
  final UpdateController? u;

  @override
  Widget build(BuildContext context) => Container(
        height: 52,
        color: PvColors.background,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          const Text('PlayTracks', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
          const SizedBox(width: 12),
          for (var i = 0; i < HomeShellState.tabs.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: TextButton(
                key: Key('tab-${HomeShellState.tabs[i]}'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(56, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  backgroundColor: i == tab ? PvColors.surfaceHigh : null,
                  foregroundColor: i == 5 && c.padClick.songId != null
                      ? PvColors.accent
                      : (i == tab ? PvColors.text : PvColors.textDim),
                ),
                onPressed: () => onTab(i),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (i == 5 && c.padClick.songId != null)
                    const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.graphic_eq, size: 18, key: Key('tab-pad-tocando'))),
                  Text(HomeShellState.tabs[i], style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          Expanded(
            child: c.setlist == null
                ? const SizedBox.shrink()
                : Text(
                    c.setlist!.name,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: const TextStyle(fontSize: 16, color: PvColors.textDim),
                  ),
          ),
          if (u != null) ...[
            const SizedBox(width: 12),
            _VersionButton(u: u!),
          ],
        ]),
      );
}

/// Versão instalada na barra de cima (spec 0005, R1) e o aviso discreto de versão nova (R4).
class _VersionButton extends StatelessWidget {
  const _VersionButton({required this.u});
  final UpdateController u;

  @override
  Widget build(BuildContext context) {
    final m = u.manifest;
    final fresh = u.hasUpdate && m != null;
    final downloading = u.state == UpdateState.downloading;
    final ready = u.state == UpdateState.ready;
    final text = ready
        ? 'Instalar ${m?.version}'
        : downloading
            ? 'Baixando ${u.total > 0 ? (100 * u.received / u.total).round() : 0}%'
            : fresh
                ? 'Nova versão ${m.version}'
                : 'v${u.current}';
    final color = fresh ? PvColors.accent : PvColors.textDim;
    return TextButton.icon(
      key: const Key('version-button'),
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 40),
        foregroundColor: color,
        side: fresh ? BorderSide(color: color.withValues(alpha: 0.7)) : null,
      ),
      onPressed: () => showUpdateDialog(context, u),
      icon: Icon(fresh ? Icons.system_update_alt : Icons.info_outline, size: 18),
      label: Text(text, style: TextStyle(fontSize: 15, fontWeight: fresh ? FontWeight.w700 : FontWeight.w500)),
    );
  }
}
