// Typed immutable profile and generation identity records.
#pragma once

#include "runtime/src/producer/job.hpp"

#include <cassert>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::codec {
class Sha256;
} // namespace portemon::runtime::codec

namespace portemon::runtime::producer {

void hash_literal(codec::Sha256& context, const LiteralValue& literal);

// The production native-definition table, grouped by domain in table order.
// Tests build profiles from this value instead of restating the constants.
[[nodiscard]] LiteralValue native_definition_values();

struct AssetContract final {
    std::uint64_t revision = 0;
    std::uint64_t script_api = 0;
    std::string source_digest;
    LiteralValue definitions;
};

struct Family final {
    Family() = default;
    Family(std::string name_, Operation operation_, JobSize size_ = JobSize::normal,
           std::string operation_digest_ = {})
        : name(std::move(name_)), operation(std::move(operation_)), size(size_),
          operation_digest(std::move(operation_digest_)) {}

    std::string name;
    Operation operation;
    JobSize size = JobSize::normal;
    // Canonical digest of the decoded input trees that produced
    // `operation` (see decode_operation_with_digest). Empty only for
    // directly constructed operations, which profile validation hashes
    // from the identity-bearing fields they carry.
    std::string operation_digest;
};

// Position of each family by name in the vector it was built from.
class FamilyIndex final {
  public:
    FamilyIndex() = default;
    explicit FamilyIndex(const std::vector<Family>& families) {
        positions_.reserve(families.size());
        for (std::size_t index = 0; index < families.size(); ++index)
            positions_.emplace(families[index].name, index);
    }

    [[nodiscard]] std::optional<std::size_t> find(std::string_view name) const {
        const auto found = positions_.find(name);
        return found == positions_.end() ? std::nullopt : std::optional(found->second);
    }

    // The position of a family that must exist.
    [[nodiscard]] std::size_t position_of(std::string_view name) const {
        const auto found = positions_.find(name);
        assert(found != positions_.end());
        return found->second;
    }

  private:
    struct NameHash final {
        using is_transparent = void;
        [[nodiscard]] std::size_t operator()(std::string_view name) const noexcept {
            return std::hash<std::string_view>{}(name);
        }
    };
    std::unordered_map<std::string, std::size_t, NameHash, std::equal_to<>> positions_;
};

struct Profile final {
    std::string version_id;
    std::string rom_sha1;
    std::string lua_digest;
    AssetContract asset_contract;
    std::vector<Family> families;
};

struct GenerationIdentity final {
    std::uint32_t schema = 3;
    std::string version_id;
    std::string rom_sha1;
    std::string asset_revision;
    std::string script_api;
    std::string producer_id;
    std::string generation_id;
};

struct ManagedArchiveBinding final {
    std::string relative_path;
    std::string rom_sha1;
    std::string zip_entry;
};

struct ExternalPathBinding final {
    std::string path;
    std::variant<bool, std::string> zip_entry;
};

using SourceBinding = std::variant<ManagedArchiveBinding, ExternalPathBinding>;

enum class Mode : std::uint8_t { interactive, batch };

struct Restore final {
    std::vector<JobRef> omit;
};

[[nodiscard]] Result<GenerationIdentity> validate_profile(const Profile& profile);

} // namespace portemon::runtime::producer
