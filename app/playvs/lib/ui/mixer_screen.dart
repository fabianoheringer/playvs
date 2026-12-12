// Tela Mixer (spec 0003, tela 2; spec 0004, R9 e R15): fader, mudo e solo por stem, agrupados
// por bus. A mix é da música atual e fica salva com ela.
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../model/app_data.dart';
import 'theme.dart';

class MixerScreen extends StatelessWidget {
  const MixerScreen({super.key, required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    if (song == null) {
      return const Center(child: Text('Escolha uma música na setlist.', style: TextStyle(fontSize: 20)));
    }
    final click = [for (final s in song.stems) if (s.isClickBus) s];
    final band = [for (final s in song.stems) if (!s.isClickBus) s];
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
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, children: [
            if (click.isNotEmpty) _Group(title: 'Click e guia', color: PvColors.click, stems: click, song: song, c: c),
            if (band.isNotEmpty) _Group(title: 'Banda', color: PvColors.chordNext, stems: band, song: song, c: c),
          ]),
        ),
      ]),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.color, required this.stems, required this.song, required this.c});
  final String title;
  final Color color;
  final List<StemInfo> stems;
  final Song song;
  final ShowController c;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 12),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: PvColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 6),
          Expanded(
            child: Row(children: [for (final s in stems) _Strip(stem: s, song: song, c: c)]),
          ),
        ]),
      );
}

class _Strip extends StatelessWidget {
  const _Strip({required this.stem, required this.song, required this.c});
  final StemInfo stem;
  final Song song;
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final m = song.mixOf(stem.id);
    final locked = c.mixLocked;
    return Container(
      width: 84,
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(color: PvColors.surfaceHigh, borderRadius: BorderRadius.circular(10)),
      child: Column(children: [
        Text(m.mute ? 'mudo' : '${m.gainDb >= 0 ? '+' : ''}${m.gainDb.toStringAsFixed(1)} dB',
            style: TextStyle(fontSize: 13, color: m.mute ? PvColors.error : PvColors.textDim)),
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
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _Toggle(
            key: Key('mute-${stem.id}'),
            text: 'M',
            on: m.mute,
            color: PvColors.error,
            onTap: locked ? null : () => c.toggleMute(song, stem.id),
          ),
          const SizedBox(width: 4),
          if (!stem.isClickBus)
            _Toggle(
              key: Key('solo-${stem.id}'),
              text: 'S',
              on: m.solo,
              color: PvColors.warning,
              onTap: locked ? null : () => c.toggleSolo(song, stem.id),
            ),
        ]),
        const SizedBox(height: 6),
        Tooltip(
          message: '${stem.file} · ${stem.channels == 2 ? 'estéreo' : 'mono'} · papel ${stem.role}',
          child: Text(stem.id,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({super.key, required this.text, required this.on, required this.color, required this.onTap});
  final String text;
  final bool on;
  final Color color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 36,
        height: 44,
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
