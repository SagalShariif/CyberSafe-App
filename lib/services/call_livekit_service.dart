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
      serverUrl: json['server_url']?.toString() ?? '',
      participantToken: json['participant_token']?.toString() ?? '',
      roomName: json['room_name']?.toString() ?? '',
    );
  }
}

/// Call-only LiveKit client (Stage 2). Separate from social [LiveKitService].
class CallLiveKitService extends ChangeNotifier {
  static const Duration connectTimeout = Duration(seconds: 25);

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  bool _disposed = false;
  bool _connecting = false;
  bool _disconnecting = false;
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
    _status = value;
    _notify();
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

    final uri = Uri.parse('${BullyingService.baseUrl}/calls/token');
    final response = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Authorization': 'Bearer $idToken',
          },
          body: jsonEncode({
            'room_name': roomName,
            'participant_identity': participantIdentity,
            'participant_name': participantName,
            'call_id': callId,
          }),
        )
        .timeout(const Duration(seconds: 20));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String detail = 'Token request failed (${response.statusCode}).';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['detail'] != null) {
          detail = decoded['detail'].toString();
        }
      } catch (_) {}
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError(detail);
      }
      throw StateError(
        '$detail Is the backend reachable at ${BullyingService.baseUrl}?',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw StateError('Unexpected call token response from server.');
    }
    final result = CallLiveKitTokenResult.fromJson(decoded);
    if (result.serverUrl.isEmpty || result.participantToken.isEmpty) {
      throw StateError('Call token response missing server_url or token.');
    }
    debugPrint(
      'CallLiveKitService: token OK room=${result.roomName} '
      'identity=$participantIdentity',
    );
    return result;
  }

  /// Connect, publish mic (and camera for video), subscribe to remote.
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
    _lastError = null;
    _setStatus('Requesting call token…');

    try {
      final tokenResult = await fetchToken(
        roomName: roomName,
        participantIdentity: participantIdentity,
        participantName: participantName,
        callId: callId,
      ).timeout(connectTimeout);
      if (_disposed) return;

      _setStatus('Connecting…');
      final room = Room(
        roomOptions: const RoomOptions(
          adaptiveStream: true,
          dynacast: true,
        ),
      );
      final listener = room.createListener();
      _attachListeners(room, listener);

      await room
          .connect(tokenResult.serverUrl, tokenResult.participantToken)
          .timeout(connectTimeout);
      if (_disposed) {
        await room.disconnect();
        await room.dispose();
        await listener.dispose();
        return;
      }

      _room = room;
      _listener = listener;

      final local = room.localParticipant;
      if (local == null) {
        throw StateError('Local participant missing after connect.');
      }

      _setStatus('Enabling microphone…');
      try {
        await local.setMicrophoneEnabled(true);
        _micEnabled = true;
      } catch (e) {
        throw StateError('Microphone could not be enabled: $e');
      }

      if (enableCamera) {
        _setStatus('Enabling camera…');
        try {
          await local.setCameraEnabled(true);
          _cameraEnabled = true;
        } catch (e) {
          debugPrint('CallLiveKitService: camera enable failed: $e');
          _cameraEnabled = false;
          _lastError = StateError(
            'Camera could not be enabled. Continuing with audio only.',
          );
        }
      } else {
        _cameraEnabled = false;
      }

      if (lkPlatformIsMobile()) {
        try {
          await room.setSpeakerOn(true);
          _speakerOn = true;
        } catch (e) {
          debugPrint('CallLiveKitService: setSpeakerOn failed: $e');
        }
      }

      _refreshRemotePresence();
      _setStatus(
        _remoteParticipantConnected ? 'Connected' : 'Waiting for friend…',
      );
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
    if (_disconnecting) return;
    _disconnecting = true;
    try {
      final room = _room;
      final listener = _listener;
      _room = null;
      _listener = null;

      final local = room?.localParticipant;
      if (local != null) {
        try {
          await local.setMicrophoneEnabled(false);
        } catch (_) {}
        try {
          await local.setCameraEnabled(false);
        } catch (_) {}
      }

      if (listener != null) {
        try {
          await listener.dispose();
        } catch (_) {}
      }
      if (room != null) {
        try {
          room.removeListener(_onRoomChanged);
        } catch (_) {}
        try {
          await room.disconnect();
        } catch (_) {}
        try {
          await room.dispose();
        } catch (_) {}
      }

      _micEnabled = false;
      _cameraEnabled = false;
      _remoteParticipantConnected = false;
      _remoteDisplayName = null;
      if (!_disposed) {
        _setStatus('Disconnected');
      }
    } finally {
      _disconnecting = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(disconnect());
    super.dispose();
  }
}
