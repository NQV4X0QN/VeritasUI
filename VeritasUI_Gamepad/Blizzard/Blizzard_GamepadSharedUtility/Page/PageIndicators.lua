-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas

VUIGP_GamepadPageIndicatorMixin = {};

function VUIGP_GamepadPageIndicatorMixin:SetOnClick(func, owner)
	self:SetScript("OnClick", GenerateClosure(func, owner));
end

function VUIGP_GamepadPageIndicatorMixin:OnHide()
	self:SetScript("OnClick", nil);
end

function VUIGP_GamepadPageIndicatorMixin:SetEnabledCondition(func)
	self.enabledCondition = func;
end

function VUIGP_GamepadPageIndicatorMixin:SetEnabled(enabled)
	if enabled then
		self:GetNormalTexture():SetVertexColor(1, 1, 1, 1);		
	else
		self:GetNormalTexture():SetVertexColor(GAMEPAD_TAB_INDICATOR_BUTTON_INPUT_ICON_DISABLED_COLOR:GetRGBA());
	end
end

function VUIGP_GamepadPageIndicatorMixin:UpdateEnabledState()
	if self.enabledCondition and not self.enabledCondition() then
		self:SetEnabled(false);
		return;
	end

	self:SetEnabled(true);
end
