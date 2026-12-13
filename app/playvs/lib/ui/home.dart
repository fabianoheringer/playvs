// Moldura do app: barra de cima com as abas, faixa de estado em todas as telas e os atalhos de
// teclado (spec 0004, R10): espaço toca (tocando, segurar 1 s para), → e Page Down próxima,
// ← e Page Up anterior. Pedais que imitam teclado usam os mesmos atalhos.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../update/update_controller.dart';
import 'arrange_screen.dart';
import 'mixer_screen.dart';
import 'outputs_screen.dart';
import 'setlist_screen.dart';
import 'stage_screen.dart';
import 'theme.dart';
import 'update_dialog.dart';
import 'widgets/status_strip.dart';

class PlayvsApp extends StatelessWidget {
  const PlayvsApp({super.key, required this.controller, this.updates});
  final ShowController controller;
  final UpdateController? updates;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'playvs',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: HomeShell(controller: controller, updates: updates),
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
  static const tabs = ['Palco', 'Mixer', 'Setlist', 'Saídas', 'Montagem'];
  int tab = 0;
  Timer? _spaceHold;
  final FocusNode _focus = FocusNode(debugLabel: 'atalhos');

  ShowController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // "O que mudou" na primeira abertura depois de mudar de versão (spec 0005, R10).
    final u = widget.updates;
    if (u != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final notes = u.takeWhatsNew();
        if (notes.isNotEmpty && mounted) showUpdateDialog(context, u, whatsNew: notes);
      });
    }
  }

  void goTo(int i) => setState(() => tab = i);

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      if (e is KeyDownEvent) {
        if (c.isPlaying) {
          _spaceHold?.cancel();
          _spaceHold = Timer(const Duration(seconds: 1), () => c.stop());
        } else {
          c.play();
        }
      } else if (e is KeyUpEvent) {
        _spaceHold?.cancel();
        _spaceHold = null;
      }
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown) {
      c.next();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp) {
      c.previous();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _spaceHold?.cancel();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        body: ListenableBuilder(
          listenable: Listenable.merge([c, if (widget.updates != null) widget.updates!]),
          builder: (context, _) => Column(children: [
            _TopBar(tab: tab, onTab: goTo, c: c, u: widget.updates),
            StatusStrip(c: c),
            Expanded(
              child: switch (tab) {
                0 => StageScreen(c: c),
                1 => MixerScreen(c: c),
                2 => SetlistScreen(c: c, onStage: () => goTo(0), onArrange: () => goTo(4)),
                3 => OutputsScreen(c: c),
                _ => ArrangeScreen(c: c),
              },
            ),
          ]),
        ),
      ),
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
          const Text('playvs', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
          const SizedBox(width: 24),
          for (var i = 0; i < HomeShellState.tabs.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: TextButton(
                key: Key('tab-${HomeShellState.tabs[i]}'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(88, 44),
                  backgroundColor: i == tab ? PvColors.surfaceHigh : null,
                  foregroundColor: i == tab ? PvColors.text : PvColors.textDim,
                ),
                onPressed: () => onTab(i),
                child: Text(HomeShellState.tabs[i], style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
