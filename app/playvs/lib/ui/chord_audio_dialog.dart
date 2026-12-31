// Acordes pelo áudio (spec 0008): analisa as stems com a música parada, mostra os acordes
// propostos por seção com os compassos incertos marcados e devolve a cifra com eles aplicados
// (só no rascunho, até salvar). Pesos do BTC baixados uma vez (R13).
import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../model/app_data.dart';
import '../model/chord_audio.dart';
import '../model/chord_chart.dart';
import '../model/chord_model.dart';
import '../model/chord_suggest.dart';
import '../model/chord_weights.dart';
import 'theme.dart';

/// Mensagem do isolate de análise: progresso, resultado ou erro.
typedef _Msg = (String kind, Object? a, Object? b);

/// O que o diálogo usa de fora (análise, pesos, rede); os testes trocam.
class ChordAudioDeps {
  ChordAudioDeps({
    String Function()? weightsPath,
    bool Function(String path)? weightsReady,
    Future<void> Function(String dest, void Function(int got, int total) onProgress)? download,
    Future<ChordFrames> Function(ChordStems stems, String weights, ChordProgress onProgress, Completer<void> cancel)?
        analyze,
  })  : weightsPath = weightsPath ?? chordWeightsPath,
        weightsReady = weightsReady ?? chordWeightsReady,
        download = download ?? ((dest, onProgress) => downloadChordWeights(dest, onProgress: onProgress)),
        analyze = analyze ?? _analyzeInIsolate;

  final String Function() weightsPath;
  final bool Function(String path) weightsReady;
  final Future<void> Function(String dest, void Function(int got, int total) onProgress) download;
  final Future<ChordFrames> Function(
      ChordStems stems, String weights, ChordProgress onProgress, Completer<void> cancel) analyze;

  static ChordAudioDeps instance = ChordAudioDeps();
}

class ChordAnalysisCancelled implements Exception {
  @override
  String toString() => 'cancelada';
}

/// Entrada do isolate de análise: no nível de cima do arquivo, para não levar junto o contexto
/// da tela.
void chordAnalysisIsolateMain((SendPort, ChordStems, String) args) {
  final (send, st, w) = args;
  try {
    final model = ChordModel.loadFile(w);
    final fr = analyzeChordAudio(st, model, onProgress: (s, f) => send.send(('p', s, f)));
    send.send(('ok', fr, null));
  } on Object catch (e) {
    send.send(('err', '$e', null));
  }
}

Future<ChordFrames> _analyzeInIsolate(
    ChordStems stems, String weights, ChordProgress onProgress, Completer<void> cancel) async {
  final port = ReceivePort();
  final done = Completer<ChordFrames>();
  port.listen((m) {
    if (m == null) {
      // O isolate saiu sem resposta (ex.: faltou memória).
      if (!done.isCompleted) done.completeError(ChordAudioError('a análise parou sem resposta'));
      return;
    }
    if (m is List) {
      // Erro não tratado no isolate: [mensagem, pilha].
      if (!done.isCompleted) done.completeError(ChordAudioError('${m.first}'));
      return;
    }
    final (kind, a, b) = m as _Msg;
    if (kind == 'p') {
      if (!done.isCompleted) onProgress(a as String, b as double);
    } else if (kind == 'ok') {
      if (!done.isCompleted) done.complete(a as ChordFrames);
    } else {
      if (!done.isCompleted) done.completeError(ChordAudioError(a as String));
    }
  });
  final iso = await Isolate.spawn<(SendPort, ChordStems, String)>(
    chordAnalysisIsolateMain,
    (port.sendPort, stems, weights),
    onExit: port.sendPort,
    onError: port.sendPort,
  );
  unawaited(cancel.future.then((_) {
    iso.kill(priority: Isolate.immediate);
    if (!done.isCompleted) done.completeError(ChordAnalysisCancelled());
  }));
  try {
    return await done.future;
  } finally {
    port.close();
  }
}

/// Só a seção [entry] da cifra, na primeira vez que toca, como seção própria (sem "destoa"): o
/// botão da seção troca os acordes dela, mesmo que já tivesse algum.
ChordProposal _onlyThisSection(ChordProposal pr, int entry) {
  final mine = pr.sections.where((s) => s.entryIndex == entry).toList();
  final first = mine.isEmpty ? <ProposedSection>[] : [mine.first];
  for (final x in first) {
    x.distinct = false;
  }
  return ChordProposal(grid: pr.grid, key: pr.key, warnings: pr.warnings, sections: first);
}

/// A grade que a análise usa: a da cifra, ou a do click detectado (R3). Nula, com o motivo.
(ChordGrid?, String?) chordGridFor(Song song, ChordChart? chart) {
  if (chart != null) {
    return (ChordGrid(
          bpm: chart.bpm,
          beatsPerBar: chart.beatsPerBar,
          startSeconds: chart.startSeconds,
          tempoChanges: chart.tempoChanges), null);
  }
  final a = song.analysis;
  if (a?.bpm != null && a!.bpmSource == 'click' && a.startSeconds != null) {
    return (ChordGrid(bpm: a.bpm!, beatsPerBar: a.beatsPerBar ?? 4, startSeconds: a.startSeconds!), null);
  }
  return (null, 'Comece a cifra (com o BPM) antes');
}

/// Por que o botão fica desligado, ou nulo se pode analisar.
String? chordAudioProblem(Song song, ChordChart? chart, {required bool playing}) {
  if (playing) return 'Pare a música para analisar';
  if (chordStemsOf(song).isEmpty) return 'Esta música não tem stem de harmonia';
  return chordGridFor(song, chart).$2;
}

Future<ChordChart?> showChordAudioDialog(
  BuildContext context,
  Song song,
  ChordChart? chart, {
  required ValueListenable<bool> playing,
  Future<void> Function(double seconds)? onListen,
  ChordAudioDeps? deps,
  int? onlySection,
}) {
  return showDialog<ChordChart>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChordAudioDialog(
      song: song,
      chart: chart,
      playing: playing,
      onListen: onListen,
      onlySection: onlySection,
      deps: deps ?? ChordAudioDeps.instance,
    ),
  );
}

class ChordAudioDialog extends StatefulWidget {
  const ChordAudioDialog({
    super.key,
    required this.song,
    required this.chart,
    required this.playing,
    required this.deps,
    this.onListen,
    this.onlySection,
  });
  final Song song;
  final ChordChart? chart;
  final ValueListenable<bool> playing;
  final ChordAudioDeps deps;
  final Future<void> Function(double seconds)? onListen;

  /// Índice da seção da cifra a detectar (botão da seção); nulo analisa a música toda.
  final int? onlySection;
  @override
  State<ChordAudioDialog> createState() => _ChordAudioDialogState();
}

class _ChordAudioDialogState extends State<ChordAudioDialog> {
  String status = 'Preparando...';
  String? error;
  String? note;
  bool needWeights = false;
  bool busy = true;
  double? progress;
  ChordProposal? proposal;
  bool replaceAll = false;
  Completer<void>? _cancel;
  bool _disposed = false;

  ChordAudioDeps get deps => widget.deps;

  @override
  void initState() {
    super.initState();
    widget.playing.addListener(_onPlaying);
    unawaited(_start());
  }

  @override
  void dispose() {
    _disposed = true;
    widget.playing.removeListener(_onPlaying);
    _stop();
    super.dispose();
  }

  void _set(VoidCallback f) {
    if (!_disposed && mounted) setState(f);
  }

  void _stop() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Começar a tocar durante a análise cancela; com a proposta pronta, não (R1).
  void _onPlaying() {
    if (widget.playing.value && busy && _cancel != null) {
      _stop();
      _set(() {
        busy = false;
        progress = null;
        error = 'A música começou a tocar: análise cancelada. Pare a música e tente de novo.';
      });
    }
  }

  Future<void> _start() async {
    final path = deps.weightsPath();
    if (!deps.weightsReady(path)) {
      _set(() {
        busy = false;
        needWeights = true;
        note = 'Para reconhecer os acordes, baixe o modelo (uns 12 MB, uma vez só). Depois, nada usa a internet.';
      });
      return;
    }
    await _analyze(path);
  }

  Future<void> _download() async {
    final dest = deps.weightsPath();
    _set(() {
      busy = true;
      needWeights = false;
      note = null;
      status = 'Baixando o modelo de acordes...';
      progress = 0;
    });
    try {
      await deps.download(dest, (got, total) {
        _set(() {
          progress = total > 0 ? got / total : null;
          status = 'Baixando o modelo: ${(got / 1048576).toStringAsFixed(1)} MB'
              '${total > 0 ? ' de ${(total / 1048576).toStringAsFixed(1)} MB' : ''}';
        });
      });
    } on Object catch (e) {
      _set(() {
        busy = false;
        progress = null;
        needWeights = true;
        note = 'O download falhou: $e. Confira a internet e tente de novo.';
      });
      return;
    }
    if (!deps.weightsReady(dest)) {
      _set(() {
        busy = false;
        needWeights = true;
        note = 'O arquivo baixado não confere; tente de novo.';
      });
      return;
    }
    await _analyze(dest);
  }

  Future<void> _analyze(String weights) async {
    final (grid, why) = chordGridFor(widget.song, widget.chart);
    final stems = chordStemsOf(widget.song);
    if (grid == null || stems.isEmpty) {
      _set(() {
        busy = false;
        error = why ?? 'Esta música não tem stem de harmonia';
      });
      return;
    }
    if (widget.playing.value) {
      _set(() {
        busy = false;
        error = 'Pare a música para analisar';
      });
      return;
    }
    if (_disposed) return; // fechou durante o download
    final cancel = _cancel = Completer<void>();
    _set(() {
      busy = true;
      status = 'Lendo as stems...';
      progress = 0;
    });
    try {
      final fr = await deps.analyze(stems, weights, (s, f) {
        _set(() {
          status = s;
          progress = f;
        });
      }, cancel);
      final key = widget.chart?.key ?? widget.song.analysis?.key;
      var pr = suggestChords(fr, grid, chart: widget.chart, key: key);
      if (widget.onlySection != null) pr = _onlyThisSection(pr, widget.onlySection!);
      _set(() {
        proposal = pr;
        busy = false;
        progress = null;
        final warn = [
          if (stems.usedVocals) 'Só havia vozes de harmonia, e elas entraram na análise.',
          if (widget.song.analysis?.tempoVaries == true) 'O click muda de andamento: a grade pode escorregar.',
          ...pr.warnings,
        ];
        note = warn.isEmpty ? null : warn.join(' ');
      });
    } on ChordAnalysisCancelled {
      // _onPlaying ou Cancelar já disseram o motivo
    } on Object catch (e) {
      _set(() {
        busy = false;
        progress = null;
        error = 'Não consegui analisar: $e';
      });
    } finally {
      _cancel = null;
    }
  }

  double _barStart(ProposedSection s, int i) {
    final g = proposal!.grid;
    return g.beatTime((s.startBar + i) * g.beatsPerBar);
  }

  @override
  Widget build(BuildContext context) {
    final pr = proposal;
    return AlertDialog(
      title: Text(widget.onlySection == null ? 'Acordes pelo áudio' : 'Acordes pelo áudio: esta seção'),
      content: SizedBox(
        width: 820,
        height: 480,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text(
            'Sugestão para corrigir: o modelo ouve as stems de harmonia (sem bateria, click, guia e vozes) e o baixo dá as '
            'inversões. Clique num compasso para ouvir. Compassos com "?" são incertos.',
            style: TextStyle(color: PvColors.textDim),
          ),
          const SizedBox(height: 8),
          if (error != null) Text(error!, key: const Key('chords-error'), style: const TextStyle(color: PvColors.error)),
          if (busy) ...[
            Text(status, key: const Key('chords-status')),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress),
          ],
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(child: Text(note!, key: const Key('chords-note'), style: const TextStyle(color: PvColors.warning))),
                if (needWeights)
                  FilledButton.icon(
                    key: const Key('chords-download'),
                    onPressed: _download,
                    icon: const Icon(Icons.download),
                    label: const Text('Baixar modelo'),
                  ),
              ]),
            ),
          if (!busy && pr != null) ...[
            Text(
              '${pr.totalBars} compassos, ${pr.uncertainBars} incertos.',
              key: const Key('chords-summary'),
            ),
            if (widget.chart != null && widget.onlySection == null)
              CheckboxListTile(
                key: const Key('chords-replace'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: replaceAll,
                onChanged: (v) => _set(() => replaceAll = v ?? false),
                title: const Text('Substituir os acordes já escritos'),
                subtitle: const Text('Desmarcado, só as seções vazias recebem acordes.',
                    style: TextStyle(color: PvColors.textDim)),
              ),
            Expanded(
              child: ListView(children: [
                for (var i = 0; i < pr.sections.length; i++) _section(i, pr.sections[i]),
              ]),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(
          key: const Key('chords-cancel'),
          onPressed: () {
            _stop();
            Navigator.pop(context);
          },
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const Key('chords-apply'),
          onPressed: busy || pr == null
              ? null
              : () {
                  try {
                    Navigator.pop(context, applyChordProposal(widget.chart, pr, replaceAll: replaceAll || widget.onlySection != null));
                  } on ChordChartError catch (e) {
                    _set(() => error = 'A cifra aberta tem um erro e não recebeu os acordes: $e');
                  }
                },
          child: const Text('Aplicar à cifra'),
        ),
      ],
    );
  }

  Widget _section(int i, ProposedSection s) {
    return Padding(
      key: Key('chords-section-$i'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          s.distinct ? '${s.name}  (destoa das outras de mesmo nome)' : s.name,
          style: TextStyle(fontWeight: FontWeight.w700, color: s.distinct ? PvColors.warning : null),
        ),
        const SizedBox(height: 2),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (var b = 0; b < s.bars.length; b++)
            Tooltip(
              message: 'Compasso ${s.startBar + b + 1}: confiança ${(s.bars[b].confidence * 100).round()}%',
              child: InkWell(
                key: Key('chords-bar-$i-$b'),
                onTap: widget.onListen == null ? null : () => widget.onListen!(_barStart(s, b)),
                child: Container(
                  width: 92,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: s.bars[b].uncertain ? PvColors.warning.withValues(alpha: 0.18) : PvColors.surface,
                    border: Border.all(color: PvColors.line),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${s.bars[b].format()}${s.bars[b].uncertain ? ' ?' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}
