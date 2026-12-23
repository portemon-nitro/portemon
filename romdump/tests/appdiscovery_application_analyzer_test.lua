-- Structural application analysis: template/root discovery, conservative
-- Thumb reachability with exact-value joins and call-argument capture, and
-- generic recovery of a bounded signed-halfword PC-relative switch. Every
-- fixture is hand-assembled synthetic Thumb code; none of it encodes any
-- particular game's addresses or constants.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local NdsRom = require("romdump.src.source.NdsRom")
local RomSource = require("romdump.src.source.RomSource")
local NdsBuilder = require("tests.support.NdsBuilder")
local RomImage = require("romdump.src.appdiscovery.RomImage")
local ApplicationAnalyzer = require("romdump.src.appdiscovery.ApplicationAnalyzer")

local T = {}

local OVERLAY_ID = 0
local OVERLAY_RAM = 0x02100000
local MAIN_RAM = 0x02000000
local NO_OVERLAY_TAG = 0xFFFFFFFF

local function u16le(v)
  return string.char(v % 256, math.floor(v / 256) % 256)
end

local function u32le(v)
  return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256)
end

local function hw(...)
  local parts = {}
  for _, v in ipairs({ ... }) do
    parts[#parts + 1] = u16le(v)
  end
  return table.concat(parts)
end

local function padTo(bytes, alignment)
  local remainder = #bytes % alignment
  if remainder == 0 then
    return bytes
  end
  return bytes .. string.rep("\0", alignment - remainder)
end

local fixtureProducerInstance

local function fixtureProducer()
  if fixtureProducerInstance == nil then
    fixtureProducerInstance = require("portemon.runtime").newProducer()
  end
  return fixtureProducerInstance
end

local function inspectOf(source)
  return function(query)
    return source:inspect(query)
  end
end

local function matchingVersions(data, gameCode)
  local sha1 = (love.data.hash("sha1", data):gsub(".", function(c)
    return string.format("%02x", c:byte())
  end))
  local info = { sha1 = sha1, gameCode = gameCode, expectedSize = #data }
  return {
    forSha1 = function(h)
      return h == info.sha1 and info or nil
    end,
    forGameCode = function(c)
      return c == gameCode and info or nil
    end,
  }
end

-- Builds a single-overlay ROM (overlayId 0) from raw overlay bytes and
-- returns its RomImage plus the tagged overlay discovery target to analyze.
local function buildImage(overlayId, content)
  local spec = {
    gameCode = "IPKE",
    title = "TESTHG",
    overlays9 = { { content = content, ramAddress = OVERLAY_RAM, ramSize = #content, flags = 0 } },
  }
  local data = NdsBuilder.build(spec)
  local source = assert(RomSource.fromString(data, "analyzer-fixture.nds", fixtureProducer()))
  local rom = assert(NdsRom.open(source, matchingVersions(data, "IPKE")))
  return RomImage.new(rom, inspectOf(source)), { kind = "arm9-overlay", overlayId = overlayId }
end

local function buildMultiOverlayImage(overlays, overlayId)
  local data = NdsBuilder.build({
    gameCode = "IPKE",
    title = "TESTHG",
    overlays9 = overlays,
  })
  local source = assert(RomSource.fromString(data, "analyzer-fixture.nds", fixtureProducer()))
  local rom = assert(NdsRom.open(source, matchingVersions(data, "IPKE")))
  return RomImage.new(rom, inspectOf(source)), { kind = "arm9-overlay", overlayId = overlayId }
end

local function template(initAddr, mainAddr, exitAddr, overlayId)
  return u32le(initAddr) .. u32le(mainAddr) .. u32le(exitAddr) .. u32le(overlayId)
end

local function findByAddress(list, address)
  for _, item in ipairs(list) do
    if item.address == address then
      return item
    end
  end
  return nil
end

local function findCallBySite(calls, site)
  for _, call in ipairs(calls) do
    if call.site == site then
      return call
    end
  end
  return nil
end

---@param evidence ApplicationAnalyzer.Evidence
---@param entry integer
---@return ApplicationAnalyzer.FunctionEvidence|nil
local function findFunctionByEntry(evidence, entry)
  for _, fn in ipairs(evidence.functions) do
    if fn.entry == entry then
      return fn
    end
  end
  return nil
end

---@param disassembly ApplicationAnalyzer.Disassembly
---@param entry integer
---@return ApplicationAnalyzer.DisassemblyFunction|nil
local function findDisassemblyFunctionByEntry(disassembly, entry)
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")
  for _, fn in ipairs(disassembly.functions) do
    if fn.entry == entry then
      return fn
    end
  end
  return nil
end

--------------------------------------------------------------------------
-- Candidate/template discovery
--------------------------------------------------------------------------

function T.discovers_a_launcher_template_in_a_sibling_arm9_overlay()
  local sourceOverlayId = 0
  local targetOverlayId = 1
  local targetRam = 0x02200000
  local targetContent = padTo(hw(0x4770, 0x4770, 0x4770), 4)
  local sourceContent = template(targetRam + 0 + 1, targetRam + 2 + 1, targetRam + 4 + 1, targetOverlayId)
  local image, target = buildMultiOverlayImage({
    { content = sourceContent, ramAddress = 0x02100000, ramSize = #sourceContent, flags = 0 },
    { content = targetContent, ramAddress = targetRam, ramSize = #targetContent, flags = 0 },
  }, targetOverlayId)
  local evidence, _ = ApplicationAnalyzer.analyze(image, target)

  Assert.equal(#evidence.entrypointCandidates, 1)
  local candidate = evidence.entrypointCandidates[1]
  Assert.equal(candidate.sourceRegion, "arm9-overlay:" .. tostring(sourceOverlayId))
  Assert.equal(candidate.overlayIdRaw, targetOverlayId)
  Assert.isNil(candidate.overlayId, "the template word is raw evidence; overlay identity lives on the target")
  Assert.equal(candidate.initTarget, targetRam + 1)
  Assert.equal(candidate.mainTarget, targetRam + 3)
  Assert.equal(candidate.exitTarget, targetRam + 5)
  for _, fn in ipairs(evidence.functions) do
    Assert.isTrue(fn.entry >= targetRam and fn.entry < targetRam + #targetContent)
  end
end

function T.mixed_state_template_decodes_only_thumb_roots_and_reports_arm_root_gap()
  local content = padTo(hw(0x4770, 0x4770, 0x4770), 4)
  content = content .. template(OVERLAY_RAM + 0 + 1, OVERLAY_RAM + 2, OVERLAY_RAM + 4 + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, _ = ApplicationAnalyzer.analyze(image, target)

  Assert.equal(#evidence.entrypointCandidates, 1)
  local candidate = evidence.entrypointCandidates[1]
  Assert.equal(candidate.initState, "thumb")
  Assert.equal(candidate.mainState, "arm")
  Assert.equal(candidate.exitState, "thumb")
  Assert.isNil(candidate.state)
  Assert.equal(evidence.coverage.candidateCount, 1)
  Assert.equal(evidence.coverage.thumbRootCount, 2)
  Assert.equal(evidence.coverage.armRootCount, 1)
  local sawInit, sawExit, sawArm = false, false, false
  for _, fn in ipairs(evidence.functions) do
    sawInit = sawInit or fn.entry == OVERLAY_RAM
    sawExit = sawExit or fn.entry == OVERLAY_RAM + 4
    sawArm = sawArm or fn.entry == OVERLAY_RAM + 2
  end
  Assert.isTrue(sawInit)
  Assert.isTrue(sawExit)
  Assert.isFalse(sawArm)
  local armGap = assert(findByAddress(evidence.gaps, OVERLAY_RAM + 2))
  Assert.equal(armGap.kind, "arm_root_unsupported")
end

function T.reports_no_entrypoint_candidate_gap_when_none_is_structurally_valid()
  local content = string.rep("\0", 16)
  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, _ = ApplicationAnalyzer.analyze(image, target)

  Assert.equal(#evidence.entrypointCandidates, 0)
  Assert.equal(#evidence.functions, 0)
  local gap = nil
  for _, g in ipairs(evidence.gaps) do
    if g.kind == "no_entrypoint_candidate" then
      gap = g
    end
  end
  Assert.notNil(gap, "expected a no_entrypoint_candidate gap")
end

--------------------------------------------------------------------------
-- Conservative reachability: exact joins, direct calls, stack argument,
-- callee-saved survival, indirect flow, and a reserved encoding.
--------------------------------------------------------------------------

function T.recovers_direct_calls_stack_argument_and_conservative_joins()
  -- 0:  MOVS R4, #5          callee-saved constant, set before any call
  -- 2:  MOVS R0, #42         caller-saved constant
  -- 4:  CMP R0, #42
  -- 6:  BEQ pathA
  -- 8:  MOVS R2, #9          pathB: differs from pathA
  -- 10: MOVS R3, #7          pathB: same as pathA
  -- 12: B merge
  -- 14: pathA: MOVS R2, #7   differs from pathB
  -- 16: MOVS R3, #7          same as pathB
  -- 18: merge: STR R0, [SP, #0]   provable outgoing stack word
  -- 20: BL callee1 (4 bytes)
  -- 24: ADDS R0, R4, #0      copy the callee-saved value back into r0
  -- 26: BL callee2 (4 bytes)
  -- 30: BX R5                unknown target: computed-flow gap
  local flowFn = hw(
    0x2405,
    0x202A,
    0x282A,
    0xD002,
    0x2209,
    0x2307,
    0xE001,
    0x2207,
    0x2307,
    0x9000,
    0xF000,
    0xF804,
    0x1C20,
    0xF000,
    0xF802,
    0x4728
  )
  Assert.equal(#flowFn, 32)

  local callee1Offset = #flowFn
  local calleesBytes = hw(0x4770, 0x4770) -- callee1 then callee2, 2 bytes each
  local callee2Offset = callee1Offset + 2

  local content = flowFn .. calleesBytes
  local initOffset = #content
  content = content .. hw(0x4770) -- trivial Init stub
  content = padTo(content, 4)
  local exitOffset = #content
  content = content .. hw(0xF800) -- reserved encoding as the Exit root
  content = padTo(content, 4)
  content = content
    .. template(OVERLAY_RAM + initOffset + 1, OVERLAY_RAM + 0 + 1, OVERLAY_RAM + exitOffset + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, _ = ApplicationAnalyzer.analyze(image, target)

  local mainFn = nil
  for _, fn in ipairs(evidence.functions) do
    if fn.entry == OVERLAY_RAM + 0 then
      mainFn = fn
    end
  end
  assert(mainFn, "expected a decoded function rooted at the Main entrypoint")

  local call1 = assert(findCallBySite(evidence.calls, OVERLAY_RAM + 20), "missing call at the first BL site")
  Assert.equal(call1.target, OVERLAY_RAM + callee1Offset)
  Assert.equal(call1.knownArgs.registers.r0, 42)
  Assert.equal(call1.knownArgs.registers.r3, 7)
  Assert.isNil(call1.knownArgs.registers.r2, "differing join must not carry an exact value")
  assert(call1.knownArgs.stack, "the SP-relative store must be recorded as a provable stack word")

  local call2 = assert(findCallBySite(evidence.calls, OVERLAY_RAM + 26), "missing call at the second BL site")
  Assert.equal(call2.target, OVERLAY_RAM + callee2Offset)
  Assert.equal(call2.knownArgs.registers.r0, 5, "r4 must survive the first call and be observable via r0")
  Assert.isNil(call2.knownArgs.registers.r2, "r2 remains clobbered after the first call")
  Assert.isNil(call2.knownArgs.registers.r3, "r3 remains clobbered after the first call")

  local indirectGap = findByAddress(evidence.gaps, OVERLAY_RAM + 30)
  Assert.notNil(indirectGap, "expected a computed-flow gap at the indirect bx")

  local reservedGap = findByAddress(evidence.gaps, OVERLAY_RAM + exitOffset)
  Assert.notNil(reservedGap, "expected a gap at the reserved-encoding root")
end

function T.immediate_blx_records_arm_target_without_decoding_it_as_thumb()
  local content = hw(0xF000, 0xE806, 0x2001, 0x4770) .. string.rep("\0", 8) .. hw(0x4770)
  content = padTo(content, 4)
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")
  local call = assert(findCallBySite(evidence.calls, OVERLAY_RAM), "missing immediate BLX call")
  Assert.equal(call.target, OVERLAY_RAM + 16)
  Assert.equal(call.targetState, "arm")
  local gap = assert(findByAddress(evidence.gaps, OVERLAY_RAM), "missing unsupported ARM call gap")
  Assert.equal(gap.kind, "arm_call_target_unsupported")
  Assert.equal(gap.target, OVERLAY_RAM + 16)
  Assert.equal(gap.region, "target")
  local caller = nil
  for _, fn in ipairs(evidence.functions) do
    Assert.isFalse(fn.entry == OVERLAY_RAM + 16, "ARM target must not become a Thumb function root")
    if fn.entry == OVERLAY_RAM then
      caller = fn
    end
  end
  caller = assert(caller, "missing BLX caller function")
  local callerDisassembly = assert(findDisassemblyFunctionByEntry(disassembly, caller.entry))
  local sawFallthrough = false
  for _, instruction in ipairs(callerDisassembly.instructions) do
    if instruction.address == OVERLAY_RAM + 4 then
      sawFallthrough = true
    end
  end
  Assert.isTrue(sawFallthrough, "Thumb fallthrough after BLX must remain reachable")
end

function T.sub_sp_rebases_exact_stack_argument_offsets()
  local content = hw(
    0x202A, -- MOVS R0, #42
    0x9000, -- STR R0, [SP, #0]
    0xB081, -- SUB SP, #4
    0xF000,
    0xF801, -- BL local callee
    0x4770,
    0x4770
  )
  content = padTo(content, 4)
  local callSite = OVERLAY_RAM + 6
  local callee = OVERLAY_RAM + 12
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence = ApplicationAnalyzer.analyze(image, target)
  local call = assert(findCallBySite(evidence.calls, callSite), "missing call after SUB SP")
  Assert.equal(call.target, callee)
  local stack = assert(call.knownArgs.stack)
  Assert.equal(stack[4], 42)
  Assert.isNil(stack[0])
end

function T.push_pop_preserves_provable_values_without_leaking_unknown_words()
  local content = hw(
    0x2007, -- MOVS R0, #7
    0xB505, -- PUSH {R0, R2, LR}; R2 and LR are unknown
    0xF000,
    0xF805, -- BL local callee 1
    0xBC05, -- POP {R0, R2}
    0xB001, -- ADD SP, #4
    0xF000,
    0xF802, -- BL local callee 2
    0x4770,
    0x4770,
    0x4770
  )
  content = padTo(content, 4)
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence = ApplicationAnalyzer.analyze(image, target)
  local call1 = assert(findCallBySite(evidence.calls, OVERLAY_RAM + 4), "missing call while pushed values are live")
  local call1Stack = assert(call1.knownArgs.stack)
  Assert.equal(call1Stack[0], 7)
  Assert.isNil(call1Stack[4])
  Assert.isNil(call1Stack[8])

  local call2 = assert(findCallBySite(evidence.calls, OVERLAY_RAM + 12), "missing call after POP")
  Assert.equal(call2.knownArgs.registers.r0, 7)
  Assert.isNil(call2.knownArgs.registers.r2)
  local stack = assert(call2.knownArgs.stack)
  Assert.isNil(next(stack), "popped words below the restored SP must not be outgoing arguments")
end

function T.ldmia_with_r7_reaches_the_sequential_fallthrough()
  local content = hw(0xC880, 0x4770) -- LDMIA R0!, {R7}; BX LR
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  assert(findFunctionByEntry(evidence, OVERLAY_RAM), "expected LDMIA root function")
  local disassemblyFn = assert(findDisassemblyFunctionByEntry(disassembly, OVERLAY_RAM))
  Assert.equal(#disassemblyFn.instructions, 2)
  Assert.equal(disassemblyFn.instructions[2].address, OVERLAY_RAM + 2)
  Assert.isNil(findByAddress(evidence.gaps, OVERLAY_RAM))
end

function T.late_state_widening_does_not_duplicate_function_membership()
  local content = hw(
    0x2001, -- MOVS R0, #1
    0xD000, -- BEQ target
    0xE001, -- B merge (short path)
    0x2002, -- target: MOVS R0, #2
    0xE7FF, -- B merge (long path)
    0x2103, -- merge: MOVS R1, #3
    0x4770 -- BX LR
  )
  content = padTo(content, 4)
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  local fn = assert(findFunctionByEntry(evidence, OVERLAY_RAM), "expected widened merge function")
  local disassemblyFn = assert(findDisassemblyFunctionByEntry(disassembly, OVERLAY_RAM))
  Assert.keySet(fn, "blocks,entry,instructionCount", "compact function evidence must be structural")
  Assert.equal(fn.instructionCount, #disassemblyFn.instructions)
  Assert.isNil(rawget(fn, "instructions"))
  local instructionAddresses = {}
  for _, instr in ipairs(disassemblyFn.instructions) do
    Assert.isNil(instructionAddresses[instr.address], "function instruction membership must be unique")
    instructionAddresses[instr.address] = true
  end
  local blockStarts = {}
  for _, block in ipairs(fn.blocks) do
    Assert.isNil(rawget(block, "instructions"))
    Assert.keySet(block, "endExclusive,instructionCount,start", "compact block evidence must be structural")
    Assert.isNil(blockStarts[block.start], "basic-block membership must be unique")
    blockStarts[block.start] = true
  end
  Assert.equal(disassemblyFn.instructions[#disassemblyFn.instructions].address, OVERLAY_RAM + 12)
  Assert.equal(evidence.coverage.instructionCount, fn.instructionCount)
  Assert.equal(evidence.coverage.blockCount, #fn.blocks)
end

function T.compact_function_and_block_evidence_has_one_matching_disassembly_owner()
  local content = hw(
    0x2001, -- MOVS R0, #1
    0xD000, -- BEQ target
    0xE001, -- B merge (short path)
    0x2002, -- target: MOVS R0, #2
    0xE7FF, -- B merge (long path)
    0x2103, -- merge: MOVS R1, #3
    0x4770 -- BX LR
  )
  content = padTo(content, 4)
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")

  Assert.equal(#evidence.functions, #disassembly.functions)
  for i, fn in ipairs(evidence.functions) do
    local disassemblyFn = assert(disassembly.functions[i])
    Assert.equal(fn.entry, disassemblyFn.entry)
    Assert.equal(fn.instructionCount, #disassemblyFn.instructions)
    Assert.isNil(rawget(fn, "instructions"))
    Assert.keySet(fn, "blocks,entry,instructionCount", "compact function evidence must be structural")
    local blockInstructionCount = 0
    for _, block in ipairs(fn.blocks) do
      Assert.isNil(rawget(block, "instructions"))
      Assert.keySet(block, "endExclusive,instructionCount,start", "compact block evidence must be structural")
      blockInstructionCount = blockInstructionCount + block.instructionCount
    end
    Assert.equal(blockInstructionCount, fn.instructionCount)
  end
  local totalInstructionCount = 0
  for _, disassemblyFn in ipairs(disassembly.functions) do
    totalInstructionCount = totalInstructionCount + #disassemblyFn.instructions
  end
  Assert.equal(evidence.coverage.instructionCount, totalInstructionCount)
end

-- A direct (non-computed) branch whose statically known target lies outside
-- every recognized executable image must still retain that absolute target
-- and an "unknown" region on its gap record, rather than only noting where
-- the branch itself sits.
function T.direct_branch_outside_known_images_retains_absolute_target()
  local content = hw(0xE3FF) -- B with offset11 = 0x3FF: target = addr+4+2046
  content = padTo(content, 4)
  local initOffset = #content
  content = content .. hw(0x4770) -- trivial Init stub
  content = padTo(content, 4)
  local exitOffset = #content
  content = content .. hw(0x4770) -- trivial Exit stub
  content = padTo(content, 4)
  content = content
    .. template(OVERLAY_RAM + initOffset + 1, OVERLAY_RAM + 0 + 1, OVERLAY_RAM + exitOffset + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, _ = ApplicationAnalyzer.analyze(image, target)

  local gap = findByAddress(evidence.gaps, OVERLAY_RAM + 0)
  Assert.notNil(gap, "expected a gap at the out-of-region branch")
  ---@cast gap table
  Assert.equal(gap.kind, "branch_target_unknown_region")
  Assert.equal(gap.target, OVERLAY_RAM + 4 + 2046)
  Assert.equal(gap.region, "unknown")
end

--------------------------------------------------------------------------
-- Generic bounded signed-halfword switch recovery (structural, no hard-coded
-- case count or address).
--------------------------------------------------------------------------

local CASE_COUNT = 38

-- Builds the Bag-style dispatcher structural idiom at overlay offset
-- `dispatcherOffset` (must be a multiple of 4): bounds check, doubled
-- selector, PC-relative table load, and PC += table[selector]. Table entries
-- are optionally overridden (for the corrupted fixture). `idiom` selects the
-- concrete instruction shape the compiler uses to prepare/load the table
-- entry:
--   "ldsh"   a distinct table-base register from `ADR`, register-offset
--            `LDRSH rd, [rb, ro]` sign-extending the load in one instruction
--            (the idiom this repository originally recognized).
--   "pcfold" the doubled selector folded directly into the PC-relative table
--            base via a two-operand hi-register `ADD rd, rd, PC` (no `ADR`),
--            then an immediate-offset `LDRH rd, [rd, #imm]` reusing that same
--            register as both base and destination, sign-extended via
--            `LSL #16` / `ASR #16` (the real Bag_Main compiler output).
local function buildSwitchOverlay(corruptEntryIndex, idiom)
  idiom = idiom or "ldsh"
  local dispatcherOffset = 32
  assert(dispatcherOffset % 4 == 0)

  local preamble, addPcOffset
  if idiom == "ldsh" then
    preamble = hw(
      0x2825, -- CMP R0, #37
      0xD875, -- BHI default (offset8 = 117)
      0x0040, -- LSL R0, R0, #1
      0xA101, -- ADR R1, table (word8 = 1)
      0x5E08, -- LDRSH R0, [R1, R0]
      0x4487 -- ADD PC, PC, R0
    )
    Assert.equal(#preamble, 12)
    addPcOffset = dispatcherOffset + 10
  elseif idiom == "pcfold" then
    preamble = hw(
      0x2825, -- CMP R0, #37
      0xD877, -- BHI default (offset8 = 119)
      0x1800, -- ADD R0, R0, R0 (double selector via self-add)
      0x4478, -- ADD R0, R0, PC (fold doubled selector into PC-relative base)
      0x88C0, -- LDRH R0, [R0, #6] (immediate-offset load, R0 as base and dest)
      0x0400, -- LSL R0, R0, #16
      0x1400, -- ASR R0, R0, #16
      0x4487 -- ADD PC, PC, R0
    )
    Assert.equal(#preamble, 16)
    addPcOffset = dispatcherOffset + 14
  else
    error("unknown idiom " .. tostring(idiom))
  end

  local tableOffset = dispatcherOffset + #preamble
  local casesOffset = tableOffset + CASE_COUNT * 2
  local tableEntries = {}
  for i = 0, CASE_COUNT - 1 do
    local caseAddress = OVERLAY_RAM + casesOffset + i * 4
    local addPcAddress = OVERLAY_RAM + addPcOffset
    tableEntries[#tableEntries + 1] = caseAddress - (addPcAddress + 4)
  end
  if corruptEntryIndex ~= nil then
    tableEntries[corruptEntryIndex + 1] = 0x7FFE -- points far outside the overlay
  end
  local table_ = hw(unpack(tableEntries))

  local cases = {}
  for i = 0, CASE_COUNT - 1 do
    cases[#cases + 1] = hw(0x2200 + i, 0x4770) -- MOVS R2, #i ; BX LR
  end
  local casesBytes = table.concat(cases)

  local defaultOffset = casesOffset + CASE_COUNT * 4
  local defaultBytes = hw(0x4770) -- BX LR

  local content = string.rep("\0", dispatcherOffset) .. preamble .. table_ .. casesBytes .. defaultBytes
  content = padTo(content, 4)
  local exitOffset = #content
  content = content .. hw(0x4770) -- trivial Exit stub
  content = padTo(content, 4)
  content = content
    .. template(
      OVERLAY_RAM + exitOffset + 1,
      OVERLAY_RAM + dispatcherOffset + 1,
      OVERLAY_RAM + exitOffset + 1,
      OVERLAY_ID
    )

  return content, dispatcherOffset, defaultOffset
end

function T.recognizes_generic_bounded_switch_with_ordered_cases()
  local content = buildSwitchOverlay(nil)
  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")

  Assert.equal(#evidence.switches, 1)
  local switch = evidence.switches[1]
  Assert.equal(#switch.cases, CASE_COUNT)
  for i, case in ipairs(switch.cases) do
    Assert.equal(case.value, i - 1)
  end

  -- The table bytes are claimed as data: no instruction may be decoded at
  -- any table address.
  local dispatcherOffset = 32
  local tableStart = OVERLAY_RAM + dispatcherOffset + 12
  local tableEnd = tableStart + CASE_COUNT * 2
  for _, fn in ipairs(disassembly.functions) do
    for _, instr in ipairs(fn.instructions) do
      Assert.isTrue(
        instr.address < tableStart or instr.address >= tableEnd,
        "table bytes must never be decoded as instructions"
      )
    end
  end
end

function T.recognizes_generic_bounded_switch_with_pc_folded_immediate_ldrh_sign_extend()
  local content = buildSwitchOverlay(nil, "pcfold")
  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")

  Assert.equal(#evidence.switches, 1)
  local switch = evidence.switches[1]
  Assert.equal(#switch.cases, CASE_COUNT)
  for i, case in ipairs(switch.cases) do
    Assert.equal(case.value, i - 1)
  end

  -- The table bytes are claimed as data: no instruction may be decoded at
  -- any table address.
  local dispatcherOffset = 32
  local tableStart = OVERLAY_RAM + dispatcherOffset + 16
  local tableEnd = tableStart + CASE_COUNT * 2
  for _, fn in ipairs(disassembly.functions) do
    for _, instr in ipairs(fn.instructions) do
      Assert.isTrue(
        instr.address < tableStart or instr.address >= tableEnd,
        "table bytes must never be decoded as instructions"
      )
    end
  end
end

function T.rejects_switch_with_corrupted_table_target()
  local content = buildSwitchOverlay(0)
  local image, target = buildImage(OVERLAY_ID, content)
  local evidence = ApplicationAnalyzer.analyze(image, target)

  Assert.equal(#evidence.switches, 0)
  local dispatcherOffset = 32
  local addPcAddress = OVERLAY_RAM + dispatcherOffset + 10
  local gap = findByAddress(evidence.gaps, addPcAddress)
  Assert.notNil(gap, "an invalidated switch must retain computed-flow evidence instead")
end

-- Builds a small dispatcher with the inverted bounds-check prologue the
-- compiler emits for some switches: `CMP sel, #N; BLS body; B default`
-- immediately before the same doubled-selector PC-relative table load the
-- pcfold idiom uses. Case count and addresses stay generic; only the
-- prologue shape is under test.
local function buildInvertedPrologueSwitch(caseCount)
  local dispatcherOffset = 32
  assert(dispatcherOffset % 4 == 0)

  local defaultOffset = dispatcherOffset + 18 + caseCount * 2 + caseCount * 4
  local bodyOffset = dispatcherOffset + 6
  local blsOffset = (bodyOffset - (dispatcherOffset + 2) - 4) / 2
  local defaultBranchOffset = (defaultOffset - (dispatcherOffset + 4) - 4) / 2
  local preamble = hw(
    0x2800 + (caseCount - 1), -- CMP R0, #(caseCount - 1)
    0xD900 + blsOffset, -- BLS dispatch body
    0xE000 + defaultBranchOffset, -- B default
    0x1800, -- ADD R0, R0, R0 (double selector via self-add)
    0x4478, -- ADD R0, R0, PC (fold doubled selector into PC-relative base)
    0x88C0, -- LDRH R0, [R0, #6] (immediate-offset load, R0 as base and dest)
    0x0400, -- LSL R0, R0, #16
    0x1400, -- ASR R0, R0, #16
    0x4487 -- ADD PC, PC, R0
  )
  Assert.equal(#preamble, 18)
  local addPcOffset = dispatcherOffset + 16

  local tableOffset = dispatcherOffset + 18
  local casesOffset = tableOffset + caseCount * 2
  local tableEntries = {}
  for i = 0, caseCount - 1 do
    local caseAddress = OVERLAY_RAM + casesOffset + i * 4
    local addPcAddress = OVERLAY_RAM + addPcOffset
    tableEntries[#tableEntries + 1] = caseAddress - (addPcAddress + 4)
  end
  local table_ = hw(unpack(tableEntries))

  local cases = {}
  for i = 0, caseCount - 1 do
    cases[#cases + 1] = hw(0x2200 + i, 0x4770) -- MOVS R2, #i ; BX LR
  end
  local defaultBytes = hw(0x4770) -- BX LR

  local content = string.rep("\0", dispatcherOffset) .. preamble .. table_ .. table.concat(cases) .. defaultBytes
  content = padTo(content, 4)
  local exitOffset = #content
  content = content .. hw(0x4770) -- trivial Exit stub
  content = padTo(content, 4)
  content = content
    .. template(
      OVERLAY_RAM + exitOffset + 1,
      OVERLAY_RAM + dispatcherOffset + 1,
      OVERLAY_RAM + exitOffset + 1,
      OVERLAY_ID
    )
  return content, dispatcherOffset
end

function T.recognizes_bounded_switch_with_an_inverted_ls_prologue_over_an_explicit_default()
  local caseCount = 4
  local content = buildInvertedPrologueSwitch(caseCount)
  local image, target = buildImage(OVERLAY_ID, content)
  local evidence, disassembly = ApplicationAnalyzer.analyze(image, target)
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")

  Assert.equal(#evidence.switches, 1)
  local switch = evidence.switches[1]
  Assert.equal(switch.caseCount, caseCount)
  Assert.equal(#switch.cases, caseCount)
  for i, case in ipairs(switch.cases) do
    Assert.equal(case.value, i - 1)
  end

  -- The table bytes are claimed as data: no instruction may be decoded at
  -- any table address.
  local dispatcherOffset = 32
  local tableStart = OVERLAY_RAM + dispatcherOffset + 18
  local tableEnd = tableStart + caseCount * 2
  for _, fn in ipairs(disassembly.functions) do
    for _, instr in ipairs(fn.instructions) do
      Assert.isTrue(
        instr.address < tableStart or instr.address >= tableEnd,
        "table bytes must never be decoded as instructions"
      )
    end
  end
end

--------------------------------------------------------------------------
-- Exact main-ARM9 template selection: one explicit RAM address roots one
-- application; sibling no-overlay templates never aggregate. All main
-- fixtures use generic synthetic addresses; nothing here encodes any
-- particular game's calibration.
--------------------------------------------------------------------------

local function buildMainImage(mainBytes)
  local data = NdsBuilder.build({
    gameCode = "IPKE",
    title = "TESTHG",
    arm9 = mainBytes,
    arm9Ram = MAIN_RAM,
    overlays9 = { { content = "\0\0\0\0", ramAddress = OVERLAY_RAM, ramSize = 4, flags = 0 } },
  })
  local source = assert(RomSource.fromString(data, "analyzer-main.nds", fixtureProducer()))
  local rom = assert(NdsRom.open(source, matchingVersions(data, "IPKE")))
  return RomImage.new(rom, inspectOf(source))
end

-- Triple A callbacks at offsets 0/2/4 with template A at offset 8; triple B
-- callbacks at offsets 24/26/28 with template B at offset 32. Returns the
-- main bytes plus the selected (second) template address.
local function buildTwoTemplateMain()
  local bytes = padTo(hw(0x4770, 0x4770, 0x4770), 4)
  bytes = bytes .. template(MAIN_RAM + 0 + 1, MAIN_RAM + 2 + 1, MAIN_RAM + 4 + 1, NO_OVERLAY_TAG)
  bytes = bytes .. padTo(hw(0x4770, 0x4770, 0x4770), 4)
  local selectedOffset = #bytes
  bytes = bytes .. template(MAIN_RAM + 24 + 1, MAIN_RAM + 26 + 1, MAIN_RAM + 28 + 1, NO_OVERLAY_TAG)
  return bytes, MAIN_RAM + selectedOffset
end

function T.selecting_one_main_template_ignores_a_sibling_no_overlay_template()
  local mainBytes, selectedAddress = buildTwoTemplateMain()
  local image = buildMainImage(mainBytes)
  local evidence, disassembly, targetImage =
    ApplicationAnalyzer.analyze(image, { kind = "arm9-main", templateAddress = selectedAddress })
  disassembly = assert(disassembly, "analyzer must return transient disassembly as its second value")
  targetImage = assert(targetImage, "analyzer must return the selected target image as its third value")

  Assert.equal(evidence.schema, "g4-app-analysis-2")
  Assert.deepEqual(evidence.target, {
    kind = "arm9-main",
    templateAddress = selectedAddress,
    ramAddress = MAIN_RAM,
    size = #mainBytes,
  })
  Assert.equal(targetImage.kind, "arm9-main")
  Assert.equal(targetImage.ramAddress, MAIN_RAM)

  Assert.equal(#evidence.entrypointCandidates, 1)
  local candidate = evidence.entrypointCandidates[1]
  Assert.equal(candidate.sourceRegion, "arm9-main")
  Assert.equal(candidate.sourceOffset, selectedAddress - MAIN_RAM)
  Assert.equal(candidate.ramAddress, selectedAddress)
  Assert.equal(candidate.initTarget, MAIN_RAM + 24 + 1)
  Assert.equal(candidate.mainTarget, MAIN_RAM + 26 + 1)
  Assert.equal(candidate.exitTarget, MAIN_RAM + 28 + 1)
  Assert.equal(candidate.overlayIdRaw, NO_OVERLAY_TAG)
  Assert.isNil(candidate.overlayId, "the no-overlay sentinel is raw template evidence, not a semantic target identity")
  Assert.equal(candidate.initState, "thumb")
  Assert.equal(candidate.mainState, "thumb")
  Assert.equal(candidate.exitState, "thumb")

  local selectedRoots = 0
  for _, fn in ipairs(evidence.functions) do
    if fn.entry == MAIN_RAM + 24 or fn.entry == MAIN_RAM + 26 or fn.entry == MAIN_RAM + 28 then
      selectedRoots = selectedRoots + 1
    end
    Assert.isFalse(
      fn.entry >= MAIN_RAM and fn.entry < MAIN_RAM + 8,
      "the unselected template's callbacks must not become roots"
    )
  end
  Assert.equal(selectedRoots, 3)
end

-- A main image with one Thumb stub triple at offset 64 plus one template at
-- `templateOffset` whose words are supplied by the caller.
local function buildMainWithTemplateAt(templateOffset, initWord, mainWord, exitWord, tagWord)
  local bytes = string.rep("\0", templateOffset)
    .. u32le(initWord)
    .. u32le(mainWord)
    .. u32le(exitWord)
    .. u32le(tagWord)
  while #bytes < 64 do
    bytes = bytes .. "\0"
  end
  return bytes .. hw(0x4770, 0x4770, 0x4770)
end

local function analyzeMainTarget(mainBytes, templateAddress)
  local image = buildMainImage(mainBytes)
  return pcall(ApplicationAnalyzer.analyze, image, { kind = "arm9-main", templateAddress = templateAddress })
end

local function assertTemplateInvalid(mainBytes, templateAddress, reason)
  local ok, err = analyzeMainTarget(mainBytes, templateAddress)
  Assert.isFalse(ok, "an invalid selected template must raise, not produce evidence")
  Assert.isTrue(Errors.is(err), "expected a structured template error")
  Assert.equal(err.code, "APPDISCOVERY_TEMPLATE_INVALID")
  Assert.equal(err.context.reason, reason)
  Assert.equal(err.context.templateAddress, templateAddress)
  return err
end

function T.invalid_selected_main_templates_raise_structured_template_errors()
  local stubBase = MAIN_RAM + 64
  local validInit, validMain, validExit = stubBase + 1, stubBase + 3, stubBase + 5

  local tagBytes = buildMainWithTemplateAt(16, validInit, validMain, validExit, OVERLAY_ID)
  local tagErr = assertTemplateInvalid(tagBytes, MAIN_RAM + 16, "tag_mismatch")
  Assert.equal(tagErr.context.actualTag, OVERLAY_ID)

  local nullBytes = buildMainWithTemplateAt(16, 0, validMain, validExit, NO_OVERLAY_TAG)
  assertTemplateInvalid(nullBytes, MAIN_RAM + 16, "null_callback")

  local outside = MAIN_RAM + 4096 + 1
  local rangeBytes = buildMainWithTemplateAt(16, outside, validMain, validExit, NO_OVERLAY_TAG)
  local rangeErr = assertTemplateInvalid(rangeBytes, MAIN_RAM + 16, "callback_out_of_range")
  Assert.equal(rangeErr.context.role, "init")
  Assert.equal(rangeErr.context.target, outside)

  -- Offset 60 into the 70-byte fixture is 4-byte aligned yet its 16-byte
  -- template overruns image end, so this isolates the full-span bound.
  local shortBytes = buildMainWithTemplateAt(16, validInit, validMain, validExit, NO_OVERLAY_TAG)
  Assert.equal(#shortBytes, 70)
  assertTemplateInvalid(shortBytes, MAIN_RAM + 60, "out_of_range")
end

function T.overlay_targets_keep_the_established_cross_image_template_search()
  local sourceOverlayId = 0
  local targetOverlayId = 1
  local targetRam = 0x02200000
  local targetContent = padTo(hw(0x4770, 0x4770, 0x4770), 4)
  local sourceContent = template(targetRam + 0 + 1, targetRam + 2 + 1, targetRam + 4 + 1, targetOverlayId)
  local image, _ = buildMultiOverlayImage({
    { content = sourceContent, ramAddress = 0x02100000, ramSize = #sourceContent, flags = 0 },
    { content = targetContent, ramAddress = targetRam, ramSize = #targetContent, flags = 0 },
  }, targetOverlayId)
  local evidence, _ = ApplicationAnalyzer.analyze(image, { kind = "arm9-overlay", overlayId = targetOverlayId })

  Assert.equal(evidence.schema, "g4-app-analysis-2")
  Assert.deepEqual(evidence.target, {
    kind = "arm9-overlay",
    overlayId = targetOverlayId,
    ramAddress = targetRam,
    size = #targetContent,
  })
  Assert.equal(#evidence.entrypointCandidates, 1)
  local candidate = evidence.entrypointCandidates[1]
  Assert.equal(candidate.sourceRegion, "arm9-overlay:" .. tostring(sourceOverlayId))
  Assert.equal(candidate.initTarget, targetRam + 1)
  Assert.equal(candidate.mainTarget, targetRam + 3)
  Assert.equal(candidate.exitTarget, targetRam + 5)
  for _, fn in ipairs(evidence.functions) do
    Assert.isTrue(fn.entry >= targetRam and fn.entry < targetRam + #targetContent)
  end

  local emptyImage, _ = buildImage(OVERLAY_ID, string.rep("\0", 16))
  local emptyEvidence, _ = ApplicationAnalyzer.analyze(emptyImage, { kind = "arm9-overlay", overlayId = OVERLAY_ID })
  Assert.equal(#emptyEvidence.entrypointCandidates, 0)
  local gap = nil
  for _, g in ipairs(emptyEvidence.gaps) do
    if g.kind == "no_entrypoint_candidate" then
      gap = g
    end
  end
  Assert.notNil(gap, "overlay targets keep the no_entrypoint_candidate gap")
end

--------------------------------------------------------------------------
-- Determinism
--------------------------------------------------------------------------

function T.analysis_is_deterministic_for_identical_input()
  local content = buildSwitchOverlay(nil)
  local image1, target1 = buildImage(OVERLAY_ID, content)
  local evidence1, disassembly1 = ApplicationAnalyzer.analyze(image1, target1)
  local image2, target2 = buildImage(OVERLAY_ID, content)
  local evidence2, disassembly2 = ApplicationAnalyzer.analyze(image2, target2)
  Assert.deepEqual(evidence1, evidence2)
  Assert.deepEqual(disassembly1, disassembly2)
end

--------------------------------------------------------------------------
-- Exact transfer-state parity: a straight-line arithmetic/shift chain with
-- a stack round-trip must keep every proven value at the call boundary.
--------------------------------------------------------------------------

function T.exact_shift_add_sub_chain_reaches_call_with_folded_stack_word()
  -- 0:  MOVS R0, #3        seed a known constant
  -- 2:  LSL R0, R0, #1     3 * 2 = 6
  -- 4:  ADDS R0, #4         6 + 4 = 10
  -- 6:  SUBS R0, #2         10 - 2 = 8
  -- 8:  ASR R0, R0, #1      8 / 2 = 4
  -- 10: ADD R1, R0, #0      register-plus-immediate copy, r1 = 4
  -- 12: CMP R1, #4          flag-only, must not clobber r1
  -- 14: STR R1, [SP, #0]    fold the proven word onto the stack
  -- 16: LDR R2, [SP, #0]    reload it into r2
  -- 18: BL callee
  local content =
    hw(0x2003, 0x0040, 0x3004, 0x3802, 0x1040, 0x1C01, 0x2904, 0x9100, 0x9A00, 0xF000, 0xF801, 0x4770, 0x4770)
  content = padTo(content, 4)
  local callSite = OVERLAY_RAM + 18
  local callee = OVERLAY_RAM + 24
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence = ApplicationAnalyzer.analyze(image, target)
  local call = assert(findCallBySite(evidence.calls, callSite), "missing call after the arithmetic chain")
  Assert.equal(call.target, callee)
  Assert.equal(call.knownArgs.registers.r0, 4)
  Assert.equal(call.knownArgs.registers.r1, 4)
  Assert.equal(call.knownArgs.registers.r2, 4)
  local stack = assert(call.knownArgs.stack)
  Assert.equal(stack[0], 4)
  Assert.equal(#evidence.switches, 0)
end

function T.unsupported_writes_kill_destinations_without_inventing_constants()
  -- 0:  MOVS R0, #9        known register seed
  -- 2:  MOVS R2, #5        known register seed
  -- 4:  STR R0, [SP, #0]   proven outgoing stack word
  -- 6:  EOR R0, R1         unmodeled ALU op: must kill r0, keep the stack
  -- 8:  LDR R2, [R1, #0]   non-stack load: must kill r2, invent nothing
  -- 10: BL callee
  local content = hw(0x2009, 0x2205, 0x9000, 0x4048, 0x680A, 0xF000, 0xF801, 0x4770, 0x4770)
  content = padTo(content, 4)
  local callSite = OVERLAY_RAM + 10
  local callee = OVERLAY_RAM + 16
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence = ApplicationAnalyzer.analyze(image, target)
  local call = assert(findCallBySite(evidence.calls, callSite), "missing call after unsupported writes")
  Assert.equal(call.target, callee)
  Assert.isNil(call.knownArgs.registers.r0, "an unmodeled ALU write must not keep the old constant")
  Assert.isNil(call.knownArgs.registers.r2, "a non-stack load must not invent a constant")
  local stack = assert(call.knownArgs.stack)
  Assert.equal(stack[0], 9)
  Assert.equal(#evidence.switches, 0, "killed values must not create spurious switch evidence")
end

function T.register_register_add_and_sub_fold_second_source_into_destination()
  -- 0:  MOVS R0, #10       first source seed
  -- 2:  MOVS R1, #3        second source seed
  -- 4:  ADD R2, R0, R1     register-plus-register form, r2 = 13
  -- 6:  SUB R3, R0, R1     register-plus-register form, r3 = 7
  -- 8:  BL callee
  local content = hw(0x200A, 0x2103, 0x1842, 0x1A43, 0xF000, 0xF801, 0x4770, 0x4770)
  content = padTo(content, 4)
  local callSite = OVERLAY_RAM + 8
  local callee = OVERLAY_RAM + 14
  content = content .. template(OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_RAM + 1, OVERLAY_ID)

  local image, target = buildImage(OVERLAY_ID, content)
  local evidence = ApplicationAnalyzer.analyze(image, target)
  local call = assert(findCallBySite(evidence.calls, callSite), "missing call after register-operand arithmetic")
  Assert.equal(call.target, callee)
  Assert.equal(call.knownArgs.registers.r2, 13)
  Assert.equal(call.knownArgs.registers.r3, 7)
  Assert.equal(#evidence.switches, 0)
end

return { tests = T }
