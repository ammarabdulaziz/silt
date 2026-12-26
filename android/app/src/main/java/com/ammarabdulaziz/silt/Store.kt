package com.ammarabdulaziz.silt

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.ammarabdulaziz.silt.core.Decisions
import com.ammarabdulaziz.silt.core.Note
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** What Silt remembers between openings. The API key is locked with a key that never leaves the phone's secure hardware. */
class Store(c: Context) {
    private val p = c.getSharedPreferences("silt", Context.MODE_PRIVATE)
    var decisions: Decisions
        get() = Decisions.read(p.getString("decisions", null))
        set(v) = p.edit().putString("decisions", v.json()).apply()
    var notes: Map<String, Note>
        get() = runCatching { JSONObject(p.getString("notes", "{}")!!).let { o -> o.keys().asSequence().associateWith { k -> o.getJSONObject(k).let { Note(it.getString("w"), it.getString("e"), it.getString("a")) } } } }.getOrDefault(emptyMap())
        set(v) = p.edit().putString("notes", JSONObject().apply { v.forEach { (k, n) -> put(k, JSONObject().put("w", n.what).put("e", n.effect).put("a", n.advice)) } }.toString()).apply()
    var skippedUse: Boolean
        get() = p.getBoolean("skippedUse", false)
        set(v) = p.edit().putBoolean("skippedUse", v).apply()

    var key: String?
        get() = runCatching {
            val b = Base64.decode(p.getString("key", null) ?: return null, Base64.NO_WRAP)
            Cipher.getInstance(LOCK).run { init(Cipher.DECRYPT_MODE, lock(), GCMParameterSpec(128, b, 0, 12)); doFinal(b, 12, b.size - 12).decodeToString() }
        }.getOrNull()
        set(v) {
            if (v == null) { p.edit().remove("key").apply(); return }
            val c = Cipher.getInstance(LOCK).apply { init(Cipher.ENCRYPT_MODE, lock()) }
            p.edit().putString("key", Base64.encodeToString(c.iv + c.doFinal(v.toByteArray()), Base64.NO_WRAP)).apply()
        }
    private fun lock(): SecretKey {
        val s = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (s.getKey("silt", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder("silt", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private companion object { const val LOCK = "AES/GCM/NoPadding" }
}
