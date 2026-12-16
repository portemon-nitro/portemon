-- Choose-starter source bindings: the main archive and its model and
-- animation members, the bank-190 message roles, the visible info and
-- machine backgrounds, the chooser window palette, and the normalized
-- camera, ball-layout, turntable, and timing constants, transcribed
-- from the retail choose-starter application sources named in
-- StarterChoiceAssetCompiler's header. Pure data owner: the oracle
-- compiler and the production recipe read the same values. Candidate
-- species are not listed here: the runtime starter provider owns the
-- candidate roster, and this producer never compiles candidate
-- pictures.

---@class StarterChoiceSources
local StarterChoiceSources = {}

-- Producer-only source selection. The main archive holds the four 3D models
-- (members 0-3) and their four animation resources (members 4-7).
StarterChoiceSources.MAIN_ARCHIVE = "NARC_application_choose_starter_choose_starter_main_res"
StarterChoiceSources.MODEL_MEMBERS = { tabletop = 0, turntable = 1, ball = 2, ballEffect = 3 }
StarterChoiceSources.ANIM_MEMBERS = { effect = 4, open = 5, rock = 6, turntable = 7 }
StarterChoiceSources.MESSAGE_BANK = 190
-- Semantic message roles over bank 190: the initial top prompt, one confirm
-- description and one inspect description per candidate slot, and the normal
-- and confirm bottom prompts. Producer-only indices; runtime sees prepared
-- glyph lines.
StarterChoiceSources.MESSAGE_TOP_INITIAL = 0
StarterChoiceSources.MESSAGE_CONFIRM = { 1, 2, 3 }
StarterChoiceSources.MESSAGE_INSPECT = { 4, 5, 6 }
StarterChoiceSources.MESSAGE_BOTTOM_NORMAL = 7
StarterChoiceSources.MESSAGE_BOTTOM_CONFIRM = 8

-- Normalized application state constants. The camera out/inside values are
-- the pinned retail constants: decimal-degree X angles, full vertical fields
-- of view (the source perspective fields are half-angles, doubled here per
-- the repository camera-table convention), absolute look-at targets, and
-- distances. The out pose is the resting boot pose from the source camera
-- initializer (target height 15 with the +14 Z shift); the inside pose is
-- the source zoom-in endpoint with the same fixed target height applied
-- (the source relative +12 Z shift). The ball layout is the source ring
-- model: the base model position is radius 32 at model Y 14, the three
-- slots sit 120 degrees apart around Y starting from the selected ball,
-- touch centers sit 13 above the model origins, and the selected ball arcs
-- over the source -30.76 degree endpoint around the distinct +13.453 pivot.
-- The turntable advances one 120-degree selection step at the normalized
-- source rotation rate. Timing carries only source-observable boundaries:
-- the eight-step camera path, the eight-step inspect arc, the small-wobble
-- source frame, and the two white fade boundaries.
StarterChoiceSources.CAMERA = {
  out = { angleX = -49.57, perspective = 49.61, target = { x = 0, y = 15, z = 14 }, distance = 100 },
  inside = { angleX = -30.76, perspective = 45.4, target = { x = 0, y = 15, z = 12 }, distance = 60 },
}
-- Source perspective clipping planes in the same raw Nitro coordinate domain
-- as the camera distances above.
StarterChoiceSources.CAMERA_CLIP = { near = 4, far = 256 }
StarterChoiceSources.BALL_LAYOUT = {
  radius = 32,
  modelY = 14,
  touchYOffsetY = 13,
  inspectPivotYOffsetY = 13.453,
  slotAnglesDegrees = { 0, 120, 240 },
  inspectArcDegrees = -30.76,
}
StarterChoiceSources.TURNTABLE = {
  selectionStepDegrees = 120,
  -- Retail stores the turntable speed as a Nitro binary-angle index of raw
  -- 2048 over a full turn of 65536; normalized once here to degrees per
  -- fixed update so no fixed-point unit reaches the runtime contract.
  rotationDegreesPerTick = (2048 / 65536) * 360,
}
StarterChoiceSources.TIMING = {
  cameraTicks = 8,
  ballArcTicks = 8,
  smallWobbleFrame = 80,
  infoFadeTicks = 10,
  machineFadeTicks = 16,
}

-- Visible source backgrounds: sub BG1 (base) and sub BG2 (overlay) info
-- artwork, plus main BG2 machine artwork. Members come from the pinned
-- choose_starter_app.c loadBgGraphics source selection.
StarterChoiceSources.INFO_BG_BASE = { char = 10, screen = 11, palette = 9 }
StarterChoiceSources.INFO_BG_OVERLAY = { char = 16, screen = 17, palette = 15 }
StarterChoiceSources.MACHINE_BG = { char = 13, screen = 14, palette = 12 }

-- Source info-layer blend: the overlay contributes 5/16 over the base, so an
-- ordinary alpha-over composition leaves 11/16 for the destination.
StarterChoiceSources.INFO_BLEND = { overlayNumerator = 5, overlayDenominator = 16 }

-- Chooser-owned window text palette: the retail choose-starter application
-- loads this NCLR member for both chooser engines, and its text printer
-- addresses foreground/shadow pairs inside it per COLOR field. Source basis:
-- the retail ROM (chooser window drawing and COLOR control handling).
StarterChoiceSources.CHOOSER_WINDOW_PALETTE_MEMBER = 8

-- Retail machine 3D rear-plane clear color channels from GX_RGB(31,31,16).
StarterChoiceSources.MACHINE_CLEAR = { r = 31, g = 31, b = 16 }

-- Source window/portrait geometry in 256x192 surface pixels, never
-- model-scaled: the machine prompt is the unframed bottom window, the info
-- message is the framed bottom window, and the portrait is the 80x80 sprite
-- slot on the info surface.
StarterChoiceSources.MACHINE_PROMPT = {
  box = { x = 8, y = 152, width = 232, height = 32 },
  textOrigin = { x = 8, y = 152 },
  framed = false,
}
StarterChoiceSources.INFO_MESSAGE = {
  box = { x = 16, y = 152, width = 216, height = 32 },
  textOrigin = { x = 16, y = 152 },
  framed = true,
}
StarterChoiceSources.INFO_PORTRAIT = { x = 88, y = 56, width = 80, height = 80 }

-- The production leaf names, in recipe order. The single enumeration
-- owner for the plan registries and the recipe.
function StarterChoiceSources.leafNames()
  return {
    "starter-choice.source-facts",
    "starter-choice.model-tabletop",
    "starter-choice.model-turntable",
    "starter-choice.model-ball",
    "starter-choice.model-ball-effect",
    "starter-choice.background-info-base",
    "starter-choice.background-info-overlay",
    "starter-choice.background-machine",
    "starter-choice.messages",
    "starter-choice.text-palette",
  }
end

return StarterChoiceSources
