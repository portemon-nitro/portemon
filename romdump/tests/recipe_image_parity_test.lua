-- Image recipe declarations that decide what pixels the native producer
-- renders, checked from the recipes' own family declarations (no ROM):
-- screen sizes, crops, edit addressing, OBJ mapping choices and the
-- source-index inputs of the battle HUD sprites.

local Assert = require("tests.support.Assert")
local GameVersion = require("romdump.src.source.GameVersion")

local T = {}

local function families(modulePath)
  return require(modulePath).families(GameVersion.VERSIONS.heartgold)
end

local function familyNamed(list, name)
  for _, family in ipairs(list) do
    if family.name == name then
      return family
    end
  end
  error("recipe declares no family named " .. name)
end

function T.mart_browse_composes_the_whole_screen_plane()
  local browse = familyNamed(families("romdump.src.build.recipes.menus.Mart"), "mart.browse-0")
  Assert.equal(browse.parameters.width, 256, "the browse canvas spans the screen plane width")
  Assert.equal(browse.parameters.height, 256, "the browse canvas spans the full 32-tile screen plane")
end

function T.bag_page_arrows_flash_through_the_selected_palette()
  local bag = families("romdump.src.build.recipes.menus.Bag")
  for _, name in ipairs({ "bag.sprite-page-arrow-previous", "bag.sprite-page-arrow-next" }) do
    local normal, selected = familyNamed(bag, name), familyNamed(bag, name .. "-selected")
    Assert.equal(selected.parameters.sequenceId, normal.parameters.sequenceId, "the flash keeps the arrow shape")
    Assert.isTrue(
      selected.parameters.paletteOverride ~= normal.parameters.paletteOverride,
      "the flash draws through its own palette bank"
    )
    Assert.isTrue(selected.outputs.frames.file ~= normal.outputs.frames.file, "the flash is its own image")
  end
end

function T.photo_album_page_stamps_are_one_tile_column_wide()
  local page = familyNamed(families("romdump.src.build.recipes.menus.Pc"), "pc.photo-pageart-0")
  Assert.equal(#page.parameters.layers, 3, "page art is the grid plus two arrow stamps")
  for index = 2, 3 do
    local layer = page.parameters.layers[index]
    Assert.equal(layer.crop.width, 8, "an arrow stamp is one tile column wide")
    Assert.equal(layer.crop.height, 16, "an arrow stamp is two tile rows tall")
  end
end

function T.pokedex_locked_fill_edits_address_the_scroll_plane_rows()
  local locked = familyNamed(families("romdump.src.build.recipes.menus.Pokedex"), "pokedex.dexmode-locked")
  local region = locked.parameters.region
  local planeColumns = 64
  Assert.equal(#locked.parameters.edits, region.widthTiles * region.heightTiles, "one edit per patched tile")
  for _, edit in ipairs(locked.parameters.edits) do
    local column = edit.index % planeColumns
    local row = (edit.index - column) / planeColumns
    Assert.isTrue(
      column >= region.x
        and column < region.x + region.widthTiles
        and row >= region.y
        and row < region.y + region.heightTiles,
      "every locked-fill edit lands inside its region on the 64-tile scroll plane"
    )
  end
end

function T.ending_and_opening_sprites_render_under_obj_mapping_zero()
  local Startup = require("romdump.src.build.recipes.Startup")
  local checked = 0
  for _, family in ipairs(Startup.families(GameVersion.VERSIONS.heartgold)) do
    local ending = family.name:find("^ending%.") ~= nil
    local openingSprite = family.name:find("^opening%-scene%-%d+%.sprite%-") ~= nil
    if family.operation == "nitro.g2d.animation" and (ending or openingSprite) then
      Assert.equal(family.parameters.mapping, 0, family.name .. " renders under OBJ mapping 0")
      checked = checked + 1
    end
  end
  Assert.isTrue(checked > 0, "the ending and opening animation leaves are declared")
end

function T.battle_hud_sprites_take_source_index_banks_from_their_cells()
  local list = families("romdump.src.build.recipes.BattleGlobal")
  for _, name in ipairs({ "battle-global.gauge-0", "battle-global.gauge-1", "battle-global.cursor" }) do
    local leaf = familyNamed(list, name)
    Assert.notNil(leaf.parameters.sourceIndex, name .. " publishes a source index")
    Assert.notNil(leaf.sources.cells, name .. " names the cell bank that assigns its tile banks")
  end
end

function T.battle_target_menu_patches_carry_their_tile_offsets()
  local menus = familyNamed(families("romdump.src.build.recipes.BattleGlobal"), "battle-global.menus")
  local byKey = {}
  for _, render in ipairs(menus.parameters.renders) do
    byKey[render.key] = render
  end
  local empty = byKey["menu-target-empty-target-0"]
  Assert.notNil(empty, "the empty target button is rendered")
  Assert.isTrue(#empty.edits > 0 and empty.edits[1].addOffset ~= nil, "the empty target button adds its tile offset")
  local frame = byKey["menu-target-2"]
  Assert.notNil(frame, "the target frame screen is rendered under its own key")
  Assert.isTrue(#frame.edits > 0, "the target frame screen is published cleared over the target buttons")
  Assert.isNil(byKey["menu-target-2-cleared"], "no separate cleared copy of the target frame screen exists")
end

return { tests = T }
