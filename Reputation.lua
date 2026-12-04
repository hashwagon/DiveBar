-- Reputation follows the faction the player is watching, in the game's own
-- standing colors. It sits with the experience bar, and stays up on its own
-- once experience is gone.
-- The time badge uses the experience time-to-level settings. It counts down
-- to the next standing, and both sessions reset together.

DiveBar = DiveBar or {}

local GOLD = { 1, 0.824, 0 }
local WHITE = { 1, 1, 1 }
local HINT = { 0.6, 0.6, 0.6 }

-- Classic standing colors, used only when the client has no FACTION_BAR_COLORS.
local FALLBACK_COLOR = {
	[1] = { 0.8, 0.3, 0.22 },
	[2] = { 0.8, 0.3, 0.22 },
	[3] = { 0.75, 0.27, 0 },
	[4] = { 0.9, 0.7, 0 },
	[5] = { 0, 0.6, 0.1 },
	[6] = { 0, 0.6, 0.1 },
	[7] = { 0, 0.6, 0.1 },
	[8] = { 0, 0.6, 0.1 },
}

local FALLBACK_NAME = {
	[1] = "Hated",
	[2] = "Hostile",
	[3] = "Unfriendly",
	[4] = "Neutral",
	[5] = "Friendly",
	[6] = "Honored",
	[7] = "Revered",
	[8] = "Exalted",
}

-- Absolute vanilla thresholds. Time to exalted is shown only when the watched
-- bar uses this scale, so a faction with its own numbers is left off that line.
local RANK_MIN = {
	[1] = -42000,
	[2] = -6000,
	[3] = -3000,
	[4] = 0,
	[5] = 3000,
	[6] = 9000,
	[7] = 21000,
	[8] = 42000,
}
local EXALTED_AT = 42000
local GAIN_LIMIT = 200000

local function Secret(value)
	return issecretvalue and issecretvalue(value) and true or false
end

local function ExaltedRank()
	local cap = MAX_REPUTATION_REACTION
	if type(cap) == "number" and cap > 0 and not Secret(cap) then
		return cap
	end
	return 8
end

local function FormatNumber(value)
	local rounded = math.floor((tonumber(value) or 0) + 0.5)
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

local function FormatSigned(value)
	local rounded = math.floor((tonumber(value) or 0) + 0.5)
	if rounded < 0 then
		return "-" .. FormatNumber(-rounded)
	end
	return FormatNumber(rounded)
end

local function FormatPercent(current, span)
	local value = 0
	if span > 0 then
		value = current * 100 / span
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

function DiveBar.ReputationColor(standing)
	local index = math.floor(tonumber(standing) or 4)
	local colors = FACTION_BAR_COLORS
	local entry = type(colors) == "table" and colors[index] or nil
	if type(entry) == "table" then
		local r = tonumber(entry.r or entry[1])
		local g = tonumber(entry.g or entry[2])
		local b = tonumber(entry.b or entry[3])
		if r and g and b then
			return { r, g, b }
		end
	end
	return FALLBACK_COLOR[index] or FALLBACK_COLOR[4]
end

-- The badge mark is a thin line on a dark chip. Full strength on the strongest
-- channel keeps the standing's hue and still reads as brightly as the XP mark.
function DiveBar.RepMarkColor(color)
	local r = type(color) == "table" and tonumber(color[1]) or 0
	local g = type(color) == "table" and tonumber(color[2]) or 0
	local b = type(color) == "table" and tonumber(color[3]) or 0
	local peak = math.max(r, g, b, 0.001)
	return { r / peak, g / peak, b / peak }
end

function DiveBar.ReputationStanding(standing)
	local index = math.floor(tonumber(standing) or 0)
	local label = _G["FACTION_STANDING_LABEL" .. index]
	if type(label) == "string" and label ~= "" and not Secret(label) then
		return label
	end
	return FALLBACK_NAME[index]
end

-- fill, earned, span, remain, capped. A missing bracket (exalted on some
-- clients) is a full bar with nothing left to gain.
function DiveBar.RepFill(min, max, value)
	if type(value) ~= "number" then
		value = 0
	end
	if type(min) ~= "number" or type(max) ~= "number" or max <= min then
		return 1, 0, 0, 0, true
	end
	local earned = value - min
	local span = max - min
	if earned < 0 then
		earned = 0
	elseif earned > span then
		earned = span
	end
	return earned / span, earned, span, span - earned, false
end

function DiveBar.RepToExalted(standing, min, value)
	standing = tonumber(standing)
	value = tonumber(value)
	min = tonumber(min)
	if not standing or not value or standing >= ExaltedRank() then
		return nil
	end
	if RANK_MIN[standing] == nil or min ~= RANK_MIN[standing] then
		return nil
	end
	local left = EXALTED_AT - value
	if left < 0 then
		left = 0
	end
	return left
end

-- Gains are the change in the watched bar. A new faction starts over, because
-- the previous rate does not belong to it. A rank that restarts its numbers
-- still counts the reputation that crossed the line.
function DiveBar.StepRepSession(state, faction, standing, min, max, value, now)
	if type(state) ~= "table" or type(faction) ~= "string" or faction == "" then
		return 0
	end
	if type(value) ~= "number" or type(now) ~= "number" then
		return 0
	end
	if state.start == nil or state.faction ~= faction then
		state.start = now
		state.gained = 0
		state.faction = faction
		state.standing = standing
		state.min = min
		state.max = max
		state.value = value
		return 0
	end
	local gain = value - (state.value or value)
	local standingUp = type(standing) == "number" and type(state.standing) == "number" and standing > state.standing
	local standingDown = type(standing) == "number" and type(state.standing) == "number" and standing < state.standing
	if standingUp and gain < 0 and type(state.max) == "number" and type(min) == "number" then
		local left = state.max - (state.value or state.max)
		if left < 0 then
			left = 0
		end
		local into = value - min
		if into < 0 then
			into = 0
		end
		gain = left + into
	elseif standingDown and gain > 0 and type(max) == "number" and type(state.min) == "number" then
		local lost = (state.value or state.min) - state.min
		if lost < 0 then
			lost = 0
		end
		local back = max - value
		if back < 0 then
			back = 0
		end
		gain = -(lost + back)
	end
	if gain > GAIN_LIMIT or gain < -GAIN_LIMIT then
		gain = 0
	end
	state.gained = (state.gained or 0) + gain
	state.standing = standing
	state.min = min
	state.max = max
	state.value = value
	return gain
end

function DiveBar.RepSessionSummary(state, now, remain, exaltedRemain)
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
	-- The first minute counts as a full minute, matching the experience rate.
	summary.rate = summary.gained * 3600 / math.max(elapsed, 60)
	if summary.rate > 0 and remain ~= nil and remain > 0 then
		summary.toNext = remain * 3600 / summary.rate
	end
	if summary.rate > 0 and exaltedRemain ~= nil and exaltedRemain > 0 then
		summary.toExalted = exaltedRemain * 3600 / summary.rate
	end
	return summary
end

function DiveBar.RepTooltipLines(info)
	info = info or {}
	local lines = {}
	local name = info.name
	if type(name) ~= "string" or name == "" then
		name = "Reputation"
	end
	lines[#lines + 1] = Line(name, GOLD)
	if type(info.standingName) == "string" and info.standingName ~= "" then
		lines[#lines + 1] = Line(info.standingName, info.color or FALLBACK_COLOR[4])
	end
	local earned = info.earned
	local span = info.span
	if type(earned) == "number" and type(span) == "number" and span > 0 then
		lines[#lines + 1] = Pair(
			string.format("%s / %s", FormatNumber(earned), FormatNumber(span)),
			FormatPercent(earned, span),
			WHITE,
			GOLD
		)
		local remain = tonumber(info.remain) or (span - earned)
		if remain < 0 then
			remain = 0
		end
		if remain > 0 then
			local label = info.exalted and "Remaining to cap" or "Remaining"
			lines[#lines + 1] = Pair(label, FormatNumber(remain), GOLD, WHITE)
		end
	end
	local session = info.session
	if session then
		lines[#lines + 1] = Blank()
		lines[#lines + 1] = Line("Session", GOLD)
		local gained = session.gained or 0
		local elapsed = session.elapsed or 0
		local fresh = gained == 0 and elapsed < 60
		if fresh then
			lines[#lines + 1] = Line("No reputation yet", WHITE)
		else
			local summary = string.format("%s reputation", FormatSigned(gained))
			if elapsed >= 60 then
				summary = string.format("%s in %s", summary, FormatDuration(elapsed))
			end
			lines[#lines + 1] = Pair("Gained", summary, GOLD, WHITE)
			if session.rate and session.rate ~= 0 then
				lines[#lines + 1] = Pair("Reputation per hour", FormatSigned(session.rate), GOLD, WHITE)
			end
			if session.toNext then
				local when = info.exalted and "Time to cap" or "Time to next"
				lines[#lines + 1] = Pair(when, FormatDuration(session.toNext), GOLD, WHITE)
			end
			-- Revered's next rank is exalted, so that line would repeat Time to next.
			local beforeExalted = (tonumber(info.standing) or 0) < ExaltedRank() - 1
			if session.toExalted and beforeExalted then
				lines[#lines + 1] = Pair("Time to exalted", FormatDuration(session.toExalted), GOLD, WHITE)
			end
		end
	end
	if #lines > 0 then
		lines[#lines + 1] = Blank()
		local hint = DiveBar.SESSION_RESET_HINT or "|cffffd200Shift-click|r to reset experience and reputation sessions"
		lines[#lines + 1] = Line(hint, HINT)
	end
	return lines
end

local function ReadWatched()
	if type(GetWatchedFactionInfo) == "function" then
		local ok, name, standing, min, max, value = pcall(GetWatchedFactionInfo)
		if ok then
			return name, standing, min, max, value
		end
	end
	if C_Reputation and type(C_Reputation.GetWatchedFactionData) == "function" then
		local ok, data = pcall(C_Reputation.GetWatchedFactionData)
		if ok and type(data) == "table" then
			return data.name, data.reaction, data.currentReactionThreshold, data.nextReactionThreshold, data.currentStanding
		end
	end
	return nil
end

function DiveBar:RepBadgeText()
	local profile = self.profile
	local session = self.repSession
	if not profile or profile.xpLevelTime == "off" or type(session) ~= "table" then
		return nil
	end
	local remain = session.remain
	if type(remain) ~= "number" or remain <= 0 or type(GetTime) ~= "function" then
		return nil
	end
	local summary = self.RepSessionSummary(session, GetTime(), remain, nil)
	if not summary or not summary.toNext then
		return self.NO_RATE_TEXT or self.NO_RATE_FALLBACK or "--"
	end
	if not self.FormatLevelTime then
		return nil
	end
	return self.FormatLevelTime(summary.toNext, profile.xpBadgeFormat)
end

function DiveBar:TrackRepSession(faction, standing, min, max, value, remain, exalted)
	if type(GetTime) ~= "function" then
		return
	end
	if type(self.repSession) ~= "table" then
		self.repSession = {}
	end
	self.StepRepSession(self.repSession, faction, standing, min, max, value, GetTime())
	self.repSession.remain = remain
	self.repSession.exalted = exalted and true or false
	if self.WatchXPBadge then
		self:WatchXPBadge()
	end
end

function DiveBar:RepTooltipInfo()
	local info = {}
	local name, standing, min, max, value = ReadWatched()
	if Secret(name) or Secret(standing) or Secret(min) or Secret(max) or Secret(value) then
		return info
	end
	if type(name) ~= "string" or name == "" then
		return info
	end
	standing = tonumber(standing)
	min = tonumber(min)
	max = tonumber(max)
	value = tonumber(value) or min or 0
	local _, earned, span, remain, capped = self.RepFill(min, max, value)
	local exalted = standing ~= nil and standing >= ExaltedRank()
	info.name = name
	info.standing = standing
	info.standingName = self.ReputationStanding(standing)
	info.color = self.ReputationColor(standing)
	info.earned = earned
	info.span = span
	info.remain = remain
	info.capped = capped
	info.exalted = exalted
	local showRate = not self.profile or self.profile.showRepRate ~= false
	local done = capped or remain <= 0
	if showRate and type(GetTime) == "function" then
		local summary
		if self.repSession then
			local toExalted = (not exalted) and self.RepToExalted(standing, min, value) or nil
			summary = self.RepSessionSummary(self.repSession, GetTime(), done and nil or remain, toExalted)
		end
		if summary and (not done or (summary.gained or 0) ~= 0) then
			info.session = summary
		elseif not done then
			info.session = summary or { elapsed = 0, gained = 0, rate = 0 }
		end
	end
	return info
end

function DiveBar:ReadRep()
	local name, standing, min, max, value = ReadWatched()
	if Secret(name) or Secret(standing) or Secret(min) or Secret(max) or Secret(value) then
		self:RefreshRepTooltip()
		return
	end
	if type(name) ~= "string" or name == "" then
		self.rep = nil
		self:RefreshRepTooltip()
		return
	end
	standing = tonumber(standing)
	min = tonumber(min)
	max = tonumber(max)
	value = tonumber(value) or min or 0
	local fill, _, _, remain, capped = self.RepFill(min, max, value)
	local exalted = standing ~= nil and standing >= ExaltedRank()
	self:TrackRepSession(name, standing, min, max, value, remain, exalted)
	self.rep = {
		value = fill,
		standing = standing or 4,
	}
	if capped then
		self.rep.value = 1
	end
	self:RefreshRepTooltip()
end

function DiveBar:ShowRepTooltip(row)
	if not row or not row.IsShown or not row:IsShown() then
		if row then
			self:HideXPTooltip(row)
		end
		return
	end
	if self.profile and not self.profile.rep then
		self:HideXPTooltip(row)
		return
	end
	if self.InCombat and self:InCombat() then
		self:HideXPTooltip(row)
		return
	end
	if not self.FillGameTooltip then
		return
	end
	self:FillGameTooltip(row, self.RepTooltipLines(self:RepTooltipInfo()))
end

function DiveBar:RefreshRepTooltip()
	local row = self.bar and self.bar.rep
	if not row or not row.tipBound or not row:IsShown() then
		return
	end
	if not self:TooltipOwned(row) then
		return
	end
	self:ShowRepTooltip(row)
end

function DiveBar:SyncRepTooltip()
	local row = self.bar and self.bar.rep
	if not row or not row.tipBound then
		return
	end
	if not row:IsShown() then
		row.repHover = false
		self:HideXPTooltip(row)
		return
	end
	if row.repHover then
		self:ShowRepTooltip(row)
	end
end

function DiveBar:PollRepTooltip()
	if self.keepXPTooltip then
		return
	end
	local row = self.bar and self.bar.rep
	if not row or not row.tipBound or row.repMotion then
		return
	end
	local over = row:IsShown() and (self:CursorOver(row) or self:CursorOver(row.badge))
	if self:InCombat() then
		row.repHover = over and true or false
		self:HideXPTooltip(row)
		return
	end
	if over then
		row.repHover = true
		if not self:TooltipOwned(row) then
			self:ShowRepTooltip(row)
		end
		return
	end
	if row.repHover or self:TooltipOwned(row) then
		row.repHover = false
		self:HideXPTooltip(row)
	end
end

function DiveBar:BindRepTooltip(bar)
	local row = bar and bar.rep
	if not row or row.tipBound then
		return
	end
	row.tipBound = true
	row.tipHost = bar
	row:SetScript("OnHide", function(self)
		if DiveBar.keepXPTooltip then
			return
		end
		self.repHover = false
		DiveBar:HideXPTooltip(self)
	end)
	local function StillOver()
		return DiveBar:CursorOver(row) or DiveBar:CursorOver(row.badge)
	end
	local function ShowTip()
		row.repHover = true
		DiveBar:ShowRepTooltip(row)
	end
	local function HideTip()
		if DiveBar.keepXPTooltip or StillOver() then
			return
		end
		row.repHover = false
		DiveBar:HideXPTooltip(row)
	end
	if row.SetMouseClickEnabled and row.SetMouseMotionEnabled and type(CreateFrame) == "function" then
		local hover = CreateFrame("Frame", nil, row)
		hover:SetAllPoints(row)
		row.hover = hover
		row.repMotion = true
		if hover.SetFrameLevel and row.GetFrameLevel then
			hover:SetFrameLevel((row:GetFrameLevel() or 0) + 5)
		end
		if self.BindExperienceClick then
			self:BindExperienceClick(hover)
		end
		hover:SetScript("OnEnter", ShowTip)
		hover:SetScript("OnLeave", HideTip)
	elseif not self.xpWatch and type(CreateFrame) == "function" then
		local watch = CreateFrame("Frame")
		self.xpWatch = watch
		watch:SetScript("OnUpdate", function()
			DiveBar:PollXPTooltip()
			DiveBar:PollRepTooltip()
		end)
	end
	if row.badge then
		if self.BindExperienceClick then
			self:BindExperienceClick(row.badge)
		end
		row.badge:SetScript("OnEnter", ShowTip)
		row.badge:SetScript("OnLeave", HideTip)
	end
end
