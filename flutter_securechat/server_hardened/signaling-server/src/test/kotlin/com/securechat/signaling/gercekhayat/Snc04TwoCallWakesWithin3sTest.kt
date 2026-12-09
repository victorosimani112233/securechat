package com.securechat.signaling.gercekhayat

import com.google.firebase.messaging.Message
import com.securechat.signaling.FcmPushSender
import com.securechat.signaling.FcmTokenStore
import com.securechat.signaling.ServerPrivacy
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeAll
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestInstance

@TestInstance(TestInstance.Lifecycle.PER_CLASS)
class Snc04TwoCallWakesWithin3sTest {

    @BeforeAll
    fun setUp() {
        ServerPrivacy.initialize()
    }

    @Test
    fun `SNC-04 ayni aliciya 3 saniye icinde gelen ikinci arama uyandirmasi icin de push gider`() = runBlocking {
        val recipientId = UUID.randomUUID().toString()
        val hintKey = ByteArray(32) { (it + 11).toByte() }
        val captured = mutableListOf<Message>()
        val push = FcmPushSender.forDeliveryTest(
            registrationLookup = { FcmTokenStore.DeviceRegistration("synthetic-fcm-token-snc04", hintKey) },
            messageSender = { captured.add(it) },
        )

        val firstOfferRef = "offer-${"a".repeat(64)}"
        val secondOfferRef = "offer-${"b".repeat(64)}"

        val firstSent = push.sendWakeUpPush(
            recipientId = recipientId,
            messageType = "sdp_offer",
            silent = false,
            soundHint = null,
            offerRef = firstOfferRef,
        )
        assertTrue(firstSent, "Ilk arama uyandirmasi gonderilmeli")
        assertEquals(1, captured.size, "Ilk arama uyandirmasi tasiyiciya ulasmali")

        // 3 saniyelik pencere icinde ayni aliciya ikinci (farkli offerRef'li) arama uyandirmasi gelir.
        val secondSent = push.sendWakeUpPush(
            recipientId = recipientId,
            messageType = "sdp_offer",
            silent = false,
            soundHint = null,
            offerRef = secondOfferRef,
        )
        assertTrue(
            secondSent,
            "Ayni aliciya 3 saniye icinde gelen ikinci arama uyandirmasi icin de push gonderilmeli",
        )
        assertEquals(
            2,
            captured.size,
            "Ikinci arama uyandirmasi da FCM tasiyicisina iletilmeli",
        )
    }
}
