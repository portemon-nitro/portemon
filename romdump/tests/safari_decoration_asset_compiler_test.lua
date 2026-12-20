-- Safari decoration producer conformance: the arrangement screen's
-- 2D closure and the shared object-model closure compile through the
-- ordinary producer path into semantic manifests the runtime cache
-- readers load back. The decoration manifest carries the five
-- screens, the message roles, the authored preview camera table,
-- and one model identity per object; the object-model manifest
-- closes over every gendered build model. Assertions are counts,
-- keys, and identities, never copied dump bytes.

local Assert = require("tests.support.Assert")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

-- The compiled decoration manifest closes over the whole screen:
-- distinct screens for the model backdrop, second main layer, list,
-- confirm, and list-frame states; every message role; the authored
-- camera (distance, field of view, clipping, and one target entry
-- per object); and one model identity per object.
function T.compiled_decoration_manifest_carries_the_full_screen_closure(romFs, versionId)
  local Compiler = requireFeature(
    "romdump.src.digest.ui.SafariDecorationCompiler",
    versionId .. " has no safari decoration producer yet: the arrangement art closure cannot exist"
  )
  local Cache = requireFeature(
    "libs.assets.src.SafariDecorationCache",
    versionId .. " has no safari decoration cache yet: the compiled closure cannot load"
  )
  local bundle, err = Compiler.compile(romFs, versionId)
  Assert.notNil(bundle, versionId .. " compiles the decoration closure: " .. tostring(err))
  local manifest = assert(bundle.manifest)

  local screens = assert(manifest.screens, "the decoration screens publish")
  local seenImages = {}
  for _, name in ipairs({ "model", "backdrop", "list", "confirm", "listFrame" }) do
    local screen = assert(screens[name], "screen " .. name .. " publishes")
    Assert.isTrue(type(screen.image) == "string", "screen " .. name .. " names its image")
    Assert.isNil(seenImages[screen.image], "screen " .. name .. " never shares another screen's image")
    seenImages[screen.image] = true
  end

  Assert.isTrue(type(manifest.messages) == "table", "the decoration messages publish")
  for _, messageId in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 8, 12 }) do
    Assert.notNil(manifest.messages[messageId], "message " .. messageId .. " publishes its tokens")
  end
  for messageId = 14, 61 do
    Assert.notNil(manifest.messages[messageId], "message " .. messageId .. " publishes its tokens")
  end

  local camera = assert(manifest.camera, "the authored preview camera publishes")
  Assert.equal(camera.distance, 347, "the preview camera opens at the authored distance")
  Assert.equal(camera.fov, 0x5C1, "the preview camera carries the authored field of view")
  Assert.equal(camera.near, 100, "the preview camera carries the authored near clip")
  Assert.equal(camera.far, 1200, "the preview camera carries the authored far clip")
  Assert.equal(#camera.objects, 24, "every object carries its authored camera target")
  for objectId = 0, 23 do
    local entry = assert(camera.objects[objectId + 1], "camera entry " .. objectId .. " exists")
    Assert.isTrue(
      type(entry.distance) == "number" and entry.distance > 0,
      "camera entry " .. objectId .. " names a positive distance"
    )
    Assert.isTrue(
      type(entry.target) == "table"
        and type(entry.target.x) == "number"
        and type(entry.target.y) == "number"
        and type(entry.target.z) == "number",
      "camera entry " .. objectId .. " names its target"
    )
  end
  Assert.deepEqual(
    camera.objects[11],
    { distance = 264, target = { x = 0, y = -3, z = 10 } },
    "the fountain previews at its authored distance and target"
  )
  Assert.deepEqual(
    camera.objects[12],
    { distance = 348, target = { x = 0, y = -3, z = 0 } },
    "the water hole previews at its authored distance and target"
  )

  Assert.equal(#manifest.objects, 24, "one model identity publishes per object")
  for objectId = 0, 23 do
    local entry = assert(manifest.objects[objectId + 1], "object entry " .. objectId .. " exists")
    Assert.equal(entry.objectId, objectId, "object entries key by native identity")
    Assert.isTrue(
      type(entry.modelKey) == "string" and #entry.modelKey > 0,
      "object " .. objectId .. " names its model"
    )
  end

  local sprites = assert(manifest.sprites, "the sprite sequences publish")
  Assert.equal(#sprites, 11, "cursor, back-button, and arrow sequences publish")
  for sequenceId = 0, 10 do
    local clip = assert(sprites[sequenceId + 1], "sprite sequence " .. sequenceId .. " exists")
    Assert.isTrue(#clip.frames > 0, "sprite sequence " .. sequenceId .. " carries frames")
  end

  local paths = Cache.referencedPaths(manifest)
  Assert.isTrue(#paths >= 16, "the closure references its screens and sprite frames beyond the manifest")
end

-- The shared object-model closure compiles one model per semantic
-- key (twenty-six: twenty-four objects plus the two female
-- variants), readable through its semantic cache reader, so the
-- preview and the field share each compiled model exactly once.
function T.compiled_object_models_close_over_every_gendered_variant(romFs, versionId)
  local Compiler = requireFeature(
    "romdump.src.digest.encounters.SafariObjectModelCompiler",
    versionId .. " has no safari object model producer yet: the preview and field models cannot compile"
  )
  local Cache = requireFeature(
    "libs.assets.src.SafariObjectModelCache",
    versionId .. " has no safari object model cache yet: the compiled models cannot load"
  )
  local bundle, err = Compiler.compile(romFs, versionId)
  Assert.notNil(bundle, versionId .. " compiles the object models: " .. tostring(err))
  local manifest = assert(bundle.manifest)
  local models = assert(manifest.models, "the object models publish by semantic key")
  local count = 0
  for _ in pairs(models) do
    count = count + 1
  end
  Assert.equal(count, 26, "twenty-four objects plus two female variants compile exactly once each")
  for _, modelKey in ipairs({ "saf_eo07m", "saf_eo07f", "saf_eo08m", "saf_eo08f", "saf_wo02" }) do
    Assert.notNil(models[modelKey], "model " .. modelKey .. " publishes")
  end
  -- Field playback policy is compiled from each model-info record:
  -- ordinary animated props carry the ambient-loop role, while the
  -- outdoor lamp's four companions carry their source band slots in
  -- order and resolve through the shared time-of-day plan.
  local TimeOfDayProps = requireFeature(
    "libs.hgss.src.presentation.TimeOfDayProps",
    versionId .. " has no time-of-day prop policy to resolve the compiled bands"
  )
  for _, modelKey in ipairs({ "saf_wo02", "saf_wo03", "saf_eo08m", "saf_eo08f" }) do
    local model = assert(models[modelKey], "animated model " .. modelKey .. " publishes")
    Assert.equal(#model.animations, 1, "model " .. modelKey .. " carries its one animation companion")
    Assert.isTrue(
      model.animations[1].ambientLoop == true,
      "model " .. modelKey .. " compiles its ordinary ambient-loop policy"
    )
  end
  local lamp = assert(models.saf_eo09, "the outdoor lamp model publishes")
  Assert.isTrue(lamp.previewStatic == true, "the type-8 lamp stays bind-pose in the preview")
  local bands = {}
  for _, clip in ipairs(lamp.animations) do
    bands[#bands + 1] = clip.timeBand
  end
  Assert.deepEqual(bands, { "morn", "day", "eve", "nite" }, "the lamp's clips carry their source band slots")
  local bandPlan = assert(TimeOfDayProps.plan(lamp), "the lamp resolves one time-of-day band plan")
  Assert.equal(bandPlan.morn.id, lamp.animations[1].id, "the morning band names the first source slot")
  Assert.equal(bandPlan.nite.id, lamp.animations[4].id, "the night band names the fourth source slot")
  local paths = Cache.referencedPaths(manifest)
  Assert.isTrue(#paths >= 26, "every model references its compiled closure")
end

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "safari" }
return suite
