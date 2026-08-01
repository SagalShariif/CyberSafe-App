/// Non-web stub: browser RTP playout delay is unavailable.
bool applyRemoteVideoPlayoutDelayMs({
  required Object? receiver,
  required int delayMs,
}) {
  return false;
}

bool get isWebVideoPlayoutDelaySupported => false;
