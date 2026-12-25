// Request/profile decoding moved out of the Lua binding: these
// functions consume only InputValue trees (operation_support field
// helpers) and never touch a lua_State.
#include "runtime/src/producer/request_decode.hpp"

#include "runtime/src/codec/value.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/selector.hpp"

#include <algorithm>
#include <cmath>
#include <utility>

namespace portemon::runtime::producer {
namespace {

const InputValue* request_field(const InputValue& value, std::string_view name) {
    return value.is_table() ? operation_detail::field(value.as_table(), name) : nullptr;
}

bool request_exact_fields(const InputValue& value,
                          std::initializer_list<std::string_view> expected) {
    return operation_detail::exact_fields(value, expected);
}

Result<std::string> request_string_field(const InputValue& value, std::string_view name) {
    const auto* item = request_field(value, name);
    if (item == nullptr || !item->is_string())
        return Result<std::string>::failure(
            Error{ErrorCode::invalid_input, "profile string field is missing or invalid"});
    return Result<std::string>::success(item->as_string());
}

Result<std::uint64_t> request_integer_field(const InputValue& value, std::string_view name) {
    const auto* item = request_field(value, name);
    if (item == nullptr || !item->is_number() || item->as_number() < 1.0 ||
        std::trunc(item->as_number()) != item->as_number() ||
        item->as_number() >= 18446744073709551616.0) {
        return Result<std::uint64_t>::failure(
            Error{ErrorCode::invalid_input, "profile integer field is missing or invalid"});
    }
    return Result<std::uint64_t>::success(static_cast<std::uint64_t>(item->as_number()));
}

bool plain_data_shape(const InputValue& value) {
    if (!value.is_table())
        return !value.is_bytes();
    const auto& table = value.as_table();
    const bool numeric =
        !table.keys.empty() && std::holds_alternative<std::int64_t>(table.keys.front());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        if (std::holds_alternative<std::int64_t>(table.keys[index]) != numeric)
            return false;
        if (numeric && (std::get<std::int64_t>(table.keys[index]) <= 0 ||
                        static_cast<std::uint64_t>(std::get<std::int64_t>(table.keys[index])) >
                            table.keys.size()))
            return false;
        if (!plain_data_shape(table.values[index]))
            return false;
    }
    return true;
}

} // namespace

Result<Profile> decode_profile(const InputValue& value,
                               const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (!request_exact_fields(value,
                              {"versionId", "romSha1", "luaDigest", "assetContract", "families"}))
        return Result<Profile>::failure(
            Error{ErrorCode::invalid_input, "profile has unknown or missing fields"});
    auto version = request_string_field(value, "versionId");
    auto rom_sha1 = request_string_field(value, "romSha1");
    auto lua_digest = request_string_field(value, "luaDigest");
    const auto* contract = request_field(value, "assetContract");
    const auto* families = request_field(value, "families");
    if (!version || !rom_sha1 || !lua_digest || contract == nullptr ||
        !request_exact_fields(*contract,
                              {"revision", "scriptApi", "sourceDigest", "definitions"}) ||
        families == nullptr || !families->is_table()) {
        return Result<Profile>::failure(
            Error{ErrorCode::invalid_input, "profile fields are incomplete"});
    }
    auto revision = request_integer_field(*contract, "revision");
    auto script_api = request_integer_field(*contract, "scriptApi");
    auto source_digest = request_string_field(*contract, "sourceDigest");
    const auto* definitions = request_field(*contract, "definitions");
    if (!revision || !script_api || !source_digest || definitions == nullptr ||
        !plain_data_shape(*definitions)) {
        return Result<Profile>::failure(
            Error{ErrorCode::invalid_input, "asset contract fields are incomplete"});
    }
    auto literal = decode_plain_literal(*definitions);
    if (!literal)
        return Result<Profile>::failure(literal.error());

    std::vector<std::pair<std::int64_t, const InputValue*>> family_values;
    const auto& family_table = families->as_table();
    family_values.reserve(family_table.keys.size());
    for (std::size_t index = 0; index < family_table.keys.size(); ++index) {
        const auto* array_index = std::get_if<std::int64_t>(&family_table.keys[index]);
        if (array_index == nullptr || *array_index <= 0)
            return Result<Profile>::failure(
                Error{ErrorCode::invalid_input, "profile families must be a sequence"});
        family_values.emplace_back(*array_index, &family_table.values[index]);
    }
    std::sort(family_values.begin(), family_values.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    std::vector<Family> decoded_families;
    decoded_families.reserve(family_values.size());
    for (std::size_t index = 0; index < family_values.size(); ++index) {
        const auto& [array_index, family] = family_values[index];
        if (array_index != static_cast<std::int64_t>(index + 1))
            return Result<Profile>::failure(
                Error{ErrorCode::invalid_input, "profile families contain a sequence gap"});
        if (!request_exact_fields(
                *family, {"name", "operation", "sources", "parameters", "outputs", "size"}))
            return Result<Profile>::failure(
                Error{ErrorCode::invalid_input, "profile family has unknown or missing fields"});
        auto name = request_string_field(*family, "name");
        auto operation_name = request_string_field(*family, "operation");
        auto size_name = request_string_field(*family, "size");
        const auto* sources = request_field(*family, "sources");
        const auto* parameters = request_field(*family, "parameters");
        const auto* outputs = request_field(*family, "outputs");
        if (!name || !operation_name || !size_name || sources == nullptr || parameters == nullptr ||
            outputs == nullptr) {
            return Result<Profile>::failure(
                Error{ErrorCode::invalid_input, "profile family fields are incomplete"});
        }
        Result<DecodedOperation> decoded = Result<DecodedOperation>::failure(
            Error{ErrorCode::invalid_input, "profile operation input is invalid"});
        if (operation_name.value() == "emit.bytes" && sources->is_table()) {
            const auto* source_bytes = request_field(*sources, "bytes");
            if (source_bytes != nullptr && source_bytes->is_string()) {
                if (!request_exact_fields(*sources, {"bytes"}))
                    return Result<Profile>::failure(
                        Error{ErrorCode::invalid_input, "emit.bytes sources have extra fields"});
                const std::string& text = source_bytes->as_string();
                auto builder = storage::BufferBuilder::create(text.size(), accounting,
                                                              storage::ByteCategory::prepared);
                if (!builder)
                    return Result<Profile>::failure(builder.error());
                auto appended = builder.value().append(std::as_bytes(std::span(text)));
                if (!appended)
                    return Result<Profile>::failure(appended.error());
                auto sealed = std::move(builder).value().seal();
                if (!sealed)
                    return Result<Profile>::failure(sealed.error());
                auto bytes = InputValue::bytes(std::move(sealed).value());
                if (!bytes)
                    return Result<Profile>::failure(bytes.error());
                std::vector<InputKey> keys;
                keys.emplace_back(std::string("bytes"));
                std::vector<InputValue> values;
                values.push_back(std::move(bytes).value());
                auto rebuilt = InputValue::table(std::move(keys), std::move(values));
                if (!rebuilt)
                    return Result<Profile>::failure(rebuilt.error());
                decoded = decode_operation_with_digest(operation_name.value(), rebuilt.value(),
                                                       *parameters, *outputs);
            } else if (source_bytes != nullptr && source_bytes->is_bytes()) {
                if (!source_bytes->as_bytes()->ensure_charge(accounting,
                                                             storage::ByteCategory::prepared)) {
                    return Result<Profile>::failure(
                        Error{ErrorCode::overflow, "input byte accounting overflow"});
                }
                decoded = decode_operation_with_digest(operation_name.value(), *sources,
                                                       *parameters, *outputs);
            } else {
                decoded = decode_operation_with_digest(operation_name.value(), *sources,
                                                       *parameters, *outputs);
            }
        } else {
            decoded = decode_operation_with_digest(operation_name.value(), *sources, *parameters,
                                                   *outputs);
        }
        if (!decoded)
            return Result<Profile>::failure(decoded.error());
        JobSize size = JobSize::normal;
        if (size_name.value() == "heavy")
            size = JobSize::heavy;
        else if (size_name.value() == "jumbo")
            size = JobSize::jumbo;
        else if (size_name.value() != "normal")
            return Result<Profile>::failure(
                Error{ErrorCode::invalid_input, "profile family size is invalid"});
        decoded_families.push_back(Family{name.value(), std::move(decoded).value().operation, size,
                                          std::move(decoded).value().digest});
    }
    return Result<Profile>::success(Profile{
        std::move(version).value(), std::move(rom_sha1).value(), std::move(lua_digest).value(),
        AssetContract{revision.value(), script_api.value(), std::move(source_digest).value(),
                      std::move(literal).value()},
        std::move(decoded_families)});
}

Result<JobRef> decode_job_ref(const InputValue& value) {
    if (!request_exact_fields(value, {"family", "selector"}))
        return Result<JobRef>::failure(Error{
            ErrorCode::invalid_input, "emission job reference has unknown or missing fields"});
    auto family = request_string_field(value, "family");
    const auto* selector = request_field(value, "selector");
    if (!family || selector == nullptr || !selector->is_table()) {
        return Result<JobRef>::failure(
            Error{ErrorCode::invalid_input, "emission job reference is invalid"});
    }
    auto key = encode_selector(family.value(), *selector);
    if (!key)
        return Result<JobRef>::failure(key.error());
    return Result<JobRef>::success(JobRef{std::move(family).value(), std::move(key).value()});
}

Result<std::vector<JobRef>> decode_job_refs(const InputValue& value) {
    if (!value.is_table())
        return Result<std::vector<JobRef>>::failure(
            Error{ErrorCode::invalid_input, "job reference list must be a sequence"});
    const auto& table = value.as_table();
    std::vector<std::pair<std::int64_t, const InputValue*>> ordered;
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return Result<std::vector<JobRef>>::failure(
                Error{ErrorCode::invalid_input, "job reference list must be a sequence"});
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    std::vector<JobRef> result;
    result.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return Result<std::vector<JobRef>>::failure(
                Error{ErrorCode::invalid_input, "job reference list contains a sequence gap"});
        auto ref = decode_job_ref(*ordered[index].second);
        if (!ref)
            return Result<std::vector<JobRef>>::failure(ref.error());
        result.push_back(std::move(ref).value());
    }
    return Result<std::vector<JobRef>>::success(std::move(result));
}

Result<Restore> decode_restore(const InputValue& value) {
    if (!request_exact_fields(value, {"omit"}))
        return Result<Restore>::failure(
            Error{ErrorCode::invalid_input, "restore has unknown or missing fields"});
    const auto* omit = request_field(value, "omit");
    if (omit == nullptr)
        return Result<Restore>::failure(
            Error{ErrorCode::invalid_input, "restore omission list is missing"});
    auto decoded = decode_job_refs(*omit);
    if (!decoded)
        return Result<Restore>::failure(decoded.error());
    return Result<Restore>::success(Restore{std::move(decoded).value()});
}

Result<BundleFinalize> decode_finalize(const InputValue& value) {
    if (!request_exact_fields(value, {"records", "references"}))
        return Result<BundleFinalize>::failure(
            Error{ErrorCode::invalid_input, "finalize payload has unknown or missing fields"});
    const auto sequence = [](const InputValue& table_value) {
        using Ordered = std::vector<std::pair<std::int64_t, const InputValue*>>;
        Ordered ordered;
        if (!table_value.is_table())
            return Result<Ordered>::failure(
                Error{ErrorCode::invalid_input, "finalize sequence is invalid"});
        const auto& table = table_value.as_table();
        ordered.reserve(table.keys.size());
        for (std::size_t index = 0; index < table.keys.size(); ++index) {
            const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
            if (position == nullptr || *position <= 0)
                return Result<Ordered>::failure(
                    Error{ErrorCode::invalid_input, "finalize sequence must be dense"});
            ordered.emplace_back(*position, &table.values[index]);
        }
        std::sort(ordered.begin(), ordered.end(),
                  [](const auto& left, const auto& right) { return left.first < right.first; });
        for (std::size_t index = 0; index < ordered.size(); ++index) {
            if (ordered[index].first != static_cast<std::int64_t>(index + 1))
                return Result<Ordered>::failure(
                    Error{ErrorCode::invalid_input, "finalize sequence must be dense"});
        }
        return Result<Ordered>::success(std::move(ordered));
    };
    const auto* records_value = request_field(value, "records");
    const auto* references_value = request_field(value, "references");
    if (records_value == nullptr || references_value == nullptr)
        return Result<BundleFinalize>::failure(
            Error{ErrorCode::invalid_input, "finalize payload is incomplete"});
    auto records = sequence(*records_value);
    if (!records)
        return Result<BundleFinalize>::failure(records.error());
    BundleFinalize finalize;
    for (const auto& [_, record_value] : records.value()) {
        if (!request_exact_fields(*record_value, {"role", "kind", "value"}))
            return Result<BundleFinalize>::failure(
                Error{ErrorCode::invalid_input, "finalize record fields are invalid"});
        const auto* role = request_field(*record_value, "role");
        const auto* kind = request_field(*record_value, "kind");
        const auto* payload = request_field(*record_value, "value");
        if (role == nullptr || kind == nullptr || payload == nullptr || !role->is_string() ||
            role->as_string().empty() || !kind->is_string())
            return Result<BundleFinalize>::failure(
                Error{ErrorCode::invalid_input, "finalize record fields are invalid"});
        BundleRecord record;
        record.role = role->as_string();
        if (kind->as_string() == "lua") {
            auto literal = decode_plain_literal(*payload);
            if (!literal)
                return Result<BundleFinalize>::failure(literal.error());
            record.literal = std::move(literal).value();
        } else if (kind->as_string() == "bytes") {
            record.bytes_kind = true;
            if (payload->is_bytes()) {
                record.bytes = payload->as_bytes();
            } else if (payload->is_string()) {
                const std::string& text = payload->as_string();
                auto builder = storage::BufferBuilder::create(text.size());
                if (!builder)
                    return Result<BundleFinalize>::failure(builder.error());
                auto appended = builder.value().append(std::as_bytes(std::span(text)));
                if (!appended)
                    return Result<BundleFinalize>::failure(appended.error());
                auto sealed = std::move(builder).value().seal();
                if (!sealed)
                    return Result<BundleFinalize>::failure(sealed.error());
                record.bytes = std::move(sealed).value();
            } else {
                return Result<BundleFinalize>::failure(
                    Error{ErrorCode::invalid_input, "finalize bytes record is invalid"});
            }
        } else {
            return Result<BundleFinalize>::failure(
                Error{ErrorCode::invalid_input, "finalize record kind is invalid"});
        }
        finalize.records.push_back(std::move(record));
    }
    auto references = sequence(*references_value);
    if (!references)
        return Result<BundleFinalize>::failure(references.error());
    for (const auto& [_, reference_value] : references.value()) {
        if (!reference_value->is_string())
            return Result<BundleFinalize>::failure(
                Error{ErrorCode::invalid_input, "finalize reference is invalid"});
        finalize.references.push_back(reference_value->as_string());
    }
    return Result<BundleFinalize>::success(std::move(finalize));
}

Result<RequestPlan> decode_request_plan(const InputValue& value) {
    if (!request_exact_fields(value, {"roots", "jobs"}))
        return Result<RequestPlan>::failure(
            Error{ErrorCode::invalid_input, "request plan has unknown or missing fields"});
    const auto* roots = request_field(value, "roots");
    const auto* jobs = request_field(value, "jobs");
    if (roots == nullptr || jobs == nullptr || !jobs->is_table())
        return Result<RequestPlan>::failure(
            Error{ErrorCode::invalid_input, "request plan is incomplete"});
    auto decoded_roots = decode_job_refs(*roots);
    if (!decoded_roots)
        return Result<RequestPlan>::failure(decoded_roots.error());
    RequestPlan plan;
    plan.roots = std::move(decoded_roots).value();
    const auto& table = jobs->as_table();
    std::vector<std::pair<std::int64_t, const InputValue*>> ordered;
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return Result<RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request jobs must be a sequence"});
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    plan.jobs.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return Result<RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request jobs contain a sequence gap"});
        const auto& definition = *ordered[index].second;
        const bool definition_fields =
            request_exact_fields(definition, {"family", "selector", "depends"}) ||
            request_exact_fields(definition, {"family", "selector", "depends", "finalize"});
        if (!definition_fields)
            return Result<RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request job has unknown or missing fields"});
        const auto* depends = request_field(definition, "depends");
        auto family = request_string_field(definition, "family");
        const auto* selector = request_field(definition, "selector");
        if (!family || selector == nullptr || !selector->is_table() || depends == nullptr)
            return Result<RequestPlan>::failure(
                Error{ErrorCode::invalid_input, "request job definition is invalid"});
        auto encoded_selector = encode_selector(family.value(), *selector);
        if (!encoded_selector)
            return Result<RequestPlan>::failure(encoded_selector.error());
        Result<JobRef> ref =
            Result<JobRef>::success(JobRef{std::move(family).value(), std::move(encoded_selector).value()});
        auto decoded_depends = decode_job_refs(*depends);
        if (!decoded_depends)
            return Result<RequestPlan>::failure(decoded_depends.error());
        JobDefinition job_definition;
        job_definition.ref = std::move(ref).value();
        job_definition.depends = std::move(decoded_depends).value();
        if (const auto* finalize_value = request_field(definition, "finalize");
            finalize_value != nullptr) {
            auto decoded_finalize = decode_finalize(*finalize_value);
            if (!decoded_finalize)
                return Result<RequestPlan>::failure(decoded_finalize.error());
            job_definition.finalize = std::move(decoded_finalize).value();
        }
        plan.jobs.push_back(std::move(job_definition));
    }
    return Result<RequestPlan>::success(std::move(plan));
}

Result<ScopePlan> decode_scope_plan(const InputValue& value) {
    if (!request_exact_fields(value, {"milestones", "complete"}))
        return Result<ScopePlan>::failure(
            Error{ErrorCode::invalid_input, "scope plan has unknown or missing fields"});
    const auto* milestones = request_field(value, "milestones");
    const auto* complete = request_field(value, "complete");
    if (milestones == nullptr || !milestones->is_table() || complete == nullptr)
        return Result<ScopePlan>::failure(
            Error{ErrorCode::invalid_input, "scope plan is incomplete"});
    auto complete_roots = decode_job_refs(*complete);
    if (!complete_roots)
        return Result<ScopePlan>::failure(complete_roots.error());
    std::vector<std::pair<std::int64_t, const InputValue*>> ordered;
    const auto& table = milestones->as_table();
    ordered.reserve(table.keys.size());
    for (std::size_t index = 0; index < table.keys.size(); ++index) {
        const auto* position = std::get_if<std::int64_t>(&table.keys[index]);
        if (position == nullptr || *position <= 0)
            return Result<ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "milestones must be a sequence"});
        ordered.emplace_back(*position, &table.values[index]);
    }
    std::sort(ordered.begin(), ordered.end(),
              [](const auto& left, const auto& right) { return left.first < right.first; });
    ScopePlan result;
    result.complete = std::move(complete_roots).value();
    result.milestones.reserve(ordered.size());
    for (std::size_t index = 0; index < ordered.size(); ++index) {
        if (ordered[index].first != static_cast<std::int64_t>(index + 1))
            return Result<ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "milestones contain a sequence gap"});
        if (!request_exact_fields(*ordered[index].second, {"name", "roots"}))
            return Result<ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "scope milestone has unknown or missing fields"});
        auto name = request_string_field(*ordered[index].second, "name");
        const auto* roots = request_field(*ordered[index].second, "roots");
        if (!name || roots == nullptr)
            return Result<ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "scope milestone is incomplete"});
        auto decoded_roots = decode_job_refs(*roots);
        if (!decoded_roots)
            return Result<ScopePlan>::failure(decoded_roots.error());
        result.milestones.push_back(
            ScopeRoots{std::move(name).value(), std::move(decoded_roots).value()});
    }
    return Result<ScopePlan>::success(std::move(result));
}

} // namespace portemon::runtime::producer
