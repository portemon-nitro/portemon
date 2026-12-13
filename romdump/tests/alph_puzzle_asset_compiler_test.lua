-- The picture-puzzle producer follows the retail ROM: the four
-- boards compile from the overlay-110 resource closure (both screen
-- panes, the hover patches, sixteen tile visuals per board, the
-- cursor clips, message-bank-2 text, and the source sound cues) into
-- one semantic manifest with positive clip timing throughout.
-- Source: src/alph_puzzle.c resource loads over
-- NARC_application_annon_puzzle_gra and the resdat lists.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.AlphPuzzleDrive")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}
local bundles = {}

local function compilerModule()
  return Drive.requireFeature(
    "romdump.src.digest.ui.AlphPuzzleCompiler",
    "the picture puzzle has no asset compiler yet: overlay 110 resources cannot become the semantic puzzle family"
  )
end

local function bundleFor(romFs, versionId)
  if bundles[versionId] == nil then
    local Compiler = compilerModule()
    local bundle, err = Compiler.compile(romFs, versionId)
    Assert.isTrue(bundle ~= nil, "the puzzle compiler succeeds: " .. tostring(err))
    bundles[versionId] = bundle
  end
  return bundles[versionId]
end

local function manifestOf(bundle)
  local manifest = bundle.manifest or bundle
  assert(type(manifest) == "table", "the compiler bundle carries its manifest")
  return manifest
end

---@param clip table
---@return integer ticks positive total clip duration
local function clipTicks(clip)
  assert(type(clip) == "table", "the manifest carries the clip record")
  if type(clip.totalTicks) == "number" then
    return clip.totalTicks
  end
  local ticks = 0
  for _, frame in ipairs(assert(clip.frames, "the clip carries frames or a total duration")) do
    ticks = ticks + assert(frame.durationTicks, "each frame carries its duration")
  end
  return ticks
end

local function collectStrings(value, out)
  if type(value) == "string" then
    out[#out + 1] = value
  elseif type(value) == "table" then
    for key, nested in pairs(value) do
      collectStrings(key, out)
      collectStrings(nested, out)
    end
  end
  return out
end

function T.compiler_emits_all_four_boards_with_sixteen_tiles_each(romFs, versionId)
  local manifest = manifestOf(bundleFor(romFs, versionId))
  local puzzles = assert(manifest.puzzles, "the manifest carries the four boards by puzzle id")
  local imagePaths = {}
  for puzzleId = 0, 3 do
    local board = assert(puzzles[puzzleId], "board " .. puzzleId .. " is present")
    local tiles = assert(board.tiles, "board " .. puzzleId .. " carries its tile visuals")
    for tileId = 1, 16 do
      local visual = assert(tiles[tileId], "board " .. puzzleId .. " tile " .. tileId .. " has art")
      Assert.isTrue(
        type(visual.width) == "number" and visual.width > 0 and type(visual.height) == "number" and visual.height > 0,
        "board " .. puzzleId .. " tile " .. tileId .. " carries native dimensions"
      )
      if type(visual.image) == "string" then
        imagePaths[visual.image] = (imagePaths[visual.image] or 0) + 1
      end
    end
  end
  local distinct = 0
  for _ in pairs(imagePaths) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, 64, "each board's sixteen tiles carry their own source art")
  Assert.isTrue(type(manifest.schema) == "string" and #manifest.schema > 0, "the manifest names its schema")
end

function T.compiler_emits_both_panes_hover_patches_clips_text_and_cues(romFs, versionId)
  local manifest = manifestOf(bundleFor(romFs, versionId))
  local backgrounds = assert(manifest.backgrounds, "the manifest carries the native panes")
  for _, role in ipairs({ "main", "sub" }) do
    local pane = assert(backgrounds[role], "the " .. role .. " pane is present")
    Assert.equal(pane.width, 256, "the " .. role .. " pane keeps the native width")
    Assert.isTrue(type(pane.height) == "number" and pane.height >= 192, "the " .. role .. " pane is full height")
  end
  local patches = assert(backgrounds.hoverPatches, "the board marks carry all three hover patches")
  local patchCount = 0
  for _ in pairs(patches) do
    patchCount = patchCount + 1
  end
  Assert.equal(patchCount, 3, "exactly the valid, origin, and source-hover patches publish")
  local clips = assert(manifest.clips, "the manifest carries the cursor clips")
  local cursor = assert(clips.cursor, "the cursor clip set publishes")
  for sequence = 0, 3 do
    Assert.isTrue(clipTicks(cursor[sequence]) > 0, "cursor sequence " .. sequence .. " has positive duration")
  end
  local texts = assert(manifest.texts, "the manifest carries the puzzle text roles")
  Assert.notNil(texts.quit, "the Quit label publishes")
  Assert.notNil(texts.confirmQuit, "the quit confirmation publishes")
  local hints = assert(texts.hints, "one hint publishes per board")
  for puzzleId = 0, 3 do
    Assert.notNil(hints[puzzleId], "board " .. puzzleId .. " hint publishes")
  end
  local cueStrings = collectStrings(manifest.audio or {}, {})
  for _, sequence in ipairs({
    "SEQ_SE_GS_SEKIBAN_SENTAKU",
    "SEQ_SE_GS_SEKIBAN_KAITEN",
    "SEQ_SE_DP_BOX01",
    "SEQ_SE_GS_PUZZLETOKU",
    "SEQ_SE_DP_SELECT",
  }) do
    local found = false
    for _, candidate in ipairs(cueStrings) do
      if candidate == sequence then
        found = true
      end
    end
    Assert.isTrue(found, "the manifest resolves the source cue " .. sequence)
  end
  Assert.notNil(manifest.clearPulse, "the clear pulse publishes its palette subset representation")
end

return RomSuite.fromFacts(T)
