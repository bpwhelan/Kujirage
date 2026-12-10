#pragma once
#include <array>
#include <memory>
#include <stdexcept>
#include "hoshidicts/importer.hpp"
#include "hoshidicts/lookup.hpp"
#include "json/yomitan_parser.hpp"
#include "zip/zip.hpp"
#include "path_utils.hpp"

namespace kujirage {
inline std::string import_archive(const std::string& file, const std::string& staging) {
    // Check the title using the same archive and parser as the importer.
    // Upstream uses it as an output directory (including error cleanup).
    {
        Zip zip;
        if (!zip.open(path_utils::from_utf8(file))) throw std::runtime_error("Invalid ZIP archive");
        int idx = zip.find("index.json");
        if (idx < 0) throw std::runtime_error("Missing Yomitan index.json");
        auto json = zip.read(idx);
        Index index;
        if (!yomitan_parser::parse_index(json, index) || index.title.empty() ||
            index.title.front() == '.' ||
            index.title.find_first_of("/\\") != std::string_view::npos ||
            index.title.find('\0') != std::string_view::npos) {
            throw std::runtime_error("Invalid dictionary title");
        }
#ifdef _WIN32
        // Windows normalizes trailing dots/spaces and interprets device names and streams.
        std::string stem(index.title.substr(0, index.title.find('.')));
        for (char& c : stem) if (c >= 'a' && c <= 'z') c -= 'a' - 'A';
        if (index.title.find_first_of("<>:\"|?*") != std::string_view::npos ||
            index.title.back() == ' ' || index.title.back() == '.' ||
            std::ranges::any_of(index.title, [](unsigned char c) { return c < 32; }) ||
            stem == "CON" || stem == "PRN" || stem == "AUX" || stem == "NUL" ||
            (stem.size() == 4 && (stem.starts_with("COM") || stem.starts_with("LPT"))))
            throw std::runtime_error("Unsupported Windows dictionary title");
#endif
        if (index.sourceLanguage && *index.sourceLanguage != "ja")
            throw std::runtime_error("Choose a Japanese dictionary");
    }
    auto result = dictionary_importer::import(file, staging, true);
    if (!result.success) throw std::runtime_error(result.error);
    return result.title;
}

struct Engine {
    DictionaryQuery query;
    Deinflector deinflector;
    Lookup lookup{query, deinflector};

    void add(const std::string& path, int flags) {
        if (flags & 1) query.add_term_dict(path);
        if (flags & 2) query.add_freq_dict(path);
        if (flags & 4) query.add_pitch_dict(path);
    }

    std::string find(const std::string& suffix) {
        std::vector<std::array<std::string, 7>> rows;
        for (auto& hit : lookup.lookup(suffix)) {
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
        return json;
    }
};
}  // namespace kujirage
