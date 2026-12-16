-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_GamepadClassActionButtonMixin = {};

function VUIGP_GamepadClassActionButtonMixin:OnLoad()
	VUIGP_GamepadActionBarStandardButtonMixin.OnLoad(self);

	-- These don't refer to actual actions, they are just styled as action buttons
	self.action = 0;
	self:SetAttribute("action", 0);
	self:UpdateAction();
	C_ActionBar.UnregisterActionUIButton(self);

	-- Use the round style
	local size = VUIGP_GamepadActionBarStyleUtil.CIRCULAR_BUTTON_EXPANDED_SIZE;
	self:SetShapeToCircle();
	self:UpdateEmptySlotBackgroundTexture();
	self:SetSize(size, size);
	self.CircleShadow:ClearAllPoints();
	self.CircleShadow:SetPoint("TOPLEFT", -4, 4);
	self.CircleShadow:SetPoint("BOTTOMRIGHT", 4, -4);
	self.CheckedTexture:ClearAllPoints();
	self.CheckedTexture:SetPoint("TOPLEFT", -4, 4);
	self.CheckedTexture:SetPoint("BOTTOMRIGHT", 4, -4);

	local _, relativeTo, _, x, y = self:GetPoint(1);
	self.anchorInfo = { relativeTo=relativeTo, x=x, y=y };
end

function VUIGP_GamepadClassActionButtonMixin:OnShow()
	VUIGP_ActionBarActionButtonMixin.OnShow(self);

	if self.inputPromptKey then
		-- This must be remembered, since if the button gets hidden while a flyout is open it will
		-- have the wrong parent.
		self.inputPrompt = self:GetParent()[self.inputPromptKey];
		self.inputPrompt:Show();
	end
end

function VUIGP_GamepadClassActionButtonMixin:OnHide()
	VUIGP_ActionBarActionButtonMixin.OnHide(self);

	self:ClosePopup();

	if self.inputPrompt then
		self.inputPrompt:Hide();
		self.inputPrompt = nil;
	end
end

function VUIGP_GamepadClassActionButtonMixin:ApplyExtraButtonStylesForState(state)
	local focusState = VUIGP_GamepadActionBarStyleUtil.FOCUS_STATES.EXPANDED;
	local styleParams = VUIGP_GamepadActionBarStyleUtil.circleStyleParams;
	VUIGP_GamepadActionBarStyleUtil.ApplyExtraButtonStyles(self, state, focusState, styleParams, self.anchorInfo);
end

-- Implemented as a per-frame OnUpdate check for now: We can't use OnGamePadButtonDown and
-- OnGamepadButtonUp since we don't want to block inputs, and the up event is only called for the
-- frame that blocked input in the down event. Eventually it'd be better to do this in the same
-- place where the modifiers are handled.
function VUIGP_GamepadClassActionButtonMixin:OnUpdate(_)
	do return; end -- VeritasUI: R1+R2 is Glue/Radial.lua's secure handler (see PATCHES).
	local isShoulderDown = IsKeyDown(self.shoulderButton);
	local isTriggerDown = IsKeyDown(self.triggerButton);

	if self.isPressed then
		if not isShoulderDown or not isTriggerDown then
			self:TriggerSecureClick("LeftButton", false);
		end
	else
		if isShoulderDown and isTriggerDown and VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive() then
			self:TriggerSecureClick("LeftButton", true);
			-- Consume and reset targeting modifiers to ensure tab targeting doesn't kick in, and
			-- that analog targeting gets disabled.
			VUIGP_GamepadTargetLogic:ConsumeModifier();
			VUIGP_GamepadMode.ResetModifiers();
		end
	end
end

function VUIGP_GamepadClassActionButtonMixin:ApplyPressedStyle(pressed)
	self.isPressed = pressed;
	VUIGP_GamepadActionBarButtonMixin.ApplyPressedStyle(self, pressed);
end

function VUIGP_GamepadClassActionButtonMixin:ReapplyStyle()
	local isPressed = IsKeyDown(self.shoulderButton) and IsKeyDown(self.triggerButton);
	self:ApplyPressedStyle(isPressed);
end
