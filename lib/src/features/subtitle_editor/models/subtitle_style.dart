import 'package:flutter/material.dart';

@immutable
class SubtitleStyle {
  const SubtitleStyle({
    required this.fontSize,
    required this.textColor,
    required this.fontWeight,
    required this.backgroundColor,
    required this.backgroundOpacity,
    this.horizontalPadding = 18,
    this.verticalPadding = 10,
  });

  final double fontSize;
  final Color textColor;
  final FontWeight fontWeight;
  final Color backgroundColor;
  final double backgroundOpacity;
  final double horizontalPadding;
  final double verticalPadding;

  Color get effectiveBackgroundColor {
    final alpha = (backgroundOpacity.clamp(0.0, 1.0) * 255).round();
    return backgroundColor.withAlpha(alpha);
  }

  TextStyle get textStyle => TextStyle(
        color: textColor,
        fontSize: fontSize,
        fontWeight: fontWeight,
        height: 1.2,
        shadows: const [
          Shadow(
            color: Color(0xAA000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      );

  SubtitleStyle copyWith({
    double? fontSize,
    Color? textColor,
    FontWeight? fontWeight,
    Color? backgroundColor,
    double? backgroundOpacity,
    double? horizontalPadding,
    double? verticalPadding,
  }) {
    return SubtitleStyle(
      fontSize: fontSize ?? this.fontSize,
      textColor: textColor ?? this.textColor,
      fontWeight: fontWeight ?? this.fontWeight,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
      horizontalPadding: horizontalPadding ?? this.horizontalPadding,
      verticalPadding: verticalPadding ?? this.verticalPadding,
    );
  }

  static const SubtitleStyle standard = SubtitleStyle(
    fontSize: 36,
    textColor: Colors.white,
    fontWeight: FontWeight.w700,
    backgroundColor: Colors.black,
    backgroundOpacity: 0.42,
  );
}
