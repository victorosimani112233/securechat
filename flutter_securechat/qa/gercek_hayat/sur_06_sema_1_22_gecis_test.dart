import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/storage/legacy_room_importer.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';
import 'package:flutter_test/flutter_test.dart';

/// SUR-06: Şema 1'den 22'ye her sürümden güncele geçiş.
/// Beklenen: Sohbet, kişi ve arama kayıtları korunur.
void main() {
  test(
    'SUR-06: every Room schema from v1 to v22 migrates and preserves conversations, messages, contacts and call logs',
    () async {
      final schemaDir = Directory(
        '../storage/schemas/com.securechat.storage.SecureChatDatabase',
      );
      expect(
        schemaDir.existsSync(),
        isTrue,
        reason: 'Room schema JSON files must exist under ../storage/schemas/',
      );

      final root = await Directory.systemTemp.createTemp('sur_06_schemas_');
      addTearDown(() => root.delete(recursive: true));
      final crypto = LocalAeadCryptoService(
        SecretKey(List<int>.generate(32, (i) => i + 51)),
      );

      for (var version = 1; version <= 22; version++) {
        final schemaFile = File('${schemaDir.path}/$version.json');
        expect(
          schemaFile.existsSync(),
          isTrue,
          reason: 'Schema $version.json must exist',
        );
        final schemaJson =
            jsonDecode(await schemaFile.readAsString()) as Map<String, dynamic>;
        final databaseSpec = schemaJson['database'] as Map<String, dynamic>;
        expect(databaseSpec['version'], version);

        final entities =
            (databaseSpec['entities'] as List).cast<Map<String, dynamic>>();
        final tableMap = <String, List<Map<String, Object?>>>{};
        final rowCounts = <String, int>{};

        for (final entity in entities) {
          final tableName = entity['tableName'] as String;
          final fields =
              (entity['fields'] as List).cast<Map<String, dynamic>>();
          final row = _sampleRowForSchema(tableName, fields, version);
          tableMap[tableName] = [row];
          rowCounts[tableName] = 1;
        }

        final exportPayload = jsonEncode({
          'sourceSchema': version,
          'tables': tableMap,
          'rowCounts': rowCounts,
          'cryptoState': {
            'local_registration_id': '${1000 + version}',
          },
        });

        final dbFile = File('${root.path}/v$version.db');
        final database = await SecureChatDatabase.open(
          file: dbFile,
          crypto: crypto,
        );
        try {
          final gateway = _SingleExportGateway(
            LegacyRoomExport(json: exportPayload, sourceSchema: version),
          );
          final result = await LegacyRoomImporter(
            database: database,
            gateway: gateway,
          ).run();

          expect(
            result,
            LegacyRoomImportResult.imported,
            reason: 'Schema v$version import failed',
          );
          expect(gateway.archiveCalls, 1);

          // Sohbet ve mesaj kayitlari her surumde korunur (v1..v22).
          final conv = await database.conversations.getById('conv-v$version');
          expect(conv, isNotNull, reason: 'v$version conversation lost');
          expect(conv!.peerId, 'peer-v$version');
          expect(conv.peerName, 'Peer v$version');

          final msg = await database.messages.getById('msg-v$version');
          expect(msg, isNotNull, reason: 'v$version message lost');
          expect(msg!.content, 'Merhaba surum $version');

          // Kisi kayitlari her surumde korunur (v1..v22).
          final contacts = await database.contacts.getAllOnce();
          expect(contacts, hasLength(1), reason: 'v$version contact lost');
          expect(contacts.single.displayName, 'Kisi v$version');

          // Arama kayitlari `call_log` tablosunun var oldugu v8..v22'de korunur.
          final hasCallLog = tableMap.containsKey('call_log');
          final calls = await database.callLogs.getByPeerId('peer-v$version').first;
          if (hasCallLog) {
            expect(calls, hasLength(1), reason: 'v$version call_log lost');
            expect(calls.single.id, 'call-v$version');
            expect(calls.single.duration, 42);
          } else {
            expect(calls, isEmpty);
          }
        } finally {
          await database.close();
        }
      }
    },
  );
}

Map<String, Object?> _sampleRowForSchema(
  String tableName,
  List<Map<String, dynamic>> fields,
  int version,
) {
  final values = <String, Object?>{};
  for (final field in fields) {
    final col = field['columnName'] as String;
    final affinity = field['affinity'] as String;
    final notNull = field['notNull'] as bool? ?? false;
    values[col] = _valueForColumn(tableName, col, affinity, notNull, version);
  }
  return values;
}

Object? _valueForColumn(
  String table,
  String col,
  String affinity,
  bool notNull,
  int version,
) {
  if (affinity == 'BLOB') {
    return {'base64': base64Encode([version, 2, 3, 4])};
  }
  switch ('$table.$col') {
    case 'conversations.id':
      return 'conv-v$version';
    case 'conversations.peer_id':
      return 'peer-v$version';
    case 'conversations.peer_name':
      return 'Peer v$version';
    case 'conversations.peer_phone':
      return '+905000000000';
    case 'conversations.last_message':
      return 'Merhaba surum $version';
    case 'conversations.last_message_timestamp':
      return 1700000000 + version;
    case 'conversations.unread_count':
      return 1;
    case 'messages.id':
      return 'msg-v$version';
    case 'messages.conversation_id':
      return 'conv-v$version';
    case 'messages.sender_id':
      return 'peer-v$version';
    case 'messages.content':
      return 'Merhaba surum $version';
    case 'messages.content_type':
      return 'TEXT';
    case 'messages.timestamp':
      return 1700000000 + version;
    case 'messages.status':
      return 'READ';
    case 'contacts.id':
      return 'contact-v$version';
    case 'contacts.phone_number':
      return '+905000000000';
    case 'contacts.phone_hash':
      return 'hash-v$version';
    case 'contacts.display_name':
      return 'Kisi v$version';
    case 'contacts.is_registered':
      return 1;
    case 'call_log.id':
      return 'call-v$version';
    case 'call_log.peer_id':
      return 'peer-v$version';
    case 'call_log.peer_name':
      return 'Peer v$version';
    case 'call_log.call_type':
      return 'VOICE';
    case 'call_log.direction':
      return 'INCOMING';
    case 'call_log.status':
      return 'ANSWERED';
    case 'call_log.timestamp':
      return 1700000000 + version;
    case 'call_log.duration':
      return 42;
    case 'scheduled_messages.id':
      return 'sched-v$version';
    case 'scheduled_messages.message_content':
      return 'Planli mesaj';
    case 'scheduled_messages.repeat_type':
      return 'ONCE';
    case 'scheduled_messages.hour':
      return 9;
    case 'scheduled_messages.minute':
      return 30;
    case 'scheduled_messages.recipient_ids':
      return 'peer-v$version';
    case 'scheduled_messages.recipient_names':
      return 'Peer v$version';
    case 'scheduled_messages.is_enabled':
      return 1;
    case 'scheduled_messages.next_trigger_time':
      return 1800000000 + version;
    case 'scheduled_messages.created_at':
      return 1700000000;
    case 'pending_timer_updates.id':
      return 'timer-v$version';
    case 'pending_timer_updates.conversation_id':
      return 'conv-v$version';
    case 'pending_timer_updates.target_user_id':
      return 'peer-v$version';
    case 'pending_timer_updates.duration':
      return 60000;
    case 'pending_timer_updates.created_at':
      return 1700000000;
    case 'export_log.id':
      return 'export-v$version';
    case 'export_log.group_id':
      return 'group-v$version';
    case 'export_log.actor_user_id':
      return 'me';
    case 'export_log.actor_display_name':
      return 'Ben';
    case 'export_log.event_type':
      return 'EXPORT';
    case 'export_log.timestamp':
      return 1700000000;
    case 'export_log.message_count':
      return 1;
    case 'identities.addressName':
      return 'peer-v$version';
    case 'identities.trust_level':
      return 'TRUSTED_UNVERIFIED';
    case 'prekeys.id':
      return 1;
    case 'signed_prekeys.id':
      return 2;
    case 'signed_prekeys.created_at':
      return 1700000000;
    case 'sessions.id':
      return 'peer-v$version:1';
    case 'sender_keys.group_id':
      return 'group-v$version';
    case 'sender_keys.sender_id':
      return 'peer-v$version';
    case 'sender_keys.device_id':
      return 1;
    case 'sender_keys.updated_at':
      return 1700000000;
  }
  if (!notNull) return null;
  if (affinity == 'INTEGER') return 0;
  return 'val-$col';
}

class _SingleExportGateway implements LegacyRoomGateway {
  _SingleExportGateway(this._export);
  final LegacyRoomExport _export;
  int archiveCalls = 0;

  @override
  Future<LegacyRoomExport?> exportIfPresent() async => _export;

  @override
  Future<void> archiveAfterImport() async {
    archiveCalls++;
  }
}
