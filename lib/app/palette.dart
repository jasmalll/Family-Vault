import 'package:flutter/material.dart';

/// Single source of truth for the neumorphism-inspired look.
/// Light: cool grey-blue surfaces with white highlights.
/// Dark: deep slate surfaces with soft, low-contrast highlights.
class AppPalette {
  const AppPalette({
    required this.bg,
    required this.card,
    required this.border,
    required this.fieldBorder,
    required this.highlight,
    required this.shadow,
    required this.primary,
    required this.onPrimary,
    required this.accentSoft,
    required this.text,
    required this.textMuted,
  });

  final Color bg;
  final Color card;
  final Color border;
  final Color fieldBorder;
  final Color highlight;
  final Color shadow;
  final Color primary;
  final Color onPrimary;
  final Color accentSoft;
  final Color text;
  final Color textMuted;

  static const light = AppPalette(
    bg: Color(0xFFE8EDF5),
    card: Color(0xFFEDF1F8),
    border: Color(0x99FFFFFF),
    fieldBorder: Color(0xFFD0D8E4),
    highlight: Color(0xFFFFFFFF),
    shadow: Color(0xFFC3CBD8),
    primary: Color(0xFF2A7F99),
    onPrimary: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFD3E9F1),
    text: Color(0xFF1C2430),
    textMuted: Color(0xFF5B677A),
  );

  static const dark = AppPalette(
    bg: Color(0xFF1A1E26),
    card: Color(0xFF222731),
    border: Color(0x1FFFFFFF),
    fieldBorder: Color(0xFF343B49),
    highlight: Color(0xFF2A303C),
    shadow: Color(0xFF0E1015),
    primary: Color(0xFF5CC3E0),
    onPrimary: Color(0xFF05222B),
    accentSoft: Color(0xFF1F3A45),
    text: Color(0xFFE9EEF5),
    textMuted: Color(0xFF9AA6B8),
  );

  static AppPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}
