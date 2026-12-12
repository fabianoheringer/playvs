// Botão que só age depois de segurado (spec 0004, R4): parar exige 1 s. Mostra o progresso.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class HoldButton extends StatefulWidget {
  const HoldButton({
    super.key,
    required this.onHeld,
    required this.child,
    this.hold = const Duration(seconds: 1),
    this.width = 120,
    this.height = 80,
    this.color = PvColors.surfaceHigh,
    this.enabled = true,
    this.semanticLabel,
  });

  final VoidCallback onHeld;
  final Widget child;
  final Duration hold;
  final double width;
  final double height;
  final Color color;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(vsync: this, duration: widget.hold);
  Timer? _timer;

  void _down() {
    if (!widget.enabled) return;
    _timer?.cancel();
    _progress.forward(from: 0);
    _timer = Timer(widget.hold, () {
      _progress.value = 0;
      widget.onHeld();
    });
  }

  void _up() {
    _timer?.cancel();
    _timer = null;
    _progress.value = 0;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _down(),
        onTapUp: (_) => _up(),
        onTapCancel: _up,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: AnimatedBuilder(
            animation: _progress,
            builder: (context, child) => DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: widget.enabled ? widget.color : PvColors.surface,
                border: Border.all(color: PvColors.line),
              ),
              child: Stack(children: [
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: _progress.value,
                    child: Container(
                      decoration: BoxDecoration(
                        color: PvColors.error.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                Center(child: child),
              ]),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
