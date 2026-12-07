package com.securechat.signaling

import com.auth0.jwt.JWT
import java.net.http.HttpTimeoutException
import java.security.KeyPairGenerator
import java.security.interfaces.ECPrivateKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/**
 * APNs VoIP gondericisinin kablo sozlesmesi.
 *
 * Bu yol cihazda dogrulanamiyor (ucretli Apple hesabi ve gercek telefon
 * gerekiyor), bu yuzden header'lar, URL bicimi ve Apple'in hata kodlarina
 * verilen tepkiler burada cakiliyor. Yanlis bir header'in bedeli sessiz
 * teslim edilmeme oluyor ve bunu yalniz kullanici sikayeti gosteriyor.
 */
class ApnsVoipPushSenderTest {

    private fun key(): ECPrivateKey {
        val generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(ECGenParameterSpec("secp256r1"))
        return generator.generateKeyPair().private as ECPrivateKey
    }

    private fun config(privateKey: ECPrivateKey = key()) = ApnsVoipPushSender.Config(
        keyId = "ABCDE12345",
        teamId = "TEAM123456",
        topic = "com.elcim.app.voip",
        host = "api.push.apple.com",
        privateKey = privateKey,
    )

    private class Recorder(
        private val responses: MutableList<ApnsVoipPushSender.Response>,
    ) : ApnsVoipPushSender.Transport {
        val requests = mutableListOf<ApnsVoipPushSender.Request>()

        override fun send(
            request: ApnsVoipPushSender.Request,
        ): ApnsVoipPushSender.Response {
            requests.add(request)
            return if (responses.size > 1) responses.removeAt(0) else responses.first()
        }
    }

    private fun ok() = mutableListOf(ApnsVoipPushSender.Response(200, ""))

    @Test
    fun `a VoIP wake carries the headers Apple requires and no identity`() {
        val recorder = Recorder(ok())
        val now = 1_800_000_000_000L
        val sender = ApnsVoipPushSender(config(), recorder) { now }

        val outcome = sender.send("device-token-abc", "sealed-hint", ttlSeconds = 30)

        assertEquals(ApnsVoipPushSender.Outcome.DELIVERED, outcome)
        val request = recorder.requests.single()
        assertEquals("https://api.push.apple.com/3/device/device-token-abc", request.url)
        assertEquals("voip", request.headers.getValue("apns-push-type"))
        assertEquals("com.elcim.app.voip", request.headers.getValue("apns-topic"))
        assertEquals("10", request.headers.getValue("apns-priority"))
        assertEquals(
            ((now / 1000) + 30).toString(),
            request.headers.getValue("apns-expiration"),
        )
        // Govde yalniz muhurlenmis tur ipucu tasir; alici, gonderen, cagri
        // kimligi ya da herhangi bir sayac yok.
        assertEquals("""{"k":"sealed-hint"}""", request.body)
    }

    @Test
    fun `a hintless wake still rings and carries an empty body`() {
        val recorder = Recorder(ok())
        val sender = ApnsVoipPushSender(config(), recorder)

        assertEquals(
            ApnsVoipPushSender.Outcome.DELIVERED,
            sender.send("device-token-abc", null, ttlSeconds = 30),
        )
        assertEquals("{}", recorder.requests.single().body)
    }

    @Test
    fun `ttlSeconds zero sends exact apns-expiration zero header and still retries transient error once`() {
        var attempts = 0
        val captured = mutableListOf<ApnsVoipPushSender.Request>()
        val transport = ApnsVoipPushSender.Transport { request ->
            captured.add(request)
            attempts++
            if (attempts == 1) throw java.io.IOException("GOAWAY")
            ApnsVoipPushSender.Response(200, "")
        }
        val sender = ApnsVoipPushSender(config(), transport) { 1_800_000_000_000L }

        assertEquals(
            ApnsVoipPushSender.Outcome.DELIVERED,
            sender.send("device-token-abc", "sealed-hint", ttlSeconds = 0),
        )
        assertEquals(2, attempts)
        assertEquals("0", captured.first().headers.getValue("apns-expiration"))
        assertEquals("0", captured.last().headers.getValue("apns-expiration"))
    }

    @Test
    fun `the provider token is a signed ES256 JWT with the key id and team`() {
        val recorder = Recorder(ok())
        val sender = ApnsVoipPushSender(config(), recorder)

        sender.send("device-token-abc", null, ttlSeconds = 30)

        val authorization = recorder.requests.single().headers.getValue("authorization")
        assertTrue(authorization.startsWith("bearer "), authorization)
        val decoded = JWT.decode(authorization.removePrefix("bearer "))
        assertEquals("ES256", decoded.algorithm)
        assertEquals("ABCDE12345", decoded.keyId)
        assertEquals("TEAM123456", decoded.issuer)
    }

    @Test
    fun `the provider token is reused inside the window and rotated after it`() {
        val recorder = Recorder(ok())
        var now = 1_800_000_000_000L
        val sender = ApnsVoipPushSender(config(), recorder) { now }

        sender.send("device-token-abc", null, ttlSeconds = 30)
        now += 44L * 60L * 1000L
        sender.send("device-token-abc", null, ttlSeconds = 30)
        // Apple bir saatten eski JWT'yi reddediyor; 45 dakikada yenilenir.
        now += 2L * 60L * 1000L
        sender.send("device-token-abc", null, ttlSeconds = 30)

        val tokens = recorder.requests.map { it.headers.getValue("authorization") }
        assertEquals(3, tokens.size)
        assertEquals(tokens[0], tokens[1])
        assertNotEquals(tokens[1], tokens[2])
    }

    @Test
    fun `an unregistered device is reported so the row can be dropped`() {
        for (response in listOf(
            ApnsVoipPushSender.Response(410, """{"reason":"Unregistered"}"""),
            ApnsVoipPushSender.Response(400, """{"reason":"BadDeviceToken"}"""),
        )) {
            val sender = ApnsVoipPushSender(config(), Recorder(mutableListOf(response)))
            assertEquals(
                ApnsVoipPushSender.Outcome.TOKEN_INVALID,
                sender.send("device-token-abc", null, ttlSeconds = 30),
                response.body,
            )
        }
    }

    @Test
    fun `throttling is separated from failure so the caller can back off`() {
        val sender = ApnsVoipPushSender(
            config(),
            Recorder(mutableListOf(ApnsVoipPushSender.Response(429, """{"reason":"TooManyRequests"}"""))),
        )
        assertEquals(
            ApnsVoipPushSender.Outcome.RATE_LIMITED,
            sender.send("device-token-abc", null, ttlSeconds = 30),
        )
    }

    @Test
    fun `a stalled HTTP2 pool is replaced before retry and the healthy pool is reused`() {
        val attempts = mutableListOf<Pair<Int, ApnsVoipPushSender.Request>>()
        var pools = 0
        val transport = ApnsVoipPushSender.PooledTransport {
            val pool = ++pools
            ApnsVoipPushSender.Transport { request ->
                attempts += pool to request
                if (pool == 1) throw HttpTimeoutException("no response on this connection")
                ApnsVoipPushSender.Response(200, "")
            }
        }
        val sender = ApnsVoipPushSender(config(), transport)
        repeat(2) {
            assertEquals(ApnsVoipPushSender.Outcome.DELIVERED, sender.send("device", "hint", 0, "ring"))
        }
        assertEquals(listOf(1, 2, 2), attempts.map { it.first })
        assertEquals(attempts[0].second.body, attempts[1].second.body)
        assertEquals(attempts[0].second.headers, attempts[1].second.headers)
    }

    @Test
    fun `an idle HTTP2 pool is proactively refreshed after the idle window while active calls reuse it`() {
        var now = 1_800_000_000_000L
        val poolsUsed = mutableListOf<Int>()
        var pools = 0
        val transport = ApnsVoipPushSender.PooledTransport(
            idleRefreshMillis = ApnsVoipPushSender.DEFAULT_IDLE_REFRESH_MILLIS,
            nowMillis = { now },
        ) {
            val pool = ++pools
            ApnsVoipPushSender.Transport {
                poolsUsed += pool
                ApnsVoipPushSender.Response(200, "")
            }
        }
        val sender = ApnsVoipPushSender(config(), transport) { now }

        // First call uses pool 1 (never replaced before first use even after startup idle).
        now += 10L * 60L * 1000L
        assertEquals(ApnsVoipPushSender.Outcome.DELIVERED, sender.send("device", "hint", 0))
        // Second call within 4 minutes reuses warm pool 1.
        now += 3L * 60L * 1000L
        assertEquals(ApnsVoipPushSender.Outcome.DELIVERED, sender.send("device", "hint", 0))
        // After >= 4 minutes idle, pool 2 is opened proactively before sending.
        now += 4L * 60L * 1000L
        assertEquals(ApnsVoipPushSender.Outcome.DELIVERED, sender.send("device", "hint", 0))
        // Back-to-back call reuses pool 2.
        now += 10_000L
        assertEquals(ApnsVoipPushSender.Outcome.DELIVERED, sender.send("device", "hint", 0))

        assertEquals(listOf(1, 1, 2, 2), poolsUsed)
    }

    @Test
    fun `a transport failure is retried once and the wake is delivered`() {
        // Apple bosta kalan HTTP/2 baglantisini kapatiyor ve JDK istemcisi
        // bunu ancak SONRAKI istekte istisna olarak bildiriyor. Tek deneme
        // oldugu surece bu, kaybedilen bir arama uyandirmasi demek:
        // uygulama kapatilmisken calmanin tek yolu VoIP push'u. Canli
        // sunucuda 22 push'un 7'si boyle dustu (2026-11-05).
        var attempts = 0
        val transport = ApnsVoipPushSender.Transport { _ ->
            attempts++
            if (attempts == 1) throw java.io.IOException("GOAWAY received")
            ApnsVoipPushSender.Response(200, "")
        }
        val sender = ApnsVoipPushSender(config(), transport)

        assertEquals(
            ApnsVoipPushSender.Outcome.DELIVERED,
            sender.send("device-token-abc", null, ttlSeconds = 30),
        )
        assertEquals(2, attempts)
    }

    @Test
    fun `a transport failure is retried only once`() {
        // Sonsuz yeniden deneme APNs'i kisitlatir.
        var attempts = 0
        val transport = ApnsVoipPushSender.Transport { _ ->
            attempts++
            throw java.io.IOException("GOAWAY received")
        }
        val sender = ApnsVoipPushSender(config(), transport)

        assertEquals(
            ApnsVoipPushSender.Outcome.FAILED,
            sender.send("device-token-abc", null, ttlSeconds = 30),
        )
        assertEquals(2, attempts)
    }

    @Test
    fun `an expired provider token is renewed and the wake is retried once`() {
        val recorder = Recorder(
            mutableListOf(
                ApnsVoipPushSender.Response(403, """{"reason":"ExpiredProviderToken"}"""),
                ApnsVoipPushSender.Response(200, ""),
            ),
        )
        val sender = ApnsVoipPushSender(config(), recorder)

        assertEquals(
            ApnsVoipPushSender.Outcome.DELIVERED,
            sender.send("device-token-abc", null, ttlSeconds = 30),
        )
        // Saat kaymasi yuzunden kaybedilecek bir cagri uyandirmasi kurtarilir,
        // ama yalniz bir kez: sonsuz yeniden deneme APNs'i kisitlatir.
        assertEquals(2, recorder.requests.size)
        assertNotEquals(
            recorder.requests[0].headers.getValue("authorization"),
            recorder.requests[1].headers.getValue("authorization"),
        )
    }

    @Test
    fun `a transport failure never escapes as an exception`() {
        val sender = ApnsVoipPushSender(
            config(),
            { throw java.io.IOException("synthetic-transport-failure") },
        )
        assertEquals(
            ApnsVoipPushSender.Outcome.FAILED,
            sender.send("device-token-abc", null, ttlSeconds = 30),
        )
    }

    @Test
    fun `neither the device token nor the provider token is ever logged`() {
        val recorder = Recorder(
            mutableListOf(ApnsVoipPushSender.Response(410, """{"reason":"Unregistered"}""")),
        )
        val sender = ApnsVoipPushSender(config(), recorder)
        TestLogCapture("ApnsVoipPushSender").use { logs ->
            sender.send("synthetic-device-token-must-not-be-logged", "sealed-hint", 30)
            logs.assertNoSecrets(
                "synthetic-device-token-must-not-be-logged",
                recorder.requests.single().headers.getValue("authorization"),
            )
        }
    }

    @Test
    fun `an absent configuration disables the sender instead of failing startup`() {
        assertEquals(null, ApnsVoipPushSender.fromEnvironment(emptyMap()))
    }

    @Test
    fun `a half configuration is refused because it looks enabled but never sends`() {
        val error = assertThrows(IllegalArgumentException::class.java) {
            ApnsVoipPushSender.fromEnvironment(
                mapOf(
                    "APNS_VOIP_KEY_ID" to "ABCDE12345",
                    "APNS_VOIP_TEAM_ID" to "TEAM123456",
                ),
            )
        }
        assertTrue(error.message!!.contains("half-configured"), error.message!!)
    }

    @Test
    fun `the topic must be the VoIP topic or pushes would be silently dropped`() {
        val pem = pkcs8Pem(key())
        val error = assertThrows(IllegalArgumentException::class.java) {
            ApnsVoipPushSender.fromEnvironment(
                mapOf(
                    "APNS_VOIP_KEY_ID" to "ABCDE12345",
                    "APNS_VOIP_TEAM_ID" to "TEAM123456",
                    // `.voip` eki olmadan Apple push'u kabul eder gorunup
                    // uygulamaya hic teslim etmez.
                    "APNS_VOIP_TOPIC" to "com.elcim.app",
                    "APNS_VOIP_KEY_P8" to pem,
                ),
            )
        }
        assertTrue(error.message!!.contains(".voip"), error.message!!)
    }

    @Test
    fun `a p8 key is accepted with or without PEM armor`() {
        val generated = key()
        val armored = pkcs8Pem(generated)
        assertEquals(generated, ApnsVoipPushSender.parsePrivateKey(armored))
        assertEquals(
            generated,
            ApnsVoipPushSender.parsePrivateKey(
                armored.lineSequence().filterNot { it.startsWith("-----") }.joinToString("\n"),
            ),
        )
    }

    @Test
    fun `a key that is not PKCS8 EC material is refused`() {
        assertThrows(Exception::class.java) {
            ApnsVoipPushSender.parsePrivateKey("-----BEGIN PRIVATE KEY-----\nnot-base64!\n-----END PRIVATE KEY-----")
        }
        assertFalse(
            runCatching { ApnsVoipPushSender.parsePrivateKey("-----BEGIN PRIVATE KEY-----\n-----END PRIVATE KEY-----") }
                .isSuccess,
        )
    }

    private fun pkcs8Pem(privateKey: ECPrivateKey): String =
        "-----BEGIN PRIVATE KEY-----\n" +
            Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(privateKey.encoded) +
            "\n-----END PRIVATE KEY-----\n"
}
