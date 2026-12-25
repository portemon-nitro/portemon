// Closed immutable operation configurations and results.
#pragma once

#include "runtime/src/codec/value.hpp"
#include "runtime/src/error.hpp"
#include "runtime/src/producer/ui/raster.hpp"
#include "runtime/src/storage/buffer.hpp"

#include <array>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <variant>
#include <vector>

#include "runtime/src/producer/operation/emit.hpp"

#include "runtime/src/producer/operation/raster.hpp"

#include "runtime/src/producer/operation/g2d_operation.hpp"

#include "runtime/src/producer/operation/source.hpp"

#include "runtime/src/producer/operation/map.hpp"

#include "runtime/src/producer/operation/field.hpp"

#include "runtime/src/producer/operation/ui_data.hpp"

#include "runtime/src/producer/operation/model.hpp"

#include "runtime/src/producer/operation/audio.hpp"

#include "runtime/src/producer/operation/mons.hpp"

#include "runtime/src/producer/operation/items.hpp"

#include "runtime/src/producer/operation/care.hpp"

#include "runtime/src/producer/operation/actors.hpp"
#include "runtime/src/producer/operation/follower.hpp"

#include "runtime/src/producer/operation/battle.hpp"

#include "runtime/src/producer/operation/catalog.hpp"

#include "runtime/src/producer/operation/battle_scene.hpp"

#include "runtime/src/producer/operation/battle_effect.hpp"

namespace portemon::runtime::producer {

using Operation = std::variant<
    EmitBytes, EmitLuaData, G2dScreen, G2dTileGrid, FieldCellOperation, MapOperation,
    FieldCameraOperation, FieldWeatherOperation, FieldEmotesOperation, FieldMessageBankOperation,
    FieldFontOperation, AudioBankOperation, AudioCatalogOperation, MonCatalogOperation,
    MonLayoutOperation, MonIconVisualOperation, MonPortraitVisualOperation,
    MonIndexedPortraitOperation, MonFootprintAtlasOperation, MonPagePackOperation, ItemsOperation,
    PokemonCareOperation, FollowerInteractionsOperation, FieldActorVisualsOperation,
    FieldActorLoaderVisualsOperation, AudioSummaryOperation, ScriptMemberOperation,
    ScriptSummaryOperation, TrainersOperation, EmitBundle, RasterComposeOperation,
    RasterMetricsOperation, G2dCellOperation, G2dCellBankOperation, G2dArchiveScanOperation,
    G2dTilesOperation, G2dAnimationOperation, G2dColumnFramesOperation, G2dPaletteOperation,
    MessageEntriesOperation, SourceFactsOperation, PhonebookOperation, ResdatValidateOperation,
    G2dAnimationMetadataOperation, RasterPackOperation, G2dResdatFramesOperation, G3dModelOperation,
    PatternModelOperation, BuildingModelOperation, RasterIndexedHighlightsOperation,
    SplParticlesOperation, OverlayWordsOperation, SourcePlan, FieldCellIndexOperation,
    WorldCatalogOperation, MapDataOperation, BattleDataOperation, PokedexDataOperation,
    EncountersOperation, PictureTracksOperation, EasyChatDataOperation, G2dCatalogResourceOperation,
    BattleSceneOperation, BattleEffectOperation, FollowerModelTexturesOperation>;

// Immutable ownership handle for an admitted operation configuration.
// Session/job adoption is tracked outside this header; new owned
// signatures pass OperationPtr where ownership transfers.
using OperationPtr = std::shared_ptr<const Operation>;

struct MapSelector final {
    std::uint32_t map_id;
    friend bool operator==(const MapSelector&, const MapSelector&) = default;
};

struct MessageBankSelector final {
    std::uint32_t bank_id;
    friend bool operator==(const MessageBankSelector&, const MessageBankSelector&) = default;
};

struct AudioBankSelector final {
    std::uint32_t bank_id;
    friend bool operator==(const AudioBankSelector&, const AudioBankSelector&) = default;
};

struct MonIconPageSelector final {
    std::uint32_t page_id;
    friend bool operator==(const MonIconPageSelector&, const MonIconPageSelector&) = default;
};

struct MonIconVisualSelector final {
    std::uint32_t naix;
    std::uint32_t palette;
    friend bool operator==(const MonIconVisualSelector&, const MonIconVisualSelector&) = default;
};

struct MonPortraitVisualSelector final {
    std::uint32_t archive_id;
    std::uint32_t character_member_id;
    std::uint32_t palette_member_id;
    friend bool operator==(const MonPortraitVisualSelector&,
                           const MonPortraitVisualSelector&) = default;
};

struct BattleTrainerPictureSelector final {
    bool front = true;
    std::string class_key;
    friend bool operator==(const BattleTrainerPictureSelector&,
                           const BattleTrainerPictureSelector&) = default;
};

struct BattleBallSelector final {
    std::string item_key;
    friend bool operator==(const BattleBallSelector&, const BattleBallSelector&) = default;
};

struct OpeningSceneSelector final {
    std::uint32_t scene_number = 0;
    friend bool operator==(const OpeningSceneSelector&, const OpeningSceneSelector&) = default;
};

struct AudioBankPlan final {
    std::uint32_t bank_id;
    std::vector<std::uint32_t> sequence_ids;
    friend bool operator==(const AudioBankPlan&, const AudioBankPlan&) = default;
};

struct ScriptMemberSelector final {
    std::uint32_t member_id;
    friend bool operator==(const ScriptMemberSelector&, const ScriptMemberSelector&) = default;
};

using OperationSelector =
    std::variant<std::monostate, SourceCellSelector, MapSelector, MessageBankSelector,
                 AudioBankSelector, MonIconPageSelector, MonIconVisualSelector,
                 MonPortraitVisualSelector, ScriptMemberSelector, BattleTrainerPictureSelector,
                 BattleBallSelector, OpeningSceneSelector, BattleSceneSelector,
                 BattleEffectSelector, BundleSelector>;

// The single authority resolving an emit.bundle id-bound output path:
// admission validation and execution both derive the stem here, so the
// validated path and the published path can never diverge.
[[nodiscard]] Result<std::string> bundle_id_stem(const OperationSelector& selector);

using OperationResult = std::variant<
    std::monostate, SourceInventory, FieldCellResult, AudioCatalogResult, MonCatalogResult,
    MonLayoutResult, MonIconVisualResult, MonPortraitVisualResult, MonIndexedPortraitResult,
    MonFootprintAtlasResult, MonPagePackResult, AudioSummaryResult, ScriptMemberResult,
    ScriptSummaryResult, BundleDefinitionResult, RasterComposeResult, RasterMetricsResult,
    G2dCellResult, G2dCellBankResult, G2dArchiveScanResult, G2dTilesResult, G2dAnimationResult,
    G2dPaletteResult, MessageEntriesResult, SourceFactsResult, G2dAnimationMetadataResult,
    G2dAnimationBankResult, PhonebookResult, ResdatValidateResult, RasterPackResult,
    ResdatFramesResult, G3dModelResult, PatternModelResult, BuildingModelResult,
    RasterIndexedHighlightsResult, SplParticlesResult, PokemonCareCatalogResult,
    FollowerInteractionsCatalogResult, FieldActorVisualsResult, FieldActorLoaderVisualsResult,
    G2dScreenResult, G2dScreenRendersResult, OverlayWordsResult, FieldFontResult,
    PictureTracksResult, PokedexResult, G2dCatalogResourceResult, G2dCatalogResourcesResult,
    BattleSceneResult, BattleEffectResult, FollowerModelTexturesResult>;

[[nodiscard]] Result<std::monostate> validate_source_inventory(const SourceInventory& inventory);
[[nodiscard]] Result<std::monostate> validate_field_cell_result(const FieldCellResult& result);
[[nodiscard]] Result<std::monostate>
validate_operation_result_paths(const OperationResult& result,
                                const std::vector<std::string>& output_paths);

// LZ10 resolution for one stored G2D source per its reference mode
// (see Lz10Mode); declared here so producer tests pin the auto rule.
[[nodiscard]] Result<storage::ImmutableBuffer>
decompress_g2d_source(storage::ImmutableBuffer bytes, Lz10Mode mode,
                      const std::shared_ptr<storage::ByteAccounting>& accounting = nullptr);

[[nodiscard]] Result<Operation> decode_operation(const std::string& name,
                                                 const class InputValue& sources,
                                                 const class InputValue& parameters,
                                                 const class InputValue& outputs);

// A decoded operation plus the canonical digest of its input trees
// (sources, parameters, outputs). Profile admission mixes this digest
// into the producer identity instead of re-hashing decoded fields.
struct DecodedOperation final {
    Operation operation;
    std::string digest;
};

[[nodiscard]] Result<DecodedOperation>
decode_operation_with_digest(const std::string& name, const class InputValue& sources,
                             const class InputValue& parameters, const class InputValue& outputs);
[[nodiscard]] Result<OperationSelector> validate_selector(const Operation& operation,
                                                          const class InputValue& selector);
[[nodiscard]] Result<std::monostate> validate_operation_result(const Operation& operation,
                                                               const OperationResult& result);
[[nodiscard]] Result<std::monostate> validate_operation_result(const Operation& operation,
                                                               const OperationSelector& selector,
                                                               const OperationResult& result);

} // namespace portemon::runtime::producer
