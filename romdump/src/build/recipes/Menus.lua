-- Menu recipes aggregator: each family lives in recipes/menus/<Family>.lua;
-- this module re-exports their builders and concatenates their families
-- in the established order. ProductionPlan remains the sole registry.

local Pokegear = require("romdump.src.build.recipes.menus.Pokegear")
local Pc = require("romdump.src.build.recipes.menus.Pc")
local Bag = require("romdump.src.build.recipes.menus.Bag")
local MoveIcons = require("romdump.src.build.recipes.menus.MoveIcons")
local Apricorn = require("romdump.src.build.recipes.menus.Apricorn")
local Bank = require("romdump.src.build.recipes.menus.Bank")
local AlphInscription = require("romdump.src.build.recipes.menus.AlphInscription")
local AlphPuzzle = require("romdump.src.build.recipes.menus.AlphPuzzle")
local BerryPots = require("romdump.src.build.recipes.menus.BerryPots")
local BugContestSwap = require("romdump.src.build.recipes.menus.BugContestSwap")
local UnownReport = require("romdump.src.build.recipes.menus.UnownReport")
local VoltorbFlip = require("romdump.src.build.recipes.menus.VoltorbFlip")
local SafariObjectModels = require("romdump.src.build.recipes.menus.SafariObjectModels")
local SafariAreaCustomizer = require("romdump.src.build.recipes.menus.SafariAreaCustomizer")
local SafariDecoration = require("romdump.src.build.recipes.menus.SafariDecoration")
local Pokewalker = require("romdump.src.build.recipes.menus.Pokewalker")
local Mart = require("romdump.src.build.recipes.menus.Mart")
local Party = require("romdump.src.build.recipes.menus.Party")
local EasyChat = require("romdump.src.build.recipes.menus.EasyChat")
local Pokedex = require("romdump.src.build.recipes.menus.Pokedex")

local Menus = {}
local BagCache = require("libs.assets.src.BagCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")
local BankCache = require("libs.assets.src.BankCache")
local MartCache = require("libs.assets.src.MartCache")
local PartyCache = require("libs.assets.src.PartyCache")
local PcCache = require("libs.assets.src.PcCache")
local PokegearCache = require("libs.assets.src.PokegearCache")
local EasyChatCache = require("libs.assets.src.EasyChatCache")
local PokedexCache = require("libs.assets.src.PokedexCache")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")
local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")
local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BugContestSwapCache = require("libs.assets.src.BugContestSwapCache")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local UnownReportCache = require("libs.assets.src.UnownReportCache")
local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")
local PokedexAssetSchema = require("libs.assets.src.PokedexAssetSchema")
local EasyChatAssetSchema = require("libs.assets.src.EasyChatAssetSchema")
local MonCache = require("libs.assets.src.MonCache")

local pokegearFamilies = Pokegear.families
Menus.buildPokegearFinalize = Pokegear.buildPokegearFinalize

local pcFamilies = Pc.families
Menus.buildPcFinalize = Pc.buildPcFinalize

local bagFamilies = Bag.families
Menus.buildBagFinalize = Bag.buildBagFinalize

local moveIconsFamilies = MoveIcons.families
Menus.buildMoveIconsFinalize = MoveIcons.buildMoveIconsFinalize

local apricornFamilies = Apricorn.families
Menus.buildApricornFinalize = Apricorn.buildApricornFinalize

local bankFamilies = Bank.families
Menus.buildBankFinalize = Bank.buildBankFinalize

local alphInscriptionFamilies = AlphInscription.families
Menus.buildAlphInscriptionFinalize = AlphInscription.buildAlphInscriptionFinalize

local alphPuzzleFamilies = AlphPuzzle.families
Menus.buildAlphPuzzleFinalize = AlphPuzzle.buildAlphPuzzleFinalize

local berryPotsFamilies = BerryPots.families
Menus.buildBerryPotsFinalize = BerryPots.buildBerryPotsFinalize

local bugContestSwapFamilies = BugContestSwap.families
Menus.buildBugContestSwapFinalize = BugContestSwap.buildBugContestSwapFinalize

local unownReportFamilies = UnownReport.families
Menus.buildUnownReportFinalize = UnownReport.buildUnownReportFinalize

local voltorbFlipFamilies = VoltorbFlip.families
Menus.buildVoltorbFlipFinalize = VoltorbFlip.buildVoltorbFlipFinalize

local safariObjectModelsFamilies = SafariObjectModels.families
Menus.buildSafariObjectModelsFinalize = SafariObjectModels.buildSafariObjectModelsFinalize

local safariAreaCustomizerFamilies = SafariAreaCustomizer.families
Menus.buildSafariAreaCustomizerFinalize = SafariAreaCustomizer.buildSafariAreaCustomizerFinalize

local safariDecorationFamilies = SafariDecoration.families
Menus.buildSafariDecorationFinalize = SafariDecoration.buildSafariDecorationFinalize

local pokewalkerFamilies = Pokewalker.families
Menus.buildPokewalkerFinalize = Pokewalker.buildPokewalkerFinalize
Menus.pokewalkerFingerprintSelections = Pokewalker.fingerprintSelections

local martFamilies = Mart.families
Menus.buildMartFinalize = Mart.buildMartFinalize

local partyFamilies = Party.families
Menus.buildPartyFinalize = Party.buildPartyFinalize

local easyChatFamilies = EasyChat.families
Menus.buildEasyChatFinalize = EasyChat.buildEasyChatFinalize
Menus.easyChatLeafNames = EasyChat.easyChatLeafNames

local pokedexFamilies = Pokedex.families
Menus.buildPokedexFinalize = Pokedex.buildPokedexFinalize
Menus.pokedexLeafNames = Pokedex.pokedexLeafNames

function Menus.families(version)
  local mart = martFamilies(version)
  local families = {}
  for _, family in ipairs(pokegearFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(pcFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(bagFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(moveIconsFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(apricornFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(bankFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(alphInscriptionFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(alphPuzzleFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(berryPotsFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(bugContestSwapFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(unownReportFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(voltorbFlipFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(safariObjectModelsFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(safariAreaCustomizerFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(safariDecorationFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(pokewalkerFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(mart) do
    families[#families + 1] = family
  end
  for _, family in ipairs(partyFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(easyChatFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(pokedexFamilies(version)) do
    families[#families + 1] = family
  end
  return families
end

-- Explicit-audit helpers: the marker is self-read from the cache (payload
-- self-consistency is what an audit can prove; generation currency is the
-- native lookup's job), then the unchanged cache owner's reader walks the
-- payload. Returns true, or false plus a diagnostic.
local function auditReady(cacheFs, family, markerPath, isReady)
  local marker = cacheFs:read(markerPath)
  if type(marker) ~= "string" or marker == "" then
    return false, family .. " audit: marker is missing"
  end
  local ok, ready = pcall(isReady, cacheFs, marker)
  if not ok then
    return false, family .. " audit: " .. tostring(ready)
  end
  if ready == true then
    return true
  end
  return false, family .. " audit: cached payload is not ready"
end

local function validateBag(cacheFs)
  return auditReady(cacheFs, "bag", BagCache.markerPath(), BagCache.isReady)
end

local function validateMoveIcons(cacheFs)
  return auditReady(cacheFs, "move-icons", MoveIconCache.markerPath(), MoveIconCache.isReady)
end

local function validateApricornBox(cacheFs)
  return auditReady(cacheFs, "apricorn-box", ApricornBoxAssetCache.markerPath(), ApricornBoxAssetCache.isReady)
end

local function validateBank(cacheFs)
  return auditReady(cacheFs, "bank", BankCache.markerPath(), BankCache.isReady)
end

local function validateMart(cacheFs)
  return auditReady(cacheFs, "mart", MartCache.markerPath(), MartCache.isReady)
end

local function validateParty(cacheFs)
  return auditReady(cacheFs, "party", PartyCache.markerPath(), PartyCache.isReady)
end

local function validatePc(cacheFs)
  return auditReady(cacheFs, "pc", PcCache.markerPath(), PcCache.isReady)
end

local function validatePokegear(cacheFs)
  return auditReady(cacheFs, "pokegear", PokegearCache.markerPath(), PokegearCache.isReady)
end

local function validateEasyChatData(cacheFs)
  local ok, result = auditReady(
    cacheFs,
    "easy-chat-data",
    EasyChatCache.dataMarkerPath(),
    EasyChatCache.isDataReady
  )
  if not ok then
    return ok, result
  end
  -- The catalog is written by the native easy-chat operation; run the
  -- full schema over the loaded payload in the audit path.
  local validated, err = EasyChatAssetSchema.validateCatalog(cacheFs:loadLua(EasyChatCache.catalogPath()))
  if validated == nil then
    return false,
      "easy-chat-data audit: catalog is invalid: " .. tostring(err and err.message or err)
  end
  return true
end

local function validateEasyChat(cacheFs)
  return auditReady(cacheFs, "easy-chat", EasyChatCache.markerPath(), EasyChatCache.isReady)
end

local function validatePokedexData(cacheFs)
  local ok, result = auditReady(
    cacheFs,
    "pokedex-data",
    PokedexCache.dataMarkerPath(),
    PokedexCache.isDataReady
  )
  if not ok then
    return ok, result
  end
  -- The catalog is written by the native pokedex-data operation and the
  -- presentation finalizer never sees its bytes, so the audit path is
  -- where the full schema runs over the loaded payload.
  local monOk, monCatalog = pcall(MonCache.loadCatalog, cacheFs)
  local validated, err = PokedexAssetSchema.validateCatalog(
    PokedexCache.loadCatalog(cacheFs),
    monOk and monCatalog or nil
  )
  if validated == nil then
    return false, "pokedex-data audit: catalog is invalid: " .. tostring(err and err.message or err)
  end
  return true
end

local function validateSafariAreaCustomizer(cacheFs)
  return auditReady(
    cacheFs,
    "safari-area-customizer",
    SafariAreaCustomizerCache.markerPath(),
    SafariAreaCustomizerCache.isReady
  )
end

local function validateSafariDecoration(cacheFs)
  return auditReady(cacheFs, "safari-decoration", SafariDecorationCache.markerPath(), SafariDecorationCache.isReady)
end

local function validatePokedex(cacheFs)
  return auditReady(cacheFs, "pokedex", PokedexCache.markerPath(), PokedexCache.isReady)
end

local function validateAlphPuzzle(cacheFs)
  return auditReady(cacheFs, "alph-puzzle", AlphPuzzleCache.markerPath(), AlphPuzzleCache.isReady)
end

local function validateAlphInscription(cacheFs)
  return auditReady(cacheFs, "alph-inscription", AlphInscriptionCache.markerPath(), AlphInscriptionCache.isReady)
end

local function validateBerryPots(cacheFs)
  return auditReady(cacheFs, "berry-pots", BerryPotsCache.markerPath(), BerryPotsCache.isReady)
end

local function validateBugContestSwap(cacheFs)
  return auditReady(cacheFs, "bug-contest-swap", BugContestSwapCache.markerPath(), BugContestSwapCache.isReady)
end

local function validatePokewalker(cacheFs)
  return auditReady(cacheFs, "pokewalker", PokewalkerCache.markerPath(), PokewalkerCache.isReady)
end

local function validateUnownReport(cacheFs)
  return auditReady(cacheFs, "unown-report", UnownReportCache.markerPath(), UnownReportCache.isReady)
end

local function validateVoltorbFlip(cacheFs)
  return auditReady(cacheFs, "voltorb-flip", VoltorbFlipCache.markerPath(), VoltorbFlipCache.isReady)
end

local function validateSafariObjectModels(cacheFs)
  return auditReady(
    cacheFs,
    "safari-object-models",
    SafariObjectModelCache.markerPath(),
    SafariObjectModelCache.isReady
  )
end

Menus.validators = {
  bag = validateBag,
  ["move-icons"] = validateMoveIcons,
  ["apricorn-box"] = validateApricornBox,
  bank = validateBank,
  mart = validateMart,
  party = validateParty,
  pc = validatePc,
  pokegear = validatePokegear,
  ["easy-chat-data"] = validateEasyChatData,
  ["easy-chat"] = validateEasyChat,
  ["pokedex-data"] = validatePokedexData,
  pokedex = validatePokedex,
  ["safari-area-customizer"] = validateSafariAreaCustomizer,
  ["safari-decoration"] = validateSafariDecoration,
  ["alph-puzzle"] = validateAlphPuzzle,
  ["alph-inscription"] = validateAlphInscription,
  ["berry-pots"] = validateBerryPots,
  ["bug-contest-swap"] = validateBugContestSwap,
  pokewalker = validatePokewalker,
  ["unown-report"] = validateUnownReport,
  ["voltorb-flip"] = validateVoltorbFlip,
  ["safari-object-models"] = validateSafariObjectModels,
}

return Menus
