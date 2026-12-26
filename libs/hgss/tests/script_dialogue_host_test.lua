-- ScriptDialogueHost tests: buffered text values resolve through the world
-- (an integer backed by a variable renders its numeric value, never its
-- identifier; the opposite-protagonist name resolves from the generated name
-- bank selected by the player profile gender with scoped bank ownership),
-- unsupported buffered text forms are attributed faults rather than visible
-- markers, and the message-bank error codes flow through.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local ScriptDialogueHost = require("libs.hgss.src.script.ScriptDialogueHost")
local FieldDialogueController = require("libs.hgss.src.ui.FieldDialogueController")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local FieldYesNoController = require("libs.hgss.src.ui.FieldYesNoController")

local T = {}

local FIELD = FieldMessageFixture

-- One message whose only content is a player-name substitution.
local function substitutionBankMessages()
  return {
    {
      FIELD.control(0x0100, { 0, 0 }),
      FIELD.eos(),
    },
  }
end

-- A name-bank fixture in the shape the generated message cache publishes:
-- plain glyph text plus a terminal eos, addressable by message id.
local function glyphTokensFor(word)
  local tokens = {}
  for i = 1, #word do
    local ch = word:sub(i, i)
    tokens[#tokens + 1] = FIELD.glyph(0x0400 + string.byte(ch), ch)
  end
  tokens[#tokens + 1] = FIELD.eos()
  return tokens
end

local function nameBankMessages(zeroName, oneName)
  return { glyphTokensFor(zeroName), glyphTokensFor(oneName) }
end

-- A message fixture carrying the same substitution control at two distinct
-- slots: each occurrence must resolve from its own slot.
local function twoSlotBankMessages()
  return {
    {
      FIELD.control(0x0100, { 0, 0 }),
      FIELD.control(0x0100, { 1, 0 }),
      FIELD.eos(),
    },
  }
end

local function host(opts)
  opts = opts or {}
  local provider = opts.provider
    or assert(
      FieldMessageFixture.provider({ [542] = substitutionBankMessages(), [445] = nameBankMessages("Ethan", "Lyra") })
    )
  local controller = {
    open = function(self, request)
      self.request = request
    end,
    close = function(self)
      self.request = nil
    end,
    isModal = function(self)
      return self.request ~= nil
    end,
    status = function()
      return { state = "WAITING_CLOSE", pageIndex = 1, revealedGlyphs = 1 }
    end,
  }
  local fontDef = {
    charmap = {
      ["1"] = 0x0101,
      ["2"] = 0x0102,
      ["3"] = 0x0103,
      ["4"] = 0x0104,
      ["5"] = 0x0105,
      ["6"] = 0x0106,
      ["7"] = 0x0107,
      ["8"] = 0x0108,
      ["9"] = 0x0109,
      ["0"] = 0x0110,
      -- The name fixtures resolve through the same text parser as the
      -- runtime, so every letter of the player and counterpart names needs
      -- a field glyph here.
      ["G"] = 0x0111,
      ["o"] = 0x0112,
      ["l"] = 0x0113,
      ["d"] = 0x0114,
      ["L"] = 0x0115,
      ["y"] = 0x0116,
      ["r"] = 0x0117,
      ["a"] = 0x0118,
      ["E"] = 0x0119,
      ["t"] = 0x011A,
      ["h"] = 0x011B,
      ["n"] = 0x011C,
      -- The department store floor labels read "1F".."6F" and "B1F" from
      -- the generated floor-label bank.
      ["F"] = 0x011D,
      ["B"] = 0x011E,
      -- Right-aligned integers pad with the source's narrow space glyph.
      [" "] = 0x011F,
    },
  }
  local gender = opts.gender or 0
  return ScriptDialogueHost.new({
    controller = controller,
    yesNoController = FieldYesNoController.new(),
    provider = provider,
    layout = function(formatted)
      return formatted
    end,
    fontDef = fontDef,
    player = {
      name = function()
        return "Gold"
      end,
      rivalName = function()
        return "Eland"
      end,
      gender = function()
        return gender
      end,
    },
    world = opts.world,
    frameIndex = opts.frameIndex,
  }),
    controller,
    provider
end

function T.yes_no_choice_leaves_ordinary_dialogue_open()
  local hostObject = host()
  local node = { message = "msg.hgss.0542.00000" }
  hostObject:openMessage(node)
  hostObject:startPrint(node.message, { [0] = { text = "player_name" } }, {})
  hostObject.resolveMessage = function(_, request)
    return { text = request.id == 42 and "Yes" or "No" }
  end

  Assert.isTrue(hostObject:isOpen())
  hostObject:askYesNo()
  Assert.isTrue(hostObject:isOpen(), "opening the choice keeps ordinary dialogue open")
  hostObject:closeYesNo()
  Assert.isTrue(hostObject:isOpen(), "closing the choice leaves ordinary dialogue script-owned")
end

function T.yes_no_options_match_the_choice_opened_by_the_script_host()
  local hostObject = host({ frameIndex = 4 })
  hostObject.resolveMessage = function(_, request)
    return { text = request.id == 42 and "Ja" or "Nein" }
  end

  local options = hostObject:yesNoOptions()
  Assert.deepEqual(options, { yesText = "Ja", noText = "Nein", frameIndex = 4 })

  hostObject:askYesNo()
  local presentation = assert(hostObject:yesNoPresentation())
  Assert.equal(presentation.yesText, options.yesText)
  Assert.equal(presentation.noText, options.noText)
  Assert.equal(presentation.frameIndex, options.frameIndex)
end

-- An integer text value backed by a variable renders the variable's numeric
-- value, not its identifier.
function T.integer_text_value_renders_the_variable_value()
  local world = {
    getVar = function(_, id)
      assert(id == "VAR_COINS")
      return 42
    end,
  }
  local h = host({ world = world })
  h:openMessage({})
  h:startPrint("msg.hgss.0542.00000", { [0] = { text = "integer", value = { value = "var", id = "VAR_COINS" } } })
  local hostObject = h --[[@as { _controller: { request: { message: { text: string } }|nil } }]]
  local text = hostObject._controller.request.message.text
  Assert.equal(text, "42")
end

-- A literal integer text value (ScrCmd_BufferInteger with an immediate
-- operand, as the Daily Drawing prize announcement buffers its prize tier)
-- renders its own digits instead of faulting as unresolvable.
function T.literal_integer_text_value_renders_its_digits()
  local h = host({})
  h:openMessage({})
  h:startPrint("msg.hgss.0542.00000", { [0] = { text = "integer", value = 3 } })
  local hostObject = h --[[@as { _controller: { request: { message: { text: string } }|nil } }]]
  local text = hostObject._controller.request.message.text
  Assert.equal(text, "3", "a literal buffered integer prints its digits")
end

-- BufferIntEx's integer text value keeps the source fixed width and padding
-- mode: leading zeros fill the width on the left, right alignment fills it
-- with spaces, and the default/no-padding form keeps the number's own digits.
function T.formatted_integer_text_values_keep_their_width_and_padding()
  local function rendered(descriptor, value)
    local world = {
      getVar = function(_, id)
        assert(id == "VAR_COINS")
        return value
      end,
    }
    local h = host({ world = world })
    h:openMessage({})
    h:startPrint("msg.hgss.0542.00000", { [0] = descriptor })
    local hostObject = h --[[@as { _controller: { request: { message: { text: string } }|nil } }]]
    return assert(hostObject._controller.request, "the formatted message request is open").message.text
  end
  local value = { value = "var", id = "VAR_COINS" }
  Assert.equal(
    rendered({ text = "integer", value = value, width = 5, pad = "zero" }, 12),
    "00012",
    "leading zeros fill the fixed width"
  )
  Assert.equal(
    rendered({ text = "integer", value = value, width = 5, pad = "space" }, 12),
    "   12",
    "right alignment pads the fixed width with spaces"
  )
  Assert.equal(
    rendered({ text = "integer", value = value, pad = "none" }, 12),
    "12",
    "without a width the number keeps its own digits"
  )
end

-- The dialogue request carries the player-selected HGSS user-frame index,
-- captured at open time from the injected player options: every print the
-- host starts stamps the same frame, and a host without options starts
-- prints without one rather than inventing a frame.
function T.start_print_stamps_the_player_frame_on_the_request()
  local world = {
    getVar = function()
      return 42
    end,
  }
  local binding = { [0] = { text = "integer", value = { value = "var", id = "VAR_COINS" } } }
  local h = host({ frameIndex = 4, world = world })
  h:openMessage({})
  h:startPrint("msg.hgss.0542.00000", binding)
  local hostObject = h --[[@as { _controller: { request: { frameIndex: number|nil }|nil } }]]
  Assert.equal(hostObject._controller.request.frameIndex, 4)

  local noFrameHost = host({ world = world })
  noFrameHost:openMessage({})
  noFrameHost:startPrint("msg.hgss.0542.00000", binding)
  local noFrameObject = noFrameHost --[[@as { _controller: { request: { frameIndex: number|nil }|nil } }]]
  Assert.isNil(noFrameObject._controller.request.frameIndex)
end

-- A buffered text form the host does not implement is an attributed fault,
-- never a marker left visible in the stream.
function T.unsupported_text_form_faults()
  local world = {
    getVar = function()
      return 0
    end,
  }
  local h = host({ world = world })
  h:openMessage({})
  local err = Assert.throws(function()
    h:startPrint("msg.hgss.0542.00000", { [0] = { text = "mystery_form" } })
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_UNSUPPORTED_REACHABLE")
end

-- A non-erasing close is an attributed fault; the message-bank error codes
-- flow through unchanged.
function T.close_and_bank_errors_are_attributed()
  local h = host({})
  local err = Assert.throws(function()
    h:close(false)
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_SERVICE_MISSING")
  local bankErr = Assert.throws(function()
    h:resolveMessage("msg.hgss.9999.00000", {}, {})
  end)
  Assert.isTrue(Errors.is(bankErr))
  Assert.equal(bankErr.code, "MESSAGE_BANK_MISSING")
end

-- The same substitution control at two distinct slots resolves each
-- occurrence from its own slot: the resolver must read the slot from the
-- token's own args, never from the first occurrence.
function T.same_control_at_two_slots_resolves_each_from_its_own_slot()
  local world = {
    getVar = function(_, id)
      assert(id == "VAR_A" or id == "VAR_B")
      return id == "VAR_A" and 1 or 2
    end,
  }
  local provider = assert(FieldMessageFixture.provider({ [543] = twoSlotBankMessages() }))
  local h = host({ world = world, provider = provider })
  local formatted = h:resolveMessage("msg.hgss.0543.00000", {
    [0] = { text = "integer", value = { value = "var", id = "VAR_A" } },
    [1] = { text = "integer", value = { value = "var", id = "VAR_B" } },
  }, {})
  Assert.equal(formatted.text, "12", "each occurrence resolves from its own slot")
  Assert.isFalse(formatted.hadUnresolvedSubstitutions)
end

-- A message with an unresolvable substitution fails explicitly instead of
-- reaching the UI partially formatted.
function T.unresolved_substitution_fails_explicitly()
  local h = host({})
  local err = Assert.throws(function()
    h:resolveMessage("msg.hgss.0542.00000", {}, {})
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_INVALID_REFERENCE")
  Assert.equal(err.context.bankId, 542)
  Assert.equal(err.context.messageId, 0)
end

-- The rival's name is the saved profile name, never a bank message.
function T.rival_name_resolves_to_the_saved_rival_name()
  local h = host()
  local formatted = h:resolveMessage("msg.hgss.0542.00000", { [0] = { text = "rival_name" } }, {})
  Assert.equal(formatted.text, "Eland")
  Assert.isFalse(formatted.hadUnresolvedSubstitutions)
end

-- The opposite-protagonist name comes from the generated name bank selected
-- by the player profile gender: a male player reads message 1.
function T.friend_name_resolves_to_the_male_counterpart_name_for_a_male_player()
  local h = host({ gender = 0 })
  local formatted = h:resolveMessage("msg.hgss.0542.00000", { [0] = { text = "friend_name" } }, {})
  Assert.equal(formatted.text, "Lyra")
  Assert.isFalse(formatted.hadUnresolvedSubstitutions)
  -- Only replacement glyphs splice into the host template: the name bank's
  -- own terminal marker must not leak into the formatted stream.
  local eosCount = 0
  for _, token in ipairs(formatted.tokens) do
    if token.kind == "eos" then
      eosCount = eosCount + 1
    end
  end
  Assert.equal(eosCount, 1, "exactly the host template's own terminal marker survives")
  Assert.equal(formatted.tokens[#formatted.tokens].kind, "eos", "the terminal marker stays terminal")
end

-- A female player reads message 0 instead.
function T.friend_name_resolves_to_the_female_counterpart_name_for_a_female_player()
  local h = host({ gender = 1 })
  local formatted = h:resolveMessage("msg.hgss.0542.00000", { [0] = { text = "friend_name" } }, {})
  Assert.equal(formatted.text, "Ethan")
  Assert.isFalse(formatted.hadUnresolvedSubstitutions)
end

-- The nested name-bank acquisition is scoped: after a successful resolution
-- the provider holds no more references than before it.
function T.friend_name_resolution_releases_the_name_bank()
  local _, _, provider = host({})
  local before = provider:stats().references
  for _, gender in ipairs({ 0, 1 }) do
    local h = host({ provider = provider, gender = gender })
    h:resolveMessage("msg.hgss.0542.00000", { [0] = { text = "friend_name" } }, {})
  end
  Assert.equal(provider:stats().references, before, "the name bank reference must be released")
end

-- A failure while reading the name bank still releases it before the
-- original fault reaches the caller: here the counterpart name carries a
-- character with no field glyph, so substitution parsing fails.
function T.failed_friend_name_read_releases_the_name_bank()
  local provider = assert(FieldMessageFixture.provider({
    [542] = substitutionBankMessages(),
    [445] = nameBankMessages("Ethan", "Lyr~"),
  }))
  local h = host({ provider = provider, gender = 0 })
  local before = provider:stats().references
  local err = Assert.throws(function()
    h:resolveMessage("msg.hgss.0542.00000", { [0] = { text = "friend_name" } }, {})
  end)
  Assert.isTrue(Errors.is(err), "the original name-bank fault must propagate attributed")
  Assert.equal(
    err.code,
    "MESSAGE_SUBSTITUTION_UNRESOLVED",
    "the fault must come from name parsing, not a generic branch"
  )
  Assert.equal(provider:stats().references, before, "the name bank reference must be released on failure")
end

-- The player-name form keeps resolving through the player facade,
-- unchanged by the counterpart-name support.
function T.player_name_resolution_is_unchanged()
  local h = host({})
  local formatted = h:resolveMessage("msg.hgss.0542.00000", { [0] = { text = "player_name" } }, {})
  Assert.equal(formatted.text, "Gold")
  Assert.isFalse(formatted.hadUnresolvedSubstitutions)
end

-- The generated floor-label bank the department store floor text reads
-- (src/message_format.c::BufferDeptStoreFloorNo): msg_0191_00116..00121 are
-- 1F..6F, 00122 is the basement label, and 00125 the roof label.
local function floorLabelBankMessages()
  local labels = { [122] = "B1F", [125] = "ROOF" }
  for floor = 1, 6 do
    labels[115 + floor] = floor .. "F"
  end
  local messages = {}
  for index = 1, 126 do
    messages[index] = { FIELD.eos() }
  end
  for messageId, text in pairs(labels) do
    messages[messageId + 1] = glyphTokensFor(text)
  end
  return messages
end

-- A department store floor buffer reads the storey's own label: floor 0 is the
-- basement message, floors 1..6 are the 1F..6F messages, and a floor outside
-- that source table is an attributed fault instead of an unrelated read.
function T.department_store_floor_label_resolves_the_source_storey_messages()
  local provider = assert(FieldMessageFixture.provider({
    [542] = substitutionBankMessages(),
    [191] = floorLabelBankMessages(),
  }))
  local h = host({ provider = provider })
  local function floorText(floor)
    h:openMessage({})
    h:startPrint("msg.hgss.0542.00000", { [0] = { text = "dept_store_floor_no", floor = floor } })
    local hostObject = h --[[@as { _controller: { request: { message: { text: string } }|nil } } ]]
    return assert(hostObject._controller.request).message.text
  end
  local before = provider:stats().references
  Assert.equal(floorText(0), "B1F", "floor 0 reads the basement label")
  for floor = 1, 6 do
    Assert.equal(floorText(floor), floor .. "F", "floor " .. floor .. " reads its own storey label")
  end
  Assert.equal(provider:stats().references, before, "resolved floor labels release their bank")

  local outOfRange = Assert.throws(function()
    floorText(7)
  end)
  Assert.isTrue(Errors.is(outOfRange), "a floor beyond the source table is an attributed fault")
  Assert.equal(outOfRange.code, "SCRIPT_INVALID_REFERENCE")
  local notAFloor = Assert.throws(function()
    floorText("2")
  end)
  Assert.isTrue(Errors.is(notAFloor), "a non-integer floor is an attributed fault")
  Assert.equal(notAFloor.code, "SCRIPT_INVALID_REFERENCE")
  Assert.equal(provider:stats().references, before, "an invalid floor acquires no bank")
end

-- A pokeathlon course-name buffer reads the generated course-name bank:
-- the source course id selects its own message, a variable-backed id
-- resolves through the world, and an id outside the source course table
-- is an attributed fault instead of an unrelated read.
function T.pokeathlon_course_name_resolves_the_source_course_messages()
  local messages = {}
  for courseId = 0, 10 do
    messages[courseId + 1] = glyphTokensFor(tostring(courseId % 10))
  end
  local provider = assert(FieldMessageFixture.provider({
    [542] = substitutionBankMessages(),
    [313] = messages,
  }))
  local world = {
    getVar = function(_, id)
      assert(id == "VAR_COURSE")
      return 3
    end,
  }
  local h = host({ provider = provider, world = world })
  local function courseText(descriptor)
    h:openMessage({})
    h:startPrint("msg.hgss.0542.00000", { [0] = descriptor })
    local hostObject = h --[[@as { _controller: { request: { message: { text: string } }|nil } } ]]
    return assert(hostObject._controller.request).message.text
  end
  local before = provider:stats().references
  Assert.equal(courseText({ text = "pokeathlon_course_name", value = 2 }), "2", "course 2 reads its own message")
  Assert.equal(
    courseText({ text = "pokeathlon_course_name", value = { value = "var", id = "VAR_COURSE" } }),
    "3",
    "a variable course id resolves through the world"
  )
  Assert.equal(provider:stats().references, before, "resolved course names release their bank")

  local outOfRange = Assert.throws(function()
    courseText({ text = "pokeathlon_course_name", value = 11 })
  end)
  Assert.isTrue(Errors.is(outOfRange), "a course beyond the source table is an attributed fault")
  Assert.equal(outOfRange.code, "SCRIPT_INVALID_REFERENCE")
  Assert.equal(provider:stats().references, before, "an invalid course acquires no bank")
end

-- Mon and party text identities resolve through the injected live service
-- and its catalog; out-of-range positions fail explicitly, and a host
-- without a service keeps faulting instead of rendering a marker.
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local Lcrng = require("libs.mons.src.gen4.Lcrng")

local function monsHost()
  local catalog = CatalogFixture.makeCatalog()
  local bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xEEEEEEEE):capture())
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = bucket,
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  Assert.isTrue(service:giveMon({
    species = "CHIKORITA",
    level = 5,
    heldItem = "NONE",
    form = 0,
    location = 7,
    date = CatalogFixture.metDate(),
  }))
  local factory = CatalogFixture.makeFactory(0x1234, catalog)
  local nicknamed = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 5 }))
  nicknamed.nickname = "GNARLY"
  Assert.isTrue(service:addMon(nicknamed))
  local charmap = {}
  for key, code in pairs(CatalogFixture.CHARMAP) do
    charmap[key] = code
  end
  for byte = string.byte("a"), string.byte("z") do
    local char = string.char(byte)
    if charmap[char] == nil then
      charmap[char] = 0x2000 + byte
    end
  end
  local _, controller = host({})
  local withMons = ScriptDialogueHost.new({
    controller = controller,
    yesNoController = FieldYesNoController.new(),
    provider = assert(FieldMessageFixture.provider({ [542] = substitutionBankMessages() })),
    layout = function(formatted)
      return formatted
    end,
    fontDef = { charmap = charmap },
    player = {
      name = function()
        return "Gold"
      end,
      gender = function()
        return 0
      end,
    },
    world = {
      getVar = function(_, id)
        return id
      end,
    },
    mons = service,
  })
  return withMons, service
end

-- ScrCmd_BufferBoxMonNick names one stored mon by its source slot order:
-- PCStorage_GetMonByIndexPair splits the slot into box * 30 + slot.
function T.boxed_mon_text_resolves_the_stored_nickname()
  local withMons, service = monsHost()
  local preparation = assert(service:preparePcChanges({
    partyRevision = service:partyRevision(),
    boxRevision = service:boxRevision(),
  }, {
    boxUpdates = {
      { box = 0, slot = 0, mon = service:partyMon(0) },
      { box = 1, slot = 2, mon = service:partyMon(1) },
    },
  }))
  preparation:publish()
  local function textAt(descriptor)
    withMons:openMessage({})
    withMons:startPrint("msg.hgss.0542.00000", { [0] = descriptor })
    local hostObject = withMons --[[@as { _controller: { request: { message: { text: string } }|nil } }]]
    return assert(hostObject._controller.request).message.text
  end
  Assert.equal(
    textAt({ text = "box_mon_nickname", boxSlot = 0 }),
    "CHIKORITA",
    "an unnamed stored mon shows its species"
  )
  Assert.equal(
    textAt({ text = "box_mon_nickname", boxSlot = 32 }),
    "GNARLY",
    "the stored nickname resolves by box slot"
  )
  local err = Assert.throws(function()
    textAt({ text = "box_mon_nickname", boxSlot = 33 })
  end)
  Assert.isTrue(Errors.is(err), "an unoccupied box slot is an attributed fault")
end

function T.party_text_resolves_species_nickname_move_and_nature()
  local withMons = monsHost()
  local function textAt(descriptor)
    withMons:openMessage({})
    withMons:startPrint("msg.hgss.0542.00000", { [0] = descriptor })
    local hostObject = withMons --[[@as { _controller: { request: { message: { text: string } }|nil } }]]
    return assert(hostObject._controller.request).message.text
  end
  Assert.equal(textAt({ text = "party_species_name", position = 0 }), "CHIKORITA")
  Assert.equal(textAt({ text = "party_nickname", position = 1 }), "GNARLY")
  Assert.equal(textAt({ text = "party_nickname", position = 0 }), "CHIKORITA")
  Assert.equal(textAt({ text = "species_name", value = 158 }), "TOTODILE")
  Assert.equal(textAt({ text = "move_name", value = 33 }), "Tackle")
  Assert.equal(textAt({ text = "nature_name", value = 0 }), "Hardy")
  Assert.equal(textAt({ text = "party_mon_move_name", position = 0, moveSlot = 0 }), "Tackle")
end

function T.party_text_out_of_range_fails_explicitly()
  local withMons = monsHost()
  withMons:openMessage({})
  local err = Assert.throws(function()
    withMons:startPrint("msg.hgss.0542.00000", { [0] = { text = "party_species_name", position = 9 } })
  end)
  Assert.isTrue(Errors.is(err))
end

function T.party_text_without_a_service_stays_unsupported()
  local h = host({})
  h:openMessage({})
  local err = Assert.throws(function()
    h:startPrint("msg.hgss.0542.00000", { [0] = { text = "party_species_name", position = 0 } })
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_UNSUPPORTED_REACHABLE")
end

-- Item and pocket text resolves through the injected item catalog: normal,
-- indefinite, and plural display forms render the generated strings, and a
-- native pocket identity renders its generated pocket display name. Scalar
-- and variable operands both evaluate through the world.
local ItemFixture = require("libs.items.tests.item_fixture")

local function asciiCharmap()
  local charmap = {}
  for byte = 32, 126 do
    charmap[string.char(byte)] = 0x2000 + byte
  end
  return charmap
end

local function itemTextHost(opts)
  opts = opts or {}
  local catalog = CatalogFixture.makeCatalog()
  local bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xDDDDDDDD):capture())
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = bucket,
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local hostOptions = {
    controller = opts.controller,
    provider = opts.provider,
    layout = function(formatted)
      return formatted
    end,
    fontDef = { charmap = asciiCharmap() },
    player = {
      name = function()
        return "Gold"
      end,
      gender = function()
        return 0
      end,
    },
    world = opts.world,
  }
  if opts.mons ~= false then
    hostOptions.mons = opts.mons == nil and service or opts.mons
  end
  if opts.withItems ~= false then
    hostOptions.items = ItemFixture.makeCatalog()
  end
  local controller = {
    open = function(self, request)
      self.request = request
    end,
    close = function(self)
      self.request = nil
    end,
    isModal = function(self)
      return self.request ~= nil
    end,
    status = function()
      return { state = "WAITING_CLOSE", pageIndex = 1, revealedGlyphs = 1 }
    end,
  }
  hostOptions.controller = controller
  hostOptions.yesNoController = FieldYesNoController.new()
  hostOptions.provider = assert(FieldMessageFixture.provider({ [542] = substitutionBankMessages() }))
  local withItems = ScriptDialogueHost.new(hostOptions)
  return withItems, catalog
end

local function textAt(withItems, descriptor)
  withItems:openMessage({})
  withItems:startPrint("msg.hgss.0542.00000", { [0] = descriptor })
  local hostObject = withItems --[[@as { _controller: { request: { message: { text: string } }|nil } }]]
  return assert(hostObject._controller.request).message.text
end

function T.item_text_resolves_catalog_display_forms()
  local withItems = itemTextHost()
  Assert.equal(textAt(withItems, { text = "item_name", value = 17 }), "Potion")
  Assert.equal(textAt(withItems, { text = "item_name_indefinite", value = 17 }), "a Potion")
  Assert.equal(textAt(withItems, { text = "item_name_plural", value = 17 }), "Potions")
  Assert.equal(textAt(withItems, { text = "pocket_name", value = 1 }), "Medicine")
end

function T.capitalized_text_upper_cases_the_first_character_of_the_wrapped_text()
  local withItems = itemTextHost()
  local source = { text = "item_name_indefinite", value = 17 }
  Assert.equal(textAt(withItems, { text = "capitalized", source = source }), "A Potion")
  Assert.equal(textAt(withItems, { text = "capitalized", source = { text = "item_name", value = 17 } }), "Potion")
end

function T.item_text_evaluates_variable_operands()
  local world = {
    getVar = function(_, id)
      assert(id == "VAR_ITEM" or id == "VAR_POCKET")
      return id == "VAR_ITEM" and 17 or 1
    end,
  }
  local withItems = itemTextHost({ world = world })
  Assert.equal(textAt(withItems, { text = "item_name", value = { value = "var", id = "VAR_ITEM" } }), "Potion")
  Assert.equal(textAt(withItems, { text = "pocket_name", value = { value = "var", id = "VAR_POCKET" } }), "Medicine")
end

function T.tmhm_text_resolves_the_taught_move_through_the_mon_catalog()
  local withItems, monCatalog = itemTextHost()
  local expected = monCatalog:moveByNativeId(15).name
  Assert.equal(expected, "Cut")
  Assert.equal(textAt(withItems, { text = "tmhm_move_name", value = 420 }), expected)
end

function T.tmhm_text_rejects_a_non_machine_item()
  local withItems = itemTextHost()
  local err = Assert.throws(function()
    textAt(withItems, { text = "tmhm_move_name", value = 17 })
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_INVALID_REFERENCE")
end

function T.tmhm_text_without_the_mon_service_faults()
  local withItems = itemTextHost({ mons = false })
  local err = Assert.throws(function()
    textAt(withItems, { text = "tmhm_move_name", value = 420 })
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_SERVICE_MISSING")
end

function T.berry_text_selects_the_quantity_dependent_form()
  local world = {
    getVar = function(_, id)
      assert(id == "VAR_BERRY" or id == "VAR_COUNT")
      return id == "VAR_BERRY" and 149 or 2
    end,
  }
  local withItems = itemTextHost({ world = world })
  Assert.equal(textAt(withItems, { text = "berry_name", item = 149, quantity = 1 }), "Cheri Berry")
  Assert.equal(textAt(withItems, { text = "berry_name", item = 149, quantity = 2 }), "Cheri Berries")
  Assert.equal(
    textAt(withItems, {
      text = "berry_name",
      item = { value = "var", id = "VAR_BERRY" },
      quantity = { value = "var", id = "VAR_COUNT" },
    }),
    "Cheri Berries"
  )
end

function T.berry_text_rejects_a_non_berry_item()
  local withItems = itemTextHost()
  local err = Assert.throws(function()
    textAt(withItems, { text = "berry_name", item = 17, quantity = 1 })
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_INVALID_REFERENCE")
end

function T.item_text_without_a_catalog_stays_unsupported()
  local withItems = itemTextHost({ withItems = false })
  local err = Assert.throws(function()
    textAt(withItems, { text = "item_name", value = 17 })
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_UNSUPPORTED_REACHABLE")
end

-- Trainer-class text reads the plain bank 730 and the article-bearing
-- bank 731, including variable-backed class identities, with the
-- Capitalize wrapper applying the source first-character rule before
-- glyph parsing.
local function trainerTextHost(banks, world)
  local provider = assert(FieldMessageFixture.provider(banks))
  local controller = {
    open = function(self, request)
      self.request = request
    end,
    close = function(self)
      self.request = nil
    end,
    isModal = function(self)
      return self.request ~= nil
    end,
    status = function()
      return { state = "WAITING_CLOSE", pageIndex = 1, revealedGlyphs = 1 }
    end,
  }
  local hostObject = ScriptDialogueHost.new({
    controller = controller,
    yesNoController = FieldYesNoController.new(),
    provider = provider,
    layout = function(formatted)
      return formatted
    end,
    fontDef = { charmap = asciiCharmap() },
    player = {
      name = function()
        return "Gold"
      end,
      gender = function()
        return 0
      end,
    },
    world = world,
  })
  return hostObject, provider
end

function T.trainer_class_text_resolves_plain_indefinite_and_variable_forms()
  local h = trainerTextHost({
    [542] = substitutionBankMessages(),
    [730] = nameBankMessages("Youngster", "Lass"),
    [731] = nameBankMessages("a Youngster", "a Lass"),
  })
  Assert.equal(textAt(h, { text = "trainer_class_name", value = 0 }), "Youngster")
  Assert.equal(textAt(h, { text = "trainer_class_name", value = 1 }), "Lass")
  Assert.equal(textAt(h, { text = "trainer_class_name_indefinite", value = 1 }), "a Lass")
  Assert.equal(
    textAt(h, { text = "capitalized", source = { text = "trainer_class_name_indefinite", value = 1 } }),
    "A Lass",
    "capitalization applies before glyph parsing"
  )
  Assert.equal(
    textAt(h, { text = "capitalized", source = { text = "trainer_class_name", value = 0 } }),
    "Youngster",
    "capitalization keeps an already capital plain name"
  )
  local withWorld = trainerTextHost({
    [542] = substitutionBankMessages(),
    [730] = nameBankMessages("Youngster", "Lass"),
    [731] = nameBankMessages("a Youngster", "a Lass"),
  }, {
    getVar = function(_, id)
      assert(id == "VAR_CLASS")
      return 1
    end,
  })
  Assert.equal(
    textAt(withWorld, { text = "trainer_class_name", value = { value = "var", id = "VAR_CLASS" } }),
    "Lass",
    "class identities evaluate through the world"
  )
end

function T.trainer_class_text_releases_its_bank_on_success_and_failure()
  local banks = {
    [542] = substitutionBankMessages(),
    [730] = nameBankMessages("Youngster", "Lass"),
    [731] = nameBankMessages("a Youngster", "a Lass"),
  }
  local h, provider = trainerTextHost(banks)
  local before = provider:stats().references
  textAt(h, { text = "trainer_class_name", value = 0 })
  textAt(h, { text = "trainer_class_name_indefinite", value = 1 })
  Assert.equal(provider:stats().references, before, "resolved trainer text releases its bank")
  local missing = Assert.throws(function()
    textAt(h, { text = "trainer_class_name", value = 7 })
  end)
  Assert.isTrue(Errors.is(missing), "a missing class message stays an attributed fault")
  Assert.equal(provider:stats().references, before, "a missing message releases its bank")
  local negative = Assert.throws(function()
    textAt(h, { text = "trainer_class_name", value = -1 })
  end)
  Assert.isTrue(Errors.is(negative), "an invalid class identity stays an attributed fault")
  Assert.equal(provider:stats().references, before, "an invalid identity acquires no bank")
end

function T.fashion_and_background_names_resolve_their_source_banks()
  local world = {
    getVar = function(_, id)
      assert(id == "VAR_FASHION" or id == "VAR_BACKGROUND")
      return 1
    end,
  }
  local h, provider = trainerTextHost({
    [542] = substitutionBankMessages(),
    [216] = nameBankMessages("Red Cap", "Blue Cap"),
    [217] = nameBankMessages("a Red Cap", "a Blue Cap"),
    [218] = nameBankMessages("Contest Hall", "Cool Stage"),
  }, world)
  local before = provider:stats().references
  Assert.equal(textAt(h, { text = "fashion_name", value = 0 }), "Red Cap", "accessory 0 reads its plain name")
  Assert.equal(
    textAt(h, { text = "fashion_name", value = { value = "var", id = "VAR_FASHION" } }),
    "Blue Cap",
    "a variable accessory id resolves through the world"
  )
  Assert.equal(
    textAt(h, { text = "fashion_name_indefinite", value = { value = "var", id = "VAR_FASHION" } }),
    "a Blue Cap",
    "the indefinite accessory form reads the article bank"
  )
  Assert.equal(textAt(h, { text = "background_name", value = 0 }), "Contest Hall", "background 0 reads its name")
  Assert.equal(
    textAt(h, { text = "background_name", value = { value = "var", id = "VAR_BACKGROUND" } }),
    "Cool Stage",
    "a variable background id resolves through the world"
  )
  Assert.equal(provider:stats().references, before, "resolved fashion names release their bank")

  for _, invalid in ipairs({
    { text = "fashion_name", value = 100 },
    { text = "fashion_name_indefinite", value = -1 },
    { text = "background_name", value = 18 },
  }) do
    local err = Assert.throws(function()
      textAt(h, invalid)
    end)
    Assert.isTrue(Errors.is(err), "an invalid fashion identity is an attributed fault")
    Assert.equal(err.code, "SCRIPT_INVALID_REFERENCE")
  end
  Assert.equal(provider:stats().references, before, "invalid fashion identities acquire no bank")
end

function T.item_text_with_an_unknown_native_identity_faults()
  local withItems = itemTextHost()
  local err = Assert.throws(function()
    textAt(withItems, { text = "item_name", value = 9999 })
  end)
  Assert.isTrue(Errors.is(err), "an unknown native identity faults instead of rendering a marker")
end

local CURSOR = { cycle = { 0, 1, 2, 1 }, framePrinterTicks = 9 }

local function hostGlyph(text, code)
  return { kind = "glyph", code = code, text = text, raw = { code } }
end

local function hostLine(tokens)
  return { tokens = tokens, width = 0 }
end

local function hostPage(lines, breakKind)
  return { lines = lines, breakKind = breakKind }
end

local function printCharmap()
  local charmap = {}
  for byte = 32, 126 do
    charmap[string.char(byte)] = 0x2000 + byte
  end
  return charmap
end

-- Production controller behind the script host, fed by a test-local
-- precomputed one-page layout. The message provider carries a plain
-- two-glyph message the host resolves; the controller layout decides the
-- boundary shape under test.
local function productionHostWithPages(pages, opts)
  opts = opts or {}
  local provider = assert(FieldMessageFixture.provider({ [901] = nameBankMessages("AB", "AB") }))
  local controller = FieldDialogueController.new({
    audio = { play = function() end },
    layout = function()
      return { pages = pages, warnings = {}, lineHeight = 16, lineSpacing = 0 }
    end,
    policy = opts.policy or { interGlyphDelay = 0, glyphBudget = 1, abAcceleration = true },
    continueCursor = CURSOR,
  })
  local hostObject = ScriptDialogueHost.new({
    controller = controller,
    yesNoController = FieldYesNoController.new(),
    provider = provider,
    layout = function(formatted)
      return formatted
    end,
    fontDef = { charmap = printCharmap() },
    player = {
      name = function()
        return "Gold"
      end,
      gender = function()
        return 0
      end,
    },
  })
  return hostObject, controller
end

local function openTestMessage(hostObject)
  hostObject:openMessage({ message = "msg.hgss.0901.00000" })
  hostObject:startPrint("msg.hgss.0901.00000", {}, {})
end

local function revealToWait(hostObject, controller)
  local guard = 0
  while controller:status().state == "OPENING" or controller:status().state == "REVEALING" do
    hostObject:advance({})
    guard = guard + 1
    Assert.isTrue(guard < 40, "the test window reveals promptly")
  end
  return controller:status()
end

-- A trailing prompt boundary belongs to the native printer: quiet ticks
-- must not complete it, a held edge must not cross it, and one fresh edge
-- performs the clear handoff, which the host then holds for script closure.
function T.trailing_prompt_boundary_needs_a_fresh_edge_and_holds_the_clear_handoff()
  local hostObject, controller = productionHostWithPages({
    hostPage({ hostLine({ hostGlyph("A", 1), hostGlyph("B", 2) }) }, "prompt"),
  })
  openTestMessage(hostObject)
  local waiting = revealToWait(hostObject, controller)
  Assert.equal(waiting.state, "WAITING_BOUNDARY", "a trailing prompt waits as a boundary")
  Assert.isFalse(hostObject:printProgress().done, "an unconfirmed trailing prompt is not printer completion")
  for _ = 1, 6 do
    hostObject:advance({})
    Assert.equal(controller:status().state, "WAITING_BOUNDARY", "quiet ticks must not cross the prompt")
    Assert.isFalse(hostObject:printProgress().done, "quiet ticks must not complete the printer")
  end
  hostObject:advance({ actionDown = true })
  Assert.equal(controller:status().state, "WAITING_BOUNDARY", "held input alone must not cross the prompt")
  hostObject:advance({ pressedAction = true, actionDown = true })
  local cleared = controller:status()
  Assert.equal(cleared.state, "CLOSING", "one fresh edge performs the prompt clear handoff")
  Assert.equal(#cleared.visibleLines, 0, "the clear handoff shows no stale prompt text")
  Assert.isTrue(hostObject:printProgress().done, "the clear handoff is printer completion")
  for _ = 1, 3 do
    hostObject:advance({})
    Assert.equal(controller:status().state, "CLOSING", "the host holds the handoff instead of closing it")
    Assert.isTrue(hostObject:isOpen(), "the window stays modal until script closure")
  end
  hostObject:close(true)
  Assert.isFalse(hostObject:isOpen(), "explicit script closure releases the window")
end

-- A trailing page boundary behaves the same way through the scroll effect:
-- the fresh edge enters the scroll, the scroll settles into the handoff,
-- and the host holds it for script closure.
function T.trailing_page_boundary_needs_a_fresh_edge_and_holds_the_scroll_handoff()
  local hostObject, controller = productionHostWithPages({
    hostPage({ hostLine({ hostGlyph("A", 1) }), hostLine({ hostGlyph("B", 2) }) }, "page"),
  })
  openTestMessage(hostObject)
  local waiting = revealToWait(hostObject, controller)
  Assert.equal(waiting.state, "WAITING_BOUNDARY", "a trailing page waits as a boundary")
  Assert.isFalse(hostObject:printProgress().done, "an unconfirmed trailing page is not printer completion")
  for _ = 1, 6 do
    hostObject:advance({})
    Assert.equal(controller:status().state, "WAITING_BOUNDARY", "quiet ticks must not cross the page")
    Assert.isFalse(hostObject:printProgress().done, "quiet ticks must not complete the printer")
  end
  hostObject:advance({ pressedAction = true, actionDown = true })
  Assert.equal(controller:status().state, "SCROLLING", "one fresh edge performs the page scroll effect")
  Assert.isFalse(hostObject:printProgress().done, "an unfinished scroll is not printer completion")
  local guard = 0
  while controller:status().state == "SCROLLING" do
    hostObject:advance({})
    guard = guard + 1
    Assert.isTrue(guard < 10, "the final scroll finishes on cadence")
    Assert.isFalse(
      hostObject:printProgress().done and controller:status().state == "SCROLLING",
      "scrolling must not report completion"
    )
  end
  Assert.equal(controller:status().state, "CLOSING", "the scroll settles into the handoff")
  Assert.isTrue(hostObject:printProgress().done, "the scroll handoff is printer completion")
  for _ = 1, 3 do
    hostObject:advance({})
    Assert.equal(controller:status().state, "CLOSING", "the host holds the handoff instead of closing it")
    Assert.isTrue(hostObject:isOpen(), "the window stays modal until script closure")
  end
  hostObject:close(true)
  Assert.isFalse(hostObject:isOpen(), "explicit script closure releases the window")
end

-- Plain end-of-text stays print-only: it completes without an invented
-- input wait, and a fresh edge at that wait belongs to the later script
-- owner rather than the controller.
function T.plain_end_of_text_completes_without_an_invented_input_wait()
  local hostObject, controller = productionHostWithPages({
    hostPage({ hostLine({ hostGlyph("A", 1), hostGlyph("B", 2) }) }, "eos"),
  })
  openTestMessage(hostObject)
  local waiting = revealToWait(hostObject, controller)
  Assert.equal(waiting.state, "WAITING_CLOSE", "plain end-of-text waits for close")
  Assert.isTrue(hostObject:printProgress().done, "plain end-of-text is printer completion without input")
  hostObject:advance({ pressedAction = true, actionDown = true })
  Assert.equal(controller:status().state, "WAITING_CLOSE", "the close wait keeps the edge for its script owner")
  Assert.isTrue(hostObject:isOpen(), "the window stays modal until script closure")
  hostObject:close(true)
  Assert.isFalse(hostObject:isOpen(), "explicit script closure releases the window")
end

function T.hold_preserves_the_completed_message_until_script_closure()
  local hostObject, controller = productionHostWithPages({
    hostPage({ hostLine({ hostGlyph("A", 1), hostGlyph("B", 2) }) }, "eos"),
  })
  openTestMessage(hostObject)
  local waiting = revealToWait(hostObject, controller)
  Assert.equal(waiting.state, "WAITING_CLOSE", "the message reaches its printer handoff")

  hostObject:hold()

  Assert.equal(controller:status().state, "WAITING_CLOSE", "hold keeps the completed printer box open")
  Assert.isTrue(hostObject:isOpen(), "the message remains available to the child UI")
  hostObject:close(true)
  Assert.isFalse(hostObject:isOpen(), "script closure releases the held message")
end

function T.hold_preserves_the_prompt_clear_handoff_until_script_closure()
  local hostObject, controller = productionHostWithPages({
    hostPage({ hostLine({ hostGlyph("A", 1), hostGlyph("B", 2) }) }, "prompt"),
  })
  openTestMessage(hostObject)
  local waiting = revealToWait(hostObject, controller)
  Assert.equal(waiting.state, "WAITING_BOUNDARY", "the message reaches its prompt boundary")
  hostObject:advance({ pressedAction = true, actionDown = true })
  Assert.equal(controller:status().state, "CLOSING", "the prompt clear reaches the held handoff")

  hostObject:hold()

  Assert.equal(controller:status().state, "CLOSING", "hold keeps the prompt clear handoff open")
  Assert.isTrue(hostObject:isOpen(), "the handoff stays modal for the child UI")
  hostObject:close(true)
  Assert.isFalse(hostObject:isOpen(), "script closure releases the held prompt")
end

-- TURBO hold-to-advance across a script-owned message: a held source turns
-- the printer's own page boundaries, while the final close edge surfaces as
-- the deferred duty of the script task that owns it.
function T.turbo_hold_advance_turns_pages_and_defers_the_script_owned_close()
  local hostObject, controller = productionHostWithPages({
    hostPage({ hostLine({ hostGlyph("A", 1) }) }, "prompt"),
    hostPage({ hostLine({ hostGlyph("B", 2) }) }, "eos"),
  }, { policy = TextSpeedPolicy.forSpeed("fastest") })
  local cadence = TextSpeedPolicy.forSpeed("fastest").holdAdvanceTicks
  openTestMessage(hostObject)
  Assert.equal(revealToWait(hostObject, controller).state, "WAITING_BOUNDARY")
  for _ = 1, cadence - 1 do
    hostObject:advance({ actionDown = true })
    Assert.equal(controller:status().state, "WAITING_BOUNDARY", "nothing turns before the cadence")
    Assert.isFalse(hostObject:holdAdvanceDue())
  end
  hostObject:advance({ actionDown = true })
  Assert.equal(controller:status().state, "REVEALING", "the held source turns the page")
  Assert.equal(controller:status().pageIndex, 2)
  Assert.equal(revealToWait(hostObject, controller).state, "WAITING_CLOSE")
  for _ = 1, cadence - 1 do
    hostObject:advance({ actionDown = true })
    Assert.equal(controller:status().state, "WAITING_CLOSE")
    Assert.isFalse(hostObject:holdAdvanceDue())
  end
  hostObject:advance({ actionDown = true })
  Assert.equal(
    controller:status().state,
    "WAITING_CLOSE",
    "the script owner keeps the close edge instead of the controller closing the window"
  )
  Assert.isTrue(hostObject:holdAdvanceDue(), "the cadence reports the deferred close edge")
  Assert.isTrue(hostObject:printProgress().done, "the deferred close is printer completion")
  hostObject:close(true)
  Assert.isFalse(hostObject:isOpen(), "script closure releases the box the held source finished")
end

return { tests = T }
