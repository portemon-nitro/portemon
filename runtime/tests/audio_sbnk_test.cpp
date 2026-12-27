// Source-shaped Nitro SBNK structure tests for audio-bank compilation.
#include "runtime/src/producer/audio/sbnk.hpp"
#include "runtime/src/producer/audio/sseq.hpp"
#include "runtime/src/producer/audio/swar.hpp"
#include "runtime/tests/test_suites.hpp"
#include "runtime/tests/test_support.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <utility>
#include <vector>

namespace portemon::runtime::tests {
namespace {

void put_u8(std::vector<std::byte>& bytes, std::uint8_t value) {
    bytes.push_back(static_cast<std::byte>(value));
}

void put_u16(std::vector<std::byte>& bytes, std::uint16_t value) {
    put_u8(bytes, static_cast<std::uint8_t>(value & 0xffU));
    put_u8(bytes, static_cast<std::uint8_t>(value >> 8U));
}

void put_u32(std::vector<std::byte>& bytes, std::uint32_t value) {
    put_u16(bytes, static_cast<std::uint16_t>(value & 0xffffU));
    put_u16(bytes, static_cast<std::uint16_t>(value >> 16U));
}

void set_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4U; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

std::vector<std::byte> param(std::uint16_t wave, std::uint8_t root) {
    std::vector<std::byte> bytes;
    put_u16(bytes, wave);
    put_u16(bytes, 0U);
    put_u8(bytes, root);
    put_u8(bytes, 10U);
    put_u8(bytes, 11U);
    put_u8(bytes, 12U);
    put_u8(bytes, 13U);
    put_u8(bytes, 64U);
    return bytes;
}

std::vector<std::byte> fixture() {
    std::vector<std::byte> content(0x20U, std::byte{0});
    put_u32(content, 2U);
    const std::uint32_t direct_offset = 0x44U;
    const std::uint32_t split_offset = direct_offset + 10U;
    put_u32(content, direct_offset << 8U | 1U);
    put_u32(content, split_offset << 8U | 0x11U);
    const auto direct = param(0U, 60U);
    content.insert(content.end(), direct.begin(), direct.end());
    std::array<std::uint8_t, 8> keys{48U, 42U, 72U, 0U, 0U, 0U, 0U, 0U};
    for (const auto key : keys)
        put_u8(content, key);
    for (const auto [wave, root] : std::array<std::pair<std::uint16_t, std::uint8_t>, 3>{
             std::pair<std::uint16_t, std::uint8_t>{0U, 40U}, {7U, 50U}, {1U, 70U}}) {
        put_u8(content, 1U);
        put_u8(content, 0U);
        const auto leaf = param(wave, root);
        content.insert(content.end(), leaf.begin(), leaf.end());
    }
    std::vector<std::byte> bytes;
    for (const char value : std::array{'S', 'B', 'N', 'K'})
        put_u8(bytes, static_cast<std::uint8_t>(value));
    put_u16(bytes, 0xfeffU);
    put_u16(bytes, 0x0100U);
    put_u32(bytes, static_cast<std::uint32_t>(0x18U + content.size()));
    put_u16(bytes, 0x10U);
    put_u16(bytes, 1U);
    for (const char value : std::array{'D', 'A', 'T', 'A'})
        put_u8(bytes, static_cast<std::uint8_t>(value));
    put_u32(bytes, static_cast<std::uint32_t>(8U + content.size()));
    bytes.insert(bytes.end(), content.begin(), content.end());
    return bytes;
}

std::vector<std::byte> leaf_bytes(std::uint8_t type, std::uint16_t wave, std::uint8_t root) {
    std::vector<std::byte> bytes;
    put_u8(bytes, type);
    put_u8(bytes, 0U);
    const auto parameters = param(wave, root);
    bytes.insert(bytes.end(), parameters.begin(), parameters.end());
    return bytes;
}

std::vector<std::byte> drum_fixture() {
    std::vector<std::byte> content(0x20U, std::byte{0});
    put_u32(content, 3U);
    const std::uint32_t dummy_offset = 0x48U;
    const std::uint32_t drum_offset = dummy_offset + 10U;
    const std::uint32_t split_offset = drum_offset + 2U + 36U;
    put_u32(content, dummy_offset << 8U | 5U);
    put_u32(content, drum_offset << 8U | 0x10U);
    put_u32(content, split_offset << 8U | 0x11U);
    const auto direct = param(0U, 60U);
    content.insert(content.end(), direct.begin(), direct.end());
    put_u8(content, 36U);
    put_u8(content, 38U);
    for (const auto& leaf :
         {leaf_bytes(1U, 0U, 36U), leaf_bytes(5U, 0U, 37U), leaf_bytes(2U, 13U, 38U)}) {
        content.insert(content.end(), leaf.begin(), leaf.end());
    }
    std::array<std::uint8_t, 8> keys{48U, 72U, 0U, 0U, 0U, 0U, 0U, 0U};
    for (const auto key : keys)
        put_u8(content, key);
    for (const auto& leaf : {leaf_bytes(5U, 0U, 40U), leaf_bytes(0U, 0U, 70U)}) {
        content.insert(content.end(), leaf.begin(), leaf.end());
    }
    std::vector<std::byte> bytes;
    for (const char value : std::array{'S', 'B', 'N', 'K'})
        put_u8(bytes, static_cast<std::uint8_t>(value));
    put_u16(bytes, 0xfeffU);
    put_u16(bytes, 0x0100U);
    put_u32(bytes, static_cast<std::uint32_t>(0x18U + content.size()));
    put_u16(bytes, 0x10U);
    put_u16(bytes, 1U);
    for (const char value : std::array{'D', 'A', 'T', 'A'})
        put_u8(bytes, static_cast<std::uint8_t>(value));
    put_u32(bytes, static_cast<std::uint32_t>(8U + content.size()));
    bytes.insert(bytes.end(), content.begin(), content.end());
    return bytes;
}

std::vector<std::byte> wave_member(std::uint8_t format, std::uint8_t loop_flag, std::uint16_t timer,
                                   std::uint16_t pnt, std::uint32_t len,
                                   const std::vector<std::byte>& data) {
    std::vector<std::byte> member;
    put_u8(member, format);
    put_u8(member, loop_flag);
    put_u16(member, 22050U);
    put_u16(member, timer);
    put_u16(member, pnt);
    put_u32(member, len);
    member.insert(member.end(), data.begin(), data.end());
    return member;
}

std::vector<std::byte> sseq_fixture(const std::vector<std::uint8_t>& commands) {
    std::vector<std::byte> content;
    put_u32(content, 0x1cU);
    for (const auto command : commands)
        put_u8(content, command);
    std::vector<std::byte> bytes;
    for (const char value : std::array{'S', 'S', 'E', 'Q'})
        put_u8(bytes, static_cast<std::uint8_t>(value));
    put_u16(bytes, 0xfeffU);
    put_u16(bytes, 0x0100U);
    put_u32(bytes, static_cast<std::uint32_t>(0x18U + content.size()));
    put_u16(bytes, 0x10U);
    put_u16(bytes, 1U);
    for (const char value : std::array{'D', 'A', 'T', 'A'})
        put_u8(bytes, static_cast<std::uint8_t>(value));
    put_u32(bytes, static_cast<std::uint32_t>(8U + content.size()));
    bytes.insert(bytes.end(), content.begin(), content.end());
    return bytes;
}

void check_frames(const std::vector<std::byte>& pcm, const std::vector<std::int16_t>& expected) {
    PORTEMON_CHECK(pcm.size() == expected.size() * 2U);
    if (pcm.size() != expected.size() * 2U)
        return;
    for (std::size_t index = 0; index < expected.size(); ++index) {
        const auto word = static_cast<std::uint16_t>(expected[index]);
        PORTEMON_CHECK(pcm[index * 2U] == static_cast<std::byte>(word & 0xffU));
        PORTEMON_CHECK(pcm[index * 2U + 1U] == static_cast<std::byte>(word >> 8U));
    }
}

} // namespace

void audio_sbnk_tests() {
    using producer::audio::decode_sbnk;
    const auto bytes = fixture();
    auto decoded = decode_sbnk(bytes);
    PORTEMON_CHECK(decoded);
    if (!decoded)
        return;
    PORTEMON_CHECK(decoded.value().size() == 2U);
    PORTEMON_CHECK(decoded.value()[0].program == 0U);
    PORTEMON_CHECK(decoded.value()[0].type == 1U);
    PORTEMON_CHECK(decoded.value()[0].parameters.swav_id == 0U);
    PORTEMON_CHECK(decoded.value()[1].program == 1U);
    PORTEMON_CHECK(decoded.value()[1].type == 0x11U);
    const std::vector<std::uint8_t> expected_keys{48U, 42U, 72U};
    PORTEMON_CHECK(decoded.value()[1].keys == expected_keys);
    PORTEMON_CHECK(decoded.value()[1].leaves.size() == 3U);
    PORTEMON_CHECK(decoded.value()[1].leaves[0].parameters.swav_id == 0U);
    PORTEMON_CHECK(decoded.value()[1].leaves[1].parameters.swav_id == 7U);
    PORTEMON_CHECK(decoded.value()[1].leaves[2].parameters.swav_id == 1U);

    auto truncated = bytes;
    truncated.pop_back();
    set_u32(truncated, 8U, static_cast<std::uint32_t>(truncated.size()));
    set_u32(truncated, 0x14U, static_cast<std::uint32_t>(truncated.size() - 0x10U));
    auto rejected = decode_sbnk(truncated);
    PORTEMON_CHECK(!rejected);

    {
        auto decoded_drums = decode_sbnk(drum_fixture());
        PORTEMON_CHECK(decoded_drums);
        if (decoded_drums) {
            const auto& instruments = decoded_drums.value();
            PORTEMON_CHECK(instruments.size() == 3U);
            if (instruments.size() == 3U) {
                PORTEMON_CHECK(instruments[0].type == 5U);
                PORTEMON_CHECK(instruments[1].type == 0x10U);
                PORTEMON_CHECK(instruments[1].min_key == 36U);
                PORTEMON_CHECK(instruments[1].max_key == 38U);
                PORTEMON_CHECK(instruments[1].leaves.size() == 3U);
                if (instruments[1].leaves.size() == 3U) {
                    PORTEMON_CHECK(instruments[1].leaves[0].type == 1U);
                    PORTEMON_CHECK(instruments[1].leaves[1].type == 5U);
                    PORTEMON_CHECK(instruments[1].leaves[2].type == 2U);
                    PORTEMON_CHECK(instruments[1].leaves[2].parameters.swav_id == 13U);
                }
                PORTEMON_CHECK(instruments[2].type == 0x11U);
                PORTEMON_CHECK(instruments[2].leaves.size() == 2U);
                if (instruments[2].leaves.size() == 2U) {
                    PORTEMON_CHECK(instruments[2].leaves[0].type == 5U);
                    PORTEMON_CHECK(instruments[2].leaves[1].type == 0U);
                }
            }
        }
    }

    {
        const auto pcm8_data =
            std::vector<std::byte>{std::byte{128}, std::byte{255}, std::byte{0},   std::byte{1},
                                   std::byte{127}, std::byte{64},  std::byte{192}, std::byte{32}};
        const auto pcm8 = wave_member(0U, 1U, 0x1234U, 1U, 1U, pcm8_data);
        const auto adpcm_data = std::vector<std::byte>{
            std::byte{0},    std::byte{0},    std::byte{0},    std::byte{0},
            std::byte{0x10}, std::byte{0x32}, std::byte{0x54}, std::byte{0x76}};
        const auto adpcm = wave_member(2U, 0U, 0x2222U, 0U, 2U, adpcm_data);
        std::vector<std::byte> swar;
        for (const char value : std::array{'S', 'W', 'A', 'R'})
            put_u8(swar, static_cast<std::uint8_t>(value));
        put_u16(swar, 0xfeffU);
        put_u16(swar, 0x0100U);
        put_u32(swar, 0U);
        put_u16(swar, 0x10U);
        put_u16(swar, 1U);
        for (const char value : std::array{'D', 'A', 'T', 'A'})
            put_u8(swar, static_cast<std::uint8_t>(value));
        put_u32(swar, 0U);
        std::vector<std::byte> content(0x20U, std::byte{0});
        put_u32(content, 2U);
        const std::uint32_t first_offset = 0x44U;
        put_u32(content, first_offset);
        put_u32(content, first_offset + static_cast<std::uint32_t>(pcm8.size()));
        content.insert(content.end(), pcm8.begin(), pcm8.end());
        content.insert(content.end(), adpcm.begin(), adpcm.end());
        const auto total = static_cast<std::uint32_t>(0x18U + content.size());
        set_u32(swar, 8U, total);
        set_u32(swar, 0x14U, total - 0x10U);
        swar.insert(swar.end(), content.begin(), content.end());

        auto decoded_pcm8 = producer::audio::decode_swar_sample(swar, 0U);
        PORTEMON_CHECK(decoded_pcm8);
        if (decoded_pcm8) {
            PORTEMON_CHECK(decoded_pcm8.value().frames == 8U);
            PORTEMON_CHECK(decoded_pcm8.value().base_timer == 0x1234U);
            PORTEMON_CHECK(decoded_pcm8.value().loop_enabled);
            PORTEMON_CHECK(decoded_pcm8.value().loop_start_frame == 4U);
            PORTEMON_CHECK(decoded_pcm8.value().loop_end_frame == 8U);
            check_frames(decoded_pcm8.value().pcm16le,
                         {-32768, -256, 0, 256, 32512, 16384, -16384, 8192});
        }
        auto decoded_adpcm = producer::audio::decode_swar_sample(swar, 1U);
        PORTEMON_CHECK(decoded_adpcm);
        if (decoded_adpcm) {
            PORTEMON_CHECK(decoded_adpcm.value().frames == 8U);
            PORTEMON_CHECK(decoded_adpcm.value().base_timer == 0x2222U);
            PORTEMON_CHECK(!decoded_adpcm.value().loop_enabled);
            PORTEMON_CHECK(decoded_adpcm.value().loop_start_frame == 0U);
            PORTEMON_CHECK(decoded_adpcm.value().loop_end_frame == 8U);
            check_frames(decoded_adpcm.value().pcm16le, {0, 1, 4, 8, 15, 27, 47, 88});
        }
    }

    {
        using producer::audio::lower_sseq;
        auto lowered = lower_sseq(
            sseq_fixture({0xFEU, 3U, 0U, 0x81U, 0x82U, 0x2CU, 60U, 200U, 3U, 0x80U, 5U, 0xFFU}));
        PORTEMON_CHECK(lowered);
        if (lowered) {
            PORTEMON_CHECK(lowered.value().entry == 1U);
            PORTEMON_CHECK(lowered.value().initial_track_mask == 3U);
            PORTEMON_CHECK(lowered.value().instructions.size() == 4U);
            if (lowered.value().instructions.size() == 4U) {
                const auto& program = lowered.value().instructions[0];
                PORTEMON_CHECK(program.op == "program");
                PORTEMON_CHECK(program.program.has_value() && program.program->plain == 300);
                const auto& note = lowered.value().instructions[1];
                PORTEMON_CHECK(note.op == "note");
                PORTEMON_CHECK(note.key == 60U);
                PORTEMON_CHECK(note.velocity == 127U);
                PORTEMON_CHECK(note.duration.has_value() && note.duration->plain == 3);
                PORTEMON_CHECK(lowered.value().instructions[2].op == "wait");
                PORTEMON_CHECK(lowered.value().instructions[3].op == "end");
            }
        }
        auto conditional = lower_sseq(sseq_fixture({0xA2U, 60U, 90U, 3U, 0xFFU}));
        PORTEMON_CHECK(conditional);
        if (conditional && conditional.value().instructions.size() == 2U) {
            PORTEMON_CHECK(conditional.value().instructions[0].conditional);
            PORTEMON_CHECK(conditional.value().instructions[0].op == "note");
        } else {
            PORTEMON_CHECK(conditional && conditional.value().instructions.size() == 2U);
        }
        PORTEMON_CHECK(!lower_sseq(sseq_fixture({0x94U, 0xFFU, 0xFFU, 0xFFU, 0xFFU})));
        PORTEMON_CHECK(!lower_sseq(sseq_fixture({0xFEU, 1U, 0U, 0x93U, 1U, 8U, 0U, 0U, 0xFFU})));
        PORTEMON_CHECK(!lower_sseq(sseq_fixture({0xA0U, 0xA0U, 0xFFU})));
        auto unreachable = lower_sseq(sseq_fixture({0xFFU, 0xA0U, 0xA0U}));
        PORTEMON_CHECK(unreachable);
        if (unreachable)
            PORTEMON_CHECK(unreachable.value().instructions.size() == 1U);
        PORTEMON_CHECK(!lower_sseq(sseq_fixture({0xD6U, 7U, 0xFFU})));
        PORTEMON_CHECK(!lower_sseq(sseq_fixture({60U})));
    }
}

} // namespace portemon::runtime::tests
