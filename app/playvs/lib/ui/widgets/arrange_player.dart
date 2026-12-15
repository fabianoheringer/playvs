// Player da Montagem (spec 0004, R20, R21, R23 e R29): toca e pausa a música atual, mostra a
// posição em milissegundos, a linha do tempo com a onda e a grade de compassos, volta e avança de
// compasso em compasso e marca seções onde a pessoa ouviu.
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../controller/show_controller.dart';
import '../../model/chord_chart.dart';
import '../theme.dart';
import 'arrange_timeline.dart';

/// "1:23.456"
String formatPrecise(double seconds) {
  final ms = (seconds * 1000).round().clamp(0, 1 << 40);
  final m = ms ~/ 60000;
  final s = (ms ~/ 1000) % 60;
  return '$m:${s.toString().padLeft(2, '0')}.${(ms % 1000).toString().padLeft(3, '0')}';
}

class ArrangePlayer extends StatefulWidget {
  const ArrangePlayer({
    super.key,
    required this.c,
    required this.chart,
    required this.onMark,
    required this.onSetStart,
    this.onUnmark,
    this.onSetEnd,
    this.onJump,
  });
  final ShowController c;

  /// Cifra em edição (rascunho) ou, sem ela, só o BPM, compasso e início detectados: dá a grade,
  /// o compasso atual e os passos de 1 compasso.
  final ChordChart? chart;

  /// "Marcar seção aqui", com o instante ouvido em segundos.
  final void Function(double seconds) onMark;

  /// "Tirar marca aqui": a seção que começa neste compasso volta a fazer parte da anterior.
  final void Function(double seconds)? onUnmark;

  /// "Início aqui": o 1º compasso começa no instante ouvido.
  final void Function(double seconds) onSetStart;

  /// "Fim da música aqui" com o instante ouvido; nulo = "Tirar o fim" (R37).
  final void Function(double? seconds)? onSetEnd;

  /// A música foi levada para [seconds] pela linha do tempo ou por ±1 compasso (R28).
  final void Function(double seconds)? onJump;

  @override
  State<ArrangePlayer> createState() => _ArrangePlayerState();
}

class _ArrangePlayerState extends State<ArrangePlayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));

  ShowController get c => widget.c;

  void _syncTicker() {
    if (c.isPlaying && !_ticker.isActive) _ticker.start();
    if (!c.isPlaying && _ticker.isActive) _ticker.stop();
  }

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(ArrangePlayer old) {
    super.didUpdateWidget(old);
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _seekBars(int n) {
    final chart = widget.chart;
    if (chart == null) return;
    // Vai para o começo do compasso: o atual (se já passou do começo) ou o vizinho.
    final pos = c.heardSeconds();
    var bar = (chart.secondsToBeat(pos) / chart.beatsPerBar).floor();
    if (n < 0 && pos - chart.barStartSeconds(bar) > 0.25) bar++;
    final target = chart.barStartSeconds(bar + n);
    _go(target < 0 ? 0 : target);
  }

  void _go(double seconds) {
    c.seekCurrent(seconds);
    widget.onJump?.call(seconds);
  }

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    final total = song?.seconds ?? 0;
    final open = c.isOpen;
    final pos = c.positionSeconds();
    final chart = widget.chart;
    if (song != null) c.ensureWaveform(song);
    final wave = song == null ? null : c.waveformOf(song);
    final waveErr = song == null ? null : c.waveformErrors[song.id];
    final waveNote = wave != null
        ? null
        : waveErr != null
        ? 'Sem forma de onda: $waveErr'
        : c.waveformLoadingId == song?.id
        ? 'Lendo a forma de onda...'
        : c.isPlaying
        ? 'A forma de onda aparece quando a música parar'
        : null;
    String where = '';
    if (chart != null) {
      final bar = (chart.secondsToBeat(c.heardSeconds()) / chart.beatsPerBar)
          .floor();
      final e = chart.entryAtBar(bar);
      final after = e >= 0
          ? ' · ${chart.sections[e].name}'
          : (chart.sections.isEmpty ? '' : ' · depois do fim da cifra');
      where = bar < 0 ? 'antes do 1º compasso' : 'compasso ${bar + 1}$after';
    }
    return Material(
      color: PvColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: PvColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ArrangeTimeline(
              // A linha do tempo mostra o arquivo todo; depois do fim marcado fica apagado (R37).
              totalSeconds: song?.fileSeconds ?? 0,
              endSeconds: song?.endFrame != null ? total : null,
              position: c.heardSeconds(),
              grid: chart,
              waveform: wave,
              waveformNote: waveNote,
              enabled: open && total > 0,
              onSeek: _go,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                // Controle de reprodução (R29): voltar 1 compasso, tocar, pausar, avançar 1 compasso.
                IconButton(
                  key: const Key('arrange-bar-back'),
                  tooltip: 'Voltar 1 compasso',
                  onPressed: open && chart != null ? () => _seekBars(-1) : null,
                  icon: const Icon(Icons.skip_previous),
                ),
                IconButton.filled(
                  key: const Key('arrange-play'),
                  tooltip: 'Tocar (espaço)',
                  onPressed: open && song != null && !c.isPlaying
                      ? c.play
                      : null,
                  icon: const Icon(Icons.play_arrow),
                ),
                const SizedBox(width: 4),
                IconButton.filled(
                  key: const Key('arrange-pause'),
                  tooltip: 'Pausar (espaço)',
                  onPressed: open && c.isPlaying ? c.stop : null,
                  icon: const Icon(Icons.pause),
                ),
                IconButton(
                  key: const Key('arrange-bar-forward'),
                  tooltip: 'Avançar 1 compasso',
                  onPressed: open && chart != null ? () => _seekBars(1) : null,
                  icon: const Icon(Icons.skip_next),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${formatPrecise(pos)} / ${formatPrecise(total)}',
                        key: const Key('arrange-time'),
                        style: const TextStyle(
                          fontSize: 17,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        open
                            ? where
                            : 'Abra a interface em Saídas para tocar aqui.',
                        key: const Key('arrange-where'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: PvColors.textDim),
                      ),
                    ],
                  ),
                ),
                if (widget.onSetEnd != null) ...[
                  Tooltip(
                    message: 'Fim da música aqui: o áudio depois não toca (nada é apagado)',
                    child: OutlinedButton.icon(
                      key: const Key('arrange-set-end'),
                      onPressed: open && song != null
                          ? () => widget.onSetEnd!(c.heardSeconds())
                          : null,
                      icon: const Icon(Icons.last_page),
                      label: const Text(
                        'Fim aqui',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                  if (song?.endFrame != null)
                    IconButton(
                      key: const Key('arrange-clear-end'),
                      tooltip: 'Tirar o fim (tocar até o fim dos arquivos)',
                      onPressed: () => widget.onSetEnd!(null),
                      icon: const Icon(Icons.undo),
                    ),
                  const SizedBox(width: 8),
                ],
                OutlinedButton(
                  key: const Key('arrange-set-start'),
                  onPressed: open && song != null
                      ? () => widget.onSetStart(c.heardSeconds())
                      : null,
                  child: const Text('1º compasso aqui'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('arrange-mark'),
                  onPressed: open && song != null
                      ? () => widget.onMark(c.heardSeconds())
                      : null,
                  icon: const Icon(Icons.flag),
                  label: const Text('Marcar seção aqui'),
                ),
                if (widget.onUnmark != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('arrange-unmark'),
                    onPressed: open && song != null ? () => widget.onUnmark!(c.heardSeconds()) : null,
                    icon: const Icon(Icons.flag_outlined),
                    label: const Text('Tirar marca aqui'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
