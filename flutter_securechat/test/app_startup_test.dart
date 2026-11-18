import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_securechat/src/widgets/app_startup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('startup and error recording run without mounting a UI frame', () async {
    final started = Completer<void>();
    final recorded = Completer<void>();
    AppStartup(
      initialize: () async {
        started.complete();
        throw StateError('background launch failure');
      },
      onFailure: (_, _) async => recorded.complete(),
      shareDiagnostics: () async => false,
    );
    await started.future;
    await recorded.future;
  });

  testWidgets('pending startup paints, runs once and accepts late success', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    var starts = 0;
    await tester.pumpWidget(
      AppStartup(
        initialize: () {
          starts++;
          return ready.future;
        },
        onFailure: (_, _) async => fail('unexpected failure'),
        shareDiagnostics: () async => false,
      ),
    );
    expect(find.text('ELÇİM'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
    expect(
      find.text('Starting is taking longer than expected…'),
      findsOneWidget,
    );
    expect(starts, 1);
    ready.complete(const MaterialApp(home: Text('Ready')));
    await tester.pumpAndSettle();
    expect(find.text('Ready'), findsOneWidget);
    expect(starts, 1);
  });

  testWidgets('bootstrap exception shows failure without disclosing contents', (
    tester,
  ) async {
    final recorded = Completer<void>();
    var shares = 0;
    Object? captured;
    await tester.pumpWidget(
      AppStartup(
        initialize: () async => throw StateError('private-account-secret'),
        onFailure: (error, _) {
          captured = error;
          return recorded.future;
        },
        shareDiagnostics: () async {
          shares++;
          return true;
        },
      ),
    );
    await tester.pump();
    expect(find.text('The app could not start.'), findsOneWidget);
    expect(find.textContaining('private-account-secret'), findsNothing);
    expect(find.text('Share diagnostic report'), findsNothing);
    expect(captured, isA<StateError>());
    recorded.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share diagnostic report'));
    await tester.pumpAndSettle();
    expect(shares, 1);
  });

  testWidgets('diagnostics failure cannot hide a synchronous startup failure', (
    tester,
  ) async {
    await tester.pumpWidget(
      AppStartup(
        initialize: () => throw StateError('failed before first await'),
        onFailure: (_, _) async => throw StateError('disk unavailable'),
        shareDiagnostics: () async => false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('The app could not start.'), findsOneWidget);
    expect(find.text('Share diagnostic report'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('share failure is contained and visible', (tester) async {
    await tester.pumpWidget(
      AppStartup(
        initialize: () async => throw StateError('failed'),
        onFailure: (_, _) async {},
        shareDiagnostics: () async =>
            throw StateError('native channel unavailable'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share diagnostic report'));
    await tester.pumpAndSettle();
    expect(
      find.text('The diagnostic report could not be shared.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
