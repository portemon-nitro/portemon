-- Synthetic cartridge builder for the field-actor production contract:
-- overlay 1 carrying the real FieldActors table layout (901 graphics records,
-- 24 descriptors), the mmodel/static-model/follower-param archives and the
-- zone-events archive, assembled from the synthetic byte builders. Every
-- byte is authored for tests; no ROM-derived asset is committed.

local FieldActorFixture = require("tests.support.FieldActorFixture")
local HgssArchives = require("romdump.src.config.HgssArchives")
local MapCatalog = require("romdump.src.build.recipes.support.MapCatalog")
local Manifest = require("romdump.src.config.FieldActors")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local Tex0Fixture = require("tests.support.Tex0Fixture")

local Fixture = {}

local RAM = 0x02200000
local BILLBOARD_MODEL_MEMBER = 266
local TEXTURE_MEMBER = 69
local STATIC_MODEL_MEMBER = 300

Fixture.REPRESENTATIVES = {
  billboardStaticIdle = 29,
  animatedMon = 1032,
  playerMale = 0,
  playerFemale = 97,
  staticDescriptor = 4000,
  drawModeStatic = 4001,
  legendBird = 4002,
  nurseBow = 4003,
  banzai = 4004,
  reflection = 4005,
  ripeApricorn = 263,
  depletedTree = 262,
  fruit = 270,
  followerLargeAlternateVisualId = 20000,
  followerLargeVisualId = 20001,
  followerSmallVisualId = 20002,
}

local function packed(effectFlagsIndex, family, descriptor)
  return effectFlagsIndex + family * 32 + descriptor * 1024
end

local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFE, 0xFF) .. bytes:sub(7)
end

local function rangeTableAt(cursor, ranges)
  return cursor, FieldActorFixture.rangeTable(ranges)
end

local function timelineFor(ranges, slotsPerRange)
  local entries = {}
  local slot = 0
  for _, range in ipairs(ranges) do
    local length = range.endFrame - range.startFrame + 1
    local step = length / slotsPerRange
    for i = 0, slotsPerRange - 1 do
      entries[#entries + 1] = {
        threshold = range.startFrame + i * step,
        textureSlot = slot,
        paletteSlot = 0,
      }
      slot = slot + 1
    end
  end
  return FieldActorFixture.timeline(entries)
end

local function billboardTexturePack()
  local TextureFixtures = require("tests.support.TextureFixtures")
  local function palette16(first)
    local colors = {}
    for i = 0, 15 do
      colors[#colors + 1] = ((first + i) % 32) + (i % 32) * 32 + (i % 16) * 1024
    end
    return TextureFixtures.palette(colors)
  end
  local textures = {}
  for i = 0, 31 do
    textures[#textures + 1] = {
      name = "tex" .. i,
      format = 3,
      width = 32,
      height = 32,
      texel = string.rep(string.char(i + 1), 512),
    }
  end
  return Tex0Fixture.btx0({
    textures = textures,
    palettes = {
      { name = "pal0", palette = palette16(0) },
      { name = "pal1", palette = palette16(16) },
    },
  })
end

local function mirrorQuad()
  return NsbmdFixture.buildBillboardQuad({
    origWidth = 32,
    origHeight = 32,
    quad = {
      verts = { { 2, 0, 0 }, { -2, 0, 0 }, { -2, -3, 2.5 }, { 2, -3, 2.5 } },
      uvs = { { 32, 32 }, { 0, 32 }, { 0, 0 }, { 32, 0 } },
    },
  })
end

local function records()
  local bySpriteId = {}
  local function add(spriteId, family, descriptor, effectFlagsIndex)
    bySpriteId[spriteId] = {
      spriteId = spriteId,
      mapModelId = TEXTURE_MEMBER,
      packed = packed(effectFlagsIndex or 1, family, descriptor),
    }
  end
  -- Every reachable follower sprite (428..993) rides family 16 on descriptor 0.
  for spriteId = 428, 993 do
    add(spriteId, 16, 0)
  end
  -- Avatar state sprites ride the eight-range player descriptor.
  local PlayerAvatar = require("romdump.src.catalog.hgss.player_avatar")
  for _, gender in ipairs({ 0, 1 }) do
    local states = PlayerAvatar.statesForGender(gender)
    for _, state in ipairs(PlayerAvatar.visualStates) do
      add(states[state], 16, 7)
    end
  end
  local ApricornSources = require("romdump.src.config.ApricornSources")
  add(ApricornSources.depletedTreeSpriteId, 18, 21)
  for _, spriteId in pairs(ApricornSources.treeSpriteIdByKey) do
    add(spriteId, 18, 21)
  end
  for _, spriteId in pairs(ApricornSources.fruitSpriteIdByKey) do
    add(spriteId, 0, 0)
  end
  local R = Fixture.REPRESENTATIVES
  add(R.billboardStaticIdle, 0, 0)
  add(R.animatedMon, 16, 0)
  add(R.staticDescriptor, 0, 63)
  add(R.drawModeStatic, 0, 18)
  add(R.legendBird, 13, 17)
  add(R.nurseBow, 12, 5)
  add(R.banzai, 10, 13)
  add(R.reflection, 0, 0, 0)
  add(Manifest.noVisualSpriteId, 0, 63)
  -- Fillers to the pinned record count, sharing the ordinary descriptor.
  local filler = 5000
  local count = 0
  for _ in pairs(bySpriteId) do
    count = count + 1
  end
  while count < Manifest.tables.graphics.expectedRecordCount do
    assert(bySpriteId[filler] == nil, "filler spriteId collides with a representative")
    add(filler, 0, 0)
    filler = filler + 1
    count = count + 1
  end
  local ordered = {}
  for _, record in pairs(bySpriteId) do
    ordered[#ordered + 1] = record
  end
  table.sort(ordered, function(a, b)
    return a.spriteId < b.spriteId
  end)
  return ordered
end

local function overlayBytes()
  local tables = Manifest.tables
  local descriptors = {}
  local rangesByKey = {
    nurse = {
      { startFrame = 0, endFrame = 15 },
      { startFrame = 16, endFrame = 31 },
      { startFrame = 32, endFrame = 47 },
      { startFrame = 48, endFrame = 63 },
      { startFrame = 64, endFrame = 79 },
    },
    standard = {
      { startFrame = 0, endFrame = 19 },
      { startFrame = 20, endFrame = 39 },
      { startFrame = 40, endFrame = 59 },
      { startFrame = 60, endFrame = 79 },
    },
  }
  local playerRanges = {}
  for i = 0, 7 do
    playerRanges[#playerRanges + 1] = { startFrame = i * 20, endFrame = i * 20 + 19 }
  end
  local rangeSets = {
    standard = rangesByKey.standard,
    nurse = rangesByKey.nurse,
    player = playerRanges,
    pair = {
      { startFrame = 0, endFrame = 15 },
      { startFrame = 16, endFrame = 31 },
    },
    legend = {
      { startFrame = 0, endFrame = 31 },
      { startFrame = 32, endFrame = 63 },
    },
    apricorn = {
      { startFrame = 0, endFrame = 15 },
      { startFrame = 16, endFrame = 47 },
      { startFrame = 48, endFrame = 55, endMode = 1 },
    },
  }
  local blocks = {}
  local cursor = 0x02206000
  local rangeAddress = {}
  for key, ranges in pairs(rangeSets) do
    local address, bytes = rangeTableAt(cursor, ranges)
    rangeAddress[key] = address
    blocks[#blocks + 1] = { address = address, bytes = bytes }
    cursor = cursor + #bytes + 12
  end
  for index = 0, 23 do
    local set = "standard"
    local timelineKey = 4
    local modelKey = 3
    if index == 5 then
      set = "nurse"
      timelineKey = 5
    elseif index == 7 then
      set = "player"
      timelineKey = 6
    elseif index == 13 then
      set = "pair"
      timelineKey = 7
    elseif index == 17 then
      set = "legend"
      timelineKey = 8
    elseif index == 18 then
      modelKey = 9
    elseif index == 21 then
      set = "apricorn"
      timelineKey = 9
    end
    descriptors[index + 1] = { modelKey = modelKey, timelineKey = timelineKey, rangesAddress = rangeAddress[set] }
  end
  blocks[#blocks + 1] = {
    address = tables.graphics.address,
    bytes = FieldActorFixture.graphicsTable(records()),
  }
  blocks[#blocks + 1] = {
    address = tables.descriptors.address,
    bytes = FieldActorFixture.descriptorTable(descriptors),
  }
  blocks[#blocks + 1] = {
    address = tables.modelKeys.address,
    bytes = FieldActorFixture.keyTable({
      { key = 3, memberId = BILLBOARD_MODEL_MEMBER },
      { key = 9, memberId = STATIC_MODEL_MEMBER },
    }),
  }
  blocks[#blocks + 1] = {
    address = tables.timelineKeys.address,
    bytes = FieldActorFixture.keyTable({
      { key = 4, memberId = 280 },
      { key = 5, memberId = 281 },
      { key = 6, memberId = 282 },
      { key = 7, memberId = 283 },
      { key = 8, memberId = 284 },
      { key = 9, memberId = 285 },
    }),
  }
  local effectWords = {}
  for i = 1, 10 do
    local word = i == 1 and 0x0800 or 0
    effectWords[i] = FieldActorFixture.u16(word)
  end
  blocks[#blocks + 1] = { address = tables.effectFlags.address, bytes = table.concat(effectWords) }
  local staticEntries = {}
  for i = 1, 12 do
    staticEntries[#staticEntries + 1] = FieldActorFixture.u32(i == 1 and Fixture.REPRESENTATIVES.staticDescriptor or (6000 + i))
      .. FieldActorFixture.u32(i == 1 and 7 or i)
  end
  blocks[#blocks + 1] = { address = Manifest.staticModels.table.address, bytes = table.concat(staticEntries) }
  return FieldActorFixture.overlay(RAM, blocks)
end

local function mmodelBytes(singleFrameEastWalk)
  local members = {}
  for i = 0, STATIC_MODEL_MEMBER do
    members[i + 1] = ""
  end
  members[TEXTURE_MEMBER + 1] = billboardTexturePack()
  members[BILLBOARD_MODEL_MEMBER + 1] =
    NsbmdFixture.buildBillboardQuad({ modelName = "mmdl_m32x32", origWidth = 32, origHeight = 32 })
  members[STATIC_MODEL_MEMBER + 1] =
    NsbmdFixture.buildStaticQuad({ modelName = "stat", origWidth = 32, origHeight = 32, uvSize = 32 })
  local standard = {
    { startFrame = 0, endFrame = 19 },
    { startFrame = 20, endFrame = 39 },
    { startFrame = 40, endFrame = 59 },
    { startFrame = 60, endFrame = 79 },
  }
  if singleFrameEastWalk then
    -- East range entries all resolve to texture slot 0: the walk keeps
    -- its 20-tick duration but carries one distinct frame.
    local entries = {}
    local slot = 0
    for rangeIndex, range in ipairs(standard) do
      local length = range.endFrame - range.startFrame + 1
      local step = length / 4
      for i = 0, 3 do
        entries[#entries + 1] = {
          threshold = range.startFrame + i * step,
          textureSlot = rangeIndex == 4 and 0 or slot,
          paletteSlot = 0,
        }
        slot = slot + 1
      end
    end
    members[280 + 1] = FieldActorFixture.timeline(entries)
  else
    members[280 + 1] = timelineFor(standard, 4)
  end
  members[281 + 1] = timelineFor({
    { startFrame = 0, endFrame = 15 },
    { startFrame = 16, endFrame = 31 },
    { startFrame = 32, endFrame = 47 },
    { startFrame = 48, endFrame = 63 },
    { startFrame = 64, endFrame = 79 },
  }, 4)
  local player = {}
  for i = 0, 7 do
    player[#player + 1] = { startFrame = i * 20, endFrame = i * 20 + 19 }
  end
  members[282 + 1] = timelineFor(player, 4)
  members[283 + 1] = timelineFor({ { startFrame = 0, endFrame = 15 }, { startFrame = 16, endFrame = 31 } }, 4)
  members[284 + 1] = timelineFor({ { startFrame = 0, endFrame = 31 }, { startFrame = 32, endFrame = 63 } }, 4)
  members[285 + 1] = timelineFor({
    { startFrame = 0, endFrame = 15 },
    { startFrame = 16, endFrame = 47 },
    { startFrame = 48, endFrame = 55 },
  }, 4)
  return nativeNarc(NarcBuilder.build(members))
end

local function staticModelsBytes()
  local plain = NsbmdFixture.buildStaticQuad({ modelName = "stat", origWidth = 8, origHeight = 8 })
  local members = {}
  for i = 0, 118 do
    members[i + 1] = plain
  end
  members[7 + 1] = NsbmdFixture.buildStaticQuad({
    modelName = "book",
    origWidth = 8,
    origHeight = 8,
    embeddedTex0 = Tex0Fixture.block({ textures = { "tex0" }, palettes = { "pal0" } }),
  })
  local mirror = mirrorQuad()
  members[Manifest.reflection.memberId + 1] = mirror
  members[Manifest.reflection.largeMemberId + 1] = mirror
  return nativeNarc(NarcBuilder.build(members))
end

local function followerParamsBytes()
  local members = {}
  for paramIndex = 0, 565 do
    members[paramIndex + 1] = string.char(0, 0, 0, 0)
  end
  members[1] = string.char(0, 1, 1, 0)
  members[2] = string.char(0, 1, 0, 0)
  return nativeNarc(NarcBuilder.build(members))
end

local function zoneEventsBytes(objectSpriteIds)
  local function u32(value)
    return FieldActorFixture.u32(value)
  end
  local function memberWith(objects)
    local parts = { u32(0), u32(#objects) }
    for index, spriteId in ipairs(objects) do
      local record = string.rep("\0", 32)
      record = record:sub(1, 0)
        .. FieldActorFixture.u16(index - 1)
        .. FieldActorFixture.u16(spriteId)
        .. string.rep("\0", 28)
      parts[#parts + 1] = record
    end
    parts[#parts + 1] = u32(0)
    parts[#parts + 1] = u32(0)
    return table.concat(parts)
  end
  local maxMemberId = 0
  local specialMemberId = nil
  for map in MapCatalog.all() do
    maxMemberId = math.max(maxMemberId, map.eventMemberId)
    if map.id == 0 then
      specialMemberId = map.eventMemberId
    end
  end
  local members = {}
  for memberId = 0, maxMemberId do
    members[memberId + 1] = memberWith(memberId == specialMemberId and objectSpriteIds or {})
  end
  return nativeNarc(NarcBuilder.build(members))
end

local function insertFile(tree, path, content)
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local found
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        found = candidate
        break
      end
    end
    if found == nil then
      found = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = found
    end
    node = found
  end
  node.files[#node.files + 1] = { name = segments[#segments], content = content }
end

---@param opts { zoneObjectSpriteIds: integer[]|nil, singleFrameEastWalk: boolean|nil }?
---@return string, table
function Fixture.build(opts)
  opts = opts or {}
  local tree = { files = {}, dirs = {} }
  insertFile(
    tree,
    HgssArchives.resolve("field_actor_models", "heartgold").path,
    mmodelBytes(opts.singleFrameEastWalk == true)
  )
  insertFile(tree, HgssArchives.resolve("field_static_models", "heartgold").path, staticModelsBytes())
  insertFile(tree, HgssArchives.resolve("follower_params", "heartgold").path, followerParamsBytes())
  insertFile(
    tree,
    HgssArchives.resolve("zone_events", "heartgold").path,
    zoneEventsBytes(opts.zoneObjectSpriteIds or { 29, 101, 1032 })
  )
  return NdsBuilder.build({
    gameCode = "IPKE",
    overlays9 = { string.rep("\0", 16), { content = overlayBytes(), ramAddress = RAM } },
    tree = tree,
  })
end

return Fixture
