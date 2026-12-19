import 'dart:async';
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
  final ApiService _api = ApiService();
  final ImagePicker _picker = ImagePicker();
  VideoPlayerController? _controller;
  int _selectedClipIndex = 0;
  bool _exporting = false;
  bool _uploadingAudio = false;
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
  
  Future<void> _addAudioTrack() async {
    if (_uploadingAudio) return;
    try {
      final picked = await _picker.pickMedia();
      if (picked == null || !mounted) return;
      final path = picked.path;
      if (path.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Audio file path nahi mila.')),
        );
        return;
      }

      setState(() => _uploadingAudio = true);
      final uploaded = await _api.uploadMedia(path, kind: 'audio');
      final playheadSec =
          (_controller?.value.position.inMilliseconds ?? 0) / 1000.0;
      if (!mounted) return;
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
                  onPressed: () {
                    final c = _controller;
                    if (c == null || !c.value.isInitialized) return;
                    setState(() {
                      c.value.isPlaying ? c.pause() : c.play();
                    });
                  },
                ),
                Text(
                  '${widget.project.aspectRatio} • ${widget.project.filterPreset.toUpperCase()}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                IconButton(
                  icon: const Icon(Icons.add_box_outlined),
                  tooltip: 'Add Clip',
                  onPressed: _addClip,
                ),
              ],
            ),
          ),
          SizedBox(
            height: 70,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: widget.project.clips.length,
              itemBuilder: (_, idx) {
                final c = widget.project.clips[idx];
                final selected = idx == _selectedClipIndex;
                return GestureDetector(
                  onTap: () {
                    setState(() => _selectedClipIndex = idx);
                    _initActiveClip();
                  },
                  child: Container(
                    width: 124,
                    margin: const EdgeInsets.only(right: 8, bottom: 6),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2937),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color:
                            selected ? const Color(0xFF06B6D4) : Colors.white24,
                        width: selected ? 2.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Clip ${idx + 1}${c.muted ? " (Muted)" : ""}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          '${c.durationSec.toStringAsFixed(1)}s • ${c.speed}x',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (widget.project.audioTracks.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: widget.project.audioTracks.length,
                itemBuilder: (_, idx) {
                  final track = widget.project.audioTracks[idx];
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: InputChip(
                      avatar: Icon(
                        track.muted ? Icons.music_off : Icons.music_note,
                        size: 16,
                      ),
                      label: Text(
                        track.title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () {
                        setState(() => track.muted = !track.muted);
                        _api.saveProject(widget.project);
                      },
                      onDeleted: () {
                        setState(() => widget.project.audioTracks.removeAt(idx));
                        _api.saveProject(widget.project);
                      },
                    ),
                  );
                },
              ),
            ),
          if (_showAdjust)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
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
            )
          else if (activeClip != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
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
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              color: const Color(0xFF111827),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _ToolBtn(
                      icon: Icons.content_cut,
                      label: 'Split',
                      onTap: _splitSelectedClip,
                    ),
                    _ToolBtn(
                      icon: Icons.delete_outline,
                      label: 'Delete',
                      onTap: _deleteSelectedClip,
                    ),
                    _ToolBtn(
                      icon: Icons.library_music,
                      label: _uploadingAudio ? 'Loading' : 'Audio',
                      onTap: _addAudioTrack,
                    ),
                    _ToolBtn(
                      icon: Icons.title,
                      label: 'Text',
                      onTap: _editTextOverlay,
                    ),
                    _ToolBtn(
                      icon: Icons.filter_b_and_w,
                      label: 'Filter',
                      onTap: () {
                        const order = ['none', 'vivid', 'bw', 'warm'];
                        final next = order[
                            (order.indexOf(widget.project.filterPreset) + 1) %
                                order.length];
                        setState(() => widget.project.filterPreset = next);
                        _api.saveProject(widget.project);
                      },
                    ),
                    _ToolBtn(
                      icon: Icons.tune,
                      label: 'Adjust',
                      onTap: () => setState(() => _showAdjust = !_showAdjust),
                    ),
                    _ToolBtn(
                      icon: (activeClip?.muted ?? false)
                          ? Icons.volume_off
                          : Icons.volume_up,
                      label: 'Mute',
                      onTap: () {
                        if (activeClip == null) return;
                        setState(() => activeClip.muted = !activeClip.muted);
                        _controller?.setVolume(activeClip.muted ? 0.0 : 1.0);
                        _api.saveProject(widget.project);
                      },
                    ),
                    _ToolBtn(
                      icon: Icons.aspect_ratio,
                      label: 'Ratio',
                      onTap: () {
                        const ratios = ['9:16', '16:9', '1:1'];
                        final next = ratios[
                            (ratios.indexOf(widget.project.aspectRatio) + 1) %
                                ratios.length];
                        setState(() => widget.project.aspectRatio = next);
                        _api.saveProject(widget.project);
                      },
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
