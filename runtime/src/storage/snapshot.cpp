#include "runtime/src/storage/snapshot.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"

#include <json.hpp>

#include <algorithm>
#include <cassert>
#include <exception>
#include <limits>
#include <map>
#include <set>
#include <string_view>
#include <utility>

namespace portemon::runtime::storage {
namespace {

Error malformed(const char* context) { return Error{ErrorCode::codec, context}; }
using codec::ZipMember;
using Json = nlohmann::json;

bool exact_unsigned(const Json& value, std::uint64_t maximum, std::uint64_t& result) {
    if (value.is_number_unsigned()) {
        result = value.get<std::uint64_t>();
    } else if (value.is_number_integer()) {
        const std::int64_t signed_value = value.get<std::int64_t>();
        if (signed_value < 0)
            return false;
        result = static_cast<std::uint64_t>(signed_value);
    } else {
        return false;
    }
    return result <= maximum;
}

bool exact_fields(const Json& value, std::initializer_list<std::string_view> fields) {
    if (!value.is_object() || value.size() != fields.size())
        return false;
    for (const std::string_view field : fields) {
        if (!value.contains(field))
            return false;
    }
    return true;
}

const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
}

std::string json_string(std::string_view value) {
    std::string result{"\""};
    for (const char raw_character : value) {
        const auto character = static_cast<unsigned char>(raw_character);
        if (character == '"' || character == '\\') {
            result.push_back('\\');
            result.push_back(static_cast<char>(character));
        } else if (character < 0x20U) {
            constexpr char digits[] = "0123456789abcdef";
            result.append("\\u00");
            result.push_back(digits[character >> 4U]);
            result.push_back(digits[character & 0x0fU]);
        } else {
            result.push_back(static_cast<char>(character));
        }
    }
    result.push_back('"');
    return result;
}

std::uint32_t checksum(std::string_view value) noexcept {
    return codec::crc32(std::as_bytes(std::span(value.data(), value.size())));
}

std::uint32_t checksum(std::span<const std::byte> value) noexcept { return codec::crc32(value); }

Result<ImmutableBuffer> immutable(std::span<const std::byte> bytes,
                                  const std::shared_ptr<ByteAccounting>& accounting) {
    auto created = BufferBuilder::create(bytes.size(), accounting, ByteCategory::snapshot_extra);
    if (!created)
        return Result<ImmutableBuffer>::failure(created.error());
    BufferBuilder builder = std::move(created).value();
    auto appended = builder.append(bytes);
    if (!appended)
        return Result<ImmutableBuffer>::failure(appended.error());
    return std::move(builder).seal();
}

std::string json_job_ref(const producer::JobRef& ref) {
    return "{\"family\":" + json_string(ref.family) + ",\"selector\":" + json_string(ref.selector) +
           "}";
}

std::string json_job_refs(const std::vector<producer::JobRef>& refs) {
    std::string result = "[";
    for (std::size_t index = 0; index < refs.size(); ++index) {
        if (index != 0)
            result.push_back(',');
        result += json_job_ref(refs[index]);
    }
    result.push_back(']');
    return result;
}

std::size_t snapshot_fact_count(const SnapshotCut& cut) noexcept {
    return cut.fact_owners.empty() ? cut.facts.size() : cut.fact_owners.size();
}

bool add_capacity(std::size_t& total, std::size_t count, std::size_t element_size) noexcept {
    if (count != 0 && element_size > std::numeric_limits<std::size_t>::max() / count)
        return false;
    const std::size_t bytes = count * element_size;
    if (bytes > std::numeric_limits<std::size_t>::max() - total)
        return false;
    total += bytes;
    return true;
}

bool add_string_capacity(std::size_t& total, const std::string& value) noexcept {
    return add_capacity(total, value.capacity(), sizeof(char));
}

bool add_job_capacity(std::size_t& total, const producer::JobRef& job) noexcept {
    return add_string_capacity(total, job.family) && add_string_capacity(total, job.selector);
}

bool retained_snapshot_capacity(const SnapshotCut& cut, std::size_t& total) noexcept {
    if (!add_string_capacity(total, cut.identity.version_id) ||
        !add_string_capacity(total, cut.identity.rom_sha1) ||
        !add_string_capacity(total, cut.identity.asset_revision) ||
        !add_string_capacity(total, cut.identity.script_api) ||
        !add_string_capacity(total, cut.identity.producer_id) ||
        !add_string_capacity(total, cut.identity.generation_id) ||
        !add_capacity(total, cut.entries.capacity(), sizeof(StoreEntry)) ||
        !add_capacity(total, cut.facts.capacity(), sizeof(ArtifactFact)) ||
        !add_capacity(total, cut.fact_owners.capacity(),
                      sizeof(std::shared_ptr<const ArtifactFact>)))
        return false;
    for (const StoreEntry& entry : cut.entries) {
        if (!add_string_capacity(total, entry.path))
            return false;
    }
    for (const ArtifactFact& fact : cut.facts) {
        if (!add_job_capacity(total, fact.job) ||
            !add_capacity(total, fact.depends.capacity(), sizeof(producer::JobRef)) ||
            !add_capacity(total, fact.paths.capacity(), sizeof(std::string)))
            return false;
        for (const producer::JobRef& dependency : fact.depends) {
            if (!add_job_capacity(total, dependency))
                return false;
        }
        for (const std::string& path : fact.paths) {
            if (!add_string_capacity(total, path))
                return false;
        }
    }
    if (cut.scopes) {
        if (!add_capacity(total, cut.scopes->milestones.capacity(),
                          sizeof(decltype(cut.scopes->milestones)::value_type)) ||
            !add_capacity(total, cut.scopes->complete.capacity(), sizeof(producer::JobRef)))
            return false;
        for (const auto& [name, roots] : cut.scopes->milestones) {
            if (!add_string_capacity(total, name) ||
                !add_capacity(total, roots.capacity(), sizeof(producer::JobRef)))
                return false;
            for (const producer::JobRef& root : roots) {
                if (!add_job_capacity(total, root))
                    return false;
            }
        }
        for (const producer::JobRef& root : cut.scopes->complete) {
            if (!add_job_capacity(total, root))
                return false;
        }
    }
    return !cut.first_play_scope || add_string_capacity(total, *cut.first_play_scope);
}

const ArtifactFact& snapshot_fact(const SnapshotCut& cut, std::size_t index) noexcept {
    return cut.fact_owners.empty() ? cut.facts[index] : *cut.fact_owners[index];
}

std::string snapshot_manifest(const SnapshotCut& cut,
                              const std::vector<std::uint64_t>& local_offsets) {
    std::string manifest = "{\"schema\":\"portemon-cache-zip-v3\",\"identity\":{";
    manifest += "\"schema\":" + std::to_string(cut.identity.schema) +
                ",\"versionId\":" + json_string(cut.identity.version_id) +
                ",\"romSha1\":" + json_string(cut.identity.rom_sha1) +
                ",\"assetRevision\":" + json_string(cut.identity.asset_revision) +
                ",\"scriptApi\":" + json_string(cut.identity.script_api) +
                ",\"producerId\":" + json_string(cut.identity.producer_id) +
                ",\"generationId\":" + json_string(cut.identity.generation_id) +
                "},\"revision\":" + std::to_string(cut.revision) + ",\"entries\":[";
    for (std::size_t index = 0; index < cut.entries.size(); ++index) {
        const StoreEntry& entry = cut.entries[index];
        if (index != 0)
            manifest.push_back(',');
        manifest +=
            "{\"path\":" + json_string(entry.path) +
            ",\"size\":" + std::to_string(entry.blob.logical_size) +
            ",\"method\":" + std::to_string(entry.blob.method) +
            ",\"packedSize\":" + std::to_string(entry.blob.buffer->size()) +
            ",\"unsignedCrc32\":" + std::to_string(entry.blob.crc32) +
            ",\"localHeaderOffset\":" + std::to_string(local_offsets[index]) +
            ",\"compressedSha256\":" + json_string(codec::sha256_hex(entry.blob.buffer->bytes())) +
            "}";
    }
    manifest += "],\"artifacts\":[";
    for (std::size_t index = 0; index < snapshot_fact_count(cut); ++index) {
        const ArtifactFact& fact = snapshot_fact(cut, index);
        if (index != 0)
            manifest.push_back(',');
        manifest += "{\"job\":{" + std::string("\"family\":") + json_string(fact.job.family) +
                    ",\"selector\":" + json_string(fact.job.selector) + "},\"dependencies\":[";
        for (std::size_t dependency = 0; dependency < fact.depends.size(); ++dependency) {
            if (dependency != 0)
                manifest.push_back(',');
            manifest += "{\"family\":" + json_string(fact.depends[dependency].family) +
                        ",\"selector\":" + json_string(fact.depends[dependency].selector) + "}";
        }
        manifest += "],\"files\":[";
        for (std::size_t file = 0; file < fact.paths.size(); ++file) {
            const auto entry = std::find_if(cut.entries.begin(), cut.entries.end(),
                                            [&fact, file](const StoreEntry& candidate) {
                                                return candidate.path == fact.paths[file];
                                            });
            assert(entry != cut.entries.end());
            if (file != 0)
                manifest.push_back(',');
            manifest += std::to_string(static_cast<std::size_t>(entry - cut.entries.begin()));
        }
        manifest += "],\"result\":null}";
    }
    manifest += "],\"scopes\":";
    if (!cut.scopes) {
        manifest += "null";
    } else {
        manifest += "{\"milestones\":[";
        for (std::size_t index = 0; index < cut.scopes->milestones.size(); ++index) {
            if (index != 0)
                manifest.push_back(',');
            const auto& [name, roots] = cut.scopes->milestones[index];
            manifest +=
                "{\"name\":" + json_string(name) + ",\"roots\":" + json_job_refs(roots) + "}";
        }
        manifest += "],\"complete\":" + json_job_refs(cut.scopes->complete) + "}";
    }
    manifest += ",\"recordedFirstPlayScope\":";
    manifest += cut.first_play_scope ? json_string(*cut.first_play_scope) : "null";
    manifest.push_back('}');
    return manifest;
}

std::vector<std::uint64_t> snapshot_local_offsets(const SnapshotCut& cut,
                                                  std::size_t manifest_size) {
    std::vector<std::uint64_t> offsets(cut.entries.size());
    std::uint64_t offset = 30U + std::string_view("cache-index.json").size() + manifest_size;
    for (std::size_t index = 0; index < cut.entries.size(); ++index) {
        offsets[index] = offset;
        offset += 30U + cut.entries[index].path.size() + cut.entries[index].blob.buffer->size();
    }
    return offsets;
}

} // namespace

SnapshotCursor::SnapshotCursor(SnapshotCut cut, std::shared_ptr<ByteAccounting> accounting)
    : cut_(std::move(cut)), accounting_(std::move(accounting)) {
    if (cut_.store_owner != nullptr) {
        cut_.revision = cut_.store_owner->revision;
        cut_.entries.reserve(cut_.store_owner->entries.size());
        cut_.fact_owners.reserve(cut_.store_owner->facts.size());
        for (const auto& [_, entry] : cut_.store_owner->entries)
            cut_.entries.push_back(entry);
        for (const auto& [_, fact] : cut_.store_owner->facts)
            cut_.fact_owners.push_back(fact);
    }
    std::sort(
        cut_.entries.begin(), cut_.entries.end(),
        [](const StoreEntry& left, const StoreEntry& right) { return left.path < right.path; });
    std::sort(
        cut_.facts.begin(), cut_.facts.end(),
        [](const ArtifactFact& left, const ArtifactFact& right) { return left.job < right.job; });
    std::sort(cut_.fact_owners.begin(), cut_.fact_owners.end(),
              [](const auto& left, const auto& right) { return left->job < right->job; });
    if (!retained_snapshot_capacity(cut_, retained_capacity_))
        throw std::bad_alloc();
    std::vector<std::uint64_t> offsets(cut_.entries.size());
    for (std::size_t attempt = 0; attempt < 8; ++attempt) {
        manifest_ = snapshot_manifest(cut_, offsets);
        const auto updated = snapshot_local_offsets(cut_, manifest_.size());
        if (updated == offsets)
            break;
        offsets = updated;
    }
    if (snapshot_local_offsets(cut_, manifest_.size()) != offsets)
        manifest_ = snapshot_manifest(cut_, offsets);
    if (snapshot_local_offsets(cut_, manifest_.size()) != offsets || !charge_stream_capacity())
        throw std::bad_alloc();
}

SnapshotCursor::~SnapshotCursor() {
    if (accounting_ != nullptr && extra_capacity_ != 0)
        accounting_->release(ByteCategory::snapshot_extra, extra_capacity_);
}

bool SnapshotCursor::charge_extra(std::size_t capacity) noexcept {
    if (capacity < extra_capacity_ || capacity > std::numeric_limits<std::uint64_t>::max())
        return false;
    const auto requested = static_cast<std::uint64_t>(capacity);
    if (accounting_ != nullptr &&
        !accounting_->acquire(ByteCategory::snapshot_extra, requested - extra_capacity_))
        return false;
    extra_capacity_ = requested;
    return true;
}

bool SnapshotCursor::charge_stream_capacity() noexcept {
    std::size_t capacity = retained_capacity_;
    return add_capacity(capacity, manifest_.capacity(), sizeof(char)) &&
           add_capacity(capacity, central_directory_.capacity(), sizeof(std::byte)) &&
           add_capacity(capacity, local_offsets_.capacity(), sizeof(std::uint32_t)) &&
           charge_extra(capacity);
}

Result<producer::StreamChunk> SnapshotCursor::owned_chunk(std::vector<std::byte> bytes,
                                                          std::size_t maximum_bytes) {
    if (pending_ == nullptr) {
        auto created = immutable(bytes, accounting_);
        if (!created)
            return Result<producer::StreamChunk>::failure(created.error());
        pending_ = std::move(created).value();
        pending_offset_ = 0;
    }
    const auto all = pending_->bytes();
    const std::size_t length = std::min(maximum_bytes, all.size() - pending_offset_);
    const auto span = all.subspan(pending_offset_, length);
    const ImmutableBuffer owner = pending_;
    pending_offset_ += length;
    archive_offset_ += length;
    if (pending_offset_ == all.size()) {
        pending_.reset();
        pending_offset_ = 0;
    }
    return Result<producer::StreamChunk>::success(producer::StreamChunk{owner, span, false});
}

Result<producer::StreamChunk> SnapshotCursor::next(std::size_t maximum_bytes) {
    if (maximum_bytes == 0) {
        return Result<producer::StreamChunk>::failure(
            Error{ErrorCode::invalid_input, "snapshot chunk size must be positive"});
    }
    if (pending_ != nullptr)
        return owned_chunk({}, maximum_bytes);
    const std::size_t members = cut_.entries.size() + 1;
    if (members > 65534 || manifest_.size() > std::numeric_limits<std::uint32_t>::max()) {
        return Result<producer::StreamChunk>::failure(
            Error{ErrorCode::overflow, "snapshot exceeds ZIP32 member limits"});
    }
    while (true) {
        if (stage_ == Stage::manifest_header || stage_ == Stage::entry_header) {
            if (stage_ == Stage::manifest_header) {
                if (archive_offset_ > std::numeric_limits<std::uint32_t>::max()) {
                    return Result<producer::StreamChunk>::failure(
                        Error{ErrorCode::overflow, "snapshot offset exceeds ZIP32"});
                }
                local_offsets_.push_back(static_cast<std::uint32_t>(archive_offset_));
                if (!charge_stream_capacity())
                    return Result<producer::StreamChunk>::failure(
                        Error{ErrorCode::overflow, "snapshot accounting overflow"});
                const ZipMember member{
                    "cache-index.json", static_cast<std::uint32_t>(manifest_.size()),
                    static_cast<std::uint32_t>(manifest_.size()), 0, checksum(manifest_)};
                std::vector<std::byte> header;
                codec::append_zip_local_header(header, member);
                stage_ = Stage::manifest_body;
                return owned_chunk(std::move(header), maximum_bytes);
            }
            const StoreEntry& entry = cut_.entries[member_index_];
            if (entry.blob.buffer == nullptr || entry.blob.buffer->size() > UINT32_MAX ||
                entry.blob.logical_size > UINT32_MAX || entry.path.size() > UINT16_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot asset exceeds ZIP32 limits"});
            }
            if (archive_offset_ > UINT32_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot offset exceeds ZIP32"});
            }
            local_offsets_.push_back(static_cast<std::uint32_t>(archive_offset_));
            if (!charge_stream_capacity())
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot accounting overflow"});
            const ZipMember member{entry.path, static_cast<std::uint32_t>(entry.blob.logical_size),
                                   static_cast<std::uint32_t>(entry.blob.buffer->size()),
                                   static_cast<std::uint16_t>(entry.blob.method), entry.blob.crc32};
            std::vector<std::byte> header;
            codec::append_zip_local_header(header, member);
            stage_ = Stage::entry_body;
            body_offset_ = 0;
            return owned_chunk(std::move(header), maximum_bytes);
        }
        if (stage_ == Stage::manifest_body) {
            const auto bytes = std::as_bytes(std::span(manifest_.data(), manifest_.size()));
            auto created = immutable(bytes, accounting_);
            if (!created)
                return Result<producer::StreamChunk>::failure(created.error());
            pending_ = std::move(created).value();
            stage_ = cut_.entries.empty() ? Stage::central_directory : Stage::entry_header;
            return owned_chunk({}, maximum_bytes);
        }
        if (stage_ == Stage::entry_body) {
            const StoreEntry& entry = cut_.entries[member_index_];
            const auto bytes = entry.blob.buffer->bytes();
            const std::size_t length = std::min(maximum_bytes, bytes.size() - body_offset_);
            const auto span = bytes.subspan(body_offset_, length);
            const ImmutableBuffer owner = entry.blob.buffer;
            body_offset_ += length;
            archive_offset_ += length;
            if (body_offset_ == bytes.size()) {
                ++member_index_;
                stage_ = member_index_ == cut_.entries.size() ? Stage::central_directory
                                                              : Stage::entry_header;
            }
            return Result<producer::StreamChunk>::success(
                producer::StreamChunk{owner, span, false});
        }
        if (stage_ == Stage::central_directory) {
            if (archive_offset_ > UINT32_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot central directory exceeds ZIP32"});
            }
            central_offset_ = static_cast<std::size_t>(archive_offset_);
            const ZipMember index{"cache-index.json", static_cast<std::uint32_t>(manifest_.size()),
                                  static_cast<std::uint32_t>(manifest_.size()), 0,
                                  checksum(manifest_)};
            codec::append_zip_central_header(central_directory_, index, local_offsets_[0]);
            for (std::size_t index_number = 0; index_number < cut_.entries.size(); ++index_number) {
                const StoreEntry& entry = cut_.entries[index_number];
                const ZipMember member{
                    entry.path, static_cast<std::uint32_t>(entry.blob.logical_size),
                    static_cast<std::uint32_t>(entry.blob.buffer->size()),
                    static_cast<std::uint16_t>(entry.blob.method), entry.blob.crc32};
                codec::append_zip_central_header(central_directory_, member,
                                                 local_offsets_[index_number + 1]);
            }
            stage_ = Stage::end_record;
            if (!charge_stream_capacity())
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot accounting overflow"});
            auto created = immutable(central_directory_, accounting_);
            if (!created)
                return Result<producer::StreamChunk>::failure(created.error());
            pending_ = std::move(created).value();
            return owned_chunk({}, maximum_bytes);
        }
        if (stage_ == Stage::end_record) {
            const std::size_t central_size = central_directory_.size();
            if (central_size > UINT32_MAX || central_offset_ > UINT32_MAX) {
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot central directory exceeds ZIP32"});
            }
            std::vector<std::byte> record;
            codec::append_zip_end_record(record, static_cast<std::uint16_t>(members),
                                         static_cast<std::uint32_t>(central_size),
                                         static_cast<std::uint32_t>(central_offset_));
            stage_ = Stage::done;
            return owned_chunk(std::move(record), maximum_bytes);
        }
        return Result<producer::StreamChunk>::success(producer::StreamChunk{nullptr, {}, true});
    }
}

// NOLINTNEXTLINE(performance-unnecessary-value-param): this operation consumes the archive owner.
Result<HydratedCandidate> hydrate_candidate(ImmutableBuffer archive,
                                            const producer::GenerationIdentity& expected_identity,
                                            const std::shared_ptr<ByteAccounting>& accounting) {
    if (archive == nullptr || archive->size() < 22) {
        return Result<HydratedCandidate>::failure(malformed("snapshot archive is truncated"));
    }
    try {
        const std::span<const std::byte> bytes = archive->bytes();
        const std::size_t search_start = bytes.size() > 65557 ? bytes.size() - 65557 : 0;
        std::optional<std::size_t> end_offset;
        for (std::size_t offset = bytes.size() - 22;; --offset) {
            if (codec::read_zip_u32(bytes, offset) == 0x06054b50U) {
                end_offset = offset;
                break;
            }
            if (offset == search_start)
                break;
        }
        if (!end_offset)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot ZIP end record is missing"));
        const std::size_t end = *end_offset;
        if (codec::read_zip_u16(bytes, end + 4) != 0 || codec::read_zip_u16(bytes, end + 6) != 0 ||
            codec::read_zip_u16(bytes, end + 8) != codec::read_zip_u16(bytes, end + 10) ||
            codec::read_zip_u16(bytes, end + 20) != 0 || end + 22 != bytes.size()) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot ZIP end record is unsupported"));
        }
        const std::size_t member_count = codec::read_zip_u16(bytes, end + 10);
        const std::size_t directory_size = codec::read_zip_u32(bytes, end + 12);
        const std::size_t directory_offset = codec::read_zip_u32(bytes, end + 16);
        if (directory_offset > end || directory_size > end - directory_offset ||
            directory_offset + directory_size != end) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot central directory range is invalid"));
        }
        struct Member final {
            std::uint32_t crc;
            std::uint32_t packed_size;
            std::uint32_t logical_size;
            std::uint16_t method;
            std::size_t local_header_offset;
            std::size_t body_offset;
        };
        std::map<std::string, Member> members;
        std::size_t cursor = directory_offset;
        for (std::size_t member_index = 0; member_index < member_count; ++member_index) {
            if (cursor > end || end - cursor < 46 ||
                codec::read_zip_u32(bytes, cursor) != 0x02014b50U) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot central directory entry is invalid"));
            }
            const std::uint16_t method = codec::read_zip_u16(bytes, cursor + 10);
            const std::uint32_t crc = codec::read_zip_u32(bytes, cursor + 16);
            const std::uint32_t packed_size = codec::read_zip_u32(bytes, cursor + 20);
            const std::uint32_t logical_size = codec::read_zip_u32(bytes, cursor + 24);
            const std::size_t name_size = codec::read_zip_u16(bytes, cursor + 28);
            const std::size_t extra_size = codec::read_zip_u16(bytes, cursor + 30);
            const std::size_t comment_size = codec::read_zip_u16(bytes, cursor + 32);
            const std::uint16_t disk_start = codec::read_zip_u16(bytes, cursor + 34);
            const std::size_t local_offset = codec::read_zip_u32(bytes, cursor + 42);
            const std::size_t record_size = 46 + name_size + extra_size + comment_size;
            const std::uint16_t flags = codec::read_zip_u16(bytes, cursor + 8);
            if (record_size > end - cursor || (method != 0 && method != 8) || flags != 0 ||
                disk_start != 0) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot member metadata is invalid"));
            }
            const auto* name_data = as_chars(bytes.data() + cursor + 46);
            std::string name(name_data, name_size);
            if (local_offset > directory_offset || directory_offset - local_offset < 30 ||
                codec::read_zip_u32(bytes, local_offset) != 0x04034b50U ||
                codec::read_zip_u16(bytes, local_offset + 6) != flags ||
                (codec::read_zip_u16(bytes, local_offset + 6) & (1U | 8U)) != 0 ||
                codec::read_zip_u16(bytes, local_offset + 8) != method ||
                codec::read_zip_u32(bytes, local_offset + 14) != crc ||
                codec::read_zip_u32(bytes, local_offset + 18) != packed_size ||
                codec::read_zip_u32(bytes, local_offset + 22) != logical_size) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot local member header is invalid"));
            }
            const std::size_t local_name_size = codec::read_zip_u16(bytes, local_offset + 26);
            const std::size_t local_extra_size = codec::read_zip_u16(bytes, local_offset + 28);
            if (local_name_size != name_size ||
                local_name_size + local_extra_size > directory_offset - local_offset - 30 ||
                packed_size >
                    directory_offset - local_offset - 30 - local_name_size - local_extra_size ||
                std::string(as_chars(bytes.data() + local_offset + 30), name_size) != name) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot member bounds are invalid"));
            }
            const std::size_t body_offset = local_offset + 30 + local_name_size + local_extra_size;
            if (!members
                     .emplace(std::move(name), Member{crc, packed_size, logical_size, method,
                                                      local_offset, body_offset})
                     .second) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot contains duplicate members"));
            }
            cursor += record_size;
        }
        if (cursor != end || members.size() != member_count) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot central directory size is inconsistent"));
        }
        const auto manifest_member = members.find("cache-index.json");
        if (manifest_member == members.end() || manifest_member->second.method != 0) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest is missing or compressed"));
        }
        const Member& manifest_info = manifest_member->second;
        const auto manifest_bytes =
            bytes.subspan(manifest_info.body_offset, manifest_info.packed_size);
        if (checksum(manifest_bytes) != manifest_info.crc) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest checksum is invalid"));
        }
        const std::string manifest(as_chars(manifest_bytes.data()), manifest_bytes.size());
        bool duplicate_key = false;
        bool depth_exceeded = false;
        std::vector<std::set<std::string>> object_keys;
        const auto callback = [&duplicate_key, &depth_exceeded,
                               &object_keys](int depth, Json::parse_event_t event, Json& parsed) {
            if (depth > 64) {
                depth_exceeded = true;
                return false;
            }
            if (event == Json::parse_event_t::object_start) {
                object_keys.emplace_back();
            } else if (event == Json::parse_event_t::key) {
                if (object_keys.empty() ||
                    !object_keys.back().insert(parsed.get<std::string>()).second)
                    duplicate_key = true;
            } else if (event == Json::parse_event_t::object_end && !object_keys.empty()) {
                object_keys.pop_back();
            }
            return true;
        };
        const Json document = Json::parse(manifest, callback);
        if (depth_exceeded)
            return Result<HydratedCandidate>::failure(malformed("snapshot manifest is too deep"));
        if (duplicate_key)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest contains a duplicate key"));
        if (!exact_fields(document, {"schema", "identity", "revision", "entries", "artifacts",
                                     "scopes", "recordedFirstPlayScope"}) ||
            document.at("schema") != "portemon-cache-zip-v3") {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest schema is invalid"));
        }
        const Json& identity = document.at("identity");
        std::uint64_t identity_schema = 0;
        if (!exact_fields(identity, {"schema", "versionId", "romSha1", "assetRevision", "scriptApi",
                                     "producerId", "generationId"}) ||
            !exact_unsigned(identity.at("schema"), 3, identity_schema) || identity_schema != 3 ||
            !identity.at("versionId").is_string() || !identity.at("romSha1").is_string() ||
            !identity.at("assetRevision").is_string() || !identity.at("scriptApi").is_string() ||
            !identity.at("producerId").is_string() || !identity.at("generationId").is_string() ||
            identity.at("schema") != expected_identity.schema ||
            identity.at("versionId") != expected_identity.version_id ||
            identity.at("romSha1") != expected_identity.rom_sha1 ||
            identity.at("assetRevision") != expected_identity.asset_revision ||
            identity.at("scriptApi") != expected_identity.script_api ||
            identity.at("producerId") != expected_identity.producer_id ||
            identity.at("generationId") != expected_identity.generation_id) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot identity does not match"));
        }
        std::uint64_t revision = 0;
        constexpr std::uint64_t maximum_exact_integer = (std::uint64_t{1} << 53U) - 1U;
        if (!exact_unsigned(document.at("revision"), maximum_exact_integer, revision))
            return Result<HydratedCandidate>::failure(
                malformed("snapshot revision is not an exact nonnegative integer"));
        const Json& entry_records = document.at("entries");
        const Json& artifact_records = document.at("artifacts");
        if (!entry_records.is_array() || !artifact_records.is_array()) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot manifest arrays are invalid"));
        }
        std::map<std::string, StoreEntry> entries;
        std::vector<std::string> entry_paths;
        entry_paths.reserve(entry_records.size());
        for (const Json& record : entry_records) {
            if (!exact_fields(record, {"path", "size", "method", "packedSize", "unsignedCrc32",
                                       "localHeaderOffset", "compressedSha256"}) ||
                !record.at("path").is_string() || !record.at("compressedSha256").is_string()) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry record is invalid"));
            }
            const std::string path = record.at("path").get<std::string>();
            const auto member = members.find(path);
            std::uint64_t logical_size = 0;
            std::uint64_t method_number = 0;
            std::uint64_t packed_size = 0;
            std::uint64_t crc_number = 0;
            std::uint64_t local_header_offset = 0;
            constexpr std::uint64_t zip32_max = UINT32_MAX;
            if (!exact_unsigned(record.at("size"), zip32_max, logical_size) ||
                !exact_unsigned(record.at("method"), zip32_max, method_number) ||
                !exact_unsigned(record.at("packedSize"), zip32_max, packed_size) ||
                !exact_unsigned(record.at("unsignedCrc32"), zip32_max, crc_number) ||
                !exact_unsigned(record.at("localHeaderOffset"), zip32_max, local_header_offset) ||
                (method_number != 0 && method_number != 8))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry integer fields are invalid"));
            const auto method = static_cast<std::uint32_t>(method_number);
            const auto crc = static_cast<std::uint32_t>(crc_number);
            const std::string compressed_sha256 = record.at("compressedSha256").get<std::string>();
            if (member == members.end() || member->second.method != method ||
                member->second.logical_size != logical_size ||
                member->second.packed_size != packed_size || member->second.crc != crc ||
                member->second.local_header_offset != local_header_offset || method > 8 ||
                entries.contains(path)) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry metadata does not match ZIP"));
            }
            auto body_builder = BufferBuilder::create(static_cast<std::size_t>(packed_size),
                                                      accounting, ByteCategory::prepared);
            if (!body_builder)
                return Result<HydratedCandidate>::failure(body_builder.error());
            BufferBuilder body = std::move(body_builder).value();
            auto appended = body.append(
                bytes.subspan(member->second.body_offset, static_cast<std::size_t>(packed_size)));
            if (!appended)
                return Result<HydratedCandidate>::failure(appended.error());
            auto sealed = std::move(body).seal();
            if (!sealed)
                return Result<HydratedCandidate>::failure(sealed.error());
            if (codec::sha256_hex(sealed.value()->bytes()) != compressed_sha256)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot compressed body digest is invalid"));
            StoredBlob blob{std::move(sealed).value(), logical_size, method, crc};
            auto materialized = blob.materialize();
            if (!materialized)
                return Result<HydratedCandidate>::failure(materialized.error());
            entry_paths.push_back(path);
            entries.emplace(path, StoreEntry{path, std::move(blob)});
        }
        if (!std::is_sorted(entry_paths.begin(), entry_paths.end()) ||
            std::adjacent_find(entry_paths.begin(), entry_paths.end()) != entry_paths.end())
            return Result<HydratedCandidate>::failure(
                malformed("snapshot entries are not sorted and unique"));
        if (members.size() != entries.size() + 1) {
            return Result<HydratedCandidate>::failure(malformed("snapshot has unlisted members"));
        }

        GenerationStore store;
        std::set<std::string> referenced_paths;
        std::set<producer::JobRef> known_jobs;
        std::vector<producer::PreparedArtifact> prepared_artifacts;
        prepared_artifacts.reserve(artifact_records.size());
        std::optional<producer::JobRef> previous_job;
        for (const Json& record : artifact_records) {
            if (!record.is_object() || record.size() != 4 || !record.at("result").is_null()) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact record is invalid"));
            }
            const Json& job_record = record.at("job");
            if (!job_record.is_object() || job_record.size() != 2) {
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot job reference is invalid"));
            }
            producer::JobRef job{job_record.at("family").get<std::string>(),
                                 job_record.at("selector").get<std::string>()};
            if (previous_job && !(*previous_job < job))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifacts are not canonically ordered"));
            previous_job = job;
            if (!known_jobs.insert(job).second)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact identity is repeated"));
            std::vector<producer::JobRef> dependencies;
            for (const Json& dependency : record.at("dependencies")) {
                if (!dependency.is_object() || dependency.size() != 2) {
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot dependency is invalid"));
                }
                producer::JobRef ref{dependency.at("family").get<std::string>(),
                                     dependency.at("selector").get<std::string>()};
                dependencies.push_back(std::move(ref));
            }
            if (!std::is_sorted(dependencies.begin(), dependencies.end()) ||
                std::adjacent_find(dependencies.begin(), dependencies.end()) != dependencies.end())
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot dependencies are not sorted and unique"));
            std::vector<producer::PreparedOutput> outputs;
            for (const Json& file : record.at("files")) {
                std::uint64_t file_index = 0;
                if (!exact_unsigned(file, entry_paths.empty() ? 0 : entry_paths.size() - 1U,
                                    file_index))
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file index is invalid"));
                if (file_index >= entry_paths.size())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file index is out of range"));
                const std::string& path = entry_paths[static_cast<std::size_t>(file_index)];
                const auto entry = entries.find(path);
                if (entry == entries.end()) {
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file is missing"));
                }
                referenced_paths.insert(path);
                outputs.push_back(producer::PreparedOutput{path, entry->second.blob});
            }
            prepared_artifacts.push_back(producer::PreparedArtifact{
                std::move(job), std::move(dependencies), std::move(outputs), {}});
        }
        std::vector<bool> committed(prepared_artifacts.size(), false);
        std::size_t committed_count = 0;
        while (committed_count < prepared_artifacts.size()) {
            bool advanced = false;
            for (std::size_t index = 0; index < prepared_artifacts.size(); ++index) {
                if (committed[index])
                    continue;
                auto& artifact = prepared_artifacts[index];
                if (!std::all_of(artifact.depends.begin(), artifact.depends.end(),
                                 [&store, &known_jobs](const producer::JobRef& dependency) {
                                     return known_jobs.contains(dependency) &&
                                            store.lookup(dependency) != nullptr;
                                 }))
                    continue;
                auto installed = store.commit(std::move(artifact));
                if (!installed)
                    return Result<HydratedCandidate>::failure(installed.error());
                committed[index] = true;
                ++committed_count;
                advanced = true;
            }
            if (!advanced)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact dependencies are cyclic or missing"));
        }
        if (referenced_paths.size() != entries.size()) {
            return Result<HydratedCandidate>::failure(
                malformed("snapshot contains an unreferenced body"));
        }
        std::optional<SnapshotCut::Scopes> scopes;
        const Json& scope_record = document.at("scopes");
        if (!scope_record.is_null()) {
            if (!scope_record.is_object() || scope_record.size() != 2 ||
                !scope_record.at("milestones").is_array() ||
                !scope_record.at("complete").is_array())
                return Result<HydratedCandidate>::failure(malformed("snapshot scopes are invalid"));
            scopes.emplace();
            std::set<std::string> names;
            for (const Json& milestone : scope_record.at("milestones")) {
                if (!milestone.is_object() || milestone.size() != 2 ||
                    !milestone.at("roots").is_array())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot milestone is invalid"));
                std::string name = milestone.at("name").get<std::string>();
                if (name.empty() || !names.insert(name).second)
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot milestone name is empty or repeated"));
                std::vector<producer::JobRef> roots;
                for (const Json& root : milestone.at("roots")) {
                    if (!root.is_object() || root.size() != 2)
                        return Result<HydratedCandidate>::failure(
                            malformed("snapshot milestone root is invalid"));
                    roots.push_back(producer::JobRef{root.at("family").get<std::string>(),
                                                     root.at("selector").get<std::string>()});
                }
                if (!std::is_sorted(roots.begin(), roots.end()) ||
                    std::adjacent_find(roots.begin(), roots.end()) != roots.end())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot milestone roots are not canonical"));
                scopes->milestones.emplace_back(std::move(name), std::move(roots));
            }
            for (const Json& root : scope_record.at("complete")) {
                if (!root.is_object() || root.size() != 2)
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot complete root is invalid"));
                scopes->complete.push_back(producer::JobRef{
                    root.at("family").get<std::string>(), root.at("selector").get<std::string>()});
            }
            if (!std::is_sorted(scopes->complete.begin(), scopes->complete.end()) ||
                std::adjacent_find(scopes->complete.begin(), scopes->complete.end()) !=
                    scopes->complete.end() ||
                !std::is_sorted(
                    scopes->milestones.begin(), scopes->milestones.end(),
                    [](const auto& left, const auto& right) { return left.first < right.first; }))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot scopes are not canonical"));
        }
        std::optional<std::string> first_play_scope;
        const Json& first_play_record = document.at("recordedFirstPlayScope");
        if (!first_play_record.is_null()) {
            if (!first_play_record.is_string() || !scopes)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot first-play scope is invalid"));
            first_play_scope = first_play_record.get<std::string>();
            const auto milestone = std::find_if(
                scopes->milestones.begin(), scopes->milestones.end(),
                [&first_play_scope](const auto& item) { return item.first == *first_play_scope; });
            if (milestone == scopes->milestones.end() ||
                !std::all_of(milestone->second.begin(), milestone->second.end(),
                             [&known_jobs](const producer::JobRef& root) {
                                 return known_jobs.contains(root);
                             }))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot first-play scope is not ready"));
        }
        return Result<HydratedCandidate>::success(HydratedCandidate{
            std::move(store), revision, std::move(scopes), std::move(first_play_scope)});
    } catch (const std::bad_alloc&) {
        return Result<HydratedCandidate>::failure(
            Error{ErrorCode::allocation_failed, "could not hydrate snapshot candidate"});
    } catch (const nlohmann::json::exception&) {
        return Result<HydratedCandidate>::failure(malformed("snapshot manifest is malformed"));
    }
}

} // namespace portemon::runtime::storage
