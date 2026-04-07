import 'package:file_picker/file_picker.dart';

import 'picked_video_source_model.dart';

import 'picked_video_source_stub.dart'
    if (dart.library.html) 'picked_video_source_web.dart'
    if (dart.library.io) 'picked_video_source_io.dart';

export 'picked_video_source_model.dart';

Future<PickedVideoSource> createPickedVideoSource(PlatformFile file) {
  return createPickedVideoSourceImpl(file);
}
