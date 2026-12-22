import 'package:flutter/widgets.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('disappearing messages use localized duration labels', () async {
    for (final (language, hour, day, week) in [
      ('tr', '1 saat', '1 gün', '7 gün'),
      ('en', '1 hour', '1 day', '7 days'),
      ('de', '1 Stunde', '1 Tag', '7 Tage'),
      ('ar', 'ساعة واحدة', 'يوم واحد', '7 أيام'),
    ]) {
      final strings = await AppLocalizations.delegate.load(Locale(language));
      expect(strings.hours(1), hour);
      expect(strings.days(1), day);
      expect(strings.days(7), week);
    }
  });
}
