-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
local Shared = import(".Shared");
local StaticOverrideActionBarMixin = import(".StaticOverrideActionBar");

VUIGP_GamepadFriendlyTargetingActionBarMixin = CreateFromMixins(StaticOverrideActionBarMixin);

function VUIGP_GamepadFriendlyTargetingActionBarMixin:OnLoad()
	self.swapLeftAndRightCvar = "GamepadSwapFriendlyTargetActions";
	self.usePartyTargeting = C_CVar.GetCVarBool("GamepadUsePartyTargeting");

	StaticOverrideActionBarMixin.OnLoad(self);

	VUIGP_GamepadMode.RegisterTargetModifierStateChanged(self.OnTargetModifierStateChanged, self);
	VUIGP_GamepadMode.RegisterTargetModifierStateCancelled(self.OnTargetModifierStateCancelled, self);

	CVarCallbackRegistry:RegisterCallback("GamepadUsePartyTargeting", function(_, value)
		self.usePartyTargeting = tonumber(value) ~= 0;
	end);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:OnShow()
	self:RegisterEvent("GROUP_JOINED");
	self:RegisterEvent("GROUP_LEFT");
	self:RegisterEvent("GROUP_ROSTER_UPDATE");
	self:RegisterEvent("PLAYER_TARGET_CHANGED");
	self:RegisterUnitEvent("UNIT_PET", "player");
	self:RegisterUnitEvent("UNIT_PORTRAIT_UPDATE", "player", "pet", "targettarget");
	self:RegisterUnitEvent("UNIT_TARGET", "target");

	self:RefreshAssistButton();
	self:RefreshGroupTargeting();
	self:RefreshPlayerPortrait();
	self:RefreshPetButton();

	VUIGP_GamepadMainActionBarFrame:SetShoulderIcons("gamepad-targeting-friendly", "gamepad-targeting-shortcuts");
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:OnHide()
	self:UnregisterEvent("GROUP_JOINED");
	self:UnregisterEvent("GROUP_LEFT");
	self:UnregisterEvent("GROUP_ROSTER_UPDATE");
	self:UnregisterEvent("PLAYER_TARGET_CHANGED")
	self:UnregisterEvent("UNIT_PET");
	self:UnregisterEvent("UNIT_PORTRAIT_UPDATE");
	self:UnregisterEvent("UNIT_TARGET");

	if VUIGP_GroupTargeting:IsActive() then
		VUIGP_RaidTargetingFreeSelection:SetActive(false);
	end

	VUIGP_GamepadMainActionBarFrame:ResetShoulderIcons();
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:OnEvent(event, ...)
	local handler = self[event];
	if handler then
		handler(self, ...);
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:GROUP_JOINED()
	self:RefreshGroupTargeting();
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:GROUP_LEFT()
	self:RefreshGroupTargeting();
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:GROUP_ROSTER_UPDATE()
	self:RefreshGroupTargeting();
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:PLAYER_TARGET_CHANGED()
	self:RefreshAssistButton();
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:UNIT_PORTRAIT_UPDATE(unit)
	if unit == "player" then
		self:RefreshPlayerPortrait();
	elseif unit == "pet" then
		self:RefreshPetButton();
	elseif unit == "targettarget" then
		self:RefreshAssistButton();
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:UNIT_PET(ownerUnit)
	if ownerUnit == "player" then
		self:RefreshPetButton();
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:UNIT_TARGET(unitTarget)
	if unitTarget == "target" then
		self:RefreshAssistButton();
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:OnTargetModifierStateChanged(newState)
	self:ActivateOrDeactivateOverrideBar(newState == VUIGP_GamepadTargetingState.FRIENDLY);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:OnTargetModifierStateCancelled(prevState)
	if prevState == VUIGP_GamepadTargetingState.FRIENDLY then
		self:DeactivateOverrideBar();
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:RefreshGroupTargeting()
	local function SetClassColorTexture(texture, unit)
		local loc = PlayerLocation:CreateFromUnit(unit);
		local class = C_PlayerInfo.GetClass(loc);
		local color = C_ClassColor.GetClassColor(class);
		texture:SetColorTexture(color.r, color.g, color.b, 1);
	end

	for _, actionButton in ipairs(self.dpadButtons) do
		actionButton.SpecialActionIcon:Hide();
		actionButton.IconOverlay:Hide();
	end

	local isInGroup = IsInGroup();
	local usePartyTargeting = isInGroup and self.usePartyTargeting and not IsInRaid();
	local useRaidTargeting = isInGroup and not usePartyTargeting;

	if useRaidTargeting then
		VUIGP_SetAtlas(self.dpadLeftButton.SpecialActionIcon, "gamepad-targeting-left");
		VUIGP_SetAtlas(self.dpadTopButton.SpecialActionIcon, "gamepad-targeting-up");
		VUIGP_SetAtlas(self.dpadRightButton.SpecialActionIcon, "gamepad-targeting-right");
		VUIGP_SetAtlas(self.dpadBottomButton.SpecialActionIcon, "gamepad-targeting-down");

		Shared.SetButtonHandler(self.dpadLeftButton, GenerateClosure(SmartNavigation.NavigateLeft, SmartNavigation), true);
		Shared.SetButtonHandler(self.dpadTopButton, GenerateClosure(SmartNavigation.NavigateUp, SmartNavigation), true);
		Shared.SetButtonHandler(self.dpadRightButton, GenerateClosure(SmartNavigation.NavigateRight, SmartNavigation), true);
		Shared.SetButtonHandler(self.dpadBottomButton, GenerateClosure(SmartNavigation.NavigateDown, SmartNavigation), true);

		for _, actionButton in ipairs(self.dpadButtons) do
			self:SetButtonEnabled(actionButton, true);
			actionButton.SpecialActionIcon:Show();
		end

		VUIGP_RaidTargetingFreeSelection:SetActive(true);
	elseif usePartyTargeting then
		local mapping = {
			party1 = self.dpadTopButton,
			party2 = self.dpadRightButton,
			party3 = self.dpadBottomButton,
			party4 = self.dpadLeftButton,
		};

		for unit, actionButton in pairs(mapping) do
			Shared.SetUpTargetingButton(actionButton, unit);

			actionButton.IconOverlay:Show();

			if UnitExists(unit) then
				SetPortraitTexture(actionButton.SpecialActionIcon, unit);
				actionButton.SpecialActionIcon:Show();
				self:SetButtonEnabled(actionButton, true);
			else
				self:SetButtonEnabled(actionButton, false);
			end
		end
	else
		self.dpadLeftButton:SetScript("OnClick", nil);
		self.dpadTopButton:SetScript("OnClick", nil);
		self.dpadRightButton:SetScript("OnClick", nil);
		self.dpadBottomButton:SetScript("OnClick", nil);

		for _, actionButton in ipairs(self.dpadButtons) do
			self:SetButtonEnabled(actionButton, false);
		end
	end

	if not useRaidTargeting and VUIGP_GroupTargeting:IsActive() then
		VUIGP_RaidTargetingFreeSelection:SetActive(false);
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:RefreshPlayerPortrait()
	SetPortraitTexture(self.faceBottomButton.SpecialActionIcon, "player");
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:RefreshPetButton()
	if UnitExists("pet") then
		SetPortraitTexture(self.faceLeftButton.SpecialActionIcon, "pet");
		self.faceLeftButton.SpecialActionIcon:Show();
		self:SetButtonEnabled(self.faceLeftButton, true);
	else
		self.faceLeftButton.SpecialActionIcon:Hide();
		self:SetButtonEnabled(self.faceLeftButton, false);
	end
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:RefreshAssistButton()
	Shared.RefreshAssistButton(self, self.faceRightButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetDpadLeft()
	Shared.ResetTargetingButton(self.dpadLeftButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetDpadTop()
	Shared.ResetTargetingButton(self.dpadTopButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetDpadRight()
	Shared.ResetTargetingButton(self.dpadRightButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetDpadBottom()
	Shared.ResetTargetingButton(self.dpadBottomButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetFaceLeft()
	Shared.ResetTargetingButton(self.faceLeftButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:SetUpFaceLeft()
	self:RefreshPetButton();

	VUIGP_SetAtlas(self.faceLeftButton.IconOverlay, "gamepad-targeting-overlay");
	self.faceLeftButton.IconOverlay:Show();

	Shared.SetUpTargetingButton(self.faceLeftButton, "pet");
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetFaceTop()
	Shared.ResetTargetMarkerButton(self, self.faceTopButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:SetUpFaceTop()
	Shared.SetUpTargetMarkerButton(self, self.faceTopButton, 1);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetFaceRight()
	Shared.ResetTargetingButton(self.faceRightButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:SetUpFaceRight()
	self:RefreshAssistButton();

	VUIGP_SetAtlas(self.faceRightButton.IconOverlay, "gamepad-targeting-overlay");
	self.faceRightButton.IconOverlay:Show();

	Shared.SetUpTargetingButton(self.faceRightButton, "targettarget");
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:ResetFaceBottom()
	Shared.ResetTargetingButton(self.faceBottomButton);
end

function VUIGP_GamepadFriendlyTargetingActionBarMixin:SetUpFaceBottom()
	self:RefreshPlayerPortrait();

	VUIGP_SetAtlas(self.faceBottomButton.IconOverlay, "gamepad-targeting-overlay");
	self.faceBottomButton.IconOverlay:Show();
	self.faceBottomButton.SpecialActionIcon:Show();

	Shared.SetUpTargetingButton(self.faceBottomButton, "player");
end
