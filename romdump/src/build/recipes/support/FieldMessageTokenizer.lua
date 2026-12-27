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

---@param units integer[]
---@param index integer zero-based index of TRNAME
---@return FieldMessageText.Token, integer zero-based index after the token
local function tokenizeTrainerName(units, index)
  local packedStart = index + 2
  local bitPosition = 0
  local packedEnd = packedStart
  while true do
    local character = FieldMessageText.packedTrainerNameCode(units, packedStart, bitPosition)
    local unitOffset = math.floor(bitPosition / 15)
    packedEnd = packedStart + unitOffset
    bitPosition = bitPosition + 9
    if character == FieldMessageText.TRNAME_EOS then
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

-- Rebuilds the lossless token stream of one message from the native
-- message-entries word stream: a glyph is its own word, every other token is
-- 0xFFFF, a kind (1 eos, 2 line break, 3 prompt break, 4 page break,
-- 5 extended control, 6 packed trainer name, 7 unsupported control) and its
-- payload. Raises on a truncated stream or an unknown kind.
---@param words integer[]
---@param charmap { glyphs: table<integer, string> } frozen charmap reference
---@return FieldMessageText.Token[]
function FieldMessageTokenizer.tokenizeWords(words, charmap)
  local tokens = {}
  local index = 1
  local function word(at)
    return assert(words[at], "message word stream is truncated")
  end
  local simple = {
    [1] = { "eos", FieldMessageText.EOS },
    [2] = { "line_break", FieldMessageText.CHAR_LF },
    [3] = { "prompt_break", FieldMessageText.PROMPT_BREAK },
    [4] = { "page_break", FieldMessageText.PAGE_BREAK },
  }
  while index <= #words do
    local value = words[index]
    if value ~= FieldMessageText.EOS then
      local text = assert(charmap.glyphs[value], "message glyph is absent from the charmap")
      tokens[#tokens + 1] = { kind = "glyph", code = value, text = text, raw = { value } }
      index = index + 1
    else
      local kind = word(index + 1)
      if simple[kind] ~= nil then
        tokens[#tokens + 1] = { kind = simple[kind][1], raw = { simple[kind][2] } }
        index = index + 2
      elseif kind == 5 then
        local control = word(index + 2)
        local argumentCount = word(index + 3)
        local args, raw = {}, { FieldMessageText.EXT_CTRL_CODE_BEGIN, control, argumentCount }
        for offset = 1, argumentCount do
          args[offset] = word(index + 3 + offset)
          raw[#raw + 1] = args[offset]
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
          raw = raw,
        }
        index = index + 4 + argumentCount
      elseif kind == 6 then
        local length = word(index + 2)
        local raw = {}
        for offset = 1, length do
          raw[offset] = word(index + 2 + offset)
        end
        tokens[#tokens + 1] =
          { kind = "substitution", control = FieldMessageText.TRNAME, name = "TRNAME", args = {}, raw = raw }
        index = index + 3 + length
      elseif kind == 7 then
        local control = word(index + 2)
        tokens[#tokens + 1] = { kind = "unsupported_control", control = control, args = {}, raw = { control } }
        index = index + 3
      else
        error("message word stream token kind is unknown: " .. tostring(kind), 0)
      end
    end
  end
  return tokens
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
  local codes, codesErr = FieldMessageText.trainerNameCodes(token.raw)
  if codes == nil then
    return nil, codesErr
  end
  local glyphs = {}
  for _, code in ipairs(codes) do
    local text = charmap.glyphs[code]
    if text == nil then
      return nil,
        Errors.new(
          "MESSAGE_GLYPH_UNMAPPED",
          string.format("packed trainer-name code 0x%04X has no charmap display text", code),
          { code = code }
        )
    end
    glyphs[#glyphs + 1] = { kind = "glyph", code = code, text = text, raw = { code } }
  end
  return glyphs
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
