import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../utils/media_helpers.dart';

export '../utils/media_helpers.dart'
    show isVideoPost, postMediaType, postVideoUrl;

class FeedVideoPlayer extends StatefulWidget {
  final String videoUrl;
  final String? mediaType;

  const FeedVideoPlayer({super.key, required this.videoUrl, this.mediaType});

  @override
  State<FeedVideoPlayer> createState() => _FeedVideoPlayerState();
}

class _FeedVideoPlayerState extends State<FeedVideoPlayer> {
  VideoPlayerController? _controller;
  bool _isInitializing = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    debugPrint('Video URL: ${widget.videoUrl}');
    debugPrint('Media type: ${widget.mediaType ?? 'video'}');
    debugPrint('Full video URL for manual verification: ${widget.videoUrl}');
    _initializePlayer();
  }

  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    controller.removeListener(_onControllerUpdate);
    await controller.dispose();
  }

  Future<void> _initializePlayer() async {
    if (!isValidRemoteVideoUrl(widget.videoUrl)) {
      debugPrint(
        'Video URL rejected (not a valid Supabase HTTPS URL): ${widget.videoUrl}',
      );
      if (!mounted) return;
      setState(() {
        _error = 'Unable to load video';
        _isInitializing = false;
      });
      return;
    }

    if (mounted) {
      setState(() {
        _isInitializing = true;
        _error = null;
      });
    }

    await _disposeController();

    try {
      final uri = Uri.parse(widget.videoUrl);
      _controller = VideoPlayerController.networkUrl(uri);
      await _controller!.initialize().timeout(const Duration(seconds: 15));

      if (_controller!.value.hasError) {
        debugPrint(
          'Video player error: ${_controller!.value.errorDescription}',
        );
        throw Exception(
          _controller!.value.errorDescription ?? 'Video player error',
        );
      }

      _controller!.addListener(_onControllerUpdate);
      if (!mounted) {
        await _disposeController();
        return;
      }
      setState(() {
        _isInitializing = false;
      });
    } catch (error, stackTrace) {
      debugPrint('Video initialization failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      await _disposeController();
      if (!mounted) return;
      setState(() {
        _error = 'Unable to load video';
        _isInitializing = false;
      });
    }
  }

  void _onControllerUpdate() {
    if (!mounted) return;

    final controller = _controller;
    if (controller != null && controller.value.hasError) {
      debugPrint('Video player error: ${controller.value.errorDescription}');
      setState(() {
        _error = 'Unable to load video';
        _isInitializing = false;
      });
      return;
    }

    setState(() {});
  }

  void _retry() {
    _initializePlayer();
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  void _togglePlayPause() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  Widget _loadingPlaceholder() {
    return Container(
      width: double.infinity,
      height: 200,
      color: const Color(0xFF1E293B),
      alignment: Alignment.center,
      child: const CircularProgressIndicator(color: Colors.white70),
    );
  }

  Widget _errorPlaceholder() {
    return Container(
      width: double.infinity,
      height: 200,
      color: const Color(0xFF1E293B),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.white70, size: 40),
          const SizedBox(height: 8),
          Text(
            _error ?? 'Unable to load video',
            style: const TextStyle(color: Colors.white70, fontSize: 14),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.refresh, color: Colors.white70, size: 18),
            label: const Text(
              'Retry',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isInitializing) {
      return _loadingPlaceholder();
    }

    if (_error != null ||
        _controller == null ||
        !_controller!.value.isInitialized) {
      return _errorPlaceholder();
    }

    final controller = _controller!;
    final isPlaying = controller.value.isPlaying;
    final position = controller.value.position;
    final duration = controller.value.duration;
    final aspectRatio = controller.value.aspectRatio > 0
        ? controller.value.aspectRatio
        : 16 / 9;
    final progress = duration.inMilliseconds > 0
        ? position.inMilliseconds / duration.inMilliseconds
        : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: _togglePlayPause,
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: Stack(
              alignment: Alignment.center,
              fit: StackFit.expand,
              children: [
                VideoPlayer(controller),
                if (!isPlaying)
                  Container(
                    color: Colors.black26,
                    child: const Icon(
                      Icons.play_circle_outline,
                      size: 64,
                      color: Colors.white,
                    ),
                  ),
              ],
            ),
          ),
        ),
        Container(
          width: double.infinity,
          color: const Color(0xFF1E293B),
          padding: const EdgeInsets.fromLTRB(8, 4, 12, 8),
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                  size: 22,
                ),
                onPressed: _togglePlayPause,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12,
                    ),
                  ),
                  child: Slider(
                    value: progress.clamp(0.0, 1.0),
                    activeColor: Colors.white,
                    inactiveColor: Colors.white24,
                    onChanged: (value) {
                      final targetMs = (value * duration.inMilliseconds)
                          .round();
                      controller.seekTo(Duration(milliseconds: targetMs));
                    },
                  ),
                ),
              ),
              Text(
                _formatDuration(position),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
