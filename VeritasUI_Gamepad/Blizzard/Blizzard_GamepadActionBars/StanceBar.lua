-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
function VUIGP_GamepadActionBarPageUnitMixin:InitializeStanceBar()
	local stanceBar = self.actionBars.stanceBar;
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.None, function() end, 0);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page1LeftBar, VUIGP_GamepadActionBarPageUnitMixin.GetLeftAnchorFrame, 1);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page1RightBar, VUIGP_GamepadActionBarPageUnitMixin.GetRightAnchorFrame, 1);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page1BottomBar, VUIGP_GamepadActionBarPageUnitMixin.GetBottomAnchorFrame, 1);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page2TopBar, VUIGP_GamepadActionBarPageUnitMixin.GetTopAnchorFrame, 2);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page2LeftBar, VUIGP_GamepadActionBarPageUnitMixin.GetLeftAnchorFrame, 2);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page2RightBar, VUIGP_GamepadActionBarPageUnitMixin.GetRightAnchorFrame, 2);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page2BottomBar, VUIGP_GamepadActionBarPageUnitMixin.GetBottomAnchorFrame, 2);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page3TopBar, VUIGP_GamepadActionBarPageUnitMixin.GetTopAnchorFrame, 3);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page3LeftBar, VUIGP_GamepadActionBarPageUnitMixin.GetLeftAnchorFrame, 3);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page3RightBar, VUIGP_GamepadActionBarPageUnitMixin.GetRightAnchorFrame, 3);
	stanceBar:SetOverrideMapping(Enum.GamepadStanceBarOverride.Page3BottomBar, VUIGP_GamepadActionBarPageUnitMixin.GetBottomAnchorFrame, 3);

	-- Simulate the inital assignment as a change event so we initialize the stance bar in the correct state.
	stanceBar:ApplyInitialOverridePositioning();
end

VUIGP_GamepadStanceBarMixin = CreateFromMixins(VUIGP_GamepadOverrideBarMixin);

function VUIGP_GamepadStanceBarMixin:OnLoad()
	VUIGP_GamepadOverrideBarMixin.OnLoad(self);
	self:RegisterEvent("UPDATE_BONUS_ACTIONBAR");
	self:RegisterEvent("PLAYER_ENTERING_WORLD");

	self.BackgroundWatermark:Show();
end

function VUIGP_GamepadStanceBarMixin:OnEvent(event, ...)
	VUIGP_GamepadOverrideBarMixin.OnEvent(self, event, ...);

	if (event == "UPDATE_BONUS_ACTIONBAR" or event == "PLAYER_ENTERING_WORLD") then
		self:UpdateStanceBarState();
	end
end

function VUIGP_GamepadStanceBarMixin:GetActionBarLinkedWithOverrideBar()
	local overrideIndex = self:GetOverrideCVarValue();
	local overrideIndexAsNumber = tonumber(overrideIndex);
	if (overrideIndexAsNumber == Enum.GamepadStanceBarOverride.None and (not self:GetParent())) then
		return self; -- The stance bar is the linked bar when it is not being used.
	end

	return VUIGP_GamepadOverrideBarMixin.GetActionBarLinkedWithOverrideBar(self);
end

function VUIGP_GamepadStanceBarMixin:UpdateStanceBarState()
	-- VeritasUI: protected frame changes; in combat they wait (see PATCHES).
	if InCombatLockdown() then
		NS.AfterCombat(self, "stance", function() self:UpdateStanceBarState(); end);
		return;
	end
	if (not C_ActionBar.HasBonusActionBar()) then
		self:DeactivateOverrideBar();
		return;
	end

	local firstStanceBarIndex = C_GamepadUI.GetFirstGamepadActionBarStorageSlotIndexForActiveStance();
	assert(firstStanceBarIndex, "A MKB bonus action bar is active which doesn't have a gamepad equivalent. Extend the gamepad action bar storage (ActionBarConstants.tag) to add additional slots for this bar.");
	local buttonID = firstStanceBarIndex;
	for _, button in ipairs(self.actionButtons) do
		button:UpdateWithStorageId(buttonID);
		buttonID = buttonID + 1;
	end

	self:ActivateOverrideBar();
end
