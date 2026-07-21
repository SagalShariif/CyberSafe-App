import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../utils/local_file_helper.dart';

/// In-chat voice recorder with real microphone capture.
class VoiceRecordingBar extends StatefulWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final VoidCallback onCancel;
  final void Function(String filePath, Duration duration) onSend;
  final ValueChanged<String>? onError;

  const VoiceRecordingBar({
    super.key,
    required this.onCancel,
    required this.onSend,
    this.onError,
  });

  @override
  State<VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<VoiceRecordingBar>
    with TickerProviderStateMixin {
  final AudioRecorder _recorder = AudioRecorder();

  Duration _elapsed = Duration.zero;
  Timer? _timer;
  String? _recordingPath;
  bool _isStopping = false;
  bool _recorderDisposed = false;
  bool _sentSuccessfully = false;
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
    unawaited(_beginRecording());
  }

  Future<void> _beginRecording() async {
    try {
      if (!await _recorder.hasPermission()) {
        widget.onError?.call('Microphone permission is required to record.');
        widget.onCancel();
        return;
      }

      final path = await _nextRecordingPath();
      _recordingPath = path;

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
        ),
        path: path,
      );

      _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted) return;
        setState(() {
          _elapsed += const Duration(milliseconds: 200);
        });
      });
    } catch (e) {
      widget.onError?.call('Could not start recording. Please try again.');
      widget.onCancel();
    }
  }

  Future<String> _nextRecordingPath() async {
    final fileName = 'voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    if (kIsWeb) {
      return fileName;
    }
    final dir = await getTemporaryDirectory();
    return '${dir.path}/$fileName';
  }

  Future<void> _disposeRecorder({bool deleteFile = false}) async {
    if (_recorderDisposed) return;
    _recorderDisposed = true;

    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}

    if (deleteFile && _recordingPath != null) {
      await deleteLocalFile(_recordingPath!);
    }

    await _recorder.dispose();
  }

  Future<void> _cancelRecording() async {
    if (_isStopping) return;
    _isStopping = true;
    _timer?.cancel();

    await _disposeRecorder(deleteFile: true);
    if (mounted) widget.onCancel();
  }

  Future<void> _finishRecording() async {
    if (_isStopping) return;
    _isStopping = true;
    _timer?.cancel();

    String? path;
    try {
      path = await _recorder.stop();
    } catch (e) {
      await _disposeRecorder(deleteFile: true);
      widget.onError?.call('Could not finish recording.');
      widget.onCancel();
      return;
    }

    _recorderDisposed = true;
    await _recorder.dispose();

    final filePath = path ?? _recordingPath;
    final duration = _elapsed;

    if (filePath == null || duration.inMilliseconds <= 0) {
      if (filePath != null) {
        await deleteLocalFile(filePath);
      }
      widget.onError?.call('Recording was too short to send.');
      widget.onCancel();
      return;
    }

    widget.onSend(filePath, duration);
    _sentSuccessfully = true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    _waveController.dispose();
    if (!_recorderDisposed) {
      unawaited(_disposeRecorder(deleteFile: !_sentSuccessfully));
    }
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
              onPressed: _isStopping ? null : _cancelRecording,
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
                onTap: _isStopping ? null : _finishRecording,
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
