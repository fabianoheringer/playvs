// Faixa de estado (spec 0003, R5 e R6; spec 0004, R5 e R6): aparelho, transporte, falhas, CPU,
// memória e o último aviso, em todas as telas. Nada de diálogo: avisos aparecem aqui.
import 'package:material_ui/material_ui.dart';

import '../../controller/show_controller.dart';
import '../../engine/engine.dart';
import '../theme.dart';

class StatusStrip extends StatelessWidget {
  const StatusStrip({super.key, required this.c});
  final ShowController c;

  @override
  Widget build(BuildContext context) {
    final s = c.status;
    final o = c.data.output;
    final List<Widget> items = [];

    if (c.engine.isDemo) {
      items.add(const _Chip(text: 'Sem motor: demonstração', color: PvColors.warning, key: Key('status-demo')));
    }
    if (c.deviceLost) {
      items.add(const _Chip(text: 'Interface desconectada', color: PvColors.error, icon: Icons.usb_off));
    } else if (s.open) {
      items.add(_Chip(
        text: '${s.device.isEmpty ? DeviceType.name(o.deviceType) : s.device} · ${DeviceType.name(o.deviceType)} · '
            '${s.bufferFrames} · ${(s.sampleRate / 1000).toStringAsFixed(s.sampleRate % 1000 == 0 ? 0 : 1)} kHz',
        color: PvColors.accent,
        icon: Icons.graphic_eq,
      ));
    } else {
      items.add(const _Chip(text: 'Interface fechada', color: PvColors.warning, icon: Icons.power_settings_new));
    }

    final failed = c.failures > 0;
    final t = c.firstFailureAt;
    items.add(_Chip(
      key: const Key('status-failures'),
      text: failed
          ? 'Falhas: ${c.failures} (1ª às ${t!.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')})'
          : 'Falhas: 0',
      color: failed ? PvColors.error : PvColors.accent,
      icon: failed ? Icons.warning_amber : Icons.check_circle_outline,
    ));
    if (s.open) {
      items.add(_Chip(text: 'CPU ${(s.cpuP99 * 100).toStringAsFixed(1)}%', color: PvColors.textDim));
      items.add(_Chip(text: '${(s.privateBytes / (1024 * 1024)).toStringAsFixed(0)} MB', color: PvColors.textDim));
      if (s.roundtripFrames > 0) items.add(_Chip(text: 'Retorno ${s.roundtripFrames} am.', color: PvColors.textDim));
    }

    final a = c.alert;
    return Container(
      height: 40,
      color: PvColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        Flexible(
          flex: 3,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final w in items) Padding(padding: const EdgeInsets.only(right: 8), child: w),
            ]),
          ),
        ),
        if (a != null)
          Expanded(
            flex: 2,
            // Toque abre a mensagem inteira, que na faixa fica cortada (caminhos longos no iPad).
            child: InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Aviso'),
                  content: SingleChildScrollView(child: SelectableText(a.text, key: const Key('status-alert-full'))),
                  actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fechar'))],
                ),
              ),
              child: Text(
              a.text,
              key: const Key('status-alert'),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: switch (a.level) {
                  AlertLevel.error => PvColors.error,
                  AlertLevel.warning => PvColors.warning,
                  AlertLevel.info => PvColors.textDim,
                },
              ),
            ),
            ),
          )
        else
          const Spacer(),
        _Clock(),
      ]),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.text, required this.color, this.icon});
  final String text;
  final Color color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(icon, size: 16, color: color)),
          Text(text, style: TextStyle(fontSize: 14, color: color, fontWeight: FontWeight.w600)),
        ]),
      );
}

class _Clock extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    return Text('${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}',
        style: const TextStyle(fontSize: 16, color: PvColors.textDim, fontWeight: FontWeight.w600));
  }
}
