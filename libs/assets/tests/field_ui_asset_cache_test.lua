-- FieldUiAssetCache contract: strict paths, the FORMAT:romSha1:depHash
-- marker written last, isReady semantics (marker + manifest + every indexed
-- file), and strict rejection of malformed generated metadata (missing
-- arrays, unknown values, non-finite/negative/out-of-atlas rectangles).

local Assert = require("tests.support.Assert")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")

local T = {}

-- A valid manifest models the audited HGSS geometry: every dialogue frame
-- strip and the signpost frame are 18 tiles (144x8), every wayfinding
-- surface is 24 tiles precomposed as a 48x32 final rect. v6 schema
-- includes per-type signpost palettes and per-type frame geometry. The Start
-- Menu section carries the SUB-side interactive selector (seven normal
-- positions with anchors, label windows, hit rectangles, and ordered
-- directional candidates, plus the cancel bound) and source-composed icon
-- visuals (normal/selected records with signed frame offsets, the Bag
-- female pair as a first-class variant).
local function validManifest()
  local frameTiles = {}
  for frame = 0, 19 do
    frameTiles[frame] = { x = 0, y = 0, width = 144, height = 8 }
  end

  local function validPalette()
    local palette = {}
    for slot = 0, 15 do
      palette[slot] = { r = slot * 16, g = slot * 16, b = slot * 16 }
    end
    return palette
  end

  local dialogueFramePalettes = {}
  for frame = 0, 19 do
    dialogueFramePalettes[frame] = validPalette()
  end

  local built = {
    schema = FieldUiAssetCache.SCHEMA,
    reference = { width = 256, height = 192 },
    assets = {
      ["hgss.dialogue_frame.tiles"] = {
        image = "assets/generated/field/ui/dialogue-frame-tiles.g4im",
        width = 144,
        height = 168,
      },
      ["hgss.signpost.tiles"] = { image = "assets/generated/field/ui/signpost-tiles.g4im", width = 288, height = 16 },
      ["hgss.signpost.wayfinding"] = {
        image = "assets/generated/field/ui/wayfinding-tiles.g4im",
        width = 48,
        height = 64,
      },
      ["hgss.start_menu.background"] = {
        image = "assets/generated/field/ui/start-menu.g4im",
        width = 256,
        height = 192,
      },
      ["hgss.start_menu.icons"] = {
        image = "assets/generated/field/ui/start-menu-icons.g4im",
        width = 352,
        height = 80,
      },
      ["hgss.start_menu.icon_palette"] = {
        image = "assets/generated/field/ui/start-menu-icon-palette.g4im",
        width = 16,
        height = 2,
      },
      ["hgss.start_menu.chrome_sub"] = {
        image = "assets/generated/field/ui/start-menu-chrome-sub.g4im",
        width = 256,
        height = 256,
      },
      ["hgss.trainer_card.front"] = {
        image = "assets/generated/field/ui/trainer-card.g4im",
        width = 256,
        height = 1728,
      },
      ["hgss.dialogue_continue_cursor"] = {
        image = "assets/generated/field/ui/dialogue-continue-cursor.g4im",
        width = 48,
        height = 320,
      },
      ["hgss.naming_screen.base"] = {
        image = "assets/generated/field/ui/naming-screen-base.g4im",
        width = 256,
        height = 192,
      },
      ["hgss.naming_screen.page_upper"] = {
        image = "assets/generated/field/ui/naming-screen-page-upper.g4im",
        width = 256,
        height = 112,
      },
      ["hgss.naming_screen.page_lower"] = {
        image = "assets/generated/field/ui/naming-screen-page-lower.g4im",
        width = 256,
        height = 112,
      },
      ["hgss.naming_screen.page_symbols"] = {
        image = "assets/generated/field/ui/naming-screen-page-symbols.g4im",
        width = 256,
        height = 112,
      },
      ["hgss.yes_no_prompt.yes_normal"] = {
        image = "assets/generated/field/ui/yes-no-prompt-yes-normal.g4im",
        width = 48,
        height = 32,
      },
      ["hgss.yes_no_prompt.yes_selected"] = {
        image = "assets/generated/field/ui/yes-no-prompt-yes-selected.g4im",
        width = 48,
        height = 32,
      },
      ["hgss.yes_no_prompt.no_normal"] = {
        image = "assets/generated/field/ui/yes-no-prompt-no-normal.g4im",
        width = 48,
        height = 32,
      },
      ["hgss.yes_no_prompt.no_selected"] = {
        image = "assets/generated/field/ui/yes-no-prompt-no-selected.g4im",
        width = 48,
        height = 32,
      },
      ["hgss.input_glyphs"] = FieldUiFixture.badgeAsset(),
    },
    inputGlyphs = FieldUiFixture.badgeSection(),
    dialogueFrames = {
      count = 20,
      frameTiles = frameTiles,
      palettes = dialogueFramePalettes,
      standardFrame = {
        frameTiles = { x = 0, y = 160, width = 72, height = 8 },
        palette = validPalette(),
      },
      continueCursor = {
        asset = "hgss.dialogue_continue_cursor",
        cycle = { 0, 1, 2, 1 },
        framePrinterTicks = 9,
        placement = { x = 240, y = 168, width = 16, height = 16 },
        styles = (function()
          local styles = {}
          for style = 0, 19 do
            styles[style] = {
              phases = {
                [0] = { x = 0, y = style * 16, width = 16, height = 16 },
                [1] = { x = 16, y = style * 16, width = 16, height = 16 },
                [2] = { x = 32, y = style * 16, width = 16, height = 16 },
              },
            }
          end
          return styles
        end)(),
      },
    },
    signposts = {
      textColors = { foreground = 2, shadow = 10, background = 15 },
      types = {
        [0] = {
          sourceType = 0,
          palette = validPalette(),
          frameTiles = { x = 0, y = 0, width = 144, height = 8 },
          wayfinding = {
            [0] = { x = 0, y = 0, width = 48, height = 32 },
            [1] = { x = 0, y = 32, width = 48, height = 32 },
          },
        },
        [2] = {
          sourceType = 2,
          palette = validPalette(),
          frameTiles = { x = 144, y = 0, width = 144, height = 8 },
        },
      },
    },
    startMenu = {
      background = { x = 0, y = 0, width = 256, height = 192 },
      focusShake = {
        horizontal = {
          frames = {
            { dx = -2, dy = 0, duration = 2 },
            { dx = 3, dy = 0, duration = 2 },
            { dx = 0, dy = 0, duration = 2 },
          },
        },
        vertical = {
          frames = {
            { dx = 0, dy = -2, duration = 3 },
            { dx = 0, dy = 2, duration = 3 },
            { dx = 0, dy = 0, duration = 3 },
          },
        },
      },
      confirmHop = {
        frames = {
          { dx = 0, dy = -6, duration = 1 },
          { dx = 0, dy = -9, duration = 2 },
          { dx = 0, dy = 0, duration = 1 },
        },
      },
      interactive = FieldUiFixture.startMenuInteractive(),
      runningShoes = FieldUiFixture.startMenuRunningShoes(),
      registeredItems = FieldUiFixture.startMenuRegisteredItems(),
      iconTable = (function()
        local rows = {}
        local spriteIcons = {
          [0] = true,
          [1] = true,
          [2] = true,
          [3] = true,
          [4] = true,
          [5] = true,
          [6] = true,
          [7] = true,
          [11] = true,
          [12] = true,
        }
        local labels = { [0] = 0, [1] = 1, [2] = 2, [3] = 14, [4] = 3, [5] = 4, [6] = 5, [7] = 8, [11] = 34, [12] = 35 }
        local cell = 0
        for icon = 0, 12 do
          if spriteIcons[icon] then
            local normal = { x = cell * 32, y = 0, width = 32, height = 40 }
            local selected = { x = cell * 32, y = 40, width = 32, height = 40 }
            cell = cell + 1
            rows[icon + 1] = {
              art = "sprite",
              visual = {
                normal = {
                  asset = "hgss.start_menu.icons",
                  rect = normal,
                  offset = { x = 0, y = 0 },
                },
                selected = {
                  asset = "hgss.start_menu.icons",
                  rect = selected,
                  offset = { x = 0, y = 0 },
                },
              },
              label = labels[icon],
              labelKind = "static",
            }
          elseif icon == 10 then
            rows[icon + 1] = { art = "poke_icon", label = 32, labelKind = "static" }
          else
            rows[icon + 1] = { art = "text", label = 32, labelKind = "static" }
          end
        end
        rows[5].labelKind = "player_name"
        rows[3].variants = {
          female = {
            normal = {
              asset = "hgss.start_menu.icons",
              rect = { x = 10 * 32, y = 0, width = 32, height = 40 },
              offset = { x = 0, y = 0 },
            },
            selected = {
              asset = "hgss.start_menu.icons",
              rect = { x = 10 * 32, y = 40, width = 32, height = 40 },
              offset = { x = 0, y = 0 },
            },
          },
        }
        return rows
      end)(),
      iconPalette = { asset = "hgss.start_menu.icon_palette", banks = 2, selectionBank = 2 },
      contexts = {
        { 0, 1, 2, 3, 4, 5, 6 },
        { 7, 0, 1, 2, 3, 4, 6 },
        { 7, 0, 1, 3, 4, 6, 10 },
        { 7, 0, 1, 3, 4, 6, 9 },
        { 11, 0, 1, 2, 12, 4, 6 },
        { 1, 2, 4, 6, false, false, false },
        { 1, 4, 6, false, false, false, false },
      },
      actionIcons = {
        ["vanilla.pokedex"] = 0,
        ["vanilla.pokemon"] = 1,
        ["vanilla.bag"] = 2,
        ["vanilla.pokegear"] = 3,
        ["vanilla.trainer_card"] = 4,
        ["vanilla.save"] = 5,
        ["vanilla.options"] = 6,
      },
      chrome = {
        main = { asset = "hgss.start_menu.background", transparentAboveY = 136 },
        sub = { asset = "hgss.start_menu.chrome_sub" },
      },
      labelPalette = FieldUiFixture.startMenuLabelPalette(),
    },
    trainerCard = (function()
      local function rect(row)
        return { x = 0, y = row * 192, width = 256, height = 192 }
      end
      local stars = {}
      for star = 0, 5 do
        stars[star] = rect(star)
      end
      return {
        background = { stars = stars, noDex = rect(6) },
        portrait = { male = rect(7), female = rect(8) },
      }
    end)(),
    namingScreen = {
      base = { asset = "hgss.naming_screen.base", width = 256, height = 192 },
      pages = {
        upper = { asset = "hgss.naming_screen.page_upper", width = 256, height = 112 },
        lower = { asset = "hgss.naming_screen.page_lower", width = 256, height = 112 },
        symbols = { asset = "hgss.naming_screen.page_symbols", width = 256, height = 112 },
      },
      placement = { x = 11, y = 80, width = 256, height = 112 },
    },
    yesNoPrompt = (function()
      local function visual(asset)
        return { asset = asset, rect = { x = 0, y = 0, width = 48, height = 32 } }
      end
      return {
        shapes = {
          compact = {
            width = 48,
            height = 32,
            yes = {
              normal = visual("hgss.yes_no_prompt.yes_normal"),
              selected = visual("hgss.yes_no_prompt.yes_selected"),
            },
            no = {
              normal = visual("hgss.yes_no_prompt.no_normal"),
              selected = visual("hgss.yes_no_prompt.no_selected"),
            },
          },
        },
      }
    end)(),
  }
  -- The shared fixture builds the current v7 options section directly
  -- (header/footer shell bands, 256x72 frame plate, borrowed slider
  -- thumb); no migration scaffolding belongs here.
  return FieldUiFixture.addOptionsContract(FieldUiFixture.addNamingSemantics(built))
end

local function publishedCache(manifest)
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(FieldUiAssetCache.manifestPath(), manifest or validManifest())
  cache:write(FieldUiAssetCache.markerPath(), FieldUiAssetCache.marker("rom-sha", "dep-hash"))
  for _, entry in pairs((manifest or validManifest()).assets) do
    cache:write(entry.image, "png")
  end
  return cache
end

function T.contract_constants_flow_from_the_contract_owner()
  Assert.equal(FieldUiAssetCache.FORMAT, DerivedAssetContract.fieldUi.cacheFormat)
  Assert.equal(FieldUiAssetCache.SCHEMA, DerivedAssetContract.fieldUi.schema)
  Assert.equal(FieldUiAssetCache.marker("abc", "def"), "field-ui-cache-v1:abc:def")
end

function T.standard_yes_no_frame_record_is_required_and_strict()
  Assert.isTrue(FieldUiAssetCache.validateManifest(validManifest()))
  local function rejectStandard(mutate)
    local manifest = validManifest()
    mutate(manifest)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok)
    Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  end
  rejectStandard(function(m)
    m.schema = "g4-field-ui-v14"
  end)
  rejectStandard(function(m)
    m.dialogueFrames.standardFrame = nil
  end)
  rejectStandard(function(m)
    m.dialogueFrames.standardFrame.frameTiles.width = 64
  end)
  rejectStandard(function(m)
    m.dialogueFrames.standardFrame.member = 0
  end)
  rejectStandard(function(m)
    m.dialogueFrames.standardFrame.palette[15] = nil
  end)
  rejectStandard(function(m)
    m.dialogueFrames.standardFrame.palette[16] = { r = 0, g = 0, b = 0 }
  end)
  rejectStandard(function(m)
    m.dialogueFrames.standardFrame.palette[0].r = 256
  end)
end

function T.ready_requires_marker_manifest_and_every_indexed_file()
  local cache = publishedCache()
  Assert.isTrue(FieldUiAssetCache.isReady(cache, FieldUiAssetCache.marker("rom-sha", "dep-hash")))
  Assert.isFalse(
    FieldUiAssetCache.isReady(cache, FieldUiAssetCache.marker("rom-sha", "stale")),
    "marker must match exactly"
  )
  cache:remove(FieldUiAssetCache.markerPath())
  Assert.isFalse(FieldUiAssetCache.isReady(cache, FieldUiAssetCache.marker("rom-sha", "dep-hash")))
  local cache2 = publishedCache()
  cache2:remove("assets/generated/field/ui/start-menu.g4im")
  Assert.isFalse(
    FieldUiAssetCache.isReady(cache2, FieldUiAssetCache.marker("rom-sha", "dep-hash")),
    "a missing indexed file is not ready"
  )
end

local function reject(mutate, code)
  local manifest = validManifest()
  mutate(manifest)
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok)
  Assert.equal(assert(err).code, code)
end

function T.missing_or_unknown_schema_and_reference_are_rejected()
  reject(function(m)
    m.schema = "g4-field-ui-v0"
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.reference = { width = 320, height = 240 }
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.assets_must_be_non_empty_with_dimensions()
  reject(function(m)
    m.assets = {}
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.assets["hgss.start_menu.background"].width = -1
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.rectangles_outside_their_atlas_are_rejected()
  reject(function(m)
    m.startMenu.background = { x = 0, y = 0, width = 257, height = 192 }
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.background.x = 1.5
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[2] = { sourceType = "two" }
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.missing_sections_are_rejected()
  reject(function(m)
    m.dialogueFrames = nil
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu = nil
  end, "FIELD_UI_MANIFEST_INVALID")
end

local function dialoguePalettes()
  local palettes = {}
  for frame = 0, 19 do
    palettes[frame] = {}
    for slot = 0, 15 do
      palettes[frame][slot] = { r = slot * 16, g = slot * 16, b = slot * 16 }
    end
  end
  return palettes
end

function T.dialogue_frame_palettes_are_required_and_strict()
  reject(function(m)
    m.dialogueFrames.palettes = nil
  end, "FIELD_UI_MANIFEST_INVALID")

  reject(function(m)
    m.dialogueFrames.palettes = dialoguePalettes()
    m.dialogueFrames.palettes[0][11] = nil
  end, "FIELD_UI_MANIFEST_INVALID")

  reject(function(m)
    m.dialogueFrames.palettes = dialoguePalettes()
    m.dialogueFrames.palettes[0][11].r = 256
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- The start menu chrome and auxiliary records stay strict: the background
-- rect inside its atlas, advancing focus shake tracks with integral
-- canonical offsets on both retail axes, and both chrome sets referencing
-- indexed assets with the main transparency boundary.
function T.start_menu_chrome_and_auxiliary_records_are_strict()
  reject(function(m)
    m.startMenu.background = { x = 0, y = 0, width = 257, height = 192 }
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.focusShake = nil
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.focusShake.horizontal.frames = {}
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.focusShake.vertical.frames[1].dx = 1.5
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.confirmHop = nil
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.confirmHop.frames = {}
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    for _, track in pairs(m.startMenu.focusShake) do
      for _, frame in ipairs(track.frames) do
        frame.duration = 0
      end
    end
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.chrome.sub.asset = "hgss.start_menu.missing"
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.chrome.main.transparentAboveY = 0
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- The start menu icon-sprite contract: thirteen icon rows with valid art and
-- composed visuals, seven 7-entry context rows, sprite-backed action icons,
-- the shared icon atlas and palette record, and indexed chrome.
function T.start_menu_icon_contract_validation_is_strict()
  reject(function(m)
    m.startMenu.iconTable = nil
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.iconTable[13] = nil
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.iconTable[1].art = "baked"
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.iconTable[1].visual = nil
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.iconTable[9].art = "sprite"
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.contexts[1] = { 0, 1, 2, 3, 4, 5 }
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.contexts[1][1] = 13
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.actionIcons["vanilla.save"] = 9
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.startMenu.iconPalette.selectionBank = 3
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- Signpost type entries must be keyed by their own sourceType, and every
-- map-specific wayfinding record is a validated atlas rectangle.
function T.signpost_type_and_wayfinding_validation_is_strict()
  reject(function(m)
    m.signposts.types[2].sourceType = 3
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[7] = {}
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[2].wayfinding = {}
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].wayfinding[-1] = { x = 0, y = 0, width = 48, height = 32 }
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].wayfinding[1] = { x = 0, y = 0, width = 49, height = 32 }
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- The generated class is pinned to the audited HGSS geometry — every
-- dialogue frame strip and the signpost frame are the 18-tile 144x8 row,
-- every wayfinding surface is the 24-tile 48x32 final rect. A corrupted
-- dimension must be rejected by manifest validation before any renderer
-- draw, even when the wrong rect still fits inside its atlas.
function T.ui_row_geometry_must_match_the_hgss_strip_contract()
  reject(function(m)
    m.dialogueFrames.frameTiles[0].width = 136
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.dialogueFrames.frameTiles[1].height = 16
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].frameTiles.width = 136
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].wayfinding[0].width = 47
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].wayfinding[0].height = 31
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- A complete cursor contract passes, while each independently malformed
-- cursor field is rejected before runtime can consume the generated class.
-- The single dialogue strip is the only frame authority: a manifest with
-- no application record and no second atlas index validates cleanly.
function T.single_atlas_manifest_without_application_record_validates()
  local manifest = validManifest()
  Assert.isNil(manifest.dialogueFrames.application, "no application record is published")
  Assert.isNil(manifest.assets["hgss.application_frame.tiles"], "no second atlas is indexed")
  Assert.isTrue(FieldUiAssetCache.validateManifest(manifest))
end

function T.continuation_cursor_contract_rejects_incomplete_manifests()
  local complete = validManifest()
  Assert.isTrue(FieldUiAssetCache.validateManifest(complete))

  local mutations = {
    function(m)
      m.assets["hgss.dialogue_continue_cursor"] = nil
    end,
    function(m)
      m.dialogueFrames.continueCursor.styles[19] = nil
    end,
    function(m)
      m.dialogueFrames.continueCursor.styles[0].phases[2] = nil
    end,
    function(m)
      m.dialogueFrames.continueCursor.styles[0].phases[0].width = 15
    end,
    function(m)
      m.dialogueFrames.continueCursor.styles[0].phases[0].x = 40
    end,
    function(m)
      m.dialogueFrames.continueCursor.cycle = { 0, 1, 2, 3 }
    end,
    function(m)
      m.dialogueFrames.continueCursor.cycle = { 0, 1, 2 }
    end,
    function(m)
      m.dialogueFrames.continueCursor.placement.width = 0
    end,
    function(m)
      m.dialogueFrames.continueCursor.framePrinterTicks = 0
    end,
  }
  for index, mutate in ipairs(mutations) do
    local manifest = validManifest()
    mutate(manifest)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "cursor mutation " .. index .. " must be rejected: " .. tostring(err))
  end
end

-- v5 schema: signposts section requires textColors and per-type palettes.
-- v4 manifests without these new required fields must be rejected.
function T.v5_rejects_v4_manifest_missing_text_colors()
  reject(function(m)
    m.signposts.textColors = nil
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- Text slots are plain palette data: any integral slot 0..15 resolves
-- against the published per-type palettes, so only missing,
-- non-integral, or out-of-range slots fail here.
function T.v5_accepts_any_integral_text_color_slot()
  local manifest = validManifest()
  manifest.signposts.textColors = { foreground = 1, shadow = 9, background = 14 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(manifest), "in-range text slots validate")
end

function T.v5_rejects_non_integral_text_color_slot()
  reject(function(m)
    m.signposts.textColors.foreground = 2.5
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_text_color_out_of_range()
  reject(function(m)
    m.signposts.textColors.foreground = 16
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.textColors.shadow = -1
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- Per-type palette validation: must have exactly 16 entries (0..15), each
-- with r/g/b components as integers in 0..255.
function T.v5_rejects_type_missing_palette()
  reject(function(m)
    m.signposts.types[0].palette = nil
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_palette_with_fewer_than_16_entries()
  reject(function(m)
    m.signposts.types[0].palette[15] = nil
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_palette_with_more_than_16_entries()
  reject(function(m)
    m.signposts.types[0].palette[16] = { r = 0, g = 0, b = 0 }
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_palette_color_missing_components()
  reject(function(m)
    m.signposts.types[0].palette[0] = { r = 0, g = 0 }
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_palette_color_non_integral_component()
  reject(function(m)
    m.signposts.types[0].palette[0] = { r = 0.5, g = 0, b = 0 }
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_palette_color_out_of_range()
  reject(function(m)
    m.signposts.types[0].palette[0] = { r = 256, g = 0, b = 0 }
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].palette[5].b = -1
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- Per-type frameTiles validation: must exist, be exactly 144x8, and fit in
-- the signpost tiles atlas.
function T.v5_rejects_type_missing_frame_tiles()
  reject(function(m)
    m.signposts.types[0].frameTiles = nil
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_frame_tiles_wrong_dimensions()
  reject(function(m)
    m.signposts.types[0].frameTiles.width = 136
  end, "FIELD_UI_MANIFEST_INVALID")
  reject(function(m)
    m.signposts.types[0].frameTiles.height = 16
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.v5_rejects_frame_tiles_outside_atlas()
  reject(function(m)
    m.signposts.types[0].frameTiles = { x = 200, y = 0, width = 144, height = 8 }
  end, "FIELD_UI_MANIFEST_INVALID")
end

-- The interactive selector contract: exactly the seven normal positions with
-- source anchors, label windows, hit rectangles, and ordered directional
-- candidates, plus source-composed icon visuals carrying signed frame
-- offsets. Offsets may be negative (a composed frame may extend left/up of
-- its source anchor) while every atlas rect stays non-negative and in-atlas.
-- The shared valid manifest already carries that shape; the negative offset
-- below proves the validator accepts a frame extending left/up of its
-- source anchor.
local function interactiveManifest()
  local manifest = validManifest()
  -- A composed frame extending left/up of its source anchor keeps a negative
  -- offset while its atlas rect stays inside the shared atlas.
  manifest.startMenu.iconTable[1].visual.normal.offset = { x = -2, y = -4 }
  return manifest
end

function T.registered_item_tabs_record_is_required_and_strict()
  Assert.isTrue(FieldUiAssetCache.validateManifest(validManifest()))
  local function rejects(mutate)
    local manifest = validManifest()
    mutate(manifest.startMenu)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok)
    Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  end
  rejects(function(startMenu)
    startMenu.registeredItems = nil
  end)
  rejects(function(startMenu)
    startMenu.registeredItems[2] = nil
  end)
  rejects(function(startMenu)
    startMenu.registeredItems[1].button.anchor.x = 1.5
  end)
  rejects(function(startMenu)
    startMenu.registeredItems[2].button.visual = nil
  end)
  rejects(function(startMenu)
    startMenu.registeredItems[1].iconAnchor = nil
  end)
end

function T.running_shoes_toggle_record_is_required_and_strict()
  Assert.isTrue(FieldUiAssetCache.validateManifest(validManifest()))
  local function rejects(mutate)
    local manifest = validManifest()
    mutate(manifest.startMenu.runningShoes)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok)
    Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  end
  local missing = validManifest()
  missing.startMenu.runningShoes = nil
  local ok, err = FieldUiAssetCache.validateManifest(missing)
  Assert.isFalse(ok)
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  rejects(function(shoes)
    shoes.hitRect.width = 300
  end)
  rejects(function(shoes)
    shoes.button.anchor.x = 1.5
  end)
  rejects(function(shoes)
    shoes.button.on = nil
  end)
  rejects(function(shoes)
    shoes.indicator.off.rect.x = 400
  end)
  rejects(function(shoes)
    shoes.indicator.on.offset = nil
  end)
end

function T.interactive_position_contract_validates()
  Assert.isTrue(FieldUiAssetCache.validateManifest(interactiveManifest()))
end

-- Every malformed interactive topology is rejected once the validator owns
-- the position contract. These manifests keep the previous slot/icon shape so
-- the only new authority under test is the interactive record itself.
local function malformedInteractive(mutate)
  local manifest = validManifest()
  manifest.startMenu.interactive = FieldUiFixture.startMenuInteractive()
  mutate(manifest.startMenu)
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  return ok, err
end

function T.malformed_interactive_positions_are_rejected()
  local cases = {
    ["missing position"] = function(s)
      s.interactive.positions[3] = nil
    end,
    ["extra normal position"] = function(s)
      s.interactive.positions[7] = s.interactive.positions[0]
    end,
    ["missing direction"] = function(s)
      s.interactive.positions[0].navigation.up = nil
    end,
    ["wrong candidate count"] = function(s)
      s.interactive.positions[0].navigation.up = { 3, 2 }
    end,
    ["candidate outside the normal positions"] = function(s)
      s.interactive.positions[0].navigation.up = { 3, 2, 9 }
    end,
    ["missing cancel rectangle"] = function(s)
      s.interactive.cancelHitRect = nil
    end,
  }
  for name, mutate in pairs(cases) do
    local ok, err = malformedInteractive(mutate)
    Assert.isFalse(ok, "the malformed interactive contract must be rejected (" .. name .. ": " .. tostring(err) .. ")")
  end
end

-- Every malformed sprite visual is rejected: a missing or non-integral
-- offset, a rect escaping its atlas, or an incomplete gender variant must
-- fail validation rather than fall back to a guessed crop.
function T.malformed_sprite_visuals_are_rejected()
  local cases = {
    ["missing visual offset"] = function(s)
      s.iconTable[1].visual.normal.offset = nil
    end,
    ["non-integral visual offset"] = function(s)
      s.iconTable[1].visual.normal.offset = { x = 1.5, y = 0 }
    end,
    ["visual rect escaping its atlas"] = function(s)
      s.iconTable[1].visual.normal.rect = { x = 400, y = 0, width = 32, height = 40 }
    end,
    ["incomplete gender variant"] = function(s)
      s.iconTable[3].variants.female.selected = nil
    end,
  }
  for name, mutate in pairs(cases) do
    local manifest = interactiveManifest()
    mutate(manifest.startMenu)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "the malformed sprite visual must be rejected (" .. name .. ": " .. tostring(err) .. ")")
  end
end

-- The shared manifest edits for the selector migration must not disturb the
-- finalized naming stage: the full naming semantics keep validating.
function T.naming_stage_contract_still_validates()
  Assert.isTrue(FieldUiAssetCache.validateManifest(validManifest()))
end

function T.pokemon_subject_accepts_consumer_safe_semantic_variants()
  local manifest = validManifest()
  local naming = manifest.namingScreen
  naming.pokemonSubject.anchor = { x = -37, y = 104 }
  naming.pokemonSubject.frames = {
    { duration = 1, parts = { { iconFrame = 1, offset = { x = -12, y = 4 } } } },
    {
      duration = 9,
      parts = {
        { iconFrame = 1, offset = { x = 0, y = 0 } },
        { iconFrame = 1, offset = { x = 12, y = -8 } },
      },
    },
    { duration = 3, parts = { { iconFrame = 1, offset = { x = 22, y = -1 } } } },
  }
  naming.pokemonGenderMarkers.anchor = { x = -3, y = 61 }
  Assert.isTrue(
    FieldUiAssetCache.validateManifest(manifest),
    "consumer-safe semantic placement, frame, part, and icon-frame variants validate"
  )
end

function T.pokemon_subject_rejects_runtime_invalid_metadata()
  local cases = {
    {
      "empty frames",
      function(subject)
        subject.frames = {}
      end,
    },
    {
      "sparse frames",
      function(subject)
        subject.frames = { [1] = subject.frames[1], [3] = subject.frames[2] }
      end,
    },
    {
      "empty parts",
      function(subject)
        subject.frames[1].parts = {}
      end,
    },
    {
      "sparse parts",
      function(subject)
        subject.frames[1].parts = { [1] = subject.frames[1].parts[1], [3] = subject.frames[1].parts[1] }
      end,
    },
    {
      "invalid loop start",
      function(subject)
        subject.loopStartFrameIdx = #subject.frames
      end,
    },
    {
      "zero icon frame",
      function(subject)
        subject.frames[1].parts[1].iconFrame = 0
      end,
    },
    {
      "unsupported icon frame",
      function(subject)
        subject.frames[1].parts[1].iconFrame = 2
      end,
    },
    {
      "fractional icon frame",
      function(subject)
        subject.frames[1].parts[1].iconFrame = 1.5
      end,
    },
    {
      "fractional offset",
      function(subject)
        subject.frames[1].parts[1].offset.x = 1.5
      end,
    },
    {
      "non-finite offset",
      function(subject)
        subject.frames[1].parts[1].offset.y = math.huge
      end,
    },
    {
      "fractional anchor",
      function(subject)
        subject.anchor.x = 2.5
      end,
    },
    {
      "forbidden asset record",
      function(subject)
        subject.frames[1].parts[1].asset = "pokemon-icon"
      end,
    },
    {
      "forbidden pixel rectangle",
      function(subject)
        subject.frames[1].parts[1].rect = { x = 0, y = 0 }
      end,
    },
  }
  for _, case in ipairs(cases) do
    local manifest = validManifest()
    case[2](manifest.namingScreen.pokemonSubject)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "invalid mon subject metadata is rejected: " .. case[1])
    Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  end
end

function T.stale_v18_field_ui_manifest_is_rejected()
  local manifest = validManifest()
  manifest.schema = "g4-field-ui-v18"
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok, "a v18 manifest is stale under the current field-UI contract")
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
end

-- The start menu label palette is a required generated record: the retail
-- label roles with a compositing-transparent background so glyph
-- background pixels reveal already-rendered chrome.
function T.start_menu_label_palette_roles_are_required_with_transparent_background()
  local manifest = validManifest()
  manifest.startMenu.labelPalette = {
    foreground = { r = 248, g = 248, b = 248, a = 1 },
    shadow = { r = 112, g = 112, b = 112, a = 1 },
    background = { r = 40, g = 48, b = 56, a = 0 },
  }
  Assert.isTrue(FieldUiAssetCache.validateManifest(manifest), "a manifest carrying the label roles validates")
  local missing = validManifest()
  missing.startMenu.labelPalette = nil
  local ok, _ = FieldUiAssetCache.validateManifest(missing)
  Assert.isFalse(ok, "a manifest without the start menu label palette is stale")
  local opaque = validManifest()
  opaque.startMenu.labelPalette = {
    foreground = { r = 248, g = 248, b = 248, a = 1 },
    shadow = { r = 112, g = 112, b = 112, a = 1 },
    background = { r = 40, g = 48, b = 56, a = 1 },
  }
  local okOpaque, _ = FieldUiAssetCache.validateManifest(opaque)
  Assert.isFalse(okOpaque, "an opaque label background would repaint chrome and must be rejected")
end

-- The two-row choice prompt section: one 48x32 button per row with a
-- normal and a selected visual each, every visual resolved through the
-- shared asset index by semantic id. The prompt artwork is a required
-- generated record: a manifest without it is stale and must fail.
local function promptAssets(manifest)
  manifest.assets["hgss.yes_no_prompt.yes_normal"] =
    { image = "assets/generated/field/ui/yes-no-prompt-yes-normal.g4im", width = 48, height = 32 }
  manifest.assets["hgss.yes_no_prompt.yes_selected"] =
    { image = "assets/generated/field/ui/yes-no-prompt-yes-selected.g4im", width = 48, height = 32 }
  manifest.assets["hgss.yes_no_prompt.no_normal"] =
    { image = "assets/generated/field/ui/yes-no-prompt-no-normal.g4im", width = 48, height = 32 }
  manifest.assets["hgss.yes_no_prompt.no_selected"] =
    { image = "assets/generated/field/ui/yes-no-prompt-no-selected.g4im", width = 48, height = 32 }
end

local function promptSection()
  local function visual(asset)
    return { asset = asset, rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  return {
    shapes = {
      compact = {
        width = 48,
        height = 32,
        yes = {
          normal = visual("hgss.yes_no_prompt.yes_normal"),
          selected = visual("hgss.yes_no_prompt.yes_selected"),
        },
        no = {
          normal = visual("hgss.yes_no_prompt.no_normal"),
          selected = visual("hgss.yes_no_prompt.no_selected"),
        },
      },
    },
  }
end

local function manifestWithPrompt()
  local manifest = validManifest()
  promptAssets(manifest)
  manifest.yesNoPrompt = promptSection()
  return manifest
end

function T.two_row_prompt_section_is_required()
  Assert.isTrue(
    FieldUiAssetCache.validateManifest(manifestWithPrompt()),
    "a manifest carrying the four 48x32 prompt states validates"
  )
  reject(function(m)
    m.yesNoPrompt = nil
  end, "FIELD_UI_MANIFEST_INVALID")
end

function T.stale_prompt_less_manifest_schema_is_rejected()
  local manifest = validManifest()
  manifest.schema = "g4-field-ui-v14"
  local ok, _ = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok, "a manifest on the previous schema without the prompt section is stale")
end

-- The option-control section carries exactly the three indexed backdrop
-- roles (header and footer 256x24 shell bands plus the 256x192 preview)
-- plus the required transparent 256x30 selected-row indicator and the three
-- mandatory scrolling row plates (odd/even 256x24, frame 256x72) under
-- manifest version 7. A missing role, an extra role, a swapped or unindexed
-- asset id, or a missized indexed asset is stale.
function T.options_backdrops_require_the_two_indexed_roles()
  local overlayKey = "hgss.options.selection_overlay"
  -- Built directly from the shared fixture, which already carries the
  -- current v7 options section (shell-band backdrops, indexed strip,
  -- scrolling row plates).
  local function completeManifest()
    return validManifest()
  end
  local manifest = completeManifest()
  Assert.equal(manifest.options.version, 7, "the fixture carries the current options section")
  Assert.equal(manifest.options.selectionOverlay, overlayKey, "the fixture indexes its selected-row strip")
  Assert.equal(
    FieldUiAssetCache.ASSET.OPTIONS_SELECTION_OVERLAY,
    overlayKey,
    "the asset index names the selected-row strip"
  )
  Assert.equal(manifest.options.backdrops.header, FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND)
  Assert.equal(manifest.options.backdrops.footer, FieldUiAssetCache.ASSET.OPTIONS_FOOTER_BACKGROUND)
  Assert.equal(manifest.options.backdrops.preview, FieldUiAssetCache.ASSET.OPTIONS_PREVIEW_BACKGROUND)
  local overlayEntry = assert(manifest.assets[overlayKey], "the selected-row strip asset is indexed")
  Assert.equal(overlayEntry.width, 256, "the selected-row strip width")
  Assert.equal(overlayEntry.height, 30, "the selected-row strip height")
  Assert.isTrue(FieldUiAssetCache.validateManifest(manifest), "the indexed backdrops and strip validate")
  local cases = {
    ["missing preview role"] = function(o)
      o.backdrops.preview = nil
    end,
    ["missing header role"] = function(o)
      o.backdrops.header = nil
    end,
    ["missing footer role"] = function(o)
      o.backdrops.footer = nil
    end,
    ["missing selection overlay role"] = function(o)
      o.selectionOverlay = nil
    end,
    ["extra role"] = function(o)
      o.backdrops.overlay = FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND
    end,
    ["swapped roles"] = function(o)
      o.backdrops.header, o.backdrops.preview = o.backdrops.preview, o.backdrops.header
    end,
    ["unindexed asset id"] = function(o)
      o.backdrops.preview = "hgss.options.missing"
    end,
    ["unindexed overlay asset id"] = function(o)
      o.selectionOverlay = "hgss.options.missing"
    end,
    ["missing section"] = function(o)
      o.backdrops = nil
    end,
    ["missing row plates"] = function(o)
      o.rowBackings = nil
    end,
    ["extra plate role"] = function(o)
      o.rowBackings.extra = FieldUiAssetCache.ASSET.OPTIONS_ROW_ODD
    end,
    ["swapped plate roles"] = function(o)
      o.rowBackings.odd, o.rowBackings.even = o.rowBackings.even, o.rowBackings.odd
    end,
    ["unindexed plate id"] = function(o)
      o.rowBackings.odd = "hgss.options.missing"
    end,
  }
  for name, mutate in pairs(cases) do
    local broken = completeManifest()
    mutate(broken.options)
    local ok, err = FieldUiAssetCache.validateManifest(broken)
    Assert.isFalse(ok, "the malformed options backdrop contract is rejected (" .. name .. ")")
    Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  end
  local missized = completeManifest()
  missized.assets[FieldUiAssetCache.ASSET.OPTIONS_PREVIEW_BACKGROUND].width = 128
  local ok, err = FieldUiAssetCache.validateManifest(missized)
  Assert.isFalse(ok, "a missized indexed backdrop asset is rejected")
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  local missizedHeader = completeManifest()
  missizedHeader.assets[FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND].height = 32
  local headerOk, headerErr = FieldUiAssetCache.validateManifest(missizedHeader)
  Assert.isFalse(headerOk, "a missized header shell band is rejected")
  Assert.equal(assert(headerErr).code, "FIELD_UI_MANIFEST_INVALID")
  local missizedFooter = completeManifest()
  missizedFooter.assets[FieldUiAssetCache.ASSET.OPTIONS_FOOTER_BACKGROUND].width = 128
  local footerOk, footerErr = FieldUiAssetCache.validateManifest(missizedFooter)
  Assert.isFalse(footerOk, "a missized footer shell band is rejected")
  Assert.equal(assert(footerErr).code, "FIELD_UI_MANIFEST_INVALID")
  local missizedStrip = completeManifest()
  missizedStrip.assets[overlayKey].height = 32
  local stripOk, stripErr = FieldUiAssetCache.validateManifest(missizedStrip)
  Assert.isFalse(stripOk, "a missized selected-row strip is rejected")
  Assert.equal(assert(stripErr).code, "FIELD_UI_MANIFEST_INVALID")
  local missingImage = completeManifest()
  missingImage.assets[overlayKey] = nil
  local imageOk, imageErr = FieldUiAssetCache.validateManifest(missingImage)
  Assert.isFalse(imageOk, "a missing indexed strip image is rejected")
  Assert.equal(assert(imageErr).code, "FIELD_UI_MANIFEST_INVALID")
  local missizedPlate = completeManifest()
  missizedPlate.assets[FieldUiAssetCache.ASSET.OPTIONS_ROW_FRAME].height = 32
  local plateOk, plateErr = FieldUiAssetCache.validateManifest(missizedPlate)
  Assert.isFalse(plateOk, "a missized row plate asset is rejected")
  Assert.equal(assert(plateErr).code, "FIELD_UI_MANIFEST_INVALID")
  local missingPlate = completeManifest()
  missingPlate.assets[FieldUiAssetCache.ASSET.OPTIONS_ROW_ODD] = nil
  local plateImageOk, plateImageErr = FieldUiAssetCache.validateManifest(missingPlate)
  Assert.isFalse(plateImageOk, "a missing indexed row plate image is rejected")
  Assert.equal(assert(plateImageErr).code, "FIELD_UI_MANIFEST_INVALID")
end

function T.prompt_section_rejects_wrong_dimensions()
  local cases = {
    function(s)
      s.shapes.compact.width = 64
    end,
    function(s)
      s.shapes.compact.height = 16
    end,
    function(s)
      s.shapes.compact.yes.normal.rect = { x = 0, y = 0, width = 47, height = 32 }
    end,
    function(s)
      s.shapes.compact.no.selected.rect = { x = 8, y = 0, width = 48, height = 32 }
    end,
  }
  for index, mutate in ipairs(cases) do
    local manifest = manifestWithPrompt()
    mutate(manifest.yesNoPrompt)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "prompt dimension case " .. index .. " must be rejected: " .. tostring(err))
  end
end

function T.prompt_section_rejects_missing_or_unindexed_states()
  local cases = {
    function(s)
      s.shapes.compact.yes.selected = nil
    end,
    function(s)
      s.shapes.compact.no = nil
    end,
    function(s)
      s.shapes.compact.yes.normal.asset = "hgss.yes_no_prompt.missing"
    end,
    function(s)
      s.shapes.compact = nil
    end,
  }
  for index, mutate in ipairs(cases) do
    local manifest = manifestWithPrompt()
    mutate(manifest.yesNoPrompt)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "prompt state case " .. index .. " must be rejected: " .. tostring(err))
  end
end

function T.prompt_section_rejects_extra_shapes_and_source_identities()
  local cases = {
    function(s)
      s.shapes.wide = s.shapes.compact
    end,
    function(s)
      s.shapes.compact.yes.normal.member = 2
    end,
    function(s)
      s.shapes.compact.no.selected.narc = "touch_subwindow"
    end,
    function(s)
      s.shapes.compact.yes.selected.plttSlot = 9
    end,
    function(s)
      s.shapes.compact.no.normal.bgId = 5
    end,
    function(s)
      s.shapes.compact.yes.normal.tileStart = 0x81
    end,
  }
  for index, mutate in ipairs(cases) do
    local manifest = manifestWithPrompt()
    mutate(manifest.yesNoPrompt)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "prompt contract case " .. index .. " must be rejected: " .. tostring(err))
  end
end

function T.generic_manifest_accepts_safe_timing_and_placement_variants()
  local timing = validManifest()
  timing.dialogueFrames.continueCursor.framePrinterTicks = 12
  Assert.isTrue(FieldUiAssetCache.validateManifest(timing), "a positive cursor cadence stays consumable")
  local moved = validManifest()
  moved.dialogueFrames.continueCursor.placement = { x = 232, y = 160, width = 16, height = 16 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(moved), "a canonical cursor placement stays consumable")
  local palette = validManifest()
  palette.signposts.textColors = { foreground = 3, shadow = 11, background = 14 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(palette), "in-range text slots stay consumable")
end

function T.valid_section_variants_remain_ready_as_one_published_manifest()
  local manifest = interactiveManifest()
  manifest.dialogueFrames.continueCursor.framePrinterTicks = 12
  manifest.signposts.textColors = { foreground = 3, shadow = 11, background = 14 }
  manifest.namingScreen.pokemonSubject.anchor = { x = -37, y = 104 }
  manifest.namingScreen.pokemonSubject.frames[1].parts[1].offset = { x = -12, y = 4 }

  Assert.isTrue(FieldUiAssetCache.validateManifest(manifest))
  Assert.isTrue(FieldUiAssetCache.isReady(publishedCache(manifest), FieldUiAssetCache.marker("rom-sha", "dep-hash")))
end

function T.start_menu_failure_precedes_naming_failure_and_repair_exposes_naming_error()
  local manifest = validManifest()
  manifest.startMenu.runningShoes.hitRect.width = 300
  manifest.namingScreen.playerSubjects.female.anchor = nil

  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok)
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
  Assert.isTrue(assert(err).message:find("Running Shoes hit rectangle", 1, true) ~= nil)

  manifest.startMenu.runningShoes.hitRect.width = 32
  local repairedOk, namingErr = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(repairedOk)
  Assert.equal(assert(namingErr).code, "FIELD_UI_MANIFEST_INVALID")
  Assert.isTrue(assert(namingErr).message:find("namingScreen.playerSubjects.female", 1, true) ~= nil)
end

function T.readiness_reports_ready_without_repeating_the_deep_contract_audit()
  local manifest = validManifest()
  manifest.dialogueFrames.continueCursor.framePrinterTicks = 12
  local marker = FieldUiAssetCache.marker("rom-sha", "dep-hash")
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(FieldUiAssetCache.manifestPath(), manifest)
  cache:write(FieldUiAssetCache.markerPath(), marker)
  for _, entry in pairs(manifest.assets) do
    cache:write(entry.image, "png")
  end
  Assert.isTrue(FieldUiAssetCache.isReady(cache, marker), "a published safe variant reads ready")
  cache:remove("assets/generated/field/ui/start-menu.g4im")
  Assert.isFalse(FieldUiAssetCache.isReady(cache, marker), "a missing indexed file is not ready")
  local wrongSchema = validManifest()
  wrongSchema.schema = "stale-schema"
  local cache2 = CacheFs.forVersion("heartgold", FakeCache.new())
  cache2:writeLua(FieldUiAssetCache.manifestPath(), wrongSchema)
  cache2:write(FieldUiAssetCache.markerPath(), marker)
  for _, entry in pairs(wrongSchema.assets) do
    cache2:write(entry.image, "png")
  end
  Assert.isFalse(FieldUiAssetCache.isReady(cache2, marker), "a wrong schema is not ready")
end

function T.persisted_manifest_with_rejected_cursor_timing_is_not_ready()
  local marker = FieldUiAssetCache.marker("rom-sha", "dep-hash")
  local cache = publishedCache()
  Assert.isTrue(FieldUiAssetCache.isReady(cache, marker), "the published class reads ready before damage")
  local manifest = assert(cache:loadLua(FieldUiAssetCache.manifestPath()), "the persisted manifest reads back")
  Assert.isTrue(FieldUiAssetCache.validateManifest(manifest), "the persisted manifest validates before damage")
  manifest.dialogueFrames.continueCursor.framePrinterTicks = 0
  Assert.isFalse(FieldUiAssetCache.validateManifest(manifest), "the corrupted cursor timing is rejected")
  cache:writeLua(FieldUiAssetCache.manifestPath(), manifest)
  Assert.isFalse(
    FieldUiAssetCache.isReady(cache, marker),
    "a persisted manifest with rejected cursor timing is not ready"
  )
end

function T.continuation_cursor_cycle_accepts_any_four_phase_sequence()
  local alternate = validManifest()
  alternate.dialogueFrames.continueCursor.cycle = { 0, 1, 0, 1 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(alternate), "a four-phase sequence of valid phases validates")
  local short = validManifest()
  short.dialogueFrames.continueCursor.cycle = { 0, 1, 2 }
  Assert.isFalse(FieldUiAssetCache.validateManifest(short), "a short cycle must fail")
  local wild = validManifest()
  wild.dialogueFrames.continueCursor.cycle = { 0, 1, 2, 9 }
  Assert.isFalse(FieldUiAssetCache.validateManifest(wild), "a phase outside 0..2 must fail")
end

-- Each independently varied safe value stays consumable: a positive cursor
-- cadence, a legal four-phase cycle, in-range signpost palette slots, and a
-- supported cursor placement all validate against the current contract.
function T.safe_timing_phase_palette_and_placement_variants_validate()
  local cadence = validManifest()
  cadence.dialogueFrames.continueCursor.framePrinterTicks = 12
  Assert.isTrue(FieldUiAssetCache.validateManifest(cadence), "a positive cursor cadence validates")
  local phases = validManifest()
  phases.dialogueFrames.continueCursor.cycle = { 0, 1, 0, 1 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(phases), "a legal four-phase cycle validates")
  local slots = validManifest()
  slots.signposts.textColors = { foreground = 3, shadow = 11, background = 14 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(slots), "in-range signpost palette slots validate")
  local placement = validManifest()
  placement.dialogueFrames.continueCursor.placement = { x = 232, y = 160, width = 16, height = 16 }
  Assert.isTrue(FieldUiAssetCache.validateManifest(placement), "a supported cursor placement validates")
end

-- Malformed live metadata stays cold: every independently corrupted persisted
-- manifest is rejected by validation and reads not-ready, while restoring
-- the valid manifest returns readiness.
function T.persisted_malformed_manifests_are_not_ready_until_restored()
  local marker = FieldUiAssetCache.marker("rom-sha", "dep-hash")
  local corruptions = {
    ["missing required section"] = function(m)
      m.dialogueFrames = nil
    end,
    ["atlas escape"] = function(m)
      m.startMenu.background = { x = 0, y = 0, width = 257, height = 192 }
    end,
    ["corrupt palette slot"] = function(m)
      m.signposts.types[0].palette[0] = { r = 256, g = 0, b = 0 }
    end,
    ["zero cursor timing"] = function(m)
      m.dialogueFrames.continueCursor.framePrinterTicks = 0
    end,
  }
  for name, mutate in pairs(corruptions) do
    local manifest = validManifest()
    mutate(manifest)
    local ok, err = FieldUiAssetCache.validateManifest(manifest)
    Assert.isFalse(ok, "the corrupted manifest is rejected (" .. name .. ")")
    Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID", "the owned error is reported (" .. name .. ")")
    local cache = publishedCache(manifest)
    Assert.isFalse(
      FieldUiAssetCache.isReady(cache, marker),
      "the corrupted persisted manifest is not ready (" .. name .. ")"
    )
    cache:writeLua(FieldUiAssetCache.manifestPath(), validManifest())
    Assert.isTrue(
      FieldUiAssetCache.isReady(cache, marker),
      "restoring the valid manifest returns readiness (" .. name .. ")"
    )
  end
end

-- An unrelated failure during validation is not reported as invalid data:
-- the sentinel raised by test-local input access escapes unchanged, with no
-- success result and no invalid-manifest substitution.
function T.unrelated_access_failure_escapes_without_invalid_manifest_substitution()
  local sentinel = {}
  local manifest = setmetatable({}, {
    __index = function()
      error(sentinel, 0)
    end,
  })
  local ok, err = pcall(FieldUiAssetCache.validateManifest, manifest)
  Assert.isFalse(ok, "an unrelated access failure is not a success")
  Assert.isTrue(err == sentinel, "the unrelated failure escapes unchanged")
end

-- A player subject without its source anchor is malformed data, not a
-- traversal accident: validation reports the owned invalid-manifest error
-- instead of raising a raw indexing failure.
function T.player_subject_without_anchor_is_rejected_as_invalid_manifest()
  local manifest = validManifest()
  manifest.namingScreen.playerSubjects.female.anchor = nil
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok, "a subject without its source anchor must fail")
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID", "the owned error names the malformed anchor")
end

-- The incoming-call projection is a strict generated record once a class
-- advertises a caller notice: the ringing animation and the caller bubble
-- with its indexed slices and opaque plate/name roles must all be present,
-- so a stale class that predates the caller bubble fails readiness.
function T.phone_notification_requires_the_caller_bubble()
  local function withCall()
    return FieldUiFixture.addStartMenuPhoneNotification(validManifest())
  end
  Assert.isTrue(FieldUiAssetCache.validateManifest(withCall()), "the compiled call projection validates")
  local cases = {
    ["missing bubble"] = function(m)
      m.startMenu.phoneNotification.bubble = nil
    end,
    ["unindexed ringing atlas"] = function(m)
      m.startMenu.phoneNotification.ringing.asset = "hgss.start_menu.unknown"
    end,
    ["slice escapes its atlas"] = function(m)
      m.startMenu.phoneNotification.bubble.left.rect.x = 30
    end,
    ["transparent plate"] = function(m)
      m.startMenu.phoneNotification.bubble.plate.a = 0
    end,
    ["missing name shadow"] = function(m)
      m.startMenu.phoneNotification.bubble.name.shadow = nil
    end,
  }
  for name, mutate in pairs(cases) do
    local stale = withCall()
    mutate(stale)
    Assert.isFalse(FieldUiAssetCache.validateManifest(stale), "a stale call projection is rejected: " .. name)
  end
end

local function badgeGlyphs(overrides)
  local glyphs = {
    a = { x = 0, y = 0, width = 16, height = 16 },
    b = { x = 16, y = 0, width = 16, height = 16 },
    x = { x = 32, y = 0, width = 16, height = 16 },
    y = { x = 48, y = 0, width = 16, height = 16 },
    psCross = { x = 64, y = 0, width = 16, height = 16 },
    psCircle = { x = 80, y = 0, width = 16, height = 16 },
    psSquare = { x = 96, y = 0, width = 16, height = 16 },
    psTriangle = { x = 112, y = 0, width = 16, height = 16 },
    keyTab = { x = 0, y = 16, width = 48, height = 16 },
    keyEscape = { x = 48, y = 16, width = 16, height = 16 },
    keyReturn = { x = 64, y = 16, width = 32, height = 32 },
  }
  if overrides ~= nil then
    for key, rect in pairs(overrides) do
      glyphs[key] = rect
    end
  end
  return glyphs
end

local function manifestWithBadges(overrides)
  local manifest = validManifest()
  manifest.assets["hgss.input_glyphs"] = {
    image = "assets/generated/field/ui/input-glyphs.g4im",
    width = 128,
    height = 64,
  }
  manifest.inputGlyphs = { asset = "hgss.input_glyphs", glyphs = badgeGlyphs(overrides) }
  return manifest
end

local function rejectBadges(mutate)
  local manifest = manifestWithBadges()
  mutate(manifest)
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok, "a malformed badge section is rejected")
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
end

function T.badge_asset_id_is_a_protocol_constant()
  Assert.equal(FieldUiAssetCache.ASSET.INPUT_GLYPHS, "hgss.input_glyphs")
end

function T.stale_manifests_without_the_badge_section_are_rejected()
  local manifest = manifestWithBadges()
  manifest.inputGlyphs = nil
  manifest.assets["hgss.input_glyphs"] = nil
  local ok, err = FieldUiAssetCache.validateManifest(manifest)
  Assert.isFalse(ok, "a manifest without the badge section is stale")
  Assert.equal(assert(err).code, "FIELD_UI_MANIFEST_INVALID")
end

function T.well_formed_badge_sections_validate()
  Assert.isTrue(FieldUiAssetCache.validateManifest(manifestWithBadges()))
end

function T.badge_sections_require_every_mandatory_glyph()
  for _, key in ipairs({
    "a",
    "b",
    "x",
    "y",
    "psCross",
    "psCircle",
    "psSquare",
    "psTriangle",
    "keyTab",
    "keyEscape",
    "keyReturn",
  }) do
    rejectBadges(function(m)
      m.inputGlyphs.glyphs[key] = nil
    end)
  end
end

function T.badge_rects_stay_bounded_disjoint_and_native_sized()
  rejectBadges(function(m)
    m.inputGlyphs.glyphs.keyTab = { x = 100, y = 48, width = 48, height = 16 }
  end)
  rejectBadges(function(m)
    m.inputGlyphs.glyphs.keyEscape = { x = 0, y = 16, width = 48, height = 16 }
  end)
  rejectBadges(function(m)
    m.inputGlyphs.glyphs.a = { x = 0, y = 0, width = 15, height = 16 }
  end)
  rejectBadges(function(m)
    m.inputGlyphs.glyphs.psCircle = { x = 80, y = 0, width = 0, height = 16 }
  end)
end

function T.badge_sections_resolve_through_the_shared_asset_index()
  rejectBadges(function(m)
    m.inputGlyphs.asset = "hgss.missing_badges"
  end)
  rejectBadges(function(m)
    m.assets["hgss.input_glyphs"] = nil
  end)
end

return { tests = T }
