-- Experience uses the standard purple bar and the blue rested extension.
-- Completed quests add a yellow extension from the same point. The shorter
-- of rested and quest XP is drawn above the other. The quest total is the
-- reward the log reports, which can differ a little from the turn-in.
-- Hovering that row shows the experience tooltip. Secret numbers are left off the line.
-- Below it are session figures: gained, XP per hour, time to level and kills to level.
-- They reset together with the reputation session on reload, /divebar xpreset,
-- or shift-click on either bar or its time badge.
-- The tooltip stays hidden while the player is in combat.

DiveBar = DiveBar or {}

local GOLD = { 1, 0.824, 0 }
local WHITE = { 1, 1, 1 }
local GREEN = { 0.1, 1, 0.1 }
local QUEST = { 1, 0.82, 0 }
local RESTED = { 0.55, 0.78, 1 }
local HINT = { 0.6, 0.6, 0.6 }

local function Secret(value)
	return issecretvalue and issecretvalue(value) and true or false
end

local function ReadNumber(func, ...)
	if type(func) ~= "function" then
		return nil, false
	end
	local ok, value = pcall(func, ...)
	if not ok then
		return nil, false
	end
	if Secret(value) then
		return nil, true
	end
	if type(value) ~= "number" then
		return nil, false
	end
	return value, false
end

local function FormatNumber(value)
	local rounded = math.floor(value + 0.5)
	if rounded < 0 then
		rounded = 0
	end
	if type(BreakUpLargeNumbers) == "function" then
		local ok, text = pcall(BreakUpLargeNumbers, rounded)
		if ok and type(text) == "string" then
			return text
		end
	end
	local digits = tostring(rounded)
	local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if grouped:sub(1, 1) == "," then
		grouped = grouped:sub(2)
	end
	return grouped
end

local function FormatPercent(current, maxXP)
	local value = 0
	if maxXP > 0 then
		value = current * 100 / maxXP
	end
	if value < 0 then
		value = 0
	elseif value > 100 then
		value = 100
	end
	local tenths = math.floor(value * 10 + 0.5)
	if tenths % 10 == 0 then
		return string.format("%d%%", math.floor(tenths / 10))
	end
	return string.format("%d.%d%%", math.floor(tenths / 10), tenths % 10)
end

local function FormatDuration(seconds)
	seconds = math.floor(seconds)
	if seconds < 60 then
		return "<1m"
	end
	local days = math.floor(seconds / 86400)
	local hours = math.floor(seconds % 86400 / 3600)
	local minutes = math.floor(seconds % 3600 / 60)
	if days > 0 then
		return string.format("%dd %dh", days, hours)
	end
	if hours > 0 then
		return string.format("%dh %dm", hours, minutes)
	end
	return string.format("%dm", minutes)
end

local function Line(text, color)
	return { text = text, r = color[1], g = color[2], b = color[3] }
end

local function Pair(left, right, leftColor, rightColor)
	return {
		left = left,
		right = right,
		r = leftColor[1],
		g = leftColor[2],
		b = leftColor[3],
		rr = rightColor[1],
		rg = rightColor[2],
		rb = rightColor[3],
	}
end

local function Blank()
	return Line(" ", WHITE)
end

-- Session tracking follows Titan XP: gains are summed across level-ups from the
-- first reading after login or reload, and kill XP comes from the combat XP message.
-- Kills to level uses the average of recent kills, so one elite does not swing it.
local RECENT_KILLS = 10
local RATE_MIN_SECONDS = 60

function DiveBar.StepXPSession(state, level, current, maxXP, now)
	if state.start == nil then
		state.start = now
		state.gained = 0
		state.level = level
		state.current = current
		state.maxXP = maxXP
		return 0
	end
	local gain
	local leveled = level ~= nil and state.level ~= nil and level > state.level
	if current < state.current or leveled then
		local left = state.maxXP - state.current
		if left < 0 then
			left = 0
		end
		gain = left + current
		-- The XP can reset before UnitLevel catches up. Count the level now so the later reading does not count it again.
		if not leveled and state.level ~= nil then
			level = state.level + 1
		end
	else
		gain = current - state.current
	end
	state.gained = state.gained + gain
	if level ~= nil and (state.level == nil or level > state.level) then
		state.level = level
	end
	state.current = current
	state.maxXP = maxXP
	return gain
end

function DiveBar.AddKillXP(state, xp)
	if type(xp) ~= "number" or xp <= 0 then
		return
	end
	local kills = state.kills
	if type(kills) ~= "table" then
		kills = {}
		state.kills = kills
	end
	kills[#kills + 1] = xp
	while #kills > RECENT_KILLS do
		table.remove(kills, 1)
	end
	state.lastKill = xp
end

function DiveBar.XPSessionSummary(state, now, remain)
	if not state or state.start == nil or type(now) ~= "number" then
		return nil
	end
	local elapsed = now - state.start
	if elapsed < 0 then
		elapsed = 0
	end
	local summary = {
		elapsed = elapsed,
		gained = state.gained or 0,
	}
	-- The first minute counts as a full minute, so an early kill does not read as a huge rate.
	summary.rate = summary.gained * 3600 / math.max(elapsed, RATE_MIN_SECONDS)
	if summary.rate > 0 and remain ~= nil and remain > 0 then
		summary.toLevel = remain * 3600 / summary.rate
	end
	local kills = state.kills
	if type(kills) == "table" and #kills > 0 then
		local total = 0
		for i = 1, #kills do
			total = total + kills[i]
		end
		summary.lastKill = state.lastKill
		summary.averageKill = total / #kills
		if remain ~= nil and remain > 0 then
			summary.killsToLevel = math.ceil(remain / summary.averageKill)
		end
	end
	return summary
end

-- Shown until the session earns experience. Fonts without the glyph get NO_RATE_FALLBACK.
DiveBar.NO_RATE_TEXT = "\226\136\158"
DiveBar.NO_RATE_FALLBACK = "--"
DiveBar.SESSION_RESET_HINT = "|cffffd200Shift-click|r to reset experience and reputation sessions"
-- The infinity glyph only fills the lower-case height, so it is drawn larger to match the digits.
DiveBar.NO_RATE_SCALE = 1.4

-- "decimal" is 37m, 2.6h, 14h, 1.3d. "clock" is 37m, 2h 37m, 1d 4h.
function DiveBar.FormatLevelTime(seconds, style)
	if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 then
		return nil
	end
	local minutes = math.max(1, math.floor(seconds / 60 + 0.5))
	if minutes < 60 then
		return string.format("%dm", minutes)
	end
	if style == "clock" then
		if minutes < 1440 then
			return string.format("%dh %dm", math.floor(minutes / 60), minutes % 60)
		end
		return string.format("%dd %dh", math.floor(minutes / 1440), math.floor(minutes % 1440 / 60))
	end
	local tenths = math.floor(seconds / 360 + 0.5)
	if tenths < 100 then
		return string.format("%d.%dh", math.floor(tenths / 10), tenths % 10)
	end
	local hours = math.floor(seconds / 3600 + 0.5)
	if hours < 24 then
		return string.format("%dh", hours)
	end
	local dayTenths = math.floor(seconds / 8640 + 0.5)
	if dayTenths < 100 then
		return string.format("%d.%dd", math.floor(dayTenths / 10), dayTenths % 10)
	end
	return string.format("%dd", math.floor(seconds / 86400 + 0.5))
end

-- One width per format, sized for the longest ordinary reading.
-- Decimal covers 59m, 9.9h and 9.9d. Clock covers 23h 59m and 9d 23h.
function DiveBar.XPBadgeSample(format)
	if format == "clock" then
		return "23h 59m"
	end
	return "9.9d"
end

-- Text size only sets the font. Padding is the room between the time and the
-- border, in pixels, so the two move apart: big text can sit in a snug badge.
-- Padding 0 still leaves a hair of space so the value does not touch the line.
-- The caller adds the format's sample width. Returns rim, side padding, height.
function DiveBar.XPBadgeLayout(textSize, padding, frameLine, rounded)
	local font = tonumber(textSize) or 10
	if font < 4 then
		font = 4
	end
	local extra = tonumber(padding) or 0
	if extra < 0 then
		extra = 0
	end
	local rim = tonumber(frameLine) or 2
	if rim < 1 then
		rim = 1
	end
	local gapX = 1 + extra * 0.75
	local gapY = 0.5 + extra * 0.4
	local inset = DiveBar.ContentInset(rim, rounded and true or false)
	local padX = inset + gapX
	local padY = inset + gapY
	local height = math.floor(font + padY * 2 + 0.5)
	if height < 1 then
		height = 1
	end
	return rim, padX, height
end

-- The tooltip slice is clear inside the silver line. A rounded fill that stays
-- inside the curve leaves the bars showing on the straight edges. The first
-- return is how far the edge fill reaches. The second is the corner inset.
-- Square corners already tuck under the line, so both values match that inset.
function DiveBar.XPBadgeFillInset(line, rounded)
	local rim = tonumber(line) or 0
	if rim < 0 then
		rim = 0
	end
	if not rounded then
		local inset = DiveBar.ContentInset(rim, false)
		return inset, inset
	end
	local silver = rim * DiveBar.BORDER_SHADOW
	local corner = DiveBar.ContentInset(rim, true)
	if corner < silver then
		corner = silver
	end
	return silver, corner
end

-- The right edge sits on the end of the purple fill. When the fill is narrower
-- than the chip, the chip starts at that end instead, so its edge still marks the XP.
-- shadow is the clear outer band of the chip's rim; the visible edge is inside it.
function DiveBar.XPBadgeOffset(filled, chipW, troughW, shadow)
	shadow = shadow or 0
	local x = filled - chipW + shadow
	if x + shadow < 0 then
		x = filled - shadow
	end
	if x + chipW - shadow > troughW then
		x = troughW - chipW + shadow
	end
	if x + shadow < 0 then
		x = -shadow
	end
	return x
end

-- How far the chip's top sits above the trough's top.
-- A center anchor leaves a half pixel when the heights differ by an odd number
-- of screen pixels, and the client snaps that downward so the chip hangs under
-- the bar. The leftover pixel goes above the bar, on the trough's pixel grid.
function DiveBar.XPBadgeTop(height, troughH, px)
	px = tonumber(px) or 1
	if px <= 0 then
		px = 1
	end
	local extra = (tonumber(height) or 0) - (tonumber(troughH) or 0)
	local pixels = math.floor(extra / px + 0.5)
	local up = math.ceil(pixels / 2)
	return up * px
end

function DiveBar:XPBadgeText()
	local profile = self.profile
	local session = self.xpSession
	if not profile or profile.xpLevelTime == "off" or type(session) ~= "table" then
		return nil
	end
	if type(session.current) ~= "number" or type(session.maxXP) ~= "number" or type(GetTime) ~= "function" then
		return nil
	end
	local summary = self.XPSessionSummary(session, GetTime(), session.maxXP - session.current)
	if not summary then
		return nil
	end
	if not summary.toLevel then
		return self.NO_RATE_TEXT
	end
	return self.FormatLevelTime(summary.toLevel, profile.xpBadgeFormat)
end

-- Time to level moves with the clock as well as with XP, so check it now and then.
function DiveBar:WatchXPBadge()
	if self.xpBadgeTicker or not C_Timer or type(C_Timer.NewTicker) ~= "function" then
		return
	end
	self.xpBadgeTicker = C_Timer.NewTicker(10, function()
		local bar = DiveBar.bar
		if not bar then
			return
		end
		local refresh = false
		if bar.xp and bar.xp:IsShown() and DiveBar:XPBadgeText() ~= bar.xp.badgeText then
			refresh = true
		end
		if bar.rep and bar.rep:IsShown() and DiveBar.RepBadgeText and DiveBar:RepBadgeText() ~= bar.rep.badgeText then
			refresh = true
		end
		if refresh then
			DiveBar:Refresh()
		end
	end)
end

-- Turns a format string like "%s dies, you gain %d experience." into a pattern,
-- and remembers which capture holds the number. Positional specs like %1$d are allowed.
function DiveBar.KillXPPattern(template)
	if type(template) ~= "string" or template == "" then
		return nil
	end
	local order = 0
	local numberCapture
	local marked = template:gsub("%%(%d*%$?)([sd])", function(_, kind)
		order = order + 1
		if kind == "d" then
			numberCapture = numberCapture or order
			return "\002"
		end
		return "\001"
	end)
	if not numberCapture then
		return nil
	end
	local pattern = marked:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
	pattern = pattern:gsub("\001", "(.-)"):gsub("\002", "(%%d+)")
	return "^" .. pattern, numberCapture
end

function DiveBar.ParseKillXP(message, pattern, numberCapture)
	if type(message) ~= "string" or not pattern then
		return nil
	end
	local captures = { message:match(pattern) }
	return tonumber(captures[numberCapture])
end

function DiveBar.XPTooltipLines(info)
	local lines = {}
	if info.level ~= nil then
		lines[#lines + 1] = Line(string.format("Level %d", math.floor(info.level)), GOLD)
	else
		lines[#lines + 1] = Line("Experience", GOLD)
	end
	local current = info.current
	local maxXP = info.maxXP
	if current ~= nil and current < 0 then
		current = 0
	end
	if current ~= nil and maxXP ~= nil and maxXP > 0 then
		lines[#lines + 1] = Pair(
			string.format("%s / %s", FormatNumber(current), FormatNumber(maxXP)),
			FormatPercent(current, maxXP),
			WHITE,
			GOLD
		)
		local remain = maxXP - current
		if remain < 0 then
			remain = 0
		end
		lines[#lines + 1] = Pair("Remaining", FormatNumber(remain), GOLD, WHITE)
	end
	local restedKnown = info.restedKnown and true or false
	local rested = info.rested
	if restedKnown and rested ~= nil and rested > 0 then
		lines[#lines + 1] = Pair("Rested", FormatNumber(rested), RESTED, WHITE)
	end
	if info.resting then
		lines[#lines + 1] = Line("Resting", GREEN)
	end
	if info.quest ~= nil and info.quest > 0 then
		lines[#lines + 1] = Blank()
		local head = "Quests ready"
		local ready = tonumber(info.questCount)
		if ready and ready > 0 then
			ready = math.floor(ready)
			head = ready == 1 and "1 quest ready" or string.format("%d quests ready", ready)
		end
		local reward = "~" .. FormatNumber(info.quest) .. " XP"
		if maxXP ~= nil and maxXP > 0 and info.quest < maxXP then
			reward = string.format("%s (%s)", reward, FormatPercent(info.quest, maxXP))
		end
		lines[#lines + 1] = Pair(head, reward, QUEST, WHITE)
		if current ~= nil and maxXP ~= nil and maxXP > 0 then
			local after = current + info.quest
			local outcome
			if after >= maxXP then
				local over = after - maxXP
				if over > 0 then
					outcome = string.format("Level up, ~%s XP over", FormatNumber(over))
				else
					outcome = "Level up"
				end
			else
				outcome = string.format(
					"%s / %s (%s)",
					FormatNumber(after),
					FormatNumber(maxXP),
					FormatPercent(after, maxXP)
				)
			end
			lines[#lines + 1] = Pair("After turn-in", outcome, QUEST, WHITE)
		end
	end
	local session = info.session
	if session then
		lines[#lines + 1] = Blank()
		lines[#lines + 1] = Line("Session", GOLD)
		local gained = session.gained or 0
		local elapsed = session.elapsed or 0
		local fresh = gained <= 0 and not session.lastKill and elapsed < 60
		if fresh then
			lines[#lines + 1] = Line("No experience yet", WHITE)
		else
			local summary = string.format("%s XP", FormatNumber(gained))
			if elapsed >= 60 then
				summary = string.format("%s in %s", summary, FormatDuration(elapsed))
			end
			lines[#lines + 1] = Pair("Gained", summary, GOLD, WHITE)
			if session.rate and session.rate > 0 then
				lines[#lines + 1] = Pair("XP per hour", FormatNumber(session.rate), GOLD, WHITE)
			end
			if session.toLevel then
				lines[#lines + 1] = Pair("Time to level", FormatDuration(session.toLevel), GOLD, WHITE)
			end
			if session.lastKill then
				lines[#lines + 1] = Pair("Last kill", FormatNumber(session.lastKill) .. " XP", GOLD, WHITE)
			end
			if session.killsToLevel then
				lines[#lines + 1] = Pair(
					"Kills to level",
					string.format("~%s (%s XP avg)", FormatNumber(session.killsToLevel), FormatNumber(session.averageKill)),
					GOLD,
					WHITE
				)
			end
		end
	end
	if #lines > 0 then
		lines[#lines + 1] = Blank()
		lines[#lines + 1] = Line(DiveBar.SESSION_RESET_HINT, HINT)
	end
	return lines
end

function DiveBar:XPTooltipInfo()
	local info = {
		resting = false,
		restedKnown = false,
	}
	local level, levelSecret = ReadNumber(UnitLevel, "player")
	if not levelSecret and level ~= nil then
		info.level = level
	end
	local current, currentSecret = ReadNumber(UnitXP, "player")
	if not currentSecret and current ~= nil then
		info.current = current
	end
	local maxXP, maxSecret = ReadNumber(UnitXPMax, "player")
	if not maxSecret and maxXP ~= nil then
		info.maxXP = maxXP
	end
	if type(GetXPExhaustion) == "function" then
		local rested, restedSecret = ReadNumber(GetXPExhaustion)
		if not restedSecret then
			info.restedKnown = true
			info.rested = rested or 0
		end
	end
	if type(IsResting) == "function" then
		local ok, value = pcall(IsResting)
		if ok and not Secret(value) and (value == true or value == 1) then
			info.resting = true
		end
	end
	local showQuest = not self.profile or self.profile.showQuestXP ~= false
	if showQuest and self.questXPKnown and type(self.questXP) == "number" and self.questXP > 0 then
		info.quest = self.questXP
		if type(self.questCount) == "number" and self.questCount > 0 then
			info.questCount = self.questCount
		end
	end
	local showRate = not self.profile or self.profile.showXPRate ~= false
	local cap, capSecret = ReadNumber(GetMaxPlayerLevel)
	local capped = not capSecret and cap ~= nil and info.level ~= nil and info.level >= cap
	if showRate and not capped then
		local remain
		if info.current ~= nil and info.maxXP ~= nil and info.maxXP > 0 then
			remain = info.maxXP - info.current
		end
		if self.xpSession and type(GetTime) == "function" then
			info.session = self.XPSessionSummary(self.xpSession, GetTime(), remain)
		end
		info.session = info.session or { elapsed = 0, gained = 0, rate = 0 }
	end
	return info
end

function DiveBar:TrackXPSession(level, current, maxXP)
	if type(GetTime) ~= "function" then
		return
	end
	if type(self.xpSession) ~= "table" then
		self.xpSession = {}
	end
	self.StepXPSession(self.xpSession, level, current, maxXP, GetTime())
	self:WatchXPBadge()
end

function DiveBar:ResetXPSession()
	-- Experience and reputation share one reset: gained, the clock, the rate, and the kill average.
	self.xpSession = nil
	self.repSession = nil
	local bar = self.bar
	if bar then
		if bar.xp then
			bar.xp.badgeText = nil
		end
		if bar.rep then
			bar.rep.badgeText = nil
		end
	end
	self:ReadXP()
	if self.ReadRep then
		self:ReadRep()
	end
	if self.Refresh then
		self:Refresh()
	end
end

function DiveBar:ShiftResetXP()
	self:ResetXPSession()
	self:Print("Experience and reputation sessions reset.")
end

function DiveBar:OverExperience(bar)
	bar = bar or self.bar
	if not bar or not self.CursorOver then
		return false
	end
	if self:CursorOver(bar.xp) then
		return true
	end
	local badge = bar.xp and bar.xp.badge
	if badge and self:CursorOver(badge) then
		return true
	end
	if self:CursorOver(bar.rep) then
		return true
	end
	local repBadge = bar.rep and bar.rep.badge
	return repBadge and self:CursorOver(repBadge) or false
end

-- Shift-click clears every session calculation. A plain drag still moves the frame.
function DiveBar:BindExperienceClick(frame)
	if not frame or frame.xpResetBound then
		return
	end
	frame.xpResetBound = true
	frame:EnableMouse(true)
	if frame.SetMouseClickEnabled then
		frame:SetMouseClickEnabled(true)
	end
	if frame.SetMouseMotionEnabled then
		frame:SetMouseMotionEnabled(true)
	end
	if frame.RegisterForDrag then
		frame:RegisterForDrag("LeftButton")
	end
	frame:SetScript("OnMouseDown", function(self, button)
		self.resetClick = button == "LeftButton" and type(IsShiftKeyDown) == "function" and IsShiftKeyDown()
	end)
	frame:SetScript("OnDragStart", function(self)
		if self.resetClick or (type(IsShiftKeyDown) == "function" and IsShiftKeyDown()) then
			return
		end
		local bar = DiveBar.bar
		local profile = DiveBar.profile
		if not bar or not profile or profile.lock or DiveBar.dragging then
			return
		end
		DiveBar.dragging = true
		bar:StartMoving()
	end)
	frame:SetScript("OnDragStop", function()
		if not DiveBar.dragging or not DiveBar.bar then
			return
		end
		DiveBar.bar:StopMovingOrSizing()
		DiveBar.dragging = false
		DiveBar:SaveAnchor()
	end)
	frame:SetScript("OnMouseUp", function(self, button)
		if button ~= "LeftButton" or not self.resetClick then
			self.resetClick = false
			return
		end
		self.resetClick = false
		if type(IsShiftKeyDown) ~= "function" or not IsShiftKeyDown() then
			return
		end
		DiveBar:ShiftResetXP()
	end)
end

function DiveBar:OnXPGainMessage(message)
	if Secret(message) or type(message) ~= "string" then
		return
	end
	if self.killXPPattern == nil then
		local pattern, capture = self.KillXPPattern(COMBATLOG_XPGAIN_FIRSTPERSON)
		self.killXPPattern = pattern or false
		self.killXPCapture = capture
	end
	local xp = self.ParseKillXP(message, self.killXPPattern or nil, self.killXPCapture)
	if not xp then
		return
	end
	if type(self.xpSession) ~= "table" then
		self.xpSession = {}
	end
	self.AddKillXP(self.xpSession, xp)
	self:RefreshXPTooltip()
end

local function RewardXP(questID)
	if type(GetQuestLogRewardXP) ~= "function" then
		return nil, false
	end
	local ok, xp
	if questID then
		ok, xp = pcall(GetQuestLogRewardXP, questID)
	else
		ok, xp = pcall(GetQuestLogRewardXP)
	end
	if not ok then
		return nil, false
	end
	if Secret(xp) then
		return nil, true
	end
	if type(xp) ~= "number" then
		return nil, false
	end
	return xp, false
end

local function NumQuestEntries()
	local modern
	local classic
	if C_QuestLog and type(C_QuestLog.GetNumQuestLogEntries) == "function" then
		local ok, count = pcall(C_QuestLog.GetNumQuestLogEntries)
		if ok and type(count) == "number" and not Secret(count) and count >= 0 then
			modern = count
		end
	end
	if type(GetNumQuestLogEntries) == "function" then
		local ok, count = pcall(GetNumQuestLogEntries)
		if ok and type(count) == "number" and not Secret(count) and count >= 0 then
			classic = count
		end
	end
	if modern and classic then
		return math.max(modern, classic)
	end
	return modern or classic or 0
end

local function On(value)
	return value == true or value == 1
end

local function QuestEntry(index)
	if C_QuestLog and type(C_QuestLog.GetInfo) == "function" then
		local ok, info = pcall(C_QuestLog.GetInfo, index)
		if ok and type(info) == "table" then
			return {
				isHeader = info.isHeader,
				isHidden = info.isHidden,
				isComplete = info.isComplete,
				questID = info.questID,
				logIndex = info.questLogIndex or index,
			}
		end
	end
	if type(GetQuestLogTitle) ~= "function" then
		return nil
	end
	local ok, title, _, _, isHeader, _, isComplete, _, questID = pcall(GetQuestLogTitle, index)
	if not ok or Secret(title) then
		return nil
	end
	return {
		isHeader = isHeader,
		isComplete = isComplete,
		questID = questID,
		logIndex = index,
	}
end

-- ReadyForTurnIn is the modern check. Older logs use isComplete == 1.
local function ReadyToTurnIn(info)
	local questID = info.questID
	if Secret(questID) or type(questID) ~= "number" or questID <= 0 then
		return false
	end
	if C_QuestLog and type(C_QuestLog.ReadyForTurnIn) == "function" then
		local ok, ready = pcall(C_QuestLog.ReadyForTurnIn, questID)
		if ok and not Secret(ready) then
			return ready == true or ready == 1
		end
	end
	if type(IsQuestComplete) == "function" then
		local ok, done = pcall(IsQuestComplete, questID)
		if ok and not Secret(done) and (done == true or done == 1) then
			return true
		end
	end
	local flag = info.isComplete
	if Secret(flag) then
		return false
	end
	return flag == 1 or flag == true
end

local function ScanQuests()
	local total = 0
	local quests = 0
	local known = true
	local pending = {}
	local count = NumQuestEntries()
	for index = 1, count do
		local info = QuestEntry(index)
		if info and not Secret(info.isHeader) and not On(info.isHeader) and not Secret(info.isHidden) and not On(info.isHidden) then
			if Secret(info.questID) then
				known = false
			elseif ReadyToTurnIn(info) then
				local xp, secret = RewardXP(info.questID)
				if secret then
					known = false
				elseif type(xp) == "number" and xp > 0 then
					total = total + xp
					quests = quests + 1
				else
					pending[#pending + 1] = info
				end
			end
		end
	end
	-- Some clients only report the selected quest. Ask those, then put the selection back.
	if #pending > 0 and type(SelectQuestLogEntry) == "function" then
		local previous
		if type(GetQuestLogSelection) == "function" then
			local ok, selected = pcall(GetQuestLogSelection)
			if ok and type(selected) == "number" and not Secret(selected) then
				previous = selected
			end
		end
		for i = 1, #pending do
			local info = pending[i]
			local index = info.logIndex
			if type(index) == "number" then
				pcall(SelectQuestLogEntry, index)
				local xp, secret = RewardXP(info.questID)
				if secret then
					known = false
				elseif not xp or xp <= 0 then
					local plain, plainSecret = RewardXP(nil)
					if plainSecret then
						known = false
					elseif type(plain) == "number" and plain > 0 then
						total = total + plain
						quests = quests + 1
					end
				elseif xp > 0 then
					total = total + xp
					quests = quests + 1
				end
			end
		end
		if previous and previous > 0 then
			pcall(SelectQuestLogEntry, previous)
		end
	end
	return total, known, quests
end

function DiveBar:CompletedQuestXP()
	if self.scanningQuests then
		return self.questXP or 0, self.questXPKnown and true or false
	end
	self.scanningQuests = true
	local ok, total, known, quests = pcall(ScanQuests)
	self.scanningQuests = false
	if not ok or not known then
		return self.questXP or 0, self.questXPKnown and true or false
	end
	if type(total) ~= "number" or total < 0 then
		total = 0
	end
	if type(quests) ~= "number" or quests < 0 then
		quests = 0
	end
	self.questXP = total
	self.questCount = quests
	self.questXPKnown = true
	return total, true
end

function DiveBar:ReadXP()
	local maxXP, maxSecret = ReadNumber(UnitXPMax, "player")
	local current, currentSecret = ReadNumber(UnitXP, "player")
	if maxSecret or currentSecret then
		self:RefreshXPTooltip()
		return
	end
	if not maxXP or maxXP <= 0 then
		self.xp = nil
		self:RefreshXPTooltip()
		return
	end
	local level, levelSecret = ReadNumber(UnitLevel, "player")
	local cap, capSecret = ReadNumber(GetMaxPlayerLevel)
	if not levelSecret and not capSecret and level and cap and level >= cap then
		self.xp = nil
		self:RefreshXPTooltip()
		return
	end
	if not current then
		current = 0
	end
	self:TrackXPSession(not levelSecret and level or nil, current, maxXP)
	local rested, restedSecret = ReadNumber(GetXPExhaustion)
	local value = current / maxXP
	if value < 0 then
		value = 0
	elseif value > 1 then
		value = 1
	end
	local restedFraction
	if restedSecret then
		restedFraction = self.xp and self.xp.rested or 0
	else
		if not rested or rested < 0 then
			rested = 0
		end
		restedFraction = rested / maxXP
		if restedFraction < 0 then
			restedFraction = 0
		end
	end
	local showQuest = not self.profile or self.profile.showQuestXP ~= false
	local questAmount, questKnown = 0, false
	if showQuest and self.CompletedQuestXP then
		questAmount, questKnown = self:CompletedQuestXP()
	end
	local questFraction = 0
	if showQuest and questKnown and type(questAmount) == "number" and maxXP > 0 then
		if questAmount < 0 then
			questAmount = 0
		end
		questFraction = questAmount / maxXP
		if questFraction < 0 then
			questFraction = 0
		end
	elseif showQuest and self.xp and self.xp.quest then
		questFraction = self.xp.quest
	end
	self.xp = {
		value = value,
		rested = restedFraction,
		quest = questFraction,
	}
	self:RefreshXPTooltip()
end

function DiveBar:TooltipOwned(row)
	if not GameTooltip or not row then
		return false
	end
	if GameTooltip.IsOwned then
		return GameTooltip:IsOwned(row) and true or false
	end
	if GameTooltip.GetOwner then
		return GameTooltip:GetOwner() == row
	end
	return false
end

function DiveBar:CursorOver(region)
	if not region or not region.IsShown or not region:IsShown() then
		return false
	end
	if region.IsMouseOver then
		return region:IsMouseOver() and true or false
	end
	if type(MouseIsOver) == "function" then
		return MouseIsOver(region) and true or false
	end
	return false
end

function DiveBar.XPTooltipLowerHalf(centerY, scale, uiScale, height)
	if not centerY or not scale or not uiScale or not height or uiScale <= 0 or height <= 0 then
		return true
	end
	return (centerY * scale) < (height * uiScale * 0.5)
end

function DiveBar:AnchorXPTooltip(row)
	local host = row.tipHost or row
	local centerY
	local scale
	local uiScale
	local height
	if host.GetCenter then
		centerY = select(2, host:GetCenter())
	end
	if host.GetEffectiveScale then
		scale = host:GetEffectiveScale()
	end
	if UIParent and UIParent.GetHeight and UIParent.GetEffectiveScale then
		height = UIParent:GetHeight()
		uiScale = UIParent:GetEffectiveScale()
	end
	local lower = self.XPTooltipLowerHalf(centerY, scale, uiScale, height)
	GameTooltip:ClearAllPoints()
	if lower then
		GameTooltip:SetPoint("BOTTOM", row, "TOP", 0, 2)
	else
		GameTooltip:SetPoint("TOP", row, "BOTTOM", 0, -2)
	end
end

function DiveBar:HideXPTooltip(row)
	if self:TooltipOwned(row) then
		GameTooltip:Hide()
	end
end

function DiveBar:ShowXPTooltip(row)
	if not row or not row.IsShown or not row:IsShown() then
		if row then
			self:HideXPTooltip(row)
		end
		return
	end
	if self.profile and not self.profile.xp then
		self:HideXPTooltip(row)
		return
	end
	if self:InCombat() then
		self:HideXPTooltip(row)
		return
	end
	self:FillGameTooltip(row, self.XPTooltipLines(self:XPTooltipInfo()))
end

function DiveBar:FillGameTooltip(row, lines)
	if not row or not GameTooltip or not GameTooltip.SetOwner or not GameTooltip.AddLine then
		return
	end
	if GameTooltip.IsForbidden and GameTooltip:IsForbidden() then
		return
	end
	if not lines or #lines == 0 then
		self:HideXPTooltip(row)
		return
	end
	if not self:TooltipOwned(row) then
		GameTooltip:SetOwner(row, "ANCHOR_NONE")
	end
	GameTooltip:ClearLines()
	local startAt = 1
	local head = lines[1]
	if head and not head.left and GameTooltip.SetText then
		GameTooltip:SetText(head.text, head.r, head.g, head.b)
		startAt = 2
	end
	for i = startAt, #lines do
		local line = lines[i]
		if line.left then
			if GameTooltip.AddDoubleLine then
				GameTooltip:AddDoubleLine(line.left, line.right, line.r, line.g, line.b, line.rr, line.rg, line.rb)
			else
				GameTooltip:AddLine(line.left .. "  " .. line.right, line.r, line.g, line.b, false)
			end
		else
			GameTooltip:AddLine(line.text, line.r, line.g, line.b, false)
		end
	end
	self:AnchorXPTooltip(row)
	GameTooltip:Show()
end

function DiveBar:RefreshXPTooltip()
	local row = self.bar and self.bar.xp
	if not row or not row.tipBound or not row:IsShown() then
		return
	end
	if not self:TooltipOwned(row) then
		return
	end
	self:ShowXPTooltip(row)
end

function DiveBar:SyncXPTooltip()
	local row = self.bar and self.bar.xp
	if not row or not row.tipBound then
		return
	end
	if not row:IsShown() then
		row.xpHover = false
		self:HideXPTooltip(row)
		return
	end
	if row.xpHover then
		self:ShowXPTooltip(row)
	end
end

function DiveBar:PollXPTooltip()
	if self.keepXPTooltip then
		return
	end
	local row = self.bar and self.bar.xp
	if not row or not row.tipBound or row.xpMotion then
		return
	end
	local over = row:IsShown() and (self:CursorOver(row) or self:CursorOver(row.badge))
	if self:InCombat() then
		row.xpHover = over and true or false
		self:HideXPTooltip(row)
		return
	end
	if over then
		row.xpHover = true
		if not self:TooltipOwned(row) then
			self:ShowXPTooltip(row)
		end
		return
	end
	if row.xpHover or self:TooltipOwned(row) then
		row.xpHover = false
		self:HideXPTooltip(row)
	end
end

function DiveBar:BindXPTooltip(bar)
	local row = bar and bar.xp
	if not row or row.tipBound then
		return
	end
	row.tipBound = true
	row.tipHost = bar
	row:SetScript("OnHide", function(self)
		if DiveBar.keepXPTooltip then
			return
		end
		self.xpHover = false
		DiveBar:HideXPTooltip(self)
	end)
	local function StillOver()
		return DiveBar:CursorOver(row) or DiveBar:CursorOver(row.badge)
	end
	local function ShowTip()
		row.xpHover = true
		DiveBar:ShowXPTooltip(row)
	end
	local function HideTip()
		if DiveBar.keepXPTooltip or StillOver() then
			return
		end
		row.xpHover = false
		DiveBar:HideXPTooltip(row)
	end
	-- A cover over the fill takes the hover. The time badge sits above that
	-- row, so it takes its own clicks. Shift-click on either clears the session.
	if row.SetMouseClickEnabled and row.SetMouseMotionEnabled and type(CreateFrame) == "function" then
		local hover = CreateFrame("Frame", nil, row)
		hover:SetAllPoints(row)
		row.hover = hover
		row.xpMotion = true
		if hover.SetFrameLevel and row.GetFrameLevel then
			hover:SetFrameLevel((row:GetFrameLevel() or 0) + 5)
		end
		self:BindExperienceClick(hover)
		hover:SetScript("OnEnter", ShowTip)
		hover:SetScript("OnLeave", HideTip)
	else
		row:EnableMouse(false)
		if not self.xpWatch and type(CreateFrame) == "function" then
			local watch = CreateFrame("Frame")
			self.xpWatch = watch
			watch:SetScript("OnUpdate", function()
				DiveBar:PollXPTooltip()
				if DiveBar.PollRepTooltip then
					DiveBar:PollRepTooltip()
				end
			end)
		end
	end
	if row.badge then
		self:BindExperienceClick(row.badge)
		row.badge:SetScript("OnEnter", ShowTip)
		row.badge:SetScript("OnLeave", HideTip)
	end
end
