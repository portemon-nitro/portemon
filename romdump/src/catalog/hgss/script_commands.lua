return {
  version = "hgss-script-command-catalog-v1",
  byOpcode = {
    [0] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Nop",
      widths = {},
    },
    [1] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Dummy",
      widths = {},
    },
    [2] = {
      classification = "stop",
      name = "ScrCmd_End",
      widths = {},
    },
    [3] = {
      classification = "native_wait",
      name = "ScrCmd_Wait",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [4] = {
      name = "ScrCmd_LoadByte",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [5] = {
      name = "ScrCmd_LoadWord",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [6] = {
      name = "ScrCmd_LoadByteFromAddr",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [7] = {
      name = "ScrCmd_WriteByteToAddr",
      widths = {
        [1] = 4,
        [2] = 1,
      },
    },
    [8] = {
      name = "ScrCmd_SetPtrByte",
      widths = {
        [1] = 4,
        [2] = 1,
      },
    },
    [9] = {
      name = "ScrCmd_CopyLocal",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [10] = {
      name = "ScrCmd_CopyByte",
      widths = {
        [1] = 4,
        [2] = 4,
      },
    },
    [11] = {
      name = "ScrCmd_CompareLocalToLocal",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [12] = {
      name = "ScrCmd_CompareLocalToValue",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [13] = {
      name = "ScrCmd_CompareLocalToAddr",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [14] = {
      name = "ScrCmd_CompareAddrToLocal",
      widths = {
        [1] = 4,
        [2] = 1,
      },
    },
    [15] = {
      name = "ScrCmd_CompareAddrToValue",
      widths = {
        [1] = 4,
        [2] = 1,
      },
    },
    [16] = {
      name = "ScrCmd_CompareAddrToAddr",
      widths = {
        [1] = 4,
        [2] = 4,
      },
    },
    [17] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CompareVarToValue",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [18] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CompareVarToVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [19] = {
      name = "ScrCmd_RunScript",
      widths = {
        [1] = 2,
      },
    },
    [20] = {
      classification = "native_wait",
      name = "ScrCmd_CallStd",
      widths = {
        [1] = 2,
      },
    },
    [21] = {
      classification = "continue_same_tick",
      name = "ScrCmd_RestartCurrentScript",
      widths = {},
    },
    [22] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GoTo",
      widths = {
        [1] = 4,
      },
    },
    [23] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ObjectGoTo",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [24] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BGGoTo",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [25] = {
      classification = "continue_same_tick",
      name = "ScrCmd_DirectionGoTo",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [26] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Call",
      widths = {
        [1] = 4,
      },
    },
    [27] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Return",
      widths = {},
    },
    [28] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GoToIf",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [29] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CallIf",
      widths = {
        [1] = 1,
        [2] = 4,
      },
    },
    [30] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetFlag",
      widths = {
        [1] = 2,
      },
    },
    [31] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ClearFlag",
      widths = {
        [1] = 2,
      },
    },
    [32] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckFlag",
      widths = {
        [1] = 2,
      },
    },
    [33] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetFlagVar",
      widths = {
        [1] = 2,
      },
    },
    [34] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ClearFlagVar",
      widths = {
        [1] = 2,
      },
    },
    [35] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckFlagVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [36] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetTrainerFlag",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [37] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ClearTrainerFlag",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [38] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckTrainerFlag",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [39] = {
      classification = "continue_same_tick",
      name = "ScrCmd_AddVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [40] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SubVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [41] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [42] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CopyVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [43] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetOrCopyVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [44] = {
      classification = "continue_same_tick",
      name = "ScrCmd_NonNPCMsg",
      widths = {
        [1] = 1,
      },
    },
    [45] = {
      classification = "native_wait",
      name = "ScrCmd_NPCMsg",
      widths = {
        [1] = 1,
      },
    },
    [46] = {
      classification = "continue_same_tick",
      name = "ScrCmd_NonNPCMsgVar",
      widths = {
        [1] = 2,
      },
    },
    [47] = {
      classification = "native_wait",
      name = "ScrCmd_NPCMsgVar",
      widths = {
        [1] = 2,
      },
    },
    [48] = {
      name = "ScrCmd_NPCMsgAutoScrollInLink",
      widths = {
        [1] = 1,
      },
    },
    [49] = {
      classification = "native_wait",
      name = "ScrCmd_WaitABPress",
      widths = {},
    },
    [50] = {
      classification = "native_wait",
      name = "ScrCmd_WaitButton",
      widths = {},
    },
    [51] = {
      classification = "native_wait",
      name = "ScrCmd_WaitButtonOrDpad",
      widths = {},
    },
    [52] = {
      classification = "continue_same_tick",
      name = "ScrCmd_OpenMsg",
      widths = {},
    },
    [53] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CloseMsg",
      widths = {},
    },
    [54] = {
      classification = "continue_same_tick",
      name = "ScrCmd_HoldMsg",
      widths = {},
    },
    [55] = {
      classification = "yield_next_tick",
      name = "ScrCmd_DirectionSignpost",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 2,
        [4] = 2,
      },
    },
    [56] = {
      classification = "yield_next_tick",
      name = "ScrCmd_SetSignpostMap",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [57] = {
      classification = "yield_next_tick",
      name = "ScrCmd_SetSignpostAction",
      widths = {
        [1] = 1,
      },
    },
    [58] = {
      classification = "native_wait",
      name = "ScrCmd_WaitSignpostAction",
      widths = {},
    },
    [59] = {
      classification = "native_wait",
      name = "ScrCmd_TrainerTips",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [60] = {
      classification = "native_wait",
      name = "ScrCmd_WaitSignpost",
      widths = {
        [1] = 2,
      },
    },
    [61] = {
      classification = "stop",
      name = "ScrCmd_ReopenStartMenuOnEnd",
      widths = {},
    },
    [62] = {
      name = "ScrCmd_ScrollMsgBg",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 1,
        [6] = 1,
      },
    },
    [63] = {
      classification = "native_wait",
      name = "ScrCmd_YesNo",
      widths = {
        [1] = 2,
      },
    },
    [64] = {
      classification = "yield_next_tick",
      name = "ScrCmd_MultichoiceInitStdGmm",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
      },
    },
    [65] = {
      classification = "yield_next_tick",
      name = "ScrCmd_MultichoiceInit",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
      },
    },
    [66] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MultichoiceItemAdd",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [67] = {
      classification = "native_wait",
      name = "ScrCmd_MultichoiceExec",
      widths = {},
    },
    [68] = {
      name = "ScrCmd_ScriptListMenuInitStdGmm",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
      },
    },
    [69] = {
      name = "ScrCmd_ScriptListMenuInit",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
      },
    },
    [70] = {
      name = "ScrCmd_ScriptListMenuItemAdd",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [71] = {
      name = "ScrCmd_ScriptListMenuExec",
      widths = {},
    },
    [72] = {
      name = "ScrCmd_MultichoiceGridExec",
      widths = {
        [1] = 1,
      },
    },
    [73] = {
      classification = "continue_same_tick",
      name = "ScrCmd_PlaySE",
      widths = {
        [1] = 2,
      },
    },
    [74] = {
      classification = "continue_same_tick",
      name = "ScrCmd_StopSE",
      widths = {
        [1] = 2,
      },
    },
    [75] = {
      classification = "native_wait",
      name = "ScrCmd_WaitSE",
      widths = {
        [1] = 2,
      },
    },
    [76] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PlayCry",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [77] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_WaitCry",
      widths = {},
    },
    [78] = {
      classification = "continue_same_tick",
      name = "ScrCmd_PlayFanfare",
      widths = {
        [1] = 2,
      },
    },
    [79] = {
      classification = "native_wait",
      name = "ScrCmd_WaitFanfare",
      widths = {},
    },
    [80] = {
      classification = "continue_same_tick",
      name = "ScrCmd_PlayBGM",
      widths = {
        [1] = 2,
      },
    },
    [81] = {
      classification = "continue_same_tick",
      name = "ScrCmd_StopBGM",
      widths = {
        [1] = 2,
      },
    },
    [82] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ResetBGM",
      widths = {},
    },
    [83] = {
      name = "ScrCmd_SetBGMOverride",
      widths = {
        [1] = 2,
      },
    },
    [84] = {
      classification = "native_wait",
      name = "ScrCmd_FadeOutBGM",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [85] = {
      classification = "native_wait",
      name = "ScrCmd_FadeInBGM",
      widths = {
        [1] = 2,
      },
    },
    [86] = {
      name = "ScrCmd_SetSoundPlayerPause",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [87] = {
      classification = "continue_same_tick",
      name = "ScrCmd_TempBGM",
      widths = {
        [1] = 2,
      },
    },
    [88] = {
      name = "ScrCmd_SetBGMDisabled",
      widths = {
        [1] = 1,
      },
    },
    [89] = {
      name = "ScrCmd_ChatotHasCry",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "Chatot recording needs the Chatot application",
      widths = {
        [1] = 2,
      },
    },
    [90] = {
      name = "ScrCmd_ChatotStartRecording",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "Chatot recording needs the Chatot application",
      widths = {
        [1] = 2,
      },
    },
    [91] = {
      name = "ScrCmd_ChatotStopRecording",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "Chatot recording needs the Chatot application",
      widths = {},
    },
    [92] = {
      name = "ScrCmd_ChatotSaveRecording",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "Chatot recording needs the Chatot application",
      widths = {},
    },
    [93] = {
      name = "ScrCmd_SetSoundScene63",
      widths = {},
    },
    [94] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ApplyMovement",
      widths = {
        [1] = 2,
        [2] = 4,
      },
    },
    [95] = {
      classification = "native_wait",
      name = "ScrCmd_WaitMovement",
      widths = {},
    },
    [96] = {
      classification = "yield_next_tick",
      name = "ScrCmd_LockAll",
      widths = {},
    },
    [97] = {
      classification = "yield_next_tick",
      name = "ScrCmd_ReleaseAll",
      widths = {},
    },
    [98] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Lock",
      widths = {
        [1] = 2,
      },
    },
    [99] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Release",
      widths = {
        [1] = 2,
      },
    },
    [100] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ShowPerson",
      widths = {
        [1] = 2,
      },
    },
    [101] = {
      classification = "continue_same_tick",
      name = "ScrCmd_HidePerson",
      widths = {
        [1] = 2,
      },
    },
    [102] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_CreateCameraTarget",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [103] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_RemoveCameraTarget",
      widths = {},
    },
    [104] = {
      classification = "continue_same_tick",
      name = "ScrCmd_FacePlayer",
      widths = {},
    },
    [105] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetPlayerCoords",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [106] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetPersonCoords",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [107] = {
      name = "ScrCmd_OffsetPlayerAndCamera",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [108] = {
      name = "ScrCmd_SetObjectKeep",
      widths = {
        [1] = 2,
        [2] = 1,
      },
    },
    [109] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ChangeObjectMovement",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [110] = {
      classification = "continue_same_tick",
      name = "ScrCmd_AddMoney",
      widths = {
        [1] = 4,
      },
    },
    [111] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SubMoneyImmediate",
      widths = {
        [1] = 4,
      },
    },
    [112] = {
      classification = "continue_same_tick",
      name = "ScrCmd_HasEnoughMoneyImmediate",
      widths = {
        [1] = 2,
        [2] = 4,
      },
    },
    [113] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ShowMoneyBox",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [114] = {
      classification = "continue_same_tick",
      name = "ScrCmd_HideMoneyBox",
      widths = {},
    },
    [115] = {
      classification = "continue_same_tick",
      name = "ScrCmd_UpdateMoneyBox",
      widths = {},
    },
    [116] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_ShowPointsBox",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [117] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_HidePointsBox",
      widths = {},
    },
    [118] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_UpdatePointsBox",
      widths = {
        [1] = 1,
      },
    },
    [119] = {
      name = "ScrCmd_GetCoinAmount",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [120] = {
      name = "ScrCmd_GiveCoins",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [121] = {
      name = "ScrCmd_TakeCoins",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [122] = {
      name = "ScrCmd_GiveAthletePoints",
      classification = "continue_same_tick",
      feature = "points",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [123] = {
      name = "ScrCmd_TakeAthletePoints",
      classification = "continue_same_tick",
      feature = "points",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [124] = {
      name = "ScrCmd_CheckAthletePoints",
      classification = "continue_same_tick",
      feature = "points",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [125] = {
      name = "ScrCmd_GiveItem",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [126] = {
      name = "ScrCmd_TakeItem",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [127] = {
      name = "ScrCmd_HasSpaceForItem",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [128] = {
      name = "ScrCmd_HasItem",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [129] = {
      name = "ScrCmd_ItemIsTMOrHM",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [130] = {
      name = "ScrCmd_GetItemPocket",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [131] = {
      name = "ScrCmd_SetStarterChoice",
      feature = "starter",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [132] = {
      classification = "native_wait",
      name = "ScrCmd_GenderMsgBox",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [133] = {
      name = "ScrCmd_GetSealQuantity",
      disposition = "deferred",
      deferredReason = "seal",
      deferredNote = "seal inventory needs the seal case system",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [134] = {
      name = "ScrCmd_GiveOrTakeSeal",
      disposition = "deferred",
      deferredReason = "seal",
      deferredNote = "seal inventory needs the seal case system",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [135] = {
      name = "ScrCmd_GiveRandomSeal",
      disposition = "deferred",
      deferredReason = "seal",
      deferredNote = "seal inventory needs the seal case system",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [136] = {
      name = "ScrCmd_GetPartyMonUnownLetter",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [137] = {
      name = "ScrCmd_GiveMon",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
        [6] = 2,
      },
    },
    [138] = {
      name = "ScrCmd_GiveEgg",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [139] = {
      name = "ScrCmd_SetMonMove",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [140] = {
      name = "ScrCmd_MonHasMove",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [141] = {
      name = "ScrCmd_GetPartySlotWithMove",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [142] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetPhoneBookRematch",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [143] = {
      classification = "native_wait",
      name = "ScrCmd_NameRival",
      widths = {
        [1] = 2,
      },
    },
    [144] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetFriendSprite",
      widths = {
        [1] = 2,
      },
    },
    [145] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_RegisterPokegearCard",
      widths = {
        [1] = 1,
      },
    },
    [146] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_RegisterGearNumber",
      widths = {
        [1] = 2,
      },
    },
    [147] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_CheckRegisteredPhoneNumber",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [148] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetPhoneCallTrigger",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [149] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "UnsetPhoneCallTrigger",
      widths = {
        [1] = 1,
      },
    },
    [150] = {
      name = "ScrCmd_RestoreOverworld",
      widths = {},
      classification = "continue_same_tick",
      feature = "pc",
      disposition = "supported",
    },
    [151] = {
      name = "ScrCmd_StartPalPadRegistration",
      widths = {},
    },
    [152] = {
      name = "ScrCmd_OpenWifiClub",
      widths = {},
    },
    [153] = {
      name = "ScrCmd_FashionAppGetEntryIndex",
      widths = {
        [1] = 2,
      },
    },
    [154] = {
      name = "ScrCmd_OpenDressUp",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [155] = {
      name = "ScrCmd_OpenAccessoryPortrait",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [156] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_OpenBallCapsuleEditor",
      widths = {},
    },
    [157] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_TownMap",
      widths = {},
    },
    [158] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_OpenPCBox",
      widths = {
        [1] = 1,
      },
    },
    [159] = {
      name = "ScrCmd_OpenDrawingSession",
      widths = {},
    },
    [160] = {
      name = "ScrCmd_OpenLinkTrainerCard",
      widths = {},
    },
    [161] = {
      name = "ScrCmd_OpenWirelessTrade",
      widths = {},
    },
    [162] = {
      name = "ScrCmd_OpenRecordMixing",
      widths = {},
    },
    [163] = {
      feature = "field",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_HOFCredits",
      widths = {
        [1] = 2,
      },
    },
    [164] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_OpenHallOfFameShowcase",
      widths = {},
    },
    [165] = {
      name = "ScrCmd_OpenGts",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [166] = {
      name = "ScrCmd_OpenWifiClubWithResult",
      widths = {
        [1] = 2,
      },
    },
    [167] = {
      name = "ScrCmd_ChooseStarter",
      feature = "starter",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [168] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetTrainerPathToPlayer",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [169] = {
      classification = "yield_next_tick",
      disposition = "supported",
      name = "ScrCmd_TrainerStepTowardsPlayer",
      feature = "battle",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [170] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetTrainerEyeType",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [171] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetEyeTrainerNum",
      feature = "battle",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [172] = {
      name = "ScrCmd_NamePlayer",
      widths = {
        [1] = 2,
      },
    },
    [173] = {
      classification = "native_wait",
      name = "ScrCmd_NicknameInput",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [174] = {
      classification = "continue_same_tick",
      name = "ScrCmd_FadeScreen",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [175] = {
      classification = "native_wait",
      name = "ScrCmd_WaitFade",
      widths = {},
    },
    [176] = {
      classification = "native_wait",
      name = "ScrCmd_Warp",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [177] = {
      name = "ScrCmd_RockClimb",
      widths = {
        [1] = 2,
      },
    },
    [178] = {
      name = "ScrCmd_Surf",
      widths = {
        [1] = 2,
      },
    },
    [179] = {
      name = "ScrCmd_Waterfall",
      widths = {
        [1] = 2,
      },
    },
    [180] = {
      name = "ScrCmd_FlyWarp",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [181] = {
      name = "ScrCmd_FlashEffect",
      widths = {},
    },
    [182] = {
      name = "ScrCmd_Whirlpool",
      widths = {
        [1] = 2,
      },
    },
    [183] = {
      name = "ScrCmd_PlayFieldMoveCutIn",
      widths = {
        [1] = 2,
      },
    },
    [184] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PlayerOnBikeCheck",
      widths = {
        [1] = 2,
      },
    },
    [185] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PlayerOnBikeSet",
      widths = {
        [1] = 1,
      },
    },
    [186] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetBikeStateLock",
      widths = {
        [1] = 1,
      },
    },
    [187] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetPlayerState",
      widths = {
        [1] = 2,
      },
    },
    [188] = {
      name = "ScrCmd_SetAvatarBits",
      widths = {
        [1] = 2,
      },
    },
    [189] = {
      name = "ScrCmd_UpdateAvatarState",
      widths = {},
    },
    [190] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferPlayersName",
      widths = {
        [1] = 1,
      },
    },
    [191] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferRivalsName",
      widths = {
        [1] = 1,
      },
    },
    [192] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferFriendsName",
      widths = {
        [1] = 1,
      },
    },
    [193] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferMonSpeciesName",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [194] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferItemName",
      feature = "items",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [195] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferPocketName",
      feature = "items",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [196] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferTMHMMoveName",
      feature = "items",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [197] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferMoveName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [198] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferInt",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [199] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferPartyMonNick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [200] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_BufferTrainerClassName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [201] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_BufferPlayerUnionAvatarClassName",
      widths = {
        [1] = 1,
      },
    },
    [202] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferSpeciesName",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
        [4] = 1,
      },
    },
    [203] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferStarterSpeciesName",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [204] = {
      name = "ScrCmd_BufferDPPtRivalStarterSpeciesName",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "starter application needs the cross-generation starter-name buffers",
      widths = {
        [1] = 1,
      },
    },
    [205] = {
      name = "ScrCmd_BufferDPPtFriendStarterSpeciesName",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "starter application needs the cross-generation starter-name buffers",
      widths = {
        [1] = 1,
      },
    },
    [206] = {
      name = "ScrCmd_GetStarterChoice",
      feature = "starter",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [207] = {
      name = "ScrCmd_BufferDecorationName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [208] = {
      name = "ScrCmd_Dummy208",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [209] = {
      name = "ScrCmd_Dummy209",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [210] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferMapSecName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [211] = {
      name = "ScrCmd_GetSwarmMapAndSpecies",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [212] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetTrainerNum",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [213] = {
      name = "ScrCmd_TrainerBattle",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 1,
        [4] = 1,
      },
    },
    [214] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_TrainerMessage",
      feature = "battle",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [215] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetTrainerMsgParams",
      feature = "battle",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [216] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetRematchMsgParams",
      feature = "battle",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [217] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_TrainerIsDoubleBattle",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [218] = {
      classification = "yield_next_tick",
      disposition = "supported",
      name = "ScrCmd_EncounterMusic",
      feature = "battle",
      widths = {
        [1] = 2,
      },
    },
    [219] = {
      name = "ScrCmd_WhiteOut",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [220] = {
      classification = "yield_next_tick",
      name = "ScrCmd_CheckBattleWon",
      feature = "battle",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [221] = {
      name = "ScrCmd_StaticWildWonOrCaughtCheck",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 1,
      },
    },
    [222] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PartyCheckForDouble",
      feature = "mons",
      widths = {
        [1] = 2,
      },
    },
    [223] = {
      name = "ScrCmd_TrainerBattleWithTrainer1",
      widths = {},
    },
    [224] = {
      name = "ScrCmd_SetLastInteractedTrainerFlag",
      widths = {},
    },
    [225] = {
      name = "ScrCmd_GoToIfTrainerDefeated",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "trainer defeat branches need the trainer flag owner",
      widths = {
        [1] = 4,
      },
    },
    [226] = {
      name = "ScrCmd_CommClubJoin",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [227] = {
      name = "ScrCmd_CommClubHost",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [228] = {
      name = "ScrCmd_Dummy228",
      widths = {
        [1] = 2,
      },
    },
    [229] = {
      name = "ScrCmd_Dummy229",
      widths = {
        [1] = 2,
      },
    },
    [230] = {
      name = "ScrCmd_LinkBattle",
      widths = {},
    },
    [231] = {
      name = "ScrCmd_Dummy231",
      widths = {},
    },
    [232] = {
      name = "ScrCmd_ConditionalLinkSyncStart",
      widths = {
        [1] = 2,
      },
    },
    [233] = {
      name = "ScrCmd_ConditionalLinkSyncWait",
      widths = {
        [1] = 2,
      },
    },
    [234] = {
      name = "ScrCmd_ConditionalLinkSyncCreate",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [235] = {
      name = "ScrCmd_ConditionalLinkSyncDestroy",
      widths = {
        [1] = 2,
      },
    },
    [236] = {
      name = "ScrCmd_SetVarZero",
      widths = {
        [1] = 2,
      },
    },
    [237] = {
      name = "ScrCmd_BeginTextAutoScroll",
      widths = {},
    },
    [238] = {
      name = "ScrCmd_PartyHasPokerus",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [239] = {
      name = "ScrCmd_MonGetGender",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [240] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetDynamicWarp",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [241] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetDynamicWarpFloorNo",
      widths = {
        [1] = 2,
      },
    },
    [242] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ElevatorCurFloorBox",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 2,
        [4] = 2,
      },
    },
    [243] = {
      name = "ScrCmd_CountJohtoDexSeen",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [244] = {
      name = "ScrCmd_CountJohtoDexOwned",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [245] = {
      name = "ScrCmd_CountNationalDexSeen",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [246] = {
      name = "ScrCmd_CountNationalDexOwned",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [247] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Dummy247",
      disposition = "supported",
      widths = {},
    },
    [248] = {
      name = "ScrCmd_GetDexEvalResult",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [249] = {
      classification = "native_wait",
      name = "ScrCmd_RocketTrapBattle",
      feature = "battle",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [250] = {
      name = "ScrCmd_StartFirstBattle",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [251] = {
      name = "ScrCmd_CatchingTutorial",
      widths = {},
    },
    [252] = {
      name = "ScrCmd_OpenTrainerCardSignature",
      widths = {},
    },
    [253] = {
      name = "ScrCmd_GetSaveFileState",
      widths = {
        [1] = 2,
      },
    },
    [254] = {
      name = "ScrCmd_SaveGameNormal",
      widths = {
        [1] = 2,
      },
    },
    [255] = {
      name = "ScrCmd_FashionEntryIsSaved",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [256] = {
      name = "ScrCmd_FashionEntrySetMailWord",
      disposition = "supported",
      classification = "yield_next_tick",
      widths = {
        [1] = 2,
      },
    },
    [257] = {
      name = "ScrCmd_LinkSyncAndWait",
      widths = {
        [1] = 2,
      },
    },
    [258] = {
      name = "ScrCmd_LinkSyncClearPackets",
      widths = {},
    },
    [259] = {
      name = "ScrCmd_GetUnionRoomPartnerHometownMsg",
      widths = {
        [1] = 2,
      },
    },
    [260] = {
      name = "ScrCmd_GetUnionRoomOwnChatMsg",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [261] = {
      name = "ScrCmd_UnionRoomSetActivity",
      widths = {
        [1] = 2,
      },
    },
    [262] = {
      name = "ScrCmd_UnionRoomRefuseJoins",
      widths = {},
    },
    [263] = {
      name = "ScrCmd_UnionRoomResumeSearch",
      widths = {},
    },
    [264] = {
      name = "ScrCmd_BufferUnionRoomPartnerLanguage",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [265] = {
      name = "ScrCmd_FieldCommRegisterCommands",
      widths = {},
    },
    [266] = {
      name = "ScrCmd_UnionRoomRequestLeaveAll",
      widths = {},
    },
    [267] = {
      name = "ScrCmd_GetUnionRoomTalkMsg",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [268] = {
      name = "ScrCmd_GetUnionRoomPlayerActivity",
      widths = {
        [1] = 2,
      },
    },
    [269] = {
      name = "ScrCmd_UnionRoomWaitJoinStatus",
      widths = {
        [1] = 2,
      },
    },
    [270] = {
      name = "ScrCmd_UnionRoomRestoreObjects",
      widths = {},
    },
    [271] = {
      name = "ScrCmd_UnionRoomSendTalkResponse",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [272] = {
      name = "ScrCmd_UnionRoomWaitTalkChoice",
      widths = {
        [1] = 2,
      },
    },
    [273] = {
      name = "ScrCmd_UnionRoomWaitTalkReply",
      widths = {
        [1] = 2,
      },
    },
    [274] = {
      name = "ScrCmd_UnionRoomRequestJoinPlayer",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [275] = {
      name = "ScrCmd_MartBuy",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [276] = {
      name = "ScrCmd_SpecialMartBuy",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [277] = {
      name = "ScrCmd_DecorationMart",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [278] = {
      name = "ScrCmd_SealMart",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [279] = {
      name = "ScrCmd_OverworldWhiteOut",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [280] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetSpawn",
      widths = {
        [1] = 2,
      },
    },
    [281] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetPlayerGender",
      widths = {
        [1] = 2,
      },
    },
    [282] = {
      name = "ScrCmd_HealParty",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [283] = {
      name = "ScrCmd_CommClubExit",
      widths = {},
    },
    [284] = {
      name = "ScrCmd_CommClubStartCardExchange",
      widths = {},
    },
    [285] = {
      name = "ScrCmd_SetCommPlayerFacing",
      widths = {
        [1] = 2,
      },
    },
    [286] = {
      name = "ScrCmd_EnterUnionRoom",
      widths = {},
    },
    [287] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_BufferUnionRoomAvatarChoices",
      widths = {},
    },
    [288] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_UnionRoomAvatarIdxToTrainerClass",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [289] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetPlayerProfileAvatar",
      widths = {
        [1] = 2,
      },
    },
    [290] = {
      name = "ScrCmd_CheckPokedex",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [291] = {
      name = "ScrCmd_GivePokedex",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [292] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckRunningShoes",
      widths = {
        [1] = 2,
      },
    },
    [293] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GiveRunningShoes",
      widths = {},
    },
    [294] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckBadge",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [295] = {
      name = "ScrCmd_GiveBadge",
      widths = {
        [1] = 2,
      },
    },
    [296] = {
      name = "ScrCmd_CountBadges",
      widths = {
        [1] = 2,
      },
    },
    [297] = {
      name = "ScrCmd_CheckFlagUnk960",
      widths = {
        [1] = 2,
      },
    },
    [298] = {
      name = "ScrCmd_SetFlagUnk960",
      widths = {},
    },
    [299] = {
      name = "ScrCmd_CheckEscortMode",
      widths = {
        [1] = 2,
      },
    },
    [300] = {
      name = "ScrCmd_SetEscortMode",
      widths = {},
    },
    [301] = {
      name = "ScrCmd_ClearEscortMode",
      widths = {},
    },
    [302] = {
      name = "ScrCmd_CheckStepTakenFlag",
      widths = {
        [1] = 2,
      },
    },
    [303] = {
      name = "ScrCmd_SetStepTakenFlag",
      widths = {},
    },
    [304] = {
      name = "ScrCmd_GetStepTakenFlag",
      widths = {},
    },
    [305] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_CheckGameClearFlag",
      widths = {
        [1] = 2,
      },
    },
    [306] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_SetGameClearFlag",
      widths = {},
    },
    [307] = {
      classification = "continue_same_tick",
      name = "ScrCmd_DoorAnimationLoad",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 1,
      },
    },
    [308] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_DoorAnimationWait",
      widths = {
        [1] = 1,
      },
    },
    [309] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_DoorAnimationUnload",
      widths = {
        [1] = 1,
      },
    },
    [310] = {
      classification = "continue_same_tick",
      name = "ScrCmd_DoorAnimationOpen",
      widths = {
        [1] = 1,
      },
    },
    [311] = {
      classification = "continue_same_tick",
      name = "ScrCmd_DoorAnimationClose",
      widths = {
        [1] = 1,
      },
    },
    [312] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferDaycareMonNicks",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [313] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetDaycareState",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [314] = {
      classification = "continue_same_tick",
      name = "ScrCmd_EcruteakGymInit",
      widths = {},
    },
    [315] = {
      classification = "continue_same_tick",
      name = "ScrCmd_EcruteakGymBindCandleToTrainer",
      widths = {},
    },
    [316] = {
      classification = "continue_same_tick",
      name = "ScrCmd_EcruteakGymUnbindCandleFromTrainer",
      widths = {},
    },
    [317] = {
      classification = "native_wait",
      name = "ScrCmd_EcruteakGymExtinguishCandle",
      widths = {
        [1] = 1,
      },
    },
    [318] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CianwoodGymInit",
      widths = {},
    },
    [319] = {
      classification = "native_wait",
      name = "ScrCmd_CianwoodGymTurnWinch",
      widths = {
        [1] = 2,
      },
    },
    [320] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_VermilionGymInit",
      widths = {},
    },
    [321] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_VermilionGymLockAction",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [322] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_VermilionGymCanCheck",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [323] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_ResampleVermilionGymCans",
      widths = {},
    },
    [324] = {
      classification = "continue_same_tick",
      name = "ScrCmd_VioletGymInit",
      widths = {},
    },
    [325] = {
      classification = "native_wait",
      name = "ScrCmd_VioletGymElevator",
      widths = {},
    },
    [326] = {
      classification = "continue_same_tick",
      name = "ScrCmd_AzaleaGymInit",
      widths = {},
    },
    [327] = {
      classification = "native_wait",
      name = "ScrCmd_AzaleaGymSpinarak",
      widths = {
        [1] = 1,
      },
    },
    [328] = {
      classification = "native_wait",
      name = "ScrCmd_AzaleaGymSwitch",
      widths = {
        [1] = 1,
      },
    },
    [329] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BlackthornGymInit",
      widths = {},
    },
    [330] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_FuchsiaGymInit",
      widths = {},
    },
    [331] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_ViridianGymInit",
      widths = {},
    },
    [332] = {
      name = "ScrCmd_GetPartyCount",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [333] = {
      name = "ScrCmd_BagSelectItem",
      widths = {
        [1] = 1,
      },
    },
    [334] = {
      name = "ScrCmd_BagGetSelectedItem",
      widths = {
        [1] = 2,
      },
    },
    [335] = {
      name = "ScrCmd_BagPocketHasItems",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [336] = {
      name = "ScrCmd_BufferBerryName",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [337] = {
      name = "ScrCmd_BufferNatureName",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [338] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MovePerson",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [339] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MovePersonFacing",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [340] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetObjectMovementType",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [341] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetObjectFacing",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [342] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MoveWarp",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [343] = {
      name = "ScrCmd_MoveBGEvent",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [344] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetObjectFacingAndUpdateDraw",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [345] = {
      classification = "continue_same_tick",
      name = "ScrCmd_AddWaitingIcon",
      widths = {},
    },
    [346] = {
      classification = "continue_same_tick",
      name = "ScrCmd_RemoveWaitingIcon",
      widths = {},
    },
    [347] = {
      name = "ScrCmd_WriteScriptEnvField34",
      widths = {
        [1] = 2,
      },
    },
    [348] = {
      classification = "native_wait",
      name = "ScrCmd_WaitButtonOrDelay",
      widths = {
        [1] = 2,
      },
    },
    [349] = {
      classification = "native_wait",
      name = "ScrCmd_PartySelectUI",
      feature = "party_ui",
      disposition = "supported",
      widths = {},
    },
    [350] = {
      name = "ScrCmd_UnionRoomBattlePartySelect",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "party-selection application behavior is not implemented",
      widths = {},
    },
    [351] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetPartySelection",
      feature = "party_ui",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [352] = {
      classification = "native_wait",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_PokemonSummaryScreen",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [353] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_GetMoveSelection",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [354] = {
      name = "ScrCmd_GetPartyMonSpecies",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [355] = {
      name = "ScrCmd_PartyMonIsMine",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [356] = {
      name = "ScrCmd_PartyCountNotEgg",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [357] = {
      name = "ScrCmd_CountAliveMons",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [358] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CountAliveMonsAndPC",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [359] = {
      name = "ScrCmd_PartyCountEgg",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [360] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SubMoneyVar",
      widths = {
        [1] = 2,
      },
    },
    [361] = {
      classification = "continue_same_tick",
      name = "ScrCmd_RetrieveDaycareMon",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [362] = {
      name = "ScrCmd_GiveLoanMon",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 2,
      },
    },
    [363] = {
      name = "ScrCmd_CheckReturnLoanMon",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [364] = {
      name = "ScrCmd_ReturnLoanMon",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [365] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ResetDaycareEgg",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [366] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GiveDaycareEgg",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [367] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferDaycareWithdrawCost",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [368] = {
      classification = "continue_same_tick",
      feature = "money",
      disposition = "supported",
      name = "ScrCmd_HasEnoughMoneyVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [369] = {
      classification = "native_wait",
      name = "ScrCmd_EggHatchAnim",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [370] = {
      name = "ScrCmd_BagSelectItemNoResult",
      widths = {
        [1] = 1,
      },
    },
    [371] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferDaycareMonGrowth",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [372] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetTailDaycareMonSpeciesAndNick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [373] = {
      classification = "continue_same_tick",
      name = "ScrCmd_PutMonInDaycare",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [374] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MakeObjectVisible",
      widths = {
        [1] = 2,
      },
    },
    [375] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MakeObjectInvisible",
      widths = {
        [1] = 2,
      },
    },
    [376] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_OpenMailbox",
      widths = {},
    },
    [377] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_CountMailboxMessages",
      widths = {
        [1] = 2,
      },
    },
    [378] = {
      name = "ScrCmd_ViewRankings",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [379] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetCurrentTimeOfDay",
      widths = {
        [1] = 2,
      },
    },
    [380] = {
      classification = "continue_same_tick",
      name = "ScrCmd_Random",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [381] = {
      name = "ScrCmd_Random2",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [382] = {
      name = "ScrCmd_MonGetFriendship",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [383] = {
      name = "ScrCmd_MonAddFriendship",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [384] = {
      name = "ScrCmd_MonSubtractFriendship",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [385] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferDaycareMonStats",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [386] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetPlayerFacing",
      widths = {
        [1] = 2,
      },
    },
    [387] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetDaycareCompatibility",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [388] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckDaycareEgg",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [389] = {
      name = "ScrCmd_PlayerHasSpecies",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [390] = {
      name = "ScrCmd_SizeRecordCompare",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [391] = {
      name = "ScrCmd_SizeRecordUpdate",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [392] = {
      name = "ScrCmd_BufferMonSize",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [393] = {
      name = "ScrCmd_BufferRecordSize",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [394] = {
      classification = "native_wait",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_OpenLearnForgetMove",
      widths = {
        [1] = 2,
      },
    },
    [395] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_GetLearnForgetMoveResult",
      widths = {
        [1] = 2,
      },
    },
    [396] = {
      name = "ScrCmd_CountMonMoves",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [397] = {
      name = "ScrCmd_MonForgetMove",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [398] = {
      name = "ScrCmd_MonGetMove",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [399] = {
      name = "ScrCmd_BufferPartyMonMoveName",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [400] = {
      name = "ScrCmd_StrengthFlagAction",
      variants = {
        [1] = {
          extra = {
            [1] = 2,
          },
          when = {
            equal = 2,
          },
        },
      },
      widths = {
        [1] = 1,
      },
    },
    [401] = {
      name = "ScrCmd_FlashAction",
      variants = {
        [1] = {
          extra = {
            [1] = 2,
          },
          when = {
            equal = 2,
          },
        },
      },
      widths = {
        [1] = 1,
      },
    },
    [402] = {
      name = "ScrCmd_DefogAction",
      variants = {
        [1] = {
          extra = {
            [1] = 2,
          },
          when = {
            equal = 2,
          },
        },
      },
      widths = {
        [1] = 1,
      },
    },
    [403] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_GiveAccessory",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [404] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_CanGiveAccessory",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [405] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_HasAccessoryCount",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [406] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_GiveContestBackground",
      widths = {
        [1] = 2,
      },
    },
    [407] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_HasWallpaper",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [408] = {
      name = "ScrCmd_OpenBattleRoomResults",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [409] = {
      name = "ScrCmd_FrontierAssertCleared",
      widths = {},
    },
    [410] = {
      name = "ScrCmd_FrontierFieldSystemInit",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [411] = {
      name = "ScrCmd_FrontierFieldSystemFree",
      widths = {},
    },
    [412] = {
      name = "ScrCmd_BattleTowerAction",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [413] = {
      name = "ScrCmd_BattleTowerGetAllyMonSpeciesAndMove",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [414] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_BattleTowerClaimRecordMilestone",
      widths = {
        [1] = 2,
      },
    },
    [415] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_BattleTowerGetRecordMilestone",
      widths = {
        [1] = 2,
      },
    },
    [416] = {
      name = "ScrCmd_BattleTowerSendLinkData",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [417] = {
      name = "ScrCmd_BattleTowerCheckLinkPartner",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [418] = {
      name = "ScrCmd_GetBattleRoomLeadersRoom",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [419] = {
      name = "ScrCmd_BattleRoomHasLeaders",
      widths = {
        [1] = 2,
      },
    },
    [420] = {
      name = "ScrCmd_IncGameStat",
      widths = {
        [1] = 2,
      },
    },
    [421] = {
      name = "ScrCmd_GetGameStatHiLo",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [422] = {
      name = "ScrCmd_ModifyGameStat",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 1,
      },
    },
    [423] = {
      name = "ScrCmd_CheckJohtoDexComplete",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [424] = {
      name = "ScrCmd_CheckNationalDexComplete",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [425] = {
      name = "ScrCmd_ShowCertificate",
      widths = {
        [1] = 2,
      },
    },
    [426] = {
      name = "ScrCmd_KenyaCheck",
      classification = "continue_same_tick",
      feature = "mail",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 1,
      },
    },
    [427] = {
      name = "ScrCmd_Dummy427",
      widths = {
        [1] = 2,
      },
    },
    [428] = {
      name = "ScrCmd_MonGiveMail",
      feature = "mons",
      disposition = "deferred",
      deferredReason = "mail",
      deferredNote = "mail needs the mailbox structures and flows",
      widths = {
        [1] = 2,
      },
    },
    [429] = {
      name = "ScrCmd_CountFossils",
      feature = "fossil",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [430] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetPhoneCall",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [431] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_RunPhoneCall",
      widths = {},
    },
    [432] = {
      name = "ScrCmd_GetFossilPokemon",
      feature = "fossil",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [433] = {
      name = "ScrCmd_GetFossilMinimumAmount",
      feature = "fossil",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [434] = {
      name = "ScrCmd_PartyCountMonsAtOrBelowLevel",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [435] = {
      name = "ScrCmd_SurvivePoisoning",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "battle poison survival needs the battle application",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [436] = {
      classification = "native_wait",
      name = "ScrCmd_LeaveOverworld",
      widths = {},
    },
    [437] = {
      classification = "continue_same_tick",
      name = "ScrCmd_DebugWatch",
      widths = {
        [1] = 2,
      },
    },
    [438] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetStdMsgNaix",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [439] = {
      classification = "continue_same_tick",
      name = "ScrCmd_NonNPCMsgExtern",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [440] = {
      classification = "native_wait",
      name = "ScrCmd_MsgBoxExtern",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [441] = {
      name = "ScrCmd_NonNPCMsgEasyChat",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [442] = {
      name = "ScrCmd_MsgBoxEasyChat",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [443] = {
      name = "ScrCmd_MsgBoxFrontierOpponentIntro",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 1,
      },
    },
    [444] = {
      name = "ScrCmd_MsgBoxFrontierBannedSpecies",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
        [4] = 1,
      },
    },
    [445] = {
      name = "ScrCmd_GetPreviousMapId",
      widths = {
        [1] = 2,
      },
    },
    [446] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetCurrentMapId",
      widths = {
        [1] = 2,
      },
    },
    [447] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SafariZoneAction",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [448] = {
      name = "ScrCmd_WarpToColosseum",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [449] = {
      name = "ScrCmd_ReturnFromColosseum",
      widths = {},
    },
    [450] = {
      name = "ScrCmd_OpenGeonetGlobe",
      widths = {},
    },
    [451] = {
      name = "ScrCmd_GetLocalNetId",
      widths = {
        [1] = 2,
      },
    },
    [452] = {
      name = "ScrCmd_ShowPokemonPicWindow",
      feature = "field",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [453] = {
      name = "ScrCmd_ClosePokemonPicWindow",
      feature = "field",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [454] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetLastTalkedTrainerMovement",
      widths = {},
    },
    [455] = {
      name = "ScrCmd_NPCMsgByObjectType",
      widths = {},
    },
    [456] = {
      name = "ScrCmd_TogglePlayerAutoHeightUpdate",
      widths = {
        [1] = 1,
      },
    },
    [457] = {
      name = "ScrCmd_MonGetNature",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [458] = {
      name = "ScrCmd_GetPartySlotWithNature",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [459] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_LighthouseLightUp",
      widths = {},
    },
    [460] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_LoadPhoneDat",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [461] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetPhoneContactMsgIds",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [462] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_ClearPhoneRematchSeeking",
      widths = {
        [1] = 2,
      },
    },
    [463] = {
      name = "ScrCmd_EnableMassOutbreaks",
      widths = {},
    },
    [464] = {
      name = "ScrCmd_CreateRoamer",
      feature = "encounter",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
      },
    },
    [465] = {
      name = "ScrCmd_FriendGroupAction",
      variants = {
        [1] = {
          extra = {
            [1] = 2,
            [2] = 2,
          },
          when = {
            max = 3,
          },
        },
        [2] = {
          extra = {
            [1] = 2,
          },
          when = {
            notEqual = 6,
          },
        },
      },
      widths = {
        [1] = 2,
      },
    },
    [466] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_MonHasRelearnableMoves",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [467] = {
      classification = "native_wait",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_MoveRelearnerInit",
      widths = {
        [1] = 2,
      },
    },
    [468] = {
      classification = "native_wait",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_MoveTutorInit",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [469] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_MoveRelearnerGetResult",
      widths = {
        [1] = 2,
      },
    },
    [470] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LoadNPCTrade",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [471] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetOfferedSpecies",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [472] = {
      classification = "continue_same_tick",
      name = "ScrCmd_NPCTradeGetReqSpecies",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [473] = {
      classification = "native_wait",
      name = "ScrCmd_NPCTradeExec",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [474] = {
      classification = "continue_same_tick",
      name = "ScrCmd_NPCTradeEnd",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [475] = {
      name = "ScrCmd_Dummy475",
      widths = {},
    },
    [476] = {
      name = "ScrCmd_EnablePokedexFormDetection",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [477] = {
      name = "ScrCmd_NatDexFlagAction",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [478] = {
      name = "ScrCmd_MonGetRibbonCount",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [479] = {
      name = "ScrCmd_GetPartyRibbonCount",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [480] = {
      name = "ScrCmd_MonHasRibbon",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [481] = {
      name = "ScrCmd_GiveRibbon",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [482] = {
      name = "ScrCmd_BufferRibbonName",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [483] = {
      name = "ScrCmd_GetEVTotal",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [484] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetWeekday",
      widths = {
        [1] = 2,
      },
    },
    [485] = {
      name = "ScrCmd_StartBattleRegulationMenuTask",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "battle regulation needs the frontier rules application",
      widths = {
        [1] = 2,
      },
    },
    [486] = {
      name = "ScrCmd_Dummy",
      widths = {},
    },
    [487] = {
      classification = "native_wait",
      name = "ScrCmd_PokeCenAnim",
      widths = {
        [1] = 2,
      },
    },
    [488] = {
      classification = "native_wait",
      name = "ScrCmd_ElevatorAnim",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [489] = {
      name = "ScrCmd_MysteryGift",
      -- Only the queue framing and the waiting-gift query execute: this
      -- product distributes no Mystery Gifts, so BEGIN/END bracket nothing
      -- and HAS_GIFT answers false. The delivery variants stay unsupported.
      disposition = "partial",
      classification = "continue_same_tick",
      deferredReason = "mystery_gift",
      deferredNote = "Mystery Gift delivery needs its distribution system",
      variants = {
        [1] = {
          extra = {
            [1] = 2,
          },
          when = {
            max = 3,
            min = 1,
          },
        },
        [2] = {
          extra = {
            [1] = 2,
            [2] = 2,
          },
          when = {
            values = {
              [1] = 5,
              [2] = 6,
            },
          },
        },
      },
      widths = {
        [1] = 2,
      },
    },
    [490] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_NopVar490",
      widths = {
        [1] = 2,
      },
    },
    [491] = {
      name = "ScrCmd_Dummy491",
      widths = {
        [1] = 2,
      },
    },
    [492] = {
      name = "ScrCmd_PromptEasyChatOneWord",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [493] = {
      name = "ScrCmd_PromptEasyChat",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [494] = {
      name = "ScrCmd_BufferEasyChatWord",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [495] = {
      name = "ScrCmd_GetGameVersion",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [496] = {
      name = "ScrCmd_GetPartyLead",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [497] = {
      name = "ScrCmd_GetMonTypes",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [498] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PrimoPasswordCheck1",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [499] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PrimoPasswordCheck2",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [500] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_PCPropLoadAnimation",
      widths = {
        [1] = 1,
      },
    },
    [501] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_PCPropPowerOn",
      widths = {
        [1] = 1,
      },
    },
    [502] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_PCPropPowerOff",
      widths = {
        [1] = 1,
      },
    },
    [503] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LotoIDGet",
      widths = {
        [1] = 2,
      },
    },
    [504] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LotoIDSearch",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [505] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LotoIDSet",
      widths = {},
    },
    [506] = {
      name = "ScrCmd_BufferBoxMonNick",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [507] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CountPCEmptySpace",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [508] = {
      name = "ScrCmd_PalParkAction",
      widths = {
        [1] = 2,
      },
    },
    [509] = {
      name = "ScrCmd_MigratedPokemonIsFull",
      widths = {
        [1] = 2,
      },
    },
    [510] = {
      name = "ScrCmd_MoveMigratedPokemonToPC",
      widths = {},
    },
    [511] = {
      name = "ScrCmd_PalParkScoreGet",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [512] = {
      name = "ScrCmd_PlayerMovementSavingSet",
      widths = {},
    },
    [513] = {
      name = "ScrCmd_PlayerMovementSavingClear",
      widths = {},
    },
    [514] = {
      feature = "field",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_HallOfFameAnim",
      widths = {
        [1] = 2,
      },
    },
    [515] = {
      classification = "continue_same_tick",
      name = "ScrCmd_AddSpecialGameStat",
      widths = {
        [1] = 2,
      },
    },
    [516] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_BufferFashionName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [517] = {
      name = "ScrCmd_PartyHasSpecies",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "the retail mon command remains opaque and unimplemented",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [518] = {
      name = "ScrCmd_SetPartyDeoxysForm",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [519] = {
      name = "ScrCmd_CountPartyBurmyForms",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "the retail mon command remains opaque and unimplemented",
      widths = {
        [1] = 2,
      },
    },
    [520] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetFlagUnk975",
      widths = {},
    },
    [521] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_ClearFlagUnk975",
      widths = {},
    },
    [522] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetCurrentHour",
      widths = {
        [1] = 2,
      },
    },
    [523] = {
      name = "ScrCmd_SpinObject",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [524] = {
      name = "ScrCmd_BlinkObject",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [525] = {
      name = "ScrCmd_HasAllRegisInParty",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "the retail mon command remains opaque and unimplemented",
      widths = {
        [1] = 2,
      },
    },
    [526] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_GetRandomGivableAccessory",
      widths = {
        [1] = 2,
      },
    },
    [527] = {
      classification = "native_wait",
      name = "ScrCmd_MsgFont3",
      widths = {
        [1] = 2,
      },
    },
    [528] = {
      name = "ScrCmd_GetAgbCartridgeVersion",
      widths = {
        [1] = 2,
      },
    },
    [529] = {
      name = "ScrCmd_GetPartyLeadAlive",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [530] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MapEventKeyAction",
      widths = {
        [1] = 2,
        [2] = 1,
      },
    },
    [531] = {
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_BufferBackgroundName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [532] = {
      name = "ScrCmd_CheckCoinsImmediate",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 4,
      },
    },
    [533] = {
      name = "ScrCmd_CheckGiveCoins",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [534] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetVar4041",
      widths = {
        [1] = 2,
      },
    },
    [535] = {
      name = "ScrCmd_MonGetLevel",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [536] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_TakeFashionAccessory",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [537] = {
      name = "ScrCmd_RandomizeVar4041",
      widths = {},
    },
    [538] = {
      name = "ScrCmd_UnlockRandomTrendySaying",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [539] = {
      name = "ScrCmd_CheckVar4042AtLeast5",
      widths = {
        [1] = 2,
      },
    },
    [540] = {
      name = "ScrCmd_CheckAllTrendySayingsUnlocked",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [541] = {
      name = "ScrCmd_BufferIntEx",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 1,
        [4] = 1,
      },
    },
    [542] = {
      name = "ScrCmd_MonGetContestValue",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [543] = {
      name = "ScrCmd_CheckIsPlayerBirthday",
      widths = {
        [1] = 2,
      },
    },
    [544] = {
      name = "ScrCmd_SetSeqVolume",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [545] = {
      name = "ScrCmd_CountUnownLettersRegistered",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [546] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_CheckEventKey",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [547] = {
      name = "ScrCmd_ShowPartyMonPic",
      widths = {
        [1] = 2,
      },
    },
    [548] = {
      name = "ScrCmd_AnimateMonPic",
      widths = {},
    },
    [549] = {
      name = "ScrCmd_WaitMonPicAnim",
      widths = {
        [1] = 2,
      },
    },
    [550] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_GetHallOfFameEntryCount",
      widths = {
        [1] = 2,
      },
    },
    [551] = {
      classification = "native_wait",
      name = "ScrCmd_ChoosePartyMonForDayCare",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [552] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetDayCarePartySelection",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [553] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_RandomChance",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [554] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetBattlePoints",
      widths = {
        [1] = 2,
      },
    },
    [555] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GiveBattlePoints",
      widths = {
        [1] = 2,
      },
    },
    [556] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_TakeBattlePoints",
      widths = {
        [1] = 2,
      },
    },
    [557] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_CheckBattlePoints",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [558] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_UnionRoomAvatarIdxToSprite",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [559] = {
      name = "ScrCmd_MultichoiceAddItemVar",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [560] = {
      name = "ScrCmd_StartFieldMoveEffect",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [561] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ScreenShake",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [562] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_MultiBattle",
      feature = "battle",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 1,
      },
    },
    [563] = {
      name = "ScrCmd_WalkPersonToCoords",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [564] = {
      name = "ScrCmd_CheckHasWifiProfile",
      widths = {
        [1] = 2,
      },
    },
    [565] = {
      name = "ScrCmd_CountWifiFriends",
      widths = {
        [1] = 2,
      },
    },
    [566] = {
      classification = "native_wait",
      name = "ScrCmd_ChoosePartyMonForTrade",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [567] = {
      name = "ScrCmd_GetDPPlPrizeItemIDAndCost",
      disposition = "deferred",
      deferredReason = "prize",
      deferredNote = "game-corner prizes need the prize exchange flow",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [568] = {
      name = "ScrCmd_ItemIsPlate",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [569] = {
      name = "ScrCmd_TakeCoinsVar",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [570] = {
      name = "ScrCmd_CheckCoinsVar",
      classification = "continue_same_tick",
      feature = "coins",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [571] = {
      name = "ScrCmd_CheckEasyChatWordsMatchFixedPhrase",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [572] = {
      name = "ScrCmd_GetUniqueSealsQuantity",
      disposition = "deferred",
      deferredReason = "seal",
      deferredNote = "seal inventory needs the seal case system",
      widths = {
        [1] = 2,
      },
    },
    [573] = {
      name = "ScrCmd_SetMysteryGiftActive",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [574] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetObjectMovementType",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [575] = {
      name = "ScrCmd_CountPlayingSeq",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [576] = {
      name = "ScrCmd_GetUnionRoomPartnerHometownMsg2",
      widths = {
        [1] = 2,
      },
    },
    [577] = {
      name = "ScrCmd_CreateWirelessStatusIcon",
      widths = {},
    },
    [578] = {
      name = "ScrCmd_DestroyWirelessStatusIcon",
      widths = {},
    },
    [579] = {
      name = "ScrCmd_SyncMapObjectsToSave",
      widths = {},
    },
    [580] = {
      name = "ScrCmd_BufferSealName",
      disposition = "deferred",
      deferredReason = "seal",
      deferredNote = "seal text needs the seal case system",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [581] = {
      classification = "native_wait",
      name = "ScrCmd_LockLastTalked",
      widths = {},
    },
    [582] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetSpecialSpawnWarp",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [583] = {
      name = "ScrCmd_ClearObjectFlag18",
      widths = {
        [1] = 2,
        [2] = 1,
      },
    },
    [584] = {
      name = "ScrCmd_PartyLegalCheck",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [585] = {
      name = "ScrCmd_MultichoiceShowUnionRoom",
      widths = {},
    },
    [586] = {
      name = "ScrCmd_GetUnionRoomBattleCancel",
      widths = {
        [1] = 2,
      },
    },
    [587] = {
      name = "ScrCmd_CommClubLinkExit",
      widths = {},
    },
    [588] = {
      name = "ScrCmd_LatiCaughtCheck",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [589] = {
      name = "ScrCmd_WildBattle",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 1,
      },
    },
    [590] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetTrcardStars",
      widths = {
        [1] = 2,
      },
    },
    [591] = {
      name = "ScrCmd_SetBicycleBGMOverride",
      widths = {},
    },
    [592] = {
      name = "ScrCmd_NonNPCMsgVarAutoScroll",
      widths = {
        [1] = 2,
      },
    },
    [593] = {
      name = "ScrCmd_ShowSaveStats",
      widths = {},
    },
    [594] = {
      name = "ScrCmd_HideSaveStats",
      widths = {},
    },
    [595] = {
      name = "ScrCmd_SetWarpResetSuppressed",
      disposition = "deferred",
      deferredReason = "field_transition",
      deferredNote = "warp-reset suppression is unowned; opcode 595 stays deferred pending a source trace",
      widths = {
        [1] = 1,
      },
    },
    [596] = {
      name = "ScrCmd_FollowMonIsLarge",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [597] = {
      name = "ScrCmd_FollowMonShowEmoteBubble",
      feature = "following_mon",
      disposition = "deferred",
      deferredReason = "special_follower_event",
      deferredNote = "opcode 597 is an opaque follower neighbour off the default trail; it stays deferred pending a source trace",
      widths = {},
    },
    [598] = {
      name = "ScrCmd_SwapPlayerAndFollowMonPositions",
      feature = "following_mon",
      disposition = "deferred",
      deferredReason = "special_follower_event",
      deferredNote = "opcode 598 always carries the literal 1 and stays deferred pending a source trace",
      widths = {
        [1] = 2,
      },
    },
    [599] = {
      classification = "yield_next_tick",
      name = "ScrCmd_FollowMonHopIntoBall",
      feature = "following_mon",
      disposition = "supported",
      widths = {},
    },
    [600] = {
      classification = "native_wait",
      name = "ScrCmd_FollowMonRecall",
      feature = "following_mon",
      disposition = "supported",
      widths = {},
    },
    [601] = {
      name = "ScrCmd_FollowMonFacePlayer",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [602] = {
      name = "ScrCmd_ToggleFollowingPokemonMovement",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [603] = {
      name = "ScrCmd_WaitFollowingPokemonMovement",
      feature = "following_mon",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [604] = {
      name = "ScrCmd_FollowingPokemonMovement",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [605] = {
      name = "ScrCmd_FollowMonSetPositionNextToPlayer",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [606] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "following_mon",
      name = "ScrCmd_FollowMonReleaseNextToPlayer",
      widths = {},
    },
    [607] = {
      name = "ScrCmd_FollowMonMoveToPlayer",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [608] = {
      name = "ScrCmd_FollowMonSpawnReleaseBall",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {},
    },
    [609] = {
      name = "ScrCmd_FollowMonResetMovement",
      feature = "following_mon",
      disposition = "supported",
      classification = "yield_next_tick",
      widths = {},
    },
    [610] = {
      name = "ScrCmd_StartCameraShift",
      widths = {
        [1] = 2,
      },
    },
    [611] = {
      name = "ScrCmd_Pokeathlon",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 2,
        [4] = 2,
        [5] = 2,
        [6] = 2,
        [7] = 2,
      },
    },
    [612] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetNPCTradeUnusedFlag",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [613] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetPhoneContactRandomGiftBerry",
      widths = {
        [1] = 2,
      },
    },
    [614] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetPhoneContactGiftItem",
      widths = {
        [1] = 2,
      },
    },
    [615] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_CameronPhoto",
      widths = {
        [1] = 2,
      },
    },
    [616] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_CountSavedPhotos",
      widths = {
        [1] = 2,
      },
    },
    [617] = {
      feature = "pc",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_OpenPhotoAlbum",
      widths = {},
    },
    [618] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_PhotoAlbumIsFull",
      widths = {
        [1] = 2,
      },
    },
    [619] = {
      classification = "continue_same_tick",
      name = "ScrCmd_RocketCostumeFlagCheck",
      widths = {
        [1] = 2,
      },
    },
    [620] = {
      classification = "continue_same_tick",
      name = "ScrCmd_RocketCostumeFlagAction",
      widths = {
        [1] = 1,
      },
    },
    [621] = {
      name = "ScrCmd_PlaceStarterBallsInElmsLab",
      feature = "starter",
      classification = "continue_same_tick",
      disposition = "supported",
      widths = {},
    },
    [622] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetObjectFacing",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [623] = {
      feature = "apricorn",
      disposition = "supported",
      classification = "native_wait",
      name = "ScrCmd_AnimApricornTree",
      widths = {
        [1] = 2,
      },
    },
    [624] = {
      feature = "apricorn",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_ApricornTreeGetApricorn",
      widths = {
        [1] = 2,
      },
    },
    [625] = {
      feature = "apricorn",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_GiveApricornFromTree",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [626] = {
      feature = "apricorn",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_BufferApricornName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [627] = {
      name = "ScrCmd_LaunchFrontier",
      widths = {
        [1] = 1,
      },
    },
    [628] = {
      name = "ScrCmd_BattleFactoryResetStreak",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [629] = {
      name = "ScrCmd_RunSpinTradeFlow",
      widths = {},
    },
    [630] = {
      name = "ScrCmd_CheckUnionRoomPartnerVersionNotDummy",
      widths = {
        [1] = 2,
      },
    },
    [631] = {
      name = "ScrCmd_OpenFrontierRecords",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [632] = {
      name = "ScrCmd_CountPartyMonsOfSpecies",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [633] = {
      name = "ScrCmd_BattleHallAction",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [634] = {
      name = "ScrCmd_BattleHallCheckSpecies",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [635] = {
      name = "ScrCmd_BattleHallGetPartySelection",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [636] = {
      name = "ScrCmd_BattleHallResetStreak",
      widths = {
        [1] = 2,
      },
    },
    [637] = {
      name = "ScrCmd_BattleCastleAction",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [638] = {
      name = "ScrCmd_BattleCastleCheckTeam",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [639] = {
      name = "ScrCmd_BattleCastleGetPartySelection",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [640] = {
      name = "ScrCmd_BattleCastleResetStreak",
      widths = {
        [1] = 2,
      },
    },
    [641] = {
      name = "ScrCmd_SaveWipeExtraChunks",
      widths = {},
    },
    [642] = {
      name = "ScrCmd_CheckExtraSaveChunksExist",
      widths = {
        [1] = 2,
      },
    },
    [643] = {
      name = "ScrCmd_BattleArcadeAction",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [644] = {
      name = "ScrCmd_BattleArcadeCheckTeam",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [645] = {
      name = "ScrCmd_BattleArcadeGetPartySelection",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [646] = {
      name = "ScrCmd_BattleArcadeResetStreak",
      widths = {
        [1] = 2,
      },
    },
    [647] = {
      name = "ScrCmd_GetPartySlotWithSpecies",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [648] = {
      name = "ScrCmd_BattleHallRecordSpeciesListMenu",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [649] = {
      name = "ScrCmd_ScratchOffCard",
      widths = {},
    },
    [650] = {
      name = "ScrCmd_ScratchOffCardEnd",
      widths = {},
    },
    [651] = {
      name = "ScrCmd_GetScratchOffPrize",
      disposition = "deferred",
      deferredReason = "prize",
      deferredNote = "scratch-off prizes need the prize flow",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [652] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_GetTutorMoveListPageCount",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [653] = {
      classification = "native_wait",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_MoveTutorChooseMove",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [654] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_TutorMoveTeachInSlot",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [655] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_TutorMoveGetPrice",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [656] = {
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      name = "ScrCmd_MonCanLearnHeadbuttFromTutor",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [657] = {
      name = "ScrCmd_StatJudge",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [658] = {
      name = "ScrCmd_BufferStatName",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [659] = {
      name = "ScrCmd_SetMonForm",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [660] = {
      name = "ScrCmd_BufferTrainerName",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "trainer name buffers need the trainer text application",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [661] = {
      name = "ScrCmd_BufferIntExWord",
      widths = {
        [1] = 1,
        [2] = 4,
        [3] = 1,
        [4] = 1,
      },
    },
    [662] = {
      name = "ScrCmd_LaunchGlobalTerminal",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [663] = {
      name = "ScrCmd_LaunchWiFiPlaza",
      widths = {
        [1] = 2,
      },
    },
    [664] = {
      name = "ScrCmd_Dummy664",
      widths = {},
    },
    [665] = {
      name = "ScrCmd_FieldBGMPlay",
      widths = {
        [1] = 2,
      },
    },
    [666] = {
      name = "ScrCmd_GetCurrentBGM",
      widths = {
        [1] = 2,
      },
    },
    [667] = {
      name = "ScrCmd_CheckABHeld",
      widths = {
        [1] = 2,
      },
    },
    [668] = {
      name = "ScrCmd_BufferTypeName",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [669] = {
      name = "ScrCmd_GetItemQuantity",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [670] = {
      name = "ScrCmd_GetHiddenPowerType",
      classification = "continue_same_tick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [671] = {
      name = "ScrCmd_SetFavoriteMon",
      feature = "mons",
      disposition = "deferred",
      deferredReason = "contest_ribbon_application",
      deferredNote = "favorite-mon presentation needs the contest application",
      widths = {},
    },
    [672] = {
      name = "ScrCmd_GetFavoriteMon",
      disposition = "deferred",
      deferredReason = "contest_ribbon_application",
      deferredNote = "favorite-mon queries need the contest application",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [673] = {
      name = "ScrCmd_GetOwnedRotomForms",
      disposition = "deferred",
      deferredReason = "item_flow",
      deferredNote = "Rotom form ownership needs the appliance item application",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [674] = {
      name = "ScrCmd_CountTranformedRotomsInParty",
      feature = "mons",
      disposition = "deferred",
      deferredReason = "item_flow",
      deferredNote = "Rotom form changes need the appliance item application",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [675] = {
      name = "ScrCmd_UpdateRotomForm",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [676] = {
      name = "ScrCmd_GetPartyMonForm",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [677] = {
      name = "ScrCmd_MultichoiceShowListAtPosition",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [678] = {
      name = "ScrCmd_CreateCameraFocusObject",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [679] = {
      name = "ScrCmd_RemoveCameraFocusObject",
      widths = {},
    },
    [680] = {
      name = "ScrCmd_AddSpecialGameStat2",
      widths = {
        [1] = 2,
      },
    },
    [681] = {
      name = "ScrCmd_EditBattleGreeting",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [682] = {
      name = "ScrCmd_CheckFieldHeapFreeSize",
      widths = {
        [1] = 2,
      },
    },
    [683] = {
      name = "ScrCmd_GetStaticEncounterOutcome",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [684] = {
      name = "ScrCmd_GetWeatherType",
      widths = {
        [1] = 2,
      },
    },
    [685] = {
      name = "ScrCmd_GetPlayerXYZ",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [686] = {
      name = "ScrCmd_FatefulWildBattle",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [687] = {
      name = "ScrCmd_SetMonSeenFlag",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [688] = {
      name = "ScrCmd_GetPartySlotWithFatefulEncounter",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [689] = {
      name = "ScrCmd_CommSanitizeParty",
      feature = "mons",
      disposition = "deferred",
      deferredReason = "trade",
      deferredNote = "trade sanitizing needs the trade application and OT transfer",
      widths = {
        [1] = 2,
      },
    },
    [690] = {
      classification = "continue_same_tick",
      name = "ScrCmd_DaycareSanitizeMon",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [691] = {
      name = "ScrCmd_CheckPlazaLoginTimeElapsed",
      widths = {
        [1] = 2,
      },
    },
    [692] = {
      name = "ScrCmd_BufferBattleHallStreak",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "battle hall needs the facility application",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
        [6] = 2,
      },
    },
    [693] = {
      name = "ScrCmd_BattleHallCountUsedSpecies",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "battle hall needs the facility application",
      widths = {
        [1] = 2,
      },
    },
    [694] = {
      name = "ScrCmd_BattleHallGetTotalStreak",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "battle hall needs the facility application",
      widths = {
        [1] = 2,
      },
    },
    [695] = {
      name = "ScrCmd_MultichoiceShowListWithWidth",
      widths = {
        [1] = 2,
      },
    },
    [696] = {
      name = "ScrCmd_UpdatePartyGiratinaFormsAndCaughtFlags",
      disposition = "deferred",
      deferredReason = "party_special_application",
      deferredNote = "the retail mon command remains opaque and unimplemented",
      widths = {
        [1] = 2,
      },
    },
    [697] = {
      name = "ScrCmd_CheckBattleHallStreakIs50",
      widths = {
        [1] = 2,
      },
    },
    [698] = {
      name = "ScrCmd_FollowerPokeIsEventTrigger",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
      },
    },
    [699] = {
      name = "ScrCmd_SetOtherObjectsFlag13",
      widths = {},
    },
    [700] = {
      name = "ScrCmd_ClearOtherObjectsFlag13",
      widths = {},
    },
    [701] = {
      name = "ScrCmd_MonHasItem",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [702] = {
      name = "ScrCmd_BattleTowerSetUpMultiBattle",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "battle tower needs the facility application",
      widths = {},
    },
    [703] = {
      name = "ScrCmd_SetPlayerVolume",
      widths = {
        [1] = 2,
      },
    },
    [704] = {
      name = "ScrCmd_AddGameStat",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [705] = {
      name = "ScrCmd_AddGameStatWord",
      widths = {
        [1] = 2,
        [2] = 4,
      },
    },
    [706] = {
      feature = "pc",
      disposition = "supported",
      classification = "continue_same_tick",
      name = "ScrCmd_CheckHallOfFameSaveInvalid",
      widths = {
        [1] = 2,
      },
    },
    [707] = {
      name = "ScrCmd_CheckMonSeen",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [708] = {
      classification = "native_wait",
      name = "ScrCmd_PlayTrapEffect",
      widths = {
        [1] = 2,
      },
    },
    [709] = {
      classification = "native_wait",
      name = "ScrCmd_PlayHideoutAlarm",
      widths = {},
    },
    [710] = {
      classification = "continue_same_tick",
      name = "ScrCmd_UpdateMapPropAnimsFromFlag96B",
      widths = {},
    },
    [711] = {
      name = "ScrCmd_FollowMonInteract",
      feature = "following_mon",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [712] = {
      name = "ScrCmd_LaunchPokeathlonRecordsApp",
      widths = {
        [1] = 1,
      },
    },
    [713] = {
      classification = "yield_to_task",
      name = "ScrCmd_AlphPuzzle",
      feature = "alph",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [714] = {
      classification = "yield_to_task",
      name = "ScrCmd_OpenAlphHiddenRoom",
      feature = "alph",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [715] = {
      classification = "continue_same_tick",
      name = "ScrCmd_UpdateDaycareMonObjects",
      feature = "mons",
      disposition = "supported",
      widths = {},
    },
    [716] = {
      classification = "yield_to_task",
      name = "ScrCmd_LaunchSafariAreaCustomizer",
      feature = "safari",
      disposition = "supported",
      widths = {},
    },
    [717] = {
      classification = "yield_to_task",
      name = "ScrCmd_StartSafariDecoration",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [718] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferSafariZoneObjectName",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [719] = {
      classification = "continue_same_tick",
      name = "ScrCmd_GetFacingSafariObject",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [720] = {
      classification = "continue_same_tick",
      name = "ScrCmd_RemoveSafariObject",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [721] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckSafariObjectPlacement",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [722] = {
      name = "ScrCmd_MagnetTrainRide",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [723] = {
      name = "ScrCmd_ShipVoyage",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 2,
        [4] = 2,
        [5] = 2,
      },
    },
    [724] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "pokeathlon",
      name = "ScrCmd_GetPokeathlonStat",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [725] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "pokeathlon",
      name = "ScrCmd_AdjustPokeathlonStat11",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [726] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ProcessSoundplate",
      widths = {},
    },
    [727] = {
      name = "ScrCmd_GetFollowPokePartyIndex",
      feature = "following_mon",
      disposition = "deferred",
      deferredReason = "special_follower_event",
      deferredNote = "follower party index needs the following-mon controller",
      widths = {
        [1] = 2,
      },
    },
    [728] = {
      name = "ScrCmd_FollowMonFlash",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [729] = {
      name = "ScrCmd_FollowMonIsActive",
      feature = "following_mon",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [730] = {
      name = "ScrCmd_FollowMonIsInactiveOrVisible",
      widths = {
        [1] = 2,
      },
    },
    [731] = {
      name = "ScrCmd_FollowMonGrowAndShrink",
      widths = {},
    },
    [732] = {
      name = "ScrCmd_FollowMonAddMood",
      widths = {
        [1] = 1,
      },
    },
    [733] = {
      name = "ScrCmd_FirstAliveMonHasType",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [734] = {
      name = "ScrCmd_FollowMonJumpOnSpot",
      widths = {
        [1] = 1,
      },
    },
    [735] = {
      name = "ScrCmd_GetKurtApricornQuantity",
      disposition = "supported",
      feature = "apricorn",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [736] = {
      name = "ScrCmd_ClearKurtApricorn",
      disposition = "supported",
      feature = "apricorn",
      classification = "continue_same_tick",
      widths = {},
    },
    [737] = {
      name = "ScrCmd_GetKurtBall",
      disposition = "supported",
      feature = "apricorn",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [738] = {
      name = "ScrCmd_GetTotalApricornCount",
      disposition = "supported",
      feature = "apricorn",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [739] = {
      name = "ScrCmd_LaunchApricornBoxForKurt",
      disposition = "supported",
      feature = "apricorn",
      classification = "native_wait",
      widths = {},
    },
    [740] = {
      name = "ScrCmd_LaunchApricornBoxForJuice",
      disposition = "supported",
      feature = "apricorn",
      classification = "native_wait",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [741] = {
      name = "ScrCmd_GetApricornJuiceOffer",
      disposition = "supported",
      feature = "apricorn",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
        [4] = 2,
      },
    },
    [742] = {
      name = "ScrCmd_MonLearnsetHasMove",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [743] = {
      name = "ScrCmd_ShowPokeathlonRecords",
      widths = {
        [1] = 2,
      },
    },
    [744] = {
      name = "ScrCmd_CreatePokeathlonFriendshipRoomStatues",
      feature = "mons",
      disposition = "deferred",
      deferredReason = "contest_ribbon_application",
      deferredNote = "friendship statues need the contest application",
      widths = {},
    },
    [745] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "pokeathlon",
      name = "ScrCmd_BufferPokeathlonCourseName",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [746] = {
      name = "ScrCmd_TouchscreenMenuHide",
      widths = {},
    },
    [747] = {
      name = "ScrCmd_TouchscreenMenuShow",
      widths = {},
    },
    [748] = {
      classification = "native_wait",
      name = "ScrCmd_GetMenuChoice",
      widths = {
        [1] = 2,
      },
    },
    [749] = {
      classification = "yield_next_tick",
      name = "ScrCmd_MenuInitStdGmm",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
      },
    },
    [750] = {
      classification = "yield_next_tick",
      name = "ScrCmd_MenuInit",
      widths = {
        [1] = 1,
        [2] = 1,
        [3] = 1,
        [4] = 1,
        [5] = 2,
      },
    },
    [751] = {
      classification = "continue_same_tick",
      name = "ScrCmd_MenuItemAdd",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [752] = {
      classification = "native_wait",
      name = "ScrCmd_MenuExec",
      widths = {},
    },
    [753] = {
      classification = "yield_to_task",
      disposition = "supported",
      name = "ScrCmd_RockSmashItemCheck",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [754] = {
      classification = "yield_to_task",
      disposition = "supported",
      name = "ScrCmd_TryHeadbuttEncounter",
      widths = {
        [1] = 2,
      },
    },
    [755] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneClearBellAnimBegin",
      widths = {},
    },
    [756] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneClearBellAnimEnd",
      widths = {},
    },
    [757] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneClearBellRiseFromBag",
      widths = {},
    },
    [758] = {
      classification = "yield_next_tick",
      name = "ScrCmd_LegendCutsceneClearBellShimmer",
      widths = {
        [1] = 2,
      },
    },
    [759] = {
      classification = "yield_to_task",
      name = "ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect",
      widths = {},
    },
    [760] = {
      name = "ScrCmd_UnusedHoOhAnim",
      widths = {},
    },
    [761] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneMoveCameraTo",
      widths = {
        [1] = 2,
      },
    },
    [762] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutscenePanCameraTo",
      widths = {
        [1] = 2,
      },
    },
    [763] = {
      classification = "yield_to_task",
      name = "ScrCmd_LegendCutsceneWaitCameraPan",
      widths = {},
    },
    [764] = {
      classification = "yield_to_task",
      name = "ScrCmd_LegendCutsceneBirdFinalApproach",
      widths = {},
    },
    [765] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin",
      widths = {},
    },
    [766] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd",
      widths = {},
    },
    [767] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneLugiaArrivesEffectBegin",
      widths = {},
    },
    [768] = {
      classification = "continue_same_tick",
      name = "ScrCmd_LegendCutsceneLugiaArrivesEffectEnd",
      widths = {},
    },
    [769] = {
      classification = "yield_to_task",
      name = "ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan",
      widths = {},
    },
    [770] = {
      name = "ScrCmd_CheckSeenAllLetterUnown",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [771] = {
      name = "ScrCmd_PokeathlonDailyMart",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [772] = {
      name = "ScrCmd_PokeathlonDataCardMart",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [773] = {
      classification = "yield_to_task",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_Cinematic",
      widths = {
        [1] = 2,
      },
    },
    [774] = {
      classification = "native_wait",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_ShowLegendaryWing",
      widths = {
        [1] = 2,
      },
    },
    [775] = {
      classification = "native_wait",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_LanceFlyAway",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [776] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "mons",
      name = "ScrCmd_GiveTogepiEgg",
      widths = {},
    },
    [777] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "mons",
      name = "ScrCmd_MonIsFromTogepiEgg",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [778] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "mons",
      name = "ScrCmd_GiveSpikyEarPichu",
      widths = {},
    },
    [779] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_RadioMusicIsPlaying",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [780] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_CasinoGame",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [781] = {
      name = "ScrCmd_KenyaCheckPartyOrMailbox",
      classification = "continue_same_tick",
      feature = "mail",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [782] = {
      name = "ScrCmd_MartSell",
      feature = "mart",
      disposition = "supported",
      classification = "native_wait",
      widths = {},
    },
    [783] = {
      classification = "continue_same_tick",
      name = "ScrCmd_SetFollowMonInhibitState",
      feature = "following_mon",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [784] = {
      classification = "continue_same_tick",
      name = "ScrCmd_ScriptOverlayCmd",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
    [785] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BugContestAction",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [786] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferBugContestWinner",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [787] = {
      classification = "continue_same_tick",
      name = "ScrCmd_JudgeBugContest",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
        [3] = 2,
      },
    },
    [788] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BufferBugContestMonNick",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [789] = {
      classification = "continue_same_tick",
      name = "ScrCmd_BugContestGetTimeLeft",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 1,
      },
    },
    [790] = {
      classification = "continue_same_tick",
      name = "ScrCmd_IsBugContestantRegistered",
      feature = "mons",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [791] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckSafariZoneChallengeCompleted",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [792] = {
      classification = "continue_same_tick",
      name = "ScrCmd_UpdateSafariZoneIGT",
      feature = "safari",
      disposition = "supported",
      widths = {},
    },
    [793] = {
      name = "ScrCmd_BankTransaction",
      classification = "native_wait",
      feature = "bank",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [794] = {
      name = "ScrCmd_CheckBankBalance",
      classification = "continue_same_tick",
      feature = "bank",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 4,
      },
    },
    [795] = {
      name = "ScrCmd_ShowSavingsBox",
      classification = "continue_same_tick",
      feature = "bank",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [796] = {
      name = "ScrCmd_HideSavingsBox",
      classification = "continue_same_tick",
      feature = "bank",
      disposition = "supported",
      widths = {},
    },
    [797] = {
      name = "ScrCmd_UpdateSavingsBox",
      classification = "continue_same_tick",
      feature = "bank",
      disposition = "supported",
      widths = {},
    },
    [798] = {
      name = "ScrCmd_BufferRulesetName",
      widths = {
        [1] = 2,
      },
    },
    [799] = {
      name = "ScrCmd_BufferBattleRegulationName",
      widths = {
        [1] = 2,
      },
    },
    [800] = {
      name = "ScrCmd_SetActiveBattleRegulation",
      widths = {
        [1] = 2,
      },
    },
    [801] = {
      name = "ScrCmd_ShowBattleRegulationWindow",
      widths = {
        [1] = 2,
      },
    },
    [802] = {
      name = "ScrCmd_HideBattleRegulationWindow",
      widths = {},
    },
    [803] = {
      name = "ScrCmd_CheckPartyBattleRegulation",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [804] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetPokegearMapUnlockLevel",
      widths = {
        [1] = 1,
      },
    },
    [805] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_LoadEventSoundEffects",
      widths = {},
    },
    [806] = {
      name = "ScrCmd_ShayminRevertToLandForm",
      widths = {},
    },
    [807] = {
      name = "ScrCmd_SetTrainerHouseSprite",
      feature = "battle",
      disposition = "deferred",
      deferredReason = "battle",
      deferredNote = "trainer house needs the facility application",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [808] = {
      name = "ScrCmd_TrainerHouseBattle",
      widths = {
        [1] = 2,
      },
    },
    [809] = {
      name = "ScrCmd_ShowTrainerHouseIntroMessage",
      feature = "battle",
      disposition = "supported",
      classification = "native_wait",
      widths = {
        [1] = 2,
      },
    },
    [810] = {
      classification = "native_wait",
      disposition = "supported",
      name = "ScrCmd_CelebiTimeTravel",
      widths = {},
    },
    [811] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PeekMomGift",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [812] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_PopMomGift",
      widths = {},
    },
    [813] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_MomGiftCheck",
      widths = {
        [1] = 2,
      },
    },
    [814] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_SetFlag99A",
      widths = {},
    },
    [815] = {
      name = "ScrCmd_SetSavedBottomScreenApp",
      feature = "mart",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [816] = {
      classification = "native_wait",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_UnownCircle",
      widths = {},
    },
    [817] = {
      classification = "native_wait",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_SinjohGetEggCutscene",
      widths = {
        [1] = 1,
      },
    },
    [818] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_MystriStageGymmickInit",
      widths = {},
    },
    [819] = {
      classification = "continue_same_tick",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_SinjohFreezeAllModels",
      widths = {},
    },
    [820] = {
      classification = "native_wait",
      disposition = "supported",
      feature = "field",
      name = "ScrCmd_SinjohSetChosenLegend",
      widths = {
        [1] = 1,
      },
    },
    [821] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_GetBuenasPassword",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [822] = {
      name = "ScrCmd_CustomSafariLinkExchange",
      widths = {},
    },
    [823] = {
      name = "ScrCmd_BufferSafariLinkLeaderName",
      widths = {
        [1] = 2,
      },
    },
    [824] = {
      classification = "continue_same_tick",
      name = "ScrCmd_CheckSafariZoneLinked",
      feature = "safari",
      disposition = "supported",
      widths = {
        [1] = 2,
      },
    },
    [825] = {
      name = "ScrCmd_GetShinyLeafCount",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [826] = {
      name = "ScrCmd_TryGiveShinyLeafCrown",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [827] = {
      name = "ScrCmd_GetPartyMonForm2",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [828] = {
      name = "ScrCmd_MonAddContestValue",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
        [2] = 1,
        [3] = 2,
      },
    },
    [829] = {
      name = "ScrCmd_FollowMonIsNextToPlayer",
      widths = {
        [1] = 2,
      },
    },
    [830] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_CheckGiftAccessoriesFull",
      widths = {
        [1] = 2,
      },
    },
    [831] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_GetRandomGiftAccessory",
      widths = {
        [1] = 2,
      },
    },
    [832] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_CheckHasAllBackdrops",
      widths = {
        [1] = 2,
      },
    },
    [833] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_GetRandomMissingBackdrop",
      widths = {
        [1] = 2,
      },
    },
    [834] = {
      name = "ScrCmd_CheckPokeathlonDailyMartHasStock",
      feature = "mart",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [835] = {
      name = "ScrCmd_CountPokeathlonDataCardsBought",
      feature = "mart",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [836] = {
      name = "ScrCmd_CheckKyogreGroudonInParty",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 2,
      },
    },
    [837] = {
      name = "ScrCmd_CheckHasLinkBattleRuleset",
      widths = {
        [1] = 2,
      },
    },
    [838] = {
      name = "ScrCmd_BankOrWalletIsFull",
      classification = "continue_same_tick",
      feature = "bank",
      disposition = "supported",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [839] = {
      name = "ScrCmd_SysSetSleepFlag",
      widths = {
        [1] = 2,
      },
    },
    [840] = {
      name = "ScrCmd_GetMapPokeCenterOrLeagueType",
      widths = {
        [1] = 2,
        [2] = 2,
      },
    },
    [841] = {
      classification = "yield_next_tick",
      name = "ScrCmd_MultichoiceSetAnchorRight",
      widths = {
        [1] = 1,
      },
    },
    [842] = {
      name = "ScrCmd_MultichoiceSetAnchorBottom",
      widths = {
        [1] = 1,
      },
    },
    [843] = {
      name = "ScrCmd_BufferItemNameIndef",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [844] = {
      name = "ScrCmd_BufferItemNamePlural",
      feature = "items",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [845] = {
      name = "ScrCmd_BufferPartyMonSpeciesNameIndef",
      feature = "mons",
      disposition = "supported",
      classification = "continue_same_tick",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [846] = {
      name = "ScrCmd_BufferSpeciesNameIndef",
      widths = {
        [1] = 1,
        [2] = 2,
        [3] = 2,
        [4] = 1,
      },
    },
    [847] = {
      name = "ScrCmd_BufferDPPtFriendStarterSpeciesNameIndef",
      widths = {
        [1] = 1,
      },
    },
    [848] = {
      classification = "continue_same_tick",
      feature = "fashion",
      disposition = "supported",
      name = "ScrCmd_BufferFashionNameIndef",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [849] = {
      classification = "continue_same_tick",
      disposition = "supported",
      name = "ScrCmd_BufferTrainerClassNameIndef",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [850] = {
      name = "ScrCmd_BufferSealNamePlural",
      disposition = "deferred",
      deferredReason = "seal",
      deferredNote = "seal text needs the seal case system",
      widths = {
        [1] = 1,
        [2] = 2,
      },
    },
    [851] = {
      name = "ScrCmd_Capitalize",
      widths = {
        [1] = 1,
      },
    },
    [852] = {
      name = "ScrCmd_BufferDeptStoreFloorNo",
      widths = {
        [1] = 1,
        [2] = 1,
      },
    },
  },
  schema = 1,
}
