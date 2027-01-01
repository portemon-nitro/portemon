-- Strict closed semantic schemas for the shared Easy Chat family: the
-- data catalog (dictionary rows, templates, curated categories, authored
-- initials, interface text, password words, avatar tables) and the
-- presentation manifest (native layers, buttons, animation sequences,
-- palettes). Producer and writer boundaries use validate; warm runtime
-- reads trust the published receipt plus the cache loader identity.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Errors = require("libs.errors.src.Errors")

local EasyChatAssetSchema = {
  CATALOG_SCHEMA = Contract.easyChat.catalogSchema,
  SCHEMA = Contract.easyChat.schema,
}

EasyChatAssetSchema.ERROR = {
  SCHEMA_MISMATCH = "EASY_CHAT_SCHEMA_MISMATCH",
  SHAPE_INVALID = "EASY_CHAT_SHAPE_INVALID",
  DUPLICATE_KEY = "EASY_CHAT_DUPLICATE_KEY",
  DANGLING_REFERENCE = "EASY_CHAT_DANGLING_REFERENCE",
}

---@param code string error identity
---@param message string
---@param context table<string, unknown>
---@return Errors.Error
local function fail(code, message, context)
  return Errors.new(code, message, context or {})
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

---@param value unknown
---@return boolean
local function isDenseList(value)
  if type(value) ~= "table" then
    return false
  end
  local count = 0
  for key in pairs(value) do
    if not isInteger(key) or key < 1 then
      return false
    end
    count = count + 1
  end
  for index = 1, count do
    if value[index] == nil then
      return false
    end
  end
  return true
end

---@param tokens unknown
---@param label string
---@return Errors.Error?
local function checkTokens(tokens, label)
  if not isDenseList(tokens) then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no dense token stream", { label = label })
  end
  for index, token in ipairs(tokens) do
    if type(token) ~= "table" then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " token " .. index .. " is not a record",
        { label = label, index = index }
      )
    end
    if type(token.kind) ~= "string" or token.kind == "" then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " token " .. index .. " names no kind",
        { label = label, index = index }
      )
    end
  end
  return nil
end

---@param eligibility unknown
---@param label string
---@return Errors.Error?
local function checkEligibility(eligibility, label)
  if type(eligibility) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no eligibility record", { label = label })
  end
  local kind = eligibility.kind
  if kind == "always" or kind == "gameClear" or kind == "never" then
    return nil
  end
  if kind == "seen" then
    if type(eligibility.speciesKey) ~= "string" or eligibility.speciesKey == "" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " names no species key", { label = label })
    end
    return nil
  end
  if kind == "greeting" then
    if not isInteger(eligibility.bit) or eligibility.bit < 0 or eligibility.bit > 5 then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " names an out-of-range greeting bit",
        { label = label }
      )
    end
    return nil
  end
  if kind == "trendy" then
    if not isInteger(eligibility.bit) or eligibility.bit < 0 or eligibility.bit > 31 then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " names an out-of-range trendy bit",
        { label = label }
      )
    end
    return nil
  end
  return fail(
    EasyChatAssetSchema.ERROR.SHAPE_INVALID,
    label .. " names an unknown eligibility kind",
    { label = label, kind = kind }
  )
end

---@param data table<string, unknown>
---@param words table<integer, boolean> resolved word identities
---@return Errors.Error?
local function checkWordRows(data, words)
  local records = data.words
  if not isDenseList(records) then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no dense word rows", {})
  end
  if #records ~= 1495 then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      "catalog carries " .. #records .. " word rows; expected 1495",
      { count = #records }
    )
  end
  for index = 1, #records do
    local record = records[index]
    if type(record) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "word row " .. index .. " is not a record", {})
    end
    if record.id ~= index - 1 then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "word row " .. index .. " carries identity " .. tostring(record.id),
        {}
      )
    end
    if words[record.id] then
      return fail(EasyChatAssetSchema.ERROR.DUPLICATE_KEY, "word identity repeats " .. record.id, { id = record.id })
    end
    words[record.id] = true
    local tokenErr = checkTokens(record.tokens, "word " .. record.id)
    if tokenErr then
      return tokenErr
    end
    local eligibilityErr = checkEligibility(record.eligibility, "word " .. record.id)
    if eligibilityErr then
      return eligibilityErr
    end
  end
  return nil
end

---@param data table<string, unknown>
---@return Errors.Error?
local function checkTemplates(data)
  local templates = data.templates
  if not isDenseList(templates) then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no dense templates", {})
  end
  if #templates ~= 100 then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      "catalog carries " .. #templates .. " templates; expected 100",
      { count = #templates }
    )
  end
  for index = 1, #templates do
    local template = templates[index]
    if type(template) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "template " .. index .. " is not a record", {})
    end
    local bank, number = math.floor((index - 1) / 20), (index - 1) % 20
    if template.bank ~= bank or template.number ~= number then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "template " .. index .. " carries identity " .. tostring(template.bank) .. ":" .. tostring(template.number),
        {}
      )
    end
    if not isInteger(template.wordCount) or template.wordCount < 0 or template.wordCount > 2 then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "template bank " .. bank .. " number " .. number .. " carries an invalid slot count",
        {}
      )
    end
    local tokenErr = checkTokens(template.tokens, "template bank " .. bank .. " number " .. number)
    if tokenErr then
      return tokenErr
    end
    local substitutions = 0
    for _, token in ipairs(template.tokens) do
      if token.kind == "substitution" then
        substitutions = substitutions + 1
      end
    end
    if substitutions ~= template.wordCount then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "template bank "
          .. bank
          .. " number "
          .. number
          .. " carries "
          .. substitutions
          .. " substitutions for "
          .. template.wordCount
          .. " slots",
        {}
      )
    end
    local last = template.tokens[#template.tokens]
    if last == nil or last.kind ~= "eos" then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "template bank " .. bank .. " number " .. number .. " lacks its terminator",
        {}
      )
    end
  end
  return nil
end

---@param wordId unknown
---@param words table<integer, boolean>
---@param label string
---@return Errors.Error?
local function checkWordRef(wordId, words, label)
  if not isInteger(wordId) or words[wordId] ~= true then
    return fail(
      EasyChatAssetSchema.ERROR.DANGLING_REFERENCE,
      label .. " references unknown word " .. tostring(wordId),
      { label = label, word = wordId }
    )
  end
  return nil
end

---@param data table<string, unknown>
---@param words table<integer, boolean>
---@return Errors.Error?
local function checkGroups(data, words)
  local groups = data.groups
  if not isDenseList(groups) then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no dense categories", {})
  end
  if #groups ~= 12 then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      "catalog carries " .. #groups .. " categories; expected 12",
      { count = #groups }
    )
  end
  for index = 1, #groups do
    local group = groups[index]
    if type(group) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "category " .. index .. " is not a record", {})
    end
    if group.key ~= string.format("group%02d", index - 1) then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "category " .. index .. " carries key " .. tostring(group.key),
        {}
      )
    end
    local tokenErr = checkTokens(group.labelTokens, "category " .. index .. " label")
    if tokenErr then
      return tokenErr
    end
    if not isDenseList(group.wordIds) then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "category " .. index .. " carries no word list", {})
    end
    for _, wordId in ipairs(group.wordIds) do
      local refErr = checkWordRef(wordId, words, "category " .. index)
      if refErr then
        return refErr
      end
    end
  end
  return nil
end

---@param data table<string, unknown>
---@param words table<integer, boolean>
---@return Errors.Error?
local function checkInitials(data, words)
  local initials = data.initials
  if not isDenseList(initials) then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no dense initial lists", {})
  end
  if #initials ~= 27 then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      "catalog carries " .. #initials .. " initial lists; expected 27",
      { count = #initials }
    )
  end
  for index = 1, #initials do
    local initial = initials[index]
    if type(initial) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "initial list " .. index .. " is not a record", {})
    end
    if initial.key ~= string.format("initial%02d", index - 1) then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "initial list " .. index .. " carries key " .. tostring(initial.key),
        {}
      )
    end
    local tokenErr = checkTokens(initial.labelTokens, "initial list " .. index .. " label")
    if tokenErr then
      return tokenErr
    end
    if not isDenseList(initial.candidates) then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "initial list " .. index .. " carries no candidates", {})
    end
    for _, candidate in ipairs(initial.candidates) do
      if type(candidate) == "table" then
        if not isDenseList(candidate) or #candidate == 0 then
          return fail(
            EasyChatAssetSchema.ERROR.SHAPE_INVALID,
            "initial list " .. index .. " carries an empty alternative group",
            {}
          )
        end
        for _, wordId in ipairs(candidate) do
          local refErr = checkWordRef(wordId, words, "initial list " .. index)
          if refErr then
            return refErr
          end
        end
      else
        local refErr = checkWordRef(candidate, words, "initial list " .. index)
        if refErr then
          return refErr
        end
      end
    end
  end
  return nil
end

---@param data table<string, unknown>
---@return Errors.Error?
local function checkGridCells(data)
  local cells = data.gridCells
  if type(cells) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no initial grid geometry", {})
  end
  if not isDenseList(cells) or #cells ~= 27 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no twenty-seven initial grid cells", {})
  end
  for index = 1, 27 do
    local cell = cells[index]
    if type(cell) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "grid cell " .. index .. " is not a record", {})
    end
    for _, field in ipairs({ "char", "x", "y", "up", "down", "left", "right", "belowBack", "aboveBack" }) do
      if not isInteger(cell[field]) then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "grid cell " .. index .. " carries no integral " .. field,
          {}
        )
      end
    end
    if cell.char < 0 or cell.char > 0xFFFF then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "grid cell " .. index .. " carries an out-of-range char", {})
    end
    for _, field in ipairs({ "up", "down", "left", "right", "belowBack", "aboveBack" }) do
      local neighbour = cell[field]
      if neighbour ~= 254 and (neighbour < 0 or neighbour > 26) then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "grid cell " .. index .. " carries an out-of-range " .. field .. " neighbour",
          {}
        )
      end
    end
  end
  return nil
end

---@param data table<string, unknown>
---@param words table<integer, boolean>
---@return Errors.Error?
local function checkConsumers(data, words)
  local primoWords = data.primoWords
  if not isDenseList(primoWords) then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no password word order", {})
  end
  if #primoWords ~= 351 then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      "catalog carries " .. #primoWords .. " password words; expected 351",
      { count = #primoWords }
    )
  end
  local primoSeen = {}
  for _, wordId in ipairs(primoWords) do
    local refErr = checkWordRef(wordId, words, "password word")
    if refErr then
      return refErr
    end
    if primoSeen[wordId] == true then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "password word " .. wordId .. " appears twice",
        { word = wordId }
      )
    end
    primoSeen[wordId] = true
  end
  local avatars = data.unionAvatars
  if type(avatars) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no avatar tables", {})
  end
  if not isDenseList(avatars.choices) or #avatars.choices ~= 8 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no eight avatar choice rows", {})
  end
  for row = 1, 8 do
    local choices = avatars.choices[row]
    if not isDenseList(choices) or #choices ~= 4 then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "avatar choice row " .. row .. " offers no four entries", {})
    end
    for _, entry in ipairs(choices) do
      if not isInteger(entry) or entry < 0 or entry > 7 then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "avatar choice row " .. row .. " carries an out-of-range entry",
          {}
        )
      end
    end
  end
  if not isDenseList(avatars.rows) or #avatars.rows ~= 16 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no sixteen avatar attribute rows", {})
  end
  for row = 1, 16 do
    local record = avatars.rows[row]
    if
      type(record) ~= "table"
      or not isInteger(record.spriteId)
      or not isInteger(record.classId)
      or record.spriteId < 0
      or record.classId < 0
    then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        "avatar attribute row " .. row .. " carries no sprite and class identities",
        {}
      )
    end
  end
  return nil
end

---@param data table<string, unknown>
---@return Errors.Error?
local function checkInterface(data)
  local interface = data.interface
  if type(interface) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no interface text", {})
  end
  local tokenErr = checkTokens(interface.categoryEmpty, "empty category label")
  if tokenErr then
    return tokenErr
  end
  if not isDenseList(interface.tabs) or #interface.tabs ~= 2 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no pair of tab labels", {})
  end
  for _, tokens in ipairs(interface.tabs) do
    local err = checkTokens(tokens, "tab label")
    if err then
      return err
    end
  end
  if not isDenseList(interface.buttons) or #interface.buttons ~= 3 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no triple of button labels", {})
  end
  for _, tokens in ipairs(interface.buttons) do
    local err = checkTokens(tokens, "button label")
    if err then
      return err
    end
  end
  if type(interface.prompts) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog carries no prompt text", {})
  end
  for _, field in ipairs({ "answer", "incomplete", "quit" }) do
    local err = checkTokens(interface.prompts[field], field .. " prompt")
    if err then
      return err
    end
  end
  local ordinaryErr = checkTokens(interface.ordinary, "ordinary instruction")
  if ordinaryErr then
    return ordinaryErr
  end
  return nil
end

---@param catalog unknown
---@return table<string, unknown>?
---@return Errors.Error?
function EasyChatAssetSchema.validateCatalog(catalog)
  if type(catalog) ~= "table" then
    return nil, fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog is not a table", {})
  end
  if catalog.schema ~= EasyChatAssetSchema.CATALOG_SCHEMA then
    return nil,
      fail(EasyChatAssetSchema.ERROR.SCHEMA_MISMATCH, "catalog schema is not current", { schema = catalog.schema })
  end
  if catalog.versionId ~= "heartgold" and catalog.versionId ~= "soulsilver" then
    return nil, fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "catalog names an unknown version", {})
  end
  local words = {}
  local err = checkWordRows(catalog, words)
    or checkGridCells(catalog)
    or checkTemplates(catalog)
    or checkGroups(catalog, words)
    or checkInitials(catalog, words)
    or checkConsumers(catalog, words)
    or checkInterface(catalog)
  if err then
    return nil, err
  end
  return catalog --[[@as table<string, unknown>]]
end

local LAYER_ROLES = {
  controlsBackdrop = true,
  categoryPlane = true,
  controlsSentence = true,
  informationPage = true,
  informationSentence = true,
}

local PATCH_ROLES = {
  mainButtons = true,
  listButton = true,
  groupSelected = true,
  groupNormal = true,
  abcSelected = true,
  abcNormal = true,
}

-- Semantic sprite roles the current source paths draw, keyed by the
-- source animation index (src/application/easy_chat_app_panels.c
-- cursor setup). Unmapped source sequences never reach the manifest.
local SEQUENCE_ROLES = {
  wordSlotCursorActive = true,
  wordSlotCursorInactive = true,
  mainButtonCursorActive = true,
  mainButtonCursorInactive = true,
  categoryCursorActive = true,
  initialCursorActive = true,
  listWordCursorActive = true,
  sentenceCursorActive = true,
  sentenceCursorInactive = true,
  backCursor = true,
  sliderThumb = true,
  templateArrowLeft = true,
  templateArrowRight = true,
  sliderBar = true,
  listArrowUp = true,
  listArrowDown = true,
}

local COLOR_TRIPLE_ROLES = {
  literal = true,
  word = true,
  instruction = true,
  buttons = true,
  categoryEnabled = true,
  categoryDisabled = true,
  listWord = true,
  tab = true,
}

local COLOR_RGB_ROLES = {
  controlsBackdrop = true,
  informationBackdrop = true,
  sentenceFill = true,
  slotFill = true,
}

---@param value unknown
---@param label string
---@return Errors.Error?
local function checkAssetPath(value, label)
  if type(value) ~= "string" or value:sub(1, #"assets/generated/easy-chat/") ~= "assets/generated/easy-chat/" then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must reference an easy-chat-owned asset",
      { label = label }
    )
  end
  if value:sub(-5) ~= ".g4im" then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must reference a generated raster image",
      { label = label }
    )
  end
  return nil
end

---@param value unknown
---@param label string
---@return Errors.Error?
local function checkByte(value, label)
  if not isInteger(value) or value < 0 or value > 255 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no palette byte", { label = label })
  end
  return nil
end

---@param value unknown
---@param label string
---@return Errors.Error?
local function checkRgb(value, label)
  if type(value) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no RGB record", { label = label })
  end
  return checkByte(value.r, label .. " red")
    or checkByte(value.g, label .. " green")
    or checkByte(value.b, label .. " blue")
end

---@param value unknown
---@param label string
---@param transparent boolean? background may be the transparent index
---@return Errors.Error?
local function checkTriple(value, label, transparent)
  if type(value) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no color triple", { label = label })
  end
  local err = checkRgb(value.foreground, label .. " foreground") or checkRgb(value.shadow, label .. " shadow")
  if err then
    return err
  end
  local background = value.background
  if type(background) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no background record", { label = label })
  end
  err = checkRgb(background, label .. " background")
  if err then
    return err
  end
  local alpha = background.a
  if transparent and alpha == 0 then
    return nil
  end
  if alpha ~= 1 then
    return fail(
      EasyChatAssetSchema.ERROR.SHAPE_INVALID,
      label .. " background carries no opaque alpha",
      { label = label }
    )
  end
  return nil
end

---@param colors table<string, unknown>
---@return Errors.Error?
local function checkColors(colors)
  for role in pairs(colors) do
    if COLOR_TRIPLE_ROLES[role] ~= true and COLOR_RGB_ROLES[role] ~= true then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "palette role names an unknown role " .. tostring(role), {})
    end
  end
  for role in pairs(COLOR_RGB_ROLES) do
    local err = checkRgb(colors[role], "palette role " .. role)
    if err then
      return err
    end
  end
  for role in pairs(COLOR_TRIPLE_ROLES) do
    local transparent = role == "listWord" or role == "tab"
    local err = checkTriple(colors[role], "palette role " .. role, transparent)
    if err then
      return err
    end
  end
  return nil
end

---@param patch unknown
---@param label string
---@return Errors.Error?
local function checkPatch(patch, label)
  if type(patch) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no patch record", { label = label })
  end
  local pathErr = checkAssetPath(patch.image, label)
  if pathErr then
    return pathErr
  end
  for _, field in ipairs({ "width", "height", "x", "y" }) do
    if not isInteger(patch[field]) or patch[field] < 0 then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no integral " .. field, { label = label })
    end
  end
  if patch.width <= 0 or patch.height <= 0 then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries empty dimensions", { label = label })
  end
  return nil
end

---@param variant unknown
---@param index integer
---@return Errors.Error?
local function checkVariant(variant, index)
  local label = "variant " .. index
  if type(variant) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " is not a record", {})
  end
  local layers = variant.layers
  if type(layers) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no layer planes", {})
  end
  for role in pairs(layers) do
    if LAYER_ROLES[role] ~= true then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " layer names an unknown role " .. tostring(role),
        {}
      )
    end
  end
  for role in pairs(LAYER_ROLES) do
    local layer = layers[role]
    if type(layer) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no " .. role .. " plane", {})
    end
    local pathErr = checkAssetPath(layer.image, label .. " layer " .. role)
    if pathErr then
      return pathErr
    end
    if not isInteger(layer.width) or layer.width <= 0 or not isInteger(layer.height) or layer.height <= 0 then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " layer " .. role .. " carries invalid dimensions",
        {}
      )
    end
  end
  local patches = variant.patches
  if type(patches) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no source patches", {})
  end
  for role in pairs(patches) do
    if PATCH_ROLES[role] ~= true then
      return fail(
        EasyChatAssetSchema.ERROR.SHAPE_INVALID,
        label .. " patch names an unknown role " .. tostring(role),
        {}
      )
    end
  end
  for role in pairs(PATCH_ROLES) do
    local err = checkPatch(patches[role], label .. " patch " .. role)
    if err then
      return err
    end
  end
  local colors = variant.colors
  if type(colors) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no palette roles", {})
  end
  return checkColors(colors)
end

---@param manifest table<string, unknown>
---@return Errors.Error?
local function checkSequences(manifest)
  local sequences = manifest.sequences
  if type(sequences) ~= "table" then
    return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "manifest carries no role-keyed sequences", {})
  end
  for role in pairs(sequences) do
    if SEQUENCE_ROLES[role] ~= true then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence names an unknown role " .. tostring(role), {})
    end
  end
  for role in pairs(SEQUENCE_ROLES) do
    local sequence = sequences[role]
    if type(sequence) ~= "table" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " is not a record", {})
    end
    if sequence.direction ~= "forward" and sequence.direction ~= "reverse" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " names no direction", {})
    end
    if sequence.playback ~= "once" and sequence.playback ~= "loop" and sequence.playback ~= "static" then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " names no playback", {})
    end
    if not isDenseList(sequence.frames) or #sequence.frames == 0 then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " carries no frames", {})
    end
    -- The canonical clip rules the runtime parser enforces: static
    -- is a single forward frame.
    if sequence.playback == "static" then
      if sequence.direction ~= "forward" then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "sequence " .. role .. " is static but carries the reverse direction",
          {}
        )
      end
      if #sequence.frames ~= 1 then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "sequence " .. role .. " is static but carries " .. #sequence.frames .. " frames",
          {}
        )
      end
    end
    if not isInteger(sequence.loopFrom) or sequence.loopFrom < 1 or sequence.loopFrom > #sequence.frames then
      return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " carries no valid loop index", {})
    end
    for _, frame in ipairs(sequence.frames) do
      if type(frame) ~= "table" then
        return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " frame is not a record", {})
      end
      local pathErr = checkAssetPath(frame.image, "sequence " .. role .. " frame")
      if pathErr then
        return pathErr
      end
      if not isInteger(frame.width) or frame.width <= 0 or not isInteger(frame.height) or frame.height <= 0 then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "sequence " .. role .. " frame carries invalid dimensions",
          {}
        )
      end
      if not isInteger(frame.durationTicks) or frame.durationTicks <= 0 then
        return fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "sequence " .. role .. " frame carries invalid timing", {})
      end
      if not isInteger(frame.offsetX) or not isInteger(frame.offsetY) then
        return fail(
          EasyChatAssetSchema.ERROR.SHAPE_INVALID,
          "sequence " .. role .. " frame carries no signed anchor offsets",
          {}
        )
      end
    end
  end
  return nil
end

---@param manifest unknown
---@return table<string, unknown>?
---@return Errors.Error?
function EasyChatAssetSchema.validateManifest(manifest)
  if type(manifest) ~= "table" then
    return nil, fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "manifest is not a table", {})
  end
  if manifest.schema ~= EasyChatAssetSchema.SCHEMA then
    return nil,
      fail(EasyChatAssetSchema.ERROR.SCHEMA_MISMATCH, "manifest schema is not current", { schema = manifest.schema })
  end
  if manifest.versionId ~= "heartgold" and manifest.versionId ~= "soulsilver" then
    return nil, fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "manifest names an unknown version", {})
  end
  if not isDenseList(manifest.variants) or #manifest.variants ~= 6 then
    return nil, fail(EasyChatAssetSchema.ERROR.SHAPE_INVALID, "manifest carries no six palette variants", {})
  end
  for index, variant in ipairs(manifest.variants) do
    local err = checkVariant(variant, index)
    if err then
      return nil, err
    end
  end
  local err = checkSequences(manifest)
  if err then
    return nil, err
  end
  return manifest --[[@as table<string, unknown>]]
end

return EasyChatAssetSchema
