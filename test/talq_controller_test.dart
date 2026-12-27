import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talq_flutter/src/state/screen_trail.dart';
import 'package:talq_flutter/talq_flutter.dart';

import 'support/fake_talq_server.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const storageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final storage = <String, String>{};
  late FakeTalqServer server;
  late TalqController controller;

  Future<void> until(
    bool Function() test, {
    String? reason,
    Duration limit = const Duration(seconds: 12),
  }) async {
    final deadline = DateTime.now().add(limit);
    while (!test()) {
      if (DateTime.now().isAfter(deadline)) fail(reason ?? 'never happened');
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  }

  TalqController newController() => TalqController(
    TalqClient(apiKey: 'lc_test', httpUrl: server.httpUrl, wsUrl: server.wsUrl),
  );

  List<String> texts() => [for (final m in controller.messages) m.content];

  setUp(() async {
    // The test binding answers every request with a 400 otherwise.
    HttpOverrides.global = null;
    storage.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(storageChannel, (
      call,
    ) async {
      final args = call.arguments as Map;
      final key = args['key'] as String?;
      switch (call.method) {
        case 'read':
          return storage[key];
        case 'write':
          storage[key!] = args['value'] as String;
        case 'delete':
          storage.remove(key);
      }
      return null;
    });
    server = await FakeTalqServer.start();
    controller = newController();
  });

  tearDown(() async {
    controller.dispose();
    await server.stop();
  });

  Future<void> openRoom(String id) async {
    await controller.fetchMessages(roomId: id);
    controller.setChatVisible(true);
  }

  group('a message that cannot be sent', () {
    test('stays in the chat and goes out when sent again', () async {
      server.addRoom('a');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');

      server.broken.add('sendVisitorMessage');
      await controller.sendMessage('My card was declined');
      final failed = controller.messages.single;
      expect(failed.content, 'My card was declined');
      expect(failed.sendFailed, isTrue);
      expect(controller.errorMessage, isNotNull);

      server.broken.clear();
      await controller.retryMessage(failed.id);
      expect(texts(), ['My card was declined']);
      expect(controller.messages.single.sendFailed, isFalse);
      expect(controller.messages.single.isPending, isFalse);
      expect(controller.errorMessage, isNull);
      expect(server.sent, hasLength(1));
    });

    test('survives a refresh, and can be removed', () async {
      server.addRoom('a');
      server.addMessage('a', 'Hello');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');
      server.broken.add('sendVisitorMessage');
      await controller.sendMessage('Lost?');
      await controller.fetchMessages(roomId: 'a');
      expect(texts(), ['Lost?', 'Hello']);

      controller.discardMessage(controller.messages.first.id);
      expect(texts(), ['Hello']);
      expect(controller.errorMessage, isNull);
    });

    test('in a new conversation is still there after leaving it', () async {
      server.addRoom('a');
      await controller.initialize(email: 'ada@example.com');
      controller.prepareNewConversation();
      server.broken.add('startNewConversation');
      await controller.sendMessage('First words');
      expect(controller.messages.single.sendFailed, isTrue);

      await openRoom('a');
      expect(texts(), isEmpty);
      controller.prepareNewConversation();
      expect(texts(), ['First words']);

      server.broken.clear();
      await controller.retryMessage(controller.messages.single.id);
      expect(server.sent.single['content'], 'First words');
      expect(controller.roomId, startsWith('room-'));
    });
  });

  group('where a message goes', () {
    test('a photo lands in the chat it was sent from', () async {
      server.addRoom('a');
      server.addRoom('b');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');

      final file = File('${Directory.systemTemp.path}/talq_test_photo.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      addTearDown(() => file.deleteSync());
      final uploading = server.held['upload'] = Completer<void>();
      final sending = controller.sendFile(file.path);
      await openRoom('b');
      uploading.complete();
      await sending;

      expect(server.sent.single['roomId'], 'a');
      expect(controller.messages, isEmpty);
      await openRoom('a');
      expect(controller.messages.single.contentType, ContentType.image);
    });

    test('two quick first messages share one new conversation', () async {
      await controller.initialize(email: 'ada@example.com');
      controller.prepareNewConversation();
      await Future.wait([
        controller.sendMessage('One'),
        controller.sendMessage('Two'),
      ]);
      expect(server.rooms, hasLength(1));
      expect({for (final m in server.sent) m['roomId']}, hasLength(1));
      expect(texts().toSet(), {'One', 'Two'});
      expect(controller.messages, hasLength(2));
    });
  });

  group('a bad connection', () {
    test('chat starts by itself once the network is back', () async {
      server.broken.add('initVisitor');
      await controller.initialize(email: 'ada@example.com');
      expect(controller.isReady, isFalse);
      expect(controller.isOffline, isTrue);

      server.broken.clear();
      await until(() => controller.isReady, reason: 'did not try again');
      expect(controller.isOffline, isFalse);
      expect(controller.errorMessage, isNull);
      expect(server.signInInputs.single['email'], 'ada@example.com');
    });

    test('replies missed while it was down show when it returns', () async {
      server.addRoom('a');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');
      await until(() => server.isSubscribedTo('visitorNewMessage'));

      await server.dropConnections();
      server.addMessage('a', 'Sorted, please try again');
      expect(texts(), isEmpty);
      await until(
        () => texts().contains('Sorted, please try again'),
        reason: 'the missed reply never came',
      );
      await until(() => server.isSubscribedTo('visitorNewMessage'));
      final live = server.addMessage('a', 'Anything else?');
      server.push('visitorNewMessage', live);
      await until(() => texts().first == 'Anything else?');
    });

    test('coming back to the app fetches what was missed', () async {
      server.addRoom('a');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');
      await until(() => server.isSubscribedTo('visitorNewMessage'));

      controller.setLifecycleState(AppLifecycleState.paused);
      server.addMessage('a', 'While you were away');
      controller.setLifecycleState(AppLifecycleState.resumed);
      await until(() => texts().contains('While you were away'));
      await until(() => server.isSubscribedTo('visitorNewMessage'));
      expect(server.liveConnections, 1);
    });
  });

  group('signing in', () {
    test('an expired session is renewed and the message still sent', () async {
      server.addRoom('a');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');
      storage['talq_visitor_token'] = 'old';
      server.rejectSession = true;

      await controller.sendMessage('Still me');
      expect(server.signIns, 2);
      expect(server.sent.single['content'], 'Still me');
      expect(controller.messages.single.sendFailed, isFalse);
      expect(controller.roomId, 'a');
    });

    test('an email that arrives during sign-in is not lost', () async {
      final slow = server.held['initVisitor'] = Completer<void>();
      final first = controller.initialize();
      final second = controller.initialize(email: 'ada@example.com');
      slow.complete();
      await Future.wait([first, second]);
      expect(server.signInInputs.last['email'], 'ada@example.com');
      expect(controller.visitor?.email, 'ada@example.com');
    });

    test('only goes to the server when something is new', () async {
      await controller.initialize(email: 'ada@example.com');
      await controller.initialize(email: 'Ada@example.com ');
      await controller.initialize();
      expect(server.signIns, 1);
      await controller.initialize(email: 'ada@example.com', pushToken: 'p1');
      expect(server.signIns, 2);
      expect(server.signInInputs.last['pushToken'], 'p1');
    });

    test('works for a returning customer with no email', () async {
      await controller.initialize();
      controller.dispose();
      controller = newController();
      await until(() => controller.isInitialized);
      await controller.initialize();
      expect(controller.isReady, isTrue);
    });

    test('never shows one customer the chats of another', () async {
      server.addRoom('private');
      server.addMessage('private', 'My balance is wrong');
      await controller.initialize(email: 'ada@example.com');
      controller.dispose();

      server.rooms = [];
      final slow = server.held['initVisitor'] = Completer<void>();
      controller = newController();
      await until(() => controller.rooms.isNotEmpty);
      final signingIn = controller.initialize(email: 'grace@example.com');
      await until(() => controller.rooms.isEmpty);
      slow.complete();
      await signingIn;
      expect(controller.rooms, isEmpty);
    });

    test('reset leaves nothing of the last customer behind', () async {
      server.addRoom('a');
      server.addMessage('a', 'Hello');
      await controller.initialize(email: 'ada@example.com');
      await openRoom('a');
      await controller.resetSession();
      expect(controller.messages, isEmpty);
      expect(controller.rooms, isEmpty);
      expect(storage.containsKey('talq_visitor_token'), isFalse);
      await controller.initialize(email: 'grace@example.com');
      expect(controller.visitor?.email, 'grace@example.com');
    });
  });

  group('screens', () {
    List<String> names(Map<String, dynamic> call) => [
      for (final screen in call['screens'] as List) screen['name'] as String,
    ];

    test(
      'wait for a sign-in, go out together and say when they left',
      () async {
        controller.trail = ScreenTrail(
          send: controller.trail.send,
          canSend: controller.trail.canSend,
          pause: const Duration(milliseconds: 50),
        );
        for (final name in ['Home', 'Home', 'Cards']) {
          controller.showScreen(name);
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(server.screens, isEmpty);
        await controller.initialize(email: 'ada@example.com');
        await until(() => server.screens.length == 1);
        expect(names(server.screens.last), ['Home', 'Cards']);
        expect(server.screens.last['hasLeft'], isFalse);

        controller.setLifecycleState(AppLifecycleState.paused);
        await until(() => server.screens.length == 2);
        expect(server.screens.last, {'screens': [], 'hasLeft': true});
        controller.setLifecycleState(AppLifecycleState.resumed);
        await until(() => server.screens.length == 3);
        expect(names(server.screens.last), ['Cards']);

        controller.showScreen('Savings');
        await controller.resetSession();
        await controller.initialize(email: 'grace@example.com');
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(server.screens.length, 3);
      },
    );
  });

  group('a token the app signed', () {
    test('is asked for at sign-in, and never skipped', () async {
      controller.dispose();
      var isDown = true;
      var asked = 0;
      controller = TalqController(
        TalqClient(
          apiKey: 'lc_test',
          httpUrl: server.httpUrl,
          wsUrl: server.wsUrl,
        ),
        identityToken: () async {
          asked++;
          if (isDown) throw Exception('the server is down');
          return 'signed-$asked';
        },
      );
      await controller.initialize(email: 'ada@example.com');
      expect(asked, 1);
      expect(server.signInInputs, isEmpty, reason: 'not signed in unproven');

      isDown = false;
      await until(() => server.signInInputs.isNotEmpty, reason: 'tries again');
      expect(server.signInInputs.single['identityToken'], 'signed-2');
      expect(server.signInInputs.single.containsKey('email'), isFalse);
    });

    test('may be missing, and then the email is used', () async {
      controller.dispose();
      controller = TalqController(
        TalqClient(
          apiKey: 'lc_test',
          httpUrl: server.httpUrl,
          wsUrl: server.wsUrl,
        ),
        identityToken: () async => null,
      );
      await controller.initialize(email: 'ada@example.com');
      expect(server.signInInputs.single['email'], 'ada@example.com');
      expect(server.signInInputs.single.containsKey('identityToken'), isFalse);
    });
  });
}
