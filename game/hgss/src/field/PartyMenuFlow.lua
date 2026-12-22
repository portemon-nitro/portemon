-- Bounded Bag/Party/Summary menu flow: the single destination the Start
-- Menu sees for its Bag and Pokemon actions, delegating to one live
-- BagScreenState, PartyScreenState, or SummaryScreenState at a time with
-- a single value-only continuation. Replacements stage fully before the
-- previous child releases; the borrowed bag cursor and both domain
-- services survive children untouched. Item writes ride PartyActions
-- alone; field eligibility answers through the injected field port, and
-- production admission of a terminal field request belongs to the host.

local BagCursor = require("libs.hgss.src.items.BagCursor")
local BagSave = require("libs.hgss.src.save.BagSave")
local Evolution = require("libs.mons.src.gen4.Evolution")
local Mon = require("libs.mons.src.Mon")
local MachineTeaching = require("libs.hgss.src.mons.MachineTeaching")
local PartyItemEffects = require("libs.hgss.src.mons.PartyItemEffects")
local BagScreenState = require("game.hgss.src.field.BagScreenState")
local PartyScreenState = require("game.hgss.src.field.PartyScreenState")
local SummaryScreenState = require("game.hgss.src.field.SummaryScreenState")
local MailboxScreenState = require("game.hgss.src.pc.MailboxScreenState")
local StandardFade = require("libs.hgss.src.presentation.StandardFade")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")

local TERMINAL_FIELD_ACTION = "pokemon.field_move"
local KEY_ITEM_FIELD_ACTION = "pokemon.key_item"
local DIRECT_ITEM_FIELD_ACTION = "pokemon.field_item"
local ESCAPE_ROPE = "ESCAPE_ROPE"

-- The complete set of pages the flow's single live child can occupy.
local PAGE = {
  BAG_BROWSE = "bag_browse",
  BAG_PICK_HELD = "bag_pick_held",
  PARTY_BROWSE = "party_browse",
  PARTY_ITEM_TARGET = "party_item_target",
  PARTY_REVIVE_ALL = "party_revive_all",
  PARTY_GIVE_TARGET = "party_give_target",
  APRICORN_BOX = "apricorn_box",
  UNOWN_REPORT = "unown_report",
  BERRY_POTS = "berry_pots",
  SUMMARY = "summary",
  MOVE_PICK = "move_pick",
  MAIL_READ = "mail_read",
  MAIL_CONFIRM = "mail_confirm",
  MAIL_ERASE_CONFIRM = "mail_erase_confirm",
  MAIL_COMPOSE = "mail_compose",
  EVOLUTION = "evolution",
}

---@class PartyMenuFlow
---@field private _effect (fun(sequence: string))? the production semantic sound boundary for menu children
---@field private _playCry (fun(species: integer, pattern: integer, form: integer))? the production cry boundary for summary children
---@field private _textPolicy table<string, unknown>? the copied player text-speed cadence for bag children
---@field private _root string
---@field private _mons table<string, unknown>
---@field private _bag table<string, unknown>
---@field private _bagCursor table<string, unknown>
---@field private _partyActions table<string, unknown>
---@field private _mailActions table<string, unknown>
---@field private _makeMailComposer fun(request: table<string, unknown>): table<string, unknown>
---@field private _prepareMail fun(status: table<string, unknown>): boolean, string?
---@field private _mailbox table<string, unknown>
---@field private _mailParked table<string, unknown>? parked Party child while one Mail child runs
---@field private _pcManifest table<string, unknown>
---@field private _fieldMoves table<string, unknown>
---@field private _assets table<string, unknown>
---@field private _measureDisplay fun(): table<string, unknown>
---@field private _prepareIcons fun(iconKeys: string[]): boolean, string? presented icon preparation (borrowed binding)
---@field private _cancelIconPreparation fun() presented preparation release (borrowed binding)
---@field private _mailOutcome table<string, unknown>? latest Party Mail result for the composed child
---@field private _summaryContext fun(): table<string, unknown>? the explicit summary display context per refresh
---@field private _readSummaryNavigation fun(): table<string, unknown>? the read-only summary navigation sample
---@field private _acquireSummaryPreparation fun(): table<string, unknown>? the per-open summary lease factory
---@field private _makeApricornBox (fun(mode: string): table<string, unknown>)? the shared Box child factory
---@field private _makeUnownReport (fun(): table<string, unknown>)? the shared Report child factory
---@field private _makeBerryPots (fun(): table<string, unknown>)? the shared planter child factory
---@field private _overrides table<string, unknown>?
---@field private _page string
---@field private _child table<string, unknown>?
---@field private _continuation table<string, unknown>?
---@field private _picker table<string, unknown>? the live temporary picker cursor
---@field private _result table<string, unknown>?
---@field private _terminalResultPending table<string, unknown>? published after the final transparent return frame
---@field private _lastChildStatus table<string, unknown>?
---@field private _transition PartyMenuFlow.Transition?
---@field private _terminalChildStatus table<string, unknown>?
---@field private _evolutionWorld fun(): table<string, unknown>? the sampled clock and map facts behind evolution checks
---@field private _makeEvolutionScene fun(request: table<string, unknown>): table<string, unknown> the field evolution scene factory
---@field private _levelUp PartyMenuFlow.LevelUp? the open Rare Candy learning loop
---@field private _teachAsk PartyMenuFlow.TeachAsk? the open machine-teaching question (learn or stop)
---@field private _teachPickPending boolean? the forget prompt (msg 60) is showing and the picker opens on acknowledge
---@field private _teachCommit PartyMenuFlow.TeachCommit? picked replacement held until the forgotten message (msg 61) is acknowledged
---@field private _closingBeats table<integer, table<string, unknown>>? queued message completions closing back to the bag once drained
---@field private _disposed boolean
local PartyMenuFlow = {}
PartyMenuFlow.__index = PartyMenuFlow

---@class PartyMenuFlow.ReplacementTransition
---@field settled boolean? whether the full-black summary frame published
---@field kind "replacement"
---@field phase "app_exit"
---@field fade StandardFade
---@field page string
---@field continuation table<string, unknown>?
---@field child table<string, unknown>
---@field childStatus table<string, unknown>? the last drawable outgoing child status

---@class PartyMenuFlow.TerminalTransition
---@field settled boolean? whether the full-black summary frame published
---@field kind "terminal"
---@field phase "app_exit"|"menu_return"
---@field fade StandardFade
---@field result table<string, unknown>
---@field childStatus table<string, unknown> the last drawable outgoing child status
---@field inputKey string? retained app pane role during menu return
---@field panes table[]? retained pane placements during menu return

---@class PartyMenuFlow.MailOpenTransition
---@field kind "mail_open"
---@field phase "app_exit"
---@field fade StandardFade
---@field page string
---@field continuation table<string, unknown>?
---@field child table<string, unknown>
---@field childStatus table<string, unknown>? the last drawable outgoing child status
---@field parked table<string, unknown> parked Party give child while one Mail child runs

-- The open Rare Candy learning loop (party_menu_items.c
-- LevelUpLearnMovesLoop): the level-up moves still to offer, the move
-- awaiting a full-set decision, the open question, and queued messages to
-- show before the loop advances.
---@class PartyMenuFlow.LevelUp
---@field slot integer
---@field itemKey string
---@field returnPage string
---@field partyRevision integer
---@field bagRevision integer
---@field moves string[]
---@field index integer
---@field pending string?
---@field asking "learn"|"stop"|nil
---@field resumeQuestion "learn"|"stop"|nil
---@field beats table<string, unknown>[]
---@field pickPending boolean? the forget prompt (msg 60) is showing and the picker opens on acknowledge
---@field replacement { move: string, moveSlot: integer, expectedOldMove: string }? picked move awaiting the learned-message beat

---@alias PartyMenuFlow.Transition PartyMenuFlow.ReplacementTransition|PartyMenuFlow.TerminalTransition|PartyMenuFlow.MailOpenTransition

-- One open machine-teaching question: the full-set delete question
-- (msg 53) or the stop-trying question (msg 56), with the slot and the
-- machine it resolves. Retail asks both over the party screen
-- (party_menu_items.c HandleUseTMHMonMon); the move picker answers only
-- the delete question with a row.
---@class PartyMenuFlow.TeachAsk
---@field slot integer
---@field itemKey string
---@field phase "learn"|"stop"

-- One picked machine replacement held uncommitted while the forgotten
-- message prints (party_menu_items.c TMHMDoLearnMove prints msg 61
-- before Subtask_TMHMLearnMove applies the move).
---@class PartyMenuFlow.TeachCommit
---@field request table<string, unknown>
---@field slot integer
---@field itemKey string

local function checkServices(opts)
  local mons = assert(opts.mons, "the menu flow borrows the live mon service")
  assert(type(mons.partyRevision) == "function", "the menu flow needs the party revision")
  assert(type(mons.partyMon) == "function", "the menu flow needs party reads")
  assert(type(mons.partyCount) == "function", "the menu flow needs the party count")
  local bag = assert(opts.bag, "the menu flow borrows the live bag service")
  assert(type(bag.revision) == "function", "the menu flow needs the bag revision")
  assert(type(bag.catalog) == "function", "the menu flow needs the item catalog")
  local cursor = assert(opts.bagCursor, "the menu flow borrows the field bag cursor")
  assert(type(cursor.currentPocket) == "function", "the menu flow needs the cursor pocket")
  assert(type(cursor.position) == "function", "the menu flow needs cursor positions")
  assert(type(cursor.scroll) == "function", "the menu flow needs cursor scroll")
  local actions = assert(opts.partyActions, "the menu flow borrows the action coordinator")
  assert(type(actions.preview) == "function", "the menu flow needs action previews")
  assert(type(actions.commit) == "function", "the menu flow needs action publication")
  local fieldMoves = assert(opts.fieldMoves, "the menu flow needs its field-check port")
  assert(type(fieldMoves.check) == "function", "the field port answers eligibility checks")
  return mons, bag, cursor, actions, fieldMoves
end

local function checkAssets(assets)
  assert(type(assets) == "table", "the menu flow needs its borrowed asset bundle")
  assert(type(assets.bagManifest) == "table", "the menu flow needs the bag manifest")
  assert(type(assets.partyManifest) == "table", "the menu flow needs the party manifest")
  assert(type(assets.uiManifest) == "table", "the menu flow needs the field-UI manifest")
  assert(type(assets.monCatalog) == "table", "the menu flow needs the mon catalog")
  assert(type(assets.itemCatalog) == "table", "the menu flow needs the item catalog")
  assert(assets.heroGender == "male" or assets.heroGender == "female", "the menu flow needs the hero gender")
  assert(
    assets.playerName == nil or (type(assets.playerName) == "string" and assets.playerName ~= ""),
    "the menu flow's player name is a borrowed nonempty string when carried"
  )
  return assets
end

-- Production label lookup over the party manifest text with English
-- fallbacks, mirroring the standalone party composition.
---@param manifest table<string, unknown>?
---@return table<string, string>
local function partyLabels(manifest)
  local labels = {}
  if type(manifest) == "table" then
    local text = manifest.text
    if type(text) == "table" and type(text.labels) == "table" then
      for key, value in pairs(text.labels) do
        if type(value) == "string" then
          labels[key] = value
        end
      end
    end
  end
  return labels
end

-- The source party-menu move set: only these learned-move identities
-- enter the Pokemon menu, in move-slot order. Milk Drink and Softboiled
-- ride the existing HP-transfer owner; the other fourteen ride the
-- field-move path. Private to this flow: field-check and runtime lists
-- intentionally cover a different set (Defog, Escape Rope) and omit the
-- HP-transfer moves, so they never serve as menu membership here.
local PARTY_FIELD_MOVES = {
  CUT = "field_move",
  FLY = "field_move",
  SURF = "field_move",
  STRENGTH = "field_move",
  ROCK_SMASH = "field_move",
  WATERFALL = "field_move",
  ROCK_CLIMB = "field_move",
  WHIRLPOOL = "field_move",
  FLASH = "field_move",
  TELEPORT = "field_move",
  DIG = "field_move",
  SWEET_SCENT = "field_move",
  CHATTER = "field_move",
  HEADBUTT = "field_move",
  MILK_DRINK = "transfer_hp",
  SOFTBOILED = "transfer_hp",
}

-- The flow-owned party action policy: source menu order (summary, switch,
-- item-or-mail, quit, then admitted source field moves in move-slot order;
-- eggs keep summary, switch, quit), the ordinary item submenu always lists
-- give, take, quit with take answering directly. Source-level target
-- rejection lives in the Party controller; the flow keeps a trivial
-- compatible verdict. Private to this leaf; the standalone
-- production and script policies keep their own owners.
---@param manifest table<string, unknown>?
---@return table<string, unknown>
local function flowPartyPolicy(manifest)
  local labels = partyLabels(manifest)
  local function text(key, fallback)
    local label = labels[key]
    if type(label) == "string" then
      return label
    end
    return fallback
  end
  local function menuFor(facts, _)
    assert(type(facts) == "table", "party menus read slot facts")
    if facts.isEgg == true then
      return {
        { kind = PAGE.SUMMARY, label = text(PAGE.SUMMARY, "SUMMARY") },
        { kind = "switch", label = text("switch", "SWITCH") },
        { kind = "quit", label = text("quit", "QUIT") },
      }
    end
    local entries = {
      { kind = PAGE.SUMMARY, label = text(PAGE.SUMMARY, "SUMMARY") },
      { kind = "switch", label = text("switch", "SWITCH") },
    }
    if facts.heldMarkerKind == "mail" then
      entries[#entries + 1] = { kind = "mail", label = text("mail", "MAIL") }
    else
      entries[#entries + 1] = { kind = "item", label = text("item", "ITEM") }
    end
    entries[#entries + 1] = { kind = "quit", label = text("quit", "QUIT") }
    for moveSlot, move in ipairs(facts.moves or {}) do
      assert(type(move) == "table", "move rows arrive as records")
      local admission = PARTY_FIELD_MOVES[assert(move.key, "move rows carry semantic keys")]
      if admission ~= nil then
        local entry = { kind = admission, label = move.key, move = move.key, moveSlot = moveSlot - 1 }
        if admission == "transfer_hp" then
          entry.donorEligible = PartyItemEffects.transferDonorEligible(
            assert(facts.currentHp, "transfer donors carry current HP"),
            assert(facts.maxHp, "transfer donors carry max HP"),
            facts.isEgg == true
          )
        end
        entries[#entries + 1] = entry
      end
    end
    return entries
  end
  local function submenuFor(facts, menuKind)
    assert(type(facts) == "table", "party submenus read slot facts")
    if menuKind == "mail" then
      return {
        { kind = "read_mail", label = text("read", "READ") },
        { kind = "take_mail", label = text("take", "TAKE"), confirm = true },
        { kind = "quit", label = text("quit", "QUIT") },
      }
    end
    assert(menuKind == "item", "party submenus stay in the closed item/mail set")
    -- The ordinary submenu always offers Give, Take, Quit in that order.
    -- Take stays direct even for empty holders; the empty result answers
    -- through the generated template at commit time.
    return {
      { kind = "give", label = text("give", "GIVE") },
      { kind = "take", label = text("take", "TAKE") },
      { kind = "quit", label = text("quit", "QUIT") },
    }
  end
  local function evaluateTarget(facts, _)
    assert(type(facts) == "table", "target evaluation reads slot facts")
    return { compatible = true }
  end
  return { menuFor = menuFor, submenuFor = submenuFor, evaluateTarget = evaluateTarget }
end

-- One-based protected move rows for the picker: rows whose current move
-- the catalog marks hidden-machine taught stay visible but rejected.
---@param mons table<string, unknown>
---@param monCatalog table<string, unknown>
---@param itemCatalog table<string, unknown>
---@param slot integer
---@return table<integer, string>
local function protectedRows(mons, monCatalog, itemCatalog, slot)
  local mon = mons:partyMon(slot)
  local moves = assert(mon.moves, "stored mons carry their moves")
  assert(type(moves) == "table", "stored mons carry their moves")
  local hmMoves = itemCatalog:hmMoveNativeIds()
  assert(type(hmMoves) == "table", "the item catalog names hidden-machine moves")
  local protected = {}
  for index, entry in ipairs(moves) do
    assert(type(entry) == "table", "stored moves carry entry records")
    local nativeId = monCatalog:move(assert(entry.move, "entries name their move")).nativeId
    assert(type(nativeId) == "number", "catalog moves carry native identities")
    if hmMoves[nativeId] == true then
      protected[index] = "hm"
    end
  end
  return protected
end

---@param opts table<string, unknown>
---@return PartyMenuFlow
function PartyMenuFlow.new(opts)
  assert(type(opts) == "table", "the menu flow requires its collaborators")
  assert(opts.root == "bag" or opts.root == "party", "the menu flow opens from bag or party")
  local mons, bag, cursor, actions, fieldMoves = checkServices(opts)
  local assets = checkAssets(assert(opts.assets, "the menu flow needs its borrowed asset bundle"))
  assert(type(opts.measureDisplay) == "function", "the menu flow needs the display facts")
  local prepareIcons = assert(opts.prepareIcons, "the menu flow needs its icon preparation")
  assert(type(prepareIcons) == "function", "the menu flow needs its icon preparation")
  local cancelIconPreparation = assert(opts.cancelIconPreparation, "the menu flow needs its preparation release")
  assert(type(cancelIconPreparation) == "function", "the menu flow needs its preparation release")
  assert(opts.effect == nil or type(opts.effect) == "function", "the menu flow carries an effect function")
  assert(opts.playCry == nil or type(opts.playCry) == "function", "the menu flow carries a cry function")
  assert(opts.textPolicy == nil or type(opts.textPolicy) == "table", "the menu flow carries a text policy")
  if opts.summaryContext ~= nil then
    assert(type(opts.summaryContext) == "function", "the menu flow carries its summary context")
  end
  if opts.readSummaryNavigation ~= nil then
    assert(type(opts.readSummaryNavigation) == "function", "the menu flow carries its summary navigation sample")
  end
  if opts.acquireSummaryPreparation ~= nil then
    assert(type(opts.acquireSummaryPreparation) == "function", "the menu flow carries its summary lease factory")
  end
  if opts.makeApricornBox ~= nil then
    assert(type(opts.makeApricornBox) == "function", "the menu flow carries its Apricorn Box factory")
  end
  if opts.makeUnownReport ~= nil then
    assert(type(opts.makeUnownReport) == "function", "the menu flow carries its Unown Report factory")
  end
  if opts.makeBerryPots ~= nil then
    assert(type(opts.makeBerryPots) == "function", "the menu flow carries its Berry Pots factory")
  end
  local self = setmetatable({
    _root = opts.root,
    _mons = mons,
    _bag = bag,
    _bagCursor = cursor,
    _partyActions = actions,
    _mailActions = assert(opts.mailActions, "the menu flow borrows Mail actions"),
    _makeMailComposer = assert(opts.makeMailComposer, "the menu flow borrows the fresh Mail factory"),
    _prepareMail = assert(opts.prepareMail, "the menu flow borrows the Mail preparation"),
    _mailbox = assert(opts.mailbox, "the menu flow borrows the Mailbox"),
    _pcManifest = assert(opts.pcManifest, "the menu flow borrows the PC manifest"),
    _fieldMoves = fieldMoves,
    _assets = assets,
    _measureDisplay = opts.measureDisplay,
    _prepareIcons = prepareIcons,
    _cancelIconPreparation = cancelIconPreparation,
    _summaryContext = opts.summaryContext,
    _readSummaryNavigation = opts.readSummaryNavigation,
    _acquireSummaryPreparation = opts.acquireSummaryPreparation,
    _makeApricornBox = opts.makeApricornBox,
    _makeUnownReport = opts.makeUnownReport,
    _makeBerryPots = opts.makeBerryPots,
    _evolutionWorld = assert(opts.evolutionWorld, "the menu flow samples the evolution world facts"),
    _makeEvolutionScene = assert(opts.makeEvolutionScene, "the menu flow borrows the evolution scene factory"),
    _levelUp = nil,
    _teachAsk = nil,
    _teachPickPending = nil,
    _teachCommit = nil,
    _closingBeats = nil,
    _effect = opts.effect,
    _playCry = opts.playCry,
    _textPolicy = opts.textPolicy,
    _overrides = opts.overrides,
    _page = opts.root == "bag" and PAGE.BAG_BROWSE or PAGE.PARTY_BROWSE,
    _child = nil,
    _continuation = nil,
    _result = nil,
    _terminalResultPending = nil,
    _lastChildStatus = nil,
    _transition = nil,
    _mailOutcome = nil,
    _mailParked = nil,
    _terminalChildStatus = nil,
    _disposed = false,
    uiInput = nil,
  }, PartyMenuFlow)
  self._child = self:_openPage(self._page, nil)
  self._lastChildStatus = assert(self._child):status()
  return self
end

-- Opens one child for a page with an optional value-only continuation
-- record. Construction failures raise before anything publishes; the
-- caller stages the replacement before releasing the previous child.
---@param page string
---@param continuation table<string, unknown>?
---@return table<string, unknown>
function PartyMenuFlow:_openPage(page, continuation)
  local assets = self._assets
  local measureDisplay = self._measureDisplay
  if page == PAGE.BAG_BROWSE then
    return BagScreenState.new({
      service = self._bag,
      cursor = self._bagCursor,
      manifest = assets.bagManifest,
      uiManifest = assets.uiManifest,
      monCatalog = assets.monCatalog,
      heroGender = assets.heroGender,
      playerName = assets.playerName,
      measureDisplay = measureDisplay,
      context = "field",
      partyEmpty = self._mons:partyCount() == 0,
      effect = self._effect,
      textPolicy = self._textPolicy,
    })
  end
  if page == PAGE.APRICORN_BOX then
    local makeApricornBox = assert(self._makeApricornBox, "Apricorn Box Use requires its composed screen factory")
    return makeApricornBox("browse")
  end
  if page == PAGE.UNOWN_REPORT then
    local makeUnownReport = assert(self._makeUnownReport, "Unown Report Use requires its composed screen factory")
    return makeUnownReport()
  end
  if page == PAGE.BERRY_POTS then
    local makeBerryPots = assert(self._makeBerryPots, "Berry Pots Use requires its composed screen factory")
    return makeBerryPots()
  end
  if page == PAGE.BAG_PICK_HELD then
    local cont = assert(continuation, "the held picker opens for a captured mon")
    assert(cont.slot ~= nil, "the held picker opens for a captured slot")
    return BagScreenState.new({
      service = self._bag,
      cursor = assert(self._picker, "the picker carries its temporary cursor"),
      manifest = assets.bagManifest,
      uiManifest = assets.uiManifest,
      monCatalog = assets.monCatalog,
      heroGender = assets.heroGender,
      playerName = assets.playerName,
      measureDisplay = measureDisplay,
      context = "pick_held",
      partyEmpty = self._mons:partyCount() == 0,
      -- Only this flow's Party Give picker composes stationery; the
      -- Storage picker keeps the default ordinary-only eligibility.
      mailComposition = true,
      effect = self._effect,
      textPolicy = self._textPolicy,
    })
  end
  if page == PAGE.PARTY_BROWSE then
    local focusSlot = nil
    local initialMessage = nil
    local context = "browse"
    local item = nil
    local resume = nil
    if type(continuation) == "table" then
      focusSlot = continuation.focusSlot
      initialMessage = continuation.initialMessage
      if continuation.resumeSlot ~= nil then
        resume = { slot = continuation.resumeSlot }
      end
      if continuation.operation == "give_from_party" then
        context = "give_resume"
        item = {
          key = assert(continuation.itemKey, "give continuations carry their item"),
          bagRevision = assert(continuation.bagRevision, "give continuations carry their bag revision"),
        }
      end
    end
    return PartyScreenState.new({
      service = self._mons,
      manifest = assets.partyManifest,
      actionPolicy = flowPartyPolicy(assets.partyManifest),
      uiManifest = assets.uiManifest,
      context = context,
      item = item,
      initialFocus = focusSlot,
      initialMessage = initialMessage,
      resume = resume,
      measureDisplay = measureDisplay,
      prepareIcons = self._prepareIcons,
      cancelIconPreparation = self._cancelIconPreparation,
      effect = self._effect,
    })
  end
  if page == PAGE.PARTY_REVIVE_ALL then
    local cont = assert(continuation, "the revive-all page opens for its captured item")
    local itemKey = assert(cont.itemKey, "the revive-all page carries its item key")
    return PartyScreenState.new({
      service = self._mons,
      manifest = assets.partyManifest,
      actionPolicy = flowPartyPolicy(assets.partyManifest),
      uiManifest = assets.uiManifest,
      context = "revive_all",
      canCancel = false,
      item = {
        key = itemKey,
        bagRevision = assert(cont.bagRevision, "the revive-all page carries its bag revision"),
      },
      measureDisplay = measureDisplay,
      prepareIcons = self._prepareIcons,
      cancelIconPreparation = self._cancelIconPreparation,
      effect = self._effect,
    })
  end
  if page == PAGE.PARTY_ITEM_TARGET or page == PAGE.PARTY_GIVE_TARGET then
    local cont = assert(continuation, "target pages open for a captured item")
    local itemKey = assert(cont.itemKey, "target pages carry the item key")
    local context = page == PAGE.PARTY_ITEM_TARGET and "item_target" or "give_target"
    local targetPromptKey = "giveTarget"
    local isMachine = page == PAGE.PARTY_ITEM_TARGET and self:_useKind(itemKey) == "machine"
    if page == PAGE.PARTY_ITEM_TARGET then
      if isMachine then
        targetPromptKey = "teachTarget"
      else
        targetPromptKey = "useTarget"
      end
    end
    local compatStamp = nil
    if isMachine then
      compatStamp = self:_compatStamp(itemKey)
    elseif page == PAGE.PARTY_ITEM_TARGET and self:_isStoneUse(itemKey) then
      compatStamp = self:_stoneCompatStamp(itemKey)
    end
    local resume = nil
    if cont.resumeSlot ~= nil then
      resume = { slot = cont.resumeSlot }
    end
    return PartyScreenState.new({
      service = self._mons,
      manifest = assets.partyManifest,
      actionPolicy = flowPartyPolicy(assets.partyManifest),
      uiManifest = assets.uiManifest,
      context = context,
      targetPromptKey = targetPromptKey,
      compatStamp = compatStamp,
      resume = resume,
      item = {
        key = itemKey,
        bagRevision = assert(cont.bagRevision, "target pages carry the bag revision"),
      },
      measureDisplay = measureDisplay,
      prepareIcons = self._prepareIcons,
      cancelIconPreparation = self._cancelIconPreparation,
      effect = self._effect,
    })
  end
  if page == PAGE.SUMMARY then
    local cont = assert(continuation, "the summary opens for a captured slot")
    return SummaryScreenState.new({
      mons = self._mons,
      manifest = assert(assets.summaryManifest, "presented summaries require the summary family"),
      initialSlot = assert(cont.slot, "the summary opens on a party slot"),
      measureDisplay = measureDisplay,
      mode = PAGE.SUMMARY,
      context = assert(self._summaryContext, "presented summaries require their display context"),
      readNavigation = assert(self._readSummaryNavigation, "presented summaries require their navigation sample"),
      acquirePreparation = assert(self._acquireSummaryPreparation, "presented summaries require preparation"),
      effect = self._effect,
      playCry = self._playCry,
      textPolicy = self._textPolicy,
      overrides = self._overrides,
    })
  end
  if page == PAGE.MOVE_PICK then
    local cont = assert(continuation, "the move picker opens for a pending operation")
    return SummaryScreenState.new({
      mons = self._mons,
      manifest = assert(assets.summaryManifest, "presented pickers require the summary family"),
      initialSlot = assert(cont.slot, "the picker opens on the pending slot"),
      measureDisplay = measureDisplay,
      mode = PAGE.MOVE_PICK,
      request = assert(cont.pickerRequest, "the picker carries its closed request"),
      context = assert(self._summaryContext, "presented pickers require their display context"),
      readNavigation = assert(self._readSummaryNavigation, "presented pickers require their navigation sample"),
      acquirePreparation = assert(self._acquireSummaryPreparation, "presented pickers require preparation"),
      effect = self._effect,
      playCry = self._playCry,
      textPolicy = self._textPolicy,
      overrides = self._overrides,
    })
  end
  if page == PAGE.EVOLUTION then
    local cont = assert(continuation, "the evolution scene opens for a staged subject")
    return self._makeEvolutionScene({
      slot = assert(cont.slot, "evolution scenes name their party slot"),
      subject = assert(cont.subject, "evolution scenes carry their subject"),
      context = assert(cont.context, "evolution scenes carry their trigger context"),
      source = assert(cont.source, "evolution scenes name their source"),
    })
  end
  if page == PAGE.MAIL_READ then
    local cont = assert(continuation, "the read view carries an authored letter copy")
    return MailboxScreenState.new({
      mode = "read",
      letter = assert(cont.letter),
      manifest = self._pcManifest,
      monCatalog = self._assets.monCatalog,
      measureDisplay = measureDisplay,
      audio = { play = self._effect },
      prepareIcons = self._prepareIcons,
      prepareMail = self._prepareMail,
    })
  end
  if page == PAGE.MAIL_CONFIRM or page == PAGE.MAIL_ERASE_CONFIRM then
    assert(continuation, "the Mail confirmation retains its operation intent")
    -- Retail party-menu TakeMail custody questions (bank 300,
    -- party_menu_list_items.c): 44 sends the removed Mail to the PC,
    -- 48 confirms erasing its written message.
    local messageId = page == PAGE.MAIL_CONFIRM and 44 or 48
    return MailboxScreenState.new({
      mode = "confirm",
      prompt = { bank = 300, id = messageId },
      manifest = self._pcManifest,
      measureDisplay = measureDisplay,
      audio = { play = self._effect },
    })
  end
  error("unknown menu flow page " .. tostring(page), 0)
end

---@param slot integer
---@param itemKey string
---@return { templateKey: "giveHeldItem", displayName: string, itemNames: string[] }
function PartyMenuFlow:_giveHeldItemMessage(slot, itemKey)
  local mon = self._mons:partyMon(slot)
  local item = self._assets.itemCatalog:item(itemKey)
  local itemName = assert(item.name, "the item catalog publishes its display name")
  return {
    templateKey = "giveHeldItem",
    displayName = Mon.displayName(mon, self._mons:catalog()),
    itemNames = { itemName },
  }
end

-- A separate temporary picker cursor seeded from the field cursor: pocket
-- navigation inside the picker never disturbs the borrowed cursor until a
-- pick completes ordinarily.
---@return table<string, unknown>
function PartyMenuFlow:_pickerCursor()
  local field = self._bagCursor
  local pocket = field:currentPocket()
  local picker = BagCursor.new()
  picker:setPocket(pocket)
  picker:setPosition(pocket, field:position(pocket))
  picker:setScroll(pocket, field:scroll(pocket))
  return picker
end

-- Writes picker navigation back onto the borrowed cursor. Only a retired
-- picker qualifies, and only after its replacement stages: retryable
-- refusals keep their owner, and cancellation and failed construction
-- leave the borrowed cursor untouched.
---@param picker table<string, unknown>
function PartyMenuFlow:_adoptPickerCursor(picker)
  local pocket = picker:currentPocket()
  self._bagCursor:setPocket(pocket)
  self._bagCursor:setPosition(pocket, picker:position(pocket))
  self._bagCursor:setScroll(pocket, picker:scroll(pocket))
end

-- Stages a replacement before the outgoing fade, then publishes it at full
-- black and releases the outgoing child exactly once. The replacement never
-- sees the launching batch. A focusSlot-only continuation carries navigation
-- focus without operation identity.
---@param page string
---@param continuation table<string, unknown>?
function PartyMenuFlow:_replace(page, continuation)
  assert(self._transition == nil, "menu replacements cannot overlap an app transition")
  local previous = assert(self._child, "replacement retires a live child")
  -- Every fallible outgoing read and the fade construction run BEFORE
  -- the successor is acquired: once _openPage returns, the staged
  -- transition is the successor's only owner, so nothing fallible may
  -- sit between its construction and that publication.
  local currentStatus = previous:status()
  local outgoingStatus = currentStatus.open == true and currentStatus.presentation ~= nil and currentStatus
    or self._lastChildStatus
    or currentStatus
  previous:cancelPointerCapture()
  local fade = StandardFade.new({ direction = "out", color = 0 })
  local replacement = self:_openPage(page, continuation)
  self._transition = {
    kind = "replacement",
    phase = "app_exit",
    fade = fade,
    page = page,
    continuation = continuation,
    child = replacement,
    childStatus = outgoingStatus,
  }
end

-- A continuation stays valid only while both captured revisions still
-- match the live owners; anything else discards the operation safely.
---@param continuation table<string, unknown>?
---@return boolean
function PartyMenuFlow:_continuationCurrent(continuation)
  if type(continuation) ~= "table" then
    return false
  end
  return self._mons:partyRevision() == continuation.partyRevision and self._bag:revision() == continuation.bagRevision
end

-- Reopens the recorded return page after an invalidated continuation or
-- a refused commit, clearing the operation. The borrowed cursor and both
-- revisions are reread live, so the rebuilt child cannot replay stale
-- identity.
---@param continuation table<string, unknown>
function PartyMenuFlow:_rewind(continuation)
  local returnPage = continuation.returnPage
  assert(returnPage == PAGE.BAG_BROWSE or returnPage == PAGE.PARTY_BROWSE, "continuations return to a root browse page")
  self._picker = nil
  self._teachAsk = nil
  self._teachPickPending = nil
  self._teachCommit = nil
  self._closingBeats = nil
  self:_replace(returnPage, nil)
end

-- Maps take outcomes onto the generated template descriptors the party
-- message state expands: empty takes name the acting mon (00082),
-- successful takes name the mon and the received item (00083), and a full
-- bag names the bag-full template (00084). Every other outcome completes
-- as its own kind. Retail shows all three messages over the party screen
-- (party_menu_list_items.c Take); the prior silent take dropped the
-- success and bag-full feedback.
---@param outcome table<string, unknown>
---@param slot integer
---@return table<string, unknown>
function PartyMenuFlow:_takeCompletion(outcome, slot)
  assert(type(outcome) == "table", "take outcomes arrive as records")
  local displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog())
  if outcome.kind == "no_effect" then
    return { kind = outcome.kind, message = { templateKey = "takeNoItem", displayName = displayName } }
  end
  if outcome.kind == "bag_full" then
    return { kind = outcome.kind, message = { templateKey = "bagFull" } }
  end
  if outcome.kind == "changed" then
    local before = assert(outcome.before, "take success carries its before facts")
    assert(type(before) == "table", "take success carries its before facts")
    local heldKey = assert(before.heldItem, "take success names the taken item")
    assert(type(heldKey) == "string", "take success names the taken item")
    local heldItem = self._assets.itemCatalog:item(heldKey)
    local heldName = assert(heldItem.name, "the item catalog publishes its display name")
    return {
      kind = outcome.kind,
      message = { templateKey = "takeHeldItem", displayName = displayName, itemNames = { heldName } },
    }
  end
  return { kind = outcome.kind }
end

-- Retail party-menu TakeMail outcome messages (bank 300,
-- party_menu_list_items.c) reported through the Mail outcome: 47 sent to
-- the PC, 51 Mailbox full, 52 taken from the Pokemon, 84 Bag full.
-- Refusals and cancellations without a retail message ride bare.
local TAKE_MAIL_OUTCOME_MESSAGES = { sent = 47, mailbox_full = 51, returned = 52, bag_full = 84 }

---@param outcome table<string, unknown>
---@return table<string, unknown>
local function takeMailOutcome(outcome)
  assert(type(outcome) == "table", "Mail outcomes arrive as records")
  local messageId = TAKE_MAIL_OUTCOME_MESSAGES[outcome.outcome or outcome.reason]
  if messageId ~= nil then
    outcome.prompt = { bank = 300, id = messageId }
  end
  return outcome
end

-- Completes a parked party intent with a publication outcome; the child
-- shows carried text or a template descriptor and otherwise returns
-- silently to its origin.
---@param outcome table<string, unknown>
function PartyMenuFlow:_completeParty(outcome)
  local child = assert(self._child, "completion answers the live child")
  assert(self._page ~= PAGE.BAG_BROWSE and self._page ~= PAGE.BAG_PICK_HELD, "party outcomes answer party children")
  child:completeAction(outcome)
end

-- Reads the catalog party-use kind for routing: machines teach, every
-- other cataloged effect heals through the item path.
---@param itemKey string
---@return string
function PartyMenuFlow:_useKind(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  local partyUse = definition.partyUse
  if type(partyUse) == "table" and type(partyUse.kind) == "string" then
    return partyUse.kind
  end
  return "none"
end

-- The Escape Rope Use: the item rule decides on selection. An allowed use
-- leaves for the field with a slotless escape request (the field consumes
-- the rope when it admits the request); a refusal holds the Bag and
-- prints its retail error there (GetItemUseErrorMessage): the escort
-- and costume refusals read bank 10, the cave rule reads the Oak words
-- from bank 40 with the player name resolved in the bag window.
local ESCAPE_ROPE_REFUSAL_TEMPLATES = {
  have_follower = "escapeRopeHaveFollower",
  not_now = "escapeRopeNotNow",
  not_here = "escapeRopeNotHere",
}

function PartyMenuFlow:_routeEscapeRope()
  local decision = self._fieldMoves.check({ move = "escape_rope" })
  assert(type(decision) == "table" and type(decision.kind) == "string", "item checks answer decisions")
  if decision.kind ~= "ok" then
    local templateKey = assert(
      ESCAPE_ROPE_REFUSAL_TEMPLATES[decision.kind],
      "the Escape Rope refusal carries its message: " .. decision.kind
    )
    local child = assert(self._child, "the Escape Rope refusal answers the live bag child")
    assert(type(child.showMessageTemplate) == "function", "the bag child shows refusal messages")
    child:showMessageTemplate(templateKey)
    return
  end
  self:_terminate({
    kind = "field_action",
    actionId = TERMINAL_FIELD_ACTION,
    request = { move = "escape_rope" },
  })
end

-- A field-use key item's Use (the Bicycle and the fishing rods): the item
-- check decides on selection like the Escape Rope's, and an allowed use
-- leaves for the field, which starts the item's script. Refusals stay
-- silent here; the registered shortcut answers them in the field.
---@param itemKey string
function PartyMenuFlow:_routeKeyItem(itemKey)
  local decision = self._fieldMoves.check({ item = itemKey })
  assert(type(decision) == "table" and type(decision.kind) == "string", "item checks answer decisions")
  if decision.kind ~= "ok" then
    return
  end
  self:_terminate({
    kind = "field_action",
    actionId = KEY_ITEM_FIELD_ACTION,
    request = { item = itemKey },
  })
end

-- A direct in-place bag use (repels, flutes, honey): no party target and
-- no menu-side check. The use leaves for the field with the item
-- identity; the field arms the effect, consumes the item when the source
-- consumes it, and prints the Bag-bank dialog. Like the Rope, the bag
-- closes on use instead of staying open on the message the way retail
-- does: the flow has no channel to publish a bag message.
---@param itemKey string
function PartyMenuFlow:_routeDirectItem(itemKey)
  self:_terminate({
    kind = "field_action",
    actionId = DIRECT_ITEM_FIELD_ACTION,
    request = { item = itemKey },
  })
end

-- Reads the catalog direct in-place use for routing: repels, flutes, and
-- honey bypass the party picker. Every other item resolves through the
-- party-use kind.
---@param itemKey string
---@return table<string, unknown>?
function PartyMenuFlow:_directUse(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  local directUse = definition.directUse
  if type(directUse) == "table" then
    return directUse
  end
  return nil
end

-- Starts the source Sacred Ash sequence: the request commits every fainted
-- non-egg slot in one domain publication and one bag spend, then the party
-- controller visits each slot with its own revived message and HP animation.
---@param continuation table<string, unknown>
function PartyMenuFlow:_startReviveAll(continuation)
  if not self:_continuationCurrent(continuation) then
    self:_rewind(continuation)
    return
  end
  local itemKey = assert(continuation.itemKey, "the revive-all continuation names its item")
  local request = {
    kind = "use_item",
    slot = 0,
    partyRevision = assert(continuation.partyRevision, "the revive-all continuation carries its party revision"),
    bagRevision = assert(continuation.bagRevision, "the revive-all continuation carries its bag revision"),
    item = itemKey,
  }
  local decision = self._partyActions:preview(request)
  if decision.kind == "stale" then
    self:_rewind(continuation)
    return
  end
  self._closingBeats = {}
  if decision.kind ~= "ready" then
    local completion = self:_useCompletion({ kind = decision.kind }, 0, itemKey)
    completion.continues = true
    self:_completeParty(completion)
    return
  end
  local outcome = self._partyActions:commit(request)
  if outcome.kind ~= "changed" then
    if outcome.kind == "stale" then
      self._closingBeats = nil
      self:_rewind(continuation)
      return
    end
    local completion = self:_useCompletion({ kind = outcome.kind }, 0, itemKey)
    completion.continues = true
    self:_completeParty(completion)
    return
  end
  local completion = self:_useCompletion(outcome, 0, itemKey)
  completion.continues = true
  self:_completeParty(completion)
end

-- Routes a bag intent into its party target page with a captured
-- continuation. The launching batch stays with the retired bag child.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeBagIntent(intent)
  assert(intent.kind == "use" or intent.kind == "give", "bag intents use or give")
  local itemKey = assert(intent.item, "bag intents snapshot their item")
  if intent.kind == "use" and itemKey == "APRICORN_BOX" then
    self:_replace(PAGE.APRICORN_BOX, nil)
    return
  end
  if intent.kind == "use" and itemKey == "UNOWN_REPORT" then
    self:_replace(PAGE.UNOWN_REPORT, nil)
    return
  end
  if intent.kind == "use" and itemKey == "BERRY_POTS" then
    self:_replace(PAGE.BERRY_POTS, nil)
    return
  end
  if intent.kind == "use" and itemKey == ESCAPE_ROPE then
    self:_routeEscapeRope()
    return
  end
  if intent.kind == "use" and itemKey == "WATER_STONE" then
    -- At the exact Alph chamber spot the stone opens the secret room
    -- before any party picker opens; everywhere else it stays an
    -- evolution stone on the ordinary picker route.
    local decision = self._fieldMoves.check({ item = "WATER_STONE" })
    assert(type(decision) == "table" and type(decision.kind) == "string", "item checks answer decisions")
    if decision.kind == "ok" then
      self:_terminate({
        kind = "field_action",
        actionId = TERMINAL_FIELD_ACTION,
        request = { move = "water_stone" },
      })
      return
    end
  end
  if intent.kind == "use" and FieldMovePolicy.hasKeyItemCheck(itemKey) then
    self:_routeKeyItem(itemKey)
    return
  end
  if intent.kind == "use" and self:_directUse(itemKey) ~= nil then
    self:_routeDirectItem(itemKey)
    return
  end
  if intent.kind == "use" and self:_useKind(itemKey) == "revive_all" then
    self:_replace(PAGE.PARTY_REVIVE_ALL, {
      root = self._root,
      returnPage = PAGE.BAG_BROWSE,
      operation = "use",
      itemKey = itemKey,
      bagRevision = assert(intent.bagRevision, "bag intents snapshot the bag revision"),
      partyRevision = self._mons:partyRevision(),
    })
    return
  end
  local operation = intent.kind == "use" and "use" or "give"
  local page = intent.kind == "use" and PAGE.PARTY_ITEM_TARGET or PAGE.PARTY_GIVE_TARGET
  self:_replace(page, {
    root = self._root,
    returnPage = PAGE.BAG_BROWSE,
    operation = operation,
    itemKey = itemKey,
    bagRevision = assert(intent.bagRevision, "bag intents snapshot the bag revision"),
    partyRevision = self._mons:partyRevision(),
  })
end

-- Routes a picker pick: the exchange previews without confirmation
-- first, so the action owner decides whether the pick needs the
-- replacement question. Retryable refusals hold the picker open with its
-- owner intact; a handled selection retires the picker only after its
-- replacement stages, and success returns to the captured party slot.
---@param intent table<string, unknown>
function PartyMenuFlow:_routePick(intent)
  local continuation = assert(self._continuation, "picks resolve a captured mon")
  assert(continuation.operation == "give_from_party", "picks resolve party give operations")
  if not self:_continuationCurrent(continuation) then
    self:_rewind(continuation)
    return
  end
  local request = {
    kind = "give",
    slot = assert(continuation.slot, "give operations capture their slot"),
    partyRevision = assert(continuation.partyRevision, "give operations capture the party revision"),
    bagRevision = assert(intent.bagRevision, "picks snapshot the bag revision"),
    item = assert(intent.item, "picks snapshot their item"),
  }
  -- Party-origin stationery joins the Mail boundary instead of the
  -- ordinary held-item preview: ready, consent-pending, and
  -- held-Mail refusals stage the give_resume Party child so the error
  -- surfaces over the party screen like retail (00078 stays in party);
  -- every other structured refusal holds the picker open.
  if self:_isMailItem(request.item) then
    local mailDecision = self._mailActions:previewComposition({
      targetSlot = request.slot,
      itemKey = request.item,
      partyRevision = request.partyRevision,
      bagRevision = request.bagRevision,
    })
    if mailDecision.kind ~= "ready" and mailDecision.kind ~= "needs_confirmation" then
      local reason = mailDecision.reason
      if mailDecision.kind ~= "refused" or reason ~= "recipient_holds_mail" then
        return
      end
    end
  else
    local ordinary = self._partyActions:preview(request)
    if ordinary.kind ~= "ready" and ordinary.kind ~= "needs_confirmation" then
      -- Retail held-Mail (00078) and Griseous species (00189) errors
      -- surface over the party screen, not the picker: stage so the
      -- continuation reports them. Ineligible and stale picks stay
      -- retryable in the picker.
      if ordinary.kind ~= "feature_unavailable" and ordinary.kind ~= "cannot_hold" then
        return
      end
    end
  end
  local slot = assert(continuation.slot, "give operations capture their slot")
  local staged = {
    root = self._root,
    returnPage = PAGE.PARTY_BROWSE,
    operation = "give_from_party",
    slot = slot,
    focusSlot = slot,
    itemKey = request.item,
    partyRevision = request.partyRevision,
    bagRevision = request.bagRevision,
  }
  self:_replace(PAGE.PARTY_BROWSE, {
    root = staged.root,
    returnPage = staged.returnPage,
    operation = staged.operation,
    slot = staged.slot,
    focusSlot = staged.focusSlot,
    itemKey = staged.itemKey,
    partyRevision = staged.partyRevision,
    bagRevision = staged.bagRevision,
  })
  local picker = assert(self._picker, "the picker holds its temporary cursor")
  self:_adoptPickerCursor(picker)
  self._picker = nil
end

-- Answers whether one item key is stationery: authored Mail attaches
-- only through the composition boundary, never through raw custody.
---@param itemKey string
---@return boolean
function PartyMenuFlow:_isMailItem(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  return definition.pocket == "mail"
end

-- Maps a Mail preflight refusal onto the existing Party feedback shape:
-- a full return pocket reports the generated bagFull template, a
-- held-Mail recipient reports the generated heldMail template, and
-- every other refusal returns silently with its kind.
---@param reason string
---@param disposition "party"|"bag"
---@return table<string, unknown>
function PartyMenuFlow:_mailRefusalCompletion(reason, disposition)
  if reason == "bag_full" then
    return { kind = "bag_full", disposition = disposition, message = { templateKey = "bagFull" } }
  end
  if reason == "recipient_holds_mail" then
    return { kind = "recipient_holds_mail", disposition = disposition, message = { templateKey = "heldMail" } }
  end
  return { kind = reason, disposition = disposition }
end

-- Routes a bag-originated stationery target selection through the Mail
-- preflight instead of the ordinary held-item preview: replacement
-- consent returns through the existing Party question, readiness parks
-- the target child and stages the fresh composer.
---@param intent table<string, unknown>
---@param continuation table<string, unknown>
---@param itemKey string
function PartyMenuFlow:_routeMailTargetIntent(intent, continuation, itemKey)
  local slot = assert(intent.slot, "target selections name their slot")
  local decision = self._mailActions:previewComposition({
    targetSlot = slot,
    itemKey = itemKey,
    partyRevision = assert(intent.partyRevision, "target selections carry the party revision"),
    bagRevision = assert(intent.bagRevision, "target selections carry the bag revision"),
    confirmed = intent.confirmed == true or nil,
  })
  continuation.slot = slot
  continuation.partyRevision = assert(intent.partyRevision, "target selections carry the party revision")
  continuation.bagRevision = assert(intent.bagRevision, "target selections carry the bag revision")
  if decision.kind == "needs_confirmation" then
    local heldKey = assert(self._mons:partyMon(slot).heldItem, "the target mon carries its held item")
    local heldItem = self._assets.itemCatalog:item(heldKey)
    local heldItemName = assert(heldItem.name, "the item catalog publishes its display name")
    self:_completeParty({
      kind = "needs_confirmation",
      disposition = "bag",
      message = {
        templateKey = "switchHeldPrompt",
        displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
        itemNames = { heldItemName },
      },
    })
    return
  end
  if decision.kind ~= "ready" then
    self:_completeParty(self:_mailRefusalCompletion(decision.reason, "bag"))
    return
  end
  self:_stageMailComposer({
    targetSlot = slot,
    itemKey = itemKey,
    partyRevision = continuation.partyRevision,
    bagRevision = continuation.bagRevision,
    confirmed = intent.confirmed == true or nil,
  }, continuation, "bag")
end

-- Routes a party-originated stationery give intent through the Mail
-- preflight: the held-item picker already resolved the stationery, so
-- the recipient preflight decides between the replacement question, a
-- structured refusal, and the parked composer.
---@param intent table<string, unknown>
---@param continuation table<string, unknown>
---@param itemKey string
function PartyMenuFlow:_routeMailGiveIntent(intent, continuation, itemKey)
  local slot = assert(continuation.slot, "held-item requests capture their slot")
  assert(intent.slot == slot, "held-item continuation keeps its original slot")
  local disposition = continuation.returnPage == PAGE.PARTY_BROWSE and "party" or "bag"
  local decision = self._mailActions:previewComposition({
    targetSlot = slot,
    itemKey = itemKey,
    partyRevision = assert(intent.partyRevision, "held-item requests carry the party revision"),
    bagRevision = assert(intent.bagRevision, "held-item requests carry the bag revision"),
    confirmed = intent.confirmed == true or nil,
  })
  if decision.kind == "needs_confirmation" then
    local oldKey = assert(self._mons:partyMon(slot).heldItem, "the target mon carries its held item")
    local oldItem = self._assets.itemCatalog:item(oldKey)
    local oldItemName = assert(oldItem.name, "the item catalog publishes its display name")
    self:_completeParty({
      kind = "needs_confirmation",
      disposition = disposition,
      message = {
        templateKey = "switchHeldPrompt",
        displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
        itemNames = { oldItemName },
      },
    })
    return
  end
  if decision.kind ~= "ready" then
    self:_completeParty(self:_mailRefusalCompletion(decision.reason, disposition))
    return
  end
  self:_stageMailComposer({
    targetSlot = slot,
    itemKey = itemKey,
    partyRevision = intent.partyRevision,
    bagRevision = intent.bagRevision,
    confirmed = intent.confirmed == true or nil,
  }, continuation, disposition)
end

-- Parks the live Party give child in waiting_action without disposing
-- it, cancels its pointer capture, and fades the outgoing native parent
-- through a bounded mail-open transition. The composer begins only
-- after cutover; a factory failure leaves the old child usable.
---@param request table<string, unknown> fresh composition request
---@param continuation table<string, unknown> parked caller continuation
---@param disposition "party"|"bag" where the parked child reports back
function PartyMenuFlow:_stageMailComposer(request, continuation, disposition)
  local child = assert(self._child, "composition parks a live Party child")
  -- Request validation, the outgoing status read, and the fade are
  -- all gathered before the composer exists; once the factory
  -- returns, storing the transition is the only step left, so the
  -- staged composer has exactly one owner from construction on.
  local staged = {
    operation = "mail_compose",
    targetSlot = assert(request.targetSlot, "composition requests name their recipient slot"),
    itemKey = assert(request.itemKey, "composition requests carry their stationery"),
    partyRevision = assert(request.partyRevision, "composition requests carry the party revision"),
    bagRevision = assert(request.bagRevision, "composition requests carry the bag revision"),
    confirmed = request.confirmed,
  }
  local childStatus = self._lastChildStatus or child:status()
  local fade = StandardFade.new({ direction = "out", color = 0 })
  child:cancelPointerCapture()
  local ok, composer = pcall(self._makeMailComposer, request)
  if not ok then
    error(composer, 0)
  end
  assert(type(composer) == "table", "the fresh factory builds one composer")
  self._transition = {
    kind = "mail_open",
    phase = "app_exit",
    fade = fade,
    page = PAGE.MAIL_COMPOSE,
    continuation = staged,
    child = composer,
    childStatus = childStatus,
    parked = { page = self._page, continuation = continuation, disposition = disposition, request = staged },
  }
end

-- Routes one finished letter: an accepted letter previews and commits
-- exactly once through MailActions, then reports the existing give
-- feedback on a fresh Party browse focused on the recipient; a
-- cancelled letter resumes the parked Party child with its original
-- disposition so it unwinds to its origin.
---@param result table<string, unknown> composer one-shot result
function PartyMenuFlow:_routeMailResult(result)
  local parked = assert(self._mailParked, "letter results resume their parked Party child")
  local continuation = assert(parked.continuation, "parked Mail keeps its caller continuation")
  local composer = assert(self._child, "letter results dispose their composer")
  assert(self._page == PAGE.MAIL_COMPOSE, "letter results arrive on the compose page")
  if result.kind == "cancelled" then
    composer:dispose()
    self._child = parked.child
    self._page = parked.page
    self._continuation = continuation
    self._mailParked = nil
    parked.child:completeAction({ kind = "cancelled", disposition = parked.disposition })
    return
  end
  assert(result.kind == "submitted", "letters submit or cancel")
  local letter = assert(result.letter, "submitted letters carry their authored value")
  local staged = assert(parked.request, "parked Mail keeps its composition request")
  local intent = self._mailActions:preview({
    kind = "composeGiveMail",
    targetSlot = staged.targetSlot,
    itemKey = staged.itemKey,
    partyRevision = staged.partyRevision,
    bagRevision = staged.bagRevision,
    confirmed = staged.confirmed,
    letter = letter,
  })
  if intent.kind ~= "ready" then
    -- Consent drift or a failed draft replays through the parked Party
    -- controller: a fresh confirmation re-preflights and stages a new
    -- composer, while a hard refusal unwinds silently with custody
    -- unchanged.
    if intent.kind == "needs_confirmation" then
      composer:dispose()
      self._child = parked.child
      self._page = parked.page
      self._continuation = continuation
      self._mailParked = nil
      parked.child:completeAction({
        kind = "needs_confirmation",
        disposition = parked.disposition,
        message = {
          templateKey = "switchHeldPrompt",
          displayName = Mon.displayName(self._mons:partyMon(staged.targetSlot), self._mons:catalog()),
          itemNames = {
            assert(
              self._assets.itemCatalog:item(assert(self._mons:partyMon(staged.targetSlot).heldItem)).name,
              "the item catalog publishes its display name"
            ),
          },
        },
      })
      return
    end
    local refusal = self:_mailRefusalCompletion(intent.reason, parked.disposition)
    composer:dispose()
    self._child = parked.child
    self._page = parked.page
    self._continuation = continuation
    self._mailParked = nil
    parked.child:completeAction(refusal)
    return
  end
  local outcome = self._mailActions:commit(intent)
  if outcome.kind ~= "changed" then
    local refusal = self:_mailRefusalCompletion(outcome.reason or outcome.kind, parked.disposition)
    composer:dispose()
    self._child = parked.child
    self._page = parked.page
    self._continuation = continuation
    self._mailParked = nil
    parked.child:completeAction(refusal)
    return
  end
  local completion = self:_giveCompletion(outcome, staged.targetSlot, staged.itemKey, parked.disposition)
  composer:dispose()
  parked.child:dispose()
  self._mailParked = nil
  self:_replace(PAGE.PARTY_BROWSE, {
    focusSlot = staged.targetSlot,
    initialMessage = assert(completion.message, "committed letters report their give feedback"),
  })
end

-- Routes a party target selection for a bag-originated operation: the
-- item identity rides the continuation, the mon rides the intent.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeTargetIntent(intent)
  local continuation = assert(self._continuation, "target selections resolve a captured item")
  local operation = assert(continuation.operation, "continuations name their operation")
  assert(operation == "use" or operation == "give", "target selections resolve bag operations")
  if not self:_continuationCurrent(continuation) then
    self:_rewind(continuation)
    return
  end
  local itemKey = assert(continuation.itemKey, "bag operations capture their item")
  if operation == "give" then
    if self:_isMailItem(itemKey) then
      self:_routeMailTargetIntent(intent, continuation, itemKey)
      return
    end
    if intent.confirmed == true then
      continuation.slot = assert(intent.slot, "confirmed target requests name their slot")
      continuation.partyRevision = assert(intent.partyRevision, "confirmed target requests carry their party revision")
      continuation.bagRevision = assert(intent.bagRevision, "confirmed target requests carry their bag revision")
      self:_routeGiveIntent(intent)
      return
    end
    -- Initial selections never claim confirmation: the preview decides
    -- whether the exchange needs the replacement question.
    local request = {
      kind = "give",
      slot = assert(intent.slot, "target selections name their slot"),
      partyRevision = assert(intent.partyRevision, "target selections carry the party revision"),
      bagRevision = assert(intent.bagRevision, "target selections carry the bag revision"),
      item = itemKey,
    }
    local decision = self._partyActions:preview(request)
    local slot = assert(intent.slot, "target selections name their slot")
    continuation.slot = slot
    continuation.partyRevision = assert(intent.partyRevision, "target selections carry the party revision")
    continuation.bagRevision = assert(intent.bagRevision, "target selections carry the bag revision")
    local displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog())
    if decision.kind == "needs_confirmation" then
      local heldKey = assert(self._mons:partyMon(slot).heldItem, "the target mon carries its held item")
      local heldItem = self._assets.itemCatalog:item(heldKey)
      local heldItemName = assert(heldItem.name, "the item catalog publishes its display name")
      self:_completeParty({
        kind = "needs_confirmation",
        disposition = "bag",
        message = {
          templateKey = "switchHeldPrompt",
          displayName = displayName,
          itemNames = { heldItemName },
        },
      })
      return
    end
    if decision.kind ~= "ready" then
      self:_completeParty(self:_giveCompletion(decision, slot, itemKey, "bag"))
      return
    end
    local outcome = self._partyActions:commit(request)
    self:_completeParty(self:_giveCompletion(outcome, slot, itemKey, "bag"))
    return
  end
  if self:_useKind(itemKey) == "machine" then
    self:_routeTeach(intent, continuation, itemKey)
    return
  end
  self:_routeUse(intent, continuation, itemKey)
end

-- Resolves a held-item request through PartyActions and sends only
-- presentation data back to the Party child.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeGiveIntent(intent)
  local continuation = assert(self._continuation, "held-item requests carry their caller")
  local slot = assert(continuation.slot, "held-item requests capture their slot")
  if not self:_continuationCurrent(continuation) then
    if continuation.returnPage == PAGE.BAG_BROWSE then
      self:_rewind(continuation)
    else
      self:_completeParty({ kind = "stale", disposition = "party" })
    end
    return
  end
  local pickedItem = assert(intent.item, "held-item requests name their item")
  if self:_isMailItem(pickedItem) then
    self:_routeMailGiveIntent(intent, continuation, pickedItem)
    return
  end
  local request = {
    kind = "give",
    slot = assert(intent.slot, "held-item requests name their slot"),
    partyRevision = assert(intent.partyRevision, "held-item requests carry their party revision"),
    bagRevision = assert(intent.bagRevision, "held-item requests carry their bag revision"),
    item = pickedItem,
    confirmed = intent.confirmed == true or nil,
  }
  assert(request.slot == slot, "held-item continuation keeps its original slot")
  assert(request.item == continuation.itemKey, "held-item continuation keeps its picked item")
  local decision = self._partyActions:preview(request)
  local disposition = continuation.returnPage == PAGE.PARTY_BROWSE and "party" or "bag"
  if decision.kind == "needs_confirmation" then
    local oldKey = assert(self._mons:partyMon(slot).heldItem, "the target mon carries its held item")
    local oldItem = self._assets.itemCatalog:item(oldKey)
    local oldItemName = assert(oldItem.name, "the item catalog publishes its display name")
    local displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog())
    self:_completeParty({
      kind = "needs_confirmation",
      disposition = disposition,
      message = {
        templateKey = "switchHeldPrompt",
        displayName = displayName,
        itemNames = { oldItemName },
      },
    })
    return
  end
  if decision.kind ~= "ready" then
    self:_completeParty(self:_giveCompletion(decision, slot, request.item, disposition))
    return
  end
  local outcome = self._partyActions:commit(request)
  self:_completeParty(self:_giveCompletion(outcome, slot, request.item, disposition))
end

---@param outcome table<string, unknown>
---@param slot integer
---@param itemKey string
---@param disposition "party"|"bag"
---@return table<string, unknown>
function PartyMenuFlow:_giveCompletion(outcome, slot, itemKey, disposition)
  ---@type table<string, unknown>
  local completion = { kind = outcome.kind, disposition = disposition }
  if outcome.kind == "changed" then
    local item = self._assets.itemCatalog:item(itemKey)
    local message
    if type(outcome.before) == "table" and outcome.before.heldItem ~= "NONE" then
      local oldItem = self._assets.itemCatalog:item(outcome.before.heldItem)
      local oldItemName = assert(oldItem.name, "the item catalog publishes its display name")
      local newItemName = assert(item.name, "the item catalog publishes its display name")
      message = {
        templateKey = "switchHeldResult",
        displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
        itemNames = { oldItemName, newItemName },
      }
    else
      message = self:_giveHeldItemMessage(slot, itemKey)
    end
    completion.message = message
  elseif outcome.kind == "bag_full" then
    completion.message = { templateKey = "bagFull" }
  elseif outcome.kind == "cannot_hold" then
    -- Retail Griseous Orb species refusal (00189): names the mon and the orb.
    local item = self._assets.itemCatalog:item(itemKey)
    local itemName = assert(item.name, "the item catalog publishes its display name")
    completion.message = {
      templateKey = "cannotHold",
      displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
      itemNames = { itemName },
    }
  elseif outcome.kind == "feature_unavailable" then
    -- Retail held-Mail refusal for ordinary items (00078): the mon must
    -- shed its Mail before it may hold anything else.
    completion.message = { templateKey = "heldMail" }
  end
  return completion
end

-- Builds the Party completion for one committed medicine/effect use.
-- Retail sound/visual policy (party_menu_items.c): HP restoration,
-- revives, status cures, PP restoration, and transfers play SEQ_SE_DP_
-- KAIFUKU with 1-HP-per-tick bar motion; vitamins play it without bar
-- motion; reduction berries, TM/HM teaching, and level gains stay silent.
-- Messages reuse the retail party templates (msg_0300) except effort
-- changes, whose stat-specific copies need a stat placeholder the party
-- text pipeline does not lower yet; those ride literal English text.
---@param outcome table<string, unknown> the committed PartyActions outcome with feedback
---@param slot integer the acted party slot
---@param itemKey string the used item behind the committed outcome
---@return table<string, unknown> the controller completion with feedback, sound, and message
function PartyMenuFlow:_useCompletion(outcome, slot, itemKey)
  local completion = { kind = outcome.kind, feedback = outcome.feedback }
  if outcome.kind ~= "changed" then
    -- Every unusable selection reports no effect (retail
    -- party_menu.c HandleUseItemOnMon msg 102) before the exit.
    if outcome.kind == "no_effect" or outcome.kind == "ineligible" or outcome.kind == "feature_unavailable" then
      completion.message = { templateKey = "noEffect" }
    end
    return completion
  end
  local feedback = assert(outcome.feedback, "committed uses carry feedback")
  assert(type(feedback) == "table", "committed uses carry feedback")
  local textKey = assert(feedback.textKey, "use feedback names its result")
  assert(type(textKey) == "string", "use feedback names its result")
  local bindings = feedback.bindings
  assert(type(bindings) == "table", "use feedback carries bindings")
  local displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog())
  if textKey == "hp_restored" then
    completion.sound = "SEQ_SE_DP_KAIFUKU"
    local amount = bindings.amount
    if type(amount) ~= "number" then
      error("use feedback amount is not a number: " .. type(amount) .. " " .. tostring(amount), 2)
    end
    completion.message = {
      templateKey = "hpRestored",
      displayName = displayName,
      quantities = { amount },
    }
  elseif textKey == "revived" then
    completion.sound = "SEQ_SE_DP_KAIFUKU"
    completion.message = { templateKey = "revived", displayName = displayName }
  elseif textKey == "sacred_ash" then
    completion.sound = "SEQ_SE_DP_KAIFUKU"
    local slots = assert(feedback.slots, "sacred ash feedback visits its slots")
    assert(type(slots) == "table" and #slots > 0, "sacred ash feedback names its revived slots")
    local slotMessages = {}
    for _, entry in ipairs(slots) do
      local revivedSlot = assert(entry.slot, "sacred ash feedback names its slot")
      slotMessages[#slotMessages + 1] = {
        slot = revivedSlot,
        message = {
          templateKey = "revived",
          displayName = Mon.displayName(self._mons:partyMon(revivedSlot), self._mons:catalog()),
        },
      }
    end
    completion.slotMessages = slotMessages
  elseif textKey == "status_cured" then
    completion.sound = "SEQ_SE_DP_KAIFUKU"
    completion.message = { templateKey = "statusCured", displayName = displayName }
  elseif textKey == "pp_restored" then
    completion.sound = "SEQ_SE_DP_KAIFUKU"
    completion.message = { templateKey = "ppRestored", displayName = displayName }
  elseif textKey == "pp_boosted" then
    completion.sound = "SEQ_SE_DP_KAIFUKU"
    local moveKey = assert(bindings.move, "PP boosts name their move")
    assert(type(moveKey) == "string", "PP boosts name their move")
    local moveName = assert(self._assets.monCatalog:move(moveKey).name, "the mon catalog names its moves")
    completion.message = { templateKey = "ppBoosted", displayName = displayName, moveNames = { moveName } }
  elseif textKey == "level_up" then
    completion.message = {
      templateKey = "levelUp",
      displayName = displayName,
      quantities = { (assert(bindings.level, "level gains name their level")) },
    }
  elseif textKey == "ev_changed" or textKey == "friendship_changed" then
    -- Retail vitamins (positive effort deltas) play the recovery sound
    -- via StatusHealEtc; reduction berries ride the silent EVDown path.
    if textKey == "ev_changed" and self:_useIsVitamin(itemKey) then
      completion.sound = "SEQ_SE_DP_KAIFUKU"
    end
    local statKey = self:_useStatKey(itemKey)
    local statName = statKey ~= nil and self:_statDisplayName(statKey) or nil
    if statName ~= nil then
      completion.text = displayName .. "'s " .. statName .. " changed!"
    else
      completion.text = displayName .. " changed!"
    end
  else
    completion.message = { templateKey = "noEffect" }
  end
  return completion
end

-- Reads the effort stat behind one use for the literal English effort
-- message: the first declared change wins, matching the single-stat
-- retail vitamin/berry copies (party_menu_items.c GetItemUseMessage
-- buffers the item's stat, not the planner's staged delta).
---@param itemKey string the used item behind the committed outcome
---@return string? the effort stat key or nil without a declared change
function PartyMenuFlow:_useStatKey(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  local partyUse = definition.partyUse
  if type(partyUse) ~= "table" then
    return nil
  end
  local changes = (partyUse --[[@as table<string, unknown>]]).changes
  if type(changes) ~= "table" then
    return nil
  end
  local first = (changes --[[@as table<integer, table<string, unknown>>]])[1]
  if type(first) ~= "table" then
    return nil
  end
  local stat = first.stat
  if type(stat) ~= "string" then
    return nil
  end
  return stat
end

-- Answers whether one effort item is a vitamin (positive first delta) or
-- a reduction berry: only vitamins play the recovery sound.
---@param itemKey string
---@return boolean
function PartyMenuFlow:_useIsVitamin(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  local partyUse = definition.partyUse
  if type(partyUse) ~= "table" then
    return false
  end
  local changes = (partyUse --[[@as table<string, unknown>]]).changes
  if type(changes) ~= "table" then
    return false
  end
  local first = (changes --[[@as table<integer, table<string, unknown>>]])[1]
  if type(first) ~= "table" then
    return false
  end
  local delta = first.delta
  return type(delta) == "number" and delta > 0
end

-- Displays one effort stat key in the literal English effort message.
---@param statKey string
---@return string
function PartyMenuFlow:_statDisplayName(statKey)
  local names = {
    hp = "HP",
    attack = "Attack",
    defense = "Defense",
    speed = "Speed",
    specialAttack = "Sp. Atk",
    specialDefense = "Sp. Def",
  }
  local name = names[statKey]
  assert(type(name) == "string", "effort changes name a known stat")
  return name
end

-- Builds the Party completion for one committed machine teaching: the
-- retail TM/HM path (party_menu_items.c HandleUseTMHMonMon) shows its
-- learned copy with no sound and no bar motion.
---@param outcome table<string, unknown> the committed PartyActions outcome with feedback
---@param slot integer the acted party slot
---@param itemKey string the machine behind the teaching
---@return table<string, unknown> the controller completion with feedback and message
function PartyMenuFlow:_teachCompletion(outcome, slot, itemKey)
  local completion = { kind = outcome.kind, feedback = outcome.feedback }
  if outcome.kind ~= "changed" then
    if outcome.kind == "no_effect" then
      completion.message = { templateKey = "noEffect" }
    elseif outcome.kind == "known" or outcome.kind == "incompatible" then
      if outcome.kind == "incompatible" and outcome.reason == "egg" then
        -- Retail answers an egg selection with msg 102, not the
        -- incompatible copy (party_menu.c Subtask_UseTMHM).
        completion.message = { templateKey = "noEffect" }
      else
        local templateKey = outcome.kind == "known" and "teachKnown" or "teachIncompatible"
        local moveKey = self:_teachingMove(itemKey)
        local moveName = assert(self._assets.monCatalog:move(moveKey).name, "the mon catalog names its moves")
        completion.message = {
          templateKey = templateKey,
          displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
          moveNames = { moveName },
        }
      end
    end
    return completion
  end
  local feedback = assert(outcome.feedback, "committed teachings carry feedback")
  assert(type(feedback) == "table", "committed teachings carry feedback")
  local bindings = assert(feedback.bindings, "teach feedback carries bindings")
  assert(type(bindings) == "table", "teach feedback carries bindings")
  local moveKey = assert(bindings.move, "teach feedback names its move")
  assert(type(moveKey) == "string", "teach feedback names its move")
  local moveName = assert(self._assets.monCatalog:move(moveKey).name, "the mon catalog names its moves")
  completion.message = {
    templateKey = "learned",
    displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
    moveNames = { moveName },
  }
  return completion
end

-- Builds the Party completion for one committed HP transfer: the donor
-- and recipient legs animate sequentially with the second recovery sound
-- before the recipient leg (party_menu.c Softboiled subtask), then the
-- restoration copy names the recipient and received amount.
---@param outcome table<string, unknown> the committed PartyActions outcome with feedback
---@return table<string, unknown> the controller completion with feedback and message
function PartyMenuFlow:_transferCompletion(outcome)
  local completion = { kind = outcome.kind, feedback = outcome.feedback }
  if outcome.kind ~= "changed" then
    if outcome.kind == "no_effect" or outcome.kind == "ineligible" then
      completion.message = { templateKey = "noEffect" }
    end
    return completion
  end
  local feedback = assert(outcome.feedback, "committed transfers carry feedback")
  assert(type(feedback) == "table", "committed transfers carry feedback")
  local bindings = assert(feedback.bindings, "transfer feedback carries bindings")
  assert(type(bindings) == "table", "transfer feedback carries bindings")
  local slots = assert(feedback.slots, "transfer feedback carries both legs")
  assert(type(slots) == "table" and slots[2] ~= nil, "transfer feedback carries both legs")
  local recipient = assert(slots[2].slot, "transfer feedback names its recipient")
  assert(type(recipient) == "number", "transfer feedback names its recipient")
  completion.message = {
    templateKey = "hpRestored",
    displayName = Mon.displayName(self._mons:partyMon(recipient), self._mons:catalog()),
    quantities = { (assert(bindings.amount, "transfers name their received amount")) },
  }
  return completion
end

-- Routes a medicine/effect use: preview first, commit ready outcomes with
-- a visible completion, detour power-point choices through the picker,
-- evolve stones through the evolution scene, and report refusals without
-- publishing or consuming. Every terminal message closes back to the bag
-- once acknowledged, like the retail post-message exit
-- (party_menu_items.c WaitTextPrinterThenExit).
---@param intent table<string, unknown>
---@param continuation table<string, unknown>
---@param itemKey string
function PartyMenuFlow:_routeUse(intent, continuation, itemKey)
  local slot = assert(intent.slot, "target selections name their slot")
  local request = {
    kind = "use_item",
    slot = slot,
    partyRevision = assert(intent.partyRevision, "target selections carry the party revision"),
    bagRevision = assert(intent.bagRevision, "target selections carry the bag revision"),
    item = itemKey,
  }
  local decision = self._partyActions:preview(request)
  if decision.kind == "stale" then
    self:_rewind(continuation)
    return
  end
  if decision.kind == "needs_move" then
    local definition = self._assets.itemCatalog:item(itemKey)
    local partyUse = assert(definition.partyUse, "usable items carry their effect")
    assert(type(partyUse) == "table", "usable items carry their effect")
    local context = "pp_restore"
    if partyUse.boost ~= nil then
      context = "pp_up"
    end
    continuation.operation = "use_move"
    continuation.slot = slot
    continuation.pickerRequest = { context = context }
    self:_replace(PAGE.MOVE_PICK, continuation)
    return
  end
  if decision.kind == "evolution" then
    -- Retail stones (party_menu.c PartyMenu_HandleUseItemOnMon) leave the
    -- Party menu straight into a non-cancelable item evolution; the stone
    -- is spent together with the published evolution.
    self:_openEvolution(slot, { kind = "item", item = itemKey }, "field_item", itemKey, continuation.returnPage)
    return
  end
  if decision.kind ~= "ready" then
    local completion = self:_useCompletion({ kind = decision.kind }, slot, itemKey)
    completion.continues = true
    self._closingBeats = {}
    self:_completeParty(completion)
    return
  end
  local outcome = self._partyActions:commit(request)
  if outcome.kind ~= "changed" then
    self:_rewind(continuation)
    return
  end
  local completion = self:_useCompletion(outcome, slot, itemKey)
  local feedback = outcome.feedback
  if outcome.kind == "changed" and type(feedback) == "table" and feedback.textKey == "level_up" then
    -- Retail Rare Candy (party_menu_items.c PartyMenu_ItemUseFunc_LevelUp)
    -- commits the level and spend first, then shows the stat windows and
    -- runs the learning loop before the final evolution check.
    local moves = {}
    for _, opportunity in ipairs(assert(feedback.learning, "level gains report their learning")) do
      moves[#moves + 1] = opportunity.move
    end
    self._levelUp = {
      slot = slot,
      itemKey = itemKey,
      returnPage = assert(continuation.returnPage, "item uses name their return page"),
      partyRevision = self._mons:partyRevision(),
      bagRevision = self._bag:revision(),
      moves = moves,
      index = 0,
      beats = {},
    }
    completion.levelUpStats = { before = feedback.statsBefore, after = feedback.statsAfter }
    completion.continues = true
  else
    -- Ordinary uses close back to the bag once acknowledged, like the
    -- retail post-message exit.
    completion.continues = true
    self._closingBeats = {}
  end
  self:_completeParty(completion)
end

-- The detached bag quantities behind evolution side-product checks.
---@return table<string, integer>
function PartyMenuFlow:_inventorySnapshot()
  local inventory = {}
  for _, pocket in ipairs(BagSave.POCKET_ORDER) do
    for _, entry in ipairs(self._bag:pocketItems(pocket)) do
      inventory[entry.item] = (inventory[entry.item] or 0) + entry.quantity
    end
  end
  return inventory
end

-- The evolution trigger context over the live party, bag, and sampled
-- world facts; nil while the field clock is unreadable.
---@param trigger table<string, unknown>
---@return table<string, unknown>?
function PartyMenuFlow:_evolutionContext(trigger)
  local world = self._evolutionWorld()
  if world == nil then
    return nil
  end
  local party = {}
  for slot = 0, self._mons:partyCount() - 1 do
    party[#party + 1] = self._mons:partyMon(slot)
  end
  return {
    trigger = trigger,
    timeOfDay = world.timeOfDay,
    mapId = world.mapId,
    location = self._mons:currentMapSection(),
    party = party,
    inventory = self:_inventorySnapshot(),
  }
end

-- Leaves the Party child for the evolution scene (start_menu.c
-- Task_StartMenu_Evolution): the scene re-plans from the live subject, and
-- the Bag reopens after it. Without readable world facts the scene stays
-- closed and the Bag reopens directly.
---@param slot integer
---@param trigger table<string, unknown>
---@param source string
---@param itemKey string?
---@param returnPage string
function PartyMenuFlow:_openEvolution(slot, trigger, source, itemKey, returnPage)
  self._levelUp = nil
  local context = self:_evolutionContext(trigger)
  if context == nil then
    self:_replace(returnPage, nil)
    return
  end
  self:_replace(PAGE.EVOLUTION, {
    slot = slot,
    subject = self._mons:partyMon(slot),
    context = context,
    source = source,
    itemKey = itemKey,
    returnPage = returnPage,
    partyRevision = self._mons:partyRevision(),
    bagRevision = self._bag:revision(),
  })
end

-- Publishes one finished evolution scene and reopens the Bag. A completed
-- scene publishes the evolved mon with its side products and spends;
-- a cancelled one publishes nothing.
---@param result table<string, unknown>
function PartyMenuFlow:_routeEvolutionResult(result)
  local continuation = assert(self._continuation, "evolution results resolve their scene request")
  if result.kind == "evolution_complete" then
    local outcome = self._partyActions:commit({
      kind = "evolve",
      slot = continuation.slot,
      partyRevision = continuation.partyRevision,
      bagRevision = continuation.bagRevision,
      item = continuation.itemKey,
      evolution = assert(result.staged, "completed evolutions carry their staged result"),
    })
    assert(outcome.kind == "changed", "a completed evolution publishes over its pinned revisions")
  else
    assert(result.kind == "evolution_cancelled", "evolution scenes complete or cancel")
  end
  self:_replace(continuation.returnPage, nil)
end

-- Advances the Rare Candy learning loop by one beat: queued messages
-- first, then a pending question after a picker return, then the next
-- level-up move (free slots learn at once, full sets ask), and finally the
-- level evolution check on the resulting mon.
function PartyMenuFlow:_advanceLevelUp()
  local levelUp = assert(self._levelUp, "learning beats advance an open loop")
  if levelUp.partyRevision ~= self._mons:partyRevision() or levelUp.bagRevision ~= self._bag:revision() then
    self._levelUp = nil
    self:_replace(levelUp.returnPage, nil)
    return
  end
  local beat = table.remove(levelUp.beats, 1)
  if beat ~= nil then
    self:_completeParty({ kind = "changed", message = beat, continues = true })
    return
  end
  if levelUp.pickPending == true then
    -- The forget prompt (msg 60) was acknowledged: retail exits to the
    -- Summary picker only after printing it (LevelUpPromptForgetMove).
    levelUp.pickPending = nil
    self:_replace(PAGE.MOVE_PICK, {
      operation = "level_up_pick",
      slot = levelUp.slot,
      returnPage = levelUp.returnPage,
      pickerRequest = {
        context = "replace_machine",
        protected = protectedRows(self._mons, self._assets.monCatalog, self._assets.itemCatalog, levelUp.slot),
        prospectiveMove = assert(levelUp.pending, "learning questions name the pending move"),
      },
    })
    return
  end
  local replacement = levelUp.replacement
  if replacement ~= nil then
    levelUp.replacement = nil
    local outcome = self._partyActions:commit({
      kind = "learn_move",
      slot = levelUp.slot,
      partyRevision = levelUp.partyRevision,
      bagRevision = levelUp.bagRevision,
      move = replacement.move,
      moveSlot = replacement.moveSlot,
      expectedOldMove = replacement.expectedOldMove,
    })
    if outcome.kind == "stale" then
      self._levelUp = nil
      self:_replace(levelUp.returnPage, nil)
      return
    end
    assert(outcome.kind == "changed", "a picked replacement publishes after its forgetting message")
    levelUp.partyRevision = assert(outcome.partyRevision, "a published move advances the pinned party revision")
    levelUp.bagRevision = assert(outcome.bagRevision, "a published move advances the pinned bag revision")
    self:_completeParty({
      kind = "changed",
      message = self:_levelUpMessage("learned", { replacement.move }),
      continues = true,
    })
    return
  end
  local resume = levelUp.resumeQuestion
  if resume ~= nil then
    levelUp.resumeQuestion = nil
    self:_askLevelUp(resume)
    return
  end
  while true do
    levelUp.index = levelUp.index + 1
    local move = levelUp.moves[levelUp.index]
    if move == nil then
      break
    end
    local outcome = self._partyActions:commit({
      kind = "learn_move",
      slot = levelUp.slot,
      partyRevision = levelUp.partyRevision,
      bagRevision = levelUp.bagRevision,
      move = move,
    })
    if outcome.kind == "changed" then
      levelUp.partyRevision = assert(outcome.partyRevision, "a published move advances the pinned party revision")
      levelUp.bagRevision = assert(outcome.bagRevision, "a published move advances the pinned bag revision")
      self:_completeParty({
        kind = "changed",
        message = self:_levelUpMessage("levelUpLearned", { move }),
        continues = true,
      })
      return
    end
    if outcome.kind == "needs_replacement" then
      levelUp.pending = move
      self:_askLevelUp("learn")
      return
    end
    assert(outcome.kind == "known", "level-up learning learns, asks, or skips a known move")
  end
  local slot = levelUp.slot
  local returnPage = levelUp.returnPage
  self._levelUp = nil
  local context = self:_evolutionContext({ kind = "level" })
  if context ~= nil and Evolution.check(self._mons:partyMon(slot), context, self._mons:catalog()) ~= nil then
    self:_openEvolution(slot, { kind = "level" }, "field_level", nil, returnPage)
    return
  end
  self:_replace(returnPage, nil)
end

---@param templateKey string
---@param moves string[]
---@return table<string, unknown>
function PartyMenuFlow:_levelUpMessage(templateKey, moves)
  local levelUp = assert(self._levelUp, "learning messages name the loop subject")
  local moveNames = {}
  for _, move in ipairs(moves) do
    moveNames[#moveNames + 1] = assert(self._assets.monCatalog:move(move).name, "the mon catalog names its moves")
  end
  return {
    templateKey = templateKey,
    displayName = Mon.displayName(self._mons:partyMon(levelUp.slot), self._mons:catalog()),
    moveNames = moveNames,
  }
end

-- Opens one learning question: the full-set delete question (msg 53) or
-- the stop-trying question (msg 56).
---@param question "learn"|"stop"
function PartyMenuFlow:_askLevelUp(question)
  local levelUp = assert(self._levelUp, "learning questions belong to an open loop")
  local move = assert(levelUp.pending, "learning questions name the pending move")
  levelUp.asking = question
  local templateKey = question == "learn" and "learnMove" or "stopTeach"
  self:_completeParty({ kind = "changed", question = self:_levelUpMessage(templateKey, { move }) })
end

-- Routes one learning-loop intent from the Party child: continues advance
-- the loop and answers resolve the open question. YES to the delete
-- question opens the protected move picker; NO asks whether to stop; YES
-- to stopping declines the move.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeLevelUpIntent(intent)
  local levelUp = assert(self._levelUp, "learning intents belong to an open loop")
  if levelUp.partyRevision ~= self._mons:partyRevision() or levelUp.bagRevision ~= self._bag:revision() then
    self._levelUp = nil
    self:_replace(levelUp.returnPage, nil)
    return
  end
  if intent.kind == "continue" then
    self:_advanceLevelUp()
    return
  end
  assert(intent.kind == "answer", "learning intents continue or answer")
  local asking = assert(levelUp.asking, "answers resolve an open question")
  levelUp.asking = nil
  local move = assert(levelUp.pending, "answers resolve the pending move")
  if asking == "learn" then
    if intent.choice == "yes" then
      levelUp.pickPending = true
      self:_completeParty({
        kind = "changed",
        message = { templateKey = "forgetMove" },
        continues = true,
      })
      return
    end
    self:_askLevelUp("stop")
    return
  end
  if intent.choice == "yes" then
    levelUp.pending = nil
    self:_completeParty({
      kind = "changed",
      message = self:_levelUpMessage("didNotLearn", { move }),
      continues = true,
    })
    return
  end
  self:_askLevelUp("learn")
end

-- Resolves the learning loop's move picker: a chosen row replaces its
-- move and queues the forgot/learned messages, while backing out asks
-- whether to stop learning; either way the Party child reopens and
-- resumes the loop (party_menu_items.c LevelUpDoLearnMove).
---@param moveSlot integer?
function PartyMenuFlow:_resolveLevelUpPick(moveSlot)
  local levelUp = assert(self._levelUp, "learning picks resume an open loop")
  local move = assert(levelUp.pending, "learning picks resolve the pending move")
  if moveSlot == nil then
    levelUp.resumeQuestion = "stop"
  else
    local forgotten =
      assert(self._mons:partyMon(levelUp.slot).moves[moveSlot + 1], "a replacement picks a present move slot")
    levelUp.replacement = { move = move, moveSlot = moveSlot, expectedOldMove = forgotten.move }
    levelUp.pending = nil
    levelUp.beats[#levelUp.beats + 1] = self:_levelUpMessage("forgotMove", { forgotten.move })
  end
  self:_replace(PAGE.PARTY_BROWSE, { resumeSlot = levelUp.slot })
end

-- Resolves the move the selected machine would teach: the item record
-- names its native move identity, the mon catalog folds it to the stored
-- move key, and the picker previews that key without owning it.
---@param itemKey string
---@return string move key behind the machine
function PartyMenuFlow:_teachingMove(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  local nativeId = assert(definition.tmhmMoveNativeId, "machines carry their native move identity")
  assert(type(nativeId) == "number", "machine move identities are numeric")
  return self._assets.monCatalog:moveKeyByNativeId(nativeId)
end

-- Computes the retail TM/HM target stamps (party_context_menu.c
-- DrawPartyMonsList_UseTMHM) for one machine: known moves stamp LEARNED,
-- incompatible sets (including eggs) stamp UNABLE, and every other
-- occupied slot stamps ABLE, full sets included. Read-only through
-- the pure teaching planner, so a spent machine still stamps the
-- reopened target behind its beats.
---@param itemKey string
---@return table<integer, string>
function PartyMenuFlow:_compatStamp(itemKey)
  local catalogs = { items = self._assets.itemCatalog, mons = self._assets.monCatalog }
  local context = { location = self._mons:currentMapSection() }
  local markers = {}
  for slot = 0, self._mons:partyCount() - 1 do
    local mon = self._mons:partyMon(slot)
    if mon.isEgg == true then
      markers[slot] = "unable"
    else
      local planned = MachineTeaching.plan({ mon = mon, item = itemKey }, catalogs, context)
      if planned.kind == "known" then
        markers[slot] = "learned"
      elseif planned.kind == "incompatible" then
        markers[slot] = "unable"
      else
        assert(
          planned.kind == "candidate" or planned.kind == "needs_replacement",
          "teach stamps plan a decided machine, got " .. tostring(planned.kind)
        )
        markers[slot] = "able"
      end
    end
  end
  return markers
end

-- Whether the item is an evolution stone: a deferred party use whose
-- reason is evolution (handled by _routeUse's evolution branch).
---@param itemKey string
---@return boolean
function PartyMenuFlow:_isStoneUse(itemKey)
  local definition = self._assets.itemCatalog:item(itemKey)
  local partyUse = definition.partyUse
  return type(partyUse) == "table" and partyUse.kind == "deferred" and partyUse.reason == "evolution"
end

-- Computes the retail evolution-stone target stamps
-- (party_context_menu.c DrawPartyMonsList_UseEvoStone): eggs and mons
-- the stone cannot evolve stamp UNABLE, every other occupied slot
-- stamps ABLE. Read-only through the pure evolution predicate the
-- item planner shares, so the stamps survive reopened targets.
---@param itemKey string
---@return table<integer, string>
function PartyMenuFlow:_stoneCompatStamp(itemKey)
  local catalog = self._assets.monCatalog
  local markers = {}
  for slot = 0, self._mons:partyCount() - 1 do
    local mon = self._mons:partyMon(slot)
    if mon.isEgg == true then
      markers[slot] = "evoUnable"
    else
      local trigger = { trigger = { kind = "item", item = itemKey } }
      markers[slot] = Evolution.check(mon, trigger, catalog) ~= nil and "evoAble" or "evoUnable"
    end
  end
  return markers
end

-- Builds one teach-dialogue question: the full-set delete question
-- (msg 53, answered by the move picker) or the stop-trying question
-- (msg 56). Both name the mon and the machine move like the retail
-- copies.
---@param phase "learn"|"stop"
---@param slot integer
---@param itemKey string
---@return table<string, unknown>
function PartyMenuFlow:_teachQuestion(phase, slot, itemKey)
  local moveKey = self:_teachingMove(itemKey)
  local moveName = assert(self._assets.monCatalog:move(moveKey).name, "the mon catalog names its moves")
  return {
    templateKey = phase == "learn" and "learnMove" or "stopTeach",
    displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
    moveNames = { moveName },
  }
end

-- Builds the did-not-learn report (msg 59) for a declined machine:
-- the mon did not learn the machine move, and nothing publishes.
---@param slot integer
---@param itemKey string
---@return table<string, unknown>
function PartyMenuFlow:_teachDidNotLearn(slot, itemKey)
  local moveKey = self:_teachingMove(itemKey)
  local moveName = assert(self._assets.monCatalog:move(moveKey).name, "the mon catalog names its moves")
  return {
    templateKey = "didNotLearn",
    displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog()),
    moveNames = { moveName },
  }
end

-- Routes a machine use: free slots commit at once, full sets ask
-- before detouring through the protected picker (retail
-- party_menu_items.c HandleUseTMHMonMon asks msg 53 first), and
-- known/incompatible sets report without publishing or consuming.
-- Every terminal message closes back to the bag once acknowledged,
-- like the retail post-message exit.
---@param intent table<string, unknown>
---@param continuation table<string, unknown>
---@param itemKey string
function PartyMenuFlow:_routeTeach(intent, continuation, itemKey)
  local slot = assert(intent.slot, "target selections name their slot")
  local request = {
    kind = "teach_move",
    slot = slot,
    partyRevision = assert(intent.partyRevision, "target selections carry the party revision"),
    bagRevision = assert(intent.bagRevision, "target selections carry the bag revision"),
    item = itemKey,
  }
  local decision = self._partyActions:preview(request)
  if decision.kind == "stale" then
    self:_rewind(continuation)
    return
  end
  if decision.kind == "needs_replacement" then
    self._teachAsk = { slot = slot, itemKey = itemKey, phase = "learn" }
    self._closingBeats = nil
    self:_completeParty({ kind = "needs_replacement", question = self:_teachQuestion("learn", slot, itemKey) })
    return
  end
  self._teachAsk = nil
  self._closingBeats = {}
  local completion
  if decision.kind ~= "ready" then
    completion = self:_teachCompletion(decision, slot, itemKey)
  else
    local outcome = self._partyActions:commit(request)
    if outcome.kind ~= "changed" then
      self:_rewind(continuation)
      return
    end
    completion = self:_teachCompletion(outcome, slot, itemKey)
  end
  completion.continues = true
  self:_completeParty(completion)
end

-- Routes one target-dialogue continue: advances the queued closing
-- beats, resumes an open teach question on its fresh target, and closes
-- a drained dialogue back to the recorded return page. A moved revision
-- abandons the dialogue instead of publishing.
function PartyMenuFlow:_routeTargetContinue()
  local continuation = assert(self._continuation, "target dialogues resolve their captured item")
  if not self:_continuationCurrent(continuation) then
    self._teachAsk = nil
    self._teachPickPending = nil
    self._teachCommit = nil
    self._closingBeats = nil
    self:_rewind(continuation)
    return
  end
  local beats = self._closingBeats
  if beats ~= nil and #beats > 0 then
    local completion = table.remove(beats, 1)
    assert(type(completion) == "table", "queued beats complete as records")
    completion.kind = "changed"
    completion.continues = true
    self:_completeParty(completion)
    return
  end
  if self._teachPickPending == true then
    -- The forget prompt (msg 60) was acknowledged: retail exits to the
    -- Summary picker only after printing it.
    self._teachPickPending = nil
    assert(continuation.operation == "teach_pick", "a pending teach pick resumes the picker")
    self:_replace(PAGE.MOVE_PICK, continuation)
    return
  end
  local teachCommit = self._teachCommit
  if teachCommit ~= nil then
    -- The forgotten message was acknowledged: retail applies the move
    -- only now (Subtask_TMHMLearnMove), then prints the learned copy.
    self._teachCommit = nil
    local outcome = self._partyActions:commit(teachCommit.request)
    if outcome.kind ~= "changed" then
      self:_rewind(continuation)
      return
    end
    local completion = self:_teachCompletion(outcome, teachCommit.slot, teachCommit.itemKey)
    completion.continues = true
    self._closingBeats = {}
    self:_completeParty(completion)
    return
  end
  local ask = self._teachAsk
  if ask ~= nil then
    self:_completeParty({
      kind = "changed",
      question = self:_teachQuestion(ask.phase, assert(ask.slot), assert(ask.itemKey)),
    })
    return
  end
  if beats ~= nil then
    -- A drained dialogue closes back to the recorded return page:
    -- the empty beat table survives the last acknowledgement so the
    -- terminal continue still routes here.
    self._teachAsk = nil
    self._closingBeats = nil
    self:_replace(assert(continuation.returnPage, "target dialogues name their return page"), nil)
    return
  end
  error("target continues advance beats, questions, or the close", 0)
end

-- Routes one teach answer: resolves the open learn/stop question. YES
-- to the delete question opens the protected picker; NO asks whether
-- to stop; YES to stopping reports the declined move and closes; NO
-- re-asks the delete question. A moved revision abandons the dialogue
-- instead of publishing.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeTeachAnswer(intent)
  local continuation = assert(self._continuation, "teach answers resolve their captured item")
  if not self:_continuationCurrent(continuation) then
    self._teachAsk = nil
    self._closingBeats = nil
    self:_rewind(continuation)
    return
  end
  local ask = assert(self._teachAsk, "answers resolve an open teach question")
  local slot = assert(ask.slot, "teach questions capture their slot")
  local itemKey = assert(ask.itemKey, "teach questions capture their machine")
  if ask.phase == "learn" then
    if intent.choice == "yes" then
      -- Retail prints msg 60 ("which move to forget") and waits for it
      -- before exiting to the picker (TMHMPromptForgetMove).
      self._teachAsk = nil
      self._teachPickPending = true
      continuation.operation = "teach_pick"
      continuation.slot = slot
      continuation.pickerRequest = {
        context = "replace_machine",
        protected = protectedRows(self._mons, self._assets.monCatalog, self._assets.itemCatalog, slot),
        prospectiveMove = self:_teachingMove(itemKey),
      }
      self:_completeParty({ kind = "changed", message = { templateKey = "forgetMove" }, continues = true })
      return
    end
    ask.phase = "stop"
    self:_completeParty({ kind = "changed", question = self:_teachQuestion("stop", slot, itemKey) })
    return
  end
  if intent.choice == "yes" then
    self._teachAsk = nil
    self._closingBeats = {}
    self:_completeParty({ kind = "changed", message = self:_teachDidNotLearn(slot, itemKey), continues = true })
    return
  end
  ask.phase = "learn"
  self:_completeParty({ kind = "changed", question = self:_teachQuestion("learn", slot, itemKey) })
end

-- Resolves a move-picker selection for a pending power-point or teaching
-- operation: revision-qualified commit, then home. PP restores play the
-- retail recovery sound (party_menu_items.c SelectMove success and
-- StatusHealEtc) and return silently to the recorded page; a teaching
-- replacement reopens the target to report the forgotten move and then
-- the learned one (party_menu_items.c Subtask_TMHMLearnMove) before the
-- Bag reopens. A stale pick rewinds instead of publishing.
---@param result table<string, unknown>
function PartyMenuFlow:_resolveMovePick(result)
  local continuation = assert(self._continuation, "move picks resolve a pending operation")
  local operation = assert(continuation.operation, "continuations name their operation")
  assert(operation == "use_move" or operation == "teach_pick", "move picks resolve item operations")
  if not self:_continuationCurrent(continuation) then
    self:_rewind(continuation)
    return
  end
  local kind = operation == "use_move" and "use_item" or "teach_move"
  local slot = assert(continuation.slot, "pending operations capture their slot")
  local itemKey = assert(continuation.itemKey, "pending operations capture their item")
  local moveSlot = assert(result.moveSlot, "picks name their move row")
  local forgottenKey = nil
  if operation == "teach_pick" then
    local forgotten = assert(self._mons:partyMon(slot).moves[moveSlot + 1], "a replacement picks a present move slot")
    forgottenKey = assert(forgotten.move, "replaced entries name their move")
  end
  local request = {
    kind = kind,
    slot = slot,
    partyRevision = assert(result.partyRevision, "picks carry the party revision"),
    bagRevision = assert(continuation.bagRevision, "pending operations capture the bag revision"),
    item = itemKey,
    moveSlot = moveSlot,
  }
  if operation == "teach_pick" then
    -- Retail prints the forgotten message (msg 61) before applying the
    -- replacement (TMHMDoLearnMove, then Subtask_TMHMLearnMove): hold
    -- the commit until that beat is acknowledged in _routeTargetContinue.
    local catalog = self._assets.monCatalog
    local forgottenName = assert(
      catalog:move(assert(forgottenKey, "replacements name their forgotten move")).name,
      "the mon catalog names its moves"
    )
    local displayName = Mon.displayName(self._mons:partyMon(slot), self._mons:catalog())
    self._teachCommit = { request = request, slot = slot, itemKey = itemKey }
    self._teachPickPending = nil
    self._closingBeats = {
      {
        kind = "changed",
        message = { templateKey = "forgotMove", displayName = displayName, moveNames = { forgottenName } },
      },
    }
    self:_replace(PAGE.PARTY_ITEM_TARGET, {
      root = continuation.root,
      returnPage = assert(continuation.returnPage, "continuations name their return page"),
      operation = "use",
      itemKey = itemKey,
      partyRevision = self._mons:partyRevision(),
      bagRevision = self._bag:revision(),
      resumeSlot = slot,
    })
    return
  end
  local outcome = self._partyActions:commit(request)
  if operation == "use_move" then
    -- The move picker consumed its separate Summary child, so a handled PP
    -- outcome completes on the reopened target with its retail message
    -- (party_menu_items.c SelectMove: msg 102 on no effect, StatusHealEtc
    -- on success) before the Bag reopens. Stale results rewind instead.
    if outcome.kind == "stale" then
      self:_rewind(continuation)
      return
    end
    local completion = self:_useCompletion(outcome, slot, itemKey)
    if completion.message ~= nil then
      self._closingBeats = { completion }
      self:_replace(PAGE.PARTY_ITEM_TARGET, {
        root = continuation.root,
        returnPage = assert(continuation.returnPage, "continuations name their return page"),
        operation = "use",
        itemKey = itemKey,
        partyRevision = self._mons:partyRevision(),
        bagRevision = self._bag:revision(),
        resumeSlot = slot,
      })
      return
    end
    assert(outcome.kind ~= "changed", "a committed PP use names its completion message")
    self:_rewind(continuation)
    return
  end
  if outcome.kind ~= "changed" then
    self:_rewind(continuation)
    return
  end
  error("move picks resolve PP restores after teaching held its commit", 0)
end

-- Routes a party browse intent: summary opens read-only, give without an
-- item opens the held picker for the captured mon, take publishes in
-- place, and field entries check before leaving the application.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeBrowseIntent(intent)
  if intent.kind == PAGE.SUMMARY then
    local slot = assert(intent.slot, "summary intents name their slot")
    self:_replace(PAGE.SUMMARY, {
      root = self._root,
      returnPage = PAGE.PARTY_BROWSE,
      operation = PAGE.SUMMARY,
      slot = slot,
      partyRevision = self._mons:partyRevision(),
      bagRevision = self._bag:revision(),
    })
    return
  end
  if intent.kind == "give" then
    assert(intent.item == nil, "browse give names no item yet")
    local slot = assert(intent.slot, "give intents name their slot")
    self._picker = self:_pickerCursor()
    self:_replace(PAGE.BAG_PICK_HELD, {
      root = self._root,
      returnPage = PAGE.PARTY_BROWSE,
      operation = "give_from_party",
      slot = slot,
      partyRevision = assert(intent.partyRevision, "give intents carry the party revision"),
      bagRevision = self._bag:revision(),
    })
    return
  end
  if intent.kind == "take" then
    local slot = assert(intent.slot, "take intents name their slot")
    local outcome = self._partyActions:commit({
      kind = "take",
      slot = slot,
      partyRevision = assert(intent.partyRevision, "take intents carry the party revision"),
      bagRevision = self._bag:revision(),
    })
    self:_completeParty(self:_takeCompletion(outcome, slot))
    return
  end
  if intent.kind == "transfer_hp" then
    local outcome = self._partyActions:commit({
      kind = "transfer_hp",
      slot = assert(intent.slot, "transfer intents name their donor slot"),
      targetSlot = assert(intent.targetSlot, "transfer intents name their target slot"),
      moveSlot = intent.moveSlot,
      partyRevision = assert(intent.partyRevision, "transfer intents carry the party revision"),
      bagRevision = self._bag:revision(),
    })
    self:_completeParty(self:_transferCompletion(outcome))
    return
  end
  if intent.kind == "field_move" then
    self:_routeFieldMove(intent)
    return
  end
  if intent.kind == "read_mail" then
    local slot = assert(intent.slot, "Mail reads name their party slot")
    local decision = self._mailActions:preview({
      kind = "readParty",
      slot = slot,
      partyRevision = self._mons:partyRevision(),
    })
    if decision.kind ~= "ready" then
      self:_completeParty({ kind = "mail_refused", reason = decision.reason })
      return
    end
    self:_replace(PAGE.MAIL_READ, { letter = decision.letter, focusSlot = slot })
    return
  end
  if intent.kind == "take_mail" then
    local slot = assert(intent.slot, "Mail sends name their party slot")
    local operation = {
      kind = "sendPartyToMailbox",
      slot = slot,
      partyRevision = self._mons:partyRevision(),
      mailboxRevision = self._mailbox:revision(),
    }
    local decision = self._mailActions:preview(operation)
    if decision.kind ~= "confirm" then
      self:_completeParty({ kind = "mail_refused", reason = decision.reason })
      return
    end
    self:_replace(PAGE.MAIL_CONFIRM, { intent = decision, focusSlot = slot })
    return
  end
  error("unknown party browse intent " .. tostring(intent.kind), 0)
end

-- Source party-menu refusal messages per field-check answer
-- (PartyMenuContextMenuAction_FieldMoveCommon), keyed by decision kind.
local FIELD_MOVE_REFUSAL_TEMPLATES = {
  not_here = "fieldMoveNotHere",
  need_badge = "fieldMoveNeedBadge",
  have_follower = "fieldMoveHaveFollower",
  already_surfing = "fieldMoveAlreadySurfing",
  not_now = "fieldMoveNotNow",
}

-- Checks one field entry before leaving the application: executable
-- checks emit the typed terminal handoff, and refusals hold the screen
-- without publishing.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeFieldMove(intent)
  -- Party menu entries spell moves like the stored mon record (FLY);
  -- eligibility, admission, and the terminal handoff speak field-move
  -- keys (fly). Fold once at intake so every downstream owner agrees.
  local moveKey = assert(intent.move, "field intents name their move")
  assert(type(moveKey) == "string", "field intents name their move key")
  local move = string.lower(moveKey)
  local decision = self._fieldMoves.check({
    move = move,
    slot = assert(intent.slot, "field intents name their slot"),
    moveSlot = intent.moveSlot,
    partyRevision = self._mons:partyRevision(),
  })
  assert(type(decision) == "table" and type(decision.kind) == "string", "field checks answer decisions")
  if decision.kind == "ok" then
    self:_terminate({
      kind = "field_action",
      actionId = TERMINAL_FIELD_ACTION,
      request = {
        move = move,
        slot = assert(intent.slot, "field intents name their slot"),
        moveSlot = intent.moveSlot,
      },
    })
    return
  end
  local templateKey = FIELD_MOVE_REFUSAL_TEMPLATES[decision.kind]
  if templateKey == nil then
    self:_completeParty({ kind = decision.kind })
    return
  end
  self:_completeParty({ kind = decision.kind, message = { templateKey = templateKey } })
end

-- Routes a summary result: a returned member reopens Party on the live
-- displayed slot, a move pick resolves its pending operation, and a
-- cancellation returns to the pending target page.
---@param result table<string, unknown>
function PartyMenuFlow:_routeSummaryResult(result)
  if result.kind == "return" then
    local slot = assert(result.slot, "summary returns name their member")
    self:_replace(PAGE.PARTY_BROWSE, { focusSlot = slot })
    self._continuation = nil
    return
  end
  local continuation = assert(self._continuation, "picks and cancellations resolve a pending operation")
  if continuation.operation == "level_up_pick" then
    local levelUp = assert(self._levelUp, "level-up picks return to an open learning loop")
    if levelUp.partyRevision ~= self._mons:partyRevision() or levelUp.bagRevision ~= self._bag:revision() then
      self._levelUp = nil
      self:_replace(levelUp.returnPage, nil)
      return
    end
    self:_resolveLevelUpPick(result.kind == "move_selected" and result.moveSlot or nil)
    return
  end
  if result.kind == "move_selected" then
    self:_resolveMovePick(result)
    return
  end
  assert(result.kind == "cancelled", "summaries return, pick, or cancel")
  local operation = assert(continuation.operation, "continuations name their operation")
  if operation == PAGE.SUMMARY then
    local slot = assert(continuation.slot, "summary opens on a slot")
    local focus = nil
    if type(slot) == "number" and slot >= 0 and slot < self._mons:partyCount() then
      focus = slot
    end
    self:_replace(PAGE.PARTY_BROWSE, { focusSlot = focus })
    self._continuation = nil
    return
  end
  if operation == "teach_pick" then
    -- Backing out of the forget picker asks whether to stop (retail
    -- party_menu_items.c TMHMDoLearnMove with selectedMoveIdx 4) instead
    -- of returning silently: the reopened target resumes the dialogue.
    self._teachAsk = {
      slot = assert(continuation.slot, "teaching picks capture their slot"),
      itemKey = assert(continuation.itemKey, "teaching picks capture their machine"),
      phase = "stop",
    }
    self._teachPickPending = nil
    self._teachCommit = nil
    self._closingBeats = nil
    continuation.operation = "use"
    continuation.pickerRequest = nil
    continuation.resumeSlot = continuation.slot
    self:_replace(PAGE.PARTY_ITEM_TARGET, continuation)
    return
  end
  if operation == "use_move" then
    -- Cancelling the PP move list returns to the item's party target pick
    -- (party_menu_items.c SelectMove cancellation restores USE_ITEM_SELECT_MON).
    continuation.operation = "use"
    continuation.pickerRequest = nil
    continuation.slot = nil
    continuation.resumeSlot = nil
    self._closingBeats = nil
    self:_replace(PAGE.PARTY_ITEM_TARGET, continuation)
    return
  end
  self:_replace(PAGE.PARTY_ITEM_TARGET, continuation)
end

-- Routes one drained child intent by its kind and the active page. Bag
-- picks resolve captured mons; party target selections resolve captured
-- items; browse intents open or publish; anything else fails loudly.
---@param intent table<string, unknown>
function PartyMenuFlow:_routeIntent(intent)
  assert(type(intent) == "table" and type(intent.kind) == "string", "intents carry their kind")
  if self._levelUp ~= nil and (intent.kind == "continue" or intent.kind == "answer") then
    self:_routeLevelUpIntent(intent)
    return
  end
  if
    (intent.kind == "continue" or intent.kind == "answer")
    and (self._teachAsk ~= nil or self._closingBeats ~= nil or self._teachPickPending == true)
  then
    if intent.kind == "answer" then
      self:_routeTeachAnswer(intent)
    else
      self:_routeTargetContinue()
    end
    return
  end
  if self._page == PAGE.BAG_BROWSE and (intent.kind == "use" or intent.kind == "give") then
    self:_routeBagIntent(intent)
    return
  end
  if self._page == PAGE.BAG_PICK_HELD and intent.kind == "pick" then
    self:_routePick(intent)
    return
  end
  if (self._page == PAGE.PARTY_ITEM_TARGET or self._page == PAGE.PARTY_GIVE_TARGET) and intent.kind == "use_item" then
    self:_routeTargetIntent(intent)
    return
  end
  if (self._page == PAGE.PARTY_ITEM_TARGET or self._page == PAGE.PARTY_GIVE_TARGET) and intent.kind == "give" then
    self:_routeTargetIntent(intent)
    return
  end
  if self._page == PAGE.PARTY_BROWSE then
    if self._continuation ~= nil and self._continuation.operation == "give_from_party" and intent.kind == "give" then
      self:_routeGiveIntent(intent)
      return
    end
    self:_routeBrowseIntent(intent)
    return
  end
  error("intent " .. tostring(intent.kind) .. " cannot arrive on page " .. tostring(self._page), 0)
end

-- Routes one drained child result. Closes on the root page terminate to
-- the menu; closes and target declines on nested pages unwind one
-- operation to the recorded return page; summary records resolve through
-- their own router.
---@param result table<string, unknown>
function PartyMenuFlow:_routeResult(result)
  assert(type(result) == "table" and type(result.kind) == "string", "results carry their kind")
  if self._page == PAGE.EVOLUTION then
    self:_routeEvolutionResult(result)
    return
  end
  if self._page == PAGE.APRICORN_BOX then
    assert(result.kind == "closed", "the browse Box closes back to the Bag")
    self:_replace(PAGE.BAG_BROWSE, nil)
    return
  end
  if self._page == PAGE.UNOWN_REPORT then
    assert(result.kind == "closed", "the nested Report closes back to the Bag")
    assert(result.inputMode == "touch" or result.inputMode == "buttons", "the nested Report reports its input modality")
    self:_replace(PAGE.BAG_BROWSE, nil)
    return
  end
  if self._page == PAGE.BERRY_POTS then
    assert(result.kind == "close", "the nested planter closes back to the Bag")
    assert(
      result.inputMode == "touch" or result.inputMode == "buttons",
      "the nested planter reports its input modality"
    )
    self:_replace(PAGE.BAG_BROWSE, nil)
    return
  end
  if self._page == PAGE.MAIL_READ then
    assert(result.kind == "closed", "the read-only letter view closes without mutation")
    local continuation = assert(self._continuation, "the Mail read view retains its party context")
    self:_replace(PAGE.PARTY_BROWSE, { focusSlot = continuation.focusSlot })
    return
  end
  if self._page == PAGE.MAIL_CONFIRM then
    local continuation = assert(self._continuation, "the send confirmation retains the pending request")
    if result.kind == "confirmed" then
      self._mailOutcome = takeMailOutcome(self._mailActions:commit(continuation.intent, true))
    else
      assert(result.kind == "declined", "the Mail send offer is confirmed or declined")
      self._mailActions:commit(continuation.intent, false)
      local erase = self._mailActions:preview({
        kind = "erasePartyMessage",
        slot = continuation.focusSlot,
        partyRevision = self._mons:partyRevision(),
        bagRevision = self._bag:revision(),
      })
      if erase.kind == "confirm" then
        self:_replace(PAGE.MAIL_ERASE_CONFIRM, { intent = erase, focusSlot = continuation.focusSlot })
        return
      end
      self._mailOutcome = takeMailOutcome(erase)
    end
    self:_replace(PAGE.PARTY_BROWSE, { focusSlot = continuation.focusSlot })
    return
  end
  if self._page == PAGE.MAIL_ERASE_CONFIRM then
    local continuation = assert(self._continuation, "the Mail erase confirmation retains its pending request")
    if result.kind == "confirmed" then
      self._mailOutcome = takeMailOutcome(self._mailActions:commit(continuation.intent, true))
    else
      assert(result.kind == "declined", "the Mail erase offer is confirmed or declined")
      self._mailOutcome = takeMailOutcome(self._mailActions:commit(continuation.intent, false))
    end
    self:_replace(PAGE.PARTY_BROWSE, { focusSlot = continuation.focusSlot })
    return
  end
  if self._page == PAGE.PARTY_BROWSE and result.kind == "give_complete" then
    local continuation = assert(self._continuation, "Party completion clears its held-item continuation")
    assert(continuation.operation == "give_from_party", "Party completion belongs to the held-item operation")
    self._continuation = nil
    return
  end
  if self._page == PAGE.SUMMARY or self._page == PAGE.MOVE_PICK then
    self:_routeSummaryResult(result)
    return
  end
  if self._page == PAGE.BAG_BROWSE and self._root == "bag" then
    assert(result.kind == "close", "the root bag reports close")
    self:_terminate({ kind = "close" })
    return
  end
  if self._page == PAGE.PARTY_BROWSE and self._root == "party" then
    assert(result.kind == "close", "the root party reports close")
    self:_terminate({ kind = "close" })
    return
  end
  assert(result.kind == "close" or result.kind == "cancelled", "nested children close or decline their selection")
  local continuation = assert(self._continuation, "nested closes unwind a captured caller")
  self:_rewind(continuation)
end

-- Stages a terminal handoff with the last drawable child status. Root close
-- returns through the menu reveal; field actions publish at app closure.
---@param result table<string, unknown>
function PartyMenuFlow:_terminate(result)
  assert(self._transition == nil, "menu termination cannot overlap an app transition")
  local child = assert(self._child, "termination retires a live child")
  child:cancelPointerCapture()
  self._transition = {
    kind = "terminal",
    phase = "app_exit",
    fade = StandardFade.new({ direction = "out", color = 0 }),
    result = result,
    childStatus = self._lastChildStatus or child:status(),
  }
end

-- Drains one intent from bag and party children; summaries answer
-- through results alone.
---@return table<string, unknown>?
function PartyMenuFlow:_takeIntent()
  local child = assert(self._child, "intents drain from a live child")
  if self._page == PAGE.SUMMARY or self._page == PAGE.MOVE_PICK or self._page == PAGE.EVOLUTION then
    return nil
  end
  return child:takeIntent()
end

---@param record table<string, unknown>
---@return table<string, unknown>
local function copyPresentationFacts(record)
  local copy = {}
  for key, value in pairs(record) do
    if type(value) == "table" then
      copy[key] = copyPresentationFacts(value)
    else
      copy[key] = value
    end
  end
  return copy
end

-- One fixed tick: the active child owns the batch, then one drained
-- intent or result routes exactly once. A replacement never sees the
-- launching batch; a terminal result ends input ownership.
---@param uiInput table[]
function PartyMenuFlow:updateFixed(uiInput)
  assert(not self._disposed, "a disposed menu flow steps nothing")
  if self._result ~= nil then
    return
  end
  assert(type(uiInput) == "table", "the menu flow steps on an event list")
  if self._terminalResultPending ~= nil then
    self._result = self._terminalResultPending
    self._terminalResultPending = nil
    self._transition = nil
    return
  end
  if self._transition ~= nil then
    for _, event in ipairs(uiInput) do
      assert(type(event) == "table" and type(event.type) == "string", "menu events carry their type")
    end
    local transition = assert(self._transition, "active transitions remain published until completion")
    local fade = assert(transition.fade, "outgoing transitions own their standard fade")
    if transition.phase == "menu_return" then
      fade:updateSourceFrame()
      if fade.completed then
        self._terminalResultPending = transition.result
      end
      return
    end
    assert(transition.phase == "app_exit", "menu transition phase is recognized")
    local outgoing = assert(self._child, "app exit keeps its outgoing child alive")
    local childStatus = assert(transition.childStatus, "app exit retains the outgoing child status")
    local currentPlan = childStatus.presentation
    local currentInputKey = type(currentPlan) == "table" and currentPlan.inputKey or nil
    if
      currentInputKey == "bag"
      or currentInputKey == "bag-inactive"
      or currentInputKey == "party"
      or currentInputKey == "party-inactive"
    then
      local presentation = outgoing:refreshPresentation(childStatus)
      childStatus = {}
      for key, value in pairs(transition.childStatus) do
        childStatus[key] = value
      end
      childStatus.presentation = presentation
      transition.childStatus = childStatus
    end
    fade:updateSourceFrame()
    if fade.completed then
      local outgoingPlan = childStatus.presentation
      local outgoingKey = type(outgoingPlan) == "table" and outgoingPlan.inputKey or nil
      local incomingSummary = transition.kind == "replacement"
        and (transition.page == PAGE.SUMMARY or transition.page == PAGE.MOVE_PICK)
      if (outgoingKey == "summary" or incomingSummary) and transition.settled ~= true then
        -- A summary-involved exit publishes its full-black frame once
        -- before the handoff so the both-pane recurrence reads complete;
        -- sibling shutters keep their six-update cadence.
        transition.settled = true
        return
      end
      local previous = assert(self._child, "transition completion retires the published child")
      if transition.kind ~= "mail_open" then
        -- Retirement precedes every install: a failed disposal must
        -- never publish a successor, a result, or a menu return as
        -- though the handoff completed. The outgoing child detaches
        -- before its fallible disposal runs, and a thrown disposal
        -- normalizes exactly like a returned diagnostic. The staged
        -- replacement is disposed here exactly once and detached, so
        -- the host's terminal disposal cannot repeat either disposal
        -- and no successor publishes on the failure.
        self._child = nil
        local disposedOk, disposedResult = pcall(function()
          return previous:dispose()
        end)
        local disposalFailure = nil
        if not disposedOk then
          disposalFailure = tostring(disposedResult)
        elseif disposedResult ~= nil then
          disposalFailure = tostring(disposedResult)
        end
        if disposalFailure ~= nil then
          local stagedFailure = nil
          if transition.kind == "replacement" then
            local staged = transition.child
            transition.child = nil
            local stagedOk, stagedResult = pcall(function()
              return staged:dispose()
            end)
            if not stagedOk then
              stagedFailure = tostring(stagedResult)
            elseif stagedResult ~= nil then
              stagedFailure = tostring(stagedResult)
            end
          end
          local message = "child disposal failed: " .. tostring(disposalFailure)
          if stagedFailure ~= nil then
            message = message .. "; staged disposal failed: " .. stagedFailure
          end
          error(message, 0)
        end
      end
      if transition.kind == "replacement" then
        -- The incoming status is read while the transition still owns
        -- the successor: a throwing read leaves exactly one owner
        -- (the transition, drained by dispose), and the reference
        -- transfers only once nothing fallible remains.
        local incoming = assert(transition.child, "replacement installs its staged child")
        local incomingStatus = incoming:status()
        transition.child = nil
        self._child = incoming
        self._page = transition.page
        self._continuation = transition.continuation
        self._lastChildStatus = incomingStatus
        self._transition = nil
      elseif transition.kind == "mail_open" then
        -- The parked Party give child stays owned and untouched while
        -- one Mail child runs: parked children receive no updates or
        -- events, and only the composer disposes at its own result.
        -- As above, the incoming status validates before the staged
        -- reference transfers, so a throwing read never leaves the
        -- composer reachable from both _child and the transition.
        local incoming = assert(transition.child, "mail opens install their staged composer")
        local incomingStatus = incoming:status()
        local parked = assert(transition.parked, "mail opens park their Party caller")
        local parkedRecord = {
          child = previous,
          page = parked.page or self._page,
          continuation = parked.continuation,
          disposition = assert(parked.disposition, "parked Mail keeps its return disposition"),
          request = assert(parked.request, "parked Mail keeps its composition request"),
        }
        transition.child = nil
        self._mailParked = parkedRecord
        self._child = incoming
        self._page = transition.page
        self._continuation = transition.continuation
        self._lastChildStatus = incomingStatus
        self._transition = nil
      else
        assert(transition.kind == "terminal", "active transitions have a replacement or terminal owner")
        if transition.result.kind == "close" then
          local plan = assert(transition.childStatus.presentation, "root close retains the outgoing pane plan")
          local inputKey = assert(plan.inputKey, "the returning application has a pane role")
          assert(inputKey == "bag" or inputKey == "party", "root close belongs to a Bag or Party plan")
          local panes = {}
          for _, pane in ipairs(assert(plan.panes, "the returning app plan carries its panes")) do
            if pane.id == "interaction" or pane.id == "hero" or pane.id == "content" or pane.id == "detail" then
              panes[#panes + 1] = { id = pane.id, placement = copyPresentationFacts(pane.placement) }
            end
          end
          assert(#panes > 0, "root close retains at least one app pane placement")
          transition.phase = "menu_return"
          transition.fade = StandardFade.new({ direction = "in", color = 0 })
          transition.inputKey = inputKey
          transition.panes = panes
          transition.childStatus = nil
          self._child = nil
          self._continuation = nil
          self._picker = nil
          self._terminalChildStatus = nil
        else
          self._terminalChildStatus = transition.childStatus
          self._child = nil
          self._continuation = nil
          self._picker = nil
          self._result = assert(transition.result, "terminal transitions publish a result at closure")
          self._transition = nil
        end
      end
    end
    return
  end
  self._terminalChildStatus = nil
  if self._page == PAGE.PARTY_REVIVE_ALL then
    local continuation = assert(self._continuation, "the revive-all page carries its continuation")
    if continuation.reviveStarted ~= true then
      continuation.reviveStarted = true
      self:_startReviveAll(continuation)
      return
    end
  end
  local child = assert(self._child, "the flow owns one active child")
  self._lastChildStatus = child:status()
  child:updateFixed(uiInput)
  local currentChildStatus = child:status()
  if self._page == PAGE.BERRY_POTS and currentChildStatus.preparationError ~= nil then
    error("berry pots preparation failed: " .. tostring(currentChildStatus.preparationError), 0)
  end
  if self._page == PAGE.UNOWN_REPORT and currentChildStatus.preparationError ~= nil then
    -- The nested Report is a flow child, not the runtime's dedicated
    -- script host, so its preparation failure must surface here, in
    -- update, through the application failure mechanism: the child
    -- produces no intent or result to route, and proceeding would
    -- strand a permanently modal failed screen.
    error("unown report preparation failed: " .. tostring(currentChildStatus.preparationError), 0)
  end
  if
    currentChildStatus.open == true
    and (currentChildStatus.presentation ~= nil or currentChildStatus.preparationState ~= nil)
  then
    self._lastChildStatus = currentChildStatus
  end
  if self._page == PAGE.MAIL_COMPOSE then
    local mailResult = child:takeResult()
    if mailResult ~= nil then
      self:_routeMailResult(mailResult)
    end
    -- The nested shared editor profile rides the controller object for
    -- the host session; every other page keeps the default cadence.
    self.uiInput = child.uiInput
    return
  end
  self.uiInput = nil
  local intent = self:_takeIntent()
  if intent ~= nil then
    self:_routeIntent(intent)
    return
  end
  local result = child:takeResult()
  if result ~= nil then
    self:_routeResult(result)
    return
  end
end

-- The presentation snapshot: root, active page, and the live child
-- status. The continuation never leaves the flow.
---@return table<string, unknown>
function PartyMenuFlow:status()
  if self._disposed then
    return {
      open = false,
    }
  end
  local transition = self._transition
  if transition ~= nil and transition.phase == "menu_return" then
    local fade = assert(transition.fade, "menu return owns its brightness-in fade")
    local panes = {}
    for _, pane in ipairs(assert(transition.panes, "menu return retains its pane placements")) do
      panes[#panes + 1] = { id = pane.id, placement = copyPresentationFacts(pane.placement) }
    end
    return {
      open = true,
      root = self._root,
      page = self._page,
      transition = {
        phase = "menu_return",
        brightnessCoefficient = fade.coefficient,
        inputKey = assert(transition.inputKey),
        panes = panes,
      },
    }
  end
  if self._child == nil then
    return { open = false, child = self._terminalChildStatus }
  end
  local childStatus
  if transition ~= nil then
    childStatus = transition.childStatus
  else
    childStatus = self._child:status()
  end
  local status = { open = true, root = self._root, page = self._page, child = childStatus }
  if self._mailOutcome ~= nil then
    status.mailOutcome = copyPresentationFacts(self._mailOutcome)
  end
  if transition ~= nil then
    local fade = assert(transition.fade, "app exit owns its brightness-out fade")
    status.transition = {
      phase = "app_exit",
      step = fade.updates,
      brightnessCoefficient = fade.coefficient,
    }
  end
  return status
end

-- The one-shot host result: a root close or a checked field handoff, then
-- nil until the next terminal event.
---@return table<string, unknown>?
function PartyMenuFlow:takeResult()
  local result = self._result
  self._result = nil
  return result
end

-- Cancels a held press through the live child, so a stale release never
-- activates across a replacement.
function PartyMenuFlow:cancelPointerCapture()
  local child = self._child
  if child ~= nil then
    child:cancelPointerCapture()
  end
end

-- Idempotent release of the flow lifetime: every owned child -- the live
-- child, the parked Mail child, and any staged transition child --
-- detaches first and drains through a protected call exactly once, and no
-- result survives disposal. A thrown or returned disposal failure never
-- strands the remaining owners: the drain completes with the flow fully
-- detached before the first failure surfaces.
function PartyMenuFlow:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  local child = self._child
  local transition = self._transition
  local parked = self._mailParked
  self._child = nil
  self._continuation = nil
  self._result = nil
  self._terminalResultPending = nil
  self._lastChildStatus = nil
  self._picker = nil
  self._transition = nil
  self._terminalChildStatus = nil
  self._mailParked = nil
  self._levelUp = nil
  self._teachAsk = nil
  self._teachPickPending = nil
  self._teachCommit = nil
  self._closingBeats = nil
  local function drain(owner)
    if owner == nil then
      return nil
    end
    local ok, failure = pcall(function()
      return owner:dispose()
    end)
    if not ok then
      return tostring(failure)
    end
    if failure ~= nil then
      return tostring(failure)
    end
    return nil
  end
  local firstFailure = drain(child)
  local parkedFailure = parked ~= nil and drain(parked.child) or nil
  if firstFailure == nil then
    firstFailure = parkedFailure
  end
  if
    transition ~= nil
    and transition.child ~= nil
    and (transition.kind == "replacement" or transition.kind == "mail_open")
  then
    local stagedFailure = drain(transition.child)
    if firstFailure == nil then
      firstFailure = stagedFailure
    end
  end
  if firstFailure ~= nil then
    error(firstFailure, 0)
  end
end

return PartyMenuFlow
