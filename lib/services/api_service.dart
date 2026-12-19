import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/project_model.dart';

class UploadedMedia {
  UploadedMedia({
    required this.filename,
    required this.durationSec,
    required this.streamUrl,
    required this.kind,
  });

  final String filename;
  final double durationSec;
  final String streamUrl;
  final String kind;
}

class ApiService {
  static const String _draftsKey = 'mastercut_local_drafts_v1';

  Future<String> getBaseUrl() async => 'local://phone-storage';

  Future<void> setBaseUrl(String url) async {}

  bool fileExists(String path) {
    final cleaned = path.trim();
    if (cleaned.isEmpty) return false;
    try {
      return File(cleaned).existsSync();
    } catch (_) {
      return false;
    }
  }

  bool _pruneProject(MastecutProject project) {
    final beforeClips = project.clips.length;
    final beforeAudio = project.audioTracks.length;
    project.clips.removeWhere((c) => !fileExists(c.serverFilename));
    project.audioTracks.removeWhere((a) => !fileExists(a.serverFilename));
    return project.clips.length != beforeClips ||
        project.audioTracks.length != beforeAudio;
  }

  Future<List<MastecutProject>> _readRawProjects(
    SharedPreferences prefs,
  ) async {
    final raw = prefs.getString(_draftsKey);
    if (raw == null || raw.isEmpty) return <MastecutProject>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <MastecutProject>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(MastecutProject.fromJson)
          .toList();
    } catch (_) {
      return <MastecutProject>[];
    }
  }

  Future<List<MastecutProject>> fetchProjects() async {
    final prefs = await SharedPreferences.getInstance();
    final allProjects = await _readRawProjects(prefs);
    final validProjects = <MastecutProject>[];
    bool changed = false;

    for (final proj in allProjects) {
      if (_pruneProject(proj)) {
        changed = true;
      }
      if (proj.clips.isNotEmpty) {
        validProjects.add(proj);
      } else {
        changed = true;
      }
    }

    if (changed) {
      await prefs.setString(
        _draftsKey,
        jsonEncode(validProjects.map((p) => p.toJson()).toList()),
      );
    }
    return validProjects;
  }

  Future<void> saveProject(MastecutProject project) async {
    final prefs = await SharedPreferences.getInstance();
    _pruneProject(project);

    final existing = await _readRawProjects(prefs);
    final updated = <MastecutProject>[];

    if (project.clips.isNotEmpty) {
      project.updatedAtIso = DateTime.now().toIso8601String();
      updated.add(project);
    }

    for (final item in existing) {
      if (item.id == project.id) continue;
      _pruneProject(item);
      if (item.clips.isNotEmpty) {
        updated.add(item);
      }
    }

    await prefs.setString(
      _draftsKey,
      jsonEncode(updated.map((p) => p.toJson()).toList()),
    );
  }

  Future<UploadedMedia> uploadMedia(
    String filePath, {
    String kind = 'video',
  }) async {
    if (!fileExists(filePath)) {
      throw Exception('Selected file gallery mein nahi mili.');
    }
    return UploadedMedia(
      filename: filePath,
      durationSec: 10.0,
      streamUrl: filePath,
      kind: kind,
    );
  }

  Future<UploadedMedia> uploadVideo(String filePath) =>
      uploadMedia(filePath, kind: 'video');

  Future<String> startRender(MastecutProject project) async {
    await saveProject(project);
    return project.clips.isNotEmpty ? project.clips.first.serverFilename : '';
  }

  Future<Map<String, dynamic>> pollRenderStatus(String jobId) async {
    return {
      'status': 'done',
      'output_url': jobId,
    };
  }
}
