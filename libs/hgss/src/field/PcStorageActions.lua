-- Validates and publishes source-shaped PC operations against the live
-- mon and Bag owners. Preview records are value-only and revision-bound.

local HeldItemFormPolicy = require("libs.hgss.src.mons.HeldItemFormPolicy")
local Moves = require("libs.mons.src.gen4.Moves")

---@class PcStorageActions
---@field _mons HgssMonService
---@field _bag HgssBagService
local PcStorageActions = {}
PcStorageActions.__index = PcStorageActions

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copy(child)
  end
  return result
end

local function sameAddress(left, right)
  return left.kind == right.kind
    and (
      left.kind == "party" and left.slot == right.slot
      or left.kind == "box" and left.box == right.box and left.slot == right.slot
    )
end

local function clearParty(roster, slot)
  table.remove(roster, slot + 1)
end

local function setParty(roster, slot, mon)
  roster[slot + 1] = mon
end

function PcStorageActions.new(options)
  assert(type(options) == "table", "Storage actions require owners")
  assert(options.mons ~= nil and options.bag ~= nil, "Storage actions borrow mon and Bag services")
  return setmetatable({ _mons = options.mons, _bag = options.bag }, PcStorageActions)
end

function PcStorageActions:_validateAddress(address, requireOccupied)
  assert(type(address) == "table", "mon addresses are records")
  if address.kind == "party" then
    assert(type(address.slot) == "number" and address.slot % 1 == 0, "party addresses have integer slots")
    local upper = self._mons:partyCount() - (requireOccupied == false and 0 or 1)
    assert(address.slot >= 0 and address.slot <= upper, "party address is occupied or the next insertion slot")
  else
    assert(address.kind == "box", "mon addresses identify party or box custody")
    assert(type(address.box) == "number" and address.box % 1 == 0, "box addresses have integer boxes")
    assert(type(address.slot) == "number" and address.slot % 1 == 0, "box addresses have integer slots")
    assert(address.box >= 0 and address.box < self._mons:boxCount(), "box address is in range")
    assert(address.slot >= 0 and address.slot < 30, "box addresses have thirty slots")
  end
end

function PcStorageActions:_read(address)
  self:_validateAddress(address)
  if address.kind == "party" then
    return self._mons:partyMon(address.slot)
  end
  return self._mons:boxMon(address.box, address.slot)
end

function PcStorageActions:_expectations()
  return {
    partyRevision = self._mons:partyRevision(),
    boxRevision = self._mons:boxRevision(),
    bagRevision = self._bag:revision(),
  }
end

local function refusal(reason)
  return { kind = "refused", reason = reason, message = reason }
end

local function hasMail(mon)
  return type(mon.mail) == "table" and next(mon.mail) ~= nil
end

local function hasCapsule(mon)
  local capsule = mon.capsule
  return type(capsule) == "table" and capsule.id ~= 0
end

-- The custody guards the source checks before a party mon may leave: Mail
-- and Ball Capsule attachment. The drag hints ask the same questions, so the
-- rule stays here with the previews that enforce it.
function PcStorageActions.hasMail(mon)
  return type(mon) == "table" and hasMail(mon)
end

function PcStorageActions.hasCapsule(mon)
  return type(mon) == "table" and hasCapsule(mon)
end

-- The four moves PCBox_RunReleaseMoveCheck refuses to let leave the save:
-- Surf, Defog, Waterfall and Fly (gPCBoxReleaseCheckMoves).
local RELEASE_CHECK_MOVES = { [57] = true, [431] = true, [127] = true, [19] = true }

---@param mon table<string, unknown>
---@return string[] release-check moves the mon knows, in slot order
function PcStorageActions:_protectedMoves(mon)
  local list, seen = {}, {}
  for _, entry in ipairs(mon.moves) do
    local definition = self._mons:catalog():move(entry.move)
    if RELEASE_CHECK_MOVES[definition.nativeId] and not seen[entry.move] then
      seen[entry.move] = true
      list[#list + 1] = entry.move
    end
  end
  return list
end

function PcStorageActions:_hasOtherMove(target, moveKey)
  for slot = 0, self._mons:partyCount() - 1 do
    local address = { kind = "party", slot = slot }
    if not sameAddress(address, target) then
      for _, entry in ipairs(self._mons:partyMon(slot).moves) do
        if entry.move == moveKey then
          return true
        end
      end
    end
  end
  for box = 0, self._mons:boxCount() - 1 do
    for slot = 0, 29 do
      local address = { kind = "box", box = box, slot = slot }
      if not sameAddress(address, target) then
        local mon = self._mons:boxMon(box, slot)
        if mon ~= nil then
          for _, entry in ipairs(mon.moves) do
            if entry.move == moveKey then
              return true
            end
          end
        end
      end
    end
  end
  return false
end

function PcStorageActions:_isMail(itemKey)
  return itemKey ~= "NONE" and self._bag:catalog():item(itemKey).pocket == "mail"
end

function PcStorageActions:_isGriseous(itemKey)
  return itemKey ~= "NONE" and self._bag:catalog():item(itemKey).heldFormEffect == "griseous_orb"
end

function PcStorageActions:_normalizeBox(mon)
  local normalized = copy(mon)
  -- Conversion to a BoxPokemon drops party-only state: status effects and
  -- mood never reach the box record.
  normalized.condition.effects = {}
  normalized.mood = 0
  if normalized.species == "SHAYMIN" then
    -- BoxMon_UpdateShayminForm returns to Land form and rewrites the
    -- ability for that form.
    normalized = self._mons:ordinaryFormMon(normalized)
    normalized.condition.effects = {}
    normalized.mood = 0
  end
  normalized.condition.currentHp = self._mons:derive(normalized).maxHp
  for _, move in ipairs(normalized.moves) do
    local definition = self._mons:catalog():move(move.move)
    move.pp = Moves.maxPp(definition.basePp, move.ppUps)
  end
  return normalized
end

function PcStorageActions:_normalizeParty(mon)
  local normalized = copy(mon)
  normalized.condition.effects = {}
  normalized.condition.currentHp = self._mons:derive(normalized).maxHp
  return normalized
end

function PcStorageActions:lastUsableAfterRemoving(address)
  local usable = false
  for slot = 0, self._mons:partyCount() - 1 do
    if not (address.kind == "party" and address.slot == slot) then
      local mon = self._mons:partyMon(slot)
      if not mon.isEgg and mon.condition.currentHp > 0 then
        usable = true
      end
    end
  end
  return usable
end

function PcStorageActions:_partyRoster()
  local roster = {}
  for slot = 0, self._mons:partyCount() - 1 do
    roster[#roster + 1] = self._mons:partyMon(slot)
  end
  return roster
end

local function zeroRow()
  return { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
end

-- The live custody rows parallel to the party roster. Every commit below
-- moves these rows with the exact roster operation it performs, so a mon
-- entering from a box always starts at zero and a same-occupant edit
-- never disturbs its row.
function PcStorageActions:_partyRows()
  assert(type(self._mons.partyAprijuice) == "function", "storage custody requires party juice rows")
  local rows = {}
  for slot = 0, self._mons:partyCount() - 1 do
    rows[#rows + 1] = self._mons:partyAprijuice(slot)
  end
  return rows
end

function PcStorageActions:_previewCustodyMove(request, normalized, decision)
  self:_validateAddress(assert(request.source, "custody actions have a source"))
  local source = self:_read(request.source)
  if source == nil then
    return refusal("empty_source")
  end
  normalized.sourceMon = source
  local destination = nil
  if request.destination ~= nil then
    self:_validateAddress(request.destination, false)
    if request.destination.kind ~= "party" or request.destination.slot < self._mons:partyCount() then
      destination = self:_read(request.destination)
    end
    normalized.destinationMon = destination
    if request.kind == "swap" and sameAddress(request.source, request.destination) then
      return refusal("same_address")
    end
    if request.kind ~= "swap" and destination ~= nil then
      return refusal("occupied_destination")
    end
    if request.kind == "swap" and destination == nil then
      return refusal("empty_destination")
    end
  end
  local partyExitAddress, partyExitMon, incomingPartyMon
  if request.kind == "deposit" then
    assert(
      request.source.kind == "party" and request.destination.kind == "box",
      "deposit moves party custody into a box"
    )
    partyExitAddress, partyExitMon = request.source, source
  elseif request.kind == "move" and request.source.kind == "party" and request.destination.kind == "box" then
    partyExitAddress, partyExitMon = request.source, source
  elseif request.kind == "swap" and request.source.kind ~= request.destination.kind then
    if request.source.kind == "party" then
      partyExitAddress, partyExitMon, incomingPartyMon = request.source, source, destination
    else
      partyExitAddress, partyExitMon, incomingPartyMon = request.destination, destination, source
    end
  end

  if request.kind == "withdraw" then
    assert(
      request.source.kind == "box" and request.destination.kind == "party",
      "withdraw moves box custody into the party"
    )
    if self._mons:partyCount() >= 6 then
      return refusal("party_full")
    end
  end
  if
    request.kind == "move"
    and request.source.kind == "box"
    and request.destination.kind == "party"
    and request.destination.slot >= self._mons:partyCount()
    and self._mons:partyCount() >= 6
  then
    return refusal("party_full")
  end
  if partyExitAddress ~= nil then
    local partyRemainsUsable = self:lastUsableAfterRemoving(partyExitAddress)
    if incomingPartyMon ~= nil then
      -- PCBox_CanMoveMon: a cross-domain swap is refused for want of a
      -- usable party mon only when an egg is involved (an egg incoming
      -- from the box, or an egg in the box displacing the party mon);
      -- a fainted non-egg incoming mon swaps freely.
      local eggBlocks = request.source.kind == "party" and incomingPartyMon.isEgg or source.isEgg
      if not eggBlocks then
        partyRemainsUsable = true
      end
    end
    -- PCBox_State_TryDeposit checks the last usable mon first; in-PC moves
    -- (PCBox_State_EndTrayHoldingDrop) check it after Mail and the capsule.
    local lastFirst = request.kind == "deposit"
    if lastFirst and not partyRemainsUsable then
      return refusal("last_usable")
    end
    if hasMail(partyExitMon) then
      return refusal("mail_attached")
    end
    if hasCapsule(partyExitMon) then
      return refusal("capsule_attached")
    end
    if not partyRemainsUsable then
      return refusal("last_usable")
    end
  end
  return decision
end

function PcStorageActions:_previewRelease(request, decision)
  self:_validateAddress(assert(request.source, "release has a source"))
  local mon = self:_read(request.source)
  if mon == nil then
    return refusal("empty_source")
  end
  -- PCBox_State_TryRelease checks the last usable mon, Mail and the Ball
  -- Capsule only inside the party branch, before the Egg check a boxed
  -- mon falls through to.
  if request.source.kind == "party" then
    if not self:lastUsableAfterRemoving(request.source) then
      return refusal("last_usable")
    end
    if hasMail(mon) then
      return refusal("mail_attached")
    end
    if hasCapsule(mon) then
      return refusal("capsule_attached")
    end
  end
  if mon.isEgg then
    return refusal("egg")
  end
  -- PCBox_StartReleaseMoveCheck flags only the first release-check move
  -- in slot order; that one move must be known by another mon, or the
  -- mon comes back (PCBox_RunReleaseMoveCheck).
  local protected = self:_protectedMoves(mon)
  local move = protected[1]
  if move ~= nil and not self:_hasOtherMove(request.source, move) then
    decision.kind = "refused"
    decision.reason = "hm_return"
    decision.message = "hm_return"
    decision.returnMove = move
    decision.outcome = "returned"
    return decision
  end
  decision.kind = "confirm"
  decision.returnMove = protected[1]
  decision.outcome = "removed"
  return decision
end

function PcStorageActions:_previewItemTransfer(request, normalized, decision)
  self:_validateAddress(assert(request.source, "held-item actions have a source"))
  local mon = self:_read(request.source)
  if mon == nil then
    return refusal("empty_source")
  end
  normalized.sourceMon = mon
  if request.kind == "takeItem" then
    -- PCBox_HandleItemCommand refuses eggs before either item branch.
    if mon.isEgg then
      return refusal("egg")
    end
    if mon.heldItem == "NONE" then
      return refusal("no_item")
    end
    if self:_isMail(mon.heldItem) then
      return refusal("mail")
    end
    normalized.item = mon.heldItem
    -- PCBox_PrintTakeItemPrompt asks before PCBox_TakeHeldItemToBag (and
    -- PCBox_PutAwayHeldItem) ever tries Bag_AddItem, so a full Bag still
    -- asks first; the confirmed commit is where a full Bag refuses.
    decision.kind = "confirm"
  else
    assert(type(request.item) == "string", "giving names a semantic item")
    local item = self._bag:catalog():item(request.item)
    if mon.isEgg then
      return refusal("egg")
    end
    if item.pocket == "mail" then
      return refusal("mail")
    end
    if not item.canHold then
      return refusal("cannot_hold")
    end
    if self:_isGriseous(request.item) and mon.species ~= HeldItemFormPolicy.GIRATINA then
      return refusal("griseous_orb")
    end
    if not self._bag:has(request.item, 1) then
      return refusal("item_missing")
    end
    -- PCBox_State_GiveItemFromBag installs the picked item directly: the
    -- Bag is only offered for an empty hand, so no replacement question
    -- ever appears (the party menu owns that prompt, not the PC Box).
  end
  return decision
end

function PcStorageActions:_previewItemSwap(request, normalized, decision)
  decision.expected.bagRevision = nil
  self:_validateAddress(assert(request.source, "item swaps have a source"))
  self:_validateAddress(assert(request.destination, "item swaps have a destination"))
  assert(not sameAddress(request.source, request.destination), "item swaps use distinct mon addresses")
  local source, destination = self:_read(request.source), self:_read(request.destination)
  if source == nil or destination == nil then
    return refusal("empty_source")
  end
  normalized.sourceMon, normalized.destinationMon = source, destination
  -- PCBox_CanSwapHeldItems checks only the destination slot for an egg;
  -- an egg source may be dragged onto a normal recipient.
  if destination.isEgg then
    return refusal("egg")
  end
  -- PCBox_CanSwapHeldItems screens only mail and the Griseous Orb pair on
  -- either side; it never screens holdability.
  for _, pair in ipairs({ { source, destination.heldItem }, { destination, source.heldItem } }) do
    local mon, incoming = pair[1], pair[2]
    if incoming ~= "NONE" then
      if self:_isMail(incoming) then
        return refusal("mail")
      end
      if self:_isGriseous(incoming) and mon.species ~= HeldItemFormPolicy.GIRATINA then
        return refusal("griseous_orb")
      end
    end
  end
  return decision
end

function PcStorageActions:_previewMarkings(request, normalized, decision)
  self:_validateAddress(assert(request.source, "markings have a source"))
  local mon = self:_read(request.source)
  if mon == nil then
    return refusal("empty_source")
  end
  assert(
    type(request.mask) == "number" and request.mask % 1 == 0 and request.mask >= 0 and request.mask < 64,
    "markings are six bits"
  )
  normalized.sourceMon = mon
  return decision
end

function PcStorageActions:_previewBoxMeta(request, decision)
  assert(
    type(request.box) == "number" and request.box % 1 == 0 and request.box >= 0 and request.box < self._mons:boxCount(),
    "box metadata names a valid box"
  )
  if request.kind == "boxName" then
    assert(type(request.name) == "string", "box names are text")
    if not self._mons:boxNameValid(request.name) then
      return refusal("box_name")
    end
  end
  if request.kind == "wallpaper" then
    assert(type(request.wallpaperId) == "number", "wallpaper selection is numeric")
    local wallpaperId = request.wallpaperId
    local valid = wallpaperId % 1 == 0
      and ((wallpaperId >= 0 and wallpaperId <= 15) or (wallpaperId >= 32 and wallpaperId <= 39))
    if not valid then
      return refusal("wallpaper_invalid")
    end
    -- PCBox_ConfirmWallpaperChoice refuses locked bonus wallpapers and
    -- the box's current wallpaper before anything is applied.
    if wallpaperId >= 32 and self._mons:boxBonusUnlocks()[wallpaperId - 31] ~= true then
      return refusal("wallpaper_locked")
    end
    if wallpaperId == self._mons:boxMetadata(request.box).wallpaperId then
      return refusal("wallpaper_same")
    end
  end
  return decision
end

function PcStorageActions:_previewActiveBox(request, decision)
  assert(
    type(request.box) == "number" and request.box % 1 == 0 and request.box >= 0 and request.box < self._mons:boxCount(),
    "active box is in range"
  )
  return decision
end

function PcStorageActions:preview(request)
  assert(type(request) == "table", "Storage action requests are records")
  local expected = self:_expectations()
  local normalized = copy(request)
  local decision = { kind = "allowed", expected = expected, request = normalized }
  local kind = request.kind

  if kind == "deposit" or kind == "withdraw" or kind == "move" or kind == "swap" then
    return self:_previewCustodyMove(request, normalized, decision)
  elseif kind == "release" then
    return self:_previewRelease(request, decision)
  elseif kind == "takeItem" or kind == "giveItem" then
    return self:_previewItemTransfer(request, normalized, decision)
  elseif kind == "swapItems" then
    return self:_previewItemSwap(request, normalized, decision)
  elseif kind == "markings" then
    return self:_previewMarkings(request, normalized, decision)
  elseif kind == "boxName" or kind == "wallpaper" then
    return self:_previewBoxMeta(request, decision)
  elseif kind == "activeBox" then
    return self:_previewActiveBox(request, decision)
  end
  assert(false, "unknown Storage action " .. tostring(request.kind))
end

function PcStorageActions:_commitCustodyMove(request, boxUpdates)
  local party, rows
  local source, destination = request.sourceMon, request.destinationMon
  if request.kind == "deposit" or request.kind == "withdraw" or request.kind == "move" then
    local mon = source
    if request.source.kind == "party" and request.destination.kind == "box" then
      mon = self:_normalizeBox(mon)
    elseif request.source.kind == "box" and request.destination.kind == "party" then
      mon = self:_normalizeParty(mon)
    end
    local movingRow
    if request.source.kind == "party" then
      party = self:_partyRoster()
      rows = self:_partyRows()
      -- PCBox_MovePartyMonToEnd carries the moved mon's Aprijuice row to
      -- the trailing slot instead of discarding it.
      movingRow = rows[request.source.slot + 1]
      clearParty(party, request.source.slot)
      clearParty(rows, request.source.slot)
    else
      boxUpdates[#boxUpdates + 1] = { box = request.source.box, slot = request.source.slot, mon = false }
    end
    if request.destination.kind == "party" then
      party = party or self:_partyRoster()
      rows = rows or self:_partyRows()
      local slot = request.destination.slot or #party
      if slot >= #party then
        party[#party + 1] = mon
        rows[#rows + 1] = movingRow or zeroRow()
      else
        setParty(party, slot, mon)
        rows[slot + 1] = zeroRow()
      end
    else
      boxUpdates[#boxUpdates + 1] = { box = request.destination.box, slot = request.destination.slot, mon = mon }
    end
  else
    local sourceMon, destinationMon = source, destination
    if request.source.kind == "party" and request.destination.kind == "box" then
      sourceMon = self:_normalizeBox(sourceMon)
      destinationMon = self:_normalizeParty(destinationMon)
    elseif request.source.kind == "box" and request.destination.kind == "party" then
      sourceMon = self:_normalizeParty(sourceMon)
      destinationMon = self:_normalizeBox(destinationMon)
    end
    if request.source.kind == "party" and request.destination.kind == "party" then
      party = self:_partyRoster()
      rows = self:_partyRows()
      setParty(party, request.source.slot, destinationMon)
      setParty(party, request.destination.slot, sourceMon)
      rows[request.source.slot + 1], rows[request.destination.slot + 1] =
        rows[request.destination.slot + 1], rows[request.source.slot + 1]
    elseif request.source.kind == "party" or request.destination.kind == "party" then
      party = self:_partyRoster()
      rows = self:_partyRows()
      if request.source.kind == "party" then
        setParty(party, request.source.slot, destinationMon)
        rows[request.source.slot + 1] = zeroRow()
      else
        setParty(party, request.destination.slot, sourceMon)
        rows[request.destination.slot + 1] = zeroRow()
      end
    end
    if request.source.kind == "box" then
      boxUpdates[#boxUpdates + 1] = {
        box = request.source.box,
        slot = request.source.slot,
        mon = destinationMon,
      }
    end
    if request.destination.kind == "box" then
      boxUpdates[#boxUpdates + 1] = {
        box = request.destination.box,
        slot = request.destination.slot,
        mon = sourceMon,
      }
    end
  end
  return party, rows
end

function PcStorageActions:_commitRelease(request, boxUpdates)
  local party, rows
  if request.source.kind == "party" then
    party = self:_partyRoster()
    rows = self:_partyRows()
    clearParty(party, request.source.slot)
    clearParty(rows, request.source.slot)
  else
    boxUpdates[#boxUpdates + 1] = { box = request.source.box, slot = request.source.slot, mon = false }
  end
  return party, rows
end

function PcStorageActions:_commitItemTransfer(request, boxUpdates)
  local mon = request.sourceMon
  local itemKey = request.kind == "takeItem" and mon.heldItem or request.item
  local item = self._bag:catalog():item(itemKey)
  local updated =
    HeldItemFormPolicy.apply(mon, request.kind == "takeItem" and self._bag:catalog():item("NONE") or item, self._mons)
  local deltas = {}
  if request.kind == "takeItem" then
    updated.heldItem = "NONE"
    deltas = { { op = "add", item = itemKey, quantity = 1 } }
  else
    if mon.heldItem ~= "NONE" then
      deltas[#deltas + 1] = { op = "add", item = mon.heldItem, quantity = 1 }
    end
    deltas[#deltas + 1] = { op = "take", item = itemKey, quantity = 1 }
    updated.heldItem = itemKey
  end
  local party = request.source.kind == "party" and self:_partyRoster() or nil
  local rows
  if party ~= nil then
    rows = self:_partyRows()
    setParty(party, request.source.slot, updated)
  else
    boxUpdates[#boxUpdates + 1] = { box = request.source.box, slot = request.source.slot, mon = updated }
  end
  return party, deltas, rows
end

function PcStorageActions:_commitItemSwap(request, boxUpdates)
  local party
  local source, destination = request.sourceMon, request.destinationMon
  local sourceItem = source.heldItem
  local destinationItem = destination.heldItem
  local updatedSource = HeldItemFormPolicy.apply(source, self._bag:catalog():item(destinationItem), self._mons)
  local updatedDestination = HeldItemFormPolicy.apply(destination, self._bag:catalog():item(sourceItem), self._mons)
  updatedSource.heldItem, updatedDestination.heldItem = destinationItem, sourceItem
  local rows
  if request.source.kind == "party" or request.destination.kind == "party" then
    party = self:_partyRoster()
    rows = self:_partyRows()
    if request.source.kind == "party" then
      setParty(party, request.source.slot, updatedSource)
    end
    if request.destination.kind == "party" then
      setParty(party, request.destination.slot, updatedDestination)
    end
  end
  if request.source.kind == "box" then
    boxUpdates[#boxUpdates + 1] = {
      box = request.source.box,
      slot = request.source.slot,
      mon = updatedSource,
    }
  end
  if request.destination.kind == "box" then
    boxUpdates[#boxUpdates + 1] = {
      box = request.destination.box,
      slot = request.destination.slot,
      mon = updatedDestination,
    }
  end
  return party, rows
end

function PcStorageActions:_commitMarkings(request, boxUpdates)
  local party, rows
  local mon = copy(request.sourceMon)
  mon.markings = request.mask
  if request.source.kind == "party" then
    party = self:_partyRoster()
    rows = self:_partyRows()
    setParty(party, request.source.slot, mon)
  else
    boxUpdates[#boxUpdates + 1] = { box = request.source.box, slot = request.source.slot, mon = mon }
  end
  return party, rows
end

function PcStorageActions:commit(intent, confirmation)
  assert(type(intent) == "table", "Storage commits use a preview intent")
  if intent.kind == "refused" then
    return intent
  end
  assert(type(intent.request) == "table", "Storage commit-capable intents carry a preview request")
  local expected = intent.expected
  if
    expected.partyRevision ~= self._mons:partyRevision()
    or expected.boxRevision ~= self._mons:boxRevision()
    or (expected.bagRevision ~= nil and expected.bagRevision ~= self._bag:revision())
  then
    return { kind = "stale", reason = "stale" }
  end
  if intent.kind == "confirm" and confirmation ~= true then
    return { kind = "refused", reason = "confirmation_required" }
  end

  local request = intent.request
  local party, partyAprijuice, boxUpdates, metadata, activeBox, deltas = nil, nil, {}, {}, nil, {}
  local kind = request.kind

  if kind == "deposit" or kind == "withdraw" or kind == "move" or kind == "swap" then
    party, partyAprijuice = self:_commitCustodyMove(request, boxUpdates)
  elseif kind == "release" then
    party, partyAprijuice = self:_commitRelease(request, boxUpdates)
  elseif kind == "takeItem" or kind == "giveItem" then
    party, deltas, partyAprijuice = self:_commitItemTransfer(request, boxUpdates)
  elseif kind == "swapItems" then
    party, partyAprijuice = self:_commitItemSwap(request, boxUpdates)
  elseif kind == "markings" then
    party, partyAprijuice = self:_commitMarkings(request, boxUpdates)
  elseif kind == "boxName" then
    metadata = { { box = request.box, name = request.name } }
  elseif kind == "wallpaper" then
    metadata = { { box = request.box, wallpaperId = request.wallpaperId } }
  elseif kind == "activeBox" then
    activeBox = request.box
  end

  local bagPreparation
  if #deltas > 0 then
    local reason
    bagPreparation, reason = self._bag:prepareInventoryChanges(expected.bagRevision, deltas)
    if bagPreparation == nil then
      return { kind = reason == "stale" and "stale" or "refused", reason = reason }
    end
  end
  local monPreparation, reason = self._mons:preparePcChanges(expected, {
    party = party,
    partyAprijuice = partyAprijuice,
    boxUpdates = boxUpdates,
    metadata = metadata,
    activeBox = activeBox,
  })
  if monPreparation == nil then
    return { kind = reason == "stale" and "stale" or "refused", reason = reason }
  end
  if not monPreparation.isCurrent() or (bagPreparation ~= nil and not bagPreparation.isCurrent()) then
    return { kind = "stale", reason = "stale" }
  end
  monPreparation.publish()
  if bagPreparation ~= nil then
    bagPreparation.publish()
  end
  return {
    kind = monPreparation.changed and "changed" or "unchanged",
    partyChanged = party ~= nil,
    boxChanged = #boxUpdates > 0 or #metadata > 0 or activeBox ~= nil,
  }
end

return PcStorageActions
