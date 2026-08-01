import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';

import '../config/live_stream_config.dart';
import '../utils/web_video_playout_delay.dart';
import 'bullying_service.dart';

/// LiveKit data topic used by the Python ASR agent.
const String kLiveAsrTopic = 'cybersafe.asr';

/// Sync metadata from the Python worker (measured moderated-audio delay).
const String kLiveSyncTopic = 'cybersafe.sync';

/// Moderated audio track published by the Python worker (Stage 1+).
const String kModeratedAudioTrackName = 'cybersafe_moderated_audio';

/// Identity prefix for the Python ASR / moderation agent participant.
const String kAsrAgentIdentityPrefix = 'cybersafe-asr-agent';

/// Default viewer video delay while waiting for a measured value from the agent.
const int kDefaultModeratedAudioDelayMs = 1500;

/// Temporary LiveKit participant credentials from FastAPI `POST /live/token`.
///
/// Never store these in Firestore. Cleared from memory on [disconnect].
class LiveKitTokenResult {
  final String serverUrl;
  final String participantToken;
  final String roomName;
  final String participantIdentity;
  final String role;

  const LiveKitTokenResult({
    required this.serverUrl,
    required this.participantToken,
    required this.roomName,
    required this.participantIdentity,
    required this.role,
  });

  factory LiveKitTokenResult.fromJson(Map<String, dynamic> json) {
    return LiveKitTokenResult(
      serverUrl: json['server_url']?.toString() ?? '',
      participantToken: json['participant_token']?.toString() ?? '',
      roomName: json['room_name']?.toString() ?? '',
      participantIdentity: json['participant_identity']?.toString() ?? '',
      role: json['role']?.toString() ?? '',
    );
  }
}

/// LiveKit Cloud connect/publish/subscribe for social Live.
///
/// Flutter never holds LiveKit API key/secret — only a short-lived
/// participant token from [BullyingService.baseUrl]/live/token`.
/// The token is passed into [Room.connect] and not retained on this service.
class LiveKitService extends ChangeNotifier {
  Room? _room;
  EventsListener<RoomEvent>? _listener;
  String _status = 'Idle';
  Object? _lastError;
  bool _disposed = false;
  bool _connecting = false;

  /// Latest caption line for host/viewer UI (updated from [kLiveAsrTopic] packets).
  final ValueNotifier<String> captionText = ValueNotifier<String>('');

  /// True when the viewer is receiving [kModeratedAudioTrackName].
  final ValueNotifier<bool> moderatedAudioAvailable = ValueNotifier<bool>(false);

  /// Non-null when moderated audio failed / disappeared unexpectedly.
  final ValueNotifier<String?> moderatedAudioError = ValueNotifier<String?>(null);

  /// Effective moderated-audio delay (ms) used to delay viewer video playout.
  final ValueNotifier<int> moderatedAudioDelayMs =
      ValueNotifier<int>(kDefaultModeratedAudioDelayMs);

  int? _lastCaptionChunkIndex;
  String _lastCaptionDisplay = '';
  String _lastFinalTranscript = '';
  bool _captionNotifierDisposed = false;
  bool _moderatedNotifierDisposed = false;
  bool _delayNotifierDisposed = false;
  bool _errorNotifierDisposed = false;
  String _role = '';
  bool _sawModeratedTrack = false;
  Timer? _moderatedWaitTimer;
  Timer? _videoPlayoutRetryTimer;
  int _lastAppliedVideoDelayMs = -1;
  int _lastLoggedEffectiveDelayMs = -1;
  int _videoPlayoutApplyAttempts = 0;

  Room? get room => _room;
  ConnectionState get connectionState =>
      _room?.connectionState ?? ConnectionState.disconnected;
  String get status => _status;
  Object? get lastError => _lastError;
  bool get isConnecting => _connecting;
  bool get isConnected => connectionState == ConnectionState.connected;
  String get role => _role;
  bool get isViewer => _role == 'viewer';

  /// Local camera track for host preview (null for viewers).
  VideoTrack? get localVideoTrack {
    final pubs = _room?.localParticipant?.videoTrackPublications;
    if (pubs == null) return null;
    for (final pub in pubs) {
      if (!pub.isScreenShare && pub.track != null) {
        return pub.track;
      }
    }
    return null;
  }

  /// All remote camera tracks currently subscribed in the room.
  List<VideoTrack> get remoteVideoTracks {
    final tracks = <VideoTrack>[];
    final remotes = _room?.remoteParticipants.values;
    if (remotes == null) return tracks;

    // Prefer unmuted tracks first, then any remaining subscribed tracks.
    for (final participant in remotes) {
      for (final pub in participant.videoTrackPublications) {
        if (!pub.isScreenShare && pub.track != null && !pub.muted) {
          tracks.add(pub.track!);
        }
      }
    }
    for (final participant in remotes) {
      for (final pub in participant.videoTrackPublications) {
        final track = pub.track;
        if (!pub.isScreenShare && track != null && !tracks.contains(track)) {
          tracks.add(track);
        }
      }
    }
    return tracks;
  }

  /// First remote camera track (host video for viewers).
  VideoTrack? get remoteVideoTrack {
    final tracks = remoteVideoTracks;
    return tracks.isEmpty ? null : tracks.first;
  }

  bool get hasRemoteVideo => remoteVideoTracks.isNotEmpty;

  /// Remote human viewers currently connected (excludes the ASR agent).
  int get connectedViewerCount {
    final remotes = _room?.remoteParticipants.values;
    if (remotes == null) return 0;
    var count = 0;
    for (final p in remotes) {
      if (p.identity.startsWith(kAsrAgentIdentityPrefix)) continue;
      count++;
    }
    return count;
  }

  static bool isAsrAgentIdentity(String identity) =>
      identity.startsWith(kAsrAgentIdentityPrefix);

  static bool isModeratedAudioPublication(RemoteTrackPublication publication) =>
      publication.kind == TrackType.AUDIO &&
      publication.name == kModeratedAudioTrackName;

  /// Requests a temporary participant token from FastAPI.
  ///
  /// Does not log [LiveKitTokenResult.participantToken].
  static Future<LiveKitTokenResult> fetchToken({
    required String roomName,
    required String participantIdentity,
    required String participantName,
    required String role,
  }) async {
    final uri = Uri.parse('${BullyingService.baseUrl}/live/token');
    final response = await http
        .post(
          uri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'room_name': roomName,
            'participant_identity': participantIdentity,
            'participant_name': participantName,
            'role': role,
          }),
        )
        .timeout(const Duration(seconds: 20));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Token request failed (${response.statusCode}). '
        'Is the backend reachable at ${BullyingService.baseUrl}?',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw StateError('Unexpected token response from server.');
    }

    final result = LiveKitTokenResult.fromJson(decoded);
    if (result.serverUrl.isEmpty || result.participantToken.isEmpty) {
      throw StateError('Token response missing server_url or participant_token.');
    }
    debugPrint(
      'LiveKitService: token OK room=${result.roomName} '
      'role=${result.role} identity=${result.participantIdentity}',
    );
    return result;
  }

  /// Host: fetch token, connect, publish camera + microphone.
  Future<void> connectAsHost({
    required String roomName,
    required String participantIdentity,
    required String participantName,
  }) async {
    await _connect(
      roomName: roomName,
      participantIdentity: participantIdentity,
      participantName: participantName,
      role: 'host',
      publishMedia: true,
    );
  }

  /// Viewer: fetch token, connect, subscribe only (no publish).
  Future<void> connectAsViewer({
    required String roomName,
    required String participantIdentity,
    required String participantName,
  }) async {
    await _connect(
      roomName: roomName,
      participantIdentity: participantIdentity,
      participantName: participantName,
      role: 'viewer',
      publishMedia: false,
    );
  }

  Future<void> _connect({
    required String roomName,
    required String participantIdentity,
    required String participantName,
    required String role,
    required bool publishMedia,
  }) async {
    if (_disposed) return;
    if (_connecting || isConnected) {
      throw StateError('Already connecting or connected to a LiveKit room.');
    }

    _connecting = true;
    _lastError = null;
    _role = role;
    _setModeratedAudioAvailable(false);
    _setStatus(publishMedia ? 'Requesting host token…' : 'Requesting viewer token…');

    try {
      final tokenResult = await fetchToken(
        roomName: roomName,
        participantIdentity: participantIdentity,
        participantName: participantName,
        role: role,
      );
      if (_disposed) return;

      _setStatus('Connecting to room…');

      final room = Room(
        roomOptions: const RoomOptions(
          adaptiveStream: true,
          dynacast: true,
        ),
      );
      final listener = room.createListener();
      _attachListeners(room, listener);

      // Token is passed to connect only — not stored on this service.
      final serverUrl = tokenResult.serverUrl;
      final participantToken = tokenResult.participantToken;
      await room.connect(serverUrl, participantToken);
      if (_disposed) {
        await room.disconnect();
        await room.dispose();
        await listener.dispose();
        return;
      }

      _room = room;
      _listener = listener;
      // Apply audio policy to tracks already present (agent may join first/last).
      await _applyAudioRoutingForRoom(room);
      _scanAgentDelayAttributes(room);
      _setStatus(
        publishMedia ? 'Connected — enabling camera…' : 'Connected — waiting for host…',
      );

      if (publishMedia) {
        final local = room.localParticipant;
        if (local == null) {
          throw StateError('Local participant missing after connect.');
        }
        try {
          await local.setCameraEnabled(true);
        } catch (e) {
          throw StateError('Camera could not be enabled: $e');
        }
        try {
          await local.setMicrophoneEnabled(true);
        } catch (e) {
          throw StateError('Microphone could not be enabled: $e');
        }
        _setStatus('You are live');
      } else {
        _setStatus(
          hasRemoteVideo ? 'Watching host' : 'Connected — waiting for host video…',
        );
        _armModeratedAudioWaitTimer();
      }
      _notify();
    } catch (e) {
      _lastError = e;
      _setStatus('Error: $e');
      await disconnect();
      rethrow;
    } finally {
      _connecting = false;
      _notify();
    }
  }

  void _attachListeners(Room room, EventsListener<RoomEvent> listener) {
    room.addListener(_onRoomChanged);

    listener
      ..on<RoomConnectedEvent>((_) {
        if (_disposed) return;
        _setStatus('Connected');
      })
      ..on<RoomDisconnectedEvent>((event) {
        if (_disposed) return;
        final reason = event.reason?.name ?? 'unknown';
        _clearCaptions();
        _clearModeratedAudioState();
        _setStatus('Disconnected ($reason)');
        _notify();
      })
      ..on<RoomReconnectingEvent>((_) {
        if (_disposed) return;
        _setStatus('Reconnecting…');
      })
      ..on<RoomReconnectedEvent>((_) {
        if (_disposed) return;
        _setStatus('Reconnected');
      })
      ..on<TrackSubscribedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: subscribed ${event.track.kind.name} '
          'name=${event.publication.name} '
          'from ${event.participant.identity}',
        );
        if (event.track.kind == TrackType.AUDIO) {
          if (event.publication.name == kModeratedAudioTrackName) {
            debugPrint(
              'LiveKitService: Viewer subscribed to $kModeratedAudioTrackName '
              'from ${event.participant.identity}',
            );
          }
          unawaited(_routeRemoteAudio(event.publication, event.participant));
        }
        if (event.track.kind == TrackType.VIDEO) {
          _setStatus('Watching host');
          // Align host camera playout with moderated-audio delay (Web only).
          // Force re-apply — transceiver may have just become ready.
          _lastAppliedVideoDelayMs = -1;
          _applyViewerVideoPlayoutDelay(force: true);
          _armVideoPlayoutRetry();
        }
        _notify();
      })
      ..on<TrackUnsubscribedEvent>((event) {
        if (_disposed) return;
        if (isModeratedAudioPublication(event.publication)) {
          debugPrint(
            'LiveKitService: moderated audio track unsubscribed '
            'name=${event.publication.name}',
          );
          _setModeratedAudioAvailable(false);
          if (_sawModeratedTrack) {
            _setModeratedAudioError('Moderated audio unavailable');
          }
        }
        _notify();
      })
      ..on<ParticipantConnectedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: participant joined ${event.participant.identity}',
        );
        _readDelayFromParticipant(event.participant);
        _notify();
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: participant left ${event.participant.identity}',
        );
        _notify();
      })
      ..on<ParticipantAttributesChanged>((event) {
        if (_disposed) return;
        _readDelayFromParticipant(event.participant);
      })
      // DataReceivedEvent covers both reliable and lossy user data packets
      // (LiveKit SDK emits the same RoomEvent for either DataPacket kind).
      ..on<DataReceivedEvent>(_onDataReceived);
  }

  /// Stage 1 audio policy:
  /// - Viewer: play only [kModeratedAudioTrackName].
  /// - Mute raw host mic only while moderated audio is available (no echo).
  /// - Host: disable all remote audio (avoid delayed self-echo).
  Future<void> _routeRemoteAudio(
    RemoteTrackPublication publication,
    RemoteParticipant participant,
  ) async {
    if (_disposed || publication.kind != TrackType.AUDIO) return;

    final isModerated = isModeratedAudioPublication(publication);

    if (!isViewer) {
      try {
        await publication.disable();
      } catch (e) {
        debugPrint('LiveKitService: host audio disable failed: $e');
      }
      return;
    }

    if (isModerated) {
      try {
        await publication.enable();
        _sawModeratedTrack = true;
        _setModeratedAudioError(null);
        _setModeratedAudioAvailable(true);
        debugPrint(
          'LiveKitService: playing $kModeratedAudioTrackName '
          'from ${participant.identity}',
        );
        // Mute raw host mic only after moderated track is actually playing.
        await _muteRawRemoteAudio(exceptModerated: true);
      } catch (e) {
        debugPrint('LiveKitService: enable moderated audio failed: $e');
        _setModeratedAudioAvailable(false);
        _setModeratedAudioError('Moderated audio unavailable');
      }
      return;
    }

    // Raw host (or other) audio: mute only while moderated track is available.
    if (moderatedAudioAvailable.value) {
      try {
        await publication.disable();
        debugPrint(
          'LiveKitService: muted raw remote audio '
          'name=${publication.name} from ${participant.identity}',
        );
      } catch (e) {
        debugPrint('LiveKitService: disable raw audio failed: $e');
      }
    } else {
      // Keep muted for safety (never fall back to raw mic), but do not pretend
      // moderated audio is ready.
      try {
        await publication.disable();
      } catch (_) {}
    }
  }

  Future<void> _muteRawRemoteAudio({required bool exceptModerated}) async {
    final room = _room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        if (!publication.subscribed) continue;
        if (exceptModerated && isModeratedAudioPublication(publication)) {
          continue;
        }
        try {
          await publication.disable();
        } catch (_) {}
      }
    }
  }

  Future<void> _applyAudioRoutingForRoom(Room room) async {
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        if (!publication.subscribed) continue;
        await _routeRemoteAudio(publication, participant);
      }
    }
  }

  void _armModeratedAudioWaitTimer() {
    _moderatedWaitTimer?.cancel();
    if (!isViewer) return;
    _moderatedWaitTimer = Timer(const Duration(seconds: 12), () {
      if (_disposed || !isViewer) return;
      if (moderatedAudioAvailable.value) return;
      _setModeratedAudioError('Moderated audio unavailable');
      debugPrint(
        'LiveKitService: timed out waiting for $kModeratedAudioTrackName',
      );
    });
  }

  void _setModeratedAudioAvailable(bool value) {
    if (_moderatedNotifierDisposed) return;
    if (value) {
      _moderatedWaitTimer?.cancel();
      _moderatedWaitTimer = null;
    }
    if (moderatedAudioAvailable.value != value) {
      moderatedAudioAvailable.value = value;
    }
  }

  void _setModeratedAudioError(String? value) {
    if (_errorNotifierDisposed) return;
    if (moderatedAudioError.value != value) {
      moderatedAudioError.value = value;
    }
  }

  void _setModeratedAudioDelayMs(int ms) {
    if (_delayNotifierDisposed) return;
    // Round to 50 ms steps; ignore tiny measurement noise.
    // NOTE: This only stores the *reported* audio delay for video sync math.
    // It does NOT change the Python moderated-audio buffer.
    final clamped = ms.clamp(50, 5000);
    final rounded = ((clamped / 50).round() * 50).clamp(50, 5000);
    final prev = moderatedAudioDelayMs.value;
    if ((rounded - prev).abs() < videoDelayChangeThresholdMs &&
        prev != kDefaultModeratedAudioDelayMs) {
      if (_lastAppliedVideoDelayMs < 0) {
        _applyViewerVideoPlayoutDelay(force: true);
      }
      return;
    }
    if (prev != rounded) {
      moderatedAudioDelayMs.value = rounded;
      debugPrint('LiveKitService: moderated audio delay set to ${rounded}ms');
    }
    // Video only — audio delay from the agent is unchanged.
    _applyViewerVideoPlayoutDelay(force: true);
    _armVideoPlayoutRetry();
  }

  /// Retry applying video playout delay for a short window after connect /
  /// track subscribe — the RTCRtpReceiver can appear slightly later.
  void _armVideoPlayoutRetry() {
    if (!isViewer || !isWebVideoPlayoutDelaySupported) return;
    _videoPlayoutRetryTimer?.cancel();
    _videoPlayoutApplyAttempts = 0;
    _videoPlayoutRetryTimer =
        Timer.periodic(const Duration(milliseconds: 800), (timer) {
      if (_disposed || !isViewer) {
        timer.cancel();
        return;
      }
      _videoPlayoutApplyAttempts += 1;
      _applyViewerVideoPlayoutDelay(force: true);
      // Stop once applied successfully a few times, or after ~12s.
      if (_lastAppliedVideoDelayMs >= 0 && _videoPlayoutApplyAttempts >= 3) {
        timer.cancel();
      } else if (_videoPlayoutApplyAttempts >= 15) {
        timer.cancel();
        debugPrint(
          'LiveKitService: video playout delay retries exhausted '
          '(lastApplied=$_lastAppliedVideoDelayMs)',
        );
      }
    });
  }

  /// Viewer-only: delay host *video* playout using browser RTCRtpReceiver
  /// (`jitterBufferTarget` / `playoutDelayHint`) so lips match the already
  /// delayed `cybersafe_moderated_audio`. Never touches host preview or
  /// moderated audio. No-op on non-web platforms.
  ///
  /// Does NOT use RepaintBoundary / screenshots / Dart frame queues.
  void _applyViewerVideoPlayoutDelay({bool force = false}) {
    if (_disposed || !isViewer) return;
    if (!isWebVideoPlayoutDelaySupported) return;

    final audioMs = moderatedAudioDelayMs.value;
    final effectiveMs = (audioMs + videoSyncOffsetMs).clamp(50, 4000);

    // Skip re-applying for tiny effective-delay changes (unless forced).
    if (!force &&
        _lastAppliedVideoDelayMs >= 0 &&
        (effectiveMs - _lastAppliedVideoDelayMs).abs() <
            videoDelayChangeThresholdMs) {
      return;
    }

    final room = _room;
    if (room == null) return;

    var applied = 0;
    var missingReceiver = 0;
    for (final participant in room.remoteParticipants.values) {
      // Skip the ASR agent — only delay the host camera.
      if (isAsrAgentIdentity(participant.identity)) continue;
      for (final pub in participant.videoTrackPublications) {
        if (pub.isScreenShare) continue;
        final track = pub.track;
        if (track == null) continue;
        if (track.receiver == null) {
          missingReceiver += 1;
          continue;
        }
        final ok = applyRemoteVideoPlayoutDelayMs(
          receiver: track.receiver,
          delayMs: effectiveMs,
        );
        if (ok) applied += 1;
      }
    }

    if (applied > 0) {
      _lastAppliedVideoDelayMs = effectiveMs;
      if ((effectiveMs - _lastLoggedEffectiveDelayMs).abs() >=
              videoDelayChangeThresholdMs ||
          _lastLoggedEffectiveDelayMs < 0) {
        _lastLoggedEffectiveDelayMs = effectiveMs;
        debugPrint(
          'LiveViewerPage: effective video delay=$effectiveMs '
          'audio=$audioMs offset=$videoSyncOffsetMs',
        );
      }
    } else if (missingReceiver > 0) {
      debugPrint(
        'LiveKitService: video playout delay pending '
        '(missingReceiver=$missingReceiver effectiveMs=$effectiveMs)',
      );
    }
  }

  void _readDelayFromParticipant(Participant participant) {
    if (!isAsrAgentIdentity(participant.identity)) return;
    final raw = participant.attributes['moderated_audio_delay_ms'];
    if (raw == null) return;
    final ms = int.tryParse(raw);
    if (ms != null) {
      _setModeratedAudioDelayMs(ms);
    }
  }

  void _scanAgentDelayAttributes(Room room) {
    for (final p in room.remoteParticipants.values) {
      _readDelayFromParticipant(p);
    }
  }

  void _onDataReceived(DataReceivedEvent event) {
    if (_disposed) return;

    // Log every packet topic before filtering (sync must not block ASR).
    final topic = (event.topic ?? '').trim();
    debugPrint(
      'LiveKitService: data packet received topic=$topic '
      'bytes=${event.data.length}',
    );

    Map<String, dynamic>? map;
    try {
      final raw = utf8.decode(event.data, allowMalformed: true);
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        map = Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('LiveKitService: data packet decode error: $e');
      return;
    }
    if (map == null) return;

    final type = map['type']?.toString().trim() ?? '';
    // Prefer exact topic match; fall back to payload type when topic is missing
    // (some SDK paths deliver UserPacket.payload without topic populated).
    final isSync =
        topic == kLiveSyncTopic || (topic.isEmpty && type == 'sync');
    final isAsr = topic == kLiveAsrTopic || (topic.isEmpty && type == 'asr');

    if (isSync) {
      _applySyncMap(map);
      // Do not prevent later ASR packets — sync handling ends here only for
      // this packet.
      return;
    }

    if (!isAsr) {
      return;
    }

    _applyAsrCaptionMap(map);
  }

  void _applySyncMap(Map<String, dynamic> map) {
    try {
      final ms = map['moderated_audio_delay_ms'];
      if (ms is int) {
        _setModeratedAudioDelayMs(ms);
      } else if (ms is num) {
        _setModeratedAudioDelayMs(ms.round());
      } else if (ms != null) {
        final parsed = int.tryParse(ms.toString());
        if (parsed != null) _setModeratedAudioDelayMs(parsed);
      }
    } catch (e) {
      debugPrint('LiveKitService: sync parse error: $e');
    }
  }

  void _applyAsrCaptionMap(Map<String, dynamic> map) {
    try {
      final censored = map['censored_transcript']?.toString().trim() ?? '';
      final rawTranscript = map['raw_transcript']?.toString().trim() ?? '';
      final partial = map['partial_transcript']?.toString().trim() ?? '';
      final finalTranscript = map['final_transcript']?.toString().trim() ?? '';
      final chunkIndex = _asInt(map['chunk_index']);

      // Never clear the visible caption just because this chunk is empty.
      if (censored.isEmpty &&
          rawTranscript.isEmpty &&
          partial.isEmpty &&
          finalTranscript.isEmpty) {
        return;
      }

      // Viewer priority: censored → partial → latest new final segment.
      // Host: prefer raw for Stage 2 verification, then same fallbacks.
      final String? display;
      if (isViewer) {
        if (censored.isNotEmpty) {
          display = censored;
        } else if (partial.isNotEmpty) {
          display = partial;
        } else if (finalTranscript.isNotEmpty) {
          display = _latestNewFinalSegment(finalTranscript);
        } else {
          display = null;
        }
      } else {
        if (rawTranscript.isNotEmpty) {
          display = rawTranscript;
        } else if (censored.isNotEmpty) {
          display = censored;
        } else if (partial.isNotEmpty) {
          display = partial;
        } else if (finalTranscript.isNotEmpty) {
          display = _latestNewFinalSegment(finalTranscript);
        } else {
          display = null;
        }
      }

      if (display == null || display.isEmpty) {
        // Keep the most recent non-empty caption on screen.
        return;
      }

      // Skip duplicate captions (same chunk / same text).
      if (chunkIndex != null && chunkIndex == _lastCaptionChunkIndex) {
        return;
      }
      if (display == _lastCaptionDisplay) return;

      _lastCaptionDisplay = display;
      if (chunkIndex != null) {
        _lastCaptionChunkIndex = chunkIndex;
      }
      if (!_captionNotifierDisposed) {
        captionText.value = display;
      }
      debugPrint('LiveKitService: caption updated text=$display');
    } catch (e) {
      debugPrint('LiveKitService: ASR caption parse error: $e');
    }
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  /// Return only newly appended final-transcript words when it grows.
  String? _latestNewFinalSegment(String finalTranscript) {
    final current = finalTranscript.trim();
    if (current.isEmpty) return null;

    final previous = _lastFinalTranscript;
    _lastFinalTranscript = current;

    if (previous.isEmpty) {
      return _recentPhrase(current);
    }
    if (current == previous) {
      return null;
    }

    final prevTokens =
        previous.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final curTokens =
        current.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

    var i = 0;
    while (i < prevTokens.length &&
        i < curTokens.length &&
        prevTokens[i] == curTokens[i]) {
      i++;
    }
    if (i < prevTokens.length) {
      // Revised earlier words — only accept growth past previous token count.
      if (curTokens.length > prevTokens.length) {
        final grown = curTokens.sublist(prevTokens.length).join(' ').trim();
        return grown.isEmpty ? null : grown;
      }
      return _recentPhrase(current);
    }
    final grown = curTokens.sublist(i).join(' ').trim();
    return grown.isEmpty ? null : grown;
  }

  /// Prefer a short ending of the accumulated final transcript.
  static String _recentPhrase(String finalTranscript) {
    final t = finalTranscript.trim();
    if (t.length <= 140) return t;
    final cut = t.substring(t.length - 140);
    final space = cut.indexOf(' ');
    if (space > 0 && space < cut.length - 1) {
      return cut.substring(space + 1).trim();
    }
    return cut.trim();
  }

  void _clearCaptions() {
    _lastCaptionChunkIndex = null;
    _lastCaptionDisplay = '';
    _lastFinalTranscript = '';
    if (_captionNotifierDisposed) return;
    if (captionText.value.isNotEmpty) {
      captionText.value = '';
    }
  }

  void _clearModeratedAudioState() {
    _moderatedWaitTimer?.cancel();
    _moderatedWaitTimer = null;
    _videoPlayoutRetryTimer?.cancel();
    _videoPlayoutRetryTimer = null;
    _lastAppliedVideoDelayMs = -1;
    _lastLoggedEffectiveDelayMs = -1;
    _videoPlayoutApplyAttempts = 0;
    _sawModeratedTrack = false;
    _setModeratedAudioAvailable(false);
    _setModeratedAudioError(null);
    // Reset stored measured delay for the next session only — does not touch
    // the Python audio buffer.
    if (!_delayNotifierDisposed &&
        moderatedAudioDelayMs.value != kDefaultModeratedAudioDelayMs) {
      moderatedAudioDelayMs.value = kDefaultModeratedAudioDelayMs;
    }
  }

  void _onRoomChanged() {
    if (_disposed) return;
    _notify();
  }

  void _setStatus(String value) {
    _status = value;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Leaves the room, stops local A/V, clears the in-memory token.
  Future<void> disconnect() async {
    final room = _room;
    final listener = _listener;
    _room = null;
    _listener = null;
    _clearCaptions();
    _clearModeratedAudioState();

    if (room != null) {
      room.removeListener(_onRoomChanged);
      try {
        final local = room.localParticipant;
        if (local != null) {
          try {
            await local.setCameraEnabled(false);
          } catch (_) {}
          try {
            await local.setMicrophoneEnabled(false);
          } catch (_) {}
        }
        await room.disconnect();
      } catch (e) {
        debugPrint('LiveKitService: disconnect error: $e');
      }
      try {
        await room.dispose();
      } catch (_) {}
    }

    if (listener != null) {
      try {
        await listener.dispose();
      } catch (_) {}
    }

    if (!_disposed) {
      _setStatus('Disconnected');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _clearCaptions();
    _clearModeratedAudioState();
    _captionNotifierDisposed = true;
    _moderatedNotifierDisposed = true;
    _delayNotifierDisposed = true;
    _errorNotifierDisposed = true;
    captionText.dispose();
    moderatedAudioAvailable.dispose();
    moderatedAudioError.dispose();
    moderatedAudioDelayMs.dispose();
    unawaited(disconnect());
    super.dispose();
  }
}
