-- Explicit fractional fitting for fixed panes: the assigned host
-- rectangle decides one uniform noncropping magnification, the physical
-- magnification is the host scale times the framebuffer ratio, and the
-- same record drives both painting and pointer inversion. Tall phone
-- widths are fully spent when height allows, tiny hosts keep an uncropped
-- emergency body below 1x, nested children inherit the fractional policy
-- without snapping, and legacy integer validation stays strict.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local PixelScale = require("libs.ui.src.PixelScale")

local T = { tests = {} }

function T.tests.narrow_phone_fit_spends_the_full_width_with_no_crop()
  local bounds = { x = 0, y = 0, width = 360, height = 800 }
  local placement = LayoutGeometry.centeredFit(bounds, 256, 192, { pixelRatio = 2 })
  Assert.near(placement.scale, 360 / 256, 1e-9, "a width-limited phone fits at the exact host ratio")
  Assert.deepEqual(
    placement.frame,
    { x = 0, y = (800 - 192 * (360 / 256)) / 2, width = 360, height = 192 * (360 / 256) },
    "the frame spans the full assigned width, centered vertically"
  )
  Assert.equal(placement.pixelMode, "fit", "the explicit fit marker travels with the record")
  Assert.equal(placement.pixelRatio, 2, "the framebuffer ratio travels with the record")
  Assert.near(placement.pixelScale, 2.8125, 1e-9, "a 720-physical-pixel width magnifies 2.8125x")
  Assert.near(placement.scale * placement.pixelRatio, placement.pixelScale, 1e-9, "host scale times ratio is physical")
  Assert.equal(placement.logicalWidth, 256, "the logical surface stays canonical")
  Assert.equal(placement.logicalHeight, 192, "the logical surface stays canonical")
  Assert.deepEqual(placement.clipRect, placement.frame, "the explicit fit never crops: the clip is the whole frame")
  Assert.deepEqual(
    placement.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "every source pixel stays visible"
  )
  Assert.isTrue(
    placement.crop == nil
      or (
        placement.crop.left == 0
        and placement.crop.right == 0
        and placement.crop.top == 0
        and placement.crop.bottom == 0
      ),
    "no authored pixel hides behind a crop margin"
  )
end

function T.tests.fit_with_insets_ratio_and_anchor_places_the_exact_physical_frame()
  local bounds = { x = 0, y = 20, width = 360, height = 760 }
  local placement = LayoutGeometry.centeredFit(bounds, 256, 192, { pixelRatio = 3, verticalAnchor = "bottom" })
  Assert.near(placement.scale, 360 / 256, 1e-9, "the width still limits the tall host")
  Assert.near(placement.pixelScale, 4.21875, 1e-9, "a 1080-physical-pixel width magnifies 4.21875x, never 4x")
  Assert.near(placement.frame.x, 0, 1e-9, "the frame stays horizontally centered")
  Assert.near(placement.frame.y, 20 + 760 - 192 * (360 / 256), 1e-9, "the bottom anchor sits on the usable edge")
  Assert.near(placement.frame.width, 360, 1e-9, "the anchored frame keeps the exact width")
  local mapped = LayoutGeometry.logicalRectToHost(placement, { x = 0, y = 0, width = 256, height = 192 })
  Assert.near(mapped.width, 360, 1e-9, "the full logical surface maps to the assigned width")
  local logicalX, logicalY = LayoutGeometry.hostToLogical(placement, 180, placement.frame.y + 10)
  Assert.notNil(logicalX, "an interior point inverts through the anchored placement")
  Assert.notNil(logicalY, "an interior point inverts through the anchored placement")
  Assert.near(logicalX, 128, 1e-6, "the anchored inversion centers horizontally")
  Assert.isNil(
    LayoutGeometry.hostToLogical(placement, 180, 20 + 760),
    "the half-open far edge stays outside the anchored frame"
  )
end

function T.tests.emergency_fit_below_one_x_keeps_an_uncropped_body()
  local placement = LayoutGeometry.centeredFit(
    { x = 0, y = 0, width = 200, height = 150 },
    256,
    192,
    { pixelRatio = 1 }
  )
  Assert.near(placement.scale, 200 / 256, 1e-9, "a tiny host fits the whole body below 1x")
  Assert.isTrue(placement.scale < 1, "the emergency lane is genuinely fractional")
  Assert.equal(placement.pixelMode, "fit", "the emergency body carries the explicit marker")
  Assert.near(placement.pixelScale, 200 / 256, 1e-9, "the physical scale follows the host scale at ratio 1")
  Assert.deepEqual(
    placement.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "the emergency body hides nothing instead of going blank"
  )
  local child = assert(
    LayoutGeometry.subPlacement(placement, { x = 10, y = 20, width = 30, height = 40 }),
    "a subregion of the emergency body resolves"
  )
  Assert.equal(child.pixelMode, "fit", "nested children inherit the explicit marker")
  Assert.near(child.scale, placement.scale, 1e-12, "nested children never reselect the scale")
  Assert.near(child.pixelScale, placement.pixelScale, 1e-12, "nested children inherit the physical scale")
  Assert.near(child.origin.x, placement.origin.x + 10 * placement.scale, 1e-9, "fractional child origins stay exact")
  Assert.isTrue(
    LayoutGeometry.contains(placement.frame, child.frame),
    "the fractional child stays inside the fractional root"
  )
end

function T.tests.inconsistent_fit_metadata_is_rejected_while_the_strict_lane_holds()
  Assert.throws(function()
    LayoutGeometry.validatePlacement({
      frame = { x = 0, y = 0, width = 360, height = 270 },
      origin = { x = 0, y = 265 },
      scale = 360 / 256,
      logicalWidth = 256,
      logicalHeight = 192,
      clipRect = { x = 0, y = 265, width = 360, height = 270 },
      visibleLogicalRect = { x = 0, y = 0, width = 256, height = 192 },
      pixelMode = "fit",
      pixelRatio = 2,
      pixelScale = 3,
    }, "placement")
  end, "a fit record whose physical scale disagrees with host scale times ratio is a programming error")
  Assert.throws(function()
    PixelScale.assertPlacement({
      frame = { x = 0, y = 0, width = 360, height = 270 },
      origin = { x = 0, y = 265 },
      scale = 360 / 256,
      pixelRatio = 2,
      pixelScale = 2.8125,
    })
  end, "the strict integer lane never admits the explicit fractional marker path")
  local legacy = { frame = { x = 0, y = 0, width = 512, height = 384 }, scale = 2 }
  Assert.isTrue(
    LayoutGeometry.validatePlacement(legacy, "placement") == legacy,
    "minimal legacy records without fit metadata keep validating"
  )
end

function T.tests.old_centered_fit_calls_keep_their_exact_results()
  local placement = LayoutGeometry.centeredFit({ x = 0, y = 0, width = 640, height = 480 }, 256, 192)
  Assert.equal(placement.scale, 2.5, "the unadorned fit keeps its exact scale")
  Assert.deepEqual(placement.frame, { x = 0, y = 0, width = 640, height = 480 })
  Assert.isNil(placement.pixelMode, "calls without fit options publish no fit marker")
  Assert.isNil(placement.pixelScale, "calls without fit options publish no physical scale")
end

return T
