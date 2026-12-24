// Binary snapshot archive: index, packed results, then asset members.
#include "runtime/src/storage/snapshot.hpp"
#include "runtime/src/storage/snapshot_result.hpp"

#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/zip.hpp"

#include <algorithm>
#include <limits>
#include <map>
#include <set>
#include <stdexcept>
#include <utility>

namespace portemon::runtime::storage {
namespace {
using codec::ZipMember;

constexpr std::string_view index_name = "cache-index.bin";
constexpr std::string_view results_name = "results.bin";
constexpr std::uint64_t index_format = 1;

Error malformed(const char* context) { return Error{ErrorCode::codec, context}; }

class IndexWriter final {
  public:
    std::vector<std::byte> bytes;

    void byte(unsigned value) { bytes.push_back(static_cast<std::byte>(value)); }
    void varint(std::uint64_t value) {
        for (; value > 127U; value >>= 7U)
            byte(static_cast<unsigned>(value & 127U) | 128U);
        byte(static_cast<unsigned>(value));
    }
    void boolean(bool value) { byte(value ? 1U : 0U); }
    void text(std::string_view value) {
        varint(value.size());
        for (const char character : value)
            byte(static_cast<unsigned char>(character));
    }
    void job_ref(const producer::JobRef& ref) {
        text(ref.family);
        text(ref.selector);
    }
    void job_refs(const std::vector<producer::JobRef>& refs) {
        varint(refs.size());
        for (const producer::JobRef& ref : refs)
            job_ref(ref);
    }
};

class IndexReader final {
  public:
    explicit IndexReader(std::span<const std::byte> bytes) : bytes_(bytes) {}
    [[nodiscard]] bool done() const { return bytes_.empty(); }

    [[nodiscard]] bool byte(std::uint8_t& value) {
        if (bytes_.empty())
            return false;
        value = std::to_integer<std::uint8_t>(bytes_.front());
        bytes_ = bytes_.subspan(1);
        return true;
    }
    [[nodiscard]] bool varint(std::uint64_t& value) {
        value = 0;
        for (unsigned shift = 0; shift < 64U; shift += 7U) {
            std::uint8_t part = 0;
            if (!byte(part) || (shift == 63U && part > 1U))
                return false;
            value |= static_cast<std::uint64_t>(part & 127U) << shift;
            if (part < 128U)
                return true;
        }
        return false;
    }
    [[nodiscard]] bool boolean(bool& value) {
        std::uint8_t flag = 0;
        if (!byte(flag) || flag > 1U)
            return false;
        value = flag == 1U;
        return true;
    }
    [[nodiscard]] bool text(std::string& value) {
        std::uint64_t size = 0;
        if (!varint(size) || size > bytes_.size())
            return false;
        value.assign(reinterpret_cast<const char*>(bytes_.data()), static_cast<std::size_t>(size));
        bytes_ = bytes_.subspan(static_cast<std::size_t>(size));
        return true;
    }
    [[nodiscard]] bool count(std::uint64_t& value) {
        return varint(value) && value <= bytes_.size() + 1;
    }
    [[nodiscard]] bool job_ref(producer::JobRef& ref) {
        return text(ref.family) && text(ref.selector);
    }

  private:
    std::span<const std::byte> bytes_;
};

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

const char* as_chars(const std::byte* bytes) noexcept {
    return static_cast<const char*>(static_cast<const void*>(bytes));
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

std::vector<std::byte> build_index(const SnapshotCut& cut, const std::vector<StoreEntry>& entries,
                                   const std::vector<std::shared_ptr<const ArtifactFact>>& facts,
                                   const std::vector<std::uint64_t>& result_offsets,
                                   const std::map<std::string, std::uint64_t>& file_index,
                                   const std::map<producer::JobRef, std::uint64_t>& job_index) {
    IndexWriter writer;
    writer.byte('P');
    writer.byte('C');
    writer.byte('I');
    writer.byte('X');
    writer.varint(index_format);
    writer.varint(cut.identity.schema);
    writer.text(cut.identity.version_id);
    writer.text(cut.identity.rom_sha1);
    writer.text(cut.identity.asset_revision);
    writer.text(cut.identity.script_api);
    writer.text(cut.identity.producer_id);
    writer.text(cut.identity.generation_id);
    writer.varint(cut.revision);
    writer.boolean(cut.first_play_scope.has_value());
    if (cut.first_play_scope)
        writer.text(*cut.first_play_scope);
    writer.boolean(cut.scopes.has_value());
    if (cut.scopes) {
        writer.varint(cut.scopes->milestones.size());
        for (const auto& [name, roots] : cut.scopes->milestones) {
            writer.text(name);
            writer.job_refs(roots);
        }
        writer.job_refs(cut.scopes->complete);
    }
    writer.varint(entries.size());
    for (const StoreEntry& entry : entries) {
        writer.text(entry.path);
        writer.varint(entry.blob.logical_size);
        writer.varint(entry.blob.method);
        writer.varint(entry.blob.buffer->size());
        writer.varint(entry.blob.crc32);
        writer.varint(checksum(entry.blob.buffer->bytes()));
    }
    writer.varint(facts.size());
    for (std::size_t index = 0; index < facts.size(); ++index) {
        const ArtifactFact& fact = *facts[index];
        writer.job_ref(fact.job);
        writer.varint(fact.depends.size());
        for (const producer::JobRef& dependency : fact.depends) {
            const auto found = job_index.find(dependency);
            if (found == job_index.end())
                throw std::overflow_error("snapshot dependency is not a committed job");
            writer.varint(found->second);
        }
        writer.varint(fact.paths.size());
        for (const std::string& path : fact.paths) {
            const auto found = file_index.find(path);
            if (found == file_index.end())
                throw std::overflow_error("snapshot fact path has no committed file");
            writer.varint(found->second);
        }
        const EncodedResultBlock& block = fact.encoded_block();
        writer.varint(block.type_index);
        writer.varint(block.method);
        writer.varint(result_offsets[index]);
        writer.varint(block.packed_size);
        writer.varint(block.size);
        writer.varint(block.packed_crc32);
    }
    const std::uint32_t crc = checksum(writer.bytes);
    for (unsigned shift = 0; shift < 32U; shift += 8U)
        writer.byte(static_cast<unsigned>((crc >> shift) & 255U));
    return writer.bytes;
}

struct IndexFile final {
    std::string path;
    std::uint64_t logical_size = 0;
    std::uint64_t method = 0;
    std::uint64_t packed_size = 0;
    std::uint64_t crc32 = 0;
    std::uint64_t packed_crc32 = 0;
};

struct IndexJob final {
    producer::JobRef job;
    std::vector<std::uint64_t> dependencies;
    std::vector<std::uint64_t> files;
    EncodedResultBlock block;
};

struct IndexData final {
    producer::GenerationIdentity identity;
    std::uint64_t revision = 0;
    std::optional<std::string> first_play_scope;
    std::optional<SnapshotCut::Scopes> scopes;
    std::vector<IndexFile> files;
    std::vector<IndexJob> jobs;
};

Result<IndexData> read_index(std::span<const std::byte> bytes) {
    if (bytes.size() < 9)
        return Result<IndexData>::failure(malformed("snapshot index is truncated"));
    const std::uint32_t stored_crc = codec::read_zip_u32(bytes, bytes.size() - 4);
    const auto payload = bytes.subspan(0, bytes.size() - 4);
    if (checksum(payload) != stored_crc)
        return Result<IndexData>::failure(malformed("snapshot index checksum is invalid"));
    IndexReader reader{payload};
    std::uint8_t magic[4] = {};
    for (std::uint8_t& part : magic)
        if (!reader.byte(part))
            return Result<IndexData>::failure(malformed("snapshot index is truncated"));
    if (magic[0] != 'P' || magic[1] != 'C' || magic[2] != 'I' || magic[3] != 'X')
        return Result<IndexData>::failure(malformed("snapshot index magic is invalid"));
    std::uint64_t format = 0;
    if (!reader.varint(format) || format != index_format)
        return Result<IndexData>::failure(malformed("snapshot index format is unsupported"));
    IndexData data;
    std::uint64_t schema = 0;
    if (!reader.varint(schema) || schema > std::numeric_limits<std::uint32_t>::max() ||
        !reader.text(data.identity.version_id) || !reader.text(data.identity.rom_sha1) ||
        !reader.text(data.identity.asset_revision) || !reader.text(data.identity.script_api) ||
        !reader.text(data.identity.producer_id) || !reader.text(data.identity.generation_id))
        return Result<IndexData>::failure(malformed("snapshot index identity is invalid"));
    data.identity.schema = static_cast<std::uint32_t>(schema);
    if (!reader.varint(data.revision))
        return Result<IndexData>::failure(malformed("snapshot index revision is invalid"));
    bool has_first_play = false;
    if (!reader.boolean(has_first_play))
        return Result<IndexData>::failure(malformed("snapshot index record is invalid"));
    if (has_first_play) {
        std::string scope;
        if (!reader.text(scope))
            return Result<IndexData>::failure(malformed("snapshot index record is invalid"));
        data.first_play_scope = std::move(scope);
    }
    bool has_scopes = false;
    if (!reader.boolean(has_scopes))
        return Result<IndexData>::failure(malformed("snapshot index record is invalid"));
    if (has_scopes) {
        data.scopes.emplace();
        std::uint64_t milestones = 0;
        if (!reader.count(milestones))
            return Result<IndexData>::failure(malformed("snapshot index scopes are invalid"));
        for (std::uint64_t index = 0; index < milestones; ++index) {
            std::string name;
            std::uint64_t roots = 0;
            if (!reader.text(name) || !reader.count(roots))
                return Result<IndexData>::failure(malformed("snapshot index scopes are invalid"));
            std::vector<producer::JobRef> refs;
            refs.reserve(static_cast<std::size_t>(roots));
            for (std::uint64_t root = 0; root < roots; ++root) {
                producer::JobRef ref;
                if (!reader.job_ref(ref))
                    return Result<IndexData>::failure(
                        malformed("snapshot index scopes are invalid"));
                refs.push_back(std::move(ref));
            }
            data.scopes->milestones.emplace_back(std::move(name), std::move(refs));
        }
        std::uint64_t complete = 0;
        if (!reader.count(complete))
            return Result<IndexData>::failure(malformed("snapshot index scopes are invalid"));
        data.scopes->complete.reserve(static_cast<std::size_t>(complete));
        for (std::uint64_t root = 0; root < complete; ++root) {
            producer::JobRef ref;
            if (!reader.job_ref(ref))
                return Result<IndexData>::failure(malformed("snapshot index scopes are invalid"));
            data.scopes->complete.push_back(std::move(ref));
        }
    }
    std::uint64_t file_count = 0;
    if (!reader.count(file_count))
        return Result<IndexData>::failure(malformed("snapshot index files are invalid"));
    data.files.reserve(static_cast<std::size_t>(file_count));
    for (std::uint64_t index = 0; index < file_count; ++index) {
        IndexFile file;
        if (!reader.text(file.path) || !reader.varint(file.logical_size) ||
            !reader.varint(file.method) || !reader.varint(file.packed_size) ||
            !reader.varint(file.crc32) || !reader.varint(file.packed_crc32) ||
            file.logical_size > UINT32_MAX || file.packed_size > UINT32_MAX ||
            file.crc32 > UINT32_MAX || file.packed_crc32 > UINT32_MAX ||
            (file.method != 0 && file.method != 8))
            return Result<IndexData>::failure(malformed("snapshot index files are invalid"));
        data.files.push_back(std::move(file));
    }
    std::uint64_t job_count = 0;
    if (!reader.count(job_count))
        return Result<IndexData>::failure(malformed("snapshot index jobs are invalid"));
    data.jobs.reserve(static_cast<std::size_t>(job_count));
    for (std::uint64_t index = 0; index < job_count; ++index) {
        IndexJob job;
        std::uint64_t dependencies = 0;
        std::uint64_t files = 0;
        if (!reader.job_ref(job.job) || !reader.count(dependencies))
            return Result<IndexData>::failure(malformed("snapshot index jobs are invalid"));
        job.dependencies.reserve(static_cast<std::size_t>(dependencies));
        for (std::uint64_t dependency = 0; dependency < dependencies; ++dependency) {
            std::uint64_t value = 0;
            if (!reader.varint(value))
                return Result<IndexData>::failure(malformed("snapshot index jobs are invalid"));
            job.dependencies.push_back(value);
        }
        if (!reader.count(files))
            return Result<IndexData>::failure(malformed("snapshot index jobs are invalid"));
        job.files.reserve(static_cast<std::size_t>(files));
        for (std::uint64_t file = 0; file < files; ++file) {
            std::uint64_t value = 0;
            if (!reader.varint(value))
                return Result<IndexData>::failure(malformed("snapshot index jobs are invalid"));
            job.files.push_back(value);
        }
        std::uint64_t type_index = 0;
        std::uint64_t method = 0;
        std::uint64_t packed_crc32 = 0;
        if (!reader.varint(type_index) || !reader.varint(method) ||
            !reader.varint(job.block.offset) || !reader.varint(job.block.packed_size) ||
            !reader.varint(job.block.size) || !reader.varint(packed_crc32) || type_index > 65535U ||
            method > 8U || packed_crc32 > UINT32_MAX)
            return Result<IndexData>::failure(malformed("snapshot index jobs are invalid"));
        job.block.method = static_cast<std::uint32_t>(method);
        job.block.type_index = static_cast<std::uint32_t>(type_index);
        job.block.packed_crc32 = static_cast<std::uint32_t>(packed_crc32);
        data.jobs.push_back(std::move(job));
    }
    if (!reader.done())
        return Result<IndexData>::failure(malformed("snapshot index has trailing bytes"));
    return Result<IndexData>::success(std::move(data));
}

struct ZipMemberInfo final {
    std::uint32_t crc = 0;
    std::uint32_t packed_size = 0;
    std::uint32_t logical_size = 0;
    std::uint16_t method = 0;
    std::size_t body_offset = 0;
};

Result<std::map<std::string, ZipMemberInfo>> read_zip_members(std::span<const std::byte> bytes,
                                                              std::size_t& directory_offset) {
    using ResultType = Result<std::map<std::string, ZipMemberInfo>>;
    if (bytes.size() < 22)
        return ResultType::failure(malformed("snapshot archive is truncated"));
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
        return ResultType::failure(malformed("snapshot ZIP end record is missing"));
    const std::size_t end = *end_offset;
    if (codec::read_zip_u16(bytes, end + 4) != 0 || codec::read_zip_u16(bytes, end + 6) != 0 ||
        codec::read_zip_u16(bytes, end + 8) != codec::read_zip_u16(bytes, end + 10) ||
        codec::read_zip_u16(bytes, end + 20) != 0 || end + 22 != bytes.size())
        return ResultType::failure(malformed("snapshot ZIP end record is unsupported"));
    const std::size_t member_count = codec::read_zip_u16(bytes, end + 10);
    const std::size_t directory_size = codec::read_zip_u32(bytes, end + 12);
    directory_offset = codec::read_zip_u32(bytes, end + 16);
    if (directory_offset > end || directory_size > end - directory_offset ||
        directory_offset + directory_size != end)
        return ResultType::failure(malformed("snapshot central directory range is invalid"));
    std::map<std::string, ZipMemberInfo> members;
    std::size_t cursor = directory_offset;
    for (std::size_t member_index = 0; member_index < member_count; ++member_index) {
        if (end - cursor < 46 || codec::read_zip_u32(bytes, cursor) != 0x02014b50U)
            return ResultType::failure(malformed("snapshot central directory entry is invalid"));
        const std::uint16_t method = codec::read_zip_u16(bytes, cursor + 10);
        const std::uint16_t flags = codec::read_zip_u16(bytes, cursor + 8);
        const std::uint32_t crc = codec::read_zip_u32(bytes, cursor + 16);
        const std::uint32_t packed_size = codec::read_zip_u32(bytes, cursor + 20);
        const std::uint32_t logical_size = codec::read_zip_u32(bytes, cursor + 24);
        const std::size_t name_size = codec::read_zip_u16(bytes, cursor + 28);
        const std::size_t extra_size = codec::read_zip_u16(bytes, cursor + 30);
        const std::size_t comment_size = codec::read_zip_u16(bytes, cursor + 32);
        const std::size_t local_offset = codec::read_zip_u32(bytes, cursor + 42);
        const std::size_t record_size = 46 + name_size + extra_size + comment_size;
        if (record_size > end - cursor || (method != 0 && method != 8) || flags != 0 ||
            codec::read_zip_u16(bytes, cursor + 34) != 0)
            return ResultType::failure(malformed("snapshot member metadata is invalid"));
        const std::string name(as_chars(bytes.data() + cursor + 46), name_size);
        if (local_offset > directory_offset || directory_offset - local_offset < 30 ||
            codec::read_zip_u32(bytes, local_offset) != 0x04034b50U ||
            codec::read_zip_u16(bytes, local_offset + 6) != flags ||
            codec::read_zip_u16(bytes, local_offset + 8) != method ||
            codec::read_zip_u32(bytes, local_offset + 14) != crc ||
            codec::read_zip_u32(bytes, local_offset + 18) != packed_size ||
            codec::read_zip_u32(bytes, local_offset + 22) != logical_size)
            return ResultType::failure(malformed("snapshot local member header is invalid"));
        const std::size_t local_name_size = codec::read_zip_u16(bytes, local_offset + 26);
        const std::size_t local_extra_size = codec::read_zip_u16(bytes, local_offset + 28);
        if (local_name_size != name_size ||
            local_name_size + local_extra_size > directory_offset - local_offset - 30 ||
            packed_size >
                directory_offset - local_offset - 30 - local_name_size - local_extra_size ||
            std::string(as_chars(bytes.data() + local_offset + 30), name_size) != name)
            return ResultType::failure(malformed("snapshot member bounds are invalid"));
        const std::size_t body_offset = local_offset + 30 + local_name_size + local_extra_size;
        if (!members
                 .emplace(name, ZipMemberInfo{crc, packed_size, logical_size, method, body_offset})
                 .second)
            return ResultType::failure(malformed("snapshot contains duplicate members"));
        cursor += record_size;
    }
    if (cursor != end || members.size() != member_count)
        return ResultType::failure(malformed("snapshot central directory size is inconsistent"));
    return ResultType::success(std::move(members));
}

} // namespace

SnapshotCursor::SnapshotCursor(SnapshotCut cut, std::shared_ptr<ByteAccounting> accounting)
    : cut_(std::move(cut)), accounting_(std::move(accounting)) {
    if (cut_.store_owner != nullptr) {
        cut_.revision = cut_.store_owner->revision;
        sorted_entries_.reserve(cut_.store_owner->entries.size());
        sorted_facts_.reserve(cut_.store_owner->facts.size());
        for (const auto& [_, entry] : cut_.store_owner->entries)
            sorted_entries_.push_back(entry);
        for (const auto& [_, fact] : cut_.store_owner->facts)
            sorted_facts_.push_back(fact);
    } else {
        sorted_entries_ = cut_.entries;
        if (!cut_.fact_owners.empty()) {
            sorted_facts_ = cut_.fact_owners;
        } else {
            sorted_facts_.reserve(cut_.facts.size());
            for (const ArtifactFact& fact : cut_.facts)
                sorted_facts_.push_back(std::make_shared<const ArtifactFact>(fact));
        }
    }
    std::sort(
        sorted_entries_.begin(), sorted_entries_.end(),
        [](const StoreEntry& left, const StoreEntry& right) { return left.path < right.path; });
    std::sort(sorted_facts_.begin(), sorted_facts_.end(),
              [](const auto& left, const auto& right) { return left->job < right->job; });
    std::map<std::string, std::uint64_t> file_index;
    for (std::size_t index = 0; index < sorted_entries_.size(); ++index)
        file_index.emplace(sorted_entries_[index].path, index);
    std::map<producer::JobRef, std::uint64_t> job_index;
    for (std::size_t index = 0; index < sorted_facts_.size(); ++index)
        job_index.emplace(sorted_facts_[index]->job, index);
    std::vector<std::uint64_t> result_offsets;
    result_offsets.reserve(sorted_facts_.size());
    auto results_builder = BufferBuilder::create(0, accounting_, ByteCategory::snapshot_extra);
    if (!results_builder)
        throw std::overflow_error(results_builder.error().context);
    BufferBuilder builder = std::move(results_builder).value();
    std::uint64_t offset = 0;
    for (const auto& fact : sorted_facts_) {
        if (!fact->has_encoded_result())
            throw std::overflow_error("snapshot fact has no encoded result block");
        const EncodedResultBlock& block = fact->encoded_block();
        if (block.owner == nullptr || block.offset > block.owner->size() ||
            block.packed_size > block.owner->size() - block.offset)
            throw std::overflow_error("snapshot fact result block is out of range");
        result_offsets.push_back(offset);
        const auto packed = block.owner->bytes().subspan(
            static_cast<std::size_t>(block.offset), static_cast<std::size_t>(block.packed_size));
        if (auto appended = builder.append(packed); !appended)
            throw std::overflow_error(appended.error().context);
        offset += block.packed_size;
    }
    auto sealed_results = std::move(builder).seal();
    if (!sealed_results)
        throw std::overflow_error(sealed_results.error().context);
    results_ = std::move(sealed_results).value();
    index_ =
        build_index(cut_, sorted_entries_, sorted_facts_, result_offsets, file_index, job_index);
    if (!charge_stream_capacity())
        throw std::overflow_error("snapshot accounting overflow");
}

SnapshotCursor::~SnapshotCursor() {
    if (accounting_ != nullptr && extra_capacity_ != 0)
        accounting_->release(ByteCategory::snapshot_extra, extra_capacity_);
}

bool SnapshotCursor::charge_extra(std::size_t capacity) noexcept {
    if (capacity < extra_capacity_)
        return false;
    const auto requested = static_cast<std::uint64_t>(capacity);
    if (accounting_ != nullptr &&
        !accounting_->acquire(ByteCategory::snapshot_extra, requested - extra_capacity_))
        return false;
    extra_capacity_ = requested;
    return true;
}

bool SnapshotCursor::charge_stream_capacity() noexcept {
    std::size_t capacity = 0;
    return add_capacity(capacity, index_.capacity(), sizeof(std::byte)) &&
           add_capacity(capacity, results_ != nullptr ? results_->capacity() : 0,
                        sizeof(std::byte)) &&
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
    if (maximum_bytes == 0)
        return Result<producer::StreamChunk>::failure(
            Error{ErrorCode::invalid_input, "snapshot chunk size must be positive"});
    if (pending_ != nullptr)
        return owned_chunk({}, maximum_bytes);
    const std::size_t members = sorted_entries_.size() + 2;
    if (members > 65534 || index_.size() > std::numeric_limits<std::uint32_t>::max() ||
        (results_ != nullptr && results_->size() > std::numeric_limits<std::uint32_t>::max()))
        return Result<producer::StreamChunk>::failure(
            Error{ErrorCode::overflow, "snapshot exceeds ZIP32 member limits"});
    while (true) {
        if (stage_ == Stage::index_header || stage_ == Stage::results_header ||
            stage_ == Stage::entry_header) {
            if (archive_offset_ > std::numeric_limits<std::uint32_t>::max())
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot offset exceeds ZIP32"});
            local_offsets_.push_back(static_cast<std::uint32_t>(archive_offset_));
            if (!charge_stream_capacity())
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot accounting overflow"});
            ZipMember member;
            if (stage_ == Stage::index_header) {
                member =
                    ZipMember{std::string(index_name), static_cast<std::uint32_t>(index_.size()),
                              static_cast<std::uint32_t>(index_.size()), 0, checksum(index_)};
                stage_ = Stage::index_body;
            } else if (stage_ == Stage::results_header) {
                const std::size_t size = results_ != nullptr ? results_->size() : 0;
                member = ZipMember{std::string(results_name), static_cast<std::uint32_t>(size),
                                   static_cast<std::uint32_t>(size), 0,
                                   results_ != nullptr ? checksum(results_->bytes()) : 0};
                stage_ = Stage::results_body;
                body_offset_ = 0;
            } else {
                const StoreEntry& entry = sorted_entries_[member_index_];
                if (entry.blob.buffer == nullptr || entry.blob.buffer->size() > UINT32_MAX ||
                    entry.blob.logical_size > UINT32_MAX || entry.path.size() > UINT16_MAX)
                    return Result<producer::StreamChunk>::failure(
                        Error{ErrorCode::overflow, "snapshot asset exceeds ZIP32 limits"});
                member = ZipMember{entry.path, static_cast<std::uint32_t>(entry.blob.logical_size),
                                   static_cast<std::uint32_t>(entry.blob.buffer->size()),
                                   static_cast<std::uint16_t>(entry.blob.method), entry.blob.crc32};
                stage_ = Stage::entry_body;
                body_offset_ = 0;
            }
            std::vector<std::byte> header;
            codec::append_zip_local_header(header, member);
            return owned_chunk(std::move(header), maximum_bytes);
        }
        if (stage_ == Stage::index_body) {
            auto created = immutable(std::span<const std::byte>(index_), accounting_);
            if (!created)
                return Result<producer::StreamChunk>::failure(created.error());
            pending_ = std::move(created).value();
            stage_ = Stage::results_header;
            return owned_chunk({}, maximum_bytes);
        }
        if (stage_ == Stage::results_body) {
            const auto bytes =
                results_ != nullptr ? results_->bytes() : std::span<const std::byte>{};
            const std::size_t length = std::min(maximum_bytes, bytes.size() - body_offset_);
            const auto span = bytes.subspan(body_offset_, length);
            const ImmutableBuffer owner = results_;
            body_offset_ += length;
            archive_offset_ += length;
            if (body_offset_ == bytes.size())
                stage_ = sorted_entries_.empty() ? Stage::central_directory : Stage::entry_header;
            return Result<producer::StreamChunk>::success(
                producer::StreamChunk{owner, span, false});
        }
        if (stage_ == Stage::entry_body) {
            const StoreEntry& entry = sorted_entries_[member_index_];
            const auto bytes = entry.blob.buffer->bytes();
            const std::size_t length = std::min(maximum_bytes, bytes.size() - body_offset_);
            const auto span = bytes.subspan(body_offset_, length);
            const ImmutableBuffer owner = entry.blob.buffer;
            body_offset_ += length;
            archive_offset_ += length;
            if (body_offset_ == bytes.size()) {
                ++member_index_;
                stage_ = member_index_ == sorted_entries_.size() ? Stage::central_directory
                                                                 : Stage::entry_header;
            }
            return Result<producer::StreamChunk>::success(
                producer::StreamChunk{owner, span, false});
        }
        if (stage_ == Stage::central_directory) {
            if (archive_offset_ > UINT32_MAX)
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot central directory exceeds ZIP32"});
            central_offset_ = static_cast<std::size_t>(archive_offset_);
            const ZipMember index_member{
                std::string(index_name), static_cast<std::uint32_t>(index_.size()),
                static_cast<std::uint32_t>(index_.size()), 0, checksum(index_)};
            codec::append_zip_central_header(central_directory_, index_member, local_offsets_[0]);
            const std::size_t results_size = results_ != nullptr ? results_->size() : 0;
            const ZipMember results_member{std::string(results_name),
                                           static_cast<std::uint32_t>(results_size),
                                           static_cast<std::uint32_t>(results_size), 0,
                                           results_ != nullptr ? checksum(results_->bytes()) : 0};
            codec::append_zip_central_header(central_directory_, results_member, local_offsets_[1]);
            for (std::size_t index_number = 0; index_number < sorted_entries_.size();
                 ++index_number) {
                const StoreEntry& entry = sorted_entries_[index_number];
                const ZipMember member{
                    entry.path, static_cast<std::uint32_t>(entry.blob.logical_size),
                    static_cast<std::uint32_t>(entry.blob.buffer->size()),
                    static_cast<std::uint16_t>(entry.blob.method), entry.blob.crc32};
                codec::append_zip_central_header(central_directory_, member,
                                                 local_offsets_[index_number + 2]);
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
            if (central_size > UINT32_MAX || central_offset_ > UINT32_MAX)
                return Result<producer::StreamChunk>::failure(
                    Error{ErrorCode::overflow, "snapshot central directory exceeds ZIP32"});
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
    if (archive == nullptr || archive->size() < 22)
        return Result<HydratedCandidate>::failure(malformed("snapshot archive is truncated"));
    try {
        const std::span<const std::byte> bytes = archive->bytes();
        std::size_t directory_offset = 0;
        auto members_result = read_zip_members(bytes, directory_offset);
        if (!members_result)
            return Result<HydratedCandidate>::failure(members_result.error());
        const auto& members = members_result.value();
        const auto index_member = members.find(std::string(index_name));
        const auto results_member = members.find(std::string(results_name));
        if (index_member == members.end() || results_member == members.end() ||
            index_member->second.method != 0 || results_member->second.method != 0)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot binary index or results member is missing"));
        const auto index_bytes =
            bytes.subspan(index_member->second.body_offset, index_member->second.packed_size);
        if (checksum(index_bytes) != index_member->second.crc)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot index checksum is invalid"));
        auto index = read_index(index_bytes);
        if (!index)
            return Result<HydratedCandidate>::failure(index.error());
        const IndexData& data = index.value();
        const producer::GenerationIdentity& identity = data.identity;
        if (identity.schema != expected_identity.schema ||
            identity.version_id != expected_identity.version_id ||
            identity.rom_sha1 != expected_identity.rom_sha1 ||
            identity.asset_revision != expected_identity.asset_revision ||
            identity.script_api != expected_identity.script_api ||
            identity.producer_id != expected_identity.producer_id ||
            identity.generation_id != expected_identity.generation_id)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot identity does not match"));
        if (members.size() != data.files.size() + 2)
            return Result<HydratedCandidate>::failure(malformed("snapshot has unlisted members"));
        const auto results_bytes =
            bytes.subspan(results_member->second.body_offset, results_member->second.packed_size);
        if (checksum(results_bytes) != results_member->second.crc)
            return Result<HydratedCandidate>::failure(
                malformed("snapshot results checksum is invalid"));
        auto results_buffer = immutable(results_bytes, accounting);
        if (!results_buffer)
            return Result<HydratedCandidate>::failure(results_buffer.error());

        GenerationStore::State state;
        state.revision = data.revision;
        std::set<std::string> seen_paths;
        for (const IndexFile& file : data.files) {
            if (!seen_paths.insert(file.path).second)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entries are repeated"));
            const auto member = members.find(file.path);
            if (member == members.end() || member->second.method != file.method ||
                member->second.logical_size != file.logical_size ||
                member->second.packed_size != file.packed_size || member->second.crc != file.crc32)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry metadata does not match ZIP"));
            const auto packed = bytes.subspan(member->second.body_offset,
                                              static_cast<std::size_t>(file.packed_size));
            if (checksum(packed) != file.packed_crc32)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot entry packed checksum is invalid"));
            // Entries are resident packed bodies, charged as prepared.
            auto created = BufferBuilder::create(packed.size(), accounting, ByteCategory::prepared);
            if (!created)
                return Result<HydratedCandidate>::failure(created.error());
            auto builder = std::move(created).value();
            if (auto appended = builder.append(packed); !appended)
                return Result<HydratedCandidate>::failure(appended.error());
            auto sealed = std::move(builder).seal();
            if (!sealed)
                return Result<HydratedCandidate>::failure(sealed.error());
            auto body = Result<ImmutableBuffer>::success(std::move(sealed).value());
            StoredBlob blob{std::move(body).value(), file.logical_size,
                            static_cast<std::uint32_t>(file.method),
                            static_cast<std::uint32_t>(file.crc32)};
            state.entries.emplace(file.path, StoreEntry{file.path, std::move(blob)});
        }
        // Entries must be sorted by path, as the writer emits them.
        bool sorted = true;
        for (std::size_t i = 1; i < data.files.size(); ++i)
            sorted = sorted && data.files[i - 1].path < data.files[i].path;
        if (!sorted)
            return Result<HydratedCandidate>::failure(malformed("snapshot entries are not sorted"));

        std::set<producer::JobRef> known_jobs;
        std::set<std::string> referenced_paths;
        std::optional<producer::JobRef> previous_job;
        for (const IndexJob& job : data.jobs) {
            if (previous_job && !(*previous_job < job.job))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifacts are not canonically ordered"));
            previous_job = job.job;
            if (!known_jobs.insert(job.job).second)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot artifact identity is repeated"));
        }
        for (const IndexJob& job : data.jobs) {
            std::vector<producer::JobRef> dependencies;
            std::uint64_t previous_dependency = 0;
            bool first_dependency = true;
            for (const std::uint64_t dependency : job.dependencies) {
                if (dependency >= data.jobs.size() ||
                    (!first_dependency && dependency <= previous_dependency))
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact dependency is invalid"));
                first_dependency = false;
                previous_dependency = dependency;
                dependencies.push_back(data.jobs[static_cast<std::size_t>(dependency)].job);
            }
            std::vector<std::string> paths;
            for (const std::uint64_t file : job.files) {
                if (file >= data.files.size())
                    return Result<HydratedCandidate>::failure(
                        malformed("snapshot artifact file index is out of range"));
                const std::string& path = data.files[static_cast<std::size_t>(file)].path;
                paths.push_back(path);
                referenced_paths.insert(path);
            }
            const EncodedResultBlock& block = job.block;
            if (block.offset > results_bytes.size() ||
                block.packed_size > results_bytes.size() - block.offset ||
                block.type_index >= std::variant_size_v<producer::OperationResult> ||
                (block.method != 0 && block.method != 8))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot result block range is invalid"));
            const auto packed = results_bytes.subspan(static_cast<std::size_t>(block.offset),
                                                      static_cast<std::size_t>(block.packed_size));
            if (checksum(packed) != block.packed_crc32)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot result block checksum is invalid"));
            EncodedResultBlock owned = block;
            owned.owner = results_buffer.value();
            auto fact = std::make_shared<const ArtifactFact>(
                ArtifactFact::restored(job.job, std::move(dependencies), std::move(paths), owned));
            state.facts.emplace(job.job, std::move(fact));
        }
        if (referenced_paths.size() != state.entries.size())
            return Result<HydratedCandidate>::failure(
                malformed("snapshot contains an unreferenced body"));
        if (data.scopes) {
            const auto& scopes = *data.scopes;
            std::set<std::string> names;
            bool canonical = true;
            for (std::size_t i = 0; i < scopes.milestones.size(); ++i) {
                const auto& [name, roots] = scopes.milestones[i];
                canonical = canonical && !name.empty() && names.insert(name).second &&
                            std::is_sorted(roots.begin(), roots.end()) &&
                            std::adjacent_find(roots.begin(), roots.end()) == roots.end() &&
                            (i == 0 || scopes.milestones[i - 1].first < name);
            }
            canonical = canonical &&
                        std::is_sorted(scopes.complete.begin(), scopes.complete.end()) &&
                        std::adjacent_find(scopes.complete.begin(), scopes.complete.end()) ==
                            scopes.complete.end();
            if (!canonical)
                return Result<HydratedCandidate>::failure(malformed("snapshot scopes are invalid"));
        }
        if (data.first_play_scope) {
            if (!data.scopes)
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot first-play scope is invalid"));
            const auto milestone = std::find_if(
                data.scopes->milestones.begin(), data.scopes->milestones.end(),
                [&data](const auto& item) { return item.first == *data.first_play_scope; });
            if (milestone == data.scopes->milestones.end() ||
                !std::all_of(milestone->second.begin(), milestone->second.end(),
                             [&known_jobs](const producer::JobRef& root) {
                                 return known_jobs.contains(root);
                             }))
                return Result<HydratedCandidate>::failure(
                    malformed("snapshot first-play scope is not ready"));
        }
        return Result<HydratedCandidate>::success(
            HydratedCandidate{GenerationStore::from_state(std::move(state)), data.revision,
                              data.scopes, data.first_play_scope});
    } catch (const std::bad_alloc&) {
        return Result<HydratedCandidate>::failure(
            Error{ErrorCode::allocation_failed, "could not hydrate snapshot candidate"});
    } catch (const std::length_error&) {
        return Result<HydratedCandidate>::failure(
            Error{ErrorCode::allocation_failed, "could not hydrate snapshot candidate"});
    }
}

} // namespace portemon::runtime::storage
