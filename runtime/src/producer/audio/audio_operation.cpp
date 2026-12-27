// Audio bank/catalog/summary operation arms.
#include "runtime/src/producer/audio/audio_operation.hpp"
#include "runtime/src/codec/hash.hpp"
#include "runtime/src/codec/lua.hpp"
#include "runtime/src/producer/audio/sbnk.hpp"
#include "runtime/src/producer/audio/sseq.hpp"
#include "runtime/src/producer/audio/swar.hpp"

#include <charconv>

namespace portemon::runtime::producer::operation_detail {

Result<Operation> decode_audio_bank(const InputValue& sources, const InputValue& parameters,
                                    const InputValue& outputs) {
    if (!exact_fields(sources, {"sound"}) || !empty_record(parameters) ||
        !exact_fields(outputs, {"bank", "sequences", "samples", "sampleMetadata"}))
        return Result<Operation>::failure(invalid("audio-bank profile is invalid"));
    AudioBankOperation operation{};
    if (!input_source_path(field(sources.as_table(), "sound"), operation.sound_path))
        return Result<Operation>::failure(invalid("audio-bank source is invalid"));
    const auto read_id_output = [](const InputValue* value, IdOutput& output) {
        std::string kind;
        std::uint32_t min_digits = 0;
        if (value == nullptr ||
            !exact_fields(*value, {"kind", "directory", "suffix", "minDigits"}) ||
            !input_string(field(value->as_table(), "kind"), kind) || kind != "id" ||
            !input_string(field(value->as_table(), "directory"), output.directory) ||
            !input_string(field(value->as_table(), "suffix"), output.suffix) ||
            !input_u32(field(value->as_table(), "minDigits"), min_digits) || min_digits > 10U ||
            !valid_generated_file_path(output.directory + "0" + output.suffix))
            return false;
        output.min_digits = static_cast<std::uint8_t>(min_digits);
        return true;
    };
    const auto read_key_output = [](const InputValue* value, SelectorIdOutput& output) {
        std::string kind;
        if (value == nullptr || !exact_fields(*value, {"kind", "directory", "suffix"}) ||
            !input_string(field(value->as_table(), "kind"), kind) || kind != "key" ||
            !input_string(field(value->as_table(), "directory"), output.directory) ||
            !input_string(field(value->as_table(), "suffix"), output.suffix) ||
            !valid_generated_file_path(output.directory + std::string(40, '0') + output.suffix))
            return false;
        return true;
    };
    if (!read_id_output(field(outputs.as_table(), "bank"), operation.bank_output) ||
        !read_id_output(field(outputs.as_table(), "sequences"), operation.sequences_output) ||
        !read_key_output(field(outputs.as_table(), "samples"), operation.samples_output) ||
        !read_key_output(field(outputs.as_table(), "sampleMetadata"),
                         operation.sample_metadata_output))
        return Result<Operation>::failure(invalid("audio-bank output bindings are invalid"));
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_audio_catalog(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    AudioCatalogOperation operation{};
    if (!exact_fields(sources, {"sound"}) || !empty_record(parameters) ||
        !exact_fields(outputs, {"file"}) ||
        !input_source_path(field(sources.as_table(), "sound"), operation.sound_path))
        return Result<Operation>::failure(invalid("audio-catalog profile is invalid"));
    auto output = decode_output(outputs, "file");
    if (!output)
        return Result<Operation>::failure(output.error());
    operation.output = std::move(output).value();
    return Result<Operation>::success(Operation{std::move(operation)});
}

Result<Operation> decode_audio_summary(const InputValue& sources, const InputValue& parameters,
                                       const InputValue& outputs) {
    if (!empty_record(sources) || !empty_record(parameters) || !empty_record(outputs))
        return Result<Operation>::failure(invalid("audio-summary profile is invalid"));
    return Result<Operation>::success(Operation{AudioSummaryOperation{}});
}

Result<OperationSelector> validate_audio_bank_selector(const InputValue& selector) {
    AudioBankSelector selected{};
    if (!exact_fields(selector, {"bankId"}) ||
        !input_u32(field(selector.as_table(), "bankId"), selected.bank_id))
        return Result<OperationSelector>::failure(invalid("audio-bank selector is invalid"));
    return Result<OperationSelector>::success(OperationSelector{selected});
}

Result<std::monostate> validate_audio_catalog_result(const AudioCatalogOperation&,
                                                     const OperationResult& result) {
    const auto* catalog = std::get_if<AudioCatalogResult>(&result);
    if (catalog == nullptr || catalog->marker.empty())
        return Result<std::monostate>::failure(invalid("audio-catalog marker result is required"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_audio_summary_result(const AudioSummaryOperation&,
                                                     const OperationResult& result) {
    const auto* summary = std::get_if<AudioSummaryResult>(&result);
    if (summary == nullptr || summary->marker.empty() ||
        !std::is_sorted(summary->covered_bank_ids.begin(), summary->covered_bank_ids.end()) ||
        std::adjacent_find(summary->covered_bank_ids.begin(), summary->covered_bank_ids.end()) !=
            summary->covered_bank_ids.end())
        return Result<std::monostate>::failure(invalid("audio-summary marker result is invalid"));
    return Result<std::monostate>::success();
}

Result<std::monostate> validate_audio_bank_result(const OperationSelector& selector,
                                                  const OperationResult& result) {
    if (!std::holds_alternative<AudioBankSelector>(selector) ||
        !std::holds_alternative<std::monostate>(result))
        return Result<std::monostate>::failure(
            invalid("audio-bank result does not match its selector"));
    return Result<std::monostate>::success();
}

namespace {

std::uint32_t u8(std::span<const std::byte> bytes, std::size_t offset) {
    return std::to_integer<std::uint8_t>(bytes[offset]);
}

struct SdatResourceView final {
    std::span<const std::byte> bytes;
    std::span<const std::byte> record;
    std::uint32_t file_id;
    std::optional<std::string> symbol;
};

Result<SdatResourceView> sdat_resource(std::span<const std::byte> bytes, std::uint32_t section,
                                       std::uint32_t resource_id) {
    if (section > 3U || bytes.size() < 0x30U)
        return Result<SdatResourceView>::failure(invalid("audio SDAT section is invalid"));
    const std::size_t info = u32(bytes, 0x18);
    const std::size_t fat = u32(bytes, 0x20);
    const std::size_t file = u32(bytes, 0x28);
    const std::size_t list = u32(bytes, info + 8U + static_cast<std::size_t>(section) * 4U);
    const std::size_t count = u32(bytes, info + list);
    if (resource_id >= count)
        return Result<SdatResourceView>::failure(invalid("audio SDAT resource ID is out of range"));
    const std::size_t record_offset =
        u32(bytes, info + list + 4U + static_cast<std::size_t>(resource_id) * 4U);
    if (record_offset == 0U)
        return Result<SdatResourceView>::failure(invalid("audio SDAT resource record is unused"));
    const std::size_t record_size = section == 0U || section == 2U ? 12U : 4U;
    const std::size_t record = info + record_offset;
    const std::uint32_t file_id = u16(bytes, record);
    const std::size_t fat_count = u32(bytes, fat + 8U);
    if (file_id >= fat_count)
        return Result<SdatResourceView>::failure(
            invalid("audio SDAT resource FAT ID is out of range"));
    const std::size_t fat_entry = fat + 12U + static_cast<std::size_t>(file_id) * 16U;
    const std::size_t offset = u32(bytes, fat_entry);
    const std::size_t size = u32(bytes, fat_entry + 4U);
    const std::size_t file_end = file + u32(bytes, file + 4U);
    if (offset > file_end || size > file_end - offset || record > bytes.size() ||
        record_size > bytes.size() - record)
        return Result<SdatResourceView>::failure(invalid("audio SDAT resource extent is invalid"));
    std::optional<std::string> symbol;
    const std::size_t symbol_block = u32(bytes, 0x10U);
    const std::size_t symbol_size = u32(bytes, 0x14U);
    if (symbol_block != 0U) {
        const auto malformed = [] {
            return Result<SdatResourceView>::failure(
                invalid("audio SDAT SYMB record is malformed"));
        };
        if (symbol_block > bytes.size() || symbol_size > bytes.size() - symbol_block ||
            symbol_size < 0x28U ||
            !std::equal(
                std::string_view("SYMB").begin(), std::string_view("SYMB").end(),
                static_cast<const char*>(static_cast<const void*>(bytes.data() + symbol_block))))
            return malformed();
        const std::size_t symbol_list =
            u32(bytes, symbol_block + 8U + static_cast<std::size_t>(section) * 4U);
        if (symbol_list > symbol_size || symbol_size - symbol_list < 4U)
            return malformed();
        const std::size_t symbol_count = u32(bytes, symbol_block + symbol_list);
        if (symbol_count > (symbol_size - symbol_list - 4U) / 4U)
            return malformed();
        if (resource_id < symbol_count) {
            const std::size_t string_offset =
                u32(bytes,
                    symbol_block + symbol_list + 4U + static_cast<std::size_t>(resource_id) * 4U);
            if (string_offset != 0U) {
                if (string_offset >= symbol_size)
                    return malformed();
                const std::size_t string_begin = symbol_block + string_offset;
                const std::size_t block_end = symbol_block + symbol_size;
                const auto terminator =
                    std::find(bytes.begin() + static_cast<std::ptrdiff_t>(string_begin),
                              bytes.begin() + static_cast<std::ptrdiff_t>(block_end), std::byte{0});
                if (terminator == bytes.begin() + static_cast<std::ptrdiff_t>(block_end))
                    return malformed();
                const auto length = static_cast<std::size_t>(
                    terminator - (bytes.begin() + static_cast<std::ptrdiff_t>(string_begin)));
                symbol.emplace(
                    static_cast<const char*>(static_cast<const void*>(bytes.data() + string_begin)),
                    length);
            }
        }
    }
    return Result<SdatResourceView>::success({bytes.subspan(offset, size),
                                              bytes.subspan(record, record_size), file_id,
                                              std::move(symbol)});
}

using AudioCatalogRecords = std::vector<std::optional<std::size_t>>;

Result<AudioCatalogRecords> read_audio_catalog_list(std::span<const std::byte> bytes,
                                                    std::size_t info, std::size_t info_size,
                                                    std::size_t section, std::size_t record_size) {
    const auto fail = [](const char* context) {
        return Result<AudioCatalogRecords>::failure(invalid(context));
    };
    const std::size_t offset = u32(bytes, info + 8U + section * 4U);
    if (offset > info_size || info_size - offset < 4U)
        return fail("audio catalog INFO list is out of bounds");
    const std::size_t count = u32(bytes, info + offset);
    if (count > (info_size - offset - 4U) / 4U)
        return fail("audio catalog INFO list exceeds its block");
    AudioCatalogRecords records;
    records.reserve(count);
    for (std::size_t id = 0; id < count; ++id) {
        const std::size_t record = u32(bytes, info + offset + 4U + id * 4U);
        if (record != 0U && (record > info_size || record_size > info_size - record))
            return fail("audio catalog INFO record is out of bounds");
        records.push_back(record == 0U ? std::nullopt : std::optional<std::size_t>(record));
    }
    return Result<AudioCatalogRecords>::success(std::move(records));
}

LiteralValue
audio_catalog_numeric_map(std::vector<std::pair<std::uint32_t, LiteralValue>> entries) {
    auto table = std::make_shared<LiteralValue::Table>();
    table->entries.reserve(entries.size());
    for (auto& [id, value] : entries)
        table->entries.push_back({LiteralKey{static_cast<std::int64_t>(id)}, std::move(value)});
    return LiteralValue{LiteralValue::TableOwner(std::move(table))};
}

Result<std::monostate> validate_audio_catalog_bindings(std::span<const std::byte> bytes,
                                                       std::size_t info,
                                                       const AudioCatalogRecords& sequence_records,
                                                       const AudioCatalogRecords& bank_records,
                                                       const AudioCatalogRecords& player_records,
                                                       const SourceInventory& inventory) {
    const auto fail = [](const char* context) {
        return Result<std::monostate>::failure(invalid(context));
    };
    std::vector<std::uint32_t> bank_ids;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> sequence_bindings;
    for (std::size_t id = 0; id < bank_records.size(); ++id)
        if (bank_records[id])
            bank_ids.push_back(static_cast<std::uint32_t>(id));
    for (std::size_t id = 0; id < sequence_records.size(); ++id) {
        const auto& record = sequence_records[id];
        if (!record)
            continue;
        const std::size_t base = info + *record;
        const std::uint32_t bank_id = u16(bytes, base + 4U);
        const std::uint32_t player_id = u8(bytes, base + 9U);
        if (bank_id >= bank_records.size() || !bank_records[bank_id] ||
            player_id >= player_records.size())
            return fail("audio catalog sequence binding is invalid");
        sequence_bindings.emplace_back(static_cast<std::uint32_t>(id), bank_id);
    }
    if (bank_ids != inventory.audio_bank_ids)
        return fail("audio catalog bank membership disagrees with SourcePlan");
    std::vector<std::pair<std::uint32_t, std::uint32_t>> selected_bindings;
    selected_bindings.reserve(inventory.audio_sequences.size());
    for (const SourceAudioSequence& sequence : inventory.audio_sequences)
        selected_bindings.emplace_back(sequence.sequence_id, sequence.bank_id);
    std::sort(selected_bindings.begin(), selected_bindings.end());
    selected_bindings.erase(std::unique(selected_bindings.begin(), selected_bindings.end()),
                            selected_bindings.end());
    if (sequence_bindings != selected_bindings)
        return fail("audio catalog sequence membership disagrees with SourcePlan");
    return Result<std::monostate>::success();
}

Result<std::monostate>
build_audio_catalog_sequences(std::span<const std::byte> bytes, std::size_t info,
                              const AudioCatalogRecords& sequence_records,
                              std::vector<std::pair<std::uint32_t, LiteralValue>>& sequences,
                              std::map<std::string, LiteralValue>& sequence_symbols) {
    for (std::size_t id = 0; id < sequence_records.size(); ++id) {
        const auto& sequence_record = sequence_records[id];
        if (!sequence_record)
            continue;
        auto source = sdat_resource(bytes, 0U, static_cast<std::uint32_t>(id));
        if (!source)
            return Result<std::monostate>::failure(source.error());
        const std::size_t base = info + *sequence_record;
        const auto bank_id = static_cast<std::uint32_t>(u16(bytes, base + 4U));
        const auto player_id = static_cast<std::uint32_t>(u8(bytes, base + 9U));
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", literal_number(static_cast<std::uint32_t>(id))},
            {"bankId", literal_number(bank_id)},
            {"playerId", literal_number(player_id)}};
        const std::optional<std::string> sequence_symbol = source.value().symbol;
        if (sequence_symbol) {
            fields.emplace_back("symbol", literal_string(*sequence_symbol));
            sequence_symbols[*sequence_symbol] = literal_number(static_cast<std::uint32_t>(id));
        }
        sequences.emplace_back(static_cast<std::uint32_t>(id), literal_record(std::move(fields)));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
build_audio_catalog_banks(std::span<const std::byte> bytes, const AudioCatalogRecords& bank_records,
                          std::vector<std::pair<std::uint32_t, LiteralValue>>& banks,
                          std::map<std::string, LiteralValue>& bank_symbols) {
    for (std::size_t id = 0; id < bank_records.size(); ++id) {
        const auto& bank_record = bank_records[id];
        if (!bank_record)
            continue;
        auto source = sdat_resource(bytes, 2U, static_cast<std::uint32_t>(id));
        if (!source)
            return Result<std::monostate>::failure(source.error());
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", literal_number(static_cast<std::uint32_t>(id))}};
        const std::optional<std::string> bank_symbol = source.value().symbol;
        if (bank_symbol) {
            fields.emplace_back("symbol", literal_string(*bank_symbol));
            bank_symbols[*bank_symbol] = literal_number(static_cast<std::uint32_t>(id));
        }
        banks.emplace_back(static_cast<std::uint32_t>(id), literal_record(std::move(fields)));
    }
    return Result<std::monostate>::success();
}

Result<std::monostate>
build_audio_catalog_players(std::span<const std::byte> bytes, std::size_t info,
                            std::size_t info_size, const AudioCatalogRecords& player_records,
                            std::vector<std::pair<std::uint32_t, LiteralValue>>& players) {
    for (std::size_t id = 0; id < player_records.size(); ++id) {
        const auto& record = player_records[id];
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", literal_number(static_cast<std::uint32_t>(id))}};
        if (record) {
            const std::size_t base = info + *record;
            if (*record > info_size || 8U > info_size - *record)
                return Result<std::monostate>::failure(
                    invalid("audio catalog player record is out of bounds"));
            fields.emplace_back("maxSequences",
                                literal_number(static_cast<std::uint32_t>(u16(bytes, base))));
            fields.emplace_back("channelMask",
                                literal_number(static_cast<std::uint32_t>(u16(bytes, base + 2U))));
        }
        players.emplace_back(static_cast<std::uint32_t>(id), literal_record(std::move(fields)));
    }
    return Result<std::monostate>::success();
}

Result<LiteralValue> audio_catalog_index(std::span<const std::byte> bytes,
                                         const SourceInventory& inventory,
                                         std::string_view version_id) {
    auto closure = validate_sdat_file_closure(bytes);
    if (!closure)
        return Result<LiteralValue>::failure(closure.error());
    const std::size_t info = u32(bytes, 0x18U);
    const std::size_t info_size = u32(bytes, 0x1cU);
    auto sequence_records = read_audio_catalog_list(bytes, info, info_size, 0U, 12U);
    auto bank_records = read_audio_catalog_list(bytes, info, info_size, 2U, 12U);
    auto player_records = read_audio_catalog_list(bytes, info, info_size, 4U, 8U);
    if (!sequence_records || !bank_records || !player_records)
        return Result<LiteralValue>::failure(!sequence_records ? sequence_records.error()
                                             : !bank_records   ? bank_records.error()
                                                               : player_records.error());
    if (auto bindings = validate_audio_catalog_bindings(bytes, info, sequence_records.value(),
                                                        bank_records.value(),
                                                        player_records.value(), inventory);
        !bindings)
        return Result<LiteralValue>::failure(bindings.error());

    std::vector<std::pair<std::uint32_t, LiteralValue>> sequences;
    std::vector<std::pair<std::uint32_t, LiteralValue>> banks;
    std::vector<std::pair<std::uint32_t, LiteralValue>> players;
    std::map<std::string, LiteralValue> sequence_symbols;
    std::map<std::string, LiteralValue> bank_symbols;
    if (auto built = build_audio_catalog_sequences(bytes, info, sequence_records.value(), sequences,
                                                   sequence_symbols);
        !built)
        return Result<LiteralValue>::failure(built.error());
    if (auto built = build_audio_catalog_banks(bytes, bank_records.value(), banks, bank_symbols);
        !built)
        return Result<LiteralValue>::failure(built.error());
    if (auto built =
            build_audio_catalog_players(bytes, info, info_size, player_records.value(), players);
        !built)
        return Result<LiteralValue>::failure(built.error());
    std::vector<std::pair<std::string, LiteralValue>> sequence_symbol_fields;
    sequence_symbol_fields.reserve(sequence_symbols.size());
    for (auto& [symbol, id] : sequence_symbols)
        sequence_symbol_fields.emplace_back(symbol, std::move(id));
    std::vector<std::pair<std::string, LiteralValue>> bank_symbol_fields;
    bank_symbol_fields.reserve(bank_symbols.size());
    for (auto& [symbol, id] : bank_symbols)
        bank_symbol_fields.emplace_back(symbol, std::move(id));
    return Result<LiteralValue>::success(
        literal_record({{"schema", literal_string("g4-audio-index-v5")},
                        {"version", literal_string(std::string(version_id))},
                        {"sequences", audio_catalog_numeric_map(std::move(sequences))},
                        {"banks", audio_catalog_numeric_map(std::move(banks))},
                        {"players", audio_catalog_numeric_map(std::move(players))},
                        {"sequenceBySymbol", literal_record(std::move(sequence_symbol_fields))},
                        {"bankBySymbol", literal_record(std::move(bank_symbol_fields))}}));
}

} // namespace

Result<PreparedArtifact> execute_audio_catalog(const AudioCatalogOperation& catalog_operation,
                                               OperationExecutionContext context) {
    const SourceInventory* inventory = nullptr;
    std::size_t source_plan_count = 0;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (dependency.job.family != "source-plan")
            continue;
        ++source_plan_count;
        if (!dependency.result)
            return Result<PreparedArtifact>::failure(
                invalid("audio catalog source-plan result is missing"));
        inventory = std::get_if<SourceInventory>(dependency.result.get());
        if (inventory == nullptr)
            return Result<PreparedArtifact>::failure(
                invalid("audio catalog source-plan result is invalid"));
    }
    if (source_plan_count != 1U || inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("audio catalog requires exactly one source-plan dependency"));
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(invalid("audio catalog requires a verified ROM"));
    auto archive =
        rom::read_file(context.source_owner, catalog_operation.sound_path, context.accounting);
    if (!archive)
        return Result<PreparedArtifact>::failure(archive.error());
    auto index = audio_catalog_index(archive.value()->bytes(), *inventory, context.version_id);
    if (!index)
        return Result<PreparedArtifact>::failure(index.error());
    auto sound_file_id = rom::file_id_for_path(context.source_owner, catalog_operation.sound_path);
    if (!sound_file_id)
        return Result<PreparedArtifact>::failure(sound_file_id.error());
    const std::string archive_sha1 = codec::sha1_hex(archive.value()->bytes());
    auto marker_payload = literal_record(
        {{"cacheFormat", literal_string("g4-audio-cache-v1")},
         {"versionRomSha1", literal_string(context.source_owner->sha1())},
         {"soundArchive", literal_record({{"fileId", literal_number(sound_file_id.value())},
                                          {"sha1", literal_string(archive_sha1)}})},
         {"index", index.value()}});
    auto marker_bytes = codec::encode_lua_data(marker_payload);
    if (!marker_bytes)
        return Result<PreparedArtifact>::failure(marker_bytes.error());
    const std::string marker = "g4-audio-cache-v1:" + context.source_owner->sha1() + ":" +
                               codec::sha1_hex(std::as_bytes(std::span(marker_bytes.value())));
    OperationResult catalog_result{AudioCatalogResult{marker}};
    auto encoded = codec::encode_lua_data(index.value());
    if (!encoded)
        return Result<PreparedArtifact>::failure(encoded.error());
    auto logical = make_buffer(encoded.value(), context.accounting);
    if (!logical)
        return Result<PreparedArtifact>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
    if (!packed)
        return Result<PreparedArtifact>::failure(packed.error());
    std::vector<std::string> output_paths{catalog_operation.output.path};
    auto paths_valid = validate_operation_result_paths(catalog_result, output_paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    std::vector<PreparedOutput> outputs;
    outputs.push_back(PreparedOutput{catalog_operation.output.path, std::move(packed).value()});
    return Result<PreparedArtifact>::success(PreparedArtifact{
        context.job, std::move(context.depends), std::move(outputs), std::move(catalog_result)});
}

namespace {

struct AudioSummaryDependencies final {
    const SourceInventory* inventory = nullptr;
    const AudioCatalogResult* catalog = nullptr;
    std::map<std::uint32_t, const DependencyArtifact*> banks;
};

bool audio_summary_output_valid(const DependencyOutput& output) {
    const auto& blob = output.blob;
    return blob.buffer != nullptr && blob.logical_size > 0 &&
           (blob.method == 0 || blob.method == 8) &&
           (blob.method != 0 || blob.buffer->size() == blob.logical_size);
}

Result<AudioSummaryDependencies>
collect_audio_summary_dependencies(const OperationExecutionContext& context) {
    const auto fail = [](const char* context_message) {
        return Result<AudioSummaryDependencies>::failure(invalid(context_message));
    };
    AudioSummaryDependencies collected;
    std::size_t source_plan_count = 0;
    std::size_t catalog_count = 0;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (!dependency.result)
            return fail("audio-summary dependency result is missing");
        if (dependency.job.family == "source-plan") {
            ++source_plan_count;
            collected.inventory = std::get_if<SourceInventory>(dependency.result.get());
            if (collected.inventory == nullptr || !dependency.job.selector.empty())
                return fail("audio-summary SourcePlan result is invalid");
        } else if (dependency.job.family == "audio-catalog") {
            ++catalog_count;
            collected.catalog = std::get_if<AudioCatalogResult>(dependency.result.get());
            if (collected.catalog == nullptr || !dependency.job.selector.empty())
                return fail("audio-summary catalog result is invalid");
        } else if (dependency.job.family == "audio-bank") {
            std::uint32_t bank_id = 0;
            constexpr std::string_view selector_prefix{"audio-bank:"};
            const std::string_view selector_key = dependency.job.selector;
            const bool canonical_selector = selector_key.starts_with(selector_prefix);
            const std::string_view id = canonical_selector
                                            ? selector_key.substr(selector_prefix.size())
                                            : std::string_view{};
            const auto parsed = std::from_chars(id.data(), id.data() + id.size(), bank_id);
            if (!canonical_selector || parsed.ec != std::errc{} ||
                parsed.ptr != id.data() + id.size() || dependency.result->index() != 0U ||
                !collected.banks.emplace(bank_id, &dependency).second)
                return fail("audio-summary bank result is invalid");
        } else {
            return fail("audio-summary has an unexpected dependency");
        }
    }
    if (source_plan_count != 1U || catalog_count != 1U || collected.inventory == nullptr ||
        collected.catalog == nullptr || collected.catalog->marker.empty())
        return fail("audio-summary requires SourcePlan and catalog results");
    return Result<AudioSummaryDependencies>::success(std::move(collected));
}

Result<std::monostate> validate_audio_summary_outputs(
    const OperationExecutionContext& context, const SourceInventory& inventory,
    const std::map<std::uint32_t, const DependencyArtifact*>& banks,
    std::vector<JobRef>& expected_dependencies, std::vector<std::string>& output_paths) {
    const auto fail = [](const char* context_message) {
        return Result<std::monostate>::failure(invalid(context_message));
    };
    const auto catalog_dependency = std::find_if(
        context.dependency_artifacts.begin(), context.dependency_artifacts.end(),
        [](const auto& dependency) { return dependency.job.family == "audio-catalog"; });
    if (catalog_dependency == context.dependency_artifacts.end() ||
        catalog_dependency->outputs.size() != 1U ||
        !audio_summary_output_valid(catalog_dependency->outputs.front()))
        return fail("audio-summary catalog output is incomplete");
    output_paths.push_back(catalog_dependency->outputs.front().path);
    for (const std::uint32_t bank_id : inventory.audio_bank_ids) {
        const auto found = banks.find(bank_id);
        if (found == banks.end())
            return fail("audio-summary selected bank is missing");
        const DependencyArtifact& dependency = *found->second;
        expected_dependencies.push_back({"audio-bank", "audio-bank:" + std::to_string(bank_id)});
        std::set<std::string> bank_paths;
        for (const DependencyOutput& output : dependency.outputs) {
            if (!bank_paths.insert(output.path).second || !audio_summary_output_valid(output))
                return fail("audio-summary bank output is corrupt");
            output_paths.push_back(output.path);
        }
        // Output paths are owned by the recipes that declared these
        // dependencies, so the summary cannot require particular
        // directory or naming conventions. It does require the
        // bank artifact to publish at least the bank file plus one
        // file per sequence the inventory assigns to this bank.
        std::set<std::uint32_t> bank_sequence_ids;
        for (const SourceAudioSequence& sequence : inventory.audio_sequences)
            if (sequence.bank_id == bank_id)
                bank_sequence_ids.insert(sequence.sequence_id);
        if (dependency.outputs.size() < bank_sequence_ids.size() + 1U)
            return fail("audio-summary sequence asset is missing");
    }
    return Result<std::monostate>::success();
}

} // namespace

Result<PreparedArtifact> execute_audio_summary(const AudioSummaryOperation&,
                                               OperationExecutionContext context) {
    auto collected = collect_audio_summary_dependencies(context);
    if (!collected)
        return Result<PreparedArtifact>::failure(collected.error());
    const SourceInventory* inventory = collected.value().inventory;
    const AudioCatalogResult* catalog = collected.value().catalog;
    if (collected.value().banks.size() != inventory->audio_bank_ids.size())
        return Result<PreparedArtifact>::failure(
            invalid("audio-summary bank coverage is incomplete"));
    std::vector<JobRef> expected_dependencies{{"source-plan", ""}, {"audio-catalog", ""}};
    std::vector<std::string> output_paths;
    if (auto validated = validate_audio_summary_outputs(
            context, *inventory, collected.value().banks, expected_dependencies, output_paths);
        !validated)
        return Result<PreparedArtifact>::failure(validated.error());
    if (context.depends.size() != expected_dependencies.size())
        return Result<PreparedArtifact>::failure(
            invalid("audio-summary dependency roster is invalid"));
    for (const JobRef& expected : expected_dependencies)
        if (std::find(context.depends.begin(), context.depends.end(), expected) ==
            context.depends.end())
            return Result<PreparedArtifact>::failure(
                invalid("audio-summary dependency roster is incomplete"));
    auto payload = literal_record({{"cacheFormat", literal_string("g4-audio-cache-v1")},
                                   {"coveredBankIds", literal_array([&] {
                                        std::vector<LiteralValue> ids;
                                        ids.reserve(inventory->audio_bank_ids.size());
                                        for (const std::uint32_t id : inventory->audio_bank_ids)
                                            ids.push_back(literal_number(id));
                                        return ids;
                                    }())},
                                   {"catalogMarker", literal_string(catalog->marker)}});
    auto encoded_marker = codec::encode_lua_data(payload);
    if (!encoded_marker)
        return Result<PreparedArtifact>::failure(encoded_marker.error());
    AudioSummaryResult result{codec::sha1_hex(std::as_bytes(std::span(encoded_marker.value()))),
                              inventory->audio_bank_ids};
    OperationResult summary_result{std::move(result)};
    auto paths_valid = validate_operation_result_paths(summary_result, output_paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(summary_result)});
}

namespace {

struct AudioSampleOutput final {
    std::vector<std::byte> pcm;
    std::string metadata;
};

struct AudioBankCompiler final {
    std::span<const std::byte> sdat;
    std::span<const std::byte> bank_record;
    std::map<std::string, AudioSampleOutput> sample_outputs;
    std::map<std::pair<std::uint32_t, std::uint32_t>, std::string> sample_keys;

    static LiteralValue voice_literal(const audio::SbnkParameters& parameters,
                                      LiteralValue generator) {
        return literal_record(
            {{"generator", std::move(generator)},
             {"originalKey", literal_number(static_cast<std::uint32_t>(parameters.original_key))},
             {"envelope",
              literal_record(
                  {{"attack", literal_number(static_cast<std::uint32_t>(parameters.attack))},
                   {"decay", literal_number(static_cast<std::uint32_t>(parameters.decay))},
                   {"sustain", literal_number(static_cast<std::uint32_t>(parameters.sustain))},
                   {"release", literal_number(static_cast<std::uint32_t>(parameters.release))}})},
             {"pan", literal_number(static_cast<std::uint32_t>(parameters.pan))}});
    }

    Result<LiteralValue> compile_voice(const audio::SbnkParameters& parameters,
                                       std::uint8_t instrument_type) {
        if (instrument_type == 0U || instrument_type == 5U)
            return Result<LiteralValue>::success(
                literal_record({{"kind", literal_string("dummy")}}));
        if (instrument_type == 2U) {
            return Result<LiteralValue>::success(voice_literal(
                parameters, literal_record({{"kind", literal_string("square")},
                                            {"duty", literal_number(static_cast<std::uint32_t>(
                                                         parameters.swav_id % 8U))}})));
        }
        if (instrument_type == 3U)
            return Result<LiteralValue>::success(
                voice_literal(parameters, literal_record({{"kind", literal_string("noise")}})));
        if (instrument_type != 1U)
            return Result<LiteralValue>::failure(invalid("SBNK voice type is unsupported"));
        if (parameters.swar_slot >= 4U)
            return Result<LiteralValue>::failure(invalid("SBNK wave slot is out of range"));
        const std::uint32_t wave_id = u16(bank_record, 4U + parameters.swar_slot * 2U);
        if (wave_id == 0xffffU)
            return Result<LiteralValue>::failure(invalid("SBNK wave slot is unassigned"));
        const auto memo_key = std::pair{wave_id, parameters.swav_id};
        if (const auto memoized = sample_keys.find(memo_key); memoized != sample_keys.end())
            return Result<LiteralValue>::success(voice_literal(
                parameters, literal_record({{"kind", literal_string("sample")},
                                            {"sample", literal_string(memoized->second)}})));
        auto wave_archive = sdat_resource(sdat, 3U, wave_id);
        if (!wave_archive)
            return Result<LiteralValue>::failure(wave_archive.error());
        auto sample = audio::decode_swar_sample(wave_archive.value().bytes, parameters.swav_id);
        if (!sample)
            return Result<LiteralValue>::failure(sample.error());
        std::string key;
        if (auto hashed = hash_audio_sample(sample.value()); hashed)
            key = std::move(hashed).value();
        else
            return Result<LiteralValue>::failure(hashed.error());
        const LiteralValue metadata = audio_sample_metadata(key, sample.value());
        auto metadata_bytes = codec::encode_lua_data(metadata);
        if (!metadata_bytes)
            return Result<LiteralValue>::failure(metadata_bytes.error());
        if (const auto existing = sample_outputs.find(key); existing != sample_outputs.end()) {
            if (existing->second.pcm != sample.value().pcm16le)
                return Result<LiteralValue>::failure(invalid("audio sample key collision"));
        } else {
            sample_outputs.emplace(key, AudioSampleOutput{std::move(sample.value().pcm16le),
                                                          std::move(metadata_bytes).value()});
        }
        sample_keys.emplace(memo_key, key);
        return Result<LiteralValue>::success(voice_literal(
            parameters,
            literal_record({{"kind", literal_string("sample")}, {"sample", literal_string(key)}})));
    }

    static Result<std::string> hash_audio_sample(const audio::SwarSample& sample) {
        std::vector<std::byte> identity;
        constexpr std::string_view sample_domain{"g4pcm2\0", 7U};
        identity.reserve(sample_domain.size() + 4U + sample.pcm16le.size() + 11U);
        for (const char value : sample_domain)
            identity.push_back(static_cast<std::byte>(value));
        const auto append_le = [&identity](std::uint32_t value, std::size_t width) {
            for (std::size_t index = 0; index < width; ++index)
                identity.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
        };
        append_le(static_cast<std::uint32_t>(sample.pcm16le.size()), 4U);
        identity.insert(identity.end(), sample.pcm16le.begin(), sample.pcm16le.end());
        append_le(sample.base_timer, 2U);
        identity.push_back(sample.loop_enabled ? std::byte{1} : std::byte{0});
        append_le(sample.loop_start_frame, 4U);
        append_le(sample.loop_end_frame, 4U);
        return Result<std::string>::success(codec::sha1_hex(identity));
    }

    static LiteralValue audio_sample_metadata(const std::string& key,
                                              const audio::SwarSample& sample) {
        return literal_record(
            {{"schema", literal_string("g4-audio-sample-v4")},
             {"key", literal_string(key)},
             {"frames", literal_number(sample.frames)},
             {"baseTimer", literal_number(static_cast<std::uint32_t>(sample.base_timer))},
             {"loopEnabled", literal_boolean(sample.loop_enabled)},
             {"loop", literal_record({{"startFrame", literal_number(sample.loop_start_frame)},
                                      {"endFrame", literal_number(sample.loop_end_frame)}})}});
    }
};

Result<std::map<std::uint32_t, LiteralValue>>
compile_audio_bank_instruments(const std::vector<audio::SbnkInstrument>& decoded_bank,
                               AudioBankCompiler& compiler) {
    const auto fail = [](const char* context) {
        return Result<std::map<std::uint32_t, LiteralValue>>::failure(invalid(context));
    };
    std::map<std::uint32_t, LiteralValue> instruments;
    for (const audio::SbnkInstrument& instrument : decoded_bank) {
        if ((instrument.type >= 1U && instrument.type <= 3U) || instrument.type == 5U) {
            auto compiled_voice = compiler.compile_voice(instrument.parameters, instrument.type);
            if (!compiled_voice)
                return Result<std::map<std::uint32_t, LiteralValue>>::failure(
                    compiled_voice.error());
            instruments.emplace(instrument.program,
                                literal_record({{"kind", literal_string("direct")},
                                                {"voice", std::move(compiled_voice).value()}}));
        } else if (instrument.type == 0x10U) {
            std::vector<LiteralValue> voices;
            voices.reserve(instrument.leaves.size());
            for (const audio::SbnkLeaf& leaf : instrument.leaves) {
                if (leaf.type == 4U)
                    return fail("selected drum-set SBNK leaf uses an unsupported instrument type");
                auto compiled_voice = compiler.compile_voice(leaf.parameters, leaf.type);
                if (!compiled_voice)
                    return Result<std::map<std::uint32_t, LiteralValue>>::failure(
                        compiled_voice.error());
                voices.push_back(std::move(compiled_voice).value());
            }
            instruments.emplace(
                instrument.program,
                literal_record(
                    {{"kind", literal_string("drum_set")},
                     {"lowKey", literal_number(static_cast<std::uint32_t>(instrument.min_key))},
                     {"highKey", literal_number(static_cast<std::uint32_t>(instrument.max_key))},
                     {"voices", literal_array(std::move(voices))}}));
        } else if (instrument.type == 0x11U) {
            std::vector<LiteralValue> ranges;
            int previous_high = -1;
            for (std::size_t index = 0; index < instrument.keys.size(); ++index) {
                const int high = instrument.keys[index];
                if (high <= previous_high)
                    continue;
                const audio::SbnkLeaf& leaf = instrument.leaves[index];
                if (leaf.type == 4U)
                    return fail("selected key-split SBNK leaf uses an unsupported instrument type");
                auto compiled_voice = compiler.compile_voice(leaf.parameters, leaf.type);
                if (!compiled_voice)
                    return Result<std::map<std::uint32_t, LiteralValue>>::failure(
                        compiled_voice.error());
                ranges.push_back(literal_record(
                    {{"lowKey", literal_number(static_cast<std::uint32_t>(previous_high + 1))},
                     {"highKey", literal_number(static_cast<std::uint32_t>(high))},
                     {"voice", std::move(compiled_voice).value()}}));
                previous_high = high;
            }
            if (!ranges.empty())
                instruments.emplace(instrument.program,
                                    literal_record({{"kind", literal_string("key_split")},
                                                    {"ranges", literal_array(std::move(ranges))}}));
        } else {
            return fail("selected SBNK uses an unsupported instrument type");
        }
    }
    if (instruments.empty())
        return fail("selected SBNK has no supported instruments");
    return Result<std::map<std::uint32_t, LiteralValue>>::success(std::move(instruments));
}

LiteralValue audio_bank_operand_literal(const audio::SseqOperand& operand) {
    if (operand.kind == audio::SseqOperand::Kind::random)
        return literal_record({{"kind", literal_string("random")},
                               {"lo", literal_number(operand.lo)},
                               {"hi", literal_number(operand.hi)}});
    if (operand.kind == audio::SseqOperand::Kind::variable)
        return literal_record(
            {{"kind", literal_string("variable")}, {"var", literal_number(operand.var)}});
    return literal_number(operand.plain);
}

LiteralValue audio_bank_instruction_literal(const audio::SseqInstruction& instruction) {
    std::vector<std::pair<std::string, LiteralValue>> fields{
        {"op", literal_string(instruction.op)}};
    if (instruction.key)
        fields.emplace_back("key", literal_number(*instruction.key));
    if (instruction.velocity)
        fields.emplace_back("velocity", literal_number(*instruction.velocity));
    if (instruction.duration)
        fields.emplace_back("duration", audio_bank_operand_literal(*instruction.duration));
    if (instruction.program)
        fields.emplace_back("program", audio_bank_operand_literal(*instruction.program));
    if (instruction.target)
        fields.emplace_back("target", literal_number(*instruction.target));
    if (instruction.track)
        fields.emplace_back("track", literal_number(*instruction.track));
    if (instruction.var)
        fields.emplace_back("var", literal_number(*instruction.var));
    if (instruction.amount)
        fields.emplace_back("amount", audio_bank_operand_literal(*instruction.amount));
    if (instruction.condition)
        fields.emplace_back("condition", literal_string(*instruction.condition));
    if (instruction.count)
        fields.emplace_back("count", audio_bank_operand_literal(*instruction.count));
    LiteralValue record = literal_record(std::move(fields));
    if (instruction.conditional)
        return literal_record({{"op", literal_string("if")},
                               {"condition", literal_string("compare_result")},
                               {"instruction", std::move(record)}});
    return record;
}

std::string audio_bank_id_path(const IdOutput& output, std::uint32_t id) {
    return output.directory + zero_padded(id, output.min_digits) + output.suffix;
}

Result<std::pair<std::string, std::string>>
compile_audio_bank_sequence(std::span<const std::byte> sdat, const AudioBankPlan& plan,
                            std::uint32_t sequence_id, const IdOutput& sequences_output) {
    const auto fail = [](const char* context) {
        return Result<std::pair<std::string, std::string>>::failure(invalid(context));
    };
    auto sequence_resource = sdat_resource(sdat, 0U, sequence_id);
    if (!sequence_resource)
        return Result<std::pair<std::string, std::string>>::failure(sequence_resource.error());
    const auto record = sequence_resource.value().record;
    const std::uint32_t bank_id = u16(record, 4U);
    if (bank_id != plan.bank_id)
        return fail("planned SSEQ belongs to another bank");
    const auto sequence = sequence_resource.value().bytes;
    if (sequence.size() < 0x1dU || u32(sequence, 8U) != sequence.size() ||
        !std::equal(std::string_view("SSEQ").begin(), std::string_view("SSEQ").end(),
                    static_cast<const char*>(static_cast<const void*>(sequence.data()))) ||
        !std::equal(std::string_view("DATA").begin(), std::string_view("DATA").end(),
                    static_cast<const char*>(static_cast<const void*>(sequence.data() + 0x10U))))
        return fail("selected SSEQ header is malformed");
    auto lowered = audio::lower_sseq(sequence);
    if (!lowered)
        return Result<std::pair<std::string, std::string>>::failure(lowered.error());
    std::vector<LiteralValue> instructions;
    instructions.reserve(lowered.value().instructions.size());
    for (const audio::SseqInstruction& instruction : lowered.value().instructions)
        instructions.push_back(audio_bank_instruction_literal(instruction));
    std::vector<std::pair<std::string, LiteralValue>> sequence_fields{
        {"schema", literal_string("g4-audio-sequence-v9")},
        {"id", literal_number(sequence_id)},
        {"bankId", literal_number(bank_id)},
        {"player", literal_record({{"id", literal_number(u8(record, 9U))},
                                   {"initialVolume", literal_number(u8(record, 6U))},
                                   {"playerPriority", literal_number(u8(record, 8U))},
                                   {"channelPriority", literal_number(u8(record, 7U))}})},
        {"program",
         literal_record({{"entry", literal_number(lowered.value().entry)},
                         {"initialTrackMask", literal_number(lowered.value().initial_track_mask)},
                         {"instructions", literal_array(std::move(instructions))}})}};
    const std::optional<std::string> sequence_symbol = sequence_resource.value().symbol;
    if (sequence_symbol)
        sequence_fields.emplace_back("symbol", literal_string(*sequence_symbol));
    auto sequence_bytes = codec::encode_lua_data(literal_record(std::move(sequence_fields)));
    if (!sequence_bytes)
        return Result<std::pair<std::string, std::string>>::failure(sequence_bytes.error());
    return Result<std::pair<std::string, std::string>>::success(
        {audio_bank_id_path(sequences_output, sequence_id), std::move(sequence_bytes).value()});
}

Result<std::monostate>
publish_audio_output(std::string path, std::string_view bytes,
                     const std::shared_ptr<storage::ByteAccounting>& accounting,
                     std::set<std::string>& paths, std::vector<PreparedOutput>& outputs) {
    if (!valid_generated_file_path(path) || !paths.insert(path).second)
        return Result<std::monostate>::failure(
            invalid("audio-bank output path is invalid or collides"));
    auto logical = make_buffer(bytes, accounting);
    if (!logical)
        return Result<std::monostate>::failure(logical.error());
    auto packed = storage::StoredBlob::pack(std::move(logical).value(), accounting);
    if (!packed)
        return Result<std::monostate>::failure(packed.error());
    outputs.push_back({std::move(path), std::move(packed).value()});
    return Result<std::monostate>::success();
}

} // namespace

Result<PreparedArtifact> execute_audio_bank(const AudioBankOperation& audio_operation,
                                            OperationExecutionContext context) {
    const auto* selected = std::get_if<AudioBankSelector>(&context.selector);
    if (selected == nullptr)
        return Result<PreparedArtifact>::failure(invalid("audio-bank selector is required"));
    const SourceInventory* inventory = nullptr;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (const auto* source_inventory = std::get_if<SourceInventory>(dependency.result.get())) {
            if (inventory != nullptr)
                return Result<PreparedArtifact>::failure(
                    invalid("audio-bank has ambiguous source-plan dependencies"));
            inventory = source_inventory;
        }
    }
    if (inventory == nullptr)
        return Result<PreparedArtifact>::failure(
            invalid("audio-bank requires the source-plan dependency result"));
    if (!std::binary_search(inventory->audio_bank_ids.begin(), inventory->audio_bank_ids.end(),
                            selected->bank_id))
        return Result<PreparedArtifact>::failure(
            invalid("audio-bank selector is not source selected"));
    AudioBankPlan plan{selected->bank_id, {}};
    for (const SourceAudioSequence& sequence : inventory->audio_sequences) {
        if (sequence.bank_id == selected->bank_id &&
            (plan.sequence_ids.empty() || plan.sequence_ids.back() != sequence.sequence_id))
            plan.sequence_ids.push_back(sequence.sequence_id);
    }
    if (!context.source_owner)
        return Result<PreparedArtifact>::failure(
            invalid("audio-bank compilation requires a verified ROM"));
    auto archive_file_id = rom::file_id_for_path(context.source_owner, audio_operation.sound_path);
    if (!archive_file_id)
        return Result<PreparedArtifact>::failure(archive_file_id.error());
    auto archive =
        rom::read_file(context.source_owner, audio_operation.sound_path, context.accounting);
    if (!archive)
        return Result<PreparedArtifact>::failure(archive.error());
    auto closure = validate_sdat_file_closure(archive.value()->bytes());
    if (!closure)
        return Result<PreparedArtifact>::failure(closure.error());
    const auto sdat = archive.value()->bytes();
    auto bank_resource = sdat_resource(sdat, 2U, plan.bank_id);
    if (!bank_resource)
        return Result<PreparedArtifact>::failure(bank_resource.error());
    const auto sbnk = bank_resource.value().bytes;
    if (sbnk.size() < 0x40U || u32(sbnk, 8U) != sbnk.size() ||
        !std::equal(std::string_view("SBNK").begin(), std::string_view("SBNK").end(),
                    static_cast<const char*>(static_cast<const void*>(sbnk.data()))))
        return Result<PreparedArtifact>::failure(invalid("selected SBNK is malformed"));
    auto decoded_bank = audio::decode_sbnk(sbnk);
    if (!decoded_bank)
        return Result<PreparedArtifact>::failure(decoded_bank.error());
    AudioBankCompiler compiler{sdat, bank_resource.value().record, {}, {}};
    auto instruments = compile_audio_bank_instruments(decoded_bank.value(), compiler);
    if (!instruments)
        return Result<PreparedArtifact>::failure(instruments.error());
    std::vector<std::pair<std::string, LiteralValue>> bank_fields{
        {"schema", literal_string("g4-audio-bank-v5")},
        {"id", literal_number(plan.bank_id)},
        {"instruments", literal_numeric_record([&instruments] {
             std::vector<std::pair<std::uint32_t, LiteralValue>> entries;
             entries.reserve(instruments.value().size());
             for (const auto& [program, value] : instruments.value())
                 entries.emplace_back(program, value);
             return entries;
         }())}};
    const std::optional<std::string> bank_symbol = bank_resource.value().symbol;
    if (bank_symbol)
        bank_fields.emplace_back("symbol", literal_string(*bank_symbol));
    auto bank_bytes = codec::encode_lua_data(literal_record(std::move(bank_fields)));
    if (!bank_bytes)
        return Result<PreparedArtifact>::failure(bank_bytes.error());
    std::vector<std::pair<std::string, std::string>> text_outputs;
    std::vector<std::pair<std::string, std::vector<std::byte>>> byte_outputs;
    text_outputs.emplace_back(audio_bank_id_path(audio_operation.bank_output, plan.bank_id),
                              std::move(bank_bytes).value());
    for (const std::uint32_t sequence_id : plan.sequence_ids) {
        auto compiled =
            compile_audio_bank_sequence(sdat, plan, sequence_id, audio_operation.sequences_output);
        if (!compiled)
            return Result<PreparedArtifact>::failure(compiled.error());
        text_outputs.push_back(std::move(compiled).value());
    }
    for (auto& [key, sample] : compiler.sample_outputs) {
        byte_outputs.emplace_back(audio_operation.samples_output.directory + key +
                                      audio_operation.samples_output.suffix,
                                  std::move(sample.pcm));
        text_outputs.emplace_back(audio_operation.sample_metadata_output.directory + key +
                                      audio_operation.sample_metadata_output.suffix,
                                  std::move(sample.metadata));
    }
    std::vector<PreparedOutput> outputs;
    std::set<std::string> paths;
    for (auto& [path, bytes] : text_outputs) {
        if (auto published = publish_audio_output(path, bytes, context.accounting, paths, outputs);
            !published)
            return Result<PreparedArtifact>::failure(published.error());
    }
    for (auto& [path, bytes] : byte_outputs) {
        if (auto published = publish_audio_output(
                path,
                std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                                 bytes.size()),
                context.accounting, paths, outputs);
            !published)
            return Result<PreparedArtifact>::failure(published.error());
    }
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::monostate{}}});
}

} // namespace portemon::runtime::producer::operation_detail
