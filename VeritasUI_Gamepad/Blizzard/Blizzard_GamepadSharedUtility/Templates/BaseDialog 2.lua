-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_GamepadBaseDialogMixin = {};

function VUIGP_GamepadBaseDialogMixin:GamepadBaseDialog_OnLoad()
	VUIGP_InputUtil.RegisterForInterfaceTransitions(self);
	VUIGP_InputUtil.RegisterGamepadSetup(self, GenerateClosure(self.SetupGamepad, self));
	VUIGP_InputUtil.RegisterGamepadInit(self, GenerateClosure(self.InitGamepad, self));
	VUIGP_InputUtil.RegisterGamepadUninit(self, GenerateClosure(self.UninitGamepad, self));
end

function VUIGP_GamepadBaseDialogMixin:GamepadBaseDialog_OnShow()
	VUIGP_GamepadMode.FrameControlsManager:FrameShown(self);
end

function VUIGP_GamepadBaseDialogMixin:GamepadBaseDialog_OnHide()
	VUIGP_GamepadMode.FrameControlsManager:FrameHidden(self);
end

function VUIGP_GamepadBaseDialogMixin:CreateGamepadFooter()
	local footer = VUIGP_GamepadSharedUtility.CreatePromptedBindingFooter(self);
	footer:AddStandardSelectPrompt();
	footer:AddStandardBackPrompt();
	footer:Finalize();
	return footer;
end

function VUIGP_GamepadBaseDialogMixin:SetupGamepad()
	self.gamepadFooter = self:CreateGamepadFooter();
end

function VUIGP_GamepadBaseDialogMixin:InitGamepad()
	if self.CloseButton then
		self.CloseButton:Hide();
	end
end

function VUIGP_GamepadBaseDialogMixin:UninitGamepad()
	if self.CloseButton then
		self.CloseButton:Show();
	end
end

function VUIGP_GamepadBaseDialogMixin:FocusGamepad()
	if self.gamepadFooter then
		self.gamepadFooter:ShowAndActivateBindings();
	end
end

function VUIGP_GamepadBaseDialogMixin:UnfocusGamepad()
	if self.gamepadFooter then
		self.gamepadFooter:HideAndDeactivateBindings();
	end
end
