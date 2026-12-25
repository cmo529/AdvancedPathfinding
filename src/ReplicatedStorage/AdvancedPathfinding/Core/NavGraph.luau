--!strict
--!native
--[[
	AdvancedPathfinding.Core.NavGraph
	Custom multi-layer 3D voxel/column navigation graph baked directly from Roblox geometry.
	Features:
	  - Multi-layer vertical sampling (bridges, overpasses, multi-story floors)
	  - Walk/ramp edges with corner-cutting prevention & horizontal wall checks
	  - Automatic one-way drop-down edges & parabolic jump-gap edges
	  - Multi-source BFS clearance field for agent radius filtering
	  - Cost modifier volumes, part NavCost attributes, CollectionService tags & material costs
	  - Off-mesh links (portals, ladders, teleporters)
	  - Incremental chunk-based dynamic rebaking with version tracking & signals
	  - Synthetic node/edge injection API for custom graphs & deterministic testing
]]

local CollectionService = game:GetService("CollectionService")

local Root = script.Parent.Parent
local Types = require(Root.Types)
local Signal = require(Root.Signal)

type ActionType = Types.ActionType
type AgentProfile = Types.AgentProfile
type NavNode = Types.NavNode
type NavEdge = Types.NavEdge
type OffMeshLink = Types.OffMeshLink
type CostModifierVolume = Types.CostModifierVolume
type NavGraphConfig = Types.NavGraphConfig

local NavGraph = {}
NavGraph.__index = NavGraph

local CARDINAL_DIRS = {
	{ 1, 0 },
	{ -1, 0 },
	{ 0, 1 },
	{ 0, -1 },
}

local ALL_DIRS = {
	{ 1, 0 },
	{ -1, 0 },
	{ 0, 1 },
	{ 0, -1 },
	{ 1, 1 },
	{ 1, -1 },
	{ -1, 1 },
	{ -1, -1 },
}

local KEY_OFFSET = 32768
local KEY_STRIDE = 65536

local function pack2D(a: number, b: number): number
	return (a + KEY_OFFSET) * KEY_STRIDE + (b + KEY_OFFSET)
end

local function unpack2D(key: number): (number, number)
	local b = (key % KEY_STRIDE) - KEY_OFFSET
	local a = math.floor(key / KEY_STRIDE) - KEY_OFFSET
	return a, b
end

local function containsPointInVolume(vol: CostModifierVolume, point: Vector3): boolean
	local localP = vol.CFrame:PointToObjectSpace(point)
	local half = vol.Size * 0.5
	return math.abs(localP.X) <= half.X + 0.05
		and math.abs(localP.Y) <= half.Y + 0.5
		and math.abs(localP.Z) <= half.Z + 0.05
end

local function getVolumeAABB(vol: CostModifierVolume): (Vector3, Vector3)
	local cf = vol.CFrame
	local half = vol.Size * 0.5
	local right = cf.RightVector
	local up = cf.UpVector
	local look = cf.LookVector
	local ex = math.abs(right.X) * half.X + math.abs(up.X) * half.Y + math.abs(look.X) * half.Z
	local ey = math.abs(right.Y) * half.X + math.abs(up.Y) * half.Y + math.abs(look.Y) * half.Z
	local ez = math.abs(right.Z) * half.X + math.abs(up.Z) * half.Y + math.abs(look.Z) * half.Z
	local p = cf.Position
	return Vector3.new(p.X - ex, p.Y - ey, p.Z - ez), Vector3.new(p.X + ex, p.Y + ey, p.Z + ez)
end

local function hasCollidableBlocker(parts: { BasePart }): boolean
	for i = 1, #parts do
		if parts[i].CanCollide then
			return true
		end
	end
	return false
end

local function computeBallisticJump(
	launchPos: Vector3,
	landPos: Vector3,
	gravity: number,
	maxJumpH: number,
	maxHorizSpeed: number
): { [string]: any }?
	local dx = landPos.X - launchPos.X
	local dz = landPos.Z - launchPos.Z
	local dy = landPos.Y - launchPos.Y
	local horizDist = math.sqrt(dx * dx + dz * dz)
	if horizDist < 0.5 then
		return nil
	end
	if dy > maxJumpH - 0.6 then
		return nil
	end

	-- Pick comfortable parabolic apex above both takeoff and landing surfaces.
	local hPeak = math.clamp(math.max(dy, 0) + 4.2, 4.5, maxJumpH)
	if hPeak <= dy + 0.35 then
		hPeak = dy + 0.5
		if hPeak > maxJumpH then
			return nil
		end
	end

	local vY = math.sqrt(2 * gravity * hPeak)
	local tUp = vY / gravity
	local tDown = math.sqrt(2 * math.max(hPeak - dy, 0.35) / gravity)
	local tTotal = tUp + tDown
	local vHoriz = horizDist / tTotal
	if vHoriz > maxHorizSpeed then
		return nil
	end

	return {
		LaunchPosition = launchPos,
		LandingPosition = landPos,
		ApexY = launchPos.Y + hPeak,
		FlightTime = tTotal,
		Gravity = gravity,
		LaunchVelocity = Vector3.new(dx / tTotal, vY, dz / tTotal),
	}
end

function NavGraph.new(config: NavGraphConfig?)
	local cfg: NavGraphConfig = config or {}
	local cellSize = cfg.CellSize or 4
	local chunkSize = cfg.ChunkSize or 10
	local maxSlope = cfg.MaxSlopeAngle or 45
	local gravity = cfg.Gravity or workspace.Gravity
	if gravity <= 0 then
		gravity = 196.2
	end
	local moveSpeed = cfg.MoveSpeed or 16
	local maxJumpHorizSpeed = cfg.MaxJumpHorizSpeed or math.max(moveSpeed * 1.5, 24)

	local rayParams = cfg.RaycastParams
	if not rayParams then
		rayParams = RaycastParams.new()
		rayParams.FilterType = Enum.RaycastFilterType.Exclude
		rayParams.IgnoreWater = false
		rayParams.RespectCanCollide = true
	end

	local overlapParams = cfg.OverlapParams
	if not overlapParams then
		overlapParams = OverlapParams.new()
		overlapParams.FilterType = Enum.RaycastFilterType.Exclude
		overlapParams.RespectCanCollide = true
	end

	if cfg.IgnoreInstances and #cfg.IgnoreInstances > 0 then
		rayParams.FilterDescendantsInstances = table.clone(cfg.IgnoreInstances)
		overlapParams.FilterDescendantsInstances = table.clone(cfg.IgnoreInstances)
	end

	local self = setmetatable({
		BoundsMin = cfg.BoundsMin or Vector3.new(-64, -10, -64),
		BoundsMax = cfg.BoundsMax or Vector3.new(64, 40, 64),
		CellSize = cellSize,
		ChunkSize = chunkSize,
		AgentRadius = cfg.AgentRadius or 2,
		AgentHeight = cfg.AgentHeight or 5,
		StepHeight = cfg.StepHeight or 2.2,
		MaxSlopeAngle = maxSlope,
		_cosMaxSlope = math.cos(math.rad(maxSlope)),
		_tanMaxSlope = math.tan(math.rad(maxSlope)),
		MaxJumpDistance = cfg.MaxJumpDistance or 14,
		MaxJumpHeight = cfg.MaxJumpHeight or 7.0,
		MaxDropHeight = cfg.MaxDropHeight or 22,
		MaxLayersPerColumn = cfg.MaxLayersPerColumn or 12,
		Gravity = gravity,
		MoveSpeed = moveSpeed,
		MaxJumpHorizSpeed = maxJumpHorizSpeed,
		BakeYieldInterval = if cfg.BakeYieldInterval ~= nil then cfg.BakeYieldInterval else 150,
		Streaming = cfg.Streaming == true,
		MaxCachedChunks = cfg.MaxCachedChunks or 80,
		StreamVerticalPadding = cfg.StreamVerticalPadding or 60,

		RaycastParams = rayParams,
		OverlapParams = overlapParams,
		MaterialCosts = cfg.MaterialCosts or {},
		TagCosts = cfg.TagCosts or { NavCost_Hazard = 12 },
		ImpassableTags = cfg.ImpassableTags or { NavImpassable = true },

		Nodes = {} :: { [number]: NavNode },
		Columns = {} :: { [number]: { NavNode } },
		Chunks = {} :: { [number]: { [number]: NavNode } },
		OffMeshLinks = {} :: { [string]: OffMeshLink },
		CostVolumes = {} :: { [string]: CostModifierVolume },
		_dirtyChunks = {} :: { [number]: boolean },
		_bakedChunks = {} :: { [number]: number },
		_streamStamp = 0,
		_nextNodeId = 1,
		_linkEdgeRefs = {} :: { [string]: { NavEdge } },
		_isSynthetic = false,

		NodeCount = 0,
		Version = 0,
		OnChunksUpdated = Signal.new(),
	}, NavGraph)

	return self
end

function NavGraph.CreateEmpty(cellSize: number?, chunkSize: number?)
	local g = NavGraph.new({
		CellSize = cellSize or 4,
		ChunkSize = chunkSize or 10,
		BakeYieldInterval = 0,
	})
	g._isSynthetic = true
	return g
end

function NavGraph:WorldToGrid(pos: Vector3): (number, number)
	local inv = 1 / self.CellSize
	return math.floor(pos.X * inv + 0.5), math.floor(pos.Z * inv + 0.5)
end

function NavGraph:GridToWorldXZ(gx: number, gz: number): (number, number)
	return gx * self.CellSize, gz * self.CellSize
end

function NavGraph:GridToChunk(gx: number, gz: number): (number, number, number)
	local cs = self.ChunkSize
	local cx = math.floor(gx / cs)
	local cz = math.floor(gz / cs)
	return cx, cz, pack2D(cx, cz)
end

function NavGraph.PackKey(a: number, b: number): number
	return pack2D(a, b)
end

function NavGraph.UnpackKey(key: number): (number, number)
	return unpack2D(key)
end

function NavGraph:GetColumn(gx: number, gz: number): { NavNode }?
	return self.Columns[pack2D(gx, gz)]
end

function NavGraph:AddNode(
	position: Vector3,
	gx: number?,
	gz: number?,
	baseCost: number?,
	costTag: string?,
	normal: Vector3?,
	surfacePart: Instance?
): NavNode
	local gridX = gx
	local gridZ = gz
	if gridX == nil or gridZ == nil then
		gridX, gridZ = self:WorldToGrid(position)
	end
	local colKey = pack2D(gridX :: number, gridZ :: number)
	local col = self.Columns[colKey]
	if not col then
		col = {}
		self.Columns[colKey] = col
	end

	local _, _, chunkKey = self:GridToChunk(gridX :: number, gridZ :: number)
	local chunk = self.Chunks[chunkKey]
	if not chunk then
		chunk = {}
		self.Chunks[chunkKey] = chunk
	end

	local id = self._nextNodeId
	self._nextNodeId = id + 1

	local node: any = {
		Id = id,
		GX = gridX :: number,
		GZ = gridZ :: number,
		Layer = #col + 1,
		ChunkKey = chunkKey,
		Position = position,
		Normal = normal or Vector3.yAxis,
		BaseCost = baseCost or 1,
		CostTag = costTag,
		Clearance = self.CellSize * 2,
		Edges = {},
		IncomingEdges = {},
		SurfacePart = surfacePart,
		_walkAdj = {},
	}

	self.Nodes[id] = node
	table.insert(col, node)
	chunk[id] = node
	self.NodeCount += 1
	return node
end

function NavGraph:AddEdge(
	fromId: number,
	toId: number,
	action: ActionType?,
	cost: number?,
	linkId: string?,
	metadata: { [string]: any }?
): NavEdge?
	local fromNode = self.Nodes[fromId]
	local toNode = self.Nodes[toId]
	if not fromNode or not toNode or fromId == toId then
		return nil
	end

	local act: ActionType = action or "Walk"
	-- O(1) duplicate check for Walk edges via adjacency map
	if act == "Walk" and (fromNode :: any)._walkAdj[toId] then
		for _, existing in ipairs(fromNode.Edges) do
			if existing.To == toId and existing.Action == "Walk" then
				return existing
			end
		end
	else
		for _, existing in ipairs(fromNode.Edges) do
			if existing.To == toId and existing.Action == act and existing.LinkId == linkId then
				return existing
			end
		end
	end

	local dist = (toNode.Position - fromNode.Position).Magnitude
	local edgeCost = cost
	if edgeCost == nil then
		local avgCost = (fromNode.BaseCost + toNode.BaseCost) * 0.5
		edgeCost = dist * math.max(avgCost, 0.1)
	end

	local edge: NavEdge = {
		From = fromId,
		To = toId,
		Cost = edgeCost,
		Distance = dist,
		Action = act,
		LinkId = linkId,
		Metadata = metadata,
	}
	table.insert(fromNode.Edges, edge)
	table.insert(toNode.IncomingEdges, edge)
	if act == "Walk" then
		(fromNode :: any)._walkAdj[toId] = true
	end
	return edge
end

local function removeEdgeFromList(list: { NavEdge }, edge: NavEdge)
	for i = #list, 1, -1 do
		if list[i] == edge then
			list[i] = list[#list]
			list[#list] = nil
			return
		end
	end
end

function NavGraph:_removeNode(nodeId: number)
	local node = self.Nodes[nodeId]
	if not node then
		return
	end

	-- Remove outgoing edges from target IncomingEdges
	for _, e in ipairs(node.Edges) do
		local target = self.Nodes[e.To]
		if target then
			removeEdgeFromList(target.IncomingEdges, e)
		end
	end
	table.clear(node.Edges)

	-- Remove incoming edges from source Edges (and keep _walkAdj clean)
	for _, e in ipairs(node.IncomingEdges) do
		local src = self.Nodes[e.From]
		if src then
			removeEdgeFromList(src.Edges, e)
			if e.Action == "Walk" then
				(src :: any)._walkAdj[nodeId] = nil
			end
		end
	end
	table.clear(node.IncomingEdges)
	table.clear((node :: any)._walkAdj)

	-- Remove from column
	local colKey = pack2D(node.GX, node.GZ)
	local col = self.Columns[colKey]
	if col then
		for i = #col, 1, -1 do
			if col[i] == node then
				table.remove(col, i)
				break
			end
		end
		if #col == 0 then
			self.Columns[colKey] = nil
		else
			for i = 1, #col do
				col[i].Layer = i
			end
		end
	end

	-- Remove from chunk
	local chunk = self.Chunks[node.ChunkKey]
	if chunk then
		chunk[nodeId] = nil
		if next(chunk) == nil then
			self.Chunks[node.ChunkKey] = nil
		end
	end

	self.Nodes[nodeId] = nil
	self.NodeCount -= 1
end

function NavGraph:_evaluateSurface(hit: RaycastResult): (boolean, number, string?)
	local inst = hit.Instance
	local pos = hit.Position
	local cost = 1
	local tag: string? = nil

	if inst and inst:IsA("BasePart") then
		if inst:GetAttribute("NavImpassable") == true then
			return true, math.huge, "Impassable"
		end
		local attrCost = inst:GetAttribute("NavCost")
		if type(attrCost) == "number" then
			cost = math.max(cost, attrCost)
			tag = tag or "Attribute"
		end
		for tName, isBlocked in pairs(self.ImpassableTags) do
			if isBlocked and CollectionService:HasTag(inst, tName) then
				return true, math.huge, tName
			end
		end
		for tName, tCost in pairs(self.TagCosts) do
			if CollectionService:HasTag(inst, tName) then
				if tCost > cost then
					cost = tCost
					tag = tName
				end
			end
		end
		local matCost = self.MaterialCosts[hit.Material]
		if matCost and matCost > cost then
			cost = matCost
			tag = tag or hit.Material.Name
		end
	end

	-- Apply dynamic CostModifierVolumes
	for _, vol in pairs(self.CostVolumes) do
		if containsPointInVolume(vol, pos) then
			if vol.Impassable then
				return true, math.huge, vol.Tag or vol.Id
			end
			local m = vol.CostMultiplier
			if m ~= 1 then
				cost = math.max(0.1, cost * m)
				tag = vol.Tag or vol.Id
			end
		end
	end

	return false, cost, tag
end

function NavGraph:_hasHeadroom(pos: Vector3, surfacePart: Instance?): boolean
	local boxH = math.max(self.AgentHeight - self.StepHeight - 0.35, 1.0)
	local boxW = math.max(self.AgentRadius * 1.25, 0.8)
	local center = Vector3.new(pos.X, pos.Y + self.StepHeight + 0.35 + boxH * 0.5, pos.Z)
	local size = Vector3.new(boxW, boxH, boxW)
	local hits = workspace:GetPartBoundsInBox(CFrame.new(center), size, self.OverlapParams)
	local hasWedgeCandidate = false
	for i = 1, #hits do
		local p = hits[i]
		if p.CanCollide then
			if p == surfacePart and (p:IsA("WedgePart") or p:IsA("CornerWedgePart")) then
				-- Wedge AABB extends above the sloped top; skip self-overlap.
				continue
			elseif p:IsA("WedgePart") or p:IsA("CornerWedgePart") then
				hasWedgeCandidate = true
			else
				return false
			end
		end
	end
	if hasWedgeCandidate then
		-- Exact raycast headroom check for nearby WedgeParts whose AABB overlaps empty air.
		local originY = pos.Y + self.StepHeight * 0.5
		local castLen = math.max(self.AgentHeight - self.StepHeight * 0.5, 1.5)
		local half = boxW * 0.35
		local offsets = {
			Vector3.new(0, 0, 0),
			Vector3.new(half, 0, half),
			Vector3.new(-half, 0, half),
			Vector3.new(half, 0, -half),
			Vector3.new(-half, 0, -half),
		}
		for _, off in ipairs(offsets) do
			if workspace:Raycast(Vector3.new(pos.X + off.X, originY, pos.Z + off.Z), Vector3.new(0, castLen, 0), self.RaycastParams) ~= nil then
				return false
			end
		end
	end
	return true
end

function NavGraph:_sampleColumn(gx: number, gz: number, overrideTopY: number?, overrideBottomY: number?)
	local wx, wz = self:GridToWorldXZ(gx, gz)
	local curY = overrideTopY or (self.BoundsMax.Y + 2)
	local minY = overrideBottomY or self.BoundsMin.Y
	local lastY = math.huge
	local maxLayers = self.MaxLayersPerColumn
	local rayDir = Vector3.new(0, minY - curY - 1, 0)

	local layerCount = 0
	while curY > minY and layerCount < maxLayers do
		local origin = Vector3.new(wx, curY, wz)
		rayDir = Vector3.new(0, minY - curY - 1, 0)
		local hit = workspace:Raycast(origin, rayDir, self.RaycastParams)
		if not hit then
			break
		end

		local hitPos = hit.Position
		if hitPos.Y >= lastY - 0.5 then
			curY = hitPos.Y - 0.5
			continue
		end
		lastY = hitPos.Y

		if hitPos.Y < minY then
			break
		end

		if hit.Normal.Y >= self._cosMaxSlope then
			local impassable, cost, costTag = self:_evaluateSurface(hit)
			if not impassable and self:_hasHeadroom(hitPos, hit.Instance) then
				self:AddNode(hitPos, gx, gz, cost, costTag, hit.Normal, hit.Instance)
				layerCount += 1
			end
		end

		-- Stepping below hitPos lets Roblox's raycast pass out of thick floors/bridges to lower layers.
		curY = hitPos.Y - 0.35
	end
end

function NavGraph:_hasContinuousFloor(fromNode: NavNode, toNode: NavNode): boolean
	if self._isSynthetic then
		return true
	end
	local a = fromNode.Position
	local b = toNode.Position
	local dy = math.abs(b.Y - a.Y)
	local isFlatPair = (fromNode.Normal.Y > 0.985 and toNode.Normal.Y > 0.985)
	if isFlatPair and dy > self.StepHeight then
		return false
	end

	-- Fast path: two nodes resting on the exact same convex Part or WedgePart have guaranteed continuous floor!
	local spA: Instance? = (fromNode :: any).SurfacePart
	local spB: Instance? = (toNode :: any).SurfacePart
	if spA ~= nil and spA == spB and (spA:IsA("Part") or spA:IsA("WedgePart")) then
		return true
	end

	local horiz = math.sqrt((b.X - a.X) ^ 2 + (b.Z - a.Z) ^ 2)
	local expectedMinY = math.min(a.Y, b.Y) - self.StepHeight * 0.65
	local rayDown = math.max(dy + self.StepHeight + 2.0, 4.5)
	local maxY = math.max(a.Y, b.Y) + 1.5

	-- Test midpoint FIRST (catches gaps in 1 raycast instead of 3); check 0.25/0.75 only on tall ramps.
	local mx = (a.X + b.X) * 0.5
	local mz = (a.Z + b.Z) * 0.5
	local midHit = workspace:Raycast(Vector3.new(mx, maxY, mz), Vector3.new(0, -rayDown, 0), self.RaycastParams)
	if not midHit or midHit.Position.Y < expectedMinY then
		return false
	end
	if dy > self.StepHeight then
		local midY = (a.Y + b.Y) * 0.5
		local maxDiff = math.max(self.StepHeight * 0.85, horiz * 0.15)
		if math.abs(midHit.Position.Y - midY) > maxDiff then
			return false
		end
		for _, alpha in ipairs({ 0.25, 0.75 }) do
			local lerpP = a:Lerp(b, alpha)
			local hit = workspace:Raycast(Vector3.new(lerpP.X, maxY, lerpP.Z), Vector3.new(0, -rayDown, 0), self.RaycastParams)
			if not hit or hit.Position.Y < expectedMinY or math.abs(hit.Position.Y - lerpP.Y) > maxDiff then
				return false
			end
		end
	end
	return true
end

function NavGraph:_findWalkNeighbor(fromNode: NavNode, gx: number, gz: number): NavNode?
	local col = self.Columns[pack2D(gx, gz)]
	if not col then
		return nil
	end
	local horiz = (Vector3.new(gx * self.CellSize, 0, gz * self.CellSize)
		- Vector3.new(fromNode.Position.X, 0, fromNode.Position.Z)).Magnitude
	local maxRampStep = math.max(self.StepHeight, horiz * self._tanMaxSlope + 0.45)

	local best: NavNode? = nil
	local bestDy = math.huge
	for i = 1, #col do
		local candidate = col[i]
		local dy = math.abs(candidate.Position.Y - fromNode.Position.Y)
		local isFlatPair = (fromNode.Normal.Y > 0.985 and candidate.Normal.Y > 0.985)
		local limit = if isFlatPair then self.StepHeight else maxRampStep
		if dy <= limit and dy < bestDy then
			if self:_hasContinuousFloor(fromNode, candidate) then
				bestDy = dy
				best = candidate
			end
		end
	end
	return best
end

function NavGraph:_isTorsoClear(posA: Vector3, posB: Vector3): boolean
	if self._isSynthetic then
		return true
	end
	local torsoOffset = math.max(self.StepHeight + 0.6, self.AgentHeight * 0.55)
	local pA = Vector3.new(posA.X, posA.Y + torsoOffset, posA.Z)
	local dx = posB.X - posA.X
	local dy = posB.Y - posA.Y
	local dz = posB.Z - posA.Z
	if dx * dx + dy * dy + dz * dz < 0.0025 then
		return true
	end
	return workspace:Raycast(pA, Vector3.new(dx, dy, dz), self.RaycastParams) == nil
end

function NavGraph:_findEdgeLip(fromPos: Vector3, toPos: Vector3): Vector3
	if self._isSynthetic then
		return fromPos
	end
	local flatX = toPos.X - fromPos.X
	local flatZ = toPos.Z - fromPos.Z
	local dist = math.sqrt(flatX * flatX + flatZ * flatZ)
	if dist < 0.5 then
		return fromPos
	end
	local dirX = flatX / dist
	local dirZ = flatZ / dist
	local maxProbe = math.min(dist * 0.6, self.CellSize * 0.9)
	local lastSolid = fromPos
	local lastD = 0
	local step = 1.0
	local d = step
	local downVec = Vector3.new(0, -3.0, 0)
	local horizOrigin = Vector3.new(fromPos.X, fromPos.Y + 1.5, fromPos.Z)
	while d <= maxProbe do
		-- Stop immediately if a solid obstacle (pillar/wall) blocks the path to the lip
		if workspace:Raycast(horizOrigin, Vector3.new(dirX * d, 0, dirZ * d), self.RaycastParams) ~= nil then
			break
		end
		local hit = workspace:Raycast(Vector3.new(fromPos.X + dirX * d, fromPos.Y + 1.5, fromPos.Z + dirZ * d), downVec, self.RaycastParams)
		if hit and math.abs(hit.Position.Y - fromPos.Y) <= self.StepHeight * 0.65 then
			lastSolid = hit.Position
			lastD = d
			d += step
		else
			-- Single 0.5-stud refinement before drop-off
			local midD = lastD + 0.5
			if midD <= maxProbe and workspace:Raycast(horizOrigin, Vector3.new(dirX * midD, 0, dirZ * midD), self.RaycastParams) == nil then
				local midHit = workspace:Raycast(Vector3.new(fromPos.X + dirX * midD, fromPos.Y + 1.5, fromPos.Z + dirZ * midD), downVec, self.RaycastParams)
				if midHit and math.abs(midHit.Position.Y - fromPos.Y) <= self.StepHeight * 0.65 then
					lastSolid = midHit.Position
					lastD = midD
				end
			end
			break
		end
	end
	if lastD > 0.6 then
		return Vector3.new(lastSolid.X - dirX * 0.55, lastSolid.Y, lastSolid.Z - dirZ * 0.55)
	end
	return lastSolid
end

function NavGraph:_isJumpArcClear(meta: { [string]: any }, fromPos: Vector3?): boolean
	if self._isSynthetic then
		return true
	end
	local launch: Vector3 = meta.LaunchPosition
	local v0: Vector3 = meta.LaunchVelocity
	local tTotal: number = meta.FlightTime
	local g: number = meta.Gravity or self.Gravity

	local bodyY = math.max(self.AgentHeight * 0.45, 2.0)
	local launchCenter = Vector3.new(launch.X, launch.Y + bodyY, launch.Z)

	-- Ensure unobstructed horizontal path from source node to takeoff lip
	if fromPos then
		local fromCenter = Vector3.new(fromPos.X, fromPos.Y + bodyY, fromPos.Z)
		local segToLip = launchCenter - fromCenter
		if segToLip.Magnitude > 0.1 then
			if workspace:Raycast(fromCenter, segToLip, self.RaycastParams) ~= nil then
				return false
			end
		end
	end

	-- Reject takeoff positions embedded inside solid obstacles (catches missed backfaces)
	local overlapHits = workspace:GetPartBoundsInBox(
		CFrame.new(launchCenter),
		Vector3.new(self.AgentRadius, 1.5, self.AgentRadius),
		self.OverlapParams
	)
	for i = 1, #overlapHits do
		if overlapHits[i].CanCollide then
			return false
		end
	end

	local prev = launchCenter
	local samples = 6
	for i = 1, samples do
		local t = (i / samples) * tTotal
		local cur = Vector3.new(
			launch.X + v0.X * t,
			launch.Y + v0.Y * t - 0.5 * g * t * t + bodyY,
			launch.Z + v0.Z * t
		)
		local seg = cur - prev
		if seg.Magnitude > 0.05 then
			if workspace:Raycast(prev, seg, self.RaycastParams) ~= nil then
				return false
			end
		end
		prev = cur
	end
	return true
end

function NavGraph:_buildNodeEdges(node: NavNode)
	local gx = node.GX
	local gz = node.GZ
	local cellSize = self.CellSize
	local cardinalWalkOk: { [number]: boolean } = {}
	local cardinalNodes: { [number]: NavNode } = {}
	local allWalkOk: { [number]: boolean } = {}

	-- 1. Cardinal Walk edges
	for idx = 1, 4 do
		local dir = CARDINAL_DIRS[idx]
		local dx, dz = dir[1], dir[2]
		local nb = self:_findWalkNeighbor(node, gx + dx, gz + dz)
		if nb and self:_isTorsoClear(node.Position, nb.Position) then
			local dist = (nb.Position - node.Position).Magnitude
			local avgCost = (node.BaseCost + nb.BaseCost) * 0.5
			local slopePenalty = 1 + math.abs(nb.Position.Y - node.Position.Y) / math.max(cellSize, 1) * 0.25
			self:AddEdge(node.Id, nb.Id, "Walk", dist * avgCost * slopePenalty)
			local key = pack2D(dx, dz)
			cardinalWalkOk[key] = true
			cardinalNodes[key] = nb
			allWalkOk[key] = true
		end
	end

	-- 2. Diagonal Walk edges (strict corner-cutting prevention, reuses cached cardinal nodes)
	for idx = 5, 8 do
		local dir = ALL_DIRS[idx]
		local dx, dz = dir[1], dir[2]
		local c1 = cardinalNodes[pack2D(dx, 0)]
		local c2 = cardinalNodes[pack2D(0, dz)]
		if c1 and c2 then
			local nb = self:_findWalkNeighbor(node, gx + dx, gz + dz)
			if nb and self:_isTorsoClear(node.Position, nb.Position) then
				local maxStepDiag = math.max(self.StepHeight, cellSize * self._tanMaxSlope + 0.55)
				if math.abs(c1.Position.Y - nb.Position.Y) <= maxStepDiag
					and math.abs(c2.Position.Y - nb.Position.Y) <= maxStepDiag then
					local dist = (nb.Position - node.Position).Magnitude
					local avgCost = (node.BaseCost + nb.BaseCost) * 0.5
					local slopePenalty = 1 + math.abs(nb.Position.Y - node.Position.Y) / math.max(cellSize, 1) * 0.25
					self:AddEdge(node.Id, nb.Id, "Walk", dist * avgCost * slopePenalty)
					allWalkOk[pack2D(dx, dz)] = true
				end
			end
		end
	end

	local maxJumpCells = math.max(2, math.ceil(self.MaxJumpDistance / cellSize))
	local jumpTargetsAdded: { [number]: boolean } = {}

	local function tryAddJump(target: NavNode)
		if target.Id == node.Id or jumpTargetsAdded[target.Id] then
			return
		end
		local dy = target.Position.Y - node.Position.Y
		local horizDist = (Vector3.new(target.Position.X, 0, target.Position.Z)
			- Vector3.new(node.Position.X, 0, node.Position.Z)).Magnitude
		if horizDist > self.MaxJumpDistance + 0.5 then
			return
		end
		if dy > self.MaxJumpHeight - 0.6 or dy < -self.MaxDropHeight then
			return
		end
		local lipPos = self:_findEdgeLip(node.Position, target.Position)
		local meta = computeBallisticJump(lipPos, target.Position, self.Gravity, self.MaxJumpHeight, self.MaxJumpHorizSpeed)
		if not meta then
			return
		end
		if not self:_isJumpArcClear(meta, node.Position) then
			return
		end
		jumpTargetsAdded[target.Id] = true
		local dist = (target.Position - node.Position).Magnitude
		local dyUp = math.max(dy, 0)
		local jumpCost = dist * 1.35 + dyUp * 1.1 + 3.5
		self:AddEdge(node.Id, target.Id, "Jump", jumpCost, nil, meta)
	end

	-- 3. Drop-Down edges (4 cardinal + 4 diagonal, k = 1..2) & Ascending Step-Up Jumps (k = 1)
	for idx = 1, 8 do
		local dir = ALL_DIRS[idx]
		local dx, dz = dir[1], dir[2]
		local dirKey = pack2D(dx, dz)
		if not allWalkOk[dirKey] then
			local isCardinal = idx <= 4
			-- Ascending step-up jump (k = 1, cardinal + diagonal directions)
			local adjCol = self.Columns[pack2D(gx + dx, gz + dz)]
			if adjCol then
				for i = 1, #adjCol do
					local cand = adjCol[i]
					local dy = cand.Position.Y - node.Position.Y
					if dy > 0.4 and dy <= self.MaxJumpHeight - 0.6 then
						tryAddJump(cand)
					end
				end
			end

			-- Drop-down edges (k = 1..2, cardinal preferred; diagonal allowed if k=1 is clear air)
			local dropped = false
			local maxDropSteps = if isCardinal then 2 else 1
			for dk = 1, maxDropSteps do
				if dropped then
					break
				end
				local dropCol = self.Columns[pack2D(gx + dx * dk, gz + dz * dk)]
				if dropCol then
					local bestDrop: NavNode? = nil
					local bestDropY = -math.huge
					for i = 1, #dropCol do
						local cand = dropCol[i]
						local dy = cand.Position.Y - node.Position.Y
						if dy < -self.StepHeight and math.abs(dy) <= self.MaxDropHeight then
							if cand.Position.Y > bestDropY then
								bestDropY = cand.Position.Y
								bestDrop = cand
							end
						end
					end
					if bestDrop then
						local ledgeHeight = node.Position.Y + math.max(self.AgentHeight * 0.5, 2.2)
						local stepOut = Vector3.new(bestDrop.Position.X, ledgeHeight, bestDrop.Position.Z)
						local ledgePos = Vector3.new(node.Position.X, ledgeHeight, node.Position.Z)
						local landingClear = bestDrop.Position + Vector3.new(0, math.max(self.AgentHeight * 0.5, 2.2), 0)
						local clearOut = self._isSynthetic
							or (workspace:Raycast(ledgePos, stepOut - ledgePos, self.RaycastParams) == nil
								and workspace:Raycast(stepOut, landingClear - stepOut, self.RaycastParams) == nil)
						if clearOut then
							local lipPos = self:_findEdgeLip(node.Position, bestDrop.Position)
							local dist = (bestDrop.Position - node.Position).Magnitude
							local dropCost = dist * 1.15 + math.abs(bestDrop.Position.Y - node.Position.Y) * 0.35 + 2.0
							self:AddEdge(node.Id, bestDrop.Id, "Drop", dropCost, nil, {
								LaunchPosition = lipPos,
								LandingPosition = bestDrop.Position,
								DropHeight = math.abs(bestDrop.Position.Y - node.Position.Y),
							})
							dropped = true
						end
					end
				end
			end

			-- 4. Gap & Hurdle Jump edges (all 8 directions, k = 2..maxJumpCells)
			local adjSameLevel = self:_findWalkNeighbor(node, gx + dx, gz + dz)
			local adjBlockedAtTorso = false
			if adjSameLevel and not self._isSynthetic then
				adjBlockedAtTorso = not self:_isTorsoClear(node.Position, adjSameLevel.Position)
			end
			if (not adjSameLevel) or adjBlockedAtTorso then
				for k = 2, maxJumpCells do
					local tx = gx + dx * k
					local tz = gz + dz * k
					local targetCol = self.Columns[pack2D(tx, tz)]
					if targetCol then
						local bestTarget: NavNode? = nil
						local bestScore = math.huge
						for i = 1, #targetCol do
							local cand = targetCol[i]
							local dy = cand.Position.Y - node.Position.Y
							local horizDist = (Vector3.new(cand.Position.X, 0, cand.Position.Z)
								- Vector3.new(node.Position.X, 0, node.Position.Z)).Magnitude
							if horizDist <= self.MaxJumpDistance + 0.5
								and dy <= self.MaxJumpHeight - 0.6
								and dy >= -self.MaxDropHeight
								and (not dropped or dy >= -self.StepHeight * 1.5) then
								-- Prefer closest matching elevation (especially ascending or level platforms)
								local score = math.abs(dy) + (if dy < -self.StepHeight then 3 else 0)
								if score < bestScore then
									bestScore = score
									bestTarget = cand
								end
							end
						end
						if bestTarget then
							tryAddJump(bestTarget)
							if jumpTargetsAdded[bestTarget.Id] then
								break
							end
						end
					end
				end
			end
		end
	end

	-- 5. Subtle knight-move staggered obby jumps (for offset floating islands!)
	local isBoundary = false
	for idx = 1, 4 do
		if not cardinalWalkOk[pack2D(CARDINAL_DIRS[idx][1], CARDINAL_DIRS[idx][2])] then
			isBoundary = true
			break
		end
	end
	if isBoundary then
		local knightOffsets = {
			{ 2, 1 }, { 2, -1 }, { -2, 1 }, { -2, -1 },
			{ 1, 2 }, { -1, 2 }, { 1, -2 }, { -1, -2 },
		}
		for _, off in ipairs(knightOffsets) do
			local targetCol = self.Columns[pack2D(gx + off[1], gz + off[2])]
			if targetCol then
				for i = 1, #targetCol do
					local cand = targetCol[i]
					local dy = cand.Position.Y - node.Position.Y
					if dy >= -self.StepHeight * 2 and dy <= self.MaxJumpHeight - 0.6 then
						-- Skip knight-move jumps over continuous flat floor (only for real gaps/elevation jumps)
						if math.abs(dy) <= self.StepHeight and not self._isSynthetic then
							local midX = (node.Position.X + cand.Position.X) * 0.5
							local midZ = (node.Position.Z + cand.Position.Z) * 0.5
							local midHit = workspace:Raycast(Vector3.new(midX, node.Position.Y + 2.0, midZ), Vector3.new(0, -4.0, 0), self.RaycastParams)
							if midHit and math.abs(midHit.Position.Y - node.Position.Y) <= self.StepHeight and self:_isTorsoClear(node.Position, cand.Position) then
								continue
							end
						end
						tryAddJump(cand)
					end
				end
			end
		end
	end
end

function NavGraph:RebuildClearance()
	local queue: { NavNode } = {}
	local qHead = 1
	local maxClear = self.CellSize * 8

	for _, node in pairs(self.Nodes) do
		local walkCount = 0
		for _, e in ipairs(node.Edges) do
			if e.Action == "Walk" then
				walkCount += 1
			end
		end
		if walkCount < 8 then
			node.Clearance = self.CellSize * 0.5
			table.insert(queue, node)
		else
			node.Clearance = maxClear
		end
	end

	while qHead <= #queue do
		local cur = queue[qHead]
		qHead += 1
		local nextClear = cur.Clearance + self.CellSize
		if nextClear >= maxClear then
			continue
		end
		for _, e in ipairs(cur.Edges) do
			if e.Action == "Walk" then
				local nb = self.Nodes[e.To]
				if nb and nextClear < nb.Clearance then
					nb.Clearance = nextClear
					table.insert(queue, nb)
				end
			end
		end
	end
end

function NavGraph:_detachLink(id: string)
	local refs = self._linkEdgeRefs[id]
	if not refs then
		return
	end
	for _, e in ipairs(refs) do
		local fromNode = self.Nodes[e.From]
		local toNode = self.Nodes[e.To]
		if fromNode then
			removeEdgeFromList(fromNode.Edges, e)
		end
		if toNode then
			removeEdgeFromList(toNode.IncomingEdges, e)
		end
	end
	self._linkEdgeRefs[id] = nil
end

function NavGraph:_attachLink(link: OffMeshLink)
	self:_detachLink(link.Id)
	local nodeA = self:GetNearestNode(link.StartPosition, self.CellSize * 4)
	local nodeB = self:GetNearestNode(link.EndPosition, self.CellSize * 4)
	if not nodeA or not nodeB or nodeA.Id == nodeB.Id then
		return
	end
	local cost = link.Cost
	if cost == nil then
		cost = math.max((nodeB.Position - nodeA.Position).Magnitude * 0.5, 1)
	end
	local refs: { NavEdge } = {}
	local e1 = self:AddEdge(nodeA.Id, nodeB.Id, link.Action or "Link", cost, link.Id, link.Metadata)
	if e1 then
		table.insert(refs, e1)
	end
	if link.Bidirectional then
		local e2 = self:AddEdge(nodeB.Id, nodeA.Id, link.Action or "Link", cost, link.Id, link.Metadata)
		if e2 then
			table.insert(refs, e2)
		end
	end
	self._linkEdgeRefs[link.Id] = refs
end

function NavGraph:_reattachAllLinks()
	for id in pairs(self._linkEdgeRefs) do
		self:_detachLink(id)
	end
	for _, link in pairs(self.OffMeshLinks) do
		self:_attachLink(link)
	end
end

function NavGraph:AddOffMeshLink(link: OffMeshLink)
	assert(link and link.Id, "OffMeshLink must have an Id")
	self.OffMeshLinks[link.Id] = link
	if self.NodeCount > 0 then
		self:_attachLink(link)
		self.Version += 1
		local affected: { number } = {}
		local nA = self:GetNearestNode(link.StartPosition, self.CellSize * 4)
		local nB = self:GetNearestNode(link.EndPosition, self.CellSize * 4)
		if nA then
			table.insert(affected, nA.ChunkKey)
		end
		if nB and (not nA or nB.ChunkKey ~= nA.ChunkKey) then
			table.insert(affected, nB.ChunkKey)
		end
		self.OnChunksUpdated:Fire(affected)
	end
end

function NavGraph:RemoveOffMeshLink(id: string)
	self:_detachLink(id)
	self.OffMeshLinks[id] = nil
	self.Version += 1
	self.OnChunksUpdated:Fire({})
end

function NavGraph:AddCostVolume(volume: CostModifierVolume)
	assert(volume and volume.Id, "CostModifierVolume must have an Id")
	self.CostVolumes[volume.Id] = volume
	local minP, maxP = getVolumeAABB(volume)
	self:MarkDirtyBounds(minP, maxP)
end

function NavGraph:RemoveCostVolume(id: string)
	local vol = self.CostVolumes[id]
	if not vol then
		return
	end
	local minP, maxP = getVolumeAABB(vol)
	self.CostVolumes[id] = nil
	self:MarkDirtyBounds(minP, maxP)
end

function NavGraph:Bake(yieldOnBudget: boolean?): number
	local startClock = os.clock()
	table.clear(self.Nodes)
	table.clear(self.Columns)
	table.clear(self.Chunks)
	table.clear(self._dirtyChunks)
	table.clear(self._bakedChunks)
	self._streamStamp = 0
	table.clear(self._linkEdgeRefs)
	self._nextNodeId = 1
	self.NodeCount = 0

	local minGX, minGZ = self:WorldToGrid(self.BoundsMin)
	local maxGX, maxGZ = self:WorldToGrid(self.BoundsMax)
	local shouldYield = (yieldOnBudget == true) and self.BakeYieldInterval > 0
	local yieldEvery = self.BakeYieldInterval

	local processed = 0
	for gx = minGX, maxGX do
		for gz = minGZ, maxGZ do
			self:_sampleColumn(gx, gz)
			processed += 1
			if shouldYield and processed % yieldEvery == 0 then
				task.wait()
			end
		end
	end

	processed = 0
	for _, node in pairs(self.Nodes) do
		self:_buildNodeEdges(node)
		processed += 1
		if shouldYield and processed % yieldEvery == 0 then
			task.wait()
		end
	end

	self:_reattachAllLinks()
	self:RebuildClearance()
	self.Version += 1

	local allChunks: { number } = {}
	for ck in pairs(self.Chunks) do
		table.insert(allChunks, ck)
	end
	self.OnChunksUpdated:Fire(allChunks)
	return (os.clock() - startClock) * 1000
end

function NavGraph:MarkDirtyBounds(cframeOrMin: CFrame | Vector3, sizeOrMax: Vector3)
	local minP: Vector3
	local maxP: Vector3
	if typeof(cframeOrMin) == "CFrame" then
		local cf = cframeOrMin :: CFrame
		local half = sizeOrMax * 0.5
		local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
		local ex = math.abs(r.X) * half.X + math.abs(u.X) * half.Y + math.abs(l.X) * half.Z
		local ey = math.abs(r.Y) * half.X + math.abs(u.Y) * half.Y + math.abs(l.Y) * half.Z
		local ez = math.abs(r.Z) * half.X + math.abs(u.Z) * half.Y + math.abs(l.Z) * half.Z
		local p = cf.Position
		minP = Vector3.new(p.X - ex, p.Y - ey, p.Z - ez)
		maxP = Vector3.new(p.X + ex, p.Y + ey, p.Z + ez)
	else
		local a = cframeOrMin :: Vector3
		local b = sizeOrMax
		minP = Vector3.new(math.min(a.X, b.X), math.min(a.Y, b.Y), math.min(a.Z, b.Z))
		maxP = Vector3.new(math.max(a.X, b.X), math.max(a.Y, b.Y), math.max(a.Z, b.Z))
	end

	-- Expand slightly by jump distance so nearby jump/wall edges refresh cleanly.
	local pad = math.max(self.CellSize, self.AgentRadius * 2)
	local minGX, minGZ = self:WorldToGrid(minP - Vector3.new(pad, 0, pad))
	local maxGX, maxGZ = self:WorldToGrid(maxP + Vector3.new(pad, 0, pad))

	local minCX, minCZ = self:GridToChunk(minGX, minGZ)
	local maxCX, maxCZ = self:GridToChunk(maxGX, maxGZ)

	for cx = minCX, maxCX do
		for cz = minCZ, maxCZ do
			self._dirtyChunks[pack2D(cx, cz)] = true
		end
	end
end

function NavGraph:UpdateDirtyChunks(yieldOnBudget: boolean?): number
	if next(self._dirtyChunks) == nil then
		return 0
	end

	local dirtyList: { number } = {}
	local dirtySet: { [number]: boolean } = {}
	for ck in pairs(self._dirtyChunks) do
		table.insert(dirtyList, ck)
		dirtySet[ck] = true
	end
	table.clear(self._dirtyChunks)

	local minBoundGX, minBoundGZ = self:WorldToGrid(self.BoundsMin)
	local maxBoundGX, maxBoundGZ = self:WorldToGrid(self.BoundsMax)
	local chunkSize = self.ChunkSize
	local shouldYield = (yieldOnBudget == true) and self.BakeYieldInterval > 0

	-- 1. Remove old nodes inside dirty chunks
	local toRemove: { number } = {}
	for _, ck in ipairs(dirtyList) do
		local chunk = self.Chunks[ck]
		if chunk then
			for id in pairs(chunk) do
				table.insert(toRemove, id)
			end
		end
	end
	for _, id in ipairs(toRemove) do
		self:_removeNode(id)
	end

	-- 2. Resample all columns inside dirty chunks
	local newNodes: { NavNode } = {}
	local processed = 0
	for _, ck in ipairs(dirtyList) do
		local cx, cz = unpack2D(ck)
		local startGX = math.max(cx * chunkSize, minBoundGX)
		local endGX = math.min((cx + 1) * chunkSize - 1, maxBoundGX)
		local startGZ = math.max(cz * chunkSize, minBoundGZ)
		local endGZ = math.min((cz + 1) * chunkSize - 1, maxBoundGZ)
		for gx = startGX, endGX do
			for gz = startGZ, endGZ do
				self:_sampleColumn(gx, gz)
				processed += 1
				if shouldYield and processed % self.BakeYieldInterval == 0 then
					task.wait()
				end
			end
		end
		local chunk = self.Chunks[ck]
		if chunk then
			for _, node in pairs(chunk) do
				table.insert(newNodes, node)
			end
		end
	end

	-- 3. Rebuild outgoing edges for all nodes in dirty chunks
	for _, node in ipairs(newNodes) do
		self:_buildNodeEdges(node)
	end

	-- 4. Reconnect ONLY seam nodes in adjacent non-dirty chunks within jump margin of dirty bounds
	local dirtyMinGX, dirtyMaxGX = math.huge, -math.huge
	local dirtyMinGZ, dirtyMaxGZ = math.huge, -math.huge
	for _, ck in ipairs(dirtyList) do
		local cx, cz = unpack2D(ck)
		local sGX = math.max(cx * chunkSize, minBoundGX)
		local eGX = math.min((cx + 1) * chunkSize - 1, maxBoundGX)
		local sGZ = math.max(cz * chunkSize, minBoundGZ)
		local eGZ = math.min((cz + 1) * chunkSize - 1, maxBoundGZ)
		if sGX < dirtyMinGX then dirtyMinGX = sGX end
		if eGX > dirtyMaxGX then dirtyMaxGX = eGX end
		if sGZ < dirtyMinGZ then dirtyMinGZ = sGZ end
		if eGZ > dirtyMaxGZ then dirtyMaxGZ = eGZ end
	end
	local seamMargin = math.max(2, math.ceil(self.MaxJumpDistance / self.CellSize))
	local padMinGX = dirtyMinGX - seamMargin
	local padMaxGX = dirtyMaxGX + seamMargin
	local padMinGZ = dirtyMinGZ - seamMargin
	local padMaxGZ = dirtyMaxGZ + seamMargin

	local neighborChunks: { [number]: boolean } = {}
	for _, ck in ipairs(dirtyList) do
		local cx, cz = unpack2D(ck)
		for dx = -1, 1 do
			for dz = -1, 1 do
				local nck = pack2D(cx + dx, cz + dz)
				if not dirtySet[nck] and self.Chunks[nck] then
					neighborChunks[nck] = true
				end
			end
		end
	end
	for nck in pairs(neighborChunks) do
		local chunk = self.Chunks[nck]
		if chunk then
			for _, node in pairs(chunk) do
				if node.GX >= padMinGX and node.GX <= padMaxGX and node.GZ >= padMinGZ and node.GZ <= padMaxGZ then
					self:_buildNodeEdges(node)
				end
			end
		end
	end

	self:_reattachAllLinks()
	self:RebuildClearance()
	self.Version += 1

	local affectedSet: { [number]: boolean } = {}
	for _, ck in ipairs(dirtyList) do
		affectedSet[ck] = true
	end
	for nck in pairs(neighborChunks) do
		affectedSet[nck] = true
	end
	local affected: { number } = {}
	for ck in pairs(affectedSet) do
		table.insert(affected, ck)
	end
	self.OnChunksUpdated:Fire(affected)
	return #dirtyList
end

function NavGraph:_evictStaleChunks(protectedSet: { [number]: boolean })
	local maxCached = self.MaxCachedChunks
	if maxCached <= 0 then
		return
	end
	local count = 0
	local candidates: { { Key: number, Stamp: number } } = {}
	for ck, stamp in pairs(self._bakedChunks) do
		count += 1
		if not protectedSet[ck] then
			table.insert(candidates, { Key = ck, Stamp = stamp })
		end
	end
	if count <= maxCached then
		return
	end
	table.sort(candidates, function(a, b)
		return a.Stamp < b.Stamp
	end)
	local toEvict = count - maxCached
	local evicted = 0
	local toRemove: { number } = {}
	for i = 1, #candidates do
		if evicted >= toEvict then
			break
		end
		local ck = candidates[i].Key
		local chunk = self.Chunks[ck]
		if chunk then
			for id in pairs(chunk) do
				table.insert(toRemove, id)
			end
		end
		self._bakedChunks[ck] = nil
		evicted += 1
	end
	for i = 1, #toRemove do
		self:_removeNode(toRemove[i])
	end
end

function NavGraph:_rebuildClearanceForChunks(chunkSet: { [number]: boolean })
	local queue: { NavNode } = {}
	local qHead = 1
	local maxClear = self.CellSize * 8

	for ck in pairs(chunkSet) do
		local chunk = self.Chunks[ck]
		if chunk then
			for _, node in pairs(chunk) do
				local walkCount = 0
				for _, e in ipairs(node.Edges) do
					if e.Action == "Walk" then
						walkCount += 1
					end
				end
				if walkCount < 8 then
					node.Clearance = self.CellSize * 0.5
					table.insert(queue, node)
				else
					node.Clearance = maxClear
				end
			end
		end
	end

	while qHead <= #queue do
		local cur = queue[qHead]
		qHead += 1
		local nextClear = cur.Clearance + self.CellSize
		if nextClear >= maxClear then
			continue
		end
		for _, e in ipairs(cur.Edges) do
			if e.Action == "Walk" then
				local nb = self.Nodes[e.To]
				if nb and chunkSet[nb.ChunkKey] and nextClear < nb.Clearance then
					nb.Clearance = nextClear
					table.insert(queue, nb)
				end
			end
		end
	end
end

function NavGraph:EnsureChunksBaked(chunkList: { { number } }, topY: number, bottomY: number): number
	self._streamStamp += 1
	local stamp = self._streamStamp
	local newChunks: { { number } } = {}
	local newSet: { [number]: boolean } = {}
	local protectedSet: { [number]: boolean } = {}

	for i = 1, #chunkList do
		local pair = chunkList[i]
		local cx, cz = pair[1], pair[2]
		local ck = pack2D(cx, cz)
		protectedSet[ck] = true
		if self._bakedChunks[ck] == nil then
			self._bakedChunks[ck] = stamp
			newSet[ck] = true
			table.insert(newChunks, { cx, cz, ck })
		else
			self._bakedChunks[ck] = stamp
		end
	end

	if #newChunks == 0 then
		return 0
	end

	local chunkSize = self.ChunkSize
	local newNodes: { NavNode } = {}
	local minGX, maxGX = math.huge, -math.huge
	local minGZ, maxGZ = math.huge, -math.huge

	for i = 1, #newChunks do
		local info = newChunks[i]
		local cx, cz, ck = info[1], info[2], info[3]
		local startGX = cx * chunkSize
		local endGX = (cx + 1) * chunkSize - 1
		local startGZ = cz * chunkSize
		local endGZ = (cz + 1) * chunkSize - 1
		if startGX < minGX then minGX = startGX end
		if endGX > maxGX then maxGX = endGX end
		if startGZ < minGZ then minGZ = startGZ end
		if endGZ > maxGZ then maxGZ = endGZ end
		for gx = startGX, endGX do
			for gz = startGZ, endGZ do
				self:_sampleColumn(gx, gz, topY, bottomY)
			end
		end
		local chunk = self.Chunks[ck]
		if chunk then
			for _, node in pairs(chunk) do
				table.insert(newNodes, node)
			end
		end
	end

	for i = 1, #newNodes do
		self:_buildNodeEdges(newNodes[i])
	end

	-- Reconnect seam nodes in adjacent already-baked chunks
	local seamMargin = math.max(2, math.ceil(self.MaxJumpDistance / self.CellSize))
	local padMinGX = minGX - seamMargin
	local padMaxGX = maxGX + seamMargin
	local padMinGZ = minGZ - seamMargin
	local padMaxGZ = maxGZ + seamMargin

	local neighborSet: { [number]: boolean } = {}
	local clearSet: { [number]: boolean } = {}
	for i = 1, #newChunks do
		local cx, cz, ck = newChunks[i][1], newChunks[i][2], newChunks[i][3]
		clearSet[ck] = true
		for dx = -1, 1 do
			for dz = -1, 1 do
				local nck = pack2D(cx + dx, cz + dz)
				protectedSet[nck] = true
				if not newSet[nck] and self.Chunks[nck] then
					neighborSet[nck] = true
					clearSet[nck] = true
				end
			end
		end
	end

	for nck in pairs(neighborSet) do
		local chunk = self.Chunks[nck]
		if chunk then
			for _, node in pairs(chunk) do
				if node.GX >= padMinGX and node.GX <= padMaxGX and node.GZ >= padMinGZ and node.GZ <= padMaxGZ then
					self:_buildNodeEdges(node)
				end
			end
		end
	end

	self:_rebuildClearanceForChunks(clearSet)
	self:_reattachAllLinks()
	self:_evictStaleChunks(protectedSet)
	self.Version += 1

	local affected: { number } = {}
	for ck in pairs(clearSet) do
		table.insert(affected, ck)
	end
	self.OnChunksUpdated:Fire(affected)
	return #newChunks
end

function NavGraph:EnsureRegionBaked(minPos: Vector3, maxPos: Vector3): number
	local minGX, minGZ = self:WorldToGrid(minPos)
	local maxGX, maxGZ = self:WorldToGrid(maxPos)
	local minCX, minCZ = self:GridToChunk(minGX, minGZ)
	local maxCX, maxCZ = self:GridToChunk(maxGX, maxGZ)
	local list: { { number } } = {}
	for cx = minCX, maxCX do
		for cz = minCZ, maxCZ do
			table.insert(list, { cx, cz })
		end
	end
	local topY = math.max(minPos.Y, maxPos.Y) + self.StreamVerticalPadding
	local botY = math.min(minPos.Y, maxPos.Y) - self.StreamVerticalPadding
	return self:EnsureChunksBaked(list, topY, botY)
end

function NavGraph:EnsureCorridorBaked(
	startPos: Vector3,
	goalPos: Vector3,
	halfWidth: number?,
	maxHorizon: number?
): (Vector3, number)
	local horizon = maxHorizon or 128
	local hw = halfWidth or 32
	local dx = goalPos.X - startPos.X
	local dz = goalPos.Z - startPos.Z
	local flatDist = math.sqrt(dx * dx + dz * dz)

	local effectiveGoal = goalPos
	if flatDist > horizon then
		local scale = horizon / flatDist
		effectiveGoal = Vector3.new(
			startPos.X + dx * scale,
			startPos.Y + (goalPos.Y - startPos.Y) * scale,
			startPos.Z + dz * scale
		)
	end

	local chunkWorld = self.ChunkSize * self.CellSize
	local stepLen = math.max(chunkWorld * 0.5, 12)
	local segDx = effectiveGoal.X - startPos.X
	local segDz = effectiveGoal.Z - startPos.Z
	local segDist = math.sqrt(segDx * segDx + segDz * segDz)
	local steps = math.max(1, math.ceil(segDist / stepLen))

	local seen: { [number]: boolean } = {}
	local chunkList: { { number } } = {}
	for s = 0, steps do
		local alpha = s / steps
		local px = startPos.X + segDx * alpha
		local pz = startPos.Z + segDz * alpha
		local minGX, minGZ = self:WorldToGrid(Vector3.new(px - hw, 0, pz - hw))
		local maxGX, maxGZ = self:WorldToGrid(Vector3.new(px + hw, 0, pz + hw))
		local minCX, minCZ = self:GridToChunk(minGX, minGZ)
		local maxCX, maxCZ = self:GridToChunk(maxGX, maxGZ)
		for cx = minCX, maxCX do
			for cz = minCZ, maxCZ do
				local ck = pack2D(cx, cz)
				if not seen[ck] then
					seen[ck] = true
					table.insert(chunkList, { cx, cz })
				end
			end
		end
	end

	local topY = math.max(startPos.Y, effectiveGoal.Y) + self.StreamVerticalPadding
	local botY = math.min(startPos.Y, effectiveGoal.Y) - self.StreamVerticalPadding
	local newlyBaked = self:EnsureChunksBaked(chunkList, topY, botY)

	-- Snap horizon goal to nearest walkable baked node (avoids InvalidEndpoints over gaps/buildings)
	local nearest = self:GetNearestNode(effectiveGoal, math.max(hw, 24))
	if nearest then
		return nearest.Position, newlyBaked
	end

	local bestNode: NavNode? = nil
	local bestDistSq = math.huge
	for ck in pairs(seen) do
		local chunk = self.Chunks[ck]
		if chunk then
			for _, node in pairs(chunk) do
				local ndx = node.Position.X - goalPos.X
				local ndz = node.Position.Z - goalPos.Z
				local dSq = ndx * ndx + ndz * ndz
				if dSq < bestDistSq then
					bestDistSq = dSq
					bestNode = node
				end
			end
		end
	end
	if bestNode then
		return bestNode.Position, newlyBaked
	end
	return effectiveGoal, newlyBaked
end

function NavGraph:GetNearestNode(
	position: Vector3,
	maxSearchRadius: number?,
	agentProfile: AgentProfile?
): NavNode?
	local radius = maxSearchRadius or (self.CellSize * 4)
	local cellRadius = math.max(1, math.ceil(radius / self.CellSize))
	local centerGX, centerGZ = self:WorldToGrid(position)
	local reqClear = if agentProfile then agentProfile.Radius else 0

	local bestNode: NavNode? = nil
	local bestDistSq = math.huge
	local bestFallback: NavNode? = nil
	local bestFallbackSq = math.huge

	for r = 0, cellRadius do
		local foundAtRing = false
		for dx = -r, r do
			for dz = -r, r do
				if r == 0 or math.abs(dx) == r or math.abs(dz) == r then
					local col = self.Columns[pack2D(centerGX + dx, centerGZ + dz)]
					if col then
						for i = 1, #col do
							local node = col[i]
							local diff = node.Position - position
							local dSq = diff.X * diff.X + diff.Y * diff.Y * 1.5 + diff.Z * diff.Z
							if dSq < bestFallbackSq then
								bestFallbackSq = dSq
								bestFallback = node
							end
							if node.Clearance >= reqClear and dSq < bestDistSq then
								bestDistSq = dSq
								bestNode = node
								foundAtRing = true
							end
						end
					end
				end
			end
		end
		-- Stop early once we have a solid match on a closer ring.
		if foundAtRing and bestDistSq <= (self.CellSize * 2) ^ 2 then
			return bestNode
		end
	end

	return bestNode or bestFallback
end

function NavGraph:HasWalkLineOfSight(
	fromNode: NavNode,
	toNode: NavNode,
	agentProfile: AgentProfile?
): boolean
	if fromNode.Id == toNode.Id then
		return true
	end

	-- Fast path: direct Walk edge exists!
	local reqClear = if agentProfile then agentProfile.Radius else 0
	local maxAllowedCost = math.min(fromNode.BaseCost, toNode.BaseCost) + 0.01
	if (fromNode :: any)._walkAdj[toNode.Id] then
		if toNode.BaseCost > maxAllowedCost then
			return false
		end
		return reqClear <= 0 or toNode.Clearance >= reqClear
	end

	local fPos = fromNode.Position
	local tPos = toNode.Position
	local totalHoriz = math.sqrt((tPos.X - fPos.X) ^ 2 + (tPos.Z - fPos.Z) ^ 2)
	if totalHoriz < 0.05 then
		return false
	end

	-- Reject if overall segment slope exceeds walkable limit.
	if math.abs(tPos.Y - fPos.Y) > totalHoriz * self._tanMaxSlope + self.StepHeight then
		return false
	end

	-- Zero-raycast 1-cell Bresenham traversal verifying baked Walk adjacency at every step!
	local x0, z0 = fromNode.GX, fromNode.GZ
	local x1, z1 = toNode.GX, toNode.GZ
	local dx = math.abs(x1 - x0)
	local dz = math.abs(z1 - z0)
	local sx = if x0 < x1 then 1 elseif x0 > x1 then -1 else 0
	local sz = if z0 < z1 then 1 elseif z0 > z1 then -1 else 0
	local err = dx - dz
	local totalSteps = math.max(dx, dz, 1)
	local columns = self.Columns
	local fY, tY = fPos.Y, tPos.Y
	local maxStep = math.max(self.StepHeight, self.CellSize * self._tanMaxSlope + 0.6)

	local prevNode: any = fromNode
	local cx, cz = x0, z0
	local stepCount = 0

	while cx ~= x1 or cz ~= z1 do
		local e2 = err * 2
		if e2 > -dz then
			err -= dz
			cx += sx
		end
		if e2 < dx then
			err += dx
			cz += sz
		end
		stepCount += 1

		local col = columns[pack2D(cx, cz)]
		if not col then
			return false
		end

		local alpha = math.min(stepCount / totalSteps, 1)
		local targetY = fY + (tY - fY) * alpha
		local prevAdj = prevNode._walkAdj
		local best: any = nil
		local bestDy = math.huge

		for i = 1, #col do
			local cand: any = col[i]
			if prevAdj[cand.Id] then
				local cdy = math.abs(cand.Position.Y - targetY)
				if cdy <= maxStep and cdy < bestDy then
					bestDy = cdy
					best = cand
				end
			end
		end

		if not best then
			return false
		end
		if best.BaseCost > maxAllowedCost then
			return false
		end
		if reqClear > 0 and best.Clearance < reqClear then
			return false
		end
		prevNode = best
	end

	return prevNode.Id == toNode.Id
end

function NavGraph:GetStats()
	local edgeCount = 0
	for _, node in pairs(self.Nodes) do
		edgeCount += #node.Edges
	end
	local chunkCount = 0
	for _ in pairs(self.Chunks) do
		chunkCount += 1
	end
	local linkCount = 0
	for _ in pairs(self.OffMeshLinks) do
		linkCount += 1
	end
	return {
		NodeCount = self.NodeCount,
		EdgeCount = edgeCount,
		ChunkCount = chunkCount,
		OffMeshLinkCount = linkCount,
		Version = self.Version,
	}
end

function NavGraph:Destroy()
	self.OnChunksUpdated:Destroy()
	table.clear(self.Nodes)
	table.clear(self.Columns)
	table.clear(self.Chunks)
	table.clear(self._dirtyChunks)
	table.clear(self._bakedChunks)
	table.clear(self.OffMeshLinks)
	table.clear(self.CostVolumes)
	table.clear(self._linkEdgeRefs)
end

return NavGraph

