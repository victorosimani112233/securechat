import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../services/session_store.dart';
import '../settings/settings_service.dart';
import '../storage/storage_entities.dart';

/// The extension receives only sound choices and hashed lookup keys. It never
/// opens the chat database or has access to the app's encryption keys.
class IosSoundPolicy {
  IosSoundPolicy(this.session);
  final SessionStore session;
  static const channel = MethodChannel('com.securechat/notification-policy');
  String? _requested;
  Future<void> _pending = Future.value();
  List<ConversationEntity> _conversations = const [];

  Future<void> updateConversations(List<ConversationEntity> value) {
    _conversations = value;
    return publish();
  }

  Future<void> publish() {
    final peers = <String, String>{};
    final groups = <String, String>{};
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
    final data = <String, Object>{
      'global': NotificationSoundPreference.fromStorage(
        session.notificationSound,
      ).name,
      'peers': peers,
      'groups': groups,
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
