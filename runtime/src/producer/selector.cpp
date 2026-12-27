// Job-selector encode/decode: the single owner of every persisted
// selector prefix. See selector.hpp; do not fork encodings elsewhere.
#include "runtime/src/producer/selector.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <cmath>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <optional>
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

// One validator per key kind, shared by the encoder and decoder so
// the two directions cannot drift (BRIDGE-3). Prefixes themselves
// are persisted snapshot identity and stay byte-identical.
bool valid_scene_key(std::string_view key) noexcept {
    if (key.empty() || key.size() > 128U || key.find(':') != std::string_view::npos)
        return false;
    const std::size_t first = key.find('/');
    if (first == std::string_view::npos || first == 0U)
        return false;
    const std::size_t second = key.find('/', first + 1U);
    if (second == std::string_view::npos || second == first + 1U || second + 1U >= key.size())
        return false;
    return key.find('/', second + 1U) == std::string_view::npos;
}

bool valid_upper_key(std::string_view key) noexcept {
    if (key.empty() || key.size() > 64U || key.front() < 'A' || key.front() > 'Z')
        return false;
    return std::all_of(key.begin(), key.end(), [](char character) {
        return (character >= 'A' && character <= 'Z') || (character >= '0' && character <= '9') ||
               character == '_';
    });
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

namespace {

Result<std::monostate> selector_ids(const InputValue& selector,
                                    std::initializer_list<std::string_view> fields,
                                    std::vector<std::uint32_t>& outputs,
                                    const char* integer_message, const char* range_message) {
    const double max_u32 = static_cast<double>(std::numeric_limits<std::uint32_t>::max());
    outputs.clear();
    for (const std::string_view field_name : fields) {
        const auto* item = selector_field(selector, field_name);
        if (item == nullptr || !item->is_number())
            return Result<std::monostate>::failure(
                Error{ErrorCode::invalid_input, integer_message});
        const double number = item->as_number();
        if (number < 0 || number > max_u32 || std::trunc(number) != number)
            return Result<std::monostate>::failure(Error{ErrorCode::invalid_input, range_message});
        outputs.push_back(static_cast<std::uint32_t>(number));
    }
    return Result<std::monostate>::success();
}

std::string join_u32_selector(std::string_view prefix, const std::vector<std::uint32_t>& ids) {
    std::string key(prefix);
    for (const std::uint32_t id : ids) {
        if (!key.empty() && key.back() != ':')
            key += ':';
        key += std::to_string(id);
    }
    return key;
}

using SelectorEncoder = std::optional<Result<std::string>>;

SelectorEncoder encode_numeric_selector(const InputValue& selector,
                                        std::initializer_list<std::string_view> fields,
                                        std::string_view prefix, const char* integer_message,
                                        const char* range_message) {
    if (!selector_exact_fields(selector, fields))
        return std::nullopt;
    std::vector<std::uint32_t> ids;
    if (auto read = selector_ids(selector, fields, ids, integer_message, range_message); !read)
        return Result<std::string>::failure(read.error());
    return Result<std::string>::success(join_u32_selector(prefix, ids));
}

SelectorEncoder encode_bank_selector(const std::string& family, const InputValue& selector) {
    const std::string_view prefix = family == "audio-bank" ? "audio-bank:" : "message-bank:";
    return encode_numeric_selector(selector, {"bankId"}, prefix,
                                   "message-bank selector must contain an integer ID",
                                   "message-bank selector ID is out of range");
}

SelectorEncoder encode_mon_icon_selector(const std::string& family, const InputValue& selector) {
    if (family != "mon-icon-visual" && family != "pokewalker.icon-fingerprint")
        return std::nullopt;
    return encode_numeric_selector(selector, {"naix", "palette"}, family + ":",
                                   "mon icon-visual selector must contain integer IDs",
                                   "mon icon-visual selector IDs are out of range");
}

SelectorEncoder encode_indexed_portrait_selector(const std::string& family,
                                                 const InputValue& selector) {
    if (!family.starts_with("pokedex.spinda-"))
        return std::nullopt;
    return encode_numeric_selector(selector, {"archiveId", "characterMemberId", "paletteMemberId"},
                                   family + ":",
                                   "mon indexed-portrait selector must contain integer IDs",
                                   "mon indexed-portrait selector IDs are out of range");
}

SelectorEncoder encode_portrait_visual_selector(const std::string& family,
                                                const InputValue& selector) {
    if (family != "mon-portrait-visual")
        return std::nullopt;
    return encode_numeric_selector(
        selector, {"archiveId", "characterMemberId", "paletteMemberId"},
        "mon-portrait-visual:", "mon portrait-visual selector must contain integer IDs",
        "mon portrait-visual selector IDs are out of range");
}

SelectorEncoder encode_page_selector(const std::string& family, const InputValue& selector) {
    if (family != "mon-icon-page" && family != "mon-portrait-page" &&
        family != "mon-icon-page.pack" && family != "mon-portrait-page.pack")
        return std::nullopt;
    return encode_numeric_selector(selector, {"pageId"}, family + ":",
                                   "mon icon-page selector must contain an integer ID",
                                   "mon icon-page selector ID is out of range");
}

SelectorEncoder encode_trainer_picture_selector(const InputValue& selector) {
    if (!selector_exact_fields(selector, {"side", "classKey"}))
        return std::nullopt;
    const auto* side = selector_field(selector, "side");
    const auto* class_key = selector_field(selector, "classKey");
    if (side == nullptr || class_key == nullptr || !side->is_string() || !class_key->is_string() ||
        (side->as_string() != "front" && side->as_string() != "back") ||
        !valid_upper_key(class_key->as_string()))
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "trainer picture selector is invalid"});
    return Result<std::string>::success("battle-trainer-picture:" + side->as_string() + ":" +
                                        class_key->as_string());
}

SelectorEncoder encode_ball_selector(const InputValue& selector) {
    if (!selector_exact_fields(selector, {"itemKey"}))
        return std::nullopt;
    const auto* item_key = selector_field(selector, "itemKey");
    if (item_key == nullptr || !item_key->is_string() || !valid_upper_key(item_key->as_string()))
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "ball selector is invalid"});
    return Result<std::string>::success("battle-ball:" + item_key->as_string());
}

SelectorEncoder encode_scene_selector(const std::string& family, const InputValue& selector) {
    if (family != "battle-scene" && family != "battle-scene.program")
        return std::nullopt;
    if (!selector_exact_fields(selector, {"sceneKey"}))
        return std::nullopt;
    const auto* scene_key = selector_field(selector, "sceneKey");
    if (scene_key == nullptr || !scene_key->is_string() || !valid_scene_key(scene_key->as_string()))
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "battle scene selector is invalid"});
    return Result<std::string>::success(std::string(family) + ":" + scene_key->as_string());
}

SelectorEncoder encode_effect_selector(const std::string& family, const InputValue& selector) {
    if (family != "battle-effect" && family != "battle-effect.program")
        return std::nullopt;
    if (!selector_exact_fields(selector, {"effectKey"}))
        return std::nullopt;
    const auto* effect_key = selector_field(selector, "effectKey");
    if (effect_key == nullptr || !effect_key->is_string() || effect_key->as_string().empty() ||
        effect_key->as_string().size() > 128U ||
        effect_key->as_string().find('/') != std::string::npos ||
        effect_key->as_string().find(':') != std::string::npos)
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "battle effect selector is invalid"});
    return Result<std::string>::success(std::string(family) + ":" + effect_key->as_string());
}

SelectorEncoder encode_opening_scene_selector(const std::string& family,
                                              const InputValue& selector) {
    if (family != "opening-scene")
        return std::nullopt;
    if (!selector_exact_fields(selector, {"sceneNumber"}))
        return std::nullopt;
    const auto* scene_number = selector_field(selector, "sceneNumber");
    if (scene_number == nullptr || !scene_number->is_number())
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "opening scene selector must contain an integer ID"});
    const double scene_value = scene_number->as_number();
    if (scene_value < 1 || scene_value > 5 || std::trunc(scene_value) != scene_value)
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "opening scene selector is out of range"});
    return Result<std::string>::success(
        join_u32_selector("opening-scene", {static_cast<std::uint32_t>(scene_value)}));
}

} // namespace

Result<std::string> encode_selector(const std::string& family, const InputValue& selector_value) {
    const InputValue& selector = selector_value;
    if (selector.as_table().keys.empty())
        return Result<std::string>::success(std::string{});
    // Legacy prefixed encodings are persisted snapshot identity; each
    // helper claims only its exact field shape (and family, where the
    // original dispatch had one), in the original dispatch order.
    if (auto encoded = encode_numeric_selector(selector, {"matrixMemberId", "index"}, "cell:",
                                               "field-cell selector must contain integer IDs",
                                               "field-cell selector IDs are out of range"))
        return *encoded;
    if (auto encoded = encode_numeric_selector(selector, {"mapId"},
                                               "map:", "map selector must contain an integer ID",
                                               "map selector ID is out of range"))
        return *encoded;
    if (auto encoded = encode_bank_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_mon_icon_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_indexed_portrait_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_portrait_visual_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_page_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_trainer_picture_selector(selector))
        return *encoded;
    if (auto encoded = encode_ball_selector(selector))
        return *encoded;
    if (auto encoded = encode_scene_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_effect_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_opening_scene_selector(family, selector))
        return *encoded;
    if (auto encoded = encode_numeric_selector(selector, {"memberId"}, "script-member:",
                                               "script-member selector must contain an integer ID",
                                               "script-member selector ID is out of range"))
        return *encoded;
    std::string canonical = "generic:";
    if (!append_canonical_selector(canonical, selector, 0U))
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "job selector cannot be identified canonically"});
    return Result<std::string>::success(std::move(canonical));
}

namespace {

// Inverse of the bridge's generic canonical selector encoding
// (length-framed, typed: t{ s<len>:key=value... }, i<digits>;, s<len>:bytes;,
// b0;/b1;, d<bits>;). Selector shapes no operation-specific legacy key
// enumerates travel in this form, so committed facts round-trip exactly.
Result<InputValue> framed_failure() {
    return Result<InputValue>::failure(
        Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
}

template <typename T>
bool parse_framed_integral(std::string_view text, std::size_t& pos, T& output) {
    const std::size_t end = text.find(';', pos);
    if (end == std::string_view::npos)
        return false;
    const auto [last, error] = std::from_chars(text.data() + pos, text.data() + end, output);
    if (error != std::errc{} || last != text.data() + end)
        return false;
    pos = end + 1;
    return true;
}

// Length-prefixed content: digits up to `separator`, then exactly
// `length` bytes followed by `terminator`. Advances pos past the
// terminator on success.
bool parse_framed_content(std::string_view text, std::size_t& pos, char separator, char terminator,
                          std::string_view& content) {
    const std::size_t mark = text.find(separator, pos);
    if (mark == std::string_view::npos)
        return false;
    std::size_t length = 0;
    const auto [last, error] = std::from_chars(text.data() + pos, text.data() + mark, length);
    if (error != std::errc{} || last != text.data() + mark || length >= text.size() - mark - 1 ||
        text[mark + 1 + length] != terminator)
        return false;
    content = text.substr(mark + 1, length);
    pos = mark + 1 + length + 1;
    return true;
}

Result<InputValue> parse_framed_table(std::string_view text, std::size_t& pos, unsigned depth);

Result<InputValue> parse_framed_value(std::string_view text, std::size_t& pos, unsigned depth) {
    if (depth > 16U || pos >= text.size())
        return framed_failure();
    const char kind = text[pos++];
    if (kind == 'b') {
        if (pos + 1 >= text.size() || (text[pos] != '0' && text[pos] != '1') ||
            text[pos + 1] != ';')
            return framed_failure();
        const bool value = text[pos] == '1';
        pos += 2;
        return Result<InputValue>::success(InputValue::boolean(value));
    }
    if (kind == 'i') {
        std::int64_t value = 0;
        if (!parse_framed_integral(text, pos, value))
            return framed_failure();
        return InputValue::number(static_cast<double>(value));
    }
    if (kind == 'd') {
        std::uint64_t bits = 0;
        if (!parse_framed_integral(text, pos, bits))
            return framed_failure();
        double value = 0;
        std::memcpy(&value, &bits, sizeof(value));
        return InputValue::number(value);
    }
    if (kind == 's') {
        std::string_view content;
        if (!parse_framed_content(text, pos, ':', ';', content))
            return framed_failure();
        return Result<InputValue>::success(InputValue::string(std::string(content)));
    }
    if (kind == 't')
        return parse_framed_table(text, pos, depth);
    return framed_failure();
}

Result<InputValue> parse_framed_table(std::string_view text, std::size_t& pos, unsigned depth) {
    if (pos >= text.size() || text[pos++] != '{')
        return framed_failure();
    std::vector<InputKey> keys;
    std::vector<InputValue> values;
    while (pos < text.size() && text[pos] != '}') {
        const char key_kind = text[pos++];
        InputKey key;
        if (key_kind == 's') {
            std::string_view content;
            if (!parse_framed_content(text, pos, ':', '=', content))
                return framed_failure();
            key = InputKey{std::string(content)};
        } else if (key_kind == 'i') {
            const std::size_t equal = text.find('=', pos);
            if (equal == std::string_view::npos)
                return framed_failure();
            std::int64_t int_key = 0;
            const auto [last, error] =
                std::from_chars(text.data() + pos, text.data() + equal, int_key);
            if (error != std::errc{} || last != text.data() + equal)
                return framed_failure();
            key = InputKey{int_key};
            pos = equal + 1;
        } else {
            return framed_failure();
        }
        auto value = parse_framed_value(text, pos, depth + 1U);
        if (!value)
            return framed_failure();
        keys.push_back(std::move(key));
        values.push_back(std::move(value).value());
    }
    if (pos >= text.size() || text[pos++] != '}')
        return framed_failure();
    for (std::size_t index = 0; index < keys.size(); ++index)
        for (std::size_t other = index + 1U; other < keys.size(); ++other)
            if (keys[index] == keys[other])
                return framed_failure();
    return InputValue::table(std::move(keys), std::move(values));
}

bool parse_u32_text(std::string_view value, std::uint32_t& output) {
    const auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), output);
    return error == std::errc{} && end == value.data() + value.size();
}

std::vector<std::string_view> split_selector_parts(std::string_view text) {
    std::vector<std::string_view> parts;
    std::size_t start = 0;
    while (true) {
        const std::size_t colon = text.find(':', start);
        if (colon == std::string_view::npos) {
            parts.push_back(text.substr(start));
            return parts;
        }
        parts.push_back(text.substr(start, colon - start));
        start = colon + 1;
    }
}

Result<InputValue> u32_selector_table(std::initializer_list<std::string_view> fields,
                                      const std::vector<std::uint32_t>& ids) {
    std::vector<InputValue> values;
    values.reserve(ids.size());
    for (const std::uint32_t id : ids) {
        auto value = InputValue::number(id);
        if (!value)
            return Result<InputValue>::failure(value.error());
        values.push_back(std::move(value).value());
    }
    std::vector<InputKey> keys;
    keys.reserve(fields.size());
    for (const std::string_view field_name : fields)
        keys.emplace_back(std::string(field_name));
    return InputValue::table(std::move(keys), std::move(values));
}

Result<InputValue> string_selector_table(std::initializer_list<std::string_view> fields,
                                         const std::vector<std::string_view>& texts) {
    std::vector<InputKey> keys;
    keys.reserve(fields.size());
    for (const std::string_view field_name : fields)
        keys.emplace_back(std::string(field_name));
    std::vector<InputValue> values;
    values.reserve(texts.size());
    for (const std::string_view text : texts)
        values.push_back(InputValue::string(std::string(text)));
    return InputValue::table(std::move(keys), std::move(values));
}

using SelectorDecoder = std::optional<Result<InputValue>>;

SelectorDecoder decode_u32_parts(std::string_view rest,
                                 std::initializer_list<std::string_view> fields) {
    const std::vector<std::string_view> parts = split_selector_parts(rest);
    if (parts.size() != fields.size())
        return SelectorDecoder{framed_failure()};
    std::vector<std::uint32_t> ids;
    ids.reserve(parts.size());
    for (const std::string_view part : parts) {
        std::uint32_t id = 0;
        if (!parse_u32_text(part, id))
            return SelectorDecoder{framed_failure()};
        ids.push_back(id);
    }
    return SelectorDecoder{u32_selector_table(fields, ids)};
}

SelectorDecoder decode_prefixed_u32(std::string_view canonical, std::string_view prefix,
                                    std::initializer_list<std::string_view> fields) {
    if (!canonical.starts_with(prefix))
        return std::nullopt;
    return decode_u32_parts(canonical.substr(prefix.size()), fields);
}

SelectorDecoder decode_ball_selector(std::string_view canonical) {
    constexpr std::string_view prefix = "battle-ball:";
    if (!canonical.starts_with(prefix))
        return std::nullopt;
    const std::string_view item_key = canonical.substr(prefix.size());
    if (!valid_upper_key(item_key))
        return SelectorDecoder{framed_failure()};
    return SelectorDecoder{string_selector_table({"itemKey"}, {item_key})};
}

SelectorDecoder decode_opening_scene_selector(std::string_view canonical) {
    constexpr std::string_view prefix = "opening-scene:";
    if (!canonical.starts_with(prefix))
        return std::nullopt;
    std::uint32_t scene_number = 0;
    if (!parse_u32_text(canonical.substr(prefix.size()), scene_number) || scene_number < 1U ||
        scene_number > 5U)
        return SelectorDecoder{framed_failure()};
    return SelectorDecoder{u32_selector_table({"sceneNumber"}, {scene_number})};
}

SelectorDecoder decode_scene_key_selector(std::string_view canonical, std::string_view field,
                                          bool scene) {
    const std::string_view first = scene ? "battle-scene" : "battle-effect";
    if (!canonical.starts_with(std::string(first) + ":") &&
        !canonical.starts_with(std::string(first) + ".program:"))
        return std::nullopt;
    const std::string_view key = canonical.substr(canonical.find(':') + 1U);
    const bool valid =
        scene ? valid_scene_key(key)
              : (!key.empty() && key.size() <= 128U && key.find('/') == std::string_view::npos &&
                 key.find(':') == std::string_view::npos);
    if (!valid)
        return SelectorDecoder{framed_failure()};
    return SelectorDecoder{string_selector_table({field}, {key})};
}

SelectorDecoder decode_indexed_portrait_selector(std::string_view canonical) {
    if (!canonical.starts_with("pokedex.spinda-"))
        return std::nullopt;
    const std::size_t family_end = canonical.find(':');
    if (family_end == std::string_view::npos)
        return SelectorDecoder{framed_failure()};
    return decode_u32_parts(canonical.substr(family_end + 1),
                            {"archiveId", "characterMemberId", "paletteMemberId"});
}

SelectorDecoder decode_page_selector(std::string_view canonical) {
    static constexpr std::array<std::string_view, 4> prefixes{
        "mon-icon-page:", "mon-portrait-page:", "mon-icon-page.pack:", "mon-portrait-page.pack:"};
    bool claimed = false;
    for (const std::string_view prefix : prefixes)
        claimed = claimed || canonical.starts_with(prefix);
    if (!claimed)
        return std::nullopt;
    const std::size_t colon = canonical.rfind(':');
    const std::size_t prefix_size = colon == std::string_view::npos ? 0U : colon + 1U;
    return decode_u32_parts(canonical.substr(prefix_size), {"pageId"});
}

SelectorDecoder decode_trainer_picture_selector(std::string_view canonical) {
    constexpr std::string_view prefix = "battle-trainer-picture:";
    if (!canonical.starts_with(prefix))
        return std::nullopt;
    const std::vector<std::string_view> parts =
        split_selector_parts(canonical.substr(prefix.size()));
    if (parts.size() != 2U || (parts[0] != "front" && parts[0] != "back") ||
        !valid_upper_key(parts[1]))
        return SelectorDecoder{framed_failure()};
    return SelectorDecoder{string_selector_table({"side", "classKey"}, parts)};
}

Result<InputValue> decode_selector_unchecked(std::string_view canonical) {
    if (canonical.empty())
        return InputValue::table({}, {});
    if (canonical.starts_with("generic:t{")) {
        const std::string_view framed = canonical.substr(8);
        std::size_t pos = 0;
        auto value = parse_framed_value(framed, pos, 0U);
        if (!value || pos != framed.size())
            return framed_failure();
        return value;
    }
    if (auto decoded = decode_prefixed_u32(canonical, "map:", {"mapId"}))
        return std::move(*decoded);
    if (auto decoded = decode_prefixed_u32(canonical, "message-bank:", {"bankId"}))
        return std::move(*decoded);
    if (auto decoded = decode_prefixed_u32(canonical, "audio-bank:", {"bankId"}))
        return std::move(*decoded);
    if (auto decoded =
            decode_prefixed_u32(canonical, "pokewalker.icon-fingerprint:", {"naix", "palette"}))
        return std::move(*decoded);
    if (auto decoded = decode_prefixed_u32(canonical, "mon-icon-visual:", {"naix", "palette"}))
        return std::move(*decoded);
    if (auto decoded = decode_indexed_portrait_selector(canonical))
        return std::move(*decoded);
    if (auto decoded = decode_prefixed_u32(canonical, "mon-portrait-visual:",
                                           {"archiveId", "characterMemberId", "paletteMemberId"}))
        return std::move(*decoded);
    if (auto decoded = decode_page_selector(canonical))
        return std::move(*decoded);
    if (auto decoded = decode_ball_selector(canonical))
        return std::move(*decoded);
    if (auto decoded = decode_scene_key_selector(canonical, "sceneKey", true))
        return std::move(*decoded);
    if (auto decoded = decode_scene_key_selector(canonical, "effectKey", false))
        return std::move(*decoded);
    if (auto decoded = decode_opening_scene_selector(canonical))
        return std::move(*decoded);
    if (auto decoded = decode_trainer_picture_selector(canonical))
        return std::move(*decoded);
    if (auto decoded = decode_prefixed_u32(canonical, "script-member:", {"memberId"}))
        return std::move(*decoded);
    if (auto decoded = decode_prefixed_u32(canonical, "cell:", {"matrixMemberId", "index"}))
        return std::move(*decoded);
    return framed_failure();
}

} // namespace

Result<InputValue> decode_selector(std::string_view canonical) {
    auto decoded = decode_selector_unchecked(canonical);
    if (!decoded)
        return decoded;
    // Canonical text only: re-encoding the decoded selector must
    // reproduce the input byte for byte. The family is the legacy
    // prefix itself (or "generic"), which the encoder accepts.
    const std::string_view family = canonical.substr(0U, canonical.find(':'));
    auto encoded = encode_selector(std::string(family), decoded.value());
    if (!encoded || encoded.value() != canonical)
        return Result<InputValue>::failure(
            Error{ErrorCode::invalid_input, "job selector identity is not canonical"});
    return decoded;
}

} // namespace portemon::runtime::producer
