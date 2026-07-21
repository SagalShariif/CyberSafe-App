import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../services/supabase_storage_service.dart';
import '../services/voice_playback_coordinator.dart';

class VoiceMessageBubble extends StatefulWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final bool isMine;
  final String messageId;
  final String? audioUrl;
  final String? audioStoragePath;
  final int durationMs;
  final String timeLabel;
  final VoidCallback? onDelete;

  const VoiceMessageBubble({
    super.key,
    required this.isMine,
    required this.messageId,
    required this.audioUrl,
    required this.audioStoragePath,
    required this.durationMs,
    required this.timeLabel,
    this.onDelete,
  });

  @override
  State<VoiceMessageBubble> createState() => _VoiceMessageBubbleState();
}

class _VoiceMessageBubbleState extends State<VoiceMessageBubble> {
  late final AudioPlayer _player;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerState>? _stateSub;

  bool _isLoading = true;
  bool _hasError = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  late final List<double> _waveformHeights;

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();
    final random = Random(widget.messageId.hashCode);
    _waveformHeights = List.generate(
      28,
      (_) => 0.25 + random.nextDouble() * 0.75,
    );
    _duration = Duration(milliseconds: widget.durationMs.clamp(1, 9999999));
    unawaited(_prepareAudio());
  }

  Future<void> _prepareAudio() async {
    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final playbackUrl = await SupabaseStorageService.instance
          .getVoicePlaybackUrl(
            audioUrl: widget.audioUrl,
            audioStoragePath: widget.audioStoragePath,
          );

      await _player.setUrl(playbackUrl);
      final detectedDuration = _player.duration;
      if (detectedDuration != null && detectedDuration.inMilliseconds > 0) {
        _duration = detectedDuration;
      }

      _positionSub = _player.positionStream.listen((position) {
        if (!mounted) return;
        setState(() => _position = position);
      });

      _stateSub = _player.playerStateStream.listen((state) {
        if (!mounted) return;
        if (state.processingState == ProcessingState.completed) {
          setState(() => _position = Duration.zero);
          unawaited(_player.seek(Duration.zero));
          unawaited(_player.pause());
        } else {
          setState(() {});
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _hasError = true);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  double get _progress {
    final totalMs = _duration.inMilliseconds;
    if (totalMs <= 0) return 0;
    return (_position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  bool get _isPlaying => _player.playing;

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _togglePlayback() async {
    if (_isLoading) return;

    if (_hasError) {
      await _prepareAudio();
      return;
    }

    if (_isPlaying) {
      await _player.pause();
      return;
    }

    await VoicePlaybackCoordinator.instance.registerActive(_player);
    await _player.play();
  }

  Future<void> _seekTo(double fraction) async {
    if (_hasError || _isLoading) return;
    final totalMs = _duration.inMilliseconds;
    if (totalMs <= 0) return;
    final target = Duration(milliseconds: (totalMs * fraction).round());
    await _player.seek(target);
    if (mounted) setState(() => _position = target);
  }

  Future<void> _confirmDelete() async {
    if (widget.onDelete == null) return;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete voice message?'),
        content: const Text('This message will be removed for everyone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (shouldDelete == true) {
      widget.onDelete!();
    }
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _stateSub?.cancel();
    VoicePlaybackCoordinator.instance.unregister(_player);
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isMine = widget.isMine;
    final playedBars = (_waveformHeights.length * _progress).floor();
    final showElapsed = _isPlaying || _progress > 0;

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isMine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onLongPress: isMine && widget.onDelete != null
                ? _confirmDelete
                : null,
            child: Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.72,
                minWidth: 200,
              ),
              decoration: BoxDecoration(
                gradient: isMine
                    ? const LinearGradient(
                        colors: [Color(0xFF5548F5), Color(0xFF6B5FF7)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: isMine ? null : colorScheme.surface,
                border: isMine
                    ? null
                    : Border.all(color: colorScheme.outlineVariant),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(isMine ? 18 : 4),
                  bottomRight: Radius.circular(isMine ? 4 : 18),
                ),
                boxShadow: isMine
                    ? [
                        BoxShadow(
                          color: VoiceMessageBubble.primaryPurple.withValues(
                            alpha: 0.22,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  Material(
                    color: isMine
                        ? Colors.white.withValues(alpha: 0.2)
                        : colorScheme.surfaceContainerHighest,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _togglePlayback,
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: _isLoading
                            ? Padding(
                                padding: const EdgeInsets.all(10),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: isMine
                                      ? Colors.white
                                      : colorScheme.primary,
                                ),
                              )
                            : Icon(
                                _hasError
                                    ? Icons.refresh_rounded
                                    : _isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: isMine
                                    ? Colors.white
                                    : colorScheme.primary,
                                size: 24,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 28,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: List.generate(_waveformHeights.length, (
                              index,
                            ) {
                              final height = 6 + (_waveformHeights[index] * 18);
                              final isPlayed = index <= playedBars;
                              final barColor = isMine
                                  ? (isPlayed
                                        ? Colors.white
                                        : Colors.white.withValues(alpha: 0.35))
                                  : (isPlayed
                                        ? VoiceMessageBubble.primaryPurple
                                        : colorScheme.outlineVariant);
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 1,
                                ),
                                child: Container(
                                  width: 2.5,
                                  height: height,
                                  decoration: BoxDecoration(
                                    color: barColor,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                        const SizedBox(height: 6),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapDown: (details) {
                                if (constraints.maxWidth <= 0) return;
                                final fraction =
                                    (details.localPosition.dx /
                                            constraints.maxWidth)
                                        .clamp(0.0, 1.0);
                                unawaited(_seekTo(fraction));
                              },
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: _hasError ? null : _progress,
                                  minHeight: 3,
                                  backgroundColor: isMine
                                      ? Colors.white.withValues(alpha: 0.25)
                                      : colorScheme.surfaceContainerHighest,
                                  color: isMine
                                      ? Colors.white
                                      : VoiceMessageBubble.primaryPurple,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    showElapsed
                        ? _formatDuration(_position)
                        : _formatDuration(_duration),
                    style: TextStyle(
                      color: isMine
                          ? Colors.white.withValues(alpha: 0.9)
                          : colorScheme.onSurfaceVariant,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.timeLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10, left: 4, right: 4),
              child: Text(
                _hasError
                    ? '${widget.timeLabel} · Tap to retry'
                    : widget.timeLabel,
                style: TextStyle(
                  color: _hasError
                      ? colorScheme.error
                      : colorScheme.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
