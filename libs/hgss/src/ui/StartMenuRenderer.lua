-- Renders the Start Menu SUB selector through a resolved placement record.
-- The generated field-UI manifest carries the retail icon table, shared icon
-- atlas, focus-shake translation tracks, and SUB chrome. The renderer
-- composes the background, action art, and labels; the selected action draws
-- its selected visual (the retail palette-bank highlight), and a focus shake
-- in the presentation rides the shaken icon along the manifest track for the
-- track's duration. All geometry comes from the manifest as well; source
-- coordinates are never repeated here. Drawing and input use the same
-- resolved placement record. Construction is failure-safe and drawing
-- restores every graphics state it touches.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local LogicalSurface = require("libs.ui.src.LogicalSurface")

---@class StartMenuRenderer
---@field _graphics love.graphics
---@field _text FieldTextRenderer the shared text collaborator (drawTextWithPalette/textWidth)
---@field _labelPalette { foreground: { r: number, g: number, b: number, a: number? }, shadow: { r: number, g: number, b: number, a: number? }, background: { r: number, g: number, b: number, a: number? } } the generated label roles from the manifest start menu record
---@field _images love.Image[] every acquired image, released exactly once
---@field _imageByAsset table<string, love.Image> acquired images by manifest asset id
---@field _leases table<integer, table<string, unknown>>? installed chrome leases returned on release
---@field _leaseByAsset table<string, table<string, unknown>>? installed chrome leases by manifest asset id behind sampler draws
---@field _pool table<string, unknown>? the borrowed shared image owner; nil keeps eager construction
---@field _quads table<string, love.Quad> quads by asset id plus rect
---@field _subImage love.Image?
---@field _subQuad love.Quad?
---@field _subAsset string?
---@field _pokeImage love.Image?
---@field _pokeQuad love.Quad?
---@field _pokeAsset string?
---@field _ringingAsset string?
---@field _ringingImage love.Image? the acquired ringing atlas, when the manifest projects it
---@field _ringingQuads love.Quad[]? one quad per compiled ringing frame
---@field _ringingOffset { x: number, y: number }? the opening ringing frame offset
---@field _ringingNotification table<string, unknown>? the active notification view for the current draw only
---@field menu StartMenuRenderer.Menu the resolved manifest surface geometry
local StartMenuRenderer = {}
StartMenuRenderer.__index = StartMenuRenderer

-- opts.cacheFs: version-scoped private cache holding the generated field-UI
-- class (Start Menu G4IM rasters); opts.manifest: the already-validated generated
-- field-UI manifest the runtime loaded once (FieldRuntime.uiManifest);
-- opts.text: the shared text collaborator drawing caller-resolved labels;
-- opts.graphics: injectable LÖVE graphics namespace so tests can record draw
-- calls; LÖVE itself remains an allowed presentation-layer dependency (the
-- Generated raster bytes enter through the shared image adapter).

---@param opts { cacheFs: CacheFs, manifest: table<string, unknown>, text: unknown, graphics?: unknown, imagePool?: table<string, unknown>, selectionCursor?: table<string, unknown> }
---@return StartMenuRenderer
function StartMenuRenderer.new(opts)
  assert(
    type(opts) == "table" and opts.cacheFs and opts.cacheFs.read,
    "StartMenuRenderer requires a CacheFs-shaped object"
  )
  local graphics = opts.graphics
  if graphics == nil then
    graphics = love and love.graphics
  end
  assert(graphics and graphics.newImage and graphics.newQuad, "StartMenuRenderer requires love.graphics")
  ---@cast graphics love.graphics
  local cacheFs = opts.cacheFs
  local manifest = opts.manifest
  assert(type(manifest) == "table", "StartMenuRenderer requires the runtime-validated field-UI manifest")
  local text = opts.text
  assert(
    text and type(text.drawTextWithPalette) == "function" and type(text.textWidth) == "function",
    "StartMenuRenderer requires the shared text collaborator"
  )
  -- The label colors are the generated start menu record, never the
  -- field font palette: the label windows resolve their retail slots
  -- through the SUB background palette bank, which the producer publishes
  -- as source-independent roles. The background role stays transparent so
  -- glyph background-class pixels reveal the already-rendered chrome.
  -- The generated field-UI class is a required renderer asset: the manifest
  -- names the SUB chrome and every icon visual atlas. The runtime boot
  -- already validated the full manifest; the renderer resolves what it
  -- draws.
  local startMenu = assert(manifest.startMenu, "the field-UI manifest must carry the start menu section")
  local labelPalette = assert(startMenu.labelPalette, "the field-UI manifest must carry the start menu label palette")
  assert(
    type(labelPalette.foreground) == "table"
      and type(labelPalette.shadow) == "table"
      and type(labelPalette.background) == "table",
    "the start menu label palette must carry its foreground, shadow, and background roles"
  )
  local interactive =
    assert(startMenu.interactive, "the field-UI manifest must carry the start menu interactive record")
  local iconTable = assert(startMenu.iconTable, "the field-UI manifest must carry the start menu icon table")
  local chrome = assert(startMenu.chrome and startMenu.chrome.sub, "the start menu must carry its sub chrome")
  local chromeAsset = assert(chrome.asset, "the start menu sub chrome must name an asset")

  local actionIcons = startMenu.actionIcons
  local pool = opts.imagePool
  local selectionCursor = opts.selectionCursor
  if selectionCursor ~= nil then
    assert(type(selectionCursor) == "table", "the Running Shoes selection cursor must be a record")
    assert(type(selectionCursor.states) == "table", "the Running Shoes cursor must carry its animation states")
  end
  local self = setmetatable({
    _graphics = graphics,
    _text = text,
    _labelPalette = labelPalette,
    _images = {},
    _imageByAsset = {},
    _leases = pool ~= nil and {} or nil,
    _leaseByAsset = pool ~= nil and {} or nil,
    _pool = pool,
    _quads = {},
    _subImage = nil,
    _subQuad = nil,
    _pokeImage = nil,
    _pokeQuad = nil,
    _ringingImage = nil,
    _ringingQuads = nil,
    _ringingNotification = nil,
    _selectionCursor = selectionCursor,
    menu = {
      interactive = interactive,
      iconTable = iconTable,
      focusShake = assert(startMenu.focusShake, "the field-UI manifest must carry the focus shake record"),
      confirmHop = assert(startMenu.confirmHop, "the field-UI manifest must carry the confirm hop record"),
      runningShoes = assert(startMenu.runningShoes, "the field-UI manifest must carry the Running Shoes toggle"),
      registeredItems = assert(startMenu.registeredItems, "the field-UI manifest must carry the registered-item tabs"),
      bugContest = startMenu.bugContest,
      phoneNotification = startMenu.phoneNotification,
      pokegearIcon = type(actionIcons) == "table" and actionIcons["vanilla.pokegear"] or nil,
      selectionCursor = selectionCursor,
    },
  }, StartMenuRenderer)

  local ok, err = pcall(function()
    self:_acquire(cacheFs, manifest, startMenu, chromeAsset)
  end)
  if not ok then
    self:release()
    error(err)
  end
  return self
end

-- Every start menu visual samples point-filtered and clamped, matching
-- the eager acquisition below, so pooled leases draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Borrows one manifest asset from the shared image owner, yielding to the
-- worker until the chrome resolves. Failures release through the
-- constructor unwinding below, never a partial chrome set.
---@param self StartMenuRenderer
---@param pool table<string, unknown>
---@param manifest table<string, unknown>
---@param assetId string
---@param code string
---@param what string
---@return love.Image
local function acquirePooledAsset(self, pool, manifest, assetId, code, what)
  if self._imageByAsset[assetId] ~= nil then
    return assert(self._imageByAsset[assetId])
  end
  assert(self._leases ~= nil, "pooled chrome tracks its installed leases")
  local entry = assert(manifest.assets[assetId], "the field-UI manifest must carry " .. what)
  local path = assert(entry.image, what .. " must name an image path")
  local token = pool:request(path, POOLED_SAMPLER, "demand")
  local stalled = 0
  while true do
    local status, failure = pool:poll(token)
    if status == "ready" then
      local lease = pool:acquire(token)
      self._leases[#self._leases + 1] = lease
      assert(self._leaseByAsset ~= nil, "pooled chrome tracks its leases by asset")
      self._leaseByAsset[assetId] = lease
      local image = assert(lease.image, "shared leases carry their resolved image")
      image:setFilter("nearest", "nearest")
      self._images[#self._images + 1] = image
      self._imageByAsset[assetId] = image
      return image
    end
    if status == "failed" then
      if failure == nil then
        Errors.raise(code, what .. " missing at " .. path, { path = path })
      end
      error(what .. " missing at " .. path .. ": " .. tostring(failure), 0)
    end
    assert(status == "pending", "start menu preparation reports pending or ready")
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

-- Borrows one path-addressed image from the shared image owner, yielding
-- until it resolves. The Apricorn selection cursor frames live in the
-- Apricorn Box derived cache by path, not in the field-UI manifest asset
-- table, so cursor acquisition resolves paths directly.
---@param self StartMenuRenderer
---@param pool table<string, unknown>
---@param path string
---@param code string
---@param what string
---@return love.Image
local function acquirePooledPath(self, pool, path, code, what)
  if self._imageByAsset[path] ~= nil then
    return assert(self._imageByAsset[path])
  end
  assert(self._leases ~= nil, "pooled chrome tracks its installed leases")
  local token = pool:request(path, POOLED_SAMPLER, "demand")
  local stalled = 0
  while true do
    local status, failure = pool:poll(token)
    if status == "ready" then
      local lease = pool:acquire(token)
      self._leases[#self._leases + 1] = lease
      assert(self._leaseByAsset ~= nil, "pooled chrome tracks its leases by asset")
      self._leaseByAsset[path] = lease
      local image = assert(lease.image, "shared leases carry their resolved image")
      image:setFilter("nearest", "nearest")
      self._images[#self._images + 1] = image
      self._imageByAsset[path] = image
      return image
    end
    if status == "failed" then
      if failure == nil then
        Errors.raise(code, what .. " missing at " .. path, { path = path })
      end
      error(what .. " missing at " .. path .. ": " .. tostring(failure), 0)
    end
    assert(status == "pending", "start menu preparation reports pending or ready")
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

-- Acquires the SUB chrome, every icon visual atlas, and the optional
-- poke-icon image, then builds every visual quad. Any failure releases
-- everything acquired so far before the constructor rethrows.
---@param cacheFs CacheFs
---@param manifest table<string, unknown>
---@param startMenu table<string, unknown>
---@param chromeAsset string
function StartMenuRenderer:_acquire(cacheFs, manifest, startMenu, chromeAsset)
  local graphics = assert(self._graphics)
  local pool = self._pool
  local function acquire(assetId, code, what)
    if pool ~= nil then
      return acquirePooledAsset(self, pool, manifest, assetId, code, what)
    end
    if self._imageByAsset[assetId] ~= nil then
      return assert(self._imageByAsset[assetId])
    end
    local entry = assert(manifest.assets[assetId], "the field-UI manifest must carry " .. what)
    local path = assert(entry.image, what .. " must name an image path")
    local data = cacheFs:read(path)
    if not data then
      Errors.raise(code, what .. " missing at " .. path, { path = path })
    end
    data = assert(data)
    local image = ImageDerivative.imageFromBytes(data, path, graphics)
    image:setFilter("nearest", "nearest")
    self._images[#self._images + 1] = image
    self._imageByAsset[assetId] = image
    return image
  end
  local subImage = acquire(chromeAsset, FieldErrors.FIELD_UI_START_MENU_CHROME_MISSING, "the start menu sub chrome")
  self._subImage = subImage
  self._subAsset = chromeAsset
  self._subQuad =
    graphics.newQuad(0, 0, subImage:getWidth(), subImage:getHeight(), subImage:getWidth(), subImage:getHeight())
  local function quadFor(assetId, rect)
    local key = assetId .. "\0" .. rect.x .. "," .. rect.y .. "," .. rect.width .. "," .. rect.height
    local quad = self._quads[key]
    if quad == nil then
      local image = acquire(assetId, FieldErrors.FIELD_UI_START_MENU_ICONS_MISSING, "the start menu icon atlas")
      quad = graphics.newQuad(rect.x, rect.y, rect.width, rect.height, image:getWidth(), image:getHeight())
      self._quads[key] = quad
    end
    return quad
  end
  for _, row in ipairs(assert(startMenu.iconTable, "the start menu must carry its icon table")) do
    if row.art == "sprite" then
      local visual = assert(row.visual, "a sprite icon row must carry its composed visual")
      for _, state in ipairs({ visual.normal, visual.selected }) do
        quadFor(assert(state.asset, "an icon visual must name its atlas"), assert(state.rect))
      end
      if row.variants ~= nil and row.variants.female ~= nil then
        for _, state in ipairs({ row.variants.female.normal, row.variants.female.selected }) do
          quadFor(assert(state.asset, "an icon visual must name its atlas"), assert(state.rect))
        end
      end
    end
  end
  local shoes = assert(startMenu.runningShoes, "the start menu must carry its Running Shoes toggle")
  for _, part in ipairs({ shoes.button, shoes.indicator }) do
    for _, state in ipairs({ part.off, part.on }) do
      quadFor(assert(state.asset, "a Running Shoes visual must name its atlas"), assert(state.rect))
    end
  end
  for _, tab in ipairs(self.menu.registeredItems) do
    local visual = tab.button.visual
    quadFor(assert(visual.asset, "a registered-item tab visual must name its atlas"), assert(visual.rect))
  end
  local selectionCursor = self._selectionCursor
  if selectionCursor ~= nil then
    assert(
      type(selectionCursor.states) == "table",
      "the Running Shoes selection cursor must carry its animation states"
    )
    for _, state in pairs(selectionCursor.states) do
      assert(
        type(state) == "table" and type(state.frames) == "table" and #state.frames >= 1,
        "a cursor state needs frames"
      )
      assert(type(state.totalTicks) == "number" and state.totalTicks >= 1, "a cursor state needs its total tick count")
      for _, frame in ipairs(state.frames) do
        assert(type(frame.image) == "string", "a cursor frame must name its image path")
        assert(type(frame.durationTicks) == "number" and frame.durationTicks >= 1, "a cursor frame needs its duration")
        local path = frame.image
        if pool ~= nil then
          acquirePooledPath(
            self,
            pool,
            path,
            FieldErrors.FIELD_UI_START_MENU_ICONS_MISSING,
            "the Running Shoes selection cursor"
          )
        else
          if self._imageByAsset[path] == nil then
            local data = cacheFs:read(path)
            if not data then
              Errors.raise(
                FieldErrors.FIELD_UI_START_MENU_ICONS_MISSING,
                "the Running Shoes selection cursor missing at " .. path,
                { path = path }
              )
            end
            data = assert(data)
            local image = ImageDerivative.imageFromBytes(data, path, graphics)
            image:setFilter("nearest", "nearest")
            self._images[#self._images + 1] = image
            self._imageByAsset[path] = image
          end
        end
      end
    end
  end
  local notification = startMenu.phoneNotification
  if type(notification) == "table" and type(notification.ringing) == "table" then
    local ringing = notification.ringing --[[@as table<string, unknown>]]
    if type(ringing.asset) == "string" and manifest.assets[ringing.asset] ~= nil then
      local ringingImage =
        acquire(ringing.asset, FieldErrors.FIELD_UI_START_MENU_ICONS_MISSING, "the start menu ringing atlas")
      self._ringingImage = ringingImage
      self._ringingAsset = ringing.asset
      assert(type(ringing.frames) == "table", "ringing frames are compiled")
      local frames = ringing.frames --[[@as table<integer, unknown>]]
      local quads = {}
      local openingOffset = nil
      for _, frame in ipairs(frames) do
        local entry = frame --[[@as { rect: { x: number, y: number, width: number, height: number }, offset: { x: number, y: number } }]]
        local rect = entry.rect
        local offset = entry.offset
        quads[#quads + 1] =
          graphics.newQuad(rect.x, rect.y, rect.width, rect.height, ringingImage:getWidth(), ringingImage:getHeight())
        if openingOffset == nil then
          openingOffset = { x = offset.x, y = offset.y }
        end
      end
      self._ringingQuads = quads
      self._ringingOffset = assert(openingOffset, "the ringing projection carries its opening frame")
    end
  end
  if startMenu.pokeIcons ~= nil and startMenu.pokeIcons.asset ~= nil then
    local pokeAsset = startMenu.pokeIcons.asset
    if manifest.assets[pokeAsset] ~= nil then
      self._pokeImage =
        acquire(pokeAsset, FieldErrors.FIELD_UI_START_MENU_POKE_ICONS_MISSING, "the start menu poke icons")
      self._pokeAsset = pokeAsset
      local pokeImage = assert(self._pokeImage)
      self._pokeQuad =
        graphics.newQuad(0, 0, pokeImage:getWidth(), pokeImage:getHeight(), pokeImage:getWidth(), pokeImage:getHeight())
    end
  end
end

-- One retail icon wobble track at a fixed-tick age: the covering frame's
-- translation and whether the track is still playing. Expired tracks rest
-- at zero, so a played-out wobble draws its icon back at the anchor.
---@param track StartMenuRenderer.ShakeTrack
---@param age integer
---@return integer, integer, boolean the translation plus the track liveness
local function trackOffset(track, age)
  local remaining = age
  for _, frame in ipairs(assert(track.frames, "a wobble track must carry frames")) do
    if remaining < frame.duration then
      return frame.dx, frame.dy, true
    end
    remaining = remaining - frame.duration
  end
  return 0, 0, false
end

-- The retail focus-change wobble for one icon: the manifest track frame
-- covering the shake age, or zero when the track has played out. The
-- controller arms the shake with the newly focused icon, axis, and age in
-- fixed ticks; the track durations are the source animation frame lengths.
---@param shake { position: integer, axis: string, age: integer }?
---@param actionPosition integer
---@return integer, integer, boolean the translation plus the track liveness
function StartMenuRenderer:_shakeOffset(shake, actionPosition)
  if shake == nil or shake.position ~= actionPosition then
    return 0, 0, false
  end
  local track = assert(self.menu.focusShake[shake.axis], "the focus shake axis is outside the generated tracks")
  return trackOffset(track, shake.age)
end

-- The retail confirm hop for one icon: the manifest hop frame covering the
-- hop age, or zero when the hop has played out. The hop replaces the shake
-- on the retail sprite, so a live hop wins over a live shake on the same
-- icon.
---@param hop { position: integer, age: integer }?
---@param actionPosition integer
---@return integer, integer, boolean the translation plus the track liveness
function StartMenuRenderer:_hopOffset(hop, actionPosition)
  if hop == nil or hop.position ~= actionPosition then
    return 0, 0, false
  end
  return trackOffset(assert(self.menu.confirmHop, "the confirm hop requires its generated track"), hop.age)
end

---@param assetId string
---@param rect FieldDialogueTheme.Rect
---@return love.Quad
function StartMenuRenderer:_quadFor(assetId, rect)
  local key = assetId .. "\0" .. rect.x .. "," .. rect.y .. "," .. rect.width .. "," .. rect.height
  return assert(self._quads[key], "a start menu icon visual must have a built quad")
end

-- One chrome/atlas draw through the shared exact sampler when the asset
-- is a pooled borrow, else the unchanged eager raw draw.
---@param assetId string? manifest asset behind the image, nil when eager-only
---@param image love.Image
---@param quad love.Quad
---@param x number
---@param y number
function StartMenuRenderer:_drawAtlas(assetId, image, quad, x, y)
  local lg = assert(self._graphics)
  local byAsset = self._leaseByAsset
  local lease = assetId ~= nil and byAsset ~= nil and byAsset[assetId] or nil
  if lease ~= nil then
    ImageSampling.draw(lg, lease, quad, x, y)
    return
  end
  lg.draw(image, quad, x, y)
end

-- One presented action's icon draw: the composed visual for the action's
-- source position at the position's source anchor plus the visual's
-- source-relative offset, through the gender-conditional variant when the
-- row carries one and the presentation selects the female art. The selected
-- action draws its selected visual; every other action draws its normal
-- visual. Text-only rows draw no shared icon art.
---@param action table<string, unknown>
---@param selectedPosition integer?
---@param gender string?
---@param focusShake { position: integer, axis: string, age: integer }?
---@param confirmHop { position: integer, age: integer }?
function StartMenuRenderer:_drawActionIcon(action, selectedPosition, gender, focusShake, confirmHop)
  local menu = self.menu
  local iconTable = assert(menu.iconTable, "the icon presentation requires the icon contract")
  local positions = assert(menu.interactive and menu.interactive.positions, "the icon presentation requires positions")
  assert(type(action.icon) == "number" and action.icon % 1 == 0, "a presented action needs an icon index")
  assert(type(action.position) == "number" and action.position % 1 == 0, "a presented action needs its position")
  local row = assert(iconTable[action.icon + 1], "icon " .. tostring(action.icon) .. " is outside the icon table")
  if row.art == "text" then
    return
  end
  local record =
    assert(positions[action.position], "position " .. tostring(action.position) .. " is outside the position set")
  local shakeX, shakeY = self:_shakeOffset(focusShake, action.position)
  local hopX, hopY, hopActive = self:_hopOffset(confirmHop, action.position)
  if hopActive then
    shakeX, shakeY = hopX, hopY
  end
  if row.art == "poke_icon" then
    if self._pokeImage ~= nil then
      self:_drawAtlas(
        self._pokeAsset,
        self._pokeImage,
        assert(self._pokeQuad),
        record.anchor.x + shakeX,
        record.anchor.y + shakeY
      )
    end
    return
  end
  -- While an incoming call rings, the Pokegear entry renders the compiled
  -- ringing frame instead of its normal/selected visual. Every other
  -- action, and every draw without an active notification, keeps the
  -- source sequence. The renderer never queries phone state or advances
  -- ring timing: the presentation carries the detached notification view.
  local ringing = self._ringingNotification
  if
    ringing ~= nil
    and (action.id == "vanilla.pokegear" or action.icon == self.menu.pokegearIcon)
    and self._ringingImage ~= nil
    and self._ringingQuads ~= nil
  then
    local ringPosition =
      assert(positions[action.position], "position " .. tostring(action.position) .. " is outside the position set")
    local offset = assert(self._ringingOffset, "the ringing projection carries its opening offset")
    self:_drawAtlas(
      self._ringingAsset,
      assert(self._ringingImage),
      self._ringingQuads[1],
      ringPosition.anchor.x + offset.x,
      ringPosition.anchor.y + offset.y
    )
    return
  end
  local visual = assert(row.visual, "a sprite icon row must carry its composed visual")
  if gender == "female" and row.variants ~= nil and row.variants.female ~= nil then
    visual = row.variants.female
  end
  local state = action.position == selectedPosition and visual.selected or visual.normal
  local asset = assert(state.asset, "an icon visual must name its atlas")
  local rect = assert(state.rect, "an icon visual must carry its atlas rect")
  local offset = assert(state.offset, "an icon visual must carry its frame offset")
  self:_drawAtlas(
    asset,
    assert(self._imageByAsset[asset]),
    self:_quadFor(asset, rect),
    record.anchor.x + offset.x + shakeX,
    record.anchor.y + offset.y + shakeY
  )
end

-- The Running Shoes toggle: the button body then the lock indicator, each
-- at its generated anchor plus the visual's source-relative offset, in the
-- off or on state of the live auto-run lock.
---@param locked boolean
function StartMenuRenderer:_drawRunningShoes(locked)
  local shoes = assert(self.menu.runningShoes, "the Running Shoes presentation requires its record")
  for _, part in ipairs({ shoes.button, shoes.indicator }) do
    local state = locked and part.on or part.off
    self:_drawAtlas(
      state.asset,
      assert(self._imageByAsset[state.asset]),
      self:_quadFor(state.asset, state.rect),
      part.anchor.x + state.offset.x,
      part.anchor.y + state.offset.y
    )
  end
end

-- The registered-item tabs in slot order: each registered item draws its
-- slot's tab, then its item icon from the borrowed item icon atlas at the
-- slot's icon anchor, above the tab like the retail sprite priorities.
---@param iconKeys string[] the registered items' icon keys in slot order
---@param itemIcons ItemIconAssetProvider the borrowed item icon atlas
function StartMenuRenderer:_drawRegisteredItems(iconKeys, itemIcons)
  local tabs = self.menu.registeredItems
  local lg = assert(self._graphics)
  for slot, iconKey in ipairs(iconKeys) do
    local tab = assert(tabs[slot], "registered item " .. slot .. " is outside the generated tabs")
    local visual = tab.button.visual
    self:_drawAtlas(
      visual.asset,
      assert(self._imageByAsset[visual.asset]),
      self:_quadFor(visual.asset, visual.rect),
      tab.button.anchor.x + visual.offset.x,
      tab.button.anchor.y + visual.offset.y
    )
    local quad = itemIcons:quadFor(iconKey)
    local handle = itemIcons:handle()
    if handle ~= nil then
      ImageSampling.draw(lg, handle, quad, tab.iconAnchor.x, tab.iconAnchor.y)
    else
      lg.draw(itemIcons:image(), quad, tab.iconAnchor.x, tab.iconAnchor.y)
    end
  end
end

-- Draws one caller-resolved label centered in its generated window
-- through the label palette, like the action labels above it.
---@param text string
---@param window { x: integer, y: integer, width: integer, height: integer }
function StartMenuRenderer:_drawCenteredWindowLabel(text, window)
  local textRenderer = assert(self._text, "the bug-contest presentation requires the shared text collaborator")
  local width = textRenderer:textWidth(text)
  textRenderer:drawTextWithPalette(
    text,
    window.x + (window.width - width) / 2,
    window.y,
    assert(self._labelPalette, "the bug-contest presentation requires the resolved label palette")
  )
end

-- The retail bug-contest touchscreen info: the Sport Ball icon at its
-- generated anchor with the count label centered in its window, and,
-- once a catch is held, the caught mon icon at its repositioned anchor
-- with its level label. The mon icon draws only while its page is
-- prepared; preparation is demanded at menu composition and lands
-- without blocking the menu.
---@param facts { ballIconKey: string, countLabel: string, heldIconKey?: string, levelLabel?: string }
---@param itemIcons ItemIconAssetProvider
---@param monIcons MonIconAssetProvider?
function StartMenuRenderer:_drawBugContestInfo(facts, itemIcons, monIcons)
  local section = assert(self.menu.bugContest, "the bug-contest info requires its generated manifest section")
  local lg = assert(self._graphics)
  local ballAnchor = assert(section.ballAnchor, "the bug-contest ball anchor requires its generated record")
  local ballQuad = itemIcons:quadFor(facts.ballIconKey)
  local ballHandle = itemIcons:handle()
  if ballHandle ~= nil then
    ImageSampling.draw(lg, ballHandle, ballQuad, ballAnchor.x, ballAnchor.y)
  else
    lg.draw(itemIcons:image(), ballQuad, ballAnchor.x, ballAnchor.y)
  end
  self:_drawCenteredWindowLabel(facts.countLabel, assert(section.countWindow))
  if facts.heldIconKey ~= nil then
    local icons = assert(monIcons, "the held contest catch requires the mon icon atlas")
    if icons:isPrepared(facts.heldIconKey) then
      local monAnchor = assert(section.monAnchor, "the contest mon anchor requires its generated record")
      local quad = icons:quadFor(facts.heldIconKey, 1)
      local handle = icons:handleFor(facts.heldIconKey)
      if handle ~= nil then
        ImageSampling.draw(lg, handle, quad, monAnchor.x, monAnchor.y)
      else
        lg.draw(icons:image(facts.heldIconKey), quad, monAnchor.x, monAnchor.y)
      end
    end
    self:_drawCenteredWindowLabel(assert(facts.levelLabel), assert(section.levelWindow))
  end
end

-- Rejects a malformed registered-item presentation before anything draws.
---@param iconKeys unknown
---@param itemIcons unknown
local function checkRegisteredItems(iconKeys, itemIcons)
  if iconKeys == nil then
    return
  end
  assert(type(iconKeys) == "table" and #iconKeys <= 2, "the registered items are at most two icon keys")
  for _, iconKey in ipairs(iconKeys) do
    assert(type(iconKey) == "string", "a registered item presents its icon key")
  end
  assert(
    #iconKeys == 0 or (type(itemIcons) == "table" and type(itemIcons.quadFor) == "function"),
    "registered items draw through the borrowed item icon atlas"
  )
end

-- The canonical bounds of the shortcut cluster: the Running Shoes button and
-- indicator plus every registered-item tab, which together frame the icons.
---@param startMenu table<string, unknown> the validated field-UI start menu section
---@return LayoutGeometry.Rect
function StartMenuRenderer.shortcutBounds(startMenu)
  local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
  local function include(anchor, visual)
    local x = anchor.x + visual.offset.x
    local y = anchor.y + visual.offset.y
    left, top = math.min(left, x), math.min(top, y)
    right, bottom = math.max(right, x + visual.rect.width), math.max(bottom, y + visual.rect.height)
  end
  local shoes = assert(startMenu.runningShoes, "the start menu must carry its Running Shoes toggle")
  for _, part in ipairs({ shoes.button, shoes.indicator }) do
    include(part.anchor, part.off)
    include(part.anchor, part.on)
  end
  for _, tab in ipairs(assert(startMenu.registeredItems, "the start menu must carry its registered-item tabs")) do
    include(tab.button.anchor, tab.button.visual)
  end
  return { x = left, y = top, width = right - left, height = bottom - top }
end

-- Draws only the shortcut cluster (the Running Shoes toggle when present and
-- the registered-item tabs) through the placement record, without the menu
-- chrome or any action.
---@param presentation { runningShoes: { locked: boolean }?, registeredItems: string[] }
---@param placement LayoutGeometry.Placement the resolved content placement
---@param itemIcons ItemIconAssetProvider? the borrowed item icon atlas, required with registered items
function StartMenuRenderer:drawShortcuts(presentation, placement, itemIcons)
  if not self._subImage then
    return
  end
  local shoes = presentation.runningShoes
  assert(shoes == nil or type(shoes.locked) == "boolean", "Running Shoes presentation needs its lock")
  checkRegisteredItems(presentation.registeredItems, itemIcons)
  local lg = assert(self._graphics)
  lg.push("all")
  LogicalSurface.draw(lg, placement, function()
    lg.setColor(1, 1, 1, 1)
    if shoes ~= nil then
      self:_drawRunningShoes(shoes.locked)
    end
    self:_drawRegisteredItems(presentation.registeredItems, assert(itemIcons))
  end)
  lg.pop()
end

--- The shortcut focus cursor: the animated Apricorn Box hand (sequence 3)
-- parked against the focused target's top edge, nudged right of center like
-- the retail Box nudges its cursor +4 right of the selected apricorn.
-- Sequence 3 is the only looping idle cursor; 0 is a 64x32 button bar and
-- 4/5 are single-frame transition poses. The G2D cell offsets are DS
-- sprite-origin relative and meaningless against a button rect, so
-- placement uses image bounds only: centered plus a small right nudge,
-- image bottom overlapping the target top so the hand touches its target
-- instead of floating high.
---@param animationTick integer? the fixed-tick cursor clock; defaults to the opening frame
---@param targetLeft number the focused target button's left edge
---@param targetTop number the focused target button's top edge
---@param targetWidth number the focused target button's width
function StartMenuRenderer:_drawShortcutFocus(animationTick, targetLeft, targetTop, targetWidth)
  local cursor = self._selectionCursor
  if cursor == nil then
    return
  end
  assert(type(cursor.states) == "table", "the Running Shoes cursor must carry its animation states")
  local state = cursor.states[3] or cursor.states[0] or cursor.states[4] or cursor.states[5]
  if state == nil then
    for _, candidate in pairs(cursor.states) do
      state = candidate
      break
    end
  end
  state = assert(state, "the Running Shoes cursor requires a compiled sequence")
  local totalTicks = assert(state.totalTicks, "a cursor state needs its total tick count")
  local frames = assert(state.frames, "a cursor state needs frames")
  local tick = animationTick or 0
  assert(
    type(tick) == "number" and tick % 1 == 0 and tick >= 0,
    "the Running Shoes cursor tick must be a non-negative integer"
  )
  local elapsed = tick % totalTicks
  local frame = nil
  for _, candidate in ipairs(frames) do
    if elapsed < assert(candidate.durationTicks, "a cursor frame needs its duration") then
      frame = candidate
      break
    end
    elapsed = elapsed - candidate.durationTicks
  end
  frame = assert(frame or frames[#frames], "a cursor state needs frames")
  local cursorX = targetLeft + (targetWidth - frame.width) / 2 + 8
  local cursorY = targetTop - frame.height + 12
  local lg = assert(self._graphics)
  lg.setColor(1, 1, 1, 1)
  local image = assert(self._imageByAsset[frame.image], "a cursor frame image must be acquired")
  local byAsset = self._leaseByAsset
  local lease = byAsset ~= nil and byAsset[frame.image] or nil
  if lease ~= nil then
    ImageSampling.draw(lg, lease, nil, cursorX, cursorY)
    return
  end
  lg.draw(image, cursorX, cursorY)
end

-- one presented action's resolved label in the action's own source label
-- window: windows are keyed by source position, never by presentation
-- order, so a sparse action list still labels the right row. Labels arrive
-- resolved (the dynamic player name is caller-resolved; static labels come
-- from the retail label bank); an action without a resolved label
-- draws its icon alone. Every label draws through the palette-driven text
-- path with the retail label roles, centered in its window as before.
---@param action table<string, unknown>
function StartMenuRenderer:_drawActionLabel(action)
  if action.label == nil then
    return
  end
  assert(type(action.label) == "string", "a presented label must be the caller-resolved string")
  local text = assert(self._text, "the icon presentation requires the shared text collaborator")
  local positions =
    assert(self.menu.interactive and self.menu.interactive.positions, "the icon presentation requires positions")
  assert(type(action.position) == "number" and action.position % 1 == 0, "a presented action needs its position")
  local window = assert(
    positions[action.position] and positions[action.position].labelWindow,
    "label window for position " .. tostring(action.position) .. " is outside the generated window set"
  )
  local width = text:textWidth(action.label)
  text:drawTextWithPalette(
    action.label,
    window.x + (window.width - width) / 2,
    window.y,
    assert(self._labelPalette, "the icon presentation requires the resolved label palette")
  )
end

-- Draws the canonical menu surface through the placement record: the SUB
-- chrome at the canonical origin, then per-action icons and labels keyed by
-- the same generated position records pointer input and navigation consume,
-- all inside the placement's logical coordinate space through the shared
-- surface scope, so the record's frame is exactly where the surface lands
-- and hostToLogical's inverse transform maps hit points back onto the same
-- canonical coordinates.
-- No-op (and no state touched) when this renderer has no images. Restores
-- canvas, shader, scissor, blend, depth, wireframe, cull, and color
-- afterwards so the HUD and host overlays draw normally.

---@param presentation { selectedPosition: integer, trainerGender?: string, actions?: table[], runningShoes?: { locked: boolean }, shortcutFocus?: { kind: string, slot: integer? }, focusShake?: { position: integer, axis: string, age: integer }, confirmHop?: { position: integer, age: integer }, notification?: table<string, unknown>, animationTick?: integer, registeredItems?: string[], bugContest?: { ballIconKey: string, countLabel: string, heldIconKey?: string, levelLabel?: string } }?
---@param placement LayoutGeometry.Placement the resolved content placement (frame, origin, scale, clip)
---@param itemIcons ItemIconAssetProvider? the borrowed item icon atlas, required with registered items
---@param monIcons MonIconAssetProvider? the borrowed mon icon atlas, required with a held contest catch
function StartMenuRenderer:draw(presentation, placement, itemIcons, monIcons)
  if not presentation or not self._subImage then
    return
  end
  assert(
    placement ~= nil and type(placement.frame) == "table" and type(placement.scale) == "number",
    "the start menu surface requires the placement record"
  )
  local lg = assert(self._graphics)
  -- The ringing selection is per-draw state, always overwritten here so a
  -- rejected draw never leaks it into the next surface.
  local notification = presentation.notification
  if type(notification) == "table" and notification.ringingAnimation == 5 then
    self._ringingNotification = notification
  else
    self._ringingNotification = nil
  end
  lg.push("all")
  LogicalSurface.draw(lg, placement, function()
    self:_drawSurface(presentation, itemIcons, monIcons)
  end)
  lg.pop()
end

-- The source draws in canonical coordinates: validation first (a rejected
-- draw draws nothing), then the SUB chrome at the canonical origin plus
-- per-action icons and labels. The manifest rects are canonical, so
-- nothing is scaled twice.
---@param presentation { selectedPosition: integer, trainerGender?: string, actions?: table[], runningShoes?: { locked: boolean }, shortcutFocus?: { kind: string, slot: integer? }, focusShake?: { position: integer, axis: string, age: integer }, confirmHop?: { position: integer, age: integer }, notification?: table<string, unknown>|nil, animationTick?: integer, registeredItems?: string[], bugContest?: { ballIconKey: string, countLabel: string, heldIconKey?: string, levelLabel?: string } }
---@param itemIcons ItemIconAssetProvider?
---@param monIcons MonIconAssetProvider? the borrowed mon icon atlas, required with a held contest catch
function StartMenuRenderer:_drawSurface(presentation, itemIcons, monIcons)
  local lg = assert(self._graphics)
  lg.setColor(1, 1, 1, 1)
  assert(
    type(presentation.selectedPosition) == "number" and presentation.selectedPosition % 1 == 0,
    "the start menu presentation requires the selected source position"
  )
  local positions = assert(
    self.menu.interactive and self.menu.interactive.positions,
    "the start menu presentation requires the generated positions"
  )
  assert(
    positions[presentation.selectedPosition] ~= nil,
    "selected position " .. tostring(presentation.selectedPosition) .. " is outside the generated position set"
  )
  local actions = presentation.actions
  if actions ~= nil then
    assert(type(actions) == "table", "the start menu presentation actions must be a table")
  end
  -- Presentation-dependent faults (unknown positions, unknown icons) are
  -- rejected before anything reaches the graphics namespace: a rejected
  -- draw draws nothing.
  if actions ~= nil then
    local iconTable = assert(self.menu.iconTable, "the start menu presentation requires the icon table")
    for _, action in ipairs(actions) do
      assert(
        type(action.position) == "number" and positions[action.position] ~= nil,
        "action position " .. tostring(action.position) .. " is outside the generated position set"
      )
      assert(
        type(action.icon) == "number" and iconTable[action.icon + 1] ~= nil,
        "action icon " .. tostring(action.icon) .. " is outside the icon table"
      )
    end
  end
  local shoes = presentation.runningShoes
  if shoes ~= nil then
    assert(type(shoes.locked) == "boolean", "Running Shoes presentation needs its lock")
  end
  local shortcutFocus = presentation.shortcutFocus
  if shortcutFocus ~= nil then
    assert(
      shortcutFocus.kind == "running_shoes" or shortcutFocus.kind == "registered_item",
      "the shortcut focus names its target kind"
    )
    if shortcutFocus.kind == "registered_item" then
      assert(
        type(shortcutFocus.slot) == "number" and shortcutFocus.slot % 1 == 0 and shortcutFocus.slot >= 1,
        "a focused registered tab names its slot"
      )
      local tabs = assert(self.menu.registeredItems, "the registered tabs require their generated record")
      assert(tabs[shortcutFocus.slot] ~= nil, "the focused registered tab is outside the generated tabs")
      assert(
        type(presentation.registeredItems) == "table" and presentation.registeredItems[shortcutFocus.slot] ~= nil,
        "a focused registered tab draws its registered item"
      )
    else
      assert(shoes ~= nil, "a focused Running Shoes toggle draws its toggle")
    end
  end
  if presentation.animationTick ~= nil then
    assert(
      type(presentation.animationTick) == "number"
        and presentation.animationTick % 1 == 0
        and presentation.animationTick >= 0,
      "the shortcut cursor tick must be a non-negative integer"
    )
  end
  -- The retired cursor record is ignored when a stale presentation still
  -- carries it: no bouncing arrow marks focus anymore.
  local focusShake = presentation.focusShake
  if focusShake ~= nil then
    assert(
      type(focusShake.position) == "number" and positions[focusShake.position] ~= nil,
      "the focus shake position is outside the generated action positions"
    )
    assert(
      focusShake.axis == "horizontal" or focusShake.axis == "vertical",
      "the focus shake axis is outside the generated tracks"
    )
    assert(
      type(focusShake.age) == "number" and focusShake.age % 1 == 0 and focusShake.age >= 0,
      "the focus shake age must be a non-negative integer"
    )
  end
  checkRegisteredItems(presentation.registeredItems, itemIcons)
  -- The bug-contest info facts reject before drawing, like every other
  -- presentation-dependent fault: a held catch pairs its icon key with
  -- its level label and requires the mon icon atlas.
  local bugContest = presentation.bugContest
  if bugContest ~= nil then
    local section = assert(self.menu.bugContest, "the bug-contest info requires its generated manifest section")
    assert(type(section) == "table", "the bug-contest manifest section must be a table")
    assert(
      type(bugContest.ballIconKey) == "string" and bugContest.ballIconKey ~= "",
      "the bug-contest presentation requires its ball icon key"
    )
    assert(
      type(bugContest.countLabel) == "string" and bugContest.countLabel ~= "",
      "the bug-contest presentation requires its count label"
    )
    assert(
      type(itemIcons) == "table" and type(itemIcons.quadFor) == "function",
      "the bug-contest ball draws through the borrowed item icon atlas"
    )
    if bugContest.heldIconKey ~= nil or bugContest.levelLabel ~= nil then
      assert(
        type(bugContest.heldIconKey) == "string"
          and bugContest.heldIconKey ~= ""
          and type(bugContest.levelLabel) == "string"
          and bugContest.levelLabel ~= "",
        "a held contest catch pairs its icon key with its level label"
      )
      assert(
        type(monIcons) == "table"
          and type(monIcons.isPrepared) == "function"
          and type(monIcons.quadFor) == "function"
          and type(monIcons.handleFor) == "function"
          and type(monIcons.image) == "function",
        "the held contest catch draws through the borrowed mon icon atlas"
      )
    end
  end
  local confirmHop = presentation.confirmHop
  if confirmHop ~= nil then
    assert(
      type(confirmHop.position) == "number" and positions[confirmHop.position] ~= nil,
      "the confirm hop position is outside the generated action positions"
    )
    assert(
      type(confirmHop.age) == "number" and confirmHop.age % 1 == 0 and confirmHop.age >= 0,
      "the confirm hop age must be a non-negative integer"
    )
  end
  ---@type integer?
  local selectedPosition = presentation.selectedPosition
  if shortcutFocus ~= nil then
    selectedPosition = nil
  end
  self:_drawAtlas(self._subAsset, assert(self._subImage), assert(self._subQuad), 0, 0)
  if actions ~= nil then
    for _, action in ipairs(actions) do
      self:_drawActionIcon(action, selectedPosition, presentation.trainerGender, focusShake, confirmHop)
      self:_drawActionLabel(action)
    end
  end
  if bugContest ~= nil then
    self:_drawBugContestInfo(bugContest, assert(itemIcons), monIcons)
  end
  if shoes ~= nil then
    self:_drawRunningShoes(shoes.locked)
  end
  if presentation.registeredItems ~= nil then
    self:_drawRegisteredItems(presentation.registeredItems, assert(itemIcons))
  end
  -- The focus cursor draws last so it rides above the shortcut target it
  -- marks, registered tabs included.
  if shortcutFocus ~= nil then
    local targetLeft, targetTop, targetWidth
    if shortcutFocus.kind == "running_shoes" then
      local button = assert(self.menu.runningShoes.button, "the Running Shoes toggle requires its button record")
      local off = assert(button.off, "the Running Shoes button requires its off visual")
      local rect = assert(off.rect, "the Running Shoes button requires its frame rect")
      local offset = assert(off.offset, "the Running Shoes button requires its visual offset")
      local anchor = assert(button.anchor, "the Running Shoes button requires its anchor")
      targetLeft, targetTop, targetWidth = anchor.x + offset.x, anchor.y + offset.y, rect.width
    else
      local tab = assert(
        self.menu.registeredItems[assert(shortcutFocus.slot)],
        "the focused registered tab requires its generated record"
      )
      local visual = assert(tab.button.visual, "a registered tab requires its button visual")
      local rect = assert(visual.rect, "a registered tab button requires its frame rect")
      local offset = assert(visual.offset, "a registered tab button requires its visual offset")
      local anchor = assert(tab.button.anchor, "a registered tab requires its button anchor")
      targetLeft, targetTop, targetWidth = anchor.x + offset.x, anchor.y + offset.y, rect.width
    end
    self:_drawShortcutFocus(presentation.animationTick or 0, targetLeft, targetTop, targetWidth)
  end
end

function StartMenuRenderer:release()
  local pool = self._pool
  self._pool = nil
  local leases = self._leases
  self._leases = nil
  if pool ~= nil then
    for _, lease in ipairs(leases or {}) do
      pool:release(lease)
    end
  else
    for _, image in ipairs(self._images) do
      if image.release then
        image:release()
      end
    end
  end
  self._images = {}
  self._imageByAsset = {}
  self._leaseByAsset = nil
  self._quads = {}
  self._subImage, self._subQuad, self._pokeImage, self._pokeQuad = nil, nil, nil, nil
  self._subAsset, self._pokeAsset, self._ringingAsset = nil, nil, nil
  self._ringingImage, self._ringingQuads, self._ringingOffset, self._ringingNotification = nil, nil, nil, nil
  self._selectionCursor = nil
end

-- The resolved manifest surface: the SUB chrome asset, the icon table with
-- composed visuals, and the interactive position records. Entry art lives in
-- the shared icon atlas; the manifest carries no per-action background
-- rects.

---@class StartMenuRenderer.Position
---@field anchor { x: integer, y: integer }
---@field labelWindow FieldDialogueTheme.Rect
---@field hitRect FieldDialogueTheme.Rect
---@field navigation { up: integer[], down: integer[], left: integer[], right: integer[] }

---@class StartMenuRenderer.Interactive
---@field cancelHitRect FieldDialogueTheme.Rect
---@field positions table<integer, StartMenuRenderer.Position>

---@class StartMenuRenderer.Menu
---@field interactive StartMenuRenderer.Interactive the generated interactive record (cancel bound plus positions 0..6)
---@field iconTable table<integer, table<string, unknown>>
---@field focusShake { horizontal: StartMenuRenderer.ShakeTrack, vertical: StartMenuRenderer.ShakeTrack } the generated focus-change wobble tracks
---@field confirmHop StartMenuRenderer.ShakeTrack the generated confirm hop track
---@field runningShoes table<string, unknown> the generated Running Shoes toggle record (button and indicator visuals)
---@field registeredItems { button: { anchor: { x: integer, y: integer }, visual: table<string, unknown> }, iconAnchor: { x: integer, y: integer } }[] the generated registered-item tabs in slot order
---@field phoneNotification table<string, unknown>? the compiled incoming-call projection, when the class carries it
---@field bugContest { ballAnchor: { x: integer, y: integer }, monAnchor: { x: integer, y: integer }, countWindow: FieldDialogueTheme.Rect, levelWindow: FieldDialogueTheme.Rect }? the generated bug-contest info section, when the class carries it
---@field pokegearIcon integer? the retail icon index behind the Pokegear action
---@field selectionCursor table<string, unknown>? the borrowed Apricorn Box cursor states animating above the button

---@class StartMenuRenderer.ShakeTrack
---@field frames { dx: integer, dy: integer, duration: integer }[]

return StartMenuRenderer
