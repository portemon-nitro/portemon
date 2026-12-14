-- The sole ordinary field Alph picture-puzzle factory: builds the
-- fresh source board for the requested puzzle, acquires the
-- late-bound per-open lease, and builds the per-open screen.
-- Construction is exception safe: a failed open releases what it
-- acquired and raises the real cause before host input is captured.

local AlphPuzzle = require("libs.hgss.src.field.AlphPuzzle")
local AlphPuzzleScreenState = require("game.hgss.src.alph.AlphPuzzleScreenState")

---@class AlphPuzzleComposition
local AlphPuzzleComposition = {}

---@param runtime table<string, unknown> the owning field runtime
---@param request table<string, unknown> validated open request { puzzleId, inputMode? }
---@return table<string, unknown> the complete usable puzzle screen
function AlphPuzzleComposition.open(runtime, request)
  assert(type(runtime) == "table", "the puzzle factory needs its owning runtime")
  assert(type(request) == "table", "the puzzle factory requires its open request")
  local puzzleId = assert(request.puzzleId, "the puzzle factory requires its puzzle identity")
  local function playSequence(sequence)
    local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
    if audio ~= nil then
      audio:play(sequence)
    end
  end
  -- The retail puzzle opens on a silent BGM scene: hold the
  -- field-music policy for the puzzle lifetime where the audio
  -- owner offers it.
  local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
  local musicPolicy = nil
  if audio ~= nil and type(audio.suspendFieldPolicy) == "function" and type(audio.resumeFieldPolicy) == "function" then
    local token = {}
    local function suspendMusicPolicy()
      audio:suspendFieldPolicy(token)
    end
    local function resumeMusicPolicy()
      audio:resumeFieldPolicy(token, true)
    end
    musicPolicy = { suspend = suspendMusicPolicy, resume = resumeMusicPolicy }
  end
  local binding = runtime._alphPuzzlePreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    error("alph puzzle opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire, puzzleId)
  if not okLease then
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  local function measureDisplay()
    return assert(runtime.presentationDisplay, "the puzzle screen measures its display")
  end
  local playerOptions = runtime.playerData and runtime.playerData.options or nil
  local okScreen, screen = pcall(AlphPuzzleScreenState.new, {
    puzzleId = puzzleId,
    board = AlphPuzzle.new(puzzleId),
    lease = lease,
    effect = playSequence,
    musicPolicy = musicPolicy,
    inputMode = request.inputMode or runtime.menuInputMode,
    textSpeed = request.textSpeed or (playerOptions and playerOptions.textSpeed) or nil,
    frameIndex = request.frameIndex or (playerOptions and playerOptions.textFrame) or nil,
    measureDisplay = measureDisplay,
  })
  if not okScreen then
    local okRelease, releaseFailure = pcall(lease.release, lease)
    if not okRelease then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    if releaseFailure ~= nil then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    error(screen, 0)
  end
  return screen
end

return AlphPuzzleComposition
