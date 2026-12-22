-- The field's care presentation owner: one per-open lease over the generated
-- manifest of the open care application and its staged images. Preparation advances the shared image
-- pool without blocking, commits one whole renderer bundle when every demanded
-- image is ready, and returns each acquired image lease exactly once on
-- release. Borrowed image pool, text renderer, window renderer and cache are
-- never released here. A missing or unreadable manifest fails the lease instead
-- of drawing a blank scene.
--
-- The script-owned Summary children commit the same way: their bundle carries
-- the summary family the child screen draws with, so one acquisition covers the
-- reminder's own art and the replacement Summary alike.

local AudioCache = require("libs.assets.src.audio.AudioCache")
local CryPlayer = require("libs.hgss.src.audio.CryPlayer")
local EggHatchRenderer = require("libs.hgss.src.ui.EggHatchRenderer")
local EggHatchSurface = require("libs.hgss.src.ui.EggHatchSurface")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldYesNoRenderer = require("libs.hgss.src.ui.FieldYesNoRenderer")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local MoveRelearnerRenderer = require("libs.hgss.src.ui.MoveRelearnerRenderer")
local MonCache = require("libs.assets.src.MonCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local NpcTradeRenderer = require("libs.hgss.src.ui.NpcTradeRenderer")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local SummaryCache = require("libs.assets.src.SummaryCache")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")

local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- The hatch scene's own sound-effect sequences. Their bank is not part of the
-- fixed field-runtime roster, and party prefetch skips Eggs, so the hatch
-- lease demands both the scene's sound bank and the hatched species' cry bank
-- before gameplay can run a scene that would fault on its first sound.
local HATCH_SFX_SEQUENCES = {
  egg = { "SEQ_SE_DP_EGG01", "SEQ_SE_DP_BOWA3" },
  manaphy = { "SEQ_SE_DP_W278", "SEQ_SE_DP_W080C", "SEQ_SE_DP_W361" },
}

-- Resolves the distinct audio-bank identities behind one sequence reference
-- list (symbol strings and numeric sequence ids) from the generated audio
-- index. Answers nil when the index or any named sequence is unavailable so
-- the caller can fail loudly.
---@param cacheFs table<string, unknown>
---@param references (string|integer)[]
---@return integer[]? banks
local function sequenceBanks(cacheFs, references)
  local ok, index = pcall(cacheFs.loadLua, cacheFs, AudioCache.indexPath())
  if not ok or type(index) ~= "table" then
    return nil
  end
  local sequences = index.sequences
  local bySymbol = index.sequenceBySymbol
  if type(sequences) ~= "table" or type(bySymbol) ~= "table" then
    return nil
  end
  local banks, seen = {}, {}
  for _, reference in ipairs(references) do
    local id = type(reference) == "number" and reference or bySymbol[reference]
    local entry = type(id) == "number" and sequences[id] or nil
    local bank = type(entry) == "table" and entry.bankId or nil
    if type(bank) ~= "number" or bank % 1 ~= 0 or bank < 0 then
      return nil
    end
    if not seen[bank] then
      seen[bank] = true
      banks[#banks + 1] = bank
    end
  end
  table.sort(banks)
  return banks
end

---@class PokemonCarePresentationResources
---@field private _cacheFs table<string, unknown> borrowed version cache reader
---@field private _graphics table<string, unknown> the graphics namespace the renderer draws through
---@field private _imagePool table<string, unknown> borrowed session image owner
---@field private _text table<string, unknown> borrowed Font0 field text renderer
---@field private _text1 table<string, unknown> borrowed Font1 field text renderer
---@field private _text4 table<string, unknown> borrowed Font4 field text renderer
---@field private _window table<string, unknown>? borrowed framed window renderer
---@field private _fontDef table<string, unknown> borrowed field font definition
---@field private _frameIndex integer? the player's selected window frame
---@field private _measureDisplay (fun(): table<string, unknown>)? live display facts for the centered care scenes
---@field private _derivedAssets table<string, unknown>? semantic derived-asset host demanding portrait pages
---@field private _promptManifest table<string, unknown>? validated field-UI manifest carrying the compact prompt
---@field private _lease table<string, unknown>? the one active per-open lease
---@field private _released boolean
local PokemonCarePresentationResources = {}
PokemonCarePresentationResources.__index = PokemonCarePresentationResources

---@class PokemonCarePresentationResources.Options
---@field cacheFs table<string, unknown>
---@field graphics table<string, unknown>
---@field imagePool table<string, unknown>
---@field text table<string, unknown>
---@field text1 table<string, unknown>
---@field text4 table<string, unknown>
---@field window table<string, unknown>?
---@field fontDef table<string, unknown>
---@field frameIndex integer?
---@field measureDisplay (fun(): table<string, unknown>)?
---@field derivedAssets table<string, unknown>? semantic derived-asset host demanding portrait pages
---@field promptManifest table<string, unknown>? validated field-UI manifest carrying the compact prompt

---@param opts PokemonCarePresentationResources.Options
---@return PokemonCarePresentationResources
function PokemonCarePresentationResources.new(opts)
  assert(type(opts) == "table", "care preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read and opts.cacheFs.loadLua, "care preparation borrows the version cache")
  local graphics = assert(opts.graphics, "care preparation needs its graphics namespace")
  assert(type(graphics.draw) == "function", "care preparation realizes through the graphics namespace")
  local pool = assert(opts.imagePool, "care preparation borrows the shared image owner")
  assert(
    type(pool.request) == "function" and type(pool.poll) == "function" and type(pool.acquire) == "function",
    "care preparation drives request, poll and acquire"
  )
  assert(type(opts.text) == "table", "care preparation borrows the field text renderer")
  assert(type(opts.text1) == "table", "care preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "care preparation borrows the Font4 renderer")
  assert(type(opts.fontDef) == "table", "care preparation borrows the field font definition")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = graphics,
    _imagePool = pool,
    _text = opts.text,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _fontDef = opts.fontDef,
    _frameIndex = opts.frameIndex,
    _measureDisplay = opts.measureDisplay,
    _derivedAssets = opts.derivedAssets,
    _promptManifest = opts.promptManifest,
    _lease = nil,
    _released = false,
  }, PokemonCarePresentationResources)
end

-- Demands portrait pages through the semantic provisioner before any image
-- request reads them: a cold page (an incoming trade species the party
-- prefetch never warmed) waits instead of failing on its missing file.
-- Without a compilation seam (headless tests) pages read as staged.
---@param pageIds integer[]
---@return boolean ready true once every page receipt is ready
---@return string? failure terminal demand cause, nil while pending/ready
function PokemonCarePresentationResources:_demandPortraitPages(pageIds)
  local derived = self._derivedAssets
  local request = type(derived) == "table" and derived.requestMonPortraitPage or nil
  if type(request) ~= "function" then
    return true, nil
  end
  local allReady = true
  for _, pageId in ipairs(pageIds) do
    local ok, ready, failure = pcall(request, pageId, "required")
    if not ok then
      return false, "care portrait demand failed for page " .. tostring(pageId) .. ": " .. tostring(ready)
    end
    if failure ~= nil then
      return false, "care portrait demand failed for page " .. tostring(pageId) .. ": " .. tostring(failure)
    end
    if ready ~= true then
      allReady = false
    end
  end
  if not allReady then
    return false, nil
  end
  return true, nil
end

---@param lease table<string, unknown>
function PokemonCarePresentationResources:_releaseLeaseInterests(lease)
  local pool = self._imagePool
  for _, token in ipairs(lease._pendingTokens or {}) do
    pcall(pool.cancel, pool, token)
  end
  lease._pendingTokens = {}
  for path, acquired in pairs(lease._acquired or {}) do
    if acquired ~= nil and type(acquired.release) == "function" then
      pcall(acquired.release, acquired)
    end
    lease._acquired[path] = nil
  end
  if lease._presentation ~= nil then
    local presentation = lease._presentation
    lease._presentation = nil
    presentation.renderer:release()
  end
  for _, quad in ipairs(lease._quads or {}) do
    if quad ~= nil and type(quad.release) == "function" then
      pcall(quad.release, quad)
    end
  end
  lease._quads = {}
  if lease._scope ~= nil then
    local scope = lease._scope
    lease._scope = nil
    pcall(scope.release, scope)
  end
  lease._manifest = nil
  lease._reminderManifest = nil
  lease._moveIcons = nil
  lease._promptManifest = nil
  lease._picture = nil
  lease._assets = nil
  lease._portraitPageIds = nil
  lease._portraitPagePaths = nil
  lease._tokensEnrolled = nil
end

-- Rejects a hatch candidate before adoption: release the owned renderer and
-- quads, discard the scope candidate, and preserve the original cause.
---@param lease table<string, unknown>
---@param primary string
---@return table<string, unknown>
function PokemonCarePresentationResources:_failHatchCandidate(lease, primary)
  local details = {}
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, err = pcall(renderer.release, renderer)
    if not ok then
      details[#details + 1] = "renderer release: " .. tostring(err)
    end
  end
  for _, quad in ipairs(lease._quads or {}) do
    if quad ~= nil and type(quad.release) == "function" then
      local ok, err = pcall(quad.release, quad)
      if not ok then
        details[#details + 1] = "quad release: " .. tostring(err)
      end
    end
  end
  lease._quads = {}
  local scope = lease._scope
  if scope ~= nil then
    local ok, err = pcall(scope.discard, scope)
    if not ok then
      details[#details + 1] = "scope discard: " .. tostring(err)
    elseif err ~= nil then
      details[#details + 1] = "scope discard: " .. tostring(err)
    end
  end
  lease._manifest = nil
  lease._picture = nil
  lease._portraitPageIds = nil
  lease._portraitPagePaths = nil
  local message = primary
  if #details > 0 then
    message = message .. "; " .. table.concat(details, "; ")
  end
  return { kind = "failed", error = message }
end

-- Builds the hatch renderer and its prepared visuals/texts over the
-- candidate borrows. Every fallible step runs here, before adoption.
---@param lease table<string, unknown>
---@param manifest table<string, unknown>
---@param images table<string, table<string, unknown>>
---@param request table<string, unknown>
---@return table<string, unknown> renderer
function PokemonCarePresentationResources:_buildHatchRenderer(lease, manifest, images, request)
  local prepared = {}
  local function prepareRecord(record)
    local path = assert(record.image, "hatch visual carries its image")
    if prepared[path] == nil then
      local visual = MenuVisual.visual({
        image = path,
        width = assert(record.width, "hatch visual carries its width"),
        height = assert(record.height, "hatch visual carries its height"),
        offsetX = record.offsetX or 0,
        offsetY = record.offsetY or 0,
      })
      prepared[path] = PreparedMenuVisual.prepare(images, visual)
    end
    return prepared[path]
  end
  prepareRecord(assert(manifest.background, "hatch manifest carries its background"))
  local eggGroup = assert(manifest.egg, "hatch manifest carries its egg")
  local barsGroup = assert(manifest.bars, "hatch manifest carries its bars")
  for _, group in ipairs({ eggGroup, barsGroup }) do
    for _, frame in ipairs(assert(group.frames, "hatch sprite group carries its frames")) do
      prepareRecord(frame)
    end
  end
  local fontDef1 = assert(self._text1.fontDef, "hatch message text borrows the Font1 definition")
  local textsManifest = assert(manifest.texts, "hatch manifest carries its message templates")
  local window = assert(manifest.window, "hatch manifest carries its message window")
  local function prepareTextTokens(tokens, fontDef, font, width, x, y)
    local lines = WindowTextLayout.layout(tokens, fontDef, { width = width, x = x, y = y })
    for _, line in ipairs(lines) do
      font:prepareLineQuads(line.tokens)
    end
    return lines
  end
  local script = {}
  local function prepareScript(key)
    local record = assert(textsManifest[key], "hatch manifest carries its " .. key .. " template")
    local expanded = EggHatchSurface.formatTemplate(
      assert(record.tokens, "hatch text template carries tokens"),
      request.nickname,
      fontDef1
    )
    local lines = prepareTextTokens(expanded, fontDef1, self._text1, assert(window.width), 0, 0)
    local entry = { id = assert(record.id), tokens = expanded, lines = lines }
    assert(script[entry.id] == nil, "hatch script line ids are distinct")
    script[entry.id] = entry
  end
  prepareScript("hatched")
  prepareScript("nicknameQuestion")
  local texts = { script = script }
  local fieldText = assert(self._text, "hatch yes/no widget borrows the field text renderer")
  local fieldWindow = assert(self._window, "hatch yes/no widget borrows the field window renderer")
  local yesNo = {
    renderer = FieldYesNoRenderer.new({
      text = fieldText,
      window = fieldWindow,
    }),
    labels = {
      yes = EggHatchSurface.plainText(
        assert(
          assert(textsManifest.yes, "hatch manifest carries its Yes label").tokens,
          "hatch Yes label carries tokens"
        ),
        "hatch Yes label"
      ),
      no = EggHatchSurface.plainText(
        assert(assert(textsManifest.no, "hatch manifest carries its No label").tokens, "hatch No label carries tokens"),
        "hatch No label"
      ),
    },
    measureText = FieldDialogueTheme.measureText(
      assert(self._text.fontDef, "hatch yes/no widget borrows the field font")
    ),
  }

  -- The species portrait page frames are regions of one borrowed page lease;
  -- the prepared records carry the source centre offset and the 3D anchor.
  local picture = assert(lease._picture, "prepared hatch lease resolved its species picture")
  local pageLease = assert(images[picture.page], "hatch picture page is borrowed: " .. tostring(picture.page))
  local pictureFrames = {}
  for index = 1, 2 do
    local frame = assert(picture.frames[index], "hatch picture carries both frames")
    local visual = MenuVisual.visual({
      image = picture.page,
      width = frame.width,
      height = frame.height,
      offsetX = -math.floor(frame.width / 2),
      offsetY = -math.floor(frame.height / 2),
      region = { x = frame.x, y = frame.y, width = frame.width, height = frame.height },
    })
    local quad = assert(self._graphics.newQuad)(
      frame.x,
      frame.y,
      frame.width,
      frame.height,
      assert(pageLease.width),
      assert(pageLease.height)
    )
    local quads = assert(lease._quads, "hatch lease tracks its picture quads")
    quads[#quads + 1] = quad
    pictureFrames[index] = PreparedMenuVisual.prepare(images, visual, quad)
  end
  local pictureRecord = { frames = pictureFrames, centerY = picture.height + 96 }

  return EggHatchRenderer.new({
    graphics = self._graphics,
    manifest = manifest,
    prepared = prepared,
    images = images,
    texts = texts,
    text1 = self._text1,
    window = self._window,
    frameIndex = self._frameIndex,
    picture = pictureRecord,
    yesNo = yesNo,
    measureDisplay = assert(self._measureDisplay, "the hatch resolves its single centered pane"),
  })
end

-- Demands the hatch scene's own sound-effect bank and the hatched species'
-- cry bank through the semantic provisioner. Answers ready once every bank
-- is staged, pending while any demand is still compiling, and a failure
-- cause when a bank is terminal.
---@param request table<string, unknown>
---@return boolean ready
---@return string? failure
function PokemonCarePresentationResources:_demandHatchAudioBanks(request)
  local derived = self._derivedAssets
  local requestBank = type(derived) == "table" and derived.requestAudioBank or nil
  if type(requestBank) ~= "function" then
    return true, nil
  end
  local variant = assert(request.variant, "the hatch request names its variant") --[[@as string]]
  local symbols = assert(HATCH_SFX_SEQUENCES[variant], "the hatch request names a known variant")
  ---@type (string|integer)[]
  local references = {
    CryPlayer.STANDARD_CRY_SEQUENCE_ID --[[@as integer]],
  }
  for _, symbol in ipairs(symbols) do
    references[#references + 1] = symbol
  end
  local sfxBanks = sequenceBanks(self._cacheFs, references)
  if sfxBanks == nil then
    return false, "the hatch scene sound bank is unavailable from the audio index"
  end
  local species = assert(request.species, "the hatch request carries its species") --[[@as integer]]
  local form = assert(request.form, "the hatch request carries its form") --[[@as integer]]
  local banks, seen = {}, {}
  local function add(bankId)
    assert(
      type(bankId) == "number" and bankId % 1 == 0 and bankId >= 0,
      "hatch audio banks are non-negative integer identities"
    )
    if not seen[bankId] then
      seen[bankId] = true
      banks[#banks + 1] = bankId
    end
  end
  add(CryPlayer.bankFor(species, form))
  for _, bankId in
    ipairs(sfxBanks --[[@as integer[] ]])
  do
    add(bankId)
  end
  table.sort(banks)
  local pending = false
  for _, bankId in ipairs(banks) do
    local ok, ready, failure = pcall(requestBank, bankId, "required")
    if not ok then
      return false, "hatch audio bank demand failed for bank " .. tostring(bankId) .. ": " .. tostring(ready)
    end
    if failure ~= nil then
      return false, "hatch audio bank demand failed for bank " .. tostring(bankId) .. ": " .. tostring(failure)
    end
    if ready ~= true then
      pending = true
    end
  end
  if pending then
    return false, nil
  end
  return true, nil
end

-- Prepares one hatch lease over the shared scoped image lane: resolves the
-- subject portrait page, builds the prepared visuals/texts and renderer over
-- the candidate borrows, adopts the candidate and publishes the bundle.
---@param lease table<string, unknown>
---@param request table<string, unknown>
---@return table<string, unknown> preparation outcome
function PokemonCarePresentationResources:_prepareHatchLease(lease, request)
  if lease._presentation ~= nil then
    return { kind = "ready", presentation = lease._presentation }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(PokemonCareCache.loadHatchManifest, self._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return self:_failHatchCandidate(lease, "the care presentation manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared hatch leases resolve their manifest before enrollment")
  if lease._picture == nil then
    local ok, picture, page, pageId = pcall(self._hatchPicture, self, manifest, request)
    if not ok then
      return self:_failHatchCandidate(lease, "hatch picture resolution failed: " .. tostring(picture))
    end
    lease._picture = picture
    lease._portraitPagePaths = { page }
    lease._portraitPageIds = { pageId }
  end
  local ready, demandFailure =
    self:_demandPortraitPages(assert(lease._portraitPageIds, "hatch lease carries its portrait page"))
  if demandFailure ~= nil then
    return self:_failHatchCandidate(lease, demandFailure)
  end
  if not ready then
    return { kind = "pending" }
  end
  local paths = PokemonCareCache.referencedHatchPaths(manifest)
  for _, page in ipairs(assert(lease._portraitPagePaths, "hatch lease carries its portrait page path")) do
    paths[#paths + 1] = page
  end
  local scope = assert(lease._scope, "a live hatch lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "failed" then
    return self:_failHatchCandidate(lease, assert(result.error, "failed hatch image preparation names its cause"))
  end
  local audioReady, audioFailure = self:_demandHatchAudioBanks(request)
  if audioFailure ~= nil then
    return self:_failHatchCandidate(lease, audioFailure)
  end
  if not audioReady then
    return { kind = "pending" }
  end
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  local candidate = assert(result.candidate, "a ready hatch preparation carries its candidate")
  local images = candidate.images
  local built, renderer = pcall(self._buildHatchRenderer, self, lease, manifest, images, request)
  if not built then
    return self:_failHatchCandidate(lease, "hatch renderer failed: " .. tostring(renderer))
  end
  lease._renderer = renderer
  local retire = scope:adopt(candidate)
  local presentation = { renderer = renderer, images = images, manifest = manifest, name = request.nickname }
  lease._presentation = presentation
  lease._assets = { renderer = renderer, manifest = manifest, images = images }
  local retirementFailure = retire()
  if retirementFailure ~= nil then
    return { kind = "ready", presentation = presentation, assets = lease._assets, retirementError = retirementFailure }
  end
  return { kind = "ready", presentation = presentation, assets = lease._assets }
end

-- The mon portraits a trade scene draws, per detached subject: the generated
-- page that carries the subject's own selector, its two frame rectangles (the
-- front animation swaps between them), and the source's front picture height
-- for that selector. The height only depends
-- on species, form and gender, so shiny selectors share the plain entry.
---@param manifest table<string, unknown> trade manifest
---@param request table<string, unknown> trade request
---@return table<string, table<string, unknown>> pictures
---@return string[] pagePaths
---@return integer[] pageIds portrait pages behind both subjects in subject order
function PokemonCarePresentationResources:_tradePictures(manifest, request)
  local portraits = self._cacheFs:loadLua(MonCache.portraitManifestPath())
  assert(type(portraits) == "table" and type(portraits.entries) == "table", "the mon portrait family is published")
  local entries = portraits.entries --[[@as table<string, table<string, unknown>>]]
  local heights = assert(assert(manifest.pictures, "the trade manifest carries its pictures") --[[@as table]]).heights
  local pictures = {}
  local pages = {}
  for _, subjectKey in ipairs({ "outgoing", "incoming" }) do
    local subject = assert(request[subjectKey], "the trade request carries both subjects") --[[@as table]]
    local selector = MonCache.portraitSelector(subject.speciesKey, subject.form, subject.gender, subject.shiny)
    local entry = assert(entries[selector], "the mon portrait family carries the trade picture " .. tostring(selector)) --[[@as table]]
    local frames = {}
    for index = 1, 2 do
      local frame = assert(assert(entry.frames)[index], "a portrait entry carries both frames") --[[@as table]]
      frames[index] = { x = frame.x, y = frame.y, width = frame.width, height = frame.height }
    end
    local plain = MonCache.portraitSelector(subject.speciesKey, subject.form, subject.gender, false)
    local height = assert(heights[plain], "the trade manifest carries the picture height for " .. tostring(plain)) --[[@as integer]]
    local page = MonCache.portraitPagePath(assert(entry.pageId, "a portrait entry names its page") --[[@as integer]])
    pictures[subjectKey] = {
      page = page,
      frames = frames,
      height = height,
    }
    pages[#pages + 1] = page
  end
  local pageIds = {}
  for _, subjectKey in ipairs({ "outgoing", "incoming" }) do
    local subject = assert(request[subjectKey], "the trade request carries both subjects")
    local selector = MonCache.portraitSelector(subject.speciesKey, subject.form, subject.gender, subject.shiny)
    local entry = assert(entries[selector], "the mon portrait family carries the trade picture " .. tostring(selector))
    pageIds[#pageIds + 1] = assert(entry.pageId, "a portrait entry names its page")
  end
  return pictures, pages, pageIds
end

-- The hatch scene's species picture: the generated portrait page carrying the
-- hatched subject's own selector, its two animation frame rectangles, and the
-- source front picture height the hatch centre offset reads. The height only
-- depends on species, form and gender, so shiny selectors share the plain
-- entry.
---@param manifest table<string, unknown> hatch manifest
---@param request table<string, unknown> hatch request
---@return { page: string, frames: { x: integer, y: integer, width: integer, height: integer }[], height: integer }, string pagePath, integer pageId
function PokemonCarePresentationResources:_hatchPicture(manifest, request)
  local portraits = self._cacheFs:loadLua(MonCache.portraitManifestPath())
  assert(type(portraits) == "table" and type(portraits.entries) == "table", "the mon portrait family is published")
  local entries = portraits.entries --[[@as table<string, table<string, unknown>>]]
  local selector = MonCache.portraitSelector(request.speciesKey, request.form, request.gender, request.shiny)
  local entry = assert(entries[selector], "the mon portrait family carries the hatch picture " .. tostring(selector)) --[[@as table]]
  local frames = {}
  for index = 1, 2 do
    local frame = assert(assert(entry.frames)[index], "a portrait entry carries both frames") --[[@as table]]
    frames[index] = { x = frame.x, y = frame.y, width = frame.width, height = frame.height }
  end
  local plain = MonCache.portraitSelector(request.speciesKey, request.form, request.gender, false)
  local heights = assert(assert(manifest.pictures, "the hatch manifest carries its pictures") --[[@as table]]).heights
  local height = assert(heights[plain], "the hatch manifest carries the picture height for " .. tostring(plain)) --[[@as integer]]
  local pageId = assert(entry.pageId, "a portrait entry names its page") --[[@as integer]]
  local page = MonCache.portraitPagePath(pageId)
  return { page = page, frames = frames, height = height }, page, pageId
end

-- The reminder's main-screen picture: the generated portrait page carrying the
-- subject's own selector and that entry's first frame. The scene draws it as
-- the source's centred Pokémon picture over the main screen's own surface.
---@param request table<string, unknown>
---@return { page: string, frame: { x: integer, y: integer, width: integer, height: integer } }
---@return string page path
---@return integer pageId portrait page behind the subject
function PokemonCarePresentationResources:_reminderPicture(request)
  local subject = assert(request.subject, "the reminder request carries its subject") --[[@as table]]
  local portraits = self._cacheFs:loadLua(MonCache.portraitManifestPath())
  assert(type(portraits) == "table" and type(portraits.entries) == "table", "the mon portrait family is published")
  local entries = portraits.entries --[[@as table<string, table<string, unknown>>]]
  local selector = MonCache.portraitSelector(subject.speciesKey, subject.form, subject.gender, subject.shiny)
  local entry = assert(entries[selector], "the mon portrait family carries the reminder picture " .. tostring(selector))
  local frame = assert(assert(entry.frames)[1], "a portrait entry carries its first frame") --[[@as table]]
  local pageId = assert(entry.pageId, "a portrait entry names its page") --[[@as integer]]
  local page = MonCache.portraitPagePath(pageId)
  return {
    page = page,
    frame = { x = frame.x, y = frame.y, width = frame.width, height = frame.height },
  },
    page,
    pageId
end

-- The compact prompt atlas paths referenced by the field-UI manifest: the
-- reminder reuses the shared Yes/No prompt art rather than a private copy.
---@param promptManifest table<string, unknown>
---@return string[]
local function promptAtlasPaths(promptManifest)
  local paths, seen = {}, {}
  local shape = assert(
    assert(
      assert(promptManifest.yesNoPrompt, "the field-UI manifest carries the prompt section").shapes,
      "prompt shapes"
    ).compact,
    "the field-UI manifest carries the compact prompt shape"
  )
  local assets = assert(promptManifest.assets, "the field-UI manifest carries its asset map")
  for _, row in ipairs({ "yes", "no" }) do
    local states = assert(shape[row], "the compact prompt carries its " .. row .. " row")
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = assert(states[state], "the compact prompt carries its " .. row .. "." .. state .. " visual")
      local asset = assert(assets[assert(visual.asset, "a prompt visual names its atlas")], "prompt asset is missing")
      local path = assert(asset.image, "a prompt asset names its image")
      if not seen[path] then
        seen[path] = true
        paths[#paths + 1] = path
      end
    end
  end
  table.sort(paths)
  return paths
end

-- The scripted Summary kinds commit the summary family beside the reminder's
-- own art: the child screen and the reminder's replacement Summary draw from the
-- family the field already publishes, never from a second definition.
---@param lease table<string, unknown>
---@param request table<string, unknown>
---@return boolean prepared true once image requests are enrolled
---@return string? failure terminal cause, nil while pending/enrolled
---@return boolean? pending true while portrait pages still compile
function PokemonCarePresentationResources:_prepareScriptedManifests(lease, request)
  if lease._assets ~= nil then
    return true, nil, nil
  end
  local ok, manifest = pcall(SummaryCache.loadManifest, self._cacheFs)
  if not ok or type(manifest) ~= "table" then
    return false, "the summary family is unavailable: " .. tostring(manifest), nil
  end
  local assets = { manifest = manifest }
  local paths = {}
  if request.kind == PokemonCareInterface.KINDS.move_relearner then
    local reminderOk, reminder = pcall(PokemonCareCache.loadReminderManifest, self._cacheFs)
    if not reminderOk or type(reminder) ~= "table" then
      return false, "the reminder presentation manifest is unavailable: " .. tostring(reminder), nil
    end
    local picture, page, pageId = self:_reminderPicture(request)
    local ready, demandFailure = self:_demandPortraitPages({ pageId })
    if demandFailure ~= nil then
      return false, demandFailure, nil
    end
    if not ready then
      lease._picture = picture
      return false, nil, true
    end
    local iconsOk, icons = pcall(MoveIconCache.loadManifest, self._cacheFs)
    if not iconsOk or type(icons) ~= "table" then
      return false, "the move icon family is unavailable: " .. tostring(icons), nil
    end
    local promptManifest = self._promptManifest
    if promptManifest == nil then
      local promptOk, loaded = pcall(self._cacheFs.loadLua, self._cacheFs, FieldUiAssetCache.manifestPath())
      if not promptOk or type(loaded) ~= "table" or loaded.schema ~= FieldUiAssetCache.SCHEMA then
        return false, "the field-UI prompt manifest is unavailable: " .. tostring(loaded), nil
      end
      promptManifest = loaded
    end
    assets.reminder = reminder
    assets.moveIcons = icons
    assets.promptManifest = promptManifest
    lease._reminderManifest = reminder
    lease._moveIcons = icons
    lease._promptManifest = promptManifest
    lease._picture = picture
    paths[#paths + 1] = page
    for _, path in ipairs(PokemonCareCache.referencedReminderPaths(reminder)) do
      paths[#paths + 1] = path
    end
    for _, path in ipairs(MoveIconCache.referencedPaths(icons)) do
      paths[#paths + 1] = path
    end
    for _, path in ipairs(promptAtlasPaths(promptManifest)) do
      paths[#paths + 1] = path
    end
  end
  lease._assets = assets
  local pool = self._imagePool
  for _, path in ipairs(paths) do
    local requested, token = pcall(pool.request, pool, path, POOLED_SAMPLER, "demand")
    if not requested then
      return false, "care image request failed: " .. tostring(token), nil
    end
    lease._tokens[path] = token
    lease._pendingTokens[#lease._pendingTokens + 1] = token
  end
  return true, nil, nil
end

---@param lease table<string, unknown>
---@param request table<string, unknown>
---@return table<string, unknown> preparation outcome
function PokemonCarePresentationResources:_prepareLease(lease, request)
  if lease._presentation ~= nil then
    return { kind = "ready", presentation = lease._presentation, assets = lease._assets }
  end
  if request.kind == PokemonCareInterface.KINDS.hatch then
    return self:_prepareHatchLease(lease, request)
  end
  local trade = request.kind == PokemonCareInterface.KINDS.trade
  local scripted = request.kind == PokemonCareInterface.KINDS.move_relearner
    or request.kind == PokemonCareInterface.KINDS.summary_application
  if scripted then
    local prepared, failure, pending = self:_prepareScriptedManifests(lease, request)
    if pending then
      return { kind = "pending" }
    end
    if not prepared then
      self:_releaseLeaseInterests(lease)
      return { kind = "failed", error = failure }
    end
  elseif lease._tokensEnrolled ~= true then
    assert(trade, "only the trade sequence rides the pool-backed care lease")
    if lease._manifest == nil then
      local ok, manifest = pcall(PokemonCareCache.loadTradeManifest, self._cacheFs)
      if not ok or type(manifest) ~= "table" then
        self:_releaseLeaseInterests(lease)
        return { kind = "failed", error = "the care presentation manifest is unavailable: " .. tostring(manifest) }
      end
      lease._manifest = manifest
      local pictures, pages, pageIds = self:_tradePictures(manifest, request)
      lease._pictures = pictures
      lease._portraitPagePaths = pages
      lease._portraitPageIds = pageIds
    end
    local ready, demandFailure =
      self:_demandPortraitPages(assert(lease._portraitPageIds, "trade leases carry portrait pages"))
    if demandFailure ~= nil then
      self:_releaseLeaseInterests(lease)
      return { kind = "failed", error = demandFailure }
    end
    if not ready then
      return { kind = "pending" }
    end
    local manifest = assert(lease._manifest, "prepared leases resolve their manifest before enrollment")
    local paths = PokemonCareCache.referencedTradePaths(manifest)
    for _, page in ipairs(assert(lease._portraitPagePaths, "trade leases resolve portrait pages before enrollment")) do
      paths[#paths + 1] = page
    end
    local pool = self._imagePool
    for _, path in ipairs(paths) do
      if lease._tokens[path] == nil then
        local requested, token = pcall(pool.request, pool, path, POOLED_SAMPLER, "demand")
        if not requested then
          self:_releaseLeaseInterests(lease)
          return { kind = "failed", error = "care image request failed: " .. tostring(token) }
        end
        lease._tokens[path] = token
        lease._pendingTokens[#lease._pendingTokens + 1] = token
      end
    end
    lease._tokensEnrolled = true
  end
  local pool = self._imagePool
  local images = {}
  for path, token in pairs(lease._tokens) do
    if lease._acquired[path] == nil then
      local status, failure = pool:poll(token)
      if status == "failed" then
        self:_releaseLeaseInterests(lease)
        return { kind = "failed", error = "hatch image is missing: " .. tostring(failure or path) }
      end
      if status ~= "ready" then
        return { kind = "pending" }
      end
      local acquiredOk, acquired = pcall(pool.acquire, pool, token)
      if not acquiredOk then
        self:_releaseLeaseInterests(lease)
        return { kind = "failed", error = "hatch image acquire failed: " .. tostring(acquired) }
      end
      lease._acquired[path] = acquired
      for index, pending in ipairs(lease._pendingTokens) do
        if pending == token then
          table.remove(lease._pendingTokens, index)
          break
        end
      end
    end
    -- The renderers draw the borrows themselves: an indexed pool image only
    -- shows its colours through its own palette.
    images[path] = lease._acquired[path]
  end
  if scripted then
    local assets = assert(lease._assets, "scripted leases commit their family bundle")
    if request.kind == PokemonCareInterface.KINDS.summary_application then
      return { kind = "ready", presentation = nil, assets = assets }
    end
    local reminderManifest = assert(lease._reminderManifest, "the reminder lease carries its own family")
    local built, renderer = pcall(MoveRelearnerRenderer.new, {
      graphics = self._graphics,
      manifest = reminderManifest,
      images = images,
      picture = assert(lease._picture, "the reminder lease carries its subject picture"),
      measureDisplay = assert(self._measureDisplay, "the reminder renders its two source screens"),
      text = self._text,
      window = self._window,
      fontDef = self._fontDef,
      frameIndex = self._frameIndex,
      moveIcons = lease._moveIcons,
      promptManifest = lease._promptManifest,
    })
    if not built then
      self:_releaseLeaseInterests(lease)
      return { kind = "failed", error = "care renderer failed: " .. tostring(renderer) }
    end
    local presentation = { renderer = renderer, images = images, manifest = reminderManifest, name = request.nickname }
    lease._presentation = presentation
    return { kind = "ready", presentation = presentation, assets = assets }
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local rendererOptions = {
    graphics = self._graphics,
    cacheFs = self._cacheFs,
    imageAssets = self._imagePool,
    manifest = manifest,
    images = images,
    pictures = lease._pictures,
    text = self._text,
    window = self._window,
    fontDef = self._fontDef,
    frameIndex = self._frameIndex,
    measureDisplay = assert(self._measureDisplay, "the trade renders its two source screens"),
  }
  local rendererOk, renderer = pcall(NpcTradeRenderer.new, rendererOptions)
  if not rendererOk then
    self:_releaseLeaseInterests(lease)
    return { kind = "failed", error = "care renderer failed: " .. tostring(renderer) }
  end
  local presentation = {
    renderer = renderer,
    images = images,
    manifest = manifest,
    name = request.playerName,
  }
  lease._presentation = presentation
  return { kind = "ready", presentation = presentation }
end

-- Acquires the one active per-open lease. A second concurrent acquire is a
-- composition error: one hatch application owns the presentation.
---@param request table<string, unknown>
---@return table<string, unknown> lease with prepare/presentation/release
function PokemonCarePresentationResources:acquire(request)
  assert(not self._released, "care preparation is released")
  assert(self._lease == nil, "one care lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _request = request,
    _released = false,
    _manifest = nil,
    _reminderManifest = nil,
    _assets = nil,
    _pictures = nil,
    _portraitPageIds = nil,
    _portraitPagePaths = nil,
    _tokensEnrolled = nil,
    _tokens = {},
    _pendingTokens = {},
    _acquired = {},
    _presentation = nil,
    _scope = request.kind == PokemonCareInterface.KINDS.hatch and MenuImageScope.new(self._imagePool) or nil,
    _quads = {},
    _renderer = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "care lease is released" }
    end
    local ok, outcome = pcall(PokemonCarePresentationResources._prepareLease, owner, self, self._request)
    if not ok then
      owner:_releaseLeaseInterests(self)
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  function lease:presentation()
    return self._presentation
  end
  function lease:release()
    owner:_releaseLease(self)
  end
  self._lease = lease
  return lease
end

-- Releases one lease exactly once: a released child frees the owner for the
-- next application, and a child released after the field lifetime only drops
-- its own state.
---@param lease table<string, unknown>
function PokemonCarePresentationResources:_releaseLease(lease)
  if lease._released then
    return
  end
  lease._released = true
  if not self._released then
    self:_releaseLeaseInterests(lease)
  end
  if self._lease == lease then
    self._lease = nil
  end
end

-- Idempotent release of the field lifetime: invalidates the active lease and
-- returns every acquired image lease exactly once. Borrowed collaborators stay
-- alive.
function PokemonCarePresentationResources:release()
  if self._released then
    return
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    self:_releaseLeaseInterests(lease)
  end
end

return PokemonCarePresentationResources
