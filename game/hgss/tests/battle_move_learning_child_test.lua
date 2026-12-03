-- Retail battle forget-a-move acceptance: learning prompts run through
-- the retail battle-party learn/forget pages
-- (battle_party_menu.c BATTLE_PARTY_MODE_LEARN_MOVE), not a generic row
-- projection and not the evolution Summary picker. The learn page lists
-- the four held moves plus the incoming move; selecting a row previews
-- it on the forget page; FORGET seals the replace at once; the
-- learn-page cancel declines at once; the forget-page Back returns to
-- the learn page. There is no decline row and no staged confirmation.

local Assert = require("tests.support.Assert")

local BattleSubflows = require("game.hgss.src.battle.BattleSubflows")

local T = {}

---@return table<string, unknown> battle child coordinator under test driving
local function coordinator()
  return BattleSubflows.new({ launchId = "launch-learn-child" })
end

---@param recipient integer roster-bound learning recipient under test preparation
---@return table<string, unknown> learn request with a full held move set
local function learnRequest(recipient)
  return {
    requestId = 11,
    epoch = 4,
    controller = "player",
    kind = "learn_move",
    stage = "select",
    incomingMove = "SAND_ATTACK",
    currentMoves = {
      { move = "TACKLE", pp = 35, ppUps = 0 },
      { move = "TAIL_WHIP", pp = 30, ppUps = 0 },
      { move = "GROWL", pp = 40, ppUps = 0 },
      { move = "LEER", pp = 30, ppUps = 0 },
    },
    actors = { { combatant = recipient } },
  }
end

---@param recipient integer roster-bound learning recipient under test preparation
---@return table<string, unknown> native learning options for the held recipient
local function learnOptions(recipient)
  local choices = {}
  for slot = 0, 3 do
    choices[#choices + 1] = {
      id = "learn:replace:" .. tostring(slot),
      role = "learn",
      enabled = true,
      reason = "refused",
      display = { move = "MOVE" .. tostring(slot) },
      choice = {
        actor = { combatant = recipient },
        kind = "confirm",
        payload = { decision = "replace", slot = slot },
      },
    }
  end
  choices[#choices + 1] = {
    id = "learn:cancel",
    role = "learn",
    enabled = true,
    reason = "refused",
    display = { decision = "cancel" },
    choice = {
      actor = { combatant = recipient },
      kind = "confirm",
      payload = { decision = "cancel" },
    },
  }
  return {
    requestId = 11,
    epoch = 4,
    controller = "player",
    kind = "learn_move",
    actors = {
      {
        combatant = recipient,
        kind = "learn_move",
        incomingMove = "SAND_ATTACK",
        currentMoves = learnRequest(recipient).currentMoves,
        choices = choices,
      },
    },
  }
end

---@param recipient integer roster-bound learning recipient under test preparation
---@return table<string, unknown> learning intent for the synthetic request
local function learnIntent(recipient)
  return {
    kind = "learn",
    purpose = "learn",
    launchId = "launch-learn-child",
    requestId = 11,
    epoch = 4,
    controller = "player",
    cancellable = false,
    request = learnRequest(recipient),
    options = learnOptions(recipient),
    party = {
      { combatant = 1, slot = 0, name = "LEAD", level = 20, hp = 30, maxHp = 30 },
      { combatant = 2, slot = 1, name = "BACK", level = 5, hp = 10, maxHp = 18 },
    },
    inventory = {},
  }
end

---@param flows table<string, unknown> coordinator under test driving
---@param event table<string, unknown> semantic input under test driving
local function drive(flows, event)
  flows:update({ event })
  flows:tick()
end

-- Settles one gated menu press (WaitButtonAnim): frame 1 rebounds to
-- frame 2, then the deferred page transition or exit applies.
---@param flows table<string, unknown> coordinator under test driving
local function settlePress(flows)
  for _ = 1, 3 do
    flows:tick()
  end
end

function T.replace_seals_through_the_retail_forget_page()
  local flows = coordinator()
  local options = learnOptions(1)
  Assert.isTrue(flows:open(learnIntent(1)), "learning opens for the held recipient")
  -- The first confirm only activates the cursor; the second selects slot 0.
  drive(flows, { type = "confirm" })
  drive(flows, { type = "confirm" })
  Assert.isNil(flows:takeResult(), "selecting a held row seals no reply")
  settlePress(flows)
  Assert.equal(flows:status().childView.partyPage, "forget_move", "the selection previews on the forget page")
  drive(flows, { type = "confirm" })
  settlePress(flows)
  local result = flows:takeResult()
  Assert.notNil(result, "FORGET seals the replace")
  Assert.equal(result.kind, "choice", "the replace stages a choice")
  Assert.deepEqual(
    result.reply.choices[1],
    options.actors[1].choices[1].choice,
    "the reply copies the projected slot fragment"
  )
  Assert.isNil(flows:takeResult(), "the staged reply reports once")
  flows:dispose()
end

function T.learn_page_cancel_exits_toward_giving_up()
  local flows = coordinator()
  Assert.isTrue(flows:open(learnIntent(1)), "learning opens for the held recipient")
  drive(flows, { type = "cancel" })
  Assert.isNil(flows:takeResult(), "the first cancel only activates the cursor")
  drive(flows, { type = "cancel" })
  settlePress(flows)
  local result = flows:takeResult()
  Assert.notNil(result, "cancelling the learn page seals its fragment")
  Assert.equal(result.reply.choices[1].payload.decision, "cancel", "the reply cancels without replacing")
  flows:dispose()
end

function T.learn_pages_carry_retail_windows_and_regions()
  local flows = coordinator()
  Assert.isTrue(flows:open(learnIntent(1)), "learning opens for the held recipient")
  local view = flows:status().childView
  Assert.notNil(view, "the open prompt exposes its child view")
  Assert.equal(view.kind, "learn", "the child view names the learning prompt")
  Assert.equal(view.partyPage, "learn_move", "the prompt opens on the retail learn page")
  Assert.isNil(view.confirmation, "the learn page stages no confirmation")
  Assert.isNil(view.rows, "the learn page projects no invented rows")
  local ids = {}
  for _, region in ipairs(assert(view.pageRegions, "the learn page projects its hit regions")) do
    ids[#ids + 1] = region.id
  end
  Assert.deepEqual(
    ids,
    { "learn:0", "learn:1", "learn:2", "learn:3", "learn:4", "learn:toggle", "back" },
    "the learn page regions follow the retail hitbox order"
  )
  local roles = {}
  for _, window in ipairs(assert(view.pageWindows, "the learn page projects its windows")) do
    roles[#roles + 1] = window.role
  end
  for _, role in ipairs({ "mon-name", "move-name:0", "move-pp:0", "new-move-name", "new-move-pp" }) do
    local found = false
    for _, staged in ipairs(roles) do
      if staged == role then
        found = true
        break
      end
    end
    Assert.isTrue(found, "the learn page stages " .. role)
  end
  flows:dispose()
end

return { tests = T }
