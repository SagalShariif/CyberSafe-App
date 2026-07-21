import 'package:flutter/material.dart';

class SidebarItem extends StatefulWidget {
  final IconData icon;
  final String title;
  final String route;
  final String activeRoute;
  final VoidCallback? onTap;
  final bool inDrawer;
  final int? badgeCount;

  const SidebarItem({
    super.key,
    required this.icon,
    required this.title,
    required this.route,
    required this.activeRoute,
    this.onTap,
    this.inDrawer = false,
    this.badgeCount,
  });

  @override
  State<SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<SidebarItem> {
  bool isHovering = false;

  @override
  Widget build(BuildContext context) {
    final bool isActive = widget.route == widget.activeRoute;

    return MouseRegion(
      onEnter: (_) => setState(() => isHovering = true),
      onExit: (_) => setState(() => isHovering = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        decoration: BoxDecoration(
          color: isActive
              ? const Color(0xFF5548F5)
              : isHovering
              ? const Color(0xFF1E293B)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: ListTile(
          onTap:
              widget.onTap ??
              () {
                if (widget.inDrawer) {
                  Navigator.pop(context);
                }
                Navigator.pushReplacementNamed(context, widget.route);
              },
          leading: Icon(widget.icon, color: Colors.white),
          title: Text(
            widget.title,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          trailing: widget.badgeCount != null && widget.badgeCount! > 0
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.redAccent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    widget.badgeCount! > 99 ? "99+" : "${widget.badgeCount}",
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}
