// Player da Montagem (spec 0004, R20 e R21): toca a música atual, mostra a posição em
// milissegundos, deixa arrastar para qualquer ponto e marca seções onde a pessoa ouviu.
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../controller/show_controller.dart';
import '../../model/chord_chart.dart';
import '../theme.dart';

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
  });
  final ShowController c;

  /// Cifra em edição (rascunho), para mostrar o compasso e andar de compasso em compasso.
  final ChordChart? chart;

  /// "Marcar seção aqui", com o instante ouvido em segundos.
  final void Function(double seconds) onMark;

  /// "Início aqui": o 1º compasso começa no instante ouvido.
  final void Function(double seconds) onSetStart;

  @override
  State<ArrangePlayer> createState() => _ArrangePlayerState();
}

class _ArrangePlayerState extends State<ArrangePlayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));
  double? _drag;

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

  void _seekBy(double delta) {
    final total = c.currentSong?.seconds ?? 0;
    c.seekCurrent((c.positionSeconds() + delta).clamp(0, total > 0 ? total : 0).toDouble());
  }

  void _seekBars(int n) {
    final chart = widget.chart;
    if (chart == null) return;
    // Vai para o começo do compasso: o atual (se já passou do começo) ou o vizinho.
    final pos = c.positionSeconds();
    var bar = (chart.secondsToBeat(pos) / chart.beatsPerBar).floor();
    if (n < 0 && pos - chart.barStartSeconds(bar) > 0.25) bar++;
    final target = chart.barStartSeconds(bar + n);
    c.seekCurrent(target < 0 ? 0 : target);
  }

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    final total = song?.seconds ?? 0;
    final open = c.isOpen;
    final pos = _drag ?? c.positionSeconds();
    final chart = widget.chart;
    String where = '';
    if (chart != null) {
      final bar = (chart.secondsToBeat(c.heardSeconds()) / chart.beatsPerBar).floor();
      final e = chart.entryAtBar(bar);
      where = bar < 0
          ? 'antes do 1º compasso'
          : 'compasso ${bar + 1}${e >= 0 ? ' · ${chart.sections[e].name}' : ' · depois do fim da cifra'}';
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
            Row(
              children: [
                IconButton.filled(
                  key: const Key('arrange-play'),
                  tooltip: c.isPlaying ? 'Pausar (espaço)' : 'Tocar daqui (espaço)',
                  onPressed: open && song != null ? c.togglePlayPause : null,
                  icon: Icon(c.isPlaying ? Icons.pause : Icons.play_arrow),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 190,
                  child: Text(
                    '${formatPrecise(pos)} / ${formatPrecise(total)}',
                    key: const Key('arrange-time'),
                    style: const TextStyle(fontSize: 17, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
                Expanded(
                  child: Slider(
                    key: const Key('arrange-seek'),
                    value: total > 0 ? pos.clamp(0, total).toDouble() : 0,
                    max: total > 0 ? total : 1,
                    onChanged: open && total > 0 ? (v) => setState(() => _drag = v) : null,
                    onChangeEnd: open && total > 0
                        ? (v) {
                            c.seekCurrent(v);
                            setState(() => _drag = null);
                          }
                        : null,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    open ? where : 'Abra a interface em Saídas para tocar aqui.',
                    key: const Key('arrange-where'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: PvColors.textDim),
                  ),
                ),
                _Small('-5 s', open ? () => _seekBy(-5) : null),
                _Small('-1 comp.', open && chart != null ? () => _seekBars(-1) : null),
                _Small('+1 comp.', open && chart != null ? () => _seekBars(1) : null),
                _Small('+5 s', open ? () => _seekBy(5) : null),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const Key('arrange-set-start'),
                  onPressed: open && song != null ? () => widget.onSetStart(c.heardSeconds()) : null,
                  child: const Text('1º compasso aqui'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('arrange-mark'),
                  onPressed: open && song != null ? () => widget.onMark(c.heardSeconds()) : null,
                  icon: const Icon(Icons.flag),
                  label: const Text('Marcar seção aqui'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Small extends StatelessWidget {
  const _Small(this.label, this.onTap);
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => TextButton(onPressed: onTap, child: Text(label));
}
