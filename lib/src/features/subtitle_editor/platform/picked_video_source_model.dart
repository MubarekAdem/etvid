import 'package:video_player/video_player.dart';

class PickedVideoSource {
  const PickedVideoSource({
    required this.controller,
    this.exportPath,
    this.onDispose,
  });

  final VideoPlayerController controller;
  final String? exportPath;
  final void Function()? onDispose;

  void disposeSource() {
    onDispose?.call();
  }
}
