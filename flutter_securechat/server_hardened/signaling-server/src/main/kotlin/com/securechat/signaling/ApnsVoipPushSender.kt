package com.securechat.signaling

import com.auth0.jwt.JWT
import com.auth0.jwt.algorithms.Algorithm
import java.io.IOException
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.security.KeyFactory
import java.security.interfaces.ECPrivateKey
import java.security.spec.PKCS8EncodedKeySpec
import java.time.Duration
import java.util.Base64
import java.util.Date
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.slf4j.LoggerFactory

private val log = LoggerFactory.getLogger("ApnsVoipPushSender")

/**
 * APNs VoIP push gondericisi.
 *
 * Neden FCM ile yapilamiyor: Firebase Admin'in `ApnsConfig`'i
 * `apns-push-type: voip` uretemiyor; yalniz `alert` ve `background` turlerini
 * biliyor. VoIP push'u Apple'dan baska kimse proxy'lemedigi icin sunucunun
 * dogrudan APNs HTTP/2 baglantisi kurmasi ve istegi `.p8` anahtariyla
 * imzalanmis ES256 JWT ile yetkilendirmesi gerekiyor.
 *
 * Neden gerekli: `background` push'u kapali bir iPhone'u aramaya
 * uyandirmiyor. Apple bunlari oncelik 5'e zorluyor ve kullanici uygulamayi
 * kaydirarak kapattiysa teslim etmiyor. Yani VoIP push olmadan "kapali
 * telefonda arama calmaz" davranisi bir hata degil, Apple'in tasarimi.
 *
 * Gizlilik: govde kimlik tasimaz. FCM yolundaki ile ayni sozlesme —
 * `PushHintCipher` ile muhurlenmis tur ipucu disinda hicbir alan yok. Cihaz
 * token'i, JWT ve Apple'in dondurdugu gövde HICBIR zaman loglanmaz; yalniz
 * HTTP durumu ve Apple'in kimlik tasimayan `reason` kodu loglanir.
 */
internal class ApnsVoipPushSender internal constructor(
    private val config: Config,
    private val transport: Transport,
    private val nowMillis: () -> Long = System::currentTimeMillis,
) {

    internal class Config(
        val keyId: String,
        val teamId: String,
        /** `<bundleId>.voip` — VoIP push'lar ayri bir topic'e gider. */
        val topic: String,
        val host: String,
        val privateKey: ECPrivateKey,
    )

    internal class Request(
        val url: String,
        val headers: Map<String, String>,
        val body: String,
    )

    internal class Response(val status: Int, val body: String)

    internal fun interface Transport {
        fun send(request: Request): Response
    }

    internal class PooledTransport(
        private val idleRefreshMillis: Long = DEFAULT_IDLE_REFRESH_MILLIS,
        private val nowMillis: () -> Long = System::currentTimeMillis,
        private val open: () -> Transport,
    ) : Transport {
        @Volatile private var current = open()
        @Volatile private var lastUsedAtMillis: Long = 0L

        override fun send(request: Request): Response {
            var connection = current
            val lastUsed = lastUsedAtMillis
            if (idleRefreshMillis > 0L && lastUsed > 0L && nowMillis() - lastUsed >= idleRefreshMillis) {
                synchronized(this) {
                    val lockedLast = lastUsedAtMillis
                    if (current === connection && lockedLast > 0L && nowMillis() - lockedLast >= idleRefreshMillis) {
                        current = open()
                        lastUsedAtMillis = 0L
                    }
                    connection = current
                }
            }
            try {
                val response = connection.send(request)
                lastUsedAtMillis = nowMillis()
                return response
            } catch (error: IOException) {
                // A timed-out HTTP/2 stream can leave an unusable TCP connection
                // in the JDK pool. A late failure must not evict its replacement.
                synchronized(this) {
                    if (current === connection) {
                        current = open()
                        lastUsedAtMillis = 0L
                    }
                }
                throw error
            }
        }
    }

    /** Cagiranin karar verebilmesi icin ayrilmis sonuclar. */
    enum class Outcome {
        DELIVERED,

        /** Apple token'i reddetti; kayit silinmeli. */
        TOKEN_INVALID,

        /** Apple kisitladi; tekrar denemek icin beklenmeli. */
        RATE_LIMITED,

        FAILED,
    }

    @Volatile
    private var cachedToken: String? = null

    @Volatile
    private var cachedTokenMintedAtMillis: Long = 0

    /**
     * Tek bir cihaza VoIP uyandirmasi gonderir.
     *
     * `hint` FCM yolundaki `k` alaninin aynisidir: `PushHintCipher` ile
     * muhurlenmis tur bilgisi. Null ise push ipucusuz gider — istemci yine
     * calar, yalniz turu Dart baglanana kadar bilemez.
     */
    fun send(deviceToken: String, hint: String?, ttlSeconds: Long, ring: String? = null): Outcome {
        require(ttlSeconds in 0..3600) { "VoIP push TTL out of range" }
        // Apple VoIP rehberi: apns-expiration=0 push'un hemen denenmesini ve
        // cevrimdisi cihaza sonradan hayalet cagri olarak saklanmamasini saglar.
        val expiration = if (ttlSeconds == 0L) 0L else nowMillis() / 1000 + ttlSeconds
        val first = attempt(deviceToken, hint, expiration, ring, renewToken = false)
        if (!first.retry || (expiration > 0L && nowMillis() / 1000 >= expiration)) return first.outcome
        return attempt(deviceToken, hint, expiration, ring, renewToken = first.expiredToken).outcome
    }

    private data class Attempt(val outcome: Outcome, val retry: Boolean = false, val expiredToken: Boolean = false)

    private fun attempt(
        deviceToken: String,
        hint: String?,
        expiration: Long,
        ring: String?,
        renewToken: Boolean,
    ): Attempt {
        val request = Request(
            url = "https://${config.host}/3/device/$deviceToken",
            headers = mapOf(
                "authorization" to "bearer ${providerToken(forceRenew = renewToken)}",
                "apns-push-type" to "voip",
                "apns-topic" to config.topic,
                // VoIP push'lar oncelik 10 ile gider; `background`'in 5
                // zorunlulugu burada gecerli degil.
                "apns-priority" to "10",
                // Kisa tutulur: geciken bir VoIP push'u bitmis bir cagri icin
                // calar ve iOS'un "her VoIP push bir cagri bildirmek
                // zorundadir" kuralini karsilamak zorunda kalan istemci
                // hayalet cagri gostermek durumunda kalir.
                "apns-expiration" to expiration.toString(),
                "content-type" to "application/json",
            ),
            body = kotlinx.serialization.json.buildJsonObject {
                if (hint != null) put("k", kotlinx.serialization.json.JsonPrimitive(hint))
                if (ring != null) put("r", kotlinx.serialization.json.JsonPrimitive(ring))
            }.toString(),
        )
        val response = try {
            transport.send(request)
        } catch (error: Exception) {
            Metrics.apnsVoipPushes("transport_error").increment()
            val kind = when (error) {
                is java.net.http.HttpTimeoutException -> "timeout"
                is javax.net.ssl.SSLException -> "tls"
                is java.net.ConnectException -> "connect"
                is java.net.UnknownHostException -> "dns"
                is java.io.IOException -> "io"
                is InterruptedException -> "interrupted"
                else -> "other"
            }
            Metrics.apnsVoipPushes("transport_$kind").increment()
            log.warn("[APNs] VoIP push basarisiz; error={}", error.javaClass.simpleName)
            if (error is InterruptedException) Thread.currentThread().interrupt()
            return Attempt(Outcome.FAILED, retry = error !is InterruptedException)
        }
        return classify(response)
    }

    private fun classify(response: Response): Attempt {
        if (response.status == 200) {
            Metrics.apnsVoipPushes("delivered").increment()
            return Attempt(Outcome.DELIVERED)
        }
        // Apple gerekceyi govdede `{"reason":"BadDeviceToken"}` olarak verir.
        // Kod kimlik tasimaz, bu yuzden loglanabilir; govdenin tamami degil.
        val reason = runCatching {
            Json.parseToJsonElement(response.body)
                .jsonObject["reason"]?.jsonPrimitive?.content
        }.getOrNull()
        val outcome = when {
            response.status == 410 || reason == "BadDeviceToken" ||
                reason == "Unregistered" -> Outcome.TOKEN_INVALID
            response.status == 429 || reason == "TooManyRequests" -> Outcome.RATE_LIMITED
            else -> Outcome.FAILED
        }
        Metrics.apnsVoipPushes(outcome.name.lowercase()).increment()
        log.warn(
            "[APNs] VoIP push reddedildi; status={}; reason={}",
            response.status,
            reason ?: "unknown",
        )
        val expired = outcome == Outcome.FAILED && reason == "ExpiredProviderToken"
        return Attempt(outcome, retry = expired, expiredToken = expired)
    }

    /**
     * Saglayici token'i.
     *
     * Apple bir saatten eski JWT'yi reddediyor ve her istekte yeni imza uretmek
     * gereksiz ECDSA maliyeti. 45 dakikada bir yenilenir; sinira yaklasan
     * pencere boyunca saat kaymasina da pay kalir.
     */
    private fun providerToken(forceRenew: Boolean): String {
        val existing = cachedToken
        val age = nowMillis() - cachedTokenMintedAtMillis
        if (!forceRenew && existing != null && age < TOKEN_REFRESH_MILLIS) return existing
        synchronized(this) {
            val current = cachedToken
            val currentAge = nowMillis() - cachedTokenMintedAtMillis
            if (!forceRenew && current != null && currentAge < TOKEN_REFRESH_MILLIS) return current
            val minted = JWT.create()
                .withKeyId(config.keyId)
                .withIssuer(config.teamId)
                .withIssuedAt(Date(nowMillis()))
                .sign(Algorithm.ECDSA256(null, config.privateKey))
            cachedToken = minted
            cachedTokenMintedAtMillis = nowMillis()
            return minted
        }
    }

    companion object {
        /** Apple sinirli 1 saat; 45 dakika saat kaymasina pay birakir. */
        private const val TOKEN_REFRESH_MILLIS = 45L * 60L * 1000L

        /**
         * OpenJDK 17 HTTP/2 keep-alive varsayilani 20 dakikadir; NAT/edge
         * güvenlik duvarlari ise ~5 dakikada hareketsiz TCP baglantisini sessizce
         * dusurur. 4 dakika hareketsizlikten sonra yeni havuz acarak 10 saniyelik
         * yari-acik soket donmalarini onler, aktif cagrilarda ise baglantiyi korur.
         */
        internal const val DEFAULT_IDLE_REFRESH_MILLIS = 4L * 60L * 1000L

        private const val PRODUCTION_HOST = "api.push.apple.com"

        private val REQUIRED = listOf(
            "APNS_VOIP_KEY_ID",
            "APNS_VOIP_TEAM_ID",
            "APNS_VOIP_TOPIC",
        )

        /**
         * Yapilandirma yoksa `null` doner — ozellik kapali, sunucu normal
         * calisir. Apple hesabi saglanmadan once dagitimi bloke etmemek icin
         * boyle.
         *
         * YARIM yapilandirma ise hata: "VoIP acik saniliyor ama push hic
         * gitmiyor" durumu, kapali olmaktan daha kotudur ve ancak kullanici
         * sikayetiyle fark edilir.
         */
        fun fromEnvironment(
            environment: Map<String, String> = System.getenv(),
        ): ApnsVoipPushSender? {
            val keyPem = SecretSource.optional("APNS_VOIP_KEY_P8", environment)
                ?.takeIf { it.isNotBlank() }
            val present = REQUIRED.filter { !environment[it].isNullOrBlank() }
            if (keyPem == null && present.isEmpty()) {
                log.info("[APNs] VoIP gondericisi yapilandirilmadi; kapali")
                return null
            }
            require(keyPem != null && present.size == REQUIRED.size) {
                "APNs VoIP push is half-configured; missing " +
                    (REQUIRED - present.toSet()).plus(
                        if (keyPem == null) listOf("APNS_VOIP_KEY_P8") else emptyList(),
                    ).joinToString(", ")
            }
            val config = Config(
                keyId = environment.getValue("APNS_VOIP_KEY_ID").trim(),
                teamId = environment.getValue("APNS_VOIP_TEAM_ID").trim(),
                topic = environment.getValue("APNS_VOIP_TOPIC").trim(),
                host = environment["APNS_VOIP_HOST"]?.trim()?.takeIf { it.isNotBlank() }
                    ?: PRODUCTION_HOST,
                privateKey = parsePrivateKey(keyPem),
            )
            require(config.topic.endsWith(".voip")) {
                "APNS_VOIP_TOPIC must end with .voip"
            }
            log.info("[APNs] VoIP gondericisi hazir; host={}", config.host)
            return ApnsVoipPushSender(config, PooledTransport(open = ::httpTransport))
        }

        /**
         * `.p8` dosyasi PKCS#8 PEM'dir. Armor satirlari atilir, govde base64
         * cozulur ve EC anahtari olarak yuklenir.
         */
        internal fun parsePrivateKey(pem: String): ECPrivateKey {
            val body = pem.lineSequence()
                .filterNot { it.startsWith("-----") }
                .joinToString("") { it.trim() }
            require(body.isNotEmpty()) { "APNS_VOIP_KEY_P8 is empty" }
            val decoded = try {
                Base64.getDecoder().decode(body)
            } catch (_: IllegalArgumentException) {
                error("APNS_VOIP_KEY_P8 is not valid base64 PKCS#8 PEM")
            }
            val key = KeyFactory.getInstance("EC")
                .generatePrivate(PKCS8EncodedKeySpec(decoded))
            return key as? ECPrivateKey
                ?: error("APNS_VOIP_KEY_P8 must contain an EC private key")
        }

        private fun httpTransport(): Transport {
            // APNs yalniz HTTP/2 kabul eder. JDK istemcisi bunu destekliyor,
            // yani yeni bir bagimlilik eklemeye gerek yok.
            val client = HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_2)
                .connectTimeout(Duration.ofSeconds(4))
                .build()
            return Transport { request ->
                val builder = HttpRequest.newBuilder(URI.create(request.url))
                    .timeout(Duration.ofSeconds(5))
                    .POST(HttpRequest.BodyPublishers.ofString(request.body))
                request.headers.forEach(builder::header)
                val response = client.send(
                    builder.build(),
                    HttpResponse.BodyHandlers.ofString(),
                )
                Response(response.statusCode(), response.body())
            }
        }
    }
}
