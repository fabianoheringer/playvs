// Janela de notas de versão e atualização (spec 0005, R1, R2, R5 e R10). Só abre com o
// transporte parado e fecha sozinha se a música começar (spec 0004, R5: nada de diálogo
// tocando).
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../update/release_notes.dart';
import '../update/update_controller.dart';
import '../version.dart';
import 'theme.dart';

/// Abre a janela. Com [whatsNew], é a "O que mudou" depois de uma atualização.
Future<void> showUpdateDialog(BuildContext context, UpdateController u, {List<ReleaseNote>? whatsNew}) async {
  if (u.show.isPlaying) {
    u.show.showAlert(StatusAlert(AlertLevel.info, 'Pare a música para ver as atualizações'));
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => UpdateDialog(u: u, whatsNew: whatsNew),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.u, this.whatsNew});
  final UpdateController u;
  final List<ReleaseNote>? whatsNew;
  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  UpdateController get u => widget.u;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    u.show.addListener(_onShow);
  }

  void _onShow() {
    if (u.show.isPlaying && !_closing && mounted) {
      _closing = true;
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    u.show.removeListener(_onShow);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final whatsNew = widget.whatsNew;
    return AlertDialog(
      key: const Key('update-dialog'),
      backgroundColor: PvColors.surface,
      title: Text(
        whatsNew != null ? 'O que mudou no PlayTracks ${u.current}' : 'PlayTracks ${u.current}',
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 620,
        height: 460,
        child: ListenableBuilder(
          listenable: u,
          builder: (context, _) => ListView(children: [
            Text('Versão ${u.current} · build $appCommit',
                style: const TextStyle(fontSize: 14, color: PvColors.textDim)),
            const SizedBox(height: 12),
            if (whatsNew == null) ...[
              _UpdateBox(u: u),
              const SizedBox(height: 16),
              for (final n in u.newNotes) _NoteView(note: n, title: 'Novidades da ${n.version}', highlight: true),
              if (u.currentNote != null) _NoteView(note: u.currentNote!, title: 'Nesta versão (${u.current})'),
              if (u.currentNote == null && u.newNotes.isEmpty)
                const Text('Sem notas para esta versão.', style: TextStyle(color: PvColors.textDim)),
            ] else ...[
              for (final n in whatsNew) _NoteView(note: n, title: 'Versão ${n.version}', highlight: n.version == u.current),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('update-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fechar', style: TextStyle(fontSize: 16)),
        ),
      ],
    );
  }
}

class _UpdateBox extends StatelessWidget {
  const _UpdateBox({required this.u});
  final UpdateController u;

  static String _mb(int b) => (b / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final m = u.manifest;
    final List<Widget> rows = [];
    Widget button(String key, String text, VoidCallback? onPressed, {IconData? icon}) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              height: 48,
              child: FilledButton.icon(
                key: Key(key),
                onPressed: onPressed,
                icon: Icon(icon ?? Icons.system_update_alt),
                label: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        );

    switch (u.state) {
      case UpdateState.idle:
        rows.add(const Text('Ainda não procurei atualizações.'));
        rows.add(button('update-check', 'Procurar agora', u.check, icon: Icons.refresh));
      case UpdateState.checking:
        rows.add(const Row(children: [
          SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 10),
          Text('Procurando atualização…'),
        ]));
      case UpdateState.upToDate:
        rows.add(const Text('Você está na versão mais nova.', key: Key('update-uptodate')));
        rows.add(button('update-check', 'Procurar de novo', u.check, icon: Icons.refresh));
      case UpdateState.available:
        rows.add(Text(
          'Nova versão ${m!.version}${m.date.isEmpty ? '' : ' (${m.date})'} · ${_mb(m.size)} MB',
          key: const Key('update-available'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: PvColors.accent),
        ));
        rows.add(button('update-download', 'Baixar e atualizar', u.download));
      case UpdateState.downloading:
        final frac = u.total > 0 ? u.received / u.total : null;
        rows.add(Text('Baixando a versão ${m?.version}: ${_mb(u.received)} de ${_mb(u.total)} MB'));
        rows.add(Padding(
          padding: const EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(key: const Key('update-progress'), value: frac),
        ));
      case UpdateState.ready:
        rows.add(Text(
          'Pronto para instalar a versão ${m?.version}. O PlayTracks vai fechar a interface de áudio, '
          'fechar e abrir de novo já atualizado. Suas setlists e mixes ficam como estão.',
        ));
        rows.add(button('update-install', 'Instalar e reabrir', u.install, icon: Icons.restart_alt));
      case UpdateState.installing:
        rows.add(const Text('Fechando para instalar…'));
      case UpdateState.error:
        rows.add(button('update-check', 'Tentar de novo', u.hasUpdate ? u.download : u.check, icon: Icons.refresh));
    }
    if (u.message != null) {
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(u.message!,
            key: const Key('update-message'),
            style: TextStyle(color: u.state == UpdateState.error ? PvColors.warning : PvColors.textDim)),
      ));
    }
    if (u.state == UpdateState.error) {
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: SelectableText('Registro: ${p.join(u.platform.workDir, 'atualizacao.log')}',
            style: const TextStyle(fontSize: 12, color: PvColors.textDim)),
      ));
    }
    if (u.appDirReadOnly) {
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(children: [
          const Flexible(child: SelectableText(releasesPageUrl, style: TextStyle(color: PvColors.chordNext))),
          IconButton(
            tooltip: 'Copiar o link',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () => Clipboard.setData(const ClipboardData(text: releasesPageUrl)),
          ),
        ]),
      ));
    }
    rows.add(Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        u.enabled ? 'Procuro sozinho ao abrir e a cada 6 h, só com a música parada.' : 'Procura automática desligada (Saídas).',
        style: const TextStyle(fontSize: 13, color: PvColors.textDim),
      ),
    ));

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: PvColors.surfaceHigh, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
    );
  }
}

class _NoteView extends StatelessWidget {
  const _NoteView({required this.note, required this.title, this.highlight = false});
  final ReleaseNote note;
  final String title;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '$title${note.date.isEmpty ? '' : ' · ${note.date}'}',
            style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w700, color: highlight ? PvColors.accent : PvColors.text),
          ),
          const SizedBox(height: 4),
          for (final item in note.items)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('•  ', style: TextStyle(color: PvColors.textDim)),
                Expanded(child: Text(item, style: const TextStyle(fontSize: 15))),
              ]),
            ),
        ]),
      );
}
