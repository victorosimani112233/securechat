package com.securechat.app

import android.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal object PushHintCipher {
    private const val WIRE_PREFIX = "v1."
    private const val WIRE_LENGTH = 42
    private const val NONCE_BYTES = 12
    private const val TAG_BYTES = 16
    private const val TAG_BITS = TAG_BYTES * 8
    private const val CALL_REF_BYTES = NONCE_BYTES + 70 + TAG_BYTES
    private val aad = "securechat-push-hint:v1".toByteArray(Charsets.US_ASCII)
    private val callRefPurpose = "elcim.call-reference.v1".toByteArray(Charsets.UTF_8)
    private val callRefRegex = Regex("^offer-[0-9a-f]{64}$")

    fun openCallReference(key: ByteArray, encoded: String?): String? {
        if (key.size != 32 || encoded.isNullOrEmpty()) return null
        return try {
            val bytes = java.util.Base64.getDecoder().decode(encoded)
            if (bytes.size != CALL_REF_BYTES) return null
            val derived = Mac.getInstance("HmacSHA256").run {
                init(SecretKeySpec(key, "HmacSHA256"))
                doFinal(callRefPurpose)
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(derived, "AES"),
                GCMParameterSpec(TAG_BITS, bytes.copyOfRange(0, NONCE_BYTES))
            )
            val ref = cipher.doFinal(bytes.copyOfRange(NONCE_BYTES, bytes.size))
                .toString(Charsets.UTF_8)
            ref.takeIf { callRefRegex.matches(it) }
        } catch (_: Exception) {
            null
        }
    }

    fun open(key: ByteArray, wire: String): Char? {
        if (key.size != 32 || wire.length != WIRE_LENGTH || !wire.startsWith(WIRE_PREFIX)) {
            return null
        }
        return try {
            val encoded = wire.removePrefix(WIRE_PREFIX)
            val payload = Base64.decode(
                encoded,
                Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING
            )
            if (payload.size != NONCE_BYTES + 1 + TAG_BYTES) return null
            if (
                Base64.encodeToString(
                    payload,
                    Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING
                ) != encoded
            ) {
                return null
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(key, "AES"),
                GCMParameterSpec(TAG_BITS, payload.copyOfRange(0, NONCE_BYTES))
            )
            cipher.updateAAD(aad)
            val plaintext = cipher.doFinal(payload.copyOfRange(NONCE_BYTES, payload.size))
            plaintext.singleOrNull()?.toInt()?.toChar()?.takeIf { it == 'c' || it == 'm' }
        } catch (_: Exception) {
            null
        }
    }
}
