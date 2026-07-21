import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// Demo voice message bubble with simulated playback.
///
/// TODO: Add Firestore message schema field for voice (audioUrl, durationMs).
/// TODO: Stream real audio from Supabase Storage URL via just_audio / audioplayers.
/// TODO: Run Somali ASR on uploaded audio for transcription.
/// TODO: Pipe transcript through bullying detection before delivery.
class VoiceMessageBubble extends StatefulWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final bool isMine;
  final int durationSeconds;
  final String timeLabel;

  const VoiceMessageBubble({
    super.key,
    required this.isMine,
    required this.durationSeconds,
    required this.timeLabel,
  });

  @override
  State<VoiceMessageBubble> createState() => _VoiceMessageBubbleState();
}

class _VoiceMessageBubbleState extends State<VoiceMessageBubble> {
  bool _isPlaying = false;
  double _progress = 0;
  Timer? _playbackTimer;

  late final List<double> _waveformHeights;

  @override
  void initState() {
    super.initState();
    final random = Random(widget.durationSeconds * 7);
    _waveformHeights = List.generate(
      28,
      (_) => 0.25 + random.nextDouble() * 0.75,
    );
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    super.dispose();
  }

  String _formatDuration(int totalSeconds) {
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  String _formatElapsed(int totalSeconds, double progress) {
    final elapsed = (totalSeconds * progress).round();
    final minutes = (elapsed ~/ 60).toString().padLeft(2, '0');
    final seconds = (elapsed % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  void _togglePlayback() {
    if (_isPlaying) {
      _stopPlayback();
      return;
    }

    setState(() => _isPlaying = true);
    const tickMs = 100;
    _playbackTimer = Timer.periodic(const Duration(milliseconds: tickMs), (_) {
      if (!mounted) return;
      final increment =
          tickMs / (widget.durationSeconds * 1000).clamp(1, double.infinity);
      final next = _progress + increment;
      if (next >= 1) {
        setState(() {
          _progress = 0;
          _isPlaying = false;
        });
        _playbackTimer?.cancel();
        return;
      }
      setState(() => _progress = next);
    });
  }

  void _stopPlayback() {
    _playbackTimer?.cancel();
    setState(() => _isPlaying = false);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isMine = widget.isMine;
    final playedBars = (_waveformHeights.length * _progress).floor();

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isMine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Container(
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
                      child: Icon(
                        _isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: isMine ? Colors.white : colorScheme.primary,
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
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: _progress,
                          minHeight: 3,
                          backgroundColor: isMine
                              ? Colors.white.withValues(alpha: 0.25)
                              : colorScheme.surfaceContainerHighest,
                          color: isMine
                              ? Colors.white
                              : VoiceMessageBubble.primaryPurple,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _isPlaying || _progress > 0
                      ? _formatElapsed(widget.durationSeconds, _progress)
                      : _formatDuration(widget.durationSeconds),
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
          if (widget.timeLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10, left: 4, right: 4),
              child: Text(
                widget.timeLabel,
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
