// Spec 0017: aba "Pad e Click": click (BPM e compasso) e pad no tom, em loop, para tocar sem
// multitrack. Os pads do app são gerados; "Enviar pad" traz WAVs seus (até 60 s).
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/pad_click_player.dart';
import '../controller/show_controller.dart';
import '../model/pad_click.dart';
import 'theme.dart';

class PadClickScreen extends StatefulWidget {
  const PadClickScreen({super.key, required this.c, this.pickPad});
  final ShowController c;

  /// Para os testes: devolve o caminho do WAV a enviar.
  final Future<String?> Function()? pickPad;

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
  final bpm = TextEditingController(text: '72');
  String? padPath; // nulo = pad do app
  String? note;

  String get dataDir => widget.c.store.dir;

  @override
  void initState() {
    super.initState();
    widget.c.addListener(_tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.c.removeListener(_tick);
    bpm.dispose();
    super.dispose();
  }

  PadClickConfig? _config() {
    final v = double.tryParse(bpm.text.replaceAll(',', '.'));
    if (v == null) {
      setState(() => note = 'BPM inválido.');
      return null;
    }
    return PadClickConfig(keyIndex: key, minor: minor, bpm: v, beatsPerBar: beats, padFile: padPath);
  }

  Future<void> _play() async {
    final cfg = _config();
    if (cfg == null) return;
    setState(() => note = null);
    await player.start(cfg);
  }

  Future<void> _upload() async {
    try {
      final path = widget.pickPad != null
          ? await widget.pickPad!()
          : (await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Pad (WAV)', extensions: ['wav'])]))?.path;
      if (path == null) return;
      final pad = importUserPad(dataDir, path);
      setState(() {
        padPath = pad.path;
        note = 'Pad "${pad.name}" enviado.';
      });
    } on PadClickError catch (e) {
      setState(() => note = e.message);
    } catch (e) {
      setState(() => note = 'Não consegui enviar o pad: $e');
    }
  }

  void _delete(UserPad pad) {
    deleteUserPad(pad);
    setState(() {
      if (padPath == pad.path) padPath = null;
      note = 'Pad "${pad.name}" apagado.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final pads = listUserPads(dataDir);
    final selected = pads.where((x) => x.path == padPath).toList();
    final playing = player.playing;
    final err = player.error ?? note;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: ListView(
        children: [
          const Text('Pad e Click', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('Click no andamento e pad no tom, em loop, para tocar sem multitrack.',
              style: TextStyle(color: PvColors.textDim)),
          const SizedBox(height: 20),
          Wrap(spacing: 16, runSpacing: 16, crossAxisAlignment: WrapCrossAlignment.end, children: [
            _Field('Tom', DropdownButton<int>(
              key: const Key('pc-key'),
              value: key,
              items: [for (var i = 0; i < kKeys.length; i++) DropdownMenuItem(value: i, child: Text(kKeys[i]))],
              onChanged: (v) => setState(() => key = v ?? key),
            )),
            _Field('Modo', DropdownButton<bool>(
              key: const Key('pc-mode'),
              value: minor,
              items: const [
                DropdownMenuItem(value: false, child: Text('Maior')),
                DropdownMenuItem(value: true, child: Text('Menor')),
              ],
              onChanged: (v) => setState(() => minor = v ?? minor),
            )),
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
            _Field('Pad', DropdownButton<String?>(
              key: const Key('pc-pad'),
              value: selected.isEmpty ? null : padPath,
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('Pad do app')),
                for (final x in pads) DropdownMenuItem<String?>(value: x.path, child: Text(x.name)),
              ],
              onChanged: (v) => setState(() => padPath = v),
            )),
            OutlinedButton.icon(
              key: const Key('pc-upload'),
              onPressed: _upload,
              icon: const Icon(Icons.upload_file),
              label: const Text('Enviar pad'),
            ),
            if (selected.isNotEmpty)
              TextButton.icon(
                key: const Key('pc-delete'),
                onPressed: () => _delete(selected.first),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Apagar pad'),
              ),
          ]),
          const SizedBox(height: 24),
          Row(children: [
            SizedBox(
              width: 160,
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
              width: 120,
              height: 56,
              child: OutlinedButton.icon(
                key: const Key('pc-stop'),
                onPressed: playing ? player.stop : null,
                icon: const Icon(Icons.stop),
                label: const Text('Parar'),
              ),
            ),
          ]),
          if (err != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(err, key: const Key('pc-note'))),
          const SizedBox(height: 24),
          const Text(
            'O loop tem 8 compassos. Mudou o tom, o BPM ou o pad com ele tocando? Toque em Aplicar. '
            'No Palco, o botão Solo deixa só o click e o pad.',
            style: TextStyle(color: PvColors.textDim),
          ),
        ],
      ),
    );
  }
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
