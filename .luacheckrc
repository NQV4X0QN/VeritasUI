-- .luacheckrc — WoW-aware luacheck config for VeritasUI
-- Run from the repo root:   luacheck .
--
-- Purpose (per the audit brief's Tooling section): define the Blizzard global
-- set as KNOWN so luacheck isn't drowned in false "undefined global" noise, and
-- enable accidental-global / unused-variable / unreachable-code detection.
--
-- WoW runs a Lua 5.1 base with NO standard io/os file access exposed to addons,
-- so we start from std="lua51" and then layer the WoW API on top as read_globals.

std = "lua51"

-- The suite's ONE writable global namespace + the WoW-API entry points an addon
-- is REQUIRED to define as globals (slash handlers, addon-compartment callbacks,
-- saved-variable tables). These are writes luacheck must not flag as leaks.
globals = {
    "VeritasUI",                       -- the single shared namespace (Lib.lua)
    -- ⚠ A Blizzard-owned global belongs in THIS list only if the suite must assign
    -- the global ITSELF. Assigning one taints its variable slot, and every Blizzard
    -- read of it then taints the reading execution. v1.12.0 shipped
    -- `StaticPopupDialogs = StaticPopupDialogs or {}`, and a blanket
    -- "StaticPopupDialogs" entry in this list is what silenced the warning that
    -- would have caught it; the result was a real in-game ADDON_ACTION_FORBIDDEN
    -- for EndBoundTradeable() (fixed v1.12.5). If the suite only writes KEYS, put
    -- the global in read_globals and allowlist the keys here as dotted names.
    --
    -- UIPanelWindows has to stay writable: RegisterManagedPanel writes
    -- UIPanelWindows[frameName] with a runtime key, and luacheck cannot express
    -- "global read-only, any field writable" — a read_globals entry reports
    -- `setting read-only field '?'` instead. Measured 2026-07-29, not assumed.
    "UIPanelWindows",
    -- The three StaticPopup definitions Lib owns, declared as KEYS so that both
    -- assigning the global and adding an undeclared fourth key are warnings.
    "StaticPopupDialogs.VERITASUI_COPY_SETTINGS",
    "StaticPopupDialogs.VERITASUI_COPY_RELOAD",
    "StaticPopupDialogs.VERITASUI_UNDO_COPY",
    "StaticPopupDialogs.VERITASUI_AO_RESET_ELVUI",   -- AdvancedOptions/ElvUIChanges.lua
    "StaticPopupDialogs.VERITASUI_AO_RESET_ELLESMEREUI", -- AdvancedOptions/EllesmereUIChanges.lua
    "StaticPopupDialogs.VERITASUI_AO_RESET_DAYLIGHTUI", -- AdvancedOptions/DaylightUIChanges.lua
    "StaticPopupDialogs.VERITASUI_AO_SUITE_RESET",   -- AdvancedOptions/Browser.lua (UI Replacements confirm)
    "StaticPopupDialogs.VERITASUI_AO_RESET_SHOWN",   -- AdvancedOptions/Browser.lua ("Changed" filter)
    "StaticPopupDialogs.VERITASUI_AO_RESET_EVERYTHING", -- AdvancedOptions/Browser.lua (cvar_default)
    -- SavedVariables (declared in each .toc; WoW injects/reads these as globals)
    "VeritasUI_AdvancedOptionsDB",
    "VeritasUI_AuctionHouseDB",
    "VeritasUI_InterfaceDB",
    "VeritasUI_LibDB",
    "VeritasUI_PriorityRotationDB",
    "VeritasUI_QualityOfLifeDB",
    "VeritasUI_ZoneQuestsDB",
    -- SLASH_* command registrations (WoW reads these globals by name)
    "SLASH_VERITASUI1", "SLASH_VERITASUI2",
    "SLASH_VERITASUI_AO1", "SLASH_VERITASUI_AO2",
    "SLASH_VERITASUI_AH1", "SLASH_VERITASUI_AH2",
    "SLASH_VERITASUI_INTERFACE1",
    "SLASH_VERITASUI_PR1", "SLASH_VERITASUI_PR2",
    "SLASH_VERITASUI_QOL1", "SLASH_VERITASUI_QOL2", "SLASH_VERITASUI_WAY1",
    "SLASH_VERITASUI_MAPNOTE1", "SLASH_VERITASUI_MAPNOTE2", "VeritasUI_MapNotePinMixin",
    "VeritasUI_MapNoteDraftPinMixin", "ChatFontNormal", "OKAY", "IsControlKeyDown", "GetCVar", "C_Minimap",
    "GetPlayerFacing", "YES", "NO", "C_GameRules", "GameTooltip_AddBlankLineToTooltip",
    "SLASH_VERITASUI_ZONEQUESTS1", "SLASH_VERITASUI_ZONEQUESTS2",
    "SlashCmdList",
    -- Addon-compartment callbacks (WoW calls these by global name from the TOC)
    "VeritasUI_AdvancedOptions_OnAddonCompartmentClick",
    "VeritasUI_Interface_OnAddonCompartmentClick",
    "VeritasUI_PriorityRotation_OnAddonCompartmentClick",
    "VeritasUI_QualityOfLife_OnAddonCompartmentClick",
    "VeritasUI_ZoneQuests_OnAddonCompartmentClick",
    -- VeritasUI_Gamepad (Retail controller bar, test/retail-gamepad-bar)
    "VeritasUI_GamepadDB", "SLASH_VERITASUIGAMEPAD1", "SLASH_VERITASUIGAMEPAD2",
    "VeritasUI_Gamepad_OnAddonCompartmentClick", "VUIGP_InputUtil", "VUIGP_BindingOwner", "VUIGP_GamepadSharedUtility", "VUIGP_GamepadMode",
}

-- The WoW API surface this suite actually touches. READ-ONLY: referencing them is
-- fine; assigning to them would (correctly) still warn. Kept to what the code uses
-- rather than the entire client API, so a genuine typo in an API name still surfaces.
read_globals = {
    -- Blizzard globals the suite reads, or writes only the KEYS of. Listing them
    -- here is what makes assigning the global itself a warning (see the note in
    -- `globals` above). UISpecialFrames qualifies because table.insert APPENDS to
    -- it and never assigns it.
    "StaticPopupDialogs", "UISpecialFrames",
    -- Core frame / system
    "CreateFrame", "UIParent", "C_Timer", "hooksecurefunc", "InCombatLockdown",
    "issecretvalue", "debugprofilestop", "GetTime", "time", "date",
    "ReloadUI", "C_AddOns", "IsAddOnLoaded", "GetBuildInfo", "geterrorhandler",
    "StaticPopup_Show", "ACCEPT", "CANCEL", "CHAT_CONFIGURATION", "CHAT_DEFAULTS",
    "HUD_EDIT_MODE_PET_ACTION_BAR_LABEL", "HUD_EDIT_MODE_STANCE_BAR_LABEL",   -- Edit Mode bar names (v1.75.0)
    -- Strings / math helpers WoW exposes globally
    "strtrim", "strsplit", "strjoin", "strlower", "strfind", "format",
    "CreateColor", "CreateVector2D", "C_ClassColor",
    -- Settings / options framework
    "Settings", "SettingsPanel", "InterfaceOptions_AddCategory", "MinimalSliderWithSteppersMixin", "CreateSettingsListSectionHeaderInitializer",
    "CreateSettingsCheckboxSliderInitializer", "FormatPercentage",
    "EventRegistry", "SETTINGS_DEFAULTS", "RELOADUI",
    "SELL_PRICE", "ContainerFrameUtil_GetItemButtonAndContainer",
    -- QualityOfLife (audit Q2, Q5)
    "MAP_PIN_INVALID_MAP", "GameTime_GetLocalTime", "LEVEL", "STAT_AVERAGE_ITEM_LEVEL",
    -- AdvancedOptions (audit O1)
    "COLORBLIND_OPTION_NONE", "COLORBLIND_OPTION_PROTANOPIA", "COLORBLIND_OPTION_DEUTERANOPIA",
    "COLORBLIND_OPTION_TRITANOPIA", "OPTION_TOOLTIP_USE_COLORBLIND_MODE",
    "Mixin", "SHOW_FACTION_ON_MAINSCREEN", "WatchedFactionToggleFrameMixin", "Minimap", "wipe",
    "UISpecialFrames", "ShowUIPanel", "HideUIPanel",
    "PanelTemplates_SetTab", "PanelTemplates_SetNumTabs",
    "PanelTemplates_TabResize", "PanelTemplates_GetSelectedTab",
    -- Scroll / data-provider system
    "CreateScrollBoxListLinearView", "CreateDataProvider", "ScrollUtil",
    "Menu", "MenuResponse", "MenuUtil",
    "IsInInstance", "GetInstanceInfo", "CreateFromMixins", "MapCanvasPinMixin",
    "MapCanvasDataProviderMixin", "GameTooltip_SetTitle", "GameTooltip_AddColoredLine", "EventUtil",
    "UIErrorsFrame", "MAP_PIN_INVALID_MAP", "RED_FONT_COLOR", "PlaySound", "StopSound", "C_UnitAuras", "StaticPopup_FindVisible", "DELETE_ITEM_CONFIRM_STRING", "CinematicFrame", "StopCinematic", "MovieFrame", "C_GossipInfo", "GetNumActiveQuests", "GetActiveTitle", "SelectActiveQuest", "GetNumAvailableQuests", "GetAvailableQuestInfo", "SelectAvailableQuest", "QuestFlagsPVP", "QuestGetAutoAccept", "AcknowledgeAutoAcceptQuest", "AcceptQuest", "IsQuestCompletable", "CompleteQuest", "GetNumQuestChoices", "GetQuestMoneyToGet", "GetQuestReward", "IsLoggedIn", "GetPetActionSlotUsable", "WillAcceptInviteRemoveQueues", "DeclineGroup", "CancelDuel", "GetNextPendingInviteConfirmation", "GetInviteConfirmationInfo", "LE_INVITE_CONFIRMATION_REQUEST", "RespondToInviteConfirmation", "BNGetNumFriendInvites", "BNDeclineFriendInvite", "DeclineQuest", "BNGetNumFriends", "GetNumGuildMembers", "GetGuildRosterInfo", "IsAnyBagOpen", "OpenAllBags", "CloseBag", "CloseBackpack", "NUM_TOTAL_BAG_FRAMES", "Menu", "RETRIEVING_ITEM_INFO", "BIND_TRADE_TIME_REMAINING", "GetNumQuestCurrencies", "GetNumQuestItems", "GetQuestItemInfo", "GetNumTrainerServices", "GetTrainerServiceInfo", "GetTrainerServiceCost", "C_Trainer", "IsTradeskillTrainer", "GetTrainerServiceSkillLine", "GetTrainerServiceNumAbilityReq", "GetTrainerServiceAbilityReq", "GetTrainerServiceTypeFilter", "GetTrainerServiceSkillReq", "GetTrainerServiceStepIndex", "ITEM_SPELL_KNOWN", "PANEL_INSET_RIGHT_OFFSET", "PANEL_INSET_ATTIC_OFFSET", "PANEL_INSET_BOTTOM_BUTTON_OFFSET", "GetProfessions", "GetProfessionInfo", "TRAINER_REQ_SKILL_RANK", "TRAINER_REQ_SKILL_RANK_RED", "TRADESKILL_RANK", "TRAINER_REQ_LEVEL", "TRAINER_REQ_LEVEL_RED", "TRAINER_REQ_ABILITY", "TRAINER_REQ_ABILITY_RED", "REQUIRES_LABEL", "PLAYER_LIST_DELIMITER", "MoneyFrame_SetType", "GRAY_FONT_COLOR_CODE", "FONT_COLOR_CODE_CLOSE", "PARENS_TEMPLATE", "MoneyFrame_Update", "SetMoneyFrameColorByFrame", "ScrollBoxConstants", "TRAINER", "NameUtil", "ClassTrainerFrame", "ClassTrainerTrainButton", "BuyTrainerService", "ClassTrainerFrame_Update", "UnitIsUnit", "UnitIsPlayer", "TARGET", "MOUNT", "C_MountJournal", "UnitTokenFromGUID", "ChatFrameUtil", "GetCursorPosition", "HasNewMail", "TIMESTAMP_FORMAT_NONE", "TimeUtil", "ENCHANTED_TOOLTIP_LINE", "GetInventoryItemDurability", "GetInventoryAlertStatus", "INVENTORY_ALERT_COLORS", "CharacterStatsPane", "C_ChallengeMode", "PaperDollItemSlotButton_Update", "PaperDollFrame_UpdateStats", "SOUNDKIT", "UiMapPoint",
    "IsShiftKeyDown", "GameTooltip_AddErrorLine", "GameTooltip_AddInstructionLine", "GREAT_VAULT_REWARDS", "ERR_NOT_IN_COMBAT", "WEEKLY_REWARDS_CLICK_TO_PREVIEW_INSTRUCTIONS",
    -- Tooltips
    "GameTooltip", "ItemRefTooltip", "TooltipDataProcessor", "TooltipUtil",
    "C_TooltipInfo", "ITEM_LEVEL",
    -- v1.72.0 guild and friends (Automation.lua, Social.lua)
    "IsGuildMember", "AcceptGroup", "C_ChatInfo", "C_PartyInfo", "C_GuildInfo", "Ambiguate", "GUILD",
    "C_BattleNet", "C_CreatureInfo", "C_FriendList",
    -- Trainer.lua's pet-trainer title fallback (GlobalStrings PET)
    "PET",
    "BattlePetTooltip", "FloatingBattlePetTooltip", "BattlePetToolTip_Show",
    "FloatingBattlePet_Toggle",
    -- Item / container / inventory
    "C_Item", "C_Container", "ItemLocation", "Item", "GetInventoryItemLink", "GetInventoryItemQuality", "REPUTATION_STATUS_BAR_LABEL_ACCOUNT_WIDE",
    "GetItemInfoInstant", "GetDetailedItemLevelInfo", "GetInventoryItemID",
    "ITEM_QUALITY_COLORS", "BAG_ITEM_QUALITY_COLORS", "ColorManager", "NUM_BAG_SLOTS",
    "C_TradeSkillUI", "C_Texture",
    -- Map / navigation / quests
    "C_Map", "C_Navigation", "C_SuperTrack", "C_QuestLog", "GetQuestID", "GetTitleText", "GetAvailableTitle",
    -- Delves (QualityOfLife: Nemesis groups-remaining count on the Delve plaque)
    "C_DelvesUI",
    -- Blizzard font colour objects (QoL: Delve count colouring). Confirmed present
    -- in Blizzard_UIWidgetTemplateBase.lua's spellBorderColorFromTintValue table.
    "RED_FONT_COLOR", "ORANGE_FONT_COLOR", "YELLOW_FONT_COLOR", "GREEN_FONT_COLOR",
    "UiMapPoint", "GetRealZoneText", "GetZoneText", "GetSubZoneText",
    "Enum",
    -- Action bars / macros / spells / specs (PriorityRotation)
    "C_Spell", "C_SpecializationInfo", "GetSpecialization",
    "GetSpecializationInfo", "GetNumSpecializations", "SetSpecialization",
    "GetActionInfo", "GetMacroInfo", "GetMacroBody", "GetMacroIndexByName",
    "GetNumMacros", "CreateMacro", "EditMacro", "MAX_ACCOUNT_MACROS",
    "GetCursorInfo", "ClearCursor", "GetBindingKey", "SetOverrideBindingClick", "SetOverrideBinding",
    "ClearOverrideBindings", "C_CVar", "C_ActionBar", "C_Secrets",
    "C_RestrictedActions", "PlayerSpellsFrame", "PlayerSpellsUtil",
    "ToggleSpellBook", "BOOKTYPE_SPELL", "MacroFrame", "ShowMacroFrame",
    "IsShiftKeyDown", "EditModeManagerFrame",
    -- Money / merchant / repair (QualityOfLife)
    "GetCoinTextureString", "C_CurrencyInfo", "GetMerchantItemLink",
    "GetMerchantNumItems", "MerchantFrame", "MERCHANT_ITEMS_PER_PAGE",
    "CanMerchantRepair", "GetRepairAllCost", "RepairAllItems",
    "CanGuildBankRepair", "IsInGuild", "GetGuildInfoText", "GetMoney",
    "GetGuildBankWithdrawMoney",
    "SetItemButtonQuality",
    -- Player / unit / AFK
    "UnitName", "UnitClass", "UnitLevel", "UnitIsAFK", "IsFalling", "UnitExists", "GetAverageItemLevel",
    "UnitAffectingCombat", "AcceptResurrect", "GetCorpseRecoveryDelay", "C_ToyBoxInfo", "C_PetJournal",
    "C_MountJournal", "C_PlayerInteractionManager", "ITEM_OPENABLE", "NUM_TOTAL_EQUIPPED_BAG_SLOTS",
    "GetServerExpansionLevel", "C_PlayerInfo", "GetMaxLevelForPlayerExpansion", "UnitGUID",
    "CreateSettingsButtonInitializer", "ButtonFrameTemplate_HidePortrait", "IsMacClient", "GameTooltip_AddNormalLine", "GameTooltip_Hide",
    "IsInRaid", "GetNumGroupMembers", "MuteSoundFile", "UnmuteSoundFile", "ChatFrameConstants",
    "GetSpellCritChance", "GetRangedCritChance", "GetCritChance", "BreakUpLargeNumbers", "GetCombatRating",
    "NORMAL_FONT_COLOR", "HIGHLIGHT_FONT_COLOR", "YELLOW_FONT_COLOR", "RED_FONT_COLOR", "GREEN_FONT_COLOR",
    "ACTION_LABEL_SELECT",
    "GRAY_FONT_COLOR", "DISABLED_FONT_COLOR", "ORANGE_FONT_COLOR", "LIGHTBLUE_FONT_COLOR", "BRIGHTBLUE_FONT_COLOR",
    "LIGHTGRAY_FONT_COLOR",
    "GetRealmName", "UnitFullName", "GetPhysicalScreenSize",
    "MoveViewRightStart", "MoveViewRightStop", "MinimapCluster",
    "NumberFontNormal", "NumberFontNormalRight",
    -- Auction House
    "C_AuctionHouse", "AuctionHouseFrame", "AuctionHouseFrameDisplayMode",
    -- Chat / UI elements (Interface)
    "NUM_CHAT_WINDOWS", "FCF_SetWindowAlpha", "FCF_SetWindowColor",
    "FCF_FadeInChatFrame", "FCF_FadeOutChatFrame", "CHAT_FRAME_FADE_TIME", "CHAT_FRAME_FADE_OUT_TIME",
    "CHAT_TAB_HIDE_DELAY", "QuickJoinToastButton", "MicroMenu", "PlayerFrame",
    "VoiceChatTalkerContainer", "ChatFrame1EditBox", "UIErrorsFrame",
    "BagsBar", "BagBar", "MouseIsOver", "GetMouseFocus", "GetMouseFoci",
    "WorldMapFrame", "DEFAULTS",
    -- Console (AdvancedOptions enumeration fallbacks)
    "C_Console", "ConsoleGetAllCommands",
    -- Secure state drivers and controller slots (VeritasUI_Gamepad)
    "RegisterStateDriver", "UnregisterStateDriver", "C_GamepadUI", "InputUtil", "DisplayInterfaceActionBlockedMessage", "debugstack",
    -- Templates referenced by name in CreateFrame (string args, but listed for clarity)
}

-- Noise control --------------------------------------------------------------
-- Each module is its own addon loaded in its own file-chunk; the "..." vararg
-- carries (addonName, privateTable). Allow unused "self"/"_" and the loop-var
-- underscore convention the suite uses heavily.
ignore = {
    "212",   -- unused argument (event handlers often ignore some payload args)
    "213",   -- unused loop variable (the `for _, x in` convention)
    "432",   -- shadowing upvalue 'self' — idiomatic: outer self = module (AO:/PR:),
             -- inner self = the widget in a SetScript handler. Both intentional.
    "131",   -- unused implicitly-defined global — the SLASH_* command vars and
             -- *_OnAddonCompartmentClick callbacks are read BY NAME by the WoW
             -- client, never by our Lua, so luacheck can't see their "use".
}

-- Don't lint vendored/release artifacts or VCS internals.
exclude_files = {
    ".git/**",
    "**/*.zip",
    -- Blizzard's own Forever controller code, generated by port_forever.py (VeritasUI_Gamepad/PORT.md): not ours to lint.
    "VeritasUI_Gamepad/Blizzard/**",
}

-- Per-file relaxations -------------------------------------------------------
--
-- ⚠ Deliberately EMPTY. This block carried `allow_defined_top = true` from the
-- config's introduction (v1.7.13) until v1.12.5, described as tolerating the
-- `...` vararg every addon file receives. That description was wrong:
-- allow_defined_top governs IMPLICITLY DEFINED GLOBALS, and what it actually did
-- was suppress "setting read-only global variable" for any top-level assignment —
-- so the Blizzard-global write that caused the v1.12.5 taint bug could not be
-- reported even once StaticPopupDialogs was correctly declared read-only.
-- Removing it was measured to cost nothing: 27 warnings / 0 errors either way,
-- because every global this suite sets is declared in `globals` above, and the
-- unused-implicitly-defined case is already handled by ignore = { "131" }.
-- Do not restore it. If a file ever genuinely needs to define a new global,
-- declare that global by name instead.
--
-- Generated data (one atlas per line, written by a script from a Forever dump): line length only.
files["VeritasUI_Gamepad/AtlasData.lua"] = { max_line_length = false }
