--!strict
--!native
--[[
	AdvancedPathfinding.Movement.ThreatMap
	Dynamic space-time threat evaluator for Boss PvP & tactical AI:
	  - Supports Circle, Box (OBB), Ring (hollow donut), Nova (pillar-shadow safe cones),
	    and moving/rotating/expanding threats (Velocity, AngularSpeed, ExpandSpeed).
	  - Integrates with Space-Time A* via QueryOptions.DynamicCostFn(node, edge, arrivalTime).
	  - Provides SpatialHash-pruned FindSafestNode + sub-cell RefineSafePosition.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)
local SpatialHash = require(Root.DataStructures.SpatialHash)

type NavNode = Types.NavNode
type NavEdge = Types.NavEdge

export type CoverBox = {
	CX: number,
	CZ: number,
	HX: number,
	HZ: number,
}

export type ThreatMotionOptions = {
	StartsAt: number?,
	Continuous: boolean?,
	Velocity: Vector3?,
	AngularSpeed: number?,
	ExpandSpeed: number?,
	PivotTime: number?,
}

export type ThreatShape = {
	Id: string,
	Kind: "Circle" | "Box" | "Ring" | "Nova",
	Position: Vector3,
	Radius: number,
	InnerRadius: number,
	OuterRadius: number,
	CFrame: CFrame,
	HalfSize: Vector3,
	Penalty: number,
	Padding: number,
	Soft: boolean,
	StartsAt: number,
	ExpiresAt: number,
	Continuous: boolean,
	Velocity: Vector3,
	AngularSpeed: number,
	ExpandSpeed: number,
	PivotTime: number,
	CoverBoxes: { CoverBox }?,
}

export type SafestNodeOptions = {
	MinChaserDist: number?,
	IdealMinDist: number?,
	IdealMaxDist: number?,
	ForwardConeWeight: number?,
	ClearanceWeight: number?,
	DistanceWeight: number?,
	RequireThreatFree: boolean?,
	MoveSpeed: number?,
	ArenaCenter: Vector3?,
	ArenaSoftRadius: number?,
	CurrentGoal: Vector3?,
	WallPenaltyThreshold: number?,
	PreferGroundY: number?,
	ElevationPenalty: number?,
}

local ThreatMap = {}
ThreatMap.__index = ThreatMap

function ThreatMap.new()
	local self = setmetatable({
		Threats = {} :: { [string]: ThreatShape },
		_list = {} :: { ThreatShape },
		Version = 0,
		_cachedGraph = nil :: any,
		_cachedGraphVersion = -1,
		_nodeHash = nil :: any,
		_queryBuf = {} :: { any },
	}, ThreatMap)
	return self
end

function ThreatMap:_rebuildList()
	local list = self._list
	table.clear(list)
	for _, t in pairs(self.Threats) do
		table.insert(list, t)
	end
	self.Version += 1
end

function ThreatMap:_ensureNodeHash(navGraph: any)
	if self._cachedGraph == navGraph and self._cachedGraphVersion == navGraph.Version and self._nodeHash ~= nil then
		return self._nodeHash
	end
	local hash = SpatialHash.new(16)
	for id, node in pairs(navGraph.Nodes) do
		hash:Insert(id, node.Position, 0)
	end
	self._cachedGraph = navGraph
	self._cachedGraphVersion = navGraph.Version
	self._nodeHash = hash
	return hash
end

function ThreatMap:AddCircle(
	id: string,
	position: Vector3,
	radius: number,
	penalty: number?,
	padding: number?,
	soft: boolean?,
	expiresAt: number?,
	motion: ThreatMotionOptions?
)
	local now = os.clock()
	self.Threats[id] = {
		Id = id,
		Kind = "Circle",
		Position = position,
		Radius = math.max(radius, 0.5),
		InnerRadius = 0,
		OuterRadius = 0,
		CFrame = CFrame.new(position),
		HalfSize = Vector3.zero,
		Penalty = penalty or 500,
		Padding = padding or 2.0,
		Soft = soft == true,
		StartsAt = (motion and motion.StartsAt) or 0,
		ExpiresAt = expiresAt or math.huge,
		Continuous = (motion and motion.Continuous) == true,
		Velocity = (motion and motion.Velocity) or Vector3.zero,
		AngularSpeed = (motion and motion.AngularSpeed) or 0,
		ExpandSpeed = (motion and motion.ExpandSpeed) or 0,
		PivotTime = (motion and motion.PivotTime) or now,
		CoverBoxes = nil,
	}
	self:_rebuildList()
end

function ThreatMap:AddRing(
	id: string,
	position: Vector3,
	innerRadius: number,
	outerRadius: number,
	penalty: number?,
	padding: number?,
	soft: boolean?,
	expiresAt: number?,
	motion: ThreatMotionOptions?
)
	local inner = math.max(innerRadius, 0)
	local outer = math.max(outerRadius, inner + 1.0)
	local now = os.clock()
	self.Threats[id] = {
		Id = id,
		Kind = "Ring",
		Position = position,
		Radius = outer,
		InnerRadius = inner,
		OuterRadius = outer,
		CFrame = CFrame.new(position),
		HalfSize = Vector3.zero,
		Penalty = penalty or 750,
		Padding = padding or 2.0,
		Soft = soft == true,
		StartsAt = (motion and motion.StartsAt) or 0,
		ExpiresAt = expiresAt or math.huge,
		Continuous = (motion and motion.Continuous) == true,
		Velocity = (motion and motion.Velocity) or Vector3.zero,
		AngularSpeed = (motion and motion.AngularSpeed) or 0,
		ExpandSpeed = (motion and motion.ExpandSpeed) or 0,
		PivotTime = (motion and motion.PivotTime) or now,
		CoverBoxes = nil,
	}
	self:_rebuildList()
end

function ThreatMap:AddBox(
	id: string,
	cframe: CFrame,
	size: Vector3,
	penalty: number?,
	padding: number?,
	soft: boolean?,
	expiresAt: number?,
	motion: ThreatMotionOptions?
)
	local now = os.clock()
	self.Threats[id] = {
		Id = id,
		Kind = "Box",
		Position = cframe.Position,
		Radius = 0,
		InnerRadius = 0,
		OuterRadius = 0,
		CFrame = cframe,
		HalfSize = size * 0.5,
		Penalty = penalty or 600,
		Padding = padding or 2.0,
		Soft = soft == true,
		StartsAt = (motion and motion.StartsAt) or 0,
		ExpiresAt = expiresAt or math.huge,
		Continuous = (motion and motion.Continuous) == true,
		Velocity = (motion and motion.Velocity) or Vector3.zero,
		AngularSpeed = (motion and motion.AngularSpeed) or 0,
		ExpandSpeed = (motion and motion.ExpandSpeed) or 0,
		PivotTime = (motion and motion.PivotTime) or now,
		CoverBoxes = nil,
	}
	self:_rebuildList()
end

function ThreatMap:AddSweepingBeam(
	id: string,
	pivot: Vector3,
	startYaw: number,
	length: number,
	width: number,
	angularSpeed: number,
	startsAt: number,
	expiresAt: number,
	penalty: number?,
	padding: number?
)
	local cf = CFrame.new(pivot) * CFrame.Angles(0, startYaw, 0) * CFrame.new(0, 0, -length * 0.5)
	self.Threats[id] = {
		Id = id,
		Kind = "Box",
		Position = pivot,
		Radius = 0,
		InnerRadius = 0,
		OuterRadius = 0,
		CFrame = cf,
		HalfSize = Vector3.new(width * 0.5, 1, length * 0.5),
		Penalty = penalty or 980,
		Padding = padding or 3.0,
		Soft = false,
		StartsAt = startsAt,
		ExpiresAt = expiresAt,
		Continuous = true,
		Velocity = Vector3.zero,
		AngularSpeed = angularSpeed,
		ExpandSpeed = 0,
		PivotTime = startsAt,
		CoverBoxes = nil,
	}
	self:_rebuildList()
end

function ThreatMap:AddNova(
	id: string,
	center: Vector3,
	maxRadius: number,
	coverObjects: { any },
	penalty: number?,
	padding: number?,
	soft: boolean?,
	expiresAt: number?
)
	local boxes: { CoverBox } = {}
	for _, obj in ipairs(coverObjects) do
		if typeof(obj) == "Instance" and obj:IsA("BasePart") then
			table.insert(boxes, {
				CX = obj.Position.X,
				CZ = obj.Position.Z,
				HX = obj.Size.X * 0.5,
				HZ = obj.Size.Z * 0.5,
			})
		elseif type(obj) == "table" then
			table.insert(boxes, obj :: CoverBox)
		end
	end
	self.Threats[id] = {
		Id = id,
		Kind = "Nova",
		Position = center,
		Radius = math.max(maxRadius, 10),
		InnerRadius = 0,
		OuterRadius = 0,
		CFrame = CFrame.new(center),
		HalfSize = Vector3.zero,
		Penalty = penalty or 1400,
		Padding = padding or 2.0,
		Soft = soft == true,
		StartsAt = 0,
		ExpiresAt = expiresAt or math.huge,
		Continuous = false,
		Velocity = Vector3.zero,
		AngularSpeed = 0,
		ExpandSpeed = 0,
		PivotTime = os.clock(),
		CoverBoxes = boxes,
	}
	self:_rebuildList()
end

function ThreatMap:Remove(id: string)
	if self.Threats[id] ~= nil then
		self.Threats[id] = nil
		self:_rebuildList()
	end
end

function ThreatMap:Clear()
	if next(self.Threats) ~= nil then
		table.clear(self.Threats)
		table.clear(self._list)
		self.Version += 1
	end
end

-- Computes exact signed distance to Nova cover shadows:
--   > 0  -> safely inside a pillar shadow cone by `margin` studs
--   < 0  -> exposed to Nova; `-margin` is approximate distance to nearest shadow cone
local function evalNovaMargin(t: ThreatShape, px: number, pz: number, pad: number): (boolean, number, number)
	local nx, nz = t.Position.X, t.Position.Z
	local dx = px - nx
	local dz = pz - nz
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist > t.Radius + pad then
		return true, dist - t.Radius, 0
	end

	local boxes = t.CoverBoxes
	if not boxes or #boxes == 0 then
		return false, -(t.Radius - dist), dist
	end

	local bestSafeMargin = -math.huge
	local minShadowGap = math.huge

	for i = 1, #boxes do
		local b = boxes[i]
		local tx = b.CX - nx
		local tz = b.CZ - nz
		local dP = math.sqrt(tx * tx + tz * tz)
		if dP > 0.1 then
			local ux = tx / dP
			local uz = tz / dP
			local perpHalf = math.abs(uz) * b.HX + math.abs(ux) * b.HZ
			local alongHalf = math.abs(ux) * b.HX + math.abs(uz) * b.HZ
			local safePerpHalf = math.max(perpHalf - pad, 0.4)
			local proj = dx * ux + dz * uz
			local perp = math.abs(-dx * uz + dz * ux)
			local shadowStart = dP + alongHalf + 0.8

			if proj > shadowStart then
				local coneHalf = safePerpHalf * (proj / dP)
				local margin = coneHalf - perp
				if margin >= 0 then
					if margin > bestSafeMargin then
						bestSafeMargin = margin
					end
				elseif (-margin) < minShadowGap then
					minShadowGap = -margin
				end
			else
				-- Distance toward shadow entrance behind this pillar
				local backDist = shadowStart - proj
				local latGap = math.max(perp - safePerpHalf, 0)
				local gap = math.sqrt(backDist * backDist + latGap * latGap) + 1.0
				if gap < minShadowGap then
					minShadowGap = gap
				end
			end
		end
	end

	if bestSafeMargin >= 0 then
		return true, bestSafeMargin, 0
	end
	return false, -minShadowGap, minShadowGap
end

local function evalShapeCostAt(t: ThreatShape, px: number, py: number, pz: number, extraPad: number, evalTime: number?): number
	if evalTime ~= nil and not t.Soft then
		if t.Continuous then
			if evalTime < t.StartsAt - 0.15 or evalTime > t.ExpiresAt + 0.05 then
				return 0
			end
		else
			if evalTime > t.ExpiresAt + 0.12 then
				return 0
			end
		end
	end

	local pad = t.Padding + extraPad
	local dt = 0
	if t.AngularSpeed ~= 0 or t.ExpandSpeed ~= 0 or t.Velocity ~= Vector3.zero then
		local tNow = evalTime or os.clock()
		dt = math.max(tNow - t.PivotTime, 0)
	end

	local kind = t.Kind
	if kind == "Circle" then
		local tp = t.Position
		local v = t.Velocity
		local dx = px - (tp.X + v.X * dt)
		local dz = pz - (tp.Z + v.Z * dt)
		local r = t.Radius + t.ExpandSpeed * dt + pad
		local dSq = dx * dx + dz * dz
		if dSq <= r * r then
			local norm = math.sqrt(dSq) / math.max(r, 0.01)
			return t.Penalty * (2.0 - norm)
		end
	elseif kind == "Ring" then
		local tp = t.Position
		local v = t.Velocity
		local exp = t.ExpandSpeed * dt
		local dx = px - (tp.X + v.X * dt)
		local dz = pz - (tp.Z + v.Z * dt)
		local d = math.sqrt(dx * dx + dz * dz)
		local inner = math.max(0, t.InnerRadius + exp - pad)
		local outer = t.OuterRadius + exp + pad
		if d >= inner and d <= outer then
			local mid = (inner + outer) * 0.5
			local halfW = math.max((outer - inner) * 0.5, 0.01)
			local norm = math.abs(d - mid) / halfW
			return t.Penalty * (2.0 - norm)
		end
	elseif kind == "Nova" then
		local safe, _, minShadowGap = evalNovaMargin(t, px, pz, pad)
		if safe then
			return 0
		end
		return t.Penalty * (1.0 + math.min(minShadowGap / 25, 1.5))
	else
		local qx, qz = px, pz
		if t.AngularSpeed ~= 0 then
			local pivot = t.Position
			local rx = px - pivot.X
			local rz = pz - pivot.Z
			local theta = -t.AngularSpeed * dt
			local cosT = math.cos(theta)
			local sinT = math.sin(theta)
			qx = pivot.X + rx * cosT + rz * sinT
			qz = pivot.Z - rx * sinT + rz * cosT
		elseif t.Velocity ~= Vector3.zero then
			local v = t.Velocity
			qx = px - v.X * dt
			qz = pz - v.Z * dt
		end

		local localP = t.CFrame:PointToObjectSpace(Vector3.new(qx, py, qz))
		local hs = t.HalfSize
		local hx = hs.X + pad
		local hz = hs.Z + pad
		local ax = math.abs(localP.X)
		local az = math.abs(localP.Z)
		if ax <= hx and az <= hz then
			local nx = ax / math.max(hx, 0.01)
			local nz = az / math.max(hz, 0.01)
			local norm = if nx > nz then nx else nz
			return t.Penalty * (2.0 - norm)
		end
	end
	return 0
end

local function measureSingleShapeMargin(t: ThreatShape, px: number, py: number, pz: number, evalTime: number?): number
	local dt = 0
	if t.AngularSpeed ~= 0 or t.ExpandSpeed ~= 0 or t.Velocity ~= Vector3.zero then
		local tNow = evalTime or os.clock()
		dt = math.max(tNow - t.PivotTime, 0)
	end

	local kind = t.Kind
	if kind == "Circle" then
		local v = t.Velocity
		local dx = px - (t.Position.X + v.X * dt)
		local dz = pz - (t.Position.Z + v.Z * dt)
		return math.sqrt(dx * dx + dz * dz) - (t.Radius + t.ExpandSpeed * dt)
	elseif kind == "Ring" then
		local v = t.Velocity
		local exp = t.ExpandSpeed * dt
		local dx = px - (t.Position.X + v.X * dt)
		local dz = pz - (t.Position.Z + v.Z * dt)
		local d = math.sqrt(dx * dx + dz * dz)
		local inner = t.InnerRadius + exp
		local outer = t.OuterRadius + exp
		if d < inner then
			return inner - d
		elseif d > outer then
			return d - outer
		else
			return -math.min(d - inner, outer - d)
		end
	elseif kind == "Nova" then
		local _, margin = evalNovaMargin(t, px, pz, 0)
		return margin
	else
		local qx, qz = px, pz
		if t.AngularSpeed ~= 0 then
			local pivot = t.Position
			local rx = px - pivot.X
			local rz = pz - pivot.Z
			local theta = -t.AngularSpeed * dt
			local cosT = math.cos(theta)
			local sinT = math.sin(theta)
			qx = pivot.X + rx * cosT + rz * sinT
			qz = pivot.Z - rx * sinT + rz * cosT
		elseif t.Velocity ~= Vector3.zero then
			local v = t.Velocity
			qx = px - v.X * dt
			qz = pz - v.Z * dt
		end

		local lp = t.CFrame:PointToObjectSpace(Vector3.new(qx, py, qz))
		local ox = math.abs(lp.X) - t.HalfSize.X
		local oz = math.abs(lp.Z) - t.HalfSize.Z
		if ox <= 0 and oz <= 0 then
			return math.max(ox, oz)
		else
			local cx = if ox > 0 then ox else 0
			local cz = if oz > 0 then oz else 0
			return math.sqrt(cx * cx + cz * cz)
		end
	end
end

-- Returns signed distance to the nearest exact threat boundary (padding ignored):
--   < 0  -> inside hitbox by |margin| studs
--   >= 0 -> safe clearance margin in studs
function ThreatMap:MeasureThreatMargin(pos: Vector3, evalTime: number?): (number, string?)
	local list = self._list
	local bestMargin = math.huge
	local bestId: string? = nil
	local px, py, pz = pos.X, pos.Y, pos.Z
	for i = 1, #list do
		local t = list[i]
		local margin = measureSingleShapeMargin(t, px, py, pz, evalTime)
		if margin < bestMargin then
			bestMargin = margin
			bestId = t.Id
		end
	end
	return bestMargin, bestId
end

function ThreatMap:MeasureMarginForIds(pos: Vector3, ids: { string }, evalTime: number?): number
	local best = math.huge
	local px, py, pz = pos.X, pos.Y, pos.Z
	for _, id in ipairs(ids) do
		local t = self.Threats[id]
		if t then
			local m = measureSingleShapeMargin(t, px, py, pz, evalTime)
			if m < best then
				best = m
			end
		end
	end
	return best
end

function ThreatMap:IsPointInThreat(pos: Vector3, extraPad: number?, evalTime: number?): (boolean, string?)
	local pad = extraPad or 0
	local px, py, pz = pos.X, pos.Y, pos.Z
	local list = self._list
	for i = 1, #list do
		local t = list[i]
		if evalShapeCostAt(t, px, py, pz, pad, evalTime) > 0 then
			return true, t.Id
		end
	end
	return false, nil
end

function ThreatMap:EvaluatePointCost(pos: Vector3, extraPad: number?, evalTime: number?): number
	local pad = extraPad or 0
	local px, py, pz = pos.X, pos.Y, pos.Z
	local total = 0
	local list = self._list
	for i = 1, #list do
		total += evalShapeCostAt(list[i], px, py, pz, pad, evalTime)
	end
	return total
end

function ThreatMap:HasActiveLethal(): boolean
	local list = self._list
	for i = 1, #list do
		if not list[i].Soft then
			return true
		end
	end
	return false
end

function ThreatMap:GetLethalStatus(pos: Vector3, extraPad: number?, evalTime: number?): (boolean, number, number)
	local pad = extraPad or 0
	local px, py, pz = pos.X, pos.Y, pos.Z
	local list = self._list
	local inLethal = false
	local earliestExpiry = math.huge
	local totalCost = 0
	for i = 1, #list do
		local t = list[i]
		if not t.Soft then
			local c = evalShapeCostAt(t, px, py, pz, pad, evalTime)
			if c > 0 then
				inLethal = true
				totalCost += c
				if t.ExpiresAt < earliestExpiry then
					earliestExpiry = t.ExpiresAt
				end
			end
		end
	end
	return inLethal, earliestExpiry, totalCost
end

function ThreatMap:MakeDynamicCostFn(
	extraPad: number?,
	jumpPenaltyUnderThreat: number?
): (node: NavNode, edge: NavEdge, arrivalTime: number?) -> number
	local pad = extraPad or 0
	local jumpPenalty = if jumpPenaltyUnderThreat ~= nil then jumpPenaltyUnderThreat else 650
	return function(node: NavNode, edge: NavEdge, arrivalTime: number?): number
		local list = self._list
		local count = #list
		if count == 0 then
			return 0
		end
		local p = node.Position
		local px, py, pz = p.X, p.Y, p.Z
		local total = 0
		local hasLethal = false
		for i = 1, count do
			local t = list[i]
			if not t.Soft then
				hasLethal = true
			end
			local c = evalShapeCostAt(t, px, py, pz, pad, arrivalTime)
			if t.AngularSpeed ~= 0 and arrivalTime ~= nil then
				local cAhead = evalShapeCostAt(t, px, py, pz, pad, arrivalTime + 0.25)
				if cAhead > c then
					c = cAhead
				end
			end
			total += c
		end
		if edge and edge.Action == "Jump" and hasLethal then
			total += jumpPenalty
		end
		return total
	end
end

function ThreatMap:RefineSafePosition(navGraph: any, safePos: Vector3, _currentPos: Vector3?, maxStep: number?): Vector3
	local margin = self:MeasureThreatMargin(safePos)
	if margin >= 2.6 then
		return safePos
	end
	local limit = maxStep or 2.2
	local cur = safePos
	local curMargin = margin
	local dirs = {
		Vector3.new(0.8, 0, 0),
		Vector3.new(-0.8, 0, 0),
		Vector3.new(0, 0, 0.8),
		Vector3.new(0, 0, -0.8),
	}
	for _ = 1, 3 do
		local improved = false
		local bestPos = cur
		local bestM = curMargin
		for i = 1, 4 do
			local cand = cur + dirs[i]
			local dx = cand.X - safePos.X
			local dz = cand.Z - safePos.Z
			if (dx * dx + dz * dz) <= limit * limit then
				local m = self:MeasureThreatMargin(cand)
				if m > bestM + 0.08 then
					local clear = navGraph._isSynthetic
					if not clear then
						clear = navGraph:_isTorsoClear(safePos, cand)
							and navGraph:_isTorsoClear(cand, safePos)
							and workspace:Raycast(Vector3.new(cand.X, cand.Y + 2.0, cand.Z), Vector3.new(0, -4.0, 0), navGraph.RaycastParams) ~= nil
					end
					if clear then
						bestM = m
						bestPos = cand
						improved = true
					end
				end
			end
		end
		if not improved then
			break
		end
		cur = bestPos
		curMargin = bestM
		if curMargin >= 2.6 then
			break
		end
	end
	return cur
end

function ThreatMap:FindSafestNode(
	navGraph: any,
	currentPos: Vector3,
	chaserPos: Vector3,
	chaserForward: Vector3?,
	options: SafestNodeOptions?
): NavNode?
	local opts = options or {}
	local minChaser = opts.MinChaserDist or 18
	local idealMin = opts.IdealMinDist or 24
	local idealMax = opts.IdealMaxDist or 40
	local coneWeight = opts.ForwardConeWeight or 60
	local clearWeight = opts.ClearanceWeight or 1.5
	local distWeight = opts.DistanceWeight or 0.65
	local moveSpeed = opts.MoveSpeed or 16
	local arenaCenter = opts.ArenaCenter
	local arenaSoftRadius = opts.ArenaSoftRadius
	local currentGoal = opts.CurrentGoal
	local wallThreshold = opts.WallPenaltyThreshold or 3.0

	local curX, curY, curZ = currentPos.X, currentPos.Y, currentPos.Z
	local chX, chZ = chaserPos.X, chaserPos.Z
	local hasFwd = chaserForward ~= nil
	local fX, fZ = 0, 0
	if hasFwd then
		local cf = chaserForward :: Vector3
		local fl = math.sqrt(cf.X * cf.X + cf.Z * cf.Z)
		if fl > 1e-4 then
			fX = cf.X / fl
			fZ = cf.Z / fl
		else
			hasFwd = false
		end
	end

	local list = self._list
	local tCount = #list
	local hasNova = false
	for i = 1, tCount do
		if list[i].Kind == "Nova" then
			hasNova = true
			break
		end
	end

	local now = os.clock()
	local inLethal, minExpiry = self:GetLethalStatus(currentPos, 0.5, now)
	local timeLeft = if minExpiry < math.huge then math.max(minExpiry - now - 0.14, 0.18) else math.huge
	local imminentCutoff = if minExpiry < math.huge then (minExpiry + 0.22) else math.huge
	local reachableDist = if timeLeft < math.huge then moveSpeed * timeLeft else math.huge
	local reachableCheck = reachableDist * 1.15
	local urgencyScale = if inLethal then 0.12 else 1.0
	local effectiveDistW = if inLethal then distWeight * 3.0 else distWeight
	local softWeight = if inLethal then 0.08 else 2.5
	local preferGroundY = opts.PreferGroundY
	local elevPenalty = opts.ElevationPenalty or 280

	local bestReachableFree: NavNode? = nil
	local bestReachableFreeScore = math.huge
	local bestFree: NavNode? = nil
	local bestFreeScore = math.huge
	local bestAny: NavNode? = nil
	local bestAnyScore = math.huge

	local function evaluateNode(node: NavNode)
		local p = node.Position
		local px, py, pz = p.X, p.Y, p.Z

		local imminentCost = 0
		local laterLethalCost = 0
		local softCost = 0
		for i = 1, tCount do
			local t = list[i]
			if t.Soft then
				softCost += evalShapeCostAt(t, px, py, pz, 0.4, now)
			else
				local c = 0
				if t.AngularSpeed ~= 0 then
					-- Swept lookahead so we actively orbit/cut into the safe wedge ahead of a rotating beam
					local c1 = evalShapeCostAt(t, px, py, pz, 1.3, now + 0.10)
					local c2 = evalShapeCostAt(t, px, py, pz, 1.3, now + 0.55)
					local c3 = evalShapeCostAt(t, px, py, pz, 1.3, now + 1.00)
					c = math.max(c1, c2, c3)
				else
					c = evalShapeCostAt(t, px, py, pz, 1.35, now)
				end
				if c > 0 then
					if (not inLethal) or t.Continuous or t.ExpiresAt <= imminentCutoff then
						imminentCost += c
					else
						laterLethalCost += c
					end
				end
			end
		end

		local lethalCost = imminentCost + laterLethalCost

		local cx = px - chX
		local cz = pz - chZ
		local chDist = math.sqrt(cx * cx + cz * cz)

		local sx = px - curX
		local sz = pz - curZ
		local selfDist = math.sqrt(sx * sx + sz * sz)

		local score = selfDist * effectiveDistW + imminentCost * 4.5 + laterLethalCost * 0.45 + softCost * softWeight

		if inLethal and imminentCost == 0 and selfDist > 4.0 then
			local mx = (curX + px) * 0.5
			local my = (curY + py) * 0.5
			local mz = (curZ + pz) * 0.5
			local midLethal = 0
			for i = 1, tCount do
				local t = list[i]
				if not t.Soft and (t.Continuous or t.ExpiresAt <= imminentCutoff) then
					midLethal += evalShapeCostAt(t, mx, my, mz, 0.25, now)
				end
			end
			if midLethal > 0 then
				score += midLethal * 0.35
			end
		end

		if inLethal and selfDist > reachableDist then
			score += (selfDist - reachableDist) * 180
		end

		if chDist < minChaser then
			score += (minChaser - chDist) * 14.0 * urgencyScale
		elseif chDist < idealMin then
			score += (idealMin - chDist) * 3.0 * urgencyScale
		elseif chDist > idealMax then
			score += (chDist - idealMax) * 1.2 * urgencyScale
		end

		if hasFwd and chDist > 0.1 then
			local dot = (cx * fX + cz * fZ) / chDist
			if dot > 0.35 then
				score += (dot - 0.35) * coneWeight * urgencyScale
			end
		end

		local clr = node.Clearance
		if clr <= wallThreshold then
			score += 320
		elseif clr <= 6.0 then
			score += (6.0 - clr) * 45
		end
		score -= math.min(clr, 18) * clearWeight

		if arenaCenter and arenaSoftRadius then
			local ax = px - arenaCenter.X
			local az = pz - arenaCenter.Z
			local radDist = math.sqrt(ax * ax + az * az)
			if radDist > arenaSoftRadius then
				score += (radDist - arenaSoftRadius) * 12.0
			end
		end

		if preferGroundY ~= nil then
			if math.abs(py - preferGroundY) > 1.5 then
				score += elevPenalty
			end
		elseif math.abs(py - curY) > 1.5 then
			score += if inLethal then elevPenalty else 90
		end

		if not inLethal and currentGoal and lethalCost == 0 then
			local gx = px - currentGoal.X
			local gy = py - currentGoal.Y
			local gz = pz - currentGoal.Z
			if (gx * gx + gy * gy + gz * gz) < 20.25 then
				score -= 14
			end
		end

		if score < bestAnyScore then
			bestAnyScore = score
			bestAny = node
		end
		if imminentCost <= 0 then
			if score < bestFreeScore then
				bestFreeScore = score
				bestFree = node
			end
			if selfDist <= reachableCheck and score < bestReachableFreeScore then
				bestReachableFreeScore = score
				bestReachableFree = node
			end
		end
	end

	-- Local SpatialHash candidate pruning cuts replan cost 4-5x on large arenas
	local useSpatial = (not hasNova) and (navGraph.NodeCount or 0) > 300
	if useSpatial then
		local hash = self:_ensureNodeHash(navGraph)
		local queryR = if reachableDist < math.huge then math.clamp(reachableDist + 24, 34, 68) else 54
		local ids = hash:QueryRadius(currentPos, queryR, self._queryBuf)
		local nodes = navGraph.Nodes
		for i = 1, #ids do
			local node = nodes[ids[i]]
			if node then
				evaluateNode(node)
			end
		end
		if bestFree ~= nil then
			return bestReachableFree or bestFree
		end
		-- Rare fallback: full scan if local neighborhood is completely saturated
		bestReachableFree = nil
		bestReachableFreeScore = math.huge
		bestFree = nil
		bestFreeScore = math.huge
		bestAny = nil
		bestAnyScore = math.huge
	end

	for _, node in pairs(navGraph.Nodes) do
		evaluateNode(node)
	end

	return bestReachableFree or bestFree or bestAny
end

return ThreatMap

