import 'dart:async';
import 'dart:io';

import 'package:flutter_securechat/src/media/ice_server_fetcher.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'caches ICE servers for server ttl minus refresh margin and refreshes before expiry',
    () async {
      var hits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        hits++;
        request.response.write(
          '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"u$hits",'
          '"credential":"c$hits"}],"ttl":600}',
        );
        await request.response.close();
      });

      var currentTime = DateTime.utc(2026, 12, 7, 10, 0, 0);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final provider = HttpIceServerProvider(
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        accessTokenProvider: () async => 'token',
        accountIdProvider: () => 'account-a',
        refreshMargin: const Duration(seconds: 60),
        now: () => currentTime,
        client: client,
      );

      final first = await provider.fetch();
      expect(first.single.username, 'u1');
      expect(hits, 1);

      // Well within TTL - refreshMargin (539s < 540s): served from cache.
      currentTime = currentTime.add(const Duration(seconds: 539));
      final second = await provider.fetch();
      expect(second.single.username, 'u1');
      expect(hits, 1);

      // Reached refresh window (540s): fetches fresh credentials.
      currentTime = currentTime.add(const Duration(seconds: 1));
      final third = await provider.fetch();
      expect(third.single.username, 'u2');
      expect(hits, 2);
    },
  );

  test('coalesces concurrent ICE fetches for the same account into one HTTP request', () async {
    var hits = 0;
    final release = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      hits++;
      await release.future;
      request.response.write(
        '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"shared",'
        '"credential":"secret"}],"ttl":300}',
      );
      await request.response.close();
    });

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final provider = HttpIceServerProvider(
      apiBaseUrl: 'http://127.0.0.1:${server.port}',
      accessTokenProvider: () async => 'token',
      accountIdProvider: () => 'account-a',
      client: client,
    );

    final pending = Future.wait([
      provider.fetch(),
      provider.fetch(),
      provider.fetch(),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(hits, 1);
    release.complete();

    final results = await pending;
    expect(hits, 1);
    for (final list in results) {
      expect(list.single.username, 'shared');
    }
  });

  test('isolates ICE cache per account and clears on logout or account switch', () async {
    var hits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      hits++;
      final auth = request.headers.value(HttpHeaders.authorizationHeader);
      request.response.write(
        '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"$auth-$hits",'
        '"credential":"c"}],"ttl":600}',
      );
      await request.response.close();
    });

    String? currentAccount = 'account-a';
    var currentToken = 'tok-a';
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final provider = HttpIceServerProvider(
      apiBaseUrl: 'http://127.0.0.1:${server.port}',
      accessTokenProvider: () async => currentToken,
      accountIdProvider: () => currentAccount,
      client: client,
    );

    final a1 = await provider.fetch();
    expect(a1.single.username, 'Bearer tok-a-1');
    expect(hits, 1);

    // Switching account must not reuse account-a's cached ICE servers.
    currentAccount = 'account-b';
    currentToken = 'tok-b';
    final b1 = await provider.fetch();
    expect(b1.single.username, 'Bearer tok-b-2');
    expect(hits, 2);

    // Logging out invalidates cache; returning to account-b fetches anew.
    currentAccount = null;
    await provider.fetch();
    expect(hits, 3);

    currentAccount = 'account-b';
    final b2 = await provider.fetch();
    expect(b2.single.username, 'Bearer tok-b-4');
    expect(hits, 4);
  });

  test('never caches fallback STUN response or responses without positive ttl', () async {
    var hits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      hits++;
      if (hits == 1) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
      } else if (hits == 2) {
        // Valid servers but missing ttl: must not be cached.
        request.response.write(
          '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"no-ttl",'
          '"credential":"c"}]}',
        );
      } else {
        request.response.write(
          '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"cached",'
          '"credential":"c"}],"ttl":300}',
        );
      }
      await request.response.close();
    });

    final fallbacks = <String>[];
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final provider = HttpIceServerProvider(
      apiBaseUrl: 'http://127.0.0.1:${server.port}',
      accessTokenProvider: () async => 'token',
      accountIdProvider: () => 'account-a',
      onFallback: fallbacks.add,
      client: client,
    );

    final first = await provider.fetch();
    expect(first.single.urls, ['stun:stun.l.google.com:19302']);
    expect(fallbacks, ['ICE configuration HTTP 503']);

    final second = await provider.fetch();
    expect(second.single.username, 'no-ttl');
    expect(hits, 2);

    final third = await provider.fetch();
    expect(third.single.username, 'cached');
    expect(hits, 3);

    final fourth = await provider.fetch();
    expect(fourth.single.username, 'cached');
    expect(hits, 3);
  });

  test(
    'logout clears ICE cache immediately even when re-logging into the same account without an intervening fetch',
    () async {
      var hits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        hits++;
        request.response.write(
          '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"s$hits",'
          '"credential":"c"}],"ttl":600}',
        );
        await request.response.close();
      });

      final session = SessionStore();
      session.login(
        userId: 'same-user',
        displayName: 'User',
        phoneNumber: '+905551112233',
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final provider = HttpIceServerProvider(
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        accessTokenProvider: () async => session.accessToken,
        accountIdProvider: () => session.isLoggedIn
            ? '${session.userId}:${session.sessionEpoch}'
            : null,
        client: client,
      );
      session.addSessionCloseListener(provider.clearCache);

      final first = await provider.fetch();
      expect(first.single.username, 's1');
      expect(hits, 1);

      // Logout and immediately log back into the SAME account with no fetch in between.
      session.clear();
      session.login(
        userId: 'same-user',
        displayName: 'User',
        phoneNumber: '+905551112233',
        accessToken: 'tok-2',
        refreshToken: 'ref-2',
      );

      final second = await provider.fetch();
      expect(second.single.username, 's2');
      expect(hits, 2);
    },
  );

  test(
    'an in-flight ICE fetch started before logout never populates the new session cache',
    () async {
      var hits = 0;
      final releaseFirst = Completer<void>();
      final firstArrived = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        final n = ++hits;
        if (n == 1) {
          if (!firstArrived.isCompleted) firstArrived.complete();
          await releaseFirst.future;
        }
        request.response.write(
          '{"iceServers":[{"urls":"turns:relay.invalid:5349","username":"s$n",'
          '"credential":"c"}],"ttl":600}',
        );
        await request.response.close();
      });

      final session = SessionStore();
      session.login(
        userId: 'same-user',
        displayName: 'User',
        phoneNumber: '+905551112233',
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final provider = HttpIceServerProvider(
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        accessTokenProvider: () async => session.accessToken,
        accountIdProvider: () => session.isLoggedIn
            ? '${session.userId}:${session.sessionEpoch}'
            : null,
        client: client,
      );
      session.addSessionCloseListener(provider.clearCache);

      final staleFetch = provider.fetch();
      await firstArrived.future;

      // Logout and re-login to the SAME account while staleFetch is still in flight.
      session.clear();
      session.login(
        userId: 'same-user',
        displayName: 'User',
        phoneNumber: '+905551112233',
        accessToken: 'tok-2',
        refreshToken: 'ref-2',
      );

      releaseFirst.complete();
      await staleFetch;

      // New session must NOT inherit staleFetch's response from the closed session.
      final fresh = await provider.fetch();
      expect(fresh.single.username, 's2');
      expect(hits, 2);
    },
  );
}
