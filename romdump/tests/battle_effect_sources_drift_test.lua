-- Drift gate for the battle-effect source tables embedded in the
-- native producer: the JSON in effect_sources_data.hpp is a second
-- copy of the Lua catalogs, so this suite unwraps it and deep-compares
-- every table against the Lua modules that own the values today.
-- Tables the Lua module keeps local are compared through their public
-- resolvers instead. A mismatch here means the embedded copy drifted;
-- fix the header to match the Lua side.

local Assert = require("tests.support.Assert")

local T = {}

local function embeddedTables()
  local json = require("app.src.launcher.update.vendor.dkjson")
  local root = love.filesystem.getSourceBaseDirectory()
  local handle = assert(
    io.open(root .. "/runtime/src/producer/battle/effect_sources_data.hpp", "rb"),
    "cannot read the embedded battle-effect source tables"
  )
  local text = handle:read("a")
  handle:close()
  local parts = {}
  for part in text:gmatch('R"JSON%((.-)%)JSON"') do
    parts[#parts + 1] = part
  end
  Assert.isTrue(#parts > 0, "the embedded source tables carry JSON chunks")
  local decoded = assert(json.decode(table.concat(parts)), "the embedded source tables parse as JSON")
  local function unwrap(value)
    if type(value) ~= "table" then
      return value
    end
    if value.__t ~= nil then
      local out = {}
      for _, pair in ipairs(value.__t) do
        out[pair[1]] = unwrap(pair[2])
      end
      return out
    end
    local out = {}
    for key, item in pairs(value) do
      out[key] = unwrap(item)
    end
    return out
  end
  local tables = {}
  for key, value in pairs(decoded) do
    tables[key] = unwrap(value)
  end
  return tables
end

local function luaSourceFor(key)
  local prefix, field = key:match("^(%a+)%.(.*)$")
  if prefix == "BAS" then
    return require("romdump.src.config.BattleAnimationSources")[field]
  elseif prefix == "BPS" then
    return require("romdump.src.config.BattlePresentationSources")[field]
  elseif prefix == "MON" then
    return require("romdump.src.config.MonSources")[field]
  elseif prefix == "SNDSEQ" then
    return require("romdump.src.catalog.hgss.sndseq")[field]
  end
  return nil
end

function T.embedded_tables_match_the_lua_catalogs()
  local tables = embeddedTables()
  local BAS = require("romdump.src.config.BattleAnimationSources")
  for key, embedded in pairs(tables) do
    if key:sub(1, 3) == "UP." then
      -- Local Lua tables: compared through their resolvers below.
    else
      local expected = luaSourceFor(key)
      Assert.notNil(expected, "embedded table " .. key .. " has no Lua source")
      Assert.deepEqual(expected, embedded, key)
    end
  end

  -- UP.NON_MOVE_ANIMATION_ROOTS through listSemanticRoots.
  local roots = {}
  for _, root in ipairs(BAS.listSemanticRoots()) do
    if root.kind == "battle-animation" then
      roots[root.animationCategory] = root.key
    end
  end
  Assert.deepEqual(roots, tables["UP.NON_MOVE_ANIMATION_ROOTS"], "UP.NON_MOVE_ANIMATION_ROOTS")

  -- UP.BATTLER_POSITION_* through resolveBattlerPosition.
  local byIndex, indexOf = {}, {}
  for battlerIndex = 0, 5 do
    local name = BAS.resolveBattlerPosition(battlerIndex)
    byIndex[battlerIndex] = name
    indexOf[name] = battlerIndex
  end
  Assert.deepEqual(byIndex, tables["UP.BATTLER_POSITION_BY_INDEX"], "UP.BATTLER_POSITION_BY_INDEX")
  Assert.deepEqual(indexOf, tables["UP.BATTLER_POSITION_INDEX"], "UP.BATTLER_POSITION_INDEX")

  -- UP.BATTLER_PARTICLE_CANDIDATES through battlerParticleCandidate
  -- (255 is the resolver's nil cell; opcode 48 stores value + 1).
  local candidates = {}
  for _, opcode in ipairs({ 48, 49 }) do
    candidates[opcode] = {}
    for attacker = 0, 5 do
      candidates[opcode][attacker + 1] = {}
      for target = 0, 5 do
        local value = BAS.battlerParticleCandidate(opcode, byIndex[attacker], byIndex[target])
        candidates[opcode][attacker + 1][target + 1] = value == nil and 255 or (opcode == 48 and value + 1 or value)
      end
    end
  end
  Assert.deepEqual(candidates, tables["UP.BATTLER_PARTICLE_CANDIDATES"], "UP.BATTLER_PARTICLE_CANDIDATES")

  -- UP.PARTICLE_ACTION_PROFILES through resolveBattlerParticleAction.
  local definition = BAS.SOURCE_INPUTS[46]
  local profiles = {}
  for selector = 0, 22 do
    local operands = {}
    for index = 1, definition.operandCount do
      operands[index] = 0
    end
    operands[definition.callbackOperand] = selector
    local resolved = BAS.resolveBattlerParticleAction(46, operands)
    profiles[selector] = resolved and resolved.actionProfile or nil
  end
  Assert.deepEqual(profiles, tables["UP.PARTICLE_ACTION_PROFILES"], "UP.PARTICLE_ACTION_PROFILES")

  -- UP.CONFIGURED_SPRITE_TASKS through resolveConfiguredSpriteAction.
  local tasks = {}
  for selector = 0, BAS.configuredSpriteCallbackCount() - 1 do
    local resolved = BAS.resolveConfiguredSpriteAction(selector, {})
    tasks[selector + 1] = { taskKind = resolved.taskKind, context = resolved.context }
  end
  Assert.deepEqual(tasks, tables["UP.CONFIGURED_SPRITE_TASKS"], "UP.CONFIGURED_SPRITE_TASKS")

  -- UP.CONFIGURED_SPRITE_PARAMETERS functionally: apply each embedded
  -- field's encoding to sentinel words and compare with the resolver.
  local words = { 70000, 80000, 90000, 100000 }
  local function applyEncoding(encoding, value)
    if encoding == "signed16" then
      value = value % 0x10000
      return value >= 0x8000 and value - 0x10000 or value
    elseif encoding == "unsigned16" then
      return value % 0x10000
    elseif encoding == "unsigned8" then
      return value % 0x100
    elseif encoding == "signed32" and value >= 0x80000000 then
      return value - 0x100000000
    end
    return value
  end
  local embeddedParameters = tables["UP.CONFIGURED_SPRITE_PARAMETERS"]
  for selector = 0, BAS.configuredSpriteCallbackCount() - 1 do
    local expected = {}
    for _, field in ipairs(embeddedParameters[selector] or {}) do
      expected[field.name] = applyEncoding(field.encoding, words[field.index])
    end
    local resolved = BAS.resolveConfiguredSpriteAction(selector, words)
    Assert.deepEqual(expected, resolved.parameters, "UP.CONFIGURED_SPRITE_PARAMETERS[" .. selector .. "]")
  end
end

return {
  metadata = {
    capabilities = {},
  },
  tests = T,
}
