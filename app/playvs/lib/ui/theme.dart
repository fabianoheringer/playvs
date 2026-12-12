// Tema escuro provisório (spec 0003: o tema final fica para depois). Contraste alto para palco
// com luz baixa; a cor nunca é o único sinal.
import 'package:material_ui/material_ui.dart';

class PvColors {
  static const background = Color(0xFF0F1216);
  static const surface = Color(0xFF181C22);
  static const surfaceHigh = Color(0xFF232933);
  static const line = Color(0xFF2E3540);
  static const text = Color(0xFFF2F4F7);
  static const textDim = Color(0xFFA9B1BD);
  static const accent = Color(0xFF3DDC97); // tocando, pronto
  static const warning = Color(0xFFFFC145);
  static const error = Color(0xFFFF5C5C);
  static const chordNow = Color(0xFF3DDC97);
  static const chordNext = Color(0xFF6EA8FE);
  static const click = Color(0xFFB98CFF);
}

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: PvColors.accent,
      secondary: PvColors.chordNext,
      surface: PvColors.surface,
      error: PvColors.error,
    ),
    scaffoldBackgroundColor: PvColors.background,
    useMaterial3: true,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: PvColors.text, displayColor: PvColors.text),
    dividerColor: PvColors.line,
    sliderTheme: const SliderThemeData(showValueIndicator: ShowValueIndicator.never),
  );
}
