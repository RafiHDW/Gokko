package app.glaze.flutter

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/// Hands out the key that seals API keys and logins (see `SecretBox`).
///
/// The key is stored wrapped by another one inside the Android Keystore,
/// which never leaves this phone. The file sits in the no-backup folder, so
/// neither a cloud backup nor a transfer to a new phone copies it: there it
/// could not be opened anyway.
object SecretStore {
    const val CHANNEL = "app.glaze.flutter/secrets"

    private const val PROVIDER = "AndroidKeyStore"
    private const val ALIAS = "gokko_secrets_v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val NONCE_BYTES = 12
    private const val TAG_BITS = 128

    @Synchronized
    fun dataKey(context: Context): ByteArray {
        val file = File(context.noBackupFilesDir, "secrets_v1")
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        if (file.exists()) {
            if (store.containsAlias(ALIAS)) {
                // Any failure is reported, never answered with a new key:
                // the Keystore may work again at the next start.
                return unwrap(store.getKey(ALIAS, null) as SecretKey, file.readBytes())
            }
            // The Keystore was reset. Nothing can open this file again, but
            // it is not this code's to throw away.
            file.renameTo(File(file.path + ".lost-" + System.currentTimeMillis()))
        }
        val wrapping = store.getKey(ALIAS, null) as? SecretKey ?: createWrappingKey()
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val temp = File(file.path + ".tmp")
        FileOutputStream(temp).use {
            it.write(wrap(wrapping, key))
            it.fd.sync()
        }
        check(unwrap(wrapping, temp.readBytes()).contentEquals(key)) { "key not readable" }
        check(temp.renameTo(file)) { "key not saved" }
        return key
    }

    private fun createWrappingKey(): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).run {
            init(
                KeyGenParameterSpec.Builder(
                    ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            generateKey()
        }

    private fun wrap(wrapping: SecretKey, key: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, wrapping)
        return cipher.iv + cipher.doFinal(key)
    }

    private fun unwrap(wrapping: SecretKey, bytes: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(
            Cipher.DECRYPT_MODE,
            wrapping,
            GCMParameterSpec(TAG_BITS, bytes, 0, NONCE_BYTES)
        )
        return cipher.doFinal(bytes, NONCE_BYTES, bytes.size - NONCE_BYTES)
    }
}
