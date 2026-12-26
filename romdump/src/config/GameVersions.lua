-- Supported ROM identity catalog: accepted SHA-1, game code, display
-- name, and expected size per version id. Full SHA-1 is authoritative;
-- size and game code are friendly sanity checks only. Pure data owned
-- here so producer recipes may validate edition support without reaching
-- the source-access package; romdump.src.source.GameVersion layers the
-- active-selection state over this catalog.

local GameVersions = {}

GameVersions.VERSIONS = {
  heartgold = {
    id = "heartgold",
    label = "HeartGold",
    displayName = "Pokemon HeartGold",
    sha1 = "4fcded0e2713dc03929845de631d0932ea2b5a37",
    gameCode = "IPKE",
    expectedSize = 134217728,
  },
  soulsilver = {
    id = "soulsilver",
    label = "SoulSilver",
    displayName = "Pokemon SoulSilver",
    sha1 = "f8dc38ea20c17541a43b58c5e6d18c1732c7e582",
    gameCode = "IPGE",
    expectedSize = 134217728,
  },
}

GameVersions.ORDER = { "heartgold", "soulsilver" }

return GameVersions
