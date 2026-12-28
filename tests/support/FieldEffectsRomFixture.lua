-- Synthetic source archives for the native field-effects producer scenario.
local FieldEffectsRomFixture = {}
local FieldEffects = require("romdump.src.config.FieldEffects")

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(value % 256, math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
end

local function g2dContainer(magic, blockMagic, payload)
  local block = blockMagic:reverse() .. u32(8 + #payload) .. payload
  local size = 0x10 + #block
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(size) .. u16(0x10) .. u16(1) .. block
end

local function charFile()
  local tiles = string.rep("\1", 32)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tiles) .. u32(0x18) .. tiles
  return g2dContainer("RGCN", "CHAR", payload)
end

local function paletteFile()
  local colors = u16(0) .. u16(0x7FFF)
  local payload = string.char(3, 0) .. u16(2) .. u32(0) .. u32(12) .. colors
  return g2dContainer("NCLR", "PLTT", payload)
end

local function screenFile(width, height)
  width, height = width or 8, height or 8
  local entries = {}
  for _ = 1, (width / 8) * (height / 8) do entries[#entries + 1] = u16(0) end
  local payload = u16(width) .. u16(height) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)
  return g2dContainer("RCSN", "SCRN", payload)
end

local function archiveBytes(count, defaultMember, overrides)
  overrides = overrides or {}
  local members = {}
  for memberId = 0, count - 1 do
    members[memberId + 1] = overrides[memberId] or defaultMember
  end
  local archive = require("tests.support.NarcBuilder").build(members)
  return archive:sub(1, 4) .. string.char(0xFE, 0xFF) .. archive:sub(7)
end

local function lz11Literal(bytes)
  assert(#bytes > 0 and #bytes < 0x1000000)
  local output = { string.char(0x11, #bytes % 256, math.floor(#bytes / 256) % 256,
    math.floor(#bytes / 65536) % 256) }
  for offset = 1, #bytes, 8 do
    output[#output + 1] = "\0"
    output[#output + 1] = bytes:sub(offset, offset + 7)
  end
  return table.concat(output)
end

local function compressedMembers(members, memberIds, defaultMember)
  local output = {}
  for _, memberId in ipairs(memberIds) do
    output[memberId] = lz11Literal(members[memberId] or defaultMember)
  end
  return output
end

local function matrixMember(mapIds, landDataMemberId)
  local name = "mat1"
  local headers = {}
  for _, mapId in ipairs(mapIds) do
    headers[#headers + 1] = u16(mapId)
  end
  local landMembers = {}
  for _ = 1, #mapIds do
    landMembers[#landMembers + 1] = u16(landDataMemberId)
  end
  return string.char(#mapIds, 1, 1, 0, #name) .. name .. table.concat(headers) .. table.concat(landMembers)
end

local MATERIAL_NAME = "field_fx_mat"

-- Replaces one NUL-padded 16-byte name in a fixture animation file.
local function renamed(bytes, oldName, newName)
  local function padded(name)
    return name .. string.rep("\0", 16 - #name)
  end
  local offset = assert(bytes:find(padded(oldName), 1, true), "fixture animation name is missing: " .. oldName)
  return bytes:sub(1, offset - 1) .. padded(newName) .. bytes:sub(offset + 16)
end

local function animationList(resourceId)
  return string.char(1, 0, 0, 0, 0, 0, 0, 0) .. u32(resourceId)
    .. u32(0xFFFFFFFF) .. u32(0xFFFFFFFF) .. u32(0xFFFFFFFF)
end

local function withPaths(paths)
  local root = { files = {}, dirs = {} }
  for path, content in pairs(paths) do
    local parent = root
    local parts = {}
    for part in path:gmatch("[^/]+") do
      parts[#parts + 1] = part
    end
    for index = 1, #parts - 1 do
      local name = parts[index]
      local directory
      for _, candidate in ipairs(parent.dirs) do
        if candidate.name == name then directory = candidate break end
      end
      if directory == nil then
        directory = { name = name, files = {}, dirs = {} }
        parent.dirs[#parent.dirs + 1] = directory
      end
      parent = directory
    end
    parent.files[#parent.files + 1] = { name = parts[#parts], content = content }
  end
  return root
end

function FieldEffectsRomFixture.build(soundArchive)
  local NsbmdFixture = require("tests.support.NsbmdFixture")
  local Tex0Fixture = require("tests.support.Tex0Fixture")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local AnimationFixture = require("tests.support.AnimationFixture")
  local LandDataBuilder = require("tests.support.LandDataBuilder")
  local MapCatalog = require("romdump.src.build.recipes.support.MapCatalog")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldEffects = require("romdump.src.config.FieldEffects")

  local model = NsbmdFixture.build({
    modelName = "field_fx",
    materialName = MATERIAL_NAME,
    textureName = "tex0",
    paletteName = "pal0",
    origWidth = 8,
    origHeight = 8,
    embeddedTex0 = Tex0Fixture.block({ textures = { "tex0" }, palettes = { "pal0" } }),
  })
  local texture = Tex0Fixture.btx0({ textures = { "tex0" }, palettes = { "pal0" } })
  local char, palette, screen = charFile(), paletteFile(), screenFile()
  local cinematic_screen = screenFile(256, 256)
  local cell = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
  local animation = G2dBankFixture.animBank({ 0 })
  local cut_in_animation = G2dBankFixture.animBank({ 0, 0, 0, 0, 0, 0, 0 })
  local pattern = u32(1) .. u16(0) .. string.char(0, 0)
  local once_pattern = u32(1) .. u16(6) .. string.char(0, 0)
  -- The clips target the fixture model's one node and one material.
  local srt = renamed(AnimationFixture.srtWater(), "en_sp1_3", MATERIAL_NAME)
  local joint = AnimationFixture.jntDoor()
  local color = renamed(AnimationFixture.matFade(), "yuka2_lm3", MATERIAL_NAME)
  local nitro_pattern = AnimationFixture.patNamed("tex0")

  local aliases = {
    fieldStaticModels = FieldEffects.archive.alias,
    scriptMoveEffects = FieldEffects.scriptMoveEffects.archive.alias,
    fieldScripts = "field_scripts",
    messages = "messages",
    areaData = "area_data",
    landData = "land_data",
    demoLegend = "NARC_demo_legend",
    hoOhCinematic = "NARC_a_2_4_3",
    lugiaCinematic = "NARC_a_2_4_4",
    arceusMontage = "NARC_a_2_4_5",
    fuchsiaWalls = "NARC_a_2_4_6",
    viridianArrows = "NARC_a_2_5_5",
    cutInSprites = FieldEffects.lanceDeparture.spriteArchive,
    buildingTextures = "building_textures",
    interiorBuildModels = "interior_build_models",
    interiorBuildAnimList = "interior_build_anim_list",
    exteriorBuildModels = "exterior_build_models",
    exteriorBuildAnimList = "exterior_build_anim_list",
    buildAnim = "build_anim",
    areaBuildConfig = "area_build_config",
    mapMatrices = "map_matrices",
  }
  local paths = {}
  local function add(alias, bytes)
    paths[HgssArchives.resolve(alias, "heartgold").path] = bytes
  end
  local static_overrides = {
    [12] = texture, [13] = texture, [14] = texture, [15] = texture, [28] = texture,
    [140] = pattern, [146] = pattern, [148] = once_pattern, [149] = pattern, [150] = pattern, [151] = pattern,
    [152] = pattern, [153] = pattern, [154] = pattern, [155] = pattern, [156] = pattern,
    [157] = pattern, [158] = pattern, [159] = pattern, [160] = pattern, [161] = pattern,
    [162] = pattern, [163] = pattern, [164] = srt, [165] = joint, [167] = color,
  }
  for memberId = 2, 15 do
    static_overrides[memberId] = texture
  end
  add(aliases.fieldStaticModels, archiveBytes(0xA8, model, static_overrides))
  add(aliases.fieldScripts, archiveBytes(0, ""))
  local message_member = u16(1) .. u16(0) .. u32(12) .. u32(2)
    .. u16(0x1AF8) .. u16(0x9AEF)
  local messages_archive = archiveBytes(753, message_member)
  add(aliases.messages, messages_archive)
  add(aliases.scriptMoveEffects, archiveBytes(24, model, {
    [0] = joint, [1] = joint, [2] = joint, [4] = joint,
    [5] = joint, [6] = joint, [7] = joint, [9] = joint,
    [10] = joint, [12] = joint, [13] = joint, [15] = joint,
    [17] = joint, [18] = joint, [20] = joint, [21] = joint,
    [22] = joint,
  }))
  local maxAreaMember, maxMatrixMember = 0, 0
  local matrixMapIds = {}
  for record in MapCatalog.all() do
    maxAreaMember = math.max(maxAreaMember, record.areaDataMemberId)
    maxMatrixMember = math.max(maxMatrixMember, record.matrixMemberId)
    local mapIds = matrixMapIds[record.matrixMemberId] or {}
    mapIds[#mapIds + 1] = record.id
    matrixMapIds[record.matrixMemberId] = mapIds
  end
  local areaData = u16(7) .. u16(0) .. u16(0xFFFF) .. string.char(0, 0)
  add(aliases.areaData, archiveBytes(maxAreaMember + 1, areaData))
  local building_members = { 36, 37, 38, 111, 118, 128, 120, 121 }
  local buildings = {}
  for _, memberId in ipairs(building_members) do
    buildings[#buildings + 1] = LandDataBuilder.buildingRecord(memberId)
  end
  local land = LandDataBuilder.build({ model = model, buildings = table.concat(buildings) })
  add(aliases.landData, archiveBytes(245, land, { [244] = land }))
  local legend_overrides = {
    [12] = palette, [13] = char, [14] = screen,
    [1] = joint, [2] = nitro_pattern, [4] = joint, [5] = color, [7] = joint, [8] = color, [9] = srt, [11] = joint,
    [19] = joint, [20] = nitro_pattern, [21] = srt, [22] = joint,
    [23] = nitro_pattern, [24] = srt, [26] = joint, [27] = srt, [29] = color,
    [30] = nitro_pattern, [31] = joint, [33] = srt, [35] = joint, [36] = color,
    [37] = nitro_pattern, [39] = joint, [40] = srt,
    [57] = joint, [56] = color, [58] = nitro_pattern, [59] = joint, [60] = color,
    [61] = nitro_pattern, [62] = joint, [63] = color, [64] = nitro_pattern,
    [67] = joint, [66] = color, [68] = nitro_pattern, [69] = joint, [70] = color,
    [71] = nitro_pattern, [72] = joint, [73] = color, [74] = nitro_pattern,
    [76] = joint, [77] = srt, [78] = nitro_pattern, [80] = joint, [81] = srt,
    [83] = joint, [84] = srt, [86] = joint, [87] = color, [89] = nitro_pattern,
    [90] = srt, [91] = color, [93] = nitro_pattern, [94] = srt, [95] = color,
    [97] = nitro_pattern, [98] = srt, [99] = color, [100] = joint,
    [102] = joint, [103] = srt, [105] = joint, [106] = srt, [108] = joint,
    [109] = srt,
    [41] = cinematic_screen, [42] = cinematic_screen, [43] = cinematic_screen,
    [44] = cinematic_screen, [45] = cinematic_screen, [46] = cinematic_screen,
    [47] = cinematic_screen, [48] = cinematic_screen, [49] = cinematic_screen,
    [50] = cinematic_screen, [51] = cinematic_screen, [52] = cinematic_screen,
    [53] = char, [54] = palette,
  }
  add(aliases.demoLegend, archiveBytes(256, model, legend_overrides))
  local ho_oh_overrides = {
    [1] = joint, [2] = color, [3] = srt, [4] = nitro_pattern,
    [6] = joint, [7] = color, [8] = srt, [9] = nitro_pattern,
    [11] = joint, [12] = color, [13] = srt, [14] = nitro_pattern,
    [16] = joint, [17] = color, [18] = srt,
    [20] = joint, [21] = color, [22] = srt,
    [24] = joint, [25] = color, [26] = srt, [33] = srt,
    [35] = joint, [36] = color, [37] = nitro_pattern, [39] = joint, [40] = srt,
    [41] = cinematic_screen, [42] = cinematic_screen, [43] = cinematic_screen,
    [44] = cinematic_screen, [45] = cinematic_screen, [46] = cinematic_screen,
    [47] = cinematic_screen, [48] = cinematic_screen, [49] = cinematic_screen,
    [50] = cinematic_screen, [51] = cinematic_screen, [52] = cinematic_screen,
    [53] = char, [54] = palette,
  }
  local ho_oh_compressed = compressedMembers(ho_oh_overrides, {
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19,
    20, 21, 22, 23, 24, 25, 26,
  }, model)
  for memberId, bytes in pairs(ho_oh_compressed) do
    ho_oh_overrides[memberId] = bytes
  end
  add(aliases.hoOhCinematic, archiveBytes(256, model, ho_oh_overrides))
  local lugia_overrides = {
    [1] = joint, [2] = color, [3] = srt, [4] = nitro_pattern, [6] = joint,
  }
  for memberId, bytes in pairs(compressedMembers(lugia_overrides, { 0, 1, 2, 3, 4, 5, 6 }, model)) do
    lugia_overrides[memberId] = bytes
  end
  add(aliases.lugiaCinematic, archiveBytes(256, model, lugia_overrides))
  local montage_overrides = {
    [204] = char, [205] = cell, [206] = animation, [207] = palette,
  }
  local montage_layers = {}
  for _, command in ipairs(FieldEffects.legendEffects.arceusTimeline) do
    if command[1] == 6 then montage_layers[command[3]] = true end
  end
  for file_id in pairs(montage_layers) do
    montage_overrides[file_id] = screen
    montage_overrides[file_id + 68] = char
    montage_overrides[file_id + 136] = palette
  end
  add(aliases.arceusMontage, archiveBytes(256, model, montage_overrides))
  local fuchsia_overrides = {}
  for wall = 0, 11 do
    fuchsia_overrides[12 + wall] = joint
    fuchsia_overrides[24 + wall] = color
    fuchsia_overrides[36 + wall] = srt
    fuchsia_overrides[48 + wall] = nitro_pattern
  end
  add(aliases.fuchsiaWalls, archiveBytes(60, model, fuchsia_overrides))
  add(aliases.viridianArrows, archiveBytes(8, model, { [0] = srt, [1] = srt, [2] = srt, [3] = srt }))
  add(aliases.cutInSprites, archiveBytes(26, char, {
    [6] = palette, [7] = palette, [8] = palette, [17] = char, [18] = cell,
    [11] = char, [12] = cell, [19] = cut_in_animation, [20] = char, [21] = cell, [22] = cut_in_animation,
    [23] = char, [24] = cell, [25] = cut_in_animation,
  }))
  add(aliases.buildingTextures, archiveBytes(8, "\0\0\0\0", { [7] = texture }))
  add(aliases.interiorBuildModels, archiveBytes(160, model))
  local interior_anim_lists = {
    [37] = animationList(0), [107] = animationList(1),
    [111] = animationList(0), [118] = animationList(0), [128] = animationList(0),
  }
  add(aliases.interiorBuildAnimList, archiveBytes(160, u16(0xFFFF) .. string.rep("\0", 0x16), interior_anim_lists))
  add(aliases.exteriorBuildModels, archiveBytes(160, model))
  add(aliases.exteriorBuildAnimList, archiveBytes(160, u16(0xFFFF) .. string.rep("\0", 0x16)))
  add(aliases.buildAnim, archiveBytes(2, joint, {
    [0] = renamed(joint, "door_op", "moniter_mb"),
    [1] = renamed(joint, "door_op", "pc_mb"),
  }))
  local build_config = { u16(#building_members) }
  for _, memberId in ipairs(building_members) do
    build_config[#build_config + 1] = u16(memberId)
  end
  add(aliases.areaBuildConfig, archiveBytes(8, u16(0), { [7] = table.concat(build_config) }))
  local matrixOverrides = {}
  for matrixId, mapIds in pairs(matrixMapIds) do
    if matrixId == 212 then
      -- The safari matrix publishes alternate descriptors per slot, so
      -- its member must carry a headed grid at least 4x3 whose slot
      -- headers are catalog maps.
      local headers = {}
      for cell = 1, 12 do
        headers[#headers + 1] = u16(mapIds[((cell - 1) % #mapIds) + 1])
      end
      local lands = {}
      for _ = 1, 12 do
        lands[#lands + 1] = u16(244)
      end
      local safariName = "mat1"
      matrixOverrides[matrixId] =
        string.char(4, 3, 1, 0, #safariName) .. safariName .. table.concat(headers) .. table.concat(lands)
    else
      matrixOverrides[matrixId] = matrixMember(mapIds, 244)
    end
  end
  add(aliases.mapMatrices, archiveBytes(maxMatrixMember + 1, matrixMember({ 0 }, 244), matrixOverrides))
  soundArchive = soundArchive or require("tests.support.SdatFixture").build()
  paths["data/sound/gs_sound_data.sdat"] = soundArchive

  local romBytes, metadata = require("tests.support.NdsBuilder").build({
    gameCode = "TST1", title = "FIELD EFFECTS", makerCode = "00",
    tree = withPaths(paths),
  })
  metadata.messagesArchive = messages_archive
  metadata.soundArchive = soundArchive
  return romBytes, metadata
end

return FieldEffectsRomFixture
