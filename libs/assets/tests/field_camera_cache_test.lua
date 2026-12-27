-- Tests for FieldCameraCache: the consumer-facing contract for the generated
-- field-camera profiles cache. Both the romdump writer and the runtime
-- consume these paths and the schema; no hardcoded literals live elsewhere.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")

local T = {}

local function cache()
  return CacheFs.forVersion("heartgold", FakeCache.new())
end

function T.contract_paths_are_stable()
  Assert.equal(FieldCameraCache.profilesPath(), "data/generated/field/camera/profiles.lua")
  Assert.equal(FieldCameraCache.SCHEMA, "g4-field-camera-profiles-v1")
end

function T.ready_requires_the_profiles()
  local c = cache()
  Assert.isFalse(FieldCameraCache.isReady(c), "no files")
  c:write(FieldCameraCache.profilesPath(), "return { schema = 'g4-field-camera-profiles-v1' }\n")
  Assert.isTrue(FieldCameraCache.isReady(c), "ready")
end

return { tests = T }
