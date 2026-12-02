#include <jni.h>
#include <array>
#include <memory>
#include <stdexcept>
#include <utf8.h>
#include "hoshidicts/importer.hpp"
#include "hoshidicts/lookup.hpp"
#include "json/yomitan_parser.hpp"
#include "zip/zip.hpp"

namespace {
std::string fromJava(JNIEnv* env, jstring value) {
    std::u16string chars(env->GetStringLength(value), 0);
    env->GetStringRegion(value, 0, chars.size(), reinterpret_cast<jchar*>(chars.data()));
    return utf8::utf16to8(chars);
}

jstring toJava(JNIEnv* env, const std::string& text) {
    auto chars = utf8::utf8to16(text);
    return env->NewString(reinterpret_cast<const jchar*>(chars.data()), chars.size());
}

void fail(JNIEnv* env, const std::exception& error) {
    env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), error.what());
}

struct Engine {
    DictionaryQuery query;
    Deinflector deinflector;
    Lookup lookup{query, deinflector};
};

// Kotlin serializes query/reload. Import builds a private staging directory
// and never touches the memory-mapped dictionaries of the current reader.
std::unique_ptr<Engine> engine;
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_moonfin_androidtv_lookup_Hoshi_importArchive(
    JNIEnv* env, jobject, jstring archive, jstring staging) {
    try {
        auto file = fromJava(env, archive);
        // Check the title using the same archive and parser as the importer.
        // Upstream uses it as an output directory (including error cleanup).
        {
            Zip zip;
            if (!zip.open(file)) throw std::runtime_error("Invalid ZIP archive");
            int idx = zip.find("index.json");
            if (idx < 0) throw std::runtime_error("Missing Yomitan index.json");
            auto json = zip.read(idx);
            Index index;
            if (!yomitan_parser::parse_index(json, index) || index.title.empty() ||
                index.title == "." || index.title == ".." ||
                index.title.find_first_of("/\\") != std::string_view::npos ||
                index.title.find('\0') != std::string_view::npos) {
                throw std::runtime_error("Invalid dictionary title");
            }
            if (index.sourceLanguage && *index.sourceLanguage != "ja")
                throw std::runtime_error("Choose a Japanese dictionary");
        }
        auto result = dictionary_importer::import(file, fromJava(env, staging), true);
        if (!result.success) throw std::runtime_error(result.error);
        return toJava(env, result.title);
    } catch (const std::exception& e) { fail(env, e); return nullptr; }
}

extern "C" JNIEXPORT void JNICALL
Java_org_moonfin_androidtv_lookup_Hoshi_load(
    JNIEnv* env, jobject, jobjectArray directories, jintArray kinds) {
    try {
        auto next = std::make_unique<Engine>();
        for (int i = 0; i < env->GetArrayLength(directories); ++i) {
            auto name = static_cast<jstring>(env->GetObjectArrayElement(directories, i));
            auto path = fromJava(env, name);
            env->DeleteLocalRef(name);
            jint flags;
            env->GetIntArrayRegion(kinds, i, 1, &flags);
            if (flags & 1) next->query.add_term_dict(path);
            if (flags & 2) next->query.add_freq_dict(path);
            if (flags & 4) next->query.add_pitch_dict(path);
        }
        engine = std::move(next);
    } catch (const std::exception& e) { fail(env, e); }
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_moonfin_androidtv_lookup_Hoshi_find(JNIEnv* env, jobject, jstring suffix) {
    try {
        std::vector<std::array<std::string, 7>> rows;
        for (auto& hit : engine->lookup.lookup(fromJava(env, suffix))) {
            std::string rank, pitch;
            for (auto& source : hit.term.frequencies) {
                if (!source.frequencies.empty()) {
                    rank = source.frequencies.front().display_value;
                    if (rank.empty()) rank = std::to_string(source.frequencies.front().value);
                    break;
                }
            }
            for (auto& source : hit.term.pitches) {
                if (!source.pitches.empty()) {
                    pitch = std::to_string(source.pitches.front().position);
                    break;
                }
            }
            for (auto& entry : hit.term.glossaries) {
                rows.push_back({hit.matched, hit.term.expression, hit.term.reading,
                                entry.dict_name, entry.glossary, rank, pitch});
            }
        }
        std::string json;
        if (glz::write_json(rows, json)) throw std::runtime_error("Could not read definitions");
        return toJava(env, json);
    } catch (const std::exception& e) { fail(env, e); return nullptr; }
}
