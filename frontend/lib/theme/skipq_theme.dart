import 'package:material_ui/material_ui.dart';

/// Exact SkipQ Stitch Design Tokens
class SkipQColors {
  static const Color primary = Color(0xFF005440);
  static const Color primaryContainer = Color(0xFF0F6E56);
  static const Color onPrimaryContainer = Color(0xFF9AEDCF);
  static const Color secondaryContainer = Color(0xFFD3E7E0);
  static const Color backgroundWarm = Color(0xFFFAFAF8);
  static const Color surface = Color(0xFFFCF9F8);
  static const Color card = Color(0xFFFFFFFF);
  static const Color borderSubtle = Color(0xFFE5E4DE);
  static const Color onSurface = Color(0xFF1C1B1B);
  static const Color onSurfaceVariant = Color(0xFF3F4944);
  static const Color textSecondary = Color(0xFF6B6B66);
  static const Color successGreen = Color(0xFF3B8F63);
  static const Color errorCoral = Color(0xFFD85A30);
  static const Color error = Color(0xFFBA1A1A);
}

ThemeData buildSkipQTheme() {
  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: SkipQColors.backgroundWarm,
    colorScheme: const ColorScheme.light(
      primary: SkipQColors.primary,
      onPrimary: Colors.white,
      primaryContainer: SkipQColors.primaryContainer,
      onPrimaryContainer: SkipQColors.onPrimaryContainer,
      secondaryContainer: SkipQColors.secondaryContainer,
      onSecondaryContainer: SkipQColors.primary,
      surface: SkipQColors.card,
      onSurface: SkipQColors.onSurface,
      error: SkipQColors.error,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: SkipQColors.surface,
      foregroundColor: SkipQColors.primary,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      backgroundColor: SkipQColors.card,
      selectedColor: SkipQColors.primary,
      side: const BorderSide(color: SkipQColors.borderSubtle),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: SkipQColors.onSurfaceVariant),
      secondaryLabelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    cardTheme: CardThemeData(
      color: SkipQColors.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: SkipQColors.borderSubtle),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SkipQColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SkipQColors.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SkipQColors.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SkipQColors.primary, width: 1.5),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: SkipQColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}
