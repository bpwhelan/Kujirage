#include "engine.hpp"
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <map>

#ifdef _WIN32
#define KUJIRAGE_EXPORT extern "C" __declspec(dllexport)
#else
#define KUJIRAGE_EXPORT extern "C" __attribute__((visibility("default")))
#endif

// A private import can run alongside queries against already installed dictionaries.
namespace {
std::mutex reader;
std::unique_ptr<kujirage::Engine> engine;

template<typename F>
char* reply(F run) noexcept {
    std::string json;
    try {
        json = run();
    } catch (const std::exception& error) {
        if (glz::write_json(std::map<std::string, std::string>{{"error", error.what()}}, json))
            return nullptr;
    }
    auto* copy = static_cast<char*>(std::malloc(json.size() + 1));
    if (copy) std::memcpy(copy, json.c_str(), json.size() + 1);
    return copy;
}
}

KUJIRAGE_EXPORT void kujirage_free(char* result) { std::free(result); }

KUJIRAGE_EXPORT char* kujirage_import(const char* archive, const char* staging) {
    return reply([&] {
        std::string json;
        if (glz::write_json(kujirage::import_archive(archive, staging), json))
            throw std::runtime_error("Could not read dictionary title");
        return json;
    });
}

KUJIRAGE_EXPORT char* kujirage_load(const char* dictionaries) {
    return reply([&] {
        std::vector<std::tuple<std::string, int>> entries;
        if (glz::read_json(entries, std::string_view(dictionaries)))
            throw std::runtime_error("Invalid dictionary list");
        auto next = std::make_unique<kujirage::Engine>();
        std::vector<std::string> paths;
        for (const auto& [path, kinds] : entries) {
            next->add(path, kinds);
            paths.push_back(path);
        }
        if (!next->query.set_dict_order(paths))
            throw std::runtime_error("Could not open dictionary index");
        std::lock_guard lock(reader);
        engine = std::move(next);
        return std::string("null");
    });
}

KUJIRAGE_EXPORT char* kujirage_find(const char* suffix) {
    return reply([&] {
        std::lock_guard lock(reader);
        return engine ? engine->find(suffix) : std::string("[]");
    });
}
