package com.securechat.signaling

import com.google.auth.oauth2.GoogleCredentials
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.ApnsConfig
import com.google.firebase.messaging.ApsAlert
import com.google.firebase.messaging.Aps
import com.google.firebase.messaging.AndroidConfig
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingException
import com.google.firebase.messaging.Message
import com.google.firebase.messaging.MessagingErrorCode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.FileInputStream
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import org.slf4j.LoggerFactory

private val log = LoggerFactory.getLogger("FcmPushSender")

/**
 * Firebase Cloud Messaging uzerinden data-only push mesaji gonderen sinif.
 *
 * GUVENLIK: Mesaj icerigi (envelope, sdp, icerik) ASLA FCM payload'ina eklenmez.
 * FCM sadece "yeni mesaj var, uyan" sinyali gonderir. Gercek mesaj icerigini
 * cihaz WebSocket uzerinden offline kuyruktan ceker.
 *
 * Rate-limit: Ayni kullaniciya 3 saniyede birden fazla push gonderilmez.
 */
class FcmPushSender private constructor(
    /**
     * Bu sinifin token deposundan ihtiyaci olan tek yetenek. Dar kontrat,
     * push kapisinin veritabani olmadan da dogrulanabilmesini saglar.
     */
    private val registrationLookup: (String) -> FcmTokenStore.DeviceRegistration?,
    /** Gecersiz oldugu FCM tarafindan bildirilen token'i siler. */
    private val tokenRemover: (String, String) -> Unit,
    /**
     * Servis hesabi dosyasinin yolu. Testler basarisiz baslatma yolunu
     * ancak bu deger disaridan verilebildiginde dogrulayabilir.
     */
    serviceAccountPath: String?,
    private val messageSender: ((Message) -> Unit)? = null,
    /**
     * Alicinin PushKit cihaz tokeni; yoksa null.
     *
     * Arama sinyalleri iOS'ta FCM ile calmıyor: Firebase Admin
     * `apns-push-type: voip` uretemiyor ve `background` push kapatilmis bir
     * uygulamaya teslim edilmiyor. Bu yuzden cagri uyandirmasi, kaydi varsa,
     * Apple'a dogrudan gider; mesaj uyandirmasi FCM'de kalir.
     */
    private val voipRegistrationLookup: (String) -> FcmTokenStore.DeviceRegistration? = { null },
    /** Apple token'i reddettiginde (`TOKEN_INVALID`) kaydi dusurur. */
    private val voipTokenRemover: (String, String) -> Unit = { _, _ -> },
    private val voipSender: ApnsVoipPushSender? = null,
) {
    constructor(
        tokenStore: FcmTokenStore,
        serviceAccountPath: String? = System.getenv("FIREBASE_SERVICE_ACCOUNT_PATH"),
    ) : this(
        { userId -> tokenStore.getRegistration(userId) },
        tokenStore::removeRejectedToken,
        serviceAccountPath,
    )

    /**
     * Uretim kurulumu: FCM tasimasi + (yapilandirilmissa) APNs VoIP tasimasi.
     *
     * VoIP gondericisi null olabilir — `.p8` anahtari yoksa sunucu yine
     * calisir, iOS aramalari yalniz uygulama on planda ya da baglantiliyken
     * calar. Yarim yapilandirma `ApnsVoipPushSender.fromEnvironment` icinde
     * zaten reddediliyor.
     */
    internal constructor(
        tokenStore: FcmTokenStore,
        apnsVoipTokenStore: ApnsVoipTokenStore?,
        apnsVoipPushSender: ApnsVoipPushSender?,
        serviceAccountPath: String? = System.getenv("FIREBASE_SERVICE_ACCOUNT_PATH"),
    ) : this(
        { userId -> tokenStore.getRegistration(userId) },
        tokenStore::removeRejectedToken,
        serviceAccountPath,
        null,
        { userId -> apnsVoipTokenStore?.getRegistration(userId) },
        { userId, rejected -> apnsVoipTokenStore?.removeRejectedToken(userId, rejected) },
        apnsVoipPushSender,
    )


    private var initialized = false
    private val pushHintCipher = PushHintCipher()
    private val alertRandom = SecureRandom()

    // Rate-limit: userId -> son push zamani (ms) — normal mesajlar icin
    private val lastPushTime = ConcurrentHashMap<String, Long>()

    // Rate-limit: userId -> son CALL push zamani (ms) — normal mesajlardan bagimsiz
    // Sebep: delivery_receipt/message_reaction gibi tipler ayni 3sn icinde gelirse
    // SDP Offer push'u rate-limit'e takilip "incoming_call" yerine bildirim gosteriliyordu
    private val lastCallPushTime = ConcurrentHashMap<String, Long>()

    // A control wake has an 'm' hint and must not suppress the next 'c' hint.
    private val lastCallControlPushTime = ConcurrentHashMap<String, Long>()

    // Arama sinyali tipleri — kendi rate-limit map'ini kullanir
    // Push gonderilmemesi gereken gecici sinyal tipleri
    private val transientTypes = setOf(
        "typing_indicator",
        "presence_update",
        "audio_data",
        "video_data"
    )

    /** Zamanlama haritalarindan suresi gecmis girdileri atar. */
    private fun pruneRateLimitMaps(now: Long) {
        if (now - lastPrune < PRUNE_INTERVAL_MS) return
        lastPrune = now
        for (map in listOf(lastPushTime, lastCallPushTime, lastCallControlPushTime)) {
            map.entries.removeIf { now - it.value > PRUNE_AFTER_MS }
        }
    }

    @Volatile
    private var lastPrune = 0L
    private val PRUNE_INTERVAL_MS = 60_000L
    private val PRUNE_AFTER_MS = 10 * 60_000L

    /** Baslatma denendi ve basarisiz olduysa hata sinifi. */
    @Volatile
    var initializationError: String? = null
        private set

    /** Push gercekten kullanilabilir durumda mi. */
    val isOperational: Boolean get() = initialized

    /** iOS cagri uyandirmasi icin dogrudan APNs yolu kurulu mu. */
    val isVoipOperational: Boolean get() = voipSender != null

    init {
        try {
            if (messageSender != null) {
                initialized = true
            } else if (serviceAccountPath != null) {
                val options = FirebaseOptions.builder()
                    .setCredentials(GoogleCredentials.fromStream(FileInputStream(serviceAccountPath)))
                    .build()
                FirebaseApp.initializeApp(options)
                initialized = true
                log.info("[FCM] Firebase Admin SDK basariyla baslatildi")
            } else {
                log.info("[FCM] FIREBASE_SERVICE_ACCOUNT_PATH ayarlanmamis — FCM push devre disi")
            }
        } catch (e: Exception) {
            // Onceki davranista hata yutuluyordu ve health yalniz env
            // path'inin varligina bakip "enabled" diyordu: push hic
            // calismazken sistem saglikli gorunuyordu.
            initializationError = e.javaClass.simpleName
            log.error("[FCM] Firebase baslatma hatasi: ${e.javaClass.simpleName}")
        }
    }

    /**
     * Push gonderilmeli mi — tek karar noktasi.
     *
     * Gecici sinyaller hic push uretmez. ICE candidate ve SDP answer de
     * uretmez: bunlar SDP Offer'den once cikabildigi icin rate-limiter'i
     * yakip asil "incoming_call" push'unu engelliyorlardi; Redis offline
     * kuyrugundan reconnect'te zaten teslim edilirler.
     *
     * Arama sinyalleri ayri bir haritada sayilir, aksi halde ayni 3 saniye
     * icinde gelen bir delivery_receipt cagri push'unu bloklardi.
     *
     * Haritalar ham UUID degil purpose-separated blind index tutar ve
     * periyodik olarak budanir; aksi halde process omru boyunca yalniz
     * buyurlerdi.
     */
    internal fun allowPush(
        recipientId: String,
        messageType: String,
        now: Long = System.currentTimeMillis(),
        silent: Boolean = false,
    ): Boolean {
        if (messageType in transientTypes) return false
        if (messageType in SELF_QUEUED_CALL_TYPES) return false

        val rateLimitMap = when {
            messageType == "call_control" -> lastCallControlPushTime
            messageType in CALL_SIGNAL_TYPES -> lastCallPushTime
            else -> lastPushTime
        }
        val rateKey = ServerPrivacy.blindIndex(if (silent) "push-sync-rate" else "push-rate", recipientId)
        var allowed = false
        rateLimitMap.compute(rateKey) { _, lastTime ->
            if (lastTime != null && now - lastTime < RATE_LIMIT_MS) {
                lastTime
            } else {
                allowed = true
                now
            }
        }
        pruneRateLimitMaps(now)
        return allowed
    }

    /** Yalniz test: zamanlama haritalarindaki girdi sayisi. */
    internal fun rateMapSizes(): Pair<Int, Int> =
        lastPushTime.size to (lastCallPushTime.size + lastCallControlPushTime.size)

    /**
     * Belirtilen kullaniciya wake-up push gonderir.
     * Sadece data payload icerir — bildirim gosterilmez, uygulama uyandirilir.
     *
     * @param recipientId Alici kullanici ID'si
     * @param messageType Mesaj tipi (encrypted_message, sdp_offer, vb.)
     * @return Push basariyla gonderildiyse true
     */
    suspend fun sendWakeUpPush(recipientId: String, messageType: String, silent: Boolean = false): Boolean =
        sendWakeUpPush(recipientId, messageType, silent, null)

    internal suspend fun sendWakeUpPush(recipientId: String, messageType: String, silent: Boolean, soundHint: NotificationSoundHint?, offerRef: String? = null, alertDeadline: Long? = null): Boolean {
        if (!initialized) {
            Metrics.recordPushDiagnostic(PushDiagnosticStage.NOT_OPERATIONAL)
            log.warn("[FCM] Wake skipped; reason=sender_not_operational")
            return false
        }
        if (messageType in transientTypes || messageType in SELF_QUEUED_CALL_TYPES) return false

        // Kapi tek bir cagri icinde en fazla bir kez harcanir. VoIP denemesi
        // basarisiz olup FCM'e dusuldugunde ayni butceyi ikinci kez istemek,
        // yedek yolu her zaman rate limit'e takilmis gosterirdi.
        var gateChecked = false
        var gateAllowed = false
        fun gate(): Boolean {
            if (!gateChecked) {
                gateAllowed = allowPush(recipientId, messageType, silent = silent)
                gateChecked = true
            }
            return gateAllowed
        }

        if (voipSender != null && messageType in VOIP_RING_TYPES) {
            when (sendVoipCallWake(recipientId, messageType, offerRef, ::gate)) {
                VoipWake.DELIVERED -> return true
                // Kayit yok ya da Apple teslim etmedi: FCM yolu denenir.
                // Android alicisi icin tek yol o; iOS'ta ise en azindan
                // uygulama on plandaysa kuyrugu bosaltir.
                VoipWake.UNAVAILABLE -> Unit
                VoipWake.SUPPRESSED -> return false
            }
        }

        val registration = try {
            registrationLookup(recipientId)
        } catch (error: Exception) {
            Metrics.recordPushDiagnostic(PushDiagnosticStage.LOOKUP_FAILED)
            log.warn("[FCM] Wake skipped; reason=registration_lookup_failed; error={}", error.javaClass.simpleName)
            return false
        }
        if (registration == null) {
            Metrics.recordPushDiagnostic(PushDiagnosticStage.REGISTRATION_UNAVAILABLE)
            log.warn("[FCM] Wake skipped; reason=registration_missing_or_expired")
            return false
        }

        // Rate-limit: arama sinyalleri ve normal mesajlar AYRI map'ler kullanir
        // Boylece delivery_receipt/message_reaction gibi normal mesajlar
        // SDP Offer'in incoming_call push'unu bloklayamaz
        // A missing registration must not consume the next registered device's wake.
        if (!gate()) {
            Metrics.recordPushDiagnostic(PushDiagnosticStage.RATE_LIMITED)
            log.debug("[FCM] Wake skipped; reason=rate_limited")
            return false
        }
        val isCallSignal = messageType in CALL_SIGNAL_TYPES
        val now = System.currentTimeMillis()
        val userVisible = !silent && messageType == "encrypted_message" && soundHint?.identifiesUserMessage == true &&
            (alertDeadline == null || alertDeadline > now)
        val alertEvent = if (userVisible) {
            ByteArray(16).also(alertRandom::nextBytes)
                .let { Base64.getUrlEncoder().withoutPadding().encodeToString(it) }
        } else null

        val fcmToken = registration.token
        val pushHintKey = registration.pushHintKey
        if (pushHintKey == null) {
            Metrics.recordPushDiagnostic(PushDiagnosticStage.HINT_MISSING)
            log.warn("[FCM] Ipucu anahtari bulunamadi \u2014 push tursuz gidecek")
        }

        // FCM priority: arama ve mesaj -> HIGH, diger -> NORMAL
        val priority = androidPriorityFor(messageType)
        val ttlMillis = androidTtlMillis(
            isCallSignal = isCallSignal,
            wakeTtlSeconds = if (messageType == "encrypted_message") ServerPrivacy.config.messageAlertTtlSeconds
                else ServerPrivacy.config.offlineQueueTtlSeconds,
        )

        return try {
            // TUM push'lar data-only. Notification payload eklenmez cunku:
            // - Sistem auto-notif gruplanmaz (her mesaj icin ayri jenerik bildirim)
            // - Istemci IncomingMessageHandler.showMessageNotification zaten MessagingStyle +
            //   InboxStyle summary ile sohbet-basina grupluyor
            // - Cift bildirim (jenerik + grouplu) sorununu engeller
            // Data-only HIGH priority push, app process kapali olsa bile onMessageReceived'i
            // tetikler ve WebSocketDrainWorker offline kuyrugu drain eder.
            val messageBuilder = Message.builder()
                .setToken(fcmToken)
                // Push provider sees only a generic wake signal. Sender,
                // conversation, message kind and timestamp are learned after
                // authenticated WebSocket drain on the device.
                .putData("type", "securechat_wake_v2")
                .also { builder ->
                    if (pushHintKey != null) {
                        builder.putData(
                            "k",
                            pushHintCipher.seal(pushHintKey, pushHintKind(messageType)),
                        )
                        if (offerRef != null) {
                            builder.putData(
                                "r",
                                sealPushContext(
                                    pushHintKey,
                                    "elcim.call-reference.v1",
                                    offerRef.toByteArray(Charsets.UTF_8),
                                ),
                            )
                        }
                        log.info("[FCM] Sifreli tur ipucu eklendi")
                    }
                }
                .setAndroidConfig(
                    AndroidConfig.builder()
                        .setPriority(priority)
                        // TTL=0, FCM o anda teslim edemezse wake-up'i hemen
                        // siliyordu. Ciphertext kuyrukta kalirken kapali veya
                        // Doze'daki cihaz bir daha haberdar olmayabiliyordu.
                        .setTtl(ttlMillis)
                        .build()
                )
                // iOS icin explicit APNs yapilandirmasi. Yalniz AndroidConfig
                // kurulmus bir data-only push, kapali/arka plandaki bir iOS
                // istemcisini uyandirmaz.
                .setApnsConfig(
                    ApnsConfig.builder()
                        .also { apns ->
                            if (alertEvent != null) {
                                apns.putCustomData("eid", alertEvent)
                            }
                            if (userVisible && pushHintKey != null && soundHint != null) {
                                apns.putCustomData("es", soundHint.seal(pushHintKey))
                                soundHint.sealReadReference(pushHintKey)?.let { apns.putCustomData("er", it) }
                            }
                        }
                        // Kullaniciya gorunen mesajlar ALERT gider. Apple
                        // `background` push'u kullanicinin kaydirarak
                        // kapattigi uygulamaya HIC teslim etmiyor ve
                        // kalanlari da kisip erteliyor; yani iOS'ta
                        // uygulama kapaliyken mesaj bildirimi yapisal
                        // olarak gelemiyordu. Alert push'u sistemin
                        // kendisi gosterir, uygulamanin kosmasi gerekmez.
                        // Aramalar ayni sorunu PushKit ile cozmustu.
                        .putHeader(
                            "apns-push-type",
                            if (userVisible) "alert" else "background",
                        )
                        // APNs, arka plan bildirimlerinde yalniz priority 5
                        // kabul eder; `background` + `10` kombinasyonu
                        // `BadPriority` ile reddedilir. Onceki deger yuksek
                        // oncelikli turlerde (mesaj, arama, dosya) 10
                        // gonderiyordu, yani tam da uyandirilmasi gereken
                        // durumlarda iOS push'u sessizce hic ulasmiyordu.
                        // Daha dusuk gecikme gerekirse dogru cozum VoIP ya da
                        // alert push'udur, oncelik yukseltmek degil.
                        .putHeader(
                            "apns-priority",
                            if (userVisible) APNS_ALERT_PRIORITY
                            else APNS_BACKGROUND_PRIORITY,
                        )
                        // `0`, APNs'in bir kez deneyip push'u atmasi demek.
                        // Aramalar icin 30 sn verilmisti ama mesajlar `0`da
                        // kalmisti: telefon o anda cevrimdisiyse uyandirma
                        // kayboluyor, ciphertext ise offline kuyrukta TTL
                        // suresince bekliyordu — yani cihaz, duran bir mesaji
                        // hic ogrenemiyordu. AndroidConfig.ttl ayni gerekce
                        // ile zaten duzeltilmisti; APNs saklama suresi de ayni
                        // politikaya hizalanir.
                        .putHeader(
                            "apns-expiration",
                            ((if (userVisible && alertDeadline != null) minOf(now + ttlMillis, alertDeadline) else now + ttlMillis) / 1000).toString(),
                        )
                        // `apns-collapse-id` KULLANILMIYOR.
                        //
                        // Ayni jenerik metni tek bildirime cokertmek, iki
                        // ayri sohbetten gelen iki mesaji BIR mesaj gibi
                        // gosteriyordu; kullanici ikincisinin varligini hic
                        // ogrenmiyordu. Jenerik de olsa her mesaj icin bir
                        // satir dogruyu soyluyor.
                        //
                        // Sohbet basina gercek gruplama sunucudan YAPILAMAZ:
                        // gonderen ve sohbet bilgisi sunucuda yok ve olsa da
                        // push sagalayicisina verilemez. Uygulama kosarken
                        // bunu Dart yapiyor (`threadIdentifier`); kapali
                        // uygulamada ayni seyi yapmanin tek yolu bildirim
                        // uzantisidir (bkz. docs/ARAMA_HATASI.md).
                        .setAps(
                            if (userVisible) {
                                // Metin JENERIK. Sunucu duz metni hic
                                // gormuyor; gonderen ve icerik cihazda,
                                // kimlik dogrulanmis soket bosaltmasindan
                                // sonra ogrenilir. Bildirim uzantisi sadece
                                // cihazdaki ses tercihini uygular.
                                Aps.builder()
                                    .setAlert(
                                        ApsAlert.builder()
                                            .setTitle(APNS_ALERT_TITLE)
                                            .setBody(APNS_ALERT_BODY)
                                            .build(),
                                    )
                                    .setSound("default")
                                    .setMutableContent(true)
                                    .setContentAvailable(true)
                                    .build()
                            } else {
                                // content-available: veri tasiyan sessiz
                                // uyandirma. Alert/badge/sound yok.
                                Aps.builder().setContentAvailable(true).build()
                            },
                        )
                        .build()
                )

            val message = messageBuilder.build()

            if (alertEvent != null) {
                log.info("[FCM] Visible alert decision; event={}; hint={}", alertEvent, pushHintKey != null)
            }
            withContext(Dispatchers.IO) {
                if (messageSender != null) messageSender.invoke(message)
                else FirebaseMessaging.getInstance().send(message)
            }
            if (alertEvent != null) {
                log.info("[FCM] Visible alert provider accepted; event={}", alertEvent)
            }
            log.info("[FCM] Generic wake push gonderildi; hint={}", pushHintKey != null)
            Metrics.recordPushDiagnostic(
                if (pushHintKey != null) PushDiagnosticStage.ACCEPTED_HINTED
                else PushDiagnosticStage.ACCEPTED_KEYLESS,
            )
            true
        } catch (e: Exception) {
            Metrics.recordPushDiagnostic(PushDiagnosticStage.SEND_FAILED)
            if (alertEvent != null) {
                log.info("[FCM] Visible alert provider rejected; event={}", alertEvent)
            }
            log.info("[FCM] Push gonderilemedi: {}", e.javaClass.simpleName)
            // Gecersiz token ise kaldir
            val messagingCode = (e as? FirebaseMessagingException)?.messagingErrorCode
            if (messagingCode != null) {
                log.info("[FCM] Provider failure; code={}", messagingCode.name)
            }
            if (messagingCode == MessagingErrorCode.UNREGISTERED ||
                messagingCode == MessagingErrorCode.INVALID_ARGUMENT
            ) {
                tokenRemover(recipientId, fcmToken)
                log.info("[FCM] Gecersiz token silindi")
            }
            false
        }
    }

    private enum class VoipWake {
        DELIVERED,

        /** Kayit yok ya da Apple teslim etmedi; FCM yolu denenebilir. */
        UNAVAILABLE,

        /** Rate limit: bu uyandirma hic gonderilmemeli. */
        SUPPRESSED,
    }

    /**
     * Cagri uyandirmasini dogrudan APNs'e gonderir.
     *
     * Govde FCM yolundaki ile ayni sozlesmeyi tasir: yalniz `PushHintCipher`
     * ile muhurlenmis tur ipucu. Ipucu anahtari kullanicinin FCM kaydindan
     * okunur — ayni cihaz icin iki ayri sir tutulmaz. Anahtar yoksa push
     * ipucusuz gider; telefon yine calar, istemci turu kuyrugu bosaltinca
     * ogrenir.
     */
    private suspend fun sendVoipCallWake(
        recipientId: String,
        messageType: String,
        offerRef: String?,
        gate: () -> Boolean,
    ): VoipWake {
        val sender = voipSender ?: return VoipWake.UNAVAILABLE
        val voip = try {
            voipRegistrationLookup(recipientId)
        } catch (error: Exception) {
            log.warn("[APNs] VoIP kayit okunamadi: {}", error.javaClass.simpleName)
            null
        } ?: return VoipWake.UNAVAILABLE
        if (!gate()) return VoipWake.SUPPRESSED

        val key = voip.pushHintKey ?: try {
            registrationLookup(recipientId)?.pushHintKey
        } catch (error: Exception) {
            log.warn("[APNs] Ipucu anahtari okunamadi: {}", error.javaClass.simpleName)
            null
        }

        val hint = key?.let { pushHintCipher.seal(it, pushHintKind(messageType)) }
        val ring = if (key != null && offerRef != null)
            sealPushContext(key, "elcim.call-reference.v1", offerRef.toByteArray(Charsets.UTF_8)) else null
        val outcome = withContext(Dispatchers.IO) {
            sender.send(voip.token, hint, VOIP_APNS_EXPIRATION_SECONDS, ring)
        }
        Metrics.apnsVoipPushes(outcome.name).increment()
        log.info("[APNs] VoIP cagri uyandirmasi; outcome={}; hint={}", outcome.name, hint != null)
        return when (outcome) {
            ApnsVoipPushSender.Outcome.DELIVERED -> VoipWake.DELIVERED
            ApnsVoipPushSender.Outcome.TOKEN_INVALID -> {
                // Olu bir satiri tutmak her aramada bosa bir APNs istegi
                // demektir; Apple ayrica surekli reddedilen istekleri
                // kisitlar.
                runCatching { voipTokenRemover(recipientId, voip.token) }
                    .onFailure { log.warn("[APNs] Gecersiz VoIP kaydi silinemedi: {}", it.javaClass.simpleName) }
                VoipWake.UNAVAILABLE
            }
            else -> VoipWake.UNAVAILABLE
        }
    }

    /**
     * Mesaj tipini JSON string'inden parse eder.
     * classDiscriminator = "type" kullanildigi icin "type" alanini okur.
     */
    fun extractMessageType(messageJson: String): String? = MessageTypes.extract(messageJson)

    companion object {
        internal const val PUSH_CONTRACT = "encrypted-hint-v1"
        internal const val DIAGNOSTIC_REVISION = "push-diag-20260922"
        private const val RATE_LIMIT_MS = 3000L

        /**
         * APNs arka plan bildirimlerinde zorunlu oncelik.
         *
         * Apple, `apns-push-type: background` ile yalniz `5` kabul eder;
         * `10` gonderilen istek `BadPriority` ile reddedilir.
         */
        internal const val APNS_BACKGROUND_PRIORITY = "5"

        /**
         * Alert push'unda oncelik 10 gecerli ve dogru: bildirim kullanicinin
         * hemen gormesi gereken bir olayi anlatiyor.
         */
        internal const val APNS_ALERT_PRIORITY = "10"

        /**
         * iOS'ta sistemin KENDISININ gosterdigi bildirime donusen tipler.
         *
         * Yalniz kullaniciya gorunen olaylar: yeni mesaj ve dosya. Arama
         * sinyalleri PushKit'ten gidiyor, kontrol ve gecici tipler hic
         * gorunmemeli.
         */

        /** Jenerik bildirim metni; sunucu icerigi bilmiyor. */
        internal const val APNS_ALERT_TITLE = "ELÇİM"
        internal const val APNS_ALERT_BODY = "Yeni mesaj"
        private const val CALL_PUSH_TTL_MILLIS = 60_000L
        /** Apple VoIP rehberi: yalniz APNs tesliminde saklanmasin (`apns-expiration: 0`). */
        private const val VOIP_APNS_EXPIRATION_SECONDS = 0L

        private val CALL_SIGNAL_TYPES = setOf(
            "sdp_offer",
            "call_control",
            "group_call_invite",
        )

        // PushKit is only for incoming calls. Sending HANGUP/REJECT/ACCEPT
        // as a VoIP push makes iOS report a new call for a control event.
        // Keep CALL_SIGNAL_TYPES for Android priority, TTL and rate limits;
        // controls may still use the ordinary FCM background wake path.
        private val VOIP_RING_TYPES = setOf("sdp_offer", "group_call_invite")

        internal fun androidPriorityFor(messageType: String): AndroidConfig.Priority =
            when (messageType) {
                "encrypted_message", "sdp_offer", "sdp_answer", "ice_candidate",
                "call_control", "group_call_invite", "file_transfer", "prekey_bundle" ->
                    AndroidConfig.Priority.HIGH
                else -> AndroidConfig.Priority.NORMAL
            }

        internal fun androidTtlMillis(
            isCallSignal: Boolean,
            wakeTtlSeconds: Long,
        ): Long = if (isCallSignal) {
            CALL_PUSH_TTL_MILLIS
        } else {
            wakeTtlSeconds * 1_000L
        }

        /**
         * Yalniz test: token deposu olmadan yalniz kapi mantigini kurar.
         * Kapi kararinin veritabanina bagimliligi yoktur.
         */
        internal fun forGateTest(serviceAccountPath: String? = null) =
            FcmPushSender({ null }, { _, _ -> }, serviceAccountPath)

        /**
         * Yalniz test: her iki tasima da sahte, veritabani yok. Hangi yolun
         * secildigi ancak ikisi birden gozlenebildiginde dogrulanabilir.
         */
        internal fun forCallWakeTest(
            registrationLookup: (String) -> FcmTokenStore.DeviceRegistration?,
            voipTokenLookup: (String) -> String?,
            voipHintKey: ByteArray? = null,
            voipTokenRemover: (String, String) -> Unit,
            voipSender: ApnsVoipPushSender?,
            messageSender: (Message) -> Unit,
        ) = FcmPushSender(
            registrationLookup,
            { _, _ -> },
            null,
            messageSender,
            { id -> voipTokenLookup(id)?.let { FcmTokenStore.DeviceRegistration(it, voipHintKey) } },
            voipTokenRemover,
            voipSender,
        )

        /** Captures the real SDK message in tests without credentials or network access. */
        internal fun forDeliveryTest(
            registrationLookup: (String) -> FcmTokenStore.DeviceRegistration?,
            messageSender: (Message) -> Unit,
        ) = FcmPushSender(registrationLookup, { _, _ -> }, null, messageSender)

        internal fun pushHintKind(messageType: String): Char =
            if (messageType == "sdp_offer" || messageType == "group_call_invite") {
                PushHintCipher.CALL_KIND
            } else {
                PushHintCipher.MESSAGE_KIND
            }

        /** Kendi push'unu uretmeyen, kuyruktan teslim edilen arama sinyalleri. */
        private val SELF_QUEUED_CALL_TYPES = setOf("ice_candidate", "sdp_answer")
    }
}
