-- Flight paths on the timer row: where you're headed, and how long is left.
-- The game doesn't report a duration. On WoW Forever the hop lengths give one,
-- and Frequent Flier (20% faster) is applied up front. Landing corrects it.
-- A route with no time counts up once, and that flight is remembered.

DiveBar = DiveBar or {}

local TAXI_SPEED = 30
local OVERHEAD = 3
local PERK_ID = 1225490
local PERK_RATE = 1 / 1.2

local function Now()
	return GetTime and GetTime() or 0
end

local function NowUnix()
	if type(time) == "function" then
		return time()
	end
	return 0
end

local function PerkRate()
	local known = false
	if type(IsPlayerSpell) == "function" then
		local ok, value = pcall(IsPlayerSpell, PERK_ID)
		known = ok and value and true or false
	end
	if not known and type(IsSpellKnown) == "function" then
		local ok, value = pcall(IsSpellKnown, PERK_ID)
		known = ok and value and true or false
	end
	if not known and C_UnitAuras and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, PERK_ID)
		known = ok and aura and true or false
	end
	if known then
		return PERK_RATE
	end
	return 1
end

local function PlaceName(name)
	if type(name) ~= "string" or name == "" then
		return "Flying"
	end
	local place = name:match("^(.-),%s")
	if place and place ~= "" then
		return place
	end
	return name
end

local function RouteKey(fromID, toID)
	if not fromID or not toID then
		return nil
	end
	return tostring(fromID) .. ">" .. tostring(toID)
end

local function Blend(old, new, keepOld)
	old = tonumber(old)
	if not old or old <= 0 then
		return new
	end
	return old * keepOld + new * (1 - keepOld)
end

function DiveBar:IsForever()
	if self.foreverClient ~= nil then
		return self.foreverClient
	end
	local forever = false
	if WOW_PROJECT_CAMELOT and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT then
		forever = true
	else
		local version = GetBuildInfo and GetBuildInfo()
		forever = type(version) == "string" and version:match("^1%.60") ~= nil
	end
	self.foreverClient = forever and true or false
	return self.foreverClient
end

-- Yards at the base taxi speed, before the perk. Nil off WoW Forever.
local function HopSeconds(fromID, toID)
	if not fromID or not toID or not DiveBar:IsForever() then
		return nil
	end
	local paths = DiveBar.FLIGHT_PATHS
	local hop = paths and paths[fromID] and paths[fromID][toID]
	if hop == nil then
		return nil
	end
	local yards, extra
	if type(hop) == "table" then
		yards, extra = hop[1], hop[2]
	else
		yards = hop
	end
	yards = tonumber(yards)
	if not yards or yards <= 0 then
		return nil
	end
	return yards / TAXI_SPEED + (tonumber(extra) or 0) / 1000
end

function DiveBar:FlightRoot()
	self:EnsureDB()
	if type(self.db.flight) ~= "table" then
		self.db.flight = {}
	end
	return self.db.flight
end

function DiveBar:FlightChar()
	local root = self:FlightRoot()
	if type(root.chars) ~= "table" then
		root.chars = {}
	end
	local key = self.CharKey and self:CharKey() or nil
	if not key then
		key = "*"
	end
	local char = root.chars[key]
	if type(char) ~= "table" then
		char = {}
		root.chars[key] = char
	end
	if type(char.times) ~= "table" then
		char.times = {}
	end
	return char
end

-- Saved times are at base speed, so taking or dropping Frequent Flier rescales them.
local function StoredSeconds(char, key, rate)
	local base = key and tonumber(char.times[key])
	if not base or base <= 0 then
		return nil
	end
	return base * rate
end

function DiveBar:OnTaxi()
	if type(UnitOnTaxi) ~= "function" then
		return false
	end
	local ok, value = pcall(UnitOnTaxi, "player")
	if not ok or (issecretvalue and issecretvalue(value)) then
		return false
	end
	return value and true or false
end

function DiveBar:PlayerSpeed()
	if type(GetUnitSpeed) ~= "function" then
		return nil
	end
	local ok, speed = pcall(GetUnitSpeed, "player")
	if not ok or type(speed) ~= "number" or (issecretvalue and issecretvalue(speed)) then
		return nil
	end
	return speed
end

function DiveBar:Later(seconds, fn)
	if C_Timer and type(C_Timer.After) == "function" then
		C_Timer.After(seconds, fn)
	else
		fn()
	end
end

local function NodeIDs()
	local ids = {}
	local mapID
	if type(GetTaxiMapID) == "function" then
		local ok, value = pcall(GetTaxiMapID)
		if ok then
			mapID = value
		end
	end
	if mapID and C_TaxiMap and type(C_TaxiMap.GetAllTaxiNodes) == "function" then
		local ok, list = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
		if ok and type(list) == "table" then
			for _, node in pairs(list) do
				if type(node) == "table" and node.slotIndex and node.nodeID then
					ids[node.slotIndex] = node.nodeID
				end
			end
		end
	end
	return ids
end

local function SlotID(slot, ids)
	if ids and ids[slot] then
		return ids[slot]
	end
	if type(TaxiNodeName) ~= "function" then
		return nil
	end
	local ok, name = pcall(TaxiNodeName, slot)
	local nodes = DiveBar.FLIGHT_NODES
	if ok and type(name) == "string" and nodes then
		return nodes[name]
	end
end

local function SlotTitle(slot)
	if type(TaxiNodeName) ~= "function" then
		return nil
	end
	local ok, name = pcall(TaxiNodeName, slot)
	if ok and type(name) == "string" and name ~= "" then
		return name
	end
end

local function MapDistance(a, b)
	if type(TaxiNodePosition) ~= "function" then
		return nil
	end
	local ok, ax, ay = pcall(TaxiNodePosition, a)
	if not ok then
		return nil
	end
	local okB, bx, by = pcall(TaxiNodePosition, b)
	if not okB or type(ax) ~= "number" or type(ay) ~= "number" or type(bx) ~= "number" or type(by) ~= "number" then
		return nil
	end
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

function DiveBar:ReadFlightPick(slot)
	slot = tonumber(slot)
	if not slot or type(NumTaxiNodes) ~= "function" or type(TaxiNodeGetType) ~= "function" then
		return
	end
	local countOk, count = pcall(NumTaxiNodes)
	if not countOk or type(count) ~= "number" or count < 1 then
		return
	end
	local fromSlot
	for i = 1, count do
		local ok, kind = pcall(TaxiNodeGetType, i)
		if ok and kind == "CURRENT" then
			fromSlot = i
			break
		end
	end
	if not fromSlot or fromSlot == slot then
		return
	end
	local ids = NodeIDs()
	local hops = {}
	local routes
	if type(GetNumRoutes) == "function" then
		local ok, n = pcall(GetNumRoutes, slot)
		if ok and type(n) == "number" and n > 0 then
			routes = n
		end
	end
	if routes and type(TaxiGetNodeSlot) == "function" then
		for r = 1, routes do
			local okA, a = pcall(TaxiGetNodeSlot, slot, r, true)
			local okB, b = pcall(TaxiGetNodeSlot, slot, r, false)
			a, b = tonumber(a), tonumber(b)
			if okA and okB and a and b then
				hops[#hops + 1] = {
					from = SlotID(a, ids),
					to = SlotID(b, ids),
					label = PlaceName(SlotTitle(b)),
					dist = MapDistance(a, b),
				}
			end
		end
	end
	if #hops == 0 then
		hops[1] = {
			from = SlotID(fromSlot, ids),
			to = SlotID(slot, ids),
			label = PlaceName(SlotTitle(slot)),
			dist = MapDistance(fromSlot, slot),
		}
	end
	local weights = {}
	local sum = 0
	local fromPath = true
	for i = 1, #hops do
		local seconds = HopSeconds(hops[i].from, hops[i].to)
		if not seconds then
			fromPath = false
			break
		end
		weights[i] = seconds
		sum = sum + seconds
	end
	if not fromPath then
		sum = 0
		for i = 1, #hops do
			local dist = hops[i].dist or 1
			if dist <= 0 then
				dist = 1
			end
			weights[i] = dist
			sum = sum + dist
		end
	end
	local acc = 0
	for i = 1, #hops do
		acc = acc + (weights[i] or 0)
		hops[i].at = sum > 0 and (acc / sum) or 1
	end
	self.flightPick = {
		fromID = SlotID(fromSlot, ids),
		toID = SlotID(slot, ids),
		label = PlaceName(SlotTitle(slot)),
		hops = hops,
		dist = MapDistance(fromSlot, slot),
		picked = Now(),
	}
end

-- Seconds to show, how we got them, and the base-speed path time (for the correction).
function DiveBar:EstimateFlight(pick)
	local char = self:FlightChar()
	local rate = PerkRate()
	local bias = tonumber(char.bias) or 1
	if bias <= 0 then
		bias = 1
	end
	local known = StoredSeconds(char, RouteKey(pick.fromID, pick.toID), rate)
	if known then
		return known, "known", nil
	end
	local hops = pick.hops or {}
	local raw, covered = 0, #hops > 0
	for i = 1, #hops do
		local seconds = HopSeconds(hops[i].from, hops[i].to)
		if not seconds then
			covered = false
			break
		end
		raw = raw + seconds
	end
	if covered then
		raw = raw + OVERHEAD
		return raw * rate * bias, "path", raw
	end
	if #hops > 1 then
		local sum, complete = 0, true
		for i = 1, #hops do
			local hop = hops[i]
			local hopTime = StoredSeconds(char, RouteKey(hop.from, hop.to), rate)
			if not hopTime then
				complete = false
				break
			end
			sum = sum + hopTime
		end
		if complete and sum > 0 then
			return sum, "hops", nil
		end
	end
	local pace = tonumber(char.pace)
	if pace and pace > 0 and pick.dist and pick.dist > 0 then
		return pick.dist * pace * rate, "pace", nil
	end
	return nil, "none", nil
end

function DiveBar:WritePending()
	local flight = self.flight
	local root = self:FlightRoot()
	if not flight then
		root.pending = nil
		return
	end
	local hops
	if type(flight.hops) == "table" then
		hops = {}
		for i = 1, #flight.hops do
			local hop = flight.hops[i]
			hops[i] = { label = hop.label, at = hop.at }
		end
	end
	root.pending = {
		label = flight.label,
		fromID = flight.fromID,
		toID = flight.toID,
		dist = flight.dist,
		duration = flight.duration,
		kind = flight.kind,
		raw = flight.raw,
		about = flight.about and true or false,
		trusted = flight.trusted and true or false,
		noKeep = flight.noKeep and true or false,
		started = flight.started,
		hops = hops,
	}
end

-- "ok" resumed, "wait" if the taxi flag may not be ready, "drop" if it can't be.
function DiveBar:ApplyPending(pending)
	if type(pending) ~= "table" then
		return "drop"
	end
	if not self:OnTaxi() then
		return "wait"
	end
	local started = tonumber(pending.started) or NowUnix()
	local elapsed = NowUnix() - started
	if elapsed < 0 then
		elapsed = 0
	end
	local duration = tonumber(pending.duration)
	if elapsed > 1800 or (duration and elapsed > duration + 180) then
		return "drop"
	end
	self.flight = {
		label = type(pending.label) == "string" and pending.label or "Flying",
		fromID = pending.fromID,
		toID = pending.toID,
		dist = tonumber(pending.dist),
		duration = duration,
		kind = pending.kind,
		raw = tonumber(pending.raw),
		about = pending.about and true or false,
		trusted = pending.trusted and true or false,
		noKeep = pending.noKeep and true or false,
		hops = pending.hops,
		start = Now() - elapsed,
		started = started,
	}
	if self.RequestTick then
		self:RequestTick()
	end
	if self.Refresh then
		self:Refresh()
	end
	return "ok"
end

function DiveBar:BeginFlight()
	if self.flight or not self:OnTaxi() then
		return
	end
	local pick = self.flightPick
	local fresh = pick and (Now() - (pick.picked or 0)) < 60
	local flight
	if fresh then
		local seconds, kind, raw = self:EstimateFlight(pick)
		flight = {
			label = pick.label or "Flying",
			fromID = pick.fromID,
			toID = pick.toID,
			hops = pick.hops,
			dist = pick.dist,
			duration = seconds,
			kind = kind,
			raw = raw,
			about = kind == "pace",
			trusted = kind == "known",
		}
	else
		flight = { label = "Flying", kind = "none" }
	end
	flight.start = Now()
	flight.started = NowUnix()
	self.flight = flight
	self.flightPick = nil
	self:WritePending()
	if self.RequestTick then
		self:RequestTick()
	end
	if self.Refresh then
		self:Refresh()
	end
end

function DiveBar:ResumeFlight()
	if self.flight then
		return
	end
	local pending = self:FlightRoot().pending
	if type(pending) ~= "table" then
		if self:OnTaxi() then
			self:BeginFlight()
		end
		return
	end
	local result = self:ApplyPending(pending)
	if result == "ok" then
		return
	end
	if result == "wait" then
		if self.flightResumeWait then
			return
		end
		self.flightResumeWait = true
		self:Later(1, function()
			DiveBar.flightResumeWait = nil
			if DiveBar.flight then
				return
			end
			local again = DiveBar:FlightRoot().pending
			if type(again) ~= "table" then
				if DiveBar:OnTaxi() then
					DiveBar:BeginFlight()
				end
				return
			end
			if DiveBar:ApplyPending(again) ~= "ok" then
				DiveBar:FlightRoot().pending = nil
				if DiveBar:OnTaxi() then
					DiveBar:BeginFlight()
				end
			end
		end)
		return
	end
	self:FlightRoot().pending = nil
	if self:OnTaxi() then
		self:BeginFlight()
	end
end

function DiveBar:RememberFlight(flight)
	local measured = Now() - (flight.start or 0)
	if flight.noKeep or measured < 5 or measured > 1800 then
		return
	end
	if not flight.fromID or not flight.toID then
		return
	end
	local duration = tonumber(flight.duration)
	-- A shorter landing is a stop or a drop. A longer one means the saved time was short.
	local replace = false
	if flight.trusted and duration and duration > 0 then
		if measured < duration * 0.7 then
			return
		end
		if measured > duration * 1.4 then
			replace = true
		end
	end
	local char = self:FlightChar()
	local rate = PerkRate()
	if rate <= 0 then
		rate = 1
	end
	local base = measured / rate
	local key = RouteKey(flight.fromID, flight.toID)
	if key then
		char.times[key] = replace and base or Blend(char.times[key], base, 0.5)
	end
	if flight.raw and flight.raw > 0 and flight.kind == "path" then
		local scale = measured / (flight.raw * rate)
		if scale > 0.5 and scale < 1.5 then
			char.bias = Blend(char.bias, scale, 0.8)
		end
	end
	if flight.dist and flight.dist > 0.02 then
		char.pace = Blend(char.pace, base / flight.dist, 0.8)
	end
end

function DiveBar:EndFlight()
	local flight = self.flight
	if not flight then
		return
	end
	self.flight = nil
	self:FlightRoot().pending = nil
	self:RememberFlight(flight)
	if self.Refresh then
		self:Refresh()
	end
end

-- Still at taxi speed: not landed, even if UnitOnTaxi hasn't caught up.
-- Slow again after having been fast: landed, even if UnitOnTaxi sticks.
function DiveBar:FlightLanded()
	local flight = self.flight
	if not flight then
		return false
	end
	if Now() - (flight.start or 0) < 2 then
		return false
	end
	local speed = self:PlayerSpeed()
	if speed and speed >= 22 then
		flight.fast = true
	end
	-- Still moving at taxi speed. UnitOnTaxi can lie either way for a moment.
	if flight.fast and speed and speed >= 18 then
		flight.offSince = nil
		return false
	end
	if flight.fast and speed and speed < 18 then
		return true
	end
	if self:OnTaxi() then
		flight.offSince = nil
		return false
	end
	if not flight.offSince then
		flight.offSince = Now()
	end
	return Now() - flight.offSince > 0.4
end

function DiveBar:PollFlight()
	if not self:FlightLanded() then
		return false
	end
	self:EndFlight()
	return true
end

function DiveBar:RetargetFlight()
	local flight = self.flight
	if not flight then
		return
	end
	local hops = flight.hops
	local duration = tonumber(flight.duration)
	local elapsed = Now() - (flight.start or 0)
	if type(hops) == "table" and duration and duration > 0 and #hops > 1 then
		for i = 1, #hops - 1 do
			local at = tonumber(hops[i].at) or 1
			local when = at * duration
			if when > elapsed + 0.75 then
				flight.label = hops[i].label or flight.label
				flight.duration = when
				flight.about = false
				flight.trusted = false
				flight.noKeep = true
				flight.kind = "stop"
				self:WritePending()
				if self.Refresh then
					self:Refresh()
				end
				return
			end
		end
	end
	flight.noKeep = true
	self:WritePending()
end

function DiveBar:OnFlightControl(gained)
	if gained then
		self:Later(0.5, function()
			if DiveBar.flight and DiveBar:FlightLanded() then
				DiveBar:EndFlight()
			end
		end)
		return
	end
	self:Later(0.5, function()
		if DiveBar:OnTaxi() then
			DiveBar:BeginFlight()
			return
		end
		DiveBar:Later(1, function()
			if DiveBar:OnTaxi() then
				DiveBar:BeginFlight()
			end
		end)
	end)
end

function DiveBar:FlightMirror()
	local flight = self.flight
	if not flight then
		return nil
	end
	local elapsed = Now() - (flight.start or 0)
	if elapsed < 0 then
		elapsed = 0
	end
	local duration = tonumber(flight.duration)
	local value, maxValue, up, over = elapsed, 0, true, false
	if duration and duration > 0 then
		if elapsed <= duration then
			value = duration - elapsed
			maxValue = duration
			up = false
		else
			value = elapsed - duration
			over = true
		end
	end
	return {
		name = "FLIGHT",
		label = flight.label or "Flying",
		value = value,
		max = maxValue,
		about = flight.about and not over and true or false,
		up = up,
		over = over,
		flight = true,
	}
end

if type(hooksecurefunc) == "function" then
	if type(TakeTaxiNode) == "function" then
		hooksecurefunc("TakeTaxiNode", function(slot)
			DiveBar:ReadFlightPick(slot)
		end)
	end
	if type(TaxiRequestEarlyLanding) == "function" then
		hooksecurefunc("TaxiRequestEarlyLanding", function()
			DiveBar:RetargetFlight()
		end)
	end
end

local watch = CreateFrame("Frame")
watch:RegisterEvent("PLAYER_CONTROL_LOST")
watch:RegisterEvent("PLAYER_CONTROL_GAINED")
watch:SetScript("OnEvent", function(_, event)
	DiveBar:OnFlightControl(event == "PLAYER_CONTROL_GAINED")
end)
