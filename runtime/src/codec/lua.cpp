// Deterministic, loadable Lua source emission for immutable literal values.
#include "runtime/src/codec/lua.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <new>
#include <string_view>
#include <type_traits>

namespace portemon::runtime::codec {
namespace {
using producer::LiteralEntry;
using producer::LiteralKey;
using producer::LiteralValue;

Error invalid(const char* context) { return Error{ErrorCode::invalid_input, context}; }

void append_string(std::string& output, std::string_view value) {
    output.push_back('"');
    constexpr char digits[] = "0123456789";
    for (const char raw : value) {
        const auto byte = static_cast<unsigned char>(raw);
        if (byte == '"' || byte == '\\') {
            output.push_back('\\');
            output.push_back(static_cast<char>(byte));
        } else if (byte == '\n') {
            output += "\\n";
        } else if (byte == '\r') {
            output += "\\r";
        } else if (byte == '\t') {
            output += "\\t";
        } else if (byte < 32 || byte == 127) {
            output.push_back('\\');
            output.push_back(digits[byte / 100]);
            output.push_back(digits[(byte / 10) % 10]);
            output.push_back(digits[byte % 10]);
        } else {
            output.push_back(static_cast<char>(byte));
        }
    }
    output.push_back('"');
}

Result<std::string> number_text(double value) {
    if (!std::isfinite(value))
        return Result<std::string>::failure(invalid("Lua number is not finite"));
    // std::to_chars(double) is unavailable on the macOS 12 / iOS 15
    // deployment targets; "%.17g" produces identical text.
    char buffer[64];
    const int written = std::snprintf(buffer, sizeof(buffer), "%.17g", value);
    if (written < 0 || static_cast<std::size_t>(written) >= sizeof(buffer)) {
        return Result<std::string>::failure(Error{ErrorCode::terminal, "number formatting failed"});
    }
    return Result<std::string>::success(std::string(buffer, static_cast<std::size_t>(written)));
}

bool identifier(std::string_view value) {
    if (value.empty() ||
        !((value.front() >= 'A' && value.front() <= 'Z') ||
          (value.front() >= 'a' && value.front() <= 'z') || value.front() == '_')) {
        return false;
    }
    return std::all_of(value.begin() + 1, value.end(), [](char character) {
        return (character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z') ||
               (character >= '0' && character <= '9') || character == '_';
    });
}

bool keyword(std::string_view value) {
    constexpr std::string_view words[] = {"and",   "break", "do",       "else",   "elseif", "end",
                                          "false", "for",   "function", "if",     "in",     "local",
                                          "nil",   "not",   "or",       "repeat", "return", "then",
                                          "true",  "until", "while"};
    return std::find(std::begin(words), std::end(words), value) != std::end(words);
}

std::string index_key(const LiteralKey& key) {
    if (const auto* string = std::get_if<std::string>(&key.value)) {
        std::string result;
        append_string(result, *string);
        return "[" + result + "]";
    }
    return "[" + std::to_string(std::get<std::int64_t>(key.value)) + "]";
}

std::string constructor_key(const LiteralKey& key) {
    if (const auto* string = std::get_if<std::string>(&key.value)) {
        if (identifier(*string) && !keyword(*string))
            return *string;
    }
    return index_key(key);
}

bool entry_less(const LiteralEntry* left, const LiteralEntry* right) {
    const auto* left_number = std::get_if<std::int64_t>(&left->key.value);
    const auto* right_number = std::get_if<std::int64_t>(&right->key.value);
    if (left_number != nullptr && right_number != nullptr)
        return *left_number < *right_number;
    if (left_number != nullptr)
        return true;
    if (right_number != nullptr)
        return false;
    return std::get<std::string>(left->key.value) < std::get<std::string>(right->key.value);
}

Result<std::monostate> append_value(std::string& output, const LiteralValue& value,
                                    std::string_view indent, std::size_t depth);

Result<std::monostate> append_entries(std::string& output,
                                      const std::vector<const LiteralEntry*>& entries,
                                      std::string_view indent, std::size_t depth) {
    if (entries.size() <= 128) {
        if (entries.empty()) {
            output += "{}";
            return Result<std::monostate>::success();
        }
        output += "{\n";
        const std::string inner = std::string(indent) + "  ";
        for (const LiteralEntry* entry : entries) {
            output += inner + constructor_key(entry->key) + " = ";
            auto result = append_value(output, entry->value, inner, depth + 1);
            if (!result)
                return result;
            output += ",\n";
        }
        output += std::string(indent) + "}";
        return Result<std::monostate>::success();
    }

    const std::string inner = std::string(indent) + "  ";
    output += "(function()\n" + inner + "local result = {}\n" + inner + "local chunk\n";
    for (std::size_t start = 0; start < entries.size(); start += 128) {
        const std::size_t end = std::min(start + 128, entries.size());
        output.append(inner).append("chunk = (function()\n").append(inner).append("  return {\n");
        const std::string chunk_indent = inner + "    ";
        for (std::size_t index = start; index < end; ++index) {
            const LiteralEntry& entry = *entries[index];
            output += chunk_indent + constructor_key(entry.key) + " = ";
            auto result = append_value(output, entry.value, chunk_indent, depth + 1);
            if (!result)
                return result;
            output += ",\n";
        }
        output.append(inner).append("  }\n").append(inner).append("end)()\n");
        for (std::size_t index = start; index < end; ++index) {
            output += inner + "result" + index_key(entries[index]->key) + " = chunk" +
                      index_key(entries[index]->key) + "\n";
        }
    }
    output += std::string(indent) + "return result\n" + std::string(indent) + "end)()";
    return Result<std::monostate>::success();
}

Result<std::monostate> append_value(std::string& output, const LiteralValue& value,
                                    std::string_view indent, std::size_t depth) {
    if (depth > 128)
        return Result<std::monostate>::failure(invalid("Lua table is too deeply nested"));
    if (std::holds_alternative<std::monostate>(value.value)) {
        output += "nil";
    } else if (const auto* boolean = std::get_if<bool>(&value.value)) {
        output += *boolean ? "true" : "false";
    } else if (const auto* number = std::get_if<double>(&value.value)) {
        auto text = number_text(*number);
        if (!text)
            return Result<std::monostate>::failure(text.error());
        output += text.value();
    } else if (const auto* string = std::get_if<std::string>(&value.value)) {
        append_string(output, *string);
    } else {
        const auto& owner = std::get<LiteralValue::TableOwner>(value.value);
        if (!owner)
            return Result<std::monostate>::failure(invalid("Lua table owner is empty"));
        std::vector<const LiteralEntry*> entries;
        entries.reserve(owner->entries.size());
        for (const LiteralEntry& entry : owner->entries)
            entries.push_back(&entry);
        std::sort(entries.begin(), entries.end(), entry_less);
        auto result = append_entries(output, entries, indent, depth);
        if (!result)
            return result;
    }
    return Result<std::monostate>::success();
}
} // namespace

Result<std::string> encode_lua_data(const producer::LiteralValue& value) {
    try {
        std::string output("return ");
        auto result = append_value(output, value, "", 0);
        if (!result)
            return Result<std::string>::failure(result.error());
        output.push_back('\n');
        return Result<std::string>::success(std::move(output));
    } catch (const std::bad_alloc&) {
        return Result<std::string>::failure(
            Error{ErrorCode::allocation_failed, "could not encode Lua data"});
    }
}
} // namespace portemon::runtime::codec
