import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hasab_ai_flutter/hasab_ai_flutter.dart';

import '../models/subtitle_cue.dart';

/// Service that calls Hasab AI's transcription API using the official SDK and returns [SubtitleCue]s.
class HasabTranscriptionService {
  HasabTranscriptionService({required this.apiKey}) {
    _hasab = HasabAI(apiKey: apiKey);
  }

  final String apiKey;
  late final HasabAI _hasab;

  /// Transcribes using the hasab_ai_flutter SDK.
  /// 
  /// The official SDK currently strictly requires a dart:io File. 
  /// If [fileBytes] is passed, it means we're in Web, which the SDK does not natively support.
  Future<List<SubtitleCue>> transcribe({
    String? filePath,
    Uint8List? fileBytes,
    required String fileName,
    String sourceLanguage = 'amh',
  }) async {
    if (filePath == null || filePath.isEmpty) {
      throw Exception('The hasab_ai_flutter SDK requires a local file path (dart:io). It does not support Web bytes.');
    }

    final file = File(filePath);

    final response = await _hasab.speechToText.transcribe(
      file,
      language: sourceLanguage,
      timestamps: true,
      translate: false,
      summarize: false,
      isMeeting: false,
    );

    final parsedSegments = response.timestamps;
    print('🧩 Parsed timestamp segments: ${parsedSegments?.length ?? 0}');
    if (parsedSegments != null && parsedSegments.isNotEmpty) {
      final firstKeys = parsedSegments.first.keys.join(', ');
      print('🧩 First segment keys: $firstKeys');
    }

    final timestampCues = _buildCuesFromTimestamps(response.timestamps);
    if (timestampCues.isNotEmpty) {
      return timestampCues;
    }

    final text = response.text.trim();
    final inlineTimestampCues = _buildCuesFromTimestampedText(text);
    if (inlineTimestampCues.isNotEmpty) {
      return inlineTimestampCues;
    }

    final heuristicCues = _buildHeuristicCues(text);
    if (heuristicCues.isNotEmpty) {
      return heuristicCues;
    }

    if (text.isEmpty) {
      return [
        SubtitleCue.create(
          text: '...',
          start: Duration.zero,
          end: const Duration(seconds: 3),
          alignment: const Alignment(0, 0.72),
        ),
      ];
    }

    return [
      SubtitleCue.create(
        text: text,
        start: Duration.zero,
        end: const Duration(seconds: 5),
        alignment: const Alignment(0, 0.72),
      ),
    ];
  }

  List<SubtitleCue> _buildCuesFromTimestamps(
    List<Map<String, dynamic>>? timestamps,
  ) {
    if (timestamps == null || timestamps.isEmpty) {
      return const [];
    }

    const minCueDuration = Duration(milliseconds: 350);
    final cues = <SubtitleCue>[];

    for (final segment in timestamps) {
      final content = _segmentText(segment);
      if (content.isEmpty) {
        continue;
      }

      final startValue = _firstNumericValue(
        segment['start'],
        segment['start_time'],
        segment['startTime'],
        segment['start_ms'],
        segment['startMs'],
        segment['start_timestamp'],
        segment['startTimestamp'],
        segment['offset_ms'],
        segment['from'],
      );
      final endValue = _firstNumericValue(
        segment['end'],
        segment['end_time'],
        segment['endTime'],
        segment['end_ms'],
        segment['endMs'],
        segment['end_timestamp'],
        segment['endTimestamp'],
        segment['to'],
      );
      final durationValue = _firstNumericValue(
        segment['duration'],
        segment['length'],
        segment['duration_ms'],
        segment['durationMs'],
      );

      final start = _durationFromSegmentValue(startValue, segment, isEnd: false);
      Duration end = _durationFromSegmentValue(endValue, segment, isEnd: true);

      if (end == Duration.zero && startValue != null) {
        end = start;
      }

      if (end <= start && durationValue != null && durationValue > 0) {
        end = start + _durationFromSegmentValue(durationValue, segment, isEnd: true);
      }
      if (end <= start) {
        end = start + minCueDuration;
      }

      cues.add(
        SubtitleCue.create(
          text: content,
          start: start,
          end: end,
          alignment: const Alignment(0, 0.72),
        ),
      );
    }

    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  List<SubtitleCue> _buildHeuristicCues(String text) {
    if (text.isEmpty) {
      return const [];
    }

    final fragments = text
        .split(RegExp(r'(?<=[.!?])\s+|[\n\r]+'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();

    if (fragments.isEmpty) {
      return const [];
    }

    // Merge tiny fragments so each cue stays readable.
    const maxCharsPerCue = 65;
    final chunks = <String>[];
    var current = StringBuffer();
    for (final part in fragments) {
      final candidate = current.isEmpty ? part : '${current.toString()} $part';
      if (candidate.length > maxCharsPerCue && current.isNotEmpty) {
        chunks.add(current.toString().trim());
        current = StringBuffer(part);
      } else {
        current = StringBuffer(candidate);
      }
    }
    if (current.isNotEmpty) {
      chunks.add(current.toString().trim());
    }

    if (chunks.length <= 1) {
      return const [];
    }

    final cues = <SubtitleCue>[];
    var cursor = Duration.zero;
    for (final chunk in chunks) {
      final wordCount = chunk.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      final duration = Duration(
        milliseconds: (wordCount * 420).clamp(1200, 4200),
      );

      cues.add(
        SubtitleCue.create(
          text: chunk,
          start: cursor,
          end: cursor + duration,
          alignment: const Alignment(0, 0.72),
        ),
      );
      cursor += duration;
    }

    return cues;
  }

  List<SubtitleCue> _buildCuesFromTimestampedText(String text) {
    if (text.isEmpty) {
      return const [];
    }

    final linePattern = RegExp(
      r'(?:\[(\d{1,2}):(\d{2})(?:[:.](\d{2,3}))?\]|(\d{1,2}):(\d{2})(?:[:.](\d{2,3}))?)\s*([^\n\r]+)',
      multiLine: true,
    );

    final matches = linePattern.allMatches(text).toList();
    if (matches.length < 2) {
      return const [];
    }

    const minCueDuration = Duration(milliseconds: 350);
    final cues = <SubtitleCue>[];

    for (var i = 0; i < matches.length; i++) {
      final current = matches[i];
      final next = i + 1 < matches.length ? matches[i + 1] : null;
      final start = _durationFromMinuteSecondMatch(current);
      var end = next != null
          ? _durationFromMinuteSecondMatch(next)
          : start + const Duration(seconds: 2);

      if (end <= start) {
        end = start + minCueDuration;
      }

      final cueText = (current.group(7) ?? '').trim();
      if (cueText.isEmpty) {
        continue;
      }

      cues.add(
        SubtitleCue.create(
          text: cueText,
          start: start,
          end: end,
          alignment: const Alignment(0, 0.72),
        ),
      );
    }

    return cues;
  }

  Duration _durationFromMinuteSecondMatch(RegExpMatch match) {
    final minute = int.tryParse(match.group(1) ?? match.group(4) ?? '0') ?? 0;
    final second = int.tryParse(match.group(2) ?? match.group(5) ?? '0') ?? 0;
    final fractionRaw = match.group(3) ?? match.group(6);
    var millis = 0;

    if (fractionRaw != null && fractionRaw.isNotEmpty) {
      if (fractionRaw.length == 2) {
        millis = int.tryParse(fractionRaw) ?? 0;
        millis *= 10;
      } else if (fractionRaw.length == 3) {
        millis = int.tryParse(fractionRaw) ?? 0;
      }
    }

    return Duration(minutes: minute, seconds: second, milliseconds: millis);
  }

  String _segmentText(Map<String, dynamic> segment) {
    final value =
        segment['content'] ??
        segment['text'] ??
        segment['transcription'] ??
        segment['word'] ??
        segment['sentence'] ??
        segment['segment'] ??
        segment['caption'] ??
        segment['label'];

    if (value is String) {
      return value.trim();
    }
    if (value is List) {
      return value
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .join(' ')
          .trim();
    }
    return '';
  }

  num? _firstNumericValue(
    dynamic a, [
    dynamic b,
    dynamic c,
    dynamic d,
    dynamic e,
    dynamic f,
    dynamic g,
    dynamic h,
    dynamic i,
  ]) {
    final values = [a, b, c, d, e, f, g, h, i];
    for (final value in values) {
      final numeric = _asNum(value);
      if (numeric != null) {
        return numeric;
      }
    }
    return null;
  }

  num? _asNum(dynamic value) {
    if (value is num) {
      return value;
    }
    if (value is String) {
      return num.tryParse(value.trim());
    }
    return null;
  }

  Duration _durationFromSegmentValue(
    num? value,
    Map<String, dynamic> segment, {
    required bool isEnd,
  }) {
    if (value == null || value <= 0) {
      return Duration.zero;
    }

    final hasMsKey = segment.keys.any((key) {
      final k = key.toLowerCase();
      if (isEnd) {
        return k.contains('end_ms') || k == 'endms' || k.contains('duration_ms');
      }
      return k.contains('start_ms') || k == 'startms' || k.contains('offset_ms');
    });

    if (hasMsKey) {
      return Duration(milliseconds: value.round());
    }

    return Duration(milliseconds: (value * 1000).round());
  }
}
