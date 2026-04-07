import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:video_player/video_player.dart';

import 'platform/picked_video_source.dart';
import '../../shared/widgets/glass_panel.dart';
import 'models/subtitle_cue.dart';
import 'models/subtitle_style.dart';
import 'services/subtitle_render_service.dart';
import 'utils/duration_format.dart';

class SubtitleEditorPage extends StatefulWidget {
  const SubtitleEditorPage({super.key});

  @override
  State<SubtitleEditorPage> createState() => _SubtitleEditorPageState();
}

class _SubtitleEditorPageState extends State<SubtitleEditorPage> {
  static const Duration _minCueDuration = Duration(milliseconds: 350);
  static const List<Color> _palette = [
    Colors.white,
    Color(0xFFFFF59D),
    Color(0xFFFFCC80),
    Color(0xFF80D8FF),
    Color(0xFFA7FFEB),
    Color(0xFFFFCDD2),
  ];

  final SubtitleRenderService _renderService = const SubtitleRenderService();
  final TextEditingController _textController = TextEditingController();

  VideoPlayerController? _videoController;
  PickedVideoSource? _pickedVideoSource;
  String? _videoPath;
  Size _videoResolution = const Size(1920, 1080);

  List<SubtitleCue> _cues = <SubtitleCue>[];
  String? _selectedCueId;

  bool _isWorking = false;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void dispose() {
    _videoController?.removeListener(_onVideoTick);
    _videoController?.dispose();
    _pickedVideoSource?.disposeSource();
    _textController.dispose();
    super.dispose();
  }

  Duration get _currentPosition {
    final controller = _videoController;
    if (controller == null) {
      return Duration.zero;
    }
    return controller.value.position;
  }

  Duration get _videoDuration {
    final controller = _videoController;
    if (controller == null) {
      return Duration.zero;
    }
    return controller.value.duration;
  }

  double get _previewAspectRatio {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      return 16 / 9;
    }
    final ratio = controller.value.aspectRatio;
    if (ratio <= 0) {
      return 16 / 9;
    }
    return ratio;
  }

  bool get _isExportSupported {
    if (kIsWeb) {
      return false;
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return true;
      case TargetPlatform.fuchsia:
      case TargetPlatform.linux:
      case TargetPlatform.windows:
        return false;
    }
  }

  SubtitleCue? get _selectedCue {
    final selectedId = _selectedCueId;
    if (selectedId == null) {
      return null;
    }

    for (final cue in _cues) {
      if (cue.id == selectedId) {
        return cue;
      }
    }
    return null;
  }

  SubtitleCue? get _activeCue {
    final playhead = _currentPosition;
    for (final cue in _cues) {
      if (cue.isActiveAt(playhead)) {
        return cue;
      }
    }
    return null;
  }

  Future<void> _pickVideo() async {
    if (_isWorking) {
      return;
    }

    setState(() {
      _errorMessage = null;
      _statusMessage = 'Opening your video...';
      _isWorking = true;
    });

    PickedVideoSource? source;
    var sourceAccepted = false;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowMultiple: false,
        withData: kIsWeb,
        allowedExtensions: const ['mp4', 'mov', 'm4v', 'mkv', 'webm'],
      );

      if (!mounted) {
        return;
      }

      if (result == null || result.files.isEmpty) {
        setState(() {
          _statusMessage = 'Video selection canceled.';
        });
        return;
      }

      final selectedFile = result.files.single;
      final pickedSource = await createPickedVideoSource(selectedFile);
      source = pickedSource;

      final controller = pickedSource.controller;
      await controller.initialize();
      await controller.setLooping(false);
      controller.addListener(_onVideoTick);

      final oldController = _videoController;
      final oldSource = _pickedVideoSource;
      setState(() {
        _pickedVideoSource = pickedSource;
        _videoController = controller;
        _videoPath = pickedSource.exportPath;
        if (!controller.value.size.isEmpty) {
          _videoResolution = controller.value.size;
        }
        _statusMessage = 'Video loaded. Start authoring subtitles.';

        if (_cues.isEmpty) {
          final initialCue = SubtitleCue.create(
            text: 'Tap to edit subtitle',
            start: Duration.zero,
            end: const Duration(seconds: 2),
            alignment: const Alignment(0, 0.72),
          ).normalizedWithin(controller.value.duration);

          _cues = [initialCue];
          _selectedCueId = initialCue.id;
        }
      });
      sourceAccepted = true;
      _syncTextFromSelectedCue();

      await oldController?.dispose();
      oldSource?.disposeSource();
    } catch (error) {
      if (!sourceAccepted) {
        source?.controller.removeListener(_onVideoTick);
        await source?.controller.dispose();
        source?.disposeSource();
      }

      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = null;
        _errorMessage = _friendlyError(error);
      });
    } finally {
      if (!mounted) {
        return;
      }
      setState(() {
        _isWorking = false;
      });
    }
  }

  void _onVideoTick() {
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  Future<void> _togglePlayback() async {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (controller.value.isPlaying) {
      await controller.pause();
      return;
    }

    await controller.play();
  }

  Future<void> _seekTo(Duration target) async {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    var bounded = target;
    if (bounded < Duration.zero) {
      bounded = Duration.zero;
    }

    final max = controller.value.duration;
    if (max > Duration.zero && bounded > max) {
      bounded = max;
    }

    await controller.seekTo(bounded);
  }

  void _syncTextFromSelectedCue() {
    final nextText = _selectedCue?.text ?? '';
    if (_textController.text == nextText) {
      return;
    }

    _textController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  void _selectCue(String cueId) {
    setState(() {
      _selectedCueId = cueId;
    });
    _syncTextFromSelectedCue();
  }

  void _addCueAtPlayhead() {
    final baseDuration = _videoDuration;
    final start = _currentPosition;
    var end = start + const Duration(seconds: 2);

    if (baseDuration > Duration.zero && end > baseDuration) {
      end = baseDuration;
    }

    if (end <= start) {
      end = start + _minCueDuration;
    }

    var cue = SubtitleCue.create(
      text: 'New subtitle',
      start: start,
      end: end,
      alignment: const Alignment(0, 0.72),
    );

    if (baseDuration > Duration.zero) {
      cue = cue.normalizedWithin(baseDuration);
    }

    final nextCues = [..._cues, cue]..sort((a, b) => a.start.compareTo(b.start));
    setState(() {
      _cues = nextCues;
      _selectedCueId = cue.id;
      _errorMessage = null;
      _statusMessage = 'Cue added at ${formatTimestamp(start)}';
    });
    _syncTextFromSelectedCue();
  }

  void _duplicateSelectedCue() {
    final selected = _selectedCue;
    if (selected == null) {
      return;
    }

    final duration = _videoDuration;
    var duplicate = SubtitleCue.create(
      text: selected.text,
      start: selected.start + const Duration(milliseconds: 220),
      end: selected.end + const Duration(milliseconds: 220),
      alignment: selected.alignment,
      style: selected.style,
    );

    if (duration > Duration.zero) {
      duplicate = duplicate.normalizedWithin(duration);
    }

    final nextCues = [..._cues, duplicate]
      ..sort((a, b) => a.start.compareTo(b.start));
    setState(() {
      _cues = nextCues;
      _selectedCueId = duplicate.id;
      _errorMessage = null;
      _statusMessage = 'Cue duplicated';
    });
    _syncTextFromSelectedCue();
  }

  void _deleteSelectedCue() {
    final selectedId = _selectedCueId;
    if (selectedId == null) {
      return;
    }

    final nextCues = _cues.where((cue) => cue.id != selectedId).toList();
    nextCues.sort((a, b) => a.start.compareTo(b.start));

    setState(() {
      _cues = nextCues;
      _selectedCueId = nextCues.isNotEmpty ? nextCues.first.id : null;
      _errorMessage = null;
      _statusMessage = 'Cue removed';
    });
    _syncTextFromSelectedCue();
  }

  void _updateSelectedCue(SubtitleCue Function(SubtitleCue cue) updater) {
    final selected = _selectedCue;
    if (selected == null) {
      return;
    }

    var updatedCue = updater(selected);
    if (_videoDuration > Duration.zero) {
      updatedCue = updatedCue.normalizedWithin(_videoDuration);
    }

    final nextCues = _cues
        .map((cue) => cue.id == selected.id ? updatedCue : cue)
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    setState(() {
      _cues = nextCues;
    });
  }

  void _applyCueRange(RangeValues values) {
    var start = Duration(milliseconds: values.start.round());
    var end = Duration(milliseconds: values.end.round());

    if (end - start < _minCueDuration) {
      end = start + _minCueDuration;
    }

    _updateSelectedCue((cue) {
      return cue.copyWith(start: start, end: end);
    });
  }

  void _handleCueDrag(Offset delta, Size stageSize) {
    final cue = _selectedCue;
    if (cue == null || stageSize.width <= 0 || stageSize.height <= 0) {
      return;
    }

    final normalizedXDelta = delta.dx / (stageSize.width / 2);
    final normalizedYDelta = delta.dy / (stageSize.height / 2);

    final nextX = (cue.alignment.x + normalizedXDelta).clamp(-1.0, 1.0).toDouble();
    final nextY = (cue.alignment.y + normalizedYDelta).clamp(-1.0, 1.0).toDouble();

    _updateSelectedCue((current) {
      return current.copyWith(alignment: Alignment(nextX, nextY));
    });
  }

  Future<void> _exportVideo() async {
    final videoPath = _videoPath;
    if (videoPath == null || _cues.isEmpty || _isWorking) {
      return;
    }

    setState(() {
      _errorMessage = null;
      _statusMessage = 'Preparing subtitle layers...';
      _isWorking = true;
    });

    try {
      final metadata =
          await ProVideoEditor.instance.getMetadata(EditorVideo.file(videoPath));
      final resolution =
          metadata.resolution.isEmpty ? _videoResolution : metadata.resolution;

      final renderData = await _renderService.buildRenderData(
        videoPath: videoPath,
        cues: _cues,
        videoResolution: resolution,
      );

      final layers = renderData.imageLayers?.length ?? 0;
      if (!_isExportSupported) {
        if (!mounted) {
          return;
        }
        setState(() {
          _statusMessage =
              'Prepared $layers subtitle layers. Final overlay export is available on Android, iOS, and macOS.';
        });
        return;
      }

      final outputDir = await getTemporaryDirectory();
      final outputPath =
          '${outputDir.path}/etvid_subtitles_${DateTime.now().millisecondsSinceEpoch}.mp4';

      await ProVideoEditor.instance.renderVideoToFile(outputPath, renderData);

      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = 'Export complete. File saved to: $outputPath';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = null;
        _errorMessage = _friendlyError(error);
      });
    } finally {
      if (!mounted) {
        return;
      }
      setState(() {
        _isWorking = false;
      });
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString().toLowerCase();

    if (text.contains('permission')) {
      return 'Storage permission is required to access media files.';
    }
    if (text.contains('network') ||
        text.contains('socket') ||
        text.contains('connection')) {
      return 'Network appears unavailable. Check your connection and retry.';
    }
    if (text.contains('format') || text.contains('codec')) {
      return 'This video format is not supported for this action.';
    }
    if (text.contains('file') || text.contains('path')) {
      return 'The selected video file is not accessible. Please pick it again.';
    }
    if (text.contains('browser file bytes')) {
      return 'The browser could not read this file. Please select it again.';
    }
    if (text.contains('unsupported operation') || text.contains('dart:io')) {
      return 'This action is not supported in the current browser flow. Please retry import.';
    }

    return 'Something went wrong while processing the video. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF0D1B2A),
              Color(0xFF071426),
              Color(0xFF041013),
            ],
          ),
        ),
        child: Stack(
          children: [
            const _AmbientShapes(),
            SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildHeader(),
                  const SizedBox(height: 14),
                  _buildPreviewCard(),
                  if (_videoController != null) ...[
                    const SizedBox(height: 12),
                    _buildTimelineCard(),
                    const SizedBox(height: 12),
                    _buildCueEditorCard(),
                    const SizedBox(height: 12),
                    _buildExportCard(),
                  ],
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 12),
                    _buildMessageCard(
                      message: _statusMessage!,
                      accent: const Color(0xFF86EFA0),
                      icon: Icons.info_outline,
                    ),
                  ],
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 12),
                    _buildMessageCard(
                      message: _errorMessage!,
                      accent: const Color(0xFFFFB4B4),
                      icon: Icons.warning_amber_rounded,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return GlassPanel(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 620;

          final titleBlock = const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'EtVid Subtitle Studio',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 4),
              Text(
                'Author timed subtitles with draggable preview and export-ready layers.',
                style: TextStyle(color: Color(0xCCDDE9FF)),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _isWorking ? null : _pickVideo,
                icon: _isWorking
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.video_library_outlined),
                label: const Text('Import Video'),
              ),
              FilledButton.tonalIcon(
                onPressed: _videoController == null ? null : _addCueAtPlayhead,
                icon: const Icon(Icons.subtitles_outlined),
                label: const Text('Add Cue'),
              ),
            ],
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                const SizedBox(height: 12),
                actions,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 10),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: actions,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPreviewCard() {
    final controller = _videoController;
    final cue = _activeCue ?? _selectedCue;

    return GlassPanel(
      borderRadius: 20,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Preview',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          AspectRatio(
            aspectRatio: _previewAspectRatio,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stageSize = Size(constraints.maxWidth, constraints.maxHeight);

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: Color(0xFF05070C)),
                      if (controller != null && controller.value.isInitialized)
                        VideoPlayer(controller)
                      else
                        const Center(
                          child: Text(
                            'Select a video to start subtitle authoring.',
                            style: TextStyle(color: Color(0xFFB4C8DD)),
                          ),
                        ),
                      if (cue != null && cue.text.trim().isNotEmpty)
                        _SubtitleOverlay(
                          cue: cue,
                          maxWidth: stageSize.width * 0.85,
                          isSelected: cue.id == _selectedCueId,
                          onTap: () => _selectCue(cue.id),
                          onDragUpdate: cue.id == _selectedCueId
                              ? (delta) => _handleCueDrag(delta, stageSize)
                              : null,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (controller != null && controller.value.isInitialized) ...[
            const SizedBox(height: 12),
            _buildPlaybackControls(),
          ],
        ],
      ),
    );
  }

  Widget _buildPlaybackControls() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }

    final duration = _videoDuration;
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final boundedPosition =
        duration > Duration.zero && _currentPosition > duration ? duration : _currentPosition;
    final sliderValue = boundedPosition.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 430;

        if (compact) {
          return Column(
            children: [
              Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: _togglePlayback,
                    icon: Icon(
                      controller.value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(formatTimestamp(boundedPosition)),
                  const Spacer(),
                  Text(formatTimestamp(duration)),
                ],
              ),
              Slider(
                value: sliderValue,
                min: 0,
                max: maxMs,
                onChanged: duration > Duration.zero
                    ? (value) => _seekTo(Duration(milliseconds: value.round()))
                    : null,
              ),
            ],
          );
        }

        return Row(
          children: [
            IconButton.filledTonal(
              onPressed: _togglePlayback,
              icon: Icon(
                controller.value.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              ),
            ),
            const SizedBox(width: 6),
            Text(formatTimestamp(boundedPosition)),
            Expanded(
              child: Slider(
                value: sliderValue,
                min: 0,
                max: maxMs,
                onChanged: duration > Duration.zero
                    ? (value) => _seekTo(Duration(milliseconds: value.round()))
                    : null,
              ),
            ),
            Text(formatTimestamp(duration)),
          ],
        );
      },
    );
  }

  Widget _buildTimelineCard() {
    return GlassPanel(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Subtitle Timeline',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text('${_cues.length} cue(s)'),
            ],
          ),
          const SizedBox(height: 10),
          _buildCueTrack(),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _cues.map((cue) {
              return ChoiceChip(
                selected: cue.id == _selectedCueId,
                onSelected: (_) => _selectCue(cue.id),
                label: Text(
                  '${formatTimestamp(cue.start)}-${formatTimestamp(cue.end)}',
                ),
              );
            }).toList(growable: false),
          ),
        ],
      ),
    );
  }

  Widget _buildCueTrack() {
    final duration = _videoDuration;
    if (_cues.isEmpty || duration <= Duration.zero) {
      return Container(
        height: 56,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: const Color(0x1EFFFFFF),
        ),
        alignment: Alignment.center,
        child: const Text('No subtitle cues yet.'),
      );
    }

    final totalMs = duration.inMilliseconds.toDouble();

    return SizedBox(
      height: 64,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final widgets = <Widget>[
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: const Color(0x1EFFFFFF),
                ),
              ),
            ),
          ];

          for (final cue in _cues) {
            final startFraction = (cue.start.inMilliseconds / totalMs).clamp(0.0, 1.0);
            final endFraction = (cue.end.inMilliseconds / totalMs).clamp(0.0, 1.0);

            final left = startFraction * width;
            var cueWidth = (endFraction - startFraction) * width;
            if (cueWidth < 6) {
              cueWidth = 6;
            }
            if (left + cueWidth > width) {
              cueWidth = width - left;
            }
            if (cueWidth <= 0) {
              continue;
            }

            widgets.add(
              Positioned(
                left: left,
                top: 11,
                child: GestureDetector(
                  onTap: () => _selectCue(cue.id),
                  child: Container(
                    width: cueWidth,
                    height: 42,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: cue.id == _selectedCueId
                          ? const Color(0xFF3F8FFC)
                          : const Color(0xAA3A6BB0),
                      border: Border.all(
                        color: cue.id == _selectedCueId
                            ? Colors.white
                            : const Color(0xCC8AB4FF),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      cue.text.trim().isEmpty ? '...' : cue.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            );
          }

          final playheadFraction =
              (_currentPosition.inMilliseconds / totalMs).clamp(0.0, 1.0);
          widgets.add(
            Positioned(
              left: playheadFraction * width,
              top: 0,
              bottom: 0,
              child: Container(width: 2, color: Colors.white),
            ),
          );

          return Stack(children: widgets);
        },
      ),
    );
  }

  Widget _buildCueEditorCard() {
    final cue = _selectedCue;
    if (cue == null) {
      return GlassPanel(
        borderRadius: 20,
        child: const Text('Select a cue to edit subtitle text and style.'),
      );
    }

    final duration = _videoDuration;
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final startMs = cue.start.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    var endMs = cue.end.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    if (endMs <= startMs) {
      endMs = (startMs + _minCueDuration.inMilliseconds).clamp(0.0, maxMs);
    }

    return GlassPanel(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Cue Editor',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Duplicate cue',
                onPressed: _duplicateSelectedCue,
                icon: const Icon(Icons.copy_rounded),
              ),
              IconButton(
                tooltip: 'Delete cue',
                onPressed: _deleteSelectedCue,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          TextField(
            controller: _textController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Subtitle text',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              _updateSelectedCue((current) => current.copyWith(text: value));
            },
          ),
          const SizedBox(height: 12),
          Text(
            'Timing ${formatTimestamp(cue.start)} - ${formatTimestamp(cue.end)}',
          ),
          RangeSlider(
            values: RangeValues(startMs, endMs),
            min: 0,
            max: maxMs,
            labels: RangeLabels(
              formatTimestamp(cue.start),
              formatTimestamp(cue.end),
            ),
            onChanged: duration > Duration.zero ? _applyCueRange : null,
          ),
          _axisSlider(
            label: 'Horizontal Position',
            value: cue.alignment.x,
            onChanged: (value) {
              _updateSelectedCue((current) {
                return current.copyWith(
                  alignment: Alignment(value, current.alignment.y),
                );
              });
            },
          ),
          _axisSlider(
            label: 'Vertical Position',
            value: cue.alignment.y,
            onChanged: (value) {
              _updateSelectedCue((current) {
                return current.copyWith(
                  alignment: Alignment(current.alignment.x, value),
                );
              });
            },
          ),
          _axisSlider(
            label: 'Font Size',
            min: 18,
            max: 72,
            value: cue.style.fontSize,
            onChanged: (value) {
              _updateSelectedCue((current) {
                return current.copyWith(
                  style: current.style.copyWith(fontSize: value),
                );
              });
            },
          ),
          _axisSlider(
            label: 'Background Opacity',
            min: 0,
            max: 0.95,
            value: cue.style.backgroundOpacity,
            onChanged: (value) {
              _updateSelectedCue((current) {
                return current.copyWith(
                  style: current.style.copyWith(backgroundOpacity: value),
                );
              });
            },
          ),
          const SizedBox(height: 8),
          const Text('Text Color'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _palette.map((color) {
              return _ColorSwatchButton(
                color: color,
                selected: cue.style.textColor == color,
                onTap: () {
                  _updateSelectedCue((current) {
                    return current.copyWith(
                      style: current.style.copyWith(textColor: color),
                    );
                  });
                },
              );
            }).toList(growable: false),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilterChip(
                label: const Text('Bold'),
                selected: cue.style.fontWeight == FontWeight.w700,
                onSelected: (selected) {
                  _updateSelectedCue((current) {
                    return current.copyWith(
                      style: current.style.copyWith(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    );
                  });
                },
              ),
              ActionChip(
                label: const Text('Bottom Center Preset'),
                onPressed: () {
                  _updateSelectedCue((current) {
                    return current.copyWith(alignment: const Alignment(0, 0.72));
                  });
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _axisSlider({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
    double min = -1,
    double max = 1,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildExportCard() {
    return GlassPanel(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Render',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            _isExportSupported
                ? 'Export the edited subtitle timeline into a new video file.'
                : 'Authoring works on this platform. Final subtitle video export with timed layers is available on Android, iOS, and macOS.',
            style: const TextStyle(color: Color(0xCCDDE9FF)),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed:
                (!_isExportSupported ||
                        _videoController == null ||
                        _isWorking ||
                        _cues.isEmpty)
                    ? null
                    : _exportVideo,
            icon: const Icon(Icons.movie_creation_outlined),
            label: Text(_isWorking ? 'Working...' : 'Export Video'),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageCard({
    required String message,
    required Color accent,
    required IconData icon,
  }) {
    return GlassPanel(
      borderRadius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderColor: accent.withOpacity(0.7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubtitleOverlay extends StatelessWidget {
  const _SubtitleOverlay({
    required this.cue,
    required this.maxWidth,
    required this.isSelected,
    required this.onTap,
    this.onDragUpdate,
  });

  final SubtitleCue cue;
  final double maxWidth;
  final bool isSelected;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onDragUpdate;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: cue.alignment,
      child: GestureDetector(
        onTap: onTap,
        onPanUpdate: onDragUpdate == null
            ? null
            : (details) => onDragUpdate!(details.delta),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: EdgeInsets.symmetric(
            horizontal: cue.style.horizontalPadding,
            vertical: cue.style.verticalPadding,
          ),
          decoration: BoxDecoration(
            color: cue.style.effectiveBackgroundColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? Colors.white : const Color(0x66FFFFFF),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Text(
            cue.text,
            textAlign: TextAlign.center,
            style: cue.style.textStyle,
          ),
        ),
      ),
    );
  }
}

class _AmbientShapes extends StatelessWidget {
  const _AmbientShapes();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            top: -120,
            left: -90,
            child: Container(
              width: 260,
              height: 260,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0xA6FF4B5A), Color(0x00FF4B5A)],
                ),
              ),
            ),
          ),
          Positioned(
            right: -130,
            bottom: 40,
            child: Container(
              width: 340,
              height: 340,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0x9935B6FF), Color(0x0035B6FF)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? Colors.white : const Color(0x66FFFFFF),
            width: selected ? 2 : 1,
          ),
        ),
      ),
    );
  }
}
