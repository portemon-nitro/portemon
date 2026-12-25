// Native field-message bank decoding and G4MSG encoding.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"

#include <cstdint>
#include <map>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::messages {

struct Glyph final {
    std::uint16_t code;
    std::string text;
};

struct TextControl final {
    std::uint16_t code;
    std::string name;
};

[[nodiscard]] Result<std::vector<std::string>>
decode_text_bank(std::span<const std::byte> member, const std::vector<Glyph>& charmap,
                 const std::vector<TextControl>& controls);

struct LabeledMessage final {
    std::string text;
    std::vector<std::uint16_t> words;
    // Raw decrypted code units (the lossless tokenizer input); empty
    // for G4MSG-sourced messages.
    std::vector<std::uint16_t> units;
};

[[nodiscard]] Result<std::vector<LabeledMessage>>
decode_labeled_bank(std::span<const std::byte> member, const std::vector<Glyph>& charmap,
                    const std::vector<TextControl>& controls);

// Reads a committed G4MSG body (the `compile_bank` encoding) natively:
// glyph texts come from the embedded glyph table, token words from the
// word stream, control names from the supplied controls.
[[nodiscard]] Result<std::vector<LabeledMessage>>
decode_g4msg_entries(std::span<const std::byte> bytes, const std::vector<TextControl>& controls);

[[nodiscard]] Result<std::vector<std::byte>> compile_bank(std::span<const std::byte> member,
                                                          std::uint32_t bank_id,
                                                          const std::vector<Glyph>& charmap);

// Lossless tokenization of one decrypted message word stream into the
// oracle token record shape (glyph/control/eos tokens with raw units).
// The caller builds the glyph map once per bank and reuses it for every
// message.
[[nodiscard]] Result<LiteralValue>
tokenize_words(const std::vector<std::uint16_t>& words,
               const std::map<std::uint16_t, std::string>& glyphs);

} // namespace portemon::runtime::producer::messages
