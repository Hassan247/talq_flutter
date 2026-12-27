import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';

import '../bloc/talq_bloc.dart';
import '../core/talq_client.dart';
import '../state/talq_controller.dart';
import 'in_app_notification.dart';

class TalqSdkScope extends StatefulWidget {
  final TalqClient client;
  final Widget child;
  final bool provideBloc;
  final TalqController? controller;

  /// Whether to show in-app notification banners for new messages.
  /// Defaults to true. Set to false if the host app handles notifications.
  final bool showInAppNotifications;

  /// Whether to use the chat written for the phone itself, where there is one
  /// (now: iPhone, from iOS 15). Set to false to keep the Dart pages there too.
  final bool useNativeChat;

  /// Asked for a token your server signed, each time the chat signs the
  /// customer in. See "Signed-in customers" in the README. Return null when there
  /// is none, to go by the email alone. Throw when it could not be fetched, and
  /// the chat tries again by itself.
  final Future<String?> Function()? identityToken;

  const TalqSdkScope({
    super.key,
    required this.client,
    required this.child,
    this.provideBloc = true,
    this.controller,
    this.showInAppNotifications = true,
    this.useNativeChat = true,
    this.identityToken,
  });

  @override
  State<TalqSdkScope> createState() => _TalqSdkScopeState();
}

class _TalqSdkScopeState extends State<TalqSdkScope>
    with WidgetsBindingObserver {
  late final TalqController _controller;
  late final bool _ownsController;
  TalqBloc? _bloc;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller =
        widget.controller ??
        TalqController(
          widget.client,
          useNativeChat: widget.useNativeChat,
          showNativeBanners: widget.showInAppNotifications,
          identityToken: widget.identityToken == null
              ? null
              : () async => widget.identityToken?.call(),
        );
    if (widget.provideBloc) {
      _bloc = TalqBloc(controller: _controller);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _controller.setLifecycleState(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_bloc != null) {
      unawaited(_bloc!.close());
    }
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget innerChild = widget.child;

    if (widget.showInAppNotifications && !_controller.usesNativeChat) {
      innerChild = TalqInAppNotification(child: innerChild);
    }

    final child = ChangeNotifierProvider<TalqController>.value(
      value: _controller,
      child: innerChild,
    );

    if (_bloc == null) {
      return child;
    }

    return BlocProvider<TalqBloc>.value(value: _bloc!, child: child);
  }
}
