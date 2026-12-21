import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'card_font_size.dart';
import 'library.dart';
import 'sync.dart';
import 'system_channel.dart';

/// Where release builds are published. The package is published zipped: an
/// APK keeps its native libraries uncompressed, so the archive is a good deal
/// smaller to pull down over a home connection.
const updateUrl =
    'https://hookmanstatic.blob.core.windows.net/html/iptv/app-release.zip';

/// Published beside the package, so the installed build can be compared
/// against the latest one without downloading it first.
const versionUrl =
    'https://hookmanstatic.blob.core.windows.net/html/iptv/version.json';

/// What the release location says the newest build is.
class ReleaseInfo {
  const ReleaseInfo({required this.version, required this.build, this.notes});

  final String version;

  /// The build number, which is what decides whether an update is newer;
  /// it matches the `+n` in pubspec and Android's versionCode.
  final int build;
  final String? notes;

  static ReleaseInfo? fromJson(Object? value) {
    if (value is! Map) return null;
    final version = value['version']?.toString().trim();
    final build = int.tryParse(value['build']?.toString() ?? '');
    if (version == null || version.isEmpty || build == null) return null;
    final notes = value['notes']?.toString().trim();
    return ReleaseInfo(
      version: version,
      build: build,
      notes: notes == null || notes.isEmpty ? null : notes,
    );
  }
}

/// Reads the published release details. Replaceable for tests.
typedef ReleaseChecker = Future<ReleaseInfo?> Function();

/// Downloads the update, reporting progress from 0 to 1, and returns the
/// package ready to install — or null if [cancelled] went true part-way
/// through. Replaceable for tests.
typedef UpdateDownloader =
    Future<String?> Function(
      void Function(double progress) onProgress,
      bool Function() cancelled,
    );

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.library,
    this.downloader,
    this.installer,
    this.checker,
    this.sync,
  });

  /// Holds the viewer's preferences as well as the playlist.
  final Library library;

  /// Shown, and offered to run, only for an Xtream login: a playlist has no
  /// user to sync for.
  final LibrarySync? sync;
  final UpdateDownloader? downloader;
  final Future<InstallOutcome> Function(String path)? installer;
  final ReleaseChecker? checker;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _Stage {
  idle,
  downloading,

  /// The package is on disk and nothing else will happen to it until the
  /// viewer presses Install. Android will not start an installer that no
  /// gesture of theirs led to, so chaining the two together silently did
  /// nothing on some boxes; they are two presses now.
  downloaded,
  installing,
  done,

  /// The package is downloaded and the permission screen is open in front of
  /// it. Coming back to the app installs it.
  waitingForPermission,
  failed,
}

enum _Check { checking, upToDate, available, failed }

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  String _version = '';
  int _installedBuild = 0;
  _Check _check = _Check.checking;
  bool _checkFailed = false;
  ReleaseInfo? _latest;
  _Stage _stage = _Stage.idle;
  double _progress = 0;
  String? _message;
  bool _cancelRequested = false;
  bool _deleting = false;
  String? _deleteError;

  /// The downloaded package, kept while the viewer is away granting the
  /// permission that will let it be installed.
  String? _pendingInstall;

  /// The refresh rates the display offers. Empty where the host cannot switch
  /// modes at all, which is where the choice is not offered.
  List<double> _refreshRates = const [];

  /// The panel outgrows a television's dialog, so the update's progress and
  /// its outcome are added below the fold. Each step scrolls them into view.
  final _scroll = ScrollController();

  /// Download, Cancel and Check again share this node. Install has a separate
  /// destination so replacing those controls cannot detach its focus.
  final _actionFocus = FocusNode(debugLabel: 'update action');
  // Install replaces the keyed Cancel/Download button. Giving it its own
  // node prevents the outgoing button from detaching the incoming focus.
  final _installFocus = FocusNode(debugLabel: 'install update');

  /// A check that failed leaves the update available to try anyway: a missing
  /// version file should not be able to block updating altogether.
  bool get _canUpdate =>
      SystemChannel.isSupported() &&
      (_check == _Check.available || _check == _Check.failed);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final pending = _pendingInstall;
    if (pending != null && _stage == _Stage.downloaded) {
      _focusAction();
      return;
    }
    // Back from the permission screen with a package still waiting: install
    // it rather than making the viewer press Update a second time.
    if (pending == null || _stage != _Stage.waitingForPermission) return;
    unawaited(_install(pending));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Independent of each other: a slow version lookup must not hold up the
    // check, and either one arriving re-decides what to offer.
    unawaited(_readVersion());
    unawaited(_checkForUpdate());
    unawaited(_readRefreshRates());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _actionFocus.dispose();
    _installFocus.dispose();
    super.dispose();
  }

  /// Hands the focus to the update's button once the stage that replaced it
  /// has been built.
  void _focusAction() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focus = _pendingInstall != null && _stage != _Stage.downloading
          ? _installFocus
          : _actionFocus;
      if (focus.context?.mounted ?? false) focus.requestFocus();
    });
  }

  /// Brings the end of the panel into view, where updating reports itself.
  /// The list has to be rebuilt with the new text in it before it can be
  /// scrolled to.
  /// Taking the focus brings the panel the button belongs to into view: what
  /// version is published and what is new in it sit at the foot of a dialog
  /// that is taller than a television's screen.
  void _onActionFocus(bool focused) {
    if (focused) _revealUpdateStatus();
  }

  void _revealUpdateStatus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _readRefreshRates() async {
    final rates = await SystemChannel.displayRefreshRates();
    if (mounted && rates.isNotEmpty) setState(() => _refreshRates = rates);
  }

  Future<void> _readVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _version = '${info.version} (${info.buildNumber})';
        _installedBuild = int.tryParse(info.buildNumber) ?? 0;
        _decide();
      });
    } catch (_) {
      if (mounted) setState(() => _version = 'unknown');
    }
  }

  Future<void> _checkForUpdate() async {
    setState(() {
      _check = _Check.checking;
      _checkFailed = false;
      _message = null;
    });
    // The answer decides which button this is, so the focus is handed to it
    // once it is known — and with it comes the panel that says what is
    // published, which sits below the fold on a television.
    _focusAction();
    try {
      final check = widget.checker ?? _fetchRelease;
      final latest = await check();
      if (!mounted) return;
      setState(() {
        _latest = latest;
        _checkFailed = latest == null;
        _decide();
      });
      _focusAction();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _latest = null;
        _checkFailed = true;
        _decide();
      });
      _focusAction();
    }
  }

  /// Build number decides. A published build no newer than the installed one
  /// is not offered, so the same package is never downloaded twice.
  void _decide() {
    final latest = _latest;
    _check = _checkFailed || latest == null
        ? _Check.failed
        : latest.build > _installedBuild
        ? _Check.available
        : _Check.upToDate;
  }

  static Future<ReleaseInfo?> _fetchRelease() async {
    final client = http.Client();
    try {
      final response = await client
          .get(Uri.parse(versionUrl))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      return ReleaseInfo.fromJson(jsonDecode(response.body));
    } finally {
      client.close();
    }
  }

  void _setBrowserOnStart(bool value) {
    // The library holds the setting; writing it out is best-effort, since
    // losing a preference is not worth interrupting the dialog for.
    unawaited(
      widget.library.setBrowserOnStart(value).catchError((Object _) {}),
    );
    setState(() {});
  }

  void _setShowEpisodePlots(bool value) {
    unawaited(
      widget.library.setShowEpisodePlots(value).catchError((Object _) {}),
    );
    setState(() {});
  }

  void _setHideWatchedSeries(bool value) {
    unawaited(
      widget.library.setHideWatchedSeries(value).catchError((Object _) {}),
    );
    setState(() {});
  }

  /// Applies the chosen rate straight away as well as remembering it, so the
  /// choice can be judged on the television it was made on. Null hands the
  /// display back to the system.
  void _setAppRefreshRate(double? value) {
    unawaited(
      widget.library.setAppRefreshRate(value).catchError((Object _) {}),
    );
    unawaited(
      value == null
          ? SystemChannel.clearFrameRate()
          : SystemChannel.setRefreshRate(value),
    );
    setState(() {});
  }

  /// Asks first, since what this device holds of the login goes for good.
  /// What has not reached the sync service yet is sent before it goes, so
  /// that signing in again brings back everything.
  Future<void> _deleteAccount() async {
    final user = widget.library.account?.username;
    if (user == null || _deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _ConfirmDeleteAccount(user: user),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _deleting = true;
      _deleteError = null;
    });
    try {
      if (widget.sync case final sync? when sync.available) {
        await sync
            .syncNow()
            .timeout(const Duration(seconds: 15))
            .catchError((Object _) {});
      }
      await widget.library.deleteAccount();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _deleting = false;
          _deleteError = 'Could not delete the account. Please try again.';
        });
      }
    }
  }

  void _cancel() {
    if (_stage != _Stage.downloading) return;
    setState(() => _cancelRequested = true);
    _revealUpdateStatus();
  }

  /// Fetches the package and stops there. Installing it is the next press.
  Future<void> _download() async {
    if (_stage == _Stage.downloading || _stage == _Stage.installing) return;
    if (!_canUpdate) return;
    final pending = _pendingInstall;
    if (pending != null) {
      await _install(pending);
      return;
    }
    setState(() {
      _stage = _Stage.downloading;
      _progress = 0;
      _message = null;
      _cancelRequested = false;
    });
    _revealUpdateStatus();
    try {
      final download = widget.downloader ?? _downloadUpdate;
      final path = await download((progress) {
        if (mounted) setState(() => _progress = progress);
      }, () => _cancelRequested);
      if (!mounted) return;
      if (path == null) {
        setState(() {
          _stage = _Stage.idle;
          _progress = 0;
          _cancelRequested = false;
          _message = 'Update cancelled.';
        });
        _revealUpdateStatus();
        _focusAction();
        return;
      }
      setState(() {
        _stage = _Stage.downloaded;
        _pendingInstall = path;
        _progress = 1;
        _message = 'Update downloaded. Choose Install to finish.';
      });
      _revealUpdateStatus();
      _focusAction();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _message =
            'The update could not be downloaded. Check your connection and '
            'try again.';
      });
      _revealUpdateStatus();
      _focusAction();
    }
  }

  /// Hands the package over, and says what became of it.
  ///
  /// Android refuses the installer outright until this app is allowed to
  /// install unknown apps, and says nothing while doing so — which is what
  /// made the first press of Update look like a dead button. The host opens
  /// that setting instead; the install then runs itself the moment the viewer
  /// comes back, rather than costing them a second press.
  Future<void> _install(String path) async {
    setState(() {
      _stage = _Stage.installing;
      _pendingInstall = path;
    });
    _revealUpdateStatus();
    final install = widget.installer ?? SystemChannel.installUpdate;
    InstallOutcome outcome;
    try {
      outcome = await install(path);
    } catch (_) {
      outcome = InstallOutcome.failed;
    }
    if (!mounted) return;
    setState(() {
      _stage = switch (outcome) {
        InstallOutcome.started => _Stage.done,
        InstallOutcome.permissionNeeded => _Stage.waitingForPermission,
        InstallOutcome.failed => _Stage.failed,
      };
      _message = switch (outcome) {
        InstallOutcome.started =>
          'Confirm the install when the system asks. If no prompt appears, choose Install to open the downloaded update again.',
        InstallOutcome.permissionNeeded =>
          'Allow IPTV to install unknown apps on the settings screen that has '
              'just opened. The install carries on by itself when you come '
              'back.',
        InstallOutcome.failed =>
          'The downloaded update could not be opened. Allow IPTV to install '
              'unknown apps, then press Install to try again.',
      };
    });
    _revealUpdateStatus();
    _focusAction();
  }

  /// Streams the published archive to the path the host sets aside for it,
  /// then unpacks the package inside it so the installer can read it back.
  static Future<String?> _downloadUpdate(
    void Function(double progress) onProgress,
    bool Function() cancelled,
  ) async {
    final path = await SystemChannel.updateArchivePath();
    if (path == null) throw StateError('No update location on this platform.');
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', Uri.parse(updateUrl)))
          .timeout(const Duration(seconds: 60));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final file = File(path);
      final sink = file.openWrite();
      var received = 0;
      var aborted = false;
      final total = response.contentLength ?? 0;
      try {
        await for (final chunk in response.stream) {
          if (cancelled()) {
            aborted = true;
            break;
          }
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress(received / total);
        }
      } finally {
        await sink.close();
      }
      if (aborted) {
        // A half-written package must never be left for the installer.
        try {
          await file.delete();
        } catch (_) {}
        return null;
      }
      if (received == 0) throw StateError('Empty download.');
      final package = await SystemChannel.unpackUpdate(path);
      if (package == null) throw StateError('The archive could not be opened.');
      return package;
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final busy = _stage == _Stage.downloading || _stage == _Stage.installing;
    final canUpdate = SystemChannel.isSupported();
    return AlertDialog(
      title: const Text('Settings'),
      // Two switches and an update panel outgrow a television's dialog, so the
      // content scrolls rather than overflowing. It carries its own controller
      // rather than using AlertDialog's own scrolling, so that updating can
      // bring its progress and its outcome into view as they arrive.
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          controller: _scroll,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('IPTV', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                _version.isEmpty ? 'Reading version...' : 'Version $_version',
                key: const Key('app-version'),
                style: const TextStyle(color: Colors.white70),
              ),
              if (widget.sync case final sync? when sync.available) ...[
                const Divider(height: 24),
                _SyncStatus(sync: sync, user: widget.library.account!.username),
              ],
              SwitchListTile(
                key: const Key('show-episode-plots'),
                contentPadding: EdgeInsets.zero,
                value: widget.library.showEpisodePlots,
                onChanged: _setShowEpisodePlots,
                title: const Text('Show episode descriptions'),
                subtitle: const Text(
                  'They often give away what happens in the episode.',
                  style: TextStyle(height: 1.4),
                ),
              ),
              SwitchListTile(
                key: const Key('hide-watched-series'),
                contentPadding: EdgeInsets.zero,
                value: widget.library.hideWatchedSeries,
                onChanged: _setHideWatchedSeries,
                title: const Text('Hide fully watched series'),
                subtitle: const Text(
                  'Keeps a series out of the lists once every episode of it '
                  'has been watched.',
                  style: TextStyle(height: 1.4),
                ),
              ),
              const Divider(height: 24),
              DropdownButtonFormField<CardFontSize>(
                key: const Key('card-font-size'),
                initialValue: widget.library.cardFontSize,
                decoration: const InputDecoration(labelText: 'Card font size'),
                items: [
                  for (final size in CardFontSize.values)
                    DropdownMenuItem(value: size, child: Text(size.label)),
                ],
                onChanged: (size) {
                  if (size == null) return;
                  unawaited(
                    widget.library
                        .setCardFontSize(size)
                        .catchError((Object _) {}),
                  );
                  setState(() {});
                },
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                key: const Key('browser-on-start'),
                contentPadding: EdgeInsets.zero,
                value: widget.library.browserOnStart,
                onChanged: _setBrowserOnStart,
                title: const Text('Show all channels on start'),
                subtitle: const Text(
                  'Opens the channel list with the app, ready to pick from.',
                  style: TextStyle(height: 1.4),
                ),
              ),
              if (_refreshRates.length > 1) ...[
                const Divider(height: 24),
                const Text(
                  'Display refresh rate',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'What the menus run at. Playback still switches to match '
                  'whatever is being watched.',
                  style: TextStyle(color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<double>(
                  key: const Key('app-refresh-rate'),
                  initialValue:
                      _refreshRates.contains(widget.library.appRefreshRate)
                      ? widget.library.appRefreshRate
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(isDense: true),
                  items: [
                    const DropdownMenuItem<double>(
                      value: null,
                      child: Text('Leave as is'),
                    ),
                    for (final rate in _refreshRates)
                      DropdownMenuItem<double>(
                        value: rate,
                        child: Text('${_formatRate(rate)} Hz'),
                      ),
                  ],
                  onChanged: _setAppRefreshRate,
                ),
              ],
              const Divider(height: 24),
              Text(
                key: const Key('update-status'),
                switch ((canUpdate, _check)) {
                  (false, _) =>
                    'Updates are published as an Android package. On a '
                        'computer, replace the installed app with a new build.',
                  (_, _Check.checking) => 'Checking for updates...',
                  (_, _Check.available) =>
                    'Version ${_latest!.version} is available.',
                  (_, _Check.upToDate) => 'This is the latest version.',
                  (_, _Check.failed) =>
                    'Could not check for updates. You can still try updating.',
                },
                style: TextStyle(
                  height: 1.5,
                  color: _check == _Check.available && canUpdate
                      ? colors.primary
                      : Colors.white70,
                ),
              ),
              if (canUpdate &&
                  _check == _Check.available &&
                  _latest?.notes != null) ...[
                const SizedBox(height: 8),
                Text(
                  _latest!.notes!,
                  style: const TextStyle(color: Colors.white54, height: 1.5),
                ),
              ],
              if (_stage == _Stage.downloading) ...[
                const SizedBox(height: 18),
                LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  minHeight: 6,
                ),
                const SizedBox(height: 8),
                Text(
                  _progress == 0
                      ? 'Downloading...'
                      : 'Downloading ${(_progress * 100).round()}%',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
              if (_stage == _Stage.downloaded) ...[
                const SizedBox(height: 18),
                const LinearProgressIndicator(value: 1, minHeight: 6),
              ],
              if (_stage == _Stage.installing) ...[
                const SizedBox(height: 18),
                const Text(
                  'Opening the installer...',
                  style: TextStyle(color: Colors.white70),
                ),
              ],
              if (_message != null) ...[
                const SizedBox(height: 18),
                Text(
                  _message!,
                  key: const Key('update-message'),
                  style: TextStyle(
                    height: 1.5,
                    color: _stage == _Stage.failed
                        ? colors.error
                        : colors.primary,
                  ),
                ),
              ],
              if (widget.library.account case final account?) ...[
                const Divider(height: 24),
                Text(
                  'Signed in as ${account.username}. Deleting the account '
                  'signs this device out and removes its saved login, '
                  'channels and history.',
                  style: const TextStyle(color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  key: const Key('delete-account'),
                  style: TextButton.styleFrom(foregroundColor: colors.error),
                  onPressed: _deleting || busy ? null : _deleteAccount,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(_deleting ? 'Deleting...' : 'Delete account'),
                ),
                if (_deleteError case final error?)
                  Text(error, style: TextStyle(color: colors.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (_stage == _Stage.downloading)
          TextButton(
            key: const Key('cancel-update-button'),
            autofocus: true,
            focusNode: _actionFocus,
            onFocusChange: _onActionFocus,
            onPressed: _cancelRequested ? null : _cancel,
            child: Text(_cancelRequested ? 'Cancelling...' : 'Cancel'),
          )
        // Already on the latest build: offer another look rather than a
        // download that would install the same thing.
        else if (canUpdate && _check == _Check.upToDate)
          TextButton(
            key: const Key('recheck-button'),
            autofocus: true,
            focusNode: _actionFocus,
            onFocusChange: _onActionFocus,
            onPressed: busy ? null : _checkForUpdate,
            child: const Text('Check again'),
          )
        // The package is downloaded: one press installs it. The button keeps
        // its key while the installer is being opened, so it stays the very
        // button the remote is on — swapping it for another would drop the
        // focus and make the press that follows land on nothing.
        else if (_pendingInstall != null)
          TextButton(
            key: const Key('install-button'),
            autofocus: true,
            focusNode: _installFocus,
            onFocusChange: _onActionFocus,
            onPressed: _stage == _Stage.installing
                ? null
                : () => unawaited(_install(_pendingInstall!)),
            child: Text(
              _stage == _Stage.installing ? 'Installing...' : 'Install',
            ),
          )
        else
          TextButton(
            key: const Key('update-button'),
            autofocus: true,
            focusNode: _actionFocus,
            onFocusChange: _onActionFocus,
            onPressed: _canUpdate && !busy ? _download : null,
            child: Text(_stage == _Stage.failed ? 'Try again' : 'Download'),
          ),
      ],
    );
  }
}

/// Delete account's second thought. Cancel is where the remote starts, so a
/// press made without looking keeps the account.
class _ConfirmDeleteAccount extends StatelessWidget {
  const _ConfirmDeleteAccount({required this.user});

  final String user;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      title: const Text('Delete account?'),
      content: Text(
        'This signs $user out of this device and removes the saved login, '
        'channels, progress, favourites and settings from it. Anything '
        'already synced comes back if you sign in again.',
        style: const TextStyle(height: 1.4),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('confirm-delete-account'),
          style: TextButton.styleFrom(foregroundColor: error),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}

/// Rates are reported to two places; a whole number is shown whole, so 60.0
/// is offered as the 60 the viewer would call it.
String _formatRate(double rate) => rate == rate.roundToDouble()
    ? rate.round().toString()
    : rate.toStringAsFixed(2);

/// Whether this login's progress and favourites are reaching its other
/// devices, and a way to send them now rather than waiting.
class _SyncStatus extends StatelessWidget {
  const _SyncStatus({required this.sync, required this.user});

  final LibrarySync sync;
  final String user;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final problem = sync.problem;
      final last = sync.lastSynced;
      final status = sync.syncing
          ? 'Syncing...'
          : problem ??
                (last == null ? 'Not synced yet' : 'Synced ${_ago(last)}');
      return Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sync',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Progress and favourites follow $user to every device '
                  'signed in with it.',
                  style: const TextStyle(color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 4),
                Text(
                  status,
                  key: const Key('sync-status'),
                  style: TextStyle(
                    color: problem != null && !sync.syncing
                        ? Theme.of(context).colorScheme.error
                        : Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            key: const Key('sync-now'),
            onPressed: sync.syncing ? null : () => unawaited(sync.syncNow()),
            child: const Text('Sync now'),
          ),
        ],
      );
    },
  );

  static String _ago(DateTime at) {
    final elapsed = DateTime.now().difference(at);
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inMinutes == 1) return 'a minute ago';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} minutes ago';
    final hour = at.hour.toString().padLeft(2, '0');
    final minute = at.minute.toString().padLeft(2, '0');
    return 'at $hour:$minute';
  }
}
