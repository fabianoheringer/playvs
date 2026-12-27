// Tela Mixer (spec 0003, tela 2; spec 0004, R9, R15, R34 e R35): ganho de entrada, fader, mudo, solo e medidor por stem,
// agrupados por bus, e o medidor da saída de cada bus. A mix é da música atual e fica salva com ela.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../engine/engine.dart';
import '../model/app_data.dart';
import '../model/mix.dart';
import 'theme.dart';
import 'widgets/gain_knob.dart';
import 'widgets/level_meter.dart';

/// Intervalo de leitura dos medidores (a ponte atualiza o cache a cada 50 ms).
const Duration kMeterPeriod = Duration(milliseconds: 50);

class MixerScreen extends StatelessWidget {
  const MixerScreen({super.key, required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    if (song == null) {
      return const Center(child: Text('Escolha uma música na setlist.', style: TextStyle(fontSize: 20)));
    }
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text('Mix de "${song.title}"',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          ),
          const Text('Travar mix no show', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Switch(key: const Key('mix-lock'), value: c.mixLocked, onChanged: c.setMixLocked),
        ]),
        const SizedBox(height: 8),
        Expanded(child: MixerBoard(c: c, song: song)),
      ]),
    );
  }
}

/// As faixas da música (grupos Click e guia e Banda, com o medidor de saída de cada bus). Na tela
/// Mixer mostra tudo; [compact] (Palco) tira o ganho de entrada para caber embaixo da linha do
/// tempo.
class MixerBoard extends StatelessWidget {
  const MixerBoard({super.key, required this.c, required this.song, this.compact = false, this.clickExtras, this.bandExtras});
  final ShowController c;

  /// Botões ao lado do título de cada grupo (o Palco põe aí os mudos rápidos).
  final Widget? clickExtras;
  final Widget? bandExtras;
  final Song song;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final click = [for (final s in song.stems) if (s.isClickBus) s];
    final band = [for (final s in song.stems) if (!s.isClickBus) s];
    return _Meters(
            c: c,
            song: song,
            builder: (levels, clipped, resetClip) => _StripScroller(compact: compact, children: [
              if (click.isNotEmpty)
                _Group(
                  title: 'Click e guia',
                  extras: clickExtras,
                  color: PvColors.click,
                  stems: click,
                  song: song,
                  c: c,
                  compact: compact,
                  levels: levels.stems,
                  bus: _BusStrip(
                    compact: compact,
                    key: const Key('meter-bus-click'),
                    level: levels.bus.isNotEmpty ? levels.bus[0] : Level.silent,
                    clipped: clipped[0],
                    onReset: () => resetClip(0),
                  ),
                ),
              if (band.isNotEmpty)
                _Group(
                  title: 'Banda',
                  extras: bandExtras,
                  color: PvColors.chordNext,
                  stems: band,
                  song: song,
                  c: c,
                  compact: compact,
                  levels: levels.stems,
                  bus: _BusStrip(
                    compact: compact,
                    key: const Key('meter-bus-band'),
                    level: levels.bus.length > 1 ? levels.bus[1] : Level.silent,
                    clipped: clipped[1],
                    onReset: () => resetClip(1),
                  ),
                ),
            ]),
          );
  }
}

/// Faixas lado a lado com barra de rolagem sempre visível (spec 0004, R36): arrastar a barra ou
/// girar a roda do mouse (fora de um knob) anda para os lados quando os stems não cabem.
class _StripScroller extends StatefulWidget {
  const _StripScroller({required this.children, this.compact = false});
  final List<Widget> children;
  final bool compact;

  @override
  State<_StripScroller> createState() => _StripScrollerState();
}

class _StripScrollerState extends State<_StripScroller> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = e.scrollDelta.dx != 0 ? e.scrollDelta.dx : e.scrollDelta.dy;
    if (delta == 0) return;
    // O knob registra antes (está por dentro) e fica com a roda quando o ponteiro está nele.
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final pos = _controller.position;
      _controller.jumpTo((pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: _wheel,
        child: Scrollbar(
          key: const Key('mixer-scrollbar'),
          controller: _controller,
          thumbVisibility: true,
          trackVisibility: true,
          interactive: true,
          thickness: widget.compact ? 8 : 12,
          child: Padding(
            padding: EdgeInsets.only(bottom: widget.compact ? 12 : 18),
            child: ListView(
              key: const Key('mixer-strips'),
              controller: _controller,
              scrollDirection: Axis.horizontal,
              children: widget.children,
            ),
          ),
        ),
      );
}

typedef _Levels = ({Map<String, Level> stems, List<Level> bus});

/// Lê os medidores a cada [kMeterPeriod] com o aparelho aberto e guarda o aviso de corte de cada
/// bus até a pessoa tocar nele.
class _Meters extends StatefulWidget {
  const _Meters({required this.c, required this.song, required this.builder});
  final ShowController c;
  final Song song;
  final Widget Function(_Levels levels, List<bool> clipped, void Function(int bus) resetClip) builder;

  @override
  State<_Meters> createState() => _MetersState();
}

class _MetersState extends State<_Meters> {
  Timer? _timer;
  _Levels _levels = (stems: const {}, bus: const []);
  final List<bool> _clipped = [false, false];

  @override
  void initState() {
    super.initState();
    _read();
    _timer = Timer.periodic(kMeterPeriod, (_) => _read());
  }

  void _read() {
    if (!mounted) return;
    final l = widget.c.levelsFor(widget.song);
    if (l.stems.isEmpty && l.bus.isEmpty && _levels.stems.isEmpty && _levels.bus.isEmpty) return;
    setState(() {
      _levels = l;
      for (var b = 0; b < l.bus.length && b < _clipped.length; b++) {
        if (l.bus[b].peak > 1.0) _clipped[b] = true;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(_levels, _clipped, (b) => setState(() => _clipped[b] = false));
}

class _Group extends StatelessWidget {
  const _Group({
    required this.title,
    required this.color,
    required this.stems,
    required this.song,
    required this.c,
    required this.levels,
    required this.bus,
    this.compact = false,
    this.extras,
  });
  final bool compact;
  final Widget? extras;
  final String title;
  final Color color;
  final List<StemInfo> stems;
  final Song song;
  final ShowController c;
  final Map<String, Level> levels;
  final Widget bus;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 12),
        padding: EdgeInsets.all(compact ? 6 : 8),
        decoration: BoxDecoration(
          color: PvColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: compact ? 13 : 15)),
            if (extras != null) ...[const SizedBox(width: 10), extras!],
          ]),
          SizedBox(height: compact ? 3 : 6),
          Expanded(
            child: Row(children: [
              for (final s in stems) _Strip(stem: s, song: song, c: c, level: levels[s.id] ?? Level.silent, compact: compact),
              bus,
            ]),
          ),
        ]),
      );
}

class _Strip extends StatelessWidget {
  const _Strip({required this.stem, required this.song, required this.c, required this.level, this.compact = false});
  final bool compact;
  final StemInfo stem;
  final Song song;
  final ShowController c;
  final Level level;

  @override
  Widget build(BuildContext context) {
    final m = song.mixOf(stem.id);
    final locked = c.mixLocked;
    return Container(
      width: compact ? 84 : 100,
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(color: PvColors.surfaceHigh, borderRadius: BorderRadius.circular(10)),
      child: Column(children: [
        if (!compact) ...[
        Tooltip(
          message: 'Ganho de entrada: arraste para cima ou para baixo; dois toques voltam a 0 dB',
          child: GainKnob(
            key: Key('trim-${stem.id}'),
            value: m.trimDb,
            min: kTrimMinDb,
            max: kTrimMaxDb,
            onChanged: locked ? null : (v) => c.setTrim(song, stem.id, v),
          ),
        ),
        Text('ganho ${m.trimDb > 0 ? '+' : ''}${m.trimDb.toStringAsFixed(1)}',
            key: Key('trim-text-${stem.id}'),
            style: TextStyle(fontSize: 12, color: m.trimDb != 0 ? PvColors.warning : PvColors.textDim)),
        const SizedBox(height: 4),
        ],
        Text(m.mute ? 'mudo' : '${m.gainDb >= 0 ? '+' : ''}${m.gainDb.toStringAsFixed(1)} dB',
            style: TextStyle(fontSize: 13, color: m.mute ? PvColors.error : PvColors.textDim)),
        Expanded(
          child: Row(children: [
            Expanded(
              child: RotatedBox(
                quarterTurns: 3,
                child: Slider(
                  key: Key('fader-${stem.id}'),
                  min: -60,
                  max: 6,
                  value: m.gainDb.clamp(-60, 6),
                  onChanged: locked ? null : (v) => c.setGain(song, stem.id, (v * 2).round() / 2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 10, bottom: 10),
              child: LevelMeter(key: Key('meter-${stem.id}'), level: level),
            ),
          ]),
        ),
        if (!compact)
        Text(peakText(level),
            key: Key('peak-${stem.id}'),
            style: TextStyle(fontSize: 12, color: level.peak > 1.0 ? PvColors.error : PvColors.textDim)),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _Toggle(
            key: Key('mute-${stem.id}'),
            text: 'M',
            compact: compact,
            on: m.mute,
            color: PvColors.error,
            onTap: locked ? null : () => c.toggleMute(song, stem.id),
          ),
          const SizedBox(width: 4),
          if (!stem.isClickBus)
            _Toggle(
              key: Key('solo-${stem.id}'),
              text: 'S',
              compact: compact,
              on: m.solo,
              color: PvColors.warning,
              onTap: locked ? null : () => c.toggleSolo(song, stem.id),
            ),
        ]),
        SizedBox(height: compact ? 2 : 6),
        Tooltip(
          message: '${stem.file} · ${stem.channels == 2 ? 'estéreo' : 'mono'} · papel ${stem.role}',
          child: Text(stem.id,
              maxLines: compact ? 1 : 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: compact ? 12 : 13, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({super.key, required this.text, required this.on, required this.color, required this.onTap, this.compact = false});
  final bool compact;
  final String text;
  final bool on;
  final Color color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 36,
        height: compact ? 36 : 44,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: on ? color.withValues(alpha: 0.3) : PvColors.surface,
            foregroundColor: on ? color : PvColors.textDim,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: onTap,
          child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      );
}

/// Medidor da saída do bus (depois do ganho do perfil, antes do limite): fica vermelho e marca
/// CORTE quando passou de 0 dBFS, até a pessoa tocar.
class _BusStrip extends StatelessWidget {
  const _BusStrip({super.key, required this.level, required this.clipped, required this.onReset, this.compact = false});
  final bool compact;
  final Level level;
  final bool clipped;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Nível na saída deste bus, em dBFS. Toque para apagar o aviso de corte.',
        child: InkWell(
          onTap: onReset,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: compact ? 54 : 64,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: PvColors.background,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: clipped ? PvColors.error : PvColors.line),
            ),
            child: Column(children: [
              Text(clipped ? 'CORTE' : ' ',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: PvColors.error)),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: compact ? 4 : 10),
                  child: LevelMeter(level: level, width: 20),
                ),
              ),
              Text(peakText(level), style: const TextStyle(fontSize: 12, color: PvColors.textDim)),
              const SizedBox(height: 6),
              const Text('Saída', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}
