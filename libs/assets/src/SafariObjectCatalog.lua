-- The canonical Safari object unlock groups: the four cumulative
-- source groups and the ten trainer-digit orders over them. One
-- authority shared by the producer (which republishes the ordering
-- for conformance) and the runtime zone owner (which enumerates a
-- trainer's available objects from it). Neutral semantic data only;
-- no source archive or member identity survives here.

---@class SafariObjectCatalog
local SafariObjectCatalog = {}

-- The four cumulative unlock groups in source order.
SafariObjectCatalog.OBJECT_GROUPS = {
  { 0, 1, 2, 19, 20, 12 },
  { 3, 4, 5, 13, 14, 17 },
  { 6, 7, 8, 21, 22, 23 },
  { 9, 10, 11, 15, 16, 18 },
}

-- The group order each trainer digit (trainerId % 10) walks: digits
-- 0-2 open on group 0, 3-5 on group 1, 6-7 on group 2, and 8-9 on
-- group 3, each walking the ring (gSafariDecorationTrainerGroups).
SafariObjectCatalog.TRAINER_OBJECT_GROUPS = {
  [0] = { 0, 1, 2, 3 },
  [1] = { 0, 1, 2, 3 },
  [2] = { 0, 1, 2, 3 },
  [3] = { 1, 2, 3, 0 },
  [4] = { 1, 2, 3, 0 },
  [5] = { 1, 2, 3, 0 },
  [6] = { 2, 3, 0, 1 },
  [7] = { 2, 3, 0, 1 },
  [8] = { 3, 0, 1, 2 },
  [9] = { 3, 0, 1, 2 },
}

return SafariObjectCatalog
