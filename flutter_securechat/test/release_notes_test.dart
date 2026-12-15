import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/features/onboarding/release_notes.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_securechat/src/onboarding/onboarding_service.dart';
import 'package:flutter_securechat/src/theme/secure_chat_theme.dart';
import 'package:flutter_test/flutter_test.dart';

class _Seen extends Fake implements OnboardingService {
  @override
  bool hasSeenReleaseNotes = false;
  @override
  Future<void> markReleaseNotesSeen() async => hasSeenReleaseNotes = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, path) in [
      ('Inter', 'assets/fonts/inter_regular.ttf'),
      ('SpaceGrotesk', 'assets/fonts/space_grotesk_bold.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(path))).load();
    }
  });
  Future<void> launch(
    WidgetTester tester,
    _Seen store, {
    bool allowed = true,
    String locale = 'tr',
    bool dark = false,
    double scale = 1,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: dark ? SecureChatTheme.dark() : SecureChatTheme.light(),
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: dark,
            ),
            child: RepaintBoundary(
              key: const Key('notes'),
              child: ReleaseNotesGate(
                version: "1.0.80",
                onboarding: store,
                canPresent: () => allowed,
                child: const Material(child: Text('HOME')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('only a normal home launch presents the update, once', (
    tester,
  ) async {
    final store = _Seen();
    await launch(tester, store, allowed: false);
    expect(find.text('HOME'), findsOneWidget);
    expect(store.hasSeenReleaseNotes, isFalse);
    await launch(tester, store);
    expect(find.text('Bu sürümdeki yenilikler'), findsOneWidget);
    expect(find.text('ELÇİM  1.0.80'), findsOneWidget);
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/images/splash_logo.png'),
        tester.element(find.byType(Image)),
      ),
    );
    await tester.pumpAndSettle();
    await _preview(tester);
    await tester.tap(find.text('Devam et'));
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    await launch(tester, store);
    expect(find.byType(ReleaseNotesScreen), findsNothing);
  });
  testWidgets('a call takes priority and back dismisses only the update', (
    tester,
  ) async {
    final store = _Seen();
    await launch(tester, store);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push<void>(
      MaterialPageRoute(builder: (_) => const Material(child: Text('CALL'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('CALL'), findsOneWidget);
    expect(store.hasSeenReleaseNotes, isFalse);
    nav.pop();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    expect(store.hasSeenReleaseNotes, isTrue);
  });
  for (final lang in ['tr', 'de', 'ar', 'en']) {
    testWidgets('compact large type in $lang', (tester) async {
      final store = _Seen();
      await launch(
        tester,
        store,
        locale: lang,
        scale: 1.75,
        dark: true,
        size: const Size(320, 520),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(store.hasSeenReleaseNotes, isTrue);
    });
  }
}

Future<void> _preview(WidgetTester tester) async {
  final dir = Platform.environment['CALL_UI_SCREENSHOTS'];
  if (dir == null) return;
  final layer = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('notes')),
  );
  await tester.runAsync(() async {
    final image = await layer.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '$dir/ELCIM-103-yenilikler.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
