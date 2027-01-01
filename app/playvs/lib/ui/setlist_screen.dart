// Tela Setlist (spec 0003, tela 3; spec 0004): setlists, músicas com tom do dia e transição.
// "Adicionar música" abre a biblioteca na nuvem (spec 0012). Mudanças na lista só com o transporte parado.
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../model/app_data.dart';
import 'site_dialog.dart';
import 'stage_screen.dart' show formatTime;
import 'theme.dart';

class SetlistScreen extends StatefulWidget {
  const SetlistScreen({super.key, required this.c, required this.onStage, required this.onArrange});
  final ShowController c;
  final VoidCallback onStage;
  final VoidCallback onArrange;

  @override
  State<SetlistScreen> createState() => _SetlistScreenState();
}

class _SetlistScreenState extends State<SetlistScreen> {
  List<String> problems = [];
  bool importing = false;

  ShowController get c => widget.c;

  Future<String?> _askName(String title, String initial) async {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctl, autofocus: true, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, ctl.text), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locked = c.isPlaying;
    final entries = c.entries;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Setlists
        SizedBox(
          width: 200,
          child: _Box(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Setlists', style: TextStyle(fontSize: 15, color: PvColors.textDim, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Expanded(
                child: ListView(children: [
                  for (final s in c.data.setlists)
                    ListTile(
                      dense: true,
                      selected: s.id == c.setlist?.id,
                      selectedTileColor: PvColors.surfaceHigh,
                      title: Text(s.name, style: const TextStyle(fontSize: 16)),
                      subtitle: Text('${s.entries.length} músicas'),
                      onTap: locked ? null : () => c.chooseSetlist(s.id),
                    ),
                ]),
              ),
              OutlinedButton.icon(
                key: const Key('setlist-new'),
                onPressed: locked
                    ? null
                    : () async {
                        final n = await _askName('Nova setlist', 'Setlist ${c.data.setlists.length + 1}');
                        if (n != null && n.trim().isNotEmpty) c.newSetlist(n.trim());
                      },
                icon: const Icon(Icons.add),
                label: const Text('Nova'),
              ),
              if (c.setlist != null) ...[
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        final n = await _askName('Renomear', c.setlist!.name);
                        if (n != null && n.trim().isNotEmpty) c.renameSetlist(c.setlist!, n.trim());
                      },
                      child: const Text('Renomear'),
                    ),
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: locked ? null : () => c.deleteSetlist(c.setlist!),
                      child: const Text('Apagar', style: TextStyle(color: PvColors.error)),
                    ),
                  ),
                ]),
              ],
            ]),
          ),
        ),
        const SizedBox(width: 10),
        // Músicas
        Expanded(
          child: _Box(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                  child: Text(c.setlist?.name ?? 'Sem setlist',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                ),
                if (locked) const Text('Tocando: pare para mudar  ', style: TextStyle(color: PvColors.warning)),
                FilledButton.icon(
                  key: const Key('setlist-add'),
                  onPressed: locked || importing ? null : () => showSiteDialog(context, c),
                  icon: const Icon(Icons.library_add_outlined),
                  label: Text(importing ? (c.importStatus ?? 'Importando...') : 'Adicionar música'),
                ),
              ]),
              const SizedBox(height: 8),
              const _Header(),
              Expanded(
                child: ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, i) => _Row(c: c, i: i, locked: locked, onArrange: widget.onArrange),
                ),
              ),
              if (problems.isNotEmpty)
                Container(
                  constraints: const BoxConstraints(maxHeight: 120),
                  padding: const EdgeInsets.all(8),
                  color: PvColors.error.withValues(alpha: 0.12),
                  child: SingleChildScrollView(
                    child: Text(problems.join('\n'), style: const TextStyle(color: PvColors.error)),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;
  @override
  // Material (e não Container) para a tinta dos ListTile aparecer.
  Widget build(BuildContext context) => Material(
        color: PvColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: PvColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: const EdgeInsets.all(10), child: child),
      );
}

class _Header extends StatelessWidget {
  const _Header();
  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: DefaultTextStyle(
          style: TextStyle(fontSize: 13, color: PvColors.textDim, fontWeight: FontWeight.w700),
          child: Row(children: [
            SizedBox(width: 28, child: Text('#')),
            Expanded(child: Text('Música')),
            SizedBox(width: 150, child: Text('Tom do dia')),
            SizedBox(width: 70, child: Text('BPM')),
            SizedBox(width: 70, child: Text('Duração')),
            SizedBox(width: 130, child: Text('Depois dela')),
            SizedBox(width: 164, child: Text('')),
          ]),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.c, required this.i, required this.locked, required this.onArrange});
  final ShowController c;
  final int i;
  final bool locked;
  final VoidCallback onArrange;

  @override
  Widget build(BuildContext context) {
    final e = c.entries[i];
    final song = c.songAt(i);
    final chart = song == null ? null : c.chartFor(song);
    final key = c.dayKey(i);
    final chartErr = song == null ? null : c.chartErrors[song.id];
    final preparing = c.tonePreparingAt(i);
    final toneOk = c.toneReadyAt(i);
    final toneBad = e.transpose != 0 && !toneOk && !preparing;
    final pct = song == null ? 0 : ((c.toneProgress[c.toneKey(song, e.transpose)] ?? 0) * 100).round();
    final toneErr = song == null ? null : c.toneErrors[c.toneKey(song, e.transpose)];
    final toneStatus = preparing
        ? 'preparando o tom do áudio: $pct%'
        : toneOk
            ? 'áudio no tom'
            : toneErr != null
                ? 'tom não preparado: $toneErr'
                : 'tom do áudio não preparado';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: i == c.currentIndex ? PvColors.surfaceHigh : null,
        border: const Border(bottom: BorderSide(color: PvColors.line)),
      ),
      child: Row(children: [
        SizedBox(width: 28, child: Text('${i + 1}')),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(song?.title ?? '(música sumiu)', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            Text(
              song == null
                  ? ''
                  : [
                      '${song.stems.length} stems',
                      chart != null ? 'cifra ok' : (chartErr != null ? 'cifra com erro' : 'sem cifra'),
                      if (e.transpose != 0 && song.stems.isNotEmpty) toneStatus,
                      if (song.error != null) 'erro: ${song.error}',
                    ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12,
                  color: song?.error != null || chartErr != null || toneBad ? PvColors.error : PvColors.textDim),
            ),
            if (toneBad && !locked)
              TextButton(
                key: Key('prepare-tone-$i'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, minimumSize: const Size(0, 24)),
                onPressed: () => c.prepareToneAt(i),
                child: const Text('Preparar tom', style: TextStyle(fontSize: 12)),
              ),
            if (preparing)
              TextButton(
                key: Key('cancel-tone-$i'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, minimumSize: const Size(0, 24)),
                onPressed: () => c.cancelTone(i),
                child: const Text('Cancelar', style: TextStyle(fontSize: 12)),
              ),
          ]),
        ),
        SizedBox(
          width: 150,
          child: Row(children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              key: Key('transpose-down-$i'),
              onPressed: () => c.setTranspose(i, e.transpose - 1),
              icon: const Icon(Icons.remove),
            ),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  key ?? (e.transpose == 0 ? 'original' : '${e.transpose > 0 ? '+' : ''}${e.transpose}'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              key: Key('transpose-up-$i'),
              onPressed: () => c.setTranspose(i, e.transpose + 1),
              icon: const Icon(Icons.add),
            ),
          ]),
        ),
        SizedBox(
          width: 70,
          child: Text(
            song == null
                ? '—'
                : c.bpmOf(song) != null
                    ? formatBpm(c.bpmOf(song)!)
                    : (c.analyzingSongId == song.id ? '...' : '—'),
            key: Key('setlist-bpm-$i'),
          ),
        ),
        SizedBox(width: 70, child: Text(song == null ? '—' : formatTime(song.seconds))),
        SizedBox(
          width: 130,
          child: DropdownButton<String>(
            value: e.transition,
            isDense: true,
            isExpanded: true,
            onChanged: locked ? null : (v) => c.setTransition(i, v!),
            items: const [
              DropdownMenuItem(value: Transition.stop, child: Text('Parar')),
              DropdownMenuItem(value: Transition.follow, child: Text('Seguir')),
            ],
          ),
        ),
        SizedBox(
          width: 164,
          child: Row(children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Subir',
              onPressed: locked || i == 0 ? null : () => c.moveEntry(i, i - 1),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Descer',
              onPressed: locked || i + 1 >= c.entries.length ? null : () => c.moveEntry(i, i + 1),
              icon: const Icon(Icons.arrow_downward),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Montagem da música',
              onPressed: locked
                  ? null
                  : () async {
                      await c.selectSong(i);
                      onArrange();
                    },
              icon: const Icon(Icons.edit_note),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Tirar da setlist',
              onPressed: locked ? null : () => c.removeEntry(i),
              icon: const Icon(Icons.close, color: PvColors.error),
            ),
          ]),
        ),
      ]),
    );
  }
}

