import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../state/talq_controller.dart';

/// Tells the agent helping a customer which screen of your app they are on.
///
/// ```dart
/// MaterialApp(navigatorObservers: [TalqScreenObserver()])
/// ```
///
/// Only the screen's name is sent, never what is on it. Pages without a name,
/// dialogs and sheets are left out. With a router that has tabs, call
/// `TalqChat.screen` when its page changes instead: tabs do not reach an
/// observer.
class TalqScreenObserver extends NavigatorObserver {
  /// Gives a page another name, or null to leave it out.
  final String? Function(String name) rename;

  TalqScreenObserver({this.rename = titleOf});

  /// "vas.airtime_purchase" and "/vas/airtimePurchase/:id" both become
  /// "Vas airtime purchase".
  static String? titleOf(String name) {
    final words = name
        .split('?')
        .first
        .split('/')
        .where((part) => !part.startsWith(':'))
        .join(' ')
        .replaceAllMapped(
          RegExp('([a-z0-9])([A-Z])'),
          (match) => '${match[1]} ${match[2]!.toLowerCase()}',
        )
        .split(RegExp(r'[\s._-]+'))
        .where((word) => word.isNotEmpty)
        .join(' ');
    if (words.isEmpty) return null;
    return words[0].toUpperCase() + words.substring(1);
  }

  void _show(Route<dynamic>? route) {
    final name = route is PageRoute ? route.settings.name : null;
    final context = navigator?.context;
    if (name == null || context == null || !context.mounted) return;
    final title = name == '/' ? 'Home' : name;
    final shown = rename(title);
    if (shown != null) context.read<TalqController>().showScreen(shown);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _show(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _show(previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute?.isCurrent ?? false) _show(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute?.isCurrent ?? false) _show(newRoute);
  }
}
