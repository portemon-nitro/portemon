-- Pure common scene, dialogue, and Oak placement geometry for Oak intro.

local NativeDisplay = require("libs.ui.src.NativeDisplay")
local PixelScale = require("libs.ui.src.PixelScale")

local OakSceneLayout = {}

local function rect(x, y, width, height)
  assert(width > 0 and height > 0, "Oak layout rectangle must be positive")
  return { x = x, y = y, width = width, height = height }
end

local function canvasForRegion(region, reference, preferredScale)
  local scale = PixelScale.fitPreferred(region, reference.width, reference.height, assert(preferredScale))
  local origin = {
    x = region.x + (region.width - reference.width * scale) / 2,
    y = region.y + (region.height - reference.height * scale) / 2,
  }
  assert(scale > 0, "source-canvas scale must be positive")
  return { scale = scale, origin = origin }
end

function OakSceneLayout.sourceCanvas(scene, reference, preferredScale)
  local canvas = canvasForRegion(scene, reference, preferredScale)
  canvas.scene = scene
  canvas.reference = reference
  return canvas
end

-- The source-space envelope of Oak plus every opening reveal asset, in the
-- same coordinates the widget mapping consumes: Oak's source bounds plus
-- each reveal's center-derived bounds. Opening phases measure avoidance
-- against the whole envelope, so this box is the stable tall-fit authority.
local REVEAL_IDS = { "ball_open", "marill_appear", "marill" }

---@param manifest table<string, unknown>
---@return { x: number, y: number, width: number, height: number }
function OakSceneLayout.subjectGroupBox(manifest)
  local widgets = assert(manifest.widgets, "Oak layout requires generated intro widgets")
  local oak = assert(widgets.oak, "Oak layout requires the generated Oak widget")
  local bounds = assert(oak.sourceBounds, "Oak widget source bounds are missing")
  local left, top = bounds.x, bounds.y
  local right, bottom = bounds.x + bounds.width, bounds.y + bounds.height
  for _, id in ipairs(REVEAL_IDS) do
    local reveal = widgets[id]
    if reveal ~= nil then
      local center = assert(reveal.sourceCenter, "Oak reveal source center is missing: " .. id)
      local anchor = assert(reveal.anchor, "Oak reveal anchor is missing: " .. id)
      left = math.min(left, center.x - anchor.x)
      top = math.min(top, center.y - anchor.y)
      right = math.max(right, center.x - anchor.x + reveal.width)
      bottom = math.max(bottom, center.y - anchor.y + reveal.height)
    end
  end
  assert(right > left and bottom > top, "Oak subject group box must be positive")
  return { x = left, y = top, width = right - left, height = bottom - top }
end

-- Tall subject canvas: Oak grows into the tall height headroom beyond the
-- width-driven dialogue/root scale, but leads the dialogue scale by at most
-- one integer step. The whole subject group fits the region on its own
-- widget bounds at an integer scale and centers as one unit, so relative
-- placement, slide displacement, and the opening envelope keep their exact
-- source proportions while thinning the window steps Oak down with the UI
-- instead of stranding a giant Oak beside a tiny dialogue.
---@param region { x: number, y: number, width: number, height: number }
---@param manifest table<string, unknown>
---@param maxScale integer Oak leads the width-driven UI scale by at most this much
---@return { scale: number, origin: { x: number, y: number } }
function OakSceneLayout.tallSubjectCanvas(region, manifest, maxScale)
  assert(
    type(maxScale) == "number" and maxScale >= 1 and maxScale == math.floor(maxScale),
    "tall subject scale cap must be a positive integer"
  )
  local group = OakSceneLayout.subjectGroupBox(manifest)
  local fit = math.min(math.floor(region.width / group.width), math.floor(region.height / group.height))
  local scale = math.max(1, math.min(fit, maxScale))
  assert(scale >= 1 and scale == math.floor(scale), "tall subject scale must be a positive integer")
  return {
    scale = scale,
    origin = {
      x = region.x + (region.width - group.width * scale) / 2 - group.x * scale,
      y = region.y + (region.height - group.height * scale) / 2 - group.y * scale,
    },
  }
end

local function canvasPoint(canvas, sourcePoint)
  return {
    x = canvas.origin.x + sourcePoint.x * canvas.scale,
    y = canvas.origin.y + sourcePoint.y * canvas.scale,
  }
end

function OakSceneLayout.sourceWidgetRect(widget, canvas, displaceX, displaceY)
  local sourceBounds = assert(widget.sourceBounds, "Oak widget source bounds are missing")
  local anchorSource = {
    x = sourceBounds.x + widget.anchor.x + (displaceX or 0),
    y = sourceBounds.y + widget.anchor.y + (displaceY or 0),
  }
  local hostAnchor = canvasPoint(canvas, anchorSource)
  return {
    x = hostAnchor.x - widget.anchor.x * canvas.scale,
    y = hostAnchor.y - widget.anchor.y * canvas.scale,
    width = widget.width * canvas.scale,
    height = widget.height * canvas.scale,
    scale = canvas.scale,
  }
end

function OakSceneLayout.revealRect(widget, canvas)
  local hostCenter = canvasPoint(canvas, assert(widget.sourceCenter, "Oak reveal source center is missing"))
  return {
    x = hostCenter.x - widget.anchor.x * canvas.scale,
    y = hostCenter.y - widget.anchor.y * canvas.scale,
    width = widget.width * canvas.scale,
    height = widget.height * canvas.scale,
    scale = canvas.scale,
  }
end

function OakSceneLayout.mappedRect(canvas, source)
  return {
    x = canvas.origin.x + source.x * canvas.scale,
    y = canvas.origin.y + source.y * canvas.scale,
    width = source.width * canvas.scale,
    height = source.height * canvas.scale,
  }
end

function OakSceneLayout.sourceCenteredWidget(widget, canvas)
  local hostCenter = canvasPoint(canvas, assert(widget.sourceCenter, "Oak selector source center is missing"))
  return {
    x = hostCenter.x - widget.anchor.x * canvas.scale,
    y = hostCenter.y - widget.anchor.y * canvas.scale,
    width = widget.width * canvas.scale,
    height = widget.height * canvas.scale,
    scale = canvas.scale,
  }
end

function OakSceneLayout.dialogue(safeFrame, reservesDialogue, preferredScale)
  if not reservesDialogue then
    return nil
  end
  local bounds = {
    x = safeFrame.x,
    y = safeFrame.y,
    width = safeFrame.width,
    height = safeFrame.height * 0.28,
  }
  local scale = PixelScale.fitPreferred(bounds, NativeDisplay.WIDTH, 48, math.min(assert(preferredScale), 5))
  local outerWidth, outerHeight = NativeDisplay.WIDTH * scale, 48 * scale
  return {
    outerRect = rect(
      PixelScale.snapLogical(safeFrame.x + (safeFrame.width - outerWidth) / 2),
      PixelScale.snapLogical(safeFrame.y + safeFrame.height - outerHeight),
      outerWidth,
      outerHeight
    ),
    scale = scale,
  }
end

-- Tall portrait viewports keep the single-pane presentation but dock prompts
-- below the dialogue frame: the scene canvas centers in the space above
-- dialogue (upper-half center, like the DS top screen) and prompt phases
-- share one dock below dialogue. Classification mirrors the shared
-- application tolerance: a fresh 12-logical-pixel entry band around the
-- 4:3 native frame; anything narrower is tall, anything wider is wide.
function OakSceneLayout.isTallViewport(width, height)
  assert(type(width) == "number" and width > 0, "Oak viewport width is invalid")
  assert(type(height) == "number" and height > 0, "Oak viewport height is invalid")
  local ratio = width / height
  local threshold = 4 / 3
  if ratio >= threshold then
    return false
  end
  local aspectError = (NativeDisplay.WIDTH / ratio - NativeDisplay.HEIGHT) / 2
  return aspectError > 12
end

function OakSceneLayout.sceneRegions(width, safeFrame, contentWidthCap)
  assert(contentWidthCap > 0, "Oak scene content width cap must be positive")
  local scene = rect(0, safeFrame.y, width, safeFrame.height)
  local contentWidth = math.min(safeFrame.width, contentWidthCap)
  local sceneContent = rect(safeFrame.x + (safeFrame.width - contentWidth) / 2, scene.y, contentWidth, scene.height)
  return scene, sceneContent
end

function OakSceneLayout.nameStageAndRegions(sceneContent, dialogue, gap)
  local nameStage =
    rect(sceneContent.x, sceneContent.y, sceneContent.width, dialogue.outerRect.y - gap - sceneContent.y)
  local oakWidth = (nameStage.width - gap) * 0.46
  local choiceWidth = nameStage.width - oakWidth - gap
  return nameStage,
    rect(nameStage.x, nameStage.y, oakWidth, nameStage.height),
    rect(nameStage.x + oakWidth + gap, nameStage.y, choiceWidth, nameStage.height)
end

-- The usable scene above a reserved dialogue box: the full scene width from
-- the scene top down to a gap above the dialogue. Interactive composition
-- regions shrink into this host so the dialogue never overlays them.
function OakSceneLayout.aboveDialogue(scene, dialogue, gap)
  assert(dialogue ~= nil and dialogue.outerRect ~= nil, "Oak dialogue geometry is required")
  local bottom = dialogue.outerRect.y - gap
  local height = bottom - scene.y
  assert(height > 0, "Oak scene above dialogue must be positive")
  return rect(scene.x, scene.y, scene.width, height)
end

function OakSceneLayout.mode(view)
  local phase = view.phase
  return {
    reservesDialogue = view.dialogue ~= nil
      or phase == "name_confirm"
      or phase == "name_prompt"
      or phase == "name_launch_wait"
      or phase == "final_dialogue"
      or (phase == "gender_question" and view.nameCompositionProgress ~= nil and view.nameCompositionProgress > 0)
      or phase == "gender_select"
      or phase == "gender_confirm"
      or phase == "greeting"
      or phase == "oak_welcome"
      or phase == "oak_reveal_wait"
      or phase == "oak_slide_right"
      or phase == "oak_world_inhabited"
      or phase == "ball_open_wait"
      or phase == "scene_flash"
      or phase == "marill_appear"
      or phase == "marill_brightness_fade"
      or phase == "marill_cry_wait"
      or phase == "oak_live_alongside"
      or phase == "marill_hide"
      or phase == "marill_hide_wait"
      or phase == "oak_slide_left"
      or phase == "oak_tell_about_yourself",
    selectorActive = phase == "gender_select" or phase == "gender_confirm",
    nameConfirm = phase == "name_confirm",
    finalDialogue = phase == "final_dialogue",
    genderQuestion = phase == "gender_question",
  }
end

function OakSceneLayout.selectorRegions(safeFrame, gap)
  gap = math.min(gap, math.min(safeFrame.width, safeFrame.height) / 2)
  if safeFrame.width >= safeFrame.height * 1.15 then
    local oakWidth = (safeFrame.width - gap) * 0.46
    return rect(safeFrame.x, safeFrame.y, oakWidth, safeFrame.height),
      rect(safeFrame.x + oakWidth + gap, safeFrame.y, safeFrame.width - oakWidth - gap, safeFrame.height)
  end
  local oakHeight = (safeFrame.height - gap) * 0.42
  return rect(safeFrame.x, safeFrame.y, safeFrame.width, oakHeight),
    rect(safeFrame.x, safeFrame.y + oakHeight + gap, safeFrame.width, safeFrame.height - oakHeight - gap)
end

function OakSceneLayout.composedOakRect(startRect, oak, oakRegion, progress)
  local targetScale = PixelScale.fitPreferred(oakRegion, oak.width, oak.height, startRect.scale)
  local targetWidth, targetHeight = oak.width * targetScale, oak.height * targetScale
  local targetX = oakRegion.x + (oakRegion.width - targetWidth) / 2
  local targetY = oakRegion.y + (oakRegion.height - targetHeight) / 2
  local scale = progress < 0.5 and startRect.scale or targetScale
  return {
    x = startRect.x + (targetX - startRect.x) * progress,
    y = startRect.y + (targetY - startRect.y) * progress,
    width = oak.width * scale,
    height = oak.height * scale,
    scale = scale,
  }
end

return OakSceneLayout
