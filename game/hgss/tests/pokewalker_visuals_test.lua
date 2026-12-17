-- Companion LCD walk frames from an effective appearance: an authored
-- override wins when valid, a retail walker visual serves only the
-- original appearance, and any other effective icon converts to a shared
-- monochrome palette across all frames. Every frame is a 32x24 LCD index
-- raster keeping its source timing; conversion is deterministic, keeps
-- dark outlines darkest, leaves transparency blank, and never mutates
-- the source frames. Synthetic CPU frames stand in for decoded icon
-- data; no ROM assets are involved.

local Assert = require("tests.support.Assert")
local PokewalkerVisuals = require("game.hgss.src.pokewalker.PokewalkerVisuals")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

local T = {}

local LCD_WIDTH, LCD_HEIGHT = 32, 24

-- One RGBA color keyed by a single character in a row string.
local function color(r, g, b, a)
  return { r = r, g = g, b = b, a = a }
end

local COLORS = {
  ["."] = color(200, 100, 50, 0),
  O = color(0, 0, 0, 255),
  D = color(70, 70, 70, 255),
  A = color(255, 0, 0, 255),
  B = color(0, 148, 0, 255),
  L = color(240, 240, 240, 255),
  S = color(255, 0, 0, 128),
}

---@param rows string[] one character per pixel
---@return string rgba bytes row-major
local function pixelsFromRows(rows)
  local bytes = {}
  for _, row in ipairs(rows) do
    for index = 1, #row do
      local c = assert(COLORS[row:sub(index, index)], "fixture row names a known color: " .. row)
      bytes[#bytes + 1] = string.char(c.r, c.g, c.b, c.a)
    end
  end
  return table.concat(bytes)
end

local function cpuFrame(rows, durationTicks)
  return { width = #rows[1], height = #rows, pixels = pixelsFromRows(rows), durationTicks = durationTicks }
end

local function flatFrame(fill, width, height, durationTicks)
  return {
    width = width,
    height = height,
    pixels = string.rep(string.char(fill.r, fill.g, fill.b, fill.a), width * height),
    durationTicks = durationTicks,
  }
end

-- The two-frame 8x4 effective icon: a dark outline against
-- transparency, a dark body, two near-tied-luminance colors (red and
-- green), a light area, and one semi-transparent pixel. Frame two swaps
-- the tied colors so a per-frame palette would visibly flicker.
local function syntheticIcon()
  return {
    frames = {
      cpuFrame({
        "........",
        "OOOOOOOO",
        "ODDABLLO",
        "OSDABLLO",
      }, 3),
      cpuFrame({
        "........",
        "OOOOOOOO",
        "ODDBALLO",
        "ODDABLLO",
      }, 5),
    },
  }
end

local function appearanceOf(fields)
  local appearance = { identity = "TESTMON/f0", fingerprint = "synthetic", originalAppearance = false }
  for key, value in pairs(fields) do
    appearance[key] = value
  end
  return appearance
end

-- The LCD index drawn for an 8x4 source pixel (the frame scales 4x6).
local function shadeAt(frame, x, y)
  return string.byte(frame.pixels, y * 6 * LCD_WIDTH + x * 4 + 1)
end

local function flatLcd(index)
  return string.rep(string.char(index), LCD_WIDTH * LCD_HEIGHT)
end

function T.converted_icon_keeps_shade_order_timing_and_one_palette()
  local icon = syntheticIcon()
  local frames = assert(PokewalkerVisuals.lcdFramesFrom(nil, appearanceOf({ icon = icon })))
  Assert.equal(#frames, 2, "both icon frames survive conversion")
  for index, frame in ipairs(frames) do
    Assert.equal(frame.width, LCD_WIDTH, "a walk frame is 32 LCD pixels wide")
    Assert.equal(frame.height, LCD_HEIGHT, "a walk frame is 24 LCD pixels tall")
    Assert.equal(#frame.pixels, LCD_WIDTH * LCD_HEIGHT, "a walk frame carries every LCD pixel")
    Assert.equal(frame.durationTicks, icon.frames[index].durationTicks, "conversion preserves frame timing")
    for byte = 1, #frame.pixels do
      Assert.isTrue(string.byte(frame.pixels, byte) <= 3, "walk frames stay in the LCD range")
    end
  end
  local first = frames[1]
  Assert.equal(shadeAt(first, 0, 0), 0, "transparent pixels stay blank")
  local outline, dark, tied, light =
    shadeAt(first, 0, 1), shadeAt(first, 1, 2), shadeAt(first, 3, 2), shadeAt(first, 5, 2)
  Assert.isTrue(outline >= dark and dark >= tied and tied >= light, "shade order follows source luminance")
  Assert.isTrue(outline > light, "the outline stays darker than the light area")
  Assert.equal(shadeAt(frames[1], 3, 2), shadeAt(frames[2], 4, 2), "the red tied color keeps one shade across frames")
  Assert.equal(shadeAt(frames[1], 4, 2), shadeAt(frames[2], 3, 2), "the green tied color keeps one shade across frames")
  local again = assert(PokewalkerVisuals.lcdFramesFrom(nil, appearanceOf({ icon = syntheticIcon() })))
  Assert.equal(again[1].pixels, frames[1].pixels, "frame one converts deterministically")
  Assert.equal(again[2].pixels, frames[2].pixels, "frame two converts deterministically")
end

function T.changed_appearance_content_reconverts_and_the_source_is_not_mutated()
  local icon = syntheticIcon()
  local sourcePixels = { icon.frames[1].pixels, icon.frames[2].pixels }
  local first = assert(PokewalkerVisuals.lcdFramesFrom(nil, appearanceOf({ icon = icon })))
  Assert.equal(icon.frames[1].pixels, sourcePixels[1], "conversion does not mutate source frame one")
  Assert.equal(icon.frames[2].pixels, sourcePixels[2], "conversion does not mutate source frame two")
  local traded = cpuFrame({
    "........",
    "OOOOOOOO",
    "OLLBADDO",
    "OLLBADDO",
  }, 3)
  local second = assert(PokewalkerVisuals.lcdFramesFrom(nil, appearanceOf({ icon = { frames = { traded } } })))
  Assert.isTrue(second[1].pixels ~= first[1].pixels, "changed content converts anew")
  Assert.isTrue(shadeAt(second[1], 1, 2) < shadeAt(second[1], 5, 2), "the traded light area now draws lighter")
end

function T.valid_authored_override_wins_over_retail_and_icon()
  local frames = assert(PokewalkerVisuals.lcdFramesFrom(
    nil,
    appearanceOf({
      originalAppearance = true,
      override = { frames = { flatFrame(color(255, 255, 255, 255), 4, 2, 7) } },
      retail = { frames = { flatFrame(color(36, 36, 36, 255), 8, 4, 3) } },
      icon = syntheticIcon(),
    })
  ))
  Assert.equal(frames[1].pixels, flatLcd(0), "the override frame draws as given")
  Assert.equal(frames[1].durationTicks, 7, "the override keeps its own timing")
end

function T.malformed_override_falls_back_to_the_compatible_retail()
  local frames = assert(PokewalkerVisuals.lcdFramesFrom(
    nil,
    appearanceOf({
      originalAppearance = true,
      override = { frames = { { width = 2, height = 2, pixels = "x", durationTicks = 1 } } },
      retail = { frames = { flatFrame(color(36, 36, 36, 255), 8, 4, 3) } },
      icon = syntheticIcon(),
    })
  ))
  Assert.equal(frames[1].pixels, flatLcd(3), "the compatible retail visual serves after the bad override")
end

function T.compatible_retail_wins_and_incompatible_retail_is_never_substituted()
  local retail = { frames = { flatFrame(color(36, 36, 36, 255), 8, 4, 3) } }
  local original = assert(
    PokewalkerVisuals.lcdFramesFrom(
      nil,
      appearanceOf({ originalAppearance = true, retail = retail, icon = syntheticIcon() })
    )
  )
  Assert.equal(original[1].pixels, flatLcd(3), "the original appearance uses its retail walker visual")
  local replaced = assert(
    PokewalkerVisuals.lcdFramesFrom(
      nil,
      appearanceOf({ originalAppearance = false, retail = retail, icon = syntheticIcon() })
    )
  )
  Assert.isTrue(replaced[1].pixels ~= flatLcd(3), "a replaced appearance converts instead of borrowing retail art")
end

function T.path_backed_frames_decode_through_the_generated_view()
  local path = "assets/generated/pokewalker/retail.g4im"
  local cacheFs = {}
  function cacheFs:read(requested)
    if requested ~= path then
      return nil
    end
    return RasterImageFormat.encode(2, 2, string.rep(string.char(36, 36, 36, 255), 4))
  end
  local retail = { frames = { { image = path, width = 2, height = 2, durationTicks = 4 } } }
  local frames =
    assert(PokewalkerVisuals.lcdFramesFrom(cacheFs, appearanceOf({ originalAppearance = true, retail = retail })))
  Assert.equal(frames[1].pixels, flatLcd(3), "the retail image decodes into the walk frame")
  Assert.equal(frames[1].durationTicks, 4, "a decoded frame keeps its declared timing")
  local unreadable =
    { frames = { { image = "assets/generated/pokewalker/absent.g4im", width = 2, height = 2, durationTicks = 4 } } }
  local converted = assert(
    PokewalkerVisuals.lcdFramesFrom(
      cacheFs,
      appearanceOf({ originalAppearance = true, retail = unreadable, icon = syntheticIcon() })
    )
  )
  Assert.equal(#converted, 2, "an unreadable retail image falls through to the converted icon")
end

function T.single_color_and_fully_transparent_icons_convert_deterministically()
  local single = assert(PokewalkerVisuals.lcdFramesFrom(
    nil,
    appearanceOf({
      icon = { frames = { flatFrame(color(120, 30, 200, 255), 3, 2, 4), flatFrame(color(120, 30, 200, 255), 3, 2, 4) } },
    })
  ))
  local shade = string.byte(single[1].pixels, 1)
  Assert.equal(single[1].pixels, flatLcd(shade), "one source color invents no second shade")
  Assert.equal(single[2].pixels, single[1].pixels, "both frames share the single shade")
  local transparent = assert(
    PokewalkerVisuals.lcdFramesFrom(
      nil,
      appearanceOf({ icon = { frames = { flatFrame(color(9, 9, 9, 0), 3, 2, 4) } } })
    )
  )
  Assert.equal(transparent[1].pixels, flatLcd(0), "a fully transparent frame stays blank")
end

function T.missing_appearance_everywhere_draws_no_walk_frames()
  Assert.isNil(
    PokewalkerVisuals.lcdFramesFrom(nil, appearanceOf({ originalAppearance = true })),
    "no usable art yields no walk frames"
  )
end

return { tests = T }
