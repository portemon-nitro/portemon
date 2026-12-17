-- The walker's companion picker as a pick-one retail PC Storage lower
-- screen: box pages compose as the Withdraw browse workspace (wallpaper,
-- title with its arrows, 30 slots, cursor, RETURN) and the party page
-- (BOX_MON_SELECTOR_PARTY_PAGE, one past the last box) as the Deposit
-- party panel under the same title arrows. The shared storage command
-- vocabulary translates here into the walker's choices; drag custody
-- and the marking editor never apply to a pick-one view.

local MonCache = require("libs.assets.src.MonCache")
local PcStorageMenu = require("libs.hgss.src.ui.PcStorageMenu")

---@class PokewalkerBoxPicker
---@field commands table<string, MenuSurface.CommandSpec> the storage command set the walker interaction binds
---@field private _prepared PcStorageMenu.Prepared
---@field private _storage table<string, unknown>
local PokewalkerBoxPicker = {}
PokewalkerBoxPicker.__index = PokewalkerBoxPicker

PokewalkerBoxPicker.PARTY_PAGE = 18
local PARTY_PAGE = PokewalkerBoxPicker.PARTY_PAGE
local SLOTS_PER_BOX = 30
local PARTY_TITLE = "PARTY"

---@class PokewalkerBoxPickerOptions
---@field manifest table<string, unknown> the generated PC manifest
---@field select fun(box: integer, slot: integer) a slot was chosen (box PARTY_PAGE addresses the party)
---@field page fun(side: "prev"|"next") a title arrow was pressed
---@field back fun() RETURN was pressed

---@param opts PokewalkerBoxPickerOptions
---@return PokewalkerBoxPicker
function PokewalkerBoxPicker.new(opts)
  assert(type(opts) == "table", "the box picker requires its options")
  local select = assert(opts.select, "the box picker reports its chosen slot")
  local page = assert(opts.page, "the box picker reports its page arrows")
  local back = assert(opts.back, "the box picker reports RETURN")
  -- A press selects on contact; a slot's drag begin is refused so no
  -- custody capture outlives the press.
  local function slot(action)
    local address = action.address --[[@as table<string, integer|string>]]
    if address.kind == "party" then
      select(PARTY_PAGE, address.slot --[[@as integer]])
    else
      select(address.box --[[@as integer]], address.slot --[[@as integer]])
    end
    return false
  end
  local function command(action)
    local kind = action.event.type
    if kind == "box_prev" then
      page("prev")
    elseif kind == "box_next" then
      page("next")
    elseif kind == "return" then
      back()
    end
  end
  local function inert() end
  local commands = PcStorageMenu.commandSpecs({
    slot = slot,
    command = command,
    markingChoice = inert,
    markingSubmit = inert,
    markingCancel = inert,
  })
  local manifest = assert(opts.manifest, "the box picker draws from the PC manifest")
  return setmetatable({
    commands = commands,
    _prepared = PcStorageMenu.prepare(manifest, commands),
    _storage = manifest.storage,
  }, PokewalkerBoxPicker)
end

---@param entry table<string, unknown>|false|nil
---@return table<string, unknown>|false
local function shown(entry)
  if type(entry) ~= "table" then
    return false
  end
  local isEgg = entry.isEgg == true
  return {
    species = entry.species,
    isEgg = isEgg,
    iconKey = MonCache.iconSelector(entry.species --[[@as string]], entry.form --[[@as integer]], isEgg),
  }
end

---@param box integer
---@return string
function PokewalkerBoxPicker:_defaultName(box)
  local names = self._storage.boxNames --[[@as string[] ]]
  if box < #names then
    return names[box + 1]
  end
  local format = self._storage.expansionNameFormat --[[@as table<string, unknown>]]
  return format.prefix .. tostring(format.firstNumber + box) .. format.suffix
end

-- The storage view (with its admitted resting plan) for one page of
-- the walker's session view, the grid cursor, and the arrow side of
-- the last page change.
---@param walkerView PokewalkerView
---@param box integer
---@param grid PcStorageGrid
---@param scrollDirection ("prev"|"next")?
---@return table<string, unknown>
function PokewalkerBoxPicker:view(walkerView, box, grid, scrollDirection)
  local partyPage = box == PARTY_PAGE
  local boxSlots = {}
  local entry = not partyPage and walkerView.boxes[box + 1] or nil
  for slot = 1, SLOTS_PER_BOX do
    boxSlots[slot] = entry ~= nil and shown(entry.slots[slot]) or false
  end
  local party = {}
  for index, member in ipairs(walkerView.party) do
    party[index] = shown(member)
  end
  local node = grid:current()
  local view = {
    mode = partyPage and 0 or 1,
    tray = partyPage and "left" or "closed",
    keepBoxArrows = partyPage or nil,
    activeBox = box,
    wallpaperId = entry ~= nil and entry.wallpaperId or 0,
    boxName = partyPage and PARTY_TITLE or (entry ~= nil and entry.name or self:_defaultName(box)),
    boxSlots = boxSlots,
    party = party,
    boxScrollDirection = scrollDirection,
    cursor = { x = node.x, y = node.y, pose = grid:pose(), layout = grid:layoutName(), node = grid:index() },
    menuPrepared = self._prepared,
  }
  view.menuPlan =
    PcStorageMenu.planFor(self._prepared, view, { box = walkerView.boxRevision, party = walkerView.partyRevision })
  return view
end

return PokewalkerBoxPicker
