import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';

import 'bullying_service.dart';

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
  static const Duration connectTimeout = Duration(seconds: 30);

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  bool _disposed = false;
  bool _connecting = false;
  bool _cleaningUp = false;
  int _connectGeneration = 0;
  String _status = 'Idle';
  Object? _lastError;
  bool _micEnabled = false;
  bool _cameraEnabled = false;
  bool _speakerOn = true;
  bool _remoteParticipantConnected = false;
  String? _remoteDisplayName;

  bool get isConnecting => _connecting;
  bool get isConnected =>
      _room != null &&
      _room!.connectionState == ConnectionState.connected;
  String get status => _status;
  Object? get lastError => _lastError;
  bool get isMicrophoneEnabled => _micEnabled;
  bool get isCameraEnabled => _cameraEnabled;
  bool get isSpeakerOn => _speakerOn;
  bool get hasRemoteParticipant => _remoteParticipantConnected;
  String? get remoteDisplayName => _remoteDisplayName;

  VideoTrack? get localVideoTrack {
    final pubs = _room?.localParticipant?.videoTrackPublications;
    if (pubs == null) return null;
    for (final pub in pubs) {
      final track = pub.track;
      if (track is VideoTrack && !pub.muted) return track;
      if (track is VideoTrack) return track;
    }
    return null;
  }

  VideoTrack? get remoteVideoTrack {
    final room = _room;
    if (room == null) return null;
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.videoTrackPublications) {
        final track = pub.track;
        if (track is VideoTrack && pub.subscribed && !pub.muted) {
          return track;
        }
        if (track is VideoTrack && pub.subscribed) {
          return track;
        }
      }
    }
    return null;
  }

  AudioTrack? get remoteAudioTrack {
    final room = _room;
    if (room == null) return null;
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        final track = pub.track;
        if (track is AudioTrack && pub.subscribed) return track;
      }
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _setStatus(String value) {
    if (_disposed) return;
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

    debugPrint('[LK-TRACE] Uri.tryParse(url) BEFORE url=$url');
    final uri = Uri.tryParse(url);
    debugPrint(
      '[LK-TRACE] Uri.tryParse(url) AFTER '
      'rawUri=$uri scheme=${uri?.scheme} host=${uri?.host} '
      'path=${uri?.path} hasAuthority=${uri?.hasAuthority}',
    );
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
    // Prefer wss for cloud; allow ws only for local/dev hosts.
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

    final uri = Uri.parse('${BullyingService.baseUrl}/calls/token');
    debugPrint(
      'Call token request:\n'
      'uid=${user.uid}\n'
      'callId=$normalizedCallId\n'
      'roomName=$normalizedRoomName\n'
      'fullUrl=$uri',
    );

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
        .timeout(const Duration(seconds: 20));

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

  Future<void> _cleanupRoomOnce({
    Room? room,
    EventsListener<RoomEvent>? listener,
  }) async {
    if (_cleaningUp) return;
    _cleaningUp = true;
    try {
      final targetRoom = room ?? _room;
      final targetListener = listener ?? _listener;
      if (identical(_room, targetRoom)) {
        _room = null;
      }
      if (identical(_listener, targetListener)) {
        _listener = null;
      }

      final local = targetRoom?.localParticipant;
      if (local != null) {
        try {
          await local.setMicrophoneEnabled(false);
        } catch (_) {}
        try {
          await local.setCameraEnabled(false);
        } catch (_) {}
      }

      if (targetListener != null) {
        try {
          await targetListener.dispose();
        } catch (_) {}
      }

      if (targetRoom != null) {
        try {
          targetRoom.removeListener(_onRoomChanged);
        } catch (_) {}
        try {
          // Only disconnect if the engine started connecting / connected.
          final state = targetRoom.connectionState;
          if (state != ConnectionState.disconnected) {
            await targetRoom.disconnect();
          }
        } catch (_) {}
        try {
          await targetRoom.dispose();
        } catch (_) {}
      }

      _micEnabled = false;
      _cameraEnabled = false;
      _remoteParticipantConnected = false;
      _remoteDisplayName = null;
    } finally {
      _cleaningUp = false;
    }
  }

  /// Connect, then publish mic (and camera for video). Never publish before connect.
  ///
  /// TEMP DEBUG: logs before/after every LiveKit API call + full stack on errors.
  Future<void> connect({
    required String callId,
    required String roomName,
    required String participantIdentity,
    required String participantName,
    required bool enableCamera,
  }) async {
    if (_disposed) return;
    if (_connecting || isConnected) {
      throw StateError('Already connecting or connected to this call.');
    }

    _connecting = true;
    _connectGeneration += 1;
    final generation = _connectGeneration;
    _lastError = null;
    _setStatus('Requesting call token…');

    final normalizedCallId = normalizeCallDocumentId(callId);
    final normalizedRoomName = roomNameForCallId(normalizedCallId);

    Room? room;
    EventsListener<RoomEvent>? listener;

    try {
      debugPrint('[LK-TRACE] fetchToken BEFORE');
      final tokenResult = await fetchToken(
        roomName: normalizedRoomName,
        participantIdentity: participantIdentity,
        participantName: participantName,
        callId: normalizedCallId,
      );
      debugPrint('[LK-TRACE] fetchToken AFTER ok');
      if (_disposed || generation != _connectGeneration) return;

      debugPrint(
        '[LK-TRACE] validateLiveKitServerUrl BEFORE raw=${tokenResult.serverUrl}',
      );
      final serverUrl = validateLiveKitServerUrl(tokenResult.serverUrl);
      debugPrint('[LK-TRACE] validateLiveKitServerUrl AFTER url=$serverUrl');
      final participantToken = tokenResult.participantToken.trim();
      if (participantToken.isEmpty) {
        throw StateError('LiveKit token is empty after token OK.');
      }

      debugPrint('[LK-TRACE] Uri.parse(serverUrl) BEFORE');
      final parsed = Uri.parse(serverUrl);
      debugPrint(
        '[LK-TRACE] Uri.parse(serverUrl) AFTER '
        'uri=$parsed scheme=${parsed.scheme} host=${parsed.host} '
        'path=${parsed.path} hasAuthority=${parsed.hasAuthority}',
      );

      debugPrint(
        '[LK-TRACE] enableCameraAndMicrophone NOT USED in this path '
        '(mic/cam published via setMicrophoneEnabled / setCameraEnabled)',
      );
      debugPrint(
        '[LK-TRACE] FastConnectOptions NOT USED in this path',
      );

      const roomOptions = RoomOptions(
        adaptiveStream: true,
        dynacast: true,
      );
      debugPrint(
        '[LK-TRACE] RoomOptions BEFORE Room() '
        'adaptiveStream=${roomOptions.adaptiveStream} '
        'dynacast=${roomOptions.dynacast}',
      );

      _setStatus('Preparing connection…');
      debugPrint('[LK-TRACE] Room() BEFORE');
      room = Room(roomOptions: roomOptions);
      debugPrint(
        '[LK-TRACE] Room() AFTER roomHash=${room.hashCode} '
        'connectionState=${room.connectionState}',
      );

      debugPrint('[LK-TRACE] room.createListener() BEFORE');
      listener = room.createListener();
      debugPrint('[LK-TRACE] room.createListener() AFTER');
      _room = room;
      _listener = listener;
      _attachListeners(room, listener);

      // Warm DNS/TLS/region before the full WebRTC handshake.
      debugPrint('[LK-TRACE] room.prepareConnection() BEFORE');
      try {
        await room.prepareConnection(serverUrl, participantToken);
        debugPrint('[LK-TRACE] room.prepareConnection() AFTER ok');
      } catch (e, st) {
        debugPrint('[LK-TRACE] room.prepareConnection() AFTER error');
        debugPrint(e.toString());
        debugPrint(st.toString());
      }
      if (_disposed || generation != _connectGeneration) {
        await _cleanupRoomOnce(room: room, listener: listener);
        return;
      }

      const connectOptions = ConnectOptions(
        autoSubscribe: true,
      );
      debugPrint(
        '[LK-TRACE] ConnectOptions '
        'autoSubscribe=${connectOptions.autoSubscribe}',
      );

      _setStatus('Connecting…');
      debugPrint(
        '[LK-TRACE] Room.connect() BEFORE '
        'url=$serverUrl roomName=${tokenResult.roomName} '
        'tokenPresent=true tokenLen=${participantToken.length} '
        'roomState=${room.connectionState}',
      );
      try {
        await room
            .connect(
              serverUrl,
              participantToken,
              connectOptions: connectOptions,
            )
            .timeout(connectTimeout);
        debugPrint(
          '[LK-TRACE] Room.connect() AFTER ok '
          'roomState=${room.connectionState} '
          'localIdentity=${room.localParticipant?.identity}',
        );
      } catch (e, st) {
        debugPrint('[LK-TRACE] Room.connect() AFTER THROW <<< FIRST FAIL SITE');
        debugPrint(e.toString());
        debugPrint(st.toString());
        rethrow;
      }

      if (_disposed || generation != _connectGeneration) {
        await _cleanupRoomOnce(room: room, listener: listener);
        return;
      }

      // Publish media ONLY after Room.connect succeeds.
      final local = room.localParticipant;
      if (local == null) {
        throw StateError('Local participant missing after connect.');
      }

      _setStatus('Enabling microphone…');
      debugPrint('[LK-TRACE] setMicrophoneEnabled(true) BEFORE');
      try {
        await local.setMicrophoneEnabled(true);
        _micEnabled = true;
        debugPrint('[LK-TRACE] setMicrophoneEnabled(true) AFTER ok');
      } catch (e, st) {
        debugPrint('[LK-TRACE] setMicrophoneEnabled(true) AFTER THROW');
        debugPrint(e.toString());
        debugPrint(st.toString());
        throw StateError('Microphone could not be enabled: $e');
      }

      if (enableCamera) {
        _setStatus('Enabling camera…');
        debugPrint('[LK-TRACE] setCameraEnabled(true) BEFORE');
        try {
          await local.setCameraEnabled(true);
          _cameraEnabled = true;
          debugPrint('[LK-TRACE] setCameraEnabled(true) AFTER ok');
        } catch (e, st) {
          debugPrint('[LK-TRACE] setCameraEnabled(true) AFTER error (audio-only)');
          debugPrint(e.toString());
          debugPrint(st.toString());
          _cameraEnabled = false;
          _lastError = StateError(
            'Camera could not be enabled. Continuing with audio only.',
          );
        }
      } else {
        _cameraEnabled = false;
        debugPrint('[LK-TRACE] setCameraEnabled SKIPPED (voice call)');
      }

      if (lkPlatformIsMobile()) {
        debugPrint('[LK-TRACE] setSpeakerOn(true) BEFORE');
        try {
          await room.setSpeakerOn(true);
          _speakerOn = true;
          debugPrint('[LK-TRACE] setSpeakerOn(true) AFTER ok');
        } catch (e, st) {
          debugPrint('[LK-TRACE] setSpeakerOn(true) AFTER error');
          debugPrint(e.toString());
          debugPrint(st.toString());
        }
      }

      _refreshRemotePresence();
      _setStatus(
        _remoteParticipantConnected ? 'Connected' : 'Waiting for friend…',
      );
      _notify();
    } on TimeoutException catch (e, st) {
      debugPrint('[LK-TRACE] connect TimeoutException');
      debugPrint(e.toString());
      debugPrint(st.toString());
      _lastError = StateError(
        'LiveKit connection timed out after ${connectTimeout.inSeconds}s.',
      );
      _setStatus('Error: connection timed out');
      await _cleanupRoomOnce(room: room, listener: listener);
      room = null;
      listener = null;
      rethrow;
    } catch (e, st) {
      debugPrint('[LK-TRACE] CallLiveKitService.connect OUTER catch');
      debugPrint(e.toString());
      debugPrint(st.toString());
      _lastError = e;
      _setStatus('Error: $e');
      await _cleanupRoomOnce(room: room, listener: listener);
      room = null;
      listener = null;
      rethrow;
    } finally {
      if (generation == _connectGeneration) {
        _connecting = false;
      }
      _notify();
    }
  }

  void _attachListeners(Room room, EventsListener<RoomEvent> listener) {
    room.addListener(_onRoomChanged);

    listener
      ..on<RoomDisconnectedEvent>((event) {
        if (_disposed) return;
        final reason = event.reason?.name ?? 'unknown';
        _micEnabled = false;
        _cameraEnabled = false;
        _remoteParticipantConnected = false;
        _setStatus('Disconnected ($reason)');
        _notify();
      })
      ..on<ParticipantConnectedEvent>((event) {
        if (_disposed) return;
        _refreshRemotePresence();
        _setStatus('Connected');
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        if (_disposed) return;
        _refreshRemotePresence();
        _setStatus('Friend left the call');
        _notify();
      })
      ..on<TrackSubscribedEvent>((event) {
        if (_disposed) return;
        _refreshRemotePresence();
        _notify();
      })
      ..on<TrackUnsubscribedEvent>((event) {
        if (_disposed) return;
        _notify();
      })
      ..on<TrackMutedEvent>((event) {
        if (_disposed) return;
        _notify();
      })
      ..on<TrackUnmutedEvent>((event) {
        if (_disposed) return;
        _notify();
      })
      ..on<LocalTrackPublishedEvent>((event) {
        if (_disposed) return;
        _syncLocalMediaFlags();
        _notify();
      })
      ..on<LocalTrackUnpublishedEvent>((event) {
        if (_disposed) return;
        _syncLocalMediaFlags();
        _notify();
      });
  }

  void _onRoomChanged() {
    if (_disposed) return;
    _syncLocalMediaFlags();
    _refreshRemotePresence();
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
    final remotes = room.remoteParticipants.values.toList();
    _remoteParticipantConnected = remotes.isNotEmpty;
    if (remotes.isEmpty) {
      _remoteDisplayName = null;
      return;
    }
    final p = remotes.first;
    final name = (p.name).trim();
    _remoteDisplayName = name.isNotEmpty ? name : p.identity;
  }

  Future<void> setMicrophoneEnabled(bool enabled) async {
    final local = _room?.localParticipant;
    if (local == null) return;
    await local.setMicrophoneEnabled(enabled);
    _micEnabled = enabled;
    _notify();
  }

  Future<void> setCameraEnabled(bool enabled) async {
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
    if (room == null) return;
    if (!lkPlatformIsMobile()) {
      _speakerOn = enabled;
      _notify();
      return;
    }
    try {
      await room.setSpeakerOn(enabled);
      _speakerOn = enabled;
    } catch (e) {
      debugPrint('CallLiveKitService: speaker toggle failed: $e');
    }
    _notify();
  }

  Future<void> switchCamera() async {
    final room = _room;
    if (room == null) return;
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

  Future<void> disconnect() async {
    if (_cleaningUp) return;
    _connectGeneration += 1;
    _connecting = false;
    await _cleanupRoomOnce();
    if (!_disposed) {
      _setStatus('Disconnected');
    }
    _notify();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _connectGeneration += 1;
    _connecting = false;
    final room = _room;
    final listener = _listener;
    _room = null;
    _listener = null;
    unawaited(_cleanupRoomOnce(room: room, listener: listener));
    super.dispose();
  }
}
