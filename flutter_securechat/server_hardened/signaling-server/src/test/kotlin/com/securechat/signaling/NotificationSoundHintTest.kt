package com.securechat.signaling

import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Test

class NotificationSoundHintTest {
    @Test
    fun `only the recipient extension key opens a randomized fixed width sound hint`() {
        val deviceKey = ByteArray(32) { it.toByte() }
        val hint = NotificationSoundHint("alice", "ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8", "AEZI_oyPyLBIX-AhsfnLzjhOyNvBPxYqvE3B0WbOBPs")
        val encoded = hint.seal(deviceKey)
        assertNotEquals(encoded, hint.seal(deviceKey))
        val raw = Base64.getDecoder().decode(encoded)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val extensionKey = Base64.getDecoder().decode("JmQZfKslXnzvCGPnkk7/JBv2K43WUjXS1XONH66BVY4=")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(extensionKey, "AES"), GCMParameterSpec(128, raw.copyOfRange(0, 12)))
        val expected = Base64.getDecoder().decode("K9gGyX8OAK8aH8Myj6djqSaXI8jbj6xPk69x2xhtbpAgISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+PwBGSP6Mj8iwSF/gIbH5y844TsjbwT8WKrxNwdFmzgT7")
        assertArrayEquals(expected, cipher.doFinal(raw.copyOfRange(12, raw.size)))
    }
}
