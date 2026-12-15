-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
--------------------------------------------------------------------------------
-- VUIGP_GamepadSpellFlyoutPopupButtonMixin
--------------------------------------------------------------------------------

VUIGP_GamepadSpellFlyoutPopupButtonMixin = CreateFromMixins(SpellFlyoutPopupButtonMixin, VUIGP_GamepadFlyoutPopupButtonMixin);

function VUIGP_GamepadSpellFlyoutPopupButtonMixin:OnShow()
	self:RegisterUnitEvent("UNIT_AURA", "player");
end

function VUIGP_GamepadSpellFlyoutPopupButtonMixin:OnHide()
	self:UnregisterEvent("UNIT_AURA");
end

function VUIGP_GamepadSpellFlyoutPopupButtonMixin:OnEvent(event, ...)
	if event == "UNIT_AURA" then
		self:UpdateState();
	end
end

-- Overrides SpellFlyoutPopupButtonMixin:OnClick
function VUIGP_GamepadSpellFlyoutPopupButtonMixin:OnClick()
	if not self:HandleClick() then
		SpellFlyoutPopupButtonMixin.OnClick(self);
	end
end

--------------------------------------------------------------------------------
-- VUIGP_GamepadSpellFlyoutMixin
--------------------------------------------------------------------------------

VUIGP_GamepadSpellFlyoutMixin = CreateFromMixins(SpellFlyoutMixin, VUIGP_GamepadFlyoutMixin);

-- Overrides VUIGP_GamepadFlyoutMixin:OnLoad
function VUIGP_GamepadSpellFlyoutMixin:OnLoad()
	SpellFlyoutMixin.OnLoad(self);
	VUIGP_GamepadFlyoutMixin.OnLoad(self);
end

-- Overrides VUIGP_GamepadFlyoutMixin:OnShow
function VUIGP_GamepadSpellFlyoutMixin:OnShow()
	SpellFlyoutMixin.OnShow(self);
	VUIGP_GamepadFlyoutMixin.OnShow(self);
end

-- Overrides VUIGP_GamepadFlyoutMixin:OnHide
function VUIGP_GamepadSpellFlyoutMixin:OnHide()
	SpellFlyoutMixin.OnHide(self);
	VUIGP_GamepadFlyoutMixin.OnHide(self);
end

-- Overrides SpellFlyoutMixin:ShowAllRanks
function VUIGP_GamepadSpellFlyoutMixin:ShowAllRanks()
	return false;
end
