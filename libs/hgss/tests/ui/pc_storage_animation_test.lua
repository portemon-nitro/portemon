-- Presentation-only PC Storage animations: source cursor slide, linear mon
-- moves, release shrink and the 23-step box scroll.

local Assert = require("tests.support.Assert")
local PcStorageAnimation = require("libs.hgss.src.ui.PcStorageAnimation")

local T = { tests = {} }

local function mon(personality)
  return {
    personality = personality,
    species = "SPECIES_" .. tostring(personality),
    iconKey = "icon-" .. tostring(personality),
  }
end

local function view(options)
  options = options or {}
  return {
    mode = 2,
    activeBox = options.activeBox or 0,
    boxCount = 18,
    tray = options.tray or "closed",
    transferSide = options.transferSide,
    transferGeneration = options.transferGeneration,
    transfer = options.transfer,
    wallpaperId = options.wallpaperId or 0,
    boxSlots = options.boxSlots or {},
    party = options.party or {},
    carry = options.carry,
    release = options.release,
    boxScrollDirection = options.boxScrollDirection,
    menu = options.menu,
    focus = options.focus,
    boxTray = options.boxTray,
    editor = options.editor,
    infoPanel = options.infoPanel,
    cursor = options.cursor or { x = 24, y = 36 },
  }
end

function T.tests.cursor_slide_steps_quarters_then_snaps_to_the_anchor()
  local animator = PcStorageAnimation.new()
  animator:step(view({ cursor = { x = 24, y = 36 } }))
  local target = view({ cursor = { x = 48, y = 36 } })
  local seen = {}
  for _ = 1, 5 do
    seen[#seen + 1] = animator:step(target).cursor.x
  end
  Assert.deepEqual(seen, { 30, 36, 42, 48, 48 }, "the source slides four steps and snaps on the fifth")
  Assert.deepEqual(animator:step(target).cursor, { x = 48, y = 36 }, "a settled cursor stays on its anchor")
end

function T.tests.a_mon_move_runs_eight_linear_steps()
  local animator = PcStorageAnimation.new()
  local occupied = mon(7)
  animator:step(view({ boxSlots = { occupied } }))
  local moved = view({ boxSlots = { false, occupied } })
  local xs = {}
  for _ = 1, 8 do
    local frame = animator:step(moved)
    xs[#xs + 1] = frame.icons and frame.icons.box[1] and frame.icons.box[1].x or nil
  end
  Assert.deepEqual(xs, { 27, 30, 33, 36, 39, 42, 45, 48 }, "moves use one eighth of the delta per step")
  Assert.isNil(animator:step(moved).icons, "the destination icon is parked after the flight")
end

function T.tests.party_shift_moves_every_later_slot()
  local animator = PcStorageAnimation.new()
  local a, b = mon(1), mon(2)
  animator:step(view({ party = { a, b } }))
  local frame = animator:step(view({ party = { b } }))
  Assert.notNil(frame.icons.party[0], "the surviving mon flies to the vacated slot")
  Assert.equal(frame.icons.party[0].mon, b, "the moving icon carries the surviving mon")
end

function T.tests.cross_domain_swap_animates_the_same_identity_between_domains()
  local animator = PcStorageAnimation.new()
  local boxed = mon(1)
  local party = mon(2)
  animator:step(view({ boxSlots = { boxed }, party = { party } }))
  local frame = animator:step(view({ boxSlots = { party }, party = { boxed } }))
  Assert.equal(frame.icons.party[0].mon, boxed)
  Assert.equal(frame.icons.box[0].mon, party)
end

function T.tests.withdraw_uses_the_right_party_panel_during_the_transfer()
  local animator = PcStorageAnimation.new()
  local boxed = mon(7)
  animator:step(view({ boxSlots = { boxed } }))
  local moved = view({ boxSlots = { false }, party = { boxed }, transferSide = "right" })
  local frame = animator:step(moved)
  Assert.equal(frame.icons.party[0].x, 45, "the first flight step targets the right party slot")
  Assert.equal(frame.icons.party[0].y, 50)
end

function T.tests.transfer_panel_retires_only_after_the_presented_flight_finishes()
  local animator = PcStorageAnimation.new()
  local boxed = mon(8)
  animator:step(view({ boxSlots = { boxed } }))
  local moved = view({ boxSlots = { false }, party = { boxed }, transferSide = "right" })
  local first = animator:step(moved)
  Assert.isNil(first.transferComplete, "the right panel remains through the first presented frame")
  local last
  for _ = 2, 7 do
    last = animator:step(moved)
  end
  Assert.isNil(last.transferComplete, "fixed updates without draws cannot retire the panel")
  last = animator:step(moved)
  Assert.isTrue(last.transferComplete, "the eighth rendered flight frame retires the panel")
  Assert.isNil(animator:step(moved).transferComplete, "completion is reported exactly once")
end

function T.tests.transfer_published_before_the_first_frame_still_flights_and_completes()
  local animator = PcStorageAnimation.new()
  animator:beginSession()
  local boxed = mon(23)
  local transfer = view({
    boxSlots = { false },
    party = { boxed },
    transferSide = "right",
    transferGeneration = 1,
    transfer = { moves = { { fromDomain = "box", from = 0, toDomain = "party", to = 0, mon = boxed } } },
  })

  local first = animator:step(transfer)
  Assert.equal(first.icons.party[0].mon, boxed, "the first rendered frame starts the published flight")
  Assert.equal(first.icons.party[0].x, 45, "the first step heads toward the raised party panel")
  for _ = 2, 7 do
    Assert.isNil(animator:step(transfer).transferComplete, "completion waits for all flight frames")
  end
  Assert.isTrue(animator:step(transfer).transferComplete, "the eighth presented frame retires the panel")
end

function T.tests.published_occupied_party_swap_animates_both_transaction_entries()
  local animator = PcStorageAnimation.new()
  local boxed, party = mon(24), mon(25)
  local swapped = view({
    boxSlots = { party },
    party = { false, boxed },
    transferSide = "right",
    transferGeneration = 1,
    transfer = {
      moves = {
        { fromDomain = "box", from = 0, toDomain = "party", to = 1, mon = boxed },
        { fromDomain = "party", from = 1, toDomain = "box", to = 0, mon = party },
      },
    },
  })
  animator:step(view({ tray = "right", boxSlots = { boxed }, party = { false, party } }))

  local frame = animator:step(swapped)
  Assert.equal(frame.icons.party[1].mon, boxed, "the boxed mon flies into the party")
  Assert.equal(frame.icons.box[0].mon, party, "the displaced party mon flies back to the box")
  Assert.equal(frame.icons.party[1].x, 50)
  Assert.equal(frame.icons.box[0].x, 206, "the outgoing mon starts from the visible right panel")
end

function T.tests.coalesced_published_party_swap_starts_from_the_visible_right_panel()
  local animator = PcStorageAnimation.new()
  animator:beginSession()
  local boxed, party = mon(26), mon(27)
  local swapped = view({
    boxSlots = { false, false, false, false, party },
    party = { false, boxed },
    transferSide = "right",
    transferGeneration = 1,
    transfer = {
      moves = {
        { fromDomain = "box", from = 0, toDomain = "party", to = 1, mon = boxed },
        { fromDomain = "party", from = 1, toDomain = "box", to = 4, mon = party },
      },
    },
  })

  local frame = animator:step(swapped)
  Assert.equal(frame.icons.party[1].mon, boxed, "the boxed mon flies into the party")
  Assert.equal(frame.icons.box[4].mon, party, "the displaced party mon flies back to the box")
  Assert.equal(frame.icons.box[4].x, 218, "the outgoing mon starts from the visible right slot")
end

function T.tests.box_switch_and_withdraw_published_together_still_complete_the_transfer()
  local animator = PcStorageAnimation.new()
  local boxed = mon(18)
  local displaced = mon(19)
  animator:step(view({ activeBox = 0, boxSlots = { mon(17) } }))
  local changed = view({
    activeBox = 1,
    boxSlots = { displaced },
    party = { boxed },
    transferSide = "right",
    transferGeneration = 1,
    transfer = {
      moves = {
        { fromDomain = "box", from = 0, toDomain = "party", to = 0, mon = boxed },
        { fromDomain = "party", from = 0, toDomain = "box", to = 0, mon = displaced },
      },
    },
  })
  animator:step(changed)
  local completion
  local sawSwap = false
  for _ = 1, 31 do
    local frame = animator:step(changed)
    if frame.icons and frame.icons.party[0] and frame.icons.box[0] then
      sawSwap = frame.icons.party[0].mon == boxed and frame.icons.box[0].mon == displaced
    end
    if frame.transferComplete then
      completion = frame
    end
  end
  Assert.isTrue(sawSwap, "the complete swap group starts after the box scroll")
  Assert.notNil(completion, "the transfer completes after the box scroll and mon flight are presented")
  Assert.isNil(animator:step(changed).transferComplete, "completion is reported once")
end

function T.tests.transfer_started_during_a_scroll_completes_after_the_scroll()
  local animator = PcStorageAnimation.new()
  local boxed = mon(19)
  animator:step(view({ activeBox = 0, boxSlots = { mon(20) } }))
  local nextBox = view({ activeBox = 1, boxSlots = { boxed } })
  animator:step(nextBox)
  for _ = 2, 4 do
    animator:step(nextBox)
  end
  local transferred = view({
    activeBox = 1,
    boxSlots = { false },
    party = { boxed },
    transferSide = "right",
    transferGeneration = 1,
    transfer = { moves = { { fromDomain = "box", from = 0, toDomain = "party", to = 0, mon = boxed } } },
  })
  for _ = 1, 19 do
    animator:step(transferred)
  end
  local completion
  for _ = 1, 8 do
    completion = animator:step(transferred)
  end
  Assert.isTrue(completion.transferComplete == true, "the mid-scroll transfer completes after its flight")
end

function T.tests.newer_transfer_generation_owns_the_completion_notification()
  local animator = PcStorageAnimation.new()
  local first, second = mon(21), mon(22)
  animator:step(view({ boxSlots = { first, second } }))
  local firstTransfer = view({
    boxSlots = { false, second },
    party = { first },
    transferSide = "right",
    transferGeneration = 1,
    transfer = { moves = { { fromDomain = "box", from = 0, toDomain = "party", to = 0, mon = first } } },
  })
  animator:step(firstTransfer)
  local secondTransfer = view({
    boxSlots = { false, false },
    party = { first, second },
    transferSide = "right",
    transferGeneration = 2,
    transfer = { moves = { { fromDomain = "box", from = 1, toDomain = "party", to = 1, mon = second } } },
  })
  animator:step(secondTransfer)
  for _ = 1, 6 do
    Assert.isNil(animator:step(secondTransfer).transferComplete, "the newer flight remains presented")
  end
  Assert.isTrue(animator:step(secondTransfer).transferComplete, "the newest generation owns completion")
end

function T.tests.personality_collision_does_not_merge_different_species()
  local animator = PcStorageAnimation.new()
  local boxed = { personality = 1, species = "CHIKORITA", iconKey = "chiko" }
  local party = { personality = 1, species = "TOTODILE", iconKey = "toto" }
  animator:step(view({ boxSlots = { boxed }, party = { party } }))
  local frame = animator:step(view({ boxSlots = { party }, party = { boxed } }))
  Assert.equal(frame.icons.party[0].mon, boxed)
  Assert.equal(frame.icons.box[0].mon, party)
end

function T.tests.release_projects_the_screen_state_shrink_and_grow()
  local animator = PcStorageAnimation.new()
  local gone = mon(9)
  -- The mon is still in custody while the state publishes the shrink; the
  -- animation must never infer the removal from the slot data itself.
  local function releasing(tick, phase)
    return view({
      party = { gone },
      release = { phase = phase, tick = tick, address = { kind = "party", slot = 0 }, mon = gone },
    })
  end
  animator:step(releasing(0, "shrink"))
  local first = animator:step(releasing(0, "shrink"))
  Assert.isTrue(math.abs(first.release[1].scale - 0.975) < 1e-9, "the first shrink tick removes one source step")
  Assert.deepEqual(
    { first.release[1].domain, first.release[1].slot },
    { "party", 0 },
    "the shrink renders on the releasing cell"
  )
  local last = animator:step(releasing(39, "shrink"))
  Assert.isTrue(math.abs(last.release[1].scale - 0.0) < 1e-9, "the fortieth shrink tick reaches zero")
  Assert.isNil(animator:step(releasing(40, "hidden")).release, "the state hides the icon after the shrink")

  local grow = animator:step(releasing(0, "grow"))
  Assert.isTrue(math.abs(grow.release[1].scale - 0.05) < 1e-9, "a protected move grows back one step per tick")
  local grown = animator:step(releasing(19, "grow"))
  Assert.isTrue(math.abs(grown.release[1].scale - 1.0) < 1e-9, "the twentieth grow tick returns the icon")
  -- The affine pivot sits 8 px below the sprite (translation (0, 8)): a full
  -- icon keeps its resting centre and a shrinking one sinks toward the pivot.
  Assert.equal(grown.release[1].y, 64, "a full-scale icon keeps its sprite centre")
  Assert.isTrue(math.abs(first.release[1].y - (64 + 8 * 0.025)) < 1e-9, "the shrink pulls the centre to the pivot")
end

function T.tests.box_scroll_slides_both_wallpapers_and_wraps_icons()
  local animator = PcStorageAnimation.new()
  local outgoing = { mon(1), mon(2) }
  local incoming = { mon(3), mon(4) }
  animator:step(view({ activeBox = 0, wallpaperId = 0, boxSlots = outgoing }))
  local nextBox = view({ activeBox = 1, wallpaperId = 1, boxSlots = incoming })
  local first = animator:step(nextBox)
  Assert.deepEqual(first.wallpaper, { { id = 0, x = -8 }, { id = 1, x = 176 } }, "a higher box scrolls the walls left")
  Assert.equal(first.icons.box[0].mon, outgoing[1], "the outgoing icons lead the scroll")
  local wrapped, last
  for step = 2, 23 do
    local frame = animator:step(nextBox)
    if step == 4 then
      wrapped = frame
    end
    last = frame
  end
  Assert.equal(last.wallpaper[1].x, -184, "twenty-three steps move the outgoing wallpaper one span")
  Assert.equal(last.wallpaper[2].x, 0, "the incoming wallpaper lands at its home")
  Assert.equal(last.icons.box[0].x, 24, "the icon grid returns to its home column")
  Assert.equal(wrapped.icons.box[0].x, 176, "an icon wraps to the far side mid-scroll")
  Assert.equal(wrapped.icons.box[0].mon, incoming[1], "the wrapped icon shows the incoming box's mon")
end

-- The arrow names the scroll side, so the wrap from the last box to the
-- first still scrolls like any other "next" step.
function T.tests.box_scroll_side_follows_the_published_arrow()
  local animator = PcStorageAnimation.new()
  animator:step(view({ activeBox = 17, wallpaperId = 0 }))
  local wrapped = view({ activeBox = 0, wallpaperId = 1, boxScrollDirection = "next" })
  local first = animator:step(wrapped)
  Assert.deepEqual(first.wallpaper[1], { id = 0, x = -8 }, "a next step scrolls the walls left across the wrap")
  local back = PcStorageAnimation.new()
  back:step(view({ activeBox = 0, wallpaperId = 0 }))
  local previous = back:step(view({ activeBox = 17, wallpaperId = 1, boxScrollDirection = "prev" }))
  Assert.deepEqual(previous.wallpaper[1], { id = 0, x = 8 }, "a prev step scrolls the walls right across the wrap")
end

function T.tests.box_scroll_leaves_the_cursor_where_it_was()
  local animator = PcStorageAnimation.new()
  animator:step(view({ activeBox = 0, cursor = { x = 156, y = 28 } }))
  local frame = animator:step(view({ activeBox = 1, wallpaperId = 1, cursor = { x = 156, y = 28 } }))
  Assert.deepEqual(frame.cursor, { x = 156, y = 28 }, "the scroll never moves the hand")
end

-- Selecting a held item in Item mode grows its sprite over five ticks and
-- deselecting shrinks it away (anims 1 and 2 of the item cell set).
function T.tests.item_mode_selection_grows_and_deselection_shrinks_the_held_item()
  local animator = PcStorageAnimation.new()
  local holder = { personality = 4, heldItem = "POTION", itemIconKey = "potion", iconKey = "icon-4" }
  local function itemView(menu)
    local result = view({ boxSlots = { holder }, focus = { domain = "box", slot = 0 }, menu = menu })
    result.mode = 3
    return result
  end
  animator:step(itemView(nil))
  local selected = itemView({ actions = { "takeItem" }, selected = 1 })
  local scales = {}
  for _ = 1, 6 do
    scales[#scales + 1] = animator:step(selected).heldItemScale
  end
  Assert.deepEqual(scales, { 0.2, 0.4, 0.6, 0.8, 1, nil }, "selection grows in five source ticks")
  local shrinking = {}
  for _ = 1, 5 do
    local frame = animator:step(itemView(nil))
    shrinking[#shrinking + 1] = frame.heldItemShrink and frame.heldItemShrink.scale or false
  end
  Assert.deepEqual(shrinking, { 0.8, 0.6, 0.4, 0.2, false }, "deselection shrinks away in four ticks")
end

-- Panel slide tracks ease 8 px per frame toward the published visibility:
-- the party panel slides 18 frames vertically (48 to 192) and shifts 19
-- frames horizontally between sides (16 to 168), the action menu 11, bottom
-- buttons 3, the box tray 6, the wallpaper list 7, the title 11, marking
-- 18, moves 12, item 9, and the deposit selector unfolds in 6 steps. The
-- first sighting starts placed, so boot shows no motion.
function T.tests.panel_tracks_ease_eight_pixels_per_frame_toward_visibility()
  local animator = PcStorageAnimation.new()
  local opened = animator:step(view({
    tray = "left",
    boxTray = { mode = "box", changeBox = false },
    menu = { actions = { "move" }, selected = 1 },
    infoPanel = "moves",
  }))
  Assert.equal(opened.panels.partyX, 16, "the party panel opens placed horizontally")
  Assert.equal(opened.panels.partyY, 48, "the party panel opens placed vertically")
  Assert.equal(opened.panels.trayY, 0, "the tray strip opens placed")
  Assert.equal(opened.panels.menuX, 0, "the action list opens placed")
  Assert.equal(opened.panels.movesX, 0, "the Move panel opens placed")
  Assert.equal(opened.panels.buttonsY, 0, "the buttons open placed")
  local closed = view({ tray = "closed" })
  local ys = {}
  local xs = {}
  for _ = 1, 19 do
    local panels = animator:step(closed).panels
    ys[#ys + 1] = panels.partyY
    xs[#xs + 1] = panels.partyX
  end
  Assert.equal(ys[1], 56, "the panel eases eight pixels per frame downward")
  Assert.equal(xs[1], 16, "the hidden panel keeps its side while sliding out")
  Assert.equal(ys[18], 192, "the panel hides fully below after eighteen frames")
  Assert.equal(ys[19], 192, "a settled panel stays hidden")
  local shifted = view({ tray = "right" })
  local rightsX, rightsY = {}, {}
  for _ = 1, 19 do
    local panels = animator:step(shifted).panels
    rightsX[#rightsX + 1] = panels.partyX
    rightsY[#rightsY + 1] = panels.partyY
  end
  Assert.equal(rightsX[1], 24, "reopening eases horizontally from the kept side")
  Assert.equal(rightsY[1], 184, "reopening eases vertically from the hidden edge")
  Assert.equal(rightsX[19], 168, "the shift lands after nineteen frames")
  Assert.equal(rightsY[18], 48, "the panel arrives vertically after eighteen frames")
end

-- A direct L/R shift crosses in nineteen frames without hiding first.
function T.tests.party_panel_shifts_sides_without_hiding()
  local animator = PcStorageAnimation.new()
  animator:step(view({ tray = "left" }))
  local shifted = view({ tray = "right" })
  local xs = {}
  local ys = {}
  for _ = 1, 19 do
    local panels = animator:step(shifted).panels
    xs[#xs + 1] = panels.partyX
    ys[#ys + 1] = panels.partyY
  end
  Assert.equal(xs[1], 24, "the shift eases right from the left edge")
  Assert.equal(xs[19], 168, "the 152 px shift lands after nineteen frames")
  Assert.equal(ys[19], 48, "a side shift never leaves the visible row")
end

-- Rest panels name the static offsets an unstepped draw uses: visible
-- panels sit at their origin while hidden ones stay skipped.
function T.tests.rest_panels_name_static_offsets()
  local animator = PcStorageAnimation.new()
  local rest = animator:restPanels(view({ tray = "left", infoPanel = "moves" }))
  Assert.equal(rest.partyX, 16, "the open panel rests at its side origin")
  Assert.equal(rest.partyY, 48, "the open panel rests at its visible row")
  Assert.equal(rest.movesX, 0, "the published sub-panel rests shown")
  Assert.equal(rest.itemY, 72, "the hidden sub-panel rests hidden")
  Assert.equal(rest.trayY, -48, "the closed strip rests hidden")
end

function T.tests.held_item_flight_follows_the_item_to_its_new_mon()
  local animator = PcStorageAnimation.new()
  local giver = { personality = 4, heldItem = "POTION", itemIconKey = "potion", iconKey = "icon-4" }
  local taker = { personality = 5, heldItem = "NONE", iconKey = "icon-5" }
  animator:step(view({ boxSlots = { giver, taker } }))
  local after = view({
    boxSlots = {
      { personality = 4, heldItem = "NONE", iconKey = "icon-4" },
      { personality = 5, heldItem = "POTION", itemIconKey = "potion", iconKey = "icon-5" },
    },
  })
  local frame = animator:step(after)
  Assert.notNil(frame.item, "an item moving between mons flies")
  Assert.equal(frame.item.iconKey, "potion", "the flight carries the moved item icon")
  Assert.equal(math.floor(frame.item.x), 35, "the flight starts one eighth of the way from the +8 carried offset")
end

function T.tests.held_item_flight_crosses_between_party_and_box()
  local animator = PcStorageAnimation.new()
  local giver = { personality = 4, heldItem = "POTION", itemIconKey = "potion", iconKey = "icon-4" }
  local taker = { personality = 5, heldItem = "NONE", iconKey = "icon-5" }
  animator:step(view({ party = { giver }, boxSlots = { taker } }))
  local after = view({
    party = { { personality = 4, heldItem = "NONE", iconKey = "icon-4" } },
    boxSlots = { { personality = 5, heldItem = "POTION", itemIconKey = "potion", iconKey = "icon-5" } },
  })
  local frame = animator:step(after)
  Assert.notNil(frame.item, "an item moving party-to-box flies across domains")
  Assert.equal(frame.item.iconKey, "potion")
  Assert.equal(frame.item.x, 46, "the flight interpolates from the party centre toward the box centre")
  Assert.equal(frame.item.y, 70)
end

function T.tests.pick_up_bobs_the_cursor_once()
  local animator = PcStorageAnimation.new()
  local tray = { mode = "box" }
  animator:step(view({ cursor = { x = 24, y = 36 }, boxTray = tray }))
  local carried = view({ cursor = { x = 24, y = 36 }, carry = { kind = "mon" }, boxTray = tray })
  local first = animator:step(carried)
  Assert.equal(first.cursor.y, 38, "the source dips two pixels on the first held frame")
  local last
  for _ = 1, 8 do
    last = animator:step(carried)
  end
  Assert.equal(last.cursor.y, 36, "the cursor returns to its anchor after the dip")
end

-- PCBox_AnimateTrayPickUp: the open hand (anim 9) descends four steps while
-- the icon stays in its slot, then the closed hand lifts both together.
function T.tests.pick_up_dip_lowers_the_open_hand_before_lifting_the_icon()
  local animator = PcStorageAnimation.new()
  local tray = { mode = "box" }
  animator:step(view({ cursor = { x = 24, y = 36 }, boxTray = tray }))
  local carried = view({ cursor = { x = 24, y = 36 }, carry = { kind = "mon" }, boxTray = tray })
  local poses, lifts = {}, {}
  for _ = 1, 9 do
    local frame = animator:step(carried)
    poses[#poses + 1] = frame.cursorPose or "view"
    lifts[#lifts + 1] = frame.carryDrop or 0
  end
  Assert.deepEqual(poses, { "grab", "grab", "grab", "grab", "view", "view", "view", "view", "view" })
  Assert.deepEqual(lifts, { 6, 4, 2, 0, 0, 0, 0, 0, 0 }, "the icon holds its slot while the hand descends")
end

-- A plain (non-tray) pick-up attaches the icon to the hand at once: no
-- dip, no grab pose, because the tray was not open when the carry began.
function T.tests.pick_up_without_the_tray_open_has_no_dip()
  local animator = PcStorageAnimation.new()
  animator:step(view({ cursor = { x = 24, y = 36 } }))
  local carried = view({ cursor = { x = 24, y = 36 }, carry = { kind = "mon", holding = true } })
  local frame = animator:step(carried)
  Assert.isNil(frame.cursorPose, "no grab pose outside the tray pickup")
  Assert.isNil(frame.carryDrop, "no carried-icon drop outside the tray pickup")
  Assert.equal(frame.cursor.y, 36, "the cursor does not bob on a plain pick-up")
end

-- The resting sample is a pure projection of one view: it names the
-- resting cursor and panels without stepping the animator, and asking
-- for it never advances or disturbs the live motion state.
function T.tests.rest_frame_is_a_pure_resting_projection()
  Assert.notNil(PcStorageAnimation.restFrame, "the animator exposes its resting projection")
  local resting = view({ tray = "left", infoPanel = "moves", cursor = { x = 48, y = 52 } })
  local frame = PcStorageAnimation.restFrame(resting)
  Assert.deepEqual(frame.cursor, { x = 48, y = 52 }, "the resting cursor sits on the view anchor")
  Assert.equal(frame.panels.partyX, 16, "the open panel rests at its side origin")
  Assert.equal(frame.panels.partyY, 48, "the open panel rests at its visible row")
  Assert.equal(frame.panels.movesX, 0, "the published sub-panel rests shown")
  Assert.isFalse(frame.scrolling == true, "a resting sample never owns a scroll set")
  Assert.isNil(frame.icons, "no resting flight overrides the resting icons")
  Assert.deepEqual(PcStorageAnimation.restFrame(resting), frame, "the resting projection is repeatable")
  local animator = PcStorageAnimation.new()
  animator:step(view({ cursor = { x = 24, y = 36 } }))
  PcStorageAnimation.restFrame(view({ cursor = { x = 96, y = 36 } }))
  local slid = animator:step(view({ cursor = { x = 48, y = 36 } }))
  Assert.equal(slid.cursor.x, 30, "reading the resting projection does not step the animator")
end

-- Every sampled scroll frame (the source 23 steps, final one included)
-- owns the complete box icon set; the settled frame after it does not.
function T.tests.scroll_samples_own_the_box_set_until_the_settle()
  local animator = PcStorageAnimation.new()
  animator:step(view({ activeBox = 0, wallpaperId = 0, boxSlots = { mon(1) } }))
  local nextBox = view({ activeBox = 1, wallpaperId = 1, boxSlots = { mon(2) } })
  for scrollStep = 1, 23 do
    Assert.isTrue(animator:step(nextBox).scrolling == true, "scroll step " .. scrollStep .. " owns the box set")
  end
  Assert.isFalse(animator:step(nextBox).scrolling == true, "the settled frame releases the box set")
  local sparse = PcStorageAnimation.new()
  sparse:step(view({ boxSlots = { mon(3) } }))
  local flight = sparse:step(view({ boxSlots = { false, mon(3) } }))
  Assert.notNil(flight.icons, "a sparse flight still reports its icons")
  Assert.isFalse(flight.scrolling == true, "a sparse flight never claims the whole box set")
end

-- A slot that wraps into the incoming box shows the incoming occupant
-- (including the explicit empty sentinel), never the outgoing one, in
-- both scroll directions and through the final sample.
function T.tests.scroll_samples_show_the_incoming_occupant_after_the_wrap()
  local function dense(fill)
    local slots = {}
    for slot = 1, 30 do
      slots[slot] = fill[slot] or false
    end
    return slots
  end
  local outgoingMon, incomingMon = mon(101), mon(102)
  -- Next (walls left): slots 0 and 6 wrap at step four. Slot 0 is
  -- occupied outgoing and empty incoming; slot 6 is the reverse.
  local nextAnimator = PcStorageAnimation.new()
  nextAnimator:step(view({ activeBox = 0, boxSlots = dense({ [1] = outgoingMon }) }))
  local nextBox = view({ activeBox = 1, wallpaperId = 1, boxSlots = dense({ [7] = incomingMon }) })
  for step = 1, 23 do
    local frame = nextAnimator:step(nextBox)
    if step == 4 or step == 23 then
      Assert.isNil(frame.icons.box[0], "next step " .. step .. ": no outgoing ghost in the empty incoming slot")
      Assert.equal(
        frame.icons.box[6] and frame.icons.box[6].mon,
        incomingMon,
        "next step " .. step .. ": the incoming occupant owns its wrapped slot"
      )
    end
  end
  -- Prev (walls right): slots 5 and 11 wrap at step four, with the same
  -- occupied-to-empty and empty-to-occupied pair.
  local prevAnimator = PcStorageAnimation.new()
  prevAnimator:step(view({ activeBox = 1, boxSlots = dense({ [6] = outgoingMon }) }))
  local prevBox = view({ activeBox = 0, wallpaperId = 1, boxSlots = dense({ [12] = incomingMon }) })
  for step = 1, 23 do
    local frame = prevAnimator:step(prevBox)
    if step == 4 or step == 23 then
      Assert.isNil(frame.icons.box[5], "prev step " .. step .. ": no outgoing ghost in the empty incoming slot")
      Assert.equal(
        frame.icons.box[11] and frame.icons.box[11].mon,
        incomingMon,
        "prev step " .. step .. ": the incoming occupant owns its wrapped slot"
      )
    end
  end
end

return T
