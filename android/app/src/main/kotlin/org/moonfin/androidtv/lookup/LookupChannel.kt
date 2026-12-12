package org.moonfin.androidtv.lookup

import android.content.Context
import android.icu.text.BreakIterator
import android.view.ViewConfiguration
import android.widget.Toast
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.Locale

internal object LookupChannel {
    private val settings = listOf("remoteKeys", "anki", "ankiKey", "nagare", "deck", "model", "tags", "field-word", "field-reading", "field-meaning", "field-sentence")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mineLock = Mutex()

    fun attach(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        val config = LookupConfig(app)
        val mining = AnkiMining(config)
        MethodChannel(messenger, "kujirage/lookup").setMethodCallHandler { call, result ->
            scope.launch {
                try {
                    fun arg(name: String) = requireNotNull(call.argument<String>(name))
                    val value: Any? = when (call.method) {
                        "enabled" -> config.enabled
                        "miningConfigured" -> config.miningConfigured
                        "settings" -> settings.associateWith(config::get) + mapOf(
                            "enabled" to config.enabled,
                            "allowDuplicate" to config.allowDuplicate,
                            "longPressMs" to ViewConfiguration.getLongPressTimeout(),
                            "sentenceHint" to config.get("imported-sentence"),
                        )
                        "enable" -> { config.enabled = call.arguments as Boolean; null }
                        "setAllowDuplicate" -> { config.allowDuplicate = call.arguments as Boolean; null }
                        "set" -> { val key = arg("key"); require(key in settings); config.set(key, arg("value")); null }
                        "importNagare" -> { config.importAnkiSettings(); null }
                        "legacyDictionaryPreferences" -> app
                            .getSharedPreferences("japanese-dictionaries", Context.MODE_PRIVATE).all
                            .filterKeys { it.startsWith("order/") || it.startsWith("off/") }
                        "tokens" -> wordStarts(arg("sentence"))
                        "mine" -> {
                            val row = requireNotNull(call.argument<List<String>>("entry"))
                            val d = Definition(row[0], row[1], row[2], row[3], row[4], row[5], row[6])
                            val message = mineLock.withLock { mining.mine(arg("sentence"), d) }
                            Toast.makeText(app, message, Toast.LENGTH_SHORT).show()
                            null
                        }
                        else -> { result.notImplemented(); return@launch }
                    }
                    result.success(value)
                } catch (e: Exception) {
                    result.error("lookup", e.message ?: "Lookup failed", null)
                }
            }
        }
    }

    private fun wordStarts(sentence: String): List<Int> {
        val words = BreakIterator.getWordInstance(Locale.JAPANESE).apply { setText(sentence) }
        val starts = mutableListOf<Int>()
        var at = words.first()
        while (at != BreakIterator.DONE && at < sentence.length) {
            if (Character.isLetterOrDigit(sentence.codePointAt(at))) starts.add(at)
            at = words.next()
        }
        return starts
    }
}
