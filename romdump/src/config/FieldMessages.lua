-- Static source configuration for field-message compilation and fonts, plus
-- the required message-bank enumeration over frozen catalog references.

local MenuProtocol = require("libs.assets.src.MenuProtocol")
local PokegearSources = require("romdump.src.config.PokegearSources")

local FieldMessages = {
  schema = 1,
  charmapVersion = "hgss-charmap-v1",
  requiredBanks = {
    219, 445, 254, 40, 10, 265, 203, 752, 211, 30, 435, 728, 21, 735, 224,
    640, 271, 730, 279, 280, 273, 270, 202, 723, 731, 738,
    -- Bank 1 prints the Unown Report book; banks 430/428 carry Safari
    -- Zone object and area names read by native object/area identity.
    1, 430, 428,
    -- Banks 216-218 print the dress-up fashion messages (fashion names,
    -- article form, contest background names) from the common
    -- receive-accessory / receive-background std scripts, which no map
    -- header or script-member association names.
    216, 217, 218,
  },
  provenance = {
    repo = "retail ROM",
  },
  -- Battle text uses FontIDs 0, 1, and 4; the Unown inscription and
  -- MsgFont3 messages use FontID 3. Each ID maps directly to the same
  -- `NARC_graphic_font` glyph member.
  fontIds = { 0, 1, 3, 4 },
  fontGlyphMembers = { [0] = 0, [1] = 1, [3] = 3, [4] = 4 },
  -- Member 6 is the screen-focus indicator set the text printer blits next
  -- to YESNO prompts.
  fontFocusIndicatorMember = 6,
  fontPaletteMember = 7,
  -- Palette slots the focus-indicator tiles use as the four YESNO layers,
  -- in layer order.
  fontFocusPaletteSlots = { 11, 12, 13, 14 },
  -- Atlas packing: 16px glyphs in a fixed grid.
  atlasGlyphsPerRow = 64,
}

-- Every source-referenced message bank in stable order: map-header banks,
-- script-member banks, the list-menu/start-menu protocol banks, the static
-- extras above, and the code-addressed pokegear banks. Map records are the
-- full catalog records (messageMemberId); scriptBanks maps memberId -> bankId.
---@param maps table[] full map catalog records
---@param scriptBanks table<integer, integer>
---@return integer[]
function FieldMessages.requiredBankIds(maps, scriptBanks)
  local set = {}
  for _, map in ipairs(maps) do
    local bankId = assert(map.messageMemberId)
    assert(type(bankId) == "number" and bankId >= 0 and bankId % 1 == 0)
    set[bankId] = true
  end
  for _, bankId in pairs(scriptBanks) do
    assert(type(bankId) == "number" and bankId >= 0 and bankId % 1 == 0)
    set[bankId] = true
  end
  set[MenuProtocol.STANDARD_MESSAGE_BANK] = true
  set[MenuProtocol.START_MENU_MESSAGE_BANK] = true
  for _, bankId in ipairs(FieldMessages.requiredBanks) do
    set[bankId] = true
  end
  for _, bankId in ipairs(PokegearSources.phoneMessageBankIds()) do
    set[bankId] = true
  end
  -- The radio broadcast banks are addressed only by the radio show sources;
  -- no map header or field script bank names them.
  for _, bankId in ipairs(PokegearSources.broadcastMessageBankIds()) do
    set[bankId] = true
  end
  set[PokegearSources.phoneClassLabels.specialBank] = true
  set[PokegearSources.phoneClassLabels.trainerBank] = true
  set[PokegearSources.phoneClassLabels.landmarkBank] = true
  set[PokegearSources.phoneClassLabels.landmarkFallbackBank] = true
  set[PokegearSources.regionMapMessageBank] = true
  set[PokegearSources.configureMessageBank] = true
  local out = {}
  for bankId in pairs(set) do
    out[#out + 1] = bankId
  end
  table.sort(out)
  return out
end

return FieldMessages
