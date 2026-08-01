import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:livekit_client/livekit_client.dart';

/// Experimental delayed presentation of a remote [VideoTrack] (non-web only).
///
/// **Flutter Web / Chrome:** never buffers frames. [RepaintBoundary.toImage]
/// is not a viable live-video path on Web — this widget falls back to a normal
/// [VideoTrackRenderer] immediately and does not start a capture timer.
///
/// Non-web design goals when actually buffering:
/// - capture ≤ 15 FPS (prefer dropping frames over growing latency)
/// - hard-bound queue
/// - ValueNotifier updates (no setState per capture)
/// - dispose images as soon as they are dropped or replaced
class DelayedRemoteVideo extends StatefulWidget {
  final VideoTrack track;
  final Duration delay;
  final VideoViewFit fit;
  final int targetFps;
  final ValueChanged<bool>? onBufferReadyChanged;
  final ValueChanged<DelayedVideoMetrics>? onMetrics;

  const DelayedRemoteVideo({
    super.key,
    required this.track,
    required this.delay,
    this.fit = VideoViewFit.cover,
    this.targetFps = 15,
    this.onBufferReadyChanged,
    this.onMetrics,
  });

  @override
  State<DelayedRemoteVideo> createState() => _DelayedRemoteVideoState();
}

class DelayedVideoMetrics {
  final double incomingFps;
  final double renderedFps;
  final int queuedFrames;
  final int estimatedMemoryBytes;
  final int delayDriftMs;
  final int targetDelayMs;

  const DelayedVideoMetrics({
    required this.incomingFps,
    required this.renderedFps,
    required this.queuedFrames,
    required this.estimatedMemoryBytes,
    required this.delayDriftMs,
    required this.targetDelayMs,
  });

  @override
  String toString() =>
      'DelayedVideoMetrics(in=$incomingFps out=$renderedFps '
      'q=$queuedFrames mem≈$estimatedMemoryBytes driftMs=$delayDriftMs '
      'targetMs=$targetDelayMs)';
}

class _TimedFrame {
  final ui.Image image;
  final DateTime capturedAt;
  final int byteEstimate;

  _TimedFrame(this.image, this.capturedAt, this.byteEstimate);

  void dispose() => image.dispose();
}

class _DelayedRemoteVideoState extends State<DelayedRemoteVideo> {
  final GlobalKey _boundaryKey = GlobalKey();
  final List<_TimedFrame> _queue = <_TimedFrame>[];
  final ValueNotifier<ui.Image?> _display = ValueNotifier<ui.Image?>(null);

  Timer? _timer;
  bool _capturing = false;
  bool _bufferReady = false;
  bool _disposed = false;

  int _capturesInWindow = 0;
  int _rendersInWindow = 0;
  DateTime _metricsWindowStart = DateTime.now();
  double _incomingFps = 0;
  double _renderedFps = 0;
  int _lastDriftMs = 0;

  static const int _maxQueuedFrames = 24;
  static const Duration _metricsInterval = Duration(seconds: 1);

  /// Web (and any unsupported platform) must never run toImage buffering.
  bool get _bufferingSupported => !kIsWeb;

  Duration get _delay {
    final d = widget.delay;
    if (d.inMilliseconds < 50) return const Duration(milliseconds: 50);
    if (d.inMilliseconds > 5000) return const Duration(milliseconds: 5000);
    return d;
  }

  Duration get _tickPeriod {
    final fps = widget.targetFps.clamp(5, 30);
    return Duration(milliseconds: (1000 / fps).round());
  }

  @override
  void initState() {
    super.initState();
    if (!_bufferingSupported) {
      debugPrint(
        'DelayedRemoteVideo: buffering unsupported on this platform '
        '(kIsWeb=$kIsWeb) — using VideoTrackRenderer.',
      );
      // Report ready on next frame so parents never setState during build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) _notifyBufferReady(true);
      });
      return;
    }
    _timer = Timer.periodic(_tickPeriod, (_) {
      unawaited(_tick());
    });
  }

  @override
  void didUpdateWidget(covariant DelayedRemoteVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_bufferingSupported) return;
    if (oldWidget.delay != widget.delay) {
      _trimQueueStrict();
      _notifyBufferReady(_queueSpanReady());
    }
    if (oldWidget.track != widget.track) {
      _clearQueue();
      _setDisplay(null);
      _notifyBufferReady(false);
    }
    if (oldWidget.targetFps != widget.targetFps) {
      _timer?.cancel();
      _timer = Timer.periodic(_tickPeriod, (_) {
        unawaited(_tick());
      });
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _clearQueue();
    final img = _display.value;
    _display.value = null;
    img?.dispose();
    _display.dispose();
    super.dispose();
  }

  bool _queueSpanReady() {
    if (_queue.isEmpty) return false;
    final span = DateTime.now().difference(_queue.first.capturedAt);
    return span >= _delay - const Duration(milliseconds: 50);
  }

  void _notifyBufferReady(bool ready) {
    if (_bufferReady == ready) return;
    _bufferReady = ready;
    final cb = widget.onBufferReadyChanged;
    if (cb == null) return;
    // Never invoke parent setState synchronously during build/layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      cb(ready);
    });
  }

  void _setDisplay(ui.Image? next) {
    final prev = _display.value;
    if (identical(prev, next)) return;
    _display.value = next;
    if (prev != null) {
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
    if (!_bufferingSupported || _disposed || !mounted || _capturing) return;
    _capturing = true;
    try {
      await _captureLiveFrame();
      _presentDueFrames();
      _trimQueueStrict();
      _notifyBufferReady(_queueSpanReady() || _display.value != null);
      _emitMetricsIfDue();
    } finally {
      _capturing = false;
    }
  }

  Future<void> _captureLiveFrame() async {
    // Hard guard: never call toImage on Web.
    if (kIsWeb || !_bufferingSupported) return;

    final boundary =
        _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize || boundary.size.isEmpty) {
      return;
    }

    try {
      final image = await boundary.toImage(pixelRatio: 0.75);
      if (_disposed) {
        image.dispose();
        return;
      }
      final bytes = image.width * image.height * 4;
      _queue.add(_TimedFrame(image, DateTime.now(), bytes));
      _capturesInWindow += 1;
      _trimQueueStrict();
    } catch (_) {
      // Capture can fail during layout / track swaps.
    }
  }

  void _trimQueueStrict() {
    final now = DateTime.now();
    final maxAge = _delay;

    while (_queue.length > _maxQueuedFrames) {
      final old = _queue.removeAt(0);
      if (!identical(old.image, _display.value)) {
        old.dispose();
      }
    }

    while (_queue.isNotEmpty) {
      final age = now.difference(_queue.first.capturedAt);
      if (age <= maxAge) break;
      if (_display.value == null && _queue.length == 1 && age < maxAge * 2) {
        break;
      }
      final old = _queue.removeAt(0);
      if (!identical(old.image, _display.value)) {
        old.dispose();
      }
    }
  }

  void _presentDueFrames() {
    if (_queue.isEmpty) return;
    final now = DateTime.now();
    _TimedFrame? latestDue;

    while (_queue.isNotEmpty) {
      final age = now.difference(_queue.first.capturedAt);
      if (age < _delay) break;
      latestDue?.dispose();
      latestDue = _queue.removeAt(0);
    }

    if (latestDue == null) return;
    if (_disposed) {
      latestDue.dispose();
      return;
    }

    final ageMs = now.difference(latestDue.capturedAt).inMilliseconds;
    _lastDriftMs = ageMs - _delay.inMilliseconds;
    if (_lastDriftMs > 250) {
      latestDue.dispose();
      return;
    }

    _setDisplay(latestDue.image);
    _rendersInWindow += 1;
  }

  void _emitMetricsIfDue() {
    final now = DateTime.now();
    final elapsed = now.difference(_metricsWindowStart);
    if (elapsed < _metricsInterval) return;

    final secs = elapsed.inMilliseconds / 1000.0;
    if (secs > 0) {
      _incomingFps = _capturesInWindow / secs;
      _renderedFps = _rendersInWindow / secs;
    }
    _capturesInWindow = 0;
    _rendersInWindow = 0;
    _metricsWindowStart = now;

    var mem = 0;
    for (final f in _queue) {
      mem += f.byteEstimate;
    }
    final shown = _display.value;
    if (shown != null) {
      mem += shown.width * shown.height * 4;
    }

    final metrics = DelayedVideoMetrics(
      incomingFps: double.parse(_incomingFps.toStringAsFixed(1)),
      renderedFps: double.parse(_renderedFps.toStringAsFixed(1)),
      queuedFrames: _queue.length,
      estimatedMemoryBytes: mem,
      delayDriftMs: _lastDriftMs,
      targetDelayMs: _delay.inMilliseconds,
    );
    debugPrint('DelayedRemoteVideo metrics: $metrics');
    widget.onMetrics?.call(metrics);
  }

  @override
  Widget build(BuildContext context) {
    // Unsupported platforms: never attempt frame buffering.
    if (!_bufferingSupported) {
      return VideoTrackRenderer(widget.track, fit: widget.fit);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          key: _boundaryKey,
          child: VideoTrackRenderer(
            widget.track,
            fit: widget.fit,
          ),
        ),
        ValueListenableBuilder<ui.Image?>(
          valueListenable: _display,
          builder: (context, image, _) {
            if (image == null) {
              return const ColoredBox(color: Color(0xFF111827));
            }
            return RawImage(
              image: image,
              fit: _mapFit(widget.fit),
              filterQuality: FilterQuality.low,
            );
          },
        ),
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
