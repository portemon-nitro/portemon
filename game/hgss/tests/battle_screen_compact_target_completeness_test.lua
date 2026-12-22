-- Compact target dock completeness: every enabled manually selectable
-- candidate resolves to exactly one pointer row in semantic order, the dock
-- grows upward while the two-row geometry stays fixed, Back stays reachable,
-- and the same plan feeds both drawing and hit testing. Fixtures are
-- synthetic; the real theme insets and the real compact resolver carry the
-- geometry.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local BattleScreenInterface = require("game.hgss.src.battle.BattleScreenInterface")
local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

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

---@param id string stable control identity under test driving
---@param position integer native slot under test driving
---@param enabled boolean admission under test driving
---@param name string displayed label under test driving
---@return table synthetic admitted candidate under test driving
local function candidate(id, position, enabled, name)
  return {
    id = id,
    position = position,
    combatant = position,
    enabled = enabled,
    name = name,
    level = 8,
    gender = "male",
    iconKey = "mon:eevee",
    iconFrameIndex = 1,
    side = position <= 2 and 1 or 2,
    sideType = position,
  }
end

---@param mode string controller mode under test driving
---@param candidates table? admitted candidates under test driving
---@return table internal semantic snapshot for resolvers and renderers
local function snapshot(mode, candidates)
  local manifest = BattlePresentationManifestFixture.manifest()
  local view = {
    mode = mode,
    battleKind = "double",
    selection = "target:0",
    armed = nil,
    requestId = 7,
    message = "What will EEVEE do?",
    messageId = 1,
    battlers = {
      { combatant = 1, side = 1, hp = 20, maxHp = 20, visible = true, name = "EEVEE", level = 8, shakeDx = 0 },
      { combatant = 2, side = 1, hp = 20, maxHp = 20, visible = true, name = "EEVEE", level = 8, shakeDx = 0 },
      { combatant = 3, side = 2, hp = 20, maxHp = 20, visible = true, name = "EEVEE", level = 8, shakeDx = 0 },
      { combatant = 4, side = 2, hp = 20, maxHp = 20, visible = true, name = "EEVEE", level = 8, shakeDx = 0 },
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
      { slot = 2, enabled = false, reason = "empty" },
      { slot = 3, enabled = false, reason = "empty" },
    },
    ownBalls = { 1, 0, 0, 0, 0, 0 },
    foeBalls = { 1, 1, 0, 0, 0, 0 },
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
  if mode == "target" then
    view.selection = candidates ~= nil and candidates[1] ~= nil and candidates[1].id or "cancel"
    view.targetCandidates = candidates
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

---@param content table canonical compact plan content under test driving
---@param id string expected stable control identity
---@return table the row carrying the identity
local function rowById(content, id)
  for _, row in ipairs(content.targetRows) do
    if row.id == id then
      return row
    end
  end
  error("the dock is missing its row " .. id, 2)
end

-- Two enabled rows keep the long-standing dock: the outer box, the first
-- row origin, 16px rows at X12 W232, and Back directly after the last row.
function T.two_rows_keep_the_stable_dock_geometry()
  require(COMPACT_MODULE)
  local plan = resolve(
    singleMeasurement(256, 192, "compact-target-test:two-rows"),
    snapshot("target", { candidate("target:2", 2, true, "BRAVO"), candidate("target:3", 3, true, "FOEONE") })
  )
  local content = assert(plan.content, "the target plan carries its content")
  Assert.equal(content.dock.x, 0, "the two-row dock keeps its left edge")
  Assert.equal(content.dock.y, 120, "the two-row dock keeps its top edge")
  Assert.equal(content.dock.width, 256, "the two-row dock keeps its width")
  Assert.equal(content.dock.height, 72, "the two-row dock keeps its height")
  Assert.equal(#content.targetRows, 3, "two enabled rows plus Back resolve")
  local first = rowById(content, "target:2")
  Assert.equal(first.x, 12, "rows keep their column")
  Assert.equal(first.y, 130, "rows start at the first line")
  Assert.equal(first.width, 232, "rows keep their width")
  Assert.equal(first.height, 16, "rows stay one line high")
  local second = rowById(content, "target:3")
  Assert.equal(second.y, 146, "the second row follows the first by one line")
  local back = rowById(content, "cancel")
  Assert.equal(back.y, 162, "Back follows the last row")
  Assert.equal(back.height, 16, "Back stays one line high")
  Assert.isTrue(back.y + back.height <= 192, "Back stays inside the visible surface")
end

-- Three enabled rows extend the dock upward by exactly one row: the outer
-- box grows 16px, rows shift up one line, and Back still lands on Y162.
function T.three_rows_extend_the_dock_upward_one_row()
  require(COMPACT_MODULE)
  local plan = resolve(
    singleMeasurement(256, 192, "compact-target-test:three-rows"),
    snapshot("target", {
      candidate("target:2", 2, true, "BRAVO"),
      candidate("target:3", 3, true, "FOEONE"),
      candidate("target:0", 4, true, "FOETWO"),
    })
  )
  local content = assert(plan.content, "the target plan carries its content")
  Assert.equal(content.dock.x, 0, "the grown dock keeps its left edge")
  Assert.equal(content.dock.y, 104, "the dock extends upward one row")
  Assert.equal(content.dock.width, 256, "the grown dock keeps its width")
  Assert.equal(content.dock.height, 88, "the grown dock keeps the two-row body plus one row")
  Assert.equal(#content.targetRows, 4, "three enabled rows plus Back resolve")
  Assert.equal(rowById(content, "target:2").y, 114, "the first of three rows starts one line higher")
  Assert.equal(rowById(content, "target:3").y, 130, "the second of three rows follows by one line")
  Assert.equal(rowById(content, "target:0").y, 146, "the third enabled row is exposed, not truncated")
  local back = rowById(content, "cancel")
  Assert.equal(back.y, 162, "Back follows the third row on its established line")
  Assert.isTrue(content.dock.y + content.dock.height <= 192, "the grown dock stays inside the surface")
end

-- Four enabled rows extend the dock upward by two rows without leaving the
-- 192-line surface.
function T.four_rows_extend_the_dock_upward_two_rows()
  require(COMPACT_MODULE)
  local plan = resolve(
    singleMeasurement(256, 192, "compact-target-test:four-rows"),
    snapshot("target", {
      candidate("target:1", 1, true, "ALPHA"),
      candidate("target:2", 2, true, "BRAVO"),
      candidate("target:3", 3, true, "FOEONE"),
      candidate("target:0", 4, true, "FOETWO"),
    })
  )
  local content = assert(plan.content, "the target plan carries its content")
  Assert.equal(content.dock.y, 88, "the dock extends upward two rows")
  Assert.equal(content.dock.height, 104, "the grown dock keeps the two-row body plus two rows")
  Assert.equal(#content.targetRows, 5, "four enabled rows plus Back resolve")
  Assert.equal(rowById(content, "target:1").y, 98, "the first of four rows starts two lines higher")
  Assert.equal(rowById(content, "target:2").y, 114, "rows keep their 16px pitch")
  Assert.equal(rowById(content, "target:3").y, 130, "rows keep their 16px pitch")
  Assert.equal(rowById(content, "target:0").y, 146, "the fourth enabled row is exposed, not truncated")
  local back = rowById(content, "cancel")
  Assert.equal(back.y, 162, "Back follows the fourth row on its established line")
  Assert.isTrue(content.dock.y >= 0, "the grown dock never leaves the top edge")
  Assert.isTrue(back.y + back.height <= 192, "Back stays inside the surface with four rows")
end

-- Zero or one enabled rows keep Back reachable through the shared cancel
-- identity; rows never invent targets the snapshot did not admit.
function T.fewer_rows_keep_back_reachable()
  require(COMPACT_MODULE)
  local empty = resolve(singleMeasurement(256, 192, "compact-target-test:empty"), snapshot("target", {}))
  local emptyContent = assert(empty.content, "the empty plan carries its content")
  Assert.equal(#emptyContent.targetRows, 1, "no candidates leave only Back")
  Assert.equal(emptyContent.targetRows[1].id, "cancel", "the lone row carries the shared cancel identity")
  local solo = resolve(
    singleMeasurement(256, 192, "compact-target-test:solo"),
    snapshot("target", { candidate("target:3", 3, true, "FOEONE") })
  )
  local soloContent = assert(solo.content, "the solo plan carries its content")
  Assert.equal(#soloContent.targetRows, 2, "one candidate plus Back resolve")
  Assert.equal(soloContent.targetRows[2].id, "cancel", "Back follows the single row")
  local soloView = snapshot("target", { candidate("target:3", 3, true, "FOEONE") })
  for _, row in ipairs(soloContent.targetRows) do
    local mapped = solo.mapInput(
      { type = "pointer_down", pointerId = "touch:0", x = row.x + math.floor(row.width / 2), y = row.y + 8 },
      soloView,
      solo
    )
    Assert.notNil(mapped, "each exposed row claims its own control")
    Assert.equal(mapped.control.id, row.id, "pointer regions derive from the same rows as the drawing")
  end
end

-- Disabled candidates between enabled ones never gain rows: the dock shows
-- the enabled subset in semantic order with stable control identities.
function T.disabled_candidates_never_gain_pointer_rows()
  require(COMPACT_MODULE)
  local view = snapshot("target", {
    candidate("target:2", 2, true, "BRAVO"),
    candidate("target:3", 3, false, "FOEONE"),
    candidate("target:0", 4, true, "FOETWO"),
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-target-test:disabled"), view)
  local content = assert(plan.content, "the target plan carries its content")
  for _, row in ipairs(content.targetRows) do
    Assert.isTrue(
      row.id == "target:2" or row.id == "target:0" or row.id == "cancel",
      "only enabled candidates and Back resolve, got " .. tostring(row.id)
    )
  end
  Assert.equal(rowById(content, "target:2").y, 130, "enabled rows keep semantic order after filtering")
  Assert.equal(rowById(content, "target:0").y, 146, "enabled rows keep semantic order after filtering")
  local tapped = plan.mapInput(
    { type = "pointer_down", pointerId = "touch:0", x = 128, y = 170 },
    view,
    plan
  )
  Assert.notNil(tapped, "Back still claims its row with a disabled candidate interleaved")
  Assert.equal(tapped.control.id, "cancel", "the trailing row keeps the cancel identity")
end

-- Identical labels on different battlers stay distinguishable: every row
-- carries side/slot identity from the snapshot position, never the filtered
-- row index.
function T.identical_labels_stay_distinguishable_by_slot_identity()
  require(COMPACT_MODULE)
  local view = snapshot("target", {
    candidate("target:1", 1, true, "EEVEE"),
    candidate("target:2", 2, true, "EEVEE"),
    candidate("target:3", 3, true, "EEVEE"),
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-target-test:same-label"), view)
  local content = assert(plan.content, "the target plan carries its content")
  Assert.equal(#content.targetRows, 4, "three same-label rows plus Back resolve")
  local seen = {}
  for _, row in ipairs(content.targetRows) do
    if row.id ~= "cancel" then
      local marker = row.sideType or row.side or row.position or row.slot
      Assert.notNil(marker, "row " .. tostring(row.id) .. " carries its snapshot slot identity")
      Assert.isNil(seen[marker], "slot identities distinguish identical labels, got " .. tostring(marker))
      seen[marker] = row.id
    end
  end
  local expectedTags = { ["target:1"] = "A1", ["target:2"] = "A2", ["target:3"] = "F1" }
  for _, row in ipairs(content.targetRows) do
    if row.id ~= "cancel" then
      Assert.equal(
        row.tag,
        expectedTags[row.id],
        "row " .. tostring(row.id) .. " draws its stable side/slot tag"
      )
    end
  end
end

-- Rows preserve the snapshot's semantic order, stable control identity, and
-- display metadata; nothing is re-sorted or substituted by dock position.
function T.rows_preserve_semantic_order_and_display_metadata()
  require(COMPACT_MODULE)
  local view = snapshot("target", {
    candidate("target:0", 4, true, "FOETWO"),
    candidate("target:2", 2, true, "BRAVO"),
    candidate("target:3", 3, true, "FOEONE"),
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-target-test:metadata"), view)
  local content = assert(plan.content, "the target plan carries its content")
  local ids = {}
  for _, row in ipairs(content.targetRows) do
    ids[#ids + 1] = row.id
  end
  Assert.deepEqual(
    ids,
    { "target:0", "target:2", "target:3", "cancel" },
    "rows follow the admitted candidate order with Back last"
  )
  local first = content.targetRows[1]
  Assert.equal(first.name, "FOETWO", "rows keep their snapshot name")
  Assert.equal(first.level, 8, "rows keep their snapshot level")
  Assert.equal(first.gender, "male", "rows keep their snapshot gender")
  Assert.equal(first.iconKey, "mon:eevee", "rows keep their snapshot icon key")
  Assert.equal(first.iconFrameIndex, 1, "rows keep their snapshot icon frame")
end

-- Every exposed row, including the third and fourth, maps its own control
-- through the same plan the drawing consumes: no hidden third row and no
-- stale Back overlap.
function T.exposed_rows_share_one_hit_plan_with_the_drawing()
  require(COMPACT_MODULE)
  local view = snapshot("target", {
    candidate("target:1", 1, true, "ALPHA"),
    candidate("target:2", 2, true, "BRAVO"),
    candidate("target:3", 3, true, "FOEONE"),
  })
  local plan = resolve(singleMeasurement(256, 192, "compact-target-test:hit-parity"), view)
  local content = assert(plan.content, "the target plan carries its content")
  Assert.equal(#content.targetRows, 4, "three enabled rows plus Back resolve for hit parity")
  for _, row in ipairs(content.targetRows) do
    local mapped = plan.mapInput(
      { type = "pointer_down", pointerId = "touch:0", x = row.x + math.floor(row.width / 2), y = row.y + 8 },
      view,
      plan
    )
    Assert.notNil(mapped, "row " .. tostring(row.id) .. " claims its own control")
    Assert.equal(mapped.control.id, row.id, "hit regions derive from the same rows as the drawing")
    Assert.equal(mapped.control.scope, "target", "target rows keep their scope")
  end
  local rows = {}
  for _, row in ipairs(content.targetRows) do
    rows[#rows + 1] = row
  end
  for index = 1, #rows do
    for other = index + 1, #rows do
      local above = rows[index].y + rows[index].height <= rows[other].y
      local below = rows[other].y + rows[other].height <= rows[index].y
      Assert.isTrue(above or below, "rows never overlap so taps name exactly one control")
    end
  end
end

return { tests = T }
