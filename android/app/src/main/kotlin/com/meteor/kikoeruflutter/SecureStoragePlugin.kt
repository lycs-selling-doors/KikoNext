package com.meteor.kikoeruflutter

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.security.KeyStore
import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class SecureStoragePlugin(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val prefs = context.applicationContext.getSharedPreferences("kikonext_secure_prefs", Context.MODE_PRIVATE)
    private val channel = MethodChannel(
        messenger, "com.kikonext.app/secure_storage", StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue()
    )

    init { channel.setMethodCallHandler(this) }

    fun dispose() = channel.setMethodCallHandler(null)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val key = args?.get("key") as? String
        val value = args?.get("value") as? String
        if (key == null || (call.method == "write" && value == null)) {
            result.error("INVALID_ARGUMENT", "Expected a string key and a string value for write", null)
            return
        }
        // Serialize key creation and invalidation across Flutter engines.
        val response = try {
            synchronized(lock) {
                when (call.method) {
                    "read" -> read(key)
                    "write" -> write(key, requireNotNull(value))
                    "delete" -> prefs.edit().remove(key).commit()
                    "containsKey" -> prefs.contains(key)
                    else -> return result.notImplemented()
                }
            }
        } catch (_: Exception) {
            result.error("STORAGE_ERROR", "Android secure storage is unavailable", null)
            return
        }
        result.success(response)
    }

    private fun secret(): SecretKey {
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        return store.getKey(ALIAS, null) as? SecretKey ?: generateKey()
    }

    private fun generateKey(): SecretKey {
        val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply { init(spec) }.generateKey()
    }

    private fun invalidate() {
        KeyStore.getInstance(PROVIDER).apply { load(null) }.deleteEntry(ALIAS)
        prefs.edit().clear().commit()
    }

    private fun write(key: String, value: String): Boolean {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        try {
            cipher.init(Cipher.ENCRYPT_MODE, secret())
        } catch (_: KeyPermanentlyInvalidatedException) {
            invalidate()
            cipher.init(Cipher.ENCRYPT_MODE, secret())
        }
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        val blob = cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return prefs.edit().putString(key, Base64.getEncoder().encodeToString(blob)).commit()
    }

    private fun read(key: String): String? {
        try {
            val encoded = prefs.getString(key, null) ?: return null
            val blob = Base64.getDecoder().decode(encoded)
            require(blob.size >= IV_BYTES + 16)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(128, blob, 0, IV_BYTES))
            cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
            return cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES).toString(Charsets.UTF_8)
        } catch (_: KeyPermanentlyInvalidatedException) {
            invalidate()
            return null
        } catch (_: AEADBadTagException) {
            // Authentication failed, including a restored backup with a different device key.
        } catch (_: IllegalArgumentException) {
            // Invalid Base64 or truncated IV/tag.
        } catch (_: ClassCastException) {
            // Wrong preference type.
        }
        prefs.edit().remove(key).commit()
        return null
    }

    private companion object {
        val lock = Any()
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "com.kikonext.app.secure_storage.v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_BYTES = 12
    }
}
