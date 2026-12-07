-- The app71 trade sequence's drawing: the source layers of the scene the
-- sequence is playing, the mon pictures the scene shows, the Poke Ball model,
-- the effect-sheet sprites and light streaks, the source message window with
-- the bank-179 line that scene prints, and the two detached subjects' names in
-- the printed lines. Every pixel comes from the generated trade manifest and
-- the mon portrait family; every transform comes from the immutable snapshot,
-- so the renderer never loads an asset, advances a timer, or draws random
-- state.
--
-- Composition follows the main engine's priorities (trade_sequence_*.c):
-- the scene's background layers, the sprites whose OAM priority ranks behind
-- the 3D layer, the 3D layer itself (the send/receive pokepic, which the source
-- draws as a 3D sprite, then the model), the remaining sprites, the message
-- window, and finally the screen's master brightness (BeginNormalPaletteFade).
-- The 3D layer's brightness-up coefficient (G2_SetBlendBrightness on BG0)
-- whitens the pokepic and the model together.
--
-- Background transforms are the hardware's: an affine layer's matrix maps
-- screen to texture around the source reference point
-- (TradeSequence_ApplyBgZoom), so a scale above one shows more of the map;
-- the source vertical offset is subtracted from the screen row; and every map
-- repeats past its edge (GX_BG_AREAOVER_REPEAT, and text maps always wrap).
--
-- The depart/arrive link layer sits under the opaque map, which blends over it
-- at 16/8 (G2_SetBlendAlpha in TradeSequence_CreatePulses). Its extended
-- palette is cleared, so it adds nothing except where a pulse holds a palette
-- index white: there the map brightens by half of white. The renderer composes
-- that brightening from the layer's published index plane.
--
-- Two source facts the state cannot own live here: the send/receive pokepic is
-- anchored at the source's (height + 80) bottom-line convention, so this file
-- adds the generated per-selector picture height to the scene anchor; and a
-- mirrored exchange picture reads its tilemap flipped horizontally.
--
-- The source drives both screens: the main engine (everything above) on the
-- screen GX_SetDispSelect names, and the sub engine on the other one, showing
-- the scene's same layers at its own map offset, its own link layer, and the
-- exchange's sub copy of the sent picture. Every scene fades both screens
-- except the receive scene, whose sub planes stay off and black. A host with
-- two panes draws both screens; a single native-like pane follows the main
-- engine.
--
-- Retail sources (tmp/refs/pokeheartgold): src/application/trade_sequence/
-- trade_sequence_{send,depart,recede,exchange,approach,arrive,receive}.c.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local TradeBalloonModel = require("libs.hgss.src.presentation.TradeBalloonModel")

---@class NpcTradeRenderer
---@field private _graphics table<string, unknown>
---@field private _cacheFs table<string, unknown>? borrowed version cache reader
---@field private _manifest table<string, unknown>
---@field private _images table<string, ImageAssetPoolLease> borrowed pool leases by staged path
---@field private _text table<string, unknown> borrowed field text renderer
---@field private _window table<string, unknown>? borrowed window frame renderer
---@field private _frameIndex integer? the player's selected window frame
---@field private _pictures table<string, table<string, unknown>>? per-subject portrait records
---@field private _balloon table<string, unknown>? the realized Poke Ball model
---@field private _quads table<string, table<string, unknown>> per-page picture quads
---@field private _layerQuad table<string, unknown>? the reused background viewport quad
---@field private _brightnessShader table<string, unknown>? the 3D layer's brightness-up shader
---@field private _indexPlanes table<string, string> staged palette-index planes by path
---@field private _pulseOverlayImage table<string, unknown>? screen-space pulse overlay
---@field private _pulseOverlayData table<string, unknown>? its reusable pixel buffer
---@field private _pulseOverlayKey string? the walk and offset the overlay holds
---@field private _measureDisplay fun(): table<string, unknown> live display facts
---@field private _session ApplicationPresentation? the pane placement session
local NpcTradeRenderer = {}
NpcTradeRenderer.__index = NpcTradeRenderer

-- The sequence's reference frame on the main screen.
NpcTradeRenderer.REFERENCE_WIDTH = 256
NpcTradeRenderer.REFERENCE_HEIGHT = 192
-- TradeSequence_ApplyBgZoom keeps x 128 fixed and takes y from
-- sTradeSequenceBgZoomCenterY, which each scene names.
NpcTradeRenderer.AFFINE_CENTER_X = 128

-- The map's 16/8 blend over a white link pixel adds eight sixteenths of white.
local PULSE_ADD = 8 / 16
-- The brightness coefficients' full scale (G2_SetBlendBrightness and the
-- master brightness both reach white or black at 16).
local BRIGHTNESS_FULL = 16
-- The exchange pictures' text layer height (GF_BG_SCR_SIZE_256x512).
local EXCHANGE_MAP_HEIGHT = 512
-- The sprite renderer's sub surface origin (G2dRenderer_SetSubSurfaceCoords).
local SUB_SURFACE_Y = 232

-- The two physical screens, and the single pane a native-like host shows the
-- main engine in.
local UPPER = { id = "upper", width = 256, height = 192 }
local LOWER = { id = "lower", width = 256, height = 192 }
local MAIN = { id = "main", width = 256, height = 192 }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }
local INPUT_KEY = "npc-trade"

-- The trade window prints its lines with the field's default ink on the
-- generated window fill; the sequence sets one text colour for the whole scene.
-- The ink is the font's own slots 1/2 (MAKE_TEXT_COLOR(1, 2, 0)): dark copy on
-- the light window fill, exactly like the field dialogue. The glyph
-- background stays transparent so the window fill shows through, exactly like
-- the mart and bag text palettes.
local TRADE_TEXT_PALETTE_FALLBACK = {
  foreground = { r = 90, g = 90, b = 82, a = 1 },
  shadow = { r = 173, g = 189, b = 189, a = 1 },
  background = { r = 0, g = 0, b = 0, a = 0 },
}

-- One source text row inside the trade window (the window is two rows tall).
local TRADE_LINE_HEIGHT = 16

-- Brightness up (BLDY with the brightness-increase effect): every opaque
-- pixel moves toward white by the coefficient, transparent pixels stay clear.
-- The pokepic samples its pooled page through the shared exact rule; the
-- model composite is straight RGBA.
local BRIGHTNESS_SHADER = [[
/*__portemon_shared_image_sampling__*/
uniform float u_coefficient;
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen)
{
  vec4 texel = resolveExactTexel(Texel(tex, uv)) * color;
  return vec4(mix(texel.rgb, vec3(1.0), u_coefficient), texel.a);
}
]]

-- Draws one pooled image through the exact palette-or-RGBA rule (an indexed
-- borrow drawn raw shows its palette slots instead of its colours), under the
-- 3D layer's brightness shader when one is active.
---@param graphics table<string, unknown>
---@param lease ImageAssetPoolLease
---@param shader table<string, unknown>? the active brightness shader
---@param quad table<string, unknown>? source viewport
---@param x number
---@param y number
---@param ... number extra placement arguments
local function drawLease(graphics, lease, shader, quad, x, y, ...)
  if shader == nil then
    if quad ~= nil then
      lease:drawQuad(graphics --[[@as love.graphics]], quad --[[@as love.Quad]], x, y, ...)
    else
      lease:draw(graphics --[[@as love.graphics]], x, y, ...)
    end
    return
  end
  ImageSampling.sendMaterialSampling(
    shader,
    { image = lease.image, palette = lease.palette, indexed = lease.kind == "r8" }
  )
  graphics.setShader(shader)
  if quad ~= nil then
    graphics.draw(lease.image, quad, x, y, ...)
  else
    graphics.draw(lease.image, x, y, ...)
  end
end

local function noopRender(_, _, _) end

---@return nil
local function noopMap(_, _, _)
  return nil
end

---@param geometry ApplicationLayout.Geometry?
---@param ids string[]
---@return ApplicationPlan
local function plan(geometry, ids)
  local panes = {}
  if geometry ~= nil then
    for _, id in ipairs(ids) do
      local placement = geometry.placements[id]
      if placement ~= nil then
        panes[#panes + 1] = { id = id, placement = placement, interactive = false }
      end
    end
  end
  return {
    panes = panes,
    frames = geometry ~= nil and geometry.frames or {},
    content = {},
    inputKey = INPUT_KEY,
    render = noopRender,
    mapInput = noopMap,
  }
end

-- The sequence's host placements: a dual display or a composed pair shows
-- both source screens; a native-like host shows the main engine alone.
---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
local function interface()
  local function nativeLike(context, _)
    return plan(ApplicationLayout.coverOrFrame(context, MAIN, { maxOverdraw = ZERO_CROP }), { MAIN.id })
  end
  local function dualDisplay(context, _)
    return plan(ApplicationLayout.nativeDual(context, UPPER, LOWER, {}), { UPPER.id, LOWER.id })
  end
  local function paired(context, view, horizontal)
    local geometry = horizontal and ApplicationLayout.sideBySide(context, UPPER, LOWER)
      or ApplicationLayout.stacked(context, UPPER, LOWER)
    if geometry == nil then
      return nativeLike(context, view)
    end
    return plan(geometry, { UPPER.id, LOWER.id })
  end
  local function wide(context, view)
    return paired(context, view, true)
  end
  local function tall(context, view)
    return paired(context, view, false)
  end
  return { nativeLike = nativeLike, dualDisplay = dualDisplay, wide = wide, tall = tall }
end

---@param opts { graphics: table<string, unknown>, cacheFs: table<string, unknown>?, imageAssets: table<string, unknown>?, manifest: table<string, unknown>, images: table<string, table<string, unknown>>, pictures: table<string, table<string, unknown>>?, text: table<string, unknown>, window: table<string, unknown>?, frameIndex: integer?, measureDisplay: fun(): table<string, unknown> }
---@return NpcTradeRenderer
function NpcTradeRenderer.new(opts)
  assert(type(opts) == "table", "the trade renderer requires its options")
  local graphics = assert(opts.graphics, "the trade renderer requires the graphics namespace")
  assert(type(graphics.draw) == "function", "the trade renderer draws through the graphics namespace")
  local manifest = assert(opts.manifest, "the trade renderer requires the generated manifest")
  local images = assert(opts.images, "the trade renderer requires its realized images")
  assert(type(opts.measureDisplay) == "function", "the trade renderer requires the display facts")
  local text = assert(opts.text, "the trade renderer borrows the field text renderer")
  assert(type(text.drawTextWithPalette) == "function", "the trade renderer requires the shared field text renderer")
  local window = opts.window
  if window ~= nil then
    assert(type(window.drawWindow) == "function", "the trade renderer borrows a framed window renderer")
  end
  local brightnessShader = graphics.newShader(ImageSampling.withSharedSampling(BRIGHTNESS_SHADER))
  local balloon = nil
  if opts.cacheFs ~= nil then
    local record = assert(manifest.balloon, "the trade manifest carries its balloon") --[[@as table]]
    local built, model = pcall(TradeBalloonModel.new, {
      graphics = graphics,
      cacheFs = opts.cacheFs,
      imageAssets = assert(opts.imageAssets, "the trade balloon model borrows the session image owner"),
      model = assert(record.model --[[@as table<string, unknown>]]),
      materialColors = assert(record.materialColors --[[@as table<string, integer>]]),
    })
    if not built then
      brightnessShader:release()
      error(model, 0)
    end
    balloon = model
  end
  return setmetatable({
    _graphics = graphics,
    _cacheFs = opts.cacheFs,
    _manifest = manifest,
    _images = images,
    _pictures = opts.pictures,
    _balloon = balloon,
    _quads = {},
    _layerQuad = nil,
    _brightnessShader = brightnessShader,
    _indexPlanes = {},
    _pulseOverlayImage = nil,
    _pulseOverlayData = nil,
    _pulseOverlayKey = nil,
    _text = text,
    _window = window,
    _frameIndex = opts.frameIndex,
    _measureDisplay = opts.measureDisplay,
    _session = ApplicationPresentation.new(interface()),
  }, NpcTradeRenderer)
end

---@param path string
---@return ImageAssetPoolLease
function NpcTradeRenderer:_image(path)
  local image = self._images[path]
  assert(image ~= nil, "the trade scene image is not realized: " .. tostring(path))
  return image
end

-- The active scene's source layers.
---@param status PokemonCareTradeStatus
---@return table[]
function NpcTradeRenderer:_layers(status)
  local scenes = assert(self._manifest.scenes, "the trade manifest carries its scenes") --[[@as table]]
  local scene = assert(scenes[status.phase], "the trade phase names its source scene") --[[@as table]]
  return assert(scene.layers, "the trade scene carries its layers") --[[@as table[] ]]
end

-- One layer's surface for the snapshot's time-of-day bank.
---@param layer table<string, unknown>
---@param status PokemonCareTradeStatus
---@return table<string, unknown>
local function surfaceFor(layer, status)
  if layer.variants == nil then
    return layer
  end
  local variants = layer.variants --[[@as table]]
  local key = assert(status.backdrop, "a layered surface names its time-of-day bank")
  return assert(variants[key], "the layered surface carries its " .. key .. " bank") --[[@as table]]
end

-- The texture-space window one surface layer shows: an affine layer maps the
-- screen through its scale around the reference point; a text layer only
-- offsets it. Returns the window's top-left texel and its texel-per-pixel
-- scale.
---@param layer table<string, unknown>
---@param scrollY integer the engine's source map offset
---@param zoom number the engine's affine scale (1 without a zoom)
---@param centerY integer the zoom's reference point
---@return number u0
---@return number v0
---@return number scale
local function layerWindow(layer, scrollY, zoom, centerY)
  if layer.affine ~= true then
    return 0, scrollY, 1
  end
  local centerX = NpcTradeRenderer.AFFINE_CENTER_X
  -- G2_SetBG2Affine: texel = M * (screen + offset - centre) + centre.
  return centerX - zoom * centerX, centerY + zoom * (scrollY - centerY), zoom
end

-- Draws one surface layer through its repeating texture-space window.
---@param layer table<string, unknown>
---@param status PokemonCareTradeStatus
---@param scrollY integer the engine's source map offset
---@param zoom number the engine's affine scale
function NpcTradeRenderer:_drawLayer(layer, status, scrollY, zoom)
  local lg = assert(self._graphics)
  local image = self:_image(assert(surfaceFor(layer, status).image --[[@as string]]))
  local u0, v0, scale = layerWindow(layer, scrollY, zoom, status.bgZoomCenterY)
  local width = NpcTradeRenderer.REFERENCE_WIDTH
  local height = NpcTradeRenderer.REFERENCE_HEIGHT
  local quad = self._layerQuad
  if quad == nil then
    quad = lg.newQuad(u0, v0, width * scale, height * scale, image.width, image.height)
    self._layerQuad = quad
  else
    quad:setViewport(u0, v0, width * scale, height * scale, image.width, image.height)
  end
  -- The pooled surface's own sampler state is restored after the draw.
  local texture = image.image
  local wrapX, wrapY = texture:getWrap()
  texture:setWrap("repeat", "repeat")
  lg.setColor(1, 1, 1, 1)
  drawLease(lg, image, nil, quad, 0, 0, 0, 1 / scale, 1 / scale)
  texture:setWrap(wrapX, wrapY)
end

-- One compiled frame of a sheet sequence at the snapshot's tick. The source
-- sprites animate at one frame per tick (Sprite_SetAnimSpeed FX32_ONE with
-- the animation active) under their sequence's play mode: a looping sequence
-- restarts at its loop start frame, any other plays once and holds its last
-- frame.
---@param sequence table<string, unknown>
---@param tick integer
---@return table<string, unknown> frame
local function frameAt(sequence, tick)
  local frames = assert(sequence.frames, "a trade sprite sequence carries its frames") --[[@as table[] ]]
  local loopStart = sequence.loopStart --[[@as integer?]]
  local total, loopTicks = 0, 0
  for index, frame in ipairs(frames) do
    local duration = assert(frame.durationTicks --[[@as integer]])
    total = total + duration
    if loopStart ~= nil and index > loopStart then
      loopTicks = loopTicks + duration
    end
  end
  assert(total > 0, "a trade sprite sequence lasts at least one tick")
  local first, remaining = 1, tick
  if tick >= total then
    if loopStart == nil or loopTicks == 0 then
      return assert(frames[#frames], "a finished sequence holds its last frame")
    end
    first, remaining = loopStart + 1, (tick - total) % loopTicks
  end
  for index = first, #frames do
    local duration = frames[index].durationTicks --[[@as integer]]
    if remaining < duration then
      return frames[index]
    end
    remaining = remaining - duration
  end
  return assert(frames[#frames], "a sequence tick lands on a frame")
end

-- One sheet's sequences by source sequence index.
---@param sheetKey string "effect" or "streak"
---@return table<integer, table<string, unknown>>
function NpcTradeRenderer:_sequences(sheetKey)
  local sprites = assert(self._manifest.sprites, "the trade manifest carries its sprite sheets") --[[@as table]]
  local sheet = assert(sprites[sheetKey], "the trade manifest carries its " .. sheetKey .. " sheet") --[[@as table]]
  local bySequence = {}
  for _, sequence in
    ipairs(assert(sheet.sequences, "the effect sheet carries its sequences") --[[@as table[] ]])
  do
    bySequence[
      assert(sequence.sequence --[[@as integer]])
    ] = sequence
  end
  return bySequence
end

-- Draws one sheet frame centred on its source origin (the source positions a
-- sprite by its cell centre).
---@param sequence table<string, unknown>
---@param tick integer
---@param x number
---@param y number
function NpcTradeRenderer:_drawSheetFrame(sequence, tick, x, y)
  local frame = frameAt(sequence, tick)
  if frame.blank == true then
    return
  end
  local image = self:_image(assert(frame.image --[[@as string]]))
  drawLease(assert(self._graphics), image, nil, nil, x - image.width / 2, y - image.height / 2)
end

-- Draws the scene's effect sprites and depart streaks on one side of the 3D
-- layer: behind it when their OAM priority ranks after the 3D layer's, in
-- front otherwise (a sprite wins a priority tie with a background).
---@param status PokemonCareTradeStatus
---@param behind3d boolean
function NpcTradeRenderer:_drawObjects(status, behind3d)
  if #status.sprites == 0 and #status.streaks == 0 then
    return
  end
  local sequences = self:_sequences("effect")
  assert(self._graphics).setColor(1, 1, 1, 1)
  for _, sprite in ipairs(status.sprites) do
    if (sprite.priority > status.bg0Priority) == behind3d then
      local sequence = sequences[sprite.sequence]
      assert(sequence ~= nil, "the effect sheet carries sequence " .. tostring(sprite.sequence))
      self:_drawSheetFrame(assert(sequence --[[@as table<string, unknown>]]), sprite.tick, sprite.x, sprite.y)
    end
  end
  self:_drawStreaks(status, 0, function(streak)
    return (streak.priority > status.bg0Priority) == behind3d
  end)
end

-- The depart streaks run their own sheet: the head sequence 0, the tail 1.
-- Both engines hold the streak art and the sprite renderer's sub surface
-- starts 232 rows below the main one (G2dRenderer_SetSubSurfaceCoords), so
-- one engine draws the streaks at its own surface offset.
---@param status PokemonCareTradeStatus
---@param surfaceY integer the engine surface's top row in sprite space
---@param include fun(streak: table<string, unknown>): boolean
function NpcTradeRenderer:_drawStreaks(status, surfaceY, include)
  if #status.streaks == 0 then
    return
  end
  local streaks = self:_sequences("streak")
  local head = assert(streaks[0], "the streak sheet carries the streak head")
  local tail = assert(streaks[1], "the streak sheet carries the streak tail")
  assert(self._graphics).setColor(1, 1, 1, 1)
  for _, streak in ipairs(status.streaks) do
    if include(streak) then
      self:_drawSheetFrame(head, streak.tick, streak.x, streak.headY - surfaceY)
      self:_drawSheetFrame(tail, streak.tick, streak.x, streak.tailY - surfaceY)
    end
  end
end

-- One mon picture: the portrait page the subject's selector belongs to, its
-- staged frame rectangle and the source's front picture height. The send and
-- receive scenes anchor a pokepic at the source's (height + 80) bottom line;
-- the exchange scene's two pictures ride the background tilemap rows and take
-- no height offset.
---@param subject string "outgoing" or "incoming"
---@param phase string the snapshot's scene
---@param frameIndex integer the portrait frame the picture shows, 0 or 1
---@return table<string, unknown>? record { image, quad, height }
function NpcTradeRenderer:_pictureRecord(subject, phase, frameIndex)
  local records = self._pictures
  if records == nil then
    return nil
  end
  local record = records[subject]
  if record == nil then
    return nil
  end
  local pagePath = assert(record.page --[[@as string]])
  local image = self:_image(pagePath)
  local frames = assert(record.frames, "a trade picture record carries its frames") --[[@as table]]
  local frame = assert(frames[frameIndex + 1], "a trade picture record carries both portrait frames") --[[@as table]]
  local key = pagePath .. "#" .. tostring(frame.x) .. ":" .. tostring(frame.y)
  local quad = self._quads[key]
  if quad == nil then
    local graphics = assert(self._graphics)
    assert(type(graphics.newQuad) == "function", "the trade renderer builds picture quads")
    quad = graphics.newQuad(frame.x, frame.y, frame.width, frame.height, image.width, image.height)
    self._quads[key] = quad
  end
  local height = phase == PokemonCareInterface.TRADE_PHASES.EXCHANGE and 0 or assert(record.height --[[@as integer]])
  return { image = image, quad = quad, height = height, width = frame.width, heightPixels = frame.height }
end

-- Draws one engine's mon pictures in the snapshot's own order, each on its
-- animation's portrait frame and horizontal offset.
---@param pictures PokemonCareTradePicture[]
---@param phase string the snapshot's scene
---@param shader table<string, unknown>? the 3D layer's active brightness shader
function NpcTradeRenderer:_drawPictures(pictures, phase, shader)
  local lg = assert(self._graphics)
  lg.setColor(1, 1, 1, 1)
  for _, picture in ipairs(pictures) do
    if picture.visible then
      local record = self:_pictureRecord(picture.subject, phase, picture.frame)
      if record ~= nil then
        -- The picture's source anchor is its centre (NNS_G2dDrawSpriteFast
        -- with xCenter - 40 + xOffset), so the frame draws around it.
        local width = assert(record.width --[[@as integer]])
        local height = assert(record.heightPixels --[[@as integer]])
        local x = picture.x + picture.xOffset - width / 2
        -- The exchange pictures are tilemaps at the top of a repeating
        -- 256x512 text layer: y is the picture's top row, and a picture
        -- scrolled past the bottom of the map shows again from the top.
        local rows = {
          picture.y - height / 2 + record.height --[[@as integer]],
        }
        if phase == PokemonCareInterface.TRADE_PHASES.EXCHANGE then
          rows = { picture.y, picture.y - EXCHANGE_MAP_HEIGHT }
        end
        for _, y in ipairs(rows) do
          local lease = record.image --[[@as ImageAssetPoolLease]]
          if picture.mirrored then
            drawLease(lg, lease, shader, record.quad, x + width, y, 0, -1, 1)
          else
            drawLease(lg, lease, shader, record.quad, x, y)
          end
        end
      end
    end
  end
end

-- One link layer's staged palette-index plane, read once and kept as bytes.
---@param path string staged index-plane path
---@return string
function NpcTradeRenderer:_indexPlane(path)
  local planes = self._indexPlanes
  local cached = planes[path]
  if cached ~= nil then
    return cached
  end
  local cacheFs = assert(self._cacheFs, "the trade pulses read their staged index plane")
  local bytes = assert(cacheFs:read(path), "the trade index plane is missing: " .. tostring(path))
  planes[path] = bytes
  return bytes
end

-- Composes the pulse mask for one snapshot: a screen-space image, opaque
-- white exactly where the link layer (at its source offset, repeating) shows a
-- palette index a pulse holds white. Index 0 is the transparent colour, which
-- never draws. Rebuilt only when the walk or the offset changes.
---@param layer table<string, unknown>
---@param status PokemonCareTradeStatus
---@param linkScrollY integer the engine's link layer offset
---@return table<string, unknown> overlay image
function NpcTradeRenderer:_pulseOverlay(layer, status, linkScrollY)
  local path = assert(layer.indices --[[@as string]], "a link layer carries its index plane")
  local key = table.concat(status.pulses, ",") .. "|" .. tostring(linkScrollY) .. "|" .. path
  if self._pulseOverlayImage ~= nil and self._pulseOverlayKey == key then
    return self._pulseOverlayImage
  end
  local white = {}
  for _, index in ipairs(status.pulses) do
    if index ~= 0 then
      white[index] = true
    end
  end
  local plane = self:_indexPlane(path)
  local planeWidth = assert(layer.width --[[@as integer]])
  local planeHeight = assert(layer.height --[[@as integer]])
  assert(#plane == planeWidth * planeHeight, "a trade index plane matches its layer dimensions")
  local width = NpcTradeRenderer.REFERENCE_WIDTH
  local height = NpcTradeRenderer.REFERENCE_HEIGHT
  local data = self._pulseOverlayData
  if data == nil then
    data = love.image.newImageData(width, height, "rgba8")
    self._pulseOverlayData = data
  end
  for screenY = 0, height - 1 do
    local rowBase = ((screenY + linkScrollY) % planeHeight) * planeWidth
    for screenX = 0, width - 1 do
      local index = string.byte(plane, rowBase + screenX % planeWidth + 1)
      if white[index] then
        data:setPixel(screenX, screenY, 1, 1, 1, 1)
      else
        data:setPixel(screenX, screenY, 0, 0, 0, 0)
      end
    end
  end
  if self._pulseOverlayImage == nil then
    self._pulseOverlayImage = assert(self._graphics).newImage(data)
    self._pulseOverlayImage:setFilter("nearest", "nearest")
  else
    self._pulseOverlayImage:replacePixels(data)
  end
  self._pulseOverlayKey = key
  return self._pulseOverlayImage
end

-- Brightens the map where the link layer's pulses hold a colour white.
---@param layer table<string, unknown>
---@param status PokemonCareTradeStatus
---@param linkScrollY integer the engine's link layer offset
function NpcTradeRenderer:_drawPulses(layer, status, linkScrollY)
  if #status.pulses == 0 then
    return
  end
  local overlay = self:_pulseOverlay(layer, status, linkScrollY)
  local lg = assert(self._graphics)
  lg.push("all")
  lg.setBlendMode("add", "alphamultiply")
  lg.setColor(PULSE_ADD, PULSE_ADD, PULSE_ADD, 1)
  lg.draw(overlay, 0, 0)
  lg.pop()
end

-- Draws the 3D layer: the send/receive pokepic and the Poke Ball model, both
-- under the layer's brightness-up coefficient.
---@param status PokemonCareTradeStatus
function NpcTradeRenderer:_draw3dLayer(status)
  local lg = assert(self._graphics)
  local shader = nil
  if status.bg0Brightness > 0 then
    shader = assert(self._brightnessShader, "the trade renderer is released")
    shader:send("u_coefficient", status.bg0Brightness / BRIGHTNESS_FULL)
  end
  lg.push("all")
  self:_drawPictures(status.pictures, status.phase, shader)
  lg.pop()
  if shader ~= nil then
    -- The model composite is a straight RGBA canvas.
    ImageSampling.sendMaterialSampling(shader, nil)
  end
  local balloon = status.balloon
  if balloon ~= nil then
    local camera = assert(status.camera, "a drawn model carries its scene camera")
    assert(self._balloon, "the trade renderer realized its Poke Ball model"):draw(
      balloon,
      camera,
      status.edgeMarking,
      shader
    )
  end
end

-- The compiled line for one bank-179 index, with the source message-format
-- buffers filled from the two detached subjects and the trade profile name.
---@param messageId integer
---@param status PokemonCareTradeStatus
---@param playerName string
---@return string?
function NpcTradeRenderer:lineText(messageId, status, playerName)
  local messages = assert(self._manifest.messages, "the trade manifest carries its lines") --[[@as table]]
  for _, key in ipairs({ "send", "farewell", "received", "takeCare" }) do
    local line = assert(messages[key], "the trade manifest carries " .. key) --[[@as table]]
    if line.id == messageId then
      local text = assert(line.text --[[@as string]])
      text = text:gsub("{sent}", status.outgoing.nickname)
      text = text:gsub("{received}", status.incoming.nickname)
      return (text:gsub("{player}", playerName))
    end
  end
  return nil
end

-- Fades one screen through the master brightness (BeginNormalPaletteFade).
---@param master integer -16 (black) .. 16 (white)
function NpcTradeRenderer:_drawMasterBrightness(master)
  if master == 0 then
    return
  end
  local lg = assert(self._graphics)
  local level = master > 0 and 1 or 0
  lg.setShader()
  lg.setBlendMode("alpha", "alphamultiply")
  lg.setColor(level, level, level, math.abs(master) / BRIGHTNESS_FULL)
  lg.rectangle("fill", 0, 0, NpcTradeRenderer.REFERENCE_WIDTH, NpcTradeRenderer.REFERENCE_HEIGHT)
end

-- Draws the sub engine's screen at native coordinates: the scene's layers at
-- the sub map offset under the shared zoom, its own link layer, the streaks
-- on its sprite surface, and its pictures. A
-- screen whose planes are off stays black.
---@param status PokemonCareTradeStatus
function NpcTradeRenderer:_drawSubScreen(status)
  local lg = assert(self._graphics)
  local sub = status.sub
  lg.push("all")
  if not sub.visible then
    lg.setColor(0, 0, 0, 1)
    lg.rectangle("fill", 0, 0, NpcTradeRenderer.REFERENCE_WIDTH, NpcTradeRenderer.REFERENCE_HEIGHT)
    lg.pop()
    return
  end
  for _, layer in ipairs(self:_layers(status)) do
    if layer.link == true then
      if sub.linkVisible then
        self:_drawPulses(layer, status, 0)
      end
    else
      -- TradeSequence_ApplyBgZoom scales both engines' map layers alike.
      self:_drawLayer(layer, status, sub.bgScrollY, status.bgZoom)
    end
  end
  self:_drawStreaks(status, SUB_SURFACE_Y, function()
    return true
  end)
  self:_drawPictures(sub.pictures, status.phase)
  self:_drawMasterBrightness(status.masterBrightness)
  lg.pop()
  lg.setColor(1, 1, 1, 1)
end

-- Draws one immutable snapshot of the trade sequence on the host's panes: the
-- main engine on the screen the snapshot names and the sub engine on the
-- other, or the main engine alone on a native-like host.
---@param status PokemonCareTradeStatus
---@param playerName string the trade OT the source buffers by name
function NpcTradeRenderer:draw(status, playerName)
  local session = assert(self._session, "the trade renderer is released")
  session:resolve(self._measureDisplay(), status)
  local lg = assert(self._graphics)
  for _, pane in ipairs(session:plan().panes) do
    local renderer = self
    LogicalSurface.draw(lg --[[@as love.graphics]], pane.placement, function()
      if pane.id == MAIN.id or pane.id == status.mainScreen then
        renderer:_drawMainScreen(status, playerName)
      else
        renderer:_drawSubScreen(status)
      end
    end)
  end
  lg.setColor(1, 1, 1, 1)
end

-- The trade window's text ink: the borrowed font's own dialogue copy (slots
-- 1/2) over a transparent background, so the window fill shows through.
-- Headless recording doubles carry no font definition, so they keep the
-- audited fallback instead of failing the draw.
---@return { foreground: { r: number, g: number, b: number, a: number? }, shadow: { r: number, g: number, b: number, a: number? }, background: { r: number, g: number, b: number, a: number? } }
function NpcTradeRenderer:_tradePalette()
  local fontDef = self._text.fontDef
  if type(fontDef) == "table" then
    local palette = FieldTextRenderer.dialoguePalette(fontDef)
    palette.background = { r = 0, g = 0, b = 0, a = 0 }
    return palette
  end
  return TRADE_TEXT_PALETTE_FALLBACK
end

-- Draws one compiled bank-179 line inside the trade window: the source text
-- mode prints one window's worth of text per state, so embedded line breaks
-- start a new 16px row instead of printing a missing-glyph mark.
---@param box { x: number, y: number }
---@param line string the compiled line with its substitutions filled
function NpcTradeRenderer:_drawTradeLine(box, line)
  local palette = self:_tradePalette()
  local y = box.y + 2
  for row in (line .. "\n"):gmatch("(.-)\n") do
    if row ~= "" then
      self._text:drawTextWithPalette(row, box.x + 4, y, palette)
    end
    y = y + TRADE_LINE_HEIGHT
  end
end

-- Draws the main engine's screen at native 256x192 coordinates.
---@param status PokemonCareTradeStatus
---@param playerName string the trade OT the source buffers by name
function NpcTradeRenderer:_drawMainScreen(status, playerName)
  local lg = assert(self._graphics)
  lg.push("all")
  for _, layer in ipairs(self:_layers(status)) do
    if layer.link == true then
      if status.linkVisible then
        self:_drawPulses(layer, status, status.linkScrollY)
      end
    else
      self:_drawLayer(layer, status, status.bgScrollY, status.bgZoom)
    end
  end
  self:_drawObjects(status, true)
  self:_draw3dLayer(status)
  self:_drawObjects(status, false)

  -- The send and receive scenes frame their window when they print a line and
  -- clear frame and window together (ClearFrameAndWindow2); no other scene
  -- shows one.
  local window = self._window
  local messageId = status.messageId
  if window ~= nil and messageId ~= nil then
    local spec = assert(self._manifest.window, "the trade manifest carries its window") --[[@as table]]
    local box = {
      x = assert(spec.x) --[[@as number]],
      y = assert(spec.y) --[[@as number]],
      width = assert(spec.width) --[[@as number]],
      height = assert(spec.height) --[[@as number]],
    }
    window:drawWindow(box, self._frameIndex, self._text:windowBackgroundColor())
    local line = self:lineText(messageId, status, playerName)
    if line ~= nil then
      self:_drawTradeLine(box, line)
    end
  end

  self:_drawMasterBrightness(status.masterBrightness)
  lg.pop()
  lg.setColor(1, 1, 1, 1)
end

-- Releases the renderer's own GPU resources; the realized images, the field
-- text renderer and the framed window renderer belong to the field
-- presentation that created them.
function NpcTradeRenderer:release()
  if self._balloon ~= nil then
    self._balloon:release()
    self._balloon = nil
  end
  if self._pulseOverlayImage ~= nil then
    self._pulseOverlayImage:release()
    self._pulseOverlayImage = nil
    self._pulseOverlayData = nil
    self._pulseOverlayKey = nil
  end
  if self._layerQuad ~= nil then
    self._layerQuad:release()
    self._layerQuad = nil
  end
  if self._brightnessShader ~= nil then
    self._brightnessShader:release()
    self._brightnessShader = nil
  end
  if self._session ~= nil then
    self._session:dispose()
    self._session = nil
  end
  self._indexPlanes = {}
  self._quads = {}
end

return NpcTradeRenderer
