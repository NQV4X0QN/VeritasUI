-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_GamepadItemPickupCursorMixin = {};

local cursorHandlers = {};

function cursorHandlers.item(self)
	local itemLocation = C_Cursor.GetCursorItem();
	if itemLocation then
		local icon = C_Item.GetItemIcon(itemLocation);
		self.ItemIcon:SetTexture(icon);
		return true;
	end
end

function cursorHandlers.pet(self, id)
	local info = id and C_StableInfo.GetStablePetInfo(id);
	if info then
		self.ItemIcon:SetTexture(info.icon);
		return true;
	end
end

function VUIGP_GamepadItemPickupCursorMixin:OnLoad()
	self:RegisterEvent("CURSOR_CHANGED");
end

function VUIGP_GamepadItemPickupCursorMixin:OnEvent(event, ...)
	if not VUIGP_InputUtil.IsGamepadUIEnabled() or event ~= "CURSOR_CHANGED" then
		return;
	end

	local cursorType, arg1 = GetCursorInfo();
	if not cursorType then
		self:Hide();
	end

	local handler = cursorHandlers[cursorType];
	self:SetShown(handler and handler(self, arg1));
end
