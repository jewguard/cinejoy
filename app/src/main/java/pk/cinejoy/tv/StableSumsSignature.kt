package pk.cinejoy.tv

import java.security.KeyFactory
import java.security.spec.X509EncodedKeySpec

object StableSumsSignature {
    const val SIG_ASSET_NAME = "SHA256SUMS.txt.sig"
    const val PUBLIC_KEY = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw=="
    private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    fun decodeBase64(text: String): ByteArray? {
        val clean = text.trim()
        if (clean.isEmpty() || clean.length % 4 != 0 || clean.length > 4096) return null
        val pad = clean.length - clean.trimEnd('=').length
        if (pad > 2) return null
        val out = java.io.ByteArrayOutputStream(clean.length / 4 * 3)
        var i = 0
        while (i < clean.length) {
            var chunk = 0
            for (j in 0 until 4) {
                val ch = clean[i + j]
                val value = if (ch == '=') {
                    if (i + j < clean.length - pad) return null
                    0
                } else {
                    val idx = ALPHABET.indexOf(ch)
                    if (idx < 0) return null
                    idx
                }
                chunk = (chunk shl 6) or value
            }
            out.write((chunk shr 16) and 0xFF)
            if (i + 4 < clean.length || pad < 2) out.write((chunk shr 8) and 0xFF)
            if (i + 4 < clean.length || pad < 1) out.write(chunk and 0xFF)
            i += 4
        }
        return out.toByteArray()
    }

    fun verify(sumsText: String?, signatureText: String?, publicKey: String = PUBLIC_KEY): Boolean {
        if (sumsText.isNullOrEmpty() || signatureText.isNullOrBlank()) return false
        return try {
            val keyBytes = decodeBase64(publicKey) ?: return false
            val sigBytes = decodeBase64(signatureText) ?: return false
            if (sigBytes.size < 8 || sigBytes.size > 72 || sigBytes[0] != 0x30.toByte()) return false
            val key = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(keyBytes))
            val verifier = java.security.Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(key)
            verifier.update(sumsText.toByteArray(Charsets.UTF_8))
            verifier.verify(sigBytes)
        } catch (_: Exception) {
            false
        }
    }
}
