import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:graphql_flutter/graphql_flutter.dart' show QueryResult;
import 'package:path/path.dart' as path;

import '../native/native_chat.dart';
import '../core/auth_manager.dart';
import '../core/device_info_collector.dart';
import '../core/talq_cache.dart';
import '../core/talq_client.dart';
import '../core/talq_error_mapper.dart';
import '../models/models.dart';
import '../theme/talq_theme.dart';
import '../workflows/talq_use_cases.dart';
import 'screen_trail.dart';

/// Who the host app says the customer is, kept so a sign-in can be repeated.
class _SignInRequest {
  final String? firstName;
  final String? lastName;
  final String? email;
  final Map<String, dynamic>? metadata;
  final String? pushToken;

  const _SignInRequest({
    this.firstName,
    this.lastName,
    this.email,
    this.metadata,
    this.pushToken,
  });

  String? get emailKey {
    final value = email?.trim().toLowerCase();
    return value == null || value.isEmpty ? null : value;
  }

  bool get isEmpty =>
      firstName == null &&
      lastName == null &&
      emailKey == null &&
      metadata == null &&
      pushToken == null;

  /// This request, filled in with what [older] knew about the same person.
  _SignInRequest over(_SignInRequest? older) {
    if (older == null) return this;
    if (emailKey != null && emailKey != older.emailKey) {
      return _SignInRequest(
        firstName: firstName,
        lastName: lastName,
        email: email,
        metadata: metadata,
        pushToken: pushToken ?? older.pushToken,
      );
    }
    return _SignInRequest(
      firstName: firstName ?? older.firstName,
      lastName: lastName ?? older.lastName,
      email: email ?? older.email,
      metadata: metadata ?? older.metadata,
      pushToken: pushToken ?? older.pushToken,
    );
  }
}

/// The app could not fetch its customer's identity token just now.
class _NoIdentityYet implements Exception {
  const _NoIdentityYet();

  @override
  String toString() => 'Connection failed';
}

/// The conversation a message belongs to, fixed when it is written. A new
/// conversation has no [roomId] until its first message creates the room.
class _Thread {
  String? roomId;
  final int draft;

  _Thread(this.roomId, this.draft);
}

class TalqController extends ChangeNotifier {
  final TalqClient _client;
  final TalqUseCases _useCases;

  List<TalqMessage> _messages = [];
  // The room `_messages` currently belongs to. Tracked separately from
  // `_roomId` because initialize()/fetchRooms reassign `_roomId` to the
  // active room without touching the thread on screen.
  String? _messagesRoomId;
  final Map<String, List<TalqMessage>> _messageCache = {};
  List<TalqRoom> _rooms = [];
  static const int _roomListChunkSize = 15;
  int _visibleRoomCount = _roomListChunkSize;
  bool _isFetchingMoreRooms = false;
  // visitorRooms is not paginated server-side: once a load-more fetch comes
  // back with nothing new there is nothing more to get until the next
  // refresh. Without this, every scroll near the bottom re-fetched and the
  // spinner never went away.
  bool _roomsExhausted = false;
  List<TalqFAQ> _faqs = [];

  List<TalqFAQ> _paginatedFaqs = [];
  bool _faqHasNextPage = false;
  String? _faqEndCursor;
  String _faqSearchQuery = '';
  bool _isFaqLoading = false;

  bool _hasMoreMessages = false;
  bool _isFetchingMore = false;
  bool _isRoomLoading = false;

  bool _isLoading = false;
  bool _isInitialized = false;

  /// Email this session was last successfully identified with, so a later
  /// identify call carrying a NEW email is not swallowed by the guard below.
  String? _identifiedEmail;
  String? _errorMessage;
  TalqVisitor? _visitor;
  TalqWorkspace? _workspace;
  String? _roomId;
  RoomStatus _roomStatus = RoomStatus.open;
  bool _isRatingSubmitted = false;
  int? _rating;
  String? _ratingComment;
  bool _showRatingPrompt = false;
  bool _isAgentTyping = false;
  StreamSubscription? _messageSubscription;
  StreamSubscription? _messageUpdatedSubscription;
  StreamSubscription? _typingSubscription;
  StreamSubscription? _roomSubscription;
  StreamSubscription? _workspaceSubscription;
  Timer? _typingTimer;
  TalqMessage? _replyingTo;
  bool _isChatVisible = false;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;
  int _fetchVersion = 0;
  bool _disposed = false;

  /// Goes up when the session is reset, so late answers for the previous
  /// customer are dropped.
  int _epoch = 0;

  /// Signed in on the server. [_isInitialized] only means there is something
  /// to show, which can come from the cache.
  bool _sessionReady = false;
  _SignInRequest? _request;
  Future<void>? _signingIn;
  String? _sentPushToken;
  DateTime? _lastReauth;
  late final Future<void> _hydrated;

  static const Duration _retryFirst = Duration(seconds: 2);
  static const Duration _retryLongest = Duration(seconds: 30);
  Timer? _retryTimer;
  int _retries = 0;

  /// A short drop is not worth telling the customer about.
  static const Duration _offlineAfter = Duration(seconds: 4);
  StreamSubscription<bool>? _connectionSubscription;
  Timer? _offlineTimer;
  bool _isOffline = false;
  bool _liveDropped = false;
  bool _wentToBackground = false;

  /// Counts new conversations, so each has its own identity before it has a
  /// room. [_draftOpen] is true while one is on screen.
  int _draft = 0;
  bool _draftOpen = false;
  final Map<int, Future<TalqRoom>> _draftRooms = {};
  List<TalqMessage> _unsentDraft = [];
  int _tempCount = 0;

  TalqMessage? _pendingNotification;
  Timer? _notificationTimer;

  TalqTheme _theme = const TalqTheme();
  TalqWidgetConfig _widgetConfig = TalqWidgetConfig.defaults;

  /// With [useNativeChat] the phone's own chat does the work where there is one
  /// (now: iPhone). This controller then only signs the customer in, opens the
  /// chat and counts unread messages; its lists stay empty.
  TalqController(
    TalqClient client, {
    bool useNativeChat = false,
    bool showNativeBanners = true,
    Future<String?> Function()? identityToken,
  }) : _client = client,
       _identityToken = identityToken,
       _useCases = TalqUseCases.fromClient(client) {
    _loadCachedTheme();
    if (useNativeChat && NativeChat.isAvailable) {
      _hydrated = Future<void>.value();
      _native =
          NativeChat(
              apiKey: client.apiKey,
              httpUrl: client.httpUrl,
              showsBanners: showNativeBanners,
              identityToken: identityToken == null ? null : _freshIdentity,
            )
            ..unread.addListener(notifyListeners)
            ..onBrandColor = ((hex) {
              _applyBrandColor(hex);
              notifyListeners();
            })
            ..onError = ((message) =>
                _setError(message, fallbackMessage: message));
      return;
    }
    _hydrated = _hydrateFromCache();
    _connectionSubscription = client.connectionChanges.listen(
      _onConnectionChange,
    );
  }

  final Future<String?> Function()? _identityToken;

  /// A token the app's server signed, or null to go by the email alone.
  Future<String?> _freshIdentity() async {
    try {
      final token = await _identityToken?.call().timeout(
        const Duration(seconds: 20),
      );
      return token == null || token.trim().isEmpty ? null : token.trim();
    } catch (error) {
      // Going by the email instead would show a customer an empty chat list.
      debugPrint('[TalqController] no identity token: $error');
      throw const _NoIdentityYet();
    }
  }

  NativeChat? _native;

  /// Where in the app the customer is.
  @visibleForTesting
  late ScreenTrail trail = ScreenTrail(
    send: _sendScreens,
    canSend: () => _sessionReady && !_disposed,
  );

  /// The customer opened this screen of the app. Only its name is sent.
  void showScreen(String name) {
    final native = _native;
    if (native != null) {
      unawaited(native.screen(name));
    } else {
      trail.show(name);
    }
  }

  Future<bool> _sendScreens(
    List<Map<String, dynamic>> screens,
    bool hasLeft,
  ) async {
    final epoch = _epoch;
    final result = await _withSession(
      () => _useCases.trackScreens(screens, hasLeft),
    );
    // Only a lost connection is worth another try.
    return epoch != _epoch ||
        !TalqErrorMapper.isConnectionProblem(result.exception);
  }

  /// Whether the phone's own chat is shown instead of the Dart pages.
  bool get usesNativeChat => _native != null;

  /// Done once the chat covers the app. False when it could not be shown.
  Future<bool> openNativeChat({String? roomId, Brightness? brightness}) async =>
      await _native?.open(roomId: roomId, brightness: brightness) ?? false;

  Future<void> closeNativeChat() async => _native?.close();

  /// Pick a contrasting text color (white on dark, near-black on light) for
  /// the user bubble so visitor messages stay readable regardless of brand
  /// color.
  Color _onPrimary(Color c) {
    return c.computeLuminance() > 0.55 ? const Color(0xDD000000) : Colors.white;
  }

  /// Load cached primary color so the FAB shows the correct color immediately
  Future<void> _loadCachedTheme() async {
    final cachedHex = await AuthManager.getPrimaryColor();
    if (cachedHex != null && cachedHex.isNotEmpty) {
      try {
        final c = TalqTheme.fromHex(cachedHex);
        _theme = _theme.copyWith(
          primaryColor: c,
          userBubbleColor: c,
          userTextColor: _onPrimary(c),
          resolvedTextColor: TalqTheme.resolvedAccentFor(c),
          resolvedBackgroundColor: TalqTheme.resolvedSurfaceFor(c),
        );
        notifyListeners();
      } catch (_) {}
    }
  }

  /// Restore last-good workspace / rooms / faqs / widgetConfig from disk so
  /// the home screen shows real content on cold open instead of flashing
  /// empty white cards while the network round-trip completes.
  Future<void> _hydrateFromCache() async {
    try {
      final cachedWidgetConfig = await TalqCache.getWidgetConfig();
      if (cachedWidgetConfig != null) {
        _widgetConfig = TalqWidgetConfig.fromJson(cachedWidgetConfig);
      }

      final cachedWorkspace = await TalqCache.getWorkspace();
      if (cachedWorkspace != null) {
        try {
          final ws = TalqWorkspace.fromJson(cachedWorkspace);
          final avatars = await TalqCache.getAgentAvatars();
          _workspace = ws.copyWith(agentAvatars: avatars);
          if (_workspace!.primaryColor.isNotEmpty) {
            try {
              final c = TalqTheme.fromHex(_workspace!.primaryColor);
              _theme = _theme.copyWith(
                primaryColor: c,
                userBubbleColor: c,
                userTextColor: _onPrimary(c),
                resolvedTextColor: TalqTheme.resolvedAccentFor(c),
                resolvedBackgroundColor: TalqTheme.resolvedSurfaceFor(c),
              );
            } catch (_) {}
          }
        } catch (_) {}
      }

      final cachedFaqs = await TalqCache.getFaqs();
      if (cachedFaqs.isNotEmpty) {
        try {
          _faqs = cachedFaqs.map((f) => TalqFAQ.fromJson(f)).toList();
        } catch (_) {}
      }

      final cachedRooms = await TalqCache.getRooms();
      if (cachedRooms.isNotEmpty) {
        try {
          _rooms = cachedRooms.map((r) => TalqRoom.fromJson(r)).toList();
          _sortRooms();
          _syncVisibleRoomCount(reset: true);
        } catch (_) {}
      }

      // We're "initialized" from the user's perspective if we have a cached
      // workspace — the next live fetch will refresh in the background.
      if (_workspace != null) {
        _isInitialized = true;
      }
      if (_disposed) return;
      notifyListeners();
    } catch (_) {
      // best-effort cache hydration; never block startup on errors.
    }
  }

  List<TalqMessage> get messages => _messages;
  List<TalqRoom> get rooms => _rooms;
  List<TalqRoom> get visibleRooms => _rooms
      .take(math.min(_visibleRoomCount, _rooms.length))
      .toList(growable: false);
  bool get hasMoreRoomsToDisplay => _visibleRoomCount < _rooms.length;
  bool get isFetchingMoreRooms => _isFetchingMoreRooms;
  List<TalqFAQ> get faqs => _faqs;
  List<TalqFAQ> get paginatedFaqs => _paginatedFaqs;
  bool get faqHasNextPage => _faqHasNextPage;
  String get faqSearchQuery => _faqSearchQuery;
  bool get isFaqLoading => _isFaqLoading;
  bool get hasMoreMessages => _hasMoreMessages;
  bool get isFetchingMore => _isFetchingMore;
  bool get isRoomLoading => _isRoomLoading;

  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;

  /// Signed in on the server, so messages can be sent. [isInitialized] is
  /// already true while only the last visit's content is showing.
  bool get isReady => _sessionReady;

  /// The connection has been down for a few seconds.
  bool get isOffline => _isOffline;

  /// The conversation takes no more messages.
  bool get isConversationClosed =>
      _roomStatus == RoomStatus.resolved || _roomStatus == RoomStatus.closed;
  String? get errorMessage => _errorMessage;
  TalqVisitor? get visitor => _visitor;
  TalqWorkspace? get workspace => _workspace;
  String? get roomId => _roomId;
  RoomStatus get roomStatus => _roomStatus;
  TalqTheme get theme => _theme;
  TalqWidgetConfig get widgetConfig => _widgetConfig;

  /// Whether the SDK has a workspace object available (cached or fresh).
  /// Use this — not [isInitialized] — to gate per-card UI on the home screen,
  /// so cached workspaces render real content instantly on cold open.
  bool get hasWorkspace => _workspace != null;

  /// Whether rooms have been hydrated (cache or fresh fetch).
  bool get hasRooms => _rooms.isNotEmpty;

  /// Whether FAQs have been hydrated (cache or fresh fetch).
  bool get hasFaqs => _faqs.isNotEmpty;

  TalqRoom? get currentRoom {
    if (_roomId == null) return null;
    try {
      return _rooms.firstWhere((r) => r.id == _roomId);
    } catch (_) {
      return null;
    }
  }

  void _cacheMessagesForRoom(String roomId, List<TalqMessage> messages) {
    _messageCache[roomId] = List<TalqMessage>.from(messages);
  }

  void _cacheCurrentRoomMessages() {
    // Key on the thread's own room, never `_roomId`: caching room B's
    // messages under room A's id is how one chat's history leaked into
    // another.
    final owner = _messagesRoomId;
    if (owner == null) return;
    _cacheMessagesForRoom(owner, _messages);
  }

  void _syncVisibleRoomCount({bool reset = false}) {
    if (_rooms.isEmpty) {
      _visibleRoomCount = 0;
      return;
    }

    if (reset || _visibleRoomCount == 0) {
      _visibleRoomCount = math.min(_roomListChunkSize, _rooms.length);
      return;
    }

    _visibleRoomCount = math.max(
      _visibleRoomCount,
      math.min(_roomListChunkSize, _rooms.length),
    );
  }

  List<TalqMessage> _mergeMessagesNewestFirst({
    required List<TalqMessage> localMessages,
    required List<TalqMessage> serverMessages,
    String? roomId,
  }) {
    final mergedById = <String, TalqMessage>{
      for (final message in localMessages)
        if (roomId == null ||
            message.roomId == null ||
            message.roomId == roomId)
          message.id: message,
    };

    for (final serverMessage in serverMessages) {
      final existingMessage = mergedById[serverMessage.id];
      if (existingMessage == null) {
        mergedById[serverMessage.id] = serverMessage;
        continue;
      }

      mergedById[serverMessage.id] = TalqMessage(
        id: serverMessage.id,
        roomId: serverMessage.roomId ?? existingMessage.roomId,
        content: serverMessage.content,
        senderType: serverMessage.senderType,
        senderName: serverMessage.senderName ?? existingMessage.senderName,
        senderAvatarUrl:
            serverMessage.senderAvatarUrl ?? existingMessage.senderAvatarUrl,
        contentType: serverMessage.contentType,
        fileUrl: serverMessage.fileUrl ?? existingMessage.fileUrl,
        fileName: serverMessage.fileName ?? existingMessage.fileName,
        createdAt: serverMessage.createdAt,
        isRead: serverMessage.isRead || existingMessage.isRead,
        isDelivered: serverMessage.isDelivered || existingMessage.isDelivered,
        replyTo: serverMessage.replyTo ?? existingMessage.replyTo,
        reactions: serverMessage.reactions.isNotEmpty
            ? serverMessage.reactions
            : existingMessage.reactions,
        localFilePath: existingMessage.localFilePath,
        isUploading: false,
        deletedAt: serverMessage.deletedAt ?? existingMessage.deletedAt,
        deletedBy: serverMessage.deletedBy ?? existingMessage.deletedBy,
        editedAt: serverMessage.editedAt ?? existingMessage.editedAt,
      );
    }

    final mergedMessages = mergedById.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return mergedMessages;
  }

  bool get isRatingSubmitted => _isRatingSubmitted;
  int? get rating => _rating;
  String? get ratingComment => _ratingComment;
  bool get showRatingPrompt => _showRatingPrompt;
  bool get isAgentTyping => _isAgentTyping;
  TalqMessage? get replyingTo => _replyingTo;
  bool get isChatVisible => _isChatVisible;
  AppLifecycleState get lifecycleState => _lifecycleState;

  TalqMessage? get pendingNotification => _pendingNotification;

  /// Total unread message count across all rooms (for badge display)
  int get totalUnreadCount =>
      _native?.unread.value ??
      _rooms.fold(0, (sum, room) => sum + room.visitorUnreadCount);

  void _showInAppNotification(TalqMessage message) {
    _notificationTimer?.cancel();
    _pendingNotification = message;
    notifyListeners();
    _notificationTimer = Timer(const Duration(seconds: 5), () {
      dismissNotification();
    });
  }

  void dismissNotification() {
    if (_pendingNotification == null) return;
    _pendingNotification = null;
    _notificationTimer?.cancel();
    notifyListeners();
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  void reportError(
    Object? error, {
    String fallbackMessage = 'Something went wrong. Please try again.',
  }) {
    _setError(error, fallbackMessage: fallbackMessage);
  }

  void _clearError({bool notify = false}) {
    if (_errorMessage == null) return;
    _errorMessage = null;
    if (notify) {
      notifyListeners();
    }
  }

  void _setError(Object? error, {required String fallbackMessage}) {
    final mapped = TalqErrorMapper.toUserMessage(
      error,
      fallbackMessage: fallbackMessage,
    );
    if (mapped.isEmpty) return;
    if (_errorMessage == mapped) return;
    _errorMessage = mapped;
    notifyListeners();
  }

  /// Call this when the app lifecycle changes. [TalqSdkScope] does it for you.
  void setLifecycleState(AppLifecycleState state) {
    if (state == _lifecycleState) return;
    _lifecycleState = state;
    if (usesNativeChat) return;
    if (state == AppLifecycleState.paused) {
      _wentToBackground = true;
      trail.setActive(false);
    } else if (state == AppLifecycleState.resumed) {
      trail.setActive(true);
    }
    if (state != AppLifecycleState.resumed) return;

    if (_wentToBackground) {
      _wentToBackground = false;
      // The system may have cut the connection without telling us.
      if (_sessionReady) _restartLive();
      _catchUp();
    }
    if (_isChatVisible && _roomId != null) unawaited(markAsRead());
  }

  void _onConnectionChange(bool connected) {
    if (_disposed) return;
    if (!connected) {
      _liveDropped = true;
      _offlineTimer ??= Timer(_offlineAfter, () => _setOffline(true));
      return;
    }
    _setOffline(false);
    if (_liveDropped) {
      _liveDropped = false;
      _catchUp();
    }
  }

  void _setOffline(bool value) {
    _offlineTimer?.cancel();
    _offlineTimer = null;
    if (_isOffline == value) return;
    _isOffline = value;
    notifyListeners();
  }

  /// Fetches what may have been missed while the connection was down.
  void _catchUp() {
    if (_disposed || _lifecycleState != AppLifecycleState.resumed) return;
    if (!_sessionReady) {
      if (_request != null) unawaited(_signIn(quiet: true));
      return;
    }
    unawaited(_fetchRooms(quiet: true));
    if (_messagesRoomId != null && _messagesRoomId == _roomId) {
      unawaited(_fetchMessages(roomId: _messagesRoomId, quiet: true));
    }
  }

  /// Runs [action] in a moment, unless the session has ended by then.
  void _soon(void Function() action) {
    final epoch = _epoch;
    Future.delayed(const Duration(seconds: 5), () {
      if (!_disposed && epoch == _epoch) action();
    });
  }

  /// Call this when the chat view becomes visible (mounted/resumed)
  void setChatVisible(bool visible) {
    _isChatVisible = visible;
    if (usesNativeChat) return;
    if (visible &&
        _roomId != null &&
        _lifecycleState == AppLifecycleState.resumed) {
      markAsRead();
    }
  }

  void setReplyingTo(TalqMessage? message) {
    _replyingTo = message;
    notifyListeners();
  }

  /// Signs the customer in and connects the chat. Safe to call often: it only
  /// goes to the server when there is someone new to identify, a new push token,
  /// or no session yet. When the connection is bad it keeps trying by itself.
  Future<void> initialize({
    String? firstName,
    String? lastName,
    String? email,
    String? currentPage,
    Map<String, dynamic>? metadata,
    String? pushToken,
  }) async {
    final native = _native;
    if (native != null) {
      await native.identify(
        firstName: firstName,
        lastName: lastName,
        email: email,
        metadata: metadata,
        pushToken: pushToken,
      );
      if (_isInitialized || _disposed) return;
      _isInitialized = true;
      notifyListeners();
      return;
    }
    final asked = _SignInRequest(
      firstName: firstName,
      lastName: lastName,
      email: email,
      metadata: metadata,
      pushToken: pushToken,
    );
    final request = asked.over(_request);
    if (_request == null || !asked.isEmpty) _request = request;

    if (_needsSignIn(request)) await _signIn();
    if (currentPage != null && _sessionReady) {
      unawaited(updatePage(currentPage));
    }
  }

  bool _needsSignIn(_SignInRequest request) {
    if (!_sessionReady) return true;
    // The server merges customers by email, so a new email has to reach it or
    // their history stays on another device.
    if (request.emailKey != null && request.emailKey != _identifiedEmail) {
      return true;
    }
    final push = request.pushToken;
    return push != null && push.isNotEmpty && push != _sentPushToken;
  }

  Future<void> _signIn({bool quiet = false}) {
    final current = _signingIn;
    if (current != null) return current;
    late final Future<void> run;
    run = _runSignIn(quiet: quiet).whenComplete(() {
      if (identical(_signingIn, run)) _signingIn = null;
    });
    return _signingIn = run;
  }

  Future<void> _runSignIn({required bool quiet}) async {
    _SignInRequest request;
    bool ok;
    do {
      request = _request ?? const _SignInRequest();
      ok = await _signInOnce(request, quiet: quiet);
      // Someone may have been identified while this was under way.
    } while (!_disposed &&
        !identical(request, _request ?? request) &&
        (!ok || _needsSignIn(_request!)));
  }

  Future<bool> _signInOnce(
    _SignInRequest request, {
    required bool quiet,
  }) async {
    final epoch = _epoch;
    _retryTimer?.cancel();
    if (!quiet) _clearError();
    _isLoading = true;
    notifyListeners();

    try {
      await _hydrated;
      await _forgetSomeoneElse(request.emailKey);

      final deviceId = await AuthManager.getDeviceId();
      final deviceInfo = await DeviceInfoCollector.collect();

      Future<QueryResult> ask(String? signed) => _useCases.initVisitor(
        deviceId: deviceId,
        platform: AuthManager.getPlatform(),
        identityToken: signed,
        firstName: request.firstName,
        lastName: request.lastName,
        email: request.email,
        metadata: request.metadata,
        pushToken: request.pushToken,
        deviceInfo: deviceInfo.isEmpty
            ? null
            : {
                'deviceModel': deviceInfo['deviceModel'],
                'osVersion': deviceInfo['osVersion'],
                'appVersion': deviceInfo['appVersion'],
                'browser': deviceInfo['browser'],
                'browserVersion': deviceInfo['browserVersion'],
                'browserLanguage': deviceInfo['browserLanguage'],
                'os': deviceInfo['os'],
              },
      );
      var signed = await _freshIdentity();
      if (_disposed || epoch != _epoch) return false;
      var result = await ask(signed);
      if (signed != null &&
          '${result.exception}'.contains('invalid identity token')) {
        // it may have run out between being made and being used
        signed = await _freshIdentity();
        if (_disposed || epoch != _epoch) return false;
        result = await ask(signed);
      }
      if (_disposed || epoch != _epoch) return false;
      if (result.hasException) throw result.exception!;

      final data = result.data!['initVisitor'] as Map<String, dynamic>;
      await AuthManager.saveToken(data['token']);
      if (_disposed || epoch != _epoch) return false;
      _onSignedIn(data, request);
      return true;
    } catch (error) {
      if (_disposed || epoch != _epoch) return false;
      debugPrint('[TalqController] sign-in failed: $error');
      // With a cached workspace there is something to show. Without one the
      // skeleton stays up instead of a row of empty cards.
      if (_workspace != null) _isInitialized = true;
      if (error is _NoIdentityYet ||
          TalqErrorMapper.isConnectionProblem(error)) {
        _setOffline(true);
        _retrySignIn();
      }
      _setError(error, fallbackMessage: 'Unable to start chat right now.');
      return false;
    } finally {
      if (epoch == _epoch) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Tries again after a bad connection, waiting longer each time.
  void _retrySignIn() {
    _retryTimer?.cancel();
    final wait = _retryFirst * math.pow(2, math.min(_retries++, 4)).toInt();
    _retryTimer = Timer(wait > _retryLongest ? _retryLongest : wait, () {
      // In the background, coming back to the app tries instead.
      if (_disposed || _lifecycleState == AppLifecycleState.paused) return;
      if (!_sessionReady) unawaited(_signIn(quiet: true));
    });
  }

  /// Signs in again after the server turned the session down.
  Future<bool> _signInAgain() async {
    final last = _lastReauth;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return false;
    }
    _lastReauth = DateTime.now();
    await _signIn(quiet: true);
    return _sessionReady;
  }

  /// Runs a request, and once more with a fresh session if this one expired.
  Future<QueryResult> _withSession(Future<QueryResult> Function() call) async {
    final result = await call();
    if (!TalqErrorMapper.isUnauthorized(result.exception)) return result;
    return await _signInAgain() ? await call() : result;
  }

  /// Drops cached conversations that belong to another customer on this phone.
  Future<void> _forgetSomeoneElse(String? emailKey) async {
    if (emailKey == null) return;
    final owner = await TalqCache.getOwner();
    if (owner == null || owner == emailKey) return;
    _forgetConversations();
    await TalqCache.saveRooms(const []);
    notifyListeners();
  }

  void _forgetConversations() {
    _fetchVersion++;
    _rooms = [];
    _visibleRoomCount = 0;
    _messages = [];
    _messageCache.clear();
    _messagesRoomId = null;
    _roomId = null;
    _roomStatus = RoomStatus.open;
    _rating = null;
    _ratingComment = null;
    _isRatingSubmitted = false;
    _showRatingPrompt = false;
    _isAgentTyping = false;
    _replyingTo = null;
    _pendingNotification = null;
    _draft++;
    _draftOpen = false;
    _draftRooms.clear();
    _unsentDraft = [];
  }

  void _onSignedIn(Map<String, dynamic> data, _SignInRequest request) {
    final visitor = TalqVisitor.fromJson(data['visitor']);
    if (_visitor != null && _visitor!.id != visitor.id) _forgetConversations();
    _visitor = visitor;

    final workspaceJson = Map<String, dynamic>.from(data['workspace'] as Map);
    final avatars = (data['agentAvatars'] as List?)?.cast<String>() ?? [];
    _workspace = TalqWorkspace.fromJson(
      workspaceJson,
    ).copyWith(agentAvatars: avatars);
    _applyBrandColor(_workspace?.primaryColor ?? '');
    unawaited(TalqCache.saveWorkspace(workspaceJson, agentAvatars: avatars));

    final faqs = _maps(data['faqs']);
    _faqs = faqs.map(TalqFAQ.fromJson).toList();
    unawaited(TalqCache.saveFaqs(faqs));

    _setRooms(_maps(data['visitor']['rooms']), resetVisibleWindow: true);
    if (request.emailKey != null) {
      unawaited(TalqCache.saveOwner(request.emailKey!));
    }

    _sessionReady = true;
    _isInitialized = true;
    _identifiedEmail = request.emailKey;
    _sentPushToken = request.pushToken ?? _sentPushToken;
    _retries = 0;
    _setOffline(false);
    trail.ready();
    _clearError();

    // Get the latest conversation ready, unless one is already on screen.
    if (_roomId == null && !_isChatVisible && !_draftOpen) {
      _pickLatestRoom();
    }
    _restartLive();
    final openRoom = _roomId;
    if (openRoom != null) {
      unawaited(_fetchMessages(roomId: openRoom, quiet: true));
    }
    unawaited(fetchWidgetConfig());
  }

  void _pickLatestRoom() {
    if (_rooms.isEmpty) return;
    final room = _rooms.firstWhere(
      (r) => r.status == RoomStatus.open || r.status == RoomStatus.assigned,
      orElse: () => _rooms.first,
    );
    _roomId = room.id;
    _roomStatus = room.status;
    _rating = room.rating;
    _ratingComment = room.ratingComment;
    _isRatingSubmitted = room.rating != null;
  }

  void _applyBrandColor(String hex) {
    if (hex.isEmpty) return;
    try {
      final c = TalqTheme.fromHex(hex);
      _theme = _theme.copyWith(
        primaryColor: c,
        userBubbleColor: c,
        userTextColor: _onPrimary(c),
        resolvedTextColor: TalqTheme.resolvedAccentFor(c),
        resolvedBackgroundColor: TalqTheme.resolvedSurfaceFor(c),
      );
      unawaited(AuthManager.savePrimaryColor(hex));
    } catch (_) {
      // Not a colour: keep the current theme.
    }
  }

  static List<Map<String, dynamic>> _maps(dynamic list) => (list as List? ?? [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();

  void _setRooms(
    List<Map<String, dynamic>> json, {
    bool resetVisibleWindow = false,
  }) {
    _rooms = json.map(TalqRoom.fromJson).toList();
    _sortRooms();
    _syncVisibleRoomCount(reset: resetVisibleWindow);
    unawaited(TalqCache.saveRooms(json));
  }

  /// Prepares the controller for a new conversation locally without creating a room on the backend.
  /// The room will be created when the first message is sent.
  void prepareNewConversation() {
    _fetchVersion++;
    _keepUnsentDraft();
    _draft++;
    _draftOpen = true;
    _roomId = null;
    _messagesRoomId = null;
    // What could not be sent last time is still there to send again.
    _messages = _unsentDraft;
    _unsentDraft = [];
    _hasMoreMessages = false;
    _isRoomLoading = false;
    _roomStatus = RoomStatus.open;
    _rating = null;
    _ratingComment = null;
    _isRatingSubmitted = false;
    _showRatingPrompt = false;
    _isAgentTyping = false;
    _replyingTo = null;
    _isChatVisible = false;
    notifyListeners();
  }

  void _keepUnsentDraft() {
    if (!_draftOpen) return;
    _draftOpen = false;
    final failed = _messages.where((m) => m.sendFailed).toList();
    if (failed.isNotEmpty) _unsentDraft = failed;
  }

  /// Forces creation of a brand new conversation on the backend
  Future<void> startNewConversation() async {
    if (!_isInitialized) {
      await initialize();
    }

    _clearError();
    _isLoading = true;
    notifyListeners();

    try {
      final result = await _withSession(_useCases.startNewConversation);
      if (result.hasException) {
        _setError(
          result.exception,
          fallbackMessage: 'Unable to start a new conversation right now.',
        );
        return;
      }

      final roomData = result.data!['startNewConversation'];
      final newRoom = TalqRoom.fromJson(roomData);

      _rooms.insert(0, newRoom);
      _sortRooms();
      _syncVisibleRoomCount();
      _roomId = newRoom.id;
      _messagesRoomId = newRoom.id;
      _roomStatus = newRoom.status;
      _messages = [];
      _hasMoreMessages = false;
      _isRoomLoading = false;
      _showRatingPrompt = false;
      _isRatingSubmitted = false;

      if (newRoom.lastMessage != null) {
        _messages.add(newRoom.lastMessage!);
      }
      _cacheCurrentRoomMessages();

      _startTypingSubscription();
      _ensureLive();

      _clearError();
      notifyListeners();
    } catch (e) {
      _setError(
        e,
        fallbackMessage: 'Unable to start a new conversation right now.',
      );
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Refreshes the list of visitor rooms
  Future<void> fetchRooms({bool resetVisibleWindow = false}) =>
      _fetchRooms(resetVisibleWindow: resetVisibleWindow);

  /// [quiet] refreshes in the background: a failure is not the customer's
  /// problem, they still have what was there before.
  Future<void> _fetchRooms({
    bool resetVisibleWindow = false,
    bool quiet = false,
  }) async {
    final native = _native;
    if (native != null) return native.refresh();
    if (!_isFetchingMoreRooms) _roomsExhausted = false;
    final epoch = _epoch;
    final result = await _withSession(_useCases.fetchRooms);
    if (_disposed || epoch != _epoch) return;
    if (!result.hasException) {
      if (!quiet) _clearError();
      _setRooms(
        _maps(result.data?['visitorRooms']),
        resetVisibleWindow: resetVisibleWindow,
      );
      notifyListeners();
      return;
    }
    if (quiet || _rooms.isNotEmpty) return;
    _setError(
      result.exception,
      fallbackMessage: 'Unable to load conversations right now.',
    );
  }

  /// Fetches the server-driven SDK config (timers, upload limits, feature
  /// flags, min SDK version, etc). Forward-compatible: if the backend
  /// hasn't shipped the `widgetConfig` resolver yet, this fails silently
  /// and the SDK keeps using [TalqWidgetConfig.defaults].
  Future<void> fetchWidgetConfig() async {
    if (usesNativeChat) return;
    try {
      final result = await _useCases.fetchWidgetConfig();
      if (result.hasException) return;
      final raw = result.data?['widgetConfig'];
      if (raw is! Map) return;
      final json = Map<String, dynamic>.from(raw);
      _widgetConfig = TalqWidgetConfig.fromJson(json);
      unawaited(TalqCache.saveWidgetConfig(json));
      if (_disposed) return;
      notifyListeners();
    } catch (e) {
      // Server hasn't implemented widgetConfig yet, network glitch, etc.
      // Defaults stay in effect; not an error worth surfacing.
      debugPrint('[TalqController] widgetConfig fetch skipped: $e');
    }
  }

  /// Completely resets the current session and visitor identity
  Future<void> resetSession() async {
    final native = _native;
    if (native != null) {
      _isInitialized = false;
      _errorMessage = null;
      notifyListeners();
      return native.reset();
    }
    _epoch++;
    trail.clear();
    _retryTimer?.cancel();
    _retries = 0;
    _signingIn = null;
    _request = null;
    _sessionReady = false;
    _isInitialized = false;
    _identifiedEmail = null;
    _sentPushToken = null;
    _lastReauth = null;
    _visitor = null;
    _isRoomLoading = false;
    _isFetchingMoreRooms = false;
    _isLoading = false;
    _liveDropped = false;
    _forgetConversations();
    _stopLive();
    _setOffline(false);
    notifyListeners();
    _client.closeLiveConnection();
    await AuthManager.resetSession();
    await TalqCache.clear();
  }

  Future<void> fetchMoreRooms() async {
    if (_isFetchingMoreRooms) return;

    if (hasMoreRoomsToDisplay) {
      _visibleRoomCount = math.min(
        _visibleRoomCount + _roomListChunkSize,
        _rooms.length,
      );
      notifyListeners();
      return;
    }

    if (_roomsExhausted) return;

    _isFetchingMoreRooms = true;
    notifyListeners();

    final previousRoomCount = _rooms.length;
    try {
      await fetchRooms();
      if (_rooms.length > previousRoomCount && hasMoreRoomsToDisplay) {
        _visibleRoomCount = math.min(
          _visibleRoomCount + _roomListChunkSize,
          _rooms.length,
        );
      } else {
        _roomsExhausted = true;
      }
    } finally {
      _isFetchingMoreRooms = false;
      notifyListeners();
    }
  }

  /// Fetches conversation history for a specific room or the active one
  Future<void> fetchMessages({String? roomId, bool isLoadMore = false}) =>
      _fetchMessages(roomId: roomId, isLoadMore: isLoadMore);

  Future<void> _fetchMessages({
    String? roomId,
    bool isLoadMore = false,
    bool quiet = false,
  }) async {
    if (usesNativeChat) return;
    final targetRoomId = roomId ?? _roomId;
    if (targetRoomId == null) return;

    // Switch whenever the thread on screen belongs to a different room than
    // the one requested. Compared against _messagesRoomId, not _roomId: the
    // latter is reassigned by initialize() without clearing _messages, so a
    // fetch for room A could merge into room B's list.
    final isSwitchingRoom = !isLoadMore && targetRoomId != _messagesRoomId;

    if (isLoadMore) {
      if (_isFetchingMore || !_hasMoreMessages) return;
      _isFetchingMore = true;
      notifyListeners();
    } else {
      _fetchVersion++;
      if (isSwitchingRoom) {
        _keepUnsentDraft();
        _roomId = targetRoomId;
        _messagesRoomId = targetRoomId;
        _hasMoreMessages = false;
        // Seed status/rating from the room we already hold in the list, so the
        // closed + rating banner renders the moment the conversation opens.
        // Previously this blanked to `open` and only corrected once the
        // network round-trip landed, so the banner appeared late (or not at
        // all on a slow connection). _fetchRoomStatus() still confirms it.
        TalqRoom? known;
        for (final r in _rooms) {
          if (r.id == targetRoomId) {
            known = r;
            break;
          }
        }
        _roomStatus = known?.status ?? RoomStatus.open;
        _rating = known?.rating;
        _ratingComment = known?.ratingComment;
        _isRatingSubmitted = known?.rating != null;
        _showRatingPrompt = false;
        _replyingTo = null;

        _isAgentTyping = false;
        _typingTimer?.cancel();
        _startTypingSubscription();

        final cachedMessages = _messageCache[targetRoomId];
        if (cachedMessages != null) {
          _messages = List<TalqMessage>.from(cachedMessages);
          _isRoomLoading = false;
        } else {
          _messages = [];
          _isRoomLoading = true;
        }
        notifyListeners();
      } else if (_messages.isEmpty) {
        final cachedMessages = _messageCache[targetRoomId];
        if (cachedMessages != null) {
          _messages = List<TalqMessage>.from(cachedMessages);
          _isRoomLoading = false;
        } else {
          _isRoomLoading = true;
        }
        notifyListeners();
      } else {
        _isRoomLoading = false;
      }
    }

    String? afterCursor;
    if (isLoadMore) {
      for (final message in _messages.reversed) {
        if (message.isPending) continue;
        afterCursor = message.id;
        break;
      }
    }

    if (!isLoadMore) {
      unawaited(markAsDelivered(targetRoomId));
    }

    final result = await _withSession(
      () => _useCases.fetchRoomMessages(
        roomId: targetRoomId,
        afterCursor: afterCursor,
      ),
    );
    if (_disposed) return;

    // Discard any response that is not for the room currently open. This must
    // be keyed on the room ALONE: several call sites reassign _roomId without
    // bumping _fetchVersion, so a version check (or an AND of the two) let a
    // late response for a previous room merge into the open thread — which is
    // how messages from one chat started appearing inside another.
    // Room-only is also what fixes the opposite bug: two racing fetches for the
    // SAME room may both apply, instead of both being thrown away and leaving
    // the thread empty.
    if (isLoadMore) _isFetchingMore = false;
    if (targetRoomId != _roomId || targetRoomId != _messagesRoomId) return;

    if (result.hasException) {
      _isRoomLoading = false;
      if (quiet && _messages.isNotEmpty) {
        notifyListeners();
        return;
      }
      _setError(
        result.exception,
        fallbackMessage: isLoadMore
            ? 'Unable to load older messages.'
            : 'Unable to load messages right now.',
      );
      notifyListeners();
      return;
    }

    final roomData = result.data?['room'];
    if (roomData == null) {
      _isRoomLoading = false;
      _setError(
        null,
        fallbackMessage: 'This conversation is unavailable right now.',
      );
      notifyListeners();
      return;
    }

    if (!quiet) _clearError();
    final messagesData = roomData['messages'];
    final List edges = messagesData?['edges'] ?? [];
    final pageInfo = messagesData?['pageInfo'];

    List<TalqMessage> newMessages = [];

    try {
      newMessages = edges.map((e) => TalqMessage.fromJson(e['node'])).toList();
    } catch (e) {
      _setError(e, fallbackMessage: 'Unable to parse messages right now.');
    }

    _hasMoreMessages = pageInfo?['hasNextPage'] ?? false;
    debugPrint(
      '[TalqController] fetchMessages: isLoadMore=$isLoadMore, newMessages=${newMessages.length}, hasMoreMessages=$_hasMoreMessages, totalMessages=${_messages.length}, afterCursor=$afterCursor',
    );

    _messages = _mergeMessagesNewestFirst(
      localMessages: _messages,
      serverMessages: newMessages,
      roomId: targetRoomId,
    );

    if (!isLoadMore) {
      if (roomId != null) {
        await _fetchRoomStatus(quiet: quiet);
        if (_disposed || targetRoomId != _roomId) return;
      }
      _ensureLive();
    }

    _cacheMessagesForRoom(targetRoomId, _messages);
    _isRoomLoading = false;
    notifyListeners();

    if (_isChatVisible && !isLoadMore) {
      markAsRead();
    }
  }

  /// Sends a new message. It shows at once, and stays in the conversation
  /// marked as not sent if it cannot be delivered: see [retryMessage].
  Future<void> sendMessage(
    String content, {
    ContentType contentType = ContentType.text,
    String? fileUrl,
    String? fileName,
    String? tempId,
  }) async {
    if (content.trim().isEmpty && fileUrl == null) return;
    await _send(
      _newMessage(
        content: content,
        contentType: contentType,
        fileUrl: fileUrl,
        fileName: fileName,
        tempId: tempId,
      ),
    );
  }

  /// Picks and sends a file (image or PDF)
  Future<void> sendFile(String filePath, {String? caption}) async {
    final extension = path.extension(filePath).toLowerCase();

    ContentType contentType = ContentType.text;
    if (['.jpg', '.jpeg', '.png', '.gif', '.webp'].contains(extension)) {
      contentType = ContentType.image;
    } else if (extension == '.pdf') {
      contentType = ContentType.pdf;
    }

    // Its own name stays on the device. The server gives it its final one.
    final fileName =
        (contentType == ContentType.image ? 'photo' : 'document') + extension;

    final trimmedCaption = caption?.trim() ?? '';
    await _send(
      _newMessage(
        content: trimmedCaption.isNotEmpty
            ? trimmedCaption
            : (contentType == ContentType.text ? 'Attachment' : ' '),
        contentType: contentType,
        fileName: fileName,
        localFilePath: filePath,
      ),
    );
  }

  /// Sends a message that failed once more.
  Future<void> retryMessage(String messageId) async {
    final index = _messages.indexWhere(
      (m) => m.id == messageId && m.sendFailed,
    );
    if (index == -1) return;
    final message = _messages[index].copyWith(
      sendFailed: false,
      isUploading: true,
    );
    _clearError();
    await _send(message, isRetry: true);
  }

  /// Removes a message that failed, without sending it.
  void discardMessage(String messageId) {
    final before = _messages.length;
    _messages = _messages
        .where((m) => m.id != messageId || !m.sendFailed)
        .toList();
    if (_messages.length == before) return;
    _cacheCurrentRoomMessages();
    _clearError();
    notifyListeners();
    if (_roomId != null) unawaited(_fetchRooms(quiet: true));
  }

  TalqMessage _newMessage({
    required String content,
    required ContentType contentType,
    String? fileUrl,
    String? fileName,
    String? localFilePath,
    String? tempId,
  }) {
    final now = DateTime.now();
    return TalqMessage(
      id: tempId ?? 'temp-${now.millisecondsSinceEpoch}-${_tempCount++}',
      roomId: _roomId,
      content: content,
      senderType: SenderType.visitor,
      contentType: contentType,
      fileUrl: fileUrl,
      fileName: fileName,
      localFilePath: localFilePath,
      isUploading: true,
      createdAt: now,
      replyTo: _replyingTo,
    );
  }

  Future<void> _send(TalqMessage message, {bool isRetry = false}) async {
    // Where it goes is settled now. The customer can open another chat while a
    // photo uploads, and it must still land in this one.
    final thread = _Thread(_roomId, _draft);
    final epoch = _epoch;
    if (!isRetry) _replyingTo = null;
    _putMessage(thread, message);
    notifyListeners();

    try {
      final localFile = message.localFilePath;
      if (localFile != null && message.fileUrl == null) {
        final url = await _upload(localFile, message.fileName);
        // Kept, so sending again does not upload it again.
        message = message.copyWith(fileUrl: url);
        _putMessage(thread, message);
      }

      thread.roomId ??= await _roomForDraft(thread.draft);
      final roomId = thread.roomId!;
      _showInRoomList(roomId, message);
      notifyListeners();

      final result = await _withSession(
        () => _useCases.sendVisitorMessage(
          roomId: roomId,
          content: message.content,
          contentType: message.contentType,
          fileUrl: message.fileUrl,
          fileName: message.fileName,
          replyToId: message.replyTo?.id,
        ),
      );
      if (_disposed || epoch != _epoch) return;
      if (result.hasException) throw result.exception!;

      final sent = TalqMessage.fromJson(result.data!['sendVisitorMessage']);
      _replaceMessage(thread, message.id, sent);
      _showInRoomList(roomId, sent);
      _clearError();
      notifyListeners();
    } catch (error) {
      if (_disposed || epoch != _epoch) return;
      debugPrint('[TalqController] message not sent: $error');
      final failed = message.copyWith(sendFailed: true, isUploading: false);
      if (thread.roomId == null && !_isOnScreen(thread)) {
        // They left before the conversation existed. It waits for the next one.
        _unsentDraft = [failed, ..._unsentDraft];
      } else if (_putMessage(thread, failed, onlyIfThere: true)) {
        if (thread.roomId != null) _showInRoomList(thread.roomId!, failed);
      }
      _setError(error, fallbackMessage: 'Unable to send message right now.');
      notifyListeners();
    }
  }

  Future<String> _upload(String filePath, String? fileName) async {
    Future<String> upload() =>
        _useCases.uploadFile(filePath, overrideFileName: fileName);
    try {
      return await upload();
    } catch (error) {
      if (!TalqErrorMapper.isUnauthorized(error) || !await _signInAgain()) {
        rethrow;
      }
      return upload();
    }
  }

  /// The room of a new conversation. Messages sent quickly one after another
  /// share it, instead of each opening their own.
  Future<String> _roomForDraft(int draft) async {
    final creating = _draftRooms[draft] ??= _createRoom(draft);
    try {
      return (await creating).id;
    } catch (_) {
      if (identical(_draftRooms[draft], creating)) {
        unawaited(_draftRooms.remove(draft));
      }
      rethrow;
    }
  }

  Future<TalqRoom> _createRoom(int draft) async {
    final epoch = _epoch;
    final result = await _withSession(_useCases.startNewConversation);
    if (result.hasException) throw result.exception!;
    final room = TalqRoom.fromJson(result.data!['startNewConversation']);
    if (_disposed || epoch != _epoch) return room;

    if (!_rooms.any((r) => r.id == room.id)) _rooms.insert(0, room);
    _sortRooms();
    if (_roomId == null && _draft == draft) {
      _draftOpen = false;
      _roomId = room.id;
      _messagesRoomId = room.id;
      _roomStatus = room.status;
      _showRatingPrompt = false;
      _isRatingSubmitted = false;
      _startTypingSubscription();
      _ensureLive();
    }
    return room;
  }

  bool _isOnScreen(_Thread thread) => thread.roomId == null
      ? _roomId == null && _draft == thread.draft
      : _messagesRoomId == thread.roomId;

  void _editThread(
    _Thread thread,
    List<TalqMessage> Function(List<TalqMessage> messages) edit,
  ) {
    if (_isOnScreen(thread)) {
      _messages = edit(List.of(_messages));
      _cacheCurrentRoomMessages();
    } else if (thread.roomId != null) {
      final cached = _messageCache[thread.roomId];
      if (cached != null) _messageCache[thread.roomId!] = edit(List.of(cached));
    }
  }

  /// Adds the message, or updates it in place. With [onlyIfThere] a message
  /// that has since arrived another way is not brought back.
  bool _putMessage(
    _Thread thread,
    TalqMessage message, {
    bool onlyIfThere = false,
  }) {
    final own = message.copyWith(roomId: thread.roomId);
    var put = false;
    _editThread(thread, (messages) {
      final index = messages.indexWhere((m) => m.id == message.id);
      if (index != -1) {
        messages[index] = own;
        put = true;
      } else if (!onlyIfThere) {
        messages.insert(0, own);
        put = true;
      }
      return messages;
    });
    return put;
  }

  void _replaceMessage(_Thread thread, String tempId, TalqMessage sent) {
    _editThread(thread, (messages) {
      final index = messages.indexWhere((m) => m.id == tempId);
      if (index == -1) return messages;
      final old = messages[index];
      messages[index] = sent.copyWith(
        isRead: sent.isRead || old.isRead,
        isDelivered: sent.isDelivered || old.isDelivered,
        // Shown from the phone, so the picture does not load again.
        localFilePath: old.localFilePath,
      );
      return _mergeMessagesNewestFirst(
        localMessages: messages,
        serverMessages: const [],
      );
    });
  }

  void _showInRoomList(String roomId, TalqMessage message) {
    final index = _rooms.indexWhere((r) => r.id == roomId);
    if (index == -1) return;
    _rooms[index] = _rooms[index].copyWith(
      lastMessageAt: message.createdAt,
      lastMessage: message,
    );
    _sortRooms();
  }

  /// Notifies the backend that the visitor is typing
  Future<void> sendTyping(String roomId) async {
    await _useCases.sendTyping(roomId);
  }

  /// Updates the visitor's current viewing page
  Future<void> updatePage(String page) async {
    if (usesNativeChat) return;
    if (_roomId == null) return;

    final result = await _useCases.updateVisitorPage(
      roomId: _roomId!,
      page: page,
    );
    if (result.hasException) {
      debugPrint('[TalqController] page not updated: ${result.exception}');
      return;
    }

    if (_visitor != null) {
      _visitor = _visitor!.copyWith(currentPage: page);
      notifyListeners();
    }
  }

  Future<void> markAsRead() async {
    if (usesNativeChat) return;
    if (_roomId == null) return;
    if (!_isChatVisible || _lifecycleState != AppLifecycleState.resumed) return;

    final roomIndex = _rooms.indexWhere((r) => r.id == _roomId);
    if (roomIndex != -1) {
      final room = _rooms[roomIndex];
      if (room.visitorUnreadCount > 0) {
        _rooms[roomIndex] = TalqRoom(
          id: room.id,
          status: room.status,
          unreadCount: room.unreadCount,
          visitorUnreadCount: 0,
          lastMessageAt: room.lastMessageAt,
          lastMessage: room.lastMessage,
          createdAt: room.createdAt,
          rating: room.rating,
          ratingComment: room.ratingComment,
          assigneeName: room.assigneeName,
          assigneeAvatarUrl: room.assigneeAvatarUrl,
        );
        _sortRooms();
        notifyListeners();
      }
    }

    // Receipts are sent again by the next refresh, so a failure stays quiet.
    final result = await _useCases.markMessagesAsRead(_roomId!);
    if (result.hasException) {
      debugPrint('[TalqController] not marked as read: ${result.exception}');
    }
  }

  Future<void> markAsDelivered(String roomID) async {
    final result = await _useCases.markMessagesAsDelivered(roomID);
    if (result.hasException) {
      debugPrint(
        '[TalqController] not marked as delivered: ${result.exception}',
      );
    }
  }

  void _stopLive() {
    for (final subscription in [
      _messageSubscription,
      _messageUpdatedSubscription,
      _typingSubscription,
      _roomSubscription,
      _workspaceSubscription,
    ]) {
      unawaited(subscription?.cancel());
    }
    _messageSubscription = null;
    _messageUpdatedSubscription = null;
    _typingSubscription = null;
    _roomSubscription = null;
    _workspaceSubscription = null;
  }

  void _ensureLive() {
    if (_messageSubscription == null) _startMessageSubscription();
    if (_workspaceSubscription == null) _startWorkspaceSubscription();
  }

  /// Opens a new live connection, with the session that is current now.
  void _restartLive() {
    _stopLive();
    _client.closeLiveConnection();
    _startMessageSubscription();
    _startWorkspaceSubscription();
    if (_roomId != null) _startTypingSubscription();
  }

  void _startMessageSubscription() {
    _messageSubscription?.cancel();

    _messageSubscription = _useCases.subscribeVisitorNewMessage().listen(
      (result) async {
        if (result.data != null) {
          final newMessage = TalqMessage.fromJson(
            result.data!['visitorNewMessage'],
          );

          final roomIndex = _rooms.indexWhere((r) => r.id == newMessage.roomId);
          if (roomIndex != -1) {
            final room = _rooms[roomIndex];
            _rooms[roomIndex] = TalqRoom(
              id: room.id,
              status: room.status,
              unreadCount: room.unreadCount,
              visitorUnreadCount:
                  (newMessage.senderType != SenderType.visitor &&
                      newMessage.roomId != _roomId)
                  ? room.visitorUnreadCount + 1
                  : room.visitorUnreadCount,
              lastMessageAt: newMessage.createdAt,
              lastMessage: newMessage,
              createdAt: room.createdAt,
              rating: room.rating,
              ratingComment: room.ratingComment,
              assigneeName: room.assigneeName,
              assigneeAvatarUrl: room.assigneeAvatarUrl,
            );
            _sortRooms();
            notifyListeners();
          } else {
            await fetchRooms();
          }

          if (newMessage.senderType != SenderType.visitor && !_isChatVisible) {
            _showInAppNotification(newMessage);
          }

          if (newMessage.roomId == _roomId && _messagesRoomId == _roomId) {
            final existingIdx = _messages.indexWhere((m) {
              return m.id == newMessage.id ||
                  (m.isPending &&
                      m.contentType == newMessage.contentType &&
                      m.content == newMessage.content &&
                      m.senderType == newMessage.senderType);
            });

            if (existingIdx != -1) {
              final oldMsg = _messages[existingIdx];
              final persistedMessage = TalqMessage(
                id: newMessage.id,
                roomId: newMessage.roomId,
                content: newMessage.content,
                senderType: newMessage.senderType,
                senderName: newMessage.senderName,
                senderAvatarUrl: newMessage.senderAvatarUrl,
                contentType: newMessage.contentType,
                fileUrl: newMessage.fileUrl,
                fileName: newMessage.fileName,
                createdAt: newMessage.createdAt,
                isRead: newMessage.isRead || oldMsg.isRead,
                isDelivered: newMessage.isDelivered || oldMsg.isDelivered,
                replyTo: newMessage.replyTo,
                reactions: newMessage.reactions,
                localFilePath: oldMsg.localFilePath,
              );
              _messages[existingIdx] = persistedMessage;
            } else {
              _messages.insert(0, newMessage);

              if (newMessage.senderType != SenderType.visitor) {
                markAsDelivered(_roomId!);
                if (_isChatVisible) {
                  markAsRead();
                }
              }
            }
            _cacheCurrentRoomMessages();
            notifyListeners();
          } else {
            // Keep cached history for inactive rooms in sync so reopening
            // the chat shows the latest message without waiting for a refetch.
            final cached = _messageCache[newMessage.roomId];
            if (cached != null) {
              final alreadyCached = cached.any((m) => m.id == newMessage.id);
              if (!alreadyCached) {
                cached.insert(0, newMessage);
              }
            }
          }
        }
      },
      onError: (error) {
        debugPrint('[TalqController] Message Subscription Error: $error');
        _soon(() {
          _startMessageSubscription();
          _catchUp();
        });
      },
    );

    _startRoomSubscription();
    _startMessageUpdatedSubscription();
  }

  void _startMessageUpdatedSubscription() {
    _messageUpdatedSubscription?.cancel();
    _messageUpdatedSubscription = _useCases
        .subscribeVisitorMessageUpdated()
        .listen(
          (result) {
            if (result.data == null) return;
            final raw = result.data!['visitorMessageUpdated'];
            if (raw == null) return;
            final updated = TalqMessage.fromJson(raw);

            if (updated.roomId == _roomId && _messagesRoomId == _roomId) {
              final idx = _messages.indexWhere((m) => m.id == updated.id);
              if (idx != -1) {
                final old = _messages[idx];
                _messages[idx] = TalqMessage(
                  id: updated.id,
                  roomId: updated.roomId ?? old.roomId,
                  content: updated.content,
                  senderType: updated.senderType,
                  senderName: updated.senderName ?? old.senderName,
                  senderAvatarUrl:
                      updated.senderAvatarUrl ?? old.senderAvatarUrl,
                  contentType: updated.contentType,
                  fileUrl: updated.fileUrl,
                  fileName: updated.fileName,
                  createdAt: old.createdAt,
                  isRead: updated.isRead || old.isRead,
                  isDelivered: updated.isDelivered || old.isDelivered,
                  replyTo: updated.replyTo ?? old.replyTo,
                  reactions: updated.reactions,
                  deletedAt: updated.deletedAt,
                  deletedBy: updated.deletedBy,
                  editedAt: updated.editedAt,
                );
                _cacheCurrentRoomMessages();
                notifyListeners();
              }
            }

            final roomIdx = _rooms.indexWhere((r) => r.id == updated.roomId);
            if (roomIdx != -1) {
              final room = _rooms[roomIdx];
              if (room.lastMessage?.id == updated.id) {
                _rooms[roomIdx] = TalqRoom(
                  id: room.id,
                  status: room.status,
                  unreadCount: room.unreadCount,
                  visitorUnreadCount: room.visitorUnreadCount,
                  lastMessageAt: room.lastMessageAt,
                  lastMessage: updated,
                  createdAt: room.createdAt,
                  rating: room.rating,
                  ratingComment: room.ratingComment,
                  assigneeName: room.assigneeName,
                  assigneeAvatarUrl: room.assigneeAvatarUrl,
                );
                notifyListeners();
              }
            }
          },
          onError: (error) {
            debugPrint(
              '[TalqController] Message Updated Subscription Error: $error',
            );
            _soon(_startMessageUpdatedSubscription);
          },
        );
  }

  void _startRoomSubscription() {
    _roomSubscription?.cancel();

    _roomSubscription = _useCases.subscribeVisitorRoomUpdated().listen(
      (result) {
        if (result.data != null) {
          final roomData = result.data!['visitorRoomUpdated'];
          final roomId = roomData['id'];

          final roomIndex = _rooms.indexWhere((r) => r.id == roomId);
          final newRoom = TalqRoom.fromJson(roomData);

          if (roomIndex != -1) {
            final existingRoom = _rooms[roomIndex];
            // Only update last-message info if it's actually newer; prevents stale ROOM_UPDATED pulses overwriting fresh NEW_MESSAGE pulses.
            bool shouldUpdateLastMsg = true;
            if (existingRoom.lastMessageAt != null &&
                newRoom.lastMessageAt != null) {
              shouldUpdateLastMsg = !newRoom.lastMessageAt!.isBefore(
                existingRoom.lastMessageAt!,
              );
            }

            _rooms[roomIndex] = newRoom.copyWith(
              lastMessageAt: shouldUpdateLastMsg
                  ? newRoom.lastMessageAt
                  : existingRoom.lastMessageAt,
              lastMessage: shouldUpdateLastMsg
                  ? newRoom.lastMessage
                  : existingRoom.lastMessage,
            );
          } else {
            _rooms.add(newRoom);
          }
          _sortRooms();
          notifyListeners();

          if (roomId == _roomId) {
            final newStatus = RoomStatus.fromString(roomData['status']);

            if (newStatus == RoomStatus.resolved &&
                _roomStatus != RoomStatus.resolved) {
              _showRatingPrompt = true;
            }

            final unreadN = newRoom.unreadCount;
            final allRead = unreadN == 0;
            final lastMsg = roomData['lastMessage'];

            bool lastMsgRead = false;
            bool lastMsgDelivered = false;
            if (lastMsg != null &&
                SenderType.fromString(lastMsg['senderType']) ==
                    SenderType.visitor) {
              lastMsgRead = lastMsg['read'] ?? false;
              lastMsgDelivered = lastMsg['delivered'] ?? false;
            }

            final confirmedVisitorMsgs = _messages
                .where(
                  (m) =>
                      m.senderType == SenderType.visitor &&
                      !m.id.startsWith('temp-'),
                )
                .toList();

            final unreadIds = confirmedVisitorMsgs.length >= unreadN
                ? confirmedVisitorMsgs.take(unreadN).map((m) => m.id).toSet()
                : confirmedVisitorMsgs.map((m) => m.id).toSet();

            bool changed = false;
            final updatedMessages = _messages.map((m) {
              if (m.senderType == SenderType.visitor && !m.isPending) {
                bool shouldMarkRead = false;
                bool shouldMarkDelivered = false;

                if (allRead) {
                  shouldMarkRead = true;
                  shouldMarkDelivered = true;
                } else {
                  if (!m.id.startsWith('temp-') && !unreadIds.contains(m.id)) {
                    shouldMarkRead = true;
                    shouldMarkDelivered = true;
                  }

                  if (m.id == lastMsg?['id']) {
                    if (lastMsgRead) shouldMarkRead = true;
                    if (lastMsgDelivered) shouldMarkDelivered = true;
                  }
                }

                if ((shouldMarkRead && !m.isRead) ||
                    (shouldMarkDelivered && !m.isDelivered)) {
                  changed = true;
                  return m.copyWith(
                    isRead: m.isRead || shouldMarkRead,
                    isDelivered: m.isDelivered || shouldMarkDelivered,
                  );
                }
              }
              return m;
            }).toList();

            if (changed) {
              _messages = updatedMessages;
            }

            _roomStatus = newStatus;
            _rating = roomData['rating'];
            _ratingComment = roomData['ratingComment'];
            _isRatingSubmitted = roomData['rating'] != null;
            _cacheCurrentRoomMessages();
            notifyListeners();
          }
        }
      },
      onError: (error) {
        debugPrint('[TalqController] Room Subscription Error: $error');
        _soon(_startRoomSubscription);
      },
    );
  }

  void _startWorkspaceSubscription() {
    _workspaceSubscription?.cancel();

    _workspaceSubscription = _useCases
        .subscribeVisitorWorkspaceUpdated()
        .listen(
          (result) {
            if (result.data != null) {
              final wsData = result.data!['visitorWorkspaceUpdated'];
              final newWorkspace = TalqWorkspace.fromJson(wsData);

              final avatars = _workspace?.agentAvatars ?? [];
              _workspace = newWorkspace.copyWith(agentAvatars: avatars);

              _applyBrandColor(_workspace?.primaryColor ?? '');
              notifyListeners();
            }
          },
          onError: (error) {
            debugPrint('[TalqController] Workspace Subscription Error: $error');
            _soon(_startWorkspaceSubscription);
          },
        );
  }

  void _startTypingSubscription() {
    if (_roomId == null) return;
    _typingSubscription?.cancel();

    _typingSubscription = _useCases
        .subscribeTyping(_roomId!)
        .listen(
          (result) {
            if (result.data != null) {
              final typingUserId = result.data!['typing'];

              if (typingUserId != _visitor?.id) {
                _isAgentTyping = true;
                notifyListeners();

                _typingTimer?.cancel();
                _typingTimer = Timer(const Duration(seconds: 3), () {
                  _isAgentTyping = false;
                  notifyListeners();
                });
              }
            }
          },
          onError: (error) {
            debugPrint('[TalqController] Typing Subscription Error: $error');
            _soon(_startTypingSubscription);
          },
        );
  }

  /// Hides the rating prompt without submitting. The visitor can reopen
  /// it from the resolved banner — this is purely a UX convenience so the
  /// rating sheet doesn't block reading the conversation history.
  void dismissRatingPrompt() {
    if (!_showRatingPrompt) return;
    _showRatingPrompt = false;
    notifyListeners();
  }

  /// Re-opens the rating prompt (e.g. when the visitor taps "Rate" in the
  /// resolved banner after dismissing it earlier). No-op if the room is
  /// already rated.
  void requestRatingPrompt() {
    if (_isRatingSubmitted) return;
    if (_roomStatus != RoomStatus.resolved) return;
    if (_showRatingPrompt) return;
    _showRatingPrompt = true;
    notifyListeners();
  }

  /// Submits a rating for the current room
  Future<void> rateRoom(int rating, {String? comment}) async {
    if (_roomId == null) return;
    final result = await _useCases.rateRoom(
      roomId: _roomId!,
      rating: rating,
      comment: comment,
    );

    if (!result.hasException) {
      _clearError(notify: true);
      _showRatingPrompt = false;
      _isRatingSubmitted = true;
      _rating = rating;
      _ratingComment = comment;
      notifyListeners();
    } else {
      _setError(
        result.exception,
        fallbackMessage: 'Unable to submit rating right now.',
      );
    }
  }

  /// Submits feedback for an FAQ article
  Future<bool> voteFAQ(String faqId, bool helpful) async {
    final result = await _useCases.voteFaq(faqId: faqId, helpful: helpful);

    if (result.hasException) {
      _setError(
        result.exception,
        fallbackMessage: 'Unable to submit feedback right now.',
      );
      return false;
    }
    _clearError(notify: true);
    return !result.hasException;
  }

  Future<void> _fetchRoomStatus({bool quiet = false}) async {
    if (_roomId == null) return;
    final capturedVersion = _fetchVersion;
    final roomId = _roomId!;
    final result = await _useCases.fetchRoomStatus(roomId);

    if (capturedVersion != _fetchVersion || roomId != _roomId) {
      return;
    }

    if (!result.hasException && result.data != null) {
      _clearError();
      final roomData = result.data!['room'];
      _roomStatus = RoomStatus.fromString(roomData['status']);
      _rating = roomData['rating'];
      _ratingComment = roomData['ratingComment'];
      _isRatingSubmitted = roomData['rating'] != null;
      // A refresh in the background must not bring back a prompt they closed.
      if (!quiet && _roomStatus == RoomStatus.resolved && _rating == null) {
        _showRatingPrompt = true;
      }
      notifyListeners();
      return;
    }

    debugPrint(
      '[TalqController] room status not refreshed: ${result.exception}',
    );
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _native?.dispose();
    trail.clear();
    _stopLive();
    unawaited(_connectionSubscription?.cancel());
    _client.closeLiveConnection();
    _retryTimer?.cancel();
    _offlineTimer?.cancel();
    _typingTimer?.cancel();
    _notificationTimer?.cancel();
    super.dispose();
  }

  Future<void> addReaction(String messageId, String emoji) async {
    final result = await _useCases.addReaction(
      messageId: messageId,
      emoji: emoji,
    );

    if (!result.hasException) {
      _clearError();
      final updatedData = result.data!['addReaction'];
      final messageIndex = _messages.indexWhere((m) => m.id == messageId);
      if (messageIndex != -1) {
        final oldMsg = _messages[messageIndex];
        _messages[messageIndex] = oldMsg.copyWith(
          reactions: Map<String, dynamic>.from(
            updatedData['reactions'] is String
                ? json.decode(updatedData['reactions'])
                : updatedData['reactions'],
          ),
        );
        _cacheCurrentRoomMessages();
        notifyListeners();
      }
    } else {
      _setError(
        result.exception,
        fallbackMessage: 'Unable to add reaction right now.',
      );
    }
  }

  Future<void> removeReaction(String messageId, String emoji) async {
    final result = await _useCases.removeReaction(
      messageId: messageId,
      emoji: emoji,
    );

    if (!result.hasException) {
      _clearError();
      final updatedData = result.data!['removeReaction'];
      final messageIndex = _messages.indexWhere((m) => m.id == messageId);
      if (messageIndex != -1) {
        final oldMsg = _messages[messageIndex];
        _messages[messageIndex] = oldMsg.copyWith(
          reactions: Map<String, dynamic>.from(
            updatedData['reactions'] is String
                ? json.decode(updatedData['reactions'])
                : updatedData['reactions'],
          ),
        );
        _cacheCurrentRoomMessages();
        notifyListeners();
      }
    } else {
      _setError(
        result.exception,
        fallbackMessage: 'Unable to remove reaction right now.',
      );
    }
  }

  Future<void> fetchFaqs({bool reload = false, String? query}) async {
    if (usesNativeChat) return;
    if (_isFaqLoading) return;

    if (reload || (query != null && query != _faqSearchQuery)) {
      _paginatedFaqs = [];
      _faqEndCursor = null;
      _faqHasNextPage = false;
      _faqSearchQuery = query ?? _faqSearchQuery;
    }

    if (!reload && _paginatedFaqs.isNotEmpty && !_faqHasNextPage) return;

    _isFaqLoading = true;
    notifyListeners();

    try {
      final result = await _useCases.fetchVisitorFaqs(
        query: _faqSearchQuery.isEmpty ? null : _faqSearchQuery,
        first: 20,
        afterCursor: _faqEndCursor,
      );

      if (result.hasException) {
        _setError(
          result.exception,
          fallbackMessage: 'Unable to load help articles right now.',
        );
        return;
      }

      final connection = FAQConnection.fromJson(result.data!['visitorFaqs']);
      _paginatedFaqs.addAll(connection.faqs);
      _faqHasNextPage = connection.hasNextPage;
      _faqEndCursor = connection.endCursor;

      if (_faqSearchQuery.isEmpty && reload) {
        _faqs = List.from(connection.faqs);
      }
      _clearError();
    } catch (e) {
      _setError(e, fallbackMessage: 'Unable to load help articles right now.');
    } finally {
      _isFaqLoading = false;
      notifyListeners();
    }
  }

  void _sortRooms() {
    _rooms.sort((a, b) {
      final aTime = a.lastMessageAt ?? a.createdAt;
      final bTime = b.lastMessageAt ?? b.createdAt;
      return bTime.compareTo(aTime);
    });
    _syncVisibleRoomCount();
  }
}
