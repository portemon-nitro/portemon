-- The Pokegear asset manifest is a closed source-neutral contract: valid
-- custom records validate without ROM identities, duplicate semantic keys
-- and dangling order references fail naming the offender, malformed visuals
-- and animations are rejected, and unknown top-level sections never pass.

local Assert = require("tests.support.Assert")
local PokegearRegionMapFixture = require("tests.support.PokegearRegionMapFixture")

local T = {}

local function visualRef(path)
  return { image = path, width = 64, height = 64, anchorX = 0, anchorY = 0 }
end

-- Per-skin radio text palette banks (title and window, sixteen colors
-- each): the schema requires them on every validating manifest.
local function radioTextPalette()
  local bank = {}
  for index = 1, 16 do
    bank[index] = { r = index, g = index, b = index }
  end
  local palettes = {}
  for skin = 0, 5 do
    palettes[skin] = { title = bank, window = bank }
  end
  return palettes
end

-- The required phone call-dim roles beside the panel stub: the schema
-- under test rejects any manifest without them.
local function phoneDimSection()
  local section = {
    panel = visualRef("assets/generated/pokegear/phone-panel.g4im"),
    foregroundDim = {},
    foregroundDimChoice = {},
    dimShellForeground = {},
    listPaletteDim = {},
  }
  for skin = 0, 5 do
    local suffix = "-skin-" .. skin .. ".g4im"
    section.foregroundDim[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim" .. suffix)
    section.foregroundDimChoice[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim-choice" .. suffix)
    section.dimShellForeground[skin] = visualRef("assets/generated/pokegear/phone-dim-shell-foreground" .. suffix)
    local palette = {}
    for index = 1, 16 do
      palette[index] = { r = index, g = index, b = index }
    end
    section.listPaletteDim[skin] = palette
  end
  local dimSprites = {}
  for sequence = 1, 9 do
    dimSprites[sequence] = {
      frames = {
        {
          image = "assets/generated/pokegear/phone-sprite-dim-phone-" .. sequence .. "-1.g4im",
          width = 16,
          height = 16,
          anchorX = -8,
          anchorY = -8,
          duration = 1,
        },
      },
      playMode = "forward",
      loopStartFrameIdx = 0,
    }
  end
  section.spritesDim = { phone = dimSprites }
  return section
end

local function customManifest()
  return {
    schema = "g4-pokegear-assets-v9",
    skins = { 0, 1, 2, 3, 4, 5 },
    shell = { foreground = visualRef("assets/generated/pokegear/shell-foreground-skin-0.g4im") },
    configure = {
      foreground = { [0] = visualRef("assets/generated/pokegear/configure-foreground-skin-0.g4im") },
      patch = { [0] = visualRef("assets/generated/pokegear/configure-patch-skin-0.g4im") },
      sprites = {
        configure = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
    },
    phone = phoneDimSection(),
    map = {
      foreground = { [0] = visualRef("assets/generated/pokegear/map-foreground-skin-0.g4im") },
      world = { [0] = visualRef("assets/generated/pokegear/map-world-skin-0.g4im") },
      markingPanel = { [0] = visualRef("assets/generated/pokegear/map-marking-panel-skin-0.g4im") },
      markingBackdrop = { [0] = visualRef("assets/generated/pokegear/map-marking-backdrop-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/map-upper-skin-0.g4im") },
      previews = { [0] = visualRef("assets/generated/pokegear/map-previews-skin-0.g4im") },
      sprites = {
        markers = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/map-sprite-markers-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
      textPalette = { [0] = { { r = 0, g = 0, b = 0 } } },
      wordPalette = { { r = 0, g = 0, b = 0 } },
    },
    fly = {
      world = { [0] = visualRef("assets/generated/pokegear/fly-world-skin-0.g4im") },
      foreground = { [0] = visualRef("assets/generated/pokegear/fly-foreground-skin-0.g4im") },
      top = { [0] = visualRef("assets/generated/pokegear/fly-top-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/fly-upper-skin-0.g4im") },
      previews = { [0] = visualRef("assets/generated/pokegear/fly-previews-skin-0.g4im") },
      menuTiles = { [0] = visualRef("assets/generated/pokegear/fly-menu-tiles-skin-0.g4im") },
      menuPalette = { { r = 0, g = 0, b = 0 } },
      textPalette = { [0] = { { r = 0, g = 0, b = 0 } } },
    },
    radio = {
      main = { [0] = visualRef("assets/generated/pokegear/radio-main-skin-0.g4im") },
      second = { [0] = visualRef("assets/generated/pokegear/radio-second-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/radio-upper-skin-0.g4im") },
      sprites = {
        radio = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/radio-sprite-radio-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
      textPalette = radioTextPalette(),
    },
    catalog = {
      contacts = {
        { key = "custom.elm", sortWeight = 10 },
        { key = "custom.mom", sortWeight = 20 },
      },
      contactOrder = { "custom.elm", "custom.mom" },
      callDefinitions = {},
      callTriggers = {},
      rematches = { [7] = { 7, 7, 8, 9, 10, 0 } },
      gifts = {},
      momPurchases = {},
      locations = {},
      flypoints = {},
      reception = {},
      shows = {
        { key = "custom.morning-show", title = "Custom Morning" },
      },
      radioEffects = {},
      radioAudio = {},
      outbreakMaps = {},
      outbreakOrder = {},
      talkMaps = {},
      regionMap = PokegearRegionMapFixture.build(),
    },
    text = {},
    sequences = {},
  }
end

function T.valid_custom_records_validate_without_source_identities()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record, err = PokegearAssetSchema.validate(customManifest())
  Assert.notNil(record, "valid custom records must validate: " .. tostring(err and err.message or err))
  Assert.equal(record.schema, "g4-pokegear-assets-v9", "validation preserves the schema identity")
end

function T.phone_dim_roles_are_required()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  for _, role in ipairs({ "foregroundDim", "foregroundDimChoice", "dimShellForeground", "listPaletteDim", "spritesDim" }) do
    local manifest = customManifest()
    manifest.phone[role] = nil
    Assert.isNil(PokegearAssetSchema.validate(manifest), "a manifest without phone." .. role .. " must not validate")
  end
  local manifest = customManifest()
  manifest.phone.listPaletteDim[0] = nil
  Assert.isNil(PokegearAssetSchema.validate(manifest), "a manifest missing a dim skin must not validate")
end

function T.runtime_draw_roles_are_required_per_section()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local required = {
    map = {
      "foreground",
      "world",
      "markingPanel",
      "markingBackdrop",
      "upper",
      "previews",
      "sprites",
      "textPalette",
      "wordPalette",
    },
    fly = { "world", "foreground", "top", "upper", "previews", "menuTiles", "menuPalette", "textPalette" },
    configure = { "foreground", "patch", "sprites" },
    radio = { "main", "second", "upper", "sprites", "textPalette" },
  }
  for section, roles in pairs(required) do
    for _, role in ipairs(roles) do
      local manifest = customManifest()
      manifest[section][role] = nil
      Assert.isNil(
        PokegearAssetSchema.validate(manifest),
        "a manifest without " .. section .. "." .. role .. " must not validate"
      )
    end
  end
end

function T.region_map_is_required_and_strict()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local function rejects(mutate, message)
    local manifest = customManifest()
    mutate(manifest.catalog.regionMap, manifest.catalog)
    local record, err = PokegearAssetSchema.validate(manifest)
    Assert.isNil(record, message)
    Assert.equal(err.code, PokegearAssetSchema.ERROR.SHAPE_INVALID, message)
  end
  rejects(function(_, catalog)
    catalog.regionMap = nil
  end, "a missing regionMap must not validate")
  rejects(function(regionMap)
    regionMap.locations = {}
  end, "an empty location list must not validate")
  rejects(function(regionMap)
    regionMap.flypoints[1].overlay.destX = 16
  end, "a bitfield-sized overlay value above 15 must not validate")
  rejects(function(regionMap)
    regionMap.locations[1].x = 1.5
  end, "a fractional coordinate must not validate")
  rejects(function(regionMap)
    regionMap.locations[1].extra = 1
  end, "an unexpected location key must not validate")
  rejects(function(regionMap)
    regionMap.flypoints[1].overlay.srcX = nil
  end, "a missing overlay key must not validate")
end

function T.rematch_sets_stay_ordered_six_entry_rows()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local function rejects(mutate, message)
    local manifest = customManifest()
    mutate(manifest.catalog.rematches)
    local record, err = PokegearAssetSchema.validate(manifest)
    Assert.isNil(record, message)
    Assert.equal(err.code, PokegearAssetSchema.ERROR.SHAPE_INVALID, message)
  end
  local empty = customManifest()
  empty.catalog.rematches = {}
  Assert.notNil(PokegearAssetSchema.validate(empty), "a source-neutral custom catalog may carry no rematch sets")
  rejects(function(rematches)
    rematches[7] = { 7, 7, 8, 9, 10 }
  end, "a five-entry rematch row must not validate")
  rejects(function(rematches)
    rematches[7][1] = 8
  end, "a rematch row must open with its own base trainer")
  rejects(function(rematches)
    rematches[7][3] = 0x10000
  end, "a rematch entry outside the native trainer domain must not validate")
  rejects(function(rematches)
    rematches[0] = { 0, 0, 1, 0, 0, 0 }
  end, "a rematch set keyed by the none sentinel must not validate")
end

function T.duplicate_contact_keys_fail_naming_the_offender()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = customManifest()
  manifest.catalog.contacts[2].key = "custom.elm"
  local record, err = PokegearAssetSchema.validate(manifest)
  Assert.isNil(record, "duplicate contact keys must not validate")
  Assert.notNil(err, "duplicate contact keys must carry an error")
  Assert.notNil(
    tostring(err.message or err):find("custom.elm", 1, true),
    "the duplicate failure must name the offending key"
  )
end

function T.dangling_order_references_fail_naming_the_missing_key()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = customManifest()
  manifest.catalog.contactOrder = { "custom.elm", "custom.ghost" }
  local record, err = PokegearAssetSchema.validate(manifest)
  Assert.isNil(record, "a dangling order reference must not validate")
  Assert.notNil(err, "a dangling order reference must carry an error")
  Assert.notNil(
    tostring(err.message or err):find("custom.ghost", 1, true),
    "the dangling failure must name the missing reference"
  )
end

function T.duplicate_show_keys_fail_precisely()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = customManifest()
  manifest.catalog.shows[2] = { key = "custom.morning-show", title = "Copy" }
  local record, err = PokegearAssetSchema.validate(manifest)
  Assert.isNil(record, "duplicate show keys must not validate")
  Assert.notNil(
    tostring((err or {}).message or err):find("custom.morning-show", 1, true),
    "the duplicate show failure must name the offending key"
  )
end

function T.malformed_visuals_are_rejected()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = customManifest()
  manifest.shell.foreground.width = 0
  local record, err = PokegearAssetSchema.validate(manifest)
  Assert.isNil(record, "a zero-width visual must not validate")
  Assert.notNil(err, "a zero-width visual must carry an error")

  local escaped = customManifest()
  escaped.shell.foreground.image = "assets/generated/pokegear/../outside.g4im"
  local escapedRecord, escapedErr = PokegearAssetSchema.validate(escaped)
  Assert.isNil(escapedRecord, "an escaping asset path must not validate")
  Assert.notNil(escapedErr, "an escaping asset path must carry an error")

  local foreign = customManifest()
  foreign.shell.foreground.image = "assets/generated/pc/storage-box-pane.g4im"
  local foreignRecord = PokegearAssetSchema.validate(foreign)
  Assert.isNil(foreignRecord, "a visual outside the pokegear family must not validate")
end

function T.animations_keep_loop_behavior_as_play_mode_plus_loop_start()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = customManifest()
  manifest.sequences = {
    cursor = {
      frames = {
        {
          image = "assets/generated/pokegear/cursor-0.g4im",
          width = 16,
          height = 16,
          anchorX = 0,
          anchorY = 0,
          duration = 8,
        },
        {
          image = "assets/generated/pokegear/cursor-1.g4im",
          width = 16,
          height = 16,
          anchorX = 1,
          anchorY = 0,
          duration = 8,
        },
      },
      playMode = "forward_loop",
      loopStart = 0,
    },
  }
  local record, err = PokegearAssetSchema.validate(manifest)
  Assert.notNil(record, "a well-formed animation must validate: " .. tostring(err and err.message or err))

  local booleanLoop = customManifest()
  booleanLoop.sequences = {
    cursor = {
      frames = {
        {
          image = "assets/generated/pokegear/cursor-0.g4im",
          width = 16,
          height = 16,
          anchorX = 0,
          anchorY = 0,
          duration = 8,
        },
      },
      playMode = "forward_loop",
      loopStart = 0,
      loop = true,
    },
  }
  Assert.isNil(PokegearAssetSchema.validate(booleanLoop), "loop behavior reduced to a boolean must not validate")

  local frameRate = customManifest()
  frameRate.sequences = {
    cursor = {
      frames = {
        {
          image = "assets/generated/pokegear/cursor-0.g4im",
          width = 16,
          height = 16,
          anchorX = 0,
          anchorY = 0,
          duration = 8,
        },
      },
      playMode = "forward",
      loopStart = 0,
      fps = 30,
    },
  }
  Assert.isNil(PokegearAssetSchema.validate(frameRate), "a frame rate shorthand must not validate")

  local zeroDuration = customManifest()
  zeroDuration.sequences = {
    cursor = {
      frames = {
        {
          image = "assets/generated/pokegear/cursor-0.g4im",
          width = 16,
          height = 16,
          anchorX = 0,
          anchorY = 0,
          duration = 0,
        },
      },
      playMode = "forward",
      loopStart = 0,
    },
  }
  Assert.isNil(PokegearAssetSchema.validate(zeroDuration), "a zero frame duration must not validate")
end

function T.closed_manifest_rejects_unknown_sections_and_bad_schemas()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local extra = customManifest()
  extra.wordEntry = {}
  Assert.isNil(PokegearAssetSchema.validate(extra), "an unknown top-level section must not validate")

  local wrongSchema = customManifest()
  wrongSchema.schema = "g4-pokegear-assets-v0"
  Assert.isNil(PokegearAssetSchema.validate(wrongSchema), "a stale schema identity must not validate")

  local missing = customManifest()
  missing.radio = nil
  Assert.isNil(PokegearAssetSchema.validate(missing), "a missing required section must not validate")
end

function T.contact_keys_require_a_namespace()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = customManifest()
  manifest.catalog.contacts[1].key = "elm"
  local record, err = PokegearAssetSchema.validate(manifest)
  Assert.isNil(record, "an unnamespaced contact key must not validate")
  Assert.notNil(err, "an unnamespaced contact key must carry an error")
end

function T.radio_audio_binding_is_required_and_strict()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local valid = customManifest()
  valid.catalog.radioAudio = {
    ["radio.music.march"] = "SEQ_CUSTOM_MARCH",
    ["radio.music.lullaby"] = "SEQ_CUSTOM_LULLABY",
  }
  Assert.notNil(PokegearAssetSchema.validate(valid), "a typed radio audio role binding must validate")

  local missing = customManifest()
  missing.catalog.radioAudio = nil
  Assert.isNil(PokegearAssetSchema.validate(missing), "a catalog without its radio audio binding must not validate")

  local notTable = customManifest()
  notTable.catalog.radioAudio = "SEQ_CUSTOM_MARCH"
  Assert.isNil(PokegearAssetSchema.validate(notTable), "a non-record radio audio binding must not validate")

  local emptyRole = customManifest()
  emptyRole.catalog.radioAudio = { [""] = "SEQ_CUSTOM_MARCH" }
  Assert.isNil(PokegearAssetSchema.validate(emptyRole), "a radio audio role must be a nonempty string")

  local emptyRef = customManifest()
  emptyRef.catalog.radioAudio = { ["radio.music.march"] = "" }
  Assert.isNil(PokegearAssetSchema.validate(emptyRef), "a radio audio reference must be a nonempty string")

  local numericRef = customManifest()
  numericRef.catalog.radioAudio = { ["radio.music.march"] = 42 }
  Assert.isNil(PokegearAssetSchema.validate(numericRef), "a radio audio reference must stay a canonical symbol string")
end

function T.outbreak_maps_are_required_sorted_unique_and_nonsentinel()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local empty = customManifest()
  Assert.notNil(PokegearAssetSchema.validate(empty), "a source-neutral catalog may carry no outbreak maps")

  local valid = customManifest()
  valid.catalog.outbreakMaps = {
    { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10 },
    { mapId = 38, mapSymbol = "MAP_ROUTE_34", memberId = 21, sectionEntry = 40 },
  }
  Assert.notNil(PokegearAssetSchema.validate(valid), "sorted unique outbreak maps must validate")

  local missing = customManifest()
  missing.catalog.outbreakMaps = nil
  Assert.isNil(PokegearAssetSchema.validate(missing), "catalog.outbreakMaps is required")

  local unsorted = customManifest()
  unsorted.catalog.outbreakMaps = {
    { mapId = 38, mapSymbol = "MAP_ROUTE_34", memberId = 21, sectionEntry = 40 },
    { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10 },
  }
  Assert.isNil(PokegearAssetSchema.validate(unsorted), "outbreak maps must be sorted by map id")

  local duplicate = customManifest()
  duplicate.catalog.outbreakMaps = {
    { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10 },
    { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10 },
  }
  Assert.isNil(PokegearAssetSchema.validate(duplicate), "outbreak map ids must be unique")

  local sentinel = customManifest()
  sentinel.catalog.outbreakMaps = {
    { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 255, sectionEntry = 10 },
  }
  Assert.isNil(PokegearAssetSchema.validate(sentinel), "the no-encounter sentinel is never an outbreak map")

  local badKey = customManifest()
  badKey.catalog.outbreakMaps = {
    { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10, method = "land" },
  }
  Assert.isNil(PokegearAssetSchema.validate(badKey), "outbreak map records carry only their factual fields")

  local sparse = customManifest()
  sparse.catalog.outbreakMaps = {
    [2] = { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10 },
  }
  Assert.isNil(PokegearAssetSchema.validate(sparse), "outbreak maps must be a dense list")
end

function T.outbreak_order_is_required_dense_unique_and_bound_to_maps()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local function withOrder(order)
    local manifest = customManifest()
    manifest.catalog.outbreakMaps = {
      { mapId = 9, mapSymbol = "MAP_ROUTE_1", memberId = 111, sectionEntry = 10 },
      { mapId = 38, mapSymbol = "MAP_ROUTE_34", memberId = 21, sectionEntry = 40 },
    }
    manifest.catalog.outbreakOrder = order
    return manifest
  end

  local valid = withOrder({
    { mapId = 38, method = "fish" },
    { mapId = 9, method = "land" },
  })
  Assert.notNil(
    PokegearAssetSchema.validate(valid),
    "source-ordered outbreak records referencing existing maps must validate"
  )

  local missing = customManifest()
  missing.catalog.outbreakOrder = nil
  Assert.isNil(PokegearAssetSchema.validate(missing), "catalog.outbreakOrder is required")

  Assert.isNil(
    PokegearAssetSchema.validate(withOrder({ [2] = { mapId = 9, method = "land" } })),
    "outbreak order must be a dense list"
  )
  Assert.isNil(
    PokegearAssetSchema.validate(withOrder({ { mapId = 9, method = "land", mapSymbol = "MAP_ROUTE_1" } })),
    "outbreak order records carry only mapId and method"
  )
  Assert.isNil(
    PokegearAssetSchema.validate(withOrder({ { mapId = 9, method = "unknown" } })),
    "outbreak order methods stay in the supplied source categories"
  )
  Assert.isNil(
    PokegearAssetSchema.validate(withOrder({ { mapId = 9, method = "land" }, { mapId = 9, method = "surf" } })),
    "outbreak order map ids are unique"
  )
  Assert.isNil(
    PokegearAssetSchema.validate(withOrder({ { mapId = 77, method = "land" } })),
    "outbreak order entries must reference catalog.outbreakMaps"
  )
  Assert.isNil(
    PokegearAssetSchema.validate(withOrder({ { mapId = 9, method = 0 } })),
    "outbreak order methods must be semantic categories"
  )
end

return { tests = T }
