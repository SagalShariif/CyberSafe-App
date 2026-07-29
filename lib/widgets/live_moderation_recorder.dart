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

  String get _statusChipLabel {
    if (_sessionStopped || (_status != null && _status!.startsWith('Session stopped'))) {
      return 'Stopped';
    }
    if (_isUploading) return 'Processing';
    if (_isRunning) return 'Listening';
    return 'Ready';
  }

  Color _statusChipColor(ColorScheme scheme) {
    switch (_statusChipLabel) {
      case 'Listening':
        return const Color(0xFF16A34A);
      case 'Processing':
        return const Color(0xFF2563EB);
      case 'Stopped':
        return const Color(0xFFDC2626);
      default:
        return scheme.onSurfaceVariant;
    }
  }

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

      // Keep technical ASR/censor notes in logs only (not in UI).
      final timestampNote = result['timestamp_note']?.toString();
      if (timestampNote != null && timestampNote.isNotEmpty) {
        debugPrint('Live chunk ${index + 1} timestamp_note: $timestampNote');
      }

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
            warningNumber: isBullying ? count : null,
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final chipColor = _statusChipColor(colorScheme);
    final showRedBanner =
        _warningAction == 'gentle_warning' ||
        _warningAction == 'strong_warning' ||
        _warningAction == 'stop_session';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Compact header: status chip + warning badge
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: chipColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: chipColor.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: chipColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _statusChipLabel,
                    style: TextStyle(
                      color: chipColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _warningCount > 0
                    ? const Color(0xFFDC2626).withValues(alpha: 0.12)
                    : colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$_warningCount/3',
                style: TextStyle(
                  color: _warningCount > 0
                      ? const Color(0xFFDC2626)
                      : colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        if (showRedBanner && _warningMessage != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _warningAction == 'stop_session'
                  ? const Color(0xFF7F1D1D)
                  : const Color(0xFFDC2626),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _warningAction == 'stop_session'
                      ? 'Session stopped'
                      : _warningAction == 'strong_warning'
                          ? 'Strong warning'
                          : 'Warning',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _warningMessage!,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
        // Large central mic / status area
        Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            width: 132,
            height: 132,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _isRunning
                  ? const Color(0xFF16A34A).withValues(alpha: 0.12)
                  : colorScheme.surfaceContainerHighest,
              border: Border.all(
                color: _isRunning
                    ? const Color(0xFF16A34A)
                    : colorScheme.outlineVariant,
                width: 2.5,
              ),
              boxShadow: _isRunning
                  ? [
                      BoxShadow(
                        color: const Color(0xFF16A34A).withValues(alpha: 0.25),
                        blurRadius: 24,
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              _sessionStopped
                  ? Icons.mic_off_rounded
                  : _isRunning
                      ? Icons.mic_rounded
                      : Icons.mic_none_rounded,
              size: 52,
              color: _isRunning
                  ? const Color(0xFF16A34A)
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 20),
        // Transcript card
        Container(
          constraints: const BoxConstraints(minHeight: 100),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colorScheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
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
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Beep harmful words'),
          value: _muteFlaggedChunks,
          onChanged: _sessionStopped
              ? null
              : (v) => setState(() => _muteFlaggedChunks = v),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _isRunning ? null : _startSession,
          icon: const Icon(Icons.mic),
          label: const Text('Start session'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _isRunning
              ? () => unawaited(_stopSession(reason: 'Session stopped by user'))
              : null,
          icon: const Icon(Icons.stop, size: 18),
          label: const Text('Stop'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(40),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        if (_isUploading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        const SizedBox(height: 24),
        Text(
          'Chunk results',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (_chunks.isEmpty)
          Text(
            'No chunks yet.',
            style: TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 13),
          )
        else
          ..._chunks.reversed.map((c) => _ChunkResultTile(chunk: c)),
      ],
    );
  }
}

class _ChunkResultTile extends StatelessWidget {
  const _ChunkResultTile({required this.chunk});

  final _ChunkResult chunk;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final displayText = chunk.isBullying
        ? (chunk.censoredTranscript.isNotEmpty
            ? chunk.censoredTranscript
            : chunk.transcript)
        : chunk.transcript;

    if (!chunk.isBullying) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 8),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          collapsedShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          leading: const Icon(
            Icons.check_circle_outline,
            color: Color(0xFF16A34A),
            size: 20,
          ),
          title: Text(
            'Chunk ${chunk.index + 1}',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          subtitle: Text(
            displayText.isEmpty ? '—' : displayText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                displayText.isEmpty ? 'No speech detected.' : displayText,
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 8),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        backgroundColor: const Color(0xFFFFEBEE),
        collapsedBackgroundColor: const Color(0xFFFFEBEE),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFFECACA)),
        ),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFFECACA)),
        ),
        leading: const Icon(
          Icons.warning_amber_rounded,
          color: Color(0xFFDC2626),
          size: 20,
        ),
        title: const Text(
          'Harmful speech detected',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
            color: Color(0xFFB91C1C),
          ),
        ),
        subtitle: Text(
          [
            if (chunk.detectedTerms.isNotEmpty)
              chunk.detectedTerms.join(', '),
            if (chunk.warningNumber != null)
              'Warning ${chunk.warningNumber}/3',
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
        ),
        children: [
          if (chunk.detectedTerms.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Detected: ${chunk.detectedTerms.join(', ')}',
                  style: const TextStyle(
                    color: Color(0xFFB91C1C),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: BlurredCommentText(
              text: displayText,
              isBullying: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChunkResult {
  final int index;
  final String transcript;
  final String censoredTranscript;
  final bool isBullying;
  final List<String> detectedTerms;
  final int? warningNumber;

  const _ChunkResult({
    required this.index,
    required this.transcript,
    required this.censoredTranscript,
    required this.isBullying,
    required this.detectedTerms,
    this.warningNumber,
  });
}
