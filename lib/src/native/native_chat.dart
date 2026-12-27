import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/auth_manager.dart';

/// The chat written for the phone itself, in Swift for iPhone and in Kotlin for
/// Android. It takes the place of everything the Dart side does.
class NativeChat {
  static const MethodChannel channel = MethodChannel('app.usetalq/talq');

  static bool get isAvailable =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  final ValueNotifier<int> unread = ValueNotifier<int>(0);
  final Future<String?> Function()? identityToken;
  void Function(String message)? onError;
  void Function(String hex)? onBrandColor;
  VoidCallback? onClosed;

  late final Future<void> _configured;

  NativeChat({
    required String apiKey,
    required String httpUrl,
    required bool showsBanners,
    this.identityToken,
  }) {
    channel.setMethodCallHandler(_heard);
    _configured = _configure({
      'apiKey': apiKey,
      'server': serverOf(httpUrl),
      'banners': showsBanners,
      'asksForIdentity': identityToken != null,
    });
  }

  /// The address without its /graphql, which the native side adds itself.
  @visibleForTesting
  static String serverOf(String httpUrl) {
    final url = Uri.parse(httpUrl);
    final parts = [...url.pathSegments.where((part) => part.isNotEmpty)];
    if (parts.isNotEmpty && parts.last == 'graphql') parts.removeLast();
    return Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
      pathSegments: parts,
    ).toString();
  }

  Future<void> _configure(Map<String, Object?> values) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      // the native side can't read what the Dart chat kept
      values['earlierDeviceId'] = await AuthManager.savedDeviceId();
    }
    unread.value =
        await channel.invokeMethod<int>('configure', values) ?? unread.value;
  }

  Future<dynamic> _heard(MethodCall call) async {
    switch (call.method) {
      case 'unread':
        unread.value = call.arguments as int? ?? 0;
      case 'brandColor':
        onBrandColor?.call(call.arguments as String? ?? '');
      case 'identityToken':
        return identityToken?.call();
      case 'closed':
        onClosed?.call();
      case 'error':
        final error = call.arguments as Map<Object?, Object?>?;
        onError?.call(error?['message'] as String? ?? '');
    }
  }

  Future<T?> _tell<T>(String method, [Map<String, Object?>? values]) async {
    await _configured;
    return channel.invokeMethod<T>(method, values);
  }

  Future<void> identify({
    String? firstName,
    String? lastName,
    String? email,
    Map<String, dynamic>? metadata,
    String? pushToken,
  }) => _tell('identify', {
    'firstName': firstName,
    'lastName': lastName,
    'email': email,
    'metadata': metadata?.map((key, value) => MapEntry(key, '$value')),
    'pushToken': pushToken,
  });

  /// Done once the chat covers the app. False when it could not be shown.
  Future<bool> open({String? roomId, Brightness? brightness}) async =>
      await _tell<bool>('open', {
        'roomId': roomId,
        'appearance': brightness?.name,
      }) ??
      false;

  Future<void> screen(String name) => _tell('screen', {'name': name});
  Future<void> close() => _tell('close');
  Future<void> refresh() => _tell('refresh');
  Future<void> reset() => _tell('reset');

  void dispose() {
    channel.setMethodCallHandler(null);
    unread.dispose();
  }
}
