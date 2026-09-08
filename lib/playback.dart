import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'channel.dart';

class Playback extends StatefulWidget {
  const Playback({super.key, required this.channel});
  final Channel channel;
  @override
  State<Playback> createState() => _PlaybackState();
}

class _PlaybackState extends State<Playback> {
  late final Player _player;
  late final VideoController _controller;
  StreamSubscription<String>? _errors;
  String? _error;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _errors = _player.stream.error.listen((_) {
      if (mounted) {
        setState(
          () => _error =
              'This stream could not be played. Check the source or try again.',
        );
      }
    });
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant Playback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel.url != widget.channel.url ||
        oldWidget.channel.headers != widget.channel.headers) {
      unawaited(_open());
    }
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      await _player.open(
        Media(widget.channel.url, httpHeaders: widget.channel.headers),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to open this stream.');
    }
  }

  @override
  void dispose() {
    unawaited(_errors?.cancel());
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        Video(controller: _controller),
        if (_error != null)
          ColoredBox(
            color: const Color(0xE610151D),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.signal_wifi_connected_no_internet_4,
                      size: 32,
                    ),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _open,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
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
