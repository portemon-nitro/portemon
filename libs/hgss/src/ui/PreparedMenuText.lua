-- Reusable prepared menu text views over borrowed font renderers:
-- declarative role/line specs (font, window width and origin or
-- alignment, plain tokens or a substitution template) are laid out
-- once through WindowTextLayout and their glyph quads materialized
-- on the borrowed font, so paint only draws committed lines. The
-- owner holds one committed view; `prepareCandidate` builds the
-- next view copy-on-write (cached bucket/key lines are reused
-- without remeasuring or repreparing, an unchanged preparation
-- returns the committed view itself, and a failure leaves the
-- committed view untouched) and `adopt` publishes a staged
-- candidate exactly once. Keys for dynamic lines are built only
-- through `PreparedMenuText.key`, so producers and renderers share
-- one concatenation rule instead of restating it. This module owns
-- no fonts, images, LÖVE globals, or I/O and never releases a
-- borrowed renderer. Substitution failures are strict and
-- context-labeled: an unknown slot or a character/glyph the font
-- cannot print fails instead of falling back to glyph 0.
--
-- Every committed/candidate bucket/key also carries a structural
-- snapshot of its spec (the borrowed font reference, resolved
-- alignment, width, x, y, and a detached copy of the tokens or
-- template+values). A cache hit whose snapshot differs fails
-- loudly naming the bucket/key instead of silently reusing stale
-- lines; the committed view stays untouched. Spec records are
-- immutable declarations: re-supplying the identical spec table
-- skips the snapshot comparison entirely, so a retained per-open
-- declaration set costs nothing on the warm path. Preparation is
-- synchronous and unbudgeted — budgets govern image admission in
-- the bundle scope, never text lines.

local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")

---@class PreparedMenuText.View
---@field _buckets table<string, table<string, WindowTextLayout.Line[]>>
---@field _snapshots table<string, table<string, table<string, unknown>>>
---@field _specs table<string, table<string, table<string, unknown>>>
local View = {}
View.__index = View

---@param bucket string
---@param key string
---@return WindowTextLayout.Line[]? prepared lines for bucket/key, or nil
function View:get(bucket, key)
  assert(type(bucket) == "string" and bucket ~= "", "prepared text views read a named bucket")
  assert(type(key) == "string" and key ~= "", "prepared text views read a named key")
  local bucketLines = self._buckets[bucket]
  if bucketLines == nil then
    return nil
  end
  return bucketLines[key]
end

---@class PreparedMenuText.Spec
---@field bucket string committed bucket name (for example "roles", "rows", "combos")
---@field key string committed key inside the bucket; build dynamic keys with PreparedMenuText.key
---@field role string? context label for failures (defaults to bucket .. "/" .. key)
---@field font table<string, unknown> borrowed font renderer carrying fontDef, or the font definition itself when it also prepares quads
---@field width integer window width the line lays out inside
---@field x number? window-local print origin x (default 0)
---@field y number? window-local print origin y (default 0)
---@field align "left"|"center"|"right"? single-line alignment inside width, offset from x (default "left")
---@field tokens MessageToken[]? plain compiled token stream
---@field template MessageToken[]? token stream whose substitution tokens splice values by slot
---@field values table<integer, string|integer>? positional display values for template slots

---@param context string
---@param message string
local function fail(context, message)
  error(context .. ": " .. message, 0)
end

---@class PreparedMenuText
---@field _committed PreparedMenuText.View
---@field _staged PreparedMenuText.View?
local PreparedMenuText = {}
PreparedMenuText.__index = PreparedMenuText

-- Structural spec snapshots: a detached plain-data copy of one
-- spec's identity-bearing fields, compared field by field on a
-- cache hit. Comparison is exact (typed values, actual font
-- reference), so no encoding collision can pass a changed spec
-- off as the cached one; copies are made only when a line is
-- first built, never on the warm path.
local SNAPSHOT_MAX_DEPTH = 32

---@param value unknown
---@param depth integer
---@param active table<table, boolean>
---@param context string
---@return unknown
local function copyPlainValue(value, depth, active, context)
  assert(depth <= SNAPSHOT_MAX_DEPTH, context .. ": spec snapshot exceeds the maximum depth")
  if type(value) ~= "table" then
    return value
  end
  local record = value --[[@as table]]
  assert(active[record] == nil, context .. ": spec snapshot contains a cycle")
  active[record] = true
  local copy = {}
  for key, entry in
    pairs(value --[[@as table<unknown, unknown>]])
  do
    local copiedKey = copyPlainValue(key, depth + 1, active, context) --[[@as string|integer]]
    copy[copiedKey] = copyPlainValue(entry, depth + 1, active, context)
  end
  active[record] = nil
  return copy
end

---@param left unknown
---@param right unknown
---@return boolean
local function plainValuesEqual(left, right)
  if left == right then
    return true
  end
  if type(left) ~= "table" or type(right) ~= "table" then
    return false
  end
  local leftTable = left --[[@as table<unknown, unknown>]]
  local rightTable = right --[[@as table<unknown, unknown>]]
  for key, entry in pairs(leftTable) do
    if not plainValuesEqual(entry, rightTable[key]) then
      return false
    end
  end
  for key in pairs(rightTable) do
    if leftTable[key] == nil then
      return false
    end
  end
  return true
end

-- Snapshot of one spec: the borrowed font reference itself,
-- resolved alignment, width, and x/y origins (with the same
-- defaults layout uses), plus a detached copy of whichever
-- content the spec carries -- plain tokens, or a template with
-- its positional values. Role is a failure label only and never
-- part of the snapshot.
---@param spec PreparedMenuText.Spec
---@param context string
---@return table<string, unknown>
local function specSnapshot(spec, context)
  return {
    font = spec.font,
    align = spec.align or "left",
    width = spec.width,
    x = spec.x or 0,
    y = spec.y or 0,
    tokens = spec.tokens ~= nil and copyPlainValue(spec.tokens, 1, {}, context) or nil,
    template = spec.template ~= nil and copyPlainValue(spec.template, 1, {}, context) or nil,
    values = spec.values ~= nil and copyPlainValue(spec.values, 1, {}, context) or nil,
  }
end

---@param snapshot table<string, unknown>
---@param spec PreparedMenuText.Spec
---@return boolean
local function snapshotMatches(snapshot, spec)
  return snapshot.font == spec.font
    and snapshot.align == (spec.align or "left")
    and snapshot.width == spec.width
    and snapshot.x == (spec.x or 0)
    and snapshot.y == (spec.y or 0)
    and plainValuesEqual(spec.tokens, snapshot.tokens)
    and plainValuesEqual(spec.template, snapshot.template)
    and plainValuesEqual(spec.values, snapshot.values)
end

-- The one key rule for dynamic lines: parts joined with "|".
-- String parts spell themselves; integer parts carry a "#" prefix
-- so an integer part can never collide with the string part that
-- spells the same digits. Every supplied part is validated,
-- including trailing ones: nil, empty, separator-carrying, and
-- non-integer parts fail, so a key can never silently collide
-- with a differently structured one.
---@param ... string|integer
---@return string
function PreparedMenuText.key(...)
  local count = select("#", ...)
  assert(count >= 1, "prepared text keys name at least one part")
  local supplied = { ... }
  local parts = {}
  for index = 1, count do
    local part = supplied[index]
    if type(part) == "string" then
      assert(
        part ~= "" and part:find("|", 1, true) == nil and part:sub(1, 1) ~= "#",
        "prepared text key part " .. index .. " is a non-empty string without '|' or a leading '#'"
      )
      parts[index] = part
    else
      assert(
        type(part) == "number" and part % 1 == 0 and part ~= math.huge and part ~= -math.huge and part == part,
        "prepared text key part " .. index .. " is a string or finite integer"
      )
      parts[index] = "#" .. tostring(part)
    end
  end
  return table.concat(parts, "|")
end

---@param char string
---@param fontDef table<string, unknown>
---@param context string
---@return integer glyph code for char
local function glyphCode(char, fontDef, context)
  local charmap = fontDef.charmap
  if type(charmap) ~= "table" then
    fail(context, "the printing font carries its charmap")
  end
  local code = charmap[char]
  if type(code) ~= "number" or code % 1 ~= 0 then
    fail(context, "unknown character " .. string.format("%q", char) .. " has no glyph in the printing font")
  end
  return code --[[@as integer]]
end

-- Strict glyph tokens for one display string through the font's
-- explicit charmap: every character must resolve, never glyph 0.
---@param text string
---@param fontDef table<string, unknown> printing font definition carrying its charmap
---@param context string? failure label (default "menu text")
---@return MessageToken[]
function PreparedMenuText.glyphTokens(text, fontDef, context)
  local label = context or "menu text"
  assert(type(text) == "string", label .. ": glyph text is a string")
  assert(type(fontDef) == "table", label .. ": the printing font definition is required")
  local tokens = {}
  for char in Utf8Glyphs.iter(text) do
    tokens[#tokens + 1] = { kind = "glyph", code = glyphCode(char, fontDef, label), text = char }
  end
  return tokens
end

-- Splices positional display values into a compiled template's
-- substitution tokens: token.args[1] names the source field slot and
-- values[slot] supplies its display string (or finite integer). An
-- unknown slot or unprintable character fails under the caller's
-- context instead of mapping to glyph 0.
---@param tokens MessageToken[] compiled template tokens
---@param values table<integer, string|integer> display values keyed by substitution slot
---@param fontDef table<string, unknown> printing font definition carrying its charmap
---@param context string? failure label (default "menu text template")
---@return MessageToken[] expanded token line
function PreparedMenuText.formatTemplate(tokens, values, fontDef, context)
  local label = context or "menu text template"
  assert(type(tokens) == "table", label .. ": templates carry their tokens")
  assert(type(values) == "table", label .. ": templates need their display values")
  assert(type(fontDef) == "table", label .. ": the printing font definition is required")
  local expanded = {}
  for _, token in ipairs(tokens) do
    if type(token) ~= "table" then
      fail(label, "template tokens are records")
    end
    if token.kind == "substitution" then
      local args = token.args
      if type(args) ~= "table" then
        fail(label, "a substitution names its finite integer source field slot")
      end
      local rawSlot = (args --[[@as table<integer, unknown>]])[1]
      if type(rawSlot) ~= "number" or rawSlot % 1 ~= 0 then
        fail(label, "a substitution names its finite integer source field slot")
      end
      local slot = rawSlot --[[@as integer]]
      local value = values[slot]
      if type(value) == "number" then
        if value % 1 ~= 0 or value ~= value then
          fail(label, "substitution slot " .. slot .. " needs a display value")
        end
        value = tostring(value)
      end
      if type(value) ~= "string" then
        fail(label, "unknown substitution slot " .. slot .. " has no display value")
      end
      local text = value --[[@as string]]
      for char in Utf8Glyphs.iter(text) do
        expanded[#expanded + 1] = { kind = "glyph", code = glyphCode(char, fontDef, label), text = char }
      end
    else
      expanded[#expanded + 1] = token
    end
  end
  return expanded
end

---@param tokens MessageToken[]
---@param fontDef table<string, unknown>
---@param context string
local function validateGlyphs(tokens, fontDef, context)
  local glyphs = fontDef.glyphs
  if type(glyphs) ~= "table" then
    fail(context, "the printing font carries its glyphs")
  end
  for _, token in ipairs(tokens) do
    if type(token) ~= "table" then
      fail(context, "token lines carry token records")
    end
    if token.kind == "glyph" and glyphs[token.code] == nil then
      fail(context, "glyph code " .. tostring(token.code) .. " is absent from the printing font")
    end
  end
end

---@param font table<string, unknown>
---@param fontDef table<string, unknown>
---@param tokens MessageToken[]
---@param context string
---@return number measured advance of the token line
local function measureLine(font, fontDef, tokens, context)
  if type(font.lineWidth) == "function" then
    local width = font.lineWidth(font, tokens)
    if type(width) ~= "number" or width ~= width or width < 0 then
      fail(context, "the borrowed font measures its line")
    end
    return width
  end
  local glyphs = fontDef.glyphs
  local spacing = fontDef.letterSpacing or 0
  local width = 0
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      local glyph = glyphs[token.code]
      local advance = type(glyph) == "table" and glyph.advance or nil
      assert(
        type(advance) == "number",
        context .. ": glyph code " .. tostring(token.code) .. " is absent from the printing font"
      )
      width = width + advance + spacing
    end
  end
  return width
end

---@param spec PreparedMenuText.Spec
---@param context string
---@return WindowTextLayout.Line[] laid-out lines with quads prepared on the borrowed font
local function buildLines(spec, context)
  local font = spec.font
  if type(font) ~= "table" or type(font.prepareLineQuads) ~= "function" then
    fail(context, "specs borrow a font renderer that prepares line quads")
  end
  local fontDef = font.fontDef
  if type(fontDef) ~= "table" and type(font.glyphs) == "table" then
    fontDef = font
  end
  if type(fontDef) ~= "table" or type(fontDef.glyphs) ~= "table" then
    fail(context, "the borrowed font carries its font definition")
  end
  local width = spec.width
  if type(width) ~= "number" or width ~= width or width <= 0 or width % 1 ~= 0 then
    fail(context, "specs carry a positive integer window width")
  end
  local originX = spec.x or 0
  local originY = spec.y or 0
  if type(originX) ~= "number" or originX ~= originX or type(originY) ~= "number" or originY ~= originY then
    fail(context, "specs carry numeric x/y origins")
  end
  local align = spec.align or "left"
  if align ~= "left" and align ~= "center" and align ~= "right" then
    fail(context, "spec alignment is left, center, or right")
  end

  ---@type MessageToken[]?
  local tokens
  if spec.tokens ~= nil and spec.template ~= nil then
    fail(context, "specs carry tokens or a template, not both")
  elseif spec.tokens ~= nil then
    if type(spec.tokens) ~= "table" or #spec.tokens < 1 then
      fail(context, "plain specs carry their tokens")
    end
    for _, token in ipairs(spec.tokens) do
      if type(token) ~= "table" then
        fail(context, "plain specs carry token records")
      end
      if token.kind == "substitution" then
        fail(context, "substitution tokens belong to a template spec")
      end
    end
    tokens = spec.tokens
  elseif spec.template ~= nil then
    if type(spec.template) ~= "table" or #spec.template < 1 then
      fail(context, "template specs carry their template")
    end
    if type(spec.values) ~= "table" then
      fail(context, "template specs carry their positional values")
    end
    tokens = PreparedMenuText.formatTemplate(spec.template, spec.values, fontDef, context)
  else
    fail(context, "specs carry tokens or a template")
  end
  ---@type MessageToken[]
  local resolvedTokens = assert(tokens, context .. ": specs carry tokens or a template")
  validateGlyphs(resolvedTokens, fontDef, context)

  local x = originX
  if align ~= "left" then
    local measured = measureLine(font, fontDef, resolvedTokens, context)
    if align == "center" then
      x = originX + math.floor((width - measured) / 2)
    else
      x = originX + width - measured
    end
  end
  local ok, lines = pcall(WindowTextLayout.layout, resolvedTokens, fontDef, { width = width, x = x, y = originY })
  if not ok then
    fail(context, "layout failed: " .. tostring(lines))
  end
  for _, line in ipairs(lines) do
    local prepared, failure = pcall(font.prepareLineQuads, font, line.tokens)
    if not prepared then
      fail(context, "prepareLineQuads failed: " .. tostring(failure))
    end
  end
  return lines
end

---@return PreparedMenuText
function PreparedMenuText.new()
  return setmetatable({
    _committed = setmetatable({ _buckets = {}, _snapshots = {}, _specs = {} }, View),
    _staged = nil,
  }, PreparedMenuText)
end

---@return PreparedMenuText.View the committed view (identity-stable until an adopt)
function PreparedMenuText:committed()
  return self._committed
end

---@param bucket string
---@param key string
---@return WindowTextLayout.Line[]? committed lines for bucket/key, or nil
function PreparedMenuText:get(bucket, key)
  return self._committed:get(bucket, key)
end

-- Builds the candidate view for these specs copy-on-write from the
-- committed view: a bucket/key already committed (or built earlier
-- in this same preparation) is reused as the very same lines table
-- without measuring, formatting, or preparing quads again, but only
-- when the spec still matches its stored snapshot -- a mismatch
-- (different font, width, origin, alignment, tokens, or template
-- values under the same bucket/key) fails loudly naming the
-- bucket/key and leaves the committed view untouched. Re-supplying
-- the identical immutable spec table skips the comparison. When
-- nothing is new the committed view itself is returned; otherwise
-- the returned candidate is staged here and the committed view --
-- including every bucket table inside it -- stays untouched, on
-- success and on failure alike. Preparation is synchronous: it
-- always runs to completion or fails, never to a pending result
-- that would discard the work already done.
---@param specs PreparedMenuText.Spec[] dense declarative line specs
---@return PreparedMenuText.View candidate view (the committed one when nothing changed)
function PreparedMenuText:prepareCandidate(specs)
  assert(type(specs) == "table", "prepared menu text requires its line specs")
  local count = 0
  for key in pairs(specs) do
    count = count + 1
    assert(type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #specs, "prepared menu text specs are dense")
  end
  assert(count == #specs, "prepared menu text specs are dense")

  -- A new preparation supersedes any staged candidate before any
  -- fallible work, so a stale candidate can never be adopted.
  self._staged = nil
  local committed = self._committed
  local candidate = committed
  local copied = {}

  local function existing(bucket, key)
    if candidate ~= committed then
      local bucketLines = candidate._buckets[bucket]
      if bucketLines ~= nil and bucketLines[key] ~= nil then
        local snapshots = candidate._snapshots[bucket]
        local retained = candidate._specs[bucket]
        return bucketLines[key], snapshots ~= nil and snapshots[key] or nil, retained ~= nil and retained[key] or nil
      end
    end
    local bucketLines = committed._buckets[bucket]
    if bucketLines == nil or bucketLines[key] == nil then
      return nil, nil, nil
    end
    local snapshots = committed._snapshots[bucket]
    local retained = committed._specs[bucket]
    return bucketLines[key], snapshots ~= nil and snapshots[key] or nil, retained ~= nil and retained[key] or nil
  end

  local function writable(bucket)
    if candidate == committed then
      local buckets = {}
      for name, bucketLines in pairs(committed._buckets) do
        buckets[name] = bucketLines
      end
      local snapshots = {}
      for name, bucketSnapshots in pairs(committed._snapshots) do
        snapshots[name] = bucketSnapshots
      end
      local retained = {}
      for name, bucketSpecs in pairs(committed._specs) do
        retained[name] = bucketSpecs
      end
      candidate = setmetatable({ _buckets = buckets, _snapshots = snapshots, _specs = retained }, View)
    end
    if copied[bucket] ~= true then
      copied[bucket] = true
      local bucketCopy = {}
      for key, lines in pairs(candidate._buckets[bucket] or {}) do
        bucketCopy[key] = lines
      end
      candidate._buckets[bucket] = bucketCopy
      local snapshotCopy = {}
      for key, snapshot in pairs(candidate._snapshots[bucket] or {}) do
        snapshotCopy[key] = snapshot
      end
      candidate._snapshots[bucket] = snapshotCopy
      local retainedCopy = {}
      for key, retainedSpec in pairs(candidate._specs[bucket] or {}) do
        retainedCopy[key] = retainedSpec
      end
      candidate._specs[bucket] = retainedCopy
    end
    return candidate._buckets[bucket]
  end

  for index, spec in ipairs(specs) do
    if type(spec) ~= "table" then
      fail("prepared menu text spec " .. index, "specs are records")
    end
    local typedSpec = spec --[[@as PreparedMenuText.Spec]]
    local bucket = spec.bucket
    local key = spec.key
    local context = type(spec.role) == "string" and spec.role or (tostring(bucket) .. "/" .. tostring(key))
    if type(bucket) ~= "string" or bucket == "" then
      fail(context, "specs name their bucket")
    end
    if type(key) ~= "string" or key == "" then
      fail(context, "specs name their key (build dynamic keys with PreparedMenuText.key)")
    end
    local bucketName = bucket --[[@as string]]
    local keyName = key --[[@as string]]
    local existingLines, storedSnapshot, retainedSpec = existing(bucketName, keyName)
    if existingLines ~= nil then
      -- The identical immutable declaration table skips comparison;
      -- any other table must structurally match the snapshot.
      if retainedSpec ~= spec and not snapshotMatches(assert(storedSnapshot), typedSpec) then
        fail(
          context,
          "spec mismatch for bucket " .. string.format("%q", bucketName) .. " key " .. string.format("%q", keyName)
        )
      end
    else
      local lines = buildLines(typedSpec, context)
      -- Snapshot after buildLines validation, from the spec as
      -- supplied (tokens, or template+values).
      local snapshot = specSnapshot(typedSpec, context)
      writable(bucketName)[keyName] = lines
      candidate._snapshots[bucketName][keyName] = snapshot
      candidate._specs[bucketName][keyName] = typedSpec
    end
  end

  if candidate ~= committed then
    self._staged = candidate
  end
  return candidate
end

-- Publishes a staged candidate as the committed view. Adopting the
-- committed view itself is a no-op; any other candidate must be the
-- one this owner staged most recently.
---@param candidate PreparedMenuText.View
---@return PreparedMenuText.View the committed view
function PreparedMenuText:adopt(candidate)
  if candidate == self._committed then
    return candidate
  end
  assert(
    type(candidate) == "table" and self._staged == candidate,
    "a prepared menu text candidate adopts exactly once, before being superseded"
  )
  self._committed = candidate
  self._staged = nil
  return candidate
end

return PreparedMenuText
