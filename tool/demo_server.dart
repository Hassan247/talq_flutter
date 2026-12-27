// Sample data for trying the example app without a real Talq workspace:
//
//   dart run tool/demo_server.dart
//   cd example && flutter run --dart-define=TALQ_API_KEY=lc_demo \
//     --dart-define=TALQ_HTTP_URL=http://127.0.0.1:4599/graphql \
//     --dart-define=TALQ_WS_URL=ws://127.0.0.1:4599/graphql
import 'dart:async';
import 'dart:io';

import '../test/support/fake_talq_server.dart';

Future<void> main() async {
  final server = await FakeTalqServer.start(port: 4599);
  final now = DateTime.now();
  DateTime ago(Duration d) => now.subtract(d);
  const tunde = {'id': 't', 'firstName': 'Tunde', 'lastName': 'Bello'};
  const grace = {'id': 'g', 'firstName': 'Grace', 'lastName': 'Mensah'};

  server.workspace.addAll({
    'heroSubtitle': 'Ask us anything, or find a quick answer below.',
    'faqHomeDisplayCount': 4,
    // TALQ_COLOR=#FFD60A tries another company's colour
    'primaryColor': Platform.environment['TALQ_COLOR'] ?? '#6F2BD9',
  });
  server.faqs = [
    for (final (i, q) in [
      'How do I reset my PIN?',
      'Why was my transfer declined?',
      'How long do refunds take?',
      'How do I raise my daily limit?',
      'Can I have more than one card?',
      'How do I close my account?',
    ].indexed)
      {
        'id': 'f$i',
        'question': q,
        'answer':
            'Open **Settings**, then choose *Security*.\n\n'
            '1. Tap the option you need\n2. Confirm with your PIN\n\n'
            'Still stuck? Send us a message and we will help.',
        'sortOrder': i,
      },
  ];

  server.addRoom('old', status: 'RESOLVED', assignee: grace);
  server.addMessage(
    'old',
    'Glad that is sorted. Have a lovely day!',
    at: ago(const Duration(days: 3)),
    extra: {'senderName': 'Grace Mensah'},
  );
  server.addRoom('card', assignee: grace)['visitorUnreadCount'] = 2;
  server.addMessage(
    'card',
    'Your new card is on its way. It should reach you by Friday.',
    at: ago(const Duration(hours: 26)),
    extra: {'senderName': 'Grace Mensah'},
  );
  server.addRoom('main', assignee: tunde);
  void say(String text, String from, Duration when, [Map<String, dynamic>? x]) {
    server.addMessage('main', text, from: from, at: ago(when), extra: x ?? {});
  }

  say(
    'Hi, my transfer to Chioma failed but I was still debited.',
    'VISITOR',
    const Duration(hours: 25),
    {'read': true},
  );
  say(
    'Sorry about that, Ada. Let me check it for you.',
    'AGENT',
    const Duration(hours: 24, minutes: 50),
  );
  say('Reassigned to Tunde Bello', 'SYSTEM', const Duration(minutes: 40));
  say(
    'I can see the transfer. The bank on the other side turned it down.',
    'AGENT',
    const Duration(minutes: 22),
  );
  final promise = server.addMessage(
    'main',
    'Your ₦25,000 will be back in your account within 24 hours.',
    at: ago(const Duration(minutes: 21)),
    extra: {
      'reactions': '{"❤️":["visitor-ada@example.com"]}',
    },
  );
  say(
    'Thank you! Is it safe to try again?',
    'VISITOR',
    const Duration(minutes: 12),
    {'read': true, 'replyTo': promise},
  );
  say('Yes, please do.', 'AGENT', const Duration(minutes: 9));
  say(
    'Great, it went through this time 🎉',
    'VISITOR',
    const Duration(minutes: 3),
  );

  print('Demo server ready on ${server.httpUrl}');

  // Answer whatever is sent, so the chat feels alive.
  var answered = 0;
  Timer.periodic(const Duration(seconds: 2), (_) {
    if (server.sent.length <= answered) return;
    final roomId = server.sent[answered++]['roomId'] as String;
    server.push('typing', 'agent');
    Timer(const Duration(milliseconds: 1800), () {
      server.push(
        'visitorNewMessage',
        server.addMessage(roomId, 'Got it. One moment please.'),
      );
    });
  });
}
