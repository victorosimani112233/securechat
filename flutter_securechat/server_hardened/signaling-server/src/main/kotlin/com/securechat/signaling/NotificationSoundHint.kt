package com.securechat.signaling

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Only the recipient's notification extension needs this context. APNs sees
 * a fixed-size randomized value. No sound preference is uploaded by the device. */
internal class NotificationSoundHint(
    private val senderId: String,
    private val deliveryId: String?,
    private val groupTag: String?,
    private val transportToken: String? = null,
) {
    val identifiesUserMessage: Boolean
        get() = deliveryId != null && groupTag != null && wireField.matches(deliveryId) && wireField.matches(groupTag)

    fun seal(deviceKey: ByteArray): String {
        val sender = MessageDigest.getInstance("SHA-256").digest(senderId.toByteArray(Charsets.UTF_8))
        val delivery = field(deliveryId) ?: ByteArray(32).also(random::nextBytes)
        // Reserved value for senders that predate sound tags.
        val context = sender + delivery + (field(groupTag) ?: ByteArray(32))
        return sealPushContext(deviceKey, "elcim.notification-sound.v1", context)
    }

    // Only the main app can open this reference and check its committed read state.
    fun sealReadReference(deviceKey: ByteArray): String? =
        field(transportToken)?.let { sealPushContext(deviceKey, "elcim.read-alert.v1", it) }

    private fun field(encoded: String?): ByteArray? =
        encoded?.takeIf { wireField.matches(it) }?.let { Base64.getUrlDecoder().decode(it) }

    companion object {
        private val random = SecureRandom()
        private val wireField = Regex("^[A-Za-z0-9_-]{43}$")
    }
}

private val contextRandom = SecureRandom()

internal fun sealPushContext(deviceKey: ByteArray, purpose: String, context: ByteArray): String {
    val key = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(deviceKey, "HmacSHA256"))
        doFinal(purpose.toByteArray(Charsets.UTF_8))
    }
    val nonce = ByteArray(12).also(contextRandom::nextBytes)
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
    return Base64.getEncoder().encodeToString(nonce + cipher.doFinal(context))
}
