import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import '../models/project_model.dart';
import '../services/api_service.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.project});

  final MastecutProject project;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  static const double _pxPerSec = 56.0;

  final ApiService _api = ApiService();
  final ImagePicker _picker = ImagePicker();
  final ScrollController _timelineCtrl = ScrollController();

  final List<String> _undoStack = <String>[];
  final List<String> _redoStack = <String>[];

  VideoPlayerController? _controller;
  int _selectedClipIndex = 0;
  bool _exporting = false;
  bool _uploadingAudio = false;
  bool _userScrolling = false;
  bool _fullscreenPreview = false;
  String _toolMenu = 'root';
  String? _exportUrl;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _initActiveClip();
  }

  @override
  void dispose() {
    _controller?.removeListener(_onVideoTick);
    _controller?.dispose();
    _timelineCtrl.dispose();
    super.dispose();
  }

  void _pushUndo() {
    _undoStack.add(jsonEncode(widget.project.toJson()));
    if (_undoStack.length > 20) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  void _applySnapshot(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return;
    final restored = MastecutProject.fromJson(decoded);
    setState(() {
      widget.project.clips = restored.clips;
      widget.project.audioTracks = restored.audioTracks;
      widget.project.overlayText = restored.overlayText;
      widget.project.filterPreset = restored.filterPreset;
      widget.project.brightness = restored.brightness;
      widget.project.contrast = restored.contrast;
      widget.project.saturation = restored.saturation;
      widget.project.aspectRatio = restored.aspectRatio;
      widget.project.resolution = restored.resolution;
      widget.project.fps = restored.fps;
      widget.project.autoSnap = restored.autoSnap;
    });
    _api.saveProject(widget.project);
    _initActiveClip();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(jsonEncode(widget.project.toJson()));
    _applySnapshot(_undoStack.removeLast());
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(jsonEncode(widget.project.toJson()));
    _applySnapshot(_redoStack.removeLast());
  }

  void _onVideoTick() {
    final c = _controller;
    if (c == null || !mounted || !c.value.isInitialized) return;
    final pos = c.value.position;
    final dur = c.value.duration;
    if (!_userScrolling && _timelineCtrl.hasClients) {
      final target = ((pos.inMilliseconds / 1000.0) * _pxPerSec).clamp(
        0.0,
        _timelineCtrl.position.maxScrollExtent,
      );
      if ((_timelineCtrl.offset - target).abs() > 3.0) {
        _timelineCtrl.jumpTo(target);
      }
    }
    if ((pos - _position).inMilliseconds.abs() >= 80 || dur != _duration) {
      setState(() {
        _position = pos;
        _duration = dur;
      });
    }
  }

  Future<void> _initActiveClip() async {
    widget.project.clips
        .removeWhere((c) => !_api.fileExists(c.serverFilename));
    widget.project.audioTracks
        .removeWhere((a) => !_api.fileExists(a.serverFilename));

    if (widget.project.clips.isEmpty) {
      await _api.saveProject(widget.project);
      if (mounted) Navigator.pop(context);
      return;
    }

    _selectedClipIndex =
        _selectedClipIndex.clamp(0, widget.project.clips.length - 1);
    final clip = widget.project.clips[_selectedClipIndex];

    _controller?.removeListener(_onVideoTick);
    await _controller?.dispose();
    final next = VideoPlayerController.file(File(clip.serverFilename));
    try {
      await next.initialize();
      final realSec = next.value.duration.inMilliseconds / 1000.0;
      if (realSec > 0.3 &&
          (clip.endSec > realSec ||
              (widget.project.clips.length == 1 &&
                  clip.startSec == 0.0 &&
                  clip.endSec == 10.0))) {
        clip.endSec = realSec;
      }
      await next.setPlaybackSpeed(clip.speed.clamp(0.25, 4.0));
      await next.setVolume(clip.muted ? 0.0 : clip.volume.clamp(0.0, 1.0));
      await next.seekTo(Duration(milliseconds: (clip.startSec * 1000).round()));
      next.addListener(_onVideoTick);
      if (!mounted) {
        next.removeListener(_onVideoTick);
        await next.dispose();
        return;
      }
      setState(() {
        _controller = next;
        _position = next.value.position;
        _duration = next.value.duration;
      });
    } catch (_) {
      await next.dispose();
    }
  }

  Future<void> _addClip() async {
    final picked = await _picker.pickVideo(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    try {
      final media = await _api.uploadVideo(picked.path);
      if (!mounted) return;
      _pushUndo();
      setState(() {
        widget.project.clips.add(
          VideoClipItem(
            id: 'clip_${DateTime.now().millisecondsSinceEpoch}',
            serverFilename: media.filename,
            displayName: picked.name,
            startSec: 0.0,
            endSec: media.durationSec > 0.5 ? media.durationSec : 10.0,
          ),
        );
        _selectedClipIndex = widget.project.clips.length - 1;
      });
      await _api.saveProject(widget.project);
      await _initActiveClip();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Add clip failed: $e')),
      );
    }
  }

  Future<void> _addAudioTrack() async {
    if (_uploadingAudio) return;
    try {
      final picked = await _picker.pickMedia();
      if (picked == null || !mounted) return;
      final path = picked.path;
      if (path.isEmpty) return;

      setState(() => _uploadingAudio = true);
      final uploaded = await _api.uploadMedia(path, kind: 'audio');
      final playheadSec = _position.inMilliseconds / 1000.0;
      if (!mounted) return;
      _pushUndo();
      setState(() {
        widget.project.audioTracks.add(
          AudioTrackItem(
            id: 'aud_${DateTime.now().millisecondsSinceEpoch}',
            serverFilename: uploaded.filename,
            title: picked.name,
            category: 'music',
            timelineOffsetSec: playheadSec < 0 ? 0.0 : playheadSec,
            volume: 0.8,
          ),
        );
      });
      await _api.saveProject(widget.project);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Audio add failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _uploadingAudio = false);
    }
  }

  void _splitSelectedClip() {
    if (widget.project.clips.isEmpty) return;
    final clip = widget.project.clips[_selectedClipIndex];
    final currentPos = _position.inMilliseconds / 1000.0;
    final splitAt =
        (currentPos > clip.startSec + 0.3 && currentPos < clip.endSec - 0.3)
            ? currentPos
            : (clip.startSec + clip.endSec) / 2.0;
    if (clip.endSec - splitAt < 0.25) return;

    _pushUndo();
    final second = VideoClipItem(
      id: 'clip_${DateTime.now().millisecondsSinceEpoch}',
      serverFilename: clip.serverFilename,
      displayName: '${clip.displayName} (2)',
      startSec: splitAt,
      endSec: clip.endSec,
      speed: clip.speed,
      volume: clip.volume,
      muted: clip.muted,
      reverse: clip.reverse,
      transition: clip.transition,
      blendMode: clip.blendMode,
      opacity: clip.opacity,
    );
    setState(() {
      clip.endSec = splitAt;
      widget.project.clips.insert(_selectedClipIndex + 1, second);
    });
    _api.saveProject(widget.project);
  }

  void _deleteSelectedClip() {
    if (widget.project.clips.length <= 1) return;
    _pushUndo();
    setState(() {
      widget.project.clips.removeAt(_selectedClipIndex);
      _selectedClipIndex =
          (_selectedClipIndex - 1).clamp(0, widget.project.clips.length - 1);
    });
    _api.saveProject(widget.project);
    _initActiveClip();
  }

  Future<void> _editTextOverlay({String heading = 'Add / Edit Text'}) async {
    final textCtrl = TextEditingController(text: widget.project.overlayText);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: Text(heading),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Video par dikhne wala text likhein',
          ),
        ),
        actions: [
          if (widget.project.overlayText.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('Remove'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, textCtrl.text.trim()),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (updated != null && mounted) {
      _pushUndo();
      setState(() => widget.project.overlayText = updated);
      await _api.saveProject(widget.project);
    }
  }

  void _cycleFilter() {
    _pushUndo();
    const order = ['none', 'vivid', 'bw', 'warm'];
    final next =
        order[(order.indexOf(widget.project.filterPreset) + 1) % order.length];
    setState(() => widget.project.filterPreset = next);
    _api.saveProject(widget.project);
  }

  Future<void> _exportVideo() async {
    setState(() {
      _exporting = true;
      _exportUrl = null;
    });
    try {
      await _api.saveProject(widget.project);
      final jobId = await _api.startRender(widget.project);
      final status = await _api.pollRenderStatus(jobId);
      if (!mounted) return;
      setState(() {
        _exportUrl = '${status['output_url'] ?? ''}';
        _exporting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export error: $e')),
      );
    }
  }

  List<double> _colorMatrix() {
    double c = widget.project.contrast.clamp(0.5, 2.0);
    double s = widget.project.saturation.clamp(0.0, 2.0);
    double b = widget.project.brightness * 80.0;
    if (widget.project.filterPreset == 'vivid') {
      c *= 1.12;
      s *= 1.3;
    } else if (widget.project.filterPreset == 'bw') {
      s = 0.0;
    } else if (widget.project.filterPreset == 'warm') {
      b += 8.0;
      s *= 1.15;
    }
    final invSat = 1.0 - s;
    final r = 0.2126 * invSat;
    final g = 0.7152 * invSat;
    final bl = 0.0722 * invSat;
    final t = (1.0 - c) * 128.0 + b;
    return <double>[
      (r + s) * c, g * c, bl * c, 0, t,
      r * c, (g + s) * c, bl * c, 0, t,
      r * c, g * c, (bl + s) * c, 0, t,
      0, 0, 0, 1, 0,
    ];
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final activeClip = widget.project.clips.isNotEmpty
        ? widget.project.clips[_selectedClipIndex]
        : null;
    final playheadX = MediaQuery.of(context).size.width * 0.5;
    final totalSec = widget.project.clips.fold<double>(
      0.0,
      (sum, c) => sum + c.durationSec,
    );
    final totalTicks = totalSec.ceil().clamp(5, 600);

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close, size: 26, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        titleSpacing: 0,
        title: IconButton(
          icon: const Icon(Icons.search, size: 24, color: Colors.white),
          tooltip: 'Edit Text',
          onPressed: _editTextOverlay,
        ),
        actions: [
          GestureDetector(
            onTap: () {
              const list = ['720p', '1080p', '4k'];
              final next = list[
                  (list.indexOf(widget.project.resolution) + 1) % list.length];
              setState(() => widget.project.resolution = next);
            },
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 11),
              padding: const EdgeInsets.symmetric(horizontal: 11),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFF1F2024),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${widget.project.resolution.toUpperCase()} ▾',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _exporting ? null : _exportVideo,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00D2D3),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: const Size(0, 34),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(
                _exporting ? 'Saving...' : 'Export',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              color: Colors.black,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_controller != null && _controller!.value.isInitialized)
                    ColorFiltered(
                      colorFilter: ColorFilter.matrix(_colorMatrix()),
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(
                          width: _controller!.value.size.width,
                          height: _controller!.value.size.height,
                          child: VideoPlayer(_controller!),
                        ),
                      ),
                    )
                  else
                    const CircularProgressIndicator(color: Color(0xFF00D2D3)),
                  if (widget.project.overlayText.isNotEmpty)
                    Positioned(
                      bottom: 24,
                      left: 16,
                      right: 16,
                      child: Center(
                        child: GestureDetector(
                          onTap: _editTextOverlay,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              widget.project.overlayText,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_exportUrl != null && _exportUrl!.isNotEmpty)
            Container(
              width: double.infinity,
              color: const Color(0xFF064E3B),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: SelectableText(
                'Saved: $_exportUrl',
                style: const TextStyle(fontSize: 11, color: Colors.white),
              ),
            ),
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: const Color(0xFF0A0A0C),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(
                    _fullscreenPreview
                        ? Icons.fullscreen_exit
                        : Icons.fullscreen,
                    color: Colors.white70,
                    size: 22,
                  ),
                  onPressed: () =>
                      setState(() => _fullscreenPreview = !_fullscreenPreview),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(
                    (_controller?.value.isPlaying ?? false)
                        ? Icons.pause
                        : Icons.play_arrow_outlined,
                    color: Colors.white,
                    size: 28,
                  ),
                  onPressed: () {
                    final c = _controller;
                    if (c == null || !c.value.isInitialized) return;
                    setState(() {
                      c.value.isPlaying ? c.pause() : c.play();
                    });
                  },
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(
                    widget.project.autoSnap
                        ? Icons.view_carousel
                        : Icons.view_carousel_outlined,
                    color: widget.project.autoSnap
                        ? const Color(0xFF00D2D3)
                        : Colors.white54,
                    size: 20,
                  ),
                  tooltip: 'Auto Snap',
                  onPressed: () => setState(
                    () => widget.project.autoSnap = !widget.project.autoSnap,
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.undo,
                    color: _undoStack.isNotEmpty ? Colors.white : Colors.white30,
                    size: 21,
                  ),
                  onPressed: _undoStack.isNotEmpty ? _undo : null,
                ),
                IconButton(
                  icon: Icon(
                    Icons.redo,
                    color: _redoStack.isNotEmpty ? Colors.white : Colors.white30,
                    size: 21,
                  ),
                  onPressed: _redoStack.isNotEmpty ? _redo : null,
                ),
              ],
            ),
          ),
          if (!_fullscreenPreview)
            SizedBox(
              height: 208,
              child: Container(
                color: const Color(0xFF08080A),
                child: Stack(
                  children: [
                    NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        if (n is ScrollStartNotification) {
                          _userScrolling = true;
                        } else if (n is ScrollUpdateNotification &&
                            _userScrolling) {
                          final sec = (_timelineCtrl.offset / _pxPerSec)
                              .clamp(0.0, totalSec);
                          _controller?.seekTo(
                            Duration(milliseconds: (sec * 1000).round()),
                          );
                        } else if (n is ScrollEndNotification) {
                          _userScrolling = false;
                        }
                        return false;
                      },
                      child: SingleChildScrollView(
                        controller: _timelineCtrl,
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.only(
                          left: playheadX,
                          right: playheadX,
                          top: 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 22,
                              child: Row(
                                children: List.generate(
                                  totalTicks,
                                  (sec) => SizedBox(
                                    width: _pxPerSec,
                                    child: Text(
                                      '${_fmt(Duration(seconds: sec))}  •',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.white38,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                ...List.generate(
                                  widget.project.clips.length,
                                  (i) {
                                    final c = widget.project.clips[i];
                                    final selected = i == _selectedClipIndex;
                                    final width = (c.durationSec * _pxPerSec)
                                        .clamp(72.0, 460.0);
                                    final tiles =
                                        (width / 46.0).ceil().clamp(2, 10);
                                    return GestureDetector(
                                      onTap: () {
                                        setState(() {
                                          _selectedClipIndex = i;
                                          _toolMenu = 'edit';
                                        });
                                        _initActiveClip();
                                      },
                                      child: Container(
                                        width: width,
                                        height: 54,
                                        margin: const EdgeInsets.only(right: 2),
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(5),
                                          border: Border.all(
                                            color: selected
                                                ? Colors.white
                                                : Colors.white24,
                                            width: selected ? 2 : 1,
                                          ),
                                        ),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              Row(
                                                children: List.generate(
                                                  tiles,
                                                  (t) => Expanded(
                                                    child: Container(
                                                      decoration: BoxDecoration(
                                                        color: t.isEven
                                                            ? const Color(
                                                                0xFF2B2219,
                                                              )
                                                            : const Color(
                                                                0xFF3E2D1B,
                                                              ),
                                                        border: const Border(
                                                          right: BorderSide(
                                                            color:
                                                                Colors.black38,
                                                            width: 0.6,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                ),
                                                child: Align(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: Text(
                                                    'Clip ${i + 1} • ${c.durationSec.toStringAsFixed(1)}s${c.speed != 1.0 ? " • ${c.speed}x" : ""}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: _addClip,
                                  child: Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Icon(
                                      Icons.add,
                                      color: Colors.black,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: _addAudioTrack,
                                  child: Container(
                                    width: 210,
                                    height: 34,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF15161A),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      _uploadingAudio
                                          ? 'Adding audio...'
                                          : '+ Add audio',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white60,
                                      ),
                                    ),
                                  ),
                                ),
                                ...List.generate(
                                  widget.project.audioTracks.length,
                                  (idx) {
                                    final t = widget.project.audioTracks[idx];
                                    return Padding(
                                      padding: const EdgeInsets.only(left: 6),
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(() => t.muted = !t.muted);
                                          _api.saveProject(widget.project);
                                        },
                                        onLongPress: () {
                                          _pushUndo();
                                          setState(
                                            () => widget.project.audioTracks
                                                .removeAt(idx),
                                          );
                                          _api.saveProject(widget.project);
                                        },
                                        child: Container(
                                          height: 34,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          decoration: BoxDecoration(
                                            color: t.muted
                                                ? const Color(0xFF27272A)
                                                : const Color(0xFF0E4F5C),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            t.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style:
                                                const TextStyle(fontSize: 11),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            GestureDetector(
                              onTap: _editTextOverlay,
                              child: Container(
                                width: 210,
                                height: 34,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                decoration: BoxDecoration(
                                  color: widget.project.overlayText.isEmpty
                                      ? const Color(0xFF15161A)
                                      : const Color(0xFF5A2A12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  widget.project.overlayText.isEmpty
                                      ? '+ Add text'
                                      : widget.project.overlayText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white60,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      width: 96,
                      bottom: 0,
                      child: Container(
                        color: const Color(0xFF08080A),
                        padding: const EdgeInsets.only(left: 6, top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_fmt(_position)} / ${_fmt(_duration)}',
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.white70,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: () {
                                    if (activeClip == null) return;
                                    _pushUndo();
                                    setState(
                                      () =>
                                          activeClip.muted = !activeClip.muted,
                                    );
                                    _controller?.setVolume(
                                      activeClip.muted ? 0.0 : 1.0,
                                    );
                                    _api.saveProject(widget.project);
                                  },
                                  child: SizedBox(
                                    width: 40,
                                    height: 50,
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          (activeClip?.muted ?? false)
                                              ? Icons.volume_off_outlined
                                              : Icons.volume_up_outlined,
                                          size: 18,
                                          color: Colors.white70,
                                        ),
                                        const SizedBox(height: 2),
                                        const Text(
                                          'Mute\nclip',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 9,
                                            height: 1.05,
                                            color: Colors.white60,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Container(
                                  width: 42,
                                  height: 50,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF15161A),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.edit_outlined,
                                        size: 16,
                                        color: Colors.white70,
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Cover',
                                        style: TextStyle(
                                          fontSize: 9,
                                          color: Colors.white60,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                width: 32,
                                height: 32,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF15161A),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(
                                  Icons.music_note_outlined,
                                  size: 16,
                                  color: Colors.white54,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                width: 32,
                                height: 32,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF15161A),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(
                                  Icons.title,
                                  size: 16,
                                  color: Colors.white54,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: playheadX - 1,
                      top: 20,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(width: 2, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_toolMenu == 'speed' && activeClip != null)
            Container(
              color: const Color(0xFF121214),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: _MiniSlider(
                label: 'Speed',
                min: 0.5,
                max: 2.0,
                value: activeClip.speed.clamp(0.5, 2.0),
                onChanged: (v) {
                  setState(() => activeClip.speed = v);
                  _controller?.setPlaybackSpeed(v);
                },
              ),
            ),
          if (_toolMenu == 'adjust')
            Container(
              color: const Color(0xFF121214),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Column(
                children: [
                  _MiniSlider(
                    label: 'Contrast',
                    min: 0.5,
                    max: 2.0,
                    value: widget.project.contrast,
                    onChanged: (v) =>
                        setState(() => widget.project.contrast = v),
                  ),
                  _MiniSlider(
                    label: 'Saturation',
                    min: 0.0,
                    max: 2.0,
                    value: widget.project.saturation,
                    onChanged: (v) =>
                        setState(() => widget.project.saturation = v),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Container(
              height: 62,
              decoration: const BoxDecoration(
                color: Color(0xFF0E0E10),
                border: Border(
                  top: BorderSide(color: Colors.white10, width: 0.6),
                ),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _toolMenu == 'root'
                      ? [
                          _ToolBtn(
                            icon: Icons.content_cut,
                            label: 'Edit',
                            onTap: () => setState(() => _toolMenu = 'edit'),
                          ),
                          _ToolBtn(
                            icon: Icons.music_note_outlined,
                            label: 'Audio',
                            onTap: _addAudioTrack,
                          ),
                          _ToolBtn(
                            icon: Icons.title,
                            label: 'Text',
                            onTap: _editTextOverlay,
                          ),
                          _ToolBtn(
                            icon: Icons.auto_awesome_outlined,
                            label: widget.project.filterPreset == 'none'
                                ? 'Effects'
                                : widget.project.filterPreset.toUpperCase(),
                            onTap: _cycleFilter,
                          ),
                          _ToolBtn(
                            icon: Icons.layers_outlined,
                            label: 'Overlay',
                            onTap: _addClip,
                          ),
                          _ToolBtn(
                            icon: Icons.subtitles_outlined,
                            label: 'Captions',
                            onTap: () =>
                                _editTextOverlay(heading: 'Add Caption'),
                          ),
                          _ToolBtn(
                            icon: Icons.tune,
                            label: 'Adjust',
                            onTap: () => setState(() => _toolMenu = 'adjust'),
                          ),
                          _ToolBtn(
                            icon: Icons.aspect_ratio,
                            label: 'Ratio',
                            onTap: () {
                              _pushUndo();
                              const ratios = ['9:16', '16:9', '1:1'];
                              final next = ratios[(ratios.indexOf(
                                          widget.project.aspectRatio) +
                                      1) %
                                  ratios.length];
                              setState(() => widget.project.aspectRatio = next);
                              _api.saveProject(widget.project);
                            },
                          ),
                        ]
                      : [
                          _ToolBtn(
                            icon: Icons.chevron_left,
                            label: 'Back',
                            onTap: () => setState(() => _toolMenu = 'root'),
                          ),
                          _ToolBtn(
                            icon: Icons.content_cut,
                            label: 'Split',
                            onTap: _splitSelectedClip,
                          ),
                          _ToolBtn(
                            icon: Icons.speed,
                            label: 'Speed',
                            onTap: () => setState(
                              () => _toolMenu =
                                  _toolMenu == 'speed' ? 'edit' : 'speed',
                            ),
                          ),
                          _ToolBtn(
                            icon: (activeClip?.muted ?? false)
                                ? Icons.volume_off
                                : Icons.volume_up,
                            label: 'Volume',
                            onTap: () {
                              if (activeClip == null) return;
                              _pushUndo();
                              setState(
                                () => activeClip.muted = !activeClip.muted,
                              );
                              _controller
                                  ?.setVolume(activeClip.muted ? 0.0 : 1.0);
                              _api.saveProject(widget.project);
                            },
                          ),
                          _ToolBtn(
                            icon: Icons.delete_outline,
                            label: 'Delete',
                            onTap: _deleteSelectedClip,
                          ),
                        ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniSlider extends StatelessWidget {
  const _MiniSlider({
    required this.label,
    required this.min,
    required this.max,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double min;
  final double max;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 70,
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
        Expanded(
          child: Slider(
            min: min,
            max: max,
            value: value.clamp(min, max),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            value.toStringAsFixed(1),
            style: const TextStyle(fontSize: 11),
          ),
        ),
      ],
    );
  }
}

class _ToolBtn extends StatelessWidget {
  const _ToolBtn({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: Colors.white),
            const SizedBox(height: 3),
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
