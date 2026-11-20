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
    this.refreshAccessToken,
    this.onFallback,
    this.fallbackStunUrl = 'stun:stun.l.google.com:19302',
    HttpClient? client,
  }) : _client = client ?? HttpClient();

  final String apiBaseUrl;
  final MediaAccessTokenProvider accessTokenProvider;
  final MediaAccessTokenProvider? refreshAccessToken;
  final void Function(String reason)? onFallback;
  final String fallbackStunUrl;
  final HttpClient _client;

  @override
  Future<List<IceServerConfig>> fetch() async {
    String fallbackReason;
    try {
      final result = await _fetch().timeout(const Duration(seconds: 8));
      if (result.servers.isNotEmpty) return result.servers;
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

  Future<({List<IceServerConfig> servers, String failure})> _fetch() async {
    final token = await accessTokenProvider();
    if (token == null || token.isEmpty) {
      return (
        servers: const <IceServerConfig>[],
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
        failure: 'ICE configuration HTTP $status',
      );
    }
    final values = (jsonDecode(body) as Map<String, Object?>)['iceServers'];
    if (values is! List) {
      return (
        servers: const <IceServerConfig>[],
        failure: 'Invalid ICE configuration',
      );
    }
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
    return (servers: servers, failure: 'ICE configuration has no servers');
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

class StaticIceServerProvider implements IceServerProvider {
  const StaticIceServerProvider(this.servers);
  final List<IceServerConfig> servers;

  @override
  Future<List<IceServerConfig>> fetch() async => servers;
}
