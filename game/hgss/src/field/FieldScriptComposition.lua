-- Builds the concrete field script hosts and scheduler-facing adapters.

local CivilDate = require("libs.hgss.src.field.CivilDate")
local FieldScripts = require("game.hgss.src.field.FieldScripts")
local IceBlocks = require("libs.hgss.src.field.IceBlocks")
local ScriptSave = require("libs.script.src.ScriptSave")
local TimeOfDayProps = require("libs.hgss.src.presentation.TimeOfDayProps")
local TrainerCardStars = require("libs.hgss.src.save.TrainerCardStars")
local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")
local ApricornTreePresentation = require("game.hgss.src.apricorn.ApricornTreePresentation")
local KurtConversions = require("game.hgss.src.apricorn.KurtConversions")
local CelebiTimeTravelScene = require("libs.hgss.src.field.CelebiTimeTravelScene")
local HoOhAppearanceScene = require("libs.hgss.src.field.HoOhAppearanceScene")
local FieldMoveAftermath = require("game.hgss.src.field.FieldMoveAftermath")

---@class FieldScriptCompositionResult
---@field scripts FieldScripts
---@field restore fun()
---@class FieldScriptCompositionOptions
---@field cacheFs CacheFs
---@field layoutMessage fun(formatted: table<string, unknown>): table<string, unknown>
---@field fontDef table<string, unknown>
---@field audioService table<string, unknown>
---@field loadedGame table<string, unknown>?
---@field mons table<string, unknown> live HGSS mon service for mon/party script operations and text
---@field items table<string, unknown>? live HGSS Bag service for generic Bag/item script operations
---@field itemCatalog table<string, unknown> shared item catalog for item/pocket/TM/berry text
---@field followingMon table<string, unknown> the live following-mon controller for follower script operations
---@field starterProvider table<string, unknown>? the default starter roster for the blocking starter task
---@field starterChoice table<string, unknown>? the modal starter-choice surface the blocking task opens and closes
---@field partySelection table<string, unknown>? the modal script-party surface the blocking selection task opens and closes
---@field mart table<string, unknown>? the script-owned mart child host
---@field bank table<string, unknown>? the script-owned Mom bank transfer host
---@field athletePoints table<string, unknown>? the saved Athlete Point wallet
---@field travel table<string, unknown>? the durable travel owner for spawn updates
---@field fieldMoves table<string, unknown>? the field-move runtime for task execution
---@field monNaming table<string, unknown> the script-owned Pokemon Naming Screen host
---@field pokemonCare table<string, unknown>? the script-owned care child host behind the hatch application
---@field npcTrade table<string, unknown>? the NPC exchange and loan owner behind the trade commands
---@field moveTutor table<string, unknown>? the ordered relearn/teaching owner behind the Summary and reminder commands
---@field followerTransition table<string, unknown>? the transient follower-transition owner the nonblocking transition command starts
---@field starterBalls table<string, unknown>? the Elm starter-ball runtime-prop controller
---@field followerInteractionCatalog table<string, unknown> validated generated interaction catalog
---@field followerReactionTicks table<string, integer> follower reaction emote kind -> emote action duration
---@field clock table<string, unknown> frozen field clock (script hour and follower situation)
---@field pcApplications table<string, unknown> script-owned PC application host
---@field pcTerminal table<string, unknown> PC terminal effect service
---@field battle table<string, unknown>? the battle host for script battle tasks (absent until the application wires it)
---@field pokemonCenterHeal table<string, unknown>? the runtime-owned blocking Pokémon Center choreography
local FieldScriptComposition = {}

local APRICORN_BY_COLOR = {
  [0] = "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}

local COLOR_BY_APRICORN = {}
for colorCode = 0, 6 do
  COLOR_BY_APRICORN[APRICORN_BY_COLOR[colorCode]] = colorCode
end

-- The screen service the script platform fades through. The source cover
-- exists to hide a screen takeover; this port presents a call as a framed
-- window over the live field, so the cover pair a source call script wraps
-- around its launch (fade out, run, reveal) has nothing to hide and is not
-- presented: an outgoing cover is dropped while the phone manager holds a
-- pending call or the companion holds a live one, and a reveal is dropped
-- when this controller covers nothing.
---@class FieldScriptScreenService
---@field startFade fun(self: FieldScriptScreenService, spec: FieldScriptScreenFadeSpec): integer?
---@field fadeDone fun(self: FieldScriptScreenService): boolean
---@field isOpaque fun(self: FieldScriptScreenService): boolean
---@field clearIfCurrent fun(self: FieldScriptScreenService, lease: integer): boolean
---@field currentLease fun(self: FieldScriptScreenService): integer?

---@param fade FieldScriptScreenFade the field script screen-fade owner
---@param companion PokegearScriptHost? the script-owned companion host
---@param calls IncomingCalls? the field's phone call manager
---@return FieldScriptScreenService
local function companionScreen(fade, companion, calls)
  assert(type(fade) == "table", "the script screen fade requires its owner")
  local function callHandoffPending()
    if type(calls) == "table" and calls:hasPendingCall() then
      return true
    end
    return type(companion) == "table" and companion:isCallActive()
  end
  -- Drops the covers and reveals the presented call already replaces.
  ---@param _ FieldScriptScreenService
  ---@param spec FieldScriptScreenFadeSpec
  ---@return integer? the fade lease, when one started
  local function startFade(_, spec)
    assert(type(spec) == "table", "script screen fades start from their spec")
    if spec.direction == "out" then
      if callHandoffPending() then
        return nil
      end
    elseif fade:status().coefficient == 0 then
      return nil
    end
    return fade:startFade(spec)
  end
  ---@param _ FieldScriptScreenService
  ---@return boolean
  local function fadeDone(_)
    return fade:fadeDone()
  end
  ---@param _ FieldScriptScreenService
  ---@return boolean
  local function isOpaque(_)
    return fade:isOpaque()
  end
  ---@param _ FieldScriptScreenService
  ---@param lease integer
  ---@return boolean cleared
  local function clearIfCurrent(_, lease)
    return fade:clearIfCurrent(lease)
  end
  ---@param _ FieldScriptScreenService
  ---@return integer? lease the retained fade generation when one exists
  local function currentLease(_)
    return fade:currentLease()
  end
  return {
    startFade = startFade,
    fadeDone = fadeDone,
    isOpaque = isOpaque,
    clearIfCurrent = clearIfCurrent,
    currentLease = currentLease,
  }
end

-- The generated dex height of one species in decimetres, the value
-- SpeciesGetDexHeight answers for the size-record commands. The reversed dex
-- banks a Giratina-origin browse leaves behind belong to the dex application;
-- an NPC query reads the base measurement row the generated catalog carries.
---@param catalog table<string, unknown>?
---@return fun(species: string): integer?
function FieldScriptComposition.dexHeights(catalog)
  local function missingHeight(_)
    return nil
  end
  if type(catalog) ~= "table" then
    return missingHeight
  end
  local profiles = catalog.measurementProfiles
  local base = type(profiles) == "table" and profiles.base or nil
  local measurements = type(base) == "table" and base.measurements or nil
  local function dexHeight(species)
    if type(measurements) ~= "table" then
      return nil
    end
    local row = measurements[species]
    if type(row) ~= "table" then
      return nil
    end
    local height = row.heightDm
    if type(height) ~= "number" then
      return nil
    end
    return height --[[@as integer]]
  end
  return dexHeight
end

-- Builds the compiled phonebook index behind contact-number resolution:
-- phonebook number to semantic key and trainer number to phonebook
-- number. Pure data over the compiled catalog; resolution failures
-- surface at the script boundary, never here.
---@param catalog table<string, unknown>?
---@return table<string, unknown>? the index, or nil without a catalog
function FieldScriptComposition.phoneContactIndex(catalog)
  if type(catalog) ~= "table" or type(catalog.contacts) ~= "table" then
    return nil
  end
  local byId, byTrainer = {}, {}
  for _, record in
    ipairs(catalog.contacts --[[@as table<integer, unknown>]])
  do
    local entry = record --[[@as table<string, unknown>]]
    if type(entry.key) == "string" and type(entry.id) == "number" then
      byId[entry.id] = entry.key
      -- First contact wins a shared trainer number, matching the
      -- native loader's first-match return.
      if type(entry.trainerId) == "number" and byTrainer[entry.trainerId] == nil then
        byTrainer[entry.trainerId] = entry.id
      end
    end
  end
  return { byId = byId, byTrainer = byTrainer }
end

-- Builds the contact and parent query adapter over the real owners: durable
-- state for the pending caller gift, the compiled phonebook for the fixed
-- gift item and the caller's message bank, the companion streams for the
-- source berry draw, and the item catalog for native-id translation.
-- Queries stay source-shaped: the pending gift is read destructively, the
-- fixed gift only answers after the source Cheri sentinel has drawn once, and
-- an unregistered contact answers numeric zero. A missing owner yields no
-- adapter, so the script operation faults on use instead of answering a
-- fabricated gift.
---@param state table<string, unknown>?
---@param catalog table<string, unknown>?
---@param random table<string, unknown>?
---@param itemCatalog table<string, unknown>?
---@return table<string, unknown>? the adapter, or nil without its owners
function FieldScriptComposition.phoneContactQueries(state, catalog, random, itemCatalog)
  if
    type(state) ~= "table"
    or type(state.readPhone) ~= "function"
    or type(state.setContactReward) ~= "function"
    or type(catalog) ~= "table"
    or type(catalog.contacts) ~= "table"
    or type(random) ~= "table"
    or type(random.lc) ~= "function"
    or type(itemCatalog) ~= "table"
    or type(itemCatalog.item) ~= "function"
    or type(itemCatalog.itemKeyByNativeId) ~= "function"
  then
    return nil
  end
  local contactsByKey = {}
  for _, record in
    ipairs(catalog.contacts --[[@as table<integer, unknown>]])
  do
    local entry = record --[[@as table<string, unknown>]]
    if type(entry.key) == "string" then
      contactsByKey[entry.key] = entry
    end
  end
  -- ScrCmd_GetPhoneContactRandomGiftBerry draws the ten native berry
  -- identities starting at the source Cheri sentinel.
  local CONTACT_BERRY_CHOICES = 10
  local PhoneRewards = require("game.hgss.src.pokegear.PhoneRewards")
  local adapter = {}
  local function nativeId(itemKey)
    local item = itemCatalog:item(itemKey)
    assert(type(item.nativeId) == "number", "phone gifts resolve to a native item identity")
    return item.nativeId
  end
  local function pendingReward(contactKey)
    local phone = state:readPhone()
    assert(type(phone) == "table" and type(phone.contacts) == "table", "gift queries read registered contacts")
    local entry = (phone.contacts --[[@as table<string, unknown>]])[contactKey]
    if type(entry) ~= "table" then
      return nil, false
    end
    local reward = (entry --[[@as table<string, unknown>]]).reward
    if
      type(reward) == "table" and type((reward --[[@as table<string, unknown>]]).item) == "string"
    then
      return (reward --[[@as table<string, string>]]).item, true
    end
    return nil, true
  end
  local function contactRecord(contactKey)
    local record = contactsByKey[contactKey]
    assert(type(record) == "table", "phone queries read catalogued contacts")
    return record --[[@as table<string, unknown>]]
  end
  ---@param contactKey string
  ---@return integer the source berry identity, or numeric zero
  function adapter:berry(contactKey)
    local gift = contactRecord(contactKey).gift
    assert(type(gift) == "number", "contact gifts carry their native item")
    local cheri = nativeId("CHERI_BERRY")
    if gift ~= cheri then
      return gift
    end
    local draw = random.lc --[[@as fun(self: table<string, unknown>, label: string): integer]]
    local pick = draw(random, "contact-gift-berry") % CONTACT_BERRY_CHOICES
    assert(pick >= 0 and pick < CONTACT_BERRY_CHOICES, "berry draws stay inside their choices")
    return cheri + pick
  end
  -- ScrCmd_GetPhoneContactGiftItem answers the pending gift and clears it in
  -- the same read, so a later full Bag can never restore it.
  ---@param contactKey string
  ---@return integer the handed item identity, or numeric zero
  function adapter:giftItem(contactKey)
    local waiting, registered = pendingReward(contactKey)
    if not registered or waiting == nil then
      return 0
    end
    local itemId = nativeId(waiting)
    state:setContactReward(contactKey, nil)
    return itemId
  end
  -- ScrCmd_GetPhoneContactMsgIds answers the caller's own message bank and the
  -- per-kind entry; an index above four folds onto the first entry.
  ---@param contactKey string
  ---@param kind integer source message index 0..4
  ---@return integer, integer message bank and entry
  function adapter:messageIds(contactKey, kind)
    assert(
      type(kind) == "number" and kind % 1 == 0 and kind >= 0 and kind <= 4,
      "contact messages name a source message index"
    )
    local bank = contactRecord(contactKey).messageBank
    assert(type(bank) == "number", "catalogued contacts carry their message bank")
    return bank, kind + 1
  end
  -- ScrCmd_MomGiftCheck answers whether a parent gift waits: one while
  -- the queue holds a head entry, else numeric zero. The headed item
  -- itself is answered separately by PeekMomGift.
  ---@return integer one while a parent gift waits, else numeric zero
  function adapter:momGift()
    local _, quantity = self:peekMom()
    return quantity == 0 and 0 or 1
  end
  ---@return integer, integer native item ID and quantity, or zero values
  function adapter:peekMom()
    local phone = state:readPhone()
    assert(type(phone) == "table", "parent gift queries read phone facts")
    local mom = (phone --[[@as table<string, unknown>]]).mom
    assert(type(mom) == "table", "parent gift queries read savings facts")
    local queue = (mom --[[@as table<string, unknown>]]).gifts
    assert(type(queue) == "table", "parent gift queries read the gift queue")
    local head = (queue --[[@as table<integer, unknown>]])[1]
    if type(head) ~= "table" then
      return 0, 0
    end
    local item = (head --[[@as table<string, unknown>]]).item
    if type(item) ~= "string" or item == "" then
      return 0, 0
    end
    local quantity = (head --[[@as table<string, unknown>]]).quantity
    assert(type(quantity) == "number" and quantity % 1 == 0 and quantity > 0, "queued gifts carry a source quantity")
    return nativeId(item), quantity
  end
  function adapter:takeMomAfterGive()
    local queue = state:readPhone().mom.gifts
    local head = queue[1]
    assert(type(head) == "table", "the source dequeue follows a pending Mom gift")
    local candidate = PhoneRewards.prepareCollection(state:revision(), { state = state, gift = head }) --[[@as { publish: fun(): table<string, unknown> }]]
    candidate.publish()
  end
  return adapter
end

-- The script time-of-day code reads the frozen field clock behind
-- Field_GetTimeOfDay (the SysInfo checkpoint), advancing only through
-- the gated field observation. The weekday stays live: the source
-- ScrCmd_GetWeekday copies the live RTC date instead.
local function currentTimeOfDayCode(runtime)
  local hour
  if type(runtime.fieldCivilTime) == "function" then
    local now = runtime:fieldCivilTime()
    assert(type(now) == "table" and type(now.hour) == "number", "the frozen field clock reports an hour")
    hour = now.hour
  else
    hour = runtime.localClock:nowLocal().hour
  end
  return TimeOfDayProps.rtcCodeForHour(math.floor(hour))
end

local function timeOfDayService(runtime)
  local function currentCode()
    return currentTimeOfDayCode(runtime)
  end
  local function weekday()
    local _, day = CivilDate.parts(runtime.localClock:nowLocal())
    return day
  end
  return { currentCode = currentCode, weekday = weekday }
end

local function trainerCardStarsService(runtime)
  local function count()
    local scripts = assert(runtime.scripts, "field script runtime is assigned before script execution")
    return TrainerCardStars.count(
      scripts.worldState,
      assert(runtime.dexKnowledge, "field runtime has no dex knowledge"),
      assert(runtime.battleFrontierRecords, "field runtime has no Battle Frontier records")
    )
  end
  return { count = count }
end

local FACING_DELTAS = {
  north = { 0, -1 },
  south = { 0, 1 },
  west = { -1, 0 },
  east = { 1, 0 },
}

-- The one Rock Smash / Headbutt aftermath behind both the script commands
-- and the party-menu field-move path: live map record, world draw stream,
-- party lead, player and follower tiles, and the shared encounter attempt.
local function fieldMoveAftermathService(runtime)
  local function fieldData()
    local session = assert(runtime.session, "field-move aftermath requires the field session")
    return session.currentMap.fieldData
  end
  local function draw()
    local scripts = assert(runtime.scripts, "field script runtime is assigned before script execution")
    return (scripts.worldState.rng:nextRaw() % 65536) % 100
  end
  local function leadAbility()
    local mons = runtime.monService
    if mons:partyCount() == 0 then
      return nil
    end
    local lead = mons:partyMon(0)
    if lead.isEgg then
      return nil
    end
    return lead.ability
  end
  local function frontTile()
    local player = assert(runtime.player, "field-move aftermath requires the player")
    local delta = assert(FACING_DELTAS[player.facing], "the player faces a cardinal direction")
    return { x = player.fieldX + delta[1], z = player.fieldZ + delta[2] }
  end
  local function follower()
    local following = runtime.followingMon
    if following == nil or not following:isActive() then
      return nil
    end
    local id = following:partnerActorId()
    if id == nil then
      return nil
    end
    local at = assert(runtime.actors:getPosition(id), "the installed follower has a position")
    return { x = at.fieldX, z = at.fieldZ, facing = runtime.actors:getFacing(id) }
  end
  local function trainerId()
    return runtime.playerData.profile.trainerId
  end
  local function attemptEncounter(method, modifiers)
    return runtime:attemptFieldMoveEncounter(method, modifiers)
  end
  local function launchDetails(encounter)
    return runtime:wildLaunchDetails(encounter)
  end
  local function itemNativeId(key)
    return runtime.itemCatalog:item(key).nativeId
  end
  return FieldMoveAftermath.new({
    fieldData = fieldData,
    draw = draw,
    leadAbility = leadAbility,
    trainerId = trainerId,
    frontTile = frontTile,
    follower = follower,
    attemptEncounter = attemptEncounter,
    launchDetails = launchDetails,
    itemNativeId = itemNativeId,
  })
end

-- The source "no wild encounter table" member identity (ENCDATA_NA).
local NO_ENCOUNTER_MEMBER = 255
-- Weather in which Honey and Sweet Scent fail: rain, snow, and the second
-- mist weather (WEATHER_RAIN, WEATHER_SNOW, WEATHER_UNKNOWN_9).
local SCENT_BLOCKING_WEATHER = { [1] = true, [5] = true, [9] = true }
-- The bike's field music (SEQ_GS_BICYCLE).
local BIKE_MUSIC = "SEQ_GS_BICYCLE"

-- The ice block host seam: the block the stopped player faces and the
-- block's next-tile checks over the live field.
local function iceBlocksHost(runtime)
  local function target()
    local player = assert(runtime.player, "the ice block push requires the field player")
    local actorId = IceBlocks.facingBlock(runtime.actors, runtime.runtimeMap, player)
    return actorId ~= nil and { actorId = actorId, direction = player.facing } or nil
  end
  local function slideCheck(_, actorId, direction)
    return IceBlocks.slideCheck(runtime.actors, runtime.runtimeMap, runtime.player, actorId, direction)
  end
  return { target = target, slideCheck = slideCheck }
end

-- The Sweet Scent host seam: the weather gate, the screen tint, and the
-- encounter roll over the shared field-move encounter attempt.
local function sweetScentHost(runtime)
  local function startPrelude(_, slot)
    if slot == nil then
      return nil
    end
    assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0 and slot <= 5, "Sweet Scent carries its move user")
    local scripts = assert(runtime.scripts, "Sweet Scent runs through the live field script composition")
    return scripts.fieldMoveCue:startSweetScentPrelude(slot, runtime.playerAvatar:durableState())
  end
  local function hasWildEncounters()
    local session = assert(runtime.session, "sweet scent requires the field session")
    return session.currentMap.fieldData.wildEncounterMemberId ~= NO_ENCOUNTER_MEMBER
  end
  local function weatherSuitable()
    local weatherId = assert(runtime.runtimeMap, "sweet scent requires the active map").effectiveWeatherId
    return SCENT_BLOCKING_WEATHER[weatherId] ~= true
  end
  local function startTint(_, direction)
    if direction == "in" then
      runtime.scentTint:startIn()
    else
      assert(direction == "out", "sweet scent tints fade in or out")
      runtime.scentTint:startOut()
    end
  end
  local function tintDone()
    return runtime.scentTint:isDone()
  end
  local function clearTint()
    runtime.scentTint:clear()
  end
  local function encounter(honey)
    local result = runtime:attemptSweetScentEncounter(honey == true)
    return result ~= nil and result.kind == "prepared"
  end
  return {
    startPrelude = startPrelude,
    weatherSuitable = weatherSuitable,
    startTint = startTint,
    tintDone = tintDone,
    clearTint = clearTint,
    hasWildEncounters = hasWildEncounters,
    encounter = encounter,
  }
end

-- ScrCmd_PlayerOnBikeSet: mounting sets the bike music as the persisted
-- override unless the radio is playing, and rides; dismounting clears it
-- and walks. The traversal music sync on the durable state change plays the
-- new effective music. ScrCmd_SetBikeStateLock sets the live player's lock.
local function bicycleService(runtime)
  local function setRiding(_, riding)
    assert(type(riding) == "boolean", "the bike is mounted or dismounted")
    local audio = runtime.audio
    if audio ~= nil then
      if not riding then
        audio:clearMusicOverride()
      elseif audio:currentRadioSequence() == nil then
        audio:setMusicOverride(BIKE_MUSIC)
      end
    end
    assert(runtime.playerAvatar, "the bike requires the avatar transition owner"):queueTransition(
      riding and "cycling" or "walking"
    )
    runtime:applyAvatarTransitions()
  end
  local function setLocked(_, locked)
    assert(runtime.player, "the bike lock requires the live player"):setBikeLocked(locked)
  end
  return { setRiding = setRiding, setLocked = setLocked }
end

local function apricornService(runtime)
  local treePresentation = ApricornTreePresentation.new(runtime)
  runtime.apricornTreePresentation = treePresentation
  local function treeForActor(_, actorId)
    local actor = runtime.actors:getActor(actorId)
    local sourceEvent = actor and actor.sourceEvent
    local source = type(sourceEvent) == "table" and sourceEvent.apricorn or nil
    if
      type(source) ~= "table"
      or type(source.treeIndex) ~= "number"
      or source.treeIndex % 1 ~= 0
      or COLOR_BY_APRICORN[source.apricornKey] == nil
    then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "Apricorn command targeted a non-tree actor", {
        actorId = actorId,
        mapId = actor and actor.mapId or nil,
        objectEventId = sourceEvent and sourceEvent.objectEventId or nil,
      })
    end
    local tree = assert(source)
    return { treeIndex = assert(tree.treeIndex), apricornKey = assert(tree.apricornKey) }
  end
  local function keyForColor(colorCode)
    assert(
      type(colorCode) == "number" and colorCode % 1 == 0 and APRICORN_BY_COLOR[colorCode] ~= nil,
      "source Apricorn color code must be from 0 to 6"
    )
    return APRICORN_BY_COLOR[colorCode]
  end
  local function colorForActor(_, actorId)
    return COLOR_BY_APRICORN[treeForActor(nil, actorId).apricornKey]
  end
  local function give(_, colorCode, quantity)
    return assert(runtime.martService, "Apricorn inventory owner is unavailable"):tryGiveApricorn(
      keyForColor(colorCode),
      quantity
    )
  end
  local function displayName(_, colorCode)
    return assert(runtime.itemCatalog, "item catalog is unavailable"):item(keyForColor(colorCode)).name
  end
  local function treeAvailable(_, treeIndex)
    local available = assert(runtime.martService, "Apricorn tree state owner is unavailable"):treeAvailable(treeIndex)
    treePresentation:noteTreeAvailability(treeIndex, available)
    return available
  end
  local function depleteTree(_, treeIndex)
    local depleted = assert(runtime.martService, "Apricorn tree state owner is unavailable"):depleteTree(treeIndex)
    if depleted then
      treePresentation:noteTreeAvailability(treeIndex, false)
      treePresentation:invalidateAssets()
    end
    return depleted
  end
  local function beginTreeAnimation(_, _, _)
    local avatar = assert(runtime.playerAvatar, "field runtime has no player avatar owner")
    avatar:queueTransition("apricorn_shake")
    runtime:applyAvatarTransitions()
  end
  -- The source player-shake child runs concurrently with the tree wiggle and
  -- ends when its timer exceeds 24 ticks, while the wiggle it runs alongside
  -- lasts 32; the avatar therefore shakes for the first 25 wiggle frames and
  -- is restored mid-wiggle rather than before the tree starts.
  local PLAYER_SHAKE_FRAMES = 25
  local function advanceTreeAnimation(_, actorId, phase, frame)
    if phase == "wiggle" then
      if frame == 0 then
        assert(runtime.audio, "field audio is unavailable"):play("SEQ_SE_GS_KI_YURERU")
      elseif frame == PLAYER_SHAKE_FRAMES then
        local avatar = assert(runtime.playerAvatar, "field runtime has no player avatar owner")
        avatar:queueTransition(avatar:durableState())
        runtime:applyAvatarTransitions()
      end
      runtime.actors:setGesturePresentation(actorId, "apricorn_tree_wiggle", frame)
    elseif phase == "expel" then
      runtime.actors:setGesturePresentation(actorId, "apricorn_tree_expel", frame)
      if frame == 0 then
        treePresentation:spawnFruit(actorId, treeForActor(nil, actorId).apricornKey)
      end
    elseif phase == "jump" then
      treePresentation:advanceFruit(frame)
      if frame == 0 then
        assert(runtime.audio, "field audio is unavailable"):play("SEQ_SE_GS_FW255E")
      end
      -- The source holds the tree's expel animation through the jump and only
      -- resets it once the fruit lands, so the gesture stays until finish.
    end
  end
  local function treeAnimationReady(_, actorId)
    return treePresentation:animationReady(actorId)
  end
  local function finishTreeAnimation(_, actorId)
    treePresentation:releaseAnimationSprites(actorId)
    treePresentation:clearFruit()
    runtime.actors:clearGesturePresentation(actorId)
    local avatar = assert(runtime.playerAvatar, "field runtime has no player avatar owner")
    avatar:queueTransition(avatar:durableState())
    runtime:applyAvatarTransitions()
  end
  return {
    treeForActor = treeForActor,
    colorForActor = colorForActor,
    give = give,
    displayName = displayName,
    treeAvailable = treeAvailable,
    depleteTree = depleteTree,
    treeAnimationReady = treeAnimationReady,
    beginTreeAnimation = beginTreeAnimation,
    advanceTreeAnimation = advanceTreeAnimation,
    finishTreeAnimation = finishTreeAnimation,
  }
end

local function apricornKurtService(runtime)
  local function martService()
    return assert(runtime.martService, "Kurt's order state requires the MartService owner")
  end
  local function pendingOrder()
    return martService():pendingKurt()
  end
  local function pendingQuantity()
    local order = pendingOrder()
    return order and order.quantity or 0
  end
  local function pendingBallNativeId(scriptId)
    local order = pendingOrder()
    if order == nil then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "Kurt Ball query requires a pending order", {
        scriptId = scriptId,
      })
    end
    local ballKey = KurtConversions.ballItemKey(order.apricornKey)
    return assert(runtime.itemCatalog, "Kurt Ball query requires the item catalog"):item(ballKey).nativeId
  end
  local function total()
    return martService():apricornTotal()
  end
  local function clear()
    return martService():clearKurt()
  end
  return {
    pendingQuantity = pendingQuantity,
    pendingBallNativeId = pendingBallNativeId,
    total = total,
    clear = clear,
  }
end

local function apricornJuiceService(runtime)
  local Aprijuice = require("libs.hgss.src.items.Aprijuice")
  local function martService()
    return assert(runtime.martService, "juice stand state requires the MartService owner")
  end
  local function messageText(messageId)
    local provider = assert(runtime.messageProvider, "juice stand names require the field message provider")
    local bank, bankErr = provider:acquireBank(21)
    assert(bank ~= nil, "juice message bank is ready: " .. tostring(bankErr))
    local template, getErr = provider:get(21, messageId)
    provider:releaseBank(21)
    assert(template ~= nil, "juice message exists: " .. tostring(getErr))
    return template.text
  end
  local function offer(_, arg, weekday)
    return martService():juiceStandOffer(arg, weekday)
  end
  local function juiceName(_, index)
    -- Source preset names are bank 21 messages 14..18 by preset index;
    -- solo play never reaches the stored-record name branch.
    return messageText(14 + index)
  end
  local function flavorName(_, index)
    local record = assert(martService():aprijuiceOffer(index), "stand juice record exists")
    local ranking = Aprijuice.rank(record)
    local nameIndex = 0
    if ranking.count > 0 then
      local top = ranking.order[1]
      for position, stat in ipairs(Aprijuice.FLAVOR_ORDER) do
        if stat == top then
          nameIndex = position
        end
      end
    end
    return messageText(19 + nameIndex)
  end
  return { offer = offer, juiceName = juiceName, flavorName = flavorName }
end

---@param runtime FieldRuntime
---@param options FieldScriptCompositionOptions
---@return FieldScriptCompositionResult
function FieldScriptComposition.compose(runtime, options)
  assert(type(options) == "table", "field script composition options are required")
  assert(options.followerInteractionCatalog ~= nil, "the validated follower interaction catalog is required")
  assert(options.followerReactionTicks ~= nil, "the follower reaction emote durations are required")
  assert(
    options.mons and options.itemCatalog and options.followingMon and options.clock,
    "follower interaction services are required"
  )
  assert(runtime.fashionCase ~= nil, "Fashion Case state is required for follower interactions")
  local function currentFieldMap()
    return runtime.session and runtime.session.currentMap or runtime.runtimeMap
  end
  local function currentFieldCamera()
    return runtime.camera
  end
  local celebiTimeTravelScene = CelebiTimeTravelScene.new({
    actors = runtime.actors,
    followingMon = options.followingMon,
    currentCamera = currentFieldCamera,
    currentMap = currentFieldMap,
  })
  runtime.celebiTimeTravelScene = celebiTimeTravelScene
  local function currentPlayerPosition()
    local player = runtime.session and runtime.session.player or runtime.player
    if player == nil then
      return nil
    end
    return { x = player.worldX, y = player.worldY, z = player.worldZ }
  end
  local function currentTimeOfDay()
    return currentTimeOfDayCode(runtime)
  end
  -- The legend flies in above its tile as a map actor: on both versions it is
  -- the fifth object of its map.
  local LEGEND_ACTOR_OBJECT_INDEX = 5
  local function legendActorId()
    local actors = assert(runtime.actors, "Ho-Oh scene requires the field actors")
    return actors, assert(actors:actorIdForMapIndex(LEGEND_ACTOR_OBJECT_INDEX), "Ho-Oh scene legend actor is missing")
  end
  local function setLegendActorHeight(tiles)
    local actors, actorId = legendActorId()
    actors:setPresentationOffset(actorId, { x = 0, y = tiles, z = 0 })
  end
  local function revealLegendActor()
    local actors, actorId = legendActorId()
    actors:show(actorId)
  end
  -- The legend object's second looping sequence; nil returns it to its idle loop.
  local function setLegendActorFlap(tick)
    local actors, actorId = legendActorId()
    if tick == nil then
      actors:clearGesturePresentation(actorId)
    else
      actors:setGesturePresentation(actorId, "legend_flap", tick)
    end
  end
  -- A legend cinematic is its own application in retail, so the field
  -- resumes when it exits: the map's on_resume script runs beside the
  -- script that launched the cinematic.
  local function resumeField()
    local scriptId = runtime.session.initController:lifecycleScriptId("on_resume")
    if scriptId == nil then
      return
    end
    local scheduler = runtime.scripts.scheduler
    scheduler:createBackground(assert(scheduler:resolveComposition(scriptId)), nil, runtime.session.tick)
  end

  local function allowLegendActorAnimation(allowed)
    local actors, actorId = legendActorId()
    actors:setPresentationTickAllowedWhileLocked(actorId, allowed)
  end
  local legendCutscene = HoOhAppearanceScene.new({
    versionId = runtime.versionId,
    playerPosition = currentPlayerPosition,
    currentCamera = currentFieldCamera,
    timeOfDayCode = currentTimeOfDay,
    setBirdHeight = setLegendActorHeight,
    revealBird = revealLegendActor,
    setBirdFlap = setLegendActorFlap,
    resumeField = resumeField,
    setBirdAnimationAllowance = allowLegendActorAnimation,
    audio = options.audioService,
    cacheFs = options.cacheFs,
  })
  runtime.hoOhAppearanceScene = legendCutscene
  local function requestStartMenuReopen()
    runtime.applicationHost:requestReopen()
  end
  local function applyAvatarTransitionsForScripts()
    return runtime:applyAvatarTransitions()
  end
  local function changeWeather(_, weatherId)
    runtime:_setLiveWeather(assert(runtime.runtimeMap), weatherId)
  end
  local function blackoutSourceMap()
    return assert(runtime.runtimeMap, "blackout swaps require the live source map")
  end
  -- The companion script services ride the composed feature when the
  -- runtime owns one; rigs without a feature composition keep nils here
  -- and the companion operations fault on use instead of answering
  -- through a fabricated owner.
  local gear = runtime.pokegear
  local gearHost = type(gear) == "table" and gear.scriptHost or nil
  local gearCalls = type(gear) == "table" and gear.incoming or nil
  local gearRadio = type(gear) == "table" and gear.radioEffects or nil
  local gearCatalog = runtime.pokegearCatalog
  -- The narrow dex count and grant service over the single composed
  -- knowledge owner, the generated dex catalog, and the live profile
  -- and event owners. Production composition always wires it; isolated
  -- script fixtures without one keep the missing-service fault on use.
  local PokedexScriptService = require("game.hgss.src.pokedex.PokedexScriptService")
  local pokedex = PokedexScriptService.new({
    dex = assert(runtime.dexKnowledge, "field scripts require the composed dex knowledge"),
    catalog = assert(runtime.pokedexCatalog, "field scripts require the generated dex catalog"),
    profile = assert(runtime.playerData.profile, "field scripts require the player profile"),
  })
  -- The Spiky-Ear Pichu gift rides the live mon service, which stages
  -- the party append, the received specimen's caught dex observation,
  -- and the first-receipt score together. A full party refuses before
  -- creation or any owner mutation.
  local specialMonGifts = {}
  function specialMonGifts:giveSpikyEarPichu()
    return options.mons:giveSpikyEarPichu()
  end
  local function createNativeRoamer(_, slot)
    return runtime:createNativeRoamer(slot)
  end
  local function showMonPicture(_, args)
    return runtime.monPicture:show(args)
  end
  local function closeMonPicture(_)
    return runtime.monPicture:close()
  end
  local function monPictureStatus(_)
    return runtime.monPicture:status()
  end
  local function setFieldPlayerVisible(visible)
    assert(runtime.playerVisual, "field move visibility requires the live player visual"):setVisible(visible)
  end
  -- The source ringSoon hurry behind ScrCmd_SetPhoneCallTrigger: a set
  -- script trigger with its hurry byte accelerates the transient
  -- incoming-call clock exactly like the C SetCallTrigger call sites.
  -- Absent or torn-down lines hurry nothing; the durable flag above
  -- already committed.
  local function hurryPhoneTrigger(triggerKey)
    local calls = runtime.incomingCalls
    if calls ~= nil then
      calls:setTrigger(triggerKey, true)
    end
  end
  local function entrySettled()
    return runtime.session == nil or not runtime.session.mapEntryController:isActive()
  end
  local scripts = FieldScripts.new({
    cacheFs = options.cacheFs,
    overrideFs = runtime.overrideFs,
    eventState = runtime.eventState,
    actors = runtime.actors,
    player = runtime.player,
    playerAvatar = runtime.playerAvatar,
    avatarApplier = applyAvatarTransitionsForScripts,
    profile = runtime.playerData.profile,
    dialogue = runtime.dialogue,
    messageProvider = runtime.messageProvider,
    layout = options.layoutMessage,
    fontDef = options.fontDef,
    frameIndex = runtime.playerData.options.textFrame,
    signpost = runtime.signpost,
    windowStyles = runtime.windowStyles,
    transition = runtime.transition,
    mapLoader = runtime.mapLoader,
    sourceMap = runtime.runtimeMap,
    seedText = runtime.versionId .. ":" .. runtime.runtimeMap.mapId,
    effects = runtime.fieldTerrainEffectController,
    audio = options.audioService,
    fieldAudio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.fieldAudio),
    weather = { change = changeWeather },
    -- The script camera shakes a frozen copy of the live field camera unless
    -- a test host overrides it: the shake is a view-only displacement the
    -- real camera owns, so there is no separate shake backend to compose.
    camera = (runtime.scriptHosts and runtime.scriptHosts.camera) or runtime.camera,
    fieldMoveCamera = currentFieldCamera,
    setFieldPlayerVisible = setFieldPlayerVisible,
    screenFade = runtime.screenFade,
    screen = companionScreen(runtime.screenFade, gearHost, gearCalls),
    events = runtime.scriptHosts and runtime.scriptHosts.events,
    auxiliaryUi = runtime.auxiliaryFieldUi,
    contextChoice = runtime.contextChoiceProvider,
    menu = runtime.menuHost,
    yesNoHost = runtime.yesNoHost,
    startMenuReopen = { request = requestStartMenuReopen },
    versionId = runtime.versionId,
    sysInfo = runtime.sysInfo,
    mons = options.mons,
    daycare = runtime.daycare,
    pokedex = pokedex,
    specialMonGifts = specialMonGifts,
    items = options.items,
    itemCatalog = options.itemCatalog,
    followingMon = options.followingMon,
    celebiCinematic = celebiTimeTravelScene,
    legendCutscene = legendCutscene,
    followerInteractionCatalog = options.followerInteractionCatalog,
    followerReactionTicks = options.followerReactionTicks,
    clock = options.clock,
    fashionCase = runtime.fashionCase,
    starterProvider = options.starterProvider,
    starterChoice = options.starterChoice,
    partySelection = options.partySelection,
    mart = options.mart,
    bank = assert(options.bank, "the Mom bank host is composed before field scripts"),
    athletePoints = assert(options.athletePoints, "the Athlete Point wallet is composed before field scripts"),
    travel = options.travel,
    gameStats = runtime.gameStats,
    battlePoints = runtime.battlePoints,
    battleTowerMilestone = runtime.battleFrontierRecords,
    fieldMoves = options.fieldMoves,
    scriptMoveEffects = assert(
      runtime.fieldEffectAssets.effects.script_move_effects,
      "field scripts require compiled script-move effects"
    ),
    fieldMoveAftermath = fieldMoveAftermathService(runtime),
    sweetScent = sweetScentHost(runtime),
    iceBlocks = iceBlocksHost(runtime),
    fishing = runtime.fishingHost,
    safari = runtime.safariScriptHost,
    bugContest = runtime.bugContestScriptHost,
    bicycle = bicycleService(runtime),
    monNaming = options.monNaming,
    pokemonCare = options.pokemonCare,
    npcTrade = options.npcTrade,
    -- The Kenya mailbox scan reads the canonical mailbox when the runtime
    -- owns one; an isolated script fixture answers the party scan only.
    mailbox = runtime.mailbox,
    dexHeights = FieldScriptComposition.dexHeights(runtime.pokedexCatalog),
    moveTutor = options.moveTutor,
    -- The one ordered daily dispatcher doubles as the lottery command leaf: the
    -- radio tower's draw, search and shared daily variable all read the same
    -- field owner, and an absent owner faults the commands that need it.
    lottery = runtime.dailyEvents,
    followerTransition = options.followerTransition,
    starterBalls = options.starterBalls,
    pcApplications = runtime.pcApplicationHost,
    pcTerminal = runtime.pcTerminal,
    pokeathlon = runtime.pokeathlonSave,
    easyChatCatalog = assert(runtime.easyChatCatalog, "word scripts require the shared word catalog"),
    easyChatState = assert(runtime.easyChatState, "word scripts require the saved word state"),
    easyChatRandom = assert(runtime.pokegearRandom, "word scripts require the labeled random stream"),
    easyChatScriptHost = assert(runtime.easyChatScriptHost, "word scripts require the script-owned editor host"),
    safariAreaCustomizerScriptHost = assert(
      runtime.safariAreaCustomizerScriptHost,
      "safari scripts require the script-owned area customizer host"
    ),
    safariDecorationScriptHost = assert(
      runtime.safariDecorationScriptHost,
      "safari scripts require the script-owned decoration host"
    ),
    voltorbFlip = assert(runtime.voltorbFlipScriptHost, "card game scripts require the script-owned card game host"),
    alphInscriptionHost = assert(runtime.alphInscriptionHost, "alph scripts require the script-owned inscription host"),
    photoCapture = assert(runtime.photoCaptureHost, "photographer scripts require the script-owned capture host"),
    alphPuzzleHost = assert(runtime.alphPuzzleHost, "alph scripts require the script-owned picture-puzzle host"),
    unownReportHost = assert(runtime.unownReportHost, "registered report use requires the script-owned report host"),
    battle = options.battle,
    roamers = {
      create = createNativeRoamer,
    },
    monPicture = {
      show = showMonPicture,
      close = closeMonPicture,
      status = monPictureStatus,
    },
    overworld = runtime.overworld,
    entrySettled = entrySettled,
    propAnimations = runtime.propAnimations,
    gymMechanism = runtime.gymMechanism,
    trainerEncounter = runtime.trainerEncounter,
    rocketHideout = runtime.rocketHideoutEffects,
    fieldEffects = runtime.lighthouseLightUp,
    legendEvents = runtime.legendEventScene,
    gameClear = runtime.gameClear,
    pokemonCenterHeal = runtime.pokemonCenterHeal,
    blackout = {
      loader = runtime.mapLoader,
      sourceMap = blackoutSourceMap,
    },
    timeOfDay = timeOfDayService(runtime),
    trainerCardStars = trainerCardStarsService(runtime),
    apricorn = apricornService(runtime),
    apricornKurt = apricornKurtService(runtime),
    apricornJuice = apricornJuiceService(runtime),
    kurtBoxHost = assert(runtime.kurtBoxHost, "Kurt Box host is composed before field scripts"),
    pokegearApplications = gearHost,
    phoneCalls = gearCalls,
    phoneContactIndex = FieldScriptComposition.phoneContactIndex(gearCatalog),
    pokegearState = runtime.pokegearState,
    phoneContacts = FieldScriptComposition.phoneContactQueries(
      runtime.pokegearState,
      gearCatalog,
      runtime.pokegearRandom,
      options.itemCatalog
    ),
    phoneTriggerSoon = hurryPhoneTrigger,
    radioMusic = gearRadio,
  })
  runtime.blackoutFlow = assert(scripts.blackoutFlow)
  runtime.moneyBox = assert(scripts.moneyBox)
  runtime.pointsBox = assert(scripts.pointsBox)
  runtime.savingsBox = assert(scripts.savingsBox, "the bank composition carries its savings window")
  local function restore()
    if options.loadedGame then
      ScriptSave.restore(options.loadedGame.scripts, scripts.scheduler, 0)
      scripts.worldState:restoreRng(options.loadedGame.world)
    end
  end
  return {
    scripts = scripts,
    restore = restore,
  }
end

return FieldScriptComposition
