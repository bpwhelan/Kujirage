package org.moonfin.androidtv.lookup

import android.content.Context
import androidx.core.content.edit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import org.json.JSONObject

internal class LookupConfig(
    context: Context,
) {
    private val prefs = context.getSharedPreferences("japanese-lookup", Context.MODE_PRIVATE)

    fun get(key: String) = prefs.getString(key, "").orEmpty()

    fun set(
        key: String,
        value: String,
    ) = prefs.edit {
        val trimmed = value.trim()
        if (key == "anki") {
            val oldAddress = get("anki").toHttpUrlOrNull()
            val newAddress = trimmed.toHttpUrlOrNull()
            val sameOrigin =
                oldAddress != null &&
                    newAddress != null &&
                    oldAddress.host == newAddress.host &&
                    oldAddress.port == newAddress.port &&
                    oldAddress.scheme == newAddress.scheme
            if (!sameOrigin) {
                remove("imported-sentence")
            }
        }
        putString(key, trimmed)
    }

    var enabled: Boolean
        get() = prefs.getBoolean("enabled", true)
        set(value) = prefs.edit { putBoolean("enabled", value) }

    var allowDuplicate: Boolean
        get() = prefs.getBoolean("allowDuplicate", true)
        set(value) = prefs.edit { putBoolean("allowDuplicate", value) }

    val miningConfigured: Boolean get() = get("anki").isNotBlank()

    suspend fun importAnkiSettings() {
        val base = requireNotNull(get("nagare").toHttpUrlOrNull()) { "Enter a Nagare address first" }
        val configUrl =
            base
                .newBuilder()
                .encodedPath(base.encodedPath.trimEnd('/') + "/api/config")
                .query(null)
                .fragment(null)
                .build()
        val anki =
            withContext(Dispatchers.IO) {
                val request =
                    Request
                        .Builder()
                        .url(configUrl)
                        .get()
                        .build()
                lookupHttp.newCall(request).execute().use { response ->
                    check(response.isSuccessful) { "Nagare returned HTTP " + response.code }
                    JSONObject(checkNotNull(response.body) { "Empty HTTP response" }.string()).getJSONObject("anki")
                }
            }
        check(base == get("nagare").toHttpUrlOrNull()) { "Nagare address changed. Import again." }
        val remote = requireNotNull(anki.optString("url").toHttpUrlOrNull()) { "Nagare has no valid AnkiConnect address" }
        val address =
            if (remote.host in setOf("localhost", "127.0.0.1", "::1", "host.docker.internal")) {
                remote.newBuilder().host(base.host).build()
            } else {
                remote
            }
        val oldAddress = get("anki").toHttpUrlOrNull()
        val changedServer =
            oldAddress != null &&
                (oldAddress.host != address.host || oldAddress.port != address.port || oldAddress.scheme != address.scheme)
        val sentenceField = anki.optJSONObject("fields")?.opt("sentence") as? String
        prefs.edit {
            if (changedServer) remove("ankiKey")
            putString("anki", address.toString())
            putString("imported-sentence", sentenceField?.trim().orEmpty())
        }
    }

}
