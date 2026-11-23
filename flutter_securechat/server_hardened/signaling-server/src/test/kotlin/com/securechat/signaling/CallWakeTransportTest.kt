package com.securechat.signaling

import com.google.firebase.messaging.Message
import java.security.KeyPairGenerator
import java.security.interfaces.ECPrivateKey
import java.security.spec.ECGenParameterSpec
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/**
 * Cagri uyandirmasinin hangi tasimayi sectigi.
 *
 * iOS'ta arama, FCM ile calmıyor: Firebase Admin `apns-push-type: voip`
 * uretemiyor ve `background` push kapatilmis bir uygulamaya teslim
 * edilmiyor. Secim bu yuzden bir optimizasyon degil, calan telefon ile
 * calmayan telefon arasindaki fark. Cihazda dogrulanamadigi icin karar
 * burada cakiliyor.
 */
class CallWakeTransportTest {

    private val user = UUID.randomUUID().toString()
    private val hintKey = ByteArray(32) { (it + 7).toByte() }
    private val voipToken = "abcdef0123456789".repeat(4)

    private class Recorder(private val outcomes: MutableList<ApnsVoipPushSender.Response>) :
        ApnsVoipPushSender.Transport {
        val requests = mutableListOf<ApnsVoipPushSender.Request>()

        override fun send(request: ApnsVoipPushSender.Request): ApnsVoipPushSender.Response {
            requests.add(request)
            return if (outcomes.size > 1) outcomes.removeAt(0) else outcomes.first()
        }
    }

    private fun key(): ECPrivateKey {
        val generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(ECGenParameterSpec("secp256r1"))
        return generator.generateKeyPair().private as ECPrivateKey
    }

    private fun voipSender(recorder: Recorder) = ApnsVoipPushSender(
        ApnsVoipPushSender.Config(
            keyId = "ABCDE12345",
            teamId = "TEAM123456",
            topic = "com.elcim.app.voip",
            host = "api.push.apple.com",
            privateKey = key(),
        ),
        recorder,
    )

    private class Harness(
        val sender: FcmPushSender,
        val recorder: Recorder?,
        val fcmMessages: MutableList<Message>,
        val removedTokens: MutableList<Pair<String, String>>,
    )

    private fun harness(
        voipToken: String?,
        hintKey: ByteArray?,
        responses: MutableList<ApnsVoipPushSender.Response>? =
            mutableListOf(ApnsVoipPushSender.Response(200, "")),
        voipKey: ByteArray? = null,
    ): Harness {
        val fcmMessages = mutableListOf<Message>()
        val removed = mutableListOf<Pair<String, String>>()
        val recorder = responses?.let { Recorder(it) }
        return Harness(
            FcmPushSender.forCallWakeTest(
                registrationLookup = { FcmTokenStore.DeviceRegistration("fcm-token", hintKey) },
                voipTokenLookup = { voipToken },
                voipHintKey = voipKey,
                voipTokenRemover = { userId, token -> removed.add(userId to token) },
                voipSender = recorder?.let { voipSender(it) },
                messageSender = { fcmMessages.add(it) },
            ),
            recorder,
            fcmMessages,
            removed,
        )
    }

    @Test
    fun `a call to a registered iPhone goes to APNs and not to FCM`() = runBlocking {
        val harness = harness(voipToken, hintKey)

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))

        val request = harness.recorder!!.requests.single()
        assertTrue(request.url.endsWith("/3/device/$voipToken"), request.url)
        assertEquals("voip", request.headers.getValue("apns-push-type"))
        assertEquals("0", request.headers.getValue("apns-expiration"))
        // Ayni uyandirma iki kez gitmez; FCM arka plan push'u iOS'u zaten
        // caldiramaz ve ikinci push yalniz pil tuketir.
        assertTrue(harness.fcmMessages.isEmpty())
    }

    @Test
    fun `call controls never create a VoIP ring even when the iPhone has a token`() = runBlocking {
        val harness = harness(voipToken, hintKey)

        assertTrue(harness.sender.sendWakeUpPush(user, "call_control"))

        assertTrue(harness.recorder!!.requests.isEmpty(), "HANGUP must not create a CallKit call")
        assertEquals(1, harness.fcmMessages.size, "Keep the non-VoIP control wake path")
        // A terminal control must not consume the next incoming call's VoIP slot.
        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))
        assertEquals(1, harness.recorder.requests.size)
    }

    @Test
    fun `Android call controls still wake through FCM`() = runBlocking {
        val harness = harness(voipToken = null, hintKey = hintKey)

        assertTrue(harness.sender.sendWakeUpPush(user, "call_control"))

        assertTrue(harness.recorder!!.requests.isEmpty())
        assertEquals(1, harness.fcmMessages.size)
    }

    @Test
    fun `a PushKit key binds the offer reference even without an FCM hint key`() = runBlocking {
        val harness = harness(voipToken, null, voipKey = hintKey)
        val ref = "offer-" + "a".repeat(64)
        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer", false, null, ref))
        val body = kotlinx.serialization.json.Json.parseToJsonElement(harness.recorder!!.requests.single().body)
            as kotlinx.serialization.json.JsonObject
        val encoded = (body.getValue("r") as kotlinx.serialization.json.JsonPrimitive).content
        assertFalse(encoded.contains(ref))
        val raw = java.util.Base64.getDecoder().decode(encoded)
        val key = javax.crypto.Mac.getInstance("HmacSHA256").run {
            init(javax.crypto.spec.SecretKeySpec(hintKey, "HmacSHA256"))
            doFinal("elcim.call-reference.v1".toByteArray())
        }
        val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(javax.crypto.Cipher.DECRYPT_MODE, javax.crypto.spec.SecretKeySpec(key, "AES"),
            javax.crypto.spec.GCMParameterSpec(128, raw.copyOfRange(0, 12)))
        assertEquals(ref, cipher.doFinal(raw.copyOfRange(12, raw.size)).toString(Charsets.UTF_8))
    }

    @Test
    fun `the VoIP body carries the same sealed hint contract as FCM`() = runBlocking {
        val harness = harness(voipToken, hintKey)

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))

        val body = harness.recorder!!.requests.single().body
        val hint = Regex("""\{"k":"([^"]+)"\}""").find(body)?.groupValues?.get(1)
        assertTrue(hint != null, body)
        assertEquals(PushHintCipher.WIRE_LENGTH, hint!!.length)
        // Ipucu anahtari kullanicinin FCM kaydindan okunur; ayni cihaz icin
        // ikinci bir sir tutulmaz.
        assertEquals(PushHintCipher.CALL_KIND, PushHintCipher().open(hintKey, hint))
    }

    @Test
    fun `a registration without a hint key still rings`() = runBlocking {
        val harness = harness(voipToken, hintKey = null)

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))
        assertEquals("{}", harness.recorder!!.requests.single().body)
    }

    @Test
    fun `a message wake stays on FCM because a VoIP push must report a call`() = runBlocking {
        val harness = harness(voipToken, hintKey)

        assertTrue(harness.sender.sendWakeUpPush(user, "encrypted_message"))

        // iOS her VoIP push'tan sonra bir cagri bildirmek zorundadir; mesaj
        // icin VoIP kullanmak hayalet cagri ya da uygulamanin oldurulmesi
        // demek olurdu.
        assertTrue(harness.recorder!!.requests.isEmpty())
        assertEquals(1, harness.fcmMessages.size)
    }

    @Test
    fun `an Android recipient without a VoIP registration keeps using FCM`() = runBlocking {
        val harness = harness(voipToken = null, hintKey = hintKey)
        val ref = "offer-" + "b".repeat(64)

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer", false, null, ref))

        assertTrue(harness.recorder!!.requests.isEmpty())
        assertEquals(1, harness.fcmMessages.size)
        val payload = kotlinx.serialization.json.Json.parseToJsonElement(
            com.google.api.client.json.gson.GsonFactory.getDefaultInstance().toString(harness.fcmMessages.single()),
        ) as kotlinx.serialization.json.JsonObject
        val data = payload.getValue("data") as kotlinx.serialization.json.JsonObject
        val encoded = (data.getValue("r") as kotlinx.serialization.json.JsonPrimitive).content
        assertFalse(encoded.contains(ref))
        val raw = java.util.Base64.getDecoder().decode(encoded)
        val key = javax.crypto.Mac.getInstance("HmacSHA256").run {
            init(javax.crypto.spec.SecretKeySpec(hintKey, "HmacSHA256"))
            doFinal("elcim.call-reference.v1".toByteArray())
        }
        val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            javax.crypto.Cipher.DECRYPT_MODE,
            javax.crypto.spec.SecretKeySpec(key, "AES"),
            javax.crypto.spec.GCMParameterSpec(128, raw.copyOfRange(0, 12)),
        )
        assertEquals(ref, cipher.doFinal(raw.copyOfRange(12, raw.size)).toString(Charsets.UTF_8))
        val android = payload.getValue("android") as kotlinx.serialization.json.JsonObject
        assertEquals("60s", (android.getValue("ttl") as kotlinx.serialization.json.JsonPrimitive).content)
    }

    @Test
    fun `a sender that is not configured leaves the FCM path untouched`() = runBlocking {
        val harness = harness(voipToken, hintKey, responses = null)

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))
        assertEquals(1, harness.fcmMessages.size)
    }

    @Test
    fun `a token Apple rejects is dropped and the wake falls back to FCM`() = runBlocking {
        val harness = harness(
            voipToken,
            hintKey,
            mutableListOf(ApnsVoipPushSender.Response(410, """{"reason":"Unregistered"}""")),
        )

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))

        assertEquals(listOf(user to voipToken), harness.removedTokens)
        // Yedek yol ayni butceyi ikinci kez istemedigi icin gercekten
        // gonderilir; aksi halde her basarisiz VoIP denemesi uyandirmayi
        // tumuyle yutardi.
        assertEquals(1, harness.fcmMessages.size)
    }

    @Test
    fun `a transport failure falls back without dropping the registration`() = runBlocking {
        val harness = harness(
            voipToken,
            hintKey,
            mutableListOf(ApnsVoipPushSender.Response(500, """{"reason":"InternalServerError"}""")),
        )

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))

        // Apple'in gecici hatasi kaydi silmez: cihaz hala kayitli.
        assertTrue(harness.removedTokens.isEmpty())
        assertEquals(1, harness.fcmMessages.size)
    }

    @Test
    fun `the call rate gate is spent once per wake, not once per transport`() = runBlocking {
        val harness = harness(voipToken, hintKey)

        assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))
        // Ikinci uyandirma 3 saniyelik pencerede: hicbir tasima kullanilmaz.
        assertFalse(harness.sender.sendWakeUpPush(user, "sdp_offer"))

        assertEquals(1, harness.recorder!!.requests.size)
        assertTrue(harness.fcmMessages.isEmpty())
    }

    @Test
    fun `neither the device token nor the provider token is logged`() = runBlocking {
        val harness = harness(voipToken, hintKey)
        TestLogCapture("FcmPushSender", "ApnsVoipPushSender").use { logs ->
            assertTrue(harness.sender.sendWakeUpPush(user, "sdp_offer"))
            val request = harness.recorder!!.requests.single()
            logs.assertNoSecrets(
                voipToken,
                request.headers.getValue("authorization"),
                user,
            )
            assertNull(logs.events.firstOrNull { it.message.contains(voipToken) })
        }
    }
}
