-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas

local MicroButtonNames = {
	"CharacterMicroButton",
	"ProfessionMicroButton",
	"PlayerSpellsMicroButton",
	"ScribeMicroButton",
	"AchievementMicroButton",
	"QuestLogMicroButton",
	"GuildMicroButton",
	"LFDMicroButton",
	"CollectionsMicroButton",
	"EJMicroButton",
	"MainMenuMicroButton",
	"QuickJoinToastButton",
	"LegacyMicroButton",
}

function VUIGP_ActionButtonUtil.SetAllQuickKeybindButtonHighlights(show)
	for _, actionBar in ipairs(VUIGP_ActionButtonUtil.ActionBarButtonNames) do
		for i = 1, VUIGP_NUM_ACTIONBAR_BUTTONS do
			_G[actionBar..i]:DoModeChange(show);
		end
	end
	for i = 1, VUIGP_NUM_SPECIAL_BUTTONS do
		PetActionBar.actionButtons[i]:DoModeChange(show);
		StanceBar.actionButtons[i]:DoModeChange(show);
	end
	if not VUIGP_ActionButtonUtil.IsExtraActionButtonDisabled() then
		ExtraActionButton1:DoModeChange(show);
	end
	MainActionBar.ActionBarPageNumber.UpButton:DoModeChange(show);
	MainActionBar.ActionBarPageNumber.DownButton:DoModeChange(show);

	local bagsUIEnabled = not C_GameRules.IsGameRuleActive(Enum.GameRule.BagsUIDisabled);
	if bagsUIEnabled then
		for _, bagButton in MainMenuBarBagManager:EnumerateBagButtons() do
			bagButton:DoModeChange(show);
		end
	end 

	for _, microButton in ipairs(MicroButtonNames) do
		_G[microButton]:DoModeChange(show);
	end

	if HUDInventoryUtil then
		HUDInventoryUtil.DoQuickKeybindModeChange(show);
	end
end
