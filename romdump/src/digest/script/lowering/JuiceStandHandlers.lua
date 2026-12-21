-- Script lowering handlers for the Pokeathlon Dome juice stand:
-- the offer query and the stand launch behind ScrCmd_GetApricornJuiceOffer
-- and ScrCmd_LaunchApricornBoxForJuice in the retail decompilation
-- (src/field/scrcmd_pokemon_misc.c).

local Operands = require("romdump.src.digest.script.lowering.Operands")

local JuiceStandHandlers = {}

---@param ins table<string, unknown>
---@return table<string, unknown>
local function juiceStandOffer(ins)
  return {
    op = "juice_stand_offer",
    source = Operands.varRef(ins.operands[1]),
    juiceIndex = Operands.varRef(ins.operands[2]),
    price = Operands.varRef(ins.operands[3]),
    richness = Operands.varRef(ins.operands[4]),
  }
end

---@param ins table<string, unknown>
---@return table<string, unknown>
local function juiceStandLaunch(ins)
  return {
    op = "juice_stand_launch",
    juiceIndex = Operands.varRef(ins.operands[1]),
    used = Operands.varRef(ins.operands[2]),
  }
end

JuiceStandHandlers.juiceStandOffer = juiceStandOffer
JuiceStandHandlers.juiceStandLaunch = juiceStandLaunch

return JuiceStandHandlers
