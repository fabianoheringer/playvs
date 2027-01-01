// Guia sintética (spec 0020): cria ou refaz a guia falada pelas seções e escolhe qual guia toca.
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../controller/synth_guide_action.dart';
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/synth_guide.dart';
import '../platform/site_voice.dart';
import '../platform/system_voice.dart';
import '../storage/site_session.dart';
import 'site_dialog.dart' show SiteDeps;

class SyntheticGuideDeps {
  SyntheticGuideDeps({this.speak, this.listVoices, this.listen});

  /// Voz usada; nula = voz do sistema (testes põem uma falsa). Recebe o texto, a voz escolhida e se é animada.
  final Future<Float64List> Function(String text, String? voiceId, bool excited)? speak;

  /// Vozes pt-BR do aparelho; nula = as do sistema.
  final Future<List<SystemVoice>> Function()? listVoices;

  /// Fala no alto para testar a voz; nula = a do sistema.
  final Future<void> Function(String text, String? voiceId, bool excited)? listen;

  /// Última escolha nesta sessão do app.
  static String? lastVoiceId;
  static bool lastExcited = true;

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
  List<SystemVoice> voices = const [];
  String? voiceId = SyntheticGuideDeps.lastVoiceId;
  bool excited = SyntheticGuideDeps.lastExcited;
  String? error;
  List<String> warnings = const [];

  @override
  void initState() {
    super.initState();
    (widget.deps.listVoices ?? listSystemVoices)().then((v) {
      if (!mounted) return;
      setState(() {
        voices = v;
        if (voiceId != null && !v.any((x) => x.id == voiceId)) voiceId = null;
      });
    });
  }

  Future<void> _listen() async {
    SyntheticGuideDeps.lastVoiceId = voiceId;
    SyntheticGuideDeps.lastExcited = excited;
    try {
      await (widget.deps.listen ?? ((t, v, e) => listenSystemVoice(t, voiceId: v, excited: e)))('Refrão', voiceId, excited);
      if (mounted) setState(() => error = null);
    } on SynthGuideError catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _create() async {
    SyntheticGuideDeps.lastVoiceId = voiceId;
    SyntheticGuideDeps.lastExcited = excited;
    setState(() {
      busy = true;
      error = null;
      warnings = const [];
    });
    final tmp = p.join(Directory.systemTemp.path, 'playvs-voz');
    try {
      final v = voiceId, e = excited;
      FallbackVoice? fb;
      final SpeakFn speak;
      if (widget.deps.speak != null) {
        speak = (t) => widget.deps.speak!(t, v, e);
      } else {
        // Voz do site (Google) com internet e conta; senão a do aparelho.
        final session = SiteDeps.instance.session;
        Future<Float64List> device(String t) => speakWithSystemVoice(t, tmpDir: tmp, voiceId: v, excited: e);
        fb = FallbackVoice(
          site: session.signedIn
              ? (t) => speakViaSite(session, e ? '$t!' : t, tmpDir: tmp)
              : (t) async => throw SiteException('Entre na sua conta do site para usar a voz do Google.'),
          device: device,
        );
        speak = fb.speak;
      }
      final r = await createSyntheticGuide(widget.c, widget.song, widget.chart, speak);
      warnings = [if (fb?.fallbackReason != null) 'Usei a voz do aparelho: ${fb!.fallbackReason}', ...r.warnings];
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
              : 'Uma voz fala o nome de cada seção ($nSections) um compasso antes dela, com internet (voz do site) ou, sem ela, a voz do aparelho. A guia original fica na música; só uma das duas toca.'),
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
          const SizedBox(height: 12),
          if (voices.length > 1)
            DropdownButton<String?>(
              key: const Key('synth-guide-voice'),
              isExpanded: true,
              value: voiceId,
              items: [
                const DropdownMenuItem(value: null, child: Text('Voz padrão do aparelho')),
                for (final v in voices) DropdownMenuItem(value: v.id, child: Text(v.name)),
              ],
              onChanged: busy ? null : (v) => setState(() => voiceId = v),
            ),
          Row(children: [
            Expanded(
              child: SwitchListTile(
                key: const Key('synth-guide-excited'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Voz animada (mais aguda e rápida)'),
                value: excited,
                onChanged: busy ? null : (v) => setState(() => excited = v),
              ),
            ),
            TextButton.icon(
              key: const Key('synth-guide-listen'),
              onPressed: busy ? null : _listen,
              icon: const Icon(Icons.volume_up),
              label: const Text('Ouvir'),
            ),
          ]),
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
