// Guia sintética (spec 0020): cria ou refaz a guia falada pelas seções e escolhe qual guia toca.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../controller/synth_guide_action.dart';
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/synth_guide.dart';
import '../platform/system_voice.dart';

class SyntheticGuideDeps {
  SyntheticGuideDeps({this.speak});

  /// Voz usada; nula = voz do sistema (testes põem uma falsa).
  final SpeakFn? speak;

  static SyntheticGuideDeps instance = SyntheticGuideDeps();
}

Future<void> showSyntheticGuideDialog(BuildContext context, ShowController c, Song song, ChordChart chart,
    {SyntheticGuideDeps? deps}) {
  return showDialog<void>(
    context: context,
    builder: (_) => SyntheticGuideDialog(c: c, song: song, chart: chart, deps: deps ?? SyntheticGuideDeps.instance),
  );
}

class SyntheticGuideDialog extends StatefulWidget {
  const SyntheticGuideDialog({super.key, required this.c, required this.song, required this.chart, required this.deps});
  final ShowController c;
  final Song song;
  final ChordChart chart;
  final SyntheticGuideDeps deps;

  @override
  State<SyntheticGuideDialog> createState() => _SyntheticGuideDialogState();
}

class _SyntheticGuideDialogState extends State<SyntheticGuideDialog> {
  bool busy = false;
  String? error;
  List<String> warnings = const [];

  Future<void> _create() async {
    setState(() {
      busy = true;
      error = null;
      warnings = const [];
    });
    final tmp = p.join(Directory.systemTemp.path, 'playvs-voz');
    try {
      final speak = widget.deps.speak ?? (t) => speakWithSystemVoice(t, tmpDir: tmp);
      final r = await createSyntheticGuide(widget.c, widget.song, widget.chart, speak);
      warnings = r.warnings;
    } on SynthGuideError catch (e) {
      error = e.message;
    } catch (e) {
      error = 'Erro ao criar a guia sintética: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final has = hasSyntheticGuide(song);
    final stale = syntheticGuideStale(song, widget.chart);
    final hasOriginal = song.stems.any((s) => s.role == 'guide' && s.id != 'guia-sintetica');
    final nSections = planGuideCues(widget.chart).length;
    return AlertDialog(
      title: const Text('Guia sintética'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(nSections == 0
              ? 'A música não tem seções. Crie as seções na Montagem primeiro.'
              : 'Uma voz fala o nome de cada seção ($nSections) um compasso antes dela. A guia original fica na música; só uma das duas toca.'),
          const SizedBox(height: 12),
          if (has && stale)
            const Text('Desatualizada: as seções, o BPM ou o compasso mudaram depois de criar.',
                key: Key('synth-guide-stale'), style: TextStyle(color: Colors.orange)),
          if (has && hasOriginal)
            ListenableBuilder(
              listenable: widget.c,
              builder: (_, _) => SegmentedButton<bool>(
                key: const Key('synth-guide-choice'),
                segments: const [
                  ButtonSegment(value: false, label: Text('Guia original')),
                  ButtonSegment(value: true, label: Text('Guia sintética')),
                ],
                selected: {song.syntheticGuideActive},
                onSelectionChanged: (v) => widget.c.setSyntheticGuideActive(song, v.first),
              ),
            ),
          if (busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, key: const Key('synth-guide-error'), style: const TextStyle(color: Colors.redAccent))),
          for (final w in warnings) Padding(padding: const EdgeInsets.only(top: 6), child: Text(w, style: const TextStyle(fontSize: 12))),
        ]),
      ),
      actions: [
        TextButton(key: const Key('synth-guide-close'), onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Fechar')),
        FilledButton(
          key: const Key('synth-guide-create'),
          onPressed: busy || nSections == 0 || widget.c.isPlaying ? null : _create,
          child: Text(has ? 'Refazer' : 'Criar'),
        ),
      ],
    );
  }
}
