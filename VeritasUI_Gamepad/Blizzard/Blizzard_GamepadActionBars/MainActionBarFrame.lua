-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
local AUTO_ATTACK_SPELL_ID = 6603;
local AUTO_RANGED_ATTACK_SPELL_ID = 75;

VUIGP_GamepadMainActionBarFrameMixin = {};

function VUIGP_GamepadMainActionBarFrameMixin:GetActionBars()
	return self.PageUnit.actionBars;
end

local function AreActionBarsUsable(self)
	if self.editModeActive then
		return true;
	end
	return VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive();
end

local function InTargetingModifierVisualDelay()
	return VUIGP_GamepadMode.IsTargetingModifierDown() and not VUIGP_GamepadMode.HasTargetingModifierVisualState();
end

function VUIGP_GamepadMainActionBarFrameMixin:AssignActionBarUsableConditionalFunc()
	local actionBars = self:GetActionBars();
	for _, value in pairs(actionBars) do
		value:SetIsActionBarUsableFunc(function()
			return AreActionBarsUsable(self);
		end);
	end
end

function VUIGP_GamepadMainActionBarFrameMixin:RefreshSecondaryActionbarVisibility()
	local actionBars = self:GetActionBars();

	actionBars.bottomBar:RefreshActionBarVisibility();
	actionBars.leftBar:RefreshActionBarVisibility();
	actionBars.rightBar:RefreshActionBarVisibility();
end

--[[
	Checks if the action bars should be collapsed or not.
]]
function VUIGP_GamepadMainActionBarFrameMixin:UpdateActionBarFocusedState()
	local actionBarUsability = AreActionBarsUsable(self);
	local inTargetingModifierVisualDelay = InTargetingModifierVisualDelay();

	if actionBarUsability then
		-- Refresh to active state using Mod key event handler
		self.PageUnit:ActionBarModKeyDownStateCheck();
	else
		local actionBars = self:GetActionBars();
		for i, actionBar in pairs(actionBars) do
			if not inTargetingModifierVisualDelay then
				actionBar:HideHighlight();
			end
		end
	end
	self.PageUnit:ShowModifierIcons(actionBarUsability or inTargetingModifierVisualDelay);
	self:UpdateInteractIcons();
end

function VUIGP_GamepadMainActionBarFrameMixin:NextActionBarPage()
	self.PageUnit:ClickChangePageButton("LeftButton", true);
end

function VUIGP_GamepadMainActionBarFrameMixin:PreviousActionBarPage()
	self.PageUnit:ClickChangePageButton("RightButton", true);
end

function VUIGP_GamepadMainActionBarFrameMixin:CycleActionBarPages()
	self.PageUnit:ClickChangePageButton("LeftButton", true);
end

function VUIGP_GamepadMainActionBarFrameMixin:ResyncAttackState()
	self.isMeleeAttacking = C_Spell.IsCurrentSpell(AUTO_ATTACK_SPELL_ID);
	self:RefreshAttackFlash();
	self:UpdateInteractIcons();
end

function VUIGP_GamepadMainActionBarFrameMixin:InitializeGamepad()
	self:Show();
	self:RegisterEvent("PLAYER_ENTER_COMBAT");
	self:RegisterEvent("PLAYER_LEAVE_COMBAT");
	self:RegisterEvent("START_AUTOREPEAT_SPELL");
	self:RegisterEvent("STOP_AUTOREPEAT_SPELL");
	self:RegisterEvent("PET_ORDER_MOVE_TO_PENDING_CHANGED");
	self:RegisterEvent("UPDATE_BONUS_ACTIONBAR");
	self:RegisterEvent("PLAYER_TARGET_CHANGED");
	self:RegisterEvent("LOOT_CLOSED");
	self:ResyncAttackState();
end

function VUIGP_GamepadMainActionBarFrameMixin:UninitializeGamepad()
	self:Hide();
	self:UnregisterEvent("PLAYER_ENTER_COMBAT");
	self:UnregisterEvent("PLAYER_LEAVE_COMBAT");
	self:UnregisterEvent("START_AUTOREPEAT_SPELL");
	self:UnregisterEvent("STOP_AUTOREPEAT_SPELL");
	self:UnregisterEvent("PET_ORDER_MOVE_TO_PENDING_CHANGED");
	self:UnregisterEvent("UPDATE_BONUS_ACTIONBAR");
	self:UnregisterEvent("PLAYER_TARGET_CHANGED");
	self:UnregisterEvent("LOOT_CLOSED");
end

function VUIGP_GamepadMainActionBarFrameMixin:OnAutoLootCVarChanged()
	self.autoLootOnTap = CVarCallbackRegistry:GetCVarValueBool("autoLootDefault");
end

function VUIGP_GamepadMainActionBarFrameMixin:OnAutoRangedCombatCVarChanged()
	self:ResyncAttackState();
end

function VUIGP_GamepadMainActionBarFrameMixin:SetUseCompactLayout(useCompactLayout)
	local oldVal = self.useCompactLayout;
	self.useCompactLayout = useCompactLayout;
	return oldVal;
end

function VUIGP_GamepadMainActionBarFrameMixin:SetShowEmptyBars(showEmptyBars)
	local oldVal = self.showEmptyBars;
	self.showEmptyBars = showEmptyBars;
	return oldVal;
end

function VUIGP_GamepadMainActionBarFrameMixin:SetShowButtonPrompts(showButtonIcons)
	local oldVal = self.showButtonIcons;
	self.showButtonIcons = showButtonIcons;
	return oldVal;
end

function VUIGP_GamepadMainActionBarFrameMixin:SetShowHighlight(showHighlight)
	local oldVal = self.showHighlight;
	self.showHighlight = showHighlight;
	return oldVal;
end

function VUIGP_GamepadMainActionBarFrameMixin:SetShouldExpand(shouldExpand)
	local oldVal = self.shouldExpand;
	self.shouldExpand = shouldExpand;
	return oldVal;
end

function VUIGP_GamepadMainActionBarFrameMixin:RefreshCompactLayout()
	self.PageUnit:RefreshCompactLayout();
end

function VUIGP_GamepadMainActionBarFrameMixin:RefreshActiveActionBar()
	self.PageUnit:ActionBarModKeyDownStateCheck();
end

function VUIGP_GamepadMainActionBarFrameMixin:OnLoad()
	-- Edit Mode Settings
	self.useCompactLayout = false;
	self.showEmptyBars = true;
	self.showButtonIcons = false;
	self.showHighlight = true;
	self.shouldExpand = true;
	self.buttonOwners = {};

	-- VeritasUI PROBE (test/gamepad-editmode-probe): Forever's Edit Mode registration put back, to measure.
	EditModeSystemMixin.OnSystemLoad(self);

	self:AssignActionBarUsableConditionalFunc();
	self.PageUnit:ActionBarModKeyDownStateCheck();

	self:RegisterEvent("PLAYER_ENTERING_WORLD");
	self.PageUnit:StartListeningForModifierUpdates();

	self.autoLootOnTap = CVarCallbackRegistry:GetCVarValueBool("autoLootDefault");
	CVarCallbackRegistry:RegisterCallback("autoLootDefault", self.OnAutoLootCVarChanged, self);
	CVarCallbackRegistry:RegisterCallback("autoRangedCombat", self.OnAutoRangedCombatCVarChanged, self);

	VUIGP_InputUtil.RegisterForInterfaceTransitions(self);
	VUIGP_InputUtil.RegisterGamepadInit(self, GenerateClosure(self.InitializeGamepad, self));
	VUIGP_InputUtil.RegisterGamepadUninit(self, GenerateClosure(self.UninitializeGamepad, self));

	EventUtil.ContinueOnVariablesLoaded(GenerateClosure(self.PostVariableSetUp, self));

	CVarCallbackRegistry:SetCVarCachable("GamepadSwapTargetModifiers");
	CVarCallbackRegistry:RegisterCallback("GamepadSwapTargetModifiers", self.ResetShoulderIcons, self);
	VUIGP_GamepadMode.RegisterTargetModifierChanged(self.UpdateShoulderHighlight, self);

	VUIGP_GamepadSharedUtility.CreateDownClickButton("CycleActionBarPageButton", self,
		function() self:CycleActionBarPages() end, nil, GAMEPAD_BUTTON_ANY_DOWN);

	-- The prompt for this page unit's paging exists in the persistent input legend, so the default prompt is not needed.
	self.PageUnit:SetPageTrackerPagingPromptVisibility(false);
end

function VUIGP_GamepadMainActionBarFrameMixin:OnShow()
	self:ResetShoulderIcons();
end

function VUIGP_GamepadMainActionBarFrameMixin:OnHide()
	EditModeSystemMixin.OnSystemHide(self);	-- VeritasUI PROBE
end

local function MakeInteractAction(unit)
	return function(isHoldAction, gamepadActionBarFrame)
		-- This isn't strictly necessary to be unconditional, but cover our bases in case of any
		-- bugs where `SetUseAutoLootToggle` hasn't been reset after a prior autoloot.
		C_AutoLoot.SetUseAutoLootToggle(gamepadActionBarFrame.autoLootOnTap ~= isHoldAction);
		C_PlayerInteractionManager.InteractUnit(unit);

		if isHoldAction then
			C_AutoLoot.SetUseAutoLootToggle(gamepadActionBarFrame.autoLootOnTap);
		end
	end;
end

local function MakeInteractIconHandler(unit, name)
	return function()
		if UnitIsInInteractRange(unit) then
			return "Interface\\Cursor\\" .. name;
		else
			return "Interface\\Cursor\\Unable" .. name;
		end
	end;
end

local function IsAutoRangedCombatEnabled()
	return not GetBuildOption("CanChangeAutoRangedCombatSpell") or C_CVar.GetCVarBool("autoRangedCombat");
end

-- Only hunters swap between auto attack and auto shot.
local function IsAutoRangedCombatActive()
	return UnitClassBase("player") == "HUNTER" and
		IsAutoRangedCombatEnabled() and
		C_Spell.IsAutoRepeatSpell(AUTO_RANGED_ATTACK_SPELL_ID);
end

local function GetAttackIcon()
	local icon = AUTO_ATTACK_SPELL_ID;
	if IsAutoRangedCombatActive() then
		icon = AUTO_RANGED_ATTACK_SPELL_ID;
	end
	return C_Spell.GetSpellTexture(icon);
end

local function SimulateScreenClick()
	CameraOrSelectOrMoveStart();
	CameraOrSelectOrMoveStop(false);
end

local interactActions = {
	-- Pet move-to command (awaiting a confirmation press)
	-- These handled outside the spell / targeting system, but match the spellcast UX
	{
		condition = function(vars) return C_PetInfo.IsPetOrderMoveToPending(); end,
		action = SimulateScreenClick,
		icon = PET_MOVE_TO_TEXTURE, -- See: PetActionBar.lua
		overheadTarget = nil,
	},

	-- Lootable soft interact (in interact range)
	{
		condition = function(vars) return vars.softInteractExists and vars.softInteractIsInInteractRange and vars.softInteractHasLoot; end,
		action = MakeInteractAction("softinteract"),
		icon = MakeInteractIconHandler("softinteract", "LootAll"),
		overheadTarget = "softinteract",
	},

	-- Soft interact (in interact range)
	{
		condition = function(vars) return vars.softInteractExists and vars.softInteractIsInInteractRange; end,
		cursorUnit = "softinteract",
		action = MakeInteractAction("softinteract"),
		icon = MakeInteractIconHandler("softinteract", "Interact"),
		overheadTarget = "softinteract",
	},

	-- Loot target
	{
		condition = function(vars) return vars.targetExists and UnitHasLootInteraction("target"); end,
		action = MakeInteractAction("target"),
		icon = MakeInteractIconHandler("target", "LootAll"),
		overheadTarget = "target",
	},

	-- Interact with target
	{
		condition = function(vars) return vars.targetExists and UnitIsInteractable("target"); end,
		cursorUnit = "target",
		action = MakeInteractAction("target"),
		icon = MakeInteractIconHandler("target", "Interact"),
		overheadTarget = "target",
	},

	-- Attackable target
	{
		condition = function(vars) return vars.targetExists and UnitCanAttack("player", "target"); end,
		action = function() AttackTarget(); end,
		icon = GetAttackIcon,
	},

	-- Attackable mouseover (reticle) enemy
	{
		condition = function() return UnitExists("mouseover") and UnitCanAttack("player", "mouseover"); end,
		action = function() TargetUnit("mouseover"); AttackTarget(); end,
		icon = GetAttackIcon,
	},

	-- Attackable soft enemy
	{
		condition = function() return UnitExists("softenemy") and UnitCanAttack("player", "softenemy"); end,
		action = function() TargetUnit("softenemy"); AttackTarget(); end,
		icon = GetAttackIcon,
	},

	-- Unattackable target
	{
		condition = function(vars) return vars.targetExists; end,
		action = function() UIErrorsFrame:AddExternalErrorMessage(ERR_NO_ATTACK_TARGET); end,
		icon = GetAttackIcon,
	},

	-- No target
	{
		action = function() UIErrorsFrame:AddExternalErrorMessage(ERR_GENERIC_NO_TARGET); end,
		icon = GetAttackIcon,
	},
};

local function ResolveNonBindableInteract()
	-- Vars that are commonly used in conditions, so we don't need to re-evaluate them multiple times
	local vars = {
		softInteractExists = UnitExists("softinteract") or UnitIsGameObject("softinteract"),
		softInteractHasLoot = UnitHasLootInteraction("softinteract"),
		softInteractIsInInteractRange = UnitIsInInteractRange("softinteract"),
		targetExists = UnitExists("target"),
	};

	for _, action in ipairs(interactActions) do
		if not action.condition or action.condition(vars) then
			return action;
		end
	end

	error("At least one action should resolve");
end

local function RemoveLockedUnitOnLootClose()
	-- AoE looting may have mutlple loot owners and the user may have
	-- changed the loot owner while the loot window is open via mouse
	-- clicking another dead unit.
	-- So we may clear a dead target that is not the target we are looting
	-- in very rare circumstances but overall that is fine for our needs
	-- since soft, tab and analog enemy targeting cannot target dead units.
	-- Soft enemy will not be equal to the locked target if the target
	-- does not have the `TARGET_FLAG_ENEMY` flag set which is true for
	-- dead units so clearing dead units on loot close avoids confusion
	-- here with soft enemy targeting.
	if UnitExists("target") and UnitIsDead("target") then
		ClearTarget();
	end
end

function VUIGP_GamepadMainActionBarFrameMixin:UpdateInteractIcons()
	local actionBars = self:GetActionBars();
	local iconTexture = actionBars.topBar.Right.ActionButton1.SpecialActionIcon;
	local action = ResolveNonBindableInteract();

	if not action.cursorUnit or not SetUnitCursorTexture(iconTexture, action.cursorUnit, nil, nil, false) then
		local texture = action.icon;
		if type(texture) == "function" then
			texture = texture();
		end
		iconTexture:SetTexture(texture);
	end

	local overheadTarget = nil;
	if VUIGP_GamepadSharedUtility.InputBindingManager:IsOnlyCoreBindingSetActive() then
		overheadTarget = action.overheadTarget;
	end

	-- VeritasUI: SetPreferredGamepadInteractTarget is Blizzard-only (ADDON_ACTION_FORBIDDEN, measured 2026-12-15).
	EventRegistry:TriggerEvent("Gamepad.PreferredGamepadInteractTargetChanged");
end

function VUIGP_GamepadMainActionBarFrameMixin:OnEvent(event, ...)
	if (event == "PLAYER_ENTERING_WORLD") then
		self.PageUnit:RefreshActionBarVisibilities();
		self:UpdateInteractIcons();
	elseif (event == "PET_ORDER_MOVE_TO_PENDING_CHANGED") then
		self:UpdateInteractIcons();
	elseif (event == "PLAYER_TARGET_CHANGED") then
		self:UpdateBackIcons();
	elseif (event == "UPDATE_BONUS_ACTIONBAR") then
		if not UnitOnTaxi("player") then
			self.pendingTaxiCancel = false;
		end
		self:UpdateBackIcons();
	elseif (event == "LOOT_CLOSED") then
		RemoveLockedUnitOnLootClose();
	else
		if (event == "PLAYER_ENTER_COMBAT") then
			self.isMeleeAttacking = true;
		elseif (event == "PLAYER_LEAVE_COMBAT") then
			self.isMeleeAttacking = false;
		end
		self:RefreshAttackFlash();
		self:UpdateInteractIcons();
	end
end

-- Auto shot replaces the melee swing (leaving melee combat), so flash while either is active.
function VUIGP_GamepadMainActionBarFrameMixin:RefreshAttackFlash()
	local interactButton = self:GetActionBars().topBar.Right.ActionButton1;
	if self.isMeleeAttacking or IsAutoRangedCombatActive() then
		interactButton:StartFlash();
		interactButton.CheckedTexture:Show();
	else
		interactButton:StopFlash();
		interactButton.CheckedTexture:Hide();
	end
end

local function SetupNonBindableSlotBackdrop(actionButton)
	local backdrop = actionButton:CreateTexture();
	backdrop:AddMaskTexture(actionButton.CircleMask);
	backdrop:SetAllPoints(actionButton.SlotArt);
	backdrop:SetColorTexture(0, 0, 0, 1);
	backdrop:SetDrawLayer("BACKGROUND", 0);
	backdrop:Show();

	actionButton.SpecialActionIcon:SetDrawLayer("BACKGROUND", 1);
end

local function SetupNonBindableJump(gamepadActionBarFrame)
	local function JumpFunction(self, mouseButton, down)
		self:ApplyPressedStyle(down);
		if (down) then
			if (VUIGP_GamepadMode.IsHUDBindingModifierDown()) then
				SitStandOrDescendStart();
			else
				RunBinding("JUMP", "down");
			end
		else
			DescendStop();
			RunBinding("JUMP", "up");
		end
	end

	local topBarJumpButton = gamepadActionBarFrame.PageUnit.actionBars.topBar.Right.ActionButton4;
	topBarJumpButton:RegisterForClicks("AnyUp", "AnyDown");
	topBarJumpButton:SetScript("OnClick", JumpFunction);
	VUIGP_SetAtlas(topBarJumpButton.SpecialActionIcon, "gamepad-ability-icon-jump");
	topBarJumpButton.SpecialActionIcon:Show();
end

function VUIGP_GamepadMainActionBarFrameMixin:UpdateBackIcons()
	local topBarBackButton = self.PageUnit.actionBars.topBar.Right.ActionButton3;
	if UnitExists("target") then
		VUIGP_SetAtlas(topBarBackButton.SpecialActionIcon, "128-redbutton-exit");
	elseif UnitOnTaxi("player") then
		topBarBackButton.SpecialActionIcon:SetTexture("Interface\\VEHICLES\\UI-Vehicles-Button-Exit-Down");
	else
		VUIGP_SetAtlas(topBarBackButton.SpecialActionIcon, "128-redbutton-exit");
	end
	topBarBackButton:SetChecked();
end

local function SetupNonBindableBack(gamepadActionBarFrame)
	local function BackFunction()
		if ( SpellStopCasting() ) then
		elseif ( SpellStopTargeting() ) then
		elseif ( ClearTarget() ) then
		elseif ( UnitOnTaxi("player") ) then
			TaxiRequestEarlyLanding();
			gamepadActionBarFrame.pendingTaxiCancel = true;
		end
	end

	local topBarBackButton = gamepadActionBarFrame.PageUnit.actionBars.topBar.Right.ActionButton3;
	-- The update state function on action buttons is written to establish checked state based
	-- on spellcast state, and has click handling that forces checked state outside of this control
	-- path. This button needs to set checked state in response to elements that are netiher spells
	-- nor actions. Since not all callsites of UpdateState() can be caught, this button will instead
	-- override SetChecked and caclulate the desired checked state anew with each call.
	-- Since this is not an action button to begin with, it's safe to override these behaviors.
	local parentSetChecked = topBarBackButton.SetChecked;
	topBarBackButton.SetChecked = function(self)
		local hasNoTarget = not UnitExists("target");
		local hasCanceledTaxi = UnitOnTaxi("player") and gamepadActionBarFrame.pendingTaxiCancel;
		parentSetChecked(self, hasNoTarget and hasCanceledTaxi);
	end;
	topBarBackButton:RegisterForClicks("AnyDown", "AnyUp");
	topBarBackButton:SetScript("OnClick", function(self, mouseButton, down)
		self:ApplyPressedStyle(down);
		if down then
			BackFunction();
			gamepadActionBarFrame:UpdateBackIcons();
		end
	end);
	gamepadActionBarFrame:UpdateBackIcons();
	topBarBackButton.SpecialActionIcon:ClearAllPoints();
	topBarBackButton.SpecialActionIcon:SetPoint("TOPLEFT", topBarBackButton, "TOPLEFT", -6, 6);
	topBarBackButton.SpecialActionIcon:SetPoint("BOTTOMRIGHT", topBarBackButton, "BOTTOMRIGHT", 6, -6);
	topBarBackButton.SpecialActionIcon:Show();
end

local function SetupNonBindableInteractFunction(gamepadActionBarFrame, interactButton)
	local function OnDown()
		interactButton:ApplyPressedStyle(true);
	end

	local function OnHeld()
		local action = ResolveNonBindableInteract();
		action.action(true, gamepadActionBarFrame);
	end

	local function OnTap()
		local action = ResolveNonBindableInteract();
		action.action(false, gamepadActionBarFrame);
		interactButton:ApplyPressedStyle(false);
	end

	local function OnReleaseAfterHold()
		interactButton:ApplyPressedStyle(false);
	end

	local INTERACT_AUTO_LOOT_HOLD_TIME = 0.5;
	interactButton:SetScript(
		"OnClick",
		VUIGP_GamepadSharedUtility.CreateHoldClickHandler(INTERACT_AUTO_LOOT_HOLD_TIME, OnDown, OnHeld, OnTap, OnReleaseAfterHold));
end

local function SetupNonBindableInteract(gamepadActionBarFrame)
	local actionBars = gamepadActionBarFrame:GetActionBars();
	local interactButton = actionBars.topBar.Right.ActionButton1;
	local buttonIcon = interactButton.icon;
	local interactIcon = interactButton.SpecialActionIcon;

	--[[
		@TODO: This special use of the action button code for a non-ability can get the "mouse down" and "active" states reset undesirably,
		resulting in "mouse down" disappearing and "active" sticking. We should investigate if ControllerActionButton can be replaced or simplified,
		since it was largely a prototype copy-paste from ActionButton. As a workaround, always hide the "active" state for our dedicated Interact.
	]]
	interactButton:GetCheckedTexture():SetAlpha(0.0);

	-- Re-use the square auto-attack red flash by allowing it to over-scale and be masked, hiding the frame shape.
	interactButton.Flash:ClearAllPoints();
	interactButton.Flash:SetPoint("CENTER");
	interactButton.Flash:SetScale(1.5);

	interactButton:RegisterForClicks("AnyUp", "AnyDown");
	SetupNonBindableInteractFunction(gamepadActionBarFrame, interactButton);

	interactIcon:Show();
	buttonIcon:SetAlpha(0);

	-- Delay handling target change events for a frame to allow the target's nameplate to populate, which we need to pull an icon from.
	local function UpdateInteractIconsNextFrame()
		RunNextFrame(GenerateClosure(gamepadActionBarFrame.UpdateInteractIcons, gamepadActionBarFrame));
	end

	EventRegistry:RegisterFrameEventAndCallback("PLAYER_SOFT_INTERACT_CHANGED", UpdateInteractIconsNextFrame);
	EventRegistry:RegisterFrameEventAndCallback("PLAYER_SOFT_ENEMY_CHANGED", UpdateInteractIconsNextFrame);
	EventRegistry:RegisterFrameEventAndCallback("PLAYER_TARGET_CHANGED", UpdateInteractIconsNextFrame);
	EventRegistry:RegisterFrameEventAndCallback("PLAYER_EQUIPMENT_CHANGED", UpdateInteractIconsNextFrame);

	gamepadActionBarFrame:UpdateInteractIcons();
end

local function SetupNonBindableInspect(gamepadActionBarFrame)
	local function InspectFunction()
		local targetExists = UnitExists("target");
		if targetExists then
			TargetFrame_OpenMenu(TargetFrame);
		end
	end

	local inspectButton = gamepadActionBarFrame.PageUnit.actionBars.topBar.Right.ActionButton2;
	inspectButton:RegisterForClicks("AnyDown", "AnyUp");
	inspectButton:SetScript("OnClick", function(self, mouseButton, down)
		self:ApplyPressedStyle(down);
		if not down then
			InspectFunction();
		end
	end);

	local clearOverlay = inspectButton:CreateTexture();
	clearOverlay:SetAllPoints(inspectButton.SpecialActionIcon);
	VUIGP_SetAtlas(clearOverlay, "gamepad-actionbar-circleslot-permabound");

	local function UpdateInspectIcon()
		local offset = 3;

		clearOverlay:Hide();

		if VUIGP_GamepadMode.IsTargetingModifierDown() then
			local nextMarker, isSecret;

			if VUIGP_GamepadMode.IsTargetingModifierDown(VUIGP_GamepadTargetingState.FRIENDLY) then
				nextMarker, isSecret = VUIGP_GetNextFriendlyRaidTargetMarkerIndex();
			else
				nextMarker, isSecret = VUIGP_GetNextHostileRaidTargetMarkerIndex();
			end

			local marker = nextMarker or (not isSecret and GetRaidTargetIndex("target")) or nil; -- VeritasUI

			clearOverlay:SetShown(not nextMarker);

			if marker and marker > 0 then
				inspectButton.SpecialActionIcon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons");
				SetRaidTargetIconTexture(inspectButton.SpecialActionIcon, marker);
			else
				inspectButton.SpecialActionIcon:SetColorTexture(0, 0, 0, 0);
				inspectButton.SpecialActionIcon:SetSpriteSheetCell(1, 1, 1);
			end

			offset = -6;
		else
			local atlas = UnitExists("target") and "crosshair_inspect_32" or "crosshair_unableinspect_32";
			VUIGP_SetAtlas(inspectButton.SpecialActionIcon, atlas);
			inspectButton.SpecialActionIcon:SetSpriteSheetCell(1, 1, 1);
		end

		inspectButton.SpecialActionIcon:ClearAllPoints();
		inspectButton.SpecialActionIcon:SetPoint("TOPLEFT", -offset, offset);
		inspectButton.SpecialActionIcon:SetPoint("BOTTOMRIGHT", offset, -offset);
	end

	EventRegistry:RegisterFrameEventAndCallback("PLAYER_TARGET_CHANGED", UpdateInspectIcon);
	EventRegistry:RegisterFrameEventAndCallback("RAID_TARGET_UPDATE", UpdateInspectIcon);
	VUIGP_GamepadMode.RegisterTargetModifierStateChanged(UpdateInspectIcon);
	VUIGP_GamepadMode.RegisterTargetModifierStateCancelled(UpdateInspectIcon);

	UpdateInspectIcon();

	inspectButton.SpecialActionIcon:Show();
end

function VUIGP_GamepadMainActionBarFrameMixin:UpdateShoulderHighlight(flag, down)
	local highlight = (flag == VUIGP_GamepadMode.GetLeftTargetModifierFlag())
		and self.PageUnit.LeftShoulderHighlight
		or self.PageUnit.RightShoulderHighlight;
	highlight:SetShown(down);
end

function VUIGP_GamepadMainActionBarFrameMixin:ResetShoulderIcons()
	self:SetShoulderIcons("gamepad-targeting-friendly", "gamepad-targeting-hostile");
end

function VUIGP_GamepadMainActionBarFrameMixin:SetShoulderIcons(leftIcon, rightIcon)
	if CVarCallbackRegistry:GetCVarValueBool("GamepadSwapTargetModifiers") then
		leftIcon, rightIcon = rightIcon, leftIcon;
	end

	local useAtlasSize = true;
	VUIGP_SetAtlas(self.PageUnit.LeftShoulderIcon, leftIcon, useAtlasSize);
	VUIGP_SetAtlas(self.PageUnit.RightShoulderIcon, rightIcon, useAtlasSize);
end

function VUIGP_GamepadMainActionBarFrameMixin:SetupNonbindableActions()
	SetupNonBindableSlotBackdrop(self.PageUnit.actionBars.topBar.Right.ActionButton1);
	SetupNonBindableSlotBackdrop(self.PageUnit.actionBars.topBar.Right.ActionButton2);
	SetupNonBindableSlotBackdrop(self.PageUnit.actionBars.topBar.Right.ActionButton3);
	SetupNonBindableSlotBackdrop(self.PageUnit.actionBars.topBar.Right.ActionButton4);

	C_ActionBar.UnregisterActionUIButton(self.PageUnit.actionBars.topBar.Right.ActionButton1);
	C_ActionBar.UnregisterActionUIButton(self.PageUnit.actionBars.topBar.Right.ActionButton2);
	C_ActionBar.UnregisterActionUIButton(self.PageUnit.actionBars.topBar.Right.ActionButton3);
	C_ActionBar.UnregisterActionUIButton(self.PageUnit.actionBars.topBar.Right.ActionButton4);

	SetupNonBindableJump(self);
	SetupNonBindableInteract(self);
	SetupNonBindableInspect(self);
	SetupNonBindableBack(self);
end

function VUIGP_GamepadMainActionBarFrameMixin:PostVariableSetUp()
	self:SetupNonbindableActions();

	local abilityBindsActive = GenerateClosure(self.UpdateActionBarFocusedState, self);
	VUIGP_GamepadSharedUtility.InputBindingManager:BindToCoreBindingActive(abilityBindsActive);
	VUIGP_GamepadMode.RegisterInputModifierStateChangeCallback(self.OnInputModifierStateChange, self);
	VUIGP_GamepadMode.RegisterTargetModifierVisualStateChanged(self.OnInputModifierStateChange, self);
end

function VUIGP_GamepadMainActionBarFrameMixin:RefreshActionBars()
	self.PageUnit:ActionBarModKeyDownStateCheck();
end

function VUIGP_GamepadMainActionBarFrameMixin:OnInputModifierStateChange(modifierDown)
	self:UpdateActionBarFocusedState();

	if modifierDown then
		self:RefreshActionBars();
	end
end

function VUIGP_GamepadMainActionBarFrameMixin:PressActionButton(inIndex, button, down)
	if button == nil then
		button = "LeftButton";
	end

	-- On a down we record the owner button of that index so we can ensure the release is sent to
	-- the same button, even if another action bar becomes active between the down and up.
	local ownersPerButton = self.buttonOwners[inIndex];
	if not ownersPerButton then
		ownersPerButton = {};
		self.buttonOwners[inIndex] = ownersPerButton;
	end

	local currOwner = ownersPerButton[button];

	if down then
		local actionBar = self.PageUnit:GetActiveBar();
		local actionButton = actionBar:GetActionButtonByIndex(inIndex);

		if actionButton:IsEnabled() then
			-- Force-release the previous owner
			if currOwner then
				self:PressActionButton(inIndex, button, false);
			end


			ownersPerButton[button] = actionButton;
			actionButton:SetButtonState("PUSHED");
			actionButton:Click(button, down);
		end
	elseif currOwner then
		-- Always release the owner rather than the button on the currently active bar. This is
		-- allowed even if the button is disabled (but it should remain disabled)
		ownersPerButton[button] = nil;
		if currOwner:IsEnabled() then
			currOwner:SetButtonState("NORMAL");
		end
		currOwner:Click(button, down);
	end
end
