import '../storage/secure_chat_database.dart';

class OnboardingService {
  const OnboardingService(this._database);
  static const _introKey = 'onboarding_intro_seen_v1';
  static const _permissionsKey = 'permission_walkthrough_seen_v1';
  static const _phoneSharingTipKey = 'phone_sharing_tip_seen_v1';
  // Change only when the release notes change, independently of platform builds.
  static const _newsKey = 'release_notes_video_tools_v2';
  final SecureChatDatabase _database;

  bool get hasSeenReleaseNotes =>
      _database.cryptoState.getNow(_newsKey) == 'true';
  Future<void> markReleaseNotesSeen() =>
      _database.cryptoState.put(_newsKey, 'true');

  bool get hasSeenPhoneSharingTip =>
      _database.cryptoState.getNow(_phoneSharingTipKey) == 'true';
  Future<void> markPhoneSharingTipSeen() =>
      _database.cryptoState.put(_phoneSharingTipKey, 'true');

  Future<bool> isIntroSeen() async =>
      await _database.cryptoState.get(_introKey) == 'true';
  Future<bool> isPermissionWalkthroughSeen() async =>
      await _database.cryptoState.get(_permissionsKey) == 'true';
  Future<void> markIntroSeen() => _database.cryptoState.put(_introKey, 'true');
  Future<void> markPermissionWalkthroughSeen() =>
      _database.cryptoState.put(_permissionsKey, 'true');
}
