import 'package:flutter/material.dart';

class MX {
  static const orange = Color(0xFFFF7A00);
  static const orangeDeep = Color(0xFFE85D00);
  static const bg = Color(0xFF0B0B0D);
  static const surface = Color(0xFF17171A);
  static const surface2 = Color(0xFF222226);
  static const border = Color(0xFF2E2E33);
  static const live = Color(0xFFE53935);
  static const free = Color(0xFF1E9E52);
  static const text = Colors.white;
  static const textDim = Color(0xFFB5B5BC);
  static const gold = Color(0xFFFFC928);
  static const danger = Color(0xFFD71920);

  static const radius = 14.0;

  static BoxDecoration card({bool highlighted = false}) => BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: highlighted ? orange : border, width: highlighted ? 1.5 : 1),
      );

  static ThemeData theme() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: base.colorScheme.copyWith(
        primary: orange,
        secondary: orange,
        surface: surface,
        error: live,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white),
      ),
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        hintStyle: const TextStyle(color: textDim, fontSize: 13.5),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: orange, width: 1.5)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: orange,
          foregroundColor: Colors.white,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: surface2, contentTextStyle: TextStyle(color: Colors.white)),
      bottomSheetTheme: const BottomSheetThemeData(backgroundColor: surface, showDragHandle: true),
    );
  }
}
