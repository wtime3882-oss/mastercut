import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/project_model.dart';
import '../services/api_service.dart';
import 'editor_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final ApiService _api = ApiService();
  final ImagePicker _picker = ImagePicker();
  int _tabIndex = 0;
  bool _loading = false;
  bool _showAllTools = false;
  String? _error;
  List<MastecutProject> _drafts = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadDrafts();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      _loadDrafts();
    }
  }

  Future<void> _loadDrafts() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _api.fetchProjects();
      if (!mounted) return;
      setState(() => _drafts = list);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'Cloud server connect karein (top-right Cloud icon).',
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createNewProject({
    String aspect = '9:16',
    String filter = 'none',
    String initialText = '',
  }) async {
    final picked = await _picker.pickVideo(source: ImageSource.gallery);
    if (picked == null || !mounted) return;

    setState(() => _loading = true);
    try {
      final media = await _api.uploadVideo(picked.path);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final project = MastecutProject(
        id: 'proj_$nowMs',
        title: 'Edit ${_drafts.length + 1}',
        aspectRatio: aspect,
        filterPreset: filter,
        overlayText: initialText,
        clips: [
          VideoClipItem(
            id: 'clip_$nowMs',
            serverFilename: media.filename,
            displayName: picked.name,
            startSec: 0.0,
            endSec: media.durationSec > 0.5 ? media.durationSec : 5.0,
          ),
        ],
      );
      await _api.saveProject(project);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => EditorScreen(project: project)),
      );
      await _loadDrafts();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload error: $e')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openServerSettings() async {
    final current = await _api.getBaseUrl();
    if (!mounted) return;
    final controller = TextEditingController(text: current);
    final savedUrl = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('MasterCut Cloud Server URL'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://example.com',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (savedUrl != null) {
      await _api.setBaseUrl(savedUrl);
      await _loadDrafts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'MasterCut',
          style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 0.4),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.cloud_sync_outlined),
            tooltip: 'Cloud Server Settings',
            onPressed: _openServerSettings,
          ),
        ],
      ),
      body: _tabIndex == 0 ? _buildEditTab() : _buildTemplatesTab(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.movie_edit), label: 'Edit'),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_mosaic),
            label: 'Templates',
          ),
        ],
      ),
    );
  }

  Widget _buildEditTab() {
    return RefreshIndicator(
      onRefresh: _loadDrafts,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: _loading ? null : () => _createNewProject(),
            icon: const Icon(Icons.add_circle_outline, size: 26),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _loading ? 'Uploading to Cloud...' : 'New Project',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF06B6D4),
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Quick Tools',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              TextButton(
                onPressed: () => setState(() => _showAllTools = !_showAllTools),
                child: Text(_showAllTools ? 'Less' : 'More'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.crop_portrait, size: 18),
                label: const Text('9:16 Reels'),
                onPressed: _loading ? null : () => _createNewProject(aspect: '9:16'),
              ),
              ActionChip(
                avatar: const Icon(Icons.crop_landscape, size: 18),
                label: const Text('16:9 YouTube'),
                onPressed: _loading ? null : () => _createNewProject(aspect: '16:9'),
              ),
              ActionChip(
                avatar: const Icon(Icons.palette_outlined, size: 18),
                label: const Text('Vivid Grade'),
                onPressed: _loading ? null : () => _createNewProject(filter: 'vivid'),
              ),
              if (_showAllTools) ...[
                ActionChip(
                  avatar: const Icon(Icons.crop_square, size: 18),
                  label: const Text('1:1 Square'),
                  onPressed: _loading ? null : () => _createNewProject(aspect: '1:1'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.closed_caption_outlined, size: 18),
                  label: const Text('Title Edit'),
                  onPressed: _loading
                      ? null
                      : () => _createNewProject(initialText: 'Your Caption'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.filter_b_and_w, size: 18),
                  label: const Text('B&W Story'),
                  onPressed: _loading ? null : () => _createNewProject(filter: 'bw'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'Cloud Drafts',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (_error != null)
            Card(
              color: const Color(0xFF1F2937),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.amberAccent),
                ),
              ),
            ),
          if (_drafts.isEmpty && !_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('Abhi koi cloud draft nahi hai. New Project dabayein.'),
              ),
            ),
          ..._drafts.map(
            (proj) => Card(
              color: const Color(0xFF161B22),
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(
                  Icons.video_file_outlined,
                  color: Color(0xFF06B6D4),
                ),
                title: Text(proj.title),
                subtitle: Text(
                  '${proj.clips.length} clips • ${proj.aspectRatio} • ${proj.resolution}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => EditorScreen(project: proj)),
                  );
                  await _loadDrafts();
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTemplatesTab() {
    const List<Map<String, String>> presets = [
      {'name': 'Reels Vivid Boost', 'ratio': '9:16', 'filter': 'vivid'},
      {'name': 'Classic B&W Story', 'ratio': '9:16', 'filter': 'bw'},
      {'name': 'Warm Travel Vlog', 'ratio': '16:9', 'filter': 'warm'},
      {'name': 'Square Clean Cut', 'ratio': '1:1', 'filter': 'none'},
    ];
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: presets.length,
      itemBuilder: (_, i) {
        final item = presets[i];
                final name = item['name'] ?? 'Template';
        final ratio = item['ratio'] ?? '9:16';
        final filter = item['filter'] ?? 'none';
        return Card(
          color: const Color(0xFF161B22),
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            leading: const Icon(Icons.auto_fix_high, color: Color(0xFF06B6D4)),
            title: Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text('Ratio: $ratio • Filter: ${filter.toUpperCase()}'),
            trailing: FilledButton(
              onPressed: _loading
                  ? null
                  : () => _createNewProject(aspect: ratio, filter: filter),
              child: const Text('Use'),
            ),
          ),
        );
      },
    );
  }
}
