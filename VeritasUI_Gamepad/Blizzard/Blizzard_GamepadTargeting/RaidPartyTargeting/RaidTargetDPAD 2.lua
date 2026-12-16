-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
--[[
	Allows the player to go into a DPAD selection
	mode over the raid groups
]]

VUIGP_RaidTargetingFreeSelectionMixin = {}

function VUIGP_RaidTargetingFreeSelectionMixin:OnLoad()
	self:SetupFooter();
	self:RegisterForTransitions();
end

function VUIGP_RaidTargetingFreeSelectionMixin:OnGamepadMainMenuShown()
	VUIGP_GroupTargeting:StopTargeting();
end

function VUIGP_RaidTargetingFreeSelectionMixin:OnShow()
	EventRegistry:RegisterCallback("Gamepad.ShowMainMenu", self.OnGamepadMainMenuShown, self);
	self:UpdateFooter();
end

function VUIGP_RaidTargetingFreeSelectionMixin:OnHide()
	EventRegistry:UnregisterCallback("Gamepad.ShowMainMenu", self.OnGamepadMainMenuShown);
	VUIGP_GroupTargeting:StopTargeting();
end

function VUIGP_RaidTargetingFreeSelectionMixin:UpdateVisibility()
	if not VUIGP_InputUtil.IsGamepadUIEnabled() then
		self:Hide();
		return;
	end

	local inRaid = IsInRaid();
	if (IsInGroup() and (inRaid or EditModeManagerFrame:UseRaidStylePartyFrames())) then
		local raidFrame = inRaid and CompactRaidFrameContainer or CompactPartyFrame;
		self.raidTargetingFooter:SetParentFrame(raidFrame);
		self.raidTargetingFooter.inputLegend:SetFrameStrata("MEDIUM");

		self:Show();
	else
		self:Hide();
	end

	self:UpdateFooter();
end

function VUIGP_RaidTargetingFreeSelectionMixin:CanUseFocusButton()
	return VUIGP_GamepadMode.FrameControlsManager:GetShownFrameCount() == 0 and VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive();
end

function VUIGP_RaidTargetingFreeSelectionMixin:SetupFooter()
	local open = VUIGP_GamepadSharedUtility.CreatePromptedBinding(GAMEPAD_SHOULDER_LEFT, nil, "");
	open:AddCondition(function()
		return self:CanUseFocusButton();
	end);
	open:SetVisibilityType(VUIGP_PromptedBindingMixin.VISIBILITY_TYPE.ALWAYS);

	self.raidTargetingFooter = VUIGP_GamepadSharedUtility.CreatePromptedBindingFooter(self, "RaidTargetingFooter");
	self.raidTargetingFooter:AddPromptedBinding(open);
	self.raidTargetingFooter:Finalize();

	VUIGP_GamepadSharedUtility.BindingStack.InputBindingManager:BindToCoreBindingActive(GenerateClosure(self.UpdateFooter, self));
end

function VUIGP_RaidTargetingFreeSelectionMixin:UpdateFooter()
	if VUIGP_GroupTargeting:IsActive() then
		self.raidTargetingFooter:HideAndDeactivateBindings();
	else
		self.raidTargetingFooter:ShowAndActivateBindings();
		self.raidTargetingFooter:Refresh();
	end
end

function VUIGP_RaidTargetingFreeSelectionMixin:SetActive(inActive)
	local raidFrame = IsInRaid() and CompactRaidFrameContainer or CompactPartyFrame;
	if inActive then
		VUIGP_GroupTargeting:StartTargeting(raidFrame);
	else
		VUIGP_GroupTargeting:StopTargeting();
	end

	self:UpdateFooter();
end

function VUIGP_RaidTargetingFreeSelectionMixin:Toggle()
	local raidFrame = IsInRaid() and CompactRaidFrameContainer or CompactPartyFrame;
	if VUIGP_GroupTargeting:IsActive() then
		VUIGP_GroupTargeting:StopTargeting();
	else
		VUIGP_GroupTargeting:StartTargeting(raidFrame);
	end

	self:UpdateFooter();
end

function VUIGP_RaidTargetingFreeSelectionMixin:OnExitEditMode()
	self:UpdateVisibility();
end

function VUIGP_RaidTargetingFreeSelectionMixin:InitializeGamepad()
	self:UpdateVisibility();
end

function VUIGP_RaidTargetingFreeSelectionMixin:UninitializeGamepad()
	self:Hide();
end

function VUIGP_RaidTargetingFreeSelectionMixin:RegisterForTransitions()
	VUIGP_InputUtil.RegisterForInterfaceTransitions(self, nil);
	VUIGP_InputUtil.RegisterGamepadInit(self, GenerateClosure(self.InitializeGamepad, self));
	VUIGP_InputUtil.RegisterGamepadUninit(self, GenerateClosure(self.UninitializeGamepad, self));
end
