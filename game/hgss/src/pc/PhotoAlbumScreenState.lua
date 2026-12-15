-- Owns the retained Photo Album grid draft, its source transitions, and
-- the private viewer child. Draft edits publish only on a normal grid
-- departure (view or exit); the viewer sees the committed order.

local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local PhotoAlbumInterface = require("game.hgss.src.pc.PhotoAlbumInterface")
local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")

local PhotoAlbumScreenState = {}
PhotoAlbumScreenState.__index = PhotoAlbumScreenState
---@class PhotoAlbumScreenState

local ACTIONS = { "view", "delete", "move", "cancel" }
local PHOTOS_PER_PAGE = 12
-- Source grid tables (photo_album_app.c): ordinal -> packed cursor
-- position (column + row*4), and packed position -> ordinal within a page.
local POSITION_BY_ORDINAL =
  { [0] = 0, [1] = 1, [2] = 4, [3] = 5, [4] = 8, [5] = 9, [6] = 2, [7] = 3, [8] = 6, [9] = 7, [10] = 10, [11] = 11 }
local ORDINAL_BY_POSITION = { 0, 1, 6, 7, 2, 3, 8, 9, 4, 5, 10, 11 }
local FADE_TICKS = 6
local MOVE_DONE_REDRAW_TICKS = 15
local MOVE_DONE_WAIT_TICKS = 30
-- Native page flip: zoom out over phases 1..4 then back in over 3..0.
local PAGE_FLIP_TICKS = 9

local function copyRecord(value)
  local copy = {}
  for key, child in pairs(value) do
    if type(child) == "table" then
      local nested = {}
      for nestedKey, nestedValue in pairs(child) do
        if type(nestedValue) == "table" then
          local row = {}
          for k, v in pairs(nestedValue) do
            row[k] = v
          end
          nested[nestedKey] = row
        else
          nested[nestedKey] = nestedValue
        end
      end
      copy[key] = nested
    else
      copy[key] = child
    end
  end
  return copy
end

local function indexOf(values, sought)
  for index, value in ipairs(values) do
    if value == sought then
      return index
    end
  end
end

local function playSound(self, sequence)
  local audio = self.audio
  if type(audio) == "function" then
    audio(sequence)
  elseif type(audio) == "table" and type(audio.play) == "function" then
    audio.play(sequence)
  end
end

---@param options table<string, unknown>
---@return PhotoAlbumScreenState
function PhotoAlbumScreenState.new(options)
  assert(type(options) == "table", "Photo Album screen requires options")
  assert(type(options.album) == "table", "Photo Album screen requires its persisted album owner")
  assert(type(options.manifest) == "table", "Photo Album screen requires C02 visual assets")
  assert(type(options.measureDisplay) == "function", "Photo Album screen requires display measurement")
  assert(type(options.promptShape) == "table", "Photo Album screen requires its confirmation prompt shape")
  local self = setmetatable({
    album = options.album,
    manifest = options.manifest,
    measureDisplay = options.measureDisplay,
    profile = options.profile,
    landmarkFor = options.landmarkFor,
    audio = options.audio,
    -- The production composition injects the fully wired scene
    -- factory; there is no fallback factory for opening a viewer.
    createScene = options.createScene,
    phase = "list",
    cursorX = 0,
    cursorY = 0,
    page = 0,
    actionIndex = 1,
    animationTick = 0,
    viewer = nil,
    viewerView = nil,
    viewerOrdinal = nil,
    viewerFailure = nil,
    transition = nil,
    flip = nil,
    moveSourceOrdinal = nil,
    moveDoneTimer = 0,
    resultMessageId = nil,
    failure = nil,
    closed = false,
    resultTaken = false,
    disposed = false,
  }, PhotoAlbumScreenState)
  self.prompt = YesNoPromptController.new(options.promptShape, function(sequence)
    playSound(self, sequence)
  end)
  self:_loadDraft()
  self.presentation = ApplicationPresentation.new(PhotoAlbumInterface.defaults(options.manifest), options.overrides)
  return self
end

-- Copies the occupied saved slots in ascending order into the dense draft
-- and retakes the revision the next commit must match.
function PhotoAlbumScreenState:_loadDraft()
  self.baseRevision = self.album:revision()
  self.draft = {}
  for slot = 0, PhotoAlbum.CAPACITY - 1 do
    local record = self.album:get(slot)
    if record ~= nil then
      self.draft[#self.draft + 1] = copyRecord(record)
    end
  end
end

function PhotoAlbumScreenState:_pageCount()
  return math.max(1, math.ceil(#self.draft / PHOTOS_PER_PAGE))
end

function PhotoAlbumScreenState:_selectedOrdinal()
  if self.cursorY >= 3 then
    return nil
  end
  local ordinal = ORDINAL_BY_POSITION[self.cursorX + self.cursorY * 4 + 1] + self.page * PHOTOS_PER_PAGE
  if ordinal >= #self.draft then
    return nil
  end
  return ordinal
end

function PhotoAlbumScreenState:_setCursorForOrdinal(ordinal)
  self.page = math.floor(ordinal / PHOTOS_PER_PAGE)
  local position = POSITION_BY_ORDINAL[ordinal % PHOTOS_PER_PAGE]
  self.cursorX = position % 4
  self.cursorY = math.floor(position / 4)
end

-- Publishes the whole dense draft into physical slots 0..35 in one
-- revision-checked batch, clearing every tail slot. No yield intervenes
-- between the currency check and publication.
function PhotoAlbumScreenState:_commitDraft()
  local updates = {}
  for slot = 0, PhotoAlbum.CAPACITY - 1 do
    local record = self.draft[slot + 1]
    updates[#updates + 1] = { slot = slot, value = record and copyRecord(record) or false }
  end
  local batch, err = self.album:prepareChanges(self.baseRevision, updates)
  if batch == nil then
    self.failure = "photo album changed during departure: " .. tostring(err)
    return false
  end
  assert(batch:isCurrent(), "photo album revision changed before publication")
  batch.publish()
  self.baseRevision = self.album:revision()
  self.failure = nil
  return true
end

function PhotoAlbumScreenState:_leaveGrid()
  if not self:_commitDraft() then
    return false
  end
  self.closed = true
  return true
end

function PhotoAlbumScreenState:_startFlip(direction)
  local targetPage = self.page + direction
  if targetPage < 0 or targetPage >= self:_pageCount() then
    return
  end
  playSound(self, "SEQ_SE_GS_ALBUMMEKURU")
  if self.phase == "move_target" then
    -- Native move-mode flips wrap the cursor column onto the new page.
    self.cursorX = direction < 0 and 3 or 0
  end
  self.flip = { targetPage = targetPage, ticks = PAGE_FLIP_TICKS }
end

function PhotoAlbumScreenState:_navigate(direction)
  if direction == "left" then
    if self.cursorY >= 3 then
      return
    end
    if self.cursorX > 0 then
      self.cursorX = self.cursorX - 1
      playSound(self, "SEQ_SE_DP_SELECT")
    else
      self:_startFlip(-1)
    end
  elseif direction == "right" then
    if self.cursorY >= 3 then
      return
    end
    if self.cursorX < 3 then
      self.cursorX = self.cursorX + 1
      playSound(self, "SEQ_SE_DP_SELECT")
    else
      self:_startFlip(1)
    end
  elseif direction == "up" then
    self.cursorY = (self.cursorY + 3) % 4
    playSound(self, "SEQ_SE_DP_SELECT")
  elseif direction == "down" then
    self.cursorY = (self.cursorY + 1) % 4
    playSound(self, "SEQ_SE_DP_SELECT")
  end
end

function PhotoAlbumScreenState:_deleteSelectedDraft()
  local selected = assert(self:_selectedOrdinal(), "deletion requires a selected draft photo")
  table.remove(self.draft, selected + 1)
  if #self.draft == 0 then
    self.cursorX, self.cursorY, self.page = 3, 3, 0
  elseif selected >= #self.draft then
    self:_setCursorForOrdinal(#self.draft - 1)
  end
  self.phase = "list"
end

function PhotoAlbumScreenState:_confirmMoveTarget()
  local target = assert(self:_selectedOrdinal(), "move requires a selected target photo")
  local source = assert(self.moveSourceOrdinal)
  self.moveSourceOrdinal = nil
  if target == source then
    self.phase = "list"
    self.resultMessageId = nil
    return
  end
  self.draft[source + 1], self.draft[target + 1] = self.draft[target + 1], self.draft[source + 1]
  self.moveDoneTimer = MOVE_DONE_REDRAW_TICKS + MOVE_DONE_WAIT_TICKS
  self.phase = "move_done"
end

function PhotoAlbumScreenState:_disposeViewerScene()
  if self.viewer ~= nil then
    self.viewer:cancel()
    self.viewer:dispose()
    self.viewer = nil
  end
  self.viewerView = nil
end

function PhotoAlbumScreenState:_stageViewerScene(ordinal)
  assert(self.createScene ~= nil, "Photo Album viewer requires its injected scene factory")
  local record = assert(self.draft[ordinal + 1])
  local scene = self.createScene(copyRecord(record), ordinal)
  scene:request(copyRecord(record))
  self.viewer = scene
  self.viewerView = nil
  self.viewerFailure = nil
end

function PhotoAlbumScreenState:_pollViewerScene()
  if self.viewer == nil then
    return
  end
  local status = self.viewer:status()
  if status.phase == "failed" then
    self.viewerFailure = status.failure or "photo scene failed"
    self.failure = self.viewerFailure
    self:_disposeViewerScene()
    self.transition = nil
  elseif status.phase == "ready" then
    self.viewerView = self.viewer:takeReady()
    self.transition = { kind = "fade_in", ticks = FADE_TICKS }
  end
end

function PhotoAlbumScreenState:_openViewer()
  local ordinal = assert(self:_selectedOrdinal(), "viewing requires a selected draft photo")
  if not self:_commitDraft() then
    return
  end
  self.viewerOrdinal = ordinal
  self.phase = "viewer"
  self.transition = { kind = "fade_out_open", ticks = FADE_TICKS }
  self:_stageViewerScene(ordinal)
end

function PhotoAlbumScreenState:_replaceViewer(direction)
  if self.transition ~= nil or self.viewerView == nil then
    return
  end
  local target = assert(self.viewerOrdinal) + direction
  if target < 0 or target >= #self.draft then
    return
  end
  self.viewerOrdinal = target
  self.viewerView = nil
  self.transition = { kind = "fade_out_replace", ticks = FADE_TICKS }
end

function PhotoAlbumScreenState:_closeViewerNow()
  self:_disposeViewerScene()
  self.viewerFailure = nil
  self.failure = nil
  self.transition = nil
  self:_loadDraft()
  local ordinal = self.viewerOrdinal
  if ordinal ~= nil and ordinal < #self.draft then
    self:_setCursorForOrdinal(ordinal)
  else
    self.cursorX, self.cursorY, self.page = 0, 0, 0
  end
  self.viewerOrdinal = nil
  self.phase = "list"
end

function PhotoAlbumScreenState:_confirmExitRow()
  playSound(self, "SEQ_SE_DP_SELECT")
  self:_leaveGrid()
end

function PhotoAlbumScreenState:_selectAction(action)
  self.actionIndex = indexOf(ACTIONS, action) or self.actionIndex
  if action == "view" then
    self:_openViewer()
  elseif action == "delete" then
    self.prompt:open({ x = 200, y = 128, shape = "compact", initialSelection = "no" })
    self.phase = "delete_confirm"
  elseif action == "move" then
    self.moveSourceOrdinal = assert(self:_selectedOrdinal())
    self.phase = "move_target"
  else
    self.phase = "list"
  end
end

function PhotoAlbumScreenState:_handlePrompt(events)
  local translated = {}
  for _, event in ipairs(events) do
    if event.type == "activate" and event.target == "delete-choice" then
      local buttons = self.prompt:status().buttons
      if buttons ~= nil then
        local button = buttons[event.choice]
        translated[#translated + 1] = { type = "pointer_down", x = button.x + 1, y = button.y + 1 }
      end
    else
      translated[#translated + 1] = event
    end
  end
  self.prompt:updateFixed(translated)
  local result = self.prompt:takeResult()
  if result ~= nil then
    self.prompt:dispose()
    if result == "yes" then
      self:_deleteSelectedDraft()
    else
      self.phase = "list"
    end
  end
end

function PhotoAlbumScreenState:_advanceTimers()
  if self.flip ~= nil then
    self.flip.ticks = self.flip.ticks - 1
    if self.flip.ticks <= 0 then
      self.page = self.flip.targetPage
      self.flip = nil
    end
  end
  if self.phase == "move_done" then
    self.moveDoneTimer = self.moveDoneTimer - 1
    if self.moveDoneTimer <= 0 then
      self.phase = "list"
      self.resultMessageId = 5
      playSound(self, "SEQ_SE_DP_SELECT")
    end
    return
  end
  if self.phase ~= "viewer" then
    return
  end
  local transition = self.transition
  if transition ~= nil then
    transition.ticks = transition.ticks - 1
    if transition.ticks > 0 then
      return
    end
    if transition.kind == "fade_out_close" then
      self:_closeViewerNow()
      return
    end
    if transition.kind == "fade_out_replace" then
      self:_disposeViewerScene()
      self.transition = nil
      self:_stageViewerScene(assert(self.viewerOrdinal))
      return
    end
    -- fade_out_open and fade_in completion share the ready gate below.
    if transition.kind == "fade_in" then
      self.transition = nil
      return
    end
    self.transition = nil
  end
  if self.viewer ~= nil and self.viewerView == nil then
    self.viewer:advance(1)
    self:_pollViewerScene()
  end
end

function PhotoAlbumScreenState:updateFixed(events)
  assert(not self.disposed, "disposed Photo Album cannot update")
  if self.closed then
    return
  end
  self.animationTick = self.animationTick + 1
  if #events > 0 and self.phase == "list" then
    self.resultMessageId = nil
  end
  local view = self:_view()
  view.presentation = self.presentation:resolve(self.measureDisplay(), view)
  events = self.presentation:mapInput(events, view)
  if self.phase == "delete_confirm" then
    self:_handlePrompt(events)
    self:_advanceTimers()
    return
  end
  if self.flip ~= nil or self.phase == "move_done" then
    self:_advanceTimers()
    return
  end
  for _, event in ipairs(events) do
    if self.phase == "list" then
      if event.type == "cancel" then
        if self:_leaveGrid() then
          return
        end
      elseif event.type == "navigate" then
        self:_navigate(event.direction)
      elseif event.type == "confirm" then
        if self.cursorY >= 3 then
          self:_confirmExitRow()
          if self.closed then
            return
          end
        elseif self:_selectedOrdinal() ~= nil then
          self.actionIndex, self.phase = 1, "actions"
        end
      elseif event.type == "activate" and event.target == "photo" then
        local ordinal = event.slot
        if ordinal ~= nil and ordinal < #self.draft then
          self:_setCursorForOrdinal(ordinal)
          self.actionIndex, self.phase = 1, "actions"
        end
      elseif event.type == "activate" and event.target == "page" then
        self:_startFlip(event.action == "next" and 1 or -1)
      elseif event.type == "activate" and event.target == "exit" then
        self:_confirmExitRow()
        if self.closed then
          return
        end
      end
    elseif self.phase == "actions" then
      if event.type == "navigate" then
        local delta = (event.direction == "up" or event.direction == "left") and -1 or 1
        self.actionIndex = ((self.actionIndex - 1 + delta) % #ACTIONS) + 1
      elseif event.type == "confirm" then
        self:_selectAction(ACTIONS[self.actionIndex])
      elseif event.type == "cancel" then
        self.phase = "list"
      elseif event.type == "activate" and event.target == "action" then
        self:_selectAction(event.action)
      end
    elseif self.phase == "move_target" then
      if event.type == "navigate" then
        self:_navigate(event.direction)
      elseif event.type == "confirm" then
        if self.cursorY >= 3 then
          self.moveSourceOrdinal = nil
          self.phase = "list"
        elseif self:_selectedOrdinal() ~= nil then
          self:_confirmMoveTarget()
        end
      elseif event.type == "cancel" then
        self.moveSourceOrdinal = nil
        self.phase = "list"
      elseif event.type == "activate" and event.target == "photo" then
        local ordinal = event.slot
        if ordinal ~= nil and ordinal < #self.draft then
          self:_setCursorForOrdinal(ordinal)
          self:_confirmMoveTarget()
        end
      elseif event.type == "activate" and event.target == "page" then
        self:_startFlip(event.action == "next" and 1 or -1)
      elseif event.type == "activate" and event.target == "exit" then
        self.moveSourceOrdinal = nil
        self.phase = "list"
      end
    elseif self.phase == "viewer" then
      if event.type == "cancel" then
        if self.viewerFailure ~= nil and self.viewer == nil then
          self:_closeViewerNow()
        elseif self.transition == nil then
          self.transition = { kind = "fade_out_close", ticks = FADE_TICKS }
        end
      elseif event.type == "navigate" and (event.direction == "right" or event.direction == "left") then
        self:_replaceViewer(event.direction == "right" and 1 or -1)
      elseif event.type == "activate" and event.target == "viewer" then
        if event.action == "back" then
          if self.viewerFailure ~= nil and self.viewer == nil then
            self:_closeViewerNow()
          elseif self.transition == nil then
            self.transition = { kind = "fade_out_close", ticks = FADE_TICKS }
          end
        elseif event.action == "previous" then
          self:_replaceViewer(-1)
        elseif event.action == "next" then
          self:_replaceViewer(1)
        end
      end
    end
    if self.flip ~= nil or self.phase == "move_done" then
      break
    end
  end
  if not self.closed then
    self:_advanceTimers()
  end
end

function PhotoAlbumScreenState:takeResult()
  if not self.closed or self.resultTaken then
    return nil
  end
  self.resultTaken = true
  return { kind = "closed" }
end

function PhotoAlbumScreenState:advance(ticks)
  if self.disposed or self.phase ~= "viewer" then
    return
  end
  if self.viewer ~= nil and self.viewerView == nil and self.transition == nil then
    self.viewer:advance(ticks or 1)
    self:_pollViewerScene()
  end
end

function PhotoAlbumScreenState:_view()
  assert(not self.disposed, "disposed Photo Album has no status")
  -- While viewing, the presented photo is the viewer's ordinal (it
  -- moves with previous/next); the grid cursor only resumes its
  -- selection role when the viewer closes back onto it.
  local selectedOrdinal = self.phase == "viewer" and self.viewerOrdinal or self:_selectedOrdinal()
  local occupiedSlots = {}
  for ordinal = 1, #self.draft do
    occupiedSlots[#occupiedSlots + 1] = ordinal - 1
  end
  local visiblePhotos = {}
  local firstOrdinal = self.page * PHOTOS_PER_PAGE
  for ordinal = firstOrdinal, math.min(firstOrdinal + PHOTOS_PER_PAGE - 1, #self.draft - 1) do
    visiblePhotos[#visiblePhotos + 1] = {
      slot = ordinal,
      ordinal = ordinal,
      photo = copyRecord(assert(self.draft[ordinal + 1])),
    }
  end
  local selected = selectedOrdinal ~= nil and copyRecord(assert(self.draft[selectedOrdinal + 1])) or nil
  local viewer
  if self.phase == "viewer" then
    viewer = { phase = "pending" }
    if self.viewerFailure ~= nil then
      viewer.phase = "failed"
      viewer.failure = self.viewerFailure
    elseif self.viewerView ~= nil and self.transition == nil then
      viewer.phase = "ready"
      viewer.view = self.viewerView
    elseif self.viewerView ~= nil then
      viewer.phase = "pending"
    end
    if self.transition ~= nil then
      local kind = self.transition.kind
      viewer.fadeAlpha = kind == "fade_in" and (FADE_TICKS - self.transition.ticks) / FADE_TICKS
        or self.transition.ticks / FADE_TICKS
    end
  end
  local promptStatus = self.prompt:status()
  return {
    phase = self.phase,
    occupiedSlots = occupiedSlots,
    selectedSlot = selectedOrdinal,
    selectedOrdinal = selectedOrdinal,
    selectedIndex = selectedOrdinal ~= nil and selectedOrdinal + 1 or 0,
    selectedPhoto = selected,
    currentPlayerName = self.profile and self.profile.name or nil,
    selectedLandmark = selected ~= nil and self.landmarkFor ~= nil and self.landmarkFor(copyRecord(selected)) or nil,
    visiblePhotos = visiblePhotos,
    draftPhotos = self:_draftCopies(),
    draftCount = #self.draft,
    page = self.page,
    pageCount = self:_pageCount(),
    cursorX = self.cursorX,
    cursorY = self.cursorY,
    animationTick = self.animationTick,
    flipZoom = self.flip ~= nil and self.flip.ticks or nil,
    selectedAction = self.phase == "actions" and ACTIONS[self.actionIndex] or nil,
    sourceMessageId = self.phase == "move_done" and 8
      or self.phase == "actions" and 6
      or self.phase == "move_target" and 7
      or self.phase == "delete_confirm" and 9
      or self.phase == "list" and self.resultMessageId
      or self.phase == "list" and #self.draft == 0 and 5
      or nil,
    viewer = viewer,
    deleteChoice = self.phase == "delete_confirm" and promptStatus.selected or nil,
    failure = self.failure,
  }
end

function PhotoAlbumScreenState:_draftCopies()
  local copies = {}
  for index, record in ipairs(self.draft) do
    copies[index] = copyRecord(record)
  end
  return copies
end

function PhotoAlbumScreenState:status()
  local view = self:_view()
  view.presentation = self.presentation:resolve(self.measureDisplay(), view)
  return view
end

function PhotoAlbumScreenState:draw(resources, status)
  assert(not self.disposed, "disposed Photo Album cannot draw")
  local snapshot = status or self:status()
  ApplicationPresentation.draw(assert(love.graphics), resources, snapshot, snapshot.presentation)
end

---@return ApplicationPlan
function PhotoAlbumScreenState:presentationPlan()
  return self:status().presentation
end

function PhotoAlbumScreenState:dispose()
  if self.disposed then
    return
  end
  self.disposed = true
  self:_disposeViewerScene()
  self.prompt:dispose()
  self.presentation:dispose()
end

return PhotoAlbumScreenState
