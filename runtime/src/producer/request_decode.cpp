// Request/profile decoding over InputValue trees (operation_support
// field helpers); this layer never touches a lua_State.
#include "runtime/src/producer/request_decode.hpp"

#include "runtime/src/codec/value.hpp"
#include "runtime/src/producer/operation.hpp"
#include "runtime/src/producer/operation_support.hpp"
#include "runtime/src/producer/selector.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <optional>
#include <thread>
#include <utility>
#include <vector>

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
            Error{ErrorCode::invalid_input,
                  "profile string field '" + std::string(name) + "' is missing or invalid"});
    return Result<std::string>::success(item->as_string());
}

Result<std::uint64_t> request_integer_field(const InputValue& value, std::string_view name) {
    const auto* item = request_field(value, name);
    if (item == nullptr || !item->is_number() || item->as_number() < 1.0 ||
        std::trunc(item->as_number()) != item->as_number() ||
        item->as_number() >= 18446744073709551616.0) {
        return Result<std::uint64_t>::failure(
            Error{ErrorCode::invalid_input,
                  "profile integer field '" + std::string(name) + "' is missing or invalid"});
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

namespace {

// One dense-sequence reader for every request list: the shared
// input_array does the ordering/gap check; the context names the
// field in the error.
Result<std::vector<const InputValue*>> request_sequence(const InputValue& value,
                                                        std::string_view context) {
    std::vector<const InputValue*> items;
    if (!value.is_table() || !operation_detail::input_array(&value, items))
        return Result<std::vector<const InputValue*>>::failure(
            Error{ErrorCode::invalid_input, std::string(context) + " must be a dense sequence"});
    return Result<std::vector<const InputValue*>>::success(std::move(items));
}

} // namespace

namespace {

// emit.bytes accepts its payload as text at the request boundary;
// rebuild it as an owned byte value so decode_operation sees the one
// canonical shape. Every other operation decodes its tree as given.
Result<DecodedOperation>
decode_family_operation(const std::string& operation_name, const InputValue& sources,
                        const InputValue& parameters, const InputValue& outputs,
                        const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (operation_name == "emit.bytes" && sources.is_table()) {
        const auto* source_bytes = request_field(sources, "bytes");
        if (source_bytes != nullptr && source_bytes->is_string()) {
            if (!request_exact_fields(sources, {"bytes"}))
                return Result<DecodedOperation>::failure(
                    Error{ErrorCode::invalid_input, "emit.bytes sources have extra fields"});
            const std::string& text = source_bytes->as_string();
            auto builder = storage::BufferBuilder::create(text.size(), accounting,
                                                          storage::ByteCategory::prepared);
            if (!builder)
                return Result<DecodedOperation>::failure(builder.error());
            auto appended = builder.value().append(std::as_bytes(std::span(text)));
            if (!appended)
                return Result<DecodedOperation>::failure(appended.error());
            auto sealed = std::move(builder).value().seal();
            if (!sealed)
                return Result<DecodedOperation>::failure(sealed.error());
            auto bytes = InputValue::bytes(std::move(sealed).value());
            if (!bytes)
                return Result<DecodedOperation>::failure(bytes.error());
            std::vector<InputKey> keys;
            keys.emplace_back(std::string("bytes"));
            std::vector<InputValue> values;
            values.push_back(std::move(bytes).value());
            auto rebuilt = InputValue::table(std::move(keys), std::move(values));
            if (!rebuilt)
                return Result<DecodedOperation>::failure(rebuilt.error());
            return decode_operation_with_digest(operation_name, rebuilt.value(), parameters,
                                                outputs);
        }
        if (source_bytes != nullptr && source_bytes->is_bytes() &&
            !source_bytes->as_bytes()->ensure_charge(accounting, storage::ByteCategory::prepared)) {
            return Result<DecodedOperation>::failure(
                Error{ErrorCode::overflow, "input byte accounting overflow"});
        }
    }
    return decode_operation_with_digest(operation_name, sources, parameters, outputs);
}

Result<Family> decode_family(const InputValue* family,
                             const std::shared_ptr<storage::ByteAccounting>& accounting) {
    if (!request_exact_fields(*family,
                              {"name", "operation", "sources", "parameters", "outputs", "size"}))
        return Result<Family>::failure(
            Error{ErrorCode::invalid_input, "profile family has unknown or missing fields"});
    auto name = request_string_field(*family, "name");
    auto operation_name = request_string_field(*family, "operation");
    auto size_name = request_string_field(*family, "size");
    const auto* sources = request_field(*family, "sources");
    const auto* parameters = request_field(*family, "parameters");
    const auto* outputs = request_field(*family, "outputs");
    if (!name || !operation_name || !size_name || sources == nullptr || parameters == nullptr ||
        outputs == nullptr) {
        return Result<Family>::failure(
            Error{ErrorCode::invalid_input, "profile family fields are incomplete"});
    }
    auto decoded = decode_family_operation(operation_name.value(), *sources, *parameters, *outputs,
                                           accounting);
    if (!decoded)
        return Result<Family>::failure(
            Error{decoded.error().code, operation_name.value() + ": " + decoded.error().context});
    JobSize size = JobSize::normal;
    if (size_name.value() == "heavy")
        size = JobSize::heavy;
    else if (size_name.value() == "jumbo")
        size = JobSize::jumbo;
    else if (size_name.value() != "normal")
        return Result<Family>::failure(
            Error{ErrorCode::invalid_input, "profile family size is invalid"});
    auto decoded_operation = std::move(decoded).value();
    return Result<Family>::success(Family{std::move(name).value(),
                                          std::move(decoded_operation.operation), size,
                                          std::move(decoded_operation.digest)});
}

// Families decode independently (operation decoding plus the operation
// input digest dominate select), so a few short-lived threads claim them in
// order; the reported failure is the first family's in profile order.
Result<std::vector<Family>>
decode_families(const std::vector<const InputValue*>& values,
                const std::shared_ptr<storage::ByteAccounting>& accounting) {
    constexpr std::size_t maximum_threads = 4;
    constexpr std::size_t families_per_thread = 64;
    std::vector<std::unique_ptr<Result<Family>>> decoded(values.size());
    std::atomic<std::size_t> next{0};
    const auto work = [&] {
        for (std::size_t index = next.fetch_add(1); index < values.size();
             index = next.fetch_add(1))
            decoded[index] =
                std::make_unique<Result<Family>>(decode_family(values[index], accounting));
    };
    const std::size_t threads = std::min<std::size_t>(
        {maximum_threads, std::max<std::size_t>(1, std::thread::hardware_concurrency()),
         values.size() / families_per_thread + 1});
    {
        std::vector<std::jthread> helpers;
        helpers.reserve(threads - 1);
        for (std::size_t index = 1; index < threads; ++index)
            helpers.emplace_back(work);
        work();
    }
    std::vector<Family> families;
    families.reserve(values.size());
    for (auto& item : decoded) {
        if (!*item)
            return Result<std::vector<Family>>::failure(item->error());
        families.push_back(std::move(*item).value());
    }
    return Result<std::vector<Family>>::success(std::move(families));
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

    auto family_values = request_sequence(*families, "profile families");
    if (!family_values)
        return Result<Profile>::failure(family_values.error());
    auto decoded_families = decode_families(family_values.value(), accounting);
    if (!decoded_families)
        return Result<Profile>::failure(decoded_families.error());
    return Result<Profile>::success(Profile{
        std::move(version).value(), std::move(rom_sha1).value(), std::move(lua_digest).value(),
        AssetContract{revision.value(), script_api.value(), std::move(source_digest).value(),
                      std::move(literal).value()},
        std::move(decoded_families).value()});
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
    auto items = request_sequence(value, "job reference list");
    if (!items)
        return Result<std::vector<JobRef>>::failure(items.error());
    std::vector<JobRef> result;
    result.reserve(items.value().size());
    for (const InputValue* item : items.value()) {
        auto ref = decode_job_ref(*item);
        if (!ref)
            return Result<std::vector<JobRef>>::failure(ref.error());
        result.push_back(std::move(ref).value());
    }
    return Result<std::vector<JobRef>>::success(std::move(result));
}

Result<std::vector<LiteralKey>> decode_leaf_path(const InputValue& path) {
    auto items = request_sequence(path, "leaf path");
    if (!items)
        return Result<std::vector<LiteralKey>>::failure(items.error());
    std::vector<LiteralKey> keys;
    keys.reserve(items.value().size());
    for (const InputValue* item : items.value()) {
        if (item->is_string()) {
            keys.push_back(LiteralKey{item->as_string()});
        } else if (item->is_number() && std::trunc(item->as_number()) == item->as_number() &&
                   std::fabs(item->as_number()) < 9007199254740992.0) {
            keys.push_back(LiteralKey{static_cast<std::int64_t>(item->as_number())});
        } else {
            return Result<std::vector<LiteralKey>>::failure(
                Error{ErrorCode::invalid_input, "leaf path keys must be strings or integers"});
        }
    }
    return Result<std::vector<LiteralKey>>::success(std::move(keys));
}

Result<LeafRef> decode_leaf_ref(const InputValue& ref, const InputValue& path) {
    auto job = decode_job_ref(ref);
    if (!job)
        return Result<LeafRef>::failure(job.error());
    auto keys = decode_leaf_path(path);
    if (!keys)
        return Result<LeafRef>::failure(keys.error());
    return Result<LeafRef>::success(LeafRef{
        std::move(job.value().family), std::move(job.value().selector), std::move(keys).value()});
}

Result<std::vector<DeclaredJob>> decode_declared_jobs(const InputValue& value) {
    auto items = request_sequence(value, "declared jobs");
    if (!items)
        return Result<std::vector<DeclaredJob>>::failure(items.error());
    std::vector<DeclaredJob> jobs;
    jobs.reserve(items.value().size());
    for (const InputValue* item : items.value()) {
        const bool finalizer_field =
            request_exact_fields(*item, {"family", "selector", "depends", "finalizer"});
        if (!finalizer_field && !request_exact_fields(*item, {"family", "selector", "depends"}))
            return Result<std::vector<DeclaredJob>>::failure(
                Error{ErrorCode::invalid_input, "declared job has unknown or missing fields"});
        auto family = request_string_field(*item, "family");
        const auto* selector = request_field(*item, "selector");
        const auto* depends = request_field(*item, "depends");
        if (!family || selector == nullptr || !selector->is_table() || depends == nullptr)
            return Result<std::vector<DeclaredJob>>::failure(
                Error{ErrorCode::invalid_input, "declared job is invalid"});
        auto encoded_selector = encode_selector(family.value(), *selector);
        if (!encoded_selector)
            return Result<std::vector<DeclaredJob>>::failure(encoded_selector.error());
        auto decoded_depends = decode_job_refs(*depends);
        if (!decoded_depends)
            return Result<std::vector<DeclaredJob>>::failure(decoded_depends.error());
        DeclaredJob job;
        job.ref = JobRef{std::move(family).value(), std::move(encoded_selector).value()};
        job.depends = std::move(decoded_depends).value();
        if (finalizer_field) {
            const auto* finalizer = request_field(*item, "finalizer");
            if (finalizer == nullptr || !finalizer->is_boolean())
                return Result<std::vector<DeclaredJob>>::failure(
                    Error{ErrorCode::invalid_input, "declared job finalizer must be a boolean"});
            job.finalizer = finalizer->as_boolean();
        }
        jobs.push_back(std::move(job));
    }
    return Result<std::vector<DeclaredJob>>::success(std::move(jobs));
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
        return request_sequence(table_value, "finalize sequence");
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
    for (const InputValue* record_value : records.value()) {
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
            if (payload->is_literal()) {
                record.literal = payload->as_literal();
            } else {
                auto literal = decode_plain_literal(*payload);
                if (!literal)
                    return Result<BundleFinalize>::failure(literal.error());
                record.literal = std::move(literal).value();
            }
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
    for (const InputValue* reference_value : references.value()) {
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
    auto ordered = request_sequence(*jobs, "request jobs");
    if (!ordered)
        return Result<RequestPlan>::failure(ordered.error());
    plan.jobs.reserve(ordered.value().size());
    for (const InputValue* definition_value : ordered.value()) {
        const auto& definition = *definition_value;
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
        auto decoded_depends = decode_job_refs(*depends);
        if (!decoded_depends)
            return Result<RequestPlan>::failure(decoded_depends.error());
        JobDefinition job_definition;
        job_definition.ref = JobRef{std::move(family).value(), std::move(encoded_selector).value()};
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
    auto ordered = request_sequence(*milestones, "scope milestones");
    if (!ordered)
        return Result<ScopePlan>::failure(ordered.error());
    ScopePlan result;
    result.complete = std::move(complete_roots).value();
    result.milestones.reserve(ordered.value().size());
    for (const InputValue* milestone : ordered.value()) {
        if (!request_exact_fields(*milestone, {"name", "roots"}))
            return Result<ScopePlan>::failure(
                Error{ErrorCode::invalid_input, "scope milestone has unknown or missing fields"});
        auto name = request_string_field(*milestone, "name");
        const auto* roots = request_field(*milestone, "roots");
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
