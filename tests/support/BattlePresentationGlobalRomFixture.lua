-- Synthetic source archives for the battle-presentation global operation.
--
-- Builds one synthetic cartridge carrying every source member the
-- `hgss.battle_presentation` singleton consumes: the lower-screen and
-- scene G2D members behind every menu/HUD/background/layout role, the
-- full message-bank catalog, the graphic-font members, the party/bag
-- screen archives, the picture height/motion archives, the portrait
-- archives (all portraits empty, so no height reads trigger), the
-- trainer message tables, the transition SPL/G2D resources, the finger
-- art archive, and the arm9 overlay tables behind the move-type palette
-- scan and the bag window/hitbox/id/position tables. Member selection
-- follows romdump/src/config/BattlePresentationSources.lua exactly; every
-- member decodes through the same checked G2D/message/SPL paths the Lua
-- oracle and the native operation share. No commercial bytes are used.
local BattlePresentationGlobalRomFixture = {}

local NarcBuilder = require("tests.support.NarcBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local NdsBuilder = require("tests.support.NdsBuilder")

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return u16(value % 65536) .. u16(math.floor(value / 65536))
end

local function g2dBlock(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function g2dContainer(magic, chunks)
  local body = table.concat(chunks)
  return magic .. "\255\254" .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#chunks) .. body
end

-- 8bpp NCGR with `tileCount` zero tiles (depth 4): the persistent
-- scene base characters the scene compile asserts on.
local function chars8(tileCount)
  local tiles = string.rep(string.char(0), tileCount * 64)
  local payload = u16(8)
    .. u16(0x20)
    .. u32(4)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(#tiles)
    .. u32(0x18)
    .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

-- 4bpp NCGR whose tiles carry one repeated byte, so the scene terrain
-- bake (non-zero nibbles write nibble + 0x70) visibly alters the base.
local function charsPattern(tileCount, byte)
  local tiles = string.rep(string.char(byte), tileCount * 32)
  local payload = u16(8)
    .. u16(0x20)
    .. u32(3)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(#tiles)
    .. u32(0x18)
    .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

-- 4bpp NCGR with `tileCount` zero tiles. Depth 3 matches every shared
-- lower/HUD character role the global compile asserts on.
local function chars(tileCount)
  local tiles = string.rep(string.char(0), tileCount * 32)
  local payload = u16(8)
    .. u16(0x20)
    .. u32(3)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(#tiles)
    .. u32(0x18)
    .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

local function palette(colors)
  local payload = string.char(3, 0) .. u16(#colors) .. u32(0) .. u32(12) .. table.concat(colors)
  return g2dContainer("NCLR", { g2dBlock("PLTT", payload) })
end

local function colorWord(word)
  return string.char(word % 256, math.floor(word / 256) % 256)
end

local function paletteOf(count, word)
  local words = {}
  for _ = 1, count do
    words[#words + 1] = colorWord(word or 0)
  end
  return palette(words)
end

-- NSCR of `columns` x `rows` tiles, every entry tile 0 / palette 0.
local function screen(columns, rows)
  local entries = {}
  for _ = 1, columns * rows do
    entries[#entries + 1] = u16(0)
  end
  local payload = u16(columns * 8) .. u16(rows * 8) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)
  return g2dContainer("RCSN", { g2dBlock("SCRN", payload) })
end

-- Native NARC byte-order convention (bytes FF FE at offset 4, matching the
-- native cartridge parser): the Lua oracle ignores the byte-order field, so
-- the same patched bytes serve both paths.
local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFE, 0xFF) .. bytes:sub(7)
end

-- Dense member list of `count` members with sparse overrides. Unlisted
-- members stay empty: they exist for member-count parity but no global
-- section reads them.
local function memberList(count, overrides)
  local members = {}
  for index = 0, count - 1 do
    members[index + 1] = ""
  end
  if overrides ~= nil then
    for memberId, bytes in pairs(overrides) do
      members[memberId + 1] = bytes
    end
  end
  return members
end

-- Minimal SPL member mirroring the battle-ball fixture: the resource
-- header, `emitterCount` emitters with one generation interval, one loop
-- frame and unit +X gravity, plus a single 8x8 texture selecting palette
-- entry zero. Compiles through the shared SPL path on both sides.
local function splMember(emitterCount)
  local header = " APS12_1" .. u16(emitterCount) .. u16(1) .. string.rep("\0", 20)
  local emitters = {}
  for _ = 1, emitterCount do
    local parts = {}
    for _ = 1, 88 do
      parts[#parts + 1] = "\0"
    end
    parts[1] = string.char(0)
    parts[2] = string.char(0)
    parts[3] = string.char(0)
    parts[4] = string.char(1)
    parts[69] = string.char(1)
    parts[73] = string.char(1)
    local field = u16(4096) .. u16(0) .. u16(0) .. u16(0)
    emitters[#emitters + 1] = table.concat(parts) .. field
  end
  local texels = string.rep("\0", 64)
  local colors = {}
  for _ = 1, 16 do
    colors[#colors + 1] = u16(0)
  end
  local palBytes = table.concat(colors)
  local texture = u32(0x53505420)
    .. u32(4)
    .. u32(#texels)
    .. u32(32)
    .. u32(#palBytes)
    .. string.rep("\0", 8)
    .. u32(32 + #texels + #palBytes)
    .. texels
    .. palBytes
  return header .. table.concat(emitters) .. texture
end

-- Message bank with `count` EOS-only records, except `special` (map from
-- zero-based message id to code-unit array). Encoded through the shared
-- test encoder so both bank decoders and tokenizers agree.
local function messageBank(count, special)
  local FieldMessageBank = require("romdump.src.build.recipes.support.FieldMessageBank")
  local messages = {}
  for index = 1, count do
    messages[index] = special and special[index - 1] or { 0xFFFF }
  end
  return FieldMessageBank.encodeForTests(messages, 0x1234)
end

-- Overlay 6 (arm9) carrying the move-type palette scan target: exactly one
-- 18-pointer table at offset 0 whose entries point at the sixteen-color
-- palettes that follow. Palette words stay small so no other aligned
-- 18-word run can read as an interior pointer table on either side.
local function overlaySix()
  local base = 0x02200000
  local paletteBytes = {}
  local pointers = {}
  for typeId = 0, 17 do
    local offset = 72 + typeId * 32
    pointers[#pointers + 1] = u32(base + offset)
    for _ = 1, 16 do
      paletteBytes[#paletteBytes + 1] = u16(0x001F)
    end
  end
  return table.concat(pointers) .. table.concat(paletteBytes), base
end

-- Overlay 8 (arm9) carrying the bag window/hitbox/id/icon/finger tables.
-- Every table decodes structurally; values are arbitrary zeros except
-- the single pinned name template (retail msg 9) the cache schema owns.
local function overlayEight()
  local base = 0x02225ADC
  local bytes = string.rep("\0", 0x2C8)
  local nameAt = 0x02225BE0 - base + 1
  bytes = bytes:sub(1, nameAt - 1) .. string.char(9, 0, 0, 0) .. bytes:sub(nameAt + 4)
  return base, bytes
end

local function lowerMembers()
  local overrides = {
    -- Persistent-scene roles for general/day (background 0, variant 0):
    -- backdrop screen, 8bpp base characters, and base palette. The
    -- global compile never reads members 2/3/176, so these stay inert
    -- for the global contract.
    [2] = screen(64, 32),
    [3] = chars8(1024),
    [56] = screen(8, 8),
    [57] = screen(8, 8),
    [59] = chars(16),
    [295] = paletteOf(16),
    [176] = paletteOf(256, 0x4210),
    [177] = paletteOf(256, 0x0421),
    [178] = paletteOf(256, 0x0842),
    [28] = chars(1024),
    [36] = screen(32, 32),
    [37] = screen(32, 32),
    [38] = screen(32, 32),
    [39] = screen(32, 32),
    [40] = screen(32, 32),
    [41] = screen(32, 32),
    [42] = screen(32, 32),
    [43] = screen(32, 32),
    [173] = chars(4),
    [174] = screen(32, 32),
    [246] = paletteOf(256),
    [349] = paletteOf(16),
    [350] = paletteOf(16),
  }
  for memberId = 247, 263 do
    overrides[memberId] = paletteOf(16)
  end
  overrides[288] = paletteOf(16)
  for memberId = 271, 287 do
    overrides[memberId] = paletteOf(16)
  end
  overrides[289] = paletteOf(16)
  return memberList(351, overrides)
end

local function hudCell(objects)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  return G2dBankFixture.cellBank({ objects })
end

local function hudCells(rowObjects)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cells = {}
  for _, objects in ipairs(rowObjects) do
    cells[#cells + 1] = objects
  end
  return G2dBankFixture.cellBank(cells)
end

local function singleCell()
  return hudCell({ { x = 0, y = 0, tile = 0, pal = 0 } })
end

local function sceneMembers()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local overrides = {
    -- Persistent-scene terrain roles for grass (ordinal 2): day palette,
    -- type-0/type-1 baked cell characters (the same members double as
    -- the player/foe terrain sprite characters for this terrain). The
    -- global compile never reads members 1/127/130.
    [1] = paletteOf(16, 0x1234),
    [127] = charsPattern(128, 0x21),
    [130] = charsPattern(128, 0x12),
    [75] = paletteOf(16),
    [76] = chars(8),
    [77] = singleCell(),
    [78] = G2dBankFixture.animBank({ 0 }),
    [71] = paletteOf(16),
    [72] = paletteOf(112),
    [80] = paletteOf(16),
    [128] = singleCell(),
    [129] = G2dBankFixture.animBank({ 0 }),
    [131] = singleCell(),
    [132] = G2dBankFixture.animBank({ 0 }),
    [183] = G2dBankFixture.animBank({
      {
        frames = {
          { cell = 0, duration = 0 },
          { cell = 1, duration = 4 },
          { cell = 2, duration = 4 },
          { cell = 3, duration = 4 },
          { cell = 4, duration = 16 },
          { cell = 5, duration = 6 },
        },
      },
    }),
    [185] = chars(8),
    [186] = G2dBankFixture.animBank({ 0 }),
    [188] = chars(8),
    [189] = G2dBankFixture.animBank({ 0 }),
    [191] = chars(8),
    [192] = G2dBankFixture.animBank({ 0 }),
    [194] = chars(8),
    [195] = G2dBankFixture.animBank({ 0 }),
    [197] = chars(8),
    [198] = G2dBankFixture.animBank({ 0 }),
    [200] = chars(8),
    [201] = G2dBankFixture.animBank({ 0 }),
    [203] = chars(8),
    [204] = hudCells({
      { { x = 0, y = 0, tile = 0, pal = 0 } },
      { { x = 0, y = 0, tile = 0, pal = 0 } },
      { { x = 0, y = 0, tile = 0, pal = 0 } },
      { { x = 0, y = 0, tile = 0, pal = 0 } },
    }),
    [205] = chars(8),
    [206] = G2dBankFixture.animBank({
      { frames = { { cell = 0, duration = 3 } } },
      { frames = { { cell = 1, duration = 3 } } },
      { frames = { { cell = 2, duration = 3 } } },
      { frames = { { cell = 3, duration = 3 } } },
    }),
    [207] = hudCells({
      { { x = 0, y = 0, tile = 0, pal = 0 } },
      { { x = 0, y = 0, tile = 0, pal = 0 } },
      { { x = 0, y = 0, tile = 0, pal = 0 } },
      { { x = 0, y = 0, tile = 0, pal = 0 } },
    }),
    [208] = chars(8),
    [209] = G2dBankFixture.animBank({
      { frames = { { cell = 0, duration = 3 } } },
      { frames = { { cell = 1, duration = 3 } } },
      { frames = { { cell = 2, duration = 3 } } },
      { frames = { { cell = 3, duration = 3 } } },
    }),
    [250] = chars(8),
    [251] = singleCell(),
    [252] = G2dBankFixture.animBank({ 0, 0, 0, 0 }),
    [343] = chars(4),
    [344] = singleCell(),
    [345] = G2dBankFixture.animBank({ 0 }),
  }
  for _, id in ipairs({ 184, 187, 190, 193, 196, 199, 202 }) do
    overrides[id] = singleCell()
  end
  -- The evidenced arrow keeps six cells behind its six frames.
  overrides[184] = hudCell({
    { x = 0, y = 0, tile = 0, pal = 0 },
    { x = 0, y = 0, tile = 0, pal = 0 },
    { x = 0, y = 0, tile = 0, pal = 0 },
    { x = 0, y = 0, tile = 0, pal = 0 },
    { x = 0, y = 0, tile = 0, pal = 0 },
    { x = 0, y = 0, tile = 0, pal = 0 },
  })
  return memberList(346, overrides)
end

local function messageMembers()
  local Sources = require("romdump.src.config.BattlePresentationSources")
  local trainerNames = {}
  for _, messageId in ipairs({ 20, 21, 30, 31, 32, 33, 34, 35, 244, 245, 246, 247, 253, 254, 255, 256, 257, 258, 259, 261, 418 }) do
    trainerNames[messageId] = { 299, 0xFFFF }
  end
  local overrides = {
    [3] = messageBank(1410),
    [5] = messageBank(50),
    [6] = messageBank(100),
    [40] = messageBank(40),
    [189] = messageBank(2),
    [443] = messageBank(8),
    [729] = messageBank(420, trainerNames),
    [730] = messageBank(130),
  }
  -- EvolutionScene move-format slot zero (schema-pinned): messages
  -- 1186/1187 carry the 0x0106 substitution with slot arguments {0,0}.
  local evolutionSpecial = { [1186] = { 0xFFFE, 0x0106, 2, 0, 0, 0xFFFF }, [1187] = { 0xFFFE, 0x0106, 2, 0, 0, 0xFFFF } }
  overrides[197] = messageBank(1280, evolutionSpecial)
  -- Every remaining bank role stages whole; two EOS records each.
  for _, memberId in pairs(Sources.MESSAGE_BANKS) do
    if overrides[memberId] == nil then
      overrides[memberId] = messageBank(2)
    end
  end
  return memberList(752, overrides)
end

local function fontMembers()
  -- Health-box digits: ten 4bpp tiles whose nibbles stay in the printer
  -- value set {0,1,2} behind the background/foreground/shadow slots.
  return memberList(10, {
    [5] = chars(10),
    [7] = paletteOf(16),
    [8] = paletteOf(16),
    [9] = paletteOf(16),
  })
end

local function partyMembers()
  local overrides = {
    [22] = chars(32),
    [23] = paletteOf(256),
  }
  for memberId = 0, 19 do
    overrides[memberId] = screen(32, 32)
  end
  overrides[20] = screen(32, 64)
  overrides[21] = screen(32, 64)
  return memberList(24, overrides)
end

local function bagMembers()
  return memberList(4, {
    [0] = screen(64, 64),
    [1] = screen(32, 64),
    [2] = chars(4),
    [3] = paletteOf(192),
  })
end

local function transitionMembers()
  local Sources = require("romdump.src.config.BattlePresentationSources")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local overrides = {}
  local function put(kind, memberId)
    if overrides[memberId] ~= nil then
      return
    end
    if kind == "palette" then
      overrides[memberId] = paletteOf(16)
    elseif kind == "texture" then
      overrides[memberId] = chars(1)
    elseif kind == "cell" then
      overrides[memberId] = singleCell()
    elseif kind == "map" then
      overrides[memberId] = screen(1, 1)
    elseif kind == "animation" then
      overrides[memberId] = G2dBankFixture.animBank({ 0 })
    end
  end
  for _, set in ipairs(Sources.TRANSITION_RESOURCE_SETS) do
    for _, resource in ipairs(set.resources) do
      put(resource.kind, resource.member)
    end
  end
  for _, source in ipairs(Sources.TRANSITION_TYPED_RESOURCES) do
    put(source.kind, source.memberId)
  end
  overrides[151] = splMember(2)
  overrides[152] = splMember(2)
  return memberList(242, overrides)
end

local function fingerMembers()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  return memberList(4, {
    [0] = chars(4),
    [1] = paletteOf(16),
    [2] = singleCell(),
    [3] = G2dBankFixture.animBank({ 0 }),
  })
end

function BattlePresentationGlobalRomFixture.build()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local paths = {}
  local function add(symbol, bytes)
    paths[HgssArchives.resolve(symbol, "heartgold").path] = bytes
  end
  add("NARC_a_0_0_7", nativeNarc(NarcBuilder.build(lowerMembers())))
  add("NARC_a_0_0_8", nativeNarc(NarcBuilder.build(sceneMembers())))
  add("NARC_msgdata_msg", nativeNarc(NarcBuilder.build(messageMembers())))
  add("NARC_graphic_font", nativeNarc(NarcBuilder.build(fontMembers())))
  add("NARC_a_0_7_1", nativeNarc(NarcBuilder.build(partyMembers())))
  add("NARC_a_0_7_7", nativeNarc(NarcBuilder.build(bagMembers())))
  add("NARC_a_0_9_0", nativeNarc(NarcBuilder.build({ "\0\0\0\0" })))
  -- Encounter particle sets for grass (ordinal 2): SPL members 5 and 6
  -- with the retail emitter counts (5 and 11). Only the scene compile
  -- reads this archive.
  add("NARC_a_0_2_9", nativeNarc(NarcBuilder.build(memberList(28, {
    [5] = splMember(5),
    [6] = splMember(11),
    [27] = splMember(1),
  }))))
  -- Battle-effect program for POUND (move 1): manager capacities, the
  -- four managed-sprite loads and template, particle resource/action,
  -- the fixed managed resource set, a background load, one callback,
  -- a sprite effect, and a terminal source assertion.
  local effectWords = {
    73, 0, 0, 1, 1, 1, 1, 1, 1,
    74, 0, 3,
    75, 0, 3, 0,
    76, 0, 3,
    77, 0, 3,
    79, 0, 0, 3, 3, 3, 3, 0xffffffff, 0xffffffff,
    51, 0, 27,
    46, 0, 0, 0,
    57, 0,
    21, 0,
    45, 41, 0,
    82, 0, 0, 0,
    55,
  }
  local effectStream = {}
  for _, word in ipairs(effectWords) do
    effectStream[#effectStream + 1] = u32(word)
  end
  add("NARC_a_0_1_0", nativeNarc(NarcBuilder.build(memberList(2, { [1] = table.concat(effectStream) }))))
  -- Move-table member for the display-policy flags byte (offset 11).
  local moveBytes = string.rep("\0", 16):sub(1, 11) .. string.char(0xc0) .. string.rep("\0", 4)
  add("NARC_poketool_waza_waza_tbl", nativeNarc(NarcBuilder.build(memberList(2, { [1] = moveBytes }))))
  add("NARC_a_0_2_2", nativeNarc(NarcBuilder.build(memberList(4, { [3] = chars(8) }))))
  add("NARC_a_0_2_3", nativeNarc(NarcBuilder.build(memberList(4, { [3] = paletteOf(16) }))))
  add("NARC_a_0_2_4", nativeNarc(NarcBuilder.build(memberList(4, { [3] = singleCell() }))))
  add("NARC_a_0_2_5", nativeNarc(NarcBuilder.build(memberList(4, { [3] = G2dBankFixture.animBank({ 0 }) }))))

  add("NARC_a_1_8_0", nativeNarc(NarcBuilder.build({ string.rep("\0", 494 * 89) })))
  add("NARC_poketool_pokegra_height", nativeNarc(NarcBuilder.build(memberList(8, { [7] = "d" }))))
  add("NARC_poketool_pokegra_height_o", nativeNarc(NarcBuilder.build({ "" })))
  -- All portraits stay empty except the first catalog row (Bulbasaur
  -- male front): a nonempty portrait exercises the attribute/selector
  -- bake, with its one-byte height beside it. Neither side follows
  -- empty portraits into the height archives.
  local pokegra = {}
  for _ = 1, 2950 do
    pokegra[#pokegra + 1] = ""
  end
  pokegra[9 + 1] = "P"
  add("NARC_poketool_pokegra_pokegra", nativeNarc(NarcBuilder.build(pokegra)))
  local otherpoke = {}
  for _ = 1, 261 do
    otherpoke[#otherpoke + 1] = ""
  end
  -- Pokepic shadow art: the scanned 80x80-byte 4bpp surface plus its
  -- sixteen-color palette, decoded through the shared G2D path.
  otherpoke[259 + 1] = chars(200)
  otherpoke[260 + 1] = paletteOf(16)
  add("NARC_poketool_pokegra_otherpoke", nativeNarc(NarcBuilder.build(otherpoke)))
  add("NARC_poketool_trmsg_trtbl", nativeNarc(NarcBuilder.build({ string.char(0, 0, 0, 0) })))
  add("NARC_poketool_trmsg_trtblofs", nativeNarc(NarcBuilder.build({ string.char(0, 0) })))
  add("NARC_a_1_0_9", nativeNarc(NarcBuilder.build(transitionMembers())))
  add("NARC_a_1_6_4", nativeNarc(NarcBuilder.build(fingerMembers())))
  local tree = { files = {}, dirs = {} }
  local function addFile(path, content)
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
  for path, content in pairs(paths) do
    addFile(path, content)
  end
  local overlaySixBytes, overlaySixBase = overlaySix()
  local overlayEightBase, overlayEightBytes = overlayEight()
  local overlays = {}
  for _ = 0, 8 do
    overlays[#overlays + 1] = ""
  end
  overlays[6 + 1] = { content = overlaySixBytes, ramAddress = overlaySixBase, ramSize = #overlaySixBytes }
  -- Overlay 7 emitter tables (placements/axis/offset/camera) read by the
  -- effect closure staging: zero words are valid fx32 zeros everywhere.
  overlays[7 + 1] = { content = string.rep("\0", 8192), ramAddress = 35869632, ramSize = 8192 }
  overlays[8 + 1] = { content = overlayEightBytes, ramAddress = overlayEightBase, ramSize = #overlayEightBytes }
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree, overlays9 = overlays })
end

return BattlePresentationGlobalRomFixture
