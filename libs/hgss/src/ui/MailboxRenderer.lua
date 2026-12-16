-- Draws the value snapshot published by the Mailbox child.
---@class MailboxRenderer
---@field graphics table<string, unknown>
---@field images table<string, unknown> resolved visual images by path for draw identity
---@field leases table<string, unknown> installed shared-image borrows by path
---@field manifest table<string, unknown>
---@field _pool table<string, unknown> the borrowed shared image owner behind every visual
---@field _tokens table<string, unknown> enrolled but unacquired borrows by path
---@field released boolean
---@field catalog table<string, unknown> the shared word catalog behind Mail reads
local MailboxRenderer = {}
MailboxRenderer.__index = MailboxRenderer
local FieldMenuTheme = require("libs.hgss.src.ui.FieldMenuTheme")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local ListMenuFrame = require("libs.hgss.src.ui.ListMenuFrame")
local MailTemplate = require("libs.hgss.src.field.MailTemplate")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

-- Mail visuals sample point-filtered and clamped, matching the private
-- construction below, so pooled leases draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- At most four ready leases move into the installed group per prepare
-- call, matching the Storage owner's bounded acquisition budget.
local MAX_ACQUISITIONS_PER_UPDATE = 4

-- Source bank-232 message ids behind the Mailbox chrome and prompts.
-- banks[232] is 0-based: [5] READ, [6] ERASE, [7] GIVE, [8] CANCEL.
local ACTION_MESSAGE_IDS = { read = 5, erase = 6, give = 7, cancel = 8 }
local TITLE_MESSAGE_ID = 0
local PAGER_SLASH_MESSAGE_ID = 2
local CANCEL_MESSAGE_ID = 3
local AUTHOR_MESSAGE_ID = 9
local ERASED_MESSAGE_ID = 11
local OUTCOME_MESSAGE_IDS = { returned = 13, discarded = 14 }

-- Compiled mailbox.animation.* ids behind the Mailbox sprite roles. This
-- mirrors PcSources.mailboxSpriteRoles locally because runtime packages
-- must not import ROM-derived producer references: the list cursor
-- (sprite 2) is anim 4 on grid input 10 (CLOSE) and anim 5 on every
-- other grid input (MoveCursor :1594-1601, MoveCursorToCloseButton
-- :1353-1356); the previous/next page arrows (sprites 0/1) are anims
-- 0/1; sprite 3 is the static quit/close target at (224,176), anim 2,
-- never re-animated. Anim 3 is set by no code and no template: it stays
-- compiled but undrawn.
local SPRITE_ROLE_ANIMATIONS = {
  cursor = { close = 4, cell = 5 },
  pagePrevious = 0,
  pageNext = 1,
  closeStatic = 2,
}

-- Retail CLOSE grid anchor (input 10), shared by the cursor parked on
-- CLOSE and the static sprite-3 close target. Row cursors (inputs 0-9)
-- anchor on their decoded grid cell centers: columns at px 8/136 with
-- width 14 tiles (112 px) center on x 64/192, rows at px 32k with height
-- 4 tiles (32 px) center on y 16+32k.
local CLOSE_INPUT = 10
local CLOSE_ANCHOR = { x = 224, y = 176 }

-- Decoded nameplate cell geometry (BgCellManager_InitCell(..., 14, 4)
-- tiles at ((input & 1) * 16 + 1, (input >> 1) * 4) tiles): 112x32 px
-- plates in two columns. The 8x2-tile author window sits at tile (4,1)
-- inside the plate, so the author name prints at plate + (32, 8).
local NAMEPLATE_CELL_WIDTH = 112
local NAMEPLATE_CELL_HEIGHT = 32
local NAMEPLATE_COLUMN_X = { [0] = 8, [1] = 136 }
local NAMEPLATE_TEXT_DX = 32
local NAMEPLATE_TEXT_DY = 8

local function drawMailLine(text, tokens, x, y)
  local row, lineHeight = {}, text.fontDef.lineHeight
  for _, token in ipairs(tokens) do
    if token.kind == "line_break" then
      text:drawLine(row, x, y)
      row = {}
      y = y + lineHeight
    else
      row[#row + 1] = token
    end
  end
  text:drawLine(row, x, y)
end

function MailboxRenderer.new(opts)
  assert(type(opts) == "table", "mailbox renderer requires options")
  local manifest = assert(opts.manifest, "mailbox renderer borrows the PC manifest")
  local catalog = assert(opts.catalog, "mailbox renderer reads the shared word catalog")
  assert(type(catalog.expandMessage) == "function", "the word catalog expands stored lines")
  local graphics = assert(opts.graphics, "mailbox renderer borrows the graphics namespace")
  local pool = assert(opts.imagePool, "mailbox renderer borrows its shared image owner")
  assert(
    type(pool.request) == "function"
      and type(pool.poll) == "function"
      and type(pool.acquire) == "function"
      and type(pool.release) == "function"
      and type(pool.cancel) == "function",
    "mailbox renderer drives request, poll, acquire, release, and cancel"
  )
  return setmetatable({
    graphics = graphics,
    images = {},
    leases = {},
    manifest = manifest,
    catalog = catalog,
    _pool = pool,
    _tokens = {},
    released = false,
  }, MailboxRenderer)
end

-- Expands bank-232 msg 9 ("What would you like to do with {STRVAR}
-- Mail?") with the selected letter author name, mirroring decomp
-- MailboxApp_BufferAuthorName + StringExpandPlaceholders
-- (mailbox_app.c:1485-1492): the field text renderer skips non-glyph
-- tokens, so each substitution token is spliced with the author-name
-- glyphs upstream instead of reaching drawLine unresolved.
---@param self MailboxRenderer
---@param status table<string, unknown>
---@param text table<string, unknown> the borrowed field text renderer
---@return table<string, unknown> tokens
local function authorPromptTokens(self, status, text)
  local bank = assert(self.manifest.text.banks[232], "Mailbox chrome comes from source bank 232")
  local message = assert(bank[AUTHOR_MESSAGE_ID], "the Mailbox author prompt has a compiled source message")
  local name = nil
  for _, row in ipairs(status.rows or {}) do
    if row.selected then
      name = row.letter.author.name
      break
    end
  end
  if name == nil then
    for _, row in ipairs(status.rows or {}) do
      if row.slot == status.selectedSlot then
        name = row.letter.author.name
        break
      end
    end
  end
  assert(type(name) == "string" and name ~= "", "the author prompt names the selected letter author")
  local fontDef = assert(text.fontDef, "mailbox prompts resolve glyphs through the field font")
  local nameCodes = {}
  for char in Utf8Glyphs.iter(name) do
    nameCodes[#nameCodes + 1] = fontDef.charmap[char] or 0
  end
  local tokens = {}
  for _, token in ipairs(message) do
    if token.kind == "substitution" then
      for _, code in ipairs(nameCodes) do
        tokens[#tokens + 1] = { kind = "glyph", code = code }
      end
    else
      tokens[#tokens + 1] = token
    end
  end
  return tokens
end

-- Resolves the compiled sprite frames one mailbox list status draws: the
-- cursor flash driven by the retail grid input, the static sprite-3 close
-- target, and the page arrows present at the current page. Every input
-- anchors on its decoded grid cell (row inputs use anim 5, CLOSE input 10
-- uses anim 4). Anim 3 is set by no code and no template and stays undrawn.
---@alias MailboxSpriteFrame { image: string, width: number, height: number, anchorX: number, anchorY: number, duration: number }
---@alias MailboxSpritePlacement { frame: MailboxSpriteFrame, cx: number, cy: number }
---@param manifest table<string, unknown>
---@param status table<string, unknown>
---@return table<string, MailboxSpriteFrame> frames by drawn role
local function mailboxSpriteFrames(manifest, status)
  local frames = {}
  if status.mode ~= "mailbox" then
    return frames
  end
  local mailbox = assert(manifest.mailbox, "mailbox sprites use the compiled mailbox records")
  local ui = assert(mailbox.ui, "mailbox sprites use the compiled mailbox UI")
  local animations = assert(ui.animations, "mailbox sprites use compiled source animations")
  local function frameOf(animId, role)
    local entry = animations[animId]
    assert(type(entry) == "table", "mailbox source animation is compiled: " .. role)
    local roles = entry.frames
    assert(type(roles) == "table", "mailbox source animation carries rendered frames: " .. role)
    return assert(roles[1], "mailbox source animation carries its first frame: " .. role)
  end
  local lastPage = status.lastPage or 0
  if lastPage > 0 then
    if status.page > 0 then
      frames.previous = frameOf(SPRITE_ROLE_ANIMATIONS.pagePrevious, "pagePrevious")
    end
    if status.page < lastPage then
      frames.next = frameOf(SPRITE_ROLE_ANIMATIONS.pageNext, "pageNext")
    end
  end
  frames.close = frameOf(SPRITE_ROLE_ANIMATIONS.closeStatic, "closeStatic")
  local input = status.cursorInput
  assert(
    type(input) == "number" and input % 1 == 0 and input >= 0 and input <= CLOSE_INPUT,
    "mailbox cursor uses retail grid inputs 0-10"
  )
  local close = input == CLOSE_INPUT
  frames.cursor = frameOf(
    close and SPRITE_ROLE_ANIMATIONS.cursor.close or SPRITE_ROLE_ANIMATIONS.cursor.cell,
    close and "cursorClose" or "cursorCell"
  )
  return frames
end

-- Places those frames on the interface geometry: the page arrows center on
-- their source hitboxes, the static close target rides the CLOSE anchor (it
-- is never re-animated), and every grid input parks the cursor flash on its
-- decoded cell center.
---@param manifest table<string, unknown>
---@param status table<string, unknown>
---@param geometry table<string, unknown> the interface geometry drawing uses
---@return table<string, MailboxSpritePlacement> placements by drawn role
local function mailboxSprites(manifest, status, geometry)
  local sprites = {}
  local frames = mailboxSpriteFrames(manifest, status)
  local controls = assert(geometry.pageControls, "page arrows use the source hitbox geometry")
  for _, role in ipairs({ "previous", "next" }) do
    local frame = frames[role]
    if frame ~= nil then
      local box = controls[role]
      sprites[role] = { frame = frame, cx = box.x + box.width / 2, cy = box.y + box.height / 2 }
    end
  end
  if frames.close ~= nil then
    sprites.close = { frame = frames.close, cx = CLOSE_ANCHOR.x, cy = CLOSE_ANCHOR.y }
  end
  if frames.cursor ~= nil then
    local grid = assert(geometry.cursorGrid, "mailbox cursor uses the source cursor grid")
    local cells = assert(grid.cells, "mailbox cursor uses the compiled grid cells")
    local anchor = assert(cells[status.cursorInput + 1], "mailbox cursor input has a decoded grid cell")
    sprites.cursor = { frame = frames.cursor, cx = anchor.x, cy = anchor.y }
  end
  return sprites
end

-- The exact generated paths one status draws: the list background and
-- the compiled sprite frames behind the cursor, the static close target,
-- and the page arrows, or the single stationery background behind a read
-- letter. Confirmation views draw text only and enroll nothing.
---@param manifest table<string, unknown>
---@param status table<string, unknown>
---@return string[] paths
local function requiredPaths(manifest, status)
  local paths, seen = {}, {} ---@type string[], table<string, boolean>
  local function add(path)
    assert(type(path) == "string", "Mail visuals carry compiled paths")
    if not seen[path] then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  if status.viewMode == "read" and status.letter ~= nil then
    add(assert(manifest.mail.stationery[status.letter.type]).background.image)
  elseif status.viewMode == "write" and status.stationeryType ~= nil then
    local write = assert(manifest.mail.stationery[status.stationeryType]).write
    assert(type(write) == "table", "write chrome is compiled for the composed stationery")
    add(assert(write.background, "write chrome carries its composite").image)
    add(assert(write.backdrop, "write chrome carries its top backdrop").image)
    for _, highlight in ipairs(assert(write.highlights, "write chrome carries its five highlights")) do
      for _, frame in ipairs(assert(highlight.frames, "write highlights carry fourteen levels")) do
        add(assert(frame.image, "write highlight frames carry compiled paths"))
      end
    end
  elseif status.mode == "mailbox" then
    -- Only the compiled list background draws behind the rows: the
    -- per-row stationery backgrounds are never drawn on the list, so
    -- enrolling them leased images nothing uses.
    add(assert(manifest.mailbox.background.main, "Mailbox background is compiled").image)
    for _, frame in pairs(mailboxSpriteFrames(manifest, status)) do
      add(assert(frame.image, "Mailbox sprites carry compiled paths"))
    end
    -- The action menu draws through the list-menu strip: stage it with the
    -- rest of the list chrome so opening the menu never waits a tick.
    add(assert(manifest.mailbox.ui.listMenu, "Mailbox actions draw the compiled list menu").tiles.image)
  end
  return paths
end

-- Stages one published status outside drawing: enrolls the exact drawn
-- paths once, then polls and borrows at most four ready leases per call.
-- Installed leases accumulate (at most the list background plus twelve
-- stationery backgrounds), so a page flip never retires the group the
-- current draw uses. Returns true once every required lease is
-- installed; returns false while the worker is still resolving, or false
-- with the missing path's cause when a required visual fails.
---@param status table<string, unknown> the published snapshot drawing will use
---@return boolean ready
---@return string? failure the named missing visual when a required path failed
function MailboxRenderer:prepare(status)
  assert(not self.released, "disposed mailbox renderer prepares nothing")
  assert(type(status) == "table", "mailbox preparation requires its published status")
  local pool = assert(self._pool, "mailbox renderer borrows its shared image owner")
  local paths = requiredPaths(self.manifest, status)
  local acquired = 0
  for _, path in ipairs(paths) do
    if self.leases[path] == nil then
      local token = self._tokens[path]
      if token == nil then
        token = pool:request(path, POOLED_SAMPLER, "demand")
        self._tokens[path] = token
      end
      local state, failure = pool:poll(token)
      if state == "failed" then
        pool:cancel(token)
        self._tokens[path] = nil
        return false, "mailbox image missing at " .. path .. ": " .. tostring(failure)
      end
      assert(state == "pending" or state == "ready", "mailbox preparation reports pending or ready")
      if state == "ready" and acquired < MAX_ACQUISITIONS_PER_UPDATE then
        local ok, lease = pcall(pool.acquire, pool, token)
        if not ok then
          pool:cancel(token)
          self._tokens[path] = nil
          return false, "mailbox image missing at " .. path .. ": " .. tostring(lease)
        end
        -- The drawn lease stays installed, released with the renderer
        -- instead of outliving the mailbox.
        self.leases[path] = lease
        self.images[path] = assert(lease.image, "shared leases carry their resolved image")
        self._tokens[path] = nil
        acquired = acquired + 1
      end
    end
  end
  for _, path in ipairs(paths) do
    if self.leases[path] == nil then
      return false
    end
  end
  return true
end

function MailboxRenderer:_prepared(visual)
  assert(type(visual) == "table" and type(visual.image) == "string", "Mail visuals carry compiled paths")
  local lease = self.leases[visual.image]
  -- Drawing never enrolls, polls, acquires, or waits: the prepare step
  -- owns every image-owner call, so a missing lease names its path.
  if lease == nil then
    error("mailbox image not prepared at " .. tostring(visual.image), 0)
  end
  return lease
end

-- Draws the Yes / No pair beside a confirmation box: one standard
-- window per choice with the geometry the interface hit-tests. The
-- prompt cursor's button takes the highlighted window (the source
-- selected-button screen); the other stays plain.
local function drawYesNo(window, text, yesNo, fill, cursor)
  for _, choice in ipairs({
    { rect = yesNo.yes, label = "YES", name = "yes" },
    { rect = yesNo.no, label = "NO", name = "no" },
  }) do
    local rect = choice.rect
    local buttonFill = cursor == choice.name and FieldMenuTheme.colors.selected or fill
    window:drawStandardWindow(
      { x = rect.x + 8, y = rect.y + 8, width = rect.width - 16, height = rect.height - 16 },
      buttonFill
    )
    text:drawText(choice.label, rect.x + 12, rect.y + 8)
  end
end

-- Draws one confirmation box with compiled prompt tokens plus the Yes /
-- No pair. Prompts arrive as { bank = n, id = m } so no English string
-- is invented outside the compiled message banks.
---@param self MailboxRenderer
---@param resources table<string, unknown>
---@param geometry table<string, unknown>
---@param prompt table<string, unknown>
---@param withChoices boolean
---@param cursor string? erase/hold prompt cursor, yes or no
local function drawConfirm(self, resources, geometry, prompt, withChoices, cursor)
  local text = assert(resources.textRenderer, "confirmation text borrows the field text renderer")
  local window = assert(resources.windowRenderer, "confirmation borrows the shared field-window renderer")
  local box = assert(geometry.confirmation, "confirmations use the source box geometry")
  window:drawWindow(box, resources.applicationFrameIndex, text:windowBackgroundColor())
  local tokens = prompt.tokens
  if tokens == nil then
    local bank = assert(self.manifest.text.banks[prompt.bank], "Mailbox prompts come from a compiled bank")
    tokens = assert(bank[prompt.id], "each Mailbox prompt has a compiled source message")
  end
  -- The message box is the source text window itself: prompts print at its
  -- top-left and the frame surrounds that box, so a two-line source prompt
  -- fills the 216x32 box exactly.
  drawMailLine(text, tokens, box.x, box.y)
  if withChoices then
    drawYesNo(
      window,
      text,
      assert(geometry.yesNo, "confirmations hit-test the Yes/No pair"),
      text:windowBackgroundColor(),
      cursor
    )
  end
end

-- Draws the list chrome: source title, page arrows (hidden on a single
-- page, and per side at the page ends), the static sprite-3 close target
-- at (224,176), the n/m pager with the compiled
-- 232:2 slash, and the CANCEL button. Numbers are dynamic data; every
-- word comes from source bank 232.
---@param self MailboxRenderer
---@param resources table<string, unknown>
---@param status table<string, unknown>
---@param geometry table<string, unknown>
local function drawListChrome(self, resources, status, geometry)
  local graphics = self.graphics
  local text = assert(resources.textRenderer, "mailbox chrome borrows the field text renderer")
  local bank = assert(self.manifest.text.banks[232], "Mailbox chrome comes from source bank 232")
  -- Source windows center their text: title tile(1,1) 11x2 centered at
  -- local 44 -> screen x 52, y 8; CANCEL/CLOSE tile(25,21) 6x2 centered
  -- at local 24 -> screen x 224, y 168 (mailbox_app_text.c).
  local function tokensText(tokens)
    local parts = {}
    for _, token in ipairs(tokens) do
      if token.kind == "glyph" then
        parts[#parts + 1] = token.text
      end
    end
    return table.concat(parts)
  end
  local function centeredX(tokens, centerX)
    return centerX - math.floor(text:textWidth(tokensText(tokens)) / 2)
  end
  local titleTokens = assert(bank[TITLE_MESSAGE_ID], "the Mailbox title has a compiled source label")
  text:drawLine(titleTokens, centeredX(titleTokens, 52), 8)
  local lastPage = status.lastPage or 0
  graphics.setColor(1, 1, 1, 1)
  local sprites = mailboxSprites(self.manifest, status, geometry)
  if lastPage > 0 then
    if status.page > 0 then
      local sprite = assert(sprites.previous, "the previous arrow draws from its source frame")
      local frame = sprite.frame
      ImageSampling.draw(graphics, self:_prepared(frame), nil, sprite.cx + frame.anchorX, sprite.cy + frame.anchorY)
      graphics.setColor(1, 1, 1, 1)
    end
    if status.page < lastPage then
      local sprite = assert(sprites.next, "the next arrow draws from its source frame")
      local frame = sprite.frame
      ImageSampling.draw(graphics, self:_prepared(frame), nil, sprite.cx + frame.anchorX, sprite.cy + frame.anchorY)
      graphics.setColor(1, 1, 1, 1)
    end
  end
  local left, right = tostring(status.page + 1), tostring(lastPage + 1)
  -- The quit/close flash blinks sprite 3 on alternate ticks before the
  -- state reports closed.
  local flash = status.closeFlash
  local blinkOff = flash ~= nil and flash.ticks % 2 == 1
  if sprites.close ~= nil and not blinkOff then
    local sprite = sprites.close
    local frame = sprite.frame
    graphics.setColor(1, 1, 1, 1)
    ImageSampling.draw(graphics, self:_prepared(frame), nil, sprite.cx + frame.anchorX, sprite.cy + frame.anchorY)
    graphics.setColor(1, 1, 1, 1)
  end
  -- The pager window tile(10,21) 5x2 centers its slash at local 20 ->
  -- screen x 100; the current page right-aligns before the slash and
  -- the last page starts after it (mailbox_app_text.c PrintPageNumber).
  local slashTokens = assert(bank[PAGER_SLASH_MESSAGE_ID], "the pager slash has a compiled source label")
  local slashWidth = text:textWidth(tokensText(slashTokens))
  local slashX = 100 - math.floor(slashWidth / 2)
  text:drawText(left, slashX - 2 - text:textWidth(left), 168)
  text:drawLine(slashTokens, slashX, 168)
  text:drawText(right, 100 + math.floor(slashWidth / 2) + 2, 168)
  local cancelTokens = assert(bank[CANCEL_MESSAGE_ID], "the Mailbox cancel button has a compiled source label")
  text:drawLine(cancelTokens, centeredX(cancelTokens, 224), 168)
end

-- Draws the retail action menu: the framed message box with the source
-- author question (MailboxApp_PrintMailPrompt) and the shared touchscreen
-- list menu of the source actions at its own tile position
-- (MailboxApp_OpenMailMenu). The four-action list starts at tile row 5 and
-- the READ/CANCEL list of an empty party at row 11; retail repaints only
-- the frame at the cursor.
---@param self MailboxRenderer
---@param resources table<string, unknown>
---@param status table<string, unknown>
---@param geometry table<string, unknown>
local function drawActionMenu(self, resources, status, geometry)
  local text = assert(resources.textRenderer, "the action menu borrows the field text renderer")
  drawConfirm(self, resources, geometry, { tokens = authorPromptTokens(self, status, text) }, false)
  local actions = assert(status.menuActions, "the action phase lists its source actions")
  local bank = assert(self.manifest.text.banks[232], "Mailbox action labels come from source bank 232")
  local labels = {}
  for index, action in ipairs(actions) do
    local messageId =
      assert(ACTION_MESSAGE_IDS[action], "each Mailbox action has a compiled source label: " .. tostring(action))
    labels[index] = assert(bank[messageId], "each Mailbox action has a compiled source label")
  end
  local menu = assert(geometry.actionMenu, "actions frame through the source list menu")
  local visuals = assert(self.manifest.mailbox.ui.listMenu, "Mailbox actions draw the compiled list menu")
  ListMenuFrame.draw(self.graphics, self:_prepared(visuals.tiles), visuals.palette, text, {
    x = menu.x,
    y = #labels == 4 and menu.y or assert(menu.emptyPartyY, "the two-action list starts at its source row"),
    width = menu.width,
    labels = labels,
    cursor = assert(status.actionIndex, "the action phase carries its selected row") - 1,
    highlightFill = false,
  })
end

-- Draws one published Mailbox snapshot inside its admitted pane: the read
-- letter, or the list with its action menu and prompts. Geometry arrives
-- from the interface plan, so drawing and pointer mapping share one owner.
---@param status table<string, unknown>
---@param resources table<string, unknown>
---@param geometry table<string, unknown>
function MailboxRenderer:draw(status, resources, geometry)
  assert(not self.released, "disposed mailbox renderer cannot draw")
  assert(type(status) == "table", "mailbox renderer needs a status snapshot")
  assert(type(resources) == "table", "mailbox drawing borrows field presentation resources")
  assert(type(geometry) == "table", "mailbox drawing uses the interface geometry")
  local graphics = self.graphics
  if status.viewMode == "read" and status.view ~= nil then
    self:_drawMailPaneRead(
      status.view,
      resources,
      assert(resources.mailViewGeometry, "reads draw the source MailView geometry")
    )
  elseif status.mode == "mailbox" then
    local visual = assert(self.manifest.mailbox.background.main, "Mailbox background is compiled")
    graphics.setColor(1, 1, 1, 1)
    ImageSampling.draw(graphics, self:_prepared(visual), nil, visual.anchorX, visual.anchorY)
    local text = assert(resources.textRenderer, "mailbox rows borrow the field text renderer")
    local items = assert(resources.itemIconProvider, "mailbox rows borrow the shared item icon provider")
    for _, row in ipairs(status.rows) do
      -- Two nameplate columns of five: the plate frame is the decoded
      -- 112x32 cell, the author name prints through the 8x2-tile window
      -- at plate + (32, 8), beside the stationery icon.
      local input = row.input
      assert(
        type(input) == "number" and input % 1 == 0 and input >= 0 and input <= 9,
        "mailbox rows carry their retail grid input"
      )
      local plateX = assert(NAMEPLATE_COLUMN_X[input % 2], "mailbox rows use the two nameplate columns")
      local plateY = math.floor(input / 2) * NAMEPLATE_CELL_HEIGHT
      if row.selected then
        -- The selected row draws through the selected-nameplate path
        -- (MAILBOX_CELL_SELECTED): the whole plate takes the highlight,
        -- never a bare full-width bar.
        local selected = FieldMenuTheme.colors.selected
        graphics.setColor(selected[1], selected[2], selected[3], selected[4])
        graphics.rectangle("fill", plateX, plateY, NAMEPLATE_CELL_WIDTH, NAMEPLATE_CELL_HEIGHT)
        graphics.setColor(1, 1, 1, 1)
      end
      local iconKey = assert(row.itemIconKey, "Mailbox row projects the catalog stationery icon")
      local itemHandle = items:handle()
      if itemHandle ~= nil then
        ImageSampling.draw(graphics, itemHandle, items:quadFor(iconKey), plateX + 8, plateY + NAMEPLATE_TEXT_DY)
      else
        graphics.draw(items:image(), items:quadFor(iconKey), plateX + 8, plateY + NAMEPLATE_TEXT_DY)
      end
      text:drawText(row.letter.author.name, plateX + NAMEPLATE_TEXT_DX, plateY + NAMEPLATE_TEXT_DY)
    end
    -- From the mail prompt onward the source dims the list plate layer
    -- (blend BG2/BG3 4/12) and hides the cursor sprite while the action
    -- menu, confirmations, and results own the screen; the windows and
    -- chrome above the plates stay at full brightness.
    local dimmed = status.phase == "action"
      or status.phase == "confirm"
      or status.phase == "holdMail"
      or status.phase == "erased"
      or status.phase == "result"
    if dimmed then
      graphics.setColor(0, 0, 0, 0.45)
      graphics.rectangle("fill", 0, 0, 256, 192)
      graphics.setColor(1, 1, 1, 1)
    end
    -- The compiled list-cursor flash rides the selected row (anim 5)
    -- or parks on CLOSE at (224,176) when no row is selected (anim 4);
    -- the selection rectangle stays as the legibility mark.
    local sprites = mailboxSprites(self.manifest, status, geometry)
    if sprites.cursor ~= nil and not dimmed then
      local sprite = sprites.cursor
      local frame = sprite.frame
      graphics.setColor(1, 1, 1, 1)
      ImageSampling.draw(graphics, self:_prepared(frame), nil, sprite.cx + frame.anchorX, sprite.cy + frame.anchorY)
    end
    drawListChrome(self, resources, status, geometry)
    assert(resources.windowRenderer, "Mailbox controls borrow the shared field-window renderer")
    if status.phase == "action" then
      drawActionMenu(self, resources, status, geometry)
    elseif status.phase == "confirm" or status.phase == "holdMail" then
      drawConfirm(
        self,
        resources,
        geometry,
        assert(status.prompt, "destructive Mail operations carry their source prompt"),
        true,
        status.yesNoCursor
      )
    elseif status.phase == "erased" then
      drawConfirm(self, resources, geometry, { bank = 232, id = ERASED_MESSAGE_ID }, false)
    elseif status.phase == "result" then
      local outcome = assert(status.outcome, "erase results carry their committed outcome")
      local messageId = assert(
        OUTCOME_MESSAGE_IDS[outcome.outcome],
        "each Mailbox erase outcome has a compiled source message: " .. tostring(outcome.outcome)
      )
      drawConfirm(self, resources, geometry, { bank = 232, id = messageId }, false)
    end
  elseif status.mode == "confirm" then
    drawConfirm(
      self,
      resources,
      geometry,
      assert(status.prompt, "destructive Mail operations carry their source prompt"),
      true,
      status.yesNoCursor
    )
  end
end

-- Draws one MailView pane for the read/write stationery views: the top
-- pane shows the source backdrop raster, the interaction pane shows the
-- native composite with its text, focus highlight, icons, and modals.
-- Source geometry (line windows, button labels, author anchor) arrives
-- through resources so the single game-side interface stays the only
-- geometry owner; the manifest carries the compiled visuals and masks.
---@param self MailboxRenderer
---@param view table<string, unknown> read/write snapshot
---@param paneId string|nil "upper" for the top display, interaction content otherwise
---@param resources table<string, unknown>
function MailboxRenderer:drawMailPane(view, paneId, resources)
  assert(not self.released, "disposed mailbox renderer cannot draw")
  assert(type(view) == "table", "stationery pane drawing needs its snapshot")
  assert(type(resources) == "table", "stationery pane drawing borrows field presentation resources")
  local graphics = self.graphics
  local geometry = assert(resources.mailViewGeometry, "stationery panes use the shared MailView geometry")
  local stationeryType = assert(view.stationeryType, "stationery panes draw their compiled type")
  local write = assert(self.manifest.mail.stationery[stationeryType], "stationery panes draw compiled types").write
  assert(type(write) == "table", "stationery panes draw compiled write chrome")
  if paneId == "upper" then
    -- The top display always carries the stationery screen; the write
    -- backdrop composite is the write mode's own top raster.
    local visual = view.mode == "read"
        and assert(self.manifest.mail.stationery[stationeryType], "stationery panes draw compiled types").background
      or assert(write.backdrop, "the top pane draws the write backdrop")
    graphics.setColor(1, 1, 1, 1)
    ImageSampling.draw(graphics, self:_prepared(visual), nil, visual.anchorX, visual.anchorY)
    return
  end
  if view.mode == "read" then
    self:_drawMailPaneRead(view, resources, geometry)
  else
    self:_drawMailPaneWrite(view, resources, geometry)
  end
  local fade = view.fadeCoefficient
  if type(fade) == "number" and fade > 0 then
    graphics.setColor(0, 0, 0, fade / 16)
    graphics.rectangle("fill", 0, 0, 256, 192)
    graphics.setColor(1, 1, 1, 1)
  end
end

-- Draws the read pane: the stationery background, the stored author at the
-- source window anchor, the catalog-expanded lines, and the stored mon
-- icons. The source icon locations are sprite centers, so each icon's
-- rendered frame centers on them; the source draws the close label on the
-- list screen the letter replaces, so the letter pane carries none.
---@param self MailboxRenderer
---@param view table<string, unknown>
---@param resources table<string, unknown>
---@param geometry table<string, unknown>
function MailboxRenderer:_drawMailPaneRead(view, resources, geometry)
  local graphics = self.graphics
  local letter = assert(view.letter, "the read pane draws the authored letter")
  local visual = assert(self.manifest.mail.stationery[letter.type]).background
  graphics.setColor(1, 1, 1, 1)
  ImageSampling.draw(graphics, self:_prepared(visual), nil, visual.anchorX, visual.anchorY)
  local text = assert(resources.textRenderer, "read drawing borrows the field text renderer")
  local author = assert(geometry.author, "read drawing uses the source author anchor")
  text:drawText(letter.author.name, author.x, author.y)
  local lines = assert(geometry.lines, "read drawing uses the source line windows")
  for index, line in ipairs(letter.lines) do
    if line ~= false then
      local placement = assert(lines[index], "each Mail line uses its source window anchor")
      drawMailLine(text, MailTemplate.expandLine(line, self.catalog), placement.x, placement.y)
    end
  end
  local provider = resources.monIconProvider
  for index, location in ipairs(self.manifest.mail.geometry.iconLocations) do
    local icon = view.icons and view.icons[index]
    if icon ~= nil and icon.iconKey ~= nil then
      local icons = assert(provider, "read icons borrow the shared mon icon provider")
      local size = icons:dimensions(icon.iconKey)
      graphics.setColor(1, 1, 1, 1)
      ImageSampling.draw(
        graphics,
        icons:handleFor(icon.iconKey),
        icons:quadFor(icon.iconKey, 1),
        location.x - math.floor(size.width / 2),
        location.y - math.floor(size.height / 2)
      )
    end
  end
end

-- Draws the write interaction pane: the native write composite, the
-- draft sentence windows with the shared-catalog expansion, the source
-- Confirm/Cancel labels, the cursor-ordered pulse highlight, and the
-- all-blank or quit modal when the draft owns one. Author and captured
-- icons never draw in write mode; they ride the accepted letter.
---@param self MailboxRenderer
---@param view table<string, unknown>
---@param resources table<string, unknown>
---@param geometry table<string, unknown>
function MailboxRenderer:_drawMailPaneWrite(view, resources, geometry)
  local graphics = self.graphics
  local stationeryType = assert(view.stationeryType, "the write pane draws its compiled type")
  local write = assert(self.manifest.mail.stationery[stationeryType], "the write pane draws compiled types").write
  assert(type(write) == "table", "the write pane draws compiled write chrome")
  local background = assert(write.background, "write chrome carries its composite")
  graphics.setColor(1, 1, 1, 1)
  ImageSampling.draw(graphics, self:_prepared(background), nil, background.anchorX, background.anchorY)
  local text = assert(resources.textRenderer, "write drawing borrows the field text renderer")
  local lines = assert(geometry.lines, "write drawing uses the source line windows")
  for index, line in ipairs(assert(view.lines, "the write pane draws its three draft lines")) do
    if line ~= false then
      local placement = assert(lines[index], "each Mail line uses its source window anchor")
      drawMailLine(text, MailTemplate.expandLine(line, self.catalog), placement.x, placement.y)
    end
  end
  local bank233 = assert(self.manifest.text.banks[233], "write labels come from source bank 233")
  local function centeredLabel(tokens, window)
    local parts = {}
    for _, token in ipairs(tokens) do
      if token.kind == "glyph" then
        parts[#parts + 1] = token.text
      end
    end
    local width = text:textWidth(table.concat(parts))
    local x = window.x + math.floor((window.width - width) / 2)
    text:drawLine(tokens, x, window.y + 2)
  end
  local confirmWindow = assert(geometry.confirm, "write drawing uses the source Confirm window")
  centeredLabel(assert(bank233[0], "the write Confirm label is compiled"), confirmWindow)
  local cancelWindow = assert(geometry.cancel, "write drawing uses the source Cancel window")
  centeredLabel(assert(bank233[1], "the write Cancel label is compiled"), cancelWindow)
  local focus = assert(view.focusPos, "write drawing highlights its focused control")
  local highlights = assert(write.highlights, "write chrome carries its five highlights")
  local highlight = assert(highlights[focus + 1], "the focused control carries its highlight")
  local level = view.pulseLevel or 0
  assert(level >= 0 and level <= 13, "write highlights pulse through coefficients 0..13")
  local frame = assert(highlight.frames[level + 1], "write highlights carry fourteen levels")
  graphics.setColor(1, 1, 1, 1)
  ImageSampling.draw(graphics, self:_prepared(frame), nil, frame.anchorX + highlight.x, frame.anchorY + highlight.y)
  if view.warning then
    self:_drawMailPaneModal(resources, bank233[2])
  elseif view.quit ~= nil then
    self:_drawMailPaneModal(resources, bank233[3])
    local quit = view.quit
    local cursor = assert(quit.cursor, "the quit prompt carries its cursor")
    assert(cursor == "yes" or cursor == "no", "the quit cursor answers yes or no")
    -- The source prompt draws two 48x32 buttons at (192,80)/(192,112)
    -- with the selected button highlighted; there is no text cursor.
    local window = assert(resources.windowRenderer, "write modals borrow the shared field-window renderer")
    for _, choice in ipairs({
      { name = "yes", label = "YES", x = 192, y = 80 },
      { name = "no", label = "NO", x = 192, y = 112 },
    }) do
      if cursor == choice.name then
        window:drawStandardWindow(
          { x = choice.x + 8, y = choice.y + 8, width = 32, height = 16 },
          FieldMenuTheme.colors.selected
        )
      end
      text:drawText(choice.label, choice.x + 12, choice.y + 8)
    end
  end
end

-- Draws the write modal window: the all-blank warning or the quit
-- confirmation message in the source window.
---@param resources table<string, unknown>
---@param tokens table[] compiled source message tokens
function MailboxRenderer:_drawMailPaneModal(resources, tokens)
  local text = assert(resources.textRenderer, "write modals borrow the field text renderer")
  local window = assert(resources.windowRenderer, "write modals borrow the shared field-window renderer")
  local frameIndex = resources.applicationFrameIndex
  local box = { x = 16, y = 152, width = 216, height = 32 }
  window:drawWindow(box, frameIndex, text:windowBackgroundColor())
  drawMailLine(text, assert(tokens, "write modals carry their compiled source message"), box.x + 8, box.y + 8)
end

function MailboxRenderer:release()
  if self.released then
    return
  end
  self.released = true
  local pool = assert(self._pool, "mailbox renderer borrows its shared image owner")
  self._pool = nil
  for _, lease in pairs(self.leases) do
    pool:release(lease)
  end
  for _, token in pairs(self._tokens) do
    pool:cancel(token)
  end
  self._tokens = {}
  self.leases = {}
  self.images = {}
end

return MailboxRenderer
