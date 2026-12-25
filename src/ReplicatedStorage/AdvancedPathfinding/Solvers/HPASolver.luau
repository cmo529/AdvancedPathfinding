--!strict
--!native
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
