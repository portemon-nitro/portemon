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
        const std::size_t symbol_list = u32(bytes, symbol_block + 8U + section * 4U);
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

Result<LiteralValue> audio_catalog_index(std::span<const std::byte> bytes,
                                         const SourceInventory& inventory,
                                         std::string_view version_id) {
    auto closure = validate_sdat_file_closure(bytes);
    if (!closure)
        return Result<LiteralValue>::failure(closure.error());
    const std::size_t info = u32(bytes, 0x18U);
    const std::size_t info_size = u32(bytes, 0x1cU);
    const auto list =
        [&](std::size_t section,
            std::size_t record_size) -> Result<std::vector<std::optional<std::size_t>>> {
        const std::size_t offset = u32(bytes, info + 8U + section * 4U);
        if (offset > info_size || info_size - offset < 4U)
            return Result<std::vector<std::optional<std::size_t>>>::failure(
                invalid("audio catalog INFO list is out of bounds"));
        const std::size_t count = u32(bytes, info + offset);
        if (count > (info_size - offset - 4U) / 4U)
            return Result<std::vector<std::optional<std::size_t>>>::failure(
                invalid("audio catalog INFO list exceeds its block"));
        std::vector<std::optional<std::size_t>> records;
        records.reserve(count);
        for (std::size_t id = 0; id < count; ++id) {
            const std::size_t record = u32(bytes, info + offset + 4U + id * 4U);
            if (record != 0U && (record > info_size || record_size > info_size - record))
                return Result<std::vector<std::optional<std::size_t>>>::failure(
                    invalid("audio catalog INFO record is out of bounds"));
            records.push_back(record == 0U ? std::nullopt : std::optional<std::size_t>(record));
        }
        return Result<std::vector<std::optional<std::size_t>>>::success(std::move(records));
    };
    auto sequence_records = list(0U, 12U);
    auto bank_records = list(2U, 12U);
    auto player_records = list(4U, 8U);
    if (!sequence_records || !bank_records || !player_records)
        return Result<LiteralValue>::failure(!sequence_records ? sequence_records.error()
                                             : !bank_records   ? bank_records.error()
                                                               : player_records.error());

    std::vector<std::uint32_t> bank_ids;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> sequence_bindings;
    for (std::size_t id = 0; id < bank_records.value().size(); ++id)
        if (bank_records.value()[id])
            bank_ids.push_back(static_cast<std::uint32_t>(id));
    for (std::size_t id = 0; id < sequence_records.value().size(); ++id) {
        const auto& record = sequence_records.value()[id];
        if (!record)
            continue;
        const std::size_t base = info + *record;
        const std::uint32_t bank_id = u16(bytes, base + 4U);
        const std::uint32_t player_id = u8(bytes, base + 9U);
        if (bank_id >= bank_records.value().size() || !bank_records.value()[bank_id] ||
            player_id >= player_records.value().size())
            return Result<LiteralValue>::failure(
                invalid("audio catalog sequence binding is invalid"));
        sequence_bindings.emplace_back(static_cast<std::uint32_t>(id), bank_id);
    }
    if (bank_ids != inventory.audio_bank_ids)
        return Result<LiteralValue>::failure(
            invalid("audio catalog bank membership disagrees with SourcePlan"));
    std::vector<std::pair<std::uint32_t, std::uint32_t>> selected_bindings;
    selected_bindings.reserve(inventory.audio_sequences.size());
    for (const SourceAudioSequence& sequence : inventory.audio_sequences)
        selected_bindings.emplace_back(sequence.sequence_id, sequence.bank_id);
    std::sort(selected_bindings.begin(), selected_bindings.end());
    selected_bindings.erase(std::unique(selected_bindings.begin(), selected_bindings.end()),
                            selected_bindings.end());
    if (sequence_bindings != selected_bindings)
        return Result<LiteralValue>::failure(
            invalid("audio catalog sequence membership disagrees with SourcePlan"));

    auto numeric_map = [](std::vector<std::pair<std::uint32_t, LiteralValue>> entries) {
        auto table = std::make_shared<LiteralValue::Table>();
        table->entries.reserve(entries.size());
        for (auto& [id, value] : entries)
            table->entries.push_back({LiteralKey{static_cast<std::int64_t>(id)}, std::move(value)});
        return LiteralValue{LiteralValue::TableOwner(std::move(table))};
    };
    std::vector<std::pair<std::uint32_t, LiteralValue>> sequences;
    std::vector<std::pair<std::uint32_t, LiteralValue>> banks;
    std::vector<std::pair<std::uint32_t, LiteralValue>> players;
    std::map<std::string, LiteralValue> sequence_symbols;
    std::map<std::string, LiteralValue> bank_symbols;
    for (std::size_t id = 0; id < sequence_records.value().size(); ++id) {
        if (!sequence_records.value()[id])
            continue;
        auto source = sdat_resource(bytes, 0U, static_cast<std::uint32_t>(id));
        if (!source)
            return Result<LiteralValue>::failure(source.error());
        const std::size_t base = info + *sequence_records.value()[id];
        const auto bank_id = static_cast<std::uint32_t>(u16(bytes, base + 4U));
        const auto player_id = static_cast<std::uint32_t>(u8(bytes, base + 9U));
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", literal_number(static_cast<std::uint32_t>(id))},
            {"bankId", literal_number(bank_id)},
            {"playerId", literal_number(player_id)}};
        if (source.value().symbol) {
            fields.emplace_back("symbol", literal_string(*source.value().symbol));
            sequence_symbols[*source.value().symbol] =
                literal_number(static_cast<std::uint32_t>(id));
        }
        sequences.emplace_back(static_cast<std::uint32_t>(id), literal_record(std::move(fields)));
    }
    for (std::size_t id = 0; id < bank_records.value().size(); ++id) {
        if (!bank_records.value()[id])
            continue;
        auto source = sdat_resource(bytes, 2U, static_cast<std::uint32_t>(id));
        if (!source)
            return Result<LiteralValue>::failure(source.error());
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", literal_number(static_cast<std::uint32_t>(id))}};
        if (source.value().symbol) {
            fields.emplace_back("symbol", literal_string(*source.value().symbol));
            bank_symbols[*source.value().symbol] = literal_number(static_cast<std::uint32_t>(id));
        }
        banks.emplace_back(static_cast<std::uint32_t>(id), literal_record(std::move(fields)));
    }
    for (std::size_t id = 0; id < player_records.value().size(); ++id) {
        const auto& record = player_records.value()[id];
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"id", literal_number(static_cast<std::uint32_t>(id))}};
        if (record) {
            const std::size_t base = info + *record;
            if (*record > info_size || 8U > info_size - *record)
                return Result<LiteralValue>::failure(
                    invalid("audio catalog player record is out of bounds"));
            fields.emplace_back("maxSequences",
                                literal_number(static_cast<std::uint32_t>(u16(bytes, base))));
            fields.emplace_back("channelMask",
                                literal_number(static_cast<std::uint32_t>(u16(bytes, base + 2U))));
        }
        players.emplace_back(static_cast<std::uint32_t>(id), literal_record(std::move(fields)));
    }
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
                        {"sequences", numeric_map(std::move(sequences))},
                        {"banks", numeric_map(std::move(banks))},
                        {"players", numeric_map(std::move(players))},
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
    auto inventory_valid = validate_source_inventory(*inventory);
    if (!inventory_valid)
        return Result<PreparedArtifact>::failure(inventory_valid.error());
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
    auto result_valid =
        validate_operation_result(context.operation, context.selector, catalog_result);
    if (!result_valid)
        return Result<PreparedArtifact>::failure(result_valid.error());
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

Result<PreparedArtifact> execute_audio_summary(const AudioSummaryOperation&,
                                               OperationExecutionContext context) {
    const SourceInventory* inventory = nullptr;
    const AudioCatalogResult* catalog = nullptr;
    std::size_t source_plan_count = 0;
    std::size_t catalog_count = 0;
    std::map<std::uint32_t, const DependencyArtifact*> banks;
    for (const DependencyArtifact& dependency : context.dependency_artifacts) {
        if (!dependency.result)
            return Result<PreparedArtifact>::failure(
                invalid("audio-summary dependency result is missing"));
        if (dependency.job.family == "source-plan") {
            ++source_plan_count;
            inventory = std::get_if<SourceInventory>(dependency.result.get());
            if (inventory == nullptr || !dependency.job.selector.empty())
                return Result<PreparedArtifact>::failure(
                    invalid("audio-summary SourcePlan result is invalid"));
        } else if (dependency.job.family == "audio-catalog") {
            ++catalog_count;
            catalog = std::get_if<AudioCatalogResult>(dependency.result.get());
            if (catalog == nullptr || !dependency.job.selector.empty())
                return Result<PreparedArtifact>::failure(
                    invalid("audio-summary catalog result is invalid"));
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
                !banks.emplace(bank_id, &dependency).second)
                return Result<PreparedArtifact>::failure(
                    invalid("audio-summary bank result is invalid"));
        } else {
            return Result<PreparedArtifact>::failure(
                invalid("audio-summary has an unexpected dependency"));
        }
    }
    if (source_plan_count != 1U || catalog_count != 1U || inventory == nullptr ||
        catalog == nullptr || catalog->marker.empty())
        return Result<PreparedArtifact>::failure(
            invalid("audio-summary requires SourcePlan and catalog results"));
    auto inventory_valid = validate_source_inventory(*inventory);
    if (!inventory_valid)
        return Result<PreparedArtifact>::failure(inventory_valid.error());
    if (banks.size() != inventory->audio_bank_ids.size())
        return Result<PreparedArtifact>::failure(
            invalid("audio-summary bank coverage is incomplete"));
    const auto validate_output = [](const DependencyOutput& output) {
        const auto& blob = output.blob;
        return blob.buffer != nullptr && blob.logical_size > 0 &&
               (blob.method == 0 || blob.method == 8) &&
               (blob.method != 0 || blob.buffer->size() == blob.logical_size);
    };
    std::vector<JobRef> expected_dependencies{{"source-plan", ""}, {"audio-catalog", ""}};
    std::vector<std::string> output_paths;
    const auto catalog_dependency = std::find_if(
        context.dependency_artifacts.begin(), context.dependency_artifacts.end(),
        [](const auto& dependency) { return dependency.job.family == "audio-catalog"; });
    if (catalog_dependency == context.dependency_artifacts.end() ||
        catalog_dependency->outputs.size() != 1U ||
        catalog_dependency->outputs.front().path != "data/generated/audio/index.lua" ||
        !validate_output(catalog_dependency->outputs.front()))
        return Result<PreparedArtifact>::failure(
            invalid("audio-summary catalog output is incomplete"));
    output_paths.push_back(catalog_dependency->outputs.front().path);
    for (const std::uint32_t bank_id : inventory->audio_bank_ids) {
        const auto found = banks.find(bank_id);
        if (found == banks.end())
            return Result<PreparedArtifact>::failure(
                invalid("audio-summary selected bank is missing"));
        const DependencyArtifact& dependency = *found->second;
        expected_dependencies.push_back({"audio-bank", "audio-bank:" + std::to_string(bank_id)});
        std::set<std::string> bank_paths;
        for (const DependencyOutput& output : dependency.outputs) {
            if (!bank_paths.insert(output.path).second || !validate_output(output))
                return Result<PreparedArtifact>::failure(
                    invalid("audio-summary bank output is corrupt"));
            output_paths.push_back(output.path);
        }
        const auto bank_path = "data/generated/audio/banks/" + zero_padded(bank_id, 4U) + ".lua";
        if (!bank_paths.contains(bank_path))
            return Result<PreparedArtifact>::failure(
                invalid("audio-summary bank asset is missing"));
        std::vector<std::uint32_t> sequence_ids;
        for (const SourceAudioSequence& sequence : inventory->audio_sequences)
            if (sequence.bank_id == bank_id &&
                (sequence_ids.empty() || sequence_ids.back() != sequence.sequence_id))
                sequence_ids.push_back(sequence.sequence_id);
        for (const std::uint32_t sequence_id : sequence_ids) {
            const auto sequence_path =
                "data/generated/audio/sequences/" + zero_padded(sequence_id, 4U) + ".lua";
            if (!bank_paths.contains(sequence_path))
                return Result<PreparedArtifact>::failure(
                    invalid("audio-summary sequence asset is missing"));
        }
    }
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
    auto result_valid =
        validate_operation_result(context.operation, context.selector, summary_result);
    if (!result_valid)
        return Result<PreparedArtifact>::failure(result_valid.error());
    auto paths_valid = validate_operation_result_paths(summary_result, output_paths);
    if (!paths_valid)
        return Result<PreparedArtifact>::failure(paths_valid.error());
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), {}, std::move(summary_result)});
}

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
    auto inventory_valid = validate_source_inventory(*inventory);
    if (!inventory_valid)
        return Result<PreparedArtifact>::failure(inventory_valid.error());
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
    std::map<std::uint32_t, LiteralValue> instruments;
    struct SampleOutput final {
        std::vector<std::byte> pcm;
        std::string metadata;
    };
    std::map<std::string, SampleOutput> sample_outputs;
    std::map<std::pair<std::uint32_t, std::uint32_t>, std::string> sample_keys;
    const auto compile_voice = [&](const audio::SbnkParameters& parameters,
                                   std::uint8_t instrument_type) -> Result<LiteralValue> {
        const auto voice = [&](LiteralValue generator) {
            return literal_record(
                {{"generator", std::move(generator)},
                 {"originalKey",
                  literal_number(static_cast<std::uint32_t>(parameters.original_key))},
                 {"envelope",
                  literal_record(
                      {{"attack", literal_number(static_cast<std::uint32_t>(parameters.attack))},
                       {"decay", literal_number(static_cast<std::uint32_t>(parameters.decay))},
                       {"sustain", literal_number(static_cast<std::uint32_t>(parameters.sustain))},
                       {"release",
                        literal_number(static_cast<std::uint32_t>(parameters.release))}})},
                 {"pan", literal_number(static_cast<std::uint32_t>(parameters.pan))}});
        };
        if (instrument_type == 0U || instrument_type == 5U)
            return Result<LiteralValue>::success(
                literal_record({{"kind", literal_string("dummy")}}));
        if (instrument_type == 2U) {
            return Result<LiteralValue>::success(voice(literal_record(
                {{"kind", literal_string("square")},
                 {"duty", literal_number(static_cast<std::uint32_t>(parameters.swav_id % 8U))}})));
        }
        if (instrument_type == 3U)
            return Result<LiteralValue>::success(
                voice(literal_record({{"kind", literal_string("noise")}})));
        if (instrument_type != 1U)
            return Result<LiteralValue>::failure(invalid("SBNK voice type is unsupported"));
        if (parameters.swar_slot >= 4U)
            return Result<LiteralValue>::failure(invalid("SBNK wave slot is out of range"));
        const std::uint32_t wave_id =
            u16(bank_resource.value().record, 4U + parameters.swar_slot * 2U);
        if (wave_id == 0xffffU)
            return Result<LiteralValue>::failure(invalid("SBNK wave slot is unassigned"));
        const auto memo_key = std::pair{wave_id, parameters.swav_id};
        if (const auto memoized = sample_keys.find(memo_key); memoized != sample_keys.end())
            return Result<LiteralValue>::success(
                voice(literal_record({{"kind", literal_string("sample")},
                                      {"sample", literal_string(memoized->second)}})));
        auto wave_archive = sdat_resource(sdat, 3U, wave_id);
        if (!wave_archive)
            return Result<LiteralValue>::failure(wave_archive.error());
        auto sample = audio::decode_swar_sample(wave_archive.value().bytes, parameters.swav_id);
        if (!sample)
            return Result<LiteralValue>::failure(sample.error());
        std::vector<std::byte> identity;
        constexpr std::string_view sample_domain{"g4pcm2\0", 7U};
        identity.reserve(sample_domain.size() + 4U + sample.value().pcm16le.size() + 11U);
        for (const char value : sample_domain)
            identity.push_back(static_cast<std::byte>(value));
        const auto append_le = [&identity](std::uint32_t value, std::size_t width) {
            for (std::size_t index = 0; index < width; ++index)
                identity.push_back(static_cast<std::byte>((value >> (index * 8U)) & 0xffU));
        };
        append_le(static_cast<std::uint32_t>(sample.value().pcm16le.size()), 4U);
        identity.insert(identity.end(), sample.value().pcm16le.begin(),
                        sample.value().pcm16le.end());
        append_le(sample.value().base_timer, 2U);
        identity.push_back(sample.value().loop_enabled ? std::byte{1} : std::byte{0});
        append_le(sample.value().loop_start_frame, 4U);
        append_le(sample.value().loop_end_frame, 4U);
        const std::string key = codec::sha1_hex(identity);
        const LiteralValue metadata = literal_record(
            {{"schema", literal_string("g4-audio-sample-v4")},
             {"key", literal_string(key)},
             {"frames", literal_number(sample.value().frames)},
             {"baseTimer", literal_number(static_cast<std::uint32_t>(sample.value().base_timer))},
             {"loopEnabled", literal_boolean(sample.value().loop_enabled)},
             {"loop",
              literal_record({{"startFrame", literal_number(sample.value().loop_start_frame)},
                              {"endFrame", literal_number(sample.value().loop_end_frame)}})}});
        auto metadata_bytes = codec::encode_lua_data(metadata);
        if (!metadata_bytes)
            return Result<LiteralValue>::failure(metadata_bytes.error());
        if (const auto existing = sample_outputs.find(key); existing != sample_outputs.end()) {
            if (existing->second.pcm != sample.value().pcm16le)
                return Result<LiteralValue>::failure(invalid("audio sample key collision"));
        } else {
            sample_outputs.emplace(key, SampleOutput{std::move(sample.value().pcm16le),
                                                     std::move(metadata_bytes).value()});
        }
        sample_keys.emplace(memo_key, key);
        return Result<LiteralValue>::success(voice(
            literal_record({{"kind", literal_string("sample")}, {"sample", literal_string(key)}})));
    };
    for (const audio::SbnkInstrument& instrument : decoded_bank.value()) {
        if ((instrument.type >= 1U && instrument.type <= 3U) || instrument.type == 5U) {
            auto compiled_voice = compile_voice(instrument.parameters, instrument.type);
            if (!compiled_voice)
                return Result<PreparedArtifact>::failure(compiled_voice.error());
            instruments.emplace(instrument.program,
                                literal_record({{"kind", literal_string("direct")},
                                                {"voice", std::move(compiled_voice).value()}}));
        } else if (instrument.type == 0x10U) {
            std::vector<LiteralValue> voices;
            voices.reserve(instrument.leaves.size());
            for (const audio::SbnkLeaf& leaf : instrument.leaves) {
                if (leaf.type == 4U)
                    return Result<PreparedArtifact>::failure(
                        invalid("selected drum-set SBNK leaf uses an unsupported instrument type"));
                auto compiled_voice = compile_voice(leaf.parameters, leaf.type);
                if (!compiled_voice)
                    return Result<PreparedArtifact>::failure(compiled_voice.error());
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
                    return Result<PreparedArtifact>::failure(invalid(
                        "selected key-split SBNK leaf uses an unsupported instrument type"));
                auto compiled_voice = compile_voice(leaf.parameters, leaf.type);
                if (!compiled_voice)
                    return Result<PreparedArtifact>::failure(compiled_voice.error());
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
            return Result<PreparedArtifact>::failure(
                invalid("selected SBNK uses an unsupported instrument type"));
        }
    }
    if (instruments.empty())
        return Result<PreparedArtifact>::failure(
            invalid("selected SBNK has no supported instruments"));
    std::vector<std::pair<std::string, LiteralValue>> bank_fields{
        {"schema", literal_string("g4-audio-bank-v5")},
        {"id", literal_number(plan.bank_id)},
        {"instruments", literal_numeric_record([&instruments] {
             std::vector<std::pair<std::uint32_t, LiteralValue>> entries;
             entries.reserve(instruments.size());
             for (const auto& [program, value] : instruments)
                 entries.emplace_back(program, value);
             return entries;
         }())}};
    if (bank_resource.value().symbol)
        bank_fields.emplace_back("symbol", literal_string(*bank_resource.value().symbol));
    auto bank_bytes = codec::encode_lua_data(literal_record(std::move(bank_fields)));
    if (!bank_bytes)
        return Result<PreparedArtifact>::failure(bank_bytes.error());
    std::vector<std::pair<std::string, std::string>> text_outputs;
    std::vector<std::pair<std::string, std::vector<std::byte>>> byte_outputs;
    const auto selected_id_path = [](const IdOutput& output, std::uint32_t id) {
        return output.directory + zero_padded(id, output.min_digits) + output.suffix;
    };
    text_outputs.emplace_back(selected_id_path(audio_operation.bank_output, plan.bank_id),
                              std::move(bank_bytes).value());
    const auto operand_literal = [](const audio::SseqOperand& operand) {
        if (operand.kind == audio::SseqOperand::Kind::random)
            return literal_record({{"kind", literal_string("random")},
                                   {"lo", literal_number(operand.lo)},
                                   {"hi", literal_number(operand.hi)}});
        if (operand.kind == audio::SseqOperand::Kind::variable)
            return literal_record(
                {{"kind", literal_string("variable")}, {"var", literal_number(operand.var)}});
        return literal_number(operand.plain);
    };
    const auto instruction_literal = [&operand_literal](const audio::SseqInstruction& instruction) {
        std::vector<std::pair<std::string, LiteralValue>> fields{
            {"op", literal_string(instruction.op)}};
        if (instruction.key)
            fields.emplace_back("key", literal_number(*instruction.key));
        if (instruction.velocity)
            fields.emplace_back("velocity", literal_number(*instruction.velocity));
        if (instruction.duration)
            fields.emplace_back("duration", operand_literal(*instruction.duration));
        if (instruction.program)
            fields.emplace_back("program", operand_literal(*instruction.program));
        if (instruction.target)
            fields.emplace_back("target", literal_number(*instruction.target));
        if (instruction.track)
            fields.emplace_back("track", literal_number(*instruction.track));
        if (instruction.var)
            fields.emplace_back("var", literal_number(*instruction.var));
        if (instruction.amount)
            fields.emplace_back("amount", operand_literal(*instruction.amount));
        if (instruction.condition)
            fields.emplace_back("condition", literal_string(*instruction.condition));
        if (instruction.count)
            fields.emplace_back("count", operand_literal(*instruction.count));
        LiteralValue record = literal_record(std::move(fields));
        if (instruction.conditional)
            return literal_record({{"op", literal_string("if")},
                                   {"condition", literal_string("compare_result")},
                                   {"instruction", std::move(record)}});
        return record;
    };
    for (const std::uint32_t sequence_id : plan.sequence_ids) {
        auto sequence_resource = sdat_resource(sdat, 0U, sequence_id);
        if (!sequence_resource)
            return Result<PreparedArtifact>::failure(sequence_resource.error());
        const auto record = sequence_resource.value().record;
        const std::uint32_t bank_id = u16(record, 4U);
        if (bank_id != plan.bank_id)
            return Result<PreparedArtifact>::failure(
                invalid("planned SSEQ belongs to another bank"));
        const auto sequence = sequence_resource.value().bytes;
        if (sequence.size() < 0x1dU || u32(sequence, 8U) != sequence.size() ||
            !std::equal(std::string_view("SSEQ").begin(), std::string_view("SSEQ").end(),
                        static_cast<const char*>(static_cast<const void*>(sequence.data()))) ||
            !std::equal(
                std::string_view("DATA").begin(), std::string_view("DATA").end(),
                static_cast<const char*>(static_cast<const void*>(sequence.data() + 0x10U))))
            return Result<PreparedArtifact>::failure(invalid("selected SSEQ header is malformed"));
        auto lowered = audio::lower_sseq(sequence);
        if (!lowered)
            return Result<PreparedArtifact>::failure(lowered.error());
        std::vector<LiteralValue> instructions;
        instructions.reserve(lowered.value().instructions.size());
        for (const audio::SseqInstruction& instruction : lowered.value().instructions)
            instructions.push_back(instruction_literal(instruction));
        std::vector<std::pair<std::string, LiteralValue>> sequence_fields{
            {"schema", literal_string("g4-audio-sequence-v9")},
            {"id", literal_number(sequence_id)},
            {"bankId", literal_number(bank_id)},
            {"player", literal_record({{"id", literal_number(u8(record, 9U))},
                                       {"initialVolume", literal_number(u8(record, 6U))},
                                       {"playerPriority", literal_number(u8(record, 8U))},
                                       {"channelPriority", literal_number(u8(record, 7U))}})},
            {"program",
             literal_record(
                 {{"entry", literal_number(lowered.value().entry)},
                  {"initialTrackMask", literal_number(lowered.value().initial_track_mask)},
                  {"instructions", literal_array(std::move(instructions))}})}};
        if (sequence_resource.value().symbol)
            sequence_fields.emplace_back("symbol",
                                         literal_string(*sequence_resource.value().symbol));
        auto sequence_bytes = codec::encode_lua_data(literal_record(std::move(sequence_fields)));
        if (!sequence_bytes)
            return Result<PreparedArtifact>::failure(sequence_bytes.error());
        text_outputs.emplace_back(selected_id_path(audio_operation.sequences_output, sequence_id),
                                  std::move(sequence_bytes).value());
    }
    for (auto& [key, sample] : sample_outputs) {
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
        if (!valid_generated_file_path(path) || !paths.insert(path).second)
            return Result<PreparedArtifact>::failure(
                invalid("audio-bank output path is invalid or collides"));
        auto logical = make_buffer(bytes, context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        outputs.push_back({path, std::move(packed).value()});
    }
    for (auto& [path, bytes] : byte_outputs) {
        if (!valid_generated_file_path(path) || !paths.insert(path).second)
            return Result<PreparedArtifact>::failure(
                invalid("audio-bank output path is invalid or collides"));
        auto logical = make_buffer(
            std::string_view(static_cast<const char*>(static_cast<const void*>(bytes.data())),
                             bytes.size()),
            context.accounting);
        if (!logical)
            return Result<PreparedArtifact>::failure(logical.error());
        auto packed = storage::StoredBlob::pack(std::move(logical).value(), context.accounting);
        if (!packed)
            return Result<PreparedArtifact>::failure(packed.error());
        outputs.push_back({path, std::move(packed).value()});
    }
    return Result<PreparedArtifact>::success(
        PreparedArtifact{context.job, std::move(context.depends), std::move(outputs),
                         OperationResult{std::monostate{}}});
}

} // namespace portemon::runtime::producer::operation_detail
