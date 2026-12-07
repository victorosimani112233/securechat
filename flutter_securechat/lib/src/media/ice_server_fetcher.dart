import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'call_models.dart';

typedef MediaAccessTokenProvider = Future<String?> Function();

abstract interface class IceServerProvider {
  Future<List<IceServerConfig>> fetch();
}

class HttpIceServerProvider implements IceServerProvider {
  HttpIceServerProvider({
    required this.apiBaseUrl,
    required this.accessTokenProvider,
    this.accountIdProvider,
    this.refreshAccessToken,
    this.onFallback,
    this.fallbackStunUrl = 'stun:stun.l.google.com:19302',
    this.refreshMargin = const Duration(seconds: 60),
    DateTime Function()? now,
    HttpClient? client,
  }) : _now = now ?? DateTime.now,
       _client = client ?? HttpClient();

  final String apiBaseUrl;
  final MediaAccessTokenProvider accessTokenProvider;
  final String? Function()? accountIdProvider;
  final MediaAccessTokenProvider? refreshAccessToken;
  final void Function(String reason)? onFallback;
  final String fallbackStunUrl;
  final Duration refreshMargin;
  final DateTime Function() _now;
  final HttpClient _client;

  _CachedIceConfig? _cached;
  Future<List<IceServerConfig>>? _inFlight;
  String? _inFlightAccountKey;
  int _cacheGeneration = 0;

  void clearCache() {
    _cacheGeneration++;
    _cached = null;
    _inFlight = null;
    _inFlightAccountKey = null;
  }

  /// Resolves the active cache scope. Returns `null` when an account provider
  /// is configured and no user is currently signed in (caching disabled).
  String? _cacheAccountKey() {
    final provider = accountIdProvider;
    if (provider == null) return '';
    final id = provider()?.trim();
    if (id == null || id.isEmpty) return null;
    return id;
  }

  @override
  Future<List<IceServerConfig>> fetch() {
    final accountKey = _cacheAccountKey();
    final cached = _cached;
    if (cached != null) {
      if (accountKey == null || cached.accountKey != accountKey) {
        _cached = null;
      } else if (_now().isBefore(cached.expiresAt)) {
        return Future<List<IceServerConfig>>.value(cached.servers);
      }
    }
    final active = _inFlight;
    if (active != null &&
        accountKey != null &&
        _inFlightAccountKey == accountKey) {
      return active;
    }
    final generation = _cacheGeneration;
    final task = _fetchAndCache(accountKey, generation);
    if (accountKey != null) {
      _inFlight = task;
      _inFlightAccountKey = accountKey;
      task.whenComplete(() {
        if (identical(_inFlight, task)) {
          _inFlight = null;
          _inFlightAccountKey = null;
        }
      });
    }
    return task;
  }

  Future<List<IceServerConfig>> _fetchAndCache(
    String? accountKey,
    int generation,
  ) async {
    String fallbackReason;
    try {
      final result = await _fetch().timeout(const Duration(seconds: 8));
      if (result.servers.isNotEmpty) {
        final servers = List<IceServerConfig>.unmodifiable(result.servers);
        final ttlSeconds = result.ttlSeconds;
        if (generation == _cacheGeneration &&
            accountKey != null &&
            ttlSeconds != null &&
            ttlSeconds > 0 &&
            _cacheAccountKey() == accountKey) {
          final total = Duration(seconds: ttlSeconds);
          final halfTtl = Duration(milliseconds: total.inMilliseconds ~/ 2);
          final margin = refreshMargin < halfTtl ? refreshMargin : halfTtl;
          final usable = total - margin;
          if (usable > Duration.zero) {
            _cached = _CachedIceConfig(
              accountKey: accountKey,
              servers: servers,
              expiresAt: _now().add(usable),
            );
          }
        }
        return servers;
      }
      fallbackReason = result.failure;
    } on TimeoutException {
      fallbackReason = 'ICE configuration request timed out';
    } catch (error) {
      fallbackReason = 'ICE configuration failed (${error.runtimeType})';
    }
    onFallback?.call(fallbackReason);
    return [
      IceServerConfig(urls: [fallbackStunUrl]),
    ];
  }

  Future<({List<IceServerConfig> servers, int? ttlSeconds, String failure})>
  _fetch() async {
    final token = await accessTokenProvider();
    if (token == null || token.isEmpty) {
      return (
        servers: const <IceServerConfig>[],
        ttlSeconds: null,
        failure: 'ICE access token unavailable',
      );
    }
    final base = Uri.parse(apiBaseUrl);
    final uri = base.replace(path: _joinPath(base.path, 'api/v1/ice/config'));
    var (status, body) = await _request(uri, token);
    if (status == HttpStatus.unauthorized) {
      final current = await accessTokenProvider();
      final refreshed = current != token
          ? current
          : await refreshAccessToken?.call();
      if (refreshed != null && refreshed.isNotEmpty && refreshed != token) {
        (status, body) = await _request(uri, refreshed);
      }
    }
    if (status != HttpStatus.ok) {
      return (
        servers: const <IceServerConfig>[],
        ttlSeconds: null,
        failure: 'ICE configuration HTTP $status',
      );
    }
    final payload = jsonDecode(body) as Map<String, Object?>;
    final values = payload['iceServers'];
    if (values is! List) {
      return (
        servers: const <IceServerConfig>[],
        ttlSeconds: null,
        failure: 'Invalid ICE configuration',
      );
    }
    final rawTtl = payload['ttl'];
    final ttlSeconds = rawTtl is num && rawTtl > 0 ? rawTtl.toInt() : null;
    final servers = <IceServerConfig>[];
    for (final map in values.whereType<Map<String, Object?>>()) {
      final urlsValue = map['urls'];
      final urls = urlsValue is List
          ? urlsValue.whereType<String>().toList(growable: false)
          : [if (urlsValue is String) urlsValue];
      if (urls.isEmpty) continue;
      servers.add(
        IceServerConfig(
          urls: urls,
          username: map['username'] as String?,
          credential: map['credential'] as String?,
        ),
      );
    }
    return (
      servers: servers,
      ttlSeconds: ttlSeconds,
      failure: 'ICE configuration has no servers',
    );
  }

  Future<(int, String)> _request(Uri uri, String token) async {
    final request = await _client.getUrl(uri);
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();
    return (response.statusCode, body);
  }

  static String _joinPath(String base, String child) =>
      '${base.replaceAll(RegExp(r'/+$'), '')}/${child.replaceAll(RegExp(r'^/+'), '')}';
}

class _CachedIceConfig {
  const _CachedIceConfig({
    required this.accountKey,
    required this.servers,
    required this.expiresAt,
  });

  final String accountKey;
  final List<IceServerConfig> servers;
  final DateTime expiresAt;
}

class StaticIceServerProvider implements IceServerProvider {
  const StaticIceServerProvider(this.servers);
  final List<IceServerConfig> servers;

  @override
  Future<List<IceServerConfig>> fetch() async => servers;
}
