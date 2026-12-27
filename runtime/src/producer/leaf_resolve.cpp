// Worker-side substitution of finalize leaf references.
#include "runtime/src/producer/leaf_resolve.hpp"

#include "runtime/src/producer/result_projection.hpp"

#include <algorithm>
#include <cstdint>
#include <memory>
#include <string>
#include <utility>
#include <variant>

namespace portemon::runtime::producer {
namespace {

constexpr std::size_t maximum_depth = 128;

std::string describe(const LeafRef& leaf) {
    std::string text = leaf.family + ":" + leaf.selector + " path {";
    for (std::size_t index = 0; index < leaf.path.size(); ++index) {
        if (index != 0)
            text += ", ";
        if (const auto* name = std::get_if<std::string>(&leaf.path[index].value))
            text += "\"" + *name + "\"";
        else
            text += std::to_string(std::get<std::int64_t>(leaf.path[index].value));
    }
    return text + "}";
}

Result<LiteralValue> leaf_failure(const LeafRef& leaf, const char* reason) {
    return Result<LiteralValue>::failure(Error{
        ErrorCode::invalid_input, std::string("finalize leaf ") + describe(leaf) + ": " + reason});
}

// Tables projected from results are ordered; operation-built descriptors may
// not be, so a miss on the ordered probe falls back to a scan.
const LiteralValue* find_entry(const LiteralValue::Table& table, const LiteralKey& key) {
    const auto& entries = table.entries;
    const auto found = std::lower_bound(entries.begin(), entries.end(), key,
                                        [](const LiteralEntry& entry, const LiteralKey& wanted) {
                                            return entry.key.value < wanted.value;
                                        });
    if (found != entries.end() && found->key == key)
        return &found->value;
    const auto scanned =
        std::find_if(entries.begin(), entries.end(),
                     [&key](const LiteralEntry& entry) { return entry.key == key; });
    return scanned == entries.end() ? nullptr : &scanned->value;
}

} // namespace

Result<LiteralValue> LeafResolver::resolve(const LiteralValue& value) {
    return resolve_value(value, 0);
}

Result<LiteralValue> LeafResolver::resolve_leaf(const LeafRef& leaf) {
    const JobRef ref{leaf.family, leaf.selector};
    auto projected = projected_.find(ref);
    if (projected == projected_.end()) {
        auto dependency = find_dependency_artifact(dependencies_, ref);
        if (!dependency || dependency.value()->result == nullptr)
            return leaf_failure(leaf, "names a job that is not a declared dependency");
        auto value = project_result(*dependency.value()->result);
        if (!value)
            return value;
        projected = projected_.emplace(ref, std::move(value).value()).first;
    }
    const LiteralValue* current = &projected->second;
    for (const LiteralKey& key : leaf.path) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&current->value);
        if (table == nullptr || *table == nullptr)
            return leaf_failure(leaf, "path leaves the result");
        current = find_entry(**table, key);
        if (current == nullptr)
            return leaf_failure(leaf, "path is absent from the result");
    }
    if (std::holds_alternative<std::monostate>(current->value))
        return leaf_failure(leaf, "names an empty projection");
    return Result<LiteralValue>::success(*current);
}

Result<LiteralValue> LeafResolver::resolve_value(const LiteralValue& value, std::size_t depth) {
    if (depth > maximum_depth)
        return Result<LiteralValue>::failure(
            Error{ErrorCode::invalid_input, "finalize record is too deeply nested"});
    if (const auto* leaf = std::get_if<LiteralValue::LeafOwner>(&value.value)) {
        if (*leaf == nullptr)
            return Result<LiteralValue>::failure(
                Error{ErrorCode::invalid_input, "finalize leaf reference is empty"});
        return resolve_leaf(**leaf);
    }
    const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || *table == nullptr || !(*table)->has_leaves)
        return Result<LiteralValue>::success(value);
    auto resolved = std::make_shared<LiteralValue::Table>();
    resolved->entries.reserve((*table)->entries.size());
    for (const LiteralEntry& entry : (*table)->entries) {
        auto item = resolve_value(entry.value, depth + 1);
        if (!item)
            return item;
        resolved->entries.push_back(LiteralEntry{entry.key, std::move(item).value()});
    }
    return Result<LiteralValue>::success(
        LiteralValue{LiteralValue::TableOwner(std::move(resolved))});
}

} // namespace portemon::runtime::producer
