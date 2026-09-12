import 'dart:async';

import 'package:flutter/material.dart';

import 'refresh_progress.dart';

class RefreshStage {
  RefreshStage(this.update, this.started);

  RefreshUpdate update;
  final Duration started;
  Duration? finished;
}

/// One bounded, live report per refresh. Byte updates replace the same row;
/// even a long refresh never builds an unbounded log or rebuilds the home page.
class RefreshReport extends ChangeNotifier {
  final Map<String, RefreshStage> stages = {};
  final Stopwatch _clock = Stopwatch();
  Timer? _ticker;
  bool running = false;
  bool succeeded = false;
  String outcome = '';
  String activity = '';
  bool get hasRun => stages.isNotEmpty;
  Duration get elapsed => _clock.elapsed;

  void start() {
    _ticker?.cancel();
    stages.clear();
    running = true;
    succeeded = false;
    outcome = '';
    activity = '';
    _clock
      ..reset()
      ..start();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    notifyListeners();
  }

  void update(RefreshUpdate update) {
    if (!running) return;
    final previous = stages[update.id];
    if (previous?.finished != null && !update.complete && !update.failed)
      return;
    activity = '${update.label}: ${update.detail}';
    final stage = stages.putIfAbsent(
      update.id,
      () => RefreshStage(update, elapsed),
    );
    stage.update = update;
    if (update.complete || update.failed) stage.finished = elapsed;
    notifyListeners();
  }

  void finish(String message, {required bool success}) {
    _clock.stop();
    _ticker?.cancel();
    running = false;
    succeeded = success;
    outcome = message;
    // Never leave a spinner implying that work continues after an error.
    for (final stage in stages.values) {
      if (stage.finished == null) {
        stage.finished = elapsed;
        stage.update = RefreshUpdate(
          stage.update.id,
          stage.update.label,
          success ? 'Finished' : 'Stopped',
          complete: success,
          failed: !success,
        );
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

String refreshTime(Duration value) =>
    '${(value.inMilliseconds / 1000).toStringAsFixed(1)}s';

class RefreshProgressDialog extends StatelessWidget {
  const RefreshProgressDialog({super.key, required this.report});

  final RefreshReport report;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: report,
    builder: (context, _) => AlertDialog(
      title: Text(report.running ? 'Refreshing catalogue' : 'Refresh results'),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Elapsed: ${refreshTime(report.elapsed)}',
              key: const Key('refresh-elapsed'),
            ),
            const SizedBox(height: 12),
            if (report.running) ...[
              Text(
                report.activity,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                key: const Key('refresh-activity'),
              ),
              const SizedBox(height: 8),
            ],
            if (!report.running) ...[
              Text(report.outcome, key: const Key('refresh-outcome')),
              const SizedBox(height: 12),
            ],
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final stage in report.stages.values)
                      _RefreshStageRow(
                        key: ValueKey('refresh-stage-${stage.update.id}'),
                        stage: stage,
                        elapsed: report.elapsed,
                      ),
                  ],
                ),
              ),
            ),
            if (report.running) ...[
              const SizedBox(height: 12),
              const Text('You can close this window while refresh continues.'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('close-refresh-progress'),
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class _RefreshStageRow extends StatefulWidget {
  const _RefreshStageRow({
    super.key,
    required this.stage,
    required this.elapsed,
  });
  final RefreshStage stage;
  final Duration elapsed;

  @override
  State<_RefreshStageRow> createState() => _RefreshStageRowState();
}

class _RefreshStageRowState extends State<_RefreshStageRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final stage = widget.stage;
    final colors = Theme.of(context).colorScheme;
    return Focus(
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        if (focused) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _focused) {
              Scrollable.ensureVisible(
                context,
                duration: const Duration(milliseconds: 100),
                alignment: 0.5,
              );
            }
          });
        }
      },
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: _focused ? colors.primary.withValues(alpha: 0.15) : null,
          border: Border.all(
            color: _focused ? colors.primary : Colors.transparent,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              stage.update.failed
                  ? Icons.error_outline
                  : stage.finished != null
                  ? Icons.check_circle_outline
                  : Icons.hourglass_top,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stage.update.label),
                  Text(
                    stage.update.detail,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              refreshTime((stage.finished ?? widget.elapsed) - stage.started),
            ),
          ],
        ),
      ),
    );
  }
}
