--!strict
--!native
--[[
	AdvancedPathfinding.Movement.LocalAvoidance
	Reciprocal Velocity Obstacle (RVO-inspired) local crowd avoidance powered by SpatialHash.
	Evaluates a candidate velocity fan balancing preference deviation, time-to-collision (TTC),
	and soft separation repulsion to prevent crowding and deadlocks.
]]

local Root = script.Parent.Parent
local SpatialHash = require(Root.DataStructures.SpatialHash)

export type AgentState = {
	Id: any,
	Position: Vector3,
	Velocity: Vector3,
	Radius: number,
	MaxSpeed: number,
}

export type AvoidanceOptions = {
	NeighborRadius: number?,
	TimeHorizon: number?,
	SeparationWeight: number?,
	AngularSamples: number?,
	VerticalTolerance: number?,
}

local LocalAvoidance = {}
LocalAvoidance.__index = LocalAvoidance

function LocalAvoidance.new(options: AvoidanceOptions?)
	local opts = options or {}
	local nRadius = opts.NeighborRadius or 10
	local self = setmetatable({
		NeighborRadius = nRadius,
		TimeHorizon = opts.TimeHorizon or 1.8,
		SeparationWeight = opts.SeparationWeight or 6.0,
		AngularSamples = opts.AngularSamples or 16,
		VerticalTolerance = opts.VerticalTolerance or 4.5,
		_hash = SpatialHash.new(math.max(nRadius, 4)),
		_agents = {} :: { [any]: AgentState },
		_queryBuf = {} :: { any },
	}, LocalAvoidance)
	return self
end

function LocalAvoidance:RegisterAgent(id: any, position: Vector3, radius: number?, maxSpeed: number?)
	local r = radius or 2
	local state: AgentState = {
		Id = id,
		Position = position,
		Velocity = Vector3.zero,
		Radius = r,
		MaxSpeed = maxSpeed or 16,
	}
	self._agents[id] = state
	self._hash:Insert(id, position, r)
end

function LocalAvoidance:UnregisterAgent(id: any)
	self._agents[id] = nil
	self._hash:Remove(id)
end

function LocalAvoidance:UpdateAgentState(id: any, position: Vector3, velocity: Vector3, radius: number?)
	local state = self._agents[id]
	if not state then
		self:RegisterAgent(id, position, radius)
		state = self._agents[id]
	end
	state.Position = position
	state.Velocity = velocity
	if radius ~= nil then
		state.Radius = radius
	end
	self._hash:Update(id, position, state.Radius)
end

-- Scalar 2D XZ time-to-collision (zero Vector3 allocations).
local function computeTTCScalar(px: number, pz: number, vx: number, vz: number, combinedR: number): number
	local c = (px * px + pz * pz) - combinedR * combinedR
	if c <= 0 then
		return 0.01 -- already overlapping
	end
	local a = vx * vx + vz * vz
	if a < 1e-6 then
		return math.huge
	end
	local b = px * vx + pz * vz
	if b <= 0 then
		return math.huge -- moving apart or parallel
	end
	local disc = b * b - a * c
	if disc < 0 then
		return math.huge -- no collision
	end
	local t = (b - math.sqrt(disc)) / a
	return if t >= 0 then t else math.huge
end

function LocalAvoidance:ComputeSafeVelocity(
	agentId: any,
	preferredVelocity: Vector3,
	options: AvoidanceOptions?
): Vector3
	local state = self._agents[agentId]
	local pvx = preferredVelocity.X
	local pvz = preferredVelocity.Z
	local prefSpeed = math.sqrt(pvx * pvx + pvz * pvz)
	if not state or prefSpeed < 1e-4 then
		return Vector3.new(pvx, 0, pvz)
	end

	local nRadius = (options and options.NeighborRadius) or self.NeighborRadius
	local timeHorizon = (options and options.TimeHorizon) or self.TimeHorizon
	local sepWeight = (options and options.SeparationWeight) or self.SeparationWeight
	local angSamples = (options and options.AngularSamples) or self.AngularSamples
	local vTol = (options and options.VerticalTolerance) or self.VerticalTolerance

	local pos = state.Position
	local px, py, pz = pos.X, pos.Y, pos.Z
	local vel = state.Velocity
	local vax, vaz = vel.X, vel.Z
	local radius = state.Radius
	local maxSpeed = if state.MaxSpeed > prefSpeed then state.MaxSpeed else prefSpeed

	local rawNeighbors = self._hash:QueryRadius(pos, nRadius, self._queryBuf)
	local nCount = 0
	local relPX: { number } = {}
	local relPZ: { number } = {}
	local sumVX: { number } = {}
	local sumVZ: { number } = {}
	local combR: { number } = {}
	local sepX, sepZ = 0, 0

	for i = 1, #rawNeighbors do
		local nid = rawNeighbors[i]
		if nid ~= agentId then
			local nb = self._agents[nid]
			if nb and math.abs(nb.Position.Y - py) <= vTol then
				nCount += 1
				local dx = nb.Position.X - px
				local dz = nb.Position.Z - pz
				relPX[nCount] = dx
				relPZ[nCount] = dz
				sumVX[nCount] = vax + nb.Velocity.X
				sumVZ[nCount] = vaz + nb.Velocity.Z
				combR[nCount] = radius + nb.Radius + 0.35

				local combined = radius + nb.Radius + 0.6
				local distSq = dx * dx + dz * dz
				if distSq < combined * combined then
					local dist = math.sqrt(distSq)
					if dist > 1e-4 then
						local strength = (combined - dist) / (combined * dist)
						sepX -= dx * strength
						sepZ -= dz * strength
					else
						sepX += 1
					end
				end
			end
		end
	end

	if nCount == 0 then
		return Vector3.new(pvx, 0, pvz)
	end

	local sepMag = math.sqrt(sepX * sepX + sepZ * sepZ)
	local sepUX, sepUZ = 0, 0
	local sepFactor = 0
	if sepMag > 1e-4 then
		sepUX = sepX / sepMag
		sepUZ = sepZ / sepMag
		sepFactor = (sepWeight * sepMag) / maxSpeed
	end

	local baseDX = pvx / prefSpeed
	local baseDZ = pvz / prefSpeed
	local baseAngle = math.atan2(baseDZ, baseDX)

	local function scoreScalar(cx: number, cz: number): number
		local dpx = cx - pvx
		local dpz = cz - pvz
		local penalty = math.sqrt(dpx * dpx + dpz * dpz)
		if sepFactor > 0 then
			penalty -= (cx * sepUX + cz * sepUZ) * sepFactor
		end

		local worstTTC = math.huge
		local cx2 = cx * 2
		local cz2 = cz * 2
		for i = 1, nCount do
			local ttc = computeTTCScalar(relPX[i], relPZ[i], cx2 - sumVX[i], cz2 - sumVZ[i], combR[i])
			if ttc < worstTTC then
				worstTTC = ttc
			end
		end

		if worstTTC < timeHorizon then
			local denom = if worstTTC > 0.08 then worstTTC else 0.08
			penalty += (timeHorizon / denom) * 8.0
			if (baseDX * cz - baseDZ * cx) > 0 then
				penalty += 0.25
			end
		end
		return penalty
	end

	local bestX, bestZ = pvx, pvz
	local bestScore = scoreScalar(pvx, pvz)

	local stepAngle = (math.pi * 2) / angSamples
	local halfSpeed = prefSpeed * 0.5
	for sIdx = 1, angSamples - 1 do
		local ang = baseAngle + sIdx * stepAngle
		local dirX = math.cos(ang)
		local dirZ = math.sin(ang)

		local fx = dirX * prefSpeed
		local fz = dirZ * prefSpeed
		local fScore = scoreScalar(fx, fz)
		if fScore < bestScore then
			bestScore = fScore
			bestX, bestZ = fx, fz
		end

		local hx = dirX * halfSpeed
		local hz = dirZ * halfSpeed
		local hScore = scoreScalar(hx, hz)
		if hScore < bestScore then
			bestScore = hScore
			bestX, bestZ = hx, hz
		end
	end

	local sx = baseDX * (prefSpeed * 0.2)
	local sz = baseDZ * (prefSpeed * 0.2)
	if scoreScalar(sx, sz) < bestScore then
		bestX, bestZ = sx, sz
	end

	if bestX ~= bestX or bestZ ~= bestZ then
		return Vector3.zero
	end
	local bMag = math.sqrt(bestX * bestX + bestZ * bestZ)
	if bMag > maxSpeed then
		local inv = maxSpeed / bMag
		bestX *= inv
		bestZ *= inv
	end
	return Vector3.new(bestX, 0, bestZ)
end

function LocalAvoidance:Clear()
	table.clear(self._agents)
	self._hash:Clear()
end

return LocalAvoidance
