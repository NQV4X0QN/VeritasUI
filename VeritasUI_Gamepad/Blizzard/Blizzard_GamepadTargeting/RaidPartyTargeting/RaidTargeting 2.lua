-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_RaidTargetingManagerMixin = {};

function VUIGP_RaidTargetingManagerMixin:OnLoad()
	self.isRaidTargetingActive = false;
	self.targetUnit = nil;
end

function VUIGP_RaidTargetingManagerMixin:IsActive()
	return self.isRaidTargetingActive;
end

function VUIGP_RaidTargetingManagerMixin:SetActive(inActive)
	self.isRaidTargetingActive = inActive;
	if (not self.isRaidTargetingActive) then
		self:SetTargetUnit(nil);
	end
end

function VUIGP_RaidTargetingManagerMixin:GetTargetUnit()
	return self.targetUnit;
end

function VUIGP_RaidTargetingManagerMixin:HasTargetUnit()
	return self.targetUnit ~= nil;
end

--inUnit should be a unit string like "raid4"
function VUIGP_RaidTargetingManagerMixin:SetTargetUnit(inUnit)
	self.targetUnit = inUnit;
end
