import 'dart:async';

import 'package:flutter/material.dart';

import '../models/live_moderation_warning.dart';
import '../services/live_kit_service.dart';

/// Compact host-only bullying warning card (Stage 4).
///
/// Does not block End Live / mic / camera / captions — placed as an upper overlay.
class LiveHostWarningLayer extends StatefulWidget {
  final ValueNotifier<LiveModerationWarning?>? warningListenable;
  final VoidCallback? onDismiss;
  final Duration autoHideAfter;

  const LiveHostWarningLayer({
    super.key,
    required this.warningListenable,
    this.onDismiss,
    this.autoHideAfter = const Duration(seconds: 6),
  });

  @override
  State<LiveHostWarningLayer> createState() => _LiveHostWarningLayerState();
}

class _LiveHostWarningLayerState extends State<LiveHostWarningLayer> {
  Timer? _hideTimer;
  LiveModerationWarning? _visible;
  VoidCallback? _listener;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant LiveHostWarningLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.warningListenable != widget.warningListenable) {
      _detach(oldWidget.warningListenable);
      _attach();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _detach(widget.warningListenable);
    super.dispose();
  }

  void _attach() {
    final listenable = widget.warningListenable;
    if (listenable == null) return;
    _listener = () {
      final next = listenable.value;
      if (!mounted) return;
      if (next == null) {
        _hideTimer?.cancel();
        setState(() => _visible = null);
        return;
      }
      setState(() => _visible = next);
      _restartHideTimer();
    };
    listenable.addListener(_listener!);
    _visible = listenable.value;
    if (_visible != null) {
      _restartHideTimer();
    }
  }

  void _detach(ValueNotifier<LiveModerationWarning?>? listenable) {
    if (listenable != null && _listener != null) {
      listenable.removeListener(_listener!);
    }
    _listener = null;
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(widget.autoHideAfter, () {
      if (!mounted) return;
      widget.onDismiss?.call();
      setState(() => _visible = null);
    });
  }

  void _dismiss() {
    _hideTimer?.cancel();
    widget.onDismiss?.call();
    if (mounted) setState(() => _visible = null);
  }

  @override
  Widget build(BuildContext context) {
    final warning = _visible;
    if (warning == null) return const SizedBox.shrink();

    final term = warning.detectedTerms.isNotEmpty
        ? warning.detectedTerms.first.toUpperCase()
        : (warning.rawTranscript.trim().isNotEmpty
            ? warning.rawTranscript.trim()
            : 'Flagged speech');
    final termShort =
        term.length > 28 ? '${term.substring(0, 28)}…' : term;
    final confidencePct =
        (warning.confidence * 100).clamp(0, 100).round();

    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 54, 12, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            color: Colors.transparent,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xE0161220),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFFF43F5E).withValues(alpha: 0.55),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFFDA4AF),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Bullying speech detected',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            warning.confidence > 0
                                ? '$termShort  ·  Confidence $confidencePct%'
                                : termShort,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      onPressed: _dismiss,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: Colors.white.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Convenience wrapper that dismisses through [LiveKitService].
class LiveHostWarningOverlay extends StatelessWidget {
  final LiveKitService? liveKit;

  const LiveHostWarningOverlay({super.key, required this.liveKit});

  @override
  Widget build(BuildContext context) {
    final lk = liveKit;
    if (lk == null) return const SizedBox.shrink();
    return LiveHostWarningLayer(
      warningListenable: lk.moderationWarning,
      onDismiss: lk.dismissModerationWarning,
    );
  }
}
