import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_svg/svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/utils/pdf_thumbnail_helper.dart';
import '../models/models.dart' as models;
import '../native/native_chat_page.dart';
import '../state/talq_controller.dart';
import '../theme/talq_theme.dart';
import 'media_preview_page.dart';
import 'media_viewer_page.dart';
import 'message_actions_overlay.dart';
import 'messages_list_view.dart';
import 'rating_view.dart';
import 'retrying_cached_image.dart';
import 'shared_widgets.dart';
import 'shimmer_skeleton.dart';
import 'start_conversation_card.dart';
import 'talq_audio_player.dart';

class TalqView extends StatelessWidget {
  final String title;
  final TalqTheme? theme;
  final bool isNewConversation;

  const TalqView({
    super.key,
    this.title = 'Live Chat',
    this.theme,
    this.isNewConversation = false,
  });

  @override
  Widget build(BuildContext context) =>
      context.read<TalqController>().usesNativeChat
      ? const NativeChatPage()
      : _ChatPage(
          title: title,
          theme: theme,
          isNewConversation: isNewConversation,
        );
}

class _ChatPage extends StatefulWidget {
  final String title;
  final TalqTheme? theme;
  final bool isNewConversation;

  const _ChatPage({
    required this.title,
    required this.theme,
    required this.isNewConversation,
  });

  @override
  State<_ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<_ChatPage> with WidgetsBindingObserver {
  final TextEditingController _messageController = TextEditingController();
  final FocusNode _messageFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();
  Timer? _typingThrottle;
  TalqController? _controller;

  String _overlayDateLabel = '';
  bool _showDateOverlay = false;
  Timer? _dateOverlayTimer;
  final Map<int, GlobalKey> _groupKeys = {};
  final Map<int, GlobalKey> _pillKeys = {};

  bool _ratingDialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<TalqController>().setChatVisible(true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = context.read<TalqController>();
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      final maxScroll = _scrollController.position.maxScrollExtent;
      final currentScroll = _scrollController.position.pixels;
      if (maxScroll - currentScroll <= 200) {
        final controller = _controller ?? context.read<TalqController>();
        if (!controller.isFetchingMore && controller.hasMoreMessages) {
          controller.fetchMessages(isLoadMore: true);
        }
      }
      _updateVisibleDate();
    }
  }

  void _updateVisibleDate() {
    final listRenderBox =
        _scrollController.position.context.storageContext.findRenderObject()
            as RenderBox?;
    if (listRenderBox == null) return;

    String? topDate;
    bool inlinePillVisible = false;
    for (final entry in _groupKeys.entries) {
      final keyContext = entry.value.currentContext;
      if (keyContext == null) continue;
      final renderBox = keyContext.findRenderObject() as RenderBox?;
      if (renderBox == null || !renderBox.attached) continue;

      final position = renderBox.localToGlobal(Offset.zero);
      final size = renderBox.size;
      if (position.dy < 200 && position.dy + size.height > 0) {
        topDate = _getDateLabel(
          _lastGroupedMessages != null &&
                  entry.key < _lastGroupedMessages!.length
              ? _lastGroupedMessages![entry.key].date
              : DateTime.now(),
        );
      }
    }

    // Hide the floating sticky if any inline date pill is visible anywhere
    // on screen so the two pills never coexist.
    final screenHeight = MediaQuery.of(context).size.height;
    for (final entry in _pillKeys.entries) {
      final keyContext = entry.value.currentContext;
      if (keyContext == null) continue;
      final renderBox = keyContext.findRenderObject() as RenderBox?;
      if (renderBox == null || !renderBox.attached) continue;
      final pillPos = renderBox.localToGlobal(Offset.zero);
      final pillBottom = pillPos.dy + renderBox.size.height;
      if (pillBottom > 0 && pillPos.dy < screenHeight) {
        inlinePillVisible = true;
        break;
      }
    }

    if (topDate != null && topDate != _overlayDateLabel) {
      setState(() {
        _overlayDateLabel = topDate!;
      });
    }

    if (inlinePillVisible) {
      _dateOverlayTimer?.cancel();
      if (_showDateOverlay) {
        setState(() => _showDateOverlay = false);
      }
      return;
    }

    if (!_showDateOverlay) {
      setState(() => _showDateOverlay = true);
    }

    _dateOverlayTimer?.cancel();
    _dateOverlayTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _showDateOverlay = false);
    });
  }

  List<_MessageGroup>? _lastGroupedMessages;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.setChatVisible(false);
    _messageController.dispose();
    _messageFocus.dispose();
    _scrollController.dispose();
    _typingThrottle?.cancel();
    _dateOverlayTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    context.read<TalqController>().setLifecycleState(state);
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  String _formatResponseTime(String? time, {String? fallback}) {
    if (time == null) return fallback ?? 'Usually replies in minutes';
    final t = time.trim();
    if (t.toLowerCase().startsWith('replies') ||
        t.toLowerCase().startsWith('usually')) {
      return t;
    }
    final formatted = StartConversationCard.formatReplyTime(t);
    if (formatted != t) {
      return 'Usually replies in ${formatted.toLowerCase()}';
    }
    return 'Reply in $t';
  }

  List<_MessageGroup> _groupMessages(List<models.TalqMessage> messages) {
    final groups = <_MessageGroup>[];
    if (messages.isEmpty) return groups;

    DateTime? currentDate;
    List<models.TalqMessage> currentGroupMessages = [];

    for (final message in messages) {
      final localCreatedAt = message.createdAt.toLocal();
      final messageDate = DateTime(
        localCreatedAt.year,
        localCreatedAt.month,
        localCreatedAt.day,
      );

      if (currentDate == null) {
        currentDate = messageDate;
        currentGroupMessages.add(message);
      } else if (messageDate != currentDate) {
        groups.add(
          _MessageGroup(date: currentDate, messages: currentGroupMessages),
        );
        currentDate = messageDate;
        currentGroupMessages = [message];
      } else {
        currentGroupMessages.add(message);
      }
    }

    if (currentDate != null) {
      groups.add(
        _MessageGroup(date: currentDate, messages: currentGroupMessages),
      );
    }

    return groups;
  }

  String _getDateLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final dateToCheck = DateTime(date.year, date.month, date.day);

    if (dateToCheck == today) return 'TODAY';
    if (dateToCheck == yesterday) return 'YESTERDAY';
    return DateFormat('MMMM d').format(date).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle.merge(
      style: const TextStyle(fontFamily: 'Inter', package: 'talq_flutter'),
      child: Consumer<TalqController>(
        builder: (context, controller, child) {
          if (!controller.isInitialized && controller.isLoading) {
            return Scaffold(
              backgroundColor: controller.theme.backgroundColor,
              body: ChatMessagesSkeleton(
                baseColor: controller.theme.primaryColor.withValues(
                  alpha: 0.06,
                ),
                highlightColor: controller.theme.primaryColor.withValues(
                  alpha: 0.12,
                ),
              ),
            );
          }

          final theme = controller.theme;

          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (controller.isRoomLoading && controller.roomId != null) return;
            _syncRatingDialog(controller, theme);
          });

          final hasMessages = controller.messages.isNotEmpty;
          final shouldRedirect = widget.isNewConversation && hasMessages;

          return PopScope(
            canPop: !shouldRedirect,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) {
                context.read<TalqController>().setChatVisible(false);
                return;
              }

              if (shouldRedirect) {
                context.read<TalqController>().setChatVisible(false);
                Navigator.pushReplacement(
                  context,
                  TalqPageRoute(builder: (_) => const MessagesListView()),
                );
              }
            },
            child: GestureDetector(
              onTap: () => FocusScope.of(context).unfocus(),
              child: Scaffold(
                backgroundColor: theme.backgroundColor,
                appBar: AppBar(
                  systemOverlayStyle: SystemUiOverlayStyle.dark,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  surfaceTintColor: Colors.transparent,
                  backgroundColor: Colors.white,
                  leading: BackButton(color: theme.titleStyle.color),
                  centerTitle: false,
                  titleSpacing: 0,
                  title: Row(
                    children: [
                      _buildHeaderAvatar(controller, theme),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              controller.currentRoom?.assigneeName ??
                                  controller.workspace?.name ??
                                  widget.title,
                              style: theme.titleStyle.copyWith(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (controller.workspace?.showResponseTime == true)
                              Text(
                                _formatResponseTime(
                                  controller.workspace?.responseTime,
                                  fallback: controller
                                      .workspace
                                      ?.defaultReplyTimeText,
                                ),
                                style: theme.subtitleStyle.copyWith(
                                  fontSize: 12,
                                  color: theme.subtitleStyle.color?.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        color: theme.titleStyle.color?.withValues(alpha: 0.8),
                        size: 26,
                      ),
                      onPressed: () {
                        context.read<TalqController>().setChatVisible(false);
                        Navigator.pop(context);
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
                body: Stack(
                  children: [
                    Column(
                      children: [
                        Expanded(
                          child:
                              controller.isRoomLoading &&
                                  controller.roomId != null
                              ? ListView(
                                  children: [
                                    SizedBox(
                                      height:
                                          MediaQuery.of(context).size.height *
                                          0.6,
                                      child: const Center(
                                        child: CircularProgressIndicator(),
                                      ),
                                    ),
                                  ],
                                )
                              : controller.messages.isEmpty
                              ? ListView(
                                  children: [
                                    SizedBox(
                                      // Measure against the height actually
                                      // visible: with the keyboard up, a box
                                      // sized to the FULL screen centres the
                                      // greeting behind the keyboard.
                                      height:
                                          (MediaQuery.of(context).size.height -
                                              MediaQuery.of(
                                                context,
                                              ).viewInsets.bottom) *
                                          0.6,
                                      child: Center(
                                        child: Padding(
                                          padding: const EdgeInsets.all(32.0),
                                          child: controller.roomId != null
                                              ? Text(
                                                  'No messages yet',
                                                  style: theme.subtitleStyle
                                                      .copyWith(
                                                        fontSize: 16,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                      ),
                                                )
                                              : Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Container(
                                                      padding: EdgeInsets.all(
                                                        MediaQuery.of(context)
                                                                    .viewInsets
                                                                    .bottom >
                                                                0
                                                            ? 14
                                                            : 24,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: theme
                                                            .primaryColor
                                                            .withValues(
                                                              alpha: 0.04,
                                                            ),
                                                        shape: BoxShape.circle,
                                                      ),
                                                      child: SvgPicture.asset(
                                                        'assets/icons/messages.svg',
                                                        package: 'talq_flutter',
                                                        colorFilter:
                                                            ColorFilter.mode(
                                                              theme.primaryColor
                                                                  .withValues(
                                                                    alpha: 0.15,
                                                                  ),
                                                              BlendMode.srcIn,
                                                            ),
                                                        width:
                                                            MediaQuery.of(
                                                                      context,
                                                                    )
                                                                    .viewInsets
                                                                    .bottom >
                                                                0
                                                            ? 38
                                                            : 56,
                                                        height:
                                                            MediaQuery.of(
                                                                      context,
                                                                    )
                                                                    .viewInsets
                                                                    .bottom >
                                                                0
                                                            ? 38
                                                            : 56,
                                                      ),
                                                    ),
                                                    SizedBox(
                                                      height:
                                                          MediaQuery.of(context)
                                                                  .viewInsets
                                                                  .bottom >
                                                              0
                                                          ? 14
                                                          : 32,
                                                    ),
                                                    Text(
                                                      controller
                                                              .workspace
                                                              ?.welcomeMessage ??
                                                          'Hello there!\nHow can we help today?',
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: theme.titleStyle
                                                          .copyWith(
                                                            fontSize: 22,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            color: theme
                                                                .titleStyle
                                                                .color
                                                                ?.withValues(
                                                                  alpha: 0.8,
                                                                ),
                                                            letterSpacing: -0.5,
                                                            height: 1.2,
                                                          ),
                                                    ),
                                                    const SizedBox(height: 12),
                                                    Text(
                                                      'Type a message below to begin.',
                                                      style: theme.subtitleStyle
                                                          .copyWith(
                                                            fontSize: 15,
                                                            color: theme
                                                                .subtitleStyle
                                                                .color
                                                                ?.withValues(
                                                                  alpha: 0.5,
                                                                ),
                                                            letterSpacing: -0.2,
                                                          ),
                                                    ),
                                                  ],
                                                ),
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : Builder(
                                  builder: (context) {
                                    final groupedMessages = _groupMessages(
                                      controller.messages,
                                    );
                                    _lastGroupedMessages = groupedMessages;
                                    _groupKeys.removeWhere(
                                      (k, _) => k >= groupedMessages.length,
                                    );
                                    _pillKeys.removeWhere(
                                      (k, _) => k >= groupedMessages.length,
                                    );
                                    return ListView.builder(
                                      controller: _scrollController,
                                      physics: const BouncingScrollPhysics(),
                                      padding: const EdgeInsets.only(
                                        left: 16,
                                        right: 0,
                                        top: 16,
                                        bottom: 16,
                                      ),
                                      reverse: true,
                                      itemCount:
                                          groupedMessages.length +
                                          (controller.isFetchingMore &&
                                                  controller.hasMoreMessages
                                              ? 1
                                              : 0),
                                      itemBuilder: (context, index) {
                                        if (index == groupedMessages.length) {
                                          return const Padding(
                                            padding: EdgeInsets.all(16.0),
                                            child: Center(
                                              child:
                                                  CircularProgressIndicator(),
                                            ),
                                          );
                                        }

                                        final group = groupedMessages[index];
                                        final date = group.date;
                                        final messages = group.messages;
                                        final groupKey = _groupKeys.putIfAbsent(
                                          index,
                                          () => GlobalKey(),
                                        );
                                        final pillKey = _pillKeys.putIfAbsent(
                                          index,
                                          () => GlobalKey(),
                                        );

                                        return Column(
                                          key: groupKey,
                                          children: [
                                            Container(
                                              key: pillKey,
                                              width: double.infinity,
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    0,
                                                    24,
                                                    16,
                                                    24,
                                                  ),
                                              alignment: Alignment.center,
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 16,
                                                      vertical: 6,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Color.alphaBlend(
                                                    theme.primaryColor
                                                        .withValues(alpha: 0.1),
                                                    theme.backgroundColor,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(20),
                                                ),
                                                child: Text(
                                                  _getDateLabel(date),
                                                  style: TextStyle(
                                                    fontFamily: 'Inter',
                                                    package: 'talq_flutter',
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: theme.primaryColor,
                                                    letterSpacing: 1.0,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            ListView.builder(
                                              shrinkWrap: true,
                                              physics:
                                                  const NeverScrollableScrollPhysics(),
                                              itemCount: messages.length,
                                              reverse: true,
                                              itemBuilder: (context, msgIndex) {
                                                final message =
                                                    messages[msgIndex];

                                                final isLastInGroup =
                                                    msgIndex == 0 ||
                                                    messages[msgIndex - 1]
                                                            .senderType !=
                                                        message.senderType;

                                                final isFirstInGroup =
                                                    msgIndex ==
                                                        messages.length - 1 ||
                                                    messages[msgIndex + 1]
                                                            .senderType !=
                                                        message.senderType;

                                                return _SwipeToReply(
                                                  theme: theme,
                                                  // no quoting once the
                                                  // conversation is closed
                                                  enabled:
                                                      controller.roomStatus !=
                                                          models
                                                              .RoomStatus
                                                              .resolved &&
                                                      // system notices are
                                                      // not quotable
                                                      message.senderType !=
                                                          models
                                                              .SenderType
                                                              .system,
                                                  onReply: () {
                                                    controller.setReplyingTo(
                                                      message,
                                                    );
                                                    _focusComposer();
                                                  },
                                                  child: _ChatBubble(
                                                    message: message,
                                                    theme: theme,
                                                    isFirstInGroup:
                                                        isFirstInGroup,
                                                    isLastInGroup:
                                                        isLastInGroup,
                                                    onSwipe: () {},
                                                    onLongPress:
                                                        message.senderType !=
                                                                models
                                                                    .SenderType
                                                                    .system &&
                                                            !message.isDeleted
                                                        ? () {
                                                            HapticFeedback.mediumImpact();
                                                            _showMessageActions(
                                                              context,
                                                              controller,
                                                              message,
                                                              theme,
                                                              isFirstInGroup:
                                                                  isFirstInGroup,
                                                              isLastInGroup:
                                                                  isLastInGroup,
                                                            );
                                                          }
                                                        : () {},
                                                  ),
                                                );
                                              },
                                            ),
                                          ],
                                        );
                                      },
                                    );
                                  },
                                ),
                        ),
                        if (controller.isAgentTyping &&
                            !widget.isNewConversation &&
                            controller.roomId != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme.surfaceColor,
                                    borderRadius: const BorderRadius.only(
                                      topLeft: Radius.circular(18),
                                      topRight: Radius.circular(18),
                                      bottomRight: Radius.circular(18),
                                      bottomLeft: Radius.circular(4),
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x0A000000),
                                        blurRadius: 2,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                  child: TypingIndicatorDots(
                                    color:
                                        theme.subtitleStyle.color ??
                                        Colors.grey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (controller.replyingTo != null &&
                            controller.roomStatus !=
                                models.RoomStatus.resolved &&
                            !(controller.isRoomLoading &&
                                controller.roomId != null))
                          _buildReplyOverlay(controller, theme),
                        if (!(controller.isRoomLoading &&
                            controller.roomId != null))
                          _buildInputArea(controller, theme),
                      ],
                    ),
                    if (_showDateOverlay && _overlayDateLabel.isNotEmpty)
                      Positioned(
                        top: 8,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: AnimatedOpacity(
                              opacity: _showDateOverlay ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 200),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Color.alphaBlend(
                                    theme.primaryColor.withValues(alpha: 0.1),
                                    theme.backgroundColor,
                                  ),
                                  borderRadius: BorderRadius.circular(20),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.05,
                                      ),
                                      blurRadius: 4,
                                      offset: const Offset(0, 1),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  _overlayDateLabel,
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    package: 'talq_flutter',
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: theme.primaryColor,
                                    letterSpacing: 1.0,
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
        },
      ),
    );
  }

  void _syncRatingDialog(TalqController controller, TalqTheme theme) {
    final shouldShow = controller.showRatingPrompt;
    if (shouldShow && !_ratingDialogOpen) {
      _ratingDialogOpen = true;
      showGeneralDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        barrierColor: Colors.transparent,
        barrierLabel: 'Rating',
        transitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => RatingView(theme: theme),
      ).whenComplete(() {
        _ratingDialogOpen = false;
        if (mounted && controller.showRatingPrompt) {
          controller.dismissRatingPrompt();
        }
      });
    } else if (!shouldShow && _ratingDialogOpen) {
      final nav = Navigator.of(context, rootNavigator: true);
      if (nav.canPop()) {
        nav.pop();
      }
    }
  }

  Widget _buildHeaderAvatar(TalqController controller, TalqTheme theme) {
    final imageUrl =
        controller.currentRoom?.assigneeAvatarUrl ??
        controller.workspace?.avatarUrl;
    if (imageUrl != null && imageUrl.isNotEmpty) {
      return TalqAvatar(
        imageUrl: imageUrl,
        senderType: models.SenderType.agent,
        radius: 18,
      );
    }
    final name = controller.workspace?.name ?? '';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: 18,
      backgroundColor: theme.primaryColor,
      child: Text(
        initial,
        style: TextStyle(
          fontFamily: 'Inter',
          package: 'talq_flutter',
          color: theme.userTextColor,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildInputArea(TalqController controller, TalqTheme theme) {
    if (controller.roomStatus == models.RoomStatus.resolved) {
      final canRate = !controller.isRatingSubmitted;
      final stars = controller.rating ?? 0;
      final accent = theme.resolvedTextColor;
      final softBg = theme.resolvedBackgroundColor;
      return AnimatedSize(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        child: Container(
          width: double.infinity,
          color: softBg,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Conversation is closed',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            package: 'talq_flutter',
                            color: accent,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (!canRate && stars > 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: List.generate(5, (i) {
                            final on = i < stars;
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 1.5,
                              ),
                              child: Icon(
                                on
                                    ? Icons.star_rounded
                                    : Icons.star_outline_rounded,
                                size: 18,
                                color: on
                                    ? accent
                                    : accent.withValues(alpha: 0.30),
                              ),
                            );
                          }),
                        )
                      else
                        Icon(Icons.lock_rounded, color: accent, size: 22),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    canRate
                        ? 'How was your experience?'
                        : 'Thanks for your feedback',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      package: 'talq_flutter',
                      color: accent.withValues(alpha: 0.78),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      height: 1.3,
                    ),
                  ),
                  if (canRate) ...[
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: Material(
                        color: accent,
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: controller.requestRatingPrompt,
                          child: const Center(
                            child: Text(
                              'RATE YOUR EXPERIENCE',
                              style: TextStyle(
                                fontFamily: 'Inter',
                                package: 'talq_flutter',
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0x0A000000), width: 1)),
      ),
      child: SafeArea(
        top: false,
        left: false,
        right: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Plus button (attachment) — circle, primary @ 10%
            GestureDetector(
              onTap: () => _showAttachmentOptions(context, controller, theme),
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: theme.primaryColor.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: SvgPicture.asset(
                  'assets/icons/plus.svg',
                  package: 'talq_flutter',
                  colorFilter: ColorFilter.mode(
                    theme.primaryColor,
                    BlendMode.srcIn,
                  ),
                  width: 20,
                  height: 20,
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Pill text field
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(22),
                ),
                alignment: Alignment.center,
                child: TextField(
                  controller: _messageController,
                  focusNode: _messageFocus,
                  decoration: InputDecoration(
                    hintText:
                        controller.workspace?.messageInputPlaceholder ??
                        'Type something',
                    hintStyle: theme.bodyStyle.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: const Color(0x700A0A0A),
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    isDense: true,
                  ),
                  minLines: 1,
                  maxLines: 5,
                  style: theme.bodyStyle.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFF0A0A0A),
                  ),
                  onChanged: (text) => _onTextChanged(text, controller),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Send button — primary circle
            GestureDetector(
              onTap: () => _handleSend(controller),
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: theme.primaryColor,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: SvgPicture.asset(
                  'assets/icons/send-message.svg',
                  package: 'talq_flutter',
                  colorFilter: ColorFilter.mode(
                    theme.userTextColor,
                    BlendMode.srcIn,
                  ),
                  width: 18,
                  height: 18,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAttachmentOptions(
    BuildContext context,
    TalqController controller,
    TalqTheme theme,
  ) async {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildOption(
                theme: theme,
                iconPath: 'assets/icons/image.svg',
                label: 'File',
                onTap: () async {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  final XFile? image = await _picker.pickImage(
                    source: ImageSource.gallery,
                  );
                  if (image != null && mounted) {
                    navigator.push(
                      TalqPageRoute(
                        builder: (context) => ChangeNotifierProvider.value(
                          value: controller,
                          child: MediaPreviewPage(
                            file: File(image.path),
                            contentType: models.ContentType.image,
                          ),
                        ),
                      ),
                    );
                  }
                },
              ),
              _buildOption(
                theme: theme,
                iconPath: 'assets/icons/camera.svg',
                label: 'Camera',
                onTap: () async {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  final XFile? image = await _picker.pickImage(
                    source: ImageSource.camera,
                  );
                  if (image != null && mounted) {
                    navigator.push(
                      TalqPageRoute(
                        builder: (context) => ChangeNotifierProvider.value(
                          value: controller,
                          child: MediaPreviewPage(
                            file: File(image.path),
                            contentType: models.ContentType.image,
                          ),
                        ),
                      ),
                    );
                  }
                },
              ),
              _buildOption(
                theme: theme,
                iconPath: 'assets/icons/document.svg',
                label: 'Document',
                onTap: () async {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  // Allowed extensions come from server-driven widgetConfig
                  // when available, falling back to the SDK default. This
                  // way the workspace can broaden/narrow accepted document
                  // types without re-releasing the host app.
                  final allowed = controller.widgetConfig.allowedFileExtensions;
                  FilePickerResult? result = await FilePicker.platform
                      .pickFiles(
                        type: FileType.custom,
                        allowedExtensions: allowed.isNotEmpty
                            ? allowed
                            : const ['pdf'],
                      );
                  if (result != null && mounted) {
                    navigator.push(
                      TalqPageRoute(
                        builder: (context) => ChangeNotifierProvider.value(
                          value: controller,
                          child: MediaPreviewPage(
                            file: File(result.files.single.path!),
                            contentType: models.ContentType.pdf,
                          ),
                        ),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOption({
    required TalqTheme theme,
    required String iconPath,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              shape: BoxShape.circle,
            ),
            child: SvgPicture.asset(
              iconPath,
              package: 'talq_flutter',
              width: 24,
              height: 24,
              colorFilter: ColorFilter.mode(
                theme.primaryColor,
                BlendMode.srcIn,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: theme.subtitleStyle.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  /// Bring the keyboard up for the composer. Deferred a frame so it lands
  /// after the rebuild that setReplyingTo triggers. If the node still holds
  /// focus while the keyboard is down (iOS drag-to-dismiss, the keyboard's own
  /// hide key), requestFocus is a no-op — which is why only the FIRST swipe
  /// used to open the keyboard — so ask the platform to show it directly.
  void _focusComposer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_messageFocus.hasFocus) {
        SystemChannels.textInput.invokeMethod('TextInput.show');
      } else {
        FocusScope.of(context).requestFocus(_messageFocus);
      }
    });
  }

  void _showMessageActions(
    BuildContext context,
    TalqController controller,
    models.TalqMessage message,
    TalqTheme theme, {
    required bool isFirstInGroup,
    required bool isLastInGroup,
  }) {
    final me = controller.visitor?.id;
    final mine = <String>{
      for (final e in message.reactions.entries)
        if (me != null && e.value is List && (e.value as List).contains(me))
          e.key,
    };
    final isAgentSide =
        message.senderType == models.SenderType.agent ||
        message.senderType == models.SenderType.bot;

    showTalqMessageActions(
      context: context,
      theme: theme,
      preview: _ChatBubble(
        message: message,
        theme: theme,
        isFirstInGroup: isFirstInGroup,
        isLastInGroup: isLastInGroup,
        onSwipe: () {},
        onLongPress: () {},
        preview: true,
      ),
      isRightAligned: message.isMe,
      // visitors react to the agent's messages, never their own
      canReact: isAgentSide,
      canReply: controller.roomStatus != models.RoomStatus.resolved,
      canCopy:
          message.contentType == models.ContentType.text &&
          message.content.trim().isNotEmpty,
      myReactions: mine,
      onToggleReaction: (emoji) {
        HapticFeedback.lightImpact();
        if (mine.contains(emoji)) {
          controller.removeReaction(message.id, emoji);
        } else {
          controller.addReaction(message.id, emoji);
        }
      },
      onReply: () {
        controller.setReplyingTo(message);
        _focusComposer();
      },
      copyText: message.content,
    );
  }

  void _handleSend(TalqController controller) {
    if (_messageController.text.trim().isEmpty) return;
    controller.sendMessage(_messageController.text);
    _messageController.clear();
    _typingThrottle?.cancel();
    Future.delayed(const Duration(milliseconds: 100), _scrollToBottom);
  }

  void _onTextChanged(String text, TalqController controller) {
    if (text.isEmpty) return;
    if (controller.roomId == null) return;

    if (_typingThrottle == null || !_typingThrottle!.isActive) {
      _typingThrottle = Timer(const Duration(seconds: 2), () {});
      controller.sendTyping(controller.roomId!);
    }
  }

  Widget _buildReplyOverlay(TalqController controller, TalqTheme theme) {
    final reply = controller.replyingTo!;
    final senderName =
        reply.senderName ??
        (reply.senderType == models.SenderType.visitor ? 'YOU' : 'AGENT');

    return Container(
      width: double.infinity,
      color: theme.surfaceColor,
      child: IntrinsicHeight(
        child: Row(
          children: [
            // flush accent bar hugging the edge, like WhatsApp's reply strip
            Container(width: 4, color: theme.primaryColor),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      senderName,
                      style: theme.titleStyle.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: theme.primaryColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      switch (reply.contentType) {
                        models.ContentType.image => 'Photo',
                        models.ContentType.pdf => 'Document',
                        models.ContentType.audio => 'Voice message',
                        _ => reply.content,
                      },
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.subtitleStyle.copyWith(
                        fontSize: 14,
                        color: theme.subtitleStyle.color?.withValues(
                          alpha: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 12),
              child: InkWell(
                onTap: () => controller.setReplyingTo(null),
                customBorder: const CircleBorder(),
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.grey.withValues(alpha: 0.5),
                      width: 1.5,
                    ),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: Colors.grey,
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

/// WhatsApp-style swipe-to-reply: the bubble tracks your finger as you pull it
/// right, a reply glyph fades in behind it, and it springs back on release.
/// Pulling past [_triggerAt] fires [onReply] with a single haptic tick.
class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final TalqTheme theme;
  final bool enabled;

  const _SwipeToReply({
    required this.child,
    required this.onReply,
    required this.theme,
    this.enabled = true,
  });

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply>
    with SingleTickerProviderStateMixin {
  static const double _maxDrag = 72;
  static const double _triggerAt = 48;

  double _dragX = 0;
  double _settleFrom = 0;
  bool _armed = false;

  late final AnimationController _return = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  @override
  void initState() {
    super.initState();
    _return.addListener(() {
      final t = Curves.easeOutCubic.transform(_return.value);
      setState(() => _dragX = _settleFrom * (1 - t));
    });
  }

  @override
  void dispose() {
    _return.dispose();
    super.dispose();
  }

  void _onUpdate(DragUpdateDetails d) {
    var next = _dragX + d.delta.dx;
    if (next < 0) next = 0; // right-pull only
    if (next > _maxDrag) {
      next = _maxDrag + (next - _maxDrag) * 0.22; // rubber-band past the max
    }
    setState(() => _dragX = next);

    if (!_armed && _dragX >= _triggerAt) {
      _armed = true;
      HapticFeedback.selectionClick();
    } else if (_armed && _dragX < _triggerAt) {
      _armed = false;
    }
  }

  void _onEnd(DragEndDetails d) {
    final flung = (d.primaryVelocity ?? 0) > 600;
    if (_dragX >= _triggerAt || flung) widget.onReply();
    _settle();
  }

  void _settle() {
    _armed = false;
    if (_dragX == 0) return;
    _settleFrom = _dragX;
    _return.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final progress = (_dragX.abs() / _triggerAt).clamp(0.0, 1.0);
    final accent = widget.theme.primaryColor;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // revealed in the gap as the bubble slides away
        Positioned.fill(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.7 + 0.3 * progress,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: 0.12),
                  ),
                  child: Icon(Icons.reply_rounded, size: 17, color: accent),
                ),
              ),
            ),
          ),
        ),
        GestureDetector(
          onHorizontalDragStart: (_) => _return.stop(),
          onHorizontalDragUpdate: _onUpdate,
          onHorizontalDragEnd: _onEnd,
          onHorizontalDragCancel: _settle,
          child: Transform.translate(
            offset: Offset(_dragX, 0),
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _ChatBubble extends StatelessWidget {
  final models.TalqMessage message;
  final bool isFirstInGroup;
  final bool isLastInGroup;
  final VoidCallback onSwipe;
  final VoidCallback onLongPress;
  final TalqTheme theme;

  /// Rendered inside the long-press overlay: bubble only, no reactions.
  final bool preview;

  const _ChatBubble({
    required this.message,
    required this.theme,
    required this.onSwipe,
    required this.onLongPress,
    this.isFirstInGroup = true,
    this.isLastInGroup = true,
    this.preview = false,
  });

  @override
  Widget build(BuildContext context) {
    if (message.senderType == models.SenderType.system) {
      return _buildSystemMessage();
    }
    final isMe = message.senderType == models.SenderType.visitor;
    final hasAttachment =
        message.fileUrl != null || message.localFilePath != null;
    final isImage = _isImageMessage(message, hasAttachment);
    final isAudio = _isAudioMessage(message, hasAttachment);
    final isDocument = _isDocumentMessage(message, hasAttachment, isImage);
    final attachmentCaption = message.caption;
    final timeStr = DateFormat('jm').format(message.createdAt.toLocal());

    return Padding(
      padding: EdgeInsets.only(
        bottom: isLastInGroup ? 16 : 4,
        top: 0,
        left: isMe ? 48 : 0,
        right: isMe ? 0 : 48,
      ),
      child: Row(
        mainAxisAlignment: isMe
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isMe) ...[
            isLastInGroup ? _buildAvatar() : const SizedBox(width: 36),
            const SizedBox(width: 8),
          ],

          Flexible(
            child: Column(
              crossAxisAlignment: isMe
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onLongPress: onLongPress,
                      child: Column(
                        crossAxisAlignment: isMe
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.70,
                            ),
                            child: Container(
                              padding: isImage
                                  ? const EdgeInsets.all(4)
                                  : const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 12,
                                    ),
                              decoration: BoxDecoration(
                                // A deleted message reads as a hollow "ghost"
                                // bubble rather than a normal filled one.
                                color: message.isDeleted
                                    ? Colors.transparent
                                    : (isMe
                                          ? theme.userBubbleColor
                                          : theme.agentBubbleColor),
                                border: message.isDeleted
                                    ? Border.all(
                                        color: theme.agentTextColor.withValues(
                                          alpha: 0.22,
                                        ),
                                        width: 1,
                                      )
                                    : null,
                                borderRadius: BorderRadius.only(
                                  topLeft: const Radius.circular(20),
                                  topRight: const Radius.circular(20),
                                  bottomLeft: Radius.circular(
                                    !isMe && isLastInGroup ? 4 : 20,
                                  ),
                                  bottomRight: Radius.circular(
                                    isMe && isLastInGroup ? 4 : 20,
                                  ),
                                ),
                                boxShadow: [
                                  // Flat, big-tech chat styling: no coloured glow
                                  // behind the sender bubble, and only a hairline
                                  // lift on the agent bubble so white separates
                                  // from the near-white background.
                                  if (!isMe && !message.isDeleted)
                                    const BoxShadow(
                                      color: Color(0x0A000000),
                                      blurRadius: 2,
                                      offset: Offset(0, 1),
                                    ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (message.replyTo != null)
                                    _buildQuote(context, isMe),

                                  if (message.isDeleted)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.do_not_disturb_on_outlined,
                                          size: 14,
                                          color: theme.agentTextColor
                                              .withValues(alpha: 0.55),
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            'This message was deleted',
                                            style: theme.bodyStyle.copyWith(
                                              color: theme.agentTextColor
                                                  .withValues(alpha: 0.6),
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else if (isImage)
                                    _buildImage(context)
                                  else if (isAudio)
                                    _buildAudio(context, isMe)
                                  else if (isDocument)
                                    _buildPdf(context)
                                  else
                                    Text(
                                      message.content,
                                      style: theme.bodyStyle.copyWith(
                                        color: isMe
                                            ? theme.userTextColor
                                            : theme.agentTextColor,
                                      ),
                                    ),
                                  if (!message.isDeleted &&
                                      (isImage || isDocument) &&
                                      attachmentCaption.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Padding(
                                      // Images have 4px outer padding; add 12px
                                      // to each side so caption matches the 16px
                                      // horizontal padding of a plain text bubble.
                                      padding: isImage
                                          ? const EdgeInsets.fromLTRB(
                                              12,
                                              0,
                                              12,
                                              0,
                                            )
                                          : EdgeInsets.zero,
                                      child: Text(
                                        attachmentCaption,
                                        style: theme.bodyStyle.copyWith(
                                          color: isMe
                                              ? theme.userTextColor
                                              : theme.agentTextColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                  Padding(
                                    padding: isImage
                                        ? const EdgeInsets.fromLTRB(
                                            12,
                                            4,
                                            12,
                                            8,
                                          )
                                        : const EdgeInsets.only(top: 4),
                                    child: Align(
                                      alignment: Alignment.bottomRight,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            (message.editedAt != null &&
                                                        !message.isDeleted
                                                    ? 'edited \u00b7 '
                                                    : '') +
                                                timeStr,
                                            style: theme.timestampStyle
                                                .copyWith(
                                                  color: isMe
                                                      ? theme.userTextColor
                                                            .withValues(
                                                              alpha: 0.7,
                                                            )
                                                      : theme
                                                            .subtitleStyle
                                                            .color,
                                                ),
                                          ),
                                          if (isMe) ...[
                                            const SizedBox(width: 4),
                                            _buildStatusTicks(),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // A deleted message is a hollow outlined bubble, so it gets
                    // no solid tail - that would leave a filled nub hanging off an
                    // empty bubble.
                    if (isLastInGroup &&
                        message.senderType != models.SenderType.system &&
                        !message.isDeleted)
                      Positioned(
                        bottom: 0,
                        right: isMe ? -8 : null,
                        left: !isMe ? -8 : null,
                        child: IgnorePointer(
                          child: CustomPaint(
                            size: const Size(14, 14),
                            painter: _WhatsAppTailPainter(
                              color: isMe
                                  ? theme.userBubbleColor
                                  : theme.agentBubbleColor,
                              isRight: isMe,
                              tailUp: false,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                // Below the tail stack, not inside it: with the reactions in
                // the stack the tail anchored to the chip instead of the bubble.
                if (!preview &&
                    message.reactions.isNotEmpty &&
                    !message.isDeleted)
                  _buildReactionsDisplay(context, isMe),
              ],
            ),
          ),

          if (isMe) const SizedBox(width: 16),
        ],
      ),
    );
  }

  Widget _buildReactionsDisplay(BuildContext context, bool isMe) {
    final entries = message.reactions.entries
        .where((e) => e.value is List && (e.value as List).isNotEmpty)
        .toList();
    if (entries.isEmpty) return const SizedBox.shrink();

    final controller = context.read<TalqController>();
    final me = controller.visitor?.id;

    // Reactions carry user ids only. The visitor is "me"; anyone else is on
    // the workspace side, so show the conversation's agent.
    String? agentAvatar;
    for (final r in controller.rooms) {
      if (r.id == (message.roomId ?? controller.roomId)) {
        agentAvatar = r.assigneeAvatarUrl;
        break;
      }
    }
    agentAvatar ??= message.senderType == models.SenderType.visitor
        ? null
        : message.senderAvatarUrl;
    final first = controller.visitor?.firstName?.trim() ?? '';
    final email = controller.visitor?.email?.trim() ?? '';
    final myInitial = first.isNotEmpty
        ? first[0].toUpperCase()
        : (email.isNotEmpty ? email[0].toUpperCase() : 'Y');

    return Padding(
      // keep clear of the tail on the outer edge
      padding: EdgeInsets.only(top: 4, left: isMe ? 0 : 6, right: isMe ? 6 : 0),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        alignment: isMe ? WrapAlignment.end : WrapAlignment.start,
        children: [
          for (final e in entries)
            _ReactionPill(
              emoji: e.key,
              reactors: [
                for (final id in (e.value as List).cast<String>())
                  _Reactor(
                    isMe: id == me,
                    avatarUrl: id == me ? null : agentAvatar,
                    initial: myInitial,
                  ),
              ],
              mine: me != null && (e.value as List).contains(me),
              accent: theme.primaryColor,
              // visitors react to the agent's messages only
              onTap: isMe
                  ? null
                  : () {
                      HapticFeedback.lightImpact();
                      final mine = me != null && (e.value as List).contains(me);
                      if (mine) {
                        controller.removeReaction(message.id, e.key);
                      } else {
                        controller.addReaction(message.id, e.key);
                      }
                    },
            ),
        ],
      ),
    );
  }

  Widget _buildQuote(BuildContext context, bool isMe) {
    final quote = message.replyTo!;
    final quoteHasAttachment =
        quote.fileUrl != null || quote.localFilePath != null;
    final quoteIsImage = _isImageMessage(quote, quoteHasAttachment);
    final quoteIsDocument = _isDocumentMessage(
      quote,
      quoteHasAttachment,
      quoteIsImage,
    );
    final senderName =
        quote.senderName ??
        (quote.senderType == models.SenderType.visitor ? 'VISITOR' : 'AGENT');

    final accent = isMe ? Colors.white : theme.primaryColor;
    final label = quote.senderType == models.SenderType.visitor
        ? 'You'
        : senderName;

    // Dashboard style: a soft rounded panel with a free-standing accent bar
    // inside it, not a left border (which the corner radius bends).
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
      decoration: BoxDecoration(
        color: isMe
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3,
              decoration: BoxDecoration(
                color: isMe ? Colors.white.withValues(alpha: 0.75) : accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.reply_rounded, size: 14, color: accent),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.titleStyle.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    quoteIsImage
                        ? 'Sent an image'
                        : quoteIsDocument
                        ? 'Sent a document'
                        : quote.content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.subtitleStyle.copyWith(
                      fontSize: 13,
                      height: 1.3,
                      color: isMe
                          ? Colors.white.withValues(alpha: 0.85)
                          : theme.subtitleStyle.color?.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvatar() {
    return TalqAvatar(
      imageUrl: message.senderAvatarUrl,
      senderType: message.senderType,
      radius: 16,
    );
  }

  Widget _buildSystemMessage() {
    final isReassignment = message.content.startsWith('Reassigned to');
    final timeStr = DateFormat(
      'MMM d, h:mm a',
    ).format(message.createdAt.toLocal());

    if (isReassignment) {
      final agentName = message.content
          .replaceFirst('Reassigned to', '')
          .trim();
      final accent = theme.primaryColor;
      final hasAvatar =
          message.senderAvatarUrl != null &&
          message.senderAvatarUrl!.isNotEmpty;

      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 10, 16, 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: accent.withValues(alpha: 0.18),
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.03),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: hasAvatar
                          ? null
                          : LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                accent.withValues(alpha: 0.95),
                                accent.withValues(alpha: 0.65),
                              ],
                            ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.25),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: hasAvatar
                        ? ClipOval(
                            child: TalqAvatar(
                              imageUrl: message.senderAvatarUrl,
                              senderType: models.SenderType.agent,
                              radius: 16,
                            ),
                          )
                        : const Icon(
                            Icons.waving_hand_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              package: 'talq_flutter',
                              fontSize: 12,
                              height: 1.25,
                            ),
                            children: [
                              TextSpan(
                                text: 'You\u2019re now chatting with ',
                                style: TextStyle(
                                  color: Colors.grey[600],
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              TextSpan(
                                text: agentName.isEmpty
                                    ? 'a new agent'
                                    : agentName,
                                style: TextStyle(
                                  color: accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          softWrap: true,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          timeStr,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            package: 'talq_flutter',
                            fontSize: 10.5,
                            color: Colors.grey[400],
                            fontWeight: FontWeight.w500,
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
      );
    }

    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 16),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: theme.backgroundColor,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          message.content,
          style: theme.subtitleStyle.copyWith(fontSize: 11),
        ),
      ),
    );
  }

  Widget _buildImage(BuildContext context) {
    const double maxHeight = 280;
    const double minHeight = 100;

    Widget imageWidget;
    if (message.localFilePath != null &&
        File(message.localFilePath!).existsSync()) {
      imageWidget = Image.file(
        File(message.localFilePath!),
        width: double.infinity,
        fit: BoxFit.cover,
      );
    } else if (message.fileUrl != null && message.fileUrl!.isNotEmpty) {
      imageWidget = RetryingCachedImage(
        url: message.fileUrl!,
        fit: BoxFit.cover,
        width: double.infinity,
        placeholderBuilder: (context) => Container(
          width: double.infinity,
          height: 180,
          color: Colors.grey[100],
          child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
        failedBuilder: (context) => Container(
          width: double.infinity,
          height: 140,
          color: Colors.grey[100],
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.broken_image_rounded,
                color: Colors.grey[400],
                size: 48,
              ),
              const SizedBox(height: 8),
              Text(
                'Image unavailable',
                style: TextStyle(
                  fontFamily: 'Inter',
                  package: 'talq_flutter',
                  color: Colors.grey[500],
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.refresh_rounded,
                    size: 14,
                    color: Colors.grey[600],
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Tap to retry',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      package: 'talq_flutter',
                      color: Colors.grey[600],
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    } else {
      imageWidget = Container(
        width: double.infinity,
        height: 140,
        color: Colors.grey[100],
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.image_not_supported_rounded,
              color: Colors.grey[500],
              size: 44,
            ),
            const SizedBox(height: 6),
            Text(
              'Image unavailable',
              style: TextStyle(
                fontFamily: 'Inter',
                package: 'talq_flutter',
                color: Colors.grey[600],
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: GestureDetector(
        onTap: () {
          if (!message.isUploading &&
              (message.fileUrl != null || message.localFilePath != null)) {
            Navigator.push(
              context,
              TalqPageRoute(
                builder: (context) => MediaViewerPage(
                  url: message.fileUrl,
                  localPath: message.localFilePath,
                  contentType: message.contentType,
                  fileName: message.fileName ?? 'Image',
                ),
              ),
            );
          }
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxHeight: maxHeight,
            minHeight: minHeight,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              imageWidget,
              if (message.isUploading)
                Positioned.fill(
                  child: Container(
                    color: Colors.black26,
                    child: const Center(
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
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

  Widget _buildAudio(BuildContext context, bool isMe) {
    final url = message.fileUrl ?? message.localFilePath;
    if (url == null || url.isEmpty || message.isUploading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  isMe ? theme.userTextColor : theme.primaryColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Voice message',
              style: theme.bodyStyle.copyWith(
                color: isMe ? theme.userTextColor : theme.agentTextColor,
              ),
            ),
          ],
        ),
      );
    }
    return TalqAudioPlayer(
      key: ValueKey('audio-${message.id}'),
      url: url,
      theme: theme,
      isMine: isMe,
    );
  }

  Widget _buildPdf(BuildContext context) {
    final isMe = message.senderType == models.SenderType.visitor;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isMe
            ? theme.userBubbleColor.withValues(alpha: 0.1)
            : theme.primaryColor.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: () {
          if (!message.isUploading &&
              (message.fileUrl != null || message.localFilePath != null)) {
            Navigator.push(
              context,
              TalqPageRoute(
                builder: (context) => MediaViewerPage(
                  url: message.fileUrl,
                  localPath: message.localFilePath,
                  contentType: message.contentType,
                  fileName: message.fileName ?? 'Document.pdf',
                ),
              ),
            );
          }
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            FutureBuilder<PdfMetadata?>(
              future: (message.localFilePath != null || message.fileUrl != null)
                  ? PdfThumbnailHelper.getMetadata(
                      message.localFilePath ?? message.fileUrl!,
                    )
                  : Future.value(null),
              builder: (context, snapshot) {
                final metadata = snapshot.data;
                final thumbnail = metadata?.thumbnail;

                final sizeStr = metadata != null
                    ? (metadata.fileSize < 1024 * 1024
                          ? '${(metadata.fileSize / 1024).toStringAsFixed(1)} KB'
                          : '${(metadata.fileSize / (1024 * 1024)).toStringAsFixed(1)} MB')
                    : '';
                final pagesStr = metadata != null
                    ? '${metadata.pageCount} ${metadata.pageCount == 1 ? 'page' : 'pages'}'
                    : '';

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (thumbnail != null)
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(12),
                        ),
                        child: Image.file(
                          thumbnail,
                          height: 120,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(
                            Icons.picture_as_pdf,
                            color: Colors.redAccent,
                            size: 32,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  message.fileName ?? 'Document.pdf',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.bodyStyle.copyWith(
                                    color: isMe
                                        ? theme.userTextColor
                                        : theme.agentTextColor,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (metadata != null)
                                  Text(
                                    '$pagesStr • $sizeStr',
                                    style: theme.bodyStyle.copyWith(
                                      fontSize: 11,
                                      color:
                                          (isMe
                                                  ? theme.userTextColor
                                                  : theme.agentTextColor)
                                              .withValues(alpha: 0.6),
                                    ),
                                  )
                                else if (message.isUploading)
                                  Text(
                                    'Uploading...',
                                    style: theme.bodyStyle.copyWith(
                                      fontSize: 11,
                                      color:
                                          (isMe
                                                  ? theme.userTextColor
                                                  : theme.agentTextColor)
                                              .withValues(alpha: 0.6),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  bool _isImageMessage(models.TalqMessage target, bool hasAttachment) {
    if (target.contentType == models.ContentType.image) {
      return true;
    }
    if (!hasAttachment) {
      return false;
    }

    final source =
        (target.fileName ?? target.fileUrl ?? target.localFilePath)
            ?.toLowerCase() ??
        '';
    final normalizedSource = source.split('?').first.split('#').first;

    return normalizedSource.endsWith('.jpg') ||
        normalizedSource.endsWith('.jpeg') ||
        normalizedSource.endsWith('.png') ||
        normalizedSource.endsWith('.gif') ||
        normalizedSource.endsWith('.webp') ||
        normalizedSource.contains('/images/');
  }

  bool _isDocumentMessage(
    models.TalqMessage target,
    bool hasAttachment,
    bool isImage,
  ) {
    if (target.contentType == models.ContentType.pdf) {
      return true;
    }
    if (_isAudioMessage(target, hasAttachment)) {
      return false;
    }
    return hasAttachment && !isImage;
  }

  bool _isAudioMessage(models.TalqMessage target, bool hasAttachment) {
    if (target.contentType == models.ContentType.audio) {
      return true;
    }
    if (!hasAttachment) {
      return false;
    }
    final source =
        (target.fileName ?? target.fileUrl ?? target.localFilePath)
            ?.toLowerCase() ??
        '';
    final normalized = source.split('?').first.split('#').first;
    return normalized.endsWith('.m4a') ||
        normalized.endsWith('.mp3') ||
        normalized.endsWith('.aac') ||
        normalized.endsWith('.wav') ||
        normalized.endsWith('.ogg') ||
        normalized.endsWith('.opus') ||
        normalized.endsWith('.webm') ||
        normalized.contains('/audio/');
  }

  Widget _buildStatusTicks() {
    if (message.isUploading) {
      return const SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(
          strokeWidth: 1.5,
          color: Colors.white70,
        ),
      );
    }
    if (message.isRead) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(Icons.done_all, size: 14, color: theme.readTickColor)],
      );
    } else if (message.isDelivered) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.done_all, size: 14, color: theme.deliveredTickColor),
        ],
      );
    } else {
      return Icon(Icons.done, size: 14, color: theme.sentTickColor);
    }
  }
}

class _MessageGroup {
  final DateTime date;
  final List<models.TalqMessage> messages;

  _MessageGroup({required this.date, required this.messages});
}

class _Reactor {
  final bool isMe;
  final String? avatarUrl;
  final String initial;
  const _Reactor({
    required this.isMe,
    required this.avatarUrl,
    required this.initial,
  });
}

/// Emoji plus who reacted (the agent's avatar, or your initial), as on the
/// dashboard.
class _ReactionPill extends StatelessWidget {
  final String emoji;
  final List<_Reactor> reactors;
  final bool mine;
  final Color accent;
  final VoidCallback? onTap;

  const _ReactionPill({
    required this.emoji,
    required this.reactors,
    required this.mine,
    required this.accent,
    required this.onTap,
  });

  Widget _avatar(_Reactor r) {
    const size = 16.0;
    if (r.isMe || r.avatarUrl == null || r.avatarUrl!.isEmpty) {
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: r.isMe ? accent : const Color(0xFFB0B4BC),
          shape: BoxShape.circle,
        ),
        clipBehavior: Clip.antiAlias,
        child: r.isMe
            ? Text(
                r.initial,
                style: const TextStyle(
                  fontFamily: 'Inter',
                  package: 'talq_flutter',
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1,
                ),
              )
            : const Icon(Icons.person, size: 11, color: Colors.white),
      );
    }
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: r.avatarUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorWidget: (_, __, ___) => Container(
          width: size,
          height: size,
          color: const Color(0xFFB0B4BC),
          child: const Icon(Icons.person, size: 11, color: Colors.white),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = reactors.take(3).toList();
    final extra = reactors.length - shown.length;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.fromLTRB(7, 3, 5, 3),
        decoration: BoxDecoration(
          color: mine ? accent.withValues(alpha: 0.10) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: mine
                ? accent.withValues(alpha: 0.45)
                : Colors.black.withValues(alpha: 0.06),
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0F000000),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: talqEmojiStyle(13)),
            const SizedBox(width: 4),
            SizedBox(
              width: 18.0 + (shown.length - 1) * 11.0,
              height: 18,
              child: Stack(
                children: [
                  for (var i = 0; i < shown.length; i++)
                    Positioned(
                      left: i * 11.0,
                      // The white ring is drawn as a clipped circle rather than
                      // a border: a bordered box left the avatar's corners
                      // showing, so it read as a rounded square.
                      child: Container(
                        width: 18,
                        height: 18,
                        padding: const EdgeInsets.all(1),
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ClipOval(child: _avatar(shown[i])),
                      ),
                    ),
                ],
              ),
            ),
            if (extra > 0) ...[
              const SizedBox(width: 3),
              Text(
                '+$extra',
                style: TextStyle(
                  fontFamily: 'Inter',
                  package: 'talq_flutter',
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: mine ? accent : Colors.black.withValues(alpha: 0.6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WhatsAppTailPainter extends CustomPainter {
  final Color color;
  final bool isRight;
  final bool tailUp;

  _WhatsAppTailPainter({
    required this.color,
    required this.isRight,
    this.tailUp = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final w = size.width;
    final h = size.height;
    final path = Path();

    if (isRight) {
      if (tailUp) {
        path.moveTo(0, h);
        path.lineTo(0, 0);
        path.quadraticBezierTo(w * 0.7, 0, w, h * 0.45);
        path.quadraticBezierTo(w * 0.45, h * 0.85, 0, h);
      } else {
        path.moveTo(0, 0);
        path.quadraticBezierTo(w * 0.45, h * 0.15, w, h * 0.55);
        path.quadraticBezierTo(w * 0.7, h, 0, h);
        path.lineTo(0, 0);
      }
    } else {
      if (tailUp) {
        path.moveTo(w, h);
        path.lineTo(w, 0);
        path.quadraticBezierTo(w * 0.3, 0, 0, h * 0.45);
        path.quadraticBezierTo(w * 0.55, h * 0.85, w, h);
      } else {
        path.moveTo(w, 0);
        path.quadraticBezierTo(w * 0.55, h * 0.15, 0, h * 0.55);
        path.quadraticBezierTo(w * 0.3, h, w, h);
        path.lineTo(w, 0);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
