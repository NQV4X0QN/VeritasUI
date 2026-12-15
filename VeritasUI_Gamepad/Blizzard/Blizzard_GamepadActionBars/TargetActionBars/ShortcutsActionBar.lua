-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
local Shared = import(".Shared");
local StaticOverrideActionBarMixin = import(".StaticOverrideActionBar");

VUIGP_GamepadShortcutsActionBarMixin = CreateFromMixins(StaticOverrideActionBarMixin);

function VUIGP_GamepadShortcutsActionBarMixin:OnLoad()
	VUIGP_GamepadMode.RegisterInputModifierStateChangeCallback(self.OnInputModifierStateChanged, self);
	StaticOverrideActionBarMixin.OnLoad(self);
end

function VUIGP_GamepadShortcutsActionBarMixin:OnInputModifierStateChanged(isActive)
	self:ActivateOrDeactivateOverrideBar(isActive);
end

function VUIGP_GamepadShortcutsActionBarMixin:OnShow()
	self:RegisterUnitEvent("UNIT_AURA", "player");
	self:RegisterUnitEvent("UNIT_PORTRAIT_UPDATE", "focus");

	self:RefreshBuffsButton();
	self:RefreshFocusButton();

	VUIGP_GamepadMainActionBarFrame:SetShoulderIcons("gamepad-targeting-shortcuts", "gamepad-targeting-shortcuts");
end

function VUIGP_GamepadShortcutsActionBarMixin:OnHide()
	self:UnregisterEvent("UNIT_AURA");
	self:UnregisterEvent("UNIT_PORTRAIT_UPDATE");

	VUIGP_GamepadMainActionBarFrame:ResetShoulderIcons();
end

function VUIGP_GamepadShortcutsActionBarMixin:OnEvent(event, ...)
	if event == "UNIT_AURA" then
		local unitTarget = ...;
		if unitTarget == "player" then
			self:RefreshBuffsButton();
		end
	elseif event == "UNIT_PORTRAIT_UPDATE" then
		local unit = ...;
		if unit == "focus" then
			self:RefreshFocusButton();
		end
	end
end

function VUIGP_GamepadShortcutsActionBarMixin:RefreshBuffsButton()
	-- Defer refreshes until the end of the frame to ensure the buff frame refreshes first
	RunNextFrame(function()
		local canUse = BuffFrame and BuffFrame:IsShown() and BuffFrame:HasActiveAura();
		self:SetButtonEnabled(self.faceTopButton, canUse);
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpDpadLeft()
	self.dpadLeftButton.SpecialActionIcon:SetTexture("Interface\\Icons\\Misc_arrowleft");
	self.dpadLeftButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.dpadLeftButton, function()
		VUIGP_GamepadMainActionBarFrame:PreviousActionBarPage();
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpDpadTop()
	VUIGP_SetAtlas(self.dpadTopButton.SpecialActionIcon, "gamepad-radial-icon-quests");
	self.dpadTopButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.dpadTopButton, function()
		if ObjectiveTrackerFrame and ObjectiveTrackerFrame:IsShown() then
			VUIGP_GamepadMode.FrameControlsManager:FrameShown(ObjectiveTrackerFrame);
		end
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpDpadRight()
	self.dpadRightButton.SpecialActionIcon:SetTexture("Interface\\Icons\\Misc_arrowright");
	self.dpadRightButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.dpadRightButton, function()
		VUIGP_GamepadMainActionBarFrame:NextActionBarPage();
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpDpadBottom()
	self.dpadBottomButton.SpecialActionIcon:SetTexture("Interface\\Icons\\UI_Chat");
	self.dpadBottomButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.dpadBottomButton, function()
		local activeChatFrame = FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK);
		if activeChatFrame and activeChatFrame:IsShown() then
			activeChatFrame:SetGamepadFocus();
		end
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpFaceLeft()
	self.faceLeftButton.SpecialActionIcon:SetTexture("Interface\\Icons\\UI_WarMode");
	self.faceLeftButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.faceLeftButton, ToggleSheath);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpFaceTop()
	VUIGP_SetAtlas(self.faceTopButton.SpecialActionIcon, "gamepad-radial-icon-viewbuffs");
	self.faceTopButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.faceTopButton, function()
		if not BuffFrame:SetGamepadFocus() then
			DebuffFrame:SetGamepadFocus();
		end
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpFaceRight()
	VUIGP_SetAtlas(self.faceRightButton.SpecialActionIcon, "gamepad-radial-icon-bags");
	self.faceRightButton.SpecialActionIcon:Show();

	Shared.SetButtonHandler(self.faceRightButton, function()
		ToggleAllBags();
	end);
end

function VUIGP_GamepadShortcutsActionBarMixin:ResetFaceBottom()
	Shared.ResetTargetingButton(self.faceBottomButton);
end

function VUIGP_GamepadShortcutsActionBarMixin:SetUpFaceBottom()
	self:RefreshFocusButton();

	VUIGP_SetAtlas(self.faceBottomButton.IconOverlay, "gamepad-targeting-overlay");
	self.faceBottomButton.IconOverlay:Show();

	Shared.SetUpTargetingButton(self.faceBottomButton, "focus");
end

function VUIGP_GamepadShortcutsActionBarMixin:RefreshFocusButton()
	if UnitExists("focus") then
		SetPortraitTexture(self.faceBottomButton.SpecialActionIcon, "focus");
		self.faceBottomButton.SpecialActionIcon:Show();
		self:SetButtonEnabled(self.faceBottomButton, true);
	else
		self.faceBottomButton.SpecialActionIcon:Hide();
		self:SetButtonEnabled(self.faceBottomButton, false);
	end
end
