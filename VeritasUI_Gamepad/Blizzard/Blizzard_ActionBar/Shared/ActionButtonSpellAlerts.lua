-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_ActionButtonSpellAlertManager = {
	activeAlerts = { };		-- tracks which buttons have alerts
	SpellAlertType = EnumUtil.MakeEnum(
		"Default",
		"AssistedCombatRotation"
	);
};

local self = VUIGP_ActionButtonSpellAlertManager;

local function GetAlertFrame(actionButton, create)
	local alertType = self.activeAlerts[actionButton];
	local frame;
	if alertType == self.SpellAlertType.Default then
		frame = actionButton.SpellActivationAlert;
		if not frame and create then
			frame = CreateFrame("Frame", nil, actionButton, "VUIGP_ActionButtonSpellAlertTemplate");
			actionButton.SpellActivationAlert = frame;
			local frameWidth, frameHeight = actionButton:GetSize();
			actionButton.SpellActivationAlert:SetSize(frameWidth * 1.4, frameHeight * 1.4);
			actionButton.SpellActivationAlert:SetPoint("CENTER", actionButton, "CENTER", 0, 0);		
		end
	elseif alertType == self.SpellAlertType.AssistedCombatRotation then
		local assistedCombatRotationFrame = actionButton.AssistedCombatRotationFrame;
		frame = assistedCombatRotationFrame.SpellActivationAlert;
		if not frame and create then
			frame = CreateFrame("Frame", nil, assistedCombatRotationFrame, "VUIGP_ActionButtonSpellAlertTemplate");
			assistedCombatRotationFrame.SpellActivationAlert = frame;
			frame:SetAllPoints();
			-- replace textures
			VUIGP_SetAtlas(frame.ProcStartFlipbook, "OneButton_ProcStart_Flipbook");
			VUIGP_SetAtlas(frame.ProcLoopFlipbook, "OneButton_ProcLoop_Flipbook");
		end
	end
	return frame;
end

-- Spell alerts for buttons on normal action bars should use the altGlow instead if any
-- action bar has an AssistedCombatRotation action, as players should be focusing on that.
-- The alert for an AssistedCombatRotation action button still uses the regular anim.
local function CheckAndSetArtStyle(actionButton)
	local alertType = self.activeAlerts[actionButton];
	if alertType == self.SpellAlertType.AssistedCombatRotation then
		return;
	end

	if not actionButton.bar or not actionButton.bar.isNormalBar then
		return;
	end

	local alertFrame = GetAlertFrame(actionButton);
	if not alertFrame then
		assertsafe(false, "Missing spell alert frame for %s", actionButton:GetDebugName());
		return;
	end

	if AssistedCombatManager and AssistedCombatManager:ShouldDowngradeSpellAlertForButton(actionButton) then
		alertFrame.ProcStartFlipbook:Hide();
		alertFrame.ProcLoopFlipbook:Hide();
		alertFrame.ProcAltGlow:Show();
	else
		alertFrame.ProcStartFlipbook:Show();
		alertFrame.ProcLoopFlipbook:Show();
		alertFrame.ProcAltGlow:Hide();
	end
end

local function HideAlert(actionButton)
	local alertFrame = GetAlertFrame(actionButton);
	if not alertFrame then
		assertsafe(false, "Missing spell alert frame for %s", actionButton:GetDebugName());
		return;
	end

	alertFrame:Hide();
	alertFrame.ProcStartAnim:Stop();
	alertFrame.playingAnimation = false;
	self.activeAlerts[actionButton] = nil;
end

local function ShowAlert(actionButton, alertType, skipBirth)
	-- if there is an alert already, it must be a different type so hide it
	if self.activeAlerts[actionButton] then
		HideAlert(actionButton);
	end

	self.activeAlerts[actionButton] = alertType;
	local create = true;
	local alertFrame = GetAlertFrame(actionButton, create);
	alertFrame:Show();
	alertFrame.playingAnimation = true;
	CheckAndSetArtStyle(actionButton);

	if not skipBirth then
		alertFrame.ProcStartAnim:Play();
	else
		alertFrame.ProcLoop:Play();
	end
end

do
	local function RefreshArtStyles()
		self.useAltGlow = C_ActionBar.HasAssistedCombatActionButtons();
		for actionButton, alertType in pairs(self.activeAlerts) do
			CheckAndSetArtStyle(actionButton);
		end
	end
	EventRegistry:RegisterCallback("ActionButton.OnAssistedCombatRotationFrameChanged", RefreshArtStyles);
	EventRegistry:RegisterCallback("AssistedCombatManager.OnAssistedHighlightSpellChange", RefreshArtStyles);
	EventRegistry:RegisterCallback("AssistedCombatManager.OnSetUseAssistedHighlight", RefreshArtStyles);
	EventRegistry:RegisterCallback("AssistedCombatManager.RotationSpellsUpdated", RefreshArtStyles);
	CVarCallbackRegistry:RegisterCallback("assistedCombatReduceHighlights", RefreshArtStyles);
end

-- public functions

function VUIGP_ActionButtonSpellAlertManager:ShowAlert(actionButton, skipBirth)
	local currentAlertType = self.activeAlerts[actionButton];
	local alertType = self.SpellAlertType.Default;
	if actionButton.action and C_ActionBar.IsAssistedCombatAction(actionButton.action) then
		alertType = self.SpellAlertType.AssistedCombatRotation;
	end
	if currentAlertType ~= alertType then
		ShowAlert(actionButton, alertType, skipBirth);
	end
end

function VUIGP_ActionButtonSpellAlertManager:HideAlert(actionButton)
	local currentAlertType = self.activeAlerts[actionButton];
	if currentAlertType then
		HideAlert(actionButton);
	end
end

function VUIGP_ActionButtonSpellAlertManager:HasAlert(actionButton)
	local alertType = self.activeAlerts[actionButton];
	local hasAlert = not not alertType;
	return hasAlert, alertType;
end

VUIGP_ActionButtonSpellAlertMixin = {};

function VUIGP_ActionButtonSpellAlertMixin:OnLoad()
	self.ProcStartAnim:SetScript("OnFinished", function()
		self.ProcLoop:Play();
	end);
end

function VUIGP_ActionButtonSpellAlertMixin:OnHide()
	if self.ProcLoop:IsPlaying() then
		self.ProcLoop:Stop();
	end
end

function VUIGP_ActionButtonSpellAlertMixin:OnShow()
	if self.animationPlaying then
		self.ProcLoop:Play();
	end
end
