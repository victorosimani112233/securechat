package com.securechat.signaling

import com.securechat.signaling.db.Database
import com.securechat.signaling.db.RedisManager
import io.ktor.server.application.*
import io.ktor.server.engine.*
import io.ktor.server.netty.*
import io.ktor.server.plugins.contentnegotiation.*
import io.ktor.serialization.kotlinx.json.*
import io.ktor.server.websocket.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import org.slf4j.LoggerFactory
import java.time.Duration
import java.util.concurrent.atomic.AtomicBoolean

private val log = LoggerFactory.getLogger("Application")

/** Sunucu kapanma surecinde mi */
val isShuttingDown = AtomicBoolean(false)

/** Maksimum es zamanli WebSocket baglanti sayisi */
const val MAX_CONNECTIONS = 6000

/** Graceful shutdown drain suresi (saniye) — env ile override edilebilir */
private val SHUTDOWN_DRAIN_SECONDS = System.getenv("SHUTDOWN_DRAIN_SECONDS")?.toLongOrNull() ?: 30L

/** Netty event-loop boyutlari — uygulama isi tasimazlar. */
private val NETTY_CONNECTION_GROUP =
    (Runtime.getRuntime().availableProcessors() / 2 + 1).coerceAtLeast(2)
private val NETTY_WORKER_GROUP =
    (Runtime.getRuntime().availableProcessors() / 2 + 1).coerceAtLeast(2)
private val NETTY_CALL_GROUP =
    Runtime.getRuntime().availableProcessors().coerceAtLeast(4)

fun main() {
    val port = System.getenv("PORT")?.toIntOrNull() ?: 8080
    val host = System.getenv("HOST") ?: "0.0.0.0"

    // Hangi profilde calistigi ilk satirda ve tek anlamli bicimde gorunur;
    // bir gelistirme profilinin yanlislikla disari acilmasi ancak boyle fark
    // edilir.
    log.info("[Profile] {}", DeploymentProfile.describe())

    // Fail before opening a socket if privacy keys or retention bounds are
    // absent/unsafe. Logging uses the same mandatory redaction boundary.
    ProductionDeploymentPolicy.validate()
    // Artefaktin kaynagi kanitlanamiyorsa production baslamaz.
    BuildManifest.validate()
    ServerPrivacy.initialize()
    PurposeSeparatedSecrets.validate()
    PrivateDirectory.initialize()
    MetricsAccess.initialize()
    // Hatali admin token'i istek aninda degil baslangicta patlasin.
    AbuseReports.initialize()
    ReviewDemo.initialize()

    log.info("=== SecureChat Signaling Server ===")
    log.info("Signaling listener baslatiliyor")

    // GUVENLIK: TURN_SECRET eksik veya zayifsa listener acilmadan fail-fast.
    SecretPolicy.requireStrong("TURN_SECRET", SecretSource.required("TURN_SECRET"))

    // GUVENLIK: JWT_SECRET zorunlu — bos olamaz, fail-fast
    AuthService.initialize()
    // Credential iptali PostgreSQL'de tutulur; Redis kaybi iptal edilmis bir
    // token'i geri getiremez.
    CredentialState.initialize()
    // Registration is fail-closed: no SMTP means no server startup, never an
    // implicit OTP bypass.
    EmailService.initialize()

    // PostgreSQL baglantisi
    Database.init()
    Database.ensureSchema()

    // Redis baglantisi
    RedisManager.init()
    RedisManager.requireMemoryOnly()
    // Yatay olceklemede credential iptalini butun instance'lara yay/dinle.
    CredentialState.startInvalidationSubscriber()

    // Health check
    val dbOk = Database.isHealthy()
    val redisOk = RedisManager.isHealthy()
    log.info("[Health] PostgreSQL: {}, Redis: {}",
        if (dbOk) "OK" else "FAIL",
        if (redisOk) "OK" else "FAIL")
    if (!dbOk || !redisOk) {
        log.error("Baslangic dependency health check basarisiz; listener acilmayacak")
        Database.close()
        RedisManager.close()
        throw IllegalStateException("PostgreSQL ve Redis production icin zorunludur")
    }

    val fcmTokenStore = FcmTokenStore()
    // APNs VoIP token'lari ayri tabloda durur; store, gonderici
    // yapilandirilmis olmasa da kurulur ki kayit, hesap silme ve retention
    // yollari tek bir koda bagli olsun.
    val apnsVoipTokenStore = ApnsVoipTokenStore()
    // `.p8` anahtari yoksa null doner ve iOS aramalari yalniz uygulama
    // baglantiliyken calar. Yarim yapilandirma burada hata verir.
    val apnsVoipPushSender = ApnsVoipPushSender.fromEnvironment()
    val fcmPushSender = FcmPushSender(fcmTokenStore, apnsVoipTokenStore, apnsVoipPushSender)
    log.info(
        "[FCM] Push contract ready; contract={}; diagnostics={}; operational={}; voip={}",
        FcmPushSender.PUSH_CONTRACT,
        FcmPushSender.DIAGNOSTIC_REVISION,
        fcmPushSender.isOperational,
        fcmPushSender.isVoipOperational,
    )
    val connectionManager = ConnectionManager(fcmPushSender)
    val userRegistry = UserRegistry()
    PrivacyRetentionWorker.start(fcmTokenStore, apnsVoipTokenStore) {
        connectionManager.closeAllConnections()
    }
    val attachmentStore = AttachmentStore.fromEnvironment()
    // Suresi dolan sifreli ekler saatte bir silinir.
    java.util.Timer("attachment-retention", true).scheduleAtFixedRate(
        object : java.util.TimerTask() {
            override fun run() {
                runCatching { attachmentStore.purgeExpired() }.onFailure {
                    log.error("[Attachment] Retention cleanup failed: {}", it.javaClass.simpleName)
                }
            }
        },
        0L,
        60 * 60 * 1000L,
    )

    val server = embeddedServer(
        Netty,
        port = port,
        host = host,
        configure = {
            // Event-loop'lar yalniz ag olaylari icindir; uygulama isi
            // BlockingIo havuzunda calisir. Varsayilanlar acikca yazilir ki
            // ileride bir degisiklik gozden kacmasin.
            connectionGroupSize = NETTY_CONNECTION_GROUP
            workerGroupSize = NETTY_WORKER_GROUP
            callGroupSize = NETTY_CALL_GROUP
            // Yavas veya yarim birakilmis istekler thread tutmasin.
            requestQueueLimit = 32
            responseWriteTimeoutSeconds = 30
        },
    ) {
        signalingModule(
            connectionManager,
            userRegistry,
            fcmTokenStore,
            fcmPushSender,
            attachmentStore,
            apnsVoipTokenStore,
        )

        // Graceful shutdown hook
        Runtime.getRuntime().addShutdownHook(Thread {
            log.info("[SHUTDOWN] SIGTERM alindi — graceful shutdown baslatiliyor...")
            isShuttingDown.set(true)

            runBlocking {
                // 1. Tum aktif client'lara SERVER_SHUTDOWN mesaji gonder
                connectionManager.broadcastServerShutdown()

                // 2. Mesaj drain suresi
                log.info("[SHUTDOWN] Mesaj drain bekleniyor ({}sn)...", SHUTDOWN_DRAIN_SECONDS)
                delay(SHUTDOWN_DRAIN_SECONDS * 1000)

                // 3. Baglantilari kapat
                connectionManager.closeAllConnections()

                // 4. DB/Redis kapat
                PrivacyRetentionWorker.stop()
                Database.close()
                RedisManager.close()
                log.info("[SHUTDOWN] Graceful shutdown tamamlandi")
            }
        })
    }

    server.start(wait = true)
}

/**
 * Sunucu modulu.
 *
 * Route'lar ve pluginler `main()` icindeki `embeddedServer` lambda'sinda
 * duruyordu; uctan uca bir test ayni yapilandirmayi ancak kopyalayarak
 * kurabilirdi — yani test ettigi sey production yapilandirmasi olmazdi.
 * Modul burada ayri durur ve iki taraf da ayni fonksiyonu kullanir.
 */
fun Application.signalingModule(
    connectionManager: ConnectionManager,
    userRegistry: UserRegistry,
    fcmTokenStore: FcmTokenStore,
    fcmPushSender: FcmPushSender,
    attachmentStore: AttachmentStore? = null,
    apnsVoipTokenStore: ApnsVoipTokenStore? = null,
) {
    // Bloklayan PostgreSQL/Redis cagrilari Netty event-loop'unda calisirsa
    // es zamanlilik cekirdek sayisiyla sinirlanir ve ayni thread'leri
    // paylasan WebSocket I/O'su da beklemeye girer. Butun cagri isleme zinciri
    // ayrilmis blocking havuzuna kaydirilir; event-loop yalniz ag olaylarini
    // surer. Bu, her route ve WebSocket oturumunu tek noktadan kapsar.
    intercept(ApplicationCallPipeline.Setup) {
        withContext(BlockingIo.dispatcher) { proceed() }
    }

    // Butun yanitlara guvenlik basliklari (harici tarama bulgusu).
    install(SecurityHeaders)

    install(ContentNegotiation) {
        json(Json {
            ignoreUnknownKeys = true
            prettyPrint = false  // Production: prettyPrint kapali — bandwidth tasarrufu
        })
    }
    install(WebSockets) {
        // Donmus bir iOS uygulamasini YALNIZ bu yakalar.
        //
        // iOS arka plandaki uygulamayi donduruyor; TCP baglantisi acik
        // kaliyor, sunucunun yazmasi BASARILI donuyor ve veri cekirdek
        // tamponunda bekliyor. Pong'u uygulama katmani uretir, cekirdek
        // uretmez; donmus uygulama pong gondermez. Yani pong'un gelmemesi
        // "uygulama donmus" demenin tek guvenilir yolu.
        //
        // 60/90 saniyeyken sunucu olu soketi en kotu 90 saniye canli
        // sayiyordu ve o pencerede gelen her arama teklifi okunmayan bir
        // sokete yazilip kayboluyordu: telefon hic calmiyor, Dart teklifi
        // hic gormedigi icin kabul/reddet de karsi tarafa gidemiyordu
        // (2026-11-05 cihaz olcumu: uyandirmadan 80 saniye sonra uc teklif
        // birden geldi). Pencere 20 saniyeye iniyor.
        //
        // Istemcinin kendi ping araligi 20 saniye, yani saglikli bir
        // istemci bu sure icinde zaten trafik uretiyor.
        pingPeriod = Duration.ofSeconds(15)
        timeout = Duration.ofSeconds(20)
        // GUVENLIK (M14 fix): 256 KB frame limit — saldirgan tek frame ile RAM tuketmesin.
        // Tek otoritatif limit; WebSocketRoutes.kt'de MAX_MESSAGE_BYTES ayni deger.
        // SDP Offer ~10 KB, encrypted envelope ~64 KB, file_transfer chunk 128 KB — limit yeterli.
        maxFrameSize = 256L * 1024L
        masking = false
    }

    // Metrics: online users gauge ConnectionManager'a bagla
    Metrics.registerOnlineUsersGauge { connectionManager.getOnlineCount() }
    // Kimliksiz guvenlik sayaclari metrics'e baglanmazsa `logging=none`
    // altinda hicbir yerde gorunmezdi.
    Metrics.registerAuditCounters()
    for (event in listOf(
        "WS_AUTH_INVALID",
        "WS_AUTH_MISMATCH",
        "WS_AUTH_TOKEN_IN_QUERY",
        "AUTH_REFRESH_REUSE",
        "AUTH_REFRESH_LOST_RESPONSE_REDEEMED",
        "REGISTER_GRANT_REPLAY",
        "RATE_LIMIT_HIT",
        "ROUTE_UNKNOWN_RECIPIENT",
        "GROUP_CALL_CAPACITY_REACHED",
        "ACCOUNT_DELETE_RESIDUAL",
        "PREKEY_UPLOAD_REJECTED",
    )) {
        Metrics.registerAuditCounter(event)
    }

    configureWebSocket(connectionManager, userRegistry)
    configureRoutes(
        connectionManager,
        userRegistry,
        fcmTokenStore,
        fcmPushSender,
        attachmentStore,
        apnsVoipTokenStore,
    )
}
