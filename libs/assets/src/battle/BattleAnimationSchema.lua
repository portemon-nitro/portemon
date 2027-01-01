-- Normalized battle effect and program contract: one independently
-- requested effect artifact carries a closed executable program with its
-- transitive resources and typed context. Runtime-facing records use
-- semantic keys only: native dispatch identities never validate.
-- Follows asm/overlay_07.s ov07_02234DE8
-- (pret/pokeheartgold@9d8b7591f09b65804da2fb2dfd56f320633e0d36).
-- Love-free and filesystem-free.

local SchemaCheck = require("libs.assets.src.SchemaCheck")
local Validate = require("libs.assets.src.Validate")

---@class BattleAnimationSchema
local BattleAnimationSchema = {}

-- The effect schema follows the central contract revision: no second
-- version literal lives beside the shared generation.
BattleAnimationSchema.EFFECT_SCHEMA = require("libs.assets.src.DerivedAssetContract").battlePresentation.effectSchema

local CODE_EFFECT = "BATTLE_EFFECT_INVALID"

-- overlay_07 allocates 0x47 words at work+0xc0 for particle continuations.
local MAX_PARTICLE_CONTINUATION_SLOT = 0x46

local RESOURCE_KINDS = {
  map = true,
  texture = true,
  model = true,
  palette = true,
  cell = true,
  animation = true,
  particle = true,
  ["multi-cell"] = true,
  ["multi-cell-animation"] = true,
  message = true,
  tiles = true,
}

local REQUIRED_CONTEXT_FIELDS = {
  actors = "battle-actors",
  targets = "target-actors",
  attackerPosition = "battler-position",
  targetPosition = "battler-position",
  spriteContextTable = "battle-animation-sprite-context-table",
  battlerTopology = "battle-animation-battler-topology",
  movePower = "battle-animation-move-power-u16",
}

local TASK_KINDS = {
  ["battle-visual-none"] = true,
  ["battle-visual-one-frame-task"] = true,
  ["battle-visual-one-frame-sound-task"] = true,
  ["battle-visual-one-frame-uncounted-task"] = true,
  ["battle-visual-show-attacker-obj-window-sprites"] = true,
  ["positioned-sound-motion"] = true,
  ["repeated-sound-playback"] = true,
  ["delayed-sound-playback"] = true,
  ["sprite-fan-around-attacker"] = true,
  ["pokemon-picture-animation"] = true,
  ["pokemon-battler-sprite-slot"] = true,
  ["battle-background-blend-transition"] = true,
  ["battle-palette-fade"] = true,
  ["battle-presentation-state-reset"] = true,
  ["battle-background-position-transition"] = true,
  ["pokemon-picture-position-offset-transition"] = true,
  ["pokemon-picture-scale-position-transition"] = true,
  ["pokemon-picture-two-phase-scale-transition"] = true,
  ["pokemon-picture-five-phase-affine-size-transition"] = true,
  ["pokemon-picture-selected-horizontal-offset-transition"] = true,
  ["pokemon-picture-vertical-offset-visibility-transition"] = true,
  ["pokemon-picture-managed-sprite-scale-pulse"] = true,
  ["pokemon-picture-selected-position-transition"] = true,
  ["battle-background-alternating-scroll-transition"] = true,
  ["battle-background-scanline-sine-wave-transition"] = true,
  ["battle-background-alpha-scroll-transition"] = true,
  ["battle-background-sprite-slide-transition"] = true,
  ["battle-sprite-stepwise-drop"] = true,
  ["pokemon-picture-stretch-battler-transition"] = true,
  ["pokemon-picture-defender-knockback"] = true,
  ["pokemon-picture-palette-fade-position-transition"] = true,
  ["pokemon-picture-sinusoidal-position-motion"] = true,
  ["pokemon-picture-affine-sprite-entry-transition"] = true,
  ["pokemon-picture-height-position-transition"] = true,
  ["pokemon-picture-linear-offscreen-transition"] = true,
  ["pokemon-picture-vanish-affine-transition"] = true,
  ["pokemon-picture-repeated-vanish-transition"] = true,
  ["pokemon-picture-reset-position-transition"] = true,
  ["pokemon-picture-target-priority-transition"] = true,
  ["pokemon-picture-selected-position-offset-transition"] = true,
  ["pokemon-picture-target-background-slide"] = true,
  ["battle-sprite-blend-alpha-transition"] = true,
  ["pokemon-picture-selected-pair-transition"] = true,
  ["pokemon-picture-affine-blend-palette-transition"] = true,
  ["battle-background-four-picture-move-power-transition"] = true,
  ["battle-display-window-palette-transition"] = true,
  ["battle-sprite-mosaic-transition"] = true,
  ["battle-background-resource-load"] = true,
  ["battle-presentation-resource-cleanup"] = true,
  ["battler-effect-continuation"] = true,
  ["battle-particle-system"] = true,
  ["managed-sprite-draw-loop"] = true,
  ["battle-particle-emitter-battler-path"] = true,
  ["battle-particle-emitter-curved-battler-path"] = true,
  ["battle-particle-emitter-battler-sine-motion"] = true,
  ["battle-particle-emitter-battler-vertical-path"] = true,
  ["sprite-spread-copies"] = true,
  ["sprite-blink-scale-fade"] = true,
  ["sprite-orbit-trail"] = true,
  ["sprite-crossing"] = true,
  ["sprite-grow-rock-shrink"] = true,
  ["sprite-stack-on-defender"] = true,
  ["sprite-boomerang"] = true,
  ["sprite-rise-stretch"] = true,
  ["pokemon-picture-palette-fade"] = true,
  ["pokemon-picture-zigzag-slash"] = true,
  ["sprite-zigzag-flash"] = true,
  ["sprite-pops"] = true,
  ["sprite-pulse-brightness"] = true,
  ["sprite-shrink-attacker-into"] = true,
  ["pokemon-picture-attacker-dash-afterimages"] = true,
  ["sprite-scale-over-defender"] = true,
  ["sprite-orbit-attacker-bobbing"] = true,
  ["sprite-floating-stream"] = true,
  ["sprite-throw-arc"] = true,
  ["sprite-fade-anim"] = true,
  ["sprite-blink-center"] = true,
  ["battle-sprite-affine-appearance-transition"] = true,
  ["pokemon-picture-three-sprite-position-wave-transition"] = true,
  ["pokemon-picture-reciprocal-position-palette-transition"] = true,
  ["sprite-sliding-pairs"] = true,
  ["sprite-pop-scatter"] = true,
  ["sprite-quad"] = true,
  ["sprite-flash-around-attacker"] = true,
  ["pokemon-picture-randomized-position-motion"] = true,
  ["pokemon-picture-entry-offset-transition"] = true,
  ["pokemon-picture-oscillating-axis-motion"] = true,
  ["pokemon-picture-two-battler-crossing-motion"] = true,
  ["pokemon-picture-two-phase-entry-motion"] = true,
  ["battle-sprite-panel-slide"] = true,
  ["pokemon-picture-pic-orbit"] = true,
  ["pokemon-picture-battler-pair-scale-transition"] = true,
  ["battle-background-pokepic-slide"] = true,
  ["pokemon-picture-palette-pulse-position-transition"] = true,
  ["pokemon-picture-table-driven-position-transition"] = true,
  ["pokemon-picture-position-path-transition"] = true,
  ["pokemon-picture-repeated-palette-fade"] = true,
  ["pokemon-picture-and-battle-palette-fade-cycle"] = true,
  ["pokemon-picture-leap-offscreen-transition"] = true,
  ["pokemon-picture-and-battle-palette-fade"] = true,
  ["pokemon-picture-blend-sprite-palette"] = true,
  ["pokemon-picture-four-sprite-wave-transition"] = true,
  ["pokemon-picture-z-rotation-transition"] = true,
  ["sprite-affine-scale-and-blend-transition"] = true,
  ["pokemon-picture-repeated-scale-position-transition"] = true,
  ["battle-background-picture-wipe-transition"] = true,
  ["battle-background-picture-scroll-oscillation"] = true,
  ["pokemon-picture-managed-sprite-affine-pair-transition"] = true,
  ["pokemon-picture-vanish-and-restore-transition"] = true,
  ["pokemon-picture-three-sprite-affine-transition"] = true,
  ["battle-background-picture-palette-scroll"] = true,
  ["sprite-trail-to-defender"] = true,
  ["sprite-offset-animate"] = true,
  ["sprite-orbit"] = true,
  ["sprite-above-defender"] = true,
  ["sprite-arc"] = true,
  ["sprite-rising-shrink"] = true,
  ["sprite-row-sequence"] = true,
  ["sprite-palette-cycle"] = true,
  ["sprite-orbit-attacker"] = true,
}

local TASK_CONTEXTS = {
  ["battle-sprite"] = true,
  ["sprite-system"] = true,
  ["pokemon-picture"] = true,
  ["battle-palette"] = true,
  ["battle-display"] = true,
  ["battle-particle-emitter"] = true,
}

local PICTURE_SETS = {
  ["all-battler-positions"] = true,
  ["other-battler-positions"] = true,
  ["active-battler"] = true,
  ["active-battler-pair-when-enabled"] = true,
  ["opposing-battler"] = true,
  ["opposing-battler-pair-when-enabled"] = true,
}

local CONFIGURED_SPRITE_TASK_CONTEXTS = {
  ["sprite-spread-copies"] = "sprite-system",
  ["sprite-blink-scale-fade"] = "battle-sprite",
  ["sprite-orbit-trail"] = "battle-sprite",
  ["sprite-crossing"] = "pokemon-picture",
  ["sprite-grow-rock-shrink"] = "battle-sprite",
  ["sprite-stack-on-defender"] = "pokemon-picture",
  ["sprite-boomerang"] = "pokemon-picture",
  ["sprite-rise-stretch"] = "pokemon-picture",
  ["pokemon-picture-palette-fade"] = "pokemon-picture",
  ["pokemon-picture-zigzag-slash"] = "pokemon-picture",
  ["sprite-zigzag-flash"] = "pokemon-picture",
  ["sprite-pops"] = "pokemon-picture",
  ["sprite-pulse-brightness"] = "battle-display",
  ["sprite-fan-around-attacker"] = "pokemon-picture",
  ["sprite-shrink-attacker-into"] = "pokemon-picture",
  ["sprite-scale-over-defender"] = "pokemon-picture",
  ["sprite-orbit-attacker-bobbing"] = "pokemon-picture",
  ["sprite-floating-stream"] = "pokemon-picture",
  ["sprite-throw-arc"] = "battle-sprite",
  ["sprite-fade-anim"] = "battle-sprite",
  ["sprite-blink-center"] = "battle-sprite",
  ["sprite-sliding-pairs"] = "battle-sprite",
  ["sprite-pop-scatter"] = "battle-sprite",
  ["sprite-quad"] = "battle-sprite",
  ["sprite-flash-around-attacker"] = "pokemon-picture",
  ["sprite-trail-to-defender"] = "pokemon-picture",
  ["sprite-offset-animate"] = "battle-sprite",
  ["sprite-orbit"] = "battle-sprite",
  ["sprite-above-defender"] = "battle-sprite",
  ["sprite-arc"] = "battle-sprite",
  ["sprite-rising-shrink"] = "pokemon-picture",
  ["sprite-row-sequence"] = "battle-sprite",
  ["sprite-palette-cycle"] = "battle-palette",
  ["sprite-orbit-attacker"] = "pokemon-picture",
}

local CONFIGURED_SPRITE_TASK_PARAMETERS = {
  ["sprite-blink-scale-fade"] = {
    spriteCount = { min = -0x80000000, max = 0x7FFFFFFF },
  },
  ["sprite-crossing"] = {
    spriteCount = { min = -0x80000000, max = 0x7FFFFFFF },
  },
  ["sprite-throw-arc"] = {
    offsetX = { min = -0x8000, max = 0x7FFF },
    offsetY = { min = -0x8000, max = 0x7FFF },
    durationTicks = { min = 0, max = 0xFFFF },
    arcHeight = { min = -0x80000000, max = 0x7FFFFFFF },
  },
  ["sprite-blink-center"] = {
    spriteCount = { min = 0, max = 0xFF },
  },
  ["sprite-sliding-pairs"] = {
    spriteCount = { min = 0, max = 0xFF },
  },
  ["sprite-offset-animate"] = {
    offsetX = { min = -0x8000, max = 0x7FFF },
    offsetY = { min = -0x8000, max = 0x7FFF },
  },
}

local TASK_START_RULES = {
  ["battle-helper-equals-one"] = true,
  ["picture-active-and-animation-attribute"] = true,
}

local RUNTIME_SELECTIONS = {
  ["battle-background-screen-selection"] = true,
  ["battle-background-three-way-screen-selection"] = true,
  ["object-window-stripe-selection"] = true,
  ["battler-resource-selection"] = true,
  ["battler-pokemon-picture-resource"] = true,
  ["battler-particle-position-pair"] = true,
}

local PARTICLE_ACTION_PROFILES = {
  ["particle-emitter-default"] = true,
  ["particle-emitter-camera-relative"] = true,
  ["particle-emitter-world-position"] = true,
  ["particle-emitter-active-battler-relative"] = true,
  ["particle-emitter-target-battler-relative"] = true,
  ["particle-emitter-position-pair-primary-primary"] = true,
  ["particle-emitter-position-pair-primary-secondary"] = true,
  ["particle-emitter-position-pair-primary-partner"] = true,
  ["particle-emitter-position-pair-primary-opponent"] = true,
  ["particle-emitter-position-pair-primary-opposing-partner"] = true,
  ["particle-emitter-position-pair-primary-active"] = true,
  ["particle-emitter-position-pair-secondary-primary"] = true,
  ["particle-emitter-position-pair-secondary-secondary"] = true,
  ["particle-emitter-position-pair-secondary-partner"] = true,
  ["particle-emitter-position-pair-secondary-opponent"] = true,
  ["particle-emitter-position-pair-secondary-opposing-partner"] = true,
  ["particle-emitter-position-pair-secondary-active"] = true,
  ["particle-emitter-battler-class-camera-position"] = true,
  ["particle-emitter-randomized-position"] = true,
  ["particle-emitter-battler-pair-position"] = true,
  ["particle-emitter-battler-pair-orientation"] = true,
  ["particle-emitter-active-pair-position"] = true,
}

local BATTLER_POSITION_KEYS = {
  "solo-player",
  "solo-enemy",
  "player-side-slot-1",
  "enemy-side-slot-1",
  "player-side-slot-2",
  "enemy-side-slot-2",
}

local BATTLER_TARGETS = {
  ["active-battler"] = true,
  attacker = true,
  target = true,
  ["active-position-first"] = true,
  ["active-position-second"] = true,
  ["first-battler-for-active-position-first"] = true,
  ["first-battler-for-active-position-second"] = true,
  ["first-battler-state-zero-or-two"] = true,
  ["first-battler-state-one-or-three"] = true,
  ["first-battler-state-four"] = true,
  ["first-battler-state-five"] = true,
}

local MOVE_POWER_PROFILE_MAP = {
  { movePower = 30, profile = 1 },
  { movePower = 50, profile = 2 },
  { movePower = 70, profile = 3 },
  { movePower = 90, profile = 4 },
  { movePower = 110, profile = 5 },
  { movePower = 150, profile = 6 },
}

-- Callback parameter and profile shapes shared by several source callbacks.
local RELATED_PICTURE_TARGETS = {
  attacker = true,
  target = true,
  ["attacker-related-position-when-paired"] = true,
  ["target-related-position-when-paired"] = true,
}

local BATTLER_PAIR_ORDERS = {
  ["attacker-target"] = true,
  ["target-attacker"] = true,
}

local BACKGROUND_SLIDE_RESOURCE_SLOTS =
  { "character", "palette", "screenDefault", "screenBattlerClassFour", "screenContextFlag" }

local BACKGROUND_SLIDE_PARAMETERS = {
  backgroundLayer = { type = "enum", values = { ["battle-background-layer-2"] = true } },
  initialScrollX = { min = -0x8000, max = 0x7FFF },
  initialScrollY = { min = -0x8000, max = 0x7FFF },
  horizontalStep = { min = -0x8000, max = 0x7FFF },
  verticalStep = { min = -0x8000, max = 0x7FFF },
  pairedPositionTransformEnabled = { type = "boolean" },
  paletteTarget = { type = "enum", values = { ["battle-animation-palette-target"] = true } },
  blendCoefficient = { min = 0, max = 0xFFFF },
  slowdownInterval = { min = 0, max = 0xFFFF },
}

local SCALE_PULSE_PARAMETERS = {
  spriteContextSlot = { min = 0, max = 4 },
  blendCoefficient = { min = 0, max = 0xFFFFFFFF },
  scaleStart = { min = -0x8000, max = 0x7FFF },
  scaleDivisor = { min = -0x8000, max = 0x7FFF },
  scaleEnd = { min = -0x8000, max = 0x7FFF },
  repeatCount = { min = 0, max = 0xFFFFFFFF },
  firstDurationTicks = { min = -0x8000, max = 0x7FFF },
  returnDurationTicks = { min = 0, max = 0xFFFF },
}

local Z_ROTATION_PARAMETERS = {
  startAngle = { min = -0x80000000, max = 0x7FFFFFFF },
  targetAngle = { min = -0x80000000, max = 0x7FFFFFFF },
  durationTicks = { min = 0, max = 0xFFFFFFFF },
  reverseDirection = { type = "boolean" },
}

local Z_ROTATION_EXPLICIT_PIVOT_PARAMETERS = {
  pivotX = { min = -0x8000, max = 0x7FFF },
  pivotY = { min = -0x8000, max = 0x7FFF },
}
for name, declaration in pairs(Z_ROTATION_PARAMETERS) do
  Z_ROTATION_EXPLICIT_PIVOT_PARAMETERS[name] = declaration
end

local SINUSOIDAL_POSITION_PARAMETERS = {
  orbitCount = { min = 0, max = 0xFFFFFFFF },
  orbitTicks = { min = 1, max = 0xFFFFFFFF },
}

local PANEL_SLIDE_RESOURCE_SLOTS = {}
for graphic = 0, 3 do
  PANEL_SLIDE_RESOURCE_SLOTS[#PANEL_SLIDE_RESOURCE_SLOTS + 1] = "stripeGraphic" .. graphic .. "Char"
  PANEL_SLIDE_RESOURCE_SLOTS[#PANEL_SLIDE_RESOURCE_SLOTS + 1] = "stripeGraphic" .. graphic .. "Palette"
  PANEL_SLIDE_RESOURCE_SLOTS[#PANEL_SLIDE_RESOURCE_SLOTS + 1] = "stripeGraphic" .. graphic .. "Screen"
end

local PANEL_SLIDE_PROFILE = {
  taskKind = "battle-sprite-panel-slide",
  taskContext = "sprite-system",
  runtimeSelection = "object-window-stripe-selection",
  resourceSlots = PANEL_SLIDE_RESOURCE_SLOTS,
  parameters = {
    firstPanelOffsetX = { min = -0x8000, max = 0x7FFF },
    firstPanelOffsetY = { min = -0x8000, max = 0x7FFF },
    secondPanelOffsetX = { min = -0x8000, max = 0x7FFF },
    secondPanelOffsetY = { min = -0x8000, max = 0x7FFF },
    durationTicks = { min = 1, max = 0xFFFFFFFF },
  },
}

local ANIMATION_CALLBACKS = {
  ["battle-visual-none"] = {
    taskKind = "battle-visual-none",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-visual-one-frame-task"] = {
    taskKind = "battle-visual-one-frame-task",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-visual-one-frame-sound-task"] = {
    taskKind = "battle-visual-one-frame-sound-task",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-visual-one-frame-uncounted-task"] = {
    taskKind = "battle-visual-one-frame-uncounted-task",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-visual-show-attacker-obj-window-sprites"] = {
    taskKind = "battle-visual-show-attacker-obj-window-sprites",
    taskContext = "battle-display",
    battlerTarget = "attacker",
    parameters = {},
  },
  ["battle-display-window-palette-transition"] = {
    taskKind = "battle-display-window-palette-transition",
    taskContext = "battle-display",
    parameters = {},
  },
  ["pokemon-picture-vertical-offset-visibility-transition"] = {
    taskKind = "pokemon-picture-vertical-offset-visibility-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      pictureTarget = { type = "enum", values = PICTURE_SETS },
      offsetStep = { min = -0x8000, max = 0x7FFF },
      ticksPerStep = { min = 0, max = 0xFFFFFFFF },
      applyVisibilityOffset = { type = "boolean" },
    },
  },
  ["pokemon-picture-selected-horizontal-offset-transition"] = {
    taskKind = "pokemon-picture-selected-horizontal-offset-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      pictureTarget = { type = "enum", values = PICTURE_SETS },
      durationTicks = { min = 0, max = 0xFFFF },
      signedOffset = { min = -0x8000, max = 0x7FFF },
    },
  },
  ["pokemon-picture-five-phase-affine-size-transition"] = {
    taskKind = "pokemon-picture-five-phase-affine-size-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = {},
  },
  ["battle-background-alpha-scroll-transition"] = {
    taskKind = "battle-background-alpha-scroll-transition",
    taskContext = "battle-display",
    requiresBattlerTopology = true,
    runtimeSelection = "battle-background-three-way-screen-selection",
    resourceSlots = BACKGROUND_SLIDE_RESOURCE_SLOTS,
    parameters = BACKGROUND_SLIDE_PARAMETERS,
  },
  ["battle-background-sprite-slide-transition"] = {
    taskKind = "battle-background-sprite-slide-transition",
    taskContext = "battle-display",
    requiresBattlerTopology = true,
    runtimeSelection = "battle-background-three-way-screen-selection",
    resourceSlots = BACKGROUND_SLIDE_RESOURCE_SLOTS,
    parameters = BACKGROUND_SLIDE_PARAMETERS,
  },
  ["pokemon-picture-affine-blend-palette-transition"] = {
    taskKind = "pokemon-picture-affine-blend-palette-transition",
    taskContext = "battle-display",
    requiresSpriteContextTable = true,
    parameters = {},
  },
  ["battle-background-four-picture-move-power-transition"] = {
    taskKind = "battle-background-four-picture-move-power-transition",
    taskContext = "battle-display",
    requiresBattlerTopology = true,
    requiresMovePower = true,
    parameters = {
      backgroundLayer = { type = "enum", values = { ["battle-background-layer-3"] = true } },
      pictureSets = {
        type = "enum-array",
        minLength = 1,
        maxLength = 1,
        values = { ["all-battler-positions"] = true },
      },
      durationTicks = { min = 10, max = 10 },
      defaultProfile = { min = 0, max = 0 },
      profileByMovePower = { type = "move-power-profile-map" },
    },
  },
  ["pokemon-picture-selected-pair-transition"] = {
    taskKind = "pokemon-picture-selected-pair-transition",
    taskContext = "pokemon-picture",
    parameters = {
      pictureSets = {
        type = "enum-array",
        minLength = 0,
        maxLength = 4,
        values = PICTURE_SETS,
      },
    },
  },
  ["battle-sprite-blend-alpha-transition"] = {
    taskKind = "battle-sprite-blend-alpha-transition",
    taskContext = "battle-display",
    parameters = {
      oamModeSpriteSlots = {
        type = "enum-array",
        minLength = 0,
        maxLength = 4,
        values = {
          ["sprite-context-slot-0"] = true,
          ["sprite-context-slot-1"] = true,
          ["sprite-context-slot-2"] = true,
          ["sprite-context-slot-3"] = true,
        },
      },
      startCoefficientA = { min = -0x8000, max = 0x7FFF },
      targetCoefficientA = { min = -0x8000, max = 0x7FFF },
      startCoefficientB = { min = -0x8000, max = 0x7FFF },
      targetCoefficientB = { min = -0x8000, max = 0x7FFF },
      durationTicks = { min = 0, max = 0xFFFF },
    },
  },
  ["pokemon-picture-target-background-slide"] = {
    taskKind = "pokemon-picture-target-background-slide",
    taskContext = "battle-display",
    battlerTarget = "target",
    parameters = {},
  },
  ["pokemon-picture-target-priority-transition"] = {
    taskKind = "pokemon-picture-target-priority-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = {},
  },
  ["pokemon-picture-selected-position-offset-transition"] = {
    taskKind = "pokemon-picture-selected-position-offset-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      pictureTarget = {
        type = "enum",
        values = {
          ["active-battler"] = true,
          ["active-battler-pair-when-enabled"] = true,
          ["opposing-battler"] = true,
          ["opposing-battler-pair-when-enabled"] = true,
        },
      },
      durationTicks = { min = 0, max = 0xFFFFFFFF },
      signedOffset = { min = -0x8000, max = 0x7FFF },
    },
  },
  ["pokemon-picture-two-phase-scale-transition"] = {
    taskKind = "pokemon-picture-two-phase-scale-transition",
    taskContext = "pokemon-picture",
    parameters = {
      firstScale = { min = -0x8000, max = 0x7FFF },
      secondScale = { min = -0x8000, max = 0x7FFF },
      firstDurationTicks = { min = 1, max = 0xFFFFFFFF },
      secondDurationTicks = { min = 1, max = 0xFFFFFFFF },
      phaseDelayTicks = { min = 0, max = 0xFF },
    },
  },
  ["pokemon-picture-managed-sprite-scale-pulse-attacker"] = {
    taskKind = "pokemon-picture-managed-sprite-scale-pulse",
    taskContext = "battle-sprite",
    battlerTarget = "attacker",
    requiresSpriteContextTable = true,
    parameters = SCALE_PULSE_PARAMETERS,
  },
  ["pokemon-picture-managed-sprite-scale-pulse-target"] = {
    taskKind = "pokemon-picture-managed-sprite-scale-pulse",
    taskContext = "battle-sprite",
    battlerTarget = "target",
    requiresSpriteContextTable = true,
    parameters = SCALE_PULSE_PARAMETERS,
  },
  ["pokemon-picture-selected-position-transition"] = {
    taskKind = "pokemon-picture-selected-position-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      pictureTarget = { type = "enum", values = RELATED_PICTURE_TARGETS },
      direction = {
        type = "enum",
        values = {
          offscreen = true,
          home = true,
        },
      },
      durationTicks = { min = 0, max = 0xFFFF },
    },
  },
  ["battle-sprite-stepwise-drop"] = {
    taskKind = "battle-sprite-stepwise-drop",
    taskContext = "battle-display",
    requiresBattlerTopology = true,
    requiresSpriteContextTable = true,
    parameters = {
      spriteContextSlot = { min = 0, max = 4 },
      durationTicks = { min = 0, max = 0xFFFFFFFF },
      spritePriority = {
        type = "enum",
        values = { front = true, middle = true, back = true, unchanged = true },
      },
      baseDrawPriorityEnabled = { type = "boolean" },
      baseDrawPriority = { min = 0, max = 0xFFFFFFFF },
      drawPriorityBattler = {
        type = "enum",
        values = { attacker = true, defender = true, none = true },
      },
      drawPriorityPattern = {
        type = "enum",
        values = { standard = true, reversed = true, unchanged = true },
      },
      hideWhenNotDoubleBattle = { type = "boolean" },
      stepwiseDrop = { type = "boolean" },
      dropWindow = {
        type = "enum",
        values = { ["player-side"] = true, ["enemy-side"] = true },
      },
    },
  },
  ["pokemon-picture-stretch-battler-transition"] = {
    taskKind = "pokemon-picture-stretch-battler-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      pictureTarget = {
        type = "enum",
        values = {
          attacker = true,
          target = true,
          ["first-battler-state-zero-or-two"] = true,
          ["first-battler-state-four"] = true,
          ["first-battler-state-one-or-three"] = true,
          ["first-battler-state-five"] = true,
        },
      },
      startScaleX = { min = -0x8000, max = 0x7FFF },
      endScaleX = { min = -0x8000, max = 0x7FFF },
      startScaleY = { min = -0x8000, max = 0x7FFF },
      endScaleY = { min = -0x8000, max = 0x7FFF },
      scaleDivisor = { min = -0x8000, max = 0x7FFF },
      cycleCount = { min = 0, max = 0xFFFF },
      holdTicks = { min = 0, max = 0xFFFF },
      stretchTicks = { min = 0, max = 0xFFFF },
      restoreTicks = { min = 0, max = 0xFFFF },
    },
  },
  ["battle-background-alternating-scroll-transition"] = {
    taskKind = "battle-background-alternating-scroll-transition",
    taskContext = "battle-display",
    parameters = {
      horizontalOffset = { min = -0x8000, max = 0x7FFF },
      verticalOffset = { min = -0x8000, max = 0x7FFF },
      ticksPerDirection = { min = 0, max = 0xFFFFFFFF },
      directionChanges = { min = 0, max = 0xFFFFFFFF },
      phaseIntervalTicks = { min = 0, max = 0xFFFFFFFF },
      backgroundLayer = {
        type = "enum",
        values = {
          ["battle-background-layer-2"] = true,
          ["battle-background-layer-3"] = true,
        },
      },
    },
  },
  ["battle-background-scanline-sine-wave-transition"] = {
    taskKind = "battle-background-scanline-sine-wave-transition",
    taskContext = "battle-display",
    parameters = {
      backgroundLayer = {
        type = "enum",
        values = { ["battle-background-layer-3"] = true },
      },
      durationTicks = { min = 0, max = 0xFFFFFFFF },
    },
  },
  ["pokemon-picture-entry-offset-attacker"] = {
    taskKind = "pokemon-picture-entry-offset-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = {},
  },
  ["pokemon-picture-entry-offset-target"] = {
    taskKind = "pokemon-picture-entry-offset-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = {},
  },
  ["pokemon-picture-oscillating-axis-motion"] = {
    taskKind = "pokemon-picture-oscillating-axis-motion",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-two-battler-crossing-motion"] = {
    taskKind = "pokemon-picture-two-battler-crossing-motion",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-two-phase-entry-motion"] = {
    taskKind = "pokemon-picture-two-phase-entry-motion",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-pic-orbit"] = {
    taskKind = "pokemon-picture-pic-orbit",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-battler-pair-scale-transition"] = {
    taskKind = "pokemon-picture-battler-pair-scale-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-background-pokepic-slide"] = {
    taskKind = "battle-background-pokepic-slide",
    taskContext = "battle-display",
    parameters = {},
  },
  ["pokemon-picture-palette-pulse-position-transition"] = {
    taskKind = "pokemon-picture-palette-pulse-position-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-table-driven-position-transition"] = {
    taskKind = "pokemon-picture-table-driven-position-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-position-path-transition"] = {
    taskKind = "pokemon-picture-position-path-transition",
    taskContext = "pokemon-picture",
    parameters = {
      positionPath = {
        type = "enum",
        values = {
          ["all-battler-positions"] = true,
          ["active-and-related-pair"] = true,
          ["selected-position-anchors"] = true,
        },
      },
      attackerAnchor = { type = "boolean" },
      attackerRelatedAnchor = { type = "boolean" },
      targetAnchor = { type = "boolean" },
      targetRelatedAnchor = { type = "boolean" },
      stepMultiplier = { min = 0, max = 0xFFFFFFFF },
      durationTicks = { min = 0, max = 0xFFFFFFFF },
    },
  },
  ["pokemon-picture-repeated-palette-fade"] = {
    taskKind = "pokemon-picture-repeated-palette-fade",
    taskContext = "pokemon-picture",
    parameters = {
      pictureTarget = {
        type = "enum",
        values = {
          attacker = true,
          target = true,
          ["attacker-related-position-when-paired"] = true,
          ["target-related-position-when-paired"] = true,
          ["first-battler-state-zero-or-two"] = true,
          ["first-battler-state-four"] = true,
          ["first-battler-state-one-or-three"] = true,
          ["first-battler-state-five"] = true,
        },
      },
      framesPerStep = { min = 0, max = 0xFFFFFFFF },
      repeatCount = { min = 1, max = 0x7FFFFFFF },
      targetColor = { min = -0x80000000, max = 0x7FFFFFFF },
      fadeExtent = { min = 0, max = 0xFFFFFFFF },
      pauseTicks = { min = 0, max = 0xFFFFFFFF },
    },
  },
  ["pokemon-picture-and-battle-palette-fade-cycle"] = {
    taskKind = "pokemon-picture-and-battle-palette-fade-cycle",
    taskContext = "battle-palette",
    battlerTarget = "attacker",
    parameters = {},
  },
  ["pokemon-picture-leap-offscreen-transition"] = {
    taskKind = "pokemon-picture-leap-offscreen-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = {},
  },
  ["pokemon-picture-and-battle-palette-fade"] = {
    taskKind = "pokemon-picture-and-battle-palette-fade",
    taskContext = "battle-palette",
    parameters = {
      paletteTarget = {
        type = "enum",
        values = {
          ["battle-animation-palette-target"] = true,
          ["main-extra-background-0"] = true,
          ["main-extra-background-1"] = true,
        },
      },
      wait = { min = -0x80, max = 0x7F },
      startCoefficient = { min = 0, max = 0xFF },
      endCoefficient = { min = 0, max = 0xFF },
      nextColor = { min = 0, max = 0xFFFF },
    },
  },
  ["pokemon-picture-blend-sprite-palette"] = {
    taskKind = "pokemon-picture-blend-sprite-palette",
    taskContext = "pokemon-picture",
    parameters = {
      pictureTarget = {
        type = "enum",
        values = {
          attacker = true,
          target = true,
          ["attacker-related-position-when-paired"] = true,
          ["target-related-position-when-paired"] = true,
        },
      },
      wait = { min = -0x80, max = 0x7F },
      startCoefficient = { min = 0, max = 0xFF },
      endCoefficient = { min = 0, max = 0xFF },
      nextColor = { min = 0, max = 0xFFFF },
      blendStep = { min = -0x80, max = 0x7F },
      durationTicks = { min = 1, max = 0xFFFFFFFF },
    },
  },
  ["pokemon-picture-four-sprite-wave-transition"] = {
    taskKind = "pokemon-picture-four-sprite-wave-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-z-rotation-target-derived-pivot"] = {
    taskKind = "pokemon-picture-z-rotation-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = Z_ROTATION_PARAMETERS,
  },
  ["pokemon-picture-z-rotation-target-explicit-pivot"] = {
    taskKind = "pokemon-picture-z-rotation-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = Z_ROTATION_EXPLICIT_PIVOT_PARAMETERS,
  },
  ["pokemon-picture-z-rotation-attacker-derived-pivot"] = {
    taskKind = "pokemon-picture-z-rotation-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = Z_ROTATION_PARAMETERS,
  },
  ["pokemon-picture-z-rotation-attacker-explicit-pivot"] = {
    taskKind = "pokemon-picture-z-rotation-transition",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = Z_ROTATION_EXPLICIT_PIVOT_PARAMETERS,
  },
  ["sprite-affine-scale-and-blend-transition"] = {
    taskKind = "sprite-affine-scale-and-blend-transition",
    taskContext = "battle-sprite",
    parameters = {},
  },
  ["pokemon-picture-repeated-scale-position-transition"] = {
    taskKind = "pokemon-picture-repeated-scale-position-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-background-picture-wipe-transition"] = {
    taskKind = "battle-background-picture-wipe-transition",
    taskContext = "battle-display",
    parameters = {},
  },
  ["battle-background-picture-scroll-oscillation"] = {
    taskKind = "battle-background-picture-scroll-oscillation",
    taskContext = "battle-display",
    parameters = {
      shake = { min = 0, max = 1 },
      shakeAmpX = { min = -0x8000, max = 0x7FFF },
      shakeAmpY = { min = -0x8000, max = 0x7FFF },
      shakeInterval = { min = -0x8000, max = 0x7FFF },
      shakeCount = { min = -0x8000, max = 0x7FFF },
      shakeExtra = { min = -0x8000, max = 0x7FFF },
    },
  },
  ["pokemon-picture-managed-sprite-affine-pair-transition"] = {
    taskKind = "pokemon-picture-managed-sprite-affine-pair-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-vanish-and-restore-transition"] = {
    taskKind = "pokemon-picture-vanish-and-restore-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-three-sprite-affine-transition"] = {
    taskKind = "pokemon-picture-three-sprite-affine-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-background-picture-palette-scroll"] = {
    taskKind = "battle-background-picture-palette-scroll",
    taskContext = "battle-display",
    parameters = {},
  },
  ["battle-sprite-panel-slide-down"] = PANEL_SLIDE_PROFILE,
  ["battle-sprite-panel-slide-up"] = PANEL_SLIDE_PROFILE,
  ["battle-sprite-panel-slide-far-up"] = PANEL_SLIDE_PROFILE,
  ["pokemon-picture-randomized-position-motion-attacker"] = {
    taskKind = "pokemon-picture-randomized-position-motion",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = {},
  },
  ["pokemon-picture-randomized-position-motion-target"] = {
    taskKind = "pokemon-picture-randomized-position-motion",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = {},
  },
  ["pokemon-picture-scale-position-transition"] = {
    taskKind = "pokemon-picture-scale-position-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-palette-fade-position-transition"] = {
    taskKind = "pokemon-picture-palette-fade-position-transition",
    taskContext = "pokemon-picture",
    parameters = {
      growEndScale = { min = -0x8000, max = 0x7FFF },
      settleEndScale = { min = -0x8000, max = 0x7FFF },
      approachTicks = { min = 0, max = 0xFFFFFFFF },
      settleTicks = { min = 0, max = 0xFFFFFFFF },
    },
  },
  ["pokemon-picture-sinusoidal-position-attacker"] = {
    taskKind = "pokemon-picture-sinusoidal-position-motion",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = SINUSOIDAL_POSITION_PARAMETERS,
  },
  ["pokemon-picture-sinusoidal-position-attacker-pair"] = {
    taskKind = "pokemon-picture-sinusoidal-position-motion",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = SINUSOIDAL_POSITION_PARAMETERS,
  },
  ["pokemon-picture-sinusoidal-position-target"] = {
    taskKind = "pokemon-picture-sinusoidal-position-motion",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = SINUSOIDAL_POSITION_PARAMETERS,
  },
  ["pokemon-picture-sinusoidal-position-target-pair"] = {
    taskKind = "pokemon-picture-sinusoidal-position-motion",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = SINUSOIDAL_POSITION_PARAMETERS,
  },
  ["pokemon-picture-affine-sprite-entry-transition"] = {
    taskKind = "pokemon-picture-affine-sprite-entry-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-height-position-transition"] = {
    taskKind = "pokemon-picture-height-position-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-defender-knockback"] = {
    taskKind = "pokemon-picture-defender-knockback",
    taskContext = "pokemon-picture",
    battlerTarget = "target",
    parameters = {
      durationTicks = { min = 0, max = 0xFFFF },
    },
  },
  ["pokemon-picture-attacker-dash-afterimages"] = {
    taskKind = "pokemon-picture-attacker-dash-afterimages",
    taskContext = "pokemon-picture",
    battlerTarget = "attacker",
    parameters = {
      durationTicks = { min = 0, max = 0xFFFF },
    },
  },
  ["pokemon-picture-linear-offscreen-transition"] = {
    taskKind = "pokemon-picture-linear-offscreen-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      durationTicks = { min = 0, max = 0xFFFF },
      offscreenDistance = { min = 1, max = 0x7FFF },
      exitOwnSide = { type = "boolean" },
      pictureTarget = { type = "enum", values = RELATED_PICTURE_TARGETS },
    },
  },
  ["pokemon-picture-reset-position-transition"] = {
    taskKind = "pokemon-picture-reset-position-transition",
    taskContext = "pokemon-picture",
    parameters = {
      pictureTarget = { type = "enum", values = RELATED_PICTURE_TARGETS },
    },
  },
  ["pokemon-picture-vanish-affine-transition"] = {
    taskKind = "pokemon-picture-vanish-affine-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-repeated-vanish-transition"] = {
    taskKind = "pokemon-picture-repeated-vanish-transition",
    taskContext = "pokemon-picture",
    parameters = {
      toggleCount = { min = 0, max = 0xFFFFFFFF },
      intervalTicks = { min = 0, max = 0xFFFFFFFF },
    },
  },
  ["battle-sprite-mosaic-transition"] = {
    taskKind = "battle-sprite-mosaic-transition",
    taskContext = "battle-sprite",
    parameters = {
      spriteContextSlot = { min = 0, max = 4 },
      step = { min = -0x8000, max = 0x7FFF },
      initialHorizontal = { min = 0, max = 0xFFFFFFFF },
      initialVertical = { min = 0, max = 0xFFFFFFFF },
      durationTicks = { min = 1, max = 0xFFFFFFFF },
    },
  },
  ["battle-sprite-affine-appearance-transition"] = {
    taskKind = "battle-sprite-affine-appearance-transition",
    taskContext = "battle-sprite",
    parameters = {},
  },
  ["pokemon-picture-three-sprite-position-wave-transition"] = {
    taskKind = "pokemon-picture-three-sprite-position-wave-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-reciprocal-position-palette-transition"] = {
    taskKind = "pokemon-picture-reciprocal-position-palette-transition",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["pokemon-picture-palette-fade"] = {
    taskKind = "pokemon-picture-palette-fade",
    taskContext = "pokemon-picture",
    parameters = {},
  },
  ["battle-background-position-transition"] = {
    taskKind = "battle-background-blend-transition",
    taskContext = "battle-display",
    parameters = {
      offsetX = { min = -0x8000, max = 0x7FFF },
      offsetY = { min = -0x8000, max = 0x7FFF },
      ticksPerStep = { min = -0x8000, max = 0x7FFF },
      steps = { min = -0x8000, max = 0x7FFF },
      pictureSets = {
        type = "enum-array",
        minLength = 0,
        maxLength = 4,
        values = PICTURE_SETS,
      },
      pictureAttributeOffset = { type = "boolean" },
      managedSpriteOffset = { type = "boolean" },
      backgroundPositionEnabled = { type = "boolean" },
    },
  },
  ["pokemon-picture-offset-transition"] = {
    taskKind = "pokemon-picture-position-offset-transition",
    taskContext = "pokemon-picture",
    requiresBattlerTopology = true,
    parameters = {
      pictureTarget = { type = "enum", values = PICTURE_SETS },
      durationTicks = { min = -0x8000, max = 0x7FFF },
      offsetX = { min = -0x8000, max = 0x7FFF },
      offsetY = { min = -0x8000, max = 0x7FFF },
    },
  },
  ["managed-sprite-frame-loop"] = {
    taskKind = "managed-sprite-draw-loop",
    taskContext = "sprite-system",
    parameters = { frameTicks = { min = 1, max = 0xFFFFFFFF } },
  },
  ["battle-particle-emitter-battler-path"] = {
    taskKind = "battle-particle-emitter-battler-path",
    taskContext = "battle-particle-emitter",
    requiresBattlerTopology = true,
    parameters = {
      emitterSlot = { min = 0, max = 70 },
      offsetX = { min = -0x8000, max = 0x7FFF },
      offsetY = { min = -0x8000, max = 0x7FFF },
      delayTicks = { min = -0x8000, max = 0x7FFF },
      durationTicks = { min = -0x8000, max = 0x7FFF },
      pairOrder = { type = "enum", values = BATTLER_PAIR_ORDERS },
      startFrame = { min = 0, max = 0xFFFF },
      endFrame = { min = 0, max = 0xFF },
      wave = { type = "boolean" },
    },
  },
  ["battle-particle-emitter-curved-battler-path"] = {
    taskKind = "battle-particle-emitter-curved-battler-path",
    taskContext = "battle-particle-emitter",
    parameters = {
      emitterContextSlot = { min = 0, max = 9 },
      horizontalOffset = { min = -0x8000, max = 0x7FFF },
      verticalOffset = { min = -0x8000, max = 0x7FFF },
      durationTicks = { min = -0x8000, max = 0x7FFF },
      curveControl = { min = -0x8000, max = 0x7FFF },
      curveScale = { min = -0x80000000, max = 0x7FFFFFFF },
      battlerOrder = { type = "enum", values = BATTLER_PAIR_ORDERS },
      initialInterpolationSteps = { min = 0, max = 0xFFFF },
      completionLimit = { min = 1, max = 0xFFFF },
      sinusoidalOffset = { type = "boolean" },
    },
  },
  ["battle-particle-emitter-battler-vertical-path"] = {
    taskKind = "battle-particle-emitter-battler-vertical-path",
    taskContext = "battle-particle-emitter",
    requiresBattlerTopology = true,
    parameters = {
      emitterSlot = { min = 0, max = 15 },
      battler = { type = "enum", values = { attacker = true, target = true } },
      highPosition = { type = "enum", values = { start = true, ["end"] = true } },
      durationTicks = { min = 1, max = 0xFFFF },
      delayTicks = { min = -0x8000, max = 0x7FFF },
      startFrame = { min = 0, max = 0xFFFF },
      endFrame = { min = 1, max = 0xFFFF },
    },
  },
  ["battle-particle-emitter-battler-sine-motion"] = {
    taskKind = "battle-particle-emitter-battler-sine-motion",
    taskContext = "battle-particle-emitter",
    requiresBattlerTopology = true,
    parameters = {
      emitterSlot = { min = 0, max = 15 },
      particleSystemSlot = { min = 0, max = 15 },
      battler = { type = "enum", values = { attacker = true, target = true } },
      horizontalStartAngleDegrees = { min = -0x80000000, max = 0x7FFFFFFF },
      horizontalEndAngleDegrees = { min = -0x80000000, max = 0x7FFFFFFF },
      verticalStartAngleDegrees = { min = -0x80000000, max = 0x7FFFFFFF },
      verticalEndAngleDegrees = { min = -0x80000000, max = 0x7FFFFFFF },
      horizontalAmplitude = { min = -0x80000000, max = 0x7FFFFFFF },
      verticalAmplitude = { min = -0x80000000, max = 0x7FFFFFFF },
      durationTicks = { min = 1, max = 0x7FFFFFFF },
    },
  },
}

local RESOURCE_KEY_SLOTS = {
  character = true,
  palette = true,
  cell = true,
  animation = true,
  multiCell = true,
  multiAnimation = true,
  screen = true,
  screenDefault = true,
  screenAlternate = true,
  screenBattlerClassFour = true,
  screenContextFlag = true,
  template = true,
  stripeGraphic0Char = true,
  stripeGraphic0Palette = true,
  stripeGraphic0Screen = true,
  stripeGraphic1Char = true,
  stripeGraphic1Palette = true,
  stripeGraphic1Screen = true,
  stripeGraphic2Char = true,
  stripeGraphic2Palette = true,
  stripeGraphic2Screen = true,
  stripeGraphic3Char = true,
  stripeGraphic3Palette = true,
  stripeGraphic3Screen = true,
}

local SPRITE_EFFECT_MODES = {
  ["first-battler-class-priority-gate"] = true,
  ["second-battler-class-priority-forward"] = true,
  ["first-battler-class-priority-alternate"] = true,
  ["second-battler-class-priority-reverse"] = true,
  ["retain-source-draw-state"] = true,
}

local TASK_INPUT_RULES = {
  ["helper-equals-one-then-side-class-equals-three-else-first"] = true,
}

local COUNTER_WAIT_CURSOR_RULE = "pending-redispatch-current-opcode; zero-advances-past-current-opcode"
local SUBPROGRAM_CALL_CURSOR_RULE = "call-first-free-subprogram-slot; all-slots-busy-redispatch-count-word"

local CURSOR_RULES = {
  [COUNTER_WAIT_CURSOR_RULE] = true,
  ["advance-when-phase-matches"] = true,
  ["advance-when-sound-finishes"] = true,
  ["advance-when-effects-finish"] = true,
  ["advance-when-confirm-input-matches"] = true,
  ["invoke-assert-service; redispatch-current-word-if-it-returns"] = true,
  ["leave-on-finished-cry; otherwise-consume-stop-word"] = true,
  ["advance-to-body-when-loop-slot-free; otherwise-redispatch-count-word"] = true,
  ["rewind-to-active-loop-body-until-count"] = true,
  [SUBPROGRAM_CALL_CURSOR_RULE] = true,
  ["return-to-active-subprogram-slot"] = true,
}

local MAX_PARTICLE_SYSTEM_INDEX = 15
local MAX_PARTICLE_EMITTER_ORDINAL = 255

-- Every attacker/target position pair a position-pair emitter map covers.
local POSITION_PAIRS = {}
local POSITION_PAIR_SET = {}
for _, attacker in ipairs(BATTLER_POSITION_KEYS) do
  for _, target in ipairs(BATTLER_POSITION_KEYS) do
    local pairKey = attacker .. "/" .. target
    POSITION_PAIRS[#POSITION_PAIRS + 1] = pairKey
    POSITION_PAIR_SET[pairKey] = true
  end
end

-- Producer identities that never reach runtime records at any depth.
local NATIVE_KEYS = {
  memberId = true,
  fileId = true,
  narcId = true,
  armAddress = true,
  callbackAddress = true,
  opcodeIndex = true,
  nativeOpcode = true,
}

-- Instruction fields validate by kind wherever an operation declares them:
-- one-based instruction targets, non-empty strings, and closed vocabularies.
local TARGET_FIELDS = { "target", "branchTarget", "alternateTarget", "resumeTarget", "returnTarget" }

local STRING_FIELDS = {
  "callback",
  "sound",
  "taskKind",
  "taskInputRule",
  "taskStartRule",
  "resource",
  "updateKind",
  "mode",
  "runtimeSelection",
  "battlerTarget",
  "actionProfile",
  "taskContext",
}

-- Native pan sweeps: PanSweepSE converts its endpoints and derives the
-- step direction, PanSweepSERaw keeps every pan, PanSweepSEConverted
-- converts endpoints and step alike.
local PAN_CONVERSIONS = { ["converted-step"] = true, raw = true, converted = true }

local ENUM_FIELDS = {
  { name = "cursorRule", values = CURSOR_RULES },
  { name = "taskKind", values = TASK_KINDS },
  { name = "taskContext", values = TASK_CONTEXTS },
  { name = "mode", values = SPRITE_EFFECT_MODES },
  { name = "runtimeSelection", values = RUNTIME_SELECTIONS },
  { name = "battlerTarget", values = BATTLER_TARGETS },
  { name = "actionProfile", values = PARTICLE_ACTION_PROFILES },
  { name = "taskInputRule", values = TASK_INPUT_RULES },
  { name = "taskStartRule", values = TASK_START_RULES },
  { name = "panConversion", values = PAN_CONVERSIONS },
}

local SIDE_MASK_BRANCH_FIELDS = { sideMask = true, otherwise = true, target = true }
local WEATHER_BRANCH_FIELDS = { condition = true, target = true }
local WEATHER_CONDITIONS = {
  clear = true,
  rain = true,
  sand = true,
  sun = true,
  hail = true,
  other = true,
}
local MOVE_POWER_PROFILE_FIELDS = { movePower = true, profile = true }
local NO_PARAMETERS = {}

local function checkInt(value, context, code, field)
  SchemaCheck.checkInteger(value, context, code, field, 0, nil)
end

local function checkString(value, context, code, field)
  SchemaCheck.checkNonEmptyString(value, context, code, field)
end

local fail = SchemaCheck.fail

local function checkNoNativeKeys(value, context, code, field)
  if type(value) ~= "table" then
    return
  end
  for key, nested in pairs(value) do
    local text = tostring(key)
    if NATIVE_KEYS[text] then
      fail(code, field .. " leaks source detail '" .. text .. "'", context)
    end
    checkNoNativeKeys(nested, context, code, field .. "." .. text)
  end
end

local function checkTaskKinds(taskKinds, context, code, field)
  if not Validate.isArray(taskKinds) then
    fail(code, field .. " must carry its task kinds in order", context)
  end
  for index, kind in ipairs(taskKinds) do
    checkString(kind, context, code, field .. "[" .. index .. "]")
  end
end

local function checkEnumArray(value, values, context, code, path)
  if not Validate.isArray(value) then
    fail(code, path .. " must be an array", context)
  end
  for index, item in ipairs(value) do
    if type(item) ~= "string" or values[item] ~= true then
      fail(code, path .. "[" .. index .. "] is unknown", context)
    end
  end
end

-- `keys` carries exactly the `required` slots plus any `optional` ones.
local function checkSlotClosure(keys, required, optional, noun, context, code, path)
  local expected = {}
  for _, slot in ipairs(required) do
    expected[slot] = true
  end
  for slot in pairs(keys) do
    if not expected[slot] and not (optional ~= nil and optional[slot]) then
      fail(code, path .. " has an unexpected " .. noun, context)
    end
  end
  for _, slot in ipairs(required) do
    if keys[slot] == nil then
      fail(code, path .. " is missing " .. noun .. " " .. slot, context)
    end
  end
end

local function checkMovePowerProfileMap(value, context, code, path)
  if not Validate.isArray(value) or #value ~= #MOVE_POWER_PROFILE_MAP then
    fail(code, path .. " must contain the six source move-power cases", context)
  end
  for index, expected in ipairs(MOVE_POWER_PROFILE_MAP) do
    local case = value[index]
    SchemaCheck.checkRecord(case, MOVE_POWER_PROFILE_FIELDS, context, code, path)
    SchemaCheck.checkInteger(case.movePower, context, code, path .. "[" .. index .. "].movePower")
    SchemaCheck.checkInteger(case.profile, context, code, path .. "[" .. index .. "].profile")
    if case.movePower ~= expected.movePower or case.profile ~= expected.profile then
      fail(code, path .. " does not match the source move-power profile table", context)
    end
  end
end

-- One named task parameter against its declaration: a typed value, or an
-- integer within its source range when the declaration names no type.
local function checkParameter(declaration, value, context, code, path)
  local kind = declaration.type
  if kind == "boolean" then
    if type(value) ~= "boolean" then
      fail(code, path .. " must be boolean", context)
    end
  elseif kind == "enum" then
    if type(value) ~= "string" or declaration.values[value] ~= true then
      fail(code, path .. " is unknown", context)
    end
  elseif kind == "enum-array" then
    if Validate.isArray(value) and (#value < declaration.minLength or #value > declaration.maxLength) then
      fail(code, path .. " has an invalid length", context)
    end
    checkEnumArray(value, declaration.values, context, code, path)
  elseif kind == "move-power-profile-map" then
    checkMovePowerProfileMap(value, context, code, path)
  else
    SchemaCheck.checkInteger(value, context, code, path)
    if value < declaration.min or value > declaration.max then
      fail(code, path .. " is outside its source range", context)
    end
  end
end

-- A closed parameter record: every declared parameter, and nothing else.
local function checkParameters(parameters, declarations, context, code, field)
  if type(parameters) ~= "table" then
    fail(code, field .. ".parameters must be a record", context)
    return
  end
  for name, value in pairs(parameters) do
    local declaration = declarations[name]
    if declaration == nil then
      fail(code, field .. ".parameters has an unknown field " .. tostring(name), context)
      return
    end
    checkParameter(declaration, value, context, code, field .. ".parameters." .. name)
  end
  for name in pairs(declarations) do
    if parameters[name] == nil then
      fail(code, field .. ".parameters omitted " .. name, context)
    end
  end
end

local function checkCallbackInvocation(instruction, context, code, field)
  local profile = ANIMATION_CALLBACKS[instruction.callback]
  if profile == nil then
    fail(code, field .. ".callback is unknown", context)
    return
  end
  if
    instruction.taskKind ~= profile.taskKind
    or instruction.taskContext ~= profile.taskContext
    or instruction.battlerTarget ~= profile.battlerTarget
  then
    fail(code, field .. " has callback semantics that do not match its source profile", context)
  end
  if instruction.runtimeSelection ~= profile.runtimeSelection then
    fail(code, field .. ".runtimeSelection does not match its source callback profile", context)
  end
  if profile.resourceSlots ~= nil then
    if type(instruction.resourceKeys) ~= "table" then
      fail(code, field .. ".resourceKeys must contain the callback's selected resources", context)
      return
    end
    checkSlotClosure(
      instruction.resourceKeys,
      profile.resourceSlots,
      nil,
      "callback resource slot",
      context,
      code,
      field .. ".resourceKeys"
    )
  elseif instruction.resourceKeys ~= nil then
    fail(code, field .. ".resourceKeys are not declared by this callback profile", context)
  end
  if instruction.args ~= nil then
    if not Validate.isArray(instruction.args) or #instruction.args > 10 then
      fail(code, field .. ".args carries at most ten source animation arguments", context)
    else
      for index, value in ipairs(instruction.args) do
        SchemaCheck.checkInteger(value, context, code, field .. ".args[" .. index .. "]")
      end
    end
  end
  checkParameters(instruction.parameters, profile.parameters, context, code, field)
end

local function checkVisualTask(instruction, context, code, field)
  local isSwitch = instruction.taskKind == "battle-background-resource-load"
    or instruction.taskKind == "battle-presentation-resource-cleanup"
  if isSwitch then
    local func = instruction.switchFunc
    if type(func) ~= "number" or func % 1 ~= 0 or func < 0 or func > 5 then
      fail(code, field .. ".switchFunc must be an integer background switch function in 0..5", context)
    end
    for _, name in ipairs({ "switchFadeWait", "restoreFadeWait" }) do
      local wait = instruction[name]
      if wait ~= nil and (type(wait) ~= "number" or wait % 1 ~= 0) then
        fail(code, field .. "." .. name .. " must be an integer fade wait", context)
      end
    end
    local cycle = instruction.paletteCycle
    if cycle ~= nil then
      if type(cycle) ~= "table" or #cycle < 1 then
        fail(code, field .. ".paletteCycle must be a non-empty step array", context)
      else
        for stepIndex, step in ipairs(cycle) do
          local colors = type(step) == "table" and step.colors or nil
          if
            type(step) ~= "table"
            or type(step.offset) ~= "number"
            or step.offset % 1 ~= 0
            or type(step.duration) ~= "number"
            or step.duration % 1 ~= 0
            or type(colors) ~= "table"
            or #colors ~= 16
          then
            fail(
              code,
              field .. ".paletteCycle[" .. stepIndex .. "] must carry an offset, a duration, and sixteen colors",
              context
            )
          else
            for colorIndex, color in ipairs(colors) do
              if
                type(color) ~= "table"
                or type(color.r) ~= "number"
                or color.r % 1 ~= 0
                or color.r < 0
                or color.r > 255
                or type(color.g) ~= "number"
                or color.g % 1 ~= 0
                or color.g < 0
                or color.g > 255
                or type(color.b) ~= "number"
                or color.b % 1 ~= 0
                or color.b < 0
                or color.b > 255
              then
                fail(
                  code,
                  field .. ".paletteCycle[" .. stepIndex .. "].colors[" .. colorIndex .. "] must carry byte channels",
                  context
                )
              end
            end
          end
        end
      end
    end
  end
  if instruction.taskKind == "battle-background-resource-load" and instruction.resourceKeys ~= nil then
    checkSlotClosure(
      instruction.resourceKeys,
      { "character", "palette", "screenDefault", "screenAlternate" },
      nil,
      "slot",
      context,
      code,
      field .. ".resourceKeys"
    )
  end
  if instruction.backgroundResourceSets ~= nil then
    if type(instruction.backgroundResourceSets) ~= "table" then
      fail(code, field .. ".backgroundResourceSets must be a record", context)
    else
      for name, resourceKeys in pairs(instruction.backgroundResourceSets) do
        if name ~= "player" and name ~= "enemy" and name ~= "contest" then
          fail(code, field .. ".backgroundResourceSets has an unknown side", context)
        elseif type(resourceKeys) ~= "table" then
          fail(code, field .. ".backgroundResourceSets." .. tostring(name) .. " must be a record", context)
        else
          checkSlotClosure(
            resourceKeys,
            { "character", "palette", "screenDefault", "screenAlternate" },
            nil,
            "slot",
            context,
            code,
            field .. ".backgroundResourceSets." .. tostring(name)
          )
        end
      end
    end
  end
end

local function checkBattlerSpriteSlot(instruction, context, code, field)
  if instruction.op == "create-pokemon-sprite" then
    SchemaCheck.checkInteger(instruction.spriteSlot, context, code, field .. ".spriteSlot", 0)
  elseif instruction.values ~= nil then
    SchemaCheck.checkInteger(instruction.values[1], context, code, field .. ".values[1]", 0)
  end
  if instruction.taskKind ~= "pokemon-battler-sprite-slot" then
    fail(code, field .. ".taskKind does not preserve the battler sprite slot operation", context)
  end
end

local function checkCounterWait(instruction, context, code, field)
  if instruction.cursorRule ~= COUNTER_WAIT_CURSOR_RULE then
    fail(code, field .. ".cursorRule does not preserve both counter wait paths", context)
  end
  if instruction.branchTarget == nil then
    fail(code, field .. ".branchTarget is required for the pending self-loop", context)
  end
end

local function checkSubprogramCall(instruction, context, code, field)
  if
    instruction.cursorRule ~= SUBPROGRAM_CALL_CURSOR_RULE
    or instruction.branchTarget == nil
    or instruction.returnTarget == nil
  then
    fail(code, field .. ".call-subprogram must preserve call, return, and saturation cursor paths", context)
  end
end

local function checkPictureVanished(instruction, context, code, field)
  if type(instruction.vanished) ~= "boolean" then
    fail(code, field .. ".vanished must be boolean", context)
  end
  checkEnumArray(instruction.pictureSets, PICTURE_SETS, context, code, field .. ".pictureSets")
end

-- Pan sweeps name their native conversion; the fixed-pan sound actions
-- carry none.
local function checkSoundAction(instruction, context, code, field)
  local sweep = instruction.taskKind == "positioned-sound-motion"
  if sweep ~= (instruction.panConversion ~= nil) then
    fail(code, field .. ".panConversion belongs to pan sweeps alone", context)
  end
end

local function checkConfiguredSprite(instruction, context, code, field)
  local expectedContext = CONFIGURED_SPRITE_TASK_CONTEXTS[instruction.taskKind]
  if expectedContext == nil or instruction.taskContext ~= expectedContext then
    fail(code, field .. " has a task context that does not match its configured sprite task", context)
  end
  local declarations = CONFIGURED_SPRITE_TASK_PARAMETERS[instruction.taskKind] or NO_PARAMETERS
  checkParameters(instruction.parameters, declarations, context, code, field)
end

local function isOrdinal(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= MAX_PARTICLE_EMITTER_ORDINAL
end

local function checkBattlerEffect(instruction, context, code, field)
  if instruction.resource == nil or instruction.systemIndex == nil then
    fail(code, field .. " requires a particle resource and system index", context)
  end
  SchemaCheck.checkInteger(
    instruction.systemIndex,
    context,
    code,
    field .. ".systemIndex",
    0,
    MAX_PARTICLE_SYSTEM_INDEX
  )
end

local function checkEmitterCases(emitterCases, context, code, field)
  if type(emitterCases) ~= "table" then
    fail(code, field .. ".emitterCases must be a record", context)
  end
  for pairKey, ordinal in pairs(emitterCases) do
    if not POSITION_PAIR_SET[pairKey] or (ordinal ~= "source-assert" and not isOrdinal(ordinal)) then
      fail(code, field .. ".emitterCases has an unknown position pair or invalid emitter ordinal", context)
    end
  end
  for _, pairKey in ipairs(POSITION_PAIRS) do
    if emitterCases[pairKey] == nil then
      fail(code, field .. ".emitterCases is missing position pair " .. pairKey, context)
    end
  end
end

-- A parameterized emitter creation joins a loaded particle system with
-- either one fixed emitter ordinal or a closed position-pair ordinal map
-- selected at runtime.
-- The twelve pair-transform profiles behind source callbacks 5..16 read
-- seven script axis triples plus one position triple at creation; the
-- from-script convergence/magnet profiles read one more target block.
local PAIR_TRANSFORM_PROFILES = {
  ["particle-emitter-position-pair-primary-primary"] = true,
  ["particle-emitter-position-pair-primary-secondary"] = true,
  ["particle-emitter-position-pair-primary-partner"] = true,
  ["particle-emitter-position-pair-primary-opponent"] = true,
  ["particle-emitter-position-pair-primary-opposing-partner"] = true,
  ["particle-emitter-position-pair-primary-active"] = true,
  ["particle-emitter-position-pair-secondary-primary"] = true,
  ["particle-emitter-position-pair-secondary-secondary"] = true,
  ["particle-emitter-position-pair-secondary-partner"] = true,
  ["particle-emitter-position-pair-secondary-opponent"] = true,
  ["particle-emitter-position-pair-secondary-opposing-partner"] = true,
  ["particle-emitter-position-pair-secondary-active"] = true,
}

local PAIR_SCRIPT_TARGET_PROFILES = {
  ["particle-emitter-position-pair-secondary-primary"] = true,
  ["particle-emitter-position-pair-secondary-active"] = true,
}

---@param instruction table<string, unknown> decoded battle animation instruction
---@param context table<string, unknown> validation context
---@param code string schema error code
---@param field string instruction path behind diagnostics
local function checkPairScriptVectors(instruction, context, code, field)
  local pair = PAIR_TRANSFORM_PROFILES[instruction.actionProfile] == true
  local function checkTriple(value, what)
    SchemaCheck.checkRecord(value, { x = true, y = true, z = true }, context, code, what)
    for _, name in ipairs({ "x", "y", "z" }) do
      SchemaCheck.checkInteger(value[name], context, code, what .. "." .. name, -0x80000000, 0x7FFFFFFF)
    end
  end
  if instruction.scriptVectors ~= nil then
    if not pair then
      fail(code, field .. " carries script vectors only for its pair-transform profiles", context)
      return
    end
    if not Validate.isArray(instruction.scriptVectors) or #instruction.scriptVectors ~= 7 then
      fail(code, field .. ".scriptVectors carries all seven source axis triples", context)
      return
    end
    for index, triple in ipairs(instruction.scriptVectors) do
      checkTriple(triple, field .. ".scriptVectors[" .. index .. "]")
    end
  elseif pair then
    fail(code, field .. " carries script vectors for pair-transform profiles", context)
    return
  end
  if instruction.scriptPosition ~= nil then
    if not pair then
      fail(code, field .. " carries a script position only for its pair-transform profiles", context)
      return
    end
    checkTriple(instruction.scriptPosition, field .. ".scriptPosition")
  elseif pair then
    fail(code, field .. " carries a script position for pair-transform profiles", context)
    return
  end
  local needsTarget = PAIR_SCRIPT_TARGET_PROFILES[instruction.actionProfile] == true
  if instruction.scriptTarget ~= nil then
    if not needsTarget then
      fail(code, field .. " carries a script target only for its from-script pair profiles", context)
      return
    end
    SchemaCheck.checkRecord(
      instruction.scriptTarget,
      { x = true, y = true, z = true, scaleKind = true },
      context,
      code,
      field .. ".scriptTarget"
    )
    for _, name in ipairs({ "x", "y", "z" }) do
      SchemaCheck.checkInteger(
        instruction.scriptTarget[name],
        context,
        code,
        field .. ".scriptTarget." .. name,
        -0x80000000,
        0x7FFFFFFF
      )
    end
    SchemaCheck.checkInteger(
      instruction.scriptTarget.scaleKind,
      context,
      code,
      field .. ".scriptTarget.scaleKind",
      0,
      0xFFFFFFFF
    )
  elseif needsTarget then
    fail(code, field .. " carries a script target for from-script pair profiles", context)
    return
  end
end

-- Trailer blocks behind the configured profile: battler-type offsets for
-- position modes 100/101, script camera angles for camera mode 2, and
-- one field block per meaningful flag in ascending mask order.
local CONFIGURED_FIELD_MASKS = { 2, 16, 32, 64, 128, 4096, 8192 }

---@param instruction table<string, unknown> decoded battle animation instruction
---@param context table<string, unknown> validation context
---@param code string schema error code
---@param field string instruction path behind diagnostics
local function checkConfiguredTrailers(instruction, context, code, field)
  local configuredProfile = "particle-emitter-battler-class-camera-position"
  local function checkOffsetBlock(value, what)
    SchemaCheck.checkRecord(value, { x = true, y = true, z = true, ignoreSide = true }, context, code, what)
    for _, name in ipairs({ "x", "y", "z" }) do
      SchemaCheck.checkInteger(value[name], context, code, what .. "." .. name, -0x80000000, 0x7FFFFFFF)
    end
    SchemaCheck.checkInteger(value.ignoreSide, context, code, what .. ".ignoreSide", 0, 1)
  end
  if instruction.typeOffsets ~= nil then
    if instruction.actionProfile ~= configuredProfile then
      fail(code, field .. " carries type offsets only for its configured profile", context)
      return
    end
    local positionMode = type(instruction.emitterConfig) == "table" and instruction.emitterConfig.positionMode or nil
    if positionMode ~= 100 and positionMode ~= 101 then
      fail(code, field .. " carries type offsets only for battler-type position modes", context)
      return
    end
    if not Validate.isArray(instruction.typeOffsets) or #instruction.typeOffsets ~= 6 then
      fail(code, field .. ".typeOffsets carries one block per battler type", context)
      return
    end
    for index, block in ipairs(instruction.typeOffsets) do
      checkOffsetBlock(block, field .. ".typeOffsets[" .. index .. "]")
    end
  elseif
    instruction.actionProfile == configuredProfile
    and type(instruction.emitterConfig) == "table"
    and (instruction.emitterConfig.positionMode == 100 or instruction.emitterConfig.positionMode == 101)
  then
    fail(code, field .. " carries type offsets for battler-type position modes", context)
    return
  end
  if instruction.cameraAngles ~= nil then
    if instruction.actionProfile ~= configuredProfile then
      fail(code, field .. " carries camera angles only for its configured profile", context)
      return
    end
    local cameraMode = type(instruction.emitterConfig) == "table" and instruction.emitterConfig.cameraMode or nil
    if cameraMode ~= 2 then
      fail(code, field .. " carries camera angles only for its script-driven camera mode", context)
      return
    end
    SchemaCheck.checkRecord(
      instruction.cameraAngles,
      { x = true, y = true, z = true },
      context,
      code,
      field .. ".cameraAngles"
    )
    for _, name in ipairs({ "x", "y", "z" }) do
      SchemaCheck.checkInteger(
        instruction.cameraAngles[name],
        context,
        code,
        field .. ".cameraAngles." .. name,
        0,
        0xFFFFFFFF
      )
    end
  elseif
    instruction.actionProfile == configuredProfile
    and type(instruction.emitterConfig) == "table"
    and instruction.emitterConfig.cameraMode == 2
  then
    fail(code, field .. " carries camera angles for its script-driven camera mode", context)
    return
  end
  if instruction.fieldScripts ~= nil then
    if instruction.actionProfile ~= configuredProfile then
      fail(code, field .. " carries field blocks only for its configured profile", context)
      return
    end
    if not Validate.isArray(instruction.fieldScripts) then
      fail(code, field .. ".fieldScripts carries one block per meaningful flag", context)
      return
    end
    local config = instruction.emitterConfig
    local expected = {}
    if type(config) == "table" and type(config.flags) == "number" then
      for _, mask in ipairs(CONFIGURED_FIELD_MASKS) do
        if math.floor(config.flags / mask) % 2 == 1 then
          expected[#expected + 1] = mask
        end
      end
    end
    if #instruction.fieldScripts ~= #expected then
      fail(code, field .. ".fieldScripts carries one block per meaningful flag", context)
      return
    end
    for index, block in ipairs(instruction.fieldScripts) do
      local at = field .. ".fieldScripts[" .. index .. "]"
      SchemaCheck.checkRecord(
        block,
        { mask = true, mode = true, ignoreSide = true, x = true, y = true, z = true },
        context,
        code,
        at
      )
      if block.mask ~= expected[index] then
        fail(code, at .. ".mask follows ascending source mask order", context)
        return
      end
      SchemaCheck.checkInteger(block.mode, context, code, at .. ".mode", 0, 0xFFFFFFFF)
      SchemaCheck.checkInteger(block.ignoreSide, context, code, at .. ".ignoreSide", 0, 1)
      for _, name in ipairs({ "x", "y", "z" }) do
        SchemaCheck.checkInteger(block[name], context, code, at .. "." .. name, -0x80000000, 0x7FFFFFFF)
      end
    end
  elseif
    instruction.actionProfile == configuredProfile
    and type(instruction.emitterConfig) == "table"
    and type(instruction.emitterConfig.flags) == "number"
  then
    for _, mask in ipairs(CONFIGURED_FIELD_MASKS) do
      if math.floor(instruction.emitterConfig.flags / mask) % 2 == 1 then
        fail(code, field .. ".fieldScripts carries one block per meaningful flag", context)
        return
      end
    end
  end
end

local function checkParameterizedBattlerEffect(instruction, context, code, field)
  local emitter = instruction.emitter
  local continuationSlot = instruction.continuationSlot
  if continuationSlot ~= nil then
    SchemaCheck.checkInteger(continuationSlot, context, code, field .. ".continuationSlot")
    if continuationSlot < 0 or continuationSlot > MAX_PARTICLE_CONTINUATION_SLOT then
      fail(code, field .. ".continuationSlot is outside the 71-slot particle continuation table", context)
    end
  end
  if instruction.actionProfile == nil or instruction.systemIndex == nil then
    fail(code, field .. " requires a semantic action profile and system index", context)
  end
  SchemaCheck.checkInteger(
    instruction.systemIndex,
    context,
    code,
    field .. ".systemIndex",
    0,
    MAX_PARTICLE_SYSTEM_INDEX
  )
  if emitter ~= nil then
    if not isOrdinal(emitter) then
      fail(code, field .. ".emitter must be a source emitter ordinal", context)
    end
    if instruction.emitterCases ~= nil or instruction.runtimeSelection ~= nil then
      fail(code, field .. " fixed emitter cannot carry position-pair emitter cases", context)
    end
  elseif
    instruction.emitterCases == nil
    or instruction.runtimeSelection ~= "battler-particle-position-pair"
    or continuationSlot ~= nil
  then
    fail(code, field .. " requires a fixed emitter or a position-pair emitter map", context)
  end
  if instruction.emitterCases ~= nil then
    checkEmitterCases(instruction.emitterCases, context, code, field)
  end
  -- The configure-from-script profile reads its six script words at
  -- dispatch; no other profile carries config words. Position modes
  -- that add a script offset read a second trailer at dispatch; only
  -- those modes carry an offset block, and they always do.
  local offsetModes = { [3] = true, [4] = true, [5] = true, [12] = true, [13] = true }
  local configuredProfile = "particle-emitter-battler-class-camera-position"
  if instruction.actionProfile == configuredProfile then
    local config = instruction.emitterConfig
    if type(config) ~= "table" then
      fail(code, field .. " configures its emitter from six script words", context)
      return
    end
    SchemaCheck.checkRecord(config, {
      zMode = true,
      battlerOrder = true,
      positionMode = true,
      axisMode = true,
      flags = true,
      cameraMode = true,
    }, context, code, field .. ".emitterConfig")
    for _, name in ipairs({ "zMode", "battlerOrder", "positionMode", "axisMode", "flags", "cameraMode" }) do
      SchemaCheck.checkInteger(config[name], context, code, field .. ".emitterConfig." .. name, 0, 0xFFFFFFFF)
    end
  elseif instruction.emitterConfig ~= nil then
    fail(code, field .. " carries emitter config only for its configured profile", context)
  end
  local needsOffset = type(instruction.emitterConfig) == "table"
    and offsetModes[instruction.emitterConfig.positionMode] == true
  if instruction.emitterOffset ~= nil then
    if instruction.actionProfile ~= configuredProfile then
      fail(code, field .. " carries an offset block only for its configured profile", context)
      return
    end
    if not needsOffset then
      fail(code, field .. " carries an offset block only for offset position modes", context)
      return
    end
    SchemaCheck.checkRecord(instruction.emitterOffset, {
      x = true,
      y = true,
      z = true,
      ignoreSide = true,
    }, context, code, field .. ".emitterOffset")
    for _, name in ipairs({ "x", "y", "z" }) do
      SchemaCheck.checkInteger(
        instruction.emitterOffset[name],
        context,
        code,
        field .. ".emitterOffset." .. name,
        -0x80000000,
        0x7FFFFFFF
      )
    end
    SchemaCheck.checkInteger(
      instruction.emitterOffset.ignoreSide,
      context,
      code,
      field .. ".emitterOffset.ignoreSide",
      0,
      1
    )
  elseif needsOffset then
    fail(code, field .. " carries an offset block for offset position modes", context)
    return
  end
  checkConfiguredTrailers(instruction, context, code, field)
  checkPairScriptVectors(instruction, context, code, field)
end

local function checkSideMaskBranches(instruction, context, code, field)
  local branchCases = instruction.branchCases
  if branchCases == nil then
    return
  end
  if not Validate.isArray(branchCases) then
    fail(code, field .. ".branchCases must be an array", context)
  end
  for index, branchCase in ipairs(branchCases) do
    local branchField = field .. ".branchCases[" .. index .. "]"
    SchemaCheck.checkRecord(branchCase, SIDE_MASK_BRANCH_FIELDS, context, code, branchField)
    local hasMask = branchCase.sideMask ~= nil
    local hasOtherwise = branchCase.otherwise == true
    if hasMask == hasOtherwise then
      fail(code, branchField .. " must have one condition", context)
    end
    if hasMask then
      checkInt(branchCase.sideMask, context, code, branchField .. ".sideMask")
    end
    if branchCase.otherwise ~= nil and not hasOtherwise then
      fail(code, branchField .. ".otherwise must be true", context)
    end
    checkInt(branchCase.target, context, code, branchField .. ".target")
  end
end

local function checkWeatherBranches(instruction, context, code, field)
  local branchCases = instruction.branchCases
  if branchCases == nil then
    return
  end
  if not Validate.isArray(branchCases) then
    fail(code, field .. ".branchCases must be an array", context)
  end
  if #branchCases ~= 6 then
    fail(code, field .. ".branchCases must carry all six weather selections", context)
  end
  for index, branchCase in ipairs(branchCases) do
    local branchField = field .. ".branchCases[" .. index .. "]"
    SchemaCheck.checkRecord(branchCase, WEATHER_BRANCH_FIELDS, context, code, branchField)
    if WEATHER_CONDITIONS[branchCase.condition] ~= true then
      fail(code, branchField .. ".condition must name its weather selection", context)
    end
    checkInt(branchCase.target, context, code, branchField .. ".target")
  end
end

---@alias BattleAnimationInstructionCheck fun(instruction: table<string, unknown>, context: table<string, unknown>, code: string, field: string)

-- One closed operation. `values` is its required operand count, or true for
-- any count; `fields` lists the optional fields it may carry; `resourceSlots`
-- are the resource roles it requires, plus any `optionalResourceSlots`; and
-- `check` holds rules spanning several of its fields.
---@class BattleAnimationOperation
---@field values integer|true|nil
---@field fields string[]?
---@field resourceSlots string[]?
---@field optionalResourceSlots table<string, true>?
---@field check BattleAnimationInstructionCheck?

---@type table<string, BattleAnimationOperation>
local OPERATIONS = {
  ["interpreter-wait"] = { values = 1 },
  ["play-sound"] = { fields = { "sound" } },
  noop = {},
  ["set-blend-alpha"] = { values = 2 },
  ["reset-blend-alpha"] = {},
  ["set-parameter"] = { values = 2 },
  ["set-background-component"] = { values = 2 },
  ["skip-words"] = { fields = { "target" } },
  ["clear-background-plane"] = { values = 1 },
  ["stop-sound"] = { fields = { "sound" } },
  ["replace-parameters-and-call"] = { values = true, fields = { "callback" } },
  ["invoke-battle-animation-callback"] = {
    fields = {
      "callback",
      "taskKind",
      "taskContext",
      "battlerTarget",
      "parameters",
      "resourceKeys",
      "runtimeSelection",
      "args",
    },
    check = checkCallbackInvocation,
  },
  ["grayscale-main-background-fade-buffer"] = {},
  ["restore-main-background-from-grayscale"] = {},
  ["set-pokemon-picture-vanished"] = { fields = { "pictureSets", "vanished" }, check = checkPictureVanished },
  ["delete-managed-sprite"] = {
    values = 1,
    fields = { "taskKind" },
    check = checkBattlerSpriteSlot,
  },
  ["clear-parameters"] = {},
  ["create-sprite-manager"] = { values = 8 },
  ["dispose-sprite-manager"] = { values = 1 },
  ["set-managed-sprite-draw-flag"] = { values = 2 },
  ["clear-effect-slot"] = { values = 1 },
  ["start-brightness-transition"] = { values = 1 },
  ["wait-interpreter-counter"] = { fields = { "cursorRule", "branchTarget" }, check = checkCounterWait },
  ["source-assertion"] = { fields = { "target", "cursorRule" } },
  ["reserve-loop-slot"] = { values = true, fields = { "branchTarget", "resumeTarget", "cursorRule" } },
  ["advance-loop-slot"] = { fields = { "cursorRule" } },
  ["reset-battle-presentation"] = { fields = { "target" } },
  ["call-subprogram"] = {
    fields = { "branchTarget", "cursorRule", "returnTarget" },
    check = checkSubprogramCall,
  },
  ["return-subprogram"] = { fields = { "cursorRule" } },
  ["branch-on-battle-field"] = { values = true, fields = { "branchTarget" } },
  ["branch-on-parameter"] = { values = true, fields = { "branchTarget" } },
  ["start-visual-task"] = {
    values = true,
    fields = {
      "taskKind",
      "resourceKeys",
      "runtimeSelection",
      "backgroundResourceSets",
      "switchFunc",
      "switchFadeWait",
      "restoreFadeWait",
      "paletteCycle",
    },
    check = checkVisualTask,
  },
  ["wait-for-battle-phase"] = { values = 1, fields = { "cursorRule" } },
  ["load-battle-background"] = {
    fields = { "runtimeSelection" },
    resourceSlots = { "character", "palette", "screenDefault", "screenAlternate" },
  },
  ["play-positioned-sound"] = { values = true, fields = { "sound" } },
  ["set-effect-pan"] = { values = 1 },
  ["submit-sound-action"] = {
    values = true,
    fields = { "sound", "taskKind", "panConversion" },
    check = checkSoundAction,
  },
  ["submit-battle-action"] = { values = true, fields = { "taskKind" } },
  ["branch-on-interpreter-state"] = { values = true, fields = { "branchTarget", "alternateTarget" } },
  ["show-pokemon-picture"] = { values = true, fields = { "taskKind" } },
  ["clear-pokemon-picture"] = { values = true },
  ["schedule-battle-task"] = { values = true, fields = { "taskKind", "taskInputRule" } },
  ["wait-for-sound"] = { values = 1, fields = { "cursorRule" } },
  ["branch-on-picture-state"] = { values = true, fields = { "branchTarget" } },
  ["create-battler-effect"] = {
    fields = { "systemIndex", "resource", "taskKind" },
    check = checkBattlerEffect,
  },
  ["create-parameterized-battler-effect"] = {
    fields = {
      "values",
      "taskKind",
      "actionProfile",
      "emitter",
      "emitterCases",
      "emitterConfig",
      "emitterOffset",
      "typeOffsets",
      "cameraAngles",
      "fieldScripts",
      "scriptVectors",
      "scriptPosition",
      "scriptTarget",
      "runtimeSelection",
      "systemIndex",
      "continuationSlot",
    },
    check = checkParameterizedBattlerEffect,
  },
  ["wait-for-battler-effects"] = { fields = { "cursorRule" } },
  ["start-battler-effect"] = { values = true, fields = { "taskKind" } },
  ["destroy-battler-effect"] = { values = true },
  ["create-managed-sprite-manager"] = {},
  ["load-managed-sprite-resources"] = {
    fields = { "runtimeSelection" },
    resourceSlots = { "character", "palette", "cell", "animation" },
  },
  ["create-pokemon-sprite"] = {
    values = 1,
    fields = { "taskKind", "spriteSlot", "runtimeSelection", "battlerTarget" },
    check = checkBattlerSpriteSlot,
  },
  ["dispose-shared-sprite-manager"] = {},
  ["destroy-effect-slot"] = { values = true },
  ["set-battler-state-byte"] = { values = 2 },
  ["set-battler-effect-byte"] = { values = 2 },
  ["play-cry"] = { values = true },
  ["wait-for-cry"] = { values = true, fields = { "cursorRule", "branchTarget", "alternateTarget" } },
  ["submit-presentation-layout"] = { values = true },
  ["submit-presentation-update"] = { values = true },
  ["branch-on-side-mask"] = { fields = { "branchCases" }, check = checkSideMaskBranches },
  ["branch-on-weather-condition"] = { fields = { "branchCases" }, check = checkWeatherBranches },
  ["branch-on-side-predicate"] = { values = true, fields = { "branchTarget", "alternateTarget" } },
  ["branch-on-side-equality"] = { values = true, fields = { "branchTarget", "alternateTarget" } },
  ["load-sprite-character"] = { values = 1, resourceSlots = { "character" } },
  ["load-sprite-palette"] = { values = 2, resourceSlots = { "palette" } },
  ["load-sprite-cell"] = { values = 1, resourceSlots = { "cell" } },
  ["load-sprite-animation"] = { values = 1, resourceSlots = { "animation" } },
  ["create-configured-sprite"] = {
    fields = { "parameters", "taskKind", "taskContext", "args" },
    resourceSlots = { "character", "palette", "cell", "animation" },
    optionalResourceSlots = { multiCell = true, multiAnimation = true },
    check = checkConfiguredSprite,
  },
  ["create-managed-sprite"] = {
    values = 2,
    resourceSlots = { "character", "palette", "cell", "animation" },
    optionalResourceSlots = { multiCell = true, multiAnimation = true },
  },
  ["set-sprite-draw-flag"] = { values = true },
  ["start-sprite-effect"] = { values = 2, fields = { "taskKind", "taskStartRule", "mode" } },
  ["clear-sprite-slot"] = { values = true },
  ["wait-for-confirm-input"] = { values = 1, fields = { "cursorRule" } },
  ["branch-on-battle-flag"] = { values = true, fields = { "branchTarget", "alternateTarget" } },
}

-- Each operation's closed record shape, derived once from its declaration.
---@type table<string, table<string, true>>
local INSTRUCTION_FIELDS = {}
for op, definition in pairs(OPERATIONS) do
  local allowed = { op = true }
  if definition.values ~= nil then
    allowed.values = true
  end
  if definition.resourceSlots ~= nil then
    allowed.resourceKeys = true
  end
  for _, name in ipairs(definition.fields or {}) do
    allowed[name] = true
  end
  INSTRUCTION_FIELDS[op] = allowed
end

local function checkValues(values, count, context, code, path)
  if not Validate.isArray(values) then
    fail(code, path .. " must be an array", context)
    return
  end
  if type(count) == "number" and #values ~= count then
    fail(code, path .. " has the wrong number of operands", context)
  end
  for index, value in ipairs(values) do
    SchemaCheck.checkInteger(value, context, code, path .. "[" .. index .. "]")
  end
end

local function checkResourceKeys(instruction, definition, context, code, field)
  local resourceKeys = instruction.resourceKeys
  if resourceKeys == nil then
    if definition.resourceSlots ~= nil then
      fail(code, field .. ".resourceKeys is required for this operation", context)
    end
    return
  end
  if type(resourceKeys) ~= "table" then
    fail(code, field .. ".resourceKeys must be a record", context)
  end
  for slot, resourceKey in pairs(resourceKeys) do
    if not RESOURCE_KEY_SLOTS[slot] then
      fail(code, field .. ".resourceKeys has an unknown slot", context)
    end
    checkString(resourceKey, context, code, field .. ".resourceKeys." .. slot)
  end
  if definition.resourceSlots ~= nil then
    checkSlotClosure(
      resourceKeys,
      definition.resourceSlots,
      definition.optionalResourceSlots,
      "slot",
      context,
      code,
      field .. ".resourceKeys"
    )
  end
end

local function checkInstruction(instruction, context, code, field)
  if type(instruction) ~= "table" then
    fail(code, field .. " must be a record", context)
  end
  local definition = OPERATIONS[instruction.op]
  if definition == nil then
    fail(code, field .. " carries an unknown operation: " .. tostring(instruction.op), context)
    return
  end
  SchemaCheck.checkRecord(instruction, INSTRUCTION_FIELDS[instruction.op], context, code, field)
  if definition.values ~= nil or instruction.values ~= nil then
    checkValues(instruction.values, definition.values, context, code, field .. ".values")
  end
  for _, name in ipairs(TARGET_FIELDS) do
    if instruction[name] ~= nil then
      SchemaCheck.checkInteger(instruction[name], context, code, field .. "." .. name, 1)
    end
  end
  for _, name in ipairs(STRING_FIELDS) do
    if instruction[name] ~= nil then
      checkString(instruction[name], context, code, field .. "." .. name)
    end
  end
  for _, enum in ipairs(ENUM_FIELDS) do
    local value = instruction[enum.name]
    if value ~= nil and not enum.values[value] then
      fail(code, field .. "." .. enum.name .. " is unknown", context)
    end
  end
  checkNoNativeKeys(instruction, context, code, field)
  if definition.check ~= nil then
    definition.check(instruction, context, code, field)
  end
  checkResourceKeys(instruction, definition, context, code, field)
end

local function checkProgram(program, context, code, field)
  SchemaCheck.checkRecord(
    program,
    { entry = true, instructions = true, subprograms = true, taskKinds = true },
    context,
    code,
    field
  )
  checkString(program.entry, context, code, field .. ".entry")
  if not Validate.isArray(program.instructions) or #program.instructions == 0 then
    fail(code, field .. " must carry its instructions in order", context)
  end
  for index, instruction in ipairs(program.instructions) do
    checkInstruction(instruction, context, code, field .. ".instructions[" .. index .. "]")
    if instruction.op == "wait-interpreter-counter" and instruction.branchTarget ~= index then
      fail(code, field .. ".instructions[" .. index .. "].branchTarget must target its pending self-loop", context)
    end
  end
  if type(program.subprograms) ~= "table" then
    fail(code, field .. " must carry its subprograms", context)
  end
  checkNoNativeKeys(program.subprograms, context, code, field .. ".subprograms")
  checkTaskKinds(program.taskKinds, context, code, field .. ".taskKinds")
end

local function checkDependencies(dependencies, context, code, field)
  if not Validate.isArray(dependencies) then
    fail(code, field .. " must carry its members", context)
  end
  local seen = {}
  for _, value in ipairs(dependencies) do
    checkString(value, context, code, field)
    if seen[value] then
      fail(code, field .. " carries a duplicate member " .. value, context)
    end
    seen[value] = true
  end
end

local function checkResources(resources, context, code, field)
  if type(resources) ~= "table" then
    fail(code, field .. " must be a record", context)
  end
  for key, descriptor in pairs(resources) do
    checkString(key, context, code, field .. " key")
    local entry = field .. "[" .. tostring(key) .. "]"
    if type(descriptor) ~= "table" then
      fail(code, entry .. " must be a record", context)
    end
    SchemaCheck.checkRecord(descriptor, { kind = true, payload = true, contentIdentity = true }, context, code, entry)
    if RESOURCE_KINDS[descriptor.kind] == nil then
      fail(code, entry .. " carries an unknown kind: " .. tostring(descriptor.kind), context)
    end
    checkString(descriptor.payload, context, code, entry .. ".payload")
    checkString(descriptor.contentIdentity, context, code, entry .. ".contentIdentity")
    if #descriptor.contentIdentity ~= 40 or string.match(descriptor.contentIdentity, "^[0-9a-f]+$") == nil then
      fail(code, entry .. ".contentIdentity must be a lowercase SHA-1 digest", context)
    end
    checkNoNativeKeys(descriptor, context, code, entry)
  end
end

local function checkDisplayPolicy(displayPolicy, context, code, field)
  SchemaCheck.checkRecord(displayPolicy, {
    suspendHealthbarUpdates = true,
    updateBattlerG3 = true,
  }, context, code, field)
  if type(displayPolicy.suspendHealthbarUpdates) ~= "boolean" then
    fail(code, field .. ".suspendHealthbarUpdates stays a boolean", context)
  end
  if type(displayPolicy.updateBattlerG3) ~= "boolean" then
    fail(code, field .. ".updateBattlerG3 stays a boolean", context)
  end
  checkNoNativeKeys(displayPolicy, context, code, field)
end

local function checkRequiredContext(requiredContext, context, code, field)
  if type(requiredContext) ~= "table" then
    fail(code, field .. " must be a record", context)
  end
  if requiredContext.battle ~= nil or requiredContext.field ~= nil then
    fail(code, field .. " never reaches battle or field objects", context)
  end
  for key, parameter in pairs(requiredContext) do
    local expectedType = REQUIRED_CONTEXT_FIELDS[key]
    if expectedType == nil then
      fail(code, field .. " carries an unknown context parameter " .. tostring(key), context)
    end
    SchemaCheck.checkRecord(parameter, { type = true }, context, code, field .. "." .. key)
    if parameter.type ~= expectedType then
      fail(code, field .. "." .. key .. " has the wrong context type", context)
    end
  end
  checkNoNativeKeys(requiredContext, context, code, field)
end

local function checkProgramResourceClosure(program, dependencies, resources, context, code)
  local expected = {}
  for _, key in ipairs(dependencies) do
    expected[key] = true
    if resources[key] == nil then
      fail(code, "effect dependency has no resource descriptor: " .. key, context)
    end
  end
  for key in pairs(resources) do
    if not expected[key] then
      fail(code, "effect resource is outside its dependency closure: " .. key, context)
    end
    expected[key] = nil
  end
  for key in pairs(expected) do
    fail(code, "effect resource dependency is missing: " .. key, context)
  end
  for index, instruction in ipairs(program.instructions) do
    local refs = {}
    -- Voices play through the shared audio cache by sequence symbol; the
    -- effect stages no private sound payload for them.
    if instruction.sound ~= nil and not tostring(instruction.sound):match("^SEQ_[%w_]+$") then
      fail(
        code,
        "instruction " .. index .. " names no shared sequence symbol: " .. tostring(instruction.sound),
        context
      )
    end
    if instruction.resource ~= nil then
      refs[#refs + 1] = instruction.resource
    end
    if
      instruction.op == "create-battler-effect"
      and instruction.resource ~= nil
      and resources[instruction.resource] ~= nil
      and resources[instruction.resource].kind ~= "particle"
    then
      fail(code, "instruction " .. index .. " references a resource that is not a particle archive", context)
    end
    if instruction.resourceKeys ~= nil then
      for _, key in pairs(instruction.resourceKeys) do
        refs[#refs + 1] = key
      end
    end
    for _, key in ipairs(refs) do
      if resources[key] == nil then
        fail(code, "instruction " .. index .. " references an unstaged resource: " .. key, context)
      end
    end
  end
end

-- True when `value` or any table nested in it satisfies `predicate`.
local function anyNested(value, predicate)
  if type(value) ~= "table" then
    return false
  end
  if predicate(value) then
    return true
  end
  for _, nested in pairs(value) do
    if anyNested(nested, predicate) then
      return true
    end
  end
  return false
end

local function invokesCallback(value)
  return value.op == "invoke-battle-animation-callback"
end

local function needsSpriteContextTable(value)
  if not invokesCallback(value) then
    return false
  end
  local profile = ANIMATION_CALLBACKS[value.callback]
  return value.parameters.spriteContextSlot ~= nil
    or value.parameters.oamModeSpriteSlots ~= nil
    or (profile ~= nil and profile.requiresSpriteContextTable == true)
end

local function needsBattlerTopology(value)
  if value.op == "set-pokemon-picture-vanished" then
    return true
  end
  if not invokesCallback(value) then
    return false
  end
  local profile = ANIMATION_CALLBACKS[value.callback]
  return value.parameters.pictureSets ~= nil or (profile ~= nil and profile.requiresBattlerTopology == true)
end

local function needsMovePower(value)
  if not invokesCallback(value) then
    return false
  end
  local profile = ANIMATION_CALLBACKS[value.callback]
  return profile ~= nil and profile.requiresMovePower == true
end

-- One closed effect artifact: its semantic key, the catalog generation it
-- was lowered against, one executable program, the closed dependency list,
-- the owned resource descriptors, and the typed context layout. Every
-- instruction is a tagged record; native dispatch identities never
-- validate and context never reaches battle or field objects.
function BattleAnimationSchema.assertEffect(effect)
  local context = {}
  SchemaCheck.checkRecord(effect, {
    schema = true,
    key = true,
    catalogIdentity = true,
    program = true,
    dependencies = true,
    resources = true,
    requiredContext = true,
    displayPolicy = true,
  }, context, CODE_EFFECT, "effect")
  if effect.schema ~= BattleAnimationSchema.EFFECT_SCHEMA then
    fail(CODE_EFFECT, "effect schema must be " .. BattleAnimationSchema.EFFECT_SCHEMA, context)
  end
  checkString(effect.key, context, CODE_EFFECT, "effect key")
  if effect.key:find("/", 1, true) ~= nil then
    fail(CODE_EFFECT, "effect keys stay flat", context)
  end
  checkString(effect.catalogIdentity, context, CODE_EFFECT, "effect catalogIdentity")
  checkProgram(effect.program, context, CODE_EFFECT, "effect program")
  checkDependencies(effect.dependencies, context, CODE_EFFECT, "effect dependencies")
  checkResources(effect.resources, context, CODE_EFFECT, "effect resources")
  checkProgramResourceClosure(effect.program, effect.dependencies, effect.resources, context, CODE_EFFECT)
  checkRequiredContext(effect.requiredContext, context, CODE_EFFECT, "effect requiredContext")
  checkDisplayPolicy(effect.displayPolicy, context, CODE_EFFECT, "effect displayPolicy")
  if anyNested(effect.program, needsSpriteContextTable) and effect.requiredContext.spriteContextTable == nil then
    fail(CODE_EFFECT, "effect requiredContext omitted spriteContextTable", context)
  end
  if anyNested(effect.program, needsBattlerTopology) and effect.requiredContext.battlerTopology == nil then
    fail(CODE_EFFECT, "effect requiredContext omitted battlerTopology", context)
  end
  if anyNested(effect.program, needsMovePower) and effect.requiredContext.movePower == nil then
    fail(CODE_EFFECT, "effect requiredContext omitted movePower", context)
  end
  checkNoNativeKeys(effect, context, CODE_EFFECT, "effect")
  return true
end

function BattleAnimationSchema.assertProgram(program)
  local context = {}
  checkProgram(program, context, CODE_EFFECT, "program")
  return true
end

function BattleAnimationSchema.isValidEffect(effect)
  return pcall(BattleAnimationSchema.assertEffect, effect)
end

return BattleAnimationSchema
