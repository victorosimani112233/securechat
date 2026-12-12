import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/contacts/private_contact_discovery.dart';
import 'package:flutter_securechat/src/features/contacts/contacts_screen.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_securechat/src/services/app_container.dart';
import 'package:flutter_securechat/src/storage/storage_entities.dart';
import 'package:flutter_securechat/src/theme/secure_chat_theme.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app_container.dart';

void main() {
  testWidgets(
    'a pending or failed lookup does not offer unverified invitations',
    (tester) async {
      final gate = Completer<void>();
      final l10n = await _openContacts(
        tester,
        const [],
        invitable: const [
          DeviceContact(displayName: 'Ada', phoneNumber: '+905000000100'),
        ],
        syncGate: gate.future,
      );
      expect(find.text(l10n.contacts_invite_short), findsNothing);
      gate.completeError(
        const PrivateDirectoryException(
          'snapshot unavailable',
          statusCode: 503,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('contacts-private-directory-status')),
        findsOneWidget,
      );
      expect(find.text(l10n.contacts_invite_short), findsNothing);
      expect(find.text(l10n.no_registered_contacts), findsNothing);
      expect(find.text(l10n.contacts_sync_failed_body), findsOneWidget);
    },
  );

  testWidgets(
    'a cached phonebook stranger stays hidden during a failed refresh',
    (tester) async {
      final gate = Completer<void>();
      await _openContacts(
        tester,
        const [
          ContactEntity(
            id: 'old',
            displayName: 'Old row',
            phoneNumber: '+15550001001',
            phoneHash: 'gone',
            isRegistered: true,
          ),
          ContactEntity(
            id: 'known',
            displayName: 'Known',
            phoneNumber: '+15550001002',
            phoneHash: 'present',
            isRegistered: true,
          ),
          ContactEntity(
            id: 'manual',
            displayName: 'Manual',
            phoneNumber: '+15550001003',
            phoneHash: 'manual',
            isRegistered: true,
            addedManually: true,
          ),
        ],
        deviceHashes: {'present'},
        syncGate: gate.future,
      );
      expect(find.text('Old row'), findsNothing);
      expect(find.text('Known'), findsOneWidget);
      expect(find.text('Manual'), findsOneWidget);
      gate.completeError(StateError('directory unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('Old row'), findsNothing);
      expect(find.text('Known'), findsOneWidget);
    },
  );

  testWidgets(
    'unmatched contacts search shows no results, not permission advice',
    (tester) async {
      final l10n = await _openContacts(tester, [
        for (final number in [100, 102])
          ContactEntity(
            id: 'peer-$number',
            displayName: 'QA$number',
            phoneNumber: '+90532000$number',
            phoneHash: 'test-$number',
            isRegistered: true,
          ),
      ]);
      expect(find.text('QA100'), findsOneWidget);
      expect(find.text('QA102'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'QA101');
      await tester.pumpAndSettle();
      expect(find.text(l10n.conversations_no_results), findsOneWidget);
      expect(find.text(l10n.conversations_no_results_body), findsOneWidget);
      expect(find.text(l10n.no_registered_contacts), findsNothing);
      expect(find.text(l10n.contacts_empty_body), findsNothing);
      expect(find.text('QA100'), findsNothing);
      expect(find.text('QA102'), findsNothing);

      await tester.enterText(find.byType(TextField), 'QA100');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'QA100'), findsOneWidget);
      expect(find.text('QA102'), findsNothing);
      expect(find.text(l10n.conversations_no_results), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text('QA100'), findsOneWidget);
      expect(find.text('QA102'), findsOneWidget);
      expect(find.text(l10n.conversations_no_results), findsNothing);
      expect(find.text(l10n.no_registered_contacts), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('contacts without ELÇİM are listed with an invite action', (
    tester,
  ) async {
    final l10n = await _openContacts(
      tester,
      const [
        ContactEntity(
          id: 'peer-100',
          displayName: 'QA100',
          phoneNumber: '+905320000100',
          phoneHash: 'test-100',
          isRegistered: true,
        ),
      ],
      invitable: const [
        DeviceContact(displayName: 'Zeynep', phoneNumber: '+90 533 111 22 33'),
      ],
    );

    expect(find.text(l10n.contacts_on_elcim_section(1)), findsOneWidget);
    expect(find.text(l10n.contacts_invite_section(1)), findsOneWidget);
    expect(find.text('Zeynep'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Zeyn');
    await tester.pumpAndSettle();
    expect(find.text('QA100'), findsNothing);
    expect(find.text('Zeynep'), findsOneWidget);
    expect(find.text(l10n.conversations_no_results), findsNothing);

    await tester.tap(find.text(l10n.contacts_invite_short));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invite-via-sms')), findsOneWidget);
    expect(find.byKey(const Key('invite-via-share')), findsOneWidget);

    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.securechat/native'),
      (call) async {
        calls.add(call);
        // SMS ekrani acilamazsa paylasim ekranina dusulur.
        return call.method == 'shareInviteText';
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.securechat/native'),
        null,
      ),
    );
    await tester.tap(find.byKey(const Key('invite-via-sms')));
    await tester.pumpAndSettle();

    expect(calls.map((call) => call.method), [
      'composeInviteSms',
      'shareInviteText',
    ]);
    final sms = calls.first.arguments as Map;
    expect(sms['phone'], '+90 533 111 22 33');
    expect(sms['body'], contains('ELÇİM'));
    expect(find.text(l10n.invite_copied), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a large directory builds a bounded number of contact tiles', (
    tester,
  ) async {
    await _openContacts(
      tester,
      [
        for (var i = 0; i < 1000; i++)
          ContactEntity(
            id: 'peer-$i',
            displayName: 'Ada $i',
            phoneNumber: '+90532${i.toString().padLeft(7, '0')}',
            phoneHash: 'test-$i',
            isRegistered: true,
          ),
      ],
      invitable: const [
        DeviceContact(displayName: 'Zeynep', phoneNumber: '+905330000000'),
      ],
    );
    final tiles = find.byType(ListTile, skipOffstage: false);
    expect(tiles.evaluate().length, inInclusiveRange(1, 30));
    await tester.tap(find.byKey(const ValueKey('contacts-index-Z')));
    await tester.pumpAndSettle();
    expect(find.text('Zeynep').hitTestable(), findsOneWidget);
    expect(tiles.evaluate().length, inInclusiveRange(1, 30));
  });

  testWidgets('letter jumps account for wrapped contact rows', (tester) async {
    await _openContacts(
      tester,
      [
        for (var i = 0; i < 80; i++)
          ContactEntity(
            id: 'peer-$i',
            displayName: i < 10 ? 'Aa $i' : 'Az $i ${'uzun ' * 180}',
            phoneNumber: '+90532${i.toString().padLeft(7, '0')}',
            phoneHash: 'test-$i',
            isRegistered: true,
          ),
      ],
      invitable: const [
        DeviceContact(displayName: 'Zeynep', phoneNumber: '+905330000000'),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('contacts-index-Z')));
    await tester.pumpAndSettle();
    expect(find.text('Zeynep').hitTestable(), findsOneWidget);
  });

  testWidgets('contacts are grouped by letter and the index jumps to them', (
    tester,
  ) async {
    final names = [
      for (final letter in ['A', 'B', 'Ç', 'D', 'E', 'G', 'K', 'M', 'Ş', 'Z'])
        for (var i = 1; i <= 3; i++) '$letter$i kişi',
    ];
    final l10n = await _openContacts(
      tester,
      [
        for (final (index, name) in names.reversed.indexed)
          ContactEntity(
            id: 'peer-$index',
            displayName: name,
            phoneNumber: '+9053200001${index.toString().padLeft(2, '0')}',
            phoneHash: 'test-$index',
            isRegistered: true,
          ),
      ],
      invitable: const [
        DeviceContact(displayName: 'Yusuf', phoneNumber: '+90 533 000 00 02'),
        DeviceContact(displayName: 'Ayla', phoneNumber: '+90 533 000 00 01'),
      ],
    );
    // Davet bolumunun aciklamasi gosterilmez.
    expect(find.text(l10n.contacts_invite_section_body), findsNothing);
    final rail = find.byKey(const Key('contacts-index-rail'));
    expect(rail, findsOneWidget);
    for (final letter in ['A', 'Ç', 'Ş', 'Y', 'Z']) {
      expect(find.byKey(ValueKey('contacts-index-$letter')), findsOneWidget);
    }
    final scroll = find.byKey(const Key('contacts-scroll'));
    final scrollable = find
        .descendant(of: scroll, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    Future<void> jumpTo(String letter, String name) async {
      await tester.tap(find.byKey(ValueKey('contacts-index-$letter')));
      await tester.pumpAndSettle();
      expect(find.text(name).hitTestable(), findsOneWidget);
    }

    expect(find.text('Z1 kişi').hitTestable(), findsNothing);
    await jumpTo('Z', 'Z1 kişi');
    expect(
      tester.getTopLeft(find.text('Z1 kişi')).dy,
      lessThan(tester.getCenter(scroll).dy),
    );
    // Starting at a late letter, scroll back and then read the whole list.
    // This also checks the row order in groups before the selected letter.
    await jumpTo('Y', 'Yusuf');
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    final orderedNames = <String>{};
    while (true) {
      final visible = find.byType(ListTile).evaluate().map((element) {
        final title = ((element.widget as ListTile).title! as Text).data!;
        return (y: tester.getCenter(find.text(title)).dy, name: title);
      }).toList()..sort((a, b) => a.y.compareTo(b.y));
      orderedNames.addAll(visible.map((row) => row.name));
      if (position.extentAfter <= 0) break;
      position.jumpTo(
        (position.pixels + 220).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
    }
    expect(orderedNames.toList(), [...names, 'Ayla', 'Yusuf']);
    // When the sections share a letter, prefer the registered group.
    await jumpTo('A', 'A1 kişi');
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();

    // Arama sirasinda harf cubugu gizlenir.
    await tester.enterText(find.byType(TextField), 'kişi');
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty contacts directory retains its existing empty state', (
    tester,
  ) async {
    final l10n = await _openContacts(tester, const []);
    expect(find.text(l10n.no_registered_contacts), findsOneWidget);
    expect(find.text(l10n.contacts_empty_body), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'QA101');
    await tester.pumpAndSettle();
    expect(find.text(l10n.no_registered_contacts), findsOneWidget);
    expect(find.text(l10n.contacts_empty_body), findsOneWidget);
    expect(find.text(l10n.conversations_no_results), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<AppLocalizations> _openContacts(
  WidgetTester tester,
  List<ContactEntity> contacts, {
  List<DeviceContact> invitable = const [],
  Set<String>? deviceHashes,
  Future<void>? syncGate,
}) async {
  final base = createWidgetTestContainer();
  addTearDown(base.signaling.dispose);
  final container = AppContainer.testing(
    session: base.session,
    conversations: base.conversations,
    crypto: base.crypto,
    signaling: base.signaling,
    contacts: _Contacts(contacts, invitable, deviceHashes, syncGate),
    chatAccessRuntime: base.chatAccessRuntime,
    callReadinessRuntime: base.callReadinessRuntime,
  );
  await tester.pumpWidget(
    AppContainerScope(
      container: container,
      child: MaterialApp(
        theme: SecureChatTheme.light(),
        locale: const Locale('tr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ContactsScreen(),
      ),
    ),
  );
  if (syncGate == null) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return AppLocalizations.of(tester.element(find.byType(ContactsScreen)));
}

class _Contacts extends Fake implements ContactService {
  _Contacts(this.contacts, this.invitable, this.deviceHashes, this.syncGate);
  final Set<String>? deviceHashes;
  final Future<void>? syncGate;
  final List<ContactEntity> contacts;
  final List<DeviceContact> invitable;

  @override
  Future<List<DeviceContact>> loadInvitableContacts() async => invitable;

  @override
  Stream<List<ContactEntity>> watchRegistered() => Stream.value(contacts);

  @override
  Future<List<ContactEntity>> importAndDiscover({
    bool force = false,
    void Function(Map<String, DeviceContact>)? onPhonebookRead,
  }) async {
    onPhonebookRead?.call({
      for (final c in contacts)
        if (deviceHashes?.contains(c.phoneHash) ?? true)
          c.phoneHash: DeviceContact(
            displayName: c.displayName,
            phoneNumber: c.phoneNumber,
          ),
      for (final c in invitable) c.phoneNumber: c,
    });
    if (syncGate != null) await syncGate;
    return contacts;
  }
}
