package org.moonfin.androidtv.lookup

import android.content.Context
import android.icu.text.BreakIterator
import android.view.ViewConfiguration
import android.widget.Toast
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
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

    fun attach(context: Context, messenger: BinaryMessenger, store: JapaneseDictionaries) {
        val app = context.applicationContext
        val config = LookupConfig(app)
        val mining = AnkiMining(config)
        MethodChannel(messenger, "kujirage/lookup").setMethodCallHandler { call, result ->
            scope.launch {
                try {
                    fun arg(name: String) = requireNotNull(call.argument<String>(name))
                    val value: Any? = when (call.method) {
                        "enabled" -> config.enabled
                        "settings" -> settings.associateWith(config::get) + mapOf(
                            "enabled" to config.enabled,
                            "allowDuplicate" to config.allowDuplicate,
                            "longPressMs" to ViewConfiguration.getLongPressTimeout(),
                            "sentenceHint" to config.get("imported-sentence"),
                            "starters" to starters.map { it.name },
                        )
                        "dictionaries" -> mapOf(
                            "status" to store.status.value,
                            "installed" to store.installed.value.map {
                                mapOf("name" to it.directory.name, "source" to it.source, "enabled" to it.enabled)
                            },
                        )
                        "enable" -> { config.enabled = call.arguments as Boolean; null }
                        "setAllowDuplicate" -> { config.allowDuplicate = call.arguments as Boolean; null }
                        "set" -> { val key = arg("key"); require(key in settings); config.set(key, arg("value")); null }
                        "importNagare" -> { config.importAnkiSettings(); null }
                        "download" -> {
                            val name = arg("source")
                            val preset = starters.find { it.name == name }
                            store.download(preset?.url ?: name, name)
                            null
                        }
                        "importFile" -> { store.importFile(arg("path")); null }
                        "toggle", "moveUp", "remove" -> {
                            val entry = store.installed.value.first { it.directory.name == arg("name") }
                            when (call.method) {
                                "toggle" -> store.toggle(entry)
                                "moveUp" -> store.moveUp(entry)
                                else -> store.remove(entry)
                            }.join()
                            null
                        }
                        "tokens" -> {
                            val offsets = mutableListOf<Int>()
                            scanWords(store, arg("sentence")) { start, _ -> offsets.add(start); false }
                            offsets.ifEmpty { listOf(0) }
                        }
                        "lookup" -> lookup(store, config, call)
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

    // ICU provides lexical boundaries. Skip boundaries covered by a longer
    // dictionary match so inflections and compounds take one remote press.
    private suspend fun scanWords(
        store: JapaneseDictionaries,
        sentence: String,
        limit: Int = sentence.lastIndex,
        visit: (Int, List<Definition>) -> Boolean,
    ) {
        val words = BreakIterator.getWordInstance(Locale.JAPANESE).apply { setText(sentence) }
        var at = words.first()
        var covered = 0
        while (at != BreakIterator.DONE && at <= limit) {
            if (at >= covered && Character.isLetterOrDigit(sentence.codePointAt(at))) {
                val hits = store.lookup(sentence.substring(at))
                if (visit(at, hits)) return
                covered = at + (hits.firstOrNull()?.surface?.length ?: 1)
            }
            at = words.next()
        }
    }

    private suspend fun lookup(store: JapaneseDictionaries, config: LookupConfig, call: MethodCall): Map<String, Any> {
        val sentence = requireNotNull(call.argument<String>("sentence"))
        val tap = requireNotNull(call.argument<Int>("offset"))
        require(tap in sentence.indices)
        val exact = call.argument<Boolean>("exact") == true
        var start = tap
        var entries = emptyList<Definition>()
        if (!exact) {
            scanWords(store, sentence, tap) { at, hits ->
                if (hits.isNotEmpty() && tap < at + hits.first().surface.length) {
                    start = at
                    entries = hits
                    true
                } else false
            }
        }
        if (entries.isEmpty()) entries = store.lookup(sentence.substring(tap))
        val order = store.installed.value.map { it.directory.name }
        val pages = entries.groupBy { it.dictionary }.values.sortedBy { order.indexOf(it.first().dictionary) }.map { group ->
            val head = group.first()
            val meaning = group.filter { it.word == head.word && it.reading == head.reading }
                .map { it.meaning }.distinct().joinToString("\n")
            listOf(head.surface, head.word, head.reading, head.dictionary, meaning, head.rank, head.pitch)
        }
        val message = if (store.installed.value.none { it.enabled && it.kinds and 1 != 0 }) {
            "No active term dictionary · " + store.status.value
        } else "No definition at this position"
        return mapOf("start" to start, "pages" to pages, "message" to message, "mining" to config.miningConfigured)
    }
}
