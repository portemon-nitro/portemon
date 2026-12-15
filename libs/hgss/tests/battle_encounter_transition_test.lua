local Assert = require("tests.support.Assert")
local BattleEncounterTransition = require("libs.hgss.src.transition.BattleEncounterTransition")
local TransitionFamilyFactory = require("libs.hgss.src.transition.TransitionFamilyFactory")

local T = {}

---@param messages string[]? message keys the selected route prints
local function fixture(messages)
  local event = nil
  local launched = nil
  local steps = 0
  local disposed = 0
  local cacheFs = {
    loadLua = function(_, path)
      return { path = path }
    end,
  }
  local manifest = {
    transitions = {
      routes = {
        ["trainer/red"] = {
          role = "rival-transition",
          resources = { "transition/red/character" },
          task = { kind = "overlay115-gym-rival-intro", parameters = { endXFx32 = 876544 } },
          messages = messages,
        },
      },
      selection = {
        trainerClassRoutes = { RIVAL = "trainer/red" },
        trainerClassMusicRoles = { RIVAL = "rival" },
        trainerRules = {
          specialBattle = {
            preserveRoute = "trainer/red",
            defaultRoute = "trainer/red",
            defaultMusicRole = "trainer",
            doublesRoute = "trainer/red",
            doublesMusicRole = "trainer",
          },
          preserveRoutes = { "trainer/red" },
          unknownRoute = "trainer/red",
          unknownMusicRole = "trainer",
          doublesRoute = "trainer/red",
          doublesMusicRole = "trainer",
          alternateTransitionRoute = "trainer/red",
          alternateMusicRole = "trainer",
        },
        wildRules = {},
        fallbackRoutes = {},
      },
    },
    resources = {
      ["transition/red/character"] = { path = "battle/transitions/red-character.lua" },
    },
    messages = {
      entries = {
        ["transition/trainer-name"] = { tokens = { { kind = "substitution" }, { kind = "eos" } } },
        ["transition/trainer-name/20"] = {
          tokens = { { kind = "glyph", text = "FALK" }, { kind = "glyph", text = "NER" }, { kind = "eos" } },
        },
      },
      routes = {
        ["transition/rival-name"] = { template = "transition/trainer-name", inputs = { "rivalName" } },
      },
    },
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return manifest
    end,
    cacheFs = cacheFs,
    battleAssets = {
      requestBattlePresentation = function()
        return true
      end,
    },
    audioOperations = {
      emit = function(_, operation)
        event = operation
      end,
    },
    effectFactory = function(route, resources, launchContext)
      launched = launchContext
      Assert.equal(route.role, "rival-transition", "selected source route reaches its effect")
      Assert.equal(
        resources["transition/red/character"].path,
        "battle/transitions/red-character.lua",
        "route resource resolves through the manifest"
      )
      Assert.equal(
        launchContext.playerGender,
        "male",
        "the immutable semantic player gender reaches the family factory"
      )
      return {
        start = function() end,
        stepSourceTick = function()
          steps = steps + 1
          return steps == 2
        end,
        frame = function()
          return { phase = steps }
        end,
        dispose = function()
          disposed = disposed + 1
        end,
      }
    end,
  })
  return transition, function()
    return event, steps, disposed, launched
  end
end

function T.route_messages_expand_to_launch_text_before_the_effect_starts()
  local context = {
    kind = "trainer",
    trainerClass = "RIVAL",
    doubleBattle = false,
    specialBattle = false,
    alternateTransition = false,
    playerGender = "male",
    rivalName = "SILVER",
  }
  local transition, state = fixture({ "transition/rival-name", "transition/trainer-name/20" })
  Assert.equal(transition:prepare(context), "ready", "the route prepares with its messages")
  transition:start()
  local _, _, _, launched = state()
  Assert.deepEqual(launched.messageText, {
    ["transition/rival-name"] = "SILVER",
    ["transition/trainer-name/20"] = "FALKNER",
  }, "staged entries print whole and routes substitute their context inputs")
  Assert.isNil(context.messageText, "the caller's context stays untouched")
  transition:dispose()

  local missing = fixture({ "transition/rival-name" })
  context.rivalName = nil
  Assert.equal(pcall(missing.prepare, missing, context), false, "a route without its input fails preparation")
  Assert.equal(missing:status().phase, "failed", "the missing input is an observable preparation failure")
end

-- Rocket executives select the unsuffixed transition/trainer-name route
-- while the manifest also stages the template entry under the same key:
-- Overlay117's worker prints the substituted launch name, so preparation
-- expands it from the launch context's trainer name.
local ROCKET_CASES = {
  { class = "ROCKET_PETREL", route = "trainer/petrel" },
  { class = "ROCKET_PROTON", route = "trainer/proton" },
  { class = "ROCKET_ARCHER", route = "trainer/archer" },
  { class = "ROCKET_ARIANA", route = "trainer/ariana" },
  { class = "ROCKET_BOSS", route = "trainer/rocket-boss" },
}

---@param routeMessages string[]? staged message demand under inspection
---@param extra table<string, table<string, unknown>>? per-route overrides under inspection
local function rocketFixture(routeMessages, extra)
  local routes = {}
  local classRoutes = {}
  local musicRoles = {}
  for _, case in ipairs(ROCKET_CASES) do
    routes[case.route] = {
      role = "trainer-transition",
      resources = {},
      messages = routeMessages,
    }
    if extra ~= nil and extra[case.route] ~= nil then
      for key, value in pairs(extra[case.route]) do
        routes[case.route][key] = value
      end
    end
    classRoutes[case.class] = case.route
    musicRoles[case.class] = "rocket"
  end
  local launched = nil
  local manifest = {
    transitions = {
      routes = routes,
      selection = {
        trainerClassRoutes = classRoutes,
        trainerClassMusicRoles = musicRoles,
        trainerRules = {
          specialBattle = {
            preserveRoute = ROCKET_CASES[1].route,
            defaultRoute = ROCKET_CASES[1].route,
            defaultMusicRole = "rocket",
            doublesRoute = ROCKET_CASES[1].route,
            doublesMusicRole = "rocket",
          },
          preserveRoutes = { ROCKET_CASES[1].route },
          unknownRoute = ROCKET_CASES[1].route,
          unknownMusicRole = "rocket",
          doublesRoute = ROCKET_CASES[1].route,
          doublesMusicRole = "rocket",
          alternateTransitionRoute = ROCKET_CASES[1].route,
          alternateMusicRole = "rocket",
        },
        wildRules = {},
        fallbackRoutes = {},
      },
    },
    resources = {},
    messages = {
      entries = {
        ["transition/trainer-name"] = {
          tokens = { { kind = "glyph", text = "T:" }, { kind = "substitution" }, { kind = "eos" } },
        },
        ["transition/trainer-name/20"] = {
          tokens = { { kind = "glyph", text = "FALKNER" }, { kind = "eos" } },
        },
      },
      routes = {
        ["transition/trainer-name"] = { template = "transition/trainer-name", inputs = { "trainerName" } },
        ["transition/rival-name"] = { template = "transition/trainer-name", inputs = { "rivalName" } },
      },
    },
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return manifest
    end,
    cacheFs = {
      loadLua = function()
        error("rocket routes stage no resources")
      end,
    },
    battleAssets = {
      requestBattlePresentation = function()
        return true
      end,
    },
    audioOperations = { emit = function() end },
    effectFactory = function(route, _, launchContext)
      launched = launchContext
      return {
        start = function() end,
        stepSourceTick = function()
          return true
        end,
        frame = function()
          return { role = route.role }
        end,
        dispose = function() end,
      }
    end,
  })
  return transition, function()
    return launched
  end
end

function T.rocket_executive_routes_prepare_without_a_trainer_name()
  -- Executive routes name the unsuffixed message route: preparation
  -- substitutes the launch trainer name into its template, and a
  -- launch context without the name fails preparation loudly.
  local transition, state = rocketFixture({ "transition/trainer-name" })
  for _, case in ipairs(ROCKET_CASES) do
    Assert.equal(
      transition:prepare({
        kind = "trainer",
        trainerClass = case.class,
        doubleBattle = false,
        specialBattle = false,
        alternateTransition = false,
        playerGender = "male",
        trainerName = case.class,
      }),
      "ready",
      case.class .. " prepares with its launch trainer name"
    )
    transition:start()
    Assert.deepEqual(
      state().messageText,
      { ["transition/trainer-name"] = "T:" .. case.class },
      case.class .. " expands its executive name text"
    )
    transition:dispose()
    transition = (function()
      local fresh, freshState = rocketFixture({ "transition/trainer-name" })
      state = freshState
      return fresh
    end)()
  end
  local missing, _ = rocketFixture({ "transition/trainer-name" })
  Assert.equal(
    pcall(missing.prepare, missing, {
      kind = "trainer",
      trainerClass = ROCKET_CASES[3].class,
      doubleBattle = false,
      specialBattle = false,
      alternateTransition = false,
      playerGender = "male",
    }),
    false,
    "an executive route without its trainer name fails preparation"
  )
  -- Current compiled shape: task-less routes carry no message demand.
  local bare, bareState = rocketFixture(nil)
  Assert.equal(
    bare:prepare({
      kind = "trainer",
      trainerClass = ROCKET_CASES[3].class,
      doubleBattle = false,
      specialBattle = false,
      alternateTransition = false,
      playerGender = "male",
    }),
    "ready",
    "a rocket route without message demand prepares"
  )
  bare:start()
  Assert.isNil(bareState().messageText, "a rocket route without message demand stages no message text")
  bare:dispose()
end

function T.unsuffixed_trainer_name_expands_through_its_route_on_a_consuming_task()
  local transition, state = rocketFixture({ "transition/trainer-name" }, {
    [ROCKET_CASES[3].route] = { task = { kind = "overlay115-elite-intro", parameters = { shakeTicks = 9 } } },
  })
  Assert.equal(
    transition:prepare({
      kind = "trainer",
      trainerClass = ROCKET_CASES[3].class,
      doubleBattle = false,
      specialBattle = false,
      alternateTransition = false,
      playerGender = "male",
      trainerName = "ARCHER",
    }),
    "ready",
    "a consuming task expands the unsuffixed trainer-name route"
  )
  transition:start()
  Assert.deepEqual(
    state().messageText,
    { ["transition/trainer-name"] = "T:ARCHER" },
    "the entry/route key collision resolves to the staged route template"
  )
  transition:dispose()
end

function T.selected_route_starts_music_at_effect_initialization_and_waits_for_native_done()
  local transition, state = fixture()
  local context = {
    kind = "trainer",
    trainerClass = "RIVAL",
    doubleBattle = false,
    specialBattle = false,
    alternateTransition = false,
    playerGender = "male",
  }
  Assert.equal(transition:prepare(context), "ready", "all selected route resources are prepared")
  Assert.equal(transition:start(), "running", "selected transition starts")
  local event, steps = state()
  Assert.equal(event.kind, "start-battle-music", "native init emits typed music operation")
  Assert.equal(event.role, "rival", "selected semantic music role is retained")
  Assert.equal(steps, 0, "effect does not advance during initialization")
  Assert.equal(transition:status().complete, false, "native task begins incomplete")
  transition:stepSourceTick()
  Assert.equal(transition:status().complete, false, "first native tick does not complete task")
  Assert.equal(transition:frame().phase, 1, "frame observes the running source task state")
  transition:stepSourceTick()
  Assert.equal(transition:status().complete, true, "native done condition completes task")
  transition:dispose()
  transition:dispose()
  local _, _, disposed = state()
  Assert.equal(disposed, 1, "completion and repeated disposal release effect once")
end

function T.selected_resource_failure_does_not_start_music_or_effect()
  local emitted = 0
  local manifest = {
    transitions = {
      routes = {
        ["trainer/red"] = { role = "red-trainer-transition", resources = { "missing" } },
      },
      selection = {
        trainerClassRoutes = { RIVAL = "trainer/red" },
        trainerClassMusicRoles = { RIVAL = "rival" },
        trainerRules = {
          specialBattle = {
            preserveRoute = "trainer/red",
            defaultRoute = "trainer/red",
            defaultMusicRole = "trainer",
            doublesRoute = "trainer/red",
            doublesMusicRole = "trainer",
          },
          preserveRoutes = { "trainer/red" },
          unknownRoute = "trainer/red",
          unknownMusicRole = "trainer",
          doublesRoute = "trainer/red",
          doublesMusicRole = "trainer",
          alternateTransitionRoute = "trainer/red",
          alternateMusicRole = "trainer",
        },
        wildRules = {},
        fallbackRoutes = {},
      },
    },
    resources = {},
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return manifest
    end,
    cacheFs = {
      loadLua = function()
        error("must not load an undeclared resource")
      end,
    },
    battleAssets = {
      requestBattlePresentation = function()
        return true
      end,
    },
    audioOperations = {
      emit = function()
        emitted = emitted + 1
      end,
    },
    effectFactory = function()
      error("must not create an effect")
    end,
  })
  local ok = pcall(function()
    transition:prepare({
      kind = "trainer",
      trainerClass = "RIVAL",
      doubleBattle = false,
      specialBattle = false,
      alternateTransition = false,
    })
  end)
  Assert.equal(ok, false, "an undeclared selected resource is a preparation failure")
  Assert.equal(emitted, 0, "preparation failure emits no music operation")
  Assert.equal(transition:status().phase, "failed", "preparation failure is observable")
  transition:dispose()
end

function T.partial_native_start_failure_disposes_the_effect_once()
  local disposed = 0
  local emitted = 0
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return {
        transitions = {
          routes = { ["trainer/red"] = { role = "red-trainer-transition", resources = {} } },
          selection = {
            trainerClassRoutes = { RIVAL = "trainer/red" },
            trainerClassMusicRoles = { RIVAL = "rival" },
            trainerRules = {
              specialBattle = {
                preserveRoute = "trainer/red",
                defaultRoute = "trainer/red",
                defaultMusicRole = "trainer",
                doublesRoute = "trainer/red",
                doublesMusicRole = "trainer",
              },
              preserveRoutes = { "trainer/red" },
              unknownRoute = "trainer/red",
              unknownMusicRole = "trainer",
              doublesRoute = "trainer/red",
              doublesMusicRole = "trainer",
              alternateTransitionRoute = "trainer/red",
              alternateMusicRole = "trainer",
            },
            wildRules = {},
            fallbackRoutes = {},
          },
        },
        resources = {},
      }
    end,
    cacheFs = {
      loadLua = function()
        error("route has no resources")
      end,
    },
    battleAssets = {
      requestBattlePresentation = function()
        return true
      end,
    },
    audioOperations = {
      emit = function()
        emitted = emitted + 1
      end,
    },
    effectFactory = function()
      return {
        start = function()
          error("injected failure after effect acquisition")
        end,
        stepSourceTick = function()
          return false
        end,
        frame = function()
          return {}
        end,
        dispose = function()
          disposed = disposed + 1
        end,
      }
    end,
  })
  transition:prepare({
    kind = "trainer",
    trainerClass = "RIVAL",
    doubleBattle = false,
    specialBattle = false,
    alternateTransition = false,
  })
  local ok = pcall(function()
    transition:start()
  end)
  Assert.equal(ok, false, "partially started effect failure is propagated")
  Assert.equal(emitted, 1, "music operation is emitted at the native start boundary")
  Assert.equal(transition:status().phase, "failed", "failed start is observable")
  transition:dispose()
  Assert.equal(disposed, 1, "partial effect acquisition is released exactly once")
end

function T.generic_trainer_source_task_renders_then_completes_after_owned_sprite_cleanup()
  local effect
  local spriteResources = {
    palette = { colors = { { r = 0, g = 0, b = 0 }, { r = 250, g = 30, b = 20 } } },
    characters = { depth = 3, tiles = string.rep(string.char(0x11), 32) },
    cells = { cells = { { objs = { { tile = 0, width = 8, height = 8, x = -4, y = -4, palette = 0 } } } } },
    animation = {
      anims = {
        {
          frames = { { cell = 0, duration = 1, translateX = 0, translateY = 0, scaleX = 1, scaleY = 1, rotation = 0 } },
        },
      },
    },
  }
  local resourceData = {
    paletteKey = spriteResources.palette,
    characterKey = spriteResources.characters,
    cellKey = spriteResources.cells,
    animationKey = spriteResources.animation,
  }
  local route = {
    role = "generic-trainer-transition",
    resources = { "paletteKey", "characterKey", "cellKey", "animationKey" },
    assetGroups = {
      sprite = { palette = "paletteKey", character = "characterKey", cell = "cellKey", animation = "animationKey" },
    },
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return {
        transitions = {
          routes = { ["trainer/generic"] = route },
          selection = {
            trainerClassRoutes = { GENERIC = "trainer/generic" },
            trainerClassMusicRoles = { GENERIC = "trainer" },
            trainerRules = {
              specialBattle = {
                preserveRoute = "trainer/generic",
                defaultRoute = "trainer/generic",
                defaultMusicRole = "trainer",
                doublesRoute = "trainer/generic",
                doublesMusicRole = "trainer",
              },
              preserveRoutes = { "trainer/generic" },
              unknownRoute = "trainer/generic",
              unknownMusicRole = "trainer",
              doublesRoute = "trainer/generic",
              doublesMusicRole = "trainer",
              alternateTransitionRoute = "trainer/generic",
              alternateMusicRole = "trainer",
            },
            wildRules = {},
            fallbackRoutes = {},
          },
        },
        resources = {
          paletteKey = { path = "palette.lua" },
          characterKey = { path = "characters.lua" },
          cellKey = { path = "cells.lua" },
          animationKey = { path = "animation.lua" },
        },
      }
    end,
    cacheFs = {
      loadLua = function(_, path)
        local key = ({
          ["palette.lua"] = "paletteKey",
          ["characters.lua"] = "characterKey",
          ["cells.lua"] = "cellKey",
          ["animation.lua"] = "animationKey",
        })[path]
        return resourceData[key]
      end,
    },
    battleAssets = {
      requestBattlePresentation = function()
        return true
      end,
    },
    audioOperations = { emit = function() end },
    effectFactory = function(selectedRoute, resources)
      effect = TransitionFamilyFactory.new(selectedRoute, resources, love.graphics, {}, { playerGender = "male" })
      return effect
    end,
  })
  transition:prepare({
    kind = "trainer",
    trainerClass = "GENERIC",
    doubleBattle = false,
    specialBattle = false,
    alternateTransition = false,
  })
  transition:start()
  Assert.equal(effect:frame().sourcePhase, 0, "native callback begins at its source state zero")
  transition:stepSourceTick()
  local firstFrame = transition:frame()
  Assert.equal(firstFrame.sourcePhase, 1, "source callback creates sprites then advances to state one")
  Assert.equal(#firstFrame.sprites, 1, "trainer route renders exactly its source sprite")
  Assert.equal(firstFrame.sprites[1].visible, false, "source sprite remains hidden through HBlank setup")
  local ticks = 1
  while transition:frame().sourcePhase < 4 do
    transition:stepSourceTick()
    ticks = ticks + 1
  end
  Assert.equal(transition:frame().sprites[1].visible, true, "trainer callback shows its sprite at source state three")
  Assert.equal(transition:frame().blendAlpha, 0, "trainer callback starts its source blend at zero")
  for _ = 1, 13 do
    transition:stepSourceTick()
    ticks = ticks + 1
  end
  Assert.equal(transition:frame().sourcePhase, 5, "twelve-tick source blend enters affine setup")
  Assert.equal(transition:frame().blendAlpha, 16, "source blend reaches its native coefficient")
  transition:stepSourceTick()
  ticks = ticks + 1
  Assert.equal(transition:frame().wipe.kind, "circle", "trainer callback selects its source circle wipe")
  Assert.equal(transition:frame().wipe.step, 0, "trainer circle begins at its source radius")
  Assert.equal(transition:frame().wipe.rows[1][1][1], 0, "initial source circle covers the left edge")
  Assert.equal(transition:frame().wipe.rows[1][1][2], 255, "initial source circle covers the right edge")
  transition:stepSourceTick()
  ticks = ticks + 1
  Assert.equal(transition:frame().affineValue, 4096, "trainer affine helper begins at its 12-bit source scale")
  transition:stepSourceTick()
  ticks = ticks + 1
  Assert.equal(transition:frame().affineValue, 3995, "trainer affine helper retains source fixed-point rounding")
  transition:stepSourceTick()
  ticks = ticks + 1
  transition:stepSourceTick()
  ticks = ticks + 1
  Assert.equal(transition:frame().wipe.step, 4, "trainer circle follows four native fade steps")
  Assert.equal(transition:frame().wipe.rows[97][1][1], 43, "circle radius follows the source fixed-point step")
  Assert.equal(transition:frame().wipe.rows[97][1][2], 213, "circle span stays centered on the source field")
  Assert.equal(#transition:frame().wipe.rows[1], 0, "circle mask excludes rows beyond its source radius")
  while not transition:status().complete and ticks < 100 do
    transition:stepSourceTick()
    ticks = ticks + 1
  end
  Assert.equal(transition:status().complete, true, "native task reaches its source done state")
  Assert.equal(effect:frame().sourcePhase, 7, "completion follows callback state seven cleanup")
  Assert.equal(#effect:frame().sprites, 0, "disposed callback no longer owns sprite resources")
  Assert.equal(ticks < 100, true, "native task completes without an external timer")
end

function T.global_receipt_stays_pending_without_loading_and_resumes_only_when_ready()
  local requested = {}
  local shouldBeReady = false
  local loads = 0
  local manifestLoads = 0
  local started = 0
  local manifest = {
    transitions = {
      routes = {
        ["trainer/red"] = {
          role = "red-trainer-transition",
          resources = { "sprite" },
        },
      },
      selection = {
        trainerClassRoutes = { RIVAL = "trainer/red" },
        trainerClassMusicRoles = { RIVAL = "rival" },
        trainerRules = {
          specialBattle = {
            preserveRoute = "trainer/red",
            defaultRoute = "trainer/red",
            defaultMusicRole = "trainer",
            doublesRoute = "trainer/red",
            doublesMusicRole = "trainer",
          },
          preserveRoutes = { "trainer/red" },
          unknownRoute = "trainer/red",
          unknownMusicRole = "trainer",
          doublesRoute = "trainer/red",
          doublesMusicRole = "trainer",
          alternateTransitionRoute = "trainer/red",
          alternateMusicRole = "trainer",
        },
        wildRules = {},
        fallbackRoutes = {},
      },
    },
    resources = { sprite = { path = "sprite.lua" } },
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      manifestLoads = manifestLoads + 1
      return manifest
    end,
    cacheFs = {
      loadLua = function()
        loads = loads + 1
        return { decoded = true }
      end,
    },
    battleAssets = {
      requestBattlePresentation = function(urgency)
        requested[#requested + 1] = { urgency = urgency }
        return shouldBeReady, nil
      end,
    },
    audioOperations = { emit = function() end },
    effectFactory = function()
      return {
        start = function()
          started = started + 1
        end,
        stepSourceTick = function()
          return false
        end,
        frame = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  })
  local context = {
    kind = "trainer",
    trainerClass = "RIVAL",
    doubleBattle = false,
    specialBattle = false,
    alternateTransition = false,
  }
  Assert.equal(transition:prepare(context), "pending", "unready global receipt keeps preparation pending")
  Assert.equal(transition:status().phase, "pending", "pending global receipt is observable")
  Assert.equal(loads, 0, "transition payload bytes are not opened before global readiness")
  Assert.equal(manifestLoads, 0, "the staged manifest is not read before global publication")
  Assert.equal(started, 0, "pending global publication does not construct or start its family")
  shouldBeReady = true
  Assert.equal(transition:prepare(context), "ready", "global publication resumes preparation")
  Assert.equal(transition:start(), "running", "published global starts once")
  Assert.equal(loads, 1, "selected payload bytes load only after the ready receipt")
  Assert.equal(manifestLoads, 1, "the staged manifest is read once after the ready receipt")
  Assert.equal(started, 1, "native task starts only after complete publication")
  Assert.deepEqual(requested, {
    { urgency = "required" },
    { urgency = "required" },
  }, "repeated preparation uses the idempotent launch-scoped global demand")
  transition:dispose()
end

-- The scene demand never gates the transition: with the global published
-- but no scene receipt anywhere in the host, preparation still resolves
-- the route and the effect still starts, so battle staging no longer
-- holds the transition, cover, or music behind scene pixels.
function T.transition_start_never_waits_for_scene_staging()
  local started = 0
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return {
        transitions = {
          routes = {
            ["trainer/red"] = { role = "red-trainer-transition", resources = { "sprite" } },
          },
          selection = {
            trainerClassRoutes = { RIVAL = "trainer/red" },
            trainerClassMusicRoles = { RIVAL = "rival" },
            trainerRules = {
              specialBattle = {
                preserveRoute = "trainer/red",
                defaultRoute = "trainer/red",
                defaultMusicRole = "trainer",
                doublesRoute = "trainer/red",
                doublesMusicRole = "trainer",
              },
              preserveRoutes = { "trainer/red" },
              unknownRoute = "trainer/red",
              unknownMusicRole = "trainer",
              doublesRoute = "trainer/red",
              doublesMusicRole = "trainer",
              alternateTransitionRoute = "trainer/red",
              alternateMusicRole = "trainer",
            },
            wildRules = {},
            fallbackRoutes = {},
          },
        },
        resources = { sprite = { path = "sprite.lua" } },
      }
    end,
    cacheFs = {
      loadLua = function()
        return { decoded = true }
      end,
    },
    battleAssets = {
      requestBattlePresentation = function()
        return true
      end,
    },
    audioOperations = { emit = function() end },
    effectFactory = function()
      return {
        start = function()
          started = started + 1
        end,
        stepSourceTick = function()
          return true
        end,
        frame = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  })
  Assert.equal(
    transition:prepare({
      kind = "trainer",
      trainerClass = "RIVAL",
      doubleBattle = false,
      specialBattle = false,
      alternateTransition = false,
    }),
    "ready",
    "global readiness alone prepares the transition with no scene receipt"
  )
  Assert.equal(transition:start(), "running", "the transition starts while scene pixels still stage")
  Assert.equal(started, 1, "the native task starts without any scene demand")
  transition:dispose()
end

function T.global_receipt_failure_is_terminal_without_loading_or_starting()
  local loads = 0
  local starts = 0
  local manifest = {
    transitions = {
      routes = { ["trainer/red"] = { role = "red-trainer-transition", resources = { "sprite" } } },
      selection = {
        trainerClassRoutes = { RIVAL = "trainer/red" },
        trainerClassMusicRoles = { RIVAL = "rival" },
        trainerRules = {
          specialBattle = {
            preserveRoute = "trainer/red",
            defaultRoute = "trainer/red",
            defaultMusicRole = "trainer",
            doublesRoute = "trainer/red",
            doublesMusicRole = "trainer",
          },
          preserveRoutes = { "trainer/red" },
          unknownRoute = "trainer/red",
          unknownMusicRole = "trainer",
          doublesRoute = "trainer/red",
          doublesMusicRole = "trainer",
          alternateTransitionRoute = "trainer/red",
          alternateMusicRole = "trainer",
        },
        wildRules = {},
        fallbackRoutes = {},
      },
    },
    resources = { sprite = { path = "sprite.lua" } },
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return manifest
    end,
    cacheFs = {
      loadLua = function()
        loads = loads + 1
        return {}
      end,
    },
    battleAssets = {
      requestBattlePresentation = function()
        return nil, "corrupt global"
      end,
    },
    audioOperations = { emit = function() end },
    effectFactory = function()
      return {
        start = function()
          starts = starts + 1
        end,
        stepSourceTick = function()
          return false
        end,
        frame = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  })
  local ok = pcall(function()
    transition:prepare({
      kind = "trainer",
      trainerClass = "RIVAL",
      doubleBattle = false,
      specialBattle = false,
      alternateTransition = false,
    })
  end)
  Assert.isFalse(ok, "failed global publication is a terminal preparation error")
  Assert.equal(transition:status().phase, "failed", "failed global readiness is observable")
  Assert.equal(loads, 0, "failed global publication never opens resource payloads")
  Assert.equal(starts, 0, "failed global publication never starts a native task")
  transition:dispose()
end

-- The native encounter task loads its overlay, spawns its effect, and
-- starts scene battle music synchronously at initialization, strictly
-- before the first source tick, the native done condition, and teardown.
function T.effect_init_emits_music_before_ticks_done_and_unload_exactly_once()
  local events = {}
  local manifest = {
    transitions = {
      routes = {
        ["trainer/scout"] = { role = "generic-trainer-transition", resources = { "sprite" } },
      },
      selection = {
        trainerClassRoutes = { SCOUT = "trainer/scout" },
        trainerClassMusicRoles = { SCOUT = "trainer" },
        trainerRules = {
          specialBattle = {
            preserveRoute = "trainer/scout",
            defaultRoute = "trainer/scout",
            defaultMusicRole = "trainer",
            doublesRoute = "trainer/scout",
            doublesMusicRole = "trainer",
          },
          preserveRoutes = { "trainer/scout" },
          unknownRoute = "trainer/scout",
          unknownMusicRole = "trainer",
          doublesRoute = "trainer/scout",
          doublesMusicRole = "trainer",
          alternateTransitionRoute = "trainer/scout",
          alternateMusicRole = "trainer",
        },
        wildRules = {},
        fallbackRoutes = {},
      },
    },
    resources = { sprite = { path = "sprite.lua" } },
  }
  local transition = BattleEncounterTransition.new({
    loadManifest = function()
      return manifest
    end,
    cacheFs = {
      loadLua = function(_, path)
        events[#events + 1] = "resource:" .. tostring(path)
        return { decoded = true }
      end,
    },
    battleAssets = {
      requestBattlePresentation = function(_, _)
        events[#events + 1] = "scene-demand"
        return true
      end,
    },
    audioOperations = {
      emit = function(_, operation)
        events[#events + 1] = operation.kind .. ":" .. tostring(operation.role)
      end,
    },
    effectFactory = function(_, _)
      events[#events + 1] = "effect-spawn"
      local ticks = 0
      return {
        start = function()
          events[#events + 1] = "effect-start"
        end,
        stepSourceTick = function()
          ticks = ticks + 1
          events[#events + 1] = "tick:" .. tostring(ticks)
          return ticks == 2
        end,
        frame = function()
          return {}
        end,
        dispose = function()
          events[#events + 1] = "effect-unload"
        end,
      }
    end,
  })
  local context = {
    kind = "trainer",
    trainerClass = "SCOUT",
    doubleBattle = false,
    specialBattle = false,
    alternateTransition = false,
  }
  Assert.equal(transition:prepare(context), "ready", "overlay load completes preparation")
  Assert.equal(transition:start(), "running", "spawned effect starts")
  local musicAt = nil
  local firstTickAt = nil
  for index, event in ipairs(events) do
    if event == "start-battle-music:trainer" and musicAt == nil then
      musicAt = index
    end
    if tostring(event):match("^tick:") ~= nil and firstTickAt == nil then
      firstTickAt = index
    end
  end
  Assert.notNil(musicAt, "battle music starts synchronously at effect initialization")
  Assert.isNil(firstTickAt, "no source tick runs before music starts")
  transition:stepSourceTick()
  transition:stepSourceTick()
  Assert.equal(transition:status().phase, "complete", "native done completes the task")
  transition:dispose()
  local musicCount = 0
  local unloadAt = nil
  local doneAt = nil
  for index, event in ipairs(events) do
    if event == "start-battle-music:trainer" then
      musicCount = musicCount + 1
    end
    if event == "tick:2" then
      doneAt = index
    end
    if event == "effect-unload" then
      unloadAt = index
    end
  end
  Assert.equal(musicCount, 1, "battle music starts exactly once per launch")
  Assert.isTrue(unloadAt ~= nil and doneAt ~= nil and unloadAt > doneAt, "unload follows the native done")
  Assert.deepEqual(events, {
    "scene-demand",
    "resource:sprite.lua",
    "effect-spawn",
    "start-battle-music:trainer",
    "effect-start",
    "tick:1",
    "tick:2",
    "effect-unload",
  }, "init, music, ticks, done, and unload keep the source order")
  transition:dispose()
end

return { tests = T }
