package org.moonfin.androidtv.lookup

import android.content.Context
import androidx.annotation.Keep
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.io.InputStream
import java.util.UUID

@Keep
internal object Hoshi {
    init {
        System.loadLibrary("kujirage_lookup")
    }

    external fun importArchive(
        archive: String,
        staging: String,
    ): String

    external fun load(
        directories: Array<String>,
        kinds: IntArray,
    )

    external fun find(suffix: String): String
}

internal data class Starter(
    val name: String,
    val url: String,
    val automatic: Boolean = true,
)

internal val starters =
    listOf(
        Starter("Jitendex", "https://github.com/stephenmk/stephenmk.github.io/releases/latest/download/jitendex-yomitan.zip"),
        Starter(
            "Bee’s Ultimate Grammar Dictionary",
            "https://github.com/bee-san/bees-ultimate-grammar-dictionary/releases/latest/download/bees-ultimate-grammar-dictionary.zip",
        ),
        Starter("Jiten Frequency", "https://api.jiten.moe/api/frequency-list/download?downloadType=yomitan"),
        Starter("JMnedict names", "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMnedict.zip", false),
        Starter(
            "Bee’s Ultimate Kanji Dictionary",
            "https://github.com/bee-san/bees-ultimate-kanji-dictionary/releases/latest/download/bees-ultimate-kanji-dictionary.zip",
            false,
        ),
    )

internal data class InstalledDictionary(
    val directory: File,
    val source: String,
    val kinds: Int,
    val enabled: Boolean,
)

internal data class Definition(
    val surface: String,
    val word: String,
    val reading: String,
    val dictionary: String,
    val meaning: String,
    val rank: String,
    val pitch: String,
)

internal val lookupHttp = OkHttpClient.Builder().retryOnConnectionFailure(false).build()

internal class JapaneseDictionaries(
    private val context: Context,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val imports = Mutex()
    private val reader = Mutex()
    private val preferences = context.getSharedPreferences("japanese-dictionaries", Context.MODE_PRIVATE)
    private val root = File(context.filesDir, "japanese-dictionaries")
    val installed = MutableStateFlow<List<InstalledDictionary>>(emptyList())
    val status = MutableStateFlow("Opening dictionaries…")
    private var loaded = false

    fun start() =
        scope.launch {
            imports.withLock {
                root.mkdirs()
                root.listFiles { f -> f.name.startsWith(".import-") }?.forEach { it.deleteRecursively() }
                runCatching { refresh() }.onFailure { status.value = "Dictionary setup: " + it.message }
            }
            for (entry in starters.filter { it.automatic }) {
                if (!preferences.getBoolean("skip/" + entry.name, false) && installed.value.none { it.source == entry.name }) {
                    installUrl(entry.url, entry.name)
                }
            }
        }

    fun download(
        url: String,
        name: String = url,
    ) = scope.launch { installUrl(url, name) }

    private suspend fun installUrl(
        url: String,
        name: String,
    ) = import(name) { file ->
        lookupHttp.newCall(Request.Builder().url(url).build()).execute().use { response ->
            check(response.isSuccessful) { "Download returned HTTP " + response.code }
            checkNotNull(response.body) { "Empty HTTP response" }.byteStream().use { copy(it, file) }
        }
    }

    fun importFile(path: String) =
        scope.launch {
            import("Local ZIP") { file ->
                File(path).inputStream().use { copy(it, file) }
            }
        }

    private fun copy(
        stream: InputStream,
        file: File,
    ) {
        file.outputStream().buffered().use { stream.copyTo(it) }
    }

    private suspend fun import(
        source: String,
        download: (File) -> Unit,
    ) = imports.withLock {
        if (source != "Local ZIP" && installed.value.any { it.source == source }) return@withLock
        val staging = File(root, ".import-" + UUID.randomUUID())
        runCatching {
            check(staging.mkdirs()) { "Cannot create dictionary directory" }
            val archive = File(staging, "archive.zip")
            status.value = "Downloading or copying " + source
            download(archive)
            status.value = "Indexing " + source
            val output = File(staging, "index").apply { mkdir() }
            val title = Hoshi.importArchive(archive.path, output.path)
            require(!title.startsWith(".")) { "Unsupported dictionary title" }
            val prepared = File(output, title)
            require(kinds(prepared) != 0) { "Choose a Japanese term, frequency or pitch dictionary" }
            File(prepared, "source.txt").writeText(source)
            val destination = File(root, title)
            check(!destination.exists()) { "Already installed: " + title }
            check(prepared.renameTo(destination)) { "Could not save dictionary" }
            preferences.edit().remove("skip/" + source).apply()
            refresh()
        }.onFailure { status.value = source + " — " + it.message }
        staging.deleteRecursively()
    }

    private fun kinds(directory: File): Int {
        val counts = JSONObject(File(directory, "index.json").readText()).getJSONObject("counts")
        val meta = counts.optJSONObject("termMeta")
        var flags = if ((counts.optJSONObject("terms")?.optInt("total") ?: 0) > 0) 1 else 0
        if ((meta?.optInt("freq") ?: 0) > 0) flags = flags or 2
        if ((meta?.optInt("pitch") ?: 0) > 0) flags = flags or 4
        return flags
    }

    private suspend fun refresh() =
        reader.withLock {
            fun priority(entry: InstalledDictionary): Int {
                val preset = starters.indexOfFirst { it.name == entry.source }
                val default = if (preset >= 0) preset else starters.size
                return preferences.getInt("order/" + entry.directory.name, 1000 + default)
            }
            val list =
                root
                    .listFiles()
                    .orEmpty()
                    .filter { it.isDirectory && !it.name.startsWith(".") }
                    .map {
                        InstalledDictionary(
                            it,
                            File(it, "source.txt").readText(),
                            kinds(it),
                            !preferences.getBoolean("off/" + it.name, false),
                        )
                    }.sortedWith(compareBy(::priority, { it.directory.name }))
            val enabled = list.filter { it.enabled }
            Hoshi.load(enabled.map { it.directory.path }.toTypedArray(), enabled.map { it.kinds }.toIntArray())
            installed.value = list
            loaded = true
            status.value = if (list.isEmpty()) "Waiting for a dictionary" else "Ready"
        }

    fun toggle(entry: InstalledDictionary) =
        scope.launch {
            imports.withLock {
                preferences.edit().putBoolean("off/" + entry.directory.name, entry.enabled).apply()
                refresh()
            }
        }

    fun moveUp(entry: InstalledDictionary) =
        scope.launch {
            imports.withLock {
                val ordered = installed.value.toMutableList()
                val index = ordered.indexOf(entry)
                if (index < 1) return@withLock
                ordered.add(index - 1, ordered.removeAt(index))
                val edit = preferences.edit()
                ordered.forEachIndexed { i, dictionary -> edit.putInt("order/" + dictionary.directory.name, i) }
                edit.apply()
                refresh()
            }
        }

    fun remove(entry: InstalledDictionary) =
        scope.launch {
            imports.withLock {
                preferences
                    .edit()
                    .putBoolean("skip/" + entry.source, true)
                    .remove("off/" + entry.directory.name)
                    .remove("order/" + entry.directory.name)
                    .apply()
                entry.directory.deleteRecursively()
                refresh()
            }
        }

    suspend fun lookup(text: String): List<Definition> =
        withContext(Dispatchers.Default) {
            reader.withLock {
                if (!loaded) return@withLock emptyList()
                val result = JSONArray(Hoshi.find(text))
                val rows =
                    (0 until result.length()).map { i ->
                        val row = result.getJSONArray(i)
                        Definition(
                            row.getString(0),
                            row.getString(1),
                            row.getString(2),
                            row.getString(3),
                            glossary(row.getString(4)),
                            row.getString(5),
                            row.getString(6),
                        )
                    }
                rows.takeWhile { it.surface == rows.first().surface }.filter { it.meaning.isNotBlank() }
            }
        }
}

private fun glossary(raw: String): String {
    fun render(node: Any?): String =
        when (node) {
            is String -> {
                node
            }

            is JSONArray -> {
                (0 until node.length()).joinToString("") { render(node.opt(it)) }
            }

            is JSONObject -> {
                val body = render(node.opt("content"))
                val data = node.optJSONObject("data")
                when (data?.optString("content")) {
                    "extra-info", "forms" -> {
                        ""
                    }

                    "sense-group", "sense" -> {
                        "\n" + body.trim() + "\n"
                    }

                    "glossary" -> {
                        body.trim().removePrefix("• ").replace("\n• ", ", ") + "\n"
                    }

                    else -> {
                        when (node.optString("tag")) {
                            "li" -> "\n• " + body.trim()
                            "br" -> "\n"
                            "div", "p", "ul", "ol", "tr" -> "\n" + body + "\n"
                            "img" -> node.optString("alt").ifBlank { node.optString("description") }
                            "rt", "rp" -> ""
                            "span" -> if (data?.optString("class") == "tag") "[" + body + "] " else body
                            else -> body
                        }
                    }
                }
            }

            else -> {
                ""
            }
        }
    val value = runCatching { JSONTokener(raw).nextValue() }.getOrNull()
    return (
        if (value is JSONArray) {
            (0 until value.length()).joinToString("\n") { render(value.opt(it)) }
        } else {
            render(value).ifBlank { raw }
        }
    ).replace(Regex("\n[ \t]*\n+"), "\n").trim()
}
