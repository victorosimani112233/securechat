import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_securechat/src/push/push_service.dart';
import 'package:flutter_securechat/src/services/session_store.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// ARK-13: İzin verilmiş, jeton gecikiyor ya da sunucu kaydı düşüyor.
/// Beklenen: Üç durum ayrı izlenir; kayıt toparlanır.
void main() {
  test(
    'ARK-13a: permission granted with delayed token tracks all three states separately and recovers',
    () async {
      final registrations = <Map<String, dynamic>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        registrations.add(jsonDecode(body) as Map<String, dynamic>);
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
      });

      final transport = _FakePushTransport(null);
      final session = SessionStore(
        userId: 'me',
        accessToken: 'synthetic-access',
      );
      final failures = <String>[];
      final coordinator = PushCoordinator(
        transport: transport,
        api: PushTokenApi(baseUrl: 'http://127.0.0.1:${server.port}'),
        session: session,
        signaling: InMemorySignalingService(),
        pushHintKeys: const _FakeHintKeyProvider('synthetic-hint-key'),
        retryDelays: const [
          Duration(milliseconds: 25),
          Duration(milliseconds: 50),
        ],
        onAsyncFailure: (op, _, _) async => failures.add(op),
      );
      addTearDown(coordinator.close);

      // 1) Izin verildi, jeton henuz yok, sunucu kaydi henuz yok.
      final initial = await coordinator.requestRegistration();
      expect(initial.permissionGranted, isTrue);
      expect(initial.registered, isFalse);
      expect(transport.permissionRequests, 1);
      expect(session.pushToken, isNull);
      expect(session.pushRegisteredAt, isNull);
      expect(failures, contains('push.token-unavailable'));
      expect(registrations, isEmpty);

      // 2) Jeton gecikmeli gelince izin tekrar sorulmadan sunucu kaydi toparlanir.
      transport.token = 'synthetic-late-token';
      await _eventually(() => session.pushRegisteredAt != null);

      expect(transport.permissionRequests, 1);
      expect(session.pushToken, 'synthetic-late-token');
      expect(session.pushRegisteredAt, isNotNull);
      expect(registrations, hasLength(1));
      expect(registrations.single['fcmToken'], 'synthetic-late-token');
    },
  );

  test(
    'ARK-13b: permission granted and token present while server registration fails tracks states separately and recovers',
    () async {
      var failCount = 1;
      final serverAttempts = <int>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        await utf8.decoder.bind(request).join();
        if (failCount > 0) {
          failCount--;
          serverAttempts.add(HttpStatus.internalServerError);
          request.response.statusCode = HttpStatus.internalServerError;
        } else {
          serverAttempts.add(HttpStatus.ok);
          request.response.statusCode = HttpStatus.ok;
        }
        await request.response.close();
      });

      final transport = _FakePushTransport('synthetic-device-token');
      final session = SessionStore(
        userId: 'me',
        accessToken: 'synthetic-access',
      );
      final coordinator = PushCoordinator(
        transport: transport,
        api: PushTokenApi(baseUrl: 'http://127.0.0.1:${server.port}'),
        session: session,
        signaling: InMemorySignalingService(),
        pushHintKeys: const _FakeHintKeyProvider('synthetic-hint-key'),
        retryDelays: const [
          Duration(milliseconds: 25),
          Duration(milliseconds: 50),
        ],
      );
      addTearDown(coordinator.close);

      // 1) Izin verildi + cihaz jetonu alindi, fakat sunucu 500 dondu:
      // uc durum (izin=true, jeton=var, sunucu kaydi=false) ayri izlenir.
      final initial = await coordinator.requestRegistration();
      expect(initial.permissionGranted, isTrue);
      expect(initial.registered, isFalse);
      expect(transport.permissionRequests, 1);
      expect(session.pushToken, 'synthetic-device-token');
      expect(session.pushRegisteredAt, isNull);
      expect(serverAttempts, [HttpStatus.internalServerError]);

      // 2) Yeniden denemede sunucu 200 donunce kayit izin sormadan toparlanir.
      await _eventually(() => session.pushRegisteredAt != null);

      expect(transport.permissionRequests, 1);
      expect(session.pushToken, 'synthetic-device-token');
      expect(session.pushRegisteredAt, isNotNull);
      expect(serverAttempts, [
        HttpStatus.internalServerError,
        HttpStatus.ok,
      ]);
    },
  );
}

class _FakeHintKeyProvider implements PushHintKeyProvider {
  const _FakeHintKeyProvider(this.value);
  final String? value;

  @override
  Future<String?> getOrCreateKey() async => value;
}

class _FakePushTransport implements PushTransport {
  _FakePushTransport(this.token);
  String? token;
  int permissionRequests = 0;
  final _tokens = StreamController<String>.broadcast();
  final _messages = StreamController<PushWakeEvent>.broadcast();

  @override
  Stream<PushWakeEvent> get foregroundMessages => _messages.stream;

  @override
  Stream<String> get tokenRefreshes => _tokens.stream;

  @override
  Future<void> deleteToken() async {
    token = null;
  }

  @override
  Future<String?> getToken() async => token;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }
}

Future<void> _eventually(bool Function() predicate) async {
  for (var i = 0; i < 80; i++) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Condition was not satisfied before timeout');
}
