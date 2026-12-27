// Source plan, script discovery, source facts, SPL and overlay inputs.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct SourceMapRecord final {
    std::uint32_t id;
    std::string symbol;
    std::string map_code;
    std::uint32_t matrix_member_id;
    std::uint32_t area_data_member_id;
    std::string map_section;
    std::uint16_t map_section_native_id;
    std::string follow_mode;
    std::uint32_t mom_call_intro_param = 0;
    bool outgoing_calls = false;
    bool incoming_calls = false;
};

struct SourceScriptName final {
    std::uint32_t id;
    std::string value;
};

struct SourceScriptResource final {
    std::uint32_t script_index;
    std::string resource_id;
    friend bool operator==(const SourceScriptResource&, const SourceScriptResource&) = default;
};

struct SourceScriptMember final {
    std::uint32_t member_id;
    std::vector<SourceScriptResource> resources;
    friend bool operator==(const SourceScriptMember&, const SourceScriptMember&) = default;
};

struct SourceScriptGroup final {
    std::uint32_t threshold;
    std::uint32_t member;
};

struct SourceScriptBank final {
    std::uint32_t member_id;
    std::uint32_t bank_id;
};

struct SourceSequenceSymbol final {
    std::uint32_t sequence_id;
    std::string symbol;
};

struct SourceScriptConfig final {
    std::string cache_format;
    std::string index_schema;
    std::string member_schema;
    std::string command_catalog;
    std::string std_catalog;
    std::string member_banks;
    std::string archive_symbol;
    std::string archive_alias;
    std::uint32_t archive_narc_id;
};

struct SourcePlan final {
    std::string map_matrices_path;
    std::string scripts_path;
    std::string sound_path;
    std::vector<SourceMapRecord> map_catalog;
    std::vector<std::uint32_t> message_bank_ids;
    std::vector<std::uint32_t> map_data_ids;
    std::vector<SourceScriptName> std_script_names;
    std::vector<SourceScriptGroup> std_script_groups;
    std::vector<SourceScriptBank> script_member_banks;
    std::vector<SourceSequenceSymbol> sequence_symbols;
    SourceScriptConfig script_config;
};

// One width variant: extra operand widths appended when every present
// `when` test matches the first decoded operand (oracle variant order,
// first match wins; a non-number first operand matches nothing).
struct ScriptCommandVariant final {
    std::vector<std::uint8_t> extra_widths;
    std::optional<std::uint32_t> equal;
    std::optional<std::uint32_t> not_equal;
    std::optional<std::uint32_t> min;
    std::optional<std::uint32_t> max;
    std::vector<std::uint32_t> values;
    bool has_values = false;
};

struct ScriptCommandRecord final {
    std::uint32_t opcode;
    std::string name;
    std::vector<std::uint8_t> widths;
    std::optional<std::string> classification;
    std::vector<ScriptCommandVariant> variants;
    std::optional<std::string> feature;
    std::optional<std::string> disposition;
    std::optional<std::string> deferred_reason;
    std::optional<std::string> deferred_note;
};

struct ScriptMovementRecord final {
    std::uint32_t code;
    std::string name;
    std::uint32_t args;
};

struct ScriptProductionNeed final {
    std::string operation;
    std::vector<std::string> asset_keys;
    friend bool operator==(const ScriptProductionNeed&, const ScriptProductionNeed&) = default;
};

struct ScriptRibbonField final {
    std::string bit_group;
    std::uint32_t bit = 0;
};

struct ScriptEventKey final {
    std::string variable;
    std::uint32_t magic = 0;
};

struct ScriptMemberOperation final {
    std::string scripts_path;
    std::vector<ScriptCommandRecord> command_catalog;
    std::vector<ScriptMovementRecord> movement_catalog;
    std::vector<ScriptProductionNeed> production_needs;
    std::vector<SourceScriptName> std_script_names;
    std::vector<SourceScriptName> variable_names;
    std::vector<SourceScriptName> spawn_names;
    std::vector<std::string> badge_keys;
    std::vector<ScriptRibbonField> ribbon_fields;
    std::vector<ScriptEventKey> event_keys;
    std::vector<SourceScriptBank> member_banks;
    SelectorIdOutput bundle;
};

struct ScriptSummaryOperation final {
    FileOutput index;
    FileOutput coverage;
};
struct SourceFactSelection final {
    std::string role;
    RasterSourceInput source;
    // When set, the selection's raw stored bytes ride the result as a
    // small-value projection (bounded by the operation byte cap).
    bool values = false;
    // When set (values only), a missing member projects as an empty
    // fact instead of failing the job (optional height bytes).
    bool optional_values = false;
};

struct SourceFactsOperation final {
    std::vector<SourceFactSelection> selections;
    // Hard cap on the total bytes any values selections may return.
    std::uint32_t max_value_bytes = 0U;
    // Scoped trainer-tables values kind: admits a cap up to 65536 bytes
    // (u16-offset-bounded pair tables) instead of the standard 4096.
    bool trainer_table_values = false;
};

// SPL particle compilation (nitro.spl.particles): one SPL member becomes
// its normalized emitter/texture records plus the staged texture images
// named by the id binding, mirroring the shared particle compiler.
struct SplParticlesOperation final {
    RasterSourceInput source;
    IdOutput textures;
    // When set, the SPL member must carry exactly this emitter count;
    // absent derives the count from the member itself.
    std::optional<std::uint32_t> emitter_count;
    // Staged texture records (format + source hash beside the image) or
    // the plain records (image/sampler/alpha only); absent is staged.
    bool staged_shape = true;
    // Embedded-pixel form: texture records carry raw RGBA pixels and no
    // texture files publish (transition particle payloads).
    bool embed_pixels = false;
};

struct SplParticlesResult final {
    LiteralValue emitters;
    LiteralValue textures;
    std::vector<std::string> texture_paths;
    // SHA-1 of each staged texture file, parallel to texture_paths; the
    // consumer is a Lua finalizer reproducing a marker hash over the
    // staged bytes it cannot read itself.
    std::vector<std::string> texture_sha1s;
    friend bool operator==(const SplParticlesResult&, const SplParticlesResult&) = default;
};

// Bounded overlay word read (hgss.overlay_words): consecutive
// little-endian u16 words at one RAM address inside one overlay image.
// The consumer is a Lua finalizer resolving one table entry (the battle
// ball fade-color table) without a domain assembler.
struct OverlayWordsOperation final {
    std::string cpu;
    std::uint32_t overlay_id = 0;
    std::uint32_t address = 0;
    std::uint32_t count = 0;
    // Optional u32 pointer-table entry resolving the read address (the
    // score/route payload tables): address is then ignored.
    std::optional<std::uint32_t> pointer_table_address;
    std::optional<std::uint32_t> pointer_index;
};

struct OverlayWordsResult final {
    std::vector<std::uint32_t> words;
    friend bool operator==(const OverlayWordsResult&, const OverlayWordsResult&) = default;
};

// hgss.pokemon_care result projection: the assembled catalog value itself.
// The sole consumer is the Lua family finalizer, which needs the catalog
// table to reproduce the family marker dependency hash exactly; the
// published catalog file bytes are unchanged.
struct ScriptUnsupported final {
    std::uint32_t opcode;
    std::string original_name;
    std::uint32_t source_offset;
    friend bool operator==(const ScriptUnsupported&, const ScriptUnsupported&) = default;
};

struct ScriptOpcodeCoverage final {
    std::uint32_t opcode;
    std::string name;
    std::uint32_t occurrences;
    std::uint32_t unsupported_occurrences;
    friend bool operator==(const ScriptOpcodeCoverage&, const ScriptOpcodeCoverage&) = default;
};

struct ScriptMemberResourceFacts final {
    std::uint32_t script_index;
    std::string resource_id;
    std::uint32_t source_offset;
    std::uint32_t instruction_count;
    std::uint32_t reachable_instruction_count;
    std::vector<std::string> audio_sequences;
    std::vector<std::string> script_targets;
    std::vector<std::string> asset_needs;
    std::vector<ScriptUnsupported> unsupported;
    std::vector<ScriptOpcodeCoverage> opcodes;
    friend bool operator==(const ScriptMemberResourceFacts&,
                           const ScriptMemberResourceFacts&) = default;
};

struct ScriptMemberResult final {
    std::uint32_t member_id;
    std::string generation_key;
    std::string marker;
    std::vector<SourceScriptResource> resources;
    std::vector<std::uint32_t> source_offsets;
    std::vector<ScriptMemberResourceFacts> resource_facts;
    std::vector<std::string> audio_sequences;
    std::vector<std::string> script_targets;
    std::vector<std::string> asset_needs;
    std::uint32_t instruction_count;
    std::uint32_t reachable_instruction_count;
    std::vector<ScriptUnsupported> unsupported;
    friend bool operator==(const ScriptMemberResult&, const ScriptMemberResult&) = default;
};

// The transitive audio closure of one planned script member: sorted unique
// canonical sequence symbols.
struct ScriptMemberAudio final {
    std::uint32_t member_id;
    std::vector<std::string> sequences;
    friend bool operator==(const ScriptMemberAudio&, const ScriptMemberAudio&) = default;
};

struct ScriptSummaryResult final {
    std::string generation_key;
    std::string marker;
    std::vector<std::uint32_t> member_ids;
    std::vector<ScriptMemberAudio> member_audio = {};
    friend bool operator==(const ScriptSummaryResult&, const ScriptSummaryResult&) = default;
};
struct SourceFactResult final {
    std::string role;
    std::string sha1;
    std::uint32_t size = 0;
    // ROM file identity, present only for whole-file sources.
    std::optional<std::uint32_t> file_id;
    // NARC member count, present only for whole-archive sources whose
    // stored bytes parse as a NARC container.
    std::optional<std::uint32_t> member_count = std::nullopt;
    // Raw stored bytes, present only for selections that requested values.
    std::optional<std::vector<std::uint8_t>> values = std::nullopt;
    friend bool operator==(const SourceFactResult&, const SourceFactResult&) = default;
};
struct SourceFactsResult final {
    std::vector<SourceFactResult> facts;
    friend bool operator==(const SourceFactsResult&, const SourceFactsResult&) = default;
};

// One resource record resolved from a resdat list/header selection,
// carrying the stored member hash the recipe provenance records.

} // namespace portemon::runtime::producer
