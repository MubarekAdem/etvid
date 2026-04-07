// ignore_for_file: avoid_web_libraries_in_flutter

import 'dart:html' as html;

import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';

import 'picked_video_source_model.dart';

Future<PickedVideoSource> createPickedVideoSourceImpl(PlatformFile file) async {
  final existingPath = file.path;
  if (existingPath != null && existingPath.isNotEmpty) {
    final uri = Uri.tryParse(existingPath);
    if (uri != null) {
      return PickedVideoSource(
        controller: VideoPlayerController.networkUrl(uri),
      );
    }
  }

  final bytes = file.bytes;
  if (bytes == null || bytes.isEmpty) {
    throw StateError(
      'Could not read browser file bytes. Try selecting the file again.',
    );
  }

  final objectUrl = html.Url.createObjectUrlFromBlob(
    html.Blob([bytes], _resolveVideoMimeType(file.extension)),
  );

  return PickedVideoSource(
    controller: VideoPlayerController.networkUrl(Uri.parse(objectUrl)),
    onDispose: () => html.Url.revokeObjectUrl(objectUrl),
  );
}

String _resolveVideoMimeType(String? extension) {
  switch (extension?.toLowerCase()) {
    case 'mov':
      return 'video/quicktime';
    case 'm4v':
      return 'video/x-m4v';
    case 'mkv':
      return 'video/x-matroska';
    case 'webm':
      return 'video/webm';
    case 'mp4':
    default:
      return 'video/mp4';
  }
}
