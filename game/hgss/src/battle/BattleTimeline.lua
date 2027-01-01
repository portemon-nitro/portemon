local BattleAudio = require("libs.hgss.src.audio.BattleAudio")
local BattleEncounterPalette = require("game.hgss.src.battle.BattleEncounterPalette")
local BattlePresentationFlow = require("game.hgss.src.battle.BattlePresentationFlow")
local BattleStagedText = require("game.hgss.src.battle.BattleStagedText")
local SourceTick = require("libs.hgss.src.field.SourceTick")

-- Bounded visible-cue player for one battle launch. Translates the
-- detached delivery packets of the battle runtime into an ordered queue
-- of small typed cues (messages, health interpolation, hit recoil,
-- fainting, withdrawal, reveal, experience, waits, one-shot sounds) over
-- a displayed-state model, advanced only by accepted presentation time
-- at the shared HGSS source cadence. The screen feeds packets in, ticks the
-- clock, and reads the displayed facts; drawing and input never advance
-- it. Unknown required effects are recorded only in the diagnostic channel.
-- Every narration cue resolves through the staged source bank.

local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class BattleTimeline
---@field _effects table<string, unknown>? battle-private native-effect collaborator behind start/status/cancel/retire
---@field _ledger table<string, table<string, unknown>> selected request records by launch, event sequence, and source-call ordinal, including recorded omissions
---@field _launchId string? owning launch identity behind the ledger, nil before the first delivery
---@field _sourceBindings table<string, table<string, unknown>> known source-slot identity/appearance facts by declared side and position, refreshed in event order during the prepass
---@field _slotGeometry table<integer, table<string, number>>? published native slot rows behind request selection, absent without a screen or fixture owner
---@field _batchRequests table<string, table<integer, table<string, unknown>>>? frozen requests by event sequence and kind for the batch under translation, nil outside it
---@field _batchDrained table<string, boolean>? drained source calls by action, kind, ordinal, and catalog key for the batch under translation, nil outside it
---@field _drainedCalls table<string, boolean>? drained source calls by launch, round, action, ordinal, and catalog key across batches, nil outside a launch
---@field _batchHitEffects table<string, table<string, boolean>>? executed moves behind each action's hit events for the batch under translation, nil outside it
---@field _formChangeOwners table<integer, table<string, integer>> live form picture/mosaic ownership by combatant
---@field _formChangeSerial integer monotonic form-cue ownership identity
---@field _battleScene boolean frozen launch scene choice; false omits optional move-animation roots
---@field _motionFacts (fun(species: string, foe: boolean): { totalTicks: integer, cryDelay: integer }?)? staged send-out motion hold and cry delay by species, absent without staged motion data
---@field _pendingSounds table<integer, table<string, unknown>> queued one-shot sound cues for the screen drain
---@field _battlers table<integer, table<string, unknown>> displayed facts by combatant identity
---@field _order integer[] player-first combatant identities for view order
---@field _queue table<integer, table<string, unknown>> ordered unplayed cues
---@field _active table<string, unknown>? cue consuming ticks
---@field _message string currently displayed narration page
---@field _messageScroll integer pixels the displayed page has scrolled up toward its next line
---@field _messageId integer stable identity of the displayed narration
---@field _messageSeq integer narration counter
---@field _lastPacketId integer highest accepted per-launch packet identity
---@field _seen table<string, boolean> played event identities by launch and sequence
---@field _latest table<string, unknown>? newest after view for name and move facts
---@field _presentedSafariBalls integer? event-time safari counter as last drained, nil outside safari launches
---@field _presentedSportBalls integer? event-time contest counter as last drained, nil outside contest launches
---@field _openingPresentation table<string, unknown>? detached opening-stage presentation facts
---@field _trainerSlideTracks table<integer, table<string, unknown>> source animation and slide tracks
---@field _trainerPictures table<string, table<string, unknown>> staged trainer frame and throw metadata
---@field _terrainSlideTracks table<integer, { role: "player"|"foe", delay: integer, elapsed: integer, direction: integer, targetX: integer, speed: integer }> source timing for both terrain bases
---@field _encounterFadeColor "white"|"black" background fade color of the encounter animation
---@field _encounterSource BattleEncounterPalette.Source? staged source palette buffers and fill behind the encounter evaluator
---@field _encounterPalette BattleEncounterPalette? per-battle source palette evaluator, nil while no source art is staged
---@field _encounterAnimation { elapsed: integer, phase: "init"|"fade"|"wait", secondStarted: boolean, secondActive: boolean, lateArmed: boolean }? Task_PlayEncounterAnimation state, nil while no animation runs
---@field _encounterWild boolean? wild encounter behind the installed opening, set with the opening
---@field _wildIntroTracks table<integer, { combatant: integer, delay: integer, elapsed: integer, x: integer, targetX: integer, speed: integer, arrived: boolean, fadeElapsed: integer, cryLeft?: integer }> source timing tracks for the wild foe entrances
---@field _throwRelease { x: integer, y: integer }? stashed ball release point behind doubles arcs
---@field _names table<integer, string> visible names by combatant identity across packets
---@field _addressing table<integer, "own"|"wild"|"foe"> source nickname-tag variant by combatant identity
---@field _lastStruck integer? most recent strike recipient, the source of a following drain
---@field _playerName string? player trainer name from the views
---@field _inBall integer? capture target drawn into the thrown ball, awaiting its outcome
---@field _captureBall { ballKey: string, x: integer, y: integer, opening: table<string, unknown>? }? thrown capture ball key, its resting source-pixel position after the fall, and its staged opening cells
---@field _ballParticleStarts table<string, unknown>[] started ball particle effects awaiting their consumer
---@field _particleIdleProbe (fun(): boolean)? borrowed ball particle idle probe behind capture joins
---@field _foeHpMark integer? lead foe health at the last switch-in (source hpTemp)
---@field _ownMoves table<string, string> own move display names by combatant and move identity
---@field _moveName (fun(move: string): string?)? borrowed move display-name resolver for foe narration
---@field _abilityName (fun(ability: string): string?)? borrowed ability display-name resolver for ability narration
---@field _speciesName (fun(species: string): string?)? borrowed species display-name resolver for tagged narration
---@field _itemName (fun(item: string): string?)? borrowed item display-name resolver for use narration
---@field _battleItemUse (fun(item: string): table<string, unknown>?)? borrowed generated battle-use facts
---@field _safariProjectile (fun(key: string): BattleTimeline.SafariProjectileClips?)? staged non-item safari projectile clips by semantic thrower key
---@field _visualRandom (fun(bound: integer): integer)? bounded launch visual-stream draw behind the safari projectile creation/spin draws
---@field _breakoutGrowth table<integer, { tick: integer, rowHeight: integer?, animStarted: boolean?, fadeDelay: integer? }>? breakout-open growth progress by combatant for the queued reveal
---@field _captureBurstPending { ballKey: string, opening: table<string, unknown>? }? deferred capture-open burst close while the target already shrinks
---@field _recallOpens table<integer, { combatant: integer, ballKey: string, opening: table<string, unknown>?, x: integer, y: integer, tick: integer, burstStarted: boolean, animDone: boolean }> mode-5 recall ball occurrences by recalled battler, each overlapping its withdraw and burst join
---@field _ballFadeColor (fun(ballKey: string): integer)? Pokepic palette-fade target of a ball (sBallColors)
---@field _ballOpening (fun(ballKey: string): { frames: { drawableKey: string, durationTicks: integer }[] }?)? staged opening animation of a ball
---@field _ballThrow (fun(ballKey: string): { frames: { drawableKey: string, durationTicks: integer }[] }?)? staged throw animation of a ball
---@field _faintAppearance (fun(battler: table<string, unknown>): { height: integer, shadowHeight: integer }?)? source picture facts
---@field _messageText fun(context: unknown, key: string, substitutions: string[], printerControls: BattleStagedText.PrinterControls?): string source text resolver supplied by the battle screen or test fixture
---@field _messageTextContext unknown? owner passed to the source text resolver
---@field _revealPolicy { interGlyphDelay: integer, glyphBudget: integer, abAcceleration: boolean } per-launch narration cadence copied from the shared pace table
---@field _accum number fractional accepted seconds awaiting their tick
---@field _diagnostics string[] recorded unknown-effect occurrences
local BattleTimeline = {}
BattleTimeline.__index = BattleTimeline

-- BattleAnim's gOpponentBallKinds and BallThrow_GetStartPosition place the
-- already-created foe ball independently of the trainer backpic anchors.
local FOE_BALL_START_BY_BATTLER_TYPE = {
  [1] = { x = 192, y = 86 },
  [3] = { x = 216, y = 88 },
  [5] = { x = 176, y = 80 },
}

BattleTimeline.TICKS_PER_SECOND = SourceTick.HZ
-- Post-print holds always come from the retail script wait behind the line:
-- BtlCmd_WaitTime and BtlCmd_WaitButtonABTime counts, task frame
-- counters, and the printer's own \r auto-scroll all run one-to-one in
-- source ticks (battle_command.c, battle_controller_opponent.c,
-- battle_anim_ball.c), while the controller serializes each display
-- task on print completion. A line with no script wait behind it
-- therefore carries no hold of its own.
BattleTimeline.HIT_TICKS = 6
BattleTimeline.HIT_DISPLACEMENT = 2
BattleTimeline.VANISH_TICKS = 12
-- Task_RecallPokemon / Task_PokemonSendOut: the Pokepic palette fade toward
-- the ball color steps once per frame over 17 updates (0 -> 16 or 16 -> 0)
-- and the picture's affine scale moves 32/256 per frame (8 steps).
BattleTimeline.BALL_FADE_TICKS = 17
BattleTimeline.BALL_SCALE_TICKS = 8
-- Ticks a completion join waits past its effect start before trusting
-- an idle particle probe: the owning screen consumes started effects
-- on its own frame, so the guard only bridges that handoff, never a
-- guessed emitter lifetime. Translators before the CaptureActor local
-- share this narrow owner instead of spelling the literal twice.
local JOIN_GUARD_TICKS = 2
-- Task_ThrowPokeball walks the settled trainer off at 5 px/frame over
-- 104 px (21 ticks: 64 to -40, 192 to 296) while the send-out poof grows
-- the picture from zero inside the ball-color fade above (8 + 17 ticks).
-- subscript_0000 and subscript_0009 count their scripted WaitTime through
-- those visuals at once; the serial player runs them first, so each
-- send-out settle keeps only the scripted count minus the measured visual
-- ticks, and the health box lands on the retail wall tick.
BattleTimeline.THROW_EXIT_TICKS = 21
-- Managed trainer sprites animate at twice the source-tick rate: the cell
-- animation steps its default speed of FX32_CONST(2) once per main loop,
-- so one staged frame duration lasts half as many ticks.
BattleTimeline.TRAINER_ANIM_RATE = 2
-- Player send-out ball after the windup release (kind 6/8/7): a 21-tick
-- arc phase (init plus the 20-tick flight at height 48) and the source
-- open phase around the landing. Foe send-outs open in place and need no
-- arc. RunThrowArc blends the ball sprite's palette white through the
-- open; the timeline publishes the source coefficient and the renderer
-- applies the shared palette fade.
BattleTimeline.THROW_ARC_TICKS = 21
BattleTimeline.THROW_ARC_HEIGHT = 48
BattleTimeline.THROW_OPEN_TICKS = 18
BattleTimeline.THROW_ARC_MOTION_TICKS = 20
-- RunThrowArc holds a player send-out ball (gOpponentBallKinds 6/8/7) for
-- four frames past its arc midpoint: while modeFrames sits between
-- arcDuration / 2 and arcDuration / 2 + 4 the kind gate skips
-- BattleAnimUtil_UpdateLinearSinMotionSprite, so the twenty updates (and
-- therefore the landing) finish four frames later than the plain arc.
BattleTimeline.BALL_ARC_APEX_TICKS = 4
-- gOpponentBallKinds selects a source kind per battler type. The
-- player-side kinds (0/2/4 -> 6/8/7) spin and flash their palette during
-- the throw; the foe-side kinds (1/3/5 -> 1/3/5) hold a static ball and
-- flash where the opening animation reaches its fifth frame.
BattleTimeline.BALL_KIND_BY_BATTLER_TYPE = { [0] = 6, [1] = 1, [2] = 8, [3] = 3, [4] = 7, [5] = 5 }
BattleTimeline.BALL_FLASHING_KINDS = { [6] = true, [7] = true, [8] = true, [9] = true, [10] = true, [11] = true }
-- RunThrowArc starts the blend at arcDuration / 2 + 10, four frames before
-- the held arc lands, and ramps 0..14 in steps of two over seven frames.
BattleTimeline.BALL_FLASH_LEAD_TICKS = 4
BattleTimeline.BALL_FLASH_STEP = 2
BattleTimeline.BALL_FLASH_FULL = 14
-- Task_PokemonSendOut and Task_PokemonSlideIn report the ball opened and
-- start their BallSealEffect, their BOWA2, and the figure growth where the
-- source does. A flashing kind reports opened when its in-arc blend
-- finishes, four ticks after the ball lands. The other kinds run two
-- RunThrowArc setup steps, then the opening animation's sixth step runs
-- `modeFrames == 5`, which forces the opened ball cell and starts the
-- blend eight open ticks after landing; 16 open steps end the ball task.
BattleTimeline.BALL_OPEN_SETUP_TICKS = 2
BattleTimeline.BALL_OPEN_FLASH_TICKS = 6
BattleTimeline.BALL_FLASHING_OPEN_TICKS = 4
-- A foe send-out ball (gOpponentBallKinds 1/3/5) runs the same arc phase
-- in place: BallThrow_InitThrowTarget keeps its target on the sprite's own
-- position with zero height over twelve frames, and those kinds never
-- spin. The open steps then follow, so the foe ball opens twenty ticks
-- after its task starts.
BattleTimeline.BALL_IN_PLACE_ARC_TICKS = 12
-- BallThrow_InitThrowTarget for the player send-out kinds (6/8/7): the
-- ball lands on the mon's screen spot plus 32 pixels, per side type.
BattleTimeline.PLAYER_ARC_TARGETS = {
  [0] = { x = 64, y = 144 },
  [2] = { x = 40, y = 144 },
  [4] = { x = 80, y = 152 },
}
-- BallThrow_GetStartPosition for the player send-out kinds (6/8/7): the
-- mid-battle ball starts at the fixed hand spot with no trainer behind it.
BattleTimeline.PLAYER_ARC_START = { x = 10, y = 100 }
-- Task_FollowMonSlideIn/SendOut slides the follower from the source
-- offscreen edge with move anim 41 (battle_anim_funcs.c
-- BattleAnimFunc_MoveBattlerOffscreen with toHome 1 over 20 ticks),
-- then plays its animation and cry: no ball, no seal, no palette fade.
BattleTimeline.FOLLOW_SLIDE_TICKS = 20
-- Task_FollowMonSlideIn holds a doubles second-slot follower twelve ticks
-- before placing it on the offscreen edge.
BattleTimeline.FOLLOW_SLIDE_LEAD_TICKS = 12
-- Settled mon screen X behind follower send-out slides, per native side
-- type: the anim-41 slide lands on the mon spot (solo 64/192, doubles
-- 40/80 and 216/176, matching the published slot geometry and the
-- staged player arc targets above).
BattleTimeline.FOLLOW_SLIDE_HOME_X = {
  [0] = 64,
  [1] = 192,
  [2] = 40,
  [3] = 216,
  [4] = 80,
  [5] = 176,
}
-- party_gauge.c mid-battle show (arrow and balls slide at 18 px/frame, then
-- the gauge task polls) and hide (arrow alpha fades 16 -> 0 at 1 per frame).
BattleTimeline.PARTY_GAUGE_SHOW_TICKS = 11
BattleTimeline.PARTY_GAUGE_HIDE_TICKS = 19
-- subscript_0009_SwitchMon WaitTime between PokemonSendOut and HealthbarSlideIn.
BattleTimeline.SWITCH_SETTLE_TICKS = 72
BattleTimeline.HP_BAR_PIXELS = 48
-- Task_MonFlicker's six toggles two frames apart, restored on the next
-- frame, before the script's Wait releases UpdateHealthBar.
BattleTimeline.HP_FLICKER_TICKS = 17
BattleTimeline.EXP_BAR_PIXELS = 96
-- A battle line ending in \r auto-waits 100 printer updates (two per
-- source tick) before its script's own WaitButtonABTime; A/B skips both.
-- A mid-message \r or \f turns its page after the same wait.
BattleTimeline.AUTO_SCROLL_TICKS = 50
-- render_text.c scroll state: a \f moves the window up one line (font
-- maxLetterHeight 16 plus line spacing 0) four pixels per printer
-- update, then spends one more update leaving the state.
BattleTimeline.SCROLL_LINE_PIXELS = 16
BattleTimeline.SCROLL_STEP_PIXELS = 4
local SOURCE_TICK_EPSILON = 1e-12

local LEVEL_UP_STATS = {
  { key = "hp", field = "maxHp", label = "HP" },
  { key = "attack", field = "attack", label = "Attack" },
  { key = "defense", field = "defense", label = "Defense" },
  { key = "specialAttack", field = "specialAttack", label = "Sp. Atk" },
  { key = "specialDefense", field = "specialDefense", label = "Sp. Def" },
  { key = "speed", field = "speed", label = "Speed" },
}

local copyValue
do
  -- Nested tables created by a copy: only these are rewritten when a
  -- destination is reused, never a table a reader stored into it.
  local copiedTables = setmetatable({}, { __mode = "k" })

  -- Detached copy of one value. With a caller-owned destination the copy
  -- rewrites it in place, nested tables reusing the ones the previous copy
  -- created, so a retained destination reaches steady state without
  -- allocating.
  ---@param value unknown timeline state under copy
  ---@param into table<unknown, unknown>? caller-owned destination for a table value
  ---@return unknown detached copy without shared mutable state
  function copyValue(value, into)
    if type(value) ~= "table" then
      return value
    end
    local out = into or {}
    if into ~= nil then
      for key in pairs(out) do
        if value[key] == nil then
          out[key] = nil
        end
      end
    end
    for key, item in pairs(value) do
      if type(item) == "table" then
        local child = out[key]
        if not copiedTables[child] then
          child = {}
          copiedTables[child] = true
        end
        out[key] = copyValue(item, child)
      else
        out[key] = item
      end
    end
    return out
  end
end

---@class BattleTimeline.SafariProjectileFrame
---@field drawableKey string semantic projectile frame identity
---@field durationTicks integer source frame duration in ticks

---@class BattleTimeline.SafariProjectileClip
---@field playMode string source NANR play mode
---@field loopStartFrameIdx integer zero-based source loop start frame
---@field frames BattleTimeline.SafariProjectileFrame[] source cells in order

---@class BattleTimeline.SafariProjectileClips
---@field flight BattleTimeline.SafariProjectileClip airborne source cells
---@field landed BattleTimeline.SafariProjectileClip landed source cells

---@class BattleTimeline.Options
---@field sound (fun(cue: table<string, unknown>))? sound-cue sink, drained immediately when supplied
---@field moveName (fun(move: string): string?)? display-name resolver for move identities the views never name
---@field abilityName (fun(ability: string): string?)? display-name resolver for ability identities
---@field speciesName (fun(species: string): string?)? display-name resolver for species identities in source tags
---@field itemName (fun(item: string): string?)? display-name resolver for item identities
---@field battleItemUse (fun(item: string): table<string, unknown>?)? generated battle-use facts
---@field safariProjectile (fun(key: string): BattleTimeline.SafariProjectileClips?)? staged non-item safari projectile clips by semantic thrower key
---@field visualRandom (fun(bound: integer): integer)? bounded draw from the one launch visual stream behind the safari projectile creation/spin draws, absent draws zero
---@field textSpeed string? narration pace for this launch, defaulting to the middle pace
---@field battleScene boolean? scene choice for this launch, defaulting to On for previous callers
---@field effects table<string, unknown>? battle-private native-effect collaborator behind start/status/cancel/retire, absent without a screen owner
---@field encounterFadeColor "white"|"black" gBattleEncounterFadeColors entry of the scene background
---@field encounterSource BattleEncounterPalette.Source? staged source palette buffers and fill behind the encounter evaluator, absent without staged art
---@field ballFadeColor (fun(ballKey: string): integer)? source recall and send-out fade color of a ball
---@field ballOpening (fun(ballKey: string): { frames: { drawableKey: string, durationTicks: integer }[] }?)? staged opening animation frames of a ball
---@field ballThrow (fun(ballKey: string): { frames: { drawableKey: string, durationTicks: integer }[] }?)? staged throw animation frames of a ball
---@field motionFacts (fun(species: string, foe: boolean): { totalTicks: integer, cryDelay: integer }?)? staged send-out motion hold and cry delay by species, absent without staged motion data
---@field faintAppearance (fun(battler: table<string, unknown>): { height: integer, shadowHeight: integer }?)? source picture facts for fainting
---@field trainerPictures table<string, table<string, unknown>>? staged source trainer metadata
---@field slotGeometry table<integer, table<string, number>>? published native slot rows behind request selection, supplied by the screen or test fixture
---@field particleIdleProbe (fun(): boolean)? borrowed ball particle idle probe behind capture joins, supplied by the screen owner
---@field messageText fun(context: unknown, key: string, substitutions: string[], printerControls: BattleStagedText.PrinterControls?): string staged retail battle message resolver; a supplied collector receives its source printer controls
---@field messageTextContext unknown? explicit owner passed to the staged retail message resolver

---@param opts BattleTimeline.Options?
---@return BattleTimeline
function BattleTimeline.new(opts)
  opts = opts or {}
  assert(type(opts) == "table", "the cue player requires options")
  assert(type(opts.messageText) == "function", "battle narration requires its staged message resolver")
  assert(
    opts.encounterFadeColor == "white" or opts.encounterFadeColor == "black",
    "the encounter animation needs its background fade color"
  )
  local revealPolicy = TextSpeedPolicy.forSpeed(opts.textSpeed or "mid")
  -- Previous cue-player callers predate the scene choice and keep the
  -- historical always-on route; production always passes the frozen
  -- launch snapshot.
  local sceneOn = opts.battleScene
  if sceneOn == nil then
    sceneOn = true
  end
  assert(type(sceneOn) == "boolean", "scene suppression carries a launch scene choice")
  return setmetatable({
    _sound = opts.sound,
    _moveName = opts.moveName,
    _abilityName = opts.abilityName,
    _speciesName = opts.speciesName,
    _itemName = opts.itemName,
    _battleItemUse = opts.battleItemUse,
    _safariProjectile = opts.safariProjectile,
    _visualRandom = opts.visualRandom,
    _ballFadeColor = opts.ballFadeColor,
    _ballOpening = opts.ballOpening,
    _ballThrow = opts.ballThrow,
    _encounterFadeColor = opts.encounterFadeColor,
    _encounterSource = opts.encounterSource,
    _encounterPalette = nil,
    _encounterAnimation = nil,
    _encounterWild = nil,
    _faintAppearance = opts.faintAppearance,
    _messageText = opts.messageText,
    _messageTextContext = opts.messageTextContext,
    _revealPolicy = revealPolicy,
    _battleScene = sceneOn,
    _motionFacts = opts.motionFacts,
    _effects = opts.effects,
    _ballParticleStarts = {},
    _particleIdleProbe = opts.particleIdleProbe,
    _pendingCries = {},
    _ledger = {},
    _launchId = nil,
    _sourceBindings = {},
    _slotGeometry = opts.slotGeometry,
    _pendingSounds = {},
    _names = {},
    _addressing = {},
    _ownMoves = {},
    _battlers = {},
    _order = {},
    _formChangeOwners = {},
    _formChangeSerial = 0,
    _queue = {},
    _active = nil,
    _message = "",
    _messageScroll = 0,
    _messageId = 0,
    _messageSeq = 0,
    _lastPacketId = 0,
    _seen = {},
    _latest = nil,
    _presentedSafariBalls = nil,
    _presentedSportBalls = nil,
    _openingPresentation = nil,
    _trainerSlideTracks = {},
    _recallOpens = {},
    _trainerPictures = opts.trainerPictures or {},
    _terrainSlideTracks = {},
    _wildIntroTracks = {},
    _wildVictoryMusicStarted = false,
    _accum = 0,
    _diagnostics = {},
    _flowIntroDone = false,
  }, BattleTimeline)
end

---@param self BattleTimeline
---@param view table<string, unknown>? detached view carrying name and move facts
local function indexFacts(self, view)
  -- Names and own move labels index from every delivery so narration
  -- keeps working after its battler leaves the newest view.
  if type(view) ~= "table" then
    return
  end
  if type(view.playerName) == "string" and view.playerName ~= "" then
    self._playerName = view.playerName --[[@as string]]
  end
  for groupIndex, group in ipairs({ view.own, view.foes }) do
    if type(group) == "table" then
      for _, record in ipairs(group) do
        if type(record) == "table" and type(record.combatant) == "number" then
          local id = record.combatant --[[@as integer]]
          if type(record.name) == "string" and self._names[id] == nil then
            self._names[id] = record.name --[[@as string]]
          end
          if groupIndex == 1 then
            self._addressing[id] = "own"
          elseif record.controller == "wild" or record.controller == nil then
            self._addressing[id] = "wild"
          else
            self._addressing[id] = "foe"
          end
          if type(record.moves) == "table" then
            for _, entry in ipairs(record.moves) do
              if type(entry) == "table" and type(entry.move) == "string" and type(entry.name) == "string" then
                local key = tostring(id) .. "\0" .. entry.move
                if
                  self._ownMoves[
                    key --[[@as string]]
                  ] == nil
                then
                  self._ownMoves[
                    key --[[@as string]]
                  ] = entry.name --[[@as string]]
                end
              end
            end
          end
        end
      end
    end
  end
end

---@param record table<string, unknown> model battler record under display
---@return table<string, unknown> displayed facts for one battler
local function displayedOf(record)
  local shown = {
    combatant = record.combatant,
    side = record.side,
    participant = record.participant,
    hp = record.hp,
    maxHp = record.maxHp,
    visible = true,
    name = record.name,
    level = record.level,
    species = record.species,
    form = record.form,
    exp = record.experience,
    condition = record.condition,
    moves = copyValue(record.moves),
    ballKey = record.ballKey,
  }
  -- The native slot identity rides the displayed record for live
  -- active battlers only: benched or historic records never claim a
  -- slot, and the model position stays opaque (keyed verbatim, never
  -- reinterpreted here).
  if record.active ~= false then
    if type(record.position) == "number" then
      shown.position = record.position
    end
    if type(record.activation) == "number" then
      shown.activation = record.activation
    end
  end
  if type(record.portraitSelector) == "string" and record.portraitSelector ~= "" then
    shown.portraitSelector = record.portraitSelector
  end
  -- Presentation-only picture facts ride the displayed record when the
  -- model answers them: gender and caught marks, the signed height
  -- displacement, and the substitute channel. Absent facts stay absent;
  -- the renderer defaults them. A present gender or form must be
  -- source-meaningful: unknown genders and negative forms fail here
  -- instead of rendering a plausible battler.
  if record.gender ~= nil then
    assert(
      record.gender == "male" or record.gender == "female" or record.gender == "genderless",
      "battle appearance carries a known gender for combatant " .. tostring(record.combatant)
    )
    shown.gender = record.gender
  end
  if record.form ~= nil then
    assert(
      type(record.form) == "number" and record.form % 1 == 0 and record.form >= 0,
      "battle appearance carries a non-negative form for combatant " .. tostring(record.combatant)
    )
  end
  if type(record.caught) == "boolean" then
    shown.caught = record.caught
  end
  if type(record.height) == "number" then
    shown.height = record.height
  end
  if record.substitute == true then
    shown.substitute = true
  end
  return shown
end

-- Loud slot coherence: every currently visible record claiming a native
-- slot must hold a whole slot identity, and no slot is ever visibly
-- claimed twice. Records without a slot (legacy singles fixtures) are
-- exempt; hidden, benched and historic records never claim.
---@param self BattleTimeline
local function checkSlotClaims(self)
  local claimed = {}
  for id, shown in pairs(self._battlers) do
    if type(shown) == "table" and shown.visible ~= false and type(shown.position) == "number" then
      local slot = shown.position --[[@as integer]]
      assert(slot % 1 == 0, "native slots are whole slot identities (combatant " .. tostring(id) .. ")")
      local other = claimed[slot]
      assert(
        other == nil,
        "native slot "
          .. tostring(slot)
          .. " is visibly claimed twice (combatants "
          .. tostring(other)
          .. " and "
          .. tostring(id)
          .. ")"
      )
      claimed[slot] = id
    end
  end
end

-- Settles one form cue's mosaic override. Wrapped Substitute picture ownership
-- remains through the message hold until RefreshSprite; cancellation releases both.
-- A newer cue's serial can never be cleared by stale work.
---@param self BattleTimeline
---@param cue table<string, unknown> form-change cue under completion or cancellation
---@param cancelled boolean true when the cue did not reach its normal end
local function releaseFormChangeOverride(self, cue, cancelled)
  local combatant = cue.combatant --[[@as integer]]
  local serial = cue.formChangeSerial
  local owner = self._formChangeOwners[combatant]
  if serial == nil or owner == nil or owner.serial ~= serial then
    return
  end
  if cancelled or cue.substituteWrapped ~= true then
    self._formChangeOwners[combatant] = nil
  end
  local shown = self:_shown(combatant)
  if shown ~= nil then
    shown.mosaicSize = nil
    if cancelled or cue.substituteWrapped ~= true then
      shown.formChangePicture = nil
    end
  end
end

---@param self BattleTimeline
---@param cue table<string, unknown> stale form cue under validation
local function releaseStaleFormOwner(self, cue)
  local owner = self._formChangeOwners[
    cue.combatant --[[@as integer]]
  ]
  if owner ~= nil and owner.activation == cue.activation then
    cue.formChangeSerial = owner.serial
    releaseFormChangeOverride(self, cue, true)
  end
end

-- Clears every live form override when the owning presentation is reset
-- or disposed. Cue retirement alone never guesses at another owner's work.
---@param self BattleTimeline
local function releaseAllFormChangeOverrides(self)
  for combatant in pairs(self._formChangeOwners) do
    local shown = self:_shown(combatant)
    if shown ~= nil then
      shown.mosaicSize = nil
      shown.formChangePicture = nil
    end
    self._formChangeOwners[combatant] = nil
  end
  self._formChangeSerial = self._formChangeSerial + 1
end

-- True while a queued or playing cue still owns the slot transition for
-- one combatant: withdrawal, reveal and faint cues gate position and
-- activation updates so reconciliation can never outrun them.
---@param self BattleTimeline
---@param id integer combatant identity under reconciliation
---@return boolean gated
local function slotGated(self, id)
  local function gates(cue)
    if type(cue) ~= "table" or (cue.combatant ~= id and cue.slideCombatant ~= id) then
      return false
    end
    return cue.kind == "withdraw"
      or cue.kind == "reveal"
      or cue.kind == "faint"
      or cue.kind == "form-change"
      or cue.kind == "form-sprite"
      or cue.slideCombatant == id
  end
  if gates(self._active) then
    return true
  end
  for _, cue in ipairs(self._queue) do
    if gates(cue) then
      return true
    end
  end
  return false
end

-- Installs the opening displayed facts from the first detached view:
-- every listed battler shown at its exact health, player side first.
---@param view table<string, unknown> detached opening dynamic view
function BattleTimeline:reset(view)
  assert(type(view) == "table", "the cue player opens from its view")
  releaseAllFormChangeOverrides(self)
  self._battlers = {}
  self._order = {}
  local function active(record)
    return record.active ~= false
  end
  local function installActive(records)
    if type(records) ~= "table" then
      return
    end
    for _, record in ipairs(records) do
      if type(record) == "table" and type(record.combatant) == "number" and active(record) then
        local id = record.combatant --[[@as integer]]
        if self._battlers[id] == nil then
          self._battlers[id] = displayedOf(record --[[@as table<string, unknown>]])
          self._order[#self._order + 1] = id
        end
      end
    end
  end
  installActive(view.own)
  installActive(view.foes)
  indexFacts(self, view)
  self._presentedSafariBalls = self:_viewBalls(view)
  self._presentedSportBalls = self:_viewSportBalls(view)
  self._latest = view
  checkSlotClaims(self)
  self._queue = {}
  self._active = nil
  self._flowIntroDone = false
  self._wildVictoryMusicStarted = false
  self._terrainSlideTracks = {}
  self._wildIntroTracks = {}
  self._throwRelease = nil
  self._encounterAnimation = nil
  self._encounterPalette = nil
  self._encounterWild = nil
  self._ballParticleStarts = {}
  self._pendingCries = {}
  self._captureBall = nil
  self._captureBurstPending = nil
  self._breakoutGrowth = nil
  self._recallOpens = {}
  -- A fresh opening starts a new launch: the request ledger, its
  -- launch identity, and the known source bindings never leak from
  -- the previous launch into the next one.
  self._ledger = {}
  self._launchId = nil
  self._sourceBindings = {}
  self._batchRequests = nil
  self._batchDrained = nil
  self._drainedCalls = nil
  self._batchHitEffects = nil
end

-- Drops transient visual tracks when the owning battle screen is disposed.
-- The request ledger and source bindings end with the launch: a
-- cancelled launch never publishes a pending admission into a new one.
function BattleTimeline:dispose()
  self._presentedSafariBalls = nil
  self._presentedSportBalls = nil
  releaseAllFormChangeOverrides(self)
  self._queue = {}
  self._active = nil
  self._ledger = {}
  self._launchId = nil
  self._sourceBindings = {}
  self._batchRequests = nil
  self._batchDrained = nil
  self._drainedCalls = nil
  self._batchHitEffects = nil
  self._openingPresentation = nil
  self._trainerSlideTracks = {}
  self._terrainSlideTracks = {}
  self._wildIntroTracks = {}
  self._throwRelease = nil
  self._encounterAnimation = nil
  self._encounterPalette = nil
  self._encounterWild = nil
  self._captureBurstPending = nil
  self._breakoutGrowth = nil
  self._recallOpens = {}
end

---@param cue table<string, unknown>
local function enqueue(self, cue)
  cue.elapsed = 0
  cue.started = false
  self._queue[#self._queue + 1] = cue
end

---@param self BattleTimeline
---@param changes table<string, boolean> visibility values for one native opening stage
local function enqueueOpeningPresentation(self, changes)
  enqueue(self, { kind = "opening-presentation", changes = changes })
end

-- Windup ticks until the thrown ball releases: the trainer's throw
-- sequence (sourceSequence 1) advances at TRAINER_ANIM_RATE frames per
-- source tick, and Task_ThrowPokeball releases on its fourth frame.
-- Capped by the exit walk: the serial cue releases on whichever lands
-- the ball first, matching the decomp task's frame/motion gates. Both
-- sides count from the sequence's loop start, so wait math and cue stay
-- exact against the same staged data.
---@param self BattleTimeline
---@param trainerSelector string staged backpic selector behind the throw
---@return integer? windup ticks before the arc starts, nil when the staged sequence is too short for a release
local function throwReleaseTicks(self, trainerSelector)
  local pictures = assert(self._trainerPictures, "throws resolve staged trainer backpics")
  local entry = assert(pictures[trainerSelector], "player trainer backpic metadata is staged")
  local animation = assert(entry.animation, "player trainer backpic carries its sequence inventory")
  local sequences = assert(animation.sequences, "trainer backpics stage source animation sequences")
  local throwAnim = nil
  for _, sequence in ipairs(sequences) do
    if type(sequence) == "table" and sequence.sourceSequence == 1 then
      throwAnim = sequence
      break
    end
  end
  throwAnim = assert(throwAnim, "trainer backpics stage the source throw sequence")
  local frames = assert(throwAnim.frames, "throw sequences carry staged source frames")
  local loopStart = throwAnim.loopStartFrameIdx or 0
  assert(type(loopStart) == "number" and loopStart % 1 == 0 and loopStart >= 0, "throw sequences declare a loop start")
  if #frames < loopStart + 3 then
    -- Degenerate staging without a full throw sequence: no release to
    -- count, so the cue holds the ball through the exit walk only.
    return nil
  end
  local ticks = 0
  for index = loopStart + 1, loopStart + 3 do
    local duration = frames[index].durationTicks
    assert(
      type(duration) == "number" and duration % 1 == 0 and duration >= 0,
      "throw frames carry finite staged durations"
    )
    ticks = ticks + math.ceil(duration / BattleTimeline.TRAINER_ANIM_RATE)
  end
  return math.min(ticks, BattleTimeline.THROW_EXIT_TICKS)
end

-- Forward send-out addressing: the opening thrower reads side types and
-- the follower slot before their owners' definitions below.
local battlerTypeOf, isFollowSendOut
-- The staged drawable of one ball source cell: the throw animation's
-- frames and the opening animation's frames share the ball's own palette.
---@param ballKey string semantic ball key behind the sprite
---@param frameIndex integer zero-based source throw-animation cell
---@return string drawableKey
local function ballCellKey(ballKey, frameIndex)
  return "battle-ball:" .. ballKey .. ":" .. tostring(frameIndex)
end

-- The ball's current source frame during a throw. A flashing kind never
-- plays the opening sequence: its throw cell whitens through the flight.
-- The other kinds run the opening animation; the trainerless send-outs
-- force the source's opened-ball cell at the flash tick instead of
-- following the staged cell durations, while the trainer's own throw
-- follows them.
---@param cue table<string, unknown> open-phase ball throw cue
---@return string? drawableKey of the shown opening frame, nil while the throw cell holds
local function openBallFrameKey(cue)
  local opening = cue.opening --[[@as { frames: { drawableKey: string, durationTicks: integer }[] }?]]
  if opening == nil or cue.flashing == true then
    return nil
  end
  local openElapsed = cue.openElapsed --[[@as integer]]
  if cue.openingStyle == "forced" then
    -- SetAnim lands one setup step after the arc; the sixth open step
    -- forces the source's third cell (the opened ball halves) where the
    -- flash starts.
    if openElapsed < 2 then
      return nil
    end
    if
      openElapsed < cue.openEventTick --[[@as integer]]
    then
      return opening.frames[1].drawableKey
    end
    local forced = opening.frames[3] or opening.frames[#opening.frames]
    return forced.drawableKey
  end
  local animTick = openElapsed - 1
  if animTick < 1 then
    return nil
  end
  local elapsed = 0
  for _, frame in ipairs(opening.frames) do
    elapsed = elapsed + frame.durationTicks
    if animTick <= elapsed then
      return frame.drawableKey
    end
  end
  return opening.frames[#opening.frames].drawableKey
end

-- The source ball kind behind one battler type, and whether it blends its
-- palette white during the throw.
---@param self BattleTimeline
---@param combatant integer battler under lookup
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return integer? kind
local function ballKindOf(self, combatant, appearance)
  return BattleTimeline.BALL_KIND_BY_BATTLER_TYPE[battlerTypeOf(self, combatant, appearance)]
end

---@param kind integer? source ball kind
---@return boolean
local function ballFlashes(kind)
  return kind ~= nil and BattleTimeline.BALL_FLASHING_KINDS[kind] == true
end

-- The source blend coefficient at one tick of the open, or of the in-arc
-- flash for the flashing kinds: a two-unit step toward fourteen every tick
-- after the blend starts.
---@param elapsed integer source tick relative to the blend start
---@param startTick integer first tick of the blend
---@return integer coefficient 0..14
local function ballFlashCoefficient(elapsed, startTick)
  local step = math.max(0, elapsed - startTick) * BattleTimeline.BALL_FLASH_STEP
  return math.min(BattleTimeline.BALL_FLASH_FULL, step)
end

-- The throw animation's current source cell at one flight tick: the
-- animation loops through its authored frame durations.
---@param cue table<string, unknown> cue carrying the staged throw frames
---@param elapsed integer flight tick since the release
---@return string? drawableKey
local function throwFrameKey(cue, elapsed)
  local throw = cue.throwFrames --[[@as { frames: { drawableKey: string, durationTicks: integer }[] }?]]
  local frames = throw ~= nil and throw.frames or nil
  if frames == nil or #frames == 0 then
    return nil
  end
  local total = 0
  for _, frame in ipairs(frames) do
    total = total + frame.durationTicks
  end
  if total <= 0 then
    return frames[1].drawableKey
  end
  local tick = math.max(0, elapsed) % total
  local accumulated = 0
  for _, frame in ipairs(frames) do
    accumulated = accumulated + frame.durationTicks
    if tick < accumulated then
      return frame.drawableKey
    end
  end
  return frames[#frames].drawableKey
end

---@param self BattleTimeline
---@param combatant integer battler receiving the source send-out
---@param role "player"|"foe" source side selected for the opening throw
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return integer nominal throw ticks behind the settle math
---@return boolean true when a queued ball-throw cue owns the ball's open beat
local function enqueueBallThrow(self, combatant, role, appearance)
  if self._openingPresentation == nil then
    return 0, false
  end
  local view = assert(self._latest, "send-out ball selection uses the newest detached battle view")
  local record = appearance
  if record == nil then
    for _, group in ipairs({ view.own, view.foes }) do
      if type(group) == "table" then
        for _, candidate in ipairs(group) do
          if type(candidate) == "table" and candidate.combatant == combatant then
            record = candidate
          end
        end
      end
    end
  end
  local sendOutRecord =
    assert(type(record) == "table" and record, "send-out events resolve their detached battler record") --[[@as { ballKey: unknown, participant?: unknown }]]
  local ballKeyValue = sendOutRecord.ballKey
  local ballKey =
    assert(type(ballKeyValue) == "string" and ballKeyValue, "send-out records carry their semantic ball key")
  local trainerSelector = nil
  local throwOffsets = nil
  local participant = nil
  local pan = role == "player" and BattleAudio.SIDE_PAN.player or BattleAudio.SIDE_PAN.foe
  -- Ball-throw cues own the ball's open beat: the cue plays the open sound,
  -- starts the seal, and flashes where the source reports the ball opened.
  local function enqueueThrow(cue)
    cue.kind = "ball-throw"
    cue.openPan = pan
    cue.combatant = combatant
    cue.appearance = appearance ~= nil and copyValue(appearance) or nil
    cue.throwAnimated = role == "player"
    enqueue(self, cue)
  end
  if role == "player" then
    local trainer = assert(view.playerTrainer, "player throws carry their trainer class") --[[@as table<string, unknown>]]
    trainerSelector = "back:" .. assert(trainer.classKey, "player throws carry their backpic selector") --[[@as string]]
    local playerTrack = nil
    for index, slide in ipairs(self._openingPresentation.trainerSlides) do
      if slide.selector == trainerSelector and slide.visible == true then
        playerTrack = self._trainerSlideTracks[index]
        break
      end
    end
    if playerTrack == nil then
      -- No trainer on screen: mid-battle send-outs fly their own ball
      -- with no windup (Task_PokemonSendOut), unless the follower slides
      -- in ball-free.
      if isFollowSendOut(self, combatant) then
        return 0, false
      end
      local target = assert(
        BattleTimeline.PLAYER_ARC_TARGETS[battlerTypeOf(self, combatant, appearance)],
        "player send-outs arc to a staged side type"
      )
      local arcTicks = BattleTimeline.THROW_ARC_TICKS + BattleTimeline.BALL_ARC_APEX_TICKS
      local openTicks = ballFlashes(ballKindOf(self, combatant, appearance)) and BattleTimeline.BALL_FLASHING_OPEN_TICKS
        or BattleTimeline.THROW_OPEN_TICKS
      enqueueThrow({
        selector = "ball:" .. ballKey,
        requiresImage = "battle-ball:" .. ballKey .. ":0",
        trainerless = true,
        fromX = BattleTimeline.PLAYER_ARC_START.x,
        fromY = BattleTimeline.PLAYER_ARC_START.y,
        targetX = target.x,
        targetY = target.y,
        -- Task_PokemonSendOut builds a kind 6/8/7 ball in mode 0:
        -- RunThrowArc holds at the apex and reports opened as the in-arc
        -- blend finishes, so the open phase is the blend tail.
        arcTicks = arcTicks,
        apexHoldTicks = BattleTimeline.BALL_ARC_APEX_TICKS,
        nominalTicks = arcTicks + openTicks,
      })
      return arcTicks + openTicks, true
    end
    local entry = assert(self._trainerPictures[trainerSelector], "player trainer backpic metadata is staged")
    assert(type(entry.animation) == "table", "player trainer backpic carries its sequence-zero compatibility record")
    assert(type(entry.animation.sequences) == "table", "player trainer backpic stages source animation sequences")
    throwOffsets = assert(entry.throwOffsets, "animated player trainer backpics carry source throw anchors")
    local target = assert(
      BattleTimeline.PLAYER_ARC_TARGETS[battlerTypeOf(self, combatant, appearance)],
      "player send-outs arc to a staged side type"
    )
    if isFollowSendOut(self, combatant) then
      -- The follower slides in with no ball behind it: the trainer still
      -- walks off (marking the throw handled so a doubles partner arcs
      -- from the release point), but no arc, open, or burst follows.
      playerTrack.throwQueued = true
      enqueueThrow({
        trainerSelector = trainerSelector,
        noBall = true,
        nominalTicks = BattleTimeline.THROW_EXIT_TICKS,
      })
      return BattleTimeline.THROW_EXIT_TICKS, false
    end
    if playerTrack.throwQueued == true then
      -- Doubles partner: the trainer already left with the first ball, so
      -- only the arc and open run, from the release point the first throw
      -- stashes when it releases (resolved at cue start, not here: the
      -- first throw has not run yet at enqueue time). The partner's own
      -- kind 6/8/7 ball runs the same apex hold and in-arc blend.
      local arcTicks = BattleTimeline.THROW_ARC_TICKS + BattleTimeline.BALL_ARC_APEX_TICKS
      local openTicks = ballFlashes(ballKindOf(self, combatant, appearance)) and BattleTimeline.BALL_FLASHING_OPEN_TICKS
        or BattleTimeline.THROW_OPEN_TICKS
      enqueueThrow({
        selector = "ball:" .. ballKey,
        trainerSelector = trainerSelector,
        throwOffsets = throwOffsets,
        requiresImage = "battle-ball:" .. ballKey .. ":0",
        arcOnly = true,
        targetX = target.x,
        targetY = target.y,
        arcTicks = arcTicks,
        apexHoldTicks = BattleTimeline.BALL_ARC_APEX_TICKS,
        nominalTicks = arcTicks + openTicks,
      })
      return arcTicks + openTicks, true
    end
    playerTrack.throwQueued = true
  else
    local participantValue = sendOutRecord.participant
    participant =
      assert(type(participantValue) == "number" and participantValue, "foe send-outs carry their trainer participant")
    local slideTrack = nil
    for index, slide in ipairs(self._openingPresentation.trainerSlides) do
      local track = self._trainerSlideTracks[index]
      if slide.role == "foe" and slide.visible == true and track.participant == participant then
        slideTrack = track
        break
      end
    end
    if slideTrack == nil then
      -- No trainer on screen: the foe ball opens in place on its own
      -- (Task_PokemonSendOut kind 1/3/5), with no exit walk behind it.
      local target = assert(
        FOE_BALL_START_BY_BATTLER_TYPE[battlerTypeOf(self, combatant, appearance)],
        "foe send-outs open at a staged source ball position"
      )
      enqueueThrow({
        selector = "ball:" .. ballKey,
        requiresImage = "battle-ball:" .. ballKey .. ":0",
        trainerless = true,
        openOnly = true,
        fromX = target.x,
        fromY = target.y,
        targetX = target.x,
        targetY = target.y,
        nominalTicks = BattleTimeline.BALL_IN_PLACE_ARC_TICKS + BattleTimeline.THROW_OPEN_TICKS,
      })
      return BattleTimeline.BALL_IN_PLACE_ARC_TICKS + BattleTimeline.THROW_OPEN_TICKS, true
    end
    local start = assert(
      FOE_BALL_START_BY_BATTLER_TYPE[
        slideTrack.sourceBattlerType --[[@as integer]]
      ],
      "foe trainer type has a source ball start position"
    )
    -- Task_ThrowPokeball walks the foe trainer off while the pre-created
    -- kind 1/3/5 ball runs its own in-place open: the cue owns both (its
    -- in-place open seals and sounds on the open tick), so it runs the
    -- trainer's twenty-one exit frames and the ball's thirty
    -- arc-plus-open frames.
    enqueue(self, {
      kind = "trainer-exit",
      role = "foe",
      participant = participant,
      selector = "ball:" .. ballKey,
      combatant = combatant,
      openPan = pan,
      ballX = start.x,
      ballY = start.y,
      requiresImage = "battle-ball:" .. ballKey .. ":0",
      nominalTicks = BattleTimeline.BALL_IN_PLACE_ARC_TICKS + BattleTimeline.THROW_OPEN_TICKS,
    })
    return BattleTimeline.BALL_IN_PLACE_ARC_TICKS + BattleTimeline.THROW_OPEN_TICKS, true
  end
  local selector = "ball:" .. ballKey
  local releaseTicks = throwReleaseTicks(self, trainerSelector)
  local nominalTicks
  local skipArc = releaseTicks == nil
  if skipArc then
    nominalTicks = BattleTimeline.THROW_EXIT_TICKS
  else
    nominalTicks = releaseTicks + BattleTimeline.THROW_ARC_TICKS + BattleTimeline.THROW_OPEN_TICKS
  end
  local target = assert(
    BattleTimeline.PLAYER_ARC_TARGETS[battlerTypeOf(self, combatant, appearance)],
    "player send-outs arc to a staged side type"
  )
  enqueueThrow({
    selector = selector,
    trainerSelector = trainerSelector,
    throwOffsets = throwOffsets,
    requiresImage = "battle-ball:" .. ballKey .. ":0",
    nominalTicks = nominalTicks,
    skipArc = skipArc,
    targetX = target.x,
    targetY = target.y,
  })
  return nominalTicks, true
end

---@param view table<string, unknown> detached view carrying semantic trainer keys
---@param wild boolean
---@return table<integer, table<string, unknown>> public trainer slide states
---@return table<integer, { delay: integer, elapsed: integer, direction: integer, targetX: integer, speed: integer }> source slide tracks
local function openingTrainerSlides(self, view, wild)
  local slides = {}
  local tracks = {}
  local playerTrainerValue = view.playerTrainer
  assert(type(playerTrainerValue) == "table", "opening views carry the player's semantic trainer class")
  local playerTrainer = playerTrainerValue --[[@as table<string, unknown>]]
  local playerClassKey = playerTrainer.classKey
  assert(type(playerClassKey) == "string", "opening player trainer class is semantic")
  assert(playerClassKey ~= "", "opening player trainer class is semantic")
  local foeTrainerParticipants = {}
  local participants = assert(view.participants, "battle views carry the source participant roster")
  for _, participant in ipairs(participants) do
    if
      participant.side == 2
      and type(participant.controller) == "string"
      and participant.controller:match("^trainer:")
    then
      foeTrainerParticipants[#foeTrainerParticipants + 1] = participant.participant
    end
  end
  local function addSlide(role, selector, x, y, direction, targetX, participant, sourceBattlerType)
    local entry = assert(self._trainerPictures[selector], "opening trainers use staged source frame metadata")
    local animationData = assert(entry.animation, "opening trainer metadata carries sequence-zero source frames")
    local sequences = assert(animationData.sequences, "trainer metadata carries the staged source sequence inventory")
    local animation = #sequences > 2 and sequences[3] or animationData
    local sourceSequence = animation.sourceSequence --[[@as integer]]
    local frames = assert(animation.frames, "opening trainer metadata carries ordered source frames")
    assert(type(frames) == "table" and #frames > 0, "opening trainer metadata carries source frames")
    local initialFrame = assert(animation.loopStartFrameIdx, "trainer source sequences declare their initial frame")
    slides[#slides + 1] = {
      role = role,
      selector = selector,
      participant = participant,
      sourceSequence = sourceSequence,
      x = x,
      y = y,
      frame = initialFrame,
      visible = true,
      phase = "intro-delay",
    }
    tracks[#tracks + 1] = {
      delay = 28,
      elapsed = 0,
      direction = direction,
      targetX = targetX,
      speed = 8,
      frames = frames,
      animation = animation,
      sourceSequenceCount = #sequences,
      throwQueued = false,
      frame = initialFrame,
      frameElapsed = 0,
      frameDirection = 1,
      animationActive = true,
      encounterWaiting = false,
      encounterComplete = false,
      attributeFrame = nil,
      participant = participant,
      sourceBattlerType = sourceBattlerType,
    }
  end
  -- Wild battles send the lead out with no trainer on screen
  -- (BtlCmd_PokemonSlideIn/PokemonSendOut player side); trainer
  -- battles show the player's backpic walking in and throwing.
  -- Safari is wild-shaped but its encounter subscript stages the
  -- player backpic at the solo anchor and keeps it for the whole
  -- launch, so the player slide rides the same machinery with no
  -- foe trainer behind it.
  local safari = self:_viewBalls(view) ~= nil
  if not wild or safari then
    addSlide("player", "back:" .. playerClassKey, 336, 112, -1, 64)
  end
  if not wild then
    local trainers = view.foeTrainers --[[@as table<integer, table<string, unknown>>]]
    assert(type(trainers) == "table", "trainer openings carry foe class records")
    assert(#trainers > 0, "trainer openings carry at least one opponent trainer")
    assert(#foeTrainerParticipants >= #trainers, "each foe trainer picture resolves to its source participant")
    local entrance = #trainers == 1 and {
      { x = -80, y = 50, targetX = 192 },
    } or {
      { x = -60, y = 50, targetX = 216 },
      { x = -100, y = 42, targetX = 176 },
    }
    assert(#trainers <= #entrance, "HGSS has at most two physical trainers on the opposing side")
    for index, trainerRecord in ipairs(trainers) do
      local trainer = trainerRecord --[[@as table<string, unknown>]]
      local classKey = assert(trainer.classKey, "foe trainer class is semantic") --[[@as string]]
      assert(classKey ~= "", "foe trainer class is semantic")
      local slot = entrance[index]
      local sourceBattlerType = #trainers == 1 and 1 or (index == 1 and 3 or 5)
      addSlide(
        "foe",
        "front:" .. classKey,
        slot.x,
        slot.y,
        1,
        slot.targetX,
        foeTrainerParticipants[index],
        sourceBattlerType
      )
    end
  end
  return slides, tracks
end

---@param self BattleTimeline
---@param slide table<string, unknown> trainer pose under selection
---@param track table<string, unknown> source trainer track under selection
---@param sourceSequence integer source NANR sequence ID
local function selectTrainerSequence(self, slide, track, sourceSequence)
  local entry = assert(self._trainerPictures[
    slide.selector --[[@as string]]
  ])
  local animationData = assert(entry.animation, "trainer source metadata carries sequence zero")
  local animation = sourceSequence == 0 and animationData or animationData.sequences[sourceSequence + 1]
  assert(animation ~= nil, "trainer source sequence is staged")
  track.animation = animation
  track.frames = assert(animation.frames, "trainer sequences carry source frames")
  track.frame = assert(animation.loopStartFrameIdx, "trainer source sequences declare their initial frame")
  track.frameElapsed = 0
  track.frameDirection = 1
  track.animationActive = true
  track.attributeFrame = nil
  slide.sourceSequence = sourceSequence
  slide.frame = track.frame
end

---@return table<integer, table<string, unknown>> detached player and foe terrain positions
---@return table<integer, { role: "player"|"foe", delay: integer, elapsed: integer, direction: integer, targetX: integer, speed: integer }> source slide tracks
local function openingTerrainSlides()
  return {
    { role = "player", x = 336, y = 136, visible = true, phase = "intro-delay" },
    { role = "foe", x = -80, y = 88, visible = true, phase = "intro-delay" },
  }, {
    { role = "player", delay = 28, elapsed = 0, direction = -1, targetX = 64, speed = 8 },
    { role = "foe", delay = 28, elapsed = 0, direction = 1, targetX = 192, speed = 8 },
  }
end

---@param cue table<string, unknown> typed one-shot sound cue under queueing
local function emitSound(self, cue)
  assert(type(cue) == "table" and type(cue.kind) == "string", "sound cues carry their typed kind")
  self._pendingSounds[#self._pendingSounds + 1] = cue
  if self._sound ~= nil then
    self._sound(cue)
    -- Headless recording sinks voice the legacy string cry role while
    -- the screen drains the typed cue: the pending table keeps the
    -- single production voice, and the extra string keeps the direct
    -- timeline boundary legible without a second production sound.
    if cue.kind == "cry" and type(cue.species) == "string" and cue.species ~= "" then
      self._sound("cry:" .. cue.species)
    end
  end
end

-- One staged effect cue behind battle flows.
---@param symbol string staged effect sequence symbol
---@param mix table<string, unknown>? optional source mix facts
---@return table<string, unknown> typed effect cue
local function effectCue(symbol, mix)
  assert(type(symbol) == "string" and symbol ~= "", "effect cues name their staged symbol")
  local cue = { kind = "effect", symbol = symbol }
  if mix ~= nil then
    for key, value in pairs(mix) do
      cue[key] = value
    end
  end
  return cue
end

-- One staged victory-music cue behind terminal results. Unlike effect
-- cues it swaps the battle BGM instead of firing the sound machine.
---@param symbol string staged victory BGM symbol
---@return table<string, unknown> typed music cue
local function musicCue(symbol)
  assert(type(symbol) == "string" and symbol ~= "", "music cues name their staged symbol")
  return { kind = "music", symbol = symbol }
end

---@param symbol string staged fanfare sequence symbol
---@param waitForVoice boolean? hold following cues until the fanfare completes
---@return table<string, unknown> typed fanfare cue
local function fanfareCue(symbol, waitForVoice)
  assert(type(symbol) == "string" and symbol ~= "", "fanfare cues name their staged symbol")
  return { kind = "fanfare", symbol = symbol, waitForVoice = waitForVoice == true }
end

-- One send-out cry cue for a battler: the view-carried species and
-- form with its player/foe side. The screen resolves the numeric cry
-- identity and the side mix convention at dispatch.
---@param species string view-carried species key
---@param form integer|nil view-carried form, nil reads as the species bank
---@param foe boolean true for the foe send-out, false for the player send-out
---@param pattern integer? source cry pattern, absent for ordinary send-out
---@param waitForVoice boolean? hold following cues until this cry ends
---@return table<string, unknown> typed cry cue
local function cryCue(species, form, foe, pattern, waitForVoice)
  assert(type(species) == "string" and species ~= "", "cry cues name their view species")
  return {
    kind = "cry",
    species = species,
    form = form,
    foe = foe == true,
    pattern = pattern,
    waitForVoice = waitForVoice == true,
  }
end

-- Compares two frozen request records field by field: a redelivered
-- occurrence must select byte-identical content, never a revised
-- decision. Packet identities stay out of the comparison because
-- delivery numbering is diagnostic only.
---@param before table<string, unknown> ledgered request behind the comparison
---@param after table<string, unknown> redelivered request behind the comparison
---@return boolean identical true when the redelivery changes no earlier decision
---@return string? mismatch human-readable first difference, nil when identical
local function compareRequests(before, after)
  local function compare(path, left, right)
    if type(left) ~= type(right) then
      return path .. " changes type from " .. type(left) .. " to " .. type(right)
    end
    if type(left) == "table" then
      for key, value in pairs(left) do
        if key ~= "packetId" then
          local difference = compare(path .. "." .. tostring(key), value, right[key])
          if difference ~= nil then
            return difference
          end
        end
      end
      for key, _ in
        pairs(right --[[@as table<string, unknown>]])
      do
        if key ~= "packetId" and left[key] == nil then
          return path .. "." .. tostring(key) .. " appears only in the redelivery"
        end
      end
      return nil
    end
    if left ~= right then
      return path .. " changes from " .. tostring(left) .. " to " .. tostring(right)
    end
    return nil
  end
  local mismatch = compare("request", before, after)
  return mismatch == nil, mismatch
end

-- Records one selected request in the per-launch ledger, including
-- recorded omissions. A repeated identity with identical content
-- stays a silent no-op; a repeated identity with different content is
-- an explicit presentation error instead of a revised decision.
---@param self BattleTimeline
---@param request table<string, unknown> frozen request behind the ledger entry
---@param kind string event kind behind the ledger entry, disambiguating reused sequence numbers
---@return boolean fresh true when the identity is recorded for the first time
local function ledgerRecord(self, request, kind)
  -- Ledger identity joining the frozen coordinates; local to the one
  -- recorder that mints it.
  ---@param launchId string owning launch identity behind the ledger entry
  ---@param eventSequence integer kernel event sequence behind the ledger entry
  ---@param ordinal integer selected source-call ordinal behind the ledger entry
  ---@param eventKind string event kind behind the ledger entry, disambiguating reused sequence numbers
  ---@return string ledger identity joining the frozen coordinates
  local function ledgerKeyOf(launchId, eventSequence, ordinal, eventKind)
    return launchId .. "\0" .. tostring(eventSequence) .. "\0" .. tostring(ordinal) .. "\0" .. eventKind
  end
  local identity = assert(request.identity, "ledgered requests carry their occurrence identity") --[[@as table<string, unknown>]]
  local launchId = assert(identity.launchId, "ledgered requests name their launch") --[[@as string]]
  local eventSequence = assert(identity.eventSequence, "ledgered requests name their event sequence") --[[@as integer]]
  local ordinal = assert(identity.ordinal, "ledgered requests number their source call") --[[@as integer]]
  local key = ledgerKeyOf(launchId, eventSequence, ordinal, kind)
  local known = self._ledger[key]
  if known ~= nil then
    local identical, mismatch = compareRequests(known.request --[[@as table<string, unknown>]], request)
    if not identical then
      error(
        "native request " .. key .. " for launch " .. launchId .. " reselects different content: " .. tostring(mismatch),
        0
      )
    end
    return false
  end
  self._ledger[key] = {
    identity = copyValue(identity),
    disposition = request.disposition,
    effectKey = request.effectKey,
    request = copyValue(request),
  }
  return true
end

-- Detached selection input for one event: the event with defaulted
-- legacy identity facts and detached views with defaulted legacy slot
-- facts. Production facts already carry real activation and position
-- values and pass through untouched; the packet itself is never
-- mutated.
---@param event table<string, unknown> sanitized event under selection
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
---@return table<string, unknown> detached event behind selection
---@return table<string, unknown> detached envelope behind selection
local function selectionInput(event, packet)
  -- Defaulted legacy identity facts for one actor/target entry: records
  -- predating activation facts bind their native combatant identity, so
  -- long-standing emissions without activation keep resolving the same
  -- event-time slot. Records carrying real facts pass through
  -- untouched; nothing here invents an entry that is absent.
  ---@param entry table<string, unknown> actor/target identity under selection
  local function defaultEntryIdentity(entry)
    if entry.activation == nil then
      entry.activation = entry.combatant
    end
    if entry.position == nil then
      entry.position = entry.combatant
    end
  end
  -- Defaulted legacy slot facts for one event-time view record: active
  -- records without activation or position bind their native combatant
  -- identity, matching the actor/target rule above. Benched reserves
  -- keep no slot facts: inventing positions from combatant identities
  -- would pollute the live side order with phantom slots.
  ---@param record table<string, unknown> event-time view record under selection
  local function defaultViewRecord(record)
    if record.active ~= false then
      if record.activation == nil then
        record.activation = record.combatant
      end
      if record.position == nil then
        record.position = record.combatant
      end
    end
  end
  local detached = copyValue(event) --[[@as table<string, unknown>]]
  for _, group in ipairs({ "actors", "targets" }) do
    local entries = detached[group]
    if type(entries) == "table" then
      for _, entry in
        ipairs(entries --[[@as table<integer, table<string, unknown>>]])
      do
        if type(entry) == "table" then
          defaultEntryIdentity(entry)
        end
      end
    end
  end
  local envelope = {
    launchId = packet.launchId,
    packetId = packet.packetId,
    before = copyValue(packet.before),
    after = copyValue(packet.after),
    eventTime = copyValue(detached.eventTime),
  } --[[@as table<string, unknown>]]
  for _, name in ipairs({ "before", "after" }) do
    local view = envelope[name] --[[@as table<string, unknown>?]]
    if type(view) == "table" then
      for _, group in ipairs({ "own", "foes" }) do
        local records = view[group]
        if type(records) == "table" then
          for _, record in
            ipairs(records --[[@as table<integer, table<string, unknown>>]])
          do
            if type(record) == "table" then
              defaultViewRecord(record)
            end
          end
        end
      end
    end
  end
  return detached, envelope
end

-- Indexes backward cost links carried by the fresh batch: an owning
-- event sequence pointing at its actual cost-health event sequence.
-- Links must stay inside one launch and one action and name the same
-- subject activation; a missing, duplicate, cross-action,
-- cross-activation, or future-guess link is a presentation error.
-- No producer carries cost facts yet, so live batches index empty.
---@param launch string owning launch identity behind the batch
---@param fresh table<integer, table<string, unknown>> fresh events in sequence order
---@return table<integer, integer> costLinks owning event sequence to cost event sequence
local function indexCostLinks(launch, fresh)
  local bySequence = {} ---@type table<integer, table<string, unknown>>
  for _, event in ipairs(fresh) do
    if type(event.sequence) == "number" then
      bySequence[
        event.sequence --[[@as integer]]
      ] = event
    end
  end
  local costLinks = {} ---@type table<integer, integer>
  for _, event in ipairs(fresh) do
    local presentation = type(event.presentation) == "table" and event.presentation or nil
    local links = {} ---@type table<integer, unknown>
    local follows = false
    if type(presentation) == "table" then
      local execution = presentation.execution --[[@as table<string, unknown>?]]
      if type(execution) == "table" and type(execution.costEventSequence) == "number" then
        links[
          event.sequence --[[@as integer]]
        ] = execution.costEventSequence
      end
      local operation = presentation.operation --[[@as table<string, unknown>?]]
      if
        type(operation) == "table"
        and operation.kind == "health-cost"
        and type(operation.ownerEventSequence) == "number"
      then
        links[
          operation.ownerEventSequence --[[@as integer]]
        ] = event.sequence
        follows = true
      end
      if
        type(operation) == "table"
        and operation.kind == "substitute-created"
        and type(operation.costEventSequence) == "number"
      then
        links[
          event.sequence --[[@as integer]]
        ] = operation.costEventSequence
      end
    end
    for ownerSequence, costSequence in pairs(links) do
      local cost = costSequence --[[@as integer]]
      local owner = bySequence[
        ownerSequence --[[@as integer]]
      ]
      local costEvent = bySequence[cost]
      if owner == nil or costEvent == nil then
        error("cost link " .. tostring(ownerSequence) .. " for launch " .. launch .. " names a missing event", 0)
      end
      -- Owner-linked health costs (Ghost Curse) follow their use; every
      -- other cost precedes the event it pays for.
      if follows and cost <= ownerSequence then
        error("cost link " .. tostring(ownerSequence) .. " for launch " .. launch .. " precedes its owner", 0)
      elseif not follows and cost >= ownerSequence then
        error("cost link " .. tostring(ownerSequence) .. " for launch " .. launch .. " guesses a future cost event", 0)
      end
      if owner.actionId ~= costEvent.actionId then
        error("cost link " .. tostring(ownerSequence) .. " for launch " .. launch .. " crosses actions", 0)
      end
      if
        costLinks[
          ownerSequence --[[@as integer]]
        ] ~= nil
      then
        error("cost link " .. tostring(ownerSequence) .. " for launch " .. launch .. " has a duplicate cost", 0)
      end
      costLinks[
        ownerSequence --[[@as integer]]
      ] = cost
    end
  end
  return costLinks
end

-- Refreshes the known source-slot facts from the batch views in event
-- order and snapshots them for one selector call. Retired bindings
-- persist until the same declared position pictures a replacement;
-- redelivered facts never advance the map because only fresh batches
-- refresh it.
---@param self BattleTimeline
---@param packet table<string, unknown> delivery carrying event-time views
---@return table<integer, table<string, unknown>> detached source-slot snapshot in declared slot order
local function snapshotSourceBindings(self, packet)
  local function refresh(view)
    if type(view) ~= "table" then
      return
    end
    for _, group in ipairs({ "own", "foes" }) do
      local records = view[group] --[[@as table<integer, table<string, unknown>>?]]
      if type(records) == "table" then
        for _, record in ipairs(records) do
          if type(record) == "table" and type(record.side) == "number" and type(record.position) == "number" then
            local key = tostring(record.side) .. "\0" .. tostring(record.position)
            self._sourceBindings[key] = {
              side = record.side,
              position = record.position,
              combatant = record.combatant,
              activation = record.activation,
              appearance = copyValue(record.species ~= nil and {
                species = record.species,
                form = record.form,
                gender = record.gender,
                shiny = record.shiny,
                personality = record.personality,
              } or nil),
            }
          end
        end
      end
    end
  end
  refresh(packet.before)
  refresh(packet.after)
  refresh(packet.eventTime)
  local snapshot = {} ---@type table<integer, table<string, unknown>>
  for _, binding in pairs(self._sourceBindings) do
    snapshot[#snapshot + 1] = copyValue(binding)
  end
  local function bySideThenPosition(left, right)
    local leftSide = left.side --[[@as integer]]
    local rightSide = right.side --[[@as integer]]
    if leftSide ~= rightSide then
      return leftSide < rightSide
    end
    local leftPosition = left.position --[[@as integer]]
    local rightPosition = right.position --[[@as integer]]
    return leftPosition < rightPosition
  end
  table.sort(snapshot, bySideThenPosition)
  return snapshot
end

-- Freezes each topology binding's native picture anchor beside its slot:
-- POKEPIC_Y at the settled slot row (the row plus the species picture
-- height) and POKEPIC_SHADOW_H, the facts native callbacks read to place
-- effect layers over a battler. Bindings whose event-time record names no
-- portrait stay unanchored.
---@param self BattleTimeline
---@param packet table<string, unknown> delivery carrying event-time views
---@param slots table<integer, table<string, number>> published native slot rows
---@param request table<string, unknown> frozen request under anchoring
local function anchorTopology(self, packet, slots, request)
  local appearanceOf = self._faintAppearance
  local playback = request.playback --[[@as table<string, unknown>?]]
  local topology = type(playback) == "table" and playback.topology or nil
  if appearanceOf == nil or type(topology) ~= "table" then
    return
  end
  local function recordOf(binding)
    for _, name in ipairs({ "eventTime", "before", "after" }) do
      local view = packet[name]
      if type(view) == "table" then
        for _, group in ipairs({ view.own, view.foes }) do
          if type(group) == "table" then
            for _, record in ipairs(group) do
              if
                type(record) == "table"
                and record.combatant == binding.combatant
                and record.activation == binding.activation
              then
                return record
              end
            end
          end
        end
      end
    end
    return nil
  end
  local function anchor(binding)
    if type(binding) ~= "table" or binding.pictureY ~= nil then
      return
    end
    local record = recordOf(binding)
    local appearance = record ~= nil and appearanceOf(record) or nil
    if appearance == nil then
      return
    end
    for _, row in ipairs(slots) do
      if row.sideType == binding.sideType then
        binding.pictureY = row.settledY + appearance.height
        binding.pictureHeight = appearance.height
        binding.shadowHeight = appearance.shadowHeight
        return
      end
    end
  end
  anchor(topology.attacker)
  anchor(topology.defender)
  anchor(topology.attackerPartner)
  anchor(topology.defenderPartner)
  for _, list in ipairs({ topology.targets, topology.sourceBattlers }) do
    if type(list) == "table" then
      for _, binding in ipairs(list) do
        anchor(binding)
      end
    end
  end
end

-- Selects the frozen requests for every fresh event exactly once and
-- records each in the per-launch ledger, including omissions. The
-- selector runs once per event; redelivery replays identical content
-- and queues nothing new.
---@param self BattleTimeline
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
---@param fresh table<integer, table<string, unknown>> fresh events in sequence order
---@return table<string, table<integer, table<string, unknown>>> frozen requests by event sequence and kind
local function prepassRequests(self, packet, fresh)
  local launch = packet.launchId --[[@as string]]
  local slots = self._slotGeometry
  if slots == nil then
    error("native requests for launch " .. launch .. " need their published slot geometry", 0)
  end
  local costLinks = indexCostLinks(launch, fresh)
  local perEvent = {} ---@type table<string, table<integer, table<string, unknown>>>
  for _, event in ipairs(fresh) do
    local detached, envelope = selectionInput(event, packet)
    local bindings = snapshotSourceBindings(self, envelope)
    local ok, selected = pcall(BattlePresentationFlow.animationPlayback, envelope, detached, slots, {
      battleScene = self._battleScene,
      sourceBindings = bindings,
      costLinks = costLinks,
    })
    if not ok then
      error(
        "native requests for launch "
          .. launch
          .. " event "
          .. tostring(event.sequence)
          .. " kind "
          .. tostring(event.kind)
          .. " fail selection: "
          .. tostring(selected),
        0
      )
    end
    local requests = selected --[[@as table<integer, table<string, unknown>>]]
    for _, request in ipairs(requests) do
      anchorTopology(self, envelope, slots, request)
      ledgerRecord(self, request, event.kind --[[@as string]])
    end
    if type(event.sequence) == "number" and type(event.kind) == "string" then
      perEvent[
        tostring(event.sequence) .. "\0" .. event.kind --[[@as string]]
      ] = requests
    end
  end
  return perEvent
end

-- Demands the exact selected effect behind one ledgered request cue.
-- The cue itself stays ordered behind the event narration and ahead
-- of its hit and health work, and still holds every later cue until
-- the player occurrence actually completes. Each admitted request
-- queues exactly one cue; redeliveries replay identical ledger
-- content and queue nothing new. Generic impact and effectiveness
-- voices stay silent on this path because the selected program owns
-- audio timing.
---@param self BattleTimeline
---@param cue table<string, unknown> native-effect cue under admission
local function beginNativeEffect(self, cue)
  if cue.startAttempted == true then
    return
  end
  cue.startAttempted = true
  -- Without a usable animation collaborator the routed cue fails
  -- loudly with provenance: a declined (false) or missing
  -- collaborator never holds forever or settles as a silent
  -- generic success. A never-provided collaborator never reaches
  -- this boundary because enqueue skips native cues entirely.
  local collaborator = self._effects
  if type(collaborator) ~= "table" then
    error(
      "native effect "
        .. tostring(cue.effectKey)
        .. " for launch "
        .. tostring(cue.launchId)
        .. " has no animation collaborator",
      0
    )
  end
  local starter = collaborator.start --[[@as fun(cue: table<string, unknown>): table<string, unknown>?]]
  if type(starter) ~= "function" then
    error(
      "native effect "
        .. tostring(cue.effectKey)
        .. " for launch "
        .. tostring(cue.launchId)
        .. " has no animation start",
      0
    )
  end
  local ok, handle = pcall(starter, cue)
  if ok then
    cue.handle = handle
  else
    error(
      "native effect "
        .. tostring(cue.effectKey)
        .. " for launch "
        .. tostring(cue.launchId)
        .. " start failed: "
        .. tostring(handle),
      0
    )
  end
end

-- Executed moves behind each action's hit events in one batch; an
-- empty-string member marks a hit whose executed move is unknown,
-- which keeps owning its action's uses. Built once per batch in the
-- translation prepass so per-event cue enqueue never rescans.
---@param batch table<integer, table<string, unknown>> fresh events in sequence order
---@return table<string, table<string, boolean>> hit effects by action key
local function batchHitEffects(batch)
  local effects = {} ---@type table<string, table<string, boolean>>
  for _, batchEvent in ipairs(batch) do
    if batchEvent.kind == "struck" then
      local action = batchEvent.actionId
      if type(action) ~= "number" and type(action) ~= "string" then
        action = batchEvent.sequence
      end
      local key = tostring(action)
      local entry = effects[key]
      if entry == nil then
        entry = {}
        effects[key] = entry
      end
      local presentation = batchEvent.presentation --[[@as table<string, unknown>?]]
      local execution = type(presentation) == "table" and presentation.execution or nil
      local executed = type(execution) == "table" and execution.executedMove or nil
      if type(executed) == "string" then
        entry[executed] = true
      else
        entry[""] = true
      end
    end
  end
  return effects
end

-- Whether the use announcement owns its action's visual: an attack
-- announcement alone never proves a source animation call, so a use
-- event sharing its action with a hit event playing the same executed
-- move in the same batch only narrates while the hit drains the
-- visual. A use with no hit in the batch is a no-strike execution
-- and drains its own selected call, as is a use whose executed move
-- differs from every hit sibling's: a calling move's own gesture and
-- its drawn strike are distinct source calls sharing one action, so
-- the gesture drains its own cue while the drawn hit keeps its own.
-- Uses whose hit lands in a later batch are closed by the persistent
-- drained-call ledger in enqueueNativeEffect.
-- Queues one native-effect cue per admitted frozen request of the
-- event, behind its narration and ahead of its hit and health work.
-- Omitted requests occupy their ledger identities but enqueue no cue
-- and no invented wait. A use event with a hit sibling only
-- narrates; the hit owns the action's visual. Every admitted request
-- selected by the sole Flow selector drains exactly one cue from the
-- per-batch ledger: omitted requests occupy their identities but
-- enqueue nothing, and narration/health-only emissions translate
-- without a cue. A draining cue without a collaborator fails loudly
-- at its first tick instead of holding silently.
---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
---@param acceptStage (fun(request: table<string, unknown>): boolean)? stage predicate draining only matching anchors
local function enqueueNativeEffect(self, event, packet, acceptStage)
  -- Without an animation collaborator the screen presents the
  -- established generic cue vocabulary: narration and health
  -- translate, and no native cue is ever queued behind a
  -- collaborator that will never arrive.
  if self._effects == nil then
    return
  end
  local requests = self._batchRequests ~= nil
      and type(event.sequence) == "number"
      and type(event.kind) == "string"
      and self._batchRequests[
        tostring(event.sequence) .. "\0" .. event.kind --[[@as string]]
      ]
    or nil
  local hitEffects = self._batchHitEffects
  if requests == nil then
    return
  end
  for _, request in ipairs(requests) do
    if request.disposition == "admit" and (acceptStage == nil or acceptStage(request)) then
      local drains = true
      if event.kind == "move-used" and hitEffects ~= nil then
        local action = event.actionId
        if type(action) ~= "number" and type(action) ~= "string" then
          action = event.sequence
        end
        local entry = hitEffects[tostring(action)]
        if entry ~= nil then
          local presentation = event.presentation --[[@as table<string, unknown>?]]
          local execution = type(presentation) == "table" and presentation.execution or nil
          local executed = type(execution) == "table" and execution.executedMove or nil
          if type(executed) == "string" and entry[""] ~= true then
            drains = entry[executed] ~= true
          else
            drains = false
          end
        end
      end
      -- One source call drains one cue: admitted siblings sharing
      -- the action, kind, selected-call ordinal, and catalog key are
      -- spread continuations of the same call, never new calls.
      -- Repeated hits carry distinct ordinals and still replay.
      if drains and self._batchDrained ~= nil then
        local identity = request.identity --[[@as table<string, unknown>]]
        local action = event.actionId
        if type(action) ~= "number" and type(action) ~= "string" then
          action = event.sequence
        end
        local callKey = tostring(action)
          .. "\0"
          .. tostring(event.kind)
          .. "\0"
          .. tostring(identity.ordinal)
          .. "\0"
          .. tostring(request.effectKey)
        if self._batchDrained[callKey] == true then
          drains = false
        else
          self._batchDrained[callKey] = true
        end
      end
      if drains then
        -- Cross-batch splits of one source call (a use in one packet,
        -- its hit in the next) drain once per launch: the persistent
        -- ledger keys on launch, action, ordinal, and catalog key.
        local drainedCalls = self._drainedCalls
        if drainedCalls == nil then
          drainedCalls = {}
          self._drainedCalls = drainedCalls
        end
        local identity = request.identity --[[@as table<string, unknown>]]
        local actionKey = event.actionId
        if type(actionKey) ~= "number" and type(actionKey) ~= "string" then
          actionKey = event.sequence
        end
        local playback = request.playback
        local playbackContext = type(playback) == "table" and playback.context or nil
        local variant = type(playbackContext) == "table" and playbackContext.animationVariant or nil
        -- Action identifiers are per-turn commit ordinals; the event
        -- belongs to the packet's before-round, so later turns replay
        -- their own identical source calls instead of colliding with
        -- this launch's earlier turn.
        local roundKey = nil
        if type(packet.before) == "table" then
          roundKey = packet.before.round
        end
        if roundKey == nil and type(packet.after) == "table" then
          roundKey = packet.after.round
        end
        local launchKey = tostring(packet.launchId)
          .. "\0"
          .. tostring(roundKey)
          .. "\0"
          .. tostring(actionKey)
          .. "\0"
          .. tostring(identity.ordinal)
          .. "\0"
          .. tostring(request.effectKey)
          .. "\0"
          .. tostring(variant)
        if drainedCalls[launchKey] == true then
          drains = false
        else
          drainedCalls[launchKey] = true
        end
      end
      if drains then
        -- Animation cues carry no occurrence-derived seed: visual
        -- variation flows only from the screen-owned battle visual
        -- stream and the boot SPL stream.
        enqueue(self, {
          kind = "native-effect",
          launchId = packet.launchId,
          packetId = packet.packetId,
          eventSequence = event.sequence,
          actionId = event.actionId,
          effectKey = request.effectKey,
          request = copyValue(request),
          event = event,
        })
      end
    end
  end
end

---@param text string narration wording under presentation
---@param ackable boolean true when the page waits for acknowledgement instead of holding
---@param holdTicks integer? explicit post-text hold in source ticks; absent means the script continues immediately
---@param ackSkipsHold boolean? whether acknowledgement skips this explicit hold
---@return table<string, unknown> queued narration cue
local function enqueueMessage(self, text, ackable, holdTicks, ackSkipsHold)
  self._messageSeq = self._messageSeq + 1
  local cue = {
    kind = "message",
    text = text,
    id = self._messageSeq,
    pages = BattleStagedText.pages(text),
    page = 1,
    revealed = 0,
    hold = 0,
    holdTicks = holdTicks,
    ackSkipsHold = ackSkipsHold == true,
    ackable = ackable == true,
  }
  enqueue(self, cue)
  return cue
end

-- Message-printer helpers shared by narration enqueue, reveal, and
-- acknowledgement.
local Printer = {}

-- Printer controls index glyphs of a one-page message in source order.
---@param text string message wording the controls index
---@param controls table<integer, table<string, unknown>> source printer controls
function Printer.assertControls(text, controls)
  assert(#BattleStagedText.pages(text) == 1, "printer control boundaries index one window page")
  local glyphTotal = 0
  for _ in Utf8Glyphs.iter(text) do
    glyphTotal = glyphTotal + 1
  end
  local previousBoundary = 0
  for index, control in ipairs(controls) do
    local boundary = assert(control.glyphIndex, "printer controls carry a glyph boundary")
    assert(
      type(boundary) == "number" and boundary % 1 == 0 and boundary >= previousBoundary and boundary <= glyphTotal,
      "printer control boundaries stay ordered within the message"
    )
    previousBoundary = boundary
    if control.kind == "pause" then
      local updates = assert(control.updates, "printer pauses carry their update count")
      assert(
        type(updates) == "number" and updates % 1 == 0 and updates >= 0,
        "printer pauses use whole non-negative updates"
      )
    elseif control.kind == "callback" then
      local callback = assert(control.callback, "printer callbacks carry their source id")
      assert(
        type(callback) == "number" and callback % 1 == 0 and callback >= 1 and callback <= 5,
        "printer callback ids stay within the source callback tables"
      )
      assert(control.wait == (callback == 1 or callback == 2), "source callback waits match their callback ids")
    else
      error("unsupported printer control " .. tostring(control.kind) .. " at " .. tostring(index), 0)
    end
  end
end

-- Resolves a staged message without printer controls. A record whose
-- printer runs controls narrates through Printer.enqueueStaged instead,
-- so no source pause or callback is silently dropped.
---@param self BattleTimeline
---@param key string semantic key for a staged retail message
---@param substitutions string[] ordered text substitutions for the source record
---@return string staged text resolved from the source message bank
local function messageText(self, key, substitutions)
  local controls = { controls = {}, glyphCount = 0 }
  local text = self._messageText(self._messageTextContext, key, substitutions, controls)
  assert(#controls.controls == 0, "staged message " .. key .. " runs printer controls: narrate it as staged")
  return text
end

-- Queues one staged battle line with its source printer controls. The
-- battle printer runs BattleSystem_TextPrinterCallback for them.
---@param self BattleTimeline
---@param key string semantic key for a staged retail message
---@param substitutions string[] ordered text substitutions for the source record
---@param holdTicks integer? explicit post-text hold in source ticks
---@param ackSkipsHold boolean? whether acknowledgement skips this explicit hold
---@return table<string, unknown> queued narration cue
function Printer.enqueueStaged(self, key, substitutions, holdTicks, ackSkipsHold)
  local controls = { controls = {}, glyphCount = 0 }
  local text = self._messageText(self._messageTextContext, key, substitutions, controls)
  local cue = enqueueMessage(self, text, false, holdTicks, ackSkipsHold)
  if #controls.controls > 0 then
    Printer.assertControls(text, controls.controls)
    cue.printerControls = controls.controls
    cue.battlePrinter = true
  end
  return cue
end

-- Flow helpers defined beside the translators that share them.
local eventObservation
local foeHealthAt, recallText, enqueueSendOut, speciesOf, enqueueEncounterMessage
local combatName, moveName, abilityName
local tickBallPoof

-- The opposing trainer that owns one foe combatant. Tag and multi
-- battles pair each enemy battler with its own trainer, in participant
-- order; a lone trainer owns every foe.
---@param self BattleTimeline
---@param combatant integer? foe combatant under lookup
---@param record table<string, unknown>? event-time record carrying the participant
---@return table<string, unknown>? owning trainer, nil outside trainer battles
local function trainerOf(self, combatant, record)
  local view = self._latest
  local trainers = type(view) == "table" and view.foeTrainers or nil
  if type(trainers) ~= "table" or #trainers == 0 then
    return nil
  end
  if #trainers == 1 then
    return trainers[1]
  end
  local participant = type(record) == "table" and record.participant or nil
  if participant == nil and combatant ~= nil then
    local shown = self._battlers[combatant]
    participant = type(shown) == "table" and shown.participant or nil
  end
  assert(type(participant) == "number", "paired trainer narration resolves its battler's participant")
  assert(type(view) == "table", "paired trainer narration resolves its battle view")
  local index = 0
  for _, entry in ipairs(assert(view.participants, "battle views carry the participant roster")) do
    if entry.side == 2 and type(entry.controller) == "string" and entry.controller:match("^trainer:") then
      index = index + 1
      if entry.participant == participant then
        return assert(trainers[index], "each foe trainer participant has its trainer record")
      end
    end
  end
  error("a paired trainer battle resolves each foe battler to its trainer", 0)
end

---@param self BattleTimeline
---@param trainer table<string, unknown> trainer identity under narration
---@return string staged class label
local function trainerClassText(self, trainer)
  local classKey = trainer.classKey
  assert(type(classKey) == "string", "trainer narration resolves a semantic class")
  return messageText(self, "battle/trainer-class/" .. classKey, {})
end

local function moveUseText(self, user, move)
  local combatant = assert(user, "move-use narration names its user")
  local address = self._addressing[combatant]
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local name = combatName(self, combatant)
  return messageText(self, "battle/move-use/" .. move .. "/" .. side, { name })
end

-- The encounter line: msg_0197_00965 ends in \r, then WaitButtonABTime 30.
-- Wild doubles print msg_0197_00967 instead (same trailing \r, same hold).
-- The \r-less special lines (first-rival 01167, legendary 01246) have no
-- staged selector yet: the product launches those battles without battle
-- specials, so they read as the plain wild line here. When specials land,
-- select the matching record and drop the auto-scroll hold for records
-- without a trailing prompt break.
---@param self BattleTimeline
---@param wild boolean true for a wild encounter
---@param foeName string lead foe name
---@param secondFoeName string? second foe name behind the doubles line, nil for singles
function enqueueEncounterMessage(self, wild, foeName, secondFoeName)
  if wild then
    if secondFoeName ~= nil then
      enqueueMessage(
        self,
        messageText(self, "battle/narration/wild-appeared-doubles", { foeName, secondFoeName }),
        false,
        BattleTimeline.AUTO_SCROLL_TICKS + 30,
        true
      )
    else
      enqueueMessage(
        self,
        messageText(self, "battle/narration/wild-appeared", { foeName }),
        false,
        BattleTimeline.AUTO_SCROLL_TICKS + 30,
        true
      )
    end
  else
    local trainers = assert(self._latest.foeTrainers, "trainer encounters name their opponents")
    local trainer = assert(trainers[1], "trainer encounters name their opponent")
    local trainerName = assert(trainer.name, "trainer encounters carry the opponent name")
    local text
    if #trainers == 2 then
      -- GetEncounterMessage: tag and multi battles print msg_0197_00992.
      local partner = trainers[2]
      text = messageText(self, "battle/narration/trainer-pair-challenged", {
        trainerClassText(self, trainer),
        trainerName,
        trainerClassText(self, partner),
        (assert(partner.name, "paired trainer encounters carry the partner name")),
      })
    else
      text = messageText(self, "battle/narration/trainer-challenged", { trainerClassText(self, trainer), trainerName })
    end
    enqueueMessage(self, text, false, BattleTimeline.AUTO_SCROLL_TICKS + 30, true)
  end
end

-- Queues the headless opening flow in native order: encounter narration,
-- foe cry, the player ball and send-out, then the own cry. The screen
-- entry already queued this sequence through its explicit opening, so
-- this helper runs only for direct timeline drivers behind the same
-- packet identity.
---@param self BattleTimeline
---@param view table<string, unknown> detached opening dynamic view
local function queueOpening(self, view)
  local wild = BattlePresentationFlow.isWild(view)
  local foe = BattlePresentationFlow.firstFoe(view)
  assert(type(foe) == "table", "the opening needs its lead foe")
  local foeRecord = foe --[[@as table<string, unknown>]]
  local lead = BattlePresentationFlow.activeLead(view)
  assert(lead ~= nil, "the opening needs its active lead")
  local foeName = foeRecord.name
  assert(type(foeName) == "string", "opening foe view carries its display name")
  foeName = foeName --[[@as string]]
  local foeSpecies = nil
  local foeForm = nil
  if type(foeRecord.species) == "string" then
    foeSpecies = foeRecord.species --[[@as string]]
  end
  if type(foeRecord.form) == "number" then
    foeForm = foeRecord.form --[[@as integer]]
  end
  local own = lead --[[@as table<string, unknown>]]
  local ownName = own.name
  assert(type(ownName) == "string", "opening player lead carries its display name")
  local ownSpecies = nil
  local ownForm = nil
  if type(own.species) == "string" then
    ownSpecies = own.species --[[@as string]]
  end
  if type(own.form) == "number" then
    ownForm = own.form --[[@as integer]]
  end
  self._foeHpMark = foeHealthAt(self, nil)
  local safari = self:_viewBalls(view) ~= nil
  local trainerSlides, trainerTracks = openingTrainerSlides(self, view, wild)
  local terrainSlides, terrainTracks = openingTerrainSlides()
  self._openingPresentation = {
    playerTrainerVisible = (not wild) or safari,
    foeTrainerVisible = not wild,
    terrainVisible = true,
    playerGaugeVisible = false,
    enemyGaugeVisible = false,
    trainerSlides = trainerSlides,
    terrainSlides = terrainSlides,
  }
  self._trainerSlideTracks = trainerTracks
  self._terrainSlideTracks = terrainTracks
  -- The trainer slides and throw animation run on the parallel opening
  -- track while the script counts WaitTime 96 through them (subscript_0000
  -- never waits on them); the unsettled-throw guard in ball-throw covers
  -- any late settle, so the queue never holds here.
  if type(foeSpecies) == "string" then
    enqueue(self, { kind = "sound", cue = cryCue(foeSpecies, foeForm, true), duration = 0 })
  end
  enqueueEncounterMessage(self, wild, foeName)
  if safari then
    -- _215: the player's counter bar slides in behind the encounter
    -- line, then the seven-tick button wait hands off. No Go! line,
    -- ball, or lead cry ever rides the headless safari opening.
    enqueue(self, {
      kind = "hud-slide",
      combatant = own.combatant --[[@as integer]],
      direction = "in",
    })
    enqueue(self, { kind = "wait", duration = 7, skippable = true })
  else
    -- subscript_0000_StartEncounter prints Go! and starts the send-out on
    -- the next command: the line carries no hold of its own.
    enqueueMessage(self, messageText(self, "battle/narration/player-sent-out", { ownName }), false, 0)
    enqueueBallThrow(self, own.combatant --[[@as integer]], "player", own)
    if type(ownSpecies) == "string" then
      enqueue(self, { kind = "sound", cue = cryCue(ownSpecies, ownForm, false), duration = 0 })
    end
  end
  self._flowIntroDone = true
end

-- Queues only the terminal victory music cue. Outcome narration belongs
-- to the screen's committed-receipt lifecycle, never a second timeline page.
---@param self BattleTimeline
---@param packet table<string, unknown> detached delivery packet carrying its committed result
local function queueResult(self, packet)
  local result = packet.result --[[@as table<string, unknown>]]
  local word = type(result.word) == "string" and result.word or ""
  local view = self._latest
  if type(packet.after) == "table" then
    view = packet.after
  end
  local wild = true
  if type(view) == "table" then
    wild = BattlePresentationFlow.isWild(view --[[@as table<string, unknown>]])
  end
  local victory = BattlePresentationFlow.resultMusicSymbol(word, wild)
  if type(victory) == "string" and victory ~= "" and not (wild and self._wildVictoryMusicStarted) then
    enqueue(self, { kind = "sound", cue = musicCue(victory), duration = 0 })
  end
end

-- The detached whole counter a view carries, when it carries one:
-- safari views always do, ordinary views never invent one.
---@param view table<string, unknown>? detached view under reading
---@return integer? presented counter carried by the view
function BattleTimeline:_viewBalls(view)
  if type(view) ~= "table" then
    return nil
  end
  local balls = (view --[[@as table<string, unknown>]]).safariBalls
  if balls == nil then
    return nil
  end
  assert(type(balls) == "number" and balls % 1 == 0 and balls >= 0, "safari presentation carries a whole ball counter")
  return balls --[[@as integer]]
end

-- The detached whole contest counter a view carries, when it carries
-- one: contest views always do, other views never invent one.
---@param view table<string, unknown>? detached view under reading
---@return integer? presented counter carried by the view
function BattleTimeline:_viewSportBalls(view)
  if type(view) ~= "table" then
    return nil
  end
  local balls = (view --[[@as table<string, unknown>]]).sportBalls
  if balls == nil then
    return nil
  end
  assert(
    type(balls) == "number" and balls % 1 == 0 and balls >= 0,
    "contest presentation carries a whole sport-ball counter"
  )
  return balls --[[@as integer]]
end

---@param id integer combatant identity under display
---@return table<string, unknown>? displayed facts, nil when never shown
function BattleTimeline:_shown(id)
  return self._battlers[id]
end

---@param self BattleTimeline
---@param combatant integer combatant identity under lookup
---@return string visible name required by source-tagged narration
function combatName(self, combatant)
  local known = self._names[combatant]
  assert(type(known) == "string", "source-tagged battle narration names combatant " .. tostring(combatant))
  assert(known ~= "", "source-tagged battle narration names combatant " .. tostring(combatant))
  return known
end

---@param self BattleTimeline
---@param combatant integer striking combatant under lookup
---@param move string move identity under lookup
---@return string catalog display name for the move identity
function moveName(self, combatant, move)
  local known = self._ownMoves[tostring(combatant) .. "\0" .. move]
  if type(known) == "string" then
    return known
  end
  assert(type(self._moveName) == "function", "source move tags resolve through the move catalog")
  local name = self._moveName(move)
  assert(type(name) == "string", "move catalog provides its display name")
  assert(name ~= "", "move catalog provides its display name")
  return name
end

---@param self BattleTimeline
---@param ability string ability identity under lookup
---@return string catalog display name for the ability identity
function abilityName(self, ability)
  assert(type(self._abilityName) == "function", "ability tags resolve through the mon catalog")
  local name = self._abilityName(ability)
  assert(type(name) == "string" and name ~= "", "mon catalog provides the ability display name")
  return name
end

---@param self BattleTimeline
---@param item string item identity under display lookup
---@return string catalog display name for the item identity
local function itemName(self, item)
  assert(type(self._itemName) == "function", "source item tags resolve through the item catalog")
  local name = self._itemName(item)
  assert(type(name) == "string", "item catalog provides its display name")
  assert(name ~= "", "item catalog provides its display name")
  return name
end

---@param view unknown battle view under condition lookup
---@param combatant integer identity under condition lookup
---@return string? persistent condition shown on this combatant
local function viewCondition(view, combatant)
  if type(view) ~= "table" then
    return nil
  end
  local record = view --[[@as table<string, unknown>]]
  for _, groupName in ipairs({ "own", "foes" }) do
    local group = record[groupName]
    if type(group) == "table" then
      for _, member in ipairs(group) do
        if type(member) == "table" then
          local mon = member --[[@as table<string, unknown>]]
          if mon.combatant == combatant and type(mon.condition) == "string" then
            return mon.condition --[[@as string]]
          end
        end
      end
    end
  end
  return nil
end

---@param self BattleTimeline
---@param move string move identity under ownership lookup
---@return integer? combatant identity owning the move, nil when no view named it
local function moveOwner(self, move)
  for key, _ in pairs(self._ownMoves) do
    local sep = key:find("\0", 1, true)
    if sep ~= nil and key:sub(sep + 1) == move then
      local owner = tonumber(key:sub(1, sep - 1))
      if type(owner) == "number" and owner % 1 == 0 then
        return owner --[[@as integer]]
      end
    end
  end
  return nil
end

-- The drain length is resolved when the cue starts, from the bar value
-- earlier cues of the same batch left behind.
---@param self BattleTimeline
---@param target integer damaged combatant under translation
---@param to integer checkpoint health under translation
---@param noBlink boolean? suppress health-box flicker for source reloads
---@param alongside table<string, unknown>? narration cue whose printer runs concurrently with the drain
local function enqueueHealth(self, target, to, noBlink, alongside)
  local cue = {
    kind = "hp",
    combatant = target,
    to = to,
    from = nil,
    duration = nil,
    flicker = noBlink ~= true,
    flickerToggles = 0,
    requiresImage = self:_imageKeyFor(target),
  }
  if alongside == nil then
    enqueue(self, cue)
    return
  end
  -- The drain rides the narration cue it runs concurrently with.
  assert(alongside.kind == "message" and alongside.health == nil, "a narration cue carries one concurrent drain")
  alongside.health = cue
  alongside.requiresImage = cue.requiresImage
end

-- Forward declaration: explicit playback readers below fall back to the
-- cause identity owned further down beside the intent translators.
local causeMoveKey

---@param event table<string, unknown> sanitized kernel event carrying its explicit playback facts
---@return integer? combatant identity of the first named actor, nil for legacy emissions
local function explicitActor(event)
  local actors = event.actors --[[@as table<integer, unknown>?]]
  if type(actors) ~= "table" then
    return nil
  end
  local first = actors[1] --[[@as table<string, unknown>?]]
  if type(first) ~= "table" then
    return nil
  end
  local id = (first --[[@as table<string, unknown>]]).combatant
  if type(id) == "number" and id % 1 == 0 and id >= 1 then
    return id --[[@as integer]]
  end
  return nil
end

---@param event table<string, unknown> sanitized kernel event carrying its explicit playback facts
---@return integer? combatant identity of the first named target, nil for legacy emissions
local function explicitTarget(event)
  local targets = event.targets --[[@as table<integer, unknown>?]]
  if type(targets) ~= "table" then
    return nil
  end
  local first = targets[1] --[[@as table<string, unknown>?]]
  if type(first) ~= "table" then
    return nil
  end
  local id = (first --[[@as table<string, unknown>]]).combatant
  if type(id) == "number" and id % 1 == 0 and id >= 1 then
    return id --[[@as integer]]
  end
  return nil
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under narration
---@return integer? combatant identity named by the payload or explicit playback facts
function BattleTimeline:_eventCombatant(event)
  local payload = event.payload --[[@as table<string, unknown>?]]
  if type(payload) == "table" and type(payload.combatant) == "number" then
    return payload.combatant --[[@as integer]]
  end
  local target = explicitTarget(event)
  if target ~= nil then
    return target
  end
  local actor = explicitActor(event)
  if actor ~= nil then
    return actor
  end
  if type(payload) == "table" and type(payload.target) == "number" then
    return payload.target --[[@as integer]]
  end
  return nil
end

---@param self BattleTimeline
---@param combatant integer battler under addressing lookup
---@return "own"|"wild"|"foe" presentation side variant for the battler
function BattleTimeline:_sideOf(combatant)
  local address = self._addressing[combatant]
  return address == "wild" and "wild" or address == "foe" and "foe" or "own"
end

---@param event table<string, unknown> sanitized kernel event carrying its explicit playback facts
---@return string executed move identity: explicit facts first, cause identity next
local function explicitMove(event)
  local move = event.move --[[@as table<string, unknown>?]]
  if type(move) == "table" and type(move.executed) == "string" then
    return move.executed --[[@as string]]
  end
  return causeMoveKey(event)
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
---@param narrated table<string, boolean>? attack keys already narrated in this delivery
local function translateStruck(self, event, packet, narrated)
  local payload = event.payload --[[@as table<string, unknown>]]
  -- Explicit playback facts name the true attacker and recipient;
  -- only legacy emissions without them fall back to display order.
  local target = explicitTarget(event)
  if target == nil and type(payload.target) == "number" then
    target = payload.target --[[@as integer]]
  end
  assert(type(target) == "number", "strikes name their recipient")
  self._lastStruck = target
  local attacker = explicitActor(event)
  if attacker == nil then
    for _, id in ipairs(self._order) do
      if id ~= target then
        local shown = self:_shown(id)
        if shown ~= nil and shown.visible ~= false then
          attacker = id
          break
        end
      end
    end
  end
  local moveKey = explicitMove(event)
  local wording = moveUseText(self, attacker, moveKey)
  -- One attack narrates once across its hits: the first strike
  -- voices the attack while later hits keep their impact, sound,
  -- and checkpoint motion in native order. The announcement runs
  -- before the visuals, and every admitted hit drains its own
  -- ledgered request behind that announcement.
  local narrationKey = BattlePresentationFlow.attackKey(attacker, moveKey)
  local already = narrated ~= nil and narrated[narrationKey] == true
  if not already then
    enqueueMessage(self, wording, false, 0)
    if narrated ~= nil then
      narrated[narrationKey] = true
    end
  end
  enqueueNativeEffect(self, event, packet)
  -- subscript_0002_UpdateHp: every landed hit plays one impact voice
  -- chosen by effectiveness and panned toward the struck side
  -- (OpponentData_PlayMoveSE), whether or not the move has a program.
  local effectiveness = payload.effectiveness
  local impact = BattleAudio.SINK_SOUNDS.impact
  if effectiveness == "super" then
    impact = BattleAudio.SINK_SOUNDS.impactSuper
  elseif effectiveness == "weak" then
    impact = BattleAudio.SINK_SOUNDS.impactWeak
  end
  local struckFoe = self._addressing[target] ~= "own"
  enqueue(self, {
    kind = "sound",
    cue = effectCue(impact, {
      pan = struckFoe and BattleAudio.SIDE_PAN.foe or BattleAudio.SIDE_PAN.player,
      foe = struckFoe,
    }),
    duration = 0,
  })
  local after = event.after --[[@as table<string, unknown>]]
  local hp = after.hp --[[@as table<string, unknown>?]]
  if type(hp) == "table" and type(hp[target]) == "number" then
    enqueueHealth(self, target, hp[target] --[[@as integer]], payload.noBlink == true)
  end
  -- subscript_0016_CriticalHit, then subscript_0021_MoveFollowupMessage:
  -- WaitButtonABTime 15 holds the previous page before the
  -- effectiveness line, and A/B skips that beat.
  if payload.critical == true then
    enqueueMessage(self, messageText(self, "battle/narration/critical-hit", {}), false, 30, true)
  end
  local sequenceHitIndex = payload.sequenceHitIndex
  local sequenceHitTotal = payload.sequenceHitTotal
  local finalHit = type(sequenceHitTotal) ~= "number" or sequenceHitIndex == sequenceHitTotal
  if finalHit and (effectiveness == "super" or effectiveness == "weak") then
    enqueue(self, { kind = "wait", duration = 15, skippable = true })
    local key = effectiveness == "super" and "battle/narration/super-effective" or "battle/narration/not-very-effective"
    local line = messageText(self, key, {})
    enqueueMessage(self, line, false, 30, true)
  end
end

---@param id integer combatant identity under image lookup
---@return string|boolean exact battler image key, or false when the battler carries no image demand
function BattleTimeline:_imageKeyFor(id)
  -- The cue gates on the displayed combatant's exact canonical
  -- portrait selector. A battler without one carries no image demand:
  -- nothing plausible stands in for its picture.
  local function selectorOf(record)
    if type(record) == "table" and type(record.portraitSelector) == "string" and record.portraitSelector ~= "" then
      return "mon:" .. record.portraitSelector
    end
    return nil
  end
  if self._latest ~= nil then
    for _, group in ipairs({ self._latest.own, self._latest.foes }) do
      if type(group) == "table" then
        for _, record in ipairs(group) do
          if type(record) == "table" and record.combatant == id then
            local key = selectorOf(record)
            if key ~= nil then
              return key
            end
          end
        end
      end
    end
  end
  local shown = self:_shown(id)
  local key = selectorOf(shown)
  if key ~= nil then
    return key
  end
  return false
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translateFaint(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = payload.combatant --[[@as integer]]
  -- The faint cry belongs to the animation; the retail flow announces
  -- the knockout after the battler's faint animation completes.
  local shown = self:_shown(target)
  local species = shown ~= nil and shown.species or nil
  local form = shown ~= nil and shown.form or nil
  if type(species) == "string" and species ~= "" then
    local foe = shown ~= nil and shown.side == 2
    enqueue(self, {
      kind = "sound",
      cue = cryCue(species, type(form) == "number" and form or nil, foe, 5, true),
      duration = 0,
    })
  end
  local foe = shown ~= nil and shown.side == 2
  enqueue(self, {
    kind = "sound",
    cue = effectCue(BattleAudio.SINK_SOUNDS.faint, {
      pan = foe and BattleAudio.SIDE_PAN.foe or BattleAudio.SIDE_PAN.player,
      foe = foe,
    }),
    duration = 0,
  })
  enqueue(self, {
    kind = "faint",
    combatant = target,
    duration = BattleTimeline.VANISH_TICKS,
    requiresImage = self:_imageKeyFor(target),
  })
  local address = self._addressing[target]
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local message = enqueueMessage(
    self,
    messageText(self, "battle/narration/fainted/" .. side, { combatName(self, target) }),
    false,
    BattleTimeline.AUTO_SCROLL_TICKS + 30,
    true
  )
  message.slideCombatant = target
end

---@param view table<string, unknown>? detached view carrying progression facts
---@param combatant integer combatant identity under lookup
---@return integer experience, integer? level
local function progressionOf(view, combatant)
  if type(view) == "table" and type(view.own) == "table" then
    for _, record in ipairs(view.own) do
      if type(record) == "table" and record.combatant == combatant then
        local exp = record.experience
        local level = record.level
        if type(exp) == "number" then
          local total = exp --[[@as integer]]
          local tier = (type(level) == "number" and level or nil) --[[@as integer?]]
          return total, tier
        end
      end
    end
  end
  return 0, nil
end

---@param self BattleTimeline
---@param levelUp table<string, unknown> boundary snapshot from the reward event
local function enqueueLevelUpStats(self, levelUp)
  local before = assert(levelUp.statsBefore, "level-up windows carry prior stats") --[[@as table<string, unknown>]]
  local after = assert(levelUp.statsAfter, "level-up windows carry recalculated stats") --[[@as table<string, unknown>]]
  local deltaRows, totalRows = {}, {}
  for _, stat in ipairs(LEVEL_UP_STATS) do
    local beforeValue = stat.field == "maxHp" and (before.maxHp or before.hp) or before[stat.field]
    local afterValue = stat.field == "maxHp" and (after.maxHp or after.hp) or after[stat.field]
    assert(type(beforeValue) == "number" and type(afterValue) == "number", "level-up snapshots carry all six stats")
    local beforeStat = beforeValue --[[@as number]]
    local afterStat = afterValue --[[@as number]]
    local delta = afterStat - beforeStat
    assert(delta >= 0, "level-up stat gains are non-negative")
    local sourceLabel = messageText(self, "battle/stat/" .. stat.key, {})
    local label = messageText(self, "battle/level-up/stat-name", { sourceLabel })
    deltaRows[#deltaRows + 1] = {
      label = label,
      value = messageText(self, "battle/level-up/stat-delta", { tostring(delta) }),
    }
    totalRows[#totalRows + 1] = {
      label = label,
      value = messageText(self, "battle/level-up/stat-total", { tostring(afterValue) }),
    }
  end
  local level = assert(levelUp.level, "level-up windows name their new level") --[[@as integer]]
  enqueue(self, { kind = "stats-window", level = level, page = "delta", rows = deltaRows, acknowledged = false })
  enqueue(self, { kind = "stats-window", level = level, page = "total", rows = totalRows, acknowledged = false })
end

-- battle_command.c STATE_GET_EXP_START: a wild battle plays its win track
-- for the first living recipient once both enemy battlers' health sums to
-- zero, before the level check, so level-capped recipients count too.
---@param hp table<integer, integer> event-time health of every active combatant
---@param packet table<string, unknown> event delivery under inspection
---@param target integer recipient whose reward is being shown
---@return boolean true if the reward declares a surviving player's wild victory
local function wildVictoryAtExperience(hp, packet, target)
  local view = packet.after
  if
    type(view) ~= "table" or not BattlePresentationFlow.isWild(view --[[@as table<string, unknown>]])
  then
    return false
  end
  for _, foe in
    ipairs(assert(view.foes, "wild views list their foes") --[[@as table<string, unknown>[] ]])
  do
    local health = hp[
      foe.combatant --[[@as integer]]
    ]
    if type(health) == "number" and health > 0 then
      return false
    end
  end
  local health = hp[target]
  if health == nil then
    for _, mon in
      ipairs(assert(view.own, "wild views list the player's party") --[[@as table<string, unknown>[] ]])
    do
      if mon.combatant == target then
        health = mon.hp --[[@as integer?]]
      end
    end
  end
  return type(health) == "number" and health > 0
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying the before and after views
local function translateExp(self, event, packet)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = payload.combatant --[[@as integer]]
  local gained = payload.gained --[[@as integer]]
  local _, beforeLevel = progressionOf(packet.before, target)
  local afterExp, afterLevel = progressionOf(packet.after, target)
  assert(type(gained) == "number" and gained >= 0, "experience events carry a non-negative award")
  -- Event-time health, never the packet's final view: a reward earned
  -- earlier in the turn sees the foes that still stood at that moment.
  local observation = eventObservation(event)
  local hp = type(observation) == "table" and observation.hp or nil
  assert(type(hp) == "table", "experience events carry their event-time health checkpoint")
  -- STATE_GET_EXP_START (win track, gained line) opens only the first
  -- segment; later segments resume at STATE_GET_EXP_GAUGE after the
  -- previous level's learn-move checks.
  local continued = payload.continued == true
  if not continued and not self._wildVictoryMusicStarted and wildVictoryAtExperience(hp, packet, target) then
    local music = BattlePresentationFlow.resultMusicSymbol("win", true)
    if music ~= nil then
      self._wildVictoryMusicStarted = true
      enqueue(self, { kind = "sound", cue = musicCue(music), duration = 0 })
    end
  end
  if gained == 0 then
    return
  end
  -- Task_GetExp drives the gauge, its full flash and the level-up
  -- animation only for the active recipient (selectedMonIndex), and
  -- OpponentData_ExpBarUpdate animates only BATTLER_TYPE_SOLO_PLAYER: a
  -- doubles box carries no gauge.
  local active = hp[target] ~= nil
  local fielded = 0
  for _, mon in
    ipairs(assert(packet.after.own, "reward views list the player's party") --[[@as table<string, unknown>[] ]])
  do
    if
      hp[
        mon.combatant --[[@as integer]]
      ] ~= nil
    then
      fielded = fielded + 1
    end
  end
  local gauge = active and fielded == 1
  local boosted = payload.boosted == true
  local experienceKey = boosted and "battle/narration/experience/boosted" or "battle/narration/experience"
  if not continued then
    enqueueMessage(
      self,
      messageText(self, experienceKey, { combatName(self, target), tostring(gained) }),
      false,
      BattleTimeline.AUTO_SCROLL_TICKS + 7,
      true
    )
  end
  local levelUps = payload.levelUps --[[@as table[]?]]
  local levelUpByLevel = {}
  for _, levelUp in ipairs(levelUps or {}) do
    levelUpByLevel[levelUp.level] = levelUp
  end
  local segments = payload.expSegments --[[@as table[]?]]
  if type(segments) ~= "table" or #segments == 0 then
    local startExp = payload.experienceBefore or select(1, progressionOf(packet.before, target))
    local endExp = payload.experienceAfter or afterExp
    segments = {
      {
        level = beforeLevel or afterLevel or 1,
        startExp = startExp,
        targetExp = endExp,
        fromPixels = 0,
        toPixels = BattleTimeline.EXP_BAR_PIXELS,
      },
    }
  end
  for index, segment in ipairs(segments) do
    local level = assert(segment.level, "experience segments name their current level") --[[@as integer]]
    local startExp = assert(segment.startExp, "experience segments name their stored start") --[[@as integer]]
    local targetExp = assert(segment.targetExp, "experience segments name their exact end") --[[@as integer]]
    local fromPixels = assert(segment.fromPixels, "experience segments name their start pixel") --[[@as integer]]
    local toPixels = assert(segment.toPixels, "experience segments name their end pixel") --[[@as integer]]
    local levelUp = levelUpByLevel[level + 1]
    if gauge then
      enqueue(self, {
        kind = "exp",
        combatant = target,
        targetExp = targetExp,
        targetLevel = levelUp ~= nil and level or afterLevel or level,
        startExp = startExp,
        startLevel = level,
        duration = math.max(1, toPixels - fromPixels),
        soundStopTicks = math.max(8, toPixels - fromPixels),
        soundKey = "battle-exp:" .. tostring(target) .. ":" .. tostring(self._messageSeq) .. ":" .. tostring(index),
      })
    end
    if levelUp ~= nil then
      -- STATE_GET_EXP_CHECK_LEVEL_UP emits the level-up animation and
      -- EmitExpBarFullFlash together for an active recipient, and
      -- STATE_GET_EXP_WAIT_LEVEL_UP_EFFECT waits for both before
      -- EmitRefreshHealthbar prints the new level. That refresh skips the
      -- gauge (~0x20), so the box keeps a full bar until the next segment.
      if active then
        local queue = self._queue
        self._queue = {}
        enqueueNativeEffect(self, event, packet, function(request)
          local anchor = request.anchor
          return type(anchor) == "table" and anchor.stage == "after-exp" and anchor.index == index
        end)
        local effectLane = self._queue
        self._queue = {}
        enqueue(self, { kind = "exp-flash", combatant = target })
        local flashLane = self._queue
        self._queue = queue
        enqueue(self, {
          kind = "parallel",
          lanes = { { cues = effectLane, active = nil }, { cues = flashLane, active = nil } },
        })
      end
      local statsAfter = assert(levelUp.statsAfter, "level-up windows carry recalculated stats") --[[@as table<string, unknown>]]
      local maxHpAfterLevel = statsAfter.maxHp or statsAfter.hp
      assert(type(maxHpAfterLevel) == "number", "level-up snapshots carry their recalculated maximum")
      enqueue(self, {
        kind = "level-refresh",
        combatant = target,
        level = levelUp.level,
        gauge = gauge,
        maxHp = maxHpAfterLevel,
      })
      local nextLevel = levelUp.level --[[@as integer]]
      -- msg_0197_00003 voices SEQ_ME_LVUP and waits on it inside the
      -- printer, then ends in \r: the task waits only for the printer,
      -- including its hundred-update auto-scroll.
      Printer.enqueueStaged(
        self,
        "battle/narration/level-up",
        { combatName(self, target), tostring(nextLevel) },
        BattleTimeline.AUTO_SCROLL_TICKS,
        true
      )
      enqueueLevelUpStats(self, levelUp)
    end
  end
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translateStats(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = payload.combatant --[[@as integer]]
  -- The recalculated ceiling lands on its own cue boundary, never at
  -- packet admission: the whole turn translates up front, so writing
  -- the shown record here would raise max HP before the move that
  -- earned the level-up even plays.
  if type(payload.maxHpAfter) == "number" then
    enqueue(self, {
      kind = "level-refresh",
      combatant = target,
      maxHp = payload.maxHpAfter,
    })
  end
end

---@param event table<string, unknown> event carrying its event-time checkpoint
---@return table<string, unknown>? event-time checkpoint exposed by the event
function eventObservation(event)
  local observation = event.observation
  if type(observation) == "table" then
    return observation --[[@as table<string, unknown>]]
  end
  -- Public presentation events expose the same checkpoint as `after`.
  local after = event.after
  return type(after) == "table" and after --[[@as table<string, unknown>?]] or nil
end

---@param self BattleTimeline
---@param target integer combatant identity under checkpoint lookup
---@param event table<string, unknown> sanitized kernel event carrying its event-time checkpoint
---@param alongside table<string, unknown>? narration cue whose printer runs concurrently with the drain
local function enqueueCheckpointHealth(self, target, event, alongside)
  local observation = eventObservation(event)
  local hp = type(observation) == "table" and observation.hp or nil
  if type(hp) == "table" and type(hp[target]) == "number" then
    local payload = event.payload --[[@as table<string, unknown>?]] or {}
    enqueueHealth(self, target, hp[target] --[[@as integer]], payload.noBlink == true, alongside)
  end
end

-- Event-time major condition behind one status timeline update: the
-- emission checkpoint already observes the mutation, so the badge
-- follows the same facts the final view reconciles. Volatile-only
-- changes (confusion, infatuation) leave the major badge untouched.
---@param event table<string, unknown> sanitized kernel event carrying its event-time checkpoint
---@param target integer combatant identity under condition lookup
---@return string? major condition after the event, nil when healthy or unreadable
local function statusAfterCondition(event, target)
  local observation = eventObservation(event)
  local combatants = type(observation) == "table" and observation.combatants or nil
  if type(combatants) ~= "table" then
    return nil
  end
  local checkpoint = combatants[target]
  if type(checkpoint) ~= "table" then
    return nil
  end
  local condition = checkpoint.condition
  if type(condition) == "string" then
    return condition --[[@as string]]
  end
  return nil
end

-- Retail SetHealthbarStatus timing: the badge flips right after its
-- narration line, never with the packet's final reconciliation. The
-- cue carries the event-time condition so curing to healthy clears
-- the badge on the same beat it narrates.
---@param self BattleTimeline
---@param target integer combatant identity owning the badge
---@param condition string? major condition after the event, nil when healthy
local function enqueueStatus(self, target, condition)
  enqueue(self, {
    kind = "status",
    combatant = target,
    condition = condition,
  })
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param holdTicks integer? explicit move-announcement hold
---@param ackSkipsHold boolean? whether acknowledgement skips the explicit hold
local function translateMoveUsed(self, event, holdTicks, ackSkipsHold)
  local payload = event.payload --[[@as table<string, unknown>]]
  if payload.phase == "release" and explicitMove(event) == "BIDE" then
    assert(type(event.sourceText) == "string", "Bide release requires its selected source message")
    enqueueMessage(self, event.sourceText --[[@as string]], false, 30, true)
    return
  end
  local moveKey = explicitMove(event)
  local user = explicitActor(event)
  if user == nil and type(payload.user) == "number" then
    user = payload.user --[[@as integer]]
  end
  if user == nil then
    user = moveOwner(self, moveKey)
  end
  local narration = moveUseText(self, user, moveKey)
  enqueueMessage(self, narration, false, holdTicks, ackSkipsHold)
end

---@param event table<string, unknown> sanitized kernel event
---@return string
function causeMoveKey(event)
  local cause = event.cause --[[@as table<string, unknown>]]
  assert(type(cause.key) == "string" and cause.key ~= "", "move narration has a semantic cause key")
  return cause.key
end

-- Task_RecallPokemon and Task_PokemonSendOut voice the ball sound panned
-- at the switching battler's side.
---@param self BattleTimeline
---@param combatant integer recalled or arriving combatant
local function enqueueBallSound(self, combatant)
  local own = self._addressing[combatant] == "own"
  enqueue(self, {
    kind = "sound",
    cue = effectCue(BattleAudio.SINK_SOUNDS.ballOpen, {
      pan = own and BattleAudio.SIDE_PAN.player or BattleAudio.SIDE_PAN.foe,
    }),
    duration = 0,
  })
end

-- Task_FollowMonSlideIn and Task_FollowMonSendOut voice the switch sound
-- panned at the switching battler's side as the move-anim-41 slide
-- starts (the anim script's positioned IREKAE cue, decoded from
-- NARC_a_0_6_1 member 41).
---@param self BattleTimeline
---@param combatant integer arriving follower combatant
local function enqueueFollowerSlideSound(self, combatant)
  local own = self._addressing[combatant] == "own"
  enqueue(self, {
    kind = "sound",
    cue = effectCue(BattleAudio.SINK_SOUNDS.followerSlide, {
      pan = own and BattleAudio.SIDE_PAN.player or BattleAudio.SIDE_PAN.foe,
    }),
    duration = 0,
  })
end

-- The semantic ball a battler left or enters: the newest view's record, then
-- the displayed one.
---@param self BattleTimeline
---@param combatant integer battler under lookup
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return string? ballKey
local function ballKeyOf(self, combatant, appearance)
  if type(appearance) == "table" and type(appearance.ballKey) == "string" then
    return appearance.ballKey --[[@as string]]
  end
  local view = self._latest
  for _, group in ipairs({ view and view.own, view and view.foes }) do
    if type(group) == "table" then
      for _, record in ipairs(group) do
        if type(record) == "table" and record.combatant == combatant and type(record.ballKey) == "string" then
          return record.ballKey --[[@as string]]
        end
      end
    end
  end
  local shown = self._battlers[combatant]
  return shown ~= nil and type(shown.ballKey) == "string" and shown.ballKey or nil --[[@as string?]]
end

-- Whether the arriving battler is the follower walking behind the player:
-- retail runs those send-outs with no ball at all
-- (Task_ThrowPokeballWithFollowMon walks the trainer off ball-free, then
-- Task_FollowMonSlideIn/SendOut slides the mon in with move anim 41 and its
-- cry, skipping the seal, the ball sound, and the palette fade). The view
-- carries the field follower's party slot; own records carry theirs.
---@param self BattleTimeline
---@param combatant integer battler under lookup
---@return boolean true while the follower slides in without a ball
function isFollowSendOut(self, combatant)
  if self._addressing[combatant] ~= "own" then
    return false
  end
  local view = self._latest
  if type(view) ~= "table" or type(view.followMonSlot) ~= "number" then
    return false
  end
  local own = view.own
  if type(own) ~= "table" then
    return false
  end
  for _, record in ipairs(own) do
    if type(record) == "table" and record.combatant == combatant then
      return record.slot == view.followMonSlot
    end
  end
  return false
end

-- BATTLER_TYPE_* of a battler: solo in single battles, otherwise the first or
-- second side slot by native slot order.
---@param self BattleTimeline
---@param combatant integer battler under lookup
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return integer battlerType
function battlerTypeOf(self, combatant, appearance)
  local own = self._addressing[combatant] == "own"
  local slots = { [true] = {}, [false] = {} }
  for _, id in ipairs(self._order) do
    local shown = self._battlers[id]
    if shown ~= nil and type(shown.position) == "number" then
      local list = slots[shown.side == 1]
      list[#list + 1] = shown.position --[[@as integer]]
    end
  end
  if #slots[true] < 2 and #slots[false] < 2 then
    return own and 0 or 1
  end
  local shown = self._battlers[combatant]
  local position = nil
  if shown ~= nil and type(shown.position) == "number" then
    position = shown.position --[[@as integer]]
  elseif type(appearance) == "table" and type(appearance.position) == "number" then
    position = appearance.position --[[@as integer]]
  else
    -- Arrivals not shown yet claim their slot from the newest view, so
    -- a doubles replacement arcs to its own slot instead of the first.
    local view = self._latest
    if type(view) == "table" then
      for _, group in ipairs({ view.own, view.foes }) do
        if type(group) == "table" then
          for _, record in ipairs(group) do
            if type(record) == "table" and record.combatant == combatant and type(record.position) == "number" then
              position = record.position --[[@as integer]]
            end
          end
        end
      end
    end
  end
  local sameSide = slots[own]
  table.sort(sameSide)
  local second = position ~= nil and sameSide[1] ~= nil and position ~= sameSide[1]
  if own then
    return second and 4 or 2
  end
  return second and 5 or 3
end

-- ShowPartyGauge/HidePartyGauge: the trainer's ball gauge slides in with its
-- start sound, or fades out, before the command completes. The gauge sprites
-- are not staged, so only the retail pacing and sound are reproduced.
---@param self BattleTimeline
---@param own boolean whether the switching battler is on the player side
---@param ticks integer retail frames until the gauge task completes
---@param show boolean true for ShowPartyGauge
local function enqueuePartyGauge(self, own, ticks, show)
  if show then
    enqueue(self, {
      kind = "sound",
      cue = effectCue(BattleAudio.SINK_SOUNDS.partyGaugeShow, {
        pan = own and BattleAudio.SIDE_PAN.player or BattleAudio.SIDE_PAN.foe,
      }),
      duration = 0,
    })
  end
  enqueue(self, { kind = "wait", duration = ticks })
end

-- The ball-colored poof of a recall or send-out: the staged sBallColors
-- fade target of the mon's ball, nil when the mon or the source is unknown.
---@param self BattleTimeline
---@param combatant integer battler leaving or entering its ball
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return integer? color RGB555 fade target
local function ballFadeColorOf(self, combatant, appearance)
  if self._ballFadeColor == nil then
    return nil
  end
  local ballKey = ballKeyOf(self, combatant, appearance)
  if type(ballKey) ~= "string" then
    return nil
  end
  return self._ballFadeColor(ballKey)
end

---@param self BattleTimeline
---@param combatant integer combatant under motion lookup
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return { totalTicks: integer, cryDelay: integer }? staged motion hold and cry delay, nil without staged motion data
local function motionFactsFor(self, combatant, appearance)
  if self._motionFacts == nil then
    return nil
  end
  local species = nil
  if type(appearance) == "table" and type(appearance.species) == "string" then
    species = appearance.species
  else
    species = speciesOf(self, combatant)
  end
  if type(species) ~= "string" or species == "" then
    return nil
  end
  local foe = self._addressing[combatant] ~= "own"
  local facts = self._motionFacts(species, foe)
  if type(facts) ~= "table" then
    return nil
  end
  local totalTicks = facts.totalTicks
  local cryDelay = facts.cryDelay
  if type(totalTicks) ~= "number" or type(cryDelay) ~= "number" then
    return nil
  end
  return { totalTicks = totalTicks, cryDelay = cryDelay }
end

---@param combatant integer combatant to reveal
---@param holdHud boolean? keep the health box hidden for a later slide-in
---@param sendOutCry table<string, unknown>? tracked send-out cry voiced when the poof finishes growing
---@param fadeBallKey string? explicit ball key behind the poof fade, defaulting to the battler's own ball
---@param slideDelay integer? hidden source ticks before a follower slide starts, nil while it slides at once
---@param appearance table<string, unknown>? frozen event-time arrival record
---@return integer reveal duration in source ticks behind the settle math
local function enqueueReveal(self, combatant, holdHud, sendOutCry, fadeBallKey, slideDelay, appearance)
  -- The follower slides in with no ball-color poof: Task_FollowMonSlideIn
  -- and Task_FollowMonSendOut place it full-size at once on the source
  -- offscreen edge, slide it home with move anim 41, then play its
  -- animation and cry.
  local follower = isFollowSendOut(self, combatant)
  local fadeColor = nil
  if not follower then
    if type(fadeBallKey) == "string" then
      -- A break-out poofs with its capture ball, not the origin ball.
      if self._ballFadeColor ~= nil then
        fadeColor = self._ballFadeColor(fadeBallKey)
      end
    else
      fadeColor = ballFadeColorOf(self, combatant, appearance)
    end
  end
  local duration = fadeColor ~= nil and BattleTimeline.BALL_SCALE_TICKS + BattleTimeline.BALL_FADE_TICKS
    or BattleTimeline.VANISH_TICKS
  local slideOffset = nil
  local leadTicks = 0
  if follower then
    -- BattleAnimFunc_MoveBattlerOffscreen parks the battler offscreen by
    -- side (player -80, foe 336) and toHome slides it onto its mon spot.
    local battlerType = battlerTypeOf(self, combatant)
    local homeX = assert(BattleTimeline.FOLLOW_SLIDE_HOME_X[battlerType], "follower slides land on a staged side type")
    local fromX = battlerType % 2 == 0 and -80 or 336
    slideOffset = fromX - homeX
    if type(slideDelay) == "number" then
      assert(slideDelay % 1 == 0 and slideDelay >= 0, "follower slide holds run whole source ticks")
      leadTicks = slideDelay
    end
    duration = leadTicks + BattleTimeline.FOLLOW_SLIDE_TICKS
  end
  -- PlayMonAnimAndCry starts the cell and scripted motion tasks where the
  -- poof finishes growing (or the follower slide lands) and voices the
  -- cry after the species cry delay; the reveal covers the whole task
  -- instead of the poof alone. Raw cry delays of zero voice after eight
  -- source ticks. Scene Off plays no animation but keeps the delayed cry.
  local motion = motionFactsFor(self, combatant, appearance)
  local totalTicks = motion ~= nil and motion.totalTicks or 0
  local cryDelay = motion ~= nil and motion.cryDelay or 0
  if cryDelay == 0 then
    cryDelay = 8
  end
  local animationAt = slideOffset ~= nil and duration or BattleTimeline.BALL_SCALE_TICKS + 1
  -- The reveal covers the whole task instead of the poof alone. The
  -- delayed cry voices through the side-channel countdown even past a
  -- short reveal, like the scheduled source cry.
  if self._battleScene ~= false and totalTicks > 0 then
    duration = math.max(duration, animationAt + totalTicks)
  end
  local imageKey = type(appearance) == "table"
      and type(appearance.portraitSelector) == "string"
      and "mon:" .. appearance.portraitSelector
    or self:_imageKeyFor(combatant)
  enqueue(self, {
    kind = "reveal",
    combatant = combatant,
    holdHud = holdHud,
    fadeColor = fadeColor,
    slideOffset = slideOffset,
    slideLeadTicks = leadTicks,
    duration = duration,
    requiresImage = imageKey,
    sendOutCry = sendOutCry,
    appearance = appearance ~= nil and copyValue(appearance) or nil,
    cryDelay = cryDelay,
    animationAt = animationAt,
  })
  return duration
end

---@param self BattleTimeline
---@param event table<string, unknown>? event whose checkpoint carries health, nil for the latest view
---@return integer? hp, integer? maxHp of the lead foe
function foeHealthAt(self, event)
  local view = self._latest
  local foes = type(view) == "table" and view.foes or nil
  local foe = type(foes) == "table" and foes[1] or nil
  if type(foe) ~= "table" or type(foe.combatant) ~= "number" then
    return nil, nil
  end
  local hp = foe.hp
  local observation = event ~= nil and eventObservation(event) or nil
  local checkpoint = type(observation) == "table" and observation.hp or nil
  if type(checkpoint) == "table" and type(checkpoint[foe.combatant]) == "number" then
    hp = checkpoint[foe.combatant]
  end
  return hp, --[[@as integer?]]
    foe.maxHp --[[@as integer?]]
end

---@param self BattleTimeline
---@return boolean true when the player fields more than one battler
local function playerDoubles(self)
  local view = self._latest
  local own = type(view) == "table" and view.own or nil
  local active = 0
  if type(own) == "table" then
    for _, record in ipairs(own) do
      if type(record) == "table" and record.active ~= false and record.position ~= nil then
        active = active + 1
      end
    end
  end
  return active > 1
end

-- BattleControllerOpponent_GetReturnMessage: a single player recall scales
-- its line by the foe health lost since the last switch-in.
---@param self BattleTimeline
---@param departed integer withdrawing combatant
---@param event table<string, unknown> switch event carrying its checkpoint
---@return string
function recallText(self, departed, event)
  local name = combatName(self, departed)
  if self._addressing[departed] ~= "own" then
    local trainer = assert(trainerOf(self, departed), "opponent recall carries its trainer identity")
    local trainerName = assert(trainer.name, "trainer recall carries the opponent name")
    return messageText(
      self,
      "battle/narration/trainer-withdrew",
      { trainerClassText(self, trainer), trainerName, name }
    )
  end
  local mark = self._foeHpMark
  local hp = foeHealthAt(self, event)
  local key = "battle/narration/player-withdrew/come-back"
  if playerDoubles(self) or type(mark) ~= "number" or mark <= 0 or type(hp) ~= "number" then
    return messageText(self, key, { name })
  end
  local value = math.floor(100 * (mark - hp) / mark)
  if value <= 0 then
    key = "battle/narration/player-withdrew/switch-out"
  elseif value < 25 then
    key = "battle/narration/player-withdrew/come-back"
  elseif value < 50 then
    key = "battle/narration/player-withdrew/good"
  elseif value < 75 then
    key = "battle/narration/player-withdrew/ok"
  else
    key = "battle/narration/player-withdrew/enough"
  end
  return messageText(self, key, { name })
end

-- BattleControllerOpponent_GetSendOutMessage for the player side, then the
-- arrival with its cry (subscript_0009_SwitchMon).
---@param self BattleTimeline
---@param incoming integer arriving combatant
---@param event table<string, unknown>? arrival event carrying its checkpoint
---@param switching boolean? true for subscript SwitchMon/ReplaceFainted sequencing: party gauge, settle wait, health box slide-in
---@param appearance table<string, unknown>? frozen event-time arrival record
function enqueueSendOut(self, incoming, event, switching, appearance)
  local ownSide = self._addressing[incoming] == "own"
  if switching == true then
    enqueuePartyGauge(self, ownSide, BattleTimeline.PARTY_GAUGE_SHOW_TICKS, true)
  end
  if ownSide then
    local name = combatName(self, incoming)
    local key = "battle/narration/player-sent-out"
    local hp, maxHp = foeHealthAt(self, event)
    if not playerDoubles(self) and type(hp) == "number" and type(maxHp) == "number" and maxHp > 0 then
      local value = hp == 0 and 1000 or math.floor(1000 * hp / maxHp)
      if value < 100 then
        key = "battle/narration/player-sent-out/foe-weak"
      elseif value < 325 then
        key = "battle/narration/player-sent-out/foe-hurt"
      elseif value < 550 then
        key = "battle/narration/player-sent-out/go-for-it"
      elseif value < 775 then
        key = "battle/narration/player-sent-out/in-charge"
      end
    end
    enqueueMessage(self, messageText(self, key, { name }), false, 0)
  else
    local trainer = trainerOf(self, incoming, appearance)
    if trainer ~= nil then
      local trainerName = assert(trainer.name, "trainer send-outs carry the opponent name")
      local monName = combatName(self, incoming)
      enqueueMessage(
        self,
        messageText(
          self,
          "battle/narration/trainer-sent-out",
          { trainerClassText(self, trainer), trainerName, monName }
        ),
        false,
        0
      )
    end
  end
  if switching == true then
    enqueuePartyGauge(self, ownSide, BattleTimeline.PARTY_GAUGE_HIDE_TICKS, false)
  end
  local throwTicks, ownsBallOpen = enqueueBallThrow(self, incoming, ownSide and "player" or "foe", appearance)
  -- The follower slides in with no ball at all: Task_FollowMonSendOut
  -- runs no seal, no ball sound, and no palette fade behind its cry,
  -- voicing the switch sound as its slide starts instead. A queued ball
  -- cue owns its own open sound and seal (see tickBallThrowCue); the
  -- trainer-exit foe path keeps them on the script beat.
  local follower = isFollowSendOut(self, incoming)
  if follower then
    enqueueFollowerSlideSound(self, incoming)
  elseif ownsBallOpen ~= true then
    enqueueBallSound(self, incoming)
    local sendOutBall = ballKeyOf(self, incoming, appearance)
    if sendOutBall ~= nil then
      enqueue(self, {
        kind = "ball-particles",
        effect = "seal",
        ballKey = sendOutBall,
        battlerType = battlerTypeOf(self, incoming, appearance),
        duration = 0,
      })
    end
  end
  -- The cry voices from the reveal once the poof finishes growing (the
  -- source plays the mon animation and cry at affine completion) and
  -- overlaps the settle, the box slide, and the hazards check:
  -- Task_PokemonSendOut retires once the mon animation starts playing,
  -- and subscript_0009 counts only its WaitTime 72, so no script wait
  -- gates on the cry.
  local sendOutCry = nil
  local species, form = nil, nil
  if type(appearance) == "table" and type(appearance.species) == "string" then
    species = appearance.species
    form = type(appearance.form) == "number" and appearance.form or nil
  else
    species, form = speciesOf(self, incoming)
  end
  if species ~= nil then
    sendOutCry = cryCue(species, form, not ownSide)
    sendOutCry.trackVoice = true
  end
  local revealTicks = enqueueReveal(self, incoming, switching, sendOutCry, nil, nil, appearance)
  if switching == true then
    -- subscript_0009 counts WaitTime 72 through the send-out visuals at
    -- once (Task_PokemonSendOut runs while the script holds); the
    -- trainerless ball arc runs without a trainer mid-battle, so the
    -- hold keeps the scripted settle minus the visuals the serial
    -- player already ran above. A long send-out motion outlasts the
    -- settle the source task waits out, so the hold clamps at zero.
    local settleTicks = BattleTimeline.SWITCH_SETTLE_TICKS - throwTicks - revealTicks
    if settleTicks < 0 then
      settleTicks = 0
    end
    enqueue(self, { kind = "wait", duration = settleTicks })
    enqueue(self, { kind = "hud-slide", combatant = incoming, direction = "in" })
  end
end

-- subscript_0000_StartEncounter opening send-out batch: one message for the
-- batch (singular/plural by count, since the script prints once per side),
-- per-mon throw and send-out visuals, a single scripted WaitTime settle,
-- then per-mon health-box slides. Retail emits one Throw/SlideIn per
-- battler concurrently and counts WaitTime once; the serial player runs the
-- visuals back-to-back, so the hold keeps the scripted settle minus their
-- total, clamped at zero when the visuals outlast it (doubles arcs that
-- cannot fit inside WaitTime 96, or a long send-out motion the source
-- task waits out before retiring). The box lands late in those cases.
---@param self BattleTimeline
---@param combatants integer[] arriving combatant identities in send-out order
---@param settleTicks integer scripted WaitTime between the slide-ins and the box slides
---@param role "player"|"foe" source side selected for the batch
---@param wild boolean true while the batch runs on the wild path (plain Go! even in doubles)
---@param view table<string, unknown> frozen opening view owning each arrival picture
local function enqueueOpeningSendOutBatch(self, combatants, settleTicks, role, wild, view)
  local ownSide = role == "player"
  assert(#combatants >= 1, "opening send-out batches name their battlers")
  assert(#combatants <= 2, "HGSS fields at most two battlers per side")
  if ownSide then
    -- PrintMessage msg_0197_00979 on the wild path (always singular, even
    -- for wild doubles); PrintFirstSendOutMessage resolves to 979 for
    -- singles and 978 for doubles on trainer paths. The foe-health
    -- variants belong to mid-battle PrintSendOutMessage in subscript_0009,
    -- never the intro.
    if not wild and #combatants > 1 then
      enqueueMessage(
        self,
        messageText(
          self,
          "battle/narration/player-sent-out-doubles",
          { combatName(self, combatants[1]), combatName(self, combatants[2]) }
        ),
        false,
        0
      )
    else
      enqueueMessage(
        self,
        messageText(self, "battle/narration/player-sent-out", { combatName(self, combatants[1]) }),
        false,
        0
      )
    end
  else
    local function arrivalRecord(combatant)
      for _, record in ipairs(view.foes or {}) do
        if type(record) == "table" and record.combatant == combatant then
          return record
        end
      end
      return nil
    end
    local trainer = trainerOf(self, combatants[1], arrivalRecord(combatants[1]))
    local trainers = self._latest.foeTrainers
    if trainer ~= nil and #combatants > 1 and #trainers == 2 then
      -- GetFirstSendOutMessage: tag and multi battles print
      -- msg_0197_00991, each battler beside its own trainer.
      local partner = assert(
        trainerOf(self, combatants[2], arrivalRecord(combatants[2])),
        "paired send-outs name the partner trainer"
      )
      enqueueMessage(
        self,
        messageText(self, "battle/narration/trainer-pair-sent-out", {
          trainerClassText(self, trainer),
          (assert(trainer.name, "trainer send-outs carry the opponent name")),
          combatName(self, combatants[1]),
          trainerClassText(self, partner),
          (assert(partner.name, "paired send-outs carry the partner name")),
          combatName(self, combatants[2]),
        }),
        false,
        0
      )
    elseif trainer ~= nil then
      local trainerName = assert(trainer.name, "trainer send-outs carry the opponent name")
      if #combatants > 1 then
        enqueueMessage(
          self,
          messageText(self, "battle/narration/trainer-sent-out-doubles", {
            trainerClassText(self, trainer),
            trainerName,
            combatName(self, combatants[1]),
            combatName(self, combatants[2]),
          }),
          false,
          0
        )
      else
        enqueueMessage(
          self,
          messageText(
            self,
            "battle/narration/trainer-sent-out",
            { trainerClassText(self, trainer), trainerName, combatName(self, combatants[1]) }
          ),
          false,
          0
        )
      end
    end
  end
  local visualTicks = 0
  for _, incoming in ipairs(combatants) do
    local arrival = nil
    for _, group in ipairs({ view.own, view.foes }) do
      if type(group) == "table" then
        for _, record in ipairs(group) do
          if type(record) == "table" and record.combatant == incoming then
            arrival = record
          end
        end
      end
    end
    local incomingTicks, ownsBallOpen = enqueueBallThrow(self, incoming, ownSide and "player" or "foe", arrival)
    visualTicks = visualTicks + incomingTicks
    -- The follower slides in with no ball at all: Task_FollowMonSlideIn
    -- runs no seal and no ball sound behind its cry, voicing the switch
    -- sound as its slide starts instead. A queued ball cue owns its own
    -- open sound and seal; the trainer-exit foe path keeps them here.
    local follower = isFollowSendOut(self, incoming)
    if follower then
      enqueueFollowerSlideSound(self, incoming)
    elseif ownsBallOpen ~= true then
      enqueueBallSound(self, incoming)
      local sendOutBall = ballKeyOf(self, incoming, arrival)
      if sendOutBall ~= nil then
        enqueue(self, {
          kind = "ball-particles",
          effect = "seal",
          ballKey = sendOutBall,
          battlerType = battlerTypeOf(self, incoming, arrival),
          duration = 0,
        })
      end
    end
    local species, form = speciesOf(self, incoming)
    local sendOutCry = nil
    if species ~= nil then
      -- The cry voices from the reveal once the poof finishes growing
      -- (source plays the mon animation and cry at affine completion)
      -- and overlaps the settle, the box slide, and whatever follows:
      -- Task_PokemonSlideIn retires once the mon animation starts
      -- playing, and subscript_0000 counts only its WaitTime, so no
      -- script wait gates on the cry.
      sendOutCry = cryCue(species, form, not ownSide)
      sendOutCry.trackVoice = true
    end
    -- Task_FollowMonSlideIn holds a doubles second-slot follower twelve
    -- ticks before placing it; every other send-out slides at once.
    local slideDelay = nil
    if follower and battlerTypeOf(self, incoming, arrival) == 4 then
      slideDelay = BattleTimeline.FOLLOW_SLIDE_LEAD_TICKS
    end
    visualTicks = visualTicks + enqueueReveal(self, incoming, true, sendOutCry, nil, slideDelay, arrival)
  end
  local waitTicks = settleTicks - visualTicks
  if waitTicks < 0 then
    -- Task_PokemonSendOut retires only after both picture tasks, so a
    -- long send-out motion outlasts the scripted settle and the box
    -- lands late; the serial hold keeps the scripted settle minus the
    -- visuals it already ran, clamped at zero like the doubles arc cost.
    waitTicks = 0
  end
  enqueue(self, { kind = "wait", duration = waitTicks })
  for _, incoming in ipairs(combatants) do
    enqueue(self, { kind = "hud-slide", combatant = incoming, direction = "in" })
  end
end

---@param self BattleTimeline
---@param combatant integer battler under lookup
---@return string? species, integer? form from the newest view naming it
function speciesOf(self, combatant)
  local view = self._latest
  if type(view) == "table" then
    for _, group in ipairs({ view.own, view.foes }) do
      if type(group) == "table" then
        for _, record in ipairs(group) do
          if type(record) == "table" and record.combatant == combatant and type(record.species) == "string" then
            local form = type(record.form) == "number" and record.form or nil
            return record.species, --[[@as string]]
              form --[[@as integer?]]
          end
        end
      end
    end
  end
  return nil, nil
end

-- Health facts drive the bar without inventing narration absent a native
-- message record; source scripts emit their own message events where needed.
local function translateHealed(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = payload.target
  if type(target) ~= "number" then
    return
  end
  enqueueCheckpointHealth(self, target, event)
  local presentation = event.presentation --[[@as table<string, unknown>?]]
  local operation = type(presentation) == "table" and presentation.operation or nil
  if type(operation) == "table" and operation.kind == "hp-restored" and operation.profile == "rest" then
    -- subscript_0055_Rest updates health then prints msg_0197_00184.
    local address = self._addressing[target]
    local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
    enqueueMessage(
      self,
      messageText(self, "battle/narration/regained-health/" .. side, { combatName(self, target) }),
      false,
      30,
      true
    )
    return
  end
  local cause = event.cause --[[@as table<string, unknown>?]]
  local itemKey = payload.key
  if itemKey == nil and type(cause) == "table" and cause.kind == "residual" then
    itemKey = cause.key
  end
  -- Eating a healing berry prints subscript_0198_HeldItemHeal
  -- (msg_0197_00899); persistent gradual holdings print
  -- subscript_0213_HeldItemGradualRestoreHP (msg_0197_00908). Enigma
  -- names itself in the payload behind its after-hit heal.
  local healKeys = {
    ORAN_BERRY = true,
    SITRUS_BERRY = true,
    BERRY_JUICE = true,
    FIGY_BERRY = true,
    WIKI_BERRY = true,
    MAGO_BERRY = true,
    AGUAV_BERRY = true,
    IAPAPA_BERRY = true,
    ENIGMA_BERRY = true,
  }
  local gradualKeys = { LEFTOVERS = true, BLACK_SLUDGE = true }
  local route = nil
  if type(itemKey) == "string" and healKeys[itemKey] == true then
    route = "healed"
  elseif type(itemKey) == "string" and gradualKeys[itemKey] == true then
    route = "gradual-heal"
  end
  if route ~= nil then
    self:_heldItemActivation(
      { payload = { target = target, key = itemKey }, cause = cause },
      "battle/narration/held-item/" .. route,
      false
    )
  end
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateFlee(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  if payload.escaped == true then
    -- The terminal result owns the successful-escape narration; the
    -- event itself yields its moment with the parting voice in order.
    enqueue(self, {
      kind = "sound",
      cue = effectCue(BattleAudio.SINK_SOUNDS.escape),
      duration = 0,
    })
  else
    -- subscript_0008_RunAwayFail: msg 42 (ending in \r), WaitButtonABTime 30.
    enqueueMessage(
      self,
      messageText(self, "battle/narration/cannot-escape", {}),
      false,
      BattleTimeline.AUTO_SCROLL_TICKS + 30,
      true
    )
  end
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateStage(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local before = payload.before
  local after = payload.after
  local statKey = payload.stat
  assert(type(statKey) == "string" and statKey ~= "", "stage changes name a battle stat")
  local stat = messageText(self, "battle/stat/" .. tostring(statKey), {})
  local target = type(payload.target) == "number" and payload.target or explicitTarget(event)
  local address = target ~= nil and self._addressing[target] or "own"
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local cause = event.cause --[[@as table<string, unknown>?]]
  local name = combatName(self, assert(target, "stage narration names its target"))
  if type(before) == "number" and type(after) == "number" and after ~= before then
    local shown = type(payload.target) == "number" and self:_shown(payload.target --[[@as integer]]) or nil
    if type(cause) == "table" and cause.kind == "item" and cause.key == "STARF_BERRY" then
      -- subscript_0210_HeldItemSharplyRaiseStat prints the sharp item
      -- line (msg_0197_00759) naming the eaten berry, unlike the
      -- generic stage line the +1 pinch berries take.
      enqueueMessage(
        self,
        messageText(
          self,
          "battle/narration/trainer-stat-raised/sharp/" .. side,
          { itemName(self, "STARF_BERRY"), name, stat }
        ),
        false,
        30,
        true
      )
      return
    end
    if type(cause) == "table" and cause.kind == "item" and type(cause.item) == "string" then
      if shown ~= nil and shown.side == 1 then
        -- The player's bag task prints msg_0197_01203 and counts 30
        -- frames once printing ends.
        enqueueMessage(self, messageText(self, "battle/narration/bag-stat-up", { name, stat }), false, 30)
      else
        local strength = math.abs(after - before) >= 2 and "sharp" or "normal"
        enqueueMessage(
          self,
          messageText(
            self,
            "battle/narration/trainer-stat-raised/" .. strength .. "/" .. side,
            { itemName(self, cause.item), name, stat }
          ),
          false
        )
      end
      return
    end
    if type(cause) == "table" and cause.kind == "ability" and cause.key == "INTIMIDATE" then
      local source = cause.combatant --[[@as integer]]
      enqueueMessage(
        self,
        messageText(self, "battle/ability/intimidate", {
          combatName(self, source),
          abilityName(self, "INTIMIDATE"),
          name,
          stat,
        }),
        false,
        30,
        true
      )
      return
    elseif type(cause) == "table" and cause.kind == "ability" and cause.key == "DOWNLOAD" then
      enqueueMessage(
        self,
        messageText(self, "battle/ability/download", {
          name,
          abilityName(self, "DOWNLOAD"),
          stat,
        }),
        false,
        30,
        true
      )
      return
    end
    local action = after > before and (math.abs(after - before) >= 2 and "up/sharp" or "up/normal")
      or (math.abs(after - before) >= 2 and "down/harsh" or "down/normal")
    local key = "battle/narration/stage/" .. action .. "/" .. side
    -- subscript_0012_UpdateStatStage holds each stat line for 30 frames.
    enqueueMessage(self, messageText(self, key, { name, stat }), false, 30, true)
  elseif before == 6 then
    enqueueMessage(self, messageText(self, "battle/narration/stage/max-up/" .. side, { name, stat }), false, 30, true)
  elseif before == -6 then
    enqueueMessage(self, messageText(self, "battle/narration/stage/max-down/" .. side, { name, stat }), false, 30, true)
  end
end

---@param self BattleTimeline
---@param event table<string, unknown>
---@param packet table<string, unknown> event delivery carrying before view under narration
local function translateItem(self, event, packet)
  local payload = event.payload --[[@as table<string, unknown>]]
  if type(payload.refused) == "string" then
    -- Bag-task invalid use prints hold like every other bag line: the
    -- task counts 30 frames once printing ends.
    if payload.refused == "no_effect" or payload.refused == "invalid_target" then
      enqueueMessage(self, messageText(self, "battle/narration/item-no-effect", {}), false, 30)
    else
      enqueueMessage(self, messageText(self, "battle/narration/item-could-not-be-used", {}), false, 30)
    end
    return
  end
  local itemKey = payload.item
  assert(type(itemKey) == "string", "item narration carries its item identity")
  itemKey = itemKey --[[@as string]]
  local itemText = itemName(self, itemKey)
  local actor = explicitActor(event)
  local shown = actor ~= nil and self:_shown(actor) or nil
  local playerUse = not (type(shown) == "table" and shown.side == 2)
  -- The bag subscripts and the battle party menu voice SEQ_SE_DP_KAIFUKU
  -- at the user's pan before the use line.
  enqueue(self, {
    kind = "sound",
    cue = effectCue(BattleAudio.SINK_SOUNDS.recovery, {
      pan = playerUse and BattleAudio.SIDE_PAN.player or BattleAudio.SIDE_PAN.foe,
      foe = not playerUse,
    }),
    duration = 0,
  })
  if playerUse then
    -- The player's bag task narrates msg_0197_01206 and counts 30 frames
    -- once printing ends (battle_controller_opponent.c bag menu task).
    enqueueMessage(self, messageText(self, "battle/narration/bag-used-item", { itemText }), false, 30)
  else
    local trainer = assert(trainerOf(self, actor), "trainer item use carries its trainer identity")
    local trainerName = assert(trainer.name, "trainer item use carries the trainer name")
    -- The foe trainer scripts print their use line with
    -- WaitButtonABTime 30 (subscript_0267 and siblings).
    enqueueMessage(
      self,
      messageText(
        self,
        "battle/narration/trainer-used-item",
        { trainerClassText(self, trainer), trainerName, itemText }
      ),
      false,
      30,
      true
    )
  end
  local target = type(payload.target) == "table" and payload.target.combatant or nil
  if type(target) ~= "number" then
    local cause = event.cause --[[@as table<string, unknown>?]]
    target = type(cause) == "table" and cause.combatant or nil
  end
  if type(target) == "number" and target % 1 == 0 then
    ---@cast target integer
    local who = combatName(self, target)
    local beforeCondition = viewCondition(packet.before, target)
    local checkpoint = eventObservation(event)
    local checkpointCombatants = type(checkpoint) == "table" and checkpoint.combatants or nil
    local checkpointTarget = type(checkpointCombatants) == "table" and checkpointCombatants[target] or nil
    local afterCondition = type(checkpointTarget) == "table" and checkpointTarget.condition or nil
    if type(beforeCondition) == "string" and afterCondition ~= beforeCondition then
      local cureKeys = {
        sleep = "bag-woke-up",
        poison = "bag-cured-poison",
        toxic = "bag-cured-poison",
        burn = "bag-healed-burn",
        freeze = "bag-thawed",
        paralysis = "bag-cured-paralysis",
        confusion = "bag-snapped-out",
      }
      local cureKey = cureKeys[beforeCondition]
      if playerUse and cureKey ~= nil then
        enqueueMessage(self, messageText(self, "battle/narration/" .. cureKey, { who }), false, 30)
      end
    end
    if type(payload.restored) == "number" and payload.restored > 0 then
      enqueueCheckpointHealth(self, target, event)
      if playerUse then
        enqueueMessage(
          self,
          messageText(self, "battle/narration/bag-restored-hp", { who, tostring(payload.restored) }),
          false,
          30
        )
      end
    end
  end
  if type(payload.restoredPp) == "number" and payload.restoredPp > 0 then
    -- Battle party-menu result for PP servings (msg_0006_00087): the bag
    -- task counts 30 frames once printing ends.
    enqueueMessage(self, messageText(self, "battle/narration/pp-restored", {}), false, 30)
  end
  if type(payload.item) == "string" and type(self._battleItemUse) == "function" then
    local effects = self._battleItemUse(payload.item)
    if type(effects) == "table" then
      if effects.guardSpec == true then
        if playerUse then
          enqueueMessage(self, messageText(self, "battle/narration/bag-guard-spec", {}), false, 30)
        end
      end
      local stages = effects.stages
      if
        type(stages) == "table"
        and type(stages.critical) == "number"
        and stages.critical > 0
        and type(target) == "number"
        and target % 1 == 0
      then
        enqueueMessage(
          self,
          messageText(self, "battle/narration/bag-getting-pumped", {
            combatName(self, target --[[@as integer]]),
          }),
          false,
          30
        )
      end
    end
  end
end

-- Narrates a source move-learning record with its ordered source tags.
---@param messageKey string semantic key for the retail message record
---@param targetField string payload field naming the combatant
---@param moveField string payload field naming the move
---@return fun(self: BattleTimeline, event: table<string, unknown>)
local function moveOutcome(messageKey, targetField, moveField)
  local function translate(self, event)
    local payload = event.payload --[[@as table<string, unknown>]]
    local target = payload[targetField]
    assert(type(target) == "number", "move outcome names its battler")
    target = target --[[@as integer]]
    local move = payload[moveField]
    assert(type(move) == "string", "move outcome names its move")
    move = move --[[@as string]]
    -- The learned and declined lines end in \r (msg_0197_00004 and
    -- msg_0197_01188): the task waits only for the printer, including
    -- its hundred-update auto-scroll and the learned line's fanfare.
    Printer.enqueueStaged(
      self,
      messageKey,
      { combatName(self, target), moveName(self, target, move) },
      BattleTimeline.AUTO_SCROLL_TICKS,
      true
    )
  end
  return translate
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
local function translateTransformed(self, event, packet)
  -- The selected program runs before its transformed line, and the
  -- visual task owns the picture change at its authored moment: the
  -- cue player never swaps the displayed appearance synchronously
  -- here. The frozen request carries the donor appearance for the
  -- player and later calls.
  enqueueNativeEffect(self, event, packet)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = payload.target
  assert(type(target) == "number", "transform target is named")
  target = target --[[@as integer]]
  local who = combatName(self, target)
  local copied = payload.copiedFrom
  if type(copied) == "number" then
    local donor = assert(self:_shown(copied --[[@as integer]]), "transform donor is visible")
    local speciesKey = assert(donor.species, "transform donor view carries its species")
    local speciesName = type(self._speciesName) == "function" and self._speciesName(speciesKey) or nil
    assert(type(speciesName) == "string" and speciesName ~= "", "transform source tags resolve the species name")
    -- subscript_0092_Transform prints the line with WaitButtonABTime 30.
    enqueueMessage(self, messageText(self, "battle/narration/transformed", { who, speciesName }), false, 30, true)
  end
end

-- Task_RecallPokemon: the ball sound, the mode-5 in-place ball opening
-- with its generic burst, and the battler's fade and shrink back into it.
---@param self BattleTimeline
---@param departed integer recalled battler
local function enqueueRecall(self, departed)
  enqueueBallSound(self, departed)
  -- Task_RecallPokemon mode-5 opens the ball in place with the shared
  -- generic burst while the mon fades and shrinks: the ball actor is
  -- staged here, the particle effect starts with it, the withdraw
  -- runs the fade/shrink, and the idle join plus the actor retirement
  -- gate the HUD/send-out continuation on both. Follower recalls run
  -- Task_RecallFollowMon with no ball at all, so they stage neither
  -- the burst nor the actor even when the departed carries a ball.
  local followerRecall = isFollowSendOut(self, departed)
  local recallBall = ballKeyOf(self, departed)
  local recallStaged = false
  if followerRecall ~= true and type(recallBall) == "string" then
    local recallType = battlerTypeOf(self, departed)
    local spot = FOE_BALL_START_BY_BATTLER_TYPE[recallType]
    if spot == nil then
      spot = BattleTimeline.PLAYER_ARC_TARGETS[recallType]
    end
    if spot ~= nil then
      recallStaged = true
      -- Mode-5 opens the ball in place: the staged opening frames
      -- run 0, 2, then 2/1/0 in six-frame holds while the generic
      -- burst starts on the frame-2 edge. The opening rides the cue
      -- so the shared recall occurrence can advance real cells
      -- instead of holding a static closed ball; headless fixtures
      -- without staged art keep the throw-cell fallback.
      local recallOpening = self._ballOpening ~= nil and self._ballOpening(recallBall) or nil
      enqueue(self, {
        kind = "ball-particles",
        effect = "generic-burst",
        ballKey = recallBall,
        battlerType = recallType,
        x = spot.x,
        y = spot.y,
        combatant = departed,
        recall = true,
        opening = recallOpening,
      })
    end
  end
  local fadeColor = ballFadeColorOf(self, departed)
  enqueue(self, {
    kind = "withdraw",
    combatant = departed,
    fadeColor = fadeColor,
    duration = fadeColor ~= nil and BattleTimeline.BALL_FADE_TICKS + BattleTimeline.BALL_SCALE_TICKS
      or BattleTimeline.VANISH_TICKS,
    requiresImage = self:_imageKeyFor(departed),
    keepHud = true,
  })
  if recallStaged then
    -- The mode-5 ball task overlaps the shrink and retires with its
    -- burst: join the generic effect and the ball sequence before
    -- hiding the actor, so a long or delayed burst cannot leak into
    -- the incoming scene.
    enqueue(self, { kind = "particles-idle", minHold = JOIN_GUARD_TICKS, combatant = departed })
    enqueue(self, { kind = "ball-recall-end", combatant = departed })
  end
end

-- Replacements name their departure and arrival combatants; older shapes
-- named a withdrawing battler plus its incoming record.
---@param self BattleTimeline
---@param event table<string, unknown>
local function translateSwitch(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local cause = event.cause --[[@as table<string, unknown>?]]
  local replacesFaint = type(cause) == "table" and cause.kind == "faint"
  local departed = payload.from
  if type(departed) ~= "number" then
    departed = payload.combatant
  end
  if type(departed) == "number" and not replacesFaint then
    enqueueMessage(self, recallText(self, departed --[[@as integer]], event), false, 0)
    enqueueRecall(self, departed --[[@as integer]])
    enqueue(self, { kind = "hud-slide", combatant = departed, direction = "out" })
  end
  local incoming = payload.to
  if type(incoming) ~= "number" then
    incoming = payload.replacement
  end
  if type(incoming) ~= "number" then
    incoming = payload.incoming
  end
  if type(incoming) == "number" then
    local arrival = nil
    local eventTime = type(event.eventTime) == "table" and event.eventTime or nil
    if type(eventTime) == "table" then
      for _, group in ipairs({ eventTime.own, eventTime.foes }) do
        if type(group) == "table" then
          for _, record in ipairs(group) do
            if type(record) == "table" and record.combatant == incoming then
              arrival = record
            end
          end
        end
      end
    end
    enqueueSendOut(self, incoming --[[@as integer]], event, true, arrival)
  end
  -- SwitchAndUpdateMon re-marks the foe health behind recall wording.
  self._foeHpMark = foeHealthAt(self, event)
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateStatusGate(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = nil
  if type(payload.combatant) == "number" then
    target = payload.combatant --[[@as integer]]
  else
    target = explicitTarget(event)
  end
  local address = target ~= nil and self._addressing[target] or "own"
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  assert(type(target) == "number", "status gate narration names its battler")
  local outcome = payload.outcome == "woke" and (payload.uproar == true and "woke-uproar" or "woke")
    or payload.outcome == "thawed" and "thawed"
    or nil
  local condition = payload.key
  local routes = { sleep = "asleep", paralysis = "paralysis", freeze = "freeze", confusion = "confused" }
  local route = outcome or routes[condition]
  local substitutions = { combatName(self, target) }
  if outcome == nil and condition == "infatuation" then
    -- subscript_0107_Infatuated names the lover (TAG_NICKNAME_NICKNAME).
    local lover = payload.lover --[[@as integer]]
    local loverAddress = self._addressing[lover]
    route = "infatuated/" .. side
    side = loverAddress == "wild" and "wild" or loverAddress == "foe" and "foe" or "own"
    substitutions[2] = combatName(self, lover)
  end
  if route == nil then
    error("unrepresentable status gate: " .. tostring(condition), 0)
  end
  local key = "battle/narration/status-gate/" .. tostring(route) .. "/" .. side
  -- The gate lines print with WaitButtonABTime 30 (subscript_0020 and
  -- its freeze, paralysis, and confusion siblings).
  enqueueMessage(self, messageText(self, key, substitutions), false, 30, true)
  -- Waking and thawing clear the major badge on the same beat retail
  -- SetHealthbarStatus does; blocked gates keep the badge, so syncing
  -- to the event-time checkpoint covers both without guessing.
  enqueueStatus(self, target, statusAfterCondition(event, target))
end

-- Forcing and item moves narrate through their target: any following
-- switch event owns the withdrawal/reveal presentation.
-- Pure action bookkeeping with no observable change: the matching strike,
-- switch, item, or flee event already carries the moment.
local function translateSilent(_, event)
  local _ = event
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateIntent(self, event)
  -- Intent packets carry mechanical targeting facts. The native script's
  -- message event owns the retail narration and its placeholder tags.
  translateSilent(self, event)
end

-- Reserve arrivals outside the replacement switch path still reveal their
-- battler; any withdrawal narration belongs to the switch.
---@param self BattleTimeline
---@param event table<string, unknown>
local function translateJoin(self, event)
  local incoming = (event.payload --[[@as table<string, unknown>]]).combatant
  if type(incoming) == "number" then
    enqueueReveal(self, incoming --[[@as integer]])
  end
end

local function translateMissed(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  if payload.reason == "failed" then
    translateMoveUsed(self, event, 30, true)
    enqueueMessage(self, messageText(self, "battle/narration/move-failed", {}), false, 30, true)
    return
  end
  translateMoveUsed(self, event, 30, true)
  -- subscript_0007_Miss names the attacker (msg_0197_00012-00014).
  local attacker = explicitActor(event)
  local address = attacker ~= nil and self._addressing[attacker] or "own"
  local variant = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local key = "battle/narration/missed/" .. variant
  local name = combatName(self, assert(attacker, "miss narration names its attacker"))
  local text = messageText(self, key, { name })
  enqueueMessage(self, text, false, 30, true)
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param narrated table<string, boolean>? attack keys already narrated in this delivery
local function translateMoveFailed(self, event, narrated)
  -- subscript_0007_Miss and the condition subscripts announce the
  -- attack before reporting failure; the failed path starts no move
  -- animation. Skip the announcement only when a use event already
  -- voiced the same attack in this delivery.
  local moveKey = explicitMove(event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local user = explicitActor(event)
  if user == nil and type(payload.user) == "number" then
    user = payload.user --[[@as integer]]
  end
  if user == nil then
    user = moveOwner(self, moveKey)
  end
  local narrationKey = user ~= nil and BattlePresentationFlow.attackKey(user, moveKey) or nil
  if narrated == nil or narrationKey == nil or narrated[narrationKey] ~= true then
    translateMoveUsed(self, event, 30, true)
    if narrated ~= nil and narrationKey ~= nil then
      narrated[narrationKey] = true
    end
  end
  local reason = type(payload.reason) == "string" and payload.reason or "failed"
  if reason == "failed" then
    enqueueMessage(self, messageText(self, "battle/narration/move-failed", {}), false, 30, true)
    return
  end
  -- subscript_0281_NoTarget and subscript_0282_BideNoTarget (msg_0197_01234).
  if reason == "no-target" then
    enqueueMessage(self, messageText(self, "battle/narration/no-target", {}), false, 30, true)
    return
  end
  local target = payload.failedTarget
  if type(target) ~= "number" then
    target = payload.target
  end
  if type(target) ~= "number" then
    target = user
  end
  if type(target) ~= "number" then
    error("move refusal narration names its battler: " .. tostring(reason), 0)
  end
  local battler = target --[[@as integer]]
  local address = self._addressing[battler] or "own"
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local name = combatName(self, battler)
  local function failureMessage(key, substitutions)
    enqueueMessage(self, messageText(self, key .. "/" .. side, substitutions), false, 30, true)
  end
  local function abilityFailure(key)
    local ability = payload.ability
    assert(type(ability) == "string" and ability ~= "", "ability refusals name their ability")
    enqueueMessage(
      self,
      messageText(self, key .. "/" .. side, {
        name,
        abilityName(self, ability --[[@as string]]),
      }),
      false,
      30,
      true
    )
  end
  if reason == "already-asleep" then
    failureMessage("battle/narration/already-asleep", { name })
  elseif reason == "status-ability" then
    abilityFailure("battle/narration/status-stayed-awake")
  elseif reason == "sleep-uproar-self" then
    failureMessage("battle/narration/cant-sleep-uproar", { name })
  elseif reason == "sleep-uproar-other" then
    failureMessage("battle/narration/uproar-kept-awake", { name })
  elseif reason == "safeguard" then
    failureMessage("battle/narration/safeguard-protected", { name })
  elseif reason == "rest-full" then
    failureMessage("battle/narration/rest-hp-full", { name })
  elseif reason == "yawn-ineffective" then
    abilityFailure("battle/narration/yawn-ineffective")
  elseif reason == "immune" then
    failureMessage("battle/narration/immune", { name })
  else
    error("unrepresentable move-failed reason: " .. tostring(reason), 0)
  end
end

local function translateMultiHit(self, event)
  local hits = (event.payload --[[@as table<string, unknown>]]).hits
  -- Interrupted multi-strike sequences report one connected hit;
  -- the summary narrates that single landing like any longer chain.
  assert(type(hits) == "number" and hits > 0 and hits % 1 == 0, "multi-hit summary carries connected hit count")
  enqueueMessage(self, messageText(self, "battle/narration/multi-hit", { tostring(hits) }), false, 30, true)
end

local function translateAvoided(self, event)
  local target = explicitTarget(event)
  local address = target ~= nil and self._addressing[target] or "own"
  local variant = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local name = combatName(self, assert(target, "miss avoidance narration names its battler"))
  enqueueMessage(self, messageText(self, "battle/narration/avoided/" .. variant, { name }), false, 30, true)
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param _packet table<string, unknown> delivery carrying launch identity and event-time views
---@param narrated table<string, boolean>? attack keys already narrated in this delivery
local function translateImmune(self, event, _packet, narrated)
  local _ = _packet
  -- The attack announces before the immunity line, exactly like a miss
  -- or a refused move: skip only when a use event already voiced the
  -- same attack in this delivery.
  local moveKey = explicitMove(event)
  local announcePayload = event.payload --[[@as table<string, unknown>]]
  local user = explicitActor(event)
  if user == nil and type(announcePayload.user) == "number" then
    user = announcePayload.user --[[@as integer]]
  end
  if user == nil then
    user = moveOwner(self, moveKey)
  end
  local narrationKey = user ~= nil and BattlePresentationFlow.attackKey(user, moveKey) or nil
  if narrated == nil or narrationKey == nil or narrated[narrationKey] ~= true then
    translateMoveUsed(self, event, 30, true)
    if narrated ~= nil and narrationKey ~= nil then
      narrated[narrationKey] = true
    end
  end
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = type(payload.target) == "number" and payload.target or explicitTarget(event)
  local address = target ~= nil and self._addressing[target] or "own"
  local variant = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local name = combatName(self, assert(target, "immunity narration names its battler"))
  enqueueMessage(self, messageText(self, "battle/narration/immune/" .. variant, { name }), false, 30, true)
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateStatus(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = type(payload.target) == "number" and payload.target or explicitTarget(event)
  local address = target ~= nil and self._addressing[target] or "own"
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local status = tostring(payload.key)
  local presentation = event.presentation --[[@as table<string, unknown>?]]
  local operation = type(presentation) == "table" and presentation.operation or nil
  assert(type(target) == "number", "status narration names its target")
  local name = combatName(self, target)
  if
    status == "sleep"
    and type(operation) == "table"
    and operation.kind == "status-applied"
    and operation.application == "rest"
  then
    -- subscript_0055_Rest prints "went to sleep!" for a healthy user and
    -- "slept and became healthy!" when Rest also cured a prior condition.
    local restKey = operation.restCured == true and "battle/narration/rest-healed/" or "battle/narration/rest-sleep/"
    enqueueMessage(self, messageText(self, restKey .. side, { name }), false, 30, true)
    enqueueStatus(self, target, statusAfterCondition(event, target))
    return
  end
  local key = "battle/narration/status/" .. status .. "/" .. side
  enqueueMessage(self, messageText(self, key, { name }), false, 30, true)
  -- Retail infliction scripts print the line then SetHealthbarStatus:
  -- the badge flips right after the narration, never with the final
  -- reconciliation. Volatile-only keys never touch the major badge.
  local major = status == "sleep"
    or status == "poison"
    or status == "toxic"
    or status == "burn"
    or status == "freeze"
    or status == "paralysis"
  if major then
    enqueueStatus(self, target, statusAfterCondition(event, target))
  end
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateCured(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local cause = event.cause --[[@as table<string, unknown>?]]
  local target = nil
  if type(payload.target) == "number" then
    target = payload.target --[[@as integer]]
  else
    target = explicitTarget(event)
  end
  local key = tostring(payload.key)
  local address = target ~= nil and self._addressing[target] or "own"
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  if type(cause) == "table" and cause.kind == "uproar" and key == "sleep" then
    -- UMC_STATE_UPROAR wakes with subscript_0019_WakeUp: the uproar line
    -- prints before SetHealthbarStatus NONE clears the badge.
    assert(type(target) == "number", "Uproar wake narration names its battler")
    enqueueMessage(
      self,
      messageText(self, "battle/narration/status-gate/woke-uproar/" .. side, { combatName(self, target) }),
      false,
      30,
      true
    )
    enqueueStatus(self, target, statusAfterCondition(event, target))
    return
  end
  -- Retail cure scripts always SetHealthbarStatus, even when the item
  -- path already narrated: the badge clears on the cure beat while the
  -- message stays with its owner. Sync to the event-time checkpoint so
  -- volatile-only cures keep the major badge untouched.
  if type(target) == "number" then
    enqueueStatus(self, target, statusAfterCondition(event, target))
  end
  if type(cause) == "table" and cause.kind == "item" then
    return
  end
  if type(cause) == "table" and cause.kind == "residual" and type(payload.cured) == "string" then
    -- subscript_0199-0206 HeldItemCure* lines name the eaten berry;
    -- Lum normalizes a major condition but only snaps confusion.
    local statusBerryKeys = {
      CHERI_BERRY = true,
      CHESTO_BERRY = true,
      PECHA_BERRY = true,
      RAWST_BERRY = true,
      ASPEAR_BERRY = true,
      PERSIM_BERRY = true,
      LUM_BERRY = true,
    }
    local berry = payload.key
    if type(berry) == "string" and statusBerryKeys[berry] == true and type(target) == "number" then
      local cured = payload.cured --[[@as string]]
      local heldRoute = cured == "paralysis" and "cured-paralysis"
        or (cured == "poison" or cured == "toxic") and "cured-poison"
        or cured == "burn" and "cured-burn"
        or cured == "freeze" and "thawed"
        or cured == "sleep" and "woke-up"
        or cured == "confusion" and "confusion-cured"
        or nil
      if berry == "LUM_BERRY" and heldRoute ~= nil and cured ~= "confusion" then
        heldRoute = "cure-all"
      end
      if heldRoute ~= nil then
        enqueueMessage(
          self,
          messageText(self, "battle/narration/held-item/" .. heldRoute .. "/" .. side, {
            combatName(self, target),
            itemName(self, berry --[[@as string]]),
          }),
          false,
          30,
          true
        )
        return
      end
    end
  end
  local route = key == "freeze" and "thawed"
    or key == "paralysis" and "paralysis-healed"
    or key == "confusion" and "confusion-cured"
    or nil
  if route ~= nil then
    -- The cure lines print with WaitButtonABTime 30 (subscript_0029
    -- ThawOut and its paralysis, burn, and confusion siblings).
    local messageKey = "battle/narration/cured/" .. route .. "/" .. side
    assert(type(target) == "number", "cured-status narration names its target")
    enqueueMessage(self, messageText(self, messageKey, { combatName(self, target) }), false, 30, true)
  end
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateTick(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = self:_eventCombatant(event)
  if type(target) ~= "number" then
    error("unrepresentable residual tick " .. tostring(payload.key) .. ": it names no combatant to narrate", 0)
  end
  target = target --[[@as integer]]
  local substitutions = { combatName(self, target) }
  local key = nil
  local weatherMoves = { hail = "HAIL", sandstorm = "SANDSTORM" }
  if payload.key == "liquid-ooze" then
    -- subscript_0069_LeechSeed prints the sideless Liquid Ooze line.
    key = "battle/narration/residual/liquid-ooze"
    substitutions = {}
  elseif payload.key == "confusion" then
    -- subscript_0039_HurtSelfInConfusion: the sideless self-hit line
    -- follows the confused gate's own line and animation.
    key = "battle/narration/confusion-hurt"
    substitutions = {}
  elseif payload.key == "BAD_DREAMS" then
    -- subscript_0263_BadDreams msg 1121-1127 names the sleeping victim
    -- and the opposing Bad Dreams holder with both side variants.
    local holder = payload.source
    assert(type(holder) == "number", "Bad Dreams residual names its ability holder")
    local victimSide = self:_sideOf(target)
    local holderSide = self:_sideOf(holder --[[@as integer]])
    key = "battle/ability/bad-dreams/" .. holderSide .. "/" .. victimSide
    substitutions = {
      combatName(self, target),
      combatName(self, holder --[[@as integer]]),
      abilityName(self, "BAD_DREAMS"),
    }
  elseif payload.key == "BLACK_SLUDGE" or payload.key == "STICKY_BARB" then
    -- subscript_0215_HeldItemLoseHPMessage msg 1132-1134 names the
    -- holder and its harmful held item.
    key = "battle/narration/residual/held-item/" .. self:_sideOf(target)
    substitutions = {
      combatName(self, target),
      itemName(self, payload.key --[[@as string]]),
    }
  elseif weatherMoves[payload.key] ~= nil then
    -- subscript_0104_WeatherContinue msg 285: buffer 0 names the weather
    -- move, buffer 1 the buffeted battler.
    key = "battle/narration/residual/weather/" .. self:_sideOf(target)
    substitutions = { moveName(self, target, weatherMoves[payload.key]), combatName(self, target) }
  else
    key = "battle/narration/residual/" .. tostring(payload.key) .. "/" .. self:_sideOf(target)
    if payload.key == "bind" then
      -- subscript_0059_Bind names the binding move (msg_0197_00262).
      local presentation = event.presentation --[[@as table<string, unknown>?]]
      local operation = type(presentation) == "table" and presentation.operation or nil
      local bindingMove = type(operation) == "table" and operation.bindingMove or nil
      assert(type(bindingMove) == "string", "binding residuals carry their binding move")
      substitutions[2] = moveName(self, target, bindingMove --[[@as string]])
    end
  end
  enqueueMessage(self, messageText(self, key, substitutions), false, 30, true)
  enqueueCheckpointHealth(self, target, event)
end

---@param self BattleTimeline
---@param event table<string, unknown>
---@param messageKey string semantic held-item message key
---@param includeMove boolean? whether the source tag also names a move
function BattleTimeline:_heldItemActivation(event, messageKey, includeMove)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = self:_eventCombatant(event)
  assert(type(target) == "number", "held-item narration names its holder")
  local itemKey = payload.key
  assert(type(itemKey) == "string" and itemKey ~= "", "held-item narration names its item")
  local name = combatName(self, target --[[@as integer]])
  local itemText = itemName(self, itemKey --[[@as string]])
  local substitutions = { name, itemText }
  if includeMove == true then
    local move = payload.move
    assert(type(move) == "string" and move ~= "", "held-item narration names its restored move")
    substitutions = {
      name,
      moveName(self, target --[[@as integer]], move --[[@as string]]),
      itemText,
    }
  end
  enqueueMessage(
    self,
    messageText(self, messageKey .. "/" .. self:_sideOf(target --[[@as integer]]), substitutions),
    false,
    30,
    true
  )
end

function BattleTimeline:_heldItemPumped(event)
  self:_heldItemActivation(event, "battle/narration/held-item/pumped", false)
end

function BattleTimeline:_heldItemRestored(event)
  self:_heldItemActivation(event, "battle/narration/held-item/status-restored", false)
end

function BattleTimeline:_heldItemAccuracy(event)
  self:_heldItemActivation(event, "battle/narration/held-item/accuracy-boosted", false)
end

function BattleTimeline:_heldItemPp(event)
  self:_heldItemActivation(event, "battle/narration/held-item/pp-restored", true)
end

-- subscript_0264_SuperEffectiveBerries prints the sideless weakened
-- line (msg_0197_01131) naming the berry and the weakened move before
-- the struck event moves the holder's health bar.
---@param self BattleTimeline
---@param event table<string, unknown>
function BattleTimeline:_heldItemResisted(event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local itemKey = payload.key
  assert(type(itemKey) == "string" and itemKey ~= "", "resist narration names its berry")
  local moveKey = payload.move
  if type(moveKey) ~= "string" then
    local cause = event.cause --[[@as table<string, unknown>?]]
    moveKey = type(cause) == "table" and cause.key or nil
  end
  assert(type(moveKey) == "string" and moveKey ~= "", "resist narration names its weakened move")
  local user = payload.user
  if type(user) ~= "number" then
    user = explicitActor(event)
  end
  assert(type(user) == "number", "resist narration names its attacker")
  enqueueMessage(
    self,
    messageText(self, "battle/narration/held-item/weakened", {
      itemName(self, itemKey --[[@as string]]),
      moveName(self, user --[[@as integer]], moveKey --[[@as string]]),
    }),
    false,
    30,
    true
  )
end

-- subscript_0266_HeldItemRecoilWhenHit updates the attacker's health
-- then prints msg_0197_01160 naming the hurt battler, the berry
-- holder, and the berry. Other damaged events stay silent here.
---@param self BattleTimeline
---@param event table<string, unknown>
function BattleTimeline:_berryRecoilDamaged(event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local itemKey = payload.key
  if itemKey ~= "JABOCA_BERRY" and itemKey ~= "ROWAP_BERRY" then
    return
  end
  local target = payload.target
  local holder = payload.source
  assert(type(target) == "number", "berry recoil narration names its hurt battler")
  assert(type(holder) == "number", "berry recoil narration names its holder")
  enqueueCheckpointHealth(self, target --[[@as integer]], event)
  local route = self:_sideOf(target --[[@as integer]]) .. "/" .. self:_sideOf(holder --[[@as integer]])
  enqueueMessage(
    self,
    messageText(self, "battle/narration/held-item/recoil-when-hit/" .. route, {
      combatName(self, target --[[@as integer]]),
      combatName(self, holder --[[@as integer]]),
      itemName(self, itemKey --[[@as string]]),
    }),
    false,
    30,
    true
  )
end

-- subscript_0063_Recoil_1_4: the attacker's bar moves, then its line holds.
---@param self BattleTimeline
---@param event table<string, unknown>
local function translateRecoil(self, event)
  local target = (event.payload --[[@as table<string, unknown>]]).target
  if type(target) == "number" then
    enqueueCheckpointHealth(self, target --[[@as integer]], event)
    local address = self._addressing[target]
    local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
    enqueueMessage(
      self,
      messageText(self, "battle/narration/recoil/" .. side, {
        combatName(self, target --[[@as integer]]),
      }),
      false,
      30,
      true
    )
  end
end

-- subscript_0024_DrainHalfDamageDealt: the drainer's bar fills, then the
-- line names the battler the energy came from.
---@param self BattleTimeline
---@param event table<string, unknown>
local function translateDrained(self, event)
  local drainer = (event.payload --[[@as table<string, unknown>]]).target
  if type(drainer) ~= "number" then
    return
  end
  enqueueCheckpointHealth(self, drainer --[[@as integer]], event)
  local source = self._lastStruck
  if type(source) == "number" and source ~= drainer then
    local address = self._addressing[source]
    local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
    enqueueMessage(
      self,
      messageText(self, "battle/narration/drained/" .. side, {
        combatName(self, source --[[@as integer]]),
      }),
      false,
      30,
      true
    )
  end
end
local translateLeveled = translateHealed
local translateLearn = moveOutcome("battle/narration/learn-move", "combatant", "move")
local translateDeclined = moveOutcome("battle/narration/did-not-learn", "combatant", "move")
-- subscript_0080_Sketch and subscript_0067_Mimic name the user and the
-- copied move after the move animation (msg 385 / 836), each with its
-- 30-frame button wait. Sketch names its user as the event target.
---@param self BattleTimeline
---@param event table<string, unknown> copy event under narration
local function translateCopiedMove(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local sketched = event.kind == "sketched"
  local user = sketched and payload.target or payload.user
  assert(type(user) == "number", "copy events name their user")
  assert(type(payload.copied) == "string", "copy events name their copied move")
  local address = self._addressing[user]
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local text = messageText(self, "battle/narration/" .. (sketched and "sketched" or "mimicked") .. "/" .. side, {
    combatName(self, user --[[@as integer]]),
    moveName(self, user --[[@as integer]], payload.copied --[[@as string]]),
  })
  enqueueMessage(self, text, false, 30, true)
end

---@param self BattleTimeline
---@param event table<string, unknown> identification event under narration
local function translateIdentified(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local user = payload.user
  local target = payload.target
  assert(type(user) == "number", "identification narration names its attacker")
  assert(type(target) == "number", "identification narration names its defender")
  -- subscript_0100_Foresight and subscript_0158_MiracleEye print the
  -- line with WaitButtonABTime 30.
  enqueueMessage(
    self,
    messageText(self, "battle/narration/identified", {
      combatName(self, user --[[@as integer]]),
      combatName(self, target --[[@as integer]]),
    }),
    false,
    30,
    true
  )
end
---@param self BattleTimeline
---@param event table<string, unknown> aim event under narration
local function translateAimed(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local user = payload.user
  local target = payload.target
  assert(type(user) == "number", "aim narration names its attacker")
  assert(type(target) == "number", "aim narration names its defender")
  -- subscript_0079_LockOn prints the line with WaitButtonABTime 30.
  enqueueMessage(
    self,
    messageText(self, "battle/narration/aimed", {
      combatName(self, user --[[@as integer]]),
      combatName(self, target --[[@as integer]]),
    }),
    false,
    30,
    true
  )
end
-- Semi-invulnerable charge strikes voice their own move-script setup line
-- (Fly "flew up high!", Dig "burrowed its way under the ground!", and
-- siblings) instead of the generic Charge subscript line. The cause key
-- names the executing move; only the status move CHARGE and unknown keys
-- keep the generic "began charging power!" triple.
local CHARGE_SETUP_MOVES = {
  RAZOR_WIND = true,
  SOLAR_BEAM = true,
  SKULL_BASH = true,
  SKY_ATTACK = true,
  FLY = true,
  DIG = true,
  DIVE = true,
  BOUNCE = true,
  SHADOW_FORCE = true,
}
local function translateCharged(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local cause = event.cause --[[@as table<string, unknown>?]]
  if type(cause) == "table" and cause.kind == "residual" and type(payload.key) == "string" then
    -- subscript_0217_PowerHerb: the held item consumes itself instead of
    -- the move's charging turn and prints its item line.
    self:_heldItemActivation(event, "battle/narration/held-item/charged", false)
    return
  end
  local targetValue = payload.target
  assert(type(targetValue) == "number", "charged event names its battler")
  local target = targetValue --[[@as integer]]
  local side = self:_sideOf(target)
  local moveKey = type(cause) == "table" and cause.key or nil
  local key = "battle/narration/charged/" .. side
  if type(moveKey) == "string" and CHARGE_SETUP_MOVES[moveKey] == true then
    key = "battle/narration/charged/" .. moveKey .. "/" .. side
  end
  enqueueMessage(self, messageText(self, key, { combatName(self, target) }), false, 30, true)
end
local function translateProtected(self, event)
  local target = (event.payload --[[@as table<string, unknown>]]).target
  local address = type(target) == "number" and self._addressing[target] or "own"
  local variant = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local key = "battle/narration/protected/" .. variant
  assert(type(target) == "number", "protection narration names its battler")
  local name = combatName(self, target)
  -- The prepared lines print with WaitButtonABTime 30
  -- (subscript_0057_ShowPreparedMessage).
  enqueueMessage(self, messageText(self, key, { name }), false, 30, true)
end
local function translateSubstituteBroke(self, event)
  local target = (event.payload --[[@as table<string, unknown>]]).target
  assert(type(target) == "number", "substitute event names its battler")
  local address = self._addressing[target]
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  enqueueMessage(
    self,
    messageText(self, "battle/narration/substitute-broke/" .. side, { combatName(self, target) }),
    false,
    30,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateDelayed(self, event)
  local target = (event.payload --[[@as table<string, unknown>]]).target
  if type(target) == "number" then
    local address = self._addressing[target]
    local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
    -- subscript_0123_FutureSightStart prints the foretold line with no
    -- timed wait behind it: the script continues on the link barrier.
    enqueueMessage(
      self,
      messageText(self, "battle/narration/foretold/" .. side, { combatName(self, target) }),
      false,
      0
    )
  end
end

---@param self BattleTimeline
---@param event table<string, unknown> capture event under translation
---@return integer? the single wild foe under capture
local function captureTargetOf(self, event)
  local target = BattlePresentationFlow.captureTarget(event)
  if target == nil then
    target = explicitTarget(event)
  end
  if target == nil and self._latest ~= nil then
    local foes = (self._latest --[[@as table<string, unknown>]]).foes
    local first = type(foes) == "table" and foes[1] or nil
    if type(first) == "table" and type(first.combatant) == "number" then
      target = first.combatant --[[@as integer]]
    end
  end
  return target
end

-- Ball sounds pan to the foe side like the source's PlaySE_SetPan(.., 117).
---@param symbol string staged ball sound symbol
---@return table<string, unknown> typed effect cue
local function ballCue(symbol)
  return effectCue(symbol, { pan = BattleAudio.SIDE_PAN.foe, foe = true })
end

-- sBallThrowBounceSounds (asm/battle_anim_data.s): ground-bounce frame and sound.
local BALL_BOUNCE_SOUNDS = {
  { frame = 1, symbol = BattleAudio.SINK_SOUNDS.ballBounce1 },
  { frame = 8, symbol = BattleAudio.SINK_SOUNDS.ballBounce1 },
  { frame = 14, symbol = BattleAudio.SINK_SOUNDS.ballBounce2 },
  { frame = 18, symbol = BattleAudio.SINK_SOUNDS.ballBounce3 },
  { frame = 20, symbol = BattleAudio.SINK_SOUNDS.ballBounce4 },
}

-- gBallThrowBounceSteps (asm/battle_anim_data.s, {dy, frame} rows): the
-- native bounce reads one row per tick, sets the animation cell, voices
-- the sounds above at frames 1/8/14/18/20, and ends on the sentinel row
-- (dy == 0xFF, frame 0), forcing its frame but not its offset. Rows
-- 0..19 apply and sum to a zero net offset, so the ball returns to its
-- resting spot.
local CaptureActor = {}

CaptureActor.BOUNCE_STEPS = {
  { -7, 1 },
  { -5, 0 },
  { -3, 0 },
  { -2, 0 },
  { 2, 0 },
  { 3, 0 },
  { 5, 0 },
  { 7, 1 },
  { -5, 1 },
  { -3, 0 },
  { -2, 0 },
  { 2, 0 },
  { 3, 0 },
  { 5, 1 },
  { -2, 0 },
  { -1, 0 },
  { 1, 0 },
  { 2, 0 },
  { -2, 1 },
  { 2, 1 },
}
CaptureActor.BOUNCE_TICKS = 21

-- gBallThrowShakeOffsets (asm/battle_anim_data.s, 12 s16s per shake): the
-- applied per-tick X deltas; each row ends at its 0xFF sentinel. The
-- fifth applied update voices BOWA; rotation accumulates
-- trunc(0x1FFFE * dx / 360) per update and resets on completion. The
-- command holds 14 ticks before each wobble and 12 after (the shake
-- cue owns the lead-in; the translator enqueues the trailing hold).
CaptureActor.SHAKE_ROWS = {
  { -2, 0, 2, 2, 0, -2 },
  { -1, 0, 1, 1, 0, -1 },
  { -1, 0, 1, 1, 0, -1, 0, 0, 0, 0, 0 },
}
CaptureActor.SHAKE_LEAD_TICKS = 14
CaptureActor.SHAKE_TRAIL_TICKS = 12
-- CaptureStateShake voices BOWA on its fifth applied position update.
CaptureActor.SHAKE_SOUND_TICK = 5
-- STATE_GET_POKEMON_CALCULATE_SHAKES counts 23 frames after starting
-- the open before the target enters the ball.
CaptureActor.ENTRY_TICKS = 23
-- STATE_GET_POKEMON_BALL_CLICK counts 12 frames after the last shake
-- before the click starts.
CaptureActor.CLICK_LEAD_TICKS = 12
-- CaptureStateClick darkens the ball toward black 0 -> 10, and
-- RestorePalette returns 10 -> 0 after the Gotcha print.
CaptureActor.CLICK_PEAK = 10
-- CaptureStateFlash goes yellow RGB(31,27,0) 0 -> 12 -> 0 around the drop.
CaptureActor.FLASH_PEAK = 12
-- PaletteData wait -1 gives step abs(-1) + 2 for the yellow flash.
CaptureActor.FLASH_STEP = 3
CaptureActor.FLASH_YELLOW = { 1, 27 / 31, 0 }
CaptureActor.CLICK_BLACK = { 0, 0, 0 }
-- PaletteData wait -5 gives step abs(-5) + 2 for the black click/restore.
CaptureActor.CLICK_STEP = 7
-- CaptureStateFadeOut steps its translucent OBJ alpha 16 -> 0.
CaptureActor.FADE_TICKS = 16
CaptureActor.JOIN_GUARD_TICKS = JOIN_GUARD_TICKS
-- STATE_GET_POKEMON_BREAK_OUT hijacks the send-out with mode 1
-- (ThrowArcAndOpen): the foe ball holds in place for 12 ticks, then
-- runs the forced open (frame 1, then forced frame 2 with the white
-- palette blend at open tick 8) for 18 ticks. The old capture ball is
-- kept two frames before deletion; no generic burst plays on this
-- path (mode 5/OpenInPlace owns the recall generic burst).
CaptureActor.BREAKOUT_ARC_TICKS = 12
CaptureActor.BREAKOUT_OPEN_EVENT_TICK = 8
CaptureActor.BREAKOUT_OPEN_TICKS = 18
-- BallThrow_OpenInPlace (mode 5) forces frame 0 after two mode ticks,
-- frame 2 after two more, constructs the burst on the fifth update,
-- starts it on the sixth, then forces 2, 1, 0 in successive holds before
-- waiting for the burst to stop. The recall occurrence holds frame 0 on
-- ticks 1-3, forces frame 2 on tick 4, requests the generic burst on
-- tick 6 (across the native create/start edges), holds frame 2 through
-- tick 17 (both six-frame holds), frame 1 on ticks 18-23, and frame 0 on
-- tick 24+ while the join waits for the burst to retire.
CaptureActor.RECALL_FRAME2_TICK = 4
CaptureActor.RECALL_BURST_TICK = 6
CaptureActor.RECALL_SEQUENCE_TICKS = 25

--- Names the tick of the open cue that starts the opening burst:
--- staged cell durations, exactly like the producer-side burstStartTick
--- (frames[1] + frames[2] + 1). Unstaged art falls back to the native
--- frame-2 boundary.
---@param opening table<string, unknown>? staged ball opening cells
---@return integer burst start tick within the open cue
function CaptureActor.openBurstTick(opening)
  if type(opening) == "table" and type(opening.frames) == "table" then
    local frames = opening.frames --[[@as table<integer, table<string, unknown>>]]
    local first = frames[1]
    local second = frames[2]
    local firstTicks = type(first) == "table" and first.durationTicks or nil
    local secondTicks = type(second) == "table" and second.durationTicks or nil
    if type(firstTicks) == "number" and type(secondTicks) == "number" then
      return firstTicks + secondTicks + 1
    end
  end
  return 3
end

-- Ensures the capture actor's sprite stage: the capture owns its ball
-- lifetime from the incoming arc through the outcome, independent of
-- whether an intro presentation installed one.
---@param self BattleTimeline
---@return table<string, unknown> ball sprite stage for the capture actor
function CaptureActor.ensureStage(self)
  if self._openingPresentation == nil then
    self._openingPresentation = {}
  end
  return self._openingPresentation
end

-- Reports whether a started capture effect retired: the owning screen
-- lends its particle idle probe, and the queue holds no unstarted
-- effect that the probe has not seen yet. Headless drivers without a
-- probe join on the guard hold alone.
---@param self BattleTimeline
---@param elapsed integer ticks since the join cue started
---@param minHold integer ticks the join always holds
---@return boolean true when the effect retired
function CaptureActor.effectJoined(self, elapsed, minHold)
  if elapsed < minHold then
    return false
  end
  -- Later queued effects never gate an earlier join: each join only
  -- waits for its own retired effect. The guard bridges the owning
  -- screen's one-frame consume handoff; headless drivers without a
  -- probe join on the guard hold alone.
  if self._particleIdleProbe ~= nil and self._particleIdleProbe() ~= true then
    return false
  end
  return true
end

--- Lends the particle idle probe the capture joins gate on: the owning
--- screen reports whether its ball particle systems retired. Headless
--- drivers without a probe join on the guard hold alone.
---@param self BattleTimeline
---@param probe (fun(): boolean)? idle probe, nil to clear
function BattleTimeline:setParticleIdleProbe(probe)
  assert(probe == nil or type(probe) == "function", "the particle idle probe is callable")
  self._particleIdleProbe = probe
end

-- BallThrow_BallAnimThrow for the player's ball (battle_anim_ball.c, kinds
-- 15-17): the ball starts off screen at (-30, 160) and arcs 64 pixels high
-- to the foe's sBattleAnimScreenPositions entry plus 8 pixels in 16 frames.
-- The motion starts on the third frame (modeFrames init, then spin init) and
-- the arc state finishes on the 20th.
local BALL_THROW = { startX = -30, startY = 160, arcHeight = 64, motionTicks = 16, leadTicks = 2, ticks = 20 }
-- CaptureStateDeflect: from the throw's end to (60, 180) in 10 frames and a
-- 12 pixel arc, starting on the third frame after the state change, and
-- ending with the ball's removal on the 15th.
local BALL_DEFLECT = { targetX = 60, targetY = 180, arcHeight = 12, motionTicks = 10, leadTicks = 3, ticks = 15 }
-- CaptureStateDrop lowers the opened ball by 32 pixels over 10 frames.
local BALL_DROP_PIXELS = 32
-- gBattleAnimBattlerScreenPositions plus 8: foe slot -> ball target.
local BALL_THROW_FOE_TARGETS = {
  single = { x = 192, y = 56 },
  first = { x = 216, y = 58 },
  second = { x = 176, y = 50 },
}

-- Safari throw profiles (BattleAnimUtil_LookupScreenPos(0, 1) plus the
-- kind offsets in BallThrow_InitThrowTarget): script 0227 throws Bait as
-- GAME_THROW_SAFARI_BAIT (kind 13: x-20/y+38 over 16 ticks at height 32,
-- ball 1026, no impact voice); script 0228 throws Mud as
-- GAME_THROW_SAFARI_ROCK (kind 12: +16y over 12 ticks at height 16,
-- ball 1025, W202B impact voice). The foe screen position is
-- gBattleAnimBattlerScreenPositions set 0 index 1 (192, 48); the own
-- screen position (index 0, (64, 112)) is where BallThrow_CreateSprite
-- places the projectile at creation for kinds 12/13. Both kinds spin
-- in RunThrowArc step 1 (gBallThrowSpinningKinds), gaining 2<<12
-- rotation units per motion tick. The profiles ride the actor table: this
-- file's main chunk locals are at their ceiling.
CaptureActor.SAFARI_PROFILES = {
  ownX = 64,
  ownY = 112,
  foeX = 192,
  foeY = 48,
  spinStep = 0x2000,
  bait = { motionTicks = 16, arcHeight = 32, targetDX = -20, targetDY = 38, impact = false },
  mud = { motionTicks = 12, arcHeight = 16, targetDX = 0, targetDY = 16, impact = true },
}

-- The safari projectile's single NitroSystem G2D animation
-- controller for its whole sprite lifetime (NNS_G2dBindAnimCtrl /
-- NNS_G2dTickAnimCtrl / SequenceEdgeHandle_ in
-- lib/NitroSystem/src/g2d_animation.c): initialization starts
-- travelling forward at positive speed, and binding a sequence
-- resets to its loop-start cell when travelling forward or its
-- final cell when travelling backward without resetting direction,
-- so the landed sequence inherits the flight direction at the
-- rebind. Each tick advances the elapsed remainder by one
-- frame-time unit; reaching a sequence edge toggles direction for
-- reverse modes, resets loop modes (discarding the remainder), and
-- clamps and deactivates non-loop modes. The ball task ticks its
-- sprite once per source tick, never at the trainer track's twice
-- rate.
---@class BattleTimeline.SafariClipState
---@field clip BattleTimeline.SafariProjectileClip bound source clip
---@field frame integer zero-based cell under display
---@field elapsed integer ticks accumulated in the current cell
---@field direction integer 1 travelling forward, -1 travelling backward
---@field active boolean false once a non-loop sequence completed

---@param clip BattleTimeline.SafariProjectileClip source clip to bind
---@param direction integer 1 travelling forward, -1 travelling backward
---@return integer initial cell for the bound sequence in that direction
function CaptureActor._safariClipBindFrame(clip, direction)
  local playMode = clip.playMode
  assert(
    playMode == "forward" or playMode == "forward_loop" or playMode == "reverse" or playMode == "reverse_loop",
    "safari projectile clips retain their supported source play mode: " .. tostring(playMode)
  )
  local loopStart = clip.loopStartFrameIdx
  assert(
    type(loopStart) == "number" and loopStart % 1 == 0 and loopStart >= 0 and loopStart < #clip.frames,
    "safari projectile clips retain a loop start inside their cells"
  )
  return direction > 0 and loopStart or #clip.frames - 1
end

---@param clip BattleTimeline.SafariProjectileClip source clip to bind
---@return BattleTimeline.SafariClipState bound clip state travelling forward
function CaptureActor._bindSafariClip(clip)
  return { clip = clip, frame = CaptureActor._safariClipBindFrame(clip, 1), elapsed = 0, direction = 1, active = true }
end

-- ManagedSprite_SetAnim on the still-living projectile sprite: the
-- controller keeps its current direction and rebinds the landed
-- sequence around it, restarting its clock and playback.
---@param state BattleTimeline.SafariClipState live projectile controller state
---@param clip BattleTimeline.SafariProjectileClip source clip to bind
---@return BattleTimeline.SafariClipState the same state bound to the clip
function CaptureActor._rebindSafariClip(state, clip)
  state.clip = clip
  state.frame = CaptureActor._safariClipBindFrame(clip, state.direction)
  state.elapsed = 0
  state.active = true
  return state
end

---@param state BattleTimeline.SafariClipState bound clip state
---@return string drawableKey of the shown cell after this tick
function CaptureActor._tickSafariClip(state)
  local clip = state.clip
  local frames = clip.frames
  if state.active then
    local loopStart = clip.loopStartFrameIdx
    local playMode = clip.playMode
    state.elapsed = state.elapsed + 1
    local guard = 0
    while state.active and state.elapsed >= frames[state.frame + 1].durationTicks do
      guard = guard + 1
      assert(guard <= 2 * #frames + 2, "safari projectile clips cannot cycle past their cells in one tick")
      state.elapsed = state.elapsed - frames[state.frame + 1].durationTicks
      local nextFrame = state.frame + state.direction
      local farEdge = state.direction > 0 and nextFrame >= #frames
      local nearEdge = state.direction < 0 and nextFrame < loopStart
      if farEdge or nearEdge then
        -- SequenceEdgeHandle_: reverse modes toggle direction before
        -- the near-edge completion check, so a forward clip bound
        -- mid-flight may legitimately be travelling backward.
        if playMode == "reverse" or playMode == "reverse_loop" then
          state.direction = -state.direction
        end
        if playMode == "forward_loop" or playMode == "reverse_loop" then
          state.frame = state.direction > 0 and loopStart or #frames - 1
          state.elapsed = 0
          break
        elseif playMode == "reverse" and farEdge then
          -- Reflecting at the far edge dwells on the final cell.
          state.frame = #frames - 1
        else
          state.frame = math.max(0, math.min(nextFrame, #frames - 1))
          state.active = false
        end
      else
        state.frame = nextFrame
      end
    end
  end
  return frames[state.frame + 1].drawableKey
end

-- BattleAnimUtil_UpdateLinearSinMotion after n updates: fixed-point linear
-- motion plus the amplitude * cos(0x3FFF + n * step) lift of the sin motion.
---@param cue table<string, unknown> ball flight cue
---@param n integer motion updates applied
---@return integer x
---@return integer y
local function ballArcPoint(cue, n)
  local ticks = cue.motionTicks --[[@as integer]]
  local startX, startY =
    cue.startX, --[[@as integer]]
    cue.startY --[[@as integer]]
  if n <= 0 then
    return startX, startY
  end
  local function linear(start, target)
    local quotient = (target - start) * 4096 / ticks
    local step = quotient < 0 and math.ceil(quotient) or math.floor(quotient)
    return math.floor((start * 4096 + step * n) / 4096)
  end
  local angle = (0x3FFF + n * math.floor(0x8000 / ticks)) % 0x10000
  local cos = math.floor(math.cos(2 * math.pi * math.floor(angle / 16) / 4096) * 4096)
  local lift = math.floor(cos * cue.arcHeight --[[@as integer]] / 4096)
  return linear(startX, cue.targetX --[[@as integer]]), linear(startY, cue.targetY --[[@as integer]]) + lift
end

-- Where the thrown ball lands on the foe: the single-battle target, or in a
-- doubles battle the target's claimed foe slot (kinds 16 and 17).
---@param self BattleTimeline
---@param event table<string, unknown> throw event under translation
---@return { x: integer, y: integer } ball target
local function ballThrowTarget(self, event)
  local foePositions, playerPositions = {}, {}
  local seen = {}
  for _, id in ipairs(self._order) do
    local shown = self._battlers[id]
    if shown ~= nil and type(shown.position) == "number" then
      local key = tostring(shown.side) .. ":" .. tostring(shown.position)
      if not seen[key] then
        seen[key] = true
        local list = shown.side == 1 and playerPositions or foePositions
        list[#list + 1] = shown.position --[[@as integer]]
      end
    end
  end
  if #foePositions < 2 and #playerPositions < 2 then
    return BALL_THROW_FOE_TARGETS.single
  end
  table.sort(foePositions)
  local target = captureTargetOf(self, event)
  local shown = target ~= nil and self._battlers[target] or nil
  assert(shown ~= nil and type(shown.position) == "number", "doubles ball throws target a placed foe")
  return foePositions[1] == shown.position and BALL_THROW_FOE_TARGETS.first or BALL_THROW_FOE_TARGETS.second
end

---@param self BattleTimeline
---@param event table<string, unknown> capture throw event under translation
local function translateThrow(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  if payload.noRoom == true then
    -- subscript_0275_ThrowSafariBall _NO_PC_SPACE: CheckSafariGameDone
    -- jumps before the throw line and the ball animation entirely, so
    -- the spent ball only prints the full-PC refusal and the battle
    -- ends as player-fled.
    enqueueMessage(self, messageText(self, "battle/narration/safari-no-room", {}), false, 30, true)
    return
  end
  assert(type(payload.ball) == "string", "capture throws name their ball")
  local ballKey = payload.ball --[[@as string]]
  local ball = itemName(self, ballKey)
  -- subscript_0011_ThrowBall: msg_0197_00857 names the throwing trainer and
  -- finishes before StartCatchMonTask launches the ball with SEQ_SE_DP_NAGERU
  -- (numeric sequence 1802; retail battle source names it SEQ_SE_DP_THROW).
  local who = assert(self._playerName, "capture narration carries the player trainer name")
  enqueueMessage(self, messageText(self, "battle/narration/throw-ball", { who, ball }), false, 0)
  enqueue(self, { kind = "sound", cue = effectCue(BattleAudio.SINK_SOUNDS.throw), duration = 0 })
  if payload.blocked == true then
    -- STATE_GET_POKEMON_CHECK_IF_TRAINER: once the throw arc ends a trainer's
    -- Pokemon deflects the ball with SEQ_SE_DP_KON, the ball bounces away,
    -- then msg_0197_00859 and 00860 print.
    local target = ballThrowTarget(self, event)
    local throw = {
      kind = "ball-flight",
      selector = "ball:" .. ballKey,
      startX = BALL_THROW.startX,
      startY = BALL_THROW.startY,
      targetX = target.x,
      targetY = target.y,
      arcHeight = BALL_THROW.arcHeight,
      motionTicks = BALL_THROW.motionTicks,
      leadTicks = BALL_THROW.leadTicks,
      duration = BALL_THROW.ticks,
      hideAtEnd = false,
      requiresImage = "battle-ball:" .. ballKey .. ":0",
    }
    enqueue(self, throw)
    enqueue(self, { kind = "sound", cue = ballCue(BattleAudio.SINK_SOUNDS.ballBounce1), duration = 0 })
    local landedX, landedY = ballArcPoint(throw, BALL_THROW.motionTicks)
    enqueue(self, {
      kind = "ball-flight",
      selector = throw.selector,
      startX = landedX,
      startY = landedY,
      targetX = BALL_DEFLECT.targetX,
      targetY = BALL_DEFLECT.targetY,
      arcHeight = BALL_DEFLECT.arcHeight,
      motionTicks = BALL_DEFLECT.motionTicks,
      leadTicks = BALL_DEFLECT.leadTicks,
      duration = BALL_DEFLECT.ticks,
      hideAtEnd = true,
    })
    -- STATE_GET_POKEMON_BALL_BLOCKED/_NO_STEALING print each line, then
    -- count 30 frames once printing ends. Neither line ends in \r.
    enqueueMessage(self, messageText(self, "battle/narration/ball-blocked", {}), false, 30)
    enqueueMessage(self, messageText(self, "battle/narration/no-stealing", {}), false, 30)
    return
  end
  -- Task_GetPokemon draws the target into the ball before any shake:
  -- the kind-15/16/17 incoming arc lands at the foe, the ball opens
  -- with SEQ_SE_DP_BOWA4, the target enters 23 frames after the open
  -- starts, and the closed ball flashes yellow, drops 32 pixels, and
  -- bounces at its resting spot.
  local target = captureTargetOf(self, event)
  if target ~= nil then
    CaptureActor.ensureStage(self)
    self._inBall = target
    local resting = ballThrowTarget(self, event)
    -- The normal throw arcs exactly like the blocked throw's incoming
    -- leg; only the impact branches.
    enqueue(self, {
      kind = "ball-flight",
      selector = "ball:" .. ballKey,
      startX = BALL_THROW.startX,
      startY = BALL_THROW.startY,
      targetX = resting.x,
      targetY = resting.y,
      arcHeight = BALL_THROW.arcHeight,
      motionTicks = BALL_THROW.motionTicks,
      leadTicks = BALL_THROW.leadTicks,
      duration = BALL_THROW.ticks,
      hideAtEnd = false,
      requiresImage = "battle-ball:" .. ballKey .. ":0",
    })
    -- BtlCmd_ThrowPokeball opens the ball with SEQ_SE_DP_BOWA4 once the
    -- arc lands; the open cue owns the cell sequence and the staged burst
    -- start, completing on the 23-frame entry counter. The later idle
    -- join owns the burst retirement barrier before the flash/drop.
    enqueue(self, { kind = "sound", cue = ballCue(BattleAudio.SINK_SOUNDS.captureOpen), duration = 0 })
    local opening = self._ballOpening ~= nil and self._ballOpening(ballKey) or nil
    local burstTick = CaptureActor.openBurstTick(opening)
    enqueue(self, {
      kind = "ball-capture-open",
      selector = "ball:" .. ballKey,
      ballKey = ballKey,
      x = resting.x,
      y = resting.y,
      opening = opening,
      burstTick = burstTick,
    })
    self._captureBall = { ballKey = ballKey, x = resting.x, y = resting.y + BALL_DROP_PIXELS, opening = opening }
    -- The 23-frame entry counter emits EnterBall independently of the
    -- open burst lifetime: the target starts shrinking at 23 while the
    -- ball still holds its open cell. The drop later waits for both
    -- the shrink and the burst retirement like BALL_FALL does. The
    -- absorb tints toward the attempted ball, not the mon's origin.
    local absorbFade = self._ballFadeColor ~= nil and self._ballFadeColor(ballKey) or nil
    enqueue(self, {
      kind = "withdraw",
      combatant = target,
      duration = BattleTimeline.VANISH_TICKS,
      requiresImage = self:_imageKeyFor(target),
      captureAbsorb = true,
      fadeColor = absorbFade,
    })
    -- Join the opening burst before the closed-ball flash restores
    -- frame zero: the flash/drop run on the closed ball only after the
    -- burst retires.
    enqueue(self, { kind = "particles-idle", minHold = CaptureActor.JOIN_GUARD_TICKS })
    -- CaptureStateFlash yellows the closed ball 0 -> 12 -> 0 before the
    -- drop; the flash cue owns the coefficient ramp and its color.
    -- The flash restores the opening animation's closed frame (native
    -- OPEN_DONE SetAnimationFrame(0)), not the throw cell.
    enqueue(self, {
      kind = "ball-flash",
      selector = "ball:" .. ballKey,
      color = CaptureActor.FLASH_YELLOW,
      peak = CaptureActor.FLASH_PEAK,
      step = CaptureActor.FLASH_STEP,
      opening = opening,
    })
    -- BallThrow_CaptureStateDrop lowers the opened ball 32 pixels over
    -- 10 ticks: the bounce, the shakes, the click, and a break-out all
    -- play at the resting spot, not the arc landing. The fall continues
    -- the arc's already-visible sprite, so it carries no image gate:
    -- re-gating a continuation on transiently staged bag art can park
    -- the queue after the arc already drew it.
    enqueue(self, {
      kind = "ball-flight",
      selector = "ball:" .. ballKey,
      startX = resting.x,
      startY = resting.y,
      targetX = resting.x,
      targetY = resting.y + BALL_DROP_PIXELS,
      arcHeight = 0,
      motionTicks = 10,
      leadTicks = 0,
      duration = 11,
      hideAtEnd = false,
      spin = false,
    })
    -- CaptureStateBounce runs the source row table with its cells,
    -- offsets, and sounds; the bounce cue owns all three.
    enqueue(self, {
      kind = "ball-bounce",
      selector = "ball:" .. ballKey,
      ballKey = ballKey,
      opening = opening,
    })
  end
end

---@param self BattleTimeline
---@param event table<string, unknown> capture shake event under translation
local function translateShake(self, event)
  local payload = event.payload --[[@as table<string, unknown>?]]
  local index = type(payload) == "table" and payload.index or nil
  local row = type(index) == "number" and CaptureActor.SHAKE_ROWS[index] or CaptureActor.SHAKE_ROWS[1]
  -- The mechanics event ordinal selects the wobble row; the renderer
  -- never rolls for a catch. BallThrow_CaptureStateShakeWait holds 14
  -- frames, the wobble applies its source X deltas with incremental
  -- rotation (BOWA on the fifth applied update), and
  -- STATE_GET_POKEMON_BALL_SHAKE_DECREMENT waits 12 frames after each
  -- completed wobble.
  local resting = self._captureBall
  enqueue(self, {
    kind = "ball-shake",
    selector = resting ~= nil and ("ball:" .. resting.ballKey) or "ball:POKE_BALL",
    ballKey = resting ~= nil and resting.ballKey or "POKE_BALL",
    row = row,
    x = resting ~= nil and resting.x or 0,
    y = resting ~= nil and resting.y or 0,
  })
  enqueue(self, { kind = "wait", duration = CaptureActor.SHAKE_TRAIL_TICKS })
end

---@param self BattleTimeline
---@return string visible name of the single wild foe under capture narration
local function captureFoeName(self)
  -- Captures only run in single wild encounters, so the one visible
  -- foe is structural, never a display-order guess among several.
  local view = assert(self._latest, "capture narration has a current battle view")
  local foes = view.foes --[[@as table<integer, table<string, unknown>>]]
  local foeValue = foes[1]
  assert(type(foeValue) == "table", "capture narration names its single foe")
  local foe = foeValue --[[@as table<string, unknown>]]
  local name = foe.name
  assert(type(name) == "string", "capture narration uses the visible foe name")
  return name
end

-- STATE_GET_POKEMON_GOTCHA prints msg_0197_00867 (which ends in \r,
-- so the printer's own hundred-update auto-scroll extends it) while the
-- capture BGM starts, and STATE_GET_POKEMON_CHECK_MON_DATA then counts
-- 30 more frames once printing ends. The music never gates the message.
---@param self BattleTimeline
---@param event table<string, unknown> native capture success event under translation
local function translateCaught(self, event)
  -- STATE_GET_POKEMON_BALL_CLICK counts 12 frames after the last shake,
  -- then runs BALL_ANIM_CLICK: the click voices SEQ_SE_DP_GETTING, the
  -- ball darkens toward black 0 -> 10, only the ball's designated click
  -- emitter plays at the resting spot, and the sequence gates on the
  -- effect completion. Gotcha text and the capture BGM start only after
  -- the click retires; the palette restores 10 -> 0 once printing ends
  -- and the ball fades through its translucent OBJ transition.
  local ball = self._captureBall
  self._captureBall = nil
  if ball ~= nil then
    enqueue(self, { kind = "wait", duration = CaptureActor.CLICK_LEAD_TICKS })
    enqueue(self, { kind = "sound", cue = ballCue(BattleAudio.SINK_SOUNDS.ballClick), duration = 0 })
    enqueue(self, {
      kind = "ball-flash",
      selector = "ball:" .. ball.ballKey,
      color = CaptureActor.CLICK_BLACK,
      peak = CaptureActor.CLICK_PEAK,
      step = CaptureActor.CLICK_STEP,
      hold = true,
      opening = ball.opening,
    })
    enqueue(self, {
      kind = "ball-particles",
      effect = "click",
      ballKey = ball.ballKey,
      x = ball.x,
      y = ball.y,
      duration = 0,
    })
    enqueue(self, { kind = "particles-idle", minHold = CaptureActor.JOIN_GUARD_TICKS })
  end
  -- msg_0197_00867 starts SEQ_ME_POKEGET before its first glyph and
  -- waits on it after its last through printer callbacks 3 and 2.
  Printer.enqueueStaged(self, "battle/narration/gotcha", { captureFoeName(self) }, BattleTimeline.AUTO_SCROLL_TICKS)
  if ball ~= nil then
    enqueue(self, {
      kind = "ball-flash",
      selector = "ball:" .. ball.ballKey,
      color = CaptureActor.CLICK_BLACK,
      peak = CaptureActor.CLICK_PEAK,
      step = CaptureActor.CLICK_STEP,
      reverse = true,
      opening = ball.opening,
    })
    enqueue(self, {
      kind = "ball-fade",
      selector = "ball:" .. ball.ballKey,
    })
    -- CHECK_MON_DATA short-circuits while the fade runs and only
    -- counts its 30 frames once the full fade (including palette
    -- restoration) finishes.
    enqueue(self, {
      kind = "wait",
      duration = 30,
    })
  end
  -- The target already entered the ball at the throw; a capture that
  -- never threw still hides it here.
  local target = captureTargetOf(self, event)
  local inBall = target ~= nil and self._inBall == target
  self._inBall = nil
  if target ~= nil and not inBall then
    enqueue(self, {
      kind = "withdraw",
      combatant = target,
      duration = BattleTimeline.VANISH_TICKS,
      requiresImage = self:_imageKeyFor(target --[[@as integer]]),
    })
  end
end

-- STATE_GET_POKEMON_BREAK_OUT hijacks the send-out with mode 1
-- (ThrowArcAndOpen): the old capture ball stays two frames while the
-- attempted ball holds in place for 12 ticks, then opens with the
-- forced frame-2 white blend at open tick 8; the seal and the tinted
-- zero-affine growth start from the open, and only then does the
-- selected 0-3 shake failure line print.
---@param self BattleTimeline
---@param event table<string, unknown> native capture event under translation
local function translateBrokeFree(self, event)
  local sourceText = assert(event.sourceText, "capture outcomes require selected native source text")
  assert(type(sourceText) == "string", "capture outcome source text is a string")
  local target = captureTargetOf(self, event)
  if target ~= nil and self._inBall == target then
    local resting = self._captureBall
    self._captureBall = nil
    local sendOutBall = resting ~= nil and resting.ballKey or ballKeyOf(self, target)
    local sendOutCry = nil
    local species, form = speciesOf(self, target)
    if species ~= nil then
      sendOutCry = cryCue(species, form, true)
    end
    -- The breakout occurrence owns the animation-start edge: compute
    -- the send-out motion facts here so the open cue can start the
    -- species animation and cry when growth reaches full scale,
    -- rather than leaving both to the queued reveal tail.
    local breakoutCryDelay = 8
    local breakoutMotion = motionFactsFor(self, target)
    if breakoutMotion ~= nil then
      breakoutCryDelay = breakoutMotion.cryDelay
      if breakoutCryDelay == 0 then
        breakoutCryDelay = 8
      end
    end
    if resting ~= nil and sendOutBall ~= nil then
      CaptureActor.ensureStage(self)
      -- The fresh ball opens where the foe send-outs open; the capture
      -- ball's art is already on screen from the fall, so the open
      -- carries no image gate.
      local spot =
        assert(FOE_BALL_START_BY_BATTLER_TYPE[battlerTypeOf(self, target)], "break-outs open at a staged foe ball spot")
      enqueue(self, {
        kind = "ball-breakout-open",
        selector = "ball:" .. sendOutBall,
        ballKey = sendOutBall,
        oldBallKey = resting.ballKey,
        oldOpening = resting.opening,
        oldX = resting.x,
        oldY = resting.y,
        battlerType = battlerTypeOf(self, target),
        -- The open cue also advances the target growth after the open
        -- event so the seal and the zero-affine tinted growth start
        -- together on the same controller edge; the queued reveal then
        -- continues (never restarts) that growth.
        target = target,
        x = spot.x,
        y = spot.y,
        opening = self._ballOpening ~= nil and self._ballOpening(sendOutBall) or nil,
        sendOutCry = sendOutCry,
        cryDelay = breakoutCryDelay,
        animationAt = BattleTimeline.BALL_SCALE_TICKS + 1,
      })
    elseif sendOutBall ~= nil then
      enqueueBallSound(self, target)
      enqueue(self, {
        kind = "ball-particles",
        effect = "seal",
        ballKey = sendOutBall,
        battlerType = battlerTypeOf(self, target),
        duration = 0,
      })
    end
    enqueueReveal(self, target, nil, sendOutCry, sendOutBall)
  end
  -- The mode-1 gate starts the seal and the target growth together:
  -- the reveal overlaps the seal, and only the selected failure line
  -- waits for both effects and the open before printing.
  enqueue(self, { kind = "particles-idle", minHold = CaptureActor.JOIN_GUARD_TICKS })
  -- STATE_GET_POKEMON_BREAK_OUT_MESSAGE/_DONE prints the selected
  -- outcome line (msg_0197_00863 and siblings have no \r), then counts
  -- 30 frames once printing ends.
  self._inBall = nil
  enqueueMessage(self, sourceText, false, 30)
  local payload = event.payload --[[@as table<string, unknown>? ]]
  if type(payload) == "table" and payload.safariOutOfBalls == true then
    -- subscript_0275_ThrowSafariBall after WaitCatchMonTask: a failed
    -- throw that spent the last Safari Ball plays PINPON and prints the
    -- out-of-balls game-over line before the player-fled close.
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.safariOutOfBalls))
    enqueueMessage(self, messageText(self, "battle/narration/safari-out-of-balls", {}), false, 30, true)
  end
end

---@param self BattleTimeline
---@param event table<string, unknown> generic scripted-kernel strike under translation
local function translateStrike(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = explicitTarget(event)
  if target == nil and type(payload.resolved) == "number" then
    target = payload.resolved --[[@as integer]]
  end
  if target ~= nil then
    enqueueCheckpointHealth(self, target --[[@as integer]], event)
  end
end

-- Every remaining kernel event kind the native session actually emits
-- receives its intentional treatment here. Accounting-only events stay
-- silent; everything else narrates, moves health, or changes visibility.
-- Kinds outside this table are genuinely unknown and keep the explicit
-- diagnostic instead of vanishing. Ability events own their source text
-- and cue preambles; weather and stage visuals are separately admitted
-- from their semantic operations.
local function translateAbility(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local key = payload.key --[[@as string]]
  local holder = payload.combatant
  if type(holder) ~= "number" then
    holder = explicitActor(event)
  end
  if type(holder) ~= "number" then
    local cause = event.cause --[[@as table<string, unknown>?]]
    holder = type(cause) == "table" and cause.combatant or nil
  end
  if type(holder) ~= "number" then
    holder = payload.target
  end
  assert(type(holder) == "number", "ability narration names its holder: " .. tostring(key))
  holder = holder --[[@as integer]]
  local name = combatName(self, holder)
  local abilityKeys = {
    DRIZZLE = "drizzle",
    SAND_STREAM = "sand-stream",
    DROUGHT = "drought",
    SNOW_WARNING = "snow-warning",
    SLOW_START = "slow-start",
    SLOW_START_END = "slow-start-ended",
    MOLD_BREAKER = "mold-breaker",
    PRESSURE = "pressure",
  }
  local messageKey = abilityKeys[key]
  if key == "INTIMIDATE_BLOCKED_MIST" then
    enqueueMessage(self, messageText(self, "battle/ability/blocked-by-mist", { name }), false, 30, true)
  elseif key == "INTIMIDATE_BLOCKED_ABILITY" then
    local source = payload.source
    assert(type(source) == "number", "Intimidate prevention names its source battler")
    enqueueMessage(
      self,
      messageText(self, "battle/ability/blocked-by-ability", {
        name,
        abilityName(self, payload.ability --[[@as string]]),
        combatName(self, source),
        abilityName(self, "INTIMIDATE"),
      }),
      false,
      30,
      true
    )
  elseif key == "TRACE" then
    enqueue(self, { kind = "wait", duration = 15, skippable = true })
    local target = assert(payload.target, "Trace narration carries its selected opponent")
    enqueueMessage(
      self,
      messageText(self, "battle/ability/trace", {
        name,
        combatName(self, target --[[@as integer]]),
        abilityName(self, payload.copiedAbility --[[@as string]]),
      }),
      false,
      30,
      true
    )
  elseif key == "INTIMIDATE" then
    -- subscript_0186_Intimidate opens with WaitButtonABTime 15 before
    -- processing any defender's stat update.
    enqueue(self, { kind = "wait", duration = 15, skippable = true })
  elseif key == "ANTICIPATION" then
    enqueueMessage(
      self,
      messageText(self, "battle/ability/anticipation", {
        name,
        abilityName(self, key),
      }),
      false,
      30,
      true
    )
  elseif key == "FOREWARN" then
    enqueueMessage(
      self,
      messageText(self, "battle/ability/forewarn", {
        name,
        abilityName(self, key),
        moveName(self, holder, payload.move --[[@as string]]),
      }),
      false,
      30,
      true
    )
  elseif key == "FRISK" then
    enqueue(self, { kind = "wait", duration = 15, skippable = true })
    enqueueMessage(
      self,
      messageText(self, "battle/ability/frisk", {
        name,
        itemName(self, payload.item --[[@as string]]),
      }),
      false,
      30,
      true
    )
  elseif key == "SLOW_START_END" then
    enqueueMessage(self, messageText(self, "battle/ability/slow-start-ended", { name }), false, 30, true)
  elseif messageKey ~= nil then
    if key == "SNOW_WARNING" then
      enqueue(self, { kind = "wait", duration = 15, skippable = true })
    end
    enqueueMessage(
      self,
      messageText(self, "battle/ability/" .. messageKey, {
        name,
        abilityName(self, key),
      }),
      false,
      30,
      true
    )
  end
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translateCantLearnMore(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local target = payload.combatant
  assert(type(target) == "number", "cant-learn-more narration names its battler")
  enqueueMessage(
    self,
    messageText(self, "battle/narration/cant-learn-more", {
      combatName(self, target --[[@as integer]]),
    }),
    false,
    BattleTimeline.AUTO_SCROLL_TICKS,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translateWhichMove(self, event)
  local _ = event
  enqueueMessage(
    self,
    messageText(self, "battle/narration/which-move", {}),
    false,
    BattleTimeline.AUTO_SCROLL_TICKS,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translateWellThen(self, event)
  local _ = event
  enqueueMessage(
    self,
    messageText(self, "battle/narration/well-then", {}),
    false,
    BattleTimeline.AUTO_SCROLL_TICKS,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translatePoof(self, event)
  local _ = event
  -- msg_0197_01189 paces its count with PAUSE 20s and voices
  -- SEQ_SE_DP_KON before "Poof!" through printer callback 4.
  Printer.enqueueStaged(self, "battle/narration/one-two-poof", {}, BattleTimeline.AUTO_SCROLL_TICKS, true)
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
local function translateAndDots(self, event)
  local _ = event
  enqueueMessage(
    self,
    messageText(self, "battle/narration/and-dots", {}),
    false,
    BattleTimeline.AUTO_SCROLL_TICKS,
    true
  )
end

-- Refused actions and turn-end expiries share one local namespace.
-- Refused actions narrate on their own line; Disable and Taunt name the
-- refused move. Other refusals have no source line here and fail.
local Interrupts = {}
Interrupts.BLOCKED_NAMES_MOVE = { flinch = false, recharge = false, infatuation = false, disable = true, taunt = true }

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.blocked(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local key = payload.key
  local namesMove = nil
  if type(key) == "string" then
    namesMove = Interrupts.BLOCKED_NAMES_MOVE[key]
  end
  if namesMove == nil then
    error("unrepresentable blocked action: " .. tostring(key), 0)
  end
  local target = payload.combatant
  assert(type(target) == "number", "blocked actions name their battler")
  target = target --[[@as integer]]
  local address = self._addressing[target]
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  local substitutions = { combatName(self, target) }
  if namesMove then
    assert(type(payload.move) == "string", "move refusals name the refused move")
    substitutions[2] = moveName(self, target, payload.move --[[@as string]])
  end
  local messageKey = "battle/narration/blocked/" .. key .. "/" .. side
  enqueueMessage(self, messageText(self, messageKey, substitutions), false, 30, true)
end

-- Turn-end expiries and their source lines: battler lines name the
-- battler, side lines read "Your team"/"The foe", field lines are global.
-- Substitutions follow the source TAG: the move names the binding move,
-- the fixed Heal Block, or the side condition; perish names its count.
Interrupts.EXPIRE_ROUTES = {
  bind = { scope = "battler", move = "payload" },
  wish = { scope = "battler" },
  uproar = { scope = "battler" },
  encore = { scope = "battler" },
  confusion = { scope = "battler" },
  perishsong = { scope = "battler", count = "0" },
  magnetrise = { scope = "battler" },
  healblock = { scope = "battler", move = "HEAL_BLOCK" },
  embargo = { scope = "battler" },
  reflect = { scope = "side", sideMove = "REFLECT" },
  lightscreen = { scope = "side", sideMove = "LIGHT_SCREEN" },
  mist = { scope = "side", sideMove = "MIST" },
  safeguard = { scope = "side" },
  tailwind = { scope = "side" },
  luckychant = { scope = "side" },
  raindance = { scope = "field" },
  sunnyday = { scope = "field" },
  gravity = { scope = "field" },
  trickroom = { scope = "field" },
}
-- Turn-local flags the source clears at turn end without any line or
-- animation (the protection, redirection, and reflection flags plus
-- the one-turn Roost, Rage, Charge, Destiny Bond, and Grudge marks).
Interrupts.SILENT_EXPIRES = {
  followme = true,
  magiccoat = true,
  snatch = true,
  protect = true,
  detect = true,
  endure = true,
  roost = true,
  rage = true,
  charge = true,
  destinybond = true,
  grudge = true,
}

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.expire(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local key = payload.key
  if type(key) == "string" and Interrupts.SILENT_EXPIRES[key] == true then
    return
  end
  local route = type(key) == "string" and Interrupts.EXPIRE_ROUTES[key] or nil
  if route == nil then
    error("unrepresentable expiry: " .. tostring(key), 0)
  end
  local messageKey = "battle/narration/expire/" .. key
  local substitutions = {}
  if key == "wish" then
    -- The coming-true line depends on the landing: a healed occupant
    -- regained health, a full one hears it is full, and a Heal Blocked
    -- one hears the block (subscript_0136_WishHeal).
    local outcome = payload.outcome
    if outcome ~= "healed" and outcome ~= "full" and outcome ~= "blocked" then
      error("wish expiries name their landing outcome: " .. tostring(outcome), 0)
    end
    messageKey = "battle/narration/expire/wish-" .. outcome
  end
  if route.scope == "battler" then
    local target = payload.combatant
    assert(type(target) == "number", "battler expiries name their battler")
    target = target --[[@as integer]]
    local address = self._addressing[target]
    messageKey = messageKey .. "/" .. (address == "wild" and "wild" or address == "foe" and "foe" or "own")
    substitutions[1] = combatName(self, target)
    local move = route.move == "payload" and payload.move or route.move
    if move ~= nil then
      assert(type(move) == "string", "move-naming expiries carry their move")
      substitutions[2] = moveName(self, target, move --[[@as string]])
    end
    if key == "wish" and payload.outcome == "blocked" then
      substitutions[2] = moveName(self, target, "HEAL_BLOCK")
    end
    if route.count ~= nil then
      substitutions[2] = route.count
    end
  elseif route.scope == "side" then
    assert(type(payload.side) == "number", "side expiries name their side")
    messageKey = messageKey .. "/" .. (payload.side == 1 and "own" or "foe")
    if route.sideMove ~= nil then
      substitutions[1] = moveName(self, 0, route.sideMove)
    end
  end
  enqueueMessage(self, messageText(self, messageKey, substitutions), false, 30, true)
end

-- Standalone health costs. subscript_0097_CurseGhost drains the user
-- after its attack animation, then names user and cursed battler;
-- Healing Wish and Lunar Dance (subscript_0159/0261) zero the user's bar
-- before the announcement without a line of their own.
---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.healthCost(self, event)
  local presentation = event.presentation --[[@as table<string, unknown>]]
  local operation = presentation.operation --[[@as table<string, unknown>]]
  local user = (operation.subject --[[@as table<string, unknown>]]).combatant --[[@as integer]]
  enqueueCheckpointHealth(self, user, event)
  if operation.reason ~= "ghost-curse" then
    return
  end
  local cursed = (operation.cursed --[[@as table<string, unknown>]]).combatant --[[@as integer]]
  local function sideOf(combatant)
    local address = self._addressing[combatant]
    return address == "wild" and "wild" or address == "foe" and "foe" or "own"
  end
  local key = "battle/narration/curse-ghost/" .. sideOf(user) .. "/" .. sideOf(cursed)
  enqueueMessage(self, messageText(self, key, { combatName(self, user), combatName(self, cursed) }), false, 30, true)
end

-- subscript_0083_CheckDestinyBondGrudge: the took-down line names the
-- fainted user, then the attacker (msg 391-397 by both sides). UPDATE_HP
-- follows the print with no Wait, so the attacker's no-blink drain runs
-- while the line prints; the Wait behind UpdateHealthBar holds the
-- attacker's faint until both finish.
---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.destinyBond(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local fainted = payload.combatant
  local attacker = payload.target
  assert(type(fainted) == "number" and type(attacker) == "number", "Destiny Bond names both battlers")
  local function sideOf(combatant)
    local address = self._addressing[combatant]
    return address == "wild" and "wild" or address == "foe" and "foe" or "own"
  end
  local key = "battle/narration/destiny-bond/" .. sideOf(fainted) .. "/" .. sideOf(attacker)
  local message =
    enqueueMessage(self, messageText(self, key, { combatName(self, fainted), combatName(self, attacker) }), false)
  enqueueCheckpointHealth(self, attacker --[[@as integer]], event, message)
end

-- subscript_0083_CheckDestinyBondGrudge: msg 568-570 name the attacker
-- and the move Grudge emptied, then Wait and WaitButtonABTime 30.
---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.grudge(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local attacker = payload.target
  local move = payload.move
  assert(type(attacker) == "number" and type(move) == "string", "Grudge names the attacker and its emptied move")
  local address = self._addressing[attacker]
  local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
  enqueueMessage(
    self,
    messageText(self, "battle/narration/grudge/" .. side, {
      combatName(self, attacker --[[@as integer]]),
      moveName(self, attacker --[[@as integer]], move --[[@as string]]),
    }),
    false,
    30,
    true
  )
end

-- TryDisobedience subscripts 0254-0258 name only the player's defier, so
-- every line is unsided. DisobeyNothing picks its line by the drawn
-- variant; DisobeyHitSelf follows won't-obey with the sideless
-- confusion-hurt line before the bar drains.
Interrupts.DISOBEY_LINES = {
  asleep = "asleep",
  orders = "orders",
  nap = "nap",
  ["hit-self"] = "wont-obey",
  nothing = { [0] = "loafing", [1] = "wont-obey", [2] = "turned-away", [3] = "pretended" },
}

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.disobeyed(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local defier = payload.combatant
  assert(type(defier) == "number", "disobedience names its defier")
  local line = Interrupts.DISOBEY_LINES[payload.outcome]
  if type(line) == "table" then
    line = line[payload.variant]
  end
  if type(line) ~= "string" then
    error("unrepresentable disobedience: " .. tostring(payload.outcome), 0)
  end
  if payload.outcome ~= "hit-self" then
    enqueue(self, { kind = "wait", duration = 15, skippable = true })
  end
  local name = combatName(self, defier --[[@as integer]])
  enqueueMessage(self, messageText(self, "battle/narration/disobey/" .. line, { name }), false, 30, true)
  if payload.outcome == "hit-self" then
    enqueueMessage(self, messageText(self, "battle/narration/confusion-hurt", {}), false, 30, true)
    enqueueCheckpointHealth(self, defier --[[@as integer]], event)
  end
end

-- Safari bait, rock, and watch narration. The subscripts print the
-- throw line, wait for a button press, then a reaction line chosen by
-- tempData (the consumed draw's residue over ten): bait prints the
-- eating line on a non-zero residue and the busy-eating line on zero;
-- rock prints the angry line on non-zero and the beside-itself line on
-- zero. Watch prints only its line. Every line carries the subscripts'
-- WaitButtonABTime 30.
---@param self BattleTimeline
---@param actor integer acting combatant behind the safari action
---@return integer the opposing combatant
function Interrupts.safariFoeOf(self, actor)
  for _, id in ipairs(self._order) do
    local shown = self._battlers[id]
    if shown ~= nil and shown.side == 2 and id ~= actor then
      return id
    end
  end
  error("safari narration names its opposing battler", 0)
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
---@param projectileKey string semantic projectile identity behind the throw
---@param throwKey string narration key for the throw line
---@param reactionKey string narration key for the non-zero-residue reaction
---@param zeroReactionKey string narration key for the zero-residue reaction
function Interrupts.safariThrow(self, event, packet, projectileKey, throwKey, reactionKey, zeroReactionKey)
  local payload = event.payload --[[@as table<string, unknown>]]
  local actor = payload.combatant
  assert(type(actor) == "number", "safari throws name their thrower")
  local temp = payload.safariTemp
  assert(type(temp) == "number", "safari throws carry their consumed residue")
  local who = assert(self._playerName, "safari narration carries the player trainer name")
  local foe = Interrupts.safariFoeOf(self, actor --[[@as integer]])
  -- TAG_TRNAME_NICKNAME expands to the trainer name and the target
  -- nickname as separate parameters: the trainer throws, the foe is named.
  enqueueMessage(
    self,
    messageText(self, throwKey, {
      who,
      combatName(self, foe),
    }),
    false,
    30,
    true
  )
  -- subscript_0227/0228 between the lines: ThrowPokeball waits for its
  -- task, then each PlayBattleAnimation root drains before the residue
  -- reaction prints. The projectile art resolves through the staged
  -- collaborator at translation: missing art fails this admission with
  -- its semantic identity instead of silently narrating past it.
  local provider = self._safariProjectile
  assert(type(provider) == "function", "safari throws stage their projectile art through the timeline collaborator")
  local clips = provider(projectileKey)
  assert(
    type(clips) == "table"
      and type(clips.flight) == "table"
      and type(clips.landed) == "table"
      and type(clips.flight.frames) == "table"
      and #clips.flight.frames > 0
      and type(clips.landed.frames) == "table"
      and #clips.landed.frames > 0,
    "safari projectile " .. projectileKey .. " art is staged"
  )
  local requiresImages = {}
  for _, clip in ipairs({ clips.flight, clips.landed }) do
    assert(
      type(clip.playMode) == "string" and type(clip.loopStartFrameIdx) == "number",
      "safari projectile " .. projectileKey .. " clips retain their source playback mode"
    )
    for _, frame in ipairs(clip.frames) do
      assert(
        type(frame.drawableKey) == "string"
          and type(frame.durationTicks) == "number"
          and frame.durationTicks % 1 == 0
          and frame.durationTicks > 0,
        "safari projectile " .. projectileKey .. " cells carry source durations"
      )
      requiresImages[#requiresImages + 1] = frame.drawableKey
    end
  end
  enqueue(self, {
    kind = "safari-throw",
    projectileKey = projectileKey,
    combatant = actor,
    foe = foe,
    flight = clips.flight,
    landed = clips.landed,
    requiresImages = requiresImages,
  })
  enqueueNativeEffect(self, event, packet)
  enqueueMessage(
    self,
    messageText(self, temp ~= 0 and reactionKey or zeroReactionKey, { combatName(self, foe) }),
    false,
    30,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
function Interrupts.safariBait(self, event, packet)
  -- subscript_0227_SafariThrowBait: msg 852 (eating) on a non-zero
  -- residue, msg 853 (busy eating) on zero.
  Interrupts.safariThrow(
    self,
    event,
    packet,
    "bait",
    "battle/narration/safari-threw-bait",
    "battle/narration/safari-eating",
    "battle/narration/safari-busy-eating"
  )
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
function Interrupts.safariRock(self, event, packet)
  -- subscript_0228_SafariThrowBall: msg 854 throw, 855 (angry) on a
  -- non-zero residue, 856 (beside itself) on zero.
  Interrupts.safariThrow(
    self,
    event,
    packet,
    "mud",
    "battle/narration/safari-threw-mud",
    "battle/narration/safari-angry",
    "battle/narration/safari-beside-itself"
  )
end

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
function Interrupts.safariWatch(self, event)
  -- subscript_0229: msg 849, the foe watching carefully.
  local payload = event.payload --[[@as table<string, unknown>]]
  local actor = payload.combatant
  assert(type(actor) == "number", "safari watch names its watcher")
  enqueueMessage(
    self,
    messageText(self, "battle/narration/safari-watching", {
      combatName(self, actor --[[@as integer]]),
    }),
    false,
    30,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown>
local function translateYawnDrowsy(self, event)
  local payload = event.payload --[[@as table<string, unknown>]]
  local attacker = assert(explicitActor(event), "Yawn narration names its user")
  local target = payload.target
  if type(target) ~= "number" then
    target = explicitTarget(event)
  end
  assert(type(target) == "number", "Yawn narration names its target")
  local attackerAddress = self._addressing[attacker] or "own"
  local targetAddress = self._addressing[target] or "own"
  local attackerSide = attackerAddress == "wild" and "wild" or attackerAddress == "foe" and "foe" or "own"
  local targetSide = targetAddress == "wild" and "wild" or targetAddress == "foe" and "foe" or "own"
  local key = "battle/narration/yawn-drowsy/" .. attackerSide .. "/" .. targetSide
  enqueueMessage(
    self,
    messageText(self, key, { combatName(self, attacker), combatName(self, target) }),
    false,
    30,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown>
function Interrupts.focusPreparation(self, event)
  -- subscript_0232_TightenFocus prints msg 497 (TAG_NICKNAME) with a
  -- thirty-tick button wait after its preparation animation.
  local actor = assert(explicitActor(event), "focus preparation names its battler")
  enqueueMessage(
    self,
    messageText(self, "battle/narration/focus-preparation", { combatName(self, actor) }),
    false,
    30,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown>
function Interrupts.snatchOriginalAnnouncement(self, event)
  -- subscript_0146_Snatch opens with PrintAttackMessage for the
  -- original attacker and its move, held fifteen ticks, before the
  -- attacker identity is reassigned to the snatcher.
  local payload = event.payload --[[@as table<string, unknown>]]
  local originalAttacker = payload.originalAttacker
  assert(type(originalAttacker) == "number", "snatch interception names the original attacker")
  local originalMove = payload.originalMove
  assert(type(originalMove) == "string" and originalMove ~= "", "snatch interception names the original move")
  enqueueMessage(
    self,
    moveUseText(self, originalAttacker --[[@as integer]], originalMove --[[@as string]]),
    false,
    15,
    true
  )
end

---@param self BattleTimeline
---@param event table<string, unknown>
function Interrupts.snatchInterception(self, event)
  -- subscript_0146_Snatch prints msg 580 (TAG_NICKNAME_NICKNAME:
  -- snatcher, then the original attacker) with a thirty-tick button
  -- wait after the Snatch animation.
  local payload = event.payload --[[@as table<string, unknown>]]
  local snatcher = assert(explicitActor(event), "snatch interception names its snatcher")
  local originalAttacker = payload.originalAttacker
  assert(type(originalAttacker) == "number", "snatch interception names the original attacker")
  enqueueMessage(
    self,
    messageText(self, "battle/narration/snatch-interception", {
      combatName(self, snatcher),
      combatName(self, originalAttacker --[[@as integer]]),
    }),
    false,
    30,
    true
  )
end

local OTHER_TRANSLATORS = {
  blocked = Interrupts.blocked,
  ["health-cost"] = Interrupts.healthCost,
  critical = BattleTimeline._heldItemPumped,
  pp = BattleTimeline._heldItemPp,
  restored = BattleTimeline._heldItemRestored,
  accuracy = BattleTimeline._heldItemAccuracy,
  ["destiny-bond"] = Interrupts.destinyBond,
  grudge = Interrupts.grudge,
  disobeyed = Interrupts.disobeyed,
  -- Silent markers: a pivot's departure readiness plays its move root
  -- before the replacement (subscript_0114_BatonPass), Yawn's sleep
  -- narrates through its status event (BATTLE_SUBSCRIPT_FALL_ASLEEP), and
  -- a running Encore counts down without a line until it ends.
  ["switch-ready"] = translateSilent,
  ["focus-preparation"] = Interrupts.focusPreparation,
  ["snatch-interception"] = Interrupts.snatchInterception,
  expire = Interrupts.expire,
  flee = translateFlee,
  missed = translateMissed,
  ability = translateAbility,
  ["move-failed"] = translateMoveFailed,
  ["move-used"] = translateMoveUsed,
  status = translateStatus,
  cured = translateCured,
  stage = translateStage,
  healed = translateHealed,
  tick = translateTick,
  recoil = translateRecoil,
  drained = translateDrained,
  leveled = translateLeveled,
  item = translateItem,
  learn = translateLearn,
  declined = translateDeclined,
  -- Retail level-up forget-a-move beats (battle_command.c Task_GetExp):
  -- the wants/cant lines precede the forget question, the which-move
  -- line precedes the party menu, well-then precedes the give-up
  -- question, and the poof/forgot/and beats precede the learned line.
  -- Every printer-suffixed line carries the task's hundred-update
  -- auto-scroll wait like the learned and declined lines.
  wants_to_learn = moveOutcome("battle/narration/wants-to-learn", "combatant", "move"),
  cant_learn_more = translateCantLearnMore,
  which_move = translateWhichMove,
  well_then = translateWellThen,
  poof = translatePoof,
  forgot = moveOutcome("battle/narration/forgot-move", "combatant", "move"),
  and_dots = translateAndDots,
  charged = translateCharged,
  delayed = translateDelayed,
  protected = translateProtected,
  ["multi-hit"] = translateMultiHit,
  yawn = translateYawnDrowsy,
  avoided = translateAvoided,
  immune = translateImmune,
  transformed = translateTransformed,
  sketched = translateCopiedMove,
  mimicked = translateCopiedMove,
  identified = translateIdentified,
  aimed = translateAimed,
  switch = translateSwitch,
  ["status-gate"] = translateStatusGate,
  ["item-intent"] = translateIntent,
  ["switch-intent"] = translateIntent,
  ["substitute-broke"] = translateSubstituteBroke,
  acknowledge = translateSilent,
  -- Mechanics bookkeeping verdicts (drowsy sleep, gates, hazards,
  -- absorptions, self-damage costs, PP restoration): beside the
  -- canonical status, status-gate, tick, and move events that own
  -- every visible line, so the verdicts themselves stay silent.
  -- Blocked refusals, turn-end expiries, health costs, resist-berry
  -- weakening, and Jaboca/Rowap recoil are not in this group: they
  -- own their narration above (damaged stays silent off those two).
  redirected = translateSilent,
  hazard = translateSilent,
  absorb = translateSilent,
  damaged = BattleTimeline._berryRecoilDamaged,
  resisted = BattleTimeline._heldItemResisted,
  ["pp-restored"] = translateSilent,
  inflicted = translateSilent,
  confusion = translateSilent,
  join = translateJoin,
  throw = translateThrow,
  shake = translateShake,
  caught = translateCaught,
  broke_free = translateBrokeFree,
  strike = translateStrike,
  safari_throw_bait = Interrupts.safariBait,
  safari_throw_rock = Interrupts.safariRock,
  safari_watch = Interrupts.safariWatch,
}

---@param self BattleTimeline
---@param event table<string, unknown> sanitized kernel event under translation
---@param packet table<string, unknown> delivery carrying launch identity and event-time views
---@param narrated table<string, boolean>? attack keys already narrated in this delivery
local function translateOther(self, event, packet, narrated)
  local kind = event.kind --[[@as string]]
  if kind == "sleep-refusal" then
    -- Deferred FallAsleep refusals (subscript_0018) narrate from the
    -- residual trigger event without a move animation or attack name.
    local payload = event.payload --[[@as table<string, unknown>]]
    local target = payload.combatant
    assert(type(target) == "number", "deferred sleep refusal names its battler")
    local address = self._addressing[target] or "own"
    local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
    local name = combatName(self, target)
    local reason = payload.reason
    local key = nil
    local substitutions = { name }
    if reason == "already-asleep" then
      key = "battle/narration/already-asleep/" .. side
    elseif reason == "status-ability" then
      local ability = payload.ability
      assert(type(ability) == "string" and ability ~= "", "ability sleep refusals name their ability")
      key = "battle/narration/status-stayed-awake/" .. side
      substitutions[2] = abilityName(self, ability)
    elseif reason == "sleep-uproar-self" then
      key = "battle/narration/cant-sleep-uproar/" .. side
    elseif reason == "sleep-uproar-other" then
      key = "battle/narration/uproar-kept-awake/" .. side
    else
      error("unrepresentable deferred sleep refusal: " .. tostring(reason), 0)
    end
    enqueueMessage(self, messageText(self, key, substitutions), false, 30, true)
    return
  end
  if kind == "move-failed" then
    translateMoveFailed(self, event, narrated)
    return
  end
  if kind == "move-used" then
    -- The use event voices its attack announcement, which the batch
    -- grouping moves ahead of its action's execution moments.
    -- subscript_0076_AttackMessageAndAnimation prints the line, waits
    -- only for the link barrier, and starts the move animation, so the
    -- announcement carries no hold of its own. The visual drains from
    -- the ledgered request behind the same boundary: a hit sibling
    -- owns the action's visual, while a use without hits drains its
    -- own selected call. The announcement marks the batch narration
    -- set so the owning hit never voices it twice.
    translateMoveUsed(self, event, 0)
    if narrated ~= nil then
      local usePayload = event.payload --[[@as table<string, unknown>?]]
      local user = explicitActor(event)
      if user == nil and type(usePayload) == "table" and type(usePayload.user) == "number" then
        user = usePayload.user --[[@as integer]]
      end
      if user == nil then
        user = moveOwner(self, explicitMove(event))
      end
      narrated[BattlePresentationFlow.attackKey(user, explicitMove(event))] = true
    end
    enqueueNativeEffect(self, event, packet)
    -- The Disable application line (subscript_0071_Disabled) names the
    -- move the animation just took away, behind the drained visual.
    local presentation = event.presentation
    local operation = type(presentation) == "table" and presentation.operation or nil
    if type(operation) == "table" and operation.kind == "disable-applied" then
      local subject = (operation.subject --[[@as table<string, unknown>]]).combatant
      assert(type(subject) == "number", "disable applications name their battler")
      subject = subject --[[@as integer]]
      assert(type(operation.move) == "string", "disable applications name their disabled move")
      local address = self._addressing[subject] or "own"
      local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
      enqueueMessage(
        self,
        messageText(self, "battle/narration/blocked/disable/" .. side, {
          combatName(self, subject),
          moveName(self, subject, operation.move --[[@as string]]),
        }),
        false,
        30,
        true
      )
    end
    -- The Encore application line (subscript_0073_EncoreStart) names
    -- the encored battler behind the drained visual.
    if type(operation) == "table" and operation.kind == "encore-applied" then
      local subject = (operation.subject --[[@as table<string, unknown>]]).combatant
      assert(type(subject) == "number", "encore applications name their battler")
      subject = subject --[[@as integer]]
      assert(type(operation.move) == "string", "encore applications name their forced move")
      local address = self._addressing[subject] or "own"
      local side = address == "wild" and "wild" or address == "foe" and "foe" or "own"
      enqueueMessage(
        self,
        messageText(self, "battle/narration/encored/" .. side, { combatName(self, subject) }),
        false,
        30,
        true
      )
    end
    return
  end
  if kind == "transformed" then
    translateTransformed(self, event, packet)
    return
  end
  local presentation = event.presentation
  local operation = type(presentation) == "table" and presentation.operation or nil
  if kind == "ability" and type(operation) == "table" and operation.kind == "form-changed" then
    local payload = event.payload --[[@as table<string, unknown>]]
    local combatant = payload.combatant --[[@as integer]]
    local activation = operation.subject.activation --[[@as integer]]
    local appearance = assert(event.formChangeAppearance, "form changes carry their frozen event-time appearance")
    local portraitSelector = appearance.portraitSelector --[[@as string]]
    assert(type(portraitSelector) == "string" and portraitSelector ~= "", "form changes name their event-time portrait")
    assert(
      appearance.combatant == combatant and appearance.activation == activation,
      "form appearance matches its subject"
    )
    assert(appearance.form == payload.form, "form appearance matches its target form")

    local nativeCues = {} ---@type table<integer, table<string, unknown>>
    local requests = nil ---@type table<integer, table<string, unknown>>?
    if self._batchRequests ~= nil then
      requests = self._batchRequests[tostring(event.sequence) .. "\0" .. event.kind]
    end
    if self._effects ~= nil and requests ~= nil then
      for _, request in ipairs(requests) do
        if request.disposition == "admit" then
          local identity = request.identity --[[@as table<string, unknown>]]
          local callKey = tostring(event.actionId or event.sequence)
            .. "\0"
            .. tostring(event.kind)
            .. "\0"
            .. tostring(identity.ordinal)
            .. "\0"
            .. tostring(request.effectKey)
          if self._batchDrained == nil or self._batchDrained[callKey] ~= true then
            if self._batchDrained ~= nil then
              self._batchDrained[callKey] = true
            end
            nativeCues[#nativeCues + 1] = {
              kind = "native-effect",
              launchId = packet.launchId,
              packetId = packet.packetId,
              eventSequence = event.sequence,
              actionId = event.actionId,
              effectKey = request.effectKey,
              request = copyValue(request),
              event = event,
            }
          end
        end
      end
    end
    local substituteWrapped = operation.substitute == true and #nativeCues == 4
    assert(
      operation.substitute ~= true or #nativeCues == 0 or substituteWrapped,
      "a substituted form change freezes both complete source wrapper pairs"
    )
    assert(operation.substitute == true or #nativeCues == 0, "an ordinary form change selects no Substitute wrapper")
    if substituteWrapped then
      enqueue(self, nativeCues[1])
      enqueue(self, {
        kind = "form-sprite",
        combatant = combatant,
        activation = activation,
        checkpoint = "restore",
        duration = 1,
      })
      enqueue(self, nativeCues[2])
    end
    enqueue(self, {
      kind = "form-change",
      combatant = combatant,
      activation = activation,
      form = payload.form,
      portraitSelector = portraitSelector,
      requiresImage = "mon:" .. portraitSelector,
      substituteWrapped = substituteWrapped,
    })
    enqueueMessage(
      self,
      messageText(self, "battle/narration/form-change", { combatName(self, combatant) }),
      false,
      30,
      true
    )
    if substituteWrapped then
      enqueue(self, nativeCues[3])
      enqueue(self, {
        kind = "form-sprite",
        combatant = combatant,
        activation = activation,
        checkpoint = "refresh",
        duration = 1,
      })
      enqueue(self, nativeCues[4])
    end
    return
  end
  -- Frozen request anchors order each root around the narration and
  -- health work (BattlePresentationFlow stages): before-feedback-
  -- message and before-health roots drain ahead of the translator,
  -- every later stage drains behind it. Weather setters and stage
  -- changes ride the same split (their roots are before-stage), and
  -- Snow Warning's translator adds its distinct post-animation wait.
  -- Capture/safari throw translators order their own projectile,
  -- effect, and reaction cues internally and keep the single drain.
  if kind == "throw" or kind == "safari_throw_bait" or kind == "safari_throw_rock" then
    local translate = OTHER_TRANSLATORS[kind]
    assert(translate ~= nil, "throw events have a narration translator")
    translate(self, event, packet)
    enqueueNativeEffect(self, event, packet)
    return
  end
  if kind == "focus-preparation" or kind == "snatch-interception" then
    -- subscript 0232 plays its animation before printing its line,
    -- so the execution root drains ahead of the translator instead
    -- of behind it. subscript_0146 first announces the original
    -- attacker and move, then plays the Snatch animation, then
    -- prints the interception line.
    local translate = OTHER_TRANSLATORS[kind]
    assert(translate ~= nil, "preparation and interception moments have a narration translator")
    if kind == "snatch-interception" then
      Interrupts.snatchOriginalAnnouncement(self, event)
    end
    enqueueNativeEffect(self, event, packet)
    translate(self, event, packet, narrated)
    return
  end
  local function isBeforeStage(request)
    local anchor = request.anchor
    local stage = type(anchor) == "table" and anchor.stage or nil
    return stage == "before-feedback-message" or stage == "before-health"
  end
  enqueueNativeEffect(self, event, packet, isBeforeStage)
  local translate = OTHER_TRANSLATORS[kind]
  if translate == nil then
    error("unrepresentable effect: " .. kind, 0)
  end
  translate(self, event, packet, narrated)
  enqueueNativeEffect(self, event, packet, function(request)
    return not isBeforeStage(request)
  end)
end

-- Accepts one delivery packet in order: unseen identities translate
-- their events into cues behind the retained final facts; a repeated
-- identity is rejected without touching state. A completion naming an
-- entry token without actor identity is stale and never unblocks.
---@param packet table<string, unknown> detached delivery packet
---@param sourceMessages table<integer, string>? selected source text by event sequence
---@return boolean accepted
function BattleTimeline:present(packet, sourceMessages)
  assert(type(packet) == "table", "the cue player consumes delivery packets")
  local id = packet.packetId --[[@as integer]]
  assert(type(id) == "number" and id % 1 == 0 and id >= 1, "delivery packets carry a monotonic identity")
  if id <= self._lastPacketId then
    return false
  end
  local launch = type(packet.launchId) == "string" and packet.launchId or ""
  -- The ledger is per launch: a delivery naming a new launch without
  -- an opening reset still starts a new ledger instead of merging
  -- decisions across launches.
  if self._launchId == nil then
    self._launchId = launch
  elseif self._launchId ~= launch then
    self._launchId = launch
    self._ledger = {}
    self._drainedCalls = {}
    self._seen = {}
    self._sourceBindings = {}
    self._presentedSafariBalls = self:_viewBalls(packet.before)
    self._presentedSportBalls = self:_viewSportBalls(packet.before)
  end
  local events = {} ---@type table<integer, table<string, unknown>>
  if type(packet.events) == "table" then
    for _, event in
      ipairs(packet.events --[[@as table<integer, unknown>]])
    do
      if type(event) == "table" then
        if event.kind == "broke_free" then
          assert(
            type(event.sequence) == "number" and event.sequence % 1 == 0 and event.sequence >= 0,
            "capture outcomes carry an event sequence"
          )
        end
        local sourceText = sourceMessages ~= nil and sourceMessages[event.sequence] or nil
        if event.kind == "broke_free" then
          assert(type(sourceText) == "string", "capture outcomes require selected native source text")
        end
        if type(sourceText) == "string" then
          local detached = copyValue(event) --[[@as table<string, unknown>]]
          detached.sourceText = sourceText
          events[#events + 1] = detached
        else
          events[#events + 1] = event --[[@as table<string, unknown>]]
        end
      end
    end
  end
  for _, event in ipairs(events) do
    if event.kind == "acknowledge" then
      local payload = event.payload --[[@as table<string, unknown>?]]
      if type(payload) == "table" and type(payload.activation) == "number" and explicitActor(event) == nil then
        return false
      end
    end
  end
  -- Exactly-once across deliveries: an event already played under its
  -- launch identity never queues again, and a delivery carrying
  -- nothing new changes nothing. Emissions without a sequence predate
  -- identities and always play.
  local fresh = {} ---@type table<integer, table<string, unknown>>
  for _, event in ipairs(events) do
    local key = nil
    if type(event.sequence) == "number" and type(event.kind) == "string" then
      key = launch .. "\0" .. tostring(event.sequence) .. "\0" .. event.kind
    end
    if
      key == nil or self._seen[
        key --[[@as string]]
      ] ~= true
    then
      fresh[#fresh + 1] = event
    end
  end
  if #events > 0 and #fresh == 0 then
    return false
  end
  self._lastPacketId = id
  for _, event in ipairs(fresh) do
    if type(event.sequence) == "number" and type(event.kind) == "string" then
      self._seen[launch .. "\0" .. tostring(event.sequence) .. "\0" .. event.kind] = true
    end
  end
  indexFacts(self, packet.before)
  if type(packet.after) == "table" then
    self._latest = packet.after
  end
  indexFacts(self, packet.after)
  -- The request prepass selects every fresh event's frozen requests
  -- once and ledgers them, including omissions, before any cue
  -- enqueues. Only sequenced events carry a ledger identity;
  -- unsequenced emissions translate narration-only.
  local sequenced = {} ---@type table<integer, table<string, unknown>>
  for _, event in ipairs(fresh) do
    indexFacts(self, event.eventTime)
    if type(event.sequence) == "number" and event.sequence % 1 == 0 and event.sequence >= 1 then
      sequenced[#sequenced + 1] = event
    end
  end
  self._batchRequests = prepassRequests(self, packet, sequenced)
  self._batchDrained = {}
  -- Announcement-ahead grouping: within each action group the use
  -- event translates first, so its announcement leads the action's
  -- cue block. Grouping moves only the announcement; the visual
  -- drains from the ledgered request at its own event boundary, so
  -- an early use never steals its hit's occurrence. Grouping never
  -- crosses actions and never rewrites kernel event identities; only
  -- cue scheduling changes.
  local groups = {} ---@type table<integer, table<integer, table<string, unknown>>>
  local groupIndex = {} ---@type table<string, integer>
  for _, event in ipairs(fresh) do
    -- Action-less events (faint, exp) key by sequence in their own
    -- namespace: per-turn action ordinals and global sequences are
    -- both small integers early in a battle, and one shared key space
    -- would merge a faint into an earlier action's block.
    local action = event.actionId
    local groupKey
    if type(action) == "number" or type(action) == "string" then
      groupKey = launch .. "\0action\0" .. tostring(action)
    else
      groupKey = launch .. "\0sequence\0" .. tostring(event.sequence)
    end
    local slot = groupIndex[groupKey]
    if slot == nil then
      groups[#groups + 1] = {}
      slot = #groups
      groupIndex[groupKey] = slot
    end
    groups[slot][#groups[slot] + 1] = event
  end
  -- Pre-move gates (status-gate checks and confusion snap-outs) play
  -- before the move they gate, never after its announcement: retail runs
  -- CheckAttackerStatus before the attack message. Kernel emission can
  -- place the announcement first (move-used) and the gate second with
  -- the strike third, under separate action identities, so a lone gate
  -- group moves ahead of its own combatant's announcement group.
  local function gateCombatantOf(event)
    local payload = event.payload --[[@as table<string, unknown>?]]
    if type(payload) ~= "table" then
      return nil
    end
    if event.kind == "status-gate" then
      return type(payload.combatant) == "number" and payload.combatant or nil
    end
    if event.kind == "expire" and payload.key == "confusion" then
      return type(payload.combatant) == "number" and payload.combatant or nil
    end
    return nil
  end
  local function actorCombatantOf(event)
    local payload = event.payload --[[@as table<string, unknown>?]]
    if type(payload) == "table" then
      if type(payload.user) == "number" then
        return payload.user
      end
      if type(payload.combatant) == "number" then
        return payload.combatant
      end
    end
    local cause = event.cause --[[@as table<string, unknown>?]]
    if type(cause) == "table" and type(cause.combatant) == "number" then
      return cause.combatant
    end
    local actors = event.actors --[[@as table<integer, table<string, unknown>>?]]
    if type(actors) == "table" and type(actors[1]) == "table" then
      return actors[1].combatant
    end
    return nil
  end
  local TERMINAL_KINDS = { struck = true, missed = true, immune = true, ["move-failed"] = true, faint = true }
  local orderedGroups = {} ---@type table<integer, table<integer, table<string, unknown>>>
  for _, group in ipairs(groups) do
    local gateCombatant = nil
    local allGates = #group > 0
    for _, event in ipairs(group) do
      local gate = gateCombatantOf(event)
      if gate == nil or (gateCombatant ~= nil and gate ~= gateCombatant) then
        allGates = false
        break
      end
      gateCombatant = gate
    end
    local insertAt = #orderedGroups + 1
    if allGates and gateCombatant ~= nil then
      for back = #orderedGroups, 1, -1 do
        local prior = orderedGroups[back]
        local blocked = false
        local announcement = false
        for _, event in ipairs(prior) do
          if TERMINAL_KINDS[event.kind] == true and actorCombatantOf(event) == gateCombatant then
            blocked = true
            break
          end
          if event.kind == "move-used" and actorCombatantOf(event) == gateCombatant then
            announcement = true
          end
        end
        if blocked then
          break
        end
        if announcement then
          insertAt = back
          break
        end
      end
    end
    table.insert(orderedGroups, insertAt, group)
  end
  fresh = {}
  for _, group in ipairs(orderedGroups) do
    for _, event in ipairs(group) do
      if gateCombatantOf(event) ~= nil then
        fresh[#fresh + 1] = event
      end
    end
    for _, event in ipairs(group) do
      if event.kind == "move-used" then
        fresh[#fresh + 1] = event
      end
    end
    for _, event in ipairs(group) do
      if event.kind == "item" then
        fresh[#fresh + 1] = event
      end
    end
    for _, event in ipairs(group) do
      if event.kind ~= "move-used" and event.kind ~= "item" and gateCombatantOf(event) == nil then
        fresh[#fresh + 1] = event
      end
    end
  end
  -- One attack narrates once per delivery: the set lives
  -- only for this packet so later packets narrate their own attacks.
  local narrated = {} ---@type table<string, boolean>
  self._batchHitEffects = batchHitEffects(fresh)
  -- A spent safari ball presents at its throw boundary, never at
  -- packet admission: the before/after delta names the spend, and a
  -- zero-duration counter cue drains immediately before the throw
  -- event's first visible cue. Bait, mud, watch, and run packets
  -- carry no delta and queue nothing.
  local spendBalls = nil
  local beforeBalls = self:_viewBalls(packet.before)
  local afterBalls = self:_viewBalls(packet.after)
  if beforeBalls ~= nil and afterBalls ~= nil then
    local delta = beforeBalls - afterBalls
    assert(delta == 0 or delta == 1, "a safari action spends at most one ball")
    if delta == 1 then
      spendBalls = afterBalls
    end
  end
  local spendQueued = false
  local function queueSpend()
    if spendBalls ~= nil and spendQueued ~= true then
      enqueue(self, { kind = "safari-balls", balls = spendBalls })
      spendQueued = true
    end
  end
  -- The contest counter spends on the same throw boundary as the
  -- safari counter, through its own mode-exclusive cue.
  local sportBefore = self:_viewSportBalls(packet.before)
  local sportAfter = self:_viewSportBalls(packet.after)
  local sportSpend = nil
  if sportBefore ~= nil and sportAfter ~= nil then
    local sportDelta = sportBefore - sportAfter
    assert(sportDelta == 0 or sportDelta == 1, "a contest action spends at most one sport ball")
    if sportDelta == 1 then
      sportSpend = sportAfter
    end
  end
  local sportQueued = false
  local function queueSportSpend()
    if sportSpend ~= nil and sportQueued ~= true then
      enqueue(self, { kind = "sport-balls", balls = sportSpend })
      sportQueued = true
    end
  end
  for _, event in ipairs(fresh) do
    if type(event.kind) == "string" then
      local kind = event.kind --[[@as string]]
      if kind == "throw" then
        queueSpend()
        queueSportSpend()
      end
      if kind == "struck" then
        translateStruck(self, event, packet, narrated)
      elseif kind == "faint" then
        translateFaint(self, event)
      elseif kind == "exp" then
        translateExp(self, event, packet)
      elseif kind == "stats" then
        translateStats(self, event)
      else
        translateOther(self, event, packet, narrated)
      end
    end
  end
  queueSpend()
  queueSportSpend()
  -- A packet that spends nothing reconciles the presented contest
  -- counter to its after view, so a counter-only delivery still
  -- settles; spending packets move it only at the throw cue above.
  if sportSpend == nil and sportBefore ~= nil and sportAfter ~= nil then
    self._presentedSportBalls = sportAfter
  end
  self._batchRequests = nil
  self._batchDrained = nil
  self._batchHitEffects = nil
  -- Headless opening and terminal sequencing behind the same packet
  -- boundary: the screen already queued its introduction through its
  -- explicit entry, so a delivery that arrives after that entry never
  -- replays it here. Direct timeline drivers without the screen entry
  -- still receive the ordered native flow exactly once by identity.
  if type(packet.result) == "table" and self._flowIntroDone ~= true then
    queueResult(self, packet)
  elseif BattlePresentationFlow.isOpeningPacket(packet) and self._flowIntroDone ~= true then
    local opening = packet.after
    if type(opening) ~= "table" then
      opening = packet.before
    end
    if type(opening) == "table" then
      queueOpening(self, opening --[[@as table<string, unknown>]])
    end
  end
  return true
end

-- Queues the source opening: trainer slides run alongside the encounter
-- lead-in, battlers stay hidden until their send-out cues, and the staged
-- ball image holds the cue until its exact asset is ready.
---@param view table<string, unknown> detached opening dynamic view
---@param wild boolean true for a wild encounter, false for a trainer challenge
function BattleTimeline:intro(view, wild)
  assert(type(view) == "table", "the opening needs its view")
  indexFacts(self, view)
  self._presentedSafariBalls = self:_viewBalls(view)
  self._presentedSportBalls = self:_viewSportBalls(view)
  self._latest = view
  local foeName = nil
  local openingFoes = view.foes
  if type(openingFoes) == "table" then
    local firstFoe = openingFoes[1]
    if type(firstFoe) == "table" and type(firstFoe.name) == "string" then
      foeName = firstFoe.name --[[@as string]]
    end
  end
  assert(type(foeName) == "string", "opening foe view carries its display name")
  foeName = foeName --[[@as string]]
  -- The send-out names the actual active lead, never the first party
  -- slot: a benched fainted slot stays silent while the live lead
  -- walks out. Records that predate the active flag read as active,
  -- matching the previous first-slot opening; an opening with no
  -- active lead at all is impossible and fails loudly instead of
  -- hailing a guessed battler.
  local lead = nil
  if type(view.own) == "table" then
    for _, record in ipairs(view.own) do
      if type(record) == "table" and record.active ~= false then
        lead = record --[[@as table<string, unknown>]]
        break
      end
    end
  end
  assert(lead ~= nil, "the opening needs its active lead")
  local own = lead --[[@as table<string, unknown>]]
  -- subscript_0000_StartEncounter: the foe cries as its encounter slide
  -- settles, before the encounter line; the lead cries on its send-out
  -- after "Go!".
  self._foeHpMark = foeHealthAt(self, nil)
  local safari = self._presentedSafariBalls ~= nil
  local trainerSlides, trainerTracks = openingTrainerSlides(self, view, wild)
  local terrainSlides, terrainTracks = openingTerrainSlides()
  self._openingPresentation = {
    playerTrainerVisible = (not wild) or safari,
    foeTrainerVisible = not wild,
    terrainVisible = true,
    playerGaugeVisible = false,
    enemyGaugeVisible = false,
    trainerSlides = trainerSlides,
    terrainSlides = terrainSlides,
  }
  self._trainerSlideTracks = trainerTracks
  self._terrainSlideTracks = terrainTracks
  self._wildIntroTracks = {}
  self._throwRelease = nil
  self._encounterWild = wild
  -- PlayEncounterAnimation starts its task in the script's first tick on
  -- every encounter path.
  self._encounterAnimation =
    { elapsed = 0, phase = "init", secondStarted = false, secondActive = false, lateArmed = false }
  if self._encounterSource ~= nil then
    self._encounterPalette = BattleEncounterPalette.new({
      battleType = assert(
        self._encounterSource.restoreType,
        "staged encounter palettes carry their accepted native restore class"
      ),
      source = self._encounterSource,
    })
  else
    self._encounterPalette = nil
  end
  for _, battler in ipairs(self:battlers()) do
    local shown = self:_shown(battler.combatant --[[@as integer]])
    if shown ~= nil then
      shown.visible = false
      shown.hudVisible = false
    end
  end
  -- The trainer slides and throw animation run on the parallel opening
  -- track while the script counts its waits through them (subscript_0000
  -- never waits on them); the unsettled-throw guard in ball-throw covers
  -- any late settle, so the queue never holds here.
  if wild then
    -- Every active enemy foe slides in on its own entrance track (delay 28,
    -- 8 px/frame from x=-80 like Task_PokemonEncounter; solo at 192,
    -- doubles slots at 216/176 by the ball-target convention) and cries on
    -- arrival while WaitTime 122 runs. Both boxes slide back-to-back after
    -- the hold and the line prints once they arrive.
    local wildFoes = {}
    if type(openingFoes) == "table" then
      for _, foe in ipairs(openingFoes) do
        if type(foe) == "table" and foe.active ~= false and type(foe.combatant) == "number" then
          wildFoes[#wildFoes + 1] = foe
        end
      end
    end
    assert(#wildFoes >= 1, "wild openings carry at least one foe")
    assert(#wildFoes <= 2, "HGSS fields at most two wild foes")
    local wildNames = {}
    for foeIndex, wildFoe in ipairs(wildFoes) do
      local foeCombatant = wildFoe.combatant --[[@as integer]]
      if type(wildFoe.name) == "string" then
        wildNames[#wildNames + 1] = wildFoe.name
      end
      local shownFoe = self:_shown(foeCombatant)
      if shownFoe ~= nil then
        local targetX = 192
        if #wildFoes > 1 then
          targetX = foeIndex == 1 and 216 or 176
        end
        shownFoe.visible = true
        shownFoe.pictureXOffset = -80 - targetX
        shownFoe.paletteFade = { applied = true, targetColor = 0, intensity = 8 }
        self._wildIntroTracks[#self._wildIntroTracks + 1] = {
          combatant = foeCombatant,
          delay = 28,
          elapsed = 0,
          x = -80,
          targetX = targetX,
          speed = 8,
          arrived = false,
          fadeElapsed = 0,
        }
      end
    end
    enqueue(self, { kind = "wait", duration = 61 })
    -- The foe cries from the encounter task at its slide landing through
    -- the side-channel countdown (species cry delay included), never
    -- from this queue: Task_PokemonEncounter retires once the mon
    -- animation starts playing, while PlayMonAnimAndCry's delayed cry
    -- overlaps the box slide and the encounter line, so no script wait
    -- gates on the cry. WaitTime 122 runs from the script's first tick;
    -- HealthbarSlideInDelay slides the foe box in and the encounter line
    -- prints after that slide. Sound cues voice without consuming a
    -- source tick, so both halves hold their full waits to complete the
    -- 122-tick script hold.
    enqueue(self, { kind = "wait", duration = 61 })
    for _, wildFoe in ipairs(wildFoes) do
      enqueue(self, {
        kind = "hud-slide",
        combatant = wildFoe.combatant --[[@as integer]],
        direction = "in",
      })
    end
    if #wildNames > 1 then
      enqueueEncounterMessage(self, true, wildNames[1], wildNames[2])
    else
      enqueueEncounterMessage(self, true, foeName)
    end
  else
    -- Trainer path (subscript_0000 _118 order: foe send-out, then player).
    -- The recorded-battle order (_169: player first, then foe) is not
    -- modeled: the product stages no link or recorded launches, so every
    -- trainer intro follows the live-battle order.
    enqueue(self, { kind = "wait", duration = 96 })
    enqueueOpeningPresentation(self, { playerGaugeVisible = true, enemyGaugeVisible = true })
    enqueueEncounterMessage(self, false, foeName)
    enqueueOpeningPresentation(self, { enemyGaugeVisible = false })
    ---@param timeline BattleTimeline
    ---@return table<string, unknown>? first trainer semantic key and name from the current view
    local function firstTrainer(timeline)
      local trainers = type(timeline._latest) == "table" and timeline._latest.foeTrainers or nil
      local trainer = type(trainers) == "table" and trainers[1] or nil
      if type(trainer) == "table" then
        return trainer
      end
      return nil
    end
    local trainerValue = firstTrainer(self)
    assert(type(trainerValue) == "table", "trainer send-out carries its class and name")
    local foesValue = view.foes
    assert(type(foesValue) == "table", "trainer opening carries its lead foe")
    local foeIds = {}
    for _, foe in
      ipairs(foesValue --[[@as table<integer, table<string, unknown>>]])
    do
      if type(foe) == "table" and foe.active ~= false and type(foe.combatant) == "number" then
        foeIds[#foeIds + 1] = foe.combatant
      end
    end
    assert(#foeIds >= 1, "trainer openings send out an active foe")
    enqueueOpeningSendOutBatch(self, foeIds, 112, "foe", wild, view)
  end
  if not wild then
    enqueueOpeningPresentation(self, { playerGaugeVisible = false })
  end
  local ownIds = {
    own.combatant --[[@as integer]],
  }
  if type(view.own) == "table" then
    for _, partner in ipairs(view.own) do
      if
        type(partner) == "table"
        and partner.active ~= false
        and partner.combatant ~= own.combatant
        and type(partner.combatant) == "number"
      then
        ownIds[#ownIds + 1] = partner.combatant
      end
    end
  end
  if safari then
    -- subscript_0000 _215 (Safari): no player send-out exists. The
    -- encounter line prints, the player's own healthbar (the ball
    -- counter) slides in, and WaitButtonABTime 7 hands off to the
    -- battle background. The party lead stays off-stage for the whole
    -- launch; its record rides the session identity only.
    enqueue(self, {
      kind = "hud-slide",
      combatant = own.combatant --[[@as integer]],
      direction = "in",
    })
    enqueue(self, { kind = "wait", duration = 7, skippable = true })
  else
    enqueueOpeningSendOutBatch(self, ownIds, 96, "player", wild, view)
  end
  -- SetBattleBackground hands the intro terrain to the battle background
  -- once every send-out settled. The start gauges are freed there, and the
  -- command input re-enables the ball gauge on arrival, so the handoff
  -- publishes the command rows directly: the player row always, the enemy
  -- row only against trainers.
  -- Safari keeps its settled backpic through the handoff; only the
  -- intro terrain retires into the baked battle background.
  enqueueOpeningPresentation(self, {
    playerTrainerVisible = safari,
    foeTrainerVisible = false,
    terrainVisible = false,
    playerGaugeVisible = true,
    enemyGaugeVisible = not wild,
  })
  self._flowIntroDone = true
end

---@param cue table<string, unknown>
---@param isAvailable (fun(key: string): boolean)? image availability probe
---@return boolean true when the cue may tick under the available images
local function cueReady(cue, isAvailable)
  local key = cue.requiresImage
  if type(key) == "string" and isAvailable ~= nil and not isAvailable(key) then
    return false
  end
  local keys = cue.requiresImages --[[@as string[]?]]
  if keys ~= nil and isAvailable ~= nil then
    for _, required in ipairs(keys) do
      if not isAvailable(required) then
        return false
      end
    end
  end
  return true
end

-- Task_TrainerSlideIn: five pixels per tick toward the target, clamped
-- onto it on the arriving tick.
---@param slide table<string, unknown> public trainer slide under advancement
---@param track table<string, unknown> its source slide track
local function stepInterjectSlide(slide, track)
  local x = assert(type(slide.x) == "number" and slide.x, "trainer slide-ins carry a source x position")
  local nextX = x - 5
  if nextX <= track.exitTargetX then
    nextX = track.exitTargetX
    slide.phase = "intro-settle"
  end
  slide.x = nextX
end

-- One trainer exit step: five pixels per tick until the offscreen
-- target hides the sprite.
---@param presentation table<string, unknown> installed opening presentation
---@param slide table<string, unknown> public trainer slide under advancement
---@param track table<string, unknown> its source slide track
local function stepExitSlide(presentation, slide, track)
  local slides = presentation.trainerSlides --[[@as table<integer, table<string, unknown>>]]
  local x = assert(type(slide.x) == "number" and slide.x, "trainer exits carry a source x position")
  local nextX = x + track.exitDirection * 5
  if
    (track.exitDirection < 0 and nextX <= track.exitTargetX)
    or (track.exitDirection > 0 and nextX >= track.exitTargetX)
  then
    slide.x = track.exitTargetX
    slide.visible = false
    slide.phase = "intro-settle"
    -- The stage flag tracks its sprite: once no same-role sprite
    -- remains, the role reads hidden even while the closing
    -- opening-presentation cue (and its send-out reveal) still
    -- runs. The reveal always follows the exit by the poof tail,
    -- so readers that need post-reveal settling must wait for the
    -- reveal first instead of breaking on this earlier hide.
    local stillVisible = false
    for _, other in ipairs(slides) do
      stillVisible = stillVisible or (other.role == slide.role and other.visible == true)
    end
    if not stillVisible then
      presentation[slide.role == "player" and "playerTrainerVisible" or "foeTrainerVisible"] = false
    end
  else
    slide.x = nextX
  end
end

---@param self BattleTimeline
local function tickTrainerSlides(self)
  local presentation = self._openingPresentation
  if presentation == nil then
    return
  end
  local slides = presentation.trainerSlides --[[@as table<integer, table<string, unknown>>]]
  local flashElapsed = presentation.trainerFlashElapsed
  if type(flashElapsed) == "number" then
    flashElapsed = flashElapsed + 1
    if flashElapsed > 8 then
      presentation.trainerFlashElapsed = nil
      presentation.trainerFlashCoefficient = nil
    else
      presentation.trainerFlashElapsed = flashElapsed
      presentation.trainerFlashCoefficient = flashElapsed <= 4 and 16 - flashElapsed * 4 or (flashElapsed - 4) * 4
    end
  end
  for index, track in ipairs(self._trainerSlideTracks) do
    local slide = assert(slides[index], "trainer slide tracks stay aligned with their public states")
    if slide.visible == true then
      if track.animationActive == true then
        local frame = track.frames[track.frame + 1]
        assert(type(frame) == "table", "trainer animation frame indices resolve to staged source frames")
        local sequenceChanged = false
        if track.encounterWaiting == true and track.attributeFrame ~= track.frame then
          local userAttr = frame.userAttr --[[@as integer]]
          track.attributeFrame = track.frame
          if userAttr == 1 then
            presentation.trainerFlashElapsed = 0
            presentation.trainerFlashCoefficient = 16
          elseif userAttr == 0xFFF then
            track.encounterWaiting = false
            track.encounterComplete = true
          elseif userAttr >= 0x100 and userAttr < 0x200 then
            local animation = userAttr % 0x100
            if animation ~= 0 then
              selectTrainerSequence(self, slide, track, animation - 1)
              sequenceChanged = true
              track.encounterWaiting = false
              track.encounterComplete = true
            end
          end
        end
        if not sequenceChanged then
          -- Cell animations step at twice the source-tick rate.
          track.frameElapsed = track.frameElapsed + BattleTimeline.TRAINER_ANIM_RATE
          local frameDuration = frame.durationTicks --[[@as integer]]
          if frameDuration == 0 or track.frameElapsed >= frameDuration then
            track.frameElapsed = 0
            local animation = track.animation --[[@as table<string, unknown>]]
            local playMode = animation.playMode --[[@as string]]
            local skippedZeroFrames = 0
            repeat
              local loopStart = assert(animation.loopStartFrameIdx, "trainer sequences declare their loop start")
              local nextFrame = track.frame + track.frameDirection
              local completed = false
              if track.frameDirection > 0 and nextFrame >= #track.frames then
                if playMode == "forward_loop" then
                  nextFrame = loopStart
                elseif playMode == "forward" then
                  nextFrame = #track.frames - 1
                  completed = true
                elseif playMode == "reverse" or playMode == "reverse_loop" then
                  track.frameDirection = -1
                  nextFrame = #track.frames - 1
                else
                  error("unsupported source trainer play mode " .. tostring(playMode), 0)
                end
              elseif track.frameDirection < 0 and nextFrame < loopStart then
                if playMode == "reverse_loop" then
                  track.frameDirection = 1
                  nextFrame = loopStart
                elseif playMode == "reverse" then
                  nextFrame = math.max(0, loopStart - 1)
                  completed = true
                else
                  error("unsupported source trainer play mode " .. tostring(playMode), 0)
                end
              end
              if nextFrame == track.frame then
                if completed then
                  track.animationActive = false
                  track.encounterWaiting = false
                  track.encounterComplete = true
                elseif frameDuration == 0 then
                  skippedZeroFrames = skippedZeroFrames + 1
                  assert(
                    skippedZeroFrames < #track.frames,
                    "source trainer animations cannot cycle only zero-duration frames"
                  )
                else
                  break
                end
              end
              track.frame = nextFrame
              if completed then
                track.animationActive = false
                track.encounterWaiting = false
                track.encounterComplete = true
              end
              track.attributeFrame = nil
              local nextFrameRecord = assert(track.frames[nextFrame + 1], "next trainer frame is staged")
              if
                nextFrameRecord.durationTicks --[[@as integer]]
                > 0
              then
                break
              end
              skippedZeroFrames = skippedZeroFrames + 1
              assert(
                skippedZeroFrames < #track.frames,
                "source trainer animations cannot cycle only zero-duration frames"
              )
            until false
            slide.frame = track.frame
          end
        end
      end
      if slide.phase == "interject-slide" then
        stepInterjectSlide(slide, track)
      elseif slide.phase == "exit-slide" then
        stepExitSlide(presentation, slide, track)
      elseif slide.phase ~= "intro-settle" then
        if track.elapsed < track.delay then
          track.elapsed = track.elapsed + 1
        else
          local x = assert(type(slide.x) == "number" and slide.x, "trainer slides carry a source x position")
          local nextX = x + track.direction * track.speed
          if (track.direction < 0 and nextX <= track.targetX) or (track.direction > 0 and nextX >= track.targetX) then
            nextX = track.targetX
            slide.phase = "intro-settle"
            if slide.role == "foe" and track.sourceSequenceCount > 1 then
              selectTrainerSequence(self, slide, track, 1)
              track.encounterWaiting = true
              track.encounterComplete = false
            else
              track.encounterWaiting = false
              track.encounterComplete = true
            end
          else
            slide.phase = "intro-slide"
          end
          slide.x = nextX
          track.elapsed = track.elapsed + 1
          if track.throwPending == true then
            track.throwPending = false
            track.exitDirection = -1
            track.exitTargetX = -40
            slide.phase = "exit-slide"
            selectTrainerSequence(self, slide, track, 1)
          end
        end
      end
    end
  end
end

---@param self BattleTimeline
local function tickTerrainSlides(self)
  local presentation = self._openingPresentation
  if presentation == nil then
    return
  end
  local slides = presentation.terrainSlides --[[@as table<integer, table<string, unknown>>]]
  for index, track in ipairs(self._terrainSlideTracks) do
    local slide = assert(slides[index], "terrain slide tracks stay aligned with their published positions")
    if slide.visible == true and slide.phase ~= "intro-settle" then
      if track.elapsed < track.delay then
        track.elapsed = track.elapsed + 1
      else
        local x = assert(type(slide.x) == "number" and slide.x, "terrain slides carry source x positions")
        local nextX = x + track.direction * track.speed
        if (track.direction < 0 and nextX <= track.targetX) or (track.direction > 0 and nextX >= track.targetX) then
          nextX = track.targetX
          slide.phase = "intro-settle"
        else
          slide.phase = "intro-slide"
        end
        slide.x = nextX
        track.elapsed = track.elapsed + 1
      end
    end
  end
end

---@param self BattleTimeline
local function tickWildIntro(self)
  for _, track in ipairs(self._wildIntroTracks) do
    local shown = self:_shown(track.combatant)
    assert(shown ~= nil, "the wild intro track keeps its foe installed")
    -- Side-channel cry countdown runs first so the arrival tick only
    -- arms it: the cry voices cryDelay ticks after the slide lands.
    if track.cryLeft ~= nil then
      if track.cryLeft > 0 then
        track.cryLeft = track.cryLeft - 1
      end
      if track.cryLeft == 0 then
        track.cryLeft = nil
        local species, form = speciesOf(self, track.combatant)
        if type(species) == "string" and species ~= "" then
          local cry = cryCue(species, form, true)
          cry.trackVoice = true
          emitSound(self, cry)
        end
      end
    end
    if not track.arrived then
      if track.elapsed < track.delay then
        track.elapsed = track.elapsed + 1
      else
        track.x = math.min(track.x + track.speed, track.targetX)
        shown.pictureXOffset = track.x - track.targetX
        if track.x == track.targetX then
          track.arrived = true
          track.fadeElapsed = 0
          -- BattleControllerOpponent_PlayMonAnimAndCry at the encounter
          -- slide landing: restart the animation alongside the delayed
          -- cry. Scene Off plays no animation but keeps the delayed cry.
          if self._battleScene ~= false then
            shown.pictureAnimSeq = (type(shown.pictureAnimSeq) == "number" and shown.pictureAnimSeq or 0) + 1
          end
          local facts = motionFactsFor(self, track.combatant)
          local cryDelay = facts ~= nil and facts.cryDelay or 0
          if cryDelay == 0 then
            cryDelay = 8
          end
          track.cryLeft = cryDelay
        end
      end
    elseif track.fadeElapsed < 8 then
      track.fadeElapsed = track.fadeElapsed + 1
      shown.paletteFade = {
        applied = true,
        targetColor = 0,
        intensity = 8 - track.fadeElapsed,
      }
      -- The ground stays up through every send-out: SetBattleBackground
      -- hands it to the battle background with the closing handoff cue.
    end
  end
end

-- Task_PlayEncounterAnimation: its frame counter voices PASA2 on frame 1
-- and PASA3 on frame 23, starts the first emitter set on frame 1 and the
-- second on frame 20, fades the main screen toward the background color
-- from frame 10 (sixteen steps up, restored from frame 28), arms the late
-- main background bank fade on frame 50, and ends only after the second
-- emitter system retires. The lower screen runs its gray ramp (one level
-- per frame from frame 10) before revealing it from white from frame 28.
local ENCOUNTER_FADE_STEPS = 16
local ENCOUNTER_FADE_START = 10
local ENCOUNTER_RESTORE = 28
local ENCOUNTER_SETTLE_SOUND = 23
local ENCOUNTER_LATE_FADE = 50

---@param self BattleTimeline
local function tickEncounterAnimation(self)
  local track = self._encounterAnimation
  local presentation = self._openingPresentation
  if track == nil or presentation == nil then
    return
  end
  -- The task ends only after the second emitter system retires: the
  -- owning screen reports its started/active status after stepping both
  -- systems, so this transition observes the previous tick's retirement.
  -- A second system that never started is not complete.
  if track.phase == "wait" and track.secondStarted and not track.secondActive then
    presentation.encounterFrame = nil
    presentation.encounterFlash = nil
    presentation.encounterLower = nil
    -- The retired palette snapshot must not linger: settled draws
    -- sample the scene without a source fade, so a stale snapshot
    -- would ride the scene sampler past the task it describes.
    presentation.encounterPalette = nil
    self._encounterAnimation = nil
    return
  end
  local frame = track.elapsed + 1
  track.elapsed = frame
  if frame == 1 then
    track.phase = "fade"
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.encounterStart))
  elseif frame == ENCOUNTER_SETTLE_SOUND then
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.encounterSettle))
  end
  presentation.encounterFrame = frame
  if self._encounterPalette ~= nil then
    self._encounterPalette:tick(frame)
  end
  -- The source reissues this fade every tick from frame 50 on, but
  -- PaletteData_BeginPaletteFade ignores buffers already in its selected
  -- set, so arming once is identical: the fade runs exactly once either way.
  if frame == ENCOUNTER_LATE_FADE and not track.lateArmed then
    track.lateArmed = true
    track.phase = "wait"
    if self._encounterPalette ~= nil then
      self._encounterPalette:beginLateFade()
    end
  end
  if self._encounterPalette ~= nil then
    presentation.encounterPalette = self._encounterPalette:snapshot()
  end
  if frame < ENCOUNTER_FADE_START then
    presentation.encounterLower = { level = 0 }
    return
  end
  if frame < ENCOUNTER_RESTORE then
    local step = math.min(ENCOUNTER_FADE_STEPS, 2 * (frame - ENCOUNTER_FADE_START))
    presentation.encounterFlash = {
      color = self._encounterFadeColor,
      coefficient = step,
      mainBgMask = BattleEncounterPalette.MAIN_BG_MASK,
      mainObjMask = BattleEncounterPalette.MAIN_OBJ_MASK,
    }
    presentation.encounterLower = { level = math.min(ENCOUNTER_FADE_STEPS, frame - ENCOUNTER_FADE_START + 1) }
    return
  end
  local remaining = math.max(0, ENCOUNTER_FADE_STEPS - 2 * (frame - ENCOUNTER_RESTORE))
  -- Once the late bank operation arms, the main-fade metadata retires:
  -- the frame-50 bank-10/11 operation is published only through the
  -- palette snapshot, so its late mask is never shadowed by the main mask.
  if track.lateArmed then
    presentation.encounterFlash = nil
  else
    presentation.encounterFlash = {
      color = self._encounterFadeColor,
      coefficient = remaining,
      mainBgMask = BattleEncounterPalette.MAIN_BG_MASK,
      mainObjMask = BattleEncounterPalette.MAIN_OBJ_MASK,
    }
  end
  presentation.encounterLower = { whiteCoefficient = remaining }
end

-- Advances armed send-out cries by one accepted source tick: each
-- voices once its species delay elapses, independent of the reveal cue
-- that armed it, like the scheduled source cry.
---@param self BattleTimeline
local function tickPendingCries(self)
  for index = #self._pendingCries, 1, -1 do
    local pending = self._pendingCries[index]
    if pending.left > 0 then
      pending.left = pending.left - 1
    end
    if pending.left == 0 then
      table.remove(self._pendingCries, index)
      emitSound(self, pending.cry)
    end
  end
end

---@param self BattleTimeline
local function tickOpeningTracks(self)
  tickTerrainSlides(self)
  tickWildIntro(self)
  tickEncounterAnimation(self)
  tickPendingCries(self)
end

---@param self BattleTimeline
---@param cue table<string, unknown> native-effect cue under advancement
---@return boolean finished true only after the player occurrence actually completed
local function pollNativeEffect(self, cue)
  local handle = cue.handle
  if handle == nil then
    -- The collaborator refused admission: the owning screen already
    -- latched its failure with provenance, so this cue holds instead
    -- of settling silently or replaying generic voices.
    return false
  end
  local effects = self._effects
  if type(effects) ~= "table" then
    error(
      "native effect "
        .. tostring(cue.effectKey)
        .. " for launch "
        .. tostring(cue.launchId)
        .. " polls without its animation collaborator",
      0
    )
  end
  local poller = effects.status
  if type(poller) ~= "function" then
    error(
      "native effect "
        .. tostring(cue.effectKey)
        .. " for launch "
        .. tostring(cue.launchId)
        .. " polls without an animation status query",
      0
    )
  end
  local ok, phase = pcall(poller, handle)
  if not ok then
    error(
      "native effect "
        .. tostring(cue.effectKey)
        .. " for launch "
        .. tostring(cue.launchId)
        .. " status query failed: "
        .. tostring(phase),
      0
    )
  end
  if phase == "complete" then
    -- Only this consumption point releases the occurrence, after the
    -- player advanced it to completion: the collaborator drops its
    -- track and terminal record before the cue leaves the queue, so a
    -- later poll never aliases a reused identity. Collaborators without
    -- a release hook predate it and keep the legacy completion.
    local retirer = type(self._effects) == "table" and self._effects.retire or nil
    if type(retirer) == "function" then
      local okRetire, retired = pcall(retirer, handle)
      if not okRetire then
        error(
          "native effect "
            .. tostring(cue.effectKey)
            .. " for launch "
            .. tostring(cue.launchId)
            .. " retirement failed: "
            .. tostring(retired),
          0
        )
      end
      if retired ~= true then
        error(
          "native effect "
            .. tostring(cue.effectKey)
            .. " for launch "
            .. tostring(cue.launchId)
            .. " refuses retirement; the occurrence never completed",
          0
        )
      end
    end
    return true
  end
  if phase == "failed" and cue.failureNoted ~= true then
    cue.failureNoted = true
    self._diagnostics[#self._diagnostics + 1] = "native effect "
      .. tostring(cue.effectKey)
      .. " for launch "
      .. tostring(cue.launchId)
      .. " failed; the owning screen reports with provenance"
  end
  return false
end

---@param self BattleTimeline
---@param cue table<string, unknown> cue consuming its first tick
local function startCue(self, cue)
  cue.started = true
  if cue.kind == "form-change" then
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown == nil or shown.activation ~= cue.activation then
      releaseStaleFormOwner(self, cue)
      return
    end
    local combatant = cue.combatant --[[@as integer]]
    local owner = self._formChangeOwners[combatant]
    if cue.substituteWrapped == true and owner ~= nil and owner.activation == cue.activation then
      cue.formChangeSerial = owner.serial
    else
      self._formChangeSerial = self._formChangeSerial + 1
      cue.formChangeSerial = self._formChangeSerial
      self._formChangeOwners[combatant] = {
        serial = cue.formChangeSerial,
        activation = cue.activation,
      }
    end
    shown.mosaicSize = 0
    if shown.substitute == true then
      shown.formChangePicture = true
    end
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.formChangeStart))
  elseif cue.kind == "form-sprite" then
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown == nil or shown.activation ~= cue.activation then
      releaseStaleFormOwner(self, cue)
      return
    end
    local combatant = cue.combatant --[[@as integer]]
    if cue.checkpoint == "restore" then
      self._formChangeSerial = self._formChangeSerial + 1
      self._formChangeOwners[combatant] = {
        serial = self._formChangeSerial,
        activation = cue.activation,
      }
      shown.formChangePicture = true
    else
      local owner = self._formChangeOwners[combatant]
      if owner ~= nil and owner.activation == cue.activation then
        self._formChangeOwners[combatant] = nil
      end
      shown.formChangePicture = nil
      shown.mosaicSize = nil
    end
  elseif cue.kind == "opening-presentation" then
    local changes = cue.changes --[[@as table<string, boolean>]]
    local state = assert(self._openingPresentation, "opening stages follow an installed opening")
    for key, value in pairs(changes) do
      assert(type(state[key]) == "boolean", "opening stages update known visibility fields")
      state[key] = value
      if key == "playerTrainerVisible" or key == "foeTrainerVisible" then
        local role = key == "playerTrainerVisible" and "player" or "foe"
        local slides = state.trainerSlides --[[@as table<integer, table<string, unknown>>]]
        for _, slide in ipairs(slides) do
          if slide.role == role then
            slide.visible = value
          end
        end
      elseif key == "terrainVisible" then
        local slides = state.terrainSlides --[[@as table<integer, table<string, unknown>>]]
        for _, slide in ipairs(slides) do
          slide.visible = value
        end
      end
    end
    -- SetBattleBackground hands the intro terrain to the battle
    -- background once both trainers leave: the ground the encounter
    -- slid in on stays up through every send-out. Safari retires the
    -- terrain at the same handoff while its backpic stays.
    if state.playerTrainerVisible == false and state.foeTrainerVisible == false then
      state.terrainVisible = false
      for _, slide in
        ipairs(state.terrainSlides --[[@as table<integer, table<string, unknown>>]])
      do
        slide.visible = false
      end
    end
  elseif cue.kind == "ball-throw" then
    local state = assert(self._openingPresentation, "opening ball throws follow an installed opening")
    local trainerTracks = self._trainerSlideTracks
    local slides = state.trainerSlides --[[@as table<integer, table<string, unknown>>]]
    -- BallThrow runs Task_PokemonSendOut/ThrowPokeball's own ball in mode
    -- 0 (RunThrowArc with the apex hold and the in-arc open) while the
    -- trainer's own windup throw runs the capture state machine (mode 3),
    -- whose kind-15 ball reports opened as the arc completes. The source
    -- kind behind a trainerless throw selects whether the palette blends
    -- during flight or where the opening animation reaches its open cell.
    local modeZero = cue.trainerless == true or cue.arcOnly == true
    cue.modeZero = modeZero
    local function resolveBall()
      local ballKey = assert(cue.selector:match("^ball:([%w_]+)$"), "thrown balls name their staged ball key") --[[@as string]]
      cue.ballKey = ballKey
      cue.opening = self._ballOpening ~= nil and self._ballOpening(ballKey) or nil
      cue.throwFrames = self._ballThrow ~= nil and self._ballThrow(ballKey) or nil
      local ballKind = ballKindOf(self, cue.combatant --[[@as integer]], cue.appearance)
      cue.ballKind = ballKind
      cue.flashing = ballFlashes(ballKind)
      if cue.flashing then
        cue.openEventTick = BattleTimeline.BALL_FLASHING_OPEN_TICKS
        cue.openEndTick = BattleTimeline.BALL_FLASHING_OPEN_TICKS
        cue.openingStyle = modeZero and nil or "durations"
      elseif modeZero then
        cue.openEventTick = BattleTimeline.BALL_OPEN_SETUP_TICKS + BattleTimeline.BALL_OPEN_FLASH_TICKS
        cue.openEndTick = BattleTimeline.THROW_OPEN_TICKS
        cue.openingStyle = "forced"
      else
        cue.openEventTick = BattleTimeline.BALL_OPEN_SETUP_TICKS + BattleTimeline.BALL_OPEN_FLASH_TICKS
        cue.openEndTick = BattleTimeline.THROW_OPEN_TICKS
        cue.openingStyle = "durations"
      end
      return ballKey
    end
    if cue.trainerless == true then
      local ballKey = resolveBall()
      -- Mid-battle send-out: no trainer on screen, so the ball starts at
      -- its staged spot and arcs (player) or opens in place (foe).
      cue.phase = "arc"
      cue.arcElapsed = 0
      cue.startX = assert(type(cue.fromX) == "number" and cue.fromX, "trainerless throws carry their start")
      cue.startY = assert(type(cue.fromY) == "number" and cue.fromY, "trainerless throws carry their start")
      cue.motionTicks = BattleTimeline.THROW_ARC_MOTION_TICKS
      cue.arcHeight = BattleTimeline.THROW_ARC_HEIGHT
      state.ballThrow = {
        selector = cue.selector,
        combatant = cue.combatant,
        x = cue.startX,
        y = cue.startY,
        drawableKey = ballCellKey(ballKey, 0),
        rotation = 0,
        visible = true,
      }
      if cue.openOnly == true then
        -- The foe ball opens where it already sits: its twelve arc frames
        -- hold the sprite still with no spin before the open steps run.
        cue.motionTicks = BattleTimeline.BALL_IN_PLACE_ARC_TICKS
        cue.arcTicks = BattleTimeline.BALL_IN_PLACE_ARC_TICKS
        cue.arcHeight = 0
        cue.spin = false
      elseif cue.flashing then
        -- The flashing kinds start their blend four frames before the
        -- held arc lands, while the ball is still in flight.
        cue.flashStartArcTick = (cue.arcTicks or BattleTimeline.THROW_ARC_TICKS) - BattleTimeline.BALL_FLASH_LEAD_TICKS
      end
      return
    end
    -- Windup tracks the trainer's throw animation and releases on its
    -- fourth frame (Task_ThrowPokeball); the arc-only doubles partner
    -- skips straight to the flight from the stashed release point.
    cue.phase = "windup"
    cue.advances = 0
    cue.seenAnim = nil
    cue.lastFrame = nil
    cue.motionTicks = BattleTimeline.THROW_ARC_MOTION_TICKS
    cue.arcHeight = BattleTimeline.THROW_ARC_HEIGHT
    for index, slide in ipairs(slides) do
      local track = assert(trainerTracks[index], "trainer slides retain their source animation tracks")
      if slide.selector == cue.trainerSelector then
        if cue.arcOnly == true then
          -- Doubles partner: the trainer already left with the first ball,
          -- so the arc starts at once from its stashed release point.
          cue.phase = "arc"
          cue.arcElapsed = 0
          local release = self._throwRelease
          if release ~= nil then
            cue.startX, cue.startY = release.x, release.y
          else
            cue.startX = cue.targetX
            cue.startY = cue.targetY
          end
        elseif slide.phase == "intro-settle" and slide.x == track.targetX then
          track.exitDirection = -1
          track.exitTargetX = -40
          slide.phase = "exit-slide"
          selectTrainerSequence(self, slide, track, 1)
        else
          track.throwPending = true
        end
      end
    end
    if cue.noBall == true then
      -- The follower slides in with no ball behind it: the cue only walks
      -- the trainer off, publishing no ball sprite.
      return
    end
    local ballKey = resolveBall()
    if cue.flashing then
      -- The doubles partner's own ball runs the same in-arc blend from
      -- its stashed release point.
      cue.flashStartArcTick = (cue.arcTicks or BattleTimeline.THROW_ARC_TICKS) - BattleTimeline.BALL_FLASH_LEAD_TICKS
    end
    -- Arc targets ride the cue from enqueue (per side type); the cue
    -- start never re-derives them.
    assert(
      type(cue.targetX) == "number" and type(cue.targetY) == "number",
      "player throws carry their staged arc target"
    )
    state.ballThrow = {
      selector = cue.selector,
      combatant = cue.combatant,
      x = 0,
      y = 0,
      drawableKey = ballCellKey(ballKey, 0),
      rotation = 0,
      trainerSelector = cue.trainerSelector,
      throwOffsets = cue.throwOffsets,
      visible = false,
    }
  elseif cue.kind == "trainer-exit" then
    local state = assert(self._openingPresentation, "trainer exits follow an installed opening")
    for index, slide in
      ipairs(state.trainerSlides --[[@as table<integer, table<string, unknown>>]])
    do
      local track = assert(self._trainerSlideTracks[index], "trainer slides retain their source animation tracks")
      if slide.role == cue.role and track.participant == cue.participant then
        track.exitDirection = 1
        track.exitTargetX = 296
        slide.phase = "exit-slide"
      end
    end
    local ballKey = assert(cue.selector:match("^ball:([%w_]+)$"), "thrown balls name their staged ball key") --[[@as string]]
    cue.ballKey = ballKey
    cue.opening = self._ballOpening ~= nil and self._ballOpening(ballKey) or nil
    cue.modeZero = true
    cue.flashing = false
    cue.openingStyle = "forced"
    cue.openEventTick = BattleTimeline.BALL_OPEN_SETUP_TICKS + BattleTimeline.BALL_OPEN_FLASH_TICKS
    cue.openEndTick = BattleTimeline.THROW_OPEN_TICKS
  elseif cue.kind == "trainer-slide" then
    local state = assert(self._openingPresentation, "trainer slides follow an installed opening")
    local slide = assert(state.trainerSlides[cue.slideIndex], "trainer slides move an opening trainer")
    local track = assert(self._trainerSlideTracks[cue.slideIndex], "trainer slides retain their source tracks")
    if cue.direction == "in" then
      -- OpponentData_TrainerSlideIn creates the trainer pic sprite at
      -- gBattlerPokepicPositions[1][enemy] animating its first sequence;
      -- Task_TrainerSlideIn moves it on the creating frame toward
      -- gBattlerSlideInTargetX[enemy][SOLO_ENEMY].
      selectTrainerSequence(self, slide, track, 0)
      track.encounterWaiting = false
      slide.x = 336
      slide.y = 50
      slide.visible = true
      slide.drawRequired = true
      slide.phase = "interject-slide"
      track.exitTargetX = 224
      state.foeTrainerVisible = true
      stepInterjectSlide(slide, track)
    else
      -- Task_TrainerSlideOut walks the enemy trainer off to the right.
      track.exitDirection = 1
      track.exitTargetX = 296
      slide.phase = "exit-slide"
      stepExitSlide(state, slide, track)
    end
  elseif cue.kind == "ball-flight" then
    local state = self._openingPresentation
    if state ~= nil then
      local ballKey = assert(cue.selector:match("^ball:([%w_]+)$"), "thrown balls name their staged ball key") --[[@as string]]
      cue.ballKey = ballKey
      cue.throwFrames = self._ballThrow ~= nil and self._ballThrow(ballKey) or nil
      -- The closed-ball drop (spin == false) moves the existing closed
      -- ball with no new throw playback; only spinning flights replay
      -- the airborne cells.
      cue.throwAnimated = cue.spin ~= false
      local existing = state.ballThrow
      if cue.spin == false and type(existing) == "table" and existing.selector == cue.selector then
        existing.x = cue.startX
        existing.y = cue.startY
        existing.rotation = 0
        existing.visible = true
        if type(existing.drawableKey) ~= "string" then
          existing.drawableKey = ballCellKey(ballKey, 0)
        end
      else
        state.ballThrow = {
          selector = cue.selector,
          x = cue.startX,
          y = cue.startY,
          drawableKey = ballCellKey(ballKey, 0),
          rotation = 0,
          visible = true,
        }
      end
    end
  elseif cue.kind == "ball-particles" then
    -- Mode-5 recall defers its generic burst to the frame-2 edge:
    -- the ball actor stages here on frame 0, but the particle effect
    -- starts only when the recall occurrence reaches tick 5 alongside
    -- the withdraw, matching BallThrow_OpenInPlace creating/starting
    -- the burst after forcing frame 2. Ordinary bursts start at once.
    local isRecall = cue.recall == true and cue.effect == "generic-burst" and type(cue.ballKey) == "string"
    if not isRecall then
      self._ballParticleStarts[#self._ballParticleStarts + 1] = {
        effect = cue.effect,
        ballKey = cue.ballKey,
        battlerType = cue.battlerType,
        x = cue.x,
        y = cue.y,
      }
    end
    if cue.effect == "generic-burst" and type(cue.ballKey) == "string" then
      -- Mode-5 recall stages its ball actor in place on frame 0: the
      -- actor advances through 0, 2, then 2/1/0 in six-frame holds
      -- across the withdraw and the idle join, retiring in
      -- ball-recall-end before the HUD slides.
      CaptureActor.ensureStage(self)
      local stage = self._openingPresentation
      if stage ~= nil then
        local key = cue.ballKey --[[@as string]]
        local recallOpening = cue.opening
        local cell = ballCellKey(key, 0)
        if type(recallOpening) == "table" then
          cell = CaptureActor.cellForFrameIndex({ opening = recallOpening }, key, 0)
        end
        local ball = {
          selector = "ball:" .. key,
          x = cue.x,
          y = cue.y,
          drawableKey = cell,
          rotation = 0,
          visible = true,
        }
        if isRecall then
          -- Each recalled battler opens its own ball actor, so enemy
          -- recalls issued together run side by side.
          stage.recallBalls = stage.recallBalls or {}
          stage.recallBalls[cue.combatant] = ball
        else
          stage.ballThrow = ball
        end
      end
      if isRecall and type(cue.combatant) == "number" then
        self._recallOpens[cue.combatant] = {
          combatant = cue.combatant,
          ballKey = cue.ballKey,
          opening = cue.opening,
          x = cue.x,
          y = cue.y,
          tick = 1,
          burstStarted = false,
          animDone = false,
        }
      end
    end
  elseif cue.kind == "ball-shake" then
    -- The wobble animates the resting closed ball in place (native
    -- CaptureStateShake changes position/rotation on the same actor).
    -- It inherits the closed resting cell the bounce left; only a
    -- missing actor stages the gated throw cell at the cue position.
    CaptureActor.ensureStage(self)
    local state = self._openingPresentation
    if state ~= nil then
      local ballKey = assert(type(cue.ballKey) == "string" and cue.ballKey, "capture shakes name their staged ball key") --[[@as string]]
      local ball = state.ballThrow
      if ball == nil then
        ball = {
          selector = cue.selector,
          x = cue.x or 0,
          y = cue.y or 0,
          drawableKey = ballCellKey(ballKey, 0),
          rotation = 0,
          visible = true,
        }
        state.ballThrow = ball
      end
      ball.visible = true
      if type(ball.drawableKey) ~= "string" then
        ball.drawableKey = ballCellKey(ballKey, 0)
      end
    end
  elseif cue.kind == "sound" then
    emitSound(self, cue.cue --[[@as table<string, unknown>]])
  elseif cue.kind == "exp" then
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown ~= nil then
      shown.expGaugeFull = nil
    end
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.experience, { voiceKey = cue.soundKey }))
  elseif cue.kind == "exp-flash" then
    -- Task_PlayExpBarFullFlash starts the box blend and SEQ_SE_DP_EXPMAX
    -- together.
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.experienceMax))
  elseif cue.kind == "faint" then
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown ~= nil then
      shown.fainting = true
      local appearance = self._faintAppearance and self._faintAppearance(shown) or nil
      cue.sourceHeight = appearance and appearance.height or shown.height
      cue.elevation = appearance and math.max(0, appearance.shadowHeight) or 0
      if appearance ~= nil then
        shown.shadowHeight = cue.elevation
      end
      shown.pictureVisible = cue.elevation == 0
      shown.pictureWidth = 80
      shown.pictureXOffset2 = 0
      shown.pictureYOffset2 = 0
      shown.pictureHeight = math.max(0, 80 - (type(cue.sourceHeight) == "number" and cue.sourceHeight or 0))
      shown.pictureYOffset = 0
      shown.hudVisible = true
      shown.hudOffsetX = 0
    end
  elseif cue.kind == "message" then
    cue.revealedCount = 0
    cue.delayCounter = 0
    self._message = cue.pages[1].text
    self._messageScroll = 0
    self._messageId = cue.id --[[@as integer]]
    local health = cue.health --[[@as table<string, unknown>?]]
    if health ~= nil then
      startCue(self, health)
      health.elapsed = 0
    end
  elseif cue.kind == "hp" and cue.from == nil then
    local shown = self:_shown(cue.combatant --[[@as integer]])
    cue.from = (shown ~= nil and type(shown.hp) == "number") and shown.hp or cue.to
    -- BattleHpBar_CalculatePixelsChangeFrame steps once per source tick
    -- from the bar's live value: one HP at a time from 48 max HP up,
    -- otherwise one bar pixel at a time.
    local to = cue.to --[[@as integer]]
    local ticks = BattleTimeline.HP_BAR_PIXELS
    if shown ~= nil and type(shown.hp) == "number" then
      local maxHp = type(shown.maxHp) == "number" and shown.maxHp --[[@as integer]] or to
      local delta = math.abs(shown.hp --[[@as integer]] - to)
      if maxHp >= BattleTimeline.HP_BAR_PIXELS then
        ticks = delta
      else
        ticks = math.ceil(delta * BattleTimeline.HP_BAR_PIXELS / math.max(1, maxHp))
      end
    end
    cue.duration = math.max(1, ticks)
    if cue.flicker == true and shown ~= nil then
      shown.visible = not shown.visible
      cue.flickerToggles = 1
    end
  elseif cue.kind == "reveal" then
    self:_installReveal(cue.combatant --[[@as integer]], cue.appearance)
    if cue.holdHud == true then
      local arriving = self:_shown(cue.combatant --[[@as integer]])
      if arriving ~= nil then
        arriving.hudVisible = false
      end
    end
  elseif cue.kind == "hud-slide" then
    -- HealthbarSlideIn starts the box off-screen on its own edge.
    local sliding = self:_shown(cue.combatant --[[@as integer]])
    if sliding ~= nil then
      sliding.hudVisible = true
      sliding.hudOffsetX = cue.direction == "in" and (sliding.side == 1 and 160 or -160) or 0
    end
  elseif cue.kind == "native-effect" then
    -- Admission already demanded the effect; the first visit only
    -- retries the demand when admission never ran it.
    beginNativeEffect(self, cue)
  elseif cue.kind == "safari-throw" then
    local state = assert(self._openingPresentation, "safari throws follow an installed opening")
    local slideIndex = nil
    for index, slide in ipairs(state.trainerSlides) do
      if slide.role == "player" then
        slideIndex = index
        break
      end
    end
    -- Task_ThrowPokeball selects the backpic throw sequence from frame
    -- zero without sliding the trainer anywhere: the safari opening
    -- staged the player slide settled at the solo anchor, and every
    -- throw plays in place on it. BallThrow_New creates the
    -- projectile sprite visible at the kind's start position showing
    -- sequence zero after its creation tick (BallThrow_CreateSprite),
    -- with animation disabled for the windup and its random-direction
    -- draw consumed here at creation, not at release.
    assert(slideIndex ~= nil, "safari throws follow a safari opening that stages the player backpic")
    local slide = assert(state.trainerSlides[slideIndex], "safari throws retain their player trainer slide")
    local track = assert(self._trainerSlideTracks[slideIndex], "safari throws retain their trainer source track")
    selectTrainerSequence(self, slide, track, 1)
    cue.slideIndex = slideIndex
    -- The windup releases only when the staged throw sequence reaches
    -- source frame 3: shorter staging can never release, so admission
    -- fails loudly here instead of holding the cue forever.
    local canRelease = false
    for _, pose in ipairs(track.frames) do
      if pose.sourceFrame == 3 then
        canRelease = true
      end
    end
    assert(canRelease, "safari throws stage a throw sequence reaching its release frame")
    cue.released = false
    cue.delayLeft = nil
    cue.ballStep = nil
    cue.ballDone = false
    -- THROW_BALL_STATE_INIT breaks after creating the sprite: the
    -- tick that starts this cue presents the created projectile
    -- once and the hand follow starts on the next tick.
    cue.creationTick = true
    if self._visualRandom ~= nil then
      self._visualRandom(2)
    end
    local flight = cue.flight --[[@as BattleTimeline.SafariProjectileClip]]
    cue.projectileState = CaptureActor._bindSafariClip(flight)
    local creationKey = CaptureActor._tickSafariClip(cue.projectileState --[[@as BattleTimeline.SafariClipState]])
    state.ballThrow = {
      selector = "safari-projectile:" .. cue.projectileKey,
      combatant = cue.combatant,
      x = CaptureActor.SAFARI_PROFILES.ownX,
      y = CaptureActor.SAFARI_PROFILES.ownY,
      drawableKey = creationKey,
      rotation = 0,
      visible = true,
    }
  elseif cue.kind == "sport-balls" then
    assert(
      type(cue.balls) == "number" and cue.balls % 1 == 0 and cue.balls >= 0,
      "contest counter cues carry a whole count"
    )
    self._presentedSportBalls = cue.balls --[[@as integer]]
  elseif cue.kind == "safari-balls" then
    -- The counter cue drains at the spend boundary: the presented
    -- count moves here and nowhere else, so admission of a packet
    -- whose after view already spends the ball never moves it early.
    assert(
      type(cue.balls) == "number" and cue.balls % 1 == 0 and cue.balls >= 0,
      "safari counter cues carry a whole count"
    )
    self._presentedSafariBalls = cue.balls --[[@as integer]]
  elseif cue.kind == "status" then
    -- Retail SetHealthbarStatus redraws the badge the moment the cue
    -- runs: the displayed condition flips to the event-time fact before
    -- any following wait, so the icon tracks narration, not the final
    -- packet reconciliation.
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown ~= nil then
      if type(cue.condition) == "string" then
        shown.condition = cue.condition --[[@as string]]
      else
        shown.condition = nil
      end
    end
  end
end

---@param id integer incoming combatant identity under reveal
---@param appearance table<string, unknown>? frozen event-time arrival record
function BattleTimeline:_installReveal(id, appearance)
  -- A new activation clears its transient pose and starts hidden; the
  -- reveal cue shows the arrival facts frozen at its own event boundary.
  local record = appearance
  if record == nil and self._latest ~= nil then
    for _, group in ipairs({ self._latest.own, self._latest.foes }) do
      if type(group) == "table" then
        for _, entry in ipairs(group) do
          if type(entry) == "table" and entry.combatant == id then
            record = entry
          end
        end
      end
    end
  end
  if record ~= nil then
    local displayed = displayedOf(record --[[@as table<string, unknown>]])
    local current = self._battlers[id]
    if current ~= nil and current.activation == displayed.activation and type(current.hp) == "number" then
      displayed.hp = current.hp
    end
    -- One native send-out occurrence owns its animation sequence:
    -- a breakout reinstall continues the live occurrence instead of
    -- rebuilding from a missing sequence, so repeated throws at the
    -- same activation restart monotonically.
    if current ~= nil and type(current.pictureAnimSeq) == "number" then
      displayed.pictureAnimSeq = current.pictureAnimSeq
    end
    self._battlers[id] = displayed
    self._battlers[id].visible = false
    checkSlotClaims(self)
    local seen = false
    for _, known in ipairs(self._order) do
      if known == id then
        seen = true
      end
    end
    if not seen then
      self._order[#self._order + 1] = id
    end
  elseif self._battlers[id] ~= nil then
    self._battlers[id].visible = false
  end
end

-- Ends a page's wait: a scroll page starts the window scroll, any
-- other page clears the window and prints from its top.
---@param cue table<string, unknown> narration cue on a non-final page
function Printer.turnPage(cue)
  local pages = cue.pages --[[@as BattleStagedText.Page[] ]]
  local nextPage = pages[
    cue.page --[[@as integer]] + 1
  ]
  cue.hold = 0
  if nextPage.scrolled then
    cue.scrollRemaining = BattleTimeline.SCROLL_LINE_PIXELS
    cue.scrollOffset = 0
    return
  end
  cue.page = cue.page --[[@as integer]] + 1
  cue.revealedCount = nextPage.carried
  cue.delayCounter = 0
end

-- BattleSystem_TextPrinterCallback (battle_system.c) for staged battle
-- lines: 3 and 5 start the capture and level-up fanfares, 4 voices
-- SEQ_SE_DP_KON, and 2 holds the printer while the fanfare plays.
---@param self BattleTimeline
---@param cue table<string, unknown> battle narration cue running the control
---@param callback integer source callback id
---@param soundComplete (fun(cue: table<string, unknown>): boolean)? held-voice probe
---@return boolean complete false while a WAIT callback still holds the printer
function Printer.runBattleCallback(self, cue, callback, soundComplete)
  if callback == 2 then
    local fanfare = cue.printerFanfare --[[@as table<string, unknown>?]]
    if fanfare == nil then
      return true
    end
    -- A fanfare started on this tick voices once the tick's sounds
    -- drain, so it is still playing for the wait that follows it.
    if fanfare.fresh == true or (soundComplete ~= nil and soundComplete(fanfare.cue) ~= true) then
      return false
    end
    cue.printerFanfare = nil
    return true
  elseif callback == 3 or callback == 5 then
    local symbol = callback == 3 and BattleAudio.SINK_SOUNDS.caught or BattleAudio.SINK_SOUNDS.levelUp
    local sound = fanfareCue(symbol, true)
    emitSound(self, sound)
    cue.printerFanfare = { cue = sound, fresh = true }
  elseif callback == 4 then
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.forgetMove))
  else
    error("battle printer callback " .. tostring(callback) .. " has no staged battle line", 0)
  end
  return true
end

---@param self BattleTimeline
---@param cue table<string, unknown> narration cue under reveal
---@param printerCallback (fun(messageId: integer, callback: integer, controlIndex: integer): boolean)? source callback dispatcher for announced lines
---@param soundComplete (fun(cue: table<string, unknown>): boolean)? held-voice probe for battle printer callbacks
---@return boolean finished
local function tickMessage(self, cue, printerCallback, soundComplete)
  local pages = cue.pages --[[@as BattleStagedText.Page[] ]]
  local fanfare = cue.printerFanfare --[[@as table<string, unknown>?]]
  if fanfare ~= nil then
    fanfare.fresh = false
  end
  -- NitroMain runs the print-task queue twice per battle source tick.
  -- Keep those printer updates inside the tick so reveal speed matches
  -- retail while waits and animation cues remain on the source cadence.
  local updates = 0
  if cue.scrollRemaining ~= nil then
    while updates < 2 and cue.scrollRemaining ~= nil do
      updates = updates + 1
      local remaining = cue.scrollRemaining --[[@as integer]]
      if remaining > 0 then
        local step = math.min(BattleTimeline.SCROLL_STEP_PIXELS, remaining)
        cue.scrollRemaining = remaining - step
        cue.scrollOffset = cue.scrollOffset --[[@as integer]] + step
      else
        cue.scrollRemaining = nil
        cue.scrollOffset = nil
        cue.page = cue.page --[[@as integer]] + 1
        cue.revealedCount = pages[cue.page].carried
        cue.delayCounter = 0
      end
    end
    self._messageScroll = cue.scrollOffset or 0
    if cue.scrollRemaining ~= nil then
      return false
    end
  end
  local page = pages[
    cue.page --[[@as integer]]
  ].text
  -- The reveal counts glyphs so a multibyte name never shows a torn
  -- codepoint mid-reveal.
  local glyphs = {}
  for char in Utf8Glyphs.iter(page) do
    glyphs[#glyphs + 1] = char
  end
  cue.glyphTotal = #glyphs
  local full = #glyphs
  local policy = self._revealPolicy
  if type(cue.revealedCount) ~= "number" then
    cue.revealedCount = 0
  end
  if type(cue.delayCounter) ~= "number" then
    cue.delayCounter = 0
  end
  local shown = cue.revealedCount --[[@as integer]]
  local controls = cue.printerControls --[[@as table<integer, table<string, unknown>>?]]
  if controls ~= nil then
    cue.printerControlIndex = cue.printerControlIndex or 1
    cue.printerPauseUpdates = cue.printerPauseUpdates or 0
  end
  local controlIndex = cue.printerControlIndex --[[@as integer?]]
  local control = controls ~= nil and type(controlIndex) == "number" and controls[controlIndex] or nil
  if shown < full or (type(control) == "table" and control.glyphIndex == shown) then
    local printed = 0
    while updates < 2 and (shown < full or (type(control) == "table" and control.glyphIndex == shown)) do
      local pauseUpdates = cue.printerPauseUpdates --[[@as integer?]]
      if type(pauseUpdates) == "number" and pauseUpdates > 0 then
        cue.printerPauseUpdates = pauseUpdates - 1
        updates = updates + 1
      else
        controlIndex = cue.printerControlIndex --[[@as integer?]]
        control = controls ~= nil and type(controlIndex) == "number" and controls[controlIndex] or nil
        if type(control) == "table" and control.glyphIndex == shown then
          controlIndex = assert(controlIndex, "active printer controls carry their sequence index") --[[@as integer]]
          if control.kind == "pause" then
            cue.printerControlIndex = controlIndex + 1
            cue.printerPauseUpdates = assert(control.updates, "printer pauses carry their update count")
          elseif control.kind == "callback" then
            local callback = assert(control.callback, "printer callback controls carry their source id") --[[@as integer]]
            local complete
            if cue.battlePrinter == true then
              complete = Printer.runBattleCallback(self, cue, callback, soundComplete)
            else
              assert(printerCallback ~= nil, "source printer callbacks have an owning dispatcher")
              complete = printerCallback(cue.id --[[@as integer]], callback, controlIndex)
            end
            if control.wait == true and not complete then
              updates = updates + 1
            else
              cue.printerControlIndex = controlIndex + 1
              controlIndex = cue.printerControlIndex --[[@as integer]]
              control = controls ~= nil and controls[controlIndex] or nil
            end
          else
            error("message printer uses unsupported source control " .. tostring(control.kind), 0)
          end
        else
          updates = updates + 1
          if
            cue.delayCounter --[[@as integer]]
            > 0
          then
            cue.delayCounter = cue.delayCounter --[[@as integer]] - 1
          elseif printed < policy.glyphBudget then
            local glyphBudget = policy.glyphBudget - printed
            if type(control) == "table" then
              local boundary = assert(control.glyphIndex, "printer controls carry their glyph boundary") --[[@as integer]]
              glyphBudget = math.min(glyphBudget, boundary - shown)
            end
            local glyphCount = math.min(glyphBudget, full - shown)
            assert(glyphCount > 0, "printer controls are processed before glyphs at their boundary")
            local target = shown + glyphCount
            cue.revealedCount = target
            cue.delayCounter = policy.interGlyphDelay
            shown = target
            printed = printed + glyphCount
            self._message = table.concat(glyphs, "", 1, target)
            self._messageId = cue.id --[[@as integer]]
          end
        end
      end
    end
    if
      (
        cue.printerPauseUpdates --[[@as integer?]]
        or 0
      ) > 0
    then
      return false
    end
    controlIndex = cue.printerControlIndex --[[@as integer?]]
    control = controls ~= nil and type(controlIndex) == "number" and controls[controlIndex] or nil
    if type(control) == "table" and control.glyphIndex == shown then
      return false
    end
    if shown < full then
      self._message = table.concat(glyphs, "", 1, shown)
      self._messageId = cue.id --[[@as integer]]
      return false
    end
  else
    self._message = page
    self._messageId = cue.id --[[@as integer]]
  end
  if
    cue.page --[[@as integer]]
    < #pages
  then
    -- An acknowledged page turns only on its explicit edge; ordinary
    -- narration still turns on its hold so pacing never waits.
    if cue.ackable == true then
      return false
    end
    cue.hold = (cue.hold or 0) + 1
    if cue.hold >= BattleTimeline.AUTO_SCROLL_TICKS then
      Printer.turnPage(cue)
    end
    return false
  end
  if cue.ackable == true then
    -- A fully revealed terminal page holds until its explicit final
    -- acknowledgment; glyph completion alone never releases it.
    return cue.acknowledged == true
  end
  cue.hold = (cue.hold or 0) + 1
  local need = cue.holdTicks --[[@as integer?]]
  if type(need) ~= "number" then
    -- No script wait behind the line: the cue releases once printing ends.
    need = 0
  end
  return cue.hold >= need
end

---@param self BattleTimeline
---@param cue table<string, unknown> narration cue with concurrent health-box exit
---@return boolean finished
local function tickHealthBoxExit(self, cue)
  local id = cue.slideCombatant
  if type(id) ~= "number" or cue.slideDone == true then
    return true
  end
  local shown = self:_shown(id --[[@as integer]])
  if shown == nil then
    return true
  end
  local offset = (
    shown.hudOffsetX --[[@as integer?]]
    or 0
  ) + (shown.side == 1 and 24 or -24)
  shown.hudOffsetX = shown.side == 1 and math.min(160, offset) or math.max(-24, offset)
  if (shown.side ~= 1 or shown.hudOffsetX == 160) and cue.slideStarted == true then
    shown.hudVisible = false
    cue.slideDone = true
    return true
  end
  cue.slideStarted = true
  return false
end

-- Task_RecallPokemon / Task_PokemonSendOut picture poof for one tick: the
-- recall fades the picture to the ball color (0 -> 16, one step per tick)
-- then shrinks it by 32/256 per tick; the send-out grows the picture from
-- zero while the fade holds 16, then fades back (16 -> 0).
-- Pokepic_SetYOffsetForAffineHeight keeps the picture on its row while it
-- scales; the send-out measures it by the shadow height, the recall by the
-- picture height.
-- Names the breakout palette intensity for one growth tick under the
-- latched native delay: delay 0 (seal idle at full scale) steps every
-- update while delay 1 (seal active) holds every other update. The
-- delay is chosen once at full scale and never changes when the seal
-- later retires.
---@param growthTick integer one-based growth tick since the open event
---@param fadeDelay integer latched native delay (0 fast, 1 slow)
---@return integer palette intensity from full 16 toward terminal 0
local function breakoutFadeIntensity(growthTick, fadeDelay)
  if growthTick <= BattleTimeline.BALL_SCALE_TICKS + 1 then
    return 16
  end
  if fadeDelay == 1 then
    return math.max(0, 16 - math.floor((growthTick - (BattleTimeline.BALL_SCALE_TICKS + 1)) / 2))
  end
  return math.max(0, 16 - (growthTick - (BattleTimeline.BALL_SCALE_TICKS + 1)))
end

-- Names the reveal duration for one latched breakout delay: the fast
-- fade completes in the ordinary scale-plus-fade window while the slow
-- fade needs twice the fade steps after full scale.
---@param fadeDelay integer latched native delay (0 fast, 1 slow)
---@return integer reveal duration in source ticks
local function breakoutRevealDuration(fadeDelay)
  if fadeDelay == 1 then
    return BattleTimeline.BALL_SCALE_TICKS + 1 + 32
  end
  return BattleTimeline.BALL_SCALE_TICKS + BattleTimeline.BALL_FADE_TICKS
end

---@param self BattleTimeline
---@param cue table<string, unknown> withdraw or reveal cue carrying its fade color
---@param shown table<string, unknown> displayed battler under the poof
---@param entering boolean true for the send-out, false for the recall
function tickBallPoof(self, cue, shown, entering)
  local elapsed = cue.elapsed --[[@as integer]]
  local fadeTicks = BattleTimeline.BALL_FADE_TICKS
  local scaleTicks = BattleTimeline.BALL_SCALE_TICKS
  local intensity, affine
  if entering then
    -- Affine 0 on the first tick, full size once the eight steps are added.
    affine = math.min(0x100, 0x20 * (elapsed - 1))
    intensity = elapsed <= scaleTicks + 1 and 16 or math.max(0, 16 - (elapsed - scaleTicks - 1))
    shown.visible = true
  else
    intensity = math.min(16, elapsed - 1)
    affine = elapsed <= fadeTicks and 0x100 or math.max(0, 0x100 - 0x20 * (elapsed - fadeTicks))
  end
  if
    elapsed >= cue.duration --[[@as integer]]
  then
    shown.paletteFade = nil
    shown.affineMode = nil
    shown.affineWidth = nil
    shown.affineHeight = nil
    shown.pictureYOffset = nil
    return
  end
  shown.paletteFade = { applied = true, targetColor = cue.fadeColor, intensity = intensity }
  if affine < 0x100 then
    if cue.rowHeight == nil then
      local appearance = self._faintAppearance and self._faintAppearance(shown) or nil
      local height = appearance and (entering and appearance.shadowHeight or appearance.height) or 0
      cue.rowHeight = 40 - height
    end
    local lift = cue.rowHeight --[[@as number]]
    shown.affineMode = true
    shown.affineWidth = affine
    shown.affineHeight = affine
    shown.pictureYOffset = lift - math.floor(lift * affine / 0x100)
  else
    shown.affineMode = nil
    shown.affineWidth = nil
    shown.affineHeight = nil
    shown.pictureYOffset = nil
  end
end

-- Starts the capture-style ball burst where a trainer-thrown ball opens.

---@param self BattleTimeline
---@param cue table<string, unknown> active cue under advancement
---@return boolean finished
local function tickNativeEffectCue(self, cue)
  -- Only the player occurrence's real completion releases the cue;
  -- every other phase holds without consuming invented timers.
  return pollNativeEffect(self, cue)
end

-- subscript_0002_UpdateHp: FlickerMon and its Wait finish before
-- UpdateHealthBar starts draining, so a flickering cue drains after the
-- six toggles.
local function tickHpCue(self, cue)
  local shown = self:_shown(cue.combatant --[[@as integer]])
  local from = cue.from --[[@as integer]]
  local to = cue.to --[[@as integer]]
  local duration = cue.duration --[[@as integer]]
  local flickerTicks = cue.flicker == true and BattleTimeline.HP_FLICKER_TICKS or 0
  local elapsed = cue.elapsed --[[@as integer]]
  local drained = math.max(0, elapsed - flickerTicks)
  local value = from + math.floor((to - from) * math.min(1, drained / duration) + 0.5)
  if drained >= duration then
    value = to
  end
  if shown ~= nil then
    shown.hp = value
    if cue.flicker == true then
      local toggles = cue.flickerToggles --[[@as integer]]
      if toggles < 6 and elapsed == toggles * 3 + 1 then
        shown.visible = not shown.visible
        cue.flickerToggles = toggles + 1
      elseif elapsed >= flickerTicks then
        shown.visible = true
      end
    end
  end
  return drained >= duration
end

-- A narration cue may carry concurrent companions: a health-box exit
-- (HealthbarSlideOut issued with the print) and a health drain (a
-- PrintMessage followed by UpdateHealthBar before any Wait, which the
-- controller starts on the printer's frame). The cue releases once the
-- printer and every companion finish, as the script's next Wait does.
local function tickMessageCue(self, cue, deps)
  local slideDone = tickHealthBoxExit(self, cue)
  local health = cue.health --[[@as table<string, unknown>?]]
  local healthDone = true
  if health ~= nil and health.done ~= true then
    health.elapsed = health.elapsed --[[@as integer]] + 1
    health.done = tickHpCue(self, health)
    healthDone = health.done == true
  end
  local previousHold = cue.hold
  local messageDone = tickMessage(self, cue, deps.printerCallback, deps.soundComplete)
  if not slideDone or not healthDone then
    cue.hold = previousHold
  end
  return slideDone and healthDone and messageDone
end

local function tickSoundCue(_, cue, deps)
  local sound = cue.cue --[[@as table<string, unknown>?]]
  if type(sound) == "table" and sound.waitForVoice == true and deps.soundComplete ~= nil then
    return deps.soundComplete(sound) == true
  end
  return true
end

local function tickImmediateCue()
  return true
end

local function tickStatsWindowCue(_, cue)
  return cue.acknowledged == true
end

-- Advances a non-flashing in-place open on one ball sprite: the opening
-- animation's closed cell, the forced opened-halves cell, the white blend
-- and the seal/open sound at the source open tick. Returns true once the
-- ball task's open finished.
---@param self BattleTimeline
---@param cue table<string, unknown> cue carrying the source open fields
---@param ball table<string, unknown> published ball sprite
---@param openElapsed integer open tick since the arc landed
---@return boolean finished
local function tickInPlaceOpen(self, cue, ball, openElapsed)
  cue.openElapsed = openElapsed
  local eventTick = cue.openEventTick --[[@as integer]]
  ball.visible = true
  ball.rotation = 0
  ball.paletteFlash = openElapsed >= eventTick and ballFlashCoefficient(openElapsed, eventTick) or nil
  if openElapsed == eventTick then
    -- Task_PokemonSendOut/Task_PokemonSlideIn report the ball opened
    -- here: the BOWA2 and the BallSealEffect sparkle start on this tick.
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.ballOpen, { pan = cue.openPan }))
    self._ballParticleStarts[#self._ballParticleStarts + 1] = {
      effect = "seal",
      ballKey = cue.ballKey,
      battlerType = battlerTypeOf(self, cue.combatant --[[@as integer]]),
      duration = 0,
    }
  end
  local frameKey = openBallFrameKey(cue)
  if frameKey ~= nil then
    ball.drawableKey = frameKey
  end
  return openElapsed >= (cue.openEndTick or BattleTimeline.THROW_OPEN_TICKS)
end

local function tickTrainerExitCue(self, cue)
  local found = false
  local slideHidden = false
  for index, slide in ipairs(self._openingPresentation and self._openingPresentation.trainerSlides or {}) do
    local track = assert(self._trainerSlideTracks[index], "trainer exits retain their source slide tracks")
    if slide.role == cue.role and track.participant == cue.participant then
      found = true
      slideHidden = slide.visible ~= true
      local x = assert(type(slide.x) == "number" and slide.x, "foe trainer exits carry their native x")
      if x >= 160 then
        local ball = self._openingPresentation.ballThrow
        if ball == nil or ball.trainerParticipant ~= cue.participant then
          ball = {
            selector = cue.selector,
            combatant = cue.combatant,
            x = cue.ballX,
            y = cue.ballY,
            drawableKey = ballCellKey(assert(cue.selector:match("^ball:([%w_]+)$")), 0),
            rotation = 0,
            trainerParticipant = cue.participant,
            visible = true,
          }
          self._openingPresentation.ballThrow = ball
          cue.ballElapsed = 1
        else
          cue.ballElapsed = (cue.ballElapsed or 0) + 1
        end
        local elapsed = assert(cue.ballElapsed) --[[@as integer]]
        if elapsed <= BattleTimeline.BALL_IN_PLACE_ARC_TICKS then
          -- RunThrowArc holds the static foe ball in place before the
          -- opening animation starts.
          ball.drawableKey = ballCellKey(cue.ballKey, 0)
          ball.paletteFlash = nil
        else
          local openElapsed = elapsed - BattleTimeline.BALL_IN_PLACE_ARC_TICKS
          if tickInPlaceOpen(self, cue, ball, openElapsed) then
            ball.visible = false
          end
        end
      end
    end
  end
  assert(found, "trainer exit resolves to its source participant slide")
  -- The trainer walks off over its own twenty-one frames while the
  -- BallThrow task keeps opening the ball; the cue owns both.
  return slideHidden and (cue.ballElapsed or 0) >= BattleTimeline.BALL_IN_PLACE_ARC_TICKS + cue.openEndTick --[[@as integer]]
end

-- One safari throw occurrence: the trainer windup follows the staged
-- throw offsets, releases on source frame 3 with the throw voice, and
-- the mode-0 ball task then arcs, lands (mud voices its impact), and
-- holds the landed cells through its sixteen-update tail. Like the
-- native ball task, the projectile sprite ticks once after each mode
-- step -- on the release tick's arc setup, through the impact beat,
-- and on the tick that binds the landed sequence -- at one frame per
-- source tick. The frame-4 delay and the ball task overlap; the cue
-- completes only once both finish. No capture burst, flash, or stock
-- change ever rides it.
---@param self BattleTimeline
---@param cue table<string, unknown> safari-throw cue under advancement
---@return boolean finished
function CaptureActor.tickSafariThrowCue(self, cue)
  local state = assert(self._openingPresentation, "safari throws follow an installed opening")
  local slideIndex = cue.slideIndex --[[@as integer]]
  local slide = assert(state.trainerSlides[slideIndex], "safari throws retain their staged trainer slide")
  local track = assert(self._trainerSlideTracks[slideIndex], "safari throws retain their trainer track")
  local ball = assert(state.ballThrow, "safari throws publish a projectile actor")
  local profile = CaptureActor.SAFARI_PROFILES[
    cue.projectileKey --[[@as string]]
  ]
  assert(profile ~= nil, "safari throws carry a known projectile profile")
  if cue.ballRetired == true then
    -- The throw controller deletes the projectile on the tick after
    -- the ball task ended: the completion tick's final cell presents
    -- once, then the sprite is gone without another clip tick.
    ball.visible = false
    return true
  end
  if cue.creationTick == true then
    -- Creation already published the sprite at its kind start
    -- position; this tick only presents it, without hand follow.
    cue.creationTick = nil
    return false
  end
  local landed = cue.landed --[[@as BattleTimeline.SafariProjectileClip]]
  -- One bounded draw from the launch visual stream, or zero behind
  -- headless drivers that stage no stream owner.
  ---@param bound integer positive draw bound
  ---@return integer drawn value
  local function visualDraw(bound)
    if self._visualRandom ~= nil then
      return self._visualRandom(bound)
    end
    return 0
  end
  if type(cue.delayLeft) == "number" and cue.delayLeft > 0 then
    cue.delayLeft = cue.delayLeft - 1
  end
  -- The windup frame reads the live slide track the throw staged:
  -- the generic trainer advancement steps its cells at the source
  -- twice-rate cadence while the cue follows the hand offsets.
  local pose = assert(track.frames[track.frame + 1], "trainer pose resolves its staged source frame")
  local frame = pose.sourceFrame --[[@as integer]]
  local baseX = slide.x --[[@as integer]]
  local baseY = slide.y --[[@as integer]]
  if frame == 4 and cue.delayLeft == nil then
    cue.delayLeft = 8
  end
  if cue.released ~= true then
    local entry = assert(
      self._trainerPictures[
        slide.selector --[[@as string]]
      ],
      "safari throws retain their staged backpic metadata"
    )
    local offsets = assert(entry.throwOffsets, "trainer backpics stage their throw anchors") --[[@as table<integer, table<string, integer>>]]
    local offset =
      assert(offsets[frame + 1], "trainer source frame " .. tostring(frame) .. " resolves its throw anchor")
    if offset.x ~= 32767 then
      ball.x = baseX + offset.x
      ball.y = baseY + offset.y
      ball.visible = true
    end
    if frame == 3 then
      -- Task_ThrowPokeball switches the ball to mode 0 and enables
      -- its animation on this tick; the ball task then runs arc step
      -- zero (RunThrowArc case 0: the spin draw) and ticks the flight
      -- sprite once, all on the release tick.
      cue.released = true
      emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.throw))
      cue.startX, cue.startY = ball.x, ball.y
      cue.targetX = CaptureActor.SAFARI_PROFILES.foeX + profile.targetDX
      cue.targetY = CaptureActor.SAFARI_PROFILES.foeY + profile.targetDY
      cue.spin = (((visualDraw(20) % 20) + 10) * 0x2000) % 0x10000
      ball.rotation = cue.spin
      ball.visible = true
      ball.drawableKey = CaptureActor._tickSafariClip(cue.projectileState --[[@as BattleTimeline.SafariClipState]])
      cue.modeFrames = 0
      cue.motionN = 0
      cue.ballStep = "motion"
    end
  else
    local step = cue.ballStep --[[@as string]]
    if step == "motion" then
      local modeFrames = cue.modeFrames --[[@as integer]]
      cue.spin = (
        cue.spin --[[@as integer]]
        + CaptureActor.SAFARI_PROFILES.spinStep
      ) % 0x10000
      cue.modeFrames = modeFrames + 1
      cue.motionN = cue.motionN --[[@as integer]] + 1
      local arc = {
        startX = cue.startX,
        startY = cue.startY,
        targetX = cue.targetX,
        targetY = cue.targetY,
        arcHeight = profile.arcHeight,
        motionTicks = profile.motionTicks,
      }
      ball.x, ball.y = ballArcPoint(arc, cue.motionN)
      ball.rotation = cue.spin
      ball.visible = true
      ball.drawableKey = CaptureActor._tickSafariClip(cue.projectileState --[[@as BattleTimeline.SafariClipState]])
      if cue.motionN >= profile.motionTicks then
        ball.rotation = 0
        cue.ballStep = "impact"
      end
    elseif step == "impact" then
      -- The ball task ticks the active sprite after this step too, so
      -- the flight clock advances through the impact beat.
      ball.drawableKey = CaptureActor._tickSafariClip(cue.projectileState --[[@as BattleTimeline.SafariClipState]])
      if profile.impact then
        emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.baitImpact, { pan = 117 }))
      end
      cue.ballStep = "landed-init"
    elseif step == "landed-init" then
      -- RunThrowArc case 3 binds sequence 1 (ManagedSprite_SetAnim)
      -- on the same controller, retaining the flight direction, and
      -- the ball task ticks it on that same tick.
      ball.drawableKey = CaptureActor._tickSafariClip(
        CaptureActor._rebindSafariClip(cue.projectileState --[[@as BattleTimeline.SafariClipState]], landed)
      )
      ball.x, ball.y = cue.targetX, cue.targetY
      ball.rotation = 0
      ball.visible = true
      cue.modeFrames = 0
      cue.ballStep = "landed"
    elseif step == "landed" then
      cue.modeFrames = cue.modeFrames --[[@as integer]] + 1
      ball.visible = true
      ball.drawableKey = CaptureActor._tickSafariClip(cue.projectileState --[[@as BattleTimeline.SafariClipState]])
      if cue.modeFrames > 15 then
        cue.ballDone = true
      end
    end
  end
  if cue.ballDone == true and (cue.delayLeft == nil or cue.delayLeft <= 0) then
    -- Native completion ends the ball task and the throw controller
    -- deletes the sprite on the following tick, without touching the
    -- trainer sprite: its throw sequence keeps playing from the
    -- staged track, and the next throw re-selects it at admission.
    cue.ballRetired = true
  end
  return false
end

local function tickBallThrowCue(self, cue)
  local state = assert(self._openingPresentation, "opening ball throws follow an installed opening")
  local slide, track, offsets = nil, nil, nil
  local ball = state.ballThrow
  if cue.trainerless ~= true then
    for index, candidate in ipairs(state.trainerSlides) do
      if candidate.selector == cue.trainerSelector then
        slide = candidate
        track = self._trainerSlideTracks[index]
        break
      end
    end
    assert(slide ~= nil and track ~= nil, "trainer throws retain their backpic slide")
    if cue.noBall == true then
      -- No ball behind the follower: done once its trainer leaves.
      return slide.visible ~= true
    end
    if track.throwPending == true then
      return false
    end
    offsets = assert(state.ballThrow, "active throws publish a ball sprite").throwOffsets --[[@as table<integer, table<string, integer>>]]
    if cue.skipArc == true then
      -- Degenerate staging without a throw sequence: hold the staged
      -- ball at the hand until the trainer exits, as before arcs existed.
      local pose = assert(track.frames[track.frame + 1], "trainer pose resolves its staged source frame")
      local frame = pose.sourceFrame --[[@as integer]]
      local offset = assert(
        offsets[frame + 1],
        "trainer source frame "
          .. tostring(frame)
          .. " at sequence position "
          .. tostring(track.frame)
          .. " resolves its throw anchor"
      )
      if offset.x ~= 32767 then
        ball.x = slide.x + offset.x
        ball.y = slide.y + offset.y
        ball.visible = true
      end
      if slide.visible ~= true then
        self._throwRelease = { x = ball.x, y = ball.y }
        ball.visible = false
        return true
      end
      return false
    end
  end
  ball = assert(ball, "active throws publish a ball sprite")
  if cue.phase == "arc" then
    -- Ball in flight from the release point to the mon spot, spinning
    -- as it travels, then opening over the target. RunThrowArc's player
    -- send-out hold freezes the sprite (and its motion updates) for four
    -- frames past the arc midpoint instead of moving every tick.
    cue.arcElapsed = (cue.arcElapsed or 0) + 1
    local motionTicks = cue.motionTicks --[[@as integer]]
    local elapsed = cue.arcElapsed --[[@as integer]]
    local hold = cue.apexHoldTicks --[[@as integer?]]
    local n
    if hold == nil or hold == 0 then
      n = math.min(motionTicks, elapsed - 1)
    else
      local midpoint = math.floor(motionTicks / 2)
      if elapsed - 1 <= midpoint then
        n = math.max(0, elapsed - 1)
      elseif elapsed - 1 <= midpoint + hold then
        n = midpoint
      else
        n = math.min(motionTicks, elapsed - 1 - hold)
      end
    end
    ball.x, ball.y = ballArcPoint(cue --[[@as table<string, unknown>]], n)
    ball.visible = true
    ball.rotation = cue.spin == false and 0 or (n * 0x2000) % 0x10000
    if cue.throwAnimated == true then
      local frameKey = throwFrameKey(cue, elapsed - 1)
      if frameKey ~= nil then
        ball.drawableKey = frameKey
      end
    end
    if cue.flashing == true then
      -- RunThrowArc starts the ball's palette blend at arcDuration / 2 +
      -- 10, four frames before the held arc lands.
      local flashStart = cue.flashStartArcTick --[[@as integer]]
      ball.paletteFlash = elapsed >= flashStart and ballFlashCoefficient(elapsed, flashStart) or nil
    end
    if cue.arcElapsed >= (cue.arcTicks or BattleTimeline.THROW_ARC_TICKS) then
      cue.phase = "open"
      cue.openElapsed = 0
      ball.rotation = 0
    end
    return false
  end
  if cue.phase == "open" then
    cue.openElapsed = (cue.openElapsed or 0) + 1
    ball.x = cue.targetX
    ball.y = cue.targetY
    ball.visible = true
    ball.rotation = 0
    local eventTick = cue.openEventTick or 1
    if cue.flashing == true then
      -- The flashing kinds keep the throw animation running behind the
      -- in-arc blend and start no opening sequence.
      local arcTicks = cue.arcTicks or BattleTimeline.THROW_ARC_TICKS
      ball.paletteFlash = ballFlashCoefficient(arcTicks + cue.openElapsed, cue.flashStartArcTick --[[@as integer]])
      if cue.throwAnimated == true then
        local frameKey = throwFrameKey(cue, arcTicks + cue.openElapsed - 1)
        if frameKey ~= nil then
          ball.drawableKey = frameKey
        end
      end
      if cue.openElapsed == eventTick then
        emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.ballOpen, { pan = cue.openPan }))
        self._ballParticleStarts[#self._ballParticleStarts + 1] = {
          effect = "seal",
          ballKey = cue.ballKey,
          battlerType = battlerTypeOf(self, cue.combatant --[[@as integer]]),
          duration = 0,
        }
      end
    elseif cue.modeZero == true then
      if tickInPlaceOpen(self, cue, ball, cue.openElapsed) then
        ball.visible = false
        return true
      end
      return false
    else
      -- The trainer throw opens like the in-place sends: seal and the
      -- open sound on the opened tick, no burst (bursts belong to the
      -- capture and recall opens only).
      if cue.openElapsed == eventTick then
        emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.ballOpen, { pan = cue.openPan }))
        self._ballParticleStarts[#self._ballParticleStarts + 1] = {
          effect = "seal",
          ballKey = cue.ballKey,
          battlerType = battlerTypeOf(self, cue.combatant --[[@as integer]]),
          duration = 0,
        }
      end
      local frameKey = openBallFrameKey(cue)
      if frameKey ~= nil then
        ball.drawableKey = frameKey
      end
    end
    if cue.openElapsed >= (cue.openEndTick or BattleTimeline.THROW_OPEN_TICKS) then
      ball.visible = false
      return true
    end
    return false
  end
  -- Trainerless throws only arc and open (set at cue start); anything
  -- else reaching the windup has no trainer to track.
  local windupSlide = assert(slide, "windups retain their backpic slide")
  local windupTrack = assert(track, "windups retain their backpic track")
  local windupOffsets = assert(offsets, "windups retain their backpic throw anchors") --[[@as table<integer, table<string, integer>>]]
  if windupSlide.visible ~= true then
    -- Trainer exited before the release frame: release from the last
    -- hand position so a slow throw animation cannot park the queue.
    self._throwRelease = { x = ball.x, y = ball.y }
    cue.phase = "arc"
    cue.arcElapsed = 0
    cue.startX, cue.startY = ball.x, ball.y
    return false
  end
  local pose = assert(windupTrack.frames[windupTrack.frame + 1], "trainer pose resolves its staged source frame")
  local frame = pose.sourceFrame --[[@as integer]]
  local offset = assert(
    windupOffsets[frame + 1],
    "trainer source frame "
      .. tostring(frame)
      .. " at sequence position "
      .. tostring(windupTrack.frame)
      .. " resolves its throw anchor"
  )
  if offset.x ~= 32767 then
    ball.x = windupSlide.x + offset.x
    ball.y = windupSlide.y + offset.y
    ball.visible = true
  end
  -- Release three throw-animation frames after the exit starts, matching
  -- the decomp release on the fourth frame; the count rebases whenever
  -- the animation changes, so unsettled starts and skips stay exact.
  if windupTrack.animation ~= cue.seenAnim then
    cue.seenAnim = windupTrack.animation
    cue.lastFrame = windupTrack.frame
    cue.advances = 0
  elseif windupSlide.phase == "exit-slide" and cue.lastFrame ~= nil then
    local stepped = windupTrack.frame - cue.lastFrame
    if stepped > 0 then
      cue.advances = cue.advances + stepped
    end
    cue.lastFrame = windupTrack.frame
  else
    cue.lastFrame = windupTrack.frame
  end
  if cue.advances >= 3 then
    self._throwRelease = { x = ball.x, y = ball.y }
    cue.phase = "arc"
    cue.arcElapsed = 0
    cue.startX, cue.startY = ball.x, ball.y
  end
  return false
end

local function tickBallFlightCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local duration = cue.duration --[[@as integer]]
  local motionTicks = cue.motionTicks --[[@as integer]]
  local lead = cue.leadTicks --[[@as integer]]
  local n = math.min(motionTicks, math.max(0, elapsed - lead))
  local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
  if ball ~= nil then
    ball.x, ball.y = ballArcPoint(cue, n)
    if cue.throwAnimated == true then
      local frameKey = throwFrameKey(cue, elapsed - 1)
      if frameKey ~= nil then
        ball.drawableKey = frameKey
      end
    end
    if cue.spin == false then
      -- The capture fall drops straight down with no spin: the arc
      -- reset the rotation when its flight finished.
      ball.rotation = 0
    else
      -- Each update spins the ball 45 degrees; the frame after the last
      -- update resets the rotation.
      ball.rotation = elapsed <= lead + motionTicks and (n * 0x2000) % 0x10000 or 0
    end
    if elapsed >= duration and cue.hideAtEnd == true then
      ball.visible = false
    end
  end
  return elapsed >= duration
end

local function tickWaitCue(_, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local duration = cue.duration --[[@as integer]]
  return elapsed >= duration
end

---@param cue table<string, unknown> cue carrying the staged opening
---@param ballKey string staged ball behind the cells
---@param frameIndex integer zero-based forced animation frame
---@return string drawableKey of the forced cell
function CaptureActor.cellForFrameIndex(cue, ballKey, frameIndex)
  local opening = cue.opening
  if type(opening) == "table" and type(opening.frames) == "table" then
    local frames = opening.frames --[[@as table<integer, table<string, unknown>>]]
    local cell = frames[frameIndex + 1]
    if type(cell) == "table" and type(cell.drawableKey) == "string" then
      return cell.drawableKey --[[@as string]]
    end
  end
  return ballCellKey(ballKey, frameIndex)
end

-- Names the forced mode-5 frame for one recall tick: 0 through tick 3,
-- 2 for the hold starting on the frame-2 edge (tick 4) across the
-- create/start steps and both six-frame holds, 1 for the next six, and 0
-- thereafter while the join waits for the burst to stop. The generic
-- burst starts separately on tick 6, two ticks after the frame-2 edge,
-- matching the native force/create/start ordering.
---@param tick integer one-based recall occurrence tick
---@return integer zero-based forced animation frame
function CaptureActor.recallFrameIndex(tick)
  if tick >= 18 and tick <= 23 then
    return 1
  end
  if tick >= CaptureActor.RECALL_FRAME2_TICK and tick <= 17 then
    return 2
  end
  return 0
end

-- Advances the live mode-5 recall occurrence by one source tick:
-- forces the native cell on its own edge, starts the generic burst on the
-- later start edge, and keeps the actor visible through the shrink. Returns the
-- one-based occurrence tick after advancement, or nil with no live
-- recall.
---@param self BattleTimeline
---@param combatant integer recalled battler
---@return integer? recall tick after advancement
function CaptureActor.tickRecallOpen(self, combatant)
  local recall = self._recallOpens[combatant]
  if type(recall) ~= "table" then
    return nil
  end
  recall.tick = recall.tick --[[@as integer]] + 1
  local tick = recall.tick --[[@as integer]]
  if recall.burstStarted ~= true and tick >= CaptureActor.RECALL_BURST_TICK then
    recall.burstStarted = true
    self._ballParticleStarts[#self._ballParticleStarts + 1] = {
      effect = "generic-burst",
      ballKey = recall.ballKey,
      x = recall.x,
      y = recall.y,
    }
  end
  local stage = self._openingPresentation
  local balls = stage ~= nil and stage.recallBalls or nil
  local ball = balls ~= nil and balls[combatant] or nil
  if ball ~= nil then
    local frame = CaptureActor.recallFrameIndex(tick)
    ball.drawableKey =
      CaptureActor.cellForFrameIndex({ opening = recall.opening }, recall.ballKey --[[@as string]], frame)
    ball.x = recall.x
    ball.y = recall.y
    ball.visible = true
    ball.rotation = 0
  end
  if tick >= CaptureActor.RECALL_SEQUENCE_TICKS then
    recall.animDone = true
  end
  return tick
end

-- Names the staged opening cell for one capture-actor tick: the opening
-- animation's own cells in staged durations, falling back to the throw
-- cell when the ball stages no opening art.
---@param cue table<string, unknown> cue carrying the staged opening
---@param ballKey string staged ball behind the cells
---@param animTick integer one-based animation tick
---@return string drawableKey of the shown cell
function CaptureActor.cellKey(cue, ballKey, animTick)
  local opening = cue.opening
  if type(opening) == "table" and type(opening.frames) == "table" then
    local frames = opening.frames --[[@as table<integer, table<string, unknown>>]]
    local elapsed = 0
    for _, frame in ipairs(frames) do
      local record = frame --[[@as table<string, unknown>]]
      elapsed = elapsed + (
          record.durationTicks --[[@as integer]]
          or 0
        )
      if animTick <= elapsed and type(record.drawableKey) == "string" then
        return record.drawableKey --[[@as string]]
      end
    end
    local last = frames[#frames]
    if type(last) == "table" and type(last.drawableKey) == "string" then
      return last.drawableKey --[[@as string]]
    end
  end
  return ballCellKey(ballKey, 0)
end

---@param self BattleTimeline
---@param cue table<string, unknown> active capture open cue under advancement
---@return boolean finished
function CaptureActor.tickBallCaptureOpenCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local burstTick = cue.burstTick --[[@as integer]]
  local ballKey = cue.ballKey --[[@as string]]
  local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
  if ball == nil then
    return elapsed >= CaptureActor.ENTRY_TICKS
  end
  ball.x = cue.x
  ball.y = cue.y
  ball.visible = true
  ball.rotation = 0
  ball.paletteFlash = nil
  ball.paletteFlashColor = nil
  -- The open holds its frame-2 cell once the animation reaches it
  -- (native SetAnimationFrame hold through the burst). The 23-frame
  -- entry counter is independent of the burst lifetime: the target
  -- starts shrinking at 23 while the ball still holds its open cell.
  -- Only the flash/drop wait for both the shrink and the burst
  -- retirement, like BALL_FALL waits for both the open and the
  -- controller completion. The closing frame 0 is restored on the
  -- burst retirement edge itself, wherever that edge lands.
  if elapsed < burstTick then
    ball.drawableKey = CaptureActor.cellKey(cue, ballKey, math.max(1, elapsed))
  elseif cue.burstDone == true then
    ball.drawableKey = CaptureActor.cellForFrameIndex(cue, ballKey, 0)
  else
    ball.drawableKey = CaptureActor.cellForFrameIndex(cue, ballKey, 2)
  end
  if elapsed == 1 then
    -- The particle system owns the staged start tick (burstTick): the
    -- open only cues the burst, exactly like CaptureStateOpen creating
    -- the effect at step 0 and starting it at frame 2.
    self._ballParticleStarts[#self._ballParticleStarts + 1] = {
      effect = "burst",
      ballKey = ballKey,
      x = cue.x,
      y = cue.y,
    }
  end
  -- Observe the burst retirement edge without gating entry on it: the
  -- open completes on the entry counter alone, and a still-live burst
  -- stashes its close for the absorb/join that follows.
  if elapsed >= burstTick and cue.burstDone ~= true then
    local probe = self._particleIdleProbe
    if probe ~= nil and probe() == true then
      cue.burstDone = true
      ball.drawableKey = CaptureActor.cellForFrameIndex(cue, ballKey, 0)
    end
  end
  if elapsed < CaptureActor.ENTRY_TICKS then
    return false
  end
  if cue.burstDone == true or self._particleIdleProbe == nil then
    -- Entry edge with a retired (or unobserved headless) burst: the
    -- closed frame is restored here; headless fixtures with empty
    -- sets complete on the counter alone.
    ball.drawableKey = CaptureActor.cellForFrameIndex(cue, ballKey, 0)
    self._captureBurstPending = nil
    return true
  end
  -- Entry edge with a live burst: start the shrink on time and leave
  -- the ball on its open cell. The absorb and the later join own the
  -- deferred frame-0 close on the actual retirement edge.
  self._captureBurstPending = { ballKey = ballKey, opening = cue.opening }
  ball.drawableKey = CaptureActor.cellForFrameIndex(cue, ballKey, 2)
  return true
end

-- Closes a deferred capture-open burst on its actual retirement edge:
-- restores frame 0 once the particle probe reports idle. No probe
-- (headless fixtures) leaves the pending close to the cue that owns
-- it. Returns true once no deferred close remains.
---@param self BattleTimeline
---@return boolean closed
function CaptureActor.closePendingCaptureBurst(self)
  local pending = self._captureBurstPending
  if pending == nil then
    return true
  end
  local probe = self._particleIdleProbe
  if probe == nil then
    self._captureBurstPending = nil
    return true
  end
  -- A faulting probe is a programming error, not a busy effect: let it
  -- fail loud instead of converting the fault into a pending close.
  if probe() == true then
    local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
    if ball ~= nil then
      local key = pending.ballKey --[[@as string]]
      ball.drawableKey = CaptureActor.cellForFrameIndex({ opening = pending.opening }, key, 0)
      ball.visible = true
      ball.rotation = 0
    end
    self._captureBurstPending = nil
    return true
  end
  return false
end

---@param self BattleTimeline
---@param cue table<string, unknown> active palette flash cue under advancement
---@return boolean finished
function CaptureActor.tickBallFlashCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local peak = cue.peak --[[@as integer]]
  local step = cue.step --[[@as integer?]]
  if type(step) ~= "number" then
    step = peak == CaptureActor.FLASH_PEAK and CaptureActor.FLASH_STEP or CaptureActor.CLICK_STEP
  end
  assert(step > 0, "flash cues advance by a positive native step")
  local upTicks = math.ceil(peak / step)
  local downTicks = math.ceil(peak / step)
  local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
  if ball ~= nil and elapsed == 1 then
    -- The flash/drop run on the closed ball: the open already restored
    -- frame 0 on the burst retirement edge, so reassert the closed
    -- frame here (native OPEN_DONE SetAnimationFrame(0)) without
    -- disturbing the joined timing.
    local selector = ball.selector --[[@as string?]]
    local key = type(selector) == "string" and selector:match("^ball:([%w_]+)$") or nil
    local opening = cue.opening
    if
      type(opening) == "table"
      and type(opening.frames) == "table"
      and type(opening.frames[1]) == "table"
      and type(opening.frames[1].drawableKey) == "string"
    then
      ball.drawableKey = opening.frames[1].drawableKey --[[@as string]]
    elseif key ~= nil then
      ball.drawableKey = ballCellKey(key, 0)
    end
    ball.rotation = 0
    ball.visible = true
  end
  if cue.reverse == true then
    -- RestorePalette returns peak -> 0 after the Gotcha print.
    local left = math.max(0, peak - elapsed * step)
    if ball ~= nil then
      ball.paletteFlash = left > 0 and left or nil
      ball.paletteFlashColor = left > 0 and cue.color or nil
    end
    return elapsed >= downTicks
  end
  local coefficient
  if elapsed <= upTicks then
    coefficient = math.min(peak, elapsed * step)
  else
    coefficient = math.max(0, peak - (elapsed - upTicks) * step)
  end
  if ball ~= nil then
    ball.paletteFlash = coefficient > 0 and coefficient or nil
    ball.paletteFlashColor = coefficient > 0 and cue.color or nil
  end
  if cue.hold == true then
    return elapsed >= upTicks
  end
  return elapsed >= upTicks + downTicks
end

---@param self BattleTimeline
---@param cue table<string, unknown> active ground bounce cue under advancement
---@return boolean finished
function CaptureActor.tickBallBounceCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
  if ball ~= nil then
    ball.visible = true
  end
  if elapsed >= CaptureActor.BOUNCE_TICKS then
    if ball ~= nil then
      ball.rotation = 0
      -- The sentinel row (dy 0xFF, frame 0) still forces its frame
      -- before ending, so the ball rests closed through the shakes.
      ball.drawableKey = CaptureActor.cellForFrameIndex(cue, cue.ballKey --[[@as string]], 0)
    end
    return true
  end
  if ball == nil then
    return false
  end
  for _, bounce in ipairs(BALL_BOUNCE_SOUNDS) do
    if elapsed == bounce.frame then
      emitSound(self, ballCue(bounce.symbol))
    end
  end
  -- Rows 0..19 apply; the sentinel row ends the bounce above.
  if elapsed <= #CaptureActor.BOUNCE_STEPS then
    local row = CaptureActor.BOUNCE_STEPS[elapsed]
    ball.y = ball.y + row[1]
    -- The bounce rows name forced animation frames (native
    -- SetAnimationFrame), not elapsed-time samples of the authored
    -- durations: confusing the two shows the wrong cell whenever the
    -- first cell lasts two or more ticks.
    ball.drawableKey = CaptureActor.cellForFrameIndex(cue, cue.ballKey --[[@as string]], row[2])
  end
  return false
end

-- Truncating C division for the wobble rotation: 0x1FFFE * dx / 360
-- truncates toward zero.
---@param dx integer applied X delta under rotation
---@return integer incremental 16-bit rotation
function CaptureActor.shakeRotation(dx)
  local scaled = 0x1FFFE * dx / 360
  if scaled >= 0 then
    return math.floor(scaled)
  end
  return math.ceil(scaled)
end

---@param self BattleTimeline
---@param cue table<string, unknown> active wobble cue under advancement
---@return boolean finished
function CaptureActor.tickBallShakeCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local row = cue.row --[[@as table<integer, integer>]]
  local total = CaptureActor.SHAKE_LEAD_TICKS + #row + 1
  local applied = elapsed - CaptureActor.SHAKE_LEAD_TICKS
  local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
  if ball ~= nil then
    -- The resting ball stays visible through the lead, the wobble, and
    -- the trail: only the X deltas and rotation animate it.
    ball.visible = true
  end
  if elapsed >= total then
    if ball ~= nil then
      ball.rotation = 0
    end
    return true
  end
  if ball == nil or applied < 1 or applied > #row then
    return false
  end
  local dx = row[applied]
  ball.x = ball.x + dx
  ball.rotation = (ball.rotation + CaptureActor.shakeRotation(dx)) % 0x10000
  if applied == CaptureActor.SHAKE_SOUND_TICK then
    emitSound(self, ballCue(BattleAudio.SINK_SOUNDS.shake))
  end
  return false
end

---@param self BattleTimeline
---@param cue table<string, unknown> active breakout open cue under advancement
---@return boolean finished
function CaptureActor.tickBallBreakoutOpenCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local ballKey = cue.ballKey --[[@as string]]
  local stage = self._openingPresentation
  local ball = stage ~= nil and stage.ballThrow or nil
  if ball == nil then
    return elapsed >= CaptureActor.BREAKOUT_ARC_TICKS + CaptureActor.BREAKOUT_OPEN_TICKS
  end
  -- Native BREAK_OUT runs two independent clocks from the same edge:
  -- the old capture ball retires after two cleanup frames while the
  -- fresh ThrowArcAndOpen actor already ticks its own stationary arc.
  -- Neither clock depends on deleting the other; the overlap is only
  -- the first two frames. The resting cleanup rides ballThrowOld
  -- until its retirement, then clears so no inactive actor lingers.
  assert(stage ~= nil, "breakout opens follow an installed opening")
  if elapsed <= 2 then
    local oldBall = stage.ballThrowOld
    if type(oldBall) ~= "table" then
      oldBall = {}
      stage.ballThrowOld = oldBall
    end
    oldBall.selector = "ball:" .. cue.oldBallKey --[[@as string]]
    oldBall.x = cue.oldX ~= nil and cue.oldX or cue.x
    oldBall.y = cue.oldY ~= nil and cue.oldY or cue.y
    oldBall.visible = true
    oldBall.rotation = 0
    oldBall.paletteFlash = nil
    oldBall.paletteFlashColor = nil
    -- The resting actor still runs its opening animation (anim 1).
    oldBall.drawableKey =
      CaptureActor.cellForFrameIndex({ opening = cue.oldOpening }, cue.oldBallKey --[[@as string]], 0)
    -- The fresh actor holds in place from the same edge (mode-1 setup
    -- + stationary arc), it does not appear only after the cleanup.
    ball.selector = cue.selector
    ball.x = cue.x
    ball.y = cue.y
    ball.visible = true
    ball.rotation = 0
    ball.paletteFlash = nil
    ball.paletteFlashColor = nil
    local freshOpening = cue.opening
    if
      type(freshOpening) == "table"
      and type(freshOpening.frames) == "table"
      and type(freshOpening.frames[1]) == "table"
      and type(freshOpening.frames[1].drawableKey) == "string"
    then
      ball.drawableKey = freshOpening.frames[1].drawableKey --[[@as string]]
    else
      ball.drawableKey = ballCellKey(ballKey, 0)
    end
    return false
  end
  -- The two-frame cleanup retired: clear the old actor instead of
  -- retaining an invisible record indefinitely.
  stage.ballThrowOld = nil
  local openElapsed = elapsed
  ball.selector = cue.selector
  ball.x = cue.x
  ball.y = cue.y
  ball.visible = true
  ball.rotation = 0
  if openElapsed <= CaptureActor.BREAKOUT_ARC_TICKS then
    -- ThrowArcAndOpen holds the foe ball in place (arcDuration 12,
    -- height 0) with no spin before the opening animation starts.
    ball.paletteFlash = nil
    ball.paletteFlashColor = nil
    local opening = cue.opening
    if
      type(opening) == "table"
      and type(opening.frames) == "table"
      and type(opening.frames[1]) == "table"
      and type(opening.frames[1].drawableKey) == "string"
    then
      ball.drawableKey = opening.frames[1].drawableKey --[[@as string]]
    else
      ball.drawableKey = ballCellKey(ballKey, 0)
    end
    return false
  end
  -- The opening animation runs with automatic advancement disabled:
  -- frame 1 until the event tick, then forced frame 2 with the white
  -- blend and opened=TRUE. The seal and BOWA2 start on that tick and
  -- overlap the ball task tail and the target growth.
  local openTick = openElapsed - CaptureActor.BREAKOUT_ARC_TICKS
  cue.openElapsed = openTick
  cue.openEventTick = CaptureActor.BREAKOUT_OPEN_EVENT_TICK
  cue.openEndTick = CaptureActor.BREAKOUT_OPEN_TICKS
  cue.openingStyle = "forced"
  cue.ballKey = ballKey
  ball.paletteFlash = openTick >= CaptureActor.BREAKOUT_OPEN_EVENT_TICK
      and ballFlashCoefficient(openTick, CaptureActor.BREAKOUT_OPEN_EVENT_TICK)
    or nil
  if openTick == CaptureActor.BREAKOUT_OPEN_EVENT_TICK then
    emitSound(self, ballCue(BattleAudio.SINK_SOUNDS.ballOpen))
    self._ballParticleStarts[#self._ballParticleStarts + 1] = {
      effect = "seal",
      ballKey = ballKey,
      battlerType = cue.battlerType,
      duration = 0,
    }
  end
  local frameKey = openBallFrameKey(cue)
  if frameKey ~= nil then
    ball.drawableKey = frameKey
  end
  -- Start the target growth on the same open-event edge as the seal so
  -- the effect never expands in an empty space: the growth advances in
  -- this cue alongside the ball tail, and the queued reveal continues
  -- (never restarts) it below. The occurrence also owns the
  -- animation-start edge: when growth reaches full scale the species
  -- animation restarts and the cry schedules here, not only when the
  -- queued tail becomes active, so the elapsed credit the reveal
  -- carries is already played.
  if openTick >= CaptureActor.BREAKOUT_OPEN_EVENT_TICK and type(cue.target) == "number" then
    local target = cue.target --[[@as integer]]
    local shown = self:_shown(target)
    -- Only the tinted send-out poofs through affine; an unstaged ball
    -- color leaves both this growth and the queued reveal on their
    -- unfaded path so headless fixtures without staged art stay exact.
    local attemptColor = self._ballFadeColor ~= nil and self._ballFadeColor(ballKey) or nil
    if shown ~= nil and type(attemptColor) == "number" then
      local growthTick = openTick - CaptureActor.BREAKOUT_OPEN_EVENT_TICK + 1
      cue.growthTick = growthTick
      -- Latch the native palette delay once at full scale from the
      -- live seal boundary: an idle seal selects the every-update
      -- fade while an active seal selects the every-other-update fade.
      -- A later seal retirement never reselects the rate.
      if cue.breakoutFadeDelay == nil and growthTick >= BattleTimeline.BALL_SCALE_TICKS + 1 then
        local sealIdle = false
        if self._particleIdleProbe ~= nil then
          sealIdle = self._particleIdleProbe() == true
        end
        cue.breakoutFadeDelay = sealIdle and 0 or 1
      end
      local fadeDelay = cue.breakoutFadeDelay
      if type(fadeDelay) ~= "number" then
        fadeDelay = 1
      end
      local growthCue = {
        elapsed = growthTick,
        duration = breakoutRevealDuration(fadeDelay),
        fadeColor = attemptColor,
        rowHeight = cue.growthRowHeight,
      }
      tickBallPoof(self, growthCue, shown, true)
      if shown.paletteFade ~= nil then
        shown.paletteFade.intensity = breakoutFadeIntensity(growthTick, fadeDelay)
      end
      cue.growthRowHeight = growthCue.rowHeight
      local animationAt = cue.animationAt
      if type(animationAt) ~= "number" then
        animationAt = BattleTimeline.BALL_SCALE_TICKS + 1
      end
      if cue.animStarted ~= true and growthTick >= animationAt then
        cue.animStarted = true
        if self._battleScene ~= false then
          shown.pictureAnimSeq = (type(shown.pictureAnimSeq) == "number" and shown.pictureAnimSeq or 0) + 1
        end
        if cue.sendOutCry ~= nil then
          local cryDelay = cue.cryDelay
          if type(cryDelay) ~= "number" then
            cryDelay = 8
          end
          self._pendingCries[#self._pendingCries + 1] = { cry = cue.sendOutCry, left = cryDelay }
        end
      end
      self._breakoutGrowth = self._breakoutGrowth or {}
      self._breakoutGrowth[target] = {
        tick = growthTick,
        rowHeight = growthCue.rowHeight,
        animStarted = cue.animStarted == true,
        fadeDelay = fadeDelay,
      }
    end
  end
  if openTick >= CaptureActor.BREAKOUT_OPEN_TICKS then
    ball.visible = false
    return true
  end
  return false
end

---@param self BattleTimeline
---@param cue table<string, unknown> active effect join cue under advancement
---@return boolean finished
function CaptureActor.tickParticlesIdleCue(self, cue)
  -- A deferred capture-open close retires on this join's edge: restore
  -- frame 0 as soon as the burst idles, while the join itself still
  -- gates the flash on the retirement.
  CaptureActor.closePendingCaptureBurst(self)
  -- A live mode-5 recall advances across the join: the ball keeps its
  -- forced cells while the burst retires, so the join gates both the
  -- particle retirement and the ball sequence before the incoming
  -- send-out.
  local recall = cue.combatant ~= nil and self._recallOpens[cue.combatant] or nil
  if type(recall) == "table" then
    CaptureActor.tickRecallOpen(self, cue.combatant)
    if recall.animDone ~= true then
      return false
    end
  end
  return CaptureActor.effectJoined(self, cue.elapsed --[[@as integer]], cue.minHold --[[@as integer]] or 0)
end

---@param self BattleTimeline
---@param cue table<string, unknown> active translucent fade cue under advancement
---@return boolean finished
function CaptureActor.tickBallFadeCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local ball = self._openingPresentation and self._openingPresentation.ballThrow or nil
  if ball ~= nil then
    if elapsed >= CaptureActor.FADE_TICKS then
      -- Retire the capture override with the actor: clearing the
      -- coefficients returns control to the ordinary scene blend
      -- instead of leaving a stale 0/16 global override through the
      -- post-fade hold and registration.
      ball.visible = false
      ball.fadeAlpha = nil
      ball.fadeBeta = nil
      ball.oamMode = nil
      return true
    end
    -- CaptureStateFadeOut starts A/B at 16/0, switches the ball OBJ
    -- to XLU, then decrements A and increments B: the first applied
    -- pair is 15/1, summing to 16 throughout the visible transition.
    local fadeA = math.max(0, 16 - elapsed)
    ball.visible = true
    ball.oamMode = "translucent"
    ball.fadeAlpha = fadeA
    ball.fadeBeta = 16 - fadeA
    return false
  end
  return elapsed >= CaptureActor.FADE_TICKS
end

---@param self BattleTimeline
---@param cue table<string, unknown> active weather-form transition
---@return boolean finished after mosaic-out reaches zero
local function tickFormChangeCue(self, cue)
  local elapsed = cue.elapsed --[[@as integer]]
  local shown = self:_shown(cue.combatant --[[@as integer]])
  if shown == nil or shown.activation ~= cue.activation then
    releaseFormChangeOverride(self, cue, true)
    return true
  end
  if elapsed <= 8 then
    shown.mosaicSize = elapsed + 1
  else
    shown.mosaicSize = 17 - elapsed
  end
  if elapsed == 8 then
    shown.form = cue.form
    shown.portraitSelector = cue.portraitSelector
    emitSound(self, effectCue(BattleAudio.SINK_SOUNDS.formChangeEnd))
  elseif elapsed == 16 then
    releaseFormChangeOverride(self, cue, false)
  end
  return elapsed >= 16
end

local function tickHitCue(_, cue)
  return cue.elapsed --[[@as integer]] >= BattleTimeline.HIT_TICKS
end

local function tickFaintCue(self, cue)
  local shown = self:_shown(cue.combatant --[[@as integer]])
  if shown == nil then
    return true
  end
  if
    cue.elevation --[[@as integer]]
    > 0
  then
    cue.elevation = math.max(0, cue.elevation --[[@as integer]] - 8)
    shown.shadowHeight = cue.elevation
    if cue.elevation > 0 then
      return false
    end
    shown.pictureVisible = true
    cue.sinkElapsed = 0
    return false
  end
  cue.sinkElapsed = (cue.sinkElapsed or 0) + 1
  local initialPictureHeight = math.max(0, 80 - (type(cue.sourceHeight) == "number" and cue.sourceHeight or 0))
  local pictureHeight = math.max(0, initialPictureHeight - cue.sinkElapsed * 8)
  shown.pictureHeight = pictureHeight
  shown.pictureYOffset = cue.sinkElapsed * 8
  if pictureHeight == 0 then
    shown.visible = false
    shown.pictureVisible = false
    return true
  end
  return false
end

local function tickHudSlideCue(self, cue)
  -- BattleHpBar_StartSlide/Task_BattleHpBarSlide: both boxes start
  -- 160 px off their own edge and slide 24 px per frame (7 ticks).
  local sliding = self:_shown(cue.combatant --[[@as integer]])
  if sliding == nil then
    return true
  end
  local player = sliding.side == 1
  local offset = (
    sliding.hudOffsetX --[[@as integer?]]
    or 0
  )
  if cue.direction == "in" then
    offset = player and math.max(0, offset - 24) or math.min(0, offset + 24)
    sliding.hudOffsetX = offset
    return offset == 0
  end
  offset = player and math.min(160, offset + 24) or math.max(-24, offset - 24)
  sliding.hudOffsetX = offset
  if offset == (player and 160 or -24) then
    sliding.hudVisible = false
    return true
  end
  return false
end

local function tickWithdrawCue(self, cue)
  -- A live mode-5 recall advances alongside the shrink: the ball runs
  -- its forced 0/2/1/0 cells while the mon fades, with the generic
  -- burst starting on the frame-2 edge, so the actor and the shrink
  -- share one wall clock instead of a static placeholder.
  CaptureActor.tickRecallOpen(self, cue.combatant --[[@as integer]])
  local shown = self:_shown(cue.combatant --[[@as integer]])
  if shown ~= nil and cue.captureAbsorb == true then
    -- A long opening burst still retires while the target already
    -- shrinks: close the ball on the actual retirement edge without
    -- gating entry on it.
    CaptureActor.closePendingCaptureBurst(self)
    -- Task_PokemonEnterBall tints toward the attempted ball, sets
    -- shadow affine, then shrinks -32 per update and moves Y upward by
    -- one pixel per update only while the remaining source height is
    -- nonzero, deleting the picture at zero scale. This branch owns the
    -- capture kind: cue.captureAbsorb selects it, never the presence of
    -- a fade color, so ordinary recall still runs tickBallPoof below.
    local step = cue.elapsed --[[@as integer]]
    local affine = math.max(0, 0x100 - 0x20 * step)
    local fadeColor = cue.fadeColor
    if type(fadeColor) == "number" then
      -- Pokepic_StartPaletteFade(..., 0, 16, 0, color) steps one unit
      -- per update toward the attempted-ball color.
      shown.paletteFade = { applied = true, targetColor = fadeColor, intensity = math.min(16, step) }
    else
      shown.paletteFade = nil
    end
    shown.shadowAffine = true
    if cue.baseYOffset == nil then
      cue.baseYOffset = shown.pictureYOffset or 0
      local appearance = self._faintAppearance and self._faintAppearance(shown) or nil
      local height = appearance ~= nil and appearance.height or 0
      if type(height) ~= "number" or height < 0 then
        height = 0
      end
      cue.absorbInitial = math.floor(height)
      cue.absorbMoved = 0
    end
    local base = cue.baseYOffset --[[@as integer]]
    local moved = cue.absorbMoved --[[@as integer]] or 0
    if affine < 0x100 then
      shown.affineMode = true
      shown.affineWidth = affine
      shown.affineHeight = affine
      -- Consume one unit of source height per shrink step while any
      -- remains; zero-height targets never displace.
      local initial = cue.absorbInitial --[[@as integer]] or 0
      if moved < initial then
        moved = moved + 1
        cue.absorbMoved = moved
      end
      shown.pictureYOffset = base - moved
    else
      shown.affineMode = nil
      shown.affineWidth = nil
      shown.affineHeight = nil
      shown.pictureYOffset = base
    end
    shown.visible = true
    if affine == 0 then
      shown.visible = false
      shown.paletteFade = nil
      shown.affineMode = nil
      shown.affineWidth = nil
      shown.affineHeight = nil
      shown.shadowAffine = nil
      shown.pictureYOffset = base
      return true
    end
  elseif shown ~= nil and cue.fadeColor ~= nil then
    tickBallPoof(self, cue, shown, false)
  end
  if
    cue.elapsed --[[@as integer]]
    >= cue.duration --[[@as integer]]
  then
    if shown ~= nil then
      shown.visible = false
      if cue.captureAbsorb == true then
        shown.affineMode = nil
        shown.affineWidth = nil
        shown.affineHeight = nil
        shown.shadowAffine = nil
        shown.paletteFade = nil
        if cue.baseYOffset ~= nil then
          shown.pictureYOffset = cue.baseYOffset
        else
          shown.pictureYOffset = nil
        end
      end
      if cue.keepHud == true then
        shown.hudVisible = true
      end
    end
    return true
  end
  return false
end

local function tickRevealCue(self, cue)
  local shown = self:_shown(cue.combatant --[[@as integer]])
  if shown ~= nil and cue.slideOffset ~= nil then
    -- Task_FollowMonSlideIn/SendOut places the follower full-size at
    -- once on the offscreen edge and slides it home linearly with
    -- move anim 41: show it once its lead hold (doubles second slot
    -- only) releases and travel it onto its row on the existing
    -- picture travel channel instead of hiding it for a vanish-length
    -- pop. The idle animation pose rides on top of travel downstream,
    -- so the slide composes with it exactly like every other
    -- displacement the renderer samples.
    local elapsed = cue.elapsed --[[@as integer]]
    local leadTicks = cue.slideLeadTicks or 0 --[[@as integer]]
    if elapsed <= leadTicks then
      shown.visible = false
      shown.pictureXOffset = nil
    elseif elapsed < leadTicks + BattleTimeline.FOLLOW_SLIDE_TICKS then
      shown.visible = true
      local remaining = leadTicks + BattleTimeline.FOLLOW_SLIDE_TICKS - elapsed
      shown.pictureXOffset = math.floor(cue.slideOffset * remaining / BattleTimeline.FOLLOW_SLIDE_TICKS + 0.5)
    else
      shown.visible = true
      shown.pictureXOffset = nil
    end
  elseif shown ~= nil and cue.fadeColor ~= nil then
    -- A breakout open already advanced this growth alongside the ball
    -- tail and owns the animation-start edge: continue from that
    -- single occurrence progress instead of snapping back to zero
    -- affine, and inherit its started flag so the cry and cell restart
    -- are not credited twice. The stored tick is consumed once here.
    if cue.elapsed == 1 and self._breakoutGrowth ~= nil then
      local progress = self._breakoutGrowth[
        cue.combatant --[[@as integer]]
      ]
      if type(progress) == "table" and type(progress.tick) == "number" and progress.tick > 1 then
        cue.elapsed = progress.tick + 1
        if progress.rowHeight ~= nil then
          cue.rowHeight = progress.rowHeight
        end
        if type(progress.fadeDelay) == "number" then
          cue.breakoutFadeDelay = progress.fadeDelay
          local slowDuration = breakoutRevealDuration(progress.fadeDelay)
          if
            cue.duration --[[@as integer]]
            < slowDuration
          then
            cue.duration = slowDuration
          end
        end
        if progress.animStarted == true then
          cue.animStarted = true
          cue.sendOutCry = nil
        end
      end
      self._breakoutGrowth[
        cue.combatant --[[@as integer]]
      ] = nil
    end
    tickBallPoof(self, cue, shown, true)
    if type(cue.breakoutFadeDelay) == "number" and shown.paletteFade ~= nil then
      shown.paletteFade.intensity = breakoutFadeIntensity(cue.elapsed --[[@as integer]], cue.breakoutFadeDelay)
    end
  end
  -- Send-out animation starts where the source starts it: as the poof
  -- finishes growing (Task_PokemonSlideIn plays the mon animation once
  -- the affine scale completes), or as the follower slide lands
  -- (Task_FollowMonSlideIn cries once move anim 41 retires), never over
  -- the throw. The cry is armed here but voices after its species delay
  -- through the side-channel countdown, even past a short reveal, like
  -- the scheduled source cry. Scene Off plays no animation but keeps
  -- the delayed cry.
  local animationAt = cue.animationAt
  if type(animationAt) ~= "number" then
    animationAt = cue.slideOffset ~= nil and cue.duration --[[@as integer]] or BattleTimeline.BALL_SCALE_TICKS + 1
  end
  if
    cue.animStarted ~= true
    and cue.elapsed --[[@as integer]]
      >= animationAt
  then
    cue.animStarted = true
    -- Restart the cell and scripted tasks here so the screen replays
    -- them on arrival instead of running a lazily started task out
    -- during the poof or slide.
    if self._battleScene ~= false and shown ~= nil then
      shown.pictureAnimSeq = (type(shown.pictureAnimSeq) == "number" and shown.pictureAnimSeq or 0) + 1
    end
    if cue.sendOutCry ~= nil then
      local cryDelay = cue.cryDelay
      if type(cryDelay) ~= "number" then
        cryDelay = 8
      end
      self._pendingCries[#self._pendingCries + 1] = { cry = cue.sendOutCry, left = cryDelay }
    end
  end
  if
    cue.elapsed --[[@as integer]]
    >= cue.duration --[[@as integer]]
  then
    if shown ~= nil then
      shown.visible = true
      if cue.slideOffset ~= nil then
        shown.pictureXOffset = nil
      end
    end
    return true
  end
  return false
end

local function tickExpCue(self, cue)
  local shown = self:_shown(cue.combatant --[[@as integer]])
  local duration = cue.duration --[[@as integer]]
  local progress = math.min(1, cue.elapsed --[[@as integer]] / math.max(1, duration --[[@as integer]]))
  local startExp = cue.startExp --[[@as integer]]
  local targetExp = cue.targetExp --[[@as integer]]
  local targetLevel = cue.targetLevel --[[@as integer]]
  if type(startExp) ~= "number" or type(targetExp) ~= "number" then
    return cue.elapsed --[[@as integer]] >= duration
  end
  local value = startExp + (targetExp - startExp) * progress
  if progress >= 1 then
    value = targetExp
  end
  if shown ~= nil then
    shown.exp = math.floor(value + 0.5)
    if progress >= 1 and type(targetLevel) == "number" then
      shown.level = targetLevel
    end
  end
  if
    cue.elapsed --[[@as integer]]
    >= cue.soundStopTicks --[[@as integer]]
  then
    emitSound(self, { kind = "stop-effect", voiceKey = cue.soundKey })
    return true
  end
  return false
end

-- Retires the mode-5 recall ball actor after its burst join: the ball
-- hid only once the withdraw shrink and the generic effect both
-- retired, so the actor never leaks into the incoming send-out.
---@param self BattleTimeline
---@param cue table<string, unknown> recall retirement cue under advancement
---@return boolean finished
local function tickBallRecallEndCue(self, cue)
  local combatant = cue.combatant --[[@as integer]]
  self._recallOpens[combatant] = nil
  local stage = self._openingPresentation
  local balls = stage ~= nil and stage.recallBalls or nil
  if balls ~= nil then
    balls[combatant] = nil
  end
  return true
end

---@param self BattleTimeline
---@param cue table<string, unknown> enemy trainer slide under advancement
---@return boolean finished
local function tickTrainerSlideCue(self, cue)
  local slide = assert(self._openingPresentation, "trainer slides follow an installed opening").trainerSlides[
    cue.slideIndex --[[@as integer]]
  ]
  -- Task_TrainerSlideIn/Out advance their state on the arriving frame and
  -- report BattleController_EmitCommandComplete from the END state one
  -- frame later; the script's Wait releases on that report.
  local arrived = slide.visible ~= true
  if cue.direction == "in" then
    arrived = slide.phase == "intro-settle"
  end
  if not arrived then
    return false
  end
  if cue.arrived ~= true then
    cue.arrived = true
    return false
  end
  return true
end

---@param self BattleTimeline
---@param cue table<string, unknown> concurrent health-box slide-out under advancement
---@return boolean finished
local function tickHudSlideGroupCue(self, cue)
  local finished = true
  for _, id in
    ipairs(cue.combatants --[[@as integer[] ]])
  do
    local shown = self:_shown(id)
    if shown ~= nil and shown.hudVisible ~= false then
      finished = tickHudSlideCue(self, { combatant = id, direction = "out" }) and finished
    end
  end
  return finished
end

local TICK_CUE_HANDLERS = {
  ["native-effect"] = tickNativeEffectCue,
  ["message"] = tickMessageCue,
  ["sound"] = tickSoundCue,
  ["ball-particles"] = tickImmediateCue,
  ["ball-recall-end"] = tickBallRecallEndCue,
  ["particles-idle"] = CaptureActor.tickParticlesIdleCue,
  ["ball-capture-open"] = CaptureActor.tickBallCaptureOpenCue,
  ["ball-flash"] = CaptureActor.tickBallFlashCue,
  ["ball-bounce"] = CaptureActor.tickBallBounceCue,
  ["ball-shake"] = CaptureActor.tickBallShakeCue,
  ["ball-breakout-open"] = CaptureActor.tickBallBreakoutOpenCue,
  ["ball-fade"] = CaptureActor.tickBallFadeCue,
  ["stats-window"] = tickStatsWindowCue,
  ["opening-presentation"] = tickImmediateCue,
  ["trainer-exit"] = tickTrainerExitCue,
  ["trainer-slide"] = tickTrainerSlideCue,
  ["ball-throw"] = tickBallThrowCue,
  ["safari-throw"] = CaptureActor.tickSafariThrowCue,
  ["ball-flight"] = tickBallFlightCue,
  ["wait"] = tickWaitCue,
  ["form-change"] = tickFormChangeCue,
  ["form-sprite"] = tickWaitCue,
  ["hp"] = tickHpCue,
  ["hit"] = tickHitCue,
  ["faint"] = tickFaintCue,
  ["hud-slide"] = tickHudSlideCue,
  ["hud-slide-group"] = tickHudSlideGroupCue,
  ["withdraw"] = tickWithdrawCue,
  ["reveal"] = tickRevealCue,
  ["exp"] = tickExpCue,
  ["status"] = tickImmediateCue,
}

local function tickCue(self, cue, soundComplete, printerCallback)
  local handler = TICK_CUE_HANDLERS[cue.kind]
  if handler ~= nil then
    return handler(self, cue, {
      soundComplete = soundComplete,
      printerCallback = printerCallback,
    })
  end
  return true
end

-- Runs concurrently issued controller commands side by side: each lane
-- advances its own cue sequence on the shared tick exactly as the serial
-- player would (sounds start without consuming the tick), and the group
-- finishes once every lane drained.
---@param self BattleTimeline
---@param cue table<string, unknown> parallel group under advancement
---@param ctx table<string, unknown> tick collaborators
---@return boolean finished
local function tickParallelCue(self, cue, ctx)
  local finished = true
  for _, lane in
    ipairs(cue.lanes --[[@as { cues: table<integer, table<string, unknown>>, active: table<string, unknown>? }[] ]])
  do
    while true do
      local active = lane.active
      if active == nil then
        active = table.remove(lane.cues, 1)
        if active == nil then
          break
        end
        startCue(self, active)
        if active.kind ~= "sound" then
          lane.active = active
        end
      end
      if active.kind ~= "sound" then
        active.elapsed = (active.elapsed or 0) + 1
        if tickCue(self, active, ctx.soundComplete, ctx.printerCallback) then
          lane.active = nil
        end
        finished = finished and lane.active == nil and #lane.cues == 0
        break
      end
    end
  end
  return finished
end

TICK_CUE_HANDLERS["parallel"] = tickParallelCue

-- Tick handlers for the experience-bar completion cues.
do
  local ExperienceCues = {}

  -- Task_ExpBarFullFlash: the box palette blends toward RGB(5,29,28) up by
  -- two per frame to ten and back down to zero, restores its palette on the
  -- next frame, and Task_PlayExpBarFullFlash reports completion one frame
  -- after that.
  ---@param self BattleTimeline
  ---@param cue table<string, unknown> full-bar flash under advancement
  ---@return boolean finished
  function ExperienceCues.expFlash(self, cue)
    local elapsed = cue.elapsed --[[@as integer]]
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown ~= nil then
      local coefficient = elapsed <= 5 and 2 * elapsed or 20 - 2 * elapsed
      shown.hudFlash = coefficient > 0 and coefficient or nil
    end
    return elapsed >= 12
  end

  TICK_CUE_HANDLERS["exp-flash"] = ExperienceCues.expFlash

  -- BattleController_EmitRefreshHealthbar after the level-up effects: the
  -- box prints its new level and keeps any full gauge it already drew.
  ---@param self BattleTimeline
  ---@param cue table<string, unknown> level refresh under advancement
  ---@return boolean finished
  function ExperienceCues.levelRefresh(self, cue)
    local shown = self:_shown(cue.combatant --[[@as integer]])
    if shown ~= nil then
      if type(cue.level) == "number" then
        shown.level = cue.level
      end
      if type(cue.maxHp) == "number" then
        shown.maxHp = cue.maxHp
      end
      if cue.gauge ~= nil then
        shown.expGaugeFull = cue.gauge == true or nil
      end
    end
    return true
  end

  TICK_CUE_HANDLERS["level-refresh"] = ExperienceCues.levelRefresh
end

-- Advances the player by accepted presentation seconds. Only whole
-- source ticks run cues, one cue at a time; a cue needing an
-- unavailable image holds the clock without advancing.
---@param dt number accepted presentation seconds
---@param isAvailable (fun(key: string): boolean)? image availability probe, all available when absent
---@param soundComplete (fun(cue: table<string, unknown>): boolean)? completion probe for held sound cues
---@param printerCallback (fun(messageId: integer, callback: integer, controlIndex: integer): boolean)? source printer callback dispatcher
function BattleTimeline:update(dt, isAvailable, soundComplete, printerCallback)
  assert(type(dt) == "number" and dt == dt and dt >= 0, "the cue player advances on accepted seconds")
  self._accum = self._accum + dt
  -- A completed narration page owns the line through the tick its hold
  -- completes: the page stays up while nothing else has run yet, and
  -- ownership transfers to the next cue without losing a tick.
  if self._active ~= nil and self._active.finished == true then
    self._active = nil
  end
  local step = SourceTick.DT
  while self._accum + SOURCE_TICK_EPSILON >= step do
    if self._active == nil then
      local next = self._queue[1]
      if next == nil then
        self._accum = 0
        break
      end
      if not cueReady(next, isAvailable) then
        self._accum = 0
        break
      end
      tickTrainerSlides(self)
      table.remove(self._queue, 1)
      self._active = next
      startCue(self, next)
      local nextSound = next.kind == "sound" and next.cue or nil
      if type(nextSound) == "table" and nextSound.waitForVoice == true and soundComplete ~= nil then
        self._accum = self._accum - step
        tickOpeningTracks(self)
        if math.abs(self._accum) < SOURCE_TICK_EPSILON then
          self._accum = 0
        end
        next.elapsed = 1
        break
      elseif next.kind == "sound" or next.kind == "opening-presentation" then
        self._active = nil
      else
        self._accum = self._accum - step
        tickOpeningTracks(self)
        if math.abs(self._accum) < SOURCE_TICK_EPSILON then
          self._accum = 0
        end
        next.elapsed = (next.elapsed or 0) + 1
        if tickCue(self, next, soundComplete, printerCallback) then
          if next.kind == "message" then
            next.finished = true
          else
            self._active = nil
          end
        end
      end
    else
      local current = assert(self._active, "advancement consumes its active cue")
      if current.finished == true then
        -- The retained page transfers ownership within the same update:
        -- drop it here so the next cue starts without losing a tick.
        self._active = nil
      else
        if not cueReady(current, isAvailable) then
          self._accum = 0
          break
        end
        tickTrainerSlides(self)
        local currentSound = current.kind == "sound" and current.cue or nil
        if type(currentSound) == "table" and currentSound.waitForVoice == true then
          if soundComplete ~= nil and soundComplete(currentSound) ~= true then
            self._accum = 0
            break
          end
          self._accum = self._accum - step
          tickOpeningTracks(self)
          if math.abs(self._accum) < SOURCE_TICK_EPSILON then
            self._accum = 0
          end
          self._active = nil
        else
          self._accum = self._accum - step
          tickOpeningTracks(self)
          if math.abs(self._accum) < SOURCE_TICK_EPSILON then
            self._accum = 0
          end
          local elapsed = current.elapsed
          assert(type(elapsed) == "number", "active cues carry their elapsed ticks")
          current.elapsed = elapsed + 1
          if tickCue(self, current, soundComplete, printerCallback) then
            if current.kind == "message" then
              current.finished = true
            else
              self._active = nil
            end
          end
        end
      end
    end
  end
end

-- Completes the revealed page (or advances to the next one) for an
-- acknowledgement edge. The edge is always consumed while narration is
-- active so it never leaks into command input. An edge that finishes a
-- running reveal never acknowledges in the same edge; only an edge on a
-- fully revealed final ackable page reports its completion.
---@return boolean consumed
---@return boolean completedFinalPage true exactly on the explicit final-page acknowledgment
function BattleTimeline:ack()
  local current = self._active
  if current == nil then
    -- An edge arriving before the clock starts its narration still
    -- belongs to that page when the page is already queued first.
    local head = self._queue[1]
    if head ~= nil and head.kind == "stats-window" then
      table.remove(self._queue, 1)
      self._active = head
      current = head
    elseif head == nil or head.kind ~= "message" then
      return false, false
    else
      table.remove(self._queue, 1)
      self._active = head
      startCue(self, head)
      current = head
    end
  end
  if current.kind == "stats-window" then
    current.acknowledged = true
    local finalPage = current.page == "total"
    self._active = nil
    return true, finalPage
  end
  -- A BtlCmd_WaitButtonABTime-style beat ends early on acknowledgement,
  -- matching the retail button skip; task frame counters ignore input.
  if current.kind == "wait" and current.skippable == true then
    current.elapsed = current.duration
    return true, false
  end
  if current.kind ~= "message" then
    return false, false
  end
  -- A scrolling window or a printer control at the cursor keeps the
  -- printer busy: the edge is consumed without effect.
  if current.scrollRemaining ~= nil then
    return true, false
  end
  local pages = current.pages --[[@as BattleStagedText.Page[] ]]
  local page = pages[
    current.page --[[@as integer]]
  ].text
  local glyphs = {}
  for char in Utf8Glyphs.iter(page) do
    glyphs[#glyphs + 1] = char
  end
  local revealed = current.revealedCount or 0
  local boundary = #glyphs
  local controls = current.printerControls --[[@as table<integer, table<string, unknown>>?]]
  local pending = controls ~= nil and controls[current.printerControlIndex or 1] or nil
  if pending ~= nil then
    local at = pending.glyphIndex --[[@as integer]]
    if at <= revealed then
      return true, false
    end
    -- Acceleration prints up to the next control, never past it.
    boundary = math.min(boundary, at)
  end
  if revealed < boundary then
    current.revealedCount = boundary
    current.delayCounter = 0
    self._message = table.concat(glyphs, "", 1, boundary)
    return true, false
  end
  if
    current.page --[[@as integer]]
    < #pages
  then
    Printer.turnPage(current)
    return true, false
  end
  if current.ackable == true then
    -- The same edge never both accelerates and acknowledges: arrival
    -- here means the final page was already fully revealed, so this
    -- edge is the explicit acknowledgment. A repeated edge on an
    -- already acknowledged page consumes without completing again.
    if current.acknowledged == true then
      return true, false
    end
    current.acknowledged = true
    return true, true
  end
  -- Explicit source waits usually ignore dialogue input, but a native
  -- WaitButtonABTime-style hold ends early on acknowledgement.
  if current.ackSkipsHold == true and (current.slideCombatant == nil or current.slideDone == true) then
    current.hold = current.holdTicks --[[@as integer]]
  end
  return true, false
end

---@return boolean true when no cue is waiting or consuming ticks
function BattleTimeline:settled()
  if #self._queue ~= 0 then
    return false
  end
  local current = self._active
  if current == nil then
    return true
  end
  -- A retained page owns only its completion tick: it schedules no
  -- further work, so exact source waits still settle on time.
  return current.finished == true
end

---@return boolean true while a cue is waiting or consuming ticks
function BattleTimeline:busy()
  if #self._queue > 0 then
    return true
  end
  local current = self._active
  -- A retained page schedules no further work: like settled, busyness
  -- ignores the owned completion tick so drains keep their cadence.
  return current ~= nil and current.finished ~= true
end

-- The event-time safari counter exactly as last drained: the
-- opening stock until the spend cue runs, then each spent count in
-- delivery order. Nil outside safari launches.
---@return integer? presented safari ball counter
function BattleTimeline:safariBalls()
  return self._presentedSafariBalls
end

-- The event-time contest counter exactly as last drained: the
-- opening stock until the spend cue runs, then each spent count in
-- delivery order. Nil outside contest launches.
---@return integer? presented sport-ball counter
function BattleTimeline:sportBalls()
  return self._presentedSportBalls
end

-- Detached displayed battler facts. A caller-owned destination list is
-- rewritten in place (its records reused), so a per-frame reader keeps one
-- list instead of allocating fresh copies; without one the copy is fresh.
---@param into table<integer, table<string, unknown>>? caller-owned list rewritten in place
---@return table<integer, table<string, unknown>> displayed battler facts, player side first
function BattleTimeline:battlers(into)
  local out = into or {}
  local count = 0
  for _, id in ipairs(self._order) do
    local shown = self._battlers[id]
    if shown ~= nil then
      count = count + 1
      local record = out[count]
      if type(record) ~= "table" then
        record = {}
      end
      out[count] = copyValue(shown, record)
    end
  end
  for index = #out, count + 1, -1 do
    out[index] = nil
  end
  return out
end

-- Hands over the ball particle effects whose cues started since the last
-- call, in start order: `effect` is "seal", "burst" or "click", the seal
-- names its `battlerType`, the others the ball's source-pixel `x`/`y`.
---@return table<string, unknown>[] starts
function BattleTimeline:takeBallParticleStarts()
  local starts = self._ballParticleStarts
  self._ballParticleStarts = {}
  return starts
end

---@return table<string, boolean> ball keys of queued, not yet started ball particle cues
function BattleTimeline:queuedParticleBalls()
  local keys = {}
  for _, cue in ipairs(self._queue) do
    -- Capture-actor cues start their bursts/seals through the tick's
    -- particle-start handoff, not through ball-particles cues, but their
    -- textures still warm while queued like the legacy burst cues.
    if cue.started ~= true and type(cue.ballKey) == "string" then
      if cue.kind == "ball-particles" or cue.kind == "ball-capture-open" or cue.kind == "ball-breakout-open" then
        keys[
          cue.ballKey --[[@as string]]
        ] = true
      end
    end
  end
  return keys
end

-- Detached visibility facts for the current intro stage. A caller-owned
-- destination is rewritten in place instead of allocating a fresh copy.
---@param into table<string, unknown>? caller-owned table rewritten in place
---@return table<string, unknown>? detached visibility facts for the current intro stage
function BattleTimeline:openingPresentation(into)
  if self._openingPresentation == nil then
    return nil
  end
  return copyValue(self._openingPresentation, into)
end

-- The current intro-stage visibility facts as owned by the timeline: a
-- read-only borrow for per-frame readers that never mutate or retain it.
---@return table<string, unknown>? borrowed visibility facts for the current intro stage
function BattleTimeline:borrowOpeningPresentation()
  return self._openingPresentation
end

-- Stages the encounter palette source buffers behind the task evaluator:
-- the owning screen derives them once from its staged battle scene while
-- covered. A source staged before the opening builds the evaluator with
-- the installed opening kind; a source arriving after the opening but
-- before the task's first tick builds it from that same kind. Sources
-- arriving once the task runs never rebuild the running evaluator.
-- Safe to repeat with the staged buffers.
---@param self BattleTimeline
---@param source BattleEncounterPalette.Source staged source palette buffers and fill
function BattleTimeline:stageEncounterSource(source)
  assert(type(source) == "table", "staged encounter sources arrive as records")
  self._encounterSource = source
  if self._encounterPalette ~= nil then
    return
  end
  local track = self._encounterAnimation
  if track ~= nil and track.elapsed ~= 0 then
    return
  end
  if self._openingPresentation == nil then
    return
  end
  self._encounterPalette = BattleEncounterPalette.new({
    battleType = assert(source.restoreType, "staged encounter palettes carry their accepted native restore class"),
    source = source,
  })
end

-- Drops a not-yet-started encounter task when the owning screen lands a
-- scene without any staged encounter systems: envelope-less direct-driven
-- screens stage scene art but never the two SPL systems, so there is no
-- Task_PlayEncounterAnimation to replay and the settled battle renders
-- without source frames, voices, or palette state. Only applies before
-- the first task tick; a ticking task is unaffected, and a table that
-- claims systems but misses a required start index still fails loudly in
-- the screen router. Safe to repeat.
---@param self BattleTimeline
function BattleTimeline:cancelEncounterTask()
  local track = self._encounterAnimation
  if track ~= nil and track.elapsed == 0 then
    self._encounterAnimation = nil
    self._encounterPalette = nil
  end
end

-- Receives the second emitter system's started/active status from the
-- owning screen after it steps both particle systems on the same fixed
-- tick; the encounter task reads it on its next tick. Screen-facing only:
-- timeline drivers without a screen never report, and the task then keeps
-- its frame count instead of ending on the clock alone. Safe to repeat
-- and to call after disposal.
---@param self BattleTimeline
---@param secondStarted boolean true once the second staged set started
---@param secondActive boolean true while the second system runs active emitters
function BattleTimeline:reportEncounterEmitterState(secondStarted, secondActive)
  local track = self._encounterAnimation
  if track == nil then
    return
  end
  track.secondStarted = secondStarted == true
  track.secondActive = secondActive == true
end

---@return string currently displayed narration page, possibly empty
function BattleTimeline:message()
  return self._message
end

-- Pixels the displayed page has scrolled up while a \f scroll runs; the
-- page's next line enters from below once it reaches a full line.
---@return integer upward text offset inside the message window
function BattleTimeline:messageScroll()
  return self._messageScroll
end

---@return integer stable identity of the displayed narration
function BattleTimeline:messageId()
  return self._messageId
end

---@return boolean true while an event narration cue owns the message line
function BattleTimeline:messageActive()
  return self._active ~= nil and self._active.kind == "message"
end

---@return table<string, unknown>? detached active level-up page
function BattleTimeline:levelUpStats()
  local current = self._active
  if current == nil or current.kind ~= "stats-window" then
    return nil
  end
  return { level = current.level, page = current.page, rows = copyValue(current.rows) }
end

---@param id integer combatant identity under recoil
---@return integer horizontal logical-pixel displacement for the current tick
function BattleTimeline:shake(id)
  local current = self._active
  if current == nil or current.kind ~= "hit" or current.combatant ~= id then
    return 0
  end
  local step = (current.elapsed or 1) % BattleTimeline.HIT_TICKS
  local pattern = { 0, 1, 2, 1, 0, 0 }
  local offset = pattern[step + 1] or 0
  if offset > BattleTimeline.HIT_DISPLACEMENT then
    offset = BattleTimeline.HIT_DISPLACEMENT
  end
  return offset
end

---@return string[] recorded unknown-effect occurrences
function BattleTimeline:diagnostics()
  return copyValue(self._diagnostics) --[[@as string[] ]]
end

-- Queues one product-owned narration page outside event translation:
-- the opening encounter, send-out, and terminal result texts.
---@param text string narration wording under presentation
---@param ackable boolean true when the page waits for acknowledgement instead of holding
---@param holdTicks integer? explicit post-text hold in internal ticks, defaulting to the narration hold
---@param printerControls table<integer, table<string, unknown>>? source controls at glyph boundaries
---@return integer stable narration identity
function BattleTimeline:announce(text, ackable, holdTicks, printerControls)
  assert(type(text) == "string" and text ~= "", "announced narration carries its wording")
  if holdTicks ~= nil then
    assert(
      type(holdTicks) == "number" and holdTicks % 1 == 0 and holdTicks >= 0,
      "announced holds stay finite nonnegative integers"
    )
  end
  local pages = BattleStagedText.pages(text)
  if printerControls ~= nil then
    Printer.assertControls(text, printerControls)
  end
  self._messageSeq = self._messageSeq + 1
  local id = self._messageSeq
  enqueue(self, {
    kind = "message",
    text = text,
    id = id,
    pages = pages,
    page = 1,
    revealed = 0,
    hold = 0,
    holdTicks = holdTicks,
    ackable = ackable == true,
    printerControls = printerControls and copyValue(printerControls) or nil,
  })
  return id
end

-- Queues one BtlCmd_TrainerSlideIn/TrainerSlideOut of an opposing
-- trainer. A slide-in holds until every frame of the recreated sprite's
-- first sequence resolves, so the moving trainer is always drawable.
---@param self BattleTimeline
---@param direction "in"|"out"
---@param trainer integer one-based opposing trainer in opening order
local function enqueueTrainerSlide(self, direction, trainer)
  local state = assert(self._openingPresentation, "trainer slides follow an installed opening")
  local slideIndex, seen = nil, 0
  for index, slide in
    ipairs(state.trainerSlides --[[@as table<integer, table<string, unknown>>]])
  do
    if slide.role == "foe" then
      seen = seen + 1
      if seen == trainer then
        slideIndex = index
      end
    end
  end
  assert(slideIndex ~= nil, "trainer slides move an opening enemy trainer")
  local cue = { kind = "trainer-slide", direction = direction, slideIndex = slideIndex }
  if direction == "in" then
    local selector = state.trainerSlides[slideIndex].selector --[[@as string]]
    local entry = assert(self._trainerPictures[selector], "slid trainers use staged source frame metadata")
    local animation = assert(entry.animation, "trainer metadata carries its first source sequence")
    local keys = {} ---@type string[]
    for _, frame in
      ipairs(animation.frames --[[@as table<integer, table<string, unknown>>]])
    do
      keys[#keys + 1] = assert(frame.drawableKey, "trainer frames name their drawable") --[[@as string]]
    end
    cue.requiresImages = keys
  end
  enqueue(self, cue)
end

-- subscript_0041_TrainerMessage: the opposing trainer slides in, prints
-- its message, holds it through WaitButtonABTime 60 (acknowledgement
-- ends the hold early), and slides back out.
---@param text string trainer message wording
function BattleTimeline:interjectTrainer(text)
  assert(type(text) == "string" and text ~= "", "trainer interjections carry their wording")
  enqueueTrainerSlide(self, "in", 1)
  enqueueMessage(self, text, false, 60, true)
  enqueueTrainerSlide(self, "out", 1)
end

-- subscript_0004_BattleWin: the defeated opposing trainer slides back in
-- ahead of its lose speech and stays on screen through the payout.
---@param trainer integer one-based opposing trainer in opening order
function BattleTimeline:slideTrainerIn(trainer)
  enqueueTrainerSlide(self, "in", trainer)
end

-- BtlCmd_TrainerSlideOut of one opposing trainer.
---@param trainer integer one-based opposing trainer in opening order
function BattleTimeline:slideTrainerOut(trainer)
  enqueueTrainerSlide(self, "out", trainer)
end

-- subscript_0005_BattleLose ahead of a trainer's win speech: RecallPokemon
-- for each enemy battler still holding health, then HealthbarSlideOut
-- BATTLER_CATEGORY_ENEMY.
function BattleTimeline:recallEnemies()
  local enemies = {} ---@type integer[]
  local recalled = {} ---@type integer[]
  for _, id in ipairs(self._order) do
    local shown = self._battlers[id]
    if shown ~= nil and self._addressing[id] ~= "own" then
      enemies[#enemies + 1] = id
      local hp = shown.hp --[[@as integer]]
      if shown.visible == true and hp > 0 then
        recalled[#recalled + 1] = id
      end
    end
  end
  if #recalled == 1 then
    enqueueRecall(self, recalled[1])
  elseif #recalled > 1 then
    -- Both RecallPokemon commands run before one Wait: each recall plays
    -- in its own lane and the group finishes with the slower one.
    local queue = self._queue
    local lanes = {} ---@type { cues: table<integer, table<string, unknown>>, active: table<string, unknown>? }[]
    local images = {} ---@type string[]
    for _, id in ipairs(recalled) do
      self._queue = {}
      enqueueRecall(self, id)
      lanes[#lanes + 1] = { cues = self._queue, active = nil }
      -- The group holds on each recalled picture, as each withdraw would.
      local image = self:_imageKeyFor(id)
      if type(image) == "string" then
        images[#images + 1] = image
      end
    end
    self._queue = queue
    enqueue(self, { kind = "parallel", lanes = lanes, requiresImages = images })
  end
  -- One HealthbarSlideOut command slides every enemy box at once.
  local boxes = {} ---@type integer[]
  for _, id in ipairs(enemies) do
    if self._battlers[id].hudVisible ~= false then
      boxes[#boxes + 1] = id
    end
  end
  if #boxes > 0 then
    enqueue(self, { kind = "hud-slide-group", combatants = boxes })
  end
end

-- One printed terminal page and its source hold, possibly empty: a
-- trainer speech whose pair is missing prints the emptied buffer
-- (GetTrainerMessageByIdPair String_SetEmpty) and still waits.
---@param text string printed wording, empty for an emptied buffer
---@param holdTicks integer source hold after the print
function BattleTimeline:announcePrinted(text, holdTicks)
  assert(type(text) == "string", "printed pages carry their wording")
  assert(type(holdTicks) == "number" and holdTicks % 1 == 0 and holdTicks >= 0, "printed pages carry a source hold")
  enqueueMessage(self, text, false, holdTicks)
end

-- Drains the queued one-shot sound cues in order. Playback
-- availability never gates a cue; the screen routes each cue to its
-- audio boundary and drops the results.
---@return table<integer, table<string, unknown>> typed sound cues in cue-start order
function BattleTimeline:drainSounds()
  local sounds = self._pendingSounds
  self._pendingSounds = {}
  return sounds
end

---@return integer[] player-first combatant identities known to the player
function BattleTimeline:order()
  return copyValue(self._order) --[[@as integer[] ]]
end

-- Reconciles one final-view battler record: exact numbers always,
-- visibility never. Hidden battlers stay hidden until an explicit
-- reveal; unknown activations install hidden.
---@param record table<string, unknown> detached final-view battler record
---@param known boolean true when the identity already plays
function BattleTimeline:reconcileBattler(record, known)
  local id = record.combatant --[[@as integer]]
  if known and self._battlers[id] ~= nil then
    local shown = self._battlers[id] --[[@as table<string, unknown>]]
    shown.hp = record.hp
    shown.maxHp = record.maxHp
    shown.name = record.name
    shown.level = record.level
    shown.exp = record.experience
    shown.condition = record.condition
    shown.moves = copyValue(record.moves)
    if record.gender == "male" or record.gender == "female" or record.gender == "genderless" then
      shown.gender = record.gender
    else
      shown.gender = nil
    end
    if type(record.caught) == "boolean" then
      shown.caught = record.caught
    else
      shown.caught = nil
    end
    if type(record.height) == "number" then
      shown.height = record.height
    else
      shown.height = nil
    end
    if record.substitute == true then
      shown.substitute = true
    else
      shown.substitute = nil
    end
    if type(record.form) == "number" then
      shown.form = record.form
    end
    if type(record.portraitSelector) == "string" and record.portraitSelector ~= "" then
      shown.portraitSelector = record.portraitSelector
    else
      shown.portraitSelector = nil
    end
    -- Slot identity follows only when no withdrawal, reveal or faint
    -- cue for this combatant is still queued or playing: a withdrawn
    -- record keeps its old slot until its withdrawal cue hides it,
    -- and a new occupant takes its slot on its reveal cue. Health and
    -- name reconciliation never moves a slot and never changes
    -- visibility; cue owns that.
    if not slotGated(self, id) and record.active ~= false then
      if type(record.position) == "number" then
        shown.position = record.position
      end
      if type(record.activation) == "number" then
        shown.activation = record.activation
      end
    end
    checkSlotClaims(self)
  elseif not known then
    self._battlers[id] = displayedOf(record)
    self._battlers[id].visible = false
    local seen = false
    for _, knownId in ipairs(self._order) do
      if knownId == id then
        seen = true
      end
    end
    if not seen then
      self._order[#self._order + 1] = id
    end
  end
end

return BattleTimeline
