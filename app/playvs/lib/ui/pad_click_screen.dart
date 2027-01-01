// Spec 0017: aba "Pad e Click". Duas seções: Click (BPM e compasso) e Pad (tons em botões grandes, como um
// octapad, e camadas de pad). Toca em loop para tocar sem multitrack, cria uma track só com
// click + pad, ou acrescenta canais de pad numa música que já existe, no tom e no tamanho dela.
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/pad_click_player.dart';
import '../storage/pad_cloud.dart';
import '../controller/show_controller.dart';
import '../model/pad_click.dart';
import '../model/song_info.dart';
import '../storage/uuid.dart';
import 'site_dialog.dart' show SiteDeps;
import 'theme.dart';

class PadClickScreen extends StatefulWidget {
  const PadClickScreen({super.key, required this.c, this.pickPads, this.pickDir});
  final ShowController c;

  /// Para os testes: devolvem os WAVs ou a pasta a enviar.
  final Future<List<String>> Function()? pickPads;
  final Future<String?> Function()? pickDir;

  @override
  State<PadClickScreen> createState() => _PadClickScreenState();
}

class _PadClickScreenState extends State<PadClickScreen> {
  /// O player e as escolhas vivem no controlador: trocar de aba não zera nem desliga nada.
  PadClickPlayer get player => widget.c.padClick;
  int get key => player.key;
  set key(int v) => player.key = v;
  bool get minor => player.minor;
  set minor(bool v) => player.minor = v;
  bool get withClick => player.withClick;
  set withClick(bool v) => player.withClick = v;
  List<String> get layers => player.layers;
  late final timeSig = TextEditingController(text: player.timeSigText);
  late final bpm = TextEditingController(text: player.bpmText);
  String? note;
  bool _again = false; // um botão foi tocado enquanto gerava: gera de novo ao terminar

  static final ButtonStyle _btn = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(200, 48)));

  ShowController get c => widget.c;
  String get dataDir => c.store.dir;

  @override
  void initState() {
    super.initState();
    c.addListener(_tick);
    _cloudSync();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  /// Compasso digitado como X/X (4/4, 6/8...): numerador de 1 a 16, unidade 1, 2, 4, 8 ou 16.
  (int, int)? get _sig {
    final m = RegExp(r'^\s*(\d{1,2})\s*/\s*(\d{1,2})\s*$').firstMatch(timeSig.text);
    if (m == null) return null;
    final n = int.parse(m.group(1)!), d = int.parse(m.group(2)!);
    if (n < 1 || n > 16 || ![1, 2, 4, 8, 16].contains(d)) return null;
    return (n, d);
  }

  @override
  void dispose() {
    c.removeListener(_tick);
    player.bpmText = bpm.text;
    player.timeSigText = timeSig.text;
    bpm.dispose();
    timeSig.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ camadas e arquivos

  /// Arquivo de cada camada para o tom [k]; nulo no item = pad do app. Devolve nulo se faltar o tom.
  List<String?>? _files(int k) {
    final out = <String?>[];
    for (final l in layers) {
      if (l.startsWith('set:')) {
        final f = padFileForSet(dataDir, l.substring(4), k);
        if (f == null) {
          final baixando = c.padSync.pendingKeysOf(l.substring(4)).contains(kKeys[k]);
          setState(() => note = baixando
              ? 'O pad "${l.substring(4)}" ainda está baixando da nuvem. Espere terminar e toque de novo.'
              : 'O conjunto "${l.substring(4)}" não tem o tom ${kKeys[k]}.');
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
    final sig = _sig;
    if (sig == null) {
      setState(() => note = 'Compasso inválido: digite como 4/4, 3/4, 6/8...');
      return null;
    }
    final files = withPads ? _files(key) : <String?>[];
    if (files == null) return null;
    return PadClickConfig(keyIndex: key, minor: minor, bpm: v, beatsPerBar: sig.$1, padFiles: files, withClick: withClick);
  }

  // ------------------------------------------------------------ tocar

  Future<void> _play() async {
    final cfg = _config();
    if (cfg == null) return;
    if (cfg.padFiles.isEmpty) {
      setState(() => note = 'Carregue um pad (Enviar pads) e escolha-o em Camadas.');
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
      timeSignature: '${_sig!.$1}/${_sig!.$2}',
    );
    final song = await player.createTrack(cfg, title: title, info: info);
    if (song == null) return;
    // Fica só neste aparelho e na setlist local: track de pad não vai para a biblioteca da nuvem.
    setState(() => note = 'Track "$title" criada e posta na setlist (só neste aparelho).');
  }

  // ------------------------------------------------------------ pads na nuvem

  /// Sincroniza `dados/pads` com a nuvem (spec 0018): envia o que é novo, baixa o que veio de outro
  /// aparelho. Sem conta ou sem rede não atrapalha: o pad local segue valendo.
  Future<void> _cloudSync() async {
    final session = SiteDeps.instance.session;
    if (!session.signedIn) return;
    try {
      final r = await c.padSync.run(PadCloud(session, c.engine, dataDir));
      if (!mounted) return;
      final parts = [
        if (r.uploaded > 0) '${r.uploaded} enviado(s) à nuvem',
        if (r.downloaded > 0) '${r.downloaded} baixado(s) da nuvem',
        if (r.removed > 0) '${r.removed} apagado(s) (apagados em outro aparelho)',
        ...r.problems,
      ];
      if (parts.isNotEmpty) setState(() => note = 'Pads: ${parts.join('; ')}.');
    } catch (e) {
      if (mounted) setState(() => note = 'Pads: não consegui sincronizar com a nuvem ($e).');
    }
  }

  // ------------------------------------------------------------ envio de pads

  Future<void> _uploadFiles() async {
    try {
      final paths = widget.pickPads != null
          ? await widget.pickPads!()
          : [
              for (final f in await openFiles(acceptedTypeGroups: const [XTypeGroup(label: 'Pad (WAV, MP3 ou FLAC)', extensions: ['wav', 'mp3', 'flac'])])) f.path
            ];
      if (paths.isEmpty) return;
      final names = <String>[];
      for (final path in paths) {
        final pad = await importUserPadAny(c.engine, dataDir, path);
        layers.add(pad.path);
        names.add(pad.name);
      }
      setState(() => note = names.length == 1 ? 'Pad "${names.first}" enviado.' : '${names.length} pads enviados.');
      _cloudSync();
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
      setState(() => note = 'Convertendo os arquivos da pasta...');
      final r = await importPadFolderAny(c.engine, dataDir, dir);
      setState(() {
        layers.add('set:${r.set}');
        note = 'Conjunto "${r.set}": ${r.keys.length} tons importados.${r.problems.isEmpty ? '' : ' ${r.problems.join('; ')}'}';
      });
      _cloudSync();
    } on PadClickError catch (e) {
      setState(() => note = e.message);
    } catch (e) {
      setState(() => note = 'Não consegui importar a pasta: $e');
    }
  }

  /// Um botão só: o usuário escolhe se envia arquivos ou uma pasta.
  Future<void> _upload() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Enviar pads'),
        children: [
          SimpleDialogOption(
            key: const Key('pc-upload-files'),
            onPressed: () => Navigator.of(ctx).pop('files'),
            child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Escolher arquivos (WAV, MP3 ou FLAC)')),
          ),
          SimpleDialogOption(
            key: const Key('pc-upload-folder'),
            onPressed: () => Navigator.of(ctx).pop('folder'),
            child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Escolher uma pasta (um arquivo por tom)')),
          ),
        ],
      ),
    );
    if (choice == 'files') await _uploadFiles();
    if (choice == 'folder') await _uploadFolder();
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
    final session = SiteDeps.instance.session;
    for (final x in dirty) {
      deleteUserPad(x);
      if (session.signedIn) {
        PadCloud(session, c.engine, dataDir).remove(x.name).catchError((_) {}); // sem rede: o próximo sync resolve
      }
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
      for (final n in sets.keys) ('set:$n', '$n (por tom${c.padSync.pendingSets.contains(n) ? ', baixando...' : ''})'),
      // Conjunto que ainda não tem nenhum tom aqui, mas está baixando da nuvem.
      for (final n in c.padSync.pendingSets)
        if (!sets.containsKey(n)) ('set:$n', '$n (baixando da nuvem...)'),
      for (final x in pads) (x.path, x.name),
    ];
    layers.removeWhere((l) => !choices.any((ch) => ch.$1 == l));
    if (!player.defaulted && choices.isNotEmpty) {
      player.defaulted = true;
      if (layers.isEmpty) layers.add(choices.first.$1);
    }
    final playing = player.playing;
    // Tocando (ou gerando): trava tudo que muda o loop; só Parar e os volumes ficam livres.
    final locked = player.busy || player.songId != null;
    final err = player.error ?? note;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Section(
          'Click',
          Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            _Field('BPM', SizedBox(
              width: 90,
              child: TextField(key: const Key('pc-bpm'), enabled: !locked, controller: bpm, keyboardType: TextInputType.number),
            )),
            _Field('Compasso (X/X)', SizedBox(
              width: 90,
              child: TextField(key: const Key('pc-beats'), enabled: !locked, controller: timeSig, keyboardType: TextInputType.datetime),
            )),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Switch(key: const Key('pc-click-on'), value: withClick, onChanged: locked ? null : (v) => setState(() => withClick = v)),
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
            PopupMenuButton<String>(
              key: const Key('pc-layers'),
              enabled: choices.isNotEmpty && !locked,
              tooltip: 'Escolher os pads',
              onSelected: (v) => setState(() => layers.contains(v) ? layers.remove(v) : layers.add(v)),
              itemBuilder: (_) => [
                for (final ch in choices)
                  CheckedPopupMenuItem<String>(
                    key: Key('pc-layer-${ch.$1}'),
                    value: ch.$1,
                    checked: layers.contains(ch.$1),
                    child: Text(ch.$2),
                  ),
              ],
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(border: Border.all(color: PvColors.line), borderRadius: BorderRadius.circular(8)),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      choices.isEmpty
                          ? 'Nenhum pad carregado'
                          : layers.isEmpty
                              ? 'Escolher pads'
                              : [for (final ch in choices) if (layers.contains(ch.$1)) ch.$2].join(', '),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 12, runSpacing: 8, children: [
              OutlinedButton.icon(
                key: const Key('pc-upload'),
                style: _btn,
                onPressed: locked ? null : _upload,
                icon: const Icon(Icons.upload_file),
                label: const Text('Enviar pads'),
              ),
              for (final ch in choices)
                if (layers.contains(ch.$1))
                  TextButton.icon(
                    key: Key('pc-delete-${ch.$1}'),
                    style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    onPressed: locked ? null : () => _delete(ch.$1),
                    icon: const Icon(Icons.delete_outline),
                    label: Text('Apagar ${ch.$2}'),
                  ),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        _Section(
          'Tocar aqui',
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilledButton.icon(
              key: const Key('pc-play'),
              style: _btn,
              onPressed: locked ? null : _play,
              icon: const Icon(Icons.play_arrow),
              label: Text(player.busy ? 'Gerando...' : 'Tocar'),
            ),
            OutlinedButton.icon(
              key: const Key('pc-stop'),
              style: _btn,
              onPressed: playing || player.songId != null ? player.stop : null,
              icon: const Icon(Icons.stop),
              label: const Text('Parar'),
            ),
            FilledButton.icon(
              key: const Key('pc-new-track'),
              style: _btn,
              onPressed: locked || c.isPlaying ? null : _createTrack,
              icon: const Icon(Icons.library_add),
              label: const Text('Criar Track'),
            ),
          ]),
        ),
        if (err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(err, key: const Key('pc-note'))),
        const SizedBox(height: 12),
        const Text('No Palco, o botão Pad liga camadas de pad por cima da música, no tom dela.', style: TextStyle(color: PvColors.textDim)),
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
  final void Function(int key, bool minor)? onPick;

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
                onTap: onPick == null ? null : () => onPick!(k, rowMinor),
              ),
            ),
          ),
      ]);
}

class _PadButton extends StatelessWidget {
  const _PadButton({super.key, required this.text, required this.on, required this.onTap});
  final String text;
  final bool on;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 64,
        child: Material(
          color: on ? PvColors.accent : PvColors.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Center(
              child: Text(text,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: onTap == null && !on ? PvColors.textDim : (on ? Colors.black : PvColors.text))),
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
