-- Pure fixed-tick state machine for the native catch comparison
-- application: one detached request (first catch or previous plus new
-- catch), the six-unit entry and exit fades, source message printing,
-- the two-row choice, the integer panel scroll, and the stamped
-- result published only after the exit fade completes. Display facts
-- derive once from the borrowed mon derivation; the request snapshot
-- is never mutated and no keeper is ever defaulted.

local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class BugContestSwapController
---@field _request table<string, unknown> detached immutable choice request
---@field _deriveMon fun(mon: table<string, unknown>): table<string, unknown> borrowed pure display derivation
---@field _effect fun(sequence: string)? borrowed audio cue sink
---@field _options table<string, unknown> borrowed user options
---@field _mode string "first" or "compare"
---@field _panels table<string, unknown>[] panel display facts with positions
---@field _phase string entering, show_caught, choose, scrolling, acknowledge, exiting, or complete
---@field _fadeTick integer ticks elapsed in the current fade
---@field _messages table<integer, unknown>? bound token programs by message id
---@field _messageId integer? current workflow message
---@field _printerTicks integer printer ticks elapsed for the current message
---@field _printerTotal integer printer ticks the current message needs
---@field _printing boolean whether the current message is still printing
---@field _promptOpen boolean whether the choice prompt is open
---@field _selection string current prompt selection ("yes" or "no")
---@field _choice string? latched keeper choice
---@field _choiceDwell integer? ticks elapsed in the confirm dwell, nil outside it
---@field _cursorTick integer ticks elapsed since the choice cursor appeared
---@field _tick integer fixed ticks elapsed since entry
---@field _result table<string, unknown>? stamped terminal result
local BugContestSwapController = {}
BugContestSwapController.__index = BugContestSwapController

local ENTRANCE_TICKS = 6
local EXIT_TICKS = 6
local PANEL_X = 128
local FIRST_PANEL_Y = 72
local NEW_PANEL_Y = 32
local PREVIOUS_PANEL_Y = 112
local YES_NEW_TARGET_Y = 72
local YES_PREVIOUS_TARGET_Y = 242
local NO_NEW_TARGET_Y = -50
local NO_PREVIOUS_TARGET_Y = 72

-- Text printer pacing by the user's text speed option through the
-- shared policy: the native frame delays between glyphs (slow 8,
-- mid 4, fast 1; the project-only fastest stop reveals its
-- two-glyph budget per tick), with no settle tail. The
-- acknowledgement and prompt gates read only completion, never
-- intermediate counts.
-- Ticks the latched Yes/No button blinks before the scroll starts
-- (the native confirm-selection timer).
local CHOICE_DWELL_TICKS = 8

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0 and value < math.huge and value > -math.huge
end

-- Health-bar pixel arithmetic (48px over six tiles) and the source
-- color roles: full or over half is green, over a fifth is yellow,
-- any remaining health is red.
---@param currentHp integer
---@param maxHp integer
---@return integer fillPixels, string colorRole
local function hpBarFacts(currentHp, maxHp)
  local pixels = math.floor(currentHp * 48 / maxHp)
  if pixels == 0 and currentHp > 0 then
    pixels = 1
  end
  local color
  if currentHp == maxHp or pixels * 2 > 48 then
    color = "green"
  elseif pixels * 5 > 48 then
    color = "yellow"
  elseif pixels > 0 then
    color = "red"
  else
    color = "green"
  end
  return pixels, color
end

---@param deriveMon fun(mon: table<string, unknown>): table<string, unknown>
---@param mon table<string, unknown>
---@param role string
---@param y integer
---@return table<string, unknown> panel
local function derivePanel(deriveMon, mon, role, y)
  local facts = deriveMon(mon)
  assert(type(facts) == "table", "the mon derivation returns display facts")
  local speciesName = facts.speciesName or facts.name or facts.species
  assert(type(speciesName) == "string" and speciesName ~= "", "the mon derivation names its species")
  local currentHp = facts.currentHp or facts.hp
  if currentHp == nil and type(mon.condition) == "table" then
    currentHp = mon.condition.currentHp
  end
  local maxHp = facts.maxHp
  local level = facts.level
  assert(isInteger(currentHp) and currentHp >= 0, "the mon derivation carries current health")
  assert(isInteger(maxHp) and maxHp > 0, "the mon derivation carries maximum health")
  assert(isInteger(level) and level >= 0, "the mon derivation carries the level")
  local gender = facts.gender or "genderless"
  assert(gender == "male" or gender == "female" or gender == "genderless", "the mon derivation carries its gender")
  local fillPixels, hpColor = hpBarFacts(currentHp, maxHp)
  return {
    role = role,
    x = PANEL_X,
    y = y,
    visualY = y,
    anchorY = y,
    targetY = y,
    speciesName = speciesName,
    species = speciesName,
    form = facts.form or 0,
    gender = gender,
    level = level,
    currentHp = currentHp,
    maxHp = maxHp,
    fillPixels = fillPixels,
    hpColor = hpColor,
    iconKey = facts.iconKey,
  }
end

---@class BugContestSwapController.Options
---@field request table<string, unknown> detached choice request
---@field deriveMon fun(mon: table<string, unknown>): table<string, unknown> borrowed pure display derivation
---@field effect (fun(sequence: string))? borrowed audio cue sink
---@field options table<string, unknown>? borrowed user options

---@param opts BugContestSwapController.Options
---@return BugContestSwapController
function BugContestSwapController.new(opts)
  assert(type(opts) == "table", "the catch comparison controller requires its options")
  local request = opts.request
  assert(type(request) == "table", "the catch comparison requires its choice request")
  assert(type(request.sessionId) == "string" and request.sessionId ~= "", "the choice request carries its session")
  assert(type(request.choiceId) == "string" and request.choiceId ~= "", "the choice request carries its choice")
  assert(type(request.new) == "table", "the choice request carries its new catch")
  assert(
    request.previous == nil or type(request.previous) == "table",
    "the choice request carries at most one previous catch"
  )
  assert(type(opts.deriveMon) == "function", "the catch comparison borrows its mon derivation")
  -- The borrowed text speed resolves through the shared policy at
  -- admission: a malformed saved value faults here, never mid-print.
  TextSpeedPolicy.forSpeed((opts.options or {}).textSpeed or "mid")
  local panels = {}
  local mode
  if request.previous == nil then
    mode = "first"
    panels[1] = derivePanel(opts.deriveMon, request.new, "new", FIRST_PANEL_Y)
  else
    mode = "compare"
    panels[1] = derivePanel(opts.deriveMon, request.new, "new", NEW_PANEL_Y)
    panels[2] = derivePanel(opts.deriveMon, request.previous, "previous", PREVIOUS_PANEL_Y)
  end
  return setmetatable({
    _request = request,
    _deriveMon = opts.deriveMon,
    _effect = opts.effect,
    _options = opts.options or {},
    _mode = mode,
    _panels = panels,
    _phase = "entering",
    _fadeTick = 0,
    _messages = nil,
    _messageId = nil,
    _printerTicks = 0,
    _printerTotal = 0,
    _printing = false,
    _promptOpen = false,
    _selection = "yes",
    _choice = nil,
    _choiceDwell = nil,
    _cursorTick = 0,
    _tick = 0,
    _result = nil,
  }, BugContestSwapController)
end

-- Binds the compiled message token programs so printer pacing can
-- count revealed glyphs. Called once the prepared bundle publishes,
-- before the entry fade completes.
---@param messages table<integer, unknown>
function BugContestSwapController:bindMessages(messages)
  assert(type(messages) == "table", "the catch comparison binds its message programs")
  self._messages = messages
end

-- The printer cadence for the borrowed options: ticks between
-- glyph batches plus the glyph budget each batch reveals. Fastest
-- carries a zero inter-glyph delay, so its batch lands every tick.
---@return integer ticksPerGlyph, integer glyphsPerTick
function BugContestSwapController:_printerCadence()
  local policy = TextSpeedPolicy.forSpeed(self._options.textSpeed or "mid")
  return math.max(1, policy.interGlyphDelay), policy.glyphBudget
end

---@param messageId integer
---@return integer total printer ticks
function BugContestSwapController:_printerTotalFor(messageId)
  local perGlyph, glyphsPerTick = self:_printerCadence()
  local glyphs = 0
  local messages = self._messages
  local tokens = type(messages) == "table" and messages[messageId] or nil
  if type(tokens) == "table" then
    for _, token in ipairs(tokens) do
      if type(token) == "table" and token.kind == "glyph" then
        glyphs = glyphs + 1
      elseif type(token) == "table" and token.kind == "substitution" then
        -- A buffered species name expands to that slot's own glyphs:
        -- slot 0 is the new catch, slot 1 the previous catch.
        local args = token.args
        local slot = type(args) == "table" and args[1] or token.slot or token.buffer or 0
        local panel = self._panels[slot + 1] or self._panels[1]
        if panel ~= nil then
          for _ in Utf8Glyphs.iter(tostring(panel.speciesName)) do
            glyphs = glyphs + 1
          end
        end
      end
    end
  end
  return math.ceil(glyphs / glyphsPerTick) * perGlyph
end

-- One speedup press zeroes the current glyph delay: the printer
-- advances to the next glyph boundary and no further. Held presses
-- repeat this once per tick, cascading one glyph per tick.
function BugContestSwapController:_advanceOneGlyph()
  local perGlyph, glyphsPerTick = self:_printerCadence()
  local revealed = math.floor(self._printerTicks / perGlyph) * glyphsPerTick
  local nextBoundary = math.ceil((revealed + 1) / glyphsPerTick) * perGlyph
  if nextBoundary > self._printerTicks then
    self._printerTicks = math.min(self._printerTotal, nextBoundary)
  end
end

---@param messageId integer
function BugContestSwapController:_startMessage(messageId)
  self._messageId = messageId
  self._printerTicks = 0
  self._printerTotal = self:_printerTotalFor(messageId)
  self._printing = true
end

---@param sequence string
function BugContestSwapController:_playCue(sequence)
  if type(self._effect) == "function" then
    self._effect(sequence)
  end
end

-- Latches the keeper choice (confirm, cancel-as-No, or a touched
-- row) and starts the native eight-tick confirm dwell: the prompt
-- stays up blinking the latched button before any panel moves.
---@param choice string
---@return boolean enteredScrolling (always false: input only latches)
function BugContestSwapController:_resolveChoice(choice)
  self._choice = choice
  self._choiceDwell = 0
  self:_playCue("SEQ_SE_DP_BUTTON9")
  return false
end

-- Ends the confirm dwell and starts the scroll: the new panel rests
-- toward the center on Yes and leaves toward the top on No, with the
-- previous panel taking the opposite rest.
---@return boolean enteredScrolling
function BugContestSwapController:_beginScroll()
  local choice = assert(self._choice, "the confirm dwell latched its keeper")
  self._choiceDwell = nil
  self._promptOpen = false
  local newPanel = self._panels[1]
  local previousPanel = self._panels[2]
  if choice == "keep_new" then
    newPanel.targetY = YES_NEW_TARGET_Y
    previousPanel.targetY = YES_PREVIOUS_TARGET_Y
  else
    newPanel.targetY = NO_NEW_TARGET_Y
    previousPanel.targetY = NO_PREVIOUS_TARGET_Y
  end
  self._messageId = nil
  self._phase = "scrolling"
  return true
end

---@param choice string
---@return boolean enteredExiting
function BugContestSwapController:_acknowledge(choice)
  self._choice = choice
  self:_playCue("SEQ_SE_DP_SELECT")
  self._phase = "exiting"
  self._fadeTick = 0
  return true
end

-- Whether the native choice cursor sprite is alive: it is created
-- with the two panels as the compare message starts printing and
-- hides the moment a keeper is chosen, independent of whether the
-- prompt itself has opened yet.
---@return boolean
function BugContestSwapController:_cursorVisible()
  return self._mode == "compare" and self._phase == "choose" and self._choice == nil
end

-- One input edge against the current phase. Held repeats never act
-- outside printing, where a held confirm, cancel, or touch advances
-- one glyph per tick; a fresh press during printing likewise advances
-- exactly one glyph and never dismisses or chooses.
---@param event table<string, unknown>
---@return boolean enteredScroll
function BugContestSwapController:_processEvent(event)
  local phase = self._phase
  if phase == "entering" or phase == "exiting" or phase == "complete" then
    return false
  end
  if self._printing then
    if event.type == "cancel" or event.type == "confirm" or event.type == "touch_ack" then
      self:_advanceOneGlyph()
    end
    return false
  end
  if event["repeat"] == true then
    return false
  end
  if self._choiceDwell ~= nil then
    return false
  end
  if phase == "show_caught" then
    if event.type == "confirm" or event.type == "touch_ack" then
      self:_acknowledge("keep_new")
    end
  elseif phase == "choose" then
    if event.type == "navigate" and (event.direction == "up" or event.direction == "down") then
      self._selection = self._selection == "yes" and "no" or "yes"
      self:_playCue("SEQ_SE_DP_SELECT")
    elseif event.type == "confirm" then
      return self:_resolveChoice(self._selection == "yes" and "keep_new" or "keep_previous")
    elseif event.type == "cancel" then
      return self:_resolveChoice("keep_previous")
    elseif event.type == "touch_prompt" and (event.row == "yes" or event.row == "no") then
      return self:_resolveChoice(event.row == "yes" and "keep_new" or "keep_previous")
    end
  elseif phase == "acknowledge" then
    if event.type == "confirm" or event.type == "touch_ack" then
      self:_acknowledge(assert(self._choice, "the acknowledgement phase latched its keeper"))
    end
  end
  return false
end

-- One native SwapMonPanel_Scroll step: the logical panel position
-- always advances by the quarter-distance step, but the sprite and
-- background-layer visual offset only follows while the resulting
-- logical position stays under the source cutoff (232); past it the
-- logical motion continues with the visuals frozen.
---@param panel table<string, unknown>
---@return boolean allSettled
local function settlePanel(panel)
  local distance = math.abs(panel.targetY - panel.y)
  local step = math.floor(distance / 4)
  if distance <= 1 or step == 0 then
    return true
  end
  if panel.y > panel.targetY then
    step = -step
  end
  panel.y = panel.y + step
  if panel.y < 232 then
    panel.visualY = panel.visualY + step
  end
  return false
end

-- Advances the whole machine one fixed source tick. Input resolves
-- first; the choosing tick only starts the scroll, and every later
-- scrolling tick takes exactly one native step regardless of any
-- input edges it carries. Timers (fades, printer) advance every tick.
---@param events table<string, unknown>[]
function BugContestSwapController:updateFixed(events)
  assert(type(events) == "table", "the catch comparison controller input must be an event list")
  if self._phase == "complete" then
    return
  end
  self._tick = self._tick + 1
  if self:_cursorVisible() then
    self._cursorTick = self._cursorTick + 1
  end
  -- One native input poll per tick settles same-tick edges by fixed
  -- priority (confirm over cancel over touch over navigate), and a
  -- printing tick advances at most one glyph however many hurry
  -- edges it carries.
  for _, event in ipairs(events) do
    assert(type(event) == "table" and type(event.type) == "string", "catch comparison events need a type")
  end
  local tickEvents = events
  if self._printing then
    tickEvents = {}
    for _, event in ipairs(events) do
      if event.type == "cancel" or event.type == "confirm" or event.type == "touch_ack" then
        tickEvents[1] = event
        break
      end
    end
  elseif self._phase == "choose" and self._choiceDwell == nil then
    tickEvents = {}
    for _, wanted in ipairs({ "confirm", "cancel", "touch_prompt", "navigate" }) do
      local found = nil
      for _, event in ipairs(events) do
        if event.type == wanted and event["repeat"] ~= true then
          found = event
          break
        end
      end
      if found ~= nil then
        tickEvents[1] = found
        break
      end
    end
  end
  local enteredScroll = false
  for _, event in ipairs(tickEvents) do
    if self:_processEvent(event) then
      enteredScroll = true
    end
  end
  if self._choiceDwell ~= nil then
    self._choiceDwell = self._choiceDwell + 1
    if self._choiceDwell >= CHOICE_DWELL_TICKS then
      enteredScroll = self:_beginScroll()
    end
  end

  if self._phase == "entering" then
    self._fadeTick = self._fadeTick + 1
    if self._fadeTick >= ENTRANCE_TICKS then
      if self._mode == "first" then
        self._phase = "show_caught"
        self:_startMessage(0)
      else
        self._phase = "choose"
        self:_startMessage(1)
      end
    end
  elseif self._printing then
    self._printerTicks = self._printerTicks + 1
    if self._printerTicks >= self._printerTotal then
      self._printing = false
      if self._phase == "choose" and self._messageId == 1 then
        -- The prompt opens only once its message has finished
        -- printing, starting on Yes.
        self._promptOpen = true
        self._selection = "yes"
      end
    end
  elseif self._phase == "scrolling" then
    if not enteredScroll then
      local allSettled = true
      for _, panel in ipairs(self._panels) do
        if not settlePanel(panel) then
          allSettled = false
        end
      end
      if allSettled then
        self._phase = "acknowledge"
        self:_startMessage(self._choice == "keep_new" and 2 or 3)
      end
    end
  elseif self._phase == "exiting" then
    self._fadeTick = self._fadeTick + 1
    if self._fadeTick >= EXIT_TICKS then
      self._phase = "complete"
      self._result = {
        sessionId = self._request.sessionId,
        choiceId = self._request.choiceId,
        choice = self._choice,
      }
    end
  end
end

---@return table<string, unknown> view detached presentation projection
function BugContestSwapController:view()
  local panels = {}
  for index, panel in ipairs(self._panels) do
    panels[index] = {
      role = panel.role,
      x = panel.x,
      y = panel.y,
      visualY = panel.visualY,
      anchorY = panel.anchorY,
      speciesName = panel.speciesName,
      species = panel.species,
      form = panel.form,
      gender = panel.gender,
      level = panel.level,
      currentHp = panel.currentHp,
      maxHp = panel.maxHp,
      fillPixels = panel.fillPixels,
      hpFill = panel.fillPixels,
      hpColor = panel.hpColor,
      hpBar = {
        fillPixels = panel.fillPixels,
        hpColor = panel.hpColor,
        color = panel.hpColor,
      },
      iconKey = panel.iconKey,
      targetY = panel.targetY,
    }
  end
  local prompt = nil
  if self._promptOpen then
    prompt = {
      active = true,
      selected = self._selection,
      selection = self._selection,
      confirming = self._choiceDwell ~= nil,
      blinkOn = self._choiceDwell == nil or math.floor(self._choiceDwell / 2) % 2 == 0,
    }
  end
  local revealed = nil
  if self._printing then
    local perGlyph, glyphsPerTick = self:_printerCadence()
    revealed = math.floor(self._printerTicks / perGlyph) * glyphsPerTick
  end
  return {
    phase = self._phase,
    mode = self._mode,
    tick = self._tick,
    fadeTick = self._fadeTick,
    messageId = self._messageId,
    printerWaiting = self._printing,
    revealedGlyphs = revealed,
    panels = panels,
    prompt = prompt,
    cursorVisible = self:_cursorVisible(),
    cursorTick = self._cursorTick,
    choice = self._choice,
  }
end

---@return string
function BugContestSwapController:phase()
  return self._phase
end

---@return table<string, unknown>? detached stamped result once complete
function BugContestSwapController:result()
  if self._result == nil then
    return nil
  end
  return {
    sessionId = self._result.sessionId,
    choiceId = self._result.choiceId,
    choice = self._result.choice,
  }
end

function BugContestSwapController:dispose()
  self._promptOpen = false
end

return BugContestSwapController
