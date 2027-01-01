-- Field-local presented-battle adapter. One envelope per field lifetime owns
-- cover and readiness while delegating each launch to a live per-launch
-- battle screen built through its bindable factory. It never chooses
-- moves, generates opponents, interprets raw battle graphics, or publishes
-- party, bag, or money consequences: the field runtime owns the launch
-- machine and receipts, the battle runtime owns mechanics and publication,
-- and the blackout flow owns defeat recovery. Draw calls are read-only;
-- the fixed clock is the only thing that advances presentation.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
local CryPlayer = require("libs.hgss.src.audio.CryPlayer")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local MenuVisual = require("libs.assets.src.MenuVisual")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattleScreenState = require("game.hgss.src.battle.BattleScreenState")
local EvolutionScenePresenter = require("game.hgss.src.battle.EvolutionScenePresenter")
local FieldEvolutionAssets = require("game.hgss.src.field.FieldEvolutionAssets")
local MonCache = require("libs.assets.src.MonCache")
local SummaryModel = require("libs.hgss.src.ui.SummaryModel")
local BattleEncounterTransition = require("libs.hgss.src.transition.BattleEncounterTransition")
local BattleEncounterPaletteImage = require("game.hgss.src.battle.BattleEncounterPaletteImage")
local BattleMusicSelection = require("game.hgss.src.battle.BattleMusicSelection")
local BattlePresentationFlow = require("game.hgss.src.battle.BattlePresentationFlow")
local PartyAssetPrefetch = require("game.hgss.src.field.PartyAssetPrefetch")
local TransitionFamilyFactory = require("libs.hgss.src.transition.TransitionFamilyFactory")

-- Resolves the registration-card pokedex owner at battle launch: a table
-- borrows directly (the historical test shape) while a callable resolves
-- the lazily owned field leaf only when a battle actually needs it.
---@param pokedex (table<string, unknown>|fun(): table<string, unknown>)?
---@return table<string, unknown>?
local function resolvePokedexOwner(pokedex)
  if type(pokedex) == "function" then
    local owner = pokedex()
    assert(type(owner) == "table", "the pokedex callable must resolve its presentation owner")
    return owner
  end
  return pokedex
end

---@class FieldBattlePresentation
---@field _cacheFs table<string, unknown> versioned derived cache behind demand validation
---@field _hapticFeedback fun(kind: string, source: string?)? borrowed host haptic effect callable, presentation-only
---@field _derivedAssets table<string, function>? borrowed staged battle-art demand host, never disposed here
---@field _text table<string, unknown> borrowed text services behind plan rendering
---@field _windows table<string, unknown> borrowed window services behind plan rendering
---@field _screenAudio table<string, unknown> semantic cue-audio boundary behind the screen
---@field _pokedex (table<string, unknown>|fun(): table<string, unknown>)? borrowed field pokedex owner behind the registration card, or a callable resolving it only when a battle launches
---@field _itemCatalog table<string, unknown>? borrowed immutable item catalog behind battle bag grouping
---@field _monCatalog table<string, unknown>? borrowed immutable mon catalog behind machine display facts
---@field _bagCursor table<string, unknown>? borrowed runtime-only field bag cursor behind the last-used shortcut
---@field _monIconProvider table<string, unknown>? field-owned icon page provider borrowed for battle command icons
---@field _battleMenus table<string, unknown> borrowed field-owned bag and party presentation services
---@field _summary table<string, unknown>? field-owned Summary application dependencies
---@field _namingProvider table<string, unknown>? borrowed field naming services behind the capture nickname screen
---@field _imageFailures table<string, string> terminal upload failures by key, latched for the envelope lifetime
---@field _pendingSceneImage { path: string, token: integer }? pre-enrolled scene image ticket behind the pending build
---@field _pendingUploads table<string, { token: integer, sampler: table<string, string> }[]> live pool tickets by staged image path, each carrying its effective sampler
---@field _enrolledUploads table<string, boolean> staged image paths already enrolled this launch
---@field _warmPinned table<string, FieldBattlePresentation.PooledHandle> scene-independent borrows kept across launches
---@field _warmPaths table<string, string> staged image path behind each warm pin, for exact reuse matching
---@field _warmSamplers table<string, table<string, string>> pool sampler behind each warm pin, for exact reuse matching
---@field _warmTickets { key: string, path: string, sampler: table<string, string>?, token: integer }[] pending speculative pool tickets in enrollment order
---@field _warmDesired string? predicted scene key the speculative ledger currently serves
---@field _warmFailed table<string, string> latched speculative failures by staged image path for the desired scene
---@field _warmPlan { sceneKey: string, record: BattlePresentationCache.SceneRecord, ordered: { key: string, path: string, sampler: table<string, string>? }[] }? validated one-prediction scene plan behind pending image tickets
---@field _warmPlanFailure string? terminal speculative planning failure behind the desired scene
---@field _warmBg3Key string? scene key behind the staged speculative BG3 source values
---@field _warmBg3 table<string, unknown>? staged speculative BG3 characters/map/palette source values by exact scene
---@field _warmBg3Request FieldBattlePresentation.SourceRequest? pending speculative character source
---@field _warmBg3Metadata table<string, unknown>? speculative BG3 map/palette waiting on its character source
---@field _warmFailure string? last attributable idle warmup diagnostic, never raised into field update
---@field _manifestDocs table<string, table<string, unknown>> parsed core presentation manifest, portrait manifest, and audio index for the envelope lifetime
---@field _launchManifest table<string, unknown>? shallow per-launch battle view over the verified core
---@field _portraitSources table<string, table<string, unknown>>? per-selector immutable CPU portrait sources behind single sidecar reads
---@field _launchLeafRecords { trainerPictures: table<string, table<string, unknown>>, battleBalls: table<string, table<string, unknown>>, evolution: table<string, unknown>? } per-launch staged leaf entries, released with the launch
---@field _measureDisplay fun(): table<string, unknown> live display facts
---@field _graphics table<string, unknown>? host graphics namespace enabling GPU upload, nil for data descriptors
---@field _manifest table<string, unknown> staged or planning presentation manifest
---@field _services table<string, unknown> cache-backed preparation services carrying prepare/drawable/release
---@field _paletteOwner table<string, unknown>? battle-local indexed palette sampler owner behind launch uploads
---@field _launchId string? active launch identity, nil outside launches
---@field _descriptor table<string, unknown>? active launch descriptor from the runtime
---@field _battleSpeed integer admitted presentation speed factor behind the launch, 1 outside launches
---@field _pendingFailed boolean true once the envelope reported its terminal launch failure
---@field _pendingBuild boolean true while a scheduled launch still awaits its deferred screen
---@field _perfWaitScene boolean? true while the required battle-scene demand is actually pending
---@field _portDisposed boolean true once the live five-operation port released its screen
---@field _recoveryPointerId string|number|nil pending recovery press identity awaiting its release
---@field _screen table<string, unknown>? live per-launch battle screen
---@field _port table<string, unknown>? live five-operation port behind the owned battle
---@field _innerPort table<string, unknown>? owned screen port a pending facade forwards to once built
---@field _lastStatus table<string, unknown>? latest observed launch status snapshot
---@field _cover integer current opaque-black cover coefficient on the 0..16 scale
---@field _accumulator number source-frame time held toward the next cover step
---@field _revealingBattle boolean true once the constructed battle starts its reveal
---@field _entrySourceVisible boolean true once the accepted tick published the first native battle visual
---@field _musicStarted boolean true once battle music was attempted for the launch
---@field _musicNote string? battle-music start note, set once the staged track voices
---@field _musicBankIds integer[]? admission snapshot behind the gated music start, refreshed while empty
---@field _cryBankIds integer[]? admission snapshot of demanded cry banks behind the gated music start
---@field _effectBankIds table<integer, boolean> effect sound banks whose required sources this launch retains
---@field _musicRole string? chosen battle-music symbol behind the exact demand closure
---@field _resultMusicPlayed boolean true once the result music swap was attempted for the launch
---@field _captureAnimationRng (fun(): table<string, unknown>) | nil detached visual-launch capture closure behind the shared seed
---@field _splRandomState table<string, integer>? borrowed boot stream record shared by one boot
---@field _animationRngState { state: integer, calls: number }? captured visual-launch generator state behind the shared seed
---@field _pool table<string, unknown>? borrowed shared generated-image owner, required once graphics resolve pixels
---@field _contestChildFactory (fun(request: table<string, unknown>): table<string, unknown>)? per-catch comparison child factory for contest-choice launches
---@field _contestChild table<string, unknown>? the one live comparison child screen of the current launch
---@field _leases table<string, FieldBattlePresentation.PooledHandle> shared-owner leases by drawable key
---@field _warmParticles table<string, FieldBattlePresentation.ParticleEntry[]> encounter particle textures each scene group holding or acquiring pins must carry
---@field _fieldRenderer table<string, unknown>? field-local native plane compositor
---@field _fieldCamera fun(): table<string, unknown>? current field camera provider
---@field _captureFieldLayers fun(spare: table<string, unknown>?): table<string, unknown>? fresh launch-owned native field planes, reusing the spare slot when compatible
---@field _transition table<string, unknown>? selected launch-owned native transition
---@field _transitionContext table<string, unknown>? immutable context captured before field mutation
---@field _transitionCapture table<string, unknown>? published source-tick native field planes drawn by the envelope
---@field _transitionCaptureSpare table<string, unknown>? unpublished reusable slot filled by the next source tick
---@field _transitionFailed boolean true after a reported native transition failure
---@field _disposed boolean
local FieldBattlePresentation = {}
FieldBattlePresentation.__index = FieldBattlePresentation

FieldBattlePresentation.COVER_MAX = 16
FieldBattlePresentation.COVER_STEP = 2
FieldBattlePresentation.COVER_COLOR = 0
FieldBattlePresentation.COVER_COLOR_WHITE = 1
FieldBattlePresentation.SOURCE_FRAME = SourceTick.DT
FieldBattlePresentation.SOURCE_EPSILON = 1e-12
FieldBattlePresentation.MAX_CATCH_UP = 6

---@class FieldBattlePresentation.Options
---@field cacheFs table<string, unknown> versioned derived cache behind demand validation
---@field windows table<string, unknown> borrowed window services behind plan rendering
---@field text table<string, unknown> borrowed text services behind plan rendering
---@field audio table<string, unknown>? semantic cue-audio boundary behind the screen
---@field pokedex (table<string, unknown>|fun(): table<string, unknown>)? borrowed field presentation resource owner behind the registration card, or a callable resolving it only when a battle launches
---@field measureDisplay fun(): table<string, unknown> live display facts
---@field derivedAssets table<string, function>? borrowed staged battle-art demand host
---@field graphics table<string, unknown>? host graphics namespace enabling GPU upload, nil for data descriptors
---@field itemCatalog table<string, unknown>? borrowed immutable item catalog behind battle bag grouping
---@field monCatalog table<string, unknown>? borrowed immutable mon catalog behind machine display facts
---@field bagCursor table<string, unknown>? borrowed runtime-only field bag cursor behind the last-used shortcut
---@field monIconProvider table<string, unknown>? borrowed field icon page provider for the active command icon
---@field battleMenus table<string, unknown> borrowed field-owned bag and party presentation services
---@field summary table<string, unknown>? borrowed field SummaryScreenState dependencies for evolution move replacement
---@field imagePool table<string, unknown>? borrowed shared generated-image owner behind pooled uploads, required to resolve graphical drawables
---@field fieldRenderer table<string, unknown>? field-local native plane compositor
---@field fieldCamera fun(): table<string, unknown>? current field camera provider
---@field captureFieldLayers fun(): table<string, unknown>? fresh launch-owned native field planes
---@field captureAnimationRng (fun(): table<string, unknown>) | nil detached visual-launch capture closure behind the shared seed
---@field splRandomState table<string, integer>? borrowed boot stream record shared by one boot
---@field hapticFeedback fun(kind: string, source: string?)? optional host haptic effect callable, presentation-only
---@field overrides table<string, unknown>? per-instance scene, frame, and case inputs
---@field namingProvider table<string, unknown>? borrowed field naming services behind the capture nickname screen
---@field contestChildFactory (fun(request: table<string, unknown>): table<string, unknown>)? per-catch comparison child factory, absent on headless envelopes

---@class FieldBattlePresentation.PooledHandle
---@field lease table<string, unknown> shared-owner borrow returned at release or disposal
---@field handle table<string, unknown> resolved drawable behind the borrow: the pool lease itself for whole images, or a lease-plus-quad pair for atlas cells. Renderers draw through the lease sampler surface, never the bare image.

---@class FieldBattlePresentation.LiveEffectResource
---@field kind string staged descriptor kind
---@field payloadPath string cache-relative staged payload path behind the entry
---@field contentIdentity unknown staged content identity the descriptor declared
---@field payload table<string, unknown> immutable normalized payload every lease borrows
---@field handle table<string, unknown>? uploaded image for a graphical texture, nil otherwise
---@field leases table<table<string, unknown>, boolean> outstanding semantic lease identities
---@field count integer outstanding lease count

---@return table<string, unknown> silent cue sink used when no audio boundary is composed
local function nullAudio()
  local function play(_)
    return true
  end
  return {
    play = play,
  }
end

---@param cacheFs table<string, unknown>
---@return table<string, unknown> staged manifest, or the planning inventory before staging
local function loadManifest(cacheFs)
  return BattlePresentationCache.load(cacheFs)
end

---@class FieldBattlePresentation.StagedImage
---@field image string cache-relative staged image path
---@field sourceIndices BattlePresentationCache.SourceIndices? source-index map metadata for palette-composed art
---@field paletteSource { firstSlot: integer, words: integer[] }? source palette words and physical base for palette-composed art

---@class FieldBattlePresentation.MoveButton
---@field empty string blank-slot image path
---@field types table<string, table<string, string>> image paths by move type, then by normal/pressed state
---@field sourceIndices { empty: BattlePresentationCache.MenuPatchSourceIndices, types: table<string, { normal: BattlePresentationCache.MenuPatchSourceIndices, pressed: BattlePresentationCache.MenuPatchSourceIndices }> } source maps paired with each cropped image

---@class FieldBattlePresentation.TargetButtonPatch
---@field image string cache-relative staged image path
---@field x integer screen pixel origin horizontal
---@field y integer screen pixel origin vertical
---@field width integer cropped raster width in pixels
---@field height integer cropped raster height in pixels
---@field sourceIndices BattlePresentationCache.MenuPatchSourceIndices raw SUB_BG source-index map

---@class FieldBattlePresentation.MenuScreen
---@field image string base screen image path
---@field sourceIndices BattlePresentationCache.SourceIndices raw source palette slots for encounter fade pixels
---@field backgrounds table<string, string>? image paths by scene background that changes the screen pixels
---@field touchBackgrounds table<string, string>? touch-feedback image paths by scene background
---@field feedback table<string, table<string, FieldBattlePresentation.StagedImage>>? patches by control id, then state
---@field moveButtons FieldBattlePresentation.MoveButton[]? fight-menu buttons by slot
---@field targetButtons table<string, table<string, FieldBattlePresentation.TargetButtonPatch>>? target-button patches by group, then button or link id

---@class FieldBattlePresentation.MenuSection
---@field image string
---@field screens FieldBattlePresentation.MenuScreen[]

-- The staged manifest members this envelope reads, each one required by
-- BattlePresentationSchema.assertManifest.
---@class FieldBattlePresentation.StagedManifest
---@field catalogIdentity string selected-generation catalog identity shared by core and leaf records
---@field scenes { key: string }[]
---@field evolutionParticles? { seed: integer, emitters: table<string, unknown>[], textures: BattlePresentationCache.EncounterParticleTexture[] }
---@field evolutionGraphics? BattlePresentationCache.EvolutionGraphics
---@field pictures { shadow: FieldBattlePresentation.StagedImage }
---@field hud { player: FieldBattlePresentation.StagedImage, enemy: FieldBattlePresentation.StagedImage, doubles: table<"playerLeft"|"playerRight"|"enemyLeft"|"enemyRight", FieldBattlePresentation.StagedImage>, arrow: FieldBattlePresentation.StagedImage, cursor: FieldBattlePresentation.StagedImage, partyGauges: FieldBattlePresentation.StagedImage[] }
---@field trainerPictures { entries: table<string, table<string, unknown>> }
---@field battleBalls { entries: table<string, table<string, unknown>> }
---@field menus { command: FieldBattlePresentation.MenuSection, moves: FieldBattlePresentation.MenuSection, target: FieldBattlePresentation.MenuSection, twoOption: FieldBattlePresentation.MenuSection, lower: { pulseMask: string }, layouts: FieldBattlePresentation.MenuLayouts }
---@field bag { pages: { image: string, x: integer, y: integer, width: integer, height: integer }[], finger: { image: string, width: integer, height: integer }, cursor: table<string, { image: string, width: integer, height: integer }>, buttons: table<integer, { button: integer, frame: integer, bank: integer, image: string }> }
---@field messages { roles: table<string, { font: string }> }
---@field party FieldBattlePresentation.StagedPartySection
---@field audioRoles { wild: string, trainer: string, rival: string, select: string }
---@field safariProjectiles table<string, BattlePresentationCache.SafariProjectileRecord>

--- Bug-contest net/sport-ball sprite records (BattleInput_CreateBugContestGraphics):
-- the staged anchor, catalog indexes, single-frame raster, and cell offset.
---@class FieldBattlePresentation.BugContestLayoutSprite
---@field x integer
---@field y integer
---@field palette integer
---@field animation integer
---@field image string
---@field width integer
---@field height integer
---@field offset { x: integer, y: integer }

--- Staged menu layout records BattlePresentationSchema.assertManifest
-- guarantees: the Frontier and VS Recorder screen layouts plus the
-- bug-contest layout with its net/sport-ball sprites.
---@class FieldBattlePresentation.MenuLayouts
---@field frontier { image: string, character: string, palette: string, tilemap: string, touchPalette: string }
---@field vsRecorder { image: string, tilemap: string }
---@field bugContest { character: string, palette: string, cell: string, animation: string, sprites: table<string, FieldBattlePresentation.BugContestLayoutSprite> }

--- Retail battle-party wrapper art (battle_party_menu.c LoadPageTilemaps,
-- GetButtonTilemap, DrawExpBar): the staged page layer pairs, button
-- faces, and experience-bar tiles this module resolves.
---@class FieldBattlePresentation.StagedPartySection
---@field pages { key: string, layers: { image: string, x: integer, y: integer, width: integer, height: integer }[] }[]
---@field buttons { button: integer, frame: integer, variant: "self"|"partner", image: string }[]
---@field expTiles { level: integer, image: string }[]

-- The one staged/planning decision. BattlePresentationCache.load answers
-- either a verified manifest that passed
-- BattlePresentationSchema.assertManifest or the unverified planning
-- inventory, which carries only its scenes; a staged manifest is then
-- indexed directly as the schema guarantees.
---@param manifest table<string, unknown> loaded presentation manifest
---@return FieldBattlePresentation.StagedManifest? staged manifest, nil for the planning inventory
local function stagedManifest(manifest)
  if manifest.verified ~= true then
    return nil
  end
  return manifest --[[@as FieldBattlePresentation.StagedManifest]]
end

-- Battle visuals sample point-filtered and clamped, matching the direct
-- construction below, so pooled borrows draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Encounter particle textures whose compiled records repeat sample wrapped
-- on both axes. One physical borrow serves every viewport of its file, and
-- wrapping is harmless for its non-repeating viewports.
local REPEAT_SAMPLER = { wrapX = "repeat", wrapY = "repeat", minFilter = "nearest", magFilter = "nearest" }

-- Whether a stored warm sampler already satisfies a required one: samplers
-- compare by wrap state, so a repeating demand never shares a clamped
-- borrow under one logical key. An unknown stored sampler is the shared
-- clamped default.
---@param stored table<string, string>? sampler behind the live pin
---@param required table<string, string> sampler behind the current demand
---@return boolean matching
local function sameSampler(stored, required)
  if stored == nil then
    return required.wrapX == "clamp" and required.wrapY == "clamp"
  end
  return stored.wrapX == required.wrapX and stored.wrapY == required.wrapY
end

-- Fixed drawables every graphical launch reaches for, pinned at the
-- envelope lifetime: HUD composites, command surfaces, and the shadow
-- never vary by scene, so a repeat battle reuses the same borrow
-- instead of re-enrolling worker and GPU work.
local WARM_PINNED_KEYS = {
  ["hud:enemy"] = true,
  ["hud:player"] = true,
  ["menu:command"] = true,
  ["menu:moves"] = true,
  ["menu:target"] = true,
  ["shadow"] = true,
}

-- Parses the three fixed immutable staged documents once per envelope
-- lifetime: the core presentation manifest, portrait manifest, and audio
-- index never change under a live envelope. Missing documents stay uncached
-- and keep retrying instead of pinning an absence. The global core path
-- always answers the single verified core once the envelope verified it,
-- without another disk read or validation.
---@param envelope FieldBattlePresentation
---@param path string cache-relative Lua document path
---@return table<string, unknown>? parsed document, nil when the document is missing
---@return unknown? failure load failure behind a missing document, nil otherwise
local function stagedDoc(envelope, path)
  local memoized = path == BattlePresentationCache.manifestPath()
    or path == MonCache.portraitManifestPath()
    or path == AudioCache.indexPath()
  local cached = memoized and envelope._manifestDocs[path] or nil
  if cached ~= nil then
    return cached
  end
  if path == BattlePresentationCache.manifestPath() then
    local verified = stagedManifest(envelope._manifest)
    if verified ~= nil then
      envelope._manifestDocs[path] = envelope._manifest
      return envelope._manifest
    end
  end
  local doc, failure = envelope._cacheFs:loadLua(path)
  if type(doc) ~= "table" then
    return nil, failure
  end
  if memoized then
    envelope._manifestDocs[path] = doc
  end
  return doc
end

---@class FieldBattlePresentation.SceneCandidate
---@field sceneKey string validated scene key under staging
---@field record BattlePresentationCache.SceneRecord validated scene record the attempt read once and stages from
---@field introKey string drawable key behind the staged intro borrow
---@field playerKey string drawable key behind the staged player terrain borrow
---@field foeKey string drawable key behind the staged foe terrain borrow
---@field intro { image: string, width: integer, height: integer } staged intro layer behind the borrow
---@field sprites table<string, { image: string, width: integer, height: integer, origin: { x: integer, y: integer }, sourceIndices: BattlePresentationCache.SourceIndices }> staged terrain sprites behind the borrows
---@field characters string? staged BG3 character bytes, nil until its source request settles
---@field baseCharacters string? staged intro character bytes, nil until its source request settles
---@field map table<string, unknown> staged BG3 tilemap
---@field palette table<string, unknown> staged BG3 palette
---@field paletteSource table<string, unknown>? staged native palette source, nil until its staged load completes
---@field particles FieldBattlePresentation.ParticleEntry[] encounter particle texture entries in set, then texture order
---@field sourceMeta table<string, unknown> indexed staged source-map metadata behind the exact reader
---@field sourceIndices table<string, table<string, unknown>> terrain source descriptors by side
---@field sourceMapFor fun(descriptor: table<string, unknown>?): table<string, unknown> exact-demand source-map reader
---@field sourceRequests table<string, FieldBattlePresentation.SourceRequest> character source requests by logical role
---@field warmBefore table<string, boolean> warm pins predating the attempt behind rollback
---@field acquired table<string, boolean> drawable keys the attempt resolved, by key
---@field acquiredKeys string[] drawable keys the attempt resolved, in acquisition order

---@class FieldBattlePresentation.ParticleEntry
---@field key string drawable key of one encounter particle texture
---@field path string cache-relative staged texture image
---@field set integer 1-based encounter emitter set
---@field texture table<string, unknown> staged texture record
---@field sampler table<string, string> pool sampler behind the staged borrow

-- The encounter particle textures of one staged scene record in set, then
-- texture order. Their drawable keys belong to the scene group. Each entry
-- carries the pool sampler its compiled records need: any parent, child,
-- or texture-animation repeat over its file unions to a wrapping borrow,
-- so one physical handle stays valid for every viewport of the file.
-- Textures no record repeats keep the shared clamped sampler.
---@param sceneKey string validated scene key
---@param record table<string, unknown> validated scene record
---@return FieldBattlePresentation.ParticleEntry[]
local function particleEntries(sceneKey, record)
  local sets = record.encounterParticles --[[@as table<integer, table<string, unknown>>]]
  local repeats = {} ---@type table<integer, table<integer, { s: boolean, t: boolean }>>
  for setIndex, set in ipairs(sets) do
    local byTexture = {} ---@type table<integer, { s: boolean, t: boolean }>
    repeats[setIndex] = byTexture
    local textures = set.textures --[[@as table<integer, table<string, unknown>>]]
    local images = {} ---@type table<integer, string>
    for id, texture in pairs(textures) do
      if type(id) == "number" and type(texture) == "table" and type(texture.image) == "string" then
        images[id] = texture.image --[[@as string]]
      end
    end
    local function mark(textureId, repeatPowers)
      if type(textureId) ~= "number" then
        return
      end
      local repS = type(repeatPowers) == "table" and repeatPowers.s or 0
      local repT = type(repeatPowers) == "table" and repeatPowers.t or 0
      if repS == 0 and repT == 0 then
        return
      end
      local slot = byTexture[textureId]
      if slot == nil then
        slot = { s = false, t = false }
        byTexture[textureId] = slot
      end
      if repS ~= 0 then
        slot.s = true
      end
      if repT ~= 0 then
        slot.t = true
      end
    end
    local function markImage(image, repeatPowers)
      if type(image) ~= "string" then
        return
      end
      for id, path in pairs(images) do
        if path == image then
          mark(id, repeatPowers)
        end
      end
    end
    for _, emitter in
      ipairs(set.emitters --[[@as table<integer, table<string, unknown>>]])
    do
      mark(emitter.texture, emitter.texRepeat)
      markImage(emitter.textureImage, emitter.texRepeat)
      local child = emitter.child --[[@as table<string, unknown>?]]
      if type(child) == "table" then
        mark(child.texNo, child.texRepeat)
        markImage(child.textureImage, child.texRepeat)
      end
      local anim = emitter.textureAnim --[[@as table<string, unknown>?]]
      if type(anim) == "table" and type(anim.textures) == "table" then
        for _, textureId in
          ipairs(anim.textures --[[@as table<integer, integer>]])
        do
          mark(textureId, emitter.texRepeat)
        end
      end
    end
  end
  local entries = {}
  for setIndex, set in ipairs(sets) do
    for _, texture in
      ipairs(set.textures --[[@as table<integer, table<string, unknown>>]])
    do
      local slot = (repeats[setIndex] or {})[
        texture.id --[[@as integer]]
      ]
      -- Tiled viewports take their compiled header wrap per axis:
      -- mirrored-repeat quarter tiles mirror to the full viewport, while
      -- untiled textures keep the shared clamped sampler.
      local sampler = POOLED_SAMPLER
      if slot ~= nil and (slot.s or slot.t) then
        local staged = texture.sampler --[[@as table<string, unknown>?]]
        local function validWrap(value)
          return value == "clamp" or value == "repeat" or value == "mirroredrepeat"
        end
        if type(staged) == "table" and validWrap(staged.wrapX) and validWrap(staged.wrapY) then
          local wrapX = slot.s and staged.wrapX or "clamp"
          local wrapY = slot.t and staged.wrapY or "clamp"
          sampler = { wrapX = wrapX, wrapY = wrapY, minFilter = "nearest", magFilter = "nearest" }
        else
          sampler = REPEAT_SAMPLER
        end
      end
      entries[#entries + 1] = {
        key = "scene-particle:" .. sceneKey .. ":" .. setIndex .. ":" .. texture.id,
        path = texture.image,
        set = setIndex,
        texture = texture,
        sampler = sampler,
      }
    end
  end
  return entries
end

-- The exact drawable keys forming one predicted scene group, in stable
-- adoption order: the scene image first, then its intro, terrain, and
-- encounter particle art. These are the same keys the launch preparation
-- resolves, so a warmed group answers through the canonical drawable
-- without a second owner.
---@param envelope FieldBattlePresentation
---@param sceneKey string validated scene key behind the group
---@return string[] exact scene-group drawable keys in adoption order
local function warmSceneKeys(envelope, sceneKey)
  local keys = {
    "scene:" .. sceneKey,
    "scene-intro:" .. sceneKey,
    "scene-terrain:" .. sceneKey .. ":player",
    "scene-terrain:" .. sceneKey .. ":foe",
  }
  for _, entry in ipairs(envelope._warmParticles[sceneKey] or {}) do
    keys[#keys + 1] = entry.key
  end
  return keys
end

-- Names the scene behind one scene-group drawable key, or nil for fixed
-- and foreign keys. Only exact canonical shapes resolve, so a guessed
-- variant never retires or reuses another scene's pins.
---@param key string drawable key under inspection
---@return string? owning scene key, nil unless the key names one exactly
local function warmSceneOfKey(key)
  local text = tostring(key)
  local scene = text:match("^scene:(.+)$")
  if scene ~= nil and BattlePresentationCache.parseSceneKey(scene) ~= nil then
    return scene
  end
  scene = text:match("^scene%-intro:(.+)$")
  if scene ~= nil and BattlePresentationCache.parseSceneKey(scene) ~= nil then
    return scene
  end
  local playerScene = text:match("^scene%-terrain:(.+):player$")
  if playerScene ~= nil and BattlePresentationCache.parseSceneKey(playerScene) ~= nil then
    return playerScene
  end
  local foeScene = text:match("^scene%-terrain:(.+):foe$")
  if foeScene ~= nil and BattlePresentationCache.parseSceneKey(foeScene) ~= nil then
    return foeScene
  end
  local particleScene = text:match("^scene%-particle:(.+):%d+:%d+$")
  if particleScene ~= nil and BattlePresentationCache.parseSceneKey(particleScene) ~= nil then
    return particleScene
  end
  return nil
end

-- Records the particle texture keys a scene group must hold before it reads
-- complete. Registration precedes every pin of the group and drops the
-- registrations of other scenes that no longer hold any pin.
---@param envelope FieldBattlePresentation
---@param sceneKey string validated scene key
---@param record table<string, unknown> validated scene record
---@return FieldBattlePresentation.ParticleEntry[] entries
local function registerParticleEntries(envelope, sceneKey, record)
  local pinnedScenes = {} ---@type table<string, boolean>
  for key in pairs(envelope._warmPinned) do
    local pinnedScene = warmSceneOfKey(key)
    if pinnedScene ~= nil then
      pinnedScenes[pinnedScene] = true
    end
  end
  for registered in pairs(envelope._warmParticles) do
    if registered ~= sceneKey and pinnedScenes[registered] == nil then
      envelope._warmParticles[registered] = nil
    end
  end
  local entries = particleEntries(sceneKey, record)
  envelope._warmParticles[sceneKey] = entries
  return entries
end

-- Whether one scene group reads fully warm: every exact group key holds
-- its pin. Only a complete successor retires its predecessor, so a
-- pending replacement never deletes the last usable scene record.
---@param envelope FieldBattlePresentation
---@param sceneKey string predicted scene key under inspection
---@return boolean complete
local function warmGroupComplete(envelope, sceneKey)
  for _, groupKey in ipairs(warmSceneKeys(envelope, sceneKey)) do
    if envelope._warmPinned[groupKey] == nil then
      return false
    end
  end
  return true
end

-- Retires every other scene's group pins once the kept scene reads fully
-- warm: each superseded lease returns to the shared owner exactly once.
-- Fixed art stays scene-independent. Runs only from idle adoption, never
-- while a real launch owns the envelope.
---@param envelope FieldBattlePresentation
---@param keepScene string completed scene group surviving the retirement
local function retireWarmGroups(envelope, keepScene)
  local pool = envelope._pool
  for key, record in pairs(envelope._warmPinned) do
    local scene = warmSceneOfKey(key)
    if scene ~= nil and scene ~= keepScene then
      envelope._warmPinned[key] = nil
      if envelope._warmPaths ~= nil then
        envelope._warmPaths[key] = nil
      end
      if envelope._warmSamplers ~= nil then
        envelope._warmSamplers[key] = nil
      end
      if pool ~= nil and record ~= nil then
        pcall(pool.release, pool, record.lease)
      end
    end
  end
end

-- Pins one resolved pooled borrow at the envelope lifetime: fixed
-- drawables and one complete scene group survive launch disposal. A
-- newly pinned scene key never evicts its predecessor on its own: the
-- prior scene's group retires only once the successor group reads
-- fully warm, so a mid-replacement launch never strands a split group
-- of half-old, half-new scene art.
---@param envelope FieldBattlePresentation
---@param key string drawable key behind the installed borrow
local function pinWarm(envelope, key)
  if WARM_PINNED_KEYS[key] == true then
    envelope._warmPinned[key] = envelope._leases[key]
    return
  end
  local scene = warmSceneOfKey(key)
  if scene == nil then
    return
  end
  envelope._warmPinned[key] = envelope._leases[key]
  if warmGroupComplete(envelope, scene) then
    retireWarmGroups(envelope, scene)
  end
end

-- Enrolls one prefetch ticket per missing entry; adopted pins and live
-- tickets never re-enroll, and latched failures stay quiet until the
-- prediction changes. A pin behind a changed path releases once here
-- before its replacement enrolls. Enrolled paths mark the launch
-- enrollment ledger so the matching foreground demand takes over the
-- ticket instead of stacking a second enrollment behind it.
---@param envelope FieldBattlePresentation
---@param pool table<string, unknown> borrowed shared generated-image owner
---@param entries { key: string, path: string, sampler: table<string, string>? }[] key/path/sampler triples in adoption order
---@param ticketed table<string, boolean> keys already holding a live ticket
local function enrollWarmEntries(envelope, pool, entries, ticketed)
  for _, entry in ipairs(entries) do
    local sampler = entry.sampler or POOLED_SAMPLER
    local pinned = envelope._warmPinned[entry.key] ---@type FieldBattlePresentation.PooledHandle?
    if
      pinned ~= nil
      and (envelope._warmPaths[entry.key] ~= entry.path or not sameSampler(envelope._warmSamplers[entry.key], sampler))
    then
      envelope._warmPinned[entry.key] = nil
      envelope._warmPaths[entry.key] = nil
      envelope._warmSamplers[entry.key] = nil
      pcall(pool.release, pool, pinned.lease)
      pinned = nil
    end
    if pinned == nil and ticketed[entry.key] ~= true and envelope._warmFailed[entry.path] == nil then
      local token = pool:request(entry.path, sampler, "prefetch")
      envelope._warmTickets[#envelope._warmTickets + 1] =
        { key = entry.key, path = entry.path, sampler = sampler, token = token }
      ticketed[entry.key] = true
      envelope._enrolledUploads[entry.path] = true
    end
  end
end

---@param request FieldBattlePresentation.SourceRequest?
local function cancelBattleSource(request)
  if request == nil or request.token == nil then
    return
  end
  pcall(request.queue.cancel, request.queue, request.token)
  request.token = nil
  request.consumed = true
end

-- Cancels every outstanding speculative ticket exactly once and forgets
-- it: a late worker response for an abandoned ticket can never publish
-- into a newer prediction, and a cancelled token is never consumed.
-- Adopted pins and launch tickets are untouched.
---@param envelope FieldBattlePresentation
local function cancelWarmTickets(envelope)
  cancelBattleSource(envelope._warmBg3Request)
  envelope._warmBg3Request = nil
  envelope._warmBg3Metadata = nil
  local tickets = envelope._warmTickets
  envelope._warmTickets = {}
  if tickets == nil then
    return
  end
  local pool = envelope._pool
  if pool == nil then
    return
  end
  for _, ticket in ipairs(tickets) do
    pcall(pool.cancel, pool, ticket.token)
  end
end

-- Retires one speculative ticket interest through the shared owner:
-- failed and thrown polls never consume their token, and an acquire
-- failure may leave its token live or already retired, so the
-- best-effort cancellation runs before the owner forgets the token and
-- tolerates an already-consumed token as a safe no-op. A secondary
-- cancellation failure never masks the original diagnostic.
---@param envelope FieldBattlePresentation
---@param token integer pool ticket behind the terminal failure
local function cancelWarmTicketToken(envelope, token)
  local pool = envelope._pool
  if pool == nil or token == nil then
    return
  end
  pcall(pool.cancel, pool, token)
end

-- Releases the pins of every incomplete scene group when the prediction
-- changes: completeness snapshots before any removal, so deleting one
-- key never demotes a complete group. The one complete predecessor and
-- all scene-independent fixed pins stay resident; the successor group
-- completes later and retires its predecessor then. A launch alias left
-- in the launch ledger clears through the existing release behavior
-- while the pin still owns the borrow, then the pin returns once, so
-- one physical borrow never returns twice. Runs only while no launch
-- owns the envelope.
---@param envelope FieldBattlePresentation
local function retireIncompleteWarmGroups(envelope)
  if envelope._launchId ~= nil then
    return
  end
  local doomed = {} ---@type table<string, boolean>
  local seen = {} ---@type table<string, boolean>
  for key in pairs(envelope._warmPinned) do
    local scene = warmSceneOfKey(key)
    if scene ~= nil and seen[scene] == nil then
      seen[scene] = true
      if not warmGroupComplete(envelope, scene) then
        doomed[scene] = true
      end
    end
  end
  if next(doomed) == nil then
    return
  end
  local condemned = {} ---@type string[]
  for key in pairs(envelope._warmPinned) do
    local scene = warmSceneOfKey(key)
    if scene ~= nil and doomed[scene] == true then
      condemned[#condemned + 1] = key
    end
  end
  local pool = envelope._pool
  local services = envelope._services
  for _, key in ipairs(condemned) do
    local record = envelope._warmPinned[key]
    if record ~= nil then
      if envelope._leases[key] ~= nil and services ~= nil and type(services.release) == "function" then
        services.release(key)
      end
      if envelope._warmPinned[key] ~= nil then
        envelope._warmPinned[key] = nil
        if envelope._warmPaths ~= nil then
          envelope._warmPaths[key] = nil
        end
        if envelope._warmSamplers ~= nil then
          envelope._warmSamplers[key] = nil
        end
        if pool ~= nil then
          pcall(pool.release, pool, record.lease)
        end
      end
    end
  end
end

-- Remembers one live pool ticket behind its staged image path: the
-- effective sampler rides along so a later demand never consumes a
-- ticket behind a different sampler. Storing is idempotent for a
-- repeated poll of the same ticket.
---@param envelope FieldBattlePresentation
---@param path string cache-relative staged image path
---@param token integer live pool ticket behind the path
---@param sampler table<string, string>? effective pool sampler behind the ticket, clamped by default
local function stashPendingUpload(envelope, path, token, sampler)
  local wanted = sampler or POOLED_SAMPLER
  local entries = envelope._pendingUploads[path]
  if entries == nil then
    entries = {}
    envelope._pendingUploads[path] = entries
  end
  for _, entry in ipairs(entries) do
    if entry.token == token then
      return
    end
  end
  entries[#entries + 1] = { token = token, sampler = wanted }
end

-- Whether a live pool ticket behind the staged path already waits under
-- the effective sampler: preparation never stacks a second enrollment
-- behind the shared decode.
---@param envelope FieldBattlePresentation
---@param path string cache-relative staged image path
---@param sampler table<string, string>? effective pool sampler under comparison, clamped by default
---@return boolean waiting
local function uploadTicketPending(envelope, path, sampler)
  local wanted = sampler or POOLED_SAMPLER
  local entries = envelope._pendingUploads[path]
  if entries == nil then
    return false
  end
  for _, entry in ipairs(entries) do
    if sameSampler(entry.sampler, wanted) then
      return true
    end
  end
  return false
end

-- Enrolls one staged image decode on the shared owner without waiting:
-- preparation overlaps worker work for art the pending build will draw,
-- and the drawable takes over the ticket instead of enrolling again.
-- Each path enrolls once per launch; consumed or dropped tickets leave
-- through the drawable takeover or the launch teardown.
---@param envelope FieldBattlePresentation
---@param path string cache-relative staged image path
local function enrollUpload(envelope, path)
  local pool = envelope._pool
  if pool == nil then
    return
  end
  if envelope._enrolledUploads[path] == true or uploadTicketPending(envelope, path, POOLED_SAMPLER) then
    return
  end
  envelope._enrolledUploads[path] = true
  stashPendingUpload(envelope, path, pool:request(path, POOLED_SAMPLER, "demand"), POOLED_SAMPLER)
end

-- Takes over one pre-enrolled upload ticket for the staged path under
-- the effective sampler, if the pending build enrolled one: the drawable
-- awaits the shared decode instead of stacking a second enrollment
-- behind it. A ticket behind a different sampler stays untouched so a
-- repeating demand never shares a clamped handle.
---@param envelope FieldBattlePresentation
---@param path string cache-relative staged image path
---@param sampler table<string, string>? effective pool sampler behind the takeover, clamped by default
---@return integer? pre-enrolled pool ticket, nil when preparation enrolled nothing under the sampler
local function takePendingUpload(envelope, path, sampler)
  local wanted = sampler or POOLED_SAMPLER
  local entries = envelope._pendingUploads[path]
  if entries == nil then
    return nil
  end
  for index, entry in ipairs(entries) do
    if sameSampler(entry.sampler, wanted) then
      table.remove(entries, index)
      if #entries == 0 then
        envelope._pendingUploads[path] = nil
      end
      return entry.token
    end
  end
  return nil
end

---@param manifest table<string, unknown> staged or planning presentation manifest
---@param sceneKey string semantic scene key under admission
---@return boolean true when the manifest inventories the scene
local function inventoriesScene(manifest, sceneKey)
  for _, entry in
    ipairs(manifest.scenes --[[@as { key: string }[] ]])
  do
    if entry.key == sceneKey then
      return true
    end
  end
  return false
end

-- Maps demanded canonical portrait selectors to their staged atlas pages
-- and drives each page through the borrowed selected-game host: unknown
-- selectors fail terminally naming the selector, worker failures
-- propagate with page and cause, and still-building pages wait. A ready
-- worker answer is the page authority, never a staged recheck; without a
-- host only the exact needed page image is read, and an absent page
-- fails naming selector and page. Every needed page is enqueued before
-- waiting so independent pages build concurrently. The whole-family
-- index is never read: only the exact pages behind the disclosed
-- selectors are demanded, without the full mon summary.
---@param envelope FieldBattlePresentation
---@param selectors string[] exact canonical portrait selectors under demand
---@return boolean? ready true when every demanded page validates, false while building
---@return string? terminal failure naming selector, page, and cause
local function checkPortraitPages(envelope, selectors)
  if #selectors == 0 then
    return true
  end
  local cacheFs = envelope._cacheFs
  local portraits = stagedDoc(envelope, MonCache.portraitManifestPath())
  if type(portraits) ~= "table" or type(portraits.entries) ~= "table" then
    return nil, "battle demand needs its staged portrait manifest: " .. tostring(selectors[1])
  end
  local entries = portraits.entries --[[@as table<string, table<string, unknown>>]]
  local groups = {} ---@type table<integer, { pageId: integer, selectors: string[] }>
  local byPage = {} ---@type table<integer, integer>
  for _, selector in ipairs(selectors) do
    if type(selector) ~= "string" or selector == "" then
      return nil, "portrait selectors must be non-empty strings"
    end
    local entry = entries[selector]
    local pageId = type(entry) == "table" and entry.pageId or nil
    if type(pageId) ~= "number" or pageId % 1 ~= 0 or pageId < 0 then
      return nil, "battle demand names an unstaged portrait: " .. tostring(selector)
    end
    local numericPage = pageId --[[@as integer]]
    local at = byPage[numericPage]
    if at == nil then
      groups[#groups + 1] = { pageId = numericPage, selectors = { selector } }
      byPage[numericPage] = #groups
    else
      groups[at].selectors[#groups[at].selectors + 1] = selector
    end
  end
  table.sort(groups, function(a, b)
    return a.pageId < b.pageId
  end)
  local host = envelope._derivedAssets
  local requestPage = type(host) == "table" and host.requestMonPortraitPage or nil
  local graphics = envelope._graphics
  local waiting = false
  for _, group in ipairs(groups) do
    local names = table.concat(group.selectors, ", ")
    if type(requestPage) == "function" then
      local ready, failure = requestPage(group.pageId, "required")
      if failure ~= nil then
        return nil, "battle portrait page " .. tostring(group.pageId) .. " for " .. names .. ": " .. tostring(failure)
      end
      if ready ~= true then
        waiting = true
      end
    else
      -- Without a host nothing can build the page: only the exact
      -- needed page image is read, and an absent page fails instead of
      -- waiting on an idle pending screen.
      local pagePath = MonCache.pageImagePath("portraits", group.pageId)
      local pageBytes = cacheFs:read(pagePath)
      if type(pageBytes) ~= "string" or pageBytes == "" then
        local reason = "battle portrait page "
          .. tostring(group.pageId)
          .. " for "
          .. names
          .. " is not staged: "
          .. pagePath
        if graphics ~= nil then
          reason = reason .. ": portrait:" .. tostring(group.pageId)
        end
        return nil, reason
      end
    end
  end
  if waiting then
    return false
  end
  return true
end

-- Stages the exact semantic trainer pictures behind an opening demand
-- through independent selected-game leaf workers. Each ready selector
-- loads its standalone record once per launch and publishes only the
-- selected entry into the per-launch entries; the shared core is never
-- read for art and never mutated. A pending worker answer holds the
-- launch; a terminal worker, loader, or generation failure names the
-- exact selector.
---@param envelope FieldBattlePresentation
---@param selectors string[] semantic `front:<class>` / `back:<class>` selectors
---@return boolean? ready true when every picture is staged, false while building
---@return string? terminal failure naming the exact selector
local function checkTrainerPictures(envelope, selectors)
  if #selectors == 0 then
    return true
  end
  for _, selector in ipairs(selectors) do
    if type(selector) ~= "string" then
      return nil, "trainer picture selectors must name a front/back class"
    end
    local role, classKey = selector:match("^(front):([A-Z][A-Z0-9_]*)$")
    if role == nil then
      role, classKey = selector:match("^(back):([A-Z][A-Z0-9_]*)$")
    end
    if role == nil or classKey == nil then
      return nil, "trainer picture selectors must name a front/back class: " .. tostring(selector)
    end
  end
  local host = envelope._derivedAssets
  local requestPicture = type(host) == "table" and host.requestBattleTrainerPicture or nil
  if type(requestPicture) ~= "function" then
    return nil, "battle demand needs its selected trainer picture host: " .. tostring(selectors[1])
  end
  local leaves = envelope._launchLeafRecords.trainerPictures
  local waiting = false
  local cacheFs = envelope._cacheFs
  for _, selector in ipairs(selectors) do
    if leaves[selector] == nil then
      local ok, ready, failure = pcall(requestPicture, selector, "required")
      if not ok then
        return nil, "trainer picture " .. selector .. ": " .. tostring(ready)
      end
      if failure ~= nil then
        return nil, "trainer picture " .. selector .. ": " .. tostring(failure)
      end
      if ready ~= true then
        waiting = true
      else
        -- The trusted load stages the readable selected entry once per
        -- launch: no catalog recheck, so a modded readable payload
        -- renders while a missing record still fails naming its selector.
        local record, loadErr = BattlePresentationCache.loadTrainerPicture(cacheFs, selector)
        if record == nil then
          return nil, "trainer picture " .. selector .. ": " .. tostring(loadErr)
        end
        leaves[selector] = record.entry
      end
    end
  end
  if waiting then
    return false
  end
  -- Staged leaf art decodes while portraits and audio still pend: the
  -- drawable takes over each ticket instead of waiting behind the
  -- remaining build.
  for _, selector in ipairs(selectors) do
    local entry = assert(leaves[selector], "staged trainer leaves publish their selected entry")
    local animation = type(entry) == "table" and entry.animation or nil
    local sequences = type(animation) == "table" and animation.sequences or nil
    if type(sequences) == "table" then
      for _, sequence in ipairs(sequences) do
        for _, frame in ipairs(sequence.frames) do
          enrollUpload(envelope, frame.image)
        end
      end
    elseif type(entry) == "table" and type(entry.image) == "string" then
      enrollUpload(envelope, entry.image)
    end
  end
  return true
end

-- Every staged image of one ball entry: its throw and opening animation
-- cells, then the textures of its seal and burst particle sets.
---@param entry table<string, unknown> staged ball entry with validated frames
---@return string[] paths cache-relative image paths
local function ballImagePaths(entry)
  local paths = {}
  local function addCells(cells)
    for _, frame in
      ipairs(cells --[[@as table<string, unknown>[] ]])
    do
      paths[#paths + 1] = frame.image --[[@as string]]
    end
  end
  addCells(entry.frames)
  addCells(assert(entry.opening, "a staged ball carries its opening animation").frames)
  local particles = entry.particles --[[@as { seal: table<string, unknown>?, burst: table<string, unknown>?, genericBurst: table<string, unknown>? }?]]
  if particles ~= nil then
    for _, set in ipairs({ particles.seal, particles.burst, particles.genericBurst }) do
      if type(set) == "table" then
        for _, texture in
          ipairs(set.textures --[[@as table<string, unknown>[] ]])
        do
          paths[#paths + 1] = texture.image --[[@as string]]
        end
      end
    end
  end
  return paths
end

-- Stages the exact semantic balls behind an opening demand through
-- independent selected-game leaf workers: one dot-call request per
-- selector, one standalone load per launch, and only the selected entry
-- published into the per-launch entries. The old array host call and
-- the shared ball inventory are gone.
---@param envelope FieldBattlePresentation
---@param selectors string[] semantic `ball:<key>` selectors
---@return boolean? ready true when every ball frame is staged, false while building
---@return string? terminal failure naming the exact selector
local function checkBattleBalls(envelope, selectors)
  if #selectors == 0 then
    return true
  end
  for _, selector in ipairs(selectors) do
    if type(selector) ~= "string" or selector:match("^ball:[A-Z][A-Z0-9_]*$") == nil then
      return nil, "battle ball selectors must name semantic balls: " .. tostring(selector)
    end
  end
  local host = envelope._derivedAssets
  local requestBall = type(host) == "table" and host.requestBattleBall or nil
  if type(requestBall) ~= "function" then
    return nil, "battle demand needs its selected ball host: " .. tostring(selectors[1])
  end
  local leaves = envelope._launchLeafRecords.battleBalls
  local waiting = false
  local cacheFs = envelope._cacheFs
  for _, selector in ipairs(selectors) do
    if leaves[selector] == nil then
      local ok, ready, failure = pcall(requestBall, selector, "required")
      if not ok then
        return nil, "battle ball " .. selector .. ": " .. tostring(ready)
      end
      if failure ~= nil then
        return nil, "battle ball " .. selector .. ": " .. tostring(failure)
      end
      if ready ~= true then
        waiting = true
      else
        -- The trusted load stages the readable selected entry once per
        -- launch: no catalog recheck, so a modded readable payload
        -- renders while a missing record still fails naming its selector.
        local record, loadErr = BattlePresentationCache.loadBall(cacheFs, selector)
        if record == nil then
          return nil, "battle ball " .. selector .. ": " .. tostring(loadErr)
        end
        leaves[selector] = record.entry
      end
    end
  end
  if waiting then
    return false
  end
  -- Staged ball frames decode while the rest of the build still pends,
  -- like trainer art above.
  for _, selector in ipairs(selectors) do
    local entry = assert(leaves[selector], "staged ball leaves publish their selected entry")
    for _, path in ipairs(ballImagePaths(entry)) do
      enrollUpload(envelope, path)
    end
  end
  return true
end

---@param opts FieldBattlePresentation.Options
---@return FieldBattlePresentation
function FieldBattlePresentation.new(opts)
  assert(type(opts) == "table", "the presented battle envelope requires options")
  assert(opts.cacheFs ~= nil, "the presented battle envelope requires its cache")
  assert(type(opts.windows) == "table", "the presented battle envelope borrows its window services")
  assert(type(opts.text) == "table", "the presented battle envelope borrows its text services")
  assert(type(opts.measureDisplay) == "function", "the presented battle envelope needs its display facts")
  if opts.graphics ~= nil then
    assert(type(opts.graphics) == "table", "the graphics namespace arrives as a record")
  end
  if opts.derivedAssets ~= nil then
    assert(type(opts.derivedAssets) == "table", "the scene demand host arrives as a record")
  end
  if opts.pokedex ~= nil then
    local pokedex = opts.pokedex
    -- A callable resolves the lazily owned pokedex leaf only when a battle
    -- actually launches, so an idle envelope never materializes it at
    -- field entry. A table keeps the direct-borrow shape for tests.
    assert(
      type(pokedex) == "function" or (type(pokedex) == "table" and type(pokedex.acquire) == "function"),
      "the registration card borrows its presentation owner or a callable resolving it"
    )
  end
  if opts.summary ~= nil then
    assert(type(opts.summary) == "table", "battle evolution borrows the composed Summary application")
  end
  if opts.captureAnimationRng ~= nil then
    assert(type(opts.captureAnimationRng) == "function", "the visual launch seed arrives as a detached capture closure")
  end
  if opts.splRandomState ~= nil then
    assert(type(opts.splRandomState) == "table", "the presented battle envelope borrows the boot stream record")
  end
  if opts.hapticFeedback ~= nil then
    assert(
      type(opts.hapticFeedback) == "function",
      "the presented battle envelope takes its host haptic effect as an optional callable"
    )
  end
  if opts.contestChildFactory ~= nil then
    assert(
      type(opts.contestChildFactory) == "function",
      "the presented battle envelope takes its contest comparison factory as an optional callable"
    )
  end
  local envelope = setmetatable({
    _cacheFs = opts.cacheFs,
    _text = opts.text,
    _windows = opts.windows,
    _screenAudio = opts.audio or nullAudio(),
    _pokedex = opts.pokedex,
    _measureDisplay = opts.measureDisplay,
    _derivedAssets = opts.derivedAssets,
    _graphics = opts.graphics,
    _itemCatalog = opts.itemCatalog,
    _monCatalog = opts.monCatalog,
    _bagCursor = opts.bagCursor,
    _monIconProvider = opts.monIconProvider,
    _battleMenus = opts.battleMenus,
    _summary = opts.summary,
    _overrides = opts.overrides or {},
    _manifest = loadManifest(opts.cacheFs),
    _launchId = nil,
    _descriptor = nil,
    _battleSpeed = 1,
    _pendingFailed = false,
    _pendingBuild = false,
    _perfWaitScene = nil,
    _portDisposed = false,
    _recoveryPointerId = nil,
    _screen = nil,
    _port = nil,
    _innerPort = nil,
    _lastStatus = nil,
    _cover = 0,
    _coverWhite = false,
    _accumulator = 0,
    _revealingBattle = false,
    _entrySourceVisible = false,
    _musicStarted = false,
    _musicNote = nil,
    _musicBankIds = nil,
    _cryBankIds = nil,
    _effectBankIds = {},
    _musicRole = nil,
    _resultMusicPlayed = false,
    _captureAnimationRng = opts.captureAnimationRng,
    _splRandomState = opts.splRandomState,
    _hapticFeedback = opts.hapticFeedback,
    _animationRngState = nil,
    _fieldRenderer = opts.fieldRenderer,
    _fieldCamera = opts.fieldCamera,
    _captureFieldLayers = opts.captureFieldLayers,
    _transition = nil,
    _transitionContext = nil,
    _transitionCapture = nil,
    _transitionFailed = false,
    _disposed = false,
    _images = {},
    _imageFailures = {},
    _pendingSceneImage = nil,
    _pendingUploads = {},
    _enrolledUploads = {},
    _warmPinned = {},
    _warmPaths = {},
    _warmSamplers = {},
    _warmTickets = {},
    _warmPlan = nil,
    _warmPlanFailure = nil,
    _manifestDocs = {},
    _launchManifest = nil,
    _launchLeafRecords = { trainerPictures = {}, battleBalls = {}, evolution = nil },
    _pool = opts.imagePool,
    _contestChildFactory = opts.contestChildFactory,
    _contestChild = nil,
    _leases = {},
    _portraitSources = {},
    _warmParticles = {},
    _namingProvider = opts.namingProvider,
  }, FieldBattlePresentation)
  -- Pool interface validation stays at composition: graphical resolution
  -- requires the pool at first use (acquirePooled asserts it), so pending
  -- and headless flows compose without one while no private GPU image
  -- can be constructed beside the pool on any drawn path.
  if envelope._pool ~= nil then
    assert(type(envelope._pool.request) == "function", "the shared image owner carries pooled requests")
    assert(type(envelope._pool.poll) == "function", "the shared image owner carries pooled readiness")
    assert(type(envelope._pool.acquire) == "function", "the shared image owner carries pooled borrows")
    assert(type(envelope._pool.release) == "function", "the shared image owner carries pooled returns")
  end
  envelope._services = envelope:_preparationServices()
  return envelope
end

-- Borrows one staged page through the shared owner under a drawable key:
-- the same bounded stall and keyed terminal failure as a whole-image
-- borrow, answering the raw lease so cell drawables can pair the pooled
-- page with their renderer-owned quad.
---@param envelope FieldBattlePresentation
---@param key string drawable key behind diagnostics
---@param path string cache-relative staged page path behind diagnostics
---@param token integer? already-enrolled pool ticket to await instead of requesting again
---@param sampler table<string, string>? pool sampler behind a fresh request, clamped by default
---@return table<string, unknown>? resolved page lease, nil while pending or on terminal failure
---@return string? terminal failure naming the key and path, nil while pending or on success
local function borrowPage(envelope, key, path, token, sampler)
  local pool = assert(envelope._pool, "pooled battle uploads borrow the shared image owner")
  local wanted = sampler or POOLED_SAMPLER
  if token == nil then
    token = pool:request(path, wanted, "demand")
  end
  -- One cooperative poll per drive: a ready ticket is taken exactly
  -- once, a failed ticket is relinquished through the pool contract,
  -- and a pending ticket is retained under its effective sampler so the
  -- next drive resumes without blocking or re-enrolling.
  local status, failure = pool:poll(token)
  if status == "ready" then
    local ok, leaseOrCause = pcall(function()
      return pool:acquire(token)
    end)
    if ok then
      return leaseOrCause
    end
    return nil,
      "battle image " .. tostring(key) .. " upload failed: " .. tostring(path) .. ": " .. tostring(leaseOrCause)
  end
  if status == "failed" then
    pcall(pool.cancel, pool, token)
    return nil, "battle image " .. tostring(key) .. " upload failed: " .. tostring(path) .. ": " .. tostring(failure)
  end
  assert(status == "pending", "battle preparation reports pending or ready")
  stashPendingUpload(envelope, path, token, wanted)
  return nil, nil
end

-- Borrows one staged whole battle visual through the shared owner,
-- installing the resolved image as the drawable behind the key. A
-- pre-enrolled ticket (scene image enrolled at admission) rides instead
-- of a fresh request so the worker decodes concurrently with the
-- pending build.
---@param envelope FieldBattlePresentation
---@param key string drawable key behind diagnostics
---@param path string cache-relative staged image path behind diagnostics
---@param token integer? already-enrolled pool ticket to await instead of requesting again
---@param sampler table<string, string>? pool sampler behind a fresh request, clamped by default
---@return table<string, unknown>? resolved drawable lease, nil while pending or on terminal failure
---@return string? terminal failure naming the key and path, nil while pending or on success
local function acquirePooled(envelope, key, path, token, sampler)
  -- A matching warm pin answers with no new borrow: the envelope owns
  -- the borrow across launches, and the scene staging closure calls
  -- here directly instead of through the drawable fast path. An
  -- orphaned launch ticket behind the hit is cancelled instead of
  -- retained unclaimed. A pin behind a changed path or sampler is stale:
  -- it returns once so a repeating demand never shares a clamped handle.
  local wanted = sampler or POOLED_SAMPLER
  local pinned = envelope._warmPinned[key]
  if pinned ~= nil and envelope._warmPaths ~= nil and envelope._warmPaths[key] == path then
    if sameSampler(envelope._warmSamplers[key], wanted) then
      if token ~= nil then
        local pool = envelope._pool
        if pool ~= nil then
          pcall(pool.cancel, pool, token)
        end
      end
      return pinned.handle
    end
    envelope._warmPinned[key] = nil
    envelope._warmPaths[key] = nil
    envelope._warmSamplers[key] = nil
    local stalePool = envelope._pool
    if stalePool ~= nil then
      pcall(stalePool.release, stalePool, pinned.lease)
    end
    if envelope._leases[key] ~= nil and envelope._leases[key].handle == pinned.handle then
      envelope._leases[key] = nil
    end
  end
  -- A pre-enrolled ticket under the same sampler rides instead of a
  -- fresh request so the drawable awaits the shared decode instead of
  -- stacking a second enrollment behind it.
  if token == nil then
    token = takePendingUpload(envelope, path, wanted)
  end
  local lease, failure = borrowPage(envelope, key, path, token, wanted)
  if lease == nil then
    return nil, failure
  end
  assert(lease.image, "shared borrows carry their resolved image")
  envelope._leases[key] = { lease = lease, handle = lease }
  pinWarm(envelope, key)
  if envelope._warmPinned[key] ~= nil then
    envelope._warmPaths = envelope._warmPaths or {}
    envelope._warmPaths[key] = path
    envelope._warmSamplers = envelope._warmSamplers or {}
    envelope._warmSamplers[key] = wanted
  end
  return lease
end

-- Uploads one staged image file through the host graphics namespace:
-- decode the staged bytes, then build and configure the owned image.
-- Success answers the owned handle. Staged bytes that fail decoding or
-- GPU upload answer a terminal keyed failure so the caller fails closed
-- instead of holding forever on a deterministic corrupt image.
---@param graphics table<string, unknown> host graphics namespace enabling GPU upload
---@param key string drawable key behind diagnostics
---@param path string cache-relative staged image path behind diagnostics
---@param bytes string staged image bytes
---@return table<string, unknown>? owned image handle, nil on terminal failure
---@return string? terminal failure naming the key and path, nil on success
local function uploadStaged(graphics, key, path, bytes)
  local ok, imageOrErr = pcall(function()
    local uploaded = ImageDerivative.imageFromBytes(bytes, path, graphics)
    assert(uploaded ~= nil, "the graphics driver handed out no image")
    uploaded:setFilter("nearest", "nearest")
    return uploaded
  end)
  if ok and imageOrErr ~= nil then
    return imageOrErr
  end
  local cause = ok and "empty image handle" or tostring(imageOrErr)
  return nil, "battle image " .. tostring(key) .. " upload failed: " .. tostring(path) .. ": " .. cause
end

-- Resolves one staged image through the shared pool or a direct upload.
-- Pool misses and upload failures latch their reason and answer nil plus
-- the reason; a pending pool borrow answers nil alone so the caller polls
-- again instead of failing closed, while a missing direct read is a
-- legitimate wait and answers nil alone. Answers the image on success.
-- A staged sampler rides the borrow (particle textures tile by their
-- retail wrap); without one the shared clamped borrow serves.
local function resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, path, stagedToken, sampler)
  if envelope._pool ~= nil then
    local image, failure = acquirePooled(envelope, key, path, stagedToken, sampler)
    if image == nil then
      if failure == nil then
        return nil
      end
      assert(type(failure) == "string", "staged upload failures carry their reason")
      failures[key] = failure --[[@as string]]
      return nil, failure
    end
    return image
  end
  local bytes = cacheFs:read(path)
  if type(bytes) ~= "string" then
    return nil
  end
  local image, failure = uploadStaged(graphics, key, path, bytes)
  if image == nil then
    assert(type(failure) == "string", "staged upload failures carry their reason")
    failures[key] = failure --[[@as string]]
    return nil, failure
  end
  if
    type(sampler) == "table"
    and (sampler.wrapX == "clamp" or sampler.wrapX == "repeat" or sampler.wrapX == "mirroredrepeat")
    and (sampler.wrapY == "clamp" or sampler.wrapY == "repeat" or sampler.wrapY == "mirroredrepeat")
    and type(image.setWrap) == "function"
  then
    image:setWrap(sampler.wrapX, sampler.wrapY)
  end
  images[key] = image
  return image
end

-- Resolves one catalog-selected image, tolerating legitimate waits.
-- Missing reads and pending pool borrows answer nil with no latched
-- failure; only a reported failure latches. Answers the image on success.
local function resolveCatalogImage(envelope, graphics, images, failures, cacheFs, key, path, sampler)
  local image = nil
  local failure = nil
  if envelope._pool ~= nil then
    image, failure = acquirePooled(envelope, key, path, nil, sampler)
  else
    local bytes = cacheFs:read(path)
    if type(bytes) == "string" then
      image, failure = uploadStaged(graphics, key, path, bytes)
    end
  end
  if image == nil then
    if failure ~= nil then
      failures[key] = failure
    end
    return nil, failure
  end
  images[key] = image
  return image
end

---@param payload unknown staged effect texture payload under validation
---@return boolean exact true when the payload carries positive integral dimensions and exactly width*height*4 bytes
local function exactEffectTexture(payload)
  if type(payload) ~= "table" then
    return false
  end
  local width, height, rgba = payload.width, payload.height, payload.rgba8888
  return type(width) == "number"
    and width % 1 == 0
    and width >= 1
    and type(height) == "number"
    and height % 1 == 0
    and height >= 1
    and type(rgba) == "string"
    and #rgba == width * height * 4
end

-- Uploads one exact staged effect texture through the host graphics
-- namespace: the normalized straight-RGBA bytes are already the final
-- raster, so the packed bytes construct the image data natively, then one
-- nearest-filtered image uploads with its staged wrap. A driver or
-- configuration failure answers a terminal failure naming the effect,
-- resource, and payload path, and a created image that failed configuration
-- is released here, never published.
---@param graphics table<string, unknown> host graphics namespace performing the upload
---@param effectKey string selected semantic effect key behind diagnostics
---@param resourceKey string semantic texture resource key behind diagnostics
---@param path string cache-relative staged payload path behind diagnostics
---@param payload table<string, unknown> exact staged texture payload under upload
---@return table<string, unknown>? owned image handle, nil on terminal failure
---@return string? terminal failure naming effect, resource, and path, nil on success
local function uploadEffectTexture(graphics, effectKey, resourceKey, path, payload)
  assert(exactEffectTexture(payload), "effect uploads take an exact staged texture")
  -- Particle quads tile their texture by repeat powers (texRepeat), so the
  -- handle must wrap instead of clamping: with clamp sampling a 2x2 repeat
  -- shows only its top-left tile while the remaining viewport clamps to the
  -- transparent edge. The staged sampler names the hardware wrap per axis:
  -- a mirrored-repeat quarter-wave must mirror to reconstruct the full wave,
  -- not repeat its top-left quadrant four times. Payloads without a sampler
  -- keep the repeat borrow; the particle system corrects handles from its
  -- compiled sampler afterwards.
  local sampler = payload.sampler
  local wrapX, wrapY = "repeat", "repeat"
  if
    type(sampler) == "table"
    and (sampler.wrapX == "clamp" or sampler.wrapX == "repeat" or sampler.wrapX == "mirroredrepeat")
    and (sampler.wrapY == "clamp" or sampler.wrapY == "repeat" or sampler.wrapY == "mirroredrepeat")
  then
    wrapX, wrapY = sampler.wrapX, sampler.wrapY
  end
  local uploaded = nil
  local ok, failure = pcall(function()
    local pixels = love.image.newImageData(payload.width, payload.height, "rgba8", payload.rgba8888)
    uploaded = graphics.newImage(pixels)
    assert(uploaded ~= nil, "the graphics driver handed out no image")
    uploaded:setFilter("nearest", "nearest")
    uploaded:setWrap(wrapX, wrapY)
  end)
  if ok then
    return uploaded
  end
  if uploaded ~= nil and type(uploaded.release) == "function" then
    uploaded:release()
  end
  return nil,
    "battle effect image " .. tostring(resourceKey) .. " failed for effect " .. tostring(effectKey) .. ": " .. tostring(
      path
    ) .. ": " .. tostring(failure)
end

-- Loads one portrait's exact CPU source beside its raster, cached per
-- selector so preparation reads each sidecar once and host drawing never
-- touches the disk. A missing or malformed sidecar fails the portrait
-- with the selector and sidecar path instead of staging guessed pixels.
---@param envelope FieldBattlePresentation envelope carrying the versioned derived cache
---@param selector string canonical staged portrait selector
---@return table<string, unknown>? immutable CPU source record
---@return string? terminal failure naming the selector and sidecar path
local function portraitCpuSource(envelope, selector)
  local cached = envelope._portraitSources
  if cached == nil then
    cached = {}
    envelope._portraitSources = cached
  end
  if cached[selector] ~= nil then
    return cached[selector]
  end
  local portraits = stagedDoc(envelope, MonCache.portraitManifestPath())
  if type(portraits) ~= "table" then
    return nil, "battle image mon:" .. tostring(selector) .. " source read failed: portrait manifest is missing"
  end
  local source, cause = MonCache.loadPortraitSource(envelope._cacheFs, portraits, selector)
  if source == nil then
    return nil, "battle image mon:" .. tostring(selector) .. " source read failed: " .. tostring(cause)
  end
  cached[selector] = source
  return source
end

-- Uploads one staged portrait cell for a canonical portrait selector:
-- decode the owning atlas page, crop exactly the staged cell, then
-- build and configure the owned image. Success answers the owned
-- handle; a page the worker has not attested yet answers a legitimate
-- pending wait without touching the image driver; staged bytes that
-- fail decoding or GPU upload answer a terminal failure naming the
-- canonical selector and its page path.
---@param graphics table<string, unknown>? host graphics namespace captured by the preparation services
---@param envelope FieldBattlePresentation envelope carrying the versioned derived cache
---@param selector string canonical staged portrait selector
---@return table<string, unknown>? owned image handle, nil while pending or on terminal failure
---@return string? terminal failure naming the selector and page path, nil while pending or on success
local function uploadPortraitCell(graphics, envelope, selector)
  -- Graphics nil-checks live inside the upload pcall below: a headless
  -- envelope reports the same staged terminal failure instead of
  -- escaping as a host error, matching the pool-less production path.
  -- The namespace arrives from the services closure (construction-time),
  -- never the live envelope field the audio suite nils to force headless.
  local cacheFs = envelope._cacheFs
  local pagePath = nil
  local entry = nil
  do
    -- The staged manifest names the owning page; the shared pool ticket
    -- below is the readiness gate, so a worker-ready page decodes
    -- without a second staged audit. Structural manifest problems and
    -- missing bytes still fail below.
    local portraits = stagedDoc(envelope, MonCache.portraitManifestPath())
    if type(portraits) == "table" and type(portraits.entries) == "table" then
      local entries = portraits.entries --[[@as table<string, table<string, unknown>>]]
      entry = entries[selector]
    end
  end
  local page, frames
  local ok, handleOrErr = pcall(function()
    assert(graphics ~= nil, "portrait upload stages through its host graphics namespace")
    assert(type(graphics.newImage) == "function", "portrait upload needs host image construction")
    assert(type(entry) == "table", "the staged manifest plans no such portrait: " .. tostring(selector))
    assert(type(entry.pageId) == "number", "the staged portrait names its page: " .. tostring(selector))
    assert(type(entry.frames) == "table" and #entry.frames == 2, "the staged battle portrait names both Pokepic frames")
    local path = MonCache.pageImagePath("portraits", entry.pageId)
    pagePath = path
    local bytes = cacheFs:read(path)
    assert(type(bytes) == "string", "the staged portrait page is not staged: " .. tostring(path))
    page = ImageDerivative.imageDataFromBytes(bytes, path)
    frames = {}
    for index, frame in ipairs(entry.frames) do
      local cropped = love.image.newImageData(frame.width, frame.height)
      local pasted, pasteError = pcall(cropped.paste, cropped, page, 0, 0, frame.x, frame.y, frame.width, frame.height)
      if not pasted then
        cropped:release()
        error(pasteError, 0)
      end
      local uploaded
      local cropOk, cropResult = pcall(graphics.newImage, cropped)
      cropped:release()
      if not cropOk then
        error(cropResult, 0)
      end
      uploaded = cropResult
      assert(uploaded ~= nil, "the graphics driver handed out no portrait frame image")
      uploaded:setFilter("nearest", "nearest")
      frames[index] = uploaded
    end
    return { frames = frames }
  end)
  if page then
    page:release()
  end
  if not ok then
    for _, uploaded in ipairs(frames or {}) do
      uploaded:release()
    end
  end
  if ok and handleOrErr ~= nil then
    local source, sourceCause = portraitCpuSource(envelope, selector)
    if source == nil then
      for _, uploaded in ipairs(handleOrErr.frames) do
        uploaded:release()
      end
      return nil, tostring(sourceCause)
    end
    handleOrErr.source = source
    return handleOrErr
  end
  local cause = ok and "empty portrait handle" or tostring(handleOrErr)
  local label = "mon:" .. tostring(selector)
  if pagePath ~= nil then
    label = label .. " " .. tostring(pagePath)
  end
  return nil, "battle image " .. label .. " upload failed: " .. cause
end

-- Borrows one staged portrait cell through the shared image owner:
-- the whole atlas page decodes on the worker and uploads once while
-- every battler on the page resolves its own frame cell pairing the
-- page lease with its frame quad. Quads need host quad construction;
-- callers pair at most one cell per staged frame. An unstaged page
-- waits without touching the pool; a failed decode or upload latches
-- the keyed terminal failure instead of hanging the cue.
---@param envelope FieldBattlePresentation envelope carrying the versioned derived cache
---@param graphics table<string, unknown> host graphics namespace captured by the preparation services
---@param key string drawable key behind diagnostics
---@param selector string canonical staged portrait selector
---@return table<string, unknown>? portrait cell handle, nil while pending or on terminal failure
---@return string? terminal failure naming the selector and page path, nil while pending or on success
local function borrowPortraitCell(envelope, graphics, key, selector)
  local pool = assert(envelope._pool, "pooled battler portraits borrow the shared image owner")
  assert(type(graphics.newQuad) == "function", "pooled battler portraits need host quad construction")
  local entry = nil
  local pagePath = nil
  local pageId = nil
  do
    -- The staged manifest names the owning page; the shared pool ticket
    -- below is the readiness gate, so a worker-ready page borrows
    -- without a second staged audit. Structural manifest problems still
    -- fail below.
    local portraits = stagedDoc(envelope, MonCache.portraitManifestPath())
    if type(portraits) == "table" and type(portraits.entries) == "table" then
      entry = portraits.entries[selector]
    end
    pageId = type(entry) == "table" and entry.pageId or nil
    if type(pageId) == "number" and pageId % 1 == 0 and pageId >= 0 then
      pagePath = MonCache.pageImagePath("portraits", pageId --[[@as integer]])
    end
  end
  assert(type(entry) == "table", "the staged manifest plans no such portrait: " .. tostring(selector))
  assert(type(entry.frames) == "table" and #entry.frames == 2, "the staged battle portrait names both Pokepic frames")
  assert(type(pagePath) == "string", "the staged portrait names its page: " .. tostring(selector))
  -- A pre-enrolled ticket under the shared clamp sampler rides when
  -- preparation staged one; a second battler on the same page enrolls
  -- its own borrow instead of starving behind the consumed ticket,
  -- exactly like whole-image borrows fall back to a fresh request.
  local token = takePendingUpload(envelope, pagePath, POOLED_SAMPLER)
  if token == nil then
    token = pool:request(pagePath, POOLED_SAMPLER, "demand")
  end
  local status, cause = pool:poll(token)
  if status == "failed" then
    return nil,
      "battle image mon:" .. tostring(selector) .. " " .. tostring(pagePath) .. " upload failed: " .. tostring(cause)
  end
  if status ~= "ready" then
    assert(status == "pending", "portrait preparation reports pending or ready")
    stashPendingUpload(envelope, pagePath, token, POOLED_SAMPLER)
    return nil, nil
  end
  local ok, leaseOrCause = pcall(pool.acquire, pool, token)
  if not ok then
    return nil,
      "battle image mon:" .. tostring(selector) .. " " .. tostring(pagePath) .. " upload failed: " .. tostring(
        leaseOrCause
      )
  end
  local lease = leaseOrCause
  assert(lease.image, "shared borrows carry their resolved image")
  local pageWidth, pageHeight = lease.width, lease.height
  assert(
    type(pageWidth) == "number" and type(pageHeight) == "number",
    "shared portrait pages carry their staged dimensions"
  )
  local frames = {}
  for index, frame in ipairs(entry.frames) do
    assert(type(frame.x) == "number" and type(frame.y) == "number", "the staged battle portrait frames its origin")
    assert(
      type(frame.width) == "number" and type(frame.height) == "number",
      "the staged battle portrait frames its size"
    )
    frames[index] = {
      image = lease.image,
      lease = lease,
      quad = graphics.newQuad(frame.x, frame.y, frame.width, frame.height, pageWidth, pageHeight),
      width = frame.width,
      height = frame.height,
      frameX = frame.x,
      frameY = frame.y,
      frameW = frame.width,
      frameH = frame.height,
    }
  end
  -- Battler portraits stay launch-owned: pages vary per battle while
  -- the shared owner keeps idle pages resident under its own budget,
  -- so no envelope pin grows without bound here. The handle keeps the
  -- exact CPU source beside its frames for native copy operations.
  local source, sourceCause = portraitCpuSource(envelope, selector)
  if source == nil then
    pool:release(lease)
    return nil,
      "battle image mon:" .. tostring(selector) .. " " .. tostring(pagePath) .. " upload failed: " .. tostring(
        sourceCause
      )
  end
  envelope._leases[key] = { lease = lease, handle = { frames = frames, source = source } }
  return envelope._leases[key].handle
end

-- Menu layout names inside drawable keys, by manifest menu section.
local MENU_LAYOUTS = { command = "command", moves = "moves", target = "target", twoOption = "two-option" }
local MENU_SECTIONS = {} ---@type table<string, string> manifest menu section by drawable-key layout
for section, layout in pairs(MENU_LAYOUTS) do
  MENU_SECTIONS[layout] = section
end

-- Whole staged images behind fixed drawable keys, as member paths into
-- the verified manifest. Doubled health boxes resolve through the staged
-- doubled family by slot: each row owns its dedicated strip, never a
-- shared single-battle strip.
---@type table<string, (string|integer)[]>
local FIXED_ART = {
  ["shadow"] = { "pictures", "shadow", "image" },
  ["hud:enemy"] = { "hud", "enemy", "image" },
  ["hud:player"] = { "hud", "player", "image" },
  ["hud:safari"] = { "hud", "safari", "image" },
  ["hud:player-left"] = { "hud", "doubles", "playerLeft", "image" },
  ["hud:player-right"] = { "hud", "doubles", "playerRight", "image" },
  ["hud:enemy-left"] = { "hud", "doubles", "enemyLeft", "image" },
  ["hud:enemy-right"] = { "hud", "doubles", "enemyRight", "image" },
  ["arrow"] = { "hud", "arrow", "image" },
  ["cursor"] = { "hud", "cursor", "image" },
  ["gauges:enemy"] = { "hud", "partyGauges", 1, "image" },
  ["gauges:player"] = { "hud", "partyGauges", 2, "image" },
  ["menu:command"] = { "menus", "command", "image" },
  ["menu:moves"] = { "menus", "moves", "image" },
  ["menu:target"] = { "menus", "target", "image" },
  ["menu:pulse-mask"] = { "menus", "lower", "pulseMask" },
}

---@param manifest FieldBattlePresentation.StagedManifest
---@param members (string|integer)[] schema-required member path ending at a staged image path
---@return string cache-relative staged image path
local function fixedArt(manifest, members)
  local value = manifest --[[@as table]]
  for _, member in ipairs(members) do
    value = value[member]
  end
  return value --[[@as string]]
end

---@param manifest FieldBattlePresentation.StagedManifest
---@param layout string menu layout named by a drawable key
---@return FieldBattlePresentation.MenuSection? staged menu section, nil for an unknown layout
local function menuSection(manifest, layout)
  local section = MENU_SECTIONS[layout]
  if section == nil then
    return nil
  end
  return manifest.menus[section] --[[@as FieldBattlePresentation.MenuSection]]
end

-- Screen keys name the active scene background after the screen index;
-- screens drawing the background-dependent lower palette stage one image
-- per background that changes their pixels, and touch feedback prefers its
-- own variant. Any other screen falls back to its base image.
---@param screen FieldBattlePresentation.MenuScreen
---@param suffix string drawable-key text after the screen index
---@return string? cache-relative staged image path, nil for a malformed suffix
local function screenArt(screen, suffix)
  if suffix == "" then
    return screen.image
  end
  local background = suffix:match("^@([%w_]+):touch$")
  if background ~= nil and screen.touchBackgrounds ~= nil and screen.touchBackgrounds[background] ~= nil then
    return screen.touchBackgrounds[background]
  end
  background = background or suffix:match("^@([%w_]+)$")
  if background == nil then
    return nil
  end
  return screen.backgrounds ~= nil and screen.backgrounds[background] or screen.image
end

-- Resolves one menu or HUD drawable key to its staged image path through
-- the verified manifest. Per-control artwork has no staged counterpart
-- and resolves to nothing so those controls draw labels only.
---@param manifest FieldBattlePresentation.StagedManifest
---@param key string drawable key under resolution
---@return string? cache-relative staged image path, nil without a staged counterpart
---@return table<string, string>? staged sampler for evolution particle textures, nil for every other key
local function stagedArtPath(manifest, key)
  local evolutionCursorRole, evolutionCursorFrame = key:match("^battle:evolution%-cursor:([%a]+):(%d+)$")
  if evolutionCursorRole == "idle" or evolutionCursorRole == "select" then
    local graphics = manifest.evolutionGraphics
    local cursor = type(graphics) == "table" and graphics.cursor or nil
    local animations = type(cursor) == "table" and cursor.animations or nil
    local animation = type(animations) == "table" and animations[evolutionCursorRole] or nil
    local sourceFrame = tonumber(evolutionCursorFrame)
    for _, frame in ipairs(type(animation) == "table" and animation.frames or {}) do
      if frame.sourceFrame == sourceFrame then
        return frame.image
      end
    end
    return nil
  end
  local evolutionLayer = key:match("^battle:evolution:([%a]+)$")
  if evolutionLayer == "main" or evolutionLayer == "sub" or evolutionLayer == "menu" then
    local graphics = manifest.evolutionGraphics
    local image = type(graphics) == "table" and graphics[evolutionLayer] or nil
    return type(image) == "table" and image.image or nil
  end
  local evolutionTextureId = key:match("^battle:evolution%-particle:(%d+)$")
  if evolutionTextureId ~= nil then
    local particles = manifest.evolutionParticles
    local textures = type(particles) == "table" and particles.textures or nil
    for _, texture in ipairs(type(textures) == "table" and textures or {}) do
      if texture.id == tonumber(evolutionTextureId) then
        return texture.image, texture.sampler
      end
    end
    return nil
  end
  local fixed = FIXED_ART[key]
  if fixed ~= nil then
    return fixedArt(manifest, fixed)
  end
  -- Fight-menu move buttons: one render per slot and move type and state,
  -- plus the blank button of an empty slot.
  local slot, variant = key:match("^menu:moves:move%-button:(%d+):(.+)$")
  if slot ~= nil then
    local buttons = manifest.menus.moves.screens[1].moveButtons
    local button = buttons ~= nil and buttons[tonumber(slot) + 1] or nil
    if button == nil then
      return nil
    end
    if variant == "empty" then
      return button.empty
    end
    local typeKey, state = variant:match("^([a-z]+):([a-z]+)$")
    local states = typeKey ~= nil and button.types[typeKey] or nil
    return states ~= nil and states[state] or nil
  end
  -- Target-menu patches: a button's blank art, a hit button's frame, and
  -- the link tiles between hit buttons.
  local targetKind, targetId = key:match("^menu:target:(%a+):(.+)$")
  if targetKind == "empty" or targetKind == "frames" or targetKind == "links" then
    for _, screen in ipairs(manifest.menus.target.screens) do
      local patches = screen.targetButtons ~= nil and screen.targetButtons[targetKind] or nil
      if patches ~= nil and patches[targetId] ~= nil then
        return patches[targetId].image
      end
    end
    return nil
  end
  local layout, screenIndex, suffix = key:match("^menu:([%a%-]+):screen:(%d+)(.*)$")
  if layout ~= nil then
    local section = menuSection(manifest, layout)
    local screen = section ~= nil and section.screens[tonumber(screenIndex)] or nil
    return screen ~= nil and screenArt(screen, suffix) or nil
  end
  -- Retail battle-bag pages (battle_bag_menu.c SetPageBgOffset): the bare
  -- page index rides its staged slice; suffixed background variants do
  -- not exist for the bag palette, so they resolve to nothing.
  local bagScreenIndex = key:match("^bag:screen:(%d+)$")
  if bagScreenIndex ~= nil then
    local pages = manifest.bag ~= nil and manifest.bag.pages or nil
    local page = type(pages) == "table" and pages[tonumber(bagScreenIndex)] or nil
    return type(page) == "table" and page.image or nil
  end
  local feedbackLayout, controlId, state = key:match("^menu:([%a%-]+):feedback:(.+):(%a+)$")
  if feedbackLayout ~= nil then
    local section = menuSection(manifest, feedbackLayout)
    local feedback = section ~= nil and section.screens[1].feedback or nil
    local patches = feedback ~= nil and feedback[controlId] or nil
    local patch = patches ~= nil and patches[state] or nil
    return patch ~= nil and patch.image or nil
  end
  return nil
end

-- Resolves one evolution drawable key to its staged image through the
-- per-launch evolution leaf only: the shared core carries no evolution
-- art, so an unstaged leaf resolves to nothing and its cue holds
-- instead of drawing a guessed variant.
---@param envelope FieldBattlePresentation
---@param key string drawable key under resolution
---@return string? cache-relative staged image path, nil without a staged evolution leaf
---@return table<string, string>? staged sampler for evolution particle textures, nil for every other key
local function launchEvolutionArtPath(envelope, key)
  local leaf = envelope._launchLeafRecords.evolution
  if type(leaf) ~= "table" then
    return nil
  end
  local graphics = leaf.graphics
  local particles = leaf.particles
  local evolutionCursorRole, evolutionCursorFrame = key:match("^battle:evolution%-cursor:([%a]+):(%d+)$")
  if evolutionCursorRole == "idle" or evolutionCursorRole == "select" then
    local cursor = type(graphics) == "table" and graphics.cursor or nil
    local animations = type(cursor) == "table" and cursor.animations or nil
    local animation = type(animations) == "table" and animations[evolutionCursorRole] or nil
    local sourceFrame = tonumber(evolutionCursorFrame)
    for _, frame in ipairs(type(animation) == "table" and animation.frames or {}) do
      if frame.sourceFrame == sourceFrame then
        return frame.image
      end
    end
    return nil
  end
  local evolutionLayer = key:match("^battle:evolution:([%a]+)$")
  if evolutionLayer == "main" or evolutionLayer == "sub" or evolutionLayer == "menu" then
    local image = type(graphics) == "table" and graphics[evolutionLayer] or nil
    return type(image) == "table" and image.image or nil
  end
  local evolutionTextureId = key:match("^battle:evolution%-particle:(%d+)$")
  if evolutionTextureId ~= nil then
    local textures = type(particles) == "table" and particles.textures or nil
    for _, texture in ipairs(type(textures) == "table" and textures or {}) do
      if texture.id == tonumber(evolutionTextureId) then
        return texture.image, texture.sampler
      end
    end
    return nil
  end
  return nil
end

-- Resolves one battler-side drawable key to its canonical staged
-- Resolves one battler drawable key to its exact canonical staged
-- portrait selector. Anything else resolves to nothing so cues hold
-- instead of drawing a guessed variant.
---@param key string battler drawable key under resolution
---@return string? canonical staged portrait selector, nil unless the key names one exactly
local function exactPortraitSelector(key)
  -- Battler drawables name their exact canonical selector after the
  -- "mon:" prefix. Anything else resolves to nothing so cues hold
  -- instead of drawing a guessed variant.
  local selector = tostring(key):match("^mon:(.+)$")
  if type(selector) ~= "string" or selector == "" then
    return nil
  end
  if selector == "player:back" or selector == "enemy:front" then
    return nil
  end
  return selector
end

-- Fixed drawables every graphical launch reaches for.
local REQUIRED_FIXED_ART = {
  "menu:command",
  "menu:moves",
  "menu:target",
  "hud:enemy",
  "hud:player",
  "cursor",
  "menu:pulse-mask",
  "hud:player-left",
  "hud:player-right",
  "hud:enemy-left",
  "hud:enemy-right",
}

-- Resolves the distinct audio bank ids one launch must stage before it
-- may voice: every numeric music bank plus every cry species bank behind
-- the demanded portrait pages (form-accurate) and cry roles (form 0
-- fallback for cries without a page). Unknown species stay for the voice
-- to report with its species context, and a missing catalog skips cry
-- resolution the same way the voice would fail it later.
---@param envelope FieldBattlePresentation
---@param demand table<string, unknown> exact launch demand under preparation
---@return integer[] distinct bank ids in stable ascending order
local function demandedAudioBanks(envelope, demand)
  local seen = {} ---@type table<integer, boolean>
  local banks = {} ---@type integer[]
  local function note(bankId)
    if type(bankId) ~= "number" or bankId % 1 ~= 0 or bankId < 0 then
      return
    end
    if not seen[bankId] then
      seen[bankId] = true
      banks[#banks + 1] = bankId
    end
  end
  local audio = demand.audio
  if type(audio) == "table" and type(audio.banks) == "table" then
    for _, bankId in ipairs(audio.banks) do
      note(bankId)
    end
  end
  local catalog = envelope._monCatalog
  if type(catalog) ~= "table" or type(catalog.species) ~= "function" then
    table.sort(banks)
    return banks
  end
  local coveredSpecies = {} ---@type table<string, boolean>
  if type(demand.pages) == "table" then
    for _, selector in ipairs(demand.pages) do
      if type(selector) == "string" then
        local speciesKey, formText = tostring(selector):match("^([^/]+)/f(%d+)")
        if type(speciesKey) == "string" and speciesKey ~= "" and formText ~= nil then
          local form = tonumber(formText)
          if form ~= nil and form % 1 == 0 then
            local ok, facts = pcall(catalog.species, catalog, speciesKey)
            if
              ok
              and type(facts) == "table"
              and type(facts.nativeId) == "number"
              and facts.nativeId % 1 == 0
              and facts.nativeId >= 0
            then
              coveredSpecies[speciesKey] = true
              note(CryPlayer.bankFor(facts.nativeId, form --[[@as integer]]))
            end
          end
        end
      end
    end
  end
  if type(audio) == "table" and type(audio.cries) == "table" then
    for _, cry in ipairs(audio.cries) do
      if type(cry) == "string" then
        local speciesKey = cry:match("^cry:(.+)$")
        if type(speciesKey) == "string" and speciesKey ~= "" and coveredSpecies[speciesKey] ~= true then
          local ok, facts = pcall(catalog.species, catalog, speciesKey)
          if
            ok
            and type(facts) == "table"
            and type(facts.nativeId) == "number"
            and facts.nativeId % 1 == 0
            and facts.nativeId >= 0
          then
            coveredSpecies[speciesKey] = true
            note(CryPlayer.bankFor(facts.nativeId, 0))
          end
        end
      end
    end
  end
  table.sort(banks)
  return banks
end

-- Waits for every demanded music and cry bank through the selected-game
-- host at required urgency, so the launch never voices a bank whose file
-- is not yet generated. Without a host nothing can build the bank: a
-- graphical launch accepts only an already-staged bank file, mirroring
-- the portrait and trainer-picture gates.
---@param envelope FieldBattlePresentation
---@param demand table<string, unknown> exact launch demand under preparation
---@return boolean? ready true when every bank is staged, false while building
---@return string? terminal failure naming the exact bank
local function checkAudioBanks(envelope, demand)
  local needed = demandedAudioBanks(envelope, demand)
  if #needed == 0 then
    return true
  end
  local host = envelope._derivedAssets
  local requestBank = type(host) == "table" and host.requestAudioBank or nil
  local waiting = false
  for _, bankId in ipairs(needed) do
    if type(requestBank) == "function" then
      local ok, ready, failure = pcall(requestBank, bankId, "required")
      if not ok then
        return nil, "battle audio bank " .. tostring(bankId) .. " is not staged: " .. tostring(ready)
      end
      if failure ~= nil then
        return nil, "battle audio bank " .. tostring(bankId) .. " is not staged: " .. tostring(failure)
      end
      if ready ~= true then
        waiting = true
      end
    else
      local ok, bank = pcall(envelope._cacheFs.loadLua, envelope._cacheFs, AudioCache.bankPath(bankId))
      if not ok or type(bank) ~= "table" then
        return nil, "battle audio bank " .. tostring(bankId) .. " is not staged: no audio bank host to schedule it"
      end
    end
  end
  if waiting then
    return false
  end
  return true
end

-- Resolves one portrait selector to its staged atlas page without
-- manifest-schema validation, mirroring the party near warmup: an
-- unstaged or malformed manifest simply pre-seeds nothing and the
-- required preparation path reports with its context later.
---@param envelope FieldBattlePresentation envelope memoizing the staged portrait manifest
---@param selector string canonical portrait selector under resolution
---@return integer? staged atlas page id, nil when unresolvable
local function preseedPortraitPage(envelope, selector)
  local ok, manifest = pcall(stagedDoc, envelope, MonCache.portraitManifestPath())
  if not ok or type(manifest) ~= "table" or type(manifest.entries) ~= "table" then
    return nil
  end
  local entry = manifest.entries[selector]
  local pageId = type(entry) == "table" and entry.pageId or nil
  if type(pageId) ~= "number" or pageId % 1 ~= 0 or pageId < 0 then
    return nil
  end
  return pageId --[[@as integer]]
end

-- The single verified global core for this field envelope's selected
-- version/epoch. The planning inventory at construction upgrades to the
-- verified record exactly once, the first time the selected global
-- worker reports ready; repeat callers share the identical stored table
-- and a verified core never refreshes. A ready-but-unreadable record is
-- an attributable terminal failure, never a fresh planning loop.
---@return table<string, unknown>? verified core, nil while pending or on terminal failure
---@return string? terminal failure, nil while pending or ready
function FieldBattlePresentation:_verifiedManifest()
  local verified = stagedManifest(self._manifest)
  if verified ~= nil then
    self._manifestDocs[BattlePresentationCache.manifestPath()] = self._manifest
    return self._manifest
  end
  local host = self._derivedAssets
  local requestPresentation = type(host) == "table" and host.requestBattlePresentation or nil
  if type(requestPresentation) ~= "function" then
    return nil
  end
  local ok, ready, failure = pcall(requestPresentation, "required")
  if not ok then
    return nil, "battle presentation core failed: " .. tostring(ready)
  end
  if failure ~= nil then
    return nil, "battle presentation core failed: " .. tostring(failure)
  end
  if ready ~= true then
    return nil
  end
  local loaded = BattlePresentationCache.load(self._cacheFs)
  if stagedManifest(loaded) == nil then
    return nil, "the staged battle presentation is unavailable"
  end
  self._manifest = loaded
  self._manifestDocs[BattlePresentationCache.manifestPath()] = loaded
  return loaded
end

-- One shallow per-launch battle view over the verified core: shared
-- core sections borrow by reference without copying nested tables while
-- the per-launch trainer, ball, and (once staged) evolution entries
-- attach to the launch-owned maps. The core is never mutated; the
-- entry maps stay stable by identity for the launch lifetime.
---@return table<string, unknown> per-launch battle view for the admitted launch
function FieldBattlePresentation:_newLaunchManifest()
  local core = assert(stagedManifest(self._manifest), "a launched battle owns its verified core")
  local view = {}
  for key, value in pairs(core) do
    view[key] = value --[[@as unknown]]
  end
  view.trainerPictures = { entries = self._launchLeafRecords.trainerPictures }
  view.battleBalls = { entries = self._launchLeafRecords.battleBalls }
  return view
end

-- Indexes one source-index descriptor's staged paths without reading any
-- bytes: plain descriptors stage under their own path while physical
-- variants stage under each variant sidecar, pairing the variant palette
-- base with the shared palette words. Malformed descriptors index
-- nothing; the reader reports the requested path at first use.
---@param index table<string, { plane: string, width: integer, height: integer, paletteSource: table<string, unknown>? }> staged path to its source metadata
---@param descriptor table<string, unknown>? staged source-index metadata
---@param paletteSource table<string, unknown>? source palette words behind MAIN_OBJ art
local function indexSourceDescriptor(index, descriptor, paletteSource)
  if type(descriptor) ~= "table" then
    return
  end
  local plane = descriptor.plane
  local width = descriptor.width
  local height = descriptor.height
  if type(plane) ~= "string" or type(width) ~= "number" or type(height) ~= "number" then
    return
  end
  local function note(path, source)
    if type(path) == "string" and path ~= "" then
      index[path] = { plane = plane, width = width, height = height, paletteSource = source }
    end
  end
  if type(descriptor.path) == "string" then
    note(descriptor.path, paletteSource)
  end
  if type(descriptor.variants) == "table" then
    for _, variant in pairs(descriptor.variants) do
      if type(variant) == "table" then
        local source = paletteSource
        if
          type(variant.firstSlot) == "number"
          and type(paletteSource) == "table"
          and type(paletteSource.words) == "table"
        then
          source = { firstSlot = variant.firstSlot, words = paletteSource.words }
        end
        note(variant.path, source)
      end
    end
  end
end

-- Indexes every menu, HUD, and fixed-art source-index path of the
-- verified core without reading any bytes: geometry and palette words
-- come from the staged descriptors alone.
---@param index table<string, { plane: string, width: integer, height: integer, paletteSource: table<string, unknown>? }> staged path to its source metadata
---@param manifest table<string, unknown> verified battle core carrying staged descriptors
local function indexManifestSourceMaps(index, manifest)
  if type(manifest) ~= "table" then
    return
  end
  local menus = manifest.menus
  if type(menus) == "table" then
    for _, section in pairs(menus) do
      if type(section) == "table" and type(section.screens) == "table" then
        for _, screen in ipairs(section.screens) do
          if type(screen) == "table" then
            indexSourceDescriptor(index, screen.sourceIndices)
            if type(screen.feedback) == "table" then
              for _, states in pairs(screen.feedback) do
                for _, patch in pairs(states) do
                  if type(patch) == "table" then
                    indexSourceDescriptor(index, patch.sourceIndices)
                  end
                end
              end
            end
            if type(screen.targetButtons) == "table" then
              for _, patches in pairs(screen.targetButtons) do
                for _, patch in pairs(patches) do
                  indexSourceDescriptor(index, patch.sourceIndices)
                end
              end
            end
            if type(screen.moveButtons) == "table" then
              for _, button in ipairs(screen.moveButtons) do
                if type(button) == "table" and type(button.sourceIndices) == "table" then
                  local indices = button.sourceIndices
                  indexSourceDescriptor(index, indices.empty)
                  if type(indices.types) == "table" then
                    for _, states in pairs(indices.types) do
                      for _, source in pairs(states) do
                        indexSourceDescriptor(index, source)
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  local hud = manifest.hud
  if type(hud) == "table" then
    local function indexHudSprite(sprite)
      if type(sprite) == "table" then
        indexSourceDescriptor(index, sprite.sourceIndices, sprite.paletteSource)
      end
    end
    indexHudSprite(hud.player)
    indexHudSprite(hud.safari)
    indexHudSprite(hud.enemy)
    if type(hud.doubles) == "table" then
      for _, sprite in pairs(hud.doubles) do
        indexHudSprite(sprite)
      end
    end
    indexHudSprite(hud.cursor)
    indexHudSprite(hud.arrow)
    if type(hud.partyGauges) == "table" then
      for _, gauge in ipairs(hud.partyGauges) do
        indexHudSprite(gauge)
      end
    end
  end
end

-- Indexes the staged trainer and ball leaf frames behind one launch
-- without reading any bytes, so a visible palette request can resolve
-- the selected physical variant sidecar on its first use.
---@param index table<string, { plane: string, width: integer, height: integer, paletteSource: table<string, unknown>? }> staged path to its source metadata
---@param leaves { trainerPictures: table<string, table<string, unknown>>, battleBalls: table<string, table<string, unknown>> } per-launch staged leaf entries
local function indexLeafSourceMaps(index, leaves)
  if type(leaves) ~= "table" then
    return
  end
  if type(leaves.trainerPictures) == "table" then
    for _, entry in pairs(leaves.trainerPictures) do
      if type(entry) == "table" and type(entry.animation) == "table" then
        local animation = entry.animation
        local function indexFrame(frame)
          if type(frame) == "table" then
            indexSourceDescriptor(index, frame.sourceIndices, entry.paletteSource)
          end
        end
        if type(animation.frames) == "table" then
          for _, frame in ipairs(animation.frames) do
            indexFrame(frame)
          end
        end
        if type(animation.sequences) == "table" then
          for _, sequence in ipairs(animation.sequences) do
            if type(sequence) == "table" and type(sequence.frames) == "table" then
              for _, frame in ipairs(sequence.frames) do
                indexFrame(frame)
              end
            end
          end
        end
      end
    end
  end
  if type(leaves.battleBalls) == "table" then
    for _, entry in pairs(leaves.battleBalls) do
      if type(entry) == "table" and type(entry.frames) == "table" then
        for _, frame in ipairs(entry.frames) do
          if type(frame) == "table" then
            indexSourceDescriptor(index, frame.sourceIndices, entry.paletteSource)
          end
        end
      end
    end
  end
end

---@class FieldBattlePresentation.SourceRequest
---@field path string logical generated path
---@field queue table<string, unknown>? existing source-stage queue for compressed/package members
---@field token integer? pending source token
---@field consumed boolean? terminal source request whose bytes or failure were observed
---@field data string? logical bytes for an immediately borrowed STORE/physical member

-- Resolve one graphical source without inflating a compressed base member on
-- the gameplay thread. Physical fixture readers keep their explicit synchronous
-- path; STORE members borrow their body; package and DEFLATE members use the
-- existing queue owned by the envelope's image pool.
---@param envelope FieldBattlePresentation
---@param path string
---@param priority "demand"|"prefetch"
---@return FieldBattlePresentation.SourceRequest
local function requestBattleSource(envelope, path, priority)
  local reference = envelope._cacheFs:resolveAsset(path)
  if reference == nil then
    return { path = path, data = envelope._cacheFs:read(path) }
  end
  if type(reference.body) == "userdata" and reference.method == 0 then
    return { path = path, data = reference.body:getString() }
  end
  local pool = assert(envelope._pool, "compressed battle sources require the shared image pool")
  assert(type(pool.preparation) == "function", "the shared image pool must expose its existing preparation queue")
  local queue = assert(pool:preparation().queue, "the shared image pool has no preparation queue")
  return { path = path, queue = queue, token = queue:request("source", path, priority or "demand") }
end

---@param request FieldBattlePresentation.SourceRequest
---@return boolean? ready, nil while pending
---@return string? data logical bytes on readiness
---@return string? failure attributable source failure
local function pollBattleSource(request)
  if request.consumed or request.token == nil then
    return true, request.data, nil
  end
  local queue = assert(request.queue, "a pending battle source has no queue")
  local token = request.token
  local ok, status, cause = pcall(queue.poll, queue, token)
  if not ok then
    pcall(queue.cancel, queue, token)
    request.token = nil
    request.consumed = true
    return nil, nil, "battle source poll failed for " .. request.path .. ": " .. tostring(status)
  end
  if status == "pending" then
    return false, nil, nil
  end
  request.token = nil
  request.consumed = true
  if status == "failed" then
    return nil, nil, "battle source read failed for " .. request.path .. ": " .. tostring(cause)
  end
  local taken, lease = pcall(queue.takeSource, queue, token)
  if not taken or type(lease) ~= "table" or type(lease.value) ~= "userdata" then
    pcall(queue.cancel, queue, token)
    return nil, nil, "battle source take failed for " .. request.path .. ": " .. tostring(lease)
  end
  local converted, bytes = pcall(lease.value.getString, lease.value)
  lease:release()
  if not converted or type(bytes) ~= "string" then
    return nil, nil, "battle source bytes are unreadable for " .. request.path .. ": " .. tostring(bytes)
  end
  request.data = bytes
  return true, bytes, nil
end

-- The cache-backed preparation services behind one envelope: prepare
-- validates the exact launch demand against the staged or planning
-- manifest and the portrait manifest, then stages only the demanded
-- scene, portrait, leaf, icon, and audio-bank resources; drawable
-- resolves staged handles through the owned image cache without ever
-- inventing a second uploader; release forgets owned handles exactly
-- once. Source-index bytes are never read here: the scene layer answers
-- them through its exact-demand reader on first visible use. Missing
-- staged scene pixels stay pending as data descriptors in headless
-- composition and fail closed only where pixels are actually required.
---@return table<string, unknown> preparation services carrying prepare/drawable/release
function FieldBattlePresentation:_preparationServices()
  local envelope = self
  local cacheFs = assert(self._cacheFs, "preparation requires the envelope cache")
  local graphics = self._graphics
  local images = self._images --[[@as table<string, unknown>]]
  local moveIconManifest = nil
  local stagedSceneKey = nil
  local stagedSceneParticleKeys = {} ---@type string[]
  local stagedSceneLayer = nil
  local stagedSourceMeta = nil
  local backgroundPixels = nil
  local backgroundImage = nil
  -- The panel-slide stripe's own upload slot: the transition painter and
  -- the battlefield painter run in the same composition with independently
  -- repainting planes, so the stripe raster must never replace the BG3
  -- image the battlefield painter already captured.
  local stripePixels = nil
  local stripeImage = nil
  local fadedIntroSource = nil
  local fadedIntroPalette = nil
  local fadedIntroImage = nil
  local paletteStages = {} ---@type table<string, { source: table<string, unknown>, palette: string, handle: table<string, unknown> }>
  -- The battle-local indexed sampler owner behind the faded intro and
  -- palette image services: stable source indices stay shared across
  -- generations while each displayed palette uploads its own tiny
  -- image. Created on first use and released at envelope disposal; no
  -- cache outlives the live handles.
  local function indexedPaletteOwner()
    local owner = envelope._paletteOwner
    if owner == nil then
      owner = BattleEncounterPaletteImage.new({ graphics = graphics })
      envelope._paletteOwner = owner
    end
    return owner
  end
  -- One live entry per effect resource key while any semantic lease borrows
  -- it: the validated staged identity, its normalized payload, the optional
  -- uploaded handle (projected into `images` for drawable lookup), and the
  -- exact outstanding lease identities. The entry leaves at its last return;
  -- no idle effect resource is retained.
  local liveEffects = {} ---@type table<string, FieldBattlePresentation.LiveEffectResource>
  local services = { headless = graphics == nil }
  -- One private pending scene candidate per selected scene: preparation
  -- retains its partially acquired handles, parsed metadata, and
  -- acquisition provenance across pending polls and publishes the scene
  -- layer only once every required piece is complete. A superseding
  -- scene or a terminal failure releases exactly the attempt-owned refs;
  -- pre-existing warm ownership survives either.
  local pendingCandidate = nil ---@type FieldBattlePresentation.SceneCandidate?
  -- Returns every handle and pin the candidate installed itself to the
  -- shared owner, preserving pre-existing warm ownership. Pins the
  -- attempt only reused stay warm.
  ---@param candidate FieldBattlePresentation.SceneCandidate abandoned scene candidate under rollback
  local function rollbackCandidate(candidate)
    for _, key in ipairs(candidate.acquiredKeys) do
      services.release(key)
      local attemptPin = envelope._warmPinned[key]
      if attemptPin ~= nil and candidate.warmBefore[key] == nil then
        envelope._warmPinned[key] = nil
        if envelope._warmPaths ~= nil then
          envelope._warmPaths[key] = nil
        end
        if envelope._warmSamplers ~= nil then
          envelope._warmSamplers[key] = nil
        end
        local attemptPool = envelope._pool
        if attemptPool ~= nil then
          pcall(attemptPool.release, attemptPool, attemptPin.lease)
        end
      end
    end
  end
  -- Cancels the candidate's still-queued tickets under their exact
  -- path and sampler identity: taken-over tickets already left the
  -- ledger, so only attempt-owned waits are retired.
  ---@param candidate FieldBattlePresentation.SceneCandidate candidate whose queued tickets retire
  local function dropCandidateTickets(candidate)
    local pool = envelope._pool
    if pool == nil then
      return
    end
    local function drop(path, sampler)
      local entries = envelope._pendingUploads[path]
      if entries == nil then
        return
      end
      local wanted = sampler or POOLED_SAMPLER
      for index = #entries, 1, -1 do
        if sameSampler(entries[index].sampler, wanted) then
          local entry = table.remove(entries, index)
          pcall(pool.cancel, pool, entry.token)
        end
      end
      if #entries == 0 then
        envelope._pendingUploads[path] = nil
      end
    end
    drop(candidate.intro.image, nil)
    drop(candidate.sprites.player.image, nil)
    drop(candidate.sprites.foe.image, nil)
    for _, entry in ipairs(candidate.particles) do
      drop(entry.path, entry.sampler)
    end
    for _, request in pairs(candidate.sourceRequests) do
      cancelBattleSource(request)
    end
  end
  -- Ends the pending candidate's attempt: only its attempt-owned refs and
  -- queued tickets return, pre-existing warm ownership stays. The launch
  -- teardown and a superseding scene share this one boundary, so a later
  -- launch of the same scene starts a fresh attempt.
  function services.abandonScene()
    local candidate = pendingCandidate
    if candidate == nil then
      return
    end
    pendingCandidate = nil
    rollbackCandidate(candidate)
    dropCandidateTickets(candidate)
  end
  -- Stages the launch-independent scene inputs behind a new candidate:
  -- BG3 bytes, intro characters, indexed source metadata with its exact
  -- reader, registered particle entries, and the pre-existing pin
  -- snapshot the rollback distinguishes from attempt-owned work.
  -- Answers nil plus a terminal reason when staged bytes are missing.
  ---@param sceneKey string validated scene key under staging
  ---@param record BattlePresentationCache.SceneRecord validated staged scene record
  ---@param core table<string, unknown> verified presentation core behind source metadata
  ---@return FieldBattlePresentation.SceneCandidate? candidate retained across pending polls
  ---@return string? failure terminal reason naming the scene and path, nil on success
  local function beginSceneCandidate(sceneKey, record, core)
    local layer = record.layers[1]
    -- An idle-warmed exact scene reuses its staged BG3 source values
    -- instead of rereading them; anything else takes the original read
    -- path with its validation intact. The key match is never trusted
    -- alone: the staged values revalidate below.
    local warmStage = envelope._warmBg3
    local characters, map, palette ---@type string?, table?, table?
    local sourceRequests = {}
    if
      warmStage ~= nil
      and envelope._warmBg3Key == sceneKey
      and warmStage.sceneKey == sceneKey
      and type(warmStage.characters) == "string"
      and type(warmStage.map) == "table"
      and type(warmStage.palette) == "table"
    then
      characters = warmStage.characters --[[@as string]]
      map = warmStage.map --[[@as table]]
      palette = warmStage.palette --[[@as table]]
    else
      local requested, request = pcall(requestBattleSource, envelope, layer.characters.path)
      if not requested then
        return nil, "battle scene characters could not be requested: " .. tostring(request)
      end
      sourceRequests.characters = request --[[@as FieldBattlePresentation.SourceRequest]]
      characters = sourceRequests.characters.data
      map = cacheFs:loadLua(layer.map.path)
      palette = cacheFs:loadLua(layer.palette.path)
    end
    if type(map) ~= "table" or type(palette) ~= "table" then
      cancelBattleSource(sourceRequests.characters)
      return nil, "battle scene BG3 payload is not staged: " .. tostring(sceneKey)
    end
    -- Only the BG3 inputs the rasterizer actually consumes are read
    -- here; staged G4IM textures prove themselves through the shared
    -- image owner below, never through an existence census.
    local requestedBase, baseRequest = pcall(requestBattleSource, envelope, layer.baseCharacters.path)
    if not requestedBase then
      cancelBattleSource(sourceRequests.characters)
      return nil, "battle scene intro characters could not be requested: " .. tostring(baseRequest)
    end
    sourceRequests.baseCharacters = baseRequest --[[@as FieldBattlePresentation.SourceRequest]]
    local baseCharacters = sourceRequests.baseCharacters.data
    -- Exact-demand source bytes: descriptors index their staged paths
    -- and geometry with no file reads, while the reader below loads
    -- only the maps a visible palette request names, once each.
    -- Physical variants stage under distinct sidecars, so one path
    -- entry covers its variant.
    local sourceMeta = {}
    indexManifestSourceMaps(sourceMeta, core)
    local sprites = record.terrainSprites
    local sourceIndices = {}
    for _, side in ipairs({ "player", "foe" }) do
      local descriptor = sprites[side].sourceIndices
      indexSourceDescriptor(sourceMeta, descriptor)
      sourceIndices[side] = descriptor
    end
    local sourceMemo = {}
    local function sourceMapFor(descriptor)
      if type(descriptor) == "table" and type(descriptor.pixels) == "string" then
        return descriptor
      end
      local path = type(descriptor) == "table" and descriptor.path or nil
      assert(type(path) == "string" and path ~= "", "source-index descriptor names its map")
      local mapPath = path --[[@as string]]
      local memoized = sourceMemo[mapPath]
      if memoized ~= nil then
        return memoized
      end
      local meta = sourceMeta[mapPath]
      local plane = type(descriptor) == "table" and descriptor.plane or nil
      local width = type(descriptor) == "table" and descriptor.width or nil
      local height = type(descriptor) == "table" and descriptor.height or nil
      local sourcePalette = type(descriptor) == "table" and descriptor.paletteSource or nil
      if meta ~= nil then
        plane = plane or meta.plane
        width = width or meta.width
        height = height or meta.height
        sourcePalette = sourcePalette or meta.paletteSource
      end
      assert(type(plane) == "string" and plane ~= "", "staged source-index map names its plane: " .. mapPath)
      assert(
        type(width) == "number" and type(height) == "number",
        "staged source-index map names its geometry: " .. mapPath
      )
      local bytes = cacheFs:read(mapPath)
      assert(
        type(bytes) == "string" and #bytes > 0,
        "battle source-index map is not staged for " .. tostring(sceneKey) .. ": " .. mapPath
      )
      local staged = {
        plane = plane,
        width = width,
        height = height,
        pixels = bytes,
        paletteSource = sourcePalette,
      }
      sourceMemo[mapPath] = staged
      return staged
    end
    local particles = registerParticleEntries(envelope, sceneKey, record)
    -- The warm pins this attempt did not create: a failed attempt
    -- drops only pins it installed itself, so a pre-existing complete
    -- group survives while partial debris from the failure returns to
    -- the shared owner exactly once. A failed launch is never a valid
    -- successor, so its partial group must not linger as warm state.
    local warmBefore = {} ---@type table<string, boolean>
    for pinnedKey in pairs(envelope._warmPinned) do
      warmBefore[pinnedKey] = true
    end
    return {
      sceneKey = sceneKey,
      record = record,
      introKey = "scene-intro:" .. sceneKey,
      playerKey = "scene-terrain:" .. sceneKey .. ":player",
      foeKey = "scene-terrain:" .. sceneKey .. ":foe",
      intro = record.introLayer,
      sprites = sprites,
      characters = characters,
      baseCharacters = baseCharacters,
      map = map,
      palette = palette,
      paletteSource = nil,
      particles = particles,
      sourceMeta = sourceMeta,
      sourceIndices = sourceIndices,
      sourceMapFor = sourceMapFor,
      sourceRequests = sourceRequests,
      warmBefore = warmBefore,
      acquired = {},
      acquiredKeys = {},
    }
  end
  -- Whether every encounter particle texture of the staged scene still
  -- answers through its live warm pin, matching the staged drawables.
  ---@param layer table<string, unknown>?
  ---@return boolean
  local function particlePinsHold(layer)
    local registered = envelope._warmParticles[stagedSceneKey]
    if layer == nil or registered == nil then
      return false
    end
    local nextTexture = {} ---@type table<integer, integer>
    for _, entry in ipairs(registered) do
      local index = (nextTexture[entry.set] or 0) + 1
      nextTexture[entry.set] = index
      local pin = envelope._warmPinned[entry.key]
      local texture = layer.encounterParticles[entry.set].textures[index]
      if pin == nil or texture == nil or pin.handle ~= texture.drawable then
        return false
      end
    end
    return true
  end
  -- Enrolls every upload this demand already knows without waiting, so the
  -- worker decodes portrait pages, fixed art, and party wrapper layers while
  -- a pending scene or leaf still builds. Each path enrolls once per launch;
  -- the drawables take over the tickets.
  ---@param demand table<string, unknown> launch demand carrying the known pages and party keys
  local function enrollKnownUploads(demand)
    -- Staged portrait pages decode while icons and audio still pend:
    -- the battler drawables take over each page ticket instead of
    -- decoding the shared atlas behind the remaining build.
    if envelope._pool ~= nil then
      local portraitsDoc = stagedDoc(envelope, MonCache.portraitManifestPath())
      local entries = type(portraitsDoc) == "table" and portraitsDoc.entries or nil
      if type(entries) == "table" then
        for _, selector in ipairs(demand.pages or {}) do
          local entry = entries[selector]
          local pageId = type(entry) == "table" and entry.pageId or nil
          if type(pageId) == "number" and pageId % 1 == 0 and pageId >= 0 then
            enrollUpload(envelope, MonCache.pageImagePath("portraits", pageId --[[@as integer]]))
          end
        end
      end
    end
    -- Battle art stages only for demands carrying a scene; a menu-opened
    -- evolution demands portraits and audio alone.
    if graphics ~= nil and #(demand.scenes or {}) > 0 then
      local staged = stagedManifest(envelope._manifest)
      assert(staged ~= nil, "a launched battle owns its verified core")
      -- Fixed art decodes while the remaining launch-specific members
      -- still pend: every graphical launch draws these paths, so
      -- preparation enrolls them once per launch and the drawables take
      -- over each ticket instead of serializing behind the build.
      for _, key in ipairs(REQUIRED_FIXED_ART) do
        local path = fixedArt(staged, FIXED_ART[key])
        if type(path) == "string" then
          enrollUpload(envelope, path)
        end
      end
      -- Party wrapper backgrounds decode alongside fixed art so opening
      -- Summary/Check Moves never serializes behind its first drawable:
      -- each demanded party:page key enrolls both staged layers.
      local partySection = type(staged.party) == "table" and staged.party or nil
      local partyPages = type(partySection) == "table" and partySection.pages or nil
      if type(partyPages) == "table" then
        local wantedPages = type(demand.partyPages) == "table" and demand.partyPages or {}
        for _, wantedKey in ipairs(wantedPages) do
          for _, page in ipairs(partyPages) do
            if type(page) == "table" and page.key == wantedKey then
              local layers = page.layers
              if type(layers) == "table" then
                for _, layer in ipairs(layers) do
                  local imagePath = type(layer) == "table" and layer.image or nil
                  if type(imagePath) == "string" then
                    enrollUpload(envelope, imagePath)
                  end
                end
              end
              break
            end
          end
        end
      end
    end
  end
  function services.prepare(demand)
    if type(demand) ~= "table" then
      return nil, "battle demands arrive as records"
    end
    -- The verified core gates every launch demand: repeat preparation
    -- shares the single verified parse while a pending global worker
    -- holds the launch and a terminal core failure names its cause.
    local core, coreErr = envelope:_verifiedManifest()
    if coreErr ~= nil then
      return nil, coreErr
    end
    if core == nil then
      return false, nil
    end
    for _, sceneKey in ipairs(demand.scenes or {}) do
      if BattlePresentationCache.parseSceneKey(sceneKey) == nil then
        return nil, "unknown battle scene key: " .. tostring(sceneKey)
      end
      if graphics ~= nil then
        -- A launch scene the worker has not staged yet waits under cover:
        -- the borrowed host only queues and observes, so pending answers
        -- poll again while genuine build failures fail closed naming the
        -- scene. Staged bytes still validate after a ready answer, and a
        -- demand without a host to schedule keeps its explicit failure.
        local host = envelope._derivedAssets
        local requestScene = host ~= nil and host.requestBattleScene or nil
        local scheduled = type(requestScene) == "function"
        if type(requestScene) == "function" then
          local ready, failure = requestScene(sceneKey, "required")
          if failure ~= nil then
            return nil, "battle scene " .. tostring(sceneKey) .. ": " .. tostring(failure)
          end
          if ready ~= true then
            return false, nil
          end
        end
        -- A staged layer stays usable only while its drawables are still
        -- the live warm pins: idle warmup retires a superseded scene's
        -- pins once its successor group completes, so a launch returning
        -- to the retired scene must re-acquire instead of drawing
        -- released leases through the stale memo.
        if stagedSceneKey == sceneKey then
          local layer = stagedSceneLayer
          local introPin = envelope._warmPinned["scene-intro:" .. sceneKey]
          local playerPin = envelope._warmPinned["scene-terrain:" .. sceneKey .. ":player"]
          local foePin = envelope._warmPinned["scene-terrain:" .. sceneKey .. ":foe"]
          local introLayer = type(layer) == "table" and layer.introLayer or nil
          local terrainSprites = type(layer) == "table" and layer.terrainSprites or nil
          local playerSprite = type(terrainSprites) == "table" and terrainSprites.player or nil
          local foeSprite = type(terrainSprites) == "table" and terrainSprites.foe or nil
          if
            introPin == nil
            or playerPin == nil
            or foePin == nil
            or type(introLayer) ~= "table"
            or introPin.handle ~= introLayer.drawable
            or type(playerSprite) ~= "table"
            or playerPin.handle ~= playerSprite.drawable
            or type(foeSprite) ~= "table"
            or foePin.handle ~= foeSprite.drawable
            or not particlePinsHold(layer)
          then
            stagedSceneKey = nil
            stagedSceneLayer = nil
            stagedSourceMeta = nil
          end
        end
        if stagedSceneKey ~= sceneKey then
          -- Only a new candidate reads the scene record: a pending
          -- candidate of this scene keeps polling its retained record,
          -- and a staged scene answering through its live pins needs none.
          if pendingCandidate == nil or pendingCandidate.sceneKey ~= sceneKey then
            local record, recordErr = BattlePresentationCache.loadScene(cacheFs, sceneKey)
            if record == nil then
              local cause = tostring(recordErr or ("no staged battle scene for " .. sceneKey))
              if not scheduled then
                return nil, cause .. ": no scene demand host to schedule battle scene " .. tostring(sceneKey)
              end
              return nil, "battle scene " .. tostring(sceneKey) .. ": " .. cause
            end
            -- A superseding scene abandons the pending candidate: only its
            -- attempt-owned refs return, pre-existing warm ownership stays.
            services.abandonScene()
            local candidate, candidateFailure = beginSceneCandidate(sceneKey, record, core)
            if candidate == nil then
              return nil, candidateFailure
            end
            pendingCandidate = candidate
          end
          local candidate = pendingCandidate --[[@as FieldBattlePresentation.SceneCandidate]]
          -- A terminal failure releases the attempt-owned refs and drops
          -- the candidate; pre-existing warm ownership survives.
          ---@param failure string terminal reason naming the scene and path
          ---@return nil no scene publishes on terminal failure
          ---@return string terminal reason naming the scene and path
          local function failCandidate(failure)
            rollbackCandidate(candidate)
            dropCandidateTickets(candidate)
            if pendingCandidate == candidate then
              pendingCandidate = nil
            end
            return nil, failure
          end
          local sourcesReady = true
          for role, request in pairs(candidate.sourceRequests) do
            local ready, bytes, sourceFailure = pollBattleSource(request)
            if sourceFailure ~= nil then
              return failCandidate("battle scene " .. tostring(sceneKey) .. " " .. role .. ": " .. sourceFailure)
            end
            if not ready then
              sourcesReady = false
            elseif role == "characters" then
              candidate.characters = bytes
            else
              candidate.baseCharacters = bytes
            end
          end
          if not sourcesReady then
            enrollKnownUploads(demand)
            return false, nil
          end
          if type(candidate.characters) ~= "string" or type(candidate.baseCharacters) ~= "string" then
            return failCandidate("battle scene character payload is not staged: " .. tostring(sceneKey))
          end
          local record = candidate.record
          local sprites = candidate.sprites
          local function noteAcquired(key)
            if not candidate.acquired[key] then
              candidate.acquired[key] = true
              candidate.acquiredKeys[#candidate.acquiredKeys + 1] = key
            end
          end
          -- Every required piece polls once per drive: ready pieces are
          -- taken exactly once while pending pieces hold the launch
          -- without publishing partial work. Partial handles, metadata,
          -- and provenance stay retained in the candidate.
          local waiting = false
          local introDrawable, introFailure = acquirePooled(envelope, candidate.introKey, candidate.intro.image)
          if introDrawable == nil then
            if introFailure ~= nil then
              return failCandidate(introFailure)
            end
            waiting = true
          else
            noteAcquired(candidate.introKey)
          end
          local playerDrawable, playerFailure = acquirePooled(envelope, candidate.playerKey, sprites.player.image)
          if playerDrawable == nil then
            if playerFailure ~= nil then
              return failCandidate(playerFailure)
            end
            waiting = true
          else
            noteAcquired(candidate.playerKey)
          end
          local foeDrawable, foeFailure = acquirePooled(envelope, candidate.foeKey, sprites.foe.image)
          if foeDrawable == nil then
            if foeFailure ~= nil then
              return failCandidate(foeFailure)
            end
            waiting = true
          else
            noteAcquired(candidate.foeKey)
          end
          -- The requested native palette source stages with the scene;
          -- its slots are consumed by the palette evaluator, never
          -- audited here. Images stage before this read so an unstaged
          -- palette source still rolls back the acquired image leases.
          if candidate.paletteSource == nil and not waiting then
            local stagedPalette = cacheFs:loadLua(record.paletteSource.path)
            if type(stagedPalette) ~= "table" then
              return failCandidate(
                "battle scene " .. tostring(sceneKey) .. " palette source is not staged: " .. record.paletteSource.path
              )
            end
            candidate.paletteSource = stagedPalette
          end
          local paletteSource = candidate.paletteSource --[[@as table<string, unknown>]]
          local sourceMeta = candidate.sourceMeta
          local sourceIndices = candidate.sourceIndices
          local sourceMapFor = candidate.sourceMapFor
          local particleDrawables = {} ---@type table<integer, table<string, unknown>>
          for index, entry in ipairs(candidate.particles) do
            local drawable, failure = acquirePooled(envelope, entry.key, entry.path, nil, entry.sampler)
            if drawable == nil then
              if failure ~= nil then
                return failCandidate(failure)
              end
              waiting = true
            else
              noteAcquired(entry.key)
              particleDrawables[index] = drawable
            end
          end
          if waiting then
            enrollKnownUploads(demand)
            return false, nil
          end
          -- The particle sets assemble once, from the candidate's own
          -- record, when every texture of the group has resolved.
          local particleSets = {}
          for setIndex, set in ipairs(record.encounterParticles) do
            particleSets[setIndex] = { startTick = set.startTick, emitters = set.emitters, textures = {} }
          end
          for index, entry in ipairs(candidate.particles) do
            local textures = particleSets[entry.set].textures
            textures[#textures + 1] = {
              id = entry.texture.id,
              width = entry.texture.width,
              height = entry.texture.height,
              drawable = particleDrawables[index],
              -- The staged descriptor's exact coverage flags ride into
              -- the scene layer: the particle owners preserve them for
              -- the shared depth/blend classification. The raw NSBTX
              -- format rides alongside so A3I5/A5I3 textures stay on the
              -- hardware translucent list even at alpha 31.
              alphaUsage = entry.texture.alphaUsage,
              format = entry.texture.format,
            }
          end
          -- Publish only the complete candidate: the predecessor layer
          -- stays live until every required piece resolves, and the
          -- completed successor retires its predecessor then. Pending
          -- drives leave every staged memo untouched.
          local previousSceneKey = stagedSceneKey
          local previousParticleKeys = stagedSceneParticleKeys
          stagedSceneKey = sceneKey
          stagedSourceMeta = sourceMeta
          stagedSceneParticleKeys = {}
          for _, entry in ipairs(candidate.particles) do
            stagedSceneParticleKeys[#stagedSceneParticleKeys + 1] = entry.key
          end
          local intro = candidate.intro
          stagedSceneLayer = {
            characters = candidate.characters,
            baseCharacters = candidate.baseCharacters,
            map = candidate.map,
            palette = candidate.palette,
            paletteSource = paletteSource,
            mainObjBallPaletteSources = {},
            mainObjTrainerPaletteSources = {},
            sourceMapFor = sourceMapFor,
            colorMode = "8bpp",
            introLayer = {
              drawable = introDrawable,
              width = intro.width,
              height = intro.height,
            },
            terrainSprites = {
              player = {
                drawable = playerDrawable,
                width = sprites.player.width,
                height = sprites.player.height,
                origin = { x = sprites.player.origin.x, y = sprites.player.origin.y },
                sourceIndices = sourceIndices.player,
              },
              foe = {
                drawable = foeDrawable,
                width = sprites.foe.width,
                height = sprites.foe.height,
                origin = { x = sprites.foe.origin.x, y = sprites.foe.origin.y },
                sourceIndices = sourceIndices.foe,
              },
            },
            encounterParticles = particleSets,
          }
          if previousSceneKey ~= nil then
            for _, key in ipairs({
              "scene-intro:" .. previousSceneKey,
              "scene-terrain:" .. previousSceneKey .. ":player",
              "scene-terrain:" .. previousSceneKey .. ":foe",
            }) do
              services.release(key)
            end
            for _, key in ipairs(previousParticleKeys) do
              services.release(key)
            end
          end
          pendingCandidate = nil
        end
      end
    end
    local portraitsOk, portraitsErr = checkPortraitPages(envelope, demand.pages or {})
    if portraitsOk == nil then
      return nil, portraitsErr
    end
    if portraitsOk == false then
      return false, nil
    end
    enrollKnownUploads(demand)
    -- Every leaf demand issues before any wait: a pending trainer leaf
    -- never starves the ball demand behind it, and the launch holds
    -- only after all selected workers are queued.
    local trainerOk, trainerErr = checkTrainerPictures(envelope, demand.trainerPictures or {})
    if trainerOk == nil then
      return nil, trainerErr
    end
    local battleBallsOk, battleBallsErr = checkBattleBalls(envelope, demand.battleBalls or {})
    if battleBallsOk == nil then
      return nil, battleBallsErr
    end
    if trainerOk == false or battleBallsOk == false then
      return false, nil
    end
    local iconKeys = demand.iconKeys or {}
    -- A scene-less demand never touches the icon provider: an empty demand
    -- would retire the icon pages another open application holds.
    if (envelope._monIconProvider ~= nil and #(demand.scenes or {}) > 0) or #iconKeys > 0 then
      local icons = assert(envelope._monIconProvider, "battle icon demand borrows the field icon provider")
      local iconsReady, iconsFailure = icons:prepareKeys(iconKeys)
      if iconsFailure ~= nil then
        return nil, "battle command icon preparation failed: " .. tostring(iconsFailure)
      end
      if iconsReady ~= true then
        return false, nil
      end
    end
    -- Newly staged leaf frames index their physical variant sidecars
    -- into the current scene reader with no file reads, so a visible
    -- trainer or ball palette request resolves its selected map on
    -- first use. Indexing repeats harmlessly across polling rounds.
    if stagedSourceMeta ~= nil then
      indexLeafSourceMaps(stagedSourceMeta, envelope._launchLeafRecords)
    end
    -- Menu, HUD, and fixed art are required only where pixels are
    -- actually required: headless composition keeps its descriptor
    -- behavior so recording views prove without staged art.
    if graphics ~= nil then
      -- Cry and music banks stage through the same provisioner seam so
      -- the launch never voices a bank whose file is not yet generated:
      -- an unstaged bank waits under cover while its fixed art already
      -- decodes, and a failed bank fails closed naming the bank. A fresh
      -- cache reaches its send-out cry only after the cry bank stages.
      local audioReady, audioFailure = checkAudioBanks(envelope, demand)
      if audioReady == nil then
        return nil, audioFailure
      end
      if audioReady == false then
        return false, nil
      end
    end
    return true
  end
  function services.sceneLayer()
    return stagedSceneLayer
  end
  -- Uploads one composed BG3 raster through the bulk pixel path: the
  -- raster already carries packed RGBA8 pixels, so no per-pixel Lua
  -- runs on the frame loop. Ownership mirrors the faded intro upload:
  -- an unchanged raster reuses its image, a changed raster releases its
  -- predecessor exactly once, and failures adopt nothing.
  function services.background(raster)
    assert(graphics ~= nil, "BG3 image upload requires host graphics")
    assert(type(raster) == "table" and type(raster.pixels) == "string", "BG3 upload takes a composed raster")
    if raster == backgroundPixels then
      return backgroundImage
    end
    local ok, uploadedOrError = pcall(function()
      local imageData = love.image.newImageData(raster.width, raster.height, "rgba8", raster.pixels)
      local uploaded = graphics.newImage(imageData)
      assert(uploaded ~= nil, "the graphics driver handed out no BG3 image")
      uploaded:setFilter("nearest", "nearest")
      return uploaded
    end)
    if not ok or uploadedOrError == nil then
      local cause = ok and "empty BG3 image handle" or tostring(uploadedOrError)
      return nil, "battle scene BG3 upload failed for " .. tostring(stagedSceneKey) .. ": " .. cause
    end
    if backgroundImage ~= nil and type(backgroundImage.release) == "function" then
      backgroundImage:release()
    end
    backgroundPixels = raster
    backgroundImage = uploadedOrError
    images["battle-background"] = backgroundImage
    return backgroundImage
  end
  -- Uploads one composed panel-slide stripe raster through the bulk pixel
  -- path: the stripe keeps its own launch-local slot with its own raster
  -- identity and drawable lifetime, mirroring the BG3 upload. A stripe
  -- replacement releases only the previous stripe image, never the BG3
  -- image a prepared battlefield painter may already hold.
  function services.stripeBackground(raster)
    assert(graphics ~= nil, "stripe image upload requires host graphics")
    assert(type(raster) == "table" and type(raster.pixels) == "string", "stripe upload takes a composed raster")
    if raster == stripePixels then
      return stripeImage
    end
    local ok, uploadedOrError = pcall(function()
      local imageData = love.image.newImageData(raster.width, raster.height, "rgba8", raster.pixels)
      local uploaded = graphics.newImage(imageData)
      assert(uploaded ~= nil, "the graphics driver handed out no stripe image")
      uploaded:setFilter("nearest", "nearest")
      return uploaded
    end)
    if not ok or uploadedOrError == nil then
      local cause = ok and "empty stripe image handle" or tostring(uploadedOrError)
      return nil, "battle stripe upload failed for " .. tostring(stagedSceneKey) .. ": " .. cause
    end
    if stripeImage ~= nil and type(stripeImage.release) == "function" then
      stripeImage:release()
    end
    stripePixels = raster
    stripeImage = uploadedOrError
    images["battle-stripes"] = stripeImage
    return stripeImage
  end
  -- Uploads one source-indexed faded intro generation through the
  -- battle-local sampler owner: the immutable source indices stay
  -- shared while each displayed palette uploads its own tiny image.
  -- Ownership mirrors the background upload: an unchanged generation
  -- reuses its handle, a changed generation releases its predecessor
  -- exactly once, and failures adopt nothing.
  function services.fadedIntro(source, palette)
    assert(graphics ~= nil, "faded intro upload requires host graphics")
    assert(
      type(source) == "table" and type(source.id) == "string" and type(source.pixels) == "string",
      "faded intro upload takes immutable source indices"
    )
    assert(type(palette) == "string", "faded intro upload takes exact palette bytes")
    if fadedIntroImage ~= nil and fadedIntroSource == source and fadedIntroPalette == palette then
      return fadedIntroImage
    end
    local handle, failure = indexedPaletteOwner():acquire(source, palette)
    if handle == nil then
      return nil, "battle scene faded intro upload failed for " .. tostring(stagedSceneKey) .. ": " .. tostring(failure)
    end
    if fadedIntroImage ~= nil and type(fadedIntroImage.release) == "function" then
      fadedIntroImage:release()
    end
    fadedIntroSource = source
    fadedIntroPalette = palette
    fadedIntroImage = handle
    images["battle-faded-intro"] = fadedIntroImage
    return fadedIntroImage
  end
  -- Uploads one battle-private source-indexed palette generation through
  -- the battle-local sampler owner. The source image pool never sees
  -- these keys; replacement adopts only a fully created handle. An
  -- unchanged generation reuses its handle while a changed one
  -- releases its predecessor exactly once, and failures adopt nothing.
  function services.paletteImage(key, source, palette)
    assert(graphics ~= nil, "battle palette upload requires host graphics")
    assert(type(key) == "string" and key:match("^battle%-palette:") ~= nil, "palette images use battle-scoped keys")
    assert(
      type(source) == "table" and type(source.id) == "string" and type(source.pixels) == "string",
      "palette upload takes immutable source indices"
    )
    assert(type(palette) == "string", "palette upload takes exact palette bytes")
    local staged = paletteStages[key]
    if staged ~= nil and staged.source == source and staged.palette == palette and images[key] == staged.handle then
      return staged.handle
    end
    local handle, failure = indexedPaletteOwner():acquire(source, palette)
    if handle == nil then
      return nil,
        "battle palette image upload failed for " .. key .. " in " .. tostring(stagedSceneKey) .. ": " .. tostring(
          failure
        )
    end
    local existingImage = images[key]
    if existingImage ~= nil and type(existingImage.release) == "function" then
      existingImage:release()
    end
    paletteStages[key] = { source = source, palette = palette, handle = handle }
    images[key] = handle
    return handle
  end
  -- Returns the staged layer borrows one party page composite holds behind
  -- its suffixed sub-keys, so a later resolution borrows them again instead
  -- of leaking or overwriting a held lease.
  ---@param pageKey string requested party page drawable key
  local function returnPageLayers(pageKey)
    for _, suffix in ipairs({ "#layer1", "#layer2" }) do
      local subKey = pageKey .. suffix
      local subLeases = envelope._leases --[[@as table<string, FieldBattlePresentation.PooledHandle>]]
      local subPooled = subLeases[subKey]
      if subPooled ~= nil then
        subLeases[subKey] = nil
        if envelope._warmPinned[subKey] == nil and envelope._pool ~= nil then
          envelope._pool:release(subPooled.lease)
        end
      end
      images[subKey] = nil
      envelope._imageFailures[subKey] = nil
    end
  end
  -- Resolves one composite layer, resuming the borrow an earlier attempt
  -- already holds: a pending sibling layer never re-borrows a ready one.
  ---@param subKey string layer sub-key behind the page
  ---@param image string staged layer image path
  ---@param failures table<string, string> latched terminal failures by drawable key
  ---@return table<string, unknown>? layer borrow, nil while pending or on terminal failure
  ---@return string? terminal failure, nil while pending or on success
  local function resolvePageLayer(subKey, image, failures)
    local held = envelope._leases[subKey]
    if held ~= nil then
      return held.handle
    end
    if images[subKey] ~= nil then
      return images[subKey]
    end
    return resolveStagedImage(envelope, graphics, images, failures, cacheFs, subKey, image)
  end
  function services.drawable(key)
    assert(type(key) == "string" and key ~= "", "image resolution names its key")
    local leases = envelope._leases --[[@as table<string, FieldBattlePresentation.PooledHandle>]]
    if leases[key] ~= nil then
      return leases[key].handle
    end
    if images[key] ~= nil then
      return images[key]
    end
    -- A pinned warm borrow answers without touching the shared owner:
    -- the envelope owns the borrow across launches, so the holder
    -- borrows it back without enrolling worker or GPU work. The pin
    -- stays envelope-owned and is never installed as a launch lease.
    local pinned = envelope._warmPinned[key]
    if pinned ~= nil then
      return pinned.handle
    end
    -- A terminal upload failure replays identically without re-entering
    -- the driver: the decode already proved deterministic for this
    -- envelope lifetime.
    local failures = envelope._imageFailures --[[@as table<string, string>]]
    if failures[key] ~= nil then
      return nil, failures[key]
    end
    if graphics == nil then
      -- Data descriptors carry the validated staged identity without
      -- GPU objects: the recording boundary proves views while pixels
      -- stay unstaged in headless composition. Descriptors stay
      -- drawable-shaped so inspection draws record exactly like the raw
      -- draws they replace; production never draws them (a GPU-backed
      -- envelope resolves leases instead).
      local descriptor = { kind = "staged", key = key }
      function descriptor:draw(drawGraphics, x, y, ...)
        drawGraphics.draw(self, x, y, ...)
      end
      function descriptor:drawQuad(drawGraphics, quad, x, y, ...)
        drawGraphics.draw(self, quad, x, y, ...)
      end
      return descriptor
    end
    local iconKey, frameIndexText = tostring(key):match("^battle:icon:(.+):frame:(%d+)$")
    if iconKey == nil then
      iconKey = tostring(key):match("^battle:icon:(.+)$")
    end
    if iconKey ~= nil then
      local icons = assert(envelope._monIconProvider, "battle command icons borrow the field icon provider")
      -- Icon pages stage asynchronously behind the demand: a page still
      -- preparing answers unavailable so the battle frame skips the icon
      -- instead of raising mid-draw, and the icon appears once adopted.
      if not icons:isPrepared(iconKey) then
        return nil
      end
      local dimensions = icons:dimensions(iconKey)
      local handle = icons:handleFor(iconKey)
      local frameIndex = frameIndexText ~= nil and tonumber(frameIndexText) or 1
      local quad = icons:quadFor(iconKey, frameIndex --[[@as integer]])
      local drawable = { width = dimensions.width, height = dimensions.height }
      function drawable:getDimensions()
        return self.width, self.height
      end
      function drawable:draw(drawGraphics, x, y, ...)
        return handle:drawQuad(drawGraphics, quad, x, y, ...)
      end
      function drawable:drawQuad(drawGraphics, _, x, y, ...)
        return handle:drawQuad(drawGraphics, quad, x, y, ...)
      end
      return drawable
    end
    -- Battle-bag item icons ride the shared field item atlas through the
    -- borrowed field bag icons: one staged quad per semantic item key,
    -- never a second battle atlas. Unknown item keys raise through the
    -- provider like any other programming error, never a blank icon.
    local itemIconKey = tostring(key):match("^battle:item%-icon:(.+)$")
    if itemIconKey ~= nil then
      local bagMenus = assert(envelope._battleMenus, "battle bag icons borrow the field bag services")
      local bag = assert(bagMenus.bag, "battle bag icons borrow the field bag renderer")
      local items = assert(bag.icons, "battle bag icons borrow the field item icon provider")
      local dimensions = items:dimensions(itemIconKey)
      local atlas = items:handle()
      local quad = items:quadFor(itemIconKey)
      local drawable = { width = dimensions.width, height = dimensions.height }
      function drawable:getDimensions()
        return self.width, self.height
      end
      function drawable:draw(drawGraphics, x, y, ...)
        if atlas ~= nil then
          return atlas:drawQuad(drawGraphics, quad, x, y, ...)
        end
        return drawGraphics.draw(items:image(), quad, x, y, ...)
      end
      function drawable:drawQuad(drawGraphics, _, x, y, ...)
        if atlas ~= nil then
          return atlas:drawQuad(drawGraphics, quad, x, y, ...)
        end
        return drawGraphics.draw(items:image(), quad, x, y, ...)
      end
      return drawable
    end
    -- Battle-party button faces (battle_party_menu.c GetButtonTilemap
    -- through BuildButtonTilemap): the staged press, selected, and
    -- disabled patches repaint over the rest page raster. Missing
    -- staged art keeps the page under the existing pending path.
    local faceButton, faceFrame = tostring(key):match("^party:button:(%d+):(%d+)$")
    if faceButton ~= nil then
      local staged = stagedManifest(envelope._manifest)
      local party = type(staged) == "table" and staged.party or nil
      local buttons = type(party) == "table" and party.buttons or nil
      if type(buttons) == "table" then
        local button = tonumber(faceButton)
        local frame = tonumber(faceFrame)
        for _, entry in ipairs(buttons) do
          if type(entry) == "table" and entry.button == button and entry.frame == frame and entry.variant == "self" then
            if type(entry.image) == "string" then
              return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, entry.image)
            end
            return nil
          end
        end
      end
      return nil
    end
    -- Retail summary experience-bar tiles (battle_party_menu.c
    -- DrawExpBar): the staged per-level tile repaints its track cell.
    -- Missing staged art keeps the empty track the page raster carries.
    local expLevel = tostring(key):match("^party:exp:(%d+)$")
    if expLevel ~= nil then
      local staged = stagedManifest(envelope._manifest)
      local party = type(staged) == "table" and staged.party or nil
      local tiles = type(party) == "table" and party.expTiles or nil
      if type(tiles) == "table" then
        local level = tonumber(expLevel)
        for _, entry in ipairs(tiles) do
          if type(entry) == "table" and entry.level == level and type(entry.image) == "string" then
            return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, entry.image)
          end
        end
      end
      return nil
    end
    -- Catching-tutorial finger art (battle_bag_menu.c
    -- BattleFinger_LoadResources from NARC_a_1_6_4): the staged idle
    -- frame centers on its per-page spot while the tutorial auto-plays.
    -- Missing staged art keeps the page under the existing pending path.
    if key == "battle:finger" then
      local staged = stagedManifest(envelope._manifest)
      local bag = staged ~= nil and staged.bag or nil
      local finger = type(bag) == "table" and bag.finger or nil
      if type(finger) ~= "table" or type(finger.image) ~= "string" then
        return nil
      end
      return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, finger.image --[[@as string]])
    end
    -- Bug-contest menu sprites (battle_input.c
    -- BattleInput_CreateBugContestGraphics from NARC_a_0_0_8): the
    -- staged single cell frame paints at the sprite anchor plus the
    -- cell offset on the contest command surface. Missing staged art
    -- keeps the surface under the existing pending path.
    local contestSprite = tostring(key):match("^battle:bug%-contest%-sprite:(%w+)$")
    if contestSprite ~= nil then
      local staged = stagedManifest(envelope._manifest)
      local menus = staged ~= nil and staged.menus or nil
      local layouts = type(menus) == "table" and menus.layouts or nil
      local bugContest = type(layouts) == "table" and layouts.bugContest or nil
      local sprites = type(bugContest) == "table" and bugContest.sprites or nil
      local sprite = type(sprites) == "table" and sprites[contestSprite] or nil
      if type(sprite) ~= "table" or type(sprite.image) ~= "string" then
        return nil
      end
      return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, sprite.image --[[@as string]])
    end
    -- Battle d-pad cursor corners (battle_cursor.c
    -- BattleCursor_LoadResources from NARC_a_0_0_8): the staged corner
    -- frames center on the focused box corners while the cursor is
    -- active, advanced by tick like BattleCursor_Update. Missing
    -- staged art keeps the rows under the existing pending path.
    local cursorCorner = tostring(key):match("^battle:cursor%-([tb][lr])$")
    if cursorCorner ~= nil then
      local staged = stagedManifest(envelope._manifest)
      local bag = staged ~= nil and staged.bag or nil
      local cursor = type(bag) == "table" and bag.cursor or nil
      local corner = type(cursor) == "table" and cursor[cursorCorner] or nil
      if type(corner) ~= "table" or type(corner.image) ~= "string" then
        return nil
      end
      return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, corner.image --[[@as string]])
    end
    -- Battle-bag button faces (GetButtonTilemap/GetButtonPalette
    -- rest frames ride the staged page raster): the staged press and
    -- disabled patches repaint the pressed or empty button. Missing
    -- staged art keeps the page under the existing pending path.
    local bagButton, bagFrame, bagBank = tostring(key):match("^bag:button:(%d+):(%d+):(%d+)$")
    if bagButton ~= nil then
      local staged = stagedManifest(envelope._manifest)
      local bag = staged ~= nil and staged.bag or nil
      local buttons = type(bag) == "table" and bag.buttons or nil
      if type(buttons) == "table" then
        local button = tonumber(bagButton)
        local frame = tonumber(bagFrame)
        local bank = tonumber(bagBank)
        for _, entry in ipairs(buttons) do
          if type(entry) == "table" and entry.button == button and entry.frame == frame and entry.bank == bank then
            if type(entry.image) == "string" then
              return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, entry.image)
            end
            return nil
          end
        end
      end
      return nil
    end
    -- Retail battle-party page backgrounds (battle_party_menu.c
    -- LoadPageTilemaps): each staged page pairs two SUB_BG layers that
    -- composite back-to-front at the pane origin. LoadPageTilemaps loads
    -- files[0] to the front layer (GF_BG_LYR_SUB_2, priority 2) and
    -- files[1] to the back layer (GF_BG_LYR_SUB_3, priority 3), so the
    -- second staged layer (cream background, header bars) paints first
    -- and the first staged layer (button faces, move panels) paints over
    -- it. The renderer draws one drawable per wrapper page, so the
    -- envelope composites both staged layers behind the single
    -- party:page key in that order. Missing staged art keeps
    -- the page under the existing pending path. Legacy wrapper ids
    -- (moves/move_detail) resolve to their dash slugs.
    local partySlug = tostring(key):match("^party:page/(.+)$")
    if partySlug ~= nil then
      if partySlug == "moves" then
        partySlug = "check-moves"
      elseif partySlug == "move_detail" then
        partySlug = "move-detail"
      end
      local partyKey = "party:page/" .. partySlug
      local stagedParty = stagedManifest(envelope._manifest)
      local partySection = type(stagedParty) == "table" and stagedParty.party or nil
      local partyPages = type(partySection) == "table" and partySection.pages or nil
      local pageEntry = nil
      if type(partyPages) == "table" then
        for _, page in ipairs(partyPages) do
          if type(page) == "table" and page.key == partyKey then
            pageEntry = page
            break
          end
        end
      end
      if pageEntry == nil then
        return nil
      end
      local layers = pageEntry.layers
      if type(layers) ~= "table" or #layers ~= 2 then
        return nil
      end
      local firstImage = type(layers[1]) == "table" and layers[1].image or nil
      local secondImage = type(layers[2]) == "table" and layers[2].image or nil
      if type(firstImage) ~= "string" or type(secondImage) ~= "string" then
        return nil
      end
      local firstHandle, firstFailure = resolvePageLayer(key .. "#layer1", firstImage, failures)
      if firstHandle == nil then
        if firstFailure ~= nil then
          returnPageLayers(key)
          failures[key] = firstFailure
          return nil, firstFailure
        end
        return nil
      end
      local secondHandle, secondFailure = resolvePageLayer(key .. "#layer2", secondImage, failures)
      if secondHandle == nil then
        if secondFailure ~= nil then
          returnPageLayers(key)
          failures[key] = secondFailure
          return nil, secondFailure
        end
        return nil
      end
      local composite = { width = 256, height = 192, layers = { firstHandle, secondHandle } }
      function composite:getDimensions()
        return 256, 192
      end
      local function drawLayer(handle, drawGraphics, x, y, quad, ...)
        if type(handle) == "table" and type(handle.drawQuad) == "function" then
          if quad ~= nil then
            return handle:drawQuad(drawGraphics, quad, x, y, ...)
          end
          return handle:draw(drawGraphics, x, y, ...)
        end
        local inner = type(handle) == "table" and handle.lease or nil
        if type(inner) == "table" and type(inner.drawQuad) == "function" then
          if quad ~= nil then
            return inner:drawQuad(drawGraphics, quad, x, y, ...)
          end
          return inner:draw(drawGraphics, x, y, ...)
        end
        local pixels = type(handle) == "table" and (handle.image or inner) or handle
        if quad ~= nil then
          return drawGraphics.draw(pixels, quad, x, y, ...)
        end
        return drawGraphics.draw(pixels, x, y, ...)
      end
      function composite:draw(drawGraphics, x, y, ...)
        drawLayer(self.layers[2], drawGraphics, x, y, nil, ...)
        drawLayer(self.layers[1], drawGraphics, x, y, nil, ...)
      end
      function composite:drawQuad(drawGraphics, quad, x, y, ...)
        drawLayer(self.layers[2], drawGraphics, x, y, quad, ...)
        drawLayer(self.layers[1], drawGraphics, x, y, quad, ...)
      end
      images[key] = composite
      return composite
    end
    -- Production drawables are real owned handles, legitimate waits, or
    -- terminal failures: staged bytes that fail decoding or GPU upload
    -- latch one keyed error instead of answering an unusable nil that
    -- the caller would poll forever. Unknown decorative keys stay
    -- legitimate nils with no error.
    local sceneKey = tostring(key):match("^scene:(.+)$")
    if sceneKey ~= nil then
      -- A scene key without staged naming resolves to nothing, like any
      -- unknown decorative key: path construction below asserts staged
      -- naming, and a probe or foreign key must poll instead of raising.
      if BattlePresentationCache.parseSceneKey(sceneKey) == nil then
        return nil
      end
      local path = BattlePresentationCache.sceneImagePath(sceneKey)
      -- Manifest-declared battle art borrows the shared owner when the
      -- host provides one; without a pool the envelope uploads and owns
      -- the staged bytes directly so pool-less production draws resolve.
      -- A scene ticket enrolled at admission rides instead of a fresh
      -- enrollment so the drawable awaits the shared decode.
      local staged = envelope._pendingSceneImage
      local stagedToken = nil
      if staged ~= nil and staged.path == path then
        envelope._pendingSceneImage = nil
        stagedToken = staged.token
      end
      return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, path, stagedToken)
    end
    local categoryKey = key:match("^battle:move%-category%-icon:([a-z%-]+)$")
    if categoryKey ~= nil then
      if moveIconManifest == nil then
        moveIconManifest = MoveIconCache.loadManifest(cacheFs)
      end
      local categories = moveIconManifest.categories --[[@as table<string, table<string, unknown>>]]
      local categoryVisual = type(categories) == "table" and categories[categoryKey] or nil
      if type(categoryVisual) ~= "table" then
        return nil
      end
      local categoryArtPath = assert(categoryVisual.image, "the generated move category icon names its staged image") --[[@as string]]
      local categoryHandle, categoryFailure =
        resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, categoryArtPath)
      if categoryHandle == nil then
        return nil, categoryFailure
      end
      local categoryDrawable = {
        lease = categoryHandle,
        width = assert(categoryVisual.width, "generated move category icon carries its width"),
        height = assert(categoryVisual.height, "generated move category icon carries its height"),
        offset = categoryVisual.offset,
      }
      function categoryDrawable:getDimensions()
        return self.width, self.height
      end
      function categoryDrawable:draw(drawGraphics, x, y, ...)
        if type(self.lease.draw) == "function" then
          return self.lease:draw(drawGraphics, x, y, ...)
        end
        return drawGraphics.draw(self.lease, x, y, ...)
      end
      function categoryDrawable:drawQuad(drawGraphics, quad, x, y, ...)
        if type(self.lease.drawQuad) == "function" then
          return self.lease:drawQuad(drawGraphics, quad, x, y, ...)
        end
        return drawGraphics.draw(self.lease, quad, x, y, ...)
      end
      if envelope._pool ~= nil then
        leases[key].handle = categoryDrawable
      else
        images[key] = categoryDrawable
      end
      return categoryDrawable
    end
    local statusKey = key:match("^battle:status%-icon:([a-z%-]+)$")
    if statusKey ~= nil then
      local battleMenus = envelope._battleMenus --[[@as table<string, unknown>?]]
      local party = type(battleMenus) == "table" and battleMenus.party or nil
      local partyManifest = type(party) == "table" and party.manifest or nil
      local visuals = type(partyManifest) == "table" and partyManifest.visuals or nil
      local statusVisuals = type(visuals) == "table" and visuals.status or nil
      local statusVisual = type(statusVisuals) == "table" and statusVisuals[statusKey] or nil
      if type(statusVisual) ~= "table" then
        return nil
      end
      local statusArtPath = assert(statusVisual.image, "the staged party status icon names its image") --[[@as string]]
      local statusHandle, statusFailure =
        resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, statusArtPath)
      if statusHandle == nil then
        return nil, statusFailure
      end
      local statusDrawable = {
        lease = statusHandle,
        width = assert(statusVisual.width, "staged party status icon carries its width"),
        height = assert(statusVisual.height, "staged party status icon carries its height"),
        offset = statusVisual.offset,
      }
      function statusDrawable:getDimensions()
        return self.width, self.height
      end
      function statusDrawable:draw(drawGraphics, x, y, ...)
        if type(self.lease.draw) == "function" then
          return self.lease:draw(drawGraphics, x, y, ...)
        end
        return drawGraphics.draw(self.lease, x, y, ...)
      end
      function statusDrawable:drawQuad(drawGraphics, quad, x, y, ...)
        if type(self.lease.drawQuad) == "function" then
          return self.lease:drawQuad(drawGraphics, quad, x, y, ...)
        end
        return drawGraphics.draw(self.lease, quad, x, y, ...)
      end
      if envelope._pool ~= nil then
        leases[key].handle = statusDrawable
      else
        images[key] = statusDrawable
      end
      return statusDrawable
    end
    -- Battle-party held, mail, and capsule markers ride the field party
    -- manifest's compiled 8x8 sequences (battle_party_menu.c loads
    -- PartyMenu_GetHeldItemIcon* over NARC_graphic_plist_gra members
    -- 18/19/20/21): each marker resolves one static source frame with its
    -- cell offset, never the per-item 32x32 bag atlas.
    local heldMarkerKey = key:match("^battle:party%-held%-marker:([a-z]+)$")
    if heldMarkerKey ~= nil then
      local sequenceIndex = ({ item = 1, mail = 2, capsule = 3 })[heldMarkerKey]
      if sequenceIndex == nil then
        return nil
      end
      local battleMenus = envelope._battleMenus --[[@as table<string, unknown>?]]
      local party = type(battleMenus) == "table" and battleMenus.party or nil
      local partyManifest = type(party) == "table" and party.manifest or nil
      local visuals = type(partyManifest) == "table" and partyManifest.visuals or nil
      local heldVisuals = type(visuals) == "table" and visuals.held or nil
      local sequences = type(heldVisuals) == "table" and heldVisuals.sequences or nil
      local sequence = type(sequences) == "table" and sequences[sequenceIndex] or nil
      local frames = type(sequence) == "table" and sequence.frames or nil
      local frame = type(frames) == "table" and frames[1] or nil
      if type(frame) ~= "table" then
        return nil
      end
      local markerArtPath = assert(frame.image, "the staged party held marker names its image") --[[@as string]]
      local markerHandle, markerFailure =
        resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, markerArtPath)
      if markerHandle == nil then
        return nil, markerFailure
      end
      local markerVisual = MenuVisual.manifestVisual({
        image = frame.image,
        width = frame.width,
        height = frame.height,
        offsetX = frame.offsetX,
        offsetY = frame.offsetY,
        offset = frame.offset,
        region = frame.region,
      }, "staged party held marker")
      local markerDrawable = {
        lease = markerHandle,
        width = markerVisual.width,
        height = markerVisual.height,
        offset = { x = markerVisual.offsetX, y = markerVisual.offsetY },
      }
      function markerDrawable:getDimensions()
        return self.width, self.height
      end
      function markerDrawable:draw(drawGraphics, x, y, ...)
        if type(self.lease.draw) == "function" then
          return self.lease:draw(drawGraphics, x, y, ...)
        end
        return drawGraphics.draw(self.lease, x, y, ...)
      end
      function markerDrawable:drawQuad(drawGraphics, quad, x, y, ...)
        if type(self.lease.drawQuad) == "function" then
          return self.lease:drawQuad(drawGraphics, quad, x, y, ...)
        end
        return drawGraphics.draw(self.lease, quad, x, y, ...)
      end
      if envelope._pool ~= nil then
        leases[key].handle = markerDrawable
      else
        images[key] = markerDrawable
      end
      return markerDrawable
    end
    local typeKey = key:match("^battle:move%-type%-icon:([a-z%-]+)$")
    if typeKey ~= nil then
      if moveIconManifest == nil then
        moveIconManifest = MoveIconCache.loadManifest(cacheFs)
      end
      local types = moveIconManifest.types --[[@as table<string, table<string, unknown>>]]
      local visual = types[typeKey]
      if type(visual) ~= "table" then
        return nil
      end
      local artPath = assert(visual.image, "the generated move type icon names its staged image") --[[@as string]]
      local handle, handleFailure = resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, artPath)
      if handle == nil then
        return nil, handleFailure
      end
      local drawable = {
        lease = handle,
        width = assert(visual.width, "generated move type icon carries its width"),
        height = assert(visual.height, "generated move type icon carries its height"),
        offset = visual.offset,
      }
      function drawable:getDimensions()
        return self.width, self.height
      end
      function drawable:draw(drawGraphics, x, y, ...)
        if type(self.lease.draw) == "function" then
          return self.lease:draw(drawGraphics, x, y, ...)
        end
        return drawGraphics.draw(self.lease, x, y, ...)
      end
      function drawable:drawQuad(drawGraphics, quad, x, y, ...)
        if type(self.lease.drawQuad) == "function" then
          return self.lease:drawQuad(drawGraphics, quad, x, y, ...)
        end
        return drawGraphics.draw(self.lease, quad, x, y, ...)
      end
      if envelope._pool ~= nil then
        leases[key].handle = drawable
      else
        images[key] = drawable
      end
      return drawable
    end
    local staged = stagedManifest(envelope._manifest)
    local artPath, artSampler
    if staged ~= nil then
      artPath, artSampler = stagedArtPath(staged, key)
    end
    if artPath == nil then
      artPath, artSampler = launchEvolutionArtPath(envelope, key)
    end
    if artPath ~= nil then
      return resolveStagedImage(envelope, graphics, images, failures, cacheFs, key, artPath, nil, artSampler)
    end
    local selector = exactPortraitSelector(key)
    if selector ~= nil then
      -- A shared owner borrows the whole atlas page once per envelope
      -- while every battler on the page resolves its own frame cell:
      -- worker decode and GPU upload leave the game thread, and the
      -- drawables draw through the page lease plus their frame quad.
      -- Without a pool the envelope still crops and owns its cells
      -- directly, so pool-less production draws resolve.
      if envelope._pool ~= nil then
        local handle, failure = borrowPortraitCell(envelope, graphics, key, selector)
        if handle == nil then
          if failure == nil then
            return nil
          end
          failures[key] = failure --[[@as string]]
          return nil, failure
        end
        return handle
      end
      local cell, failure = uploadPortraitCell(graphics, envelope, selector)
      if cell == nil then
        if failure == nil then
          return nil
        end
        failures[key] = failure --[[@as string]]
        return nil, failure
      end
      images[key] = cell
      return cell
    end
    local trainerRole, classKey, sequenceText, frameText =
      key:match("^trainer:(front):([%w_]+):sequence:(%d+):frame:(%d+)$")
    if trainerRole == nil then
      trainerRole, classKey, sequenceText, frameText = key:match("^trainer:(back):([%w_]+):sequence:(%d+):frame:(%d+)$")
    end
    if trainerRole == nil then
      trainerRole, classKey, frameText = key:match("^trainer:(front):([%w_]+):frame:(%d+)$")
    end
    if trainerRole == nil then
      trainerRole, classKey, frameText = key:match("^trainer:(back):([%w_]+):frame:(%d+)$")
    end
    if trainerRole == nil then
      trainerRole, classKey = key:match("^trainer:(front):([%w_]+)$")
    end
    if trainerRole == nil then
      trainerRole, classKey = key:match("^trainer:(back):([%w_]+)$")
    end
    if trainerRole ~= nil and classKey ~= nil then
      local selectorKey = trainerRole .. ":" .. classKey
      local entry = envelope._launchLeafRecords.trainerPictures[selectorKey]
      if type(entry) ~= "table" then
        return nil
      end
      local path = entry.image --[[@as string]]
      if sequenceText ~= nil then
        local sourceSequence = assert(tonumber(sequenceText), "trainer drawable names an integer source sequence")
        local sourceFrame = assert(tonumber(frameText), "trainer drawable names an integer source frame")
        local sequences = type(entry.animation) == "table" and entry.animation.sequences or nil
        local sequence = type(sequences) == "table" and sequences[sourceSequence + 1] or nil
        local frames = type(sequence) == "table" and sequence.frames or nil
        local frame = type(frames) == "table" and frames[sourceFrame + 1] or nil
        if
          type(sequence) ~= "table"
          or sequence.sourceSequence ~= sourceSequence
          or type(frame) ~= "table"
          or frame.sourceFrame ~= sourceFrame
          or frame.drawableKey ~= key
        then
          return nil
        end
        path = frame.image
      elseif frameText ~= nil then
        local sourceFrame = assert(tonumber(frameText), "trainer drawable names an integer source frame")
        local frames = type(entry.animation) == "table" and entry.animation.frames or nil
        local frame = type(frames) == "table" and frames[sourceFrame + 1] or nil
        if type(frame) ~= "table" or frame.sourceFrame ~= sourceFrame or frame.drawableKey ~= key then
          return nil
        end
        path = frame.image
      end
      return resolveCatalogImage(envelope, graphics, images, failures, cacheFs, key, path)
    end
    -- Throw cells and opening-animation cells both resolve through the
    -- staged ball leaf; ball actors without a battler palette instance
    -- (capture throws, break-outs, recalls) draw these keys directly.
    local ballKey, ballFrameText = key:match("^battle%-ball:([%w_]+):(%d+)$")
    local opening = false
    if ballKey == nil then
      ballKey, ballFrameText = key:match("^battle%-ball%-open:([%w_]+):(%d+)$")
      opening = ballKey ~= nil
    end
    if ballKey ~= nil then
      local selectorKey = "ball:" .. ballKey
      local entry = envelope._launchLeafRecords.battleBalls[selectorKey]
      local frames = nil
      if type(entry) == "table" then
        frames = opening and assert(entry.opening, "a staged ball carries its opening animation").frames or entry.frames
      end
      local frameIndex = assert(tonumber(ballFrameText), "battle ball drawable names a numeric frame") + 1
      local frame = type(frames) == "table" and frames[frameIndex] or nil
      if type(frame) ~= "table" or frame.drawableKey ~= key then
        return nil
      end
      local path = frame.image --[[@as string]]
      return resolveCatalogImage(envelope, graphics, images, failures, cacheFs, key, path)
    end
    -- The thrown safari projectiles are global-manifest frames, not
    -- leaf balls: like capture-throw cells they draw their staged
    -- frame directly once no battler palette instance owns them.
    local projectileKey, projectileClip, projectileFrameText = key:match("^safari%-projectile:(%a+):(%a+):(%d+)$")
    if projectileKey ~= nil then
      local projectileManifest = stagedManifest(envelope._manifest)
      local projectiles = type(projectileManifest) == "table" and projectileManifest.safariProjectiles or nil
      local record = type(projectiles) == "table" and projectiles[projectileKey] or nil
      local clip = type(record) == "table" and record[projectileClip] or nil
      local frames = type(clip) == "table" and clip.frames or nil
      local frameIndex = assert(tonumber(projectileFrameText), "safari projectile drawable names a numeric frame") + 1
      local frame = type(frames) == "table" and frames[frameIndex] or nil
      if type(frame) ~= "table" or frame.drawableKey ~= key then
        return nil
      end
      local path = frame.image --[[@as string]]
      return resolveCatalogImage(envelope, graphics, images, failures, cacheFs, key, path)
    end
    local particleBall, particleKind, particleTexture = key:match("^battle%-ball%-particle:([%w_]+):(%a+):(%d+)$")
    if
      particleBall ~= nil and (particleKind == "seal" or particleKind == "burst" or particleKind == "genericBurst")
    then
      local entry = envelope._launchLeafRecords.battleBalls["ball:" .. particleBall]
      local particles = type(entry) == "table" and entry.particles or nil
      local set = type(particles) == "table" and particles[particleKind] or nil
      local textureId = assert(tonumber(particleTexture), "ball particle drawable names a numeric texture")
      local path = nil
      local sampler = nil
      for _, texture in ipairs(type(set) == "table" and set.textures or {}) do
        if texture.id == textureId then
          path = texture.image
          sampler = texture.sampler
        end
      end
      if path == nil then
        return nil
      end
      return resolveCatalogImage(envelope, graphics, images, failures, cacheFs, key, path, sampler)
    end
    return nil
  end
  function services.release(key)
    -- Party page composites own two staged layer borrows behind
    -- suffixed sub-keys: releasing the page releases its layers.
    if tostring(key):match("^party:page/") ~= nil then
      returnPageLayers(tostring(key))
      envelope._imageFailures[key] = nil
    end
    -- Returned borrows rest resident under the shared owner until its own
    -- eviction: releasing forgets the borrow here so a later resolution
    -- borrows it again instead of drawing through a returned lease.
    local leases = envelope._leases --[[@as table<string, FieldBattlePresentation.PooledHandle>]]
    local pooled = leases[key]
    if pooled ~= nil then
      leases[key] = nil
      -- A pinned warm borrow stays envelope-owned across launches:
      -- the launch forgets it here without returning it, so the next
      -- launch reuses the same borrow instead of re-enrolling.
      if envelope._warmPinned[key] == nil then
        local pool = assert(envelope._pool, "pooled battle borrows return to the shared image owner")
        pool:release(pooled.lease)
      end
    end
    if key == "battle-background" and backgroundImage ~= nil and type(backgroundImage.release) == "function" then
      backgroundImage:release()
      backgroundImage = nil
      backgroundPixels = nil
    end
    if key == "battle-stripes" and stripeImage ~= nil and type(stripeImage.release) == "function" then
      stripeImage:release()
      stripeImage = nil
      stripePixels = nil
    end
    if key == "battle-faded-intro" and fadedIntroImage ~= nil and type(fadedIntroImage.release) == "function" then
      fadedIntroImage:release()
      fadedIntroImage = nil
      fadedIntroSource = nil
      fadedIntroPalette = nil
    end
    local staged = paletteStages[key]
    if staged ~= nil then
      local image = images[key]
      if image ~= nil and type(image.release) == "function" then
        image:release()
      end
      paletteStages[key] = nil
    end
    images[key] = nil
  end
  -- Demands one lazily staged battle effect through the borrowed
  -- selected-game host at the current generation: a ready worker answer
  -- is the readiness authority, and dependency payloads stay unread
  -- until the executed effect resolves them. Pending stays a bare false
  -- wait; worker failures are terminal with the effect key and cause.
  -- Without a host only the exact needed record is read, and an absent
  -- record fails instead of waiting. Nothing compiles or parses source
  -- here.
  function services.requestEffect(key)
    if type(key) ~= "string" or key == "" or key:find("/", 1, true) ~= nil then
      return nil, "unknown battle effect key: " .. tostring(key)
    end
    if envelope._disposed then
      return nil, "battle effect " .. key .. " is not staged: the presented battle envelope is disposed"
    end
    local host = envelope._derivedAssets
    local requestBattleEffect = type(host) == "table" and host.requestBattleEffect or nil
    if type(requestBattleEffect) == "function" then
      local ready, failure = requestBattleEffect(key, "required")
      if failure ~= nil then
        return nil, "battle effect " .. key .. " failed: " .. tostring(failure)
      end
      if ready ~= true then
        return false
      end
      return true
    end
    local ok, record = pcall(cacheFs.loadLua, cacheFs, BattlePresentationCache.effectPath(key))
    if not ok or type(record) ~= "table" then
      return nil, "battle effect " .. key .. " is not staged: no effect host to schedule it"
    end
    return true
  end
  -- Demands the single evolution presentation bundle through the
  -- selected-game host, but only once a committed evolution actually
  -- requires it: pending holds the committed result while the worker
  -- builds, and readiness loads the standalone record exactly once per
  -- launch. The record is cached for the launch; a missing leaf fails
  -- terminally naming the evolution bundle.
  function services.prepareEvolution()
    if envelope._disposed then
      return nil, "battle evolution is not staged: the presented battle envelope is disposed"
    end
    local stored = envelope._launchLeafRecords.evolution
    if stored ~= nil then
      return stored
    end
    local host = envelope._derivedAssets
    local requestEvolution = type(host) == "table" and host.requestBattleEvolution or nil
    if type(requestEvolution) ~= "function" then
      return nil, "battle evolution needs its selected evolution host"
    end
    local ok, ready, failure = pcall(requestEvolution, "required")
    if not ok then
      return nil, "battle evolution failed: " .. tostring(ready)
    end
    if failure ~= nil then
      return nil, "battle evolution failed: " .. tostring(failure)
    end
    if ready ~= true then
      return nil
    end
    local record, recordErr = BattlePresentationCache.loadEvolution(cacheFs)
    if record == nil then
      return nil, tostring(recordErr or "battle evolution is not staged")
    end
    envelope._launchLeafRecords.evolution = record
    return record
  end
  -- Loads the exact staged effect record once ready: schema and key
  -- identity validate through the shared cache loader. A missing
  -- record never fabricates a fallback effect.
  function services.loadEffect(key)
    if type(key) ~= "string" or key == "" or key:find("/", 1, true) ~= nil then
      return nil, "unknown battle effect key: " .. tostring(key)
    end
    if envelope._disposed then
      return nil, "battle effect " .. key .. " is not staged: the presented battle envelope is disposed"
    end
    return BattlePresentationCache.loadEffect(cacheFs, key)
  end
  -- Resolves one dependency of a loaded effect into a distinct semantic
  -- lease over the one live entry for its resource key. A resident entry
  -- whose staged identity (kind, payload path, content identity) matches
  -- answers without reading, evaluating, or uploading anything again; a
  -- conflicting descriptor never shares the entry. A miss loads the selected
  -- payload once, validates its required representation (exact texture
  -- dimensions and bytes, or a normalized record for other kinds), uploads a
  -- graphical texture, and publishes the entry only once fully usable.
  -- Headless composition validates the same data and answers handle-less
  -- leases. Failures are terminal naming effect, resource, and path.
  function services.resolveEffectResource(effect, resourceKey)
    if envelope._disposed then
      return nil, "battle effect resources are released: the presented battle envelope is disposed"
    end
    if type(effect) ~= "table" or type(effect.key) ~= "string" or effect.key == "" then
      return nil, "effect leases resolve from a loaded effect"
    end
    local effectKey = effect.key --[[@as string]]
    if type(resourceKey) ~= "string" or resourceKey == "" then
      return nil, "unknown battle effect resource " .. tostring(resourceKey) .. " for effect " .. effectKey
    end
    local resources = effect.resources
    local descriptor = type(resources) == "table" and resources[resourceKey] or nil
    if type(descriptor) ~= "table" then
      return nil, "unknown battle effect resource " .. tostring(resourceKey) .. " for effect " .. effectKey
    end
    local path = descriptor.payload
    if type(path) ~= "string" or path == "" then
      return nil, "battle effect resource " .. tostring(resourceKey) .. " is not staged for effect " .. effectKey
    end
    local texture = descriptor.kind == "texture"
    local entry = liveEffects[resourceKey]
    if entry ~= nil then
      if
        entry.kind ~= descriptor.kind
        or entry.payloadPath ~= path
        or entry.contentIdentity ~= descriptor.contentIdentity
      then
        return nil,
          "battle effect resource "
            .. resourceKey
            .. " for effect "
            .. effectKey
            .. " conflicts with its live staged identity: "
            .. tostring(path)
      end
    else
      local payload = cacheFs:loadLua(path)
      if texture then
        if not exactEffectTexture(payload) then
          return nil,
            "battle effect image "
              .. resourceKey
              .. " failed for effect "
              .. effectKey
              .. ": "
              .. path
              .. ": staged texture has no exact dimensions and bytes"
        end
      elseif type(payload) ~= "table" then
        return nil,
          "battle effect resource "
            .. resourceKey
            .. " failed for effect "
            .. effectKey
            .. ": "
            .. path
            .. ": staged payload is not a normalized record"
      end
      local normalized = payload --[[@as table<string, unknown>]]
      local handle = nil
      if texture and graphics ~= nil then
        local uploaded, failure = uploadEffectTexture(graphics, effectKey, resourceKey, path, normalized)
        if uploaded == nil then
          return nil, assert(failure, "effect upload failures carry their reason")
        end
        handle = uploaded
      end
      entry = {
        kind = descriptor.kind --[[@as string]],
        payloadPath = path,
        contentIdentity = descriptor.contentIdentity,
        payload = normalized,
        handle = handle,
        leases = {},
        count = 0,
      }
      liveEffects[resourceKey] = entry
      if handle ~= nil then
        images[resourceKey] = handle
      end
    end
    local lease
    if texture then
      lease = {
        key = resourceKey,
        kind = "texture",
        width = entry.payload.width,
        height = entry.payload.height,
        rgba8888 = entry.payload.rgba8888,
        payload = path,
        contentIdentity = descriptor.contentIdentity,
        handle = entry.handle,
      }
    else
      lease = {
        key = resourceKey,
        kind = descriptor.kind,
        payloadPath = path,
        contentIdentity = descriptor.contentIdentity,
        data = entry.payload,
      }
    end
    entry.leases[lease] = true
    entry.count = entry.count + 1
    return lease
  end
  -- Returns one semantic lease by identity: exactly that borrow leaves its
  -- live entry and drops its payload and image references, and the last
  -- return forgets the entry and its drawable projection, then releases
  -- the entry's image exactly once. A lease the entry does not hold
  -- (unknown or already returned) is refused without touching anyone
  -- else's borrow.
  function services.releaseEffectResource(lease)
    if type(lease) ~= "table" or type(lease.key) ~= "string" or lease.key == "" then
      return nil, "effect releases name their lease"
    end
    local resourceKey = lease.key --[[@as string]]
    local entry = liveEffects[resourceKey]
    if entry == nil or entry.leases[lease] == nil then
      return nil, "effect lease " .. resourceKey .. " is not held"
    end
    entry.leases[lease] = nil
    entry.count = entry.count - 1
    lease.handle = nil
    lease.rgba8888 = nil
    lease.data = nil
    if entry.count == 0 then
      liveEffects[resourceKey] = nil
      local handle = entry.handle
      if handle ~= nil then
        if images[resourceKey] == handle then
          images[resourceKey] = nil
        end
        handle:release()
      end
    end
    return true
  end
  -- Projects the named sequence symbols of one loaded effect onto their
  -- distinct sound banks through the selected audio index, parsed once per
  -- envelope. Required effect sound is strict: an unresolvable declared
  -- sequence or bank fails naming the effect and symbol instead of
  -- reporting an empty set.
  function services.effectSoundBanks(effectKey, symbols)
    assert(type(symbols) == "table", "effect sound projection takes its sequence symbols")
    local index, indexErr = stagedDoc(envelope, AudioCache.indexPath())
    if type(index) ~= "table" then
      return nil, "battle effect " .. tostring(effectKey) .. " has no staged audio index: " .. tostring(indexErr)
    end
    local sequences = index.sequences --[[@as table<integer, table<string, unknown>>?]]
    local bySymbol = index.sequenceBySymbol --[[@as table<string, integer>?]]
    local banks, seen = {}, {} ---@type integer[], table<integer, boolean>
    for _, symbol in ipairs(symbols) do
      local id = type(bySymbol) == "table" and bySymbol[symbol] or nil
      local entry = type(id) == "number" and type(sequences) == "table" and sequences[id] or nil
      local bank = type(entry) == "table" and entry.bankId or nil
      if type(bank) ~= "number" then
        return nil, "battle effect " .. tostring(effectKey) .. " sound " .. tostring(symbol) .. " has no staged bank"
      end
      if not seen[bank] then
        seen[bank] = true
        banks[#banks + 1] = bank
      end
    end
    table.sort(banks)
    return banks
  end
  -- Stages one effect sound bank for the current launch: the derived bank
  -- closure first, then the required selected sample sources retained
  -- through the launch audio owner. Pending answers false without voicing;
  -- a terminal bank or sample failure answers its cause. Audio owners
  -- without the required-source contract keep derived-bank readiness,
  -- exactly like the battle music gate.
  function services.requireEffectBank(bankId)
    assert(type(bankId) == "number" and bankId % 1 == 0, "effect sound banks are numeric identities")
    if envelope._disposed then
      return nil, "battle effect sound bank " .. bankId .. " is not staged: the presented battle envelope is disposed"
    end
    local staged, failure = checkAudioBanks(envelope, { audio = { banks = { bankId }, cries = {} } })
    if staged ~= true then
      return staged, failure
    end
    local descriptor = envelope._descriptor
    local audio = descriptor ~= nil and descriptor.audio or nil
    local requireSources = type(audio) == "table" and audio.requireBattleBankSources or nil
    if type(requireSources) ~= "function" then
      return true
    end
    envelope._effectBankIds[bankId] = true
    local ok, ready, sourceFailure = pcall(requireSources, audio, bankId)
    if not ok then
      return nil, tostring(ready)
    end
    if sourceFailure ~= nil then
      return nil, tostring(sourceFailure)
    end
    return ready == true
  end
  -- Returns one effect sound bank the launch no longer needs. Banks the
  -- battle music or demanded cries also hold stay retained for their own
  -- launch-long lifetime and return at the launch drop instead.
  function services.releaseEffectBank(bankId)
    if not envelope._effectBankIds[bankId] then
      return
    end
    envelope._effectBankIds[bankId] = nil
    for _, held in ipairs({ envelope._musicBankIds or {}, envelope._cryBankIds or {} }) do
      for _, launchBank in ipairs(held) do
        if launchBank == bankId then
          return
        end
      end
    end
    local descriptor = envelope._descriptor
    local audio = descriptor ~= nil and descriptor.audio or nil
    local releaseSources = type(audio) == "table" and audio.releaseBattleBankSources or nil
    if type(releaseSources) == "function" then
      pcall(releaseSources, audio, bankId)
    end
  end
  return services
end

-- Advances idle speculation for one predicted scene without blocking the
-- field: near-urgency semantic demand, bounded prefetch tickets, and at
-- most one pool adoption per granted GPU allowance. Answers whether this
-- call consumed the one shared idle realization, plus an attributable
-- failure naming scene, key, and path. Settles quietly when prerequisites
-- are missing or the group reads fully warm; never raises into the field
-- update. Never enrolls synchronous borrows: tickets request and poll
-- explicitly, and adoption publishes the canonical warm-pin record.
---@param sceneKey string predicted scene key under warming
---@param gpuAllowance integer 1 when the shared idle slot is still free, 0 otherwise
---@return boolean usedGpu true once a ready image pair was adopted
---@return string? failure attributable idle diagnostic, nil when quiet
function FieldBattlePresentation:advanceWarmup(sceneKey, gpuAllowance)
  local ok, used, failure = pcall(FieldBattlePresentation._advanceWarmupInner, self, sceneKey, gpuAllowance)
  if ok then
    if failure ~= nil then
      self._warmFailure = failure
    end
    return used == true, failure
  end
  local cause = "battle warmup " .. tostring(sceneKey) .. " failed: " .. tostring(used)
  self._warmFailure = cause
  return false, cause
end

local function failWarmPlan(self, sceneKey, suffix)
  local cause = "battle warmup " .. sceneKey .. suffix
  self._warmPlanFailure = cause
  return nil, cause
end

local function dropWarmTicket(self, token)
  for position, ticket in ipairs(self._warmTickets) do
    if ticket.token == token then
      table.remove(self._warmTickets, position)
      break
    end
  end
end

local function warmupPreconditions(self, sceneKey)
  if self._disposed then
    return false, nil
  end
  if self._launchId ~= nil then
    return false, nil
  end
  local pool = self._pool
  if self._graphics == nil or pool == nil then
    return false, nil
  end
  if type(sceneKey) ~= "string" or BattlePresentationCache.parseSceneKey(sceneKey) == nil then
    return false, nil
  end
  local host = self._derivedAssets
  if type(host) ~= "table" then
    return false, nil
  end
  local requestPresentation = host.requestBattlePresentation
  local requestScene = host.requestBattleScene
  if type(requestPresentation) ~= "function" or type(requestScene) ~= "function" then
    return false, nil
  end
  return requestPresentation, requestScene
end

local function warmupFastSettled(self, sceneKey)
  -- A settled scene idles without touching derived hosts or staged
  -- documents: the desired key, staged BG3 record, empty ticket ledger,
  -- complete scene group, and every fixed pin with its recorded path
  -- already prove readiness from inexpensive in-memory state.
  if
    self._warmDesired == sceneKey
    and self._warmBg3Key == sceneKey
    and type(self._warmBg3) == "table"
    and self._warmBg3Request == nil
    and #self._warmTickets == 0
  then
    local settledFast = warmGroupComplete(self, sceneKey)
    if settledFast then
      for _, groupKey in ipairs(warmSceneKeys(self, sceneKey)) do
        if self._warmPinned[groupKey] == nil or self._warmPaths[groupKey] == nil then
          settledFast = false
          break
        end
      end
    end
    if settledFast then
      for fixedKey in pairs(WARM_PINNED_KEYS) do
        if self._warmPinned[fixedKey] == nil or self._warmPaths[fixedKey] == nil then
          settledFast = false
          break
        end
      end
    end
    if settledFast then
      return true
    end
  end
  return false
end

local function requestWarmDemands(self, sceneKey, requestPresentation, requestScene)
  -- Semantic demand stays below the foreground: near compilation only,
  -- and a pending source waits without touching missing files.
  local okPresentation, readyPresentation, failurePresentation = pcall(requestPresentation, "near")
  if not okPresentation then
    return failWarmPlan(self, sceneKey, " presentation demand failed: " .. tostring(readyPresentation))
  end
  if failurePresentation ~= nil then
    return failWarmPlan(self, sceneKey, " presentation demand failed: " .. tostring(failurePresentation))
  end
  if readyPresentation ~= true then
    return false, nil
  end
  local okScene, readyScene, failureScene = pcall(requestScene, sceneKey, "near")
  if not okScene then
    return failWarmPlan(self, sceneKey, " scene demand failed: " .. tostring(readyScene))
  end
  if failureScene ~= nil then
    return failWarmPlan(self, sceneKey, " scene demand failed: " .. tostring(failureScene))
  end
  if readyScene ~= true then
    return false, nil
  end
  return true
end

---@param self FieldBattlePresentation
---@param sceneKey string predicted scene key under warming
---@return { sceneKey: string, record: BattlePresentationCache.SceneRecord, ordered: { key: string, path: string, sampler: table<string, string>? }[] }? validated plan
---@return string? failure latched cause when unready
local function buildWarmPlan(self, sceneKey)
  local plan = self._warmPlan
  if plan == nil then
    local stagedRecord, stagedRecordErr = BattlePresentationCache.loadScene(self._cacheFs, sceneKey)
    if stagedRecord == nil then
      return failWarmPlan(self, sceneKey, " scene is not staged: " .. tostring(stagedRecordErr))
    end
    local introLayer = stagedRecord.introLayer
    local terrainSprites = stagedRecord.terrainSprites
    if type(introLayer) ~= "table" or type(introLayer.image) ~= "string" or introLayer.image == "" then
      return failWarmPlan(self, sceneKey, " scene has no staged intro art")
    end
    if
      type(terrainSprites) ~= "table"
      or type(terrainSprites.player) ~= "table"
      or type(terrainSprites.player.image) ~= "string"
      or terrainSprites.player.image == ""
      or type(terrainSprites.foe) ~= "table"
      or type(terrainSprites.foe.image) ~= "string"
      or terrainSprites.foe.image == ""
    then
      return failWarmPlan(self, sceneKey, " scene has no staged terrain art")
    end
    -- The single verified envelope core is reused as-is; a pending
    -- global worker simply waits while a terminal core failure latches
    -- the speculative fault, never a per-frame reload.
    local staged, stagedErr = self:_verifiedManifest()
    if stagedErr ~= nil then
      return failWarmPlan(self, sceneKey, " presentation failed: " .. tostring(stagedErr))
    end
    if staged == nil then
      return failWarmPlan(self, sceneKey, " presentation is not staged")
    end
    local grouped = {} ---@type { key: string, path: string, sampler: table<string, string>? }[]
    local particles = registerParticleEntries(self, sceneKey, stagedRecord)
    local groupKeys = warmSceneKeys(self, sceneKey)
    grouped[#grouped + 1] = { key = groupKeys[1], path = BattlePresentationCache.sceneImagePath(sceneKey) }
    grouped[#grouped + 1] = { key = groupKeys[2], path = introLayer.image }
    grouped[#grouped + 1] = { key = groupKeys[3], path = terrainSprites.player.image }
    grouped[#grouped + 1] = { key = groupKeys[4], path = terrainSprites.foe.image }
    for _, entry in ipairs(particles) do
      grouped[#grouped + 1] = { key = entry.key, path = entry.path, sampler = entry.sampler }
    end
    local planned = {} ---@type { key: string, path: string, sampler: table<string, string>? }[]
    for _, entry in ipairs(grouped) do
      planned[#planned + 1] = entry
    end
    local fixedKeys = {} ---@type string[]
    for fixedKey in pairs(WARM_PINNED_KEYS) do
      fixedKeys[#fixedKeys + 1] = fixedKey
    end
    table.sort(fixedKeys)
    for _, fixedKey in ipairs(fixedKeys) do
      local artPath = stagedArtPath(staged, fixedKey)
      if type(artPath) ~= "string" or artPath == "" then
        return failWarmPlan(self, sceneKey, " fixed art is not staged: " .. fixedKey)
      end
      planned[#planned + 1] = { key = fixedKey, path = artPath }
    end
    -- The plan publishes only after every entry validated: a partial
    -- failure above leaves no usable memo behind.
    plan = { sceneKey = sceneKey, record = stagedRecord, ordered = planned }
    self._warmPlan = plan
  end
  return plan
end

local function stageWarmBg3(self, sceneKey, record)
  -- A pending replacement keeps the preceding usable record until its
  -- character source and metadata are both ready.
  if self._warmBg3Key == sceneKey then
    return true
  end
  if self._warmBg3Metadata == nil then
    local layers = record.layers
    local layer = type(layers) == "table" and layers[1] or nil
    local charactersEntry = type(layer) == "table" and layer.characters or nil
    local mapEntry = type(layer) == "table" and layer.map or nil
    local paletteEntry = type(layer) == "table" and layer.palette or nil
    if type(charactersEntry) ~= "table" or type(mapEntry) ~= "table" or type(paletteEntry) ~= "table" then
      return failWarmPlan(self, sceneKey, " BG3 source paths are not staged")
    end
    if charactersEntry.format ~= "indexed8" then
      return failWarmPlan(self, sceneKey, " BG3 keeps the staged 8bpp character format")
    end
    local charactersPath = charactersEntry.path
    local mapPath = mapEntry.path
    local palettePath = paletteEntry.path
    if type(charactersPath) ~= "string" or type(mapPath) ~= "string" or type(palettePath) ~= "string" then
      return failWarmPlan(self, sceneKey, " BG3 source paths are not staged")
    end
    local map = self._cacheFs:loadLua(mapPath)
    local palette = self._cacheFs:loadLua(palettePath)
    if type(map) ~= "table" or type(palette) ~= "table" then
      return failWarmPlan(self, sceneKey, " BG3 payload is not staged")
    end
    local requested, request = pcall(requestBattleSource, self, charactersPath, "prefetch")
    if not requested then
      return failWarmPlan(self, sceneKey, " BG3 characters could not be requested: " .. tostring(request))
    end
    self._warmBg3Request = request --[[@as FieldBattlePresentation.SourceRequest]]
    self._warmBg3Metadata = { map = map, palette = palette }
  end
  local ready, characters, sourceFailure = pollBattleSource(assert(self._warmBg3Request))
  if sourceFailure ~= nil then
    cancelBattleSource(self._warmBg3Request)
    self._warmBg3Request = nil
    self._warmBg3Metadata = nil
    return failWarmPlan(self, sceneKey, " BG3 characters: " .. sourceFailure)
  end
  if not ready then
    return false, nil
  end
  if type(characters) ~= "string" then
    return failWarmPlan(self, sceneKey, " BG3 payload is not staged")
  end
  local metadata = assert(self._warmBg3Metadata, "ready BG3 characters keep their metadata")
  self._warmBg3 = {
    sceneKey = sceneKey,
    characters = characters,
    map = metadata.map,
    palette = metadata.palette,
  }
  self._warmBg3Key = sceneKey
  self._warmBg3Request = nil
  self._warmBg3Metadata = nil
  return true
end

local function warmupGroupSettled(self, sceneKey, ordered)
  local settled = self._warmBg3Key == sceneKey
  if settled then
    for _, entry in ipairs(ordered) do
      if
        self._warmPinned[entry.key] == nil
        or self._warmPaths[entry.key] ~= entry.path
        or not sameSampler(self._warmSamplers[entry.key], entry.sampler or POOLED_SAMPLER)
      then
        settled = false
        break
      end
    end
  end

  return settled
end

local function pollWarmTickets(self, sceneKey, pool)
  local readyTicket = nil ---@type { key: string, path: string, sampler: table<string, string>?, token: integer }?
  local index = 1
  while index <= #self._warmTickets do
    local ticket = self._warmTickets[index]
    local okPoll, status, cause = pcall(pool.poll, pool, ticket.token)
    if okPoll and status == "ready" then
      if readyTicket == nil then
        readyTicket = ticket
      end
      index = index + 1
    elseif okPoll and status == "pending" then
      index = index + 1
    else
      cancelWarmTicketToken(self, ticket.token)
      table.remove(self._warmTickets, index)
      local reason = okPoll and tostring(cause) or tostring(status)
      self._warmFailed[ticket.path] = reason
      return nil,
        "battle warmup " .. sceneKey .. " image " .. ticket.key .. " upload failed: " .. ticket.path .. ": " .. reason
    end
  end
  return readyTicket, nil
end

local function adoptWarmTicket(self, sceneKey, pool, readyTicket)
  -- One pool adoption per granted allowance: the source and palette
  -- pair behind the ticket counts as the single operation.
  local ticketKey, ticketPath, ticketToken = readyTicket.key, readyTicket.path, readyTicket.token
  local okAcquire, lease = pcall(pool.acquire, pool, ticketToken)
  if not okAcquire or type(lease) ~= "table" or lease.image == nil then
    cancelWarmTicketToken(self, ticketToken)
    dropWarmTicket(self, ticketToken)
    local reason = okAcquire and "empty image lease" or tostring(lease)
    self._warmFailed[ticketPath] = reason
    return false,
      "battle warmup " .. sceneKey .. " image " .. ticketKey .. " upload failed: " .. ticketPath .. ": " .. reason
  end
  dropWarmTicket(self, ticketToken)
  self._warmPinned[ticketKey] = { lease = lease, handle = lease }
  self._warmPaths[ticketKey] = ticketPath
  self._warmSamplers[ticketKey] = readyTicket.sampler or POOLED_SAMPLER
  if warmGroupComplete(self, sceneKey) then
    retireWarmGroups(self, sceneKey)
  end
  return true
end

---@param sceneKey string predicted scene key under warming
---@param gpuAllowance integer shared idle realization allowance
---@return boolean usedGpu
---@return string? failure
function FieldBattlePresentation._advanceWarmupInner(self, sceneKey, gpuAllowance)
  local requestPresentation, requestScene = warmupPreconditions(self, sceneKey)
  if requestPresentation == nil then
    return false, nil
  end
  local allowance = (type(gpuAllowance) == "number" and gpuAllowance >= 1) and 1 or 0
  local pool = self._pool
  assert(pool ~= nil, "warmup preconditions stage the shared pool")
  if self._warmTickets == nil then
    self._warmTickets = {}
  end
  if self._warmPaths == nil then
    self._warmPaths = {}
  end
  if self._warmSamplers == nil then
    self._warmSamplers = {}
  end
  if self._warmDesired ~= sceneKey then
    cancelWarmTickets(self)
    retireIncompleteWarmGroups(self)
    self._warmDesired = sceneKey
    self._warmFailed = {}
    self._warmPlan = nil
    self._warmPlanFailure = nil
  end
  if self._warmFailed == nil then
    self._warmFailed = {}
  end
  if warmupFastSettled(self, sceneKey) then
    return false, nil
  end
  if self._warmPlanFailure ~= nil or next(self._warmFailed) ~= nil then
    return false, nil
  end
  local demandsOk, demandErr = requestWarmDemands(self, sceneKey, requestPresentation, requestScene)
  if not demandsOk then
    return false, demandErr
  end
  local plan, planErr = buildWarmPlan(self, sceneKey)
  if plan == nil then
    return false, planErr
  end
  local record = plan.record
  local ordered = plan.ordered
  local ticketed = {} ---@type table<string, boolean>
  for _, ticket in ipairs(self._warmTickets) do
    ticketed[ticket.key] = true
  end
  local stagedOk, stageErr = stageWarmBg3(self, sceneKey, record)
  if not stagedOk then
    return false, stageErr
  end
  enrollWarmEntries(self, pool, ordered, ticketed)
  if warmupGroupSettled(self, sceneKey, ordered) then
    return false, nil
  end
  local readyTicket, ticketErr = pollWarmTickets(self, sceneKey, pool)
  if ticketErr ~= nil then
    return false, ticketErr
  end
  if allowance < 1 or readyTicket == nil then
    return false, nil
  end
  local adopted, adoptErr = adoptWarmTicket(self, sceneKey, pool, readyTicket)
  if not adopted then
    return false, adoptErr
  end
  return true, nil
end

-- The bindable per-launch factory: each descriptor admits one launch and
-- returns one fresh five-operation port. Descriptor-only composition keeps
-- its synchronous screen; a launch with a scene scheduler behind it gets
-- a pending facade that stays unacknowledged until the scheduled scene
-- and its staged companion manifest publish, then builds exactly one
-- production screen behind the same port. Admission failures raise;
-- operational build failures report through the host once.
---@return fun(descriptor: table<string, unknown>): table<string, unknown>
function FieldBattlePresentation:factory()
  local envelope = self
  local function buildPort(descriptor)
    return envelope:_admitLaunch(descriptor)
  end
  return buildPort
end

-- Resolves sequence symbols to their bank identities through the staged
-- audio index. A cold or unstaged index resolves nothing.
---@param cacheFs table<string, unknown> versioned derived cache behind the index
---@param symbols string[] sequence symbols under resolution
---@return integer[] bank identities in ascending order
local function sequenceBanks(cacheFs, symbols)
  local ok, index = pcall(function()
    return cacheFs:loadLua(AudioCache.indexPath())
  end)
  if not ok or type(index) ~= "table" then
    return {}
  end
  local sequences = index.sequences --[[@as table<integer, table<string, unknown>>?]]
  local bySymbol = index.sequenceBySymbol --[[@as table<string, integer>?]]
  if type(sequences) ~= "table" or type(bySymbol) ~= "table" then
    return {}
  end
  local banks, seen = {}, {}
  for _, symbol in ipairs(symbols) do
    local id = bySymbol[symbol]
    local entry = type(id) == "number" and sequences[id] or nil
    local bank = type(entry) == "table" and entry.bankId or nil
    if type(bank) == "number" and not seen[bank] then
      seen[bank] = true
      banks[#banks + 1] = bank
    end
  end
  table.sort(banks)
  return banks
end

-- Leases the asset holder behind one menu-opened evolution scene over this
-- envelope's preparation services and verified core. The scene owns the
-- holder and disposes it exactly once.
---@param sceneId string unique scene identity behind demands and failures
---@return FieldEvolutionAssets
function FieldBattlePresentation:evolutionAssets(sceneId)
  assert(not self._disposed, "the presented battle envelope is disposed")
  local envelope = self
  local function verifiedManifest()
    return envelope:_verifiedManifest()
  end
  local function audioBanks()
    return sequenceBanks(envelope._cacheFs, EvolutionScenePresenter.AUDIO_SEQUENCES)
  end
  return FieldEvolutionAssets.new({
    services = self._services,
    verifiedManifest = verifiedManifest,
    audioBanks = audioBanks,
    sceneId = sceneId,
  })
end

-- Admits one launch behind its identity: validates the descriptor shape
-- and its scene naming, opens cover and music bookkeeping, and either
-- builds the descriptor screen at once or hands out the pending facade
-- that the fixed update completes. Concurrent launches fail at
-- admission; the launch owns one launch at a time.
---@param descriptor table<string, unknown> detached launch descriptor from the runtime
---@return table<string, unknown>? fresh five-operation port behind the launch, nil once the build fails loudly
function FieldBattlePresentation:_admitLaunch(descriptor)
  assert(type(descriptor) == "table", "presentation factories take a launch descriptor")
  assert(
    type(descriptor.launchId) == "string" and descriptor.launchId ~= "",
    "presentation factories take the launch identity"
  )
  assert(type(descriptor.environment) == "table", "presentation factories take the launch environment")
  assert(not self._disposed, "the presented battle envelope is disposed")
  assert(self._launchId == nil, "the envelope owns one launch at a time")
  local environment = descriptor.environment --[[@as table<string, unknown>]]
  local sceneKey = environment.sceneKey
  assert(type(sceneKey) == "string" and sceneKey ~= "", "launch environments resolve their scene identity")
  assert(BattlePresentationCache.parseSceneKey(sceneKey) ~= nil, "unknown battle scene key: " .. tostring(sceneKey))
  -- The frozen launch factor defaults to the historical single rate for
  -- hand-built descriptors; a malformed present value fails admission
  -- instead of guessing a rate.
  local launchSpeed = descriptor.battleSpeed
  if launchSpeed == nil then
    launchSpeed = 1
  end
  assert(
    launchSpeed == 1 or launchSpeed == 2 or launchSpeed == 4,
    "presented battle launches carry their presentation speed"
  )
  self._launchId = descriptor.launchId
  self._descriptor = descriptor
  self._battleSpeed = launchSpeed
  self._pendingFailed = false
  self._enrolledUploads = {}
  self._launchManifest = nil
  self._launchLeafRecords = { trainerPictures = {}, battleBalls = {}, evolution = nil }
  assert(next(self._pendingUploads) == nil, "a launch never inherits pre-enrolled upload tickets")
  self._pendingBuild = false
  self._portDisposed = false
  self._screen = nil
  self._innerPort = nil
  self._lastStatus = nil
  self._cover = 0
  self._accumulator = 0
  self._revealingBattle = false
  self._entrySourceVisible = false
  -- A prior launch's comparison child releases exactly once at
  -- admission; clearing the slot alone would leak its lease.
  self:_disposeContestChild()
  self._musicStarted = false
  self._musicNote = nil
  self._musicBankIds = nil
  self._cryBankIds = nil
  self._musicRole = descriptor.musicRole
  self._resultMusicPlayed = false
  self._transition = nil
  self._transitionCapture = nil
  self._transitionCaptureSpare = nil
  self._transitionFailed = false
  self:_startTransition(descriptor)
  -- Enroll the scene image on the shared owner while the transition
  -- and the required scene demand still run: the worker decodes
  -- concurrently instead of serializing behind the build, and the
  -- drawable takes over this ticket instead of requesting again. No
  -- draw happens here; the ticket is cancelled with the launch when the
  -- build never needs it.
  -- An accepted launch preempts speculation: pending warm tickets
  -- cancel while adopted warm pins stay for exact-key reuse.
  cancelWarmTickets(self)
  assert(self._pendingSceneImage == nil, "a launch never inherits a staged scene ticket")
  local pool = self._pool
  if pool ~= nil then
    local imagePath = BattlePresentationCache.sceneImagePath(sceneKey)
    self._pendingSceneImage = { path = imagePath, token = pool:request(imagePath, POOLED_SAMPLER, "demand") }
  end
  -- The launch closure enrolls at required urgency before any tick runs
  -- so the worker builds throughout the transition: never raises, so a
  -- hostile host cannot fail admission through speculation.
  self:_preseedLaunchDemands(descriptor)
  local derived = self._derivedAssets
  local scheduled = self._graphics ~= nil
    and type(derived) == "table"
    and type(derived.requestBattleScene) == "function"
  if not scheduled then
    -- A directly built screen can still fail against an unstaged
    -- manifest: like the deferred completion below, the first failure
    -- reports once with its launch context instead of escaping as a
    -- host error, and admission hands back no port.
    local okBuild, constructed = pcall(function()
      return self:_buildPort(descriptor)
    end)
    if not okBuild then
      self:_failPendingLaunch("battle scene " .. tostring(sceneKey) .. ": " .. tostring(constructed))
      return nil
    end
    self._port = constructed
    return constructed
  end
  self._pendingBuild = true
  local launchId = descriptor.launchId --[[@as string]]
  -- The scheduled port moves pending -> live -> disposed, with build
  -- failure latched separately in _pendingFailed. Disposal releases only
  -- screen-owned resources: the descriptor, cover, and host stay with
  -- the envelope until the host settles or tears down, so the return
  -- driver survives terminal disposal. Stale or disposed ports forward
  -- nothing and schedule nothing.
  local facade = {}
  local notified = false
  local function owned()
    if self._portDisposed then
      return nil
    end
    if self._launchId ~= launchId or self._descriptor == nil then
      return nil
    end
    return self._innerPort
  end
  -- Reports one port-operation failure with its launch and operation
  -- context instead of silently degrading to not-ready. The first
  -- report wins; the coordinator collapses any later screen report for
  -- the same launch the same way, so the original cause survives.
  local function reportOpFailure(op, err)
    if notified then
      return
    end
    notified = true
    local cause = op .. " failed for launch " .. tostring(launchId) .. ": " .. tostring(err)
    local host = descriptor.host --[[@as table<string, unknown>]]
    if host ~= nil and type(host.notify) == "function" then
      local _, _ = pcall(host.notify, "screen-failed", cause)
    end
  end
  function facade.enter(plan)
    local inner = owned()
    if inner == nil then
      return false
    end
    local ok, acknowledged = pcall(inner.enter, plan)
    if not ok then
      reportOpFailure("enter", acknowledged)
      return false
    end
    return acknowledged == true
  end
  function facade.present(packet)
    local inner = owned()
    if inner == nil then
      return
    end
    local ok, err = pcall(inner.present, packet)
    if not ok then
      reportOpFailure("present", err)
    end
  end
  function facade.ready()
    local inner = owned()
    if inner == nil then
      return false
    end
    local ok, interactive = pcall(inner.ready)
    if not ok then
      reportOpFailure("ready", interactive)
      return false
    end
    return interactive == true
  end
  function facade.leave(plan)
    local inner = owned()
    if inner == nil then
      return false
    end
    local ok, acknowledged = pcall(inner.leave, plan)
    if not ok then
      reportOpFailure("leave", acknowledged)
      return false
    end
    return acknowledged == true
  end
  function facade.openCompletion(intent)
    local inner = owned()
    if inner == nil then
      return false
    end
    local ok, accepted = pcall(inner.openCompletion, intent)
    if not ok then
      reportOpFailure("openCompletion", accepted)
      return false
    end
    return accepted == true
  end
  function facade.takeCompletion()
    local inner = owned()
    if inner == nil then
      return nil
    end
    local ok, result = pcall(inner.takeCompletion)
    if not ok then
      reportOpFailure("takeCompletion", result)
      return nil
    end
    return result
  end
  function facade.dispose()
    if self._launchId ~= launchId then
      return
    end
    if self._portDisposed then
      return
    end
    -- A pending disposal cancels its screen build while a live disposal
    -- releases the live screen once; both retain the outer descriptor,
    -- cover, and host for the continuing return. The outer launch is
    -- forgotten only when the host settles or the envelope tears down.
    self._portDisposed = true
    self._pendingBuild = false
    local screen = self._screen
    self._screen = nil
    self._innerPort = nil
    self._animationRngState = nil
    if screen ~= nil then
      local _, _ = pcall(function()
        return screen:dispose()
      end)
    end
  end
  self._port = facade
  return facade
end

-- Builds the single production screen for a pending launch once its
-- scheduled scene published: reloads the current companion manifest,
-- requires its staged mark and the exact demanded scene, then
-- constructs through the one construction site. Pending answers build
-- nothing; terminal answers report once and keep the launch covered
-- until the field drains it. Runs before the host advance on the same
-- fixed tick, never from inside a port callback.
function FieldBattlePresentation:_pollPendingScreen()
  -- Fresh observation every tick: only the required scene demand pending
  -- below re-arms the gate. Cover, transition, music, and background
  -- prefetch never count.
  self._perfWaitScene = nil
  if self._disposed then
    return
  end
  if self._graphics == nil then
    return
  end
  local descriptor = self._descriptor
  if self._launchId == nil or type(descriptor) ~= "table" then
    return
  end
  -- A disposed or settled port never publishes: disposal cancels the
  -- pending build and terminal teardown already released the screen, so
  -- a late worker answer builds nothing for either.
  if self._portDisposed then
    return
  end
  if self._screen ~= nil or self._innerPort ~= nil then
    return
  end
  if self._pendingFailed or not self._pendingBuild then
    return
  end
  -- The host settlement is observed before any build, exactly as the
  -- cover step observes it before any advance: a worker answer that
  -- arrives after the host settled or tore down builds no screen for
  -- the dead launch, and the launch drains here instead of lingering
  -- until the next accepted tick.
  local host = descriptor.host
  if host == nil then
    self:_dropLaunch()
    return
  end
  if type(host.status) == "function" then
    local okStatus, status = pcall(function()
      return host.status()
    end)
    local phase = type(status) == "table" and status.phase or nil
    if not okStatus or status == nil or phase == "failed" or phase == "complete" then
      self:_dropLaunch()
      return
    end
  end
  local environment = descriptor.environment --[[@as table<string, unknown>]]
  local sceneKey = type(environment) == "table" and environment.sceneKey or nil
  if type(sceneKey) ~= "string" or sceneKey == "" then
    self:_failPendingLaunch("launch environments resolve their scene identity")
    return
  end
  local derived = self._derivedAssets
  local requestScene = type(derived) == "table" and derived.requestBattleScene or nil
  if type(requestScene) == "function" then
    local ok, ready, failure = pcall(requestScene, sceneKey, "required")
    if not ok then
      self:_failPendingLaunch("battle scene " .. tostring(sceneKey) .. ": " .. tostring(ready))
      return
    end
    if failure ~= nil then
      self:_failPendingLaunch("battle scene " .. tostring(sceneKey) .. ": " .. tostring(failure))
      return
    end
    if ready ~= true then
      self._perfWaitScene = true
      return
    end
  end
  local manifest, manifestErr = self:_verifiedManifest()
  if manifestErr ~= nil then
    self:_failPendingLaunch("battle scene " .. tostring(sceneKey) .. ": " .. tostring(manifestErr))
    return
  end
  if manifest == nil then
    if type(requestScene) ~= "function" then
      self:_failPendingLaunch("battle scene " .. tostring(sceneKey) .. ": no scene demand host to schedule it")
    else
      self:_failPendingLaunch(
        "battle scene " .. tostring(sceneKey) .. ": the staged battle presentation is unavailable"
      )
    end
    return
  end
  if not inventoriesScene(manifest, sceneKey) then
    self:_failPendingLaunch("launch scene is outside the presentation inventory: " .. tostring(sceneKey))
    return
  end
  local okBuild, innerOrErr = pcall(function()
    return self:_buildPort(descriptor)
  end)
  self._pendingBuild = false
  if not okBuild then
    self._screen = nil
    self._innerPort = nil
    self:_failPendingLaunch("battle scene " .. tostring(sceneKey) .. ": " .. tostring(innerOrErr))
    return
  end
  self._innerPort = innerOrErr
end

-- Latches the first terminal failure for the launch and reports it
-- through the host exactly once. This latch owns every envelope-level
-- terminal report: pending build failures and battle-music failures
-- share it, so the first report wins with its launch context and any
-- later failure for the same launch collapses without a second host
-- report. The host faults the runtime with it on its next launch pump;
-- a disposed launch reports nothing late.
---@param reason string terminal failure context behind the report
function FieldBattlePresentation:_failPendingLaunch(reason)
  if self._pendingFailed then
    return
  end
  local descriptor = self._descriptor
  if self._launchId == nil or type(descriptor) ~= "table" then
    return
  end
  self._pendingFailed = true
  local host = descriptor.host --[[@as table<string, unknown>]]
  if host ~= nil and type(host.notify) == "function" then
    host.notify("screen-failed", reason)
  end
end

-- Adapts one launch behind the screen-owned one-argument cue sink.
-- A method-based production controller resolves `select` to the staged
-- interface role and `cry:<species>` to the numeric species cry; every
-- other role is an explicit failure with launch context. An injected
-- semantic sink (no cry voice of its own) passes through untouched for
-- the deliberate headless contract, never as a production fallback.
---@param launchId string owning launch identity behind failure context
---@return table<string, unknown> one-argument cue sink behind the screen
function FieldBattlePresentation:_screenAudioFor(launchId)
  local controller = self._screenAudio
  if type(controller.playCry) ~= "function" then
    return controller
  end
  local manifest = self._manifest
  local monCatalog = self._monCatalog
  local function play(role)
    assert(type(role) == "string" and role ~= "", "battle cues name their sound role")
    if role == "select" then
      local staged = stagedManifest(manifest)
      assert(staged ~= nil, "battle sound needs its staged select role for launch " .. launchId)
      return controller:play(staged.audioRoles.select)
    end
    local speciesKey = role:match("^cry:(.+)$")
    if speciesKey ~= nil then
      assert(monCatalog ~= nil, "battle cries need their mon catalog for launch " .. launchId)
      local facts = monCatalog:species(speciesKey)
      assert(
        type(facts) == "table" and type(facts.nativeId) == "number",
        "battle cries name a cataloged species for launch " .. launchId .. ": " .. tostring(role)
      )
      return controller:playCry(facts.nativeId, 0)
    end
    error("unknown battle sound role for launch " .. launchId .. ": " .. tostring(role), 0)
  end
  return { play = play }
end

-- Adapts the shared audio controller behind the narrow registration
-- audio seam: the card cries resolve their semantic species through the
-- mon catalog and forward the numeric voice, completion forwards the
-- true-when-finished query, and select plays the staged semantic role.
-- Capabilities validate when a registration actually uses them, so old
-- deliberate no-registration headless cue sinks keep composing; a
-- missing required capability fails explicitly, never as no-op audio.
---@param launchId string owning launch identity behind failure context
---@return table<string, unknown> registration audio adapter with dot-call operations
function FieldBattlePresentation:_registrationAudioFor(launchId)
  local controller = self._screenAudio
  local manifest = self._manifest
  local monCatalog = self._monCatalog
  local audio = {}
  function audio.playCry(speciesKey, pattern, form)
    assert(
      type(speciesKey) == "string" and speciesKey ~= "",
      "registration cries name their species for launch " .. launchId
    )
    assert(type(controller.playCry) == "function", "registration cries need their audio voice for launch " .. launchId)
    assert(monCatalog ~= nil, "registration cries need their mon catalog for launch " .. launchId)
    local facts = monCatalog:species(speciesKey)
    assert(
      type(facts) == "table" and type(facts.nativeId) == "number",
      "registration cries name a cataloged species for launch " .. launchId .. ": " .. tostring(speciesKey)
    )
    return controller:playCry(facts.nativeId, pattern, form)
  end
  function audio.isCryFinished()
    assert(
      type(controller.isCryFinished) == "function",
      "registration cries need their completion query for launch " .. launchId
    )
    return controller:isCryFinished()
  end
  function audio.select()
    assert(type(controller.play) == "function", "registration select needs its audio sink for launch " .. launchId)
    local staged = stagedManifest(manifest)
    assert(staged ~= nil, "registration sound needs its staged select role for launch " .. launchId)
    return controller:play(staged.audioRoles.select)
  end
  return audio
end

---@param descriptor table<string, unknown> admitted launch descriptor from the runtime
---@return table<string, unknown> fresh five-operation port behind a fresh screen
function FieldBattlePresentation:_buildPort(descriptor)
  assert(type(descriptor) == "table", "presentation factories take a launch descriptor")
  assert(
    type(descriptor.launchId) == "string" and descriptor.launchId ~= "",
    "presentation factories take the launch identity"
  )
  assert(type(descriptor.environment) == "table", "presentation factories take the launch environment")
  assert(not self._disposed, "the presented battle envelope is disposed")
  assert(self._launchId == descriptor.launchId, "the envelope builds only its admitted launch")
  assert(self._screen == nil, "the envelope builds one screen per launch")
  -- The detached visual launch seed is captured exactly once per launch
  -- admission, before deferred preparation can advance the live owner:
  -- frozen first-launch state cannot shift while resources prepare.
  if self._animationRngState == nil and type(self._captureAnimationRng) == "function" then
    local captured = self._captureAnimationRng()
    assert(
      type(captured) == "table" and type(captured.state) == "number",
      "the launch capture carries its detached generator state"
    )
    self._animationRngState = { state = math.floor(captured.state), calls = captured.calls or 0 }
  end
  local environment = descriptor.environment --[[@as table<string, unknown>]]
  local sceneKey = environment.sceneKey
  assert(type(sceneKey) == "string" and sceneKey ~= "", "launch environments resolve their scene identity")
  local core, coreErr = self:_verifiedManifest()
  assert(core ~= nil, coreErr or "a launched battle owns its verified core")
  assert(inventoriesScene(core, sceneKey), "launch scene is outside the presentation inventory: " .. tostring(sceneKey))
  -- One shallow per-launch view over the shared core: the screen binds
  -- the stable entry maps while the verified core stays immutable.
  local manifest = self:_newLaunchManifest()
  self._launchManifest = manifest
  local host = descriptor.host
  local function submit(reply)
    if host == nil then
      return false, { message = "the presented launch carries no host" }
    end
    return host.submit(reply)
  end
  -- The runtime open-request state behind prompts answered outside
  -- the screen menu: programmatic drivers answer through the runtime,
  -- and the screen releases its prompt only on a positive "closed".
  -- A host or status that cannot be read reports "unavailable", never
  -- a silent close.
  local function openRequest()
    if host == nil or host.status == nil then
      return "unavailable"
    end
    local ok, snapshot = pcall(host.status)
    if not ok or type(snapshot) ~= "table" then
      return "unavailable"
    end
    local state = snapshot.battleRequestState
    if state ~= "open" and state ~= "closed" then
      return "unavailable"
    end
    if state == "open" then
      local open = snapshot.battleRequest
      if type(open) ~= "table" or open.requestId == nil or open.epoch == nil or open.controller == nil then
        return "unavailable"
      end
    end
    return state, snapshot.battleRequest
  end
  local launchSpeed = descriptor.textSpeed or "mid"
  -- The production descriptor always carries the frozen scene snapshot;
  -- a hand-built descriptor without one keeps the historical always-on
  -- launch, matching the screen default below.
  local launchScene = descriptor.battleScene
  if launchScene == nil then
    launchScene = true
  end
  assert(type(launchScene) == "boolean", "presented battle launches carry the player scene choice")
  local envelope = self
  local function onResultMusic(word)
    return envelope:_startResultMusic(word)
  end
  local screenOpts = {
    launchId = descriptor.launchId,
    manifest = manifest,
    model = BattlePresentationModel,
    musicRole = self._musicRole,
    musicBanks = self:_audioBanks(),
    textSpeed = launchSpeed,
    battleSpeed = self._battleSpeed or 1,
    battleScene = launchScene,
    submit = submit,
    openRequest = openRequest,
    onResultMusic = onResultMusic,
    measureDisplay = self._measureDisplay,
    pokedex = resolvePokedexOwner(self._pokedex),
    registrationAudio = self:_registrationAudioFor(descriptor.launchId),
    assets = self._services,
    text = self._text,
    windows = self._windows,
    audio = self._screenAudio,
    itemCatalog = self._itemCatalog,
    monCatalog = self._monCatalog,
    bagCursor = self._bagCursor,
    monIconProvider = self._monIconProvider,
    battleMenus = self._battleMenus,
    summary = self._summary,
    namingProvider = self._namingProvider,
    splRandomState = self._splRandomState,
    hapticFeedback = self._hapticFeedback,
    overrides = { sceneKey = sceneKey },
  }
  if self._animationRngState ~= nil then
    screenOpts.animationRngState = self._animationRngState
  end
  local screen = BattleScreenState.new(screenOpts)
  self._screen = screen
  return screen:presentationPort()
end

---@return table<string, unknown>? live per-launch battle screen, nil after its port disposes
function FieldBattlePresentation:liveScreen()
  local screen = self._screen
  if screen == nil or screen:mode() == "disposed" then
    return nil
  end
  return screen
end

---@return { coefficient: integer, color: integer } cover status, 16 fully opaque; color 0 is black, 1 is the contest-defeat white
function FieldBattlePresentation:cover()
  local color = self._coverWhite == true and FieldBattlePresentation.COVER_COLOR_WHITE
    or FieldBattlePresentation.COVER_COLOR
  return { coefficient = self._cover, color = color }
end

-- Read-only battle-scene projection: only the required scene demand still
-- pending while the current launch truly blocks on its screen. Ready,
-- failed, settled, replaced, or disposed launches project nothing; the
-- cover, transition, and music steps are never a compilation gate.
---@return string? category or nil
---@return string? static context or nil
function FieldBattlePresentation:performanceWait()
  if self._disposed then
    return nil, nil
  end
  if self._launchId == nil or self._pendingFailed or not self._pendingBuild then
    return nil, nil
  end
  if self._screen ~= nil or self._innerPort ~= nil then
    return nil, nil
  end
  if self._perfWaitScene ~= true then
    return nil, nil
  end
  return "compilation", "Battle scene"
end

---@return boolean true while a presented launch holds field input and foreground
function FieldBattlePresentation:ownsInput()
  if self._launchId == nil then
    return false
  end
  if self._contestChild ~= nil then
    return true
  end
  if self:liveScreen() ~= nil then
    local status = self._lastStatus
    return status == nil or status.phase ~= "transfer"
  end
  -- The failed screen is gone while its launch still settles through
  -- the host: input stays held only while opaque cover still hides the
  -- field or the host still answers its recovery wait through the
  -- envelope. A screenless launch with nothing left to show or answer
  -- releases, so a failure before entry never pins field input behind
  -- a dead presentation.
  if self._cover > 0 then
    return true
  end
  local observed = self._lastStatus
  return observed ~= nil and observed.phase == "recovering"
end

-- Routes one semantic input batch to the live battle or child. While the
-- owned launch recovers through its defeat message, genuine edges answer
-- that wait instead: confirm acts, cancel cancels, and only a pointer
-- release matching its press taps. The disposed battle screen never sees
-- recovery input, and recovery edges never reach field input. Batches
-- without a live screen are dropped: focus loss and teardown neither
-- answer nor cancel a battle request.
---@param events table<integer, table<string, unknown>> semantic input batch
function FieldBattlePresentation:input(events)
  local descriptor = self._descriptor
  local host = descriptor ~= nil and descriptor.host or nil
  if host ~= nil and type(host.recoveryInput) == "function" then
    local okStatus, status = pcall(function()
      return host.status()
    end)
    if okStatus and type(status) == "table" and status.phase == "recovering" then
      self:_inputRecovery(host, events)
      return
    end
    self._recoveryPointerId = nil
  end
  local child = self._contestChild
  if child ~= nil then
    child:input(events)
    return
  end
  local screen = self:liveScreen()
  if screen == nil then
    return
  end
  screen:input(events)
end

-- Answers the waiting defeat message with one genuine edge per press:
-- confirm acts, cancel cancels, and a pointer release taps only its own
-- matching press. Orphan releases, moves, and anything else stay silent,
-- and every release forgets its press whether it matched or not.
---@param host table<string, unknown> owning launch host behind the recovery callback
---@param events table<integer, table<string, unknown>> semantic input batch
function FieldBattlePresentation:_inputRecovery(host, events)
  assert(type(events) == "table", "recovery input arrives as an event list")
  for _, event in ipairs(events) do
    if type(event) == "table" then
      if event.type == "confirm" then
        host.recoveryInput({ pressedAction = true })
      elseif event.type == "cancel" then
        host.recoveryInput({ pressedCancel = true })
      elseif event.type == "pointer_down" then
        if event.outside ~= true then
          local pointerId = event.pointerId
          if type(pointerId) == "string" or type(pointerId) == "number" then
            self._recoveryPointerId = pointerId
          end
        end
      elseif event.type == "pointer_up" then
        local pressed = self._recoveryPointerId
        self._recoveryPointerId = nil
        if pressed ~= nil and event.pointerId == pressed then
          host.recoveryInput({ touchPressed = true })
        end
      end
    end
  end
end

-- Cancels a held press through both owners so a stale release never
-- activates after remeasure, submission, focus loss, or disposal.
function FieldBattlePresentation:cancelPointerCapture()
  self._recoveryPointerId = nil
  local child = self._contestChild
  if child ~= nil then
    child:cancelPointerCapture()
  end
  local screen = self._screen
  if screen ~= nil then
    screen:cancelPointerCapture()
  end
end

-- Reports whether the accepted tick published the first native battle visual.
---@return boolean true once the accepted tick published the first native battle visual
function FieldBattlePresentation:isEntrySourceVisible()
  return self._entrySourceVisible == true
end

-- Draws the live battle through its screen owner with outer draw
-- resources. The sole painting bridge: fixed updates never draw, so
-- callers pass their own host graphics on every visible frame. Never
-- draws after the port disposes; the caller owns cover and field
-- composition around it.
---@param resources table<string, unknown> outer draw resources carrying host graphics
---@return boolean drawn true while a live screen drew
function FieldBattlePresentation:drawBattle(resources)
  local child = self._contestChild
  if child ~= nil then
    assert(type(resources) == "table" and resources.graphics ~= nil, "battle drawing needs its host graphics")
    child:draw(resources)
    return true
  end
  if not self._entrySourceVisible then
    return false
  end
  local screen = self:liveScreen()
  if screen == nil then
    return false
  end
  assert(type(resources) == "table" and resources.graphics ~= nil, "battle drawing needs its host graphics")
  screen:draw(resources)
  return true
end

-- Resolves battle music and emitted sound effects to their bank closure
-- through the staged audio index. A cold or unstaged index stages nothing.
-- The admission snapshot behind the music start refreshes while empty:
-- a later-staging index still resolves before the voice.
---@return integer[] battle audio bank identities, empty without a staged index
function FieldBattlePresentation:_audioBanks()
  local roles = {}
  if type(self._musicRole) == "string" and self._musicRole ~= "" then
    roles[#roles + 1] = self._musicRole
  end
  for _, symbol in pairs(BattleAudio.SINK_SOUNDS) do
    roles[#roles + 1] = symbol
  end
  return sequenceBanks(self._cacheFs, roles)
end

-- Demands one combatant's portrait page and cry bank at required urgency
-- from tick one: eggs and unresolvable records pre-seed nothing and the
-- required preparation path reports with its context later. Never raises:
-- admission must not fail on speculative demands.
-- Resolves the cry sample bank behind one launch combatant, or nothing
-- when the record cannot voice: eggs, unresolvable records, unknown
-- species, and malformed forms pre-seed nothing, and the required
-- preparation path reports with its context later. Never raises.
---@param catalog table<string, unknown>? borrowed mon catalog behind species facts
---@param mon table<string, unknown>? party lead or foe mon record under pre-seeding
---@return integer? cry bank id behind the combatant, nil when it voices nothing
local function cryBankForMon(catalog, mon)
  if type(mon) ~= "table" or mon.isEgg == true then
    return nil
  end
  if type(catalog) ~= "table" or type(catalog.species) ~= "function" then
    return nil
  end
  local speciesKey = mon.species
  local form = mon.form
  if type(speciesKey) ~= "string" or speciesKey == "" then
    return nil
  end
  if type(form) ~= "number" or form % 1 ~= 0 or form < 0 then
    return nil
  end
  local okFacts, facts = pcall(catalog.species, catalog, speciesKey)
  if not okFacts or type(facts) ~= "table" then
    return nil
  end
  local nativeId = facts.nativeId
  if type(nativeId) ~= "number" or nativeId % 1 ~= 0 or nativeId < 0 then
    return nil
  end
  return CryPlayer.bankFor(nativeId --[[@as integer]], form --[[@as integer]])
end

-- Snapshots the demanded cry banks behind the admitted launch combatants:
-- the lead and foe send-out cries voice before any screen demand exists,
-- so the music gate retains their selected sources from this admission
-- snapshot instead of the later launch demand. Banks already covered by
-- the music closure keep their single music hold.
---@param envelope FieldBattlePresentation launch envelope behind the snapshot
---@param musicBanks integer[] music-closure bank ids already retaining their holds
---@return integer[] distinct demanded cry bank ids in stable ascending order
local function demandedCryBanks(envelope, musicBanks)
  local musicSeen = {}
  for _, bankId in ipairs(musicBanks) do
    musicSeen[bankId] = true
  end
  local seen = {}
  local banks = {}
  local descriptor = envelope._descriptor
  local combatants = {}
  if type(descriptor) == "table" then
    combatants = { descriptor.leadMon, descriptor.foeMon, descriptor.foeMon2, descriptor.allyMon }
  end
  for _, mon in ipairs(combatants) do
    local bankId = cryBankForMon(envelope._monCatalog, mon)
    if bankId ~= nil and not musicSeen[bankId] and not seen[bankId] then
      seen[bankId] = true
      banks[#banks + 1] = bankId
    end
  end
  table.sort(banks)
  return banks
end

---@param mon table<string, unknown>? party lead or foe mon record under pre-seeding
---@param battleScene boolean launch Battle Scene choice: with it off only Transform plays a move effect
function FieldBattlePresentation:_preseedCombatant(mon, battleScene)
  if type(mon) ~= "table" or mon.isEgg == true then
    return
  end
  local catalog = self._monCatalog
  local derived = self._derivedAssets
  if type(catalog) ~= "table" or type(derived) ~= "table" then
    return
  end
  local speciesKey = mon.species
  if type(speciesKey) == "string" and speciesKey ~= "" then
    local cryBank = cryBankForMon(catalog, mon)
    if cryBank ~= nil and type(derived.requestAudioBank) == "function" then
      pcall(derived.requestAudioBank, cryBank, "required")
    end
    local okSelector, selector = pcall(SummaryModel.portraitSelectorFor, catalog, mon)
    if okSelector and type(selector) == "string" and selector ~= "" and self._cacheFs ~= nil then
      local pageId = preseedPortraitPage(self, selector)
      if pageId ~= nil and type(derived.requestMonPortraitPage) == "function" then
        pcall(derived.requestMonPortraitPage, pageId, "required")
      end
    end
  end
  if type(mon.moves) == "table" and type(derived.requestBattleEffect) == "function" then
    for _, entry in ipairs(mon.moves) do
      local effectKey = type(entry) == "table" and PartyAssetPrefetch.effectKeyFor(catalog, entry.move) or nil
      if effectKey ~= nil and (battleScene or effectKey == "TRANSFORM") then
        pcall(derived.requestBattleEffect, effectKey, "required")
      end
    end
  end
end

-- Enrolls the whole launch closure at required urgency before any tick
-- runs: the shared global, the scene, the exact known trainer pictures,
-- the music banks, the lead and foe portrait pages with their cry banks
-- and move effects, and the status, stat, and level-up feedback effects.
-- Only selectors the descriptor already names are seeded; every later
-- selector stages through the launch demand instead. The worker then
-- builds throughout the transition instead of starting at first packet,
-- while the bench rides the field party near warmup refreshed at
-- admission. Never raises: every demand is best effort behind its host
-- method.
---@param descriptor table<string, unknown> admitted launch descriptor under pre-seeding
function FieldBattlePresentation:_preseedLaunchDemands(descriptor)
  -- The demanded cry banks snapshot before any derived demand: the
  -- send-out cries voice before the screen issues its launch demand, so
  -- the music gate retains their selected sources from admission. Needs
  -- only the descriptor and the catalog, never the derived host.
  self._cryBankIds = demandedCryBanks(self, self._musicBankIds or {})
  local derived = self._derivedAssets
  if type(derived) ~= "table" then
    return
  end
  if type(derived.requestBattlePresentation) == "function" then
    pcall(derived.requestBattlePresentation, "required")
  end
  local environment = descriptor.environment
  local sceneKey = type(environment) == "table" and environment.sceneKey or nil
  if type(sceneKey) == "string" and sceneKey ~= "" and type(derived.requestBattleScene) == "function" then
    pcall(derived.requestBattleScene, sceneKey, "required")
  end
  self:_preseedTrainerPicture(descriptor)
  self._musicBankIds = self:_audioBanks()
  if type(derived.requestAudioBank) == "function" then
    for _, bankId in ipairs(self._musicBankIds or {}) do
      pcall(derived.requestAudioBank, bankId, "required")
    end
  end
  local battleScene = descriptor.battleScene ~= false
  self:_preseedCombatant(descriptor.leadMon, battleScene)
  self:_preseedCombatant(descriptor.foeMon, battleScene)
  self:_preseedCombatant(descriptor.foeMon2, battleScene)
  self:_preseedCombatant(descriptor.allyMon, battleScene)
  if type(derived.requestBattleEffect) == "function" then
    for _, effectKey in ipairs(BattlePresentationFlow.feedbackEffects(battleScene)) do
      pcall(derived.requestBattleEffect, effectKey, "required")
    end
  end
end

-- Seeds the exact trainer picture behind a descriptor-carried class:
-- the foe front picture for a trainer-kind launch whose class is a
-- sourced picture class. Player backpics and later balls arrive through
-- the launch demand once their views publish. Never raises.
---@param descriptor table<string, unknown> admitted launch descriptor under pre-seeding
function FieldBattlePresentation:_preseedTrainerPicture(descriptor)
  local derived = self._derivedAssets
  if type(derived) ~= "table" or type(derived.requestBattleTrainerPicture) ~= "function" then
    return
  end
  if descriptor.kind ~= "trainer" then
    return
  end
  local foeClass = descriptor.trainerClass
  if type(foeClass) ~= "string" then
    return
  end
  local selector = "front:" .. foeClass
  local role, _ = selector:match("^(front):([%w_]+)$")
  if role == nil then
    return
  end
  pcall(derived.requestBattleTrainerPicture, selector, "required")
end

---@return string? battle-music start note, nil until the staged track voices
function FieldBattlePresentation:musicNote()
  return self._musicNote
end

-- Starts the source-selected transition for a graphical field launch.
-- Data-only envelope compositions have no field renderer and retain their
-- host-only presentation contract; the production field supplies both
-- collaborators together.
---@param descriptor table<string, unknown> admitted launch descriptor
function FieldBattlePresentation:_startTransition(descriptor)
  if self._fieldRenderer == nil and self._captureFieldLayers == nil then
    return
  end
  assert(
    self._fieldRenderer ~= nil and type(self._captureFieldLayers) == "function",
    "transition rendering is composed as a pair"
  )
  local context = descriptor.transitionContext
  if context == nil then
    -- Direct test launches bypass the field coordinator that captures
    -- selector facts: without a context there is no transition to run,
    -- and the launch continues cover-driven. A present but malformed
    -- context still fails fast below.
    return
  end
  assert(type(context) == "table", "presented field launches carry their captured semantic transition context")
  local function emitAudio(_, operation)
    assert(type(operation) == "table" and operation.kind == "start-battle-music", "transition audio is typed")
    self:_startBattleMusic()
  end
  local function createEffect(route, resources, launchContext)
    return TransitionFamilyFactory.new(
      route,
      resources,
      assert(self._graphics, "source transition sprites need the field graphics owner"),
      {
        camera = self._fieldCamera and self._fieldCamera() or nil,
        fieldRenderer = assert(self._fieldRenderer, "source camera transitions borrow the field compositor"),
        splRandomState = self._splRandomState,
      },
      launchContext
    )
  end
  assert(type(descriptor.environment) == "table", "presented field launches carry their selected scene key")
  local envelope = self
  local function loadStagedManifest()
    local core, coreErr = envelope:_verifiedManifest()
    assert(core ~= nil, coreErr or "a ready battle scene publishes its verified presentation manifest")
    return core
  end
  local transition = BattleEncounterTransition.new({
    loadManifest = loadStagedManifest,
    cacheFs = self._cacheFs,
    battleAssets = assert(
      self._derivedAssets,
      "battle transition waits on the global presentation through the selected-game host"
    ),
    audioOperations = { emit = emitAudio },
    effectFactory = createEffect,
  })
  self._transition = transition
  self._transitionContext = context
end

function FieldBattlePresentation:_startReadyTransition()
  local transition = assert(self._transition, "selected transition handle is retained by the launch")
  transition:start()
  local capture = assert(self._captureFieldLayers, "the field launch supplies fresh source captures")
  local fresh = capture(self._transitionCaptureSpare)
  self._transitionCaptureSpare = fresh
  transition:acceptFieldLayers(fresh)
  self._transitionCapture, self._transitionCaptureSpare = fresh, self._transitionCapture
end

-- Advances one selected source callback, then captures the field after its
-- camera/state mutation. The frame consumed by draw is therefore current,
-- while repeated draw calls cannot advance tasks or recapture the world.
function FieldBattlePresentation:_stepTransition()
  local transition = self._transition
  if transition == nil then
    return
  end
  local ok, err = pcall(function()
    local phase = transition:status().phase
    if phase == "new" or phase == "pending" or phase == "ready" then
      local readiness = phase
      if phase ~= "ready" then
        readiness = transition:prepare(assert(self._transitionContext))
      end
      if readiness == "ready" then
        -- The native effect starts only once its battle-music banks
        -- stage: effect initialization voices the music on the same
        -- tick, so a cold bank holds the visual instead of letting the
        -- transition (and the cover handoff behind it) outrun the music.
        if self._pendingFailed then
          return
        end
        local musicReady, musicFailure = self:_battleMusicStaged()
        if musicReady == nil then
          self:_failMusic(assert(musicFailure, "music staging failures carry a reason"))
          return
        end
        if musicReady == false then
          return
        end
        self:_startReadyTransition()
      end
      return
    end
    if transition:status().phase ~= "running" then
      return
    end
    transition:stepSourceTick()
    local state = transition:status()
    if state.phase == "running" then
      local frame = transition:frame()
      if frame.requiresCurrentFieldLayers == true then
        local spare = self._transitionCaptureSpare
        local nextCapture = self._captureFieldLayers(spare)
        self._transitionCaptureSpare = nextCapture
        if spare ~= nil and spare ~= nextCapture then
          spare:dispose()
        end
        local accepted, acceptErr = pcall(transition.acceptFieldLayers, transition, nextCapture)
        if not accepted then
          error(acceptErr, 0)
        end
        -- The published frame swaps only after acceptance: a rejected or
        -- failed tick keeps the previous active untouched, and teardown
        -- releases both distinct slots exactly once.
        self._transitionCapture, self._transitionCaptureSpare = nextCapture, self._transitionCapture
      end
    elseif state.phase == "complete" then
      local active, spare = self._transitionCapture, self._transitionCaptureSpare
      self._transitionCapture, self._transitionCaptureSpare = nil, nil
      if active ~= nil then
        active:dispose()
      end
      if spare ~= nil and spare ~= active then
        spare:dispose()
      end
    end
  end)
  if not ok then
    self:_reportTransitionFailure("source update", err)
  end
end

-- Presents the latest captured field and source task frame without changing
-- either owner. The caller supplies the live destination so resize affects
-- only mapping, never native transition state.
---@param destination table<string, number> live field viewport
---@return boolean whether a field transition owned this frame
function FieldBattlePresentation:drawTransition(destination)
  if self._transitionFailed then
    return true
  end
  local transition = self._transition
  if transition == nil or transition:status().phase ~= "running" then
    return false
  end
  local ok, err = pcall(function()
    assert(self._transitionCapture ~= nil, "a running field transition owns its native source planes")
    self._fieldRenderer:drawTransition(self._transitionCapture, transition:frame(), destination, self._text)
  end)
  if not ok then
    self:_reportTransitionFailure("draw", err)
  end
  -- The failed route consumed this frame. Do not replace its pixels with
  -- the battle screen or the unrelated generic cover; C01 owns recovery.
  return true
end

-- Reports one native task/render failure to the existing launch owner before
-- releasing the route's images, field planes, and family task exactly once.
---@param operation string transition operation that failed
---@param cause unknown original transition failure
function FieldBattlePresentation:_reportTransitionFailure(operation, cause)
  if self._transitionFailed then
    return
  end
  self._transitionFailed = true
  local descriptor = self._descriptor
  local launchId = descriptor ~= nil and descriptor.launchId or "unknown"
  local detail = "battle transition "
    .. operation
    .. " failed for launch "
    .. tostring(launchId)
    .. ": "
    .. tostring(cause)
  local host = descriptor ~= nil and descriptor.host or nil
  if host ~= nil and type(host.notify) == "function" then
    host.notify("screen-failed", detail)
  end
  self:_disposeTransition()
end

---@return table<string, unknown>? detached launch-scoped transition status
function FieldBattlePresentation:transitionStatus()
  local transition = self._transition
  if transition == nil then
    return nil
  end
  return transition:status()
end

-- Advances the envelope on the accepted source clock: the scheduled scene
-- behind a pending launch is observed outside time, then every accepted
-- tick runs encounter cover work, the coordinator advance exactly once, and
-- the active battle tasks in source order. A frame carrying less than one
-- tick performs no semantic advance; a long frame obeys the same catch-up
-- cap with discarded time advancing no subsystem. The failed-screen report
-- stays reachable with a disposed inner screen because the coordinator
-- advance never depends on it. Draw, resize, and status polling never
-- advance these clocks.
---@param dt number accepted presentation seconds
function FieldBattlePresentation:updateFixed(dt)
  assert(type(dt) == "number" and dt == dt and dt >= 0, "presentation updates take accepted seconds")
  assert(not self._disposed, "the presented battle envelope is disposed")
  -- The scheduled scene behind a pending launch resolves here: the
  -- worker is observed before any accepted tick runs, so the battle runtime
  -- cannot publish a packet before its screen exists and a terminal
  -- build failure reaches the host before any further advance.
  self:_pollPendingScreen()
  -- One acceleration owner: only this envelope scales its accepted time,
  -- and only while it owns the admitted battle launch. The factor applies
  -- once, to the credit and the catch-up budget together; every inner
  -- iteration still runs the complete ordered quantum at exactly one
  -- source quantum, so children and delivery drains step per call instead
  -- of receiving one scaled delta. The encounter transition always plays
  -- at single rate: the speedup begins once the native transition
  -- completes, so the effect reads identically at any launch factor.
  local factor = 1
  if self._launchId ~= nil then
    factor = self._battleSpeed or 1
    local transition = self._transition
    if transition ~= nil and transition:status().phase ~= "complete" then
      factor = 1
    end
    -- The contest comparison ticks on the native source clock,
    -- never at battle speedup.
    if self._contestChild ~= nil then
      factor = 1
    end
  end
  self._accumulator = self._accumulator + dt * factor
  local steps = 0
  local budget = FieldBattlePresentation.MAX_CATCH_UP * factor
  while
    self._accumulator + FieldBattlePresentation.SOURCE_EPSILON >= FieldBattlePresentation.SOURCE_FRAME
    and steps < budget
  do
    self._accumulator = self._accumulator - FieldBattlePresentation.SOURCE_FRAME
    steps = steps + 1
    self:_stepTransition()
    self:_stepCover()
    if self._launchId == nil or self._descriptor == nil then
      self._accumulator = 0
      break
    end
    -- The presented launch advances only here: the runtime phase machine
    -- and the owned battle clock run once per accepted tick, never through
    -- the host-update pump as well.
    local descriptor = self._descriptor
    local host = descriptor ~= nil and descriptor.host or nil
    if self._launchId ~= nil and host ~= nil then
      host.advance()
    end
    if self._launchId == nil or self._descriptor == nil then
      self._accumulator = 0
      break
    end
    local screen = self._screen
    if screen ~= nil then
      screen:updateFixed(FieldBattlePresentation.SOURCE_FRAME)
      self:_observeScreenFailure()
    end
    if self._launchId ~= nil and self._descriptor ~= nil then
      self:_stepContestChild()
    end
    self:_releaseEntryCover()
    if self._launchId == nil or self._descriptor == nil then
      self._accumulator = 0
      break
    end
  end
  if self._accumulator + FieldBattlePresentation.SOURCE_EPSILON >= FieldBattlePresentation.SOURCE_FRAME then
    local discarded =
      math.floor((self._accumulator + FieldBattlePresentation.SOURCE_EPSILON) / FieldBattlePresentation.SOURCE_FRAME)
    self._accumulator = self._accumulator - discarded * FieldBattlePresentation.SOURCE_FRAME
  end
  -- No screen:draw call here; the field's draw callback owns painting.
end

-- One source-clock cover step behind the observed launch phase. Cover
-- completion, terminal cover, and reveal each notify the runtime exactly
-- once at their threshold; stale notifications are ignored there.
function FieldBattlePresentation:_stepCover()
  local launchId = self._launchId
  if launchId == nil then
    if self._cover > 0 then
      self._cover = math.max(0, self._cover - FieldBattlePresentation.COVER_STEP)
    end
    return
  end
  local descriptor = self._descriptor
  local host = descriptor ~= nil and descriptor.host or nil
  if host == nil then
    self:_dropLaunch()
    return
  end
  local okStatus, status = pcall(function()
    return host.status()
  end)
  if not okStatus or status == nil then
    self:_dropLaunch()
    return
  end
  self._lastStatus = status
  -- The contest defeat route reveals through white; every other
  -- launch keeps the ordinary black cover.
  self._coverWhite = status.contestRevealColor == "white"
  local phase = status.phase
  if phase == nil or phase == "failed" or phase == "complete" then
    self:_dropLaunch()
    return
  end
  if phase == "covering" then
    -- The source encounter task starts its selected music in the same
    -- initialization tick that launches the native transition effect.
    -- Keep this operation at task admission; the host cover remains a
    -- separate safety layer and may continue after the transition starts.
    if
      self._transition ~= nil
      and self._transition:status().phase ~= "running"
      and self._transition:status().phase ~= "complete"
    then
      return
    end
    -- Battle music starts with the running effect once its files stage:
    -- the gated start holds without suspending the field while unstaged
    -- and latches exactly once when it voices. Without an effect the
    -- cover-full fallback below owns the start instead, so data-only
    -- cover never invents a transition music operation.
    if self._transition ~= nil then
      self:_startBattleMusic()
    end
    self:_stepCoverUp()
    if self._transition == nil and self._cover >= FieldBattlePresentation.COVER_MAX then
      -- Without a native effect the cover-full tick owns the music
      -- start: the handoff below waits for the staged voice instead of
      -- releasing the field under silence while cold banks still build.
      self:_startBattleMusic()
    end
    if
      self._cover >= FieldBattlePresentation.COVER_MAX
      and (self._transition == nil or self._transition:status().phase == "complete")
      and self._musicStarted
      and not self._pendingFailed
    then
      host.notify("cover-complete")
    end
    return
  end
  if phase == "terminal" then
    self:_stepCoverUp()
    if self._cover >= FieldBattlePresentation.COVER_MAX then
      host.notify("battle-covered")
    end
    self._revealingBattle = false
    return
  end
  if phase == "revealing" then
    self:_stepCoverDown()
    if self._cover <= 0 then
      host.notify("revealed")
    end
    return
  end
  if phase == "contest_choice" then
    -- Cover stays opaque while the comparison prepares, then drops
    -- away so the child's own native fade owns the reveal; the
    -- absent field underneath never shows through.
    local childStatus = self:_contestChildStatus()
    if childStatus ~= nil and childStatus.phase ~= "preparing" and childStatus.phase ~= "failed" then
      self:_stepCoverDown()
    else
      self:_stepCoverUp()
    end
    return
  end
  if phase == "contest_warp" then
    self:_stepCoverUp()
    return
  end
  if phase == "recovering" or phase == "transfer" then
    -- The recovery UI owns input under its own cover once its message
    -- presents: the retained battle cover transfers instead of layering
    -- over the message. Until then full cover is retained.
    local blackoutPhase = status.blackoutPhase
    if blackoutPhase == "message_in" or blackoutPhase == "message_wait" or blackoutPhase == "message_out" then
      self:_stepCoverDown()
    end
    return
  end
  if phase == "restoring" then
    self:_stepCoverUp()
    return
  end
  -- Battle entry holds full opaque cover while no native battle visual
  -- exists: the accepted tick that publishes the first source frame
  -- releases the blanket atomically below, never as an eight-tick alpha
  -- blend over live source frames.
  if phase == "leaving" or phase == "active" then
    if not self._entrySourceVisible and not self._pendingFailed then
      if self._cover < FieldBattlePresentation.COVER_MAX then
        self:_stepCoverUp()
      end
      return
    end
    -- A failed launch holds its cover where the failure left it:
    -- opaque when the field already hid, untouched while the live
    -- field still stands, so input still releases behind it.
    if self._pendingFailed then
      return
    end
  end
  if self._revealingBattle then
    self:_stepCoverDown()
    return
  end
  if self._cover >= FieldBattlePresentation.COVER_MAX and self:_portEnterReady() then
    self._revealingBattle = true
    self:_stepCoverDown()
  end
end

function FieldBattlePresentation:_stepCoverUp()
  if self._cover < FieldBattlePresentation.COVER_MAX then
    self._cover = math.min(FieldBattlePresentation.COVER_MAX, self._cover + FieldBattlePresentation.COVER_STEP)
  end
end

function FieldBattlePresentation:_stepCoverDown()
  if self._cover > 0 then
    self._cover = math.max(0, self._cover - FieldBattlePresentation.COVER_STEP)
  end
end

-- Releases the entry blanket atomically once the accepted tick publishes
-- the first native-renderable battle visual: after the host and screen
-- advanced, a ready first frame drops the opaque cover to zero in the
-- same tick instead of blending over live source frames. Runs inside the
-- fixed update only; draws never release. Sends no host notification:
-- the covering handshake already completed before the field left, and
-- later terminal/return phases keep their own notifications.
function FieldBattlePresentation:_releaseEntryCover()
  if self._entrySourceVisible then
    return
  end
  if self._launchId == nil then
    return
  end
  local status = self._lastStatus
  local phase = status ~= nil and status.phase or nil
  if phase ~= "leaving" and phase ~= "active" then
    return
  end
  local screen = self._screen
  if screen == nil then
    return
  end
  local ok, ready = pcall(screen.firstNativeBattleFrameReady, screen)
  if not ok or ready ~= true then
    return
  end
  self._cover = 0
  self._entrySourceVisible = true
end

-- Polls exact-asset readiness through the port's idempotent entry: true
-- once the constructed opening model resolves its scene demand. Repeated
-- polls never restart entry.
---@return boolean ready
function FieldBattlePresentation:_portEnterReady()
  local port = self._port
  local descriptor = self._descriptor
  if port == nil or descriptor == nil then
    return false
  end
  local ok, ready = pcall(port.enter, { launchId = descriptor.launchId, kind = descriptor.kind })
  return ok and ready == true
end

-- Reports whether the launch battle-music voice can stage this tick:
-- true once its track banks publish, false while the worker still
-- builds them, nil with a terminal reason when the role or the banks
-- fail closed. Side-effect free: the gated transition start holds on
-- false without voicing, suspending field policy, or latching the
-- one-shot music attempt, so the later voice still fires synchronously
-- with the native effect initialization.
---@return boolean? ready true when the music voice can stage, false while building
---@return string? terminal failure, nil unless staging failed closed
function FieldBattlePresentation:_battleMusicStaged()
  local role = self._musicRole
  if type(role) ~= "string" or role == "" then
    return nil, "battle music needs its staged track role for launch " .. tostring(self._launchId)
  end
  local bankIds = self._musicBankIds
  if bankIds == nil or #bankIds == 0 then
    bankIds = self:_audioBanks()
    self._musicBankIds = bankIds
  end
  -- Every bank whose selected sources this gate requires must first have its
  -- derived closure staged: the music banks and the demanded send-out cries.
  local gatedBanks = {} ---@type integer[]
  for _, bankId in ipairs(bankIds) do
    gatedBanks[#gatedBanks + 1] = bankId
  end
  for _, bankId in ipairs(self._cryBankIds or {}) do
    gatedBanks[#gatedBanks + 1] = bankId
  end
  local staged, failure = checkAudioBanks(self, { audio = { banks = gatedBanks, cries = {} } })
  if staged ~= true then
    return staged, failure
  end
  -- The derived banks are staged; the battle voice additionally needs the
  -- required selected sample sources retained through first use. Pending
  -- holds the same cover without voicing or suspending field policy; a
  -- terminal selected read fails through the existing music failure path.
  -- Audio owners without the required-source contract keep the
  -- derived-bank-only behavior.
  local descriptor = self._descriptor
  local audio = descriptor ~= nil and descriptor.audio or nil
  local requireSources = type(audio) == "table" and audio.requireBattleBankSources or nil
  if type(requireSources) ~= "function" then
    return true
  end
  for _, bankId in ipairs(bankIds) do
    local ok, ready, sourceFailure = pcall(requireSources, audio, bankId)
    if not ok then
      return nil, tostring(ready)
    end
    if sourceFailure ~= nil then
      return nil, sourceFailure
    end
    if ready ~= true then
      return false
    end
  end
  -- The demanded send-out cry banks retain their selected sources through
  -- the same gate: a pending cry read holds the same cover without voicing
  -- or suspending field policy, and a terminal cry read fails through the
  -- existing music failure path. Voice-time acquisition then hits the
  -- retained or resident lease instead of a disk wait.
  for _, bankId in ipairs(self._cryBankIds or {}) do
    local ok, ready, sourceFailure = pcall(requireSources, audio, bankId)
    if not ok then
      return nil, tostring(ready)
    end
    if sourceFailure ~= nil then
      return nil, sourceFailure
    end
    if ready ~= true then
      return false
    end
  end
  return true
end

-- Starts the source-defined battle music role once its files stage: an
-- unstaged bank holds the voice without failing the launch or silencing
-- the field, and the covering ticks retry until staged. Field policy
-- suspends on the same tick the battle music voices (retail switches
-- scene and BGM with the effect init), so the staging window keeps field
-- music instead of cutting to silence at admission. A missing role, a
-- rejected start, or a missing staged track fails the launch through the
-- host with its music identity instead of continuing silently; a launch
-- without a music port keeps its headless test-sink contract.
function FieldBattlePresentation:_startBattleMusic()
  if self._musicStarted then
    return
  end
  local launchId = self._launchId
  local descriptor = self._descriptor
  local ready, failure = self:_battleMusicStaged()
  if ready == nil then
    self._musicStarted = true
    self:_failMusic(assert(failure, "music staging failures carry a reason"))
    return
  end
  if ready == false then
    return
  end
  self._musicStarted = true
  local role = assert(self._musicRole, "staged battle music carries its track role")
  -- Field policy suspends on the same launch audio boundary the
  -- coordinator admits: in production the screen controller and the
  -- field controller are one object, while tests may substitute the
  -- screen sink and keep the field owner on the descriptor.
  local fieldAudio = descriptor ~= nil and descriptor.audio or nil
  if type(fieldAudio) == "table" and type(fieldAudio.suspendFieldPolicy) == "function" then
    local okSuspend, suspendErr = pcall(fieldAudio.suspendFieldPolicy, fieldAudio, launchId)
    if not okSuspend then
      self:_failMusic(tostring(suspendErr))
      return
    end
  end
  local audio = descriptor ~= nil and descriptor.audio or nil
  if audio == nil or type(audio.playMusic) ~= "function" then
    return
  end
  local voice = BattleAudio.new({
    sink = audio,
    launchId = launchId --[[@as string]],
  })
  local ok, err = pcall(voice.startMusic, voice, role)
  if not ok then
    self:_failMusic(tostring(err))
  else
    self._musicNote = "started:" .. role
  end
end

-- Reports one battle-music failure through the envelope's first-failure
-- latch with its launch and track identity: whichever terminal failure
-- comes first for the launch wins, whether it names the music role or
-- the scene worker, and any later failure collapses without a second
-- host report. The coordinator faults the runtime with the original
-- cause.
---@param reason string failure context behind the report
function FieldBattlePresentation:_failMusic(reason)
  self:_failPendingLaunch(reason)
end

-- Swaps the victory BGM once on the screen terminal beat: wins voice
-- the class-routed victory track, captures voice the wild-win track at
-- the gotcha beat (native BGM swaps at battle_command.c exp-gain/gotcha
-- and battle_controller_player.c class switch; battle exit fades the BGM
-- instead). The bound screen invokes this at its outcome narration
-- entry, before any explicit acknowledgement, so the outer result status
-- is never consulted for music. The swap rides the launch voice
-- operations so a rejected start fails through the host with its
-- identity while the committed words survive through the existing
-- committed path. A launch without a music port keeps its headless
-- test-sink contract. Any other word or a missing admitted launch
-- fails loudly with its provenance instead of guessing a track.
---@param word string terminal result word behind the BGM swap
---@return boolean started true once the beat was admitted for this launch
function FieldBattlePresentation:_startResultMusic(word)
  if self._resultMusicPlayed then
    return true
  end
  self._resultMusicPlayed = true
  local launchId = self._launchId
  local descriptor = self._descriptor
  if type(launchId) ~= "string" or launchId == "" or type(descriptor) ~= "table" then
    error("result music needs its admitted launch for word " .. tostring(word), 0)
  end
  local symbol = nil
  if word == "win" then
    local kind = descriptor.kind
    local trainerClass = descriptor.trainerClass
    symbol = BattleMusicSelection.victoryMusicSymbol(kind == "trainer" and "trainer" or "wild", trainerClass)
  elseif word == "capture" then
    -- The gotcha beat voices the wild victory even though captures never
    -- route by class; victoryMusicSymbol("wild") is that track by
    -- construction.
    symbol = BattleMusicSelection.victoryMusicSymbol("wild", nil)
  else
    error("result music voices no track for word " .. tostring(word) .. " for launch " .. launchId, 0)
  end
  local audio = descriptor.audio
  if audio == nil or type(audio.playMusic) ~= "function" then
    return true
  end
  local voice = BattleAudio.new({ sink = audio, launchId = launchId })
  local ok, err = pcall(voice.startMusic, voice, symbol)
  if not ok then
    self:_failMusic(tostring(err))
  end
  return true
end

-- Observes a failed screen and reports the launch through the runtime
-- instead of polling a dead presentation: the screen disposes once while
-- the descriptor, black cover, and launch identity stay with the host
-- until the safe field returns. Repeats collapse into the first report
-- because the screen is gone after the first one, and a terminal music
-- failure that already went out suppresses this report through the
-- same latch while the dead screen is still released.
function FieldBattlePresentation:_observeScreenFailure()
  local screen = self._screen
  local descriptor = self._descriptor
  if screen == nil or descriptor == nil then
    return
  end
  local host = descriptor.host
  if host == nil or screen:mode() ~= "failed" then
    return
  end
  local ok, status = pcall(function()
    return screen:status()
  end)
  if not ok then
    error("battle status query failed for launch " .. tostring(self._launchId) .. ": " .. tostring(status), 0)
  end
  if type(status) == "table" and status.mode == "failed" then
    -- Shares the envelope's first-failure latch with the pending-build
    -- and battle-music reports: a music failure that already went out
    -- for this launch suppresses this second host report, while the
    -- dead screen is still released exactly once below either way.
    local firstReport = not self._pendingFailed
    self._pendingFailed = true
    if firstReport then
      host.notify("screen-failed", status.error)
    end
    -- The report runs synchronously: the owner may have disposed the
    -- battle (and this screen with it) from inside the notification, so
    -- only the screen still owned here is released, exactly once. The
    -- inner forwarding reference clears either way so no later delivery
    -- reaches the failed screen.
    if self._screen == screen then
      local _, _ = pcall(function()
        return screen:dispose()
      end)
      self._screen = nil
    end
    self._innerPort = nil
    -- A dropped screen owns no visual. When entry never confirmed
    -- readiness (unacknowledged port entry), the live field still
    -- stands: release the cover so input releases behind it. When a
    -- battle visual released, the reveal ran, or entry confirmed, hold
    -- opaque black instead of exposing a half-revealed battle or a
    -- stale field frame. A missing asset after confirmed readiness
    -- therefore keeps black while a pre-entry failure keeps the field.
    if self._entrySourceVisible or self._revealingBattle or self:_portEnterReady() then
      self._cover = FieldBattlePresentation.COVER_MAX
    else
      self._cover = 0
    end
  end
end

-- Forgets a cleared launch: the host settled or the envelope tore down,
-- so only envelope bookkeeping remains. Runs only from settlement
-- observation or full disposal, never from port disposal.
-- The live comparison child status, or a failed status naming the
-- read failure so a hostile child never stalls the launch silently.
---@return table<string, unknown>? status
function FieldBattlePresentation:_contestChildStatus()
  local child = self._contestChild
  if child == nil then
    return nil
  end
  local ok, status = pcall(function()
    return child:status()
  end)
  if not ok or type(status) ~= "table" then
    return { phase = "failed", error = tostring(status) }
  end
  return status --[[@as table<string, unknown>]]
end

-- Releases the comparison child exactly once and clears its slot.
-- Cleanup failures are never suppressed: a thrown dispose and a
-- returned cleanup failure both surface to the caller, which keeps
-- the pending choice gated instead of committing a keeper over an
-- incomplete teardown.
---@return string? cleanup failure
function FieldBattlePresentation:_disposeContestChild()
  local child = self._contestChild
  self._contestChild = nil
  if child == nil then
    return nil
  end
  local ok, returned = pcall(function()
    return child:dispose()
  end)
  if not ok then
    return tostring(returned)
  end
  if returned ~= nil then
    return tostring(returned)
  end
  return nil
end

-- Fails the mounted comparison child through the launch failure
-- path: the child releases once, custody and its pending choice stay
-- untouched, and no keeper is ever guessed.
---@param cause string failure context
function FieldBattlePresentation:_failContestChild(cause)
  local cleanupFailure = self:_disposeContestChild()
  if cleanupFailure ~= nil then
    cause = tostring(cause) .. "; cleanup also failed: " .. cleanupFailure
  end
  local descriptor = self._descriptor
  local host = descriptor ~= nil and descriptor.host or nil
  if host ~= nil and type(host.notify) == "function" then
    local _, _ = pcall(
      host.notify,
      "screen-failed",
      "contest comparison failed for launch " .. tostring(self._launchId) .. ": " .. tostring(cause)
    )
  end
end

-- Advances the one comparison child of a contest-choice launch:
-- mounts it under cover exactly once from the stamped request,
-- ticks it on the source clock, and delivers its terminal result
-- through the host callback only after full exit. A launch that
-- leaves the choice phase without a result releases the child.
function FieldBattlePresentation:_stepContestChild()
  local descriptor = self._descriptor
  local host = descriptor ~= nil and descriptor.host or nil
  if host == nil or type(host.status) ~= "function" then
    if self._contestChild ~= nil then
      self:_disposeContestChild()
    end
    return
  end
  local okStatus, status = pcall(function()
    return host.status()
  end)
  if not okStatus or type(status) ~= "table" or status.phase ~= "contest_choice" then
    if self._contestChild ~= nil then
      local cleanupFailure = self:_disposeContestChild()
      if cleanupFailure ~= nil then
        self:_failContestChild("comparison cleanup failed")
      end
    end
    return
  end
  local request = status.contestChoice
  if type(request) ~= "table" then
    return
  end
  if self._contestChild == nil then
    local factory = self._contestChildFactory
    if factory == nil then
      self:_failContestChild("the contest comparison child is not composed")
      return
    end
    local okBuild, child = pcall(factory, request)
    if not okBuild or type(child) ~= "table" then
      self:_failContestChild(tostring(child))
      return
    end
    self._contestChild = child
  end
  local child = self._contestChild
  assert(child ~= nil)
  local okUpdate, updateErr = pcall(function()
    child:updateFixed(FieldBattlePresentation.SOURCE_FRAME)
  end)
  if not okUpdate then
    self:_failContestChild(tostring(updateErr))
    return
  end
  if self._contestChild ~= child then
    return
  end
  local childStatus = self:_contestChildStatus()
  if childStatus == nil then
    return
  end
  if childStatus.phase == "failed" then
    self:_failContestChild(childStatus.error or "catch comparison preparation failed")
    return
  end
  if childStatus.phase ~= "complete" then
    return
  end
  -- The child's stamped result is the one authoritative channel:
  -- a thrown or absent result fails the launch instead of guessing
  -- a keeper from a status copy.
  local okResult, result = pcall(function()
    return child:takeResult()
  end)
  if not okResult or type(result) ~= "table" then
    self:_failContestChild(tostring(result))
    return
  end
  local cleanupFailure = self:_disposeContestChild()
  if cleanupFailure ~= nil then
    self:_failContestChild("comparison cleanup failed: " .. cleanupFailure)
    return
  end
  if type(host.completeContestChoice) ~= "function" then
    self:_failContestChild("the launch carries no contest completion callback")
    return
  end
  local okComplete, completeErr = pcall(host.completeContestChoice, result)
  if not okComplete then
    local _, _ = pcall(
      host.notify,
      "screen-failed",
      "contest comparison completion failed for launch " .. tostring(self._launchId) .. ": " .. tostring(completeErr)
    )
  end
end

function FieldBattlePresentation:_dropLaunch()
  local cleanupFailure = self:_disposeContestChild()
  if cleanupFailure ~= nil then
    local descriptor = self._descriptor
    local host = descriptor ~= nil and descriptor.host or nil
    if host ~= nil and type(host.notify) == "function" then
      local _, _ = pcall(
        host.notify,
        "screen-failed",
        "contest comparison cleanup failed for launch " .. tostring(self._launchId) .. ": " .. cleanupFailure
      )
    end
  end
  self:_disposeTransition()
  -- Required selected sample sources retained for the battle voice return
  -- with the launch: first use already owns its own source lease, so the
  -- admission hold must not outlive the launch. The demanded cry holds
  -- release with the music holds, exactly once per bank.
  local musicBanks = self._musicBankIds
  local cryBanks = self._cryBankIds
  local launchAudio = self._descriptor ~= nil and self._descriptor.audio or nil
  if (musicBanks ~= nil or cryBanks ~= nil) and type(launchAudio) == "table" then
    local releaseSources = launchAudio.releaseBattleBankSources
    if type(releaseSources) == "function" then
      local released = {}
      for _, bankId in ipairs(musicBanks or {}) do
        if not released[bankId] then
          released[bankId] = true
          pcall(releaseSources, launchAudio, bankId)
        end
      end
      for _, bankId in ipairs(cryBanks or {}) do
        if not released[bankId] then
          released[bankId] = true
          pcall(releaseSources, launchAudio, bankId)
        end
      end
    end
  end
  -- Effect sound banks a live screen interest still retains return with the
  -- launch exactly once, beside (never twice with) the music and cry holds.
  local releaseEffectSources = type(launchAudio) == "table" and launchAudio.releaseBattleBankSources or nil
  if type(releaseEffectSources) == "function" then
    local launchHeld = {} ---@type table<integer, boolean>
    for _, bankId in ipairs(musicBanks or {}) do
      launchHeld[bankId] = true
    end
    for _, bankId in ipairs(cryBanks or {}) do
      launchHeld[bankId] = true
    end
    for bankId in pairs(self._effectBankIds) do
      if not launchHeld[bankId] then
        pcall(releaseEffectSources, launchAudio, bankId)
      end
    end
  end
  self._effectBankIds = {}
  -- A party page whose second layer never resolved still holds its first
  -- layer borrow: the screen never held the page, so the launch returns it.
  local abandonScene = self._services.abandonScene
  if type(abandonScene) == "function" then
    abandonScene()
  end
  local releaseDrawable = self._services.release
  if type(releaseDrawable) == "function" then
    local layerKeys = {} ---@type string[]
    for key in pairs(self._leases) do
      if key:match("^party:page/.+#layer%d$") ~= nil then
        layerKeys[#layerKeys + 1] = key
      end
    end
    for _, key in ipairs(layerKeys) do
      releaseDrawable(key)
    end
  end
  local staged = self._pendingSceneImage
  self._pendingSceneImage = nil
  if staged ~= nil and self._pool ~= nil then
    pcall(self._pool.cancel, self._pool, staged.token)
  end
  -- Pre-enrolled upload tickets never outlive their launch: the worker
  -- interest behind an undrawn ticket is discarded instead of retained
  -- unclaimed, and the next launch enrolls its own paths.
  if self._pool ~= nil then
    for path, entries in pairs(self._pendingUploads) do
      self._pendingUploads[path] = nil
      for _, entry in ipairs(entries) do
        pcall(self._pool.cancel, self._pool, entry.token)
      end
    end
  else
    self._pendingUploads = {}
  end
  self._enrolledUploads = {}
  -- Per-launch views and leaf records release with the launch: the next
  -- launch adopts fresh entry maps while the verified core persists.
  self._launchManifest = nil
  self._launchLeafRecords = { trainerPictures = {}, battleBalls = {}, evolution = nil }
  self._launchId = nil
  self._descriptor = nil
  self._battleSpeed = 1
  self._pendingFailed = false
  self._pendingBuild = false
  self._portDisposed = false
  self._recoveryPointerId = nil
  self._screen = nil
  self._port = nil
  self._innerPort = nil
  self._lastStatus = nil
  self._revealingBattle = false
  self._coverWhite = false
  self._entrySourceVisible = false
  self._musicStarted = false
  self._musicNote = nil
  self._musicBankIds = nil
  self._cryBankIds = nil
  self._musicRole = nil
  self._resultMusicPlayed = false
  self._transitionFailed = false
end

-- Releases the active native task and both launch-owned field slots exactly
-- once, including completion, failure, and envelope disposal.
function FieldBattlePresentation:_disposeTransition()
  local transition = self._transition
  self._transition = nil
  self._transitionContext = nil
  if transition ~= nil then
    transition:dispose()
  end
  local capture = self._transitionCapture
  self._transitionCapture = nil
  if capture ~= nil then
    capture:dispose()
  end
  local spare = self._transitionCaptureSpare
  self._transitionCaptureSpare = nil
  if spare ~= nil and spare ~= capture then
    spare:dispose()
  end
end

-- Whether the encounter compositor provably covers the ordinary field
-- world this frame: the launch owns a running transition with published
-- planes, and the current effect frame draws its full-viewport motion-blur
-- composite with replace and no wipe. A read-only query for the field
-- composition owner; it never advances, accepts, or releases anything.
---@return boolean true only when the ordinary world draw is demonstrably hidden
function FieldBattlePresentation:replacesFieldWorld()
  if self._transitionFailed then
    return false
  end
  local transition = self._transition
  if transition == nil then
    return false
  end
  local statusOk, status = pcall(function()
    return transition:status()
  end)
  if not statusOk or type(status) ~= "table" or status.phase ~= "running" then
    return false
  end
  local capture = self._transitionCapture
  if capture == nil or capture._disposed == true then
    return false
  end
  local frameOk, frame = pcall(function()
    return transition:frame()
  end)
  if not frameOk or type(frame) ~= "table" then
    return false
  end
  if frame.motionBlur == nil or frame.motionBlur._disposed == true then
    return false
  end
  if frame.wipe ~= nil then
    return false
  end
  local blendAlpha = frame.blendAlpha
  if blendAlpha ~= nil and blendAlpha < 16 then
    return false
  end
  return true
end

-- Idempotent release of the envelope lifetime: the live screen releases
-- exactly once while borrowed field font, window, and audio services stay
-- usable for their owner. The factory binding belongs to the field
-- lifetime and is removed there, never here.
function FieldBattlePresentation:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:cancelPointerCapture()
  local screen = self._screen
  if screen ~= nil then
    local _, _ = pcall(function()
      return screen:dispose()
    end)
  end
  -- Battle closure returns every shared borrow exactly once; the shared
  -- owner alone frees physical images, so no raw image release runs here.
  -- Launch leases go back unless a warm pin still owns them; pins
  -- release separately below so a mid-launch disposal never frees a
  -- pinned borrow twice.
  local pool = self._pool
  for key, pooled in pairs(self._leases) do
    self._leases[key] = nil
    if pool ~= nil and self._warmPinned[key] == nil then
      pool:release(pooled.lease)
    end
  end
  for key, pinned in pairs(self._warmPinned) do
    self._warmPinned[key] = nil
    if self._warmPaths ~= nil then
      self._warmPaths[key] = nil
    end
    if self._warmSamplers ~= nil then
      self._warmSamplers[key] = nil
    end
    if pool ~= nil then
      pool:release(pinned.lease)
    end
  end
  for key, _ in pairs(self._imageFailures) do
    self._imageFailures[key] = nil
  end
  cancelWarmTickets(self)
  self._warmParticles = {}
  self._warmDesired = nil
  self._warmFailed = {}
  self._warmPlan = nil
  self._warmPlanFailure = nil
  self._warmBg3Key = nil
  self._warmBg3 = nil
  self._warmFailure = nil
  self:_dropLaunch()
  self._manifestDocs = {}
  local owner = self._paletteOwner
  if owner ~= nil then
    self._paletteOwner = nil
    owner:dispose()
  end
  self._cover = 0
  self._accumulator = 0
end

return FieldBattlePresentation
