import 'dart:io';

const dartBridgeSources = [
  'lib/src/platform/native_bridge.dart',
  'lib/src/media/native_call_integration.dart',
  'lib/src/media/media_engine.dart',
  'lib/src/media/direct_video.part.dart',
  'lib/src/media/ios_screen_broadcast.dart',
  'lib/src/media/call_tone_service.dart',
  'lib/src/diagnostics/crash_reporter.dart',
  'lib/src/storage/legacy_room_importer.dart',
  // PushKit kanali. Listede olmazsa parity kontrolu bu metotlari hic
  // gormez ve bir taraftaki eksik sessiz kalir: audit yine "30/30" der.
  'lib/src/push/voip_push_service.dart',
  // `getOrCreatePushHintKey` buradan cagriliyor ve uzun sure parity
  // kontrolunun disinda kaldi: iOS tarafinda metot hic yokken audit
  // "iOS method eslesmesi: 30/30" diyordu.
  'lib/src/push/push_service.dart',
  'lib/src/notifications/ios_sound_policy.dart',
];

const _androidOnlyMethods = {
  'startProjection',
  'stopProjection',
  'getSystemCallHistoryEnabled',
  'setSystemCallHistoryEnabled',
  'exportLegacyRoomDatabase',
  'archiveLegacyRoomDatabase',
};

/// Android uses FCM for calls and FLAG_SECURE for chat screens.
const _iosOnlyMethods = {
  'syncCallAudioEngine',
  'beginIosBroadcast',
  'connectIosBroadcast',
  'waitIosBroadcastEnd',
  'stopIosBroadcast',
  'getVoipPushToken',
  'drainVoipPushes',
  'publishSoundPolicy',
  'setApplicationBadge',
  'getDeliveredMessageTokens',
  'removeReadMessageAlerts',
  'acquireChatCaptureCover',
  'releaseChatCaptureCover',
};

const _requiredInfoPlistKeys = {
  'NSFaceIDUsageDescription',
  'NSCameraUsageDescription',
  'NSContactsUsageDescription',
  'NSMicrophoneUsageDescription',
  'NSPhotoLibraryUsageDescription',
  'UIBackgroundModes',
  'BGTaskSchedulerPermittedIdentifiers',
};

/// Izin aciklamasi cevirisi zorunlu diller. `ar` katalogu tamamlanana kadar
/// bilincli olarak disarida; Arapca cihazlar gelistirme bolgesine duser.
const _infoPlistLanguages = ['tr', 'en', 'de'];

/// Desteklenen en dusuk iOS surumu.
///
/// Uc yerde ayni olmak zorunda ve tek tek degistirilirse hata mesajlari
/// yaniltici oluyor:
///   - `ios/Runner.xcodeproj/project.pbxproj` (uc yapilandirma)
///   - `ios/SQLCipher/Package.swift` (`.iOS(.vNN)`)
///   - burasi
///
/// Yukseltmek KULLANICI KAYBETTIRIR: bu surumun altindaki cihazlar
/// guncelleme alamaz. Yalniz Xcode gercekten reddediyorsa yukseltin.
const _minimumIosVersion = '15.0';

const _backgroundIdentifiers = {
  'com.securechat.app.background.maintenance',
  'com.securechat.app.background.sender-key-rotation',
};

class IosReadinessResult {
  const IosReadinessResult(this.failures, this.report);

  final List<String> failures;
  final String report;
  bool get passed => failures.isEmpty;
}

void main(List<String> arguments) {
  if (arguments.any((argument) => argument != '--check')) {
    stderr.writeln('Usage: dart tool/audit_ios_readiness.dart [--check]');
    exitCode = 64;
    return;
  }
  final root = Directory.current;
  final result = auditIosReadiness(root);
  if (!arguments.contains('--check')) {
    File('${root.path}/docs/IOS_READINESS_AUDIT.md')
      ..createSync(recursive: true)
      ..writeAsStringSync(result.report);
  }
  stdout.writeln('iOS readiness: ${result.passed ? 'PASS' : 'FAIL'}');
  for (final failure in result.failures) {
    stderr.writeln(failure);
  }
  if (!result.passed) exitCode = 1;
}

IosReadinessResult auditIosReadiness(Directory root) {
  final failures = <String>[];
  String read(String path) {
    final file = File('${root.path}/$path');
    if (!file.existsSync()) {
      failures.add('Eksik dosya: $path');
      return '';
    }
    return file.readAsStringSync();
  }

  final dartMethods = <String>{};
  for (final path in dartBridgeSources) {
    final source = read(path);
    dartMethods.addAll(dartChannelMethods(source));
  }

  final swift = read('ios/Runner/AppDelegate.swift');
  final kotlin = read(
    'android/app/src/main/kotlin/com/securechat/app/MainActivity.kt',
  );
  final swiftMethods = swiftChannelMethods(swift);
  final kotlinMethods = RegExp(
    r'^\s*"([^"]+)"\s*->',
    multiLine: true,
  ).allMatches(kotlin).map((match) => match[1]!).toSet();
  // These two native diagnostic calls are also available to device test tools.
  final iosExpected = dartMethods.difference(_androidOnlyMethods)
    ..addAll({'readAlertReceipts', 'clearAlertReceipts'});
  final iosMissing = iosExpected.difference(swiftMethods);
  final iosUnexpected = swiftMethods.difference(iosExpected);
  final androidExpected = dartMethods.difference(_iosOnlyMethods);
  final androidMissing = androidExpected.difference(kotlinMethods);
  if (iosMissing.isNotEmpty) failures.add('Swift channel eksigi: $iosMissing');
  if (iosUnexpected.isNotEmpty) {
    failures.add(
      'Dart sozlesmesi olmayan Swift channel metodu: $iosUnexpected',
    );
  }
  if (androidMissing.isNotEmpty) {
    failures.add('Android channel eksigi: $androidMissing');
  }
  if (!RegExp(
    r'^\s*configuration\.includesCallsInRecents\s*=\s*true\s*$',
    multiLine: true,
  ).hasMatch(swift)) {
    failures.add('CallKit Son Aramalar kaydı kapalı');
  }
  if (!swift.contains('channel.invokeMethod("nativeCallAction"') ||
      !read(
        'lib/src/media/native_call_integration.dart',
      ).contains("call.method != 'nativeCallAction'")) {
    failures.add('CallKit -> Dart nativeCallAction callback sozlesmesi eksik');
  }
  // Ters yondeki (native -> Dart) cagrilar parity kontrolune girmiyor:
  // Dart'ta bir `invokeMethod` olarak gorunmuyorlar. Sozlesmeleri bu yuzden
  // ayri ayri cakilir, yoksa bir taraf adi degistirdiginde token hic gelmez
  // ya da cagri uyandirmasi sessizce dusurulur.
  final voipDart = read('lib/src/push/voip_push_service.dart');
  for (final callback in ['onVoipPushToken', 'onVoipPush']) {
    if (!swift.contains('invokeMethod("$callback"') ||
        !voipDart.contains("'$callback'")) {
      failures.add('PushKit -> Dart $callback sozlesmesi eksik');
    }
  }
  // Push ipucu anahtari VoIP push cihaz KILITLIYKEN okunmak zorunda.
  // `WhenUnlocked` sinifi ile anahtar tam ihtiyac duyulan anda okunamaz ve
  // ipucu cozulemez; `ThisDeviceOnly` eki ise anahtarin iCloud Keychain ile
  // cihaz disina cikmasini engeller.
  if (!swift.contains('kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly')) {
    failures.add(
      'Push ipucu anahtari yanlis Keychain erisilebilirlik sinifinda: '
      'kilitli cihazda okunamaz ya da iCloud ile senkronlanir',
    );
  }
  // PushKit kaydi guclu bir referansta tutulmali; yerel degiskende kalirsa
  // serbest kalir ve cihaz tokeni hic gelmez.
  if (!RegExp(r'voipRegistry\s*=\s*registry').hasMatch(swift) ||
      !swift.contains('desiredPushTypes = [.voIP]')) {
    failures.add('PKPushRegistry kaydi eksik ya da referansi tutulmuyor');
  }
  // iOS her VoIP push'tan sonra SENKRON olarak bir gelen cagri bildirilmesini
  // sart kosuyor; bildirilmezse uygulama oldurulur ve VoIP push hakki geri
  // alinir. `reportIncoming` bu yuzden completion'dan ONCE cagrilmali.
  final voipPush = RegExp(
    r'didReceiveIncomingPushWith[\s\S]*?\n  \}',
  ).firstMatch(swift)?.group(0);
  // `guard type == .voIP else { completion(); return }` erken cikisi da bir
  // `completion()` tasir; aranan sey cagri bildirildikten SONRA gelen
  // tamamlama.
  final reportAt = voipPush?.indexOf('callIntegration.reportIncoming') ?? -1;
  if (voipPush == null ||
      reportAt < 0 ||
      voipPush.indexOf('completion()', reportAt) < 0) {
    failures.add(
      'VoIP push gelen cagriyi bildirmeden tamamlaniyor: iOS uygulamayi '
      'oldurur ve VoIP push hakkini geri alir',
    );
  }
  if (RegExp(
        r'earliestBeginInSeconds:\s*NSNumber\(value:',
      ).allMatches(swift).length !=
      2) {
    failures.add(
      'Workmanager periodic task sureleri Xcode 26 API icin NSNumber degil',
    );
  }

  final info = read('ios/Runner/Info.plist');
  // CallKit rejects outgoing transactions as unentitled without voip, even
  // when calls originate in the foreground and no PushKit delivery is used.
  final backgroundModes = RegExp(
    r'<key>UIBackgroundModes</key>\s*<array>([\s\S]*?)</array>',
  ).firstMatch(info.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ''))?.group(1);
  if (backgroundModes == null ||
      !RegExp(r'<string>\s*voip\s*</string>').hasMatch(backgroundModes)) {
    failures.add('CallKit outgoing calls require UIBackgroundModes voip');
  }
  for (final key in _requiredInfoPlistKeys) {
    if (!info.contains('<key>$key</key>')) {
      failures.add('Info.plist anahtari eksik: $key');
    }
  }
  // Izin aciklamalari cihaz dilinde gorunmeli. Gelistirme bolgesi `en`
  // oldugu icin eksik bir dil dosyasi Turkce temel metne duser; inceleme bunu
  // yerellestirme eksigi olarak isaretleyebilir.
  final usageKeys = _requiredInfoPlistKeys.where(
    (key) => key.endsWith('UsageDescription'),
  );
  for (final language in _infoPlistLanguages) {
    final path = 'ios/Runner/$language.lproj/InfoPlist.strings';
    final strings = read(path);
    for (final key in usageKeys) {
      if (!strings.contains('"$key" =')) {
        failures.add('$path izin aciklamasi eksik: $key');
      }
    }
  }
  if (!read(
    'ios/Runner.xcodeproj/project.pbxproj',
  ).contains('InfoPlist.strings in Resources')) {
    failures.add('InfoPlist.strings Runner resources fazinda degil');
  }
  final scheduler = read('lib/src/background/background_scheduler.dart');
  for (final identifier in _backgroundIdentifiers) {
    if (!info.contains(identifier) ||
        !swift.contains(identifier) ||
        !scheduler.contains(identifier)) {
      failures.add('BGTask kimligi uc katmanda esit degil: $identifier');
    }
  }

  final entitlements = read('ios/Runner/Runner.entitlements');
  final debugConfig = read('ios/Flutter/Debug.xcconfig');
  final releaseConfig = read('ios/Flutter/Release.xcconfig');
  if (!entitlements.contains('<key>aps-environment</key>') ||
      !entitlements.contains(r'$(APS_ENVIRONMENT)')) {
    failures.add('APNs entitlement build configuration ile bagli degil');
  }
  if (!debugConfig.contains('APS_ENVIRONMENT=development') ||
      !releaseConfig.contains('APS_ENVIRONMENT=production')) {
    failures.add('Debug/release APNs ortamlari ayrilmamis');
  }

  final privacy = read('ios/Runner/PrivacyInfo.xcprivacy');
  final project = read('ios/Runner.xcodeproj/project.pbxproj');
  for (final required in [
    '<key>NSPrivacyTracking</key>',
    '<false/>',
    'NSPrivacyCollectedDataTypeEmailAddress',
    'NSPrivacyCollectedDataTypePhoneNumber',
    'NSPrivacyCollectedDataTypeContacts',
    'NSPrivacyCollectedDataTypeUserID',
    'NSPrivacyCollectedDataTypeDeviceID',
    'NSPrivacyAccessedAPICategoryFileTimestamp',
    '<string>C617.1</string>',
    // flutter_webrtc ve WebRTC.xcframework mach_absolute_time kullanir;
    // ikisi de kendi privacy manifest'ini tasimaz.
    'NSPrivacyAccessedAPICategorySystemBootTime',
    '<string>35F9.1</string>',
  ]) {
    if (!privacy.contains(required)) {
      failures.add('Privacy manifest beyanı eksik: $required');
    }
  }
  if (!project.contains('PrivacyInfo.xcprivacy in Resources')) {
    failures.add('PrivacyInfo.xcprivacy Runner resources fazinda degil');
  }
  if (!project.contains(
    'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements',
  )) {
    failures.add('Runner target entitlement dosyasini kullanmiyor');
  }
  final deploymentTargets = RegExp(
    r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);',
  ).allMatches(project).map((match) => match[1]!).toList();
  if (deploymentTargets.length < 3 ||
      deploymentTargets.any((target) => target != _minimumIosVersion)) {
    failures.add(
      'Tum iOS deployment targetlari $_minimumIosVersion olmali '
      '(Firebase Swift paketlerinin sarti): $deploymentTargets',
    );
  }
  if (!project.contains('PRODUCT_BUNDLE_IDENTIFIER = com.elcim.app')) {
    failures.add('iOS bundle ID com.elcim.app degil');
  }

  // SQLCipher iOS'ta ayri bir sistem kutuphanesi DEGIL; uygulama ikilisine
  // gomulmek zorunda. Zincirin herhangi bir halkasi koparsa uygulama iOS'un
  // duz SQLite'ina duser — o da `PRAGMA key`i sessizce yok sayip mesaj
  // veritabanini SIFRESIZ yazar. Calisma aninda `assertCipherAvailable`
  // bunu yakalayip depoyu acmiyor; buradaki denetimler ise durumun release
  // derlemesine hic girmemesi icin.
  if (!File(
    '${root.path}/ios/SQLCipher/Sources/CSQLCipher/sqlite3.c',
  ).existsSync()) {
    failures.add('Gomulu SQLCipher amalgamation dosyasi yok');
  }
  final cipherPackage = read('ios/SQLCipher/Package.swift');
  for (final define in ['SQLITE_HAS_CODEC', 'SQLCIPHER_CRYPTO_CC']) {
    if (!cipherPackage.contains(define)) {
      failures.add('SQLCipher paketinde zorunlu tanim eksik: $define');
    }
  }
  // Gomulu SQLCipher paketi ayri bir platform bildirimi tasiyor. pbxproj ile
  // ayrisirsa SPM "package is not compatible" der ve hata deployment target
  // uyusmazligini isaret etmez; bagimliligin kendisi bozuk sanilir.
  final packageMinimum = RegExp(
    r'\.iOS\(\.v([0-9_]+)\)',
  ).firstMatch(cipherPackage)?.group(1)?.replaceAll('_', '.');
  if (packageMinimum != _minimumIosVersion.split('.').first) {
    failures.add(
      'ios/SQLCipher/Package.swift minimum iOS surumu pbxproj ile ayrisiyor: '
      'paket .v$packageMinimum, proje $_minimumIosVersion',
    );
  }

  // NDEBUG olmadan assert() govdeleri derleniyor ve yalniz SQLITE_DEBUG
  // tanimliyken var olan alanlara basvuruyorlar; iOS derlemesi
  // "No member named 'zEnd' in 'struct EdupBuf'" ile duruyordu.
  if (!cipherPackage.contains('.define("NDEBUG", to: "1")')) {
    failures.add(
      'SQLCipher paketinde NDEBUG yok: assert govdeleri derlenir ve iOS '
      'derlemesi kirilir',
    );
  }
  // SQLITE_DEBUG `#ifdef` ile denetleniyor; 0 degeri bile onu ACAR.
  if (cipherPackage.contains('.define("SQLITE_DEBUG"')) {
    failures.add('SQLCipher paketinde SQLITE_DEBUG tanimlanmis olmamali');
  }
  if (!cipherPackage.contains('.define("SQLITE_TEMP_STORE", to: "2")')) {
    failures.add(
      'SQLITE_TEMP_STORE=2 yok: gecici tablolar diske duz metin yazilir',
    );
  }
  for (final wiring in [
    'XCLocalSwiftPackageReference "SQLCipher"',
    'relativePath = SQLCipher;',
    'productName = SQLCipher;',
    'SQLCipher in Frameworks',
  ]) {
    if (!project.contains(wiring)) {
      failures.add('SQLCipher paketi Xcode projesine bagli degil: $wiring');
    }
  }
  // Gomulu SQLCipher statik baglaniyor ve Dart ona `DynamicLibrary.process()`
  // uzerinden, yani `dlsym` ile ulasiyor. `dlsym` ancak DISA AKTARILMIS
  // simgeleri gorur; statik kutuphaneden gelen simgeler varsayilan olarak
  // dinamik simge tablosuna girmez.
  //
  // Bayrak olmadigi durumda simgelerin bir kismi disa aktarilmis, bir kismi
  // olmamisti (250 yerine 73). Sonuc: `sqlite3_open_v2` bizim SQLCipher'dan,
  // `sqlite3_extended_result_codes` Apple'in `libsqlite3.dylib`'inden
  // cozuluyordu. Veritabani tanitici yanlis kutuphaneye gidince surec
  // EXC_BAD_ACCESS ile oluyordu — ve bu YALNIZ AOT derlemelerinde
  // goruluyordu, debug'da JIT farkli cozumleme yaptigi icin sorun cikmiyordu.
  if (!project.contains('-Wl,-export_dynamic')) {
    failures.add(
      'Runner hedefinde -Wl,-export_dynamic yok: SQLCipher simgeleri dlsym '
      'icin disa aktarilmaz ve sistem libsqlite3 ile karisir',
    );
  }
  if (!swift.contains('SQLCipherRuntime.ensureLinked()')) {
    failures.add(
      'AppDelegate SQLCipherRuntime.ensureLinked cagirmiyor; baglayici '
      'basvurulmayan statik kutuphaneyi atabilir',
    );
  }
  final store = read('lib/src/storage/encrypted_record_store.dart');
  if (!store.contains('OperatingSystem.iOS') ||
      !store.contains('OperatingSystem.macOS')) {
    failures.add(
      'EncryptedRecordStore Apple platformlari icin override etmiyor',
    );
  }
  if (!store.contains('PRAGMA cipher_version')) {
    failures.add('Depo acilisinda SQLCipher dogrulamasi yok');
  }

  // Xcode projesinde tanimsiz nesne kimligi kalmamali: pbxproj elle
  // duzenlendiginde en sik yapilan hata, listeye eklenip bolumu yazilmayan
  // (veya tersi) bir kimliktir ve Xcode projeyi hic acmaz.
  final declared = RegExp(
    r'^\t\t([0-9A-F]{24}) /\*',
    multiLine: true,
  ).allMatches(project).map((match) => match[1]!).toSet();
  final referenced = RegExp(
    r'^\t{3,4}([0-9A-F]{24}) /\*',
    multiLine: true,
  ).allMatches(project).map((match) => match[1]!).toSet();
  final dangling = referenced.difference(declared);
  if (dangling.isNotEmpty) {
    failures.add('project.pbxproj icinde tanimsiz nesne kimligi: $dangling');
  }

  final firebase = read('lib/src/push/push_service.dart');
  if (!firebase.contains('SECURECHAT_FIREBASE_IOS_APP_ID') ||
      !firebase.contains("iosBundleId: 'com.elcim.app'")) {
    failures.add('Explicit iOS Firebase configuration contract eksik');
  }

  final tests = read('ios/RunnerTests/RunnerTests.swift');
  if (!tests.contains('testPrivateFilePolicy') ||
      tests.contains('testExample()')) {
    failures.add('RunnerTests halen gercek native privacy testi icermiyor');
  }

  final plugins =
      RegExp(r'\[([A-Za-z0-9_]+) registerWithRegistrar:')
          .allMatches(read('ios/Runner/GeneratedPluginRegistrant.m'))
          .map((match) => match[1]!)
          .toList()
        ..sort();

  final result = failures.isEmpty ? 'PASS' : 'FAIL';
  final report = StringBuffer()
    ..writeln('# iOS Privacy ve Build Readiness Audit')
    ..writeln()
    ..writeln('Bu dosya `dart tool/audit_ios_readiness.dart` ile uretilir.')
    ..writeln(
      'Linux uzerinde statik sozlesmeyi kanitlar; Xcode derlemesi yerine gecmez.',
    )
    ..writeln()
    ..writeln('## Sonuc')
    ..writeln()
    ..writeln('- Statik readiness: **$result**')
    ..writeln('- Dart native method sayisi: ${dartMethods.length}')
    ..writeln(
      '- iOS method eslesmesi: ${iosExpected.length - iosMissing.length}/${iosExpected.length}',
    )
    ..writeln(
      '- Android method eslesmesi: ${androidExpected.length - androidMissing.length}/${androidExpected.length}',
    )
    ..writeln('- Kayitli iOS plugin sayisi: ${plugins.length}')
    ..writeln('- Minimum deployment target: iOS 15.0')
    ..writeln()
    ..writeln('## Gizlilik kararlari')
    ..writeln()
    ..writeln(
      '- Yeni oturumda notification preview ve last-seen paylasimi kapali baslar.',
    )
    ..writeln(
      '- App switcher goruntusu native opak overlay ile otomatik kapatilir.',
    )
    ..writeln(
      '- iOS sohbet ve medya ekranları açılırken yerel yakalama maskesi kurulur. Kaydedilen görüntü fiziksel iPhone üzerinde doğrulanmalıdır.',
    )
    ..writeln(
      '- Rehberden yalniz ad ve telefon okunur; contact thumbnail alinmaz.',
    )
    ..writeln(
      '- Native open/share yalniz `Application Support/media` ve `crash_logs` altindaki normal dosyalari kabul eder; symlink escape reddedilir.',
    )
    ..writeln(
      '- Gizli önizlemede yalnız doğrulanmış yerel rehber adı gösterilir. CallKit sistemin Son Aramalar listesine kaydeder.',
    )
    ..writeln(
      '- Privacy manifest tracking=false, app-functionality veri kategorileri ve app-container file metadata icin `C617.1` ve gecen sure olcumu icin `35F9.1` beyanini tasir.',
    )
    ..writeln()
    ..writeln('## Platform davranisi')
    ..writeln()
    ..writeln(
      '- Background maintenance ve sender-key rotation kimlikleri Dart, Info.plist ve AppDelegate katmanlarinda aynidir.',
    )
    ..writeln(
      '- iOS scheduled-message calisma zamani BGTaskScheduler tarafindan garanti edilmez. Mesaj/plani servera birakmak gizlilik hedefiyle reddedildigi icin cihaz, izin verilen ilk background/foreground firsatinda gonderir.',
    )
    ..writeln(
      '- Push payload generic wake-up bilgisidir; mesaj, gonderen, grup veya preview tasimaz.',
    )
    ..writeln(
      '- `GoogleService-Info.plist` zorunlu kaynak dosyasi yapilmadi; Firebase explicit `FirebaseOptions` ve secret olmayan build-time iOS app ID ile kurulur.',
    )
    ..writeln()
    ..writeln('## Mac/Codemagic zorunlu kapisi')
    ..writeln()
    ..writeln(
      '1. Apple signing team, App ID, push capability ve provisioning profile ayarlanir.',
    )
    ..writeln(
      '2. `SECURECHAT_FIREBASE_IOS_APP_ID` build-time define saglanir; APNs key Firebase projesine yuklenir.',
    )
    ..writeln(
      '3. `tool/verify_ios_on_macos.sh` calistirilir; plist lint, analyze, tum Flutter testleri, unsigned iOS release compile ve Runner XCTest gecmeden release alinmaz.',
    )
    ..writeln(
      '4. Xcode Organizer privacy report ile app + plugin manifest birlesimi incelenir; App Store Connect beyanlari bu rapor ve production retention politikasiyla esit tutulur.',
    )
    ..writeln(
      '5. iOS terminated-state incoming call wake-up icin PushKit/VoIP capability ve server APNs VoIP gonderimi halen dis provisioning/deployment girdisidir; normal APNs wake-up CallKit icin garanti sayilmaz.',
    )
    ..writeln()
    ..writeln('## Kayitli pluginler')
    ..writeln()
    ..writeln(plugins.map((plugin) => '- `$plugin`').join('\n'))
    ..writeln()
    ..writeln('## Resmi Apple dayanaklari')
    ..writeln()
    ..writeln(
      '- https://developer.apple.com/documentation/bundleresources/privacy-manifest-files',
    )
    ..writeln(
      '- https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api',
    )
    ..writeln(
      '- https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/',
    )
    ..writeln()
    ..writeln('## Hatalar')
    ..writeln()
    ..writeln(
      failures.isEmpty ? '- Yok.' : failures.map((e) => '- $e').join('\n'),
    );

  return IosReadinessResult(List.unmodifiable(failures), report.toString());
}

Set<String> dartChannelMethods(String source) {
  final tokens = _sourceTokens(source);
  final methods = <String>{};
  const invocations = {
    'invokeMethod',
    'invokeMapMethod',
    'invokeListMethod',
    '_invoke',
  };
  for (var i = 0; i < tokens.length; i++) {
    if (!invocations.contains(tokens[i])) continue;
    var next = i + 1;
    if (next < tokens.length && tokens[next] == '<') {
      var depth = 0;
      do {
        if (tokens[next] == '<') depth++;
        if (tokens[next] == '>') depth--;
        next++;
      } while (next < tokens.length && depth > 0);
    }
    if (next + 1 >= tokens.length || tokens[next] != '(') continue;
    final literal = _stringValue(tokens[next + 1]);
    if (literal != null) methods.add(literal);
  }
  return methods;
}

Set<String> swiftChannelMethods(String source) {
  final tokens = _sourceTokens(source);
  final methods = <String>{};
  for (var i = 0; i + 4 < tokens.length; i++) {
    if (tokens[i] != 'switch' ||
        tokens[i + 1] != 'call' ||
        tokens[i + 2] != '.' ||
        tokens[i + 3] != 'method' ||
        tokens[i + 4] != '{')
      continue;
    var depth = 1;
    for (i += 5; i < tokens.length && depth > 0; i++) {
      if (tokens[i] == '{') depth++;
      if (tokens[i] == '}') depth--;
      if (depth != 1 || tokens[i] != 'case') continue;
      // Only direct cases of switch call.method are channel methods. Nested
      // cue switches and other native enums must not expand the contract.
      for (var next = i + 1; next < tokens.length; next++) {
        final value = _stringValue(tokens[next]);
        if (value == null) break;
        if (next + 1 >= tokens.length) break;
        final separator = tokens[next + 1];
        if (separator != ':' && separator != ',') break;
        methods.add(value);
        if (separator == ':') break;
        next++;
      }
    }
    i--;
  }
  return methods;
}

String? _stringValue(String token) {
  if (token.startsWith('r')) token = token.substring(1);
  if (token.startsWith('"') || token.startsWith("'")) {
    return token.substring(1, token.length - 1);
  }
  return null;
}

// Small lexical scanner shared by the Dart and Swift contract checks. Keep
// strings atomic and skip comments before interpreting braces or invocations.
List<String> _sourceTokens(String source) {
  final tokens = <String>[];
  final identifier = RegExp(r'[a-zA-Z0-9_$]');
  for (var i = 0; i < source.length;) {
    final start = i;
    if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i);
      i = end < 0 ? source.length : end;
    } else if (source.startsWith('/*', i)) {
      var depth = 1;
      i += 2;
      while (i < source.length && depth > 0) {
        if (source.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (source.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
    } else if (source[i].trim().isEmpty) {
      i++;
    } else {
      final raw =
          source[i] == 'r' &&
          i + 1 < source.length &&
          (source[i + 1] == '"' || source[i + 1] == "'");
      if (raw) i++;
      if (source[i] == '"' || source[i] == "'") {
        final quote = source[i];
        final delimiter = source.startsWith(quote * 3, i) ? quote * 3 : quote;
        i += delimiter.length;
        while (i < source.length) {
          if (!raw && source[i] == r'\') {
            i = (i + 2).clamp(0, source.length);
          } else if (source.startsWith(delimiter, i)) {
            i += delimiter.length;
            break;
          } else {
            i++;
          }
        }
      } else if (identifier.hasMatch(source[i])) {
        while (i < source.length && identifier.hasMatch(source[i])) {
          i++;
        }
      } else {
        i++;
      }
      tokens.add(source.substring(start, i));
    }
  }
  return tokens;
}
