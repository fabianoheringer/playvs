// Guia sintética (spec 0020): escolhe a voz do Google, ouve nomes de seção, cria ou refaz a guia falada
// e escolhe qual guia toca.
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../controller/synth_guide_action.dart';
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/pad_click.dart' show wavFloat32;
import '../model/synth_guide.dart';
import '../platform/site_voice.dart';
import '../platform/system_voice.dart' show playWavFile, speakWithSystemVoice;
import '../storage/site_session.dart';
import 'site_dialog.dart' show SiteDeps;

/// Voz única da guia sintética: Aoede, do Google (Chirp 3 HD, pt-BR), escolhida pelo Fabiano em 01/01/2027.
const String kGuideVoice = 'pt-BR-Chirp3-HD-Aoede';
const String kGuideVoiceName = 'Aoede';

/// Nomes de seção para pré-escuta.
const List<String> kPreviewNames = ['Refrão', 'Verso 1', 'Ponte'];

class SyntheticGuideDeps {
  SyntheticGuideDeps({this.speak, this.speakSite, this.play, this.signedIn});

  /// Voz do aparelho/teste usada na geração; nula = a do app (site e, se preciso, o aparelho).
  final Future<Float64List> Function(String text)? speak;

  /// Voz do site (Google); nula = `/api/voz` pela conta do site.
  final Future<Float64List> Function(String text)? speakSite;

  /// Toca um WAV; nula = o do aparelho.
  final Future<void> Function(String path)? play;

  /// Há conta do site aberta? Nulo = pergunta à sessão.
  final bool Function()? signedIn;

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

  /// Qual voz falou por último: "Google (Aoede)" ou o aviso de que saiu a do aparelho.
  String? voiceStatus;
  bool voiceStatusIsError = false;
  List<String> warnings = const [];

  bool get _signedIn => widget.deps.signedIn?.call() ?? SiteDeps.instance.session.signedIn;
  String get _tmp => p.join(Directory.systemTemp.path, 'playvs-voz');

  Future<Float64List> _google(String text, {double? rate}) => (widget.deps.speakSite ??
      (t) => speakViaSite(SiteDeps.instance.session, t, tmpDir: _tmp, voice: kGuideVoice, rate: rate ?? 1.1))(text);

  @override
  void initState() {
    super.initState();
    // BPM e compasso dos dados da música mandam: sem isso a assinatura de "desatualizada" usaria os da cifra.
    widget.c.unifyTiming(widget.song, widget.chart);
  }

  /// Ouve [name] na voz do Google escolhida. Mostra o motivo se o site não respondeu, sem cair na voz do
  /// Windows em silêncio: a pré-escuta é justamente para saber com qual voz a guia vai sair.
  Future<void> _preview(String name) async {
    if (!_signedIn) {
      setState(() {
        voiceStatus = 'Entre na conta do site (Configurações) para ouvir as vozes do Google. Sem ela a guia sai com a voz do aparelho.';
        voiceStatusIsError = true;
      });
      return;
    }
    setState(() {
      busy = true;
      voiceStatus = 'Pedindo "$name" ao Google...';
      voiceStatusIsError = false;
    });
    try {
      final x = await _google('$name!');
      final dir = Directory(_tmp)..createSync(recursive: true);
      final f = File(p.join(dir.path, 'previa.wav'))
        ..writeAsBytesSync(wavFloat32(Float32List.fromList([for (final v in x) v])), flush: true);
      await (widget.deps.play ?? playWavFile)(f.path);
      voiceStatus = 'Voz do Google ($kGuideVoiceName) falando "$name".';
      voiceStatusIsError = false;
    } on SiteException catch (e) {
      voiceStatus = 'O site não deu a voz do Google: ${e.message} Nesse caso a guia sai com a voz do aparelho.';
      voiceStatusIsError = true;
    } on SynthGuideError catch (e) {
      voiceStatus = 'Não consegui tocar a fala: ${e.message}';
      voiceStatusIsError = true;
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _create() async {
    setState(() {
      busy = true;
      error = null;
      warnings = const [];
    });
    try {
      FallbackVoice? fb;
      final SpeakFn speak;
      SpeakFn? speakCount;
      if (widget.deps.speak != null) {
        speak = widget.deps.speak!;
      } else {
        // Voz do Google pelo site com internet e conta; senão a do aparelho.
        Future<Float64List> device(String t) => speakWithSystemVoice(t, tmpDir: _tmp);
        fb = FallbackVoice(
          site: _signedIn
              ? (t) => _google('$t!')
              : (t) async => throw SiteException('Entre na sua conta do site para usar a voz do Google.'),
          siteCount: _signedIn ? (t) => _google(t, rate: kCountSpeechRate) : null,
          device: device,
        );
        speak = fb.speak;
        speakCount = fb.speakCount;
      }
      final r = await createSyntheticGuide(widget.c, widget.song, widget.chart, speak, speakCount: speakCount);
      final fell = fb?.fallbackReason;
      voiceStatus = fell == null ? 'Guia criada com a voz do Google ($kGuideVoiceName).' : 'Guia criada com a voz do aparelho: $fell';
      voiceStatusIsError = fell != null;
      warnings = r.warnings;
    } on SynthGuideError catch (e) {
      error = e.message;
    } on FileSystemException {
      error = 'Não consegui gravar a guia sintética (disco cheio ou arquivo em uso). A guia que já existe continua como estava.';
    } catch (e) {
      error = 'Não consegui criar a guia sintética (${e.runtimeType}). Tente de novo.';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final has = hasSyntheticGuide(song);
    final stale = syntheticGuideStale(song, widget.chart);
    final hasOriginal = song.stems.any((s) => s.role == 'guide' && s.id != 'guia-sintetica');
    final nSections = widget.chart.timeline().sections.length;
    return AlertDialog(
      title: const Text('Guia sintética'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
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
            const SizedBox(height: 12),
            const Text('Voz: Aoede, do Google (precisa de internet e da conta do site)', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('Ouvir:'),
              for (final n in kPreviewNames)
                ActionChip(
                  key: Key('synth-guide-preview-$n'),
                  avatar: const Icon(Icons.volume_up, size: 18),
                  label: Text(n),
                  onPressed: busy ? null : () => _preview(n),
                ),
            ]),
            if (voiceStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(voiceStatus!,
                    key: const Key('synth-guide-voice-status'),
                    style: TextStyle(color: voiceStatusIsError ? Colors.orange : Colors.greenAccent, fontSize: 13)),
              ),
            if (busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, key: const Key('synth-guide-error'), style: const TextStyle(color: Colors.redAccent)),
              ),
            for (final w in warnings) Padding(padding: const EdgeInsets.only(top: 6), child: Text(w, style: const TextStyle(fontSize: 12))),
          ]),
        ),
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
