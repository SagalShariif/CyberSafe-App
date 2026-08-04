import 'package:flutter/material.dart';

/// Translucent bottom control dock shared by host and viewer stages.
class LiveControlDock extends StatelessWidget {
  final List<Widget> children;
  final MainAxisAlignment alignment;
  final EdgeInsetsGeometry padding;
  final bool shrinkWrap;

  const LiveControlDock({
    super.key,
    required this.children,
    this.alignment = MainAxisAlignment.spaceBetween,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    this.shrinkWrap = false,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisAlignment: alignment,
          mainAxisSize: shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
          children: children,
        ),
      ),
    );
  }
}

/// Circular mic / camera style control with light press scale.
class LiveCircularControlButton extends StatefulWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool emphasized;

  const LiveCircularControlButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.emphasized = false,
  });

  @override
  State<LiveCircularControlButton> createState() =>
      _LiveCircularControlButtonState();
}

class _LiveCircularControlButtonState extends State<LiveCircularControlButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return Tooltip(
      message: widget.tooltip,
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
        child: Material(
          color: widget.emphasized
              ? const Color(0xFFDC2626).withValues(alpha: 0.9)
              : Colors.white.withValues(alpha: enabled ? 0.14 : 0.08),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onPressed,
            onHighlightChanged: (v) {
              if (_pressed == v) return;
              setState(() => _pressed = v);
            },
            child: SizedBox(
              width: 46,
              height: 46,
              child: Icon(
                widget.icon,
                color: Colors.white.withValues(alpha: enabled ? 1 : 0.45),
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact End Live / Leave Live action inside the dock.
class LiveDockActionButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool destructive;
  final Color? backgroundColor;

  const LiveDockActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.destructive = false,
    this.backgroundColor,
  });

  @override
  State<LiveDockActionButton> createState() => _LiveDockActionButtonState();
}

class _LiveDockActionButtonState extends State<LiveDockActionButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.backgroundColor ??
        (widget.destructive
            ? const Color(0xFFDC2626)
            : Colors.white.withValues(alpha: 0.14));
    final enabled = widget.onPressed != null;

    return AnimatedScale(
      scale: _pressed ? 0.96 : 1.0,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeOut,
      child: Material(
        color: enabled ? bg : bg.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onPressed,
          onHighlightChanged: (v) {
            if (_pressed == v) return;
            setState(() => _pressed = v);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.icon != null ? 14 : 16,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.icon != null) ...[
                    Icon(
                      widget.icon,
                      size: 18,
                      color: Colors.white.withValues(alpha: enabled ? 1 : 0.5),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: enabled ? 1 : 0.5),
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
