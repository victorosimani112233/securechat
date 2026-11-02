package com.securechat.signaling

import io.micrometer.core.instrument.Counter
import io.micrometer.core.instrument.MeterRegistry
import io.micrometer.core.instrument.binder.jvm.ClassLoaderMetrics
import io.micrometer.core.instrument.binder.jvm.JvmGcMetrics
import io.micrometer.core.instrument.binder.jvm.JvmMemoryMetrics
import io.micrometer.core.instrument.binder.jvm.JvmThreadMetrics
import io.micrometer.core.instrument.binder.system.ProcessorMetrics
import io.micrometer.prometheus.PrometheusConfig
import io.micrometer.prometheus.PrometheusMeterRegistry

/** Closed, identity-free labels: never accept a token, account ID or message type. */
internal enum class PushDiagnosticStage(val label: String) {
    REGISTRATION_HINTED("registration_hinted"),
    REGISTRATION_KEYLESS("registration_keyless"),
    NOT_OPERATIONAL("wake_not_operational"),
    REGISTRATION_UNAVAILABLE("wake_registration_unavailable"),
    LOOKUP_FAILED("wake_lookup_failed"),
    RATE_LIMITED("wake_rate_limited"),
    HINT_MISSING("wake_hint_missing"),
    ACCEPTED_HINTED("wake_accepted_hinted"),
    ACCEPTED_KEYLESS("wake_accepted_keyless"),
    SEND_FAILED("wake_failed"),
}

/**
 * Prometheus metrics — `/metrics` endpoint'ine expose edilir.
 *
 * Kayitlar:
 *   - JVM (memory, GC, threads, classloader)
 *   - System (CPU, processor count)
 *   - Custom: WS connections, messages, fanout, FCM, auth events
 */
object Metrics {

    val registry: PrometheusMeterRegistry = PrometheusMeterRegistry(PrometheusConfig.DEFAULT).apply {
        // JVM ve system metrik'leri
        ClassLoaderMetrics().bindTo(this)
        JvmMemoryMetrics().bindTo(this)
        JvmGcMetrics().bindTo(this)
        JvmThreadMetrics().bindTo(this)
        ProcessorMetrics().bindTo(this)
    }

    // --- Custom counter'lar ---

    val wsConnections: Counter = Counter.builder("securechat_ws_connections_total")
        .description("Toplam WebSocket baglanti sayisi")
        .register(registry)

    val wsAuthFailures: Counter = Counter.builder("securechat_ws_auth_failures_total")
        .description("WebSocket auth fail sayisi (token missing/invalid/mismatch)")
        .register(registry)

    val messagesRouted: Counter = Counter.builder("securechat_messages_routed_total")
        .description("WebSocket uzerinden iletilen mesaj sayisi")
        .register(registry)

    val messagesQueued: Counter = Counter.builder("securechat_messages_queued_total")
        .description("Offline kuyruga eklenen mesaj sayisi")
        .register(registry)

    /**
     * Alici ACK gonderdigi an Redis'ten silinen ciphertext sayisi.
     *
     * `messagesQueued` ile farki, sunucuda kac sifreli kopyanin hala
     * bekledigini gosterir; kalici bir birikme ACK akisinda bir sorun oldugu
     * anlamina gelir.
     */
    val messagesAcknowledged: Counter = Counter.builder("securechat_messages_delivery_total")
        .description("Alici ACK'i sonrasi Redis'ten silinen ciphertext sayisi")
        .tag("result", "acknowledged")
        .register(registry)

    /**
     * Alicinin kuyrugu dolu oldugu icin reddedilen mesaj sayisi.
     *
     * Bekleyen mesajlari silmek yerine yeni mesaji reddettigimiz icin bu
     * sayacin artmasi, ya gercek bir yogunluk ya da bir kuyruk doldurma
     * girisimi demektir.
     */
    val messagesQueueRejected: Counter = Counter.builder("securechat_messages_delivery_total")
        .description("Kuyruk sinirlari nedeniyle reddedilen mesaj sayisi")
        .tag("result", "queue_full")
        .register(registry)

    /** Yeni cihaza kimlik degistirerek yapilan hesap kurtarmalari (kimliksiz sayac). */
    val recoveryReplacements: Counter = Counter.builder("securechat_recovery_replacements_total")
        .description("Account recoveries that replaced the device identity")
        .register(registry)

    val attachmentUploads: Counter = Counter.builder("securechat_attachment_uploads_total")
        .description("Yuklenen sifreli ek sayisi")
        .register(registry)

    val groupFanouts: Counter = Counter.builder("securechat_group_fanouts_total")
        .description("Grup mesaj fanout sayisi")
        .register(registry)

    val fcmPushes: Counter = Counter.builder("securechat_fcm_pushes_total")
        .description("FCM wake-up push sayisi")
        .tag("status", "sent")
        .register(registry)

    val fcmPushFailures: Counter = Counter.builder("securechat_fcm_pushes_total")
        .description("FCM wake-up push fail sayisi")
        .tag("status", "failed")
        .register(registry)

    private val pushDiagnostics = PushDiagnosticStage.entries.associateWith { stage ->
        Counter.builder("securechat_fcm_diagnostic_total")
            .description("Aggregate push pipeline outcomes, without identity or per-event timestamps")
            .tag("stage", stage.label)
            .register(registry)
    }

    internal fun recordPushDiagnostic(stage: PushDiagnosticStage) {
        pushDiagnostics.getValue(stage).increment()
    }

    /**
     * APNs VoIP push sonuclari.
     *
     * FCM'in `PushDiagnosticStage` enum'una eklenmedi: o enum'un boyutu
     * testlerde assert ediliyor ve FCM teshis sozlesmesi ayri kalmali.
     */
    fun apnsVoipPushes(outcome: String): Counter =
        Counter.builder("securechat_apns_voip_pushes_total")
            .tag("outcome", outcome)
            .description("APNs VoIP wake-up push sonuclari")
            .register(registry)

    val authRegistrations: Counter = Counter.builder("securechat_auth_registrations_total")
        .description("Yeni kullanici kayit sayisi")
        .register(registry)

    val authLogouts: Counter = Counter.builder("securechat_auth_logouts_total")
        .description("Logout sayisi")
        .register(registry)

    val otpRequests: Counter = Counter.builder("securechat_otp_requests_total")
        .description("OTP istegi sayisi")
        .register(registry)

    val otpVerifications: Counter = Counter.builder("securechat_otp_verifications_total")
        .description("OTP basarili dogrulama sayisi")
        .tag("result", "success")
        .register(registry)

    val otpFailures: Counter = Counter.builder("securechat_otp_verifications_total")
        .description("OTP basarisiz dogrulama sayisi")
        .tag("result", "failed")
        .register(registry)

    /** Aktif WebSocket connection sayisini gostergesi (gauge) — ConnectionManager set eder. */
    /**
     * Kimlik icermeyen guvenlik olayi sayaclarini metrics yuzeyine baglar.
     *
     * Sayac degerleri yalniz olay turu -> toplam sayidir; kullanici, IP veya
     * zaman damgasi tasimaz. Metrics yuzeyi zaten bearer korumalidir.
     */
    fun registerAuditCounters() {
        io.micrometer.core.instrument.Gauge
            .builder("securechat_security_events_total") { AuditLog.snapshot().values.sum() }
            .description("Kimliksiz guvenlik olayi sayaci toplami")
            .register(registry)
    }

    /** Belirli bir olay turunun anlik degeri. */
    fun registerAuditCounter(eventType: String) {
        io.micrometer.core.instrument.Gauge
            .builder("securechat_security_event") { AuditLog.count(eventType).toDouble() }
            .tag("event", eventType)
            .register(registry)
    }

    fun registerOnlineUsersGauge(supplier: () -> Int) {
        io.micrometer.core.instrument.Gauge.builder("securechat_online_users", supplier) { it().toDouble() }
            .description("Anlik aktif WebSocket baglantisi")
            .register(registry)
    }
}
