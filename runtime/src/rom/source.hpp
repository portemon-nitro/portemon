// One verified, independently owned source allocation.
#pragma once

#include "runtime/src/rom/overlay.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {
class Session;
}

namespace portemon::runtime::rom {

struct CartridgeVersion;
struct VerifiedCartridge;
struct FileInspection;
struct NarcMember;
struct NarcDirectory;
struct SourceInspectionQuery;
struct SourceInspectionResult;
struct OverlayInfo;

struct CartridgeVersion final {
    std::string id;
    std::string sha1;
    std::string game_code;
    std::uint64_t expected_size;
    std::string label;
    std::string display_name;
};

class VerifiedSource final {
  public:
    explicit VerifiedSource(storage::ImmutableBuffer bytes);
    // The one indexed construction path: builds the source and its
    // FAT/FNT/overlay index together, or fails without exposing a
    // half-indexed source. The public constructor plus
    // index_verified_source remain for existing session callers.
    [[nodiscard]] static Result<std::shared_ptr<VerifiedSource>>
    create_indexed(storage::ImmutableBuffer bytes, std::string sha1,
                   std::optional<CartridgeVersion> version = std::nullopt);
    [[nodiscard]] const storage::ImmutableBuffer& bytes() const noexcept;
    [[nodiscard]] const std::string& sha1() const noexcept;

  private:
    friend class ::portemon::runtime::producer::Session;
    friend Result<std::monostate> index_verified_source(const std::shared_ptr<VerifiedSource>&);
    friend Result<VerifiedCartridge> verify_cartridge(const storage::ImmutableBuffer&,
                                                      const std::vector<CartridgeVersion>&,
                                                      const std::string&, std::string);
    friend Result<FileInspection> inspect_file(const std::shared_ptr<const VerifiedSource>&,
                                               std::uint32_t,
                                               std::shared_ptr<storage::ByteAccounting>, bool);
    friend Result<std::string> file_sha1(const std::shared_ptr<const VerifiedSource>&,
                                         std::uint32_t);
    friend Result<storage::ImmutableBuffer> read_file(const std::shared_ptr<const VerifiedSource>&,
                                                      const std::string&,
                                                      std::shared_ptr<storage::ByteAccounting>);
    friend Result<std::uint32_t> file_id_for_path(const std::shared_ptr<const VerifiedSource>&,
                                                  std::string_view);
    friend Result<OverlayInfo> overlay_info(const std::shared_ptr<const VerifiedSource>&,
                                            std::string_view, std::uint32_t);
    friend Result<storage::ImmutableBuffer>
    read_overlay(const std::shared_ptr<const VerifiedSource>&, std::string_view, std::uint32_t,
                 std::shared_ptr<storage::ByteAccounting>);
    friend Result<std::shared_ptr<const NarcDirectory>>
    inspect_narc(const std::shared_ptr<const VerifiedSource>&, std::uint32_t);
    friend Result<std::shared_ptr<const NarcDirectory>>
    inspect_narc(const std::shared_ptr<const VerifiedSource>&, const std::string&);
    friend Result<storage::ImmutableBuffer>
    read_narc_member(const std::shared_ptr<const VerifiedSource>&, std::uint32_t, std::uint32_t,
                     std::shared_ptr<storage::ByteAccounting>);
    friend Result<storage::ImmutableBuffer>
    read_narc_member(const std::shared_ptr<const VerifiedSource>&, const std::string&,
                     std::uint32_t, std::shared_ptr<storage::ByteAccounting>);
    friend Result<SourceInspectionResult>
    inspect_source(const std::shared_ptr<const VerifiedSource>&, const SourceInspectionQuery&,
                   std::shared_ptr<storage::ByteAccounting>);
    struct NarcEntry;
    VerifiedSource(storage::ImmutableBuffer bytes, std::string sha1,
                   std::optional<CartridgeVersion> version = std::nullopt);
    storage::ImmutableBuffer bytes_;
    std::string sha1_;
    std::optional<CartridgeVersion> version_;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> fat_;
    std::map<std::string, std::uint32_t> file_ids_;
    std::vector<OverlayTableEntry> arm9_overlays_;
    std::vector<OverlayTableEntry> arm7_overlays_;
    mutable std::mutex narc_mutex_;
    mutable std::map<std::uint32_t, std::shared_ptr<NarcEntry>> narc_directories_;
    mutable std::mutex file_digest_mutex_;
    mutable std::map<std::uint32_t, std::string> file_digests_;
};

using SourceOwner = std::shared_ptr<const VerifiedSource>;

struct SourceDescriptor final {
    std::string version_id;
    std::string rom_sha1;
    std::string kind;
    std::optional<std::string> path;
    std::string display_name;
    std::optional<std::string> zip_entry;
    std::uint64_t size;
};

struct VerifiedCartridge final {
    SourceOwner source;
    SourceDescriptor descriptor;
    std::optional<std::array<std::byte, 4096>> banner_rgba;
    std::optional<Error> banner_error;
};

struct FileInspection final {
    std::uint32_t file_id;
    storage::ImmutableBuffer bytes;
    std::string sha1;
    std::string magic;
};

struct OverlayInfo final {
    std::string cpu;
    std::string path;
    OverlayTableEntry record;
};

struct NarcMember final {
    std::uint32_t member_id;
    std::uint32_t offset;
    std::uint32_t size;
};

struct NarcDirectory final {
    std::uint32_t file_id;
    std::uint32_t data_offset;
    std::vector<NarcMember> members;
};

struct NarcInspection final {
    std::uint32_t file_id;
    std::vector<NarcMember> members;
};

struct MemberInspection final {
    struct NcgrSummary final {
        std::uint32_t depth;
        std::uint32_t tile_count;
    };
    struct NclrSummary final {
        std::uint32_t color_count;
    };
    struct NscrSummary final {
        std::uint32_t width;
        std::uint32_t height;
        std::uint32_t entry_count;
        std::uint32_t max_referenced_tile;
        std::uint32_t max_referenced_palette;
        std::uint32_t h_flip_count;
        std::uint32_t v_flip_count;
    };
    struct NcerSummary final {
        std::uint32_t cell_count;
        std::uint32_t object_count;
    };
    struct NanrSummary final {
        std::uint32_t animation_count;
        std::uint64_t frame_count;
        std::uint64_t total_duration;
    };
    struct NsbtxSummary final {
        std::uint32_t texture_count;
        std::uint32_t palette_count;
    };
    struct NsbmdSummary final {
        std::uint32_t model_count;
        std::uint32_t node_count;
        std::uint32_t material_count;
        std::uint32_t shape_count;
        std::uint32_t total_vertices;
        std::uint32_t total_triangles;
    };
    struct NitroAnimationSummary final {
        std::string format;
        std::uint32_t animation_count;
        std::uint64_t frame_count;
        std::uint64_t target_count;
    };
    std::uint32_t file_id;
    std::uint32_t member_id;
    std::uint32_t raw_size;
    std::string raw_sha1;
    std::string compression;
    std::optional<std::string> compression_candidate;
    std::optional<std::uint32_t> decoded_size;
    std::optional<std::string> decoded_sha1;
    std::string kind;
    std::string status;
    std::optional<NcgrSummary> summary;
    std::optional<NclrSummary> nclr_summary;
    std::optional<NscrSummary> nscr_summary;
    std::optional<NcerSummary> ncer_summary;
    std::optional<NanrSummary> nanr_summary;
    std::optional<NsbtxSummary> nsbtx_summary;
    std::optional<NsbmdSummary> nsbmd_summary;
    std::optional<NitroAnimationSummary> nitro_animation_summary;
    std::optional<std::string> error;
};

struct MemberDetailInspection final {
    std::uint32_t file_id;
    std::uint32_t member_id;
    std::string narc_path;
    std::string kind;
    std::string status;
    std::string compression;
    std::optional<std::string> compression_candidate;
    std::uint32_t raw_size;
    std::string raw_sha1;
    std::optional<std::uint32_t> decoded_size;
    std::optional<std::string> decoded_sha1;
    std::string payload_basis;
    storage::ImmutableBuffer payload;
    std::string payload_sha1;
    struct NcgrStructure final {
        std::uint32_t depth;
        std::uint32_t tile_byte_count;
        std::uint32_t tile_count;
    };
    struct NclrStructure final {
        std::uint32_t color_count;
        std::vector<std::array<std::uint32_t, 3>> colors;
    };
    struct NscrEntry final {
        std::uint32_t tile;
        std::uint32_t palette;
        bool flip_h;
        bool flip_v;
    };
    struct NscrStructure final {
        std::uint32_t width;
        std::uint32_t height;
        std::vector<NscrEntry> entries;
    };
    struct NcerObject final {
        std::int32_t x;
        std::int32_t y;
        std::uint32_t tile;
        std::uint32_t palette;
        std::uint32_t shape;
        std::uint32_t size;
        std::uint32_t width;
        std::uint32_t height;
        bool flip_h;
        bool flip_v;
    };
    struct NcerCell final {
        std::vector<NcerObject> objects;
    };
    struct NcerStructure final {
        std::uint32_t cell_count;
        std::vector<NcerCell> cells;
    };
    struct NanrFrame final {
        std::uint32_t cell;
        std::uint32_t duration;
        std::string element;
        std::int32_t translate_x;
        std::int32_t translate_y;
        double scale_x;
        double scale_y;
        double rotation;
    };
    struct NanrAnimation final {
        std::string play_mode;
        std::uint32_t loop_start_frame_index;
        std::uint64_t total_duration;
        std::vector<NanrFrame> frames;
    };
    struct NanrStructure final {
        std::uint32_t animation_count;
        std::vector<NanrAnimation> animations;
    };
    struct NsbtxTexture final {
        std::string name;
        std::uint32_t format;
        std::uint32_t width;
        std::uint32_t height;
        bool color0_transparent;
        bool repeat_x;
        bool repeat_y;
        bool flip_x;
        bool flip_y;
        std::uint32_t coordinate_transform_mode;
        std::uint64_t data_size;
    };
    struct NsbtxPalette final {
        std::string name;
    };
    struct NsbtxStructure final {
        std::uint32_t texture_count;
        std::uint32_t palette_count;
        std::vector<NsbtxTexture> textures;
        std::vector<NsbtxPalette> palettes;
    };
    struct NsbmdBounds final {
        std::array<float, 3> min;
        std::array<float, 3> max;
    };
    struct NsbmdMaterial final {
        std::string name;
        std::optional<std::string> texture_name;
        std::optional<std::string> palette_name;
    };
    struct NsbmdShape final {
        std::uint32_t index;
        std::string name;
        std::uint32_t vertex_count;
        std::uint32_t triangle_count;
        std::optional<NsbmdBounds> bounds;
    };
    struct NsbmdAssociation final {
        std::string name;
        std::vector<std::uint32_t> materials;
    };
    struct NsbmdModel final {
        std::uint32_t index;
        std::string name;
        std::optional<NsbmdBounds> bounds;
        std::vector<std::string> node_names;
        std::vector<NsbmdMaterial> materials;
        std::vector<NsbmdShape> shapes;
        std::vector<NsbmdAssociation> texture_associations;
        std::vector<NsbmdAssociation> palette_associations;
    };
    struct NsbmdStructure final {
        std::uint32_t model_count;
        std::vector<NsbmdModel> models;
    };
    struct NitroAnimation final {
        std::string name;
        std::uint32_t frame_count;
        std::uint32_t target_count;
    };
    struct NitroAnimationStructure final {
        std::string format;
        std::uint32_t animation_count;
        std::vector<NitroAnimation> animations;
    };
    std::optional<NcgrStructure> structure;
    std::optional<NclrStructure> nclr_structure;
    std::optional<NscrStructure> nscr_structure;
    std::optional<NcerStructure> ncer_structure;
    std::optional<NanrStructure> nanr_structure;
    std::optional<NsbtxStructure> nsbtx_structure;
    std::optional<NsbmdStructure> nsbmd_structure;
    std::optional<NitroAnimationStructure> nitro_animation_structure;
};

struct OverlayInspection final {
    std::string cpu;
    std::uint32_t overlay_id;
    std::uint32_t file_id;
    std::string path;
    storage::ImmutableBuffer bytes;
    std::uint32_t ram_address;
    std::uint32_t raw_size;
    std::uint32_t decoded_size;
    std::string raw_sha1;
    std::string decoded_sha1;
    std::string normalization;
    OverlayTableEntry record;
};

struct Arm9Inspection final {
    storage::ImmutableBuffer bytes;
    std::uint32_t ram_address;
    std::uint32_t raw_size;
    std::uint32_t decoded_size;
    std::uint32_t source_offset;
    std::uint32_t entry_address;
    std::string raw_sha1;
    std::string decoded_sha1;
    std::string normalization;
};

struct CartridgeRegion final {
    std::uint32_t offset;
    std::uint32_t size;
};

struct CartridgeImage final {
    std::uint32_t offset;
    std::uint32_t entry_address;
    std::uint32_t ram_address;
    std::uint32_t size;
};

struct CartridgeHeader final {
    std::string title;
    std::string game_code;
    std::string maker_code;
    std::uint32_t unit_code;
    std::uint32_t device_capacity;
    std::uint32_t rom_version;
    std::uint32_t flags;
    CartridgeImage arm9;
    CartridgeImage arm7;
    CartridgeRegion fnt;
    CartridgeRegion fat;
    CartridgeRegion arm9_overlays;
    CartridgeRegion arm7_overlays;
    std::uint32_t banner_offset;
    std::uint32_t used_rom_size;
    std::uint32_t header_size;
};

struct CartridgeFile final {
    std::uint32_t file_id;
    std::string path;
    std::uint32_t offset;
    std::uint32_t size;
    std::string kind;
    std::optional<std::uint32_t> overlay_id;
};

struct CartridgeOverlay final {
    std::uint32_t overlay_id;
    std::uint32_t file_id;
    std::uint32_t ram_address;
    std::uint32_t ram_size;
    std::uint32_t bss_size;
    std::uint32_t static_init_start;
    std::uint32_t static_init_end;
    std::uint32_t flags;
};

struct CartridgeInspection final {
    CartridgeHeader header;
    std::vector<CartridgeFile> files;
    std::vector<CartridgeOverlay> arm9_overlays;
    std::vector<CartridgeOverlay> arm7_overlays;
    CartridgeVersion version_info;
};

// The inspection result alternatives own detached bytes or bounded metadata.

struct SourceInspectionResult final {
    std::variant<FileInspection, NarcInspection, MemberInspection, MemberDetailInspection,
                 OverlayInspection, Arm9Inspection, CartridgeInspection>
        value;
};

struct SourceInspectionQuery final {
    enum class Kind : std::uint8_t { file, narc, member, overlay, arm9, cartridge };
    Kind kind = Kind::file;
    std::uint32_t file_id = 0;
    std::optional<std::uint32_t> member_id;
    std::string cpu;
    std::optional<std::uint32_t> overlay_id;
    bool detail;
};

struct SourceInspectionState final {
    mutable std::mutex mutex;
    std::string state = "pending";
    std::optional<Error> error;
    std::optional<SourceInspectionResult> result;
    bool in_flight = false;
    bool cancellation_requested = false;
    bool taken = false;
};

struct SourceAdmissionState final {
    mutable std::mutex mutex;
    std::string state = "reading";
    std::string stage = "reading";
    std::string source_name;
    double progress = 0.0;
    std::optional<Error> error;
    std::optional<SourceDescriptor> descriptor;
    std::optional<VerifiedCartridge> verified;
    std::optional<storage::ImmutableBuffer> icon_png;
    std::optional<Error> icon_error;
    std::function<void(storage::ImmutableBuffer)> encode_icon;
    bool icon_ready = false;
    bool icon_taken = false;
    bool cancellation_requested = false;
    bool taken = false;
};

[[nodiscard]] Result<storage::ImmutableBuffer>
verify_source(storage::ImmutableBuffer archive, const std::string& expected_sha1,
              std::optional<std::string> zip_entry,
              std::shared_ptr<storage::ByteAccounting> accounting = nullptr);

[[nodiscard]] Result<VerifiedCartridge>
verify_cartridge(const storage::ImmutableBuffer& bytes,
                 const std::vector<CartridgeVersion>& catalog,
                 const std::string& expected_version_id, std::string display_name);
[[nodiscard]] Result<std::monostate>
index_verified_source(const std::shared_ptr<VerifiedSource>& owner);

[[nodiscard]] Result<VerifiedCartridge>
verify_cartridge_selection(const storage::ImmutableBuffer& bytes,
                           const std::vector<CartridgeVersion>& catalog,
                           std::optional<std::string> expected_version_id, std::string display_name,
                           const std::string& format, std::optional<std::string> zip_entry,
                           const std::shared_ptr<storage::ByteAccounting>& accounting = nullptr);

// The digest is computed only when compute_digest is set: read_file
// passes false so plain reads never hash bytes nobody keeps.
[[nodiscard]] Result<FileInspection>
inspect_file(const SourceOwner& source, std::uint32_t file_id,
             std::shared_ptr<storage::ByteAccounting> accounting = nullptr,
             bool compute_digest = true);
// Session-cached SHA-1 of one cartridge file, hashed over the pinned
// cartridge bytes with no copy.
[[nodiscard]] Result<std::string> file_sha1(const SourceOwner& source, std::uint32_t file_id);
[[nodiscard]] Result<storage::ImmutableBuffer>
read_file(const SourceOwner& source, const std::string& path,
          std::shared_ptr<storage::ByteAccounting> accounting = nullptr);
[[nodiscard]] Result<std::uint32_t> file_id_for_path(const SourceOwner& source,
                                                     std::string_view path);
[[nodiscard]] Result<OverlayInfo> overlay_info(const SourceOwner& source, std::string_view cpu,
                                               std::uint32_t overlay_id);
[[nodiscard]] Result<storage::ImmutableBuffer>
read_overlay(const SourceOwner& source, std::string_view cpu, std::uint32_t overlay_id,
             std::shared_ptr<storage::ByteAccounting> accounting = nullptr);
[[nodiscard]] Result<std::shared_ptr<const NarcDirectory>> inspect_narc(const SourceOwner& source,
                                                                        std::uint32_t file_id);
[[nodiscard]] Result<std::shared_ptr<const NarcDirectory>> inspect_narc(const SourceOwner& source,
                                                                        const std::string& path);
[[nodiscard]] Result<SourceInspectionResult>
inspect_source(const SourceOwner& source, const SourceInspectionQuery& query,
               std::shared_ptr<storage::ByteAccounting> accounting = nullptr);
[[nodiscard]] Result<storage::ImmutableBuffer>
read_narc_member(const SourceOwner& source, std::uint32_t file_id, std::uint32_t member_id,
                 std::shared_ptr<storage::ByteAccounting> accounting = nullptr);
[[nodiscard]] Result<storage::ImmutableBuffer>
read_narc_member(const SourceOwner& source, const std::string& path, std::uint32_t member_id,
                 std::shared_ptr<storage::ByteAccounting> accounting = nullptr);

} // namespace portemon::runtime::rom
