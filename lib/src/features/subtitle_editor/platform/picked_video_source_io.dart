import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';

import 'picked_video_source_model.dart';

Future<PickedVideoSource> createPickedVideoSourceImpl(PlatformFile file) async {
  final path = file.path;
  if (path == null || path.isEmpty) {
    throw StateError('The selected video file path is unavailable.');
  }

  return PickedVideoSource(
    controller: VideoPlayerController.file(File(path)),
    exportPath: path,
  );
}
