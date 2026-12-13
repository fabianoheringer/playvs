// Redesenha a cada quadro enquanto a música toca (posição lida do controlador no build).
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

class TickingBuilder extends StatefulWidget {
  const TickingBuilder({super.key, required this.playing, required this.builder});
  final bool playing;
  final WidgetBuilder builder;

  @override
  State<TickingBuilder> createState() => _TickingBuilderState();
}

class _TickingBuilderState extends State<TickingBuilder> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    if (widget.playing) _ticker.start();
  }

  @override
  void didUpdateWidget(TickingBuilder old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_ticker.isActive) _ticker.start();
    if (!widget.playing && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
