-- Counts the five independent Trainer Card star predicates from HGSS.
local TrainerCardStars = {}

---@alias TrainerCardStarsWorld { isFlagSet: fun(self: TrainerCardStarsWorld, name: string): boolean }

---@alias TrainerCardStarsDex { isNationalDexComplete: fun(self: TrainerCardStarsDex): boolean }

---@alias TrainerCardStarsFrontier { qualifiesForTrainerCardStar: fun(self: TrainerCardStarsFrontier): boolean }

---@param world TrainerCardStarsWorld
---@param dex TrainerCardStarsDex
---@param frontier TrainerCardStarsFrontier
---@return integer
function TrainerCardStars.count(world, dex, frontier)
  local stars = 0
  if world:isFlagSet("FLAG_GAME_CLEAR") then
    stars = stars + 1
  end
  if dex:isNationalDexComplete() then
    stars = stars + 1
  end
  if frontier:qualifiesForTrainerCardStar() then
    stars = stars + 1
  end
  if world:isFlagSet("FLAG_UNK_0F1") then
    stars = stars + 1
  end
  if world:isFlagSet("FLAG_UNK_184") then
    stars = stars + 1
  end
  return stars
end

return TrainerCardStars
