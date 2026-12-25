--[[
	AdvancedPathfinding — Standalone FollowCharacter Loadstring Bundle
	Zero PathfindingService · Zero deprecated Roblox APIs · Universal Whole-Map Streaming

	Usage:
		local Follow = loadstring(game:HttpGet("https://raw.githubusercontent.com/cmo529/AdvancedPathfinding/main/dist/FollowCharacter.luau"))()
		-- Or locally:
		-- local Follow = loadstring(readfile("dist/FollowCharacter.luau"))()

		local handle = Follow("TargetPlayerName", {
			StopDistance = 4.5,
			FaceTarget = false,
			ShowPath = true,
			HorizonDistance = 128,
			CorridorWidth = 32,
		})

		-- Control methods:
		-- handle.SetTarget("OtherPlayer")
		-- handle.SetFaceTarget(true)
		-- handle.Pause() / handle.Resume()
		-- handle.Destroy()
		-- Follow.StopAll()
]]

local __AP_MODULES = {}
local __AP_CACHE = {}
local __AP_NODES = {}

local function __apEnsureNode(path)
	if __AP_NODES[path] then
		return __AP_NODES[path]
	end
	local segs = string.split(path, ".")
	local cur = __AP_NODES[""]
	local built = ""
	for i, seg in ipairs(segs) do
		built = if built == "" then seg else (built .. "." .. seg)
		if not cur[seg] then
			local node = setmetatable({
				Name = seg,
				Parent = cur,
				__path = built,
			}, {
				__index = function(self, key)
					return rawget(self, key)
				end,
			})
			cur[seg] = node
			__AP_NODES[built] = node
		end
		cur = cur[seg]
	end
	return cur
end

__AP_NODES[""] = { Name = "AdvancedPathfinding", __path = "" }

local function __apRequire(target)
	local path = if type(target) == "table" then target.__path else tostring(target)
	if __AP_CACHE[path] ~= nil then
		return __AP_CACHE[path]
	end
	local loader = __AP_MODULES[path]
	assert(loader, "[AdvancedPathfinding] Missing embedded module: " .. tostring(path))
	local result = loader(__apEnsureNode(path), __apRequire)
	__AP_CACHE[path] = result
	return result
end

__apEnsureNode("Types")
__AP_MODULES["Types"] = function(script, require)
--[[
	AdvancedPathfinding.Types
	Shared strict Luau type definitions for the entire pathfinding system.
]]

type ActionType = "Walk" | "Jump" | "Drop" | "Link" | "Climb"
type AlgorithmType = "AStar" | "WeightedAStar" | "BidirectionalAStar" | "ThetaStar" | "HPA"
type PathStatus = "Success" | "Partial" | "NoPath" | "Cancelled" | "InvalidEndpoints"

type AgentProfile = {
	Radius: number,
	Height: number,
	StepHeight: number,
	MaxSlopeAngle: number,
	MaxJumpDistance: number,
	MaxJumpHeight: number,
	MaxDropHeight: number,
	CanJump: boolean,
	CanDrop: boolean,
	CanUseLinks: boolean,
	WallClearanceWeight: number,
	CostMultipliers: { [string]: number }?,
}

type NavEdge = {
	From: number,
	To: number,
	Cost: number,
	Distance: number,
	Action: ActionType,
	LinkId: string?,
	Metadata: { [string]: any }?,
}

type NavNode = {
	Id: number,
	GX: number,
	GZ: number,
	Layer: number,
	ChunkKey: number,
	Position: Vector3,
	Normal: Vector3,
	BaseCost: number,
	CostTag: string?,
	Clearance: number,
	Edges: { NavEdge },
	IncomingEdges: { NavEdge },
}

type OffMeshLink = {
	Id: string,
	StartPosition: Vector3,
	EndPosition: Vector3,
	Bidirectional: boolean,
	Cost: number?,
	Action: ActionType,
	Tag: string?,
	Metadata: { [string]: any }?,
}

type CostModifierVolume = {
	Id: string,
	CFrame: CFrame,
	Size: Vector3,
	CostMultiplier: number,
	Tag: string?,
	Impassable: boolean?,
}

type Waypoint = {
	Position: Vector3,
	Action: ActionType,
	NodeId: number?,
	LinkId: string?,
	Metadata: { [string]: any }?,
}

type QueryOptions = {
	Algorithm: AlgorithmType?,
	Weight: number?,
	AgentProfile: AgentProfile?,
	MaxNodesExpanded: number?,
	AllowPartialPath: boolean?,
	SmoothPath: boolean?,
	SmoothCorners: boolean?,
	CornerSubdivisions: number?,
	TimeBudgetMs: number?,
	YieldOnBudget: boolean?,
	ExcludeTags: { [string]: boolean }?,
	MoveSpeed: number?,
	DynamicCostFn: ((node: NavNode, edge: NavEdge, arrivalTime: number?) -> number?)?,
	HierarchicalGraph: any?,
	CancelToken: { IsCancelled: boolean }?,
}

type QueryStats = {
	Algorithm: string,
	Status: PathStatus,
	NodesExpanded: number,
	SearchTimeMs: number,
	SmoothTimeMs: number,
	PathLength: number,
	RawWaypointCount: number,
	FinalWaypointCount: number,
	UsedHPA: boolean,
}

type PathResult = {
	Status: PathStatus,
	Waypoints: { Waypoint },
	RawWaypoints: { Waypoint },
	TotalCost: number,
	Stats: QueryStats,
}

type NavGraphConfig = {
	BoundsMin: Vector3?,
	BoundsMax: Vector3?,
	CellSize: number?,
	ChunkSize: number?,
	AgentRadius: number?,
	AgentHeight: number?,
	StepHeight: number?,
	MaxSlopeAngle: number?,
	MaxJumpDistance: number?,
	MaxJumpHeight: number?,
	MaxDropHeight: number?,
	MaxLayersPerColumn: number?,
	Gravity: number?,
	MoveSpeed: number?,
	MaxJumpHorizSpeed: number?,
	RaycastParams: RaycastParams?,
	OverlapParams: OverlapParams?,
	IgnoreInstances: { Instance }?,
	MaterialCosts: { [Enum.Material]: number }?,
	TagCosts: { [string]: number }?,
	ImpassableTags: { [string]: boolean }?,
	BakeYieldInterval: number?,
	Streaming: boolean?,
	MaxCachedChunks: number?,
	StreamVerticalPadding: number?,
}

type MoverAdapter = {
	GetPosition: () -> Vector3,
	GetVelocity: () -> Vector3,
	MoveTo: (targetPos: Vector3) -> (),
	Jump: () -> (),
	Teleport: (targetPos: Vector3) -> (),
	Stop: () -> (),
	LaunchBallistic: ((velocity: Vector3) -> ())?,
	SteerAirborne: ((targetPos: Vector3, desiredVel: Vector3) -> ())?,
	IsGrounded: (() -> boolean)?,
	SetFaceDirection: ((flatDir: Vector3?) -> ())?,
}

local Types = {}

Types.Actions = {
	Walk = "Walk" :: ActionType,
	Jump = "Jump" :: ActionType,
	Drop = "Drop" :: ActionType,
	Link = "Link" :: ActionType,
	Climb = "Climb" :: ActionType,
}

Types.Algorithms = {
	AStar = "AStar" :: AlgorithmType,
	WeightedAStar = "WeightedAStar" :: AlgorithmType,
	BidirectionalAStar = "BidirectionalAStar" :: AlgorithmType,
	ThetaStar = "ThetaStar" :: AlgorithmType,
	HPA = "HPA" :: AlgorithmType,
}

Types.Statuses = {
	Success = "Success" :: PathStatus,
	Partial = "Partial" :: PathStatus,
	NoPath = "NoPath" :: PathStatus,
	Cancelled = "Cancelled" :: PathStatus,
	InvalidEndpoints = "InvalidEndpoints" :: PathStatus,
}

return Types
end

__apEnsureNode("Signal")
__AP_MODULES["Signal"] = function(script, require)
--[[
	AdvancedPathfinding.Signal
	Lightweight, re-entrant-safe pure Luau signal implementation.
]]

type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

type Signal<T...> = {
	Connect: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Once: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Wait: (self: Signal<T...>) -> T...,
	Fire: (self: Signal<T...>, T...) -> (),
	DisconnectAll: (self: Signal<T...>) -> (),
	Destroy: (self: Signal<T...>) -> (),
}

type InternalConnection = {
	Connected: boolean,
	Fn: (...any) -> (),
	Signal: any,
	Disconnect: (self: InternalConnection) -> (),
}

local Signal = {}
Signal.__index = Signal

function Signal.new<T...>(): Signal<T...>
	local self = setmetatable({
		_connections = {} :: { InternalConnection },
		_destroyed = false,
	}, Signal)
	return (self :: any) :: Signal<T...>
end

function Signal:Connect(fn: (...any) -> ()): Connection
	assert(type(fn) == "function", "Signal:Connect expects a function")
	local conn: InternalConnection
	conn = {
		Connected = true,
		Fn = fn,
		Signal = self,
		Disconnect = function(c: InternalConnection)
			if not c.Connected then
				return
			end
			c.Connected = false
			local list = c.Signal._connections
			if list then
				for i = #list, 1, -1 do
					if list[i] == c then
						table.remove(list, i)
						break
					end
				end
			end
		end,
	}
	if not self._destroyed then
		table.insert(self._connections, conn)
	else
		conn.Connected = false
	end
	return (conn :: any) :: Connection
end

function Signal:Once(fn: (...any) -> ()): Connection
	local conn: Connection
	conn = self:Connect(function(...)
		if conn.Connected then
			conn:Disconnect()
		end
		fn(...)
	end)
	return conn
end

function Signal:Wait(): ...any
	local thread = coroutine.running()
	local conn: Connection
	conn = self:Connect(function(...)
		if conn.Connected then
			conn:Disconnect()
		end
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

function Signal:Fire(...: any)
	if self._destroyed or #self._connections == 0 then
		return
	end
	-- Snapshot listeners so disconnecting inside callbacks never skips elements.
	local snapshot = table.clone(self._connections)
	for i = 1, #snapshot do
		local conn = snapshot[i]
		if conn.Connected then
			task.spawn(conn.Fn, ...)
		end
	end
end

function Signal:DisconnectAll()
	local list = self._connections
	for i = #list, 1, -1 do
		list[i].Connected = false
		list[i] = nil
	end
end

function Signal:Destroy()
	self._destroyed = true
	self:DisconnectAll()
end

return Signal
end

__apEnsureNode("DataStructures.BinaryHeap")
__AP_MODULES["DataStructures.BinaryHeap"] = function(script, require)
--[[
	AdvancedPathfinding.DataStructures.BinaryHeap
	Indexed binary min-heap with O(log n) Push, Pop, DecreaseKey, and UpdateOrPush.
	Uses an internal index map to guarantee zero duplicate entries per item key.
]]

type BinaryHeap = {
	Push: (self: BinaryHeap, item: number, priority: number) -> (),
	Pop: (self: BinaryHeap) -> (number?, number?),
	Peek: (self: BinaryHeap) -> (number?, number?),
	DecreaseKey: (self: BinaryHeap, item: number, newPriority: number) -> boolean,
	UpdateOrPush: (self: BinaryHeap, item: number, priority: number) -> (),
	Contains: (self: BinaryHeap, item: number) -> boolean,
	Size: (self: BinaryHeap) -> number,
	IsEmpty: (self: BinaryHeap) -> boolean,
	Clear: (self: BinaryHeap) -> (),
}

local BinaryHeap = {}
BinaryHeap.__index = BinaryHeap

function BinaryHeap.new(): BinaryHeap
	local self = setmetatable({
		_items = {} :: { number },
		_priorities = {} :: { number },
		_indexMap = {} :: { [number]: number },
		_size = 0,
	}, BinaryHeap)
	return (self :: any) :: BinaryHeap
end

local function siftUp(self: any, idx: number)
	local items = self._items
	local priorities = self._priorities
	local indexMap = self._indexMap

	local item = items[idx]
	local priority = priorities[idx]

	while idx > 1 do
		local parentIdx = idx // 2
		local parentPriority = priorities[parentIdx]
		if priority >= parentPriority then
			break
		end
		local parentItem = items[parentIdx]
		items[idx] = parentItem
		priorities[idx] = parentPriority
		indexMap[parentItem] = idx
		idx = parentIdx
	end

	items[idx] = item
	priorities[idx] = priority
	indexMap[item] = idx
end

local function siftDown(self: any, idx: number)
	local items = self._items
	local priorities = self._priorities
	local indexMap = self._indexMap
	local size = self._size

	local item = items[idx]
	local priority = priorities[idx]

	while true do
		local left = idx * 2
		if left > size then
			break
		end
		local right = left + 1
		local smallest = left
		local smallestPriority = priorities[left]
		if right <= size and priorities[right] < smallestPriority then
			smallest = right
			smallestPriority = priorities[right]
		end
		if priority <= smallestPriority then
			break
		end
		local childItem = items[smallest]
		items[idx] = childItem
		priorities[idx] = smallestPriority
		indexMap[childItem] = idx
		idx = smallest
	end

	items[idx] = item
	priorities[idx] = priority
	indexMap[item] = idx
end

function BinaryHeap:Push(item: number, priority: number)
	if self._indexMap[item] ~= nil then
		self:UpdateOrPush(item, priority)
		return
	end
	local size = self._size + 1
	self._size = size
	self._items[size] = item
	self._priorities[size] = priority
	self._indexMap[item] = size
	siftUp(self, size)
end

function BinaryHeap:Pop(): (number?, number?)
	local size = self._size
	if size == 0 then
		return nil, nil
	end
	local items = self._items
	local priorities = self._priorities
	local indexMap = self._indexMap

	local topItem = items[1]
	local topPriority = priorities[1]
	indexMap[topItem] = nil

	if size == 1 then
		items[1] = nil
		priorities[1] = nil
		self._size = 0
		return topItem, topPriority
	end

	local lastItem = items[size]
	local lastPriority = priorities[size]
	items[size] = nil
	priorities[size] = nil
	self._size = size - 1

	items[1] = lastItem
	priorities[1] = lastPriority
	indexMap[lastItem] = 1
	siftDown(self, 1)

	return topItem, topPriority
end

function BinaryHeap:Peek(): (number?, number?)
	if self._size == 0 then
		return nil, nil
	end
	return self._items[1], self._priorities[1]
end

function BinaryHeap:DecreaseKey(item: number, newPriority: number): boolean
	local idx = self._indexMap[item]
	if idx == nil then
		return false
	end
	if newPriority < self._priorities[idx] then
		self._priorities[idx] = newPriority
		siftUp(self, idx)
		return true
	end
	return false
end

function BinaryHeap:UpdateOrPush(item: number, priority: number)
	local idx = self._indexMap[item]
	if idx == nil then
		self:Push(item, priority)
		return
	end
	local oldPriority = self._priorities[idx]
	if priority == oldPriority then
		return
	end
	self._priorities[idx] = priority
	if priority < oldPriority then
		siftUp(self, idx)
	else
		siftDown(self, idx)
	end
end

function BinaryHeap:Contains(item: number): boolean
	return self._indexMap[item] ~= nil
end

function BinaryHeap:Size(): number
	return self._size
end

function BinaryHeap:IsEmpty(): boolean
	return self._size == 0
end

function BinaryHeap:Clear()
	table.clear(self._items)
	table.clear(self._priorities)
	table.clear(self._indexMap)
	self._size = 0
end

return BinaryHeap
end

__apEnsureNode("DataStructures.SpatialHash")
__AP_MODULES["DataStructures.SpatialHash"] = function(script, require)
--[[
	AdvancedPathfinding.DataStructures.SpatialHash
	Fast 3D spatial hash using nested integer buckets (no string allocations).
]]

type Entry = {
	Id: any,
	Position: Vector3,
	Radius: number,
	MinCX: number,
	MaxCX: number,
	MinCY: number,
	MaxCY: number,
	MinCZ: number,
	MaxCZ: number,
}

type SpatialHash = {
	CellSize: number,
	Insert: (self: SpatialHash, id: any, position: Vector3, radius: number?) -> (),
	Update: (self: SpatialHash, id: any, newPosition: Vector3, radius: number?) -> (),
	Remove: (self: SpatialHash, id: any) -> (),
	QueryRadius: (self: SpatialHash, position: Vector3, radius: number, outBuffer: { any }?) -> { any },
	QueryAABB: (self: SpatialHash, minPos: Vector3, maxPos: Vector3, outBuffer: { any }?) -> { any },
	Clear: (self: SpatialHash) -> (),
}

local SpatialHash = {}
SpatialHash.__index = SpatialHash

function SpatialHash.new(cellSize: number?): SpatialHash
	local cs = cellSize or 8
	assert(cs > 0, "SpatialHash cellSize must be > 0")
	local self = setmetatable({
		CellSize = cs,
		_invCell = 1 / cs,
		_buckets = {} :: { [number]: { [number]: { [number]: { [any]: Entry } } } },
		_entries = {} :: { [any]: Entry },
		_queryStamp = 0,
		_seen = {} :: { [any]: number },
	}, SpatialHash)
	return (self :: any) :: SpatialHash
end

local function insertIntoCells(self: any, entry: Entry)
	local buckets = self._buckets
	local id = entry.Id
	for cx = entry.MinCX, entry.MaxCX do
		local by = buckets[cx]
		if not by then
			by = {}
			buckets[cx] = by
		end
		for cy = entry.MinCY, entry.MaxCY do
			local bz = by[cy]
			if not bz then
				bz = {}
				by[cy] = bz
			end
			for cz = entry.MinCZ, entry.MaxCZ do
				local cell = bz[cz]
				if not cell then
					cell = {}
					bz[cz] = cell
				end
				cell[id] = entry
			end
		end
	end
end

local function removeFromCells(self: any, entry: Entry)
	local buckets = self._buckets
	local id = entry.Id
	for cx = entry.MinCX, entry.MaxCX do
		local by = buckets[cx]
		if by then
			for cy = entry.MinCY, entry.MaxCY do
				local bz = by[cy]
				if bz then
					for cz = entry.MinCZ, entry.MaxCZ do
						local cell = bz[cz]
						if cell then
							cell[id] = nil
							if next(cell) == nil then
								bz[cz] = nil
							end
						end
					end
					if next(bz) == nil then
						by[cy] = nil
					end
				end
			end
			if next(by) == nil then
				buckets[cx] = nil
			end
		end
	end
end

function SpatialHash:Insert(id: any, position: Vector3, radius: number?)
	if self._entries[id] ~= nil then
		self:Update(id, position, radius)
		return
	end
	local r = math.max(radius or 0, 0)
	local inv = self._invCell
	local entry: Entry = {
		Id = id,
		Position = position,
		Radius = r,
		MinCX = math.floor((position.X - r) * inv),
		MaxCX = math.floor((position.X + r) * inv),
		MinCY = math.floor((position.Y - r) * inv),
		MaxCY = math.floor((position.Y + r) * inv),
		MinCZ = math.floor((position.Z - r) * inv),
		MaxCZ = math.floor((position.Z + r) * inv),
	}
	self._entries[id] = entry
	insertIntoCells(self, entry)
end

function SpatialHash:Update(id: any, newPosition: Vector3, radius: number?)
	local existing: Entry? = self._entries[id]
	if not existing then
		self:Insert(id, newPosition, radius)
		return
	end
	local r = if radius ~= nil then math.max(radius, 0) else existing.Radius
	local inv = self._invCell
	local minCX = math.floor((newPosition.X - r) * inv)
	local maxCX = math.floor((newPosition.X + r) * inv)
	local minCY = math.floor((newPosition.Y - r) * inv)
	local maxCY = math.floor((newPosition.Y + r) * inv)
	local minCZ = math.floor((newPosition.Z - r) * inv)
	local maxCZ = math.floor((newPosition.Z + r) * inv)

	existing.Position = newPosition
	existing.Radius = r

	if minCX == existing.MinCX and maxCX == existing.MaxCX
		and minCY == existing.MinCY and maxCY == existing.MaxCY
		and minCZ == existing.MinCZ and maxCZ == existing.MaxCZ then
		return
	end

	removeFromCells(self, existing)
	existing.MinCX = minCX
	existing.MaxCX = maxCX
	existing.MinCY = minCY
	existing.MaxCY = maxCY
	existing.MinCZ = minCZ
	existing.MaxCZ = maxCZ
	insertIntoCells(self, existing)
end

function SpatialHash:Remove(id: any)
	local existing: Entry? = self._entries[id]
	if not existing then
		return
	end
	removeFromCells(self, existing)
	self._entries[id] = nil
end

function SpatialHash:QueryRadius(position: Vector3, radius: number, outBuffer: { any }?): { any }
	local results = outBuffer or {}
	table.clear(results)
	local r = math.max(radius, 0)
	local inv = self._invCell
	local minCX = math.floor((position.X - r) * inv)
	local maxCX = math.floor((position.X + r) * inv)
	local minCY = math.floor((position.Y - r) * inv)
	local maxCY = math.floor((position.Y + r) * inv)
	local minCZ = math.floor((position.Z - r) * inv)
	local maxCZ = math.floor((position.Z + r) * inv)

	local stamp = self._queryStamp + 1
	self._queryStamp = stamp
	local seen = self._seen
	local buckets = self._buckets
	local px, py, pz = position.X, position.Y, position.Z

	for cx = minCX, maxCX do
		local by = buckets[cx]
		if by then
			for cy = minCY, maxCY do
				local bz = by[cy]
				if bz then
					for cz = minCZ, maxCZ do
						local cell = bz[cz]
						if cell then
							for id, entry in pairs(cell) do
								if seen[id] ~= stamp then
									seen[id] = stamp
									local ep = entry.Position
									local dx = ep.X - px
									local dy = ep.Y - py
									local dz = ep.Z - pz
									local maxD = r + entry.Radius
									if dx * dx + dy * dy + dz * dz <= maxD * maxD then
										table.insert(results, id)
									end
								end
							end
						end
					end
				end
			end
		end
	end
	return results
end

function SpatialHash:QueryAABB(minPos: Vector3, maxPos: Vector3, outBuffer: { any }?): { any }
	local results = outBuffer or {}
	table.clear(results)
	local inv = self._invCell
	local minCX = math.floor(minPos.X * inv)
	local maxCX = math.floor(maxPos.X * inv)
	local minCY = math.floor(minPos.Y * inv)
	local maxCY = math.floor(maxPos.Y * inv)
	local minCZ = math.floor(minPos.Z * inv)
	local maxCZ = math.floor(maxPos.Z * inv)

	local stamp = self._queryStamp + 1
	self._queryStamp = stamp
	local seen = self._seen
	local buckets = self._buckets

	for cx = minCX, maxCX do
		local by = buckets[cx]
		if by then
			for cy = minCY, maxCY do
				local bz = by[cy]
				if bz then
					for cz = minCZ, maxCZ do
						local cell = bz[cz]
						if cell then
							for id, entry in pairs(cell) do
								if seen[id] ~= stamp then
									seen[id] = stamp
									local p = entry.Position
									local er = entry.Radius
									if p.X + er >= minPos.X and p.X - er <= maxPos.X
										and p.Y + er >= minPos.Y and p.Y - er <= maxPos.Y
										and p.Z + er >= minPos.Z and p.Z - er <= maxPos.Z then
										table.insert(results, id)
									end
								end
							end
						end
					end
				end
			end
		end
	end
	return results
end

function SpatialHash:Clear()
	table.clear(self._buckets)
	table.clear(self._entries)
	table.clear(self._seen)
	self._queryStamp = 0
end

return SpatialHash
end

__apEnsureNode("Core.NavGraph")
__AP_MODULES["Core.NavGraph"] = function(script, require)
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

end

__apEnsureNode("Solvers.AStar")
__AP_MODULES["Solvers.AStar"] = function(script, require)
--[[
	AdvancedPathfinding.Solvers.AStar
	High-performance multi-algorithm graph solver:
	  - AStar (optimal, weight = 1.0)
	  - WeightedAStar (bounded-suboptimal, faster)
	  - ThetaStar (any-angle line-of-sight parent relaxation)
	  - BidirectionalAStar (directed-edge safe forward + backward search)
	Supports reusable generation-stamped SearchContext, agent profiles, partial paths,
	time-slicing budget with optional yielding, and cancellation tokens.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)
local BinaryHeap = require(Root.DataStructures.BinaryHeap)

type ActionType = Types.ActionType
type AgentProfile = Types.AgentProfile
type NavNode = Types.NavNode
type NavEdge = Types.NavEdge
type Waypoint = Types.Waypoint
type QueryOptions = Types.QueryOptions
type PathResult = Types.PathResult
type PathStatus = Types.PathStatus

local AStar = {}

type SearchContext = {
	Stamp: number,
	HeapA: BinaryHeap.BinaryHeap,
	HeapB: BinaryHeap.BinaryHeap,
	ClosedA: { [number]: number },
	ClosedB: { [number]: number },
	SeenA: { [number]: number },
	SeenB: { [number]: number },
	GScoreA: { [number]: number },
	GScoreB: { [number]: number },
	DistA: { [number]: number },
	ParentA: { [number]: number? },
	ParentB: { [number]: number? },
	ParentEdgeA: { [number]: NavEdge? },
	ParentEdgeB: { [number]: NavEdge? },
}

function AStar.CreateContext(): SearchContext
	return {
		Stamp = 0,
		HeapA = BinaryHeap.new(),
		HeapB = BinaryHeap.new(),
		ClosedA = {},
		ClosedB = {},
		SeenA = {},
		SeenB = {},
		GScoreA = {},
		GScoreB = {},
		DistA = {},
		ParentA = {},
		ParentB = {},
		ParentEdgeA = {},
		ParentEdgeB = {},
	}
end

local sharedCtx = AStar.CreateContext()

local function heuristicScalar(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
	local dx = bx - ax
	local dy = by - ay
	local dz = bz - az
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function heuristic(posA: Vector3, posB: Vector3): number
	return heuristicScalar(posA.X, posA.Y, posA.Z, posB.X, posB.Y, posB.Z)
end

local function computeEdgeCost(
	edge: NavEdge,
	fromNode: NavNode,
	toNode: NavNode,
	profile: AgentProfile?,
	excludeTags: { [string]: boolean }?,
	dynamicCostFn: ((node: NavNode, edge: NavEdge, arrivalTime: number?) -> number?)?,
	arrivalTime: number?
): number?
	local act = edge.Action
	if profile then
		if act == "Jump" and not profile.CanJump then
			return nil
		end
		if act == "Drop" and not profile.CanDrop then
			return nil
		end
		if act == "Link" and not profile.CanUseLinks then
			return nil
		end
		if act == "Walk" and profile.Radius > 0 and toNode.Clearance < profile.Radius then
			return nil
		end
		if act == "Jump" then
			local dy = toNode.Position.Y - fromNode.Position.Y
			if dy > profile.MaxJumpHeight then
				return nil
			end
			local hDist = math.sqrt((toNode.Position.X - fromNode.Position.X) ^ 2 + (toNode.Position.Z - fromNode.Position.Z) ^ 2)
			if hDist > profile.MaxJumpDistance then
				return nil
			end
		end
		if act == "Drop" then
			local drop = fromNode.Position.Y - toNode.Position.Y
			if drop > profile.MaxDropHeight then
				return nil
			end
		end
	end

	if excludeTags then
		if toNode.CostTag and excludeTags[toNode.CostTag] then
			return nil
		end
		if edge.LinkId and excludeTags[edge.LinkId] then
			return nil
		end
	end

	local cost = edge.Cost
	if profile then
		if profile.CostMultipliers and toNode.CostTag then
			local mult = profile.CostMultipliers[toNode.CostTag]
			if mult then
				cost *= mult
			end
		end
		if profile.WallClearanceWeight > 0 and act == "Walk" then
			local ideal = math.max(profile.Radius * 2.5, 4)
			if toNode.Clearance < ideal then
				local tightness = 1 - math.clamp(toNode.Clearance / ideal, 0, 1)
				cost += tightness * edge.Distance * profile.WallClearanceWeight
			end
		end
	end

	if dynamicCostFn then
		local extra = dynamicCostFn(toNode, edge, arrivalTime)
		if extra == nil then
			return nil
		end
		cost += extra
	end

	return math.max(cost, 0.001)
end

local function computePathLength(waypoints: { Waypoint }): number
	local total = 0
	for i = 2, #waypoints do
		total += (waypoints[i].Position - waypoints[i - 1].Position).Magnitude
	end
	return total
end

local function makeEmptyResult(algo: string, status: PathStatus, expanded: number, searchMs: number): PathResult
	return {
		Status = status,
		Waypoints = {},
		RawWaypoints = {},
		TotalCost = math.huge,
		Stats = {
			Algorithm = algo,
			Status = status,
			NodesExpanded = expanded,
			SearchTimeMs = searchMs,
			SmoothTimeMs = 0,
			PathLength = 0,
			RawWaypointCount = 0,
			FinalWaypointCount = 0,
			UsedHPA = false,
		},
	}
end

local function reconstructForward(
	nodes: { [number]: NavNode },
	parent: { [number]: number? },
	parentEdge: { [number]: NavEdge? },
	startId: number,
	endId: number
): { Waypoint }
	local chain: { number } = {}
	local edges: { NavEdge? } = {}
	local cur: number? = endId
	local guard = 0
	while cur ~= nil and guard < 100000 do
		table.insert(chain, cur)
		table.insert(edges, parentEdge[cur])
		if cur == startId then
			break
		end
		cur = parent[cur]
		guard += 1
	end

	local waypoints: { Waypoint } = {}
	for i = #chain, 1, -1 do
		local nid = chain[i]
		local node = nodes[nid]
		local e = edges[i]
		local action: ActionType = if e then e.Action else "Walk"
		local linkId: string? = if e then e.LinkId else nil
		local meta = if e then e.Metadata else nil
		table.insert(waypoints, {
			Position = node.Position,
			Action = action,
			NodeId = nid,
			LinkId = linkId,
			Metadata = meta,
		})
	end
	return waypoints
end

local function resolveNode(navGraph: any, posOrNode: Vector3 | NavNode, profile: AgentProfile?): NavNode?
	if type(posOrNode) == "table" and (posOrNode :: any).Id ~= nil then
		return posOrNode :: NavNode
	end
	return navGraph:GetNearestNode(posOrNode :: Vector3, navGraph.CellSize * 6, profile)
end

local function runBidirectional(
	navGraph: any,
	startNode: NavNode,
	goalNode: NavNode,
	options: QueryOptions,
	ctx: SearchContext,
	startClock: number
): PathResult
	local nodes = navGraph.Nodes
	local profile = options.AgentProfile
	local excludeTags = options.ExcludeTags
	local dynamicCostFn = options.DynamicCostFn
	local maxExpanded = options.MaxNodesExpanded or 20000
	local weight = math.max(options.Weight or 1.0, 1.0)
	local timeBudgetMs = options.TimeBudgetMs
	local yieldOnBudget = options.YieldOnBudget == true
	local cancelToken = options.CancelToken

	ctx.Stamp += 1
	local stamp = ctx.Stamp
	local closedA = ctx.ClosedA
	local closedB = ctx.ClosedB
	local gA = ctx.GScoreA
	local gB = ctx.GScoreB
	local pA = ctx.ParentA
	local pB = ctx.ParentB
	local eA = ctx.ParentEdgeA
	local eB = ctx.ParentEdgeB
	local heapA = ctx.HeapA
	local heapB = ctx.HeapB
	heapA:Clear()
	heapB:Clear()

	local startId = startNode.Id
	local goalId = goalNode.Id
	local startPos = startNode.Position
	local goalPos = goalNode.Position

	local seenA = ctx.SeenA
	local seenB = ctx.SeenB
	local sX, sY, sZ = startPos.X, startPos.Y, startPos.Z
	local gX, gY, gZ = goalPos.X, goalPos.Y, goalPos.Z

	seenA[startId] = stamp
	gA[startId] = 0
	pA[startId] = nil
	eA[startId] = nil
	heapA:Push(startId, heuristicScalar(sX, sY, sZ, gX, gY, gZ) * weight)

	seenB[goalId] = stamp
	gB[goalId] = 0
	pB[goalId] = nil
	eB[goalId] = nil
	heapB:Push(goalId, heuristicScalar(gX, gY, gZ, sX, sY, sZ) * weight)

	local bestMeetCost = math.huge
	local meetNodeId: number? = nil
	local closestFwdId = startId
	local closestFwdH = heuristicScalar(sX, sY, sZ, gX, gY, gZ)
	local expanded = 0
	local budgetStart = os.clock()

	while not heapA:IsEmpty() and not heapB:IsEmpty() do
		if cancelToken and cancelToken.IsCancelled then
			return makeEmptyResult("BidirectionalAStar", "Cancelled", expanded, (os.clock() - startClock) * 1000)
		end
		if expanded >= maxExpanded then
			break
		end
		if timeBudgetMs and expanded % 64 == 0 then
			local elapsedMs = (os.clock() - budgetStart) * 1000
			if elapsedMs >= timeBudgetMs then
				if yieldOnBudget then
					task.wait()
					budgetStart = os.clock()
				else
					break
				end
			end
		end

		local _, topFA = heapA:Peek()
		local _, topFB = heapB:Peek()
		if (topFA or math.huge) >= bestMeetCost and (topFB or math.huge) >= bestMeetCost then
			break
		end

		local expandForward = (topFA or math.huge) <= (topFB or math.huge)
		if expandForward then
			local curId = heapA:Pop() :: number
			if closedA[curId] == stamp then
				continue
			end
			closedA[curId] = stamp
			expanded += 1

			local curNode = nodes[curId]
			local curG = gA[curId]
			local hToGoal = heuristic(curNode.Position, goalPos)
			if hToGoal < closestFwdH then
				closestFwdH = hToGoal
				closestFwdId = curId
			end

			if closedB[curId] == stamp then
				local total = curG + gB[curId]
				if total < bestMeetCost then
					bestMeetCost = total
					meetNodeId = curId
				end
			end

			for _, edge in ipairs(curNode.Edges) do
				local nbId = edge.To
				if closedA[nbId] == stamp then
					continue
				end
				local nbNode = nodes[nbId]
				if nbNode then
					local stepCost = computeEdgeCost(edge, curNode, nbNode, profile, excludeTags, dynamicCostFn)
					if stepCost then
						local tentG = curG + stepCost
						if seenA[nbId] ~= stamp or tentG < gA[nbId] then
							seenA[nbId] = stamp
							gA[nbId] = tentG
							pA[nbId] = curId
							eA[nbId] = edge
							local f = tentG + heuristic(nbNode.Position, goalPos) * weight
							heapA:UpdateOrPush(nbId, f)
							if seenB[nbId] == stamp then
								local total = tentG + gB[nbId]
								if total < bestMeetCost then
									bestMeetCost = total
									meetNodeId = nbId
								end
							end
						end
					end
				end
			end
		else
			local curId = heapB:Pop() :: number
			if closedB[curId] == stamp then
				continue
			end
			closedB[curId] = stamp
			expanded += 1

			local curNode = nodes[curId]
			local curG = gB[curId]

			if closedA[curId] == stamp then
				local total = gA[curId] + curG
				if total < bestMeetCost then
					bestMeetCost = total
					meetNodeId = curId
				end
			end

			-- Expand strictly over IncomingEdges so directed edges (drops/one-way links) remain valid!
			for _, edge in ipairs(curNode.IncomingEdges) do
				local prevId = edge.From
				if closedB[prevId] == stamp then
					continue
				end
				local prevNode = nodes[prevId]
				if prevNode then
					local stepCost = computeEdgeCost(edge, prevNode, curNode, profile, excludeTags, dynamicCostFn)
					if stepCost then
						local tentG = curG + stepCost
						if seenB[prevId] ~= stamp or tentG < gB[prevId] then
							seenB[prevId] = stamp
							gB[prevId] = tentG
							pB[prevId] = curId
							eB[prevId] = edge
							local f = tentG + heuristic(prevNode.Position, startPos) * weight
							heapB:UpdateOrPush(prevId, f)
							if seenA[prevId] == stamp then
								local total = gA[prevId] + tentG
								if total < bestMeetCost then
									bestMeetCost = total
									meetNodeId = prevId
								end
							end
						end
					end
				end
			end
		end
	end

	local searchMs = (os.clock() - startClock) * 1000
	if meetNodeId == nil then
		if options.AllowPartialPath and closestFwdId ~= startId then
			local partial = reconstructForward(nodes, pA, eA, startId, closestFwdId)
			local len = computePathLength(partial)
			return {
				Status = "Partial",
				Waypoints = partial,
				RawWaypoints = table.clone(partial),
				TotalCost = gA[closestFwdId],
				Stats = {
					Algorithm = "BidirectionalAStar",
					Status = "Partial",
					NodesExpanded = expanded,
					SearchTimeMs = searchMs,
					SmoothTimeMs = 0,
					PathLength = len,
					RawWaypointCount = #partial,
					FinalWaypointCount = #partial,
					UsedHPA = false,
				},
			}
		end
		return makeEmptyResult("BidirectionalAStar", "NoPath", expanded, searchMs)
	end

	-- Stitch forward half [start -> meet] with backward half [meet -> goal].
	local waypoints = reconstructForward(nodes, pA, eA, startId, meetNodeId)
	local cur: number? = meetNodeId
	local guard = 0
	while cur ~= nil and cur ~= goalId and guard < 100000 do
		local nextId = pB[cur]
		local edge = eB[cur]
		if not nextId then
			break
		end
		local nextNode = nodes[nextId]
		table.insert(waypoints, {
			Position = nextNode.Position,
			Action = if edge then edge.Action else "Walk",
			NodeId = nextId,
			LinkId = if edge then edge.LinkId else nil,
			Metadata = if edge then edge.Metadata else nil,
		})
		cur = nextId
		guard += 1
	end

	local len = computePathLength(waypoints)
	return {
		Status = "Success",
		Waypoints = waypoints,
		RawWaypoints = table.clone(waypoints),
		TotalCost = bestMeetCost,
		Stats = {
			Algorithm = "BidirectionalAStar",
			Status = "Success",
			NodesExpanded = expanded,
			SearchTimeMs = searchMs,
			SmoothTimeMs = 0,
			PathLength = len,
			RawWaypointCount = #waypoints,
			FinalWaypointCount = #waypoints,
			UsedHPA = false,
		},
	}
end

function AStar.FindPath(
	navGraph: any,
	startPosOrNode: Vector3 | NavNode,
	goalPosOrNode: Vector3 | NavNode,
	options: QueryOptions?,
	context: SearchContext?
): PathResult
	local startClock = os.clock()
	local opts: QueryOptions = options or {}
	local algo = opts.Algorithm or "AStar"
	local ctx = context or sharedCtx
	local profile = opts.AgentProfile
	local excludeTags = opts.ExcludeTags
	local dynamicCostFn = opts.DynamicCostFn

	local startNode = resolveNode(navGraph, startPosOrNode, profile)
	local goalNode = resolveNode(navGraph, goalPosOrNode, profile)
	if not startNode or not goalNode then
		return makeEmptyResult(algo, "InvalidEndpoints", 0, (os.clock() - startClock) * 1000)
	end

	if startNode.Id == goalNode.Id then
		local wp: Waypoint = {
			Position = goalNode.Position,
			Action = "Walk",
			NodeId = goalNode.Id,
		}
		return {
			Status = "Success",
			Waypoints = { wp },
			RawWaypoints = { wp },
			TotalCost = 0,
			Stats = {
				Algorithm = algo,
				Status = "Success",
				NodesExpanded = 0,
				SearchTimeMs = (os.clock() - startClock) * 1000,
				SmoothTimeMs = 0,
				PathLength = 0,
				RawWaypointCount = 1,
				FinalWaypointCount = 1,
				UsedHPA = false,
			},
		}
	end

	if algo == "BidirectionalAStar" then
		return runBidirectional(navGraph, startNode, goalNode, opts, ctx, startClock)
	end

	local nodes = navGraph.Nodes
	local weight = 1.0
	if algo == "WeightedAStar" then
		weight = math.max(opts.Weight or 1.4, 1.0)
	elseif opts.Weight then
		weight = math.max(opts.Weight, 1.0)
	end
	local useTheta = (algo == "ThetaStar")
	local maxExpanded = opts.MaxNodesExpanded or 25000
	local timeBudgetMs = opts.TimeBudgetMs
	local yieldOnBudget = opts.YieldOnBudget == true
	local cancelToken = opts.CancelToken

	ctx.Stamp += 1
	local stamp = ctx.Stamp
	local closed = ctx.ClosedA
	local gScore = ctx.GScoreA
	local distScore = ctx.DistA
	local parent = ctx.ParentA
	local parentEdge = ctx.ParentEdgeA
	local heap = ctx.HeapA
	heap:Clear()

	-- Reuse generation-stamped SeenA (zero per-query table allocations)
	local seen = ctx.SeenA
	local startId = startNode.Id
	local goalId = goalNode.Id
	local goalPos = goalNode.Position
	local gX, gY, gZ = goalPos.X, goalPos.Y, goalPos.Z
	local startPos = startNode.Position
	local moveSpeed = math.max(opts.MoveSpeed or navGraph.MoveSpeed or 16, 1)
	local queryNow = os.clock()

	seen[startId] = stamp
	gScore[startId] = 0
	distScore[startId] = 0
	parent[startId] = nil
	parentEdge[startId] = nil
	local startH = heuristicScalar(startPos.X, startPos.Y, startPos.Z, gX, gY, gZ)
	heap:Push(startId, startH * weight)

	local bestPartialId = startId
	local bestPartialH = startH
	local expanded = 0
	local found = false
	local budgetStart = os.clock()

	while not heap:IsEmpty() do
		if cancelToken and cancelToken.IsCancelled then
			return makeEmptyResult(algo, "Cancelled", expanded, (os.clock() - startClock) * 1000)
		end
		if expanded >= maxExpanded then
			break
		end
		if timeBudgetMs and expanded % 64 == 0 then
			local elapsedMs = (os.clock() - budgetStart) * 1000
			if elapsedMs >= timeBudgetMs then
				if yieldOnBudget then
					task.wait()
					budgetStart = os.clock()
				else
					break
				end
			end
		end

		local curId = heap:Pop() :: number
		if curId == goalId then
			found = true
			expanded += 1
			break
		end
		if closed[curId] == stamp then
			continue
		end
		closed[curId] = stamp
		expanded += 1

		local curNode = nodes[curId]
		local curG = gScore[curId]
		local curDist = distScore[curId] or 0
		local curH = heuristic(curNode.Position, goalPos)
		if curH < bestPartialH then
			bestPartialH = curH
			bestPartialId = curId
		end

		local curParentId = parent[curId]
		local curParentEdge = parentEdge[curId]

		for _, edge in ipairs(curNode.Edges) do
			local nbId = edge.To
			if closed[nbId] == stamp then
				continue
			end
			local nbNode = nodes[nbId]
			if nbNode then
				local nbDist = curDist + edge.Distance
				local arrivalTime = queryNow + nbDist / moveSpeed
				local stepCost = computeEdgeCost(edge, curNode, nbNode, profile, excludeTags, dynamicCostFn, arrivalTime)
				if stepCost then
					local tentG = curG + stepCost
					local chosenParent = curId
					local chosenEdge = edge

					-- Theta* any-angle LOS parent relaxation: skip when DynamicCostFn is active so shortcuts never slice through live threats!
					if useTheta
						and dynamicCostFn == nil
						and curParentId ~= nil
						and edge.Action == "Walk"
						and curParentEdge ~= nil
						and curParentEdge.Action == "Walk" then
						local pNode = nodes[curParentId]
						if pNode then
							local pPos = pNode.Position
							local nbPos = nbNode.Position
							local dist = heuristicScalar(pPos.X, pPos.Y, pPos.Z, nbPos.X, nbPos.Y, nbPos.Z)
							local avgCost = (pNode.BaseCost + nbNode.BaseCost) * 0.5
							local losCost = gScore[curParentId] + dist * avgCost
							if profile and profile.CostMultipliers and nbNode.CostTag then
								local mult = profile.CostMultipliers[nbNode.CostTag]
								if mult then
									losCost *= mult
								end
							end
							if losCost < tentG and navGraph:HasWalkLineOfSight(pNode, nbNode, profile) then
								tentG = losCost
								chosenParent = curParentId
								chosenEdge = edge
							end
						end
					end

					if seen[nbId] ~= stamp or tentG < gScore[nbId] then
						seen[nbId] = stamp
						gScore[nbId] = tentG
						distScore[nbId] = nbDist
						parent[nbId] = chosenParent
						parentEdge[nbId] = chosenEdge
						local f = tentG + heuristic(nbNode.Position, goalPos) * weight
						heap:UpdateOrPush(nbId, f)
					end
				end
			end
		end
	end

	local searchMs = (os.clock() - startClock) * 1000
	if not found then
		if opts.AllowPartialPath and bestPartialId ~= startId then
			local partial = reconstructForward(nodes, parent, parentEdge, startId, bestPartialId)
			local len = computePathLength(partial)
			return {
				Status = "Partial",
				Waypoints = partial,
				RawWaypoints = table.clone(partial),
				TotalCost = gScore[bestPartialId],
				Stats = {
					Algorithm = algo,
					Status = "Partial",
					NodesExpanded = expanded,
					SearchTimeMs = searchMs,
					SmoothTimeMs = 0,
					PathLength = len,
					RawWaypointCount = #partial,
					FinalWaypointCount = #partial,
					UsedHPA = false,
				},
			}
		end
		return makeEmptyResult(algo, "NoPath", expanded, searchMs)
	end

	local waypoints = reconstructForward(nodes, parent, parentEdge, startId, goalId)
	local len = computePathLength(waypoints)
	return {
		Status = "Success",
		Waypoints = waypoints,
		RawWaypoints = table.clone(waypoints),
		TotalCost = gScore[goalId],
		Stats = {
			Algorithm = algo,
			Status = "Success",
			NodesExpanded = expanded,
			SearchTimeMs = searchMs,
			SmoothTimeMs = 0,
			PathLength = len,
			RawWaypointCount = #waypoints,
			FinalWaypointCount = #waypoints,
			UsedHPA = false,
		},
	}
end

return AStar

end

__apEnsureNode("Solvers.HPASolver")
__AP_MODULES["Solvers.HPASolver"] = function(script, require)
--[[
	AdvancedPathfinding.Solvers.HPASolver
	Hierarchical Pathfinding A* solver over HierarchicalGraph.
	Searches the compact abstract portal graph and stitches exact cached intra-cluster
	paths into a complete concrete waypoint sequence.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)
local BinaryHeap = require(Root.DataStructures.BinaryHeap)
local AStar = require(script.Parent.AStar)

type ActionType = Types.ActionType
type NavNode = Types.NavNode
type NavEdge = Types.NavEdge
type Waypoint = Types.Waypoint
type QueryOptions = Types.QueryOptions
type PathResult = Types.PathResult

local HPASolver = {}
local sharedHeap = BinaryHeap.new()

local function heuristic(a: Vector3, b: Vector3): number
	local dx = b.X - a.X
	local dy = b.Y - a.Y
	local dz = b.Z - a.Z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function findConcreteEdge(fromNode: NavNode, toId: number): NavEdge?
	local best: NavEdge? = nil
	for _, e in ipairs(fromNode.Edges) do
		if e.To == toId then
			if not best or e.Cost < best.Cost then
				best = e
			end
		end
	end
	return best
end

local function computePathLength(waypoints: { Waypoint }): number
	local total = 0
	for i = 2, #waypoints do
		total += (waypoints[i].Position - waypoints[i - 1].Position).Magnitude
	end
	return total
end

function HPASolver.FindPath(
	hpaGraph: any,
	startPos: Vector3,
	goalPos: Vector3,
	options: QueryOptions?
): PathResult
	local startClock = os.clock()
	local opts: QueryOptions = options or {}
	local navGraph = hpaGraph.NavGraph
	local profile = opts.AgentProfile

	-- Lazily sync abstract graph if NavGraph chunks changed.
	hpaGraph:UpdateDirtyClusters()

	-- Fall back to exact A* if agent has restrictive filters (excludeTags / no jump / no drop / no links)
	-- so abstract cached edges never violate per-agent restrictions.
	local hasStrictFilter = (opts.ExcludeTags ~= nil and next(opts.ExcludeTags) ~= nil)
		or (profile ~= nil and (not profile.CanJump or not profile.CanDrop or not profile.CanUseLinks or profile.Radius > navGraph.AgentRadius + 0.01))
	if hasStrictFilter then
		local fallbackOpts = table.clone(opts)
		fallbackOpts.Algorithm = "AStar"
		return AStar.FindPath(navGraph, startPos, goalPos, fallbackOpts)
	end

	local startNode = navGraph:GetNearestNode(startPos, navGraph.CellSize * 6, profile)
	local goalNode = navGraph:GetNearestNode(goalPos, navGraph.CellSize * 6, profile)
	if not startNode or not goalNode then
		return {
			Status = "InvalidEndpoints",
			Waypoints = {},
			RawWaypoints = {},
			TotalCost = math.huge,
			Stats = {
				Algorithm = "HPA",
				Status = "InvalidEndpoints",
				NodesExpanded = 0,
				SearchTimeMs = (os.clock() - startClock) * 1000,
				SmoothTimeMs = 0,
				PathLength = 0,
				RawWaypointCount = 0,
				FinalWaypointCount = 0,
				UsedHPA = true,
			},
		}
	end

	if startNode.Id == goalNode.Id then
		local wp: Waypoint = { Position = goalNode.Position, Action = "Walk", NodeId = goalNode.Id }
		return {
			Status = "Success",
			Waypoints = { wp },
			RawWaypoints = { wp },
			TotalCost = 0,
			Stats = {
				Algorithm = "HPA",
				Status = "Success",
				NodesExpanded = 0,
				SearchTimeMs = (os.clock() - startClock) * 1000,
				SmoothTimeMs = 0,
				PathLength = 0,
				RawWaypointCount = 1,
				FinalWaypointCount = 1,
				UsedHPA = true,
			},
		}
	end

	local startClusterId = hpaGraph.NodeCluster[startNode.Id]
	local goalClusterId = hpaGraph.NodeCluster[goalNode.Id]
	if not startClusterId or not goalClusterId then
		local fallbackOpts = table.clone(opts)
		fallbackOpts.Algorithm = "AStar"
		return AStar.FindPath(navGraph, startNode, goalNode, fallbackOpts)
	end

	-- Same cluster? Exact local A* is faster and strictly optimal.
	if startClusterId == goalClusterId then
		local res = AStar.FindPath(navGraph, startNode, goalNode, {
			Algorithm = "AStar",
			AgentProfile = profile,
			AllowPartialPath = opts.AllowPartialPath,
			MaxNodesExpanded = opts.MaxNodesExpanded,
		})
		res.Stats.Algorithm = "HPA"
		res.Stats.UsedHPA = true
		return res
	end

	local portals = hpaGraph.Portals
	local startCluster = hpaGraph.Clusters[startClusterId]
	local goalCluster = hpaGraph.Clusters[goalClusterId]

	-- Temporary virtual ids for start and goal inside the abstract search
	local VIRTUAL_START = -1
	local VIRTUAL_GOAL = -2
	local goalWorldPos = goalNode.Position

	local startTempEdges: { [number]: { Cost: number, Path: { number } } } = {}
	local startPortalNodes: { number } = {}
	local startNodeToPid: { [number]: { number } } = {}
	for _, pid in ipairs(startCluster.PortalIds) do
		local p = portals[pid]
		table.insert(startPortalNodes, p.NodeId)
		local list = startNodeToPid[p.NodeId]
		if not list then
			list = {}
			startNodeToPid[p.NodeId] = list
		end
		table.insert(list, pid)
	end
	local startPaths = hpaGraph:FindPathsToClusterPortals(startClusterId, startNode.Id, startPortalNodes)
	for nid, info in pairs(startPaths) do
		local pids = startNodeToPid[nid]
		if pids then
			for _, pid in ipairs(pids) do
				startTempEdges[pid] = info
			end
		end
	end

	local goalTempIncoming: { [number]: { Cost: number, Path: { number } } } = {}
	local goalPortalNodes: { number } = {}
	local goalNodeToPid: { [number]: { number } } = {}
	for _, pid in ipairs(goalCluster.PortalIds) do
		local p = portals[pid]
		table.insert(goalPortalNodes, p.NodeId)
		local list = goalNodeToPid[p.NodeId]
		if not list then
			list = {}
			goalNodeToPid[p.NodeId] = list
		end
		table.insert(list, pid)
	end
	local goalPaths = hpaGraph:FindPathsFromClusterPortals(goalClusterId, goalNode.Id, goalPortalNodes)
	for nid, info in pairs(goalPaths) do
		local pids = goalNodeToPid[nid]
		if pids then
			for _, pid in ipairs(pids) do
				goalTempIncoming[pid] = info
			end
		end
	end

	-- Abstract A* search over portals + virtual start/goal (reuses sharedHeap)
	local heap = sharedHeap
	heap:Clear()
	local gScore: { [number]: number } = { [VIRTUAL_START] = 0 }
	local parent: { [number]: number } = {}
	local parentAbsEdge: { [number]: any } = {}
	local closed: { [number]: boolean } = {}
	heap:Push(VIRTUAL_START, heuristic(startNode.Position, goalWorldPos))

	local expanded = 0
	local found = false
	while not heap:IsEmpty() do
		local curId = heap:Pop() :: number
		if curId == VIRTUAL_GOAL then
			found = true
			expanded += 1
			break
		end
		if closed[curId] then
			continue
		end
		closed[curId] = true
		expanded += 1
		local curG = gScore[curId]

		if curId == VIRTUAL_START then
			for pid, info in pairs(startTempEdges) do
				local tentG = curG + info.Cost
				local prev = gScore[pid]
				if prev == nil or tentG < prev then
					gScore[pid] = tentG
					parent[pid] = VIRTUAL_START
					parentAbsEdge[pid] = { CachedNodeIds = info.Path }
					heap:UpdateOrPush(pid, tentG + heuristic(portals[pid].Position, goalWorldPos))
				end
			end
		else
			local portal = portals[curId]
			-- Check virtual goal transition if inside goal cluster
			local goalInfo = goalTempIncoming[curId]
			if goalInfo then
				local tentG = curG + goalInfo.Cost
				local prev = gScore[VIRTUAL_GOAL]
				if prev == nil or tentG < prev then
					gScore[VIRTUAL_GOAL] = tentG
					parent[VIRTUAL_GOAL] = curId
					parentAbsEdge[VIRTUAL_GOAL] = { CachedNodeIds = goalInfo.Path }
					heap:UpdateOrPush(VIRTUAL_GOAL, tentG)
				end
			end
			-- Expand real abstract edges
			for _, ae in ipairs(portal.Edges) do
				local nextPid = ae.To
				if not closed[nextPid] then
					local tentG = curG + ae.Cost
					local prev = gScore[nextPid]
					if prev == nil or tentG < prev then
						gScore[nextPid] = tentG
						parent[nextPid] = curId
						parentAbsEdge[nextPid] = ae
						heap:UpdateOrPush(nextPid, tentG + heuristic(portals[nextPid].Position, goalWorldPos))
					end
				end
			end
		end
	end

	if not found then
		-- Fallback to full A* (handles cases where portal compression disconnected a narrow route or partial path needed).
		local fallbackOpts = table.clone(opts)
		fallbackOpts.Algorithm = "AStar"
		local res = AStar.FindPath(navGraph, startNode, goalNode, fallbackOpts)
		res.Stats.Algorithm = "HPA"
		res.Stats.UsedHPA = true
		return res
	end

	-- Reconstruct sequence of abstract segments and stitch concrete node IDs
	local absSegments: { any } = {}
	local step: number? = VIRTUAL_GOAL
	while step ~= nil and step ~= VIRTUAL_START do
		table.insert(absSegments, parentAbsEdge[step])
		step = parent[step]
	end

	local nodeSeq: { number } = {}
	for i = #absSegments, 1, -1 do
		local seg = absSegments[i]
		local cached: { number }? = seg and seg.CachedNodeIds
		if cached then
			for j = 1, #cached do
				local nid = cached[j]
				if #nodeSeq == 0 or nodeSeq[#nodeSeq] ~= nid then
					table.insert(nodeSeq, nid)
				end
			end
		end
	end

	-- Convert concrete node sequence into rich Waypoints with exact edge Action / LinkId
	local nodes = navGraph.Nodes
	local waypoints: { Waypoint } = {}
	for i = 1, #nodeSeq do
		local nid = nodeSeq[i]
		local node = nodes[nid]
		if node then
			local action: ActionType = "Walk"
			local linkId: string? = nil
			local meta: { [string]: any }? = nil
			if i > 1 then
				local prevNode = nodes[nodeSeq[i - 1]]
				if prevNode then
					local e = findConcreteEdge(prevNode, nid)
					if e then
						action = e.Action
						linkId = e.LinkId
						meta = e.Metadata
					end
				end
			end
			table.insert(waypoints, {
				Position = node.Position,
				Action = action,
				NodeId = nid,
				LinkId = linkId,
				Metadata = meta,
			})
		end
	end

	local searchMs = (os.clock() - startClock) * 1000
	local len = computePathLength(waypoints)
	return {
		Status = "Success",
		Waypoints = waypoints,
		RawWaypoints = table.clone(waypoints),
		TotalCost = gScore[VIRTUAL_GOAL],
		Stats = {
			Algorithm = "HPA",
			Status = "Success",
			NodesExpanded = expanded,
			SearchTimeMs = searchMs,
			SmoothTimeMs = 0,
			PathLength = len,
			RawWaypointCount = #waypoints,
			FinalWaypointCount = #waypoints,
			UsedHPA = true,
		},
	}
end

return HPASolver
end

__apEnsureNode("PostProcess.PathSmoother")
__AP_MODULES["PostProcess.PathSmoother"] = function(script, require)
--[[
	AdvancedPathfinding.PostProcess.PathSmoother
	String-pulling line-of-sight optimizer + optional clamped Catmull-Rom corner smoothing.
	Strictly preserves special transition waypoints (Jump, Drop, Link, Climb) and their launch/landing anchors.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)

type Waypoint = Types.Waypoint
type NavNode = Types.NavNode
type QueryOptions = Types.QueryOptions

local PathSmoother = {}

local function catmullRom(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	local t2 = t * t
	local t3 = t2 * t
	return 0.5 * (
		(2 * p1)
		+ (-p0 + p2) * t
		+ (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
		+ (-p0 + 3 * p1 - 3 * p2 + p3) * t3
	)
end

local function isWalkableSample(navGraph: any, pos: Vector3, refY: number, maxCost: number, reqClear: number): boolean
	local gx, gz = navGraph:WorldToGrid(pos)
	local col = navGraph:GetColumn(gx, gz)
	if not col then
		return false
	end
	local maxStep = math.max(navGraph.StepHeight, navGraph.CellSize * 0.75)
	for i = 1, #col do
		local node: NavNode = col[i]
		if math.abs(node.Position.Y - refY) <= maxStep then
			if node.BaseCost <= maxCost and (reqClear <= 0 or node.Clearance >= reqClear) then
				return true
			end
		end
	end
	return false
end

local function smoothWalkRun(navGraph: any, run: { Waypoint }, options: QueryOptions): { Waypoint }
	if #run <= 2 then
		return table.clone(run)
	end
	local nodes = navGraph.Nodes
	local profile = options.AgentProfile

	-- 1. Greedy LOS string-pulling
	local pulled: { Waypoint } = { run[1] }
	local anchorIdx = 1

	while anchorIdx < #run do
		local anchorWp = run[anchorIdx]
		local anchorNode = anchorWp.NodeId and nodes[anchorWp.NodeId] or navGraph:GetNearestNode(anchorWp.Position)
		local bestNext = anchorIdx + 1

		if anchorNode then
			for testIdx = #run, anchorIdx + 2, -1 do
				local testWp = run[testIdx]
				local testNode = testWp.NodeId and nodes[testWp.NodeId] or navGraph:GetNearestNode(testWp.Position)
				if testNode and navGraph:HasWalkLineOfSight(anchorNode, testNode, profile) then
					bestNext = testIdx
					break
				end
			end
		end

		table.insert(pulled, run[bestNext])
		anchorIdx = bestNext
	end

	-- 2. Optional Catmull-Rom corner smoothing on pulled Walk segments
	if not options.SmoothCorners or #pulled < 3 then
		return pulled
	end

	local subs = math.clamp(options.CornerSubdivisions or 3, 2, 8)
	local reqClear = if profile then profile.Radius else 0
	local result: { Waypoint } = { pulled[1] }

	for i = 1, #pulled - 1 do
		local p0 = pulled[math.max(1, i - 1)].Position
		local p1 = pulled[i].Position
		local p2 = pulled[i + 1].Position
		local p3 = pulled[math.min(#pulled, i + 2)].Position

		local n1 = pulled[i].NodeId and nodes[pulled[i].NodeId]
		local n2 = pulled[i + 1].NodeId and nodes[pulled[i + 1].NodeId]
		local maxCost = math.max(
			if n1 then n1.BaseCost else 1,
			if n2 then n2.BaseCost else 1
		) + 0.01

		local segPoints: { Vector3 } = {}
		local allValid = true
		for s = 1, subs - 1 do
			local t = s / subs
			local pt = catmullRom(p0, p1, p2, p3, t)
			-- Clamp curve deviation gently so corners never overshoot walls.
			local lin = p1:Lerp(p2, t)
			local maxDev = math.min(navGraph.CellSize * 0.6, (p2 - p1).Magnitude * 0.25)
			local dev = pt - lin
			if dev.Magnitude > maxDev then
				pt = lin + dev.Unit * maxDev
			end
			if isWalkableSample(navGraph, pt, lin.Y, maxCost, reqClear) then
				table.insert(segPoints, pt)
			else
				allValid = false
				break
			end
		end

		if allValid then
			for _, pt in ipairs(segPoints) do
				table.insert(result, {
					Position = pt,
					Action = "Walk",
					NodeId = nil,
				})
			end
		end
		table.insert(result, pulled[i + 1])
	end

	return result
end

function PathSmoother.Smooth(
	navGraph: any,
	rawWaypoints: { Waypoint },
	options: QueryOptions?
): { Waypoint }
	if #rawWaypoints <= 2 then
		return table.clone(rawWaypoints)
	end
	local opts: QueryOptions = options or {}
	if opts.DynamicCostFn ~= nil then
		-- Preserve every threat-aware node when a DynamicCostFn is active so smoothing never cuts through AOEs!
		return table.clone(rawWaypoints)
	end
	local out: { Waypoint } = {}
	local runStart = 1

	local i = 2
	while i <= #rawWaypoints do
		local wp = rawWaypoints[i]
		if wp.Action ~= "Walk" then
			-- Smooth walk segment leading up to and including the launch anchor (i - 1)
			local runEnd = i - 1
			if runEnd >= runStart then
				local walkRun: { Waypoint } = {}
				for k = runStart, runEnd do
					table.insert(walkRun, rawWaypoints[k])
				end
				local smoothed = smoothWalkRun(navGraph, walkRun, opts)
				for idx, swp in ipairs(smoothed) do
					if idx == 1 and #out > 0 and (swp.Position - out[#out].Position).Magnitude <= 0.05 then
						continue
					end
					table.insert(out, swp)
				end
			end
			-- Strictly preserve the transition waypoint itself (Jump/Drop/Link/Climb)
			table.insert(out, table.clone(wp))
			runStart = i
		end
		i += 1
	end

	-- Smooth remaining trailing walk segment
	if runStart <= #rawWaypoints then
		local walkRun: { Waypoint } = {}
		for k = runStart, #rawWaypoints do
			table.insert(walkRun, rawWaypoints[k])
		end
		if #walkRun >= 1 then
			local smoothed = smoothWalkRun(navGraph, walkRun, opts)
			for idx, swp in ipairs(smoothed) do
				if idx == 1 and #out > 0 and (swp.Position - out[#out].Position).Magnitude <= 0.05 then
					continue
				end
				table.insert(out, swp)
			end
		end
	end

	return out
end

return PathSmoother
end

__apEnsureNode("Movement.PathAgent")
__AP_MODULES["Movement.PathAgent"] = function(script, require)
--[[
	AdvancedPathfinding.Movement.PathAgent
	Autonomous agent controller supporting:
	  - Humanoid rig wrapper OR custom MoverAdapter (for non-humanoids & deterministic tests)
	  - Path following with Jump, Drop, and Off-Mesh Link transitions
	  - Target tracking with hysteretic replanning (FollowTarget)
	  - FlowField swarm following with LocalAvoidance steering (FollowFlowField)
	  - Dynamic obstacle / NavGraph.Version change detection & auto-replanning
	  - Stuck detection & clean pause/resume/cancel lifecycle
]]

local RunService = game:GetService("RunService")

local Root = script.Parent.Parent
local Types = require(Root.Types)
local Signal = require(Root.Signal)
local AStar = require(Root.Solvers.AStar)
local HPASolver = require(Root.Solvers.HPASolver)
local PathSmoother = require(Root.PostProcess.PathSmoother)

type AgentProfile = Types.AgentProfile
type Waypoint = Types.Waypoint
type QueryOptions = Types.QueryOptions
type PathResult = Types.PathResult
type MoverAdapter = Types.MoverAdapter

type AgentConfig = {
	Rig: Model?,
	Mover: MoverAdapter?,
	NavGraph: any,
	HierarchicalGraph: any?,
	Scheduler: any?,
	LocalAvoidance: any?,
	Profile: AgentProfile?,
	WaypointReachRadius: number?,
	GoalReachRadius: number?,
	VerticalReachTolerance: number?,
	MoveSpeed: number?,
	StuckTimeout: number?,
	StuckDistanceThreshold: number?,
	LookaheadCheckInterval: number?,
	RepathDistance: number?,
	AutoReplan: boolean?,
	AutoStep: boolean?,
	ManualLinkHandling: boolean?,
	StreamHorizon: number?,
	StreamCorridorWidth: number?,
}

local function wrapHumanoidRig(rig: Model): MoverAdapter
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	assert(humanoid, "PathAgent Rig must contain a Humanoid")
	local rootPart = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	assert(rootPart, "PathAgent Rig must have PrimaryPart or HumanoidRootPart")

	-- Smooth lock-on orientation constraint (used only when SetFaceTarget is active)
	local faceAttach = rootPart:FindFirstChild("PathAgentFaceAttachment") :: Attachment?
	if not faceAttach then
		faceAttach = Instance.new("Attachment")
		faceAttach.Name = "PathAgentFaceAttachment"
		faceAttach.Parent = rootPart
	end
	local alignOrient = rootPart:FindFirstChild("PathAgentAlignOrientation") :: AlignOrientation?
	if not alignOrient then
		alignOrient = Instance.new("AlignOrientation")
		alignOrient.Name = "PathAgentAlignOrientation"
		alignOrient.Mode = Enum.OrientationAlignmentMode.OneAttachment
		alignOrient.Attachment0 = faceAttach
		alignOrient.RigidityEnabled = false
		alignOrient.MaxTorque = 1e6
		alignOrient.Responsiveness = 85
		alignOrient.Enabled = false
		alignOrient.Parent = rootPart
	end

	return {
		GetPosition = function(): Vector3
			return rootPart.Position
		end,
		GetVelocity = function(): Vector3
			return rootPart.AssemblyLinearVelocity
		end,
		MoveTo = function(targetPos: Vector3)
			humanoid:MoveTo(targetPos)
		end,
		Jump = function()
			humanoid.Jump = true
		end,
		Teleport = function(targetPos: Vector3)
			rig:PivotTo(CFrame.new(targetPos + Vector3.new(0, 3.2, 0)))
			rootPart.AssemblyLinearVelocity = Vector3.zero
		end,
		Stop = function()
			humanoid:MoveTo(rootPart.Position)
		end,
		LaunchBallistic = function(velocity: Vector3)
			if not alignOrient.Enabled then
				local flat = Vector3.new(velocity.X, 0, velocity.Z)
				if flat.Magnitude > 0.1 then
					rootPart.CFrame = CFrame.lookAt(rootPart.Position, rootPart.Position + flat)
				end
			end
			humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
			humanoid.Jump = true
			rootPart.AssemblyLinearVelocity = velocity
		end,
		SteerAirborne = function(targetPos: Vector3, desiredVel: Vector3)
			local curVel = rootPart.AssemblyLinearVelocity
			local alpha = 0.25
			local nx = curVel.X + (desiredVel.X - curVel.X) * alpha
			local nz = curVel.Z + (desiredVel.Z - curVel.Z) * alpha
			rootPart.AssemblyLinearVelocity = Vector3.new(nx, curVel.Y, nz)
			humanoid:MoveTo(targetPos)
		end,
		IsGrounded = function(): boolean
			return humanoid.FloorMaterial ~= Enum.Material.Air and math.abs(rootPart.AssemblyLinearVelocity.Y) < 4.5
		end,
		SetFaceDirection = function(flatDir: Vector3?)
			if flatDir then
				local fx, fz = flatDir.X, flatDir.Z
				local fMag = math.sqrt(fx * fx + fz * fz)
				if fMag > 1e-3 then
					humanoid.AutoRotate = false
					local unit = Vector3.new(fx / fMag, 0, fz / fMag)
					alignOrient.CFrame = CFrame.lookAt(Vector3.zero, unit)
					alignOrient.Enabled = true
					return
				end
			end
			alignOrient.Enabled = false
			humanoid.AutoRotate = true
		end,
	}
end

local PathAgent = {}
PathAgent.__index = PathAgent

local _agentCounter = 0

function PathAgent.new(config: AgentConfig)
	assert(config and config.NavGraph, "PathAgent requires config.NavGraph")
	local mover = config.Mover
	if not mover then
		assert(config.Rig, "PathAgent requires either config.Rig or config.Mover")
		mover = wrapHumanoidRig(config.Rig)
	end

	_agentCounter += 1
	local id = "PathAgent_" .. tostring(_agentCounter)
	local radius = if config.Profile then config.Profile.Radius else config.NavGraph.AgentRadius
	local moveSpeed = config.MoveSpeed or 16
	local vertTol = config.VerticalReachTolerance or 4.5
	if config.Rig then
		local hum = config.Rig:FindFirstChildOfClass("Humanoid")
		local rp = config.Rig.PrimaryPart or config.Rig:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hum and config.MoveSpeed == nil then
			moveSpeed = hum.WalkSpeed
		end
		if hum and rp and config.VerticalReachTolerance == nil then
			-- Auto-scale vertical tolerance for tall rigs (e.g. giant bosses)
			vertTol = math.max(4.5, hum.HipHeight + rp.Size.Y * 0.5 + 2.0)
		end
	end

	local self = setmetatable({
		Id = id,
		Rig = config.Rig,
		Mover = mover :: MoverAdapter,
		NavGraph = config.NavGraph,
		HierarchicalGraph = config.HierarchicalGraph,
		Scheduler = config.Scheduler,
		LocalAvoidance = config.LocalAvoidance,
		Profile = config.Profile,
		WaypointReachRadius = config.WaypointReachRadius or 2.8,
		GoalReachRadius = config.GoalReachRadius or 3.0,
		VerticalReachTolerance = vertTol,
		MoveSpeed = moveSpeed,
		StuckTimeout = config.StuckTimeout or 2.2,
		StuckDistanceThreshold = config.StuckDistanceThreshold or 0.75,
		LookaheadCheckInterval = config.LookaheadCheckInterval or 0.4,
		RepathDistance = config.RepathDistance or 4.0,
		AutoReplan = if config.AutoReplan ~= nil then config.AutoReplan else true,
		ManualLinkHandling = config.ManualLinkHandling == true,
		StreamHorizon = config.StreamHorizon or 128,
		StreamCorridorWidth = config.StreamCorridorWidth or 32,

		-- Public signals
		WaypointReached = Signal.new(),
		PathBlocked = Signal.new(),
		PathRecomputed = Signal.new(),
		GoalReached = Signal.new(),
		Failed = Signal.new(),
		OffMeshLinkReached = Signal.new(),
		Stuck = Signal.new(),

		-- Internal state
		_mode = "Idle" :: "Idle" | "Path" | "FollowTarget" | "FlowField",
		_paused = false,
		_destroyed = false,
		_goal = nil :: Vector3?,
		_horizonGoal = nil :: Vector3?,
		_streamDetourBoost = 0,
		_queryOptions = nil :: QueryOptions?,
		_currentPath = nil :: PathResult?,
		_waypointIndex = 1,
		_graphVersionAtPlan = config.NavGraph.Version,
		_pendingHandle = nil :: any,
		_waitingForLink = false,
		_followTarget = nil :: any,
		_followLastGoal = nil :: Vector3?,
		_followCheckTimer = 0,
		_faceTarget = nil :: any,
		_flowField = nil :: any,
		_stuckTimer = 0,
		_lastCheckPos = mover.GetPosition(),
		_lookaheadTimer = 0,
		_jumpTriggeredForIdx = -1,
		_transition = nil :: any,
		_conn = nil :: RBXScriptConnection?,
	}, PathAgent)

	if self.LocalAvoidance then
		self.LocalAvoidance:RegisterAgent(self.Id, mover.GetPosition(), radius, moveSpeed)
	end

	if config.AutoStep ~= false then
		self._conn = RunService.Heartbeat:Connect(function(dt)
			self:Step(dt)
		end)
	end

	return self
end

function PathAgent:_cancelPendingRequest()
	if self._pendingHandle then
		self._pendingHandle.Cancel()
		self._pendingHandle = nil
	end
end

function PathAgent:_applyPathResult(result: PathResult)
	if self._destroyed then
		return
	end
	self._graphVersionAtPlan = self.NavGraph.Version
	self._jumpTriggeredForIdx = -1
	self._transition = nil
	self._stuckTimer = 0
	self._lastCheckPos = self.Mover.GetPosition()

	if (result.Status == "Success" or result.Status == "Partial") and #result.Waypoints > 0 then
		self._currentPath = result
		-- Skip waypoint 1 if already right on top of it or already past it along the Walk segment
		if #result.Waypoints > 1 then
			local pos = self.Mover.GetPosition()
			local wp1Obj = result.Waypoints[1]
			local wp2Obj = result.Waypoints[2]
			local wp1 = wp1Obj.Position
			local wp2 = wp2Obj.Position
			local flatDist = Vector3.new(wp1.X - pos.X, 0, wp1.Z - pos.Z).Magnitude
			if flatDist <= self.WaypointReachRadius and math.abs(wp1.Y - pos.Y) <= self.VerticalReachTolerance then
				self._waypointIndex = 2
			elseif wp1Obj.Action == "Walk" and wp2Obj.Action == "Walk" then
				local v1 = Vector3.new(wp1.X - pos.X, 0, wp1.Z - pos.Z)
				local seg = Vector3.new(wp2.X - wp1.X, 0, wp2.Z - wp1.Z)
				local cellSize = self.NavGraph.CellSize or 4
				if v1.Magnitude <= cellSize * 1.15 and v1:Dot(seg) < 0 and math.abs(wp1.Y - pos.Y) <= self.VerticalReachTolerance then
					self._waypointIndex = 2
				else
					self._waypointIndex = 1
				end
			else
				self._waypointIndex = 1
			end
		else
			self._waypointIndex = 1
		end
		self.PathRecomputed:Fire(result)
	else
		self._currentPath = nil
		if self._mode == "Path" then
			self._mode = "Idle"
		end
		self.Mover.Stop()
		self.Failed:Fire(result.Status, result)
	end
end

function PathAgent:_computePath(goal: Vector3, options: QueryOptions?)
	self:_cancelPendingRequest()
	local startPos = self.Mover.GetPosition()
	local opts: QueryOptions = options and table.clone(options) or {}
	if not opts.AgentProfile and self.Profile then
		opts.AgentProfile = self.Profile
	end

	local planGoal = goal
	if self.NavGraph.Streaming then
		local hw = self.StreamCorridorWidth + self._streamDetourBoost
		local effectiveGoal = self.NavGraph:EnsureCorridorBaked(startPos, goal, hw, self.StreamHorizon)
		planGoal = effectiveGoal
		self._horizonGoal = effectiveGoal
		self._graphVersionAtPlan = self.NavGraph.Version
		if opts.AllowPartialPath == nil then
			opts.AllowPartialPath = true
		end
	else
		self._horizonGoal = goal
	end

	if self.Scheduler then
		self._pendingHandle = self.Scheduler:Enqueue({
			NavGraph = self.NavGraph,
			HierarchicalGraph = self.HierarchicalGraph or opts.HierarchicalGraph,
			Start = startPos,
			Goal = planGoal,
			Options = opts,
			Callback = function(result: PathResult)
				self._pendingHandle = nil
				if self._destroyed or self._mode == "Idle" or self._mode == "FlowField" then
					return
				end
				self:_applyPathResult(result)
			end,
		})
	else
		local hpa = self.HierarchicalGraph or opts.HierarchicalGraph
		local result: PathResult
		if (opts.Algorithm == "HPA" or (opts.Algorithm == nil and hpa ~= nil)) and hpa ~= nil then
			result = HPASolver.FindPath(hpa, startPos, planGoal, opts)
		else
			result = AStar.FindPath(self.NavGraph, startPos, planGoal, opts)
		end
		if (result.Status == "Success" or result.Status == "Partial") and opts.SmoothPath ~= false then
			local sStart = os.clock()
			result.Waypoints = PathSmoother.Smooth(self.NavGraph, result.RawWaypoints, opts)
			result.Stats.SmoothTimeMs = (os.clock() - sStart) * 1000
			result.Stats.FinalWaypointCount = #result.Waypoints
		end
		self:_applyPathResult(result)
	end
end

function PathAgent:SetPath(result: PathResult, goal: Vector3?, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self:_cancelPendingRequest()
	self._mode = "Path"
	self._paused = false
	self._waitingForLink = false
	self._followTarget = nil
	self._flowField = nil
	self._goal = goal or (if #result.Waypoints > 0 then result.Waypoints[#result.Waypoints].Position else nil)
	if options then
		self._queryOptions = options
	end
	self:_applyPathResult(result)
end

function PathAgent:MoveTo(goal: Vector3, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self._mode = "Path"
	self._paused = false
	self._waitingForLink = false
	self._goal = goal
	self._followTarget = nil
	self._flowField = nil
	self._queryOptions = options
	self:_computePath(goal, options)
end

function PathAgent:FollowTarget(target: any, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self._mode = "FollowTarget"
	self._paused = false
	self._waitingForLink = false
	self._followTarget = target
	self._followLastGoal = nil
	self._followCheckTimer = 0
	self._flowField = nil
	self._queryOptions = options

	local pos = self:_resolveTargetPos()
	if pos then
		self._goal = pos
		self._followLastGoal = pos
		self:_computePath(pos, options)
	end
end

function PathAgent:FollowFlowField(flowField: any, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self:_cancelPendingRequest()
	self._mode = "FlowField"
	self._paused = false
	self._waitingForLink = false
	self._flowField = flowField
	self._followTarget = nil
	self._currentPath = nil
	self._queryOptions = options
end

function PathAgent:SetFaceTarget(target: any)
	self._faceTarget = target
	if target == nil and self.Mover.SetFaceDirection then
		self.Mover.SetFaceDirection(nil)
	end
end

function PathAgent:_resolvePointTarget(t: any): Vector3?
	if not t then
		return nil
	end
	local tt = typeof(t)
	if tt == "function" then
		return (t :: () -> Vector3?)()
	elseif tt == "Instance" then
		if t:IsA("BasePart") then
			return t.Position
		elseif t:IsA("Model") then
			return t:GetPivot().Position
		end
	elseif tt == "Vector3" then
		return t :: Vector3
	end
	return nil
end

function PathAgent:_resolveTargetPos(): Vector3?
	return self:_resolvePointTarget(self._followTarget)
end

function PathAgent:_checkLookaheadBlocked(): boolean
	if self.NavGraph._isSynthetic or not self._currentPath then
		return false
	end
	local wps = self._currentPath.Waypoints
	local wp = wps[self._waypointIndex]
	if not wp or wp.Action ~= "Walk" then
		return false
	end
	local curPos = self.Mover.GetPosition()
	local toWp = wp.Position - curPos
	local flat = Vector3.new(toWp.X, 0, toWp.Z)
	local dist = flat.Magnitude
	if dist < 1.5 then
		return false
	end
	local checkDist = math.min(dist, 10)
	local dir = flat.Unit * checkDist
	local origin = Vector3.new(curPos.X, curPos.Y + 0.5, curPos.Z)
	return workspace:Raycast(origin, dir, self.NavGraph.RaycastParams) ~= nil
end

function PathAgent:_computeBallisticFallback(fromPos: Vector3, toPos: Vector3): (Vector3, number)
	local g = self.NavGraph.Gravity or 196.2
	local dx = toPos.X - fromPos.X
	local dz = toPos.Z - fromPos.Z
	local dy = toPos.Y - fromPos.Y
	local hPeak = math.clamp(math.max(dy, 0) + 4.5, 4.8, 7.5)
	local vY = math.sqrt(2 * g * hPeak)
	local tUp = vY / g
	local tDown = math.sqrt(2 * math.max(hPeak - dy, 0.35) / g)
	local tTotal = tUp + tDown
	return Vector3.new(dx / tTotal, vY, dz / tTotal), tTotal
end

function PathAgent:_stepTransition(dt: number, pos: Vector3, wpIdx: number, wp: Waypoint): boolean
	local tr = self._transition
	if not tr then
		local meta = wp.Metadata
		local wps = self._currentPath and self._currentPath.Waypoints
		local prevWp = wps and wps[wpIdx - 1]
		local launchPos = (meta and meta.LaunchPosition) or (prevWp and prevWp.Position) or pos
		local landPos = (meta and meta.LandingPosition) or wp.Position
		local launchVel = meta and meta.LaunchVelocity
		local flightTime = (meta and meta.FlightTime) or 0.55
		if wp.Action == "Jump" and not launchVel then
			launchVel, flightTime = self:_computeBallisticFallback(launchPos, landPos)
		end
		tr = {
			Kind = wp.Action :: string,
			Phase = "Approach",
			LaunchPos = launchPos,
			LandPos = landPos,
			LaunchVel = launchVel,
			FlightTime = flightTime,
			Elapsed = 0,
			StartY = pos.Y,
			BestApproachDist = math.huge,
		}
		self._transition = tr
		self._stuckTimer = 0
		self._lastCheckPos = pos
	end

	tr.Elapsed += dt
	local landPos: Vector3 = tr.LandPos
	local launchPos: Vector3 = tr.LaunchPos
	local flatToLaunch = Vector3.new(launchPos.X - pos.X, 0, launchPos.Z - pos.Z).Magnitude
	local flatToLand = Vector3.new(landPos.X - pos.X, 0, landPos.Z - pos.Z).Magnitude
	local isGrounded = if self.Mover.IsGrounded then self.Mover.IsGrounded() else true

	if tr.Kind == "Jump" then
		if tr.Phase == "Approach" then
			-- Walk precisely onto the launch lip before leaping!
			if flatToLaunch <= 1.65 or tr.Elapsed >= 1.35 then
				tr.Phase = "Airborne"
				tr.Elapsed = 0
				tr.StartY = pos.Y
				-- Recompute live ballistic vector from actual takeoff position for pinpoint landings.
				local g = self.NavGraph.Gravity or 196.2
				local dx = landPos.X - pos.X
				local dz = landPos.Z - pos.Z
				local dy = landPos.Y - pos.Y
				local hPeak = math.clamp(math.max(dy, 0) + 4.4, 4.6, math.max(self.NavGraph.MaxJumpHeight or 7.0, 6.5))
				local vY = math.sqrt(2 * g * hPeak)
				local tUp = vY / g
				local tDown = math.sqrt(2 * math.max(hPeak - dy, 0.35) / g)
				local tTotal = tUp + tDown
				local liveVel = Vector3.new(dx / tTotal, vY, dz / tTotal)
				tr.FlightTime = tTotal
				if self.Mover.LaunchBallistic then
					self.Mover.LaunchBallistic(liveVel)
				else
					self.Mover.Jump()
					self.Mover.MoveTo(landPos)
				end
			else
				self.Mover.MoveTo(Vector3.new(launchPos.X, pos.Y, launchPos.Z))
			end
			return true
		else
			-- Airborne steering & landing check (suppresses Stuck / LookaheadBlocked!)
			local remT = math.max(tr.FlightTime - tr.Elapsed, 0.12)
			local toLand = Vector3.new(landPos.X - pos.X, 0, landPos.Z - pos.Z)
			local desiredSpeed = math.clamp(toLand.Magnitude / remT, 0, math.max(self.MoveSpeed * 1.4, 24))
			local desiredVel = if toLand.Magnitude > 0.1 then toLand.Unit * desiredSpeed else Vector3.zero

			if self.Mover.SteerAirborne then
				self.Mover.SteerAirborne(landPos, desiredVel)
			else
				self.Mover.MoveTo(landPos)
			end

			local landed = (flatToLand <= 2.8 and math.abs(pos.Y - landPos.Y) <= 4.2 and (tr.Elapsed >= math.min(0.22, tr.FlightTime * 0.45) or isGrounded))
			if landed then
				self._transition = nil
				self._stuckTimer = 0
				self._lastCheckPos = pos
				self.WaypointReached:Fire(wpIdx, wp)
				self._waypointIndex = wpIdx + 1
				return true
			end

			-- Missed-jump recovery: replan cleanly if fallen below takeoff/landing or timed out
			local fallenBelow = isGrounded and tr.Elapsed > 0.4 and pos.Y < math.min(tr.StartY, landPos.Y) - 4.0
			if fallenBelow or tr.Elapsed > tr.FlightTime + 1.1 then
				self._transition = nil
				self._stuckTimer = 0
				if self.AutoReplan and self._goal and not self._pendingHandle then
					self.PathBlocked:Fire("MissedJump")
					self:_computePath(self._goal, self._queryOptions)
				end
			end
			return true
		end
	elseif tr.Kind == "Drop" then
		if tr.Phase == "Approach" then
			-- Walk straight off the ledge toward the landing XZ.
			local stepTarget = Vector3.new(landPos.X, pos.Y, landPos.Z)
			self.Mover.MoveTo(stepTarget)
			if pos.Y < tr.StartY - 1.2 or (not isGrounded) or flatToLaunch <= 1.2 or tr.Elapsed >= 1.2 then
				if pos.Y < tr.StartY - 1.2 or (not isGrounded) then
					tr.Phase = "Airborne"
					tr.Elapsed = 0
				end
			end
			-- If already cleanly at landing height/pos (e.g., mock mover teleported/stepped)
			if flatToLand <= 3.0 and math.abs(pos.Y - landPos.Y) <= 3.8 then
				self._transition = nil
				self._stuckTimer = 0
				self._lastCheckPos = pos
				self.WaypointReached:Fire(wpIdx, wp)
				self._waypointIndex = wpIdx + 1
			elseif tr.Elapsed >= 2.2 then
				self._transition = nil
				if self.AutoReplan and self._goal and not self._pendingHandle then
					self.PathBlocked:Fire("MissedDrop")
					self:_computePath(self._goal, self._queryOptions)
				end
			end
			return true
		else
			-- Airborne descent steering toward landing XZ
			local toLand = Vector3.new(landPos.X - pos.X, 0, landPos.Z - pos.Z)
			local desiredVel = if toLand.Magnitude > 0.25 then toLand.Unit * math.min(toLand.Magnitude * 4, self.MoveSpeed) else Vector3.zero
			if self.Mover.SteerAirborne then
				self.Mover.SteerAirborne(landPos, desiredVel)
			else
				self.Mover.MoveTo(landPos)
			end
			if flatToLand <= 3.2 and math.abs(pos.Y - landPos.Y) <= 4.0 and isGrounded then
				self._transition = nil
				self._stuckTimer = 0
				self._lastCheckPos = pos
				self.WaypointReached:Fire(wpIdx, wp)
				self._waypointIndex = wpIdx + 1
				return true
			elseif tr.Elapsed > 2.8 then
				self._transition = nil
				if self.AutoReplan and self._goal and not self._pendingHandle then
					self.PathBlocked:Fire("MissedDrop")
					self:_computePath(self._goal, self._queryOptions)
				end
			end
			return true
		end
	end

	return false
end

function PathAgent:Step(dt: number)
	if self._destroyed or self._paused or self._mode == "Idle" then
		return
	end

	local pos = self.Mover.GetPosition()
	local vel = self.Mover.GetVelocity()
	-- Lock-on facing update (runs every tick even while strafing, backpedaling, or jumping!)
	if self._faceTarget ~= nil and self.Mover.SetFaceDirection then
		local fPos = self:_resolvePointTarget(self._faceTarget)
		if fPos then
			self.Mover.SetFaceDirection(Vector3.new(fPos.X - pos.X, 0, fPos.Z - pos.Z))
		end
	end
	if self.LocalAvoidance then
		local r = if self.Profile then self.Profile.Radius else self.NavGraph.AgentRadius
		self.LocalAvoidance:UpdateAgentState(self.Id, pos, vel, r)
	end

	-- FlowField crowd mode
	if self._mode == "FlowField" then
		local ff = self._flowField
		if not ff then
			self._mode = "Idle"
			return
		end
		local dir, action, remCost = ff:Sample(pos)
		if remCost < self.GoalReachRadius or dir.Magnitude < 1e-3 then
			self.Mover.Stop()
			if remCost <= self.GoalReachRadius then
				self._mode = "Idle"
				self.GoalReached:Fire(pos)
			end
			return
		end
		local prefVel = Vector3.new(dir.X, 0, dir.Z)
		if prefVel.Magnitude > 1e-4 then
			prefVel = prefVel.Unit * self.MoveSpeed
		end
		local safeVel = if self.LocalAvoidance
			then self.LocalAvoidance:ComputeSafeVelocity(self.Id, prefVel)
			else prefVel
		if action == "Jump" then
			self.Mover.Jump()
		end
		local lookAhead = if safeVel.Magnitude > 0.2 then safeVel.Unit * 4.5 else dir * 4.5
		self.Mover.MoveTo(pos + lookAhead)
		return
	end

	-- FollowTarget hysteretic replanning (continues pursuing even stationary distant targets!)
	if self._mode == "FollowTarget" then
		self._followCheckTimer += dt
		if self._followCheckTimer >= 0.25 then
			self._followCheckTimer = 0
			local tPos = self:_resolveTargetPos()
			if tPos then
				local distToT = (tPos - pos).Magnitude
				local needsPlan = (not self._currentPath and distToT > self.GoalReachRadius)
					or not self._followLastGoal
					or (tPos - self._followLastGoal).Magnitude >= self.RepathDistance
				if needsPlan then
					self._goal = tPos
					self._followLastGoal = tPos
					self:_computePath(tPos, self._queryOptions)
				end
			end
		end
	end

	-- Seamless horizon advancement for universal whole-map streaming pursuit
	if self.NavGraph.Streaming and self._goal and self._horizonGoal and not self._transition and not self._pendingHandle then
		local distFinal = (Vector3.new(self._goal.X - pos.X, 0, self._goal.Z - pos.Z)).Magnitude
		local horizonGap = (Vector3.new(self._horizonGoal.X - self._goal.X, 0, self._horizonGoal.Z - self._goal.Z)).Magnitude
		local distHorizon = (Vector3.new(self._horizonGoal.X - pos.X, 0, self._horizonGoal.Z - pos.Z)).Magnitude
		if distFinal > self.GoalReachRadius and horizonGap > 6 and distHorizon <= math.max(self.StreamHorizon * 0.35, 36) then
			self:_computePath(self._goal, self._queryOptions)
			return
		end
	end

	if self._waitingForLink then
		return
	end

	-- Watch NavGraph version changes for live dynamic replanning (skip mid-jump/drop!)
	if self.AutoReplan and not self._transition and self._goal and self.NavGraph.Version ~= self._graphVersionAtPlan and not self._pendingHandle then
		self.PathBlocked:Fire("GraphUpdated")
		self:_computePath(self._goal, self._queryOptions)
		return
	end

	local path = self._currentPath
	if not path or #path.Waypoints == 0 then
		return
	end

	local wps = path.Waypoints
	local idx = self._waypointIndex
	if idx > #wps then
		local finalGoal = self._goal or wps[#wps].Position
		if self.NavGraph.Streaming and self._goal and (Vector3.new(self._goal.X - pos.X, 0, self._goal.Z - pos.Z)).Magnitude > self.GoalReachRadius + 2.0 then
			if self._horizonGoal and (Vector3.new(self._horizonGoal.X - pos.X, 0, self._horizonGoal.Z - pos.Z)).Magnitude <= 12 then
				self._streamDetourBoost = math.min(self._streamDetourBoost + 24, 72)
			end
			self:_computePath(self._goal, self._queryOptions)
			return
		end
		if self._mode == "Path" then
			self._mode = "Idle"
		end
		self._currentPath = nil
		self._transition = nil
		self._streamDetourBoost = 0
		self.Mover.Stop()
		self.GoalReached:Fire(finalGoal)
		return
	end

	local wp: Waypoint = wps[idx]

	-- Dedicated physics-aware Jump / Drop transition state machine
	if wp.Action == "Jump" or wp.Action == "Drop" then
		self:_stepTransition(dt, pos, idx, wp)
		if self._waypointIndex > #wps then
			local finalGoal = self._goal or wp.Position
			if self._mode == "Path" then
				self._mode = "Idle"
			end
			self._currentPath = nil
			self._transition = nil
			self.Mover.Stop()
			self.GoalReached:Fire(finalGoal)
		end
		return
	end

	-- Lookahead obstruction check (only during Walk)
	if self.AutoReplan then
		self._lookaheadTimer += dt
		if self._lookaheadTimer >= self.LookaheadCheckInterval then
			self._lookaheadTimer = 0
			if self:_checkLookaheadBlocked() and self._goal and not self._pendingHandle then
				self.PathBlocked:Fire("Obstructed")
				self:_computePath(self._goal, self._queryOptions)
				return
			end
		end
	end

	-- Stuck detection (only during Walk)
	self._stuckTimer += dt
	if self._stuckTimer >= self.StuckTimeout then
		local moved = (pos - self._lastCheckPos).Magnitude
		self._stuckTimer = 0
		self._lastCheckPos = pos
		if moved < self.StuckDistanceThreshold then
			self.Stuck:Fire(pos, idx)
			if self.NavGraph.Streaming then
				self._streamDetourBoost = math.min(self._streamDetourBoost + 24, 72)
			end
			if self.AutoReplan and self._goal and not self._pendingHandle then
				self:_computePath(self._goal, self._queryOptions)
			end
			return
		end
	end

	local wpPos = wp.Position

	-- Handle Off-Mesh Link transition cleanly
	if wp.Action == "Link" then
		self._waitingForLink = true
		local finished = false
		local function finishFn()
			if finished or self._destroyed then
				return
			end
			finished = true
			self._waitingForLink = false
			self._waypointIndex = idx + 1
			self.WaypointReached:Fire(idx, wp)
		end

		if self.ManualLinkHandling then
			self.OffMeshLinkReached:Fire(wp, finishFn)
			return
		else
			self.OffMeshLinkReached:Fire(wp, finishFn)
			self.Mover.Teleport(wpPos)
			finishFn()
			return
		end
	end

	-- Check waypoint arrival (scalar math, tight vertical tolerance & tighter radius before Jump/Drop!)
	local dx = wpPos.X - pos.X
	local dz = wpPos.Z - pos.Z
	local flatDist = math.sqrt(dx * dx + dz * dz)
	local dy = math.abs(wpPos.Y - pos.Y)
	local nextWp = wps[idx + 1]
	local approachingTransition = nextWp ~= nil and (nextWp.Action == "Jump" or nextWp.Action == "Drop")
	local reachR = if idx == #wps
		then self.GoalReachRadius
		elseif approachingTransition
		then 1.8
		else self.WaypointReachRadius
	if flatDist <= reachR and dy <= self.VerticalReachTolerance then
		self.WaypointReached:Fire(idx, wp)
		self._streamDetourBoost = 0
		self._waypointIndex = idx + 1
		if self._waypointIndex > #wps then
			local finalGoal = self._goal or wpPos
			if self.NavGraph.Streaming and self._goal and (Vector3.new(self._goal.X - pos.X, 0, self._goal.Z - pos.Z)).Magnitude > self.GoalReachRadius + 2.0 then
				self:_computePath(self._goal, self._queryOptions)
				return
			end
			if self._mode == "Path" then
				self._mode = "Idle"
			end
			self._currentPath = nil
			self.Mover.Stop()
			self.GoalReached:Fire(finalGoal)
			return
		end
		wp = wps[self._waypointIndex]
		if wp.Action == "Jump" or wp.Action == "Drop" then
			self:_stepTransition(dt, pos, self._waypointIndex, wp)
			return
		end
		wpPos = wp.Position
		dx = wpPos.X - pos.X
		dz = wpPos.Z - pos.Z
		flatDist = math.sqrt(dx * dx + dz * dz)
	end

	-- Steering with optional LocalAvoidance (disabled when approaching a jump/drop lip!)
	local moveTarget = wpPos
	if self.LocalAvoidance and not approachingTransition and wp.Action == "Walk" and flatDist > 0.2 then
		local inv = 1 / flatDist
		local prefVel = Vector3.new(dx * inv * self.MoveSpeed, 0, dz * inv * self.MoveSpeed)
		local safeVel = self.LocalAvoidance:ComputeSafeVelocity(self.Id, prefVel)
		local sMag = safeVel.Magnitude
		if sMag > 0.2 then
			local stepLen = math.min(flatDist, math.max(sMag * 0.5, 3.0))
			local scale = stepLen / sMag
			moveTarget = Vector3.new(pos.X + safeVel.X * scale, wpPos.Y, pos.Z + safeVel.Z * scale)
		end
	end

	self.Mover.MoveTo(moveTarget)
end

function PathAgent:Pause()
	self._paused = true
	self.Mover.Stop()
end

function PathAgent:Resume()
	self._paused = false
	self._stuckTimer = 0
	self._lastCheckPos = self.Mover.GetPosition()
end

function PathAgent:Cancel()
	self:_cancelPendingRequest()
	self._mode = "Idle"
	self._waitingForLink = false
	self._transition = nil
	self._currentPath = nil
	self._goal = nil
	self._horizonGoal = nil
	self._streamDetourBoost = 0
	self._followTarget = nil
	self._flowField = nil
	self.Mover.Stop()
end

function PathAgent:GetState()
	return {
		Mode = self._mode,
		Paused = self._paused,
		WaypointIndex = self._waypointIndex,
		Goal = self._goal,
		HasPath = self._currentPath ~= nil,
		WaitingForLink = self._waitingForLink,
	}
end

function PathAgent:Destroy()
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._faceTarget = nil
	if self.Mover.SetFaceDirection then
		self.Mover.SetFaceDirection(nil)
	end
	self:Cancel()
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
	if self.LocalAvoidance then
		self.LocalAvoidance:UnregisterAgent(self.Id)
	end
	self.WaypointReached:Destroy()
	self.PathBlocked:Destroy()
	self.PathRecomputed:Destroy()
	self.GoalReached:Destroy()
	self.Failed:Destroy()
	self.OffMeshLinkReached:Destroy()
	self.Stuck:Destroy()
end

return PathAgent

end

__apEnsureNode("Debug.DebugVisualizer")
__AP_MODULES["Debug.DebugVisualizer"] = function(script, require)
--[[
	AdvancedPathfinding.Debug.DebugVisualizer
	Zero-physics debug rendering using HandleAdornments attached to a single anchor Part.
	Visualizes NavGraph nodes/layers/edges, HierarchicalGraph portals, paths, and FlowFields.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)

type PathResult = Types.PathResult
type ActionType = Types.ActionType

local ACTION_COLORS: { [ActionType]: Color3 } = {
	Walk = Color3.fromRGB(60, 235, 110),
	Jump = Color3.fromRGB(45, 220, 255),
	Drop = Color3.fromRGB(255, 145, 45),
	Link = Color3.fromRGB(235, 80, 255),
	Climb = Color3.fromRGB(255, 230, 70),
}

local DebugVisualizer = {}
DebugVisualizer.__index = DebugVisualizer

function DebugVisualizer.new(options: { Enabled: boolean?, FolderName: string? }?)
	local opts = options or {}
	local folderName = opts.FolderName or "__PathfindingDebug"
	local existing = workspace:FindFirstChild(folderName)
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = folderName
		folder.Parent = workspace
	end

	local anchor = folder:FindFirstChild("Anchor") :: Part?
	if not anchor then
		local p = Instance.new("Part")
		p.Name = "Anchor"
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Transparency = 1
		p.Size = Vector3.new(1, 1, 1)
		p.Position = Vector3.zero
		p.Parent = folder
		anchor = p
	end

	local self = setmetatable({
		Enabled = if opts.Enabled ~= nil then opts.Enabled else true,
		Folder = folder,
		Anchor = anchor :: Part,
		_tags = {} :: { [string]: { Instance } },
	}, DebugVisualizer)
	return self
end

function DebugVisualizer:_register(tag: string, inst: Instance)
	local list = self._tags[tag]
	if not list then
		list = {}
		self._tags[tag] = list
	end
	table.insert(list, inst)
end

function DebugVisualizer:_drawSphere(tag: string, pos: Vector3, radius: number, color: Color3, transparency: number?)
	local ad = Instance.new("SphereHandleAdornment")
	ad.Adornee = self.Anchor
	ad.CFrame = CFrame.new(pos)
	ad.Radius = radius
	ad.Color3 = color
	ad.Transparency = transparency or 0.25
	ad.AlwaysOnTop = false
	ad.ZIndex = 1
	ad.Visible = self.Enabled
	ad.Parent = self.Folder
	self:_register(tag, ad)
end

function DebugVisualizer:_drawLine(tag: string, posA: Vector3, posB: Vector3, thickness: number, color: Color3, transparency: number?)
	local delta = posB - posA
	local len = delta.Magnitude
	if len < 0.05 then
		return
	end
	local ad = Instance.new("LineHandleAdornment")
	ad.Adornee = self.Anchor
	ad.CFrame = CFrame.lookAt(posA, posB)
	ad.Length = len
	ad.Thickness = thickness
	ad.Color3 = color
	ad.Transparency = transparency or 0.2
	ad.AlwaysOnTop = false
	ad.ZIndex = 2
	ad.Visible = self.Enabled
	ad.Parent = self.Folder
	self:_register(tag, ad)
end

function DebugVisualizer:_drawJumpArc(tag: string, posA: Vector3, posB: Vector3, meta: { [string]: any }?, thickness: number, color: Color3, transparency: number?)
	local launch = (meta and meta.LaunchPosition) or posA
	local land = (meta and meta.LandingPosition) or posB
	local offset = Vector3.new(0, 0.75, 0)
	local apexY = (meta and meta.ApexY) or (math.max(launch.Y, land.Y) + 4.2)
	local mid = Vector3.new((launch.X + land.X) * 0.5, apexY + (apexY - math.max(launch.Y, land.Y)) * 0.35, (launch.Z + land.Z) * 0.5)
	local segs = 6
	local prev = launch + offset
	for s = 1, segs do
		local t = s / segs
		local omt = 1 - t
		local pt = (omt * omt) * launch + (2 * omt * t) * mid + (t * t) * land + offset
		self:_drawLine(tag, prev, pt, thickness, color, transparency)
		prev = pt
	end
end

function DebugVisualizer:DrawNavGraph(navGraph: any, options: { Tag: string?, DrawWalkEdges: boolean?, MaxNodes: number? }?)
	local opts = options or {}
	local tag = opts.Tag or "NavGraph"
	self:Clear(tag)

	local maxNodes = opts.MaxNodes or 1400
	local drawWalk = opts.DrawWalkEdges == true
	local drawn = 0

	for _, node in pairs(navGraph.Nodes) do
		drawn += 1
		if drawn > maxNodes then
			break
		end
		local color = if node.BaseCost > 2
			then Color3.fromRGB(255, 80, 40)
			elseif node.Position.Y > 12
			then Color3.fromRGB(255, 220, 80)
			elseif node.Layer > 1
			then Color3.fromRGB(80, 175, 255)
			else Color3.fromRGB(115, 220, 130)
		self:_drawSphere(tag, node.Position + Vector3.new(0, 0.25, 0), 0.2, color, 0.5)

		for _, edge in ipairs(node.Edges) do
			if edge.Action ~= "Walk" or drawWalk then
				local target = navGraph.Nodes[edge.To]
				if target then
					local eColor = ACTION_COLORS[edge.Action] or Color3.new(1, 1, 1)
					if edge.Action == "Jump" then
						-- Lightweight 2-segment arc preview for graph overlay (full 6-segment arcs are drawn on active paths!)
						local launch = (edge.Metadata and edge.Metadata.LaunchPosition) or node.Position
						local land = (edge.Metadata and edge.Metadata.LandingPosition) or target.Position
						local apexY = (edge.Metadata and edge.Metadata.ApexY) or (math.max(launch.Y, land.Y) + 3.5)
						local mid = Vector3.new((launch.X + land.X) * 0.5, apexY + 0.5, (launch.Z + land.Z) * 0.5)
						self:_drawLine(tag, launch + Vector3.new(0, 0.35, 0), mid, 1.5, eColor, 0.55)
						self:_drawLine(tag, mid, land + Vector3.new(0, 0.35, 0), 1.5, eColor, 0.55)
					elseif edge.Action == "Drop" then
						local lip = (edge.Metadata and edge.Metadata.LaunchPosition) or node.Position
						local dropTop = Vector3.new(target.Position.X, lip.Y + 0.35, target.Position.Z)
						self:_drawLine(tag, lip + Vector3.new(0, 0.35, 0), dropTop, 2.2, eColor, 0.35)
						self:_drawLine(tag, dropTop, target.Position + Vector3.new(0, 0.35, 0), 2.2, eColor, 0.35)
					else
						local offset = Vector3.new(0, 0.45, 0)
						self:_drawLine(tag, node.Position + offset, target.Position + offset, if edge.Action == "Walk" then 1 else 2.5, eColor, 0.35)
					end
				end
			end
		end
	end
end

function DebugVisualizer:DrawHierarchicalGraph(hpaGraph: any, tag: string?)
	local t = tag or "HPA"
	self:Clear(t)
	for _, portal in pairs(hpaGraph.Portals) do
		self:_drawSphere(t, portal.Position + Vector3.new(0, 0.6, 0), 0.45, Color3.fromRGB(255, 230, 80), 0.2)
		for _, ae in ipairs(portal.Edges) do
			if not ae.IsIntra then
				local target = hpaGraph.Portals[ae.To]
				if target then
					self:_drawLine(t, portal.Position + Vector3.new(0, 0.6, 0), target.Position + Vector3.new(0, 0.6, 0), 2, Color3.fromRGB(255, 200, 50), 0.3)
				end
			end
		end
	end
end

function DebugVisualizer:DrawPath(pathResult: PathResult, tag: string?, color: Color3?)
	local t = tag or "Path"
	self:Clear(t)
	local wps = pathResult.Waypoints
	if #wps == 0 then
		return
	end
	local offset = Vector3.new(0, 0.85, 0)
	for i = 1, #wps do
		local wp = wps[i]
		local wpColor = if i == 1
			then Color3.fromRGB(90, 255, 90)
			elseif i == #wps
			then Color3.fromRGB(255, 70, 70)
			else (ACTION_COLORS[wp.Action] or color or Color3.fromRGB(255, 255, 255))
		self:_drawSphere(t, wp.Position + offset, if wp.Action == "Walk" then 0.35 else 0.55, wpColor, 0.15)
		if i > 1 then
			local prev = wps[i - 1]
			local lineColor = if wp.Action ~= "Walk" then ACTION_COLORS[wp.Action] else (color or Color3.fromRGB(60, 235, 110))
			if wp.Action == "Jump" then
				self:_drawJumpArc(t, prev.Position, wp.Position, wp.Metadata, 3.2, lineColor, 0.08)
			elseif wp.Action == "Drop" then
				local lip = (wp.Metadata and wp.Metadata.LaunchPosition) or prev.Position
				local dropTop = Vector3.new(wp.Position.X, lip.Y + 0.85, wp.Position.Z)
				self:_drawLine(t, prev.Position + offset, lip + offset, 3, lineColor, 0.1)
				self:_drawLine(t, lip + offset, dropTop, 3.2, lineColor, 0.08)
				self:_drawLine(t, dropTop, wp.Position + offset, 3.2, lineColor, 0.08)
			else
				self:_drawLine(t, prev.Position + offset, wp.Position + offset, 3, lineColor, 0.1)
			end
		end
	end
end

function DebugVisualizer:DrawFlowField(flowField: any, stride: number?, tag: string?)
	local t = tag or "FlowField"
	self:Clear(t)
	local step = stride or 1
	local idx = 0
	for nid, vec in pairs(flowField.FlowVectors) do
		idx += 1
		if step == 1 or idx % step == 0 then
			local node = flowField.NavGraph.Nodes[nid]
			if node and vec.Magnitude > 0.05 then
				local p = node.Position + Vector3.new(0, 0.6, 0)
				self:_drawLine(t, p, p + vec * 2.2, 2, Color3.fromRGB(100, 195, 255), 0.35)
			end
		end
	end
end

function DebugVisualizer:SetEnabled(enabled: boolean)
	self.Enabled = enabled
	for _, list in pairs(self._tags) do
		for i = 1, #list do
			local inst = list[i]
			if inst:IsA("HandleAdornment") then
				inst.Visible = enabled
			end
		end
	end
end

function DebugVisualizer:Clear(tag: string?)
	if tag then
		local list = self._tags[tag]
		if list then
			for i = 1, #list do
				list[i]:Destroy()
			end
			self._tags[tag] = nil
		end
		return
	end
	for tName, list in pairs(self._tags) do
		for i = 1, #list do
			list[i]:Destroy()
		end
		self._tags[tName] = nil
	end
end

function DebugVisualizer:Destroy()
	self:Clear()
	if self.Folder then
		self.Folder:Destroy()
	end
end

return DebugVisualizer
end

local Players = game:GetService("Players")

local Types = __apRequire("Types")
local Signal = __apRequire("Signal")
local BinaryHeap = __apRequire("DataStructures.BinaryHeap")
local SpatialHash = __apRequire("DataStructures.SpatialHash")
local NavGraph = __apRequire("Core.NavGraph")
local AStar = __apRequire("Solvers.AStar")
local HPASolver = __apRequire("Solvers.HPASolver")
local PathSmoother = __apRequire("PostProcess.PathSmoother")
local PathAgent = __apRequire("Movement.PathAgent")
local DebugVisualizer = __apRequire("Debug.DebugVisualizer")

local globalEnv = (type(getgenv) == "function" and getgenv()) or _G
if type(globalEnv.__AP_FollowHandles) == "table" then
	for _, oldHandle in ipairs(globalEnv.__AP_FollowHandles) do
		pcall(function()
			oldHandle.Destroy()
		end)
	end
end
globalEnv.__AP_FollowHandles = {}

local function resolveTargetPosition(target)
	if target == nil then
		return nil
	end
	local t = typeof(target)
	if t == "Vector3" then
		return target
	elseif t == "function" then
		return target()
	elseif t == "Instance" then
		if target:IsA("Player") then
			local ch = target.Character
			if ch then
				local rp = ch.PrimaryPart or ch:FindFirstChild("HumanoidRootPart")
				if rp and rp:IsA("BasePart") then
					return rp.Position
				end
				return ch:GetPivot().Position
			end
			return nil
		elseif target:IsA("BasePart") then
			return target.Position
		elseif target:IsA("Model") then
			local rp = target.PrimaryPart or target:FindFirstChild("HumanoidRootPart")
			if rp and rp:IsA("BasePart") then
				return rp.Position
			end
			return target:GetPivot().Position
		end
	elseif t == "string" then
		local q = string.lower(target)
		local exact = nil
		local partial = nil
		for _, plr in ipairs(Players:GetPlayers()) do
			local n = string.lower(plr.Name)
			local dn = string.lower(plr.DisplayName)
			if n == q or dn == q then
				exact = plr
				break
			elseif (string.find(n, q, 1, true) or string.find(dn, q, 1, true)) and not partial then
				partial = plr
			end
		end
		local chosen = exact or partial
		if chosen and chosen.Character then
			local ch = chosen.Character
			local rp = ch.PrimaryPart or ch:FindFirstChild("HumanoidRootPart")
			if rp and rp:IsA("BasePart") then
				return rp.Position
			end
			return ch:GetPivot().Position
		end
	end
	return nil
end

local function startFollow(followerOrTarget, targetOrOptions, maybeOptions)
	local followerRig = nil
	local rawTarget = nil
	local opts = {}

	if typeof(followerOrTarget) == "Instance" and followerOrTarget:IsA("Model") and targetOrOptions ~= nil and typeof(targetOrOptions) ~= "table" then
		followerRig = followerOrTarget
		rawTarget = targetOrOptions
		if type(maybeOptions) == "table" then
			opts = maybeOptions
		end
	else
		rawTarget = followerOrTarget
		if type(targetOrOptions) == "table" then
			opts = targetOrOptions
		end
		if opts.Follower and typeof(opts.Follower) == "Instance" and opts.Follower:IsA("Model") then
			followerRig = opts.Follower
		else
			local lp = Players.LocalPlayer
			assert(lp and lp.Character, "[FollowCharacter] Pass opts.Follower or run on a client with LocalPlayer.Character")
			followerRig = lp.Character
		end
	end

	local vis = if opts.ShowPath ~= false
		then DebugVisualizer.new({ Enabled = true, FolderName = "__APFollowDebug" })
		else nil

	local function buildIgnoreList()
		local list = {}
		if opts.IgnoreInstances then
			for _, inst in ipairs(opts.IgnoreInstances) do
				table.insert(list, inst)
			end
		end
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr.Character then
				table.insert(list, plr.Character)
			end
		end
		if followerRig then
			table.insert(list, followerRig)
		end
		if vis and vis.Folder then
			table.insert(list, vis.Folder)
		end
		return list
	end

	local graph = NavGraph.new({
		Streaming = true,
		CellSize = opts.CellSize or 4,
		ChunkSize = opts.ChunkSize or 8,
		MaxCachedChunks = opts.MaxCachedChunks or 80,
		StreamVerticalPadding = opts.StreamVerticalPadding or 60,
		AgentRadius = opts.AgentRadius or 1.4,
		AgentHeight = opts.AgentHeight or 5,
		StepHeight = opts.StepHeight or 2.2,
		MaxJumpDistance = opts.MaxJumpDistance or 14,
		MaxJumpHeight = opts.MaxJumpHeight or 7.0,
		MaxDropHeight = opts.MaxDropHeight or 22,
		BakeYieldInterval = 0,
		IgnoreInstances = buildIgnoreList(),
	})

	local function refreshIgnore()
		local ig = buildIgnoreList()
		graph.RaycastParams.FilterDescendantsInstances = ig
		graph.OverlapParams.FilterDescendantsInstances = ig
	end

	local charConns = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		table.insert(charConns, plr.CharacterAdded:Connect(refreshIgnore))
	end
	table.insert(charConns, Players.PlayerAdded:Connect(function(plr)
		table.insert(charConns, plr.CharacterAdded:Connect(refreshIgnore))
	end))

	local agent = PathAgent.new({
		Rig = followerRig,
		NavGraph = graph,
		GoalReachRadius = opts.StopDistance or 4.5,
		RepathDistance = opts.RepathDistance or 4.0,
		StreamHorizon = opts.HorizonDistance or 128,
		StreamCorridorWidth = opts.CorridorWidth or 32,
	})

	if vis then
		agent.PathRecomputed:Connect(function(res)
			vis:DrawPath(res, "FollowPath", Color3.fromRGB(56, 189, 248))
		end)
	end

	local currentTarget = rawTarget
	local function setTarget(newTarget)
		currentTarget = newTarget
		agent:FollowTarget(function()
			return resolveTargetPosition(currentTarget)
		end, {
			Algorithm = opts.Algorithm or "AStar",
			SmoothPath = opts.SmoothPath ~= false,
			AllowPartialPath = true,
		})
		if opts.FaceTarget then
			agent:SetFaceTarget(function()
				return resolveTargetPosition(currentTarget)
			end)
		end
	end

	setTarget(rawTarget)

	local destroyed = false
	local handle
	handle = {
		Agent = agent,
		Graph = graph,
		Visualizer = vis,
		SetTarget = setTarget,
		SetFaceTarget = function(enabled)
			if enabled then
				agent:SetFaceTarget(function()
					return resolveTargetPosition(currentTarget)
				end)
			else
				agent:SetFaceTarget(nil)
			end
		end,
		Pause = function()
			agent:Pause()
		end,
		Resume = function()
			agent:Resume()
		end,
		GetState = function()
			return agent:GetState()
		end,
		Destroy = function()
			if destroyed then
				return
			end
			destroyed = true
			for _, c in ipairs(charConns) do
				c:Disconnect()
			end
			table.clear(charConns)
			agent:Destroy()
			if vis then
				vis:Destroy()
			end
			graph:Destroy()
		end,
	}

	table.insert(globalEnv.__AP_FollowHandles, handle)
	return handle
end

local function stopAll()
	if type(globalEnv.__AP_FollowHandles) == "table" then
		for _, h in ipairs(globalEnv.__AP_FollowHandles) do
			pcall(function()
				h.Destroy()
			end)
		end
		table.clear(globalEnv.__AP_FollowHandles)
	end
end

local FollowAPI = setmetatable({
	Version = "1.1.0-universal",
	Start = startFollow,
	StopAll = stopAll,
	Engine = {
		Types = Types,
		Signal = Signal,
		BinaryHeap = BinaryHeap,
		SpatialHash = SpatialHash,
		NavGraph = NavGraph,
		AStar = AStar,
		HPASolver = HPASolver,
		PathSmoother = PathSmoother,
		PathAgent = PathAgent,
		DebugVisualizer = DebugVisualizer,
	},
}, {
	__call = function(_, ...)
		return startFollow(...)
	end,
})

return FollowAPI
