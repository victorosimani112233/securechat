package com.securechat.app

import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeCallRegistryOfferCorrelationTest {
    private val offerA = "offer-" + "a".repeat(64)
    private val offerB = "offer-" + "b".repeat(64)
    private val offerC = "offer-" + "c".repeat(64)

    @Test
    fun openCallReferenceDecryptsServerSealedReferenceAndRejectsTampered() {
        val deviceKey = ByteArray(32) { (it + 11).toByte() }
        val derived = Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec(deviceKey, "HmacSHA256"))
            doFinal("elcim.call-reference.v1".toByteArray(Charsets.UTF_8))
        }
        val nonce = ByteArray(12) { (it + 3).toByte() }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.ENCRYPT_MODE,
            SecretKeySpec(derived, "AES"),
            GCMParameterSpec(128, nonce)
        )
        val sealed = Base64.getEncoder().encodeToString(
            nonce + cipher.doFinal(offerA.toByteArray(Charsets.UTF_8))
        )

        assertEquals(offerA, PushHintCipher.openCallReference(deviceKey, sealed))
        assertNull(PushHintCipher.openCallReference(ByteArray(32) { 1 }, sealed))
        assertNull(PushHintCipher.openCallReference(deviceKey, "not-valid-base64"))
        assertNull(PushHintCipher.openCallReference(deviceKey, null))
    }

    @Test
    fun lateCancelForCallACannotSilenceOrHijackCallB() {
        val hintA = NativeCallInfo(offerA, "private", "Elçim araması", false, true)
        val hintB = NativeCallInfo(offerB, "private", "Elçim araması", false, true)

        assertTrue(NativeCallRegistry.rememberHint(hintA))
        assertEquals(offerA, NativeCallRegistry.dismissHint(offerA))

        // 5-6 sn sonra baslayan B aramasi calar ve A'nin gecikmis iptali onu susturamaz.
        assertTrue(NativeCallRegistry.rememberHint(hintB))
        assertNull(NativeCallRegistry.dismissHint(offerA))
        assertNull(NativeCallRegistry.dismissHint(null))
        assertNull(
            NativeCallRegistry.promoteHint(
                NativeCallInfo(offerA, "peer-a", "Elçim araması", false, true, "Ayse")
            )
        )

        // B'nin teklifi gecikse bile B'ye baglanir ve cevaplanabilir.
        NativeCallRegistry.emit("answer", offerB)
        val promoted = NativeCallRegistry.promoteHint(
            NativeCallInfo(offerB, "peer-b", "Elçim araması", false, true, "Burak")
        )
        assertNotNull(promoted)
        assertEquals("answer", promoted?.action)
    }

    @Test
    fun resolvedOfferKeepsIdentityAndForwardsAnswerWhenPushArrivesLast() {
        val ref = "offer-" + "d".repeat(64)
        val registry = NativeCallRegistry
        val actions = mutableListOf<Pair<String, String>>()
        registry.attach { action, callId -> actions.add(action to callId) }
        try {
            registry.remember(ref, "peer", "Osman", false, false)
            assertFalse(registry.rememberHint(NativeCallInfo(ref, "private", "Elçim", false, true)))
            assertEquals("Osman", registry.findByCallId(ref)?.peerName)
            registry.emit("answer", ref)
            assertEquals(listOf("answer" to ref), actions.filter { it.second == ref })
            registry.end(ref) // Telecom may be unavailable on this device.
            assertTrue(registry.isEndedOffer(ref))
            assertNull(registry.findByCallId(ref))
        } finally {
            registry.detach()
        }
    }

    @Test
    fun cancelArrivingBeforeOfferPreventsLatePushFromRinging() {
        assertNull(NativeCallRegistry.dismissHint(offerC))
        assertTrue(NativeCallRegistry.isEndedOffer(offerC))
        assertFalse(
            NativeCallRegistry.rememberHint(
                NativeCallInfo(offerC, "private", "Elçim araması", false, true)
            )
        )
    }
}
