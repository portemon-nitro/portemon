-- One interactive battle screen over the real battle runtime. Owns
-- command, selection, narration, cue playback and the child slot for a
-- single launch: it forwards accepted choice fragments through the
-- injected submit boundary, plays ordered delivery packets through its
-- cue player, resolves paired complete plans through the shared
-- presentation session, and exposes a detached view with truthful
-- readiness. It never owns battle calculations or persistence; draw
-- calls are read-only and the fixed clock is the only thing that
-- advances presentation. Input after disposal is dropped, never
-- applied.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")
local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleBallParticles = require("game.hgss.src.battle.BattleBallParticles")
local BattleEncounterParticles = require("game.hgss.src.battle.BattleEncounterParticles")
local BattleFinger = require("game.hgss.src.battle.BattleFinger")
local BattlePresentationAssets = require("game.hgss.src.battle.BattlePresentationAssets")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local BattlePresentationFlow = require("game.hgss.src.battle.BattlePresentationFlow")
local MonCache = require("libs.assets.src.MonCache")
local BattleViewRoster = require("game.hgss.src.battle.BattleViewRoster")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local BattleBagPockets = require("game.hgss.src.battle.BattleBagPockets")
local BattleChildApplications = require("game.hgss.src.battle.BattleChildApplications")
local EvolutionScenePresenter = require("game.hgss.src.battle.EvolutionScenePresenter")
local BattleScreenInterface = require("game.hgss.src.battle.BattleScreenInterface")
local BattleStagedText = require("game.hgss.src.battle.BattleStagedText")
local BattleSubflows = require("game.hgss.src.battle.BattleSubflows")
local BattleTimeline = require("game.hgss.src.battle.BattleTimeline")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local Rgb555 = require("libs.codec.src.Rgb555")

---@class BattleScreenState.GraphicsScope
---@field host table<string, unknown> borrowed host graphics namespace
---@field graphics table<string, unknown> forwarder counting push/pop scopes over the host
---@field outstanding integer scopes pushed through the forwarder and not yet popped

---@class BattleScreenState
---@field _launchId string owning launch identity
---@field _manifest table<string, unknown> planning manifest behind the demand
---@field _model table<string, unknown> detached view boundary behind the launched battle
---@field _submit fun(reply: table<string, unknown>): boolean, table<string, unknown>? accepted-choice boundary
---@field _measureDisplay fun(): table<string, unknown> live display facts
---@field _text table<string, unknown> borrowed text services
---@field _windows table<string, unknown> borrowed window services
---@field _audio table<string, unknown> semantic sound boundary
---@field _battleAudio BattleAudio launch-scoped voice operations over the sound boundary
---@field _legacyAudio boolean true while the sink voices string roles without a cry port
---@field _monCatalog table<string, unknown>? borrowed immutable mon catalog behind cry identities, move names, and experience spans
---@field _itemCatalog table<string, unknown>? borrowed immutable item catalog behind pocket mapping
---@field _bagCursor table<string, unknown>? borrowed runtime-only field bag cursor behind the last-used shortcut
---@field _monIconProvider table<string, unknown>? borrowed field icon page provider behind the command icon
---@field _contestHeld { species: string, form: integer, gender: string, level: integer, iconKey: string }? frozen held-catch display facts for a contest launch, nil with no held catch
---@field _battleMenus table<string, unknown>? borrowed native battle menu renderers and manifests
---@field _summary table<string, unknown>? field-owned SummaryScreenState dependencies for evolution learning
---@field _namingProvider table<string, unknown>? borrowed field naming services behind the capture nickname screen
---@field _assets BattlePresentationAssets per-launch preparation leases
---@field _timeline BattleTimeline ordered visible-cue player
---@field _player table<string, unknown> battle-private native animation interpreter over the live scene
---@field _splRandomState table<string, integer>? borrowed boot stream record shared by one boot
---@field _hapticFeedback fun(kind: string, source: string?)? borrowed host haptic effect callable, presentation-only
---@field _nativeHandles table<table<string, unknown>, table<string, unknown>> native occurrence tracks by player handle or pending token
---@field _nativeVoices table<string, table<string, unknown>> staged player voices by name behind launch-owned stops
---@field _nativeVoiceArmed table<string, boolean> per-play fast-rate arming behind sound-task completion
---@field _waitingCueVoice table<string, unknown>? cry handle blocking the next timeline cue
---@field _nativeRouting boolean true while the effects collaborator routes native cues
---@field _liveEffectHandle table<string, unknown>? player handle behind the running occurrence
---@field _liveEffectRecord table<string, unknown>? loaded effect record behind the running occurrence
---@field _session ApplicationPresentation per-open presentation session
---@field _subflows BattleSubflows battle-local child coordinator
---@field _partySnapshot table<integer, table<string, unknown>>? latest detached own-party facts
---@field _inventorySnapshot table<string, integer>? latest detached battle stock
---@field _sealedBagPocket integer? battle pocket behind the last sealed bag item
---@field _bagSlotOrder string[]? latest detached bag slot order behind battle-bag listing
---@field _viewOut table<string, unknown> retained paint view rewritten in place
---@field _viewScratch table<string, table<string, unknown>> retained paint view parts by name
---@field _buildingRetained boolean true while the retained paint view builds
---@field _viewRevision integer revision of the retained paint view
---@field _resolvedRevision integer? retained paint view revision behind the resolved plan
---@field _resolvedView table<string, unknown>? paint view behind the resolved plan
---@field _publishedDrawSnapshot table<string, unknown>? retained snapshot behind the published plan
---@field _publishedPaint table<string, unknown> paint state behind the published plan
---@field _resolvedPaint table<string, unknown> paint state behind the resolved plan
---@field _snapshotDirty boolean true while the retained snapshot needs rebuilding
---@field _terrainSpritesOut table<string, unknown> retained terrain sprite views rewritten in place
---@field _terrainKeys table<string, string> terrain sprite drawable keys by side
---@field _menuFacts table<string, unknown> retained menu command and move facts
---@field _staticViewParts table<string, unknown>? manifest-derived retained view sections
---@field _viewBattlersScratch table<integer, table<string, unknown>>? reused retained battler list
---@field _viewOpeningScratch table<string, unknown>? reused retained opening presentation
---@field _paletteRosterScratch { battlers: table<integer, table<string, unknown>> } reused palette roster scratch
---@field _paletteOpeningScratch table<string, unknown>? reused opening presentation behind palette staging
---@field _leavesStagedView table<string, unknown>? paint view whose staged leaves were verified
---@field _commandPromptName string? battler name behind the cached command prompt
---@field _commandPromptText string? cached formatted command prompt
---@field _entryArtReadyRequest table<string, unknown>? request whose entry art resolved
---@field _entryArtReadyFocus boolean? keyboard focus behind the resolved entry art
---@field _sceneAccum number accepted seconds banked toward the next scene step
---@field _timelineProbes table<string, unknown>? timeline collaborator callbacks
---@field _mode string closed controller mode
---@field _selection string? highlighted semantic identity
---@field _commandX integer source main-menu cursor column behind keypad focus
---@field _commandY integer source main-menu cursor row behind keypad focus
---@field _savedCommandCursor table<integer, { x: integer, y: integer }> per-combatant main-menu cursor memory
---@field _savedMoveCursor table<integer, { x: integer, y: integer }> per-combatant fight-menu cursor memory
---@field _savedTargetCursor table<integer, { id: string, range: string }> per-combatant target cursor memory
---@field _keyboardFocus boolean true while the last battle-menu input came from keys
---@field _armed table<string, unknown>? pressed control awaiting release
---@field _buttonFeedback table<string, unknown>? native release feedback task owning a pending activation
---@field _child table<string, unknown>? open child intent
---@field _request table<string, unknown>? mirrored open request
---@field _openRequestPoll (fun(): string, table<string, unknown>?)? borrowed tri-state runtime open-request poll behind external answers
---@field _options table<string, unknown>? latest decision options for the open request
---@field _actorIndex integer one-based cursor into the mirrored request actors
---@field _staged table<integer, table<string, unknown>> staged choice fragments by request position
---@field _lastStaged integer? request position behind the latest staged fragment
---@field _targetCandidates table<integer, table<string, unknown>>? projected target variants behind the pending move
---@field _lastTargetSelection string? previous native target slot beneath cancel
---@field _targetGroup table<string, unknown>? native selected move target grouping
---@field _targetMenu { hits: table<string, true>, links: string[] }? native target buttons the open menu hits and links
---@field _targetRangeKey string? move range identity behind the open target choice
---@field _pendingMoveId string? move control identity behind the pending target choice
---@field _pendingFinal table<string, unknown>? retained final view behind playing cues
---@field _deferredPackets table<integer, table<string, unknown>> delivered packets waiting on staged leaf entries
---@field _pendingRequest table<string, unknown>? retained request behind playing cues
---@field _pendingResult table<string, unknown>? retained terminal result behind playing cues
---@field _outcomeMessages table<integer, table<string, unknown>>? source-selected terminal messages and waits
---@field _pendingRegistration table<string, unknown>? detached frozen first-catch facts behind the card
---@field _registrationChild table<string, unknown>? open battle-owned registration presentation
---@field _graphicsScope BattleScreenState.GraphicsScope? persistent scope-counting forwarder over the host graphics
---@field _drawResources table<string, unknown>? render resources rewritten per draw
---@field _registrationComplete boolean true once the card completes its terminal return
---@field _cardFade integer? parent-owned battle fade around the card: native MAIN_BG/MAIN_OBJ palette coefficient 0..16 (even steps, wait 1) climbing to black after the card announcement settles, holding black through the popup, then falling as the restored scene fades back in; nil while no card runs
---@field _restoredFadeArmed boolean true once the black handoff frame after a card presented, releasing the restored fade
---@field _cardFadeSub integer palette wait step 0..1 toward the next even coefficient (native wait=1, step=2)
---@field _capturePokepic integer? repeat-catch Pokepic fade coefficient 0..16 (one per source tick, native delay 0): the fresh specimen starts at black during the hold and fades in alongside the restored BG/OBJ fade; nil while the first-catch specimen stays lit or no capture owns the scene
---@field _pokedex table<string, unknown>? borrowed field presentation resource owner behind the card
---@field _registrationAudio table<string, unknown>? borrowed registration audio adapter behind the card
---@field _onResultMusic fun(word: string): boolean? bound terminal-music beat behind the outcome narration
---@field _resultMusicSent boolean true once the bound terminal-music beat fired for this screen
---@field _completion table<string, unknown>? open capture-nickname completion behind its bound identity
---@field _completionChild table<string, unknown>? composed native naming child behind the open completion
---@field _evolution EvolutionScenePresenter? evolution scene lane behind an open evolution completion
---@field _completionResult table<string, unknown>? sealed one-shot completion answer behind consumption
---@field _consumedCompletions table<string, boolean> consumed completion identities behind late-result refusal
---@field _terminalRequest table<string, unknown>? mirrored terminal request identity behind the completion barrier
---@field _introBuilt boolean opening cues queued
---@field _kind string battle kind wording for the opening narration
---@field _tutorial boolean true while the scripted lesson auto-plays its bag behind the tutorial finger
---@field _tutorialStep integer current lesson finger step in TUTORIAL_STEPS
---@field _tutorialTicks integer source ticks the current lesson menu has accepted input
---@field _tutorialPrompted integer? request identity whose lesson throw prompt already printed
---@field _tutorialAuthor { classKey: string, name: string, prompt: string }? lesson author resolved from the first delivered view
---@field _sceneKey string staged battle scene identity behind the launch
---@field _encounterSourceKey string? staged scene identity behind the installed encounter source, nil while unstaged
---@field _encounterPaletteRestoreType string? accepted native palette restore class for this launch
---@field _nativePaletteLayoutReady boolean true once the accepted MAIN_OBJ layout is staged
---@field _queue table<integer, table<string, unknown>> queued raw input batches
---@field _notice string? transient refusal banner
---@field _showTimelineMessage boolean whether a source-selected event message temporarily replaces the command prompt
---@field _signature string? measurement signature behind the published plan
---@field _cursorTick number keypad corner animation clock in real-time ticks (fractional at accelerated speeds)
---@field _cursorWasVisible boolean whether the previous published cursor was visible
---@field _cursorSelection string? selection owning the current corner animation
---@field _bagCursorTick number battle-bag corner shimmer clock in real-time ticks (fractional at accelerated speeds)
---@field _bagCursorIdentity string? focused bag page and control owning the current shimmer
---@field _wrapperCursorTick number battle-party wrapper corner shimmer clock in real-time ticks (fractional at accelerated speeds)
---@field _wrapperCursorIdentity string? focused wrapper page and control owning the current shimmer
---@field _activeEffectTick integer active player bob clock in presentation ticks
---@field _activeEffectRunning boolean whether the player selection bob is active
---@field _sourceAccum number accepted seconds banked toward the next source tick
---@field _menuRevealStep integer source menu reveal frame, 0 through 4
---@field _mainMenuShown table<integer, true> own battler positions whose main menu already slid in
---@field _battleSpeed integer frozen launch presentation speed factor behind voice holds
---@field _menuGateTicks integer source ticks until menu input opens
---@field _messageScrollY integer source BG1 message-window scroll from -51 to 0
---@field _menuPulseBlend number source palette blend coefficient from 0 through 16 (fractional at accelerated speeds)
---@field _menuPulseDirection 0|1 source palette pulse direction
---@field _iconAnimationTick number mon icon animation clock in real-time ticks (fractional at accelerated speeds)
---@field _scene table<string, unknown> native visual-state owner for entry travel and scroll
---@field _pictureAnimSeqSeen table<string, integer> last restarted picture-animation sequence by activation identity
---@field _battleAnimationsOn boolean false while the launch disables battle animations
---@field _encounterParticles BattleEncounterParticles encounter terrain particle systems driven by the opening animation
---@field _ballParticles BattleBallParticles ball send-out and capture particle systems driven by the cue timeline
---@field _gaugeVisuals table<string, { sideType: integer, kind: string }> active native HUD gauge task destinations
---@field _sceneHasBackground boolean true after staged BG3 state installs
---@field _fadedIntroImage table<string, unknown>? live faded intro upload while the encounter fade runs
---@field _fadedIntroFrame integer? encounter frame behind the live faded upload
---@field _fadedIntroSource table<string, unknown>? stable intro source indices behind the published generation
---@field _fadedIntroPaletteWords integer[]? main BG words sampled by the published intro raster
---@field _fadedIntroUnavailable boolean true once faded uploads prove unavailable this launch
---@field _paletteDrawableFrame integer? encounter frame behind the published indexed palette images
---@field _paletteRasterCache table<string, { sourceMap: table<string, unknown>, source: table<string, unknown>, used: table<integer, boolean>, words: table<integer, integer>, palette: string }> stable indexed sources with per-key used-slot signatures
---@field _paletteCommitted { version: integer, entries: { key: string, variant: string|table<string, unknown> }[] }? last fully published visible key set behind the fast-path skip
---@field _paletteSceneLayer table<string, unknown>? staged scene layer owning the cached signatures
---@field _outcomeDone boolean terminal narration and timed holds have settled
---@field _lastPlayerName string? source player trainer name retained from detached views
---@field _error string? failure context
---@field _disposed boolean
local BattleScreenState = {}
BattleScreenState.__index = BattleScreenState
local BattleMenuRegions = require("game.hgss.src.battle.BattleMenuRegions")

-- One accepted HGSS source tick shared with the field session.
BattleScreenState.SOURCE_FRAME = SourceTick.DT

-- Native command navigation follows the source 3x2 cursor grid
-- (battle_input.c sCursorArrayMainMenu): the upper row is one wide Fight
-- button and the lower row holds Bag, Run, and Pokemon. Keypad motion
-- clamps at the grid edges; a horizontal edge on the Fight row wraps to
-- the lower-row ends, and pushing up from Run is a native no-op. Grid
-- cells name ordinary slots so special contexts navigate by the slot
-- their command replaces: safari, pal-park, and bug-contest keep the
-- same four-slot touch topology with swapped labels.
local COMMAND_GRID = {
  { "fight", "fight", "fight" },
  { "bag", "run", "pokemon" },
}
local COMMAND_GRID_WIDTH = 3
local COMMAND_GRID_HEIGHT = 2

-- Source cursor cell behind one ordinary command slot: the touch
-- rectangle the native cursor frames, inset by the source cursor.
local COMMAND_SLOT_CELLS = {
  fight = { x = 0, y = 0 },
  bag = { x = 0, y = 1 },
  pokemon = { x = 2, y = 1 },
  run = { x = 1, y = 1 },
}

-- Compact single-pane command navigation follows the drawn two-by-two
-- grid (Fight/Bag over Pokemon/Run): keypad motion walks its own rows
-- and columns and clamps at the grid edges. Grid cells name ordinary
-- slots so special contexts navigate by the slot their command
-- replaces, like the paired grid.
local COMPACT_COMMAND_GRID = {
  { "fight", "bag" },
  { "pokemon", "run" },
}
local COMPACT_COMMAND_WIDTH = 2
local COMPACT_COMMAND_HEIGHT = 2

-- Compact cursor cell behind one ordinary command slot, mirroring
-- COMMAND_SLOT_CELLS for the paired layout.
local COMPACT_SLOT_CELLS = {
  fight = { x = 0, y = 0 },
  bag = { x = 1, y = 0 },
  pokemon = { x = 0, y = 1 },
  run = { x = 1, y = 1 },
}

-- Native target-cursor priority behind the opening cell
-- (battle_input.c BattleInput_CursorMove_TargetMenu): the upper-left
-- foe, the upper-right foe, the lower-left ally, else the lower-right
-- ally. Cells name source buttons, not target-choice ordinals.
local TARGET_PRIORITY = { "target:3", "target:1", "target:0", "target:2" }

-- Source target text slots are positional and do not share target-choice
-- ordinals. Target button i names battler type i + 2
-- (BattleInput_CreateTargetMenuObjects reads battlerIds[2 + i]).
local TARGET_CONTROL_BY_SIDE_TYPE = {
  [0] = "target:1",
  [2] = "target:0",
  [3] = "target:1",
  [4] = "target:2",
  [5] = "target:3",
}

-- sMoveRangeHitMons by BattleMenuTargetType: the buttons a move range
-- hits, by target button (battle_input.c).
local TARGET_MENU_HITS = {
  [0] = { true, true, true, true },
  [1] = { false, true, false, true },
  [2] = { false, true, true, true },
  [3] = { true, true, true, true },
  [4] = { true, false, false, false },
  [5] = { true, false, true, false },
  [6] = { false, false, true, false },
  [7] = { true, true, false, true },
  [8] = { false, true, true, true },
  [9] = { true, true, false, true },
  [10] = { true, false, true, false },
  [11] = { false, true, false, true },
}

-- The TARGET_ANY family selects only the pressed button
-- (BattleInput_GetMonsHitBySelectedTarget); every other target type
-- selects all its hit buttons together.
local TARGET_MENU_SINGLE = { [0] = true, [8] = true, [9] = true, [10] = true, [11] = true }

-- Button pairs BattleInput_DrawTargetLinkTiles joins, in source order.
local TARGET_LINKS = {
  { "target:0", "target:2" },
  { "target:0", "target:3" },
  { "target:1", "target:2" },
  { "target:1", "target:3" },
}

-- BattleInput_GetTargetSelectionType: the menu target type behind a move
-- range for the acting battler type (2 left, 4 right).
---@param range integer native move range
---@param battlerType integer acting battler type
---@return integer? BattleMenuTargetType, nil for a range the menu does not know
local function targetSelectionType(range, battlerType)
  local right = battlerType == 4
  if range == 0 then
    return right and 9 or 8
  elseif range == 1 or range == 2 or range == 16 then
    return right and 6 or 4
  elseif range == 4 or range == 128 then
    return 1
  elseif range == 8 then
    return right and 7 or 2
  elseif range == 256 then
    return right and 4 or 6
  elseif range == 64 then
    return 3
  elseif range == 512 then
    return 10
  elseif range == 32 then
    return 5
  elseif range == 1024 then
    return 11
  end
  return nil
end

-- Launch kind behind the staged menu mode: safari, pal-park, and
-- bug-contest swap the native command labels; every other kind keeps
-- the standard label family.
local KIND_MENU_MODE = {
  safari = "safari",
  ["pal-park"] = "pal-park",
  ["bug-contest"] = "bug-contest",
}

-- Launch kind behind the command identity surface. Ordinary kinds keep
-- the four native commands. Safari and pal-park throw balls, bait, and
-- mud instead of fighting with moves; bug-contest fights normally but
-- throws contest balls from the bag slot. The catching tutorial only
-- reaches its scripted fight-then-bag sequence, and frontier and link
-- battles disallow fleeing, so none offers the full ordinary set.
-- Unknown launch kinds keep the ordinary surface they always showed.
local KIND_COMMANDS = {
  safari = { "safari-ball", "safari-bait", "safari-mud", "run" },
  ["pal-park"] = { "pal-park-ball", "safari-bait", "safari-mud", "run" },
  ["bug-contest"] = { "fight", "bug-contest-ball", "pokemon", "run" },
  tutorial = { "fight", "bag" },
  frontier = { "fight", "bag", "pokemon" },
  link = { "fight", "bag", "pokemon" },
}

local ORDINARY_COMMANDS = { "fight", "bag", "pokemon", "run" }

-- Lesson finger steps (battle_input.c BattleInput_CatchingTutorialMain):
-- FIGHT, then the first move, then BAG on every later command menu. Each
-- spot is the finger's sub-screen sprite center, and `lead` counts the
-- menu ticks before the finger arms (CB_Bag waits 61 ticks first).
local TUTORIAL_STEPS = {
  { mode = "command", id = "fight", x = 128, y = 59, lead = 0 },
  { mode = "moves", id = "move:0", x = 64, y = 21, lead = 0 },
  { mode = "command", id = "bag", x = 40, y = 145, lead = 61 },
}
local TUTORIAL_THROW_STEP = 3

-- The player's friend fights the lesson (BattleSetup_New_Tutorial): the
-- player-side profile takes the player's opposite trainer gender and the
-- name the tutorial-author route selects by the player's gender. The
-- throw prompt follows the author's gender.
local TUTORIAL_AUTHORS = {
  PKMN_TRAINER_ETHAN = { classKey = "PKMN_TRAINER_LYRA", variant = "malePlayer", prompt = "female-author" },
  PKMN_TRAINER_LYRA = { classKey = "PKMN_TRAINER_ETHAN", variant = "femalePlayer", prompt = "male-author" },
}

-- Surface slot behind the staged label key: the label family is keyed
-- by ordinary slot even when the command identity is specialized.
local SURFACE_LABEL_KEYS = { "fight", "bag", "pokemon", "run" }

local MOVE_NAV = {
  ["move:0"] = { up = "move:0", down = "move:2", left = "move:0", right = "move:1" },
  ["move:1"] = { up = "move:1", down = "move:3", left = "move:0", right = "move:1" },
  ["move:2"] = { up = "move:0", down = "cancel", left = "move:2", right = "move:3" },
  ["move:3"] = { up = "move:1", down = "cancel", left = "move:2", right = "move:3" },
  cancel = { up = "move:2", down = "cancel", left = "cancel", right = "cancel" },
}

-- Float slack so an accepted-time sum landing exactly on a source-tick
-- boundary never strands a stale full tick in the source accumulator.
local SOURCE_TICK_EPSILON = 1e-12

-- Collects the staged battle-music and interface role symbols behind the
-- launch demand: every staged wild, trainer, rival, and select symbol the
-- manifest verifies. A planning manifest stages no roles and demands
-- none; the preparation services fail closed on unstaged roles where
-- pixels are actually required.
---@param manifest table<string, unknown> staged or planning presentation manifest
---@param musicRole string? chosen battle-music symbol behind the exact demand closure
---@return string[] staged audio role symbols
local function stagedAudioRoles(manifest, musicRole)
  if type(musicRole) == "string" and musicRole ~= "" then
    -- The exact launch demand stages only its chosen music closure
    -- beside the interface role: unrelated battle tracks never ride.
    local roles = { musicRole }
    if
      type(manifest) == "table"
      and manifest.verified == true
      and type(manifest.audioRoles) == "table"
      and type(manifest.audioRoles.select) == "string"
      and manifest.audioRoles.select ~= musicRole
    then
      roles[#roles + 1] = manifest.audioRoles.select
    end
    for _, symbol in pairs(BattleAudio.SINK_SOUNDS) do
      roles[#roles + 1] = symbol
    end
    table.sort(roles)
    return roles
  end
  local roles = {}
  if type(manifest) == "table" and type(manifest.hud) == "table" and type(manifest.audioRoles) == "table" then
    for _, role in ipairs({ "wild", "trainer", "rival", "select" }) do
      if type(manifest.audioRoles[role]) == "string" then
        roles[#roles + 1] = manifest.audioRoles[role]
      end
    end
    for _, symbol in pairs(BattleAudio.SINK_SOUNDS) do
      roles[#roles + 1] = symbol
    end
  end
  table.sort(roles)
  return roles
end

---@param value unknown
---@return unknown detached copy without shared mutable state
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

local stagedBattleText = BattleStagedText.decode

---@param screen BattleScreenState screen owning the staged message manifest
---@param key string semantic battle message key
---@param substitutions string[] source substitutions in message order
---@param printerControls BattleStagedText.PrinterControls? collector for the source printer controls
---@return string decoded source battle text
local function resolveBattleText(screen, key, substitutions, printerControls)
  return stagedBattleText(screen._manifest, key, substitutions, printerControls)
end

-- Maps one consumed battle item key to the first battle pocket holding
-- it, for the last-used shortcut the browser validates: pocket order
-- follows the shared pocket table, so single-pocket items land exactly
-- and multi-pocket items land deterministically. Unknown or pocketless
-- items map to nothing instead of naming an unstockable shortcut.
---@param screen BattleScreenState screen owning the borrowed item catalog
---@param itemKey string consumed battle item key under mapping
---@return integer? zero-based battle pocket index, nil without a pocket
local function lastUsedPocket(screen, itemKey)
  local catalog = screen._itemCatalog --[[@as table<string, unknown>?]]
  if type(catalog) ~= "table" then
    return nil
  end
  local lookup = catalog.item --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>?]]
  if type(lookup) ~= "function" then
    return nil
  end
  local ok, definition = pcall(lookup, catalog, itemKey)
  if not ok or type(definition) ~= "table" then
    return nil
  end
  local mask = tonumber(definition.battlePocket) --[[@as integer?]]
  if mask == nil then
    return nil
  end
  local pockets = BattleBagPockets.pocketsForMask(mask)
  return pockets[1]
end

-- Reads the zero-based battle pocket off a sealed browser exit cursor:
-- the pocket the item was actually used from. Anything else seals
-- without one, and the shortcut falls back to catalog order.
---@param cursor unknown sealed cursor snapshot under reading
---@return integer? battle pocket behind the seal, nil without one
local function sealedBagPocket(cursor)
  if type(cursor) ~= "table" then
    return nil
  end
  local pocket = (cursor --[[@as table<string, unknown>]]).pocket
  if type(pocket) == "number" and pocket % 1 == 0 and pocket >= 0 and pocket <= 3 then
    return pocket
  end
  return nil
end

---@class BattleScreenState.Options
---@field launchId string owning launch identity
---@field manifest table<string, unknown> planning manifest behind the demand
---@field model table<string, unknown> detached opening and packet boundary
---@field submit fun(reply: table<string, unknown>): boolean, table<string, unknown>? accepted-choice boundary
---@field openRequest (fun(): string, table<string, unknown>?)? borrowed tri-state runtime open-request poll behind external answers
---@field onResultMusic fun(word: string): boolean? bound terminal-music beat behind the outcome narration
---@field measureDisplay fun(): table<string, unknown> live display facts
---@field assets BattlePresentationAssets.Services preparation services carrying prepare/drawable/release
---@field text table<string, unknown> borrowed text services
---@field windows table<string, unknown> borrowed window services
---@field audio table<string, unknown> semantic sound boundary
---@field pokedex table<string, unknown>? borrowed field presentation resource owner behind the card
---@field registrationAudio table<string, unknown>? borrowed registration audio adapter behind the card
---@field itemCatalog table<string, unknown>? borrowed immutable item catalog for battle bag grouping
---@field monCatalog table<string, unknown>? borrowed immutable mon catalog for machine display facts
---@field bagCursor table<string, unknown>? borrowed runtime-only field bag cursor behind the last-used shortcut
---@field monIconProvider table<string, unknown>? borrowed field icon page provider for presented battle composition
---@field battleMenus table<string, unknown>? borrowed field-owned native menu renderers and manifests
---@field summary table<string, unknown>? borrowed field Summary application dependencies for evolution learning
---@field namingProvider table<string, unknown>? borrowed field naming services behind the capture nickname screen
---@field textSpeed string? narration pace for this launch, defaulting to the middle pace
---@field battleSpeed integer? frozen launch presentation speed factor, defaulting to single rate
---@field battleScene boolean? scene choice for this launch, defaulting to On for previous callers
---@field musicRole string? chosen battle-music symbol behind the exact demand closure
---@field musicBanks integer[]? chosen track bank identities behind the demand
---@field animationRngState table<string, unknown>? detached launch visual-stream capture behind the shared seed
---@field splRandomState table<string, integer>? borrowed boot stream record shared by one boot
---@field hapticFeedback fun(kind: string, source: string?)? optional host haptic effect callable, presentation-only
---@field overrides table<string, unknown>? per-instance scene/frame/case inputs

-- The battle screen owns one animation player and its per-launch
-- effect services behind the live cue clock. The timeline sequences
-- native-effect cues, the player runs the selected programs on the
-- live scene, and this owner demands and loads exact selected
-- effects, maps accepted packets onto frozen visual-topology playback, polls real
-- completion or failure, and retires every handle exactly once. The
-- player, task factory, and asset holder are injected collaborators,
-- never clones; there is no second scheduler and no gameplay event
-- field.

---@param screen BattleScreenState owning screen behind failure reporting
---@param reason string terminal failure context under latching
local function failNative(screen, reason)
  if screen._mode == "failed" then
    return
  end
  screen._mode = "failed"
  screen._error = reason
end

-- Polls one owned voice for completion. An unanswerable completion
-- query fails the screen with launch and voice provenance instead of
-- parking behind a wait the sink can never release: a sink that stages
-- voices but answers no completion query is a bug, never a silent hold.
-- Legacy sinks never reach this poll; their callers release first.
---@param screen BattleScreenState owning screen behind voice routing
---@param handle table<string, unknown> owned voice handle under query
---@param name unknown voice identity behind failure context
---@return boolean complete true once the owned voice needs no further wait
local function ownedVoiceComplete(screen, handle, name)
  local ok, done = pcall(screen._battleAudio.voiceComplete, screen._battleAudio, handle)
  if not ok then
    failNative(
      screen,
      "battle voice "
        .. tostring(name)
        .. " failed for launch "
        .. screen._launchId
        .. ": unanswerable completion query: "
        .. tostring(done)
    )
    return false
  end
  return done == true
end

---@param screen BattleScreenState owning screen behind voice routing
---@return integer battle sequence tempo ratio behind accelerated effects
local function battleTempoRatio(screen)
  return BattleAudio.tempoRatioForSpeed(screen._battleSpeed)
end

---@param screen BattleScreenState owning screen behind voice routing
---@param name unknown staged voice identity under playback
---@param extra unknown? voice operands behind playback
---@return string staged voice key under monitoring
local function nativeVoicePlay(screen, name, extra)
  assert(type(name) == "string" and name ~= "", "player voices play by name")
  local handle
  if type(extra) == "table" and extra.kind == "cry" then
    assert(type(extra.combatant) == "number", "animation cries name their attacker")
    local battler = nil
    for _, record in ipairs(screen._timeline:battlers()) do
      if record.combatant == extra.combatant then
        battler = record
        break
      end
    end
    assert(battler ~= nil and type(battler.species) == "string", "animation cries need the attacker's species")
    if screen._legacyAudio then
      screen._nativeVoices[name] = screen._battleAudio:playEffect("cry:" .. battler.species)
      screen._nativeVoiceArmed[name] = nil
      return name
    end
    -- Animation cries always name the default forme: the source cry
    -- entry discards its form argument for the base-form cry.
    handle = screen._battleAudio:playCry({
      species = screen:_crySpecies(battler),
      speciesKey = battler.species,
      form = 0,
      pattern = extra.pattern,
      pan = extra.pan,
      volume = extra.volume,
    })
  elseif type(extra) == "number" then
    handle = screen._battleAudio:playEffect(name, extra --[[@as integer]], battleTempoRatio(screen))
  else
    -- Sound-task operand records (pan motion, repeats) drive the task
    -- itself; the voice starts unpanned.
    assert(extra == nil or type(extra) == "table", "player voice operands are a pan or a task record")
    handle = screen._battleAudio:playEffect(name, nil, battleTempoRatio(screen))
  end
  screen._nativeVoices[name] = handle
  screen._nativeVoiceArmed[name] = nil
  return name
end

---@param screen BattleScreenState owning screen behind voice routing
---@param name unknown staged voice identity under release
local function nativeVoiceStop(screen, name)
  local handle = screen._nativeVoices[name]
  if handle == nil then
    return
  end
  screen._nativeVoices[name] = nil
  -- Launch-owned handles only: a sink without a stop port reports its
  -- shared-player reality through stopVoice instead of raising.
  screen._battleAudio:stopVoice(handle)
end

---@param screen BattleScreenState owning screen behind voice routing
---@param name unknown staged voice identity under query
---@return boolean complete true once the owned voice needs no further wait
local function nativeVoiceFinished(screen, name)
  -- Above single rate native voices never gate source progress either:
  -- move-animation occurrences retire on their tick-scaled tasks while
  -- the voice keeps playing in real time. Sound tasks arm on their
  -- first unfinished observation before a finished one can complete
  -- them, so each fresh play reports one unfinished tick before the
  -- fast-rate release; without that single arming tick every fast voice
  -- would read as never-armed and escape instead of retiring.
  if screen._battleSpeed > 1 then
    local handle = screen._nativeVoices[name]
    if handle == nil then
      return true
    end
    if screen._nativeVoiceArmed[name] ~= true then
      screen._nativeVoiceArmed[name] = true
      return false
    end
    return true
  end
  local handle = screen._nativeVoices[name]
  if handle == nil then
    return true
  end
  return ownedVoiceComplete(screen, handle, name)
end

---@param screen BattleScreenState owning screen behind voice routing
---@return table<string, unknown> narrow player voice collaborator over the launch battle audio
local function nativeVoiceAdapter(screen)
  ---@param name unknown staged voice identity under playback
  ---@param extra unknown? voice operands behind playback
  ---@return string staged voice key under monitoring
  local function play(name, extra)
    return nativeVoicePlay(screen, name, extra)
  end
  ---@param name unknown staged voice identity under release
  local function stop(name)
    nativeVoiceStop(screen, name)
  end
  ---@param name unknown staged voice identity under query
  ---@return boolean complete true once the owned voice needs no further wait
  local function isFinished(name)
    return nativeVoiceFinished(screen, name)
  end
  ---@param pan integer converted source pan for every effect player
  local function setEffectPan(pan)
    screen._battleAudio:setEffectPan(pan)
  end
  return { play = play, stop = stop, isFinished = isFinished, setEffectPan = setEffectPan }
end

---@param screen BattleScreenState owning screen behind lease routing
---@return table<string, unknown> narrow player resource collaborator behind resolve and release
local function nativeResourceAdapter(screen)
  local adapter = {}
  ---@param key unknown semantic resource key under resolving
  ---@return table<string, unknown>? occurrence lease, nil when the holder refuses
  function adapter.resolve(key)
    assert(type(key) == "string" and key ~= "", "effect leases resolve by key")
    local record = screen._liveEffectRecord
    if record ~= nil and type(record.resources) == "table" and record.resources[key] ~= nil then
      -- Declared dependencies resolve through the effect-asset holder:
      -- textures upload with refcounted ownership and failures latch
      -- loud with launch, effect, and resource provenance.
      local lease = screen._assets:resolveEffectResource(record, key)
      return lease
    end
    -- Staging invariant: only keys declared by the live effect closure
    -- resolve through the holder. Anything else fails closed with launch,
    -- effect, and resource provenance instead of minting a synthetic
    -- journal token: an undeclared key is a broken closure, never a
    -- plumbable dependency. State-only visual task bodies stage no keys;
    -- they borrow player-held dependencies or touch scene state directly.
    local effectKey = type(record) == "table" and record.key or "no-live-effect"
    error(
      "unknown battle effect resource "
        .. key
        .. " for effect "
        .. tostring(effectKey)
        .. " for launch "
        .. tostring(screen._launchId),
      0
    )
  end
  ---@param lease unknown occurrence lease under release
  ---@return boolean? released
  ---@return string? terminal release failure, nil on success
  function adapter.release(lease)
    assert(type(lease) == "table", "effect leases release by their staged record")
    return screen._assets:releaseEffectResource(lease)
  end
  return adapter
end

---@param fault unknown player failure detail under rendering
---@return string readable provenance behind the failed occurrence
local function renderFault(fault)
  if type(fault) ~= "table" then
    return tostring(fault)
  end
  local detail = fault --[[@as table<string, unknown>]]
  return "instruction "
    .. tostring(detail.instructionIndex)
    .. " ("
    .. tostring(detail.op)
    .. "): "
    .. tostring(detail.reason)
end

---@param screen BattleScreenState owning screen behind effect admission
---@param record table<string, unknown> loaded staged effect record behind the admission
---@param effectKey string catalog key behind diagnosis
---@return boolean installed true once the scene carries the admitted root policy
local function installWrapperPolicy(screen, record, effectKey)
  -- The native script wrapper applies the admitted root's immutable
  -- display policy around its run: healthbar updates suspend while
  -- the policy names them, never hiding the HUD. A staged record
  -- without the complete policy is malformed generated data and
  -- fails with provenance instead of animating under a guessed one.
  local policy = record.displayPolicy --[[@as table<string, unknown>?]]
  if
    type(policy) ~= "table"
    or type(policy.suspendHealthbarUpdates) ~= "boolean"
    or type(policy.updateBattlerG3) ~= "boolean"
  then
    failNative(
      screen,
      "battle effect "
        .. effectKey
        .. " failed for launch "
        .. screen._launchId
        .. ": staged record carries no complete root display policy"
    )
    return false
  end
  screen._scene:setWrapperDisplayPolicy(policy --[[@as table<string, boolean>]])
  return true
end

---@param screen BattleScreenState owning screen behind wrapper restoration
local function restoreWrapperPolicy(screen)
  -- The wrapper restores the default on the source-defined exit or
  -- exceptional cancel so no retired root leaks suspension into the
  -- next admission. The default matches the source default branch.
  if screen._scene ~= nil then
    screen._scene:setWrapperDisplayPolicy({ suspendHealthbarUpdates = false, updateBattlerG3 = false })
  end
end

-- Drops one occurrence track under every identity it is filed by (its
-- pending token and its player handle) and closes its effect hold exactly
-- once, so cancellation or retirement through either alias returns the
-- same admission interest. A disposed screen's holder already returned it.
---@param screen BattleScreenState owning screen behind the occurrence
---@param track table<string, unknown> occurrence track under dropping
local function dropTrack(screen, track)
  if track.token ~= nil then
    screen._nativeHandles[track.token] = nil
  end
  if track.handle ~= nil then
    screen._nativeHandles[track.handle] = nil
  end
  local hold = track.hold
  track.hold = nil
  if hold == nil then
    return
  end
  local closed, failure = screen._assets:closeEffectHold(hold)
  if closed == nil and not screen._disposed then
    failNative(
      screen,
      "battle effect "
        .. tostring(track.effectKey)
        .. " failed for launch "
        .. screen._launchId
        .. ": admission release failure: "
        .. tostring(failure)
    )
  end
end

---@param screen BattleScreenState owning screen behind effect admission
---@param track table<string, unknown> occurrence track whose admission failed
---@param reason string terminal cause under diagnosis
---@return string phase always failed
local function failTrack(screen, track, reason)
  track.failed = true
  local hold = track.hold
  track.hold = nil
  if hold ~= nil then
    screen._assets:closeEffectHold(hold)
  end
  failNative(
    screen,
    "battle effect " .. tostring(track.effectKey) .. " failed for launch " .. screen._launchId .. ": " .. reason
  )
  return "failed"
end

-- Advances one occurrence toward its start: the staged closure is
-- demanded, the loaded program is validated against the frozen request
-- before anything is acquired, then the occurrence's own effect hold
-- borrows every declared texture and stages every named sound's required
-- sources. Pending keeps the occurrence parked behind its token without
-- advancing mechanics. Once usable, the root display policy installs and
-- the player starts the program; the hold stays with the occurrence until
-- it retires, cancels, or is refused.
---@param screen BattleScreenState owning screen behind effect admission
---@param track table<string, unknown> occurrence track carrying its cue and effect key
---@return string phase pending, started, or failed
local function advanceOccurrence(screen, track)
  local effectKey = track.effectKey --[[@as string]]
  local cue = track.cue --[[@as table<string, unknown>]]
  local request = cue.request --[[@as table<string, unknown>]]
  if track.record == nil then
    local ready, demandFailure = screen._assets:demandEffect(effectKey)
    if demandFailure ~= nil then
      return failTrack(screen, track, tostring(demandFailure))
    end
    if ready ~= true then
      return "pending"
    end
    local record, loadFailure = screen._assets:loadEffect(effectKey)
    if record == nil then
      return failTrack(screen, track, tostring(loadFailure))
    end
    local program = record.program --[[@as table<string, unknown>?]]
    if type(program) ~= "table" then
      return failTrack(screen, track, "no compiled program")
    end
    -- Reject any program whose task kind lacks a real factory body before
    -- anything stages.
    for _, kind in ipairs(program.taskKinds or {}) do
      if not BattleEffectTasks.supportsKind(kind) then
        return failTrack(screen, track, "task kind " .. tostring(kind) .. " has no real factory body")
      end
    end
    -- Required-context probe: a program declaring resolved move power
    -- admits only a request freezing the executed unsigned value. A
    -- missing or malformed fact fails with launch, effect, packet, and
    -- event provenance before anything stages.
    local frozen = request.playback --[[@as table<string, unknown>]]
    local frozenContext = frozen.context --[[@as table<string, unknown>?]]
    local required = record.requiredContext
    if type(required) == "table" and required.movePower ~= nil then
      local power = type(frozenContext) == "table" and frozenContext.movePower or nil
      if type(power) ~= "number" or power % 1 ~= 0 or power < 0 or power > 65535 then
        return failTrack(
          screen,
          track,
          "required movePower has no usable resolved value for packet "
            .. tostring(cue.packetId)
            .. " event "
            .. tostring(cue.eventSequence)
            .. " request ordinal "
            .. tostring((request.identity --[[@as table<string, unknown>]]).ordinal)
        )
      end
    end
    track.record = record
    track.hold = screen._assets:openEffectHold(effectKey)
  end
  local usable, holdFailure = screen._assets:advanceEffectHold(track.hold)
  if usable == nil then
    return failTrack(screen, track, tostring(holdFailure))
  end
  if usable ~= true then
    return "pending"
  end
  local record = track.record --[[@as table<string, unknown>]]
  -- The wrapper applies the admitted root display policy before the
  -- occurrence starts; refusal, completion, retirement, cancellation,
  -- and failure restore the default.
  if not installWrapperPolicy(screen, record, effectKey) then
    track.failed = true
    local hold = track.hold
    track.hold = nil
    screen._assets:closeEffectHold(hold)
    return "failed"
  end
  -- Admission consumes the ledgered frozen request: the selector already
  -- froze roots, context, and topology, so nothing here re-selects or
  -- repairs them. Playback carries no occurrence-derived seed: the running
  -- occurrence draws visual variation from the screen-owned battle visual
  -- stream, never from cue identity arithmetic.
  local frozen = request.playback --[[@as table<string, unknown>]]
  local playback = {
    launchId = cue.launchId,
    packetId = cue.packetId,
    identity = request.identity,
    event = cue.event,
    topology = frozen.topology,
    context = frozen.context,
  }
  screen._liveEffectRecord = record
  local handle, refusal = screen._player:start(playback, record.program)
  if handle == nil then
    screen._liveEffectRecord = nil
    restoreWrapperPolicy(screen)
    return failTrack(screen, track, "program refused admission: " .. tostring(refusal))
  end
  track.handle = handle
  screen._liveEffectHandle = handle
  screen._nativeHandles[handle] = track
  return "started"
end

---@param screen BattleScreenState owning screen behind effect admission
---@param cue table<string, unknown> native-effect cue carrying its ledgered frozen request
---@return table<string, unknown>? player handle or pending token, nil on terminal refusal
local function nativeEffectStart(screen, cue)
  if screen._disposed or screen._mode == "failed" then
    return nil
  end
  local request = cue.request --[[@as table<string, unknown>?]]
  local effectKey = cue.effectKey
  if type(request) == "table" and type(request.effectKey) == "string" then
    effectKey = request.effectKey --[[@as string]]
  end
  if type(effectKey) ~= "string" or effectKey == "" then
    return nil
  end
  if type(request) ~= "table" or type(request.playback) ~= "table" then
    failNative(
      screen,
      "battle effect "
        .. tostring(effectKey)
        .. " failed for launch "
        .. screen._launchId
        .. ": the cue carries no ledgered frozen request"
    )
    return nil
  end
  local track = { effectKey = effectKey, cue = cue }
  local phase = advanceOccurrence(screen, track)
  if phase == "failed" then
    return nil
  end
  if phase == "started" then
    return track.handle
  end
  -- Still staging: park behind a pending token that stays the stable track
  -- identity; status promotes once the occurrence's hold is usable, so
  -- pending stalls only presentation, never mechanics.
  local token = { pending = true }
  track.token = token
  screen._nativeHandles[token] = track
  return token
end

---@param screen BattleScreenState owning screen behind occurrence polling
---@param handleOrToken table<string, unknown> player handle or pending token under query
---@return string phase behind the hold: pending, running, waiting, complete, failed, or cancelled
local function nativeEffectStatus(screen, handleOrToken)
  local track = screen._nativeHandles[handleOrToken]
  if track == nil then
    -- Unknown or retired handles never settle silently: polling a
    -- handle the screen does not track fails the launch with provenance
    -- instead of parking the cue behind a pending that can never clear.
    failNative(
      screen,
      "battle effect handle for launch " .. screen._launchId .. " is unknown or retired; it never settles silently"
    )
    return "failed"
  end
  if track.failed == true then
    return "failed"
  end
  if track.handle == nil then
    local phase = advanceOccurrence(screen, track)
    if phase ~= "started" then
      return phase
    end
  end
  local phase = screen._player:status(track.handle)
  if phase == nil then
    track.failed = true
    failNative(
      screen,
      "battle effect "
        .. track.effectKey
        .. " failed for launch "
        .. screen._launchId
        .. ": its occurrence handle is unknown to the player; it never settles silently"
    )
    return "failed"
  end
  if phase == "failed" then
    -- A failed program never counts as a completed invisible
    -- animation: the screen fails with launch, effect, packet, and
    -- instruction provenance and releases through disposal.
    local fault = screen._player:failure(track.handle)
    local holderError = screen._assets:error()
    local context = "battle effect "
      .. track.effectKey
      .. " failed for launch "
      .. screen._launchId
      .. ": "
      .. renderFault(fault)
    if type(holderError) == "string" and holderError ~= "" then
      context = context .. "; assets: " .. holderError
    end
    failNative(screen, context)
    return "failed"
  end
  return phase
end

---@param screen BattleScreenState owning screen behind occurrence polling
---@param handleOrToken table<string, unknown> player handle or pending token under cancellation
---@param reason string cancellation cause under diagnosis
local function nativeEffectCancel(screen, handleOrToken, reason)
  local track = screen._nativeHandles[handleOrToken]
  if track == nil then
    return
  end
  dropTrack(screen, track)
  if track.handle ~= nil then
    screen._player:cancel(track.handle, reason)
    if screen._liveEffectHandle == track.handle then
      screen._liveEffectHandle = nil
      screen._liveEffectRecord = nil
      restoreWrapperPolicy(screen)
    end
  end
end

-- Polls every tracked native occurrence once: pending tokens promote
-- when staged, failed programs fail the screen with provenance, and
-- the live record clears once its occurrence settles so a later
-- effect admits against its own closure. The generic poll never
-- releases: only the timeline consumption point retires a track.
---@param screen BattleScreenState owning screen behind occurrence polling
local function pollNativeEffects(screen)
  local keys, seen = {}, {}
  for key, track in pairs(screen._nativeHandles) do
    if not seen[track] then
      seen[track] = true
      keys[#keys + 1] = key
    end
  end
  for _, key in ipairs(keys) do
    if screen._nativeHandles[key] ~= nil then
      nativeEffectStatus(screen, key)
    end
  end
  local live = screen._liveEffectHandle
  if live ~= nil then
    local phase = screen._player:status(live)
    if phase ~= "preparing" and phase ~= "running" and phase ~= "waiting" then
      screen._liveEffectHandle = nil
      screen._liveEffectRecord = nil
      restoreWrapperPolicy(screen)
    end
  end
end

-- Releases one consumed native occurrence after its timeline cue
-- observes completion: the track leaves the map under every alias, the
-- player drops the terminal record, its hold returns once, and the live
-- record clears when it names the retired handle. Only the timeline
-- consumption point calls this; the generic poll never retires. Unknown or
-- already-released identities refuse without touching live work, and a
-- release failure fails the launch with provenance instead of counting a
-- false completion.
---@param screen BattleScreenState owning screen behind occurrence retirement
---@param handleOrToken table<string, unknown> player handle or pending token under release
---@return boolean released true once the track and its terminal record were dropped
local function nativeEffectRetire(screen, handleOrToken)
  local track = screen._nativeHandles[handleOrToken]
  if track == nil then
    return false
  end
  local handle = track.handle
  if handle == nil then
    dropTrack(screen, track)
    return true
  end
  -- A refused player release leaves the track in place, so the next poll
  -- still resolves and the launch fails loudly instead of aliasing a live
  -- occurrence.
  local ok, retired = pcall(screen._player.retire, screen._player, handle)
  if not ok then
    failNative(
      screen,
      "battle effect "
        .. tostring(track.effectKey)
        .. " failed for launch "
        .. screen._launchId
        .. ": release failure: "
        .. tostring(retired)
    )
    return false
  end
  if retired ~= true then
    return false
  end
  dropTrack(screen, track)
  if screen._liveEffectHandle == handle then
    screen._liveEffectHandle = nil
    screen._liveEffectRecord = nil
    restoreWrapperPolicy(screen)
  end
  return true
end

---@param screen BattleScreenState owning screen behind effect admission
---@return table<string, unknown> battle-private native-effect collaborator behind start/status/cancel/retire
local function nativeEffectsFor(screen)
  ---@param cue table<string, unknown> native-effect cue carrying accepted event/packet identity and semantic effect key
  ---@return table<string, unknown>? player handle or pending token, nil on terminal refusal
  local function start(cue)
    return nativeEffectStart(screen, cue)
  end
  ---@param handleOrToken table<string, unknown> player handle or pending token under query
  ---@return string phase behind the hold
  local function status(handleOrToken)
    return nativeEffectStatus(screen, handleOrToken)
  end
  ---@param handleOrToken table<string, unknown> player handle or pending token under cancellation
  ---@param reason string cancellation cause under diagnosis
  local function cancel(handleOrToken, reason)
    nativeEffectCancel(screen, handleOrToken, reason)
  end
  ---@param handleOrToken table<string, unknown> player handle or pending token under release
  ---@return boolean released true once the track and its terminal record were dropped
  local function retire(handleOrToken)
    return nativeEffectRetire(screen, handleOrToken)
  end
  return { start = start, status = status, cancel = cancel, retire = retire }
end

-- Borrows the staged battle-bag cursor frame durations behind the
-- corner shimmer. The manifest owns the records; the snapshot only
-- borrows them like every other shared core section.
---@return table<string, table<integer, table<string, unknown>>>? staged corner frames by corner, nil without staged cursor art
function BattleScreenState:_bagCursorFrames()
  local manifest = self._manifest --[[@as table<string, unknown>?]]
  local bag = type(manifest) == "table" and manifest.bag or nil
  local cursor = type(bag) == "table" and bag.cursor or nil
  if type(cursor) ~= "table" then
    return nil
  end
  return cursor --[[@as table<string, table<integer, table<string, unknown>>>]]
end

---@param opts BattleScreenState.Options
---@return BattleScreenState
function BattleScreenState.new(opts)
  assert(type(opts) == "table", "the battle screen requires options")
  assert(type(opts.launchId) == "string" and opts.launchId ~= "", "the battle screen needs its launch identity")
  assert(type(opts.manifest) == "table", "the battle screen needs its planning manifest")
  assert(type(opts.model) == "table", "the battle screen needs its detached view boundary")
  assert(type(opts.submit) == "function", "the battle screen needs its accepted-choice boundary")
  if opts.onResultMusic ~= nil then
    assert(type(opts.onResultMusic) == "function", "the battle screen takes its terminal-music beat as a function")
  end
  assert(type(opts.measureDisplay) == "function", "the battle screen needs its display facts")
  assert(type(opts.assets) == "table", "the battle screen needs its preparation services")
  assert(type(opts.text) == "table", "the battle screen borrows its text services")
  assert(type(opts.windows) == "table", "the battle screen borrows its window services")
  assert(type(opts.audio) == "table", "the battle screen needs its sound boundary")
  if opts.monCatalog ~= nil then
    assert(type(opts.monCatalog) == "table", "the mon catalog arrives as a record")
  end
  if opts.monIconProvider ~= nil then
    assert(type(opts.monIconProvider) == "table", "the icon provider arrives as a record")
  end
  if opts.bagCursor ~= nil then
    assert(type(opts.bagCursor) == "table", "the bag cursor arrives as a record")
    assert(
      type(opts.bagCursor.battleLastUsedItem) == "function" and type(opts.bagCursor.setBattleLastUsedItem) == "function",
      "the bag cursor tracks the battle last-used item"
    )
  end
  local overrides = opts.overrides or {}
  assert(type(overrides) == "table", "per-instance inputs arrive as a record")
  assert(
    opts.splRandomState == nil or type(opts.splRandomState) == "table",
    "the battle screen borrows the boot stream record"
  )
  if opts.hapticFeedback ~= nil then
    assert(
      type(opts.hapticFeedback) == "function",
      "the battle screen takes its host haptic effect as an optional callable"
    )
  end
  local manifest = opts.manifest --[[@as table<string, unknown>]]
  local battleSpeed = opts.battleSpeed
  if battleSpeed == nil then
    battleSpeed = 1
  end
  assert(battleSpeed == 1 or battleSpeed == 2 or battleSpeed == 4, "battle screens run at 1x, 2x, or 4x")
  local sceneKey = overrides.sceneKey
  if sceneKey == nil and type(manifest.scenes) == "table" and type(manifest.scenes[1]) == "table" then
    sceneKey = manifest.scenes[1].key
  end
  assert(type(sceneKey) == "string" and sceneKey ~= "", "the battle screen resolves its scene identity")
  local self = setmetatable({
    _sceneKey = sceneKey,
    _encounterSourceKey = nil,
    _encounterPaletteRestoreType = nil,
    _nativePaletteLayoutReady = false,
    _fadedIntroImage = nil,
    _fadedIntroFrame = nil,
    _fadedIntroSource = nil,
    _fadedIntroPaletteWords = nil,
    _paletteOpeningScratch = nil,
    _paletteRosterScratch = { battlers = {} },
    _viewOut = {},
    _leavesStagedView = nil,
    _timelineProbes = nil,
    _commandPromptName = nil,
    _commandPromptText = nil,
    _viewScratch = {},
    _buildingRetained = false,
    _terrainSpritesOut = {},
    _terrainKeys = {},
    _menuFacts = {},
    _entryArtReadyRequest = nil,
    _entryArtReadyFocus = nil,
    _viewRevision = 0,
    _resolvedRevision = nil,
    _staticViewParts = nil,
    _viewBattlersScratch = nil,
    _viewOpeningScratch = nil,
    _fadedIntroUnavailable = false,
    _paletteDrawableFrame = nil,
    _paletteRasterCache = {},
    _paletteCommitted = nil,
    _paletteSceneLayer = nil,
    _launchId = opts.launchId,
    _battleSpeed = battleSpeed,
    _manifest = manifest,
    _model = opts.model,
    _submit = opts.submit,
    _measureDisplay = opts.measureDisplay,
    _text = opts.text,
    _windows = opts.windows,
    _audio = opts.audio,
    _battleAudio = BattleAudio.new({ sink = opts.audio, launchId = opts.launchId }),
    _legacyAudio = type(opts.audio.playCry) ~= "function",
    _monCatalog = opts.monCatalog,
    _itemCatalog = opts.itemCatalog,
    _monIconProvider = opts.monIconProvider,
    _bagCursor = opts.bagCursor,
    _battleMenus = opts.battleMenus,
    _summary = opts.summary,
    _namingProvider = opts.namingProvider,
    _assets = BattlePresentationAssets.new({
      assets = opts.assets,
      launchId = opts.launchId,
      sceneKey = sceneKey --[[@as string]],
      audioRoles = stagedAudioRoles(manifest, opts.musicRole),
      audioBanks = opts.musicBanks,
      shadowRegions = manifest.pictures.shadow.regions,
      sceneImage = overrides.sceneImage --[[@as string?]],
      frameKey = overrides.frameKey --[[@as string?]],
      frames = overrides.frames --[[@as table<string, table<string, unknown>>?]],
    }),
    _timeline = nil,
    _player = nil,
    _nativeRouting = false,
    _nativeHandles = {},
    _nativeVoices = {},
    _nativeVoiceArmed = {},
    _waitingCueVoice = nil,
    _liveEffectHandle = nil,
    _liveEffectRecord = nil,
    _session = nil,
    _subflows = BattleSubflows.new({
      launchId = opts.launchId,
      itemCatalog = opts.itemCatalog,
      monCatalog = opts.monCatalog,
      battleMenus = opts.battleMenus,
      partySection = type(manifest.party) == "table" and manifest.party or nil,
      battleSpeed = battleSpeed,
    }),
    _partySnapshot = nil,
    _inventorySnapshot = nil,
    _bagSlotOrder = nil,
    _sealedBagPocket = nil,
    _mode = "preparing",
    _selection = "fight",
    _commandX = 0,
    _commandY = 0,
    _savedCommandCursor = {},
    _savedMoveCursor = {},
    _savedTargetCursor = {},
    _keyboardFocus = false,
    _armed = nil,
    _buttonFeedback = nil,
    -- Optional host haptic effect borrowed from the application shell:
    -- presentation-only, never battle state. Nil keeps every path
    -- silent for fixture construction without a host port.
    _hapticFeedback = opts.hapticFeedback,
    _child = nil,
    _request = nil,
    _openRequestPoll = opts.openRequest,
    _options = nil,
    _actorIndex = 1,
    _staged = {},
    _lastStaged = nil,
    _targetCandidates = nil,
    _lastTargetSelection = nil,
    _targetGroup = nil,
    _targetMenu = nil,
    _targetRangeKey = nil,
    _pendingMoveId = nil,
    _pendingFinal = nil,
    _deferredPackets = {},
    _pendingRequest = nil,
    _pendingResult = nil,
    _outcomeMessages = nil,
    _pendingRegistration = nil,
    _registrationChild = nil,
    _registrationComplete = false,
    _cardFade = nil,
    _restoredFadeArmed = false,
    _cardFadeSub = 0,
    _capturePokepic = nil,
    _pokedex = opts.pokedex,
    _registrationAudio = opts.registrationAudio,
    _onResultMusic = opts.onResultMusic,
    _resultMusicSent = false,
    _completion = nil,
    _completionChild = nil,
    _evolution = nil,
    _completionResult = nil,
    _consumedCompletions = {},
    _terminalRequest = nil,
    _introBuilt = false,
    _kind = "wild",
    _contestHeld = nil,
    _tutorial = false,
    _tutorialStep = 1,
    _tutorialTicks = 0,
    _tutorialPrompted = nil,
    _tutorialAuthor = nil,
    _queue = {},
    _notice = nil,
    _showTimelineMessage = false,
    _signature = nil,
    _publishedDrawSnapshot = nil,
    _publishedPaint = { valid = false },
    _resolvedView = nil,
    _resolvedPaint = { valid = false },
    _snapshotDirty = true,
    _cursorTick = 0,
    _cursorWasVisible = false,
    _cursorSelection = nil,
    _bagCursorTick = 0,
    _bagCursorIdentity = nil,
    _wrapperCursorTick = 0,
    _wrapperCursorIdentity = nil,
    _activeEffectTick = 0,
    _activeEffectRunning = false,
    _sourceAccum = 0,
    _menuRevealStep = 4,
    _mainMenuShown = {},
    _menuGateTicks = 0,
    _messageScrollY = -51,
    _menuPulseBlend = 0,
    _menuPulseDirection = 0,
    _iconAnimationTick = 0,
    _scene = BattleScene.new(),
    _pictureAnimSeqSeen = {},
    _encounterParticles = BattleEncounterParticles.new({ splRandomState = opts.splRandomState }),
    _ballParticles = BattleBallParticles.new({ splRandomState = opts.splRandomState, scene = nil }),
    _gaugeVisuals = {},
    _sceneHasBackground = false,
    _sceneAccum = 0,
    _outcomeDone = false,
    _lastPlayerName = nil,
    _error = nil,
    _splRandomState = opts.splRandomState,
    _disposed = false,
  }, BattleScreenState)
  -- Foe move sets never enter the detached views, so foe narration
  -- resolves display names through the borrowed mon catalog. The
  -- resolver stays optional: views and raw identities cover its absence.
  local moveNameOf = nil
  local abilityNameOf = nil
  local speciesNameOf = nil
  if type(opts.monCatalog) == "table" and type(opts.monCatalog.move) == "function" then
    local catalog = opts.monCatalog --[[@as table<string, unknown>]]
    local lookup = opts.monCatalog.move --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
    local function resolveMoveName(move)
      local ok, facts = pcall(lookup, catalog, move)
      if ok and type(facts) == "table" and type(facts.name) == "string" then
        return facts.name --[[@as string]]
      end
      return nil
    end
    moveNameOf = resolveMoveName
  end
  if type(opts.monCatalog) == "table" and type(opts.monCatalog.ability) == "function" then
    local catalog = assert(opts.monCatalog, "ability lookup requires the borrowed catalog")
    local lookup = opts.monCatalog.ability --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
    local function resolveAbilityName(ability)
      local facts = lookup(catalog, ability)
      return type(facts.name) == "string" and facts.name or nil
    end
    abilityNameOf = resolveAbilityName
  end
  if type(opts.monCatalog) == "table" and type(opts.monCatalog.species) == "function" then
    local catalog = opts.monCatalog --[[@as table<string, unknown>]]
    local lookup = opts.monCatalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
    local function resolveSpeciesName(species)
      local facts = lookup(catalog, species)
      return type(facts.name) == "string" and facts.name or nil
    end
    speciesNameOf = resolveSpeciesName
  end
  local itemNameOf = nil
  local battleItemUseOf = nil
  if type(opts.itemCatalog) == "table" and type(opts.itemCatalog.item) == "function" then
    local catalog = assert(opts.itemCatalog, "item lookup requires the borrowed catalog")
    local lookup = opts.itemCatalog.item --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>]]
    local function resolveItemName(item)
      local facts = lookup(catalog, item)
      assert(type(facts.name) == "string", "item catalog entries carry their display name")
      return facts.name --[[@as string]]
    end
    itemNameOf = resolveItemName
    local function resolveBattleItemUse(item)
      local definition = lookup(catalog, item)
      local battleUse = definition.battleUse
      return type(battleUse) == "table" and battleUse or nil
    end
    battleItemUseOf = resolveBattleItemUse
  end
  -- One animation player per battle screen over the live scene: the
  -- real task factory, a semantic voice adapter over the existing
  -- battle audio path, and a selected-effect resource adapter over the
  -- selected effect record and its dependencies. These are the real
  -- collaborators, not fake task or voice doubles. The injected frame
  -- hook is the only source clock: draw runs the particle capture/
  -- calculation and picture phases at the native graphics priority,
  -- publish freezes the displayable frame, and every accepted tick
  -- invokes both phases in order even with no live visual machine.
  local screen = self
  local function onNativeFrame(phase, sourceTick)
    if phase == "draw" then
      local ParticleSystems = require("libs.hgss.src.presentation.BattleParticleSystems")
      ParticleSystems.stepSourceDrawPhase(screen._scene, sourceTick)
      screen._scene:stepAnimationPictures(sourceTick)
    end
  end
  -- The screen owns one continuous battle-lifetime visual stream from a
  -- single detached launch capture: the capture seeds the animation
  -- player's one stream at construction, before any occurrence exists,
  -- so occurrence tasks admitted on later turns and direct projectile
  -- draws all continue it. The screen never advances the mon-service
  -- or mechanics streams and discards the capture at exit without
  -- writing it back.
  local animationRngState = opts.animationRngState
  local animationRngSeed = nil
  if animationRngState ~= nil then
    assert(
      type(animationRngState) == "table" and type(animationRngState.state) == "number",
      "the battle screen restores its visual stream from a detached launch capture"
    )
    animationRngSeed = math.floor(animationRngState.state) % 4294967296
  end
  self._player = BattleAnimationPlayer.new({
    scene = self._scene,
    audio = nativeVoiceAdapter(self),
    resources = nativeResourceAdapter(self),
    tasks = BattleEffectTasks,
    splRandomState = opts.splRandomState,
    visualSeed = animationRngSeed,
    services = {
      onNativeFrame = onNativeFrame,
    },
  })
  -- Native-effect routing engages only when the injected preparation
  -- services expose the lazy effect staging callbacks; legacy rigs without
  -- them keep the established generic cue vocabulary untouched.
  local assetServices = opts.assets
  local effects = nil
  if
    type(assetServices.requestEffect) == "function"
    and type(assetServices.loadEffect) == "function"
    and type(assetServices.resolveEffectResource) == "function"
    and type(assetServices.releaseEffectResource) == "function"
  then
    effects = nativeEffectsFor(self)
  end
  -- Without lazy effect staging callbacks the screen cannot admit
  -- native occurrences, so it presents the established generic cue
  -- vocabulary instead of wedging effect-keyed cues behind a
  -- collaborator that will never arrive.
  self._nativeRouting = effects ~= nil
  local function faintAppearance(battler)
    if type(battler.portraitSelector) ~= "string" then
      return nil
    end
    local attributes = BattleScene.pictureAttributes(self._manifest, battler.portraitSelector)
    if attributes == nil or type(attributes.height) ~= "number" then
      return nil
    end
    local picture = self._scene:pictureState(battler)
    local shadow = attributes.shadow --[[@as table<string, integer>?]]
    local height = battler.side ~= 1 and shadow and shadow.height or 0
    if picture ~= nil and type(picture.shadowHeight) == "number" then
      height = picture.shadowHeight
    end
    return {
      height = attributes.height --[[@as integer]],
      shadowHeight = height --[[@as integer]],
    }
  end
  local trainerPictures = type(manifest.trainerPictures) == "table" and manifest.trainerPictures.entries or nil
  assert(
    type(trainerPictures) == "table",
    "the battle screen binds its per-launch trainer entries for launch " .. opts.launchId
  )
  local battleBalls = type(manifest.battleBalls) == "table" and manifest.battleBalls.entries or nil
  assert(
    type(battleBalls) == "table",
    "the battle screen binds its per-launch ball entries for launch " .. opts.launchId
  )
  local function ballFadeColor(ballKey)
    -- Admission guarantees every demanded ball leaf is staged before
    -- cue construction, including event-only thrown balls; a missing
    -- entry here is a programming error, not a valid untinted path.
    local entry =
      assert(battleBalls["ball:" .. ballKey], "a demanded ball stages its metadata for launch " .. opts.launchId)
    return assert(type(entry.fadeColor) == "number" and entry.fadeColor, "a staged ball carries its fade color")
  end
  -- The cue player advances a send-out ball's opening animation by the
  -- staged source durations instead of holding one cell.
  local function ballOpening(ballKey)
    local entry =
      assert(battleBalls["ball:" .. ballKey], "a demanded ball stages its metadata for launch " .. opts.launchId)
    local opening = assert(entry.opening, "a staged ball carries its opening animation")
    local frames = {}
    for _, frame in ipairs(opening.frames) do
      frames[#frames + 1] = { drawableKey = frame.drawableKey, durationTicks = frame.durationTicks }
    end
    return { frames = frames }
  end
  -- The cue player ticks each thrown ball's own throw animation by its
  -- staged source frame durations.
  local function ballThrow(ballKey)
    local entry =
      assert(battleBalls["ball:" .. ballKey], "a demanded ball stages its metadata for launch " .. opts.launchId)
    local staged = entry.frames
    assert(type(staged) == "table", "a staged ball carries its throw animation")
    local frames = {}
    for _, frame in ipairs(staged) do
      frames[#frames + 1] = { drawableKey = frame.drawableKey, durationTicks = frame.durationTicks }
    end
    return { frames = frames }
  end
  -- The cue player spins the non-item safari projectiles from the staged
  -- global clips: semantic frame identities, source durations, and the
  -- native play mode / loop start the source sequence declares.
  local function safariProjectile(key)
    local records = manifest.safariProjectiles
    assert(type(records) == "table", "the staged manifest carries its safari projectiles")
    local record = assert(records[key], "the staged manifest carries the " .. key .. " projectile") --[[@as table<string, unknown>]]
    local function clip(source)
      local frames = {}
      local sourceFrames = assert(source.frames, "staged projectile clips carry their cells") --[[@as table<integer, table<string, unknown>>]]
      for _, frame in ipairs(sourceFrames) do
        frames[#frames + 1] = { drawableKey = frame.drawableKey, durationTicks = frame.durationTicks }
      end
      return {
        playMode = assert(source.playMode, "staged projectile clips carry their source play mode"),
        loopStartFrameIdx = assert(source.loopStartFrameIdx, "staged projectile clips carry their source loop start"),
        frames = frames,
      }
    end
    return {
      flight = clip(
        assert(record.flight, "staged projectiles carry their flight clip") --[[@as table<string, unknown>]]
      ),
      landed = clip(
        assert(record.landed, "staged projectiles carry their landed clip") --[[@as table<string, unknown>]]
      ),
    }
  end
  -- The safari projectile's draws ride the native-animation player's
  -- one continuous launch visual stream (the same stream reaction
  -- occurrences draw from), never a cloned second stream and never
  -- mechanics.
  local function visualRandom(bound)
    return self._player:drawVisual(bound or 65536)
  end
  -- The cue player times the send-out hold and cry delay from the staged
  -- motion headers: the foe reads the front header while the player
  -- reads the back header. Unknown species stage no motion and keep the
  -- established poof timing with the default cry delay.
  local function motionFactsFor(speciesKey, foe)
    local pictures = manifest.pictures
    local motion = type(pictures) == "table" and pictures.motion or nil
    if type(motion) ~= "table" then
      return nil
    end
    local facing = foe and "front" or "back"
    local header = type(motion.species) == "table" and motion.species[speciesKey .. "/" .. facing] or nil
    if type(header) ~= "table" then
      return nil
    end
    return { totalTicks = header.totalTicks, cryDelay = header.cryDelay }
  end
  -- gBattleEncounterFadeColors is black for the three cave backgrounds.
  local background = assert(BattlePresentationCache.parseSceneKey(sceneKey), "the scene key was validated").background
  -- The frozen launch scene choice rides into the cue player: previous
  -- callers without one keep the historical always-on route.
  local launchScene = opts.battleScene
  if launchScene == nil then
    launchScene = true
  end
  assert(type(launchScene) == "boolean", "the battle screen carries its launch scene choice")
  self._battleAnimationsOn = launchScene
  -- Feedback any turn may play stays held for the whole launch, staged
  -- behind the roster's predicted moves so it never delays a command.
  self._assets:addStandingEffects(BattlePresentationFlow.feedbackEffects(launchScene))
  self._timeline = BattleTimeline.new({
    encounterFadeColor = background:match("^cave_") and "black" or "white",
    ballFadeColor = ballFadeColor,
    ballOpening = ballOpening,
    ballThrow = ballThrow,
    safariProjectile = safariProjectile,
    visualRandom = visualRandom,
    trainerPictures = trainerPictures,
    moveName = moveNameOf,
    abilityName = abilityNameOf,
    speciesName = speciesNameOf,
    itemName = itemNameOf,
    battleItemUse = battleItemUseOf,
    messageText = resolveBattleText,
    messageTextContext = self,
    textSpeed = opts.textSpeed or "mid",
    battleScene = launchScene,
    motionFacts = motionFactsFor,
    effects = effects,
    slotGeometry = self._manifest.battlefield.slots,
    faintAppearance = faintAppearance,
  })
  -- Capture joins gate on the ball particle systems' retirement: the
  -- owning screen consumes started effects on its own frame, so the
  -- timeline holds its open/click joins until the systems drain instead
  -- of guessing an emitter lifetime. Headless drivers without a screen
  -- keep their explicit probe behind the same join.
  self._timeline:setParticleIdleProbe(function()
    return self._ballParticles:isIdle() and #self._ballParticles:failures() == 0
  end)
  local cases = nil
  if type(overrides.cases) == "table" then
    cases = overrides.cases
  end
  local ok, session = pcall(ApplicationPresentation.new, BattleScreenInterface.defaults(), cases)
  if not ok then
    self._mode = "failed"
    self._error = tostring(session)
    return self
  end
  self._session = session
  local measuredOk, measurement = pcall(self._measureDisplay)
  if measuredOk and measurement ~= nil then
    pcall(function()
      self:_resolvePlan(measurement, self:_snapshot())
    end)
    self._signature = (measurement --[[@as table<string, unknown>]]).signature --[[@as string?]]
  end
  -- Wire battle-local children to staged audio/messages: menu confirms
  -- and cursor moves voice DECIDE/SELECT through the launch voice
  -- operations while refusals resolve through the staged manifest.
  -- Controllers stay silent so one edge voices exactly once.
  self._subflows:dispose()
  local function subflowAudioEffect(symbol)
    self._battleAudio:playEffect(symbol)
  end
  -- Child pages paint their messages whole: each shows the window its
  -- printer leaves behind.
  local function subflowResolveMessage(key, subs)
    return BattleStagedText.window(resolveBattleText(self, key, subs or {}))
  end
  self._subflows = BattleSubflows.new({
    launchId = opts.launchId,
    itemCatalog = opts.itemCatalog,
    monCatalog = opts.monCatalog,
    battleMenus = opts.battleMenus,
    partySection = type(self._manifest.party) == "table" and self._manifest.party or nil,
    audioEffect = subflowAudioEffect,
    resolveMessage = subflowResolveMessage,
    battleSpeed = self._battleSpeed,
  })
  return self
end

-- Resolves one battler's experience progress within its level from the
-- borrowed mon catalog growth curve: the absolute experience minus the
-- level base over the level span. A level-up refresh holds the bar full
-- until its next gauge segment. Anything unanswerable stays absent;
-- the renderer draws an empty experience row without a span.
---@param catalog table<string, unknown>? borrowed immutable mon catalog
---@param battler table<string, unknown> displayed battler facts under reading
---@return number? progress within the level, nil when unanswerable
---@return number? level span, nil when unanswerable
local function expProgress(catalog, battler)
  if type(catalog) ~= "table" then
    return nil, nil
  end
  local speciesKey = battler.species
  local level = battler.level
  local exp = battler.exp
  if type(speciesKey) ~= "string" or speciesKey == "" then
    return nil, nil
  end
  if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level >= 100 then
    return nil, nil
  end
  if type(exp) ~= "number" then
    return nil, nil
  end
  local speciesOf = catalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>?]]
  local curveOf = catalog.growthCurve --[[@as fun(self: table<string, unknown>, key: string): table<integer, integer>?]]
  if type(speciesOf) ~= "function" or type(curveOf) ~= "function" then
    return nil, nil
  end
  local okSpecies, species = pcall(speciesOf, catalog, speciesKey)
  if not okSpecies or type(species) ~= "table" or type(species.growthCurve) ~= "string" then
    return nil, nil
  end
  local okCurve, curve = pcall(curveOf, catalog, species.growthCurve --[[@as string]])
  if not okCurve or type(curve) ~= "table" then
    return nil, nil
  end
  local base, top = curve[level], curve[level + 1]
  if type(base) ~= "number" or type(top) ~= "number" or top <= base then
    return nil, nil
  end
  local into = exp - base
  if into < 0 then
    into = 0
  elseif into > top - base or battler.expGaugeFull == true then
    into = top - base
  end
  return into, top - base
end

local slotOrderScratch = { foe = {}, ally = {}, foeSeen = {}, allySeen = {} }

---@param list table<integer|unknown, unknown> scratch list or set emptied in place
local function clearScratch(list)
  for key in pairs(list) do
    list[key] = nil
  end
end

---@param battlers table<integer, table<string, unknown>> displayed battlers
---@param retained boolean? true to answer module-owned lists the next call rewrites
---@return integer[], integer[] foe then player occupied positions
local function sceneSlotOrders(battlers, retained)
  local foeOrder, allyOrder, foeSeen, allySeen
  if retained then
    foeOrder, allyOrder = slotOrderScratch.foe, slotOrderScratch.ally
    foeSeen, allySeen = slotOrderScratch.foeSeen, slotOrderScratch.allySeen
    clearScratch(foeOrder)
    clearScratch(allyOrder)
    clearScratch(foeSeen)
    clearScratch(allySeen)
  else
    foeOrder, allyOrder, foeSeen, allySeen = {}, {}, {}, {}
  end
  for _, battler in ipairs(battlers) do
    if type(battler) == "table" and type(battler.position) == "number" then
      if battler.side == 1 then
        if not allySeen[battler.position] then
          allySeen[battler.position] = true
          allyOrder[#allyOrder + 1] = battler.position --[[@as integer]]
        end
      elseif not foeSeen[battler.position] then
        foeSeen[battler.position] = true
        foeOrder[#foeOrder + 1] = battler.position --[[@as integer]]
      end
    end
  end
  table.sort(foeOrder)
  table.sort(allyOrder)
  return foeOrder, allyOrder
end

-- Applies the effective blend-coefficient overlay to one battler: when
-- the battler's sprite-context slot appears in the active patch, the
-- per-item alpha takes the clamped sprite weight, exactly what the
-- Resolves the baked send-out motion behind one battler: the program
-- header rides the species/facing motion table while the program track
-- carries the shared samples. Absent motion (planning manifests) plays
-- nothing instead of failing the snapshot; the schema gate keeps staged
-- manifests complete.
---@param self BattleScreenState
---@param battler table<string, unknown> displayed battler facts under enriching
---@return table<string, unknown>? motion header with program, delay, cryDelay, and totalTicks
---@return table<string, unknown>? motion program with run-length samples
local function motionTrackFor(self, battler)
  if type(battler.species) ~= "string" then
    return nil
  end
  local pictures = self._manifest.pictures
  local motion = type(pictures) == "table" and pictures.motion or nil
  if type(motion) ~= "table" then
    return nil
  end
  local facing = battler.side == 1 and "back" or "front"
  local header = type(motion.species) == "table" and motion.species[battler.species .. "/" .. facing] or nil
  if type(header) ~= "table" then
    return nil
  end
  local program = type(motion.programs) == "table" and motion.programs[header.program] or nil
  if type(program) ~= "table" then
    return nil
  end
  return header, program
end

-- Starts the baked program behind one send-out edge.
---@param self BattleScreenState
---@param battler table<string, unknown> displayed battler identity starting its motion
local function startPictureMotion(self, battler)
  local header, program = motionTrackFor(self, battler)
  if header ~= nil and program ~= nil then
    self._scene:startPictureMotion(battler, program, header.delay)
  end
end

-- Applies the current baked motion deltas to one battler. Position rides
-- its own motion channels beside travel and shake; affine and rotation
-- ride the shared slots exactly while the motion runs, and the motion
-- blend overrides the ball fade exactly while a motion fade sample
-- applies. A retired or never-started motion publishes nothing, so the
-- live defaults resume without stale slots.
---@param self BattleScreenState
---@param battler table<string, unknown> displayed battler facts under enriching
local function applyPictureMotion(self, battler)
  local sample = self._scene:motionPose(battler)
  if sample == nil then
    return
  end
  battler.motionDx = sample.dx
  battler.motionDy = sample.dy
  battler.affineMode = true
  battler.affineWidth = math.floor(sample.scaleX * 0x100 + 0.5)
  battler.affineHeight = math.floor(sample.scaleY * 0x100 + 0.5)
  battler.rotationZ = math.floor(sample.rotationTurns * 0x10000 + 0.5) % 0x10000
  if sample.paletteBlend ~= nil then
    local target = sample.paletteBlend.target
    battler.motionBlend = {
      applied = true,
      targetColor = target.r + target.g * 32 + target.b * 1024,
      intensity = sample.paletteBlend.coefficient,
    }
  else
    battler.motionBlend = nil
  end
end

-- The held pose of a picture whose task never starts (battle animations off).
local STOPPED_PICTURE_POSE = { frame = 0, xOffset = 0, active = false }

-- Task-owned sprite blend weights stay compositor state: the snapshot
-- carries the raw coefficients and the renderer maps them onto blend
-- mode, EVA/EVB and first/second targets. Per-battler alpha writes are
-- gone; polygon alpha stays five-bit source state and color effects
-- stay compositor state.
---@param self BattleScreenState
---@param battlers table<integer, table<string, unknown>> displayed battler facts under enriching
local function enrichScene(self, battlers)
  local foeOrder, allyOrder = sceneSlotOrders(battlers, true)
  for _, battler in ipairs(battlers) do
    if type(battler) == "table" then
      local pictureState = self._scene:pictureStateView(battler)
      if pictureState ~= nil then
        for key, value in pairs(pictureState) do
          local faintOwned = battler.fainting == true
            and (
              key == "pictureVisible"
              or key == "pictureWidth"
              or key == "pictureHeight"
              or key == "pictureXOffset2"
              or key == "pictureYOffset2"
              or key == "pictureYOffset"
              or key == "shadowHeight"
            )
          if not faintOwned then
            if key == "pictureXOffset" and type(battler.pictureXOffset) == "number" then
              battler[key] = battler.pictureXOffset + value
            else
              battler[key] = value
            end
          end
        end
      end
      if type(battler.portraitSelector) == "string" then
        -- A substituted battler's published height, shadow, and cell
        -- pose are the doll's, not the hidden mon's.
        local effectiveSelector = battler.portraitSelector
        if battler.substitute == true and battler.formChangePicture ~= true then
          effectiveSelector = MonCache.substituteDollSelector(battler.side == 1)
        end
        local pictureAttributes = BattleScene.pictureAttributes(self._manifest, effectiveSelector)
        if pictureAttributes ~= nil then
          battler.sourceHeight = pictureAttributes.height
          -- BattleControllerOpponent_CreatePokepic gives opponent pictures
          -- the species shadow: grounded 36 pixels below the settled row
          -- and the picture lifted by the shadow height. Animation patches
          -- already copied above keep precedence.
          local shadow = pictureAttributes.shadow --[[@as table<string, integer>?]]
          if battler.side ~= 1 and shadow ~= nil then
            if battler.shadowSize == nil then
              battler.shadowSize = shadow.size
            end
            if battler.shadowOffsetX == nil then
              battler.shadowOffsetX = shadow.xOffset
            end
            if battler.shadowOffsetY == nil then
              battler.shadowOffsetY = 36 - pictureAttributes.height
            end
            if battler.shadowHeight == nil then
              battler.shadowHeight = shadow.height
            end
          end
          battler.pictureAnimation = pictureAttributes.animation
          -- PlayMonAnimAndCry restarts the cell task at each send-out and
          -- encounter arrival: the timeline publishes a per-activation
          -- sequence that bumps exactly at that source event, and the
          -- screen restarts the task on its edge. Without the restart a
          -- lazily started task runs out during the slide or poof growth
          -- and the mon stands on its stopped frame from its reveal on.
          -- With battle animations off the source never starts the task,
          -- so the picture holds its stopped frame instead of animating.
          local animSeq = battler.pictureAnimSeq
          local pose = nil
          if self._battleAnimationsOn == false then
            pose = STOPPED_PICTURE_POSE
          else
            if type(animSeq) == "number" then
              local seen = self._pictureAnimSeqSeen
              local animKey = BattleScene.entryKey(battler)
              if seen[animKey] ~= animSeq then
                seen[animKey] = animSeq
                pose = self._scene:startPictureAnimation(battler, pictureAttributes.animation)
                startPictureMotion(self, battler)
              end
            end
            if pose == nil then
              pose = self._scene:picturePose(battler, pictureAttributes.animation)
            end
          end
          battler.pictureFrame = pose.frame
          -- The idle animation pose rides on top of travel: the foe
          -- encounter slide (and any reentry displacement) already sits
          -- in the offset, so the pose adds instead of replacing it.
          local travel = type(battler.pictureXOffset) == "number" and battler.pictureXOffset or 0
          battler.pictureXOffset = travel + pose.xOffset
          battler.pictureAnimationActive = pose.active
          applyPictureMotion(self, battler)
        end
      end
      local order = nil
      if type(battler.position) == "number" then
        order = battler.side == 1 and allyOrder or foeOrder
      end
      local row = BattleScene.slotRow(battler, order, self._manifest.battlefield.slots)
      battler.sideType = row.sideType
      if battler.side == 1 and (row.sideType == 2 or row.sideType == 4) then
        local modeSideType = self._scene:healthBoxModeSideType(battler)
        assert(
          modeSideType == nil or modeSideType == row.sideType,
          "health-box mode remains attached to its native row"
        )
        battler.healthBoxMode = self._scene:healthBoxMode(battler)
      end
      local dx, dy = self._scene:entryOffsetFor(battler, row)
      battler.entryDx = dx
      battler.entryDy = dy
      local into, span = expProgress(self._monCatalog, battler)
      if into ~= nil and span ~= nil then
        battler.expInto = into
        battler.expSpan = span
      end
    end
  end
end

---@param step integer source slide update count from zero through four
---@param sideType integer source battler position type
---@return table<string, unknown> detached native lower-plane window and scroll state
-- BattleInput_InitMenuSlideIn with Task_BattleMenuSlideIn and
-- VBlankTask/HBlankCB_BattleMenuSlideIn (battle_input.c): the task state
-- runs x from -25500 by 6375 per tick and y from 4000 by -1000 per tick
-- over four ticks, finishing at x 0, y 144; the BG planes ride the task
-- xSet ((25500 - x) / 100, zeroed at completion) while the W0 edge rides
-- 255 + x / 100 (near side) or -x / 100 (slot 2) and the W1 edge rides
-- 144 + y / 100. The planes start offscreen and wipe in; publishing the
-- window edge as the BG scroll starts them onscreen, which reads as a
-- pop instead of the source slide.
local function menuSlideState(step, sideType)
  local updates = math.min(step, 4)
  local x = -25500 + updates * 6375
  local y = 4000 - updates * 1000
  local bgY = -(40 - updates * 10)
  if updates == 4 then
    x = 0
    y = 144
    bgY = 0
  end
  -- Source BG IDs 4/5 are the first two lower menu planes (physical 0/1).
  local edge = 144 + math.floor(y / 100)
  local windowEdge
  local bg0x
  local bg1x
  if sideType == 4 then
    windowEdge = math.floor(-x / 100)
    local taskX = updates >= 4 and 0 or math.floor((25500 - x) / 100)
    bg0x = updates >= 4 and 255 or 255 - taskX
    bg1x = updates >= 4 and 255 or 255 - taskX
    return {
      edge = edge,
      outsideTop = { x = windowEdge + 1, y = 0, width = 255 - windowEdge, height = 144 },
      outsideBottom = { x = 0, y = edge, width = 256, height = 192 - edge },
      scroll = {
        [0] = { x = bg0x, topY = 0, bottomY = bgY },
        [1] = { x = bg1x, topY = 0, bottomY = bgY },
      },
    }
  end
  local hundredths = math.modf(x / 100)
  windowEdge = 255 + hundredths
  if windowEdge == 0 then
    windowEdge = 1
  end
  if updates >= 4 then
    bg0x = 0
    bg1x = 0
  else
    local taskX = math.floor((25500 - x) / 100)
    bg0x = taskX
    bg1x = taskX
  end
  return {
    edge = edge,
    outsideTop = { x = 1, y = 0, width = windowEdge - 1, height = 144 },
    outsideBottom = { x = 0, y = edge, width = 256, height = 192 - edge },
    scroll = {
      [0] = { x = bg0x, topY = 0, bottomY = bgY },
      [1] = { x = bg1x, topY = 0, bottomY = bgY },
    },
  }
end

-- Applies a source appearance/transform update to the active visual scene.
-- Runtime simulation records remain owned by the battle timeline.
---@param battler table<string, unknown> activation receiving the presentation update
---@param attributes table<string, unknown> source picture attributes
---@return table<string, unknown> detached presentation view
function BattleScreenState:applyPictureState(battler, attributes)
  assert(type(attributes) == "table", "picture updates carry source attributes")
  if type(attributes.portraitSelector) == "string" and attributes.portraitSelector ~= "" then
    self._assets:addSelectors({ attributes.portraitSelector })
  end
  self:_invalidatePublishedView()
  return self._scene:applyPictureState(battler, attributes)
end

-- Restores the activation's saved visual snapshot when its transform ends.
---@param battler table<string, unknown> activation being restored
---@return table<string, unknown>? restored presentation view
function BattleScreenState:restorePictureState(battler)
  self:_invalidatePublishedView()
  return self._scene:restorePictureState(battler)
end

-- Starts the scene-owned portion of a send-out task at the controller's
-- event boundary. Task start policy stays with its event owner.
---@param battler table<string, unknown> displayed activation entering the scene
---@param stepX integer native controller horizontal step for this route
function BattleScreenState:startPictureEntry(battler, stepX)
  assert(type(battler) == "table", "picture entry names its activation")
  local battlers = self._timeline:battlers()
  local target = nil
  for _, candidate in ipairs(battlers) do
    if candidate.combatant == battler.combatant and candidate.activation == battler.activation then
      target = candidate
      break
    end
  end
  if target == nil then
    target = battler
    battlers[#battlers + 1] = target
  end
  local foes, allies = sceneSlotOrders(battlers)
  local order = target.side == 1 and allies or foes
  local row = BattleScene.slotRow(target, order, self._manifest.battlefield.slots)
  self._scene:install(target)
  self._scene:startEntry(target, row, stepX)
  self:_invalidatePublishedView()
end

---@param battler table<string, unknown> activation whose entry phase is queried
---@return string phase
---@return integer remaining source wait ticks
function BattleScreenState:pictureEntryStatus(battler)
  return self._scene:entryStatus(battler)
end

---@param battler table<string, unknown> activation whose entry controller completed
---@param readiness { battlerReady: boolean, pictureAnimationActive: boolean, followupTaskRequired: boolean, followupTaskComplete: boolean } detached controller observations
---@return boolean true when the entry task completed
function BattleScreenState:completePictureEntry(battler, readiness)
  self:_invalidatePublishedView()
  return self._scene:completeEntry(battler, readiness)
end

-- Starts one event-owned health task using its detached source checkpoint.
-- This screen exposes the visual mechanism; the controller owns timing and
-- decides which checkpoint starts or replaces the task.
---@param key string stable event-time task identity
---@param spec { maximum: integer, current: integer, delta: integer, amount?: integer, sideType: integer } detached source health facts
function BattleScreenState:startHealthGaugeTask(key, spec)
  assert(type(spec) == "table", "health tasks receive detached source facts")
  assert(
    type(spec.sideType) == "number" and spec.sideType == math.floor(spec.sideType),
    "health task identifies its native side type"
  )
  self._scene:startGaugeTask(key, {
    maximum = spec.maximum,
    current = spec.current,
    delta = spec.delta,
    tiles = BattleScene.HP_TILES,
    amount = spec.amount,
  })
  self._gaugeVisuals[key] = { sideType = spec.sideType, kind = "health" }
  self:_invalidatePublishedView()
end

-- Starts one event-owned experience task at its supplied level checkpoint.
---@param key string stable event-time task identity
---@param spec { maximum: integer, current: integer, delta: integer, sideType: integer } detached source experience facts
function BattleScreenState:startExperienceGaugeTask(key, spec)
  assert(type(spec) == "table", "experience tasks receive detached source facts")
  assert(
    type(spec.sideType) == "number" and spec.sideType == math.floor(spec.sideType),
    "experience task identifies its native side type"
  )
  self._scene:startExpGaugeTask(key, spec)
  self._gaugeVisuals[key] = { sideType = spec.sideType, kind = "experience" }
  self:_invalidatePublishedView()
end

---@param key string task identity under reading
---@return boolean true while the source task is moving
function BattleScreenState:gaugeTaskActive(key)
  return self._scene:gaugeTaskActive(key)
end

---@param key string task identity under reading
---@return number displayed task checkpoint
function BattleScreenState:gaugeTaskValue(key)
  return self._scene:gaugeTaskValue(key)
end

---@param key string task identity under patching
---@param sideType integer? native side type for a health bar
---@return table<integer, { barIndex: integer, tile: integer, sourceTile: integer, fill: integer }> native character-buffer writes
function BattleScreenState:gaugeTaskPatchTiles(key, sideType)
  return self._scene:gaugeTaskPatchTiles(self._manifest.hud.patchSpans, key, sideType)
end

-- Removes the completed task's visual override after its controller has
-- observed the completion gate and accepted the endpoint checkpoint.
---@param key string completed task identity
function BattleScreenState:completeGaugeTask(key)
  self._scene:completeGaugeTask(key)
  self._gaugeVisuals[key] = nil
  self:_invalidatePublishedView()
end

-- Exposes the controller-selected visual state; event timing stays with its owner.
---@param battler table<string, unknown> active player activation
---@param sideType integer native double-player side type
---@param mode string source health-box mode
function BattleScreenState:setHealthBoxMode(battler, sideType, mode)
  self._scene:setHealthBoxMode(battler, sideType, mode)
  self:_invalidatePublishedView()
end

-- Allocates a screen-lifetime transient visual slot for an animation owner.
---@param sourceKey string semantic source route key
---@return { id: integer, sourceKey: string, age: integer } launch-owned instance identity
function BattleScreenState:allocateEffect(sourceKey)
  assert(not self._disposed, "disposed screens allocate no effects")
  self:_invalidatePublishedView()
  return self._scene:allocEffect(sourceKey)
end

-- Supplies the currently selected staged picture and native attributes for
-- one transient slot. Animation policy and source timing remain with the caller.
---@param id integer live screen effect identity
---@param picture table<string, unknown> staged drawable key and native picture state
---@return boolean applied true only when the requested drawable is ready
---@return string? failure terminal staging failure, nil while pending or ready
function BattleScreenState:setEffectPicture(id, picture)
  assert(not self._disposed, "disposed screens update no effects")
  assert(type(picture) == "table" and type(picture.selector) == "string", "transient pictures carry a demand selector")
  self._assets:addSelectors({ picture.selector })
  local assetKey = assert(picture.assetKey, "transient pictures name a staged drawable")
  local image, failure = self._assets:drawable(assetKey --[[@as string]])
  if image == nil then
    return false, failure
  end
  self._scene:setEffectPicture(id, picture)
  self:_invalidatePublishedView()
  return true
end

-- Removes one transient visual slot from future immutable render snapshots.
---@param id integer effect identity under release
function BattleScreenState:releaseEffect(id)
  assert(not self._disposed, "disposed screens release no effects")
  self._scene:releaseEffect(id)
  self:_invalidatePublishedView()
end

---@param tokens table<integer, table<string, unknown>> source menu label token stream
---@return string rendered menu label containing only source glyphs
local function menuLabelText(tokens)
  local glyphs = {}
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      glyphs[#glyphs + 1] = assert(token.text, "menu label glyphs carry decoded text")
    elseif token.kind == "unsupported_control" and token.control == FieldMessageText.ALN_CENTER then
      -- The source text object centers the label at its authored x anchor.
    else
      assert(false, "two-option labels contain only alignment and glyph tokens")
    end
  end
  return table.concat(glyphs)
end

-- Resolves the source nickname question through the staged battle message bank.
---@param manifest table<string, unknown> staged battle manifest
---@param catalog table<string, unknown>? borrowed mon catalog
---@param subject table<string, unknown> exact committed caught mon under naming
---@return string question wording for the Yes/No decision
local function completionQuestionText(manifest, catalog, subject)
  local name = subject.nickname
  if type(name) ~= "string" or name == "" then
    local species = subject.species
    local facts = nil
    if type(species) == "string" then
      facts = assert(catalog, "nickname questions resolve species through the borrowed mon catalog"):species(species)
    elseif type(species) == "number" then
      facts = assert(catalog, "nickname questions resolve species through the borrowed mon catalog"):speciesByNativeId(
        species
      )
    end
    name = type(facts) == "table" and facts.name or nil
  end
  assert(type(name) == "string" and name ~= "", "nickname questions carry the caught mon's visible name")
  return stagedBattleText(manifest, "battle/narration/caught-nickname-question", { name })
end

---@param names table<integer, table<string, unknown>> displayed battlers by combatant identity
---@return string? retained select prompt while the command menu is open, nil otherwise
function BattleScreenState:_commandPrompt(names)
  -- The framed top-screen narration keeps the select prompt through
  -- command root: the menu opens over the printed question instead of
  -- clearing it, so the settled command view carries the wording while
  -- the cue player stays settled behind the open decision. The prompt
  -- names the acting entry only; an unresolvable actor keeps the cue
  -- wording so the slot binding below still guards the resolution.
  if self._mode ~= "command" then
    return nil
  end
  if self._tutorial and self._tutorialStep == TUTORIAL_THROW_STEP then
    return self:_tutorialThrowPrompt()
  end
  if self._request == nil or type(self._request.actors) ~= "table" then
    return nil
  end
  local actors = self._request.actors --[[@as table<integer, table<string, unknown>>]]
  local addressed = actors[self._actorIndex]
  if type(addressed) ~= "table" or type(addressed.combatant) ~= "number" then
    return nil
  end
  local battler = names[
    addressed.combatant --[[@as integer]]
  ]
  if type(battler) ~= "table" or type(battler.name) ~= "string" or battler.name == "" then
    return nil
  end
  -- Safari and Pal Park command prompts name the player trainer with
  -- their own question wording (msg 922 / 1222), while ordinary battles
  -- name the addressed mon (msg 921).
  local promptKey = "battle/child/command-prompt"
  local promptName = battler.name --[[@as string]]
  if self._kind == "safari" then
    promptKey = "battle/child/safari-command-prompt"
    promptName = assert(self._lastPlayerName, "safari command prompts name the trainer")
  elseif self._kind == "pal-park" then
    promptKey = "battle/child/pal-park-command-prompt"
    promptName = assert(self._lastPlayerName, "pal park command prompts name the trainer")
  end
  -- The prompt depends only on the addressed name: it formats once per name.
  if self._commandPromptName ~= promptName then
    self._commandPromptName = promptName
    self._commandPromptText = stagedBattleText(self._manifest, promptKey, {
      promptName,
    })
  end
  return self._commandPromptText
end

---@return string lesson throw prompt in the author's gendered wording
function BattleScreenState:_tutorialThrowPrompt()
  local author = assert(self._tutorialAuthor, "the lesson prompt follows its delivered author")
  return stagedBattleText(self._manifest, "battle/prompt/tutorial-throw/" .. author.prompt, {})
end

-- Places the lesson author on the player side of one delivered view. The
-- author resolves once from the player's own trainer on the first view,
-- so replayed or already rewritten views keep the same author.
---@param view table<string, unknown>? delivered view under rewriting
---@return table<string, unknown>? detached view naming the lesson author, nil without a view
function BattleScreenState:_lessonAuthorView(view)
  if type(view) ~= "table" then
    return nil
  end
  if self._tutorialAuthor == nil then
    local playerTrainer = view.playerTrainer
    local classKey = type(playerTrainer) == "table" and playerTrainer.classKey or nil
    local author = type(classKey) == "string" and TUTORIAL_AUTHORS[classKey] or nil
    assert(author ~= nil, "the lesson author follows the player's own trainer")
    local routes = assert(self._manifest.messages.dynamicRoutes, "lesson authors require staged message routes")
    local route = assert(routes.tutorialAuthor, "lesson authors require the staged tutorial-author route")
    local key = assert(route.variants[author.variant], "the tutorial-author route stages both player genders")
    self._tutorialAuthor = {
      classKey = author.classKey,
      name = stagedBattleText(self._manifest, key, {}),
      prompt = author.prompt,
    }
  end
  local author = self._tutorialAuthor --[[@as table<string, string>]]
  local rewritten = copyValue(view) --[[@as table<string, unknown>]]
  rewritten.playerName = author.name
  rewritten.playerTrainer = { classKey = author.classKey, name = author.name }
  return rewritten
end

---@return table<string, unknown>? lesson finger step driving the open menu, nil when no finger drives it
function BattleScreenState:_tutorialMenuStep()
  local step = self._tutorial and TUTORIAL_STEPS[self._tutorialStep] or nil
  if step == nil or self._mode ~= step.mode or self._menuGateTicks > 0 or self._buttonFeedback ~= nil then
    return nil
  end
  return step
end

-- Advances the lesson finger one source tick and touches its control once
-- the retail timing elapses; the touch presses the control like a tap.
function BattleScreenState:_stepTutorialFinger()
  local step = self:_tutorialMenuStep()
  if step == nil then
    return
  end
  self._tutorialTicks = self._tutorialTicks + 1
  if self._tutorialTicks < step.lead + BattleFinger.TOUCH_TICKS then
    return
  end
  self._tutorialTicks = 0
  self._tutorialStep = math.min(self._tutorialStep + 1, TUTORIAL_THROW_STEP)
  self._selection = step.id
  if step.mode == "command" then
    self:_syncCommandCursor(step.id)
  end
  self:_startButtonFeedback(step.mode, step.id, nil)
end

---@return { id: string, x: integer, y: integer, dy: integer }? touched control, armed sprite center, and pose offset; nil while no finger shows
function BattleScreenState:_tutorialFinger()
  local step = self:_tutorialMenuStep()
  if step == nil or self._tutorialTicks < step.lead then
    return nil
  end
  local dy = BattleFinger.offset(self._tutorialTicks - step.lead)
  if dy == nil then
    return nil
  end
  return { id = step.id, x = step.x, y = step.y, dy = dy }
end

---@param entry table<string, unknown> staged battle ball or trainer source record
---@param firstSlot integer accepted physical MAIN_OBJ bank base
---@return table<string, string> source drawable key to selected physical map path
local function sourceIndexPathsAtSlot(entry, firstSlot)
  local paths = {}
  local function addFrame(frame)
    local sourceIndices = assert(frame.sourceIndices, "composed MAIN_OBJ art has source-index metadata")
    local selector = "slot:" .. tostring(firstSlot)
    local variant =
      assert(sourceIndices.variants[selector], "accepted physical layout has a staged source-index variant")
    assert(variant.firstSlot == firstSlot, "source-index variant names its exact physical palette base")
    local path = assert(type(variant.path) == "string" and variant.path, "source-index variant names its raw sidecar")
    local drawableKeyValue = frame.drawableKey
    assert(type(drawableKeyValue) == "string" and drawableKeyValue, "source frame names its drawable")
    local drawableKey = drawableKeyValue --[[@as string]]
    paths[drawableKey] = path
  end
  if type(entry.frames) == "table" then
    for _, frame in ipairs(entry.frames) do
      addFrame(frame)
    end
    local opening = assert(entry.opening, "a staged ball carries its opening animation")
    for _, frame in ipairs(opening.frames) do
      addFrame(frame)
    end
  else
    local animation = assert(entry.animation, "trainer source art stages its animation frames")
    local sequences = animation.sequences
    if type(sequences) == "table" and #sequences > 0 then
      for _, sequence in ipairs(sequences) do
        for _, frame in ipairs(sequence.frames) do
          addFrame(frame)
        end
      end
    else
      for _, frame in ipairs(animation.frames) do
        addFrame(frame)
      end
    end
  end
  return paths
end

-- Shared icon animation grade: hit points, maximum, condition, and the
-- animation frame class shared by command and target icons.
---@param record table<string, unknown> icon record carrying hit points and condition
---@return number hit points
---@return number maximum hit points
---@return integer animation class
local function snapshotIconAnimation(record)
  local hp = tonumber(record.hp) or 0
  local maxHp = tonumber(record.maxHp) or 0
  local condition = type(record.condition) == "string" and record.condition:lower() or ""
  local animation = 0
  if hp > 0 and condition ~= "sleep" then
    if condition == "poison" or condition == "bad-poison" or condition == "toxic" then
      animation = 5
    elseif maxHp > 0 then
      local pixels = math.max(1, math.floor(hp * 48 / maxHp))
      animation = hp == maxHp and 1 or pixels > 24 and 2 or pixels > 9 and 3 or 4
    end
  end
  return hp, maxHp, animation
end

-- Answers an emptied screen-owned table for one named part of the retained
-- paint view while a retained build runs, and a fresh table otherwise:
-- the retained view rewrites its parts in place on every build.
---@param self BattleScreenState
---@param name string retained view part
---@return table<string, unknown> emptied part table
local function viewTable(self, name)
  if not self._buildingRetained then
    return {}
  end
  local part = self._viewScratch[name]
  if part == nil then
    part = {}
    self._viewScratch[name] = part
  else
    for key in pairs(part) do
      part[key] = nil
    end
  end
  return part
end

-- Interned "<prefix><key>" demand selectors: per-frame demand never
-- rebuilds the same selector string.
local PREFIXED_KEYS = {}

---@param prefix string selector prefix
---@param key string semantic key
---@return string interned selector
local function prefixedKey(prefix, key)
  local byKey = PREFIXED_KEYS[prefix]
  if byKey == nil then
    byKey = {}
    PREFIXED_KEYS[prefix] = byKey
  end
  local selector = byKey[key]
  if selector == nil then
    selector = prefix .. key
    byKey[key] = selector
  end
  return selector
end

local ROSTER_GROUPS = { "own", "foes" }

-- Stages opening trainers and battle balls behind their asset holder.
---@param self BattleScreenState
---@param openingPresentation table<string, unknown>? opening presentation under stage
---@param latest table<string, unknown>? latest battle view under stage
local function stageSnapshotOpening(self, openingPresentation, latest)
  if openingPresentation == nil then
    return
  end
  -- Demand before dereference: every selector the opening names
  -- reaches the asset holder before any entry lookup, and a still
  -- pending leaf only skips enrichment on this pass. The per-launch
  -- entry maps stay stable, so a later ready pass enriches the same
  -- slide records without replacing the timeline tables.
  local trainerPictures = viewTable(self, "trainerPictures") ---@type string[]
  if openingPresentation.playerTrainerVisible == true and type(latest) == "table" then
    local playerTrainer = latest.playerTrainer
    if type(playerTrainer) == "table" and type(playerTrainer.classKey) == "string" then
      trainerPictures[#trainerPictures + 1] = prefixedKey("back:", playerTrainer.classKey)
    end
  end
  if openingPresentation.foeTrainerVisible == true and type(latest) == "table" then
    local foeTrainers = latest.foeTrainers
    if type(foeTrainers) == "table" then
      for _, trainer in ipairs(foeTrainers) do
        if type(trainer) == "table" and type(trainer.classKey) == "string" then
          trainerPictures[#trainerPictures + 1] = prefixedKey("front:", trainer.classKey)
        end
      end
    end
  end
  self._assets:addTrainerPictures(trainerPictures)
  local battleBalls = viewTable(self, "battleBalls") ---@type string[]
  if type(latest) == "table" then
    for _, groupName in ipairs(ROSTER_GROUPS) do
      local group = latest[groupName]
      if type(group) == "table" then
        for _, record in ipairs(group) do
          if type(record) == "table" and record.active ~= false and type(record.ballKey) == "string" then
            battleBalls[#battleBalls + 1] = prefixedKey("ball:", record.ballKey)
          end
        end
      end
    end
  end
  self._assets:addBattleBalls(battleBalls)
end

-- Enriches opening trainer slides with staged picture metadata and palette order.
---@param self BattleScreenState
---@param openingPresentation table<string, unknown>? opening presentation under enrich
---@param sceneAssets table<string, unknown>? staged scene layer under enrich
local function enrichSnapshotSlides(self, openingPresentation, sceneAssets)
  if openingPresentation == nil then
    return
  end
  local view = self._manifest --[[@as table<string, unknown>]]
  local trainerEntries = view.trainerPictures.entries
  local nativePaletteLayout = type(sceneAssets) == "table" and sceneAssets.nativePaletteLayout or nil
  local nativeTrainerLayouts = type(nativePaletteLayout) == "table" and nativePaletteLayout.trainers or nil
  for slideIndex, slide in ipairs(openingPresentation.trainerSlides or {}) do
    local selector = assert(type(slide.selector) == "string" and slide.selector, "trainer slides name a staged picture")
    if type(nativeTrainerLayouts) == "table" then
      local layout =
        assert(nativeTrainerLayouts[slideIndex], "visible trainer slides have an ordered physical palette instance")
      assert(layout.selector == selector, "trainer slides follow their accepted physical palette order")
      slide.paletteLayoutIndex = slideIndex
      slide.sourceIndexPaths = layout.sourceIndexPaths
    end
    local entry = trainerEntries[selector]
    if entry ~= nil then
      local frame = assert(type(slide.frame) == "number" and slide.frame, "trainer slides select a source frame")
      local sourceSequence = assert(slide.sourceSequence, "trainer slides identify their source animation sequence")
      local animationData = assert(entry.animation, "trainer picture metadata stages animation frames")
      local animation = sourceSequence == 0 and animationData or animationData.sequences[sourceSequence + 1]
      assert(animation ~= nil, "trainer slide sequence is staged")
      local sourceFrame = assert(animation.frames[frame + 1], "trainer slide frame resolves to staged source metadata")
      local offset = assert(sourceFrame.rasterOffset, "trainer frame metadata includes its raster origin")
      slide.drawableKey = assert(sourceFrame.drawableKey, "trainer frame metadata includes its exact drawable key")
      slide.x = assert(type(slide.x) == "number" and slide.x, "trainer slides carry an origin x") + offset.x
      slide.y = assert(type(slide.y) == "number" and slide.y, "trainer slides carry an origin y") + offset.y
    end
  end
end

-- Collects one side's committed six-ball gauge statuses, defaulting
-- every slot to absent: older or synthetic views without committed
-- statuses paint no balls instead of guessing.
---@param latest table<string, unknown>? latest battle view under snapshot
---@param key string ball status field under collection
---@return table<integer, integer> six committed ball statuses
local function snapshotBalls(self, latest, key)
  local balls = viewTable(self, key) --[[@as table<integer, integer>]]
  for index = 1, 6 do
    balls[index] = 0
  end
  if type(latest) == "table" and type(latest[key]) == "table" then
    local committed = latest[key] --[[@as table<integer, unknown>]]
    for index = 1, 6 do
      local status = committed[index]
      if type(status) == "number" and status % 1 == 0 and status >= 0 and status <= 3 then
        balls[index] = status --[[@as integer]]
      end
    end
  end
  return balls
end

-- Collects the snapshot ball statuses and combatant records by slot.
---@param self BattleScreenState
---@param battlers table<integer, table<string, unknown>> detached battlers under snapshot
---@return table<integer, integer> committed own ball statuses
---@return table<integer, integer> committed foe ball statuses
---@return table<integer, table<string, unknown>> battlers by combatant
local function snapshotRoster(self, battlers)
  local latest = self._pendingFinal or self._latestView
  local ownBalls = snapshotBalls(self, latest, "ownBalls")
  local foeBalls = snapshotBalls(self, latest, "foeBalls")
  local names = viewTable(self, "names") --[[@as table<integer, table<string, unknown>>]]
  for _, battler in ipairs(battlers) do
    if type(battler) == "table" and type(battler.combatant) == "number" then
      names[battler.combatant] = battler
    end
  end
  return ownBalls, foeBalls, names
end

-- Resolves the snapshot narration line from notice, timeline, and prompts.
---@param self BattleScreenState
---@param names table<integer, table<string, unknown>> battlers by combatant
---@return string? message
---@return table<string, unknown>? level-up stats
local function snapshotMessage(self, names)
  local commandPrompt = self:_commandPrompt(names)
  local timelineMessage = self._timeline:message()
  local timelineMessageActive = self._timeline:messageActive()
  local levelUpStats = self._timeline:levelUpStats()
  local message = self._notice
  if message == nil or message == "" then
    if (self._showTimelineMessage or timelineMessageActive) and timelineMessage ~= "" then
      message = timelineMessage
    else
      local shiftPrompt = self:_shiftPrompt()
      local useNextPrompt = self:_useNextPrompt()
      local askPrompt = self:_confirmPrompt()
      message = shiftPrompt or useNextPrompt or askPrompt or commandPrompt or timelineMessage
    end
  end
  return message, levelUpStats
end

-- Resolves the acting record and active battler behind command selection.
---@param self BattleScreenState
---@param names table<integer, table<string, unknown>> battlers by combatant
---@param battlers table<integer, table<string, unknown>> detached battlers under snapshot
---@return table<string, unknown>? acting record
---@return table<string, unknown>? active battler
local function snapshotActing(self, names, battlers)
  local acting = nil
  local activeBattler = nil
  local addressedActor = false
  if self._request ~= nil and type(self._request.actors) == "table" then
    local actors = self._request.actors --[[@as table<integer, table<string, unknown>>]]
    local addressed = actors[self._actorIndex]
    if type(addressed) == "table" then
      addressedActor = true
      activeBattler = type(addressed.combatant) == "number" and names[addressed.combatant] or nil
      if activeBattler == nil and type(addressed.combatant) ~= "number" then
        -- A command actor that names no combatant still acts for the
        -- near side: resolve the lead live player-side record so the
        -- menu slide keeps its source slot instead of vanishing. A
        -- combatant that names no displayed battler stays dangling
        -- and trips the slot binding below.
        local lead = nil
        for _, id in ipairs(self._timeline:order()) do
          local shown = names[id]
          if type(shown) == "table" and shown.side == 1 and shown.visible ~= false then
            lead = shown
            break
          end
        end
        activeBattler = lead
      end
      acting = viewTable(self, "acting")
      acting.index = self._actorIndex
      acting.total = #actors
      acting.combatant = addressed.combatant
      acting.activation = addressed.activation
      acting.sideType = type(activeBattler) == "table" and activeBattler.sideType or nil
    end
  end
  if
    activeBattler == nil
    and not addressedActor
    and (self._mode == "command" or self._mode == "moves" or self._mode == "target")
  then
    for _, battler in ipairs(battlers) do
      if battler.side == 1 and battler.visible ~= false then
        activeBattler = battler
        break
      end
    end
  end
  if
    activeBattler ~= nil
    and activeBattler.side == 1
    and (self._mode == "command" or self._mode == "moves" or self._mode == "target")
  then
    local angle = math.rad(20 * self._activeEffectTick)
    -- The safari bar type admits no active-effect bob: retail
    -- excludes types 6/7 from the bob task entirely.
    if self._kind ~= "safari" then
      activeBattler.hudOffsetY = math.modf(1.5 * math.sin(angle))
    end
    if self._kind ~= "safari" and self._kind ~= "pal-park" then
      activeBattler.pictureYOffset = (
        type(activeBattler.pictureYOffset) == "number" and activeBattler.pictureYOffset or 0
      ) + math.modf(1.5 * math.sin(math.rad(180 + 20 * self._activeEffectTick)))
    end
  end
  return acting, activeBattler
end

-- Builds the command icon behind the acting record.
---@param self BattleScreenState
---@param acting table<string, unknown>? acting record
---@param latest table<string, unknown>? latest battle view under snapshot
---@return table<string, unknown>? command icon
local function snapshotCommandIcon(self, acting, latest)
  local commandIcon = nil
  if type(latest) == "table" and type(latest.own) == "table" then
    local iconRecord = nil
    if type(acting) == "table" then
      for _, record in ipairs(latest.own) do
        if type(record) == "table" and record.combatant == acting.combatant and record.active ~= false then
          iconRecord = record
          break
        end
      end
    end
    if iconRecord == nil then
      -- The lead the command menu will show: the lowest party slot when the
      -- own roster carries party sources, otherwise the first active own
      -- battler (scripted lessons field no party slot). Demanding its icon
      -- from the first published roster lets the page prepare while the
      -- opening plays instead of reopening the demand on the menu frame.
      local withoutSlot = nil
      for _, record in ipairs(latest.own) do
        if type(record) == "table" and record.active ~= false then
          if type(record.slot) == "number" then
            iconRecord = record
            break
          end
          withoutSlot = withoutSlot or record
        end
      end
      iconRecord = iconRecord or withoutSlot
    end
    if
      iconRecord ~= nil
      and type(iconRecord.species) == "string"
      and type(iconRecord.form) == "number"
      and iconRecord.form % 1 == 0
      and iconRecord.form >= 0
    then
      local iconKey = MonCache.iconSelector(iconRecord.species, iconRecord.form --[[@as integer]], false)
      if self._monIconProvider ~= nil then
        local hp, maxHp, animation = snapshotIconAnimation(iconRecord)
        commandIcon = viewTable(self, "commandIcon")
        commandIcon.key = iconKey
        commandIcon.hp = hp
        commandIcon.maxHp = maxHp
        commandIcon.animation = animation
        commandIcon.frameIndex = animation == 0 and 1 or math.floor(self._iconAnimationTick / (animation + 2)) % 2 + 1
        commandIcon.rightOfLabel = type(acting) == "table" and acting.sideType == 4
      end
    end
  end
  return commandIcon
end

-- Icon selectors the party list paints for the current own-party
-- snapshot, derived like the battle party model's slots. Empty until a
-- request packet carries the snapshot or without the field icon provider.
---@param self BattleScreenState
---@return string[] icon selectors in snapshot order
local function partyIconKeys(self)
  local keys = viewTable(self, "partyIconKeys")
  if self._monIconProvider == nil or self._partySnapshot == nil then
    return keys
  end
  for _, record in ipairs(self._partySnapshot) do
    if type(record) == "table" and type(record.species) == "string" then
      local form = type(record.form) == "number" and record.form or 0
      keys[#keys + 1] = MonCache.iconSelector(record.species, form --[[@as integer]], false)
    end
  end
  return keys
end

-- Collects drawable icon keys behind the command icon, the party list,
-- and child slots. The party snapshot's icons stay demanded so opening
-- the party list never grows the demand under its first frame.
---@param self BattleScreenState
---@param commandIcon table<string, unknown>? command icon
---@return string[] icon keys
local function snapshotIconKeys(self, commandIcon)
  local iconKeys = viewTable(self, "iconKeys")
  if commandIcon ~= nil then
    iconKeys[1] = commandIcon.key
  end
  -- The frozen held contest catch stages its icon beside the command
  -- icon so the contest menu never paints a pending-to-ready swap.
  if self._kind == "bug-contest" and type(self._contestHeld) == "table" then
    local held = self._contestHeld --[[@as table<string, unknown>]]
    if type(held.iconKey) == "string" then
      iconKeys[#iconKeys + 1] = held.iconKey
    end
  end
  for _, key in ipairs(partyIconKeys(self)) do
    iconKeys[#iconKeys + 1] = key
  end
  local activeChildView = self._subflows:status().childView
  local childNative = type(activeChildView) == "table" and activeChildView.native or nil
  local childParty = type(childNative) == "table" and childNative.view or nil
  local childSlots = type(childParty) == "table" and childParty.slots or nil
  if type(childSlots) == "table" then
    for _, slot in ipairs(childSlots) do
      if type(slot) == "table" and slot.occupied == true and type(slot.iconKey) == "string" then
        iconKeys[#iconKeys + 1] = slot.iconKey
      end
    end
  end
  return iconKeys
end

-- Builds target records with icons behind the target candidates.
---@param self BattleScreenState
---@param names table<integer, table<string, unknown>> battlers by combatant
---@param iconKeys string[] icon keys under extension
---@return table<integer, table<string, unknown>>? targets
---@return string[] icon keys
local function snapshotTargets(self, names, iconKeys)
  local targets = nil ---@type table<integer, table<string, unknown>>?
  if self._targetCandidates ~= nil then
    targets = viewTable(self, "targets") --[[@as table<integer, table<string, unknown>>]]
    for _, candidate in ipairs(self._targetCandidates) do
      local known = type(candidate.combatant) == "number" and names[candidate.combatant] or nil
      local iconKey = nil
      if
        type(known) == "table"
        and known.visible ~= false
        and type(known.species) == "string"
        and type(known.form) == "number"
        and known.form % 1 == 0
        and known.form >= 0
      then
        iconKey = MonCache.iconSelector(known.species, known.form --[[@as integer]], false)
        iconKeys[#iconKeys + 1] = iconKey
      end
      local iconFrameIndex = nil
      if iconKey ~= nil then
        assert(type(known) == "table" and known.visible ~= false, "a target icon belongs to a visible battler")
        local _, _, animation = snapshotIconAnimation(known)
        iconFrameIndex = animation == 0 and 1 or math.floor(self._iconAnimationTick / (animation + 2)) % 2 + 1
      end
      local gender = type(known) == "table" and known.gender or nil
      if gender == nil and type(known) == "table" and type(known.portraitSelector) == "string" then
        gender = known.portraitSelector:match("^[^/]+/f%d+/([^/]+)/")
      end
      local controlId = type(known) == "table"
          and known.visible ~= false
          and TARGET_CONTROL_BY_SIDE_TYPE[
            known.sideType --[[@as integer?]]
          ]
        or nil
      candidate.controlId = controlId
      targets[#targets + 1] = {
        id = controlId,
        fragmentId = candidate.id,
        position = candidate.position,
        enabled = candidate.enabled == true,
        reason = candidate.reason,
        name = (type(known) == "table" and known.visible ~= false and type(known.name) == "string") and known.name
          or nil,
        level = type(known) == "table" and known.level or nil,
        gender = gender,
        iconKey = iconKey,
        iconFrameIndex = iconFrameIndex,
        sideType = type(known) == "table" and known.sideType or nil,
        visible = type(known) == "table" and known.visible ~= false,
        exists = candidate.exists == true,
        side = type(known) == "table" and known.side or nil,
      }
    end
  end
  return targets, iconKeys
end

-- Builds completion child views, prompts, and button feedback.
---@param self BattleScreenState
---@return table<string, unknown>? child view
---@return string? completion prompt
---@return table<string, unknown>? button feedback
---@return table<string, unknown>? armed button
local function snapshotCompletionViews(self)
  local childView = self:_completionChildView(copyValue(self._subflows:status().childView))
  if type(childView) == "table" then
    if childView.kind == "party" then
      childView.sourceTitle = stagedBattleText(self._manifest, "battle/child/party-title", {})
    elseif childView.kind == "target" then
      childView.sourceTitle = stagedBattleText(self._manifest, "battle/child/target-title", {})
    elseif childView.kind == "move" then
      childView.sourcePrompt = stagedBattleText(self._manifest, "battle/child/move-prompt", {})
    end
    -- The retail learn/forget pages carry their own chrome through the
    -- transcribed windows: no invented modal title or prompt rides them.
  end
  -- While the nickname question waits for its answer, the prompt names
  -- the decision instead of the settled terminal cue behind it. The
  -- prompt stays hidden until the restored fade completes, matching
  -- the gated child view above.
  local completionPrompt = nil
  if self._completion ~= nil and self._outcomeDone and self._completion.stage == "question" then
    local gated = self:_postCatchSpecimenActive() and not self:_captureHandoffSettled()
    if not gated then
      completionPrompt = completionQuestionText(
        self._manifest,
        self._monCatalog,
        self._completion.subject --[[@as table<string, unknown>]]
      )
    end
  end
  local buttonFeedback = nil
  local armed = self._armed
  if self._buttonFeedback ~= nil then
    local feedback = self._buttonFeedback --[[@as table<string, unknown>]]
    local ticks = feedback.ticks --[[@as integer]]
    buttonFeedback = {
      scope = feedback.scope,
      id = feedback.id,
      offsetY = ticks == 0 and -2 or ticks == 1 and -1 or 0,
    }
    if ticks == 0 then
      armed = { scope = feedback.scope, id = feedback.id }
    end
  end
  return childView, completionPrompt, buttonFeedback, armed
end

-- Copies staged terrain sprites with resolved drawables.
---@param self BattleScreenState
---@param terrainSprites table<string, unknown>? staged terrain sprites
---@param retained boolean true when the views belong to the retained paint view
---@return table<string, unknown>? terrain sprite views
local function snapshotTerrainSprites(self, terrainSprites, retained)
  local terrainSpritesView = terrainSprites
  if type(terrainSprites) == "table" then
    -- The retained view rewrites one screen-owned record per side.
    terrainSpritesView = retained and self._terrainSpritesOut or {}
    for side in pairs(terrainSpritesView) do
      if type(terrainSprites[side]) ~= "table" then
        terrainSpritesView[side] = nil
      end
    end
    for side, sprite in pairs(terrainSprites) do
      if type(sprite) == "table" then
        local copy = retained and terrainSpritesView[side] or {}
        for key in pairs(copy) do
          if sprite[key] == nil then
            copy[key] = nil
          end
        end
        for key, value in pairs(sprite) do
          copy[key] = value
        end
        local drawableKey = self._terrainKeys[side]
        if drawableKey == nil then
          drawableKey = "scene-terrain:" .. self._sceneKey .. ":" .. side
          self._terrainKeys[side] = drawableKey
        end
        local drawable = self._assets:drawable(drawableKey)
        if drawable ~= nil then
          copy.drawable = drawable
        end
        terrainSpritesView[side] = copy
      end
    end
  end
  return terrainSpritesView
end

---@param self BattleScreenState
---@return table<string, unknown> HUD sections behind the launch kind
local function hudSectionsOf(self)
  return {
    player = self._kind == "safari" and assert(self._manifest.hud.safari, "safari launches stage the ball-counter bar")
      or self._manifest.hud.player,
    enemy = self._manifest.hud.enemy,
  }
end

---@param self BattleScreenState
---@return table<string, unknown> staged menu screens by menu
local function menuLayersOf(self)
  return {
    command = self._manifest.menus.command.screens,
    moves = self._manifest.menus.moves.screens,
    target = self._manifest.menus.target.screens,
    twoOption = self._manifest.menus.twoOption.screens,
  }
end

---@param self BattleScreenState
---@return table<string, unknown> staged text palettes by printer role
local function textPalettesOf(self)
  return {
    narration = self._manifest.messages.roles.narration.palette,
    hud = self._manifest.messages.roles.hud.palette,
    menu = self._manifest.messages.roles.menu.palette,
    bag = self._manifest.messages.roles.bag.palette,
    party = self._manifest.messages.roles.party.palette,
  }
end

-- The retained paint view's manifest-derived sections: the staged
-- manifest never changes for a screen, so they build once per launch kind
-- and every retained view borrows them read-only.
---@param self BattleScreenState
---@return table<string, unknown> per-screen static view sections
local function staticViewParts(self)
  local static = self._staticViewParts
  if static == nil or static.kind ~= self._kind then
    static = {
      kind = self._kind,
      hudSections = hudSectionsOf(self),
      gaugeFamilies = {
        player = self._manifest.hud.partyGauges[2],
        enemy = self._manifest.hud.partyGauges[1],
      },
      menuLayers = menuLayersOf(self),
      menuText = self:_menuText(),
      textPalettes = textPalettesOf(self),
      menuDynamicFields = self:_menuDynamicFields(),
    }
    self._staticViewParts = static
  end
  return static
end

-- The retained view's command and move facts: both derive only from the
-- addressed request options and the launch kind, so they rebuild once per
-- change of those inputs and every retained view borrows them read-only.
---@param self BattleScreenState
---@return table<integer, table<string, unknown>> commands
---@return table<integer, table<string, unknown>> moves
local function retainedMenuFacts(self)
  local cached = self._menuFacts
  if
    cached.commands == nil
    or cached.request ~= self._request
    or cached.options ~= self._options
    or cached.actorIndex ~= self._actorIndex
    or cached.kind ~= self._kind
    or cached.tutorial ~= self._tutorial
  then
    cached.request = self._request
    cached.options = self._options
    cached.actorIndex = self._actorIndex
    cached.kind = self._kind
    cached.tutorial = self._tutorial
    cached.commands = self:_commands()
    cached.moves = self:_moves()
  end
  return cached.commands, cached.moves
end

---@param borrowStatic boolean? true when the caller retains the view and guarantees no external mutation
---@return table<string, unknown> internal semantic snapshot for resolvers and renderers; the retained (borrowStatic) view is one screen-owned table rewritten by each retained build
function BattleScreenState:_snapshot(borrowStatic)
  self._buildingRetained = borrowStatic == true
  local battlers, openingPresentation
  if borrowStatic == true then
    -- The retained paint view owns these copies and rewrites them in
    -- place on its next build.
    battlers = self._timeline:battlers(self._viewBattlersScratch)
    self._viewBattlersScratch = battlers
    openingPresentation = self._timeline:openingPresentation(self._viewOpeningScratch)
    if openingPresentation ~= nil then
      self._viewOpeningScratch = openingPresentation
    end
  else
    battlers = self._timeline:battlers()
    openingPresentation = self._timeline:openingPresentation()
  end
  local sceneAssets = self._assets:sceneLayer()
  local introLayer = type(sceneAssets) == "table" and sceneAssets.introLayer or nil
  local terrainSprites = type(sceneAssets) == "table" and sceneAssets.terrainSprites or nil
  local latest = self._pendingFinal or self._latestView
  stageSnapshotOpening(self, openingPresentation, latest)
  enrichSnapshotSlides(self, openingPresentation, sceneAssets)
  for _, battler in ipairs(battlers) do
    battler.shakeDx = self._timeline:shake(battler.combatant --[[@as integer]])
  end
  self._scene:observe(battlers)
  enrichScene(self, battlers)
  -- The native nickname scene replaces the battle with the caught
  -- specimen centered at (128,72) over the restored battle background
  -- after the Dex popup retires (ALREADY_CAUGHT constructs it there;
  -- first catches slide it to center then delete the popup). Both new
  -- and repeat catches
  -- enter this scene from the hidden foe: project the staged portrait
  -- as the sole main-scene picture with a neutral pose, no shadow,
  -- HUD, or battle effects, instead of appending a copy behind the
  -- still-live player and HUD. Contest/tutorial keep their own paths
  -- and never enter here. The record is built neutral from the
  -- committed capture identity and its staged front portrait, never by
  -- copying the live battle battler with a blacklist of pose fields.
  if self:_postCatchIncomingActive() then
    -- Bind the donor portrait to the committed capture identity.
    -- The donor is the live battle battler for the caught mon, so its
    -- full portrait selector (species/form/gender/shiny/front) already
    -- names the correct art; matching species/form only selects which
    -- foe donated it in doubles. A mismatched or missing donor never
    -- stands in: the snapshot fails loudly instead of publishing the
    -- old roster as a plausible specimen scene.
    local subject = self._completion ~= nil and self._completion.subject or nil
    assert(type(subject) == "table", "the specimen scene requires the committed capture subject")
    local subjectSpecies
    if type(subject.species) == "string" then
      subjectSpecies = subject.species
    elseif type(subject.species) == "number" then
      local catalog = assert(self._monCatalog, "numeric capture subjects resolve through the mon catalog")
      local ok, key = pcall(function()
        return catalog:speciesKeyByNativeId(subject.species)
      end)
      assert(ok and type(key) == "string", "numeric capture subjects resolve to a species key")
      subjectSpecies = key
    else
      error("capture subjects carry their species", 0)
    end
    local subjectForm
    if type(subject.form) == "number" then
      subjectForm = subject.form
    end
    local donor = nil
    local portraitSelector = nil
    local hadLiveDonor = false
    for _, candidate in ipairs(battlers) do
      if type(candidate) == "table" and candidate.side ~= 1 and type(candidate.portraitSelector) == "string" then
        hadLiveDonor = true
        local selector = candidate.portraitSelector --[[@as string]]
        -- Canonical portrait selectors are `<speciesKey>/f<form>/<gender>/<finish>[/back]`
        -- where species keys are nonempty and may contain lowercase,
        -- dots, and other mod-safe characters. Split on "/" instead of
        -- inventing a narrower uppercase-only format.
        local species, form = selector:match("^([^/]+)/f(%d+)/")
        assert(species ~= nil, "donor portraits carry a canonical species/form selector")
        if species ~= subjectSpecies then
          -- A different species never stands in for the caught mon.
        elseif subjectForm ~= nil and tonumber(form) ~= nil and tonumber(form) ~= subjectForm then
          -- A different form never stands in for the caught mon.
        else
          local attributes = BattleScene.pictureAttributes(self._manifest, selector)
          assert(attributes ~= nil, "donor portraits resolve staged front picture attributes")
          assert(selector:match("/back$") == nil, "the specimen scene stages the front-facing Pokepic")
          donor = candidate
          portraitSelector = selector
          break
        end
      end
    end
    if portraitSelector == nil and hadLiveDonor then
      assert(
        type(portraitSelector) == "string" and type(donor) == "table",
        "the specimen scene requires a staged donor portrait matching the caught identity"
      )
    end
    if portraitSelector == nil and not hadLiveDonor then
      -- No live foe portrait survived to donate: derive the exact front
      -- selector from the committed capture identity through the same
      -- canonical rule the foe display owns (species, form, personality,
      -- trainer identity, gender ratio, shininess). Availability never
      -- selects the art; the derived selector must resolve staged front
      -- picture attributes or the snapshot fails loudly. Mismatched live
      -- donors already failed above.
      local captureFrontSelector = require("game.hgss.src.battle.BattlePresentationModel").captureFrontSelector
      local derived = captureFrontSelector(self._completion.subject, self._monCatalog)
      assert(
        type(derived) == "string",
        "the specimen scene requires the committed capture identity to resolve its exact front art"
      )
      local attributes = BattleScene.pictureAttributes(self._manifest, derived)
      assert(attributes ~= nil, "the derived specimen selector resolves staged front picture attributes")
      assert(derived:match("/back$") == nil, "the specimen scene stages the front-facing Pokepic")
      portraitSelector = derived
      local derivedHeight = 0
      if type(attributes.height) == "number" then
        derivedHeight = attributes.height
      end
      -- The derived specimen carries no live battle identity: it owns
      -- no combatant/activation so downstream rosters never mistake it
      -- for a live foe slot. The portrait selector and staged height
      -- already name its exact front art through the canonical owner.
      donor = {
        side = 2,
        portraitSelector = derived,
        sourceHeight = derivedHeight,
      }
    end
    if portraitSelector == nil then
      assert(
        type(portraitSelector) == "string" and type(donor) == "table",
        "the specimen scene requires a staged donor portrait matching the caught identity"
      )
    end
    -- The committed capture subject names the caught identity; the
    -- staged donor portrait names its front art. Either source alone
    -- is insufficient, so the scene requires both (asserted above).
    do
      local donorView = donor --[[@as table<string, unknown>]]
      local sourceHeight = type(donorView.sourceHeight) == "number" and donorView.sourceHeight or 0
      local probe = { side = 2, portraitSelector = portraitSelector, sourceHeight = sourceHeight }
      local row = BattleScene.slotRow(probe, nil, self._manifest.battlefield.slots)
      -- Native first catches keep the already-lit centered picture while
      -- the restored BG/OBJ palettes fade in (no second Pokepic fade);
      -- repeat catches construct a fresh front-facing Pokepic at (128,72)
      -- and fade it from black with its own 1-per-tick Pokepic cadence
      -- while the BG/OBJ channel fades with even steps. First catches
      -- banked black through the registration card, repeats entered
      -- with no card.
      local repeatCatch = self._registrationComplete ~= true
      local fadeIntensity = nil
      if repeatCatch and self._capturePokepic ~= nil and self._capturePokepic > 0 then
        fadeIntensity = self._capturePokepic
      elseif
        repeatCatch
        and self._capturePokepic == nil
        and self._cardFade ~= nil
        and self._cardFade == 16
        and self._restoredFadeArmed == true
      then
        -- Legacy injected hold frames stage only the BG/OBJ coefficient:
        -- at black both channels agree, so the held specimen reads 16.
        fadeIntensity = 16
      end
      local specimenFade = fadeIntensity ~= nil and { applied = true, targetColor = 0, intensity = fadeIntensity }
        or nil
      local specimen = {
        portraitSelector = portraitSelector,
        side = 2,
        sideType = row.sideType,
        combatant = donorView.combatant,
        activation = donorView.activation,
        sourceHeight = sourceHeight,
        entryDx = 128 - row.settledX,
        entryDy = 72 - (row.settledY + sourceHeight),
        visible = true,
        hudVisible = false,
        -- Native repeat catches construct a fresh front-facing Pokepic
        -- at (128,72) with no inherited battle shadow: suppress the
        -- shadow three ways so no nonzero species shadow can leak
        -- through a copied offset, and hold the picture at a neutral
        -- frame with no lift, travel, affine, tint, or battle motion.
        shadowVisible = false,
        shadowSize = 0,
        shadowHeight = 0,
        shadowOffsetX = 0,
        shadowOffsetY = 0,
        shadowAffine = false,
        shadowAdjustX = nil,
        shadowAdjustY = nil,
        pictureVisible = false,
        pictureFrame = 0,
        pictureXOffset = 0,
        pictureYOffset = 0,
        motionDx = 0,
        motionDy = 0,
        shakeDx = 0,
        affineMode = nil,
        affineWidth = nil,
        affineHeight = nil,
        -- The repeat specimen rides its own Pokepic fade (nil while lit).
        paletteFade = specimenFade,
        motionBlend = nil,
        scaleX = 1,
        scaleY = 1,
        active = true,
      }
      -- Scene replacement, not an extra foe: the old player, HUD, and
      -- donor records retire with the battle main.
      battlers = { specimen }
    end
  end
  -- Native outgoing fades MAIN_BG + MAIN_OBJ together: the compositor
  -- battlefield fade covers BG3 while the old battler pictures ride the
  -- same palette coefficient as OBJ fades. The first-catch outgoing runs
  -- while the registration card still owns the announcement (no nickname
  -- completion yet), so it must ride the card fade too, not only the
  -- completion-owned interval.
  do
    local registrationActive = self._registrationChild ~= nil and self._registrationComplete ~= true
    local completionOutgoing = self:_postCatchSpecimenActive() and not self:_postCatchIncomingActive()
    if self._cardFade ~= nil and self._cardFade > 0 and (registrationActive or completionOutgoing) then
      for _, battler in ipairs(battlers) do
        if type(battler) == "table" then
          battler.paletteFade = { applied = true, targetColor = 0, intensity = self._cardFade }
        end
      end
    end
  end
  local ownBalls, foeBalls, names = snapshotRoster(self, battlers)
  local message, levelUpStats = snapshotMessage(self, names)
  local acting = snapshotActing(self, names, battlers)
  local commandIcon = snapshotCommandIcon(self, acting, latest)
  local iconKeys = snapshotIconKeys(self, commandIcon)
  local menuWindows = nil
  if self._mode == "command" and self._menuGateTicks > 0 and type(acting) == "table" then
    local sideType = acting.sideType
    assert(
      type(sideType) == "number" and sideType % 1 == 0,
      "the active command actor resolves its integer source battle slot"
    )
    menuWindows = menuSlideState(self._menuRevealStep, sideType --[[@as integer]])
  end
  local targets
  targets, iconKeys = snapshotTargets(self, names, iconKeys)
  self._assets:setIconKeys(iconKeys)
  local staged = viewTable(self, "staged")
  if self._request ~= nil and type(self._request.actors) == "table" then
    local actors = self._request.actors --[[@as table<integer, table<string, unknown>>]]
    for index, addressed in ipairs(actors) do
      local fragment = self._staged[index]
      if type(fragment) == "table" and type(addressed) == "table" then
        staged[#staged + 1] = {
          index = index,
          combatant = addressed.combatant,
          kind = fragment.kind,
        }
      end
    end
  end
  local gaugePatchTiles = viewTable(self, "gaugePatchTiles")
  for key, visual in pairs(self._gaugeVisuals) do
    local side = gaugePatchTiles[visual.sideType]
    if side == nil then
      side = {}
      gaugePatchTiles[visual.sideType] = side
    end
    side[visual.kind] = self._scene:gaugeTaskPatchTiles(self._manifest.hud.patchSpans, key, visual.sideType)
  end
  local childView, completionPrompt, buttonFeedback, armed = snapshotCompletionViews(self)
  local completionQuestion = self:_completionQuestionActive()
  local questionTwoOption = nil
  if completionQuestion and type(childView) == "table" then
    questionTwoOption = (childView --[[@as table<string, unknown>]]).twoOption
  end
  local terrainSpritesView = snapshotTerrainSprites(self, terrainSprites, borrowStatic == true)
  -- Safari launches present the timeline's event-time counter and
  -- its two localized windows; ordinary launches carry neither.
  -- Contest launches present the timeline's event-time sport-ball
  -- counter with the frozen held facts: the source gender/level
  -- templates and the remaining-balls template, all localized.
  local sportBalls = nil
  local contestGenderText = nil
  local contestLevelText = nil
  local contestRemainingText = nil
  local contestHeld = nil
  local contestSprites = nil
  if self._kind == "bug-contest" then
    sportBalls = self._timeline:sportBalls()
    -- The net/sport-ball sprite anchors and cell offsets are staged
    -- manifest facts; publish detached copies for the overlay painter.
    local menus = self._manifest.menus
    local layouts = type(menus) == "table" and menus.layouts or nil
    local bugContestLayout = type(layouts) == "table" and layouts.bugContest or nil
    local stagedSprites = type(bugContestLayout) == "table" and bugContestLayout.sprites or nil
    if type(stagedSprites) == "table" then
      contestSprites = {}
      for _, role in ipairs({ "sportBall", "bugNet" }) do
        local sprite = stagedSprites[role]
        local offset = type(sprite) == "table" and sprite.offset or nil
        if
          type(sprite) == "table"
          and type(sprite.x) == "number"
          and type(sprite.y) == "number"
          and type(offset) == "table"
          and type(offset.x) == "number"
          and type(offset.y) == "number"
        then
          contestSprites[role] = { x = sprite.x, y = sprite.y, offsetX = offset.x, offsetY = offset.y }
        end
      end
      if next(contestSprites) == nil then
        contestSprites = nil
      end
    end
    if type(self._contestHeld) == "table" then
      local held = self._contestHeld --[[@as table<string, unknown>]]
      contestHeld = copyValue(held)
      if held.gender == "male" then
        contestGenderText = stagedBattleText(self._manifest, "label/bug-contest-gender-male", {})
      elseif held.gender == "female" then
        contestGenderText = stagedBattleText(self._manifest, "label/bug-contest-gender-female", {})
      end
      contestLevelText = stagedBattleText(self._manifest, "template/bug-contest-level", { tostring(held.level) })
    end
    if sportBalls ~= nil then
      contestRemainingText =
        stagedBattleText(self._manifest, "template/bug-contest-remaining-balls", { tostring(sportBalls) })
    end
  end
  local safariBalls = nil
  local safariLabelText = nil
  local safariRemainingText = nil
  if self._kind == "safari" then
    -- Before the opening delivery resets the timeline there is no
    -- presented counter to resolve yet; the painters assert the
    -- texts whenever a battler actually draws.
    safariBalls = self._timeline:safariBalls()
    if safariBalls ~= nil then
      safariLabelText = stagedBattleText(self._manifest, "label/safari-balls", {})
      safariRemainingText =
        stagedBattleText(self._manifest, "status/safari-balls-remaining", { string.format("%2d", safariBalls) })
    end
  end
  -- The successful-catch fade runs the ball as a translucent OBJ with
  -- the source EVA/EVB pair: publish the ball's coefficients as the
  -- sprite blend so the shared compositor blends the translucent ball
  -- over the battlefield while HUD fragments stay normal. The override
  -- lives only while the translucent actor owns the register: a hidden
  -- or retired ball falls back to the ordinary scene blend.
  local spriteBlend = self._scene:blendCoefficients()
  local fadeBall = type(openingPresentation) == "table" and openingPresentation.ballThrow or nil
  if type(fadeBall) == "table" and fadeBall.visible == true and fadeBall.oamMode == "translucent" then
    local fadeA = fadeBall.fadeAlpha --[[@as integer?]]
    local fadeB = fadeBall.fadeBeta
    if type(fadeA) == "number" and fadeA >= 0 and fadeA <= 16 and type(fadeB) == "number" then
      spriteBlend = { blendCoefficientA = fadeA, blendCoefficientB = fadeB }
    end
  end
  -- The native capture fades the actual battle main to black before
  -- destroying its graphics and creating the Dex popup; the nickname
  -- question centers the specimen over the restored background once the
  -- restored fade releases. Fade the battlefield only while the
  -- registration card is still running or the nickname handoff owns the
  -- outcome prompt. The card-owned fade steps from the settled
  -- announcement through the restored scene; catches without a card hold
  -- black. A completed card kept for the handoff no longer drives the
  -- fade on its own.
  local sceneAnimation = self._scene:animationFrame()
  local registrationActive = self._registrationChild ~= nil and self._registrationComplete ~= true
  -- The centered specimen scene holds the BG/OBJ fade from the card
  -- handoff through the restored fade; the question, naming child, and
  -- sealed answer all paint after the fade releases to zero. Gating on
  -- the question alone would drop the fade during naming and let the old
  -- battle reappear. The fade runs during both the outgoing old-battle
  -- fade and the incoming specimen fade, while the scene replacement
  -- itself waits for the outgoing edge (see incoming below).
  local nicknameActive = self:_postCatchSpecimenActive()
  local nicknameIncoming = self:_postCatchIncomingActive()
  if registrationActive or nicknameActive then
    local copy = copyValue(sceneAnimation)
    if type(copy) ~= "table" then
      copy = {}
    end
    local main = copy.main
    if type(main) ~= "table" then
      main = {}
      copy.main = main
    end
    local compositor = main.compositor
    if type(compositor) ~= "table" then
      compositor = {}
      main.compositor = compositor
    end
    local fadeAmount = 16
    if self._cardFade ~= nil then
      fadeAmount = self._cardFade
    end
    compositor.battlefieldFade = { color = { r = 0, g = 0, b = 0 }, amount = fadeAmount }
    -- Native MAIN_BG/MAIN_OBJ fades cover the BG3 plane and the OBJ
    -- plane together: the battlefield fade above darkens BG3 while old
    -- battler pictures ride the same coefficient through their own
    -- palette fades. The message window and HUD sprites ride the same
    -- source coefficient through this capture-only channel, leaving the
    -- ordinary move-effect battlefieldFade contract untouched.
    compositor.captureFade = { color = { r = 0, g = 0, b = 0 }, amount = fadeAmount }
    sceneAnimation = copy
  end
  -- The incoming specimen scene retires the old battle records except the
  -- restored BG3: native BattleSystem_ReinitMainBgLayers reloads the same
  -- battle background (characters backgroundId+3, time-of-day palette,
  -- screen 2) over black, so the unbaked intro plane stays visible
  -- through the hold and restored fade. Terrain platforms, trainers,
  -- intro, HUD, and effects retire; the single centered specimen owns
  -- the main. Explicit conditionals (never `cond and nil or fallback`,
  -- which cannot suppress a non-nil fallback in Lua) so no retired actor
  -- leaks through. Ordinary and outgoing frames keep the active
  -- replacement BG3 so move-effect backgrounds stay visible; only the
  -- incoming specimen scene restores the canonical base (unbaked intro
  -- plane when staged, else the persistent base) so baked terrain
  -- platforms and active effect replacements never leak into it.
  local retiredBackground = nil
  if self._scene:hasBackground() then
    if nicknameIncoming then
      if self._scene:hasIntro() then
        retiredBackground = self._scene:introRaster()
      else
        retiredBackground = self._scene:baseBackgroundRaster()
      end
    else
      retiredBackground = self._scene:backgroundRaster()
    end
  end
  -- The retired opening keeps the renderer's visibility contract while
  -- hiding the old trainers and HUD gauges behind the specimen.
  local publishedOpening = openingPresentation
  if nicknameIncoming then
    publishedOpening = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      playerGaugeVisible = false,
      enemyGaugeVisible = false,
    }
  end
  local retiredIntro = nil
  if not nicknameIncoming then
    retiredIntro = self._fadedIntroImage or (type(introLayer) == "table" and introLayer.drawable or nil)
  end
  local retiredPlayerTrainer = nil
  if not nicknameIncoming and type(latest) == "table" then
    retiredPlayerTrainer = latest.playerTrainer
  end
  local retiredFoeTrainers = nil
  if not nicknameIncoming and type(latest) == "table" then
    retiredFoeTrainers = latest.foeTrainers
  end
  local retiredLevelStats = nil
  if not nicknameIncoming then
    retiredLevelStats = levelUpStats
  end
  -- The incoming specimen scene owns its prompt: the retired battle
  -- narration never leaks through the centered portrait. The notice
  -- still wins, but the old timeline message drops once the replacement
  -- paints (completionPrompt is nil while the restored fade runs). The
  -- parked box-transfer line is the exception: it prints through the
  -- outcome prompt window while the parked answer waits for it.
  local transferWaiting = self._completion ~= nil
    and self._completion.kind == "capture_nickname"
    and self._completion.stage == "transfer"
  local publishedMessage = nil
  if type(self._notice) == "string" and self._notice ~= "" then
    publishedMessage = self._notice
  elseif nicknameIncoming and transferWaiting ~= true then
    publishedMessage = completionPrompt
  else
    publishedMessage = completionPrompt or message
  end
  local view = {}
  local static = nil
  if borrowStatic == true then
    view = self._viewOut
    static = staticViewParts(self)
    self._viewRevision = self._viewRevision + 1
  end
  view.battleKind = self._kind
  view.menuMode = self:_menuMode()
  view.menuLayoutVariant = self:_menuLayoutVariant()
  view.menuDynamicFields = static ~= nil and static.menuDynamicFields or self:_menuDynamicFields()
  view.mode = self._mode
  view.menuRevealEdge = type(menuWindows) == "table" and menuWindows.edge or nil
  view.menuWindows = menuWindows
  view.menuInputEnabled = self._menuGateTicks == 0
  view.tutorialFinger = self:_tutorialFinger()
  view.selection = self._selection
  view.cursorVisible = self._keyboardFocus and self._mode ~= "child"
  view.cursorTick = self._cursorTick
  view.bagCursorTick = self._bagCursorTick
  view.bagCursorFrames = self:_bagCursorFrames()
  view.wrapperCursorTick = self._wrapperCursorTick
  view.wrapperCursorFrames = self:_bagCursorFrames()
  view.armed = armed ~= nil and { scope = armed.scope, id = armed.id, group = self:_pressGroup(armed) } or nil
  if buttonFeedback ~= nil then
    buttonFeedback.group = self:_pressGroup(buttonFeedback)
  end
  view.buttonFeedback = buttonFeedback
  view.touchFeedback = self._armed ~= nil and self._armed.id == "dialogue" and self._armed.pointerId ~= nil or false
  view.requestId = self._request ~= nil and self._request.requestId or 0
  view.message = publishedMessage
  view.messageScrollY = self._messageScrollY
  view.messageTextScrollY = publishedMessage == self._timeline:message() and self._timeline:messageScroll() or 0
  view.menuPulse = self._menuPulseBlend
  view.battlers = battlers
  -- Native ReinitMainBgLayers resets the BG scroll with the restored
  -- background; the specimen scene therefore publishes a neutral
  -- origin while the outgoing battle keeps its live scroll.
  view.bgScroll = nicknameIncoming and { x = 0, y = 0 } or self._scene:scroll()
  -- The effect plane (BG2) scrolls independently of the battlefield
  -- (BG3); the renderer offsets the bound effect copy by this scroll.
  view.effectScroll = nicknameIncoming and { x = 0, y = 0 } or self._scene:effectScroll()
  -- The nickname specimen scene replaces the battle main over the
  -- restored BG3: terrain, trainer, HUD, and effects retire with the
  -- old battle, while the unbaked intro raster stays as the
  -- reinitialized battle background. The replacement waits for the
  -- outgoing old-battle fade; the fade itself runs during both phases
  -- so the old battle fades out before the specimen fades in.
  view.backgroundRaster = retiredBackground
  view.nicknameScene = nicknameIncoming == true
  -- The specimen scene carries no live battle primitives: the old
  -- effect, particle, terrain, and opening actors retire with the
  -- battle main instead of lingering under the centered portrait.
  view.effectInstances = nicknameIncoming and {} or self._scene:effectViews()
  -- The compositor paints the published pre-advance draw frames the
  -- native draw phase captured, never the already-advanced live
  -- simulation.
  view.moveParticleSystems = nicknameIncoming and {} or self._scene:drawParticleSystems()
  view.encounterParticleSystems = nicknameIncoming and {} or self._encounterParticles:drawSystems()
  view.ballParticleSystems = nicknameIncoming and {} or self._ballParticles:drawSystems()
  -- Detached compositor state behind the typed composition frame:
  -- engine planes, blend/window/brightness writes, mosaic and the
  -- source scanline buffer. Task-owned sprite blend weights ride
  -- alongside for the compositor mapping.
  view.sceneAnimation = sceneAnimation
  view.spriteBlend = spriteBlend
  view.slotGeometry = self._manifest.battlefield.slots
  view.safariBalls = safariBalls
  view.safariLabelText = safariLabelText
  view.safariRemainingText = safariRemainingText
  view.sportBalls = sportBalls
  view.contestHeld = contestHeld
  view.contestGenderText = contestGenderText
  view.contestLevelText = contestLevelText
  view.contestRemainingText = contestRemainingText
  view.contestSprites = contestSprites
  -- Retained paint views borrow the immutable manifest sections through
  -- one per-screen record; external views keep detached gauge copies.
  if static ~= nil then
    view.hudSections = static.hudSections
    view.gaugeFamilies = static.gaugeFamilies
  else
    view.hudSections = hudSectionsOf(self)
    view.gaugeFamilies = {
      player = copyValue(self._manifest.hud.partyGauges[2]),
      enemy = copyValue(self._manifest.hud.partyGauges[1]),
    }
  end
  view.openingPresentation = publishedOpening
  -- While the encounter fade runs, draws sample the faded intro upload
  -- instead of the static lease; the upload names the same published
  -- frame as this snapshot, and release falls back to the lease.
  view.introScene = retiredIntro
  view.terrainSprites = nicknameIncoming and {} or terrainSpritesView
  view.playerTrainer = retiredPlayerTrainer
  view.foeTrainers = retiredFoeTrainers
  -- The specimen scene owns its own prompt: the retired battle
  -- narration and level-up window never leak through the centered
  -- portrait during the outgoing/restored fade.
  view.levelUpStats = retiredLevelStats
  view.menuLayers = static ~= nil and static.menuLayers or menuLayersOf(self)
  view.twoOption =
    copyValue(self:_shiftTwoOption() or self:_useNextTwoOption() or self:_confirmTwoOption() or questionTwoOption)
  view.hudPatchSpans = self._manifest.hud.patchSpans
  view.cursor = self._manifest.hud.cursor
  view.menuText = static ~= nil and static.menuText or self:_menuText()
  view.textPalettes = static ~= nil and static.textPalettes or textPalettesOf(self)
  view.gaugePatchTiles = gaugePatchTiles
  if static ~= nil then
    view.commands, view.moves = retainedMenuFacts(self)
  else
    view.commands = self:_commands()
    view.moves = self:_moves()
  end
  view.ownBalls = ownBalls
  view.foeBalls = foeBalls
  view.actor = acting
  view.commandIcon = self._mode == "command" and commandIcon or nil
  view.targetCandidates = targets
  view.targetGroup = copyValue(self._targetGroup)
  local targetMenu = targets ~= nil and self._targetMenu or nil
  view.targetHits = targetMenu ~= nil and copyValue(targetMenu.hits) or nil
  view.targetLinks = targetMenu ~= nil and copyValue(targetMenu.links) or nil
  view.stagedChoices = staged
  view.childIntent = self._child ~= nil and copyValue(self._child) or nil
  view.childView = childView
  view.completionQuestion = completionQuestion
  view.namingScreen = self:_namingSnapshot()
  self._buildingRetained = false
  return view
end

-- Records the paint-relevant menu and focus state behind one view into
-- a reused record: a mode or focus update that lands without a fixed tick
-- still retires the retained view instead of painting the stale menu.
---@param self BattleScreenState
---@param record table<string, unknown> screen-owned paint record
---@param measurementSignature string? display signature behind the plan
local function recordPaint(self, record, measurementSignature)
  local armed = self._armed
  record.valid = true
  record.measurement = measurementSignature
  record.mode = self._mode
  record.menuGate = self._menuGateTicks
  record.focus = self._keyboardFocus
  record.selection = self._selection
  record.armedScope = type(armed) == "table" and armed.scope or nil
  record.armedId = type(armed) == "table" and armed.id or nil
end

---@param self BattleScreenState
---@param record table<string, unknown> screen-owned paint record
---@param measurementSignature string? display signature behind this draw
---@return boolean true when the record names the current paint state
local function paintMatches(self, record, measurementSignature)
  local armed = self._armed
  return record.valid == true
    and record.measurement == measurementSignature
    and record.mode == self._mode
    and record.menuGate == self._menuGateTicks
    and record.focus == self._keyboardFocus
    and record.selection == self._selection
    and record.armedScope == (type(armed) == "table" and armed.scope or nil)
    and record.armedId == (type(armed) == "table" and armed.id or nil)
end

-- Resolves the layout plan for one paint view and records what it
-- resolved, so the retained view under an unchanged paint state never
-- resolves twice.
---@param measurement table<string, unknown> current display facts
---@param view table<string, unknown> paint view under resolution
function BattleScreenState:_resolvePlan(measurement, view)
  self._session:resolve(measurement, view)
  self._resolvedView = view
  self._resolvedRevision = view == self._viewOut and self._viewRevision or nil
  recordPaint(self, self._resolvedPaint, measurement.signature --[[@as string?]])
end

-- Resolves the retained paint view unless that exact build already
-- resolved under the same paint state: the retained view table is reused
-- across builds, so its build revision names the content it carries.
---@param measurement table<string, unknown> current display facts
function BattleScreenState:_resolveCurrentPlan(measurement)
  local view = self:_publishedView()
  if
    view == self._resolvedView
    and (view ~= self._viewOut or self._resolvedRevision == self._viewRevision)
    and paintMatches(self, self._resolvedPaint, measurement.signature --[[@as string?]])
  then
    return
  end
  self:_resolvePlan(measurement, view)
end

-- Marks the retained paint view stale: the next resolver, input, or
-- draw rebuilds it once from current state instead of reusing it.
function BattleScreenState:_invalidatePublishedView()
  self._publishedDrawSnapshot = nil
  self._publishedPaint.valid = false
  self._snapshotDirty = true
end

-- Answers the current internal paint view, rebuilding it once per
-- mutation: every build starts from a fresh detached opening, so
-- trainer slide offsets never accumulate on the retained table.
---@return table<string, unknown> current internal paint view
function BattleScreenState:_publishedView()
  local snapshot = self._publishedDrawSnapshot
  if snapshot ~= nil and not self._snapshotDirty then
    return snapshot
  end
  snapshot = self:_snapshot(true)
  self._publishedDrawSnapshot = snapshot
  self._snapshotDirty = false
  recordPaint(self, self._publishedPaint, self._signature)
  return snapshot
end

-- Answers the paint view for this draw: a clean retained view draws
-- as-is, while a resize that landed after the last fixed tick or
-- input rebuilds and re-resolves synchronously instead of painting
-- stale. Never draws stale state.
---@return table<string, unknown> paint view for this draw
function BattleScreenState:_paintSnapshot()
  if self._snapshotDirty or self._publishedDrawSnapshot == nil then
    return self:_publishedView()
  end
  local measuredOk, measurement = pcall(self._measureDisplay)
  if not measuredOk or type(measurement) ~= "table" or measurement.signature == nil then
    return self:_publishedView()
  end
  if
    paintMatches(self, self._publishedPaint, measurement.signature --[[@as string?]])
  then
    return self:_publishedView()
  end
  local snapshot = self:_snapshot(true)
  if self._session ~= nil then
    pcall(self._resolvePlan, self, measurement, snapshot)
  end
  self._publishedDrawSnapshot = snapshot
  self._snapshotDirty = false
  recordPaint(self, self._publishedPaint, measurement.signature --[[@as string?]])
  return snapshot
end

---@return table<string, unknown>? options entry for the acting request position, nil without an open request
function BattleScreenState:_actorOptions()
  if self._request == nil or self._options == nil then
    return nil
  end
  local actors = self._request.actors --[[@as table<integer, table<string, unknown>>?]]
  if type(actors) ~= "table" then
    return nil
  end
  local addressed = actors[self._actorIndex]
  if type(addressed) ~= "table" then
    return nil
  end
  local entries = self._options.actors --[[@as table<integer, table<string, unknown>>?]]
  if type(entries) ~= "table" then
    return nil
  end
  for _, entry in ipairs(entries) do
    if
      type(entry) == "table"
      and entry.combatant == addressed.combatant
      and entry.activation == addressed.activation
    then
      return entry --[[@as table<string, unknown>]]
    end
  end
  return nil
end

---@return string staged menu mode behind the launch kind
function BattleScreenState:_menuMode()
  local mode = KIND_MENU_MODE[self._kind]
  if type(mode) == "string" then
    return mode
  end
  return "standard"
end

---@return string[] command identities offered by the launch kind in slot order
function BattleScreenState:_surfaceIds()
  -- The catching tutorial reaches only its scripted fight-then-bag
  -- sequence behind the scripted kind with the tutorial marker.
  if self._kind == "scripted" and self._tutorial == true then
    return KIND_COMMANDS.tutorial
  end
  local ids = KIND_COMMANDS[self._kind]
  if type(ids) == "table" then
    return ids
  end
  return ORDINARY_COMMANDS
end

---@return string first command identity behind the launch kind surface
function BattleScreenState:_defaultCommandSelection()
  local ids = self:_surfaceIds()
  local first = ids[1]
  if type(first) == "string" then
    return first
  end
  return "fight"
end

---@return table<string, string> staged label keys by ordinary slot key for the launch kind
function BattleScreenState:_menuLabels()
  local manifest = self._manifest --[[@as table<string, unknown>]]
  local menus = type(manifest) == "table" and manifest.menus --[[@as table<string, unknown>?]]
  local modeRules = type(menus) == "table" and menus.modeRules --[[@as table<string, unknown>?]]
  local rule = type(modeRules) == "table" and modeRules[self:_menuMode()] --[[@as table<string, unknown>?]]
  local labels = type(rule) == "table" and rule.labels --[[@as table<string, string>?]]
  if type(labels) ~= "table" then
    return {}
  end
  return labels --[[@as table<string, string>]]
end

---@return string[] staged dynamic field names behind the launch kind menu mode
function BattleScreenState:_menuDynamicFields()
  local manifest = self._manifest --[[@as table<string, unknown>]]
  local menus = type(manifest) == "table" and manifest.menus --[[@as table<string, unknown>?]]
  local modeRules = type(menus) == "table" and menus.modeRules --[[@as table<string, unknown>?]]
  local rule = type(modeRules) == "table" and modeRules[self:_menuMode()] --[[@as table<string, unknown>?]]
  local dynamicFields = type(rule) == "table" and rule.dynamicFields --[[@as string[]?]]
  if type(dynamicFields) ~= "table" then
    return {}
  end
  return copyValue(dynamicFields) --[[@as string[] ]]
end

---@return string menu layout variant behind the launch kind
function BattleScreenState:_menuLayoutVariant()
  if self._kind == "frontier" then
    return "frontier"
  end
  if self._kind == "bug-contest" then
    return "bug-contest"
  end
  return "standard"
end

-- The gender marker msg 962/963 append to a target nickname: the glyphs
-- after its nickname substitution and the {COLOR n} they print in.
---@param tokens table<integer, table<string, unknown>> staged marker template tokens
---@return { text: string, color: integer }? marker glyphs and color, nil for the bare nickname
local function targetGenderMarker(tokens)
  local glyphs = {}
  local color = nil
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      assert(color ~= nil, "target gender markers print in their own color")
      glyphs[#glyphs + 1] = assert(token.text, "marker glyphs carry decoded text")
    elseif token.kind == "style" and token.name == "COLOR" then
      if #glyphs == 0 then
        color = assert((token.args --[[@as integer[] ]])[1], "COLOR names its color")
      end
    else
      assert(token.kind == "substitution", "target name templates hold the nickname, color, and marker")
    end
  end
  if #glyphs == 0 then
    return nil
  end
  return { text = table.concat(glyphs), color = color }
end

---@return table<string, unknown> source fight- and target-menu labels: the PP marker, both cancel controls, and the target gender markers
function BattleScreenState:_menuText()
  local entries = self._manifest.messages.entries --[[@as table<string, table<string, unknown>>]]
  local function tokens(key)
    local record = assert(entries[key], "the battle menu stages its source label " .. key)
    return record.tokens --[[@as table<integer, table<string, unknown>>]]
  end
  return {
    pp = menuLabelText(tokens("label/pp-max")),
    cancel = menuLabelText(tokens("label/move-cancel")),
    targetCancel = menuLabelText(tokens("label/target-cancel")),
    targetGender = {
      male = targetGenderMarker(tokens("label/target-gender-male")),
      female = targetGenderMarker(tokens("label/target-gender-female")),
    },
  }
end

---@return table<integer, table<string, unknown>> command facts with kernel refusal reasons
function BattleScreenState:_commands()
  local runEnabled = true
  local runReason = nil
  local entry = self:_actorOptions()
  if type(entry) == "table" and type(entry.choices) == "table" then
    for _, choice in ipairs(entry.choices) do
      if type(choice) == "table" and choice.role == "run" then
        runEnabled = choice.enabled == true
        if type(choice.reason) == "string" and choice.reason ~= "" then
          runReason = choice.reason
        end
      end
    end
  end
  local labels = self:_menuLabels()
  local menus = self._manifest.menus --[[@as table<string, unknown>]]
  local runLabels = assert(menus.runLabelSelector, "the staged menu catalog selects the run label") --[[@as table<string, string>]]
  local entries = self._manifest.messages.entries --[[@as table<string, table<string, unknown>>]]
  local commands = {} ---@type table<integer, table<string, unknown>>
  for index, id in ipairs(self:_surfaceIds()) do
    local fact = { id = id, enabled = true } ---@type table<string, unknown>
    local runCancels = id == "run" and self:_runCancels()
    if id == "run" and not runCancels then
      fact.enabled = runEnabled
      if runReason ~= nil then
        fact.reason = runReason
      end
    end
    -- Every control carries the source label its text object prints.
    local slotKey = SURFACE_LABEL_KEYS[index]
    local labelKey = labels[slotKey]
    if slotKey == "run" then
      labelKey = runCancels and runLabels.cancel or runLabels.ordinary
    end
    local record = assert(entries[labelKey], "the command menu stages its source label " .. tostring(labelKey))
    fact.label = menuLabelText(record.tokens --[[@as table<integer, table<string, unknown>>]])
    commands[#commands + 1] = fact
  end
  return commands
end

---@param id string command identity under membership check
---@return boolean true when the identity belongs to the current kind surface
function BattleScreenState:_isOfferedCommand(id)
  for _, offered in ipairs(self:_surfaceIds()) do
    if offered == id then
      return true
    end
  end
  return false
end

---@param actor table<string, unknown> option actor carrying the move fragments
---@return table<integer|string, table<string, unknown>> move choices keyed by slot
local function moveChoices(actor)
  local found = {} ---@type table<integer|string, table<string, unknown>>
  if type(actor.choices) == "table" then
    for _, choice in ipairs(actor.choices) do
      if type(choice) == "table" and choice.role == "move" and type(choice.id) == "string" then
        local slot = choice.id:match("^move:(%d+)$")
        if slot ~= nil then
          found[tonumber(slot)] = choice
        elseif choice.id == "move:struggle" then
          found.struggle = choice
        end
      end
    end
  end
  return found
end

---@return table<integer, table<string, unknown>> four native move slots plus the kernel struggle entry when present
function BattleScreenState:_moves()
  local slots = {}
  local struggle = nil
  local entry = self:_actorOptions()
  if type(entry) == "table" then
    local found = moveChoices(entry)
    for slot = 0, 3 do
      if found[slot] ~= nil and slots[slot + 1] == nil then
        local choice = found[slot] --[[@as table<string, unknown>]]
        local display = choice.display --[[@as table<string, unknown>]]
        local record = {
          slot = slot,
          name = display.name,
          pp = display.pp,
          maxPp = display.maxPp,
          moveType = display.type,
          enabled = choice.enabled == true,
        } --[[@as table<string, unknown>]]
        if type(choice.reason) == "string" and choice.reason ~= "" then
          record.reason = choice.reason
        end
        slots[slot + 1] = record
      end
    end
    if found.struggle ~= nil and struggle == nil then
      local choice = found.struggle --[[@as table<string, unknown>]]
      local display = choice.display --[[@as table<string, unknown>]]
      struggle = {
        slot = 4,
        name = display.name,
        pp = 0,
        maxPp = 0,
        enabled = choice.enabled == true,
      } --[[@as table<string, unknown>]]
      if type(choice.reason) == "string" and choice.reason ~= "" then
        struggle.reason = choice.reason
      end
    end
  end
  for slot = 0, 3 do
    if slots[slot + 1] == nil then
      slots[slot + 1] = { slot = slot, enabled = false, reason = "empty" }
    end
  end
  if struggle ~= nil then
    slots[#slots + 1] = struggle
  end
  return slots
end

---@return table<string, unknown> detached public view for the current frame
function BattleScreenState:view()
  local snapshot = self:_snapshot()
  -- Displayed battlers stay player-first with only their visible
  -- facts: identities never leave this boundary, so unrevealed enemy
  -- reserves cannot leak through the detached copy.
  local battlers = {}
  for _, battler in ipairs(snapshot.battlers) do
    battlers[#battlers + 1] = {
      side = battler.side,
      hp = battler.hp,
      maxHp = battler.maxHp,
      visible = battler.visible,
    }
  end
  return {
    message = snapshot.message,
    battleKind = snapshot.battleKind,
    safariBalls = snapshot.safariBalls,
    sportBalls = snapshot.sportBalls,
    contestHeld = copyValue(snapshot.contestHeld),
    contestSprites = copyValue(snapshot.contestSprites),
    menuMode = snapshot.menuMode,
    menuLayoutVariant = snapshot.menuLayoutVariant,
    menuDynamicFields = copyValue(snapshot.menuDynamicFields),
    menuRevealEdge = snapshot.menuRevealEdge,
    menuWindows = copyValue(snapshot.menuWindows),
    menuInputEnabled = snapshot.menuInputEnabled,
    tutorialFinger = copyValue(snapshot.tutorialFinger),
    effectInstances = copyValue(snapshot.effectInstances),
    messageId = self._timeline:messageId(),
    selection = self._selection,
    commands = copyValue(snapshot.commands),
    moves = copyValue(snapshot.moves),
    commandIcon = copyValue(snapshot.commandIcon),
    targetGroup = copyValue(snapshot.targetGroup),
    targetHits = copyValue(snapshot.targetHits),
    targetLinks = copyValue(snapshot.targetLinks),
    cursorVisible = snapshot.cursorVisible,
    cursorTick = snapshot.cursorTick,
    battlers = battlers,
    openingPresentation = copyValue(snapshot.openingPresentation),
    introScene = snapshot.introScene,
    terrainSprites = snapshot.terrainSprites,
    encounterParticleSystems = self._encounterParticles:drawSystems(),
    ballParticleSystems = self._ballParticles:drawSystems(),
    moveParticleSystems = self._scene:drawParticleSystems(),
    playerTrainer = copyValue((self._pendingFinal or self._latestView or {}).playerTrainer),
    foeTrainers = copyValue((self._pendingFinal or self._latestView or {}).foeTrainers),
    actor = copyValue(snapshot.actor),
    targets = copyValue(snapshot.targetCandidates),
    staged = copyValue(snapshot.stagedChoices),
    childIntent = snapshot.childIntent,
    childView = snapshot.childView,
  }
end

---@return boolean interactive true once preparation and the opening finish their cues
function BattleScreenState:_ready()
  if self._disposed or self._mode == "failed" or self._mode == "disposed" then
    return false
  end
  if #self._deferredPackets > 0 then
    return false
  end
  if self._assets:state() ~= "ready" then
    return false
  end
  if self._child ~= nil then
    return false
  end
  -- An open Yes/No prompt holds the ready barrier like an open child:
  -- the wild replacement offer waits for its answer with no child yet
  -- (Yes opens party, No seals flight), so a settled timeline alone
  -- must not report ready.
  if self._mode == "use-next" then
    return false
  end
  -- A retained terminal registration holds the ready barrier from packet
  -- acceptance through card completion: pending or active cards block,
  -- while a completed card keeps its static exit and releases the hold.
  if self._pendingRegistration ~= nil then
    return false
  end
  if self._registrationChild ~= nil and self._registrationComplete ~= true then
    return false
  end
  return self._timeline:settled()
end

---@return string current lifecycle mode, "disposed" once a healthy screen disposed
function BattleScreenState:mode()
  return self._mode
end

---@return table<string, unknown> detached lifecycle status with the published plan
function BattleScreenState:status()
  local plan = nil
  if self._session ~= nil then
    local ok, published = pcall(self._session.plan, self._session)
    if ok then
      plan = published
    end
  end
  -- Postbattle choices open after the terminal narration and its waits settle.
  local completion = nil
  if self._completion ~= nil and self._completionResult == nil and self._outcomeDone then
    local open = self._completion --[[@as table<string, unknown>]]
    completion = {
      completionId = open.completionId,
      kind = open.kind,
      stage = open.stage,
    }
    if open.kind == "evolution" and self._evolution ~= nil then
      completion.stage = self._evolution:learnPending() and "learn" or "sequence"
    end
    if open.stage == "naming" and self._completionChild ~= nil then
      local namingText = self._completionChild.namingText
      if type(namingText) == "function" then
        local ok, staged = pcall(namingText, self._completionChild)
        if ok and type(staged) == "string" then
          completion.text = staged
        end
      end
    end
  end
  return {
    mode = self._mode,
    ready = self:_ready(),
    request = copyValue(self._request),
    selection = self._selection,
    presentation = plan,
    error = self._error,
    completion = completion,
  }
end

-- Opens one bound postbattle completion: capture-nickname or evolution.
-- Idempotent for the same current identity; a different, foreign,
-- consumed, or concurrent decision is refused without touching the open
-- one. The lane stays exclusive: one completion at a time.
---@param intent table<string, unknown> bound completion intent under opening
---@return boolean opened true while this screen owns the decision
function BattleScreenState:openCompletion(intent)
  if self._disposed or self._mode == "failed" then
    return false
  end
  if type(intent) ~= "table" then
    return false
  end
  if intent.launchId ~= self._launchId then
    return false
  end
  if type(intent.completionId) ~= "string" or intent.completionId == "" then
    return false
  end
  if intent.kind ~= "capture_nickname" and intent.kind ~= "evolution" then
    return false
  end
  if type(intent.subject) ~= "table" then
    return false
  end
  if intent.kind == "evolution" then
    -- The evolution lane carries its committed party slot and the full
    -- frozen trigger context beside the subject; anything less refuses
    -- instead of planning behind invented facts.
    if type(intent.partySlot) ~= "number" or type(intent.context) ~= "table" then
      return false
    end
  elseif intent.placement ~= nil then
    local placement = intent.placement --[[@as table<string, unknown>?]]
    if type(placement) ~= "table" or (placement.destination ~= "party" and placement.destination ~= "box") then
      return false
    end
    if placement.destination == "box" then
      if
        type(placement.pcHasSpace) ~= "boolean"
        or type(placement.boxName) ~= "string"
        or type(placement.previousBoxName) ~= "string"
        or type(intent.metBill) ~= "boolean"
      then
        return false
      end
    end
  end
  if self._consumedCompletions[intent.completionId] then
    return false
  end
  if self._completion ~= nil then
    return self._completion.completionId == intent.completionId
  end
  -- The completion lane never runs beside a battle-action child.
  if self._child ~= nil or self._subflows:status().active then
    return false
  end
  if intent.kind == "evolution" then
    self._completion = {
      launchId = self._launchId,
      completionId = intent.completionId,
      kind = "evolution",
      subject = copyValue(intent.subject),
      partySlot = intent.partySlot,
      context = copyValue(intent.context),
      stage = "sequence",
    }
  else
    self._completion = {
      launchId = self._launchId,
      completionId = intent.completionId,
      kind = "capture_nickname",
      subject = copyValue(intent.subject),
      placement = type(intent.placement) == "table" and copyValue(intent.placement) or nil,
      metBill = intent.metBill,
      stage = "question",
      answer = 1,
    }
  end
  self._completionChild = nil
  self._evolution = nil
  self._completionResult = nil
  if self._completion ~= nil and self._completion.kind == "capture_nickname" then
    -- Pre-warm the shared naming chrome while the Yes/No question is
    -- shown: the mon icon demand stages asynchronously, so starting it
    -- at open gives it the handoff fade plus the question dwell to
    -- resolve before the player answers Yes. Pending is ignored here;
    -- the answer-time path below owns the ready gate.
    local prewarmSubject = self:_completionNamingSubject()
    if prewarmSubject ~= nil and self._namingProvider ~= nil then
      local prewarm = self._namingProvider.prepare --[[@as fun(subject: table<string, unknown>): boolean, string?]]
      if type(prewarm) == "function" then
        pcall(prewarm, prewarmSubject)
      end
    end
    self._selection = "yes"
    -- The completed registration card retires before the nickname
    -- question draws: its opaque 256x192 compact cover would otherwise
    -- paint over the parent's Yes/No controls while input falls
    -- through to the completion. The battlefield stays black through
    -- the nickname fade; the centered specimen handoff stays a
    -- follow-up. Repeat catches enter with no card, so start their
    -- outgoing fade from lit here; first catches already banked black
    -- through the card announcement.
    self:_disposeRegistrationChild()
    if self._cardFade == nil then
      self._cardFade = 0
      self._restoredFadeArmed = false
      self._cardFadeSub = 0
      self._capturePokepic = nil
    end
  end
  self:_invalidatePublishedView()
  return true
end

-- Consumes the sealed completion answer exactly once. Late answers after
-- disposal or consumption read as nothing.
---@return table<string, unknown>? bound completion answer, nil while unanswered
function BattleScreenState:takeCompletion()
  if self._disposed then
    return nil
  end
  local result = self._completionResult
  if result == nil then
    return nil
  end
  self:_invalidatePublishedView()
  self._completionResult = nil
  if self._completionChild ~= nil then
    self._completionChild:dispose()
    self._completionChild = nil
  end
  if self._evolution ~= nil then
    self._evolution:dispose()
    self._evolution = nil
  end
  -- The retained registration card retires with the nickname answer:
  -- a Yes opens naming (which already disposed it) while a No ends
  -- the handoff here.
  self:_disposeRegistrationChild()
  if self._completion ~= nil then
    self._consumedCompletions[self._completion.completionId] = true
    self._completion = nil
  end
  return copyValue(result)
end

---@param result table<string, unknown> sealed completion answer under latching
function BattleScreenState:_sealCompletion(result)
  if self._completion == nil or self._completionResult ~= nil then
    return
  end
  self._completionResult = copyValue(result)
  self:_invalidatePublishedView()
end

---@param completion table<string, unknown> answered capture completion
---@return string? source PC-transfer text, nil when the catch stayed in the party
function BattleScreenState:_pcTransferText(completion)
  local placement = completion.placement --[[@as table<string, unknown>?]]
  if type(placement) ~= "table" or placement.destination ~= "box" then
    return nil
  end
  local subject = completion.subject --[[@as table<string, unknown>]]
  local nickname = subject.nickname
  if type(nickname) ~= "string" or nickname == "" then
    local catalog = assert(self._monCatalog, "PC transfer names uncensored species through the mon catalog")
    local species = assert(subject.species, "PC transfer subjects carry their species")
    local facts = catalog:species(species --[[@as string]])
    nickname = assert(facts.name, "PC transfer species carry their localized display name")
  end
  local metBill = completion.metBill
  assert(type(metBill) == "boolean", "PC transfer narration carries the save's Bill flag")
  local pcHasSpace = placement.pcHasSpace
  assert(type(pcHasSpace) == "boolean", "PC transfer narration carries the active-box space fact")
  local boxName = placement.boxName
  assert(type(boxName) == "string", "PC transfer placement carries its destination box name")
  local owner = metBill and "bill" or "someone"
  if pcHasSpace then
    return stagedBattleText(self._manifest, "battle/pc-transfer/has-space/" .. owner, { nickname, boxName })
  end
  local previousBoxName = placement.previousBoxName
  assert(type(previousBoxName) == "string", "PC transfer placement carries the full active box name")
  return stagedBattleText(self._manifest, "battle/pc-transfer/box-full/" .. owner, {
    nickname,
    previousBoxName,
    boxName,
  })
end

-- Whether the parked box-transfer line finished printing plus its
-- source hold: the line owns the narration from its first printed tick
-- until no message owns the line afterwards. Completion answers park
-- behind it so the battle cannot return while the line still prints.
---@param completion table<string, unknown> open capture completion under transfer
---@return boolean done true once the parked transfer line finished
function BattleScreenState:_transferMessageDone(completion)
  local id = assert(completion.transferMessageId, "transfer waits bind their announced message")
  if self._timeline:messageId() == id then
    completion.transferStarted = true
  end
  if completion.transferStarted ~= true then
    return false
  end
  if self._timeline:messageId() ~= id then
    return true
  end
  return self._timeline:messageActive() ~= true
end

-- Parks one answered completion behind its announced box-transfer line:
-- the line prints through the outcome prompt and the pending seal
-- applies once the line finishes, so the destination stays readable
-- instead of flashing by on the way out.
---@param completion table<string, unknown> open capture completion under parking
---@param pending table<string, unknown> bound completion answer held behind the line
---@param transferText string announced box-transfer narration under display
function BattleScreenState:_parkBehindTransfer(completion, pending, transferText)
  local id = self._timeline:announce(transferText, false, 30)
  self._mode = "outcome"
  completion.stage = "transfer"
  completion.transferMessageId = id
  completion.transferStarted = false
  completion.pendingSeal = pending
  self:_invalidatePublishedView()
end

---@param declined boolean true for an explicit No instead of a typed name
function BattleScreenState:_answerCompletionQuestion(declined)
  local completion = assert(self._completion, "answers bind the open completion")
  if declined then
    completion.namingPending = nil
    local transferText = self:_pcTransferText(completion)
    if transferText ~= nil then
      -- Retail holds the boxed-transfer line through its print plus
      -- 30-tick hold (battle_command.c FADE_UNNAMED_BOXED_MON) before
      -- releasing: sealing at once would return while the line still
      -- prints. Park the decline behind the line instead.
      self:_parkBehindTransfer(completion, {
        launchId = completion.launchId,
        completionId = completion.completionId,
        kind = "declined",
      }, transferText)
      return
    end
    self:_sealCompletion({
      launchId = completion.launchId,
      completionId = completion.completionId,
      kind = "declined",
    })
    return
  end
  -- Retail fades the battlefield to black after the Yes answer before
  -- the naming screen opens (WAIT_FOR_YESNO Yes -> palette/pokepic
  -- fade -> PREPARE_NAMING_SCREEN): opening at once skips that beat.
  -- Park behind the black fade and open once it reaches black. The
  -- restored hold stays armed so the centered specimen scene (not the
  -- retired live battle) owns the outgoing fade.
  if self._cardFade == nil then
    self._cardFade = 0
    self._restoredFadeArmed = true
    self._cardFadeSub = 0
  end
  completion.stage = "naming-fade"
  self:_invalidatePublishedView()
end

-- Resolves the native naming subject for the caught mon: a numeric
-- species passes through, a species key resolves through the borrowed mon
-- catalog, and anything else declines with the default name instead of
-- inventing a subject. The full caught record carries gender and icon
-- facts for the shared renderer (like MonNicknameTask); a bare numeric
-- test subject keeps its minimal controller identity when the record
-- cannot derive them.
---@return table<string, unknown>? native naming subject, nil while unresolvable
function BattleScreenState:_completionNamingSubject()
  local completion = assert(self._completion, "naming resolves the open completion")
  local subject = completion.subject --[[@as table<string, unknown>]]
  local form = type(subject.form) == "number" and subject.form or nil
  local speciesId = nil
  if type(subject.species) == "number" then
    speciesId = subject.species
  elseif type(subject.species) == "string" and self._monCatalog ~= nil then
    local catalog = assert(self._monCatalog, "naming resolves through the borrowed mon catalog")
    local speciesOf = catalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>?]]
    if type(speciesOf) == "function" then
      local ok, facts = pcall(speciesOf, catalog, subject.species --[[@as string]])
      if ok and type(facts) == "table" and type(facts.nativeId) == "number" then
        speciesId = facts.nativeId
      end
    end
  end
  if type(speciesId) ~= "number" then
    return nil
  end
  local naming = { kind = "pokemon", species = speciesId }
  if form ~= nil then
    naming.form = form
  end
  -- The shared renderer draws the mon icon and gender marker: resolve
  -- them from the committed record exactly like the field nickname task.
  -- A bare test subject without a record keeps its minimal identity.
  if self._monCatalog ~= nil and type(subject.species) == "string" then
    local catalog = assert(self._monCatalog, "naming resolves the icon through the borrowed mon catalog")
    local speciesOf = catalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>?]]
    if type(speciesOf) == "function" then
      local okSpecies, speciesFacts = pcall(speciesOf, catalog, subject.species --[[@as string]])
      if okSpecies and type(speciesFacts) == "table" then
        local okGender, gender = pcall(function()
          local Personality = require("libs.mons.src.gen4.Personality")
          return Personality.gender(speciesFacts.genderRatio, subject.personality)
        end)
        if okGender and (gender == "male" or gender == "female" or gender == "genderless") then
          naming.gender = gender
        end
        local iconOf = catalog.iconSelection --[[@as fun(self: table<string, unknown>, mon: table<string, unknown>): string?]]
        if type(iconOf) == "function" then
          local okIcon, iconKey = pcall(iconOf, catalog, subject --[[@as table<string, unknown>]])
          if okIcon and type(iconKey) == "string" and iconKey ~= "" then
            naming.iconKey = iconKey
          end
        end
      end
    end
  end
  if naming.gender == nil then
    naming.gender = "genderless"
  end
  return naming
end

-- Opens the native naming controller for the open completion with its
-- actual caught subject. An unresolvable subject declines with the
-- default name so the committed catch survives. The shared field naming
-- chrome prepares for the resolved subject (mon icon + gender marker) so
-- the battle draws the real naming screen instead of an invented prompt;
-- without a provider (headless tests) the controller still composes and
-- the text lane works, only the chrome stays absent.
function BattleScreenState:_openCompletionNaming()
  local completion = assert(self._completion, "naming opens for the open completion")
  local namingSubject = self:_completionNamingSubject()
  if namingSubject == nil then
    self:_answerCompletionQuestion(true)
    return
  end
  if self._namingProvider ~= nil then
    local prepare = self._namingProvider.prepare --[[@as fun(subject: table<string, unknown>): boolean, string?]]
    if type(prepare) == "function" then
      local ok, ready, failure = pcall(prepare, namingSubject)
      if not ok then
        self._mode = "failed"
        self._error = "capture naming chrome failed for launch " .. self._launchId .. ": " .. tostring(ready)
        return
      end
      if ready ~= true then
        if failure ~= nil then
          self._mode = "failed"
          self._error = "capture naming chrome failed for launch " .. self._launchId .. ": " .. tostring(failure)
          return
        end
        -- The mon icon demand is still staging: hold the question and
        -- retry on a later tick instead of failing the battle. The
        -- pre-warm at open usually covers this; a slow first load lands
        -- here until the provider reports ready.
        completion.namingPending = true
        self:_invalidatePublishedView()
        return
      end
    end
  end
  local terminal = self._terminalRequest or { requestId = 0, epoch = 0, controller = "player" }
  -- Retail has no naming-screen cancel: B deletes a glyph and only OK
  -- seals (empty or typed). The child is never cancellable.
  -- The generated font charmap and the battle voice travel when the host
  -- carries them; otherwise the child keeps its ASCII fallback and silence.
  local services = {}
  local charmap = nil
  if type(self._text) == "table" then
    local fontDef = self._text.fontDef --[[@as table<string, unknown>?]]
    if type(fontDef) == "table" and type(fontDef.charmap) == "table" then
      charmap = fontDef.charmap
    end
  end
  if charmap ~= nil then
    services.charmap = charmap
  end
  local audio = self._audio --[[@as table<string, unknown>?]]
  if type(audio) == "table" and type(audio.play) == "function" then
    local function playNamingEffect(sequence)
      local ok, _ = pcall(audio.play, sequence)
      local _ = ok
    end
    services.effect = playNamingEffect
  end
  local child, childErr = BattleChildApplications.open({
    kind = "naming",
    purpose = "nickname",
    launchId = self._launchId,
    requestId = terminal.requestId,
    epoch = terminal.epoch,
    controller = terminal.controller,
    cancellable = false,
    subject = namingSubject,
  }, services)
  if child == nil then
    self._mode = "failed"
    self._error = "capture naming failed for launch " .. self._launchId .. ": " .. tostring(childErr)
    return
  end
  -- The naming controller takes the full screen: retire the centered
  -- registration card now that its specimen handoff is done.
  self:_disposeRegistrationChild()
  self._completionChild = child
  completion.namingPending = nil
  completion.stage = "naming"
end

-- Returns the evolution scene presenter for the open completion,
-- creating it on first use. The presenter owns the scene's child,
-- printer, audio, pose, and palette lane; this screen owns only the
-- outcome gate and the completion identity it seals.
---@return EvolutionScenePresenter
function BattleScreenState:_evolutionLane()
  local completion = assert(self._completion, "evolution lanes bind the open completion")
  assert(completion.kind == "evolution", "evolution lanes belong to evolution completions")
  if self._evolution == nil then
    local terminal = self._terminalRequest or { requestId = 0, epoch = 0, controller = "player" }
    local function sceneText(key, substitutions, controls)
      return stagedBattleText(self._manifest, key, substitutions, controls)
    end
    -- Cries share the single voice slot with timeline cues; the scene owns
    -- the handle it waits on, so the slot is released here.
    local function playSceneCry(cue)
      self:_playCryCue(cue)
      local handle = self._waitingCueVoice
      self._waitingCueVoice = nil
      return handle
    end
    self._evolution = EvolutionScenePresenter.new({
      source = "battle",
      subject = copyValue(completion.subject) --[[@as table<string, unknown>]],
      context = copyValue(completion.context) --[[@as table<string, unknown>]],
      partySlot = completion.partySlot --[[@as integer]],
      sceneId = completion.completionId --[[@as string]],
      identity = {
        launchId = self._launchId,
        requestId = terminal.requestId,
        epoch = terminal.epoch,
        controller = terminal.controller,
      },
      monCatalog = self._monCatalog --[[@as table<string, unknown>]],
      splRandomState = self._splRandomState,
      summary = self._summary,
      speed = self._battleSpeed,
      voiced = not self._legacyAudio,
      manifest = self._manifest,
      text = sceneText,
      printer = self._timeline,
      poses = self._scene,
      audio = self._battleAudio,
      playCry = playSceneCry,
      assets = self._assets,
    })
  end
  return self._evolution
end

-- Fails the screen once with the evolution launch context.
---@param err unknown scene failure under report
function BattleScreenState:_failEvolution(err)
  self._mode = "failed"
  self._error = "postbattle evolution failed for launch " .. self._launchId .. ": " .. tostring(err)
end

-- Routes one mapped semantic input to the open evolution lane. The
-- scene owns confirm, cancel, and navigate ahead of the battle
-- handlers; anything it refuses falls through.
---@param event table<string, unknown> mapped semantic input under routing
---@return boolean consumed true while the evolution lane owned the input
function BattleScreenState:_consumeEvolutionCompletion(event)
  if event.type == "child_press" then
    -- A lower-screen press reaches the scene as its source touch point.
    event = { type = "pointer_down", pointerId = event.pointerId, x = event.x, y = event.y }
  end
  local lane = self:_evolutionLane()
  local ok, consumed = pcall(lane.input, lane, event)
  if not ok then
    self:_failEvolution(consumed)
    return true
  end
  return consumed
end

-- Advances the open evolution lane once and translates its sealed typed
-- answer into the bound completion identity. The typed answer never enters
-- the action reply parser or the battle-action child poll.
---@param completion table<string, unknown> open evolution completion under advancing
function BattleScreenState:_drainEvolutionCompletion(completion)
  if not self._outcomeDone then
    return
  end
  local lane = self:_evolutionLane()
  local ok, result = pcall(lane.advance, lane)
  if not ok then
    self:_failEvolution(result)
    return
  end
  if result == nil then
    return
  end
  if result.kind == "evolution_complete" then
    self:_sealCompletion({
      launchId = completion.launchId,
      completionId = completion.completionId,
      kind = "evolution_complete",
      staged = copyValue(result.staged),
    })
    return
  end
  if result.kind == "evolution_cancelled" then
    self:_sealCompletion({
      launchId = completion.launchId,
      completionId = completion.completionId,
      kind = "evolution_cancelled",
      reason = result.reason,
    })
  end
end

-- Routes one mapped semantic input to the open completion. The question
-- answers Yes on confirm, toggles on navigate, and declines on cancel;
-- the naming lane forwards its semantic edges to the native controller.
-- Every other input falls through to the battle handlers.
---@param event table<string, unknown> mapped semantic input under routing
---@return boolean consumed true while the completion owned the input
function BattleScreenState:_consumeCompletion(event)
  local completion = self._completion
  if completion == nil or self._completionResult ~= nil then
    return false
  end
  -- Postbattle choices run after the terminal narration and its waits settle.
  if not self._outcomeDone then
    return false
  end
  if completion.kind == "evolution" then
    return self:_consumeEvolutionCompletion(event)
  end
  if completion.stage == "transfer" then
    -- The boxed-transfer line owns the prompt until it finishes: swallow
    -- input so no edge leaks into the battle handlers behind it.
    return true
  end
  if completion.stage == "naming-fade" then
    -- The Yes fade owns the prompt until naming opens, except a cancel
    -- while the naming chrome is still staging, which declines like the
    -- pre-fade question path instead of stranding the banked Yes.
    if completion.namingPending == true and event.type == "cancel" then
      completion.namingPending = nil
      self:_answerCompletionQuestion(true)
    end
    return true
  end
  if completion.stage == "question" then
    -- The nickname question accepts nothing until the capture handoff
    -- settles: the incoming phase must be reached/armed and its fade
    -- complete. Initial and final zero are not interchangeable, so the
    -- settled phase (not raw coefficient positivity) owns readiness.
    if not self:_captureHandoffSettled() then
      return true
    end
    if completion.namingPending == true then
      -- The Yes is banked while the naming chrome stages: hold input
      -- until the retry opens naming, except cancel which abandons the
      -- pending open and declines like No.
      if event.type == "cancel" then
        completion.namingPending = nil
        self:_answerCompletionQuestion(true)
      end
      return true
    end
    if event.type == "navigate" then
      completion.answer = completion.answer == 1 and 2 or 1
      self._selection = completion.answer == 1 and "yes" or "no"
      return true
    end
    if event.type == "confirm" then
      self:_answerCompletionQuestion(completion.answer ~= 1)
      return true
    end
    if event.type == "cancel" then
      self:_answerCompletionQuestion(true)
      return true
    end
    return false
  end
  local child = self._completionChild
  if child == nil then
    return false
  end
  if
    event.type == "confirm"
    or event.type == "cancel"
    or event.type == "navigate"
    or event.type == "text"
    or event.type == "name_cell"
    or event.type == "name_control"
    or event.type == "pointer_cancel"
  then
    child:input({ event })
    return true
  end
  return false
end

-- Advances the open completion once: the native naming child steps its
-- presentation clock and its sealed native answer translates into the
-- bound completion identity. The typed answer never enters the action
-- reply parser.
function BattleScreenState:_drainCompletion()
  local completion = self._completion
  if completion == nil or self._completionResult ~= nil then
    return
  end
  if completion.kind == "evolution" then
    self:_drainEvolutionCompletion(completion)
    return
  end
  if completion.stage == "question" then
    return
  end
  if completion.stage == "naming-fade" then
    -- A Yes answered while the naming chrome is still staging retries
    -- here until the provider reports ready, then opens naming. The
    -- fade itself opens naming once it reaches black.
    if completion.namingPending == true then
      self:_openCompletionNaming()
      return
    end
    if (self._cardFade or 0) >= 16 then
      self:_openCompletionNaming()
    end
    return
  end
  if completion.stage == "transfer" then
    if self:_transferMessageDone(completion) then
      local seal = assert(completion.pendingSeal, "transfer waits seal their parked answer")
      completion.pendingSeal = nil
      self:_sealCompletion(seal)
    end
    return
  end
  if completion.stage ~= "naming" then
    return
  end
  local child = self._completionChild
  if child == nil then
    return
  end
  child:stepSourceTick(1)
  local result = child:takeResult()
  if result == nil then
    return
  end
  -- Retail has no naming-screen cancel: B deletes a glyph and only an
  -- OK submit (empty or typed) seals. An empty submit seals noInput
  -- (keep the default name) exactly like the source.
  if result.kind == "choice" and type(result.choice) == "table" and type(result.choice.text) == "string" then
    -- The source shows the PC transfer inside the naming screen via its
    -- battle message (battleMsgId + pcStorage); the shared renderer has
    -- no battle-message lane, so a named box catch announces the same
    -- transfer after the seal instead of leaving the destination unsaid.
    -- Party catches announce nothing on either path. Like the declined
    -- path, the named answer parks behind the line until it finishes
    -- instead of sealing (and returning) while it still prints.
    local placement = completion.placement --[[@as table<string, unknown>?]]
    if type(placement) == "table" and placement.destination == "box" then
      local subject = copyValue(completion.subject) --[[@as table<string, unknown>]]
      if result.choice.text ~= "" then
        subject.nickname = result.choice.text
      end
      local transferText = self:_pcTransferText({
        subject = subject,
        placement = placement,
        metBill = completion.metBill,
      } --[[@as table<string, unknown>]])
      if transferText ~= nil then
        if self._completionChild ~= nil then
          self._completionChild:dispose()
          self._completionChild = nil
        end
        self:_parkBehindTransfer(completion, {
          launchId = completion.launchId,
          completionId = completion.completionId,
          kind = "named",
          nickname = result.choice.text,
        }, transferText)
        return
      end
    end
    self:_sealCompletion({
      launchId = completion.launchId,
      completionId = completion.completionId,
      kind = "named",
      nickname = result.choice.text,
    })
  end
end

---@return boolean active true while the capture-nickname Yes/No question owns the outcome prompt
function BattleScreenState:_completionQuestionActive()
  local completion = self._completion
  return completion ~= nil
    and completion.kind == "capture_nickname"
    and completion.stage == "question"
    and self._completionResult == nil
    and self._outcomeDone == true
end

-- Whether the post-catch specimen scene owns the main picture: a
-- capture-nickname completion with a settled outcome, from the
-- announcement handoff through the Yes/No question, the naming child,
-- and the sealed answer until the host takes it. Unlike the question
-- predicate, the scene persists past question resolution so the old
-- battle cannot reappear under the announcement, the popup, or the
-- naming controls. Only wild and safari captures enter here; trainer
-- captures never produce a nickname completion. Native skips the
-- nickname completion for Pal Park/tutorial and already-caught
-- bug-contest mon (battle_command 6792-6808); first-caught contest
-- exits through its own path. Contest keeps its own path and never
-- enters here.
---@return boolean active true while the centered specimen replaces the battle main
function BattleScreenState:_postCatchSpecimenActive()
  if self._tutorial then
    return false
  end
  if self._kind == "pal-park" then
    return false
  end
  local completion = self._completion
  return completion ~= nil and completion.kind == "capture_nickname" and self._outcomeDone == true
end

-- Steps the capture palette coefficient toward its target with the native
-- timed-fade cadence (wait 1, step 2): each even coefficient holds for two
-- source ticks, matching PaletteData_BeginPaletteFade(..., wait=1, ...).
-- _cardFadeSub carries the wait step 0..1.
---@param target integer palette target coefficient (0 or 16)
---@param sourceTicks integer accepted source ticks to consume
function BattleScreenState:_stepCardFadeToward(target, sourceTicks)
  if self._cardFade == nil then
    return
  end
  for _ = 1, sourceTicks do
    if self._cardFade == target then
      self._cardFadeSub = 0
    elseif self._cardFadeSub < 1 then
      self._cardFadeSub = self._cardFadeSub + 1
    else
      self._cardFadeSub = 0
      if target > self._cardFade then
        self._cardFade = math.min(target, self._cardFade + 2)
      else
        self._cardFade = math.max(target, self._cardFade - 2)
      end
    end
  end
end

-- Steps the repeat-specimen Pokepic coefficient toward its target with the
-- native Pokepic cadence (delay 0, one coefficient per source tick),
-- matching Pokepic_StartPaletteFadeAll. The BG/OBJ fade above holds each
-- even coefficient for two ticks; the Pokepic covers every coefficient so
-- both planes share the same 16-tick duration with independent recurrences.
---@param target integer Pokepic target coefficient (0 or 16)
---@param sourceTicks integer accepted source ticks to consume
function BattleScreenState:_stepPokepicFadeToward(target, sourceTicks)
  if self._capturePokepic == nil then
    return
  end
  for _ = 1, sourceTicks do
    if self._capturePokepic == target then
      break
    elseif target > self._capturePokepic then
      self._capturePokepic = math.min(target, self._capturePokepic + 1)
    else
      self._capturePokepic = math.max(target, self._capturePokepic - 1)
    end
  end
end

-- Whether the capture handoff settled: the outgoing fade climbed to black,
-- the hold armed, and the restored fade fell back to zero on both the
-- BG/OBJ channel and the repeat-specimen Pokepic channel. A nil card fade
-- counts as settled; otherwise the prompt and controls derive from this
-- phase, never from raw coefficient positivity.
---@return boolean settled true once the outgoing/hold/restored sequence completed
function BattleScreenState:_captureHandoffSettled()
  if self._cardFade == nil then
    return true
  end
  if self._restoredFadeArmed ~= true or self._cardFade ~= 0 then
    return false
  end
  if self._capturePokepic ~= nil and self._capturePokepic ~= 0 then
    return false
  end
  return true
end

-- Whether the incoming specimen replacement paints yet: the outgoing
-- battle stays visible while its fade climbs to black, then the black
-- specimen scene replaces it for the hold and restored fade. First
-- catches already banked black through the card, so they replace at
-- once; repeat catches fade the old battle out first.
---@return boolean active true while the specimen scene replaces the battle main
function BattleScreenState:_postCatchIncomingActive()
  if not self:_postCatchSpecimenActive() then
    return false
  end
  if self._cardFade ~= nil and self._cardFade < 16 and not self._restoredFadeArmed then
    return false
  end
  return true
end

---@param current table<string, unknown>? action child view under projection
---@return table<string, unknown>? action child view with the completion question, naming, or evolution state
function BattleScreenState:_completionChildView(current)
  local completion = self._completion
  if completion == nil or not self._outcomeDone then
    return current
  end
  if completion.kind == "evolution" then
    return self:_evolutionLane():view()
  end
  if completion.stage == "question" then
    -- The native prompt waits for the restored fade: hide the Yes/No
    -- rows and question text until the handoff phase settles, instead of
    -- publishing a visible prompt behind an input shield.
    if self:_postCatchSpecimenActive() and not self:_captureHandoffSettled() then
      return current
    end
    local view = {
      kind = "naming",
      purpose = "nickname",
      interactive = true,
      cancellable = true,
      rows = {
        { id = "yes", label = "Yes", detail = "", enabled = true },
        { id = "no", label = "No", detail = "", enabled = true },
      },
      focusId = completion.answer == 1 and "yes" or "no",
      prompt = completionQuestionText(
        self._manifest,
        self._monCatalog,
        completion.subject --[[@as table<string, unknown>]]
      ),
      application = "naming",
    } --[[@as table<string, unknown>]]
    local menus = self._manifest.menus
    local routes = type(menus) == "table" and menus.routes or nil
    local messages = self._manifest.messages
    local entries = type(messages) == "table" and messages.entries or nil
    local route = type(routes) == "table" and routes["menu/yes-no"] or nil
    if type(route) == "table" and type(entries) == "table" then
      local top = entries["label/yes"]
      local bottom = entries["label/no"]
      if type(top) == "table" and type(bottom) == "table" then
        view.twoOption = {
          route = "menu/yes-no",
          top = menuLabelText(top.tokens --[[@as table<integer, table<string, unknown>>]]),
          bottom = menuLabelText(bottom.tokens --[[@as table<integer, table<string, unknown>>]]),
        }
      end
    end
    return view
  end
  local child = self._completionChild
  if child == nil then
    return current
  end
  -- The real naming screen projects its full drawable record (grid,
  -- controls, subject, presentation clocks); the legacy minimal rows
  -- stay for headless consumers, but painters prefer the native snapshot
  -- behind view.namingScreen instead of inventing rows.
  local text = ""
  local namingText = child.namingText
  if type(namingText) == "function" then
    local ok, staged = pcall(namingText, child)
    if ok and type(staged) == "string" then
      text = staged
    end
  end
  local native = nil
  local draw = child.draw
  if type(draw) == "function" then
    local ok, snapshot = pcall(draw, child, nil)
    if ok and type(snapshot) == "table" then
      native = snapshot
    end
  end
  return {
    kind = "naming",
    purpose = "nickname",
    interactive = true,
    cancellable = false,
    rows = {},
    focusId = nil,
    text = text,
    native = native,
    application = "naming",
  } --[[@as table<string, unknown>]]
end

-- Projects the native naming snapshot + canonical layout for painters:
-- the full controller snapshot (grid, controls, subject, clocks) with
-- the canonical 256x192 child layout. Nil while no naming child owns the
-- open completion, so headless and pre-chrome paths keep their minimal
-- text view instead of failing.
---@return table<string, unknown>? naming paint facts, nil outside the naming lane
function BattleScreenState:_namingSnapshot()
  local completion = self._completion
  if completion == nil or completion.stage ~= "naming" or self._completionResult ~= nil then
    return nil
  end
  if not self._outcomeDone then
    return nil
  end
  local child = self._completionChild
  if child == nil then
    return nil
  end
  local draw = child.draw
  if type(draw) ~= "function" then
    return nil
  end
  local ok, snapshot = pcall(draw, child, nil)
  if not ok or type(snapshot) ~= "table" then
    return nil
  end
  local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")
  local layoutOk, layout = pcall(NamingScreenLayout.compute, { x = 0, y = 0, width = 256, height = 192 })
  if not layoutOk or type(layout) ~= "table" then
    return nil
  end
  return { snapshot = snapshot, layout = layout }
end

---@return table<string, unknown>? borrowed naming renderer, nil without a provider (headless tests)
function BattleScreenState:_namingRenderer()
  local provider = self._namingProvider --[[@as table<string, unknown>?]]
  if type(provider) ~= "table" then
    return nil
  end
  local render = provider.renderer --[[@as fun(): table<string, unknown>?]]
  if type(render) ~= "function" then
    return nil
  end
  local ok, renderer = pcall(render)
  if not ok or type(renderer) ~= "table" then
    return nil
  end
  return renderer
end

---@return table<string, fun(...)> seven closure operations sharing one idempotent release guard
function BattleScreenState:presentationPort()
  local screen = self
  ---@param plan table<string, unknown> runtime entry plan carrying the launch kind
  ---@return boolean acknowledged true once required resources resolve
  local function portEnter(plan)
    return screen:_portEnter(plan)
  end
  ---@param packet table<string, unknown> detached delivery packet
  local function portPresent(packet)
    screen:_portPresent(packet)
  end
  ---@return boolean interactive true once preparation and the opening finish their cues
  local function portReady()
    return screen:_ready()
  end
  ---@param plan table<string, unknown> runtime return plan
  ---@return boolean acknowledged true once the terminal narration is shown
  local function portLeave(plan)
    return screen:_portLeave(plan)
  end
  local function portDispose()
    screen:dispose()
  end
  ---@param intent table<string, unknown> bound capture-nickname completion under opening
  ---@return boolean opened true while the screen owns the decision
  local function portOpenCompletion(intent)
    return screen:openCompletion(intent)
  end
  ---@return table<string, unknown>? one-shot bound completion answer, nil while unanswered
  local function portTakeCompletion()
    return screen:takeCompletion()
  end
  return {
    enter = portEnter,
    present = portPresent,
    ready = portReady,
    leave = portLeave,
    dispose = portDispose,
    openCompletion = portOpenCompletion,
    takeCompletion = portTakeCompletion,
  }
end

-- Names the exact trainer and ball leaf selectors behind one detached
-- view before any metadata dereference: the player backpic, every foe
-- front picture, and every active ball behind the current own and foe
-- records. Callers enqueue through the asset holder first and only
-- dereference staged entries on a later ready pass.
---@param view table<string, unknown> detached battle view carrying trainer and ball facts
---@return string[] sorted semantic trainer selectors behind the view
---@return string[] sorted semantic ball selectors behind the view
local function leafSelectorsOf(view)
  local trainers, trainerSeen = {}, {} ---@type string[], table<string, boolean>
  local balls, ballSeen = {}, {} ---@type string[], table<string, boolean>
  if type(view) == "table" then
    local playerTrainer = view.playerTrainer
    if type(playerTrainer) == "table" and type(playerTrainer.classKey) == "string" then
      local selector = "back:" .. playerTrainer.classKey
      if not trainerSeen[selector] then
        trainerSeen[selector] = true
        trainers[#trainers + 1] = selector
      end
    end
    local foeTrainers = view.foeTrainers
    if type(foeTrainers) == "table" then
      for _, trainer in ipairs(foeTrainers) do
        if type(trainer) == "table" and type(trainer.classKey) == "string" then
          local selector = "front:" .. trainer.classKey
          if not trainerSeen[selector] then
            trainerSeen[selector] = true
            trainers[#trainers + 1] = selector
          end
        end
      end
    end
    for _, groupName in ipairs({ "own", "foes" }) do
      local group = view[groupName]
      if type(group) == "table" then
        for _, record in ipairs(group) do
          if type(record) == "table" and record.active ~= false and type(record.ballKey) == "string" then
            local selector = "ball:" .. record.ballKey
            if not ballSeen[selector] then
              ballSeen[selector] = true
              balls[#balls + 1] = selector
            end
          end
        end
      end
    end
  end
  table.sort(trainers)
  table.sort(balls)
  return trainers, balls
end

-- Semantic ball selectors behind the capture throws a packet delivers:
-- the thrown ball is a bag item, so it never appears in the active
-- send-out records and must be demanded from the events themselves.
---@param events table<integer, table<string, unknown>>? delivered sanitized events
---@return string[] sorted semantic `ball:<key>` selectors
local function thrownBallSelectors(events)
  local selectors = {}
  if type(events) ~= "table" then
    return selectors
  end
  local seen = {}
  for _, event in ipairs(events) do
    if type(event) == "table" and event.kind == "throw" then
      local payload = event.payload
      local ball = type(payload) == "table" and payload.ball or nil
      if type(ball) == "string" and ball:match("^[A-Z][A-Z0-9_]*$") ~= nil then
        local selector = "ball:" .. ball
        if not seen[selector] then
          seen[selector] = true
          selectors[#selectors + 1] = selector
        end
      end
    end
  end
  table.sort(selectors)
  return selectors
end

-- Canonical leaf demands behind one delivery packet: trainer and ball
-- selectors behind the before/after views plus the event-only thrown
-- ball keys a capture throw delivers. The thrown ball is a bag item,
-- so it never appears in the active send-out records and must be
-- demanded from the events themselves; the readiness predicate must
-- use this same union or warm and cold launches diverge.
---@param packet table<string, unknown> detached delivery packet under admission
---@return string[] sorted semantic trainer selectors behind the packet
---@return string[] sorted semantic ball selectors behind the packet
local function packetLeafDemands(packet)
  local trainers, balls = {}, {} ---@type string[], string[]
  local seenTrainers, seenBalls = {}, {} ---@type table<string, boolean>, table<string, boolean>
  if type(packet) == "table" then
    local candidates = { packet.before, packet.after } ---@type table<integer, table<string, unknown>?>
    if type(packet.events) == "table" then
      for _, event in ipairs(packet.events) do
        if type(event) == "table" and type(event.eventTime) == "table" then
          candidates[#candidates + 1] = event.eventTime --[[@as table<string, unknown>]]
        end
      end
    end
    for _, candidate in ipairs(candidates) do
      if type(candidate) == "table" then
        local candidateTrainers, candidateBalls = leafSelectorsOf(candidate)
        for _, selector in ipairs(candidateTrainers) do
          if not seenTrainers[selector] then
            seenTrainers[selector] = true
            trainers[#trainers + 1] = selector
          end
        end
        for _, selector in ipairs(candidateBalls) do
          if not seenBalls[selector] then
            seenBalls[selector] = true
            balls[#balls + 1] = selector
          end
        end
      end
    end
    for _, selector in ipairs(thrownBallSelectors(packet.events)) do
      if not seenBalls[selector] then
        seenBalls[selector] = true
        balls[#balls + 1] = selector
      end
    end
  end
  table.sort(trainers)
  table.sort(balls)
  return trainers, balls
end

---@param events table<integer, table<string, unknown>>? delivered sanitized events
---@return string[] canonical event-time portraits absent from the final view
local function eventTimePortraitSelectors(events)
  local selectors = {}
  local seen = {}
  if type(events) ~= "table" then
    return selectors
  end
  local function addOne(selector)
    if type(selector) == "string" and selector ~= "" and not seen[selector] then
      seen[selector] = true
      selectors[#selectors + 1] = selector
    end
  end
  local function add(appearance)
    local selector = type(appearance) == "table" and appearance.portraitSelector or nil
    addOne(selector)
    -- The other-mon picture layout reloads a battler portrait in the
    -- opposite facing, so event-time portraits demand both facings:
    -- front selectors carry no suffix, back selectors end in /back.
    if type(selector) == "string" and selector ~= "" then
      if selector:sub(-5) == "/back" then
        addOne(selector:sub(1, -6))
      elseif selector:sub(-6) == "/front" then
        addOne(selector:sub(1, -7) .. "/back")
      else
        addOne(selector .. "/back")
      end
    end
  end
  for _, event in ipairs(events) do
    if type(event) == "table" then
      add(event.formChangeAppearance)
      local eventTime = type(event.eventTime) == "table" and event.eventTime or nil
      for _, groupName in ipairs({ "own", "foes" }) do
        local group = type(eventTime) == "table" and eventTime[groupName] or nil
        if type(group) == "table" then
          for _, record in ipairs(group) do
            add(record)
          end
        end
      end
    end
  end
  table.sort(selectors)
  return selectors
end

-- Whether every trainer and ball leaf behind the candidate views is
-- already staged in the per-launch entries. Pending entries hold the
-- delivering packet instead of letting cue construction dereference
-- them; staged entries let the packet through.
---@param trainers string[] required trainer leaf selectors
---@param balls string[] required ball leaf selectors
---@return boolean staged true once every named leaf entry is present
function BattleScreenState:_manifestLeavesStaged(trainers, balls)
  local manifest = self._manifest --[[@as table<string, unknown>]]
  local trainerSection = type(manifest.trainerPictures) == "table" and manifest.trainerPictures or nil
  local ballSection = type(manifest.battleBalls) == "table" and manifest.battleBalls or nil
  local trainerEntries = type(trainerSection) == "table" and trainerSection.entries or nil
  local ballEntries = type(ballSection) == "table" and ballSection.entries or nil
  if type(trainerEntries) ~= "table" or type(ballEntries) ~= "table" then
    return false
  end
  for _, selector in ipairs(trainers) do
    if trainerEntries[selector] == nil then
      return false
    end
  end
  for _, selector in ipairs(balls) do
    if ballEntries[selector] == nil then
      return false
    end
  end
  return true
end

---@param views table<integer, table<string, unknown>?> candidate battle views behind the check
---@return boolean staged true once every named leaf entry is present
function BattleScreenState:_launchLeavesStaged(views)
  local trainers, balls = {}, {} ---@type string[], string[]
  local seenTrainers, seenBalls = {}, {}
  for _, candidate in ipairs(views) do
    if type(candidate) == "table" then
      local candidateTrainers, candidateBalls = leafSelectorsOf(candidate)
      for _, selector in ipairs(candidateTrainers) do
        if not seenTrainers[selector] then
          seenTrainers[selector] = true
          trainers[#trainers + 1] = selector
        end
      end
      for _, selector in ipairs(candidateBalls) do
        if not seenBalls[selector] then
          seenBalls[selector] = true
          balls[#balls + 1] = selector
        end
      end
    end
  end
  return self:_manifestLeavesStaged(trainers, balls)
end

-- Whether every trainer and ball leaf behind one delivery packet is
-- already staged: the same canonical union the demand uses, including
-- event-only thrown balls. View-only checks admit cold throws early
-- and let cue construction dereference missing metadata.
---@param packet table<string, unknown> detached delivery packet under admission
---@return boolean staged true once every demanded leaf entry is present
function BattleScreenState:_packetLeavesStaged(packet)
  local trainers, balls = packetLeafDemands(packet)
  return self:_manifestLeavesStaged(trainers, balls)
end

---@param plan table<string, unknown> runtime entry plan carrying the launch kind
---@return boolean acknowledged true once required resources resolve
function BattleScreenState:_portEnter(plan)
  if self._disposed or self._mode == "failed" then
    return false
  end
  self:_invalidatePublishedView()
  if type(plan) == "table" and type(plan.kind) == "string" then
    self._kind = plan.kind --[[@as string]]
  end
  if self._kind == "safari" then
    self._assets:requireSafariHud()
  end
  -- The frozen held-catch display facts arrive on the contest entry
  -- plan; a repeat launch without them never inherits a stale catch.
  -- Malformed facts refuse entry instead of presenting wrong art.
  if type(plan) == "table" and plan.contestHeld ~= nil then
    local held = plan.contestHeld --[[@as table<string, unknown>]]
    assert(type(held) == "table", "contest entry carries its held display facts as a record")
    assert(
      type(held.species) == "string"
        and held.species ~= ""
        and type(held.form) == "number"
        and held.form % 1 == 0
        and held.form >= 0
        and type(held.gender) == "string"
        and held.gender ~= ""
        and type(held.level) == "number"
        and held.level % 1 == 0
        and held.level >= 1
        and held.level <= 100
        and type(held.iconKey) == "string"
        and held.iconKey ~= "",
      "contest entry held display facts carry species, form, gender, level, and icon"
    )
    self._contestHeld = copyValue(held) --[[@as table<string, unknown>]]
  else
    self._contestHeld = nil
  end
  -- The catching-tutorial marker arrives on the entry plan, or as the
  -- tutorial kind itself in fixture-driven launches: the lesson keeps
  -- its scripted kind with the tutorial command surface and an
  -- auto-played bag, never a new runtime launch kind.
  if type(plan) == "table" and (plan.tutorial == true or plan.kind == "tutorial") then
    self._tutorial = true
  end
  if type(plan) == "table" and plan.encounterPaletteRestoreType ~= nil then
    local restoreType = plan.encounterPaletteRestoreType
    assert(
      restoreType == "wild"
        or restoreType == "trainer"
        or restoreType == "ordinary-doubles"
        or restoreType == "special-doubles",
      "battle entry carries a supported native palette restore class"
    )
    self._encounterPaletteRestoreType = restoreType
  end
  return self._assets:state() == "ready"
end

---@param view table<string, unknown> detached after view carrying portrait facts
---@return string[] sorted canonical portrait selectors for the demand
local function selectorsOf(view)
  -- Demands name exact canonical selectors only: the active own lead
  -- (and ally in doubles) plus every currently revealed foe. Only an
  -- explicitly benched reserve stays undemanded until a later packet
  -- makes it active; records predating the active flag read as active,
  -- matching the displayed lead. Unrevealed foe reserves never enter
  -- the view, so they stay undemanded until they actually arrive.
  local selectors = {}
  local seen = {}
  -- Shiny state rides the picture demand key: a shiny battler demands
  -- its shiny-variant selector even when it shares the plain canonical
  -- selector, so plain and shiny pictures never collapse onto one
  -- image. Non-shiny records demand their selector verbatim.
  local function demandKey(record, selector)
    if record.shiny == true then
      local species, form, gender, variant, facing = selector:match("^([^/]+)/([^/]+)/([^/]+)/([^/]+)/([^/]+)$")
      if species ~= nil and variant == "plain" then
        return species .. "/" .. form .. "/" .. gender .. "/shiny/" .. facing
      end
    end
    return selector
  end
  local function add(record, activeOnly, ownSide)
    if type(record) ~= "table" then
      return
    end
    if activeOnly and record.active == false then
      return
    end
    local selector = record.portraitSelector
    if type(selector) == "string" and selector ~= "" then
      local key = demandKey(record, selector)
      if not seen[key] then
        seen[key] = true
        selectors[#selectors + 1] = key
      end
    end
    if record.substitute == true then
      -- View records group by side; a record side, when carried,
      -- agrees with its group.
      local dollKey = MonCache.substituteDollSelector(record.side ~= nil and record.side == 1 or ownSide == true)
      if not seen[dollKey] then
        seen[dollKey] = true
        selectors[#selectors + 1] = dollKey
      end
    end
  end
  if type(view.own) == "table" then
    for _, record in ipairs(view.own) do
      add(record, true, true)
    end
  end
  if type(view.foes) == "table" then
    for _, record in ipairs(view.foes) do
      add(record, false, false)
    end
  end
  table.sort(selectors)
  return selectors
end

---@param packet table<string, unknown> detached delivery packet
---@return boolean staged true once event-only portraits are available
function BattleScreenState:_eventTimePortraitsStaged(packet)
  local known = {}
  for _, view in ipairs({ packet.before, packet.after }) do
    if type(view) == "table" then
      for _, selector in ipairs(selectorsOf(view)) do
        known[selector] = true
      end
    end
  end
  for _, selector in ipairs(eventTimePortraitSelectors(packet.events)) do
    if not known[selector] and self._assets:drawable("mon:" .. selector) == nil then
      return false
    end
  end
  return true
end

---@param packet table<string, unknown> detached delivery packet
function BattleScreenState:_portPresent(packet)
  if self._disposed or self._mode == "failed" then
    return
  end
  if type(packet) ~= "table" or packet.launchId ~= self._launchId then
    return
  end
  self:_invalidatePublishedView()
  if type(packet.packetId) ~= "number" then
    self._mode = "failed"
    self._error = "malformed battle packet for launch " .. self._launchId
    return
  end
  if self._tutorial then
    local authored = {}
    for field, value in pairs(packet) do
      authored[field] = value
    end
    authored.before = self:_lessonAuthorView(packet.before)
    authored.after = self:_lessonAuthorView(packet.after)
    packet = authored
  end
  -- Leaf and portrait demand before cue construction: the canonical
  -- packet union (views plus event-only thrown balls and transient
  -- portraits) reaches the asset holder first. Naming the packet's
  -- view portraits here (not after cue construction) folds the
  -- send-out cries into the same enlarged exact demand, so the
  -- readiness hold below stages their species banks too. While any
  -- entry is still pending the packet waits in the deferred queue
  -- instead of advancing source cues without their art or voices;
  -- the holder (and the runtime back-pressure behind it) stays waiting
  -- while the next update replays the queue in order once the leaves
  -- stage.
  do
    local trainers, balls = packetLeafDemands(packet)
    local formPortraits = eventTimePortraitSelectors(packet.events)
    if #formPortraits > 0 then
      self._assets:addSelectors(formPortraits)
    end
    if #trainers > 0 then
      self._assets:addTrainerPictures(trainers)
    end
    if #balls > 0 then
      self._assets:addBattleBalls(balls)
    end
    -- Both endpoint and event-time provenances disclose before their
    -- requiresImage cues proceed: a transient activation may be absent
    -- from both endpoints while its own checkpoint still pictures it.
    do
      local provenances = {} ---@type table<integer, table<string, unknown>>
      if type(packet.before) == "table" then
        provenances[#provenances + 1] = packet.before --[[@as table<string, unknown>]]
      end
      if type(packet.after) == "table" then
        provenances[#provenances + 1] = packet.after --[[@as table<string, unknown>]]
      end
      if type(packet.events) == "table" then
        for _, event in ipairs(packet.events) do
          if type(event) == "table" and type(event.eventTime) == "table" then
            provenances[#provenances + 1] = event.eventTime --[[@as table<string, unknown>]]
          end
        end
      end
      local demanded, seen = {}, {} ---@type string[], table<string, boolean>
      for _, view in ipairs(provenances) do
        for _, selector in ipairs(selectorsOf(view)) do
          if not seen[selector] then
            seen[selector] = true
            demanded[#demanded + 1] = selector
          end
        end
      end
      self._assets:addSelectors(demanded)
    end
    if not self:_packetLeavesStaged(packet) or not self:_eventTimePortraitsStaged(packet) then
      self._deferredPackets[#self._deferredPackets + 1] = packet
      return
    end
    -- Poll the enlarged demand before admitting the packet: a newly
    -- named portrait reopens holder preparation (which requests its
    -- cry bank beside the art), so the state below observes the fresh
    -- preparation instead of last tick's. The poll is idempotent and
    -- advances no clock; genuinely pending demands defer to the replay
    -- queue while a settled demand presents without waiting.
    self._assets:update()
    -- Hold the packet until the enlarged exact demand settles, so a
    -- send-out cry never voices an unstaged species bank. A terminal
    -- preparation failure still fails closed through the update's
    -- holder check.
    if self._assets:state() ~= "ready" then
      self._deferredPackets[#self._deferredPackets + 1] = packet
      return
    end
  end
  -- The active roster's selectable moves stage their effects before the
  -- next command: with Battle Scene off only Transform still plays. The
  -- fact applies in accepted delivery order, as the packet is presented;
  -- effects it drops stay held until this delivery's cues settle.
  local preparation = packet.preparation --[[@as table<string, unknown>?]]
  if type(preparation) == "table" then
    local predicted = {} ---@type string[]
    for _, key in
      ipairs(preparation.effects --[[@as string[] ]])
    do
      if self._battleAnimationsOn or key == "TRANSFORM" then
        predicted[#predicted + 1] = key
      end
    end
    self._assets:setPredictedEffects(predicted)
  end
  local openingDelivery = false
  if not self._introBuilt then
    -- The first delivery installs the opening facts and queues the
    -- introduction before its events translate, so the accepted event
    -- cues play behind the opening instead of being reset away.
    local opening = packet.before
    if type(opening) ~= "table" then
      opening = packet.after
    end
    if type(opening) == "table" then
      self._timeline:reset(opening)
      self._timeline:intro(opening, self._kind ~= "trainer")
      self._introBuilt = true
      openingDelivery = true
      if self._mode == "preparing" then
        self._mode = "intro"
      end
    end
  end
  -- The opposing trainer's interjection: the opening check runs right
  -- after the send-out, ahead of the delivery's entry effects; a turn-end
  -- check follows the turn's events.
  local interjection = nil ---@type string?
  local trainerMessage = packet.trainerMessage --[[@as table<string, unknown>?]]
  if trainerMessage ~= nil then
    local trainers = (packet.after --[[@as table<string, unknown>]]).foeTrainers --[[@as table<integer, table<string, unknown>>]]
    local speechKey = assert(trainers[1].speechKey, "trainer messages read the opposing trainer's speeches")
    interjection = resolveBattleText(self, speechKey .. "/" .. tostring(trainerMessage.kind), {})
    if openingDelivery then
      self._timeline:interjectTrainer(interjection)
    end
  end
  if not self._nativeRouting and type(packet.events) == "table" then
    -- No effect staging callbacks means no native occurrences: present
    -- the established generic cues by withholding the source effect
    -- routing fact. Narration, checkpoints, and packet identity read
    -- nothing else from the withheld key, so the generic path is
    -- exact. The delivery packet itself is never mutated.
    local generic = nil
    for index, event in ipairs(packet.events) do
      if type(event) == "table" and event.effectKey ~= nil then
        if generic == nil then
          generic = {}
          for position, entry in ipairs(packet.events) do
            generic[position] = entry
          end
        end
        local detached = copyValue(event) --[[@as table<string, unknown>]]
        detached.effectKey = nil
        generic[index] = detached
      end
    end
    if generic ~= nil then
      local routed = {}
      for field, value in pairs(packet) do
        routed[field] = value
      end
      routed.events = generic
      packet = routed --[[@as table<string, unknown>]]
    end
  end
  local sourceMessages = {}
  for _, event in ipairs(packet.events or {}) do
    local payload = type(event) == "table" and event.payload or nil
    local cause = type(event) == "table" and event.cause or nil
    if
      type(event) == "table"
      and event.kind == "move-used"
      and type(payload) == "table"
      and payload.phase == "release"
      and type(cause) == "table"
      and cause.key == "BIDE"
    then
      local args = assert(event.messageArgs, "Bide release requires named message arguments")
      local name = assert(args.userName, "Bide release names its battler")
      assert(type(name) == "string", "Bide release battler name is text")
      -- TAG_NICKNAME selects msg_0197_00335 + 1 for an enemy battler and
      -- + 2 against a trainer.
      local actors = event.actors --[[@as table<integer, table<string, unknown>>?]]
      local user = type(actors) == "table" and type(actors[1]) == "table" and actors[1].combatant or cause.combatant
      local key = "battle/bide-release"
      for _, view in ipairs({ packet.before, packet.after }) do
        if type(view) == "table" and type(view.foes) == "table" then
          for _, foe in ipairs(view.foes) do
            if type(foe) == "table" and foe.combatant == user then
              key = foe.controller == "wild" and "battle/bide-release/wild" or "battle/bide-release/foe"
            end
          end
        end
      end
      sourceMessages[
        event.sequence --[[@as integer]]
      ] = stagedBattleText(self._manifest, key, { name })
    elseif type(event) == "table" and event.kind == "broke_free" then
      local args = event.messageArgs --[[@as table<string, unknown>?]]
      local shakes = type(args) == "table" and args.shakes or nil
      local messages = assert(self._manifest.messages, "capture outcomes require staged messages") --[[@as table<string, unknown>]]
      local dynamicRoutes = messages.dynamicRoutes
      local route = type(dynamicRoutes) == "table" and dynamicRoutes.captureShake or nil
      assert(type(route) == "table", "capture outcomes require the staged source message route")
      local minimum = route.minimum --[[@as integer]]
      local maximum = route.maximum --[[@as integer]]
      assert(
        type(shakes) == "number" and shakes % 1 == 0 and shakes >= minimum and shakes <= maximum,
        "capture message selection uses the typed shake count"
      )
      local firstRecord = route.firstRecord --[[@as string]]
      local messageKey = firstRecord:gsub("0$", tostring(shakes))
      sourceMessages[
        event.sequence --[[@as integer]]
      ] =
        stagedBattleText(self._manifest, messageKey, {})
    end
  end
  if not self._timeline:present(packet, sourceMessages) then
    return
  end
  if interjection ~= nil and not openingDelivery then
    self._timeline:interjectTrainer(interjection)
  end
  if next(sourceMessages) ~= nil then
    self._showTimelineMessage = true
  end
  if type(packet.after) == "table" then
    self._latestView = packet.after
  end
  -- Endpoint and event-time provenances disclose the standing names:
  -- the selector demand itself moved ahead of the admission gate, so
  -- only the name bookkeeping stays here.
  local provenances = {} ---@type table<integer, table<string, unknown>>
  if type(packet.before) == "table" then
    provenances[#provenances + 1] = packet.before --[[@as table<string, unknown>]]
  end
  if type(packet.after) == "table" then
    provenances[#provenances + 1] = packet.after --[[@as table<string, unknown>]]
  end
  if type(packet.events) == "table" then
    for _, event in ipairs(packet.events) do
      if type(event) == "table" and type(event.eventTime) == "table" then
        provenances[#provenances + 1] = event.eventTime --[[@as table<string, unknown>]]
      end
    end
  end
  for _, view in ipairs(provenances) do
    if self._lastPlayerName == nil and type(view.playerName) == "string" then
      self._lastPlayerName = view.playerName --[[@as string]]
    end
    if type(view.foes) == "table" then
      for _, foe in ipairs(view.foes) do
        if type(foe) == "table" and type(foe.name) == "string" and self._lastFoeName == nil then
          self._lastFoeName = foe.name --[[@as string]]
        end
      end
    end
  end
  if packet.request ~= nil then
    self._pendingRequest = copyValue(packet.request)
  end
  if packet.result ~= nil then
    self._pendingResult = copyValue(packet.result)
    if packet.result.word == "flee" then
      for _, event in ipairs(packet.events or {}) do
        local payload = type(event) == "table" and event.payload or nil
        if type(event) == "table" and event.kind == "flee" and type(payload) == "table" and payload.escaped == true then
          local args = event.messageArgs --[[@as table<string, unknown>?]]
          if type(args) == "table" and type(args.combatantName) == "string" then
            self._pendingResult.escapeName = args.combatantName
          end
          local source = payload.escapeSource
          if source ~= nil then
            self._pendingResult.escapeSource = copyValue(source)
            break
          end
        end
      end
    end
    self._outcomeMessages = nil
    local registration = packet.result.registration --[[@as table<string, unknown>?]]
    if type(registration) == "table" then
      self._pendingRegistration = copyValue(registration)
    end
  end
  if type(packet.party) == "table" then
    self._partySnapshot = copyValue(packet.party)
  end
  if type(packet.inventory) == "table" then
    self._inventorySnapshot = copyValue(packet.inventory)
  end
  if type(packet.bagSlotOrder) == "table" then
    self._bagSlotOrder = copyValue(packet.bagSlotOrder)
  else
    self._bagSlotOrder = nil
  end
  self._pendingFinal = copyValue(packet.after)
end

---@param plan table<string, unknown> runtime return plan
---@return boolean acknowledged true once the terminal narration is shown
function BattleScreenState:_portLeave(plan)
  local _ = plan
  if self._disposed or self._mode == "failed" then
    return false
  end
  if
    not self._outcomeDone
    and self._kind == "trainer"
    and self._pendingResult ~= nil
    and self._outcomeMessages ~= nil
    and #self._outcomeMessages == 0
    and self._timeline:settled()
  then
    self:_drain(true)
  end
  -- Terminal source waits drain on their own; leave follows the last page
  -- and any registration card without an outcome acknowledgment gate.
  if
    self._outcomeDone
    and self._timeline:settled()
    and self._pendingRegistration == nil
    and (self._registrationChild == nil or self._registrationComplete == true)
  then
    return true
  end
  return false
end

-- Queues one raw input batch. Batches map through the published plan on
-- the next fixed update; after disposal every batch is dropped.
---@param events table<integer, table<string, unknown>> semantic input batch
function BattleScreenState:input(events)
  if self._disposed then
    return
  end
  assert(type(events) == "table", "battle input arrives as an event list")
  for _, event in ipairs(events) do
    assert(type(event) == "table" and type(event.type) == "string", "battle events need a type")
  end
  -- Pointer and key edges act through the published plan immediately
  -- so pressed art follows the press without waiting for the next
  -- tick; clocks still advance only on fixed updates. After disposal
  -- every batch is dropped.
  if self._session == nil or self._mode == "failed" then
    return
  end
  local measurement = self._measureDisplay()
  if measurement ~= nil then
    local signature = measurement.signature
    if signature ~= nil and signature ~= self._signature then
      self:cancelPointerCapture()
      self._signature = signature
    end
    -- An open registration card owns its input exclusively while it runs:
    -- the raw host batch routes straight to the child, never through the
    -- stale battle plan. A completed card waiting for the nickname handoff
    -- falls through so the open capture-nickname completion answers.
    -- Layout remeasure and pointer cancellation above still apply.
    if self._registrationChild ~= nil and self._registrationComplete ~= true then
      local card = self._registrationChild --[[@as table<string, unknown>]]
      local takeInput = card.input --[[@as fun(self: table<string, unknown>, events: table<integer, table<string, unknown>>)?]]
      if type(takeInput) == "function" then
        takeInput(card, events)
      end
      return
    end
    pcall(function()
      self:_resolveCurrentPlan(measurement)
    end)
    -- Non-pointer semantic edges pass the published plan untouched, so
    -- the completion lane owns its text and naming edges behind the
    -- same contract the action children use.
    local converted = self._session:mapInput(events, self:_publishedView())
    for _, event in ipairs(converted) do
      self:_consume(event)
      -- Constructing the card consumes its creating edge and drops the
      -- rest of the batch so no stale choice seals behind it. A retained
      -- completed card no longer owns input, so only an incomplete card
      -- breaks the batch.
      if self._registrationChild ~= nil and self._registrationComplete ~= true then
        break
      end
    end
    -- Consumed input mutates selection, mode, and pressed art: the
    -- retained view rebuilds once below so the next draw stays current.
    self:_invalidatePublishedView()
    pcall(function()
      self:_resolvePlan(measurement, self:_publishedView())
    end)
  end
end

-- Cancels a held press through both owners so a stale release never
-- activates after remeasure, submission, or disposal.
function BattleScreenState:cancelPointerCapture()
  if self._session ~= nil then
    local ok = pcall(self._session.cancelPointers, self._session)
    local _ = ok
  end
  self._armed = nil
  self._buttonFeedback = nil
  self:_invalidatePublishedView()
  if self._registrationChild ~= nil then
    pcall(self._registrationChild.cancelPointerCapture, self._registrationChild)
  end
  if self._subflows ~= nil then
    self._subflows:cancelPointerCapture()
  end
end

---@param armed table<string, unknown>? pressed control awaiting release
---@param control table<string, unknown>? activated control under sealing
---@param pointerId string? identity of the pointer edge
---@return boolean sealed
local function sameControl(armed, control, pointerId)
  return armed ~= nil
    and control ~= nil
    and armed.scope == control.scope
    and armed.id == control.id
    and armed.pointerId == pointerId
end

---@param scope unknown control scope under validation
---@param id unknown control identity under validation
---@return boolean known true when the native menu declares the control
local function knownMenuControl(scope, id)
  if type(scope) ~= "string" or type(id) ~= "string" then
    return false
  end
  local regions = BattleMenuRegions.forLayout(scope)
  if regions == nil then
    return false
  end
  for _, region in ipairs(regions) do
    if region.id == id then
      return true
    end
  end
  return false
end

---@param reason string? supplied refusal reason under display
function BattleScreenState:_refuse(reason)
  if type(reason) == "string" and reason ~= "" then
    self._notice = reason
  else
    self._notice = "That choice is unavailable."
  end
end

---@param role string fragment role under lookup for the acting entry
---@return table<string, unknown>? prepared choice fragment, nil when absent or refused
function BattleScreenState:_fragmentFor(role)
  local entry = self:_actorOptions()
  if type(entry) ~= "table" or type(entry.choices) ~= "table" then
    return nil
  end
  for _, choice in ipairs(entry.choices) do
    if type(choice) == "table" and choice.role == role and choice.enabled == true then
      return choice.choice --[[@as table<string, unknown>]]
    end
  end
  return nil
end

---@param id string move fragment identity under lookup for the acting entry
---@return table<string, unknown>? prepared move option with its enabled flag
function BattleScreenState:_moveEntry(id)
  local entry = self:_actorOptions()
  if type(entry) ~= "table" or type(entry.choices) ~= "table" then
    return nil
  end
  for _, choice in ipairs(entry.choices) do
    if type(choice) == "table" and choice.id == id then
      return choice
    end
  end
  return nil
end

-- Names one typed cue for failure context and legacy string sinks.
---@param cue table<string, unknown>|string typed sound cue under dispatch
---@return string role name behind failure context
local function cueRole(cue)
  if type(cue) == "string" then
    return cue
  end
  if cue.kind == "select" then
    return "select"
  end
  if cue.kind == "effect" then
    return tostring(cue.symbol)
  end
  if cue.kind == "fanfare" then
    return tostring(cue.symbol)
  end
  if cue.kind == "cry" then
    return "cry:" .. tostring(cue.species)
  end
  return tostring(cue.kind)
end

-- Resolves the staged interface symbol behind menu feedback.
---@return string staged select symbol
function BattleScreenState:_selectSymbol()
  local manifest = self._manifest --[[@as table<string, unknown>]]
  local audioRoles = type(manifest) == "table" and manifest.audioRoles or nil
  assert(type(audioRoles) == "table", "battle sound needs its staged select role for launch " .. self._launchId)
  local symbol = audioRoles.select
  assert(
    type(symbol) == "string" and symbol ~= "",
    "battle sound needs its staged select role for launch " .. self._launchId
  )
  return symbol --[[@as string]]
end

-- Resolves one cry cue to its numeric species identity: the borrowed
-- mon catalog names the cry, never a guessed integer.
---@param cue table<string, unknown> typed cry cue under resolution
---@return integer numeric species identity behind the cry voice
function BattleScreenState:_crySpecies(cue)
  local speciesKey = cue.species
  assert(
    type(speciesKey) == "string" and speciesKey ~= "",
    "battle cries name their species for launch " .. self._launchId
  )
  local catalog = self._monCatalog
  assert(catalog ~= nil, "battle cries need their mon catalog for launch " .. self._launchId)
  local facts = catalog:species(speciesKey)
  assert(
    type(facts) == "table" and type(facts.nativeId) == "number",
    "battle cries name a cataloged species for launch " .. self._launchId .. ": cry:" .. tostring(speciesKey)
  )
  return facts.nativeId --[[@as integer]]
end

-- Plays one staged select cue through the launch voice operations.
---@param self BattleScreenState
---@param _ table<string, unknown> unused select cue
local function playSelectCue(self, _)
  self._battleAudio:playEffect(self:_selectSymbol())
end

-- Voices one staged effect cue, tracking its voice for later stops.
---@param self BattleScreenState
---@param cue table<string, unknown> typed effect cue under dispatch
local function playEffectCue(self, cue)
  assert(type(cue.symbol) == "string" and cue.symbol ~= "", "effect cues name their staged symbol")
  -- Legacy string-role sinks carry no mix; they voice the role alone.
  -- Battle effects accelerate with the launch speed while menu
  -- navigation and confirmation feedback voice at single rate.
  local pan = not self._legacyAudio and cue.pan or nil
  local handle =
    self._battleAudio:playEffect(cue.symbol --[[@as string]], pan --[[@as integer?]], battleTempoRatio(self))
  if type(cue.voiceKey) == "string" then
    self._nativeVoices[cue.voiceKey] = handle
  end
end

-- Stops one tracked effect voice by its started voice key.
---@param self BattleScreenState
---@param cue table<string, unknown> typed effect-stop cue under dispatch
local function playStopEffectCue(self, cue)
  local voiceKey = assert(cue.voiceKey, "effect stops name their started voice") --[[@as string]]
  local handle = assert(self._nativeVoices[voiceKey], "effect stops own a started voice")
  self._battleAudio:stopVoice(handle)
  self._nativeVoices[voiceKey] = nil
end

-- Voices one staged fanfare cue, latching completion voices.
---@param self BattleScreenState
---@param cue table<string, unknown> typed fanfare cue under dispatch
local function playFanfareCue(self, cue)
  assert(type(cue.symbol) == "string" and cue.symbol ~= "", "fanfare cues name their staged symbol")
  local handle = self._battleAudio:playFanfare(cue.symbol --[[@as string]], battleTempoRatio(self))
  if cue.waitForVoice == true then
    self._waitingCueVoice = handle
  end
end

-- Voices the result music cue for the won battle.
---@param self BattleScreenState
---@param _ table<string, unknown> unused music cue
local function playMusicCue(self, _)
  self:_notifyResultMusic("win")
end

-- Voices one send-out cry through the launch operations.
---@param self BattleScreenState
---@param cue table<string, unknown> typed cry cue under dispatch
local function playCryCue(self, cue)
  self:_playCryCue(cue)
end

---@type table<string, fun(self: BattleScreenState, cue: table<string, unknown>)>
local CUE_PLAYERS = {
  select = playSelectCue,
  effect = playEffectCue,
  ["stop-effect"] = playStopEffectCue,
  fanfare = playFanfareCue,
  music = playMusicCue,
  cry = playCryCue,
}

-- Dispatches one typed cue through the launch voice operations. A
-- rejected cue fails the launch once with launch and role context; the
-- envelope then reports the failed screen and later ticks replay
-- nothing because the timeline queue already drained exactly once.
-- Sinks without a cry port voice the legacy string roles directly.
---@param cue table<string, unknown>|string typed sound cue under dispatch
---@return boolean played true when the sink accepted the cue
function BattleScreenState:_playCue(cue)
  local role = cueRole(cue)
  local ok, err = pcall(function()
    if type(cue) == "string" then
      if cue == "select" then
        self._battleAudio:playEffect(self:_selectSymbol())
      else
        error("unknown battle sound role for launch " .. self._launchId .. ": " .. tostring(cue), 0)
      end
      return
    end
    local kind = cue.kind
    assert(type(kind) == "string", "sound cues carry their string kind")
    local play = CUE_PLAYERS[kind]
    if play == nil then
      error("unknown battle sound role for launch " .. self._launchId .. ": " .. tostring(role), 0)
    end
    play(self, cue)
  end)
  if ok then
    return true
  end
  if self._mode ~= "failed" then
    self._mode = "failed"
    self._error = "battle sound failed for launch " .. self._launchId .. ": role " .. role .. ": " .. tostring(err)
  end
  return false
end

-- Voices one send-out cry through the launch operations: the plain
-- pattern over the view-carried form, panned by side at the subsystem
-- primary volume. Sinks without a cry port voice the legacy string
-- role instead so headless recording boundaries keep their shape.
---@param cue table<string, unknown> typed cry cue under dispatch
function BattleScreenState:_playCryCue(cue)
  local speciesKey = type(cue.species) == "string" and cue.species or nil
  assert(speciesKey ~= nil, "cry cues name their view species")
  if self._legacyAudio then
    self._battleAudio:playEffect("cry:" .. speciesKey --[[@as string]])
    return
  end
  local species = self:_crySpecies(cue)
  local form = cue.form
  if type(form) ~= "number" or form % 1 ~= 0 or form < 0 then
    form = 0
  end
  local pan = BattleAudio.SIDE_PAN.player
  if cue.foe == true then
    pan = BattleAudio.SIDE_PAN.foe
  end
  local defaults = BattleAudio.DEFAULT_CRY
  local pattern = cue.pattern
  if type(pattern) ~= "number" then
    pattern = defaults.pattern
  end
  local handle = self._battleAudio:playCry({
    species = species,
    speciesKey = speciesKey,
    pattern = pattern,
    form = form,
    mode = defaults.mode,
    pan = pan,
    volume = defaults.volume,
    pitch = defaults.pitch,
  })
  -- Tracked send-out cries publish their handle into the shared
  -- single-voice slot without gating the queue: the cry overlaps
  -- whatever follows, like the source PlayMonAnimAndCry voice, and the
  -- slot only holds cues that explicitly wait on a voice.
  if cue.waitForVoice == true or cue.trackVoice == true then
    self._waitingCueVoice = handle
  end
end

---@param cue table<string, unknown> active held audio cue
---@return boolean complete true once its owned voice finishes
function BattleScreenState:_soundCueComplete(cue)
  if cue.waitForVoice ~= true or self._legacyAudio then
    return true
  end
  local handle = self._waitingCueVoice
  if handle == nil then
    return false
  end
  -- Above single rate the voice never gates source progress: the cry or
  -- jingle keeps playing in real time while the timeline advances at the
  -- launch factor, so every wait follows battle speed.
  if self._battleSpeed > 1 then
    self._waitingCueVoice = nil
    return true
  end
  if ownedVoiceComplete(self, handle, cue.kind) then
    self._waitingCueVoice = nil
    return true
  end
  return false
end

-- Records one menu-cancel feedback voice behind the backing-out edge.
-- Retail bag/party cancels voice DECIDE (battle_bag_menu.c and
-- battle_party_menu.c cancel paths); the menu slide-in cue stays staged
-- but unused by these child paths. Menu feedback voices at single rate
-- even at accelerated battle speeds.
function BattleScreenState:_playCancelFeedback()
  self._battleAudio:playEffect(BattleAudio.SINK_SOUNDS.decide)
end

-- Voices DECIDE behind one accepted command, move, or target input: the
-- native command, move, and target WAIT_INPUT states play it on every
-- input BattleInput_CheckTouch returns, before handling it.
function BattleScreenState:_playDecideFeedback()
  self._battleAudio:playEffect(BattleAudio.SINK_SOUNDS.decide)
end

-- Voices one staged select cue behind a keypad focus move: cursor
-- motion on the main battle menus answers with SELECT like the retail
-- d-pad cursor, while edges that keep the focus stay silent.
function BattleScreenState:_playMoveFeedback()
  self:_playCue("select")
end

---@param fragment table<string, unknown> prepared choice fragment under staging
function BattleScreenState:_seal(fragment)
  assert(self._request ~= nil and self._options ~= nil, "replies answer the open request")
  local actors = assert(self._request.actors, "the open request addresses its actors")
  local addressed = assert(actors[self._actorIndex], "staged fragments answer the acting entry")
  local actor = assert(fragment.actor, "staged fragments address their entry")
  assert(
    actor.combatant == addressed.combatant and actor.activation == addressed.activation,
    "staged fragments answer the acting entry"
  )
  -- Staging never reaches the kernel: the fragment waits with the staged
  -- choices until every addressed entry holds its own choice.
  self._staged[self._actorIndex] = copyValue(fragment)
  self._lastStaged = self._actorIndex
  self._notice = nil
  local pending = nil
  for index in ipairs(actors) do
    if self._staged[index] == nil then
      pending = index
      break
    end
  end
  if pending == nil then
    self:_submitStaged()
    return
  end
  self._actorIndex = pending
  self:_enterActorPrompt()
end

-- Records the battle-consumed item behind the bag last-used shortcut:
-- the first sealed item choice names the cursor entry, exactly like the
-- retail battle consume paths. Non-item replies and a missing cursor
-- record nothing.
---@param choices table<integer, table<string, unknown>> accepted staged choices under scan
---@param pocket integer? zero-based battle pocket behind the consume, nil when unknown
function BattleScreenState:_recordBattleLastUsed(choices, pocket)
  local cursor = self._bagCursor --[[@as table<string, unknown>?]]
  if type(cursor) ~= "table" then
    return
  end
  local record = cursor.setBattleLastUsedItem --[[@as fun(self: table<string, unknown>, key: string?, pocket: integer?)?]]
  if type(record) ~= "function" then
    return
  end
  for _, fragment in ipairs(choices) do
    if type(fragment) == "table" and fragment.kind == "item" then
      local payload = fragment.payload --[[@as table<string, unknown>?]]
      if type(payload) == "table" and type(payload.item) == "string" and payload.item ~= "" then
        record(cursor, payload.item --[[@as string]], pocket)
        return
      end
    end
  end
end

-- Submits the completed staged choices once in kernel request order. A refusal
-- keeps the request and every staged fragment on screen and returns
-- the cursor to the latest staged entry for correction; only an
-- accepted reply clears the staged choices and waits for resolution.
function BattleScreenState:_submitStaged()
  local request = assert(self._request, "completed staged choices answer the open request")
  local actors = assert(request.actors, "the open request addresses its actors")
  local choices = {}
  for index, addressed in ipairs(actors) do
    local fragment = assert(self._staged[index], "complete replies need every requested actor")
    local actor = assert(fragment.actor, "staged fragments address their entry")
    assert(actor.combatant == addressed.combatant)
    assert(actor.activation == addressed.activation)
    choices[index] = copyValue(fragment)
  end
  local reply = {
    requestId = request.requestId,
    epoch = request.epoch,
    controller = request.controller,
    choices = choices,
  }
  local ok, accepted, failure = pcall(self._submit, reply)
  if not ok then
    self._mode = "failed"
    self._error = "battle submission failed for launch " .. self._launchId .. ": " .. tostring(accepted)
    return
  end
  if accepted ~= true then
    local reason = nil
    if type(failure) == "table" then
      reason = failure.message or failure.reason
    end
    self:_refuse(type(reason) == "string" and reason or nil)
    if type(self._lastStaged) == "number" then
      self._actorIndex = self._lastStaged
    end
    self:_enterActorPrompt()
    return
  end
  self:_recordBattleLastUsed(choices, self._sealedBagPocket)
  self:_releaseAnsweredPrompt()
end

-- The shared answered tail: a request answered by anyone — the screen
-- menu or an external driver — drops its staged fragments and waits
-- for resolution the same way. Options stay cached for display until
-- the next delivery replaces them.
function BattleScreenState:_releaseAnsweredPrompt()
  self._sealedBagPocket = nil
  self._notice = nil
  self._request = nil
  self._staged = {}
  self._lastStaged = nil
  self._actorIndex = 1
  self._targetCandidates = nil
  self._pendingMoveId = nil
  self._mode = "awaiting_resolution"
  self:cancelPointerCapture()
end

-- Drops a prompt answered outside the screen menu: programmatic drivers
-- submit battle commands instead of navigating the menus, and the
-- answered request must release the prompt barrier the same way a local
-- submit does, or the runtime waits behind a prompt nobody can answer.
-- The poll is tri-state: only "closed" (or "open" under a different
-- identity, meaning the runtime already moved past this request)
-- proves an external answer. "unavailable" and raised polls mutate
-- nothing, and a failed or disposed screen never reconciles. Screens
-- without the poll keep their prompts.
function BattleScreenState:_reconcileExternallyAnsweredPrompt()
  local poll = self._openRequestPoll
  local request = self._request
  if poll == nil or request == nil or self._disposed or self._mode == "failed" then
    return
  end
  -- Ordinary menus report ready with their prompt open, so the advance
  -- that answers them also delivers the packet that replaces them; only
  -- readiness-holding prompts (the use-next offer and open children)
  -- can deadlock behind an external answer and need the poll.
  if self._mode ~= "use-next" and self._child == nil then
    return
  end
  local ok, state, open = pcall(poll)
  if not ok then
    return
  end
  if state == "open" then
    -- A malformed open identity proves nothing either: only a valid
    -- identity can show whether the runtime still holds this prompt.
    if type(open) ~= "table" or open.requestId == nil or open.epoch == nil or open.controller == nil then
      return
    end
    if
      open.requestId == request.requestId
      and open.epoch == request.epoch
      and open.controller == request.controller
    then
      return
    end
  elseif state ~= "closed" then
    -- Unavailable or unrecognised answers prove nothing about the
    -- prompt; it stays exactly as it was.
    return
  end
  self:_releaseAnsweredPrompt()
  if self._child ~= nil then
    self._subflows:closeChild()
    self._child = nil
  end
  self._armed = nil
end

-- A later entry of the open request can step back to the earlier one:
-- its Run slot reads CANCEL (BattleSystem_GetCancelRunDisplay) and Back
-- returns there.
---@return boolean
function BattleScreenState:_runCancels()
  return self._request ~= nil and self._actorIndex > 1
end

-- Returns command selection to the previous entry with its staged
-- fragment intact and editable; the request itself is kept.
function BattleScreenState:_stepBackActor()
  self._actorIndex = self._actorIndex - 1
  self._mode = "command"
  self:_restoreCommandSelection()
  self._notice = nil
  self:cancelPointerCapture()
end

---@return integer? own battle position of the acting entry, nil when undisplayed
function BattleScreenState:_actingPosition()
  local combatant = self:_actingCombatant()
  if combatant == nil then
    return nil
  end
  for _, battler in ipairs(self._timeline:battlers()) do
    if battler.combatant == combatant and type(battler.position) == "number" then
      return battler.position --[[@as integer]]
    end
  end
  return nil
end

-- Names the acting combatant behind per-battler cursor memory: the
-- native cursor position is saved per battler, not per screen.
---@return integer? acting combatant, nil without an open request
function BattleScreenState:_actingCombatant()
  if self._request == nil or type(self._request.actors) ~= "table" then
    return nil
  end
  local addressed = self._request.actors[self._actorIndex]
  if type(addressed) == "table" and type(addressed.combatant) == "number" then
    return addressed.combatant
  end
  return nil
end

-- Maps one ordinary command slot to the launch kind surface identity.
---@param slot string ordinary command slot behind the cursor cell
---@return string? offered surface identity, nil while the kind hides the slot
function BattleScreenState:_surfaceCommand(slot)
  local ids = self:_surfaceIds()
  for index, key in ipairs(SURFACE_LABEL_KEYS) do
    if key == slot then
      local id = ids[index]
      if type(id) == "string" and self:_isOfferedCommand(id) then
        return id
      end
      return nil
    end
  end
  return nil
end

-- Syncs the keypad cursor cell to one offered command identity without
-- saving: presses move the cell while only the accepted choice
-- remembers it, like the native touch/keypad split.
---@param id string offered command identity under syncing
function BattleScreenState:_syncCommandCursor(id)
  local ids = self:_surfaceIds()
  for index, offered in ipairs(ids) do
    if offered == id then
      local slot = SURFACE_LABEL_KEYS[index]
      local cell = slot ~= nil and COMMAND_SLOT_CELLS[slot] or nil
      if cell ~= nil then
        self._commandX, self._commandY = cell.x, cell.y
      end
      return
    end
  end
end

-- Restores the acting entry's remembered main-menu cursor: the saved
-- per-combatant cell while it still names an offered command, else the
-- first surface slot. Matches the native cursor save/restore behind
-- menu opens (battle_input.c cursor save/CheckCursorInput).
function BattleScreenState:_restoreCommandSelection()
  local combatant = self:_actingCombatant()
  local saved = combatant ~= nil and self._savedCommandCursor[combatant] or nil
  if type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number" then
    local row = COMMAND_GRID[saved.y + 1]
    local slot = row ~= nil and row[saved.x + 1] or nil
    local destination = type(slot) == "string" and self:_surfaceCommand(slot) or nil
    if destination ~= nil then
      self._commandX, self._commandY = saved.x, saved.y
      self._selection = destination
      return
    end
  end
  self._commandX, self._commandY = 0, 0
  self._selection = self:_defaultCommandSelection()
end

-- Restores the acting entry's remembered fight-menu cursor: the saved
-- per-combatant cell while its slot stays enabled, else the first
-- enabled slot. Matches the native move-cursor save/reset behind
-- fight-menu opens.
---@return string restored move selection
function BattleScreenState:_restoreMoveSelection()
  local combatant = self:_actingCombatant()
  local saved = combatant ~= nil and self._savedMoveCursor[combatant] or nil
  if type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number" then
    local slot = saved.y * 2 + saved.x
    for _, move in ipairs(self:_moves()) do
      if move.slot == slot and move.enabled == true then
        self._selection = "move:" .. tostring(slot)
        return self._selection
      end
    end
  end
  self._selection = self:_defaultMoveSelection()
  return self._selection
end

-- Picks the opening target cell for the projected candidates: the saved
-- per-combatant cell while its range still applies and the cell stays
-- enabled, else the native priority order (upper-left foe,
-- upper-right foe, lower-left ally, lower-right ally).
---@param candidates table<integer, table<string, unknown>>? projected target variants under selection
---@param rangeKey string? move range identity behind the open target choice
---@return string? first enabled control by native priority, nil without an enabled candidate
function BattleScreenState:_initialTargetSelection(candidates, rangeKey)
  if type(candidates) == "table" then
    local combatant = self:_actingCombatant()
    local saved = combatant ~= nil and self._savedTargetCursor[combatant] or nil
    if saved ~= nil and saved.range == rangeKey then
      for _, candidate in ipairs(candidates) do
        if type(candidate) == "table" and candidate.controlId == saved.id and candidate.enabled == true then
          return saved.id
        end
      end
    end
    local enabled = {}
    for _, candidate in ipairs(candidates) do
      if type(candidate) == "table" and type(candidate.controlId) == "string" and candidate.enabled == true then
        enabled[candidate.controlId] = true
      end
    end
    for _, id in ipairs(TARGET_PRIORITY) do
      if enabled[id] == true then
        return id
      end
    end
  end
  return nil
end

-- Opens the optional Shift prompt over the held foe arrival: the staged
-- question names the frozen incoming mon while Yes opens the party
-- picker and No answers stay. The kernel keeps owning the decision;
-- this mode only routes one epoch-bound reply per offer.
function BattleScreenState:_enterShiftPrompt()
  self._targetCandidates = nil
  self._targetRangeKey = nil
  self._pendingMoveId = nil
  self:cancelPointerCapture()
  self._notice = nil
  self._subflows:closeChild()
  self._child = nil
  self._selection = "yes"
  self._mode = "shift"
end

---@return table<string, unknown>? shift actor entry behind the held offer, nil without one
function BattleScreenState:_shiftActor()
  if self._options == nil or type(self._options.actors) ~= "table" then
    return nil
  end
  for _, actor in
    ipairs(self._options.actors --[[@as table<integer, unknown>]])
  do
    if
      type(actor) == "table" and (actor --[[@as table<string, unknown>]]).kind == "shift"
    then
      return actor --[[@as table<string, unknown>]]
    end
  end
  return nil
end

---@return string? staged Shift question naming the frozen arrival, nil outside the offer
function BattleScreenState:_shiftPrompt()
  if self._mode ~= "shift" then
    return nil
  end
  local actor = self:_shiftActor()
  if actor == nil then
    return nil
  end
  local preview = actor.preview --[[@as table<string, unknown>?]]
  if type(preview) ~= "table" then
    return nil
  end
  local classKey = preview.trainerClassKey
  local trainerName = preview.trainerName
  local incomingName = preview.incomingName
  if type(classKey) ~= "string" or classKey == "" then
    return nil
  end
  if type(trainerName) ~= "string" or trainerName == "" then
    return nil
  end
  if type(incomingName) ~= "string" or incomingName == "" then
    return nil
  end
  local className = stagedBattleText(self._manifest, "battle/trainer-class/" .. classKey, {})
  -- The offer scrolls its trainer line away before the question.
  return BattleStagedText.window(
    stagedBattleText(self._manifest, "battle/prompt/shift-offer", { className, trainerName, incomingName })
  )
end

---@return table<string, unknown>? staged source option labels behind the Shift prompt, nil outside the offer
function BattleScreenState:_shiftTwoOption()
  if self._mode ~= "shift" or self:_shiftActor() == nil then
    return nil
  end
  return self:_stagedTwoOption(
    "menu/switch-or-keep",
    "label/switch",
    "label/keep-battling-switch",
    "shift prompts require"
  )
end

-- Seals the provided empty stay fragment for the held offer: prompt
-- cancel, No, and party cancel all answer stay exactly once without a
-- second offer. A missing stay fragment fails the screen instead of
-- inventing a reply.
function BattleScreenState:_sealShiftStay()
  local actor = self:_shiftActor()
  local stay = nil
  if type(actor) == "table" and type(actor.choices) == "table" then
    for _, choice in
      ipairs(actor.choices --[[@as table<integer, unknown>]])
    do
      if
        type(choice) == "table" and (choice --[[@as table<string, unknown>]]).id == "shift:stay"
      then
        stay = (choice --[[@as table<string, unknown>]]).choice
        break
      end
    end
  end
  if type(stay) ~= "table" then
    self._mode = "failed"
    self._error = "the shift offer carries its stay fragment for launch " .. self._launchId
    return
  end
  if self._child ~= nil then
    self._subflows:closeChild()
    self._child = nil
  end
  self:_seal(copyValue(stay --[[@as table<string, unknown>]]))
end

-- Answers the Shift prompt from one semantic edge: Yes opens the
-- existing party picker in the shift purpose while anything else seals
-- the provided stay fragment.
---@param choice string yes-or-no answer behind the Shift prompt
function BattleScreenState:_activateShift(choice)
  if choice == "yes" then
    self:_openVoluntaryChild("party", "shift")
    return
  end
  self:_sealShiftStay()
end

-- Opens the learns asking question behind the staged Yes/No offer: No
-- answers through the provided no fragment like the retail B edge,
-- while Yes seals the matching yes fragment. The kernel keeps owning
-- the decision; this mode only routes one epoch-bound reply per ask.
function BattleScreenState:_enterConfirmPrompt()
  self._targetCandidates = nil
  self._targetRangeKey = nil
  self._pendingMoveId = nil
  self:cancelPointerCapture()
  self._notice = nil
  self._subflows:closeChild()
  self._child = nil
  self._selection = "yes"
  self._mode = "confirm"
end

---@return table<string, unknown>? learning actor behind the held ask, nil without one
function BattleScreenState:_confirmActor()
  local entry = self:_actorOptions()
  if type(entry) == "table" and entry.kind == "learn_move" then
    return entry --[[@as table<string, unknown>]]
  end
  return nil
end

---@return string? staged question behind the held learn ask, nil without one
function BattleScreenState:_confirmPrompt()
  if self._mode ~= "confirm" then
    return nil
  end
  local actor = self:_confirmActor()
  if actor == nil then
    return nil
  end
  if actor.stage == "ask_give_up" then
    return stagedBattleText(self._manifest, "battle/learn/prompt/give-up", {})
  end
  return stagedBattleText(self._manifest, "battle/learn/prompt/forget-another", {})
end

---@return table<string, unknown>? staged source option labels behind the held ask, nil without one
function BattleScreenState:_confirmTwoOption()
  if self._mode ~= "confirm" or self:_confirmActor() == nil then
    return nil
  end
  return self:_stagedTwoOption("menu/yes-no", "label/yes", "label/no", "learn asks require")
end

-- Seals the provided yes or no fragment for the held ask: prompt
-- cancel, No, and keyboard Back all answer no exactly once, matching
-- the retail Yes/No edge where backing out declines the question.
---@param answer string staged learn answer identity under sealing
function BattleScreenState:_sealConfirmAnswer(answer)
  local actor = self:_confirmActor()
  local fragment = nil
  if type(actor) == "table" and type(actor.choices) == "table" then
    for _, choice in
      ipairs(actor.choices --[[@as table<integer, unknown>]])
    do
      if
        type(choice) == "table" and (choice --[[@as table<string, unknown>]]).id == "learn:" .. answer
      then
        fragment = (choice --[[@as table<string, unknown>]]).choice
        break
      end
    end
  end
  if type(fragment) ~= "table" then
    self._mode = "failed"
    self._error = "the learn ask carries its " .. answer .. " fragment for launch " .. self._launchId
    return
  end
  self:_seal(copyValue(fragment --[[@as table<string, unknown>]]))
end

-- Answers the learn ask from one semantic edge: Yes seals the staged
-- yes fragment while anything else seals No.
---@param choice string yes-or-no answer behind the learn ask
function BattleScreenState:_activateConfirm(choice)
  if choice == "yes" then
    self:_sealConfirmAnswer("yes")
    return
  end
  self:_sealConfirmAnswer("no")
end

-- Opens the wild replacement offer over the first fainted entry: the
-- staged question asks whether to send the next mon while Yes opens the
-- party picker and No attempts escape. The kernel keeps owning the
-- decision; this mode only routes one epoch-bound reply per offer.
function BattleScreenState:_enterUseNextPrompt()
  self._targetCandidates = nil
  self._targetRangeKey = nil
  self._pendingMoveId = nil
  self:cancelPointerCapture()
  self._notice = nil
  self._subflows:closeChild()
  self._child = nil
  self._selection = "yes"
  self._mode = "use-next"
end

---@return table<string, unknown>? replacement actor behind the held wild offer, nil without one
function BattleScreenState:_useNextActor()
  if self._mode ~= "use-next" then
    local offered = self:_useNextOffered()
    if offered == nil then
      return nil
    end
    return offered.actor
  end
  local options = self._options
  if type(options) ~= "table" or type(options.actors) ~= "table" then
    return nil
  end
  for _, actor in ipairs(options.actors) do
    if
      type(actor) == "table" and (actor --[[@as table<string, unknown>]]).kind == "replacement"
    then
      return actor --[[@as table<string, unknown>]]
    end
  end
  return nil
end

-- The wild replacement offer is available only on the first acting entry
-- of a wild launch whose projected replacement carries an enabled flight
-- fragment (retail subscript_0231 asks once before any reserve enters;
-- the failed-escape retry carries no flight and goes straight to party).
-- Stepping back from a later entry keeps its staged switch without a
-- second ask.
---@return table<string, unknown>? run fragment behind the offer with its actor, nil when unavailable
function BattleScreenState:_useNextOffered()
  if self._kind ~= "wild" then
    return nil
  end
  if self._actorIndex ~= 1 then
    return nil
  end
  if type(self._staged) == "table" and next(self._staged) ~= nil then
    return nil
  end
  local entry = self:_actorOptions()
  if type(entry) ~= "table" or entry.kind ~= "replacement" then
    return nil
  end
  if type(entry.choices) ~= "table" then
    return nil
  end
  for _, choice in ipairs(entry.choices) do
    if
      type(choice) == "table"
      and (choice --[[@as table<string, unknown>]]).role == "run"
      and (choice --[[@as table<string, unknown>]]).enabled == true
    then
      return {
        actor = entry,
        choice = (choice --[[@as table<string, unknown>]]).choice,
      }
    end
  end
  return nil
end

---@return string? staged wild replacement question, nil outside the offer
function BattleScreenState:_useNextPrompt()
  if self._mode ~= "use-next" then
    return nil
  end
  if self:_useNextActor() == nil then
    return nil
  end
  return stagedBattleText(self._manifest, "battle/prompt/use-next", {})
end

---@return table<string, unknown>? staged source option labels behind the wild offer, nil outside the offer
function BattleScreenState:_useNextTwoOption()
  if self._mode ~= "use-next" or self:_useNextActor() == nil then
    return nil
  end
  return self:_stagedTwoOption("menu/switch-or-flee", "label/use-next-mon", "label/flee", "use-next prompts require")
end

-- Stages the source option labels of one menu route through the staged
-- menu catalog. Each offer answers with the retail words of its own
-- BattleInput template (switch-or-flee / switch-or-keep), never the
-- generic Yes/No pair.
---@param routeKey string staged source menu route owning the option text
---@param topKey string semantic label entry of the top option
---@param bottomKey string semantic label entry of the bottom option
---@param context string owner prefix for assertion messages
---@return table<string, unknown> staged two-option view
function BattleScreenState:_stagedTwoOption(routeKey, topKey, bottomKey, context)
  local menus = assert(self._manifest.menus, context .. " the staged menu catalog") --[[@as table<string, unknown>]]
  local routes = assert(menus.routes, context .. " staged source routes") --[[@as table<string, unknown>]]
  local route = assert(routes[routeKey], context .. " the source " .. routeKey .. " route") --[[@as table<string, unknown>]]
  local selected = {}
  for _, key in
    ipairs(route.messageEntries --[[@as table<integer, string>]])
  do
    selected[key] = true
  end
  assert(selected[topKey] == true and selected[bottomKey] == true, "the selected text set stages both source labels")
  local messages = assert(self._manifest.messages, context .. " staged message entries") --[[@as table<string, unknown>]]
  local entries = assert(messages.entries, context .. " semantic message entries") --[[@as table<string, table<string, unknown>>]]
  local topRecord = assert(entries[topKey], "the top source option has a staged label")
  local bottomRecord = assert(entries[bottomKey], "the bottom source option has a staged label")
  return {
    route = routeKey,
    top = menuLabelText(topRecord.tokens --[[@as table<integer, table<string, unknown>>]]),
    bottom = menuLabelText(bottomRecord.tokens --[[@as table<integer, table<string, unknown>>]]),
  }
end

-- Answers the wild replacement offer from one semantic edge: Yes opens
-- the party picker for the fainted entry while No seals flight for every
-- addressed replacement entry at once (one escape attempt settles the
-- batch; a failure re-opens switch-only without a second ask).
---@param choice string yes-or-no answer behind the wild offer
function BattleScreenState:_activateUseNext(choice)
  if choice == "yes" then
    self:_openUseNextParty()
    return
  end
  self:_sealUseNextNo()
end

-- Opens the party picker for the fainted entry behind a Yes answer,
-- mirroring the forced replacement child without cancellation on the
-- first entry.
function BattleScreenState:_openUseNextParty()
  local intent = self:_childIntent("party", "replacement", false)
  if intent == nil then
    self._mode = "failed"
    self._error = "the battle screen mirrors its request"
    self._child = nil
    return
  end
  intent.cancellable = self._actorIndex > 1
  local ok, failure = self._subflows:open(intent)
  if not ok then
    self._mode = "failed"
    self._error = type(failure) == "string" and failure
      or "the requested child failed to open for launch " .. self._launchId
    self._child = nil
    return
  end
  local request = assert(self._request, "forced children answer the open request")
  self._child = {
    kind = "party",
    cancellable = intent.cancellable == true,
    purpose = "replacement",
    requestId = request.requestId,
  }
  self._selection = nil
  self._mode = "child"
end

-- Seals flight for every addressed replacement entry behind a No answer:
-- each entry answers with its own projected run fragment so one reply
-- carries the single escape attempt. A missing run fragment fails the
-- screen instead of inventing a reply.
function BattleScreenState:_sealUseNextNo()
  local request = assert(self._request, "wild offers answer the open request")
  local actors = assert(request.actors, "the open request addresses its actors")
  local options = assert(self._options, "wild offers mirror the open request")
  local optionActors = assert(options.actors, "the open options address their actors")
  if self._child ~= nil then
    self._subflows:closeChild()
    self._child = nil
  end
  for index, addressed in ipairs(actors) do
    local entry = optionActors[index]
    local run = nil
    if type(entry) == "table" and type(entry.choices) == "table" then
      for _, choice in ipairs(entry.choices) do
        if
          type(choice) == "table"
          and (choice --[[@as table<string, unknown>]]).role == "run"
          and (choice --[[@as table<string, unknown>]]).enabled == true
        then
          run = (choice --[[@as table<string, unknown>]]).choice
          break
        end
      end
    end
    if type(run) ~= "table" then
      self._mode = "failed"
      self._error = "the wild offer carries its run fragment for launch " .. self._launchId
      return
    end
    local fragment = copyValue(run --[[@as table<string, unknown>]])
    local actor = assert(fragment.actor, "staged fragments address their entry")
    assert(
      actor.combatant == addressed.combatant and actor.activation == addressed.activation,
      "staged fragments answer the acting entry"
    )
    self._staged[index] = fragment
  end
  self._lastStaged = #actors
  self._notice = nil
  self:_submitStaged()
end

-- Moves the prompt to the acting entry: command selection for ordinary
-- turns, the Shift question for held foe arrivals, or the forced child
-- for replacement and learning decisions.
function BattleScreenState:_enterActorPrompt()
  self._targetCandidates = nil
  self._targetRangeKey = nil
  self._pendingMoveId = nil
  self:cancelPointerCapture()
  self._notice = nil
  local mode = self:_modeForOptions(self._options)
  if mode == "shift" then
    self:_enterShiftPrompt()
    return
  end
  if mode == "confirm" then
    self:_enterConfirmPrompt()
    return
  end
  if mode ~= "child" then
    self._subflows:closeChild()
    self._mode = "command"
    self:_restoreCommandSelection()
    -- The main menu slides in only while its battler's
    -- opponent->mainMenuShown is clear; later prompts open in place.
    local position = self:_actingPosition()
    if position ~= nil and self._mainMenuShown[position] then
      self._menuRevealStep = 4
      self._menuGateTicks = 1
    else
      if position ~= nil then
        self._mainMenuShown[position] = true
      end
      self._menuRevealStep = 0
      self._menuGateTicks = 5
      -- BattleInput_InitMenuSlideIn voices SLIDEIN as it starts the slide.
      self._battleAudio:playEffect(BattleAudio.SINK_SOUNDS.slide)
    end
    self._child = nil
    return
  end
  local kind = "learn"
  local purpose = "learn"
  if type(self._options) == "table" and type(self._options.actors) == "table" then
    for _, actor in ipairs(self._options.actors) do
      if type(actor) == "table" and actor.kind == "replacement" then
        kind = "party"
        purpose = "replacement"
      end
    end
  end
  if purpose == "replacement" and self:_useNextOffered() ~= nil then
    self:_enterUseNextPrompt()
    return
  end
  local intent = self:_childIntent(kind, purpose, false)
  if intent == nil then
    self._mode = "failed"
    self._error = "the battle screen mirrors its request"
    self._child = nil
    return
  end
  -- A later forced entry may step back to an earlier one, so only the
  -- first entry opens without cancellation.
  intent.cancellable = kind == "party" and purpose == "replacement" and self._actorIndex > 1
  local ok, failure = self._subflows:open(intent)
  if not ok then
    self._mode = "failed"
    self._error = type(failure) == "string" and failure
      or "the requested child failed to open for launch " .. self._launchId
    self._child = nil
    return
  end
  local request = assert(self._request, "forced children answer the open request")
  self._child =
    { kind = kind, cancellable = intent.cancellable == true, purpose = purpose, requestId = request.requestId }
  self._selection = nil
  self._mode = "child"
end

-- Builds the child intent for the acting entry of the mirrored open
-- request: battle-owned snapshots and exactly the acting entry's
-- projected options travel with the launch and request identity so every
-- child result binds back to this decision. Fragments already staged for
-- sibling entries mask their exact resources locally: an already staged
-- reserve or a spent single-stock serving stays unavailable to later
-- entries without reimplementing kernel legality, which still judges the
-- final batch.
---@param kind string child kind under opening
---@param purpose string selection purpose under opening
---@param cancellable boolean cancel permission under opening
---@return table<string, unknown>? child intent, nil without an open request
function BattleScreenState:_childIntent(kind, purpose, cancellable)
  if self._request == nil or self._options == nil then
    return nil
  end
  local entry = self:_actorOptions()
  if entry == nil then
    return nil
  end
  local narrowed = copyValue(entry) --[[@as table<string, unknown>]]
  self:_maskStagedResources(narrowed)
  local options = {
    requestId = self._options.requestId,
    epoch = self._options.epoch,
    controller = self._options.controller,
    kind = self._options.kind,
    actors = { narrowed },
  } --[[@as table<string, unknown>]]
  local intent = {
    kind = kind,
    purpose = purpose,
    launchId = self._launchId,
    requestId = self._request.requestId,
    epoch = self._request.epoch,
    controller = self._request.controller,
    cancellable = cancellable,
    request = copyValue(self._request),
    options = options,
    party = copyValue(self._partySnapshot or {}),
    inventory = copyValue(self._inventorySnapshot or {}),
  } --[[@as table<string, unknown>]]
  -- The saved-bag slot order rides the bag intent beside its stock so
  -- the browser lists in bag order, never catalog order.
  if kind == "bag" and type(self._bagSlotOrder) == "table" then
    intent.slotOrder = copyValue(self._bagSlotOrder)
  end
  if kind == "bag" then
    local lastUsed = self:_bagLastUsed()
    if lastUsed ~= nil then
      intent.lastUsed = lastUsed
    end
    -- The retail cursor rides the bag intent beside the stock: the
    -- browser reopens on its saved pocket, pages, and cells
    -- (battle_bag_menu.c Create over BagCursor_Battle_*).
    local remembered = self:_battleCursorSnapshot()
    if remembered ~= nil then
      intent.battleCursor = remembered
    end
    -- The trainer-escape refusal names the player (battle_bag_menu.c
    -- BufferPlayersName for msg bank 0040 id 37); the intent carries the
    -- retained trainer name beside the stock so the message resolves.
    if type(self._lastPlayerName) == "string" and self._lastPlayerName ~= "" then
      intent.playerName = self._lastPlayerName
    end
    -- The catching-tutorial marker rides the bag intent beside the
    -- last-used shortcut: the browser auto-plays behind the tutorial
    -- finger instead of taking input (battle_bag_menu.c RunTutorial).
    if self._tutorial == true then
      intent.isTutorial = true
    end
  end
  return intent
end

-- Reads the runtime battle-bag cursor for the next bag intent: the
-- last sealed pocket with each pocket's page and cell. A missing cursor
-- reader opens the bag cleared.
---@return BagBattleCursor? battle cursor snapshot, nil without a cursor reader
function BattleScreenState:_battleCursorSnapshot()
  local cursor = self._bagCursor --[[@as table<string, unknown>?]]
  if type(cursor) ~= "table" then
    return nil
  end
  local read = cursor.battleCursor --[[@as fun(self: table<string, unknown>): table?]]
  if type(read) ~= "function" then
    return nil
  end
  local snapshot = read(cursor)
  if type(snapshot) ~= "table" then
    return nil
  end
  return snapshot
end

-- Stores the sealed browser exit cursor for the next opening (retail
-- BattleBagMenu_Exit writes cursor state only when an item was
-- chosen): cancelling the browser stores nothing.
---@param snapshot unknown sealed cursor snapshot under storing
function BattleScreenState:_writeBattleCursor(snapshot)
  if type(snapshot) ~= "table" then
    return
  end
  local cursor = self._bagCursor --[[@as table<string, unknown>?]]
  if type(cursor) ~= "table" then
    return
  end
  local record = cursor.setBattleCursor --[[@as fun(self: table<string, unknown>, snapshot: table)?]]
  if type(record) ~= "function" then
    return
  end
  record(cursor, snapshot --[[@as table]])
end

-- Reads the bag last-used shortcut for the next bag intent: the
-- cursor-recorded item with the pocket it was consumed from, falling
-- back to its first battle pocket, validated by the browser against
-- live stock on open. Anything unrecorded or pocketless leaves the
-- shortcut disabled.
---@return table<string, unknown>? last-used item and battle pocket for the intent
function BattleScreenState:_bagLastUsed()
  local cursor = self._bagCursor --[[@as table<string, unknown>?]]
  if type(cursor) ~= "table" then
    return nil
  end
  local read = cursor.battleLastUsedItem --[[@as fun(self: table<string, unknown>): string?]]
  if type(read) ~= "function" then
    return nil
  end
  local item = read(cursor)
  if type(item) ~= "string" or item == "" then
    return nil
  end
  local pocket = nil
  local readPocket = cursor.battleLastUsedPocket --[[@as fun(self: table<string, unknown>): integer?]]
  if type(readPocket) == "function" then
    local stored = readPocket(cursor)
    if type(stored) == "number" and stored % 1 == 0 and stored >= 0 and stored <= 3 then
      pocket = stored
    end
  end
  if pocket == nil then
    pocket = lastUsedPocket(self, item)
  end
  if pocket == nil then
    return nil
  end
  return { item = item, pocket = pocket }
end

---@param entry table<string, unknown> acting entry options under masking
function BattleScreenState:_maskStagedResources(entry)
  local stagedReplacements = {}
  local stagedItems = {}
  for index, fragment in pairs(self._staged) do
    if index ~= self._actorIndex and type(fragment) == "table" then
      local payload = fragment.payload --[[@as table<string, unknown>?]]
      if fragment.kind == "switch" and type(payload) == "table" and type(payload.replacement) == "number" then
        stagedReplacements[payload.replacement] = true
      elseif fragment.kind == "item" and type(payload) == "table" and type(payload.item) == "string" then
        stagedItems[payload.item] = (stagedItems[payload.item] or 0) + 1
      end
    end
  end
  if next(stagedReplacements) == nil and next(stagedItems) == nil then
    return
  end
  local stock = {}
  if type(self._inventorySnapshot) == "table" then
    for key, quantity in pairs(self._inventorySnapshot) do
      if type(key) == "string" and type(quantity) == "number" then
        stock[key] = quantity --[[@as integer]]
      end
    end
  end
  if type(entry.choices) ~= "table" then
    return
  end
  for _, choice in ipairs(entry.choices) do
    if type(choice) == "table" and choice.enabled == true and type(choice.choice) == "table" then
      local fragment = choice.choice --[[@as table<string, unknown>]]
      local payload = fragment.payload --[[@as table<string, unknown>?]]
      if type(payload) == "table" then
        if
          fragment.kind == "switch"
          and type(payload.replacement) == "number"
          and stagedReplacements[payload.replacement] == true
        then
          choice.enabled = false
          choice.reason = "reserved"
        elseif
          fragment.kind == "item"
          and type(payload.item) == "string"
          and (stock[payload.item] or 0) - (stagedItems[payload.item] or 0) < 1
        then
          choice.enabled = false
          choice.reason = "reserved"
        end
      end
    end
  end
end

-- Opens a voluntary child over the open command decision. A child that
-- cannot open keeps the command request with a visible refusal instead
-- of a half-open selection.
---@param kind string child kind under opening
---@param purpose string selection purpose under opening
function BattleScreenState:_openVoluntaryChild(kind, purpose)
  local intent = self:_childIntent(kind, purpose, true)
  if intent == nil then
    return
  end
  local ok, failure = self._subflows:open(intent)
  if not ok then
    self:_refuse(type(failure) == "string" and failure or nil)
    return
  end
  self._child = { kind = kind, cancellable = true, purpose = purpose, requestId = intent.requestId }
  self._mode = "child"
  self._notice = nil
end

---@return table<string, unknown>? enabled native struggle option when it is the only usable move, nil otherwise
function BattleScreenState:_struggleOnlyOption()
  local entry = self:_actorOptions()
  if type(entry) ~= "table" or type(entry.choices) ~= "table" then
    return nil
  end
  local struggle = nil
  for _, choice in ipairs(entry.choices) do
    if type(choice) == "table" and choice.role == "move" and type(choice.id) == "string" then
      if choice.id == "move:struggle" then
        if choice.enabled == true then
          struggle = choice
        end
      elseif choice.enabled == true then
        return nil
      end
    end
  end
  return struggle
end

---@return boolean usable true while some move choice stays enabled
---@return string? reason first kernel refusal in slot order with struggle last, nil while usable or reasonless
function BattleScreenState:_usableMove()
  local entry = self:_actorOptions()
  local reasons = {} ---@type table<integer, string>
  local struggleReason = nil
  local usable = false
  if type(entry) == "table" and type(entry.choices) == "table" then
    for _, choice in ipairs(entry.choices) do
      if type(choice) == "table" and choice.role == "move" and type(choice.id) == "string" then
        if choice.enabled == true then
          usable = true
        else
          local reason = (type(choice.reason) == "string" and choice.reason ~= "") and choice.reason or nil
          local slot = tonumber((choice.id --[[@as string]]):match("^move:(%d+)$") or "")
          if slot ~= nil then
            if reason ~= nil and reasons[slot] == nil then
              reasons[slot] = reason
            end
          elseif choice.id == "move:struggle" and reason ~= nil and struggleReason == nil then
            struggleReason = reason
          end
        end
      end
    end
  end
  local firstReason = struggleReason
  for slot = 0, 3 do
    if reasons[slot] ~= nil then
      firstReason = reasons[slot]
      break
    end
  end
  return usable, firstReason
end

---@param id string command identity under activation
function BattleScreenState:_activateCommand(id)
  -- Commands outside the launch kind surface never act: pointer or
  -- key input naming a phantom identity refuses instead of sealing an
  -- unoffered choice.
  if not self:_isOfferedCommand(id) then
    self:_refuse(nil)
    return
  end
  self:_playDecideFeedback()
  -- The accepted choice remembers its cursor cell per battler, like
  -- the native cursor save behind touch and keypad confirms.
  self:_syncCommandCursor(id)
  local combatant = self:_actingCombatant()
  if combatant ~= nil then
    self._savedCommandCursor[combatant] = { x = self._commandX, y = self._commandY }
  end
  if id == "fight" then
    local struggle = self:_struggleOnlyOption()
    if struggle ~= nil then
      self:_submitMove(struggle)
      return
    end
    -- With no usable move Fight refuses with the kernel reason
    -- instead of opening a dead move list.
    local usable, reason = self:_usableMove()
    if not usable then
      self:_refuse(reason)
      return
    end
    self._mode = "moves"
    self:_restoreMoveSelection()
    self._menuRevealStep = 4
    self._menuGateTicks = 1
    self._notice = nil
  elseif id == "bag" then
    -- Frontier facilities and link battles refuse bag items natively
    -- with msg_0197_00593 (battle_input.c BATTLE_INPUT_BAG with
    -- BATTLE_TYPE_FRONTIER|BATTLE_TYPE_LINK prints via
    -- EmitPrintSelectionMessage) instead of opening a usable bag.
    if self._kind == "frontier" or self._kind == "link" then
      self:_refuse(resolveBattleText(self, "battle/narration/item-could-not-be-used", {}))
      return
    end
    self:_openVoluntaryChild("bag", "bag")
  elseif id == "pokemon" then
    self:_openVoluntaryChild("party", "switch")
  elseif id == "run" and self:_runCancels() then
    self:_stepBackActor()
  elseif id == "run" then
    local fragment = self:_fragmentFor("run")
    if fragment == nil and self._kind == "trainer" then
      -- battle_controller_player.c SSI_STATE_11: a non-link trainer
      -- battle prints msg_0197_00793 and returns to command selection.
      self:_refuse(resolveBattleText(self, "battle/narration/no-running-from-trainer", {}))
    elseif fragment == nil then
      self:_refuse(self:_runRefusalText())
    else
      self:_seal(fragment)
    end
  elseif id == "safari-ball" or id == "pal-park-ball" or id == "bug-contest-ball" then
    self:_sealSpecialAction("ball")
  elseif id == "safari-bait" then
    self:_sealSpecialAction("bait")
  elseif id == "safari-mud" then
    self:_sealSpecialAction("mud")
  end
end

---@param role string kernel choice role under refusal lookup
---@return string? kernel refusal reason for the role, nil when unoffered
function BattleScreenState:_roleReason(role)
  local entry = self:_actorOptions()
  if type(entry) == "table" and type(entry.choices) == "table" then
    for _, choice in ipairs(entry.choices) do
      if type(choice) == "table" and choice.role == role and type(choice.reason) == "string" then
        return choice.reason --[[@as string]]
      end
    end
  end
  return nil
end

---@return string? kernel refusal reason for flight, nil when flight is legal
function BattleScreenState:_runReason()
  return self:_roleReason("run")
end

-- battle_util.c::CantEscape selection messages: a trapping ability names
-- its holder and ability (msg_0197_00039 for the player's side, 00040 for
-- the wild side), and Bind, Mean Look, or Ingrain print msg_0197_00794.
---@return string? refusal notice, or the kernel reason for other refusals
function BattleScreenState:_runRefusalText()
  local option = nil
  local entry = self:_actorOptions()
  if type(entry) == "table" and type(entry.choices) == "table" then
    for _, choice in ipairs(entry.choices) do
      if type(choice) == "table" and choice.role == "run" then
        option = choice
      end
    end
  end
  if option == nil then
    return nil
  end
  if option.reason == "trapped" then
    return resolveBattleText(self, "battle/narration/cant-escape", {})
  end
  if option.reason ~= "ability_trap" then
    return option.reason --[[@as string?]]
  end
  local trapper = nil
  for _, battler in ipairs(self._timeline:battlers()) do
    if battler.combatant == option.trapper then
      trapper = battler
    end
  end
  assert(trapper ~= nil and type(trapper.name) == "string", "a trapping ability names its live holder")
  local ability = assert(self._monCatalog, "trapping abilities resolve through the mon catalog"):ability(
    option.ability --[[@as string]]
  )
  assert(type(ability.name) == "string", "trapping abilities carry a localized name")
  local key = trapper.side == 1 and "battle/narration/ability-prevents-escape"
    or "battle/narration/wild-ability-prevents-escape"
  return resolveBattleText(self, key, { trapper.name, ability.name })
end

-- The stocked special ball behind each special-kind ball command:
-- the session offers it as an ordinary item fragment under its item
-- key, never under a dedicated role.
local SPECIAL_BALL_ITEM = {
  safari = "SAFARI_BALL",
  ["pal-park"] = "PARK_BALL",
  ["bug-contest"] = "SPORT_BALL",
}

---@param itemKey string stocked item key under lookup
---@return table<string, unknown>? enabled item fragment for the key, nil when unoffered or refused
function BattleScreenState:_itemFragmentFor(itemKey)
  local entry = self:_actorOptions()
  if type(entry) ~= "table" or type(entry.choices) ~= "table" then
    return nil
  end
  for _, choice in ipairs(entry.choices) do
    local display = type(choice) == "table" and choice.display or nil
    if
      type(choice) == "table"
      and choice.role == "item"
      and choice.enabled == true
      and type(display) == "table"
      and display.item == itemKey
    then
      return choice.choice --[[@as table<string, unknown>]]
    end
  end
  return nil
end

---@param itemKey string stocked item key under lookup
---@return string? kernel refusal reason for the key, nil when unoffered
function BattleScreenState:_itemReason(itemKey)
  local entry = self:_actorOptions()
  if type(entry) ~= "table" or type(entry.choices) ~= "table" then
    return nil
  end
  for _, choice in ipairs(entry.choices) do
    local display = type(choice) == "table" and choice.display or nil
    if
      type(choice) == "table"
      and choice.role == "item"
      and type(display) == "table"
      and display.item == itemKey
      and type(choice.reason) == "string"
    then
      return choice.reason --[[@as string]]
    end
  end
  return nil
end

-- Seals one special-context action through the kernel's matching offer
-- when the open request offers it; without an offered fragment the
-- command refuses instead of inventing a choice. The command surface
-- names bait and mud; the kernel offers them as the throw_bait and
-- throw_rock confirm actions, and offers the ball as the stocked
-- special-ball item fragment.
---@param role string special action role (ball, bait, or mud)
function BattleScreenState:_sealSpecialAction(role)
  if role == "ball" then
    local itemKey = SPECIAL_BALL_ITEM[self._kind]
    if itemKey ~= nil then
      local fragment = self:_itemFragmentFor(itemKey)
      if fragment ~= nil then
        self:_seal(fragment)
        return
      end
      self:_refuse(self:_itemReason(itemKey))
      return
    end
  end
  local kernelRole = role == "bait" and "throw_bait" or role == "mud" and "throw_rock" or role
  local fragment = self:_fragmentFor(kernelRole)
  if fragment ~= nil then
    self:_seal(fragment)
    return
  end
  self:_refuse(self:_roleReason(kernelRole))
end

---@return string first enabled move selection, falling back to the first slot
function BattleScreenState:_defaultMoveSelection()
  for _, move in ipairs(self:_moves()) do
    if move.enabled == true and type(move.slot) == "number" and move.slot < 4 then
      return "move:" .. tostring(move.slot)
    end
  end
  return "move:0"
end

---@param id string move control identity under activation
function BattleScreenState:_activateMove(id)
  if id == "cancel" then
    self._mode = "command"
    self:_restoreCommandSelection()
    self._notice = nil
    self:_playCancelFeedback()
    return
  end
  local entry = self:_moveEntry(id)
  if entry == nil or entry.enabled ~= true then
    local reason = (entry ~= nil and type(entry.reason) == "string") and entry.reason or "empty"
    self:_refuse(reason --[[@as string]])
    return
  end
  -- A matched release seals the tapped slot exactly like semantic
  -- confirm, focused or not (BattleInput_TouchCallback_FightMenu).
  self._selection = id
  self:_playDecideFeedback()
  self:_submitMove(entry)
end

---@param id string target control identity under activation
---@return table<string, unknown>? projected target variant, nil when absent
function BattleScreenState:_targetVariant(id)
  if self._targetCandidates == nil then
    return nil
  end
  for _, candidate in ipairs(self._targetCandidates) do
    if type(candidate) == "table" and candidate.controlId == id then
      return candidate
    end
  end
  return nil
end

-- The buttons one target press lowers together: every hit button whose
-- mon stands for a grouped target type, the pressed one alone otherwise
-- (Task_TargetMenuButtonFeedback over BattleInput_GetMonsHitBySelectedTarget).
---@param press { scope: unknown, id: unknown } pressed control under projection
---@return string[]? grouped target controls in button order, nil for a lone press
function BattleScreenState:_pressGroup(press)
  if press.scope ~= "target" or self._targetGroup == nil or self._targetCandidates == nil then
    return nil
  end
  local pressed = self:_targetVariant(press.id --[[@as string]])
  if pressed == nil or pressed.enabled ~= true then
    return nil
  end
  local standing = {} ---@type table<string, true>
  for _, candidate in ipairs(self._targetCandidates) do
    if candidate.exists == true and type(candidate.controlId) == "string" then
      standing[candidate.controlId] = true
    end
  end
  local group = {} ---@type string[]
  for index = 0, 3 do
    local controlId = "target:" .. tostring(index)
    if standing[controlId] then
      group[#group + 1] = controlId
    end
  end
  return group
end

-- Emits one optional host pulse for an explicit user-initiated target
-- outcome: an accepted confirmation or a successful Back accepts, a
-- refused activation rejects. Automatic selections seal elsewhere and
-- never pass through this seam; nothing here alters the sealed choice.
---@param kind string effect kind under emission
---@param armed table<string, unknown>? pressed control behind the release
---@param source string? semantic physical source under emission
function BattleScreenState:_emitTargetHaptic(kind, armed, source)
  local feedback = self._hapticFeedback
  if type(feedback) ~= "function" then
    return
  end
  local origin = source
  if type(armed) == "table" and type(armed.pointerId) == "string" then
    local pointerId = armed.pointerId --[[@as string]]
    if pointerId:sub(1, 6) == "touch:" then
      origin = "touch"
    elseif pointerId:sub(1, 6) == "mouse:" then
      origin = "pointer"
    end
  end
  pcall(feedback, kind, origin)
end

---@param id string target control identity under activation
---@param armed table<string, unknown>? pressed control behind the release
---@param source string? semantic physical source under activation
function BattleScreenState:_activateTarget(id, armed, source)
  local _ = armed
  if id == "cancel" then
    self._targetCandidates = nil
    self._lastTargetSelection = nil
    self._targetGroup = nil
    self._targetMenu = nil
    self._targetRangeKey = nil
    self:_playCancelFeedback()
    if self._pendingMoveId == "move:struggle" then
      self._pendingMoveId = nil
      self._mode = "command"
      self:_restoreCommandSelection()
    else
      self._mode = "moves"
      if self._pendingMoveId ~= nil then
        self._selection = self._pendingMoveId
        self._pendingMoveId = nil
      end
    end
    self._notice = nil
    self:cancelPointerCapture()
    self:_emitTargetHaptic("accept", armed, source)
    return
  end
  local candidate = self:_targetVariant(id)
  if candidate == nil or candidate.enabled ~= true then
    local reason = (candidate ~= nil and type(candidate.reason) == "string") and candidate.reason or nil
    self:_refuse(reason)
    self:_emitTargetHaptic("reject", armed, source)
    return
  end
  self._targetCandidates = nil
  self._lastTargetSelection = nil
  self._targetGroup = nil
  self._targetMenu = nil
  -- The sealed target remembers its cell beside its move range, like
  -- the native target-cursor save behind the accepted choice.
  local combatant = self:_actingCombatant()
  if combatant ~= nil and self._targetRangeKey ~= nil then
    self._savedTargetCursor[combatant] = { id = id, range = self._targetRangeKey }
  end
  self._targetRangeKey = nil
  self._pendingMoveId = nil
  self:_playDecideFeedback()
  self:_seal(copyValue(candidate.choice) --[[@as table<string, unknown>]])
  self:_emitTargetHaptic("accept", armed, source)
end

---@param control table<string, unknown> sealed control under dispatch
---@param armed table<string, unknown>? pressed control behind the release
function BattleScreenState:_sealControl(control, armed)
  if self._mode == "command" then
    self:_activateCommand(control.id --[[@as string]])
  elseif self._mode == "moves" then
    self:_activateMove(control.id --[[@as string]])
  elseif self._mode == "target" then
    self:_activateTarget(control.id --[[@as string]], armed)
  end
end

---@param scope string selected menu scope
---@param id string selected source control identity
---@param armed table<string, unknown>? pointer press state under activation
function BattleScreenState:_startButtonFeedback(scope, id, armed)
  local regions = BattleMenuRegions.forLayout(scope)
  if regions == nil then
    return
  end
  local known = false
  for _, region in ipairs(regions) do
    if region.id == id then
      known = true
      break
    end
  end
  if not known then
    return
  end
  if scope == "command" then
    -- Pointer regions name ordinary slots while special kinds relabel
    -- the same four-slot topology: the feedback arms the resolved
    -- surface identity exactly like the press path.
    local offered = self:_isOfferedCommand(id) and id or self:_surfaceCommand(id)
    if offered == nil then
      self:_refuse(nil)
      return
    end
    id = offered
  elseif scope == "moves" and id ~= "cancel" then
    local entry = self:_moveEntry(id)
    if entry == nil or entry.enabled ~= true then
      local reason = (entry ~= nil and type(entry.reason) == "string") and entry.reason or "empty"
      self:_refuse(reason --[[@as string]])
      return
    end
  elseif scope == "target" and id ~= "cancel" then
    local candidate = self:_targetVariant(id)
    if candidate == nil or candidate.enabled ~= true then
      self:_refuse(candidate ~= nil and candidate.reason or nil)
      return
    end
  end
  self._buttonFeedback = {
    scope = scope,
    id = id,
    ticks = 0,
    armed = armed,
  }
end

-- The held press supplies the down frame; release recovers through one
-- source pixel, settles at rest, then activates.
function BattleScreenState:_advanceButtonFeedback()
  local feedback = self._buttonFeedback
  if feedback == nil then
    return
  end
  feedback.ticks = feedback.ticks + 1
  if feedback.ticks < 3 then
    return
  end
  self._buttonFeedback = nil
  self:_sealControl({ id = feedback.id }, feedback.armed)
end

-- Checks one staged child result against the mirrored open request.
-- Only the current launch, request, epoch, and controller seal.
---@param identity table<string, unknown> staged result or reply identity under validation
---@return boolean current true for the mirrored open request
function BattleScreenState:_childIdentityMatches(identity)
  if self._request == nil then
    return false
  end
  if type(identity.launchId) == "string" and identity.launchId ~= self._launchId then
    return false
  end
  return identity.requestId == self._request.requestId
    and identity.epoch == self._request.epoch
    and identity.controller == self._request.controller
end

-- Collects one staged child result: a bound choice seals through the
-- accepted-choice boundary, a permitted cancellation returns to the
-- mirrored request, and a stale identity discards without sealing. A
-- refused seal keeps the child open for another selection.
-- Polls the open registration card after the parent timeline: a card
-- failure fails the screen exactly once, completion releases the readiness hold, and the active
-- card steps on accepted time. Never replays the creating edge into the
-- card and never advances battle choices behind it. A completed card is
-- released at once like the retail popup delete: keeping it would paint
-- its frozen black cover over the nickname prompt and swallow every input
-- edge meant for the open capture-nickname completion. The completed card
-- keeps its frozen departure end state under its terminal cover until the
-- capture-nickname completion opens and disposes it, so the swap is atomic
-- with no battle-UI flash in between.
---@param dt number accepted presentation seconds
---@param sourceTicks integer source ticks the parent timeline advanced on this update
function BattleScreenState:_pollRegistrationChild(dt, sourceTicks)
  local child = self._registrationChild --[[@as table<string, unknown>?]]
  if child == nil then
    return
  end
  local statusOf = child.status --[[@as fun(self: table<string, unknown>)?]]
  local stepChild = child.updateFixed --[[@as fun(self: table<string, unknown>, dt: number)?]]
  if type(statusOf) ~= "function" or type(stepChild) ~= "function" then
    self._mode = "failed"
    self._error = "battle registration failed for launch " .. self._launchId .. ": missing card operations"
    return
  end
  local okStatus, status = pcall(statusOf, child)
  if not okStatus or type(status) ~= "table" then
    self._mode = "failed"
    self._error = "battle registration failed for launch " .. self._launchId .. ": " .. tostring(status)
    return
  end
  if type(status.error) == "string" then
    self._mode = "failed"
    self._error = "battle registration failed for launch " .. self._launchId .. ": " .. status.error
    return
  end
  if status.complete == true then
    if self._registrationComplete ~= true then
      self._registrationComplete = true
    end
    -- Keeps the frozen terminal cover for the nickname handoff; the
    -- capture-nickname open disposes it atomically.
    return
  end
  -- The outgoing battle fade runs after the borrowed announcement settles
  -- and before the popup publishes: while the card still waits on its
  -- announcement text with the cue settled, hold the card and step the
  -- real scene fade toward black with the native palette cadence
  -- (wait 1, step 2) instead of snapping it. The card fade-in starts
  -- from black once the scene reaches it.
  local phase = type(status.phase) == "string" and status.phase or ""
  local fade = self._cardFade
  if fade == nil then
    fade = 0
  end
  if phase == "announcement" and self._timeline:settled() and fade < 16 then
    local steps = type(sourceTicks) == "number" and sourceTicks or 0
    if steps > 0 then
      self:_stepCardFadeToward(16, steps)
    end
    return
  end
  local okStep, stepErr = pcall(stepChild, child, dt)
  if not okStep then
    self._mode = "failed"
    self._error = "battle registration failed for launch " .. self._launchId .. ": " .. tostring(stepErr)
    return
  end
  local okDone, done = pcall(statusOf, child)
  if okDone and type(done) == "table" and type(done.error) == "string" then
    self._mode = "failed"
    self._error = "battle registration failed for launch " .. self._launchId .. ": " .. done.error
    return
  end
  if okDone and type(done) == "table" and done.complete == true then
    if self._registrationComplete ~= true then
      self._registrationComplete = true
    end
    -- Keeps the completed card for the nickname handoff (see above).
  end
end

function BattleScreenState:_pollChild()
  local result = self._subflows:takeResult()
  if result == nil then
    local notice = self._subflows:status().notice
    if type(notice) == "string" and notice ~= "" then
      self._notice = notice
    end
    return
  end
  if result.kind == "cancelled" then
    if not self:_childIdentityMatches(result) then
      self._armed = nil
      return
    end
    self:_cancelChild()
    return
  end
  if result.kind == "choice" then
    local reply = result.reply --[[@as table<string, unknown>]]
    if not self:_childIdentityMatches(reply) then
      self._subflows:closeChild()
      self._child = nil
      self._armed = nil
      self._notice = "The selection expired."
      if self._request ~= nil then
        self:_enterActorPrompt()
      else
        self._mode = "command"
      end
      return
    end
    local fragments = reply.choices --[[@as table<integer, table<string, unknown>>]]
    local fragment = fragments[1]
    if not self:_fragmentAddressesActor(fragment) then
      self._subflows:closeChild()
      self._child = nil
      self._armed = nil
      self._notice = "The selection expired."
      if self._request ~= nil then
        self:_enterActorPrompt()
      else
        self._mode = "command"
      end
      return
    end
    self:_writeBattleCursor(result.cursor)
    -- The sealed browser exit pocket rides to the submit beside the
    -- staged fragment so the last-used shortcut records the pocket the
    -- item was actually used from.
    self._sealedBagPocket = sealedBagPocket(result.cursor)
    self:_seal(copyValue(fragment))
    if self._mode == "awaiting_resolution" or self._mode == "command" then
      self._subflows:closeChild()
      self._child = nil
    end
  end
end

-- Checks one staged child fragment against the acting entry: only the
-- current request position seals with the staged choices.
---@param fragment unknown staged child fragment under validation
---@return boolean acting true for the acting entry
function BattleScreenState:_fragmentAddressesActor(fragment)
  if type(fragment) ~= "table" then
    return false
  end
  if self._request == nil or type(self._request.actors) ~= "table" then
    return false
  end
  local actors = self._request.actors --[[@as table<integer, table<string, unknown>>]]
  local addressed = actors[self._actorIndex]
  if type(addressed) ~= "table" then
    return false
  end
  local actor = (fragment --[[@as table<string, unknown>]]).actor --[[@as table<string, unknown>?]]
  if type(actor) ~= "table" then
    return false
  end
  return actor.combatant == addressed.combatant and actor.activation == addressed.activation
end

---@param event table<string, unknown> mapped semantic input under consumption
function BattleScreenState:_consume(event)
  local eventType = event.type
  -- The lesson menus read only the finger: BattleInput_CheckTouch takes
  -- the tutorial branch instead of touch or keypad input.
  if
    self._tutorial
    and eventType ~= "pointer_cancel"
    and (self._mode == "command" or self._mode == "moves" or self._mode == "target")
  then
    return
  end
  local menuKeyboardEdge = (self._mode == "command" or self._mode == "moves" or self._mode == "target")
    and (eventType == "navigate" or eventType == "confirm" or eventType == "cancel")
  local revealCursor = eventType == "navigate" and menuKeyboardEdge and not self._keyboardFocus
  if eventType == "navigate" or eventType == "confirm" or eventType == "cancel" then
    self._keyboardFocus = true
  elseif eventType == "battle_press" or eventType == "child_press" then
    self._keyboardFocus = false
  end
  if eventType == "pointer_cancel" then
    self._armed = nil
    self._buttonFeedback = nil
    self._subflows:cancelPointerCapture()
    return
  end
  if self._buttonFeedback ~= nil or revealCursor then
    if revealCursor then
      -- The first keypad edge only reveals the native cursor without
      -- moving it; the reveal still answers with SELECT like the
      -- subflow TryActivate edge.
      self:_playMoveFeedback()
    end
    return
  end
  -- The bound nickname completion owns its semantic edges ahead of the
  -- battle handlers; anything it refuses falls through below.
  if self:_consumeCompletion(event) then
    return
  end
  if self._menuGateTicks > 0 then
    return
  end
  if self._mode == "child" and self._subflows:status().active then
    if eventType == "confirm" or eventType == "cancel" or eventType == "navigate" then
      self._subflows:update({ event })
      self:_pollChild()
    elseif eventType == "child_press" then
      local control = event.control --[[@as table<string, unknown>?]]
      if type(control) == "table" and type(control.id) == "string" then
        self._armed = { scope = "child", id = control.id, pointerId = event.pointerId }
      end
    elseif eventType == "child_slide" then
      if
        not sameControl(self._armed, event.control --[[@as table<string, unknown>?]], event.pointerId)
      then
        self._armed = nil
      end
    elseif eventType == "child_activate" then
      local armed = self._armed
      self._armed = nil
      local control = event.control --[[@as table<string, unknown>?]]
      if type(control) == "table" and type(control.id) == "string" and sameControl(armed, control, event.pointerId) then
        local consumed = control.id == "native"
            and type(event.x) == "number"
            and type(event.y) == "number"
            and self._subflows:activatePoint(event.x --[[@as number]], event.y --[[@as number]])
          or self._subflows:activateControl(control.id --[[@as string]])
        if consumed then
          self:_pollChild()
        end
      end
    elseif eventType == "child_cancel" then
      self._armed = nil
      self._subflows:cancelPointerCapture()
    end
    return
  end
  if eventType == "battle_press" then
    if self._mode == "command" or self._mode == "moves" or self._mode == "target" then
      local scope = event.control.scope --[[@as string]]
      local id = event.control.id --[[@as string]]
      if not knownMenuControl(scope, id) then
        return
      end
      if scope == "command" then
        -- Pointer regions name ordinary slots while special kinds
        -- relabel the same four-slot topology: resolve the press to
        -- the offered surface identity before arming.
        local offered = self:_isOfferedCommand(id) and id or self:_surfaceCommand(id)
        if offered == nil then
          return
        end
        id = offered
      end
      if scope == "target" and id ~= "cancel" then
        -- The native touch callback ignores illegal target cells
        -- without feedback: only an admitted candidate arms.
        local candidate = self:_targetVariant(id)
        if candidate == nil or candidate.enabled ~= true then
          return
        end
      end
      self._armed = { scope = scope, id = event.control.id, pointerId = event.pointerId }
      if scope == "command" then
        self._selection = id
        self:_syncCommandCursor(id)
      elseif event.control.scope == "moves" then
        if id ~= "cancel" then
          local entry = self:_moveEntry(id)
          if entry ~= nil and entry.enabled == true then
            self._selection = id
          end
        end
      end
      -- Target presses arm through the shared capture above without
      -- moving selection: the matched release seals the pressed
      -- candidate (or Back) directly, so pointer taps settle the
      -- identical fragment as keyboard confirm on every layout.
      -- Keyboard focus still moves through navigate; command and move
      -- presses keep their focus bookkeeping above.
    elseif self._mode == "shift" or self._mode == "use-next" or self._mode == "confirm" then
      -- A prompt tap arms its answer cell and moves the selection so the
      -- matched release settles the identical fragment as keyboard input.
      local control = event.control --[[@as table<string, unknown>?]]
      if
        type(control) == "table"
        and control.scope == self._mode
        and (control.id == "confirm" or control.id == "back")
      then
        self._armed = { scope = control.scope, id = control.id, pointerId = event.pointerId }
        self._selection = control.id == "confirm" and "yes" or "no"
      end
    elseif
      self._mode == "narration"
      or self._mode == "outcome"
      or self._mode == "awaiting_resolution"
      or self._mode == "intro"
    then
      -- A dialogue tap arms exactly like a command press so the matched
      -- release can acknowledge the shown page; an unmatched press never
      -- arms and its release falls away through the shared capture check.
      -- The capture-nickname question answers its tapped cell directly
      -- instead: Yes opens naming, No declines, like the held offers.
      -- Pointer arming follows the same settled-handoff gate as keyboard
      -- input so an early tap cannot answer behind the outgoing fade.
      local control = event.control --[[@as table<string, unknown>?]]
      if
        self:_completionQuestionActive()
        and self:_captureHandoffSettled()
        and type(control) == "table"
        and control.scope == "two-option"
        and (control.id == "confirm" or control.id == "back")
      then
        self._armed = { scope = control.scope, id = control.id, pointerId = event.pointerId }
      elseif type(control) == "table" and control.scope == self._mode then
        self._armed = { scope = control.scope, id = control.id, pointerId = event.pointerId }
      end
    end
    return
  end
  if eventType == "battle_slide" then
    if
      not sameControl(self._armed, event.control --[[@as table<string, unknown>?]], event.pointerId)
    then
      self._armed = nil
    end
    return
  end
  if eventType == "battle_activate" then
    local armed = self._armed
    self._armed = nil
    if
      sameControl(armed, event.control --[[@as table<string, unknown>?]], event.pointerId)
    then
      if
        self._mode == "narration"
        or self._mode == "outcome"
        or self._mode == "awaiting_resolution"
        or self._mode == "intro"
      then
        local control = event.control --[[@as table<string, unknown>?]]
        if
          self:_completionQuestionActive()
          and self:_captureHandoffSettled()
          and type(control) == "table"
          and control.scope == "two-option"
          and (control.id == "confirm" or control.id == "back")
        then
          local pendingNaming = self._completion ~= nil and self._completion.namingPending == true
          if pendingNaming and control.id == "confirm" then
            -- The Yes is banked while the naming chrome stages: hold the
            -- tap until the retry opens naming; a No tap still declines.
          else
            if pendingNaming then
              self._completion.namingPending = nil
            end
            self:_answerCompletionQuestion(control.id ~= "confirm")
          end
        elseif type(control) == "table" and control.scope == self._mode then
          self._timeline:ack()
        end
      elseif self._mode == "shift" then
        local control = event.control --[[@as table<string, unknown>?]]
        if
          type(control) == "table"
          and control.scope == "shift"
          and (control.id == "confirm" or control.id == "back")
        then
          self:_activateShift(control.id == "confirm" and "yes" or "no")
        end
      elseif self._mode == "confirm" then
        local control = event.control --[[@as table<string, unknown>?]]
        if
          type(control) == "table"
          and control.scope == "confirm"
          and (control.id == "confirm" or control.id == "back")
        then
          self:_activateConfirm(control.id == "confirm" and "yes" or "no")
        end
      elseif self._mode == "use-next" then
        local control = event.control --[[@as table<string, unknown>?]]
        if
          type(control) == "table"
          and control.scope == "use-next"
          and (control.id == "confirm" or control.id == "back")
        then
          self:_activateUseNext(control.id == "confirm" and "yes" or "no")
        end
      else
        self:_startButtonFeedback(self._mode, event.control.id --[[@as string]], armed)
      end
    end
    return
  end
  if eventType == "confirm" then
    self:_confirm(event.source --[[@as string?]])
    return
  end
  if eventType == "cancel" then
    self:_cancel(event.source --[[@as string?]])
    return
  end
  if eventType == "navigate" then
    self:_navigate(event.direction --[[@as string]])
    return
  end
end

function BattleScreenState:_confirm(source)
  if self._timeline:levelUpStats() ~= nil or self._timeline:messageActive() then
    self._timeline:ack()
  elseif self._mode == "command" and type(self._selection) == "string" then
    self:_activateCommand(self._selection --[[@as string]])
  elseif self._mode == "moves" and type(self._selection) == "string" then
    local selection = self._selection --[[@as string]]
    if selection == "cancel" then
      self:_activateMove("cancel")
    else
      local entry = self:_moveEntry(selection)
      if entry == nil or entry.enabled ~= true then
        local reason = (entry ~= nil and type(entry.reason) == "string") and entry.reason or "empty"
        self:_refuse(reason --[[@as string]])
      else
        self:_playDecideFeedback()
        self:_submitMove(entry)
      end
    end
  elseif self._mode == "target" and type(self._selection) == "string" then
    local selection = self._selection --[[@as string]]
    if selection == "cancel" then
      self:_activateTarget("cancel", nil, source)
    else
      self:_activateTarget(selection, nil, source)
    end
  elseif self._mode == "shift" and type(self._selection) == "string" then
    self:_activateShift(self._selection --[[@as string]])
  elseif self._mode == "confirm" and type(self._selection) == "string" then
    self:_activateConfirm(self._selection --[[@as string]])
  elseif self._mode == "use-next" and type(self._selection) == "string" then
    self:_activateUseNext(self._selection --[[@as string]])
  elseif self._mode == "narration" or self._mode == "intro" then
    self._timeline:ack()
  elseif self._mode == "outcome" then
    self._timeline:ack()
  end
end

-- Releases the registration card exactly once, converging normal, failure,
-- and disposal paths on one idempotent release.
function BattleScreenState:_disposeRegistrationChild()
  local child = self._registrationChild
  self._registrationChild = nil
  if child ~= nil then
    pcall(child.dispose, child)
  end
end

-- Constructs the battle-owned registration card once from the retained
-- terminal facts. Missing presentation capability fails explicitly
-- instead of faking a card or silently dropping the registration.
function BattleScreenState:_openRegistrationChild()
  if self._registrationChild ~= nil or self._pendingRegistration == nil then
    return
  end
  local registration = assert(self._pendingRegistration, "registration children open from retained facts")
  self._pendingRegistration = nil
  local pokedex = self._pokedex
  local audio = self._registrationAudio
  if type(pokedex) ~= "table" or type(audio) ~= "table" then
    self._mode = "failed"
    self._error = "battle registration needs its presentation resources for launch " .. self._launchId
    return
  end
  local RegistrationState = require("game.hgss.src.pokedex.PokedexRegistrationState")
  local ok, child = pcall(RegistrationState.new, {
    registration = registration,
    pokedex = pokedex,
    timeline = self._timeline,
    audio = audio,
    measureDisplay = self._measureDisplay,
  })
  if not ok or type(child) ~= "table" then
    self._mode = "failed"
    self._error = "battle registration failed to open for launch " .. self._launchId .. ": " .. tostring(child)
    return
  end
  self._registrationChild = child --[[@as table<string, unknown>]]
  -- The battle scene stays fully lit for the card announcement print and
  -- hold; the outgoing fade to black starts only once that text settles.
  self._cardFade = 0
  self._restoredFadeArmed = false
  self._cardFadeSub = 0
  self._capturePokepic = nil
end

---@param entry table<string, unknown> accepted move option under sealing
function BattleScreenState:_submitMove(entry)
  -- Every enabled move option already carries its complete legal
  -- fragment, and nothing here rewrites targets. A doubles move opens
  -- the native target menu over its range; without a native range the
  -- projected variants alone decide whether a choice is needed.
  -- The accepted move remembers its fight-menu cell per battler, like
  -- the native move-cursor save behind keypad and touch confirms.
  local combatant = self:_actingCombatant()
  if combatant ~= nil and type(entry.id) == "string" then
    local slot = tonumber(entry.id:match("^move:(%d+)$") or "")
    if slot ~= nil and slot < 4 then
      self._savedMoveCursor[combatant] = { x = math.floor(slot % 2), y = math.floor(slot / 2) }
    end
  end
  local battlers = self._timeline:battlers()
  local foeOrder, allyOrder = sceneSlotOrders(battlers)
  local actingType = nil
  local byControl = {} ---@type table<string, table<string, unknown>>
  local controlOf = {} ---@type table<integer, string>
  local sides = {} ---@type table<integer, integer>
  local displayed = {} ---@type table<integer, true>
  for _, battler in ipairs(battlers) do
    if type(battler.combatant) == "number" and battler.visible ~= false then
      local order = battler.side == 1 and allyOrder or foeOrder
      local sideType = BattleScene.slotRow(battler, order, self._manifest.battlefield.slots).sideType --[[@as integer]]
      local controlId = TARGET_CONTROL_BY_SIDE_TYPE[sideType]
      displayed[battler.combatant] = true
      sides[battler.combatant] = battler.side
      controlOf[battler.combatant] = controlId
      if sideType >= 2 and controlId ~= nil then
        byControl[controlId] = battler
        if battler.combatant == combatant then
          actingType = sideType
        end
      end
    end
  end
  -- Positioned singles records also resolve doubled slot rows, so only a
  -- side claiming two positions marks BATTLE_TYPE_DOUBLES; singles never
  -- open the native target menu (BattleControllerPlayer_NeedsTargetSelection).
  local doubles = #foeOrder >= 2 or #allyOrder >= 2
  local selectionType = nil
  local range = self:_moveRange(entry)
  if doubles and actingType ~= nil and range ~= nil then
    selectionType = targetSelectionType(range, actingType)
  end
  if selectionType == nil then
    self:_openProjectedTargets(entry, displayed, controlOf, sides)
    return
  end
  -- Doubles always open the native target menu, except an ally move
  -- with no partner to receive it (BattleControllerPlayer_NeedsTargetSelection).
  local partnerControl = actingType == 2 and "target:2" or "target:0"
  local partner = byControl[partnerControl]
  if range == 256 and (partner == nil or (partner.hp or 0) <= 0) then
    self:_seal(copyValue(entry.choice) --[[@as table<string, unknown>]])
    return
  end
  local single = TARGET_MENU_SINGLE[selectionType] == true
  local hits = {} ---@type table<string, true>
  for index, hit in ipairs(TARGET_MENU_HITS[selectionType]) do
    if hit then
      hits["target:" .. tostring(index - 1)] = true
    end
  end
  local links = {} ---@type string[]
  if not single then
    for _, pair in ipairs(TARGET_LINKS) do
      if hits[pair[1]] and hits[pair[2]] then
        links[#links + 1] = pair[1] .. "+" .. pair[2]
      end
    end
  end
  -- A button takes input only while it is hit and its mon stands
  -- (BattleInput_TouchCallback_TargetMenu checks targetMons exists).
  local function stands(controlId)
    local battler = byControl[controlId]
    return hits[controlId] == true and battler ~= nil and type(battler.hp) == "number" and battler.hp > 0
  end
  -- The kernel's per-position variants own target legality; a move
  -- without variants seals its own projected fragment, through the one
  -- position it names when a single-target type selects a position.
  local records = {} ---@type table<integer, table<string, unknown>>
  local covered = {} ---@type table<string, true>
  if type(entry.targets) == "table" then
    for _, variant in ipairs(entry.targets) do
      local record = copyValue(variant) --[[@as table<string, unknown>]]
      local controlId = type(record.combatant) == "number" and controlOf[record.combatant] or nil
      record.controlId = controlId
      record.side = type(record.combatant) == "number" and sides[record.combatant] or nil
      record.exists = controlId ~= nil and stands(controlId)
      record.enabled = record.enabled == true and record.exists == true
      if controlId ~= nil then
        covered[controlId] = true
      end
      records[#records + 1] = record
    end
  end
  local target = type(entry.choice) == "table" and type(entry.choice.payload) == "table" and entry.choice.payload.target
    or nil
  local position = single and type(target) == "table" and target.kind == "position" and target.position or nil
  for index = 0, 3 do
    local controlId = "target:" .. tostring(index)
    local battler = byControl[controlId]
    if hits[controlId] and battler ~= nil and not covered[controlId] then
      local exists = stands(controlId)
      local enabled = exists and type(entry.targets) ~= "table" and (position == nil or battler.position == position)
      records[#records + 1] = {
        combatant = battler.combatant,
        position = battler.position,
        controlId = controlId,
        side = battler.side,
        exists = exists,
        enabled = enabled,
        choice = copyValue(entry.choice),
      }
    end
  end
  self._pendingMoveId = entry.id
  self._targetCandidates = records
  self._lastTargetSelection = nil
  self._targetMenu = { hits = hits, links = links }
  self._targetGroup = nil
  if not single then
    local groups = { own = {}, foes = {} }
    for _, controlId in ipairs({ "target:0", "target:1", "target:2", "target:3" }) do
      if hits[controlId] then
        local side = (controlId == "target:1" or controlId == "target:3") and groups.foes or groups.own
        side[#side + 1] = controlId
      end
    end
    if #groups.own + #groups.foes > 1 then
      self._targetGroup = { range = range, groups = groups }
    end
  end
  self:_openTargetMenu("range:" .. tostring(range))
end

-- Native move range behind one move option: the catalog range, except
-- a non-Ghost Curse, which the source retargets to RANGE_USER. A Ghost
-- Curse is the one Curse the kernel offers per-foe variants for.
---@param entry table<string, unknown> accepted move option under projection
---@return integer? native move range, nil without the catalog or its range
function BattleScreenState:_moveRange(entry)
  local display = entry.display
  local moveKey = type(display) == "table" and (display.move or display.name) or nil
  if type(moveKey) ~= "string" or self._monCatalog == nil then
    return nil
  end
  if moveKey == "CURSE" then
    return type(entry.targets) == "table" and 0 or 16
  end
  local range = self._monCatalog:move(moveKey).range
  return type(range) == "number" and range --[[@as integer]] or nil
end

-- Opens the kernel's projected target variants without a native range:
-- a single admitted position seals its projected fragment unchanged,
-- several open the variant list for an explicit choice.
---@param entry table<string, unknown> accepted move option under projection
---@param displayed table<integer, true> displayed combatants
---@param controlOf table<integer, string> target button by displayed combatant
---@param sides table<integer, integer> battle side by displayed combatant
function BattleScreenState:_openProjectedTargets(entry, displayed, controlOf, sides)
  local candidates = nil
  if type(entry.targets) == "table" then
    candidates = {}
    for _, variant in ipairs(entry.targets) do
      if type(variant) == "table" and variant.enabled == true then
        candidates[#candidates + 1] = variant
      end
    end
  end
  if candidates == nil or #candidates <= 1 then
    if candidates ~= nil and #candidates == 1 then
      if type(candidates[1].combatant) == "number" and displayed[candidates[1].combatant] ~= true then
        self:_refuse(candidates[1].reason)
        return
      end
      self:_seal(copyValue(candidates[1].choice) --[[@as table<string, unknown>]])
    else
      self:_seal(copyValue(entry.choice) --[[@as table<string, unknown>]])
    end
    return
  end
  self._pendingMoveId = entry.id
  self._targetCandidates = copyValue(entry.targets)
  self._lastTargetSelection = nil
  local hits = {} ---@type table<string, true>
  for _, candidate in ipairs(self._targetCandidates) do
    local candidateCombatant = candidate.combatant
    candidate.controlId = type(candidateCombatant) == "number" and controlOf[candidateCombatant] or nil
    candidate.side = type(candidateCombatant) == "number" and sides[candidateCombatant] or nil
    candidate.exists = candidate.controlId ~= nil
    if candidate.controlId ~= nil then
      hits[candidate.controlId] = true
    end
  end
  self._targetMenu = { hits = hits, links = {} }
  self._targetGroup = nil
  local display = entry.display
  local moveKey = type(display) == "table" and (display.move or display.name) or nil
  self:_openTargetMenu("move:" .. tostring(moveKey))
end

-- Enters target mode over the prepared candidates. The target cursor is
-- remembered per move range, matching the native per-battler target
-- position saved beside its target type.
---@param rangeKey string remembered target-cursor identity
function BattleScreenState:_openTargetMenu(rangeKey)
  self._targetRangeKey = rangeKey
  self._mode = "target"
  local firstControlId = self:_initialTargetSelection(self._targetCandidates, rangeKey)
  if firstControlId == nil then
    self._targetCandidates = nil
    self._targetRangeKey = nil
    self._pendingMoveId = nil
    self._targetGroup = nil
    self._targetMenu = nil
    self:_refuse(nil)
    return
  end
  self._selection = firstControlId
  self._notice = nil
  self:cancelPointerCapture()
end

function BattleScreenState:_cancel(source)
  if self._mode == "shift" then
    -- Cancelling the Shift prompt answers stay without a second
    -- offer, matching the source replacement subscript.
    self:_playCancelFeedback()
    self:_sealShiftStay()
  elseif self._mode == "use-next" then
    -- Cancelling the wild offer answers No (attempt escape), matching
    -- the retail Yes/No edge where backing out declines the reserve.
    self:_playCancelFeedback()
    self:_activateUseNext("no")
  elseif self._mode == "confirm" then
    -- Cancelling a learn ask answers No without a second offer,
    -- matching the retail Yes/No edge where backing out declines
    -- the question.
    self:_playCancelFeedback()
    self:_activateConfirm("no")
  elseif self._mode == "target" then
    self:_activateTarget("cancel", nil, source)
  elseif self._mode == "moves" then
    self._mode = "command"
    self:_restoreCommandSelection()
    self._notice = nil
    self:_playCancelFeedback()
  elseif self._mode == "command" then
    -- Back across staged choices returns to the previous entry with its
    -- staged fragment intact and editable; the request itself is kept.
    -- Every backing-out edge voices its interface feedback.
    self:_playCancelFeedback()
    if self:_runCancels() then
      self:_stepBackActor()
    end
  elseif self._mode == "child" and self._child ~= nil then
    self:_cancelChild()
  end
end

-- Cancels the open child: a voluntary child returns to the acting
-- entry prompt, a later forced entry steps back to the earlier entry
-- with its staged fragment intact, and the first forced entry refuses.
-- A cancelled Shift picker answers stay without a second offer.
function BattleScreenState:_cancelChild()
  if self._child == nil then
    return
  end
  if self._child.purpose == "shift" then
    self:_playCancelFeedback()
    self:_sealShiftStay()
    return
  end
  if self._child.purpose == "replacement" and self._request ~= nil and self._actorIndex > 1 then
    self._actorIndex = self._actorIndex - 1
    self:_enterActorPrompt()
    return
  end
  if self._child.cancellable == true then
    self._subflows:closeChild()
    self._child = nil
    self._armed = nil
    self._notice = nil
    if self._request ~= nil then
      self._mode = "command"
    else
      self._mode = "command"
    end
    return
  end
  self:_refuse("That choice cannot be cancelled.")
end

---@param direction string? navigation direction under selection
function BattleScreenState:_navigate(direction)
  local before = self._selection
  self:_stepNavigation(direction)
  if self._selection ~= before then
    self:_playMoveFeedback()
  end
end

---@param direction string? navigation direction under selection
function BattleScreenState:_stepNavigation(direction)
  if self._mode == "shift" or self._mode == "use-next" or self._mode == "confirm" then
    if
      type(direction) == "string"
      and (direction == "up" or direction == "down" or direction == "left" or direction == "right")
    then
      self._selection = self._selection == "yes" and "no" or "yes"
    end
    return
  end
  if self._mode == "target" then
    self:_navigateTargets(direction)
    return
  end
  if self._mode == "command" then
    self:_navigateCommand(direction)
    return
  end
  if self._mode ~= "moves" or type(self._selection) ~= "string" then
    return
  end
  local links = MOVE_NAV[self._selection]
  local destination = links ~= nil and links[direction] or nil
  if type(direction) == "string" and type(destination) == "string" then
    self._selection = destination
  end
end

-- Steps the main-menu cursor across the source 3x2 grid: motion clamps
-- at the edges, a horizontal edge on the wide Fight row wraps to the
-- lower-row ends, and pushing up from Run is a native no-op. The
-- cursor only settles on offered kind slots.
---@param direction string? source keypad direction under selection
function BattleScreenState:_navigateCommand(direction)
  if type(direction) ~= "string" then
    return
  end
  if self:_compactLayout() then
    self:_navigateCompactCommand(direction)
    return
  end
  local x, y = self._commandX, self._commandY
  -- The native cursor ignores an upward edge from the Run cell.
  if x == 1 and y == 1 and direction == "up" then
    return
  end
  if direction == "left" then
    x = x - 1
  elseif direction == "right" then
    x = x + 1
  elseif direction == "up" then
    y = y - 1
  elseif direction == "down" then
    y = y + 1
  else
    return
  end
  x = math.max(0, math.min(COMMAND_GRID_WIDTH - 1, x))
  y = math.max(0, math.min(COMMAND_GRID_HEIGHT - 1, y))
  local before = COMMAND_GRID[self._commandY + 1][self._commandX + 1]
  local slot = COMMAND_GRID[y + 1][x + 1]
  if slot == before and slot == "fight" and (direction == "left" or direction == "right") then
    if direction == "left" then
      x = 0
    else
      x = 2
    end
    y = 1
    slot = COMMAND_GRID[y + 1][x + 1]
  end
  local destination = self:_surfaceCommand(slot)
  if destination == nil then
    return
  end
  self._commandX, self._commandY = x, y
  self._selection = destination
end

-- Names the ordinary command slot behind one offered command identity
-- for cursor navigation: the slot the offered identity replaces.
---@param id string? offered command identity under lookup
---@return string? ordinary slot behind the identity, nil without one
function BattleScreenState:_commandSlot(id)
  if type(id) ~= "string" then
    return nil
  end
  local ids = self:_surfaceIds()
  for index, offered in ipairs(ids) do
    if offered == id then
      return SURFACE_LABEL_KEYS[index]
    end
  end
  return nil
end

-- Answers whether the resolved plan is the compact single-pane
-- composition: command navigation follows the drawn two-by-two grid
-- there instead of the paired three-by-two cursor grid. An unknown or
-- unpublished plan keeps the paired grid.
---@return boolean true while the compact pane owns the battle
function BattleScreenState:_compactLayout()
  if self._session == nil then
    return false
  end
  local ok, plan = pcall(self._session.plan, self._session)
  if not ok or type(plan) ~= "table" then
    return false
  end
  local content = plan.content
  return type(content) == "table" and content.compact == true
end

-- Steps the main-menu cursor across the compact two-by-two grid:
-- motion clamps at the grid edges and only settles on offered kind
-- slots. The paired cursor cell stays synced behind every step so a
-- layout change keeps the remembered command.
---@param direction string source keypad direction under selection
function BattleScreenState:_navigateCompactCommand(direction)
  local slot = self:_commandSlot(self._selection)
  local cell = slot ~= nil and COMPACT_SLOT_CELLS[slot] or nil
  if cell == nil then
    return
  end
  local x, y = cell.x, cell.y
  if direction == "left" then
    x = x - 1
  elseif direction == "right" then
    x = x + 1
  elseif direction == "up" then
    y = y - 1
  elseif direction == "down" then
    y = y + 1
  else
    return
  end
  x = math.max(0, math.min(COMPACT_COMMAND_WIDTH - 1, x))
  y = math.max(0, math.min(COMPACT_COMMAND_HEIGHT - 1, y))
  local destination = self:_surfaceCommand(COMPACT_COMMAND_GRID[y + 1][x + 1])
  if destination == nil then
    return
  end
  self:_syncCommandCursor(destination)
  self._selection = destination
end

---@param direction string? source keypad direction under selection
function BattleScreenState:_navigateTargets(direction)
  if self._targetCandidates == nil or type(self._selection) ~= "string" then
    return
  end
  local grid = {
    ["target:0"] = { x = 0, y = 1 },
    ["target:1"] = { x = 1, y = 0 },
    ["target:2"] = { x = 1, y = 1 },
    ["target:3"] = { x = 0, y = 0 },
  }
  local available = {}
  for _, candidate in ipairs(self._targetCandidates) do
    local id = type(candidate) == "table" and candidate.controlId or nil
    if type(id) == "string" and grid[id] ~= nil then
      available[id] = candidate.enabled == true
    end
  end
  if self._targetGroup ~= nil then
    if self._selection == "cancel" then
      if direction == "up" then
        self._selection = self._lastTargetSelection or self._selection
      end
    elseif direction == "down" then
      self._lastTargetSelection = self._selection
      self._selection = "cancel"
    end
    return
  end
  if self:_compactLayout() then
    self:_navigateCompactTargets(direction)
    return
  end
  if self._selection == "cancel" then
    if direction == "up" then
      for _, candidate in ipairs(self._targetCandidates) do
        local candidateId = type(candidate) == "table" and candidate.controlId or nil
        if candidateId == self._lastTargetSelection and candidate.enabled == true then
          self._selection = candidateId
          return
        end
      end
    end
    return
  end
  local origin = grid[self._selection]
  if origin == nil or available[self._selection] ~= true then
    return
  end
  if direction == "down" and origin.y == 1 then
    self._lastTargetSelection = self._selection
    self._selection = "cancel"
    return
  end
  local delta = ({
    left = { x = -1, y = 0 },
    right = { x = 1, y = 0 },
    up = { x = 0, y = -1 },
    down = { x = 0, y = 1 },
  })[
    direction --[[@as string?]]
  ]
  if delta == nil then
    return
  end
  local x = origin.x + delta.x
  local y = origin.y + delta.y
  while x >= 0 and x <= 1 and y >= 0 and y <= 1 do
    for id, point in pairs(grid) do
      if point.x == x and point.y == y and available[id] == true then
        self._lastTargetSelection = self._selection
        self._selection = id
        return
      end
    end
    x = x + delta.x
    y = y + delta.y
  end
end

-- Steps target selection across the compact vertical dock: the admitted
-- rows walk in projected order with Back beneath, so up and down move
-- while sideways edges keep the list. A lone upper-row target still
-- reaches Back, which the paired grid cannot offer it.
---@param direction string? source keypad direction under selection
function BattleScreenState:_navigateCompactTargets(direction)
  if direction ~= "up" and direction ~= "down" then
    return
  end
  if self._selection == "cancel" then
    if direction == "up" then
      for _, candidate in ipairs(self._targetCandidates) do
        local candidateId = type(candidate) == "table" and candidate.controlId or nil
        if candidateId == self._lastTargetSelection and candidate.enabled == true then
          self._selection = candidateId
          return
        end
      end
    end
    return
  end
  local rows = {}
  for _, candidate in ipairs(self._targetCandidates) do
    if type(candidate) == "table" and type(candidate.controlId) == "string" and candidate.enabled == true then
      rows[#rows + 1] = candidate.controlId
    end
  end
  local at = nil
  for index, id in ipairs(rows) do
    if id == self._selection then
      at = index
      break
    end
  end
  if at == nil then
    return
  end
  if direction == "up" then
    if at > 1 then
      self._lastTargetSelection = self._selection
      self._selection = rows[at - 1]
    end
    return
  end
  self._lastTargetSelection = self._selection
  if at < #rows then
    self._selection = rows[at + 1]
  else
    self._selection = "cancel"
  end
end

---@param options table<string, unknown>? decision options carrying the actor kinds
---@return string mode for the request actor kind
function BattleScreenState:_modeForOptions(options)
  if type(options) == "table" and type(options.actors) == "table" then
    for _, actor in ipairs(options.actors) do
      if type(actor) == "table" and actor.kind == "shift" then
        return "shift"
      end
    end
    for _, actor in ipairs(options.actors) do
      if type(actor) == "table" and (actor.kind == "replacement" or actor.kind == "learn_move") then
        -- The forget and give-up questions answer through the shared
        -- Yes/No offer instead of the party menu; only the move
        -- selection opens the learn child.
        if actor.kind == "learn_move" and (actor.stage == "ask_forget" or actor.stage == "ask_give_up") then
          return "confirm"
        end
        return "child"
      end
    end
  end
  return "command"
end

---@return table<integer, table<string, unknown>> opposing trainer facts of the settled battle
function BattleScreenState:_outcomeTrainers()
  local latest = self._pendingFinal or self._latestView
  local trainers = type(latest) == "table" and latest.foeTrainers or nil
  assert(type(trainers) == "table" and #trainers > 0, "trainer outcomes read their trainer facts")
  return trainers --[[@as table<integer, table<string, unknown>>]]
end

---@param trainer table<string, unknown> opposing trainer facts
---@return string staged trainer class name
function BattleScreenState:_trainerClassName(trainer)
  local classKey = trainer.classKey
  assert(type(classKey) == "string", "trainer narration carries the class key")
  assert(type(trainer.name) == "string", "trainer narration carries the trainer name")
  return stagedBattleText(self._manifest, "battle/trainer-class/" .. classKey, {})
end

-- The staged key of one trainer speech, or nil when the trainer's message
-- table has no pair for the kind (TrainerMessageWithIdPairExists).
---@param trainer table<string, unknown> opposing trainer facts
---@param kind integer source TRMSG kind
---@return string?
function BattleScreenState:_trainerSpeechKey(trainer, kind)
  local speechKey = trainer.speechKey
  if type(speechKey) ~= "string" then
    return nil
  end
  local key = speechKey .. "/" .. tostring(kind)
  local entries = self._manifest.messages.entries --[[@as table<string, unknown>]]
  return type(entries[key]) == "table" and key or nil
end

-- The text PrintTrainerMessage prints: GetTrainerMessageByIdPair empties
-- the buffer when the trainer has no pair for the kind.
---@param trainer table<string, unknown> opposing trainer facts
---@param kind integer source TRMSG kind
---@return string
function BattleScreenState:_trainerSpeech(trainer, kind)
  local key = self:_trainerSpeechKey(trainer, kind)
  return key ~= nil and resolveBattleText(self, key, {}) or ""
end

---@return table<integer, table<string, unknown>> source-selected terminal messages and holds
function BattleScreenState:_outcomeTexts()
  local result = assert(self._pendingResult, "terminal text reads its retained result")
  if result.word == "flee" then
    -- Safari out-of-balls and full-storage throws print their own lines
    -- in the throw script and close as player-fled without the generic
    -- "Got away safely!" outcome line.
    if result.escapeCause == "safari_balls_out" or result.escapeCause == "safari_no_room" then
      return {}
    end
    local escapeSource = result.escapeSource --[[@as table<string, unknown>?]]
    if escapeSource == nil then
      if result.fledSide == "foe" then
        local name = result.escapeName
        if type(name) ~= "string" or name == "" then
          name = self._lastFoeName
        end
        assert(type(name) == "string" and name ~= "", "foe flight narration names the wild mon")
        return {
          {
            text = stagedBattleText(self._manifest, "battle/narration/wild-fled", { name }),
            holdTicks = 30,
          },
        }
      end
      return { { text = stagedBattleText(self._manifest, "battle/narration/got-away", {}), holdTicks = 30 } }
    end
    local runnerName = assert(result.escapeName, "item and ability flight narration names its runner")
    local key = escapeSource.key
    assert(type(key) == "string", "flight source carries its catalog key")
    if escapeSource.kind == "item" then
      local item = assert(self._monCatalog, "flight item names resolve through the mon catalog"):item(key)
      local itemName = item.name
      assert(type(itemName) == "string", "flight items carry a localized name")
      return {
        {
          text = stagedBattleText(self._manifest, "battle/narration/fled-with-item", { runnerName, itemName }),
          holdTicks = 30,
        },
      }
    end
    assert(escapeSource.kind == "ability", "flight source is an item or ability")
    local ability = assert(self._monCatalog, "flight abilities resolve through the mon catalog"):ability(key)
    local abilityName = ability.name
    assert(type(abilityName) == "string", "flight abilities carry a localized name")
    return {
      {
        text = stagedBattleText(self._manifest, "battle/narration/fled-run-away", { runnerName, abilityName }),
        holdTicks = 30,
      },
    }
  end
  if result.word == "win" and self._kind == "trainer" then
    local trainers = self:_outcomeTrainers()
    local format = result.trainerFormat
    local messages = {} ---@type table<integer, table<string, unknown>>
    -- subscript_0004_BattleWin: the defeat line holds WaitButtonABTime
    -- 15, then each defeated trainer slides back in for its lose speech.
    if format == "tag" or format == "multi" then
      -- _MULTI_BATTLE_WIN: the first trainer speaks over a 30-tick hold
      -- and slides out before the second speaks over a 60-tick hold.
      assert(#trainers == 2, "paired trainer victories name both trainers")
      local first, second = trainers[1], trainers[2]
      messages[1] = {
        text = stagedBattleText(self._manifest, "battle/narration/trainer-pair-victory", {
          self:_trainerClassName(first),
          first.name --[[@as string]],
          self:_trainerClassName(second),
          second.name --[[@as string]],
        }),
        holdTicks = 15,
      }
      messages[2] = { slides = { { "in", 1 } }, text = self:_trainerSpeech(first, 1), holdTicks = 30 }
      messages[3] = { slides = { { "out", 1 }, { "in", 2 } }, text = self:_trainerSpeech(second, 1), holdTicks = 60 }
    else
      assert(format == "single" or format == "double", "lone trainer victories name their battle format")
      local trainer = assert(trainers[1], "trainer victory narration reads its trainer facts")
      messages[1] = {
        text = stagedBattleText(self._manifest, "battle/narration/trainer-victory", {
          self:_trainerClassName(trainer),
          trainer.name --[[@as string]],
        }),
        holdTicks = 15,
      }
      -- TRMSG_LOSE alone, or TRMSG_DBL_LOSE_1 then TRMSG_DBL_LOSE_2.
      if format == "single" then
        messages[2] = { slides = { { "in", 1 } }, text = self:_trainerSpeech(trainer, 1), holdTicks = 60 }
      else
        messages[2] = { slides = { { "in", 1 } }, text = self:_trainerSpeech(trainer, 4), holdTicks = 60 }
        messages[3] = { text = self:_trainerSpeech(trainer, 8), holdTicks = 60 }
      end
    end
    local moneyGained = result.moneyGained
    assert(
      type(moneyGained) == "number" and moneyGained % 1 == 0 and moneyGained >= 0,
      "trainer victory carries its planned payout"
    )
    assert(type(result.sentToMom) == "boolean", "trainer victory carries its savings choice")
    -- PayPrizeMoney prints unconditionally on this path, even for $0;
    -- msg 1275 replaces msg 33 while the launch's savings choice is active.
    local playerName = assert(self._lastPlayerName, "trainer payout narration names the player")
    local key = result.sentToMom and "battle/narration/won-money-sent-to-mom" or "battle/narration/won-money"
    messages[#messages + 1] = {
      text = stagedBattleText(self._manifest, key, { playerName, tostring(moneyGained) }),
      holdTicks = 60,
    }
    return messages
  end
  if result.word ~= "loss" then
    return {}
  end
  local playerName = assert(self._lastPlayerName, "loss narration names the player")
  local messages = {
    { text = stagedBattleText(self._manifest, "battle/narration/defeated-last-mon", { playerName }), holdTicks = 30 },
  }
  if self._kind == "trainer" then
    -- subscript_0005_BattleLose: a trainer carrying TRMSG_WIN (COMMAND_DE
    -- 10/12, 20) recalls the conscious enemy battlers, slides the enemy
    -- health bars out, then slides in to speak; with a partner (MULTI)
    -- the second trainer follows, after the first slides out.
    local trainers = self:_outcomeTrainers()
    local format = result.trainerFormat
    local first = assert(trainers[1], "trainer losses read their trainer facts")
    local firstSpeech = self:_trainerSpeechKey(first, 20) ~= nil and self:_trainerSpeech(first, 20) or nil
    local secondSpeech = nil ---@type string?
    if format == "multi" and self:_trainerSpeechKey(trainers[2], 20) ~= nil then
      secondSpeech = self:_trainerSpeech(trainers[2], 20)
    end
    if firstSpeech ~= nil or secondSpeech ~= nil then
      messages[#messages + 1] = { recallEnemies = true }
      if firstSpeech ~= nil then
        messages[#messages + 1] = { slides = { { "in", 1 } }, text = firstSpeech, holdTicks = 30 }
      end
      if secondSpeech ~= nil then
        local slides = firstSpeech ~= nil and { { "out", 1 }, { "in", 2 } } or { { "in", 2 } }
        messages[#messages + 1] = { slides = slides, text = secondSpeech, holdTicks = 60 }
      end
    end
  end
  local moneyLost = assert(result.moneyLost, "loss narration carries its planned prize penalty")
  assert(type(moneyLost) == "number" and moneyLost % 1 == 0 and moneyLost >= 0, "loss money stays nonnegative")
  if moneyLost > 0 then
    local key = self._kind == "trainer" and "battle/narration/trainer-lost-money" or "battle/narration/wild-lost-money"
    messages[#messages + 1] = {
      text = stagedBattleText(self._manifest, key, { playerName, tostring(moneyLost) }),
      holdTicks = 30,
    }
  end
  messages[#messages + 1] = { text = stagedBattleText(self._manifest, "battle/narration/ellipsis", {}), holdTicks = 30 }
  messages[#messages + 1] = {
    text = stagedBattleText(self._manifest, "battle/narration/player-blacked-out", { playerName }),
    holdTicks = 30,
  }
  return messages
end

-- Fires the bound terminal-music beat once at the outcome narration
-- entry: wins and captures notify exactly once per screen, before any
-- explicit acknowledgement; other terminal words notify nothing and a
-- headless screen without a bound beat keeps its cue contract. A
-- rejected beat fails the screen with its launch provenance while the
-- already-committed result keeps its existing return path.
---@param word unknown terminal result word under notification
function BattleScreenState:_notifyResultMusic(word)
  if self._resultMusicSent then
    return
  end
  if word ~= "win" and word ~= "capture" then
    return
  end
  local notify = self._onResultMusic
  if notify == nil then
    return
  end
  self._resultMusicSent = true
  local ok, err = pcall(notify, word)
  if not ok then
    self._mode = "failed"
    self._error = "result music failed for launch " .. self._launchId .. ": " .. tostring(err)
  end
end

-- Probes the art an ordinary command's entry points paint first, from
-- the pending request and the battle-owned snapshots: the command and
-- Fight screens under the selected scene background with each slot's
-- move button and type icon, the Bag's opening pocket page with the
-- faces and icons it currently shows, and the icons the party list
-- paints. Every key is probed so pending uploads enroll together; deeper
-- party pages and other bag items keep their eager speculative demand.
---@param self BattleScreenState
---@param request table<string, unknown> pending ordinary action request
---@return boolean ready true once every entry drawable resolves
local function commandEntryArtReady(self, request)
  local keys, seen = {}, {}
  local function need(key)
    if not seen[key] then
      seen[key] = true
      keys[#keys + 1] = key
    end
  end
  local offered = {}
  for _, id in ipairs(self:_surfaceIds()) do
    offered[id] = true
  end
  local menus = self._manifest.menus --[[@as table<string, unknown>]]
  -- A pulsing screen paints only beside its index mask.
  local function needScreen(layout, index, screen)
    need("menu:" .. layout .. ":screen:" .. tostring(index))
    if screen.pulse == true then
      need("menu:pulse-mask")
    end
  end
  for index, screen in ipairs(menus.command.screens) do
    needScreen("command", index, screen)
  end
  if offered.fight then
    -- Each actor's slots name their resting button variant, as the move
    -- list paints them: typed art for a known move, the blank otherwise.
    local buttons = { {}, {}, {}, {} } ---@type string[][]
    local options = request.options --[[@as table<string, unknown>?]]
    local actors = type(options) == "table" and options.actors or nil
    if type(actors) == "table" then
      for _, actor in ipairs(actors) do
        local found = moveChoices(actor)
        for slot = 0, 3 do
          local choice = found[slot]
          local display = choice ~= nil and choice.display or nil
          local variants = buttons[slot + 1]
          if type(display) ~= "table" or display.name == nil then
            variants[#variants + 1] = "empty"
          elseif type(display.type) == "string" then
            local typeKey = display.type:lower()
            need("battle:move-type-icon:" .. typeKey)
            variants[#variants + 1] = typeKey .. ":normal"
          end
        end
      end
    end
    for index, screen in ipairs(menus.moves.screens) do
      needScreen("moves", index, screen)
      if type(screen.moveButtons) == "table" then
        for slot = 0, math.min(#screen.moveButtons, 4) - 1 do
          for _, variant in ipairs(buttons[slot + 1]) do
            need("menu:moves:move-button:" .. tostring(slot) .. ":" .. variant)
          end
        end
      end
    end
    -- A move's target menu paints its blank buttons and link strips the
    -- moment it opens.
    for _, screen in ipairs(menus.target.screens) do
      local targetButtons = screen.targetButtons --[[@as table<string, table<string, unknown>>?]]
      if targetButtons ~= nil then
        for kind, patches in pairs(targetButtons) do
          for id in pairs(patches) do
            need("menu:target:" .. kind .. ":" .. id)
          end
        end
      end
    end
  end
  if self._keyboardFocus then
    need("cursor")
  end
  -- The browser always opens on its pocket menu (battle_bag_menu.c
  -- Create): the last-used shortcut shows its stocked item icon, or its
  -- disabled face, and a remembered active d-pad cursor its corners.
  if offered.bag and self._kind ~= "frontier" and self._kind ~= "link" then
    need("bag:screen:1")
    local lastUsed = self:_bagLastUsed()
    local stock = self._inventorySnapshot
    if lastUsed ~= nil and type(stock) == "table" and (stock[lastUsed.item] or 0) >= 1 then
      need("battle:item-icon:" .. tostring(lastUsed.item))
    else
      need("bag:button:4:3:5")
    end
    local cursor = self:_battleCursorSnapshot()
    if cursor ~= nil and cursor.cursorActive == true then
      for _, corner in ipairs({ "tl", "tr", "bl", "br" }) do
        need("battle:cursor-" .. corner)
      end
    end
  end
  if self._tutorial then
    need("battle:finger")
  end
  if offered.pokemon then
    for _, iconKey in ipairs(partyIconKeys(self)) do
      need("battle:icon:" .. iconKey .. ":frame:1")
    end
  end
  if self._kind == "bug-contest" then
    -- The net and sport ball paint on every contest command surface,
    -- held catch or not, so their staged frames gate the entry art.
    need("battle:bug-contest-sprite:bugNet")
    need("battle:bug-contest-sprite:sportBall")
    if type(self._contestHeld) == "table" then
      local held = self._contestHeld --[[@as table<string, unknown>]]
      if type(held.iconKey) == "string" then
        need("battle:icon:" .. held.iconKey .. ":frame:1")
      end
    end
  end
  local ready = true
  for _, key in ipairs(keys) do
    if self._assets:drawable(key) == nil then
      ready = false
    end
  end
  return ready
end

-- Applies the retained delivery once its cues drain: reconcile exact
-- final facts, then expose the next request or the terminal result.
-- Exposure waits for a fully settled tick so the finished frame
-- presents first: the next request never appears before, or on the
-- same tick as, the earlier cues finishing.
---@param settledTick boolean true when no cue played on this update
function BattleScreenState:_drain(settledTick)
  if self._mode == "failed" then
    return
  end
  self:_invalidatePublishedView()
  -- A pending ordinary action request starts its entry art while its
  -- delivery still plays, so the settled command rarely waits on it.
  local entryArtReady = false
  local pendingAction = self._pendingRequest
  if
    pendingAction ~= nil
    and self:_modeForOptions(pendingAction.options --[[@as table<string, unknown>?]]) == "command"
  then
    -- Once a request's entry art resolved it stays resolved: the holds
    -- keep every probed drawable, so the probe reruns only for a new
    -- request or a focus change that adds the cursor.
    if self._entryArtReadyRequest == pendingAction and self._entryArtReadyFocus == self._keyboardFocus then
      entryArtReady = true
    else
      entryArtReady = commandEntryArtReady(self, pendingAction)
      if entryArtReady then
        self._entryArtReadyRequest = pendingAction
        self._entryArtReadyFocus = self._keyboardFocus
      end
    end
  end
  if not self._timeline:settled() then
    return
  end
  -- Every presented delivery's cues have played: effects a newer
  -- preparation fact dropped can no longer be used by accepted events.
  self._assets:retireDroppedPredictions()
  if self._pendingFinal ~= nil then
    self:_reconcile(self._pendingFinal)
    self._pendingFinal = nil
    if not self._timeline:settled() then
      return
    end
  end
  if not settledTick then
    return
  end
  if self._pendingResult ~= nil then
    local word = self._pendingResult.word
    self:_notifyResultMusic(word)
    if self._outcomeMessages == nil then
      self._outcomeMessages = self:_outcomeTexts()
    end
    local nextMessage = table.remove(self._outcomeMessages, 1)
    if nextMessage ~= nil then
      local record = nextMessage --[[@as table<string, unknown>]]
      if record.recallEnemies == true then
        self._timeline:recallEnemies()
      end
      for _, slide in ipairs(record.slides or {}) do
        if slide[1] == "in" then
          self._timeline:slideTrainerIn(slide[2])
        else
          self._timeline:slideTrainerOut(slide[2])
        end
      end
      if record.text ~= nil then
        local holdTicks = assert(record.holdTicks, "terminal entries carry source holds")
        self._timeline:announcePrinted(record.text --[[@as string]], holdTicks --[[@as integer]])
      end
      self._mode = "outcome"
      return
    end
    self._pendingResult = nil
    self._outcomeMessages = nil
    self._outcomeDone = true
    if self._pendingRegistration ~= nil then
      self:_openRegistrationChild()
    end
    self._pendingRequest = nil
    -- The terminal request identity stays behind for the completion
    -- barrier: post-commit nickname children bind this settled decision
    -- instead of inventing an action identity.
    if self._request ~= nil then
      self._terminalRequest = {
        requestId = self._request.requestId,
        epoch = self._request.epoch,
        controller = self._request.controller,
      }
    end
    self._request = nil
    self._options = nil
    self._staged = {}
    self._lastStaged = nil
    self._actorIndex = 1
    self._targetCandidates = nil
    self._pendingMoveId = nil
    self._mode = "outcome"
    self._notice = nil
    self._child = nil
    return
  end
  if self._mode == "child" and self._subflows:status().active then
    return
  end
  if self._pendingRequest ~= nil then
    local request = self._pendingRequest --[[@as table<string, unknown>]]
    -- The lesson's throwing turn prints its prompt at text speed and opens
    -- the command menu once the printer finishes
    -- (battle_controller_opponent.c PRINT_PROMPT then WAIT_PROMPT).
    if
      self._tutorial
      and self._tutorialStep == TUTORIAL_THROW_STEP
      and self._tutorialPrompted ~= request.requestId
      and self:_modeForOptions(request.options --[[@as table<string, unknown>?]]) == "command"
    then
      self._tutorialPrompted = request.requestId --[[@as integer]]
      self._timeline:announce(self:_tutorialThrowPrompt(), false, 0)
      return
    end
    -- An ordinary action command is exposed only once every move the
    -- roster can select has its effect usable and its entry points'
    -- first-painted art resolves; preparation keeps advancing meanwhile.
    -- Forced, learning, and terminal decisions keep their own readiness
    -- rules.
    if
      self:_modeForOptions(request.options --[[@as table<string, unknown>?]]) == "command"
      and (not entryArtReady or not self._assets:predictedEffectsReady())
    then
      return
    end
    self._pendingRequest = nil
    self._request = request
    self._options = request.options --[[@as table<string, unknown>?]]
    -- A fresh packet owns fresh staged choices: obsolete staged fragments never
    -- answer a new request identity.
    self._staged = {}
    self._lastStaged = nil
    self._actorIndex = 1
    self:_enterActorPrompt()
  end
end

---@param view table<string, unknown> detached final view under reconciliation
function BattleScreenState:_reconcile(view)
  local known = {}
  for _, id in ipairs(self._timeline:order()) do
    known[id] = true
  end
  local function apply(records)
    if type(records) ~= "table" then
      return
    end
    for _, record in ipairs(records) do
      if type(record) == "table" and type(record.combatant) == "number" then
        self._timeline:reconcileBattler(record --[[@as table<string, unknown>]], known[
          record.combatant --[[@as integer]]
        ] == true)
      end
    end
  end
  apply(view.own)
  apply(view.foes)
end

---@param values unknown staged palette words
---@param count integer native plane size
---@param plane string native plane name
---@return integer[] copied RGB555 words
local function copyEncounterPalette(values, count, plane)
  assert(type(values) == "table" and #values == count, plane .. " source has its native word count")
  local words = {}
  for index = 1, count do
    words[index] = values[index]
  end
  return words
end

---@param values unknown staged sparse native RGB555 palette words keyed by one-based slot
---@param plane string native plane name
---@return table<integer, integer> copied defined RGB555 words
local function copySparseEncounterPalette(values, plane)
  assert(type(values) == "table", plane .. " source carries its defined native words")
  local words = {}
  for index, word in pairs(values) do
    words[index] = word
  end
  return words
end

---@param sources table<string, { firstSlot: integer, words: integer[] }> static staged banks
---@param ballSources table<string, integer[]> selected ball palettes by semantic selector
---@param trainerSources table<string, integer[]> selected trainer palettes by semantic selector
---@param layout { contextualBase: integer, trainers: { selector: string, role: string, participant: integer?, firstSlot: integer, bankCount: integer, sourceIndexPaths: table<string, string> }[], balls: { selector: string, battlerId: integer, firstSlot: integer, sourceIndexPaths: table<string, string> }[] } accepted native resource order
---@return table<integer, integer> prefill sparse one-based MAIN_OBJ words
---@return table<integer, integer> postfill sparse one-based MAIN_OBJ words
local function mainObjSourcesOf(sources, ballSources, trainerSources, layout)
  assert(type(sources) == "table", "staged battle palettes carry static MAIN_OBJ source banks")
  assert(type(ballSources) == "table", "staged battle palettes carry selected ball source words")
  assert(type(trainerSources) == "table", "staged battle palettes carry selected trainer source words")
  assert(type(layout) == "table", "the scene handoff carries accepted native resource order")
  assert(
    type(layout.contextualBase) == "number" and layout.contextualBase % 1 == 0,
    "the scene handoff carries its contextual palette base"
  )
  local words = {}
  local function copyBank(source)
    assert(type(source) == "table" and type(source.words) == "table", "MAIN_OBJ source bank has words")
    assert(type(source.firstSlot) == "number", "MAIN_OBJ source bank has a physical slot")
    for offset, word in ipairs(source.words) do
      local index = source.firstSlot + offset
      assert(words[index] == nil, "distinct MAIN_OBJ resources do not alias a physical slot")
      words[index] = word
    end
  end
  for _, source in pairs(sources) do
    copyBank(source)
  end
  assert(type(layout.balls) == "table", "battle launch carries ordered active ball sources")
  local expectedBallSlot = layout.contextualBase --[[@as integer]]
  for _, ball in ipairs(layout.balls) do
    assert(type(ball) == "table" and type(ball.selector) == "string", "active ball layout names its source")
    assert(type(ball.battlerId) == "number", "active ball layout preserves its native battler id")
    assert(ball.firstSlot == expectedBallSlot, "active ball layout carries its native upload slot")
    local paletteWords = assert(ballSources[ball.selector], "active ball palette is staged for its semantic selector")
    assert(#paletteWords == 16, "each active ball palette occupies one native bank")
    copyBank({ firstSlot = ball.firstSlot, words = paletteWords })
    expectedBallSlot = expectedBallSlot + 16
  end
  assert(type(layout.trainers) == "table", "battle launch carries ordered trainer insertions")
  local postFillWords = {}
  local nextTrainerSlot = expectedBallSlot
  for _, trainer in ipairs(layout.trainers) do
    assert(type(trainer) == "table" and type(trainer.selector) == "string", "trainer layout names its source")
    assert(trainer.firstSlot == nextTrainerSlot, "trainer layout carries its native upload slot")
    local paletteWords = assert(trainerSources[trainer.selector], "trainer palette is staged for its semantic selector")
    assert(#paletteWords % 16 == 0, "trainer palettes contain complete native banks")
    assert(trainer.bankCount == #paletteWords / 16, "trainer layout preserves its loaded bank count")
    for offset, word in ipairs(paletteWords) do
      local index = trainer.firstSlot + offset
      assert(postFillWords[index] == nil, "trainer insertions occupy distinct post-fill slots")
      postFillWords[index] = word
    end
    nextTrainerSlot = trainer.firstSlot + #paletteWords
  end
  return words, postFillWords
end

-- Copies the strict source buffers staged with the selected scene. The
-- source-class fact comes from accepted battle admission, never from art.
---@param layer table<string, unknown> staged battle scene layer
---@param fadeBlack boolean true while the staged fade targets black
---@param restoreType string accepted native restore class
---@param safariHud boolean? true when the launch uploads the safari bank instead of the ordinary terrain run
---@return table<string, unknown> detached source buffers, fill, and restore class
local function encounterSourceOf(layer, fadeBlack, restoreType, safariHud)
  local source = assert(layer.paletteSource, "staged battle scene has native palette source data")
  assert(type(source) == "table", "native palette source data is a record")
  assert(type(source.initialDisplayed) == "table", "staged native palettes include initial displayed lower planes")
  local white = 31 + 31 * 32 + 31 * 1024
  assert(
    type(restoreType) == "string" and restoreType ~= "",
    "accepted battle admission supplies a native palette restore class"
  )
  -- Safari launches upload the member81 bank at the terrain run and
  -- shift the terrain words one bank later; ordinary launches never
  -- upload the safari candidate. The selection copies the source
  -- table so the staged scene record itself never mutates.
  local stagedSources = assert(source.mainObjSources, "staged MAIN_OBJ sources carry their banks")
  local selectedSources = {}
  for key, value in pairs(stagedSources) do
    selectedSources[key] = value
  end
  if safariHud == true then
    assert(selectedSources.safariHud ~= nil, "safari launches stage their ball-counter palette bank")
    local terrain = assert(selectedSources.terrain, "staged MAIN_OBJ sources carry the terrain bank")
    selectedSources.terrain = { firstSlot = 48, words = terrain.words }
  else
    selectedSources.safariHud = nil
  end
  local acceptedLayout = assert(layer.nativePaletteLayout, "the scene handoff carries accepted MAIN_OBJ resource order")
  local mainObj, mainObjPostFill = mainObjSourcesOf(
    selectedSources,
    layer.mainObjBallPaletteSources,
    layer.mainObjTrainerPaletteSources,
    acceptedLayout
  )
  return {
    mainBg = copyEncounterPalette(source.mainBg, 256, "mainBg"),
    mainObj = mainObj,
    mainObjPostFill = copySparseEncounterPalette(mainObjPostFill, "mainObjPostFill"),
    subBgOpaque = copyEncounterPalette(source.subBgOpaque, 256, "subBgOpaque"),
    subObjOpaque = copySparseEncounterPalette(source.subObjOpaque, "subObjOpaque"),
    initialDisplayed = {
      subBg = copyEncounterPalette(source.initialDisplayed.subBg, 256, "initialDisplayed.subBg"),
      subObj = copySparseEncounterPalette(source.initialDisplayed.subObj, "initialDisplayed.subObj"),
    },
    fill = fadeBlack and 0 or white,
    restoreType = restoreType,
  }
end

-- Packs the exact displayed intro palette: every main-background word
-- through the authoritative 5-to-8-bit decode with opaque colors.
-- All 256 slots sample every frame, so a missing word fails loudly.
---@param words integer[] displayed main BG RGB555 words, 256 entries
---@return string exact 256-slot RGBA8 palette bytes
local function exactIntroPaletteBytes(words)
  local out = {}
  for slot = 0, 255 do
    local word = assert(words[slot + 1], "intro palette samples its displayed main background word " .. slot)
    local color = Rgb555.decode(word)
    out[#out + 1] = string.char(color.r, color.g, color.b, 255)
  end
  return table.concat(out)
end

-- Packs the exact displayed palette for the sampled slots: referenced
-- words through the authoritative 5-to-8-bit decode with opaque
-- colors, unreferenced gaps zeroed. A sampled slot without a displayed
-- word fails loudly instead of sampling a neighboring color.
---@param words table<integer, integer> displayed RGB555 words keyed by one-based palette slot
---@param used table<integer, boolean> sampled slots keyed by one-based palette slot
---@param plane string source-index plane name for diagnostics
---@return string exact 256-slot RGBA8 palette bytes
local function exactPaletteBytes(words, used, plane)
  local out = {}
  for slot = 0, 255 do
    if not used[slot + 1] then
      out[#out + 1] = "\0\0\0\0"
    else
      local word = words[slot + 1]
      assert(word ~= nil, plane .. " palette sample names a displayed word for slot " .. slot)
      local color = Rgb555.decode(word)
      out[#out + 1] = string.char(color.r, color.g, color.b, 255)
    end
  end
  return table.concat(out)
end

-- Returns the held faded intro upload without a later disposal
-- double-release: draws fall back to the static intro lease afterwards.
function BattleScreenState:_releaseFadedIntro()
  if self._fadedIntroImage ~= nil then
    self._assets:releaseFadedIntro()
    self._fadedIntroImage = nil
  end
  self._fadedIntroFrame = nil
  self._fadedIntroSource = nil
  self._fadedIntroPaletteWords = nil
end

-- Samples one encounter frame of the unbaked intro plane through the
-- published main-background palette and uploads a changed generation,
-- holding the sampler handle for draws. The immutable source indices
-- upload once while each displayed palette uploads as a tiny exact
-- image. A missing adapter is explicit headless mode; a configured
-- upload failure fails the battle screen.
---@param snapshot table<string, unknown> staged per-plane palette state under drawing
---@param frame integer encounter frame under drawing
function BattleScreenState:_renderFadedIntro(snapshot, frame)
  local mainBg = assert(snapshot.mainBg, "encounter snapshots carry the main background plane")
  local index = self._scene:introIndexRaster()
  local source = self._fadedIntroSource
  if source == nil or source.pixels ~= index.pixels then
    source = {
      id = "battle-intro:" .. self._sceneKey,
      width = index.width,
      height = index.height,
      pixels = index.pixels,
    }
  end
  local sameSource = self._fadedIntroSource ~= nil and self._fadedIntroSource.pixels == index.pixels
  if self._fadedIntroImage ~= nil and sameSource and self._fadedIntroPaletteWords ~= nil then
    local unchanged = true
    for slot = 1, 256 do
      if self._fadedIntroPaletteWords[slot] ~= mainBg[slot] then
        unchanged = false
        break
      end
    end
    if unchanged then
      self._fadedIntroFrame = frame
      return
    end
  end
  local palette = exactIntroPaletteBytes(mainBg)
  local image, failure = self._assets:fadedIntro(source, palette)
  if image == nil then
    if failure ~= nil then
      self._mode = "failed"
      self._error = "battle scene " .. self._sceneKey .. " failed: " .. failure
      return
    end
    self._fadedIntroUnavailable = true
    self:_releaseFadedIntro()
    return
  end
  self._fadedIntroImage = image
  self._fadedIntroSource = source
  self._fadedIntroFrame = frame
  self._fadedIntroPaletteWords = {}
  for slot = 1, 256 do
    self._fadedIntroPaletteWords[slot] = mainBg[slot]
  end
end

-- Tracks the published encounter fade with exactly one intro upload per
-- changing frame: renders while the fade runs, reuses the settled upload
-- across the still frames and past the late fade, and releases back to
-- the static lease once the task ends. Runs on fixed updates only, ahead
-- of the cue player, so the resolved plan and its intro image name the
-- same published frame. Never from draws.
function BattleScreenState:_updateFadedIntro()
  self:_invalidatePublishedView()
  if self._assets:isHeadless() then
    self._fadedIntroUnavailable = true
    self:_releaseFadedIntro()
    return
  end
  if self._timeline == nil then
    self:_releaseFadedIntro()
    return
  end
  local opening = self._timeline:borrowOpeningPresentation()
  local frame = type(opening) == "table" and opening.encounterFrame or nil
  local snapshot = type(opening) == "table" and opening.encounterPalette or nil
  if type(frame) ~= "number" or type(snapshot) ~= "table" or not self._scene:hasIntro() then
    self:_releaseFadedIntro()
    return
  end
  if self._fadedIntroUnavailable or self._mode == "failed" then
    return
  end
  if self._fadedIntroImage ~= nil and self._fadedIntroPaletteWords ~= nil then
    local mainBg = assert(snapshot.mainBg, "encounter snapshots carry the main background plane")
    local unchanged = true
    for index = 1, 256 do
      if self._fadedIntroPaletteWords[index] ~= mainBg[index] then
        unchanged = false
        break
      end
    end
    if unchanged then
      self._fadedIntroFrame = frame
      return
    end
  end
  self:_renderFadedIntro(snapshot, frame)
end

---@param palette table<string, unknown> current native plane palette snapshot
---@param plane string source-index plane name
---@return table<integer, integer> displayed RGB555 words for the selected plane
local function encounterPlaneWords(palette, plane)
  local words = palette[plane]
  assert(type(words) == "table", "source-index art names a displayed native palette plane")
  return words --[[@as table<integer, integer>]]
end

---@param layer table<string, unknown> staged scene owning its exact-demand source reader
---@param descriptor table<string, unknown> direct source-index pixels or a staged path
---@return table<string, unknown> staged source-index map
local function encounterSourceMap(layer, descriptor)
  local sourceMapFor = assert(layer.sourceMapFor, "battle scene carries its exact source-map reader")
  return sourceMapFor(descriptor)
end

-- Enumerates the palette slots one source-index map actually samples:
-- opaque pixels name their slot through the red channel while transparent
-- coverage names none. Runs once per acquired source identity; the fixed
-- 256-entry set stays private to the per-key signature below.
---@param pixels string source-index RGBA8 bytes
---@return table<integer, boolean> used slots keyed by one-based palette slot
local function usedPaletteSlots(pixels)
  local used = {}
  for slot = 1, 256 do
    used[slot] = false
  end
  for offset = 1, #pixels, 4 do
    if string.byte(pixels, offset + 3) ~= 0 then
      used[string.byte(pixels, offset) + 1] = true
    end
  end
  return used
end

---@param requests table<string, { uploadKey: string, source: table<string, unknown>, palette: string }> pending image replacements
---@param sourceKey string existing renderer drawable key or battle-private frame key
---@param sourceMap table<string, unknown> validated source-index map
---@param palette table<string, unknown> current native palette snapshot
---@param sceneKey string selected scene identity
---@param rasterCache table<string, { sourceMap: table<string, unknown>, source: table<string, unknown>, used: table<integer, boolean>, words: table<integer, integer>, palette: string }> cached indexed sources with used-slot signatures
local function addEncounterPaletteRequest(requests, sourceKey, sourceMap, palette, sceneKey, rasterCache)
  local plane = sourceMap.plane
  assert(type(plane) == "string" and plane ~= "", "source map names its native plane")
  local pixels = sourceMap.pixels
  assert(type(pixels) == "string", "source map carries indexed RGBA8 bytes")
  local width = sourceMap.width
  assert(type(width) == "number", "source map carries its width")
  local height = sourceMap.height
  assert(type(height) == "number", "source map carries its height")
  local paletteWords = encounterPlaneWords(palette, plane)
  local cached = rasterCache[sourceKey]
  local sameSource = cached ~= nil and cached.sourceMap == sourceMap
  local used = sameSource and cached.used or usedPaletteSlots(pixels)
  local changed = not sameSource
  local sampled = {}
  for slot = 1, 256 do
    if used[slot] then
      local word = paletteWords[slot]
      assert(word ~= nil, plane .. " palette sample names a displayed word for slot " .. (slot - 1))
      sampled[slot] = word
      if not changed and cached.words[slot] ~= word then
        changed = true
      end
    end
  end
  local source
  if sameSource then
    source = cached.source
  else
    source = { id = sourceKey, width = width, height = height, pixels = pixels }
  end
  local paletteBytes
  if changed then
    paletteBytes = exactPaletteBytes(paletteWords, used, plane)
  else
    paletteBytes = cached.palette
  end
  rasterCache[sourceKey] = {
    sourceMap = sourceMap,
    source = source,
    used = used,
    words = sampled,
    palette = paletteBytes,
  }
  local uploadKey = "battle-palette:" .. sceneKey .. ":" .. sourceKey
  requests[sourceKey] = { uploadKey = uploadKey, source = source, palette = paletteBytes }
end

-- Names the descriptor identity behind one visible palette candidate: a
-- staged path with its plane override for file-backed maps, the embedded
-- descriptor table itself for direct pixel maps. Compared by identity,
-- never by scanning bytes.
---@param descriptor table<string, unknown> visible source-index descriptor
---@return string|table<string, unknown> variant identity behind the fast-path skip
local function paletteDescriptorVariant(descriptor)
  assert(type(descriptor) == "table", "visible source-index drawable carries a strict descriptor")
  if type(descriptor.pixels) == "string" then
    return descriptor
  end
  local path = descriptor.path
  assert(type(path) == "string" and path ~= "", "source-index descriptor names its map")
  return "path:" .. path .. "\nplane:" .. tostring(descriptor.plane)
end

-- Samples only the source-indexed 2D drawables the upcoming draw can
-- sample: the visible terrain slides, the occupied HUD family, the shown
-- gauges, the current lower menu layer with its press and touch variant,
-- and the genuinely visible trainer and ball frames. The upload batch
-- publishes as one holder update; an unchanged palette version with an
-- identical visible set only advances the published frame.
function BattleScreenState:_updateEncounterPaletteDrawables()
  self:_invalidatePublishedView()
  local opening = nil
  if self._timeline ~= nil then
    self._paletteOpeningScratch = self._timeline:openingPresentation(self._paletteOpeningScratch)
    opening = self._paletteOpeningScratch
  end
  local palette = type(opening) == "table" and opening.encounterPalette or nil
  local layer = self._assets:sceneLayer()
  if self._assets:isHeadless() then
    self._paletteRasterCache = {}
    self._paletteCommitted = nil
    self._paletteSceneLayer = nil
    local cleared, failure = self._assets:updatePaletteDrawables({})
    if not cleared then
      self._mode = "failed"
      self._error = failure
      self._paletteDrawableFrame = nil
    else
      self._paletteDrawableFrame = type(palette) == "table" and type(opening) == "table" and opening.encounterFrame
        or nil
    end
    return
  end
  if type(palette) ~= "table" or type(layer) ~= "table" or self._mode == "failed" then
    if type(opening) == "table" then
      for _, slide in ipairs(opening.trainerSlides or {}) do
        slide.paletteDrawableKey = nil
      end
      if type(opening.ballThrow) == "table" then
        opening.ballThrow.paletteDrawableKey = nil
      end
    end
    self._paletteRasterCache = {}
    self._paletteCommitted = nil
    self._paletteSceneLayer = nil
    local cleared, failure = self._assets:updatePaletteDrawables({})
    if not cleared then
      self._mode = "failed"
      self._error = failure
    end
    self._paletteDrawableFrame = nil
    return
  end
  if layer ~= self._paletteSceneLayer then
    -- A replaced staged scene drops every cached signature: same-keyed
    -- art from the previous scene never satisfies the new scene.
    self._paletteSceneLayer = layer
    self._paletteRasterCache = {}
    self._paletteCommitted = nil
  end
  -- Visible candidates collect first so the fast path can compare the
  -- exact key and descriptor set before opening any source map.
  local candidates = {} ---@type { sourceKey: string, descriptor: table<string, unknown>, variant: string|table<string, unknown> }[]
  local function addDescriptor(sourceKey, descriptor)
    assert(type(descriptor) == "table", "visible source-index drawable carries a strict descriptor")
    candidates[#candidates + 1] = {
      sourceKey = sourceKey,
      descriptor = descriptor,
      variant = paletteDescriptorVariant(descriptor),
    }
  end
  -- Terrain slides draw per-side artwork only while a slide of that side
  -- stays visible, so a hidden side keeps its static lease.
  local terrainVisible = { player = false, foe = false } ---@type table<string, boolean>
  local terrainSlides = type(opening) == "table" and opening.terrainSlides or nil
  if type(terrainSlides) == "table" then
    for _, slide in ipairs(terrainSlides) do
      if type(slide) == "table" and slide.visible == true then
        if slide.role == "player" then
          terrainVisible.player = true
        elseif slide.role == "foe" then
          terrainVisible.foe = true
        end
      end
    end
  end
  local terrainSprites = layer.terrainSprites --[[@as table<string, table<string, unknown>>]]
  for _, side in ipairs({ "player", "foe" }) do
    if terrainVisible[side] then
      local sprite = assert(terrainSprites[side], "battle scene carries both terrain sprites")
      local sourceKey = "scene-terrain:" .. self._sceneKey .. ":" .. side
      local descriptor = assert(sprite.sourceIndices, "terrain sprite carries source-index bytes")
      if self._kind == "safari" then
        -- Safari uploads shift the terrain run one bank later: the
        -- staged slot-48 variant names the same indices there.
        local variants = assert(descriptor.variants, "safari terrain sprites stage their shifted slot variant")
        local variant = assert(variants["slot:48"], "safari terrain sprites stage their shifted slot variant")
        descriptor = {
          path = variant.path,
          format = descriptor.format,
          plane = descriptor.plane,
          width = descriptor.width,
          height = descriptor.height,
        }
      end
      addDescriptor(sourceKey, descriptor)
    end
  end
  local menuSections = self._manifest.menus --[[@as table<string, unknown>]]
  local activeLayout = nil
  if self._mode == "moves" then
    activeLayout = "moves"
  elseif self._mode == "target" then
    activeLayout = "target"
  elseif self._mode == "shift" or self._mode == "use-next" or self._mode == "confirm" then
    -- The held offers answer through the source two-option planes.
    activeLayout = "two-option"
  else
    activeLayout = "command"
  end
  if activeLayout ~= nil then
    local sectionName = activeLayout == "two-option" and "twoOption" or activeLayout
    local section = assert(menuSections[sectionName], "active lower menu has a staged source section")
    local screens = assert(section.screens, "active lower menu carries source screens")
    local background =
      assert(BattlePresentationCache.parseSceneKey(self._sceneKey), "scene key is canonical").background
    local touch = type(self._armed) == "table"
        and self._armed.id == "dialogue"
        and self._armed.pointerId ~= nil
        and ":touch"
      or ""
    for index, screen in ipairs(screens) do
      local key = "menu:" .. activeLayout .. ":screen:" .. tostring(index) .. "@" .. background .. touch
      addDescriptor(key, assert(screen.sourceIndices, "visible lower menu screen carries source indices"))
      local armed = self._armed
      -- The held offers arm their cells under their own input scope while
      -- the shared source two-option planes own the feedback art.
      local armedScope = type(armed) == "table"
          and (armed.scope == "shift" or armed.scope == "use-next")
          and "two-option"
        or (type(armed) == "table" and armed.scope or nil)
      if type(armed) == "table" and armedScope == activeLayout then
        for _, id in ipairs(self:_pressGroup(armed) or { armed.id }) do
          local feedback = type(screen.feedback) == "table" and screen.feedback[id] or nil
          local patch = type(feedback) == "table" and feedback.pressed or nil
          if type(patch) == "table" then
            addDescriptor(
              "menu:" .. activeLayout .. ":feedback:" .. id .. ":pressed",
              assert(patch.sourceIndices, "visible menu feedback art carries source indices")
            )
          end
        end
      end
      local targetButtons = screen.targetButtons --[[@as table<string, table<string, table<string, unknown>>>?]]
      local targetMenu = self._targetCandidates ~= nil and self._targetMenu or nil
      if activeLayout == "target" and targetButtons ~= nil and targetMenu ~= nil then
        for _, kind in ipairs({ "empty", "frames" }) do
          local patches = targetButtons[kind]
          if patches ~= nil then
            for targetIndex = 0, 3 do
              local id = "target:" .. tostring(targetIndex)
              if (targetMenu.hits[id] == true) == (kind == "frames") then
                addDescriptor(
                  "menu:target:" .. kind .. ":" .. id,
                  assert(patches[id].sourceIndices, "visible target button art carries source indices")
                )
              end
            end
          end
        end
        if targetButtons.links ~= nil then
          for _, id in ipairs(targetMenu.links) do
            addDescriptor(
              "menu:target:links:" .. id,
              assert(targetButtons.links[id].sourceIndices, "visible target link art carries source indices")
            )
          end
        end
      end
      if activeLayout == "moves" and type(screen.moveButtons) == "table" then
        local movesBySlot = {}
        for _, move in ipairs(self:_moves()) do
          if type(move.slot) == "number" then
            movesBySlot[move.slot] = move
          end
        end
        for slotIndex, button in ipairs(screen.moveButtons) do
          local slot = slotIndex - 1
          local move = movesBySlot[slot]
          local variant = "empty"
          local indices = button.sourceIndices
          local descriptorForButton = type(indices) == "table" and indices.empty or nil
          if type(move) == "table" and move.name ~= nil then
            local state = type(armed) == "table" and armed.id == "move:" .. tostring(slot) and "pressed" or "normal"
            local typeName = move.moveType --[[@as string]]
            assert(type(typeName) == "string", "visible move has its type")
            local typeKey = typeName:lower()
            variant = typeKey .. ":" .. state
            local states = type(indices) == "table" and type(indices.types) == "table" and indices.types[typeKey] or nil
            descriptorForButton = type(states) == "table" and states[state] or nil
          end
          addDescriptor(
            "menu:moves:move-button:" .. tostring(slot) .. ":" .. variant,
            assert(descriptorForButton, "visible move-button art carries source indices")
          )
        end
      end
    end
  end
  -- Health boxes follow the same slot occupancy the renderer draws: the
  -- live singles leads for singles battles, the live claimed roles for
  -- doubles battles, and the compact first-per-side records where they
  -- could still draw. Never a live-count heuristic.
  local hud = self._manifest.hud --[[@as table<string, unknown>]]
  local rosterView = self._paletteRosterScratch
  rosterView.battlers = self._timeline:battlers(rosterView.battlers)
  local players, enemies = BattleViewRoster.liveSides(rosterView)
  local playerOrder = BattleViewRoster.claimedPositions(rosterView, true)
  local enemyOrder = BattleViewRoster.claimedPositions(rosterView, false)
  if #players > 1 or #enemies > 1 or #playerOrder >= 2 or #enemyOrder >= 2 then
    local doublesSections = hud.doubles --[[@as table<string, unknown>]]
    for index, battler in ipairs(enemies) do
      if battler.hudVisible ~= false then
        local slot = BattleViewRoster.claimedIndex(enemyOrder, battler, index)
        local art = slot == 1 and "hud:enemy-left" or slot == 2 and "hud:enemy-right" or nil
        local field = slot == 1 and "enemyLeft" or slot == 2 and "enemyRight" or nil
        if art ~= nil and field ~= nil then
          local section = assert(doublesSections[field], "battle manifest carries source doubles HUD art")
          addDescriptor(art, assert(section.sourceIndices, "visible HUD art carries source indices"))
        end
      end
    end
    for index, battler in ipairs(players) do
      if battler.hudVisible ~= false then
        local slot = BattleViewRoster.claimedIndex(playerOrder, battler, index)
        local art = slot == 1 and "hud:player-left" or slot == 2 and "hud:player-right" or nil
        local field = slot == 1 and "playerLeft" or slot == 2 and "playerRight" or nil
        if art ~= nil and field ~= nil then
          local section = assert(doublesSections[field], "battle manifest carries source doubles HUD art")
          addDescriptor(art, assert(section.sourceIndices, "visible HUD art carries source indices"))
        end
      end
    end
  else
    local firstPlayer, firstEnemy = BattleViewRoster.firstPerSide(rosterView)
    if
      (players[1] ~= nil and players[1].hudVisible ~= false)
      or (
        type(firstPlayer) == "table"
        and firstPlayer.hudVisible ~= false
        and (firstPlayer.visible ~= false or firstPlayer.hudVisible == true)
      )
    then
      if self._kind == "safari" then
        local section = assert(hud.safari, "battle manifest carries source HUD art")
        addDescriptor("hud:safari", assert(section.sourceIndices, "visible HUD art carries source indices"))
      else
        local section = assert(hud.player, "battle manifest carries source HUD art")
        addDescriptor("hud:player", assert(section.sourceIndices, "visible HUD art carries source indices"))
      end
    end
    if
      (enemies[1] ~= nil and enemies[1].hudVisible ~= false)
      or (
        type(firstEnemy) == "table"
        and firstEnemy.hudVisible ~= false
        and (firstEnemy.visible ~= false or firstEnemy.hudVisible == true)
      )
    then
      local section = assert(hud.enemy, "battle manifest carries source HUD art")
      addDescriptor("hud:enemy", assert(section.sourceIndices, "visible HUD art carries source indices"))
    end
  end
  -- The keypad cursor draws only over an input-mode menu with a live
  -- highlight behind keyboard input; other modes sample no cursor art.
  if
    self._keyboardFocus
    and (self._mode == "command" or self._mode == "moves" or self._mode == "target")
    and type(self._selection) == "string"
  then
    local cursor = hud.cursor
    assert(type(cursor) == "table", "keyboard focus carries staged cursor art")
    addDescriptor("cursor", assert(cursor.sourceIndices, "visible cursor art carries source indices"))
  end
  -- Party rows follow the opening visibility the renderer draws: the
  -- player row once shown, the trainer-battle enemy row only while the
  -- ceremony reveals it. Wild battles never sample an enemy row.
  if type(opening) == "table" and opening.playerGaugeVisible == true then
    local playerGauge = assert(hud.partyGauges[2], "battle manifest carries the player party gauge")
    addDescriptor("gauges:player", assert(playerGauge.sourceIndices, "visible party gauge art carries source indices"))
  end
  if self._kind ~= "wild" and type(opening) == "table" and opening.enemyGaugeVisible == true then
    local enemyGauge = assert(hud.partyGauges[1], "battle manifest carries the enemy party gauge")
    addDescriptor("gauges:enemy", assert(enemyGauge.sourceIndices, "visible party gauge art carries source indices"))
  end
  if type(opening) == "table" then
    for _, slide in ipairs(opening.trainerSlides or {}) do
      slide.paletteDrawableKey = nil
      local drawableKey = slide.drawableKey
      local selectedPath = type(slide.sourceIndexPaths) == "table" and slide.sourceIndexPaths[drawableKey] or nil
      if slide.visible == true and type(selectedPath) == "string" then
        local key = "battle-palette:trainer:" .. tostring(slide.paletteLayoutIndex) .. ":" .. tostring(drawableKey)
        slide.paletteDrawableKey = key
        addDescriptor(key, { path = selectedPath })
      end
    end
    local ball = opening.ballThrow
    if type(ball) == "table" then
      ball.paletteDrawableKey = nil
      -- Safari projectiles are transient occurrence actors: like a
      -- capture throw's item ball they draw their staged color cell
      -- directly (the renderer falls back to drawableKey when no
      -- palette key is published) and never enroll in the encounter
      -- palette, idle or mid-flight.
      local projectileKey = type(ball.selector) == "string" and ball.selector:match("^safari%-projectile:(%a+)$") or nil
      if projectileKey == nil and ball.visible == true and ball.combatant ~= nil then
        -- A send-out ball samples the MAIN_OBJ instance inserted for its
        -- own battler. A capture throw's item ball has no battler instance
        -- and keeps its staged palette.
        local selector = ball.selector --[[@as string]]
        assert(type(selector) == "string", "visible ball throw names its selector")
        local ballKey = selector:match("^ball:([%w_]+)$")
        assert(ballKey ~= nil, "visible ball throw uses a staged ball selector")
        local frameKey =
          assert(type(ball.drawableKey) == "string" and ball.drawableKey, "visible ball throw names its staged cell")
        local ballLayout = assert(layer.nativePaletteLayout, "ball throw has its accepted physical palette layout")
        local selected = nil
        for _, candidate in ipairs(ballLayout.balls) do
          if candidate.battlerId == ball.combatant then
            selected = candidate
            break
          end
        end
        assert(
          selected ~= nil and selected.selector == selector,
          "visible send-out ball resolves to its battler's native palette instance"
        )
        local selectedPath =
          assert(selected.sourceIndexPaths[frameKey], "visible ball cell has a selected slot variant")
        local key = "battle-palette:ball:" .. tostring(selected.firstSlot) .. ":" .. frameKey
        ball.paletteDrawableKey = key
        addDescriptor(key, { path = selectedPath })
      end
    end
  end
  table.sort(candidates, function(first, second)
    return first.sourceKey < second.sourceKey
  end)
  local committed = self._paletteCommitted
  local version = palette.version
  local identical = type(version) == "number"
    and committed ~= nil
    and committed.version == version
    and #committed.entries == #candidates
  if identical then
    local entries = assert(committed, "the committed visible set is staged").entries
    for index, candidate in ipairs(candidates) do
      local entry = entries[index]
      if entry.key ~= candidate.sourceKey or entry.variant ~= candidate.variant then
        identical = false
        break
      end
    end
  end
  assert(type(opening) == "table", "palette images publish within an active encounter opening")
  local frame = opening.encounterFrame
  assert(type(frame) == "number", "palette images publish against their encounter frame")
  if identical then
    -- Neither the visible set nor the displayed palette version moved:
    -- no source map, raster, or image work, only the published frame.
    self._paletteDrawableFrame = frame
    return
  end
  local requests = {} ---@type table<string, { uploadKey: string, source: table<string, unknown>, palette: string }>
  for _, candidate in ipairs(candidates) do
    addEncounterPaletteRequest(
      requests,
      candidate.sourceKey,
      encounterSourceMap(layer, candidate.descriptor),
      palette,
      self._sceneKey,
      self._paletteRasterCache
    )
  end
  local published, failure = self._assets:updatePaletteDrawables(requests)
  if not published then
    self._mode = "failed"
    self._error = failure
    self._paletteDrawableFrame = nil
    self._paletteCommitted = nil
    return
  end
  for sourceKey in pairs(self._paletteRasterCache) do
    if requests[sourceKey] == nil then
      self._paletteRasterCache[sourceKey] = nil
    end
  end
  local entries = {}
  for _, candidate in ipairs(candidates) do
    entries[#entries + 1] = { key = candidate.sourceKey, variant = candidate.variant }
  end
  self._paletteCommitted = { version = version, entries = entries }
  self._paletteDrawableFrame = frame
end

-- Captures the launch's accepted MAIN_OBJ resource order once at scene handoff.
-- Render snapshots only borrow this staged layout and never create asset demand.
function BattleScreenState:_stageNativePaletteLayout()
  local latestView = self._pendingFinal or self._latestView
  local sceneAssets = self._assets:sceneLayer()
  if type(latestView) ~= "table" or type(sceneAssets) ~= "table" then
    return false
  end
  -- Staged manifest entries never retire during a launch, so a view
  -- whose leaves staged once is never rechecked.
  if self._leavesStagedView ~= latestView then
    if not self:_launchLeavesStaged({ latestView }) then
      return false
    end
    self._leavesStagedView = latestView
  end
  if self._nativePaletteLayoutReady and type(sceneAssets.nativePaletteLayout) == "table" then
    return true
  end
  local trainerPictures = {} ---@type string[]
  -- Safari launches upload the ball-counter bank before the
  -- contextual runs, so balls and trainers start one bank later
  -- than in ordinary launches (their staged slot variants cover it).
  local contextualBase = self._kind == "safari" and 64 or 48
  local nativePaletteLayout = { trainers = {}, balls = {}, contextualBase = contextualBase }
  if type(latestView) == "table" then
    local playerTrainer = latestView.playerTrainer
    if type(playerTrainer) == "table" and type(playerTrainer.classKey) == "string" then
      local selector = "back:" .. playerTrainer.classKey
      trainerPictures[#trainerPictures + 1] = selector
      nativePaletteLayout.trainers[#nativePaletteLayout.trainers + 1] = {
        selector = selector,
        role = "player",
      }
    end
    local hasTrainerFoe = false
    local foeTrainerParticipants = {} ---@type { participant: integer }[]
    local ownParticipantCount = 0
    for _, participant in ipairs(latestView.participants or {}) do
      if type(participant) == "table" and participant.side == 1 then
        ownParticipantCount = ownParticipantCount + 1
      elseif
        type(participant) == "table"
        and participant.side == 2
        and type(participant.controller) == "string"
        and participant.controller:match("^trainer:")
      then
        hasTrainerFoe = true
        foeTrainerParticipants[#foeTrainerParticipants + 1] = {
          participant = assert(participant.participant, "trainer participant has its accepted identity"),
        }
      end
    end
    assert(ownParticipantCount <= 1, "multi-side player trainer insertion requires explicit ordered actor records")
    if hasTrainerFoe then
      assert(
        type(playerTrainer) == "table" and type(playerTrainer.classKey) == "string",
        "trainer battles carry the selected player trainer class"
      )
      local foeTrainers = latestView.foeTrainers
      assert(type(foeTrainers) == "table" and #foeTrainers > 0, "trainer battles carry accepted foe trainer records")
      assert(
        #foeTrainerParticipants == #foeTrainers,
        "accepted foe trainer records map one-to-one to trainer participants"
      )
      local backSelector = "back:" .. playerTrainer.classKey
      assert(nativePaletteLayout.trainers[1].selector == backSelector, "player trainer palette precedes foe insertions")
      for index, trainer in ipairs(foeTrainers) do
        assert(
          type(trainer) == "table" and type(trainer.classKey) == "string",
          "foe trainer records carry semantic classes"
        )
        local selector = "front:" .. trainer.classKey
        trainerPictures[#trainerPictures + 1] = selector
        nativePaletteLayout.trainers[#nativePaletteLayout.trainers + 1] = {
          selector = selector,
          role = "foe",
          participant = foeTrainerParticipants[index].participant,
        }
      end
    end
    local activeBattlers = {} ---@type { battlerId: integer, selector: string, group: string, controller: string? }[]
    for _, groupName in ipairs({ "own", "foes" }) do
      local group = latestView[groupName]
      if type(group) == "table" then
        for _, record in ipairs(group) do
          if type(record) == "table" and record.active ~= false and type(record.ballKey) == "string" then
            local battlerId = record.combatant
            assert(
              type(battlerId) == "number" and battlerId % 1 == 0,
              "active battler context carries its native battler id"
            )
            battlerId = battlerId --[[@as integer]]
            local selector = "ball:" .. record.ballKey
            activeBattlers[#activeBattlers + 1] = {
              battlerId = battlerId,
              selector = selector,
              group = groupName,
              controller = record.controller,
            }
          end
        end
      end
    end
    table.sort(activeBattlers, function(first, second)
      return first.battlerId < second.battlerId
    end)
    local battleBalls = {} ---@type string[]
    local previousBattlerId = nil
    for _, battler in ipairs(activeBattlers) do
      assert(previousBattlerId ~= battler.battlerId, "active native battler ids are unique")
      previousBattlerId = battler.battlerId
      battleBalls[#battleBalls + 1] = battler.selector
      local skipPalettes = self._kind == "safari" or self._kind == "pal-park"
      local includePalette = battler.group == "own"
        or (battler.group == "foes" and type(battler.controller) == "string" and battler.controller:match("^trainer:"))
      if not skipPalettes and includePalette then
        assert(
          battler.group ~= "foes" or (type(battler.controller) == "string" and battler.controller:match("^trainer:")),
          "opponent ball palette insertion is limited to trainer battles"
        )
        nativePaletteLayout.balls[#nativePaletteLayout.balls + 1] = {
          selector = battler.selector,
          battlerId = battler.battlerId,
          group = battler.group,
          firstSlot = contextualBase + #nativePaletteLayout.balls * 16,
        }
      end
    end
    self._assets:addTrainerPictures(trainerPictures)
    self._assets:addBattleBalls(battleBalls)
    if type(sceneAssets) == "table" then
      sceneAssets.nativePaletteLayout = nativePaletteLayout
      sceneAssets.mainObjBallPaletteSources = {}
      for _, ball in ipairs(nativePaletteLayout.balls) do
        local entry =
          assert(self._manifest.battleBalls.entries[ball.selector], "active ball palette is in the manifest")
        sceneAssets.mainObjBallPaletteSources[ball.selector] = entry.paletteSource.words
        ball.sourceIndexPaths = sourceIndexPathsAtSlot(entry, ball.firstSlot)
      end
      sceneAssets.mainObjTrainerPaletteSources = {}
      local nextTrainerSlot = contextualBase + #nativePaletteLayout.balls * 16
      for index, trainer in ipairs(nativePaletteLayout.trainers) do
        local selector = trainer.selector
        local entry =
          assert(self._manifest.trainerPictures.entries[selector], "visible trainer palette is in the manifest")
        sceneAssets.mainObjTrainerPaletteSources[selector] = entry.paletteSource.words
        local bankCount = math.floor(#entry.paletteSource.words / 16) --[[@as integer]]
        assert(bankCount >= 1 and bankCount % 1 == 0, "trainer palette source contains whole physical banks")
        nativePaletteLayout.trainers[index] = {
          selector = selector,
          role = trainer.role,
          participant = trainer.participant,
          firstSlot = nextTrainerSlot,
          bankCount = bankCount,
          sourceIndexPaths = sourceIndexPathsAtSlot(entry, nextTrainerSlot),
        }
        nextTrainerSlot = nextTrainerSlot + bankCount * 16
      end
      -- Safari projectiles never enroll here: they are transient
      -- occurrence actors drawn from their staged color cells, so no
      -- resident or deferred palette bank is reserved for them.
    end
  end
  self._nativePaletteLayoutReady = true
  return true
end

-- Stages the encounter palette source once the battle scene layer lands:
-- the timeline builds its evaluator from these buffers with the opening.
-- A layer without BG3 provenance leaves the opening palette-less, exactly
-- as before. Runs on fixed updates only, never from draws.
function BattleScreenState:_stageEncounterSource()
  if self._encounterSourceKey ~= nil then
    return
  end
  local layer = self._assets:sceneLayer()
  if type(layer) ~= "table" then
    return
  end
  if not self:_stageNativePaletteLayout() then
    return
  end
  layer = self._assets:sceneLayer()
  assert(type(layer) == "table" and layer.nativePaletteLayout ~= nil, "native palette layout stages atomically")
  -- The covered envelope can land and tick the scene before the battle
  -- runtime's first update admits its native restore class. Wait for that
  -- plan before starting the palette timeline.
  if self._encounterPaletteRestoreType == nil then
    return
  end
  local sets = layer.encounterParticles
  if type(sets) ~= "table" or #sets == 0 then
    -- A landed scene without any staged encounter systems runs no
    -- encounter task at all. Envelope-less direct-driven screens stage
    -- scene art but never the two SPL systems; cancel before the first
    -- tick so no source frame, voice, or palette state publishes.
    -- Corrupt staging (a table missing a required start index) still
    -- fails loudly in _stepEncounterParticles instead of canceling.
    self._timeline:cancelEncounterTask()
    return
  end
  local background = BattlePresentationCache.parseSceneKey(self._sceneKey)
  local fadeBlack = type(background) == "table"
    and background.background ~= nil
    and type(background.background) == "string"
    and background.background:match("^cave_") ~= nil
  local restoreType =
    assert(self._encounterPaletteRestoreType, "battle admission records the native encounter palette restore class")
  local source = encounterSourceOf(layer, fadeBlack == true, restoreType, self._kind == "safari")
  self._timeline:stageEncounterSource(source)
  self._encounterSourceKey = type(layer.sceneKey) == "string" and layer.sceneKey or self._sceneKey
end

-- Reports whether the screen owns its first native-renderable battle
-- visual: the launch is live, the exact staged scene closure (intro art
-- with its palette source and the required particle sets) is present,
-- and the opening task published its first source frame. Read-only:
-- never advances clocks, voices, particles, or input.
---@return boolean ready true once the first source battle frame is presentable
function BattleScreenState:firstNativeBattleFrameReady()
  if self._disposed or self._mode == "failed" or self._mode == "disposed" then
    return false
  end
  if self._assets:state() ~= "ready" then
    return false
  end
  local layer = self._assets:sceneLayer()
  if type(layer) ~= "table" then
    return false
  end
  local introLayer = layer.introLayer --[[@as table<string, unknown>?]]
  if type(introLayer) ~= "table" or introLayer.drawable == nil then
    return false
  end
  if self._encounterSourceKey == nil then
    return false
  end
  -- The first visual needs its first emitter set staged with texture
  -- handles; a set that arrives without its closure fails the launch
  -- instead of starting late.
  local sets = layer.encounterParticles --[[@as table<string, unknown>?]]
  local first = type(sets) == "table" and sets[1] or nil
  local textures = type(first) == "table" and first.textures or nil
  if type(textures) ~= "table" then
    return false
  end
  for _, texture in ipairs(textures) do
    if type(texture) ~= "table" or texture.drawable == nil then
      return false
    end
  end
  local opening = self._timeline:borrowOpeningPresentation()
  if type(opening) ~= "table" then
    return false
  end
  if opening.encounterFrame == nil then
    -- The encounter fade retired (or never ran) before the entry cover
    -- released: above single battle speed with slow staging the
    -- fifty-frame encounter can complete before the first staged fade
    -- upload publishes, and requiring its per-frame uploads then holds
    -- the opaque cover forever while the battle runs behind it. The
    -- staged scene above is the first presentable frame from here.
    return true
  end
  if self._paletteDrawableFrame ~= opening.encounterFrame then
    return false
  end
  if self._fadedIntroFrame ~= opening.encounterFrame and not self._fadedIntroUnavailable then
    return false
  end
  return true
end

-- Steps the encounter terrain particles with the opening timeline: the
-- timeline's animation frame starts each staged set exactly on its start
-- tick, and a reset opening drops them. A set whose start tick arrives
-- without its staged scene or emitter closure fails the launch with the
-- scene and frame instead of starting late; the second system's
-- started/active status feeds back to the timeline before its next task
-- transition. Reads only; draws never step.
function BattleScreenState:_stepEncounterParticles()
  local presentation = self._timeline:borrowOpeningPresentation()
  if presentation == nil then
    self._encounterParticles:clear()
    return
  end
  local frame = presentation.encounterFrame
  local layer = self._assets:sceneLayer()
  local sets = layer ~= nil and layer.encounterParticles or nil
  local sceneKey = type(layer) == "table" and layer.sceneKey or "unknown scene"
  -- A staged scene that reaches a start tick without its emitter set fails
  -- the launch instead of starting late. A holder with no scene status at
  -- all keeps the legacy clock-only path: its task simply never observes a
  -- second system and so never completes on emitters alone.
  if type(sets) == "table" and (frame == 1 or frame == 20) then
    local required = frame == 1 and 1 or 2
    if sets[required] == nil then
      self._mode = "failed"
      self._error = "battle encounter misses its staged emitter set for launch "
        .. self._launchId
        .. ": scene "
        .. tostring(sceneKey)
        .. " frame "
        .. tostring(frame)
      return
    end
  end
  -- Task_PlayEncounterAnimation's BattleAnimEmitterManager_New writes the
  -- animation system's default blend before its first emitter draws.
  if frame == 1 then
    self._scene:initAnimationBlend()
  end
  local stepped, stepError = pcall(function()
    self._encounterParticles:step(frame, sets)
  end)
  if not stepped then
    self._mode = "failed"
    self._error = "battle encounter misses its staged emitter closure for launch "
      .. self._launchId
      .. ": scene "
      .. tostring(sceneKey)
      .. " frame "
      .. tostring(frame)
      .. ": "
      .. tostring(stepError)
    return
  end
  self._timeline:reportEncounterEmitterState(
    self._encounterParticles:secondStarted(),
    self._encounterParticles:secondSystemActive()
  )
end

-- Steps the ball particles with the cue timeline: effects the timeline
-- started this tick are placed and played from the staged ball records.
-- The idle fast-path also requires empty draw systems: retired systems
-- leave their final pre-advance frame published, and skipping the step
-- would freeze that frame on screen forever as stuck stars.
function BattleScreenState:_stepBallParticles()
  local starts = self._timeline:takeBallParticleStarts()
  local queued = self._timeline:queuedParticleBalls()
  if
    next(starts) == nil
    and next(queued) == nil
    and self._ballParticles:isIdle()
    and #self._ballParticles:drawSystems() == 0
    and #self._ballParticles:failures() == 0
  then
    return
  end
  local entries = self._manifest.battleBalls.entries
  ---@param ballKey string
  ---@return table<string, unknown>|nil
  local function particlesOf(ballKey)
    local entry = entries["ball:" .. ballKey]
    return entry ~= nil and entry.particles or nil
  end
  ---@param ballKey string
  ---@return boolean|nil staged false only for affirmatively staged no-effect balls, nil when the entry has not staged yet
  local function hasParticles(ballKey)
    local entry = entries["ball:" .. ballKey]
    if entry == nil then
      return nil
    end
    if entry.particles == nil then
      return false
    end
    return true
  end
  ---@param ballKey string
  ---@param kind "seal"|"burst"|"genericBurst"
  ---@param textureId integer
  ---@return table<string, unknown>|userdata|nil
  local function textureOf(ballKey, kind, textureId)
    return (self._assets:drawable("battle-ball-particle:" .. ballKey .. ":" .. kind .. ":" .. textureId))
  end
  -- BallThrow_New and BallSealEffect_Start write the animation system's
  -- default blend (BattleAnimSystem_InitBlend) before any ball particle
  -- draws, so the 3D layer blends its per-pixel alpha over the planes
  -- beneath instead of resolving translucent particles opaque.
  if next(starts) ~= nil then
    self._scene:initAnimationBlend()
  end
  self._ballParticles:step(starts, queued, { particles = particlesOf, has = hasParticles, texture = textureOf })
  local failures = self._ballParticles:failures()
  if #failures > 0 and self._mode ~= "failed" then
    local first = failures[1] --[[@as table<string, unknown>]]
    local start = first.start --[[@as table<string, unknown>]]
    self._mode = "failed"
    self._error = "battle ball effect "
      .. tostring(start.effect)
      .. " for ball "
      .. tostring(start.ballKey)
      .. " failed: "
      .. tostring(first.reason)
      .. " for launch "
      .. tostring(self._launchId)
  end
end

-- One fixed update: prepare, cancel held presses across remeasure, map
-- one queued batch batch per waiting slot in order, advance the cue
-- player on accepted time, then reconcile drained deliveries and
-- re-resolve the published plan.
---@param dt number accepted presentation seconds
function BattleScreenState:updateFixed(dt)
  if self._disposed then
    return
  end
  assert(type(dt) == "number" and dt == dt and dt >= 0, "battle updates take accepted seconds")
  local menuGateAtStart = self._menuGateTicks
  self._assets:update()
  self._assets:pollPredictedEffects()
  -- Replays leaf-deferred packets in order once their entries stage:
  -- the head waits while its art is still pending, and a processed
  -- head reveals the next packet without advancing source time here.
  -- The gate uses the same canonical packet union as demand, so an
  -- event-only thrown ball still holds its packet. A re-queued head
  -- (its enlarged demand, cries included, is still settling) blocks
  -- the packets behind it until a later tick: replaying it again
  -- here would spin without advancing source time.
  while #self._deferredPackets > 0 do
    local head = self._deferredPackets[1]
    if not self:_packetLeavesStaged(head) or not self:_eventTimePortraitsStaged(head) then
      break
    end
    table.remove(self._deferredPackets, 1)
    local queued = #self._deferredPackets
    self:_portPresent(head)
    if self._disposed or self._mode == "failed" then
      break
    end
    if #self._deferredPackets > queued then
      break
    end
  end
  if not self._sceneHasBackground then
    local layer = self._assets:sceneLayer()
    if layer ~= nil then
      self._scene:installBackground(layer)
      self._sceneHasBackground = true
    end
  end
  self:_stageNativePaletteLayout()
  if self._assets:state() == "failed" then
    self._mode = "failed"
    self._error = self._assets:error()
  end
  -- A prompt answered outside the screen menu releases here so the
  -- runtime advance never waits behind it.
  self:_reconcileExternallyAnsweredPrompt()
  local measurement = self._measureDisplay()
  assert(measurement ~= nil, "the battle screen requires current display facts")
  local signature = measurement.signature
  if signature ~= nil and signature ~= self._signature then
    if self._signature ~= nil then
      self:cancelPointerCapture()
    end
    self._signature = signature
  end
  if self._session ~= nil and self._mode ~= "failed" then
    self:_resolveCurrentPlan(measurement)
  end
  -- One accepted HGSS source tick advances the cue player, the
  -- native animation player, and the visual scene exactly once,
  -- with the menu reveal gate and the selection arrow riding the same
  -- quantum. Phase order per tick is stable: cue admission (a native
  -- start runs here), drained voices, one player step, one scene
  -- step, then completion observation before the next ordered cue.
  -- Draws and polls never advance any of them.
  self._sourceAccum = self._sourceAccum + dt
  local sourceTicks = 0
  while self._sourceAccum + SOURCE_TICK_EPSILON >= BattleScreenState.SOURCE_FRAME do
    self._sourceAccum = self._sourceAccum - BattleScreenState.SOURCE_FRAME
    sourceTicks = sourceTicks + 1
  end
  if self._mode ~= "failed" then
    local probes = self._timelineProbes
    if probes == nil then
      -- The timeline's collaborator callbacks close over this screen
      -- only, so they build once instead of on every fixed tick.
      ---@param key string image key under availability probe
      ---@return boolean available true while the preparation services resolve the key
      local function isAvailable(key)
        return self._assets:drawable(key) ~= nil
      end
      local function soundCueComplete(cue)
        return self:_soundCueComplete(cue)
      end
      local function printerCallback(messageId, callback, controlIndex)
        assert(self._evolution ~= nil, "source printer callbacks belong to evolution messages")
        return self._evolution:printerCallback(messageId, callback, controlIndex)
      end
      probes = {
        isAvailable = isAvailable,
        soundCueComplete = soundCueComplete,
        printerCallback = printerCallback,
      }
      self._timelineProbes = probes
    end
    local hadCues = self._timeline:busy()
    for _ = 1, sourceTicks do
      if self._mode == "failed" then
        break
      end
      -- The encounter palette source stages from the landed scene once
      -- per accepted tick before the cue player runs, so the task's
      -- first frame already carries its staged plane snapshot.
      self:_stageEncounterSource()
      self:_advanceButtonFeedback()
      self:_stepTutorialFinger()
      self._timeline:update(
        BattleScreenState.SOURCE_FRAME,
        probes.isAvailable,
        probes.soundCueComplete,
        probes.printerCallback
      )
      for _, name in ipairs(self._timeline:drainSounds()) do
        if not self:_playCue(name) then
          break
        end
      end
      if self._mode == "failed" then
        break
      end
      -- A launch packet can establish its accepted battler context on
      -- this cue tick. Stage immediately after that handoff and before
      -- particle stepping so its first source frame sees the palette.
      self:_stageEncounterSource()
      self._player:stepSourceTick({ tick = 1 })
      local evolution = self._evolution
      if evolution == nil or not evolution:summaryOpen() then
        self._scene:stepHostTick()
      end
      if evolution ~= nil then
        local okStep, stepErr = pcall(evolution.stepTick, evolution)
        if not okStep then
          self:_failEvolution(stepErr)
        end
      end
      self:_stepEncounterParticles()
      self:_stepBallParticles()
      -- Decorative UI clocks run at real-time cadence regardless of the
      -- launch speed: the envelope steps this screen once per accelerated
      -- source tick, so each tick advances cosmetics by 1/speed. Fractional
      -- progression is preserved so multi-tick animation phases stay
      -- consistent; battle progression above keeps its accelerated pace.
      local cosmeticStep = 1 / (self._battleSpeed or 1)
      self._iconAnimationTick = self._iconAnimationTick + cosmeticStep
      self._messageScrollY = math.min(0, self._messageScrollY + 6)
      if self._menuPulseDirection == 0 then
        self._menuPulseBlend = self._menuPulseBlend + 2 * cosmeticStep
        if self._menuPulseBlend >= 17 then
          self._menuPulseBlend = 15
          self._menuPulseDirection = 1
        end
      else
        self._menuPulseBlend = self._menuPulseBlend - 2 * cosmeticStep
        if self._menuPulseBlend <= 0 then
          self._menuPulseBlend = 1
          self._menuPulseDirection = 0
        end
      end
      if menuGateAtStart > 0 and self._menuGateTicks > 0 then
        self._menuGateTicks = self._menuGateTicks - 1
        if self._menuRevealStep < 4 then
          self._menuRevealStep = self._menuRevealStep + 1
        end
      end
    end
    pollNativeEffects(self)
    self:_drain(not hadCues and self._timeline:settled())
    if self._timeline:settled() then
      self._showTimelineMessage = false
    end
    if self._mode == "intro" and self._introBuilt and self._timeline:settled() and self._pendingRequest == nil then
      self._mode = "narration"
    end
    -- A cue-gated portrait that failed upload latches the holder during
    -- the availability probe above: the screen fails once with that
    -- context instead of holding the cue forever. The envelope reports
    -- the failed screen through its existing one-time failure path.
    if self._assets:state() == "failed" then
      self._mode = "failed"
      self._error = self._assets:error()
    end
  end
  if self._mode == "child" and self._subflows:status().active then
    self._subflows:tick()
    self:_pollChild()
    -- The battle bag is the retail battle browser: its native status
    -- names battle pockets and pages, never a field-bag presentation,
    -- so it prepares nothing through the borrowed field bag renderer.
    -- Its paint path owns its staged pages and shared item icons
    -- without field-bag leases.
  end
  -- The parent timeline advances exactly once above before the card is
  -- polled or stepped; no battle choice or other subflow advances while
  -- the card is open. Completion releases the readiness hold, keeping the
  -- static final view and its lease until disposal. A card failure fails
  -- the screen once.
  if self._registrationChild ~= nil and self._mode ~= "failed" then
    self:_pollRegistrationChild(dt, sourceTicks)
  end
  if self._mode == "failed" then
    self:_disposeRegistrationChild()
  end
  self:_drainCompletion()
  -- One explicit nickname phase per accepted source tick with native
  -- palette semantics: repeat catches fade the retired battle out to
  -- black (BG/OBJ wait 1, step 2), hold one black frame, then fade the
  -- restored scene back in with the same BG/OBJ cadence while the fresh
  -- Pokepic fades with its own 1-per-tick cadence. First catches already
  -- banked black through the card announcement, so they hold and fade
  -- in directly with a lit specimen. The prompt stays hidden until the
  -- handoff settles; input follows the same settled gate so an early
  -- answer cannot skip the transition.
  if
    self._registrationChild == nil
    and self._cardFade ~= nil
    and self._mode ~= "failed"
    and self:_completionQuestionActive()
  then
    -- Advance one accepted source tick at a time, including ticks that
    -- cross the outgoing/hold/restored edges, so batched and single-step
    -- hosts agree. Zero-tick polls never arm the hold.
    for _ = 1, sourceTicks do
      if self._cardFade < 16 and not self._restoredFadeArmed then
        self:_stepCardFadeToward(16, 1)
      elseif not self._restoredFadeArmed then
        self._restoredFadeArmed = true
        self._cardFadeSub = 0
        -- The fresh repeat Pokepic constructs at black during the hold;
        -- the first-catch specimen stays lit, so it carries no Pokepic fade.
        if self._registrationComplete ~= true then
          self._capturePokepic = 16
        else
          self._capturePokepic = nil
        end
      else
        self:_stepCardFadeToward(0, 1)
        self:_stepPokepicFadeToward(0, 1)
      end
    end
  end
  -- The nickname Yes answer fades the battlefield out before the naming
  -- screen opens (native WAIT_FOR_YESNO Yes -> palette/pokepic fade ->
  -- PREPARE_NAMING_SCREEN): the capture palette, and the repeat-specimen
  -- Pokepic when one owns the scene, climb to black while the fade stage
  -- owns the completion, and the drain opens naming once black holds.
  if
    self._cardFade ~= nil
    and self._mode ~= "failed"
    and self._completion ~= nil
    and self._completion.kind == "capture_nickname"
    and self._completion.stage == "naming-fade"
    and self._completionResult == nil
    and self._outcomeDone
  then
    for _ = 1, sourceTicks do
      self:_stepCardFadeToward(16, 1)
      self:_stepPokepicFadeToward(16, 1)
    end
  end
  local activeEffectMode = self._mode == "command" or self._mode == "moves" or self._mode == "target"
  if activeEffectMode then
    if not self._activeEffectRunning then
      self._activeEffectTick = 0
    end
    self._activeEffectTick = self._activeEffectTick + sourceTicks
    self._activeEffectRunning = true
  else
    self._activeEffectTick = 0
    self._activeEffectRunning = false
  end
  local cursorVisible = self._keyboardFocus and self._mode ~= "child"
  -- Cursor and selection shimmer runs at real-time cadence like the
  -- other decorative clocks: scale the accepted source ticks by the
  -- launch speed so accelerated battles keep the 1x rhythm. Resets
  -- still snap to zero on visibility, selection, or focus changes.
  local cursorStep = sourceTicks / (self._battleSpeed or 1)
  if not cursorVisible or not self._cursorWasVisible or self._cursorSelection ~= self._selection then
    self._cursorTick = 0
  else
    self._cursorTick = self._cursorTick + cursorStep
  end
  -- The battle-bag d-pad cursor shimmers while active and restarts
  -- on every focus move or page turn (BattleDpadCursor_SetRect
  -- reseats the corner animation through BattleCursor_SetCorners).
  local bagChild = self._mode == "child" and self._subflows:status().childView or nil
  local bagIdentity = nil
  if type(bagChild) == "table" and bagChild.kind == "bag" then
    local native = bagChild.native
    if type(native) == "table" and native.cursorActive == true then
      bagIdentity = tostring(bagChild.bagPage) .. "|" .. tostring(bagChild.focusId)
    end
  end
  if bagIdentity == nil or bagIdentity ~= self._bagCursorIdentity then
    self._bagCursorTick = 0
  else
    self._bagCursorTick = self._bagCursorTick + cursorStep
  end
  self._bagCursorIdentity = bagIdentity
  -- The battle-party wrapper d-pad cursor shimmers while active and
  -- restarts on every focus move or page turn, like the bag cursor
  -- (BattleDpadCursor_SetRect reseats the corner animation through
  -- BattleCursor_SetCorners).
  local wrapperIdentity = nil
  if type(bagChild) == "table" and (bagChild.kind == "party" or bagChild.kind == "target") then
    if bagChild.cursorActive == true and type(bagChild.partyPage) == "string" then
      wrapperIdentity = tostring(bagChild.partyPage) .. "|" .. tostring(bagChild.focusId)
    end
  end
  if wrapperIdentity == nil or wrapperIdentity ~= self._wrapperCursorIdentity then
    self._wrapperCursorTick = 0
  else
    self._wrapperCursorTick = self._wrapperCursorTick + cursorStep
  end
  self._wrapperCursorIdentity = wrapperIdentity
  self._cursorWasVisible = cursorVisible
  self._cursorSelection = cursorVisible and self._selection or nil
  -- Palette-dependent images materialize once after the fixed tick has
  -- published its final timeline state and before the next draw plan.
  self:_updateFadedIntro()
  self:_updateEncounterPaletteDrawables()
  if self._session ~= nil then
    -- The final view for this tick retains as the published paint
    -- view, so draws and the next pre-tick resolve reuse it until the
    -- next mutation. The build stays guarded exactly like the resolve:
    -- a failed build keeps the existing screen state instead of
    -- throwing out of the fixed tick.
    self:_invalidatePublishedView()
    local publishedOk, published = pcall(self._publishedView, self)
    if publishedOk then
      pcall(self._resolvePlan, self, measurement, published)
    end
  end
end

-- Renders one plan from the neutral image state: white tint, default
-- shader and blend, unclipped viewport and depth.
---@param graphics table<string, unknown> scoped battle graphics
---@param plan table<string, unknown> resolved plan under rendering
---@param resources table<string, unknown> borrowed render resources
---@param snapshot table<string, unknown> paint view under rendering
local function renderNeutral(graphics, plan, resources, snapshot)
  graphics.setColor(1, 1, 1, 1)
  graphics.setShader()
  graphics.setBlendMode("alpha")
  graphics.setScissor()
  graphics.setDepthMode()
  plan.render(resources, snapshot, plan)
end

-- Restores the saved depth state and drains every scope a render left
-- outstanding.
---@param graphics table<string, unknown> scoped battle graphics
---@param scope table<string, unknown> scope counter behind the graphics
---@param depthMode string? saved depth comparison
---@param depthWrite boolean? saved depth write flag
local function restoreAfterRender(graphics, scope, depthMode, depthWrite)
  if depthMode then
    graphics.setDepthMode(depthMode, depthWrite)
  else
    graphics.setDepthMode()
  end
  while scope.outstanding > 0 do
    graphics.pop()
  end
end

-- Renders the published plan with the displayed view. Read-only: never
-- advances clocks, consumes input, submits, plays a sound, or mutates
-- health. After disposal or before the first plan it draws nothing.
---@param resources table<string, unknown> draw resources carrying the host graphics
function BattleScreenState:draw(resources)
  if self._disposed or self._session == nil then
    return
  end
  assert(type(resources) == "table" and resources.graphics ~= nil, "battle drawing needs its host graphics")
  local ok, plan = pcall(self._session.plan, self._session)
  if not ok or plan == nil then
    return
  end
  -- Scope-counting forwarder over the borrowed namespace: every push and
  -- pop on the battle render path runs through the injected graphics, so
  -- this boundary drains exactly the scopes a failing render leaves
  -- behind. Shared scopes intentionally leak theirs for the host to observe
  -- (see LogicalSurface), and this host drains them; text and window
  -- services hold the real namespace directly but never push, so the count
  -- stays exact. All battle rendering calls graphics dot-style, which the
  -- forwarder preserves. The forwarder persists per host namespace so
  -- caches keyed by the namespace stay warm across frames.
  local hostGraphics = resources.graphics
  local scope = self._graphicsScope
  if scope == nil or scope.host ~= hostGraphics then
    local created = { host = hostGraphics, outstanding = 0 }
    local forwarder = setmetatable({}, { __index = hostGraphics })
    function forwarder.push(...)
      created.outstanding = created.outstanding + 1
      return hostGraphics.push(...)
    end
    function forwarder.pop(...)
      created.outstanding = created.outstanding - 1
      return hostGraphics.pop(...)
    end
    created.graphics = forwarder
    self._graphicsScope = created
    scope = created
  end
  scope.outstanding = 0
  local scoped = scope.graphics
  -- The render resources are rewritten per draw: renders borrow them
  -- only for the duration of this draw.
  local owned = self._drawResources
  if owned == nil then
    owned = {}
    self._drawResources = owned
  end
  owned.graphics = scoped
  owned.text = self._text
  owned.windows = self._windows
  owned.assets = self._assets
  owned.battleMenus = self._battleMenus
  owned.summaryRenderer = self._summary ~= nil and self._summary.renderer or nil
  owned.doublesHud = type(self._manifest.hud) == "table" and self._manifest.hud.doubles or nil
  owned.frameKey = self._assets:frameKey()
  owned.sceneImageKey = self._assets:sceneImage()
  owned.namingRenderer = self:_namingRenderer()
  -- The render runs under a bounded guard with the pushed scope owned
  -- here: the boundary selects the neutral image state (white tint, default
  -- shader and blend, unclipped viewport and depth) so hostile incoming
  -- state never reaches battle pixels, while the caller canvas stays put.
  -- A production-data render failure becomes failed with context instead of
  -- an unhandled host error. Depth rides outside the native stack and is
  -- saved here; restoration runs on success and failure alike, then every
  -- outstanding scope drains, so no nested leak survives. Draws never
  -- substitute, never paint a blank success, and never raise.
  local snapshot = self:_paintSnapshot()
  local graphics = scoped
  local depthMode, depthWrite = graphics.getDepthMode()
  local pushed, pushErr = pcall(graphics.push, "all")
  if not pushed then
    self._mode = "failed"
    self._error = "battle render failed for launch " .. self._launchId .. ": " .. tostring(pushErr)
    return
  end
  local renderOk, renderErr = pcall(renderNeutral, graphics, plan, owned, snapshot)
  local _, _ = pcall(restoreAfterRender, graphics, scope, depthMode, depthWrite)
  if not renderOk then
    self._mode = "failed"
    self._error = "battle render failed for launch " .. self._launchId .. ": " .. tostring(renderErr)
  end
  -- The retained parent view draws first; the card draws its own phase
  -- over it without advancing any state. A completed card persists only
  -- until the capture-nickname completion opens (which disposes it
  -- before the Yes/No question draws), so the frozen cover never
  -- occludes the nickname controls.
  if self._mode ~= "failed" and self._mode ~= "disposed" and self._registrationChild ~= nil then
    local child = self._registrationChild --[[@as table<string, unknown>]]
    local drawFn = child.draw --[[@as fun(self: table<string, unknown>, resources: table<string, unknown>)?]]
    if type(drawFn) ~= "function" then
      self._mode = "failed"
      self._error = "battle registration draw failed for launch " .. self._launchId .. ": missing card draw"
      self:_disposeRegistrationChild()
    else
      local cardOk, cardErr = pcall(drawFn, child, resources)
      if not cardOk then
        self._mode = "failed"
        self._error = "battle registration draw failed for launch " .. self._launchId .. ": " .. tostring(cardErr)
        self:_disposeRegistrationChild()
      end
    end
  end
end

-- Idempotent release of the launch lifetime: owned native handles
-- cancel and retire only their own occurrence, every staged effect media lease
-- releases exactly once, queued input is discarded, and a diagnosed
-- failure persists so late deliveries and stale worker returns stay
-- ignored under the stale launch identity. Borrowed field services
-- stay usable.
function BattleScreenState:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:_invalidatePublishedView()
  self._deferredPackets = {}
  self._paletteRasterCache = {}
  self._paletteCommitted = nil
  self._paletteSceneLayer = nil
  self._encounterParticles:clear()
  self._ballParticles:clear()
  local wasFailed = self._mode == "failed"
  if self._player ~= nil then
    local keys = {}
    for key in pairs(self._nativeHandles) do
      keys[#keys + 1] = key
    end
    for _, key in ipairs(keys) do
      nativeEffectCancel(self, key, "screen released")
    end
    self._player:dispose()
  end
  self._nativeHandles = {}
  self._liveEffectHandle = nil
  self._liveEffectRecord = nil
  -- A diagnosed failure persists through teardown: disposal keeps the
  -- reported launch, effect, and instruction provenance instead of
  -- reviving the screen or masking it as a clean release.
  if not wasFailed then
    self._mode = "disposed"
  end
  self:cancelPointerCapture()
  self._queue = {}
  -- The card releases before the borrowed presentation context: one
  -- idempotent release on the normal, failure, and disposal paths.
  self:_disposeRegistrationChild()
  -- A disposed screen owns no input and seals nothing, so pending
  -- completion evidence clears with it instead of leaking into a later
  -- answer. Consumed identities persist so late replays stay refused.
  if self._completionChild ~= nil then
    self._completionChild:dispose()
    self._completionChild = nil
  end
  if self._evolution ~= nil then
    self._evolution:dispose()
    self._evolution = nil
  end
  self._completion = nil
  self._completionResult = nil
  if self._timeline ~= nil then
    self._timeline:dispose()
  end
  if self._subflows ~= nil then
    self._subflows:dispose()
  end
  if self._assets ~= nil then
    self._assets:dispose()
  end
  if self._scene ~= nil then
    self._scene:release()
  end
  if self._session ~= nil then
    self._session:dispose()
  end
end

return BattleScreenState
