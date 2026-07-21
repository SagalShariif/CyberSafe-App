import 'dart:ui';

import 'package:flutter/material.dart';

class BlurredCommentText extends StatefulWidget {
  final String text;
  final bool isBullying;

  const BlurredCommentText({
    super.key,
    required this.text,
    this.isBullying = false,
  });

  @override
  State<BlurredCommentText> createState() => _BlurredCommentTextState();
}

class _BlurredCommentTextState extends State<BlurredCommentText> {
  bool _revealed = false;
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _reveal() {
    setState(() => _revealed = true);
    _focusNode.requestFocus();
  }

  void _blur() {
    if (!_revealed) return;
    setState(() => _revealed = false);
  }

  Widget _buildContent() {
    if (_revealed) {
      return Focus(
        focusNode: _focusNode,
        onFocusChange: (hasFocus) {
          if (!hasFocus) _blur();
        },
        child: TapRegion(
          onTapOutside: (_) => _blur(),
          child: Text(widget.text),
        ),
      );
    }

    return _buildBlurred();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isBullying) {
      return Text(widget.text);
    }

    return _buildContent();
  }

  Widget _buildBlurred() {
    return GestureDetector(
      onTap: _reveal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
            child: Text(widget.text),
          ),
          const SizedBox(height: 4),
          const Text(
            "Potentially harmful comment – Tap to reveal.",
            style: TextStyle(
              color: Colors.orange,
              fontSize: 12,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}
