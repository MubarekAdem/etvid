import 'package:file_picker/file_picker.dart';

import 'picked_video_source_model.dart';

Future<PickedVideoSource> createPickedVideoSourceImpl(PlatformFile file) {
  throw UnsupportedError('Video importing is not supported on this platform.');
}
