// Picture tracks, easy-chat, pokedex, phonebook and resdat-validate inputs.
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

struct PictureTrackSelection final {
    std::string key;
    std::uint32_t species = 0;
    friend bool operator==(const PictureTrackSelection&, const PictureTrackSelection&) = default;
};

struct PictureTracksOperation final {
    std::string metadata_path;
    std::string motion_path;
    std::vector<PictureTrackSelection> selections;
    bool project_script = false;
    bool project_headers = false;
};

// One raw picture-metadata script record projection (front or back
// entry): the cry delay and the ten authored frame-script steps,
// exactly as stored, without motion-program evaluation.
struct PictureScriptStepResult final {
    std::int32_t next = 0;
    std::int32_t duration = 0;
    std::int32_t x_offset = 0;
    std::int32_t auxiliary = 0;
    friend bool operator==(const PictureScriptStepResult&,
                           const PictureScriptStepResult&) = default;
};

struct PictureScriptResult final {
    std::int32_t cry_delay = 0;
    std::vector<PictureScriptStepResult> steps;
    friend bool operator==(const PictureScriptResult&, const PictureScriptResult&) = default;
};

// Easy Chat semantic data catalog (hgss.easy_chat_data): the retail
// dictionary/word/template extraction plus catalog encoding. All
// source selections are Lua-supplied; the species join consumes the
// typed MonCatalogResult dependency natively. Emits the catalog,
// provenance and completion marker files; no result projection.
struct EasyChatWordBankSelection final {
    std::uint32_t message_bank;
    std::uint32_t first_word_id;
    std::uint32_t word_count;
};

struct EasyChatGroupSelection final {
    std::string key;
    std::vector<std::uint32_t> word_ids;
};

// One initial-list candidate: either a single word identity or an
// alternative group of word identities (exactly one form is set).
struct EasyChatCandidateSelection final {
    std::optional<std::uint32_t> word_id;
    std::vector<std::uint32_t> alternatives;
};

struct EasyChatInitialSelection final {
    std::string key;
    std::vector<EasyChatCandidateSelection> candidates;
};

struct EasyChatGridCellSelection final {
    std::uint32_t char_code;
    std::uint32_t x;
    std::uint32_t y;
    std::uint32_t up;
    std::uint32_t down;
    std::uint32_t left;
    std::uint32_t right;
    std::uint32_t below_back;
    std::uint32_t above_back;
};

struct EasyChatMessageSelection final {
    std::uint32_t bank_id;
    std::uint32_t message_id;
};

struct EasyChatDataOperation final {
    std::string version_id;
    std::string messages_path;
    std::string cache_format;
    std::string catalog_schema;
    LiteralValue provenance_source;
    std::vector<FieldMessageGlyph> glyphs;
    std::vector<FieldMessageControlName> control_names;
    std::vector<EasyChatWordBankSelection> word_banks;
    std::vector<std::uint32_t> template_banks;
    std::uint32_t template_messages = 0;
    std::vector<std::uint32_t> interface_banks;
    std::uint32_t group_label_bank = 0;
    EasyChatMessageSelection category_empty;
    std::vector<EasyChatMessageSelection> tabs;
    std::vector<EasyChatMessageSelection> buttons;
    EasyChatMessageSelection prompt_answer;
    EasyChatMessageSelection prompt_incomplete;
    EasyChatMessageSelection prompt_quit;
    EasyChatMessageSelection ordinary;
    std::uint32_t greeting_base = 0;
    std::uint32_t greeting_count = 0;
    std::uint32_t trendy_base = 0;
    std::uint32_t trendy_count = 0;
    std::uint32_t seen_max_word_id = 0;
    std::uint32_t game_clear_max_word_id = 0;
    std::vector<EasyChatGroupSelection> groups;
    std::vector<EasyChatInitialSelection> initials;
    std::vector<EasyChatGridCellSelection> grid_cells;
    std::vector<std::uint32_t> primo_words;
    std::vector<std::vector<std::uint32_t>> avatar_choices;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> avatar_rows;
    FileOutput catalog_output;
    FileOutput provenance_output;
    FileOutput marker_output;
};

// Pokedex semantic data selections (hgss.pokedex_data): the Lua recipe
// supplies every source path, member count, order list and catalog
// policy table; the native core decodes the dex source tables and
// encodes the catalog artifact plus the compact Pokedex projection.
struct PokedexOrderedPolicySelection final {
    std::string key;
    std::uint32_t capacity = 0;
    bool remember_caught_variants = false;
    bool gendered = false;
    friend bool operator==(const PokedexOrderedPolicySelection&,
                           const PokedexOrderedPolicySelection&) = default;
};

struct PokedexAutomaticPolicySelection final {
    std::string key;
    std::uint32_t count = 0;
    friend bool operator==(const PokedexAutomaticPolicySelection&,
                           const PokedexAutomaticPolicySelection&) = default;
};

struct PokedexPichuVariantSelection final {
    std::uint32_t id = 0;
    std::uint32_t form = 0;
    std::string gender;
    friend bool operator==(const PokedexPichuVariantSelection&,
                           const PokedexPichuVariantSelection&) = default;
};

struct PokedexAltHeightFamilySelection final {
    std::string key;
    std::uint32_t base = 0;
    std::uint32_t forms = 0;
    bool half_facing = false;
    bool double_facing = false;
    std::uint32_t stride = 0;
    friend bool operator==(const PokedexAltHeightFamilySelection&,
                           const PokedexAltHeightFamilySelection&) = default;
};

struct PokedexAreaRecordSelection final {
    std::uint32_t bank_id = 0;
    std::uint32_t message_id = 0;
    std::uint32_t shape = 0;
    std::uint32_t offset_x = 0;
    std::uint32_t offset_y = 0;
    // Fixed marker-rect overrides for outdoor records whose retail
    // rect is corrected by symbol; unset fields keep the geometry
    // record's own value.
    std::optional<std::uint32_t> rect_x;
    std::optional<std::uint32_t> rect_y;
    std::optional<std::uint32_t> rect_width;
    std::optional<std::uint32_t> rect_height;
    friend bool operator==(const PokedexAreaRecordSelection&,
                           const PokedexAreaRecordSelection&) = default;
};

struct PokedexDataOperation final {
    std::string version_id;
    std::string language;
    std::string cache_format;
    std::string catalog_schema;
    LiteralValue provenance_source;
    std::string measures_base_path;
    std::string measures_origin_path;
    std::string slider_path;
    std::string habitat_path;
    std::string johto_inverse_path;
    std::string portrait_y_path;
    std::string portrait_y_alt_path;
    std::uint32_t measures_member_count = 0;
    std::uint32_t slider_member_count = 0;
    std::uint32_t habitat_member_count = 0;
    std::uint32_t inverse_member_count = 0;
    std::uint32_t portrait_y_member_count = 0;
    std::uint32_t portrait_y_alt_member_count = 0;
    std::vector<std::string> species_keys;
    std::uint32_t species_slots = 0;
    std::uint32_t slider_rows = 0;
    std::uint32_t johto_count = 0;
    std::vector<std::string> letter_order;
    std::vector<std::string> type_order;
    std::vector<std::string> shape_order;
    std::vector<std::uint32_t> habitat_bases;
    std::uint32_t mask_unknown = 0;
    std::uint32_t mask_johto = 0;
    std::uint32_t mask_kanto = 0;
    std::vector<std::string> completion_exclusions_national;
    std::vector<std::string> completion_exclusions_johto;
    std::vector<PokedexOrderedPolicySelection> ordered_policies;
    std::vector<PokedexAutomaticPolicySelection> automatic_families;
    std::vector<std::string> personality_families;
    std::vector<PokedexPichuVariantSelection> pichu_variants;
    std::vector<PokedexAltHeightFamilySelection> alt_height_families;
    std::vector<PokedexAreaRecordSelection> area_outdoor;
    std::vector<PokedexAreaRecordSelection> area_dungeon;
    std::uint32_t area_fallback_x = 0;
    std::uint32_t area_fallback_y = 0;
    std::uint32_t area_fallback_width = 0;
    std::uint32_t area_fallback_height = 0;
    LiteralValue text_bindings;
    LiteralValue search_text;
    LiteralValue entry_text;
    LiteralValue form_names;
    LiteralValue evaluation;
    std::vector<std::string> shape_option_order;
    std::vector<std::string> area_order;
    FileOutput catalog_output;
    FileOutput provenance_output;
    FileOutput marker_output;
};

// Footprint atlas (hgss.mon_footprint_atlas): packs one footprint per
// species in typed dex order; ordering derives only from the declared
// PokedexResult/MonCatalogResult dependencies.
struct MonFootprintAtlasResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const MonFootprintAtlasResult&,
                           const MonFootprintAtlasResult&) = default;
};

struct MonFootprintAtlasOperation final {
    std::string footprints_path;
    std::uint32_t cols = 0;
    std::uint32_t member_base = 0;
    FileOutput output;
};

// Compact Pokedex projection (hgss.pokedex_data result): exactly the
// presentation-facing facts the Lua finalize consumes — native
// language, national species order, per-region outdoor bounds,
// back-picture Y offsets (structured rows; the builder rebuilds the
// selector map through its MonCache owner), and text bindings. No
// full catalog copy.
struct PokedexRegionBoundsResult final {
    std::string region;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    friend bool operator==(const PokedexRegionBoundsResult&,
                           const PokedexRegionBoundsResult&) = default;
};

struct PokedexBackYOffsetResult final {
    std::string key;
    std::uint32_t form = 0;
    bool female = false;
    std::uint32_t offset = 0;
    friend bool operator==(const PokedexBackYOffsetResult&,
                           const PokedexBackYOffsetResult&) = default;
};

struct PokedexResult final {
    std::string native_language;
    std::vector<std::string> species_order;
    std::vector<PokedexRegionBoundsResult> region_bounds;
    std::vector<PokedexBackYOffsetResult> back_y_offset;
    LiteralValue text_bindings;
    friend bool operator==(const PokedexResult&, const PokedexResult&) = default;
};

// Phonebook source records (hgss.phonebook): parse one whole phonebook
// file into its fixed-layout contact records. The stride is the
// recipe-declared record size; the payload must hold exactly the u32
// count plus that many records.
struct PhonebookOperation final {
    RasterSourceInput source;
    std::uint32_t record_bytes = 0;
};

// Resdat descriptor validation (nitro.g2d.resdat_validate): validate
// the selected resource-list members and header member of one sprite
// resource set against the recipe-declared word widths, sentinel and
// supported transfer modes.
struct ResdatValidateOperation final {
    std::vector<RasterSourceInput> lists;
    RasterSourceInput header;
    std::uint32_t list_words = 0;
    std::uint32_t header_words = 0;
    std::uint32_t sentinel_u32 = 0;
    std::vector<std::uint32_t> supported_transfer_modes;
};

// One explicitly selected animation clip member for a dynamic model: the
// semantic id/name are Lua policy; the member bytes are the heavy source
// algorithm input.
struct PhonebookRecordResult final {
    std::uint32_t id = 0;
    std::uint32_t entry_type = 0;
    std::uint32_t trainer_class = 0;
    std::uint32_t trainer_id = 0;
    std::uint32_t map_id = 0;
    std::uint32_t gift = 0;
    std::uint32_t phone_script_if_local = 0;
    std::uint32_t greeting_msg_set = 0;
    std::uint32_t rematch_weekday = 0;
    std::uint32_t rematch_time_of_day = 0;
    std::uint32_t random_call_group = 0;
    std::array<std::uint32_t, 4> sort_weights{};
    friend bool operator==(const PhonebookRecordResult&, const PhonebookRecordResult&) = default;
};

struct PictureTrackBlendResult final {
    std::int32_t r = 0;
    std::int32_t g = 0;
    std::int32_t b = 0;
    std::int32_t coefficient = 0;
    friend bool operator==(const PictureTrackBlendResult&,
                           const PictureTrackBlendResult&) = default;
};

struct PictureTrackSampleResult final {
    std::int32_t duration_ticks = 1;
    std::int32_t frame_index = 0;
    std::int32_t offset_x = 0;
    std::int32_t offset_y = 0;
    double scale_x = 1.0;
    double scale_y = 1.0;
    double rotation_turns = 0.0;
    bool visible = true;
    bool has_blend = false;
    PictureTrackBlendResult blend{};
    friend bool operator==(const PictureTrackSampleResult&,
                           const PictureTrackSampleResult&) = default;
};

struct PictureHeaderResult final {
    std::uint32_t program_id = 0;
    std::int32_t delay = 0;
    std::int32_t cry_delay = 0;
    std::int32_t total_ticks = 0;
    friend bool operator==(const PictureHeaderResult&, const PictureHeaderResult&) = default;
};

struct PictureTrackResultEntry final {
    std::string key;
    bool has_script = false;
    PictureScriptResult front_script{};
    PictureScriptResult back_script{};
    PictureHeaderResult front_header{};
    PictureHeaderResult back_header{};
    std::int32_t cry_delay_ticks = 0;
    std::int32_t placement_x = 0;
    std::int32_t placement_y = 0;
    std::vector<PictureTrackSampleResult> samples;
    std::uint32_t program_id = 0;
    bool terminal = false;
    std::int32_t loop_from = 0;
    bool has_headers = false;
    std::uint32_t shadow_size = 0;
    friend bool operator==(const PictureTrackResultEntry&,
                           const PictureTrackResultEntry&) = default;
};

struct PictureProgramSamplesResult final {
    std::uint32_t program_id = 0;
    std::vector<PictureTrackSampleResult> samples;
    friend bool operator==(const PictureProgramSamplesResult&,
                           const PictureProgramSamplesResult&) = default;
};

struct PictureProgramHashResult final {
    std::uint32_t program_id = 0;
    std::string sha1;
    friend bool operator==(const PictureProgramHashResult&,
                           const PictureProgramHashResult&) = default;
};

struct PictureTracksResult final {
    std::vector<PictureTrackResultEntry> tracks;
    std::vector<std::uint32_t> programs_used;
    std::string metadata_sha1;
    std::vector<PictureProgramHashResult> program_sha1s;
    std::vector<PictureProgramSamplesResult> header_programs;
    friend bool operator==(const PictureTracksResult&, const PictureTracksResult&) = default;
};

struct PhonebookResult final {
    std::vector<PhonebookRecordResult> records;
    friend bool operator==(const PhonebookResult&, const PhonebookResult&) = default;
};

// Resdat descriptor validation projection: the record counts of the
// four validated resource lists and the header set (sentinel rows
// excluded), proving alignment, sentinel termination and transfer
// modes of the selected members.
struct ResdatValidateResult final {
    std::vector<std::uint32_t> list_record_counts;
    std::uint32_t header_record_count = 0;
    friend bool operator==(const ResdatValidateResult&, const ResdatValidateResult&) = default;
};

// Follower-model ending art (hgss.follower_model_textures): realize one
// entry per (species, form, gender) -- the registration overworld
// sequences 0-3 and the showcase party-icon sequence 0, each in the
// normal and shiny palette banks, over the entry's follower-model
// NSBTX texture. The Lua recipe selects every model/param member and
// cell/anim bank; this operation owns only the texture decode and the
// G2D sequence rendering.
struct FollowerModelTextureSelection final {
    std::string key;
    std::uint32_t species = 0;
    std::uint32_t form = 0;
    std::string gender;
    std::uint32_t model_member = 0;
    std::uint32_t param_member = 0;
    friend bool operator==(const FollowerModelTextureSelection&,
                           const FollowerModelTextureSelection&) = default;
};

struct FollowerModelTexturesOperation final {
    std::string models_path;
    std::string params_path;
    RasterSourceInput ow_small_cells;
    RasterSourceInput ow_small_anim;
    RasterSourceInput ow_large_cells;
    RasterSourceInput ow_large_anim;
    RasterSourceInput icon_small_cells;
    RasterSourceInput icon_small_anim;
    RasterSourceInput icon_large_cells;
    RasterSourceInput icon_large_anim;
    std::vector<FollowerModelTextureSelection> entries;
    Sha1FileOutput frames_output;
};

struct FollowerModelTextureFrameResult final {
    std::string path;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::int32_t origin_x = 0;
    std::int32_t origin_y = 0;
    std::uint32_t duration = 0;
    bool empty_cell = false;
    std::string bytes_sha1;
    friend bool operator==(const FollowerModelTextureFrameResult&,
                           const FollowerModelTextureFrameResult&) = default;
};

struct FollowerModelTextureSequenceResult final {
    std::string play_mode;
    std::uint32_t loop_start_frame_idx = 0;
    std::vector<FollowerModelTextureFrameResult> frames;
    friend bool operator==(const FollowerModelTextureSequenceResult&,
                           const FollowerModelTextureSequenceResult&) = default;
};

struct FollowerModelTextureEntryResult final {
    std::string key;
    std::uint32_t species = 0;
    std::uint32_t form = 0;
    std::string gender;
    bool large = false;
    // Overworld sequences 0-3 in source order, normal then shiny.
    std::vector<FollowerModelTextureSequenceResult> ow_normal;
    std::vector<FollowerModelTextureSequenceResult> ow_shiny;
    FollowerModelTextureSequenceResult icon_normal;
    FollowerModelTextureSequenceResult icon_shiny;
    friend bool operator==(const FollowerModelTextureEntryResult&,
                           const FollowerModelTextureEntryResult&) = default;
};

struct FollowerModelTexturesResult final {
    std::vector<FollowerModelTextureEntryResult> entries;
    friend bool operator==(const FollowerModelTexturesResult&,
                           const FollowerModelTexturesResult&) = default;
};

} // namespace portemon::runtime::producer
