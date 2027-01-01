// Seções sugeridas pela stem guia (spec 0006): analisa a guia, reconhece o nome de cada fala e
// mostra a proposta para a pessoa revisar (nome, compasso, quais entram) antes de aplicar.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../engine/speech.dart';
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/guide_audio.dart';
import '../model/guide_sections.dart';
import '../model/mix.dart' show kSyntheticGuideId;
import '../model/speech_model.dart';
import 'theme.dart';

/// O que a análise usa de fora (arquivo, biblioteca, rede); os testes trocam.
class GuideAnalysisDeps {
  GuideAnalysisDeps({
    Future<Float32List> Function(String path)? loadAudio,
    String? Function()? speechProblem,
    String Function()? modelPath,
    bool Function(String path)? modelReady,
    Future<void> Function(String dest, void Function(int got, int total) onProgress)? download,
    SpeechRecognizer Function(String modelPath)? recognizer,
  })  : loadAudio = loadAudio ?? ((path) => Isolate.run(() => readGuideMono16k(path))),
        speechProblem = speechProblem ?? speechLibraryProblem,
        modelPath = modelPath ?? speechModelPath,
        modelReady = modelReady ?? looksLikeSpeechModel,
        download = download ?? ((dest, onProgress) => downloadSpeechModel(dest, onProgress: onProgress)),
        recognizer = recognizer ?? ((m) => WhisperRecognizer(m));

  final Future<Float32List> Function(String path) loadAudio;
  final String? Function() speechProblem;
  final String Function() modelPath;
  final bool Function(String path) modelReady;
  final Future<void> Function(String dest, void Function(int got, int total) onProgress) download;
  final SpeechRecognizer Function(String modelPath) recognizer;

  static GuideAnalysisDeps instance = GuideAnalysisDeps();
}

/// A stem guia da música, ou nula.
StemInfo? guideStemOf(Song song) {
  for (final s in song.stems) {
    if (s.role == 'guide' && s.id != kSyntheticGuideId) return s; // a sintética fala o que já está nas seções
  }
  return null;
}

/// Nomes comuns no menu do campo de nome.
const List<String> kCommonSectionNames = [
  'Intro', 'Verso 1', 'Verso 2', 'Verso 3', 'Pré-refrão', 'Refrão', 'Ponte', 'Instrumental', 'Solo',
  'Interlúdio', 'Final', 'Tag',
];

/// O que a pessoa aceitou: as seções e o início do 1º compasso (o da cifra, ou o da pré-contagem).
class GuideSuggestion {
  GuideSuggestion(this.rows, this.startSeconds);
  final List<SuggestedSection> rows;
  final double startSeconds;
}

/// Abre a análise; devolve o que aplicar, ou nulo se cancelou.
Future<GuideSuggestion?> showGuideSectionsDialog(BuildContext context, Song song, ChordChart chart,
    {GuideAnalysisDeps? deps}) {
  return showDialog<GuideSuggestion>(
    context: context,
    barrierDismissible: false,
    builder: (_) => GuideSectionsDialog(song: song, chart: chart, deps: deps ?? GuideAnalysisDeps.instance),
  );
}

class GuideSectionsDialog extends StatefulWidget {
  const GuideSectionsDialog({super.key, required this.song, required this.chart, required this.deps});
  final Song song;
  final ChordChart chart;
  final GuideAnalysisDeps deps;
  @override
  State<GuideSectionsDialog> createState() => _GuideSectionsDialogState();
}

class _GuideSectionsDialogState extends State<GuideSectionsDialog> {
  String status = 'Lendo a guia...';
  String? error;

  /// Aviso sem reconhecimento (biblioteca ou modelo faltando); a proposta vem sem nomes.
  String? namesNote;
  bool canDownload = false;
  double? progress;
  bool busy = true;
  Float32List? audio;
  List<GuideCue> cues = const [];
  List<SuggestedSection> rows = [];

  /// Pré-contagem achada na guia (R10) e se ela define o início do 1º compasso.
  CountIn? countIn;
  bool useCountIn = false;
  List<String?> _heard = const [];
  final Map<SuggestedSection, TextEditingController> _names = {};
  bool _disposed = false;

  GuideAnalysisDeps get deps => widget.deps;
  ChordChart get chart => widget.chart;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _disposed = true;
    for (final c in _names.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _set(VoidCallback f) {
    if (!_disposed && mounted) setState(f);
  }

  /// Início do 1º compasso em uso: o da pré-contagem, se marcado, ou o da cifra.
  double get startSeconds => useCountIn && countIn != null ? countIn!.firstBar : chart.startSeconds;

  void _propose(List<String?> heard) {
    _heard = heard;
    for (final c in _names.values) {
      c.dispose();
    }
    _names.clear();
    rows = suggestSections(cues, heard,
        bpm: chart.bpm,
        beatsPerBar: chart.beatsPerBar,
        startSeconds: startSeconds,
        countIn: countIn);
    for (final r in rows) {
      _names[r] = TextEditingController(text: r.name);
    }
  }

  Future<void> _run() async {
    final stem = guideStemOf(widget.song);
    if (stem == null) {
      _set(() {
        busy = false;
        error = 'Esta música não tem stem guia (arquivo com "guia" ou "guide" no nome).';
      });
      return;
    }
    try {
      var a = await deps.loadAudio(p.join(widget.song.folder, stem.file));
      // Só até o fim marcado na Montagem; a guia que sobra depois não conta.
      final limit = (widget.song.seconds * kGuideRate).floor();
      if (a.length > limit) a = Float32List.sublistView(a, 0, limit);
      audio = a;
      cues = detectCues(a);
      countIn = detectCountIn(a, bpm: chart.bpm);
      useCountIn = countIn != null && (countIn!.firstBar - chart.startSeconds).abs() > 0.02;
    } catch (e) {
      _set(() {
        busy = false;
        error = 'Não consegui ler a guia: $e';
      });
      return;
    }
    if (cues.isEmpty) {
      _set(() {
        busy = false;
        error = 'Não achei nenhuma fala na guia.';
      });
      return;
    }
    await _recognize();
  }

  Future<void> _recognize() async {
    final problem = deps.speechProblem();
    final model = deps.modelPath();
    if (problem != null || !deps.modelReady(model)) {
      _set(() {
        _propose([for (final _ in cues) null]);
        busy = false;
        progress = null;
        canDownload = problem == null;
        namesNote = problem ??
            'Para reconhecer os nomes falados, baixe o modelo de fala (uns 57 MB, uma vez só). '
                'Sem ele, as seções vêm sem nome.';
      });
      return;
    }
    _set(() {
      busy = true;
      namesNote = null;
      status = 'Reconhecendo ${cues.length} falas...';
      progress = 0;
    });
    try {
      final clips = [for (final c in cues) cueAudio(audio!, c)];
      final heard = await deps.recognizer(model).transcribe(clips, onProgress: (done) {
        _set(() {
          progress = done / cues.length;
          status = 'Reconhecendo as falas: $done de ${cues.length}';
        });
      });
      _set(() {
        _propose(heard);
        busy = false;
        progress = null;
      });
    } catch (e) {
      _set(() {
        _propose([for (final _ in cues) null]);
        busy = false;
        progress = null;
        namesNote = 'O reconhecimento falhou ($e); as seções vêm sem nome.';
      });
    }
  }

  Future<void> _download() async {
    final dest = deps.modelPath();
    _set(() {
      busy = true;
      canDownload = false;
      status = 'Baixando o modelo de fala...';
      progress = 0;
    });
    try {
      await deps.download(dest, (got, total) {
        _set(() {
          progress = total > 0 ? got / total : null;
          status = 'Baixando o modelo de fala: ${(got / 1048576).toStringAsFixed(1)} MB'
              '${total > 0 ? ' de ${(total / 1048576).toStringAsFixed(1)} MB' : ''}';
        });
      });
    } catch (e) {
      _set(() {
        busy = false;
        progress = null;
        canDownload = true;
        namesNote = 'O download falhou: $e. Confira a internet e tente de novo.';
      });
      return;
    }
    await _recognize();
  }

  String _clock(double s) {
    final m = s ~/ 60;
    final r = s - m * 60;
    return '$m:${r.toStringAsFixed(1).padLeft(4, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final barSeconds = chart.beatsPerBar * chart.secondsPerBeat; // do BPM inicial: é só o texto de ajuda
    return AlertDialog(
      title: const Text('Sugerir seções pela guia'),
      content: SizedBox(
        width: 760,
        height: 460,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'Usa o BPM (${chart.bpm.toStringAsFixed(chart.bpm == chart.bpm.roundToDouble() ? 0 : 2)}), o compasso (${chart.beatsPerBar}/${chart.beatUnit}) '
            'e o início (${chart.startSeconds} s) da cifra. A seção começa no compasso seguinte à fala.',
            style: const TextStyle(color: PvColors.textDim),
          ),
          if (countIn != null)
            CheckboxListTile(
              key: const Key('guide-countin'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: useCountIn,
              onChanged: busy
                  ? null
                  : (v) => _set(() {
                        useCountIn = v ?? false;
                        if (rows.isNotEmpty) _propose(_heard);
                      }),
              title: Text(
                'Pré-contagem de ${countIn!.words} tempos na guia (${_clock(countIn!.start)}): '
                '1º compasso em ${countIn!.firstBar.toStringAsFixed(3)} s',
                key: const Key('guide-countin-text'),
              ),
              subtitle: Text('Marcado, o início da cifra muda de ${chart.startSeconds} s para esse valor.',
                  style: const TextStyle(color: PvColors.textDim)),
            ),
          const SizedBox(height: 8),
          if (error != null)
            Text(error!, key: const Key('guide-error'), style: const TextStyle(color: PvColors.error)),
          if (busy) ...[
            Text(status, key: const Key('guide-status')),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress),
          ],
          if (namesNote != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(
                    child: Text(namesNote!,
                        key: const Key('guide-names-note'), style: const TextStyle(color: PvColors.warning))),
                if (canDownload)
                  FilledButton.icon(
                    key: const Key('guide-download'),
                    onPressed: _download,
                    icon: const Icon(Icons.download),
                    label: const Text('Baixar modelo'),
                  ),
              ]),
            ),
          if (!busy && rows.isNotEmpty)
            Expanded(
              child: ListView(children: [
                for (var i = 0; i < rows.length; i++) _row(i, barSeconds),
              ]),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          key: const Key('guide-apply'),
          onPressed: busy || rows.where((r) => r.include).isEmpty
              ? null
              : () {
                  for (final r in rows) {
                    r.name = _names[r]!.text.trim();
                  }
                  Navigator.pop(context, GuideSuggestion(rows, startSeconds));
                },
          child: const Text('Aplicar à cifra'),
        ),
      ],
    );
  }

  Widget _row(int i, double barSeconds) {
    final r = rows[i];
    final at = startSeconds + r.startBar * barSeconds;
    return Padding(
      key: Key('guide-row-$i'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Checkbox(
          key: Key('guide-include-$i'),
          value: r.include,
          onChanged: (v) => _set(() => r.include = v ?? false),
        ),
        SizedBox(
          width: 190,
          child: Row(children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Um compasso antes',
              onPressed: r.startBar > 0 ? () => _set(() => r.startBar--) : null,
              icon: const Icon(Icons.remove, size: 18),
            ),
            Text('comp. ${r.startBar + 1}', key: Key('guide-bar-$i')),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Um compasso depois',
              onPressed: () => _set(() => r.startBar++),
              icon: const Icon(Icons.add, size: 18),
            ),
          ]),
        ),
        SizedBox(width: 64, child: Text(_clock(at), style: const TextStyle(color: PvColors.textDim))),
        SizedBox(
          width: 170,
          child: Text(
            r.cue == null ? '(antes da primeira fala)' : (r.heard == null ? 'fala em ${_clock(r.cue!.start)}' : '"${r.heard}"'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: PvColors.textDim, fontStyle: FontStyle.italic),
          ),
        ),
        Expanded(
          child: TextField(
            key: Key('guide-name-$i'),
            controller: _names[r],
            decoration: InputDecoration(
              isDense: true,
              suffixIcon: PopupMenuButton<String>(
                tooltip: 'Nomes comuns',
                icon: const Icon(Icons.arrow_drop_down),
                onSelected: (v) => _set(() => _names[r]!.text = v),
                itemBuilder: (_) => [for (final n in kCommonSectionNames) PopupMenuItem(value: n, child: Text(n))],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
