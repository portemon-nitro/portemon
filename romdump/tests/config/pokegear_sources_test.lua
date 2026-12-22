-- Producer Mom gift vectors: the normal purchases and resistance-berry
-- choices behind src/mom_gift.c (sGiftNormalTable order with exact
-- thresholds and costs, sGiftBerryTable order as Occa through Chilan).
-- Pure data and pure functions; no I/O and no runtime imports.

local Assert = require("tests.support.Assert")

local T = {
  tests = {},
}

local EXPECTED_PURCHASES = {
  { sourceIndex = 0, nativeItemId = 26, threshold = 900, cost = 600 },
  { sourceIndex = 1, nativeItemId = 79, threshold = 4000, cost = 270 },
  { sourceIndex = 2, nativeItemId = 26, threshold = 7000, cost = 600 },
  { sourceIndex = 3, nativeItemId = 251, threshold = 10000, cost = 100 },
  { sourceIndex = 4, nativeItemId = 81, threshold = 15000, cost = 3000 },
  { sourceIndex = 5, nativeItemId = 25, threshold = 19000, cost = 900 },
  { sourceIndex = 6, nativeItemId = 287, threshold = 30000, cost = 200 },
  { sourceIndex = 7, nativeItemId = 266, threshold = 40000, cost = 200 },
  { sourceIndex = 8, nativeItemId = 275, threshold = 50000, cost = 200 },
}

-- sGiftBerryTable is ITEM_OCCA_BERRY through ITEM_CHILAN_BERRY, native
-- identities 184 through 200 in source order.
local EXPECTED_BERRY_IDS = {
  184,
  185,
  186,
  187,
  188,
  189,
  190,
  191,
  192,
  193,
  194,
  195,
  196,
  197,
  198,
  199,
  200,
}

local function sources()
  return require("romdump.src.config.PokegearSources")
end

function T.tests.mom_purchases_match_the_source_gift_tables()
  local PokegearSources = sources()
  Assert.equal(#PokegearSources.momPurchases, 9, "Mom keeps nine normal purchases")
  for index, expected in ipairs(EXPECTED_PURCHASES) do
    local entry = PokegearSources.momPurchases[index]
    Assert.deepEqual(entry, expected, "normal purchase " .. (index - 1) .. " keeps its source identity and exact costs")
  end
  Assert.deepEqual(
    PokegearSources.momBerryItemIds,
    EXPECTED_BERRY_IDS,
    "Mom berries are the seventeen resistance berries, Occa through Chilan"
  )
end

function T.tests.mom_purchase_records_preserve_source_order_and_costs()
  local PokegearSources = sources()
  local records = PokegearSources.momPurchaseRecords("heartgold")
  Assert.equal(#records, 26, "the compiled Mom gift vectors stay complete")
  for index = 1, 9 do
    local record = records[index]
    local expected = EXPECTED_PURCHASES[index]
    Assert.equal(record.kind, "purchase", "record " .. index .. " is a normal purchase")
    Assert.equal(record.sourceIndex, expected.sourceIndex, "purchase order follows the source table")
    Assert.equal(record.nativeItemId, expected.nativeItemId, "purchase keeps its source item identity")
    Assert.equal(record.threshold, expected.threshold, "purchase keeps its source threshold")
    Assert.equal(record.cost, expected.cost, "purchase keeps its source cost")
  end
  for index = 10, 26 do
    local record = records[index]
    Assert.equal(record.kind, "berry", "record " .. index .. " is a berry fallback choice")
    Assert.equal(record.sourceIndex, index - 10, "berry order follows the source table")
    Assert.equal(record.nativeItemId, EXPECTED_BERRY_IDS[index - 9], "berry keeps its source resistance-berry identity")
    Assert.equal(record.threshold, 0, "berries carry no purchase threshold")
    Assert.equal(record.cost, 100, "berries keep their source cost")
  end
end

local function withSuppliedRadioAudio(supplied, fn)
  local PokegearSources = require("romdump.src.config.PokegearSources")
  local saved = PokegearSources.radioAudio
  PokegearSources.radioAudio = supplied
  local ok, err = pcall(fn)
  PokegearSources.radioAudio = saved
  if not ok then
    error(err, 0)
  end
end

local function syntheticRadioBinding()
  local PokegearSources = require("romdump.src.config.PokegearSources")
  local roles = assert(PokegearSources.radioAudioRoles, "the producer declares its radio role vocabulary")
  local binding = {}
  for index, role in ipairs(roles) do
    binding[role] = string.format("SEQ_TEST_RADIO_%03d", index)
  end
  return binding
end

function T.tests.radio_audio_records_select_validate_and_detach_the_supplied_binding()
  local PokegearSources = require("romdump.src.config.PokegearSources")
  Assert.isNil(
    withSuppliedRadioAudio(nil, function()
      return PokegearSources.radioAudioRecords("heartgold")
    end),
    "an absent supplied binding reads nil so preparation can report the missing input"
  )

  local heartgold = syntheticRadioBinding()
  local soulsilver = {}
  for role, symbol in pairs(heartgold) do
    soulsilver[role] = symbol .. "_SOULSILVER"
  end
  withSuppliedRadioAudio({ heartgold = heartgold, soulsilver = soulsilver }, function()
    local selected = assert(PokegearSources.radioAudioRecords("heartgold"))
    Assert.equal(selected["radio.music.march"], heartgold["radio.music.march"], "heartgold selects its own binding")
    Assert.equal(
      assert(PokegearSources.radioAudioRecords("soulsilver"))["radio.music.march"],
      soulsilver["radio.music.march"],
      "soulsilver selects its own binding"
    )
    selected["radio.music.march"] = "SEQ_MUTATED"
    Assert.equal(
      PokegearSources.radioAudioRecords("heartgold")["radio.music.march"],
      heartgold["radio.music.march"],
      "each read returns a detached copy of the supplied content metadata"
    )
  end)

  local missing = syntheticRadioBinding()
  missing["radio.music.march"] = nil
  withSuppliedRadioAudio({ heartgold = missing, soulsilver = missing }, function()
    local record, err = PokegearSources.radioAudioRecords("heartgold")
    Assert.isNil(record, "a binding missing a required role must not compile")
    Assert.notNil(err, "the missing role carries an attributed error")
    Assert.isTrue(
      tostring(err):find("radio.music.march", 1, true) ~= nil,
      "the missing role error names the role: " .. tostring(err)
    )
  end)

  local extra = syntheticRadioBinding()
  extra["radio.music.extra"] = "SEQ_TEST_EXTRA"
  withSuppliedRadioAudio({ heartgold = extra, soulsilver = extra }, function()
    local record, err = PokegearSources.radioAudioRecords("heartgold")
    Assert.isNil(record, "an extraneous role must not enter the catalog binding")
    Assert.notNil(err, "the extraneous role carries an attributed error")
    Assert.isTrue(
      tostring(err):find("radio.music.extra", 1, true) ~= nil,
      "the extraneous role error names the role: " .. tostring(err)
    )
  end)

  local malformed = syntheticRadioBinding()
  malformed["radio.music.march"] = 42
  withSuppliedRadioAudio({ heartgold = malformed, soulsilver = malformed }, function()
    local record, err = PokegearSources.radioAudioRecords("heartgold")
    Assert.isNil(record, "a non-string canonical reference must not enter the catalog binding")
    Assert.notNil(err, "the malformed reference carries an attributed error")
  end)
end

function T.tests.production_radio_audio_binding_names_catalog_sequences_for_every_role()
  local PokegearSources = sources()
  local sndseq = require("romdump.src.catalog.hgss.sndseq")
  local sequenceNames = {}
  for _, name in pairs(sndseq.byId) do
    sequenceNames[name] = true
  end
  local roles = assert(PokegearSources.radioAudioRoles, "the producer declares its radio role vocabulary")
  local roleSet = {}
  for _, role in ipairs(roles) do
    Assert.isNil(roleSet[role], "the producer role vocabulary repeats " .. tostring(role))
    roleSet[role] = true
  end
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local record, err = PokegearSources.radioAudioRecords(versionId)
    Assert.isNil(err, versionId .. " production radio binding validates: " .. tostring(err))
    record = assert(record, versionId .. " publishes its supplied radio audio binding")
    local count = 0
    for role, symbol in pairs(record) do
      count = count + 1
      Assert.isTrue(roleSet[role] == true, versionId .. " binding role is declared: " .. tostring(role))
      Assert.isTrue(
        type(symbol) == "string" and symbol ~= "",
        versionId .. " binding role " .. tostring(role) .. " names a canonical sequence symbol"
      )
      Assert.isTrue(
        sequenceNames[symbol] == true,
        versionId .. " binding role " .. tostring(role) .. " names catalog sequence " .. tostring(symbol)
      )
    end
    Assert.equal(count, #roles, versionId .. " binding covers exactly the declared radio audio roles")
  end
end

return T
