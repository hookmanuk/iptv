import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'channel.dart';
import 'library.dart';
import 'playback.dart';
import 'xtream_api.dart';
import 'xtream_login_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  runApp(TunerApp(library: Library(preferences)));
}

class TunerApp extends StatelessWidget {
  const TunerApp({super.key, required this.library, this.xtreamLoader});
  final Library library;
  final XtreamLoader? xtreamLoader;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Tuner IPTV',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF8AE8BE),
        brightness: Brightness.dark,
        primary: const Color(0xFF8AE8BE),
        surface: const Color(0xFF141A23),
      ),
      scaffoldBackgroundColor: const Color(0xFF0C1017),
      useMaterial3: true,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF1C2430),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    ),
    home: HomeScreen(library: library, xtreamLoader: xtreamLoader),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.library, this.xtreamLoader});
  final Library library;
  final XtreamLoader? xtreamLoader;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();
  Channel? _selected;
  String? _group;
  bool _favoritesOnly = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.library.loadError != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _message(widget.library.loadError!),
      );
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _persist(Future<void> operation) async {
    try {
      await operation;
    } catch (_) {
      _message(
        'Your changes could not be saved. They will be lost when the app closes.',
      );
    }
  }

  Future<String?> _askUrl({required bool playlist}) async {
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(playlist ? 'Import a playlist' : 'Open a stream'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  playlist
                      ? 'Paste the M3U playlist URL from your provider. Importing replaces your current channel list.'
                      : 'Paste an HTTP or HTTPS video URL. This adds the stream to your library.',
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'URL',
                    hintText: 'https://…',
                  ),
                  validator: (value) => networkUri(value ?? '') == null
                      ? 'Enter a valid HTTP or HTTPS URL.'
                      : null,
                  onFieldSubmitted: (_) {
                    if (form.currentState!.validate()) {
                      Navigator.pop(context, controller.text.trim());
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: Text(playlist ? 'Import' : 'Open'),
          ),
        ],
      ),
    );
    // Dialog transition can briefly retain its text field after pop.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();
    return result;
  }

  Future<void> _import({required bool fromFile}) async {
    if (_busy) return;
    String? url;
    if (!fromFile) {
      url = await _askUrl(playlist: true);
      if (url == null || !mounted) return;
    }
    setState(() => _busy = true);
    final client = http.Client();
    try {
      String contents;
      String name;
      Uri? base;
      const maxBytes = 10 * 1024 * 1024;
      if (fromFile) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['m3u', 'm3u8'],
          withData: true,
        );
        if (result == null) return;
        final file = result.files.single;
        if (file.size > maxBytes) {
          throw const FormatException('Choose a playlist smaller than 10 MB.');
        }
        final bytes = file.bytes ?? await File(file.path!).readAsBytes();
        contents = utf8.decode(bytes, allowMalformed: true);
        name = file.name;
      } else {
        base = Uri.parse(url!);
        final response = await client
            .send(http.Request('GET', base))
            .timeout(const Duration(seconds: 20));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw FormatException(
            'The playlist server returned HTTP ${response.statusCode}.',
          );
        }
        final bytes = <int>[];
        await (() async {
          await for (final chunk in response.stream) {
            bytes.addAll(chunk);
            if (bytes.length > maxBytes) {
              throw const FormatException(
                'Choose a playlist smaller than 10 MB.',
              );
            }
          }
        })().timeout(const Duration(seconds: 30));
        contents = utf8.decode(bytes, allowMalformed: true);
        name = base.host;
      }
      final channels = parseM3u(contents, base: base);
      if (!mounted) return;
      setState(() {
        _selected = null;
        _group = null;
        _favoritesOnly = false;
        _search.clear();
      });
      await _persist(widget.library.replace(channels, name));
      _message('${channels.length} channels imported.');
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message(
        'Unable to import the playlist. Check the URL, file, or internet connection.',
      );
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importXtream() async {
    if (_busy) return;

    try {
      final result = await showDialog<XtreamImport>(
        context: context,
        barrierDismissible: false,
        builder: (_) => XtreamLoginDialog(loader: widget.xtreamLoader),
      );
      if (!mounted || result == null) return;
      setState(() {
        _busy = true;
        _selected = null;
        _group = null;
        _favoritesOnly = false;
        _search.clear();
      });
      await _persist(
        widget.library.replace(result.channels, result.sourceName),
      );
      _message('${result.channels.length} live channels imported.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openStream() async {
    final url = await _askUrl(playlist: false);
    if (url == null || !mounted) return;
    final channel = Channel(
      name: 'Stream ${widget.library.channels.length + 1}',
      url: url,
      group: 'Direct streams',
    );
    await _persist(widget.library.add(channel));
    if (mounted) {
      setState(() {
        _selected = channel;
        _favoritesOnly = false;
        _group = null;
        _search.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) => Scaffold(
      resizeToAvoidBottomInset: _selected == null,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C1017),
        toolbarHeight: 76,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sensors, color: Color(0xFF8AE8BE)),
            SizedBox(width: 12),
            Text(
              'TUNER',
              style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 3),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            enabled: !_busy,
            tooltip: 'Add channels',
            icon: const Icon(Icons.add_circle_outline),
            onSelected: (value) {
              if (value == 'xtream') {
                _importXtream();
              } else if (value == 'stream') {
                _openStream();
              } else {
                _import(fromFile: value == 'file');
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'xtream', child: Text('Xtream Codes login')),
              PopupMenuItem(value: 'url', child: Text('Import playlist URL')),
              PopupMenuItem(value: 'file', child: Text('Import M3U file')),
              PopupMenuItem(value: 'stream', child: Text('Open stream')),
            ],
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 900) {
                    return Row(
                      children: [
                        SizedBox(width: 350, child: _channelBrowser()),
                        const VerticalDivider(width: 1),
                        Expanded(child: _watchArea()),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      if (_selected != null)
                        SizedBox(
                          height: (constraints.maxWidth * 9 / 16 + 60).clamp(
                            150.0,
                            constraints.maxHeight * 0.55,
                          ),
                          child: _watchArea(compact: true),
                        ),
                      Expanded(child: _channelBrowser()),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _channelBrowser() {
    final library = widget.library;
    final groups =
        library.channels.map((channel) => channel.group).toSet().toList()
          ..sort();
    final query = _search.text.toLowerCase().trim();
    final visible = library.channels
        .where(
          (channel) =>
              (!_favoritesOnly || library.favorites.contains(channel.url)) &&
              (_group == null || channel.group == _group) &&
              (channel.name.toLowerCase().contains(query) ||
                  channel.group.toLowerCase().contains(query)),
        )
        .toList();
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'YOUR CHANNELS',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    letterSpacing: 2,
                    color: Colors.white54,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  library.sourceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'Search channels',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text('All ${library.channels.length}'),
                      selected: !_favoritesOnly,
                      onSelected: (_) => setState(() => _favoritesOnly = false),
                    ),
                    ChoiceChip(
                      label: const Text('Favourites'),
                      selected: _favoritesOnly,
                      onSelected: (_) => setState(() => _favoritesOnly = true),
                    ),
                  ],
                ),
                if (groups.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(_group),
                      initialValue: groups.contains(_group) ? _group : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String>(
                          value: null,
                          child: Text('All categories'),
                        ),
                        ...groups.map(
                          (group) => DropdownMenuItem(
                            value: group,
                            child: Text(group, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ],
                      onChanged: (value) => setState(() => _group = value),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (library.channels.isEmpty)
          SliverFillRemaining(hasScrollBody: false, child: _emptyLibrary())
        else if (visible.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No matching channels. Try another filter.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final channel = visible[index];
              final active = _selected?.url == channel.url;
              return ListTile(
                selected: active,
                selectedTileColor: const Color(0xFF1B332F),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 4,
                ),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: channel.logo == null
                        ? _channelIcon()
                        : Image.network(
                            channel.logo!,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => _channelIcon(),
                          ),
                  ),
                ),
                title: Text(
                  channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  channel.group,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: library.favorites.contains(channel.url)
                      ? 'Remove favourite'
                      : 'Add favourite',
                  onPressed: () => _persist(library.toggleFavorite(channel)),
                  icon: Icon(
                    library.favorites.contains(channel.url)
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: library.favorites.contains(channel.url)
                        ? const Color(0xFF8AE8BE)
                        : Colors.white38,
                  ),
                ),
                onTap: () => setState(() => _selected = channel),
              );
            },
          ),
      ],
    );
  }

  Widget _channelIcon() => const ColoredBox(
    color: Color(0xFF202A36),
    child: Icon(Icons.tv_rounded, size: 22, color: Colors.white54),
  );

  Widget _emptyLibrary() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.playlist_add_rounded,
            size: 48,
            color: Color(0xFF8AE8BE),
          ),
          const SizedBox(height: 16),
          const Text(
            'Your next channel starts here',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          const Text(
            'Add your provider’s playlist to browse and watch. Your library stays on this device.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, height: 1.5),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _busy ? null : _importXtream,
            icon: const Icon(Icons.login),
            label: const Text('Xtream Codes login'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy ? null : () => _import(fromFile: false),
            icon: const Icon(Icons.link),
            label: const Text('Add playlist URL'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy ? null : () => _import(fromFile: true),
            icon: const Icon(Icons.folder_open),
            label: const Text('Choose M3U file'),
          ),
        ],
      ),
    ),
  );

  Widget _watchArea({bool compact = false}) {
    final channel = _selected;
    if (channel == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  color: const Color(0xFF172821),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: const Icon(
                  Icons.live_tv_rounded,
                  size: 64,
                  color: Color(0xFF8AE8BE),
                ),
              ),
              const SizedBox(height: 28),
              const Text(
                'A little less browsing.\nA little more watching.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Select a channel from your library to get started.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.all(compact ? 0 : 24),
      child: Column(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(compact ? 0 : 16),
              child: Playback(channel: channel),
            ),
          ),
          SizedBox(
            height: 60,
            child: Row(
              children: [
                const SizedBox(width: 12),
                const Icon(Icons.play_circle_outline, color: Color(0xFF8AE8BE)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: 'Close player',
                  onPressed: () => setState(() => _selected = null),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
