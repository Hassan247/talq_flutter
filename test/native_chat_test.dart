import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:talq_flutter/src/native/native_chat.dart';
import 'package:talq_flutter/talq_flutter.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  var opens = true;

  setUp(() {
    calls.clear();
    opens = true;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => call.method == 'read' ? 'old-phone' : null,
    );
    messenger.setMockMethodCallHandler(NativeChat.channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'configure' => 2,
        'open' => opens,
        _ => null,
      };
    });
  });

  Future<void> fromPhone(String method, [Object? value]) =>
      messenger.handlePlatformMessage(
        NativeChat.channel.name,
        NativeChat.channel.codec.encodeMethodCall(MethodCall(method, value)),
        (_) {},
      );

  Future<BuildContext> show(WidgetTester tester, {bool native = true}) async {
    late BuildContext inside;
    await tester.pumpWidget(
      TalqSdkScope(
        client: TalqClient(
          apiKey: 'lc_test',
          httpUrl: 'http://localhost:4599/graphql',
        ),
        useNativeChat: native,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) {
              inside = context;
              return const Text('The app');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return inside;
  }

  Map<Object?, Object?> sent(String method) =>
      calls.lastWhere((call) => call.method == method).arguments as Map;

  const phones = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  test('the chat gets the token the app signed', () async {
    final native = NativeChat(
      apiKey: 'lc_test',
      httpUrl: 'http://localhost:4599/graphql',
      showsBanners: true,
      identityToken: () async => 'signed',
    );
    addTearDown(native.dispose);
    final codec = NativeChat.channel.codec;
    Object? answer;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          NativeChat.channel.name,
          codec.encodeMethodCall(const MethodCall('identityToken')),
          (data) => answer = codec.decodeEnvelope(data!),
        );
    expect(answer, 'signed');
    expect(sent('configure')['asksForIdentity'], isTrue);
  });

  test('the server is the address without /graphql', () {
    expect(
      NativeChat.serverOf('https://talq-backend.fly.dev/graphql'),
      'https://talq-backend.fly.dev',
    );
    expect(
      NativeChat.serverOf('http://localhost:4599/api/graphql/'),
      'http://localhost:4599/api',
    );
  });

  testWidgets('sets up, signs in and counts unread', (tester) async {
    final context = await show(tester);
    final controller = context.read<TalqController>();
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    expect(sent('configure'), {
      'apiKey': 'lc_test',
      'server': 'http://localhost:4599',
      'banners': true,
      'asksForIdentity': false,
      // so nobody loses their chats in the update
      if (isAndroid) 'earlierDeviceId': 'old-phone',
    });
    expect(controller.totalUnreadCount, 2);

    context.read<TalqBloc>().add(
      const TalqInitializeRequested(
        email: 'ada@example.com',
        pushToken: 'push',
        metadata: {'plan': 3},
      ),
    );
    await tester.pumpAndSettle();
    expect(sent('identify')['email'], 'ada@example.com');
    expect(sent('identify')['pushToken'], 'push');
    expect(sent('identify')['metadata'], {'plan': '3'});
    expect(controller.isInitialized, isTrue);

    await fromPhone('unread', 5);
    expect(controller.totalUnreadCount, 5);

    await fromPhone('brandColor', '#6D28D9');
    expect(controller.theme.primaryColor, const Color(0xFF6D28D9));
  }, variant: phones);

  testWidgets('RoomsListView opens it and leaves the navigator', (
    tester,
  ) async {
    for (final shown in [true, false]) {
      opens = shown;
      calls.clear();
      final context = await show(tester);
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const RoomsListView()));
      await tester.pumpAndSettle();
      expect(sent('open'), {'roomId': null, 'appearance': 'dark'});
      expect(find.text('The app'), findsOneWidget);
      expect(Navigator.of(context).canPop(), isFalse);
    }
  }, variant: phones);

  testWidgets('a push message opens its conversation', (tester) async {
    final context = await show(tester);
    final roomId = TalqChat.roomIdFrom({'talq_room_id': 'r1', 'type': 'chat'});
    await TalqChat.open(context, roomId: roomId);
    expect(sent('open')['roomId'], 'r1');
    expect(TalqChat.roomIdFrom({'type': 'transfer', 'roomId': ''}), isNull);
  }, variant: phones);

  testWidgets('apps that ask for it keep the Dart pages', (tester) async {
    final context = await show(tester, native: false);
    expect(context.read<TalqController>().usesNativeChat, isFalse);
    expect(calls, isEmpty);
  }, variant: phones);

  testWidgets('tells which page of the app is open', (tester) async {
    await tester.pumpWidget(
      TalqSdkScope(
        client: TalqClient(
          apiKey: 'lc_test',
          httpUrl: 'http://localhost:4599/graphql',
        ),
        child: MaterialApp(
          navigatorObservers: [
            TalqScreenObserver(
              rename: (name) =>
                  name == '/pin' ? null : TalqScreenObserver.titleOf(name),
            ),
          ],
          routes: {
            '/': (_) => const Text('Home'),
            '/cards/fundCard': (_) => const Text('Fund'),
            '/pin': (_) => const Text('Pin'),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pushNamed('/cards/fundCard');
    await tester.pumpAndSettle();
    navigator.pushNamed('/pin');
    await tester.pumpAndSettle();
    showDialog<void>(
      context: tester.element(find.text('Pin')),
      routeSettings: const RouteSettings(name: 'Dialog'),
      builder: (_) => const Text('Sure?'),
    );
    await tester.pumpAndSettle();
    navigator.popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    expect(
      [
        for (final call in calls)
          if (call.method == 'screen') (call.arguments as Map)['name'],
      ],
      ['Home', 'Cards fund card', 'Cards fund card', 'Home'],
    );
  }, variant: phones);
}
