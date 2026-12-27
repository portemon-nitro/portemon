// Shared synthetic-input builders for native runtime tests.
#pragma once

#include "runtime/src/producer/host.hpp"
#include "runtime/src/producer/input_value.hpp"
#include "runtime/src/producer/job.hpp"
#include "runtime/src/producer/operation/emit.hpp"
#include "runtime/src/producer/producer.hpp"
#include "runtime/src/producer/profile.hpp"
#include "runtime/tests/test_support.hpp"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>

namespace portemon::runtime::producer {

struct JobExecutorTestAccess final {
    static bool queue_source_inspection(JobExecutor& executor,
                                        const std::shared_ptr<rom::SourceInspectionState>& state,
                                        rom::SourceOwner source,
                                        std::shared_ptr<storage::ByteAccounting> accounting) {
        std::lock_guard lock(executor.mutex_);
        if (executor.tasks_.size() >= executor.queue_capacity_)
            return false;
        executor.tasks_.push_back(JobExecutor::SourceInspectionTask{
            state, std::move(source), rom::SourceInspectionQuery{}, std::move(accounting)});
        return true;
    }

    static bool cancel_queued_inspection(JobExecutor& executor,
                                         const std::shared_ptr<rom::SourceInspectionState>& state,
                                         rom::SourceOwner source) {
        std::optional<JobExecutor::SourceInspectionTask> removed;
        {
            std::lock_guard lock(executor.mutex_);
            executor.tasks_.push_back(JobExecutor::SourceInspectionTask{
                state, std::move(source), rom::SourceInspectionQuery{}, nullptr});
            InspectionTicket ticket(state, [] { return false; });
            PORTEMON_CHECK(ticket.status().state == "pending");
            removed = executor.cancel_source_inspection_locked(state);
        }
        return removed.has_value();
    }

    static void
    publish_inspection_completion(JobExecutor& executor,
                                  const std::shared_ptr<rom::SourceInspectionState>& state) {
        auto created = storage::BufferBuilder::create(0);
        if (!created)
            return;
        auto sealed = std::move(created).value().seal();
        if (!sealed)
            return;
        rom::SourceInspectionResult result{
            rom::FileInspection{0, std::move(sealed).value(), "", ""}};
        executor.publish_finished(JobExecutor::SourceInspectionFinished{
            state, Result<rom::SourceInspectionResult>::success(std::move(result))});
    }
};

} // namespace portemon::runtime::producer

namespace portemon::runtime::tests {

inline void put_u8(std::vector<std::byte>& bytes, std::size_t offset, std::uint8_t value) {
    bytes[offset] = static_cast<std::byte>(value);
}

inline void put_u16(std::vector<std::byte>& bytes, std::size_t offset, std::uint16_t value) {
    bytes[offset] = static_cast<std::byte>(value & 0xffU);
    bytes[offset + 1] = static_cast<std::byte>(value >> 8U);
}

inline void put_u32(std::vector<std::byte>& bytes, std::size_t offset, std::uint32_t value) {
    for (std::size_t index = 0; index < 4; ++index)
        bytes[offset + index] = static_cast<std::byte>((value >> (index * 8U)) & 0xffU);
}

inline void put_magic(std::vector<std::byte>& bytes, std::size_t offset, std::string_view magic) {
    for (std::size_t index = 0; index < magic.size(); ++index)
        bytes[offset + index] = static_cast<std::byte>(magic[index]);
}

using producer::InputKey;
using producer::InputValue;

inline InputValue table(std::vector<InputKey> keys, std::vector<InputValue> values) {
    auto result = InputValue::table(std::move(keys), std::move(values));
    PORTEMON_CHECK(result);
    return std::move(result).value();
}

template <typename... Values> InputValue record(std::vector<InputKey> keys, Values&&... values) {
    std::vector<InputValue> fields;
    fields.reserve(sizeof...(Values));
    (fields.push_back(std::forward<Values>(values)), ...);
    return table(std::move(keys), std::move(fields));
}

inline InputValue field(std::string key, InputValue value) {
    std::vector<InputValue> values;
    values.push_back(std::move(value));
    return table({InputKey{std::move(key)}}, std::move(values));
}

inline storage::ImmutableBuffer bytes(std::string_view source) {
    auto created = storage::BufferBuilder::create(source.size());
    PORTEMON_CHECK(created);
    if (!created)
        return {};
    auto builder = std::move(created).value();
    const auto appended = builder.append(std::as_bytes(std::span(source)));
    PORTEMON_CHECK(appended);
    if (!appended)
        return {};
    auto sealed = std::move(builder).seal();
    PORTEMON_CHECK(sealed);
    return sealed ? std::move(sealed).value() : storage::ImmutableBuffer{};
}

inline producer::LiteralValue literal_table(std::vector<producer::LiteralEntry> entries) {
    auto owner = std::make_shared<producer::LiteralValue::Table>();
    owner->entries = std::move(entries);
    return producer::LiteralValue{producer::LiteralValue::TableOwner(std::move(owner))};
}

inline producer::LiteralValue literal_array(std::vector<producer::LiteralValue> values) {
    std::vector<producer::LiteralEntry> entries;
    entries.reserve(values.size());
    for (std::size_t index = 0; index < values.size(); ++index)
        entries.push_back({producer::LiteralKey{static_cast<std::int64_t>(index + 1U)},
                           std::move(values[index])});
    return literal_table(std::move(entries));
}

inline const producer::LiteralValue* literal_field(const producer::LiteralValue& value,
                                                   std::string_view key) {
    const auto* table = std::get_if<producer::LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || !*table)
        return nullptr;
    for (const producer::LiteralEntry& entry : (*table)->entries) {
        const auto* name = std::get_if<std::string>(&entry.key.value);
        if (name != nullptr && *name == key)
            return &entry.value;
    }
    return nullptr;
}

inline producer::Profile profile_with(producer::Operation operation) {
    producer::Profile profile;
    profile.version_id = "synthetic-version";
    profile.rom_sha1 = std::string(40, 'a');
    profile.lua_digest = "d" + std::string(64, '1');
    profile.asset_contract =
        producer::AssetContract{23, 2, PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST, native_definitions()};
    profile.families.push_back(
        producer::Family{"fixture", std::move(operation), producer::JobSize::normal});
    return profile;
}

inline producer::EmitBytes byte_operation(storage::ImmutableBuffer source,
                                          std::string path = "data/generated/fixture.bin") {
    return producer::EmitBytes{std::move(source), producer::FileOutput{std::move(path)}};
}

class TestHostIo final : public producer::HostIo {
  public:
    void set_completion_notifier(std::function<void()>) override {}

    Result<std::monostate> submit(producer::IoToken, producer::IoRequest) override {
        return Result<std::monostate>::failure(
            Error{ErrorCode::terminal, "unexpected operation-test host request"});
    }
    std::vector<producer::IoCompletion> drain(std::size_t) override { return {}; }
    void cancel(producer::IoToken) override {}
    Result<std::monostate> close() override { return Result<std::monostate>::success(); }
};

} // namespace portemon::runtime::tests
