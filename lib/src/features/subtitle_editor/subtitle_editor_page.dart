import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:video_player/video_player.dart';

import 'platform/picked_video_source.dart';
import '../../shared/widgets/glass_panel.dart';
import 'models/subtitle_cue.dart';
import 'models/subtitle_style.dart';
import 'services/hasab_transcription_service.dart';
import 'services/subtitle_render_service.dart';
import 'utils/duration_format.dart';

// ──────────────────────────────────────────────
// Constants
// ──────────────────────────────────────────────

const Color _kBg = Color(0xFF050A1D);
const Color _kSurface = Color(0xFF0D1333);
const Color _kBorder = Color(0xFF1C2A5A);
const Color _kAccent = Color(0xFF9B79FF);
const Color _kAccentDim = Color(0xFF6C5CE7);
const Color _kTextPrimary = Color(0xFFD6DEFF);
const Color _kTextSecondary = Color(0xFF7D8CBF);
const Color _kCyan = Color(0xFF2BD8BE);

// ──────────────────────────────────────────────
// Page
// ──────────────────────────────────────────────

class SubtitleEditorPage extends StatefulWidget {
  const SubtitleEditorPage({super.key});

  @override
  State<SubtitleEditorPage> createState() => _SubtitleEditorPageState();
}

class _SubtitleEditorPageState extends State<SubtitleEditorPage>
    with SingleTickerProviderStateMixin {
  // ── tab ──
  late final TabController _tabController;
  static const List<String> _tabLabels = ['EDITOR', 'STYLE', 'PRESETS'];

  // ── palette ──
  static const List<Color> _palette = [
    Colors.white,
    Color(0xFFFFF59D),
    Color(0xFFFFCC80),
    Color(0xFF80D8FF),
    Color(0xFFA7FFEB),
    Color(0xFFFFCDD2),
  ];

  static const Duration _minCueDuration = Duration(milliseconds: 350);

  // ── services / controllers ──
  final SubtitleRenderService _renderService = const SubtitleRenderService();
  final HasabTranscriptionService _hasabService = HasabTranscriptionService(
    apiKey: dotenv.env['HASAB_API_KEY'] ?? '',
  );
  final TextEditingController _textController = TextEditingController();
  bool _isTranscribing = false;

  VideoPlayerController? _videoController;
  PickedVideoSource? _pickedVideoSource;
  String? _videoPath;
  Uint8List? _videoBytes;
  Size _videoResolution = const Size(1920, 1080);

  List<SubtitleCue> _cues = <SubtitleCue>[];
  String? _selectedCueId;

  bool _isWorking = false;
  String? _statusMessage;
  String? _errorMessage;

  // alignment quick‑pick: 0=left, 1=center, 2=right
  int _alignQuick = 1;
  // position grid selection (row, col) each 0‑2
  int _posRow = 2;
  int _posCol = 1;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabLabels.length, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _videoController?.removeListener(_onVideoTick);
    _videoController?.dispose();
    _pickedVideoSource?.disposeSource();
    _textController.dispose();
    super.dispose();
  }

  // ── helpers ──

  Duration get _currentPosition =>
      _videoController?.value.position ?? Duration.zero;

  Duration get _videoDuration =>
      _videoController?.value.duration ?? Duration.zero;

  bool get _isExportSupported {
    if (kIsWeb) return false;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return true;
      default:
        return false;
    }
  }

  SubtitleCue? get _selectedCue {
    final id = _selectedCueId;
    if (id == null) return null;
    for (final c in _cues) {
      if (c.id == id) return c;
    }
    return null;
  }

  SubtitleCue? get _activeCue {
    final p = _currentPosition;
    for (final c in _cues) {
      if (c.isActiveAt(p)) return c;
    }
    return null;
  }

  // ── video pick ──

  Future<void> _pickVideo() async {
    if (_isWorking) return;
    setState(() {
      _errorMessage = null;
      _statusMessage = 'Opening...';
      _isWorking = true;
    });

    PickedVideoSource? source;
    var accepted = false;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowMultiple: false,
        withData: kIsWeb,
        allowedExtensions: const ['mp4', 'mov', 'm4v', 'mkv', 'webm'],
      );
      if (!mounted) return;
      if (result == null || result.files.isEmpty) {
        setState(() => _statusMessage = 'Cancelled.');
        return;
      }

      final file = result.files.single;
      final picked = await createPickedVideoSource(file);
      source = picked;
      final ctrl = picked.controller;
      await ctrl.initialize();
      await ctrl.setLooping(false);
      ctrl.addListener(_onVideoTick);

      final old = _videoController;
      final oldSrc = _pickedVideoSource;
      setState(() {
        _pickedVideoSource = picked;
        _videoController = ctrl;
        _videoPath = file.path ?? picked.exportPath;
        _videoBytes = file.bytes;
        if (!ctrl.value.size.isEmpty) _videoResolution = ctrl.value.size;
        _statusMessage = 'Video imported.';
        if (_cues.isEmpty) {
          final c = SubtitleCue.create(
            text: 'Tap to edit subtitle',
            start: Duration.zero,
            end: const Duration(seconds: 2),
            alignment: const Alignment(0, 0.72),
          ).normalizedWithin(ctrl.value.duration);
          _cues = [c];
          _selectedCueId = c.id;
        }
      });
      accepted = true;
      _syncText();
      await old?.dispose();
      oldSrc?.disposeSource();
    } catch (e) {
      if (!accepted) {
        source?.controller.removeListener(_onVideoTick);
        await source?.controller.dispose();
        source?.disposeSource();
      }
      if (!mounted) return;
      setState(() {
        _statusMessage = null;
        _errorMessage = _friendlyError(e);
      });
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  void _onVideoTick() {
    if (mounted) setState(() {});
  }

  Future<void> _togglePlayback() async {
    final c = _videoController;
    if (c == null || !c.value.isInitialized) return;
    c.value.isPlaying ? await c.pause() : await c.play();
  }

  Future<void> _seekTo(Duration t) async {
    final c = _videoController;
    if (c == null || !c.value.isInitialized) return;
    var b = t;
    if (b < Duration.zero) b = Duration.zero;
    final mx = c.value.duration;
    if (mx > Duration.zero && b > mx) b = mx;
    await c.seekTo(b);
  }

  void _syncText() {
    final t = _selectedCue?.text ?? '';
    if (_textController.text == t) return;
    _textController.value =
        TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }

  void _selectCue(String id) {
    setState(() => _selectedCueId = id);
    _syncText();
  }

  void _addCueAtPlayhead() {
    final dur = _videoDuration;
    final s = _currentPosition;
    var e = s + const Duration(seconds: 2);
    if (dur > Duration.zero && e > dur) e = dur;
    if (e <= s) e = s + _minCueDuration;

    var cue = SubtitleCue.create(
      text: 'New subtitle',
      start: s,
      end: e,
      alignment: const Alignment(0, 0.72),
    );
    if (dur > Duration.zero) cue = cue.normalizedWithin(dur);

    setState(() {
      _cues = [..._cues, cue]..sort((a, b) => a.start.compareTo(b.start));
      _selectedCueId = cue.id;
      _errorMessage = null;
      _statusMessage = 'Cue added at ${formatTimestamp(s)}';
    });
    _syncText();
  }

  void _duplicateSelectedCue() {
    final sel = _selectedCue;
    if (sel == null) return;
    final dur = _videoDuration;
    var dup = SubtitleCue.create(
      text: sel.text,
      start: sel.start + const Duration(milliseconds: 220),
      end: sel.end + const Duration(milliseconds: 220),
      alignment: sel.alignment,
      style: sel.style,
    );
    if (dur > Duration.zero) dup = dup.normalizedWithin(dur);
    setState(() {
      _cues = [..._cues, dup]..sort((a, b) => a.start.compareTo(b.start));
      _selectedCueId = dup.id;
    });
    _syncText();
  }

  void _deleteSelectedCue() {
    final id = _selectedCueId;
    if (id == null) return;
    final next = _cues.where((c) => c.id != id).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    setState(() {
      _cues = next;
      _selectedCueId = next.isNotEmpty ? next.first.id : null;
    });
    _syncText();
  }

  void _updateSelectedCue(SubtitleCue Function(SubtitleCue) updater) {
    final sel = _selectedCue;
    if (sel == null) return;
    var u = updater(sel);
    if (_videoDuration > Duration.zero) u = u.normalizedWithin(_videoDuration);
    setState(() {
      _cues = _cues.map((c) => c.id == sel.id ? u : c).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
    });
  }

  void _applyCueRange(RangeValues v) {
    var s = Duration(milliseconds: v.start.round());
    var e = Duration(milliseconds: v.end.round());
    if (e - s < _minCueDuration) e = s + _minCueDuration;
    _updateSelectedCue((c) => c.copyWith(start: s, end: e));
  }

  void _applyPositionFromGrid() {
    final y = (_posRow - 1).toDouble(); // -1, 0, 1
    final x = (_posCol - 1).toDouble();
    _updateSelectedCue((c) => c.copyWith(alignment: Alignment(x, y)));
  }

  Future<void> _exportVideo() async {
    final vp = _videoPath;
    if (vp == null || _cues.isEmpty || _isWorking) return;
    setState(() {
      _errorMessage = null;
      _statusMessage = 'Preparing layers...';
      _isWorking = true;
    });
    try {
      final meta = await ProVideoEditor.instance.getMetadata(EditorVideo.file(vp));
      final res = meta.resolution.isEmpty ? _videoResolution : meta.resolution;
      final rd = await _renderService.buildRenderData(
        videoPath: vp, cues: _cues, videoResolution: res);
      final layers = rd.imageLayers?.length ?? 0;
      if (!_isExportSupported) {
        if (mounted) {
          setState(() => _statusMessage =
              '$layers layers prepared. Export available on Android/iOS/macOS.');
        }
        return;
      }
      final dir = await getTemporaryDirectory();
      final out = '${dir.path}/etvid_sub_${DateTime.now().millisecondsSinceEpoch}.mp4';
      await ProVideoEditor.instance.renderVideoToFile(out, rd);
      if (mounted) setState(() => _statusMessage = 'Saved: $out');
    } catch (e) {
      if (mounted) setState(() { _statusMessage = null; _errorMessage = _friendlyError(e); });
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _autoTranscribe() async {
    final vp = _videoPath;
    if (_isWorking || _isTranscribing) return;

    if (vp == null || vp.isEmpty) {
      if (mounted) setState(() => _errorMessage = 'Please import a video before generating subtitles.');
      return;
    }

    setState(() {
      _errorMessage = null;
      _statusMessage = 'Extracting audio from video...';
      _isTranscribing = true;
    });

    String? extractedAudioPath;
    try {
      extractedAudioPath = await _extractAudioForTranscription(vp);

      if (!mounted) return;
      setState(() => _statusMessage = 'Transcribing with Hasab AI...');

      final newCues = await _hasabService.transcribe(
        filePath: extractedAudioPath,
        fileName: _fileNameFromPath(extractedAudioPath),
      );

      final dur = _videoDuration;
      final normalizedCues = dur > Duration.zero
          ? newCues.map((c) => c.normalizedWithin(dur)).toList()
          : newCues;

      if (!mounted) return;
      setState(() {
        if (normalizedCues.isNotEmpty) {
          _cues = normalizedCues..sort((a, b) => a.start.compareTo(b.start));
          _selectedCueId = normalizedCues.first.id;
        }
        _statusMessage = 'Transcription complete. Generated ${normalizedCues.length} cues.';
      });
      _syncText();
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = null;
          _errorMessage = _friendlyError(e);
        });
      }
    } finally {
      await _deleteFileSilently(extractedAudioPath);
      if (mounted) setState(() => _isTranscribing = false);
    }
  }

  Future<String> _extractAudioForTranscription(String videoPath) async {
    final source = EditorVideo.file(videoPath);
    final hasAudio = await ProVideoEditor.instance.hasAudioTrack(source);
    if (!hasAudio) {
      throw StateError('The selected video has no audio track.');
    }

    final dir = await getTemporaryDirectory();
    final out = '${dir.path}/etvid_audio_${DateTime.now().millisecondsSinceEpoch}.wav';

    return ProVideoEditor.instance.extractAudioToFile(
      out,
      AudioExtractConfigs(video: source, format: AudioFormat.wav),
    );
  }

  Future<void> _deleteFileSilently(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // No-op: cleanup failures should not break user flow.
    }
  }

  String _fileNameFromPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    if (slash < 0 || slash == normalized.length - 1) return normalized;
    return normalized.substring(slash + 1);
  }

  String _friendlyError(Object e) {
    final raw = e.toString();
    final msg = raw.toLowerCase();

    if (msg.contains('no audio track')) {
      return 'The selected video has no audio track. Choose a video with audible speech.';
    }
    if (msg.contains('must be of') &&
        (msg.contains('mp3') || msg.contains('wav') || msg.contains('m4a') || msg.contains('ogg'))) {
      return 'Could not prepare the video audio for transcription. Try a different video or trim it and try again.';
    }
    if (msg.contains('too large') || msg.contains('25mb')) {
      return 'The extracted audio is too large for transcription. Use a shorter clip and try again.';
    }
    if (msg.contains('socketexception') ||
        msg.contains('network') ||
        msg.contains('connection')) {
      return 'Network issue detected. Check your connection and try again.';
    }
    if (msg.contains('unauthorized') || msg.contains('401') || msg.contains('api key')) {
      return 'Transcription is unavailable due to API authentication settings.';
    }
    if (msg.contains('has not been implemented')) {
      return 'Audio extraction is not supported on this platform yet. Try Android, iOS, or macOS.';
    }

    return 'Something went wrong while processing your request. Please try again.';
  }

  // ──────────────────────────────────────────────
  // BUILD
  // ──────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      floatingActionButton: FloatingActionButton(
        backgroundColor: _kAccent,
        onPressed: _videoController != null ? _addCueAtPlayhead : _pickVideo,
        child: Icon(
          _videoController != null ? Icons.add : Icons.video_library_rounded,
          color: Colors.white,
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(),
            const SizedBox(height: 8),
            _buildTabBar(),
            const SizedBox(height: 4),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildEditorTab(),
                  _buildStyleTab(),
                  _buildPresetsTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── top bar ──

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          _iconBox(Icons.menu_rounded),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'KINETIC EDITOR',
              style: TextStyle(
                color: _kTextPrimary,
                letterSpacing: 2.5,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          _iconBox(Icons.undo_rounded),
          const SizedBox(width: 8),
          _iconBox(Icons.redo_rounded),
          const SizedBox(width: 8),
          _iconBox(Icons.ios_share_outlined),
        ],
      ),
    );
  }

  Widget _iconBox(IconData icon) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: _kSurface,
        border: Border.all(color: _kBorder, width: 0.8),
      ),
      child: Icon(icon, size: 17, color: _kTextSecondary),
    );
  }

  // ── tab bar ──

  Widget _buildTabBar() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      height: 40,
      decoration: BoxDecoration(
        color: _kSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kBorder, width: 0.8),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: _kAccentDim.withOpacity(0.25),
          border: Border.all(color: _kAccent, width: 1.2),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelColor: _kAccent,
        unselectedLabelColor: _kTextSecondary,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: 1.2),
        unselectedLabelStyle:
            const TextStyle(fontWeight: FontWeight.w600, fontSize: 12, letterSpacing: 1.2),
        tabs: _tabLabels.map((l) => Tab(text: l)).toList(),
      ),
    );
  }

  // ══════════════════════════════════════════════
  // EDITOR TAB
  // ══════════════════════════════════════════════

  Widget _buildEditorTab() {
    final cue = _selectedCue;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
      children: [
        // import prompt if no video
        if (_videoController == null) ...[
          _buildImportPrompt(),
          const SizedBox(height: 16),
        ],
        // preview
        if (_videoController != null) ...[
          _buildPreview(),
          const SizedBox(height: 12),
          _buildPlaybackRow(),
          const SizedBox(height: 16),
        ],
        // active segment
        _buildActiveSegmentCard(cue),
        const SizedBox(height: 16),
        // start time / duration
        _buildTimingRow(cue),
        const SizedBox(height: 16),
        // alignment & position
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildAlignmentCard()),
            const SizedBox(width: 12),
            Expanded(child: _buildPositionCard()),
          ],
        ),
        const SizedBox(height: 16),
        // timeline
        _buildTimelineSection(),
        const SizedBox(height: 16),
        
        // Auto transcribe button in main editor view as well
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('AUTO SUBTITLE', style: TextStyle(color: _kCyan, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.5)),
          const SizedBox(height: 8),
          const Text(
            'Automatically generate subtitles for this video using Hasab AI.',
            style: TextStyle(color: _kTextSecondary, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_videoController == null || _isWorking || _isTranscribing)
                  ? null : _autoTranscribe,
              icon: _isTranscribing
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(_isTranscribing ? 'Transcribing...' : 'Generate with Hasab AI'),
              style: FilledButton.styleFrom(
                backgroundColor: _kCyan,
                disabledBackgroundColor: _kBorder,
                foregroundColor: const Color(0xFF050A1D),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ])),

        // messages
        if (_statusMessage != null) ...[
          const SizedBox(height: 12),
          _msgCard(_statusMessage!, _kCyan, Icons.info_outline),
        ],
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          _msgCard(_errorMessage!, const Color(0xFFFFB4B4), Icons.warning_amber_rounded),
        ],
      ],
    );
  }

  // ── import prompt ──

  Widget _buildImportPrompt() {
    return GestureDetector(
      onTap: _isWorking ? null : _pickVideo,
      child: _card(
        child: Column(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: _kSurface,
                border: Border.all(color: _kBorder),
              ),
              child: _isWorking
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(strokeWidth: 2.4, color: _kAccent),
                    )
                  : const Icon(Icons.video_library_rounded, color: _kTextPrimary, size: 26),
            ),
            const SizedBox(height: 14),
            const Text('Import Video',
                style: TextStyle(color: _kTextPrimary, fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('Tap to browse your gallery',
                style: TextStyle(color: _kTextSecondary, fontSize: 14)),
          ],
        ),
      ),
    );
  }

  // ── preview ──

  Widget _buildPreview() {
    final ctrl = _videoController!;
    final cue = _activeCue ?? _selectedCue;
    final ar = ctrl.value.isInitialized && ctrl.value.aspectRatio > 0
        ? ctrl.value.aspectRatio
        : 16 / 9;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: ar,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF05070C)),
            if (ctrl.value.isInitialized) VideoPlayer(ctrl),
            if (cue != null && cue.text.trim().isNotEmpty)
              LayoutBuilder(builder: (ctx, box) {
                final stage = Size(box.maxWidth, box.maxHeight);
                return _SubtitleOverlay(
                  cue: cue,
                  maxWidth: stage.width * 0.85,
                  isSelected: cue.id == _selectedCueId,
                  onTap: () => _selectCue(cue.id),
                  onDragUpdate: cue.id == _selectedCueId
                      ? (d) {
                          final nx = (cue.alignment.x + d.dx / (stage.width / 2)).clamp(-1.0, 1.0);
                          final ny = (cue.alignment.y + d.dy / (stage.height / 2)).clamp(-1.0, 1.0);
                          _updateSelectedCue(
                              (c) => c.copyWith(alignment: Alignment(nx.toDouble(), ny.toDouble())));
                        }
                      : null,
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaybackRow() {
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) return const SizedBox.shrink();
    final dur = _videoDuration;
    final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
    final pos = _currentPosition > dur && dur > Duration.zero ? dur : _currentPosition;
    final val = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Row(
      children: [
        GestureDetector(
          onTap: _togglePlayback,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _kAccent.withOpacity(0.2),
              border: Border.all(color: _kAccent, width: 1.2),
            ),
            child: Icon(
              ctrl.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: _kAccent,
              size: 20,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(formatTimestamp(pos), style: const TextStyle(color: _kTextSecondary, fontSize: 12)),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor: _kAccent,
              inactiveTrackColor: _kBorder,
              thumbColor: _kAccent,
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: val,
              min: 0,
              max: maxMs,
              onChanged: dur > Duration.zero
                  ? (v) => _seekTo(Duration(milliseconds: v.round()))
                  : null,
            ),
          ),
        ),
        Text(formatTimestamp(dur), style: const TextStyle(color: _kTextSecondary, fontSize: 12)),
      ],
    );
  }

  // ── active segment ──

  Widget _buildActiveSegmentCard(SubtitleCue? cue) {
    final idLabel = cue != null ? 'ID: SUB_${cue.id.substring(cue.id.length - 3)}' : '';
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('ACTIVE SEGMENT',
                  style: TextStyle(
                      color: _kCyan, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.5)),
              const Spacer(),
              Text(idLabel,
                  style: const TextStyle(color: _kTextSecondary, fontSize: 11, letterSpacing: 0.5)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF0A1030),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kBorder),
            ),
            child: cue != null
                ? TextField(
                    controller: _textController,
                    maxLines: 3,
                    minLines: 1,
                    style: const TextStyle(color: _kTextPrimary, fontSize: 15),
                    decoration: const InputDecoration.collapsed(hintText: 'Subtitle text...', hintStyle: TextStyle(color: _kTextSecondary)),
                    onChanged: (v) => _updateSelectedCue((c) => c.copyWith(text: v)),
                  )
                : const Text('No cue selected',
                    style: TextStyle(color: _kTextSecondary, fontSize: 14)),
          ),
          if (cue != null) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _tinyBtn(Icons.copy_rounded, 'Duplicate', _duplicateSelectedCue),
                const SizedBox(width: 8),
                _tinyBtn(Icons.delete_outline_rounded, 'Delete', _deleteSelectedCue),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tinyBtn(IconData icon, String tip, VoidCallback onTap) {
    return Tooltip(
      message: tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 18, color: _kTextSecondary),
        ),
      ),
    );
  }

  // ── timing row ──

  Widget _buildTimingRow(SubtitleCue? cue) {
    return Row(
      children: [
        Expanded(
          child: _fieldBox(
            label: 'START TIME',
            value: cue != null ? formatTimestamp(cue.start) : '--:--',
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _fieldBox(
            label: 'DURATION',
            value: cue != null
                ? '${(cue.duration.inMilliseconds / 1000).toStringAsFixed(1)}s'
                : '--',
          ),
        ),
      ],
    );
  }

  Widget _fieldBox({required String label, required String value}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                color: _kTextSecondary, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: _kSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _kBorder),
          ),
          child: Text(value,
              style: const TextStyle(color: _kTextPrimary, fontSize: 16, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  // ── alignment ──

  Widget _buildAlignmentCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('ALIGNMENT',
              style: TextStyle(
                  color: _kTextSecondary, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
          const SizedBox(height: 10),
          Row(
            children: List.generate(3, (i) {
              final icons = [Icons.format_align_left, Icons.format_align_center, Icons.format_align_right];
              final sel = _alignQuick == i;
              return Padding(
                padding: EdgeInsets.only(right: i < 2 ? 8 : 0),
                child: GestureDetector(
                  onTap: () {
                    setState(() => _alignQuick = i);
                    final x = (i - 1).toDouble();
                    _updateSelectedCue((c) => c.copyWith(
                        alignment: Alignment(x, c.alignment.y)));
                  },
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: sel ? _kAccent.withOpacity(0.2) : _kSurface,
                      border: Border.all(
                          color: sel ? _kAccent : _kBorder, width: sel ? 1.4 : 0.8),
                    ),
                    child: Icon(icons[i], size: 18,
                        color: sel ? _kAccent : _kTextSecondary),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  // ── position grid ──

  Widget _buildPositionCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('POSITION',
              style: TextStyle(
                  color: _kTextSecondary, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
          const SizedBox(height: 10),
          SizedBox(
            width: 120,
            height: 90,
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 9,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, mainAxisSpacing: 3, crossAxisSpacing: 3),
              itemBuilder: (_, idx) {
                final r = idx ~/ 3, c = idx % 3;
                final sel = r == _posRow && c == _posCol;
                return GestureDetector(
                  onTap: () {
                    setState(() { _posRow = r; _posCol = c; });
                    _applyPositionFromGrid();
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: sel ? _kAccent.withOpacity(0.45) : const Color(0xFF0A1030),
                      border: Border.all(color: sel ? _kAccent : _kBorder, width: 0.8),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ── timeline ──

  Widget _buildTimelineSection() {
    final dur = _videoDuration;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('TIMELINE',
                  style: TextStyle(
                      color: _kTextSecondary, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.7)),
              const Spacer(),
              _iconBox(Icons.zoom_in_rounded),
              const SizedBox(width: 6),
              _iconBox(Icons.zoom_out_rounded),
            ],
          ),
          const SizedBox(height: 10),
          // time markers
          if (dur > Duration.zero) _buildTimeMarkers(dur),
          const SizedBox(height: 4),
          // track
          _buildCueTrack(dur),
        ],
      ),
    );
  }

  Widget _buildTimeMarkers(Duration dur) {
    final count = 5;
    return SizedBox(
      height: 16,
      child: LayoutBuilder(builder: (_, box) {
        final w = box.maxWidth;
        return Stack(
          children: List.generate(count, (i) {
            final frac = i / (count - 1);
            final t = Duration(milliseconds: (dur.inMilliseconds * frac).round());
            return Positioned(
              left: frac * (w - 30),
              child: Text(formatTimestamp(t),
                  style: const TextStyle(color: _kTextSecondary, fontSize: 9)),
            );
          }),
        );
      }),
    );
  }

  Widget _buildCueTrack(Duration dur) {
    if (_cues.isEmpty || dur <= Duration.zero) {
      return Container(
        height: 52,
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8), color: const Color(0xFF0A1030)),
        alignment: Alignment.center,
        child: const Text('No cues yet.', style: TextStyle(color: _kTextSecondary, fontSize: 12)),
      );
    }

    final totalMs = dur.inMilliseconds.toDouble();
    return SizedBox(
      height: 60,
      child: LayoutBuilder(builder: (_, box) {
        final w = box.maxWidth;
        final widgets = <Widget>[
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8), color: const Color(0xFF0A1030)),
            ),
          ),
        ];

        for (final cue in _cues) {
          final sf = (cue.start.inMilliseconds / totalMs).clamp(0.0, 1.0);
          final ef = (cue.end.inMilliseconds / totalMs).clamp(0.0, 1.0);
          var left = sf * w;
          var cw = (ef - sf) * w;
          if (cw < 6) cw = 6;
          if (left + cw > w) cw = w - left;
          if (cw <= 0) continue;
          final sel = cue.id == _selectedCueId;
          widgets.add(Positioned(
            left: left,
            top: 8,
            child: GestureDetector(
              onTap: () => _selectCue(cue.id),
              child: Container(
                width: cw,
                height: 36,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: sel ? _kAccent.withOpacity(0.5) : const Color(0xFF1A2F6A),
                  border: Border.all(color: sel ? _kAccent : const Color(0xFF3A5AA0)),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  cue.text.isEmpty ? '...' : cue.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: _kTextPrimary),
                ),
              ),
            ),
          ));
        }

        // playhead
        final pf = (_currentPosition.inMilliseconds / totalMs).clamp(0.0, 1.0);
        widgets.add(Positioned(
          left: pf * w,
          top: 0,
          bottom: 0,
          child: Container(width: 2, color: const Color(0xFFFF5555)),
        ));

        return Stack(children: widgets);
      }),
    );
  }

  // ══════════════════════════════════════════════
  // STYLE TAB
  // ══════════════════════════════════════════════

  Widget _buildStyleTab() {
    final cue = _selectedCue;
    if (cue == null) {
      return const Center(
          child: Text('Select a cue first.', style: TextStyle(color: _kTextSecondary)));
    }

    final dur = _videoDuration;
    final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
    final sMs = cue.start.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    var eMs = cue.end.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    if (eMs <= sMs) eMs = (sMs + _minCueDuration.inMilliseconds).clamp(0.0, maxMs);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
      children: [
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('TIMING', style: TextStyle(color: _kCyan, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.5)),
          const SizedBox(height: 8),
          Text('${formatTimestamp(cue.start)} — ${formatTimestamp(cue.end)}',
              style: const TextStyle(color: _kTextPrimary)),
          SliderTheme(
            data: SliderThemeData(activeTrackColor: _kAccent, inactiveTrackColor: _kBorder, thumbColor: _kAccent, trackHeight: 3),
            child: RangeSlider(values: RangeValues(sMs, eMs), min: 0, max: maxMs,
                onChanged: dur > Duration.zero ? _applyCueRange : null),
          ),
        ])),
        const SizedBox(height: 14),
        _styledSlider('Font Size', cue.style.fontSize, 18, 72,
            (v) => _updateSelectedCue((c) => c.copyWith(style: c.style.copyWith(fontSize: v)))),
        const SizedBox(height: 14),
        _styledSlider('Background Opacity', cue.style.backgroundOpacity, 0, 0.95,
            (v) => _updateSelectedCue((c) => c.copyWith(style: c.style.copyWith(backgroundOpacity: v)))),
        const SizedBox(height: 14),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('TEXT COLOR', style: TextStyle(color: _kTextSecondary, fontWeight: FontWeight.w700, fontSize: 10, letterSpacing: 1.2)),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 10, children: _palette.map((color) {
            final sel = cue.style.textColor == color;
            return GestureDetector(
              onTap: () => _updateSelectedCue((c) => c.copyWith(style: c.style.copyWith(textColor: color))),
              child: Container(
                width: 32, height: 32,
                decoration: BoxDecoration(
                  color: color, shape: BoxShape.circle,
                  border: Border.all(color: sel ? Colors.white : Colors.white24, width: sel ? 2.5 : 1),
                ),
              ),
            );
          }).toList()),
        ])),
      ],
    );
  }

  Widget _styledSlider(String label, double value, double min, double max, ValueChanged<double> onChanged) {
    return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label.toUpperCase(), style: const TextStyle(color: _kTextSecondary, fontWeight: FontWeight.w700, fontSize: 10, letterSpacing: 1.2)),
      SliderTheme(
        data: SliderThemeData(activeTrackColor: _kAccent, inactiveTrackColor: _kBorder, thumbColor: _kAccent, trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6)),
        child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
      ),
    ]));
  }

  // ══════════════════════════════════════════════
  // PRESETS TAB
  // ══════════════════════════════════════════════

  Widget _buildPresetsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
      children: [
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('EXPORT', style: TextStyle(color: _kCyan, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.5)),
          const SizedBox(height: 8),
          Text(
            _isExportSupported
                ? 'Export the subtitle timeline into a new video.'
                : 'Export available on Android, iOS, macOS.',
            style: const TextStyle(color: _kTextSecondary, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (!_isExportSupported || _videoController == null || _isWorking || _cues.isEmpty)
                  ? null : _exportVideo,
              icon: const Icon(Icons.movie_creation_outlined),
              label: Text(_isWorking ? 'Working...' : 'Export Video'),
              style: FilledButton.styleFrom(
                backgroundColor: _kAccent,
                disabledBackgroundColor: _kBorder,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ])),
        const SizedBox(height: 14),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('AUTO SUBTITLE', style: TextStyle(color: _kCyan, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.5)),
          const SizedBox(height: 8),
          const Text(
            'Generate subtitles automatically using Hasab AI transcription.',
            style: TextStyle(color: _kTextSecondary, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_videoController == null || _isWorking || _isTranscribing)
                  ? null : _autoTranscribe,
              icon: _isTranscribing
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(_isTranscribing ? 'Transcribing...' : 'Auto Subtitle'),
              style: FilledButton.styleFrom(
                backgroundColor: _kCyan,
                disabledBackgroundColor: _kBorder,
                foregroundColor: const Color(0xFF050A1D),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ])),
        const SizedBox(height: 14),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('IMPORT VIDEO', style: TextStyle(color: _kCyan, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.5)),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isWorking ? null : _pickVideo,
              icon: const Icon(Icons.video_library_rounded),
              label: const Text('Pick New Video'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _kAccent,
                side: const BorderSide(color: _kAccent),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ])),
      ],
    );
  }

  // ── shared widgets ──

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: _kSurface.withOpacity(0.7),
        border: Border.all(color: _kBorder, width: 0.8),
      ),
      child: child,
    );
  }

  Widget _msgCard(String msg, Color accent, IconData icon) {
    return _card(
      child: Row(
        children: [
          Icon(icon, color: accent, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: TextStyle(color: accent, fontSize: 13))),
        ],
      ),
    );
  }
}

// ──────────────────────────────────────────────
// Overlay
// ──────────────────────────────────────────────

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
        onPanUpdate: onDragUpdate == null ? null : (d) => onDragUpdate!(d.delta),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: EdgeInsets.symmetric(
              horizontal: cue.style.horizontalPadding, vertical: cue.style.verticalPadding),
          decoration: BoxDecoration(
            color: cue.style.effectiveBackgroundColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: isSelected ? Colors.white : const Color(0x66FFFFFF),
                width: isSelected ? 2 : 1),
          ),
          child: Text(cue.text, textAlign: TextAlign.center, style: cue.style.textStyle),
        ),
      ),
    );
  }
}
