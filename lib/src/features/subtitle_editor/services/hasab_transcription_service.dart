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

    final timestamps = response.timestamps;
    if (timestamps == null || timestamps.isEmpty) {
      final text = response.text;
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

    return timestamps.map((seg) {
      final start = seg['start'] as num? ?? 0;
      final end = seg['end'] as num? ?? 0;
      final content = seg['content'] as String? ?? '';
      
      return SubtitleCue.create(
        text: content,
        start: Duration(milliseconds: (start * 1000).round()),
        end: Duration(milliseconds: (end * 1000).round()),
        alignment: const Alignment(0, 0.72),
      );
    }).toList();
  }
}
