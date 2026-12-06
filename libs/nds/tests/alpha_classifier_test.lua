-- AlphaClassifier: material ordering classes follow the DS fragment alpha
-- contract (polygon alpha plus texture alpha usage) and polygon mode.
--
-- A3I5/A5I3 textures always ride the hardware translucent list, even at
-- full polygon alpha; every other format follows the final-alpha usage.

local Assert = require("tests.support.Assert")
local AlphaClassifier = require("libs.nds.src.gx.AlphaClassifier")

local T = {}

local function au(hasZero, hasPartial, hasOpaque)
  return { hasZero = hasZero, hasPartial = hasPartial, hasOpaque = hasOpaque }
end

-- Baseline wireframe and translucent edges
function T.alpha_0_is_wireframe()
  Assert.equal(AlphaClassifier.classify(0, "modulation", 3, au(false, false, true)), "wireframe")
end

function T.alpha_1_is_translucent()
  Assert.equal(AlphaClassifier.classify(1, "modulation", 3, au(false, false, true)), "translucent")
end

function T.alpha_30_is_translucent()
  Assert.equal(AlphaClassifier.classify(30, "modulation", 3, au(false, false, true)), "translucent")
end

-- Alpha 31, modulation, texture without mixed fragments
function T.alpha_31_modulation_opaque_texture_is_opaque()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 3, au(false, false, true)), "opaque")
end

function T.alpha_31_modulation_binary_zero_is_cutout()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 7, au(true, false, true)), "cutout")
end

function T.alpha_31_modulation_partial_only_is_translucent()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 3, au(false, true, false)), "translucent")
end

function T.alpha_31_modulation_zero_and_partial_is_translucent()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 3, au(true, true, false)), "translucent")
end

-- Alpha 31, modulation, mixed alpha fragments -> MIXED
function T.alpha_31_modulation_partial_and_opaque_is_mixed()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 3, au(false, true, true)), "mixed")
end

function T.alpha_31_modulation_all_three_alphas_is_mixed()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 3, au(true, true, true)), "mixed")
end

-- A3I5/A5I3 always ride the hardware translucent list, regardless of the
-- texture's alpha distribution (melonDS GPU3D puts the whole polygon on
-- the translucent list for formats 1 and 6).
function T.a3i5_a5i3_ride_the_translucent_list_regardless_of_usage()
  for _, format in ipairs({ 1, 6 }) do
    for _, usage in ipairs({
      au(false, true, true),
      au(false, false, true),
    }) do
      Assert.equal(
        AlphaClassifier.classify(31, "modulation", format, usage),
        "translucent",
        "format " .. format .. " rides translucent at full alpha"
      )
    end
  end
end

-- DECAL tests protect the important final-alpha nuance.
--
-- DECAL polygon alpha 31 is always OPAQUE regardless of texture alpha
-- (final alpha is polygon alpha, not texture alpha).
function T.alpha_31_decal_with_zero_partial_opaque_is_opaque()
  Assert.equal(AlphaClassifier.classify(31, "decal", 3, au(true, true, true)), "opaque")
end

function T.alpha_31_decal_with_a3i5_is_translucent()
  Assert.equal(AlphaClassifier.classify(31, "decal", 1, au(true, true, true)), "translucent")
end

function T.alpha_31_decal_with_a5i3_is_translucent()
  Assert.equal(AlphaClassifier.classify(31, "decal", 6, au(true, true, true)), "translucent")
end

-- DECAL with polygon alpha below 31 is translucent (final alpha is polygon alpha)
function T.alpha_20_decal_is_translucent()
  Assert.equal(AlphaClassifier.classify(20, "decal", 1, au(true, true, true)), "translucent")
end

-- Untextured polygon alpha 31 is opaque
function T.alpha_31_untextured_is_opaque()
  Assert.equal(AlphaClassifier.classify(31, "modulation", 0, nil), "opaque")
end

return { tests = T }
