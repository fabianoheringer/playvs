// Lista flutuante do botão PAD do Palco (spec 0018): as bibliotecas de pads carregadas; cada uma
// ligada vira uma camada no tom da música, com a música tocando. Dá para ligar até 4.
import 'package:material_ui/material_ui.dart';

import '../controller/pad_layers.dart';
import '../controller/show_controller.dart';
import '../engine/engine.dart' show kPadLayers;
import '../model/pad_click.dart' show kKeys;
import 'theme.dart';

Future<void> showPadDialog(BuildContext context, ShowController c) => showDialog<void>(
      context: context,
      barrierColor: Colors.black38,
      builder: (_) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 96),
          child: Material(
            color: PvColors.surface,
            elevation: 8,
            borderRadius: BorderRadius.circular(14),
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: PadPanel(c: c)),
          ),
        ),
      ),
    );

class PadPanel extends StatelessWidget {
  const PadPanel({super.key, required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final pads = c.padLayers;
    return ListenableBuilder(
      listenable: Listenable.merge([pads, c]),
      builder: (context, _) {
        final libs = pads.libraries();
        final key = pads.songKey;
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Pad${key == null ? '' : '  ·  tom ${kKeys[key.$1]}${key.$2 ? 'm' : ''}'}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('Cada pad ligado vira uma camada no tom da música (até $kPadLayers).',
                style: const TextStyle(color: PvColors.textDim, fontSize: 13)),
            const SizedBox(height: 8),
            if (libs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Nenhum pad carregado. Carregue na aba Pad e Click (Enviar pads).', key: Key('pad-empty')),
              ),
            for (final l in libs)
              _Row(
                lib: l,
                on: pads.isOn(l.id),
                missingKey: l.keys != null && key != null && !l.keys!.contains(kKeys[key.$1]),
                gain: pads.gainOf(l.id),
                onToggle: () => pads.toggle(l.id),
                onGain: (v) => pads.setGain(l.id, v),
              ),
            if (pads.note != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(pads.note!, key: const Key('pad-note'), style: const TextStyle(color: PvColors.error))),
          ]),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.lib,
    required this.on,
    required this.missingKey,
    required this.gain,
    required this.onToggle,
    required this.onGain,
  });
  final PadLibrary lib;
  final bool on, missingKey;
  final double gain;
  final VoidCallback onToggle;
  final void Function(double) onGain;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Switch(key: Key('pad-switch-${lib.id}'), value: on, onChanged: (_) => onToggle()),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(lib.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (missingKey) const Text('não tem o tom desta música', style: TextStyle(color: PvColors.error, fontSize: 12)),
            ]),
          ),
          Expanded(
            flex: 2,
            child: Slider(
              key: Key('pad-gain-${lib.id}'),
              min: -24,
              max: 6,
              value: gain.clamp(-24.0, 6.0),
              onChanged: on ? onGain : null,
            ),
          ),
        ]),
      );
}
