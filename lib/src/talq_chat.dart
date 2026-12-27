import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'state/talq_controller.dart';
import 'theme/talq_theme.dart';
import 'widgets/chat_view.dart';
import 'widgets/rooms_list_view.dart';

/// Opens the chat, whichever one this phone uses.
abstract final class TalqChat {
  /// Shows the chat over the app. [roomId] opens one conversation, as from a
  /// push message.
  static Future<void> open(
    BuildContext context, {
    String? roomId,
    TalqTheme theme = const TalqTheme(),
  }) async {
    final controller = context.read<TalqController>();
    if (controller.usesNativeChat) {
      await controller.openNativeChat(
        roomId: roomId,
        brightness: Theme.of(context).brightness,
      );
      return;
    }
    final navigator = Navigator.of(context, rootNavigator: true);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => RoomsListView(theme: theme)),
    );
    if (roomId == null || roomId.isEmpty) return;
    controller.fetchMessages(roomId: roomId);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => TalqView(theme: theme)),
    );
  }

  /// Takes the chat away, as when your app locks itself. Only needed where the
  /// chat is not one of the navigator's own pages.
  static Future<void> close(BuildContext context) async =>
      context.read<TalqController>().closeNativeChat();

  /// The customer opened this screen of your app, as "Send money". The agent
  /// helping them sees where they are, and where they were. Send only the
  /// screen's name: never amounts, or what the customer typed.
  ///
  /// `TalqScreenObserver` does this by itself for a plain navigator.
  static void screen(BuildContext context, String name) =>
      context.read<TalqController>().showScreen(name);

  /// The conversation a push message is about, or null when it is not from
  /// Talq.
  static String? roomIdFrom(Map<String, dynamic> data) {
    for (final key in const ['talq_room_id', 'roomId']) {
      final value = data[key];
      if (value is String && value.isNotEmpty) return value;
    }
    return null;
  }
}
