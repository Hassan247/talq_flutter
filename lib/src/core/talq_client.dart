import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:graphql_flutter/graphql_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'auth_manager.dart';

class TalqClient {
  static const Duration _connectTimeout = Duration(seconds: 15);
  static const Duration _sendTimeout = Duration(seconds: 30);
  static const Duration _receiveTimeout = Duration(seconds: 30);
  static const String _productionHttpUrl =
      'https://talq-backend.fly.dev/graphql';
  static const String _productionWsUrl = 'wss://talq-backend.fly.dev/graphql';

  static final Dio _downloadDio = Dio(
    BaseOptions(
      connectTimeout: _connectTimeout,
      sendTimeout: _sendTimeout,
      receiveTimeout: _receiveTimeout,
    ),
  );

  /// Ready to use as soon as the [TalqClient] exists. The visitor token is read
  /// for each request, so it never has to be rebuilt after a sign-in.
  late GraphQLClient client = _buildClient();

  late _LiveLink _live = _newLiveLink();
  final StreamController<bool> _connection = StreamController<bool>.broadcast();

  /// True when the live connection comes up, false when it is lost.
  Stream<bool> get connectionChanges => _connection.stream;

  final Dio _dio;
  final http.Client _graphqlHttpClient;
  final String httpUrl;
  final String wsUrl;
  final String apiKey;

  TalqClient({required String apiKey, String? httpUrl, String? wsUrl})
    : apiKey = _requireNonEmpty(apiKey, 'apiKey'),
      httpUrl = _requireNonEmpty(httpUrl ?? _productionHttpUrl, 'httpUrl'),
      wsUrl = _requireNonEmpty(wsUrl ?? _productionWsUrl, 'wsUrl'),
      _dio = Dio(
        BaseOptions(
          connectTimeout: _connectTimeout,
          sendTimeout: _sendTimeout,
          receiveTimeout: _receiveTimeout,
        ),
      ),
      _graphqlHttpClient = _TimeoutHttpClient(timeout: _receiveTimeout) {
    _configureDio();
  }

  static String _requireNonEmpty(String value, String label) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(value, label, 'must not be empty');
    }
    return normalized;
  }

  void _configureDio() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.headers['X-Api-Key'] = apiKey;
          final token = await AuthManager.getToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          } else {
            options.headers.remove('Authorization');
          }
          handler.next(options);
        },
      ),
    );

    if (kDebugMode) {
      _dio.interceptors.add(
        LogInterceptor(
          request: true,
          requestHeader: false,
          requestBody: false,
          responseHeader: false,
          responseBody: false,
          error: true,
        ),
      );
    }
  }

  /// Kept for hosts that call it; the client builds itself when first used.
  Future<void> init() async {
    client;
  }

  /// Drops the live connection. The next subscription opens a new one, with
  /// the token that is current by then.
  void closeLiveConnection() {
    final old = _live;
    // Replaced at once: closing a dead socket can take a while, and nothing new
    // may start on it in the meantime.
    _live = _newLiveLink();
    unawaited(old.dispose().catchError((_) {}));
  }

  _LiveLink _newLiveLink() {
    return _LiveLink(
      wsUrl,
      onChange: (connected) {
        if (!_connection.isClosed) _connection.add(connected);
      },
      config: SocketClientConfig(
        autoReconnect: true,
        inactivityTimeout: const Duration(seconds: 30),
        initialPayload: () async {
          final token = await AuthManager.getToken();
          return <String, String>{
            'X-Api-Key': apiKey,
            if (token != null && token.isNotEmpty)
              'Authorization': 'Bearer $token',
          };
        },
      ),
    );
  }

  GraphQLClient _buildClient() {
    final httpLink = HttpLink(
      httpUrl,
      defaultHeaders: {'X-Api-Key': apiKey},
      httpClient: _graphqlHttpClient,
    );

    return GraphQLClient(
      cache: GraphQLCache(store: InMemoryStore()),
      link: Link.split(
        (request) => request.isSubscription,
        // Looked up for each request, because it is replaced on reconnecting.
        Link.function((request, [forward]) => _live.request(request)),
        AuthLink(
          getToken: () async {
            final token = await AuthManager.getToken();
            return token != null ? 'Bearer $token' : null;
          },
        ).concat(httpLink),
      ),
      queryRequestTimeout: _receiveTimeout,
    );
  }

  /// Helper to perform mutations
  Future<QueryResult> mutate(
    String document, {
    Map<String, dynamic>? variables,
  }) async {
    return await client.mutate(
      MutationOptions(document: gql(document), variables: variables ?? {}),
    );
  }

  /// Helper to perform queries
  Future<QueryResult> query(
    String document, {
    Map<String, dynamic>? variables,
  }) async {
    return await client.query(
      QueryOptions(
        document: gql(document),
        variables: variables ?? {},
        fetchPolicy: FetchPolicy.networkOnly,
      ),
    );
  }

  /// Helper for subscriptions
  Stream<QueryResult> subscribe(
    String document, {
    Map<String, dynamic>? variables,
  }) {
    return client.subscribe(
      SubscriptionOptions(document: gql(document), variables: variables ?? {}),
    );
  }

  Future<String> uploadFile(String filePath, {String? overrideFileName}) async {
    final uploadUrl = Uri.parse(
      httpUrl,
    ).replace(path: '/upload', query: null).toString();

    final response = await _dio.post<Map<String, dynamic>>(
      uploadUrl,
      data: FormData.fromMap({
        'file': await MultipartFile.fromFile(
          filePath,
          filename: overrideFileName ?? path.basename(filePath),
        ),
      }),
      options: Options(
        contentType: 'multipart/form-data',
        responseType: ResponseType.json,
      ),
    );

    final statusCode = response.statusCode ?? 0;
    if (statusCode < 200 || statusCode >= 300) {
      throw HttpException('Upload failed with status code $statusCode');
    }

    final fileUrl = response.data?['url']?.toString();
    if (fileUrl == null || fileUrl.isEmpty) {
      throw const FormatException('Upload response is missing a file URL.');
    }
    return fileUrl;
  }

  static Future<List<int>> downloadBytes(String url) async {
    final response = await _downloadDio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );

    final statusCode = response.statusCode ?? 0;
    if (statusCode < 200 || statusCode >= 300) {
      throw HttpException('Download failed with status code $statusCode');
    }

    return response.data ?? const <int>[];
  }
}

/// A [WebSocketLink] that says when its connection comes and goes.
class _LiveLink extends WebSocketLink {
  final void Function(bool connected) onChange;
  StreamSubscription<SocketConnectionState>? _states;

  _LiveLink(super.url, {required this.onChange, super.config});

  @override
  void connectOrReconnect() {
    _states?.cancel();
    super.connectOrReconnect();
    // A new socket reports "not connected" before it has even tried.
    _states = getSocketClient?.connectionState.skip(1).listen((state) {
      if (state == SocketConnectionState.connected) onChange(true);
      if (state == SocketConnectionState.notConnected) onChange(false);
    });
  }

  @override
  Future<void> dispose() async {
    await _states?.cancel();
    _states = null;
    await super.dispose();
  }
}

class _TimeoutHttpClient extends http.BaseClient {
  final Duration timeout;
  final http.Client _innerClient;

  _TimeoutHttpClient({required this.timeout, http.Client? innerClient})
    : _innerClient = innerClient ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return _innerClient.send(request).timeout(timeout);
  }

  @override
  void close() {
    _innerClient.close();
  }
}
