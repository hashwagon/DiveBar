-- Hides the game's cast bar, timer bars, swing timer, experience bar, and reputation bar
-- while Dive Bar is drawing its own.
-- Edit Mode replaces Hide, SetShown, SetPoint, SetScale, and ClearAllPoints
-- on its frames. Calling those from an addon raises the blocked-action dialog,
-- so those frames are faded and taken out of the mouse instead.
-- The cast bar shows itself again on every cast, so it is parked on a hidden parent.

DiveBar = DiveBar or {}

local hooked = {}

local function Hook(mixin, method, fn)
	if type(mixin) ~= "table" or type(mixin[method]) ~= "function" then
		return
	end
	local seen = hooked[mixin]
	if not seen then
		seen = {}
		hooked[mixin] = seen
	end
	if seen[method] then
		return
	end
	seen[method] = true
	hooksecurefunc(mixin, method, fn)
end

function DiveBar:BlizzardEditing()
	local manager = EditModeManagerFrame
	if not manager or type(manager.IsEditModeActive) ~= "function" then
		return false
	end
	local ok, active = pcall(manager.IsEditModeActive, manager)
	return ok and active or false
end

function DiveBar:WantsBlizzardHidden(feature)
	local profile = self.profile
	local flag = self.BLIZZARD_FLAG and self.BLIZZARD_FLAG[feature]
	if not profile or not flag then
		return false
	end
	return not profile[flag]
end

local function EditModeOwned(frame)
	return type(frame) == "table" and (type(frame.HideOverride) == "function" or type(frame.SetShownOverride) == "function")
end

local function FloorHeight()
	local adjust = STATUS_BAR_SIZE_ADJUSTMENT
	if type(adjust) == "number" and adjust > 0 then
		return adjust
	end
	return 0.01
end

local function StopAnims(frame)
	local names = {
		"FadeInAnimation",
		"FadeOutAnimation",
		"MaxLevelFadeOutAnimation",
		"FadeOutAnim",
		"HoldFadeOutAnim",
		"FlashAnim",
	}
	for i = 1, #names do
		local anim = frame[names[i]]
		if type(anim) == "table" and type(anim.Stop) == "function" then
			anim:Stop()
		end
	end
end

local function Remember(frame)
	if frame.diveBarHeight == nil and type(frame.GetHeight) == "function" then
		local height = frame:GetHeight()
		if type(height) == "number" and height > FloorHeight() + 1 then
			frame.diveBarHeight = height
		end
	end
	if frame.diveBarMouse == nil and type(frame.IsMouseEnabled) == "function" then
		frame.diveBarMouse = frame:IsMouseEnabled() and true or false
	end
end

local function Mouse(frame, enabled)
	if type(frame) == "table" and type(frame.EnableMouse) == "function" then
		frame:EnableMouse(enabled and true or false)
	end
end

local function EachChild(frame, fn)
	fn(frame)
	if type(frame.bars) == "table" then
		for _, bar in pairs(frame.bars) do
			fn(bar)
		end
	end
	if type(frame.Icon) == "table" then
		fn(frame.Icon)
	end
	if type(frame.additionalFadeWidgets) == "table" then
		for widget in pairs(frame.additionalFadeWidgets) do
			fn(widget)
		end
	end
end

local busy = false

local function Fade(frame, collapse)
	Remember(frame)
	StopAnims(frame)
	EachChild(frame, function(child)
		if type(child) == "table" and type(child.SetAlpha) == "function" then
			child:SetAlpha(0)
		end
		Mouse(child, false)
	end)
	if collapse and frame.diveBarHeight and type(frame.SetHeight) == "function" then
		local floor = FloorHeight()
		if frame:GetHeight() ~= floor then
			frame:SetHeight(floor)
		end
	end
	frame.diveBarForced = true
end

local function Restore(frame)
	if not frame.diveBarForced then
		return
	end
	frame.diveBarForced = nil
	if frame.diveBarHeight and type(frame.SetHeight) == "function" then
		frame:SetHeight(frame.diveBarHeight)
	end
	if type(frame.ResizeContainerBars) == "function" then
		frame:ResizeContainerBars()
	end
	local mouse = frame.diveBarMouse
	if mouse == nil then
		mouse = true
	end
	EachChild(frame, function(child)
		if type(child) == "table" and type(child.SetAlpha) == "function" then
			child:SetAlpha(1)
		end
		Mouse(child, mouse)
	end)
end

local function Cloak(frame, feature)
	-- The main status bar is experience while leveling and reputation at the cap,
	-- so the hook has to read the feature from the latest sync.
	frame.diveBarFeature = feature
	if not frame.diveBarCloak and type(frame.HookScript) == "function" then
		frame.diveBarCloak = true
		frame:HookScript("OnShow", function(self)
			if not DiveBar:WantsBlizzardHidden(self.diveBarFeature) or DiveBar:BlizzardEditing() then
				return
			end
			if InCombatLockdown and InCombatLockdown() then
				DiveBar.blizzPending = true
				return
			end
			self:Hide()
		end)
	end
	local hide = DiveBar:WantsBlizzardHidden(feature) and not DiveBar:BlizzardEditing()
	if hide then
		if InCombatLockdown and InCombatLockdown() then
			DiveBar.blizzPending = true
			return
		end
		if frame:IsShown() then
			frame:Hide()
		end
		frame.diveBarCloaked = true
		return
	end
	if not frame.diveBarCloaked then
		return
	end
	frame.diveBarCloaked = nil
	if InCombatLockdown and InCombatLockdown() then
		DiveBar.blizzPending = true
		return
	end
	-- An idle cast or mirror timer stays hidden until the game shows it.
	-- Experience and reputation stay on screen, so they come back when shown again.
	if feature == "xp" or feature == "rep" or frame.timer then
		frame:Show()
	end
end

-- HandleCastStart calls ApplyAlpha(1) and SetShown(true) on every cast. A one-time fade
-- loses, and hooking those methods on CastingBarMixin never runs: the frame was given
-- its own copy when it was created. Parking it on a parent that stays hidden keeps the
-- next Show from drawing it. The parent change waits until the bar is hidden, so the
-- managed-frame container does not run OnShow or OnHide from this call.
-- ignoreFramePositionManager stops that container from pulling the bar back on the
-- next cast. Edit Mode, and unticking Hide default, put the old parent back.
local castHiddenParent
local castHome = {}
local castIgnore = {}
local castParked = {}
local castHooked = {}
local castMoving = false

local function Secret(value)
	if type(issecretvalue) ~= "function" then
		return false
	end
	local ok, secret = pcall(issecretvalue, value)
	return ok and secret and true or false
end

local function Read(fn, ...)
	if type(fn) ~= "function" then
		return nil, false
	end
	local ok, value = pcall(fn, ...)
	if not ok or Secret(value) then
		return nil, false
	end
	return value, true
end

local function CastHiddenParent()
	if not castHiddenParent then
		castHiddenParent = CreateFrame("Frame", nil, UIParent)
		castHiddenParent:Hide()
	end
	return castHiddenParent
end

local function RememberCastHome(frame, parent)
	castHome[frame] = parent or UIParent
	local flag = frame.ignoreFramePositionManager
	if not Secret(flag) then
		castIgnore[frame] = flag and true or false
	end
end

local function RestoreCastIgnore(frame)
	local flag = castIgnore[frame]
	if flag ~= nil then
		frame.ignoreFramePositionManager = flag
	end
	castIgnore[frame] = nil
end

local function ParkCast(frame)
	local hidden = CastHiddenParent()
	local parent, ok = Read(frame.GetParent, frame)
	if not ok then
		return false
	end
	if parent == hidden then
		frame.ignoreFramePositionManager = true
		castParked[frame] = true
		return true
	end
	local shown, known = Read(frame.IsShown, frame)
	if not known or shown then
		return false
	end
	if InCombatLockdown and InCombatLockdown() then
		DiveBar.blizzPending = true
		return false
	end
	RememberCastHome(frame, parent)
	frame.ignoreFramePositionManager = true
	castMoving = true
	local moved = pcall(frame.SetParent, frame, hidden)
	castMoving = false
	if not moved then
		RestoreCastIgnore(frame)
		castHome[frame] = nil
		return false
	end
	castParked[frame] = true
	return true
end

local function UnparkCast(frame)
	local hidden = CastHiddenParent()
	local parent, ok = Read(frame.GetParent, frame)
	if not ok then
		return false
	end
	if parent ~= hidden then
		castParked[frame] = nil
		castHome[frame] = nil
		castIgnore[frame] = nil
		return true
	end
	if InCombatLockdown and InCombatLockdown() then
		DiveBar.blizzPending = true
		return false
	end
	local dest = castHome[frame] or UIParent
	-- Leave the flag set across the move. OnShow asks the container to adopt the bar,
	-- and that adoption is what puts it back on screen.
	frame.ignoreFramePositionManager = true
	castMoving = true
	local moved = pcall(frame.SetParent, frame, dest)
	castMoving = false
	if not moved then
		return false
	end
	RestoreCastIgnore(frame)
	castParked[frame] = nil
	castHome[frame] = nil
	return true
end

local function SyncCastLater(frame)
	if not (C_Timer and C_Timer.After) then
		return
	end
	C_Timer.After(0, function()
		if busy or castMoving or type(frame) ~= "table" then
			return
		end
		if InCombatLockdown and InCombatLockdown() then
			DiveBar.blizzPending = true
			return
		end
		busy = true
		local hide = DiveBar:WantsBlizzardHidden("cast") and not DiveBar:BlizzardEditing()
		if hide then
			ParkCast(frame)
		else
			UnparkCast(frame)
		end
		busy = false
	end)
end

local function EnsureCastHooks(frame)
	if castHooked[frame] or type(frame.HookScript) ~= "function" then
		return
	end
	castHooked[frame] = true
	frame:HookScript("OnHide", function(self)
		if busy or castMoving then
			return
		end
		if not DiveBar:WantsBlizzardHidden("cast") or DiveBar:BlizzardEditing() then
			if castParked[self] then
				busy = true
				if not UnparkCast(self) then
					SyncCastLater(self)
				end
				busy = false
			end
			return
		end
		busy = true
		if not ParkCast(self) then
			SyncCastLater(self)
		end
		busy = false
	end)
	if type(frame.SetParent) ~= "function" then
		return
	end
	hooksecurefunc(frame, "SetParent", function(self, parent)
		if busy or castMoving or parent == CastHiddenParent() then
			return
		end
		if not DiveBar:WantsBlizzardHidden("cast") or DiveBar:BlizzardEditing() then
			return
		end
		local shown, known = Read(self.IsShown, self)
		if not known or shown then
			return
		end
		busy = true
		if not ParkCast(self) then
			SyncCastLater(self)
		end
		busy = false
	end)
end

local function SyncCastFrame(frame, hide)
	if type(frame.SetParent) ~= "function" or type(frame.GetParent) ~= "function" then
		return false
	end
	EnsureCastHooks(frame)
	if hide then
		if not ParkCast(frame) then
			SyncCastLater(frame)
		end
		return true
	end
	if not UnparkCast(frame) then
		SyncCastLater(frame)
	end
	return true
end

function DiveBar:SyncBlizzardFrame(frame, feature, collapse)
	if busy or type(frame) ~= "table" then
		return false
	end
	busy = true
	local hide = self:WantsBlizzardHidden(feature) and not self:BlizzardEditing()
	local handled = true
	if feature == "cast" then
		handled = SyncCastFrame(frame, hide)
	elseif EditModeOwned(frame) then
		if hide then
			Fade(frame, collapse)
		else
			Restore(frame)
		end
	else
		Cloak(frame, feature)
	end
	busy = false
	return handled
end

local function CVarValue(name)
	local getter = (C_CVar and C_CVar.GetCVar) or GetCVar
	if type(getter) ~= "function" then
		return nil
	end
	local ok, value = pcall(getter, name)
	if not ok or value == nil then
		return nil
	end
	return tostring(value)
end

local function SetCVarValue(name, value)
	local setter = (C_CVar and C_CVar.SetCVar) or SetCVar
	if type(setter) ~= "function" then
		return false
	end
	local ok = pcall(setter, name, value)
	return ok
end

local function ApplySwingCVar()
	local current = CVarValue("showSwingTimer")
	if current == nil then
		return false
	end
	local profile = DiveBar.profile
	if type(profile.blizzRestore) ~= "table" then
		profile.blizzRestore = {}
	end
	local editing = DiveBar:BlizzardEditing()
	if DiveBar:WantsBlizzardHidden("swings") and not editing then
		if profile.blizzRestore.swingCVar == nil then
			profile.blizzRestore.swingCVar = current
		end
		if current ~= "0" then
			SetCVarValue("showSwingTimer", "0")
		end
	else
		local restore = profile.blizzRestore.swingCVar
		if restore ~= nil and current ~= restore then
			SetCVarValue("showSwingTimer", restore)
		end
		-- Edit Mode needs the bar visible. Keep the saved value for when it closes.
		if not editing then
			profile.blizzRestore.swingCVar = nil
		end
	end
	return true
end

local function Present(frame, list)
	if type(frame) == "table" then
		list[#list + 1] = frame
	end
end

local function CastFrames()
	local list = {}
	local seen = {}
	local function add(frame)
		if type(frame) == "table" and not seen[frame] then
			seen[frame] = true
			Present(frame, list)
		end
	end
	-- Forever has the Edit Mode bar. Era still uses the older name. A client can have both.
	add(PlayerCastingBarFrame)
	add(CastingBarFrame)
	return list
end

local function TimerFrames()
	local list = {}
	if type(MirrorTimerContainer) == "table" then
		Present(MirrorTimerContainer, list)
	else
		Present(MirrorTimer1, list)
		Present(MirrorTimer2, list)
		Present(MirrorTimer3, list)
	end
	return list
end

local function SwingFrames()
	local list = {}
	Present(SwingTimerMainHandFrame, list)
	Present(SwingTimerOffHandFrame, list)
	Present(SwingTimerRangedFrame, list)
	return list
end

-- At the level cap the main status bar is the watched reputation, not experience.
function DiveBar:MainStatusFeature()
	if type(UnitLevel) ~= "function" or type(GetMaxPlayerLevel) ~= "function" then
		return "xp"
	end
	local okLevel, level = pcall(UnitLevel, "player")
	local okCap, cap = pcall(GetMaxPlayerLevel)
	if not okLevel or not okCap then
		return "xp"
	end
	if issecretvalue and (issecretvalue(level) or issecretvalue(cap)) then
		return "xp"
	end
	if type(level) == "number" and type(cap) == "number" and level >= cap then
		return "rep"
	end
	return "xp"
end

local function ExperienceFrames()
	local list = {}
	if type(MainStatusTrackingBarContainer) == "table" then
		Present(MainStatusTrackingBarContainer, list)
	else
		Present(MainMenuExpBar, list)
	end
	return list
end

local function ReputationFrames()
	local list = {}
	if type(SecondaryStatusTrackingBarContainer) == "table" then
		Present(SecondaryStatusTrackingBarContainer, list)
	else
		Present(ReputationWatchBar, list)
	end
	return list
end

local function ApplyFrames(list, feature, collapse)
	local handled = false
	for i = 1, #list do
		if DiveBar:SyncBlizzardFrame(list[i], feature, collapse) then
			handled = true
		end
	end
	return handled
end

local function InstallHooks()
	Hook(MirrorTimerContainerMixin, "UpdateShownState", function(self)
		DiveBar:SyncBlizzardFrame(self, "timers", false)
	end)
	Hook(MirrorTimerMixin, "UpdateShownState", function(self)
		DiveBar:SyncBlizzardFrame(self, "timers", false)
	end)
	Hook(SwingTimerMixin, "UpdateShownState", function(self)
		DiveBar:SyncBlizzardFrame(self, "swings", false)
	end)
	Hook(StatusTrackingBarContainerMixin, "UpdateShownState", function(self)
		if self == MainStatusTrackingBarContainer then
			DiveBar:SyncBlizzardFrame(self, DiveBar:MainStatusFeature(), true)
		elseif self == SecondaryStatusTrackingBarContainer then
			DiveBar:SyncBlizzardFrame(self, "rep", true)
		end
	end)
	Hook(StatusTrackingBarContainerMixin, "FadeIn", function(self)
		if self == MainStatusTrackingBarContainer then
			DiveBar:SyncBlizzardFrame(self, DiveBar:MainStatusFeature(), true)
		elseif self == SecondaryStatusTrackingBarContainer then
			DiveBar:SyncBlizzardFrame(self, "rep", true)
		end
	end)
	if hooked.editMode then
		return
	end
	if EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
		local entered = pcall(EventRegistry.RegisterCallback, EventRegistry, "EditMode.Enter", function()
			DiveBar:ApplyBlizzardBars()
		end, DiveBar)
		local exited = pcall(EventRegistry.RegisterCallback, EventRegistry, "EditMode.Exit", function()
			DiveBar:ApplyBlizzardBars()
		end, DiveBar)
		if entered and exited then
			hooked.editMode = true
			return
		end
	end
	local manager = EditModeManagerFrame
	if type(manager) == "table" and type(manager.EnterEditMode) == "function" then
		hooked.editMode = true
		Hook(manager, "EnterEditMode", function()
			DiveBar:ApplyBlizzardBars()
		end)
		Hook(manager, "ExitEditMode", function()
			DiveBar:ApplyBlizzardBars()
		end)
	end
end

local function Join(names)
	if #names == 1 then
		return names[1]
	end
	if #names == 2 then
		return names[1] .. " and " .. names[2]
	end
	local copy = {}
	for i = 1, #names - 1 do
		copy[i] = names[i]
	end
	return table.concat(copy, ", ") .. ", and " .. names[#names]
end

function DiveBar:ApplyBlizzardBars()
	local profile = self.profile
	if not profile then
		return
	end
	self.blizzPending = nil
	self.blizzReload = nil
	InstallHooks()
	local failed = {}
	local function Watch(feature, label, handled)
		if not handled and self:WantsBlizzardHidden(feature) then
			failed[#failed + 1] = label
		end
	end
	Watch("cast", "cast bar", ApplyFrames(CastFrames(), "cast", false))
	Watch("timers", "timer bars", ApplyFrames(TimerFrames(), "timers", false))
	local swings = ApplySwingCVar()
	if not swings then
		local frames = SwingFrames()
		-- No built-in swing timer on this client, so there is nothing to hide.
		swings = #frames == 0 or ApplyFrames(frames, "swings", false)
	else
		ApplyFrames(SwingFrames(), "swings", false)
	end
	Watch("swings", "swing timer", swings)
	-- The classic experience bar stays the experience bar. The status-bar container
	-- becomes reputation at the level cap, which is the bar the game shows there.
	local mainFeature = type(MainStatusTrackingBarContainer) == "table" and self:MainStatusFeature() or "xp"
	Watch("xp", "experience bar", ApplyFrames(ExperienceFrames(), mainFeature, true))
	Watch("rep", "reputation bar", ApplyFrames(ReputationFrames(), "rep", true))
	if self.blizzPending then
		self.blizzNote = nil
		return
	end
	if #failed == 0 then
		self.blizzNote = nil
		return
	end
	self.blizzNote = "Can't hide the default " .. Join(failed) .. "."
end
