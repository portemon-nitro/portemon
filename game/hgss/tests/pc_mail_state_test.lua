-- Mailbox list projection, fresh erased-stationery composition, and the
-- three-line MailView composer with its nested shared sentence editor.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local MailComposeState = require("game.hgss.src.pc.MailComposeState")
local MailboxScreenState = require("game.hgss.src.pc.MailboxScreenState")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local function letter(name)
  return {
    schema = "g4-mail-v2",
    type = 0,
    author = { trainerId = 222, name = name, gender = 0, language = 2, game = 7 },
    icons = { "CHIKORITA/f0", false, false },
    lines = {
      { template = "mail-template:2:4", words = { "1371", "1417" } },
      { template = "mail-template:3:1", words = { "1479", false } },
      false,
    },
  }
end

-- Faithful C01 double for the composer boundary.
local function fakeCatalog()
  return {
    template = function(_, bank, number)
      if bank == 0 and number == 0 then
        return { bank = 0, number = 0, wordCount = 2, tokens = {} }
      end
      return nil
    end,
    messageStatus = function(_, message)
      if type(message) ~= "table" or message.bank ~= 0 or message.number ~= 0 then
        return "invalid"
      end
      for _, id in ipairs(message.words) do
        if id ~= 0 and id ~= 1 and id ~= 65535 then
          return "invalid"
        end
      end
      if message.words[1] == 65535 or message.words[2] == 65535 then
        return "incomplete"
      end
      return "complete"
    end,
    expandMessage = function(_, message)
      return { { kind = "glyph", text = "w" .. tostring(message.words[1] % 4096) } }
    end,
  }
end

local function writeVisual(name)
  return { image = "assets/generated/pc/" .. name .. ".g4im", width = 64, height = 32, anchorX = 0, anchorY = 0 }
end

local function manifest()
  local stationery = {}
  for type = 0, 11 do
    local frames = {}
    for _ = 1, 14 do
      frames[#frames + 1] = writeVisual("stationery-" .. type .. "-highlight")
    end
    local controls = {
      { x = 24, y = 24, width = 208, height = 32 },
      { x = 24, y = 64, width = 208, height = 32 },
      { x = 24, y = 104, width = 208, height = 32 },
      { x = 24, y = 148, width = 64, height = 24 },
      { x = 160, y = 148, width = 64, height = 24 },
    }
    local highlights, hitMasks = {}, {}
    for _, control in ipairs(controls) do
      highlights[#highlights + 1] =
        { x = control.x, y = control.y, width = control.width, height = control.height, frames = frames }
      local rows = {}
      for _ = 1, control.height do
        rows[#rows + 1] = string.rep("1", control.width)
      end
      hitMasks[#hitMasks + 1] =
        { x = control.x, y = control.y, width = control.width, height = control.height, rows = rows }
    end
    stationery[type] = {
      itemKey = "MAIL_" .. type,
      background = writeVisual("stationery-" .. type),
      write = {
        background = writeVisual("stationery-" .. type .. "-write"),
        backdrop = writeVisual("stationery-" .. type .. "-backdrop"),
        highlights = highlights,
        hitMasks = hitMasks,
      },
    }
  end
  return {
    schema = "g4-pc-v5",
    mailbox = { background = {}, geometry = { visibleLetters = 10 }, pageSize = 10 },
    mail = { stationery = stationery, geometry = { iconSlots = 3 } },
    text = { banks = { [233] = { [0] = {}, [1] = {}, [2] = {}, [3] = {} } } },
    sequences = {},
  }
end

local function measurement()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "pc-mail-test:256x192",
  }
end

local function freshLetter()
  return {
    schema = "g4-mail-v2",
    type = 0,
    author = { trainerId = 222, name = "GOLD", gender = 0, language = 2, game = 7 },
    icons = { "CHIKORITA/f0", "TOTODILE/f0", false },
    lines = { false, false, false },
  }
end

-- Scripted shared-editor double: opens with the requested message,
-- answers takeResult after two updates with the scripted verdict, and
-- counts its fixed ticks to prove the once-per-tick stepping contract.
local function fakeEditor(script)
  local editor = {
    _ticks = 0,
    _request = nil,
    _result = script.result,
    _consumed = false,
    disposed = false,
    uiInput = "easy-chat",
  }
  function editor:open(request)
    self._request = request
    return self
  end
  function editor:updateFixed(_)
    self._ticks = self._ticks + 1
  end
  function editor:status()
    return { uiInput = "easy-chat", view = { mode = 2 }, preparing = false, presentation = { inputKey = "easy-chat" } }
  end
  function editor:takeResult()
    if self._ticks >= (script.resultAfter or 6) and not self._consumed then
      self._consumed = true
      return self._result
    end
    return nil
  end
  function editor:cancelPointerCapture() end
  function editor:dispose()
    self.disposed = true
  end
  return editor
end

local function composerOpts(overrides)
  local opts = {
    letter = freshLetter(),
    catalog = fakeCatalog(),
    openEasyChat = function(_)
      error("the composer test opens no editor without a script", 0)
    end,
    prepare = function(_)
      return true
    end,
    manifest = manifest(),
    measureDisplay = measurement,
    audio = { play = function() end },
    inputMode = "buttons",
    readNavigation = function()
      return { buttonsHeld = false }
    end,
  }
  for key, value in pairs(overrides or {}) do
    opts[key] = value
  end
  return opts
end

local function settle(compose)
  for _ = 1, 30 do
    compose:updateFixed({})
    local status = compose:status()
    if status.phase == "write" then
      return status
    end
  end
  error("the composer never settles into its write screen", 0)
end

local function openMailbox(slots, partyHasMembers, measure, createPartyPicker, mailActions)
  local values = {}
  for slot = 0, Mailbox.CAPACITY - 1 do
    values[slot + 1] = slots[slot] or false
  end
  local mailbox = Mailbox.new({ schema = Mailbox.SCHEMA, slots = values })
  return MailboxScreenState.new({
    mode = "mailbox",
    partyHasMembers = partyHasMembers,
    mailbox = mailbox,
    mailActions = mailActions or {
      preview = function() end,
      commit = function() end,
      revisionSnapshot = function()
        return {}
      end,
    },
    manifest = manifest(),
    itemCatalog = {
      item = function(_, key)
        return { icon = key, name = key }
      end,
    },
    measureDisplay = measure or measurement,
    audio = { play = function() end },
    charmap = CatalogFixture.CHARMAP,
    createPartyPicker = createPartyPicker or function()
      error("opening the list does not open a picker")
    end,
  }),
    mailbox
end

-- Taps one logical mailbox point through the fitted pane placement.
-- The press releases in its own tick pair so the presentation session's
-- pointer capture never swallows the next tap.
local function tapMailbox(state, logicalX, logicalY)
  local placement = assert(state:status().presentation.panes[1].placement, "the mailbox pane is placed")
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, logicalX, logicalY)
  state:updateFixed({ { type = "pointer_down", x = hostX, y = hostY } })
  state:updateFixed({ { type = "pointer_up", x = hostX, y = hostY } })
end

function T.mailbox_actions_follow_party_presence()
  local empty = openMailbox({ [0] = letter("MISTY") }, false)
  empty:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(empty:status().menuActions, { "read", "cancel" })
  empty:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(empty:status().action, "cancel", "empty Party action navigation ends at CANCEL")
  empty:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(empty:status().action, "cancel", "empty Party action navigation stays within the source list")
  empty:updateFixed({ { type = "navigate", direction = "up" } })
  empty:updateFixed({ { type = "confirm" } })
  Assert.equal(empty:status().viewMode, "read", "READ remains available with an empty Party")
  empty:updateFixed({ { type = "cancel" } })
  Assert.equal(empty:status().phase, "list", "the letter viewer returns to the list")
  empty:dispose()

  local nonempty = openMailbox({ [0] = letter("BROCK") }, true)
  nonempty:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(nonempty:status().menuActions, { "read", "erase", "give", "cancel" })
  nonempty:dispose()
end

-- The one fitted mailbox surface: one interactive native pane, scaled up into
-- the host inside complete outer frames.
---@param plan ApplicationPlan the resolved mailbox plan under assertion
---@param what string the mode the plan describes
local function assertFittedMailboxPlan(plan, what)
  Assert.equal(plan.inputKey, "mailbox", what .. " plans the mailbox surface")
  Assert.equal(#plan.panes, 1, what .. " draws on one native pane")
  local pane = plan.panes[1]
  Assert.equal(pane.id, "mailbox", what .. " keeps the mailbox pane identity")
  Assert.isTrue(pane.interactive, what .. " keeps the interaction pane")
  Assert.isTrue(
    pane.placement.logicalWidth == 256 and pane.placement.logicalHeight == 192,
    what .. " preserves the native logical surface"
  )
  Assert.isTrue(pane.placement.scale > 1, what .. " scales the native surface up instead of clipping it")
  Assert.isTrue(#plan.frames > 0, what .. " keeps the outer application frame")
end

-- A 16:9 host fits the same native 256x192 Mailbox surface for the list and
-- the read letter instead of drawing either at raw host origin.
function T.mailbox_presents_one_fitted_surface_in_every_mode()
  local display = {
    width = 1280,
    height = 720,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 1280, height = 720 },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "pc-mail-test:1280x720",
  }
  local state = openMailbox({ [0] = letter("MISTY") }, true, function()
    return display
  end)
  assertFittedMailboxPlan(state:status().presentation, "the list")

  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().viewMode, "read", "READ opens the letter")
  assertFittedMailboxPlan(state:status().presentation, "the read letter")
  state:dispose()
end

-- The parked give-target picker is a Party surface: it draws through the
-- shared party presenter while it owns the screen, draws nothing while its
-- icons are still preparing, and names its cause when preparation failed.
function T.parked_give_picker_draws_through_the_shared_party_presenter()
  local graphics = { push = function() end, pop = function() end }
  local presenter, icons, text = { drawPane = function() end }, { sentinel = "icons" }, { sentinel = "text" }
  local renders = 0
  local pickerStatus = { preparationState = "pending" }
  local plan
  plan = {
    inputKey = "party",
    panes = {},
    frames = {},
    content = {},
    mapInput = function()
      return nil
    end,
    render = function(borrowed, view, drawing)
      renders = renders + 1
      Assert.isTrue(borrowed.partyScreenRenderer == presenter, "the picker draws through the shared party presenter")
      Assert.isTrue(borrowed.graphics == graphics, "the picker borrows the host graphics namespace")
      Assert.isTrue(borrowed.icons == icons, "the picker borrows the shared mon icon provider")
      Assert.isTrue(borrowed.text == text, "the picker borrows the field text renderer")
      Assert.isTrue(view == pickerStatus, "the picker draws its own live snapshot")
      Assert.isTrue(drawing == plan, "the picker draws its own published plan")
    end,
  }
  pickerStatus.presentation = plan
  local picker = {
    updateFixed = function() end,
    takeIntent = function()
      return nil
    end,
    takeResult = function()
      return nil
    end,
    status = function()
      return pickerStatus
    end,
    dispose = function() end,
  }
  local state = openMailbox({ [0] = letter("MISTY") }, true, nil, function(role)
    Assert.equal(role, "stored", "a stored letter opens the picker in its give context")
    return picker
  end)
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "picker", "the GIVE action parks the give-target picker")
  local resources =
    { graphics = graphics, partyScreenRenderer = presenter, monIconProvider = icons, textRenderer = text }

  state:draw(resources)
  Assert.equal(renders, 0, "a picker with pending icons draws nothing")
  Assert.isNil(state:presentationPlan(), "a pending picker offers the host no outer frames")

  pickerStatus.preparationState = "failed"
  pickerStatus.preparationError = "party icon page missing"
  local ok, failure = pcall(function()
    state:draw(resources)
  end)
  Assert.isFalse(ok, "a failed picker preparation raises instead of drawing")
  Assert.isTrue(tostring(failure):find("party icon page missing", 1, true) ~= nil, "the failure names its cause")
  Assert.isNil(state:presentationPlan(), "a failed picker offers the host no outer frames")

  pickerStatus.preparationState = "ready"
  pickerStatus.preparationError = nil
  state:draw(resources)
  Assert.equal(renders, 1, "a ready picker draws its party plan once")
  Assert.isTrue(state:presentationPlan() == plan, "the host decorates the plan the picker drew")
  state:dispose()
end

function T.mailbox_mode_requires_party_presence_snapshot()
  local slots = { [0] = letter("MISTY") }
  local ok, err = pcall(function()
    openMailbox(slots)
  end)
  Assert.isFalse(ok, "mailbox mode requires Party presence at construction")
  Assert.isTrue(tostring(err):find("partyHasMembers", 1, true) ~= nil)
end

function T.sparse_list_rows_retain_their_source_slots_and_read_view_is_copy_only()
  -- Retail pages slice the compacted mail order, so slots 0, 4, and 19
  -- all sit on page zero at inputs 0, 1, and 2.
  local state, mailbox = openMailbox({ [0] = letter("MISTY"), [4] = letter("BROCK"), [19] = letter("DAWN") }, true)
  local status = state:status()
  Assert.equal(status.page, 0)
  Assert.equal(status.lastPage, 0, "three compacted letters fit one page")
  Assert.deepEqual(status.visibleSlots, { 0, 4, 19 }, "page zero holds the compacted occupied slots")
  Assert.deepEqual(
    { status.rows[1].input, status.rows[2].input, status.rows[3].input },
    { 0, 1, 2 },
    "rows carry their compacted page inputs, not persistent slot offsets"
  )
  Assert.equal(status.selectedSlot, 0, "initial focus is the first occupied persistent slot")
  Assert.equal(status.cursorInput, 0, "the grid cursor starts at input zero")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().selectedSlot, 19, "down walks the positional grid onto the third compacted letter")

  local before = mailbox:capture()
  local projected = status.rows[1].letter
  projected.author.name = "CHANGED"
  Assert.deepEqual(mailbox:capture(), before, "editing a projected read value cannot mutate the owner")
  local revision = mailbox:revision()
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "action", "confirm opens the Mailbox action pane")
  state:updateFixed({ { type = "confirm" } })
  local viewer = state:status()
  Assert.equal(viewer.viewMode, "read", "the first action opens the authored letter")
  Assert.deepEqual(viewer.letter.lines, letter("DAWN").lines, "reading follows the selected persistent slot")
  Assert.deepEqual(viewer.icons, { { iconKey = "CHIKORITA/f0" } }, "the read view carries stored icon selectors")
  viewer.letter.author.name = "EDITED"
  Assert.deepEqual(mailbox:get(0).author.name, "MISTY", "the read projection is copied from the owner")
  Assert.equal(mailbox:revision(), revision, "reading does not publish a mailbox revision")
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:status().phase, "list", "backing out of the viewer returns to the list")
  Assert.equal(state:status().selectedSlot, 19, "closing the letter restores the grid cursor to its cell")
  state:updateFixed({ { type = "cancel" } })
  Assert.isNil(state:result(), "quit plays the sprite-3 flash before reporting closed")
  Assert.isTrue(state:isActive(), "the list stays active while the quit flash runs")
  for _ = 1, 6 do
    state:updateFixed({})
  end
  Assert.isNil(state:result(), "the seven-call palette flash has not completed at six ticks")
  state:updateFixed({})
  Assert.equal(state:result().kind, "closed", "the palette flash completes on its seventh call")
  state:dispose()
end

-- The retail grid cursor is purely positional: it walks onto empty
-- cells, pages when pushed past a column edge, keeps its input across
-- page turns, and returns from CLOSE to the row it entered from.
function T.retail_grid_cursor_pages_compacts_and_returns_from_close()
  -- Only high persistent slots occupied: both letters compact to page zero.
  local packed, _ = openMailbox({ [10] = letter("MISTY"), [11] = letter("BROCK") }, true)
  local packedStatus = packed:status()
  Assert.equal(packedStatus.page, 0, "letters in slots 10-11 open on page zero")
  Assert.equal(packedStatus.lastPage, 0)
  Assert.deepEqual(packedStatus.visibleSlots, { 10, 11 })
  Assert.equal(packedStatus.selectedSlot, 10)
  Assert.equal(packedStatus.cursorInput, 0)
  packed:dispose()

  -- Sparse occupancy: the cursor traverses empty cells positionally.
  local sparse = openMailbox({ [0] = letter("MISTY"), [9] = letter("BROCK") }, true)
  sparse:updateFixed({ { type = "navigate", direction = "down" } })
  sparse:updateFixed({ { type = "navigate", direction = "down" } })
  local traversing = sparse:status()
  Assert.equal(traversing.cursorInput, 4, "down twice from input 0 parks on input 4")
  Assert.isNil(traversing.selectedSlot, "an empty cell selects nothing")
  sparse:updateFixed({ { type = "confirm" } })
  Assert.equal(sparse:status().phase, "list", "confirming an empty cell is a no-op")
  -- Touching an empty cell (input 5; slot 9 compacted onto input 1)
  -- moves the cursor there and opens nothing.
  tapMailbox(sparse, 192, 80)
  local touched = sparse:status()
  Assert.equal(touched.cursorInput, 5, "touch moves the cursor onto the empty cell")
  Assert.equal(touched.phase, "list", "touching empty mail opens no action pane")
  sparse:dispose()

  -- Edge paging and cursor preservation across pages, with eleven letters.
  local slots = {}
  for slot = 0, 10 do
    slots[slot] = letter("T" .. slot)
  end
  local paged = openMailbox(slots, true)
  Assert.equal(paged:status().lastPage, 1)
  paged:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(paged:status().cursorInput, 1)
  paged:updateFixed({ { type = "navigate", direction = "right" } })
  local flipped = paged:status()
  Assert.equal(flipped.page, 1, "pushing right at the right column flips the page")
  Assert.equal(flipped.cursorInput, 1, "the cursor input survives the page flip")
  Assert.isNil(flipped.selectedSlot, "page two holds its only letter at input 0")
  paged:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(paged:status().page, 1, "left from input 1 only moves the cursor to input 0")
  Assert.equal(paged:status().cursorInput, 0)
  paged:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(paged:status().page, 0, "pushing left at the left column flips back")
  -- D-pad paging also answers held repeats; cursor moves do not.
  paged:updateFixed({ { type = "navigate", direction = "right" } })
  paged:updateFixed({ { type = "navigate", direction = "right", ["repeat"] = true } })
  Assert.equal(paged:status().page, 1, "a held repeat still edge-pages")
  Assert.equal(paged:status().cursorInput, 1, "a held repeat never moves the cursor")
  paged:updateFixed({ { type = "navigate", direction = "down", ["repeat"] = true } })
  Assert.equal(paged:status().cursorInput, 1, "held down repeats do not move the cursor")
  paged:dispose()

  -- Touching a page arrow at the end of a single page is inert.
  local single = openMailbox({ [0] = letter("MISTY") }, true)
  for _ = 1, 5 do
    single:updateFixed({ { type = "navigate", direction = "down" } })
  end
  Assert.equal(single:status().cursorInput, 10, "the cursor parks on CLOSE")
  tapMailbox(single, 56, 176)
  Assert.equal(single:status().cursorInput, 10, "a dead page arrow never resets the cursor")
  Assert.equal(single:status().page, 0)
  single:dispose()

  -- Up from CLOSE returns to the row the cursor entered CLOSE from.
  local full = {}
  for slot = 0, 9 do
    full[slot] = letter("T" .. slot)
  end
  local returning = openMailbox(full, true)
  for _ = 1, 4 do
    returning:updateFixed({ { type = "navigate", direction = "down" } })
  end
  returning:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(returning:status().cursorInput, 9)
  returning:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(returning:status().cursorInput, 10)
  returning:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(returning:status().cursorInput, 9, "up from CLOSE returns to input 9, the entry row")
  Assert.equal(returning:status().selectedSlot, 9)
  returning:dispose()
end

-- The embedded viewer ignores the d-pad and closes only on its CLOSE
-- rectangle; the standalone read closes on any fresh key.
function T.embedded_viewer_closes_only_on_its_close_rectangle()
  local state = openMailbox({ [0] = letter("MISTY"), [4] = letter("BROCK") }, true)
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().viewMode, "read")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().phase, "viewer", "d-pad input behind the letter does nothing")
  Assert.equal(state:status().cursorInput, 0, "the list cursor does not move behind the letter")
  tapMailbox(state, 30, 30)
  Assert.equal(state:status().phase, "viewer", "a touch outside CLOSE does not close the letter")
  tapMailbox(state, 220, 176)
  Assert.equal(state:status().phase, "list", "touching CLOSE returns to the list")
  Assert.equal(state:status().selectedSlot, 0, "the cell cursor is restored after the letter")
  state:dispose()

  local standalone = MailboxScreenState.new({
    mode = "read",
    letter = letter("MISTY"),
    manifest = manifest(),
    measureDisplay = measurement,
    audio = { play = function() end },
  })
  standalone:updateFixed({ { type = "navigate", direction = "down" } })
  for _ = 1, 7 do
    standalone:updateFixed({})
  end
  Assert.equal(standalone:result().kind, "closed", "any fresh key closes the standalone read")
  standalone:dispose()
end

-- The erase confirmation prompt carries the source YES/NO cursor:
-- up/down toggle it, left/right ignore it, and A on NO declines.
function T.erase_confirmation_cursor_toggles_and_no_declines()
  local commits = {}
  local state = openMailbox({ [0] = letter("MISTY") }, true, nil, nil, {
    preview = function(_, request)
      return { kind = "confirm", token = 1, request = request, letter = letter("MISTY"), itemKey = "MAIL_0", operation = "erase" }
    end,
    commit = function(_, intent, confirmation)
      commits[#commits + 1] = { intent = intent, confirmation = confirmation }
      return { kind = "changed", outcome = "returned", itemKey = "MAIL_0" }
    end,
    revisionSnapshot = function()
      return { mailboxRevision = 0, partyRevision = 0, bagRevision = 0 }
    end,
  })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().action, "erase")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "confirm")
  Assert.equal(state:status().yesNoCursor, "yes", "the prompt starts on YES")
  state:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(state:status().yesNoCursor, "yes", "left never toggles the prompt cursor")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().yesNoCursor, "no", "down toggles the prompt cursor")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "action", "answering NO returns to the action menu")
  Assert.equal(#commits, 1)
  Assert.isFalse(commits[1].confirmation, "answering NO declines without erasing")
  state:dispose()
end

function T.composer_starts_blank_and_gates_input_behind_its_entry_fade()
  local compose = MailComposeState.new(composerOpts())
  local status = compose:status()
  Assert.equal(status.preparing, true, "the composer polls its preparation first")
  compose:updateFixed({ { type = "confirm" } })
  status = compose:status()
  Assert.equal(status.phase, "enter", "readiness stages the entry fade")
  Assert.equal(status.fadeCoefficient, 16, "the entry fade starts at full black")
  compose:updateFixed({ { type = "confirm" } })
  Assert.equal(compose:status().phase, "enter", "input stays withheld through the entry fade")
  local settledStatus = settle(compose)
  Assert.equal(settledStatus.phase, "write")
  Assert.equal(settledStatus.stationeryType, 0)
  Assert.deepEqual(settledStatus.author.name, "GOLD", "the draft keeps its detached author")
  Assert.deepEqual(settledStatus.icons, { "CHIKORITA/f0", "TOTODILE/f0", false })
  for index = 1, 3 do
    Assert.isFalse(settledStatus.lines[index], "fresh line " .. index .. " starts blank")
  end
  Assert.equal(settledStatus.presentation.inputKey, "mail-view", "the write screen plans its native view")
  compose:dispose()
end

function T.preparation_failure_reports_without_a_result_or_custody_change()
  local compose = MailComposeState.new(composerOpts({
    prepare = function(_)
      return false, "mailbox image missing at boom"
    end,
  }))
  for _ = 1, 5 do
    compose:updateFixed({ { type = "confirm" } })
  end
  local status = compose:status()
  Assert.equal(status.preparing, true, "failed preparation keeps polling")
  Assert.equal(status.preparationError, "mailbox image missing at boom", "failures carry their cause")
  Assert.isNil(compose:takeResult(), "failed preparation publishes no result")
  compose:dispose()
end

function T.accepted_sentence_initializes_only_its_line_and_cancel_preserves_it()
  local editor = fakeEditor({
    result = {
      cancelled = false,
      changed = false,
      inputMode = "buttons",
      message = { bank = 0, number = 0, words = { 0, 1 } },
    },
  })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(request)
      Assert.equal(request.mode, 2, "the letter sentence editor opens the shared sentence mode")
      Assert.equal(request.promptId, 0, "sentence editing carries no prompt")
      Assert.isFalse(request.alwaysConfirm, "sentence editing never forces confirmation")
      Assert.deepEqual(
        request.message,
        { bank = 3, number = 0, words = { 65535, 65535 } },
        "blank lines start at bank 3/message 0"
      )
      return editor
    end,
  }))
  settle(compose)
  Assert.equal(editor._ticks, 0, "the nested editor owns its ticks only after its own fade")
  compose:updateFixed({ { type = "confirm" } })
  for _ = 1, 30 do
    compose:updateFixed({})
    if compose:status().child ~= nil then
      break
    end
  end
  local editing = compose:status()
  Assert.notNil(editing.child, "selecting a line parks the draft and opens the shared editor")
  Assert.equal(editing.uiInput, "easy-chat", "the nested editor profile routes while it owns input")
  Assert.equal(editing.presentation.inputKey, "easy-chat", "the shared editor plan routes while the child is pending")
  for _ = 1, 4 do
    compose:updateFixed({})
  end
  Assert.equal(editor._ticks, 4, "the composer steps the pending child exactly once per fixed tick")
  for _ = 1, 30 do
    compose:updateFixed({})
    if compose:status().child == nil then
      break
    end
  end
  local accepted = compose:status()
  Assert.isNil(accepted.child, "the accepted sentence disposes its editor exactly once")
  Assert.isTrue(editor.disposed, "the finished editor releases")
  Assert.deepEqual(
    accepted.lines[1],
    { template = "mail-template:0:0", words = { "0", "1" } },
    "accepted-but-unchanged still initializes the blank line"
  )
  Assert.isFalse(accepted.lines[2], "untouched line two stays blank")
  Assert.isFalse(accepted.lines[3], "untouched line three stays blank")
  compose:dispose()
end

function T.cancelled_sentence_preserves_its_line_exactly()
  local editor = fakeEditor({ result = { cancelled = true, changed = false, inputMode = "touch" } })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
  }))
  settle(compose)
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  compose:updateFixed({ { type = "confirm" } })
  for _ = 1, 40 do
    compose:updateFixed({})
    if compose:status().child == nil and compose:status().phase == "write" then
      break
    end
  end
  local resumed = compose:status()
  Assert.isFalse(resumed.lines[2], "cancelling the sentence leaves the selected line exactly blank")
  Assert.equal(resumed.inputMode, "touch", "the composer retains the result modality")
  compose:dispose()
end

function T.all_blank_submit_warns_and_quit_confirms_then_reports_once()
  local compose = MailComposeState.new(composerOpts())
  settle(compose)
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(compose:status().focusPos, 3, "three downs reach the button row")
  compose:updateFixed({ { type = "confirm" } })
  local warned = compose:status()
  Assert.isTrue(warned.warning, "the all-blank letter warns instead of submitting")
  Assert.isTrue(warned.modal, "the warning modals the draft")
  compose:updateFixed({ { type = "confirm" } })
  Assert.isFalse(compose:status().warning, "dismissing the warning keeps the draft")
  Assert.isNil(compose:takeResult(), "the warning publishes no result")

  compose:updateFixed({ { type = "cancel" } })
  local quit = compose:status()
  Assert.notNil(quit.quit, "quitting the letter asks its source confirmation")
  Assert.equal(quit.quit.cursor, "yes", "the quit prompt starts on YES")
  compose:updateFixed({ { type = "cancel" } })
  local resumed = compose:status()
  Assert.isNil(resumed.quit, "declining quit resumes the exact draft")
  Assert.equal(resumed.phase, "write")
  compose:updateFixed({ { type = "cancel" } })
  for _ = 1, 6 do
    compose:updateFixed({ { type = "navigate", direction = "down" } })
  end
  compose:updateFixed({ { type = "confirm" } })
  local result = nil
  for _ = 1, 20 do
    compose:updateFixed({})
    result = compose:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.deepEqual(result, { kind = "cancelled", inputMode = "buttons" }, "quit reports its one-shot result")
  Assert.isNil(compose:takeResult(), "results drain exactly once")
  compose:dispose()
end

function T.quit_touch_answers_the_drawn_yes_no_pair()
  -- Hitboxes are the source YesNoPrompt buttons: YES (192,80,48x32),
  -- NO (192,112,48x32). The boundary row y110 still belongs to YES and
  -- y130 to NO; x191 is outside both.
  local YES_CENTER = { x = 216, y = 92 }
  local NO_CENTER = { x = 216, y = 116 }
  local function tap(compose, point)
    compose:updateFixed({ { type = "pointer_down", x = point.x, y = point.y } })
  end
  local compose = MailComposeState.new(composerOpts())
  settle(compose)
  compose:updateFixed({ { type = "cancel" } })
  Assert.notNil(compose:status().quit, "quitting the letter asks its confirmation")
  -- Tapping the visible NO label resumes writing with the draft intact
  -- instead of discarding it or ignoring the press.
  tap(compose, NO_CENTER)
  local resumed = compose:status()
  Assert.isNil(resumed.quit, "tapping NO dismisses the quit prompt")
  Assert.equal(resumed.phase, "write", "tapping NO returns to the write screen")
  Assert.isNil(compose:takeResult(), "declining quit publishes no result")
  Assert.equal(resumed.inputMode, "touch", "the answering touch switches modality")
  -- A touch that misses both YES and NO is consumed by the modal and
  -- never reaches the write controls behind it.
  compose:updateFixed({ { type = "cancel" } })
  Assert.notNil(compose:status().quit, "the quit prompt reopens")
  compose:updateFixed({ { type = "pointer_down", x = 192, y = 160 } })
  Assert.notNil(compose:status().quit, "the write-screen Cancel mask stays inactive behind the modal")
  Assert.equal(compose:status().phase, "quit", "a masked touch never exits the modal")
  -- Boundary taps: the lower edge of YES still answers YES territory is
  -- avoided here by resuming through NO's lower rows first.
  tap(compose, { x = 216, y = 130 })
  Assert.equal(compose:status().phase, "write", "a tap in NO's lower rows resumes writing")
  compose:updateFixed({ { type = "cancel" } })
  compose:updateFixed({ { type = "pointer_down", x = 191, y = 92 } })
  Assert.notNil(compose:status().quit, "a tap just left of YES is outside the prompt")
  -- Tapping the visible YES label discards the draft with one result.
  tap(compose, YES_CENTER)
  local result = nil
  for _ = 1, 20 do
    compose:updateFixed({})
    result = compose:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.deepEqual(result, { kind = "cancelled", inputMode = "touch" }, "tapping YES quits with its one-shot result")
  Assert.isNil(compose:takeResult(), "results drain exactly once")
  compose:dispose()
end

function T.complete_letter_submits_once_after_its_exit_fade()
  local editor = fakeEditor({
    result = {
      cancelled = false,
      changed = true,
      inputMode = "buttons",
      message = { bank = 0, number = 0, words = { 0, 1 } },
    },
  })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
  }))
  settle(compose)
  compose:updateFixed({ { type = "confirm" } })
  for _ = 1, 40 do
    compose:updateFixed({})
    if compose:status().child == nil and compose:status().phase == "write" then
      break
    end
  end
  Assert.isTrue(compose:status().lines[1] ~= false, "the accepted sentence initializes its line")
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  compose:updateFixed({ { type = "confirm" } })
  Assert.isNil(compose:takeResult(), "the result stays withheld through the exit fade")
  local result = nil
  for _ = 1, 20 do
    compose:updateFixed({})
    result = compose:takeResult()
    if result ~= nil then
      break
    end
  end
  Assert.equal(result.kind, "submitted")
  Assert.equal(result.inputMode, "buttons")
  Assert.equal(result.letter.schema, "g4-mail-v2", "submitted letters carry the current schema")
  Assert.deepEqual(result.letter.lines[1], { template = "mail-template:0:0", words = { "0", "1" } })
  Assert.isFalse(result.letter.lines[2], "blank slots persist as false")
  result.letter.lines[1].words[1] = "MUTATED"
  Assert.equal(compose:status().lines[1].words[1], "0", "submitted results detach from the live draft")
  Assert.isNil(compose:takeResult(), "submitted results drain exactly once")
  compose:dispose()
end

function T.touch_switches_modality_and_activates_while_keys_switch_back()
  local editor = fakeEditor({
    result = {
      cancelled = false,
      changed = true,
      inputMode = "touch",
      message = { bank = 0, number = 0, words = { 1, 0 } },
    },
  })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
    readNavigation = function()
      return { buttonsHeld = false }
    end,
  }))
  settle(compose)
  Assert.equal(compose:status().inputMode, "buttons")
  -- A buttons-mode touch both switches modality and activates its
  -- control in the same source input step.
  compose:updateFixed({ { type = "pointer_down", x = 100, y = 40 } })
  for _ = 1, 40 do
    compose:updateFixed({})
    if compose:status().child == nil and compose:status().phase == "write" then
      break
    end
  end
  local touched = compose:status()
  Assert.equal(touched.inputMode, "touch", "the activating touch switches modality")
  Assert.isTrue(touched.lines[1] ~= false, "the same touch activates the tapped line")
  -- Releasing the touch, then a key with no held touch switches back
  -- to buttons and is consumed.
  compose:updateFixed({ { type = "pointer_up" } })
  compose:updateFixed({ { type = "confirm" } })
  Assert.equal(compose:status().inputMode, "buttons", "the unconsumed key switches modality back")
  compose:dispose()
end

function T.held_touch_is_not_another_new_tap()
  local editor = fakeEditor({
    result = {
      cancelled = false,
      changed = true,
      inputMode = "touch",
      message = { bank = 0, number = 0, words = { 1, 0 } },
    },
  })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
    inputMode = "touch",
  }))
  settle(compose)
  compose:updateFixed({ { type = "pointer_down", x = 100, y = 40 } })
  for _ = 1, 40 do
    compose:updateFixed({})
    if compose:status().child == nil and compose:status().phase == "write" then
      break
    end
  end
  Assert.isTrue(compose:status().lines[1] ~= false, "the new tap activates line one")
  local ticks = editor._ticks
  for _ = 1, 5 do
    compose:updateFixed({})
  end
  Assert.isTrue(compose:status().lines[2] == false, "the held touch opens no second line")
  Assert.isTrue(editor._ticks >= ticks, "the composer keeps stepping its settled child")
  compose:updateFixed({ { type = "pointer_up" } })
  compose:dispose()
end

-- Start homes the keyboard cursor to Confirm and plays the select cue
-- only: submitting still takes pressing A on Confirm afterwards.
function T.start_button_homes_to_confirm_without_submitting()
  local compose = MailComposeState.new(composerOpts())
  settle(compose)
  compose:updateFixed({ { type = "navigate", direction = "start" } })
  local homed = compose:status()
  Assert.equal(homed.phase, "write", "Start never submits or leaves the write screen")
  Assert.equal(homed.focusPos, 3, "Start parks the cursor on Confirm")
  Assert.isFalse(homed.warning, "Start on a blank letter opens no warning")
  Assert.isNil(compose:takeResult(), "Start publishes no result")
  compose:updateFixed({ { type = "confirm" } })
  Assert.isTrue(compose:status().warning, "A on the homed Confirm warns on the blank letter")
  compose:dispose()
end

-- Touching a line reseeds the keyboard cursor on that line, and the
-- all-blank warning adopts the dismissing input's modality.
function T.touch_line_reseeds_focus_and_warning_adopts_modality()
  local editor = fakeEditor({
    result = { cancelled = true, changed = false, inputMode = "touch" },
  })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
  }))
  settle(compose)
  -- Touch line two (its mask spans y64-96); after the cancelled edit the
  -- keyboard cursor sits on line two.
  compose:updateFixed({ { type = "pointer_down", x = 100, y = 80 } })
  for _ = 1, 40 do
    compose:updateFixed({})
    if compose:status().child == nil and compose:status().phase == "write" then
      break
    end
  end
  Assert.equal(compose:status().focusPos, 1, "touching line two reseeds the cursor there")
  -- Blank Confirm by touch warns; a touch dismissal resumes in touch
  -- modality with the pulse reset.
  compose:updateFixed({ { type = "pointer_up" } })
  compose:updateFixed({ { type = "pointer_down", x = 56, y = 160 } })
  Assert.isTrue(compose:status().warning, "touching Confirm on a blank letter warns")
  compose:updateFixed({ { type = "pointer_down", x = 128, y = 40 } })
  local dismissed = compose:status()
  Assert.isFalse(dismissed.warning, "a touch dismisses the warning")
  Assert.equal(dismissed.inputMode, "touch", "the dismissal adopts touch modality")
  Assert.equal(dismissed.pulseLevel, 0, "the dismissal resets the pulse")
  compose:dispose()
end

-- The quit prompt toggles only on up/down, resets the pulse on entry,
-- and a key answer returns the composer to buttons modality.
function T.quit_prompt_toggles_only_vertically_and_keys_adopt_buttons()
  local compose = MailComposeState.new(composerOpts({ inputMode = "touch" }))
  settle(compose)
  compose:updateFixed({ { type = "pointer_down", x = 192, y = 160 } })
  Assert.notNil(compose:status().quit, "touching Cancel opens the quit prompt")
  Assert.equal(compose:status().pulseLevel, 0, "opening quit resets the pulse")
  compose:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(compose:status().quit.cursor, "yes", "left never toggles the quit cursor")
  compose:updateFixed({ { type = "navigate", direction = "start" } })
  Assert.equal(compose:status().quit.cursor, "yes", "Start never toggles the quit cursor")
  compose:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(compose:status().quit.cursor, "no", "down toggles the quit cursor")
  compose:updateFixed({ { type = "confirm" } })
  local resumed = compose:status()
  Assert.equal(resumed.phase, "write", "answering NO by key resumes writing")
  Assert.equal(resumed.inputMode, "buttons", "a key answer adopts buttons modality")
  compose:dispose()
end

-- A child whose dispose throws must not strand the composer behind a
-- nil child: it recovers to preparation with the draft intact.
function T.child_dispose_failure_recovers_instead_of_stranding_the_composer()
  local editor = fakeEditor({
    result = {
      cancelled = false,
      changed = true,
      inputMode = "buttons",
      message = { bank = 0, number = 0, words = { 0, 1 } },
    },
  })
  editor.dispose = function(self)
    self.disposed = true
    error("editor release failed", 0)
  end
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
  }))
  settle(compose)
  compose:updateFixed({ { type = "confirm" } })
  local failure = nil
  for _ = 1, 40 do
    local ok, err = pcall(function()
      compose:updateFixed({})
    end)
    if not ok then
      failure = err
      break
    end
    if compose:status().child == nil and compose:status().phase == "write" then
      break
    end
  end
  Assert.isTrue(failure ~= nil and tostring(failure):find("editor release failed", 1, true) ~= nil,
    "the dispose failure surfaces once")
  for _ = 1, 30 do
    compose:updateFixed({})
    if compose:status().phase == "write" then
      break
    end
  end
  Assert.equal(compose:status().phase, "write", "the composer recovers to its write screen")
  compose:dispose()
end

function T.disposal_releases_the_pending_child_exactly_once()
  local editor = fakeEditor({
    result = {
      cancelled = false,
      changed = true,
      inputMode = "buttons",
      message = { bank = 0, number = 0, words = { 0, 1 } },
    },
  })
  local compose = MailComposeState.new(composerOpts({
    openEasyChat = function(_)
      return editor
    end,
  }))
  settle(compose)
  compose:updateFixed({ { type = "confirm" } })
  for _ = 1, 30 do
    compose:updateFixed({})
    if compose:status().child ~= nil then
      break
    end
  end
  Assert.notNil(compose:status().child, "the line edit parks the draft behind its child")
  compose:dispose()
  Assert.isTrue(editor.disposed, "teardown disposes the pending child exactly once")
  compose:dispose()
  Assert.isTrue(editor.disposed, "disposal stays idempotent")
end

-- The erased follow-up opens the same fresh three-line composer the Bag
-- and Party entries use: the current author, three blank lines, and the
-- current icon snapshot instead of the erased values.
function T.hold_erased_mail_follow_up_composes_fresh_and_stored_give_moves_unchanged()
  local cues = {}
  local values = {}
  for slot = 0, Mailbox.CAPACITY - 1 do
    values[slot + 1] = slot == 0 and letter("MISTY") or false
  end
  local mailbox = Mailbox.new({ schema = Mailbox.SCHEMA, slots = values })
  local committed = {}
  local fakeActions = {
    revisionSnapshot = function()
      return { mailboxRevision = 0, partyRevision = 0, bagRevision = 0 }
    end,
    previewComposition = function(_, request)
      assert(request.targetSlot == 3, "composition preflights its picker recipient")
      assert(request.itemKey == "MAIL_0", "composition consumes the erased stationery")
      assert(request.partyRevision == 0 and request.bagRevision == 0, "composition carries live revisions")
      if request.confirmed ~= true then
        return { kind = "needs_confirmation", before = { heldItem = "NONE", form = 0, maxHp = 10 } }
      end
      return { kind = "ready", stationeryType = 0, before = { heldItem = "NONE", form = 0, maxHp = 10 } }
    end,
    preview = function(_, request)
      if request.kind == "eraseMailboxMessage" then
        return {
          kind = "confirm",
          token = 1,
          request = request,
          letter = letter("MISTY"),
          itemKey = "MAIL_0",
          operation = "erase",
        }
      end
      assert(request.kind == "composeGiveMail", "the hold follow-up previews its composed custody change")
      assert(request.targetSlot == 3, "composition carries the picker recipient")
      assert(request.itemKey == "MAIL_0", "composition consumes the erased stationery")
      return {
        kind = "ready",
        token = 2,
        request = request,
        letter = request.letter,
        itemKey = request.itemKey,
        operation = "compose",
      }
    end,
    commit = function(_, intent, confirmation)
      committed[#committed + 1] = { intent = intent, confirmation = confirmation }
      if confirmation == false then
        return { kind = "refused", reason = "declined" }
      end
      if intent.operation == "erase" then
        return { kind = "changed", outcome = "returned", itemKey = "MAIL_0" }
      end
      return {
        kind = "changed",
        outcome = "given",
        targetSlot = intent.request.targetSlot,
        before = { heldItem = "NONE", form = 0, maxHp = 10 },
        after = { heldItem = "MAIL_0", form = 0, maxHp = 10 },
        itemKey = "MAIL_0",
      }
    end,
  }
  local pickerSelected, pickerConfirmed, pickerCancelled, completions = false, false, false, {}
  local picker = {
    updateFixed = function() end,
    takeIntent = function(self)
      if not pickerSelected then
        pickerSelected = true
        return { kind = "give", slot = 3, partyRevision = 0, bagRevision = 0, item = "MAIL_0" }
      end
      if not pickerConfirmed then
        pickerConfirmed = true
        return { kind = "give", slot = 3, partyRevision = 0, bagRevision = 0, item = "MAIL_0", confirmed = true }
      end
      return nil
    end,
    takeResult = function()
      if pickerCancelled then
        pickerCancelled = false
        return { kind = "cancelled" }
      end
      return nil
    end,
    completeAction = function(_, outcome)
      completions[#completions + 1] = outcome
    end,
    dispose = function() end,
    cancelPointerCapture = function() end,
    draw = function() end,
  }
  local mons = {
    partyMon = function(_, slot)
      assert(slot == 3, "feedback names the composed recipient")
      return { nickname = "ABRA", heldItem = "MAIL_0", form = 0, mail = {} }
    end,
  }
  local state = MailboxScreenState.new({
    mode = "mailbox",
    partyHasMembers = true,
    mailbox = mailbox,
    mailActions = fakeActions,
    makeMailComposer = function(request)
      Assert.equal(request.targetSlot, 3, "the fresh factory carries the picker recipient")
      Assert.equal(request.itemKey, "MAIL_0", "the fresh factory carries the erased stationery")
      local draft = {
        schema = "g4-mail-v2",
        type = 0,
        author = { trainerId = 222, name = "GOLD", gender = 0, language = 2, game = 7 },
        icons = { "CHIKORITA/f0", "TOTODILE/f0", false },
        lines = { false, false, false },
      }
      return MailComposeState.new({
        letter = draft,
        catalog = fakeCatalog(),
        openEasyChat = function(_)
          local editor = fakeEditor({
            result = {
              cancelled = false,
              changed = true,
              inputMode = "buttons",
              message = { bank = 0, number = 0, words = { 0, 1 } },
            },
          })
          return editor
        end,
        prepare = function(_)
          return true
        end,
        manifest = manifest(),
        measureDisplay = measurement,
        audio = {
          play = function(sequence)
            cues[#cues + 1] = sequence
          end,
        },
        inputMode = "buttons",
        readNavigation = function()
          return { buttonsHeld = false }
        end,
      })
    end,
    mons = mons,
    manifest = manifest(),
    itemCatalog = {
      item = function(_, key)
        return { icon = key, name = key }
      end,
    },
    monCatalog = {
      species = function(_, key)
        return { name = key }
      end,
    },
    measureDisplay = measurement,
    audio = {
      play = function(sequence)
        cues[#cues + 1] = sequence
      end,
    },
    createPartyPicker = function(role, facts)
      Assert.equal(role, "compose", "the erased follow-up opens the give-target picker")
      Assert.equal(facts.itemKey, "MAIL_0", "the give-target picker carries the erased stationery")
      return picker
    end,
  })
  Assert.equal(state:status().lastPage, 0, "a single letter reports no second page")
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().action, "erase")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "confirm", "erase confirmation shows compiled msg 10")
  Assert.deepEqual(state:status().prompt, { bank = 232, id = 10 })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "erased", "committed erasure reports msg 11 before the hold question")
  Assert.equal(committed[1].confirmation, true)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "holdMail", "the committed erase asks its hold follow-up")
  Assert.deepEqual(state:status().prompt, { bank = 232, id = 12 })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "picker", "accepting hold opens the recipient picker")
  for _ = 1, 10 do
    state:updateFixed({})
    if state:status().phase == "compose" then
      break
    end
  end
  local composing = state:status()
  Assert.equal(composing.phase, "compose", "the picked recipient opens the fresh letter composer")
  local draft = assert(composing.compose, "composition publishes its draft status")
  Assert.equal(draft.stationeryType, 0, "composition reuses the erased stationery type")
  Assert.equal(draft.author.name, "GOLD", "the follow-up captures the current author, not the erased one")
  for index = 1, 3 do
    Assert.isFalse(draft.lines[index], "the follow-up starts blank line " .. index)
  end
  -- The composer runs the shared editor for line one, then submits the
  -- whole letter; the mailbox commits custody once and feeds the Party
  -- give feedback back to the parked picker.
  for _ = 1, 60 do
    state:updateFixed({})
    if
      state:status().phase == "write" or (state:status().compose ~= nil and state:status().compose.phase == "write")
    then
      break
    end
  end
  -- Compose line one through the shared editor first: an all-blank
  -- letter would warn instead of submitting.
  state:updateFixed({ { type = "confirm" } })
  for _ = 1, 60 do
    state:updateFixed({})
    local cs = state:status()
    if cs.compose ~= nil and cs.compose.phase == "write" and cs.compose.lines[1] ~= false then
      break
    end
  end
  Assert.isTrue(state:status().compose.lines[1] ~= false, "the hold follow-up composes its first sentence")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "confirm" } })
  for _ = 1, 200 do
    state:updateFixed({})
    if state:status().phase == "picker" and #completions > 0 then
      break
    end
  end
  Assert.equal(state:status().phase, "picker", "submitted Mail parks feedback on its Party child")
  Assert.equal(completions[1].kind, "needs_confirmation", "the replacement question precedes the fresh draft")
  local feedback = completions[#completions]
  Assert.equal(feedback.kind, "changed", "the committed letter feeds the existing give feedback")
  Assert.equal(feedback.message.templateKey, "giveHeldItem", "an empty-handed recipient reports the plain give result")
  for _ = 1, 20 do
    state:updateFixed({})
  end
  pickerCancelled = true
  state:updateFixed({})
  Assert.equal(state:status().phase, "list", "acknowledging the feedback returns to the list")
  local decided = false
  for _, sequence in ipairs(cues) do
    decided = decided or sequence == "SEQ_SE_DP_DECIDE"
  end
  Assert.isTrue(decided, "confirmations cue DECIDE")
  state:dispose()
end

function T.hold_erased_mail_decline_reports_the_committed_bag_outcome()
  local values = {}
  for slot = 0, Mailbox.CAPACITY - 1 do
    values[slot + 1] = slot == 0 and letter("MISTY") or false
  end
  local mailbox = Mailbox.new({ schema = Mailbox.SCHEMA, slots = values })
  local fakeActions = {
    revisionSnapshot = function()
      return { mailboxRevision = 0, partyRevision = 0, bagRevision = 0 }
    end,
    preview = function(_, request)
      assert(request.kind == "eraseMailboxMessage")
      return {
        kind = "confirm",
        token = 1,
        request = request,
        letter = letter("MISTY"),
        itemKey = "MAIL_0",
        operation = "erase",
      }
    end,
    commit = function()
      return { kind = "changed", outcome = "discarded", itemKey = "MAIL_0" }
    end,
  }
  local state = MailboxScreenState.new({
    mode = "mailbox",
    partyHasMembers = true,
    mailbox = mailbox,
    mailActions = fakeActions,
    manifest = manifest(),
    itemCatalog = {
      item = function(_, key)
        return { icon = key, name = key }
      end,
    },
    measureDisplay = measurement,
    audio = { play = function() end },
    createPartyPicker = function()
      error("declining the hold question opens no picker")
    end,
  })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "holdMail")
  state:updateFixed({ { type = "cancel" } })
  local result = state:status()
  Assert.equal(result.phase, "result", "declining hold-mail reports the erase outcome")
  Assert.equal(result.outcome.outcome, "discarded", "the discarded outcome selects compiled msg 14")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "list")
  Assert.isNil(state:status().outcome, "returning to the list clears the reported outcome")
  state:dispose()
end

function T.read_and_confirm_close_paths_flash_with_unchanged_kinds()
  local reading = MailboxScreenState.new({
    mode = "read",
    manifest = manifest(),
    letter = letter("MISTY"),
    monCatalog = {
      iconSelection = function(_, icon)
        return icon
      end,
    },
    measureDisplay = measurement,
    audio = { play = function() end },
  })
  reading:updateFixed({ { type = "cancel" } })
  Assert.isNil(reading:result(), "the read close plays the flash before reporting closed")
  for _ = 1, 8 do
    reading:updateFixed({})
  end
  Assert.equal(reading:result().kind, "closed", "the read close keeps its result kind")
  reading:dispose()

  local confirming = MailboxScreenState.new({
    mode = "confirm",
    manifest = manifest(),
    prompt = { bank = 300, id = 1 },
    measureDisplay = measurement,
    audio = { play = function() end },
  })
  confirming:updateFixed({ { type = "confirm" } })
  for _ = 1, 8 do
    confirming:updateFixed({})
  end
  Assert.equal(confirming:result().kind, "confirmed", "the confirmed prompt keeps its result kind")
  confirming:dispose()

  local declined = MailboxScreenState.new({
    mode = "confirm",
    manifest = manifest(),
    prompt = { bank = 232, id = 10 },
    measureDisplay = measurement,
    audio = { play = function() end },
  })
  declined:updateFixed({ { type = "cancel" } })
  Assert.isNil(declined:result(), "the declined prompt plays the flash before reporting")
  for _ = 1, 8 do
    declined:updateFixed({})
  end
  Assert.equal(declined:result().kind, "declined", "the declined prompt keeps its result kind")
  declined:dispose()
end

return { tests = T }
