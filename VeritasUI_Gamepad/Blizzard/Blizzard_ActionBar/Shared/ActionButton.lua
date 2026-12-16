-- PORTED from WoW Forever (Gethe wow-ui-source forever) by port_forever.py; see VeritasUI_Gamepad/PORT.md.
local _, NS = ...
local VUIGP_SetAtlas = NS.SetAtlas
local VUIGP_SetButtonAtlas = NS.SetButtonAtlas
VUIGP_ATTACK_BUTTON_FLASH_TIME = 0.4;
VUIGP_RANGE_INDICATOR = "●";

VUIGP_COOLDOWN_TYPE_LOSS_OF_CONTROL = 1;
VUIGP_COOLDOWN_TYPE_NORMAL = 2;

local countdownForCooldownsCVarName = "countdownForCooldowns";

VUIGP_ACTION_HIGHLIGHT_MARKS = { };
VUIGP_ON_BAR_HIGHLIGHT_MARKS = { };

VUIGP_ACTION_BUTTON_SHOW_GRID_REASON_CVAR = 1;
VUIGP_ACTION_BUTTON_SHOW_GRID_REASON_EVENT = 2;
VUIGP_ACTION_BUTTON_SHOW_GRID_REASON_SPELLCOLLECTION = 4;

VUIGP_ActionButtonBindingHighlightCallbackRegistry = CreateFromMixins(CallbackRegistryMixin);
VUIGP_ActionButtonBindingHighlightCallbackRegistry:SetUndefinedEventsAllowed(true);
VUIGP_ActionButtonBindingHighlightCallbackRegistry:OnLoad();

local ActionButtonCastType =
{
	Cast = 1,
	Channel = 2,
	Empowered = 3,
}

function VUIGP_MarkNewActionHighlight(action)
	VUIGP_ACTION_HIGHLIGHT_MARKS[action] = true;
end

function VUIGP_ClearNewActionHighlight(action, preventIdenticalActionsFromClearing)
	VUIGP_ACTION_HIGHLIGHT_MARKS[action] = nil;

	if preventIdenticalActionsFromClearing then
		return;
	end

	-- If we're unhighlighting this one because it was used/moused over/etc...
	-- then go find all other current actions that match this one that are also
	-- marked for highlight and unmark them.  The next time they update the highlight
	-- will update; may need to actually force update the action button in some cases
	-- and that means that VUIGP_ACTION_HIGHLIGHT_MARKS needs to store more information
	local unmarkedType, unmarkedID = GetActionInfo(action);

	for actionKey, markValue in pairs(VUIGP_ACTION_HIGHLIGHT_MARKS) do
		if markValue then
			local actionType, actionID = GetActionInfo(actionKey);
			if actionType == unmarkedType and actionID == unmarkedID then
				VUIGP_ACTION_HIGHLIGHT_MARKS[actionKey] = nil;
			end
		end
	end
end

-- Keys within VUIGP_ON_BAR_HIGHLIGHT_MARKS and VUIGP_ACTION_HIGHLIGHT_MARKS are vulnerable to taint from
-- talent and spellbook code. Will require some investigation.
local function SecureGetNewActionHighlightMark(action)
	return VUIGP_ACTION_HIGHLIGHT_MARKS[action];
end

function VUIGP_GetNewActionHighlightMark(action)
	return securecallfunction(SecureGetNewActionHighlightMark, action);
end

function VUIGP_ClearOnBarHighlightMarks()
	VUIGP_ON_BAR_HIGHLIGHT_MARKS = {};
end

local function SecureGetOnBarHighlightMark(action)
	return VUIGP_ON_BAR_HIGHLIGHT_MARKS[action];
end

function VUIGP_GetOnBarHighlightMark(action)
	return securecallfunction(SecureGetOnBarHighlightMark, action);
end

local function UpdateOnBarHighlightMarks(actionButtonSlots)
	if actionButtonSlots then
		VUIGP_ON_BAR_HIGHLIGHT_MARKS = tInvert(actionButtonSlots);
	else
		VUIGP_ClearOnBarHighlightMarks();
	end
end

function VUIGP_UpdateOnBarHighlightMarksBySpell(spellID)
	UpdateOnBarHighlightMarks(C_ActionBar.FindSpellActionButtons(spellID));
end

function VUIGP_UpdateOnBarHighlightMarksByFlyout(flyoutID)
	UpdateOnBarHighlightMarks(C_ActionBar.FindFlyoutActionButtons(flyoutID));
end

function VUIGP_UpdateOnBarHighlightMarksByPetAction(petAction)
	UpdateOnBarHighlightMarks(C_ActionBar.FindPetActionButtons(petAction));
end

function VUIGP_GetActionButtonForID(id)
	if OverrideActionBar and OverrideActionBar:IsShown() then
		if id > VUIGP_NUM_OVERRIDE_BUTTONS then
			return;
		end

		return _G["OverrideActionBarButton"..id];
	end

	return _G["ActionButton"..id];
end

function VUIGP_TryUseActionButton(self, checkingFromDown)
	local isKeyPress = true;
	local isSecureAction = true;
	local usedActionButton = SecureActionButton_OnClick(self, "LeftButton", checkingFromDown, isKeyPress, isSecureAction);
	if usedActionButton then
		local actionType = GetActionInfo(self.action);
		if actionType == "item" then
			if C_Spell.TargetSpellIsEnchanting() then
				ItemButtonUtil.MarkItemSelectionFromActionBarItem();
			else
				ItemButtonUtil.ClearPendingItemSelectionSource();
			end
		end
	end
	if usedActionButton then
		if VUIGP_GetNewActionHighlightMark(self.action) then
			VUIGP_ClearNewActionHighlight(self.action);
			self:UpdateHighlightMark();
		end
	end
	self:HandleInsufficientResourceFlash(checkingFromDown);
	self:UpdateState();
end

local isInPetBattle = C_PetBattles.IsInBattle;
local function CheckPetActionButtonEvent(id, isDown)
	if isInPetBattle() and PetBattleFrame then
		if isDown then
			PetBattleFrame_ButtonDown(id);
		else
			PetBattleFrame_ButtonUp(id);
		end
		return true;
	end

	return false;
end

function VUIGP_ActionButtonDown(id)
	if CheckPetActionButtonEvent(id, true) then
		return;
	end

	local button = VUIGP_GetActionButtonForID(id);
	if button then
		if button:GetButtonState() == "NORMAL" then
			button:SetButtonState("PUSHED");
		end

		VUIGP_TryUseActionButton(button, true);
	end
end

function VUIGP_ActionButtonUp(id)
	if CheckPetActionButtonEvent(id, false) then
		return;
	end

	local button = VUIGP_GetActionButtonForID(id);
	if button then
		if ( button:GetButtonState() == "PUSHED" ) then
			button:SetButtonState("NORMAL");
		end

		VUIGP_TryUseActionButton(button, false);
	end
end

function VUIGP_ActionBar_PageUp()
	local nextPage;
	for i=C_ActionBar.GetActionBarPage() + 1, VUIGP_NUM_ACTIONBAR_PAGES do
		if ( VUIGP_VIEWABLE_ACTION_BAR_PAGES[i] ) then
			nextPage = i;
			break;
		end
	end

	if ( not nextPage ) then
		nextPage = 1;
	end
	C_ActionBar.SetActionBarPage(nextPage);
end

function VUIGP_ActionBar_PageDown()
	local prevPage;
	for i=C_ActionBar.GetActionBarPage() - 1, 1, -1 do
		if ( VUIGP_VIEWABLE_ACTION_BAR_PAGES[i] ) then
			prevPage = i;
			break;
		end
	end

	if ( not prevPage ) then
		for i=VUIGP_NUM_ACTIONBAR_PAGES, 1, -1 do
			if ( VUIGP_VIEWABLE_ACTION_BAR_PAGES[i] ) then
				prevPage = i;
				break;
			end
		end
	end
	C_ActionBar.SetActionBarPage(prevPage);
end

VUIGP_ActionBarButtonEventsFrameMixin = {};

function VUIGP_ActionBarButtonEventsFrameMixin:OnLoad()
	self.frames = {};
	self:RegisterEvent("PLAYER_ENTERING_WORLD");
	self:RegisterEvent("ACTIONBAR_SLOT_CHANGED");
	self:RegisterEvent("UPDATE_BINDINGS");
	self:RegisterEvent("GAME_PAD_ACTIVE_CHANGED");
	self:RegisterEvent("UPDATE_SHAPESHIFT_FORM");
	self:RegisterEvent("ACTIONBAR_UPDATE_COOLDOWN");
	self:RegisterEvent("PET_BAR_UPDATE");
	self:RegisterUnitEvent("UNIT_FLAGS", "pet");
	self:RegisterUnitEvent("UNIT_AURA", "pet");
	self:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED");

	CVarCallbackRegistry:SetCVarCachable(countdownForCooldownsCVarName);
	CVarCallbackRegistry:RegisterCallback(countdownForCooldownsCVarName, self.OnCountdownForCooldownsChanged, self);
end

function VUIGP_ActionBarButtonEventsFrameMixin:OnEvent(event, ...)
	-- pass event down to the buttons
	for k, frame in pairs(self.frames) do
		frame:OnEvent(event, ...);
	end
end

function VUIGP_ActionBarButtonEventsFrameMixin:OnCountdownForCooldownsChanged()
	for k, frame in pairs(self.frames) do
		VUIGP_ActionButton_UpdateCooldownNumberHidden(frame);
	end
end

function VUIGP_ActionBarButtonEventsFrameMixin:RegisterFrame(frame)
	tinsert(self.frames, frame);
end

function VUIGP_ActionBarButtonEventsFrameMixin:ForEachFrame(func)
	for k, frame in pairs(self.frames) do
		func(frame);
	end
end

VUIGP_ActionBarActionEventsFrameMixin = {};

function VUIGP_ActionBarActionEventsFrameMixin:OnLoad()
	self.frames = {};
	--self:RegisterEvent("ACTIONBAR_UPDATE_USABLE");		replaced with ACTION_USABLE_CHANGED
	self:RegisterEvent("SPELL_UPDATE_CHARGES");
	self:RegisterEvent("UPDATE_INVENTORY_ALERTS");
	self:RegisterEvent("TRADE_SKILL_SHOW");
	self:RegisterEvent("TRADE_SKILL_CLOSE");
	self:RegisterEvent("ARCHAEOLOGY_CLOSED");
	self:RegisterEvent("PLAYER_ENTER_COMBAT");
	self:RegisterEvent("PLAYER_LEAVE_COMBAT");
	self:RegisterEvent("START_AUTOREPEAT_SPELL");
	self:RegisterEvent("STOP_AUTOREPEAT_SPELL");
	self:RegisterEvent("UNIT_ENTERED_VEHICLE");
	self:RegisterEvent("UNIT_EXITED_VEHICLE");
	self:RegisterEvent("COMPANION_UPDATE");
	self:RegisterEvent("UNIT_INVENTORY_CHANGED");
	self:RegisterEvent("UNIT_SPELLCAST_SENT");
	self:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_START", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_RETICLE_TARGET", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_RETICLE_CLEAR", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_EMPOWER_START", "player");
	self:RegisterUnitEvent("UNIT_SPELLCAST_EMPOWER_STOP", "player");

	self:RegisterEvent("LEARNED_SPELL_IN_SKILL_LINE");
	self:RegisterEvent("PET_STABLE_UPDATE");
	self:RegisterEvent("PET_STABLE_SHOW");
	self:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW");
	self:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE");
	self:RegisterEvent("UPDATE_SUMMONPETS_ACTION");
	self:RegisterUnitEvent("LOSS_OF_CONTROL_ADDED", "player");
	self:RegisterUnitEvent("LOSS_OF_CONTROL_UPDATE", "player");
	self:RegisterEvent("SPELL_UPDATE_ICON");

	EventRegistry:RegisterCallback("AssistedCombatManager.OnSetActionSpell", function(o)
		-- May not be the best way, but it is a unique string which is what the event system cares about
		self:OnEvent("AssistedCombatManager.OnSetActionSpell");
	end);
end


function VUIGP_ActionBarActionEventsFrameMixin:IsSpellcastEvent(event)
	if ( event == "UNIT_SPELLCAST_INTERRUPTED" or
	event == "UNIT_SPELLCAST_SUCCEEDED" or
	event == "UNIT_SPELLCAST_START" or
	event == "UNIT_SPELLCAST_STOP" or
	event == "UNIT_SPELLCAST_CHANNEL_START" or
	event == "UNIT_SPELLCAST_CHANNEL_STOP" or
	event == "UNIT_SPELLCAST_RETICLE_TARGET" or
	event == "UNIT_SPELLCAST_RETICLE_CLEAR" or
	event == "UNIT_SPELLCAST_EMPOWER_START" or
	event == "UNIT_SPELLCAST_EMPOWER_STOP" or
	event == "UNIT_SPELLCAST_SENT" or
	event == "UNIT_SPELLCAST_FAILED") then
		return true;
	else
		return false;
	end
end

function VUIGP_ActionBarActionEventsFrameMixin:OnEvent(event, ...)
	if ( event == "UNIT_INVENTORY_CHANGED" ) then
		local unit = ...;
		if ( unit == "player" and self.tooltipOwner and GameTooltip:GetOwner() == self.tooltipOwner ) then
			self.tooltipOwner:SetTooltip();
		end
	elseif ( self:IsSpellcastEvent(event) ) then
		for k, frame in pairs(self.frames) do
			local spellID;
			local unit = ...;

			if(event == "UNIT_SPELLCAST_SENT") then
				spellID = select(4, ...);
			else
				spellID = select(3, ...);
			end

			if (unit == "player" and frame:MatchesActiveButtonSpellID(spellID)) then
				frame:OnEvent(event, ...);
			end
		end
	else
		for k, frame in pairs(self.frames) do
			frame:OnEvent(event, ...);
		end
	end
end

function VUIGP_ActionBarActionEventsFrameMixin:RegisterFrame(frame)
	self.frames[frame] = frame;
end

function VUIGP_ActionBarActionEventsFrameMixin:UnregisterFrame(frame)
	self.frames[frame] = nil;
end

VUIGP_ActionBarButtonUpdateFrameMixin = {};

function VUIGP_ActionBarButtonUpdateFrameMixin:OnLoad()
	self.frames = {};
end

function VUIGP_ActionBarButtonUpdateFrameMixin:OnUpdate(elapsed)
	for k, frame in pairs(self.frames) do
		frame:OnUpdate(elapsed);
	end
end

function VUIGP_ActionBarButtonUpdateFrameMixin:RegisterFrame(frame)
	self.frames[frame] = frame;
end

function VUIGP_ActionBarButtonUpdateFrameMixin:UnregisterFrame(frame)
	self.frames[frame] = nil;
end

VUIGP_ActionBarButtonRangeCheckBaseMixin = {};

function VUIGP_ActionBarButtonRangeCheckBaseMixin:OnLoad()
	self.actions = {};
end

function VUIGP_ActionBarButtonRangeCheckBaseMixin:OnEvent(event, ...)
	local action, inRange, checksRange = ...;

	-- pass event down to the buttons
	local frames = self.actions[action];
	if frames then
		for k, frame in pairs(frames) do
			frame:OnEvent(event, ...);
		end
	end
end

function VUIGP_ActionBarButtonRangeCheckBaseMixin:RegisterFrame(action, frame)
	if not self.actions[action] then
		self.actions[action] = {};
	end
	if self.actions[action][frame] then
		return;
	end
	self.actions[action][frame] = frame;
	self.enableActionRangeCheckCB(action, true);
end

function VUIGP_ActionBarButtonRangeCheckBaseMixin:UnregisterFrame(action, frame)
	if not self.actions[action] or not self.actions[action][frame] then
		return;
	end
	self.actions[action][frame] = nil;
	self.enableActionRangeCheckCB(action, false);
end

-- These check are the regular spell range checks that occur for action bars based on spell data
-- based on a specific target
VUIGP_ActionBarButtonRangeCheckFrameMixin = CreateFromMixins(VUIGP_ActionBarButtonRangeCheckBaseMixin);

function VUIGP_ActionBarButtonRangeCheckFrameMixin:OnLoad()
	self:RegisterEvent("ACTION_RANGE_CHECK_UPDATE");
	self.enableActionRangeCheckCB = C_ActionBar.EnableActionRangeCheck;

	VUIGP_ActionBarButtonRangeCheckBaseMixin.OnLoad(self);
end

-- These checks do an iteration of entities in the area of the player if the required gamerule is
-- on. This is based on range visualization data setup by design to determine the area to check
-- around the player for valid targets that could potentially be hit
VUIGP_ActionBarButtonActionCombatRangeCheckFrameMixin = CreateFromMixins(VUIGP_ActionBarButtonRangeCheckBaseMixin);

function VUIGP_ActionBarButtonActionCombatRangeCheckFrameMixin:OnLoad()
	self:RegisterEvent("ACTION_COMBAT_ACTION_RANGE_CHECK_UPDATE");
	self.enableActionRangeCheckCB = C_ActionBar.EnableActionCombatActionRangeCheck;

	VUIGP_ActionBarButtonRangeCheckBaseMixin.OnLoad(self);
end

VUIGP_ActionBarButtonUsableWatcherFrameMixin = {};

function VUIGP_ActionBarButtonUsableWatcherFrameMixin:OnLoad()
	self.actions = {};
	self:RegisterEvent("ACTION_USABLE_CHANGED");
end

function VUIGP_ActionBarButtonUsableWatcherFrameMixin:OnEvent(event, ...)
	local changes = ...;

	-- pass event down to the buttons
	for _, change in ipairs(changes) do
		local frames = self.actions[change.slot];
		if frames then
			for k, frame in pairs(frames) do
				frame:UpdateUsable(change.slot, change.usable, change.noMana);
			end
		end
	end
end

function VUIGP_ActionBarButtonUsableWatcherFrameMixin:RegisterFrame(action, frame)
	if not self.actions[action] then
		self.actions[action] = {};
	end
	if self.actions[action][frame] then
		return;
	end
	self.actions[action][frame] = frame;
end

function VUIGP_ActionBarButtonUsableWatcherFrameMixin:UnregisterFrame(action, frame)
	if not self.actions[action] or not self.actions[action][frame] then
		return;
	end
	self.actions[action][frame] = nil;
end

VUIGP_ActionBarActionButtonMixin = {};

function VUIGP_ActionBarActionButtonMixin:OnLoad()
	self.SetButtonStateBase = self.SetButtonState;
	self.SetButtonState = self.SetButtonStateOverride;

	self.flashing = 0;
	self.flashtime = 0;
	self:SetAttribute("type", "action");
	self:SetAttribute("typerelease", "actionrelease");
	self:SetAttribute("checkselfcast", true);
	self:SetAttribute("checkfocuscast", true);
	self:SetAttribute("checkmouseovercast", true);
	self:SetAttribute("useparent-unit", true);
	self:SetAttribute("useparent-actionpage", true);
	self:RegisterForDrag("LeftButton", "RightButton");
	self:RegisterForClicks("AnyUp", "LeftButtonDown", "RightButtonDown");
	VUIGP_ActionBarButtonEventsFrame:RegisterFrame(self);
	self:UpdateAction();
	self:UpdateHotkeys(self.buttonType);

	self.QuickKeybindHighlightTexture:ClearAllPoints();
	self.QuickKeybindHighlightTexture:SetPoint("CENTER");
	self.QuickKeybindHighlightTexture:SetSize(46, 45);

	VUIGP_ActionButton_UpdateCooldownNumberHidden(self);
end

function VUIGP_ActionBarActionButtonMixin:UpdateHotkeys(actionButtonType)
	local id;
    if ( not actionButtonType ) then
        actionButtonType = "ACTIONBUTTON";
		id = self:GetID();
	else
		if ( actionButtonType == "MULTICASTACTIONBUTTON" ) then
			id = self.buttonIndex;
		else
			id = self:GetID();
		end
    end

	self.bindingAction = actionButtonType..id;
	if C_GameRules.GetActiveGameMode() == Enum.GameMode.Plunderstorm then
		self.bindingAction = "WOWLABS_"..self.bindingAction;
	end
    local hotkey = self.HotKey;
    local key = GetBindingKey(self.bindingAction) or
                GetBindingKey("CLICK "..self:GetName()..":LeftButton");

	local text = GetBindingText(key, 1);
    if ( text == "" ) then
        hotkey:SetText(VUIGP_RANGE_INDICATOR);
        hotkey:Hide();
    else
		local frameWidth, frameHeight = self:GetSize();
		if ( IsBindingForGamePad(key) ) then
			-- Allow gamepad binding to go all the way across and overlap the border for more space
			hotkey:SetSize(frameWidth, 16);
			hotkey:SetPoint("TOPRIGHT", self, "TOPRIGHT", self.hotkeyTextGamepadX or 0, self.hotkeyTextGamepadY or 0);
		else
			-- Tuck in KBM binding a bit to be inside the border
			hotkey:SetSize(frameWidth-8, 10);
			hotkey:SetPoint("TOPRIGHT", self, "TOPRIGHT", self.hotkeyTextKeyboardX or 0, self.hotkeyTextKeyboardY or 0);
		end
        hotkey:SetText(text);
        hotkey:Show();
    end
end

function VUIGP_ActionBarActionButtonMixin:UpdatePressAndHoldAction()
	local pressAndHoldAction = false;

	if self.action then
		local actionType, id = GetActionInfo(self.action);
		if actionType == "spell" then
			pressAndHoldAction = C_Spell.IsPressHoldReleaseSpell(id);
		end
	end

	-- VeritasUI: our buttons are AddOn frames; in combat the attribute waits (see PATCHES).
	if InCombatLockdown() then
		NS.AfterCombat(self, "pressAndHold", function() self:UpdatePressAndHoldAction(); end);
		return;
	end
	self:SetAttribute("pressAndHoldAction", pressAndHoldAction);
end

function VUIGP_ActionBarActionButtonMixin:OnAttributeChanged(name, value)
	VUIGP_BaseActionButtonMixin.BaseActionButtonMixin_OnAttributeChanged(self, name, value);
	self:UpdateAction();
end

function VUIGP_ActionBarActionButtonMixin:UpdateAction(force)
	local action = self:CalculateAction();
	if ( action ~= self.action or force ) then
		if self.action then
			self:UnregisterActionBarButtonCheckFrames(self.action);
		end
		self.action = action;
		if self.action and self:IsVisible() then
			self:RegisterActionBarButtonCheckFrames(self.action);
		end

		C_ActionBar.RegisterActionUIButton(self, action, self.cooldown);

		local isAssistedCombatRotation = self:UpdateAssistedCombatRotationFrame();
		self:UpdateCastingAnimation();
		self:ClearInterruptDisplay();

		self:Update();

		-- VeritasUI: ping attributes are SetAttribute on our AddOn frame; in combat they wait (see PATCHES).
		if InCombatLockdown() then
			NS.AfterCombat(self, "ping", function() self:UpdatePingAttributes(); end);
		else
			self:UpdatePingAttributes();
		end

		-- If on an action bar and layout fields are set, ask it to update visibility of its buttons
		if (self.index and self.bar) then
			self.bar:UpdateShownButtons();
		end

		if not isAssistedCombatRotation then
			EventRegistry:TriggerEvent("ActionButton.OnActionChanged", self);
		end
	end
end

function VUIGP_ActionBarActionButtonMixin:Update()
	local action = self.action;
	local icon = self.icon;
	local texture = C_ActionBar.GetActionTexture(action);

	icon:SetDesaturated(false);
	local type, id = GetActionInfo(action);
	if ( C_ActionBar.HasAction(action) ) then
		if ( not self.eventsRegistered ) then
			VUIGP_ActionBarActionEventsFrame:RegisterFrame(self);
			self.eventsRegistered = true;
		end
		self:UpdateState();
		self:UpdateUsable();
		self:UpdateProfessionQuality();
		self:UpdateTypeOverlay();
		VUIGP_ActionButton_UpdateCooldown(self);
		self:UpdateFlash();
		self:UpdateHighlightMark();
		self:UpdateSpellHighlightMark();
	else
		if ( self.eventsRegistered ) then
			VUIGP_ActionBarActionEventsFrame:UnregisterFrame(self);
			self.eventsRegistered = nil;
		end

		VUIGP_ClearActionButtonCooldowns(self.cooldown, self.chargeCooldown, self.lossOfControlCooldown);

		self:ClearFlash();
		self:SetChecked(false);
		self:ClearProfessionQuality();
		self:ClearTypeOverlay();

		if self.LevelLinkLockIcon then
			self.LevelLinkLockIcon:SetShown(false);
		end
	end

	self:UpdatePressAndHoldAction();

	-- Add a green border if button is an equipped item
	local border = self.Border;
	if border then
		if ( C_ActionBar.IsEquippedAction(action) ) then
			border:SetVertexColor(0, 1.0, 0, 0.5);
			border:Show();
		else
			border:Hide();
		end
	end

	-- Update Action Text
	local actionName = self.Name;
	if actionName then
		if C_ActionBar.UsesActionText(action) then
			actionName:SetText(C_ActionBar.GetActionText(action));
		else
			actionName:SetText("");
		end
	end

	-- Update icon and hotkey text
	if ( texture ) then
		icon:SetTexture(texture);
		icon:Show();
		self:UpdateCount();
	else
		self.Count:SetText("");
		icon:Hide();
		VUIGP_ClearActionButtonCooldowns(self.cooldown, self.chargeCooldown, self.lossOfControlCooldown);
		local hotkey = self.HotKey;
        if ( hotkey:GetText() == VUIGP_RANGE_INDICATOR ) then
			hotkey:Hide();
		else
			hotkey:SetVertexColor(ACTIONBAR_HOTKEY_FONT_COLOR:GetRGB());
		end
	end

	-- Update flyout appearance
	self:UpdateFlyout();

	self:UpdateSpellAlert();

	-- Update tooltip
	if ( GameTooltip:GetOwner() == self ) then
		self:SetTooltip();
	end

	self.feedback_action = action;
end

function VUIGP_ActionBarActionButtonMixin:UpdateHighlightMark()
	if ( self.NewActionTexture ) then
		self.NewActionTexture:SetShown(VUIGP_GetNewActionHighlightMark(self.action)); -- TODO: Should bindings support this, or should we force SetShown to take a bool?
	end
end

-- Shared between the action bar and the pet bar.
function VUIGP_SharedActionButton_RefreshSpellHighlight(button, shown)
	if ( shown ) then
		button.SpellHighlightTexture:Show();
		button.SpellHighlightAnim:Play();
	else
		button.SpellHighlightTexture:Hide();
		button.SpellHighlightAnim:Stop();
	end
end

function VUIGP_ActionBarActionButtonMixin:UpdateSpellHighlightMark()
	if ( self.SpellHighlightTexture and self.SpellHighlightAnim ) then
		VUIGP_SharedActionButton_RefreshSpellHighlight(self, VUIGP_GetOnBarHighlightMark(self.action));
	end
end

function VUIGP_ActionBarActionButtonMixin:UpdateCastingAnimation()
	local type, id = GetActionInfo(self.action);

	if (self:HasAction() and type == "spell" and id) then
		local channeledSpellID, isEmpowered = select(8, UnitChannelInfo("player"));
		local castingSpellID = select(9, UnitCastingInfo("player"));

		-- Depending on the casting animation type, display the animation at the current progress that has been casted/channeled.
		if (channeledSpellID == id) then
			if (isEmpowered) then
				self:PlaySpellCastAnim(ActionButtonCastType.Empowered, true);
			else
				self:PlaySpellCastAnim(ActionButtonCastType.Channel, true);
			end
			return;
		elseif (castingSpellID == id) then
			self:PlaySpellCastAnim(ActionButtonCastType.Cast, true);
			return;
		end
	end

	--[[
		The action in this slot doesn't have the action being casted/channeled, so
		stop the animation in case it was playing before the update occured.
	]]
	for _, castTypeVal in pairs(ActionButtonCastType) do
		self:StopSpellCastAnim(true, castTypeVal);
	end
end

function VUIGP_ActionBarActionButtonMixin:UpdateState()
	local action = self.action;
	local isChecked = (C_ActionBar.IsCurrentAction(action) or C_ActionBar.IsAutoRepeatAction(action)) and not C_ActionBar.IsAutoCastPetAction(action);
	self:SetChecked(isChecked);
end

function VUIGP_ActionBarActionButtonMixin:UpdateUsable(action, isUsable, notEnoughMana, isLevelLinkLocked)
	local icon = self.icon;

	assertsafe(action == nil or action == self.action);
	if isUsable == nil or notEnoughMana == nil then
		isUsable, notEnoughMana = C_ActionBar.IsUsableAction(self.action);
	end
	if ( not self.actionCombatIndicationEnabled ) then
		if ( isUsable ) then
			icon:SetVertexColor(1.0, 1.0, 1.0);
		elseif ( notEnoughMana ) then
			icon:SetVertexColor(0.5, 0.5, 1.0);
		else
			icon:SetVertexColor(0.4, 0.4, 0.4);
		end
	end

	if isLevelLinkLocked == nil then
		isLevelLinkLocked = C_LevelLink and C_LevelLink.IsActionLocked(self.action);
	end
	if isLevelLinkLocked then
		icon:SetDesaturated(true);
	end

	if self.LevelLinkLockIcon then
		self.LevelLinkLockIcon:SetShown(isLevelLinkLocked);
	end
	self:EvaluateState();
end

function VUIGP_ActionBarActionButtonMixin:EvaluateState()
return;
end

function VUIGP_ActionBarActionButtonMixin:CreateTextureOverlayFrame()
	return CreateFrame("Frame", nil, self, "VUIGP_ActionButtonTextureOverlayTemplate");
end

function VUIGP_ActionBarActionButtonMixin:UpdateProfessionQuality()
	if C_ActionBar.IsItemAction(self.action) then
		local qualityInfo = C_ActionBar.GetProfessionQualityInfo and C_ActionBar.GetProfessionQualityInfo(self.action);
		if qualityInfo then
			if not self.ProfessionQualityOverlayFrame then
				self.ProfessionQualityOverlayFrame = self:CreateTextureOverlayFrame();
				self.ProfessionQualityOverlayFrame:SetPoint("TOPLEFT", 14, -14);
			end

			self.ProfessionQualityOverlayFrame:Show();
			VUIGP_SetAtlas(self.ProfessionQualityOverlayFrame.Texture, qualityInfo.iconInventory, TextureKitConstants.UseAtlasSize);
			return;
		end
	end
	self:ClearProfessionQuality();
end

function VUIGP_ActionBarActionButtonMixin:ClearProfessionQuality()
	if self.ProfessionQualityOverlayFrame then
		self.ProfessionQualityOverlayFrame:Hide();
	end
end

function VUIGP_ActionBarActionButtonMixin:GetOrCreateTypeOverlay()
	if not self.TypeIconOverlayFrame then
		self.TypeIconOverlayFrame = CreateFrame("Frame", nil, self, "SpellTypeIconOverlayTemplate");
		self.TypeIconOverlayFrame:Attach(self);
	end

	return self.TypeIconOverlayFrame;
end

function VUIGP_ActionBarActionButtonMixin:UpdateTypeOverlay()
	local overlay = self:GetOrCreateTypeOverlay();
	overlay:Update(self);
end

function VUIGP_ActionBarActionButtonMixin:ClearTypeOverlay()
	if self.TypeIconOverlayFrame then
		self.TypeIconOverlayFrame:Hide();
	end
end

function VUIGP_ActionBarActionButtonMixin:UpdateCount()
	self.Count:SetText(C_ActionBar.GetActionDisplayCount(self.action, self.maxDisplayCount));
end

-- Determine whether cooldowns display countdown numbers for action bar buttons and spell flyout buttons.
function VUIGP_ActionButton_UpdateCooldownNumberHidden(actionButton)
	local shouldBeHidden = CVarCallbackRegistry:GetCVarValueBool(countdownForCooldownsCVarName) ~= true;
	actionButton.cooldown:SetHideCountdownNumbers(shouldBeHidden);
end

local defaultCooldownInfo = { startTime = 0; duration = 0; isEnabled = false; isActive = false; modRate = 0, };
local defaultChargeInfo = { currentCharges = 0; maxCharges = 0; cooldownStartTime = 0; cooldownDuration = 0; chargeModRate = 0; isActive = false; };
local defaultLossOfControlInfo = { startTime = 0; duration = 0; modRate = 0; isActive = false; shouldReplaceNormalCooldown = false; };

-- Shared between action bar buttons and spell flyout buttons.
function VUIGP_ActionButton_UpdateCooldown(self)
	local chargeInfo;
	local cooldownInfo;
	local lossOfControlInfo = {};

	if (self.spellID) then
		cooldownInfo = C_Spell.GetSpellCooldown(self.spellID) or defaultCooldownInfo;
		chargeInfo = C_Spell.GetSpellCharges(self.spellID) or defaultChargeInfo;
		lossOfControlInfo = C_Spell.GetSpellLossOfControlCooldownInfo(self.spellID) or defaultLossOfControlInfo;
	else
		cooldownInfo = C_ActionBar.GetActionCooldown(self.action);
		chargeInfo = C_ActionBar.GetActionCharges(self.action);
		lossOfControlInfo = C_ActionBar.GetActionLossOfControlCooldownInfo(self.action);
	end

	if not self.enableLOCCooldown then
		lossOfControlInfo = defaultLossOfControlInfo;
	end

	-- VeritasUI: duration objects, not the secret start/duration above (see PORT.md).
	local normal, charge, loc;
	if (self.spellID) then
		normal = C_Spell.GetSpellCooldownDuration(self.spellID);
		charge = C_Spell.GetSpellChargeDuration(self.spellID);
		loc = C_Spell.GetSpellLossOfControlCooldownDuration(self.spellID);
	elseif (self.action and C_ActionBar.HasAction(self.action)) then
		normal = C_ActionBar.GetActionCooldownDuration(self.action);
		charge = C_ActionBar.GetActionChargeDuration(self.action);
		loc = C_ActionBar.GetActionLossOfControlCooldownDuration(self.action);
	end
	local function Apply(cooldown, duration)
		if not cooldown then return; end
		if duration then cooldown:SetCooldownFromDurationObject(duration); else cooldown:Clear(); end
	end
	Apply(self.cooldown, normal);
	Apply(self.chargeCooldown, charge);
	Apply(self.lossOfControlCooldown, self.enableLOCCooldown and loc or nil);
end

local function ActionButton_SetOrClearCooldown(cooldown, start, duration, enable, modRate)
	if enable then
		cooldown:SetCooldown(start, duration, modRate);
	else
		cooldown:Clear();
	end
end

function VUIGP_ActionButton_ApplyCooldown(normalCooldown, cooldownInfo, chargeCooldown, chargeInfo, lossOfControlCooldown, lossOfControlInfo)
	cooldownInfo = cooldownInfo or defaultCooldownInfo;
	chargeInfo = chargeInfo or defaultChargeInfo;
	lossOfControlInfo = lossOfControlInfo or defaultLossOfControlInfo;

	local showLossOfControlCooldown = lossOfControlInfo.isActive;
	local showChargeCooldown = not lossOfControlInfo.shouldReplaceNormalCooldown and chargeInfo.isActive;
	local showNormalCooldown = not lossOfControlInfo.shouldReplaceNormalCooldown and cooldownInfo.isActive;

	if lossOfControlCooldown then
		ActionButton_SetOrClearCooldown(lossOfControlCooldown, lossOfControlInfo.startTime, lossOfControlInfo.duration, showLossOfControlCooldown, lossOfControlInfo.modRate);
	end
	ActionButton_SetOrClearCooldown(chargeCooldown, chargeInfo.cooldownStartTime, chargeInfo.cooldownDuration, showChargeCooldown, chargeInfo.chargeModRate);
	ActionButton_SetOrClearCooldown(normalCooldown, cooldownInfo.startTime, cooldownInfo.duration, showNormalCooldown, cooldownInfo.modRate);
end

function VUIGP_ClearActionButtonCooldowns(normalCooldown, chargeCooldown, lossOfControlCooldown)
	normalCooldown:Clear();
	chargeCooldown:Clear();
	if lossOfControlCooldown then
		lossOfControlCooldown:Clear();
	end
end

function VUIGP_ActionBarActionButtonMixin:UpdateSpellAlert()
	local spellType, id, subType  = GetActionInfo(self.action);

	local show = (spellType == "spell" or spellType == "macro") and C_SpellActivationOverlay.IsSpellOverlayed(id);
	if show then
		VUIGP_ActionButtonSpellAlertManager:ShowAlert(self);
	else
		VUIGP_ActionButtonSpellAlertManager:HideAlert(self);
	end

	self:EvaluateTutorials(spellType, id);
end

function VUIGP_ActionBarActionButtonMixin:UpdateAssistedCombatRotationFrame()
	local show = C_ActionBar.IsAssistedCombatAction(self.action);
	local assistedCombatRotationFrame = self.AssistedCombatRotationFrame;
	-- create frame if needed
	if show and not assistedCombatRotationFrame then
		assistedCombatRotationFrame = CreateFrame("Frame", nil, self, "VUIGP_ActionBarButtonAssistedCombatRotationTemplate");
		self.AssistedCombatRotationFrame = assistedCombatRotationFrame;
	end

	if assistedCombatRotationFrame then
		assistedCombatRotationFrame:UpdateState();
	end
	return show;
end

-- Override as needed
function VUIGP_ActionBarActionButtonMixin:EvaluateTutorials(spellType, id)
end

function VUIGP_ActionBarActionButtonMixin:MatchesActiveButtonSpellID(spellID)
	if(not spellID) then
		return false;
	end

	local actionType, id, subType = GetActionInfo(self.action);
	if actionType == "item" then
		id = C_ActionBar.GetSpell(self.action);
	end
	return id == spellID;
end

function VUIGP_ActionBarActionButtonMixin:RegisterActionBarButtonCheckFrames(action)
	VUIGP_ActionBarButtonRangeCheckFrame:RegisterFrame(action, self);

	if C_GameRules.IsGameRuleActive(Enum.GameRule.ActionCombatSpellHitIndicationEnabled) then
		VUIGP_ActionBarButtonActionCombatRangeCheckFrame:RegisterFrame(action, self);
	end

	VUIGP_ActionBarButtonUsableWatcherFrame:RegisterFrame(action, self);
end

function VUIGP_ActionBarActionButtonMixin:UnregisterActionBarButtonCheckFrames(action)
	VUIGP_ActionBarButtonRangeCheckFrame:UnregisterFrame(action, self);

	if C_GameRules.IsGameRuleActive(Enum.GameRule.ActionCombatSpellHitIndicationEnabled) then
		VUIGP_ActionBarButtonActionCombatRangeCheckFrame:UnregisterFrame(action, self);
	end

	VUIGP_ActionBarButtonUsableWatcherFrame:UnregisterFrame(action, self);
end

function VUIGP_ActionBarActionButtonMixin:OnEvent(event, ...)
	local arg1 = ...;
	if ((event == "UNIT_INVENTORY_CHANGED" and arg1 == "player") or event == "LEARNED_SPELL_IN_SKILL_LINE") then
		if ( GameTooltip:GetOwner() == self ) then
			self:SetTooltip();
		end
	elseif ( event == "ACTIONBAR_SLOT_CHANGED" ) then
		if ( arg1 == 0 or arg1 == tonumber(self.action) ) then
			self:OnActionBarSlotChanged();
		end
	elseif ( event == "PLAYER_ENTERING_WORLD" ) then
		self:Update();
	elseif ( event == "UPDATE_SHAPESHIFT_FORM" ) then
		-- need to listen for UPDATE_SHAPESHIFT_FORM because attack icons change when the shapeshift form changes
		-- This is NOT intended to update everything about shapeshifting; most stuff should be handled by ActionBar-specific events such as UPDATE_BONUS_ACTIONBAR, UPDATE_USABLE, etc.
		local texture = C_ActionBar.GetActionTexture(self.action);
		if (texture) then
			self.icon:SetTexture(texture);
		end
	elseif ( event == "UPDATE_BINDINGS" or event == "GAME_PAD_ACTIVE_CHANGED" ) then
		self:UpdateHotkeys(self.buttonType);
	-- All event handlers below this line are only set when the button has an action
	elseif ( event == "UNIT_FLAGS" or event == "UNIT_AURA" or event == "PET_BAR_UPDATE" ) then
		-- Pet actions can also change the state of action buttons.
		self.flashDirty = true;
		self.stateDirty = true;
		self:CheckNeedsUpdate();
	elseif ( (event == "ACTIONBAR_UPDATE_STATE") or
		((event == "UNIT_ENTERED_VEHICLE" or event == "UNIT_EXITED_VEHICLE") and (arg1 == "player")) or
		((event == "COMPANION_UPDATE") and (arg1 == "MOUNT")) ) then
		self:UpdateState();
	elseif ( event == "PLAYER_MOUNT_DISPLAY_CHANGED" ) then
		self:UpdateUsable();
	elseif ( event == "LOSS_OF_CONTROL_UPDATE" ) then
		VUIGP_ActionButton_UpdateCooldown(self);
	elseif ( event == "ACTIONBAR_UPDATE_COOLDOWN" or event == "LOSS_OF_CONTROL_ADDED" ) then
		VUIGP_ActionButton_UpdateCooldown(self);
		-- Update tooltip
		if ( GameTooltip:GetOwner() == self ) then
			self:SetTooltip();
		end
	elseif ( event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_CLOSE"  or event == "ARCHAEOLOGY_CLOSED" ) then
		self:UpdateState();
	elseif ( event == "PLAYER_ENTER_COMBAT" ) then
		if ( C_ActionBar.IsAttackAction(self.action) ) then
			self:StartFlash();
		end
	elseif ( event == "PLAYER_LEAVE_COMBAT" ) then
		if ( C_ActionBar.IsAttackAction(self.action) ) then
			self:StopFlash();
		end
	elseif ( event == "START_AUTOREPEAT_SPELL" ) then
		if ( C_ActionBar.IsAutoRepeatAction(self.action) ) then
			self:StartFlash();
		end
	elseif ( event == "STOP_AUTOREPEAT_SPELL" ) then
		if ( self:IsFlashing() and not C_ActionBar.IsAttackAction(self.action) ) then
			self:StopFlash();
		end
	elseif ( event == "PET_STABLE_UPDATE" or event == "PET_STABLE_SHOW") then
		-- Has to update everything for now, but this event should happen infrequently
		self:Update();
	elseif ( event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW" ) then
		local actionType, id, subType = GetActionInfo(self.action);
		if ( actionType == "spell" and id == arg1 ) then
			VUIGP_ActionButtonSpellAlertManager:ShowAlert(self);
		elseif ( actionType == "macro" and subType == "spell" ) then
			if ( id == arg1 ) then
				VUIGP_ActionButtonSpellAlertManager:ShowAlert(self);
			end
		elseif (actionType == "flyout" and FlyoutHasSpell(id, arg1)) then
			VUIGP_ActionButtonSpellAlertManager:ShowAlert(self);
		end
	elseif ( event == "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" ) then
		local actionType, id, subType = GetActionInfo(self.action);
		if ( actionType == "spell" and id == arg1 ) then
			VUIGP_ActionButtonSpellAlertManager:HideAlert(self);
		elseif ( actionType == "macro" and subType == "spell" ) then
			if (id == arg1 ) then
				VUIGP_ActionButtonSpellAlertManager:HideAlert(self);
			end
		elseif (actionType == "flyout" and FlyoutHasSpell(id, arg1)) then
			VUIGP_ActionButtonSpellAlertManager:HideAlert(self);
		end
	elseif ( event == "SPELL_UPDATE_CHARGES" ) then
		self:UpdateCount();
	elseif ( event == "UPDATE_SUMMONPETS_ACTION" ) then
		local actionType, id = GetActionInfo(self.action);
		if (actionType == "summonpet") then
			local texture = C_ActionBar.GetActionTexture(self.action);
			if (texture) then
				self.icon:SetTexture(texture);
			end
		end
	elseif ( event == "SPELL_UPDATE_ICON" ) then
		self:Update();
	elseif ( event == "ACTION_RANGE_CHECK_UPDATE" ) then
		local inRange, checksRange = select(2, ...);
		VUIGP_ActionButton_UpdateRangeIndicator(self, checksRange, inRange);
	elseif ( event == "ACTION_COMBAT_ACTION_RANGE_CHECK_UPDATE" ) then
		local inRange, checksRange = select(2, ...);
		self:UpdateActionCombatRangeIndication(checksRange, inRange);
	elseif (event == "UNIT_SPELLCAST_INTERRUPTED") then
		self:PlaySpellInterruptedAnim();
	elseif (event == "UNIT_SPELLCAST_START") then
		self:PlaySpellCastAnim(ActionButtonCastType.Cast);
	elseif (event == "UNIT_SPELLCAST_STOP") then
		self:StopSpellCastAnim(true, ActionButtonCastType.Cast);
		self:StopTargettingReticleAnim();
	elseif(event == "UNIT_SPELLCAST_SUCCEEDED") then
		self:StopSpellCastAnim(false, ActionButtonCastType.Cast);
		self:StopTargettingReticleAnim();
	elseif(event == "UNIT_SPELLCAST_SENT" or event == "UNIT_SPELLCAST_FAILED") then
		self:StopTargettingReticleAnim();
	elseif (event == "UNIT_SPELLCAST_EMPOWER_START") then
		self:PlaySpellCastAnim(ActionButtonCastType.Empowered);
	elseif(event == "UNIT_SPELLCAST_EMPOWER_STOP") then
		local _, _, _, castComplete = ...;
		local interrupted = not castComplete;
		if(interrupted) then
			self:PlaySpellInterruptedAnim();
		else
			self:StopSpellCastAnim(interrupted, ActionButtonCastType.Empowered);
		end
	elseif (event == "UNIT_SPELLCAST_CHANNEL_START") then
			self:PlaySpellCastAnim(ActionButtonCastType.Channel);
	elseif (event == "UNIT_SPELLCAST_CHANNEL_STOP") then
			self:StopSpellCastAnim(false, ActionButtonCastType.Channel);
	elseif (event == "UNIT_SPELLCAST_RETICLE_TARGET") then
			self:PlayTargettingReticleAnim();
	elseif (event == "UNIT_SPELLCAST_RETICLE_CLEAR") then
			self:StopTargettingReticleAnim();
	elseif event == "AssistedCombatManager.OnSetActionSpell" then
		self:UpdateAssistedCombatRotationFrame();
	end
end

function VUIGP_ActionBarActionButtonMixin:OnActionBarSlotChanged()
	VUIGP_ClearNewActionHighlight(self.action, true);
	self:UpdateAction(true);
end

function VUIGP_ActionBarActionButtonMixin:SetTooltip()
	local inQuickKeybind = KeybindFrames_InQuickKeybindMode();
	if ( GetCVar("UberTooltips") == "1" or inQuickKeybind ) then
		GameTooltip_SetDefaultAnchor(GameTooltip, self);
	else
		if ( self.bar and (self.bar == MultiBarBottomRight or self.bar == MultiBarRight or self.bar == MultiBarLeft) ) then
			GameTooltip:SetOwner(self, "ANCHOR_LEFT");
		else
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		end
	end
	if ( GameTooltip:SetAction(self.action) ) then
		self.UpdateTooltip = self.SetTooltip;
		if ( VUIGP_ActionBarActionButtonMixin.AddOverrideTooltipInfo(self) ) then
			GameTooltip:Show();
		end
	else
		self.UpdateTooltip = nil;
	end
end

-- Overridden for various game flavors. Return true if lines were added so the tooltip is re-shown to resize.
function VUIGP_ActionBarActionButtonMixin:AddOverrideTooltipInfo()
	return false;
end

function VUIGP_ActionBarActionButtonMixin:CheckNeedsUpdate()
	local needsUpdate = (self.stateDirty or self.flashDirty or self:IsFlashing()) and self:IsVisible();
	if (needsUpdate ~= self.needsUpdate) then
		if needsUpdate then
			VUIGP_ActionBarButtonUpdateFrame:RegisterFrame(self);
		else
			VUIGP_ActionBarButtonUpdateFrame:UnregisterFrame(self);
		end
		self.needsUpdate = needsUpdate;
	end
end

function VUIGP_ActionBarActionButtonMixin:OnUpdate(elapsed)
	if ( self.stateDirty ) then
		self:UpdateState();
		self.stateDirty = nil;
	end

	if ( self.flashDirty ) then
		self:UpdateFlash();
		self.flashDirty = nil;
	end

	if ( self:IsFlashing() ) then
		local flashtime = self.flashtime;
		flashtime = flashtime - elapsed;

		if ( flashtime <= 0 ) then
			local overtime = -flashtime;
			if ( overtime >= VUIGP_ATTACK_BUTTON_FLASH_TIME ) then
				overtime = 0;
			end
			flashtime = VUIGP_ATTACK_BUTTON_FLASH_TIME - overtime;

			local flashTexture = self.Flash;
			if ( flashTexture:IsShown() ) then
				flashTexture:Hide();
			else
				flashTexture:Show();
			end
		end

		self.flashtime = flashtime;
	end

	self:CheckNeedsUpdate();
end

function VUIGP_ActionBarActionButtonMixin:OnShow()
	self:CheckNeedsUpdate();
	if self.action then
		self:Update();
		self:RegisterActionBarButtonCheckFrames(self.action);
	end
	if self.InterruptDisplay then
		self.InterruptDisplay:Hide(); -- Cancel out any events that may trigger a delayed interrupt display show call when this button was hidden.
	end
end

function VUIGP_ActionBarActionButtonMixin:OnHide()
	self:CheckNeedsUpdate();
	if self.action then
		self:UnregisterActionBarButtonCheckFrames(self.action);
	end
end

function VUIGP_ActionBarActionButtonMixin:SpellFXEnabled()
	return self.enableSpellFX;
end

function VUIGP_ActionBarActionButtonMixin:ClearReticle()
	if (not self:SpellFXEnabled()) then
		return;
	end

	if(self.TargetReticleAnimFrame:IsShown()) then
		self.TargetReticleAnimFrame:Hide();
	end
end

function VUIGP_ActionBarActionButtonMixin:ClearInterruptDisplay()
	if (not self:SpellFXEnabled()) then
		return;
	end

	if(self.InterruptDisplay:IsShown()) then
		self.InterruptDisplay:Hide();
	end
end

function VUIGP_ActionBarActionButtonMixin:PlaySpellCastAnim(actionButtonCastType, progressToCurrentElapsed)
	if (not self:SpellFXEnabled()) then
		return;
	end

	-- Re-running Setup on a playing anim restarts it, which flickers on buttons that refresh often (Single-Button Assistant).
	if (progressToCurrentElapsed and self.actionButtonCastType == actionButtonCastType and self.SpellCastAnimFrame.Fill.CastingAnim:IsPlaying()) then
		return;
	end

	self.cooldown:SetSwipeColor(0, 0, 0, 0);
	self.hideCooldownFrame = true;
	self:ClearInterruptDisplay();
	self:ClearReticle();
	self.SpellCastAnimFrame:Setup(actionButtonCastType, progressToCurrentElapsed);
	self.actionButtonCastType = actionButtonCastType;
end

function VUIGP_ActionBarActionButtonMixin:PlayTargettingReticleAnim()
	if (not self:SpellFXEnabled()) then
		return;
	end

	if(self.InterruptDisplay:IsShown()) then
		self.InterruptDisplay:Hide();
	end
	if not C_ActionBar.IsAssistedCombatAction(self.action) then
		self.TargetReticleAnimFrame:Setup();
	end
end

function VUIGP_ActionBarActionButtonMixin:StopTargettingReticleAnim()
	if (not self:SpellFXEnabled()) then
		return;
	end

	if (self.TargetReticleAnimFrame:IsShown()) then
		self.TargetReticleAnimFrame:Hide();
	end
end

function VUIGP_ActionBarActionButtonMixin:StopSpellCastAnim(forceStop, actionButtonCastType)
	if (not self:SpellFXEnabled()) then
		return;
	end

	self:StopTargettingReticleAnim();

	if (self.actionButtonCastType == actionButtonCastType) then
		if(forceStop) then
			self.SpellCastAnimFrame:Hide();
		elseif(self.SpellCastAnimFrame.Fill.CastingAnim:IsPlaying()) then
			self.SpellCastAnimFrame:FinishAnimAndPlayBurst();
		end
		self.actionButtonCastType = nil;
	end
end

function VUIGP_ActionBarActionButtonMixin:PlaySpellInterruptedAnim()
	if (not self:SpellFXEnabled()) then
		return;
	end

	self:StopSpellCastAnim(true, self.actionButtonCastType);
	--Hide if it's already showing to clear the anim.
	if(self.InterruptDisplay:IsShown()) then
		self.InterruptDisplay:Hide();
	end
	self.InterruptDisplay:Show();
end

-- Shared between the action bar and the pet bar.
function VUIGP_ActionButton_UpdateRangeIndicator(self, checksRange, inRange)
	if ( self.HotKey:GetText() == VUIGP_RANGE_INDICATOR ) then
		if ( checksRange ) then
			self.HotKey:Show();
			if ( inRange ) then
				self.HotKey:SetVertexColor(ACTIONBAR_HOTKEY_FONT_COLOR:GetRGB());
			else
				self.HotKey:SetVertexColor(RED_FONT_COLOR:GetRGB());
			end
		else
			self.HotKey:Hide();
		end
	else
		if ( checksRange and not inRange ) then
			self.HotKey:SetVertexColor(RED_FONT_COLOR:GetRGB());
		else
			self.HotKey:SetVertexColor(ACTIONBAR_HOTKEY_FONT_COLOR:GetRGB());
		end
	end
end

function VUIGP_ActionBarActionButtonMixin:UpdateActionCombatRangeIndication(checksRange, inRange)
	if checksRange and not inRange then
		self.icon:SetVertexColor(0.4, 0.4, 0.4);
		self.actionCombatIndicationEnabled = true;
	elseif self.actionCombatIndicationEnabled then
		-- Only update if the indication was enabled
		self.actionCombatIndicationEnabled = false;
		self:UpdateUsable();
	end
end

function VUIGP_ActionBarActionButtonMixin:GetPagedID()
    return self.action;
end

-- Returns true if the action cannot be used due to insufficient resources (mana/energy)
-- or because all charges are depleted.
local function IsActionLackingRequirements(action)
	if not action then
		return false;
	end

	-- Check charges first.
	local chargeInfo = C_ActionBar.GetActionCharges(action);
	if chargeInfo and chargeInfo.maxCharges > 0 and chargeInfo.currentCharges == 0 then
		return true;
	end

	-- Check for insufficient power resources (mana/energy).
	local isUsable, notEnoughMana = C_ActionBar.IsUsableAction(action);
	if not isUsable and notEnoughMana then
		return true;
	end

	return false;
end

function VUIGP_ActionBarActionButtonMixin:UpdateFlash()
	local action = self.action;
	local actionType, actionID, actionSubtype = GetActionInfo(action);

	if ( (C_ActionBar.IsAttackAction(action) and C_ActionBar.IsCurrentAction(action)) or C_ActionBar.IsAutoRepeatAction(action) ) then
		self:StartFlash();

		if ( actionSubtype == "pet" ) then
			self:GetCheckedTexture():SetAlpha(0.5);
		else
			self:GetCheckedTexture():SetAlpha(1.0);
		end
	else
		self:StopFlash();
	end

	if ( self.AutoCastOverlay ) then
		-- Outfit actions.
		local isLockedOutfit = actionType == "outfit" and C_TransmogOutfitInfo.IsLockedOutfit(actionID);
		local isLockedEquippedGear = C_ActionBar.IsEquippedGearOutfitAction(action) and C_TransmogOutfitInfo.IsEquippedGearOutfitLocked();

		-- Pet actions.
		local isAutoCastPetAction = C_ActionBar.IsAutoCastPetAction(action);
		local isEnabledAutoCastPetAction = C_ActionBar.IsEnabledAutoCastPetAction(action);

		self.AutoCastOverlay:SetShown(isLockedOutfit or isLockedEquippedGear or isAutoCastPetAction);
		self.AutoCastOverlay:ShowAutoCastEnabled(isLockedOutfit or isLockedEquippedGear or isEnabledAutoCastPetAction);
	end
end

function VUIGP_ActionBarActionButtonMixin:ClearFlash()
	self:StopFlash();

	if ( self.AutoCastOverlay ) then
		self.AutoCastOverlay:ShowAutoCastEnabled(false);
		self.AutoCastOverlay:Hide();
	end
end

function VUIGP_ActionBarActionButtonMixin:StartFlash()
	self.flashing = 1;
	self.flashtime = 0;
	self:UpdateState();
	self:CheckNeedsUpdate();
end

function VUIGP_ActionBarActionButtonMixin:StopFlash()
	self.flashing = 0;
	self.Flash:Hide();
	self:UpdateState();
	self:CheckNeedsUpdate();
end

function VUIGP_ActionBarActionButtonMixin:IsFlashing()
	if ( self.flashing == 1 ) then
		return 1;
	end

	return nil;
end

-- Shared between action bar buttons and spell flyout buttons
function VUIGP_ActionBarActionButtonMixin:UpdateFlyout(isButtonDownOverride)
	VUIGP_BaseActionButtonMixin.UpdateFlyout(self, isButtonDownOverride);
end

function VUIGP_ActionBarActionButtonMixin:SetButtonStateOverride(state)
	self:SetButtonStateBase(state);
end

--[[
	Calls the SecureActionButton_OnClick function for the button. Pulled out of
	the VUIGP_ActionBarActionButtonMixin:OnClick function so that the gamepad action button
	can override it separately from the OnClick function which both the MKB and gamepad
	buttons use.
]]
function VUIGP_ActionBarActionButtonMixin:TriggerSecureClick(button, down)
	local isKeyPress = false;
	local isSecureAction = true;
	if self:IsProtected() then -- VeritasUI: our bar buttons are not secure (see PATCHES)
		SecureActionButton_OnClick(self, button, down, isKeyPress, isSecureAction);
	end
end

function VUIGP_ActionBarActionButtonMixin:HandleInsufficientResourceFlash(down)
	if down and C_GameRules.IsGameRuleActive(Enum.GameRule.FlashActionButtonOnInsufficientResource) and self.action then
		if IsActionLackingRequirements(self.action) then
			if not self.InsufficientResourceFlash:IsShown() then
				self.InsufficientResourceFlash:Show();
				C_Timer.After(0.5, function()
					self.InsufficientResourceFlash:Hide();
				end);
			end

			return;
		end
	end
end

function VUIGP_ActionBarActionButtonMixin:OnClick(button, down)
	if ( KeybindFrames_InQuickKeybindMode() ) then
		local cursorType = GetCursorInfo();
		if ( cursorType ) then
			local slotID = self:CalculateAction(button);
			C_ActionBar.PutActionInSlot(slotID);
		end
	else
		if button == "RightButton" and C_ActionBar.IsAutoCastPetAction(self.action) then
			if not down then
				C_ActionBar.ToggleAutoCastPetAction(self.action);
			end
		else
			local actionBarLocked = Settings.GetValue("lockActionBars");

			local isModifiedClickLockedBarDoNothing = IsModifiedClick("PICKUPACTION");
			if GetCursorInfo() then
				-- If we have something on the cursor then we don't care whether it was a modified click
				-- as far as lockedBarDoNothing goes
				isModifiedClickLockedBarDoNothing = false;
			end

			local lockedBarDoNothing = actionBarLocked and down and isModifiedClickLockedBarDoNothing;
			local unlockedBarDoNothing = not actionBarLocked and (self:GetAttribute("pressAndHoldAction") and down);
			if lockedBarDoNothing or unlockedBarDoNothing then
				return;
			end

			self:HandleInsufficientResourceFlash(down);
			self:TriggerSecureClick(button, down);
		end
	end
end

function VUIGP_ActionBarActionButtonMixin:OnDragStart()
	if ( not Settings.GetValue("lockActionBars") or IsModifiedClick("PICKUPACTION") ) then
		-- If an IconSelectorPopupFrame is active, we do not want to remove the action from the bar, just copy it to the mouse.
		local ignoreActionRemoval = IsAnyIconSelectorPopupFrameShown();
		PickupAction(self.action, ignoreActionRemoval);

		SpellFlyout:Hide();
		self:UpdateState();
		self:UpdateFlash();
	end
end

function VUIGP_ActionBarActionButtonMixin:OnReceiveDrag()
	local type, _, _, spellID = GetCursorInfo();
	local restrictedSlot = false;
	if type == "spell" and not C_ActionBar.SpellMatchesActionSpellTypeRestriction(spellID, self.action) then
		-- nothing for now
	else
		PlaceAction(self.action);
	end

	self:UpdateState();
	self:UpdateFlash();
end

function VUIGP_ActionBarActionButtonMixin:OnEnter()
	if (self.NewActionTexture) then
		VUIGP_ClearNewActionHighlight(self.action);
		self:UpdateAction(true);
	end
	self:SetTooltip();
	VUIGP_ActionBarButtonEventsFrame.tooltipOwner = self;
	VUIGP_ActionBarActionEventsFrame.tooltipOwner = self;
	if self.bindingAction then
		VUIGP_ActionButtonBindingHighlightCallbackRegistry:TriggerEvent(self.bindingAction, true);
	end

	C_ActionBar.EnterActionButton(self.action);

	EventRegistry:TriggerEvent("ActionButton.OnEnter", self);
end

function VUIGP_ActionBarActionButtonMixin:OnLeave()
	GameTooltip:Hide();
	VUIGP_ActionBarButtonEventsFrame.tooltipOwner = nil;
	VUIGP_ActionBarActionEventsFrame.tooltipOwner = nil;
	if self.bindingAction then
		VUIGP_ActionButtonBindingHighlightCallbackRegistry:TriggerEvent(self.bindingAction, false);
	end

	C_ActionBar.LeaveActionButton(self.action);

	EventRegistry:TriggerEvent("ActionButton.OnLeave", self);
end

-- Override for VUIGP_BaseActionButtonInfoMixin.
function VUIGP_ActionBarActionButtonMixin:HasAction()
	return C_ActionBar.HasAction(self.action);
end

-- Override for VUIGP_BaseActionButtonInfoMixin.
function VUIGP_ActionBarActionButtonMixin:GetActionButtonInfo()
	local actionType, id, subType = GetActionInfo(self.action);
	local isUsable, notEnoughMana = C_ActionBar.IsUsableAction(self.action);

	local info = {
		id = id,
		actionType = actionType,
		subType = subType,
		isUsable = isUsable,
		notEnoughMana = notEnoughMana
	};

	return info;
end


VUIGP_ActionBarOverlayGlowAnimInMixin = {};

function VUIGP_ActionBarOverlayGlowAnimInMixin:OnPlay()
	local frame = self:GetParent();
	local frameWidth, frameHeight = frame:GetSize();
	frame.spark:SetSize(frameWidth, frameHeight);
	frame.spark:SetAlpha(0.3);
	frame.innerGlow:SetSize(frameWidth / 2, frameHeight / 2);
	frame.innerGlow:SetAlpha(1.0);
	frame.innerGlowOver:SetAlpha(1.0);
	frame.outerGlow:SetSize(frameWidth * 2, frameHeight * 2);
	frame.outerGlow:SetAlpha(1.0);
	frame.outerGlowOver:SetAlpha(1.0);
	frame.ants:SetSize(frameWidth * 0.85, frameHeight * 0.85)
	frame.ants:SetAlpha(0);
	frame:Show();
end

function VUIGP_ActionBarOverlayGlowAnimInMixin:OnFinished()
	local frame = self:GetParent();
	local frameWidth, frameHeight = frame:GetSize();
	frame.spark:SetAlpha(0);
	frame.innerGlow:SetAlpha(0);
	frame.innerGlow:SetSize(frameWidth, frameHeight);
	frame.innerGlowOver:SetAlpha(0.0);
	frame.outerGlow:SetSize(frameWidth, frameHeight);
	frame.outerGlowOver:SetAlpha(0.0);
	frame.outerGlowOver:SetSize(frameWidth, frameHeight);
	frame.ants:SetAlpha(1.0);
end


VUIGP_ActionButtonInterruptAnimInMixin = {};

function VUIGP_ActionButtonInterruptAnimInMixin:OnFinished()
	self:GetParent():GetParent():Hide();
end


-- Functions that should be guaranteed on any kind of action button, regardless of permutation of templates/mixins. Intended to be overridden.
VUIGP_BaseActionButtonInfoMixin = {};

function VUIGP_BaseActionButtonInfoMixin:HasAction()
	return false;
end

function VUIGP_BaseActionButtonInfoMixin:GetActionButtonInfo()
	return nil;
end


-- Can be overridden by ActionButtonOverrides.
VUIGP_ActionBarButtonEventsDerivedFrameMixin = CreateFromMixins(VUIGP_ActionBarButtonEventsFrameMixin);


-- Note that both this and VUIGP_BaseActionButtonMixin take in VUIGP_BaseActionButtonInfoMixin. While this is a bit redundant in cases, it helps clarify that every action button permutation should have this mixin.
-- VUIGP_ActionBarActionButtonMixin has the context to override the methods in VUIGP_BaseActionButtonInfoMixin, but without this explicit redundant callout could be a bit confusing to know how it's connected.
VUIGP_ActionBarActionButtonDerivedMixin = CreateFromMixins(VUIGP_BaseActionButtonInfoMixin, VUIGP_ActionBarActionButtonMixin);

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnLoad()
	VUIGP_ActionBarActionButtonMixin.OnLoad(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnAttributeChanged()
	VUIGP_ActionBarActionButtonMixin.OnAttributeChanged(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnEvent(event, ...)
	VUIGP_ActionBarActionButtonMixin.OnEvent(self, event, ...);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnClick(button, down)
	VUIGP_ActionBarActionButtonMixin.OnClick(self, button, down);
	QuickKeybindButtonTemplateMixin.QuickKeybindButtonOnClick(self, button, down);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnPostClick()
	VUIGP_ActionBarActionButtonMixin.UpdateState(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnDragStart()
	VUIGP_ActionBarActionButtonMixin.OnDragStart(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnReceiveDrag()
	VUIGP_ActionBarActionButtonMixin.OnReceiveDrag(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnDragStop()

end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnEnter()
	VUIGP_ActionBarActionButtonMixin.OnEnter(self);
	QuickKeybindButtonTemplateMixin.QuickKeybindButtonOnEnter(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnLeave()
	VUIGP_ActionBarActionButtonMixin.OnLeave(self);
	QuickKeybindButtonTemplateMixin.QuickKeybindButtonOnLeave(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnShow()
	VUIGP_ActionBarActionButtonMixin.OnShow(self);
	QuickKeybindButtonTemplateMixin.QuickKeybindButtonOnShow(self);
end

function VUIGP_ActionBarActionButtonDerivedMixin:ActionBarActionButtonDerivedMixin_OnHide()
	VUIGP_ActionBarActionButtonMixin.OnHide(self);
	QuickKeybindButtonTemplateMixin.QuickKeybindButtonOnHide(self);
end


-- Note that both this and VUIGP_ActionBarActionButtonDerivedMixin take in VUIGP_BaseActionButtonInfoMixin.
VUIGP_BaseActionButtonMixin = CreateFromMixins(VUIGP_BaseActionButtonInfoMixin);

function VUIGP_BaseActionButtonMixin:BaseActionButtonMixin_OnLoad()
	FlyoutButtonMixin.OnLoad(self);

	self:UpdateButtonArt();
	self:UpdateFlyout();

	self.NormalTexture:SetDrawLayer("OVERLAY");
	self.PushedTexture:SetDrawLayer("OVERLAY");
end

function VUIGP_BaseActionButtonMixin:BaseActionButtonMixin_OnEnter()
	FlyoutButtonMixin.OnEnter(self);
end

function VUIGP_BaseActionButtonMixin:BaseActionButtonMixin_OnLeave()
	FlyoutButtonMixin.OnLeave(self);
end

function VUIGP_BaseActionButtonMixin:BaseActionButtonMixin_OnDragStart()
	FlyoutButtonMixin.OnDragStart(self);
end

function VUIGP_BaseActionButtonMixin:BaseActionButtonMixin_OnAttributeChanged(name, value)
	self:UpdateFlyout();
end

function VUIGP_BaseActionButtonMixin:GetShowGrid()
	local showGridAttribute = self:GetAttribute("showgrid");
	return showGridAttribute and showGridAttribute > 0 or false;
end

function VUIGP_BaseActionButtonMixin:SetShowGrid(showGrid, reason)
	assert(reason);

	if ( issecure() and self:GetShowGrid() ~= showGrid ) then
		local showGridAttribute = self:GetAttribute("showgrid");
		if ( showGrid ) then
			self:SetAttribute("showgrid", bit.bor(showGridAttribute or 0, reason));
		else
			self:SetAttribute("showgrid", bit.band(showGridAttribute or 0, bit.bnot(reason)));
		end
	end
end

function VUIGP_BaseActionButtonMixin:UpdateButtonArt()
	-- Overridden for various game flavors.
end

-- Shared between action bar buttons and spell flyout buttons
function VUIGP_BaseActionButtonMixin:UpdateFlyout(isButtonDownOverride)
	if not self.HasPopup then
		return;
	end

	-- Attempt to resolve the action on this button to a flyout, either by
	-- having the secure "type" attribute explicitly set to "flyout" or by
	-- configuring it as a regular "action" with a slot ID that itself holds
	-- a flyout.
	--
	-- This is intended to support case where a button inherits from a
	-- fully-featured button template such as VUIGP_ActionBarButtonTemplate, or
	-- a barebones combo of VUIGP_ActionButtonTemplate + SecureActionButtonTemplate.

	local effectiveButton = SecureButton_GetEffectiveButton(self);
	local popupDirection = SecureButton_GetModifiedAttribute(self, "flyoutDirection", effectiveButton);
	local actionType = SecureButton_GetModifiedAttribute(self, "type", effectiveButton);

	if actionType == nil or actionType == "action" then
		local slotID;

		if self.CalculateAction then
			slotID = self:CalculateAction();
		else
			slotID = self.action;
		end

		if slotID then
			actionType = GetActionInfo(slotID);
		end
	end

	-- If an explicit popup direction hasn't been supplied and the button is on an action bar then use the direction from the action bar.
	if not popupDirection and self.bar then
		popupDirection = self.bar:GetSpellFlyoutDirection();
	end

	-- FlyoutButtonMixin stores the direction of the popout on a field
	-- on the button itself, which needs securely updating from the value
	-- stored in the attribute if defined.

	if popupDirection then
		self:SetPopupDirection(popupDirection);
	end

	self:UpdateFlyoutPopup(actionType);
end

function VUIGP_BaseActionButtonMixin:UpdateFlyoutPopup(actionType)
	if actionType == "flyout" and SpellFlyout then
		self:SetPopup(SpellFlyout);
	else
		self:ClearPopup();
	end
end

VUIGP_ActionBarButtonMixin = {};

function VUIGP_ActionBarButtonMixin:ActionBarButtonMixin_OnLoad()
	VUIGP_BaseActionButtonMixin.BaseActionButtonMixin_OnLoad(self);
	VUIGP_ActionBarActionButtonDerivedMixin.ActionBarActionButtonDerivedMixin_OnLoad(self);
end

function VUIGP_ActionBarButtonMixin:ActionBarButtonMixin_OnEnter()
	VUIGP_BaseActionButtonMixin.BaseActionButtonMixin_OnEnter(self);
	VUIGP_ActionBarActionButtonDerivedMixin.ActionBarActionButtonDerivedMixin_OnEnter(self);
end

function VUIGP_ActionBarButtonMixin:ActionBarButtonMixin_OnLeave()
	VUIGP_BaseActionButtonMixin.BaseActionButtonMixin_OnLeave(self);
	VUIGP_ActionBarActionButtonDerivedMixin.ActionBarActionButtonDerivedMixin_OnLeave(self);
end

function VUIGP_ActionBarButtonMixin:ActionBarButtonMixin_OnDragStart()
	VUIGP_BaseActionButtonMixin.BaseActionButtonMixin_OnDragStart(self);
	VUIGP_ActionBarActionButtonDerivedMixin.ActionBarActionButtonDerivedMixin_OnDragStart(self);
end

VUIGP_SmallActionButtonMixin = {}

function VUIGP_SmallActionButtonMixin:SmallActionButtonMixin_OnLoad()
	VUIGP_BaseActionButtonMixin.BaseActionButtonMixin_OnLoad(self);

	self.HotKey:ClearAllPoints();
	self.HotKey:SetPoint("TOPRIGHT", self.hotkeyX or 0, self.hotkeyY or 0);

	self.Count:ClearAllPoints();
	self.Count:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -3, 1);

	self.IconMask:SetSize(45, 45);

	self.AutoCastOverlay:SetSize(31, 31);
	self.AutoCastOverlay:ClearAllPoints();
	self.AutoCastOverlay:SetPoint("CENTER", 0.5, -0.5);

	self.HighlightTexture:SetSize(31.6, 30.9);
	self.CheckedTexture:SetSize(31.6, 30.9);

	if self.QuickKeybindHighlightTexture then
		self.QuickKeybindHighlightTexture:ClearAllPoints();
		self.QuickKeybindHighlightTexture:SetPoint("CENTER");
		self.QuickKeybindHighlightTexture:SetSize(31.6, 30.9);
	end

	self.NewActionTexture:SetSize(31.6, 30.9);
	self.SpellHighlightTexture:SetSize(31.6, 30.9);
	self.Border:SetSize(31.6, 30.9);
	self.Flash:SetSize(31.6, 30.9);

	self.cooldown:ClearAllPoints();
	self.cooldown:SetPoint("TOPLEFT", self.icon, "TOPLEFT", 1.7, -1.7);
	self.cooldown:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMRIGHT", -1, 1);
	self:ApplyOverrides();
end

function VUIGP_SmallActionButtonMixin:ApplyOverrides()
	-- overridden
end

function VUIGP_SmallActionButtonMixin:UpdateButtonArt()
	VUIGP_BaseActionButtonMixin.UpdateButtonArt(self);

	-- Gotta set these texture sizes here since VUIGP_BaseActionButtonMixin.UpdateButtonArt changes their size
	self.NormalTexture:SetSize(35, 35);
	self.PushedTexture:SetSize(35, 35);
end

VUIGP_ActionButtonInterruptFrameMixin = { };

function VUIGP_ActionButtonInterruptFrameMixin:OnShow()
	self.Base.AnimIn:Play();
	self.Highlight.AnimIn:Play();
end

function VUIGP_ActionButtonInterruptFrameMixin:OnHide()
	self.Base.AnimIn:Stop();
	self.Highlight.AnimIn:Stop();
end

VUIGP_ActionButtonCastingAnimFrameMixin = { };

function VUIGP_ActionButtonCastingAnimFrameMixin:Setup(actionButtonCastType, progressToCurrentElapsed)
	local startTime, endTime, totalTimeInSeconds;

	local isChannelCast = actionButtonCastType == ActionButtonCastType.Channel;
	local isEmpoweredCast = actionButtonCastType == ActionButtonCastType.Empowered;
	local _;
	if (isChannelCast or isEmpoweredCast) then
		_, _, _, startTime, endTime = UnitChannelInfo("player");
	else
		_, _, _, startTime, endTime = UnitCastingInfo("player");
	end

	self.EndBurst:Hide();

	self.Fill.CastFill:ClearAllPoints();
	local castingAnim = self.Fill.CastingAnim;
	local finishCastAnim = self.EndBurst.FinishCastAnim;

	castingAnim:Stop();
	finishCastAnim:Stop();
	self:SetupAnimAtlases(isChannelCast);


	if not isEmpoweredCast and (not startTime or not endTime)  then

		totalTimeInSeconds = 0;
	else
		totalTimeInSeconds = (endTime - startTime) / 1000;
	end

	castingAnim.CastFillTranslation:SetDuration(totalTimeInSeconds);

	if (progressToCurrentElapsed and startTime) then
		local castElapsed = GetTime() - (startTime / 1000);
		castingAnim:Play(false, castElapsed);
	else
		castingAnim:Play();
	end

	self:Show();
end

function VUIGP_ActionButtonCastingAnimFrameMixin:OnHide()
	local parent = self:GetParent();
	parent:ClearReticle();
	local alpha = self:GetCooldownFrameAlpha();
	parent.cooldown:SetSwipeColor(0, 0, 0, alpha);
	VUIGP_ActionButton_UpdateCooldown(parent);
end

function VUIGP_ActionButtonCastingAnimFrameMixin:GetCooldownFrameAlpha()
	return 0.64;
end

function VUIGP_ActionButtonCastingAnimFrameMixin:FinishAnimAndPlayBurst()
	self.Fill.CastingAnim:Stop();
	self.Fill.CastingAnim:OnFinished();
end

function VUIGP_ActionButtonCastingAnimFrameMixin:SetupAnimAtlases(isChannelCast)
	local fillFrame = self.Fill;

	if (isChannelCast) then
		VUIGP_SetAtlas(fillFrame.CastFill, "UI-HUD-ActionBar-Channel-Fill", true);
		VUIGP_SetAtlas(fillFrame.InnerGlowTexture, "UI-HUD-ActionBar-Channel-InnerGlow", true);
		fillFrame.CastFill:SetPoint("CENTER", 45, 0);
		fillFrame.CastingAnim.CastFillTranslation:SetOffset(-43, 0);
	else
		VUIGP_SetAtlas(fillFrame.CastFill, "UI-HUD-ActionBar-Cast-Fill", true);
		VUIGP_SetAtlas(fillFrame.InnerGlowTexture, "UI-HUD-ActionBar-Casting-InnerGlow", true);
		fillFrame.CastFill:SetPoint("CENTER", -45, 0);
		fillFrame.CastingAnim.CastFillTranslation:SetOffset(43, 0);
	end
end

VUIGP_ActionButtonCastingAnimationFillMixin = { };

function VUIGP_ActionButtonCastingAnimationFillMixin:OnFinished()
	local endBurst = self:GetParent():GetParent().EndBurst;
	endBurst:Show();
	endBurst.FinishCastAnim:Play();
end

VUIGP_ActionButtonCastingFinishAnimMixin = { };
function VUIGP_ActionButtonCastingFinishAnimMixin:OnFinished()
	self:GetParent():GetParent():Hide();
	local parentButton = self:GetParent():GetParent():GetParent();
	self:GetParent():GetParent():GetParent():StopSpellCastAnim(false, parentButton.actionButtonCastType);
end

VUIGP_ActionButtonTargetReticleFrameMixin = { };
function VUIGP_ActionButtonTargetReticleFrameMixin:Setup()
	self.HighlightAnim:Play();
	self:Show();
end

VUIGP_ActionButtonCooldownFlashMixin = { };
function VUIGP_ActionButtonCooldownFlashMixin:Setup()
	self.FlashAnim:Play();
	self:Show();
end

VUIGP_ActionButtonCooldownFlashAnimMixin = { };
function VUIGP_ActionButtonCooldownFlashAnimMixin:OnFinished()
	self:GetParent():Hide();
end

-- This is done to preserve old hierarchy, while allowing for proper layering of the HotKey text
VUIGP_ActionButtonTextOverlayContainerMixin = {};
function VUIGP_ActionButtonTextOverlayContainerMixin:OnLoad()
	local parentActionButton = self:GetParent();
	parentActionButton.HotKey = self.HotKey;
	parentActionButton.Count = self.Count;
end

VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin = { };

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:OnLoad()
	local actionButton = self:GetParent();
	local frameWidth, frameHeight = actionButton:GetSize();
	self:SetSize(frameWidth * 1.4, frameHeight * 1.4);
	self:SetPoint("CENTER", actionButton, "CENTER", -2, 1);

	if MainActionBar then
		self:SetFrameLevel(MainActionBar:GetEndCapsFrameLevel() + 1);
	end

	self.updateTimeLeft = 0;

	self:RegisterEvent("PLAYER_ENTERING_WORLD");
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:OnShow()
	self:RegisterEvent("PLAYER_REGEN_ENABLED");
	self:RegisterEvent("PLAYER_REGEN_DISABLED");

	self:UpdateGlow();
	self:EvaluateTutorials();
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:OnHide()
	self:UnregisterEvent("PLAYER_REGEN_ENABLED");
	self:UnregisterEvent("PLAYER_REGEN_DISABLED");
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:OnEvent(event)
	if event == "PLAYER_ENTERING_WORLD" then
		self:SetFrameLevel(MainActionBar:GetEndCapsFrameLevel() + 1);
		-- action bars go through setup on PEW too so this needs to wait
		RunNextFrame(function()
			-- gotta check since we're doing things out of order now
			if self:IsShown() then
				self:EvaluateTutorials();
			end
		end);
		self:UnregisterEvent("PLAYER_ENTERING_WORLD");
	elseif event == "ASSISTED_COMBAT_ACTION_SPELL_CAST" then
		HelpTip:Acknowledge(UIParent, ASSISTED_COMBAT_ROTATION_ACTION_BUTTON_HELPTIP);
		self:UnregisterEvent("ASSISTED_COMBAT_ACTION_SPELL_CAST");
	else
		self:UpdateGlow();
	end
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:OnUpdate(elapsed)
	self.updateTimeLeft = self.updateTimeLeft - elapsed;
	if self.updateTimeLeft <= 0 then
		local actionButton = self:GetParent();
		-- suppress the events, then directly call OnActionBarSlotChanged so icon/etc update
		local suppressEvents = true;
		C_ActionBar.ForceUpdateAction(actionButton.action, suppressEvents);
		actionButton:OnActionBarSlotChanged();
		self.updateTimeLeft = AssistedCombatManager:GetUpdateRate();
	end
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:UpdateState()
	local actionButton = self:GetParent();
	local show = C_ActionBar.IsAssistedCombatAction(actionButton.action);
	local isShown = self:IsShown();
	if show ~= isShown then
		self:SetShown(show);
		EventRegistry:TriggerEvent("ActionButton.OnAssistedCombatRotationFrameChanged", actionButton, show);
	end
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:UpdateGlow()
	local affectingCombat = UnitAffectingCombat("player");
	if affectingCombat then
		self.InactiveTexture:Hide();
		self.ActiveFrame:Show();
		self.ActiveFrame.GlowAnim:Play();
	else
		self.InactiveTexture:Show();
		self.ActiveFrame:Hide();
	end
end

function VUIGP_ActionBarButtonAssistedCombatRotationFrameMixin:EvaluateTutorials()
	local actionButton = self:GetParent();
	if not actionButton.bar then
		return;
	end

	if GetCVarBitfield("closedInfoFramesAccountWide", Enum.FrameTutorialAccount.AssistedCombatRotationActionButton) then
		return;
	end

	-- the action spell can be dragged to multiple action buttons
	HelpTip:Hide(UIParent, ASSISTED_COMBAT_ROTATION_ACTION_BUTTON_HELPTIP);

	local targetPoint = HelpTip.Point.TopEdgeCenter;
	local offsetX = 0;
	local offsetY = -8;

	local direction = actionButton.bar:GetSpellFlyoutDirection();
	if direction == "DOWN" then
		targetPoint = HelpTip.Point.BottomEdgeCenter;
		offsetX = 0;
		offsetY = 8;
	elseif direction == "LEFT" then
		targetPoint = HelpTip.Point.LeftEdgeCenter;
		offsetX = 8;
		offsetY = 0;
	elseif direction == "RIGHT" then
		targetPoint = HelpTip.Point.RightEdgeCenter;
		offsetX = -8;
		offsetY = 0;
	end

	local helpTipInfo = {
		text = ASSISTED_COMBAT_ROTATION_ACTION_BUTTON_HELPTIP,
		buttonStyle = HelpTip.ButtonStyle.Close,
		cvarBitfield = "closedInfoFramesAccountWide",
		bitfieldFlag = Enum.FrameTutorialAccount.AssistedCombatRotationActionButton,
		targetPoint = targetPoint,
		offsetX = offsetX,
		offsetY = offsetY,
		system = helptipSystem,
		autoHideWhenTargetHides = true,
	};
	HelpTip:Show(UIParent, helpTipInfo, self);

	self:RegisterEvent("ASSISTED_COMBAT_ACTION_SPELL_CAST");
end
