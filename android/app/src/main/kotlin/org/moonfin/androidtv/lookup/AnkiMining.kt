package org.moonfin.androidtv.lookup

import android.text.TextUtils
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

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

private fun json(vararg pairs: Pair<String, Any?>) = JSONObject().apply { pairs.forEach { (k, v) -> put(k, v) } }

private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }

private fun JSONArray.strings() = (0 until length()).map { getString(it) }

private class Anki(
    private val url: String,
    private val apiKey: String,
) {
    fun call(
        action: String,
        params: JSONObject = JSONObject(),
    ): Any {
        val payload = json("version" to 6, "action" to action, "params" to params)
        if (apiKey.isNotEmpty()) payload.put("key", apiKey)
        // AnkiConnect can close the socket after each response, including between model discovery and addNote.
        val request =
            Request
                .Builder()
                .url(url)
                .header("Connection", "close")
                .post(payload.toString().toRequestBody("application/json".toMediaType()))
                .build()
        val result =
            lookupHttp.newCall(request).execute().use { response ->
                check(response.isSuccessful) { "AnkiConnect returned HTTP " + response.code }
                JSONObject(checkNotNull(response.body) { "Empty HTTP response" }.string())
            }
        check(result.has("error") && result.isNull("error")) { result.optString("error", "Invalid AnkiConnect response") }
        return result.get("result")
    }
}

private val fieldAliases =
    mapOf(
        "word" to listOf("Expression", "Word", "Term", "Front"),
        "meaning" to listOf("MainDefinition", "Definition", "Definitions", "Meaning", "Glossary", "Back"),
        "reading" to listOf("ExpressionReading", "Reading", "WordReading", "Kana"),
        "sentence" to listOf("Sentence", "Context", "Example Sentence"),
    )

private fun field(
    names: List<String>,
    aliases: List<String>,
) = aliases.firstNotNullOfOrNull { alias -> names.find { it.equals(alias, true) } }

private fun chooseModel(
    anki: Anki,
    override: String,
): Pair<String, List<String>> {
    val models = (anki.call("modelNames") as JSONArray).strings()
    val candidates =
        if (override.isNotBlank()) {
            listOf(override)
        } else {
            val families = listOf("senren", "lapis", "kiku")
            models
                .filter { Regex("""^(senren|lapis|kiku)(?![\p{L}\p{N}])""", RegexOption.IGNORE_CASE).containsMatchIn(it) }
                .sortedBy { name -> families.indexOfFirst { name.startsWith(it, true) } } + models.filter { it == "Basic" }
        }
    candidates.forEach { name ->
        val fields = (anki.call("modelFieldNames", json("modelName" to name)) as JSONArray).strings()
        val recognized = field(fields, fieldAliases.getValue("word")) != null && field(fields, fieldAliases.getValue("meaning")) != null
        if (override.isNotBlank() || recognized) {
            return name to fields
        }
    }
    error("Choose a note type in Japanese lookup settings")
}

private fun chooseDeck(
    anki: Anki,
    model: String,
    override: String,
): String {
    if (override.isNotBlank()) return override
    val decks = (anki.call("deckNames") as JSONArray).strings()
    if (decks.size == 1) return decks.single()
    val escaped = model.replace("\\", "\\\\").replace("\"", "\\\"")
    val recent = anki.call("findCards", json("query" to "note:\"$escaped\" added:30")) as JSONArray
    if (recent.length() > 0) {
        val sample = JSONArray((0 until recent.length()).map { recent.getLong(it) }.takeLast(40))
        val cards = (anki.call("cardsInfo", json("cards" to sample)) as JSONArray).objects()
        cards
            .groupingBy { it.getString("deckName") }
            .eachCount()
            .maxByOrNull { it.value }
            ?.let { return it.key }
    }
    return decks.firstOrNull { it.equals("Mining", true) } ?: decks.firstOrNull { it.equals("Japanese", true) } ?: "Default"
}

internal class AnkiMining(
    private val config: LookupConfig,
) {
    suspend fun mine(
        sentence: String,
        definition: Definition,
    ): String =
        withContext(Dispatchers.IO) {
            check(config.miningConfigured) { "Mining is off" }
            val anki = Anki(config.get("anki"), config.get("ankiKey"))
            val (model, names) = chooseModel(anki, config.get("model"))
            val deck = chooseDeck(anki, model, config.get("deck"))
            val fields = JSONObject()

            fun encode(value: String) = TextUtils.htmlEncode(value).replace("\n", "<br>")
            val values =
                mapOf(
                    "word" to definition.word,
                    "reading" to definition.reading,
                    "meaning" to definition.meaning,
                    "sentence" to sentence,
                )
            for ((slot, aliases) in fieldAliases) {
                val explicit = config.get("field-" + slot)
                val imported = config.get("imported-sentence").takeIf { slot == "sentence" && it.isNotBlank() }
                val name =
                    if (explicit.isBlank()) {
                        field(names, listOfNotNull(imported) + aliases)
                    } else {
                        field(names, listOf(explicit)) ?: error("Missing " + explicit + " on " + model)
                    }
                if (name == null) {
                    require(slot != "word" && slot != "meaning") { "Set the " + slot + " field in lookup settings" }
                } else {
                    check(!fields.has(name)) { "Choose a different field for " + slot }
                    val content =
                        if (slot == "meaning" && name == "Back") {
                            listOf(
                                definition.reading,
                                definition.meaning,
                                sentence,
                            ).filter(String::isNotBlank).joinToString("\n\n")
                        } else {
                            values.getValue(slot)
                        }
                    fields.put(name, encode(content))
                }
            }
            for ((aliases, value) in listOf(
                listOf("Frequency", "Frequencies") to definition.rank,
                listOf("PitchPosition", "pitchPositions") to definition.pitch,
                listOf("ExpressionFurigana") to
                    if (definition.reading != definition.word && definition.reading.isNotBlank()) {
                        definition.word + "[" + definition.reading + "]"
                    } else {
                        definition.word
                    },
            )) {
                field(names, aliases)?.takeUnless(fields::has)?.let { fields.put(it, encode(value)) }
            }
            val tags = config.get("tags").ifBlank { "kujirage" }.split(Regex("\\s+"))
            val payload =
                json(
                    "deckName" to deck,
                    "modelName" to model,
                    "fields" to fields,
                    "tags" to JSONArray(tags),
                    "options" to json("allowDuplicate" to config.allowDuplicate),
                )
            check(anki.call("addNote", json("note" to payload)) is Number) { "Anki did not return a note ID" }
            "Mined " + definition.word
        }
}
