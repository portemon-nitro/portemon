// Mon catalog/layout/visual and page-pack operation arms.
#include "runtime/src/producer/mons/mons_operation.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/nitro/g2d.hpp"
#include "runtime/src/producer/model/catalog.hpp"
#include "runtime/src/producer/operation/schema_ids.hpp"
#include "runtime/src/producer/ui/messages.hpp"
#include "runtime/src/producer/ui/mon_indexed_portrait.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/rom/source.hpp"
#include "runtime/src/storage/blob.hpp"

#include <algorithm>
#include <array>
#include <optional>
#include <set>

namespace portemon::runtime::producer::operation_detail {

static bool read_mon_catalog_keys(const InputValue* config, std::string_view field_name,
                                  std::vector<MonCatalogKey>& result, bool required) {
    std::vector<const InputValue*> rows;
    if (!input_array(field(config->as_table(), field_name), rows) || (required && rows.empty()))
        return false;
    std::set<std::string> seen_keys;
    for (const InputValue* row : rows) {
        MonCatalogKey key{};
        if (!exact_fields(*row, {"nativeId", "key"}) ||
            !input_u32(field(row->as_table(), "nativeId"), key.native_id) ||
            !input_string(field(row->as_table(), "key"), key.key) ||
            (!result.empty() && result.back().native_id >= key.native_id) ||
            !seen_keys.insert(key.key).second)
            return false;
        result.push_back(std::move(key));
    }
    return true;
}

static bool read_mon_catalog_file_output(const InputValue& outputs, std::string_view role,
                                         FileOutput& output) {
    const InputValue* binding = field(outputs.as_table(), role);
    std::string kind;
    return binding != nullptr && exact_fields(*binding, {"kind", "path"}) &&
           input_string(field(binding->as_table(), "kind"), kind) && kind == "file" &&
           input_string(field(binding->as_table(), "path"), output.path) &&
           valid_generated_file_path(output.path);
}

static bool read_mon_layout_selectors(const InputValue* config, std::string_view field_name,
                                      std::vector<std::string>& result) {
    std::vector<const InputValue*> rows;
    if (!input_array(field(config->as_table(), field_name), rows) || rows.empty())
        return false;
    for (const InputValue* row : rows) {
        std::string selector;
        if (!input_string(row, selector) || selector.empty())
            return false;
        result.push_back(std::move(selector));
    }
    return std::set<std::string>(result.begin(), result.end()).size() == result.size();
}

static bool read_mon_layout_geometry(const InputValue* config, std::string_view field_name,
                                     MonLayoutGeometry& geometry) {
    const InputValue* value = field(config->as_table(), field_name);
    return value != nullptr && exact_fields(*value, {"width", "height", "cell"}) &&
           input_u32(field(value->as_table(), "width"), geometry.width) &&
           input_u32(field(value->as_table(), "height"), geometry.height) &&
           input_u32(field(value->as_table(), "cell"), geometry.cell) && geometry.width != 0U &&
           geometry.height != 0U && geometry.cell != 0U;
}

static bool mon_layout_geometry_fits(const MonLayoutGeometry& geometry,
                                     std::uint32_t visuals_per_page) {
    return geometry.width % geometry.cell == 0U && geometry.height % geometry.cell == 0U &&
           static_cast<std::uint64_t>(geometry.width / geometry.cell) *
                   (geometry.height / geometry.cell) >=
               2ULL * visuals_per_page;
}

static bool read_mon_layout_file(const InputValue& outputs, std::string_view role,
                                 std::string_view expected, FileOutput& destination) {
    const InputValue* binding = field(outputs.as_table(), role);
    std::string kind;
    return binding != nullptr && exact_fields(*binding, {"kind", "path"}) &&
           input_string(field(binding->as_table(), "kind"), kind) && kind == "file" &&
           input_string(field(binding->as_table(), "path"), destination.path) &&
           destination.path == expected;
}
static Result<std::monostate> decode_mon_message_config(const InputValue* config,
                                                        MonCatalogConfig& configuration) {
    constexpr std::array<std::string_view, 5> message_names{
        "species", "moveName", "moveDescription", "abilityName", "abilityDescription"};
    const InputValue* message_banks = field(config->as_table(), "messageBanks");
    const InputValue* message_counts = field(config->as_table(), "messageCounts");
    if (message_banks == nullptr || !exact_fields(*message_banks, message_names) ||
        message_counts == nullptr || !exact_fields(*message_counts, message_names))
        return Result<std::monostate>::failure(invalid("mon-catalog message config is invalid"));
    for (std::size_t index = 0; index < message_names.size(); ++index) {
        if (!input_u32(field(message_banks->as_table(), message_names[index]),
                       configuration.message_bank_ids[index]) ||
            !input_u32(field(message_counts->as_table(), message_names[index]),
                       configuration.message_counts[index]) ||
            configuration.message_counts[index] == 0U)
            return Result<std::monostate>::failure(
                invalid("mon-catalog message config is invalid"));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_mon_move_bindings(const InputValue* config,
                                                       MonCatalogConfig& configuration) {
    std::vector<const InputValue*> bindings;
    if (!input_array(field(config->as_table(), "moveBindings"), bindings))
        return Result<std::monostate>::failure(invalid("mon-catalog move bindings are invalid"));
    for (const InputValue* row : bindings) {
        MonCatalogMoveBinding binding{};
        if (!exact_fields(*row, {"nativeId", "key", "behavior"}) ||
            !input_u32(field(row->as_table(), "nativeId"), binding.native_id) ||
            !input_string(field(row->as_table(), "key"), binding.key) ||
            !input_string(field(row->as_table(), "behavior"), binding.behavior) ||
            binding.native_id == 0U ||
            (!configuration.move_bindings.empty() &&
             configuration.move_bindings.back().native_id >= binding.native_id))
            return Result<std::monostate>::failure(
                invalid("mon-catalog move bindings are invalid"));
        const auto move = std::lower_bound(configuration.moves.begin(), configuration.moves.end(),
                                           binding.native_id,
                                           [](const MonCatalogKey& item, std::uint32_t native_id) {
                                               return item.native_id < native_id;
                                           });
        if (move == configuration.moves.end() || move->native_id != binding.native_id ||
            move->key != binding.key)
            return Result<std::monostate>::failure(
                invalid("mon-catalog move binding identity disagrees"));
        configuration.move_bindings.push_back(std::move(binding));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_mon_glyphs(const InputValue* config,
                                                MonCatalogConfig& configuration) {
    std::vector<const InputValue*> glyphs;
    if (!input_array(field(config->as_table(), "glyphs"), glyphs) || glyphs.empty())
        return Result<std::monostate>::failure(invalid("mon-catalog charmap is invalid"));
    for (const InputValue* row : glyphs) {
        std::uint32_t code = 0;
        MonCatalogGlyph glyph{};
        if (!exact_fields(*row, {"code", "text"}) ||
            !input_u32(field(row->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(row->as_table(), "text"), glyph.text) ||
            (!configuration.glyphs.empty() && configuration.glyphs.back().code >= code))
            return Result<std::monostate>::failure(invalid("mon-catalog charmap is invalid"));
        glyph.code = static_cast<std::uint16_t>(code);
        configuration.glyphs.push_back(std::move(glyph));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_mon_text_controls(const InputValue* config,
                                                       MonCatalogConfig& configuration) {
    std::vector<const InputValue*> text_controls;
    if (!input_array(field(config->as_table(), "textControls"), text_controls) ||
        text_controls.empty())
        return Result<std::monostate>::failure(invalid("mon-catalog text controls are invalid"));
    for (const InputValue* row : text_controls) {
        std::uint32_t code = 0;
        MonCatalogTextControl control{};
        if (!exact_fields(*row, {"code", "name"}) ||
            !input_u32(field(row->as_table(), "code"), code) || code > 0xffffU ||
            !input_string(field(row->as_table(), "name"), control.name) ||
            (!configuration.text_controls.empty() &&
             configuration.text_controls.back().code >= code))
            return Result<std::monostate>::failure(
                invalid("mon-catalog text controls are invalid"));
        control.code = static_cast<std::uint16_t>(code);
        configuration.text_controls.push_back(std::move(control));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_mon_forms(const InputValue* config,
                                               MonCatalogConfig& configuration) {
    std::vector<const InputValue*> forms;
    if (!input_array(field(config->as_table(), "forms"), forms) || forms.empty())
        return Result<std::monostate>::failure(invalid("mon-catalog form config is invalid"));
    for (const InputValue* row : forms) {
        constexpr std::array<std::string_view, 14> form_fields{"speciesId",
                                                               "speciesKey",
                                                               "form",
                                                               "personalMember",
                                                               "performanceMember",
                                                               "iconSelector",
                                                               "malePortraitSelector",
                                                               "malePortraitOther",
                                                               "malePortraitMember",
                                                               "femalePortraitSelector",
                                                               "femalePortraitOther",
                                                               "femalePortraitMember",
                                                               "followerMember",
                                                               "followerVisualId"};
        std::set<std::string_view> allowed(form_fields.begin(), form_fields.end());
        allowed.insert("femaleFollowerMember");
        allowed.insert("femaleFollowerVisualId");
        if (row == nullptr || !row->is_table())
            return Result<std::monostate>::failure(invalid("mon-catalog form record is invalid"));
        for (const InputKey& key : row->as_table().keys) {
            const auto* field_name = std::get_if<std::string>(&key);
            if (field_name == nullptr || !allowed.contains(*field_name))
                return Result<std::monostate>::failure(
                    invalid("mon-catalog form has an unknown field"));
        }
        MonCatalogForm form{};
        bool male_other = false;
        bool female_other = false;
        std::uint32_t male_member = 0;
        std::uint32_t female_member = 0;
        if (!input_u32(field(row->as_table(), "speciesId"), form.species_id) ||
            !input_string(field(row->as_table(), "speciesKey"), form.species_key) ||
            !input_u32(field(row->as_table(), "form"), form.form) ||
            !input_u32(field(row->as_table(), "personalMember"), form.personal_member) ||
            !input_string(field(row->as_table(), "iconSelector"), form.icon_selector) ||
            !input_string(field(row->as_table(), "malePortraitSelector"),
                          form.male_portrait_selector) ||
            !input_boolean(field(row->as_table(), "malePortraitOther"), male_other) ||
            !input_u32(field(row->as_table(), "malePortraitMember"), male_member) ||
            !input_string(field(row->as_table(), "femalePortraitSelector"),
                          form.female_portrait_selector) ||
            !input_boolean(field(row->as_table(), "femalePortraitOther"), female_other) ||
            !input_u32(field(row->as_table(), "femalePortraitMember"), female_member))
            return Result<std::monostate>::failure(invalid("mon-catalog form record is malformed"));
        form.male_portrait_source = std::pair{male_other, male_member};
        form.female_portrait_source = std::pair{female_other, female_member};
        const auto read_optional = [&row](std::string_view name,
                                          std::optional<std::uint32_t>& output) {
            const InputValue* value = field(row->as_table(), name);
            if (value == nullptr)
                return true;
            std::uint32_t decoded = 0;
            if (!input_u32(value, decoded))
                return false;
            output = decoded;
            return true;
        };
        if (!read_optional("performanceMember", form.performance_member) ||
            !read_optional("followerMember", form.follower_member) ||
            !read_optional("followerVisualId", form.follower_visual_id) ||
            !read_optional("femaleFollowerMember", form.female_follower_member) ||
            !read_optional("femaleFollowerVisualId", form.female_follower_visual_id) ||
            form.follower_member.has_value() != form.follower_visual_id.has_value() ||
            form.female_follower_member.has_value() != form.female_follower_visual_id.has_value())
            return Result<std::monostate>::failure(
                invalid("mon-catalog form optional fields disagree"));
        if (!configuration.forms.empty()) {
            const MonCatalogForm& previous = configuration.forms.back();
            if (previous.species_id > form.species_id ||
                (previous.species_id == form.species_id && previous.form >= form.form))
                return Result<std::monostate>::failure(
                    invalid("mon-catalog forms are not ordered"));
        }
        const auto species_record = std::lower_bound(
            configuration.species.begin(), configuration.species.end(), form.species_id,
            [](const MonCatalogKey& item, std::uint32_t native_id) {
                return item.native_id < native_id;
            });
        if (species_record == configuration.species.end() ||
            species_record->native_id != form.species_id || species_record->key != form.species_key)
            return Result<std::monostate>::failure(
                invalid("mon-catalog form species identity disagrees"));
        configuration.forms.push_back(std::move(form));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_mon_layout_icons(const InputValue* config,
                                                      MonLayoutConfig& configuration) {
    std::vector<const InputValue*> icon_rows;
    if (!input_array(field(config->as_table(), "icons"), icon_rows) || icon_rows.empty())
        return Result<std::monostate>::failure(invalid("mon-layout icon selections are invalid"));
    for (const InputValue* row : icon_rows) {
        MonLayoutIconSelection selection{};
        if (!exact_fields(*row, {"selector", "naix", "palette"}) ||
            !input_string(field(row->as_table(), "selector"), selection.selector) ||
            selection.selector.empty() ||
            !input_u32(field(row->as_table(), "naix"), selection.naix) ||
            !input_u32(field(row->as_table(), "palette"), selection.palette) ||
            selection.palette > 15U ||
            (!configuration.icons.empty() &&
             configuration.icons.back().selector >= selection.selector))
            return Result<std::monostate>::failure(
                invalid("mon-layout icon selector order is invalid"));
        configuration.icons.push_back(std::move(selection));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate> decode_mon_layout_portraits(const InputValue* config,
                                                          MonLayoutConfig& configuration) {
    std::vector<const InputValue*> portrait_rows;
    if (!input_array(field(config->as_table(), "portraits"), portrait_rows) ||
        portrait_rows.empty())
        return Result<std::monostate>::failure(
            invalid("mon-layout portrait selections are invalid"));
    const auto archive_identity = [](std::string_view alias, bool& other) {
        if (alias == "pokemon_graphics") {
            other = false;
            return true;
        }
        if (alias == "pokemon_graphics_other") {
            other = true;
            return true;
        }
        return false;
    };
    for (const InputValue* row : portrait_rows) {
        MonLayoutPortraitSelection selection{};
        std::string probe_archive, archive, gender;
        if (!exact_fields(*row,
                          {"selector", "speciesId", "form", "facing", "gender", "shiny",
                           "probeNarc", "probeMemberId", "narc", "charMemberId", "palMemberId"}) ||
            !input_string(field(row->as_table(), "selector"), selection.selector) ||
            selection.selector.empty() ||
            !input_u32(field(row->as_table(), "speciesId"), selection.species_id) ||
            !input_u32(field(row->as_table(), "form"), selection.form) ||
            !input_u32(field(row->as_table(), "facing"), selection.facing) ||
            (selection.facing != 0U && selection.facing != 2U) ||
            !input_string(field(row->as_table(), "gender"), gender) ||
            (gender != "male" && gender != "female") ||
            !input_boolean(field(row->as_table(), "shiny"), selection.shiny) ||
            !input_string(field(row->as_table(), "probeNarc"), probe_archive) ||
            !archive_identity(probe_archive, selection.probe_other) ||
            !input_u32(field(row->as_table(), "probeMemberId"), selection.probe_member_id) ||
            !input_string(field(row->as_table(), "narc"), archive) ||
            !archive_identity(archive, selection.other) ||
            !input_u32(field(row->as_table(), "charMemberId"), selection.character_member_id) ||
            !input_u32(field(row->as_table(), "palMemberId"), selection.palette_member_id) ||
            (!configuration.portraits.empty() &&
             configuration.portraits.back().selector >= selection.selector))
            return Result<std::monostate>::failure(
                invalid("mon-layout portrait selector row is invalid"));
        selection.gender = std::move(gender);
        configuration.portraits.push_back(std::move(selection));
    }
    return Result<std::monostate>::success();
}

static Result<std::monostate>
decode_mon_spinda_spot_rows(const std::vector<const InputValue*>& spot_rows,
                            MonLayoutConfig& configuration) {
    for (const InputValue* group_value : spot_rows) {
        std::vector<const InputValue*> rows;
        if (!input_array(group_value, rows))
            return Result<std::monostate>::failure(
                invalid("mon-layout Spinda spot group is invalid"));
        std::vector<std::array<std::uint32_t, 3>> group;
        group.reserve(rows.size());
        for (const InputValue* row_value : rows) {
            std::vector<const InputValue*> coordinates;
            if (!input_array(row_value, coordinates) || coordinates.size() != 3U)
                return Result<std::monostate>::failure(
                    invalid("mon-layout Spinda spot row is invalid"));
            std::array<std::uint32_t, 3> row{};
            for (std::size_t index = 0; index < row.size(); ++index)
                if (!input_u32(coordinates[index], row[index]))
                    return Result<std::monostate>::failure(
                        invalid("mon-layout Spinda spot row is invalid"));
            group.push_back(row);
        }
        configuration.spinda_spot_rows.push_back(std::move(group));
    }
    return Result<std::monostate>::success();
}

Result<Operation> decode_mon_catalog(const InputValue& sources, const InputValue& parameters,
                                     const InputValue& outputs) {
    constexpr std::array<std::string_view, 11> source_names{
        "personal", "performance", "growthTables",   "levelUpMoves",    "evolutions",
        "moves",    "messages",    "followerParams", "pokemonGraphics", "pokemonGraphicsOther",
        "weights"};
    if (!exact_fields(sources, source_names) ||
        !exact_fields(parameters, {"versionId", "sourceConfig"}) ||
        !exact_fields(outputs, {"catalog", "marker"}))
        return Result<Operation>::failure(invalid("mon-catalog profile is invalid"));
    MonCatalogOperation operation{};
    if (!input_string(field(parameters.as_table(), "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver"))
        return Result<Operation>::failure(invalid("mon-catalog version is invalid"));
    const InputValue* config = field(parameters.as_table(), "sourceConfig");
    constexpr std::array<std::string_view, 19> config_fields{
        "language",       "species",       "moves",
        "abilities",      "items",         "types",
        "eggGroups",      "growthCurves",  "evolutionMethods",
        "machineMoves",   "forms",         "weightMemberId",
        "messageBanks",   "messageCounts", "moveBindings",
        "charmapVersion", "glyphs",        "damageCategories",
        "textControls"};
    if (config == nullptr || !exact_fields(*config, config_fields) ||
        !input_string(field(config->as_table(), "language"), operation.config.language))
        return Result<Operation>::failure(invalid("mon-catalog source config is invalid"));
    if (!read_mon_catalog_keys(config, "species", operation.config.species, true) ||
        !read_mon_catalog_keys(config, "moves", operation.config.moves, false) ||
        !read_mon_catalog_keys(config, "abilities", operation.config.abilities, false) ||
        !read_mon_catalog_keys(config, "items", operation.config.items, false) ||
        !read_mon_catalog_keys(config, "types", operation.config.types, false) ||
        !read_mon_catalog_keys(config, "damageCategories", operation.config.damage_categories,
                               false) ||
        !read_mon_catalog_keys(config, "eggGroups", operation.config.egg_groups, false) ||
        !read_mon_catalog_keys(config, "growthCurves", operation.config.growth_curves, false) ||
        !read_mon_catalog_keys(config, "evolutionMethods", operation.config.evolution_methods,
                               false) ||
        !read_mon_catalog_keys(config, "machineMoves", operation.config.machine_moves, false))
        return Result<Operation>::failure(invalid("mon-catalog key config is invalid"));
    if (!input_u32(field(config->as_table(), "weightMemberId"),
                   operation.config.weight_member_id) ||
        operation.config.weight_member_id != 1U)
        return Result<Operation>::failure(invalid("mon-catalog weight member is invalid"));
    if (auto step = decode_mon_message_config(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_mon_move_bindings(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    if (!input_string(field(config->as_table(), "charmapVersion"),
                      operation.config.charmap_version))
        return Result<Operation>::failure(invalid("mon-catalog charmap version is invalid"));
    if (auto step = decode_mon_glyphs(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_mon_text_controls(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_mon_forms(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    for (std::size_t index = 0; index < source_names.size(); ++index) {
        if (!input_source_path(field(sources.as_table(), source_names[index]),
                               operation.source_paths[index]))
            return Result<Operation>::failure(invalid("mon-catalog source path is invalid"));
    }
    if (!read_mon_catalog_file_output(outputs, "catalog", operation.catalog) ||
        !read_mon_catalog_file_output(outputs, "marker", operation.marker))
        return Result<Operation>::failure(invalid("mon-catalog outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_mon_layout(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    if (!exact_fields(sources, {"pokemonIcons", "pokemonGraphics", "pokemonGraphicsOther"}) ||
        !exact_fields(parameters, {"versionId", "sourceConfig"}) ||
        !exact_fields(outputs, {"icons", "portraits", "marker"}))
        return Result<Operation>::failure(invalid("mon-layout profile is invalid"));
    MonLayoutOperation operation{};
    if (!input_string(field(parameters.as_table(), "versionId"), operation.version_id) ||
        (operation.version_id != "heartgold" && operation.version_id != "soulsilver"))
        return Result<Operation>::failure(invalid("mon-layout version is invalid"));
    const InputValue* config = field(parameters.as_table(), "sourceConfig");
    constexpr std::array<std::string_view, 9> config_fields{"language",
                                                            "icons",
                                                            "portraits",
                                                            "iconRepresentatives",
                                                            "portraitRepresentatives",
                                                            "iconPage",
                                                            "portraitPage",
                                                            "visualsPerPage",
                                                            "spinda"};
    if (config == nullptr || !exact_fields(*config, config_fields) ||
        !input_string(field(config->as_table(), "language"), operation.config.language) ||
        operation.config.language != "english")
        return Result<Operation>::failure(invalid("mon-layout source config is invalid"));
    if (auto step = decode_mon_layout_icons(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    if (auto step = decode_mon_layout_portraits(config, operation.config); !step)
        return Result<Operation>::failure(step.error());

    if (!read_mon_layout_selectors(config, "iconRepresentatives",
                                   operation.config.icon_representatives) ||
        !read_mon_layout_selectors(config, "portraitRepresentatives",
                                   operation.config.portrait_representatives))
        return Result<Operation>::failure(invalid("mon-layout representatives are invalid"));
    const InputValue* spinda = field(config->as_table(), "spinda");
    std::vector<const InputValue*> spot_rows;
    if (!read_mon_layout_geometry(config, "iconPage", operation.config.icon_page) ||
        !read_mon_layout_geometry(config, "portraitPage", operation.config.portrait_page) ||
        !input_u32(field(config->as_table(), "visualsPerPage"),
                   operation.config.visuals_per_page) ||
        operation.config.visuals_per_page != 16U || spinda == nullptr ||
        !exact_fields(*spinda, {"spotRows", "secondFrameXOffset"}) ||
        !input_array(field(spinda->as_table(), "spotRows"), spot_rows) ||
        !input_i32(field(spinda->as_table(), "secondFrameXOffset"),
                   operation.config.spinda_second_frame_x_offset))
        return Result<Operation>::failure(
            invalid("mon-layout geometry or Spinda policy is invalid"));
    if (!mon_layout_geometry_fits(operation.config.icon_page, operation.config.visuals_per_page) ||
        !mon_layout_geometry_fits(operation.config.portrait_page,
                                  operation.config.visuals_per_page))
        return Result<Operation>::failure(invalid("mon-layout page geometry does not fit"));
    if (auto step = decode_mon_spinda_spot_rows(spot_rows, operation.config); !step)
        return Result<Operation>::failure(step.error());

    constexpr std::array<std::string_view, 3> source_names{"pokemonIcons", "pokemonGraphics",
                                                           "pokemonGraphicsOther"};
    for (std::size_t index = 0; index < source_names.size(); ++index)
        if (!input_source_path(field(sources.as_table(), source_names[index]),
                               operation.source_paths[index]))
            return Result<Operation>::failure(invalid("mon-layout source path is invalid"));
    if (!read_mon_layout_file(outputs, "icons", "data/generated/mon/icons.lua", operation.icons) ||
        !read_mon_layout_file(outputs, "portraits", "data/generated/mon/portraits.lua",
                              operation.portraits) ||
        !read_mon_layout_file(outputs, "marker", "data/generated/mon/layout.complete",
                              operation.marker))
        return Result<Operation>::failure(invalid("mon-layout outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_mon_icon_visual(const InputValue& sources, const InputValue& parameters,
                                         const InputValue& outputs) {
    if (!exact_fields(sources, {"pokemonIcons"}) || !optional_fields(parameters, {"pixels"}, {}) ||
        !exact_fields(outputs, {"frames"}))
        return Result<Operation>::failure(invalid("mon icon-visual profile is invalid"));
    MonIconVisualOperation operation{};
    if (const InputValue* pixels_value = field(parameters.as_table(), "pixels")) {
        if (!input_boolean(pixels_value, operation.pixels) || !operation.pixels)
            return Result<Operation>::failure(
                invalid("mon icon-visual pixels must be true when present"));
    }
    if (!input_source_path(field(sources.as_table(), "pokemonIcons"), operation.icon_archive_path))
        return Result<Operation>::failure(invalid("mon icon-visual source is invalid"));
    const InputValue* binding = field(outputs.as_table(), "frames");
    std::string kind;
    if (binding == nullptr || !exact_fields(*binding, {"kind", "directory", "suffix"}) ||
        !input_string(field(binding->as_table(), "kind"), kind) || kind != "id" ||
        !input_string(field(binding->as_table(), "directory"), operation.frames.directory) ||
        !input_string(field(binding->as_table(), "suffix"), operation.frames.suffix) ||
        !valid_generated_file_path(operation.frames.directory + "0" + operation.frames.suffix) ||
        operation.frames.suffix != ".g4im")
        return Result<Operation>::failure(invalid("mon icon-visual outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_mon_portrait_visual(const InputValue& sources,
                                             const InputValue& parameters,
                                             const InputValue& outputs) {
    if (!exact_fields(sources, {"pokemonGraphics", "pokemonGraphicsOther"}) ||
        !empty_record(parameters) || !exact_fields(outputs, {"frames", "indices", "palettes"}))
        return Result<Operation>::failure(invalid("mon portrait-visual profile is invalid"));
    MonPortraitVisualOperation operation{};
    if (!input_source_path(field(sources.as_table(), "pokemonGraphics"),
                           operation.archive_paths[0]) ||
        !input_source_path(field(sources.as_table(), "pokemonGraphicsOther"),
                           operation.archive_paths[1]))
        return Result<Operation>::failure(invalid("mon portrait-visual sources are invalid"));
    const auto read_id_output = [&outputs](std::string_view role, std::string_view directory,
                                           std::string_view suffix, SelectorIdOutput& destination) {
        const InputValue* binding = field(outputs.as_table(), role);
        std::string kind;
        return binding != nullptr && exact_fields(*binding, {"kind", "directory", "suffix"}) &&
               input_string(field(binding->as_table(), "kind"), kind) && kind == "id" &&
               input_string(field(binding->as_table(), "directory"), destination.directory) &&
               destination.directory == directory &&
               input_string(field(binding->as_table(), "suffix"), destination.suffix) &&
               destination.suffix == suffix;
    };
    if (!read_id_output("frames", "assets/generated/mon/portrait-visuals/", ".g4im",
                        operation.frames) ||
        !read_id_output("indices", "assets/generated/mon/portrait-visuals/", ".r8",
                        operation.indices) ||
        !read_id_output("palettes", "assets/generated/mon/portrait-visuals/", ".rgb555",
                        operation.palettes))
        return Result<Operation>::failure(invalid("mon portrait-visual outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_mon_indexed_portrait(const InputValue& sources,
                                              const InputValue& parameters,
                                              const InputValue& outputs) {
    if (!exact_fields(sources, {"pokemonGraphics", "pokemonGraphicsOther"}) ||
        !empty_record(parameters) || !empty_record(outputs))
        return Result<Operation>::failure(invalid("mon indexed-portrait profile is invalid"));
    MonIndexedPortraitOperation operation{};
    if (!input_source_path(field(sources.as_table(), "pokemonGraphics"),
                           operation.archive_paths[0]) ||
        !input_source_path(field(sources.as_table(), "pokemonGraphicsOther"),
                           operation.archive_paths[1]))
        return Result<Operation>::failure(invalid("mon indexed-portrait sources are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_mon_page_pack(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    bool portraits = false;
    if (!exact_fields(parameters, {"portraits"}) ||
        !input_boolean(field(parameters.as_table(), "portraits"), portraits) ||
        (portraits ? !exact_fields(sources, {"pokemonGraphics", "pokemonGraphicsOther"})
                   : !exact_fields(sources, {"pokemonIcons"})))
        return Result<Operation>::failure(invalid("mon page-pack profile is invalid"));
    MonPagePackOperation operation{};
    operation.portraits = portraits;
    if (portraits) {
        if (!input_source_path(field(sources.as_table(), "pokemonGraphics"),
                               operation.archive_paths[0]) ||
            !input_source_path(field(sources.as_table(), "pokemonGraphicsOther"),
                               operation.archive_paths[1]))
            return Result<Operation>::failure(invalid("mon page-pack sources are invalid"));
    } else if (!input_source_path(field(sources.as_table(), "pokemonIcons"),
                                  operation.archive_paths[0]))
        return Result<Operation>::failure(invalid("mon page-pack sources are invalid"));
    const auto read_id_output = [&outputs](std::string_view role, std::string_view directory,
                                           std::string_view suffix, SelectorIdOutput& destination) {
        const InputValue* binding = field(outputs.as_table(), role);
        std::string kind;
        return binding != nullptr && exact_fields(*binding, {"kind", "directory", "suffix"}) &&
               input_string(field(binding->as_table(), "kind"), kind) && kind == "id" &&
               input_string(field(binding->as_table(), "directory"), destination.directory) &&
               destination.directory == directory &&
               input_string(field(binding->as_table(), "suffix"), destination.suffix) &&
               destination.suffix == suffix;
    };
    if (portraits) {
        if (!exact_fields(outputs, {"image", "indices", "palettes"}) ||
            !read_id_output("image", "assets/generated/mon/portraits/", ".g4im",
                            operation.images) ||
            !read_id_output("indices", "assets/generated/mon/portraits/", ".indices.r8",
                            operation.indices) ||
            !read_id_output("palettes", "assets/generated/mon/portraits/", ".palettes.rgb555",
                            operation.palettes))
            return Result<Operation>::failure(invalid("mon page-pack outputs are invalid"));
    } else if (!exact_fields(outputs, {"image"}) ||
               !read_id_output("image", "assets/generated/mon/icons/", ".g4im", operation.images))
        return Result<Operation>::failure(invalid("mon page-pack outputs are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<OperationSelector> validate_mon_icon_visual_selector(const InputValue& selector) {
    MonIconVisualSelector selected{};
    if (!exact_fields(selector, {"naix", "palette"}) ||
        !input_u32(field(selector.as_table(), "naix"), selected.naix) ||
        !input_u32(field(selector.as_table(), "palette"), selected.palette) ||
        selected.palette > 15U)
        return Result<OperationSelector>::failure(invalid("mon icon-visual selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<OperationSelector> validate_mon_portrait_visual_selector(const InputValue& selector) {
    MonPortraitVisualSelector selected{};
    if (!exact_fields(selector, {"archiveId", "characterMemberId", "paletteMemberId"}) ||
        !input_u32(field(selector.as_table(), "archiveId"), selected.archive_id) ||
        selected.archive_id > 1U ||
        !input_u32(field(selector.as_table(), "characterMemberId"), selected.character_member_id) ||
        !input_u32(field(selector.as_table(), "paletteMemberId"), selected.palette_member_id))
        return Result<OperationSelector>::failure(
            invalid("mon portrait-visual selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<OperationSelector> validate_mon_page_selector(const InputValue& selector) {
    MonIconPageSelector selected{};
    if (!exact_fields(selector, {"pageId"}) ||
        !input_u32(field(selector.as_table(), "pageId"), selected.page_id))
        return Result<OperationSelector>::failure(invalid("mon page selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<std::monostate> validate_mon_icon_visual_result(const MonIconVisualOperation&,
                                                       const OperationResult& result) {
    const auto* visual = std::get_if<MonIconVisualResult>(&result);
    if (visual == nullptr || visual->palette > 15U)
        return Result<std::monostate>::failure(invalid("mon icon-visual result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_mon_portrait_visual_result(const MonPortraitVisualOperation&,
                                                           const OperationResult& result) {
    const auto* visual = std::get_if<MonPortraitVisualResult>(&result);
    if (visual == nullptr || visual->archive_id > 1U)
        return Result<std::monostate>::failure(invalid("mon portrait-visual result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_mon_page_pack_result(const MonPagePackOperation&,
                                                     const OperationResult& result) {
    const auto* pack = std::get_if<MonPagePackResult>(&result);
    if (pack == nullptr || pack->width != (pack->portraits ? 640U : 256U) ||
        pack->height != (pack->portraits ? 320U : 128U) ||
        (pack->portraits && (pack->palette_count == 0U || pack->palette_count > 16U)) ||
        (!pack->portraits && pack->palette_count != 0U))
        return Result<std::monostate>::failure(invalid("mon page-pack result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_mon_indexed_portrait_result(const MonIndexedPortraitOperation&,
                                                            const OperationResult& result) {
    const auto* indexed_result = std::get_if<MonIndexedPortraitResult>(&result);
    bool valid = indexed_result != nullptr && indexed_result->archive_id <= 1U &&
                 indexed_result->frames.size() == 2U && indexed_result->palette.size() == 16U;
    if (valid) {
        for (const std::string& frame : indexed_result->frames) {
            if (frame.size() != 6400U)
                valid = false;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("mon indexed-portrait result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_mon_catalog_result(const MonCatalogOperation&,
                                                   const OperationResult& result) {
    const auto* catalog_result = std::get_if<MonCatalogResult>(&result);
    bool valid = catalog_result != nullptr && !catalog_result->species.empty() &&
                 catalog_result->catalog_digest.size() == 40U;
    if (valid) {
        std::optional<std::uint32_t> previous_id;
        for (const auto& species : catalog_result->species) {
            if (species.key.empty() || species.form_ids.empty() ||
                (previous_id && species.native_id <= *previous_id))
                valid = false;
            previous_id = species.native_id;
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("mon-catalog result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_mon_layout_result(const MonLayoutOperation&,
                                                  const OperationResult& result) {
    const auto* layout_result = std::get_if<MonLayoutResult>(&result);
    bool valid =
        layout_result != nullptr && !layout_result->version_id.empty() &&
        !layout_result->marker.empty() && !layout_result->icon_manifest_digest.empty() &&
        !layout_result->portrait_manifest_digest.empty() &&
        layout_result->page_plans.size() ==
            layout_result->icon_page_ids.size() + layout_result->portrait_page_ids.size() &&
        layout_result->icon_page_markers.size() == layout_result->icon_page_ids.size() &&
        layout_result->portrait_page_markers.size() == layout_result->portrait_page_ids.size();
    if (valid) {
        for (const auto& plan : layout_result->page_plans) {
            if (plan.cell == 0U || plan.width % plan.cell != 0U || plan.height % plan.cell != 0U ||
                plan.width > 4096U || plan.height > 4096U || plan.combos.empty() ||
                plan.combos.size() > 16U ||
                static_cast<std::uint64_t>(plan.width / plan.cell) * (plan.height / plan.cell) <
                    2ULL * plan.combos.size())
                valid = false;
            if (valid && !plan.portraits) {
                for (const auto& combo : plan.combos)
                    if (combo.palette > 15U)
                        valid = false;
            }
        }
    }
    if (!valid)
        return Result<std::monostate>::failure(invalid("mon-layout result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_mon_icon_visual_selected_result(const Operation& operation,
                                                                const OperationSelector& selector,
                                                                const OperationResult& result) {
    const auto* selected = std::get_if<MonIconVisualSelector>(&selector);
    const auto* visual = std::get_if<MonIconVisualResult>(&result);
    if (selected == nullptr || visual == nullptr || visual->naix != selected->naix ||
        visual->palette != selected->palette)
        return Result<std::monostate>::failure(
            invalid("mon icon-visual result does not match its selector"));
    return validate_operation_result(operation, result);
}

Result<std::monostate> validate_mon_indexed_portrait_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result) {
    const auto* selected = std::get_if<MonPortraitVisualSelector>(&selector);
    const auto* indexed = std::get_if<MonIndexedPortraitResult>(&result);
    if (selected == nullptr || indexed == nullptr || indexed->archive_id != selected->archive_id ||
        indexed->character_member_id != selected->character_member_id ||
        indexed->palette_member_id != selected->palette_member_id)
        return Result<std::monostate>::failure(
            invalid("mon indexed-portrait result does not match its selector"));
    return validate_operation_result(operation, result);
}

Result<std::monostate> validate_mon_portrait_visual_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result) {
    const auto* selected = std::get_if<MonPortraitVisualSelector>(&selector);
    const auto* visual = std::get_if<MonPortraitVisualResult>(&result);
    if (selected == nullptr || visual == nullptr || visual->archive_id != selected->archive_id ||
        visual->character_member_id != selected->character_member_id ||
        visual->palette_member_id != selected->palette_member_id)
        return Result<std::monostate>::failure(
            invalid("mon portrait-visual result does not match its selector"));
    return validate_operation_result(operation, result);
}

Result<std::monostate> validate_mon_page_pack_selected_result(const Operation& operation,
                                                              const OperationSelector& selector,
                                                              const OperationResult& result) {
    const auto* selected = std::get_if<MonIconPageSelector>(&selector);
    const auto* pack_result = std::get_if<MonPagePackResult>(&result);
    if (selected == nullptr || pack_result == nullptr || pack_result->page_id != selected->page_id)
        return Result<std::monostate>::failure(
            invalid("mon page pack result does not match its selector"));
    return validate_operation_result(operation, result);
}

Result<std::monostate> validate_mon_catalog_layout_selected_result(
    const Operation& operation, const OperationSelector& selector, const OperationResult& result) {
    if (!std::holds_alternative<std::monostate>(selector)) {
        return Result<std::monostate>::failure(
            invalid("operation selector does not match its family"));
    }
    return validate_operation_result(operation, result);
}

Result<std::monostate>
validate_mon_catalog_result_paths(const OperationResult&,
                                  const std::vector<std::string>& output_paths) {
    const std::vector<std::string> required{"data/generated/mon/catalog.lua",
                                            "data/generated/mon/catalog.complete"};
    const std::set<std::string> actual(output_paths.begin(), output_paths.end());
    return output_paths.size() == required.size() && actual.size() == required.size() &&
                   std::all_of(required.begin(), required.end(),
                               [&](const std::string& path) { return actual.contains(path); })
               ? Result<std::monostate>::success()
               : Result<std::monostate>::failure(invalid("mon-catalog output paths are invalid"));
}

Result<std::monostate>
validate_mon_indexed_portrait_result_paths(const OperationResult&,
                                           const std::vector<std::string>& output_paths) {
    return output_paths.empty() ? Result<std::monostate>::success()
                                : Result<std::monostate>::failure(
                                      invalid("mon indexed-portrait publishes no files"));
}

static auto mon_read_member(const OperationExecutionContext& context,
                            const MonCatalogOperation& mon_operation, std::size_t archive,
                            std::uint32_t member_id) {
    return rom::read_narc_member(context.source_owner, mon_operation.source_paths[archive],
                                 member_id, context.accounting);
}
Result<std::monostate> static mon_require_count(
    const std::array<std::shared_ptr<const rom::NarcDirectory>, 11>& archives, std::size_t archive,
    std::size_t expected, const char* owner) {
    if (archives[archive]->members.size() != expected)
        return Result<std::monostate>::failure(invalid(owner));
    return Result<std::monostate>::success();
}
static Result<std::string> mon_required_key(const std::vector<MonCatalogKey>& keys,
                                            std::uint32_t native_id, const char* failure) {
    const MonCatalogKey* key = mon_key(keys, native_id);
    if (key == nullptr)
        return Result<std::string>::failure(invalid(failure));
    return Result<std::string>::success(key->key);
}
static Result<std::string> mon_indexed_text(const std::vector<std::string>& values,
                                            std::uint32_t native_id, const char* failure) {
    if (native_id >= values.size() || values[native_id].empty())
        return Result<std::string>::failure(invalid(failure));
    return Result<std::string>::success(values[native_id]);
}
static LiteralValue mon_stats_value(const std::array<std::uint8_t, 6>& values) {
    const std::array<std::string, 6> stat_names{"hp",    "attack",        "defense",
                                                "speed", "specialAttack", "specialDefense"};
    std::vector<std::pair<std::string, LiteralValue>> fields;
    fields.reserve(stat_names.size());
    for (std::size_t index = 0; index < stat_names.size(); ++index)
        fields.emplace_back(stat_names[index],
                            literal_number(static_cast<std::uint32_t>(values[index])));
    return literal_record(std::move(fields));
}
static Result<LiteralValue> mon_follower_value(const OperationExecutionContext& context,
                                               const MonCatalogOperation& mon_operation,
                                               std::uint32_t member_id, std::uint32_t visual_id) {
    auto member = mon_read_member(context, mon_operation, 7U, member_id);
    if (!member)
        return Result<LiteralValue>::failure(member.error());
    const auto bytes = member.value()->bytes();
    if (bytes.size() != 4U)
        return Result<LiteralValue>::failure(invalid("mon follower parameter member is malformed"));
    const std::uint8_t size = std::to_integer<std::uint8_t>(bytes[1U]);
    const std::uint16_t object_param = static_cast<std::uint16_t>(
        (static_cast<std::uint16_t>(size) << 8U) | std::to_integer<std::uint8_t>(bytes[2U]));
    return Result<LiteralValue>::success(literal_record(
        {{"visualId", literal_number(visual_id)},
         {"size", literal_number(static_cast<std::uint32_t>(size))},
         {"objectParam", literal_number(static_cast<std::uint32_t>(object_param))}}));
}
template <typename Record, typename Decode>
static Result<std::vector<Record>> decode_mon_records(const OperationExecutionContext& context,
                                                      const MonCatalogOperation& mon_operation,
                                                      std::size_t archive, std::size_t count,
                                                      Decode&& decode) {
    std::vector<Record> records;
    records.reserve(count);
    for (std::uint32_t member_id = 0; member_id < count; ++member_id) {
        auto member = mon_read_member(context, mon_operation, archive, member_id);
        if (!member)
            return Result<std::vector<Record>>::failure(member.error());
        auto record = decode(member.value()->bytes());
        if (!record)
            return Result<std::vector<Record>>::failure(record.error());
        records.push_back(std::move(record).value());
    }
    return Result<std::vector<Record>>::success(std::move(records));
}
Result<std::array<std::shared_ptr<const rom::NarcDirectory>,
                  11>> static inspect_mon_catalog_archives(const MonCatalogOperation& mon_operation,
                                                           const OperationExecutionContext&
                                                               context) {
    const auto inspect = [&context](const std::string& path) {
        return rom::inspect_narc(context.source_owner, path);
    };
    std::array<std::shared_ptr<const rom::NarcDirectory>, 11> archives{};
    for (std::size_t index = 0; index < archives.size(); ++index) {
        auto directory = inspect(mon_operation.source_paths[index]);
        if (!directory)
            return Result<std::array<std::shared_ptr<const rom::NarcDirectory>, 11>>::failure(Error{
                directory.error().code,
                "mon catalog source " + mon_operation.source_paths[index] + ": " +
                    directory.error().context,
            });
        archives[index] = std::move(directory).value();
    }
    return Result<std::array<std::shared_ptr<const rom::NarcDirectory>, 11>>::success(
        std::move(archives));
}
Result<std::array<std::vector<std::string>, 5>> static decode_mon_text_banks(
    const MonCatalogConfig& config, const OperationExecutionContext& context,
    const MonCatalogOperation& mon_operation) {
    std::vector<messages::Glyph> glyphs;
    glyphs.reserve(config.glyphs.size());
    for (const MonCatalogGlyph& glyph : config.glyphs)
        glyphs.push_back(messages::Glyph{glyph.code, glyph.text});
    std::vector<messages::TextControl> text_controls;
    text_controls.reserve(config.text_controls.size());
    for (const MonCatalogTextControl& control : config.text_controls)
        text_controls.push_back(messages::TextControl{control.code, control.name});
    std::array<std::vector<std::string>, 5> text_banks;
    for (std::size_t index = 0; index < text_banks.size(); ++index) {
        auto member = mon_read_member(context, mon_operation, 6U, config.message_bank_ids[index]);
        if (!member)
            return Result<std::array<std::vector<std::string>, 5>>::failure(member.error());
        auto decoded = messages::decode_text_bank(member.value()->bytes(), glyphs, text_controls);
        if (!decoded)
            return Result<std::array<std::vector<std::string>, 5>>::failure(decoded.error());
        if (decoded.value().size() != config.message_counts[index])
            return Result<std::array<std::vector<std::string>, 5>>::failure(
                invalid("mon catalog message bank count disagrees with config"));
        text_banks[index] = std::move(decoded).value();
    }
    return Result<std::array<std::vector<std::string>, 5>>::success(std::move(text_banks));
}
static Result<std::vector<model::MoveRecord>>
decode_mon_moves(const MonCatalogConfig& config, const OperationExecutionContext& context,
                 const MonCatalogOperation& mon_operation) {
    std::vector<model::MoveRecord> moves;
    moves.reserve(config.moves.size());
    for (const MonCatalogKey& move_key : config.moves) {
        auto member = mon_read_member(context, mon_operation, 5U, move_key.native_id);
        if (!member)
            return Result<std::vector<model::MoveRecord>>::failure(member.error());
        auto move = model::decode_move(member.value()->bytes());
        if (!move)
            return Result<std::vector<model::MoveRecord>>::failure(move.error());
        moves.push_back(std::move(move).value());
    }
    return Result<std::vector<model::MoveRecord>>::success(std::move(moves));
}
Result<LiteralValue> static assemble_mon_growth_curves(
    const MonCatalogConfig& config, const std::vector<model::GrowthCurve>& growth_curves) {
    std::vector<LiteralEntry> growth_entries;
    growth_entries.reserve(config.growth_curves.size());
    for (const MonCatalogKey& curve_key : config.growth_curves) {
        if (curve_key.native_id >= growth_curves.size())
            return Result<LiteralValue>::failure(
                invalid("mon growth curve key is outside its archive"));
        std::vector<LiteralValue> values;
        values.reserve(growth_curves[curve_key.native_id].size());
        for (std::uint32_t experience : growth_curves[curve_key.native_id])
            values.push_back(literal_number(experience));
        growth_entries.push_back({LiteralKey{curve_key.key}, literal_array(std::move(values))});
    }
    auto growth_table = std::make_shared<LiteralValue::Table>();
    growth_table->entries = std::move(growth_entries);
    LiteralValue growth_curves_value{LiteralValue::TableOwner(std::move(growth_table))};
    return Result<LiteralValue>::success(std::move(growth_curves_value));
}
static Result<std::monostate> assemble_mon_species_base(
    const MonCatalogConfig& config, const MonCatalogForm& form,
    const model::PersonalRecord& personal, std::span<const std::uint32_t> weights,
    const std::vector<std::string>& species_names,
    std::map<std::string, std::vector<std::pair<std::string, LiteralValue>>>& species_fields,
    std::map<std::string, MonCatalogSpecies>& species_projection) {
    auto name = mon_indexed_text(species_names, form.species_id,
                                 "mon species name is absent from its message bank");
    if (!name)
        return Result<std::monostate>::failure(name.error());
    auto growth_key = mon_required_key(config.growth_curves, personal.growth_curve,
                                       "mon personal record references an unknown growth curve");
    if (!growth_key)
        return Result<std::monostate>::failure(growth_key.error());
    if (!species_fields.contains(form.species_key)) {
        std::vector<LiteralValue> egg_groups;
        for (std::uint8_t egg_group : personal.egg_groups) {
            auto key = mon_required_key(config.egg_groups, egg_group,
                                        "mon personal record references an unknown egg group");
            if (!key)
                return Result<std::monostate>::failure(key.error());
            egg_groups.push_back(literal_string(std::move(key).value()));
        }
        std::array<std::uint16_t, 2> held_ids = personal.held_items;
        std::vector<LiteralValue> held_items;
        for (std::uint16_t held_id : held_ids) {
            auto key = mon_required_key(config.items, held_id,
                                        "mon personal record references an unknown held item");
            if (!key)
                return Result<std::monostate>::failure(key.error());
            held_items.push_back(literal_record(
                {{"item", literal_string(std::move(key).value())},
                 {"nativeId", literal_number(static_cast<std::uint32_t>(held_id))}}));
        }
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"nativeId", literal_number(form.species_id)},
            {"name", literal_string(std::move(name).value())},
            {"growthCurve", literal_string(std::move(growth_key).value())},
            {"baseFriendship", literal_number(personal.base_friendship)},
            {"genderRatio", literal_number(personal.gender_ratio)},
            {"eggCycles", literal_number(personal.egg_cycles)},
            {"eggGroups", literal_array(std::move(egg_groups))},
            {"catchRate", literal_number(personal.catch_rate)},
            {"marshRate", literal_number(personal.marsh_rate)},
            {"baseExpYield", literal_number(personal.base_experience)},
            {"evYield", mon_stats_value(personal.ev_yield)},
            {"heldItems", literal_record({{"common", std::move(held_items[0])},
                                          {"rare", std::move(held_items[1])}})},
            {"color", literal_number(personal.color)},
            {"flip", literal_boolean(personal.flip)},
        };
        if (form.species_id <= 493U) {
            if (form.species_id >= weights.size())
                return Result<std::monostate>::failure(invalid("mon weight table is incomplete"));
            fields.emplace_back("weight", literal_number(weights[form.species_id]));
        }
        species_fields.emplace(form.species_key, std::move(fields));
        species_projection.emplace(
            form.species_key,
            MonCatalogSpecies{form.species_key, form.species_id, personal.gender_ratio, {}});
    }
    return Result<std::monostate>::success();
}
struct MonFormMoves final {
    std::vector<LiteralValue> types;
    std::vector<LiteralValue> abilities;
    std::vector<LiteralValue> ability_slots;
    std::vector<LiteralValue> tmhm;
};
static Result<MonFormMoves> assemble_mon_form_moves(const MonCatalogConfig& config,
                                                    const model::PersonalRecord& personal) {
    std::vector<LiteralValue> types;
    for (std::uint8_t type_id : personal.types) {
        auto key = mon_required_key(config.types, type_id,
                                    "mon personal record references an unknown type");
        if (!key)
            return Result<MonFormMoves>::failure(key.error());
        types.push_back(literal_string(std::move(key).value()));
    }
    std::vector<LiteralValue> ability_slots;
    std::vector<LiteralValue> abilities;
    std::set<std::string> seen_abilities;
    for (std::uint8_t ability_id : personal.abilities) {
        auto key = mon_required_key(config.abilities, ability_id,
                                    "mon personal record references an unknown ability");
        if (!key)
            return Result<MonFormMoves>::failure(key.error());
        const std::string& ability_key = key.value();
        ability_slots.push_back(literal_string(ability_key));
        if (ability_id != 0U && seen_abilities.insert(ability_key).second)
            abilities.push_back(literal_string(ability_key));
    }
    if (abilities.empty()) {
        auto key =
            mon_required_key(config.abilities, 0U, "mon catalog has no NONE ability identity");
        if (!key)
            return Result<MonFormMoves>::failure(key.error());
        abilities.push_back(literal_string(std::move(key).value()));
    }
    std::vector<std::string> tmhm_keys;
    for (std::uint16_t machine : personal.tmhm) {
        auto key = mon_required_key(config.machine_moves, machine,
                                    "mon personal record references an unknown TM/HM");
        if (!key)
            return Result<MonFormMoves>::failure(key.error());
        tmhm_keys.push_back(std::move(key).value());
    }
    std::sort(tmhm_keys.begin(), tmhm_keys.end());
    std::vector<LiteralValue> tmhm;
    tmhm.reserve(tmhm_keys.size());
    for (std::string& key : tmhm_keys)
        tmhm.push_back(literal_string(std::move(key)));
    return Result<MonFormMoves>::success(MonFormMoves{std::move(types), std::move(abilities),
                                                      std::move(ability_slots), std::move(tmhm)});
}
Result<std::vector<LiteralValue>> static mon_level_up_moves(
    const MonCatalogConfig& config, std::span<const model::LearnsetEntry> learnset) {
    std::vector<LiteralValue> level_up_moves;
    for (const model::LearnsetEntry& entry : learnset) {
        auto key =
            mon_required_key(config.moves, entry.move, "mon learnset references an unknown move");
        if (!key)
            return Result<std::vector<LiteralValue>>::failure(key.error());
        level_up_moves.push_back(
            literal_record({{"level", literal_number(entry.level)},
                            {"move", literal_string(std::move(key).value())}}));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(level_up_moves));
}
Result<std::vector<LiteralValue>> static mon_evolution_values(
    const MonCatalogConfig& config, std::span<const model::EvolutionSlot> evolutions) {
    std::vector<LiteralValue> evolution_values;
    for (const model::EvolutionSlot& slot : evolutions) {
        auto method = mon_required_key(config.evolution_methods, slot.method,
                                       "mon evolution references an unknown method");
        auto target = mon_required_key(config.species, slot.target,
                                       "mon evolution references an unknown target species");
        if (!method)
            return Result<std::vector<LiteralValue>>::failure(method.error());
        if (!target)
            return Result<std::vector<LiteralValue>>::failure(target.error());
        if (slot.target == 0U || slot.target > 493U)
            return Result<std::vector<LiteralValue>>::failure(
                invalid("mon evolution has an unsupported target or method"));
        const std::string& method_key = method.value();
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"method", literal_string(method_key)},
            {"target", literal_string(std::move(target).value())},
            {"form", literal_number(0U)},
        };
        if (method_key == "level" || method_key == "level_atk_gt_def" ||
            method_key == "level_atk_eq_def" || method_key == "level_atk_lt_def" ||
            method_key == "level_pid_lo" || method_key == "level_pid_hi" ||
            method_key == "level_ninjask" || method_key == "level_shedinja" ||
            method_key == "level_male" || method_key == "level_female") {
            if (slot.param == 0U || slot.param > 100U)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("mon evolution level is invalid"));
            fields.emplace_back("level", literal_number(slot.param));
        } else if (method_key == "trade_item" || method_key == "stone" ||
                   method_key == "stone_male" || method_key == "stone_female" ||
                   method_key == "item_day" || method_key == "item_night") {
            auto item = mon_required_key(config.items, slot.param,
                                         "mon evolution references an unknown item");
            if (!item)
                return Result<std::vector<LiteralValue>>::failure(item.error());
            fields.emplace_back("item", literal_string(std::move(item).value()));
        } else if (method_key == "beauty") {
            if (slot.param == 0U || slot.param > 255U)
                return Result<std::vector<LiteralValue>>::failure(
                    invalid("mon evolution threshold is invalid"));
            fields.emplace_back("threshold", literal_number(slot.param));
        } else if (method_key == "has_move") {
            auto move = mon_required_key(config.moves, slot.param,
                                         "mon evolution references an unknown move");
            if (!move)
                return Result<std::vector<LiteralValue>>::failure(move.error());
            fields.emplace_back("move", literal_string(std::move(move).value()));
        } else if (method_key == "other_party_mon") {
            auto target_species = mon_required_key(config.species, slot.param,
                                                   "mon evolution references an unknown species");
            if (!target_species)
                return Result<std::vector<LiteralValue>>::failure(target_species.error());
            fields.emplace_back("species", literal_string(std::move(target_species).value()));
        }
        evolution_values.push_back(literal_record(std::move(fields)));
    }
    return Result<std::vector<LiteralValue>>::success(std::move(evolution_values));
}
Result<std::string> static mon_portrait_selector(
    const std::array<std::shared_ptr<const rom::NarcDirectory>, 11>& archives,
    const MonCatalogForm& form) {
    std::string portrait_selector;
    const auto read_portrait_source =
        [&archives](const std::pair<bool, std::uint32_t>& source) -> Result<bool> {
        const auto& members = archives[source.first ? 9U : 8U]->members;
        if (source.second >= members.size())
            return Result<bool>::failure(
                Error{ErrorCode::out_of_range, "mon portrait source member is absent"});
        return Result<bool>::success(members[source.second].size != 0U);
    };
    auto male_has_data = read_portrait_source(form.male_portrait_source);
    if (!male_has_data)
        return Result<std::string>::failure(male_has_data.error());
    if (male_has_data.value()) {
        portrait_selector = form.male_portrait_selector;
    } else {
        auto female_has_data = read_portrait_source(form.female_portrait_source);
        if (!female_has_data)
            return Result<std::string>::failure(female_has_data.error());
        if (!female_has_data.value())
            return Result<std::string>::failure(invalid("mon form has no portrait source"));
        portrait_selector = form.female_portrait_selector;
    }
    return Result<std::string>::success(std::move(portrait_selector));
}
static Result<std::monostate> assemble_mon_species(
    const MonCatalogConfig& config, const OperationExecutionContext& context,
    const MonCatalogOperation& mon_operation,
    const std::vector<model::PersonalRecord>& personal_records,
    const std::vector<model::PerformanceRecord>& performance_records,
    const std::vector<std::vector<model::LearnsetEntry>>& learnsets,
    const std::vector<std::vector<model::EvolutionSlot>>& evolutions,
    std::span<const std::uint32_t> weights,
    const std::array<std::vector<std::string>, 5>& text_banks,
    const std::array<std::shared_ptr<const rom::NarcDirectory>, 11>& archives,
    std::map<std::string, std::vector<std::pair<std::string, LiteralValue>>>& species_fields,
    std::map<std::string, std::vector<std::pair<std::int64_t, LiteralValue>>>& form_fields,
    std::map<std::string, MonCatalogSpecies>& species_projection) {
    std::set<std::uint32_t> covered_personal;
    for (const MonCatalogForm& form : config.forms) {
        const model::PersonalRecord& personal = personal_records[form.personal_member];
        covered_personal.insert(form.personal_member);
        if (auto step = assemble_mon_species_base(config, form, personal, weights, text_banks[0],
                                                  species_fields, species_projection);
            !step)
            return Result<std::monostate>::failure(step.error());
        auto assembled_moves = assemble_mon_form_moves(config, personal);
        if (!assembled_moves)
            return Result<std::monostate>::failure(assembled_moves.error());
        auto& types = assembled_moves.value().types;
        auto& abilities = assembled_moves.value().abilities;
        auto& ability_slots = assembled_moves.value().ability_slots;
        auto& tmhm = assembled_moves.value().tmhm;
        auto level_up_moves = mon_level_up_moves(config, learnsets[form.personal_member]);
        if (!level_up_moves)
            return Result<std::monostate>::failure(level_up_moves.error());
        auto evolution_values = mon_evolution_values(config, evolutions[form.personal_member]);
        if (!evolution_values)
            return Result<std::monostate>::failure(evolution_values.error());
        auto portrait_selector = mon_portrait_selector(archives, form);
        if (!portrait_selector)
            return Result<std::monostate>::failure(portrait_selector.error());
        std::vector<std::pair<std::string, LiteralValue>> form_record{
            {"baseStats", mon_stats_value(personal.base_stats)},
            {"types", literal_array(std::move(types))},
            {"abilities", literal_array(std::move(abilities))},
            {"abilitySlots", literal_array(std::move(ability_slots))},
            {"tmhm", literal_array(std::move(tmhm))},
            {"levelUpMoves", literal_array(std::move(level_up_moves).value())},
            {"evolutions", literal_array(std::move(evolution_values).value())},
            {"icon", literal_string(form.icon_selector)},
            {"portrait", literal_string(std::move(portrait_selector).value())},
        };
        if (form.performance_member) {
            const model::PerformanceRecord& performance =
                performance_records[*form.performance_member];
            const std::array<std::string, 5> stat_keys{"power", "stamina", "jump", "skill",
                                                       "speed"};
            std::vector<std::pair<std::string, LiteralValue>> fields;
            for (std::size_t index = 0; index < performance.stats.size(); ++index) {
                const model::PerformanceStat& value = performance.stats[index];
                fields.emplace_back(stat_keys[index],
                                    literal_record({{"base", literal_number(value.base)},
                                                    {"min", literal_number(value.min)},
                                                    {"max", literal_number(value.max)}}));
            }
            form_record.emplace_back("performance", literal_record(std::move(fields)));
        }
        if (form.follower_member && form.follower_visual_id) {
            auto follower = mon_follower_value(context, mon_operation, *form.follower_member,
                                               *form.follower_visual_id);
            if (!follower)
                return Result<std::monostate>::failure(follower.error());
            if (form.female_follower_member && form.female_follower_visual_id) {
                auto female =
                    mon_follower_value(context, mon_operation, *form.female_follower_member,
                                       *form.female_follower_visual_id);
                if (!female)
                    return Result<std::monostate>::failure(female.error());
                auto fields = std::get<LiteralValue::TableOwner>(follower.value().value)->entries;
                fields.push_back({LiteralKey{std::string("female")}, std::move(female).value()});
                auto table = std::make_shared<LiteralValue::Table>();
                table->entries = std::move(fields);
                follower =
                    Result<LiteralValue>::success(LiteralValue{LiteralValue::TableOwner(table)});
            }
            form_record.emplace_back("follower", std::move(follower).value());
        }
        form_fields[form.species_key].emplace_back(static_cast<std::int64_t>(form.form),
                                                   literal_record(std::move(form_record)));
        species_projection[form.species_key].form_ids.push_back(form.form);
    }
    return Result<std::monostate>::success();
}
static Result<std::shared_ptr<LiteralValue::Table>> assemble_mon_species_entries(
    std::map<std::string, std::vector<std::pair<std::string, LiteralValue>>>& species_fields,
    std::map<std::string, std::vector<std::pair<std::int64_t, LiteralValue>>>& form_fields) {
    std::vector<LiteralEntry> species_entries;
    species_entries.reserve(species_fields.size());
    for (auto& [species_key, fields] : species_fields) {
        const auto forms = form_fields.find(species_key);
        if (forms == form_fields.end() || forms->second.empty())
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(
                invalid("mon species has no form records"));
        LiteralValue forms_value = literal_numeric_record(std::move(forms->second));
        fields.emplace_back("forms", std::move(forms_value));
        species_entries.push_back({LiteralKey{species_key}, literal_record(std::move(fields))});
    }
    auto species_table = std::make_shared<LiteralValue::Table>();
    species_table->entries = std::move(species_entries);
    return Result<std::shared_ptr<LiteralValue::Table>>::success(std::move(species_table));
}
Result<std::shared_ptr<LiteralValue::Table>> static assemble_mon_moves(
    const MonCatalogConfig& config, const std::vector<model::MoveRecord>& moves,
    const std::array<std::vector<std::string>, 5>& text_banks) {
    std::vector<LiteralEntry> move_entries;
    move_entries.reserve(config.moves.size());
    for (std::size_t move_index = 0; move_index < config.moves.size(); ++move_index) {
        const MonCatalogKey& move_key = config.moves[move_index];
        // moves[] is decoded in config order above; index by position,
        // not by native id, so gaps in native ids stay aligned.
        const model::MoveRecord& move = moves[move_index];
        auto category = mon_required_key(config.damage_categories, move.category,
                                         "mon move references an unknown damage category");
        auto type =
            mon_required_key(config.types, move.type, "mon move references an unknown type");
        auto name = mon_indexed_text(text_banks[1], move_key.native_id,
                                     "mon move name is absent from its message bank");
        auto description = mon_indexed_text(text_banks[2], move_key.native_id,
                                            "mon move description is absent from its message bank");
        if (!category)
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(category.error());
        if (!type)
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(type.error());
        if (!name)
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(name.error());
        if (!description)
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(description.error());
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"nativeId", literal_number(move_key.native_id)},
            {"name", literal_string(std::move(name).value())},
            {"description", literal_string(std::move(description).value())},
            {"effect", literal_number(move.effect)},
            {"category", literal_string(std::move(category).value())},
            {"power", literal_number(move.power)},
            {"moveType", literal_string(std::move(type).value())},
            {"accuracy", literal_number(move.accuracy)},
            {"basePp", literal_number(move.base_pp)},
            {"effectChance", literal_number(move.effect_chance)},
            {"range", literal_number(move.range)},
            {"priority", literal_number(static_cast<std::int64_t>(move.priority))},
            {"flags", literal_number(move.flags)},
            {"unknownC", literal_number(move.unknown_c)},
            {"contestType", literal_number(move.contest_type)},
        };
        if (move_key.native_id != 0U) {
            const auto binding = std::lower_bound(
                config.move_bindings.begin(), config.move_bindings.end(), move_key.native_id,
                [](const MonCatalogMoveBinding& item, std::uint32_t id) {
                    return item.native_id < id;
                });
            if (binding == config.move_bindings.end() || binding->native_id != move_key.native_id ||
                binding->key != move_key.key)
                return Result<std::shared_ptr<LiteralValue::Table>>::failure(
                    invalid("mon move has no behavior binding"));
            std::vector<std::pair<std::string, LiteralValue>> battle_flags{
                {"dealsDamage", literal_boolean(move.power > 0U)},
                {"checksAccuracy", literal_boolean(move.accuracy > 0U)},
                {"contact", literal_boolean(move.flags % 2U == 1U)},
                {"protectable", literal_boolean(move.flags % 4U >= 2U)},
                {"reflectable", literal_boolean(move.flags % 8U >= 4U)},
                {"snatchable", literal_boolean(move.flags % 16U >= 8U)},
                {"mirrorable", literal_boolean(move.flags % 32U >= 16U)},
                {"flinchEligible", literal_boolean(move.flags % 64U >= 32U)},
            };
            fields.emplace_back(
                "battle",
                literal_record({
                    {"behavior",
                     literal_record(
                         {{"key", literal_string(binding->behavior)},
                          {"params",
                           literal_record({{"nativeId", literal_number(move_key.native_id)}})}})},
                    {"target", literal_string("range_" + std::to_string(move.range))},
                    {"flags", literal_record(std::move(battle_flags))},
                }));
        }
        move_entries.push_back({LiteralKey{move_key.key}, literal_record(std::move(fields))});
    }
    auto moves_table = std::make_shared<LiteralValue::Table>();
    moves_table->entries = std::move(move_entries);
    return Result<std::shared_ptr<LiteralValue::Table>>::success(std::move(moves_table));
}
Result<std::shared_ptr<LiteralValue::Table>> static assemble_mon_abilities(
    const MonCatalogConfig& config, const std::array<std::vector<std::string>, 5>& text_banks) {
    std::vector<LiteralEntry> ability_entries;
    ability_entries.reserve(config.abilities.size());
    for (const MonCatalogKey& ability : config.abilities) {
        auto name = mon_indexed_text(text_banks[3], ability.native_id,
                                     "mon ability name is absent from its message bank");
        auto description =
            mon_indexed_text(text_banks[4], ability.native_id,
                             "mon ability description is absent from its message bank");
        if (!name)
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(name.error());
        if (!description)
            return Result<std::shared_ptr<LiteralValue::Table>>::failure(description.error());
        ability_entries.push_back(
            {LiteralKey{ability.key},
             literal_record({{"nativeId", literal_number(ability.native_id)},
                             {"name", literal_string(std::move(name).value())},
                             {"description", literal_string(std::move(description).value())}})});
    }
    auto abilities_table = std::make_shared<LiteralValue::Table>();
    abilities_table->entries = std::move(ability_entries);
    return Result<std::shared_ptr<LiteralValue::Table>>::success(std::move(abilities_table));
}

struct MonCatalogSourceRecords final {
    std::array<std::vector<std::string>, 5> text_banks;
    std::vector<model::PersonalRecord> personal_records;
    std::vector<model::PerformanceRecord> performance_records;
    std::vector<model::GrowthCurve> growth_curves;
    std::vector<std::vector<model::LearnsetEntry>> learnsets;
    std::vector<std::vector<model::EvolutionSlot>> evolutions;
    std::vector<model::MoveRecord> moves;
    std::vector<std::uint32_t> weights;
};

static Result<MonCatalogSourceRecords> decode_mon_catalog_source_records(
    const MonCatalogConfig& config, const OperationExecutionContext& context,
    const MonCatalogOperation& mon_operation,
    const std::array<std::shared_ptr<const rom::NarcDirectory>, 11>& archives,
    std::size_t personal_count) {
    auto text_banks_result = decode_mon_text_banks(config, context, mon_operation);
    if (!text_banks_result)
        return Result<MonCatalogSourceRecords>::failure(text_banks_result.error());
    auto text_banks = std::move(text_banks_result).value();

    auto personal_result = decode_mon_records<model::PersonalRecord>(
        context, mon_operation, 0U, personal_count,
        [](std::span<const std::byte> bytes) { return model::decode_personal(bytes); });
    if (!personal_result)
        return Result<MonCatalogSourceRecords>::failure(personal_result.error());
    std::vector<model::PersonalRecord> personal_records = std::move(personal_result).value();
    auto performance_result = decode_mon_records<model::PerformanceRecord>(
        context, mon_operation, 1U, archives[1]->members.size(),
        [](std::span<const std::byte> bytes) { return model::decode_performance(bytes); });
    if (!performance_result)
        return Result<MonCatalogSourceRecords>::failure(performance_result.error());
    std::vector<model::PerformanceRecord> performance_records =
        std::move(performance_result).value();
    auto growth_result = decode_mon_records<model::GrowthCurve>(
        context, mon_operation, 2U, archives[2]->members.size(),
        [](std::span<const std::byte> bytes) { return model::decode_growth(bytes); });
    if (!growth_result)
        return Result<MonCatalogSourceRecords>::failure(growth_result.error());
    std::vector<model::GrowthCurve> growth_curves = std::move(growth_result).value();
    auto learnset_result = decode_mon_records<std::vector<model::LearnsetEntry>>(
        context, mon_operation, 3U, personal_count,
        [](std::span<const std::byte> bytes) { return model::decode_learnset(bytes); });
    if (!learnset_result)
        return Result<MonCatalogSourceRecords>::failure(learnset_result.error());
    std::vector<std::vector<model::LearnsetEntry>> learnsets = std::move(learnset_result).value();
    auto evolution_result = decode_mon_records<std::vector<model::EvolutionSlot>>(
        context, mon_operation, 4U, personal_count,
        [](std::span<const std::byte> bytes) { return model::decode_evolution(bytes); });
    if (!evolution_result)
        return Result<MonCatalogSourceRecords>::failure(evolution_result.error());
    std::vector<std::vector<model::EvolutionSlot>> evolutions = std::move(evolution_result).value();

    auto moves_result = decode_mon_moves(config, context, mon_operation);
    if (!moves_result)
        return Result<MonCatalogSourceRecords>::failure(moves_result.error());
    std::vector<model::MoveRecord> moves = std::move(moves_result).value();

    auto weight_member = mon_read_member(context, mon_operation, 10U, config.weight_member_id);
    if (!weight_member)
        return Result<MonCatalogSourceRecords>::failure(weight_member.error());
    auto weights = model::decode_weight_table(weight_member.value()->bytes());
    if (!weights)
        return Result<MonCatalogSourceRecords>::failure(weights.error());
    return Result<MonCatalogSourceRecords>::success(MonCatalogSourceRecords{
        std::move(text_banks), std::move(personal_records), std::move(performance_records),
        std::move(growth_curves), std::move(learnsets), std::move(evolutions), std::move(moves),
        std::move(weights).value()});
}

Result<PreparedArtifact> execute_mon_catalog(const MonCatalogOperation& mon_operation,
                                             OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("mon catalog requires a verified ROM"));
    const MonCatalogConfig& config = mon_operation.config;
    auto archives_result = inspect_mon_catalog_archives(mon_operation, context);
    if (!archives_result)
        return Result<PreparedArtifact>::failure(archives_result.error());
    const auto& archives = archives_result.value();

    const std::size_t personal_count = archives[0]->members.size();
    auto personal_count_valid = mon_require_count(archives, 3U, personal_count,
                                                  "mon learnset and personal member counts differ");
    if (!personal_count_valid)
        return Result<PreparedArtifact>::failure(personal_count_valid.error());
    auto evolution_count_valid = mon_require_count(
        archives, 4U, personal_count, "mon evolution and personal member counts differ");
    if (!evolution_count_valid)
        return Result<PreparedArtifact>::failure(evolution_count_valid.error());
    if (personal_count == 0U || config.forms.empty() || archives[1]->members.size() == 0U ||
        archives[2]->members.size() != config.growth_curves.size() ||
        archives[5]->members.size() < config.moves.size())
        return Result<PreparedArtifact>::failure(
            invalid("mon catalog source archive counts disagree with config"));

    auto source_records_result =
        decode_mon_catalog_source_records(config, context, mon_operation, archives, personal_count);
    if (!source_records_result)
        return Result<PreparedArtifact>::failure(source_records_result.error());
    auto source_records = std::move(source_records_result).value();
    auto& text_banks = source_records.text_banks;
    auto& personal_records = source_records.personal_records;
    auto& performance_records = source_records.performance_records;
    auto& growth_curves = source_records.growth_curves;
    auto& learnsets = source_records.learnsets;
    auto& evolutions = source_records.evolutions;
    auto& moves = source_records.moves;
    const auto& weights = source_records.weights;

    for (std::uint32_t member_id = 0; member_id < personal_count; ++member_id) {
        const bool reachable = std::any_of(
            config.forms.begin(), config.forms.end(),
            [member_id](const MonCatalogForm& form) { return form.personal_member == member_id; });
        if (!reachable)
            return Result<PreparedArtifact>::failure(
                invalid("mon personal archive contains an unreachable member"));
    }
    for (const MonCatalogForm& form : config.forms) {
        if (form.personal_member >= personal_records.size() ||
            (form.performance_member && *form.performance_member >= performance_records.size()))
            return Result<PreparedArtifact>::failure(
                invalid("mon form selects an absent source member"));
    }

    auto growth_curves_value_result = assemble_mon_growth_curves(config, growth_curves);
    if (!growth_curves_value_result)
        return Result<PreparedArtifact>::failure(growth_curves_value_result.error());
    LiteralValue growth_curves_value = std::move(growth_curves_value_result).value();

    std::map<std::string, std::vector<std::pair<std::string, LiteralValue>>> species_fields;
    std::map<std::string, std::vector<std::pair<std::int64_t, LiteralValue>>> form_fields;
    std::map<std::string, MonCatalogSpecies> species_projection;
    if (auto step =
            assemble_mon_species(config, context, mon_operation, personal_records,
                                 performance_records, learnsets, evolutions, weights, text_banks,
                                 archives, species_fields, form_fields, species_projection);
        !step)
        return Result<PreparedArtifact>::failure(step.error());

    auto species_table = assemble_mon_species_entries(species_fields, form_fields);
    if (!species_table)
        return Result<PreparedArtifact>::failure(species_table.error());

    auto moves_table = assemble_mon_moves(config, moves, text_banks);
    if (!moves_table)
        return Result<PreparedArtifact>::failure(moves_table.error());

    auto abilities_table = assemble_mon_abilities(config, text_banks);
    if (!abilities_table)
        return Result<PreparedArtifact>::failure(abilities_table.error());

    LiteralValue catalog = literal_record(
        {{"schema", literal_string(std::string(schema_ids::mon_catalog_schema))},
         {"version", literal_record({{"id", literal_string(mon_operation.version_id)},
                                     {"language", literal_string(config.language)}})},
         {"species", LiteralValue{LiteralValue::TableOwner(std::move(species_table).value())}},
         {"moves", LiteralValue{LiteralValue::TableOwner(std::move(moves_table).value())}},
         {"abilities", LiteralValue{LiteralValue::TableOwner(std::move(abilities_table).value())}},
         {"growthCurves", std::move(growth_curves_value)}});
    auto encoded_catalog = codec::encode_lua_data(catalog);
    if (!encoded_catalog)
        return Result<PreparedArtifact>::failure(encoded_catalog.error());
    const std::string catalog_digest = codec::sha1_hex(
        std::as_bytes(std::span(encoded_catalog.value().data(), encoded_catalog.value().size())));
    std::vector<MonCatalogSpecies> projected_species;
    projected_species.reserve(species_projection.size());
    for (auto& [_, species] : species_projection)
        projected_species.push_back(std::move(species));
    std::sort(projected_species.begin(), projected_species.end(),
              [](const MonCatalogSpecies& left, const MonCatalogSpecies& right) {
                  return left.native_id < right.native_id;
              });
    MonCatalogResult catalog_result{mon_operation.version_id, config.language, catalog_digest,
                                    std::move(projected_species)};
    OperationResult operation_result{catalog_result};

    const std::string marker = std::string(schema_ids::mon_cache_format) + ":" +
                               context.source_owner->sha1() + ":" + catalog_digest;
    auto catalog_buffer = make_buffer(encoded_catalog.value(), context.accounting);
    if (!catalog_buffer)
        return Result<PreparedArtifact>::failure(catalog_buffer.error());
    auto catalog_blob =
        storage::StoredBlob::pack(std::move(catalog_buffer).value(), context.accounting);
    if (!catalog_blob)
        return Result<PreparedArtifact>::failure(catalog_blob.error());
    auto marker_buffer = make_buffer(marker, context.accounting);
    if (!marker_buffer)
        return Result<PreparedArtifact>::failure(marker_buffer.error());
    auto marker_blob =
        storage::StoredBlob::pack(std::move(marker_buffer).value(), context.accounting);
    if (!marker_blob)
        return Result<PreparedArtifact>::failure(marker_blob.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back({mon_operation.catalog.path, std::move(catalog_blob).value()});
    outputs.push_back({mon_operation.marker.path, std::move(marker_blob).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(operation_result)});
}

static const MonCatalogSpecies* find_mon_species_by_key(const MonCatalogResult& catalog,
                                                        std::string_view key) {
    const auto found = std::find_if(catalog.species.begin(), catalog.species.end(),
                                    [key](const auto& species) { return species.key == key; });
    return found == catalog.species.end() ? nullptr : &*found;
}

static Result<std::string> mon_layout_digest(const LiteralValue& value) {
    auto encoded = codec::encode_lua_data(value);
    if (!encoded)
        return Result<std::string>::failure(encoded.error());
    return Result<std::string>::success(
        codec::sha1_hex(std::as_bytes(std::span(encoded.value().data(), encoded.value().size()))));
}

static Result<std::vector<std::string>> mon_page_markers(std::string_view kind,
                                                         const std::vector<std::uint32_t>& page_ids,
                                                         const std::string& manifest_digest,
                                                         const std::string& source_sha1) {
    std::vector<std::string> markers;
    markers.reserve(page_ids.size());
    for (std::uint32_t page_id : page_ids) {
        auto page_digest = mon_layout_digest(
            literal_record({{"kind", literal_string(std::string(kind))},
                            {"pageId", literal_number(page_id)},
                            {"manifestDigest", literal_string(manifest_digest)}}));
        if (!page_digest)
            return Result<std::vector<std::string>>::failure(page_digest.error());
        markers.push_back(std::string(schema_ids::mon_cache_format) + ":" + source_sha1 + ":" +
                          page_digest.value());
    }
    return Result<std::vector<std::string>>::success(std::move(markers));
}

Result<std::monostate> static pack_mon_generated_outputs(
    const std::map<std::string, std::string>& generated,
    const std::shared_ptr<storage::ByteAccounting>& accounting,
    std::vector<std::string>& output_paths, std::vector<PreparedOutput>& outputs) {
    outputs.reserve(generated.size());
    for (const auto& [path, bytes] : generated) {
        auto buffer = make_buffer(bytes, accounting);
        if (!buffer)
            return Result<std::monostate>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), accounting);
        if (!blob)
            return Result<std::monostate>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back({path, std::move(blob).value()});
    }
    return Result<std::monostate>::success();
}
Result<std::array<std::optional<std::uint32_t>, 2>> static mon_layout_durations(
    const nitro::g2d::NanrBank& animation) {
    std::array<std::optional<std::uint32_t>, 2> durations{};
    for (const auto& sequence : animation.animations) {
        for (const auto& frame : sequence.frames) {
            if (frame.cell > 1U)
                return Result<std::array<std::optional<std::uint32_t>, 2>>::failure(
                    invalid("mon icon animation references a non-shared cell"));
            if (!durations[frame.cell])
                durations[frame.cell] = frame.duration;
        }
    }
    if (!durations[0])
        return Result<std::array<std::optional<std::uint32_t>, 2>>::failure(
            invalid("mon icon animation does not show both shared frames"));
    if (!durations[1])
        return Result<std::array<std::optional<std::uint32_t>, 2>>::failure(
            invalid("mon icon animation does not show both shared frames"));
    return Result<std::array<std::optional<std::uint32_t>, 2>>::success(durations);
}

static Result<std::monostate>
add_mon_page_entry(bool portraits, const MonLayoutGeometry& geometry,
                   const std::array<std::optional<std::uint32_t>, 2>& durations, std::uint32_t slot,
                   std::uint32_t page_id, const std::string& selector,
                   std::vector<std::pair<std::string, LiteralValue>>& entry_map) {
    std::vector<LiteralValue> frames;
    std::uint32_t first_x = 0U;
    std::uint32_t first_y = 0U;
    const std::uint32_t columns = geometry.width / geometry.cell;
    for (std::uint32_t frame = 0; frame < 2U; ++frame) {
        const std::uint32_t cell_number = slot * 2U + frame;
        const std::uint32_t x = (cell_number % columns) * geometry.cell;
        const std::uint32_t y = (cell_number / columns) * geometry.cell;
        if (frame == 0U) {
            first_x = x;
            first_y = y;
        }
        std::vector<std::pair<std::string, LiteralValue>> frame_fields{
            {"x", literal_number(x)},
            {"y", literal_number(y)},
            {"width", literal_number(geometry.cell)},
            {"height", literal_number(geometry.cell)}};
        if (!portraits) {
            const auto& duration = durations[frame];
            if (!duration)
                return Result<std::monostate>::failure(
                    invalid("mon layout frame duration is unavailable"));
            frame_fields.emplace_back("duration", literal_number(*duration));
        }
        frames.push_back(literal_record(std::move(frame_fields)));
    }
    std::vector<std::pair<std::string, LiteralValue>> entry_fields{
        {"x", literal_number(first_x)},
        {"y", literal_number(first_y)},
        {"width", literal_number(geometry.cell)},
        {"height", literal_number(geometry.cell)},
        {"frames", literal_array(std::move(frames))},
        {"pageId", literal_number(page_id)}};
    if (portraits) {
        entry_fields.emplace_back("paletteIndex", literal_number(slot));
        if (selector.starts_with("SPINDA/") && !selector.ends_with("/back"))
            entry_fields.emplace_back("personalization", literal_string("spinda"));
    }
    entry_map.emplace_back(selector, literal_record(std::move(entry_fields)));
    return Result<std::monostate>::success();
}

static Result<std::monostate> add_mon_page_sets(
    bool portraits, const std::vector<MonLayoutPagePlan::Combo>& combos,
    const std::vector<std::string>& representatives, const MonLayoutGeometry& geometry,
    std::string_view manifest_schema, std::string_view image_directory,
    std::vector<MonLayoutPagePlan>& typed_plans, std::vector<std::uint32_t>& page_ids,
    LiteralValue& manifest, const std::array<std::optional<std::uint32_t>, 2>& durations,
    std::uint32_t visuals_per_page, const std::string& version_id, const std::string& language,
    const std::vector<std::vector<std::array<std::uint32_t, 3>>>& spinda_spot_rows,
    std::int32_t spinda_second_frame_x_offset) {
    if (combos.empty())
        return Result<std::monostate>::failure(invalid("mon layout selected no visuals"));
    const std::size_t page_count = (combos.size() + visuals_per_page - 1U) / visuals_per_page;
    std::vector<LiteralValue> page_values;
    std::vector<std::pair<std::uint32_t, LiteralValue>> page_map;
    std::vector<std::pair<std::string, LiteralValue>> entry_map;
    typed_plans.reserve(page_count);
    page_values.reserve(page_count);
    for (std::size_t page_index = 0; page_index < page_count; ++page_index) {
        const auto page_id = static_cast<std::uint32_t>(page_index);
        page_ids.push_back(page_id);
        MonLayoutPagePlan plan{page_id,       geometry.width, geometry.height,
                               geometry.cell, portraits,      {}};
        const std::size_t start = page_index * visuals_per_page;
        const std::size_t end = std::min(combos.size(), start + visuals_per_page);
        for (std::size_t combo_index = start; combo_index < end; ++combo_index) {
            const auto& combo = combos[combo_index];
            plan.combos.push_back(combo);
            const auto slot = static_cast<std::uint32_t>(combo_index - start);
            std::vector<LiteralValue> selectors;
            selectors.reserve(combo.selectors.size());
            for (const std::string& selector : combo.selectors)
                selectors.push_back(literal_string(selector));
            for (const std::string& selector : combo.selectors) {
                if (auto step = add_mon_page_entry(portraits, geometry, durations, slot, page_id,
                                                   selector, entry_map);
                    !step)
                    return step;
            }
        }
        std::vector<std::pair<std::string, LiteralValue>> page_fields{
            {"pageId", literal_number(page_id)},
            {"image",
             literal_string(std::string(image_directory) + std::to_string(page_id) + ".g4im")},
            {"width", literal_number(geometry.width)},
            {"height", literal_number(geometry.height)}};
        if (portraits)
            page_fields.emplace_back(
                "indexed",
                literal_record(
                    {{"indices", literal_string("assets/generated/mon/portraits/" +
                                                std::to_string(page_id) + ".indices.r8")},
                     {"palettes", literal_string("assets/generated/mon/portraits/" +
                                                 std::to_string(page_id) + ".palettes.rgb555")},
                     {"paletteCount", literal_number(static_cast<std::uint32_t>(end - start))}}));
        LiteralValue page_value = literal_record(std::move(page_fields));
        page_map.emplace_back(page_id, page_value);
        page_values.push_back(std::move(page_value));
        typed_plans.push_back(std::move(plan));
    }
    for (const std::string& selector : representatives)
        if (std::none_of(entry_map.begin(), entry_map.end(),
                         [&](const auto& entry) { return entry.first == selector; }))
            return Result<std::monostate>::failure(
                invalid("mon layout representative selector is absent"));
    std::vector<LiteralValue> page_id_values;
    page_id_values.reserve(page_ids.size());
    for (const auto page_id : page_ids)
        page_id_values.push_back(literal_number(page_id));
    std::vector<LiteralValue> representative_values;
    representative_values.reserve(representatives.size());
    for (const std::string& selector : representatives)
        representative_values.push_back(literal_string(selector));
    std::vector<std::pair<std::string, LiteralValue>> manifest_fields{
        {"schema", literal_string(std::string(manifest_schema))},
        {"version", literal_record({{"id", literal_string(version_id)},
                                    {"language", literal_string(language)}})},
        {"pages", literal_numeric_map(std::move(page_map))},
        {"pageIds", literal_array(std::move(page_id_values))},
        {"entries", literal_record(std::move(entry_map))},
        {"representative", literal_array(std::move(representative_values))}};
    if (portraits) {
        std::vector<LiteralValue> spot_groups;
        for (const auto& group : spinda_spot_rows) {
            std::vector<LiteralValue> spot_rows;
            spot_rows.reserve(group.size());
            for (const auto row : group)
                spot_rows.push_back(literal_array(
                    {literal_number(row[0]), literal_number(row[1]), literal_number(row[2])}));
            spot_groups.push_back(literal_array(std::move(spot_rows)));
        }
        manifest_fields.emplace_back(
            "personalizations",
            literal_record(
                {{"spinda",
                  literal_record({{"spotRows", literal_array(std::move(spot_groups))},
                                  {"secondFrameXOffset", literal_number(static_cast<std::int64_t>(
                                                             spinda_second_frame_x_offset))}})}}));
    }
    manifest = literal_record(std::move(manifest_fields));
    return Result<std::monostate>::success();
    return Result<std::monostate>::success();
}

Result<std::vector<MonLayoutPagePlan::Combo>> static collect_mon_icon_combos(
    const MonCatalogResult& catalog, const MonLayoutOperation& layout_operation) {
    std::vector<MonLayoutPagePlan::Combo> icon_combos;
    std::map<std::string, std::size_t> icon_combo_indexes;
    std::map<std::string, bool> catalog_form_keys;
    for (const auto& species : catalog.species)
        for (const auto form : species.form_ids)
            catalog_form_keys.emplace(species.key + "/f" + std::to_string(form), true);
    for (const auto& selection : layout_operation.config.icons) {
        const std::size_t separator = selection.selector.find('/');
        if (separator == std::string::npos || separator + 1U >= selection.selector.size() ||
            find_mon_species_by_key(catalog, selection.selector.substr(0, separator)) == nullptr)
            return Result<std::vector<MonLayoutPagePlan::Combo>>::failure(
                invalid("mon icon selector is absent from catalog"));
        const std::string selector_suffix = selection.selector.substr(separator + 1U);
        const std::string form_key = selection.selector.substr(0, separator) + "/f" +
                                     (selector_suffix == "egg" ? "0" : selector_suffix.substr(1U));
        if (!catalog_form_keys.contains(form_key))
            return Result<std::vector<MonLayoutPagePlan::Combo>>::failure(
                invalid("mon icon form is absent from catalog"));
        const std::string key =
            std::to_string(selection.naix) + ":" + std::to_string(selection.palette);
        auto [found, inserted] = icon_combo_indexes.emplace(key, icon_combos.size());
        if (inserted)
            icon_combos.push_back({selection.naix, selection.palette, false, 0U, 0U, {}});
        icon_combos[found->second].selectors.push_back(selection.selector);
    }
    return Result<std::vector<MonLayoutPagePlan::Combo>>::success(std::move(icon_combos));
}

Result<std::vector<MonLayoutPagePlan::Combo>> static collect_mon_portrait_combos(
    const MonCatalogResult& catalog, const MonLayoutOperation& layout_operation,
    const std::shared_ptr<const rom::NarcDirectory>& graphics_archive,
    const std::shared_ptr<const rom::NarcDirectory>& other_archive) {
    std::vector<MonLayoutPagePlan::Combo> portrait_combos;
    std::map<std::string, std::size_t> portrait_combo_indexes;
    std::map<std::pair<bool, std::uint32_t>, bool> member_presence;
    for (const auto& selection : layout_operation.config.portraits) {
        const auto species = std::find_if(
            catalog.species.begin(), catalog.species.end(),
            [&selection](const auto& value) { return value.native_id == selection.species_id; });
        if (species == catalog.species.end() ||
            !std::binary_search(species->form_ids.begin(), species->form_ids.end(), selection.form))
            return Result<std::vector<MonLayoutPagePlan::Combo>>::failure(
                invalid("mon portrait form is absent from catalog"));
        const auto probe_key = std::pair{selection.probe_other, selection.probe_member_id};
        auto present = member_presence.find(probe_key);
        if (present == member_presence.end()) {
            const std::shared_ptr<const rom::NarcDirectory>& probe_archive =
                selection.probe_other ? other_archive : graphics_archive;
            const auto& probe_members = probe_archive->members;
            if (selection.probe_member_id >= probe_members.size())
                return Result<std::vector<MonLayoutPagePlan::Combo>>::failure(
                    invalid("mon layout probe member is absent from its archive"));
            present = member_presence
                          .emplace(probe_key, probe_members[selection.probe_member_id].size != 0U)
                          .first;
        }
        if (!present->second)
            continue;
        const std::string key = std::string(selection.other ? "other:" : "base:") +
                                std::to_string(selection.character_member_id) + ":" +
                                std::to_string(selection.palette_member_id);
        auto [found, inserted] = portrait_combo_indexes.emplace(key, portrait_combos.size());
        if (inserted)
            portrait_combos.push_back({0U,
                                       0U,
                                       selection.other,
                                       selection.character_member_id,
                                       selection.palette_member_id,
                                       {}});
        portrait_combos[found->second].selectors.push_back(selection.selector);
    }
    return Result<std::vector<MonLayoutPagePlan::Combo>>::success(std::move(portrait_combos));
}

Result<PreparedArtifact> execute_mon_layout(const MonLayoutOperation& layout_operation,
                                            OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("mon layout requires a verified ROM"));
    const auto catalog_dependency =
        find_dependency_artifact(context.dependency_artifacts, JobRef{"mon-catalog", ""});
    if (!catalog_dependency)
        return Result<PreparedArtifact>::failure(catalog_dependency.error());
    const auto* catalog = std::get_if<MonCatalogResult>(catalog_dependency.value()->result.get());
    if (catalog == nullptr || catalog->version_id != layout_operation.version_id ||
        catalog->language != layout_operation.config.language)
        return Result<PreparedArtifact>::failure(
            invalid("mon layout requires the matching typed catalog result"));
    const auto icon_archive =
        rom::inspect_narc(context.source_owner, layout_operation.source_paths[0]);
    const auto graphics_archive =
        rom::inspect_narc(context.source_owner, layout_operation.source_paths[1]);
    const auto other_archive =
        rom::inspect_narc(context.source_owner, layout_operation.source_paths[2]);
    if (!icon_archive)
        return Result<PreparedArtifact>::failure(icon_archive.error());
    if (!graphics_archive)
        return Result<PreparedArtifact>::failure(graphics_archive.error());
    if (!other_archive)
        return Result<PreparedArtifact>::failure(other_archive.error());
    const auto read_member = [&context, &layout_operation](std::size_t archive,
                                                           std::uint32_t member_id) {
        return rom::read_narc_member(context.source_owner, layout_operation.source_paths[archive],
                                     member_id, context.accounting);
    };
    auto animation_member = read_member(0U, 1U);
    if (!animation_member)
        return Result<PreparedArtifact>::failure(animation_member.error());
    auto animation = nitro::g2d::decode_nanr(animation_member.value()->bytes());
    if (!animation)
        return Result<PreparedArtifact>::failure(animation.error());
    if (animation.value().animations.empty())
        return Result<PreparedArtifact>::failure(invalid("mon icon animation is invalid"));
    auto durations = mon_layout_durations(animation.value());
    if (!durations)
        return Result<PreparedArtifact>::failure(durations.error());

    auto icon_combos_result = collect_mon_icon_combos(*catalog, layout_operation);
    if (!icon_combos_result)
        return Result<PreparedArtifact>::failure(icon_combos_result.error());
    auto icon_combos = std::move(icon_combos_result).value();

    auto portrait_combos_result = collect_mon_portrait_combos(
        *catalog, layout_operation, graphics_archive.value(), other_archive.value());
    if (!portrait_combos_result)
        return Result<PreparedArtifact>::failure(portrait_combos_result.error());
    auto portrait_combos = std::move(portrait_combos_result).value();

    LiteralValue icons_manifest, portraits_manifest;
    MonLayoutResult layout_result;
    layout_result.version_id = layout_operation.version_id;
    auto icon_plan = add_mon_page_sets(
        false, icon_combos, layout_operation.config.icon_representatives,
        layout_operation.config.icon_page, schema_ids::mon_icon_manifest_schema,
        "assets/generated/mon/icons/", layout_result.page_plans, layout_result.icon_page_ids,
        icons_manifest, durations.value(), layout_operation.config.visuals_per_page,
        layout_operation.version_id, layout_operation.config.language,
        layout_operation.config.spinda_spot_rows,
        layout_operation.config.spinda_second_frame_x_offset);
    if (!icon_plan)
        return Result<PreparedArtifact>::failure(icon_plan.error());
    auto portrait_plan = add_mon_page_sets(
        true, portrait_combos, layout_operation.config.portrait_representatives,
        layout_operation.config.portrait_page, schema_ids::mon_portrait_manifest_schema,
        "assets/generated/mon/portraits/", layout_result.page_plans,
        layout_result.portrait_page_ids, portraits_manifest, durations.value(),
        layout_operation.config.visuals_per_page, layout_operation.version_id,
        layout_operation.config.language, layout_operation.config.spinda_spot_rows,
        layout_operation.config.spinda_second_frame_x_offset);
    if (!portrait_plan)
        return Result<PreparedArtifact>::failure(portrait_plan.error());

    auto icon_digest = mon_layout_digest(icons_manifest);
    auto portrait_digest = mon_layout_digest(portraits_manifest);
    auto combined_digest = mon_layout_digest(
        literal_record({{"icons", icons_manifest}, {"portraits", portraits_manifest}}));
    if (!icon_digest)
        return Result<PreparedArtifact>::failure(icon_digest.error());
    if (!portrait_digest)
        return Result<PreparedArtifact>::failure(portrait_digest.error());
    if (!combined_digest)
        return Result<PreparedArtifact>::failure(combined_digest.error());
    layout_result.icon_manifest_digest = icon_digest.value();
    layout_result.portrait_manifest_digest = portrait_digest.value();
    layout_result.marker = std::string(schema_ids::mon_cache_format) + ":" +
                           context.source_owner->sha1() + ":" + combined_digest.value();
    auto icon_markers =
        mon_page_markers("icons", layout_result.icon_page_ids, layout_result.icon_manifest_digest,
                         context.source_owner->sha1());
    if (!icon_markers)
        return Result<PreparedArtifact>::failure(icon_markers.error());
    layout_result.icon_page_markers = std::move(icon_markers).value();
    auto portrait_markers =
        mon_page_markers("portraits", layout_result.portrait_page_ids,
                         layout_result.portrait_manifest_digest, context.source_owner->sha1());
    if (!portrait_markers)
        return Result<PreparedArtifact>::failure(portrait_markers.error());
    layout_result.portrait_page_markers = std::move(portrait_markers).value();

    const auto serialize = [](const LiteralValue& value) -> Result<std::string> {
        return codec::encode_lua_data(value);
    };
    std::map<std::string, std::string> generated;
    const auto insert_literal = [&generated, &serialize](std::string path,
                                                         const LiteralValue& value) {
        auto encoded = serialize(value);
        if (!encoded)
            return false;
        return generated.emplace(std::move(path), std::move(encoded).value()).second;
    };
    if (!insert_literal(layout_operation.icons.path, icons_manifest))
        return Result<PreparedArtifact>::failure(invalid("mon layout manifest staging failed"));
    if (!insert_literal(layout_operation.portraits.path, portraits_manifest))
        return Result<PreparedArtifact>::failure(invalid("mon layout manifest staging failed"));
    if (!generated.emplace(layout_operation.marker.path, layout_result.marker).second)
        return Result<PreparedArtifact>::failure(invalid("mon layout marker path collides"));
    std::vector<std::string> output_paths;
    std::vector<PreparedOutput> outputs;
    if (auto step =
            pack_mon_generated_outputs(generated, context.accounting, output_paths, outputs);
        !step)
        return Result<PreparedArtifact>::failure(step.error());

    auto valid_paths =
        validate_operation_result_paths(OperationResult{layout_result}, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::move(layout_result)}});
}

namespace {

struct MonPortraitComboPixels final {
    std::array<raster::Image, 2> frames;
    std::array<std::string, 2> indices;
    std::string palettes;
};

Result<nitro::g2d::NclrPalette>
decode_mon_icon_palette(const rom::SourceOwner& source_owner, const std::string& archive_path,
                        const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto palette_member = rom::read_narc_member(source_owner, archive_path, 0U, accounting);
    if (!palette_member)
        return Result<nitro::g2d::NclrPalette>::failure(palette_member.error());
    auto decoded_palette = nitro::g2d::decode_nclr(palette_member.value()->bytes());
    if (!decoded_palette)
        return Result<nitro::g2d::NclrPalette>::failure(decoded_palette.error());
    if (decoded_palette.value().depth != 3U || decoded_palette.value().colors.size() != 256U)
        return Result<nitro::g2d::NclrPalette>::failure(
            invalid("mon icon palette is not one 256-color bank"));
    return decoded_palette;
}

Result<std::array<raster::Image, 2>>
decode_mon_icon_frames_with_palette(const nitro::g2d::NclrPalette& decoded_palette,
                                    std::span<const std::byte> character_bytes,
                                    std::uint32_t palette) {
    if (palette > 15U)
        return Result<std::array<raster::Image, 2>>::failure(
            invalid("mon icon palette index is out of range"));
    auto character = nitro::g2d::decode_ncgr(character_bytes);
    if (!character)
        return Result<std::array<raster::Image, 2>>::failure(character.error());
    if (character.value().depth != 3U ||
        character.value().tiles.size() != static_cast<std::size_t>(32U) * 32U)
        return Result<std::array<raster::Image, 2>>::failure(
            invalid("mon icon character is not an exact two-frame 4bpp image"));
    std::array<raster::Image, 2> frames{
        raster::Image{32U, 32U,
                      std::vector<std::uint8_t>(static_cast<std::size_t>(32U) * 32U * 4U, 0U)},
        raster::Image{32U, 32U,
                      std::vector<std::uint8_t>(static_cast<std::size_t>(32U) * 32U * 4U, 0U)}};
    for (std::size_t frame = 0; frame < 2U; ++frame) {
        raster::Image& image = frames[frame];
        for (std::size_t y = 0; y < 32U; ++y) {
            const std::size_t tile_row = y / 8U;
            const std::size_t row_in_tile = y % 8U;
            for (std::size_t x = 0; x < 32U; ++x) {
                const std::size_t tile = frame * 16U + tile_row * 4U + x / 8U;
                const std::size_t byte_offset = tile * 32U + row_in_tile * 4U + (x % 8U) / 2U;
                const std::uint8_t packed =
                    std::to_integer<std::uint8_t>(character.value().tiles[byte_offset]);
                const std::uint32_t color_index = (x % 2U) == 0U ? packed & 0x0fU : packed >> 4U;
                if (color_index == 0U)
                    continue;
                const auto& color =
                    decoded_palette.colors[static_cast<std::size_t>(palette) * 16U + color_index];
                const std::size_t dest = (y * 32U + x) * 4U;
                image.pixels[dest] = static_cast<std::uint8_t>(color.r);
                image.pixels[dest + 1U] = static_cast<std::uint8_t>(color.g);
                image.pixels[dest + 2U] = static_cast<std::uint8_t>(color.b);
                image.pixels[dest + 3U] = 255U;
            }
        }
    }
    return Result<std::array<raster::Image, 2>>::success(std::move(frames));
}

Result<std::array<raster::Image, 2>>
decode_mon_icon_frames(const rom::SourceOwner& source_owner, const std::string& archive_path,
                       std::uint32_t naix, std::uint32_t palette,
                       const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto decoded_palette = decode_mon_icon_palette(source_owner, archive_path, accounting);
    if (!decoded_palette)
        return Result<std::array<raster::Image, 2>>::failure(decoded_palette.error());
    auto character_member = rom::read_narc_member(source_owner, archive_path, naix, accounting);
    if (!character_member)
        return Result<std::array<raster::Image, 2>>::failure(character_member.error());
    return decode_mon_icon_frames_with_palette(decoded_palette.value(),
                                               character_member.value()->bytes(), palette);
}

Result<MonPortraitComboPixels>
decode_mon_portrait_combo(const rom::SourceOwner& source_owner, const std::string& archive_path,
                          std::uint32_t character_member_id, std::uint32_t palette_member_id,
                          const std::shared_ptr<storage::ByteAccounting>& accounting) {
    auto character_member =
        rom::read_narc_member(source_owner, archive_path, character_member_id, accounting);
    auto palette_member =
        rom::read_narc_member(source_owner, archive_path, palette_member_id, accounting);
    if (!character_member)
        return Result<MonPortraitComboPixels>::failure(character_member.error());
    if (!palette_member)
        return Result<MonPortraitComboPixels>::failure(palette_member.error());
    auto decoded = mon_indexed_portrait::decode_indexed_portrait(character_member.value()->bytes(),
                                                                 palette_member.value()->bytes());
    if (!decoded)
        return Result<MonPortraitComboPixels>::failure(decoded.error());
    auto palette = nitro::g2d::decode_nclr(palette_member.value()->bytes());
    if (!palette)
        return Result<MonPortraitComboPixels>::failure(palette.error());
    MonPortraitComboPixels combo;
    combo.palettes.reserve(32U);
    for (const std::uint16_t word : palette.value().color_words) {
        const std::uint16_t masked = static_cast<std::uint16_t>(word & 0x7fffU);
        combo.palettes.push_back(static_cast<char>(masked & 0xffU));
        combo.palettes.push_back(static_cast<char>(masked >> 8U));
    }
    for (std::size_t frame = 0; frame < 2U; ++frame) {
        combo.indices[frame] = decoded.value().frames[frame];
        raster::Image image{
            80U, 80U, std::vector<std::uint8_t>(static_cast<std::size_t>(80U) * 80U * 4U, 0U)};
        for (std::size_t pixel = 0; pixel < static_cast<std::size_t>(80U) * 80U; ++pixel) {
            const auto color_index = static_cast<std::uint8_t>(combo.indices[frame][pixel]);
            if (color_index == 0U)
                continue;
            const auto& color = decoded.value().palette[color_index];
            image.pixels[pixel * 4U] = color.r;
            image.pixels[pixel * 4U + 1U] = color.g;
            image.pixels[pixel * 4U + 2U] = color.b;
            image.pixels[pixel * 4U + 3U] = 255U;
        }
        combo.frames[frame] = std::move(image);
    }
    return Result<MonPortraitComboPixels>::success(std::move(combo));
}

} // namespace

Result<PreparedArtifact> execute_mon_icon_visual(const MonIconVisualOperation& visual_operation,
                                                 OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon icon-visual requires a verified ROM"));
    const auto* selected = std::get_if<MonIconVisualSelector>(&context.selector);
    if (selected == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon icon-visual requires its naix/palette selector"));
    const auto archive =
        rom::inspect_narc(context.source_owner, visual_operation.icon_archive_path);
    if (!archive)
        return Result<PreparedArtifact>::failure(archive.error());
    if (selected->naix >= archive.value()->members.size())
        return Result<PreparedArtifact>::failure(
            invalid("mon icon-visual references a missing character member"));
    auto frames = decode_mon_icon_frames(context.source_owner, visual_operation.icon_archive_path,
                                         selected->naix, selected->palette, context.accounting);
    if (!frames)
        return Result<PreparedArtifact>::failure(frames.error());
    std::vector<std::pair<std::string, std::string>> generated;
    std::vector<std::string> frame_pixels;
    for (std::size_t frame = 0; frame < 2U; ++frame) {
        auto encoded = raster::encode_g4im(frames.value()[frame]);
        if (!encoded)
            return Result<PreparedArtifact>::failure(encoded.error());
        if (visual_operation.pixels)
            frame_pixels.push_back(std::string(static_cast<const char*>(static_cast<const void*>(
                                                   frames.value()[frame].pixels.data())),
                                               frames.value()[frame].pixels.size()));
        generated.emplace_back(visual_operation.frames.directory + std::to_string(selected->naix) +
                                   "-" + std::to_string(selected->palette) + "-" +
                                   std::to_string(frame) + visual_operation.frames.suffix,
                               std::move(encoded).value());
    }
    MonIconVisualResult result{selected->naix, selected->palette, std::move(frame_pixels)};
    std::vector<std::string> output_paths;
    std::vector<PreparedOutput> outputs;
    for (auto& [path, bytes] : generated) {
        auto buffer = make_buffer(bytes, context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back({path, std::move(blob).value()});
    }
    auto valid_paths = validate_operation_result_paths(OperationResult{result}, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), OperationResult{result}});
}

Result<PreparedArtifact>
execute_mon_portrait_visual(const MonPortraitVisualOperation& visual_operation,
                            OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon portrait-visual requires a verified ROM"));
    const auto* selected = std::get_if<MonPortraitVisualSelector>(&context.selector);
    if (selected == nullptr || selected->archive_id > 1U)
        return Result<PreparedArtifact>::failure(
            invalid("mon portrait-visual requires its archive/member selector"));
    const std::string& archive_path = visual_operation.archive_paths[selected->archive_id];
    const auto archive = rom::inspect_narc(context.source_owner, archive_path);
    if (!archive)
        return Result<PreparedArtifact>::failure(archive.error());
    if (selected->character_member_id >= archive.value()->members.size() ||
        selected->palette_member_id >= archive.value()->members.size())
        return Result<PreparedArtifact>::failure(
            invalid("mon portrait-visual references a missing NARC member"));
    auto combo =
        decode_mon_portrait_combo(context.source_owner, archive_path, selected->character_member_id,
                                  selected->palette_member_id, context.accounting);
    if (!combo)
        return Result<PreparedArtifact>::failure(combo.error());
    const std::string stem = std::to_string(selected->archive_id) + "-" +
                             std::to_string(selected->character_member_id) + "-" +
                             std::to_string(selected->palette_member_id);
    std::vector<std::pair<std::string, std::string>> generated;
    for (std::size_t frame = 0; frame < 2U; ++frame) {
        auto encoded = raster::encode_g4im(combo.value().frames[frame]);
        if (!encoded)
            return Result<PreparedArtifact>::failure(encoded.error());
        generated.emplace_back(visual_operation.frames.directory + stem + "-" +
                                   std::to_string(frame) + visual_operation.frames.suffix,
                               std::move(encoded).value());
        generated.emplace_back(visual_operation.indices.directory + stem + "-" +
                                   std::to_string(frame) + visual_operation.indices.suffix,
                               combo.value().indices[frame]);
    }
    generated.emplace_back(visual_operation.palettes.directory + stem +
                               visual_operation.palettes.suffix,
                           combo.value().palettes);
    MonPortraitVisualResult result{selected->archive_id, selected->character_member_id,
                                   selected->palette_member_id};
    std::vector<std::string> output_paths;
    std::vector<PreparedOutput> outputs;
    for (auto& [path, bytes] : generated) {
        auto buffer = make_buffer(bytes, context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back({path, std::move(blob).value()});
    }
    auto valid_paths = validate_operation_result_paths(OperationResult{result}, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), OperationResult{result}});
}

Result<PreparedArtifact>
execute_mon_indexed_portrait(const MonIndexedPortraitOperation& indexed_operation,
                             OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon indexed-portrait requires a verified ROM"));
    const auto* selected = std::get_if<MonPortraitVisualSelector>(&context.selector);
    if (selected == nullptr || selected->archive_id > 1U)
        return Result<PreparedArtifact>::failure(
            invalid("mon indexed-portrait requires its archive/member selector"));
    const std::string& archive_path = indexed_operation.archive_paths[selected->archive_id];
    const auto archive = rom::inspect_narc(context.source_owner, archive_path);
    if (!archive)
        return Result<PreparedArtifact>::failure(archive.error());
    if (selected->character_member_id >= archive.value()->members.size() ||
        selected->palette_member_id >= archive.value()->members.size())
        return Result<PreparedArtifact>::failure(
            invalid("mon indexed-portrait references a missing NARC member"));
    auto character_member = rom::read_narc_member(
        context.source_owner, archive_path, selected->character_member_id, context.accounting);
    auto palette_member = rom::read_narc_member(context.source_owner, archive_path,
                                                selected->palette_member_id, context.accounting);
    if (!character_member)
        return Result<PreparedArtifact>::failure(character_member.error());
    if (!palette_member)
        return Result<PreparedArtifact>::failure(palette_member.error());
    auto decoded = mon_indexed_portrait::decode_indexed_portrait(character_member.value()->bytes(),
                                                                 palette_member.value()->bytes());
    if (!decoded)
        return Result<PreparedArtifact>::failure(decoded.error());
    MonIndexedPortraitResult result;
    result.archive_id = selected->archive_id;
    result.character_member_id = selected->character_member_id;
    result.palette_member_id = selected->palette_member_id;
    result.frames = std::move(decoded.value().frames);
    for (const auto& color : decoded.value().palette)
        result.palette.push_back(MonIndexedPortraitColorResult{color.r, color.g, color.b, color.a});
    auto valid_paths = validate_operation_result_paths(OperationResult{result}, {});
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), {}, OperationResult{std::move(result)}});
}

static std::string encode_mon_page_image(const raster::Image& canvas) {
    std::string encoded_image{"G4IM", 4};
    const auto append_u16 = [](std::string& bytes, std::uint16_t value) {
        bytes.push_back(static_cast<char>(value & 0xffU));
        bytes.push_back(static_cast<char>(value >> 8U));
    };
    const auto append_u32 = [](std::string& bytes, std::uint32_t value) {
        for (unsigned shift = 0; shift < 32U; shift += 8U)
            bytes.push_back(static_cast<char>((value >> shift) & 0xffU));
    };
    append_u16(encoded_image, 1U);
    append_u16(encoded_image, 2U);
    append_u32(encoded_image, canvas.width);
    append_u32(encoded_image, canvas.height);
    append_u32(encoded_image, 0U);
    append_u32(encoded_image, static_cast<std::uint32_t>(canvas.pixels.size()));
    encoded_image.append(static_cast<const char*>(static_cast<const void*>(canvas.pixels.data())),
                         canvas.pixels.size());
    return encoded_image;
}
static bool place_mon_page_frame(raster::Image& canvas, const MonLayoutPagePlan& plan,
                                 std::uint32_t columns, raster::Image& frame,
                                 std::size_t cell_number) {
    const std::size_t origin_x = (cell_number % columns) * plan.cell;
    const std::size_t origin_y = (cell_number / columns) * plan.cell;
    if (frame.width != plan.cell || frame.height != plan.cell)
        return false;
    for (std::uint32_t row = 0; row < plan.cell; ++row) {
        const std::size_t source = static_cast<std::size_t>(row) * plan.cell * 4U;
        const std::size_t destination = ((origin_y + row) * plan.width + origin_x) * 4U;
        std::copy(frame.pixels.begin() + static_cast<std::ptrdiff_t>(source),
                  frame.pixels.begin() + static_cast<std::ptrdiff_t>(
                                             source + static_cast<std::size_t>(plan.cell) * 4U),
                  canvas.pixels.begin() + static_cast<std::ptrdiff_t>(destination));
    }
    return true;
}

static Result<std::monostate> place_mon_portrait_combo(const OperationExecutionContext& context,
                                                       const MonPagePackOperation& pack_operation,
                                                       const MonLayoutPagePlan::Combo& combo,
                                                       std::size_t slot, std::uint32_t columns,
                                                       const MonLayoutPagePlan& plan,
                                                       raster::Image& canvas, std::string& indices,
                                                       std::string& palettes) {
    auto decoded = decode_mon_portrait_combo(
        context.source_owner, pack_operation.archive_paths[combo.other ? 1U : 0U],
        combo.character_member_id, combo.palette_member_id, context.accounting);
    if (!decoded)
        return Result<std::monostate>::failure(decoded.error());
    for (std::size_t frame = 0; frame < 2U; ++frame) {
        if (!place_mon_page_frame(canvas, plan, columns, decoded.value().frames[frame],
                                  slot * 2U + frame))
            return Result<std::monostate>::failure(
                invalid("mon page-pack visual frame is malformed"));
        const std::string& plane = decoded.value().indices[frame];
        if (plane.size() != static_cast<std::size_t>(plan.cell) * plan.cell)
            return Result<std::monostate>::failure(
                invalid("mon page-pack index frame is malformed"));
        const std::size_t cell_number = slot * 2U + frame;
        const std::size_t origin_x = (cell_number % columns) * plan.cell;
        const std::size_t origin_y = (cell_number / columns) * plan.cell;
        for (std::uint32_t row = 0; row < plan.cell; ++row)
            for (std::uint32_t col = 0; col < plan.cell; ++col)
                indices[(origin_y + row) * plan.width + origin_x + col] =
                    plane[row * plan.cell + col];
    }
    if (decoded.value().palettes.size() != 32U)
        return Result<std::monostate>::failure(invalid("mon page-pack palette is malformed"));
    palettes.append(decoded.value().palettes);
    return Result<std::monostate>::success();
}

Result<std::monostate> static place_mon_icon_combo(
    const OperationExecutionContext& context, const MonPagePackOperation& pack_operation,
    const MonLayoutPagePlan::Combo& combo, std::size_t slot, std::uint32_t columns,
    const MonLayoutPagePlan& plan, raster::Image& canvas,
    const std::optional<nitro::g2d::NclrPalette>& icon_palette) {
    auto character_member = rom::read_narc_member(
        context.source_owner, pack_operation.archive_paths[0], combo.naix, context.accounting);
    if (!character_member)
        return Result<std::monostate>::failure(character_member.error());
    if (!icon_palette)
        return Result<std::monostate>::failure(invalid("mon page-pack visual frame is malformed"));
    auto frames = decode_mon_icon_frames_with_palette(
        *icon_palette, character_member.value()->bytes(), combo.palette);
    if (!frames)
        return Result<std::monostate>::failure(frames.error());
    for (std::size_t frame = 0; frame < 2U; ++frame)
        if (!place_mon_page_frame(canvas, plan, columns, frames.value()[frame], slot * 2U + frame))
            return Result<std::monostate>::failure(
                invalid("mon page-pack visual frame is malformed"));
    return Result<std::monostate>::success();
}

Result<PreparedArtifact> execute_mon_page_pack(const MonPagePackOperation& pack_operation,
                                               OperationExecutionContext context) {
    if (context.source_owner == nullptr)
        return Result<PreparedArtifact>::failure(invalid("mon page-pack requires a verified ROM"));
    const auto layout_dependency =
        find_dependency_artifact(context.dependency_artifacts, JobRef{"mon-layout", ""});
    if (!layout_dependency)
        return Result<PreparedArtifact>::failure(layout_dependency.error());
    const auto* layout = std::get_if<MonLayoutResult>(layout_dependency.value()->result.get());
    const auto* selected = std::get_if<MonIconPageSelector>(&context.selector);
    if (layout == nullptr || selected == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("mon page-pack requires its typed layout and page selector"));
    const auto plan = std::find_if(layout->page_plans.begin(), layout->page_plans.end(),
                                   [selected, pack_operation](const MonLayoutPagePlan& candidate) {
                                       return candidate.portraits == pack_operation.portraits &&
                                              candidate.page_id == selected->page_id;
                                   });
    const auto& page_ids =
        pack_operation.portraits ? layout->portrait_page_ids : layout->icon_page_ids;
    if (plan == layout->page_plans.end() ||
        std::find(page_ids.begin(), page_ids.end(), selected->page_id) == page_ids.end() ||
        plan->combos.empty() || plan->combos.size() > 16U || plan->cell == 0U ||
        plan->width > 4096U || plan->height > 4096U || plan->width % plan->cell != 0U ||
        plan->height % plan->cell != 0U ||
        static_cast<std::uint64_t>(plan->width / plan->cell) * (plan->height / plan->cell) <
            2ULL * plan->combos.size())
        return Result<PreparedArtifact>::failure(
            invalid("mon page-pack selector is absent from the typed layout"));
    const std::uint32_t columns = plan->width / plan->cell;
    raster::Image canvas{
        plan->width, plan->height,
        std::vector<std::uint8_t>(static_cast<std::size_t>(plan->width) * plan->height * 4U, 0U)};
    std::string indices;
    if (pack_operation.portraits)
        indices.assign(static_cast<std::size_t>(plan->width) * plan->height, '\0');
    std::string palettes;
    // Icon pages decode the shared 256-color palette once, not per combo.
    std::optional<nitro::g2d::NclrPalette> icon_palette;
    if (!pack_operation.portraits) {
        auto decoded = decode_mon_icon_palette(context.source_owner,
                                               pack_operation.archive_paths[0], context.accounting);
        if (!decoded)
            return Result<PreparedArtifact>::failure(decoded.error());
        icon_palette = std::move(decoded).value();
    }
    for (std::size_t slot = 0; slot < plan->combos.size(); ++slot) {
        const auto& combo = plan->combos[slot];
        if (pack_operation.portraits) {
            if (auto step = place_mon_portrait_combo(context, pack_operation, combo, slot, columns,
                                                     *plan, canvas, indices, palettes);
                !step)
                return Result<PreparedArtifact>::failure(step.error());
        } else {
            if (auto step = place_mon_icon_combo(context, pack_operation, combo, slot, columns,
                                                 *plan, canvas, icon_palette);
                !step)
                return Result<PreparedArtifact>::failure(step.error());
        }
    }

    bool visible = false;
    for (std::size_t pixel = 3U; pixel < canvas.pixels.size(); pixel += 4U) {
        if (canvas.pixels[pixel] != 0U) {
            visible = true;
            break;
        }
    }
    if (!visible)
        return Result<PreparedArtifact>::failure(
            invalid("mon page-pack addresses no visible pixels"));
    // Pages keep the straight-RGBA representation the previous page
    // assembler emitted; the Lua reader exposes indexed payloads as
    // indices, so canonical indexed encoding would change readings.
    std::string encoded_image = encode_mon_page_image(canvas);

    MonPagePackResult result{
        selected->page_id, plan->width, plan->height, pack_operation.portraits,
        pack_operation.portraits ? static_cast<std::uint32_t>(plan->combos.size()) : 0U};
    std::vector<std::pair<std::string, std::string>> generated{
        {pack_operation.images.directory + std::to_string(selected->page_id) +
             pack_operation.images.suffix,
         std::move(encoded_image)}};
    if (pack_operation.portraits) {
        generated.emplace_back(pack_operation.indices.directory +
                                   std::to_string(selected->page_id) +
                                   pack_operation.indices.suffix,
                               std::move(indices));
        generated.emplace_back(pack_operation.palettes.directory +
                                   std::to_string(selected->page_id) +
                                   pack_operation.palettes.suffix,
                               std::move(palettes));
    }
    std::vector<std::string> output_paths;
    std::vector<PreparedOutput> outputs;
    for (auto& [path, bytes] : generated) {
        auto buffer = make_buffer(bytes, context.accounting);
        if (!buffer)
            return Result<PreparedArtifact>::failure(buffer.error());
        auto blob = storage::StoredBlob::pack(std::move(buffer).value(), context.accounting);
        if (!blob)
            return Result<PreparedArtifact>::failure(blob.error());
        output_paths.push_back(path);
        outputs.push_back({path, std::move(blob).value()});
    }
    auto valid_paths = validate_operation_result_paths(OperationResult{result}, output_paths);
    if (!valid_paths)
        return Result<PreparedArtifact>::failure(valid_paths.error());
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), OperationResult{result}});
}

} // namespace portemon::runtime::producer::operation_detail
