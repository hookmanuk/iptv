import 'package:flutter/material.dart';
import 'channel.dart';
import 'favorite_tile.dart';
import 'library.dart';
import 'xtream_api.dart';

/// What the app knows about a film or series, plus whatever the provider adds.
///
/// The local facts show straight away; the provider's description arrives
/// afterwards, and its absence is not an error worth interrupting for.
class MediaInfoDialog extends StatefulWidget {
  const MediaInfoDialog({
    super.key,
    required this.channel,
    required this.library,
    this.loader,
  });

  final Channel channel;
  final Library library;

  /// Left null outside tests, where the real Xtream lookup is used.
  final InfoLoader? loader;

  @override
  State<MediaInfoDialog> createState() => _MediaInfoDialogState();
}

class _MediaInfoDialogState extends State<MediaInfoDialog> {
  MediaInfo? _info;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final account = widget.library.account;
    final load = widget.loader;
    if (account == null || load == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await load(account, widget.channel);
      if (mounted) setState(() => _info = info);
    } on XtreamException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to load details.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _kindLabel => switch (widget.channel.kind) {
    MediaKind.live => 'Live channel',
    MediaKind.movie => 'Film',
    MediaKind.series => 'Series',
  };

  String? get _watchedLabel {
    final progress = widget.library.progressFor(widget.channel.url);
    if (progress == null) return null;
    if (progress.watched) return 'Watched';
    return '${(progress.fraction * 100).round()}% watched';
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final rows = <(String, String)>[
      ('Type', _kindLabel),
      ('Category', widget.channel.group),
      if (_watchedLabel != null) ('Progress', _watchedLabel!),
      if (info?.released != null) ('Released', info!.released!),
      if (info?.genre != null) ('Genre', info!.genre!),
      if (info?.duration != null) ('Runtime', info!.duration!),
      if (info?.rating != null) ('Rating', info!.rating!),
      if (info?.director != null) ('Director', info!.director!),
      if (info?.cast != null) ('Cast', info!.cast!),
    ];

    return AlertDialog(
      title: Text(widget.channel.name),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 96,
                      height: 96,
                      child: ColoredBox(
                        color: const Color(0xFF202A36),
                        child: ChannelLogo(
                          channel: info?.cover == null
                              ? widget.channel
                              : Channel(
                                  name: widget.channel.name,
                                  url: widget.channel.url,
                                  logo: info!.cover,
                                ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (label, value) in rows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '$label  ',
                                    style: const TextStyle(
                                      color: Colors.white54,
                                    ),
                                  ),
                                  TextSpan(text: value),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 18),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Text('Loading details...'),
                    ],
                  ),
                ),
              if (info?.plot != null)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Text(info!.plot!, style: const TextStyle(height: 1.5)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              if (!_loading && _error == null && (info?.isEmpty ?? false))
                const Padding(
                  padding: EdgeInsets.only(top: 18),
                  child: Text(
                    'Your provider supplied no description for this title.',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
