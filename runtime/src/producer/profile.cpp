// Strict profile admission and canonical generation identity.
#include "runtime/src/producer/profile.hpp"

#include "runtime/src/codec/hash.hpp"

#include <algorithm>
#include <bit>
#include <string_view>
#include <type_traits>
#include <utility>

namespace portemon::runtime::producer {
namespace {

bool lowercase_hex(std::string_view value) noexcept {
    for (const char character : value) {
        if (!((character >= '0' && character <= '9') || (character >= 'a' && character <= 'f'))) {
            return false;
        }
    }
    return true;
}

void hash_literal(codec::Sha256& context, const LiteralValue& literal) {
    context.update_u64(static_cast<std::uint64_t>(literal.value.index()));
    std::visit(
        [&context](const auto& value) {
            using T = std::decay_t<decltype(value)>;
            if constexpr (std::is_same_v<T, std::monostate>) {
                return;
            } else if constexpr (std::is_same_v<T, bool>) {
                context.update_u64(value ? 1U : 0U);
            } else if constexpr (std::is_same_v<T, double>) {
                const double normalized = value == 0.0 ? 0.0 : value;
                context.update_u64(std::bit_cast<std::uint64_t>(normalized));
            } else if constexpr (std::is_same_v<T, std::string>) {
                context.update_string(value);
            } else {
                context.update_u64(value == nullptr ? 0U : value->entries.size());
                if (value == nullptr)
                    return;
                for (const LiteralEntry& entry : value->entries) {
                    context.update_u64(static_cast<std::uint64_t>(entry.key.value.index()));
                    std::visit(
                        [&context](const auto& key) {
                            using K = std::decay_t<decltype(key)>;
                            if constexpr (std::is_same_v<K, std::string>) {
                                context.update_string(key);
                            } else {
                                context.update_u64(static_cast<std::uint64_t>(key));
                            }
                        },
                        entry.key.value);
                    hash_literal(context, entry.value);
                }
            }
        },
        literal.value);
}

bool valid_output_path(std::string_view path) noexcept {
    if (!(path.starts_with("data/generated/") || path.starts_with("assets/generated/")) ||
        path.empty() || path.back() == '/' || path.find('\\') != std::string_view::npos) {
        return false;
    }
    std::size_t start = 0;
    while (start < path.size()) {
        const std::size_t end = path.find('/', start);
        const std::string_view component =
            path.substr(start, (end == std::string_view::npos ? path.size() : end) - start);
        if (component.empty() || component == "." || component == "..")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

Result<GenerationIdentity> invalid_profile(const char* context) {
    return Result<GenerationIdentity>::failure(Error{ErrorCode::invalid_input, context});
}

} // namespace

Result<GenerationIdentity> validate_profile(const Profile& profile) {
    if (profile.version_id.empty() || profile.version_id.find('/') != std::string::npos ||
        profile.version_id.find('\\') != std::string::npos) {
        return invalid_profile("profile versionId is invalid");
    }
    if (profile.rom_sha1.size() != 40 || !lowercase_hex(profile.rom_sha1)) {
        return invalid_profile("profile romSha1 must be lowercase SHA-1 hex");
    }
    if (profile.lua_digest.size() != 65 || profile.lua_digest.front() != 'd' ||
        !lowercase_hex(std::string_view(profile.lua_digest).substr(1))) {
        return invalid_profile("profile luaDigest must be d-prefixed lowercase SHA-256 hex");
    }
    if (profile.asset_contract.source_digest.size() != 64 ||
        !lowercase_hex(profile.asset_contract.source_digest)) {
        return invalid_profile("profile asset contract sourceDigest must be lowercase SHA-256 hex");
    }
    if (profile.asset_contract.source_digest != PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST)
        return invalid_profile("profile asset contract sourceDigest does not match this runtime");
    if (profile.asset_contract.revision == 0 || profile.asset_contract.script_api == 0) {
        return invalid_profile("profile asset contract versions must be positive");
    }
    const auto* definitions =
        std::get_if<LiteralValue::TableOwner>(&profile.asset_contract.definitions.value);
    if (definitions == nullptr || *definitions == nullptr) {
        return invalid_profile("profile asset contract definitions must be a table");
    }

    std::vector<std::string_view> names;
    names.reserve(profile.families.size());
    for (const Family& family : profile.families) {
        if (family.name.empty())
            return invalid_profile("profile family name is required");
        if (family.size != JobSize::normal && family.size != JobSize::heavy &&
            family.size != JobSize::jumbo) {
            return invalid_profile("profile family size is invalid");
        }
        const bool valid_configuration = std::visit(
            [](const auto& configuration) {
                using T = std::decay_t<decltype(configuration)>;
                if (!valid_output_path(configuration.output.path))
                    return false;
                if constexpr (std::is_same_v<T, EmitBytes>) {
                    return configuration.bytes != nullptr;
                } else {
                    return true;
                }
            },
            family.operation);
        if (!valid_configuration) {
            return invalid_profile("profile family operation configuration is invalid");
        }
        if (std::find(names.begin(), names.end(), family.name) != names.end()) {
            return invalid_profile("profile family names must be unique");
        }
        names.push_back(family.name);
    }

    codec::Sha256 producer_context("portemon-producer-id-v1");
    producer_context.update_string(PORTEMON_RUNTIME_INPUT_DIGEST);
    producer_context.update_string(PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST);
    producer_context.update_string(profile.lua_digest);
    producer_context.update_string(profile.version_id);
    producer_context.update_string(profile.rom_sha1);
    producer_context.update_u64(profile.asset_contract.revision);
    producer_context.update_u64(profile.asset_contract.script_api);
    producer_context.update_string(profile.asset_contract.source_digest);
    hash_literal(producer_context, profile.asset_contract.definitions);
    for (const Family& family : profile.families) {
        producer_context.update_string(family.name);
        producer_context.update_u64(static_cast<std::uint64_t>(family.operation.index()));
        producer_context.update_u64(static_cast<std::uint64_t>(family.size));
        std::visit(
            [&producer_context](const auto& configuration) {
                using T = std::decay_t<decltype(configuration)>;
                if constexpr (std::is_same_v<T, EmitBytes>) {
                    producer_context.update_bytes(configuration.bytes->bytes());
                    producer_context.update_string(configuration.output.path);
                } else {
                    hash_literal(producer_context, configuration.value);
                    producer_context.update_string(configuration.output.path);
                }
            },
            family.operation);
    }
    const std::string producer_id = "p:" + producer_context.finish_hex();

    codec::Sha256 generation_context("portemon-generation-id-v1");
    generation_context.update_string(profile.version_id);
    generation_context.update_string(profile.rom_sha1);
    generation_context.update_string(producer_id);
    generation_context.update_u64(profile.asset_contract.revision);
    generation_context.update_u64(profile.asset_contract.script_api);
    const std::string generation_id = "g:" + generation_context.finish_hex();

    return Result<GenerationIdentity>::success(GenerationIdentity{
        3, profile.version_id, profile.rom_sha1, std::to_string(profile.asset_contract.revision),
        std::to_string(profile.asset_contract.script_api), producer_id, generation_id});
}

} // namespace portemon::runtime::producer
