-- Import-time lossless tokenizer over decrypted HGSS message code units
-- (romdump digester; the runtime never sees raw code units). Single-unit
-- specials follow the retail ROM's charcodes (CHAR_LF 0xE000, EOS 0xFFFF);
-- the prompt/page breaks (0x25BC = GMM \r, 0x25BD = GMM \f) and the extended
-- control framing (EXT_CTRL_CODE_BEGIN 0xFFFE, count, arguments) follow
-- charmap.txt and the retail ROM's string control codes. Glyph display text and control
-- names come from the frozen charmap reference; widths are resolved later from
-- the font, never here. Truncated packed trainer names raise a structured
-- MESSAGE_TRNAME_TRUNCATED error. Pure module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

local FieldMessageTokenizer = {}

-- Code-unit constants, control classification, and control names are the
-- marker contract and live in FieldMessageText; this digester only walks raw
-- code units.

local TRNAME_EOS = 0x1FF

---@param units integer[]
---@param packedStart integer one-based index of the first packed unit
---@param bitPosition integer
---@return integer
local function packedTrainerNameChar(units, packedStart, bitPosition)
  local unitOffset = math.floor(bitPosition / 15)
  local bitOffset = bitPosition % 15
  local unit = units[packedStart + unitOffset]
  if unit == nil then
    Errors.raise(
      "MESSAGE_TRNAME_TRUNCATED",
      "trainer-name substitution ends before its packed terminator",
      { codeUnitIndex = packedStart - 1 + unitOffset }
    )
  end

  local firstBits = math.min(9, 15 - bitOffset)
  local value = math.floor(unit / 2 ^ bitOffset) % 2 ^ firstBits
  if firstBits < 9 then
    local nextUnit = units[packedStart + unitOffset + 1]
    if nextUnit == nil then
      Errors.raise(
        "MESSAGE_TRNAME_TRUNCATED",
        "trainer-name substitution ends in the middle of a packed character",
        { codeUnitIndex = packedStart - 1 + unitOffset }
      )
    end
    value = value + (nextUnit % 2 ^ (9 - firstBits)) * 2 ^ firstBits
  end
  return value --[[@as integer]]
end

---@param units integer[]
---@param index integer zero-based index of TRNAME
---@return FieldMessageText.Token, integer zero-based index after the token
local function tokenizeTrainerName(units, index)
  local packedStart = index + 2
  local bitPosition = 0
  local packedEnd = packedStart
  while true do
    local character = packedTrainerNameChar(units, packedStart, bitPosition)
    local unitOffset = math.floor(bitPosition / 15)
    packedEnd = packedStart + unitOffset
    bitPosition = bitPosition + 9
    if character == TRNAME_EOS then
      break
    end
  end

  local tokenEnd = packedEnd
  if units[packedEnd] == FieldMessageText.EOS then
    tokenEnd = packedEnd - 1
  end
  local raw = {}
  for rawIndex = index + 1, tokenEnd do
    raw[#raw + 1] = units[rawIndex]
  end
  return {
    kind = "substitution",
    control = FieldMessageText.TRNAME,
    name = "TRNAME",
    args = {},
    raw = raw,
  },
    tokenEnd
end

local function tokenizeUnits(units, charmap)
  local tokens = {}
  local index = 0
  while index < #units do
    local code = units[index + 1]
    local raw = { code }
    if code == FieldMessageText.EOS then
      tokens[#tokens + 1] = { kind = "eos", raw = raw }
      index = index + 1
    elseif code == FieldMessageText.EXT_CTRL_CODE_BEGIN then
      if index + 3 > #units then
        Errors.raise(
          "MESSAGE_CONTROL_TRUNCATED",
          "extended control at code-unit " .. index .. " lacks its control code or argument count",
          { codeUnitIndex = index, code = code }
        )
      end
      local control = units[index + 2]
      local argumentCount = units[index + 3]
      if index + 3 + argumentCount > #units then
        Errors.raise(
          "MESSAGE_CONTROL_TRUNCATED",
          "extended control "
            .. string.format("0x%04X", control)
            .. " declares "
            .. argumentCount
            .. " arguments but only "
            .. (#units - index - 3)
            .. " code units remain",
          { codeUnitIndex = index, control = control, argumentCount = argumentCount, remaining = #units - index - 3 }
        )
      end
      local args = {}
      for a = 1, argumentCount do
        args[a] = units[index + 3 + a]
      end
      local controlRaw = {}
      for i = 0, 2 + argumentCount do
        controlRaw[i + 1] = units[index + 1 + i]
      end
      tokens[#tokens + 1] = {
        kind = FieldMessageText.controlKind(control),
        control = control,
        name = FieldMessageText.controlName(control),
        args = args,
        raw = controlRaw,
      }
      index = index + 3 + argumentCount
      if
        (control == FieldMessageText.UNK_207 or control == FieldMessageText.UNK_208)
        and units[index + 1] == FieldMessageText.CHAR_LF
      then
        index = index + 1
      end
    elseif code == FieldMessageText.CHAR_LF then
      tokens[#tokens + 1] = { kind = "line_break", raw = raw }
      index = index + 1
    elseif code == FieldMessageText.PROMPT_BREAK then
      tokens[#tokens + 1] = { kind = "prompt_break", raw = raw }
      index = index + 1
    elseif code == FieldMessageText.PAGE_BREAK then
      tokens[#tokens + 1] = { kind = "page_break", raw = raw }
      index = index + 1
    elseif code == FieldMessageText.TRNAME then
      local token, tokenEnd = tokenizeTrainerName(units, index)
      tokens[#tokens + 1] = token
      index = tokenEnd
    elseif code < FieldMessageText.CHAR_LF then
      local text = charmap.glyphs[code]
      if text == nil then
        Errors.raise(
          "MESSAGE_GLYPH_UNMAPPED",
          string.format("glyph code 0x%04X has no charmap display text", code),
          { code = code, codeUnitIndex = index }
        )
      end
      tokens[#tokens + 1] = { kind = "glyph", code = code, text = text, raw = raw }
      index = index + 1
    else
      tokens[#tokens + 1] = {
        kind = "unsupported_control",
        control = code,
        args = {},
        raw = raw,
      }
      index = index + 1
    end
  end
  return tokens
end

-- units: decrypted u16 code units (FieldMessageBank output). charmap: the
-- frozen reference (romdump/src/catalog/hgss/charmap.lua). Returns the lossless
-- token stream; raises MESSAGE_CONTROL_TRUNCATED, MESSAGE_TRNAME_TRUNCATED, or
-- MESSAGE_GLYPH_UNMAPPED.
function FieldMessageTokenizer.tokenize(units, charmap, _)
  assert(type(units) == "table", "tokenize requires a code-unit array")
  assert(type(charmap) == "table" and type(charmap.glyphs) == "table", "tokenize requires the frozen charmap reference")
  local ok, result = pcall(tokenizeUnits, units, charmap)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  error(result)
end

-- Unpacks one TRNAME substitution into the glyph tokens it prints
-- (String_Cat_HandleTrainerName): 9-bit character codes packed into 15-bit
-- units until the 0x1FF terminator. A message EOS the token stopped before
-- still carries the terminator's high bits.
---@param token FieldMessageText.Token TRNAME substitution from tokenize
---@param charmap { glyphs: table<integer, string> } frozen charmap reference
---@return FieldMessageText.Token[]? glyph tokens, nil with a structured error below
---@return Errors.Error?
function FieldMessageTokenizer.trainerNameGlyphs(token, charmap)
  assert(token.kind == "substitution" and token.control == FieldMessageText.TRNAME, "trainer names unpack TRNAME")
  local units = {}
  for index = 2, #token.raw do
    units[#units + 1] = token.raw[index]
  end
  units[#units + 1] = FieldMessageText.EOS
  local ok, result = pcall(function()
    local glyphs = {}
    local bitPosition = 0
    while true do
      local code = packedTrainerNameChar(units, 1, bitPosition)
      bitPosition = bitPosition + 9
      if code == TRNAME_EOS then
        return glyphs
      end
      local text = charmap.glyphs[code]
      if text == nil then
        Errors.raise(
          "MESSAGE_GLYPH_UNMAPPED",
          string.format("packed trainer-name code 0x%04X has no charmap display text", code),
          { code = code }
        )
      end
      glyphs[#glyphs + 1] = { kind = "glyph", code = code, text = text, raw = { code } }
    end
  end)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  error(result)
end

-- Normalizes one trainer-name token stream to its display glyphs: walks
-- through EOS, unpacks packed TRNAME substitutions, and rejects any other
-- token kind so catalog display names and transition names share one
-- validity rule instead of each producer walking the format itself.
-- Unpack failures pass through untouched; per-consumer error context stays
-- at the call site.
---@param tokens FieldMessageText.Token[] token stream from the trainer-name message
---@param charmap { glyphs: table<integer, string> } frozen charmap reference
---@return FieldMessageText.Token[]? validated glyph tokens, nil with a structured error below
---@return Errors.Error?
function FieldMessageTokenizer.trainerNameGlyphArray(tokens, charmap)
  local glyphs = {}
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    end
    local unpacked = { token }
    if token.kind == "substitution" and token.control == FieldMessageText.TRNAME then
      local expanded, expandErr = FieldMessageTokenizer.trainerNameGlyphs(token, charmap)
      if expanded == nil then
        return nil, expandErr
      end
      unpacked = expanded
    end
    for _, glyph in ipairs(unpacked) do
      if glyph.kind ~= "glyph" then
        return nil, Errors.new("TRAINER_NAME_INVALID", "trainer name carries a non-glyph token", { kind = glyph.kind })
      end
      glyphs[#glyphs + 1] = glyph
    end
  end
  return glyphs
end

return FieldMessageTokenizer
