import 'package:flutter/material.dart';

import 'subtitle_style.dart';

@immutable
class SubtitleCue {
  SubtitleCue({
    required this.id,
    required this.text,
    required this.start,
    required this.end,
    required this.alignment,
    required this.style,
  })  : assert(!start.isNegative),
        assert(end > start);

  factory SubtitleCue.create({
    required String text,
    required Duration start,
    required Duration end,
    required Alignment alignment,
    SubtitleStyle style = SubtitleStyle.standard,
  }) {
    return SubtitleCue(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      text: text,
      start: start,
      end: end,
      alignment: alignment,
      style: style,
    );
  }

  final String id;
  final String text;
  final Duration start;
  final Duration end;
  final Alignment alignment;
  final SubtitleStyle style;

  Duration get duration => end - start;

  bool isActiveAt(Duration playhead) {
    return playhead >= start && playhead <= end;
  }

  SubtitleCue copyWith({
    String? id,
    String? text,
    Duration? start,
    Duration? end,
    Alignment? alignment,
    SubtitleStyle? style,
  }) {
    return SubtitleCue(
      id: id ?? this.id,
      text: text ?? this.text,
      start: start ?? this.start,
      end: end ?? this.end,
      alignment: alignment ?? this.alignment,
      style: style ?? this.style,
    );
  }

  SubtitleCue normalizedWithin(Duration maxDuration) {
    if (maxDuration <= Duration.zero) {
      return this;
    }

    const minLength = Duration(milliseconds: 350);
    var safeStart = _clampDuration(start, Duration.zero, maxDuration);
    var safeEnd = _clampDuration(end, Duration.zero, maxDuration);

    if (safeEnd - safeStart < minLength) {
      safeEnd = safeStart + minLength;
    }

    if (safeEnd > maxDuration) {
      safeEnd = maxDuration;
      safeStart = safeEnd - minLength;
      if (safeStart < Duration.zero) {
        safeStart = Duration.zero;
      }
    }

    if (safeEnd <= safeStart) {
      safeStart = Duration.zero;
      safeEnd = maxDuration;
    }

    return copyWith(start: safeStart, end: safeEnd);
  }

  static Duration _clampDuration(
    Duration value,
    Duration min,
    Duration max,
  ) {
    if (value < min) {
      return min;
    }
    if (value > max) {
      return max;
    }
    return value;
  }
}
