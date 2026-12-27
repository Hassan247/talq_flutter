import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A tiny Talq server for tests and for trying the example app without the real
/// one. It keeps everything in memory.
class FakeTalqServer {
  final HttpServer _server;
  final List<WebSocket> _sockets = [];
  final Map<WebSocket, Map<String, String>> _subscriptions = {};

  /// Requests to answer with a broken connection, by operation.
  final Set<String> broken = {};

  /// Holds back answers, by operation, until the completer is done.
  final Map<String, Completer<void>> held = {};

  /// Turns away every token but the latest one.
  bool rejectSession = false;
  int signIns = 0;
  final List<Map<String, dynamic>> signInInputs = [];
  final List<Map<String, dynamic>> sent = [];
  final List<Map<String, dynamic>> screens = [];
  int _ids = 100;

  Map<String, dynamic> workspace = {
    'id': 'ws',
    'name': 'Acme',
    'primaryColor': '#6F2BD9',
    'showResponseTime': true,
    'customResponseTime': '5 min',
    'welcomeMessage': 'Hi there, how can we help?',
  };
  List<Map<String, dynamic>> faqs = [];
  List<Map<String, dynamic>> rooms = [];

  /// Newest first, by room.
  final Map<String, List<Map<String, dynamic>>> messages = {};

  FakeTalqServer._(this._server) {
    _server.listen((request) async {
      try {
        await _handle(request);
      } catch (_) {
        // The app hung up first.
      }
    });
  }

  static Future<FakeTalqServer> start({int port = 0}) async =>
      FakeTalqServer._(await HttpServer.bind('127.0.0.1', port));

  String get httpUrl => 'http://127.0.0.1:${_server.port}/graphql';
  String get wsUrl => 'ws://127.0.0.1:${_server.port}/graphql';
  int get liveConnections => _sockets.length;

  Future<void> stop() async {
    for (final socket in List.of(_sockets)) {
      await socket.close();
    }
    await _server.close(force: true);
  }

  Map<String, dynamic> addRoom(
    String id, {
    String status = 'OPEN',
    Map<String, dynamic>? assignee,
  }) {
    final room = {
      'id': id,
      'status': status,
      'unreadCount': 0,
      'visitorUnreadCount': 0,
      'createdAt': _now(),
      'lastMessageAt': _now(),
      'assignee': assignee,
    };
    rooms.insert(0, room);
    messages.putIfAbsent(id, () => []);
    return room;
  }

  Map<String, dynamic> addMessage(
    String roomId,
    String content, {
    String from = 'AGENT',
    DateTime? at,
    Map<String, dynamic> extra = const {},
  }) {
    final message = {
      'id': 'm${_ids++}',
      'content': content,
      'senderType': from,
      'senderName': from == 'AGENT' ? 'Tunde Bello' : null,
      'contentType': 'TEXT',
      'createdAt': (at ?? DateTime.now()).toUtc().toIso8601String(),
      'read': false,
      'delivered': true,
      'reactions': '{}',
      'room': {'id': roomId},
      ...extra,
    };
    messages.putIfAbsent(roomId, () => []).insert(0, message);
    final room = rooms.firstWhere((r) => r['id'] == roomId);
    room['lastMessage'] = message;
    room['lastMessageAt'] = message['createdAt'];
    return message;
  }

  /// Sends an event to everyone subscribed to [field].
  void push(String field, dynamic value) {
    for (final MapEntry(key: socket, value: subscriptions)
        in _subscriptions.entries) {
      for (final MapEntry(key: id, value: query) in subscriptions.entries) {
        if (!query.contains(field)) continue;
        socket.add(
          jsonEncode({
            'type': socket.protocol == _newer ? 'next' : 'data',
            'id': id,
            'payload': {
              'data': {
                '__typename': 'Subscription',
                field: _full(value, field),
              },
            },
          }),
        );
      }
    }
  }

  bool isSubscribedTo(String field) => _subscriptions.values.any(
    (subscriptions) => subscriptions.values.any((q) => q.contains(field)),
  );

  /// Cuts the live connections, as a dead network would.
  Future<void> dropConnections() async {
    for (final socket in List.of(_sockets)) {
      await socket.close(4000, 'gone');
    }
  }

  /// The real server sends every field that was asked for, empty or not.
  static dynamic _full(dynamic value, [String key = '']) {
    if (value is List) return [for (final v in value) _full(v, key)];
    if (value is! Map) return value;
    final type = switch (key) {
      'workspace' || 'visitorWorkspaceUpdated' => 'Workspace',
      'visitor' => 'Visitor',
      'assignee' => 'Member',
      'faqs' => 'FAQ',
      'initVisitor' => 'Session',
      'lastMessage' ||
      'replyTo' ||
      'sendVisitorMessage' ||
      'addReaction' ||
      'removeReaction' ||
      'visitorNewMessage' ||
      'visitorMessageUpdated' => 'Message',
      'node' => value.containsKey('question') ? 'FAQ' : 'Message',
      'room' ||
      'rooms' ||
      'visitorRooms' ||
      'startNewConversation' ||
      'rateRoom' ||
      'visitorRoomUpdated' => 'Room',
      _ => key.isEmpty ? 'Thing' : key,
    };
    return {
      '__typename': type,
      for (final field in _blank[type] ?? const <String>[]) field: null,
      for (final e in value.entries) e.key: _full(e.value, e.key as String),
    };
  }

  static const _blank = {
    'Workspace': [
      'logoUrl', 'talqLogoUrl', 'avatarUrl', 'showResponseTime', //
      'responseTimeType', 'customResponseTime', 'autoReplyEnabled',
      'autoReplyMessage', 'welcomeMessage', 'primaryColor', 'heroSubtitle',
      'replyTimeLabel', 'defaultReplyTimeText', 'startConversationCtaLabel',
      'faqSectionTitle', 'faqBrowseAllLabel', 'faqHelpfulPrompt',
      'emptyConversationsTitle', 'emptyConversationsSubtitle',
      'messageInputPlaceholder', 'showFaqSection', 'showStartConversationCard',
      'showAgentAvatars', 'faqHomeDisplayCount',
    ],
    'Visitor': ['firstName', 'lastName', 'email'],
    'Member': ['id', 'firstName', 'lastName', 'avatarUrl'],
    'FAQ': ['sortOrder'],
    'Message': [
      'content', 'senderType', 'senderName', 'senderAvatarUrl', //
      'contentType', 'fileUrl', 'fileName', 'createdAt', 'read', 'delivered',
      'reactions', 'deletedAt', 'editedAt', 'deletedBy', 'replyTo', 'room',
    ],
    'Room': [
      'status', 'unreadCount', 'visitorUnreadCount', 'createdAt', //
      'lastMessageAt', 'rating', 'ratingComment', 'assignee', 'lastMessage',
    ],
    'pageInfo': ['hasNextPage', 'endCursor'],
  };

  /// What the native SDKs speak. The Flutter one speaks the older one.
  static const _newer = 'graphql-transport-ws';

  static String _now() => DateTime.now().toUtc().toIso8601String();

  Future<void> _handle(HttpRequest request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) =>
            protocols.contains(_newer) ? _newer : protocols.first,
      );
      _serveLive(socket);
      return;
    }
    if (request.uri.path == '/upload') {
      await request.drain<void>();
      if (!await _allow('upload', request)) return;
      return _json(request, {'url': 'http://files.test/${_ids++}.jpg'});
    }
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final query = body['query'] as String;
    final variables = Map<String, dynamic>.from(body['variables'] ?? {});
    final field = _fields.firstWhere(
      (f) => RegExp('\\b$f\\b').hasMatch(query),
      orElse: () => '',
    );
    if (!await _allow(field, request)) return;

    if (rejectSession &&
        field != 'initVisitor' &&
        request.headers.value('authorization') != 'Bearer token-$signIns') {
      return _json(request, {
        'errors': [
          {'message': 'not authenticated as visitor'},
        ],
        'data': null,
      });
    }
    final unknown = _unknownField(field, variables['input']);
    if (unknown != null) {
      return _json(request, {
        'errors': [
          {'message': 'input: variable.input.$unknown unknown field'},
        ],
        'data': null,
      });
    }
    return _json(request, {
      'data': {
        '__typename': 'Query',
        field: _full(_answer(field, variables), field),
      },
    });
  }

  /// The real server refuses a whole request over one field it does not know.
  static String? _unknownField(String field, dynamic input) {
    if (field != 'initVisitor' || input is! Map) return null;
    const known = {
      'deviceId', 'identityToken', 'firstName', 'lastName', 'email', //
      'metadata', 'pushToken', 'platform', 'deviceInfo',
    };
    const knownDevice = {
      'deviceModel', 'osVersion', 'appVersion', 'browser', //
      'browserVersion', 'browserLanguage', 'os',
    };
    for (final key in input.keys) {
      if (!known.contains(key)) return '$key';
    }
    for (final key in (input['deviceInfo'] as Map? ?? const {}).keys) {
      if (!knownDevice.contains(key)) return 'deviceInfo.$key';
    }
    return null;
  }

  Future<bool> _allow(String field, HttpRequest request) async {
    await held[field]?.future;
    if (!broken.contains(field)) return true;
    final socket = await request.response.detachSocket(writeHeaders: false);
    socket.destroy();
    return false;
  }

  static const _fields = [
    'initVisitor',
    'startNewConversation',
    'visitorRooms',
    'sendVisitorMessage',
    'visitorTyping',
    'updateVisitorPage',
    'trackVisitorScreens',
    'markMessagesAsRead',
    'visitorMarkMessagesAsDelivered',
    'rateRoom',
    'voteFAQ',
    'addReaction',
    'removeReaction',
    'visitorFaqs',
    'widgetConfig',
    'room',
  ];

  dynamic _answer(String field, Map<String, dynamic> variables) {
    switch (field) {
      case 'initVisitor':
        signIns++;
        final input = Map<String, dynamic>.from(variables['input']);
        signInInputs.add(input);
        return {
          'token': 'token-$signIns',
          'visitor': {
            'id': 'visitor-${input['email'] ?? 'device'}',
            'firstName': input['firstName'] ?? 'Ada',
            'email': input['email'],
            'rooms': rooms,
          },
          'workspace': workspace,
          'agentAvatars': <String>[],
          'faqs': faqs,
        };
      case 'trackVisitorScreens':
        screens.add(variables);
        return true;
      case 'startNewConversation':
        return addRoom('room-${_ids++}');
      case 'visitorRooms':
        return rooms;
      case 'sendVisitorMessage':
        final input = Map<String, dynamic>.from(variables['input']);
        sent.add(input);
        return addMessage(
          input['roomId'],
          input['content'],
          from: 'VISITOR',
          extra: {
            'contentType': input['contentType'],
            'fileUrl': input['fileUrl'],
            'fileName': input['fileName'],
          },
        );
      case 'room':
        final id = variables['roomId'] ?? variables['id'];
        if (!rooms.any((r) => r['id'] == id)) return null;
        final all = messages[id] ?? [];
        final after = variables['after'];
        final from = after == null
            ? 0
            : all.indexWhere((m) => m['id'] == after) + 1;
        final page = all.skip(from).take(15).toList();
        return {
          ...rooms.firstWhere((r) => r['id'] == id),
          'messages': {
            'edges': [
              for (final m in page) {'node': m},
            ],
            'pageInfo': {
              'hasNextPage': from + page.length < all.length,
              'endCursor': page.isEmpty ? null : page.last['id'],
            },
          },
          'events': <dynamic>[],
        };
      case 'rateRoom':
        final room = rooms.firstWhere((r) => r['id'] == variables['roomId']);
        room['rating'] = variables['rating'];
        return room;
      case 'addReaction':
      case 'removeReaction':
        final message = messages.values
            .expand((list) => list)
            .firstWhere((m) => m['id'] == variables['messageId']);
        message['reactions'] = jsonEncode(
          field == 'addReaction'
              ? {
                  variables['emoji']: ['visitor-${signInInputs.last['email']}'],
                }
              : <String, dynamic>{},
        );
        return message;
      case 'visitorFaqs':
        return {
          'edges': [
            for (final f in faqs) {'node': f, 'cursor': f['id']},
          ],
          'pageInfo': {'hasNextPage': false},
          'totalCount': faqs.length,
        };
      case 'widgetConfig':
        return null;
      default:
        return true;
    }
  }

  Future<void> _json(HttpRequest request, Object body) async {
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  void _serveLive(WebSocket socket) {
    _sockets.add(socket);
    final subscriptions = _subscriptions[socket] = {};
    final keepAlive = Timer.periodic(const Duration(seconds: 10), (_) {
      if (socket.protocol != _newer) socket.add(jsonEncode({'type': 'ka'}));
    });
    socket.listen(
      (data) {
        final message = jsonDecode(data as String) as Map;
        switch (message['type']) {
          case 'connection_init':
            socket.add(jsonEncode({'type': 'connection_ack'}));
          case 'ping':
            socket.add(jsonEncode({'type': 'pong'}));
          case 'start' || 'subscribe':
            subscriptions[message['id']] = message['payload']['query'];
          case 'stop' || 'complete':
            subscriptions.remove(message['id']);
        }
      },
      onDone: () {
        keepAlive.cancel();
        _sockets.remove(socket);
        _subscriptions.remove(socket);
      },
    );
  }
}
