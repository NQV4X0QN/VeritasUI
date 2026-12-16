-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_GamepadScrollBarHintMixin = {};

function VUIGP_GamepadScrollBarHintMixin:OnLoad()
	VUIGP_InputUtil.RegisterForInterfaceTransitions(self);
	VUIGP_InputUtil.RegisterGamepadUninit(self, GenerateClosure(self.GamepadUninit, self));
end

function VUIGP_GamepadScrollBarHintMixin:GamepadUninit()
	self:Hide();
end

function VUIGP_GamepadScrollBarHintMixin:SetOwner(owner, anchor, offsetX, offsetY)
	self:ClearAllPoints();
	self:SetParent(owner);
	self:SetPoint("CENTER", owner, anchor, offsetX, offsetY);
end
