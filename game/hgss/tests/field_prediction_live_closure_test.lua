-- Live producer-closure comparison for field audio prediction. The synthetic
-- prediction coverage lives in field_prediction_preload_test (no ROM
-- required); this suite names the same predicted bank set against the
-- producer closure on a user-owned dump with prepared field-planning
-- records. Needs a ready ROM with a prepared derived cache, otherwise the
-- runner skips it at the capability gate.

local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local Assert = require("tests.support.Assert")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local AudioBank = require("libs.assets.src.audio.AudioBank")
local AudioFixture = require("tests.support.AudioFixture")
local AudioAssetProvider = require("libs.hgss.src.audio.AudioAssetProvider")

local T = {}

function T.predicted_banks_match_the_producer_closure_for_a_real_map(context)
  local romOk, GameVersion = pcall(require, "romdump.src.source.GameVersion")
  Assert.isTrue(romOk, "the live comparison needs the dump version set: " .. tostring(GameVersion))
  local importerOk, RomImporter = pcall(require, "romdump.src.source.RomImporter")
  Assert.isTrue(importerOk, "the live comparison needs dump readiness: " .. tostring(RomImporter))
  local readyVersion = nil
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      readyVersion = versionId
      break
    end
  end
  if readyVersion == nil then
    context:skip("no ready game dump behind the capability gate")
  end
  local cacheOk, CacheFs = pcall(require, "libs.storage.src.CacheFs")
  Assert.isTrue(cacheOk, "the live comparison needs the versioned cache: " .. tostring(CacheFs))
  local planOk, LogicalFieldPlan = pcall(require, "romdump.src.build.recipes.support.LogicalFieldPlan")
  Assert.isTrue(planOk, "the live comparison needs the producer closure reference: " .. tostring(LogicalFieldPlan))
  local fieldOk, FieldMapDataCache = pcall(require, "libs.assets.src.field.FieldMapDataCache")
  Assert.isTrue(fieldOk, "the live comparison needs published field records: " .. tostring(FieldMapDataCache))
  local scriptOk, ScriptCache = pcall(require, "libs.assets.src.ScriptCache")
  Assert.isTrue(scriptOk, "the live comparison needs the published script index: " .. tostring(ScriptCache))
  local cacheFs = GeneratedCacheFixture.reader(readyVersion)
  local audioIndex = cacheFs:loadLua(AudioCache.indexPath())
  if audioIndex == nil then
    context:skip("the prepared scope carries no audio artifacts")
  end
  local liveProvider = AudioAssetProvider.new(cacheFs, { acquireSource = AudioFixture.acquireSource() })
  local mapId = nil
  local fieldRecord = nil
  for candidate = 1, 64 do
    local record = cacheFs:loadLua(FieldMapDataCache.fieldPath(candidate))
    if record ~= nil then
      mapId = candidate
      fieldRecord = record
      break
    end
  end
  if mapId == nil then
    context:skip("the prepared scope has no field records; seed a field scope to run the live comparison")
  end
  local closure = {}
  local scriptIndex = cacheFs:loadLua(ScriptCache.activeIndexPath())
  if scriptIndex ~= nil then
    closure = ScriptCache.audioSequencesForMember(scriptIndex, 1) or {}
  end
  local members = LogicalFieldPlan.members(mapId, fieldRecord, closure, {
    sequences = audioIndex.sequences,
    sequenceBySymbol = audioIndex.sequenceBySymbol,
  })
  local referenceBanks = {}
  for _, member in ipairs(members) do
    if member.kind == "audio-bank" then
      referenceBanks[#referenceBanks + 1] = tonumber(member.key)
    end
  end
  Assert.isTrue(#referenceBanks > 0, "the producer closure names audio banks for the live map")
  -- Only banks the prepared scope actually carries can be compared: a scope
  -- prepared for another suite leaves a bank out, and naming it is not this
  -- suite's failure.
  local compared = 0
  for _, bankId in ipairs(referenceBanks) do
    if cacheFs:resolveAsset(AudioCache.bankPath(bankId)) ~= nil then
      compared = compared + 1
      liveProvider:prewarmBank(bankId)
      local keys = AudioBank.sampleKeys(liveProvider:bank(bankId)) or {}
      for _, key in ipairs(keys) do
        local lease = liveProvider:acquireSample(key)
        local samplePath = AudioCache.samplePath(key)
        local reference = assert(cacheFs:resolveAsset(samplePath))
        local installed = assert(cacheFs:readData(samplePath))
        local borrowed = assert(lease.value).pcm.data
        if reference.method == 0 then
          Assert.isTrue(
            borrowed == installed,
            "the predicted STORE sample for bank " .. tostring(bankId) .. " borrows the installed bytes"
          )
        else
          Assert.equal(
            borrowed:getString(),
            installed:getString(),
            "the predicted compressed sample for bank " .. tostring(bankId) .. " matches its installed logical bytes"
          )
        end
        if reference.method == 8 then
          installed:release()
        end
        lease:release()
      end
    end
  end
  Assert.isTrue(compared > 0, "the prepared scope must carry at least one predicted audio bank for comparison")
end

return {
  metadata = { capabilities = { "rom_dump" }, derivedAssets = { "field-planning" } },
  tests = T,
}
