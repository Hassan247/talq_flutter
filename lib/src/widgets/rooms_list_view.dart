import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

import '../native/native_chat_page.dart';
import '../state/talq_controller.dart';
import '../theme/talq_theme.dart';
import 'faq_list_section.dart';
import 'messages_list_view.dart';
import 'shared_widgets.dart';
import 'shimmer_skeleton.dart';
import 'start_conversation_card.dart';

/// The chat's home page. Where the phone's own chat is used, showing this opens
/// it instead.
class RoomsListView extends StatelessWidget {
  final TalqTheme theme;

  const RoomsListView({super.key, this.theme = const TalqTheme()});

  @override
  Widget build(BuildContext context) =>
      context.read<TalqController>().usesNativeChat
      ? const NativeChatPage()
      : const _RoomsPage();
}

class _RoomsPage extends StatefulWidget {
  const _RoomsPage();

  @override
  State<_RoomsPage> createState() => _RoomsPageState();
}

class _RoomsPageState extends State<_RoomsPage> {
  @override
  void initState() {
    super.initState();
    // Force light status-bar icons immediately on Android. AnnotatedRegion
    // alone doesn't always apply on the first frame when the SDK is opened
    // as a modal/bottom sheet, leaving the host app's status bar style
    // visible behind the purple hero until the user navigates.
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bootstrapHomeData();
    });
  }

  Future<void> _bootstrapHomeData() async {
    final controller = context.read<TalqController>();

    // Does nothing when the host app has already signed the customer in.
    final wasReady = controller.isReady;
    await controller.initialize();
    if (!mounted) return;
    if (wasReady) unawaited(controller.fetchRooms());

    // FAQs come with the sign-in; only fetch them if they are missing.
    if (controller.isReady && controller.faqs.isEmpty) {
      unawaited(controller.fetchFaqs(reload: true));
    }
  }

  Future<void> _handleHomeRefresh(TalqController controller) async {
    await Future.wait<void>([
      controller.fetchRooms(resetVisibleWindow: true),
      controller.fetchFaqs(reload: true),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<TalqController>();
    final theme = controller.theme;
    final mediaQuery = MediaQuery.of(context);
    final headerHeight = mediaQuery.padding.top + 360;

    return DefaultTextStyle.merge(
      style: const TextStyle(fontFamily: 'Inter', package: 'talq_flutter'),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: theme.backgroundColor,
          body: Stack(
            children: [
              _buildAmbientBackground(theme),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: headerHeight,
                child: _buildHeroHeader(context, controller, theme),
              ),
              Positioned.fill(
                top: mediaQuery.padding.top + 238,
                child: !controller.hasWorkspace
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(18, 28, 18, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ConversationCardSkeleton(
                              baseColor: Colors.white.withValues(alpha: 0.18),
                              highlightColor: Colors.white.withValues(
                                alpha: 0.32,
                              ),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => _handleHomeRefresh(controller),
                        color: theme.primaryColor,
                        backgroundColor: theme.surfaceColor,
                        edgeOffset: 8,
                        displacement: 24,
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            18,
                            14,
                            18,
                            mediaQuery.padding.bottom + 34,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 14),
                              if (controller
                                      .workspace
                                      ?.showStartConversationCard ??
                                  true) ...[
                                StartConversationCard(
                                  theme: theme,
                                  controller: controller,
                                ),
                                const SizedBox(height: 16),
                              ],
                              _buildMessagesSection(context, theme, controller),
                              const SizedBox(height: 20),
                              FAQListSection(theme: theme),
                              const SizedBox(height: 28),
                              _buildPoweredByTalq(theme),
                            ],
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

  /// Subtle vendor attribution at the foot of the home screen — the
  /// conventional spot for live-chat branding: seen on every open without
  /// crowding the conversation thread or competing with the composer.
  Widget _buildPoweredByTalq(TalqTheme theme) {
    final muted = theme.subtitleStyle.color?.withValues(alpha: 0.5);
    const base = TextStyle(
      fontFamily: 'Inter',
      package: 'talq_flutter',
      fontSize: 12,
    );
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Powered by',
            style: base.copyWith(fontWeight: FontWeight.w500, color: muted),
          ),
          const SizedBox(width: 5),
          SvgPicture.asset(
            'assets/icons/talq-logo-mono.svg',
            package: 'talq_flutter',
            height: 14,
            width: 14,
            colorFilter: muted == null
                ? null
                : ColorFilter.mode(muted, BlendMode.srcIn),
          ),
          const SizedBox(width: 3),
          Text(
            'Talq',
            style: base.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.1,
              color: muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAmbientBackground(TalqTheme theme) {
    return Positioned.fill(
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(theme.primaryColor, Colors.white, 0.86)!,
              theme.backgroundColor,
            ],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              top: -130,
              right: -80,
              child: _buildAmbientBlob(
                color: Color.lerp(theme.primaryColor, Colors.white, 0.65)!,
                size: 250,
              ),
            ),
            Positioned(
              top: 220,
              left: -95,
              child: _buildAmbientBlob(
                color: Color.lerp(theme.primaryColor, Colors.white, 0.82)!,
                size: 210,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAmbientBlob({required Color color, required double size}) {
    return ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }

  Widget _buildHeroHeader(
    BuildContext context,
    TalqController controller,
    TalqTheme theme,
  ) {
    final mediaQuery = MediaQuery.of(context);
    final welcome = controller.workspace?.welcomeMessage;
    final hasWelcome = welcome != null && welcome.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(theme.primaryColor, Colors.black, 0.08)!,
            Color.lerp(theme.primaryColor, Colors.black, 0.34)!,
          ],
        ),
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(42),
          bottomRight: Radius.circular(42),
        ),
        boxShadow: [
          BoxShadow(
            color: Color.lerp(
              theme.primaryColor,
              Colors.black,
              0.45,
            )!.withValues(alpha: 0.24),
            blurRadius: 26,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            top: -120,
            right: -50,
            child: _buildAmbientBlob(
              color: Colors.white.withValues(alpha: 0.14),
              size: 230,
            ),
          ),
          Positioned(
            bottom: -90,
            left: -30,
            child: _buildAmbientBlob(
              color: Colors.white.withValues(alpha: 0.09),
              size: 190,
            ),
          ),
          Padding(
            padding: EdgeInsets.only(
              top: mediaQuery.padding.top + 8,
              left: 20,
              right: 20,
              bottom: 30,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildWorkspaceBrand(controller, theme),
                    Material(
                      color: theme.userTextColor.withValues(alpha: 0.14),
                      shape: const CircleBorder(),
                      child: InkWell(
                        onTap: () => Navigator.pop(context),
                        customBorder: const CircleBorder(),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Icon(
                            Icons.close_rounded,
                            color: theme.userTextColor,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 34),
                Text(
                  hasWelcome
                      ? welcome
                      : 'Hello there! How can we help you today?',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    package: 'talq_flutter',
                    color: theme.userTextColor,
                    fontSize: 35,
                    fontWeight: FontWeight.w800,
                    height: 1.08,
                    letterSpacing: -1.0,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  controller.workspace?.heroSubtitle ??
                      'Ask a question, check previous chats, or browse quick answers.',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    package: 'talq_flutter',
                    color: theme.userTextColor.withValues(alpha: 0.78),
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                    letterSpacing: -0.1,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspaceBrand(TalqController controller, TalqTheme theme) {
    final logoUrl =
        controller.workspace?.talqLogoUrl ?? controller.workspace?.logoUrl;

    if (logoUrl != null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 36, maxWidth: 180),
        child: CachedNetworkImage(
          imageUrl: logoUrl,
          fit: BoxFit.contain,
          alignment: Alignment.centerLeft,
          placeholder: (context, url) => const SizedBox(height: 36),
          errorWidget: (context, url, error) => SvgPicture.asset(
            'assets/images/monosend_logo.svg',
            package: 'talq_flutter',
            height: 36,
            colorFilter: ColorFilter.mode(theme.userTextColor, BlendMode.srcIn),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.forum_rounded, color: theme.userTextColor, size: 28),
        const SizedBox(width: 10),
        Text(
          'Talq',
          style: TextStyle(
            fontFamily: 'Inter',
            package: 'talq_flutter',
            color: theme.userTextColor,
            fontSize: 24,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.6,
          ),
        ),
      ],
    );
  }

  Widget _buildMessagesSection(
    BuildContext context,
    TalqTheme theme,
    TalqController controller,
  ) {
    final unreadTotal = controller.rooms.fold<int>(
      0,
      (sum, room) => sum + room.visitorUnreadCount,
    );

    final subtitle = unreadTotal > 0
        ? '$unreadTotal unread message${unreadTotal > 1 ? 's' : ''} waiting'
        : 'Continue previous conversations';

    return Container(
      decoration: BoxDecoration(
        color: theme.surfaceColor,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.8),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.cardShadowColor.withValues(alpha: 0.1),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              TalqPageRoute(builder: (_) => const MessagesListView()),
            );
          },
          borderRadius: BorderRadius.circular(28),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.lerp(theme.primaryColor, Colors.white, 0.15)!,
                        Color.lerp(theme.primaryColor, Colors.black, 0.18)!,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: theme.primaryColor.withValues(alpha: 0.25),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: SvgPicture.asset(
                      'assets/icons/messages.svg',
                      package: 'talq_flutter',
                      colorFilter: ColorFilter.mode(
                        theme.userTextColor,
                        BlendMode.srcIn,
                      ),
                      width: 22,
                      height: 22,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Messages',
                        style: theme.titleStyle.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: theme.subtitleStyle.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: theme.subtitleStyle.color?.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (unreadTotal > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: theme.unreadBadgeColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      unreadTotal > 99 ? '99+' : '$unreadTotal',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        package: 'talq_flutter',
                        color: theme.unreadTextColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  color: theme.subtitleStyle.color?.withValues(alpha: 0.42),
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
