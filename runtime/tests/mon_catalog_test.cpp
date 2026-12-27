// Native mon personal-record projection, compared with MonCatalogCompiler.
#include "runtime/src/producer/model/catalog.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace portemon::runtime::tests {
namespace {

template <std::size_t Size>
void set_u16(std::array<std::byte, Size>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1U] = static_cast<std::byte>(value >> 8U);
}

void set_u32(std::array<std::byte, 44>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4U; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

void personal_record_preserves_lua_projection_fields() {
    std::array<std::byte, 44> bytes{};
    for (std::size_t index = 0; index < 6U; ++index)
        bytes[index] = static_cast<std::byte>(index + 1U);
    bytes[6] = std::byte{10};
    bytes[7] = std::byte{11};
    bytes[8] = std::byte{45};
    bytes[9] = std::byte{67};
    set_u16(bytes, 10U, 0x0e39U);
    set_u16(bytes, 12U, 222U);
    set_u16(bytes, 14U, 333U);
    bytes[16] = std::byte{127};
    bytes[17] = std::byte{20};
    bytes[18] = std::byte{70};
    bytes[19] = std::byte{3};
    bytes[20] = std::byte{5};
    bytes[21] = std::byte{6};
    bytes[22] = std::byte{65};
    bytes[23] = std::byte{66};
    bytes[24] = std::byte{9};
    bytes[25] = std::byte{0x85};
    set_u32(bytes, 28U, 0x00000005U);
    set_u32(bytes, 32U, 0x00000002U);

    const auto decoded = producer::model::decode_personal(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    const auto& record = decoded.value();
    PORTEMON_CHECK(record.base_stats == (std::array<std::uint8_t, 6>{1U, 2U, 3U, 4U, 5U, 6U}));
    PORTEMON_CHECK(record.types == (std::array<std::uint8_t, 2>{10U, 11U}));
    PORTEMON_CHECK(record.ev_yield == (std::array<std::uint8_t, 6>{1U, 2U, 3U, 0U, 2U, 3U}));
    PORTEMON_CHECK(record.held_items == (std::array<std::uint16_t, 2>{222U, 333U}));
    PORTEMON_CHECK(record.growth_curve == 3U);
    PORTEMON_CHECK(record.color == 5U && record.flip);
    PORTEMON_CHECK(record.tmhm == (std::vector<std::uint16_t>{0U, 2U, 33U}));
    PORTEMON_CHECK(record.marsh_rate == 9U);
}

void personal_record_rejects_reserved_tmhm_bits_and_bad_size() {
    std::array<std::byte, 44> bytes{};
    set_u32(bytes, 40U, 0x10U);
    const auto reserved = producer::model::decode_personal(bytes);
    PORTEMON_CHECK(!reserved);
    const auto truncated =
        producer::model::decode_personal(std::span<const std::byte>(bytes).first(43U));
    PORTEMON_CHECK(!truncated);
}

void growth_curve_projects_levels_one_through_one_hundred() {
    std::array<std::byte, 404> bytes{};
    for (std::size_t level = 0; level <= 100U; ++level) {
        const auto value = static_cast<std::uint32_t>(level * level * level);
        for (std::size_t index = 0; index < 4U; ++index)
            bytes[level * 4U + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
    }
    const auto decoded = producer::model::decode_growth(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 100U);
    PORTEMON_CHECK(decoded.value()[0] == 1U);
    PORTEMON_CHECK(decoded.value()[1] == 8U);
    PORTEMON_CHECK(decoded.value()[99] == 1000000U);
    PORTEMON_CHECK(!producer::model::decode_growth(std::span<const std::byte>(bytes).first(400U)));
}

void learnset_preserves_source_order_and_rejects_invalid_entries() {
    const std::array<std::byte, 8> bytes{
        std::byte{0x21}, std::byte{0x08}, // level 4, move 33
        std::byte{0x22}, std::byte{0x10}, // level 8, move 34
        std::byte{0xff}, std::byte{0xff}, // terminator
        std::byte{0x00}, std::byte{0x00},
    };
    const auto decoded = producer::model::decode_learnset(bytes);
    PORTEMON_CHECK(decoded);
    if (decoded) {
        PORTEMON_CHECK(decoded.value().size() == 2U);
        PORTEMON_CHECK(decoded.value()[0].level == 4U && decoded.value()[0].move == 33U);
        PORTEMON_CHECK(decoded.value()[1].level == 8U && decoded.value()[1].move == 34U);
    }
    const std::array<std::byte, 2> unterminated{std::byte{0x21}, std::byte{0x08}};
    PORTEMON_CHECK(!producer::model::decode_learnset(unterminated));
    const std::array<std::byte, 4> invalid_move{
        std::byte{0x00},
        std::byte{0x00},
        std::byte{0xff},
        std::byte{0xff},
    };
    PORTEMON_CHECK(!producer::model::decode_learnset(invalid_move));
}

void move_entry_preserves_fields_and_signed_priority() {
    std::array<std::byte, 16> bytes{};
    set_u16(bytes, 0U, 0x1234U);
    bytes[2] = std::byte{1};
    bytes[3] = std::byte{90};
    bytes[4] = std::byte{15};
    bytes[5] = std::byte{100};
    bytes[6] = std::byte{20};
    bytes[7] = std::byte{30};
    set_u16(bytes, 8U, 0x3456U);
    bytes[10] = std::byte{0xfa};
    bytes[11] = std::byte{0xa5};
    bytes[12] = std::byte{7};
    bytes[13] = std::byte{2};
    const auto decoded = producer::model::decode_move(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().effect == 0x1234U);
    PORTEMON_CHECK(decoded.value().category == 1U && decoded.value().type == 15U);
    PORTEMON_CHECK(decoded.value().range == 0x3456U);
    PORTEMON_CHECK(decoded.value().priority == -6);
    PORTEMON_CHECK(decoded.value().flags == 0xa5U && decoded.value().unknown_c == 7U);
    bytes[14] = std::byte{1};
    PORTEMON_CHECK(!producer::model::decode_move(bytes));
}

void performance_evolution_and_weight_records_keep_source_semantics() {
    std::array<std::byte, 20> performance{};
    for (std::size_t index = 0; index < 5U; ++index) {
        performance[index] = static_cast<std::byte>(2U + index);
        performance[9U + index * 2U] = static_cast<std::byte>(1U + index);
        performance[10U + index * 2U] = static_cast<std::byte>(3U + index);
    }
    const auto decoded_performance = producer::model::decode_performance(performance);
    PORTEMON_CHECK(decoded_performance);
    if (decoded_performance) {
        PORTEMON_CHECK(decoded_performance.value().stats[0].base == 2U);
        PORTEMON_CHECK(decoded_performance.value().stats[4].max == 7U);
    }

    std::array<std::byte, 44> evolution{};
    set_u16(evolution, 0U, 4U);
    set_u16(evolution, 2U, 16U);
    set_u16(evolution, 4U, 153U);
    const auto decoded_evolution = producer::model::decode_evolution(evolution);
    PORTEMON_CHECK(decoded_evolution);
    if (decoded_evolution) {
        PORTEMON_CHECK(decoded_evolution.value().size() == 1U);
        PORTEMON_CHECK(decoded_evolution.value()[0].method == 4U);
        PORTEMON_CHECK(decoded_evolution.value()[0].param == 16U);
        PORTEMON_CHECK(decoded_evolution.value()[0].target == 153U);
    }
    set_u16(evolution, 42U, 1U);
    PORTEMON_CHECK(!producer::model::decode_evolution(evolution));

    std::array<std::byte, 1976> weights{};
    const auto decoded_weights = producer::model::decode_weight_table(weights);
    PORTEMON_CHECK(decoded_weights);
    if (decoded_weights)
        PORTEMON_CHECK(decoded_weights.value().size() == 494U);
    weights[0] = std::byte{0xff};
    weights[1] = std::byte{0xff};
    weights[2] = std::byte{0xff};
    weights[3] = std::byte{0xff};
    PORTEMON_CHECK(!producer::model::decode_weight_table(weights));
}

} // namespace

void mon_catalog_tests() {
    personal_record_preserves_lua_projection_fields();
    personal_record_rejects_reserved_tmhm_bits_and_bad_size();
    growth_curve_projects_levels_one_through_one_hundred();
    learnset_preserves_source_order_and_rejects_invalid_entries();
    move_entry_preserves_fields_and_signed_priority();
    performance_evolution_and_weight_records_keep_source_semantics();
}
} // namespace portemon::runtime::tests
