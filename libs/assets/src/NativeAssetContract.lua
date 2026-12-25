-- Native-owned generated format definitions: the exact cache/manifest/schema
-- fields stamped or validated by native encoders. Data-only; the aggregate
-- DerivedAssetContract merges these by reference and owns everything Lua-only.

local NativeAssetContract = {}

NativeAssetContract.map = {
  cacheFormat = "map-cache-v8",
  -- v15 carries the optional second-dungeon lighting records on
  -- dungeon areas (raw light type 2).
  sceneSchema = "g4-map-scene-v15",
  terrainSchema = "g4-terrain-surfaces-v1",
}

-- v7: a batch selects one draw out of a native `g4gx` model bank
-- (`{ file, drawIndex }`), a material selects a named `g4tx` texture and
-- palette (`{ file, textureName, paletteName }`), and a static material
-- carries its own alphaUsage instead of inheriting it from a compiled
-- texture record.
NativeAssetContract.model = {
  schema = "g4-model-v7",
}

NativeAssetContract.world = {
  schema = "g4-world-v2",
}

-- v3 adds independently published cell roots, dependency attestations, and
-- the calibration needed by both physical and logical scene consumers.
-- v4 keeps the v3 payload shape but serializes the physical-cell Y
-- origin through the canonical matrix-altitude conversion, so a stale
-- v3 cell with the old origin scale must rebuild.
-- v5 selects native model and texture banks from the cell's batches and
-- materials, and the shared cell assets are published as those banks.
NativeAssetContract.fieldCells = {
  cacheFormat = "field-cell-cache-v4",
  indexSchema = "g4-field-cell-index-v3",
  cellSchema = "g4-field-cell-v5",
}

NativeAssetContract.fieldCamera = {
  cacheFormat = "g4-field-camera-cache-v1",
  schema = "g4-field-camera-profiles-v1",
}

NativeAssetContract.fieldMapData = {
  cacheFormat = "g4-field-map-cache-v2",
  -- v20 carries the optional second-dungeon lighting records on
  -- dungeon areas (raw light type 2).
  fieldSchema = "g4-field-map-v20",
}

-- v9 splits the immediate facing refresh (344, MovePersonFacing) from the
-- event-default facing writer (341) into distinct operations, so stale
-- script data rebuilds instead of reading an immediate refresh as a
-- future default.
-- v8 adds the per-member transitive script asset-need closure
-- (memberAssetNeeds, sorted `kind:id` keys keyed by decimal member id,
-- possibly empty) and per-resource direct needs in the member attestation
-- sidecar (v3); older generated script data rebuilds.
-- v7 carries the deterministic per-member transitive script-audio closure
-- (memberAudioSequences, keyed by decimal member id, possibly empty) and
-- the v2 member attestation sidecar with per-resource direct audio and
-- cross-script targets, so a sparse field can demand exactly the audio
-- its scripts reach; older generated script data rebuilds.
-- v6 keeps the v5 layout and requires every complete-index resource
-- entry to carry its canonical decoded-resource hash (published per
-- member beside the bodies, joined into the index by the summary), so a
-- hashless older index rebuilds instead of reading as ready.
-- v5 moves the generation summary (index, provenance, coverage, marker)
-- under a `metadata/` child of the generation directory, disjoint from
-- the `members/` payload roots, so one summary publication can own the
-- metadata directory plus the active selector without replacing members.
-- v4 shards the generated corpus into immutable generations and member
-- roots. The active selector is separate from the generation contents.
-- v7 publishes one flat readable Lua bundle per nonempty script member
-- (scripts in source order plus their compact direct dependency facts and
-- the member coverage record), drops the per-resource hashes/provenance
-- sidecars, and selects the generation with one active index carrying the
-- logical resource mapping and per-member closures; v6 of the index keys
-- each resource by member and source script slot and carries no hashes.
NativeAssetContract.scripts = {
  cacheFormat = "script-cache-v8",
  indexSchema = "g4-script-index-v6",
  memberSchema = "g4-script-member-v2",
}

NativeAssetContract.fieldWeather = {
  cacheFormat = "field-weather-cache-v1",
  schema = "g4-field-weather-v1",
}

-- v2 drops the anchor offset: the runtime overhead-emote mechanism owns it.
-- v3 selects the emote model's native model/texture banks and stages them
-- under the field-emote asset root.
NativeAssetContract.fieldEmotes = {
  cacheFormat = "field-emotes-cache-v4",
  schema = "g4-field-emote-v3",
}

NativeAssetContract.mons = {
  cacheFormat = "mon-cache-v6",
  catalogSchema = "g4-mon-catalog-v8",
  iconManifestSchema = "g4-mon-icon-manifest-v2",
  portraitManifestSchema = "g4-mon-portrait-manifest-v3",
}

NativeAssetContract.battleData = {
  cacheFormat = "battle-data-cache-v5",
  schema = "g4-battle-data-v5",
}

NativeAssetContract.trainerCatalog = {
  cacheFormat = "trainer-catalog-cache-v3",
  schema = "g4-trainer-catalog-v3",
}

NativeAssetContract.encounterCatalog = {
  cacheFormat = "encounter-catalog-cache-v5",
  schema = "g4-encounter-catalog-v5",
}

NativeAssetContract.items = {
  catalogSchema = "g4-item-catalog-v7",
}

NativeAssetContract.pokemonCare = {
  catalogSchema = "g4-pokemon-care-catalog-v2",
}

-- The index carries the per-class symbol maps sequenceBySymbol and
-- bankBySymbol (wave-archive symbols are not indexed), per-player entries
-- with only runtime-relevant fields (the parser keeps source facts such as
-- the heap budget), and no stored payload path on sequence/bank records:
-- every path derives from the numeric id (AudioCache.sequencePath/bankPath),
-- so a redundant `file` field is malformed index data.
-- The sequence asset carries a closed semantic instruction vocabulary and
-- the NNS initial-volume domain; v9 rejects values above 0x7F.
-- v5 includes exact silent DUMMY leaves and the 0xFF release sentinel.
NativeAssetContract.audio = {
  cacheFormat = "g4-audio-cache-v1",
  indexSchema = "g4-audio-index-v5",
  sequenceSchema = "g4-audio-sequence-v9",
  bankSchema = "g4-audio-bank-v5",
  sampleSchema = "g4-audio-sample-v4",
}

return NativeAssetContract
