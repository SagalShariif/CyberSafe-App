import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../services/media_moderation_service.dart';
import '../utils/local_file_helper.dart';
import 'blurred_comment_text.dart';

/// Sequential 3–5s live chunk recorder + Somali ASR bullying moderation UI.
///
/// Chunks are never sent concurrently: each chunk is recorded, uploaded,
/// and processed before the next recording starts.
class LiveModerationRecorder extends StatefulWidget {
  const LiveModerationRecorder({super.key});

  @override
  State<LiveModerationRecorder> createState() => _LiveModerationRecorderState();
}

class _LiveModerationRecorderState extends State<LiveModerationRecorder> {
  static const Duration _chunkDuration = Duration(seconds: 4);

  final AudioRecorder _recorder = AudioRecorder();

  String? _sessionId;
  bool _isRunning = false;
  bool _isUploading = false;
  bool _sessionStopped = false;
  bool _muteFlaggedChunks = true;

  int _chunkIndex = 0;
  int _warningCount = 0;
  String? _warningMessage;
  String _warningAction = 'none';

  final List<_ChunkResult> _chunks = [];
  String _liveTranscript = '';
  String? _status;
  String? _error;

  @override
  void dispose() {
    unawaited(_stopInternal(deleteCurrent: true));
    unawaited(_recorder.dispose());
    super.dispose();
  }

  Future<void> _startSession() async {
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) {
      setState(() => _error = 'Microphone permission is required.');
      return;
    }

    final sessionId =
        'live_${DateTime.now().millisecondsSinceEpoch}_${UniqueKey()}';

    try {
      await MediaModerationService.resetLiveSession(sessionId);
    } catch (e) {
      // Session may not exist yet — safe to continue.
      debugPrint('Live session reset skipped: $e');
    }

    setState(() {
      _sessionId = sessionId;
      _isRunning = true;
      _sessionStopped = false;
      _chunkIndex = 0;
      _warningCount = 0;
      _warningMessage = null;
      _warningAction = 'none';
      _chunks.clear();
      _liveTranscript = '';
      _error = null;
      _status = 'Listening…';
    });

    unawaited(_recordLoop());
  }

  Future<void> _stopSession({String? reason}) async {
    await _stopInternal(deleteCurrent: true);
    if (!mounted) return;
    setState(() {
      _isRunning = false;
      _status = reason ?? 'Session stopped';
    });
  }

  Future<void> _stopInternal({required bool deleteCurrent}) async {
    try {
      if (await _recorder.isRecording()) {
        final path = await _recorder.stop();
        if (deleteCurrent && path != null) {
          await deleteLocalFile(path);
        }
      }
    } catch (_) {}
  }

  Future<void> _recordLoop() async {
    while (mounted && _isRunning && !_sessionStopped) {
      // Never overlap uploads with the next recording.
      while (mounted && _isUploading) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      if (!_isRunning || _sessionStopped) break;

      final path = await _nextChunkPath();
      try {
        await _recorder.start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 128000,
            sampleRate: 16000,
            numChannels: 1,
          ),
          path: path,
        );
        if (mounted) {
          setState(() => _status = 'Recording chunk ${_chunkIndex + 1}…');
        }

        await Future.delayed(_chunkDuration);

        if (!_isRunning || _sessionStopped) {
          await _stopInternal(deleteCurrent: true);
          break;
        }

        final stoppedPath = await _recorder.stop() ?? path;
        final index = _chunkIndex;
        _chunkIndex += 1;

        // Process this chunk fully before starting the next one.
        await _uploadChunk(stoppedPath, index);
      } catch (e) {
        debugPrint('Live record loop error: $e');
        if (mounted) {
          setState(() {
            _error = 'Recording error: $e';
            _isRunning = false;
          });
        }
        break;
      }
    }
  }

  Future<String> _nextChunkPath() async {
    final name =
        'live_chunk_${DateTime.now().millisecondsSinceEpoch}_$_chunkIndex.m4a';
    if (kIsWeb) return name;
    final dir = await getTemporaryDirectory();
    return '${dir.path}/$name';
  }

  Future<void> _uploadChunk(String filePath, int index) async {
    final sessionId = _sessionId;
    if (sessionId == null) return;

    setState(() {
      _isUploading = true;
      _status = 'Moderating chunk ${index + 1}…';
    });

    try {
      final result = await MediaModerationService.moderateLiveChunk(
        filePath: filePath,
        sessionId: sessionId,
        chunkIndex: index,
      );

      final transcript = (result['transcript'] ?? '').toString();
      final censored = (result['censored_transcript'] ?? transcript).toString();
      final isBullying = result['is_bullying'] == true;
      final warning = (result['warning'] as Map?)?.cast<String, dynamic>() ?? {};
      final action = (warning['action'] ?? 'none').toString();
      final count = (warning['count'] as num?)?.toInt() ?? _warningCount;
      final message = warning['message']?.toString();
      final terms = (result['detected_terms'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[];

      if (!mounted) return;

      setState(() {
        _liveTranscript = [
          if (_liveTranscript.trim().isNotEmpty) _liveTranscript.trim(),
          if (transcript.trim().isNotEmpty) transcript.trim(),
        ].join(' ');
        _chunks.add(
          _ChunkResult(
            index: index,
            transcript: transcript,
            censoredTranscript: censored,
            isBullying: isBullying,
            detectedTerms: terms,
            timestampNote: result['timestamp_note']?.toString(),
          ),
        );
        _warningCount = count;
        _warningAction = action;
        _warningMessage = message;
        _status = isBullying
            ? 'Bullying detected in chunk ${index + 1}'
            : 'Chunk ${index + 1} clear';
      });

      if (isBullying && _muteFlaggedChunks) {
        unawaited(_playBeepCue());
      }

      if (action == 'stop_session' || count >= 3) {
        _sessionStopped = true;
        _isRunning = false;
        setState(() {
          _status = 'Session stopped after $_warningCount warnings';
        });
        await _stopInternal(deleteCurrent: true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _status = 'Chunk ${index + 1} failed';
      });
    } finally {
      await deleteLocalFile(filePath);
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _playBeepCue() async {
    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final showRedBanner =
        _warningAction == 'gentle_warning' ||
        _warningAction == 'strong_warning' ||
        _warningAction == 'stop_session';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showRedBanner && _warningMessage != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _warningAction == 'stop_session'
                  ? const Color(0xFF7F1D1D)
                  : const Color(0xFFDC2626),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _warningAction == 'stop_session'
                      ? 'Session stopped'
                      : _warningAction == 'strong_warning'
                          ? 'Strong warning ($_warningCount/3)'
                          : 'Warning ($_warningCount/3)',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _warningMessage!,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                _status ?? 'Ready for live moderation',
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              'Warnings: $_warningCount/3',
              style: TextStyle(
                color: _warningCount > 0
                    ? const Color(0xFFDC2626)
                    : colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mute / beep flagged chunks'),
          value: _muteFlaggedChunks,
          onChanged: _sessionStopped
              ? null
              : (v) => setState(() => _muteFlaggedChunks = v),
        ),
        const SizedBox(height: 8),
        Container(
          constraints: const BoxConstraints(minHeight: 120),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: _liveTranscript.isEmpty
              ? Text(
                  'Transcript appears here while you speak…',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                )
              : SelectableText(
                  _liveTranscript,
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontSize: 15,
                    height: 1.4,
                  ),
                ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isRunning ? null : _startSession,
                icon: const Icon(Icons.mic),
                label: const Text('Start live session'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isRunning
                    ? () => unawaited(_stopSession(reason: 'Session stopped by user'))
                    : null,
                icon: const Icon(Icons.stop),
                label: const Text('Stop'),
              ),
            ),
          ],
        ),
        if (_isUploading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        const SizedBox(height: 20),
        Text(
          'Chunk results',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (_chunks.isEmpty)
          Text(
            'No chunks yet. Speak for a few seconds after starting.',
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          )
        else
          ..._chunks.reversed.map((c) {
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              color: c.isBullying
                  ? const Color(0xFFFFEBEE)
                  : colorScheme.surface,
              child: ListTile(
                title: Text('Chunk ${c.index + 1}'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    BlurredCommentText(
                      text: c.isBullying
                          ? (c.censoredTranscript.isNotEmpty
                              ? c.censoredTranscript
                              : c.transcript)
                          : c.transcript,
                      isBullying: c.isBullying,
                    ),
                    if (c.detectedTerms.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Detected: ${c.detectedTerms.join(', ')}',
                          style: const TextStyle(
                            color: Color(0xFFB91C1C),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (c.isBullying && c.timestampNote != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          c.timestampNote!,
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                  ],
                ),
                trailing: c.isBullying
                    ? const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626))
                    : const Icon(Icons.check_circle_outline, color: Color(0xFF16A34A)),
              ),
            );
          }),
      ],
    );
  }
}

class _ChunkResult {
  final int index;
  final String transcript;
  final String censoredTranscript;
  final bool isBullying;
  final List<String> detectedTerms;
  final String? timestampNote;

  const _ChunkResult({
    required this.index,
    required this.transcript,
    required this.censoredTranscript,
    required this.isBullying,
    required this.detectedTerms,
    this.timestampNote,
  });
}
