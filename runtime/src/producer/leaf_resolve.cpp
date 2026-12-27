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

} // namespace

const LiteralValue* find_projection_entry(const LiteralValue::Table& table, const LiteralKey& key,
                                          bool ordered) {
    const auto& entries = table.entries;
    const auto found = std::lower_bound(entries.begin(), entries.end(), key,
                                        [](const LiteralEntry& entry, const LiteralKey& wanted) {
                                            return entry.key.value < wanted.value;
                                        });
    if (found != entries.end() && found->key == key)
        return &found->value;
    if (ordered)
        return nullptr;
    const auto scanned =
        std::find_if(entries.begin(), entries.end(),
                     [&key](const LiteralEntry& entry) { return entry.key == key; });
    return scanned == entries.end() ? nullptr : &scanned->value;
}

bool projection_is_ordered(const LiteralValue& value) {
    const auto* table = std::get_if<LiteralValue::TableOwner>(&value.value);
    if (table == nullptr || *table == nullptr)
        return true;
    const auto& entries = (*table)->entries;
    if (!std::is_sorted(
            entries.begin(), entries.end(),
            [](const LiteralEntry& a, const LiteralEntry& b) { return a.key.value < b.key.value; }))
        return false;
    return std::all_of(entries.begin(), entries.end(), [](const LiteralEntry& entry) {
        return projection_is_ordered(entry.value);
    });
}

Result<std::shared_ptr<const ProjectedResult>> make_projection(const OperationResult& result) {
    auto value = project_result(result);
    if (!value)
        return Result<std::shared_ptr<const ProjectedResult>>::failure(value.error());
    auto projected = std::make_shared<ProjectedResult>();
    projected->value = std::move(value).value();
    projected->ordered = projection_is_ordered(projected->value);
    return Result<std::shared_ptr<const ProjectedResult>>::success(std::move(projected));
}

Result<const LiteralValue*> walk_projection_path(const LiteralValue& projected,
                                                 const std::vector<LiteralKey>& path) {
    const LiteralValue* current = &projected;
    for (const LiteralKey& key : path) {
        const auto* table = std::get_if<LiteralValue::TableOwner>(&current->value);
        if (table == nullptr || *table == nullptr)
            return Result<const LiteralValue*>::failure(
                Error{ErrorCode::invalid_input, "path leaves the result"});
        current = find_projection_entry(**table, key, false);
        if (current == nullptr)
            return Result<const LiteralValue*>::failure(
                Error{ErrorCode::invalid_input, "path is absent from the result"});
    }
    return Result<const LiteralValue*>::success(current);
}

Result<LiteralValue> LeafResolver::resolve(const LiteralValue& value) {
    return resolve_value(value, 0);
}

Result<LiteralValue> LeafResolver::resolve_leaf(const LeafRef& leaf) {
    const JobRef ref{leaf.family, leaf.selector};
    auto projected = projected_.find(ref);
    if (projected == projected_.end()) {
        auto dependency = find_dependency_artifact(dependencies_, ref);
        if (!dependency ||
            (dependency.value()->projection == nullptr && dependency.value()->result == nullptr))
            return leaf_failure(leaf, "names a job that is not a declared dependency");
        auto projection = dependency.value()->projection;
        if (projection == nullptr) {
            auto made = make_projection(*dependency.value()->result);
            if (!made)
                return Result<LiteralValue>::failure(made.error());
            projection = std::move(made).value();
        }
        projected = projected_.emplace(ref, std::move(projection)).first;
    }
    auto walked = walk_projection_path(projected->second->value, leaf.path);
    if (!walked)
        return leaf_failure(leaf, walked.error().context.c_str());
    const LiteralValue& current = *walked.value();
    if (std::holds_alternative<std::monostate>(current.value))
        return leaf_failure(leaf, "names an empty projection");
    return Result<LiteralValue>::success(current);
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
