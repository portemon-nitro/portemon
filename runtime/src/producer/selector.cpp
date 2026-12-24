// Job-selector encode/decode: the single owner of every persisted
// selector prefix. See selector.hpp; do not fork encodings elsewhere.
#include "runtime/src/producer/selector.hpp"

#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <utility>
#include <vector>

namespace portemon::runtime::producer {
namespace {

const InputValue* selector_field(const InputValue& value, std::string_view name) {
    if (!value.is_table())
        return nullptr;
    const auto& table = value.as_table();
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* key = std::get_if<std::string>(&table.keys[index]);
        if (key != nullptr && *key == name)
            return &table.values[index];
    }
    return nullptr;
}

bool selector_exact_fields(const InputValue& value,
                           std::initializer_list<std::string_view> expected) {
    if (!value.is_table() || value.as_table().keys.size() != expected.size())
        return false;
    std::vector<std::string_view> seen;
    seen.reserve(expected.size());
    for (const auto& key_value : value.as_table().keys) {
        const auto* key = std::get_if<std::string>(&key_value);
        if (key == nullptr || std::find(expected.begin(), expected.end(), *key) == expected.end() ||
            std::find(seen.begin(), seen.end(), *key) != seen.end())
            return false;
        seen.push_back(*key);
    }
    return true;
}

bool append_canonical_selector(std::string& output, const InputValue& value, std::size_t depth) {
    if (depth > 16U)
        return false;
    if (value.is_boolean()) {
        output += value.as_boolean() ? "b1;" : "b0;";
        return true;
    }
    if (value.is_number()) {
        const double number = value.as_number();
        if (!std::isfinite(number))
            return false;
        if (std::trunc(number) == number && number >= -9223372036854775808.0 &&
            number < 9223372036854775808.0) {
            output += "i" + std::to_string(static_cast<std::int64_t>(number)) + ";";
        } else {
            std::uint64_t bits = 0;
            std::memcpy(&bits, &number, sizeof(bits));
            output += "d" + std::to_string(bits) + ";";
        }
        return true;
    }
    if (value.is_string()) {
        output += "s" + std::to_string(value.as_string().size()) + ":" + value.as_string() + ";";
        return true;
    }
    if (!value.is_table())
        return false;
    const auto& table = value.as_table();
    std::vector<std::size_t> order(table.keys.size());
    for (std::size_t index = 0; index < order.size(); ++index)
        order[index] = index;
    std::sort(order.begin(), order.end(), [&table](std::size_t left, std::size_t right) {
        const auto& left_key = table.keys[left];
        const auto& right_key = table.keys[right];
        if (left_key.index() != right_key.index())
            return left_key.index() < right_key.index();
        if (std::holds_alternative<std::string>(left_key))
            return std::get<std::string>(left_key) < std::get<std::string>(right_key);
        return std::get<std::int64_t>(left_key) < std::get<std::int64_t>(right_key);
    });
    output += "t{";
    for (const std::size_t index : order) {
        const auto& key = table.keys[index];
        if (std::holds_alternative<std::string>(key))
            output += "s" + std::to_string(std::get<std::string>(key).size()) + ":" +
                      std::get<std::string>(key) + "=";
        else
            output += "i" + std::to_string(std::get<std::int64_t>(key)) + "=";
        if (!append_canonical_selector(output, table.values[index], depth + 1U))
            return false;
    }
    output += "}";
    return true;
}

} // namespace

Result<std::string> encode_selector(const std::string& family, const InputValue& selector_value) {
    const InputValue& selector = selector_value;
    std::string selector_key;
    if (!selector.as_table().keys.empty()) {
        if (selector_exact_fields(selector, {"matrixMemberId", "index"})) {
            const auto* matrix_member = selector_field(selector, "matrixMemberId");
            const auto* index = selector_field(selector, "index");
            if (matrix_member == nullptr || index == nullptr || !matrix_member->is_number() ||
                !index->is_number())
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "field-cell selector must contain integer IDs"});
            const double matrix_value = matrix_member->as_number();
            const double cell_value = index->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (matrix_value < 0 || matrix_value > max_u32 ||
                std::trunc(matrix_value) != matrix_value || cell_value < 0 ||
                cell_value > max_u32 || std::trunc(cell_value) != cell_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "field-cell selector IDs are out of range"});
            selector_key = "cell:" + std::to_string(static_cast<std::uint32_t>(matrix_value)) +
                           ":" + std::to_string(static_cast<std::uint32_t>(cell_value));
        } else if (selector_exact_fields(selector, {"mapId"})) {
            const auto* map_id = selector_field(selector, "mapId");
            if (map_id == nullptr || !map_id->is_number())
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "map selector must contain an integer ID"});
            const double map_value = map_id->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (map_value < 0 || map_value > max_u32 || std::trunc(map_value) != map_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "map selector ID is out of range"});
            selector_key = "map:" + std::to_string(static_cast<std::uint32_t>(map_value));
        } else if (selector_exact_fields(selector, {"bankId"})) {
            const auto* bank_id = selector_field(selector, "bankId");
            if (bank_id == nullptr || !bank_id->is_number())
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "message-bank selector must contain an integer ID"});
            const double bank_value = bank_id->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (bank_value < 0 || bank_value > max_u32 || std::trunc(bank_value) != bank_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "message-bank selector ID is out of range"});
            const std::string_view prefix =
                family == "audio-bank" ? "audio-bank:" : "message-bank:";
            selector_key =
                std::string(prefix) + std::to_string(static_cast<std::uint32_t>(bank_value));
        } else if ((family == "mon-icon-visual" || family == "pokewalker.icon-fingerprint") &&
                   selector_exact_fields(selector, {"naix", "palette"})) {
            const auto* naix = selector_field(selector, "naix");
            const auto* palette = selector_field(selector, "palette");
            if (naix == nullptr || palette == nullptr || !naix->is_number() ||
                !palette->is_number())
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "mon icon-visual selector must contain integer IDs"});
            const double naix_value = naix->as_number();
            const double palette_value = palette->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (naix_value < 0 || naix_value > max_u32 || std::trunc(naix_value) != naix_value ||
                palette_value < 0 || palette_value > max_u32 ||
                std::trunc(palette_value) != palette_value)
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "mon icon-visual selector IDs are out of range"});
            selector_key = std::string(family) + ":" +
                           std::to_string(static_cast<std::uint32_t>(naix_value)) + ":" +
                           std::to_string(static_cast<std::uint32_t>(palette_value));
        } else if (family.starts_with("pokedex.spinda-") &&
                   selector_exact_fields(selector,
                                         {"archiveId", "characterMemberId", "paletteMemberId"})) {
            const auto* archive_id = selector_field(selector, "archiveId");
            const auto* character_member = selector_field(selector, "characterMemberId");
            const auto* palette_member = selector_field(selector, "paletteMemberId");
            if (archive_id == nullptr || character_member == nullptr || palette_member == nullptr ||
                !archive_id->is_number() || !character_member->is_number() ||
                !palette_member->is_number())
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input,
                          "mon indexed-portrait selector must contain integer IDs"});
            const double archive_value = archive_id->as_number();
            const double character_value = character_member->as_number();
            const double palette_value = palette_member->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (archive_value < 0 || archive_value > max_u32 ||
                std::trunc(archive_value) != archive_value || character_value < 0 ||
                character_value > max_u32 || std::trunc(character_value) != character_value ||
                palette_value < 0 || palette_value > max_u32 ||
                std::trunc(palette_value) != palette_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input,
                          "mon indexed-portrait selector IDs are out of range"});
            selector_key = family + ":" +
                           std::to_string(static_cast<std::uint32_t>(archive_value)) + ":" +
                           std::to_string(static_cast<std::uint32_t>(character_value)) + ":" +
                           std::to_string(static_cast<std::uint32_t>(palette_value));
        } else if (family == "mon-portrait-visual" &&
                   selector_exact_fields(selector,
                                         {"archiveId", "characterMemberId", "paletteMemberId"})) {
            const auto* archive_id = selector_field(selector, "archiveId");
            const auto* character_member = selector_field(selector, "characterMemberId");
            const auto* palette_member = selector_field(selector, "paletteMemberId");
            if (archive_id == nullptr || character_member == nullptr || palette_member == nullptr ||
                !archive_id->is_number() || !character_member->is_number() ||
                !palette_member->is_number())
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input,
                          "mon portrait-visual selector must contain integer IDs"});
            const double archive_value = archive_id->as_number();
            const double character_value = character_member->as_number();
            const double palette_value = palette_member->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (archive_value < 0 || archive_value > max_u32 ||
                std::trunc(archive_value) != archive_value || character_value < 0 ||
                character_value > max_u32 || std::trunc(character_value) != character_value ||
                palette_value < 0 || palette_value > max_u32 ||
                std::trunc(palette_value) != palette_value)
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "mon portrait-visual selector IDs are out of range"});
            selector_key =
                "mon-portrait-visual:" + std::to_string(static_cast<std::uint32_t>(archive_value)) +
                ":" + std::to_string(static_cast<std::uint32_t>(character_value)) + ":" +
                std::to_string(static_cast<std::uint32_t>(palette_value));
        } else if ((family == "mon-icon-page" || family == "mon-portrait-page" ||
                    family == "mon-icon-page.pack" || family == "mon-portrait-page.pack") &&
                   selector_exact_fields(selector, {"pageId"})) {
            const auto* page_id = selector_field(selector, "pageId");
            if (page_id == nullptr || !page_id->is_number())
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "mon icon-page selector must contain an integer ID"});
            const double page_value = page_id->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (page_value < 0 || page_value > max_u32 || std::trunc(page_value) != page_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "mon icon-page selector ID is out of range"});
            selector_key =
                std::string(family) + ":" + std::to_string(static_cast<std::uint32_t>(page_value));
        } else if (family == "battle-trainer-picture" &&
                   selector_exact_fields(selector, {"side", "classKey"})) {
            const auto* side = selector_field(selector, "side");
            const auto* class_key = selector_field(selector, "classKey");
            if (side == nullptr || class_key == nullptr || !side->is_string() ||
                !class_key->is_string() ||
                (side->as_string() != "front" && side->as_string() != "back") ||
                class_key->as_string().empty() || class_key->as_string().size() > 64U ||
                class_key->as_string().front() < 'A' || class_key->as_string().front() > 'Z' ||
                !std::all_of(class_key->as_string().begin(), class_key->as_string().end(),
                             [](char character) {
                                 return (character >= 'A' && character <= 'Z') ||
                                        (character >= '0' && character <= '9') || character == '_';
                             }))
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "trainer picture selector is invalid"});
            selector_key =
                "battle-trainer-picture:" + side->as_string() + ":" + class_key->as_string();
        } else if (family == "battle-ball" && selector_exact_fields(selector, {"itemKey"})) {
            const auto* item_key = selector_field(selector, "itemKey");
            if (item_key == nullptr || !item_key->is_string() || item_key->as_string().empty() ||
                item_key->as_string().size() > 64U || item_key->as_string().front() < 'A' ||
                item_key->as_string().front() > 'Z' ||
                !std::all_of(item_key->as_string().begin(), item_key->as_string().end(),
                             [](char character) {
                                 return (character >= 'A' && character <= 'Z') ||
                                        (character >= '0' && character <= '9') || character == '_';
                             }))
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "ball selector is invalid"});
            selector_key = "battle-ball:" + item_key->as_string();
        } else if ((family == "battle-scene" || family == "battle-scene.program") &&
                   selector_exact_fields(selector, {"sceneKey"})) {
            const auto* scene_key = selector_field(selector, "sceneKey");
            if (scene_key == nullptr || !scene_key->is_string() || scene_key->as_string().empty() ||
                scene_key->as_string().size() > 128U ||
                scene_key->as_string().find(':') != std::string::npos ||
                scene_key->as_string().find('/') == std::string::npos)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "battle scene selector is invalid"});
            selector_key = std::string(family) + ":" + scene_key->as_string();
        } else if ((family == "battle-effect" || family == "battle-effect.program") &&
                   selector_exact_fields(selector, {"effectKey"})) {
            const auto* effect_key = selector_field(selector, "effectKey");
            if (effect_key == nullptr || !effect_key->is_string() ||
                effect_key->as_string().empty() || effect_key->as_string().size() > 128U ||
                effect_key->as_string().find('/') != std::string::npos ||
                effect_key->as_string().find(':') != std::string::npos)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "battle effect selector is invalid"});
            selector_key = std::string(family) + ":" + effect_key->as_string();
        } else if (family == "opening-scene" && selector_exact_fields(selector, {"sceneNumber"})) {
            const auto* scene_number = selector_field(selector, "sceneNumber");
            if (scene_number == nullptr || !scene_number->is_number())
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "opening scene selector must contain an integer ID"});
            const double scene_value = scene_number->as_number();
            if (scene_value < 1 || scene_value > 5 || std::trunc(scene_value) != scene_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "opening scene selector is out of range"});
            selector_key =
                "opening-scene:" + std::to_string(static_cast<std::uint32_t>(scene_value));
        } else if (family == "script-member" && selector_exact_fields(selector, {"memberId"})) {
            const auto* member_id = selector_field(selector, "memberId");
            if (member_id == nullptr || !member_id->is_number())
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "script-member selector must contain an integer ID"});
            const double member_value = member_id->as_number();
            constexpr double max_u32 =
                static_cast<double>(std::numeric_limits<std::uint32_t>::max());
            if (member_value < 0 || member_value > max_u32 ||
                std::trunc(member_value) != member_value)
                return Result<std::string>::failure(
                    Error{ErrorCode::invalid_input, "script-member selector ID is out of range"});
            selector_key =
                "script-member:" + std::to_string(static_cast<std::uint32_t>(member_value));
        } else {
            std::string canonical = "generic:";
            if (!append_canonical_selector(canonical, selector, 0U))
                return Result<std::string>::failure(Error{
                    ErrorCode::invalid_input, "job selector cannot be identified canonically"});
            selector_key = std::move(canonical);
        }
    }
    return Result<std::string>::success(std::move(selector_key));
}

namespace {

// Inverse of the bridge's generic canonical selector encoding
// (length-framed, typed: t{ s<len>:key=value... }, i<digits>;, s<len>:bytes;,
// b0;/b1;, d<bits>;). Selector shapes no operation-specific legacy key
// enumerates travel in this form, so committed facts round-trip exactly.
Result<InputValue> parse_framed_value(std::string_view text, std::size_t& pos, unsigned depth) {
    const auto failure = []() {
        return Result<InputValue>::failure(
            Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
    };
    if (depth > 16U || pos >= text.size())
        return failure();
    const char kind = text[pos++];
    if (kind == 'b') {
        if (pos + 1 >= text.size() || (text[pos] != '0' && text[pos] != '1') ||
            text[pos + 1] != ';')
            return failure();
        const bool value = text[pos] == '1';
        pos += 2;
        return Result<InputValue>::success(InputValue::boolean(value));
    }
    if (kind == 'i') {
        const std::size_t end = text.find(';', pos);
        if (end == std::string_view::npos)
            return failure();
        std::int64_t value = 0;
        const auto [last, error] = std::from_chars(text.data() + pos, text.data() + end, value);
        if (error != std::errc{} || last != text.data() + end)
            return failure();
        pos = end + 1;
        return InputValue::number(static_cast<double>(value));
    }
    if (kind == 'd') {
        const std::size_t end = text.find(';', pos);
        if (end == std::string_view::npos)
            return failure();
        std::uint64_t bits = 0;
        const auto [last, error] = std::from_chars(text.data() + pos, text.data() + end, bits);
        if (error != std::errc{} || last != text.data() + end)
            return failure();
        pos = end + 1;
        double value = 0;
        std::memcpy(&value, &bits, sizeof(value));
        return InputValue::number(value);
    }
    if (kind == 's') {
        const std::size_t colon = text.find(':', pos);
        if (colon == std::string_view::npos)
            return failure();
        std::size_t length = 0;
        const auto [last, error] = std::from_chars(text.data() + pos, text.data() + colon, length);
        if (error != std::errc{} || last != text.data() + colon ||
            length >= text.size() - colon - 1 || text[colon + 1 + length] != ';')
            return failure();
        std::string value(text.substr(colon + 1, length));
        pos = colon + 1 + length + 1;
        return Result<InputValue>::success(InputValue::string(std::move(value)));
    }
    if (kind == 't') {
        if (pos >= text.size() || text[pos++] != '{')
            return failure();
        std::vector<InputKey> keys;
        std::vector<InputValue> values;
        while (pos < text.size() && text[pos] != '}') {
            const char key_kind = text[pos++];
            InputKey key;
            if (key_kind == 's') {
                const std::size_t colon = text.find(':', pos);
                if (colon == std::string_view::npos)
                    return failure();
                std::size_t length = 0;
                const auto [last, error] =
                    std::from_chars(text.data() + pos, text.data() + colon, length);
                if (error != std::errc{} || last != text.data() + colon ||
                    length >= text.size() - colon - 1 || text[colon + 1 + length] != '=')
                    return failure();
                key = InputKey{std::string(text.substr(colon + 1, length))};
                pos = colon + 1 + length + 1;
            } else if (key_kind == 'i') {
                const std::size_t equal = text.find('=', pos);
                if (equal == std::string_view::npos)
                    return failure();
                std::int64_t int_key = 0;
                const auto [last, error] =
                    std::from_chars(text.data() + pos, text.data() + equal, int_key);
                if (error != std::errc{} || last != text.data() + equal)
                    return failure();
                key = InputKey{int_key};
                pos = equal + 1;
            } else {
                return failure();
            }
            auto value = parse_framed_value(text, pos, depth + 1U);
            if (!value)
                return failure();
            keys.push_back(std::move(key));
            values.push_back(std::move(value).value());
        }
        if (pos >= text.size() || text[pos++] != '}')
            return failure();
        return InputValue::table(std::move(keys), std::move(values));
    }
    return failure();
}

} // namespace

Result<InputValue> decode_selector(std::string_view canonical) {
    if (canonical.empty())
        return InputValue::table({}, {});
    if (canonical.starts_with("generic:t{")) {
        const std::string_view framed = canonical.substr(8);
        std::size_t pos = 0;
        auto value = parse_framed_value(framed, pos, 0U);
        if (!value || pos != framed.size())
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        return value;
    }
    const auto parse_u32 = [](std::string_view value, std::uint32_t& output) {
        const auto [end, error] =
            std::from_chars(value.data(), value.data() + value.size(), output);
        return error == std::errc{} && end == value.data() + value.size();
    };
    if (canonical.starts_with("map:")) {
        std::uint32_t map_id = 0;
        if (!parse_u32(canonical.substr(4), map_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto value = InputValue::number(map_id);
        if (!value)
            return Result<InputValue>::failure(value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(value).value());
        return InputValue::table({InputKey{std::string("mapId")}}, std::move(values));
    }
    if (canonical.starts_with("message-bank:")) {
        std::uint32_t bank_id = 0;
        if (!parse_u32(canonical.substr(13), bank_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto value = InputValue::number(bank_id);
        if (!value)
            return Result<InputValue>::failure(value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(value).value());
        return InputValue::table({InputKey{std::string("bankId")}}, std::move(values));
    }
    if (canonical.starts_with("audio-bank:")) {
        std::uint32_t bank_id = 0;
        if (!parse_u32(canonical.substr(11), bank_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto value = InputValue::number(bank_id);
        if (!value)
            return Result<InputValue>::failure(value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(value).value());
        return InputValue::table({InputKey{std::string("bankId")}}, std::move(values));
    }
    if (canonical.starts_with("pokewalker.icon-fingerprint:")) {
        const std::string_view rest = canonical.substr(28);
        const std::size_t separator = rest.find(':');
        std::uint32_t naix = 0;
        std::uint32_t palette = 0;
        if (separator == std::string_view::npos || !parse_u32(rest.substr(0, separator), naix) ||
            !parse_u32(rest.substr(separator + 1), palette))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto naix_value = InputValue::number(naix);
        auto palette_value = InputValue::number(palette);
        if (!naix_value)
            return Result<InputValue>::failure(naix_value.error());
        if (!palette_value)
            return Result<InputValue>::failure(palette_value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(naix_value).value());
        values.push_back(std::move(palette_value).value());
        return InputValue::table({InputKey{std::string("naix")}, InputKey{std::string("palette")}},
                                 std::move(values));
    }
    if (canonical.starts_with("mon-icon-visual:")) {
        const std::string_view rest = canonical.substr(16);
        const std::size_t separator = rest.find(':');
        std::uint32_t naix = 0;
        std::uint32_t palette = 0;
        if (separator == std::string_view::npos || !parse_u32(rest.substr(0, separator), naix) ||
            !parse_u32(rest.substr(separator + 1), palette))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto naix_value = InputValue::number(naix);
        auto palette_value = InputValue::number(palette);
        if (!naix_value)
            return Result<InputValue>::failure(naix_value.error());
        if (!palette_value)
            return Result<InputValue>::failure(palette_value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(naix_value).value());
        values.push_back(std::move(palette_value).value());
        return InputValue::table({InputKey{std::string("naix")}, InputKey{std::string("palette")}},
                                 std::move(values));
    }
    if (canonical.starts_with("pokedex.spinda-")) {
        const std::size_t family_end = canonical.find(':');
        if (family_end == std::string_view::npos)
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        const std::string_view rest = canonical.substr(family_end + 1);
        const std::size_t first = rest.find(':');
        const std::size_t second =
            first == std::string_view::npos ? first : rest.find(':', first + 1);
        std::uint32_t archive_id = 0;
        std::uint32_t character_member_id = 0;
        std::uint32_t palette_member_id = 0;
        if (first == std::string_view::npos || second == std::string_view::npos ||
            rest.find(':', second + 1) != std::string_view::npos ||
            !parse_u32(rest.substr(0, first), archive_id) ||
            !parse_u32(rest.substr(first + 1, second - first - 1), character_member_id) ||
            !parse_u32(rest.substr(second + 1), palette_member_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto archive_value = InputValue::number(archive_id);
        auto character_value = InputValue::number(character_member_id);
        auto palette_value = InputValue::number(palette_member_id);
        if (!archive_value)
            return Result<InputValue>::failure(archive_value.error());
        if (!character_value)
            return Result<InputValue>::failure(character_value.error());
        if (!palette_value)
            return Result<InputValue>::failure(palette_value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(archive_value).value());
        values.push_back(std::move(character_value).value());
        values.push_back(std::move(palette_value).value());
        return InputValue::table({InputKey{std::string("archiveId")},
                                  InputKey{std::string("characterMemberId")},
                                  InputKey{std::string("paletteMemberId")}},
                                 std::move(values));
    }
    if (canonical.starts_with("mon-portrait-visual:")) {
        const std::string_view rest = canonical.substr(20);
        const std::size_t first = rest.find(':');
        const std::size_t second =
            first == std::string_view::npos ? first : rest.find(':', first + 1);
        std::uint32_t archive_id = 0;
        std::uint32_t character_member_id = 0;
        std::uint32_t palette_member_id = 0;
        if (first == std::string_view::npos || second == std::string_view::npos ||
            !parse_u32(rest.substr(0, first), archive_id) ||
            !parse_u32(rest.substr(first + 1, second - first - 1), character_member_id) ||
            !parse_u32(rest.substr(second + 1), palette_member_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto archive_value = InputValue::number(archive_id);
        auto character_value = InputValue::number(character_member_id);
        auto palette_value = InputValue::number(palette_member_id);
        if (!archive_value)
            return Result<InputValue>::failure(archive_value.error());
        if (!character_value)
            return Result<InputValue>::failure(character_value.error());
        if (!palette_value)
            return Result<InputValue>::failure(palette_value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(archive_value).value());
        values.push_back(std::move(character_value).value());
        values.push_back(std::move(palette_value).value());
        return InputValue::table({InputKey{std::string("archiveId")},
                                  InputKey{std::string("characterMemberId")},
                                  InputKey{std::string("paletteMemberId")}},
                                 std::move(values));
    }
    if (canonical.starts_with("mon-icon-page:") || canonical.starts_with("mon-portrait-page:") ||
        canonical.starts_with("mon-icon-page.pack:") ||
        canonical.starts_with("mon-portrait-page.pack:")) {
        const std::size_t colon = canonical.rfind(':');
        const std::size_t prefix_size = colon == std::string_view::npos ? 0U : colon + 1U;
        std::uint32_t page_id = 0;
        if (!parse_u32(canonical.substr(prefix_size), page_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto value = InputValue::number(page_id);
        if (!value)
            return Result<InputValue>::failure(value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(value).value());
        return InputValue::table({InputKey{std::string("pageId")}}, std::move(values));
    }
    if (canonical.starts_with("battle-ball:")) {
        const std::string_view item_key = canonical.substr(12);
        const auto valid_key = [](std::string_view key) {
            if (key.empty() || key.size() > 64U || key.front() < 'A' || key.front() > 'Z')
                return false;
            return std::all_of(key.begin(), key.end(), [](char character) {
                return (character >= 'A' && character <= 'Z') ||
                       (character >= '0' && character <= '9') || character == '_';
            });
        };
        if (!valid_key(item_key))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        std::vector<InputValue> values;
        values.push_back(InputValue::string(std::string(item_key)));
        return InputValue::table({InputKey{std::string("itemKey")}}, std::move(values));
    }
    if (canonical.starts_with("battle-scene.program:") || canonical.starts_with("battle-scene:")) {
        const std::string_view key = canonical.substr(canonical.find(':') + 1U);
        const std::size_t first = key.find('/');
        const std::size_t second =
            first == std::string_view::npos ? first : key.find('/', first + 1U);
        if (first == std::string_view::npos || first == 0U || second == std::string_view::npos ||
            second == first + 1U || second + 1U >= key.size() ||
            key.find('/', second + 1U) != std::string_view::npos || key.size() > 128U ||
            key.find(':') != std::string_view::npos)
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        std::vector<InputValue> values;
        values.push_back(InputValue::string(std::string(key)));
        return InputValue::table({InputKey{std::string("sceneKey")}}, std::move(values));
    }
    if (canonical.starts_with("battle-effect.program:") ||
        canonical.starts_with("battle-effect:")) {
        const std::string_view key = canonical.substr(canonical.find(':') + 1U);
        if (key.empty() || key.size() > 128U || key.find('/') != std::string_view::npos ||
            key.find(':') != std::string_view::npos)
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        std::vector<InputValue> values;
        values.push_back(InputValue::string(std::string(key)));
        return InputValue::table({InputKey{std::string("effectKey")}}, std::move(values));
    }
    if (canonical.starts_with("opening-scene:")) {
        std::uint32_t scene_number = 0;
        if (!parse_u32(canonical.substr(14), scene_number) || scene_number < 1U ||
            scene_number > 5U)
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto value = InputValue::number(scene_number);
        if (!value)
            return Result<InputValue>::failure(value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(value).value());
        return InputValue::table({InputKey{std::string("sceneNumber")}}, std::move(values));
    }
    if (canonical.starts_with("battle-trainer-picture:")) {
        const std::string_view rest = canonical.substr(23);
        const std::size_t separator = rest.find(':');
        if (separator == std::string_view::npos ||
            rest.find(':', separator + 1) != std::string_view::npos)
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        const std::string_view side = rest.substr(0, separator);
        const std::string_view class_key = rest.substr(separator + 1);
        const auto valid_key = [](std::string_view key) {
            if (key.empty() || key.size() > 64U || key.front() < 'A' || key.front() > 'Z')
                return false;
            return std::all_of(key.begin(), key.end(), [](char character) {
                return (character >= 'A' && character <= 'Z') ||
                       (character >= '0' && character <= '9') || character == '_';
            });
        };
        if ((side != "front" && side != "back") || !valid_key(class_key))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        std::vector<InputValue> values;
        values.push_back(InputValue::string(std::string(side)));
        values.push_back(InputValue::string(std::string(class_key)));
        return InputValue::table({InputKey{std::string("side")}, InputKey{std::string("classKey")}},
                                 std::move(values));
    }
    if (canonical.starts_with("script-member:")) {
        std::uint32_t member_id = 0;
        if (!parse_u32(canonical.substr(14), member_id))
            return Result<InputValue>::failure(
                Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
        auto value = InputValue::number(member_id);
        if (!value)
            return Result<InputValue>::failure(value.error());
        std::vector<InputValue> values;
        values.push_back(std::move(value).value());
        return InputValue::table({InputKey{std::string("memberId")}}, std::move(values));
    }
    if (!canonical.starts_with("cell:"))
        return Result<InputValue>::failure(
            Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
    const std::string_view parts = canonical.substr(5);
    const std::size_t separator = parts.find(':');
    if (separator == std::string_view::npos ||
        parts.find(':', separator + 1) != std::string_view::npos)
        return Result<InputValue>::failure(
            Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
    std::uint32_t matrix_member_id = 0;
    std::uint32_t index = 0;
    if (!parse_u32(parts.substr(0, separator), matrix_member_id) ||
        !parse_u32(parts.substr(separator + 1), index))
        return Result<InputValue>::failure(
            Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
    auto matrix_value = InputValue::number(matrix_member_id);
    auto index_value = InputValue::number(index);
    if (!matrix_value || !index_value)
        return Result<InputValue>::failure(
            Error{ErrorCode::invalid_input, "job selector is invalid"});
    std::vector<InputValue> values;
    values.push_back(std::move(matrix_value).value());
    values.push_back(std::move(index_value).value());
    return InputValue::table(
        {InputKey{std::string("matrixMemberId")}, InputKey{std::string("index")}},
        std::move(values));
}

} // namespace portemon::runtime::producer
