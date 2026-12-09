import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_securechat/src/core/signal_message.dart';
import 'package:flutter_securechat/src/network/socket_diagnostics.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'AG-07: server_shutdown sinyali sonrasi artan araliklarla yeniden baglanir, istek firtinasi olmaz',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      addTearDown(() async {
        for (final s in sockets) {
          await s.close();
        }
        await server.close(force: true);
      });

      final clock = Stopwatch()..start();
      var totalConnections = 0;
      int? shutdownAtMs;
      final reconnectAttemptMs = <int>[];
      final reconnected = Completer<void>();

      server.listen((request) async {
        totalConnections++;
        if (totalConnections == 1) {
          final ws = await WebSocketTransformer.upgrade(request);
          sockets.add(ws);
          ws.listen((_) {});
          // Baglanti kurulduktan hemen sonra server_shutdown gonderip 1001 ile kapat.
          ws.add(
            ServerShutdownSignal(
              timestamp: DateTime.now(),
              message: 'planned maintenance',
            ).encode(),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
          shutdownAtMs = clock.elapsedMilliseconds;
          await ws.close(1001, 'Server shutting down');
          return;
        }

        reconnectAttemptMs.add(clock.elapsedMilliseconds);
        // Ilk 2 yeniden baglanma denemesi reddedilir (sunucu henuz ayakta degil).
        if (reconnectAttemptMs.length <= 2) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          await request.response.close();
          return;
        }

        // 3. yeniden baglanma denemesinde sunucu tekrar hazir.
        final ws = await WebSocketTransformer.upgrade(request);
        sockets.add(ws);
        ws.listen((_) {});
        if (!reconnected.isCompleted) reconnected.complete();
      });

      final telemetry = WebSocketTelemetry();
      final signaling = WebSocketSignalingService(
        random: Random(0),
        telemetry: telemetry,
      );
      addTearDown(signaling.dispose);

      final receivedShutdown = Completer<ServerShutdownSignal>();
      final sub = signaling.incoming.listen(
        (signal) {
          if (signal is ServerShutdownSignal && !receivedShutdown.isCompleted) {
            receivedShutdown.complete(signal);
          }
        },
        onError: (Object _, StackTrace _) {},
      );
      addTearDown(sub.cancel);

      await signaling.connect(
        userId: 'alice',
        url: 'ws://127.0.0.1:${server.port}',
        accessToken: 'access-token',
      );

      await receivedShutdown.future.timeout(const Duration(seconds: 5));
      await reconnected.future.timeout(const Duration(seconds: 35));

      // Istemci durumu connected olana kadar kisa bekleme.
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (!signaling.currentStatus.isConnected &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(signaling.currentStatus.isConnected, isTrue);
      expect(shutdownAtMs, isNotNull);
      expect(reconnectAttemptMs, hasLength(3));
      expect(telemetry.current.reconnectAttempts, 3);

      // 1. deneme: serverShutdownDelay (5s) + initialReconnectDelay (2s) + jitter -> ~7s.
      // Ilk 5 saniyede hic istek yok (istek firtinasi yok).
      final firstWaitMs = reconnectAttemptMs[0] - shutdownAtMs!;
      // 2. deneme: ~4s + jitter.
      final secondGapMs = reconnectAttemptMs[1] - reconnectAttemptMs[0];
      // 3. deneme: ~8s + jitter.
      final thirdGapMs = reconnectAttemptMs[2] - reconnectAttemptMs[1];

      expect(
        firstWaitMs,
        greaterThanOrEqualTo(6500),
        reason:
            'server_shutdown sonrasi en az 5 sn + 2 sn bekleme yapilmali; olculen: ${firstWaitMs}ms',
      );
      expect(
        secondGapMs,
        greaterThanOrEqualTo(3600),
        reason: '2. deneme araligi ~4 sn olmali; olculen: ${secondGapMs}ms',
      );
      expect(
        thirdGapMs,
        greaterThanOrEqualTo(7200),
        reason: '3. deneme araligi ~8 sn olmali; olculen: ${thirdGapMs}ms',
      );
      expect(
        thirdGapMs,
        greaterThan(secondGapMs),
        reason:
            'Yeniden baglanma araliklari artmali (gap2=${secondGapMs}ms, gap3=${thirdGapMs}ms).',
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
