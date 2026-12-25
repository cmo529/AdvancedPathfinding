--!strict
--!native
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

export type SearchContext = {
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

