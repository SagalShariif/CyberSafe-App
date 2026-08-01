import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:livekit_client/livekit_client.dart';

/// Continuously delays a remote [VideoTrack] presentation by [delay].
///
/// LiveKit Flutter / flutter_webrtc do not expose a per-track video playout
/// delay API, so this widget keeps a rolling frame buffer:
/// - live [VideoTrackRenderer] keeps decoding (covered, still laid out)
/// - frames are captured on a timer into a time-stamped queue
/// - the visible image shows the frame whose age ≈ [delay]
///
/// This is NOT a one-shot [Future.delayed] before first paint.
class DelayedRemoteVideo extends StatefulWidget {
  final VideoTrack track;
  final Duration delay;
  final VideoViewFit fit;

  /// Called once the delay buffer has enough history to present.
  final ValueChanged<bool>? onBufferReadyChanged;

  const DelayedRemoteVideo({
    super.key,
    required this.track,
    required this.delay,
    this.fit = VideoViewFit.cover,
    this.onBufferReadyChanged,
  });

  @override
  State<DelayedRemoteVideo> createState() => _DelayedRemoteVideoState();
}

class _TimedFrame {
  final ui.Image image;
  final DateTime capturedAt;

  _TimedFrame(this.image, this.capturedAt);

  void dispose() => image.dispose();
}

class _DelayedRemoteVideoState extends State<DelayedRemoteVideo> {
  final GlobalKey _boundaryKey = GlobalKey();
  final List<_TimedFrame> _queue = <_TimedFrame>[];

  Timer? _timer;
  ui.Image? _display;
  bool _capturing = false;
  bool _bufferReady = false;
  bool _disposed = false;

  Duration get _delay {
    final d = widget.delay;
    if (d.inMilliseconds < 50) return const Duration(milliseconds: 50);
    // Cap to avoid unbounded memory if a bad value arrives.
    if (d.inMilliseconds > 5000) return const Duration(milliseconds: 5000);
    return d;
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      unawaited(_tick());
    });
  }

  @override
  void didUpdateWidget(covariant DelayedRemoteVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.delay != widget.delay) {
      // Keep buffer; readiness may temporarily drop until filled for new delay.
      _setBufferReady(_queueSpanReady());
    }
    if (oldWidget.track != widget.track) {
      _clearQueue();
      _setDisplay(null);
      _setBufferReady(false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _clearQueue();
    _display?.dispose();
    _display = null;
    super.dispose();
  }

  bool _queueSpanReady() {
    if (_queue.isEmpty) return false;
    final span = DateTime.now().difference(_queue.first.capturedAt);
    // Ready when we hold ~delay of history (allow 50ms slack).
    return span >= _delay - const Duration(milliseconds: 50);
  }

  void _setBufferReady(bool ready) {
    if (_bufferReady == ready) return;
    _bufferReady = ready;
    widget.onBufferReadyChanged?.call(ready);
    if (mounted) setState(() {});
  }

  void _setDisplay(ui.Image? next) {
    final prev = _display;
    _display = next;
    if (prev != null && !identical(prev, next)) {
      prev.dispose();
    }
  }

  void _clearQueue() {
    for (final f in _queue) {
      f.dispose();
    }
    _queue.clear();
  }

  Future<void> _tick() async {
    if (_disposed || !mounted || _capturing) return;
    _capturing = true;
    try {
      await _captureLiveFrame();
      _releaseDueFrames();
      _setBufferReady(_queueSpanReady() || _display != null);
    } finally {
      _capturing = false;
    }
  }

  Future<void> _captureLiveFrame() async {
    final boundary =
        _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize) return;
    if (boundary.size.isEmpty) return;

    try {
      final image = await boundary.toImage(pixelRatio: 1.0);
      if (_disposed) {
        image.dispose();
        return;
      }
      _queue.add(_TimedFrame(image, DateTime.now()));
      _trimQueue();
    } catch (_) {
      // Capture can fail during layout / track swaps — ignore and retry.
    }
  }

  void _trimQueue() {
    // Drop frames older than delay + 400ms headroom to bound memory.
    final cutoff = DateTime.now().subtract(_delay + const Duration(milliseconds: 400));
    while (_queue.isNotEmpty && _queue.first.capturedAt.isBefore(cutoff)) {
      // Keep at least one frame if nothing is displayed yet.
      if (_display == null && _queue.length == 1) break;
      final old = _queue.removeAt(0);
      // Don't dispose if it became the display image.
      if (!identical(old.image, _display)) {
        old.dispose();
      }
    }
  }

  void _releaseDueFrames() {
    if (_queue.isEmpty) return;
    final now = DateTime.now();
    _TimedFrame? latestDue;
    while (_queue.isNotEmpty) {
      final age = now.difference(_queue.first.capturedAt);
      if (age < _delay) break;
      // Drop intermediate due frames; keep only the newest due frame.
      latestDue?.dispose();
      latestDue = _queue.removeAt(0);
    }
    if (latestDue == null) return;
    if (!mounted || _disposed) {
      latestDue.dispose();
      return;
    }
    // Transfer image ownership to [_display] (do not dispose [latestDue]).
    final image = latestDue.image;
    setState(() => _setDisplay(image));
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Live decoder stays laid out/visible for LiveKit adaptiveStream,
        // but is covered by the delayed presentation layer.
        RepaintBoundary(
          key: _boundaryKey,
          child: VideoTrackRenderer(
            widget.track,
            fit: widget.fit,
          ),
        ),
        if (_display != null)
          RawImage(
            image: _display,
            fit: _mapFit(widget.fit),
            filterQuality: FilterQuality.low,
          )
        else
          const ColoredBox(color: Color(0xFF111827)),
      ],
    );
  }

  BoxFit _mapFit(VideoViewFit fit) {
    switch (fit) {
      case VideoViewFit.contain:
        return BoxFit.contain;
      case VideoViewFit.cover:
        return BoxFit.cover;
    }
  }
}
