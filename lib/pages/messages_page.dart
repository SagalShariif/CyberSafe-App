import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/conversation_model.dart';
import '../models/message_model.dart';
import '../models/call_model.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/friend_request_service.dart';
import '../services/user_service.dart';
import '../services/bullying_service.dart';
import '../services/media_moderation_service.dart';
import '../utils/firestore_debug.dart';
import '../utils/local_file_helper.dart';
import '../utils/media_helpers.dart';
import '../widgets/bullying_rewrite_sheet.dart';
import '../widgets/conversation_tile.dart';
import '../widgets/message_bubble.dart';
import '../widgets/responsive_app_shell.dart';
import '../widgets/shared_post_message_bubble.dart';
import '../widgets/voice_message_bubble.dart';
import '../widgets/voice_recording_bar.dart';
import 'outgoing_call_page.dart';
import 'profile_page.dart';

const _primaryPurple = Color(0xFF5548F5);

String formatConversationTime(DateTime? dateTime) {
  if (dateTime == null) return '';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final messageDay = DateTime(dateTime.year, dateTime.month, dateTime.day);

  if (messageDay == today) {
    return '${dateTime.hour}:${dateTime.minute.toString().padLeft(2, '0')}';
  }
  if (messageDay == today.subtract(const Duration(days: 1))) {
    return 'Yesterday';
  }
  return '${dateTime.month}/${dateTime.day}/${dateTime.year}';
}

String formatMessageTime(DateTime? dateTime) {
  if (dateTime == null) return '';
  return '${dateTime.hour}:${dateTime.minute.toString().padLeft(2, '0')}';
}

class _PendingMessage {
  final String tempId;
  final String text;
  final DateTime createdAt;
  final bool failed;

  const _PendingMessage({
    required this.tempId,
    required this.text,
    required this.createdAt,
    this.failed = false,
  });

  _PendingMessage copyWith({bool? failed}) {
    return _PendingMessage(
      tempId: tempId,
      text: text,
      createdAt: createdAt,
      failed: failed ?? this.failed,
    );
  }
}

class _SelectedConversation {
  final String? chatId;
  final String otherUserId;
  final String otherUserName;

  const _SelectedConversation({
    this.chatId,
    required this.otherUserId,
    required this.otherUserName,
  });
}

class _MessageListEntry {
  final String otherUserId;
  final String displayName;
  final String? chatId;
  final String lastMessagePreview;
  final DateTime? lastMessageAt;
  final int unreadCount;
  final bool hasConversation;
  final bool lastMessageIsBullying;

  const _MessageListEntry({
    required this.otherUserId,
    required this.displayName,
    required this.chatId,
    required this.lastMessagePreview,
    required this.lastMessageAt,
    required this.unreadCount,
    required this.hasConversation,
    this.lastMessageIsBullying = false,
  });
}

List<_MessageListEntry> _mergeMessageContacts({
  required String currentUserId,
  required List<QueryDocumentSnapshot<Map<String, dynamic>>> conversations,
  required List<QueryDocumentSnapshot<Map<String, dynamic>>> friendships,
}) {
  final byUid = <String, _MessageListEntry>{};

  for (final doc in conversations) {
    final conversation = ConversationModel.fromFirestore(doc);
    final otherUserId = conversation.otherParticipantId(currentUserId);
    if (otherUserId.isEmpty) continue;

    byUid[otherUserId] = _MessageListEntry(
      otherUserId: otherUserId,
      displayName: conversation.participantNames[otherUserId] ?? 'User',
      chatId: doc.id,
      lastMessagePreview: conversation.lastMessage,
      lastMessageAt: conversation.lastMessageAt,
      unreadCount: conversation.unreadFor(currentUserId),
      hasConversation: true,
      lastMessageIsBullying: conversation.lastMessageIsBullying,
    );
  }

  for (final doc in friendships) {
    final data = doc.data();
    final userIds = (data['userIds'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .where((id) => id.isNotEmpty)
        .toList();
    final otherUserId = userIds.firstWhere(
      (id) => id != currentUserId,
      orElse: () => '',
    );
    if (otherUserId.isEmpty) continue;
    if (byUid.containsKey(otherUserId)) continue;

    byUid[otherUserId] = _MessageListEntry(
      otherUserId: otherUserId,
      displayName: 'User',
      chatId: null,
      lastMessagePreview: '',
      lastMessageAt: null,
      unreadCount: 0,
      hasConversation: false,
    );
  }

  final withConversations = byUid.values
      .where((e) => e.hasConversation)
      .toList()
    ..sort((a, b) {
      final aTime = a.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.lastMessageAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });

  final friendsOnly = byUid.values.where((e) => !e.hasConversation).toList()
    ..sort(
      (a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );

  return [...withConversations, ...friendsOnly];
}

class MessagesPage extends StatefulWidget {
  const MessagesPage({super.key});

  @override
  State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  Stream<QuerySnapshot<Map<String, dynamic>>>? _conversationsStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _friendshipsStream;
  Timer? _loadingTimer;
  bool _timedOut = false;
  String _searchQuery = '';
  _SelectedConversation? _selectedConversation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reloadConversations();
    });
  }

  @override
  void dispose() {
    _loadingTimer?.cancel();
    super.dispose();
  }

  void _reloadConversations() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    debugPrint('MessagesPage: initial reload started');
    ChatService.resetConversationsStream(user.uid);

    _loadingTimer?.cancel();
    setState(() {
      _conversationsStream = ChatService.conversationsStream(user.uid);
      _friendshipsStream = FriendRequestService.friendshipsStream(user.uid);
      _timedOut = false;
    });

    _startLoadingTimer();
  }

  void _startLoadingTimer() {
    _loadingTimer = Timer(const Duration(seconds: 15), () {
      if (mounted) {
        setState(() {
          _timedOut = true;
        });
      }
    });
  }

  void _onConversationsDataReceived() {
    _loadingTimer?.cancel();
    _loadingTimer = null;
    if (_timedOut && mounted) {
      setState(() => _timedOut = false);
    }
  }

  void _selectConversation({
    String? chatId,
    required String otherUserId,
    required String otherUserName,
  }) {
    setState(() {
      _selectedConversation = _SelectedConversation(
        chatId: chatId,
        otherUserId: otherUserId,
        otherUserName: otherUserName,
      );
    });
  }

  void _openMobileChat({
    String? chatId,
    required String otherUserId,
    required String otherUserName,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatPage(
          chatId: chatId,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushReplacementNamed(context, '/login');
        }
      });
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _primaryPurple)),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide =
            constraints.maxWidth >= ResponsiveAppShell.desktopBreakpoint;

        if (isWide) {
          return ResponsiveAppShell(
            activeRoute: '/messages',
            title: 'Messages',
            backgroundColor: const Color(0xFFFAFAFA),
            child: Row(
              children: [
                SizedBox(
                  width: 360,
                  child: _ConversationsPanel(
                    conversationsStream: _conversationsStream,
                    friendshipsStream: _friendshipsStream,
                    timedOut: _timedOut,
                    currentUserId: user.uid,
                    searchQuery: _searchQuery,
                    selectedOtherUserId: _selectedConversation?.otherUserId,
                    onSearchChanged: (value) =>
                        setState(() => _searchQuery = value),
                    onRetry: _reloadConversations,
                    onDataReceived: _onConversationsDataReceived,
                    onSelect: _selectConversation,
                  ),
                ),
                const VerticalDivider(width: 1, color: Color(0xFFE2E8F0)),
                Expanded(
                  child: _selectedConversation == null
                      ? const _EmptyChatPlaceholder()
                      : ChatPanel(
                          key: ValueKey(_selectedConversation!.otherUserId),
                          chatId: _selectedConversation!.chatId,
                          otherUserId: _selectedConversation!.otherUserId,
                          otherUserName: _selectedConversation!.otherUserName,
                          embedded: true,
                        ),
                ),
              ],
            ),
          );
        }

        return ResponsiveAppShell(
          activeRoute: '/messages',
          title: 'Messages',
          backgroundColor: const Color(0xFFFAFAFA),
          child: _ConversationsPanel(
            conversationsStream: _conversationsStream,
            friendshipsStream: _friendshipsStream,
            timedOut: _timedOut,
            currentUserId: user.uid,
            searchQuery: _searchQuery,
            selectedOtherUserId: null,
            onSearchChanged: (value) => setState(() => _searchQuery = value),
            onRetry: _reloadConversations,
            onDataReceived: _onConversationsDataReceived,
            onSelect:
                ({
                  chatId,
                  required otherUserId,
                  required otherUserName,
                }) {
                  _openMobileChat(
                    chatId: chatId,
                    otherUserId: otherUserId,
                    otherUserName: otherUserName,
                  );
                },
          ),
        );
      },
    );
  }
}

class _ConversationsPanel extends StatelessWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>>? conversationsStream;
  final Stream<QuerySnapshot<Map<String, dynamic>>>? friendshipsStream;
  final bool timedOut;
  final String currentUserId;
  final String searchQuery;
  final String? selectedOtherUserId;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onRetry;
  final VoidCallback onDataReceived;
  final void Function({
    String? chatId,
    required String otherUserId,
    required String otherUserName,
  })
  onSelect;

  const _ConversationsPanel({
    required this.conversationsStream,
    required this.friendshipsStream,
    required this.timedOut,
    required this.currentUserId,
    required this.searchQuery,
    required this.selectedOtherUserId,
    required this.onSearchChanged,
    required this.onRetry,
    required this.onDataReceived,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ColoredBox(
      color: colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Messages',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  onChanged: onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Search conversations...',
                    prefixIcon: Icon(
                      Icons.search,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    filled: true,
                    fillColor: colorScheme.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(
                        color: _primaryPurple,
                        width: 1.5,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: theme.dividerColor),
          Expanded(
            child: conversationsStream == null || friendshipsStream == null
                ? const Center(
                    child: CircularProgressIndicator(color: _primaryPurple),
                  )
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: conversationsStream,
                    builder: (context, convSnap) {
                      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: friendshipsStream,
                        builder: (context, friendSnap) {
                          debugPrint(
                            'Messages StreamBuilder: conv=${convSnap.connectionState} '
                            'friends=${friendSnap.connectionState}',
                          );

                          if ((convSnap.hasData ||
                                  (convSnap.connectionState ==
                                          ConnectionState.active &&
                                      convSnap.data != null)) &&
                              (friendSnap.hasData ||
                                  (friendSnap.connectionState ==
                                          ConnectionState.active &&
                                      friendSnap.data != null))) {
                            onDataReceived();
                          }

                          if (convSnap.hasError) {
                            final error = convSnap.error!;
                            debugPrint('Conversations error: $error');
                            debugPrintStack(stackTrace: convSnap.stackTrace);
                            return _MessagesStatusView(
                              icon: Icons.error_outline,
                              message: formatConversationsErrorForUi(error),
                              showRetry: true,
                              onRetry: onRetry,
                            );
                          }

                          if (friendSnap.hasError) {
                            final error = friendSnap.error!;
                            debugPrint('Friendships list error: $error');
                            return _MessagesStatusView(
                              icon: Icons.error_outline,
                              message: formatFirestoreErrorForUi(error),
                              showRetry: true,
                              onRetry: onRetry,
                            );
                          }

                          final waitingForFirstSnapshot =
                              (convSnap.connectionState ==
                                      ConnectionState.waiting &&
                                  !convSnap.hasData) ||
                              (friendSnap.connectionState ==
                                      ConnectionState.waiting &&
                                  !friendSnap.hasData);

                          if (waitingForFirstSnapshot && timedOut) {
                            return _MessagesStatusView(
                              icon: Icons.hourglass_empty,
                              message:
                                  'Loading conversations is taking longer than expected. Please try again.',
                              showRetry: true,
                              onRetry: onRetry,
                            );
                          }

                          if (waitingForFirstSnapshot) {
                            return const Center(
                              child: CircularProgressIndicator(
                                color: _primaryPurple,
                              ),
                            );
                          }

                          final entries = _filterEntries(
                            _mergeMessageContacts(
                              currentUserId: currentUserId,
                              conversations: convSnap.data?.docs ?? [],
                              friendships: friendSnap.data?.docs ?? [],
                            ),
                          );

                          if (entries.isEmpty) {
                            return _MessagesStatusView(
                              icon: Icons.chat_bubble_outline,
                              message: searchQuery.trim().isEmpty
                                  ? 'No conversations yet'
                                  : 'No conversations match your search',
                            );
                          }

                          return ListView.separated(
                            itemCount: entries.length,
                            separatorBuilder: (_, __) => const Divider(
                              height: 1,
                              indent: 72,
                              color: Color(0xFFF1F5F9),
                            ),
                            itemBuilder: (context, index) {
                              final entry = entries[index];

                              return StreamBuilder<
                                DocumentSnapshot<Map<String, dynamic>>
                              >(
                                stream: UserService.userStream(
                                  entry.otherUserId,
                                ),
                                builder: (context, userSnap) {
                                  final userData = userSnap.data?.data();
                                  final liveName =
                                      userData?['fullName']?.toString().trim();
                                  final displayName =
                                      (liveName != null && liveName.isNotEmpty)
                                      ? liveName
                                      : entry.displayName;
                                  final avatarImage = profileImageProvider(
                                    profileImageUrl: userData?["profileImageUrl"]
                                        ?.toString(),
                                    profileImageBase64:
                                        userData?["profileImageBase64"]
                                            ?.toString(),
                                  );

                                  return ConversationTile(
                                    displayName: displayName,
                                    lastMessagePreview:
                                        entry.lastMessagePreview,
                                    lastMessageIsBullying:
                                        entry.lastMessageIsBullying,
                                    timeLabel: formatConversationTime(
                                      entry.lastMessageAt,
                                    ),
                                    unreadCount: entry.unreadCount,
                                    isSelected:
                                        selectedOtherUserId ==
                                        entry.otherUserId,
                                    avatarImage: avatarImage,
                                    safetyUserData: userData,
                                    onProfileTap: entry.otherUserId.isNotEmpty
                                        ? () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) => ProfilePage(
                                                  userId: entry.otherUserId,
                                                ),
                                              ),
                                            );
                                          }
                                        : null,
                                    onTap: () => onSelect(
                                      chatId: entry.chatId,
                                      otherUserId: entry.otherUserId,
                                      otherUserName: displayName,
                                    ),
                                  );
                                },
                              );
                            },
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  List<_MessageListEntry> _filterEntries(List<_MessageListEntry> entries) {
    if (searchQuery.trim().isEmpty) return entries;
    final query = searchQuery.trim().toLowerCase();
    return entries.where((entry) {
      final name = entry.displayName.toLowerCase();
      final preview = entry.lastMessagePreview.toLowerCase();
      return name.contains(query) || preview.contains(query);
    }).toList();
  }
}

class _MessagesStatusView extends StatelessWidget {
  final IconData icon;
  final String message;
  final bool showRetry;
  final VoidCallback? onRetry;

  const _MessagesStatusView({
    required this.icon,
    required this.message,
    this.showRetry = false,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: const Color(0xFF94A3B8)),
            const SizedBox(height: 16),
            Text(
              message,
              style: const TextStyle(
                color: Color(0xFF64748B),
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
            if (showRetry && onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
                style: FilledButton.styleFrom(
                  backgroundColor: _primaryPurple,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyChatPlaceholder extends StatelessWidget {
  const _EmptyChatPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFFAFAFA),
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 56, color: Color(0xFFCBD5E1)),
            SizedBox(height: 16),
            Text(
              'Select a conversation',
              style: TextStyle(
                color: Color(0xFF64748B),
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-screen chat route used from profile, notifications, etc.
class ChatPage extends StatelessWidget {
  final String? chatId;
  final String otherUserId;
  final String otherUserName;

  const ChatPage({
    super.key,
    this.chatId,
    required this.otherUserId,
    required this.otherUserName,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFA),
      body: SafeArea(
        child: ChatPanel(
          chatId: chatId,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
          embedded: false,
          onBack: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}

class ChatPanel extends StatefulWidget {
  final String? chatId;
  final String otherUserId;
  final String otherUserName;
  final bool embedded;
  final VoidCallback? onBack;

  const ChatPanel({
    super.key,
    this.chatId,
    required this.otherUserId,
    required this.otherUserName,
    this.embedded = false,
    this.onBack,
  });

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String? _chatId;
  bool _isSending = false;
  bool _markedRead = false;
  String? _initError;
  String? _cachedSenderName;
  final List<_PendingMessage> _pendingMessages = [];
  bool _isVoiceRecording = false;
  bool _isSendingVoice = false;
  bool? _areFriends;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _friendshipSub;
  bool _ensureChatInFlight = false;

  @override
  void initState() {
    super.initState();
    _chatId = widget.chatId;
    _listenFriendship();
    _loadSenderName();
  }

  @override
  void dispose() {
    _friendshipSub?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _listenFriendship() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null ||
        widget.otherUserId.isEmpty ||
        user.uid == widget.otherUserId) {
      _areFriends = false;
      return;
    }

    _friendshipSub?.cancel();
    _friendshipSub = FriendRequestService.friendshipStream(
      user.uid,
      widget.otherUserId,
    ).listen(
      (snap) {
        if (!mounted) return;
        final friends = snap.exists;
        setState(() => _areFriends = friends);
        if (friends) {
          unawaited(_ensureChat());
        }
      },
      onError: (Object error) {
        debugPrint('ChatPanel friendship listener error: $error');
        if (!mounted) return;
        // Fail closed: do not assume users are friends.
        setState(() => _areFriends = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not verify friendship. Please try again.',
            ),
          ),
        );
      },
    );
  }

  Future<void> _loadSenderName() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    _cachedSenderName = await UserService.getDisplayName(user.uid);
  }

  Future<void> _ensureChat() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _chatId != null || _ensureChatInFlight) return;
    if (_areFriends != true) return;

    if (user.uid == widget.otherUserId) {
      if (mounted) {
        setState(() => _initError = 'You cannot message yourself.');
      }
      return;
    }

    _ensureChatInFlight = true;
    try {
      final currentName =
          _cachedSenderName ?? await UserService.getDisplayName(user.uid);
      _cachedSenderName = currentName;

      final id = await ChatService.getOrCreateConversation(
        currentUserId: user.uid,
        otherUserId: widget.otherUserId,
        currentUserName: currentName,
        otherUserName: widget.otherUserName,
      );

      if (mounted) setState(() => _chatId = id);
    } on StateError catch (e) {
      if (mounted) {
        setState(() => _initError = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _initError = formatFirestoreErrorForUi(e));
      }
    } finally {
      _ensureChatInFlight = false;
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendMessage({
    String? retryText,
    String? retryTempId,
    bool skipBullyingCheck = false,
  }) async {
    final text = (retryText ?? _controller.text).trim();
    final user = FirebaseAuth.instance.currentUser;
    if (text.isEmpty || user == null || _chatId == null || _isSending) return;

    if (_areFriends != true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'You must be friends before you can message this user.',
            ),
          ),
        );
      }
      return;
    }

    if (!skipBullyingCheck && retryTempId == null) {
      setState(() => _isSending = true);
      var proceedToSend = false;
      try {
        final result = await BullyingService.predict(text);
        final aiUnavailable = result['aiUnavailable'] == true;
        final isBullying = result['is_bullying'] == true;

        if (!aiUnavailable && isBullying) {
          if (!mounted) return;

          setState(() => _isSending = false);

          final sheetResult = await showBullyingRewriteSheet(
            context: context,
            originalText: text,
          );
          if (!mounted) return;

          switch (sheetResult?.choice) {
            case BullyingRewriteChoice.editMessage:
              // Keep original text in the field for editing.
              return;
            case BullyingRewriteChoice.sendAnyway:
              await _sendMessage(retryText: text, skipBullyingCheck: true);
              return;
            case BullyingRewriteChoice.cancel:
            case null:
              return;
          }
        }

        proceedToSend = true;
      } finally {
        if (mounted && !proceedToSend) {
          setState(() => _isSending = false);
        }
      }
    }

    final tempId =
        retryTempId ?? 'pending_${DateTime.now().microsecondsSinceEpoch}';

    setState(() {
      _isSending = true;
      if (retryTempId != null) {
        final index = _pendingMessages.indexWhere(
          (m) => m.tempId == retryTempId,
        );
        if (index >= 0) {
          _pendingMessages[index] = _pendingMessages[index].copyWith(
            failed: false,
          );
        }
      } else {
        _pendingMessages.add(
          _PendingMessage(
            tempId: tempId,
            text: text,
            createdAt: DateTime.now(),
          ),
        );
        _controller.clear();
      }
    });
    _scrollToBottom();

    try {
      final senderName =
          _cachedSenderName ?? await UserService.getDisplayName(user.uid);
      _cachedSenderName = senderName;

      final messageId = await ChatService.sendMessage(
        conversationDocId: _chatId!,
        senderId: user.uid,
        receiverId: widget.otherUserId,
        text: text,
        pendingAiCheck: true,
        senderName: senderName,
      );

      if (mounted) {
        setState(() {
          _pendingMessages.removeWhere((m) => m.tempId == tempId);
        });
      }

      if (messageId.isNotEmpty) {
        unawaited(
          ChatService.finalizeMessageBullyingCheck(
            conversationDocId: _chatId!,
            messageId: messageId,
            text: text,
          ),
        );
      }
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() {
        final index = _pendingMessages.indexWhere((m) => m.tempId == tempId);
        if (index >= 0) {
          _pendingMessages[index] = _pendingMessages[index].copyWith(
            failed: true,
          );
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() {
        final index = _pendingMessages.indexWhere((m) => m.tempId == tempId);
        if (index >= 0) {
          _pendingMessages[index] = _pendingMessages[index].copyWith(
            failed: true,
          );
        }
      });
      if (retryTempId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send: ${formatFirestoreErrorForUi(e)}'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final index = _pendingMessages.indexWhere((m) => m.tempId == tempId);
        if (index >= 0) {
          _pendingMessages[index] = _pendingMessages[index].copyWith(
            failed: true,
          );
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_isSendingVoice || _isVoiceRecording || _areFriends != true) return;

    final status = await Permission.microphone.request();
    if (!mounted) return;

    if (!status.isGranted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Microphone permission is required to record voice messages.',
          ),
        ),
      );
      return;
    }

    setState(() => _isVoiceRecording = true);
  }

  void _cancelVoiceRecording() {
    setState(() => _isVoiceRecording = false);
  }

  Future<void> _sendVoiceMessage(String filePath, Duration duration) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _chatId == null) {
      _cancelVoiceRecording();
      return;
    }

    if (_areFriends != true) {
      _cancelVoiceRecording();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'You must be friends before you can message this user.',
            ),
          ),
        );
      }
      return;
    }

    if (duration.inMilliseconds <= 0) {
      _cancelVoiceRecording();
      return;
    }

    setState(() {
      _isVoiceRecording = false;
      _isSendingVoice = true;
    });

    var audioPathToSend = filePath;

    try {
      // Pre-send Somali ASR bullying check (does not change ChatService).
      Map<String, dynamic>? moderation;
      try {
        moderation = await MediaModerationService.moderateAudio(
          filePath: filePath,
        );
      } catch (e) {
        debugPrint('Voice moderation unavailable, sending original: $e');
      }

      if (moderation != null && moderation['is_bullying'] == true) {
        if (!mounted) return;
        final warning = (moderation['warning'] as Map?) ?? {};
        final transcript = (moderation['transcript'] ?? '').toString();
        final note = (moderation['timestamp_note'] ?? '').toString();
        final censoredUrl =
            MediaModerationService.censoredDownloadUrl(moderation);
        final hasCensored = censoredUrl != null && censoredUrl.isNotEmpty;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Voice message flagged'),
            content: SingleChildScrollView(
              child: Text(
                '${warning['message'] ?? 'Bullying language was detected in this recording.'}\n\n'
                'Transcript: ${transcript.isEmpty ? '(empty)' : transcript}\n\n'
                '$note\n\n'
                '${hasCensored ? 'A beep-censored copy is available for the matched bad-word segments.' : 'No beep-censored copy was created; the original audio is unchanged.'}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Discard'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  hasCensored ? 'Send censored version' : 'Send original',
                ),
              ),
            ],
          ),
        );
        if (proceed != true) {
          return;
        }

        if (hasCensored) {
          audioPathToSend =
              await MediaModerationService.downloadCensoredFile(censoredUrl);
          // Original recording is not sent; clean it up locally.
          if (audioPathToSend != filePath) {
            await deleteLocalFile(filePath);
          }
        }
      }

      await ChatService.sendVoiceMessage(
        conversationDocId: _chatId!,
        senderId: user.uid,
        receiverId: widget.otherUserId,
        localAudioPath: audioPathToSend,
        durationMs: duration.inMilliseconds,
      );
      _scrollToBottom();
    } on StateError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } on FirebaseException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to send voice message: ${formatFirestoreErrorForUi(e)}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send voice message: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSendingVoice = false);
    }
  }

  Future<void> _deleteVoiceMessage(MessageModel message) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _chatId == null) return;

    try {
      await ChatService.deleteVoiceMessage(
        conversationDocId: _chatId!,
        messageId: message.id,
        currentUserId: user.uid,
        audioUrl: message.audioUrl,
        audioStoragePath: message.audioStoragePath,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete voice message: $e')),
      );
    }
  }

  List<_ChatListItem> _mergeMessages(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) {
    final items = <_ChatListItem>[];

    for (final pending in _pendingMessages) {
      items.add(_ChatListItem.pending(pending));
    }

    for (final doc in docs) {
      final message = MessageModel.fromFirestore(doc);
      final isDuplicatePending = _pendingMessages.any(
        (p) =>
            !p.failed &&
            p.text == message.text &&
            message.senderId == FirebaseAuth.instance.currentUser?.uid,
      );
      if (isDuplicatePending) continue;
      items.add(_ChatListItem.firestore(doc, message));
    }

    items.sort((a, b) {
      final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return aTime.compareTo(bTime);
    });

    return items;
  }

  Widget _buildComposer() {
    if (_areFriends == false) {
      return Container(
        width: double.infinity,
        color: Theme.of(context).colorScheme.surface,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: SafeArea(
          top: false,
          child: Text(
            'Become friends to continue this conversation.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );
    }

    if (_areFriends == null) {
      return const SizedBox(
        height: 64,
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: _primaryPurple,
            ),
          ),
        ),
      );
    }

    return _ChatInputBar(
      controller: _controller,
      isSending: _isSending,
      isSendingVoice: _isSendingVoice,
      isVoiceRecording: _isVoiceRecording,
      onSend: _sendMessage,
      onStartVoiceRecording: _startVoiceRecording,
      onCancelVoiceRecording: _cancelVoiceRecording,
      onSendVoiceMessage: _sendVoiceMessage,
      onVoiceRecordingError: (message) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
        _cancelVoiceRecording();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (_initError != null) {
      return Column(
        children: [
          _ChatHeader(
            otherUserId: widget.otherUserId,
            otherUserName: widget.otherUserName,
            embedded: widget.embedded,
            onBack: widget.onBack,
            canCall: _areFriends == true,
          ),
          Expanded(
            child: _MessagesStatusView(
              icon: Icons.error_outline,
              message: _initError!,
            ),
          ),
        ],
      );
    }

    // Existing chat: show history even while friendship status loads / if locked.
    // New chat (no chatId): wait until friendship is confirmed before creating.
    if (_chatId == null) {
      if (_areFriends == false) {
        return Column(
          children: [
            _ChatHeader(
              otherUserId: widget.otherUserId,
              otherUserName: widget.otherUserName,
              embedded: widget.embedded,
              onBack: widget.onBack,
              canCall: false,
            ),
            const Expanded(
              child: _MessagesStatusView(
                icon: Icons.lock_outline,
                message:
                    'You must be friends before you can message this user.',
              ),
            ),
            _buildComposer(),
          ],
        );
      }

      return Column(
        children: [
          _ChatHeader(
            otherUserId: widget.otherUserId,
            otherUserName: widget.otherUserName,
            embedded: widget.embedded,
            onBack: widget.onBack,
            canCall: _areFriends == true,
          ),
          const Expanded(
            child: Center(
              child: CircularProgressIndicator(color: _primaryPurple),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        _ChatHeader(
          otherUserId: widget.otherUserId,
          otherUserName: widget.otherUserName,
          embedded: widget.embedded,
          onBack: widget.onBack,
          canCall: _areFriends == true,
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: ChatService.messagesStream(_chatId!),
            builder: (context, snapshot) {
              debugPrint(
                'Messages StreamBuilder: connectionState=${snapshot.connectionState}, '
                'hasData=${snapshot.hasData}, hasError=${snapshot.hasError}',
              );

              if (snapshot.hasError) {
                debugPrint('Messages error: ${snapshot.error}');
                debugPrintStack(stackTrace: snapshot.stackTrace);
                logFirestoreStreamError(
                  'messages query (conversationId=$_chatId)',
                  snapshot.error!,
                  snapshot.stackTrace,
                );
                return _MessagesStatusView(
                  icon: Icons.error_outline,
                  message: formatFirestoreErrorForUi(snapshot.error!),
                );
              }

              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData &&
                  _pendingMessages.isEmpty) {
                return const Center(
                  child: CircularProgressIndicator(color: _primaryPurple),
                );
              }

              final messages = snapshot.data?.docs ?? [];
              if (!_markedRead && user != null && messages.isNotEmpty) {
                _markedRead = true;
                unawaited(
                  ChatService.markMessagesRead(
                    conversationDocId: _chatId!,
                    currentUserId: user.uid,
                  ),
                );
              }

              final merged = _mergeMessages(messages);
              _scrollToBottom();

              return merged.isEmpty
                  ? Center(
                      child: Text(
                        'No messages yet. Say hello!',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      itemCount: merged.length,
                      itemBuilder: (context, index) {
                        final item = merged[index];
                        final isMine = item.senderId == user?.uid;

                        MessageDeliveryState deliveryState =
                            MessageDeliveryState.sent;
                        if (item.isPending && !item.failed) {
                          deliveryState = MessageDeliveryState.sending;
                        } else if (item.failed) {
                          deliveryState = MessageDeliveryState.failed;
                        }

                        if (item.isVoice) {
                          return VoiceMessageBubble(
                            isMine: isMine,
                            messageId: item.messageId ?? '',
                            audioUrl: item.audioUrl,
                            audioStoragePath: item.audioStoragePath,
                            durationMs: item.durationMs ?? 0,
                            timeLabel: formatMessageTime(item.createdAt),
                            onDelete: isMine && item.messageRef != null
                                ? () => _deleteVoiceMessage(item.messageRef!)
                                : null,
                          );
                        }

                        if (item.isSharedPost && item.messageRef != null) {
                          return SharedPostMessageBubble(
                            message: item.messageRef!,
                            isMine: isMine,
                            timeLabel: formatMessageTime(item.createdAt),
                          );
                        }

                        return MessageBubble(
                          text: item.text,
                          isMine: isMine,
                          timeLabel: formatMessageTime(item.createdAt),
                          isBullying: item.isBullying,
                          deliveryState: deliveryState,
                          onRetry: item.failed && item.pendingRef != null
                              ? () => _sendMessage(
                                  retryText: item.text,
                                  retryTempId: item.pendingRef!.tempId,
                                )
                              : null,
                        );
                      },
                    );
            },
          ),
        ),
        _buildComposer(),
      ],
    );
  }
}

class _ChatHeader extends StatefulWidget {
  final String otherUserId;
  final String otherUserName;
  final bool embedded;
  final VoidCallback? onBack;
  final bool canCall;

  const _ChatHeader({
    required this.otherUserId,
    required this.otherUserName,
    required this.embedded,
    this.onBack,
    this.canCall = false,
  });

  @override
  State<_ChatHeader> createState() => _ChatHeaderState();
}

class _ChatHeaderState extends State<_ChatHeader> {
  bool _startingCall = false;

  void _openProfile(BuildContext context) {
    if (widget.otherUserId.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ProfilePage(userId: widget.otherUserId)),
    );
  }

  Future<void> _startCall(String type) async {
    // Sync guard — blocks a second tap before setState rebuilds.
    if (_startingCall || !widget.canCall) return;
    _startingCall = true;
    setState(() {});

    debugPrint('CALL BUTTON TAPPED type=$type');
    final callerId = FirebaseAuth.instance.currentUser?.uid;
    if (callerId == null || callerId.isEmpty) {
      if (mounted) setState(() => _startingCall = false);
      return;
    }

    try {
      debugPrint('CALL CREATE START');
      final call = await CallService.startCall(
        callerId: callerId,
        receiverId: widget.otherUserId,
        type: type,
      );
      debugPrint('CALL DOCUMENT CREATED callId=${call.id}');
      if (!mounted) return;

      debugPrint('OUTGOING PAGE PUSH START');
      // Root navigator: ChatPanel is often embedded beside the sidebar;
      // a local push would only fill the chat column (tiny call UI).
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => OutgoingCallPage(callId: call.id),
        ),
      );
      debugPrint('OUTGOING PAGE PUSH COMPLETE');
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().replaceFirst('Bad state: ', '').replaceFirst(
        'StateError: ',
        '',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) {
        setState(() => _startingCall = false);
      } else {
        _startingCall = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          if (!widget.embedded && widget.onBack != null)
            IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: widget.onBack,
              color: colorScheme.onSurface,
            )
          else if (widget.embedded)
            const SizedBox(width: 8),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: UserService.userStream(widget.otherUserId),
            builder: (context, userSnap) {
              final userData = userSnap.data?.data();
              final avatarImage = profileImageProvider(
                profileImageUrl: userData?["profileImageUrl"]?.toString(),
                profileImageBase64: userData?["profileImageBase64"]?.toString(),
              );

              return GestureDetector(
                onTap: () => _openProfile(context),
                child: CircleAvatar(
                  radius: 20,
                  backgroundColor: _primaryPurple,
                  backgroundImage: avatarImage,
                  child: avatarImage == null
                      ? Text(
                          widget.otherUserName.isNotEmpty
                              ? widget.otherUserName[0].toUpperCase()
                              : '?',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : null,
                ),
              );
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: () => _openProfile(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.otherUserName,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    'Direct message',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.canCall) ...[
            IconButton(
              tooltip: 'Voice call',
              onPressed: _startingCall
                  ? null
                  : () => _startCall(CallModel.typeVoice),
              icon: Icon(
                Icons.call_outlined,
                color: colorScheme.onSurface,
              ),
            ),
            IconButton(
              tooltip: 'Video call',
              onPressed: _startingCall
                  ? null
                  : () => _startCall(CallModel.typeVideo),
              icon: Icon(
                Icons.videocam_outlined,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChatInputBar extends StatefulWidget {
  final TextEditingController controller;
  final bool isSending;
  final bool isSendingVoice;
  final bool isVoiceRecording;
  final VoidCallback onSend;
  final Future<void> Function() onStartVoiceRecording;
  final VoidCallback onCancelVoiceRecording;
  final Future<void> Function(String filePath, Duration duration)
  onSendVoiceMessage;
  final ValueChanged<String> onVoiceRecordingError;

  const _ChatInputBar({
    required this.controller,
    required this.isSending,
    required this.isSendingVoice,
    required this.isVoiceRecording,
    required this.onSend,
    required this.onStartVoiceRecording,
    required this.onCancelVoiceRecording,
    required this.onSendVoiceMessage,
    required this.onVoiceRecordingError,
  });

  @override
  State<_ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<_ChatInputBar> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final hasText = widget.controller.text.trim().isNotEmpty;
    if (hasText != _hasText) {
      setState(() => _hasText = hasText);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      color: colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              onPressed: widget.isVoiceRecording ? null : () {},
              icon: Icon(
                Icons.image_outlined,
                color: colorScheme.onSurfaceVariant,
              ),
              tooltip: 'Attach image',
            ),
            IconButton(
              onPressed: widget.isVoiceRecording
                  ? null
                  : () {
                      widget.controller.text = '${widget.controller.text} 🙂';
                      widget.controller.selection = TextSelection.fromPosition(
                        TextPosition(offset: widget.controller.text.length),
                      );
                    },
              icon: Icon(
                Icons.emoji_emotions_outlined,
                color: colorScheme.onSurfaceVariant,
              ),
              tooltip: 'Add emoji',
            ),
            if (widget.isVoiceRecording)
              VoiceRecordingBar(
                onCancel: widget.onCancelVoiceRecording,
                onSend: (filePath, duration) {
                  unawaited(widget.onSendVoiceMessage(filePath, duration));
                },
                onError: widget.onVoiceRecordingError,
              )
            else
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  style: TextStyle(color: colorScheme.onSurface),
                  decoration: InputDecoration(
                    hintText: 'Type a message...',
                    filled: true,
                    fillColor: colorScheme.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(
                        color: _primaryPurple,
                        width: 1.5,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                  onSubmitted: (_) => widget.onSend(),
                ),
              ),
            if (!widget.isVoiceRecording) ...[
              const SizedBox(width: 4),
              Material(
                color: _primaryPurple,
                borderRadius: BorderRadius.circular(24),
                child: InkWell(
                  onTap: widget.isSending || widget.isSendingVoice
                      ? null
                      : (_hasText
                            ? widget.onSend
                            : () {
                                unawaited(widget.onStartVoiceRecording());
                              }),
                  borderRadius: BorderRadius.circular(24),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: widget.isSending || widget.isSendingVoice
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              _hasText ? Icons.send_rounded : Icons.mic_rounded,
                              color: Colors.white,
                              size: _hasText ? 20 : 22,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChatListItem {
  final String text;
  final String? senderId;
  final String? messageId;
  final DateTime? createdAt;
  final bool isBullying;
  final bool failed;
  final bool isPending;
  final bool isVoice;
  final bool isSharedPost;
  final String? audioUrl;
  final String? audioStoragePath;
  final int? durationMs;
  final MessageModel? messageRef;
  final _PendingMessage? pendingRef;

  _ChatListItem._({
    required this.text,
    this.senderId,
    this.messageId,
    this.createdAt,
    this.isBullying = false,
    this.failed = false,
    this.isPending = false,
    this.isVoice = false,
    this.isSharedPost = false,
    this.audioUrl,
    this.audioStoragePath,
    this.durationMs,
    this.messageRef,
    this.pendingRef,
  });

  factory _ChatListItem.pending(_PendingMessage pending) {
    return _ChatListItem._(
      text: pending.text,
      senderId: FirebaseAuth.instance.currentUser?.uid,
      createdAt: pending.createdAt,
      failed: pending.failed,
      isPending: true,
      pendingRef: pending,
    );
  }

  factory _ChatListItem.firestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    MessageModel message,
  ) {
    return _ChatListItem._(
      text: message.text,
      senderId: message.senderId,
      messageId: message.id,
      createdAt: message.createdAt,
      isBullying: message.isBullying,
      isVoice: message.isVoice,
      isSharedPost: message.isSharedPost,
      audioUrl: message.audioUrl,
      audioStoragePath: message.audioStoragePath,
      durationMs: message.durationMs,
      messageRef: message,
    );
  }
}
