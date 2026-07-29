import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// WebRTC publish/subscribe for one host + one viewer.
///
/// Signaling is stored under:
/// `live_sessions/{sessionId}/signaling/{offer|answer}`
/// `live_sessions/{sessionId}/hostCandidates/{id}`
/// `live_sessions/{sessionId}/viewerCandidates/{id}`
class LiveWebRtcService {
  static const Map<String, dynamic> _iceConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
  };

  final String sessionId;
  final String localUid;
  final bool isHost;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _remoteStream;

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();

  final List<StreamSubscription<dynamic>> _subs = [];
  final List<RTCIceCandidate> _pendingRemoteIce = [];
  bool _disposed = false;
  bool _makingOffer = false;
  bool _remoteDescriptionSet = false;
  bool _hasRemoteVideoTrack = false;
  String? _activeViewerId;
  String? _lastHandledOfferSdp;

  void Function(String message)? onStatus;
  void Function(Object error)? onError;
  void Function()? onRemoteVideo;

  LiveWebRtcService({
    required this.sessionId,
    required this.localUid,
    required this.isHost,
  });

  DocumentReference<Map<String, dynamic>> get _sessionRef =>
      FirebaseFirestore.instance.collection('live_sessions').doc(sessionId);

  CollectionReference<Map<String, dynamic>> get _signaling =>
      _sessionRef.collection('signaling');

  CollectionReference<Map<String, dynamic>> get _hostCandidates =>
      _sessionRef.collection('hostCandidates');

  CollectionReference<Map<String, dynamic>> get _viewerCandidates =>
      _sessionRef.collection('viewerCandidates');

  CollectionReference<Map<String, dynamic>> get _viewers =>
      _sessionRef.collection('viewers');

  MediaStream? get localStream => _localStream;
  MediaStream? get remoteStream => _remoteStream;
  bool get hasRemoteVideo => _hasRemoteVideoTrack;

  Future<void> initialize() async {
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    debugPrint(
      'LiveWebRtcService[$localUid]: renderers initialized '
      '(local + remote) before any RTCVideoView',
    );
  }

  Future<void> startHost() async {
    if (!isHost) {
      throw StateError('startHost called on viewer service');
    }
    onStatus?.call('Requesting camera and microphone…');
    await _ensureLocalMedia();
    await _ensurePeerConnection();
    await _clearSignaling();

    _subs.add(
      _viewers.snapshots().listen((snap) async {
        if (_disposed) return;
        if (snap.docs.isEmpty) {
          _activeViewerId = null;
          onStatus?.call('Waiting for a viewer to join…');
          return;
        }
        final viewerId = snap.docs.first.id;
        if (_activeViewerId == viewerId &&
            (_pc?.connectionState ==
                    RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
                _makingOffer)) {
          return;
        }
        if (_makingOffer) return;
        _activeViewerId = viewerId;
        try {
          await _createAndPublishOffer();
        } catch (e, st) {
          debugPrint('LiveWebRtcService host offer error: $e\n$st');
          onError?.call(e);
        }
      }),
    );

    _subs.add(
      _signaling.doc('answer').snapshots().listen((doc) async {
        if (_disposed || !doc.exists) return;
        final data = doc.data();
        if (data == null) return;
        final sdp = data['sdp']?.toString();
        final type = data['type']?.toString();
        if (sdp == null || type == null) return;
        try {
          final pc = _pc;
          if (pc == null) return;
          final remote = await pc.getRemoteDescription();
          if (remote != null && remote.type == 'answer') {
            debugPrint('LiveWebRtcService[host]: answer already applied');
            return;
          }
          debugPrint('LiveWebRtcService[host]: applying remote answer');
          await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
          _remoteDescriptionSet = true;
          await _flushPendingIce(pc);
          onStatus?.call('Connecting…');
        } catch (e, st) {
          debugPrint('LiveWebRtcService set answer error: $e\n$st');
          onError?.call(e);
        }
      }),
    );

    _subs.add(_listenIce(_viewerCandidates, label: 'viewer→host'));

    onStatus?.call('You are live — waiting for a viewer…');
  }

  Future<void> startViewer() async {
    if (isHost) {
      throw StateError('startViewer called on host service');
    }
    onStatus?.call('Connecting…');
    await _ensurePeerConnection();

    _subs.add(
      _signaling.doc('offer').snapshots().listen((doc) async {
        if (_disposed || !doc.exists) return;
        final data = doc.data();
        if (data == null) return;
        final sdp = data['sdp']?.toString();
        final type = data['type']?.toString();
        if (sdp == null || type == null) return;
        try {
          await _handleRemoteOffer(sdp, type);
        } catch (e, st) {
          debugPrint('LiveWebRtcService handle offer error: $e\n$st');
          onError?.call(e);
        }
      }),
    );

    _subs.add(_listenIce(_hostCandidates, label: 'host→viewer'));
  }

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>> _listenIce(
    CollectionReference<Map<String, dynamic>> col, {
    required String label,
  }) {
    return col.snapshots().listen((snap) async {
      final pc = _pc;
      if (_disposed || pc == null) return;

      // Initial snapshot reports existing docs as `added`.
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final data = change.doc.data();
        debugPrint(
          'LiveWebRtcService[$localUid]: ICE received ($label) '
          'id=${change.doc.id} hasCandidate=${data?['candidate'] != null}',
        );
        await _addIceCandidate(pc, data);
      }
    });
  }

  Future<void> _ensureLocalMedia() async {
    if (_localStream != null) return;
    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': {
        'facingMode': 'user',
        'width': {'ideal': 1280},
        'height': {'ideal': 720},
      },
    });
    if (_disposed) {
      await _stopStream(stream);
      return;
    }

    final videoTracks = stream.getVideoTracks();
    final audioTracks = stream.getAudioTracks();
    debugPrint(
      'LiveWebRtcService[host]: getUserMedia OK '
      'videoTracks=${videoTracks.length} audioTracks=${audioTracks.length}',
    );
    for (final t in videoTracks) {
      debugPrint(
        'LiveWebRtcService[host]: local video track id=${t.id} '
        'enabled=${t.enabled} muted=${t.muted} kind=${t.kind}',
      );
    }
    for (final t in audioTracks) {
      debugPrint(
        'LiveWebRtcService[host]: local audio track id=${t.id} '
        'enabled=${t.enabled} kind=${t.kind}',
      );
    }
    if (videoTracks.isEmpty) {
      throw StateError('getUserMedia returned no video track');
    }

    _localStream = stream;
    localRenderer.srcObject = stream;
  }

  Future<void> _ensurePeerConnection() async {
    if (_pc != null) return;
    final pc = await createPeerConnection({
      ..._iceConfig,
      'sdpSemantics': 'unified-plan',
    });
    _pc = pc;

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (_disposed) return;
      debugPrint(
        'LiveWebRtcService[$localUid]: local ICE gathered '
        'mid=${candidate.sdpMid} mLine=${candidate.sdpMLineIndex}',
      );
      unawaited(_publishIceCandidate(candidate));
    };

    pc.onIceConnectionState = (state) {
      debugPrint('LiveWebRtcService[$localUid]: ICE connection state=$state');
      if (!isHost &&
          (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
              state == RTCIceConnectionState.RTCIceConnectionStateCompleted) &&
          !_hasRemoteVideoTrack) {
        onStatus?.call('Connecting…');
      }
    };

    pc.onConnectionState = (state) {
      debugPrint('LiveWebRtcService[$localUid]: peer connection state=$state');
      if (!isHost &&
          state == RTCPeerConnectionState.RTCPeerConnectionStateConnected &&
          !_hasRemoteVideoTrack) {
        onStatus?.call('Connecting…');
      }
    };

    pc.onTrack = (RTCTrackEvent event) {
      if (_disposed) return;
      unawaited(_handleRemoteTrack(event));
    };

    // Add every local track BEFORE any offer is created.
    final local = _localStream;
    if (local != null) {
      for (final track in local.getTracks()) {
        debugPrint(
          'LiveWebRtcService[host]: addTrack kind=${track.kind} '
          'id=${track.id} enabled=${track.enabled} streamId=${local.id}',
        );
        await pc.addTrack(track, local);
      }
      final senders = await pc.getSenders();
      debugPrint(
        'LiveWebRtcService[host]: senders after addTrack count=${senders.length} '
        'kinds=${senders.map((s) => s.track?.kind).toList()}',
      );
    }
  }

  Future<void> _handleRemoteTrack(RTCTrackEvent event) async {
    final track = event.track;
    debugPrint(
      'LiveWebRtcService[$localUid]: onTrack fired '
      'kind=${track.kind} id=${track.id} enabled=${track.enabled} '
      'muted=${track.muted} streams=${event.streams.length}',
    );

    MediaStream stream;
    if (event.streams.isNotEmpty) {
      stream = event.streams.first;
      debugPrint(
        'LiveWebRtcService[$localUid]: using event.streams.first '
        'id=${stream.id} tracks=${stream.getTracks().length}',
      );
    } else {
      debugPrint(
        'LiveWebRtcService[$localUid]: event.streams empty — '
        'creating MediaStream and addTrack',
      );
      stream = _remoteStream ?? await createLocalMediaStream('remote');
      await stream.addTrack(track);
    }

    _remoteStream = stream;
    // Assign to the exact renderer shown by LiveViewerPage.
    remoteRenderer.srcObject = stream;

    final videoCount = stream.getVideoTracks().length;
    final audioCount = stream.getAudioTracks().length;
    debugPrint(
      'LiveWebRtcService[$localUid]: remoteRenderer.srcObject set '
      'videoTracks=$videoCount audioTracks=$audioCount '
      'trackEnabled=${track.enabled}',
    );

    if (track.kind == 'video' || videoCount > 0) {
      track.enabled = true;
      _hasRemoteVideoTrack = true;
      onStatus?.call('Connected to host');
      onRemoteVideo?.call();
    } else if (!_hasRemoteVideoTrack) {
      onStatus?.call('Connecting…');
    }
  }

  Future<void> _createAndPublishOffer() async {
    final pc = _pc;
    final local = _localStream;
    if (pc == null || _disposed) return;
    if (local == null || local.getVideoTracks().isEmpty) {
      throw StateError('Cannot create offer before local video track is added');
    }

    final senders = await pc.getSenders();
    if (senders.isEmpty) {
      for (final track in local.getTracks()) {
        await pc.addTrack(track, local);
      }
    }

    _makingOffer = true;
    _remoteDescriptionSet = false;
    _pendingRemoteIce.clear();
    onStatus?.call('Connecting…');
    try {
      await _clearAnswersAndCandidates();

      debugPrint(
        'LiveWebRtcService[host]: creating offer AFTER tracks added '
        'senders=${(await pc.getSenders()).length}',
      );
      final offer = await pc.createOffer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': false,
      });
      await pc.setLocalDescription(offer);

      final hasVideoMLine =
          (offer.sdp ?? '').contains('m=video') && !(offer.sdp ?? '').contains('m=video 0');
      debugPrint(
        'LiveWebRtcService[host]: offer created hasVideoMLine=$hasVideoMLine '
        'sdpLen=${offer.sdp?.length ?? 0}',
      );

      await _signaling.doc('offer').set({
        'type': offer.type,
        'sdp': offer.sdp,
        'fromUid': localUid,
        'viewerId': _activeViewerId,
        'createdAt': FieldValue.serverTimestamp(),
      });
      debugPrint('LiveWebRtcService[host]: offer published to Firestore');
    } finally {
      _makingOffer = false;
    }
  }

  Future<void> _handleRemoteOffer(String sdp, String type) async {
    final pc = _pc;
    if (pc == null || _disposed) return;
    if (_lastHandledOfferSdp == sdp) {
      debugPrint('LiveWebRtcService[viewer]: duplicate offer ignored');
      return;
    }

    onStatus?.call('Connecting…');
    _pendingRemoteIce.clear();
    _remoteDescriptionSet = false;

    debugPrint(
      'LiveWebRtcService[viewer]: setRemoteDescription offer sdpLen=${sdp.length}',
    );
    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    _remoteDescriptionSet = true;
    _lastHandledOfferSdp = sdp;
    await _flushPendingIce(pc);

    final answer = await pc.createAnswer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    });
    await pc.setLocalDescription(answer);
    await _signaling.doc('answer').set({
      'type': answer.type,
      'sdp': answer.sdp,
      'fromUid': localUid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    debugPrint(
      'LiveWebRtcService[viewer]: answer published — still Connecting… '
      'until onTrack video',
    );
    // Do NOT claim "Connected to host" here — wait for onTrack video.
    if (!_hasRemoteVideoTrack) {
      onStatus?.call('Connecting…');
    }
  }

  Future<void> _publishIceCandidate(RTCIceCandidate candidate) async {
    if (candidate.candidate == null || candidate.candidate!.isEmpty) return;
    final col = isHost ? _hostCandidates : _viewerCandidates;
    await col.add({
      'candidate': candidate.candidate,
      'sdpMid': candidate.sdpMid,
      'sdpMLineIndex': candidate.sdpMLineIndex,
      'fromUid': localUid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    debugPrint(
      'LiveWebRtcService[$localUid]: ICE published to Firestore '
      '(${isHost ? 'hostCandidates' : 'viewerCandidates'})',
    );
  }

  Future<void> _addIceCandidate(
    RTCPeerConnection pc,
    Map<String, dynamic>? data,
  ) async {
    if (data == null) return;
    final candidate = data['candidate']?.toString();
    if (candidate == null || candidate.isEmpty) return;

    final ice = RTCIceCandidate(
      candidate,
      data['sdpMid']?.toString(),
      (data['sdpMLineIndex'] as num?)?.toInt(),
    );

    if (!_remoteDescriptionSet) {
      _pendingRemoteIce.add(ice);
      debugPrint(
        'LiveWebRtcService[$localUid]: ICE queued '
        '(remote description not set yet) pending=${_pendingRemoteIce.length}',
      );
      return;
    }

    try {
      await pc.addCandidate(ice);
      debugPrint('LiveWebRtcService[$localUid]: ICE added to peer connection');
    } catch (e) {
      debugPrint('LiveWebRtcService addIceCandidate failed: $e');
    }
  }

  Future<void> _flushPendingIce(RTCPeerConnection pc) async {
    if (_pendingRemoteIce.isEmpty) return;
    debugPrint(
      'LiveWebRtcService[$localUid]: flushing ${_pendingRemoteIce.length} '
      'queued ICE candidates',
    );
    final pending = List<RTCIceCandidate>.from(_pendingRemoteIce);
    _pendingRemoteIce.clear();
    for (final ice in pending) {
      try {
        await pc.addCandidate(ice);
      } catch (e) {
        debugPrint('LiveWebRtcService flush ICE failed: $e');
      }
    }
  }

  Future<void> _clearSignaling() async {
    await _deleteCollection(_hostCandidates);
    await _deleteCollection(_viewerCandidates);
    try {
      await _signaling.doc('offer').delete();
    } catch (_) {}
    try {
      await _signaling.doc('answer').delete();
    } catch (_) {}
  }

  Future<void> _clearAnswersAndCandidates() async {
    await _deleteCollection(_hostCandidates);
    await _deleteCollection(_viewerCandidates);
    try {
      await _signaling.doc('answer').delete();
    } catch (_) {}
  }

  Future<void> _deleteCollection(
    CollectionReference<Map<String, dynamic>> col,
  ) async {
    final snap = await col.limit(40).get();
    for (final doc in snap.docs) {
      await doc.reference.delete();
    }
  }

  Future<void> _stopStream(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      await track.stop();
    }
    await stream.dispose();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    _pendingRemoteIce.clear();

    try {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
      await localRenderer.dispose();
      await remoteRenderer.dispose();
    } catch (_) {}

    final local = _localStream;
    _localStream = null;
    if (local != null) {
      await _stopStream(local);
    }
    _remoteStream = null;

    final pc = _pc;
    _pc = null;
    if (pc != null) {
      await pc.close();
    }

    if (isHost) {
      try {
        await _clearSignaling();
      } catch (e) {
        debugPrint('LiveWebRtcService clear signaling on dispose: $e');
      }
    }
  }
}
