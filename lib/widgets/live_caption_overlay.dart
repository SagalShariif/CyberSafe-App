import 'package:flutter/material.dart';

/// Bottom-of-video caption chip for LiveKit ASR (`cybersafe.asr`).
class LiveCaptionOverlay extends StatelessWidget {
  final String text;

  const LiveCaptionOverlay({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.66),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                trimmed,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Listens to [LiveKitService.captionText] and paints [LiveCaptionOverlay].
class LiveCaptionLayer extends StatelessWidget {
  final ValueNotifier<String>? captionListenable;
  final EdgeInsetsGeometry padding;

  const LiveCaptionLayer({
    super.key,
    required this.captionListenable,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 20),
  });

  @override
  Widget build(BuildContext context) {
    final listenable = captionListenable;
    if (listenable == null) return const SizedBox.shrink();

    return ValueListenableBuilder<String>(
      valueListenable: listenable,
      builder: (context, value, _) {
        if (value.trim().isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: padding,
          child: LiveCaptionOverlay(text: value),
        );
      },
    );
  }
}
