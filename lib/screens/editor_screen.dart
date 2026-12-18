import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/project_model.dart';
import '../services/api_service.dart';
import 'package:video_player/video_player.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.project});

  final MastecutProject project;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  final ApiService _api = ApiService();
  final ImagePicker _picker = ImagePicker();
  VideoPlayerController? _controller;
  int _selectedClipIndex = 0;
  bool _exporting = false;
  bool _showAdjust = false;
  String? _exportUrl;

  @override
  void initState() {
    super.initState();
    _initActiveClip();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initActiveClip() async {
    if (widget.project.clips.isEmpty) return;
    _selectedClipIndex =
        _selectedClipIndex.clamp(0, widget.project.clips.length - 1);
    final clip = widget.project.clips[_selectedClipIndex];
    final base = await _api.getBaseUrl();
    final url = '$base/media/uploads/${clip.serverFilename}';

    await _controller?.dispose();
    final next = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await next.initialize();
      await next.setPlaybackSpeed(clip.speed.clamp(0.25, 4.0));
      await next.setVolume(clip.muted ? 0.0 : clip.volume.clamp(0.0, 1.0));
      await next.seekTo(Duration(milliseconds: (clip.startSec * 1000).round()));
      if (!mounted) {
        await next.dispose();
        return;
      }
      setState(() => _controller = next);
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
      setState(() {
        widget.project.clips.add(
          VideoClipItem(
            id: 'clip_${DateTime.now().millisecondsSinceEpoch}',
            serverFilename: media.filename,
            displayName: picked.name,
            startSec: 0.0,
            endSec: media.durationSec > 0.5 ? media.durationSec : 5.0,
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

  void _splitSelectedClip() {
    if (widget.project.clips.isEmpty) return;
    final clip = widget.project.clips[_selectedClipIndex];
    final currentPos = (_controller?.value.position.inMilliseconds ?? 0) / 1000.0;
    final splitAt =
        (currentPos > clip.startSec + 0.3 && currentPos < clip.endSec - 0.3)
            ? currentPos
            : (clip.startSec + clip.endSec) / 2.0;
    if (clip.endSec - splitAt < 0.25) return;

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
    setState(() {
      widget.project.clips.removeAt(_selectedClipIndex);
      _selectedClipIndex =
          (_selectedClipIndex - 1).clamp(0, widget.project.clips.length - 1);
    });
    _api.saveProject(widget.project);
    _initActiveClip();
  }

  Future<void> _editTextOverlay() async {
    final textCtrl = TextEditingController(text: widget.project.overlayText);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('Title / Overlay Text'),
        content: TextField(
          controller: textCtrl,
          decoration: const InputDecoration(
            hintText: 'Video par dikhne wala text likhein',
          ),
        ),
        actions: [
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
      setState(() => widget.project.overlayText = updated);
      await _api.saveProject(widget.project);
    }
  }

  Future<void> _exportCloudVideo() async {
    setState(() {
      _exporting = true;
      _exportUrl = null;
    });
    try {
      await _api.saveProject(widget.project);
      final jobId = await _api.startRender(widget.project);
      final base = await _api.getBaseUrl();

      for (int i = 0; i < 90; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        final status = await _api.pollRenderStatus(jobId);
        if (status['status'] == 'done') {
          if (!mounted) return;
          setState(() {
            _exportUrl = '$base${status['output_url']}';
            _exporting = false;
          });
          return;
        }
        if (status['status'] == 'error') {
          throw Exception(status['error'] ?? 'Render failed');
        }
      }
      throw Exception('Render timed out');
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export error: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeClip = widget.project.clips.isNotEmpty
        ? widget.project.clips[_selectedClipIndex]
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.project.title),
        actions: [
          DropdownButton<String>(
            value: widget.project.resolution,
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: '720p', child: Text('720p')),
              DropdownMenuItem(value: '1080p', child: Text('1080p')),
              DropdownMenuItem(value: '4k', child: Text('4K')),
            ],
            onChanged: (v) {
              if (v == null) return;
              setState(() => widget.project.resolution = v);
            },
          ),
          TextButton(
            onPressed: () {
              setState(
                () => widget.project.fps = widget.project.fps == 30 ? 60 : 30,
              );
            },
            child: Text('${widget.project.fps}fps'),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _exporting ? null : _exportCloudVideo,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF06B6D4),
                foregroundColor: Colors.black,
              ),
              child: Text(_exporting ? 'Rendering...' : 'Export'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 5,
            child: Container(
              width: double.infinity,
              color: Colors.black,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_controller != null && _controller!.value.isInitialized)
                    AspectRatio(
                      aspectRatio: _controller!.value.aspectRatio,
                      child: VideoPlayer(_controller!),
                    )
                  else
                    const CircularProgressIndicator(),
                  if (widget.project.overlayText.isNotEmpty)
                    Positioned(
                      bottom: 24,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        color: Colors.black54,
                        child: Text(
                          widget.project.overlayText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_exportUrl != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              color: const Color(0xFF064E3B),
              child: SelectableText(
                'Export Ready (MP4): $_exportUrl',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: Icon(
                    (_controller?.value.isPlaying ?? false)
                        ? Icons.pause_circle
                        : Icons.play_circle,
                    size: 32,
                  ),
