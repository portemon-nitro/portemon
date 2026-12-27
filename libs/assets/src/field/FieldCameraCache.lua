-- The consumer-facing contract for the generated field-camera profiles cache.
-- The romdump writer (FieldCameraCacheWriter) persists to these paths and the
-- runtime consumes them through this module, so a generated path or schema
-- change is a single contract edit.

local FieldCameraCache = {}

local Contract = require("libs.assets.src.DerivedAssetContract")

FieldCameraCache.SCHEMA = Contract.fieldCamera.schema

local DIR = "data/generated/field/camera"

function FieldCameraCache.dir()
  return DIR
end

function FieldCameraCache.profilesPath()
  return DIR .. "/profiles.lua"
end

function FieldCameraCache.isReady(cacheFs)
  return cacheFs:exists(FieldCameraCache.profilesPath(), "file")
end

return FieldCameraCache
