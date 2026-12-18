import 'dart:convert';
import 'package:http/http.dart' as http;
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
  final String kind; // video or audio
}

class ApiService {
  static const String _baseUrlKey = 'mastecut_server_url';
  static const String _deviceIdKey = 'mastecut_device_id';
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: ' https://mastercut.onrender.com ',
  );

  String _normalizeUrl(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return defaultBaseUrl;
    if (cleaned.startsWith('http://') || cleaned.startsWith('https://')) {
      return cleaned;
    }
    return 'https://$cleaned';
  }

  Future<String> getBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_baseUrlKey);
    if (saved != null && saved.trim().isNotEmpty) {
      return _normalizeUrl(saved);
    }
    return _normalizeUrl(defaultBaseUrl);
  }

  Future<void> setBaseUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_baseUrlKey, _normalizeUrl(url));
  }

  Future<String> getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = 'mc_${DateTime.now().millisecondsSinceEpoch}';
    await prefs.setString(_deviceIdKey, generated);
    return generated;
  }

  Future<List<MastecutProject>> fetchProjects() async {
    final base = await getBaseUrl();
    final deviceId = await getDeviceId();
    final uri = Uri.parse('$base/api/projects/$deviceId');
    final res = await http.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Projects load failed (${res.statusCode})');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Invalid server response');
    }
    final rawList = decoded['projects'];
    if (rawList is! List) return <MastecutProject>[];
    return rawList
        .whereType<Map<String, dynamic>>()
        .map(MastecutProject.fromJson)
        .toList();
  }

  Future<void> saveProject(MastecutProject project) async {
    final base = await getBaseUrl();
    final deviceId = await getDeviceId();
    project.updatedAtIso = DateTime.now().toIso8601String();
    final uri = Uri.parse('$base/api/projects/$deviceId');
    final res = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(project.toJson()),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Cloud sync failed (${res.statusCode})');
    }
  }

  Future<UploadedMedia> uploadMedia(
    String filePath, {
    String kind = 'video',
  }) async {
    final base = await getBaseUrl();
    final uri = Uri.parse('$base/api/upload');
    final req = http.MultipartRequest('POST', uri)
      ..fields['kind'] = kind
      ..files.add(await http.MultipartFile.fromPath('file', filePath));
    final streamed = await req.send().timeout(const Duration(minutes: 3));
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode != 200) {
      throw Exception('Upload failed (${streamed.statusCode}): $body');
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Invalid upload response');
    }
    final filename = (decoded['filename'] ?? '').toString();
    if (filename.isEmpty) {
      throw Exception('Server did not return filename');
    }
    final rawDur = decoded['duration_sec'];
    final duration = rawDur is num ? rawDur.toDouble() : 5.0;
    return UploadedMedia(
      filename: filename,
      durationSec: duration > 0.2 ? duration : 0.5,
      streamUrl: '$base/media/uploads/$filename',
      kind: kind,
    );
  }

  Future<UploadedMedia> uploadVideo(String filePath) =>
      uploadMedia(filePath, kind: 'video');

  Future<String> startRender(MastecutProject project) async {
    final base = await getBaseUrl();
    final uri = Uri.parse('$base/api/render');
    final res = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(project.toJson()),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw Exception('Render start failed (${res.statusCode}): ${res.body}');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic> || decoded['job_id'] == null) {
      throw Exception('Render job id missing');
    }
    return decoded['job_id'].toString();
  }

  Future<Map<String, dynamic>> pollRenderStatus(String jobId) async {
    final base = await getBaseUrl();
    final uri = Uri.parse('$base/api/render/$jobId');
    final res = await http.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Status check failed (${res.statusCode})');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Invalid status response');
    }
    return decoded;
  }
}
