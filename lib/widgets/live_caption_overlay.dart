import 'package:flutter/material.dart';

/// Bottom-of-video caption chip for LiveKit ASR (`cybersafe.asr`).
///
/// Appearance/placement only — does not change caption/moderation behavior.
class LiveCaptionOverlay extends StatelessWidget {
  final String text;

  const LiveCaptionOverlay({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: Align(
        alignment: Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                trimmed,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.1,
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
    this.padding = EdgeInsets.zero,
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
