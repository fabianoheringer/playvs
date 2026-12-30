// Spec 0017: aba "Pad e Click". Duas seções: Click (BPM e compasso) e Pad (tons em botões grandes, como um
// octapad, e camadas de pad). Toca em loop para tocar sem multitrack, cria uma track só com
// click + pad, ou acrescenta canais de pad numa música que já existe, no tom e no tamanho dela.
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/pad_click_player.dart';
import '../controller/show_controller.dart';
import '../model/app_data.dart' show Song;
import '../model/pad_click.dart';
import '../model/song_info.dart';
import '../storage/cloud_storage.dart';
import '../storage/uuid.dart';
import 'site_dialog.dart' show SiteDeps;
import 'theme.dart';

class PadClickScreen extends StatefulWidget {
  const PadClickScreen({super.key, required this.c, this.pickPad, this.pickDir});
  final ShowController c;

  /// Para os testes: devolvem o WAV ou a pasta a enviar.
  final Future<String?> Function()? pickPad;
  final Future<String?> Function()? pickDir;

  @override
  State<PadClickScreen> createState() => _PadClickScreenState();
}

class _PadClickScreenState extends State<PadClickScreen> {
  late final PadClickPlayer player = PadClickPlayer(widget.c, onChanged: () {
    if (mounted) setState(() {});
  });
  int key = 2; // D
  bool minor = false;
  int beats = 4;
  bool withClick = true;
  final bpm = TextEditingController(text: '72');

  /// Camadas escolhidas: 'app', 'set:Nome' ou caminho de um pad enviado. Cada uma vira um canal.
  final List<String> layers = ['app'];
  int targetIndex = -1; // música que recebe o pad (-1 = a escolhida na setlist)
  String? note;
  bool _again = false; // um botão foi tocado enquanto gerava: gera de novo ao terminar

  ShowController get c => widget.c;
  String get dataDir => c.store.dir;

  @override
  void initState() {
    super.initState();
    c.addListener(_tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(_tick);
    bpm.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ camadas e arquivos

  /// Arquivo de cada camada para o tom [k]; nulo no item = pad do app. Devolve nulo se faltar o tom.
  List<String?>? _files(int k) {
    final out = <String?>[];
    for (final l in layers) {
      if (l == 'app') {
        out.add(null);
      } else if (l.startsWith('set:')) {
        final f = padFileForSet(dataDir, l.substring(4), k);
        if (f == null) {
          setState(() => note = 'O conjunto "${l.substring(4)}" não tem o tom ${kKeys[k]}.');
          return null;
        }
        out.add(f);
      } else {
        out.add(l);
      }
    }
    return out;
  }

  PadClickConfig? _config({bool withPads = true}) {
    final v = double.tryParse(bpm.text.replaceAll(',', '.'));
    if (v == null) {
      setState(() => note = 'BPM inválido.');
      return null;
    }
    final files = withPads ? _files(key) : <String?>[];
    if (files == null) return null;
    return PadClickConfig(keyIndex: key, minor: minor, bpm: v, beatsPerBar: beats, padFiles: files, withClick: withClick);
  }

  // ------------------------------------------------------------ tocar

  Future<void> _play() async {
    final cfg = _config();
    if (cfg == null) return;
    if (cfg.padFiles.isEmpty && !cfg.withClick) {
      setState(() => note = 'Ligue o click ou escolha um pad.');
      return;
    }
    setState(() => note = null);
    await player.start(cfg);
    if (_again && mounted) {
      _again = false;
      await _play();
    }
  }

  /// Toque num botão de tom: escolhe e já toca (ou troca, se estiver tocando).
  void _pick(int k, bool m) {
    setState(() {
      key = k;
      minor = m;
    });
    if (player.busy) {
      _again = true;
    } else {
      _play();
    }
  }

  // ------------------------------------------------------------ levar para o app

  Future<void> _toCloud(String folder) async {
    final session = SiteDeps.instance.session;
    if (!session.signedIn) {
      setState(() => note = '${note ?? ''} Fica só neste aparelho (entre na conta para enviar à nuvem).'.trim());
      return;
    }
    try {
      await CloudStorage(session, engine: c.engine).uploadWithChart(folder);
      setState(() => note = '${note ?? ''} Enviado para a nuvem.'.trim());
    } catch (e) {
      setState(() => note = '${note ?? ''} Não consegui enviar à nuvem: $e'.trim());
    }
  }

  Future<void> _createTrack() async {
    final cfg = _config();
    if (cfg == null) return;
    final v = cfg.bpm;
    final modo = minor ? 'm' : '';
    final title = 'Pad e Click ${kKeys[key]}$modo ${v.round()} BPM';
    final info = SongInfo(
      id: newUuid(),
      title: title,
      originalKey: '${kKeys[key]}$modo',
      bpm: v,
      timeSignature: '$beats/4',
    );
    final song = await player.createTrack(cfg, title: title, info: info);
    if (song == null) return;
    setState(() => note = 'Track "$title" criada e posta na setlist.');
    await _toCloud(song.folder);
  }

  /// Música que recebe o pad: a escolhida no seletor, ou a da setlist.
  Song? get _target => c.songAt(targetIndex >= 0 ? targetIndex : c.selected);

  Future<void> _addToTrack() async {
    final song = _target;
    if (song == null) {
      setState(() => note = 'Escolha uma música da setlist.');
      return;
    }
    // O pad segue o tom da música (o do dia, se ela tem transposição); sem tom, vale o dos botões.
    final idx = targetIndex >= 0 ? targetIndex : c.selected;
    final parsed = parseSongKey(c.dayKey(idx) ?? c.keyOf(song));
    final k = parsed?.$1 ?? key;
    final m = parsed?.$2 ?? minor;
    final files = _files(k);
    if (files == null) return;
    final names = await player.addToSong(song, files, k, m);
    if (names.isEmpty) return;
    setState(() => note =
        '${names.length == 1 ? 'Canal' : '${names.length} canais'} de pad em ${kKeys[k]}${m ? 'm' : ''} ${names.length == 1 ? 'acrescentado' : 'acrescentados'} a "${song.title}"${parsed == null ? ' (a música não tem tom: usei o dos botões)' : ''}.');
    await _toCloud(song.folder);
  }

  // ------------------------------------------------------------ envio de pads

  Future<void> _upload() async {
    try {
      final path = widget.pickPad != null
          ? await widget.pickPad!()
          : (await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Pad (WAV)', extensions: ['wav'])]))?.path;
      if (path == null) return;
      final pad = importUserPad(dataDir, path);
      setState(() {
        layers.add(pad.path);
        note = 'Pad "${pad.name}" enviado.';
      });
    } on PadClickError catch (e) {
      setState(() => note = e.message);
    } catch (e) {
      setState(() => note = 'Não consegui enviar o pad: $e');
    }
  }

  Future<void> _uploadFolder() async {
    try {
      final dir = widget.pickDir != null ? await widget.pickDir!() : await getDirectoryPath();
      if (dir == null) return;
      final r = importPadFolder(dataDir, dir);
      setState(() {
        layers.add('set:${r.set}');
        note = 'Conjunto "${r.set}": ${r.keys.length} tons importados.${r.problems.isEmpty ? '' : ' ${r.problems.join('; ')}'}';
      });
    } on PadClickError catch (e) {
      setState(() => note = e.message);
    } catch (e) {
      setState(() => note = 'Não consegui importar a pasta: $e');
    }
  }

  void _delete(String choice) {
    final dirty = <UserPad>[];
    String name;
    if (choice.startsWith('set:')) {
      name = choice.substring(4);
      dirty.addAll(listUserPads(dataDir).where((x) => RegExp('^${RegExp.escape(name)} \\[[A-G][#b]?\\]\$').hasMatch(x.name)));
    } else {
      final x = listUserPads(dataDir).where((x) => x.path == choice);
      dirty.addAll(x);
      name = x.isEmpty ? '' : x.first.name;
    }
    for (final x in dirty) {
      deleteUserPad(x);
    }
    setState(() {
      layers.remove(choice);
      note = 'Pad "$name" apagado.';
    });
  }

  // ------------------------------------------------------------ tela

  @override
  Widget build(BuildContext context) {
    final sets = listPadSets(dataDir);
    final setRe = RegExp(r' \[[A-G][#b]?\]$');
    final pads = [for (final x in listUserPads(dataDir)) if (!setRe.hasMatch(x.name)) x];
    final choices = <(String, String)>[
      ('app', 'Pad do app'),
      for (final n in sets.keys) ('set:$n', '$n (por tom)'),
      for (final x in pads) (x.path, x.name),
    ];
    layers.removeWhere((l) => !choices.any((ch) => ch.$1 == l));
    final playing = player.playing;
    final err = player.error ?? note;
    final songs = [for (var i = 0; i < c.entries.length; i++) if (c.songAt(i) != null) i];
    final targetValue = songs.contains(targetIndex) ? targetIndex : (songs.contains(c.selected) ? c.selected : null);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Section(
          'Click',
          Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            _Field('BPM', SizedBox(
              width: 90,
              child: TextField(key: const Key('pc-bpm'), controller: bpm, keyboardType: TextInputType.number),
            )),
            _Field('Compasso', DropdownButton<int>(
              key: const Key('pc-beats'),
              value: beats,
              items: [for (final n in const [2, 3, 4, 5, 6, 7, 9, 12]) DropdownMenuItem(value: n, child: Text('$n tempos'))],
              onChanged: (v) => setState(() => beats = v ?? beats),
            )),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Switch(key: const Key('pc-click-on'), value: withClick, onChanged: (v) => setState(() => withClick = v)),
              const Text('Click ligado'),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        _Section(
          'Pad  ·  tom ${kKeys[key]} ${minor ? 'menor' : 'maior'}',
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _KeyRow('Maior', false, key, minor, _pick),
            const SizedBox(height: 8),
            _KeyRow('Menor', true, key, minor, _pick),
            const SizedBox(height: 16),
            const Text('Camadas (um canal para cada pad escolhido)', style: TextStyle(fontSize: 12, color: PvColors.textDim)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final ch in choices)
                FilterChip(
                  key: Key('pc-layer-${ch.$1}'),
                  label: Text(ch.$2),
                  selected: layers.contains(ch.$1),
                  onSelected: (v) => setState(() => v ? layers.add(ch.$1) : layers.remove(ch.$1)),
                ),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 12, runSpacing: 8, children: [
              OutlinedButton.icon(
                key: const Key('pc-upload'),
                onPressed: _upload,
                icon: const Icon(Icons.upload_file),
                label: const Text('Enviar pad'),
              ),
              OutlinedButton.icon(
                key: const Key('pc-upload-folder'),
                onPressed: _uploadFolder,
                icon: const Icon(Icons.folder_open),
                label: const Text('Enviar pasta de pads'),
              ),
              for (final ch in choices)
                if (ch.$1 != 'app' && layers.contains(ch.$1))
                  TextButton.icon(
                    key: Key('pc-delete-${ch.$1}'),
                    onPressed: () => _delete(ch.$1),
                    icon: const Icon(Icons.delete_outline),
                    label: Text('Apagar ${ch.$2}'),
                  ),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        _Section(
          'Tocar',
          Row(children: [
            SizedBox(
              width: 170,
              height: 56,
              child: FilledButton.icon(
                key: const Key('pc-play'),
                onPressed: player.busy ? null : _play,
                icon: Icon(playing ? Icons.refresh : Icons.play_arrow),
                label: Text(player.busy ? 'Gerando...' : (playing ? 'Aplicar' : 'Tocar')),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 130,
              height: 56,
              child: OutlinedButton.icon(
                key: const Key('pc-stop'),
                onPressed: playing ? player.stop : null,
                icon: const Icon(Icons.stop),
                label: const Text('Parar'),
              ),
            ),
            const SizedBox(width: 16),
            const Expanded(
              child: Text('Tocar o botão de um tom já toca (e troca, se estiver tocando). O loop tem 8 compassos.',
                  style: TextStyle(color: PvColors.textDim)),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        _Section(
          'Levar para o app',
          Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            OutlinedButton.icon(
              key: const Key('pc-new-track'),
              onPressed: player.busy || c.isPlaying ? null : _createTrack,
              icon: const Icon(Icons.library_add),
              label: const Text('Criar track Click + Pad'),
            ),
            _Field('Música', DropdownButton<int>(
              key: const Key('pc-target'),
              value: targetValue,
              hint: const Text('Setlist vazia'),
              items: [for (final i in songs) DropdownMenuItem(value: i, child: Text('${i + 1}. ${c.songAt(i)!.title}'))],
              onChanged: (v) => setState(() => targetIndex = v ?? -1),
            )),
            OutlinedButton.icon(
              key: const Key('pc-add-pad'),
              onPressed: player.busy || c.isPlaying || targetValue == null ? null : _addToTrack,
              icon: const Icon(Icons.add),
              label: const Text('Adicionar pad na música (no tom dela)'),
            ),
          ]),
        ),
        if (err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(err, key: const Key('pc-note'))),
        const SizedBox(height: 12),
        const Text('No Palco, o botão Solo deixa só o click e os pads.', style: TextStyle(color: PvColors.textDim)),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.child);
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(border: Border.all(color: PvColors.line), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          child,
        ]),
      );
}

/// Uma fileira de 12 botões grandes (um por tom), como um octapad.
class _KeyRow extends StatelessWidget {
  const _KeyRow(this.label, this.rowMinor, this.key_, this.minor, this.onPick);
  final String label;
  final bool rowMinor;
  final int key_;
  final bool minor;
  final void Function(int key, bool minor) onPick;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(width: 56, child: Text(label, style: const TextStyle(color: PvColors.textDim))),
        for (var k = 0; k < kKeys.length; k++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _PadButton(
                key: Key('pc-key-${kKeys[k]}${rowMinor ? 'm' : ''}'),
                text: '${kKeys[k]}${rowMinor ? 'm' : ''}',
                on: key_ == k && minor == rowMinor,
                onTap: () => onPick(k, rowMinor),
              ),
            ),
          ),
      ]);
}

class _PadButton extends StatelessWidget {
  const _PadButton({super.key, required this.text, required this.on, required this.onTap});
  final String text;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 72,
        child: Material(
          color: on ? PvColors.accent : PvColors.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Center(
              child: Text(text,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: on ? Colors.black : PvColors.text)),
            ),
          ),
        ),
      );
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.child);
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [Text(label, style: const TextStyle(fontSize: 12, color: PvColors.textDim)), child],
      );
}
