import 'package:flutter/foundation.dart';

/// Temporary Live stream feature flags (viewer A/V sync experiments).
///
/// ## Viewer A/V sync strategy
///
/// 1. **Web/Chrome (preferred):** native `RTCRtpReceiver.jitterBufferTarget` /
///    `playoutDelayHint` on the host video receiver only
///    (see `web_video_playout_delay.dart`). Keeps smooth LiveKit video.
/// 2. **Custom DelayedRemoteVideo** (`RepaintBoundary.toImage`): experimental
///    non-web only — causes severe freezes on Flutter Web. Default **off**.
const bool enableDelayedViewerVideo = false;

/// Whether this runtime may attempt client-side delayed frame buffering.
bool get supportsDelayedViewerVideo =>
    !kIsWeb && enableDelayedViewerVideo;

/// Extra milliseconds added to viewer *video* playout only (not audio).
///
/// Effective video delay = moderatedAudioDelayMs + videoSyncOffsetMs
///
/// Audio delay is never changed. Tune for clap / lip match:
/// - 150
/// - 200  ← start here
/// - 250
/// - 300
const int videoSyncOffsetMs = 200;

/// Ignore measured audio-delay updates smaller than this (ms) to avoid jitter.
const int videoDelayChangeThresholdMs = 50;
