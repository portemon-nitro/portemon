-- Single-pane plan, pointer and dock-drawing contracts for the compact
-- battle composition: fixed dock boxes derived from the real theme
-- insets, half-open hit cells, in-cell label regions, shared-frame
-- composition and integer addressability on tiny pair fallbacks. All
-- fixtures are synthetic; the real application session, the real battle
-- interface set and the real dialogue theme carry the geometry.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
local BattleScreenInterface = require("game.hgss.src.battle.BattleScreenInterface")
local FakeGraphics = require("tests.support.FakeGraphics")
local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

-- Drains one typed composition frame through the recording boundary so
-- compact content assertions observe production draws without GPU.
---@param graphics table recording graphics boundary under drawing
---@return function renderPictures stub behind the test asset holder
local function drainPictures(graphics)
  return function(_, drawGraphics, frame)
    CompositionFrameDrain.drain(drawGraphics, frame)
    return { handle = "picture-composite" }
  end
end

local T = {}

local function fakeImage(key)
  return {
    handle = key,
    getDimensions = function()
      return 80, 80
    end,
    getWidth = function()
      return 80
    end,
    getHeight = function()
      return 80
    end,
    setFilter = function() end,
  }
end

local COMPACT_MODULE = "game.hgss.src.battle.BattleCompactInterface"

---@param width integer host width under test driving
---@param height integer host height under test driving
---@param signature string stable measurement identity under test driving
---@return table caller-owned single-surface display facts
local function singleMeasurement(width, height, signature)
  return {
    width = width,
    height = height,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = signature,
  }
end

---@param mode string controller mode under test driving
---@param overrides table? snapshot fields replacing the command defaults
---@return table internal semantic snapshot for resolvers and renderers
local function snapshot(mode, overrides)
  local manifest = BattlePresentationManifestFixture.manifest()
  local view = {
    mode = mode,
    battleKind = "wild",
    selection = "fight",
    armed = nil,
    requestId = 7,
    message = "What will MINT do?",
    messageId = 1,
    battlers = {
      { combatant = 1, side = 1, hp = 52, maxHp = 52, visible = true, name = "LEAD", level = 20, shakeDx = 0 },
      { combatant = 3, side = 2, hp = 57, maxHp = 57, visible = true, name = "FOE", level = 20, shakeDx = 0 },
    },
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
    moves = {
      { slot = 0, name = "TACKLE", pp = 35, maxPp = 35, moveType = "NORMAL", enabled = true },
      { slot = 1, name = "GROWL", pp = 40, maxPp = 40, moveType = "NORMAL", enabled = true },
      { slot = 2, name = "TAIL WHIP", pp = 0, maxPp = 30, moveType = "NORMAL", enabled = false, reason = "no PP left" },
      { slot = 3, enabled = false, reason = "empty" },
    },
    ownBalls = { 1, 0, 0, 0, 0, 0 },
    foeBalls = { 1, 0, 0, 0, 0, 0 },
    arrowFrame = 0,
    childIntent = nil,
    slotGeometry = manifest.battlefield.slots,
    hudSections = { player = manifest.hud.player, enemy = manifest.hud.enemy },
    hudPatchSpans = manifest.hud.patchSpans,
    textPalettes = {
      narration = manifest.messages.roles.narration.palette,
      hud = manifest.messages.roles.hud.palette,
      menu = manifest.messages.roles.menu.palette,
      bag = manifest.messages.roles.bag.palette,
    },
    menuText = { pp = "PP", cancel = "CANCEL", targetCancel = "CANCEL" },
    effectInstances = {},
  }
  if mode == "moves" then
    view.selection = "move:0"
  elseif mode == "target" then
    view.selection = "target:0"
    -- The reachable target dock always carries its admitted
    -- candidates: rows never infer targets from the party layout.
    view.targetCandidates = {
      { id = "target:0", position = 1, combatant = 3, enabled = true, name = "FOE", level = 20 },
    }
  end
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      view[key] = value
    end
  end
  return view
end

---@param measurement table display facts under test driving
---@param view table internal semantic snapshot under test driving
---@return table resolved complete plan
local function resolve(measurement, view)
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  return session:resolve(measurement, view)
end

---@param actual table<string, unknown> resolved rect under comparison
---@param expected table<string, unknown> fixed compact rect under comparison
---@param what string rect role under comparison
local function assertRect(actual, expected, what)
  Assert.equal(actual.x, expected.x, what .. " keeps its left edge")
  Assert.equal(actual.y, expected.y, what .. " keeps its top edge")
  Assert.equal(actual.width, expected.width, what .. " keeps its width")
  Assert.equal(actual.height, expected.height, what .. " keeps its height")
end

---@param order table shared sequence log under recording
---@return table recording text boundary with a shared order log
local function recordingText(order)
  local text = { draws = {}, measures = 0 }
  function text.measure(content)
    text.measures = text.measures + 1
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    order[#order + 1] = "text"
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y, palette = nil }
  end
  function text.drawTextWithPalette(content, x, y, palette)
    order[#order + 1] = "text"
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y, palette = palette }
  end
  function text.drawTextForRole(_, content, x, y, palette)
    text.drawTextWithPalette(content, x, y, palette)
  end
  return text
end

---@param order table shared sequence log under recording
---@return table recording window boundary with a shared order log and a distinctive background
local function recordingWindows(order)
  local windows = { frames = {}, boxes = {}, background = { 0.2, 0.3, 0.1, 1 } }
  function windows.drawWindow(box, frameKey, background)
    windows.boxes[#windows.boxes + 1] = { box = box, frame = frameKey, background = background }
  end
  function windows.drawApplicationFrame(box, frameIndex)
    order[#order + 1] = "frame"
    windows.frames[#windows.frames + 1] =
      { box = { x = box.x, y = box.y, width = box.width, height = box.height }, index = frameIndex }
  end
  return windows
end

-- The command dock boxes match the fixed single-pane geometry and derive
-- from the outer allocations through the real theme insets with
-- 8-pixel-compatible content.
function T.command_dock_derives_from_real_theme_insets()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:command"), snapshot("command"))
  local content = assert(plan.content, "the compact plan carries its content")
  Assert.isTrue(content.compact == true, "the resolved plan is the compact composition")
  assertRect(content.scene, { x = 0, y = 0, width = 256, height = 136 }, "the scene viewport")
  assertRect(content.dock, { x = 0, y = 136, width = 256, height = 56 }, "the ordinary dock")
  assertRect(content.prompt.outer, { x = 0, y = 136, width = 112, height = 56 }, "the prompt outer allocation")
  assertRect(content.prompt.content, { x = 8, y = 144, width = 96, height = 40 }, "the prompt frame content")
  assertRect(content.commands.outer, { x = 112, y = 136, width = 144, height = 56 }, "the command outer allocation")
  assertRect(content.commands.content, { x = 120, y = 144, width = 128, height = 40 }, "the command frame content")
  local insets = FieldDialogueTheme.applicationFrameInsets()
  for _, named in ipairs({ { "prompt", content.prompt }, { "commands", content.commands } }) do
    local outer = named[2].outer
    local box = named[2].content
    Assert.equal(box.x, outer.x + insets.left, named[1] .. " content starts at the real horizontal inset")
    Assert.equal(box.width, outer.width - insets.left - insets.right, named[1] .. " content removes both insets")
    Assert.equal(box.y, outer.y + insets.top + 1, named[1] .. " content starts below the top cap strip")
    Assert.equal(
      box.height,
      outer.height - insets.top - insets.bottom - 2,
      named[1] .. " content height removes both cap strips"
    )
    Assert.equal(box.width % 8, 0, named[1] .. " content width stays 8-pixel compatible")
    Assert.equal(box.height % 8, 0, named[1] .. " content height stays 8-pixel compatible")
  end
  Assert.equal(#content.commands.cells, 4, "the command grid carries four hit cells")
  Assert.equal(#content.commands.cursors, 4, "every command cell carries its cursor origin")
end

-- The two-option dock (use-next, shift, confirm) frames its content
-- through the same 8-pixel tile frame as every other dock.
function T.two_option_dock_frames_eight_pixel_content()
  require(COMPACT_MODULE)
  for _, mode in ipairs({ "use-next", "shift", "confirm" }) do
    local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:" .. mode), snapshot(mode))
    local dock = assert(plan.content.twoOption, mode .. " publishes its two-option dock")
    Assert.equal(dock.content.width % 8, 0, mode .. " content width stays 8-pixel compatible")
    Assert.equal(dock.content.height % 8, 0, mode .. " content height stays 8-pixel compatible")
    local lastRow = dock.rows[#dock.rows]
    Assert.isTrue(
      lastRow.y + lastRow.height <= dock.content.y + dock.content.height,
      mode .. " answer rows stay inside the framed content"
    )
  end
end

-- The move dock uses the taller allocation with the fixed grid
-- constants, an operable Back cell and a measured information panel.
function T.move_dock_grid_back_and_info()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:moves"), snapshot("moves"))
  local content = assert(plan.content, "the move plan carries its content")
  Assert.isTrue(content.compact == true, "the move plan is the compact composition")
  assertRect(content.dock, { x = 0, y = 120, width = 256, height = 72 }, "moves use the taller dock")
  assertRect(content.movePanels.left, { x = 8, y = 128, width = 176, height = 56 }, "the move grid content")
  assertRect(content.movePanels.right, { x = 200, y = 128, width = 48, height = 56 }, "the information content")
  Assert.equal(content.moveGrid.x, 8, "the grid starts at the left content edge")
  Assert.equal(content.moveGrid.columnWidth, 88, "grid columns split the left content evenly")
  Assert.equal(content.moveGrid.rowHeight, 28, "grid rows split the left content evenly")
  assertRect(content.moveBack.rect, { x = 200, y = 164, width = 48, height = 20 }, "Back keeps its own cell")
  Assert.equal(content.moveBack.label.x, 204, "the Back label keeps its column")
  Assert.equal(content.moveBack.label.y, 166, "the Back label keeps its row")
  Assert.equal(#content.moveSlots, 4, "every slot carries its own type icon and PP geometry")
  for index, slot in ipairs(content.moveSlots) do
    local cellX = 8 + (index - 1) % 2 * 88
    local cellY = 128 + math.floor((index - 1) / 2) * 28
    Assert.isTrue(
      slot.icon.x >= cellX and slot.icon.x + slot.icon.width <= cellX + 88,
      "the type icon stays inside its own move cell"
    )
    Assert.equal(slot.icon.width, 32, "the type icon keeps its 32x16 source size")
    Assert.equal(slot.icon.height, 16, "the type icon keeps its 32x16 source size")
    Assert.isTrue(slot.icon.y >= cellY and slot.icon.y + 16 <= cellY + 28, "the type icon row stays inside its cell")
    Assert.isTrue(slot.pp.x >= slot.icon.x + 32, "the PP text follows its type icon")
    Assert.isTrue(slot.pp.x + slot.pp.width <= cellX + 88, "the PP text stays inside its cell")
    Assert.isTrue(content.moveLabels[index].y + 8 <= slot.icon.y, "the move name sits above the type icon row")
  end
  Assert.equal(#content.moveLabels, 4, "every slot keeps a label region")
  for index, region in ipairs(content.moveLabels) do
    local column = (index - 1) % 2
    local row = math.floor((index - 1) / 2)
    local cellX = 8 + column * 88
    local cellY = 128 + row * 28
    Assert.equal(region.x, cellX + 8, "slot labels begin eight pixels right of their cursor column")
    Assert.isTrue(region.x + region.width <= cellX + 88 - 1, "slot label regions never cross their cell edge")
    Assert.isTrue(region.y >= cellY and region.y + 16 <= cellY + 28, "slot label rows stay inside their cell")
  end
end

-- A target dock without admitted candidates offers only Back: rows
-- never infer targets from the party layout.
function T.target_dock_without_candidates_offers_only_back()
  require(COMPACT_MODULE)
  local candidateLess = snapshot("target")
  candidateLess.targetCandidates = nil
  local aimed = resolve(singleMeasurement(256, 192, "compact-plan-test:target-back"), candidateLess)
  local aimContent = assert(aimed.content, "the target plan carries its content")
  Assert.equal(#aimContent.targetRows, 1, "a candidate-less dock carries only its Back row")
  Assert.equal(aimContent.targetRows[1].id, "cancel", "the lone row carries the shared cancel identity")
end

-- Target rows derive from the admitted rows with a Back row beneath, and
-- narration owns the full-width ordinary dock alone.
function T.target_rows_and_narration_boxes()
  require(COMPACT_MODULE)
  local aimed = resolve(singleMeasurement(256, 192, "compact-plan-test:target"), snapshot("target"))
  local aimContent = assert(aimed.content, "the target plan carries its content")
  assertRect(aimContent.targetBox, { x = 8, y = 128, width = 240, height = 56 }, "targets use the full taller dock")
  Assert.isTrue(#aimContent.targetRows >= 2, "admitted rows plus a Back row resolve")
  local last = aimContent.targetRows[#aimContent.targetRows]
  Assert.equal(last.id, "cancel", "the final target row carries the shared cancel identity")
  for _, row in ipairs(aimContent.targetRows) do
    Assert.equal(row.height, 16, "target rows stay one line high")
  end
  Assert.equal(aimContent.targetRows[1].y, 130, "target rows start at the first line")
  local view = snapshot("target")
  for _, row in ipairs(aimContent.targetRows) do
    local mapped = aimed.mapInput(
      { type = "pointer_down", pointerId = "touch:0", x = row.x + math.floor(row.width / 2), y = row.y + 8 },
      view,
      aimed
    )
    Assert.notNil(mapped, "each exposed row claims its own control")
    Assert.equal(mapped.control.id, row.id, "pointer regions derive from the same rows as the drawing")
  end
  local narration =
    resolve(singleMeasurement(256, 192, "compact-plan-test:narration"), snapshot("narration", { selection = nil }))
  local narrated = assert(narration.content, "the narration plan carries its content")
  assertRect(narrated.narration.content, { x = 8, y = 144, width = 240, height = 40 }, "narration fills the dock")
  Assert.equal(narrated.narration.origin.x, 12, "narration keeps its text origin")
  Assert.equal(narrated.narration.origin.y, 146, "narration keeps its text row")
  Assert.equal(narrated.narration.width, 232, "narration keeps its text width")
  local quiet = snapshot("narration", { selection = nil })
  local down = narration.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 152, y = 154 }, quiet, narration)
  Assert.notNil(down, "the narration dock answers taps")
  local up = narration.mapInput({ type = "pointer_up", pointerId = "touch:0", x = 152, y = 154 }, quiet, narration)
  Assert.notNil(up, "the narration tap completes")
  local confirms = up.type == "confirm"
    or (up.type == "battle_activate" and type(up.control) == "table" and up.control.scope == "narration")
  Assert.isTrue(confirms, "the narration tap carries confirm semantics")
end

-- Pointer edges are half-open with a single host-to-logical transform:
-- shared edges belong to the right and lower cells, and a fitted pane
-- inverts host coordinates exactly once through its own placement.
function T.half_open_edges_and_single_session_transform()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:edges"), snapshot("command"))
  local content = assert(plan.content, "the command plan carries its content")
  local view = snapshot("command")
  local first = content.commands.cells[1]
  local edge = plan.mapInput(
    { type = "pointer_down", pointerId = "touch:0", x = first.x + first.width, y = first.y + 2 },
    view,
    plan
  )
  Assert.notNil(edge, "the shared vertical edge still claims a control")
  Assert.equal(edge.control.id, "bag", "half-open intervals give the shared edge to the right cell")
  local lower = plan.mapInput(
    { type = "pointer_down", pointerId = "touch:0", x = first.x + 2, y = first.y + first.height },
    view,
    plan
  )
  Assert.notNil(lower, "the shared horizontal edge still claims a control")
  Assert.equal(lower.control.id, "pokemon", "half-open intervals give the shared edge to the lower cell")
  Assert.isNil(
    plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 60, y = 140 }, view, plan),
    "the cap strip above the dock claims nothing"
  )
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  local fitted = session:resolve(singleMeasurement(320, 240, "compact-plan-test:fitted"), snapshot("command"))
  local placement = assert(fitted.panes[1], "the fitted pane resolves").placement
  local hostX = placement.origin.x + 152 * placement.scale
  local hostY = placement.origin.y + 154 * placement.scale
  local before = session:plan()
  Assert.equal(before.inputKey, fitted.inputKey, "the fitted resolve publishes its plan")
  local mapped = (session:plan().mapInput ~= nil) and fitted or nil
  Assert.notNil(mapped, "the fitted plan carries its mapper")
  local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
  local logicalX, logicalY = LayoutGeometry.hostToLogical(placement, hostX, hostY)
  Assert.notNil(logicalX, "the fitted placement inverts the host point")
  local pressed =
    fitted.mapInput({ type = "pointer_down", pointerId = "touch:0", x = logicalX, y = logicalY }, view, fitted)
  Assert.notNil(pressed, "the once-inverted point claims its control")
  Assert.equal(pressed.control.id, "fight", "the fitted pane answers the same Fight cell")
end

-- Releasing over a focused move or target still maps to a scoped pointer
-- activation. The screen owner, which has the armed press identity, decides
-- whether that release may activate it.
function T.focused_slot_release_stays_a_scoped_activation()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:confirm"), snapshot("moves"))
  local focused = snapshot("moves")
  local focusedRelease = plan.mapInput({ type = "pointer_up", pointerId = "touch:0", x = 52, y = 142 }, focused, plan)
  Assert.notNil(focusedRelease, "releasing over the focused slot answers")
  Assert.equal(focusedRelease.type, "battle_activate", "the focused move release stays scoped")
  Assert.equal(focusedRelease.control.id, "move:0", "the focused move release names its own slot")
  local unfocused = snapshot("moves", { selection = "move:1" })
  local activate = plan.mapInput({ type = "pointer_up", pointerId = "touch:0", x = 52, y = 142 }, unfocused, plan)
  Assert.notNil(activate, "releasing over an unfocused slot answers")
  Assert.equal(activate.type, "battle_activate", "unfocused releases keep the press convention")
  Assert.equal(activate.control.id, "move:0", "the release still names its own slot")
  local commandPlan = resolve(singleMeasurement(256, 192, "compact-plan-test:confirm-command"), snapshot("command"))
  local commandRelease = commandPlan.mapInput(
    { type = "pointer_up", pointerId = "touch:0", x = 152, y = 154 },
    snapshot("command"),
    commandPlan
  )
  Assert.notNil(commandRelease, "command releases answer")
  Assert.equal(commandRelease.type, "battle_activate", "the command grid keeps the press convention")
  local aimed = resolve(singleMeasurement(256, 192, "compact-plan-test:confirm-target"), snapshot("target"))
  local aimRelease =
    aimed.mapInput({ type = "pointer_up", pointerId = "touch:0", x = 128, y = 138 }, snapshot("target"), aimed)
  Assert.notNil(aimRelease, "releasing over the focused target answers")
  Assert.equal(aimRelease.type, "battle_activate", "the focused target release stays scoped")
  Assert.equal(aimRelease.control.id, "target:0", "the focused target release names its own row")
end

function T.native_child_tap_preserves_the_release_point()
  local view = snapshot("child", {
    childView = { kind = "bag", native = { layout = {} }, rows = {}, focusId = nil },
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:native-child-point"), view)
  local down = plan.mapInput({ type = "pointer_down", pointerId = "touch:native", x = 72, y = 48 }, view, plan)
  local up = plan.mapInput({ type = "pointer_up", pointerId = "touch:native", x = 72, y = 48 }, view, plan)
  Assert.notNil(down, "the native child accepts a compact touch press")
  Assert.notNil(up, "the native child accepts a compact touch release")
  Assert.equal(up.type, "child_activate", "the native child release stays a child activation")
  Assert.equal(up.control.id, "native", "the compact viewport dispatches through the native child owner")
  Assert.equal(up.x, 72, "native activation carries the release x coordinate")
  Assert.equal(up.y, 48, "native activation carries the release y coordinate")
end

-- Disabled options stay focusable while empty slots stay blank: the grid
-- never drops a slot identity, and the empty cell draws no name.
function T.disabled_focusable_absent_blank()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:disabled"), snapshot("moves"))
  local content = assert(plan.content, "the move plan carries its content")
  local view = snapshot("moves")
  local spent = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 52, y = 170 }, view, plan)
  Assert.notNil(spent, "the depleted cell claims its slot")
  Assert.equal(spent.control.id, "move:2", "the depleted slot keeps its identity for its reason")
  Assert.equal(spent.type, "battle_press", "disabled presses arm through the shared press convention")
  local empty = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 140, y = 170 }, view, plan)
  Assert.notNil(empty, "the empty fourth cell claims its slot")
  Assert.equal(empty.control.id, "move:3", "the empty slot keeps its identity instead of vanishing")
  local graphics = FakeGraphics.new({})
  local order = {}
  local resources = {
    graphics = graphics,
    text = recordingText(order),
    windows = recordingWindows(order),
    assets = {
      drawable = function(_, key)
        return fakeImage(key)
      end,
      renderPictures = drainPictures(graphics),
    },
    frameKey = "compact-plan-test-frame",
    sceneImageKey = "scene:test",
  }
  ApplicationPresentation.draw(graphics, resources, snapshot("moves"), plan)
  local drawn = resources.text.draws
  local named = 0
  for _, entry in ipairs(drawn) do
    if
      entry.content:find("TACKLE", 1, true) ~= nil
      or entry.content == "GROWL"
      or entry.content:find("TAIL WHIP", 1, true) ~= nil
    then
      named = named + 1
    end
  end
  Assert.isTrue(named >= 2, "usable move names draw inside their cells")
  local blankOrigin = content.moveLabels[4]
  for _, entry in ipairs(drawn) do
    Assert.isTrue(
      not (entry.x == blankOrigin.x and entry.y == blankOrigin.y),
      "the empty fourth slot draws no name at its label origin"
    )
  end
end

-- Long and wide names stay inside their own cells: label regions never
-- cross a cell edge and drawn text fits the measured region.
function T.label_clip_regions_bound_drawn_text()
  require(COMPACT_MODULE)
  local wide = snapshot("moves", {
    moves = {
      {
        slot = 0,
        name = "A davastatingly long technique name",
        pp = 35,
        maxPp = 35,
        moveType = "DRAGON",
        enabled = true,
      },
      {
        slot = 1,
        name = "つるぎのまいかぜおこし",
        pp = 20,
        maxPp = 20,
        moveType = "FLYING",
        enabled = true,
      },
      { slot = 2, name = "SPLASH", pp = 0, maxPp = 40, moveType = "NORMAL", enabled = false, reason = "no PP left" },
      { slot = 3, enabled = false, reason = "empty" },
    },
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:labels"), wide)
  local content = assert(plan.content, "the wide move plan carries its content")
  Assert.equal(#content.moveLabels, 4, "long names never collapse the slot list")
  for index, region in ipairs(content.moveLabels) do
    local column = (index - 1) % 2
    local cellX = 8 + column * 88
    Assert.isTrue(region.x + region.width <= cellX + 88 - 1, "even the longest label region stays inside its own cell")
  end
  local graphics = FakeGraphics.new({})
  local order = {}
  local text = recordingText(order)
  ApplicationPresentation.draw(graphics, {
    graphics = graphics,
    text = text,
    windows = recordingWindows(order),
    assets = {
      drawable = function(_, key)
        return fakeImage(key)
      end,
      renderPictures = drainPictures(graphics),
    },
    frameKey = "compact-plan-test-frame",
    sceneImageKey = "scene:test",
  }, wide, plan)
  for _, entry in ipairs(text.draws) do
    local width = text.measure(entry.content).width
    local insideGrid = entry.y == 134 or entry.y == 162
    if insideGrid and (entry.x == 16 or entry.x == 104) then
      Assert.isTrue(width <= 79, "drawn move names fit their measured cell region: " .. entry.content)
    end
  end
  local promptPlan = resolve(
    singleMeasurement(256, 192, "compact-plan-test:prompt-page"),
    snapshot("command", { message = string.rep("Abcdefghij ", 20) })
  )
  local promptGraphics = FakeGraphics.new({})
  local promptOrder = {}
  local promptText = recordingText(promptOrder)
  ApplicationPresentation.draw(promptGraphics, {
    graphics = promptGraphics,
    text = promptText,
    windows = recordingWindows(promptOrder),
    assets = {
      drawable = function(_, key)
        return fakeImage(key)
      end,
      renderPictures = drainPictures(promptGraphics),
    },
    frameKey = "compact-plan-test-frame",
    sceneImageKey = "scene:test",
  }, snapshot("command", { message = string.rep("Abcdefghij ", 20) }), promptPlan)
  local promptBox = assert(promptPlan.content.prompt, "the prompt plan carries its prompt").content
  local promptHud = assert(promptPlan.content.hud, "the prompt plan carries its HUD bounds")
  local promptHudRegions = {}
  for _, side in ipairs({ promptHud.enemy, promptHud.player }) do
    for _, region in ipairs(side.regions) do
      if type(region.text) == "string" and region.text ~= "" then
        promptHudRegions[#promptHudRegions + 1] = region
      end
    end
  end
  for _, entry in ipairs(promptText.draws) do
    local hudScoped = false
    for _, region in ipairs(promptHudRegions) do
      if entry.content == region.text and entry.x == region.x and entry.y == region.y then
        hudScoped = true
        break
      end
    end
    if not hudScoped and entry.palette == nil and entry.x < 112 then
      Assert.isTrue(
        entry.y >= promptBox.y + 2,
        "wrapped prompt text stays below the cap-overlap row (" .. entry.y .. " < " .. (promptBox.y + 2) .. ")"
      )
      Assert.isTrue(
        entry.y + 16 <= promptBox.y + promptBox.height - 1,
        "wrapped prompt text stays above the bottom cap row"
      )
      Assert.isTrue(
        promptText.measure(entry.content).width <= 88,
        "wrapped prompt lines fit the prompt width: " .. entry.content
      )
    end
  end
end

-- Compact HUD anchors follow the visible-bounds policy while the paired
-- native anchors stay exactly where the source geometry puts them.
function T.hud_anchors_and_native_defaults_unaffected()
  require(COMPACT_MODULE)
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:hud"), snapshot("command"))
  local content = assert(plan.content, "the compact plan carries its content")
  Assert.equal(content.hud.enemy.x, 4, "the enemy bounds keep their left anchor")
  Assert.equal(content.hud.enemy.y, 4, "the enemy bounds keep their top anchor")
  Assert.equal(content.hud.player.rightEdge, 252, "the player bounds keep their right edge")
  Assert.equal(content.hud.player.y, 4, "the player bounds keep the upper-right anchor")
  Assert.isNil(content.playerCenter, "no interim portrait center survives beside the shared transform")
  Assert.isNil(content.enemyCenter, "no interim enemy center survives beside the shared transform")
  Assert.equal(BattleRenderer.PLAYER_CENTER.x, 64, "the native player image center is unchanged")
  Assert.equal(BattleRenderer.ENEMY_CENTER.x, 192, "the native enemy image center is unchanged")
  Assert.equal(BattleRenderer.PLAYER_HUD.x, 192, "the native player HUD anchor is unchanged")
  Assert.equal(BattleRenderer.ENEMY_HUD.x, 58, "the native enemy HUD anchor is unchanged")
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  local dual = session:resolve({
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
      "compact-plan-test:dual-native"
    ),
    pixelRatio = 1,
    signature = "compact-plan-test:dual-native",
  }, snapshot("command"))
  Assert.equal(#dual.panes, 2, "the dual composition keeps both native panes")
  Assert.isTrue(dual.content.compact ~= true, "the paired plan carries no compact marker")
  local native =
    dual.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 128, y = 83 }, snapshot("command"), dual)
  Assert.notNil(native, "the native Fight anchor still claims its control")
  Assert.equal(native.control.id, "fight", "the native Fight anchor keeps its identity")
end

-- The input key is stable across equivalent resolutions, turns on
-- mode and request changes, and never turns on a held press or the
-- selection that press moves.
function T.input_key_semantics()
  require(COMPACT_MODULE)
  local measurement = singleMeasurement(256, 192, "compact-plan-test:key")
  local key = resolve(measurement, snapshot("command")).inputKey
  Assert.equal(resolve(measurement, snapshot("command")).inputKey, key, "equivalent resolutions keep the key")
  Assert.equal(
    resolve(measurement, snapshot("command", { selection = "bag" })).inputKey,
    key,
    "a selection change keeps the key"
  )
  Assert.isTrue(resolve(measurement, snapshot("moves")).inputKey ~= key, "a mode change turns the key")
  Assert.isTrue(
    resolve(measurement, snapshot("command", { requestId = 9 })).inputKey ~= key,
    "a request change turns the key"
  )
  Assert.equal(
    resolve(measurement, snapshot("command", { armed = { scope = "command", id = "fight" } })).inputKey,
    key,
    "a held press alone never turns the key"
  )
end

-- Every framed content box satisfies the real frame geometry: the theme
-- computes tile placements for each box, and dock text origins stay
-- clear of the cap-overlap rows inside their own panel bands.
function T.content_boxes_satisfy_real_frame_geometry()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:frames"), snapshot("command"))
  local content = assert(plan.content, "the compact plan carries its content")
  local boxes = {
    { name = "prompt", outer = content.prompt.outer, box = content.prompt.content },
    { name = "commands", outer = content.commands.outer, box = content.commands.content },
    { name = "moves", outer = { x = 0, y = 120, width = 192, height = 72 }, box = content.movePanels.left },
    { name = "move-info", outer = { x = 192, y = 120, width = 64, height = 72 }, box = content.movePanels.right },
    { name = "target", outer = { x = 0, y = 120, width = 256, height = 72 }, box = content.targetBox },
    { name = "narration", outer = { x = 0, y = 136, width = 256, height = 56 }, box = content.narration.content },
  }
  local origins = {
    { x = 12, y = 146, box = "prompt" },
    { x = 128, y = 146, box = "commands" },
    { x = 192, y = 166, box = "commands" },
    { x = 16, y = 134, box = "moves" },
    { x = 202, y = 130, box = "move-info" },
    { x = 12, y = 146, box = "narration" },
  }
  local byName = {}
  for _, dock in ipairs(boxes) do
    byName[dock.name] = dock.box
    local placements = FieldDialogueTheme.applicationFrameTilePlacements(dock.box)
    for _, group in ipairs({ placements.top, placements.sides, placements.bottom }) do
      for _, placement in ipairs(group) do
        Assert.isTrue(
          placement.x >= dock.outer.x - 8 and placement.x + 8 <= dock.outer.x + dock.outer.width + 8,
          dock.name .. " border tiles stay on their own panel band"
        )
        Assert.isTrue(
          placement.y >= dock.outer.y - 8 and placement.y + 8 <= dock.outer.y + dock.outer.height + 8,
          dock.name .. " cap tiles stay on their own dock band"
        )
      end
    end
  end
  for _, origin in ipairs(origins) do
    local box = assert(byName[origin.box], "the text origin names its dock box")
    Assert.isTrue(origin.y >= box.y + 2, "text stays two pixels below the cap-overlap row")
    Assert.isTrue(origin.y + 16 <= box.y + box.height - 1, "text stays above the bottom cap-overlap row")
  end
end

-- A pair without room takes the addressable compact pane: the tiny host
-- keeps integer mapping so every cell stays pointer-operable, while
-- coordinates outside the application do nothing.
function T.pair_fallback_is_compact_integer_addressable()
  require(COMPACT_MODULE)
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  local plan = session:resolve(singleMeasurement(100, 60, "compact-plan-test:pair-too-small"), snapshot("command"))
  Assert.isNil(plan.content.pendingAdapter, "the fallback is the compact composition, not the pending adapter")
  Assert.isNil(plan.content.tooSmall, "the fallback fits its one pane, it is not too small")
  Assert.isTrue(plan.content.compact == true, "the fallback plan says it is the compact composition")
  assertRect(
    plan.content.commands.content,
    { x = 120, y = 144, width = 128, height = 40 },
    "the fallback keeps the exact command content box"
  )
  local placement = assert(plan.panes[1], "the fallback pane resolves").placement
  Assert.equal(placement.pixelMode, "fit", "the fallback publishes an explicit fractional fit")
  Assert.isTrue(placement.scale < 1, "the fallback fits below 1x")
  Assert.deepEqual(
    placement.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "the fallback hides no source pixel"
  )
  Assert.deepEqual(
    placement.crop or { left = 0, right = 0, top = 0, bottom = 0 },
    { left = 0, right = 0, top = 0, bottom = 0 },
    "the fallback crops nothing"
  )
  local view = snapshot("command")
  local run = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 216, y = 174 }, view, plan)
  Assert.notNil(run, "the fallback Run cell claims its control through the fractional placement")
  Assert.equal(run.control.id, "run", "the fallback keeps the Run identity")
  Assert.isNil(
    plan.mapInput({ type = "pointer_down", pointerId = "touch:0", outside = true }, view, plan),
    "coordinates outside the application do nothing"
  )
end

-- Doubles use four fixed compact panels and four half-size portrait
-- allocations, all clear of every dock while retaining canonical slots.
function T.doubles_panels_and_portraits_fit_the_locked_compact_band()
  require(COMPACT_MODULE)
  local view = snapshot("command", {
    battlers = {
      { combatant = 3, side = 2, position = 3, hp = 1, maxHp = 20, visible = true, name = "FOE LEFT", level = 5 },
      { combatant = 1, side = 1, position = 1, hp = 12, maxHp = 12, visible = true, name = "ALLY LEFT", level = 8 },
      { combatant = 4, side = 2, position = 4, hp = 20, maxHp = 20, visible = true, name = "FOE RIGHT", level = 7 },
      { combatant = 2, side = 1, position = 2, hp = 3, maxHp = 15, visible = true, name = "ALLY RIGHT", level = 9 },
    },
  })
  local panelRects = {
    { x = 4, y = 0, width = 120, height = 40 },
    { x = 132, y = 0, width = 120, height = 40 },
    { x = 4, y = 80, width = 120, height = 40 },
    { x = 132, y = 80, width = 120, height = 40 },
  }
  local pictureRects = {
    { position = 1, x = 72, y = 40, width = 40, height = 40, scale = 0.5 },
    { position = 2, x = 200, y = 40, width = 40, height = 40, scale = 0.5 },
    { position = 3, x = 24, y = 40, width = 40, height = 40, scale = 0.5 },
    { position = 4, x = 152, y = 40, width = 40, height = 40, scale = 0.5 },
  }
  for _, mode in ipairs({ "command", "moves", "target", "narration" }) do
    view.mode = mode
    local content = assert(resolve(singleMeasurement(256, 192, "compact-doubles:" .. mode), view).content)
    local boxes = assert(content.hud.boxes)
    Assert.equal(#boxes, 4, mode .. " retains all canonical panel slots")
    for index, expected in ipairs(panelRects) do
      assertRect(boxes[index], expected, mode .. " panel " .. index)
      Assert.isTrue(boxes[index].y + boxes[index].height <= 120, mode .. " panel stays above the earliest dock")
    end
  end
end

-- Compact fallback cases share one logical battlefield transform across
-- host aspect ratios; paired native panes do not consume the adapted
-- plan. The transform fits the native lattice uniformly inside the
-- scene rectangle, so host fitting never moves world art on its own.
function T.doubles_compact_geometry_survives_fitted_host_topologies()
  require(COMPACT_MODULE)
  local view = snapshot("moves", {
    battlers = {
      { combatant = 1, side = 1, position = 1, visible = true },
      { combatant = 2, side = 1, position = 2, visible = true },
      { combatant = 3, side = 2, position = 3, visible = true },
      { combatant = 4, side = 2, position = 4, visible = true },
    },
  })
  local first = nil
  for _, dimensions in ipairs({ { 320, 240 }, { 400, 240 }, { 240, 400 }, { 320, 320 } }) do
    local plan =
      resolve(singleMeasurement(dimensions[1], dimensions[2], "compact-doubles-fitted:" .. dimensions[1]), view)
    local content = assert(plan.content)
    local transform = assert(content.worldTransform, "the fitted plan carries one battlefield transform")
    if first == nil then
      first = transform
    else
      Assert.deepEqual(transform, first, "fitted hosts share the logical world fit")
    end
    local scene = assert(content.scene, "the fitted plan carries its scene rectangle")
    Assert.equal(
      transform.scale,
      math.min(scene.width / 256, scene.height / 192),
      "the shared fit stays uniform inside the scene"
    )
  end
end

-- A below-1x native-like host keeps the compact family operable through
-- an uncropped fractional body: the logical boxes stay identical while
-- the placement carries the explicit fit marker so every cell stays
-- pointer-addressable through one transform.
function T.tiny_native_like_keeps_fractional_body_operable()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(200, 150, "compact-plan-test:downfit"), snapshot("command"))
  local content = assert(plan.content, "the tiny plan carries its content")
  Assert.isTrue(content.compact == true, "the tiny plan is the compact composition")
  assertRect(
    content.commands.content,
    { x = 120, y = 144, width = 128, height = 40 },
    "the tiny host keeps the identical logical command box"
  )
  local placement = assert(plan.panes[1], "the tiny pane resolves").placement
  Assert.equal(placement.pixelMode, "fit", "the tiny host publishes an explicit fractional fit")
  Assert.isTrue(placement.scale < 1, "the tiny host fits below 1x")
  Assert.deepEqual(
    placement.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "the tiny host hides no source pixel"
  )
  local view = snapshot("command")
  local run = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 216, y = 174 }, view, plan)
  Assert.notNil(run, "the tiny Run cell stays reachable through the fractional placement")
  Assert.equal(run.control.id, "run", "the tiny host keeps the Run identity")
end

-- A fractional-fit native-like host publishes the uncropped fit instead of
-- the integer pane: the same logical boxes resolve while the placement
-- carries the explicit fit marker with no cropped source pixel.
function T.fit_native_like_publishes_an_uncropped_fractional_fit()
  require(COMPACT_MODULE)
  local measured = {
    width = 640,
    height = 480,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 640, height = 480 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1.25,
    signature = "compact-plan-test:fit",
    menuScaleMode = "fit",
  }
  local plan = resolve(measured, snapshot("command"))
  local content = assert(plan.content, "the fit plan carries its content")
  Assert.isTrue(content.compact == true, "the fit plan is the compact composition")
  assertRect(
    content.commands.content,
    { x = 120, y = 144, width = 128, height = 40 },
    "the fit host keeps the identical logical command box"
  )
  local placement = assert(plan.panes[1], "the fit pane resolves").placement
  Assert.equal(placement.pixelMode, "fit", "the fit pane carries the explicit marker")
  Assert.near(placement.scale, 640 / 256, 1e-9, "the fit pane spends the full assigned width")
  Assert.near(placement.pixelScale, 640 / 256 * 1.25, 1e-9, "host scale times ratio is physical")
  Assert.deepEqual(
    placement.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "the fit pane hides no source pixel"
  )
  local crop = placement.crop or { left = 0, right = 0, top = 0, bottom = 0 }
  Assert.deepEqual(crop, { left = 0, right = 0, top = 0, bottom = 0 }, "the fit pane crops nothing")
end

-- Dock drawing establishes the shared window background, draws text,
-- then borders both content boxes with the one selected frame; fills
-- use the shared background, never black or hard-coded white.
function T.dock_draw_uses_shared_background_and_shared_frame()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:draw"), snapshot("command"))
  local graphics = FakeGraphics.new({})
  local order = {}
  local windows = recordingWindows(order)
  local resources = {
    graphics = graphics,
    text = recordingText(order),
    windows = windows,
    assets = {
      drawable = function(_, key)
        return fakeImage(key)
      end,
      renderPictures = drainPictures(graphics),
    },
    frameKey = "compact-plan-test-frame",
    sceneImageKey = "scene:test",
  }
  ApplicationPresentation.draw(graphics, resources, snapshot("command"), plan)
  Assert.equal(#windows.frames, 2, "both dock panels take a shared application border")
  Assert.equal(windows.frames[1].index, windows.frames[2].index, "both panels share the one selected frame")
  local fills = 0
  for _, rectangle in ipairs(graphics.rectangles) do
    if rectangle.y >= 136 then
      fills = fills + 1
      Assert.deepEqual(rectangle.color, windows.background, "dock fills use the shared window background")
      Assert.isTrue(
        rectangle.color[1] ~= 0 or rectangle.color[2] ~= 0 or rectangle.color[3] ~= 0,
        "dock fills are never black"
      )
    end
  end
  Assert.isTrue(fills >= 2, "both dock panels establish their background fills")
end

-- The compact command dock paints the contest held facts through the
-- same prepared view facts as the detail overlay: the retained icon
-- draw, the gender and level texts, and the remaining-balls text ride
-- the prompt box's reserved second line. A contest launch with no held
-- catch paints only the counter row.
function T.contest_command_dock_draws_held_facts_and_ball_counter()
  require(COMPACT_MODULE)
  local function drawContestDock(overrides)
    local view = snapshot("command", overrides)
    local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:contest-dock"), view)
    local graphics = FakeGraphics.new({})
    local order = {}
    local text = recordingText(order)
    local iconKeys = {}
    local resources = {
      graphics = graphics,
      text = text,
      windows = recordingWindows(order),
      assets = {
        drawable = function(_, key)
          if tostring(key):match("^battle:icon:") then
            iconKeys[#iconKeys + 1] = key
            return {
              draw = function(_, _graphics, _x, _y) end,
            }
          end
          return fakeImage(key)
        end,
        renderPictures = drainPictures(graphics),
      },
      frameKey = "compact-plan-test-frame",
      sceneImageKey = "scene:test",
    }
    ApplicationPresentation.draw(graphics, resources, view, plan)
    return text.draws, iconKeys
  end
  local heldView = {
    battleKind = "bug-contest",
    contestHeld = { species = "TOTODILE", form = 0, gender = "female", level = 7, iconKey = "TOTODILE/f0" },
    contestGenderText = "FEMALE",
    contestLevelText = "Lv7",
    contestRemainingText = "9 left",
  }
  local draws, iconKeys = drawContestDock(heldView)
  local census = {}
  for _, entry in ipairs(draws) do
    census[tostring(entry.content)] = (census[tostring(entry.content)] or 0) + 1
  end
  Assert.equal(census["FEMALE"], 1, "the compact contest dock prints the held gender text")
  Assert.equal(census["Lv7"], 1, "the compact contest dock prints the held level text")
  Assert.equal(census["9 left"], 1, "the compact contest dock prints the remaining-balls text")
  Assert.equal(#iconKeys, 1, "the compact contest dock draws the held icon once")
  Assert.equal(iconKeys[1], "battle:icon:TOTODILE/f0:frame:1", "the compact contest dock draws the held icon key")

  local emptyView = {
    battleKind = "bug-contest",
    contestHeld = nil,
    contestRemainingText = "20 left",
  }
  local emptyDraws, emptyIconKeys = drawContestDock(emptyView)
  local emptyCensus = {}
  for _, entry in ipairs(emptyDraws) do
    emptyCensus[tostring(entry.content)] = (emptyCensus[tostring(entry.content)] or 0) + 1
  end
  Assert.equal(emptyCensus["20 left"], 1, "the compact contest dock prints the counter with no held catch")
  Assert.equal(#emptyIconKeys, 0, "the compact contest dock draws no held icon with no held catch")
end

-- Child title and footer wording stay identical across the two
-- presentations: the same detached child view draws the same title,
-- guidance caption, and occupied-roster fraction through the compact
-- fullscreen modal and the paired lower-pane modal. Bag, target, forced
-- and voluntary party selection, move learning, and a party selection
-- with no admitted rows cover every title and footer branch; learning
-- carries no footer caption or fraction on either presentation, and
-- only battlefield health fractions may accompany a missing occupancy.
---@param count integer row count under test driving
---@param occupied integer leading occupied rows under test driving
---@return table detached roster rows under test driving
local function footerRosterRows(count, occupied)
  local rows = {}
  for index = 1, count do
    rows[index] = {
      id = "slot:" .. index,
      label = "ALLY" .. index,
      sub = "Lv5",
      detail = "HP 10",
      occupied = index <= occupied,
      enabled = true,
    }
  end
  return rows
end

---@param plan table resolved plan under test drawing
---@param view table internal semantic snapshot under test drawing
---@return table[] drawn text entries for one plan draw
local function planDrawText(plan, view)
  local graphics = FakeGraphics.new({})
  local order = {}
  local text = recordingText(order)
  ApplicationPresentation.draw(graphics, {
    graphics = graphics,
    text = text,
    windows = recordingWindows(order),
    assets = {
      drawable = function(_, key)
        return fakeImage(key)
      end,
      renderPictures = drainPictures(graphics),
    },
    frameKey = "compact-plan-test-frame",
    sceneImageKey = "scene:test",
  }, view, plan)
  return text.draws
end

---@param draws table[] drawn text entries under census
---@return table<string, integer> drawn text census keyed by content
local function censusOf(draws)
  local census = {}
  for _, entry in ipairs(draws) do
    local content = tostring(entry.content)
    census[content] = (census[content] or 0) + 1
  end
  return census
end

---@param plan table resolved plan under test drawing
---@param view table internal semantic snapshot under test drawing
---@return table<string, integer> drawn text census keyed by content
local function childDrawCensus(plan, view)
  return censusOf(planDrawText(plan, view))
end

---@param view table internal semantic snapshot under test driving
---@param signature string stable measurement identity under test driving
---@return table resolved paired plan
local function resolvePairedChild(view, signature)
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  return session:resolve({
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = signature,
  }, view)
end

function T.child_footer_wording_matches_across_compact_and_paired_draws()
  local cases = {
    {
      name = "bag",
      child = {
        kind = "bag",
        cancellable = true,
        currentPocket = "MEDICINE",
        page = { current = 1, count = 2 },
        stock = 5,
        focusId = "item:1",
        rows = {
          { id = "item:1", label = "POTION", sub = "x5", detail = "CURES", enabled = true },
          { id = "item:2", label = "BALL", sub = "x5", detail = "CATCH", enabled = true },
        },
      },
      caption = "Select an item.",
      occupancy = nil,
      title = "BAG: MEDICINE 1/2",
    },
    {
      name = "target",
      child = { kind = "target", stagedItem = "POTION", focusId = "slot:1", rows = footerRosterRows(3, 2) },
      -- Target children paint through the native renderer alone: no
      -- invented title, guidance, or occupancy rides either modal.
      caption = nil,
      occupancy = nil,
      title = nil,
    },
    {
      name = "forced-party",
      child = { kind = "party", focusId = "slot:1", rows = footerRosterRows(3, 2) },
      caption = nil,
      occupancy = nil,
      title = nil,
    },
    {
      name = "voluntary-party",
      child = { kind = "party", cancellable = true, focusId = "slot:1", rows = footerRosterRows(3, 2) },
      caption = nil,
      occupancy = nil,
      title = nil,
    },
    {
      -- Retail learn/forget pages paint through the wrapper pages
      -- alone: no invented title, guidance, or occupancy rides either
      -- modal.
      name = "learn",
      child = {
        kind = "learn",
        partyPage = "learn_move",
        focusId = "learn:0",
        incomingMove = "EMBER",
      },
      caption = nil,
      occupancy = nil,
      title = nil,
    },
    {
      name = "move",
      child = {
        kind = "move",
        cancellable = true,
        holderName = "LEAD",
        focusId = "move:0",
        rows = {
          { id = "move:0", label = "Tackle", sub = "PP 5/35", detail = "", enabled = true },
          { id = "move:1", label = "Growl", sub = "PP 40/40", detail = "", enabled = true },
        },
      },
      caption = "Restore which move?",
      occupancy = nil,
      title = "LEAD",
    },
    {
      name = "missing-rows-party",
      child = { kind = "party" },
      caption = nil,
      occupancy = nil,
      title = nil,
    },
  }
  local captions = {
    "Select an item.",
    "Restore which move?",
  }
  for _, case in ipairs(cases) do
    local tag = " (" .. case.name .. ")"
    local view = snapshot("child", { childView = case.child })
    local paired = resolvePairedChild(view, "compact-plan-test:child-" .. case.name)
    Assert.equal(#paired.panes, 2, "the paired child keeps both native panes" .. tag)
    Assert.isTrue(paired.content.compact ~= true, "the paired child is not the compact composition" .. tag)
    local compact = resolve(singleMeasurement(256, 192, "compact-plan-test:child-" .. case.name), view)
    local compactInk = childDrawCensus(compact, view)
    local pairedInk = childDrawCensus(paired, view)
    local battlefield = {}
    for _, battler in ipairs(view.battlers) do
      if type(battler.hp) == "number" and type(battler.maxHp) == "number" then
        battlefield[tostring(battler.hp) .. "/" .. tostring(battler.maxHp)] = true
      end
    end
    if case.title ~= nil then
      Assert.isTrue(compactInk[case.title] ~= nil, "the compact modal titles its child" .. tag)
      if case.name == "bag" then
        -- Retail paired bag carries no modal chrome: the page art
        -- and its windows own every title, so the paired modal
        -- paints no BAG header while compact keeps its adaptation.
        Assert.isNil(pairedInk[case.title], "the paired bag paints no modal title" .. tag)
      else
        Assert.isTrue(pairedInk[case.title] ~= nil, "the paired modal titles its child identically" .. tag)
      end
    end
    if case.caption ~= nil then
      Assert.isTrue(compactInk[case.caption] ~= nil, "the compact modal guides its child" .. tag)
      if case.name == "bag" then
        Assert.isNil(pairedInk[case.caption], "the paired bag paints no footer guidance" .. tag)
      else
        Assert.isTrue(pairedInk[case.caption] ~= nil, "the paired modal guides its child identically" .. tag)
      end
    else
      for _, wording in ipairs(captions) do
        Assert.isNil(compactInk[wording], "the compact modal carries no footer guidance" .. tag)
        Assert.isNil(pairedInk[wording], "the paired modal carries no footer guidance" .. tag)
      end
    end
    if case.occupancy ~= nil then
      Assert.isTrue(compactInk[case.occupancy] ~= nil, "the compact modal counts its roster" .. tag)
      Assert.isTrue(pairedInk[case.occupancy] ~= nil, "the paired modal counts its roster identically" .. tag)
    end
    for _, ink in ipairs({ compactInk, pairedInk }) do
      for content, _ in pairs(ink) do
        if content:match("^%d+/%d+$") ~= nil and content ~= case.occupancy then
          Assert.isTrue(
            battlefield[content] == true,
            "only battlefield health accompanies a child without occupancy: " .. content .. tag
          )
        end
      end
    end
  end
end

-- The held Shift and use-next offers adapt the source two-option menu to
-- one compact dock: a two-line question over the two staged answers with
-- the cursor on the selected row, and each row claims its tap under the
-- offer's own scope.
function T.two_option_dock_adapts_the_source_answers_to_one_surface()
  require(COMPACT_MODULE)
  for _, case in ipairs({
    {
      mode = "shift",
      route = "menu/switch-or-keep",
      question = "LEAD is about to switch out.",
      top = "Switch Pokémon",
      bottom = "Keep battling",
    },
    {
      mode = "use-next",
      route = "menu/switch-or-flee",
      question = "Use next Pokémon?",
      top = "Use next Pokémon",
      bottom = "Flee",
    },
  }) do
    local tag = " (" .. case.mode .. ")"
    local view = snapshot(case.mode, {
      message = case.question,
      selection = "yes",
      twoOption = { route = case.route, top = case.top, bottom = case.bottom },
    })
    local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:two-option-" .. case.mode), view)
    local content = assert(plan.content, "the compact plan carries its content" .. tag)
    Assert.equal(content.layout, "two-option", "the offer draws the source two-option menu" .. tag)
    local dock = assert(content.twoOption, "the held offer carries its two-option dock" .. tag)
    Assert.equal(#dock.rows, 2, "the dock adapts both source answers" .. tag)
    local top, bottom = dock.rows[1], dock.rows[2]
    Assert.equal(top.id, "confirm", "the first row answers the top source option" .. tag)
    Assert.equal(bottom.id, "back", "the second row answers the bottom source option" .. tag)
    Assert.isTrue(bottom.y >= top.y + top.height, "the answers stack without overlapping" .. tag)
    Assert.isTrue(
      bottom.y + bottom.height <= dock.outer.y + dock.outer.height,
      "both answer rows stay inside the dock" .. tag
    )
    Assert.isTrue(dock.content.y + 32 <= top.y, "the question keeps its two lines above the answers" .. tag)
    for _, row in ipairs({ top, bottom }) do
      local press =
        plan.mapInput({ type = "pointer_down", pointerId = "tap:" .. row.id, x = row.x + 8, y = row.y + 8 }, view, plan)
      Assert.notNil(press, "the " .. row.id .. " row claims its tap" .. tag)
      Assert.equal(press.control.id, row.id, "the tap names its own answer cell" .. tag)
      Assert.equal(press.control.scope, case.mode, "the tap answers under the offer's own scope" .. tag)
    end
    Assert.isNil(
      plan.mapInput({ type = "pointer_down", pointerId = "tap:question", x = 128, y = top.y - 2 }, view, plan),
      "the question above the answers claims nothing" .. tag
    )
    local draws = planDrawText(plan, view)
    local ink = censusOf(draws)
    Assert.equal(ink[case.question], 1, "the dock paints the staged question" .. tag)
    Assert.equal(ink[case.top], 1, "the top answer paints its staged wording" .. tag)
    Assert.equal(ink[case.bottom], 1, "the bottom answer paints its staged wording" .. tag)
    local cursors = 0
    for _, entry in ipairs(draws) do
      if entry.x == dock.content.x and entry.y == top.y + 2 then
        cursors = cursors + 1
      end
    end
    Assert.equal(cursors, 1, "the cursor rests on the selected answer" .. tag)
  end
end

-- Staged question wording keeps its explicit line breaks through the
-- compact dock: a source page break between the send-in notice and the
-- switch question paints on two lines instead of reflowing into one
-- glued line that overflows the question area.
function T.two_option_dock_keeps_explicit_question_line_breaks()
  require(COMPACT_MODULE)
  local view = snapshot("shift", {
    message = "SEND IN LINE\nSWITCH LINE",
    selection = "yes",
    twoOption = { route = "menu/switch-or-keep", top = "Switch", bottom = "Keep" },
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:two-option-breaks"), view)
  local ink = censusOf(planDrawText(plan, view))
  Assert.equal(ink["SEND IN LINE"], 1, "the dock paints the first staged question line")
  Assert.equal(ink["SWITCH LINE"], 1, "the dock paints the second staged question line")
end

-- No dock names the acting battler: the retail fight menu carries no
-- actor-name label on the input screen (battle_input.c
-- BattleInput_CreateMainMenuObject creates only the command/move/
-- target texts), so multi-actor decisions name nobody there at any
-- actor count; the top-screen prompt owns the acting name.
function T.multi_actor_docks_name_no_acting_battler()
  local origins = {
    command = { x = 12, y = 146 },
    moves = { x = 16, y = 112 },
    target = { x = 20, y = 112 },
  }
  for mode, origin in pairs(origins) do
    for _, total in ipairs({ 1, 2 }) do
      local view = snapshot(mode, { actor = { combatant = 1, index = 1, total = total } })
      local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:acting-" .. mode .. total), view)
      local graphics = FakeGraphics.new({})
      local order = {}
      local text = recordingText(order)
      ApplicationPresentation.draw(graphics, {
        graphics = graphics,
        text = text,
        windows = recordingWindows(order),
        assets = {
          drawable = function(_, key)
            return fakeImage(key)
          end,
          renderPictures = drainPictures(graphics),
        },
        frameKey = "compact-plan-test-frame",
        sceneImageKey = "scene:test",
      }, view, plan)
      local named = false
      for _, entry in ipairs(text.draws) do
        if entry.content == "LEAD" and entry.x == origin.x and entry.y == origin.y then
          named = true
        end
      end
      local tag = " (" .. mode .. ", " .. total .. " actors)"
      Assert.isFalse(named, "no dock names the acting battler" .. tag)
    end
  end
end

-- One battlefield transform fits the native lattice inside the scene
-- rectangle: every world picture, particle, background and managed
-- sprite shares it, so no per-battler anchor may move art on its own.
function T.compact_plan_carries_one_battlefield_transform()
  require(COMPACT_MODULE)
  local plan = resolve(singleMeasurement(256, 192, "compact-plan-test:transform"), snapshot("command"))
  local content = assert(plan.content, "the compact plan carries its content")
  local scene = assert(content.scene, "the compact plan carries its scene rectangle")
  local transform = assert(content.worldTransform, "the compact plan carries one battlefield transform")
  local scale = math.min(scene.width / 256, scene.height / 192)
  Assert.equal(transform.scale, scale, "the transform fits the native lattice uniformly")
  Assert.equal(transform.offsetX, scene.x + (scene.width - 256 * scale) / 2, "the fitted lattice centers horizontally")
  Assert.equal(transform.offsetY, scene.y + (scene.height - 192 * scale) / 2, "the fitted lattice centers vertically")
  Assert.isNil(content.spriteCenters, "no per-battler anchor survives beside the shared transform")
end

return { tests = T }
