import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

/// Whether Chrome/WebRTC receiver playout delay APIs can be attempted.
bool get isWebVideoPlayoutDelaySupported => true;

/// Apply a browser-native video playout delay via the underlying
/// [RTCRtpReceiver] (`jitterBufferTarget` / legacy `playoutDelayHint`).
///
/// Keeps the normal LiveKit VideoTrackRenderer — no Dart frame buffering,
/// no screenshots, no HTML `<video>` seeking (live MediaStreams are not
/// seekable behind the live edge).
///
/// Limitations:
/// - Browser hint — Chrome usually honors multi-second video delays, but
///   exact sync is not guaranteed.
/// - `jitterBufferTarget` is clamped to 0–4000 ms by the platform.
bool applyRemoteVideoPlayoutDelayMs({
  required Object? receiver,
  required int delayMs,
}) {
  if (receiver == null) {
    debugPrint('WebVideoPlayoutDelay: receiver is null');
    return false;
  }

  final clamped = delayMs.clamp(50, 4000);
  final seconds = clamped / 1000.0;

  try {
    // livekit_client Track.receiver is RTCRtpReceiverWeb on Flutter Web.
    final dynamic r = receiver;
    final dynamic js = r.jsRtpReceiver;
    if (js == null) {
      debugPrint('WebVideoPlayoutDelay: no jsRtpReceiver on receiver');
      return false;
    }

    final jsObj = js as JSObject;
    var applied = false;

    // Modern API: milliseconds.
    try {
      jsObj.setProperty('jitterBufferTarget'.toJS, clamped.toDouble().toJS);
      applied = true;
    } catch (e) {
      debugPrint('WebVideoPlayoutDelay: jitterBufferTarget set failed: $e');
    }

    // Legacy Chrome API: seconds. Prefer this for long delays (~1.5s+).
    try {
      jsObj.setProperty('playoutDelayHint'.toJS, seconds.toJS);
      applied = true;
    } catch (e) {
      debugPrint('WebVideoPlayoutDelay: playoutDelayHint set failed: $e');
    }

    if (!applied) return false;

    // Read back for diagnostics (hint may still differ from actual playout).
    double? readHint;
    double? readTarget;
    try {
      final hint = jsObj.getProperty('playoutDelayHint'.toJS);
      if (hint != null) {
        readHint = (hint as JSNumber).toDartDouble;
      }
    } catch (_) {}
    try {
      final target = jsObj.getProperty('jitterBufferTarget'.toJS);
      if (target != null) {
        readTarget = (target as JSNumber).toDartDouble;
      }
    } catch (_) {}

    debugPrint(
      'WebVideoPlayoutDelay: applied ${clamped}ms '
      '(hintSeconds=$seconds readHint=$readHint readTargetMs=$readTarget)',
    );
    return true;
  } catch (e) {
    debugPrint('WebVideoPlayoutDelay: failed: $e');
    return false;
  }
}
