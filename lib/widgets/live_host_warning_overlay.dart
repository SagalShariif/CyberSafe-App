import 'dart:async';

import 'package:flutter/material.dart';

import '../models/live_moderation_warning.dart';
import '../services/live_kit_service.dart';

const String kSomaliLiveWarningMessage =
    'Hadalkaaga waxaa laga helay erayo aflagaado ama cagajugleyn ah. '
    'Fadlan si xushmad leh u hadal.';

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

    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 56, 12, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Material(
            color: Colors.transparent,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xF0141724),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: const Color(0xFFDC2626).withValues(alpha: 0.55),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFFF87171),
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            kSomaliLiveWarningMessage,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              height: 1.35,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Dismiss',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          onPressed: _dismiss,
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: Colors.white.withValues(alpha: 0.75),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text.rich(
                      TextSpan(
                        children: _buildPhraseSpans(warning),
                      ),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (warning.detectedTerms.isNotEmpty &&
                        !_allTermsHighlightedInRaw(warning)) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Terms: ${warning.detectedTerms.join(', ')}',
                        style: TextStyle(
                          color: const Color(0xFFFCA5A5),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    if (warning.confidence > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Confidence: ${(warning.confidence * 100).clamp(0, 100).round()}%',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _dismiss,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text(
                          'Dismiss',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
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

  List<InlineSpan> _buildPhraseSpans(LiveModerationWarning warning) {
    final segments = buildWarningHighlightSegments(
      rawTranscript: warning.rawTranscript,
      detectedTerms: warning.detectedTerms,
      censoredTranscript: warning.censoredTranscript,
    );
    return [
      for (final segment in segments)
        TextSpan(
          text: segment.text,
          style: segment.highlight
              ? const TextStyle(
                  color: Color(0xFFF87171),
                  fontWeight: FontWeight.w800,
                )
              : null,
        ),
    ];
  }

  bool _allTermsHighlightedInRaw(LiveModerationWarning warning) {
    final rawLower = warning.rawTranscript.toLowerCase();
    if (warning.detectedTerms.every((t) => rawLower.contains(t.toLowerCase()))) {
      return true;
    }
    // Alias case: censored masks imply we highlighted ASR spans.
    return warning.censoredTranscript.contains('****');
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
