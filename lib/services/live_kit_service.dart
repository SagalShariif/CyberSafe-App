import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';

import 'bullying_service.dart';

/// LiveKit data topic used by the hidden Python ASR agent.
const String kLiveAsrTopic = 'cybersafe.asr';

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

  int? _lastCaptionChunkIndex;
  String _lastCaptionDisplay = '';
  bool _captionNotifierDisposed = false;

  Room? get room => _room;
  ConnectionState get connectionState =>
      _room?.connectionState ?? ConnectionState.disconnected;
  String get status => _status;
  Object? get lastError => _lastError;
  bool get isConnecting => _connecting;
  bool get isConnected => connectionState == ConnectionState.connected;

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

  /// Remote participants currently connected in the LiveKit room.
  ///
  /// For the host this is the live connected viewer count.
  int get connectedViewerCount => _room?.remoteParticipants.length ?? 0;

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
          'from ${event.participant.identity}',
        );
        if (event.track.kind == TrackType.VIDEO) {
          _setStatus('Watching host');
        }
        _notify();
      })
      ..on<TrackUnsubscribedEvent>((_) {
        if (_disposed) return;
        _notify();
      })
      ..on<ParticipantConnectedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: participant joined ${event.participant.identity}',
        );
        _notify();
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: participant left ${event.participant.identity}',
        );
        _notify();
      })
      ..on<DataReceivedEvent>(_onDataReceived);
  }

  void _onDataReceived(DataReceivedEvent event) {
    if (_disposed) return;
    // Ignore unrelated topics (chat, etc.).
    if (event.topic != kLiveAsrTopic) return;

    try {
      final raw = utf8.decode(event.data, allowMalformed: true);
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      final map = Map<String, dynamic>.from(decoded);
      final partial = map['partial_transcript']?.toString().trim() ?? '';
      final finalTranscript = map['final_transcript']?.toString().trim() ?? '';
      final chunkIndex = map['chunk_index'];

      final String display;
      if (partial.isNotEmpty) {
        display = partial;
      } else if (finalTranscript.isNotEmpty) {
        display = _recentPhrase(finalTranscript);
      } else {
        return;
      }

      // Skip duplicate captions (same text / same chunk).
      if (display == _lastCaptionDisplay) return;
      if (chunkIndex is int &&
          chunkIndex == _lastCaptionChunkIndex &&
          display == captionText.value) {
        return;
      }

      _lastCaptionDisplay = display;
      if (chunkIndex is int) {
        _lastCaptionChunkIndex = chunkIndex;
      }
      captionText.value = display;
    } catch (e) {
      debugPrint('LiveKitService: ASR caption parse error: $e');
    }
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
    if (_captionNotifierDisposed) return;
    if (captionText.value.isNotEmpty) {
      captionText.value = '';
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
    _captionNotifierDisposed = true;
    captionText.dispose();
    unawaited(disconnect());
    super.dispose();
  }
}
