import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pro_video_editor/pro_video_editor.dart';

import '../models/subtitle_cue.dart';

class SubtitleRenderService {
  const SubtitleRenderService();

  Future<VideoRenderData> buildRenderData({
    required String videoPath,
    required List<SubtitleCue> cues,
    required Size videoResolution,
  }) async {
    final imageLayers = <ImageLayer>[];

    final cuesToRender = cues.where((cue) => cue.text.trim().isNotEmpty);
    for (final cue in cuesToRender) {
      final renderedCue = await _renderCue(cue, videoResolution.width * 0.84);

      final maxX =
          (videoResolution.width - renderedCue.size.width).clamp(0.0, double.infinity);
      final maxY =
          (videoResolution.height - renderedCue.size.height).clamp(0.0, double.infinity);

      final left = (((cue.alignment.x + 1) / 2) * maxX).clamp(0.0, maxX);
      final top = (((cue.alignment.y + 1) / 2) * maxY).clamp(0.0, maxY);

      imageLayers.add(
        ImageLayer(
          image: EditorLayerImage.memory(renderedCue.bytes),
          startTime: cue.start,
          endTime: cue.end,
          offset: Offset(left, top),
          size: renderedCue.size,
        ),
      );
    }

    return VideoRenderData(
      videoSegments: [
        VideoSegment(
          video: EditorVideo.file(File(videoPath)),
        ),
      ],
      imageLayers: imageLayers,
    );
  }

  Future<_RenderedCue> _renderCue(SubtitleCue cue, double maxTextWidth) async {
    final textPainter = TextPainter(
      text: TextSpan(text: cue.text, style: cue.style.textStyle),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 3,
      ellipsis: '...',
    )..layout(maxWidth: maxTextWidth);

    final width =
        (textPainter.width + cue.style.horizontalPadding * 2).ceil().clamp(1, 100000);
    final height =
        (textPainter.height + cue.style.verticalPadding * 2).ceil().clamp(1, 100000);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final roundedRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      const Radius.circular(14),
    );

    final fillPaint = Paint()..color = cue.style.effectiveBackgroundColor;
    canvas.drawRRect(roundedRect, fillPaint);
    textPainter.paint(
      canvas,
      Offset(cue.style.horizontalPadding, cue.style.verticalPadding),
    );

    final image = await recorder.endRecording().toImage(width, height);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Unable to encode subtitle layer image');
    }

    return _RenderedCue(
      bytes: byteData.buffer.asUint8List(),
      size: Size(width.toDouble(), height.toDouble()),
    );
  }
}

class _RenderedCue {
  const _RenderedCue({
    required this.bytes,
    required this.size,
  });

  final Uint8List bytes;
  final Size size;
}
