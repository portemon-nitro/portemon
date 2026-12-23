-- Renders the authentic HGSS Trainer Card front through one resolved
-- logical placement: the generated card atlas (`hgss.trainer_card.front`)
-- carries the source-selected card color/star backgrounds and the gender
-- portrait layers. The source overlay picks the background palette from the
-- player's star count and Pokedex ownership (HGSS palettes 0..5, or no-dex
-- palette 6), layers the gender portrait (source member 44 + screen 54/55)
-- over it, and prints the front windows from msgdata bank 727. The front
-- labels are the fixed card layout; the player name is right-aligned to
-- x=240, the five-digit trainer id is right-aligned to x=112, money carries
-- the source `$` prefix, the POKéDEX row appears only when the Pokedex is
-- obtained, the score and adventure-start date read from the authoritative
-- save facts, and play time follows the live two-space layout with the
-- source blinking colon. Construction is failure-safe: a missing card atlas
-- is a typed error, a quad failure after the image was created releases it
-- before rethrowing, and draw() restores every graphics state it touches.
-- The runtime-validated manifest is injected explicitly; this renderer never
-- reloads it from the cache.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local LogicalSurface = require("libs.ui.src.LogicalSurface")

---@class TrainerCardRenderer.AdventureDate
---@field year integer
---@field month integer
---@field day integer

---@class TrainerCardRenderer.Presentation
---@field open boolean?
---@field name string
---@field gender integer
---@field trainerId integer?
---@field visibleTrainerId integer
---@field money number
---@field playTimeSeconds number
---@field playTimeColonVisible boolean
---@field score number
---@field pokedexObtained boolean
---@field pokedexCount number
---@field stars integer
---@field adventureStartedAt TrainerCardRenderer.AdventureDate|false

---@class TrainerCardRenderer.AtlasRect
---@field x integer
---@field y integer
---@field width integer
---@field height integer

---@class TrainerCardRenderer.CardSurfaces
---@field background { noDex: TrainerCardRenderer.AtlasRect, stars: table<integer, TrainerCardRenderer.AtlasRect> }
---@field portrait { male: TrainerCardRenderer.AtlasRect, female: TrainerCardRenderer.AtlasRect }

---@class TrainerCardRenderer
---@field _graphics love.graphics
---@field _text FieldTextRenderer the shared glyph atlas/text drawing collaborator
---@field _pool table<string, unknown>? borrowed shared image owner behind the card atlas
---@field _cardLease table<string, unknown>? installed card-atlas borrow returned on release
---@field _cardImage love.Image?
---@field _backgroundQuads { noDex: love.Quad, stars: table<integer, love.Quad> }?
---@field _portraitQuads { male: love.Quad, female: love.Quad }?
---@field card TrainerCardRenderer.CardSurfaces the resolved manifest surfaces
local TrainerCardRenderer = {}
TrainerCardRenderer.__index = TrainerCardRenderer

-- The audited front label anchors (canonical 256x192 reference space). The
-- POKéDEX label is source-gated on the Pokedex-obtained bit.
TrainerCardRenderer.LABEL_ANCHORS = {
  { key = "id", text = "ID No.", x = 16, y = 24 },
  { key = "name", text = "NAME", x = 136, y = 24 },
  { key = "money", text = "MONEY", x = 16, y = 48 },
  { key = "pokedex", text = "POKéDEX", x = 16, y = 72, pokedexOnly = true },
  { key = "score", text = "SCORE", x = 16, y = 104 },
  { key = "time", text = "TIME", x = 16, y = 128 },
  { key = "adventure", text = "ADVENTURE STARTED", x = 16, y = 144 },
}
TrainerCardRenderer.NAME_RIGHT_EDGE = 240
TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE = 112
TrainerCardRenderer.TRAINER_ID_DIGITS = 5
TrainerCardRenderer.MONEY_RIGHT_EDGE = 152
TrainerCardRenderer.POKEDEX_RIGHT_EDGE = 152
TrainerCardRenderer.SCORE_RIGHT_EDGE = 152
TrainerCardRenderer.TIME_RIGHT_EDGE = 240
TrainerCardRenderer.ADVENTURE_RIGHT_EDGE = 240
TrainerCardRenderer.NARROW_SPACE = "\226\128\137"
-- Month abbreviations from msgdata bank 0239 (messages 0..11), including the
-- abridged periods and the period-less May.
TrainerCardRenderer.MONTH_NAMES_ABBR = {
  "Jan.",
  "Feb.",
  "Mar.",
  "Apr.",
  "May",
  "Jun.",
  "Jul.",
  "Aug.",
  "Sep.",
  "Oct.",
  "Nov.",
  "Dec.",
}

-- opts.cacheFs: version-scoped private cache holding the generated field-UI
-- class (card atlas G4IM); opts.manifest: the already-validated generated
-- field-UI manifest the runtime loaded once (FieldRuntime.uiManifest);
-- opts.text: the shared FieldTextRenderer (FieldState owns exactly one);
-- opts.graphics: injectable LÖVE graphics namespace so tests can record draw
-- calls; LÖVE itself remains an allowed presentation-layer dependency (the
-- Generated raster bytes enter through the shared image adapter).

-- The card atlas samples point-filtered and clamped, matching the direct
-- construction below, so pooled borrows draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Borrows one generated visual through the shared owner, waiting out its
-- classification without blocking the field longer than the bounded stall
-- budget. Failures name their path instead of drawing a blank visual.
---@param pool table<string, unknown>
---@param token integer shared-owner request token behind the borrow
---@param path string generated visual path behind diagnostics
---@param what string visual role behind diagnostics
---@return table<string, unknown> borrow resolving the immutable visual
local function acquireReady(pool, token, path, what)
  local stalled = 0
  while true do
    local status, failure = pool:poll(token)
    if status == "ready" then
      return pool:acquire(token)
    end
    if status == "failed" then
      error(what .. " missing at " .. path .. ": " .. tostring(failure), 0)
    end
    assert(status == "pending", "trainer card preparation reports pending or ready")
    stalled = stalled + 1
    if stalled > 10000 then
      error(what .. " stalled at " .. path, 0)
    end
    local timer = love and love.timer
    if timer ~= nil and timer.sleep ~= nil then
      timer.sleep(0.001)
    end
  end
end

---@param opts { cacheFs: CacheFs, manifest: table<string, unknown>, text: FieldTextRenderer, graphics?: love.graphics, imagePool?: table<string, unknown> }
---@return TrainerCardRenderer
function TrainerCardRenderer.new(opts)
  assert(
    type(opts) == "table" and opts.cacheFs and opts.cacheFs.read,
    "TrainerCardRenderer requires a CacheFs-shaped object"
  )
  local graphics = opts.graphics
  if graphics == nil then
    graphics = love and love.graphics
  end
  assert(graphics and graphics.newImage and graphics.newQuad, "TrainerCardRenderer requires love.graphics")
  local text = opts.text
  assert(text and type(text.drawText) == "function", "TrainerCardRenderer requires the shared FieldTextRenderer")
  local cacheFs = opts.cacheFs
  local manifest = opts.manifest
  assert(type(manifest) == "table", "TrainerCardRenderer requires the runtime-validated field-UI manifest")

  -- The generated field-UI class is a required renderer asset: the manifest
  -- names the card atlas and its semantic surfaces. The runtime boot already
  -- validates the full manifest; the renderer resolves what it draws.
  local trainerCard = assert(manifest.trainerCard, "the field-UI manifest must carry the trainer card section")
  local frontAsset = assert(
    manifest.assets[FieldUiAssetCache.ASSET.TRAINER_CARD_FRONT],
    "the field-UI manifest must carry the trainer card front asset"
  )
  local cardPath = assert(frontAsset.image, "the trainer card front asset must name an image path")

  local self = setmetatable({
    _graphics = graphics,
    _text = text,
    _pool = opts.imagePool,
    _cardLease = nil,
    _cardImage = nil,
    _backgroundQuads = nil,
    _portraitQuads = nil,
    card = {
      background = trainerCard.background,
      portrait = trainerCard.portrait,
    },
  }, TrainerCardRenderer)

  -- A missing card atlas is the existing named construction failure in
  -- every branch: the pooled borrow below never substitutes another image.
  local cardData = cacheFs:read(cardPath)
  if not cardData then
    self:release()
    Errors.raise(FieldErrors.FIELD_UI_TRAINER_CARD_FRONT_MISSING, "trainer card front missing at " .. cardPath, {
      path = cardPath,
    })
  end
  cardData = assert(cardData)
  local pool = opts.imagePool
  local ok, err = pcall(function()
    if pool ~= nil then
      -- The card atlas borrows the shared owner as an installed lease;
      -- quads stay renderer-owned geometry over the borrowed image.
      local token = pool:request(cardPath, POOLED_SAMPLER, "demand")
      local lease = acquireReady(pool, token, cardPath, "trainer card front")
      self._cardLease = lease
      self._cardImage = assert(lease.image, "shared borrows carry their resolved image")
      self._cardImage:setFilter("nearest", "nearest")
    else
      self._cardImage = ImageDerivative.imageFromBytes(cardData, cardPath, graphics)
      self._cardImage:setFilter("nearest", "nearest")
    end
    self:_buildQuads()
  end)
  if not ok then
    self:release()
    error(err)
  end
  return self
end

-- Builds the atlas quads for every source-selected background and portrait
-- surface. Geometry follows the manifest rects; logical draw origin stays
-- (0, 0) for every layer.
function TrainerCardRenderer:_buildQuads()
  local lg = assert(self._graphics)
  local card = assert(self._cardImage)
  local imageW, imageH = card:getWidth(), card:getHeight()
  local function quadFor(rect)
    return lg.newQuad(rect.x, rect.y, rect.width, rect.height, imageW, imageH)
  end
  local starQuads = {}
  for star = 0, 5 do
    starQuads[star] = quadFor(assert(self.card.background.stars[star], "trainer card star background " .. star))
  end
  self._backgroundQuads = {
    stars = starQuads,
    noDex = quadFor(assert(self.card.background.noDex, "trainer card no-dex background")),
  }
  self._portraitQuads = {
    male = quadFor(assert(self.card.portrait.male, "trainer card male portrait")),
    female = quadFor(assert(self.card.portrait.female, "trainer card female portrait")),
  }
end

---@param presentation table<string, unknown>
---@return TrainerCardRenderer.Presentation
local function validatePresentation(presentation)
  assert(type(presentation.name) == "string", "the card presentation requires the player name")
  assert(type(presentation.visibleTrainerId) == "number", "the card presentation requires the visible trainer id")
  assert(
    type(presentation.gender) == "number" and (presentation.gender == 0 or presentation.gender == 1),
    "the card presentation requires the player gender"
  )
  assert(type(presentation.money) == "number", "the card presentation requires money")
  assert(type(presentation.playTimeSeconds) == "number", "the card presentation requires play time")
  assert(
    type(presentation.playTimeColonVisible) == "boolean",
    "the card presentation requires the live-time colon state"
  )
  assert(type(presentation.score) == "number", "the card presentation requires the score")
  assert(type(presentation.pokedexObtained) == "boolean", "the card presentation requires the Pokedex-obtained flag")
  assert(type(presentation.pokedexCount) == "number", "the card presentation requires the Pokedex count")
  assert(
    type(presentation.stars) == "number"
      and presentation.stars % 1 == 0
      and presentation.stars >= 0
      and presentation.stars <= 5,
    "the card presentation requires a star count in 0..5"
  )
  local date = presentation.adventureStartedAt
  assert(
    date == false
      or (
        type(date) == "table"
        and type(date.year) == "number"
        and type(date.month) == "number"
        and date.month >= 1
        and date.month <= 12
        and type(date.day) == "number"
        and date.day >= 1
        and date.day <= 31
      ),
    "the card presentation requires the adventure-start date or false"
  )
  return presentation --[[@as TrainerCardRenderer.Presentation]]
end

---@param presentation TrainerCardRenderer.Presentation
---@return string
local function adventureText(presentation)
  local date = presentation.adventureStartedAt
  if date == false then
    return ""
  end
  local month = assert(TrainerCardRenderer.MONTH_NAMES_ABBR[date.month], "the card adventure-start month must be 1..12")
  return string.format("%s %02d, %04d", month, date.day, date.year)
end

-- Draws the canonical card front through the resolved placement: the card
-- background and gender portrait layers over the manifest surfaces, then
-- the audited labels and value prints in source order, all in logical
-- coordinates under one shared root transform. No-op (and no state touched)
-- when this renderer has no images. Restores canvas, shader, scissor,
-- blend, depth, wireframe, cull, and color afterwards.

---@param presentation table<string, unknown>?
---@param placement table<string, unknown>? the resolved full frame/clip placement
function TrainerCardRenderer:draw(presentation, placement)
  if not presentation or not self._cardImage then
    return
  end
  local view = validatePresentation(presentation)
  local lg = assert(self._graphics)
  assert(
    placement ~= nil and type(placement.frame) == "table" and type(placement.scale) == "number",
    "the card surface requires the placement record"
  )
  local backgroundQuad
  if view.pokedexObtained then
    backgroundQuad = assert(
      self
        ._backgroundQuads --[[@as table]]
        .stars
        [view.stars],
      "trainer card star quad is available"
    )
  else
    backgroundQuad = assert(
      self
        ._backgroundQuads --[[@as table]]
        .noDex,
      "trainer card no-dex quad is available"
    )
  end
  local portraitQuad = view.gender == 0
      and assert(
        self
          ._portraitQuads --[[@as table]]
          .male,
        "trainer card male portrait quad is available"
      )
    or assert(
      self
        ._portraitQuads --[[@as table]]
        .female,
      "trainer card female portrait quad is available"
    )

  local function drawLayer(quad)
    local cardLease = self._cardLease
    if cardLease ~= nil then
      ImageSampling.draw(lg, cardLease, quad, 0, 0)
    else
      lg.draw(assert(self._cardImage), quad, 0, 0)
    end
  end

  lg.push("all")
  LogicalSurface.draw(lg, placement, function()
    lg.setColor(1, 1, 1, 1)
    drawLayer(backgroundQuad)
    drawLayer(portraitQuad)
    for _, anchor in ipairs(TrainerCardRenderer.LABEL_ANCHORS) do
      if not anchor.pokedexOnly or view.pokedexObtained then
        self._text:drawText(anchor.text, anchor.x, anchor.y)
      end
    end
    local trainerId = string.format("%0" .. TrainerCardRenderer.TRAINER_ID_DIGITS .. "d", view.visibleTrainerId)
    self._text:drawText(trainerId, TrainerCardRenderer.TRAINER_ID_RIGHT_EDGE - self._text:textWidth(trainerId), 24)
    self._text:drawText(view.name, TrainerCardRenderer.NAME_RIGHT_EDGE - self._text:textWidth(view.name), 24)
    local money = "$" .. tostring(view.money)
    self._text:drawText(money, TrainerCardRenderer.MONEY_RIGHT_EDGE - self._text:textWidth(money), 48)
    if view.pokedexObtained then
      local count = tostring(view.pokedexCount)
      self._text:drawText(count, TrainerCardRenderer.POKEDEX_RIGHT_EDGE - self._text:textWidth(count), 72)
    end
    local score = tostring(view.score)
    self._text:drawText(score, TrainerCardRenderer.SCORE_RIGHT_EDGE - self._text:textWidth(score), 104)
    local totalMinutes = math.floor(view.playTimeSeconds / 60)
    local hours = math.floor(totalMinutes / 60)
    local minutes = totalMinutes % 60
    local hoursText = tostring(hours)
    assert(#hoursText <= 3, "the card play-time hours must fit the three-digit field")
    local hoursField = string.rep(TrainerCardRenderer.NARROW_SPACE, 3 - #hoursText) .. hoursText
    local timeText = hoursField .. "  " .. string.format("%02d", minutes)
    local timeX = TrainerCardRenderer.TIME_RIGHT_EDGE - self._text:textWidth(timeText)
    self._text:drawText(timeText, timeX, 128)
    if view.playTimeColonVisible then
      local colonX = timeX + self._text:textWidth(hoursField) + 1
      self._text:drawText(":", colonX, 128)
    end
    if view.adventureStartedAt ~= false then
      local dateText = adventureText(view)
      self._text:drawText(dateText, TrainerCardRenderer.ADVENTURE_RIGHT_EDGE - self._text:textWidth(dateText), 144)
    end
  end)
  lg.pop()
end

function TrainerCardRenderer:release()
  local pool = self._pool
  self._pool = nil
  local lease = self._cardLease
  self._cardLease = nil
  if pool ~= nil then
    if lease ~= nil then
      pool:release(lease)
    end
  elseif self._cardImage and self._cardImage.release then
    self._cardImage:release()
  end
  self._cardImage = nil
  self._backgroundQuads = nil
  self._portraitQuads = nil
end

return TrainerCardRenderer
