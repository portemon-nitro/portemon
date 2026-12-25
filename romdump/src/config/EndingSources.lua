-- League ending source bindings: every bank, archive, member,
-- timing and choreography table the ending bundle realizes,
-- transcribed from the retail credits/registration/showcase
-- sources named in EndingAssetCompiler's header. Pure data
-- owner: the oracle compiler and the production recipe read
-- the same values.

local MonSources = require("romdump.src.config.MonSources")

---@class EndingSources
local EndingSources = {}

EndingSources.creditArchive = { symbol = "NARC_a_2_6_3", path = "a/2/6/3" }

EndingSources.CREDITS_FRAMES = 4976

EndingSources.MUSIC_BOX_WAIT_FRAMES = 380

EndingSources.CREDITS_MESSAGE_BANK = 440

EndingSources.REGISTRATION_MESSAGE_BANK = 180

EndingSources.SHOWCASE_MESSAGE_BANK = 181

EndingSources.TITLE_MESSAGE = { heartgold = 0, soulsilver = 1 }

EndingSources.REGISTRATION_BGM = "SEQ_GS_E_DENDOUIRI"

EndingSources.REGISTRATION_FLASH_FRAMES = 40

EndingSources.REGISTRATION_REFLASH_FRAMES = 15

EndingSources.REGISTRATION_FADE_FRAMES = 15

EndingSources.REGISTRATION_FLASH_SE = "SEQ_SE_GS_DENDOUIRI_FLASH"

EndingSources.REGISTRATION_KANSEI_SE = "SEQ_SE_GS_DENDOUIRI_KANSEI"

EndingSources.SCREEN_FLIP_TIMINGS = { 890, 1780, 2615, 3030, 4295 }

EndingSources.CREDIT_SPRITE_RESOURCES = { charMember = 1, paletteMember = 0, cellMember = 2, animMember = 3 }

EndingSources.CUTSCENE_RESOURCES = { charBaseMember = 20, paletteMember = 149, count = 16 }

EndingSources.CUTSCENE_SPRITE_FILE_IDS = {
  { paletteMember = 150, charMember = 23, cellMember = 24, animMember = 25 },
  { paletteMember = 151, charMember = 26, cellMember = 27, animMember = 28 },
  { paletteMember = 152, charMember = 29, cellMember = 30, animMember = 31 },
  { paletteMember = 153, charMember = 32, cellMember = 33, animMember = 34 },
  { paletteMember = 154, charMember = 35, cellMember = 36, animMember = 37 },
  { paletteMember = 155, charMember = 38, cellMember = 39, animMember = 40 },
  { paletteMember = 156, charMember = 41, cellMember = 42, animMember = 43 },
  { paletteMember = 157, charMember = 44, cellMember = 45, animMember = 46 },
  { paletteMember = 158, charMember = 47, cellMember = 48, animMember = 49 },
  { paletteMember = 159, charMember = 50, cellMember = 51, animMember = 52 },
  { paletteMember = 160, charMember = 53, cellMember = 54, animMember = 55 },
  { paletteMember = 161, charMember = 56, cellMember = 57, animMember = 58 },
  { paletteMember = 162, charMember = 59, cellMember = 60, animMember = 61 },
  { paletteMember = 163, charMember = 62, cellMember = 63, animMember = 64 },
  { paletteMember = 164, charMember = 65, cellMember = 66, animMember = 67 },
  { paletteMember = 165, charMember = 68, cellMember = 69, animMember = 70 },
  { paletteMember = 166, charMember = 71, cellMember = 72, animMember = 73 },
  { paletteMember = 167, charMember = 74, cellMember = 75, animMember = 76 },
  { paletteMember = 168, charMember = 77, cellMember = 78, animMember = 79 },
  { paletteMember = 169, charMember = 80, cellMember = 81, animMember = 82 },
  { paletteMember = 170, charMember = 83, cellMember = 84, animMember = 85 },
  { paletteMember = 171, charMember = 86, cellMember = 87, animMember = 88 },
  { paletteMember = 172, charMember = 89, cellMember = 90, animMember = 91 },
  { paletteMember = 173, charMember = 92, cellMember = 93, animMember = 94 },
  { paletteMember = 174, charMember = 95, cellMember = 96, animMember = 97 },
  { paletteMember = 175, charMember = 98, cellMember = 99, animMember = 100 },
  { paletteMember = 176, charMember = 101, cellMember = 102, animMember = 103 },
  { paletteMember = 177, charMember = 104, cellMember = 105, animMember = 106 },
  { paletteMember = 178, charMember = 107, cellMember = 108, animMember = 109 },
  { paletteMember = 179, charMember = 110, cellMember = 111, animMember = 112 },
  { paletteMember = 180, charMember = 113, cellMember = 114, animMember = 115 },
  { paletteMember = 181, charMember = 116, cellMember = 117, animMember = 118 },
  { paletteMember = 182, charMember = 119, cellMember = 120, animMember = 121 },
  { paletteMember = 183, charMember = 122, cellMember = 123, animMember = 124 },
  { paletteMember = 184, charMember = 125, cellMember = 126, animMember = 127 },
  { paletteMember = 185, charMember = 128, cellMember = 129, animMember = 130 },
  { paletteMember = 186, charMember = 131, cellMember = 132, animMember = 133 },
  { paletteMember = 187, charMember = 134, cellMember = 135, animMember = 136 },
  { paletteMember = 188, charMember = 137, cellMember = 138, animMember = 139 },
  { paletteMember = 189, charMember = 140, cellMember = 141, animMember = 142 },
  { paletteMember = 190, charMember = 143, cellMember = 144, animMember = 145 },
  { paletteMember = 191, charMember = 146, cellMember = 147, animMember = 148 },
}

EndingSources.CUTSCENES = {
  {
    uniqueSprites = 4,
    totalSprites = 4,
    spriteIds = { 0, 1, 2, 3 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 50 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 50 },
      { spriteIdx = 2, animSeq = 2, x = 128, y = 96, activateTime = 50 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 50 },
    },
  },
  {
    uniqueSprites = 2,
    totalSprites = 2,
    spriteIds = { 3, 4 },
    params = {
      { spriteIdx = 0, animSeq = 3, x = 128, y = 96, activateTime = 333 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 333 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 4,
    spriteIds = { 5, 6, 7, 8 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 700 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 700 },
      { spriteIdx = 2, animSeq = 2, x = 128, y = 96, activateTime = 700 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 700 },
    },
  },
  {
    uniqueSprites = 6,
    totalSprites = 6,
    spriteIds = { 0, 1, 2, 3, 5, 6 },
    params = {
      { spriteIdx = 0, animSeq = 3, x = 128, y = 96, activateTime = 890 },
      { spriteIdx = 1, animSeq = 3, x = 128, y = 96, activateTime = 890 },
      { spriteIdx = 2, animSeq = 3, x = 128, y = 96, activateTime = 890 },
      { spriteIdx = 3, animSeq = 4, x = 128, y = 96, activateTime = 890 },
      { spriteIdx = 4, animSeq = 3, x = 128, y = 96, activateTime = 890 },
      { spriteIdx = 5, animSeq = 3, x = 128, y = 96, activateTime = 890 },
    },
  },
  {
    uniqueSprites = 3,
    totalSprites = 3,
    spriteIds = { 5, 7, 9 },
    params = {
      { spriteIdx = 0, animSeq = 4, x = 128, y = 96, activateTime = 900 },
      { spriteIdx = 1, animSeq = 3, x = 128, y = 96, activateTime = 900 },
      { spriteIdx = 2, animSeq = 2, x = 128, y = 96, activateTime = 900 },
    },
  },
  {
    uniqueSprites = 5,
    totalSprites = 14,
    spriteIds = { 10, 11, 12, 13, 14, 0 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 1230 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 1230 },
      { spriteIdx = 2, animSeq = 4, x = 90, y = 10, activateTime = 1260 },
      { spriteIdx = 2, animSeq = 3, x = 60, y = 15, activateTime = 1260 },
      { spriteIdx = 2, animSeq = 4, x = 80, y = 20, activateTime = 1260 },
      { spriteIdx = 2, animSeq = 4, x = 75, y = 25, activateTime = 1260 },
      { spriteIdx = 2, animSeq = 4, x = 95, y = 30, activateTime = 1280 },
      { spriteIdx = 2, animSeq = 2, x = 70, y = 35, activateTime = 1260 },
      { spriteIdx = 2, animSeq = 3, x = 100, y = 40, activateTime = 1280 },
      { spriteIdx = 2, animSeq = 3, x = 65, y = 45, activateTime = 1280 },
      { spriteIdx = 2, animSeq = 5, x = 90, y = 50, activateTime = 1350 },
      { spriteIdx = 2, animSeq = 4, x = 85, y = 55, activateTime = 1280 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 1240 },
      { spriteIdx = 4, animSeq = 2, x = 128, y = 96, activateTime = 1240 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 4,
    spriteIds = { 3, 16, 4, 15 },
    params = {
      { spriteIdx = 0, animSeq = 5, x = 128, y = 96, activateTime = 1550 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 1550 },
      { spriteIdx = 2, animSeq = 3, x = 128, y = 96, activateTime = 1550 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 1550 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 4,
    spriteIds = { 15, 17, 18, 19 },
    params = {
      { spriteIdx = 0, animSeq = 3, x = 128, y = 96, activateTime = 1800 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 1800 },
      { spriteIdx = 2, animSeq = 2, x = 128, y = 96, activateTime = 1800 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 1800 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 13,
    spriteIds = { 24, 25, 26, 27 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 2, x = 116, y = 80, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 2, x = 142, y = 85, activateTime = 2203 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 2, animSeq = 1, x = 128, y = 96, activateTime = 2200 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 2200 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 12,
    spriteIds = { 20, 21, 22, 23 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 2650 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 2650 },
      { spriteIdx = 2, animSeq = 3, x = 120, y = 80, activateTime = 2651 },
      { spriteIdx = 2, animSeq = 2, x = 126, y = 90, activateTime = 2652 },
      { spriteIdx = 2, animSeq = 3, x = 130, y = 72, activateTime = 2653 },
      { spriteIdx = 2, animSeq = 2, x = 110, y = 90, activateTime = 2654 },
      { spriteIdx = 2, animSeq = 3, x = 140, y = 100, activateTime = 2655 },
      { spriteIdx = 2, animSeq = 2, x = 125, y = 110, activateTime = 2656 },
      { spriteIdx = 2, animSeq = 3, x = 135, y = 72, activateTime = 2657 },
      { spriteIdx = 2, animSeq = 2, x = 114, y = 60, activateTime = 2658 },
      { spriteIdx = 2, animSeq = 3, x = 110, y = 80, activateTime = 2659 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 2650 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 4,
    spriteIds = { 28, 30, 29, 33 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 3060 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 3060 },
      { spriteIdx = 2, animSeq = 2, x = 126, y = 96, activateTime = 3060 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 3060 },
    },
  },
  {
    uniqueSprites = 5,
    totalSprites = 9,
    spriteIds = { 34, 35, 36, 37, 32, 0 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 110, activateTime = 3359 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 110, activateTime = 3340 },
      { spriteIdx = 2, animSeq = 2, x = 128, y = 110, activateTime = 3378 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 110, activateTime = 3397 },
      { spriteIdx = 4, animSeq = 2, x = 128, y = 110, activateTime = 3416 },
      { spriteIdx = 4, animSeq = 3, x = 128, y = 110, activateTime = 3435 },
      { spriteIdx = 4, animSeq = 2, x = 128, y = 110, activateTime = 3454 },
      { spriteIdx = 4, animSeq = 3, x = 128, y = 110, activateTime = 3473 },
      { spriteIdx = 4, animSeq = 4, x = 128, y = 110, activateTime = 3650 },
    },
  },
  {
    uniqueSprites = 6,
    totalSprites = 6,
    spriteIds = { 37, 36, 5, 29, 35, 34 },
    params = {
      { spriteIdx = 0, animSeq = 3, x = 128, y = 125, activateTime = 3760 },
      { spriteIdx = 1, animSeq = 3, x = 128, y = 100, activateTime = 3740 },
      { spriteIdx = 2, animSeq = 5, x = 128, y = 96, activateTime = 3810 },
      { spriteIdx = 3, animSeq = 3, x = 128, y = 96, activateTime = 3800 },
      { spriteIdx = 4, animSeq = 3, x = 128, y = 70, activateTime = 3730 },
      { spriteIdx = 5, animSeq = 3, x = 128, y = 45, activateTime = 3750 },
    },
  },
  {
    uniqueSprites = 4,
    totalSprites = 4,
    spriteIds = { 38, 39, 40, 41 },
    params = {
      { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 3935 },
      { spriteIdx = 1, animSeq = 2, x = 128, y = 96, activateTime = 3975 },
      { spriteIdx = 2, animSeq = 2, x = 128, y = 96, activateTime = 4015 },
      { spriteIdx = 3, animSeq = 2, x = 128, y = 96, activateTime = 4055 },
    },
  },
  {
    uniqueSprites = 3,
    totalSprites = 3,
    spriteIds = { 5, 29, 30 },
    params = {
      { spriteIdx = 0, animSeq = 6, x = 128, y = 96, activateTime = 4300 },
      { spriteIdx = 1, animSeq = 4, x = 128, y = 96, activateTime = 4300 },
      { spriteIdx = 2, animSeq = 4, x = 128, y = 96, activateTime = 4300 },
    },
  },
  {
    uniqueSprites = 2,
    totalSprites = 2,
    spriteIds = { 5, 6 },
    params = {
      { spriteIdx = 0, animSeq = 7, x = 128, y = 96, activateTime = 4570 },
      { spriteIdx = 1, animSeq = 4, x = 128, y = 96, activateTime = 4570 },
    },
  },
}

EndingSources.REGISTRATION_ARCHIVE = { symbol = "NARC_a_1_0_1", path = "a/1/0/1" }

EndingSources.REGISTRATION_SPRITE_ARCHIVE = { symbol = "NARC_a_0_0_8", path = "a/0/0/8" }

EndingSources.REGISTRATION_ANIM_ARCHIVE = { symbol = "NARC_a_1_8_0", path = "a/1/8/0" }

EndingSources.REGISTRATION_TRAINER_ARCHIVE = { symbol = "NARC_a_0_5_8", path = "a/0/5/8" }

EndingSources.REGISTRATION_INDIV_SCREENS = { 0, 1, 2 }

EndingSources.REGISTRATION_INDIV_CHAR = 3

EndingSources.REGISTRATION_INDIV_PALETTE = 4

EndingSources.REGISTRATION_WHOLE_SCREENS = { 5, 6 }

EndingSources.REGISTRATION_WHOLE_CHAR = 7

EndingSources.REGISTRATION_WHOLE_PALETTE = 8

EndingSources.REGISTRATION_TWINKLE = { charMember = 16, cellMember = 17, animMember = 18, paletteMember = 19 }

EndingSources.REGISTRATION_SHADOW = { charMember = 76, cellMember = 77, animMember = 78, paletteMember = 75 }

EndingSources.TRAINER_CHAR_OFFSET = 0

EndingSources.TRAINER_PALETTE_OFFSET = 1

EndingSources.TRAINER_MEMBERS_PER_CLASS = 5

EndingSources.TRAINER_ETHAN_CLASS = 0

EndingSources.TRAINER_LYRA_CLASS = 1

EndingSources.SPOTLIGHT_COLORS = {
  { 31, 31, 12 },
  { 31, 31, 16 },
  { 31, 28, 8 },
  { 31, 31, 12 },
  { 31, 31, 16 },
  { 31, 28, 8 },
  { 31, 31, 12 },
  { 31, 31, 12 },
}

EndingSources.CONFETTI_COLORS = {
  { 16, 28, 21 },
  { 31, 16, 29 },
  { 8, 8, 31 },
  { 6, 31, 31 },
  { 31, 31, 0 },
  { 9, 31, 0 },
  { 31, 18, 0 },
  { 22, 0, 31 },
}

EndingSources.DANCE_SEQS_BY_SCENE = { 6, 1, 2, 4, 3, 5 }

EndingSources.CLOUD_SEQ = 7

EndingSources.SHOWCASE_BACKGROUND_ARCHIVE = "NARC_a_0_9_7"

EndingSources.SHOWCASE_CURSOR_GROUP = { charMember = 6, cellMember = 7, animMember = 8, paletteMember = 9 }

EndingSources.SHOWCASE_ICON_SMALL = { charMember = 10, cellMember = 11, animMember = 12 }

EndingSources.SHOWCASE_ICON_LARGE = { charMember = 13, cellMember = 14, animMember = 15 }

-- Registration overworld-sprite cell/anim banks (the char members are
-- replaced per mon by follower-model texture frames).
EndingSources.REGISTRATION_OW_SMALL = { charMember = 9, cellMember = 10, animMember = 11, paletteMember = 15 }

EndingSources.REGISTRATION_OW_LARGE = { charMember = 12, cellMember = 13, animMember = 14, paletteMember = 15 }

-- Follower-model texture source: NSBTX members over the param index,
-- plus the tp_param archive whose byte 1 at the species offset member
-- carries the large-model flag.
EndingSources.MMODEL_ARCHIVE = "NARC_data_mmodel_mmodel"

EndingSources.MMODEL_MEMBER_BASE = 0x129

EndingSources.TP_PARAM_ARCHIVE = "NARC_fielddata_tsurepoke_tp_param"

EndingSources.SCENE_TRANSITION_TIMINGS = { 890, 1780, 2615, 3030, 4295 }

EndingSources.BG2_SCREEN_MEMBERS = { 0x07, 0x11, 0x09, 0x0F, 0x0D, 0x0B }

EndingSources.BG3_SCREEN_MEMBERS = { 0x08, 0x12, 0x0A, 0x10, 0x0E, 0x0C }

EndingSources.BG_CHAR_MEMBER = 5

EndingSources.BG_PALETTE_MEMBER = 4

EndingSources.THE_END_CHAR_MEMBER = 6

EndingSources.THE_END_SCREEN_MEMBER = 19

EndingSources.PAGE_TIMINGS = {
  { startTime = 0, duration = 105 },
  { startTime = 110, duration = 105 },
  { startTime = 220, duration = 105 },
  { startTime = 330, duration = 105 },
  { startTime = 440, duration = 105 },
  { startTime = 550, duration = 105 },
  { startTime = 660, duration = 115 },
  { startTime = 779, duration = 109 },
  { startTime = 894, duration = 115 },
  { startTime = 1012, duration = 109 },
  { startTime = 1125, duration = 102 },
  { startTime = 1232, duration = 102 },
  { startTime = 1339, duration = 110 },
  { startTime = 1454, duration = 105 },
  { startTime = 1565, duration = 105 },
  { startTime = 1676, duration = 100 },
  { startTime = 1787, duration = 105 },
  { startTime = 1898, duration = 105 },
  { startTime = 2009, duration = 105 },
  { startTime = 2120, duration = 120 },
  { startTime = 2245, duration = 120 },
  { startTime = 2370, duration = 120 },
  { startTime = 2495, duration = 110 },
  { startTime = 2620, duration = 125 },
  { startTime = 2750, duration = 110 },
  { startTime = 2865, duration = 160 },
  { startTime = 3035, duration = 100 },
  { startTime = 3140, duration = 100 },
  { startTime = 3245, duration = 125 },
  { startTime = 3375, duration = 100 },
  { startTime = 3480, duration = 115 },
  { startTime = 3598, duration = 115 },
  { startTime = 3716, duration = 115 },
  { startTime = 3834, duration = 115 },
  { startTime = 3952, duration = 115 },
  { startTime = 4070, duration = 115 },
  { startTime = 4188, duration = 105 },
  { startTime = 4300, duration = 110 },
  { startTime = 4415, duration = 110 },
  { startTime = 4530, duration = 127 },
  { startTime = 4660, duration = 107 },
  { startTime = 4770, duration = 107 },
  { startTime = 4880, duration = 107 },
}

EndingSources.CREDIT_LINES = {
  { page = 0, x = 0, y = 70, message = 0 },
  { page = 1, x = 20, y = 80, message = 3 },
  { page = 1, x = 40, y = 96, message = 4 },
  { page = 2, x = 20, y = 20, message = 5 },
  { page = 2, x = 40, y = 36, message = 6 },
  { page = 2, x = 20, y = 60, message = 7 },
  { page = 2, x = 40, y = 76, message = 8 },
  { page = 2, x = 20, y = 100, message = 9 },
  { page = 2, x = 40, y = 116, message = 10 },
  { page = 2, x = 20, y = 140, message = 11 },
  { page = 2, x = 40, y = 156, message = 12 },
  { page = 3, x = 20, y = 40, message = 13 },
  { page = 3, x = 40, y = 56, message = 14 },
  { page = 3, x = 40, y = 72, message = 15 },
  { page = 3, x = 40, y = 88, message = 16 },
  { page = 3, x = 40, y = 104, message = 17 },
  { page = 3, x = 40, y = 120, message = 18 },
  { page = 3, x = 40, y = 136, message = 19 },
  { page = 4, x = 20, y = 32, message = 20 },
  { page = 4, x = 20, y = 48, message = 21 },
  { page = 4, x = 20, y = 64, message = 22 },
  { page = 4, x = 40, y = 80, message = 23 },
  { page = 4, x = 40, y = 96, message = 24 },
  { page = 4, x = 40, y = 112, message = 25 },
  { page = 4, x = 40, y = 128, message = 26 },
  { page = 4, x = 40, y = 144, message = 27 },
  { page = 5, x = 40, y = 32, message = 28 },
  { page = 5, x = 40, y = 48, message = 29 },
  { page = 5, x = 40, y = 64, message = 30 },
  { page = 5, x = 40, y = 80, message = 31 },
  { page = 5, x = 40, y = 96, message = 32 },
  { page = 5, x = 40, y = 112, message = 33 },
  { page = 5, x = 40, y = 128, message = 34 },
  { page = 5, x = 40, y = 144, message = 35 },
  { page = 6, x = 20, y = 24, message = 36 },
  { page = 6, x = 40, y = 40, message = 37 },
  { page = 6, x = 40, y = 56, message = 38 },
  { page = 6, x = 40, y = 72, message = 39 },
  { page = 6, x = 40, y = 88, message = 40 },
  { page = 6, x = 40, y = 104, message = 41 },
  { page = 6, x = 40, y = 120, message = 42 },
  { page = 6, x = 40, y = 136, message = 43 },
  { page = 6, x = 40, y = 152, message = 44 },
  { page = 7, x = 20, y = 8, message = 45 },
  { page = 7, x = 40, y = 24, message = 46 },
  { page = 7, x = 40, y = 40, message = 47 },
  { page = 7, x = 40, y = 56, message = 48 },
  { page = 7, x = 40, y = 72, message = 49 },
  { page = 7, x = 20, y = 96, message = 50 },
  { page = 7, x = 40, y = 112, message = 51 },
  { page = 7, x = 40, y = 128, message = 52 },
  { page = 7, x = 20, y = 152, message = 53 },
  { page = 7, x = 40, y = 168, message = 54 },
  { page = 8, x = 20, y = 48, message = 55 },
  { page = 8, x = 40, y = 64, message = 56 },
  { page = 8, x = 40, y = 80, message = 57 },
  { page = 8, x = 40, y = 96, message = 58 },
  { page = 8, x = 40, y = 112, message = 59 },
  { page = 8, x = 40, y = 128, message = 60 },
  { page = 9, x = 40, y = 40, message = 61 },
  { page = 9, x = 40, y = 56, message = 62 },
  { page = 9, x = 40, y = 72, message = 63 },
  { page = 9, x = 40, y = 88, message = 64 },
  { page = 9, x = 40, y = 104, message = 65 },
  { page = 9, x = 40, y = 120, message = 66 },
  { page = 9, x = 40, y = 136, message = 67 },
  { page = 10, x = 20, y = 64, message = 68 },
  { page = 10, x = 40, y = 80, message = 69 },
  { page = 10, x = 40, y = 96, message = 70 },
  { page = 10, x = 40, y = 112, message = 71 },
  { page = 11, x = 20, y = 64, message = 72 },
  { page = 11, x = 40, y = 80, message = 73 },
  { page = 11, x = 40, y = 96, message = 74 },
  { page = 11, x = 40, y = 112, message = 75 },
  { page = 12, x = 20, y = 72, message = 76 },
  { page = 12, x = 40, y = 88, message = 77 },
  { page = 12, x = 40, y = 104, message = 78 },
  { page = 13, x = 20, y = 48, message = 79 },
  { page = 13, x = 40, y = 64, message = 80 },
  { page = 13, x = 40, y = 80, message = 81 },
  { page = 13, x = 40, y = 96, message = 82 },
  { page = 13, x = 40, y = 112, message = 83 },
  { page = 13, x = 40, y = 128, message = 84 },
  { page = 14, x = 20, y = 56, message = 85 },
  { page = 14, x = 40, y = 72, message = 86 },
  { page = 14, x = 40, y = 88, message = 87 },
  { page = 14, x = 40, y = 104, message = 88 },
  { page = 14, x = 40, y = 120, message = 89 },
  { page = 15, x = 20, y = 40, message = 90 },
  { page = 15, x = 40, y = 56, message = 91 },
  { page = 15, x = 40, y = 72, message = 92 },
  { page = 15, x = 40, y = 88, message = 93 },
  { page = 15, x = 40, y = 104, message = 94 },
  { page = 15, x = 40, y = 120, message = 95 },
  { page = 15, x = 40, y = 136, message = 96 },
  { page = 16, x = 40, y = 40, message = 97 },
  { page = 16, x = 40, y = 56, message = 98 },
  { page = 16, x = 40, y = 72, message = 99 },
  { page = 16, x = 40, y = 88, message = 100 },
  { page = 16, x = 40, y = 104, message = 101 },
  { page = 16, x = 40, y = 120, message = 102 },
  { page = 16, x = 40, y = 136, message = 103 },
  { page = 17, x = 40, y = 40, message = 104 },
  { page = 17, x = 40, y = 56, message = 105 },
  { page = 17, x = 40, y = 72, message = 106 },
  { page = 17, x = 40, y = 88, message = 107 },
  { page = 17, x = 40, y = 104, message = 108 },
  { page = 17, x = 40, y = 120, message = 109 },
  { page = 17, x = 40, y = 136, message = 110 },
  { page = 18, x = 20, y = 80, message = 111 },
  { page = 18, x = 40, y = 96, message = 112 },
  { page = 19, x = 20, y = 72, message = 113 },
  { page = 19, x = 40, y = 88, message = 114 },
  { page = 19, x = 40, y = 104, message = 115 },
  { page = 20, x = 20, y = 36, message = 116 },
  { page = 20, x = 40, y = 52, message = 117 },
  { page = 20, x = 40, y = 68, message = 118 },
  { page = 20, x = 20, y = 92, message = 119 },
  { page = 20, x = 40, y = 108, message = 120 },
  { page = 20, x = 40, y = 124, message = 121 },
  { page = 20, x = 40, y = 140, message = 122 },
  { page = 21, x = 20, y = 64, message = 123 },
  { page = 21, x = 40, y = 80, message = 124 },
  { page = 21, x = 40, y = 96, message = 125 },
  { page = 21, x = 40, y = 112, message = 126 },
  { page = 22, x = 20, y = 64, message = 127 },
  { page = 22, x = 40, y = 80, message = 128 },
  { page = 22, x = 40, y = 96, message = 129 },
  { page = 22, x = 40, y = 112, message = 130 },
  { page = 23, x = 20, y = 48, message = 131 },
  { page = 23, x = 40, y = 64, message = 132 },
  { page = 23, x = 40, y = 80, message = 133 },
  { page = 23, x = 40, y = 96, message = 134 },
  { page = 23, x = 40, y = 112, message = 135 },
  { page = 23, x = 40, y = 128, message = 136 },
  { page = 24, x = 40, y = 48, message = 137 },
  { page = 24, x = 40, y = 64, message = 138 },
  { page = 24, x = 40, y = 80, message = 139 },
  { page = 24, x = 40, y = 96, message = 140 },
  { page = 24, x = 40, y = 112, message = 141 },
  { page = 24, x = 40, y = 128, message = 142 },
  { page = 25, x = 20, y = 64, message = 143 },
  { page = 25, x = 40, y = 80, message = 144 },
  { page = 25, x = 40, y = 96, message = 145 },
  { page = 25, x = 40, y = 112, message = 146 },
  { page = 26, x = 20, y = 16, message = 147 },
  { page = 26, x = 40, y = 32, message = 148 },
  { page = 26, x = 40, y = 48, message = 149 },
  { page = 26, x = 40, y = 64, message = 150 },
  { page = 26, x = 40, y = 80, message = 151 },
  { page = 26, x = 40, y = 96, message = 152 },
  { page = 26, x = 40, y = 112, message = 153 },
  { page = 26, x = 40, y = 128, message = 154 },
  { page = 26, x = 40, y = 144, message = 155 },
  { page = 26, x = 40, y = 160, message = 156 },
  { page = 27, x = 20, y = 60, message = 157 },
  { page = 27, x = 20, y = 84, message = 158 },
  { page = 27, x = 40, y = 100, message = 159 },
  { page = 27, x = 40, y = 116, message = 160 },
  { page = 28, x = 20, y = 80, message = 161 },
  { page = 28, x = 40, y = 96, message = 162 },
  { page = 29, x = 20, y = 24, message = 163 },
  { page = 29, x = 40, y = 40, message = 164 },
  { page = 29, x = 40, y = 56, message = 165 },
  { page = 29, x = 40, y = 72, message = 166 },
  { page = 29, x = 40, y = 88, message = 167 },
  { page = 29, x = 40, y = 104, message = 168 },
  { page = 29, x = 40, y = 120, message = 169 },
  { page = 29, x = 40, y = 136, message = 170 },
  { page = 29, x = 40, y = 152, message = 171 },
  { page = 30, x = 20, y = 20, message = 172 },
  { page = 30, x = 40, y = 36, message = 173 },
  { page = 30, x = 20, y = 60, message = 174 },
  { page = 30, x = 40, y = 76, message = 175 },
  { page = 30, x = 20, y = 100, message = 176 },
  { page = 30, x = 40, y = 116, message = 177 },
  { page = 30, x = 20, y = 140, message = 178 },
  { page = 30, x = 40, y = 156, message = 179 },
  { page = 31, x = 20, y = 12, message = 180 },
  { page = 31, x = 40, y = 28, message = 181 },
  { page = 31, x = 40, y = 44, message = 182 },
  { page = 31, x = 40, y = 60, message = 183 },
  { page = 31, x = 40, y = 76, message = 184 },
  { page = 31, x = 40, y = 92, message = 185 },
  { page = 31, x = 40, y = 108, message = 186 },
  { page = 31, x = 40, y = 124, message = 187 },
  { page = 31, x = 20, y = 148, message = 188 },
  { page = 31, x = 40, y = 164, message = 189 },
  { page = 32, x = 20, y = 16, message = 190 },
  { page = 32, x = 40, y = 32, message = 191 },
  { page = 32, x = 40, y = 48, message = 192 },
  { page = 32, x = 40, y = 64, message = 193 },
  { page = 32, x = 40, y = 80, message = 194 },
  { page = 32, x = 40, y = 96, message = 195 },
  { page = 32, x = 40, y = 112, message = 196 },
  { page = 32, x = 40, y = 128, message = 197 },
  { page = 32, x = 40, y = 144, message = 198 },
  { page = 32, x = 40, y = 160, message = 199 },
  { page = 33, x = 40, y = 16, message = 200 },
  { page = 33, x = 40, y = 32, message = 201 },
  { page = 33, x = 40, y = 48, message = 202 },
  { page = 33, x = 40, y = 64, message = 203 },
  { page = 33, x = 40, y = 80, message = 204 },
  { page = 33, x = 40, y = 96, message = 205 },
  { page = 33, x = 40, y = 112, message = 206 },
  { page = 33, x = 40, y = 128, message = 207 },
  { page = 33, x = 40, y = 144, message = 208 },
  { page = 33, x = 40, y = 160, message = 209 },
  { page = 34, x = 40, y = 16, message = 210 },
  { page = 34, x = 40, y = 32, message = 211 },
  { page = 34, x = 40, y = 48, message = 212 },
  { page = 34, x = 40, y = 64, message = 213 },
  { page = 34, x = 40, y = 80, message = 214 },
  { page = 34, x = 40, y = 96, message = 215 },
  { page = 34, x = 40, y = 112, message = 216 },
  { page = 34, x = 40, y = 128, message = 217 },
  { page = 34, x = 40, y = 144, message = 218 },
  { page = 34, x = 40, y = 160, message = 219 },
  { page = 35, x = 40, y = 40, message = 220 },
  { page = 35, x = 40, y = 56, message = 221 },
  { page = 35, x = 40, y = 72, message = 222 },
  { page = 35, x = 40, y = 88, message = 223 },
  { page = 35, x = 40, y = 104, message = 224 },
  { page = 35, x = 40, y = 120, message = 225 },
  { page = 35, x = 40, y = 136, message = 226 },
  { page = 36, x = 20, y = 56, message = 227 },
  { page = 36, x = 40, y = 72, message = 228 },
  { page = 36, x = 40, y = 88, message = 229 },
  { page = 36, x = 40, y = 104, message = 230 },
  { page = 36, x = 40, y = 120, message = 231 },
  { page = 37, x = 20, y = 56, message = 232 },
  { page = 37, x = 40, y = 72, message = 233 },
  { page = 37, x = 40, y = 88, message = 234 },
  { page = 37, x = 40, y = 104, message = 235 },
  { page = 37, x = 40, y = 120, message = 236 },
  { page = 38, x = 20, y = 56, message = 237 },
  { page = 38, x = 40, y = 72, message = 238 },
  { page = 38, x = 40, y = 88, message = 239 },
  { page = 38, x = 40, y = 104, message = 240 },
  { page = 38, x = 40, y = 120, message = 241 },
  { page = 39, x = 20, y = 56, message = 242 },
  { page = 39, x = 40, y = 72, message = 243 },
  { page = 39, x = 40, y = 88, message = 244 },
  { page = 39, x = 40, y = 104, message = 245 },
  { page = 39, x = 40, y = 120, message = 246 },
  { page = 40, x = 20, y = 80, message = 247 },
  { page = 40, x = 40, y = 96, message = 248 },
  { page = 41, x = 20, y = 80, message = 249 },
  { page = 41, x = 40, y = 96, message = 250 },
  { page = 42, x = 20, y = 80, message = 251 },
  { page = 42, x = 40, y = 96, message = 252 },
}

-- The bundle's message-bank dependency facts, in hash order:
-- registration, showcase, credits, then the drawn-alongside
-- banks (save-status window 40, species/move names 237/750,
-- month abbrev 239). Identifiers only; no bank content is read.
EndingSources.MESSAGE_BANK_DEPENDENCIES = { 180, 181, 440, 40, 237, 750, 239 }

-- Player-gender char/palette donors: sprite slot 5 (player)
-- uses slot 7's file ids for female players, slot 7 (friend)
-- uses slot 6's (LoadCutsceneSpriteGfx).
EndingSources.FEMALE_VARIANT_DONOR = { [5] = 7, [7] = 5 }

-- The (spriteId, seqNo) pairs the cutscene table references,
-- ascending, matching the oracle's per-sprite realization set.
---@return table[] pairs each { spriteId = integer, seqNo = integer }
function EndingSources.referencedSequences()
  local bySprite = {}
  for _, cutscene in ipairs(EndingSources.CUTSCENES) do
    for _, param in ipairs(cutscene.params) do
      local spriteId = cutscene.spriteIds[param.spriteIdx + 1]
      assert(type(spriteId) == "number", "a cutscene param names its sprite")
      bySprite[spriteId] = bySprite[spriteId] or {}
      bySprite[spriteId][param.animSeq] = true
    end
  end
  local result = {}
  for spriteId = 0, #EndingSources.CUTSCENE_SPRITE_FILE_IDS - 1 do
    local seqSet = bySprite[spriteId]
    if seqSet ~= nil then
      local seqNos = {}
      for seqNo in pairs(seqSet) do
        seqNos[#seqNos + 1] = seqNo
      end
      table.sort(seqNos)
      for _, seqNo in ipairs(seqNos) do
        result[#result + 1] = { spriteId = spriteId, seqNo = seqNo }
      end
    end
  end
  return result
end

-- Picture-height fact chunking (the pokemon-care precedent): one fact
-- per (species, form, gender) at facing 0, in oracle iteration order.
EndingSources.HEIGHT_CHUNK = 128

---@return table[] entries each { role, speciesKey, form, gender, symbol, memberId }
function EndingSources.heightEntries()
  local entries = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil and speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        for _, gender in ipairs({ "male", "female" }) do
          local symbol, memberId = MonSources.pictureHeightIds(speciesId, gender, 0, form)
          entries[#entries + 1] = {
            role = "h" .. tostring(#entries),
            speciesKey = speciesKey,
            form = form,
            gender = gender,
            symbol = symbol,
            memberId = memberId,
          }
        end
      end
    end
  end
  return entries
end

-- The mon-track selections: every catalog species except the egg and
-- none pseudo-keys, keyed by species key at its metadata record index
-- (the summary.pictures precedent).
---@return table[] selections each { key, species }
function EndingSources.monSelections()
  local selections = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil and speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      selections[#selections + 1] =
        { key = speciesKey, species = assert(MonSources.speciesId(speciesKey), "catalog species resolve") }
    end
  end
  return selections
end

-- Follower-texture fact chunking (the picture-height precedent): one
-- entry per (species, form, gender) in mon-track iteration order.
EndingSources.FOLLOWER_CHUNK = 32

---@return table[] entries each { key, species, form, gender, modelMember, paramMember }
function EndingSources.followerEntries()
  local entries = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil and speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      local offset = assert(
        MonSources.followerModelOffset(speciesId),
        "a species has no follower model: " .. speciesKey
      )
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        for _, gender in ipairs({ "male", "female" }) do
          local paramIndex = assert(
            MonSources.followerParamIndex(speciesId, form, gender == "female"),
            "a species has no follower model: " .. speciesKey
          )
          entries[#entries + 1] = {
            key = speciesKey,
            species = speciesId,
            form = form,
            gender = gender,
            modelMember = EndingSources.MMODEL_MEMBER_BASE + paramIndex,
            paramMember = offset,
          }
        end
      end
    end
  end
  return entries
end

-- Every ending leaf name, in recipe construction order. The dance
-- leaves cover sequences 0..7 (the cloud sequence is 7); cutscene
-- leaves cover exactly the referenced (sprite, sequence) pairs plus
-- the female char/palette variants at donor sprites 5 and 7.
---@return string[] names
function EndingSources.leafNames()
  local names = {}
  local function add(name)
    names[#names + 1] = name
  end
  for sceneIndex = 1, #EndingSources.BG2_SCREEN_MEMBERS do
    add("ending.credits-bg-" .. sceneIndex .. "-lower")
    add("ending.credits-bg-" .. sceneIndex .. "-upper")
  end
  add("ending.the-end")
  add("ending.showcase-main")
  add("ending.showcase-sub")
  for index = 1, #EndingSources.REGISTRATION_INDIV_SCREENS do
    add("ending.reg-indiv-" .. index)
  end
  for index = 1, #EndingSources.REGISTRATION_WHOLE_SCREENS do
    add("ending.reg-whole-" .. index)
  end
  for seqNo = 0, 7 do
    add("ending.dance-" .. seqNo)
  end
  for _, pair in ipairs(EndingSources.referencedSequences()) do
    add("ending.cutscene-" .. pair.spriteId .. "-" .. pair.seqNo)
    if EndingSources.FEMALE_VARIANT_DONOR[pair.spriteId] ~= nil then
      add("ending.cutscene-" .. pair.spriteId .. "-" .. pair.seqNo .. "-female")
    end
  end
  add("ending.twinkle")
  add("ending.twinkle-shadow")
  add("ending.player-ethan")
  add("ending.player-lyra")
  add("ending.shadow")
  for seqNo = 0, 4 do
    add("ending.showcase-cursor-" .. seqNo)
  end
  add("ending.mon-tracks")
  local chunkCount = math.ceil(#EndingSources.heightEntries() / EndingSources.HEIGHT_CHUNK)
  for chunk = 0, chunkCount - 1 do
    add("ending.heights-" .. chunk)
  end
  local followerChunkCount = math.ceil(#EndingSources.followerEntries() / EndingSources.FOLLOWER_CHUNK)
  for chunk = 0, followerChunkCount - 1 do
    add("ending.follower-textures-" .. chunk)
  end
  return names
end

return EndingSources
