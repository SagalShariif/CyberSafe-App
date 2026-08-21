import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart' hide TimeoutException;

import '../config/call_backend_config.dart';
import 'call_timing.dart';

/// Which remote call audio the local listener is playing.
/// [waiting] = no remote peer audio track available yet (not a silent hold for mod).
/// [raw] = playing the other participant's microphone.
/// [moderated] = playing `call_mod_<otherUid>` from the call ASR agent.
enum CallRemoteAudioMode { waiting, moderated, raw }

/// Remote call-peer camera publication (not local, not agent).
enum CallRemoteCameraState { unavailable, unpublished, muted, on }

/// Prefix for per-speaker moderated tracks published by [call_asr_agent].
/// Track name format: `call_mod_<speakerUid>`.
const String kCallModTrackPrefix = 'call_mod_';

/// Temporary LiveKit credentials from FastAPI `POST /calls/token`.
class CallLiveKitTokenResult {
  final String serverUrl;
  final String participantToken;
  final String roomName;

  const CallLiveKitTokenResult({
    required this.serverUrl,
    required this.participantToken,
    required this.roomName,
  });

  factory CallLiveKitTokenResult.fromJson(Map<String, dynamic> json) {
    return CallLiveKitTokenResult(
      serverUrl: (json['server_url'] ?? '').toString().trim(),
      participantToken: (json['participant_token'] ?? '').toString().trim(),
      roomName: (json['room_name'] ?? '').toString().trim(),
    );
  }
}

/// Call-only LiveKit client (Stage 2). Separate from social [LiveKitService].
class CallLiveKitService extends ChangeNotifier {
  static const Duration tokenHttpTimeout = Duration(seconds: 15);
  static const Duration roomConnectTimeout = Duration(seconds: 30);
  static const Duration prepareConnectionTimeout = Duration(seconds: 3);
  /// Optional video camera only — must not block call join.
  static const Duration cameraEnableTimeout = Duration(seconds: 8);

  /// Explicit WebRTC voice processing for private calls (supported by livekit_client).
  /// stopAudioCaptureOnMute: false — mute must not tear down the track, otherwise
  /// unmute can publish a second microphone publication.
  static const AudioCaptureOptions callAudioCaptureOptions = AudioCaptureOptions(
    echoCancellation: true,
    noiseSuppression: true,
    autoGainControl: true,
    highPassFilter: false,
    typingNoiseDetection: true,
    voiceIsolation: true,
    stopAudioCaptureOnMute: false,
  );

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  /// Single microphone publication for this call — mute/unmute only, never republish.
  LocalTrackPublication? _micPublication;
  bool _disposed = false;
  bool _connecting = false;
  /// Once true, disconnect/dispose of the Room runs at most once for this instance.
  bool _cleanupStarted = false;
  /// True after Room.connect + local mic succeed. Camera is optional after join.
  bool _localMediaReady = false;
  int _connectGeneration = 0;
  /// Cancels an in-flight Room.connect watchdog so a late timeout cannot dispose a live room.
  Timer? _roomConnectWatchdog;
  String? _activeCallId;
  String _status = 'Idle';
  Object? _lastError;
  bool _micEnabled = false;
  bool _cameraEnabled = false;
  bool _speakerOn = false;
  bool _remoteParticipantConnected = false;
  /// True once a remote peer has joined this Room — used so a later disconnect
  /// is not mislabeled as "Waiting for participant…".
  bool _everHadRemoteParticipant = false;
  String? _remoteDisplayName;
  /// True when the remote *call peer* microphone publication is muted.
  /// Never derived from the ASR agent or `call_mod_*` tracks.
  bool _remoteMicrophoneMuted = false;
  CallRemoteCameraState _remoteCameraState = CallRemoteCameraState.unavailable;

  /// Local Firebase UID (LiveKit identity) for this call peer.
  String? _localUid;

  /// Current remote playback path. Starts [waiting] until a peer mic exists,
  /// then [raw] immediately — never silence an available peer microphone.
  CallRemoteAudioMode _remoteAudioMode = CallRemoteAudioMode.waiting;

  /// Speaker UID of the active remote moderated track (if any).
  String? _activeRemoteModSpeakerUid;

  /// True once we have successfully routed to moderated audio this call.
  bool _everHadRemoteModeratedAudio = false;

  /// Coalesce rapid track events into one routing pass.
  int _audioRouteGeneration = 0;

  bool get isConnecting => _connecting;
  bool get isConnected =>
      _room != null &&
      _room!.connectionState == ConnectionState.connected;
  bool get isLocalMediaReady => _localMediaReady;
  String get status => _status;
  Object? get lastError => _lastError;
  bool get isMicrophoneEnabled => _micEnabled;
  bool get isCameraEnabled => _cameraEnabled;
  bool get isSpeakerOn => _speakerOn;
  bool get hasRemoteParticipant => _remoteParticipantConnected;
  String? get remoteDisplayName => _remoteDisplayName;
  bool get isRemoteMicrophoneMuted => _remoteMicrophoneMuted;
  CallRemoteCameraState get remoteCameraState => _remoteCameraState;
  bool get isRemoteCameraOn =>
      _remoteCameraState == CallRemoteCameraState.on;
  CallRemoteAudioMode get remoteAudioMode => _remoteAudioMode;

  /// Parse `call_mod_<speakerUid>` → speaker UID, or null if not a mod track.
  static String? speakerUidFromCallModTrackName(String? name) {
    final n = (name ?? '').trim();
    if (!n.startsWith(kCallModTrackPrefix)) return null;
    final uid = n.substring(kCallModTrackPrefix.length).trim();
    return uid.isEmpty ? null : uid;
  }

  static bool isCallModTrackName(String? name) =>
      speakerUidFromCallModTrackName(name) != null;

  static bool isCallAsrAgentParticipant(RemoteParticipant participant) {
    final id = participant.identity;
    if (id.startsWith('cybersafe-call-asr') ||
        id.startsWith('cybersafe-asr-agent')) {
      return true;
    }
    final role = (participant.attributes['role'] ?? '').toLowerCase();
    return role == 'call_asr_agent' || role == 'asr_agent';
  }

  static bool isCallPeerParticipant(RemoteParticipant participant) =>
      !isCallAsrAgentParticipant(participant);

  VideoTrack? get localVideoTrack {
    final pubs = _room?.localParticipant?.videoTrackPublications;
    if (pubs == null) return null;
    for (final pub in pubs) {
      final track = pub.track;
      if (track is VideoTrack && !pub.muted) return track;
    }
    return null;
  }

  VideoTrack? get remoteVideoTrack {
    final room = _room;
    if (room == null) return null;
    for (final participant in room.remoteParticipants.values) {
      if (!isCallPeerParticipant(participant)) continue;
      for (final pub in participant.videoTrackPublications) {
        if (pub.source == TrackSource.screenShareVideo) continue;
        final track = pub.track;
        if (track is VideoTrack && pub.subscribed && !pub.muted) {
          return track;
        }
      }
    }
    return null;
  }

  /// Active remote call audio for UI/debug. Null only while [waiting] (no peer track yet).
  AudioTrack? get remoteAudioTrack {
    final room = _room;
    if (room == null) return null;
    if (_remoteAudioMode == CallRemoteAudioMode.waiting) return null;

    final localUid = _localUid ?? '';
    final preferredModSpeaker = _activeRemoteModSpeakerUid;

    if (_remoteAudioMode == CallRemoteAudioMode.moderated &&
        preferredModSpeaker != null) {
      for (final participant in room.remoteParticipants.values) {
        for (final pub in participant.audioTrackPublications) {
          final speaker = speakerUidFromCallModTrackName(pub.name);
          if (speaker == preferredModSpeaker &&
              pub.subscribed &&
              pub.track is AudioTrack) {
            return pub.track as AudioTrack;
          }
        }
      }
    }

    if (_remoteAudioMode == CallRemoteAudioMode.raw) {
      for (final participant in room.remoteParticipants.values) {
        if (!isCallPeerParticipant(participant)) continue;
        for (final pub in participant.audioTrackPublications) {
          if (isCallModTrackName(pub.name)) continue;
          final track = pub.track;
          if (track is AudioTrack && pub.subscribed) return track;
        }
      }
    }

    // Last resort only when already on moderated: any non-self mod track.
    if (_remoteAudioMode == CallRemoteAudioMode.moderated) {
      for (final participant in room.remoteParticipants.values) {
        for (final pub in participant.audioTrackPublications) {
          final speaker = speakerUidFromCallModTrackName(pub.name);
          if (speaker == null || speaker == localUid) continue;
          final track = pub.track;
          if (track is AudioTrack && pub.subscribed) return track;
        }
      }
    }
    return null;
  }

  void _notify() {
    // Never notify after ChangeNotifier.dispose or during Room teardown.
    if (_disposed || _cleanupStarted) return;
    notifyListeners();
  }

  void _setStatus(String value) {
    if (_disposed || _cleanupStarted) return;
    _status = value;
    _notify();
  }

  /// Firestore document ID only (never LiveKit roomName `call_<id>`).
  static String normalizeCallDocumentId(String raw) {
    var id = raw.trim();
    if (id.startsWith('call_')) {
      final stripped = id.substring(5);
      debugPrint(
        'CallLiveKitService: stripped call_ prefix from callId '
        'raw=$id normalized=$stripped',
      );
      id = stripped;
    }
    return id;
  }

  static String roomNameForCallId(String callDocumentId) =>
      'call_${normalizeCallDocumentId(callDocumentId)}';

  /// Strict LiveKit URL checks — rejects quotes, spaces, HTTP API paths.
  static String validateLiveKitServerUrl(String raw) {
    var url = raw.trim();
    if ((url.startsWith('"') && url.endsWith('"')) ||
        (url.startsWith("'") && url.endsWith("'"))) {
      url = url.substring(1, url.length - 1).trim();
    }
    if (url.isEmpty) {
      throw StateError('LiveKit server URL is empty.');
    }
    if (url.contains(' ') || url.contains('\n') || url.contains('\t')) {
      throw StateError('LiveKit server URL contains whitespace.');
    }
    if (url.contains('/calls/token') || url.contains('/live/token')) {
      throw StateError(
        'LiveKit server URL must not be an API path. Got: $url',
      );
    }

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw StateError('LiveKit server URL could not be parsed: $url');
    }
    if (uri.scheme != 'wss' && uri.scheme != 'ws') {
      throw StateError(
        'LiveKit server URL scheme must be wss (or ws for local). '
        'Got scheme=${uri.scheme}',
      );
    }
    if (uri.host.trim().isEmpty) {
      throw StateError('LiveKit server URL host is empty.');
    }
    if (uri.scheme == 'ws' &&
        uri.host != 'localhost' &&
        uri.host != '127.0.0.1') {
      debugPrint(
        'CallLiveKitService: warning ws:// used for non-local host=${uri.host}',
      );
    }
    return url;
  }

  static void _logTokenResponseShape(Map<String, dynamic> json) {
    final keys = json.keys.toList()..sort();
    final serverUrl = json['server_url'];
    final token = json['participant_token'];
    final roomName = json['room_name'];
    debugPrint(
      'Call token response shape:\n'
      'keys=$keys\n'
      'server_url=${serverUrl?.toString() ?? 'null'}\n'
      'server_url.runtimeType=${serverUrl.runtimeType}\n'
      'participant_token exists=${token != null && token.toString().trim().isNotEmpty}\n'
      'participant_token.runtimeType=${token.runtimeType}\n'
      'participant_token.length=${token == null ? 0 : token.toString().length}\n'
      'room_name=${roomName?.toString() ?? 'null'}\n'
      'room_name.runtimeType=${roomName.runtimeType}',
    );
  }

  static Future<CallLiveKitTokenResult> fetchToken({
    required String roomName,
    required String participantIdentity,
    required String participantName,
    required String callId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw StateError('You must be signed in to join a call.');
    }
    final idToken = await user.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw StateError('Could not refresh your sign-in token. Try again.');
    }

    final normalizedCallId = normalizeCallDocumentId(callId);
    final normalizedRoomName = roomNameForCallId(normalizedCallId);

    final baseUrl = CallBackendConfig.baseUrl;
    debugPrint('Call backend platform=${CallBackendConfig.platformLabel}');
    debugPrint('Call backend baseUrl=$baseUrl');
    final uri = Uri.parse('$baseUrl/calls/token');
    debugPrint(
      'Call token request:\n'
      'uid=${user.uid}\n'
      'callId=$normalizedCallId\n'
      'roomName=$normalizedRoomName\n'
      'fullUrl=$uri',
    );

    debugPrint('CALL TOKEN REQUEST START callId=$normalizedCallId');
    CallTiming.mark(normalizedCallId, 'calls_token_request_starts');
    final response = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Authorization': 'Bearer $idToken',
          },
          body: jsonEncode({
            'room_name': normalizedRoomName,
            'participant_identity': participantIdentity,
            'participant_name': participantName,
            'call_id': normalizedCallId,
          }),
        )
        .timeout(tokenHttpTimeout);
    CallTiming.mark(normalizedCallId, 'calls_token_response_received');
    debugPrint(
      'CALL TOKEN REQUEST COMPLETE callId=$normalizedCallId '
      'status=${response.statusCode}',
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      debugPrint(
        'Call token response ERROR status=${response.statusCode} '
        'body=${response.body}',
      );
      String detail = 'Token request failed (${response.statusCode}).';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['detail'] != null) {
          detail = decoded['detail'].toString();
        }
      } catch (_) {}
      throw StateError(detail);
    }

    final decodedRaw = jsonDecode(response.body);
    if (decodedRaw is! Map) {
      throw StateError('Unexpected call token response from server.');
    }
    final decoded = <String, dynamic>{
      for (final entry in decodedRaw.entries)
        entry.key.toString(): entry.value,
    };
    _logTokenResponseShape(decoded);

    final result = CallLiveKitTokenResult.fromJson(decoded);
    if (result.participantToken.isEmpty) {
      throw StateError('Call token response missing participant_token.');
    }
    final validatedUrl = validateLiveKitServerUrl(result.serverUrl);
    debugPrint(
      'CallLiveKitService: token OK room=${result.roomName} '
      'server_url=$validatedUrl tokenPresent=true',
    );
    return CallLiveKitTokenResult(
      serverUrl: validatedUrl,
      participantToken: result.participantToken,
      roomName: result.roomName,
    );
  }

  /// Idempotent Room teardown. Safe to call from End Call, status listener,
  /// connect failure, and [dispose] — runs exactly once.
  Future<void> _cleanupRoomOnce({
    required String reason,
    Room? room,
    EventsListener<RoomEvent>? listener,
  }) async {
    if (_cleanupStarted) {
      debugPrint('CALL CLEANUP skipped — already started (requested reason=$reason)');
      return;
    }
    _cleanupStarted = true;
    _localMediaReady = false;
    _connecting = false;
    _audioRouteGeneration += 1;

    final targetRoom = room ?? _room;
    final targetListener = listener ?? _listener;
    // Clear service refs first so late Room events cannot re-enter UI/notify.
    _room = null;
    _listener = null;
    _micPublication = null;
    _micEnabled = false;
    _cameraEnabled = false;
    _remoteParticipantConnected = false;
    _everHadRemoteParticipant = false;
    _remoteDisplayName = null;
    _remoteMicrophoneMuted = false;
    _remoteCameraState = CallRemoteCameraState.unavailable;
    _localUid = null;
    _remoteAudioMode = CallRemoteAudioMode.waiting;
    _activeRemoteModSpeakerUid = null;
    _everHadRemoteModeratedAudio = false;

    debugPrint(
      'CALL CLEANUP START reason=$reason '
      'roomHash=${targetRoom?.hashCode} '
      'listener=${targetListener != null}',
    );
    debugPrint(StackTrace.current.toString());

    // Detach listeners before disconnect so emissions cannot hit handlers.
    if (targetRoom != null) {
      try {
        targetRoom.removeListener(_onRoomChanged);
      } catch (_) {}
    }
    if (targetListener != null) {
      try {
        await targetListener.dispose();
      } catch (_) {}
    }

    if (targetRoom != null) {
      // Best-effort mute once; do not dispose publications individually —
      // Room.disconnect / Room.dispose owns track teardown.
      final local = targetRoom.localParticipant;
      if (local != null) {
        try {
          final mic = local.getTrackPublicationBySource(TrackSource.microphone);
          if (mic != null) {
            await mic.mute(stopOnMute: false);
          }
        } catch (_) {}
        try {
          await local.setCameraEnabled(false);
        } catch (_) {}
      }
      try {
        if (targetRoom.connectionState != ConnectionState.disconnected) {
          await targetRoom.disconnect();
        }
      } catch (_) {}
      try {
        await targetRoom.dispose();
      } catch (e) {
        debugPrint('CALL CLEANUP room.dispose ignored: $e');
      }
    }

    debugPrint('CALL CLEANUP COMPLETE reason=$reason');
  }

  Future<void> _abortConnectIfStale({
    required int generation,
    required Room? room,
    required EventsListener<RoomEvent>? listener,
  }) async {
    if (!_disposed && generation == _connectGeneration && !_cleanupStarted) {
      return;
    }
    // Never tear down a room that already finished local join successfully
    // due only to a generation bump — ActiveCallPage dispose/disconnect owns
    // that teardown with an explicit reason.
    if (_localMediaReady && !_cleanupStarted) {
      debugPrint(
        'CALL CLEANUP skipped — local join already complete '
        '(disposed=$_disposed generationMatch=${generation == _connectGeneration})',
      );
      return;
    }
    if (_cleanupStarted) {
      throw StateError('Call connect aborted — cleanup already in progress.');
    }
    await _cleanupRoomOnce(
      reason: _disposed ? 'widget_disposed' : 'connection_failed',
      room: room,
      listener: listener,
    );
    throw StateError('Call connect aborted before local media was ready.');
  }

  /// Connect, then publish mic. Camera is optional and starts only after join.
  /// Never publish before connect.
  ///
  /// Completes as soon as Room.connect + microphone succeed. Does **not** wait
  /// for camera, a remote participant, remote tracks, data channels, or an ASR
  /// agent.
  Future<void> connect({
    required String callId,
    required String roomName,
    required String participantIdentity,
    required String participantName,
    required bool enableCamera,
  }) async {
    if (_disposed) return;
    if (_cleanupStarted) {
      throw StateError('Call media already cleaned up.');
    }
    if (_connecting || isConnected || _localMediaReady) {
      debugPrint(
        'CALL DUPLICATE CONNECT ATTEMPT blocked '
        'connecting=$_connecting connected=$isConnected '
        'localReady=$_localMediaReady roomHash=${_room?.hashCode}',
      );
      throw StateError('Already connecting or connected to this call.');
    }

    final normalizedCallId = normalizeCallDocumentId(callId);
    final normalizedRoomName = roomNameForCallId(normalizedCallId);
    _activeCallId = normalizedCallId;
    _localUid = participantIdentity.trim();
    _remoteAudioMode = CallRemoteAudioMode.waiting;
    _activeRemoteModSpeakerUid = null;
    _everHadRemoteModeratedAudio = false;
    _remoteMicrophoneMuted = false;
    _remoteCameraState = CallRemoteCameraState.unavailable;

    debugPrint('CALL CONNECT START callId=$normalizedCallId');
    CallTiming.mark(normalizedCallId, 'call_connect_start');
    _connecting = true;
    _connectGeneration += 1;
    final generation = _connectGeneration;
    _lastError = null;
    _localMediaReady = false;
    _setStatus('Connecting…');

    Room? room;
    EventsListener<RoomEvent>? listener;

    try {
      final tokenResult = await fetchToken(
        roomName: normalizedRoomName,
        participantIdentity: participantIdentity,
        participantName: participantName,
        callId: normalizedCallId,
      );
      if (_disposed || generation != _connectGeneration) {
        throw StateError('Call connect aborted before Room was created.');
      }

      final serverUrl = validateLiveKitServerUrl(tokenResult.serverUrl);
      final participantToken = tokenResult.participantToken.trim();
      if (participantToken.isEmpty) {
        throw StateError('LiveKit token is empty after token OK.');
      }

      // Same initial RoomOptions as a working voice call. Video loudspeaker
      // is applied only AFTER Room.connect + mic — not as a pre-connect difference.
      final roomOptions = RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultAudioCaptureOptions: callAudioCaptureOptions,
        defaultAudioOutputOptions: const AudioOutputOptions(
          speakerOn: false,
        ),
      );

      room = Room(roomOptions: roomOptions);
      listener = room.createListener();
      _room = room;
      _listener = listener;
      _speakerOn = false;
      _attachListeners(room, listener);
      final activeRoom = room;
      final activeListener = listener;
      debugPrint(
        'CALL ROOM CREATED roomHash=${activeRoom.hashCode} '
        'echoCancellation=${callAudioCaptureOptions.echoCancellation} '
        'noiseSuppression=${callAudioCaptureOptions.noiseSuppression} '
        'autoGainControl=${callAudioCaptureOptions.autoGainControl} '
        'speakerRoute=earpiece',
      );

      // Bounded warm-up only — never block multi-minute on region/DNS.
      try {
        await activeRoom
            .prepareConnection(serverUrl, participantToken)
            .timeout(prepareConnectionTimeout);
      } on TimeoutException {
        debugPrint(
          'CallLiveKitService: prepareConnection timed out after '
          '${prepareConnectionTimeout.inSeconds}s — continuing to connect',
        );
      } catch (e) {
        debugPrint('CallLiveKitService: prepareConnection warning: $e');
      }
      await _abortConnectIfStale(
        generation: generation,
        room: activeRoom,
        listener: activeListener,
      );

      _setStatus('Connecting…');
      debugPrint('ROOM.CONNECT START roomHash=${activeRoom.hashCode}');
      CallTiming.mark(normalizedCallId, 'room_connect_starts');
      _roomConnectWatchdog?.cancel();
      var roomConnectCompleted = false;
      _roomConnectWatchdog = Timer(roomConnectTimeout, () {
        if (roomConnectCompleted || _localMediaReady) {
          debugPrint(
            'ROOM.CONNECT WATCHDOG ignored — connect already completed '
            'roomHash=${activeRoom.hashCode}',
          );
          return;
        }
        debugPrint(
          'ROOM.CONNECT WATCHDOG FIRED roomHash=${activeRoom.hashCode} — '
          'forcing disconnect of in-flight connect only',
        );
        // Force the await below to fail; do not run full service cleanup here.
        unawaited(activeRoom.disconnect());
      });
      try {
        await activeRoom.connect(
          serverUrl,
          participantToken,
          connectOptions: const ConnectOptions(autoSubscribe: true),
        );
        roomConnectCompleted = true;
        _roomConnectWatchdog?.cancel();
        _roomConnectWatchdog = null;
        debugPrint('ROOM.CONNECT COMPLETE roomHash=${activeRoom.hashCode}');
        CallTiming.mark(normalizedCallId, 'room_connect_completes');
        _logCallPlaybackInventory('after_room_connect');
      } catch (e, st) {
        _roomConnectWatchdog?.cancel();
        _roomConnectWatchdog = null;
        if (roomConnectCompleted || _localMediaReady) {
          debugPrint(
            'ROOM.CONNECT ignoring late error after complete: $e',
          );
        } else {
          debugPrint('ROOM.CONNECT FAILED: $e');
          debugPrint(st.toString());
          rethrow;
        }
      }

      await _abortConnectIfStale(
        generation: generation,
        room: activeRoom,
        listener: activeListener,
      );

      final local = activeRoom.localParticipant;
      if (local == null) {
        throw StateError('Local participant missing after connect.');
      }

      _setStatus('Connecting…');
      try {
        debugPrint(
          'CALL AUDIO CAPTURE REQUESTED '
          'echoCancellation=${callAudioCaptureOptions.echoCancellation} '
          'noiseSuppression=${callAudioCaptureOptions.noiseSuppression} '
          'autoGainControl=${callAudioCaptureOptions.autoGainControl} '
          'voiceIsolation=${callAudioCaptureOptions.voiceIsolation} '
          'typingNoiseDetection=${callAudioCaptureOptions.typingNoiseDetection} '
          'highPassFilter=${callAudioCaptureOptions.highPassFilter} '
          'stopAudioCaptureOnMute=${callAudioCaptureOptions.stopAudioCaptureOnMute}',
        );
        if (local.audioTrackPublications.length > 1) {
          debugPrint(
            'CALL MIC ERROR before initial enable '
            'localMicPublications=${local.audioTrackPublications.length} — '
            'refusing additional publish',
          );
        }
        await local.setMicrophoneEnabled(
          true,
          audioCaptureOptions: callAudioCaptureOptions,
        );
        _micPublication =
            local.getTrackPublicationBySource(TrackSource.microphone) ??
            (local.audioTrackPublications.isNotEmpty
                ? local.audioTrackPublications.first
                : null);
        _micEnabled = true;
        debugPrint(
          'MICROPHONE ENABLED '
          'localMicPublications=${local.audioTrackPublications.length} '
          'micPubSid=${_micPublication?.sid} '
          '(single publish path — no second mic track)',
        );
        if (local.audioTrackPublications.length > 1) {
          debugPrint(
            'CALL MIC ERROR after initial enable '
            'localMicPublications=${local.audioTrackPublications.length}',
          );
        }
        CallTiming.mark(normalizedCallId, 'microphone_enabled');
      } catch (e) {
        throw StateError('Microphone could not be enabled: $e');
      }

      // Refuse to mark ready if dispose/disconnect already tore the room down.
      if (_cleanupStarted || _disposed) {
        debugPrint(
          'CALL CONNECT aborted after media setup — cleanup already started '
          'disposed=$_disposed cleanup=$_cleanupStarted',
        );
        throw StateError('Call connect aborted during local media setup.');
      }

      // Join is ready after Room.connect + mic. Camera must not block this.
      _localMediaReady = true;
      _cameraEnabled = false;
      _roomConnectWatchdog?.cancel();
      _roomConnectWatchdog = null;

      await _abortConnectIfStale(
        generation: generation,
        room: activeRoom,
        listener: activeListener,
      );

      _logAudioPublicationCounts('local_join_complete');
      _refreshRemotePresence();
      _scheduleCallAudioRouting('local_join_complete');
      _setStatus(
        _remoteParticipantConnected
            ? 'Connected'
            : 'Waiting for participant…',
      );
      _notify();

      if (enableCamera) {
        await _enableVideoSpeakerAfterConnect(activeRoom);
        await _enableOptionalCameraAfterConnect(local);
      } else if (lkPlatformIsMobile()) {
        try {
          await activeRoom.setSpeakerOn(false);
          _speakerOn = false;
          debugPrint(
            'CALL SPEAKER ROUTE set (mobile) '
            'requested=earpiece '
            'appliedPreferSpeaker=${Hardware.instance.speakerOn} '
            'androidAudioSession=communication '
            'roomHash=${activeRoom.hashCode}',
          );
        } catch (e) {
          debugPrint('CallLiveKitService: setSpeakerOn failed: $e');
        }
      } else {
        debugPrint(
          'CALL SPEAKER ROUTE skipped on web/desktop — '
          'no earpiece route; UI preference only '
          'speakerOn=false',
        );
      }

      debugPrint('CALL CONNECT FUTURE COMPLETE roomHash=${activeRoom.hashCode}');
      CallTiming.mark(normalizedCallId, 'call_connect_future_complete');
    } catch (e, st) {
      _roomConnectWatchdog?.cancel();
      _roomConnectWatchdog = null;
      if (_localMediaReady) {
        debugPrint(
          'CallLiveKitService: ignoring error after local media ready: $e',
        );
        return;
      }
      if (_cleanupStarted || generation != _connectGeneration) {
        return;
      }
      debugPrint('CallLiveKitService.connect failed: $e');
      debugPrint(st.toString());
      _lastError = e;
      _setStatus('Error: $e');
      await _cleanupRoomOnce(
        reason: 'connection_failed',
        room: room,
        listener: listener,
      );
      room = null;
      listener = null;
      rethrow;
    } finally {
      if (generation == _connectGeneration) {
        _connecting = false;
      }
      if (!_disposed && !_cleanupStarted) {
        _notify();
      }
    }
  }

  /// Video loudspeaker only after Room.connect + mic. Never part of RoomOptions.
  Future<void> _enableVideoSpeakerAfterConnect(Room room) async {
    if (_cleanupStarted || _disposed) return;
    if (!lkPlatformIsMobile()) {
      _speakerOn = true;
      debugPrint('VIDEO SPEAKER ENABLED');
      _notify();
      return;
    }
    try {
      await room.setSpeakerOn(true);
      _speakerOn = true;
      debugPrint('VIDEO SPEAKER ENABLED');
      _notify();
    } catch (e) {
      debugPrint('CallLiveKitService: setSpeakerOn failed: $e');
    }
  }

  /// Optional camera after the call is already joined. Never disconnects the call.
  Future<void> _enableOptionalCameraAfterConnect(LocalParticipant local) async {
    if (_cleanupStarted || _disposed) return;
    debugPrint('VIDEO CAMERA ENABLE START');
    try {
      await local.setCameraEnabled(true).timeout(cameraEnableTimeout);
      if (_cleanupStarted || _disposed) return;
      _cameraEnabled = true;
      debugPrint('VIDEO CAMERA ENABLE SUCCESS');
    } on TimeoutException {
      debugPrint('VIDEO CAMERA ENABLE TIMEOUT');
      _cameraEnabled = false;
      _lastError = StateError(
        'Camera timed out. Continuing with audio only.',
      );
    } catch (e) {
      debugPrint('VIDEO CAMERA ENABLE FAILED: $e');
      _cameraEnabled = false;
      _lastError = StateError(
        'Camera could not be enabled. Continuing with audio only.',
      );
    }
    if (!_disposed && !_cleanupStarted) {
      _notify();
    }
  }

  String _classifyRemoteAudioPub(
    RemoteTrackPublication publication,
    RemoteParticipant participant,
  ) {
    final localUid = (_localUid ?? '').trim();
    final speaker = speakerUidFromCallModTrackName(publication.name);
    if (speaker != null) {
      if (localUid.isNotEmpty && speaker == localUid) {
        return 'own_moderated';
      }
      return 'moderated_remote';
    }
    if (isCallAsrAgentParticipant(participant)) return 'other';
    if (isCallPeerParticipant(participant)) return 'raw_remote';
    return 'other';
  }

  /// TEMP diagnostic: every remote audio publication + local MediaStreamTrack state.
  /// Note: publication.enabled=false after disable() does NOT prove local audio stopped.
  void _logCallPlaybackInventory(String reason) {
    final room = _room;
    if (room == null) {
      debugPrint('CALL PLAYBACK INVENTORY reason=$reason room=null');
      return;
    }
    final localMicPubs =
        room.localParticipant?.audioTrackPublications.length ?? 0;
    var rawRemote = 0;
    var modRemote = 0;
    var rawMstEnabled = 0;
    var modMstEnabled = 0;
    var rawTrackActive = 0;
    var modTrackActive = 0;

    debugPrint(
      'CALL PLAYBACK INVENTORY BEGIN reason=$reason '
      'remoteAudioMode=${_remoteAudioMode.name} '
      'localMicPublications=$localMicPubs',
    );

    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        if (publication.kind != TrackType.AUDIO) continue;
        final classified =
            _classifyRemoteAudioPub(publication, participant);
        final track = publication.track;
        final trackActive = track?.isActive ?? false;
        bool? mstEnabled;
        try {
          mstEnabled = track?.mediaStreamTrack.enabled;
        } catch (_) {
          mstEnabled = null;
        }
        if (classified == 'raw_remote') {
          rawRemote += 1;
          if (mstEnabled == true) rawMstEnabled += 1;
          if (trackActive) rawTrackActive += 1;
        } else if (classified == 'moderated_remote') {
          modRemote += 1;
          if (mstEnabled == true) modMstEnabled += 1;
          if (trackActive) modTrackActive += 1;
        }
        debugPrint(
          'CALL PLAYBACK INVENTORY\n'
          'reason=$reason\n'
          'participant=${participant.identity}\n'
          'publication_sid=${publication.sid}\n'
          'track_name=${publication.name.isEmpty ? '(empty)' : publication.name}\n'
          'source=${publication.source.name}\n'
          'enabled=${publication.enabled}\n'
          'subscribed=${publication.subscribed}\n'
          'muted=${publication.muted}\n'
          'classified_as=$classified\n'
          'track_active=$trackActive\n'
          'mst_enabled=${mstEnabled ?? 'n/a'}\n'
          'has_track=${track != null}',
        );
      }
    }

    debugPrint(
      'CALL PLAYBACK SUMMARY reason=$reason '
      'raw_remote_pubs=$rawRemote raw_track_active=$rawTrackActive '
      'raw_mst_enabled=$rawMstEnabled '
      'mod_remote_pubs=$modRemote mod_track_active=$modTrackActive '
      'mod_mst_enabled=$modMstEnabled '
      'localMicPublications=$localMicPubs '
      'mode=${_remoteAudioMode.name}',
    );
  }

  void _logAudioPublicationCounts(String reason) {
    final room = _room;
    final local = room?.localParticipant;
    final localMicPubs = local?.audioTrackPublications.length ?? 0;
    var remoteAudioPubs = 0;
    var remoteAudioSubscribed = 0;
    if (room != null) {
      for (final p in room.remoteParticipants.values) {
        for (final pub in p.audioTrackPublications) {
          remoteAudioPubs += 1;
          if (pub.subscribed) remoteAudioSubscribed += 1;
        }
      }
    }
    // Playback intent from router (not publisher-mute flags).
    final remoteRawAudioActive =
        _remoteAudioMode == CallRemoteAudioMode.raw ? 1 : 0;
    final remoteModeratedAudioActive =
        _remoteAudioMode == CallRemoteAudioMode.moderated ? 1 : 0;
    final remoteWaiting =
        _remoteAudioMode == CallRemoteAudioMode.waiting ? 1 : 0;
    debugPrint(
      'CALL AUDIO COUNTS reason=$reason '
      'roomHash=${room?.hashCode} '
      'localMicPublications=$localMicPubs '
      'remoteRawAudioActive=$remoteRawAudioActive '
      'remoteModeratedAudioActive=$remoteModeratedAudioActive '
      'remoteWaiting=$remoteWaiting '
      'remoteAudioMode=${_remoteAudioMode.name} '
      'everHadMod=$_everHadRemoteModeratedAudio '
      'remoteAudioPublications=$remoteAudioPubs '
      'remoteAudioSubscribed=$remoteAudioSubscribed '
      'remoteParticipants=${room?.remoteParticipants.length ?? 0}',
    );
    _logCallPlaybackInventory(reason);
  }

  void _scheduleCallAudioRouting(String reason) {
    if (_disposed || _cleanupStarted) return;
    final generation = ++_audioRouteGeneration;
    unawaited(() async {
      // Coalesce bursts of TrackSubscribed / room events.
      await Future<void>.delayed(Duration.zero);
      if (_disposed ||
          _cleanupStarted ||
          generation != _audioRouteGeneration) {
        return;
      }
      await _applyCallAudioRouting(reason: reason);
    }());
  }

  /// Stop local playout of a remote audio publication.
  /// Uses [RemoteTrackPublication.unsubscribe] — NOT [disable], which does not
  /// stop the local MediaStreamTrack in livekit_client 2.6.4.
  /// Local-only: does not unpublish the remote speaker's microphone.
  Future<void> _unsubscribeRemoteAudio(
    RemoteTrackPublication publication, {
    required String why,
  }) async {
    if (!publication.subscribed) return;
    try {
      await publication.unsubscribe();
      debugPrint(
        'CALL AUDIO UNSUBSCRIBE sid=${publication.sid} '
        'name=${publication.name.isEmpty ? '(empty)' : publication.name} '
        'why=$why',
      );
    } catch (e) {
      debugPrint(
        'CALL AUDIO UNSUBSCRIBE failed sid=${publication.sid} err=$e',
      );
    }
  }

  Future<void> _ensureRemoteAudioPlayable(
    RemoteTrackPublication publication,
  ) async {
    try {
      if (!publication.subscribed) {
        await publication.subscribe();
        debugPrint(
          'CALL AUDIO SUBSCRIBE sid=${publication.sid} '
          'name=${publication.name.isEmpty ? '(empty)' : publication.name}',
        );
      }
      await publication.enable();
    } catch (e) {
      debugPrint(
        'CALL AUDIO ensure playable failed sid=${publication.sid} err=$e',
      );
    }
  }

  /// Fast-path on TrackSubscribed: drop own-mod / non-peer audio only.
  /// Raw peer microphone stays subscribed so first-join voice is not silenced.
  Future<void> _rejectUnwantedAudioSubscription({
    required RemoteTrackPublication publication,
    required RemoteParticipant participant,
  }) async {
    if (_disposed || _cleanupStarted) return;
    if (publication.kind != TrackType.AUDIO) return;

    final localUid = (_localUid ?? '').trim();
    final speaker = speakerUidFromCallModTrackName(publication.name);

    if (speaker != null) {
      if (localUid.isNotEmpty && speaker == localUid) {
        await _unsubscribeRemoteAudio(publication, why: 'own_mod_fast');
        debugPrint('CALL OWN MOD TRACK IGNORED speaker=$speaker');
      }
      // Remote moderated: leave for full router (may switch from raw).
      return;
    }

    if (isCallPeerParticipant(participant)) {
      if (_remoteAudioMode == CallRemoteAudioMode.moderated) {
        // Already on mod — do not also play raw (double audio).
        await _unsubscribeRemoteAudio(
          publication,
          why: 'reject_raw_while_moderated',
        );
      }
      // Waiting or raw: keep the peer microphone subscribed.
      return;
    }

    await _unsubscribeRemoteAudio(
      publication,
      why: 'reject_raw_or_other_fast',
    );
  }

  /// Play the other peer's raw microphone immediately.
  /// Switch to `call_mod_<otherUid>` when it is actually playable (no silent gap).
  /// Fall back to raw if moderated audio is missing or fails.
  Future<void> _applyCallAudioRouting({required String reason}) async {
    if (_disposed || _cleanupStarted) return;
    final room = _room;
    if (room == null) return;

    final localUid = (_localUid ?? '').trim();
    final peerIdentities = <String>{
      for (final p in room.remoteParticipants.values)
        if (isCallPeerParticipant(p)) p.identity,
    };

    RemoteTrackPublication? remoteModPub;
    String? remoteModSpeaker;

    // Pass 1: find OTHER peer's moderated track (subscribed preferred).
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        if (publication.kind != TrackType.AUDIO) continue;
        final speaker = speakerUidFromCallModTrackName(publication.name);
        if (speaker == null) continue;

        if (localUid.isNotEmpty && speaker == localUid) {
          await _unsubscribeRemoteAudio(publication, why: 'own_mod');
          debugPrint('CALL OWN MOD TRACK IGNORED speaker=$speaker');
          continue;
        }

        final matchesPeer =
            peerIdentities.isEmpty || peerIdentities.contains(speaker);
        if (!matchesPeer) {
          await _unsubscribeRemoteAudio(publication, why: 'unmatched_mod');
          continue;
        }

        if (remoteModPub == null) {
          remoteModPub = publication;
          remoteModSpeaker = speaker;
        } else if (!remoteModPub.subscribed && publication.subscribed) {
          await _unsubscribeRemoteAudio(
            remoteModPub,
            why: 'duplicate_mod_unsubscribed',
          );
          remoteModPub = publication;
          remoteModSpeaker = speaker;
        } else if (remoteModPub.sid != publication.sid) {
          await _unsubscribeRemoteAudio(
            publication,
            why: 'duplicate_mod',
          );
        }
      }
    }

    if (remoteModPub != null && remoteModSpeaker != null) {
      final prev = _remoteAudioMode;
      final prevSpeaker = _activeRemoteModSpeakerUid;
      if (prev != CallRemoteAudioMode.moderated ||
          prevSpeaker != remoteModSpeaker) {
        debugPrint('CALL MOD TRACK FOUND speaker=$remoteModSpeaker');
      }

      // Make mod playable FIRST so raw is not dropped into a silent gap.
      await _ensureRemoteAudioPlayable(remoteModPub);
      if (remoteModPub.subscribed) {
        for (final participant in room.remoteParticipants.values) {
          for (final publication in participant.audioTrackPublications) {
            if (publication.kind != TrackType.AUDIO) continue;
            if (publication.sid == remoteModPub.sid) continue;
            await _unsubscribeRemoteAudio(
              publication,
              why: 'keep_only_remote_mod',
            );
          }
        }

        if (prev != CallRemoteAudioMode.moderated) {
          debugPrint(
            'CALL AUDIO SWITCH ${prev.name}->moderated speaker=$remoteModSpeaker',
          );
        }
        _remoteAudioMode = CallRemoteAudioMode.moderated;
        _activeRemoteModSpeakerUid = remoteModSpeaker;
        _everHadRemoteModeratedAudio = true;
        _logAudioPublicationCounts('route_moderated_$reason');
        _logCallPlaybackInventory('after_raw_to_moderated_switch');
        return;
      }
      debugPrint(
        'CALL AUDIO SWITCH to moderated failed speaker=$remoteModSpeaker '
        '— keeping raw peer microphone',
      );
    }

    // No usable remote moderated track — play raw peer microphone immediately.
    final prev = _remoteAudioMode;
    final wasModerated = prev == CallRemoteAudioMode.moderated;
    final lostSpeaker = _activeRemoteModSpeakerUid;

    RemoteTrackPublication? rawPeerPub;
    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        if (publication.kind != TrackType.AUDIO) continue;
        final speaker = speakerUidFromCallModTrackName(publication.name);
        if (speaker != null) {
          await _unsubscribeRemoteAudio(publication, why: 'raw_path_drop_mod');
          if (localUid.isNotEmpty && speaker == localUid) {
            debugPrint('CALL OWN MOD TRACK IGNORED speaker=$speaker');
          }
          continue;
        }
        if (isCallAsrAgentParticipant(participant) ||
            !isCallPeerParticipant(participant)) {
          await _unsubscribeRemoteAudio(
            publication,
            why: 'raw_path_drop_non_peer',
          );
          continue;
        }
        if (rawPeerPub == null) {
          rawPeerPub = publication;
        } else {
          await _unsubscribeRemoteAudio(
            publication,
            why: 'raw_path_single_raw_only',
          );
        }
      }
    }

    if (rawPeerPub != null) {
      final alreadyPlayingRaw = prev == CallRemoteAudioMode.raw &&
          rawPeerPub.subscribed;
      await _ensureRemoteAudioPlayable(rawPeerPub);
      if (wasModerated) {
        debugPrint('CALL MOD TRACK LOST speaker=${lostSpeaker ?? '?'}');
        debugPrint(
          'CALL AUDIO FALLBACK moderated->raw speaker=${lostSpeaker ?? '?'} '
          'sid=${rawPeerPub.sid}',
        );
      } else if (!alreadyPlayingRaw) {
        debugPrint(
          'CALL AUDIO RAW PEER SELECTED sid=${rawPeerPub.sid} reason=$reason',
        );
      } else {
        _logAudioPublicationCounts('route_raw_stable_$reason');
        return;
      }
      _remoteAudioMode = CallRemoteAudioMode.raw;
      _activeRemoteModSpeakerUid = null;
      _logAudioPublicationCounts('route_raw_$reason');
      return;
    }

    if (wasModerated) {
      debugPrint('CALL MOD TRACK LOST speaker=${lostSpeaker ?? '?'}');
      debugPrint(
        'CALL AUDIO FALLBACK moderated->raw speaker=${lostSpeaker ?? '?'} '
        '(no raw peer track yet)',
      );
    }
    _remoteAudioMode = CallRemoteAudioMode.waiting;
    _activeRemoteModSpeakerUid = null;
    _logAudioPublicationCounts('route_waiting_$reason');
  }

  void _attachListeners(Room room, EventsListener<RoomEvent> listener) {
    room.addListener(_onRoomChanged);

    listener
      ..on<RoomDisconnectedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        final reason = event.reason?.name ?? 'unknown';
        _micEnabled = false;
        _cameraEnabled = false;
        _remoteParticipantConnected = false;
        _remoteMicrophoneMuted = false;
        _remoteCameraState = CallRemoteCameraState.unavailable;
        _localMediaReady = false;
        _setStatus('Disconnected ($reason)');
        _notify();
      })
      ..on<ParticipantConnectedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _refreshRemotePresence();
        _refreshRemotePeerIndicators();
        _logAudioPublicationCounts('participant_connected');
        _scheduleCallAudioRouting('participant_connected');
        final callId = _activeCallId;
        // Timing/status only for real call peers — not the call ASR agent.
        if (isCallPeerParticipant(event.participant) && callId != null) {
          CallTiming.mark(callId, 'remote_participant_connected');
        }
        if (_localMediaReady || isConnected) {
          if (_remoteParticipantConnected) {
            _setStatus('Connected');
          }
        }
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _refreshRemotePresence();
        _refreshRemotePeerIndicators();
        _scheduleCallAudioRouting('participant_disconnected');
        // Agent leave must not end the call UI; only real peers matter.
        if (!isCallPeerParticipant(event.participant) &&
            !_everHadRemoteParticipant) {
          _notify();
          return;
        }
        // Remote left after joining → not "waiting"; Firestore End sync owns close.
        if (_everHadRemoteParticipant && !_remoteParticipantConnected) {
          _setStatus('Call ended');
        } else if (_remoteParticipantConnected) {
          _setStatus('Connected');
        } else if (_localMediaReady && isConnected) {
          _setStatus('Waiting for participant…');
        } else {
          _setStatus('Friend left the call');
        }
        _notify();
      })
      ..on<TrackSubscribedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _refreshRemotePresence();
        _refreshRemotePeerIndicators();
        if (event.track is AudioTrack) {
          final name = event.publication.name;
          final tag = isCallModTrackName(name)
              ? 'mod_track_subscribed'
              : 'raw_or_other_audio_subscribed';
          // Immediate drop of own-mod / non-peer only — keep raw peer mic.
          unawaited(
            _rejectUnwantedAudioSubscription(
              publication: event.publication,
              participant: event.participant,
            ),
          );
          _logCallPlaybackInventory(tag);
          _logAudioPublicationCounts('remote_audio_track_subscribed');
          _scheduleCallAudioRouting('track_subscribed');
          final callId = _activeCallId;
          if (callId != null &&
              isCallPeerParticipant(event.participant) &&
              !isCallModTrackName(event.publication.name)) {
            CallTiming.mark(callId, 'remote_audio_track_subscribed');
          }
        }
        _notify();
      })
      ..on<TrackUnsubscribedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        if (event.track is AudioTrack) {
          _logCallPlaybackInventory('track_unsubscribed');
          _scheduleCallAudioRouting('track_unsubscribed');
        }
        _refreshRemotePeerIndicators();
        _notify();
      })
      ..on<TrackPublishedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        if (event.publication.kind == TrackType.AUDIO) {
          _logCallPlaybackInventory(
            isCallModTrackName(event.publication.name)
                ? 'mod_track_published'
                : 'raw_or_other_audio_published',
          );
          _scheduleCallAudioRouting('track_published');
        }
        _refreshRemotePeerIndicators();
        _notify();
      })
      ..on<TrackUnpublishedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        if (event.publication.kind == TrackType.AUDIO) {
          _logCallPlaybackInventory('track_unpublished');
          _scheduleCallAudioRouting('track_unpublished');
        }
        _refreshRemotePeerIndicators();
        _notify();
      })
      ..on<TrackMutedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _refreshRemotePeerIndicators();
        _notify();
      })
      ..on<TrackUnmutedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _refreshRemotePeerIndicators();
        _notify();
      })
      ..on<LocalTrackPublishedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _syncLocalMediaFlags();
        _notify();
      })
      ..on<LocalTrackUnpublishedEvent>((event) {
        if (_disposed || _cleanupStarted) return;
        _syncLocalMediaFlags();
        _notify();
      });
  }

  void _onRoomChanged() {
    if (_disposed || _cleanupStarted) return;
    _syncLocalMediaFlags();
    _refreshRemotePresence();
    _refreshRemotePeerIndicators();
    if (_localMediaReady && isConnected) {
      final String next;
      if (_remoteParticipantConnected) {
        next = 'Connected';
      } else if (_everHadRemoteParticipant) {
        // Peer was here and left — do not flip back to waiting.
        next = 'Call ended';
      } else {
        next = 'Waiting for participant…';
      }
      if (_status != next &&
          !_status.startsWith('Error:') &&
          !_status.startsWith('Disconnected') &&
          _status != 'Call ended') {
        _status = next;
      }
    }
    _notify();
  }

  void _syncLocalMediaFlags() {
    final local = _room?.localParticipant;
    if (local == null) {
      _micEnabled = false;
      _cameraEnabled = false;
      return;
    }
    var mic = false;
    var cam = false;
    for (final pub in local.audioTrackPublications) {
      if (!pub.muted) mic = true;
    }
    for (final pub in local.videoTrackPublications) {
      if (!pub.muted) cam = true;
    }
    _micEnabled = mic;
    _cameraEnabled = cam;
  }

  void _refreshRemotePresence() {
    final room = _room;
    if (room == null) {
      _remoteParticipantConnected = false;
      _remoteDisplayName = null;
      return;
    }
    // Ignore call ASR agent — only real call peers drive presence/UI.
    final remotes = room.remoteParticipants.values
        .where(isCallPeerParticipant)
        .toList();
    _remoteParticipantConnected = remotes.isNotEmpty;
    if (_remoteParticipantConnected) {
      _everHadRemoteParticipant = true;
    }
    if (remotes.isEmpty) {
      _remoteDisplayName = null;
      return;
    }
    final p = remotes.first;
    final name = (p.name).trim();
    _remoteDisplayName = name.isNotEmpty ? name : p.identity;
  }

  void _refreshRemotePeerIndicators() {
    _refreshRemoteMicrophoneMute();
    _refreshRemoteCameraState();
  }

  void _refreshRemoteCameraState() {
    final room = _room;
    if (room == null || _cleanupStarted || _disposed) {
      _remoteCameraState = CallRemoteCameraState.unavailable;
      return;
    }

    RemoteParticipant? peer;
    for (final participant in room.remoteParticipants.values) {
      if (!isCallPeerParticipant(participant)) continue;
      peer = participant;
      break;
    }
    if (peer == null) {
      _setRemoteCameraState(
        CallRemoteCameraState.unavailable,
        peerId: null,
      );
      return;
    }

    RemoteTrackPublication? cameraPub;
    for (final publication in peer.videoTrackPublications) {
      if (publication.source == TrackSource.screenShareVideo) continue;
      if (publication.source == TrackSource.camera) {
        cameraPub = publication;
        break;
      }
      cameraPub ??= publication;
    }

    if (cameraPub == null) {
      _setRemoteCameraState(
        CallRemoteCameraState.unpublished,
        peerId: peer.identity,
      );
      return;
    }
    if (cameraPub.muted) {
      _setRemoteCameraState(
        CallRemoteCameraState.muted,
        peerId: peer.identity,
      );
      return;
    }
    if (cameraPub.subscribed && cameraPub.track is VideoTrack) {
      _setRemoteCameraState(
        CallRemoteCameraState.on,
        peerId: peer.identity,
      );
      return;
    }
    _setRemoteCameraState(
      CallRemoteCameraState.unpublished,
      peerId: peer.identity,
    );
  }

  void _setRemoteCameraState(
    CallRemoteCameraState next, {
    required String? peerId,
  }) {
    final wasOn = _remoteCameraState == CallRemoteCameraState.on;
    if (next == _remoteCameraState) return;
    _remoteCameraState = next;
    if (next == CallRemoteCameraState.unavailable) return;
    final nowOn = next == CallRemoteCameraState.on;
    final id = (peerId ?? '').trim();
    if (id.isEmpty) return;
    if (wasOn && !nowOn) {
      debugPrint('REMOTE CAMERA OFF peer=$id');
    } else if (!wasOn && nowOn) {
      debugPrint('REMOTE CAMERA ON peer=$id');
    }
  }

  /// Peer raw microphone mute only — ignores agent and `call_mod_*` tracks.
  void _refreshRemoteMicrophoneMute() {
    final room = _room;
    if (room == null || _cleanupStarted || _disposed) {
      _remoteMicrophoneMuted = false;
      return;
    }

    String? peerId;
    RemoteTrackPublication? peerMic;
    for (final participant in room.remoteParticipants.values) {
      if (!isCallPeerParticipant(participant)) continue;
      for (final publication in participant.audioTrackPublications) {
        if (publication.kind != TrackType.AUDIO) continue;
        if (isCallModTrackName(publication.name)) continue;
        if (publication.source == TrackSource.microphone) {
          peerId = participant.identity;
          peerMic = publication;
          break;
        }
        peerMic ??= publication;
        peerId ??= participant.identity;
      }
      if (peerMic != null && peerMic.source == TrackSource.microphone) {
        break;
      }
    }

    if (peerMic == null) {
      _remoteMicrophoneMuted = false;
      return;
    }

    final muted = peerMic.muted;
    if (muted == _remoteMicrophoneMuted) return;
    _remoteMicrophoneMuted = muted;
    final id = (peerId ?? '').trim();
    if (id.isEmpty) return;
    if (muted) {
      debugPrint('REMOTE MIC MUTED peer=$id');
    } else {
      debugPrint('REMOTE MIC UNMUTED peer=$id');
    }
  }

  Future<void> setMicrophoneEnabled(bool enabled) async {
    if (_cleanupStarted || _disposed) return;
    final local = _room?.localParticipant;
    if (local == null) return;

    final existingCount = local.audioTrackPublications.length;
    if (existingCount > 1) {
      debugPrint(
        'CALL MIC ERROR localMicPublications=$existingCount — '
        'refusing to publish another microphone track',
      );
    }

    // Resolve the single existing mic publication — never LocalAudioTrack.create
    // / publishTrack / setMicrophoneEnabled republish on unmute.
    LocalTrackPublication? micPub = _micPublication;
    if (micPub != null &&
        !local.audioTrackPublications.any((p) => p.sid == micPub!.sid)) {
      micPub = null;
      _micPublication = null;
    }
    micPub ??= local.getTrackPublicationBySource(TrackSource.microphone);
    if (micPub == null) {
      for (final pub in local.audioTrackPublications) {
        if (pub.source == TrackSource.microphone ||
            pub.source == TrackSource.unknown ||
            pub.kind == TrackType.AUDIO) {
          micPub = pub;
          break;
        }
      }
    }

    if (micPub != null) {
      _micPublication = micPub;
      if (enabled) {
        await micPub.unmute(stopOnMute: false);
      } else {
        await micPub.mute(stopOnMute: false);
      }
      _micEnabled = enabled;
      _logAudioPublicationCounts('mic_toggled_$enabled');
      final after = local.audioTrackPublications.length;
      if (after > 1) {
        debugPrint(
          'CALL MIC ERROR after mute/unmute localMicPublications=$after',
        );
      }
      _notify();
      return;
    }

    if (!enabled) {
      _micEnabled = false;
      _notify();
      return;
    }

    // Initial enable path only when no publication exists yet.
    if (existingCount > 0) {
      debugPrint(
        'CALL MIC ERROR publications=$existingCount but source lookup failed — '
        'not publishing another track',
      );
      _notify();
      return;
    }

    await local.setMicrophoneEnabled(
      true,
      audioCaptureOptions: callAudioCaptureOptions,
    );
    _micPublication =
        local.getTrackPublicationBySource(TrackSource.microphone) ??
        (local.audioTrackPublications.isNotEmpty
            ? local.audioTrackPublications.first
            : null);
    _micEnabled = true;
    _logAudioPublicationCounts('mic_toggled_true');
    if (local.audioTrackPublications.length > 1) {
      debugPrint(
        'CALL MIC ERROR after initial toggle-enable '
        'localMicPublications=${local.audioTrackPublications.length}',
      );
    }
    _notify();
  }

  Future<void> setCameraEnabled(bool enabled) async {
    if (_cleanupStarted || _disposed) return;
    final local = _room?.localParticipant;
    if (local == null) return;
    try {
      await local.setCameraEnabled(enabled);
      _cameraEnabled = enabled;
    } catch (e) {
      _lastError = StateError('Camera could not be toggled: $e');
      rethrow;
    } finally {
      _notify();
    }
  }

  Future<void> setSpeakerOn(bool enabled) async {
    final room = _room;
    if (room == null || _cleanupStarted || _disposed) return;
    if (!lkPlatformIsMobile()) {
      // Web/desktop: store UI preference only — do not claim an earpiece change.
      _speakerOn = enabled;
      debugPrint(
        'CALL SPEAKER ROUTE toggle skipped (non-mobile) — '
        'no earpiece/loudspeaker hardware route; '
        'UI preference speakerOn=$enabled',
      );
      _notify();
      return;
    }
    try {
      await room.setSpeakerOn(enabled);
      _speakerOn = enabled;
      final applied = Hardware.instance.speakerOn;
      debugPrint(
        'CALL SPEAKER ROUTE toggle (mobile) '
        'requested=${enabled ? 'loudspeaker' : 'earpiece'} '
        'appliedPreferSpeaker=$applied '
        'roomHash=${room.hashCode}',
      );
      _logAudioPublicationCounts('speaker_toggled_$enabled');
    } catch (e) {
      debugPrint('CallLiveKitService: speaker toggle failed: $e');
    }
    _notify();
  }

  Future<void> switchCamera() async {
    final room = _room;
    if (room == null || _cleanupStarted || _disposed) return;
    try {
      final inputs = await Hardware.instance.videoInputs();
      if (inputs.length < 2) {
        throw StateError('No other camera available.');
      }
      final currentId = room.selectedVideoInputDeviceId;
      MediaDevice? next;
      for (final device in inputs) {
        if (device.deviceId != currentId) {
          next = device;
          break;
        }
      }
      next ??= inputs.first;
      await room.setVideoInputDevice(next);
      _notify();
    } catch (e) {
      debugPrint('CallLiveKitService: switchCamera failed: $e');
      rethrow;
    }
  }

  /// End media for this call. Safe with [dispose] — cleanup runs once.
  Future<void> disconnect({required String reason}) async {
    if (_cleanupStarted) {
      debugPrint('CALL disconnect skipped — cleanup already started (reason=$reason)');
      return;
    }
    _roomConnectWatchdog?.cancel();
    _roomConnectWatchdog = null;
    _connectGeneration += 1;
    _connecting = false;
    await _cleanupRoomOnce(reason: reason);
    if (!_disposed) {
      _status = 'Disconnected';
      // _cleanupStarted is true — _notify no-ops; status is for any late readers.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _roomConnectWatchdog?.cancel();
    _roomConnectWatchdog = null;
    _connectGeneration += 1;
    _connecting = false;
    // Room teardown at most once (may already have run via disconnect()).
    if (!_cleanupStarted) {
      final room = _room;
      final listener = _listener;
      unawaited(
        _cleanupRoomOnce(
          reason: 'widget_disposed',
          room: room,
          listener: listener,
        ),
      );
    } else {
      _room = null;
      _listener = null;
      _micPublication = null;
    }
    super.dispose();
  }
}
