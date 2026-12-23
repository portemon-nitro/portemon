local Assert = require("tests.support.Assert")
local SplEmitterCompiler = require("romdump.src.digest.particle.SplEmitterCompiler")
local SplMemberFixture = require("tests.support.SplMemberFixture")
local BattleEvolutionParticles = require("game.hgss.src.battle.BattleEvolutionParticles")

local T = {}

---@return table<string, unknown> compiled 13-emitter test resource
local function particleSet()
  local result, err = SplEmitterCompiler.compile(SplMemberFixture.member(13, 1), { embedPixels = true })
  assert(result ~= nil, tostring(err))
  local textures = {}
  for _, texture in ipairs(result.particles.textures) do
    textures[#textures + 1] = { id = texture.id, drawable = { id = texture.id } }
  end
  return {
    emitters = result.particles.emitters,
    textures = textures,
  }
end

function T.evolution_scene_creates_requested_emitters_in_one_live_system()
  local set = particleSet()
  set.emitters[1].position = { x = 0.25, y = -0.5, z = 1 }
  local particles = BattleEvolutionParticles.new({
    set = set,
    emitterPosition = { x = 0, y = 0x560 / 4096, z = 0 },
    splRandomState = { state = 0 },
  })
  particles:createEmitter(0)
  particles:createEmitter(1)
  local systems = particles:systems()
  Assert.equal(#systems, 1, "the retail ParticleScene owns one SPL system")
  -- ParticleScene_New selects the orthographic camera type (1), like the
  -- battle encounter and ball systems: particle size never depends on
  -- perspective depth on this path.
  Assert.equal(systems[1].simulation.camera.perspective, 1, "the evolution system selects the orthographic camera")
  Assert.equal(#systems[1].simulation.emitters, 2, "created emitters share that system")
  local placed = systems[1].simulation.emitters[1]
  Assert.deepEqual(
    { x = placed.x, y = placed.y, z = placed.z },
    { x = 0.25, y = 0x560 / 4096 - 0.5, z = 1 },
    "ParticleScene_SetEmitterPosition lands the scene placement on the resource base"
  )
  Assert.isNil(systems[1].textureAlphaUsage, "sets without staged coverage fall back to the picture blanket")
  local emitterAge = systems[1].simulation.emitters[1].age
  particles:advance()
  Assert.equal(
    particles:systems()[1].simulation.emitters[1].age,
    emitterAge + 1,
    "the evolution scene particle owner advances on each presentation tick"
  )
  Assert.isTrue(particles:isActive(), "live emitters hold the scene active")
  particles:clear()
  Assert.isFalse(particles:isActive(), "clearing the scene retires its active state")
  Assert.equal(#particles:systems(), 0, "clearing removes the draw system")
  particles:createEmitter(0)
  Assert.equal(
    particles:systems()[1].simulation.camera.perspective,
    1,
    "a cleared evolution system re-creates with the orthographic camera"
  )
end

function T.staged_coverage_rides_the_draw_system_for_the_shared_classifier()
  local set = particleSet()
  for _, texture in ipairs(set.textures) do
    texture.alphaUsage = { hasZero = false, hasPartial = true, hasOpaque = true }
  end
  local particles = BattleEvolutionParticles.new({
    set = set,
    emitterPosition = { x = 0, y = 0x560 / 4096, z = 0 },
    splRandomState = { state = 0 },
  })
  particles:createEmitter(0)
  local systems = particles:systems()
  Assert.equal(
    systems[1].textureAlphaUsage[0],
    set.textures[1].alphaUsage,
    "the staged decoder flags ride the draw system into the shared collector"
  )
end

return { tests = T }
