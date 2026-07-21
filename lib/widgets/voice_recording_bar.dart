import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// Mock voice recording UI for private chat demo.
///
/// TODO: Replace with real microphone capture (record package / platform channels).
/// TODO: Persist recording to local file before upload.
/// TODO: Upload audio file to Supabase Storage.
class VoiceRecordingBar extends StatefulWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final VoidCallback onCancel;
  final VoidCallback onSend;
  final ValueChanged<Duration>? onDurationChanged;

  const VoiceRecordingBar({
    super.key,
    required this.onCancel,
    required this.onSend,
    this.onDurationChanged,
  });

  @override
  State<VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<VoiceRecordingBar>
    with TickerProviderStateMixin {
  Duration _elapsed = Duration.zero;
  Timer? _timer;
  late final AnimationController _pulseController;
  late final AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat();
    _startTimer();
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _elapsed += const Duration(seconds: 1);
      });
      widget.onDurationChanged?.call(_elapsed);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    _waveController.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Expanded(
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            FadeTransition(
              opacity: Tween<double>(begin: 0.45, end: 1).animate(
                CurvedAnimation(
                  parent: _pulseController,
                  curve: Curves.easeInOut,
                ),
              ),
              child: Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(
                  color: Color(0xFFEF4444),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _formatDuration(_elapsed),
              style: TextStyle(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
                fontSize: 14,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedBuilder(
                animation: _waveController,
                builder: (context, _) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: List.generate(16, (index) {
                      final phase =
                          (_waveController.value * 2 * pi) + (index * 0.55);
                      final height = 6 + (sin(phase).abs() * 14);
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          width: 3,
                          height: height,
                          decoration: BoxDecoration(
                            color: VoiceRecordingBar.primaryPurple.withValues(
                              alpha: 0.55 + (sin(phase).abs() * 0.35),
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
            IconButton(
              onPressed: widget.onCancel,
              icon: Icon(
                Icons.delete_outline_rounded,
                color: colorScheme.onSurfaceVariant,
                size: 22,
              ),
              tooltip: 'Cancel recording',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            const SizedBox(width: 4),
            Material(
              color: VoiceRecordingBar.primaryPurple,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                onTap: widget.onSend,
                borderRadius: BorderRadius.circular(20),
                child: const SizedBox(
                  width: 36,
                  height: 36,
                  child: Icon(
                    Icons.send_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
