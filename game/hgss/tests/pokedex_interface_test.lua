-- Shared draw/input placement for the field Pokedex: the complete browser
-- layout family and the registration layout over the same plan mechanics.
-- Interface definitions are immutable; assertions resolve real plans at
-- each supported size and map pointer geometry back to the finite browser
-- commands. No game state, renderer, GPU, ROM, or worker is touched.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local INTERFACE_MODULE = "game.hgss.src.pokedex.PokedexInterface"

local T = {}

---@param behavior string missing interface behavior under test
---@return table the loaded shared interface owner
local function requirePresent(behavior)
  local ok, loaded = pcall(require, INTERFACE_MODULE)
  Assert.isTrue(ok, "missing shared draw/input interface owner: " .. behavior .. " (" .. INTERFACE_MODULE .. ")")
  assert(loaded ~= nil, "the shared interface module loads")
  return loaded --[[@as table]]
end

---@param class string layout class under test
---@return table<string, unknown> measured display facts for the class
local function measurementFor(class)
  if class == "dual" then
    return {
      width = 512,
      height = 384,
      topology = ScreenTopology.dualDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 256, height = 192 },
        touch = true,
        role = "world",
      }, {
        id = "lower",
        rect = { x = 0, y = 192, width = 256, height = 192 },
        touch = true,
        role = "auxiliary",
      }),
      pixelRatio = 1,
      signature = "pokedex-interface-test:dual",
    }
  end
  local width, height = 256, 192
  if class == "wide" then
    width, height = 512, 192
  elseif class == "tall" then
    width, height = 256, 384
  end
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
    signature = "pokedex-interface-test:" .. class,
  }
end

---@return table minimal browser view the plans can place
local function stubView()
  return {
    key = "view-generation",
    mode = "johto",
    nationalUnlocked = true,
    page = "grid",
    selection = { species = "CHIKORITA" },
    counts = { seen = 2, caught = 2 },
  }
end

---@param plan table<string, unknown> resolved application plan
---@param paneId string browser pane identity
---@return table pane origin, number pane scale
local function paneOrigin(plan, paneId)
  for _, pane in ipairs(plan.panes or {}) do
    if type(pane) == "table" and pane.id == paneId then
      local placement = assert(pane.placement, "browser panes carry their placement")
      local origin = placement.origin or placement.frame
      return origin, placement.scale or 1
    end
  end
  error("the resolved plan carries no " .. paneId .. " pane", 0)
end

-- Builds one host-space pointer edge over a pane-local point: the
-- production session owns the host-to-local conversion, so the test
-- only adds the pane origin exactly like the host does.
---@param plan table<string, unknown> resolved application plan
---@param paneId string browser pane identity
---@param eventType string pointer edge type
---@param lx number pane-local x
---@param ly number pane-local y
---@param pointerId number|string stable pointer identity
---@return table host-space pointer event
local function hostTap(plan, paneId, eventType, lx, ly, pointerId)
  local origin, scale = paneOrigin(plan, paneId)
  return {
    type = eventType,
    x = origin.x + lx * scale,
    y = origin.y + ly * scale,
    pointerId = pointerId or 1,
  }
end

---@param view table<string, unknown> detached browser projection
---@return table<string, unknown> production-shaped session view with the private compact record
local function sessionView(view)
  local merged = { compact = { inspect = false, size = "weight" } }
  if type(view) == "table" then
    for key, value in pairs(view) do
      merged[key] = value
    end
    if type(merged.compact) ~= "table" then
      merged.compact = { inspect = false, size = "weight" }
    end
  end
  return merged
end

---@param view table<string, unknown> detached projection selecting the page
---@param page string page to project
---@return table<string, unknown> view on the requested page
local function viewOn(view, page)
  local moved = {}
  for key, value in pairs(view) do
    moved[key] = value
  end
  moved.page = page
  return moved
end

function T.browser_resolves_both_native_panes_in_every_paired_layout()
  local Interface = requirePresent("paired native pane placement")
  for _, class in ipairs({ "dual", "wide", "tall" }) do
    local set = Interface.browser()
    local session = ApplicationPresentation.new(set)
    local plan = session:resolve(measurementFor(class), sessionView(stubView()))
    Assert.notNil(plan, class .. " resolves a browser plan")
    local names = {}
    for _, pane in ipairs(plan.panes or {}) do
      names[#names + 1] = pane.id or pane.role
    end
    Assert.isTrue(#names >= 2, class .. " places both the information and controls panes")
  end
end

-- Underfilled single-display paired layouts publish the static outer frame
-- geometry every other field application draws; the physical dual pair and
-- a pair that exactly fills its display are exact fits and stay unframed.
function T.paired_layouts_publish_their_decoration_frames()
  local Interface = requirePresent("application frame geometry")
  local function measured(width, height, signature)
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
  local underfilled = {
    { class = "wide", facts = measured(1000, 600, "pokedex-interface-test:underfilled-wide") },
    { class = "tall", facts = measured(400, 700, "pokedex-interface-test:underfilled-tall") },
  }
  for _, entry in ipairs(underfilled) do
    local session = ApplicationPresentation.new(Interface.browser())
    local plan = session:resolve(entry.facts, sessionView(stubView()))
    Assert.isTrue(#(plan.frames or {}) >= 1, entry.class .. " publishes its decoration frames")
    for _, frame in ipairs(plan.frames) do
      Assert.notNil(frame.placement, entry.class .. " frames carry their placement")
      Assert.notNil(frame.contentBox, entry.class .. " frames carry their content box")
    end
  end
  for _, class in ipairs({ "dual", "compact" }) do
    local session = ApplicationPresentation.new(Interface.browser())
    local plan = session:resolve(measurementFor(class), sessionView(stubView()))
    Assert.equal(#(plan.frames or {}), 0, class .. " fits its display exactly and stays unframed")
  end
end

-- The native cover carries the three source footer cells and the mode
-- switch above them; every other press keeps the source swipe.
function T.native_cover_footer_and_switch_map_their_own_commands()
  local Interface = requirePresent("native cover buttons")
  local view = stubView()
  local function planOn(page, mode)
    local session = ApplicationPresentation.new(Interface.browser())
    local projected = viewOn(view, page)
    projected.mode = mode or projected.mode
    local plan = session:resolve(measurementFor("wide"), sessionView(projected))
    return session, plan, projected
  end
  local session, plan, projected = planOn("cover")
  local pointer = 200
  local function tap(lx, ly)
    pointer = pointer + 1
    local mapped = session:mapInput({ hostTap(plan, "controls", "pointer_down", lx, ly, pointer) }, projected)
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, pointer) }, projected)
    return mapped
  end
  local search = tap(31, 169)
  Assert.equal(#search, 1, "the cover search cell maps to exactly one command")
  Assert.equal(search[1].action, "search", "the cover search cell opens the search")
  local open = tap(127, 169)
  Assert.equal(#open, 1, "the cover open cell maps to exactly one command")
  Assert.equal(open[1].type, "confirm", "the cover open cell opens the highlighted entry")
  local quit = tap(223, 169)
  Assert.equal(#quit, 1, "the cover quit cell maps to exactly one command")
  Assert.equal(quit[1].type, "cancel", "the cover quit cell leaves the browser")
  local lockedView = viewOn(view, "cover")
  lockedView.nationalUnlocked = false
  local lockedSession = ApplicationPresentation.new(Interface.browser())
  local lockedPlan = lockedSession:resolve(measurementFor("wide"), sessionView(lockedView))
  local lockedPress =
    lockedSession:mapInput({ hostTap(lockedPlan, "controls", "pointer_down", 127, 128, 199) }, lockedView)
  Assert.equal(#lockedPress, 1, "the locked switch region maps to exactly one command")
  Assert.equal(lockedPress[1].type, "drag", "a locked dex treats the switch press as a cover swipe")
  local switch = tap(127, 128)
  Assert.equal(#switch, 1, "the mode switch maps to exactly one command")
  Assert.equal(switch[1].action, "mode", "the mode switch toggles the dex mode")
  Assert.equal(switch[1].value, "national", "a johto cover switches toward national mode")
  local nationalSession, nationalPlan, nationalView = planOn("cover", "national")
  local back =
    nationalSession:mapInput({ hostTap(nationalPlan, "controls", "pointer_down", 127, 128, 201) }, nationalView)
  Assert.equal(back[1].value, "johto", "a national cover switches back toward johto")
  local swipe = tap(20, 40)
  Assert.equal(#swipe, 1, "the cover body press starts the source swipe")
  Assert.equal(swipe[1].type, "drag", "the cover body press stays a drag")
  Assert.equal(swipe[1].phase, "begin", "the cover body press begins the drag")
end

function T.compact_layout_keeps_every_grid_cell_and_selection_reachable()
  local Interface = requirePresent("complete compact information reflow")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = stubView()
  local plan = session:resolve(measurementFor("compact"), sessionView(view))
  Assert.notNil(plan, "the single-display layout resolves a compact plan")
  local compact = plan.content.pokedexCompact
  Assert.notNil(compact, "the compact plan publishes its one shared geometry record")
  local grid = assert(compact.grid, "the compact record carries its icon grid")
  Assert.equal(grid.columns, 5, "the compact grid keeps five columns")
  Assert.equal(grid.rows, 3, "the compact grid keeps three rows")
  Assert.equal(#grid.iconRects, 15, "the compact grid stages all fifteen icons")
  local expectedX, expectedY = { 0, 34, 68, 102, 136 }, { 22, 65, 108 }
  for index = 1, 15 do
    local rect = grid.iconRects[index]
    Assert.notNil(rect, "compact icon " .. index .. " carries its rectangle")
    local column = (index - 1) % 5
    local row = math.floor((index - 1) / 5)
    Assert.equal(rect.x, expectedX[column + 1], "compact icon " .. index .. " keeps its column")
    Assert.equal(rect.y, expectedY[row + 1], "compact icon " .. index .. " keeps its row")
    Assert.equal(rect.width, 32, "compact icon " .. index .. " keeps its width")
    Assert.equal(rect.height, 32, "compact icon " .. index .. " keeps its height")
    local tapped = session:mapInput(
      { hostTap(plan, "information", "pointer_down", rect.x + 16, rect.y + 16, 100) },
      sessionView(view)
    )
    session:mapInput({ hostTap(plan, "information", "pointer_up", rect.x + 16, rect.y + 16, 100) }, sessionView(view))
    Assert.equal(#tapped, 1, "compact icon " .. index .. " maps to exactly one command")
    Assert.equal(tapped[1].type, "activate", "compact icon " .. index .. " activates")
    Assert.equal(tapped[1].action, "grid-slot", "compact icon " .. index .. " selects its slot")
    Assert.equal(tapped[1].value, index - 1, "compact icon " .. index .. " selects its own slot")
  end
  local portrait = assert(compact.portraitRect, "the compact record carries its portrait")
  Assert.equal(portrait.x, 176, "the compact portrait keeps its left edge")
  Assert.equal(portrait.y, 48, "the compact portrait keeps its top edge")
  Assert.equal(portrait.width, 80, "the compact portrait keeps its width")
  Assert.equal(portrait.height, 80, "the compact portrait keeps its height")
  local footer = assert(compact.footer, "the compact record carries its action footer")
  Assert.isTrue(#footer.buttons >= 2, "the compact footer exposes its actions")
  local exitButton = nil
  for _, button in ipairs(footer.buttons) do
    if button.id == "exit" then
      exitButton = button
    end
  end
  Assert.notNil(exitButton, "the compact footer exposes its exit action")
  local exited = session:mapInput(
    { hostTap(plan, "controls", "pointer_down", exitButton.x + 2, exitButton.y + 2, 200) },
    sessionView(view)
  )
  session:mapInput(
    { hostTap(plan, "controls", "pointer_up", exitButton.x + 2, exitButton.y + 2, 200) },
    sessionView(view)
  )
  Assert.equal(#exited, 1, "the compact exit maps to exactly one command")
  Assert.equal(exited[1].type, "cancel", "the compact exit cancels")
end

function T.below_minimum_has_no_active_controls()
  local Interface = requirePresent("minimum-size unavailable policy")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local plan = session:resolve({
    width = 200,
    height = 160,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 200, height = 160 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "pokedex-interface-test:tiny",
  }, sessionView(stubView()))
  if plan ~= nil then
    local mapped =
      session:mapInput({ { type = "pointer_down", x = 100, y = 80, pointerId = 1 } }, sessionView(stubView()))
    Assert.equal(#mapped, 0, "a below-minimum plan exposes no active controls")
  else
    Assert.isNil(plan, "a below-minimum display resolves no browser plan")
  end
end

function T.layout_or_pointer_identity_changes_cancel_captured_input()
  local Interface = requirePresent("capture ownership across layout changes")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  session:resolve(measurementFor("compact"), sessionView(stubView()))
  session:mapInput({ { type = "pointer_down", x = 8, y = 20, pointerId = 7 } }, sessionView(stubView()))
  session:cancelPointers()
  local mapped = session:mapInput({ { type = "pointer_up", x = 8, y = 20, pointerId = 7 } }, sessionView(stubView()))
  Assert.equal(#mapped, 1, "a release after cancellation emits only the queued cancellation")
  Assert.equal(mapped[1].type, "pointer_cancel", "the queued event cancels the held press")
  Assert.equal(mapped[1].pointerId, 7, "cancellation names the captured pointer")
end

function T.registration_touch_reports_one_down_edge_and_no_up_action()
  local Interface = requirePresent("registration touch layout")
  local names = { dual = true, wide = true, tall = true, compact = true }
  for _, class in ipairs({ "dual", "wide", "tall", "compact" }) do
    Assert.isTrue(names[class] == true, "the registration layout covers the " .. class .. " case")
    local set = Interface.registration()
    local session = ApplicationPresentation.new(set)
    local plan = session:resolve(measurementFor(class), { view = { key = "card" }, assets = {} })
    Assert.notNil(plan, class .. " resolves a registration plan")
    local down = session:mapInput(
      { { type = "pointer_down", x = 128, y = 96, pointerId = 3 } },
      { view = { key = "card" }, assets = {} }
    )
    Assert.equal(#down, 1, class .. " registration down reports exactly one edge")
    Assert.equal(down[1].type, "touch_new", class .. " registration down opens the card")
    Assert.equal(down[1].pointerId, 3, class .. " registration down names its pointer")
    local up = session:mapInput(
      { { type = "pointer_up", x = 128, y = 96, pointerId = 3 } },
      { view = { key = "card" }, assets = {} }
    )
    Assert.equal(#up, 0, class .. " registration up reports no second activation")
  end
end

function T.native_fifth_column_selects_through_translated_host_coordinates()
  local Interface = requirePresent("native source list hitboxes on translated panes")
  local cells = {
    { lx = 30, ly = 10, slot = 0 },
    { lx = 200, ly = 20, slot = 4 },
    { lx = 220, ly = 110, slot = 14 },
  }
  for _, class in ipairs({ "dual", "wide", "tall" }) do
    local set = Interface.browser()
    local session = ApplicationPresentation.new(set)
    local view = stubView()
    local plan = session:resolve(measurementFor(class), sessionView(view))
    Assert.notNil(plan, class .. " resolves a paired browser plan")
    Assert.isNil(plan.content.pokedexCompact, class .. " keeps native geometry without a compact record")
    for _, cell in ipairs(cells) do
      local mapped =
        session:mapInput({ hostTap(plan, "controls", "pointer_down", cell.lx, cell.ly, 10) }, sessionView(view))
      session:mapInput({ hostTap(plan, "controls", "pointer_up", cell.lx, cell.ly, 10) }, sessionView(view))
      Assert.equal(#mapped, 1, class .. " maps cell " .. cell.slot .. " to exactly one command")
      Assert.equal(mapped[1].type, "activate", class .. " cell " .. cell.slot .. " activates")
      Assert.equal(mapped[1].action, "grid-slot", class .. " cell " .. cell.slot .. " selects")
      Assert.equal(mapped[1].value, cell.slot, class .. " cell " .. cell.slot .. " selects its own slot")
    end
  end
end

function T.information_pane_taps_never_actuate_controls()
  local Interface = requirePresent("pane-separated native hit testing")
  for _, class in ipairs({ "dual", "wide", "tall" }) do
    local set = Interface.browser()
    local session = ApplicationPresentation.new(set)
    local view = stubView()
    local plan = session:resolve(measurementFor(class), sessionView(view))
    for _, point in ipairs({ { 30, 40 }, { 200, 20 }, { 100, 100 } }) do
      local mapped =
        session:mapInput({ hostTap(plan, "information", "pointer_down", point[1], point[2], 20) }, sessionView(view))
      Assert.equal(
        #mapped,
        0,
        class .. " information taps at (" .. point[1] .. "," .. point[2] .. ") actuate no control"
      )
    end
  end
end

function T.cover_pointer_sequence_drives_the_source_drag_phases()
  local Interface = requirePresent("source cover swipe gestures")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = viewOn(stubView(), "cover")
  local plan = session:resolve(measurementFor("wide"), sessionView(view))
  local down = session:mapInput({ hostTap(plan, "controls", "pointer_down", 100, 100, 7) }, sessionView(view))
  Assert.equal(#down, 1, "the cover press begins exactly one gesture")
  Assert.equal(down[1].type, "drag", "the cover press drags")
  Assert.equal(down[1].target, "cover", "the cover press drags the cover")
  Assert.equal(down[1].phase, "begin", "the cover press begins the drag")
  local move = session:mapInput({ hostTap(plan, "controls", "pointer_move", 150, 100, 7) }, sessionView(view))
  Assert.equal(#move, 1, "the captured cover move continues the gesture")
  Assert.equal(move[1].phase, "move", "the captured move carries the move phase")
  Assert.equal(move[1].target, "cover", "the captured move stays on the cover")
  local up = session:mapInput({ hostTap(plan, "controls", "pointer_up", 190, 100, 7) }, sessionView(view))
  Assert.equal(#up, 1, "the cover release ends the gesture")
  Assert.equal(up[1].phase, "end", "the release ends the drag")
  Assert.equal(up[1].target, "cover", "the release stays on the cover")
end

function T.native_search_menu_hitboxes_follow_source_order_and_edges()
  local Interface = requirePresent("native search hitboxes")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local criteria = viewOn(stubView(), "search")
  criteria.search = { criteria = {}, focus = "order", previousColumn = "criteria" }
  local plan = session:resolve(measurementFor("wide"), sessionView(criteria))
  local nextPointer = 30
  local function tapDown(lx, ly)
    nextPointer = nextPointer + 1
    local mapped =
      session:mapInput({ hostTap(plan, "controls", "pointer_down", lx, ly, nextPointer) }, sessionView(criteria))
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, nextPointer) }, sessionView(criteria))
    return mapped
  end
  -- Test-local transcription of the original criteria boxes: inclusive
  -- bounds in original evaluation order, independent of the production
  -- tables so the mapping is proved against external evidence.
  local boxes = {
    { left = 128, top = 8, right = 215, bottom = 23, value = "order" },
    { left = 56, top = 32, right = 127, bottom = 47, value = "letter" },
    { left = 56, top = 56, right = 177, bottom = 71, value = "type" },
    { left = 56, top = 80, right = 183, bottom = 95, value = "height" },
    { left = 56, top = 104, right = 239, bottom = 119, value = "weight" },
    { left = 56, top = 128, right = 111, bottom = 143, value = "area" },
    { left = 208, top = 56, right = 239, bottom = 87, value = "shape" },
  }
  for _, box in ipairs(boxes) do
    local centerX = math.floor((box.left + box.right) / 2)
    local centerY = math.floor((box.top + box.bottom) / 2)
    local mapped = tapDown(centerX, centerY)
    Assert.equal(#mapped, 1, "the " .. box.value .. " box maps to exactly one command")
    Assert.equal(mapped[1].type, "activate", "the " .. box.value .. " box activates")
    Assert.equal(mapped[1].action, "criterion", "the " .. box.value .. " box opens its criterion")
    Assert.equal(mapped[1].value, box.value, "the " .. box.value .. " box opens its own criterion")
    for _, corner in ipairs({
      { box.left, box.top },
      { box.right - 1, box.top },
      { box.left, box.bottom - 1 },
      { box.right - 1, box.bottom - 1 },
    }) do
      local edge = tapDown(corner[1], corner[2])
      Assert.equal(#edge, 1, "the open " .. box.value .. " corner still opens its criterion")
      Assert.equal(edge[1].value, box.value, "the open corner keeps the " .. box.value .. " criterion")
    end
    Assert.equal(#tapDown(box.right, box.top), 0, "the exclusive " .. box.value .. " right edge opens no criterion")
    Assert.equal(#tapDown(box.left, box.bottom), 0, "the exclusive " .. box.value .. " bottom edge opens no criterion")
    Assert.equal(#tapDown(box.left - 1, centerY), 0, "the pixel left of " .. box.value .. " opens no criterion")
    Assert.equal(#tapDown(centerX, box.bottom + 1), 0, "the pixel below " .. box.value .. " opens no criterion")
  end
  Assert.equal(#tapDown(120, 15), 0, "the gap left of the order box opens no criterion")
  Assert.equal(#tapDown(100, 150), 0, "the gap between the area row and the bottom band stays inert")
  -- Original bottom band: left reset, center run, right back.
  local reset = tapDown(40, 175)
  Assert.equal(#reset, 1, "the left bottom control maps to exactly one command")
  Assert.equal(reset[1].action, "search-reset", "the left bottom control resets the criteria")
  for _, corner in ipairs({ { 4, 164 }, { 74, 164 }, { 4, 186 }, { 74, 186 } }) do
    local edge = tapDown(corner[1], corner[2])
    Assert.equal(#edge, 1, "the inclusive reset corner still resets")
    Assert.equal(edge[1].action, "search-reset", "the inclusive corner keeps the reset action")
  end
  Assert.equal(#tapDown(3, 175), 0, "the pixel left of reset stays inert")
  Assert.equal(#tapDown(76, 175), 0, "the gap between reset and run stays inert")
  Assert.equal(#tapDown(40, 163), 0, "the row above the bottom band stays inert")
  local run = tapDown(127, 175)
  Assert.equal(#run, 1, "the center bottom control maps to exactly one command")
  Assert.equal(run[1].action, "search-run", "the center bottom control starts the search")
  for _, corner in ipairs({ { 92, 164 }, { 162, 164 }, { 92, 186 }, { 162, 186 } }) do
    local edge = tapDown(corner[1], corner[2])
    Assert.equal(#edge, 1, "the inclusive run corner still runs")
    Assert.equal(edge[1].action, "search-run", "the inclusive corner keeps the run action")
  end
  Assert.equal(#tapDown(91, 175), 0, "the pixel left of run stays inert")
  Assert.equal(#tapDown(164, 175), 0, "the gap between run and back stays inert")
  local back = tapDown(215, 175)
  Assert.equal(#back, 1, "the right bottom control maps to exactly one command")
  Assert.equal(back[1].type, "cancel", "the right bottom control leaves the search")
  for _, corner in ipairs({ { 180, 164 }, { 250, 164 }, { 180, 186 }, { 250, 186 } }) do
    Assert.equal(#tapDown(corner[1], corner[2]), 1, "the inclusive back corner still leaves")
  end
  Assert.equal(#tapDown(179, 175), 0, "the pixel left of back stays inert")
  Assert.equal(#tapDown(252, 175), 0, "the pixel right of back stays inert")
  Assert.equal(#tapDown(215, 188), 0, "the row below the bottom band stays inert")
end

function T.native_grid_arrows_and_footer_follow_their_source_bands()
  local Interface = requirePresent("native list hitboxes")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local grid = viewOn(stubView(), "grid")
  local gridPlan = session:resolve(measurementFor("wide"), sessionView(grid))
  local nextPointer = 100
  local function gridTap(lx, ly)
    nextPointer = nextPointer + 1
    local mapped =
      session:mapInput({ hostTap(gridPlan, "controls", "pointer_down", lx, ly, nextPointer) }, sessionView(grid))
    session:mapInput({ hostTap(gridPlan, "controls", "pointer_up", lx, ly, nextPointer) }, sessionView(grid))
    return mapped
  end
  local prev = gridTap(241, 12)
  Assert.equal(#prev, 1, "the upper arrow maps to exactly one command")
  Assert.equal(prev[1].action, "page-prev", "the upper arrow pages back")
  local next = gridTap(241, 138)
  Assert.equal(#next, 1, "the lower arrow maps to exactly one command")
  Assert.equal(next[1].action, "page-next", "the lower arrow pages forward")
  for _, corner in ipairs({ { 231, 5 }, { 251, 19 }, { 231, 131 }, { 251, 145 } }) do
    Assert.equal(#gridTap(corner[1], corner[2]), 1, "the open arrow corner still pages")
  end
  for _, corner in ipairs({ { 252, 20 }, { 252, 146 } }) do
    Assert.equal(#gridTap(corner[1], corner[2]), 0, "the exclusive arrow edge pages nothing")
  end
  Assert.equal(#gridTap(241, 75), 0, "the scrollbar strip between the arrows pages nothing")
  Assert.equal(#gridTap(241, 21), 0, "the strip just below the upper arrow pages nothing")
  Assert.equal(#gridTap(241, 130), 0, "the strip just above the lower arrow pages nothing")
  Assert.equal(#gridTap(230, 12), 0, "the column left of the arrows pages nothing")
  -- Original list footer: search, cry, entry, exit across y152..187.
  local search = gridTap(31, 169)
  Assert.equal(#search, 1, "the footer search cell maps to exactly one command")
  Assert.equal(search[1].action, "search", "the footer search cell opens the search")
  local cry = gridTap(95, 169)
  Assert.equal(#cry, 1, "the footer cry cell maps to exactly one command")
  Assert.equal(cry[1].action, "cry", "the footer cry cell cries")
  local entry = gridTap(159, 169)
  Assert.equal(#entry, 1, "the footer entry cell maps to exactly one command")
  Assert.equal(entry[1].action, "entry-tab", "the footer entry cell opens the entry")
  Assert.equal(entry[1].value, "area", "the footer entry cell opens on the area tab")
  local exit = gridTap(223, 169)
  Assert.equal(#exit, 1, "the footer exit cell maps to exactly one command")
  Assert.equal(exit[1].type, "cancel", "the footer exit cell leaves the browser")
  local boundaries = {
    { lx = 62, action = "search" },
    { lx = 64, action = "cry" },
    { lx = 126, action = "cry" },
    { lx = 128, action = "entry-tab" },
    { lx = 190, action = "entry-tab" },
    { lx = 192, type = "cancel" },
    { lx = 254, type = "cancel" },
  }
  for _, edge in ipairs(boundaries) do
    local mapped = gridTap(edge.lx, 169)
    Assert.equal(#mapped, 1, "the footer boundary at " .. edge.lx .. " maps to exactly one command")
    if edge.action ~= nil then
      Assert.equal(mapped[1].action, edge.action, "the footer boundary at " .. edge.lx .. " keeps its cell")
    else
      Assert.equal(mapped[1].type, edge.type, "the footer boundary at " .. edge.lx .. " keeps its exit")
    end
  end
  for _, lx in ipairs({ 63, 127, 191, 255 }) do
    Assert.equal(#gridTap(lx, 169), 0, "the exclusive footer boundary at " .. lx .. " maps to nothing")
  end
  Assert.equal(#gridTap(31, 151), 0, "the row above the footer stays inert")
  Assert.equal(#gridTap(31, 188), 0, "the row below the footer stays inert")
end

function T.native_entry_tabs_use_narrow_source_bands()
  local Interface = requirePresent("native entry tabs")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = viewOn(stubView(), "area")
  local plan = session:resolve(measurementFor("wide"), sessionView(view))
  local function tapDown(lx, ly, pointerId)
    local mapped = session:mapInput({ hostTap(plan, "controls", "pointer_down", lx, ly, pointerId) }, sessionView(view))
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, pointerId) }, sessionView(view))
    return mapped
  end
  local cases = {
    { lx = 30, value = "area" },
    { lx = 100, value = "size" },
    { lx = 160, value = "forms" },
    { lx = 220, value = "return" },
  }
  for _, case in ipairs(cases) do
    local mapped = tapDown(case.lx, 180, 50)
    Assert.equal(#mapped, 1, "the tab at " .. case.lx .. " maps to exactly one command")
    Assert.equal(mapped[1].action, "entry-tab", "the tab strip switches tabs")
    Assert.equal(mapped[1].value, case.value, "the tab at " .. case.lx .. " selects its own page")
  end
  Assert.equal(#tapDown(7, 168, 51), 1, "the open tab corner still switches")
  Assert.equal(#tapDown(56, 182, 52), 1, "the last open tab row still switches")
  Assert.equal(#tapDown(57, 183, 52), 0, "the exclusive tab bottom switches nothing")
  for _, lx in ipairs({ 60, 130, 190, 252 }) do
    Assert.equal(#tapDown(lx, 180, 53), 0, "the gap at " .. lx .. " switches no tab")
  end
  Assert.equal(#tapDown(100, 182, 54), 1, "the last open tab row still switches")
  for _, point in ipairs({ { 30, 184 }, { 100, 187 }, { 160, 190 }, { 220, 191 } }) do
    Assert.equal(
      #tapDown(point[1], point[2], 55),
      0,
      "the row at " .. point[2] .. " below the tab strip switches no tab"
    )
  end
  Assert.equal(#tapDown(100, 167, 56), 0, "the row above the tab strip switches no tab")
end

function T.native_area_circles_and_letter_cells_match_source_selection()
  local Interface = requirePresent("native area and letter hitboxes")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local area = viewOn(stubView(), "area")
  local areaPlan = session:resolve(measurementFor("wide"), sessionView(area))
  local function areaTap(lx, ly, pointerId)
    local mapped =
      session:mapInput({ hostTap(areaPlan, "controls", "pointer_down", lx, ly, pointerId) }, sessionView(area))
    session:mapInput({ hostTap(areaPlan, "controls", "pointer_up", lx, ly, pointerId) }, sessionView(area))
    return mapped
  end
  local circles = { { cy = 77, value = 0 }, { cy = 109, value = 1 }, { cy = 141, value = 2 } }
  for _, circle in ipairs(circles) do
    local mapped = areaTap(33, circle.cy, 60)
    Assert.equal(#mapped, 1, "the daypart at " .. circle.cy .. " maps to exactly one command")
    Assert.equal(mapped[1].action, "area-time", "the daypart selects its time")
    Assert.equal(mapped[1].value, circle.value, "the daypart at " .. circle.cy .. " selects its own time")
    Assert.equal(#areaTap(33 + 13, circle.cy, 61), 0, "the exclusive circle edge selects no time")
    Assert.equal(#areaTap(33, circle.cy + 13, 62), 0, "the exclusive circle bottom selects no time")
  end
  Assert.equal(#areaTap(33, 77 - 14, 63), 0, "the pixel above the first circle selects no time")
  Assert.equal(#areaTap(33, 141 + 14, 64), 0, "the pixel below the last circle selects no time")
  local editor = viewOn(stubView(), "search")
  editor.search = {
    criteria = {},
    focus = "A",
    previousColumn = "criteria",
    editor = { criterion = "letter", kind = "letter", focus = "A" },
  }
  local editorPlan = session:resolve(measurementFor("wide"), sessionView(editor))
  local function editorTap(lx, ly, pointerId)
    local mapped =
      session:mapInput({ hostTap(editorPlan, "controls", "pointer_down", lx, ly, pointerId) }, sessionView(editor))
    session:mapInput({ hostTap(editorPlan, "controls", "pointer_up", lx, ly, pointerId) }, sessionView(editor))
    return mapped
  end
  -- Test-local transcription of the original letter cells: the first
  -- three rows hold seven cells each, the last row holds six with the
  -- 184..199 slot missing. Indices 0..25 hold A..Z, index 26 clears.
  local firstCells = { 24, 56, 88, 120, 152, 184, 216 }
  local first = editorTap(firstCells[1] + 7, 40 + 7, 63)
  Assert.equal(#first, 1, "the first letter cell maps to exactly one command")
  Assert.equal(first[1].action, "editor-choice", "the letter grid chooses")
  Assert.equal(first[1].value, "A", "the first letter cell holds A")
  local seventhColumn = editorTap(firstCells[7] + 7, 40 + 7, 64)
  Assert.equal(#seventhColumn, 1, "the seventh letter column maps to exactly one command")
  Assert.equal(seventhColumn[1].value, "G", "the seventh column of the first row holds G")
  local secondRow = editorTap(firstCells[1] + 7, 72 + 7, 65)
  Assert.equal(#secondRow, 1, "the second row maps to exactly one command")
  Assert.equal(secondRow[1].value, "H", "the second row starts with H")
  local beforeLast = editorTap(152 + 7, 136 + 7, 66)
  Assert.equal(#beforeLast, 1, "the fifth cell of the last row maps to exactly one command")
  Assert.equal(beforeLast[1].value, "Z", "the fifth cell of the last row holds Z")
  local lastCell = editorTap(216 + 7, 136 + 7, 67)
  Assert.equal(#lastCell, 1, "the last letter cell maps to exactly one command")
  Assert.equal(lastCell[1].value, "unrestricted", "the last letter cell clears the filter")
  Assert.equal(#editorTap(184 + 7, 136 + 7, 68), 0, "the missing last-row slot chooses nothing")
  Assert.equal(#editorTap(24, 40, 69), 1, "the open first cell corner still holds A")
  Assert.equal(#editorTap(230, 54, 70), 1, "the open seventh column corner still holds G")
  Assert.equal(#editorTap(23, 47, 71), 0, "the pixel left of the first row chooses nothing")
  Assert.equal(#editorTap(232, 47, 72), 0, "the pixel right of the first row chooses nothing")
  Assert.equal(#editorTap(31, 135, 73), 0, "the row between the third and last rows chooses nothing")
  Assert.equal(#editorTap(31, 152, 74), 0, "the row below the last row chooses nothing")
  local commit = editorTap(40, 175, 75)
  Assert.equal(#commit, 1, "the left bottom control maps to exactly one command")
  Assert.equal(commit[1].action, "editor-ok", "the left bottom control commits the editor")
  local dismiss = editorTap(215, 175, 76)
  Assert.equal(#dismiss, 1, "the right bottom control maps to exactly one command")
  Assert.equal(dismiss[1].action, "editor-cancel", "the right bottom control cancels the editor")
  Assert.equal(#editorTap(100, 175, 77), 0, "the gap between commit and cancel stays inert")
end

function T.native_option_editors_map_their_own_source_boxes()
  local Interface = requirePresent("native option editor hitboxes")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local nextPointer = 70
  local function editorTap(kind, options, lx, ly)
    local view = viewOn(stubView(), "search")
    view.search = {
      criteria = {},
      focus = kind,
      previousColumn = "criteria",
      editor = {
        criterion = kind,
        kind = kind,
        focus = nil,
        options = options,
      },
    }
    local plan = session:resolve(measurementFor("wide"), sessionView(view))
    nextPointer = nextPointer + 1
    local mapped =
      session:mapInput({ hostTap(plan, "controls", "pointer_down", lx, ly, nextPointer) }, sessionView(view))
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, nextPointer) }, sessionView(view))
    return mapped
  end
  -- Original order editor: two columns over three rows, first
  -- numerical and last shortest.
  local orders = { "numerical", "alphabetical", "heaviest", "lightest", "tallest", "shortest" }
  local orderCells = {
    { lx = 67, ly = 55, value = "numerical" },
    { lx = 187, ly = 55, value = "alphabetical" },
    { lx = 67, ly = 87, value = "heaviest" },
    { lx = 187, ly = 87, value = "lightest" },
    { lx = 67, ly = 119, value = "tallest" },
    { lx = 187, ly = 119, value = "shortest" },
  }
  for _, cell in ipairs(orderCells) do
    local mapped = editorTap("order", orders, cell.lx, cell.ly)
    Assert.equal(#mapped, 1, "the order cell for " .. cell.value .. " maps to exactly one command")
    Assert.equal(mapped[1].action, "editor-choice", "the order editor chooses")
    Assert.equal(mapped[1].value, cell.value, "the order cell holds " .. cell.value)
  end
  Assert.equal(#editorTap("order", orders, 24, 48), 1, "the open order corner still chooses")
  Assert.equal(#editorTap("order", orders, 110, 62), 1, "the open order edge still chooses")
  Assert.equal(#editorTap("order", orders, 23, 55), 0, "the pixel left of the order grid stays inert")
  Assert.equal(#editorTap("order", orders, 128, 55), 0, "the gap between the order columns stays inert")
  Assert.equal(#editorTap("order", orders, 67, 64), 0, "the row between order rows stays inert")
  -- Original type editor: eighteen positional cells over four columns;
  -- the final row holds only the last two cells.
  local types = {}
  for index = 0, 16 do
    types[#types + 1] = "type-" .. string.format("%02d", index)
  end
  types[#types + 1] = "unrestricted"
  local typeFirst = editorTap("type", types, 31, 47)
  Assert.equal(#typeFirst, 1, "the type editor maps its first cell")
  Assert.equal(typeFirst[1].action, "editor-choice", "the type editor chooses")
  Assert.equal(typeFirst[1].value, "type-00", "the first type cell holds the first option")
  local typeMiddle = editorTap("type", types, 95, 71)
  Assert.equal(#typeMiddle, 1, "a middle type cell maps to exactly one command")
  Assert.equal(typeMiddle[1].value, "type-05", "the second row second column holds the sixth option")
  local typeRowEnd = editorTap("type", types, 223, 119)
  Assert.equal(#typeRowEnd, 1, "the last full-row type cell maps to exactly one command")
  Assert.equal(typeRowEnd[1].value, "type-15", "the last full-row cell holds the sixteenth option")
  local typeLast = editorTap("type", types, 95, 143)
  Assert.equal(#typeLast, 1, "the final type cell maps to exactly one command")
  Assert.equal(typeLast[1].value, "unrestricted", "the final type cell clears the filter")
  Assert.equal(#editorTap("type", types, 3, 40), 1, "the open type corner still chooses")
  Assert.equal(#editorTap("type", types, 2, 47), 0, "the pixel left of the type grid stays inert")
  Assert.equal(#editorTap("type", types, 61, 47), 0, "the gap after the first type column stays inert")
  Assert.equal(#editorTap("type", types, 159, 143), 0, "the missing final-row type slot stays inert")
  -- Original shape editor: fifteen positional cells over five columns.
  local shapes = {}
  for index = 0, 13 do
    shapes[#shapes + 1] = "shape-" .. string.format("%02d", index)
  end
  shapes[#shapes + 1] = "unrestricted"
  local shapeFirst = editorTap("shape", shapes, 31, 55)
  Assert.equal(#shapeFirst, 1, "the shape editor maps its first cell")
  Assert.equal(shapeFirst[1].action, "editor-choice", "the shape editor chooses")
  Assert.equal(shapeFirst[1].value, "shape-00", "the first shape cell holds the first option")
  local shapeMiddle = editorTap("shape", shapes, 127, 95)
  Assert.equal(#shapeMiddle, 1, "a middle shape cell maps to exactly one command")
  Assert.equal(shapeMiddle[1].value, "shape-07", "the middle shape cell holds the eighth option")
  local shapeLast = editorTap("shape", shapes, 223, 135)
  Assert.equal(#shapeLast, 1, "the final shape cell maps to exactly one command")
  Assert.equal(shapeLast[1].value, "unrestricted", "the final shape cell clears the filter")
  Assert.equal(#editorTap("shape", shapes, 16, 40), 1, "the open shape corner still chooses")
  Assert.equal(#editorTap("shape", shapes, 60, 55), 0, "the gap after the first shape column stays inert")
  -- Original area editor: johto, kanto, unknown, then unrestricted.
  local areas = { "johto", "kanto", "unknown", "unrestricted" }
  local areaCells = {
    { lx = 75, ly = 71, value = "johto" },
    { lx = 179, ly = 71, value = "kanto" },
    { lx = 75, ly = 127, value = "unknown" },
    { lx = 179, ly = 127, value = "unrestricted" },
  }
  for _, cell in ipairs(areaCells) do
    local mapped = editorTap("area", areas, cell.lx, cell.ly)
    Assert.equal(#mapped, 1, "the area cell for " .. cell.value .. " maps to exactly one command")
    Assert.equal(mapped[1].action, "editor-choice", "the area editor chooses")
    Assert.equal(mapped[1].value, cell.value, "the area cell holds " .. cell.value)
  end
  Assert.equal(#editorTap("area", areas, 48, 64), 1, "the open area corner still chooses")
  Assert.equal(#editorTap("area", areas, 47, 71), 0, "the pixel left of the area grid stays inert")
  Assert.equal(#editorTap("area", areas, 128, 71), 0, "the gap between the area columns stays inert")
  Assert.equal(#editorTap("area", areas, 75, 80), 0, "the row between area rows stays inert")
  local ok = editorTap("type", types, 40, 175)
  Assert.equal(#ok, 1, "the left editor bottom control maps to exactly one command")
  Assert.equal(ok[1].action, "editor-ok", "the left editor bottom control commits")
  local cancel = editorTap("type", types, 215, 175)
  Assert.equal(#cancel, 1, "the right editor bottom control maps to exactly one command")
  Assert.equal(cancel[1].action, "editor-cancel", "the right editor bottom control cancels")
  Assert.equal(#editorTap("type", types, 100, 175), 0, "the gap between commit and cancel stays inert")
end

function T.captured_slider_target_survives_moves_outside_its_band()
  local Interface = requirePresent("captured slider routing")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local slider = viewOn(stubView(), "search")
  slider.search = {
    criteria = {},
    focus = "height",
    previousColumn = "criteria",
    editor = { criterion = "height", kind = "height", endpoint = "min" },
  }
  slider.capturedSliderTarget = "height-min"
  local plan = session:resolve(measurementFor("wide"), sessionView(slider))
  local function send(eventType, lx, ly, pointerId)
    return session:mapInput({ hostTap(plan, "controls", eventType, lx, ly, pointerId) }, sessionView(slider))
  end
  local begin = send("pointer_down", 100, 131, 80)
  Assert.equal(#begin, 1, "the press on the minimum track begins exactly one gesture")
  Assert.equal(begin[1].target, "height-min", "the press captures the minimum endpoint")
  Assert.equal(begin[1].phase, "begin", "the press begins the drag")
  local otherBand = send("pointer_move", 100, 60, 80)
  Assert.equal(#otherBand, 1, "a move over the other band still reports the gesture")
  Assert.equal(otherBand[1].target, "height-min", "the move keeps the captured minimum")
  Assert.equal(otherBand[1].phase, "move", "the move keeps the move phase")
  local emptyBand = send("pointer_move", 100, 100, 80)
  Assert.equal(#emptyBand, 1, "a move over empty space still reports the gesture")
  Assert.equal(emptyBand[1].target, "height-min", "empty space keeps the captured minimum")
  local release = send("pointer_up", 100, 100, 80)
  Assert.equal(#release, 1, "a release over empty space ends exactly one gesture")
  Assert.equal(release[1].target, "height-min", "the release ends the captured minimum")
  Assert.equal(release[1].phase, "end", "the release ends the drag")
  local fresh = viewOn(stubView(), "search")
  fresh.search = slider.search
  local freshPlan = session:resolve(measurementFor("wide"), sessionView(fresh))
  local stray = session:mapInput({ hostTap(freshPlan, "controls", "pointer_up", 100, 120, 81) }, sessionView(fresh))
  Assert.equal(#stray, 0, "a release with no capture maps to nothing")
end

function T.native_slider_tracks_convert_from_the_handle_origin_and_keep_their_endpoint()
  local Interface = requirePresent("native slider hitboxes")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local slider = viewOn(stubView(), "search")
  slider.search = {
    criteria = {},
    focus = "height",
    previousColumn = "criteria",
    editor = { criterion = "height", kind = "height", endpoint = "min" },
  }
  local plan = session:resolve(measurementFor("wide"), sessionView(slider))
  local nextPointer = 200
  local function send(eventType, lx, ly)
    nextPointer = nextPointer + 1
    local mapped = session:mapInput({ hostTap(plan, "controls", eventType, lx, ly, nextPointer) }, sessionView(slider))
    -- Each press completes like a real tap: the shared session holds a
    -- single content capture, so a release follows every down before the
    -- next press begins. The release itself maps to nothing.
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, nextPointer) }, sessionView(slider))
    return mapped
  end
  -- Test-local transcription of the original slider geometry: the
  -- upper track drives MAX, the lower track drives MIN, and the step
  -- counts handle-center pixels from x52, clamped to 0..152.
  local maxZero = send("pointer_down", 52, 60)
  Assert.equal(#maxZero, 1, "the upper track press begins exactly one gesture")
  Assert.equal(maxZero[1].target, "height-max", "the upper track captures the maximum endpoint")
  Assert.equal(maxZero[1].phase, "begin", "the upper track press begins the drag")
  Assert.equal(maxZero[1].value, 0, "the handle origin converts to step zero")
  local maxFull = send("pointer_down", 204, 60)
  Assert.equal(#maxFull, 1, "the far end of the upper track begins exactly one gesture")
  Assert.equal(maxFull[1].target, "height-max", "the far end keeps the maximum endpoint")
  Assert.equal(maxFull[1].value, 152, "the far handle pixel converts to the final step")
  local maxMiddle = send("pointer_down", 128, 60)
  Assert.equal(#maxMiddle, 1, "the middle of the upper track begins exactly one gesture")
  Assert.equal(maxMiddle[1].value, 76, "the middle handle pixel converts to the middle step")
  local minZero = send("pointer_down", 52, 131)
  Assert.equal(#minZero, 1, "the lower track press begins exactly one gesture")
  Assert.equal(minZero[1].target, "height-min", "the lower track captures the minimum endpoint")
  Assert.equal(minZero[1].value, 0, "the lower handle origin converts to step zero")
  local minFull = send("pointer_down", 204, 131)
  Assert.equal(#minFull, 1, "the far end of the lower track begins exactly one gesture")
  Assert.equal(minFull[1].value, 152, "the lower far handle pixel converts to the final step")
  Assert.equal(#send("pointer_down", 26, 46), 1, "the inclusive upper track corner still begins")
  Assert.equal(#send("pointer_down", 228, 144), 1, "the open lower track corner still begins")
  Assert.equal(#send("pointer_down", 26, 45), 0, "the row above the upper track begins nothing")
  Assert.equal(#send("pointer_down", 100, 100), 0, "the row between the tracks begins nothing")
  -- Original step arrows beside each track move only their endpoint.
  local arrows = {
    { lx = 17, ly = 60, endpoint = "max", direction = -1 },
    { lx = 237, ly = 60, endpoint = "max", direction = 1 },
    { lx = 17, ly = 131, endpoint = "min", direction = -1 },
    { lx = 237, ly = 131, endpoint = "min", direction = 1 },
  }
  for _, arrow in ipairs(arrows) do
    local stepped = send("pointer_down", arrow.lx, arrow.ly)
    Assert.equal(#stepped, 1, "the step arrow maps to exactly one command")
    Assert.equal(stepped[1].action, "slider-step", "the step arrow steps its endpoint")
    Assert.equal(stepped[1].endpoint, arrow.endpoint, "the step arrow keeps its own endpoint")
    Assert.equal(stepped[1].direction, arrow.direction, "the step arrow keeps its own direction")
  end
  Assert.equal(#send("pointer_down", 9, 60), 0, "the pixel left of the arrows steps nothing")
  Assert.equal(#send("pointer_down", 246, 60), 0, "the pixel right of the arrows steps nothing")
  Assert.equal(#send("pointer_down", 17, 48), 0, "the row above the upper arrows steps nothing")
  Assert.equal(#send("pointer_down", 17, 71), 0, "the row below the upper arrows steps nothing")
  -- A captured drag keeps its endpoint across bands through the same
  -- handle-origin conversion.
  local held = viewOn(stubView(), "search")
  held.search = slider.search
  held.capturedSliderTarget = "height-min"
  local heldPlan = session:resolve(measurementFor("wide"), sessionView(held))
  nextPointer = nextPointer + 1
  local move =
    session:mapInput({ hostTap(heldPlan, "controls", "pointer_move", 204, 60, nextPointer) }, sessionView(held))
  Assert.equal(#move, 1, "a captured move over the other track reports exactly one gesture")
  Assert.equal(move[1].target, "height-min", "the captured move keeps the minimum endpoint")
  Assert.equal(move[1].phase, "move", "the captured move keeps the move phase")
  Assert.equal(move[1].value, 152, "the captured move converts from the handle origin")
end

function T.compact_letter_choices_leave_the_confirmation_row_reachable()
  local Interface = requirePresent("compact letter layout")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local options = {}
  for code = string.byte("A"), string.byte("Z") do
    options[#options + 1] = string.char(code)
  end
  options[#options + 1] = "unrestricted"
  local editor = viewOn(stubView(), "search")
  editor.search = {
    criteria = {},
    focus = "letter",
    previousColumn = "criteria",
    editor = { criterion = "letter", kind = "letter", focus = "A", options = options },
  }
  local plan = session:resolve(measurementFor("compact"), sessionView(editor))
  local compact = assert(plan.content.pokedexCompact, "the compact plan publishes its geometry record")
  local choices = {}
  local commit, cancel = nil, nil
  for _, row in ipairs(compact.rows) do
    if type(row) == "table" and type(row.rect) == "table" then
      if row.action == "editor-choice" then
        choices[#choices + 1] = row
      elseif row.action == "editor-ok" then
        commit = row
      elseif row.action == "editor-cancel" then
        cancel = row
      end
    end
  end
  Assert.equal(#choices, 27, "the compact letter editor stages every choice")
  Assert.notNil(commit, "the compact editor stages its commit control")
  Assert.notNil(cancel, "the compact editor stages its cancel control")
  assert(commit ~= nil, "the compact editor stages its commit control")
  assert(cancel ~= nil, "the compact editor stages its cancel control")
  Assert.equal(commit.rect.y, 144, "the commit control keeps the dialog row")
  Assert.equal(cancel.rect.y, 144, "the cancel control keeps the dialog row")
  -- Test-local transcription of the reflowed choice grid: four columns
  -- over seven rows, strictly above the dialog row.
  local nextPointer = 300
  local function tapInformation(lx, ly)
    nextPointer = nextPointer + 1
    local mapped =
      session:mapInput({ hostTap(plan, "information", "pointer_down", lx, ly, nextPointer) }, sessionView(editor))
    session:mapInput({ hostTap(plan, "information", "pointer_up", lx, ly, nextPointer) }, sessionView(editor))
    return mapped
  end
  for index, row in ipairs(choices) do
    local column = (index - 1) % 4
    local gridRow = math.floor((index - 1) / 4)
    Assert.equal(row.rect.x, 8 + column * 40, "choice " .. index .. " keeps its column")
    Assert.equal(row.rect.y, 8 + gridRow * 16, "choice " .. index .. " keeps its row")
    Assert.equal(row.rect.width, 38, "choice " .. index .. " keeps its width")
    Assert.equal(row.rect.height, 16, "choice " .. index .. " keeps its height")
    Assert.isTrue(row.rect.y + row.rect.height <= 120, "choice " .. index .. " stays above the dialog row")
    Assert.isTrue(row.enabled ~= false, "choice " .. index .. " stays selectable")
    local mapped = tapInformation(row.rect.x + 19, row.rect.y + 8)
    Assert.equal(#mapped, 1, "choice " .. index .. " maps to exactly one command")
    Assert.equal(mapped[1].action, "editor-choice", "choice " .. index .. " chooses")
    Assert.equal(mapped[1].value, options[index], "choice " .. index .. " chooses its own option")
  end
  local committed = tapInformation(commit.rect.x + 38, commit.rect.y + 10)
  Assert.equal(#committed, 1, "the commit control maps to exactly one command")
  Assert.equal(committed[1].action, "editor-ok", "the commit control commits, never chooses")
  local dismissed = tapInformation(cancel.rect.x + 38, cancel.rect.y + 10)
  Assert.equal(#dismissed, 1, "the cancel control maps to exactly one command")
  Assert.equal(dismissed[1].action, "editor-cancel", "the cancel control cancels, never chooses")
  Assert.equal(#tapInformation(200, 60), 0, "the margin right of the choice grid chooses nothing")
  Assert.equal(#tapInformation(47, 16), 0, "the gutter between choice columns chooses nothing")
end

---@param width number host width behind the single-display measurement
---@param height number host height behind the single-display measurement
---@param safe table<string, number>? safe rectangle inside the surface, defaulting to the full rect
---@param pixelRatio number? framebuffer pixels per host unit, defaulting to 1
---@return table<string, unknown> measured single-display facts for compact fitting
local function fittedMeasurement(width, height, safe, pixelRatio)
  local rect = { x = 0, y = 0, width = width, height = height }
  local surface = {
    id = "main",
    rect = rect,
    touch = true,
    role = "world",
  }
  if safe ~= nil then
    surface.safeRect = { x = safe.x, y = safe.y, width = safe.width, height = safe.height }
  end
  return {
    width = width,
    height = height,
    topology = ScreenTopology.oneDisplay(surface),
    pixelRatio = pixelRatio or 1,
    signature = "pokedex-interface-test:fitted-" .. width .. "x" .. height,
  }
end

---@return table<string, unknown> grid projection with paging, cursor, and seen states
local function gridFixture()
  local entries = {}
  for slot = 1, 15 do
    entries[slot] = { species = "SEEN" .. slot, seen = true, caught = slot <= 4 }
  end
  return {
    key = "fitted-generation",
    mode = "johto",
    page = "grid",
    selection = { species = "SEEN1", dexNumber = 1, seen = true, caught = true, language = "english" },
    counts = { seen = 15, caught = 4 },
    grid = {
      page = 0,
      lastPage = 3,
      cursor = 0,
      buffers = { { entries = entries } },
    },
  }
end

---@param plan table<string, unknown> resolved application plan
---@param paneId string browser pane identity
---@return table pane placement behind the plan
local function placementOf(plan, paneId)
  for _, pane in ipairs(plan.panes or {}) do
    if type(pane) == "table" and pane.id == paneId then
      return assert(pane.placement, "browser panes carry their placement")
    end
  end
  error("the resolved plan carries no " .. paneId .. " pane", 0)
end

function T.compact_parent_centers_at_the_largest_integer_scale()
  local Interface = requirePresent("centered integer compact fitting")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = sessionView(gridFixture())
  local filling = session:resolve(fittedMeasurement(512, 384), view)
  local fillingInfo = placementOf(filling, "information")
  local fillingControls = placementOf(filling, "controls")
  Assert.equal(fillingInfo.scale, 2, "a 512x384 display fits the compact parent at 2x")
  Assert.equal(fillingInfo.frame.x, 0, "a filling 2x parent starts at the left edge")
  Assert.equal(fillingInfo.frame.y, 0, "a filling 2x parent starts at the top edge")
  Assert.equal(fillingInfo.frame.width, 512, "a filling 2x information pane spans the display width")
  Assert.equal(fillingInfo.frame.height, 336, "a filling 2x information pane keeps 168 logical rows")
  Assert.equal(fillingControls.scale, 2, "the footer shares the parent integer scale")
  Assert.equal(fillingControls.frame.x, 0, "the footer shares the parent horizontal offset")
  Assert.equal(fillingControls.frame.y, 336, "the footer starts exactly below the information pane")
  Assert.equal(fillingControls.frame.height, 48, "the footer keeps 24 logical rows")
  local letterboxed = session:resolve(fittedMeasurement(640, 480), view)
  local boxedInfo = placementOf(letterboxed, "information")
  local boxedControls = placementOf(letterboxed, "controls")
  Assert.equal(boxedInfo.scale, 2, "a 640x480 display still fits the compact parent at 2x")
  Assert.equal(boxedInfo.frame.x, 64, "a 640x480 parent centers with horizontal margins")
  Assert.equal(boxedInfo.frame.y, 48, "a 640x480 parent centers with vertical margins")
  Assert.equal(boxedControls.scale, 2, "the letterboxed footer shares the parent scale")
  Assert.equal(boxedControls.frame.x, 64, "the letterboxed footer shares the parent offset")
  Assert.equal(boxedControls.frame.y, 48 + 336, "the letterboxed footer stays below information")
  local compact = assert(letterboxed.content.pokedexCompact, "the fitted plan publishes its one shared geometry record")
  local footer = assert(compact.footer, "the compact record carries its footer")
  local middle = nil
  for _, button in ipairs(footer.buttons) do
    if type(button) == "table" and button.x <= 128 and 128 < button.x + button.width then
      middle = button
    end
  end
  local center = assert(middle, "the footer exposes its center action")
  local tapped = session:mapInput(
    { hostTap(letterboxed, "controls", "pointer_down", center.x + center.width / 2, center.y + 1, 300) },
    view
  )
  session:mapInput(
    { hostTap(letterboxed, "controls", "pointer_up", center.x + center.width / 2, center.y + 1, 300) },
    view
  )
  Assert.equal(#tapped, 1, "a tap at the drawn footer center maps through the shared record")
  local missed = session:mapInput({ { type = "pointer_down", x = 10, y = 10, pointerId = 301 } }, view)
  Assert.equal(#missed, 0, "a host press outside the centered content maps to no control")
end

function T.compact_parent_honors_safe_area_and_unfit_selects_no_controls()
  local Interface = requirePresent("safe-area compact fitting")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = sessionView(gridFixture())
  local offset = session:resolve(fittedMeasurement(340, 264, { x = 20, y = 12, width = 300, height = 240 }), view)
  local info = placementOf(offset, "information")
  local controls = placementOf(offset, "controls")
  Assert.equal(info.scale, 1, "a 300x240 safe area fits the compact parent at 1x")
  Assert.equal(info.frame.x, 42, "the parent centers inside the safe horizontal bounds")
  Assert.equal(info.frame.y, 36, "the parent centers inside the safe vertical bounds")
  Assert.equal(controls.frame.x, 42, "the safe-area footer shares the parent offset")
  Assert.equal(controls.frame.y, 36 + 168, "the safe-area footer stays below information")
  local tiny = session:resolve(fittedMeasurement(240, 200, { x = 20, y = 20, width = 200, height = 160 }), view)
  Assert.notNil(tiny, "an unfit display still resolves a plan")
  Assert.equal(#(tiny.panes or {}), 0, "an unfit display publishes no interactive panes")
  local mapped = session:mapInput({ { type = "pointer_down", x = 100, y = 80, pointerId = 302 } }, view)
  Assert.equal(#mapped, 0, "an unfit display exposes no active controls")
  for _, class in ipairs({ "dual", "wide", "tall" }) do
    local native = session:resolve(measurementFor(class), sessionView(gridFixture()))
    Assert.isNil(native.content.pokedexCompact, class .. " keeps native geometry without a compact record")
    Assert.notNil(native.panes, class .. " keeps its paired panes")
    Assert.equal(#native.panes, 2, class .. " keeps both native panes")
  end
end

-- Compact footers share one visible record: grid actions map at their
-- drawn rectangles, and the search footer keeps the native
-- reset/run/back order with left-to-right placement and native labels.
function T.compact_footer_buttons_carry_one_shared_visible_record()
  local Interface = requirePresent("single-record compact actions")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = sessionView(gridFixture())
  local plan = session:resolve(measurementFor("compact"), view)
  local compact = assert(plan.content.pokedexCompact, "the compact plan publishes its geometry record")
  local footer = assert(compact.footer, "the compact record carries its footer")
  Assert.isTrue(#footer.buttons >= 7, "the grid footer exposes every grid action")
  local seenIds = {}
  for _, button in ipairs(footer.buttons) do
    Assert.isTrue(button.enabled ~= nil, "footer action " .. button.id .. " declares its enablement")
    Assert.isTrue(
      button.labelRole ~= nil or button.iconRole ~= nil,
      "footer action " .. button.id .. " names its visible mark"
    )
    Assert.isTrue(seenIds[button.id] == nil, "footer action " .. button.id .. " appears once")
    seenIds[button.id] = true
    local tapped =
      session:mapInput({ hostTap(plan, "controls", "pointer_down", button.x + 1, button.y + 1, 400) }, view)
    session:mapInput({ hostTap(plan, "controls", "pointer_up", button.x + 1, button.y + 1, 400) }, view)
    if button.enabled == true then
      Assert.equal(#tapped, 1, "enabled footer action " .. button.id .. " maps at its drawn rectangle")
    else
      Assert.equal(#tapped, 0, "disabled footer action " .. button.id .. " maps to no command")
    end
  end
  local firstPage = sessionView(gridFixture())
  local firstPlan = session:resolve(measurementFor("compact"), firstPage)
  local firstCompact = assert(firstPlan.content.pokedexCompact, "the first page publishes its record")
  local prevButton = nil
  for _, button in ipairs(firstCompact.footer.buttons) do
    if button.id == "page-prev" then
      prevButton = button
    end
  end
  Assert.notNil(prevButton, "the grid footer exposes its previous-page action")
  Assert.isFalse(prevButton.enabled, "the previous-page action is disabled on page zero")
  local prevTap = session:mapInput(
    { hostTap(firstPlan, "controls", "pointer_down", prevButton.x + 1, prevButton.y + 1, 401) },
    firstPage
  )
  session:mapInput({ hostTap(firstPlan, "controls", "pointer_up", prevButton.x + 1, prevButton.y + 1, 401) }, firstPage)
  Assert.equal(#prevTap, 0, "the disabled previous-page action stays semantically inert")
  -- The same shared record covers the search footer: reset/run/back in
  -- native order, left-to-right, with native labels.
  local criteria = viewOn(stubView(), "search")
  criteria.search = { criteria = {}, focus = "order", previousColumn = "criteria" }
  local searchPlan = session:resolve(measurementFor("compact"), sessionView(criteria))
  local searchCompact = assert(searchPlan.content.pokedexCompact, "the search plan publishes its geometry record")
  local searchFooter = assert(searchCompact.footer, "the search record carries its footer")
  local searchButtons = assert(searchFooter.buttons, "the search footer carries its buttons")
  Assert.equal(#searchButtons, 3, "the search footer exposes the reset/run/back triple")
  Assert.equal(searchButtons[1].id, "search-reset", "the left search footer button resets")
  Assert.equal(searchButtons[2].id, "search-run", "the center search footer button runs")
  Assert.equal(searchButtons[3].id, "back", "the right search footer button goes back")
  Assert.isTrue(searchButtons[1].x < searchButtons[2].x, "reset sits left of run")
  Assert.isTrue(searchButtons[2].x < searchButtons[3].x, "run sits left of back")
  Assert.equal(searchButtons[1].labelRole, "search.button-reset", "reset paints its native label")
  Assert.equal(searchButtons[2].labelRole, "search.button-run", "run paints its native label")
  Assert.equal(searchButtons[3].labelRole, "search.button-back", "back paints its native label")
end

function T.compact_rows_stay_inside_the_information_pane()
  local Interface = requirePresent("bounded compact rows")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local search = gridFixture()
  search.page = "search"
  search.search = { criteria = {}, focus = "order", previousColumn = "criteria" }
  local plan = session:resolve(measurementFor("compact"), sessionView(search))
  local compact = assert(plan.content.pokedexCompact, "the search plan publishes its geometry record")
  Assert.isTrue(#compact.rows >= 7, "the search plan exposes every criterion row")
  for _, row in ipairs(compact.rows) do
    Assert.isTrue(row.enabled ~= nil, "search row declares its enablement")
    Assert.isTrue(row.rect.y + row.rect.height <= 168, "search row stays inside the 168px information pane")
    Assert.isTrue(
      row.labelRole ~= nil or row.iconRole ~= nil or row.valueRole ~= nil,
      "search row names its visible content"
    )
    local tapped = session:mapInput({
      hostTap(plan, "information", "pointer_down", row.rect.x + 1, row.rect.y + 1, 500),
    }, sessionView(search))
    session:mapInput(
      { hostTap(plan, "information", "pointer_up", row.rect.x + 1, row.rect.y + 1, 500) },
      sessionView(search)
    )
    if row.enabled == true then
      Assert.equal(#tapped, 1, "an enabled search row maps at its drawn rectangle")
    else
      Assert.equal(#tapped, 0, "a disabled search row maps to no command")
    end
  end
  local below = session:mapInput({ hostTap(plan, "information", "pointer_down", 20, 165, 501) }, sessionView(search))
  session:mapInput({ hostTap(plan, "information", "pointer_up", 20, 165, 501) }, sessionView(search))
  local covered = false
  for _, row in ipairs(compact.rows) do
    if 165 >= row.rect.y and 165 < row.rect.y + row.rect.height then
      covered = true
    end
  end
  if not covered then
    Assert.equal(#below, 0, "an information tap below every row maps to no command")
  end
end

function T.compact_disabled_editor_choice_row_maps_to_no_command()
  local Interface = requirePresent("disabled editor-choice inertness")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local search = viewOn(gridFixture(), "search")
  search.search = {
    criteria = {},
    focus = "area",
    previousColumn = "criteria",
    editor = {
      criterion = "area",
      kind = "area",
      focus = nil,
      options = { "unrestricted", "johto", "kanto", "unknown" },
      choices = {
        unrestricted = { enabled = true },
        johto = { enabled = true },
        kanto = { enabled = false },
        unknown = { enabled = true },
      },
    },
  }
  local plan = session:resolve(measurementFor("compact"), sessionView(search))
  local compact = assert(plan.content.pokedexCompact, "the editor plan publishes its geometry record")
  local locked, open = nil, nil
  for _, row in ipairs(compact.rows) do
    if type(row) == "table" and row.action == "editor-choice" then
      if row.value == "kanto" then
        locked = row
      elseif row.value == "johto" then
        open = row
      end
    end
  end
  Assert.notNil(locked, "the locked kanto scope stages its editor row")
  Assert.isFalse(locked.enabled, "the locked kanto scope stages disabled")
  Assert.notNil(open, "an unlocked scope stages its editor row")
  local lockedTap = session:mapInput(
    { hostTap(plan, "information", "pointer_down", locked.rect.x + 1, locked.rect.y + 1, 510) },
    sessionView(search)
  )
  session:mapInput(
    { hostTap(plan, "information", "pointer_up", locked.rect.x + 1, locked.rect.y + 1, 510) },
    sessionView(search)
  )
  Assert.equal(#lockedTap, 0, "a disabled editor-choice row maps to no command")
  local openTap = session:mapInput(
    { hostTap(plan, "information", "pointer_down", open.rect.x + 1, open.rect.y + 1, 511) },
    sessionView(search)
  )
  session:mapInput(
    { hostTap(plan, "information", "pointer_up", open.rect.x + 1, open.rect.y + 1, 511) },
    sessionView(search)
  )
  Assert.equal(#openTap, 1, "an enabled editor-choice row still maps at its drawn rectangle")
  Assert.equal(openTap[1].action, "editor-choice", "the enabled row keeps its editor choice")
  Assert.equal(openTap[1].value, "johto", "the enabled row keeps its own scope")
end

function T.events_without_a_known_pane_identity_map_to_no_command()
  local Interface = requirePresent("trusted pane identity mapping")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local view = stubView()
  local plan = session:resolve(measurementFor("wide"), sessionView(view))
  Assert.isNil(
    plan.mapInput({ type = "pointer_down", x = 30, y = 10 }, view, plan),
    "a pointer without pane identity maps to no command"
  )
  Assert.isNil(
    plan.mapInput({ type = "pointer_down", x = 30, y = 10, paneId = "unknown" }, view, plan),
    "a pointer with an unknown pane maps to no command"
  )
end

function T.menu_surface_slider_tracks_capture_the_same_endpoints_as_the_native_mapper()
  local Interface = requirePresent("native slider menu-surface slice")
  local MenuSurface = require("libs.ui.src.MenuSurface")
  local MenuGesture = require("libs.ui.src.MenuGesture")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local slider = viewOn(stubView(), "search")
  slider.search = {
    criteria = {},
    focus = "height",
    previousColumn = "criteria",
    editor = { criterion = "height", kind = "height", endpoint = "min" },
  }
  local plan = session:resolve(measurementFor("wide"), sessionView(slider))
  local nextPointer = 700
  local function realBegin(lx, ly)
    nextPointer = nextPointer + 1
    local mapped =
      session:mapInput({ hostTap(plan, "controls", "pointer_down", lx, ly, nextPointer) }, sessionView(slider))
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, nextPointer) }, sessionView(slider))
    return mapped
  end

  -- Test-local transcription of the native track hitboxes (upper track
  -- drives MAX, lower drives MIN), independent of the production
  -- tables: the recipe must admit exactly the points the real mapper
  -- captures, and capture the same endpoint.
  local surface = MenuSurface.build(
    { "controls" },
    MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "height-max",
          layer = "controls",
          hitRect = { x = 26, y = 46, width = 203, height = 27 },
          action = { kind = "slider", endpoint = "max" },
          gesture = "drag",
        }),
        MenuSurface.control({
          id = "height-min",
          layer = "controls",
          hitRect = { x = 26, y = 118, width = 203, height = 27 },
          action = { kind = "slider", endpoint = "min" },
          gesture = "drag",
        }),
      },
    })
  )
  for _, point in ipairs({
    { 52, 60 },
    { 128, 60 },
    { 204, 60 },
    { 52, 131 },
    { 204, 131 },
    { 26, 46 },
    { 228, 144 },
  }) do
    local real = realBegin(point[1], point[2])
    Assert.equal(#real, 1, "the real mapper captures this track point")
    local target = MenuSurface.hitTest(surface, point[1], point[2])
    Assert.notNil(target, "the recipe admits the same track point")
    Assert.equal("height-" .. target.action.endpoint, real[1].target, "both owners capture the same slider endpoint")
    local _, beginEvents = MenuGesture.down(nil, target, { pointerId = "p", x = point[1], y = point[2] })
    Assert.equal(#beginEvents, 1)
    Assert.equal(beginEvents[1].type, "begin")
    Assert.equal(beginEvents[1].x, point[1], "the drag edge carries the point the owner mapper converts")
  end
  for _, point in ipairs({ { 26, 45 }, { 100, 100 } }) do
    Assert.equal(#realBegin(point[1], point[2]), 0, "the real mapper captures nothing off-track")
    Assert.isNil(MenuSurface.hitTest(surface, point[1], point[2]), "the recipe admits nothing off-track")
  end

  -- The captured drag carries move/release coordinates for the owner's
  -- own conversion (the native mapper turns x204 into step 152).
  local track = MenuSurface.hitTest(surface, 128, 60)
  Assert.notNil(track)
  local capture, beginEvents = MenuGesture.down(nil, track, { pointerId = "p", x = 128, y = 60 })
  Assert.equal(beginEvents[1].type, "begin")
  local _, moveEvents = MenuGesture.move(capture, { pointerId = "p", x = 204, y = 60 })
  Assert.equal(moveEvents[1].type, "drag")
  Assert.equal(moveEvents[1].x, 204)
  local released, upEvents = MenuGesture.up(capture, nil, { pointerId = "p", x = 204, y = 60 })
  Assert.isNil(released)
  Assert.equal(upEvents[1].type, "dragEnd")
  Assert.equal(upEvents[1].x, 204)
  Assert.equal(realBegin(204, 60)[1].value, 152, "the real mapper converts the released x to the final step")

  -- Compact: build the recipe from the track rectangles the real
  -- compact plan publishes, and admit the same endpoints.
  local compactPlan = session:resolve(measurementFor("compact"), sessionView(slider))
  local compact = assert(compactPlan.content.pokedexCompact, "the compact plan publishes its geometry record")
  local compactElements = {}
  for _, trackRecord in ipairs(compact.sliders or {}) do
    compactElements[#compactElements + 1] = MenuSurface.control({
      id = trackRecord.target,
      layer = "controls",
      hitRect = trackRecord.rect,
      action = { kind = "slider", target = trackRecord.target },
      gesture = "drag",
    })
  end
  Assert.equal(#compactElements, 2, "the compact record carries both slider tracks")
  local compactSurface = MenuSurface.build({ "controls" }, MenuSurface.group({ children = compactElements }))
  for _, trackRecord in ipairs(compact.sliders) do
    local r = trackRecord.rect
    local center = MenuSurface.hitTest(compactSurface, r.x + math.floor(r.width / 2), r.y + math.floor(r.height / 2))
    Assert.notNil(center, "the compact track center hits")
    Assert.equal(center.action.target, trackRecord.target, "the compact endpoint agrees with the published record")
    Assert.isNil(
      MenuSurface.hitTest(compactSurface, r.x + r.width, r.y + r.height),
      "the compact far corner stays outside (half-open)"
    )
  end
end

-- Native compare, forms compare button, area region tabs and list grid
-- boundaries follow the source half-open hitboxes verbatim.
function T.native_controls_match_source_half_open_bounds()
  local Interface = requirePresent("native control bounds")
  local set = Interface.browser()
  local session = ApplicationPresentation.new(set)
  local nextPointer = 200
  local function tap(view, lx, ly)
    local plan = session:resolve(measurementFor("wide"), sessionView(view))
    nextPointer = nextPointer + 1
    local mapped =
      session:mapInput({ hostTap(plan, "controls", "pointer_down", lx, ly, nextPointer) }, sessionView(view))
    session:mapInput({ hostTap(plan, "controls", "pointer_up", lx, ly, nextPointer) }, sessionView(view))
    return mapped
  end
  local compare = viewOn(stubView(), "forms")
  compare.forms = {
    variants = {},
    row = 0,
    scrollbar = {},
    comparison = { indices = { 0, 1 }, activeSide = 0, facing = "front" },
  }
  local leftCycle = tap(compare, 60, 55)
  Assert.equal(#leftCycle, 1, "the left upper compare cycle maps")
  Assert.equal(leftCycle[1].action, "compare-cycle", "the left upper compare cycle action")
  Assert.equal(leftCycle[1].side, 0, "the left upper compare cycle side")
  Assert.equal(leftCycle[1].delta, -1, "the left upper compare cycle direction")
  local rightCycle = tap(compare, 190, 130)
  Assert.equal(#rightCycle, 1, "the right lower compare cycle maps")
  Assert.equal(rightCycle[1].side, 1, "the right lower compare cycle side")
  Assert.equal(rightCycle[1].delta, 1, "the right lower compare cycle direction")
  Assert.equal(#tap(compare, 71, 55), 0, "the exclusive compare cycle right edge stays inert")
  Assert.equal(#tap(compare, 60, 63), 0, "the exclusive compare cycle bottom edge stays inert")
  local flip = tap(compare, 60, 170)
  Assert.equal(flip[1].action, "compare-flip", "the bottom-left compare band flips")
  local back = tap(compare, 200, 170)
  Assert.equal(back[1].action, "compare-back", "the bottom-right compare band backs out")
  Assert.equal(#tap(compare, 100, 20), 0, "the transposed old side box stays inert")
  local leftSide = tap(compare, 60, 90)
  Assert.equal(leftSide[1].action, "compare-side", "the left picture zone selects its side")
  Assert.equal(leftSide[1].value, 0, "the left picture zone selects side zero")
  local rightSide = tap(compare, 200, 90)
  Assert.equal(rightSide[1].value, 1, "the right picture zone selects side one")

  local forms = viewOn(stubView(), "forms")
  forms.forms = { variants = {}, row = 0, scrollbar = {} }
  local compareButton = tap(forms, 200, 144)
  Assert.equal(#compareButton, 1, "the forms compare button maps")
  Assert.equal(compareButton[1].action, "compare", "the forms compare button opens comparison")
  Assert.equal(#tap(forms, 134, 134), 1, "the forms compare button open corner maps")
  Assert.equal(#tap(forms, 255, 154), 0, "the forms compare button exclusive corner stays inert")

  local area = viewOn(stubView(), "area")
  area.area = {}
  local johtoEdge = tap(area, 128, 24)
  Assert.equal(johtoEdge[1].value, "johto", "the johto tab includes its right/bottom edge")
  local kantoEdge = tap(area, 246, 24)
  Assert.equal(kantoEdge[1].value, "kanto", "the kanto tab includes its right/bottom edge")
  Assert.equal(#tap(area, 129, 24), 0, "the pixel past the johto tab stays inert")
  Assert.equal(#tap(area, 247, 24), 0, "the pixel past the kanto tab stays inert")

  local grid = viewOn(stubView(), "grid")
  local farSlot = tap(grid, 225, 122)
  Assert.equal(farSlot[1].action, "grid-slot", "the far grid corner selects a slot")
  Assert.equal(farSlot[1].value, 14, "the far grid corner selects the last slot")
  Assert.equal(#tap(grid, 226, 50), 0, "one pixel past the grid right edge stays inert")
  Assert.equal(#tap(grid, 100, 123), 0, "one pixel past the grid bottom edge stays inert")

  local types = {}
  for index = 0, 16 do
    types[#types + 1] = "type-" .. string.format("%02d", index)
  end
  types[#types + 1] = "unrestricted"
  local editor = viewOn(stubView(), "search")
  editor.search = {
    criteria = {},
    focus = "type",
    previousColumn = "criteria",
    editor = { criterion = "type", kind = "type", focus = nil, options = types },
  }
  Assert.equal(#tap(editor, 60, 47), 0, "a type editor right-edge gap stays inert")
  Assert.equal(#tap(editor, 31, 55), 0, "a type editor bottom-edge gap stays inert")
end

return { tests = T }
