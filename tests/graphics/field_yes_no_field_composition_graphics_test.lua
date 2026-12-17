-- Production FieldState composition for adapted field Yes/No presentation.

local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local Assert = require("tests.support.Assert")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local PixelScale = require("libs.ui.src.PixelScale")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local function freshGame(versionId)
  return FinalizedGameFixture.build(versionId, { textFrame = 1 })
end

local function readyVersion()
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      return versionId
    end
  end
  error("a ready game dump and derived cache are required")
end

local function topology(width, height, safeRect)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    safeRect = safeRect,
    role = "world",
    touch = false,
  })
end

local function openScriptDialogue(state)
  local host = assert(state.runtime.scripts.dialogueHost)
  host:startPrint("msg.hgss.0542.00034", {}, {})
  for _ = 1, 600 do
    if host:printProgress().done then
      break
    end
    host:advance({})
  end
  Assert.isTrue(host:printProgress().done, "the script-owned message printer must finish")
  Assert.isTrue(state.runtime.dialogue:isModal(), "the script-owned dialogue must remain open")
  return host
end

local function openScriptDialogueAndChoice(state)
  local host = openScriptDialogue(state)
  host:askYesNo(assert(assert(state.runtime).session).tick)
  Assert.notNil(host:yesNoPresentation(), "the script-owned choice must be active")
end

local function render(scope, state, width, height)
  local graphics = love.graphics
  local canvas = scope:own(graphics.newCanvas(width, height))
  graphics.setCanvas(canvas)
  graphics.clear(0, 0, 0, 0)
  state:draw()
  graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

local function assertChangedPixelsInsideFrame(image, comparison, frame)
  local left = math.max(0, frame.x)
  local top = math.max(0, frame.y)
  local right = math.min(image:getWidth(), frame.x + frame.width)
  local bottom = math.min(image:getHeight(), frame.y + frame.height)
  for y = top, bottom - 1 do
    for x = left, right - 1 do
      local red, green, blue, alpha = image:getPixel(x, y)
      local otherRed, otherGreen, otherBlue, otherAlpha = comparison:getPixel(x, y)
      if red ~= otherRed or green ~= otherGreen or blue ~= otherBlue or alpha ~= otherAlpha then
        return
      end
    end
  end
  Assert.fail("the scheduler-owned Yes/No frame must change pixels inside its production frame bounds")
end

local function assertContextChoiceComposition(scope, width, height, safeRect, dualDisplay)
  local originalGetDimensions = love.graphics.getDimensions
  rawset(love.graphics, "getDimensions", function()
    return width, height
  end)
  local state
  local resolvedLayout
  local resolvedStatus
  local resolvedInputs
  local ok, err = xpcall(function()
    local topologyProvider
    if dualDisplay then
      topologyProvider = function()
        return ScreenTopology.dualDisplay({
          id = "upper",
          rect = { x = 0, y = 0, width = 256, height = 192 },
          role = "world",
          touch = false,
        }, {
          id = "lower",
          rect = { x = 256, y = 0, width = 256, height = 192 },
          role = "auxiliary",
          touch = true,
        })
      end
    else
      topologyProvider = function()
        return topology(width, height, safeRect)
      end
    end
    local cacheFs = GeneratedCacheFixture.reader(readyVersion())
    -- The presented runtime borrows the selected epoch's CPU owners for the
    -- boot; the scope releases them after the state disposes.
    local assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
    state = FieldState.new(freshGame(readyVersion()), {
      topologyProvider = topologyProvider,
      derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
    })
    scope:own({
      release = function()
        state:dispose()
      end,
    })

    local renderer = assert(state.presentationResources).yesNoRenderer
    local originalDraw = renderer.draw
    renderer.draw = function(self, status, layout)
      resolvedStatus = status
      resolvedLayout = layout
      return originalDraw(self, status, layout)
    end

    local runtime = assert(state.runtime)
    for _ = 1, 120 do
      if runtime.session.mapEntryStage == nil then
        break
      end
      state:update(1 / 60)
      if runtime.session.mapEntryStage == "await_presentation" then
        state:draw()
      end
    end
    Assert.isNil(runtime.session.mapEntryStage, "production field entry settles before contextual choice")

    local dialogueHost = openScriptDialogue(state)
    local dialogueOnly = render(scope, state, width, height)
    local provider = assert(runtime.contextChoiceProvider)
    provider:open()
    Assert.isNil(dialogueHost:yesNoPresentation(), "context choice stays separate from opcode-63 Yes/No")
    Assert.deepEqual(provider:status(), { state = "active", selected = 0 })
    local contextChoice = render(scope, state, width, height)
    resolvedInputs = runtime:yesNoPresentationContext()

    Assert.notNil(resolvedLayout, "active context choice reaches the shared field Yes/No renderer")
    Assert.equal(resolvedStatus.active, true, "the normalized context choice is active")
    Assert.equal(resolvedStatus.selectedIndex, 0, "the renderer observes the provider's initial selection")
    local options = dialogueHost:yesNoOptions()
    Assert.equal(resolvedStatus.yesText, options.yesText, "context choice reuses localized Yes text")
    Assert.equal(resolvedStatus.noText, options.noText, "context choice reuses localized No text")
    Assert.equal(resolvedStatus.frameIndex, options.frameIndex, "context choice reuses the player frame")
    local placement = assert(resolvedLayout.placement)
    assertChangedPixelsInsideFrame(contextChoice, dialogueOnly, placement.frame)

    if dualDisplay then
      Assert.equal(resolvedLayout.presentation, "source", "dual-display choice uses auxiliary source coordinates")
      Assert.equal(assert(resolvedLayout.surface).role, "auxiliary", "choice is placed on the auxiliary display")
      Assert.isTrue(placement.frame.x >= 256, "source choice stays on the auxiliary surface")
    else
      Assert.equal(resolvedLayout.presentation, "adapted", "one-display choice uses adapted field coordinates")
      Assert.notNil(resolvedInputs.dialogueBox, "one-display contextual choice attaches to the open dialogue")
      Assert.equal(
        placement.frame.x + placement.frame.width,
        resolvedInputs.dialogueBox.x + resolvedInputs.dialogueBox.width,
        "context choice aligns its right edge with the dialogue"
      )
      Assert.equal(
        placement.frame.y + placement.frame.height + 2 * placement.scale,
        resolvedInputs.dialogueBox.y,
        "context choice keeps the existing dialogue gap"
      )
    end

    provider:select(1)
    local selectedNo = render(scope, state, width, height)
    Assert.equal(provider:status().selected, 1, "semantic navigation updates the provider selection")
    Assert.equal(resolvedStatus.selectedIndex, 1, "the next layout observes the selected No row")
    assertChangedPixelsInsideFrame(selectedNo, contextChoice, assert(resolvedLayout.placement).frame)
    provider:close()

    dialogueHost:askYesNo(runtime.session.tick)
    provider:open()
    local compositionValid, compositionError = pcall(function()
      render(scope, state, width, height)
    end)
    Assert.isFalse(compositionValid, "simultaneous field two-choice prompts are rejected")
    Assert.isTrue(
      tostring(compositionError):find(
        "field cannot present opcode-63 and contextual two-choice prompts at once",
        1,
        true
      ) ~= nil,
      "the invalid modal composition is identified"
    )
    provider:close()
    dialogueHost:closeYesNo()
    dialogueHost:close(true)
  end, debug.traceback)
  rawset(love.graphics, "getDimensions", originalGetDimensions)
  if not ok then
    error(err, 0)
  end
end

local function assertMenuComposition(scope, width, height, safeRect)
  local originalGetDimensions = love.graphics.getDimensions
  rawset(love.graphics, "getDimensions", function()
    return width, height
  end)
  local state
  local resolvedYesNoLayout
  local resolvedYesNoInputs
  local resolvedDialoguePresentation
  local ok, err = xpcall(function()
    local cacheFs = GeneratedCacheFixture.reader(readyVersion())
    -- The presented runtime borrows the selected epoch's CPU owners for the
    -- boot; the scope releases them after the state disposes.
    local assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
    state = FieldState.new(freshGame(readyVersion()), {
      topologyProvider = function()
        return topology(width, height, safeRect)
      end,
      derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
    })
    scope:own({
      release = function()
        state:dispose()
      end,
    })

    local yesNoRenderer = assert(state.presentationResources and state.presentationResources.yesNoRenderer)
    local drawChoice = yesNoRenderer.draw
    yesNoRenderer.draw = function(self, status, layout)
      resolvedYesNoLayout = layout
      return drawChoice(self, status, layout)
    end
    local dialogueRenderer = assert(state.presentationResources.dialogueRenderer)
    local drawDialogue = dialogueRenderer.draw
    dialogueRenderer.draw = function(self, dialogue, presentation)
      resolvedDialoguePresentation = presentation
      return drawDialogue(self, dialogue, presentation)
    end

    local runtime = assert(state.runtime)
    for _ = 1, 120 do
      if runtime.session.mapEntryStage == nil then
        break
      end
      state:update(1 / 60)
      if runtime.session.mapEntryStage == "await_presentation" then
        state:draw()
      end
    end
    Assert.isNil(runtime.session.mapEntryStage, "the production field entry must settle before drawing")

    local dialogueHost = assert(runtime.scripts.dialogueHost)
    dialogueHost:askYesNo(runtime.session.tick)
    Assert.isFalse(runtime.dialogue:isModal(), "standalone choice must not require ordinary dialogue")
    Assert.notNil(dialogueHost:yesNoPresentation(), "the script-owned standalone choice must be active")

    render(scope, state, width, height)
    Assert.notNil(resolvedYesNoLayout, "active standalone choice must reach the field Yes/No renderer")
    resolvedYesNoInputs = runtime:yesNoPresentationContext()
    dialogueHost:closeYesNo()

    local bounds = assert(runtime.viewport.worldViewport)
    local standaloneLayout = assert(resolvedYesNoLayout)
    local standaloneInputs = assert(resolvedYesNoInputs)
    Assert.isNil(standaloneInputs.dialogueBox, "standalone choice layout has no dialogue anchor")
    Assert.equal(
      standaloneInputs.preferredScale,
      runtime.fieldPixelScale:resolvedScale(),
      "standalone choice layout uses the resolved field scale"
    )
    local standaloneFrame = assert(standaloneLayout.placement).frame
    Assert.isTrue(standaloneFrame.x >= bounds.x, "complete standalone frame stays inside field UI bounds")
    Assert.isTrue(standaloneFrame.y >= bounds.y, "complete standalone frame stays inside field UI bounds")
    Assert.isTrue(
      standaloneFrame.x + standaloneFrame.width <= bounds.x + bounds.width,
      "complete standalone frame stays inside field UI bounds"
    )
    Assert.isTrue(
      standaloneFrame.y + standaloneFrame.height <= bounds.y + bounds.height,
      "complete standalone frame stays inside field UI bounds"
    )
    openScriptDialogueAndChoice(state)

    local withChoice = render(scope, state, width, height)
    local attachedInputs = runtime:yesNoPresentationContext()
    runtime.scripts.dialogueHost:closeYesNo()
    local dialogueOnly = render(scope, state, width, height)
    runtime.scripts.dialogueHost:close(true)

    local frame = assert(assert(resolvedYesNoLayout).placement).frame
    local dialogueBox = assert(attachedInputs.dialogueBox)
    local dialogueOuterRect = assert(assert(resolvedDialoguePresentation).outerRect)
    Assert.equal(dialogueBox.x, dialogueOuterRect.x, "dialogue-attached choice keeps the dialogue horizontal anchor")
    Assert.equal(dialogueBox.y, dialogueOuterRect.y, "dialogue-attached choice keeps the dialogue vertical anchor")
    Assert.equal(dialogueBox.width, dialogueOuterRect.width, "dialogue-attached choice keeps dialogue width")
    Assert.equal(dialogueBox.height, dialogueOuterRect.height, "dialogue-attached choice keeps dialogue height")
    Assert.near(
      frame.x + frame.width,
      dialogueBox.x + dialogueBox.width,
      1e-9,
      "the production layout aligns its complete exterior frame with the dialogue"
    )
    Assert.near(
      frame.y + frame.height + 2 * resolvedYesNoLayout.placement.scale,
      dialogueBox.y,
      1e-9,
      "the production layout keeps the choice two logical pixels above the dialogue"
    )
    local resolvedScale = runtime.fieldPixelScale:resolvedScale()
    local dialogueScale = PixelScale.fitPreferred(bounds, 256, 48, resolvedScale)
    Assert.equal(attachedInputs.preferredScale, dialogueScale, "dialogue-attached choice keeps the dialogue scale")
    local expectedScale = resolvedYesNoLayout.placement.scale
    Assert.isTrue(expectedScale > 0 and expectedScale <= dialogueScale, "choice scale fits above the dialogue")
    assertChangedPixelsInsideFrame(withChoice, dialogueOnly, frame)
    -- The complete menu spans the label-driven body plus the source frame
    -- overhang (two 8px tiles left, three right), at the resolved scale, with
    -- the same slack the fixed-width assertion allowed for transparent texels.
    local menuOuterWidth = assert(assert(resolvedYesNoLayout.content).width) + 40
    Assert.isTrue(
      frame.width >= menuOuterWidth * expectedScale - (4 * expectedScale + 1),
      string.format(
        "the complete menu follows the field's resolved presentation scale (frame=%d, expectedScale=%d, dialogueScale=%d, resolvedScale=%s)",
        frame.width,
        expectedScale,
        dialogueScale,
        tostring(resolvedScale)
      )
    )
  end, debug.traceback)
  rawset(love.graphics, "getDimensions", originalGetDimensions)
  if not ok then
    error(err, 0)
  end
end

function T.four_three_standalone_choice_and_attached_dialogue_keep_their_layouts(scope)
  assertMenuComposition(scope, 640, 480)
end

-- Host-geometry variants of the standalone/attached layout rules are
-- proven at the renderer boundary in field_yes_no_graphics_test; this
-- composition boot keeps the one host that exercises both placements.
function T.context_choice_attaches_on_a_wide_host(scope)
  assertContextChoiceComposition(scope, 960, 540)
end

function T.context_choice_uses_auxiliary_source_layout_on_dual_display(scope)
  assertContextChoiceComposition(scope, 512, 192, nil, true)
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "field-runtime",
  -- The finalized game sits in New Bark; the composed field admits the
  -- surrounding maps' logical data with it.
  "map-data:60",
  "map-data:48",
  "map-data:31",
  "map-data:47",
  "map-data:33",
  "map-data:67",
  "map-data:99",
  "map:60",
  "map:48",
  "map:31",
  "map:47",
  "map:33",
  "map:67",
  "map:99",
  "message-bank:542",
}
return suite
