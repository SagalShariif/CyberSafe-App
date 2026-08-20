import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';

import '../config/live_stream_config.dart';
import '../models/live_chat_message.dart';
import '../models/live_moderation_warning.dart';
import '../utils/web_video_playout_delay.dart';
import 'bullying_service.dart';

/// LiveKit data topic used by the Python ASR agent.
const String kLiveAsrTopic = 'cybersafe.asr';

/// Host-only bullying warning from the Python worker (Stage 4).
const String kLiveModerationTopic = 'cybersafe.moderation';

/// Sync metadata from the Python worker (measured moderated-audio delay).
const String kLiveSyncTopic = 'cybersafe.sync';

/// Session-only Public Live chat (viewer/host text). Never persisted.
const String kLiveChatTopic = 'cybersafe.chat';

/// Soft cap on in-memory chat history for the current Live session.
const int kLiveChatMaxMessages = 120;

/// Cooldown for repeated identical host warnings (same content fingerprint).
const Duration kModerationWarningCooldown = Duration(seconds: 5);

/// Moderated audio track published by the Python worker (Stage 1+).
const String kModeratedAudioTrackName = 'cybersafe_moderated_audio';

/// Moderated video track name (if/when published by the worker).
/// Never treat this as the host camera preview track.
const String kModeratedVideoTrackName = 'cybersafe_moderated_video';

/// Identity prefix for the Python ASR / moderation agent participant.
const String kAsrAgentIdentityPrefix = 'cybersafe-asr-agent';

/// Default viewer video delay while waiting for a measured value from the agent.
const int kDefaultModeratedAudioDelayMs = 1500;

/// Lightweight viewer entry for the host "Viewers" list (LiveKit room only).
class LiveViewerInfo {
  final String identity;
  final String displayName;
  final String? photoUrl;

  const LiveViewerInfo({
    required this.identity,
    required this.displayName,
    this.photoUrl,
  });

  @override
  bool operator ==(Object other) {
    return other is LiveViewerInfo &&
        other.identity == identity &&
        other.displayName == displayName &&
        other.photoUrl == photoUrl;
  }

  @override
  int get hashCode => Object.hash(identity, displayName, photoUrl);
}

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

  /// Latest host-only moderation warning (null when none / cleared).
  ///
  /// Viewers never receive updates on this notifier.
  final ValueNotifier<LiveModerationWarning?> moderationWarning =
      ValueNotifier<LiveModerationWarning?>(null);

  /// True when the viewer is receiving [kModeratedAudioTrackName].
  final ValueNotifier<bool> moderatedAudioAvailable = ValueNotifier<bool>(false);

  /// Non-null when moderated audio failed / disappeared unexpectedly.
  final ValueNotifier<String?> moderatedAudioError = ValueNotifier<String?>(null);

  /// Effective moderated-audio delay (ms) used to delay viewer video playout.
  final ValueNotifier<int> moderatedAudioDelayMs =
      ValueNotifier<int>(kDefaultModeratedAudioDelayMs);

  /// True when an unmuted, subscribed host camera track is ready to render.
  final ValueNotifier<bool> hostCameraAvailable = ValueNotifier<bool>(false);

  /// True when the host camera publication exists but is muted / camera-off.
  final ValueNotifier<bool> hostCameraMuted = ValueNotifier<bool>(false);

  /// True when the real host microphone publication is muted / unavailable.
  ///
  /// Never reflects [kModeratedAudioTrackName] or the ASR agent.
  final ValueNotifier<bool> hostMicrophoneMuted = ValueNotifier<bool>(false);

  /// Real human viewers currently connected (excludes host / ASR agent / workers).
  final ValueNotifier<List<LiveViewerInfo>> connectedViewers =
      ValueNotifier<List<LiveViewerInfo>>(const <LiveViewerInfo>[]);

  /// Session-only live chat messages (cleared on disconnect).
  final ValueNotifier<List<LiveChatMessage>> chatMessages =
      ValueNotifier<List<LiveChatMessage>>(const <LiveChatMessage>[]);

  int? _lastCaptionChunkIndex;
  String _lastCaptionDisplay = '';
  String _lastFinalTranscript = '';
  bool _captionNotifierDisposed = false;
  bool _warningNotifierDisposed = false;
  bool _moderatedNotifierDisposed = false;
  bool _delayNotifierDisposed = false;
  bool _errorNotifierDisposed = false;
  bool _cameraNotifierDisposed = false;
  bool _micNotifierDisposed = false;
  bool _viewersNotifierDisposed = false;
  bool _chatNotifierDisposed = false;
  String _role = '';
  String _connectedRoomName = '';
  String _localIdentity = '';
  final Set<int> _warnedChunkIndexes = <int>{};
  String? _lastWarningFingerprint;
  DateTime? _lastWarningAt;
  bool _sawModeratedTrack = false;
  Timer? _moderatedWaitTimer;
  Timer? _videoPlayoutRetryTimer;
  int _lastAppliedVideoDelayMs = -1;
  int _lastLoggedEffectiveDelayMs = -1;
  int _videoPlayoutApplyAttempts = 0;
  String? _activeHostCameraSid;
  bool _lastHostCameraMuted = false;
  bool _lastHostCameraAvailable = false;
  bool _lastHostMicrophoneMuted = false;
  bool _sawHostMicrophonePublication = false;
  Set<String> _knownViewerIdentities = <String>{};
  final Set<String> _seenChatFingerprints = <String>{};

  Room? get room => _room;
  ConnectionState get connectionState =>
      _room?.connectionState ?? ConnectionState.disconnected;
  String get status => _status;
  Object? get lastError => _lastError;
  bool get isConnecting => _connecting;
  bool get isConnected => connectionState == ConnectionState.connected;
  String get role => _role;
  bool get isViewer => _role == 'viewer';
  bool get isHost => _role == 'host';

  /// Local camera track for host preview (null for viewers / when camera off).
  VideoTrack? get localVideoTrack {
    final local = _room?.localParticipant;
    if (local == null) return null;
    for (final pub in local.videoTrackPublications) {
      if (!isHostCameraPublication(local, pub)) continue;
      if (pub.muted) continue;
      final track = pub.track;
      if (track is VideoTrack) return track;
    }
    return null;
  }

  /// Active unmuted host camera tracks currently subscribed in the room.
  ///
  /// Muted / unpublished / agent / moderated-video tracks are excluded so the
  /// viewer never keeps a stale last-frame renderer.
  List<VideoTrack> get remoteVideoTracks {
    final tracks = <VideoTrack>[];
    final active = activeHostCameraTrack;
    if (active != null) tracks.add(active);
    return tracks;
  }

  /// Active unmuted host camera track for viewers (null when camera is off).
  VideoTrack? get activeHostCameraTrack {
    final remotes = _room?.remoteParticipants.values;
    if (remotes == null) return null;
    for (final participant in remotes) {
      for (final pub in participant.videoTrackPublications) {
        if (!isHostCameraPublication(participant, pub)) continue;
        if (pub.muted || !pub.subscribed) continue;
        final track = pub.track;
        if (track is VideoTrack) return track;
      }
    }
    return null;
  }

  /// First remote camera track (host video for viewers).
  VideoTrack? get remoteVideoTrack => activeHostCameraTrack;

  bool get hasRemoteVideo => activeHostCameraTrack != null;

  /// Remote human viewers currently connected (excludes host / ASR agent / workers).
  int get connectedViewerCount => connectedViewers.value.length;

  static bool isAsrAgentIdentity(String identity) =>
      identity.startsWith(kAsrAgentIdentityPrefix);

  static bool isModeratedAudioPublication(RemoteTrackPublication publication) =>
      publication.kind == TrackType.AUDIO &&
      publication.name == kModeratedAudioTrackName;

  /// True for ASR agent / backend worker participants (never shown as viewers).
  static bool isAgentOrWorkerParticipant(Participant participant) {
    if (isAsrAgentIdentity(participant.identity)) return true;
    if (participant.kind == ParticipantKind.AGENT) return true;
    final role = (participant.attributes['role'] ?? '').toLowerCase();
    if (role == 'asr_agent' || role == 'agent' || role == 'worker') {
      return true;
    }
    return false;
  }

  /// True when [participant] is a real human viewer (not host / agent / worker).
  static bool isHumanViewerParticipant(Participant participant) {
    if (isAgentOrWorkerParticipant(participant)) return false;
    final role = (participant.attributes['role'] ?? '').toLowerCase();
    if (role == 'host') return false;
    // Prefer explicit viewer role; accept untagged remotes that are not agents.
    return role == 'viewer' || role.isEmpty;
  }

  /// True for the real host microphone (not agent / moderated / screenshare audio).
  static bool isHostMicrophonePublication(
    Participant participant,
    TrackPublication publication,
  ) {
    if (isAgentOrWorkerParticipant(participant)) return false;
    final role = (participant.attributes['role'] ?? '').toLowerCase();
    if (role == 'viewer') return false;
    if (publication.kind != TrackType.AUDIO) return false;
    if (publication.name == kModeratedAudioTrackName) return false;
    if (publication.isScreenShare) return false;
    final source = publication.source;
    if (source == TrackSource.screenShareAudio ||
        source == TrackSource.screenShareVideo ||
        source == TrackSource.camera) {
      return false;
    }
    return source == TrackSource.microphone || source == TrackSource.unknown;
  }

  /// True for the real host camera publication (not agent / moderated / screenshare).
  static bool isHostCameraPublication(
    Participant participant,
    TrackPublication publication,
  ) {
    if (isAsrAgentIdentity(participant.identity)) return false;
    if (isAgentOrWorkerParticipant(participant)) return false;
    if (publication.kind != TrackType.VIDEO) return false;
    if (publication.isScreenShare) return false;
    final name = publication.name;
    if (name == kModeratedVideoTrackName || name == kModeratedAudioTrackName) {
      return false;
    }
    final source = publication.source;
    if (source == TrackSource.screenShareVideo ||
        source == TrackSource.screenShareAudio ||
        source == TrackSource.microphone) {
      return false;
    }
    // Prefer camera; unknown is accepted on some platforms.
    return source == TrackSource.camera || source == TrackSource.unknown;
  }

  /// Best-effort photo URL from LiveKit metadata/attributes (no Firestore).
  static String? photoUrlFromParticipant(Participant participant) {
    final fromAttr = participant.attributes['photoUrl'] ??
        participant.attributes['profileImageUrl'];
    if (fromAttr != null && fromAttr.trim().isNotEmpty) {
      return fromAttr.trim();
    }
    final meta = participant.metadata?.trim();
    if (meta == null || meta.isEmpty) return null;
    try {
      final decoded = jsonDecode(meta);
      if (decoded is Map) {
        final url = decoded['photoUrl'] ?? decoded['profileImageUrl'];
        if (url is String && url.trim().isNotEmpty) return url.trim();
      }
    } catch (_) {}
    return null;
  }

  static LiveViewerInfo viewerInfoFromParticipant(Participant participant) {
    final name = participant.name.trim();
    return LiveViewerInfo(
      identity: participant.identity,
      displayName: name.isNotEmpty ? name : participant.identity,
      photoUrl: photoUrlFromParticipant(participant),
    );
  }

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
    _connectedRoomName = roomName.trim();
    _localIdentity = participantIdentity.trim();
    _clearModerationWarning();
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
      final connectedName = (room.name ?? '').trim();
      if (connectedName.isNotEmpty) {
        _connectedRoomName = connectedName;
      }
      final connectedIdentity =
          (room.localParticipant?.identity ?? '').trim();
      if (connectedIdentity.isNotEmpty) {
        _localIdentity = connectedIdentity;
      }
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
      _refreshHostCameraState();
      _refreshHostMicrophoneState();
      _refreshConnectedViewers();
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
        _clearModerationWarning();
        _clearModeratedAudioState();
        _clearHostCameraState();
        _clearHostMicrophoneState();
        _clearConnectedViewers();
        _clearChatMessages();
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
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host camera subscribed');
          if (!event.publication.muted) {
            _setStatus('Watching host');
            // Align host camera playout with moderated-audio delay (Web only).
            _lastAppliedVideoDelayMs = -1;
            _applyViewerVideoPlayoutDelay(force: true);
            _armVideoPlayoutRetry();
          }
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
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
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<TrackPublishedEvent>((event) {
        if (_disposed) return;
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint(
            'LiveKitService: host camera published '
            'sid=${event.publication.sid}',
          );
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<TrackUnpublishedEvent>((event) {
        if (_disposed) return;
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host camera unpublished');
        }
        if (isHostMicrophonePublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host microphone unpublished');
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<LocalTrackPublishedEvent>((event) {
        if (_disposed) return;
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint(
            'LiveKitService: host camera published '
            'sid=${event.publication.sid}',
          );
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<LocalTrackUnpublishedEvent>((event) {
        if (_disposed) return;
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host camera unpublished');
        }
        if (isHostMicrophonePublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host microphone unpublished');
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<TrackMutedEvent>((event) {
        if (_disposed) return;
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host camera muted');
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<TrackUnmutedEvent>((event) {
        if (_disposed) return;
        if (isHostCameraPublication(event.participant, event.publication)) {
          debugPrint('LiveKitService: host camera unmuted');
          if (isViewer && !event.publication.muted) {
            _setStatus('Watching host');
            _lastAppliedVideoDelayMs = -1;
            _applyViewerVideoPlayoutDelay(force: true);
            _armVideoPlayoutRetry();
          }
        }
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _notify();
      })
      ..on<ParticipantConnectedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: participant joined ${event.participant.identity}',
        );
        _readDelayFromParticipant(event.participant);
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _refreshConnectedViewers();
        _notify();
      })
      ..on<ParticipantDisconnectedEvent>((event) {
        if (_disposed) return;
        debugPrint(
          'LiveKitService: participant left ${event.participant.identity}',
        );
        _refreshHostCameraState();
        _refreshHostMicrophoneState();
        _refreshConnectedViewers();
        _notify();
      })
      ..on<ParticipantNameUpdatedEvent>((event) {
        if (_disposed) return;
        _refreshConnectedViewers();
        _notify();
      })
      ..on<ParticipantMetadataUpdatedEvent>((event) {
        if (_disposed) return;
        _refreshConnectedViewers();
        _notify();
      })
      ..on<ParticipantAttributesChanged>((event) {
        if (_disposed) return;
        _readDelayFromParticipant(event.participant);
        _refreshConnectedViewers();
        _refreshHostMicrophoneState();
        _notify();
      })
      // DataReceivedEvent covers both reliable and lossy user data packets
      // (LiveKit SDK emits the same RoomEvent for either DataPacket kind).
      ..on<DataReceivedEvent>(_onDataReceived);

    // Initial scan after listeners attach (tracks may already be present).
    _refreshHostCameraState();
    _refreshHostMicrophoneState();
    _refreshConnectedViewers();
  }

  /// Recomputes [hostCameraAvailable] / [hostCameraMuted] from room publications.
  ///
  /// `setCameraEnabled(false)` mutes the existing publication (does not always
  /// unpublish). Viewers must drop the active track so the last frame is not kept.
  void _refreshHostCameraState() {
    if (_disposed || _cameraNotifierDisposed) return;

    var sawMutedHostCamera = false;
    VideoTrack? activeTrack;

    void consider(Participant participant, TrackPublication publication) {
      if (!isHostCameraPublication(participant, publication)) return;
      if (publication.muted) {
        sawMutedHostCamera = true;
        return;
      }
      if (!publication.subscribed) return;
      final track = publication.track;
      if (track is VideoTrack) {
        activeTrack ??= track;
      }
    }

    final remotes = _room?.remoteParticipants.values;
    if (remotes != null) {
      for (final participant in remotes) {
        for (final pub in participant.videoTrackPublications) {
          consider(participant, pub);
        }
      }
    }

    final local = _room?.localParticipant;
    if (local != null) {
      for (final pub in local.videoTrackPublications) {
        consider(local, pub);
      }
      // Host-side camera-off via setCameraEnabled(false).
      if (!isViewer && !local.isCameraEnabled()) {
        sawMutedHostCamera = true;
        activeTrack = null;
      }
    }

    final available = activeTrack != null;
    // Camera-off = muted publication (setCameraEnabled(false)), not "still connecting".
    final muted = !available && sawMutedHostCamera;
    final sid = activeTrack?.sid;

    if (available != _lastHostCameraAvailable ||
        muted != _lastHostCameraMuted ||
        sid != _activeHostCameraSid) {
      _lastHostCameraAvailable = available;
      _lastHostCameraMuted = muted;
      _activeHostCameraSid = sid;
      hostCameraAvailable.value = available;
      hostCameraMuted.value = muted;
    }
  }

  void _clearHostCameraState() {
    _activeHostCameraSid = null;
    _lastHostCameraMuted = false;
    _lastHostCameraAvailable = false;
    if (_cameraNotifierDisposed) return;
    if (hostCameraAvailable.value) hostCameraAvailable.value = false;
    if (hostCameraMuted.value) hostCameraMuted.value = false;
  }

  /// Recomputes [hostMicrophoneMuted] from the real host mic publication only.
  ///
  /// Does not mute/disable [kModeratedAudioTrackName]. Ignores agent audio and
  /// brief subscribe gaps before a host mic has ever been observed.
  void _refreshHostMicrophoneState() {
    if (_disposed || _micNotifierDisposed) return;

    var sawMutedHostMic = false;
    var sawActiveHostMic = false;
    var sawPendingHostMic = false;
    var hasHostMicPublication = false;

    void consider(Participant participant, TrackPublication publication) {
      if (!isHostMicrophonePublication(participant, publication)) return;
      _sawHostMicrophonePublication = true;
      hasHostMicPublication = true;
      if (publication.muted) {
        sawMutedHostMic = true;
        return;
      }
      // Remote: wait for subscribe — do not flash muted on transient gaps.
      if (publication is RemoteTrackPublication && !publication.subscribed) {
        sawPendingHostMic = true;
        return;
      }
      sawActiveHostMic = true;
    }

    final remotes = _room?.remoteParticipants.values;
    if (remotes != null) {
      for (final participant in remotes) {
        for (final pub in participant.audioTrackPublications) {
          consider(participant, pub);
        }
      }
    }

    final local = _room?.localParticipant;
    if (local != null) {
      for (final pub in local.audioTrackPublications) {
        consider(local, pub);
      }
      // Host-side mute via setMicrophoneEnabled(false).
      if (!isViewer && !local.isMicrophoneEnabled()) {
        _sawHostMicrophonePublication = true;
        sawMutedHostMic = true;
        sawActiveHostMic = false;
        hasHostMicPublication = true;
      }
    }

    final bool muted;
    if (sawActiveHostMic) {
      muted = false;
    } else if (sawMutedHostMic ||
        (_sawHostMicrophonePublication && !hasHostMicPublication)) {
      // Explicit mute, or host mic unpublished after we had seen it.
      muted = true;
    } else if (sawPendingHostMic) {
      // Keep prior state during short subscribe jitter.
      muted = _lastHostMicrophoneMuted;
    } else {
      muted = false;
    }

    if (muted != _lastHostMicrophoneMuted) {
      _lastHostMicrophoneMuted = muted;
      hostMicrophoneMuted.value = muted;
      if (muted) {
        debugPrint('LiveKitService: host microphone muted');
      } else {
        debugPrint('LiveKitService: host microphone unmuted');
      }
    }
  }

  void _clearHostMicrophoneState() {
    _sawHostMicrophonePublication = false;
    _lastHostMicrophoneMuted = false;
    if (_micNotifierDisposed) return;
    if (hostMicrophoneMuted.value) hostMicrophoneMuted.value = false;
  }

  /// Rebuilds [connectedViewers] from LiveKit remotes (host page source of truth).
  void _refreshConnectedViewers() {
    if (_disposed || _viewersNotifierDisposed) return;

    final remotes = _room?.remoteParticipants.values;
    final next = <LiveViewerInfo>[];
    if (remotes != null) {
      for (final participant in remotes) {
        if (!isHumanViewerParticipant(participant)) continue;
        // On a viewer client, skip the local user's own identity if mirrored.
        final localId = _room?.localParticipant?.identity;
        if (localId != null && participant.identity == localId) continue;
        // When role is empty, exclude anyone publishing a host camera (host).
        final role = (participant.attributes['role'] ?? '').toLowerCase();
        if (role.isEmpty) {
          final looksLikeHost = participant.videoTrackPublications.any(
            (pub) => isHostCameraPublication(participant, pub),
          );
          if (looksLikeHost) continue;
        }
        next.add(viewerInfoFromParticipant(participant));
      }
    }
    next.sort((a, b) => a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        ));

    final nextIds = next.map((v) => v.identity).toSet();
    for (final id in nextIds.difference(_knownViewerIdentities)) {
      debugPrint('LiveKitService: viewer joined identity=$id');
    }
    for (final id in _knownViewerIdentities.difference(nextIds)) {
      debugPrint('LiveKitService: viewer left identity=$id');
    }
    _knownViewerIdentities = nextIds;

    final prev = connectedViewers.value;
    if (prev.length == next.length) {
      var same = true;
      for (var i = 0; i < next.length; i++) {
        if (prev[i] != next[i]) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    connectedViewers.value = List<LiveViewerInfo>.unmodifiable(next);
  }

  void _clearConnectedViewers() {
    _knownViewerIdentities = <String>{};
    if (_viewersNotifierDisposed) return;
    if (connectedViewers.value.isNotEmpty) {
      connectedViewers.value = const <LiveViewerInfo>[];
    }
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
    final isModeration = topic == kLiveModerationTopic ||
        (topic.isEmpty && type == 'live_moderation_warning');
    final isChat = topic == kLiveChatTopic ||
        (topic.isEmpty && type == 'live_chat');

    if (isSync) {
      _applySyncMap(map);
      // Do not prevent later ASR packets — sync handling ends here only for
      // this packet.
      return;
    }

    if (isModeration) {
      _applyModerationWarningMap(map);
      return;
    }

    if (isChat) {
      _applyChatMap(map);
      return;
    }

    if (!isAsr) {
      return;
    }

    _applyAsrCaptionMap(map);
  }

  void _applyChatMap(Map<String, dynamic> map) {
    if (_chatNotifierDisposed || _disposed) return;
    try {
      final message = LiveChatMessage.fromJson(map);
      if (message.text.trim().isEmpty || message.senderUid.isEmpty) {
        return;
      }
      _appendChatMessage(message);
    } catch (e) {
      debugPrint('LiveKitService: chat packet parse error: $e');
    }
  }

  void _appendChatMessage(LiveChatMessage message) {
    if (_chatNotifierDisposed || _disposed) return;
    final fp = message.fingerprint;
    if (_seenChatFingerprints.contains(fp)) {
      return;
    }
    _seenChatFingerprints.add(fp);

    final next = List<LiveChatMessage>.from(chatMessages.value)..add(message);
    if (next.length > kLiveChatMaxMessages) {
      final overflow = next.length - kLiveChatMaxMessages;
      next.removeRange(0, overflow);
    }
    chatMessages.value = next;
  }

  void _clearChatMessages() {
    _seenChatFingerprints.clear();
    if (_chatNotifierDisposed) return;
    if (chatMessages.value.isNotEmpty) {
      chatMessages.value = const <LiveChatMessage>[];
    }
  }

  /// Publishes a **already-moderated** chat message on [kLiveChatTopic].
  ///
  /// Callers must gate with `/predict-live-chat` before invoking this.
  /// LiveKit does not echo data packets to the publisher, so the message is
  /// also appended locally after a successful publish.
  Future<bool> publishChatMessage({
    required String senderUid,
    required String senderName,
    String? senderAvatar,
    required String text,
  }) async {
    if (_disposed) return false;
    final room = _room;
    final local = room?.localParticipant;
    if (room == null || local == null || !isConnected) {
      debugPrint('LiveKitService: publishChatMessage skipped (not connected)');
      return false;
    }

    final trimmed = text.trim();
    if (trimmed.isEmpty || senderUid.trim().isEmpty) {
      return false;
    }

    final avatar = senderAvatar?.trim();
    final message = LiveChatMessage(
      senderUid: senderUid.trim(),
      senderName: senderName.trim().isNotEmpty
          ? senderName.trim()
          : 'Viewer',
      senderAvatar: (avatar != null && avatar.isNotEmpty) ? avatar : null,
      text: trimmed,
      timestamp: DateTime.now(),
    );

    try {
      final bytes = utf8.encode(jsonEncode(message.toJson()));
      await local.publishData(
        bytes,
        reliable: true,
        topic: kLiveChatTopic,
      );
      _appendChatMessage(message);
      debugPrint(
        'LiveKitService: chat published uid=${message.senderUid} '
        'chars=${trimmed.length}',
      );
      return true;
    } catch (e) {
      debugPrint('LiveKitService: publishChatMessage error: $e');
      return false;
    }
  }

  void _applyModerationWarningMap(Map<String, dynamic> map) {
    try {
      // Viewers must never surface host warnings.
      if (isViewer) {
        return;
      }

      final warning = LiveModerationWarning.fromJson(map);
      if (!warning.isBullying) {
        return;
      }
      if (warning.chunkIndex < 0) {
        return;
      }
      if (warning.rawTranscript.isEmpty) {
        return;
      }

      final expectedRoom = _connectedRoomName.trim();
      final packetRoom = warning.roomName.trim();
      if (expectedRoom.isNotEmpty &&
          packetRoom.isNotEmpty &&
          packetRoom != expectedRoom) {
        return;
      }

      final localId = (_room?.localParticipant?.identity ?? _localIdentity)
          .trim();
      final packetHost = warning.hostIdentity.trim();
      if (localId.isNotEmpty &&
          packetHost.isNotEmpty &&
          packetHost != localId) {
        return;
      }

      if (_warnedChunkIndexes.contains(warning.chunkIndex)) {
        debugPrint(
          'LiveKitService: duplicate warning ignored idx=${warning.chunkIndex}',
        );
        return;
      }

      final now = DateTime.now();
      final fingerprint = warning.contentFingerprint;
      // After dismiss/auto-hide, suppress identical content briefly. A new
      // harmful chunk that arrives while a warning is visible still updates.
      final identicalRecent = _lastWarningFingerprint == fingerprint &&
          _lastWarningAt != null &&
          now.difference(_lastWarningAt!) < kModerationWarningCooldown;
      if (identicalRecent && moderationWarning.value == null) {
        _warnedChunkIndexes.add(warning.chunkIndex);
        debugPrint(
          'LiveKitService: identical warning cooldown idx=${warning.chunkIndex}',
        );
        return;
      }

      _warnedChunkIndexes.add(warning.chunkIndex);
      _lastWarningFingerprint = fingerprint;
      _lastWarningAt = now;

      debugPrint(
        'LiveKitService: moderation warning received idx=${warning.chunkIndex}',
      );
      if (!_warningNotifierDisposed) {
        moderationWarning.value = warning;
      }
    } catch (e) {
      debugPrint('LiveKitService: moderation warning parse error: $e');
    }
  }

  /// Host UI dismiss / auto-hide — clears the visible warning only.
  void dismissModerationWarning() {
    if (_warningNotifierDisposed) return;
    if (moderationWarning.value != null) {
      moderationWarning.value = null;
    }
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

  void _clearModerationWarning() {
    _warnedChunkIndexes.clear();
    _lastWarningFingerprint = null;
    _lastWarningAt = null;
    if (_warningNotifierDisposed) return;
    if (moderationWarning.value != null) {
      moderationWarning.value = null;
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
    _refreshHostCameraState();
    _refreshHostMicrophoneState();
    _refreshConnectedViewers();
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
    _clearModerationWarning();
    _clearModeratedAudioState();
    _clearHostCameraState();
    _clearHostMicrophoneState();
    _clearConnectedViewers();
    _clearChatMessages();
    _connectedRoomName = '';
    _localIdentity = '';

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
    _clearModerationWarning();
    _clearModeratedAudioState();
    _clearHostCameraState();
    _clearHostMicrophoneState();
    _clearConnectedViewers();
    _clearChatMessages();
    _captionNotifierDisposed = true;
    _warningNotifierDisposed = true;
    _moderatedNotifierDisposed = true;
    _delayNotifierDisposed = true;
    _errorNotifierDisposed = true;
    _cameraNotifierDisposed = true;
    _micNotifierDisposed = true;
    _viewersNotifierDisposed = true;
    _chatNotifierDisposed = true;
    captionText.dispose();
    moderationWarning.dispose();
    moderatedAudioAvailable.dispose();
    moderatedAudioError.dispose();
    moderatedAudioDelayMs.dispose();
    hostCameraAvailable.dispose();
    hostCameraMuted.dispose();
    hostMicrophoneMuted.dispose();
    connectedViewers.dispose();
    chatMessages.dispose();
    unawaited(disconnect());
    super.dispose();
  }
}
