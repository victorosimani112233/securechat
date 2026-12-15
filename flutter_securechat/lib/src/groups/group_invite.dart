import 'dart:convert';
import 'dart:math';

class GroupInvite {
  GroupInvite(this.admin, this.token);
  final String admin;
  final String token;
  static const requestPrefix = 'ELCIM-JOIN:';
  Uri get uri =>
      Uri(scheme: 'elcim', host: 'join', pathSegments: [admin, token]);
  String get request => '$requestPrefix$token';
  static final _id = RegExp(r'^[a-zA-Z0-9_-]{1,80}$');
  static final _token = RegExp(r'^[a-zA-Z0-9_-]{43}$');
  static GroupInvite create(String admin) {
    final random = Random.secure();
    return GroupInvite(
      admin,
      base64Url
          .encode(List.generate(32, (_) => random.nextInt(256)))
          .replaceAll('=', ''),
    );
  }

  static GroupInvite? parse(String raw) {
    if (raw.length > 256) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'elcim' ||
        uri.host != 'join' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.length != 2)
      return null;
    final [admin, token] = uri.pathSegments;
    if (!_id.hasMatch(admin) ||
        admin.startsWith('local-notes-') ||
        !_token.hasMatch(token))
      return null;
    return GroupInvite(admin, token);
  }

  static String? requestToken(String text) {
    if (!text.startsWith(requestPrefix)) return null;
    final token = text.substring(requestPrefix.length);
    return _token.hasMatch(token) ? token : null;
  }
}
