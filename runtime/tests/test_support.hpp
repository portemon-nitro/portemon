// Small Release-active assertions for native runtime tests.
#pragma once

#include "runtime/src/codec/value.hpp"

#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {

inline int failures = 0;

inline void check(bool condition, std::string_view expression, std::string_view file, int line) {
    if (condition) {
        return;
    }
    ++failures;
    std::cerr << file << ':' << line << ": check failed: " << expression << '\n';
}

inline producer::LiteralValue native_definitions() {
    auto table = std::make_shared<producer::LiteralValue::Table>();
    const auto field = [](const char* name, const char* value) {
        return producer::LiteralEntry{producer::LiteralKey{std::string(name)},
                                      producer::LiteralValue{std::string(value)}};
    };
    const auto domain = [&table](const char* name, std::vector<producer::LiteralEntry> fields) {
        table->entries.push_back(
            producer::LiteralEntry{producer::LiteralKey{std::string(name)},
                                   producer::LiteralValue{producer::LiteralValue::TableOwner(
                                       std::make_shared<const producer::LiteralValue::Table>(
                                           producer::LiteralValue::Table{std::move(fields)}))}});
    };
    domain("map", {field("cacheFormat", "map-cache-v8"), field("sceneSchema", "g4-map-scene-v14"),
                   field("terrainSchema", "g4-terrain-surfaces-v1")});
    domain("model", {field("schema", "g4-model-v7")});
    domain("world", {field("schema", "g4-world-v1")});
    domain("fieldCells", {field("cacheFormat", "field-cell-cache-v4"),
                          field("indexSchema", "g4-field-cell-index-v3"),
                          field("cellSchema", "g4-field-cell-v5")});
    domain("fieldCamera", {field("cacheFormat", "g4-field-camera-cache-v1"),
                           field("schema", "g4-field-camera-profiles-v1")});
    domain("fieldMapData", {field("cacheFormat", "g4-field-map-cache-v2"),
                            field("fieldSchema", "g4-field-map-v19")});
    domain("scripts",
           {field("cacheFormat", "script-cache-v8"), field("indexSchema", "g4-script-index-v6"),
            field("memberSchema", "g4-script-member-v1")});
    domain("fieldWeather", {field("cacheFormat", "field-weather-cache-v1"),
                            field("schema", "g4-field-weather-v1")});
    domain("fieldEmotes",
           {field("cacheFormat", "field-emotes-cache-v4"), field("schema", "g4-field-emote-v3")});
    domain("mons",
           {field("cacheFormat", "mon-cache-v5"), field("catalogSchema", "g4-mon-catalog-v7"),
            field("iconManifestSchema", "g4-mon-icon-manifest-v2"),
            field("portraitManifestSchema", "g4-mon-portrait-manifest-v3")});
    domain("battleData",
           {field("cacheFormat", "battle-data-cache-v5"), field("schema", "g4-battle-data-v5")});
    domain("trainerCatalog", {field("cacheFormat", "trainer-catalog-cache-v3"),
                              field("schema", "g4-trainer-catalog-v3")});
    domain("encounterCatalog", {field("cacheFormat", "encounter-catalog-cache-v1"),
                                field("schema", "g4-encounter-catalog-v1")});
    domain("items", {field("catalogSchema", "g4-item-catalog-v6")});
    domain("pokemonCare", {field("catalogSchema", "g4-pokemon-care-catalog-v2")});
    domain("audio",
           {field("cacheFormat", "g4-audio-cache-v1"), field("indexSchema", "g4-audio-index-v5"),
            field("sequenceSchema", "g4-audio-sequence-v9"),
            field("bankSchema", "g4-audio-bank-v5"), field("sampleSchema", "g4-audio-sample-v4")});
    return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(table))};
}

} // namespace portemon::runtime::tests

#define PORTEMON_CHECK(expression)                                                                 \
    ::portemon::runtime::tests::check(static_cast<bool>(expression), #expression, __FILE__,        \
                                      __LINE__)
