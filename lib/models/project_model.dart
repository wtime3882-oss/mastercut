double _asDouble(dynamic value, double fallback) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

class VideoClipItem {
  VideoClipItem({
    required this.id,
    required this.serverFilename,
    required this.displayName,
    required this.startSec,
    required this.endSec,
    this.speed = 1.0,
    this.volume = 1.0,
    this.muted = false,
    this.reverse = false,
    this.transition = 'none',
    this.blendMode = 'normal',
    this.opacity = 1.0,
  });

  final String id;
  final String serverFilename;
  final String displayName;
  double startSec;
  double endSec;
  double speed;
  double volume;
  bool muted;
  bool reverse;
  String transition;
  String blendMode;
  double opacity;

  double get durationSec =>
      ((endSec - startSec) / speed.clamp(0.1, 100.0)).clamp(0.1, 3600.0);

  Map<String, dynamic> toJson() => {
        'id': id,
        'server_filename': serverFilename,
        'display_name': displayName,
        'start_sec': double.parse(startSec.toStringAsFixed(2)),
        'end_sec': double.parse(endSec.toStringAsFixed(2)),
        'speed': double.parse(speed.clamp(0.1, 100.0).toStringAsFixed(2)),
        'volume': double.parse(volume.clamp(0.0, 2.0).toStringAsFixed(2)),
        'muted': muted,
        'reverse': reverse,
        'transition': transition,
        'blend_mode': blendMode,
        'opacity': double.parse(opacity.clamp(0.0, 1.0).toStringAsFixed(2)),
      };

  factory VideoClipItem.fromJson(Map<String, dynamic> json) {
    final start = _asDouble(json['start_sec'], 0.0).clamp(0.0, 86400.0);
    final rawEnd = _asDouble(json['end_sec'], start + 5.0);
    return VideoClipItem(
      id: (json['id'] ?? '').toString(),
      serverFilename: (json['server_filename'] ?? '').toString(),
      displayName: (json['display_name'] ?? 'Clip').toString(),
      startSec: start,
      endSec: rawEnd > start ? rawEnd : start + 0.5,
      speed: _asDouble(json['speed'], 1.0).clamp(0.1, 100.0),
      volume: _asDouble(json['volume'], 1.0).clamp(0.0, 2.0),
      muted: json['muted'] == true,
      reverse: json['reverse'] == true,
      transition: (json['transition'] ?? 'none').toString(),
      blendMode: (json['blend_mode'] ?? 'normal').toString(),
      opacity: _asDouble(json['opacity'], 1.0).clamp(0.0, 1.0),
    );
  }
}

class AudioTrackItem {
  AudioTrackItem({
    required this.id,
    required this.serverFilename,
    required this.title,
    this.category = 'music',
    this.timelineOffsetSec = 0.0,
    this.volume = 0.8,
    this.fadeInSec = 0.0,
    this.fadeOutSec = 0.0,
    this.muted = false,
  });

  final String id;
  final String serverFilename;
  final String title;
  String category;
  double timelineOffsetSec;
  double volume;
  double fadeInSec;
  double fadeOutSec;
  bool muted;

  Map<String, dynamic> toJson() => {
        'id': id,
        'server_filename': serverFilename,
        'title': title,
        'category': category,
        'timeline_offset_sec':
            double.parse(timelineOffsetSec.clamp(0.0, 86400.0).toStringAsFixed(2)),
        'volume': double.parse(volume.clamp(0.0, 2.0).toStringAsFixed(2)),
        'fade_in_sec': double.parse(fadeInSec.clamp(0.0, 10.0).toStringAsFixed(2)),
        'fade_out_sec': double.parse(fadeOutSec.clamp(0.0, 10.0).toStringAsFixed(2)),
        'muted': muted,
      };

  factory AudioTrackItem.fromJson(Map<String, dynamic> json) => AudioTrackItem(
        id: (json['id'] ?? '').toString(),
        serverFilename: (json['server_filename'] ?? '').toString(),
        title: (json['title'] ?? 'Audio').toString(),
        category: (json['category'] ?? 'music').toString(),
        timelineOffsetSec:
            _asDouble(json['timeline_offset_sec'], 0.0).clamp(0.0, 86400.0),
        volume: _asDouble(json['volume'], 0.8).clamp(0.0, 2.0),
        fadeInSec: _asDouble(json['fade_in_sec'], 0.0).clamp(0.0, 10.0),
        fadeOutSec: _asDouble(json['fade_out_sec'], 0.0).clamp(0.0, 10.0),
        muted: json['muted'] == true,
      );
}

class MastecutProject {
  MastecutProject({
    required this.id,
    required this.title,
    required this.aspectRatio,
    required this.clips,
    List<AudioTrackItem>? audioTracks,
    this.overlayText = '',
    this.filterPreset = 'none',
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.vignette = 0.0,
    this.duckingEnabled = false,
    this.duckAmountDb = 9.0,
    this.mainTrackMagnet = true,
    this.autoSnap = true,
    this.defaultEndingCard = false,
    this.resolution = '1080p',
    this.fps = 30,
    this.codec = 'h264',
    this.updatedAtIso = '',
  }) : audioTracks = audioTracks ?? [];

  final String id;
  String title;
  String aspectRatio;
  List<VideoClipItem> clips;
  List<AudioTrackItem> audioTracks;
  String overlayText;
  String filterPreset;
  double brightness;
  double contrast;
  double saturation;
  double vignette;
  bool duckingEnabled;
  double duckAmountDb;
  bool mainTrackMagnet;
  bool autoSnap;
  bool defaultEndingCard;
  String resolution;
  int fps;
  String codec;
  String updatedAtIso;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'aspect_ratio': aspectRatio,
        'clips': clips.map((c) => c.toJson()).toList(),
        'audio_tracks': audioTracks.map((a) => a.toJson()).toList(),
        'overlay_text': overlayText,
        'filter_preset': filterPreset,
        'brightness': double.parse(brightness.clamp(-0.5, 0.5).toStringAsFixed(2)),
        'contrast': double.parse(contrast.clamp(0.5, 2.0).toStringAsFixed(2)),
        'saturation': double.parse(saturation.clamp(0.0, 2.0).toStringAsFixed(2)),
        'vignette': double.parse(vignette.clamp(-1.0, 1.0).toStringAsFixed(2)),
        'ducking_enabled': duckingEnabled,
        'duck_amount_db':
            double.parse(duckAmountDb.clamp(0.0, 24.0).toStringAsFixed(1)),
        'main_track_magnet': mainTrackMagnet,
        'auto_snap': autoSnap,
        'default_ending_card': defaultEndingCard,
        'resolution': resolution,
        'fps': fps,
        'codec': codec,
        'updated_at': updatedAtIso,
      };

  factory MastecutProject.fromJson(Map<String, dynamic> json) {
    final rawClips = json['clips'];
    final rawAudio = json['audio_tracks'];
    return MastecutProject(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Untitled Edit').toString(),
      aspectRatio: (json['aspect_ratio'] ?? '9:16').toString(),
      clips: rawClips is List
          ? rawClips
              .whereType<Map<String, dynamic>>()
              .map(VideoClipItem.fromJson)
              .toList()
          : <VideoClipItem>[],
      audioTracks: rawAudio is List
          ? rawAudio
              .whereType<Map<String, dynamic>>()
              .map(AudioTrackItem.fromJson)
              .toList()
          : <AudioTrackItem>[],
      overlayText: (json['overlay_text'] ?? '').toString(),
      filterPreset: (json['filter_preset'] ?? 'none').toString(),
      brightness: _asDouble(json['brightness'], 0.0).clamp(-0.5, 0.5),
      contrast: _asDouble(json['contrast'], 1.0).clamp(0.5, 2.0),
      saturation: _asDouble(json['saturation'], 1.0).clamp(0.0, 2.0),
      vignette: _asDouble(json['vignette'], 0.0).clamp(-1.0, 1.0),
      duckingEnabled: json['ducking_enabled'] == true,
      duckAmountDb: _asDouble(json['duck_amount_db'], 9.0).clamp(0.0, 24.0),
      mainTrackMagnet: json['main_track_magnet'] != false,
      autoSnap: json['auto_snap'] != false,
      defaultEndingCard: json['default_ending_card'] == true,
      resolution: (json['resolution'] ?? '1080p').toString(),
      fps: _asDouble(json['fps'], 30).round(),
      codec: (json['codec'] ?? 'h264').toString(),
      updatedAtIso: (json['updated_at'] ?? '').toString(),
    );
  }
}
