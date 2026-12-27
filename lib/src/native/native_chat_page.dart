import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/talq_controller.dart';

/// Stands in for the Dart pages where the native chat is used: opens it, and
/// leaves the navigator again behind it.
class NativeChatPage extends StatefulWidget {
  const NativeChatPage({super.key});

  @override
  State<NativeChatPage> createState() => _NativeChatPageState();
}

class _NativeChatPageState extends State<NativeChatPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    final navigator = Navigator.maybeOf(context);
    try {
      await context.read<TalqController>().openNativeChat(
        brightness: Theme.of(context).brightness,
      );
    } finally {
      // Nobody sees it go: the chat is over it by now.
      if (mounted && route != null && !route.isFirst && route.isActive) {
        navigator?.removeRoute(route);
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: Theme.of(context).scaffoldBackgroundColor);
}
