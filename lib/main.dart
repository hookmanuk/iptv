import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'channel.dart';
import 'channel_tile.dart';
import 'favorite_tile.dart';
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
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(56, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(56, 52),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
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

  /// Favourites and the channel browser are separate focus regions so that
  /// showing or hiding the browser can hand focus to the right place.
  final _homeScope = FocusScopeNode(debugLabel: 'favourites');
  final _browserScope = FocusScopeNode(debugLabel: 'browser');
  Channel? _selected;
  String? _group;
  bool _favoritesOnly = false;
  bool _busy = false;

  /// The full channel browser is a drawer over the favourites home.
  bool _browserOpen = false;

  /// Reorder mode is on, and the favourite index currently picked up.
  bool _reordering = false;
  int? _moving;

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
    _homeScope.dispose();
    _browserScope.dispose();
    super.dispose();
  }

  bool _isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

  void _setBrowserOpen(bool open) {
    setState(() {
      _browserOpen = open;
      if (open) _endReorder();
    });
    // The newly shown region has to build before it can take focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) (open ? _browserScope : _homeScope).requestFocus();
    });
  }

  void _endReorder() {
    _reordering = false;
    _moving = null;
  }

  void _play(Channel channel) {
    setState(() {
      _selected = channel;
      _endReorder();
      if (!_isWide(context)) _browserOpen = false;
    });
  }

  /// Moves the favourite shown at [from] to position [to], keeping it picked
  /// up so a remote or keyboard can carry on nudging it along.
  void _moveFavorite(int from, int to) {
    final favorites = widget.library.favoriteChannels;
    if (from < 0 || from >= favorites.length) return;
    final target = to.clamp(0, favorites.length - 1);
    if (target == from) return;
    _persist(
      widget.library.moveFavorite(
        favorites[from].url,
        favorites[target].url,
      ),
    );
    setState(() {
      if (_moving != null) _moving = target;
    });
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
        _endReorder();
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
        _endReorder();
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
        _endReorder();
        _search.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) => PopScope(
      // Back steps out of the layers one at a time before leaving the app.
      canPop:
          _moving == null &&
          !_reordering &&
          _selected == null &&
          !_browserOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_moving != null) {
          setState(() => _moving = null);
        } else if (_reordering) {
          setState(_endReorder);
        } else if (_selected != null) {
          setState(() => _selected = null);
        } else if (_browserOpen) {
          _setBrowserOpen(false);
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: _browserOpen,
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
            if (widget.library.channels.isNotEmpty)
              IconButton(
                key: const Key('browser-toggle'),
                tooltip: _browserOpen
                    ? 'Hide all channels'
                    : 'Show all channels',
                onPressed: () => _setBrowserOpen(!_browserOpen),
                icon: Icon(
                  _browserOpen
                      ? Icons.menu_open_rounded
                      : Icons.subject_rounded,
                ),
              ),
            PopupMenuButton<String>(
              key: const Key('add-channels-menu'),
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
                PopupMenuItem(
                  value: 'xtream',
                  child: Text('Xtream Codes login'),
                ),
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
                child: FocusTraversalGroup(
                  policy: ReadingOrderTraversalPolicy(),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final browser = FocusScope(
                        node: _browserScope,
                        child: _channelBrowser(),
                      );
                      if (widget.library.channels.isEmpty) {
                        return FocusScope(
                          node: _homeScope,
                          child: _emptyLibrary(),
                        );
                      }
                      if (constraints.maxWidth >= 900) {
                        return Row(
                          children: [
                            if (_browserOpen) ...[
                              SizedBox(
                                width: constraints.maxWidth >= 1400 ? 430 : 370,
                                child: browser,
                              ),
                              const VerticalDivider(width: 1),
                            ],
                            Expanded(
                              child: FocusScope(
                                node: _homeScope,
                                child: _selected == null
                                    ? _favoritesHome()
                                    : _watchArea(),
                              ),
                            ),
                          ],
                        );
                      }
                      // The browser covers a phone screen, so it replaces the
                      // home view rather than squeezing beside it.
                      if (_browserOpen) return browser;
                      return Column(
                        children: [
                          if (_selected != null)
                            SizedBox(
                              height: (constraints.maxWidth * 9 / 16 + 60)
                                  .clamp(150.0, constraints.maxHeight * 0.55),
                              child: _watchArea(compact: true),
                            ),
                          Expanded(
                            child: FocusScope(
                              node: _homeScope,
                              child: _favoritesHome(),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// The default view: every favourite as a tile, in the order the user chose.
  Widget _favoritesHome() {
    final favorites = widget.library.favoriteChannels;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 220).floor().clamp(2, 8);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _favoritesHeader(favorites.length)),
            if (favorites.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _noFavorites(),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    // Reorder mode adds a row of arrow buttons to each tile.
                    mainAxisExtent: _reordering ? 240 : 186,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    childCount: favorites.length,
                    // Without this the grid rebuilds a moved tile from
                    // scratch, dropping the focus that is carrying it.
                    findChildIndexCallback: (key) {
                      final url = (key as ValueKey<String>).value;
                      final index = favorites.indexWhere(
                        (channel) => channel.url == url,
                      );
                      return index < 0 ? null : index;
                    },
                    (context, index) {
                      final channel = favorites[index];
                      return FavoriteTile(
                        // Keyed by channel so a tile keeps its element, and so
                        // its focus, as reordering moves it through the grid.
                        key: ValueKey(channel.url),
                        channel: channel,
                        index: index,
                        columns: columns,
                        selected: _selected?.url == channel.url,
                        reordering: _reordering,
                        moving: _moving == index,
                        autofocus: index == 0,
                        onPlay: () => _play(channel),
                        onToggleFavorite: () =>
                            _persist(widget.library.toggleFavorite(channel)),
                        onPickUp: () => setState(() => _moving = index),
                        onDrop: () => setState(() => _moving = null),
                        onMoveBy: (delta) =>
                            _moveFavorite(index, index + delta),
                        onMoveHere: (from) => _moveFavorite(from, index),
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _favoritesHeader(int count) {
    final moving = _moving;
    final favorites = widget.library.favoriteChannels;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'FAVOURITES',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              letterSpacing: 2,
              color: Colors.white54,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            count == 0
                ? widget.library.sourceName
                : '$count channel${count == 1 ? '' : 's'} ready to watch',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
          ),
          if (count > 0) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('browse-all'),
                  onPressed: () => _setBrowserOpen(true),
                  icon: const Icon(Icons.subject_rounded),
                  label: const Text('All channels'),
                ),
                if (count > 1)
                  FilledButton.tonalIcon(
                    key: const Key('reorder-toggle'),
                    onPressed: () => setState(() {
                      if (_reordering) {
                        _endReorder();
                      } else {
                        _reordering = true;
                      }
                    }),
                    icon: Icon(
                      _reordering
                          ? Icons.check_rounded
                          : Icons.swap_horiz_rounded,
                    ),
                    label: Text(_reordering ? 'Done' : 'Reorder'),
                  ),
              ],
            ),
          ],
          if (_reordering)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                moving != null && moving < favorites.length
                    ? 'Moving ${favorites[moving].name}. Use the arrows to '
                          'place it, then press OK to drop it.'
                    : 'Select a channel to pick it up, then move it with the '
                          'arrows. You can also drag a tile, or use the '
                          '‹ › buttons.',
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }

  Widget _noFavorites() => Center(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.star_rounded, size: 48, color: Color(0xFF8AE8BE)),
          const SizedBox(height: 16),
          const Text(
            'Pin the channels you watch most',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          const Text(
            'Star a channel in your full list and it appears here, ready to '
            'open in one press.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, height: 1.5),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            key: const Key('browse-all-empty'),
            autofocus: true,
            onPressed: () => _setBrowserOpen(true),
            icon: const Icon(Icons.subject_rounded),
            label: const Text('Browse all channels'),
          ),
        ],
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
              (!_favoritesOnly || library.isFavorite(channel.url)) &&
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'ALL CHANNELS',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          letterSpacing: 2,
                          color: Colors.white54,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('browser-hide'),
                      tooltip: 'Hide all channels',
                      onPressed: () => _setBrowserOpen(false),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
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
        if (visible.isEmpty)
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
              return ChannelTile(
                channel: channel,
                selected: active,
                favorite: library.isFavorite(channel.url),
                autofocus: index == 0,
                onToggleFavorite: () =>
                    _persist(library.toggleFavorite(channel)),
                onPlay: () => _play(channel),
              );
            },
          ),
      ],
    );
  }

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
            autofocus: true,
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

  /// Only built with a channel selected; the home view fills the space
  /// otherwise.
  Widget _watchArea({bool compact = false}) {
    final channel = _selected!;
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
                  tooltip: widget.library.isFavorite(channel.url)
                      ? 'Remove favourite'
                      : 'Add favourite',
                  onPressed: () =>
                      _persist(widget.library.toggleFavorite(channel)),
                  icon: Icon(
                    widget.library.isFavorite(channel.url)
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: widget.library.isFavorite(channel.url)
                        ? const Color(0xFF8AE8BE)
                        : Colors.white38,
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
