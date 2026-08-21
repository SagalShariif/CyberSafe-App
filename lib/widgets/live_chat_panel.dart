import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';

import '../models/app_user.dart';
import '../models/live_chat_message.dart';
import '../services/bullying_service.dart';
import '../services/live_kit_service.dart';
import '../services/user_service.dart';
import '../utils/media_helpers.dart';

/// Soft cap on how many recent comments stay mounted in the card list.
const int kLiveChatCardMessageLimit = 40;

/// In-memory avatar cache for Live comments (URL + base64). One lookup per uid.
class LiveChatAvatarResolver {
  LiveChatAvatarResolver._();

  static final Map<String, ImageProvider?> _cache = <String, ImageProvider?>{};
  static final Set<String> _loading = <String>{};
  static final Set<VoidCallback> _listeners = <VoidCallback>{};

  static void addListener(VoidCallback listener) => _listeners.add(listener);
  static void removeListener(VoidCallback listener) =>
      _listeners.remove(listener);

  static void _notify() {
    for (final listener in List<VoidCallback>.from(_listeners)) {
      listener();
    }
  }

  static ImageProvider? peek(String uid) => _cache[uid];

  static bool has(String uid) => _cache.containsKey(uid);

  /// Prime from an already-loaded [AppUser] (no extra network).
  static void primeFromUser(String uid, AppUser? user) {
    if (uid.isEmpty) return;
    final provider = profileImageProvider(
      profileImageUrl: user?.profileImageUrl,
      profileImageBase64: user?.profileImageBase64,
    );
    _cache[uid] = provider;
    _notify();
  }

  static void primeUrl(String uid, String? url) {
    if (uid.isEmpty) return;
    final trimmed = url?.trim() ?? '';
    if (trimmed.isEmpty) return;
    if (_cache[uid] != null) return;
    _cache[uid] = NetworkImage(trimmed);
    _notify();
  }

  /// Resolve avatar once per uid. Uses [knownUrl] when present; else UserService.
  static Future<void> ensure(String uid, {String? knownUrl}) async {
    if (uid.isEmpty) return;
    final known = knownUrl?.trim() ?? '';
    if (known.isNotEmpty) {
      primeUrl(uid, known);
      return;
    }
    if (_cache.containsKey(uid) || _loading.contains(uid)) return;
    _loading.add(uid);
    try {
      final user = await UserService.getUser(uid);
      _cache[uid] = profileImageProvider(
        profileImageUrl: user?.profileImageUrl,
        profileImageBase64: user?.profileImageBase64,
      );
      _notify();
    } catch (_) {
      _cache.putIfAbsent(uid, () => null);
      _notify();
    } finally {
      _loading.remove(uid);
    }
  }
}

/// Shared floating header chrome for Host and Viewer Live stages.
///
/// Mobile (&lt; [kWideBreakpoint]): two rows — host info, then right-aligned
/// [trailingActions] 8–12px below. Wide: one row (info left, actions right).
class LiveStageHeader extends StatelessWidget {
  /// Matches host/viewer round control diameter for visual balance.
  static const double kCloseSize = 48;

  /// Below this width: stacked header + controls (avoids right overflow).
  static const double kWideBreakpoint = 600;

  final String displayName;
  final ImageProvider? avatar;
  final String initials;
  final int viewerCount;
  final VoidCallback? onClose;
  final VoidCallback? onViewerCountTap;

  /// Host mic/cam/end or Viewer leave — never forced into the info Row on mobile.
  final Widget? trailingActions;

  const LiveStageHeader({
    super.key,
    required this.displayName,
    required this.avatar,
    required this.initials,
    required this.viewerCount,
    this.onClose,
    this.onViewerCountTap,
    this.trailingActions,
  });

  Widget _buildInfoRow({
    required double avatarRadius,
    required double nameSize,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Material(
          color: Colors.black.withValues(alpha: 0.45),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onClose,
            child: SizedBox(
              width: kCloseSize,
              height: kCloseSize,
              child: Icon(
                Icons.close_rounded,
                color: Colors.white.withValues(
                  alpha: onClose == null ? 0.45 : 1,
                ),
                size: 22,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.42),
              borderRadius: BorderRadius.circular(34),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: avatarRadius,
                    backgroundColor: const Color(0xFF334155),
                    backgroundImage: avatar,
                    child: avatar == null
                        ? Text(
                            initials,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: avatarRadius * 0.55,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      displayName,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: nameSize,
                        height: 1.1,
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE11D48),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Text(
                      'LIVE',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                        letterSpacing: 0.5,
                        height: 1.0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  InkWell(
                    onTap: onViewerCountTap,
                    borderRadius: BorderRadius.circular(12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.remove_red_eye_outlined,
                          size: 17,
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$viewerCount',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.95),
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final screenW = MediaQuery.sizeOf(context).width;
        final maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : screenW;
        final narrow = maxW < kWideBreakpoint;

        // Keep large header sizing — fix overflow via layout, not shrinkage.
        final avatarDiameter =
            screenW < 360 ? 54.0 : (screenW < 400 ? 56.0 : 58.0);
        final avatarRadius = avatarDiameter / 2;
        final nameSize = screenW < 360 ? 18.0 : 20.0;

        final info = _buildInfoRow(
          avatarRadius: avatarRadius,
          nameSize: nameSize,
        );
        final actions = trailingActions;

        if (actions == null) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 12, 0),
            child: info,
          );
        }

        // Mobile: header row, then controls below-right (~10px gap).
        if (narrow) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 16, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: actions,
                ),
              ],
            ),
          );
        }

        // Wide: one toolbar row — info left, actions right.
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          ),
        );
      },
    );
  }
}

/// Compact glass Live Chat card (Host + Viewer).
///
/// Grows with message count up to a max height; then only the list scrolls.
/// Send/moderation logic is unchanged.
class LiveChatCard extends StatefulWidget {
  final LiveKitService? liveKit;
  final bool enabled;
  final String senderUid;
  final String senderName;
  final String? senderAvatar;

  /// Session host uid — used only for the HOST badge (not username guessing).
  final String hostId;

  /// Local/system welcome text (viewer join). Never published or moderated.
  final String? systemWelcomeText;

  /// Keyboard inset (px). Shrinks the message list so the card stays above
  /// the keyboard without lifting the entire Live stage.
  final double keyboardInset;

  /// Test-only initial composer warning. Production callers omit this.
  @visibleForTesting
  final String? debugComposerWarning;

  const LiveChatCard({
    super.key,
    required this.liveKit,
    required this.enabled,
    required this.senderUid,
    required this.senderName,
    this.senderAvatar,
    required this.hostId,
    this.systemWelcomeText,
    this.keyboardInset = 0,
    this.debugComposerWarning,
  });

  @override
  State<LiveChatCard> createState() => _LiveChatCardState();
}

class _LiveChatCardState extends State<LiveChatCard> {
  final ScrollController _scrollController = ScrollController();
  VoidCallback? _messagesListener;
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant LiveChatCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveKit != widget.liveKit) {
      _detach(oldWidget.liveKit);
      _attach();
    }
  }

  @override
  void dispose() {
    _detach(widget.liveKit);
    _scrollController.dispose();
    super.dispose();
  }

  void _attach() {
    final lk = widget.liveKit;
    if (lk == null) return;
    _lastCount = lk.chatMessages.value.length;
    _messagesListener = () {
      final next = lk.chatMessages.value.length;
      if (next != _lastCount) {
        _lastCount = next;
        _scrollToNewest();
      }
    };
    lk.chatMessages.addListener(_messagesListener!);
  }

  void _detach(LiveKitService? lk) {
    if (lk != null && _messagesListener != null) {
      lk.chatMessages.removeListener(_messagesListener!);
    }
    _messagesListener = null;
  }

  void _scrollToNewest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final keyboard = widget.keyboardInset;

    // Cap the message list only. The composer (warning + input) keeps its
    // intrinsic height so a bullying warning can expand without overflowing.
    final maxListHeight = keyboard > 0 ? 120.0 : 220.0;

    // Mobile: full available width (parent supplies ~6–10px margins).
    // Web/tablet only: soft max so it does not stretch across huge screens.
    final isWideCanvas = kIsWeb || screen.width >= 700;
    final card = ClipRRect(
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          // Transparent charcoal — no blur / no purple glass.
          color: const Color(0x8C1A1A1A),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
          ),
          // Soft uniform shadow only — no accidental blobs under the input.
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    'Live chat',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: Color(0xFFE11D48),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'LIVE',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: 0,
                  maxHeight: maxListHeight,
                ),
                child: _ChatCardMessageList(
                  liveKit: widget.liveKit,
                  scrollController: _scrollController,
                  hostId: widget.hostId,
                  systemWelcomeText: widget.systemWelcomeText,
                ),
              ),
              const SizedBox(height: 8),
              LiveChatComposer(
                liveKit: widget.liveKit,
                enabled: widget.enabled,
                senderUid: widget.senderUid,
                senderName: widget.senderName,
                senderAvatar: widget.senderAvatar,
                debugWarning: widget.debugComposerWarning,
              ),
            ],
          ),
        ),
      ),
    );

    final constrained = isWideCanvas
        ? Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SizedBox(width: double.infinity, child: card),
            ),
          )
        : SizedBox(width: double.infinity, child: card);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: constrained,
    );
  }
}

class _ChatCardMessageList extends StatelessWidget {
  final LiveKitService? liveKit;
  final ScrollController scrollController;
  final String hostId;
  final String? systemWelcomeText;

  const _ChatCardMessageList({
    required this.liveKit,
    required this.scrollController,
    required this.hostId,
    this.systemWelcomeText,
  });

  @override
  Widget build(BuildContext context) {
    final lk = liveKit;
    final welcome = systemWelcomeText?.trim();
    final hasWelcome = welcome != null && welcome.isNotEmpty;

    if (lk == null) {
      if (hasWelcome) {
        return ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const ClampingScrollPhysics(),
          children: [_SystemWelcomeRow(text: welcome)],
        );
      }
      return const _ChatCardEmpty();
    }

    return ValueListenableBuilder<List<LiveChatMessage>>(
      valueListenable: lk.chatMessages,
      builder: (context, messages, _) {
        final start = messages.length > kLiveChatCardMessageLimit
            ? messages.length - kLiveChatCardMessageLimit
            : 0;
        final visible = messages.sublist(start);

        if (!hasWelcome && visible.isEmpty) {
          return const _ChatCardEmpty();
        }

        // Order: system welcome (if any) → user comments.
        final itemCount = visible.length + (hasWelcome ? 1 : 0);

        return ListView.builder(
          controller: scrollController,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const ClampingScrollPhysics(),
          itemCount: itemCount,
          itemBuilder: (context, index) {
            if (hasWelcome && index == 0) {
              return _SystemWelcomeRow(text: welcome);
            }
            final message = visible[index - (hasWelcome ? 1 : 0)];
            final isHost = hostId.isNotEmpty &&
                message.senderUid.isNotEmpty &&
                message.senderUid == hostId;
            return _CardCommentRow(
              key: ValueKey(message.fingerprint),
              message: message,
              isHost: isHost,
            );
          },
        );
      },
    );
  }
}

class _ChatCardEmpty extends StatelessWidget {
  const _ChatCardEmpty();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        'No comments yet',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.4),
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Local system welcome — not a user message, no avatar, no moderation.
class _SystemWelcomeRow extends StatelessWidget {
  final String text;

  const _SystemWelcomeRow({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 14,
                color: Colors.white.withValues(alpha: 0.55),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.62),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardCommentRow extends StatefulWidget {
  final LiveChatMessage message;
  final bool isHost;

  const _CardCommentRow({
    super.key,
    required this.message,
    this.isHost = false,
  });

  @override
  State<_CardCommentRow> createState() => _CardCommentRowState();
}

class _CardCommentRowState extends State<_CardCommentRow> {
  void _onCacheUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    LiveChatAvatarResolver.addListener(_onCacheUpdate);
    final message = widget.message;
    if (message.senderUid.isNotEmpty) {
      unawaited(
        LiveChatAvatarResolver.ensure(
          message.senderUid,
          knownUrl: message.senderAvatar,
        ),
      );
    }
  }

  @override
  void didUpdateWidget(covariant _CardCommentRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.senderUid != widget.message.senderUid ||
        oldWidget.message.senderAvatar != widget.message.senderAvatar) {
      unawaited(
        LiveChatAvatarResolver.ensure(
          widget.message.senderUid,
          knownUrl: widget.message.senderAvatar,
        ),
      );
    }
  }

  @override
  void dispose() {
    LiveChatAvatarResolver.removeListener(_onCacheUpdate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final initials = userInitials(message.senderName);
    final cached = LiveChatAvatarResolver.peek(message.senderUid);
    final fromPayload = profileImageProvider(
      profileImageUrl: message.senderAvatar,
    );
    final avatar = cached ?? fromPayload;
    final screenW = MediaQuery.sizeOf(context).width;
    // ~40–44px mobile; slightly larger on wide screens.
    final avatarDiameter = screenW >= 480
        ? 44.0
        : screenW >= 360
            ? 42.0
            : 40.0;
    final avatarRadius = avatarDiameter / 2;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: avatarRadius,
            backgroundColor: const Color(0xFF3A3A3A),
            backgroundImage: avatar,
            child: avatar == null
                ? Text(
                    initials,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: avatarRadius * 0.55,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        message.senderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          height: 1.15,
                        ),
                      ),
                    ),
                    if (widget.isHost) ...[
                      const SizedBox(width: 6),
                      const _HostBadge(),
                    ],
                  ],
                ),
                Text(
                  message.text,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.94),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HostBadge extends StatelessWidget {
  const _HostBadge();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFFE11D48),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          'HOST',
          style: TextStyle(
            color: Colors.white,
            fontSize: 9,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            height: 1.1,
          ),
        ),
      ),
    );
  }
}

/// Bottom pill composer. Same moderation → publish gate as before.
class LiveChatComposer extends StatefulWidget {
  final LiveKitService? liveKit;
  final bool enabled;
  final String senderUid;
  final String senderName;
  final String? senderAvatar;

  /// Test-only initial warning. Production callers omit this.
  @visibleForTesting
  final String? debugWarning;

  const LiveChatComposer({
    super.key,
    required this.liveKit,
    required this.enabled,
    required this.senderUid,
    required this.senderName,
    this.senderAvatar,
    this.debugWarning,
  });

  @override
  State<LiveChatComposer> createState() => _LiveChatComposerState();
}

class _LiveChatComposerState extends State<LiveChatComposer> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _sending = false;
  String? _warning;

  @override
  void initState() {
    super.initState();
    _warning = widget.debugWarning;
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _onSend() async {
    if (_sending) return;
    final lk = widget.liveKit;
    if (lk == null || !widget.enabled) return;

    final text = _controller.text.trim();
    if (text.isEmpty) return;
    if (widget.senderUid.trim().isEmpty) return;

    setState(() {
      _sending = true;
      _warning = null;
    });

    try {
      final result = await BullyingService.predictLiveChat(text);
      if (!mounted) return;

      final allowed = result['allowed'] == true;
      final aiUnavailable = result['aiUnavailable'] == true;

      if (aiUnavailable || !allowed) {
        setState(() {
          _sending = false;
          _warning = aiUnavailable
              ? 'Chat check unavailable. Please try again.'
              : 'This message may contain bullying. Please edit it before sending.';
        });
        _focusNode.requestFocus();
        return;
      }

      final published = await lk.publishChatMessage(
        senderUid: widget.senderUid,
        senderName: widget.senderName,
        senderAvatar: widget.senderAvatar,
        text: text,
      );
      if (!mounted) return;

      if (!published) {
        setState(() {
          _sending = false;
          _warning = 'Could not send. Check your connection and try again.';
        });
        return;
      }

      _controller.clear();
      setState(() {
        _sending = false;
        _warning = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _warning =
            'This message may contain bullying. Please edit it before sending.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lk = widget.liveKit;
    final canSend = widget.enabled && !_sending && lk != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: _warning == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _InlineWarning(text: _warning!),
                ),
        ),
        _CommentInputPill(
          controller: _controller,
          focusNode: _focusNode,
          enabled: canSend,
          sending: _sending,
          onSend: () => unawaited(_onSend()),
        ),
      ],
    );
  }
}

class _InlineWarning extends StatelessWidget {
  final String text;

  const _InlineWarning({required this.text});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF7F1D1D).withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFFFDA4AF).withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Text(
          text,
          softWrap: true,
          style: const TextStyle(
            color: Color(0xFFFECDD3),
            fontSize: 11,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

/// Compact ~48–52px charcoal glass comment field + circular send.
class _CommentInputPill extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool sending;
  final VoidCallback onSend;

  const _CommentInputPill({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.sending,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    // Force transparent fill so theme cannot paint a bright white field.
    final transparentInputTheme = Theme.of(context).copyWith(
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Colors.transparent,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );

    // Clip hard so Material ink/elevation cannot paint a purple teardrop
    // outside the pill (bottom-left artifact under the input).
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        height: 48,
        child: DecoratedBox(
          decoration: BoxDecoration(
            // Transparent charcoal — not white.
            color: const Color(0x99222222),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Theme(
                  data: transparentInputTheme,
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    enabled: enabled || sending,
                    readOnly: sending,
                    maxLines: 1,
                    textInputAction: TextInputAction.send,
                    onSubmitted: enabled ? (_) => onSend() : null,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.2,
                    ),
                    cursorColor: Colors.white,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.transparent,
                      hintText: 'Type comment here...',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.45),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Material(
                  color: enabled
                      ? const Color(0xFF7C3AED)
                      : Colors.white.withValues(alpha: 0.14),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    splashColor: Colors.white24,
                    highlightColor: Colors.white10,
                    onTap: enabled ? onSend : null,
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 150),
                          child: sending
                              ? const SizedBox(
                                  key: ValueKey('loading'),
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  Icons.send_rounded,
                                  key: const ValueKey('send'),
                                  size: 17,
                                  color: Colors.white.withValues(
                                    alpha: enabled ? 1 : 0.45,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
