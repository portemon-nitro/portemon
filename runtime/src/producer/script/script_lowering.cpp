// Script lowering: decoded instructions to Lua step text via ScriptStep
// serialization for table rows and per-command lowering functions.
#include "runtime/src/producer/script/script_internal.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <cstdint>
#include <cstdio>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace portemon::runtime::producer::operation_detail {

namespace {

inline constexpr std::array<ScriptSimpleArm, 331> script_simple_arms{{
    {"ScrCmd_AddVar",
     2U,
     "add_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"amount", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_AdjustPokeathlonStat11",
     2U,
     "pokeathlon_adjust_fan_count",
     {{{"subtract", 0, ScriptOperandKind::boolean, ""},
       {"amount", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_AnimApricornTree",
     1U,
     "apricorn_tree_anim",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ApricornTreeGetApricorn",
     1U,
     "apricorn_tree_color",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_AzaleaGymSpinarak",
     1U,
     "gym_spinarak",
     {{{"selector", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_AzaleaGymSwitch",
     1U,
     "gym_switch",
     {{{"switchNumber", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_BankOrWalletIsFull",
     2U,
     "bank_overflow_check",
     {{{"action", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BankTransaction",
     2U,
     "bank_transaction",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BattleTowerClaimRecordMilestone",
     2U,
     "battle_tower_milestone_claim",
     {{{"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BattleTowerGetRecordMilestone",
     2U,
     "battle_tower_milestone_read",
     {{{"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferApricornName",
     2U,
     "apricorn_name",
     {{{"slot", 0, ScriptOperandKind::literal, ""},
       {"color", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferBugContestMonNick",
     2U,
     "bug_contest_nickname_buffer",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferBugContestWinner",
     1U,
     "bug_contest_winner_buffer",
     {{{"rank", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_BufferDaycareMonGrowth",
     2U,
     "daycare_growth",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferDaycareMonStats",
     4U,
     "daycare_mon_stats",
     {{{"nicknameBuffer", 0, ScriptOperandKind::variable, ""},
       {"levelBuffer", 1, ScriptOperandKind::variable, ""},
       {"genderBuffer", 2, ScriptOperandKind::variable, ""},
       {"slot", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferDaycareWithdrawCost",
     2U,
     "daycare_withdraw_cost",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferEasyChatWord",
     2U,
     "easy_chat_buffer",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"word", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferMonSize",
     3U,
     "buffer_mon_size",
     {{{"wholeBuffer", 0, ScriptOperandKind::variable, ""},
       {"fractionBuffer", 1, ScriptOperandKind::variable, ""},
       {"slot", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferPlayerUnionAvatarClassName",
     1U,
     "buffer_union_avatar_class",
     {{{"slot", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_BufferRecordSize",
     3U,
     "buffer_record_size",
     {{{"wholeBuffer", 0, ScriptOperandKind::variable, ""},
       {"fractionBuffer", 1, ScriptOperandKind::variable, ""},
       {"species", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferRibbonName",
     2U,
     "buffer_ribbon_name",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"ribbon", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferSafariZoneObjectName",
     2U,
     "safari_object_name_buffer",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"objectId", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferStatName",
     2U,
     "buffer_stat_name",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"stat", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferTypeName",
     2U,
     "buffer_type_name",
     {{{"buffer", 0, ScriptOperandKind::literal, ""},
       {"type", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BufferUnionRoomPartnerLanguage",
     1U,
     "union_partner_language",
     {{{"mode", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_BugContestAction",
     2U,
     "bug_contest_action",
     {{{"action", 0, ScriptOperandKind::literal, ""},
       {"weekday", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_BugContestGetTimeLeft",
     1U,
     "bug_contest_time_buffer",
     {{{"buffer", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_CameronPhoto",
     1U,
     "cameron_photo",
     {{{"photoId", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_CanGiveAccessory",
     3U,
     "can_give_accessory",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Capitalize", 1U, "buffer_capitalize", {{{"slot", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_CheckAllTrendySayingsUnlocked",
     1U,
     "easy_chat_all_trendy",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckAthletePoints",
     2U,
     "athlete_points_check",
     {{{"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckBankBalance",
     2U,
     "bank_balance_check",
     {{{"amount", 1, ScriptOperandKind::literal, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckBattlePoints",
     2U,
     "battle_points_check",
     {{{"amount", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckBattleWon",
     1U,
     "battle_result",
     {{{"context", -1, ScriptOperandKind::raw, "\"native_won\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckCoinsImmediate",
     2U,
     "coin_check",
     {{{"action", -1, ScriptOperandKind::raw, "\"balance\""},
       {"amount", 1, ScriptOperandKind::literal, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckCoinsVar",
     2U,
     "coin_check",
     {{{"action", -1, ScriptOperandKind::raw, "\"balance\""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckDaycareEgg",
     1U,
     "daycare_check_egg",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckEasyChatWordsMatchFixedPhrase",
     5U,
     "easy_chat_fixed_phrase",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"word3", 3, ScriptOperandKind::variable, ""},
       {"word4", 4, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckGameClearFlag",
     1U,
     "check_game_clear",
     {{{"flag", -1, ScriptOperandKind::raw, "\"FLAG_GAME_CLEAR\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckGiftAccessoriesFull",
     1U,
     "check_gift_accessories_full",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckGiveCoins",
     2U,
     "coin_check",
     {{{"action", -1, ScriptOperandKind::raw, "\"can_give\""},
       {"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckHallOfFameSaveInvalid",
     1U,
     "pc_hof_status",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckHasAllBackdrops",
     1U,
     "check_has_all_backdrops",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckJohtoDexComplete",
     1U,
     "pokedex_complete",
     {{{"mode", -1, ScriptOperandKind::raw, "\"johto\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckKyogreGroudonInParty",
     1U,
     "check_kyogre_groudon",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckMonSeen",
     2U,
     "has_seen_species",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckNationalDexComplete",
     1U,
     "pokedex_complete",
     {{{"mode", -1, ScriptOperandKind::raw, "\"national\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckPokeathlonDailyMartHasStock",
     1U,
     "mart_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"athlete_available\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckPokedex", 1U, "has_pokedex", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckRegisteredPhoneNumber",
     2U,
     "pokegear_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"contact_registered\""},
       {"contact", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckReturnLoanMon",
     3U,
     "check_return_loan_mon",
     {{{"tradeId", 0, ScriptOperandKind::literal, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckRunningShoes",
     1U,
     "check_running_shoes",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckSafariObjectPlacement",
     1U,
     "safari_placement_check",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckSafariZoneChallengeCompleted",
     2U,
     "safari_challenge_check",
     {{{"stage", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckSafariZoneLinked",
     1U,
     "safari_linked_check",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CheckSeenAllLetterUnown",
     1U,
     "caught_all_unown_letters",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ChoosePartyMonForDayCare",
     1U,
     "party_select",
     {{{"policy", -1, ScriptOperandKind::raw, "\"daycare_store\""},
       {"initialSlot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CianwoodGymTurnWinch",
     1U,
     "gym_winch",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ClearFlag", 1U, "clear_flag", {{{"flag", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ClearFlagVar", 1U, "clear_flag", {{{"flag", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ClearPhoneRematchSeeking",
     1U,
     "pokegear_update",
     {{{"kind", -1, ScriptOperandKind::raw, "\"clear_rematch_seeking\""},
       {"contact", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CopyVar",
     2U,
     "copy_var",
     {{{"destination", 0, ScriptOperandKind::variable, ""},
       {"source", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountAliveMons",
     2U,
     "count_alive_mons",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"excludeSlot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountAliveMonsAndPC",
     1U,
     "count_alive_mons_and_pc",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountBadges", 1U, "count_badges", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountFossils",
     1U,
     "count_fossils",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountJohtoDexOwned",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"johto\""},
       {"kind", -1, ScriptOperandKind::raw, "\"caught\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountJohtoDexSeen",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"johto\""},
       {"kind", -1, ScriptOperandKind::raw, "\"seen\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountMailboxMessages",
     1U,
     "pc_count",
     {{{"kind", -1, ScriptOperandKind::raw, "\"mailbox\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountMonMoves",
     2U,
     "count_mon_moves",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountNationalDexOwned",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"national\""},
       {"kind", -1, ScriptOperandKind::raw, "\"caught\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountNationalDexSeen",
     1U,
     "pokedex_count",
     {{{"mode", -1, ScriptOperandKind::raw, "\"national\""},
       {"kind", -1, ScriptOperandKind::raw, "\"seen\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountPCEmptySpace",
     1U,
     "pc_empty_space",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountPartyMonsOfSpecies",
     2U,
     "count_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountPokeathlonDataCardsBought",
     1U,
     "mart_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"card_prefix\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountSavedPhotos",
     1U,
     "pc_count",
     {{{"kind", -1, ScriptOperandKind::raw, "\"photos\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CountUnownLettersRegistered",
     1U,
     "caught_unown_count",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CreateCameraTarget",
     2U,
     "camera_focus_set",
     {{{"fieldX", 0, ScriptOperandKind::variable, ""},
       {"fieldZ", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_CreateRoamer", 1U, "create_roamer", {{{"slot", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_DaycareSanitizeMon",
     2U,
     "daycare_sanitize_mon",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_DebugWatch", 1U, "discard_value", {{{"value", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_DecorationMart",
     1U,
     "mart_open",
     {{{"kind", -1, ScriptOperandKind::raw, "\"decoration\""},
       {"selector", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_DoorAnimationClose",
     1U,
     "prop_animation_play",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"direction", -1, ScriptOperandKind::raw, "\"reverse\""}}}},
    {"ScrCmd_DoorAnimationOpen",
     1U,
     "prop_animation_play",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"direction", -1, ScriptOperandKind::raw, "\"forward\""}}}},
    {"ScrCmd_EcruteakGymExtinguishCandle",
     1U,
     "gym_candle_extinguish",
     {{{"useLastInteracted", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_EditBattleGreeting",
     1U,
     "easy_chat_greeting",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ElevatorAnim",
     2U,
     "elevator_anim",
     {{{"direction", 0, ScriptOperandKind::variable, ""},
       {"length", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ElevatorCurFloorBox",
     4U,
     "floor_window_show",
     {{{"tileX", 0, ScriptOperandKind::literal, ""},
       {"tileY", 1, ScriptOperandKind::literal, ""},
       {"result", 2, ScriptOperandKind::variable, ""},
       {"floor", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_EncounterMusic",
     1U,
     "trainer_encounter_music",
     {{{"trainer", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FadeInBGM",
     1U,
     "fade_music_in",
     {{{"durationTicks", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_FadeOutBGM",
     2U,
     "fade_music_out",
     {{{"target", 0, ScriptOperandKind::literal, ""},
       {"durationTicks", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_FashionEntrySetMailWord",
     1U,
     "fashion_title_word",
     {{{"word", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FirstAliveMonHasType",
     2U,
     "party_lead_has_type",
     {{{"type", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FollowMonAddMood",
     1U,
     "follower_add_mood",
     {{{"amount", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_FollowMonFlash",
     2U,
     "follower_gesture",
     {{{"gesture", -1, ScriptOperandKind::raw, "\"flash\""},
       {"a", 0, ScriptOperandKind::literal, ""},
       {"b", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_FollowMonIsActive",
     1U,
     "follower_is_active",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FollowMonIsInactiveOrVisible",
     1U,
     "follower_inactive_or_visible",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FollowMonIsLarge",
     1U,
     "follower_partner_state",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FollowMonIsNextToPlayer",
     1U,
     "follower_is_next_to_player",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_FollowMonJumpOnSpot",
     1U,
     "follower_gesture",
     {{{"gesture", -1, ScriptOperandKind::raw, "\"jump\""},
       {"a", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_FollowMonSetPositionNextToPlayer",
     2U,
     "follower_reposition",
     {{{"a", 0, ScriptOperandKind::literal, ""}, {"b", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_FollowerPokeIsEventTrigger",
     3U,
     "follower_is_event_trigger",
     {{{"kind", 0, ScriptOperandKind::literal, ""},
       {"param", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetApricornJuiceOffer",
     4U,
     "juice_stand_offer",
     {{{"source", 0, ScriptOperandKind::variable, ""},
       {"juiceIndex", 1, ScriptOperandKind::variable, ""},
       {"price", 2, ScriptOperandKind::variable, ""},
       {"richness", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetBattlePoints",
     1U,
     "battle_points_read",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetBuenasPassword",
     2U,
     "buena_password",
     {{{"firstWord", 0, ScriptOperandKind::variable, ""},
       {"correct", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetCoinAmount", 1U, "coin_read", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetCurrentHour",
     1U,
     "field_clock_hour",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetCurrentMapId",
     1U,
     "current_map_id",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetCurrentTimeOfDay",
     1U,
     "time_of_day",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetDayCarePartySelection",
     2U,
     "party_select_result",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"action", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetDaycareCompatibility",
     1U,
     "daycare_compatibility",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetDaycareState",
     1U,
     "daycare_state",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetDynamicWarpFloorNo",
     1U,
     "get_dynamic_warp_floor",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetEVTotal",
     2U,
     "ev_total",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetEyeTrainerNum",
     2U,
     "trainer_engagement_number",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetFacingSafariObject",
     2U,
     "safari_facing_object",
     {{{"resultId", 0, ScriptOperandKind::variable, ""},
       {"resultIndex", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetFollowPokePartyIndex",
     1U,
     "party_lead_alive",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetFossilMinimumAmount",
     3U,
     "fossil_minimum_amount",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"index", 1, ScriptOperandKind::variable, ""},
       {"amount", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetFossilPokemon",
     2U,
     "fossil_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"item", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetGameVersion",
     1U,
     "game_version",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetHallOfFameEntryCount",
     1U,
     "pc_hof_count",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetHiddenPowerType",
     2U,
     "hidden_power_type",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetItemPocket",
     2U,
     "item_get_pocket",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetItemQuantity",
     2U,
     "bag_get_quantity",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetKurtApricornQuantity",
     1U,
     "apricorn_kurt_quantity",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetKurtBall",
     1U,
     "apricorn_kurt_ball",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetLearnForgetMoveResult",
     1U,
     "get_learn_forget_move_result",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetMenuChoice",
     1U,
     "context_choice",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetMonTypes",
     3U,
     "party_mon_types",
     {{{"type1", 0, ScriptOperandKind::variable, ""},
       {"type2", 1, ScriptOperandKind::variable, ""},
       {"slot", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetMoveSelection",
     2U,
     "get_move_selection",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetNPCTradeUnusedFlag",
     1U,
     "npc_trade_unused_flag",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetObjectFacing",
     2U,
     "get_object_facing",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetObjectMovementType",
     2U,
     "object_movement_type",
     {{{"actor", 1, ScriptOperandKind::actor, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetOfferedSpecies",
     1U,
     "npc_trade_offered_species",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyCount", 1U, "party_count", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyLead", 1U, "party_lead", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyLeadAlive",
     1U,
     "party_lead_alive",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyMonForm",
     2U,
     "party_mon_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyMonForm2",
     2U,
     "party_mon_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyMonSpecies",
     2U,
     "party_mon_species",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartyRibbonCount",
     1U,
     "party_ribbon_count",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartySelection",
     1U,
     "party_select_result",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartySlotWithFatefulEncounter",
     2U,
     "party_slot_with_fateful_encounter",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartySlotWithMove",
     2U,
     "party_slot_with_move",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"move", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartySlotWithNature",
     2U,
     "party_slot_with_nature",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"nature", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPartySlotWithSpecies",
     2U,
     "party_slot_with_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPersonCoords",
     3U,
     "get_object_coords",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"x", 1, ScriptOperandKind::variable, ""},
       {"z", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPhoneBookRematch",
     2U,
     "pokegear_query",
     {{{"kind", -1, ScriptOperandKind::raw, "\"rematch_trainer\""},
       {"contact", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPlayerCoords",
     2U,
     "get_player_coords",
     {{{"x", 0, ScriptOperandKind::variable, ""}, {"z", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPlayerFacing",
     1U,
     "get_player_facing",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPlayerState",
     1U,
     "player_state",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetPokeathlonStat",
     2U,
     "pokeathlon_stat",
     {{{"stat", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetRandomGiftAccessory",
     1U,
     "get_random_gift_accessory",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetRandomGivableAccessory",
     1U,
     "get_random_givable_accessory",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetRandomMissingBackdrop",
     1U,
     "get_random_missing_backdrop",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetRematchMsgParams",
     3U,
     "trainer_rematch_message_params",
     {{{"intro", 0, ScriptOperandKind::variable, ""},
       {"after", 1, ScriptOperandKind::variable, ""},
       {"shortIntro", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetShinyLeafCount",
     2U,
     "party_mon_shiny_leaf_count",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetStarterChoice",
     1U,
     "copy_var",
     {{{"destination", 0, ScriptOperandKind::variable, ""},
       {"source", -1, ScriptOperandKind::raw, "\"VAR_PLAYER_STARTER\""}}}},
    {"ScrCmd_GetStaticEncounterOutcome",
     1U,
     "battle_result",
     {{{"context", -1, ScriptOperandKind::raw, "\"static_encounter_outcome\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetStdMsgNaix",
     2U,
     "get_std_message",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTailDaycareMonSpeciesAndNick",
     1U,
     "daycare_tail_mon",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTotalApricornCount",
     1U,
     "apricorn_total",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTrainerEyeType",
     1U,
     "trainer_encounter_type",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTrainerMsgParams",
     3U,
     "trainer_message_params",
     {{{"intro", 0, ScriptOperandKind::variable, ""},
       {"after", 1, ScriptOperandKind::variable, ""},
       {"shortIntro", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTrainerNum",
     1U,
     "trainer_active_number",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTrainerPathToPlayer",
     1U,
     "trainer_approach_start",
     {{{"index", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTrcardStars",
     1U,
     "trainer_card_stars",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetTutorMoveListPageCount",
     3U,
     "tutor_move_page_count",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"tutorNpc", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetUnionRoomOwnChatMsg",
     1U,
     "union_own_chat_message",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetVar4041", 1U, "get_var_4041", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GetWeekday", 1U, "weekday", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveAccessory",
     2U,
     "give_accessory",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveApricornFromTree",
     3U,
     "apricorn_give",
     {{{"color", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveAthletePoints",
     1U,
     "athlete_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"give\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveBattlePoints",
     1U,
     "battle_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"give\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveCoins",
     1U,
     "coin_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"give\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveContestBackground",
     1U,
     "give_contest_background",
     {{{"background", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveEgg",
     2U,
     "give_egg",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"locationOffset", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveItem",
     3U,
     "bag_add_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_GiveLoanMon",
     3U,
     "give_loan_mon",
     {{{"tradeId", 0, ScriptOperandKind::literal, ""},
       {"level", 1, ScriptOperandKind::literal, ""},
       {"mapId", 2, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_HOFCredits", 1U, "hof_credits", {{{"vsRed", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_HallOfFameAnim",
     1U,
     "hall_of_fame_anim",
     {{{"count", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HasAccessoryCount",
     3U,
     "has_accessory_count",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HasEnoughMoneyImmediate",
     2U,
     "money_check",
     {{{"amount", 1, ScriptOperandKind::literal, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HasEnoughMoneyVar",
     2U,
     "money_check",
     {{{"amount", 1, ScriptOperandKind::variable, ""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HasItem",
     3U,
     "bag_has_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HasSpaceForItem",
     3U,
     "bag_has_space",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HasWallpaper",
     2U,
     "has_wallpaper",
     {{{"background", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_HidePerson", 1U, "hide_object", {{{"actor", 0, ScriptOperandKind::actor, ""}}}},
    {"ScrCmd_IsBugContestantRegistered",
     2U,
     "bug_contest_registered",
     {{{"npcId", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ItemIsTMOrHM",
     2U,
     "item_is_tmhm",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_JudgeBugContest",
     3U,
     "bug_contest_judge",
     {{{"placement", 0, ScriptOperandKind::variable, ""},
       {"prize", 1, ScriptOperandKind::variable, ""},
       {"species", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_KenyaCheck",
     3U,
     "kenya_check",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"exact", 2, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_KenyaCheckPartyOrMailbox",
     1U,
     "kenya_check_party",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_LanceFlyAway",
     2U,
     "lance_departure",
     {{{"first", 0, ScriptOperandKind::variable, ""},
       {"second", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_LatiCaughtCheck",
     1U,
     "battle_result",
     {{{"context", -1, ScriptOperandKind::raw, "\"latis_caught\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_LaunchApricornBoxForJuice",
     2U,
     "juice_stand_launch",
     {{{"juiceIndex", 0, ScriptOperandKind::variable, ""},
       {"used", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_LoadNPCTrade",
     1U,
     "npc_trade_load",
     {{{"tradeId", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_LoadPhoneDat",
     2U,
     "phone_resolve_contact",
     {{{"trainer", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Lock", 1U, "lock_actor", {{{"actor", 0, ScriptOperandKind::actor, ""}}}},
    {"ScrCmd_LotoIDGet", 1U, "loto_id_get", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_LotoIDSearch",
     4U,
     "loto_id_search",
     {{{"position", 0, ScriptOperandKind::variable, ""},
       {"count", 1, ScriptOperandKind::variable, ""},
       {"kind", 2, ScriptOperandKind::variable, ""},
       {"id", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MakeObjectInvisible",
     1U,
     "set_object_hidden",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"hidden", -1, ScriptOperandKind::raw, "true"}}}},
    {"ScrCmd_MakeObjectVisible",
     1U,
     "set_object_hidden",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"hidden", -1, ScriptOperandKind::raw, "false"}}}},
    {"ScrCmd_MapEventKeyAction",
     2U,
     "map_event_key",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"action", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_MenuItemAdd",
     3U,
     "menu_add",
     {{{"messageId", 0, ScriptOperandKind::variable, ""},
       {"vanillaMetadata", 1, ScriptOperandKind::variable, ""},
       {"value", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MomGiftCheck",
     1U,
     "mom_gift_check",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonAddContestValue",
     3U,
     "mon_add_contest_value",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"contestType", 1, ScriptOperandKind::variable, ""},
       {"amount", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonAddFriendship",
     2U,
     "mon_add_friendship",
     {{{"amount", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonCanLearnHeadbuttFromTutor",
     2U,
     "headbutt_tutor_eligible",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonForgetMove",
     2U,
     "mon_forget_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"moveSlot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetContestValue",
     3U,
     "party_mon_contest_value",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"contestType", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetFriendship",
     2U,
     "party_mon_friendship",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetGender",
     2U,
     "party_mon_gender",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetLevel",
     2U,
     "party_mon_level",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetMove",
     3U,
     "mon_get_move",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"moveSlot", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetNature",
     2U,
     "party_mon_nature",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonGetRibbonCount",
     2U,
     "party_mon_ribbon_count",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonHasItem",
     2U,
     "party_has_held_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonHasMove",
     3U,
     "mon_has_move",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"move", 1, ScriptOperandKind::variable, ""},
       {"slot", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonHasRelearnableMoves",
     2U,
     "mon_has_relearnable_moves",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonHasRibbon",
     3U,
     "mon_has_ribbon",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"ribbon", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonIsFromTogepiEgg",
     2U,
     "mon_is_from_togepi_egg",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MonSubtractFriendship",
     2U,
     "mon_sub_friendship",
     {{{"amount", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MovePerson",
     3U,
     "set_object_position",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"fieldX", 1, ScriptOperandKind::variable, ""},
       {"fieldZ", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MoveRelearnerGetResult",
     1U,
     "move_relearner_get_result",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MoveRelearnerInit",
     1U,
     "move_relearner_init",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MoveTutorChooseMove",
     4U,
     "tutor_choose_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"tutorNpc", 1, ScriptOperandKind::variable, ""},
       {"page", 2, ScriptOperandKind::variable, ""},
       {"result", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MoveTutorInit",
     2U,
     "move_tutor_init",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"move", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MoveWarp",
     3U,
     "move_warp_event",
     {{{"warpId", 0, ScriptOperandKind::variable, ""},
       {"fieldX", 1, ScriptOperandKind::variable, ""},
       {"fieldZ", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_MsgBoxFrontierOpponentIntro",
     1U,
     "frontier_intro_message",
     {{{"index", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_MsgFont3",
     1U,
     "message",
     {{{"message", 0, ScriptOperandKind::message, ""},
       {"waitForPrint", -1, ScriptOperandKind::raw, "true"},
       {"font", -1, ScriptOperandKind::raw, "3"}}}},
    {"ScrCmd_MultichoiceItemAdd",
     2U,
     "menu_add",
     {{{"messageId", 0, ScriptOperandKind::literal, ""},
       {"value", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_MultichoiceSetAnchorRight",
     1U,
     "menu_anchor_right",
     {{{"enabled", 0, ScriptOperandKind::boolean, ""}}}},
    {"ScrCmd_NPCTradeExec", 1U, "npc_trade_exec", {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_NPCTradeGetReqSpecies",
     1U,
     "npc_trade_requested_species",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_NameRival", 1U, "rival_naming", {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_NicknameInput",
     2U,
     "pokemon_nickname_input",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_NopVar490", 1U, "discard_value", {{{"value", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_OpenLearnForgetMove",
     1U,
     "open_learn_forget_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_OpenPCBox",
     1U,
     "pc_open",
     {{{"app", -1, ScriptOperandKind::raw, "\"storage\""},
       {"mode", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyCheckForDouble",
     1U,
     "party_can_double_battle",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyCountEgg",
     1U,
     "party_count_egg",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyCountMonsAtOrBelowLevel",
     2U,
     "party_count_at_or_below_level",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"level", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyCountNotEgg",
     1U,
     "party_count_not_egg",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyHasPokerus",
     1U,
     "party_has_pokerus",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyLegalCheck",
     1U,
     "party_legal_check",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PartyMonIsMine",
     2U,
     "party_mon_is_mine",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PeekMomGift",
     2U,
     "mom_gift_head",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PhotoAlbumIsFull",
     1U,
     "pc_photo_full",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PlayCry",
     2U,
     "play_cry",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"pattern", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PlayFieldMoveCutIn",
     1U,
     "field_move_cut_in",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PlayTrapEffect",
     1U,
     "rocket_trap_effect",
     {{{"kind", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PlayerHasSpecies",
     2U,
     "player_has_species",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"species", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PlayerOnBikeCheck",
     1U,
     "player_on_bike_check",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PokeCenAnim",
     1U,
     "pokemon_center_heal",
     {{{"count", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PokemonSummaryScreen",
     3U,
     "pokemon_summary_screen",
     {{{"mode", 0, ScriptOperandKind::literal, ""},
       {"slot", 1, ScriptOperandKind::variable, ""},
       {"moveToLearn", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PrimoPasswordCheck1",
     5U,
     "primo_password",
     {{{"kind", -1, ScriptOperandKind::raw, "\"wallpaper\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"word3", 3, ScriptOperandKind::variable, ""},
       {"word4", 4, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PrimoPasswordCheck2",
     5U,
     "primo_password",
     {{{"kind", -1, ScriptOperandKind::raw, "\"egg\""},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""},
       {"word3", 3, ScriptOperandKind::variable, ""},
       {"word4", 4, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PromptEasyChat",
     3U,
     "easy_chat_edit",
     {{{"kind", -1, ScriptOperandKind::raw, "1"},
       {"result", 0, ScriptOperandKind::variable, ""},
       {"word1", 1, ScriptOperandKind::variable, ""},
       {"word2", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PromptEasyChatOneWord",
     3U,
     "easy_chat_edit",
     {{{"kind", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""},
       {"word1", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_PutMonInDaycare",
     1U,
     "daycare_deposit",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Random",
     2U,
     "random",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"maxExclusive", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_RegisterGearNumber",
     1U,
     "pokegear_update",
     {{{"kind", -1, ScriptOperandKind::raw, "\"register_contact\""},
       {"contact", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Release", 1U, "release_actor", {{{"actor", 0, ScriptOperandKind::actor, ""}}}},
    {"ScrCmd_RemoveSafariObject",
     1U,
     "safari_remove_object",
     {{{"objectIndex", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_RetrieveDaycareMon",
     2U,
     "daycare_retrieve_mon",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ReturnLoanMon",
     1U,
     "return_loan_mon",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_RockClimb",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"rock_climb\""},
       {"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_RockSmashItemCheck",
     3U,
     "rock_smash_item_check",
     {{{"followerUsing", 0, ScriptOperandKind::variable, ""},
       {"found", 1, ScriptOperandKind::variable, ""},
       {"item", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_RocketCostumeFlagCheck",
     1U,
     "rocket_costume_check",
     {{{"flag", -1, ScriptOperandKind::raw, "\"FLAG_SYS_ROCKET_COSTUME\""},
       {"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SafariZoneAction",
     2U,
     "safari_zone_action",
     {{{"action", 0, ScriptOperandKind::literal, ""},
       {"areaSet", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_SealMart",
     1U,
     "mart_open",
     {{{"kind", -1, ScriptOperandKind::raw, "\"seal\""},
       {"selector", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetDynamicWarp",
     5U,
     "set_dynamic_warp",
     {{{"map", 0, ScriptOperandKind::variable, ""},
       {"warpId", 1, ScriptOperandKind::variable, ""},
       {"fieldX", 2, ScriptOperandKind::variable, ""},
       {"fieldZ", 3, ScriptOperandKind::variable, ""},
       {"direction", 4, ScriptOperandKind::direction, ""}}}},
    {"ScrCmd_SetFlag", 1U, "set_flag", {{{"flag", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetFlagVar", 1U, "set_flag", {{{"flag", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetMonForm",
     2U,
     "set_mon_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"form", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetMonMove",
     3U,
     "set_mon_move",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"moveSlot", 1, ScriptOperandKind::variable, ""},
       {"move", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetMonSeenFlag",
     1U,
     "observe_species",
     {{{"species", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetObjectFacing",
     2U,
     "set_object_default_facing",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"direction", 1, ScriptOperandKind::direction, ""}}}},
    {"ScrCmd_SetObjectFacingAndUpdateDraw",
     2U,
     "set_object_facing",
     {{{"actor", 0, ScriptOperandKind::actor, ""},
       {"direction", 1, ScriptOperandKind::direction, ""}}}},
    {"ScrCmd_SetOrCopyVar",
     2U,
     "set_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"value", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetPartyDeoxysForm",
     1U,
     "set_party_deoxys_form",
     {{{"form", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetPhoneCall",
     3U,
     "phone_set_call",
     {{{"contact", 0, ScriptOperandKind::variable, ""},
       {"scriptedCall", 1, ScriptOperandKind::variable, ""},
       {"callScriptID", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetPlayerProfileAvatar",
     1U,
     "set_union_avatar",
     {{{"sprite", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetPokegearMapUnlockLevel",
     1U,
     "pokegear_set_map_unlock_level",
     {{{"level", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_SetSpecialSpawnWarp",
     3U,
     "set_special_spawn",
     {{{"map", 0, ScriptOperandKind::variable, ""},
       {"fieldX", 1, ScriptOperandKind::variable, ""},
       {"fieldZ", 2, ScriptOperandKind::variable, ""},
       {"warpId", -1, ScriptOperandKind::raw, "-1"},
       {"direction", -1, ScriptOperandKind::raw, "\"south\""}}}},
    {"ScrCmd_SetStarterChoice",
     1U,
     "set_var",
     {{{"variable", -1, ScriptOperandKind::raw, "\"VAR_PLAYER_STARTER\""},
       {"value", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SetVar",
     2U,
     "set_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"value", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ShowLegendaryWing",
     1U,
     "legend_wing",
     {{{"kind", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ShowMoneyBox",
     2U,
     "money_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"show\""},
       {"tileX", 0, ScriptOperandKind::variable, ""},
       {"tileY", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ShowPerson", 1U, "show_object", {{{"actor", 0, ScriptOperandKind::actor, ""}}}},
    {"ScrCmd_ShowPointsBox",
     3U,
     "points_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"show\""},
       {"valueType", 0, ScriptOperandKind::literal, ""},
       {"tileX", 1, ScriptOperandKind::variable, ""},
       {"tileY", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ShowPokemonPicWindow",
     2U,
     "mon_picture_show",
     {{{"species", 0, ScriptOperandKind::variable, ""},
       {"gender", 1, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_ShowSavingsBox",
     2U,
     "savings_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"show\""},
       {"tileX", 0, ScriptOperandKind::variable, ""},
       {"tileY", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ShowTrainerHouseIntroMessage",
     1U,
     "trainer_house_intro_message",
     {{{"index", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SinjohGetEggCutscene",
     1U,
     "sinjoh_egg_cutscene",
     {{{"choice", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_SinjohSetChosenLegend",
     1U,
     "gym_sinjoh_choose",
     {{{"choice", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_SizeRecordCompare",
     2U,
     "size_record_compare",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SizeRecordUpdate",
     1U,
     "size_record_update",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SpecialMartBuy",
     1U,
     "mart_open",
     {{{"kind", -1, ScriptOperandKind::raw, "\"special\""},
       {"selector", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_StartSafariDecoration",
     1U,
     "safari_decoration",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_StatJudge",
     4U,
     "stat_judge",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"total", 1, ScriptOperandKind::variable, ""},
       {"message", 2, ScriptOperandKind::variable, ""},
       {"highest", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_SubVar",
     2U,
     "sub_var",
     {{{"variable", 0, ScriptOperandKind::variable, ""},
       {"amount", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Surf",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"surf\""},
       {"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TakeAthletePoints",
     1U,
     "athlete_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TakeBattlePoints",
     1U,
     "battle_points_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TakeCoins",
     1U,
     "coin_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TakeCoinsVar",
     1U,
     "coin_change",
     {{{"action", -1, ScriptOperandKind::raw, "\"take\""},
       {"amount", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TakeFashionAccessory",
     2U,
     "take_fashion_accessory",
     {{{"accessory", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TakeItem",
     3U,
     "bag_take_item",
     {{{"item", 0, ScriptOperandKind::variable, ""},
       {"quantity", 1, ScriptOperandKind::variable, ""},
       {"result", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_ToggleFollowingPokemonMovement",
     1U,
     "follower_set_paused",
     {{{"paused", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TrainerIsDoubleBattle",
     1U,
     "trainer_is_double",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TrainerMessage",
     2U,
     "trainer_message",
     {{{"trainer", 0, ScriptOperandKind::variable, ""},
       {"kind", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TrainerStepTowardsPlayer",
     2U,
     "trainer_approach_step",
     {{{"index", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TrainerTips",
     2U,
     "trainer_tips_print",
     {{{"message", 0, ScriptOperandKind::external_message, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TryGiveShinyLeafCrown",
     1U,
     "try_give_shiny_leaf_crown",
     {{{"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TryHeadbuttEncounter",
     1U,
     "try_headbutt_encounter",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TutorMoveGetPrice",
     2U,
     "tutor_move_price",
     {{{"move", 0, ScriptOperandKind::variable, ""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_TutorMoveTeachInSlot",
     3U,
     "tutor_move_teach",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"moveSlot", 1, ScriptOperandKind::variable, ""},
       {"move", 2, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_UnionRoomAvatarIdxToSprite",
     2U,
     "union_avatar_choice",
     {{{"choice", 0, ScriptOperandKind::variable, ""},
       {"attribute", -1, ScriptOperandKind::raw, "\"sprite\""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_UnionRoomAvatarIdxToTrainerClass",
     2U,
     "union_avatar_choice",
     {{{"choice", 0, ScriptOperandKind::variable, ""},
       {"attribute", -1, ScriptOperandKind::raw, "\"class\""},
       {"result", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_UnlockRandomTrendySaying",
     2U,
     "easy_chat_unlock_trendy",
     {{{"result", 0, ScriptOperandKind::variable, ""},
       {"slot", 1, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_UpdatePointsBox",
     1U,
     "points_box",
     {{{"action", -1, ScriptOperandKind::raw, "\"update\""},
       {"valueType", 0, ScriptOperandKind::literal, ""}}}},
    {"ScrCmd_UpdateRotomForm",
     4U,
     "update_rotom_form",
     {{{"slot", 0, ScriptOperandKind::variable, ""},
       {"defaultMoveSlot", 1, ScriptOperandKind::variable, ""},
       {"unused", 2, ScriptOperandKind::variable, ""},
       {"form", 3, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_WaitButtonOrDelay",
     1U,
     "wait_input_or_ticks",
     {{{"ticks", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_WaitSignpost",
     1U,
     "wait_signpost",
     {{{"result", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Warp",
     5U,
     "warp",
     {{{"map", 0, ScriptOperandKind::variable, ""},
       {"warp", 1, ScriptOperandKind::variable, ""},
       {"fieldX", 2, ScriptOperandKind::variable, ""},
       {"fieldZ", 3, ScriptOperandKind::variable, ""},
       {"facing", 4, ScriptOperandKind::direction, ""}}}},
    {"ScrCmd_Waterfall",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"waterfall\""},
       {"slot", 0, ScriptOperandKind::variable, ""}}}},
    {"ScrCmd_Whirlpool",
     1U,
     "field_move",
     {{{"source", -1, ScriptOperandKind::raw, "\"explicit\""},
       {"move", -1, ScriptOperandKind::raw, "\"whirlpool\""},
       {"slot", 0, ScriptOperandKind::variable, ""}}}},
}};
static_assert(std::ranges::is_sorted(script_simple_arms, {}, &ScriptSimpleArm::command),
              "simple arms are found by binary search on their command name");

std::string_view legend_cutscene_operation(std::string_view name) {
    if (name == "ScrCmd_LegendCutsceneClearBellRiseFromBag")
        return "legend_cutscene_bell_rise";
    if (name == "ScrCmd_LegendCutsceneClearBellShimmer")
        return "legend_cutscene_bell_shimmer";
    if (name == "ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect")
        return "legend_cutscene_lugia_eye_glimmer";
    if (name == "ScrCmd_LegendCutsceneMoveCameraTo")
        return "legend_cutscene_camera_move";
    if (name == "ScrCmd_LegendCutscenePanCameraTo")
        return "legend_cutscene_camera_pan";
    if (name == "ScrCmd_LegendCutsceneWaitCameraPan")
        return "legend_cutscene_camera_wait";
    if (name == "ScrCmd_LegendCutsceneBirdFinalApproach")
        return "legend_cutscene_bird_approach";
    if (name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin")
        return "legend_cutscene_effect_begin";
    if (name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd")
        return "legend_cutscene_effect_end";
    if (name == "ScrCmd_LegendCutsceneLugiaArrivesEffectBegin")
        return "legend_cutscene_lugia_arrives_begin";
    if (name == "ScrCmd_LegendCutsceneLugiaArrivesEffectEnd")
        return "legend_cutscene_lugia_arrives_end";
    if (name == "ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan")
        return "legend_cutscene_lugia_arrives_camera_pan";
    return "legend_cinematic";
}

struct LoweringContext final {
    const ScriptInstruction& instruction;
    std::size_t& index;
    const ScriptCommandRecord* spec;
};

class LoweringEngine final {
  public:
    LoweringEngine(const ScriptMemberOperation& operation_in, std::uint32_t member_id_in,
                   const DecodedScript& decoded)
        : operation_(operation_in), member_id_(member_id_in), instructions_(decoded.instructions),
          labels_(decoded.labels), emitted_unsupported_(decoded.instructions.size(), false),
          entry_index_(decoded.entry_index), source_offset_(decoded.source_offset) {}

    Result<LoweredScript> lower_all();

    // Irregular lowerings referenced by the dispatch table below.
    Result<bool> lower_compare_var_to_value(LoweringContext& lowering_context);
    Result<bool> lower_check_flag(LoweringContext& lowering_context);
    Result<bool> lower_npc_msg(LoweringContext& lowering_context);
    Result<bool> lower_end(LoweringContext& lowering_context);
    Result<bool> lower_go_to(LoweringContext& lowering_context);
    Result<bool> lower_call_std(LoweringContext& lowering_context);
    Result<bool> lower_play_bgm(LoweringContext& lowering_context);
    Result<bool> lower_play_se(LoweringContext& lowering_context);
    Result<bool> lower_wait(LoweringContext& lowering_context);
    Result<bool> lower_apply_movement(LoweringContext& lowering_context);
    Result<bool> lower_wait_movement(LoweringContext& lowering_context);
    Result<bool> lower_go_to_if(LoweringContext& lowering_context);
    Result<bool> lower_get_friend_sprite(LoweringContext& lowering_context);
    Result<bool> lower_check_badge(LoweringContext& lowering_context);
    Result<bool> lower_move_person_facing(LoweringContext& lowering_context);
    Result<bool> lower_compare_var_to_value_2(LoweringContext& lowering_context);
    Result<bool> lower_lock_all(LoweringContext& lowering_context);
    Result<bool> lower_release_all(LoweringContext& lowering_context);
    Result<bool> lower_set_flag_unk975(LoweringContext& lowering_context);
    Result<bool> lower_random_chance(LoweringContext& lowering_context);
    Result<bool> lower_buffer_fashion_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_background_name(LoweringContext& lowering_context);
    Result<bool> lower_non_npc_msg(LoweringContext& lowering_context);
    Result<bool> lower_screen_shake(LoweringContext& lowering_context);
    Result<bool> lower_casino_game(LoweringContext& lowering_context);
    Result<bool> lower_alph_puzzle(LoweringContext& lowering_context);
    Result<bool> lower_launch_safari_area_customizer(LoweringContext& lowering_context);
    Result<bool> lower_non_npc_msg_extern(LoweringContext& lowering_context);
    Result<bool> lower_wait_button(LoweringContext& lowering_context);
    Result<bool> lower_wait_button_or_dpad(LoweringContext& lowering_context);
    Result<bool> lower_open_msg(LoweringContext& lowering_context);
    Result<bool> lower_close_msg(LoweringContext& lowering_context);
    Result<bool> lower_call(LoweringContext& lowering_context);
    Result<bool> lower_return(LoweringContext& lowering_context);
    Result<bool> lower_face_player(LoweringContext& lowering_context);
    Result<bool> lower_direction_signpost(LoweringContext& lowering_context);
    Result<bool> lower_set_signpost_map(LoweringContext& lowering_context);
    Result<bool> lower_set_signpost_action(LoweringContext& lowering_context);
    Result<bool> lower_wait_signpost_action(LoweringContext& lowering_context);
    Result<bool> lower_buffer_players_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_mon_species_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_int(LoweringContext& lowering_context);
    Result<bool> lower_buffer_int_ex(LoweringContext& lowering_context);
    Result<bool> lower_unset_phone_call_trigger(LoweringContext& lowering_context);
    Result<bool> lower_choose_starter(LoweringContext& lowering_context);
    Result<bool> lower_play_fanfare(LoweringContext& lowering_context);
    Result<bool> lower_wait_fanfare(LoweringContext& lowering_context);
    Result<bool> lower_wait_se(LoweringContext& lowering_context);
    Result<bool> lower_fade_screen(LoweringContext& lowering_context);
    Result<bool> lower_wait_fade(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_recall(LoweringContext& lowering_context);
    Result<bool> lower_wait_following_pokemon_movement(LoweringContext& lowering_context);
    Result<bool> lower_following_pokemon_movement(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_spawn_release_ball(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_reset_movement(LoweringContext& lowering_context);
    Result<bool> lower_place_starter_balls_in_elms_lab(LoweringContext& lowering_context);
    Result<bool> lower_touchscreen_menu_hide(LoweringContext& lowering_context);
    Result<bool> lower_stop_se(LoweringContext& lowering_context);
    Result<bool> lower_wait_cry(LoweringContext& lowering_context);
    Result<bool> lower_stop_bgm(LoweringContext& lowering_context);
    Result<bool> lower_reset_bgm(LoweringContext& lowering_context);
    Result<bool> lower_temp_bgm(LoweringContext& lowering_context);
    Result<bool> lower_restart_current_script(LoweringContext& lowering_context);
    Result<bool> lower_start_field_move_effect(LoweringContext& lowering_context);
    Result<bool> lower_trainer_battle(LoweringContext& lowering_context);
    Result<bool> lower_swap_player_and_follow_mon_positions(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_release_next_to_player(LoweringContext& lowering_context);
    Result<bool> lower_flash_action(LoweringContext& lowering_context);
    Result<bool> lower_flash_effect(LoweringContext& lowering_context);
    Result<bool> lower_non_npc_msg_var(LoweringContext& lowering_context);
    Result<bool> lower_update_avatar_state(LoweringContext& lowering_context);
    Result<bool> lower_buffer_item_name(LoweringContext& lowering_context);
    Result<bool> lower_strength_flag_action(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_grow_and_shrink(LoweringContext& lowering_context);
    Result<bool> lower_check_escort_mode(LoweringContext& lowering_context);
    Result<bool> lower_ecruteak_gym_init(LoweringContext& lowering_context);
    Result<bool> lower_ecruteak_gym_bind_candle_to_trainer(LoweringContext& lowering_context);
    Result<bool> lower_ecruteak_gym_unbind_candle_from_trainer(LoweringContext& lowering_context);
    Result<bool> lower_violet_gym_elevator(LoweringContext& lowering_context);
    Result<bool> lower_party_select_ui(LoweringContext& lowering_context);
    Result<bool> lower_choose_party_mon_for_trade(LoweringContext& lowering_context);
    Result<bool> lower_unown_circle(LoweringContext& lowering_context);
    Result<bool> lower_update_map_prop_anims_from_flag96_b(LoweringContext& lowering_context);
    Result<bool> lower_update_daycare_mon_objects(LoweringContext& lowering_context);
    Result<bool> lower_give_togepi_egg(LoweringContext& lowering_context);
    Result<bool> lower_script_overlay_cmd(LoweringContext& lowering_context);
    Result<bool> lower_set_avatar_bits(LoweringContext& lowering_context);
    Result<bool> lower_nop(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_hop_into_ball(LoweringContext& lowering_context);
    Result<bool> lower_heal_party(LoweringContext& lowering_context);
    Result<bool> lower_leave_overworld(LoweringContext& lowering_context);
    Result<bool> lower_restore_overworld(LoweringContext& lowering_context);
    Result<bool> lower_set_phone_call_trigger(LoweringContext& lowering_context);
    Result<bool> lower_wait_ab_press(LoweringContext& lowering_context);
    Result<bool> lower_buffer_union_room_avatar_choices(LoweringContext& lowering_context);
    Result<bool> lower_white_out(LoweringContext& lowering_context);
    Result<bool> lower_egg_hatch_anim(LoweringContext& lowering_context);
    Result<bool> lower_give_ribbon(LoweringContext& lowering_context);
    Result<bool> lower_check_event_key(LoweringContext& lowering_context);
    Result<bool> lower_spin_object(LoweringContext& lowering_context);
    Result<bool> lower_multi_battle(LoweringContext& lowering_context);
    Result<bool> lower_multichoice_init_std_gmm(LoweringContext& lowering_context);
    Result<bool> lower_multichoice_exec(LoweringContext& lowering_context);
    Result<bool> lower_get_phone_contact_msg_ids(LoweringContext& lowering_context);
    Result<bool> lower_get_phone_contact_random_gift_berry(LoweringContext& lowering_context);
    Result<bool> lower_wild_battle(LoweringContext& lowering_context);
    Result<bool> lower_fateful_wild_battle(LoweringContext& lowering_context);
    Result<bool> lower_static_wild_won_or_caught_check(LoweringContext& lowering_context);
    Result<bool> lower_rocket_trap_battle(LoweringContext& lowering_context);
    Result<bool> lower_add_special_game_stat(LoweringContext& lowering_context);
    Result<bool> lower_close_pokemon_pic_window(LoweringContext& lowering_context);
    Result<bool> lower_set_object_movement_type(LoweringContext& lowering_context);
    Result<bool> lower_check_trainer_flag(LoweringContext& lowering_context);
    Result<bool> lower_set_trainer_flag(LoweringContext& lowering_context);
    Result<bool> lower_hide_money_box(LoweringContext& lowering_context);
    Result<bool> lower_hide_points_box(LoweringContext& lowering_context);
    Result<bool> lower_add_money(LoweringContext& lowering_context);
    Result<bool> lower_update_money_box(LoweringContext& lowering_context);
    Result<bool> lower_door_animation_load(LoweringContext& lowering_context);
    Result<bool> lower_door_animation_wait(LoweringContext& lowering_context);
    Result<bool> lower_add_waiting_icon(LoweringContext& lowering_context);
    Result<bool> lower_nat_dex_flag_action(LoweringContext& lowering_context);
    Result<bool> lower_update_safari_zone_igt(LoweringContext& lowering_context);
    Result<bool> lower_launch_apricorn_box_for_kurt(LoweringContext& lowering_context);
    Result<bool> lower_hide_savings_box(LoweringContext& lowering_context);
    Result<bool> lower_set_last_talked_trainer_movement(LoweringContext& lowering_context);
    Result<bool> lower_legend_cutscene_clear_bell_anim_begin(LoweringContext& lowering_context);
    Result<bool> lower_check_flag_var(LoweringContext& lowering_context);
    Result<bool> lower_get_player_gender(LoweringContext& lowering_context);
    Result<bool> lower_give_badge(LoweringContext& lowering_context);
    Result<bool> lower_hold_msg(LoweringContext& lowering_context);
    Result<bool> lower_yes_no(LoweringContext& lowering_context);
    Result<bool> lower_reopen_start_menu_on_end(LoweringContext& lowering_context);
    Result<bool> lower_give_mon(LoweringContext& lowering_context);
    Result<bool> lower_open_ball_capsule_editor(LoweringContext& lowering_context);
    Result<bool> lower_open_hall_of_fame_showcase(LoweringContext& lowering_context);
    Result<bool> lower_open_mailbox(LoweringContext& lowering_context);
    Result<bool> lower_open_photo_album(LoweringContext& lowering_context);
    Result<bool> lower_set_saved_bottom_screen_app(LoweringContext& lowering_context);
    Result<bool> lower_give_spiky_ear_pichu(LoweringContext& lowering_context);
    Result<bool> lower_run_phone_call(LoweringContext& lowering_context);
    Result<bool> lower_npc_trade_end(LoweringContext& lowering_context);
    Result<bool> lower_follow_mon_move_to_player(LoweringContext& lowering_context);
    Result<bool> lower_remove_camera_target(LoweringContext& lowering_context);
    Result<bool> lower_process_soundplate(LoweringContext& lowering_context);
    Result<bool> lower_load_event_sound_effects(LoweringContext& lowering_context);
    Result<bool> lower_celebi_time_travel(LoweringContext& lowering_context);
    Result<bool> lower_sinjoh_freeze_all_models(LoweringContext& lowering_context);
    Result<bool> lower_lighthouse_light_up(LoweringContext& lowering_context);
    Result<bool> lower_town_map(LoweringContext& lowering_context);
    Result<bool> lower_player_on_bike_set(LoweringContext& lowering_context);
    Result<bool> lower_set_bike_state_lock(LoweringContext& lowering_context);
    Result<bool> lower_set_spawn(LoweringContext& lowering_context);
    Result<bool> lower_vermilion_gym_init(LoweringContext& lowering_context);
    Result<bool> lower_fuchsia_gym_init(LoweringContext& lowering_context);
    Result<bool> lower_viridian_gym_init(LoweringContext& lowering_context);
    Result<bool> lower_vermilion_gym_lock_action(LoweringContext& lowering_context);
    Result<bool> lower_vermilion_gym_can_check(LoweringContext& lowering_context);
    Result<bool> lower_resample_vermilion_gym_cans(LoweringContext& lowering_context);
    Result<bool> lower_set_follow_mon_inhibit_state(LoweringContext& lowering_context);
    Result<bool> lower_set_flag99_a(LoweringContext& lowering_context);
    Result<bool> lower_pc_prop_load_animation(LoweringContext& lowering_context);
    Result<bool> lower_pc_prop_power_on(LoweringContext& lowering_context);
    Result<bool> lower_pc_prop_power_off(LoweringContext& lowering_context);
    Result<bool> lower_buffer_trainer_class_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_starter_species_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_map_sec_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_pokeathlon_course_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_dept_store_floor_no(LoweringContext& lowering_context);
    Result<bool> lower_mart_buy(LoweringContext& lowering_context);
    Result<bool> lower_pokeathlon_daily_mart(LoweringContext& lowering_context);
    Result<bool> lower_mart_sell(LoweringContext& lowering_context);
    Result<bool> lower_register_pokegear_card(LoweringContext& lowering_context);
    Result<bool> lower_radio_music_is_playing(LoweringContext& lowering_context);
    Result<bool> lower_mystery_gift(LoweringContext& lowering_context);
    Result<bool> lower_mystery_gift_2(LoweringContext& lowering_context);
    Result<bool> lower_legend_cutscene_clear_bell_rise_from_bag(LoweringContext& lowering_context);
    Result<bool> lower_change_object_movement(LoweringContext& lowering_context);
    Result<bool> lower_get_dex_eval_result(LoweringContext& lowering_context);
    Result<bool> lower_pokeathlon_data_card_mart(LoweringContext& lowering_context);
    Result<bool> lower_set_game_clear_flag(LoweringContext& lowering_context);
    Result<bool> lower_give_pokedex(LoweringContext& lowering_context);
    Result<bool> lower_give_running_shoes(LoweringContext& lowering_context);
    Result<bool> lower_play_hideout_alarm(LoweringContext& lowering_context);
    Result<bool> lower_set_mystery_gift_active(LoweringContext& lowering_context);
    Result<bool> lower_rocket_costume_flag_action(LoweringContext& lowering_context);
    Result<bool> lower_buffer_party_mon_species_name_indef(LoweringContext& lowering_context);
    Result<bool> lower_buffer_trainer_class_name_indef(LoweringContext& lowering_context);
    Result<bool> lower_object_go_to(LoweringContext& lowering_context);
    Result<bool> lower_npc_msg_var(LoweringContext& lowering_context);
    Result<bool> lower_catching_tutorial(LoweringContext& lowering_context);
    Result<bool> lower_buffer_daycare_mon_nicks(LoweringContext& lowering_context);
    Result<bool> lower_buffer_berry_name(LoweringContext& lowering_context);
    Result<bool> lower_buffer_nature_name(LoweringContext& lowering_context);
    Result<bool> lower_reset_daycare_egg(LoweringContext& lowering_context);
    Result<bool> lower_give_daycare_egg(LoweringContext& lowering_context);
    Result<bool> lower_buffer_party_mon_move_name(LoweringContext& lowering_context);
    Result<bool> lower_defog_action(LoweringContext& lowering_context);
    Result<bool> lower_non_npc_msg_easy_chat(LoweringContext& lowering_context);
    Result<bool> lower_enable_pokedex_form_detection(LoweringContext& lowering_context);
    Result<bool> lower_loto_id_set(LoweringContext& lowering_context);
    Result<bool> lower_buffer_box_mon_nick(LoweringContext& lowering_context);
    Result<bool> lower_lock_last_talked(LoweringContext& lowering_context);
    Result<bool> lower_clear_kurt_apricorn(LoweringContext& lowering_context);
    Result<bool> lower_update_savings_box(LoweringContext& lowering_context);
    Result<bool> lower_pop_mom_gift(LoweringContext& lowering_context);

  private:
    const ScriptMemberOperation& operation_;
    std::uint32_t member_id_;
    const std::vector<ScriptInstruction>& instructions_;
    const std::map<std::uint32_t, std::string>& labels_;
    std::vector<bool> emitted_unsupported_;
    std::size_t entry_index_;
    std::uint32_t source_offset_;
    std::string bundle_;
    std::vector<std::string> step_asset_needs_;

    Result<std::string> variable_reference(std::uint32_t value);
    Result<std::string> actor_reference(std::uint32_t value);
    Result<std::string> direction_reference(std::uint32_t value);
    Result<std::uint32_t> member_bank();
    Result<std::string> message_reference(std::uint32_t index);
    Result<std::string> external_message(std::uint32_t index);
    std::string sixteenths(std::uint32_t value);
    std::optional<std::string_view> object_movement_type_name(std::uint32_t selector);
    bool is_var_operand(std::uint32_t value);
    std::string provenance_suffix(const ScriptInstruction& ins);
    Result<LiteralValue> variable_literal(std::uint32_t value);
    Result<LiteralValue> actor_literal(std::uint32_t value);
    Result<LiteralValue> direction_literal(std::uint32_t value);
    Result<LiteralValue> message_literal(std::uint32_t index);
    Result<LiteralValue> raw_literal(std::string_view raw);
    Result<std::optional<ScriptStep>> lower_simple_step(const ScriptInstruction& ins,
                                                        std::string_view command);
};

using LoweringFunction = Result<bool> (LoweringEngine::*)(LoweringContext&);

struct IrregularLowering final {
    std::string_view command;
    LoweringFunction function;
};

// Registration order is chain order for commands with several lowerings:
// the first function whose guard holds wins.
static constexpr std::array<IrregularLowering, 265> irregular_lowerings{{
    {"ScrCmd_CompareVarToValue", &LoweringEngine::lower_compare_var_to_value},
    {"ScrCmd_CompareVarToVar", &LoweringEngine::lower_compare_var_to_value},
    {"ScrCmd_CheckTrainerFlag", &LoweringEngine::lower_compare_var_to_value},
    {"ScrCmd_CheckFlag", &LoweringEngine::lower_check_flag},
    {"ScrCmd_NPCMsg", &LoweringEngine::lower_npc_msg},
    {"ScrCmd_GenderMsgBox", &LoweringEngine::lower_npc_msg},
    {"ScrCmd_NPCMsgVar", &LoweringEngine::lower_npc_msg},
    {"ScrCmd_End", &LoweringEngine::lower_end},
    {"ScrCmd_GoTo", &LoweringEngine::lower_go_to},
    {"ScrCmd_CallStd", &LoweringEngine::lower_call_std},
    {"ScrCmd_PlayBGM", &LoweringEngine::lower_play_bgm},
    {"ScrCmd_PlaySE", &LoweringEngine::lower_play_se},
    {"ScrCmd_Wait", &LoweringEngine::lower_wait},
    {"ScrCmd_ApplyMovement", &LoweringEngine::lower_apply_movement},
    {"ScrCmd_WaitMovement", &LoweringEngine::lower_wait_movement},
    {"ScrCmd_GoToIf", &LoweringEngine::lower_go_to_if},
    {"ScrCmd_GetFriendSprite", &LoweringEngine::lower_get_friend_sprite},
    {"ScrCmd_CheckBadge", &LoweringEngine::lower_check_badge},
    {"ScrCmd_MovePersonFacing", &LoweringEngine::lower_move_person_facing},
    {"ScrCmd_CompareVarToValue", &LoweringEngine::lower_compare_var_to_value_2},
    {"ScrCmd_CompareVarToVar", &LoweringEngine::lower_compare_var_to_value_2},
    {"ScrCmd_CheckFlag", &LoweringEngine::lower_compare_var_to_value_2},
    {"ScrCmd_CheckTrainerFlag", &LoweringEngine::lower_compare_var_to_value_2},
    {"ScrCmd_LockAll", &LoweringEngine::lower_lock_all},
    {"ScrCmd_FollowMonFacePlayer", &LoweringEngine::lower_lock_all},
    {"ScrCmd_FollowMonInteract", &LoweringEngine::lower_lock_all},
    {"ScrCmd_ReleaseAll", &LoweringEngine::lower_release_all},
    {"ScrCmd_SetFlagUnk975", &LoweringEngine::lower_set_flag_unk975},
    {"ScrCmd_ClearFlagUnk975", &LoweringEngine::lower_set_flag_unk975},
    {"ScrCmd_RandomChance", &LoweringEngine::lower_random_chance},
    {"ScrCmd_BufferFashionName", &LoweringEngine::lower_buffer_fashion_name},
    {"ScrCmd_BufferFashionNameIndef", &LoweringEngine::lower_buffer_fashion_name},
    {"ScrCmd_BufferBackgroundName", &LoweringEngine::lower_buffer_background_name},
    {"ScrCmd_NonNPCMsg", &LoweringEngine::lower_non_npc_msg},
    {"ScrCmd_NPCMsg", &LoweringEngine::lower_non_npc_msg},
    {"ScrCmd_GenderMsgBox", &LoweringEngine::lower_non_npc_msg},
    {"ScrCmd_ScreenShake", &LoweringEngine::lower_screen_shake},
    {"ScrCmd_CasinoGame", &LoweringEngine::lower_casino_game},
    {"ScrCmd_AlphPuzzle", &LoweringEngine::lower_alph_puzzle},
    {"ScrCmd_OpenAlphHiddenRoom", &LoweringEngine::lower_alph_puzzle},
    {"ScrCmd_LaunchSafariAreaCustomizer", &LoweringEngine::lower_launch_safari_area_customizer},
    {"ScrCmd_NonNPCMsgExtern", &LoweringEngine::lower_non_npc_msg_extern},
    {"ScrCmd_MsgBoxExtern", &LoweringEngine::lower_non_npc_msg_extern},
    {"ScrCmd_WaitButton", &LoweringEngine::lower_wait_button},
    {"ScrCmd_WaitButtonOrDpad", &LoweringEngine::lower_wait_button_or_dpad},
    {"ScrCmd_OpenMsg", &LoweringEngine::lower_open_msg},
    {"ScrCmd_CloseMsg", &LoweringEngine::lower_close_msg},
    {"ScrCmd_Call", &LoweringEngine::lower_call},
    {"ScrCmd_Return", &LoweringEngine::lower_return},
    {"ScrCmd_FacePlayer", &LoweringEngine::lower_face_player},
    {"ScrCmd_DirectionSignpost", &LoweringEngine::lower_direction_signpost},
    {"ScrCmd_SetSignpostMap", &LoweringEngine::lower_set_signpost_map},
    {"ScrCmd_SetSignpostAction", &LoweringEngine::lower_set_signpost_action},
    {"ScrCmd_WaitSignpostAction", &LoweringEngine::lower_wait_signpost_action},
    {"ScrCmd_BufferPlayersName", &LoweringEngine::lower_buffer_players_name},
    {"ScrCmd_BufferRivalsName", &LoweringEngine::lower_buffer_players_name},
    {"ScrCmd_BufferFriendsName", &LoweringEngine::lower_buffer_players_name},
    {"ScrCmd_BufferMonSpeciesName", &LoweringEngine::lower_buffer_mon_species_name},
    {"ScrCmd_BufferPartyMonNick", &LoweringEngine::lower_buffer_mon_species_name},
    {"ScrCmd_BufferInt", &LoweringEngine::lower_buffer_int},
    {"ScrCmd_BufferSpeciesName", &LoweringEngine::lower_buffer_int},
    {"ScrCmd_BufferItemNamePlural", &LoweringEngine::lower_buffer_int},
    {"ScrCmd_BufferIntEx", &LoweringEngine::lower_buffer_int_ex},
    {"UnsetPhoneCallTrigger", &LoweringEngine::lower_unset_phone_call_trigger},
    {"ScrCmd_ChooseStarter", &LoweringEngine::lower_choose_starter},
    {"ScrCmd_PlayFanfare", &LoweringEngine::lower_play_fanfare},
    {"ScrCmd_WaitFanfare", &LoweringEngine::lower_wait_fanfare},
    {"ScrCmd_WaitSE", &LoweringEngine::lower_wait_se},
    {"ScrCmd_FadeScreen", &LoweringEngine::lower_fade_screen},
    {"ScrCmd_WaitFade", &LoweringEngine::lower_wait_fade},
    {"ScrCmd_FollowMonRecall", &LoweringEngine::lower_follow_mon_recall},
    {"ScrCmd_WaitFollowingPokemonMovement", &LoweringEngine::lower_wait_following_pokemon_movement},
    {"ScrCmd_FollowingPokemonMovement", &LoweringEngine::lower_following_pokemon_movement},
    {"ScrCmd_FollowMonSpawnReleaseBall", &LoweringEngine::lower_follow_mon_spawn_release_ball},
    {"ScrCmd_FollowMonResetMovement", &LoweringEngine::lower_follow_mon_reset_movement},
    {"ScrCmd_PlaceStarterBallsInElmsLab", &LoweringEngine::lower_place_starter_balls_in_elms_lab},
    {"ScrCmd_TouchscreenMenuHide", &LoweringEngine::lower_touchscreen_menu_hide},
    {"ScrCmd_TouchscreenMenuShow", &LoweringEngine::lower_touchscreen_menu_hide},
    {"ScrCmd_StopSE", &LoweringEngine::lower_stop_se},
    {"ScrCmd_WaitCry", &LoweringEngine::lower_wait_cry},
    {"ScrCmd_StopBGM", &LoweringEngine::lower_stop_bgm},
    {"ScrCmd_ResetBGM", &LoweringEngine::lower_reset_bgm},
    {"ScrCmd_TempBGM", &LoweringEngine::lower_temp_bgm},
    {"ScrCmd_RestartCurrentScript", &LoweringEngine::lower_restart_current_script},
    {"ScrCmd_StartFieldMoveEffect", &LoweringEngine::lower_start_field_move_effect},
    {"ScrCmd_TrainerBattle", &LoweringEngine::lower_trainer_battle},
    {"ScrCmd_SwapPlayerAndFollowMonPositions",
     &LoweringEngine::lower_swap_player_and_follow_mon_positions},
    {"ScrCmd_FollowMonReleaseNextToPlayer",
     &LoweringEngine::lower_follow_mon_release_next_to_player},
    {"ScrCmd_FlashAction", &LoweringEngine::lower_flash_action},
    {"ScrCmd_FlashEffect", &LoweringEngine::lower_flash_effect},
    {"ScrCmd_NonNPCMsgVar", &LoweringEngine::lower_non_npc_msg_var},
    {"ScrCmd_UpdateAvatarState", &LoweringEngine::lower_update_avatar_state},
    {"ScrCmd_BufferItemName", &LoweringEngine::lower_buffer_item_name},
    {"ScrCmd_BufferPocketName", &LoweringEngine::lower_buffer_item_name},
    {"ScrCmd_BufferTMHMMoveName", &LoweringEngine::lower_buffer_item_name},
    {"ScrCmd_BufferMoveName", &LoweringEngine::lower_buffer_item_name},
    {"ScrCmd_BufferItemNameIndef", &LoweringEngine::lower_buffer_item_name},
    {"ScrCmd_StrengthFlagAction", &LoweringEngine::lower_strength_flag_action},
    {"ScrCmd_FollowMonGrowAndShrink", &LoweringEngine::lower_follow_mon_grow_and_shrink},
    {"ScrCmd_CheckEscortMode", &LoweringEngine::lower_check_escort_mode},
    {"ScrCmd_EcruteakGymInit", &LoweringEngine::lower_ecruteak_gym_init},
    {"ScrCmd_CianwoodGymInit", &LoweringEngine::lower_ecruteak_gym_init},
    {"ScrCmd_VioletGymInit", &LoweringEngine::lower_ecruteak_gym_init},
    {"ScrCmd_AzaleaGymInit", &LoweringEngine::lower_ecruteak_gym_init},
    {"ScrCmd_BlackthornGymInit", &LoweringEngine::lower_ecruteak_gym_init},
    {"ScrCmd_MystriStageGymmickInit", &LoweringEngine::lower_ecruteak_gym_init},
    {"ScrCmd_EcruteakGymBindCandleToTrainer",
     &LoweringEngine::lower_ecruteak_gym_bind_candle_to_trainer},
    {"ScrCmd_EcruteakGymUnbindCandleFromTrainer",
     &LoweringEngine::lower_ecruteak_gym_unbind_candle_from_trainer},
    {"ScrCmd_VioletGymElevator", &LoweringEngine::lower_violet_gym_elevator},
    {"ScrCmd_PartySelectUI", &LoweringEngine::lower_party_select_ui},
    {"ScrCmd_ChoosePartyMonForTrade", &LoweringEngine::lower_choose_party_mon_for_trade},
    {"ScrCmd_UnownCircle", &LoweringEngine::lower_unown_circle},
    {"ScrCmd_UpdateMapPropAnimsFromFlag96B",
     &LoweringEngine::lower_update_map_prop_anims_from_flag96_b},
    {"ScrCmd_UpdateDaycareMonObjects", &LoweringEngine::lower_update_daycare_mon_objects},
    {"ScrCmd_GiveTogepiEgg", &LoweringEngine::lower_give_togepi_egg},
    {"ScrCmd_ScriptOverlayCmd", &LoweringEngine::lower_script_overlay_cmd},
    {"ScrCmd_SetAvatarBits", &LoweringEngine::lower_set_avatar_bits},
    {"ScrCmd_Nop", &LoweringEngine::lower_nop},
    {"ScrCmd_Dummy", &LoweringEngine::lower_nop},
    {"ScrCmd_Dummy247", &LoweringEngine::lower_nop},
    {"ScrCmd_FollowMonHopIntoBall", &LoweringEngine::lower_follow_mon_hop_into_ball},
    {"ScrCmd_HealParty", &LoweringEngine::lower_heal_party},
    {"ScrCmd_LeaveOverworld", &LoweringEngine::lower_leave_overworld},
    {"ScrCmd_RestoreOverworld", &LoweringEngine::lower_restore_overworld},
    {"ScrCmd_SetPhoneCallTrigger", &LoweringEngine::lower_set_phone_call_trigger},
    {"ScrCmd_WaitABPress", &LoweringEngine::lower_wait_ab_press},
    {"ScrCmd_BufferUnionRoomAvatarChoices",
     &LoweringEngine::lower_buffer_union_room_avatar_choices},
    {"ScrCmd_WhiteOut", &LoweringEngine::lower_white_out},
    {"ScrCmd_OverworldWhiteOut", &LoweringEngine::lower_white_out},
    {"ScrCmd_EggHatchAnim", &LoweringEngine::lower_egg_hatch_anim},
    {"ScrCmd_GiveRibbon", &LoweringEngine::lower_give_ribbon},
    {"ScrCmd_CheckEventKey", &LoweringEngine::lower_check_event_key},
    {"ScrCmd_SpinObject", &LoweringEngine::lower_spin_object},
    {"ScrCmd_MultiBattle", &LoweringEngine::lower_multi_battle},
    {"ScrCmd_MultichoiceInitStdGmm", &LoweringEngine::lower_multichoice_init_std_gmm},
    {"ScrCmd_MultichoiceInit", &LoweringEngine::lower_multichoice_init_std_gmm},
    {"ScrCmd_MenuInitStdGmm", &LoweringEngine::lower_multichoice_init_std_gmm},
    {"ScrCmd_MenuInit", &LoweringEngine::lower_multichoice_init_std_gmm},
    {"ScrCmd_MultichoiceExec", &LoweringEngine::lower_multichoice_exec},
    {"ScrCmd_MenuExec", &LoweringEngine::lower_multichoice_exec},
    {"ScrCmd_GetPhoneContactMsgIds", &LoweringEngine::lower_get_phone_contact_msg_ids},
    {"ScrCmd_GetPhoneContactRandomGiftBerry",
     &LoweringEngine::lower_get_phone_contact_random_gift_berry},
    {"ScrCmd_GetPhoneContactGiftItem", &LoweringEngine::lower_get_phone_contact_random_gift_berry},
    {"ScrCmd_WildBattle", &LoweringEngine::lower_wild_battle},
    {"ScrCmd_FatefulWildBattle", &LoweringEngine::lower_fateful_wild_battle},
    {"ScrCmd_StaticWildWonOrCaughtCheck", &LoweringEngine::lower_static_wild_won_or_caught_check},
    {"ScrCmd_RocketTrapBattle", &LoweringEngine::lower_rocket_trap_battle},
    {"ScrCmd_AddSpecialGameStat", &LoweringEngine::lower_add_special_game_stat},
    {"ScrCmd_ClosePokemonPicWindow", &LoweringEngine::lower_close_pokemon_pic_window},
    {"ScrCmd_SetObjectMovementType", &LoweringEngine::lower_set_object_movement_type},
    {"ScrCmd_CheckTrainerFlag", &LoweringEngine::lower_check_trainer_flag},
    {"ScrCmd_SetTrainerFlag", &LoweringEngine::lower_set_trainer_flag},
    {"ScrCmd_ClearTrainerFlag", &LoweringEngine::lower_set_trainer_flag},
    {"ScrCmd_HideMoneyBox", &LoweringEngine::lower_hide_money_box},
    {"ScrCmd_HidePointsBox", &LoweringEngine::lower_hide_points_box},
    {"ScrCmd_AddMoney", &LoweringEngine::lower_add_money},
    {"ScrCmd_SubMoneyImmediate", &LoweringEngine::lower_add_money},
    {"ScrCmd_SubMoneyVar", &LoweringEngine::lower_add_money},
    {"ScrCmd_UpdateMoneyBox", &LoweringEngine::lower_update_money_box},
    {"ScrCmd_DoorAnimationLoad", &LoweringEngine::lower_door_animation_load},
    {"ScrCmd_DoorAnimationWait", &LoweringEngine::lower_door_animation_wait},
    {"ScrCmd_DoorAnimationUnload", &LoweringEngine::lower_door_animation_wait},
    {"ScrCmd_AddWaitingIcon", &LoweringEngine::lower_add_waiting_icon},
    {"ScrCmd_RemoveWaitingIcon", &LoweringEngine::lower_add_waiting_icon},
    {"ScrCmd_NatDexFlagAction", &LoweringEngine::lower_nat_dex_flag_action},
    {"ScrCmd_UpdateSafariZoneIGT", &LoweringEngine::lower_update_safari_zone_igt},
    {"ScrCmd_LaunchApricornBoxForKurt", &LoweringEngine::lower_launch_apricorn_box_for_kurt},
    {"ScrCmd_HideSavingsBox", &LoweringEngine::lower_hide_savings_box},
    {"ScrCmd_SetLastTalkedTrainerMovement",
     &LoweringEngine::lower_set_last_talked_trainer_movement},
    {"ScrCmd_LegendCutsceneClearBellAnimBegin",
     &LoweringEngine::lower_legend_cutscene_clear_bell_anim_begin},
    {"ScrCmd_LegendCutsceneClearBellAnimEnd",
     &LoweringEngine::lower_legend_cutscene_clear_bell_anim_begin},
    {"ScrCmd_CheckFlagVar", &LoweringEngine::lower_check_flag_var},
    {"ScrCmd_GetPlayerGender", &LoweringEngine::lower_get_player_gender},
    {"ScrCmd_GiveBadge", &LoweringEngine::lower_give_badge},
    {"ScrCmd_HoldMsg", &LoweringEngine::lower_hold_msg},
    {"ScrCmd_YesNo", &LoweringEngine::lower_yes_no},
    {"ScrCmd_ReopenStartMenuOnEnd", &LoweringEngine::lower_reopen_start_menu_on_end},
    {"ScrCmd_GiveMon", &LoweringEngine::lower_give_mon},
    {"ScrCmd_OpenBallCapsuleEditor", &LoweringEngine::lower_open_ball_capsule_editor},
    {"ScrCmd_OpenHallOfFameShowcase", &LoweringEngine::lower_open_hall_of_fame_showcase},
    {"ScrCmd_OpenMailbox", &LoweringEngine::lower_open_mailbox},
    {"ScrCmd_OpenPhotoAlbum", &LoweringEngine::lower_open_photo_album},
    {"ScrCmd_SetSavedBottomScreenApp", &LoweringEngine::lower_set_saved_bottom_screen_app},
    {"ScrCmd_GiveSpikyEarPichu", &LoweringEngine::lower_give_spiky_ear_pichu},
    {"ScrCmd_RunPhoneCall", &LoweringEngine::lower_run_phone_call},
    {"ScrCmd_NPCTradeEnd", &LoweringEngine::lower_npc_trade_end},
    {"ScrCmd_FollowMonMoveToPlayer", &LoweringEngine::lower_follow_mon_move_to_player},
    {"ScrCmd_RemoveCameraTarget", &LoweringEngine::lower_remove_camera_target},
    {"ScrCmd_ProcessSoundplate", &LoweringEngine::lower_process_soundplate},
    {"ScrCmd_LoadEventSoundEffects", &LoweringEngine::lower_load_event_sound_effects},
    {"ScrCmd_CelebiTimeTravel", &LoweringEngine::lower_celebi_time_travel},
    {"ScrCmd_SinjohFreezeAllModels", &LoweringEngine::lower_sinjoh_freeze_all_models},
    {"ScrCmd_LighthouseLightUp", &LoweringEngine::lower_lighthouse_light_up},
    {"ScrCmd_TownMap", &LoweringEngine::lower_town_map},
    {"ScrCmd_PlayerOnBikeSet", &LoweringEngine::lower_player_on_bike_set},
    {"ScrCmd_SetBikeStateLock", &LoweringEngine::lower_set_bike_state_lock},
    {"ScrCmd_SetSpawn", &LoweringEngine::lower_set_spawn},
    {"ScrCmd_VermilionGymInit", &LoweringEngine::lower_vermilion_gym_init},
    {"ScrCmd_FuchsiaGymInit", &LoweringEngine::lower_fuchsia_gym_init},
    {"ScrCmd_ViridianGymInit", &LoweringEngine::lower_viridian_gym_init},
    {"ScrCmd_VermilionGymLockAction", &LoweringEngine::lower_vermilion_gym_lock_action},
    {"ScrCmd_VermilionGymCanCheck", &LoweringEngine::lower_vermilion_gym_can_check},
    {"ScrCmd_ResampleVermilionGymCans", &LoweringEngine::lower_resample_vermilion_gym_cans},
    {"ScrCmd_SetFollowMonInhibitState", &LoweringEngine::lower_set_follow_mon_inhibit_state},
    {"ScrCmd_SetFlag99A", &LoweringEngine::lower_set_flag99_a},
    {"ScrCmd_PCPropLoadAnimation", &LoweringEngine::lower_pc_prop_load_animation},
    {"ScrCmd_PCPropPowerOn", &LoweringEngine::lower_pc_prop_power_on},
    {"ScrCmd_PCPropPowerOff", &LoweringEngine::lower_pc_prop_power_off},
    {"ScrCmd_BufferTrainerClassName", &LoweringEngine::lower_buffer_trainer_class_name},
    {"ScrCmd_BufferStarterSpeciesName", &LoweringEngine::lower_buffer_starter_species_name},
    {"ScrCmd_BufferMapSecName", &LoweringEngine::lower_buffer_map_sec_name},
    {"ScrCmd_BufferPokeathlonCourseName", &LoweringEngine::lower_buffer_pokeathlon_course_name},
    {"ScrCmd_BufferDeptStoreFloorNo", &LoweringEngine::lower_buffer_dept_store_floor_no},
    {"ScrCmd_MartBuy", &LoweringEngine::lower_mart_buy},
    {"ScrCmd_PokeathlonDailyMart", &LoweringEngine::lower_pokeathlon_daily_mart},
    {"ScrCmd_MartSell", &LoweringEngine::lower_mart_sell},
    {"ScrCmd_RegisterPokegearCard", &LoweringEngine::lower_register_pokegear_card},
    {"ScrCmd_RadioMusicIsPlaying", &LoweringEngine::lower_radio_music_is_playing},
    {"ScrCmd_MysteryGift", &LoweringEngine::lower_mystery_gift},
    {"ScrCmd_MysteryGift", &LoweringEngine::lower_mystery_gift_2},
    {"ScrCmd_LegendCutsceneClearBellRiseFromBag",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneClearBellShimmer",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneMoveCameraTo",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutscenePanCameraTo",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneWaitCameraPan",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneBirdFinalApproach",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneLugiaArrivesEffectBegin",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneLugiaArrivesEffectEnd",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan",
     &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_Cinematic", &LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag},
    {"ScrCmd_ChangeObjectMovement", &LoweringEngine::lower_change_object_movement},
    {"ScrCmd_GetDexEvalResult", &LoweringEngine::lower_get_dex_eval_result},
    {"ScrCmd_PokeathlonDataCardMart", &LoweringEngine::lower_pokeathlon_data_card_mart},
    {"ScrCmd_SetGameClearFlag", &LoweringEngine::lower_set_game_clear_flag},
    {"ScrCmd_GivePokedex", &LoweringEngine::lower_give_pokedex},
    {"ScrCmd_GiveRunningShoes", &LoweringEngine::lower_give_running_shoes},
    {"ScrCmd_PlayHideoutAlarm", &LoweringEngine::lower_play_hideout_alarm},
    {"ScrCmd_SetMysteryGiftActive", &LoweringEngine::lower_set_mystery_gift_active},
    {"ScrCmd_RocketCostumeFlagAction", &LoweringEngine::lower_rocket_costume_flag_action},
    {"ScrCmd_BufferPartyMonSpeciesNameIndef",
     &LoweringEngine::lower_buffer_party_mon_species_name_indef},
    {"ScrCmd_BufferTrainerClassNameIndef", &LoweringEngine::lower_buffer_trainer_class_name_indef},
    {"ScrCmd_ObjectGoTo", &LoweringEngine::lower_object_go_to},
    {"ScrCmd_BGGoTo", &LoweringEngine::lower_object_go_to},
    {"ScrCmd_DirectionGoTo", &LoweringEngine::lower_object_go_to},
    {"ScrCmd_NPCMsgVar", &LoweringEngine::lower_npc_msg_var},
    {"ScrCmd_CatchingTutorial", &LoweringEngine::lower_catching_tutorial},
    {"ScrCmd_BufferDaycareMonNicks", &LoweringEngine::lower_buffer_daycare_mon_nicks},
    {"ScrCmd_BufferBerryName", &LoweringEngine::lower_buffer_berry_name},
    {"ScrCmd_BufferNatureName", &LoweringEngine::lower_buffer_nature_name},
    {"ScrCmd_ResetDaycareEgg", &LoweringEngine::lower_reset_daycare_egg},
    {"ScrCmd_GiveDaycareEgg", &LoweringEngine::lower_give_daycare_egg},
    {"ScrCmd_BufferPartyMonMoveName", &LoweringEngine::lower_buffer_party_mon_move_name},
    {"ScrCmd_DefogAction", &LoweringEngine::lower_defog_action},
    {"ScrCmd_NonNPCMsgEasyChat", &LoweringEngine::lower_non_npc_msg_easy_chat},
    {"ScrCmd_MsgBoxEasyChat", &LoweringEngine::lower_non_npc_msg_easy_chat},
    {"ScrCmd_EnablePokedexFormDetection", &LoweringEngine::lower_enable_pokedex_form_detection},
    {"ScrCmd_LotoIDSet", &LoweringEngine::lower_loto_id_set},
    {"ScrCmd_BufferBoxMonNick", &LoweringEngine::lower_buffer_box_mon_nick},
    {"ScrCmd_LockLastTalked", &LoweringEngine::lower_lock_last_talked},
    {"ScrCmd_ClearKurtApricorn", &LoweringEngine::lower_clear_kurt_apricorn},
    {"ScrCmd_UpdateSavingsBox", &LoweringEngine::lower_update_savings_box},
    {"ScrCmd_PopMomGift", &LoweringEngine::lower_pop_mom_gift},
}};

Result<std::string> LoweringEngine::variable_reference(std::uint32_t value) {
    if (!is_variable(value))
        return Result<std::string>::success(std::to_string(value));
    const auto variable =
        std::lower_bound(operation_.variable_names.begin(), operation_.variable_names.end(), value,
                         [](const SourceScriptName& candidate, std::uint32_t candidate_id) {
                             return candidate.id < candidate_id;
                         });
    if (variable != operation_.variable_names.end() && variable->id == value) {
        const auto id = lua_string_literal(variable->value);
        if (!id)
            return Result<std::string>::failure(id.error());
        return Result<std::string>::success("{ value = \"var\", id = " + id.value() + " }");
    }
    return Result<std::string>::success("{ value = \"var\", id = " + std::to_string(value) + " }");
}

Result<std::string> LoweringEngine::actor_reference(std::uint32_t value) {
    const auto special = [&]() -> std::string {
        switch (value) {
        case 255U:
            return "player";
        case 253U:
            return "partner";
        case 241U:
            return "camera_target";
        case 0x800DU:
            return "last_talked";
        default:
            return {};
        }
    }();
    if (!special.empty())
        return Result<std::string>::success("{ ref = \"actor\", special = \"" + special + "\" }");
    if (is_variable(value)) {
        auto reference = variable_reference(value);
        if (!reference)
            return Result<std::string>::failure(reference.error());
        return Result<std::string>::success("{ ref = \"actor\", mapIndex = " + reference.value() +
                                            " }");
    }
    return Result<std::string>::success("{ ref = \"actor\", mapIndex = " + std::to_string(value) +
                                        " }");
}

Result<std::string> LoweringEngine::direction_reference(std::uint32_t value) {
    if (is_variable(value))
        return variable_reference(value);
    constexpr std::array<std::string_view, 4> directions{"north", "south", "west", "east"};
    if (value >= directions.size())
        return Result<std::string>::failure(invalid("script-member direction is invalid"));
    return Result<std::string>::success("\"" + std::string(directions[value]) + "\"");
}

Result<std::uint32_t> LoweringEngine::member_bank() {
    const auto bank =
        std::lower_bound(operation_.member_banks.begin(), operation_.member_banks.end(), member_id_,
                         [](const SourceScriptBank& candidate, std::uint32_t value) {
                             return candidate.member_id < value;
                         });
    if (bank == operation_.member_banks.end() || bank->member_id != member_id_)
        return Result<std::uint32_t>::failure(
            invalid("script-member message bank is missing for a message operand"));
    return Result<std::uint32_t>::success(bank->bank_id);
}

Result<std::string> LoweringEngine::message_reference(std::uint32_t index) {
    const auto bank = member_bank();
    if (!bank)
        return Result<std::string>::failure(bank.error());
    return lua_string_literal("msg.hgss." + zero_padded(bank.value(), 4) + "." +
                              zero_padded(index, 5));
}

Result<std::string> LoweringEngine::external_message(std::uint32_t index) {
    const auto bank = member_bank();
    if (!bank)
        return Result<std::string>::failure(bank.error());
    return Result<std::string>::success(
        "{ message = \"external\", bank = " + std::to_string(bank.value()) +
        ", id = " + std::to_string(index) + " }");
}

std::string LoweringEngine::sixteenths(std::uint32_t value) {
    std::string text = std::to_string(value / 16U);
    const std::uint32_t remainder = value % 16U;
    if (remainder == 0U)
        return text;
    std::string fraction = std::to_string(remainder * 625U);
    fraction.insert(fraction.begin(), 4U - fraction.size(), '0');
    while (!fraction.empty() && fraction.back() == '0')
        fraction.pop_back();
    return text + "." + fraction;
}

std::optional<std::string_view> LoweringEngine::object_movement_type_name(std::uint32_t selector) {
    static constexpr std::array<std::string_view, 57> movement_types{
        "stationary",
        "player",
        "look_around",
        "wander_around",
        "wander_north_south",
        "wander_west_east",
        "look_north_west",
        "look_north_east",
        "look_south_west",
        "look_south_east",
        "look_north_south_west",
        "look_north_south_east",
        "look_north_west_east",
        "look_south_west_east",
        "look_north",
        "look_south",
        "look_west",
        "look_east",
        "rotate_counterclockwise",
        "rotate_clockwise",
        "walk_back_and_forth",
        "walk_north_east_west_south",
        "walk_east_west_south_north",
        "walk_south_north_east_west",
        "walk_west_south_north_east",
        "walk_west_east_south_north",
        "walk_north_west_east_south",
        "walk_south_north_west_east",
        "walk_east_south_north_west",
        "walk_west_north_south_east",
        "walk_north_south_east_west",
        "walk_east_west_north_south",
        "walk_south_east_west_north",
        "walk_east_north_south_west",
        "walk_north_south_west_east",
        "walk_west_east_north_south",
        "walk_south_west_east_north",
        "walk_north_west_south_east",
        "walk_south_east_north_west",
        "walk_west_south_east_north",
        "walk_east_north_west_south",
        "walk_north_east_south_west",
        "walk_south_west_north_east",
        "walk_west_north_east_south",
        "walk_east_south_west_north",
        "look_north_south",
        "look_west_east",
        "null_slot",
        "follow_player",
        "vs_seeker_spin",
        "follow_partner",
        "disguise_snow",
        "disguise_sand",
        "disguise_rock",
        "disguise_grass",
        "follow_transition_a",
        "follow_transition_b",
    };
    return selector < movement_types.size()
               ? std::optional<std::string_view>{movement_types[selector]}
               : std::nullopt;
}

bool LoweringEngine::is_var_operand(std::uint32_t value) { return is_variable(value); }

std::string LoweringEngine::provenance_suffix(const ScriptInstruction& ins) {
    return ", provenance = { offsets = { [1] = " + std::to_string(ins.offset) +
           " }, opcodes = { [1] = " + std::to_string(ins.opcode) + " } }";
}

Result<LiteralValue> LoweringEngine::variable_literal(std::uint32_t value) {
    if (!is_var_operand(value))
        return Result<LiteralValue>::success(literal_number(value));
    const auto variable =
        std::lower_bound(operation_.variable_names.begin(), operation_.variable_names.end(), value,
                         [](const SourceScriptName& candidate, std::uint32_t candidate_id) {
                             return candidate.id < candidate_id;
                         });
    if (variable != operation_.variable_names.end() && variable->id == value)
        return Result<LiteralValue>::success(literal_record(
            {{"value", literal_string("var")}, {"id", literal_string(variable->value)}}));
    return Result<LiteralValue>::success(
        literal_record({{"value", literal_string("var")}, {"id", literal_number(value)}}));
}

Result<LiteralValue> LoweringEngine::actor_literal(std::uint32_t value) {
    const auto literal_record_of = [](std::vector<std::pair<std::string, LiteralValue>> fields) {
        return Result<LiteralValue>::success(literal_record(std::move(fields)));
    };
    switch (value) {
    case 255U:
        return literal_record_of(
            {{"ref", literal_string("actor")}, {"special", literal_string("player")}});
    case 253U:
        return literal_record_of(
            {{"ref", literal_string("actor")}, {"special", literal_string("partner")}});
    case 241U:
        return literal_record_of(
            {{"ref", literal_string("actor")}, {"special", literal_string("camera_target")}});
    case 0x800DU:
        return literal_record_of(
            {{"ref", literal_string("actor")}, {"special", literal_string("last_talked")}});
    default:
        break;
    }
    if (is_var_operand(value)) {
        auto reference = variable_literal(value);
        if (!reference)
            return Result<LiteralValue>::failure(reference.error());
        return literal_record_of(
            {{"ref", literal_string("actor")}, {"mapIndex", std::move(reference.value())}});
    }
    return literal_record_of(
        {{"ref", literal_string("actor")}, {"mapIndex", literal_number(value)}});
}

Result<LiteralValue> LoweringEngine::direction_literal(std::uint32_t value) {
    if (is_var_operand(value))
        return variable_literal(value);
    constexpr std::array<std::string_view, 4> directions{"north", "south", "west", "east"};
    if (value >= directions.size())
        return Result<LiteralValue>::failure(invalid("script-member direction is invalid"));
    return Result<LiteralValue>::success(literal_string(std::string(directions[value])));
}

Result<LiteralValue> LoweringEngine::message_literal(std::uint32_t index) {
    const auto bank = member_bank();
    if (!bank)
        return Result<LiteralValue>::failure(bank.error());
    return Result<LiteralValue>::success(
        literal_string("msg.hgss." + zero_padded(bank.value(), 4) + "." + zero_padded(index, 5)));
}

Result<LiteralValue> LoweringEngine::raw_literal(std::string_view raw) {
    if (raw == "true")
        return Result<LiteralValue>::success(literal_boolean(true));
    if (raw == "false")
        return Result<LiteralValue>::success(literal_boolean(false));
    if (!raw.empty() && raw.front() == '"') {
        std::string text;
        for (std::size_t index = 1; index + 1U < raw.size(); ++index) {
            if (raw[index] == '\\' && index + 1U < raw.size()) {
                ++index;
                text.push_back(raw[index] == 'n'   ? '\n'
                               : raw[index] == 't' ? '\t'
                               : raw[index] == 'r' ? '\r'
                                                   : raw[index]);
            } else {
                text.push_back(raw[index]);
            }
        }
        return Result<LiteralValue>::success(literal_string(std::move(text)));
    }
    std::int64_t number = 0;
    const auto converted = std::from_chars(raw.data(), raw.data() + raw.size(), number);
    if (converted.ec != std::errc{} || converted.ptr != raw.data() + raw.size())
        return Result<LiteralValue>::failure(invalid("script step raw field is not a literal"));
    return Result<LiteralValue>::success(literal_number(number));
}

Result<std::optional<ScriptStep>> LoweringEngine::lower_simple_step(const ScriptInstruction& ins,
                                                                    std::string_view command) {
    const auto arm = std::lower_bound(script_simple_arms.begin(), script_simple_arms.end(), command,
                                      [](const ScriptSimpleArm& candidate, std::string_view value) {
                                          return candidate.command < value;
                                      });
    if (arm == script_simple_arms.end() || arm->command != command ||
        ins.operands.size() != arm->operand_count)
        return Result<std::optional<ScriptStep>>::success(std::nullopt);
    ScriptStep step{arm->op, {}, {ins.offset}, {ins.opcode}};
    for (const ScriptFieldSpec& field : arm->fields) {
        if (field.name.empty())
            break;
        Result<LiteralValue> value =
            Result<LiteralValue>::failure(invalid("script step field has no value"));
        switch (field.kind) {
        case ScriptOperandKind::variable:
            value = variable_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
            break;
        case ScriptOperandKind::actor:
            value = actor_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
            break;
        case ScriptOperandKind::direction:
            value = direction_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
            break;
        case ScriptOperandKind::message:
            value = message_literal(ins.operands[static_cast<std::size_t>(field.operand)]);
            break;
        case ScriptOperandKind::literal:
            value = Result<LiteralValue>::success(
                literal_number(ins.operands[static_cast<std::size_t>(field.operand)]));
            break;
        case ScriptOperandKind::raw:
            value = raw_literal(field.raw);
            break;
        case ScriptOperandKind::boolean:
            value = Result<LiteralValue>::success(
                literal_boolean(ins.operands[static_cast<std::size_t>(field.operand)] != 0U));
            break;
        case ScriptOperandKind::external_message: {
            const auto bank = member_bank();
            if (!bank) {
                value = Result<LiteralValue>::failure(bank.error());
            } else {
                value = Result<LiteralValue>::success(literal_record(
                    {{"message", literal_string("external")},
                     {"bank", literal_number(bank.value())},
                     {"id",
                      literal_number(ins.operands[static_cast<std::size_t>(field.operand)])}}));
            }
            break;
        }
        }
        if (!value)
            return Result<std::optional<ScriptStep>>::failure(value.error());
        step.fields.push_back({field.name, std::move(value.value())});
    }
    return Result<std::optional<ScriptStep>>::success(std::optional<ScriptStep>{std::move(step)});
}

Result<bool> LoweringEngine::lower_compare_var_to_value(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_CompareVarToValue" || spec->name == "ScrCmd_CompareVarToVar" ||
           spec->name == "ScrCmd_CheckTrainerFlag") &&
          lowering_context.index + 1U < instructions_.size() &&
          instructions_[lowering_context.index + 1U].opcode == 28U &&
          instructions_[lowering_context.index + 1U].branch_target &&
          labels_.find(instructions_[lowering_context.index + 1U].offset) == labels_.end()))
        return Result<bool>::success(false);

    const ScriptInstruction& branch = instructions_[lowering_context.index + 1U];
    const std::uint32_t condition_code = branch.operands.front();
    constexpr std::array<std::string_view, 6> operators{"lt", "eq", "gt", "le", "ge", "ne"};
    if (condition_code >= operators.size() ||
        instruction.operands.size() != (spec->name == "ScrCmd_CheckTrainerFlag" ? 1U : 2U))
        return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
    std::string left_text;
    std::string right_text;
    if (spec->name == "ScrCmd_CheckTrainerFlag") {
        auto trainer = variable_reference(instruction.operands.front());
        if (!trainer)
            return Result<bool>::failure(trainer.error());
        left_text = "{ value = \"flag_value\", flag = { value = \"trainer_flag_id\", trainer = " +
                    trainer.value() + " } }";
        right_text = "1";
    } else {
        auto left = variable_reference(instruction.operands[0]);
        auto right = variable_reference(instruction.operands[1]);
        if (!left || !right)
            return Result<bool>::failure(!left ? left.error() : right.error());
        left_text = left.value();
        right_text = right.value();
    }
    if (!branch.branch_target)
        return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
    const std::string& target = labels_.at(*branch.branch_target);
    bundle_ += "        { op = \"goto_if\", condition = { condition = \"compare\", operator = \"";
    bundle_ += operators[condition_code];
    bundle_ += "\", left = ";
    bundle_ += left_text;
    bundle_ += ", right = ";
    bundle_ += right_text;
    bundle_ += " }, target = \"" + target +
               "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               ", [2] = " + std::to_string(branch.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) +
               ", [2] = " + std::to_string(branch.opcode) + " } } },\n";
    ++lowering_context.index;
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_check_flag(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CheckFlag" && lowering_context.index + 1U < instructions_.size() &&
          instructions_[lowering_context.index + 1U].opcode == 28U &&
          instructions_[lowering_context.index + 1U].branch_target &&
          labels_.find(instructions_[lowering_context.index + 1U].offset) == labels_.end() &&
          !instructions_[lowering_context.index + 1U].operands.empty() &&
          (instructions_[lowering_context.index + 1U].operands.front() == 0U ||
           instructions_[lowering_context.index + 1U].operands.front() == 1U ||
           instructions_[lowering_context.index + 1U].operands.front() == 5U) &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    const ScriptInstruction& branch = instructions_[lowering_context.index + 1U];
    const bool expected = branch.operands.front() == 1U;
    auto flag = variable_reference(instruction.operands.front());
    if (!flag)
        return Result<bool>::failure(flag.error());
    if (!branch.branch_target)
        return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
    const std::string& target = labels_.at(*branch.branch_target);
    bundle_ +=
        "        { op = \"goto_if\", condition = { condition = \"flag\", id = " + flag.value() +
        ", expected = " + (expected ? "true" : "false") + " }, target = \"" + target +
        "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
        ", [2] = " + std::to_string(branch.offset) +
        " }, opcodes = { [1] = " + std::to_string(instruction.opcode) +
        ", [2] = " + std::to_string(branch.opcode) + " } } },\n";
    ++lowering_context.index;
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_npc_msg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_NPCMsg" || spec->name == "ScrCmd_GenderMsgBox" ||
           spec->name == "ScrCmd_NPCMsgVar") &&
          lowering_context.index + 2U < instructions_.size() &&
          instructions_[lowering_context.index + 1U].opcode == 50U &&
          instructions_[lowering_context.index + 2U].opcode == 53U &&
          labels_.find(instructions_[lowering_context.index + 1U].offset) == labels_.end() &&
          labels_.find(instructions_[lowering_context.index + 2U].offset) == labels_.end() &&
          !instruction.operands.empty()))
        return Result<bool>::success(false);

    // NPCMsg/GenderMsgBox/NPCMsgVar + WaitButton + CloseMsg folds to
    // `say`; a label on either consumed instruction keeps the three
    // separate.
    std::string message;
    if (spec->name == "ScrCmd_NPCMsgVar") {
        if (instruction.operands.size() != 1U)
            return Result<bool>::failure(
                invalid("script-member variable message operands are invalid"));
        const auto bank = member_bank();
        auto message_id = variable_reference(instruction.operands.front());
        if (!bank || !message_id)
            return Result<bool>::failure(!bank ? bank.error() : message_id.error());
        message = "{ message = \"external\", bank = " + std::to_string(bank.value()) +
                  ", id = " + message_id.value() + " }";
    } else if (spec->name == "ScrCmd_GenderMsgBox") {
        if (instruction.operands.size() != 2U)
            return Result<bool>::failure(
                invalid("script-member gendered message operands are invalid"));
        auto male = message_reference(instruction.operands[0]);
        auto female = message_reference(instruction.operands[1]);
        if (!male || !female)
            return Result<bool>::failure(!male ? male.error() : female.error());
        message = "{ text = \"gendered_message\", male = " + male.value() +
                  ", female = " + female.value() + " }";
    } else {
        auto reference = message_reference(instruction.operands.front());
        if (!reference)
            return Result<bool>::failure(reference.error());
        message = reference.value();
    }
    const ScriptInstruction& wait_ins = instructions_[lowering_context.index + 1U];
    const ScriptInstruction& close_ins = instructions_[lowering_context.index + 2U];
    bundle_ += "        { op = \"say\", message = " + message +
               ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               ", [2] = " + std::to_string(wait_ins.offset) +
               ", [3] = " + std::to_string(close_ins.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) +
               ", [2] = " + std::to_string(wait_ins.opcode) +
               ", [3] = " + std::to_string(close_ins.opcode) + " } } },\n";
    lowering_context.index += 2U;
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_end(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_End"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"stop\", provenance = { offsets = { [1] = " +
               std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_go_to(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GoTo" && instruction.branch_target))
        return Result<bool>::success(false);

    const std::string& target = labels_.at(*instruction.branch_target);
    bundle_ += "        { op = \"goto\", target = \"" + target +
               "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_call_std(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CallStd"))
        return Result<bool>::success(false);

    if (!instruction.call_target)
        return Result<bool>::success(false);
    const auto target = lua_string_literal(*instruction.call_target);
    if (!target)
        return Result<bool>::failure(target.error());
    bundle_ += "        { op = \"call_common\", target = " + target.value() +
               ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_play_bgm(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PlayBGM"))
        return Result<bool>::success(false);

    if (!instruction.audio_sequence)
        return Result<bool>::success(false);
    auto music = lua_string_literal(*instruction.audio_sequence);
    if (!music)
        return Result<bool>::failure(music.error());
    bundle_ += "        { op = \"play_music\", music = " + music.value() +
               ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_play_se(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PlaySE"))
        return Result<bool>::success(false);

    if (!instruction.audio_sequence)
        return Result<bool>::success(false);
    auto sound = lua_string_literal(*instruction.audio_sequence);
    if (!sound)
        return Result<bool>::failure(sound.error());
    bundle_ += "        { op = \"play_sound\", sound = " + sound.value() +
               ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_Wait"))
        return Result<bool>::success(false);

    if (!instruction.wait_ticks)
        return Result<bool>::success(false);
    bundle_ += "        { op = \"wait_ticks\", ticks = " + std::to_string(*instruction.wait_ticks);
    if (instruction.countdown_variable) {
        const auto variable = lua_string_literal(*instruction.countdown_variable);
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle_ += ", countdownVariable = { value = \"var\", id = " + variable.value() + " }";
    }
    bundle_ += ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_apply_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ApplyMovement"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"apply_movement\", actor = " + instruction.movement_actor +
               ", movement = {";
    for (const std::string& fragment : instruction.movement_fragments)
        bundle_ += " " + fragment + ",";
    bundle_ += " }, provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitMovement"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_movement\", provenance = { offsets = { [1] = " +
               std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_go_to_if(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GoToIf" && instruction.branch_target &&
          !instruction.operands.empty()))
        return Result<bool>::success(false);

    constexpr std::array<std::string_view, 6> operators{"lt", "eq", "gt", "le", "ge", "ne"};
    const std::uint32_t condition_code = instruction.operands.front();
    const std::string_view operator_name =
        condition_code < operators.size() ? operators[condition_code] : "eq";
    const std::string& target = labels_.at(*instruction.branch_target);
    bundle_ += "        { op = \"goto_compared\", operator = \"" + std::string(operator_name) +
               "\", target = \"" + target +
               "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_get_friend_sprite(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GetFriendSprite" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    auto variable = variable_reference(instruction.operands.front());
    if (!variable)
        return Result<bool>::failure(variable.error());
    bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
               ", value = { value = \"friend_sprite_value\" }" +
               ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_check_badge(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CheckBadge" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    const std::uint32_t badge_index = instruction.operands[0];
    if (badge_index >= operation_.badge_keys.size())
        return Result<bool>::failure(invalid("script-member badge index is invalid"));
    auto badge = lua_string_literal(operation_.badge_keys[badge_index]);
    auto badge_result = variable_reference(instruction.operands[1]);
    if (!badge || !badge_result)
        return Result<bool>::failure(!badge ? badge.error() : badge_result.error());
    bundle_ += "        { op = \"check_badge\", badge = " + badge.value() +
               ", result = " + badge_result.value() +
               ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_move_person_facing(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_MovePersonFacing" && instruction.operands.size() == 5U))
        return Result<bool>::success(false);

    auto actor = actor_reference(instruction.operands[0]);
    auto field_x = variable_reference(instruction.operands[1]);
    auto world_y = variable_reference(instruction.operands[2]);
    auto field_z = variable_reference(instruction.operands[3]);
    auto direction = direction_reference(instruction.operands[4]);
    if (!actor || !field_x || !world_y || !field_z || !direction)
        return Result<bool>::failure(!actor     ? actor.error()
                                     : !field_x ? field_x.error()
                                     : !world_y ? world_y.error()
                                     : !field_z ? field_z.error()
                                                : direction.error());
    const std::string provenance =
        ", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
        " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } }";
    bundle_ += "        { op = \"set_object_position\", actor = " + actor.value() +
               ", fieldX = " + field_x.value() + ", worldY = " + world_y.value() +
               ", fieldZ = " + field_z.value() + provenance + " },\n";
    bundle_ += "        { op = \"set_object_facing\", actor = " + actor.value() +
               ", direction = " + direction.value() + provenance + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_compare_var_to_value_2(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_CompareVarToValue" || spec->name == "ScrCmd_CompareVarToVar" ||
           spec->name == "ScrCmd_CheckFlag" || spec->name == "ScrCmd_CheckTrainerFlag") &&
          lowering_context.index + 1U < instructions_.size() &&
          instructions_[lowering_context.index + 1U].opcode == 29U &&
          instructions_[lowering_context.index + 1U].branch_target &&
          labels_.find(instructions_[lowering_context.index + 1U].offset) == labels_.end()))
        return Result<bool>::success(false);

    const ScriptInstruction& branch = instructions_[lowering_context.index + 1U];
    constexpr std::array<std::string_view, 6> operators{"lt", "eq", "gt", "le", "ge", "ne"};
    const std::uint32_t condition_code = branch.operands.empty() ? 99U : branch.operands.front();
    std::string condition;
    if (spec->name == "ScrCmd_CheckTrainerFlag") {
        if (condition_code >= operators.size() || instruction.operands.size() != 1U)
            return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
        auto trainer = variable_reference(instruction.operands.front());
        if (!trainer)
            return Result<bool>::failure(trainer.error());
        condition = "{ condition = \"compare\", operator = \"" +
                    std::string(operators[condition_code]) +
                    "\", left = { value = \"flag_value\", flag = { value = "
                    "\"trainer_flag_id\", trainer = " +
                    trainer.value() + " } }, right = 1 }";
    } else if (spec->name == "ScrCmd_CheckFlag") {
        if (instruction.operands.size() != 1U ||
            (condition_code != 0U && condition_code != 1U && condition_code != 5U))
            return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
        auto flag = variable_reference(instruction.operands.front());
        if (!flag)
            return Result<bool>::failure(flag.error());
        condition = "{ condition = \"flag\", id = " + flag.value() +
                    ", expected = " + (condition_code == 1U ? "true" : "false") + " }";
    } else {
        if (condition_code >= operators.size() || instruction.operands.size() != 2U)
            return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
        auto left = variable_reference(instruction.operands[0]);
        auto right = variable_reference(instruction.operands[1]);
        if (!left || !right)
            return Result<bool>::failure(!left ? left.error() : right.error());
        condition = "{ condition = \"compare\", operator = \"" +
                    std::string(operators[condition_code]) + "\", left = " + left.value() +
                    ", right = " + right.value() + " }";
    }
    if (!branch.branch_target)
        return Result<bool>::failure(invalid("script-member conditional operands are invalid"));
    const std::string& target = labels_.at(*branch.branch_target);
    bundle_ += "        { op = \"if\", condition = ";
    bundle_ += condition;
    bundle_ += ", provenance = { offsets = { [1] = ";
    bundle_ += std::to_string(instruction.offset);
    bundle_ += ", [2] = ";
    bundle_ += std::to_string(branch.offset);
    bundle_ += " }, opcodes = { [1] = ";
    bundle_ += std::to_string(instruction.opcode);
    bundle_ += ", [2] = ";
    bundle_ += std::to_string(branch.opcode);
    bundle_ += " } }, yes = { { op = \"call\", target = \"";
    bundle_ += target;
    bundle_ += "\" } }, no = {} },\n";
    ++lowering_context.index;
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_lock_all(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_LockAll" || spec->name == "ScrCmd_FollowMonFacePlayer" ||
           spec->name == "ScrCmd_FollowMonInteract")))
        return Result<bool>::success(false);

    bundle_ += std::string("        { op = \"") +
               (spec->name == "ScrCmd_LockAll"               ? "lock_all"
                : spec->name == "ScrCmd_FollowMonFacePlayer" ? "follower_face_player"
                                                             : "follower_interact") +
               "\", provenance = { offsets = { [1] = " + std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_release_all(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ReleaseAll"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"release_all\", provenance = { offsets = { [1] = " +
               std::to_string(instruction.offset) +
               " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
    bundle_ += "        { op = \"yield_tick\" },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_flag_unk975(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_SetFlagUnk975" || spec->name == "ScrCmd_ClearFlagUnk975") &&
          instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += std::string("        { op = \"") +
               (spec->name == "ScrCmd_SetFlagUnk975" ? "set_flag" : "clear_flag") +
               "\", flag = \"FLAG_UNK_975\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_random_chance(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RandomChance" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    // Byte limit first, then the result pointer (ScrCmd_RandomChance
    // reads the limit first); the limit is a literal operand.
    auto chance_result = variable_reference(instruction.operands[1]);
    if (!chance_result)
        return Result<bool>::failure(chance_result.error());
    bundle_ +=
        "        { op = \"random_chance\", chance = " + std::to_string(instruction.operands[0]) +
        ", result = " + chance_result.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_fashion_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_BufferFashionName" ||
           spec->name == "ScrCmd_BufferFashionNameIndef") &&
          instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ +=
        std::string("        { op = \"buffer_text\", slot = ") +
        std::to_string(instruction.operands[0]) + ", value = { text = \"" +
        (spec->name == "ScrCmd_BufferFashionName" ? "fashion_name" : "fashion_name_indefinite") +
        "\", value = " + value.value() + " }" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_background_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferBackgroundName" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"background_name\", value = " + value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    bundle_ += "        { op = \"yield_tick\" },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_non_npc_msg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_NonNPCMsg" || spec->name == "ScrCmd_NPCMsg" ||
           spec->name == "ScrCmd_GenderMsgBox") &&
          !instruction.operands.empty()))
        return Result<bool>::success(false);

    std::string message;
    if (spec->name == "ScrCmd_GenderMsgBox") {
        if (instruction.operands.size() != 2U)
            return Result<bool>::failure(
                invalid("script-member gendered message operands are invalid"));
        auto male = message_reference(instruction.operands[0]);
        auto female = message_reference(instruction.operands[1]);
        if (!male || !female)
            return Result<bool>::failure(!male ? male.error() : female.error());
        message = "{ text = \"gendered_message\", male = " + male.value() +
                  ", female = " + female.value() + " }";
    } else {
        auto reference = message_reference(instruction.operands.front());
        if (!reference)
            return Result<bool>::failure(reference.error());
        message = reference.value();
    }
    bundle_ += "        { op = \"message\", message = " + message +
               ", waitForPrint = " + (spec->name == "ScrCmd_NonNPCMsg" ? "false" : "true") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_screen_shake(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ScreenShake" && instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    const auto variable_shaped = [](std::uint32_t value) {
        return (value >= 0x4000U && value < 0x4400U) || (value >= 0x8000U && value < 0x8100U);
    };
    if (variable_shaped(instruction.operands[0]) || variable_shaped(instruction.operands[1]) ||
        variable_shaped(instruction.operands[2]) || variable_shaped(instruction.operands[3])) {
        emitted_unsupported_[lowering_context.index] = true;
        bundle_ += "        { op = \"unsupported\", command = 561, arguments = {";
        for (std::size_t operand = 0; operand < instruction.operands.size(); ++operand)
            bundle_ += " [" + std::to_string(operand + 1U) +
                       "] = " + std::to_string(instruction.operands[operand]) + ",";
        bundle_ += " }, sourceOffset = " + std::to_string(instruction.offset) +
                   ", reason = \"ScrCmd_ScreenShake variable shake operands are unsupported\"";
        bundle_ += provenance_suffix(instruction) + " },\n";
    } else {
        bundle_ += "        { op = \"shake_camera\", amplitudeX = " +
                   std::to_string(instruction.operands[0]) +
                   ", amplitudeY = " + std::to_string(instruction.operands[1]) +
                   ", count = " + std::to_string(instruction.operands[2]) +
                   ", intervalTicks = " + std::to_string(instruction.operands[3]) +
                   provenance_suffix(instruction) + " },\n";
    }
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_casino_game(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CasinoGame" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    if (instruction.operands[0] > 255U || instruction.operands[1] > 1U)
        return Result<bool>::failure(invalid("script-member casino game operands are invalid"));
    bundle_ +=
        "        { op = \"voltorb_flip\", machine = " + std::to_string(instruction.operands[0]) +
        ", city = " + std::to_string(instruction.operands[1]) + provenance_suffix(instruction) +
        " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_alph_puzzle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_AlphPuzzle" || spec->name == "ScrCmd_OpenAlphHiddenRoom") &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    if (instruction.operands[0] > 3U)
        return Result<bool>::failure(invalid("script-member alph application id is invalid"));
    bundle_ += std::string("        { op = \"") +
               (spec->name == "ScrCmd_AlphPuzzle" ? "alph_puzzle\", puzzleId = "
                                                  : "alph_inscription\", clueId = ") +
               std::to_string(instruction.operands[0]) + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_launch_safari_area_customizer(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LaunchSafariAreaCustomizer"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"safari_area_customizer\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_non_npc_msg_extern(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_NonNPCMsgExtern" || spec->name == "ScrCmd_MsgBoxExtern") &&
          instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto bank = variable_reference(instruction.operands[0]);
    auto entry = variable_reference(instruction.operands[1]);
    if (!bank || !entry)
        return Result<bool>::failure(!bank ? bank.error() : entry.error());
    bundle_ +=
        "        { op = \"message\", message = { message = \"external\", bank = " + bank.value() +
        ", id = " + entry.value() +
        " }, waitForPrint = " + (spec->name == "ScrCmd_MsgBoxExtern" ? "true" : "false") +
        provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_button(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitButton"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_input\", buttons = { [1] = \"a\", [2] = \"b\" }"
               ", allowDpad = true, turnPlayerOnDpad = true" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_button_or_dpad(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitButtonOrDpad"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_input\", buttons = { [1] = \"a\", [2] = \"b\" }"
               ", allowDpad = true, turnPlayerOnDpad = false" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_open_msg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_OpenMsg"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"open_message\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_close_msg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CloseMsg"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"close_message\", erase = true" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_call(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_Call" && instruction.cfg_target && *instruction.cfg_target >= 0 &&
          *instruction.cfg_target <= std::numeric_limits<std::uint32_t>::max() &&
          labels_.find(static_cast<std::uint32_t>(*instruction.cfg_target)) != labels_.end()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"call\", target = \"" +
               labels_.at(static_cast<std::uint32_t>(*instruction.cfg_target)) + "\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_return(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_Return"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"return\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_face_player(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FacePlayer"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"face_player\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_direction_signpost(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_DirectionSignpost" && instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    // The fourth operand is audited unused by the source handler
    // and is erased from the semantic node.
    auto message = external_message(instruction.operands[0]);
    if (!message)
        return Result<bool>::failure(message.error());
    bundle_ += "        { op = \"signpost_direction\", message = " + message.value() +
               ", sourceAppearance = { game = \"hgss\", type = " +
               std::to_string(instruction.operands[1]) +
               ", map = " + std::to_string(instruction.operands[2]) + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_signpost_map(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetSignpostMap" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"signpost_set\", sourceAppearance = { game = \"hgss\", type = " +
               std::to_string(instruction.operands[0]) +
               ", map = " + std::to_string(instruction.operands[1]) + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_signpost_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetSignpostAction" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    // Pinned MAPSIGNCOMMAND_* codes 0..4 (signpost_commands catalog).
    constexpr std::array<std::string_view, 5> commands{"nop", "show", "wipe_out", "wipe_in",
                                                       "hide"};
    if (instruction.operands.front() >= commands.size())
        return Result<bool>::failure(invalid("script-member signpost command code is invalid"));
    bundle_ += std::string("        { op = \"signpost_command\", command = \"") +
               std::string(commands[instruction.operands.front()]) + "\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_signpost_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitSignpostAction"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_signpost_action\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_players_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_BufferPlayersName" || spec->name == "ScrCmd_BufferRivalsName" ||
           spec->name == "ScrCmd_BufferFriendsName") &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    const std::string_view text = spec->name == "ScrCmd_BufferPlayersName"  ? "player_name"
                                  : spec->name == "ScrCmd_BufferRivalsName" ? "rival_name"
                                                                            : "friend_name";
    bundle_ +=
        "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands.front()) +
        ", value = { text = \"" + std::string(text) + "\" }" + provenance_suffix(instruction) +
        " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_mon_species_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_BufferMonSpeciesName" ||
           spec->name == "ScrCmd_BufferPartyMonNick") &&
          instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto position = variable_reference(instruction.operands[1]);
    if (!position)
        return Result<bool>::failure(position.error());
    const std::string_view text =
        spec->name == "ScrCmd_BufferMonSpeciesName" ? "party_species_name" : "party_nickname";
    bundle_ +=
        "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands.front()) +
        ", value = { text = \"" + std::string(text) + "\", position = " + position.value() + " }" +
        provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_int(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_BufferInt" || spec->name == "ScrCmd_BufferSpeciesName" ||
           spec->name == "ScrCmd_BufferItemNamePlural") &&
          instruction.operands.size() >= 2U &&
          (spec->name == "ScrCmd_BufferSpeciesName" || instruction.operands.size() == 2U)))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    const std::string_view text = spec->name == "ScrCmd_BufferInt"           ? "integer"
                                  : spec->name == "ScrCmd_BufferSpeciesName" ? "species_name"
                                                                             : "item_name_plural";
    bundle_ += std::string("        { op = \"buffer_text\", slot = ") +
               std::to_string(instruction.operands[0]) + ", value = { text = \"" +
               std::string(text) + "\", value = " + value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_int_ex(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferIntEx" && instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    const std::uint32_t mode = instruction.operands[2];
    if (mode > 2U)
        return Result<bool>::failure(invalid("script-member integer printing mode is invalid"));
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"integer\", value = " + value.value();
    if (mode != 0U)
        bundle_ += ", width = " + std::to_string(instruction.operands[3]) + ", pad = \"" +
                   (mode == 1U ? "space" : "zero") + "\"";
    bundle_ += " }" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_unset_phone_call_trigger(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "UnsetPhoneCallTrigger" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    if (instruction.operands.front() > 255U)
        return Result<bool>::failure(invalid("script-member phone trigger slot is invalid"));
    bundle_ += "        { op = \"pokegear_set_trigger\", trigger = \"gear.trigger." +
               std::to_string(instruction.operands.front()) + "\", active = false" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_choose_starter(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ChooseStarter"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"choose_starter\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_play_fanfare(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PlayFanfare" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    std::string fanfare_text;
    if (instruction.audio_sequence) {
        auto fanfare_name = lua_string_literal(*instruction.audio_sequence);
        if (!fanfare_name)
            return Result<bool>::failure(fanfare_name.error());
        fanfare_text = fanfare_name.value();
    } else {
        auto fanfare = variable_reference(instruction.operands.front());
        if (!fanfare)
            return Result<bool>::failure(fanfare.error());
        fanfare_text = fanfare.value();
    }
    bundle_ += "        { op = \"play_fanfare\", fanfare = " + fanfare_text +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_fanfare(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitFanfare"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_fanfare\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_se(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitSE" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    std::string sound_text;
    if (instruction.audio_sequence) {
        auto sound_name = lua_string_literal(*instruction.audio_sequence);
        if (!sound_name)
            return Result<bool>::failure(sound_name.error());
        sound_text = sound_name.value();
    } else {
        auto sound = variable_reference(instruction.operands.front());
        if (!sound)
            return Result<bool>::failure(sound.error());
        sound_text = sound.value();
    }
    bundle_ += "        { op = \"wait_sound\", sound = " + sound_text +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_fade_screen(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FadeScreen" && instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    const std::string_view direction = instruction.operands[2] == 0U   ? "out"
                                       : instruction.operands[2] == 1U ? "in"
                                                                       : "";
    const std::string_view color = instruction.operands[3] == 0U       ? "black"
                                   : instruction.operands[3] == 32767U ? "white"
                                                                       : "";
    if (direction.empty() || color.empty())
        return Result<bool>::failure(invalid("script-member fade screen operands are invalid"));
    bundle_ +=
        "        { op = \"fade_screen\", duration = " + std::to_string(instruction.operands[0]) +
        ", speed = " + std::to_string(instruction.operands[1]) + ", direction = \"" +
        std::string(direction) + "\", color = \"" + std::string(color) + "\"" +
        provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_fade(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitFade"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_fade\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_follow_mon_recall(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonRecall"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"follower_recall\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_wait_following_pokemon_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitFollowingPokemonMovement"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"follower_wait\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_following_pokemon_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowingPokemonMovement" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    // Pinned object-movement types (HgssObjectMovement SOURCE_TYPES):
    // only the three follower modes are valid selectors here.
    const std::string_view movement_type =
        instruction.operands.front() == 48U   ? "follow_player"
        : instruction.operands.front() == 55U ? "follow_transition_a"
        : instruction.operands.front() == 56U ? "follow_transition_b"
                                              : "";
    if (movement_type.empty())
        return Result<bool>::failure(
            invalid("script-member follower movement selector is not a follower mode"));
    bundle_ += "        { op = \"follower_set_movement_type\", movementType = \"" +
               std::string(movement_type) + "\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_follow_mon_spawn_release_ball(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonSpawnReleaseBall"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"follower_transition\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_follow_mon_reset_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonResetMovement"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"follower_reset_movement\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_place_starter_balls_in_elms_lab(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PlaceStarterBallsInElmsLab"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"place_starter_balls\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_touchscreen_menu_hide(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_TouchscreenMenuHide" ||
           spec->name == "ScrCmd_TouchscreenMenuShow")))
        return Result<bool>::success(false);

    bundle_ += std::string("        { op = \"set_auxiliary_ui_visible\", visible = ") +
               (spec->name == "ScrCmd_TouchscreenMenuShow" ? "true" : "false") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_stop_se(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_StopSE" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    std::string sound_text;
    if (instruction.audio_sequence) {
        auto sound_name = lua_string_literal(*instruction.audio_sequence);
        if (!sound_name)
            return Result<bool>::failure(sound_name.error());
        sound_text = sound_name.value();
    } else {
        auto sound = variable_reference(instruction.operands.front());
        if (!sound)
            return Result<bool>::failure(sound.error());
        sound_text = sound.value();
    }
    bundle_ += "        { op = \"stop_sound\", sound = " + sound_text +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_cry(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitCry"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_cry\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_stop_bgm(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_StopBGM"))
        return Result<bool>::success(false);

    // The pinned StopBGM ignores its operand entirely.
    bundle_ += "        { op = \"stop_music\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_reset_bgm(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ResetBGM"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"reset_music\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_temp_bgm(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_TempBGM" && instruction.operands.size() == 1U &&
          instruction.audio_sequence))
        return Result<bool>::success(false);

    const auto music = lua_string_literal(*instruction.audio_sequence);
    if (!music)
        return Result<bool>::failure(music.error());
    bundle_ += "        { op = \"temporary_music\", music = " + music.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_restart_current_script(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RestartCurrentScript"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"signal_caller\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_start_field_move_effect(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_StartFieldMoveEffect" && instruction.operands.size() == 2U &&
          instruction.operands[0] <= 5U &&
          ((instruction.operands[1] >= 0x4000U && instruction.operands[1] < 0x4400U) ||
           (instruction.operands[1] >= 0x8000U && instruction.operands[1] < 0x8100U))))
        return Result<bool>::success(false);

    auto done = variable_reference(instruction.operands[1]);
    if (!done)
        return Result<bool>::failure(done.error());
    bundle_ += "        { op = \"field_move_effect\", effect = " +
               std::to_string(instruction.operands[0]) + ", done = " + done.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_trainer_battle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_TrainerBattle" && instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    auto trainer = variable_reference(instruction.operands[0]);
    auto trainer2 = variable_reference(instruction.operands[1]);
    if (!trainer || !trainer2)
        return Result<bool>::failure(!trainer ? trainer.error() : trainer2.error());
    bundle_ += "        { op = \"battle_launch\", kind = \"trainer\", details = { trainer = " +
               trainer.value() + ", trainer2 = " + trainer2.value() +
               ", healOnLoss = " + std::to_string(instruction.operands[2]) +
               ", followSlot = " + std::to_string(instruction.operands[3]) + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_swap_player_and_follow_mon_positions(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SwapPlayerAndFollowMonPositions" &&
          instruction.operands.size() == 1U && instruction.operands.front() == 1U))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"follower_swap_with_player\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_follow_mon_release_next_to_player(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonReleaseNextToPlayer"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"follower_release_next_to_player\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_flash_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FlashAction" && !instruction.operands.empty() &&
          instruction.operands.front() <= 2U &&
          (instruction.operands.front() < 2U || instruction.operands.size() == 2U)))
        return Result<bool>::success(false);

    const std::uint32_t mode = instruction.operands.front();
    if (mode == 2U) {
        auto variable = variable_reference(instruction.operands[1]);
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
                   ", value = { value = \"flag_value\", flag = \"FLAG_SYS_FLASH\" }" +
                   provenance_suffix(instruction) + " },\n";
    } else {
        bundle_ += std::string("        { op = \"") + (mode == 0U ? "clear_flag" : "set_flag") +
                   "\", flag = \"FLAG_SYS_FLASH\"" + provenance_suffix(instruction) + " },\n";
    }
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_flash_effect(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FlashEffect"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"change_weather\", weatherId = 12" +
               provenance_suffix(instruction) + " },\n";
    bundle_ += "        { op = \"yield_tick\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_non_npc_msg_var(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_NonNPCMsgVar" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    const auto bank = member_bank();
    auto message_id = variable_reference(instruction.operands.front());
    if (!bank || !message_id)
        return Result<bool>::failure(!bank ? bank.error() : message_id.error());
    bundle_ += "        { op = \"message\", message = { message = \"external\", bank = " +
               std::to_string(bank.value()) + ", id = " + message_id.value() +
               " }, waitForPrint = false" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_update_avatar_state(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UpdateAvatarState"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"apply_avatar_transitions\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_item_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_BufferItemName" || spec->name == "ScrCmd_BufferPocketName" ||
           spec->name == "ScrCmd_BufferTMHMMoveName" || spec->name == "ScrCmd_BufferMoveName" ||
           spec->name == "ScrCmd_BufferItemNameIndef") &&
          instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    const std::string_view text = spec->name == "ScrCmd_BufferItemName"       ? "item_name"
                                  : spec->name == "ScrCmd_BufferPocketName"   ? "pocket_name"
                                  : spec->name == "ScrCmd_BufferTMHMMoveName" ? "tmhm_move_name"
                                  : spec->name == "ScrCmd_BufferMoveName"     ? "move_name"
                                                                          : "item_name_indefinite";
    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"" + std::string(text) + "\", value = " + value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_strength_flag_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_StrengthFlagAction" && !instruction.operands.empty() &&
          instruction.operands.front() <= 2U &&
          (instruction.operands.front() < 2U || instruction.operands.size() == 2U)))
        return Result<bool>::success(false);

    const std::uint32_t mode = instruction.operands.front();
    if (mode == 2U) {
        auto variable = variable_reference(instruction.operands[1]);
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
                   ", value = { value = \"flag_value\", flag = \"FLAG_STRENGTH_ACTIVE\" }" +
                   provenance_suffix(instruction) + " },\n";
    } else {
        bundle_ += std::string("        { op = \"") + (mode == 0U ? "clear_flag" : "set_flag") +
                   "\", flag = \"FLAG_STRENGTH_ACTIVE\"" + provenance_suffix(instruction) + " },\n";
    }
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_follow_mon_grow_and_shrink(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonGrowAndShrink"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"follower_gesture\", gesture = \"grow_shrink\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_check_escort_mode(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CheckEscortMode" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    auto variable = variable_reference(instruction.operands.front());
    if (!variable)
        return Result<bool>::failure(variable.error());
    bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
               ", value = { value = \"flag_value\", flag = \"FLAG_HAVE_FOLLOWER\" }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_ecruteak_gym_init(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_EcruteakGymInit" || spec->name == "ScrCmd_CianwoodGymInit" ||
           spec->name == "ScrCmd_VioletGymInit" || spec->name == "ScrCmd_AzaleaGymInit" ||
           spec->name == "ScrCmd_BlackthornGymInit" ||
           spec->name == "ScrCmd_MystriStageGymmickInit")))
        return Result<bool>::success(false);

    const std::string_view kind = spec->name == "ScrCmd_EcruteakGymInit"     ? "ecruteak"
                                  : spec->name == "ScrCmd_CianwoodGymInit"   ? "cianwood"
                                  : spec->name == "ScrCmd_VioletGymInit"     ? "violet"
                                  : spec->name == "ScrCmd_AzaleaGymInit"     ? "azalea"
                                  : spec->name == "ScrCmd_BlackthornGymInit" ? "blackthorn"
                                                                             : "sinjoh";
    bundle_ += "        { op = \"gym_init\", kind = \"" + std::string(kind) + "\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_ecruteak_gym_bind_candle_to_trainer(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_EcruteakGymBindCandleToTrainer"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_candle_bind\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_ecruteak_gym_unbind_candle_from_trainer(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_EcruteakGymUnbindCandleFromTrainer"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_candle_unbind\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_violet_gym_elevator(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_VioletGymElevator"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_elevator\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_party_select_ui(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PartySelectUI"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"party_select\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_choose_party_mon_for_trade(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ChoosePartyMonForTrade"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"party_select\", policy = \"npc_trade\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_unown_circle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UnownCircle"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"sinjoh_unown_circle\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_update_map_prop_anims_from_flag96_b(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UpdateMapPropAnimsFromFlag96B"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"rocket_power_props\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_update_daycare_mon_objects(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UpdateDaycareMonObjects"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"daycare_update_objects\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_togepi_egg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveTogepiEgg"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"give_togepi_egg\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_script_overlay_cmd(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ScriptOverlayCmd"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"noop\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_avatar_bits(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetAvatarBits" && instruction.operands.size() == 1U &&
          (instruction.operands.front() & 0x8U) == 0U))
        return Result<bool>::success(false);

    // Pinned player-avatar queue mask (player_avatar catalog):
    // source bits in order, bit 3's movement side effect unmodeled
    // (handled above by falling through to the unsupported node).
    constexpr std::array<std::string_view, 15> transitions{
        "walking",    "cycling",        "surfing",      "",       "watering", "fishing",
        "poketch",    "saving",         "heal",         "ladder", "rocket",   "rocket_heal",
        "pokeathlon", "apricorn_shake", "rocket_saving"};
    const std::uint32_t mask = instruction.operands.front();
    for (std::size_t bit = 0; bit < transitions.size(); ++bit) {
        if ((mask & (1U << bit)) != 0U && !transitions[bit].empty())
            bundle_ += "        { op = \"queue_avatar_transition\", transition = \"" +
                       std::string(transitions[bit]) + "\"" + provenance_suffix(instruction) +
                       " },\n";
    }
    bundle_ += "        { op = \"yield_tick\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_nop(LoweringContext& lowering_context) {
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_Nop" || spec->name == "ScrCmd_Dummy" ||
           spec->name == "ScrCmd_Dummy247")))
        return Result<bool>::success(false);

    // Oracle erasure: Nop/Dummy instructions_ emit no step.
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_follow_mon_hop_into_ball(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonHopIntoBall"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"follower_hop_into_ball\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_heal_party(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_HealParty"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"heal_party\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_leave_overworld(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LeaveOverworld"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"overworld_leave\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_restore_overworld(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RestoreOverworld"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"restore_overworld\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_phone_call_trigger(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetPhoneCallTrigger" && instruction.operands.size() == 2U &&
          instruction.operands[0] <= 255U && instruction.operands[1] <= 255U))
        return Result<bool>::success(false);

    // The second byte is the ring-soon hurry, never an on/off
    // switch: this opcode always sets the trigger.
    bundle_ += "        { op = \"pokegear_set_trigger\", trigger = \"gear.trigger." +
               std::to_string(instruction.operands[0]) + "\", active = true, ringSoon = " +
               std::string(instruction.operands[1] != 0U ? "true" : "false") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wait_ab_press(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WaitABPress"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"wait_input\", buttons = { [1] = \"a\", [2] = \"b\" }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_buffer_union_room_avatar_choices(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferUnionRoomAvatarChoices"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"buffer_union_avatar_choices\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_white_out(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_WhiteOut" || spec->name == "ScrCmd_OverworldWhiteOut")))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"whiteout\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_egg_hatch_anim(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_EggHatchAnim"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"egg_hatch_anim\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_ribbon(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveRibbon" && instruction.operands.size() == 2U &&
          instruction.operands[1] <= 255U &&
          instruction.operands[1] < operation_.ribbon_fields.size()))
        return Result<bool>::success(false);

    auto slot = variable_reference(instruction.operands[0]);
    if (!slot)
        return Result<bool>::failure(slot.error());
    const auto& ribbon = operation_.ribbon_fields[instruction.operands[1]];
    auto field_name = lua_string_literal(ribbon.bit_group);
    if (!field_name)
        return Result<bool>::failure(field_name.error());
    bundle_ += "        { op = \"give_ribbon\", slot = " + slot.value() +
               ", ribbonField = " + field_name.value() +
               ", ribbonBit = " + std::to_string(ribbon.bit) + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_check_event_key(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CheckEventKey" && instruction.operands.size() == 2U &&
          instruction.operands[0] < operation_.event_keys.size()))
        return Result<bool>::success(false);

    auto result_ref = variable_reference(instruction.operands[1]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    const auto& event_key = operation_.event_keys[instruction.operands[0]];
    auto variable_name = lua_string_literal(event_key.variable);
    if (!variable_name)
        return Result<bool>::failure(variable_name.error());
    bundle_ += "        { op = \"check_event_key\", variable = " + variable_name.value() +
               ", magic = " + std::to_string(event_key.magic) + ", result = " + result_ref.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_spin_object(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SpinObject" && instruction.operands.size() == 5U &&
          !is_var_operand(instruction.operands[3]) && !is_var_operand(instruction.operands[4])))
        return Result<bool>::success(false);

    auto actor = actor_reference(instruction.operands[0]);
    auto cycles = variable_reference(instruction.operands[1]);
    auto degrees = variable_reference(instruction.operands[2]);
    if (!actor || !cycles || !degrees)
        return Result<bool>::failure(!actor    ? actor.error()
                                     : !cycles ? cycles.error()
                                               : degrees.error());
    bundle_ += "        { op = \"actor_oscillate\", actor = " + actor.value() +
               ", cycles = " + cycles.value() + ", degreesPerTick = " + degrees.value() +
               ", amplitudeX = " + sixteenths(instruction.operands[3]) +
               ", amplitudeZ = " + sixteenths(instruction.operands[4]) +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_multi_battle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_MultiBattle" && instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    auto partner = variable_reference(instruction.operands[0]);
    auto trainer = variable_reference(instruction.operands[1]);
    auto trainer2 = variable_reference(instruction.operands[2]);
    if (!partner || !trainer || !trainer2)
        return Result<bool>::failure(!partner   ? partner.error()
                                     : !trainer ? trainer.error()
                                                : trainer2.error());
    bundle_ += "        { op = \"battle_launch\", kind = \"trainer\", details = { partner = " +
               partner.value() + ", trainer = " + trainer.value() +
               ", trainer2 = " + trainer2.value() +
               ", followSlot = " + std::to_string(instruction.operands[3]) + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_multichoice_init_std_gmm(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_MultichoiceInitStdGmm" || spec->name == "ScrCmd_MultichoiceInit" ||
           spec->name == "ScrCmd_MenuInitStdGmm" || spec->name == "ScrCmd_MenuInit") &&
          instruction.operands.size() == 5U))
        return Result<bool>::success(false);

    const bool multichoice = spec->name.starts_with("ScrCmd_Multichoice");
    const bool script_source =
        spec->name == "ScrCmd_MultichoiceInit" || spec->name == "ScrCmd_MenuInit";
    auto result_ref = variable_reference(instruction.operands[4]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    std::string message_source;
    if (script_source) {
        auto bank = member_bank();
        if (!bank)
            return Result<bool>::failure(bank.error());
        message_source = "{ kind = \"script\", bank = " + std::to_string(bank.value()) + " }";
    } else {
        message_source = "\"standard\"";
    }
    bundle_ += "        { op = \"menu_begin\"";
    if (multichoice)
        bundle_ += ", kind = \"multichoice\", tileX = " + std::to_string(instruction.operands[0]) +
                   ", tileY = " + std::to_string(instruction.operands[1]);
    bundle_ += ", messageSource = " + message_source +
               ", initialCursor = " + std::to_string(instruction.operands[2]) +
               ", cancellable = " + std::string(instruction.operands[3] != 0U ? "true" : "false") +
               // Only the multichoice family carries the source B-cancel
               // result; in the list family B picks the last row, which the
               // menu host resolves when no value is carried.
               std::string(multichoice ? ", cancelValue = 65534" : "") +
               ", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_multichoice_exec(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_MultichoiceExec" || spec->name == "ScrCmd_MenuExec")))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"menu_exec\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_get_phone_contact_msg_ids(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GetPhoneContactMsgIds" && instruction.operands.size() == 3U))
        return Result<bool>::success(false);

    if (instruction.operands[0] > 4U)
        return Result<bool>::failure(invalid("script-member phone message kind is invalid"));
    auto contact = variable_reference(0x4010U);
    auto bank = variable_reference(instruction.operands[1]);
    auto entry = variable_reference(instruction.operands[2]);
    if (!contact || !bank || !entry)
        return Result<bool>::failure(!contact ? contact.error()
                                     : !bank  ? bank.error()
                                              : entry.error());
    bundle_ += "        { op = \"phone_contact_message\", contact = " + contact.value() +
               ", kind = " + std::to_string(instruction.operands[0]) + ", bank = " + bank.value() +
               ", entry = " + entry.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_get_phone_contact_random_gift_berry(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_GetPhoneContactRandomGiftBerry" ||
           spec->name == "ScrCmd_GetPhoneContactGiftItem") &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    auto contact = variable_reference(0x4010U);
    auto result_ref = variable_reference(instruction.operands.front());
    if (!contact || !result_ref)
        return Result<bool>::failure(!contact ? contact.error() : result_ref.error());
    bundle_ += std::string("        { op = \"phone_contact_gift\", contact = ") + contact.value() +
               ", kind = \"" +
               (spec->name == "ScrCmd_GetPhoneContactRandomGiftBerry" ? "berry" : "item") +
               "\", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_wild_battle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_WildBattle" && instruction.operands.size() == 3U))
        return Result<bool>::success(false);

    auto species = variable_reference(instruction.operands[0]);
    auto level = variable_reference(instruction.operands[1]);
    if (!species || !level)
        return Result<bool>::failure(!species ? species.error() : level.error());
    bundle_ += "        { op = \"battle_launch\", kind = \"wild\", details = { species = " +
               species.value() + ", level = " + level.value() + ", args = { " +
               std::to_string(instruction.operands[2]) + " } }" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_fateful_wild_battle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FatefulWildBattle" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto species = variable_reference(instruction.operands[0]);
    auto level = variable_reference(instruction.operands[1]);
    if (!species || !level)
        return Result<bool>::failure(!species ? species.error() : level.error());
    bundle_ += "        { op = \"battle_launch\", kind = \"wild\", details = { species = " +
               species.value() + ", level = " + level.value() + ", fateful = true }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_static_wild_won_or_caught_check(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_StaticWildWonOrCaughtCheck" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto result_ref = variable_reference(instruction.operands[0]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    bundle_ += "        { op = \"battle_result\", context = \"static_wild_won_or_caught\""
               ", result = " +
               result_ref.value() +
               ", useResultVariable = " + (instruction.operands[1] == 1U ? "true" : "false") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_rocket_trap_battle(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RocketTrapBattle" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto species = variable_reference(instruction.operands[0]);
    auto level = variable_reference(instruction.operands[1]);
    if (!species || !level)
        return Result<bool>::failure(!species ? species.error() : level.error());
    bundle_ += "        { op = \"battle_launch\", kind = \"wild\", details = { species = " +
               species.value() + ", level = " + level.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_add_special_game_stat(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_AddSpecialGameStat" && instruction.operands.size() == 1U &&
          instruction.operands.front() < 40U))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"game_score_event\", event = " +
               std::to_string(instruction.operands.front()) + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_close_pokemon_pic_window(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ClosePokemonPicWindow"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"mon_picture_close\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_object_movement_type(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetObjectMovementType" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    const auto movement_type = object_movement_type_name(instruction.operands[1]);
    if (!movement_type)
        return Result<bool>::failure(invalid("script-member object movement selector is invalid"));
    auto actor = actor_reference(instruction.operands[0]);
    if (!actor)
        return Result<bool>::failure(actor.error());
    bundle_ += "        { op = \"set_object_movement_type\", actor = " + actor.value() +
               ", movementType = \"" + std::string(*movement_type) + "\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_check_trainer_flag(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CheckTrainerFlag" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    auto trainer = variable_reference(instruction.operands.front());
    if (!trainer)
        return Result<bool>::failure(trainer.error());
    bundle_ += "        { op = \"compare\", left = { value = \"flag_value\", flag = { value "
               "= \"trainer_flag_id\", trainer = " +
               trainer.value() + " } }, right = 1" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_trainer_flag(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_SetTrainerFlag" || spec->name == "ScrCmd_ClearTrainerFlag") &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    auto trainer = variable_reference(instruction.operands.front());
    if (!trainer)
        return Result<bool>::failure(trainer.error());
    bundle_ += std::string("        { op = \"") +
               (spec->name == "ScrCmd_SetTrainerFlag" ? "set_flag" : "clear_flag") +
               "\", flag = { value = \"trainer_flag_id\", trainer = " + trainer.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_hide_money_box(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_HideMoneyBox"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"money_box\", action = \"hide\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_hide_points_box(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_HidePointsBox"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"points_box\", action = \"hide\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_add_money(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_AddMoney" || spec->name == "ScrCmd_SubMoneyImmediate" ||
           spec->name == "ScrCmd_SubMoneyVar") &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    std::string amount;
    if (spec->name == "ScrCmd_SubMoneyVar") {
        auto amount_ref = variable_reference(instruction.operands[0]);
        if (!amount_ref)
            return Result<bool>::failure(amount_ref.error());
        amount = amount_ref.value();
    } else {
        amount = std::to_string(instruction.operands[0]);
    }
    bundle_ += std::string("        { op = \"money_change\", action = \"") +
               (spec->name == "ScrCmd_AddMoney" ? "add" : "subtract") + "\", amount = " + amount +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_update_money_box(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UpdateMoneyBox"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"money_box\", action = \"update\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_door_animation_load(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_DoorAnimationLoad" && instruction.operands.size() == 5U))
        return Result<bool>::success(false);

    auto local_x = variable_reference(instruction.operands[2]);
    auto local_z = variable_reference(instruction.operands[3]);
    if (!local_x || !local_z)
        return Result<bool>::failure(!local_x ? local_x.error() : local_z.error());
    bundle_ += "        { op = \"prop_animation_load\", fieldX = { value = "
               "\"scaled_coordinate\", coordinate = " +
               local_x.value() + ", chunkOffset = " + std::to_string(instruction.operands[0]) +
               " }, fieldZ = { value = \"scaled_coordinate\", coordinate = " + local_z.value() +
               ", chunkOffset = " + std::to_string(instruction.operands[1]) +
               " }, slot = " + std::to_string(instruction.operands[4]) +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_door_animation_wait(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_DoorAnimationWait" ||
           spec->name == "ScrCmd_DoorAnimationUnload") &&
          instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    const bool terminal = instruction.operands[0] == 90U;
    const bool wait = spec->name == "ScrCmd_DoorAnimationWait";
    bundle_ +=
        std::string("        { op = \"") +
        (terminal
             ? (wait ? "pc_terminal_effect\", action = \"wait\", prop = \"pc_terminal\""
                     : "pc_terminal_effect\", action = \"release\", prop = \"pc_terminal\"")
             : (wait ? "prop_animation_wait\", slot = " + std::to_string(instruction.operands[0])
                     : "prop_animation_unload\", slot = " +
                           std::to_string(instruction.operands[0]))) +
        provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_add_waiting_icon(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_AddWaitingIcon" || spec->name == "ScrCmd_RemoveWaitingIcon")))
        return Result<bool>::success(false);

    bundle_ += std::string("        { op = \"") +
               (spec->name == "ScrCmd_AddWaitingIcon" ? "show_waiting_icon" : "hide_waiting_icon") +
               "\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_nat_dex_flag_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_NatDexFlagAction" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    if (instruction.operands[0] != 1U && instruction.operands[0] != 2U)
        return Result<bool>::failure(invalid("script-member national dex action is invalid"));
    auto result_ref = variable_reference(instruction.operands[1]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    bundle_ += std::string("        { op = \"national_pokedex\", action = \"") +
               (instruction.operands[0] == 1U ? "enable" : "check") +
               "\", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_update_safari_zone_igt(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UpdateSafariZoneIGT"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"safari_igt_update\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_launch_apricorn_box_for_kurt(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LaunchApricornBoxForKurt"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"apricorn_box_select\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_hide_savings_box(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_HideSavingsBox"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"savings_box\", action = \"hide\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_set_last_talked_trainer_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetLastTalkedTrainerMovement"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"trainer_last_talked_movement\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_legend_cutscene_clear_bell_anim_begin(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_LegendCutsceneClearBellAnimBegin" ||
           spec->name == "ScrCmd_LegendCutsceneClearBellAnimEnd")))
        return Result<bool>::success(false);

    bundle_ +=
        std::string("        { op = \"") +
        (spec->name == "ScrCmd_LegendCutsceneClearBellAnimBegin" ? "legend_cutscene_bell_begin"
                                                                 : "legend_cutscene_bell_end") +
        "\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_check_flag_var(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CheckFlagVar" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto flag = variable_reference(instruction.operands[0]);
    auto variable = variable_reference(instruction.operands[1]);
    if (!flag || !variable)
        return Result<bool>::failure(!flag ? flag.error() : variable.error());
    bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
               ", value = { value = \"flag_value\", flag = " + flag.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_get_player_gender(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GetPlayerGender" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    auto variable = variable_reference(instruction.operands.front());
    if (!variable)
        return Result<bool>::failure(variable.error());
    bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
               ", value = { value = \"player_gender_value\" }" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_badge(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveBadge" && !instruction.operands.empty()))
        return Result<bool>::success(false);

    if (instruction.operands.front() >= operation_.badge_keys.size())
        return Result<bool>::failure(invalid("script-member badge index is invalid"));
    auto badge = lua_string_literal(operation_.badge_keys[instruction.operands.front()]);
    if (!badge)
        return Result<bool>::failure(badge.error());
    bundle_ += "        { op = \"award_badge\", badge = " + badge.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_hold_msg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_HoldMsg"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"hold_message\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_yes_no(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_YesNo" && !instruction.operands.empty()))
        return Result<bool>::success(false);

    auto result_ref = variable_reference(instruction.operands.front());
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    bundle_ += "        { op = \"ask_yes_no\", result = " + result_ref.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_reopen_start_menu_on_end(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ReopenStartMenuOnEnd"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"request_start_menu\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_mon(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveMon" && instruction.operands.size() >= 6U))
        return Result<bool>::success(false);

    auto species = variable_reference(instruction.operands[0]);
    auto level = variable_reference(instruction.operands[1]);
    auto held_item = variable_reference(instruction.operands[2]);
    auto form = variable_reference(instruction.operands[3]);
    auto result_ref = variable_reference(instruction.operands[5]);
    if (!species || !level || !held_item || !form || !result_ref)
        return Result<bool>::failure(!species     ? species.error()
                                     : !level     ? level.error()
                                     : !held_item ? held_item.error()
                                     : !form      ? form.error()
                                                  : result_ref.error());
    bundle_ += "        { op = \"give_mon\", species = " + species.value() +
               ", level = " + level.value() + ", heldItem = " + held_item.value() +
               ", form = " + form.value();
    if (instruction.operands[4] != 0U && instruction.operands[4] != 0xffffU) {
        auto ability = variable_reference(instruction.operands[4]);
        if (!ability)
            return Result<bool>::failure(ability.error());
        bundle_ += ", ability = " + ability.value();
    }
    bundle_ += ", result = " + result_ref.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_open_ball_capsule_editor(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_OpenBallCapsuleEditor"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pc_capsules\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_open_hall_of_fame_showcase(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_OpenHallOfFameShowcase"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pc_hof_open\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_open_mailbox(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_OpenMailbox"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"pc_open\", app = \"mailbox\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_open_photo_album(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_OpenPhotoAlbum"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pc_open\", app = \"photoAlbum\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_saved_bottom_screen_app(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetSavedBottomScreenApp" && instruction.operands.size() == 1U &&
          (instruction.operands.front() == 0U || instruction.operands.front() == 3U)))
        return Result<bool>::success(false);

    bundle_ += std::string("        { op = \"set_saved_auxiliary_ui_visible\", visible = ") +
               (instruction.operands.front() == 0U ? "true" : "false") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_spiky_ear_pichu(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveSpikyEarPichu"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"give_spiky_ear_pichu\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_run_phone_call(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RunPhoneCall"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"phone_run_call\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_npc_trade_end(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_NPCTradeEnd"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"npc_trade_end\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_follow_mon_move_to_player(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FollowMonMoveToPlayer"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"follower_move_to_player\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_remove_camera_target(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RemoveCameraTarget"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"camera_focus_clear\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_process_soundplate(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ProcessSoundplate"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"process_soundplate\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_load_event_sound_effects(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LoadEventSoundEffects"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"load_event_sound_effects\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_celebi_time_travel(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CelebiTimeTravel"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"celebi_time_travel\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_sinjoh_freeze_all_models(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SinjohFreezeAllModels"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_sinjoh_freeze\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_lighthouse_light_up(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LighthouseLightUp"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"lighthouse_light_up\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_town_map(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_TownMap"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pokegear_open\", mode = \"townMap\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_player_on_bike_set(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PlayerOnBikeSet" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"player_on_bike_set\", riding = " +
               std::string(instruction.operands.front() == 1U ? "true" : "false") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_bike_state_lock(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetBikeStateLock" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"bike_state_lock\", locked = " +
               std::string(instruction.operands.front() == 1U ? "true" : "false") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_spawn(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetSpawn" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    const std::uint32_t spawn_id = instruction.operands[0];
    const auto spawn =
        std::lower_bound(operation_.spawn_names.begin(), operation_.spawn_names.end(), spawn_id,
                         [](const SourceScriptName& candidate, std::uint32_t candidate_id) {
                             return candidate.id < candidate_id;
                         });
    std::string spawn_name;
    if (spawn != operation_.spawn_names.end() && spawn->id == spawn_id) {
        spawn_name = spawn->value;
    } else {
        char fallback[32];
        std::snprintf(fallback, sizeof(fallback), "SPAWN_0x%04X", static_cast<unsigned>(spawn_id));
        spawn_name = fallback;
    }
    const auto spawn_literal = lua_string_literal(spawn_name);
    if (!spawn_literal)
        return Result<bool>::failure(spawn_literal.error());
    bundle_ += "        { op = \"set_spawn\", spawn = " + spawn_literal.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_vermilion_gym_init(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_VermilionGymInit"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_init\", kind = \"vermilion\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_fuchsia_gym_init(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_FuchsiaGymInit"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_init\", kind = \"fuchsia\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_viridian_gym_init(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ViridianGymInit"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"gym_init\", kind = \"viridian\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_vermilion_gym_lock_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_VermilionGymLockAction" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    if (instruction.operands[0] > 255U || instruction.operands[1] > 255U)
        return Result<bool>::failure(
            invalid("script-member vermilion lock selector must be a byte"));
    bundle_ += "        { op = \"gym_vermilion_lock\", lockno = " +
               std::to_string(instruction.operands[0]) +
               ", relock = " + std::to_string(instruction.operands[1]) +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_vermilion_gym_can_check(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_VermilionGymCanCheck" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    if (instruction.operands[0] > 255U)
        return Result<bool>::failure(
            invalid("script-member vermilion can selector must be a byte"));
    auto result_ref = variable_reference(instruction.operands[1]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    bundle_ += "        { op = \"gym_vermilion_can_check\", canId = " +
               std::to_string(instruction.operands[0]) + ", result = " + result_ref.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_resample_vermilion_gym_cans(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ResampleVermilionGymCans"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"gym_vermilion_resample\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_follow_mon_inhibit_state(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetFollowMonInhibitState" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    if (instruction.operands.front() > 255U)
        return Result<bool>::failure(
            invalid("script-member follow-mon inhibit selector must be a byte"));
    bundle_ += "        { op = \"follower_set_inhibited\", inhibited = " +
               std::to_string(instruction.operands.front()) + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_flag99_a(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetFlag99A"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"set_flag\", flag = \"FLAG_UNK_99A\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_pc_prop_load_animation(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PCPropLoadAnimation"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pc_terminal_effect\", action = \"start\", prop = "
               "\"pc_terminal\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_pc_prop_power_on(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PCPropPowerOn"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pc_terminal_effect\", action = \"on\", prop = \"pc_terminal\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_pc_prop_power_off(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PCPropPowerOff"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"pc_terminal_effect\", action = \"off\", prop = \"pc_terminal\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_trainer_class_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferTrainerClassName" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"trainer_class_name\", value = " + value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_starter_species_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferStarterSpeciesName" && instruction.operands.size() >= 1U))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"starter_species_name\" }" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_map_sec_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferMapSecName" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto map_value = variable_reference(instruction.operands[1]);
    if (!map_value)
        return Result<bool>::failure(map_value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"map_name\", value = " + map_value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_buffer_pokeathlon_course_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferPokeathlonCourseName" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"pokeathlon_course_name\", value = " + value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_dept_store_floor_no(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferDeptStoreFloorNo" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"dept_store_floor_no\", floor = " +
               std::to_string(instruction.operands[1]) + " }" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_mart_buy(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_MartBuy"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"mart_open\", kind = \"standard\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_pokeathlon_daily_mart(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PokeathlonDailyMart"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"mart_open\", kind = \"athlete\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_mart_sell(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_MartSell"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"mart_open\", kind = \"sell\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_register_pokegear_card(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RegisterPokegearCard" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    static constexpr std::array<std::string_view, 3> cards{"phone", "map", "radio"};
    if (instruction.operands.front() >= cards.size())
        return Result<bool>::failure(invalid("script-member pokegear card selector is invalid"));
    bundle_ += "        { op = \"pokegear_register_card\", card = \"" +
               std::string(cards[instruction.operands.front()]) + "\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_radio_music_is_playing(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RadioMusicIsPlaying" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    if (instruction.operands[0] != 5U)
        return Result<bool>::failure(invalid("script-member radio music effect code is unknown"));
    auto result_ref = variable_reference(instruction.operands[1]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    bundle_ += "        { op = \"radio_music_query\", effect = \"pokeflute\", result = " +
               result_ref.value() + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_mystery_gift(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_MysteryGift" && !instruction.operands.empty() &&
          (instruction.operands.front() == 0U || instruction.operands.front() == 7U)))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"noop\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_mystery_gift_2(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_MysteryGift" && instruction.operands.size() >= 2U &&
          instruction.operands.front() == 1U))
        return Result<bool>::success(false);

    auto result_ref = variable_reference(instruction.operands[1]);
    if (!result_ref)
        return Result<bool>::failure(result_ref.error());
    bundle_ += "        { op = \"mystery_gift_has_gift\", result = " + result_ref.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_legend_cutscene_clear_bell_rise_from_bag(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_LegendCutsceneClearBellRiseFromBag" ||
           spec->name == "ScrCmd_LegendCutsceneClearBellShimmer" ||
           spec->name == "ScrCmd_LegendCutsceneLugiaEyeGlimmerEffect" ||
           spec->name == "ScrCmd_LegendCutsceneMoveCameraTo" ||
           spec->name == "ScrCmd_LegendCutscenePanCameraTo" ||
           spec->name == "ScrCmd_LegendCutsceneWaitCameraPan" ||
           spec->name == "ScrCmd_LegendCutsceneBirdFinalApproach" ||
           spec->name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectBegin" ||
           spec->name == "ScrCmd_LegendCutsceneWavesOrLeavesEffectEnd" ||
           spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectBegin" ||
           spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectEnd" ||
           spec->name == "ScrCmd_LegendCutsceneLugiaArrivesEffectCameraPan" ||
           spec->name == "ScrCmd_Cinematic")))
        return Result<bool>::success(false);

    const std::string_view cutscene_op = legend_cutscene_operation(spec->name);
    if (cutscene_op == "legend_cinematic") {
        // Destination 1 is the Whirl Islands scene; every other destination is
        // the Bell Tower scene.
        const bool whirl_islands =
            !instruction.operands.empty() && instruction.operands.front() == 1U;
        step_asset_needs_.push_back(whirl_islands ? "field-effect:lugia_appearance"
                                                  : "field-effect:ho_oh_appearance");
    }
    bundle_ += std::string("        { op = \"") + std::string(cutscene_op) + "\"";
    if (!instruction.operands.empty())
        bundle_ += ", destination = " + std::to_string(instruction.operands.front());
    bundle_ += provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_change_object_movement(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ChangeObjectMovement" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    const auto movement_type = object_movement_type_name(instruction.operands[1]);
    if (!movement_type)
        return Result<bool>::failure(invalid("script-member object movement selector is invalid"));
    auto actor = actor_reference(instruction.operands[0]);
    if (!actor)
        return Result<bool>::failure(actor.error());
    bundle_ += "        { op = \"set_object_movement_type\", actor = " + actor.value() +
               ", movementType = \"" + std::string(*movement_type) + "\", changeMovement = true" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_get_dex_eval_result(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GetDexEvalResult" && instruction.operands.size() == 3U))
        return Result<bool>::success(false);

    auto result_ref = variable_reference(instruction.operands[1]);
    auto music_result = variable_reference(instruction.operands[2]);
    if (!result_ref || !music_result)
        return Result<bool>::failure(!result_ref ? result_ref.error() : music_result.error());
    bundle_ += "        { op = \"pokedex_evaluate\", mode = " +
               std::string(instruction.operands[0] == 0U ? "\"johto\"" : "\"national\"") +
               ", result = " + result_ref.value() + ", musicResult = " + music_result.value() +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_pokeathlon_data_card_mart(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PokeathlonDataCardMart"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"mart_open\", kind = \"data_cards\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_game_clear_flag(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetGameClearFlag"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"set_game_clear\", flag = \"FLAG_GAME_CLEAR\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_pokedex(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GivePokedex"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"give_pokedex\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_running_shoes(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveRunningShoes"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"award_running_shoes\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_play_hideout_alarm(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PlayHideoutAlarm"))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"rocket_alarm\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_set_mystery_gift_active(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_SetMysteryGiftActive"))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"set_mystery_gift_active\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_rocket_costume_flag_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_RocketCostumeFlagAction" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    if (instruction.operands.front() > 255U)
        return Result<bool>::failure(
            invalid("script-member rocket costume selector must be a byte"));
    bundle_ += "        { op = \"rocket_costume_action\", flag = "
               "\"FLAG_SYS_ROCKET_COSTUME\", mode = " +
               std::to_string(instruction.operands.front()) + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_buffer_party_mon_species_name_indef(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferPartyMonSpeciesNameIndef" &&
          instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto position = variable_reference(instruction.operands[1]);
    if (!position)
        return Result<bool>::failure(position.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"party_species_name\", position = " + position.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_buffer_trainer_class_name_indef(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferTrainerClassNameIndef" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"trainer_class_name_indefinite\", value = " + value.value() +
               " }" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_object_go_to(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_ObjectGoTo" || spec->name == "ScrCmd_BGGoTo" ||
           spec->name == "ScrCmd_DirectionGoTo") &&
          instruction.operands.size() == 2U && instruction.cfg_target &&
          *instruction.cfg_target >= 0 &&
          *instruction.cfg_target <= std::numeric_limits<std::uint32_t>::max() &&
          labels_.find(static_cast<std::uint32_t>(*instruction.cfg_target)) != labels_.end()))
        return Result<bool>::success(false);

    const std::string_view left =
        spec->name == "ScrCmd_ObjectGoTo"
            ? "{ value = \"object_id\", ref = { ref = \"actor\", special = \"self\" } }"
        : spec->name == "ScrCmd_BGGoTo" ? "{ value = \"trigger_background_id\" }"
                                        : "{ value = \"trigger_direction\" }";
    bundle_ += "        { op = \"goto_if\", condition = { condition = \"compare\", operator = "
               "\"eq\", left = " +
               std::string(left) + ", right = " + std::to_string(instruction.operands[0]) +
               " }, target = \"" + labels_.at(static_cast<std::uint32_t>(*instruction.cfg_target)) +
               "\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_npc_msg_var(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_NPCMsgVar" && instruction.operands.size() == 1U))
        return Result<bool>::success(false);

    const auto bank = member_bank();
    auto message_id = variable_reference(instruction.operands.front());
    if (!bank || !message_id)
        return Result<bool>::failure(!bank ? bank.error() : message_id.error());
    bundle_ += "        { op = \"message\", message = { message = \"external\", bank = " +
               std::to_string(bank.value()) + ", id = " + message_id.value() +
               " }, waitForPrint = true" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_catching_tutorial(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_CatchingTutorial" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"battle_launch\", kind = \"tutorial\", details = {}" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_daycare_mon_nicks(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferDaycareMonNicks" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ +=
        "        { op = \"daycare_mon_nicknames\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_berry_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferBerryName" && instruction.operands.size() == 3U))
        return Result<bool>::success(false);

    auto item = variable_reference(instruction.operands[1]);
    auto quantity = variable_reference(instruction.operands[2]);
    if (!item || !quantity)
        return Result<bool>::failure(!item ? item.error() : quantity.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"berry_name\", item = " + item.value() +
               ", quantity = " + quantity.value() + " }" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_nature_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferNatureName" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto value = variable_reference(instruction.operands[1]);
    if (!value)
        return Result<bool>::failure(value.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"nature_name\", value = " + value.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_reset_daycare_egg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ResetDaycareEgg" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"daycare_reset_egg\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_give_daycare_egg(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_GiveDaycareEgg" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"daycare_give_egg\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_party_mon_move_name(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferPartyMonMoveName" && instruction.operands.size() == 3U))
        return Result<bool>::success(false);

    auto position = variable_reference(instruction.operands[1]);
    auto move_slot = variable_reference(instruction.operands[2]);
    if (!position || !move_slot)
        return Result<bool>::failure(!position ? position.error() : move_slot.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"party_mon_move_name\", position = " + position.value() +
               ", moveSlot = " + move_slot.value() + " }" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_defog_action(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_DefogAction" && !instruction.operands.empty() &&
          instruction.operands.front() <= 2U &&
          (instruction.operands.front() < 2U || instruction.operands.size() == 2U)))
        return Result<bool>::success(false);

    const std::uint32_t mode = instruction.operands.front();
    if (mode == 2U) {
        auto variable = variable_reference(instruction.operands[1]);
        if (!variable)
            return Result<bool>::failure(variable.error());
        bundle_ += "        { op = \"set_var\", variable = " + variable.value() +
                   ", value = { value = \"flag_value\", flag = \"FLAG_SYS_DEFOG\" }" +
                   provenance_suffix(instruction) + " },\n";
    } else {
        bundle_ += std::string("        { op = \"") + (mode == 0U ? "clear_flag" : "set_flag") +
                   "\", flag = \"FLAG_SYS_DEFOG\"" + provenance_suffix(instruction) + " },\n";
    }
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_non_npc_msg_easy_chat(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!((spec->name == "ScrCmd_NonNPCMsgEasyChat" || spec->name == "ScrCmd_MsgBoxEasyChat") &&
          instruction.operands.size() == 4U))
        return Result<bool>::success(false);

    const bool npc = spec->name == "ScrCmd_MsgBoxEasyChat";
    bundle_ += "        { op = \"message\", message = { message = \"easy_chat\", bank = " +
               std::to_string(instruction.operands[0]) +
               ", number = " + std::to_string(instruction.operands[1]) + ", words = { " +
               std::to_string(instruction.operands[2]) + ", " +
               std::to_string(instruction.operands[3]) + " } }" +
               (npc ? ", waitForPrint = true" : ", waitForPrint = false, instant = true") +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool>
LoweringEngine::lower_enable_pokedex_form_detection(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_EnablePokedexFormDetection" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"enable_pokedex_form_detection\"" + provenance_suffix(instruction) +
               " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_loto_id_set(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LotoIDSet" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"loto_id_set\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_buffer_box_mon_nick(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_BufferBoxMonNick" && instruction.operands.size() == 2U))
        return Result<bool>::success(false);

    auto box_slot = variable_reference(instruction.operands[1]);
    if (!box_slot)
        return Result<bool>::failure(box_slot.error());
    bundle_ += "        { op = \"buffer_text\", slot = " + std::to_string(instruction.operands[0]) +
               ", value = { text = \"box_mon_nickname\", boxSlot = " + box_slot.value() + " }" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_lock_last_talked(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_LockLastTalked" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"lock_actor\", actor = { ref = \"actor\", special = "
               "\"last_talked\" }"
               ", waitUntilPausable = true" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_clear_kurt_apricorn(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_ClearKurtApricorn" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"apricorn_kurt_clear\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_update_savings_box(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_UpdateSavingsBox" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"savings_box\", action = \"update\"" +
               provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<bool> LoweringEngine::lower_pop_mom_gift(LoweringContext& lowering_context) {
    const ScriptInstruction& instruction = lowering_context.instruction;
    const auto spec = lowering_context.spec;
    if (!(spec->name == "ScrCmd_PopMomGift" && instruction.operands.empty()))
        return Result<bool>::success(false);

    bundle_ += "        { op = \"mom_gift_take\"" + provenance_suffix(instruction) + " },\n";
    return Result<bool>::success(true);
}

Result<LoweredScript> LoweringEngine::lower_all() {
    if (entry_index_ != 0U)
        bundle_ += "        { op = \"goto\", target = \"" +
                   labels_.at(static_cast<std::uint32_t>(source_offset_)) + "\" },\n";
    for (std::size_t instruction_index = 0; instruction_index < instructions_.size();
         ++instruction_index) {
        const ScriptInstruction& instruction = instructions_[instruction_index];
        const auto label = labels_.find(instruction.offset);
        if (label != labels_.end())
            bundle_ += "        { op = \"label\", name = \"" + label->second + "\" },\n";
        const auto spec = std::lower_bound(
            operation_.command_catalog.begin(), operation_.command_catalog.end(),
            instruction.opcode, [](const ScriptCommandRecord& candidate, std::uint32_t value) {
                return candidate.opcode < value;
            });
        // The catalog disposition is the only tolerance source: any opcode
        // without a semantic lowering emits an unsupported step (failing
        // only if a script reaches it), never a whole-member failure.
        auto lowered = lower_simple_step(instruction, spec->name);
        if (!lowered)
            return Result<LoweredScript>::failure(lowered.error());
        const auto& step = lowered.value();
        if (step) {
            auto serialized = serialize_script_step(*step);
            if (!serialized)
                return Result<LoweredScript>::failure(serialized.error());
            bundle_ += serialized.value();
            continue;
        }
        bool matched_irregular = false;
        for (const IrregularLowering& lowering : irregular_lowerings) {
            if (lowering.command != spec->name)
                continue;
            LoweringContext lowering_context{instruction, instruction_index, &*spec};
            auto lowered_irregular = (this->*lowering.function)(lowering_context);
            if (!lowered_irregular)
                return Result<LoweredScript>::failure(lowered_irregular.error());
            if (lowered_irregular.value()) {
                matched_irregular = true;
                break;
            }
        }
        if (!matched_irregular) {
            emitted_unsupported_[instruction_index] = true;
            const auto name = lua_string_literal(spec->name);
            if (!name)
                return Result<LoweredScript>::failure(name.error());
            bundle_ +=
                "        { op = \"unsupported\", command = " + std::to_string(instruction.opcode) +
                ", originalName = " + name.value() + ", arguments = {";
            for (std::size_t operand = 0; operand < instruction.operands.size(); ++operand)
                bundle_ += " [" + std::to_string(operand + 1U) +
                           "] = " + std::to_string(instruction.operands[operand]) + ",";
            std::string reason_text = "opcode has no semantic lowering";
            if (spec->disposition == "deferred" && spec->deferred_reason) {
                reason_text = "deferred (" + *spec->deferred_reason + ")";
                if (spec->deferred_note && !spec->deferred_note->empty()) {
                    reason_text += ": ";
                    reason_text += *spec->deferred_note;
                }
            }
            const auto reason = lua_string_literal(reason_text);
            if (!reason)
                return Result<LoweredScript>::failure(reason.error());
            bundle_ += " }, sourceOffset = " + std::to_string(instruction.offset) +
                       ", reason = " + reason.value() +
                       ", provenance = { offsets = { "
                       "[1] = " +
                       std::to_string(instruction.offset) +
                       " }, opcodes = { [1] = " + std::to_string(instruction.opcode) + " } } },\n";
        }
    }
    return Result<LoweredScript>::success(LoweredScript{
        std::move(bundle_), std::move(emitted_unsupported_), std::move(step_asset_needs_)});
}

} // namespace

Result<LoweredScript> lower_script_member_steps(const ScriptMemberOperation& operation_,
                                                std::uint32_t member_id_,
                                                const DecodedScript& decoded) {
    LoweringEngine engine{operation_, member_id_, decoded};
    return engine.lower_all();
}

} // namespace portemon::runtime::producer::operation_detail
