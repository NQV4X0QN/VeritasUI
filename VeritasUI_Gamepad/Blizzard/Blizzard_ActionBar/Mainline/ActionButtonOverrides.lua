-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
function VUIGP_BaseActionButtonMixin:UpdateButtonArt()
	if (not self.SlotArt or not self.SlotBackground) then
		return;
	end
	local parent = self:GetParent();
	VUIGP_SetAtlas(self.SlotArt, "ui-hud-actionbar-iconframe-slot");
	self.SlotArt:SetDesaturated(false);
	self.SlotArt:SetAlpha(1.0);
	self.SlotArt:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0);
	self.SlotArt:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0);

	if (self.bar and not self.bar.hideBarArt) then
		self.SlotArt:Show();
		self.SlotBackground:Hide();

		VUIGP_SetButtonAtlas(self, "SetNormalAtlas", "UI-HUD-ActionBar-IconFrame");
		self.NormalTexture:SetDrawLayer("OVERLAY");
		self.NormalTexture:SetSize(46, 45);

		VUIGP_SetButtonAtlas(self, "SetPushedAtlas", "UI-HUD-ActionBar-IconFrame-Down");
		self.PushedTexture:SetDrawLayer("OVERLAY");
		self.PushedTexture:SetSize(46, 45);
	else
		self.SlotArt:Hide();
		self.SlotBackground:Show();

		VUIGP_SetButtonAtlas(self, "SetNormalAtlas", "UI-HUD-ActionBar-IconFrame-AddRow");
		self.NormalTexture:SetDrawLayer("OVERLAY");
		self.NormalTexture:SetSize(51, 51);

		VUIGP_SetButtonAtlas(self, "SetPushedAtlas", "UI-HUD-ActionBar-IconFrame-AddRow-Down");
		self.PushedTexture:SetDrawLayer("OVERLAY");
		self.PushedTexture:SetSize(51, 51);
	end
end
