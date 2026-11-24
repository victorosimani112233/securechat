import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import '../services/session_store.dart';
import '../settings/settings_service.dart';
import '../storage/storage_entities.dart';
import '../storage/secure_chat_database.dart';

/// The extension receives only sound choices and hashed lookup keys. It never
/// opens the chat database or has access to the app's encryption keys.
class IosSoundPolicy {
  IosSoundPolicy(this.session);
  final SessionStore session;
  static const channel = MethodChannel('com.securechat/notification-policy');
  String? _requested;
  Future<void> _pending = Future.value();
  List<ConversationEntity> _conversations = const [];
  List<String> _blockedPeerIds = const [];

  Future<void> updateConversations(
    List<ConversationEntity> value, {
    List<String>? blockedPeerIds,
  }) {
    _conversations = value;
    if (blockedPeerIds != null) {
      _blockedPeerIds = blockedPeerIds;
    }
    return publish();
  }

  Future<void> updateBlockedPeers(List<String> value) {
    _blockedPeerIds = value;
    return publish();
  }

  Future<void> clearReadAlerts(
    String conversationId,
    Future<bool> Function(String conversationId, String token) isReadDelivery,
  ) async {
    final user = session.userId;
    if (user == null) return;
    final delivered = await channel.invokeListMethod<String>(
      'getDeliveredMessageTokens',
    );
    final read = <String>[];
    for (final token in delivered?.toSet() ?? const <String>{}) {
      if (await isReadDelivery(conversationId, token)) read.add(token);
    }
    if (read.isNotEmpty && session.userId == user) {
      await channel.invokeMethod<void>('removeReadMessageAlerts', read);
    }
  }

  String? get _badgeOwner {
    final user = session.userId;
    return user == null ? null : sha256.convert(utf8.encode(user)).toString();
  }

  String? _lastBadgeOwner;
  int? _lastCount;
  List<String>? _lastReceipts;

  Future<void> syncBadge(IconBadgeSnapshot value) async {
    final owner = _badgeOwner;
    if (_lastBadgeOwner == owner &&
        _lastCount == value.count &&
        listEquals(_lastReceipts, value.receipts))
      return;
    await channel.invokeMethod<void>('setApplicationBadge', {
      'owner': owner,
      'count': value.count,
      'asOf': value.asOf,
      'receipts': value.receipts,
    });
    _lastBadgeOwner = owner;
    _lastCount = value.count;
    _lastReceipts = value.receipts;
  }

  Future<void> publish() {
    final peers = <String, String>{};
    final groups = <String, String>{};
    final blockedPeers = <String>[];
    final user = session.userId;
    for (final c in _conversations) {
      if (user == null) break;
      if (c.isGroup && !(c.groupMembers ?? '').split(',').contains(user))
        continue;
      if (!c.isGroup && !c.isMuted && c.customNotificationUri == null) continue;
      final key = base64Encode(
        sha256.convert(utf8.encode(c.isGroup ? c.id : c.peerId)).bytes,
      );
      final sound = c.customNotificationUri == null
          ? ''
          : NotificationSoundPreference.fromStorage(
              c.customNotificationUri!,
            ).name;
      (c.isGroup ? groups : peers)[key] = c.isMuted ? 'mute/$sound' : sound;
    }
    if (user != null) {
      final hashes = {
        for (final id in _blockedPeerIds)
          if (id.isNotEmpty)
            base64Encode(sha256.convert(utf8.encode(id)).bytes),
      }.toList()..sort();
      blockedPeers.addAll(hashes);
    }
    final data = <String, Object>{
      if (_badgeOwner case final owner?) 'owner': owner,
      'global': NotificationSoundPreference.fromStorage(
        session.notificationSound,
      ).name,
      'peers': peers,
      'groups': groups,
      'blockedPeers': blockedPeers,
    };
    final fingerprint = jsonEncode([user, data]);
    if (_requested == fingerprint) return _pending;
    _requested = fingerprint;
    return _pending = _pending.then<void>((_) {}, onError: (_, _) {}).then((
      _,
    ) async {
      if (_requested != fingerprint) return;
      try {
        await channel.invokeMethod<void>('publishSoundPolicy', data);
      } catch (_) {
        if (_requested == fingerprint) _requested = null;
        rethrow;
      }
    });
  }
}
