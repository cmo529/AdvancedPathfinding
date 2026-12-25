--!strict
--!native
--[[
	AdvancedPathfinding.Solvers.FlowField
	Reverse-edge Dijkstra integration & smoothed 3D vector flow field for crowd/swarm steering.
	Supports multiple simultaneous goals, one-way drops/links via IncomingEdges, and O(1) sampling.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)
local BinaryHeap = require(Root.DataStructures.BinaryHeap)

type ActionType = Types.ActionType
type AgentProfile = Types.AgentProfile
type NavNode = Types.NavNode
type NavEdge = Types.NavEdge

export type FlowFieldOptions = {
	AgentProfile: AgentProfile?,
	ExcludeTags: { [string]: boolean }?,
}

local FlowField = {}
FlowField.__index = FlowField

function FlowField.new(navGraph: any, goals: { Vector3 } | Vector3, options: FlowFieldOptions?)
	local opts: FlowFieldOptions = options or {}
	local self = setmetatable({
		NavGraph = navGraph,
		Options = opts,
		Goals = {} :: { Vector3 },
		GoalNodeIds = {} :: { [number]: boolean },
		Integration = {} :: { [number]: number },
		BestNext = {} :: { [number]: number },
		BestAction = {} :: { [number]: ActionType },
		FlowVectors = {} :: { [number]: Vector3 },
	}, FlowField)

	self:Rebuild(goals)
	return self
end

local function isEdgeAllowed(edge: NavEdge, fromNode: NavNode, toNode: NavNode, opts: FlowFieldOptions): number?
	local profile = opts.AgentProfile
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
		if act == "Walk" and profile.Radius > 0 and fromNode.Clearance < profile.Radius then
			return nil
		end
	end
	if opts.ExcludeTags and fromNode.CostTag and opts.ExcludeTags[fromNode.CostTag] then
		return nil
	end
	local cost = edge.Cost
	if profile and profile.CostMultipliers and fromNode.CostTag then
		local mult = profile.CostMultipliers[fromNode.CostTag]
		if mult then
			cost *= mult
		end
	end
	return math.max(cost, 0.001)
end

function FlowField:Rebuild(goals: { Vector3 } | Vector3)
	table.clear(self.Goals)
	table.clear(self.GoalNodeIds)
	table.clear(self.Integration)
	table.clear(self.BestNext)
	table.clear(self.BestAction)
	table.clear(self.FlowVectors)

	local goalList: { Vector3 }
	if typeof(goals) == "Vector3" then
		goalList = { goals }
	else
		goalList = goals :: { Vector3 }
	end

	local navGraph = self.NavGraph
	local nodes = navGraph.Nodes
	local opts = self.Options
	local heap = BinaryHeap.new()

	for _, gPos in ipairs(goalList) do
		table.insert(self.Goals, gPos)
		local gNode = navGraph:GetNearestNode(gPos, navGraph.CellSize * 6, opts.AgentProfile)
		if gNode then
			self.GoalNodeIds[gNode.Id] = true
			self.Integration[gNode.Id] = 0
			self.BestAction[gNode.Id] = "Walk"
			heap:UpdateOrPush(gNode.Id, 0)
		end
	end

	-- Reverse-edge Dijkstra over IncomingEdges (respects one-way drops & links!)
	local closed: { [number]: boolean } = {}
	while not heap:IsEmpty() do
		local curId = heap:Pop() :: number
		if closed[curId] then
			continue
		end
		closed[curId] = true
		local curNode = nodes[curId]
		local curDist = self.Integration[curId]

		for _, edge in ipairs(curNode.IncomingEdges) do
			local prevId = edge.From
			if not closed[prevId] then
				local prevNode = nodes[prevId]
				if prevNode then
					local stepCost = isEdgeAllowed(edge, prevNode, curNode, opts)
					if stepCost then
						local tent = curDist + stepCost
						local old = self.Integration[prevId]
						if old == nil or tent < old then
							self.Integration[prevId] = tent
							self.BestNext[prevId] = curId
							self.BestAction[prevId] = edge.Action
							heap:UpdateOrPush(prevId, tent)
						end
					end
				end
			end
		end
	end

	-- Build smoothed 3D flow vectors
	for nid, dist in pairs(self.Integration) do
		if self.GoalNodeIds[nid] then
			self.FlowVectors[nid] = Vector3.zero
		else
			local node = nodes[nid]
			local bestNextId = self.BestNext[nid]
			local bestAct: ActionType = self.BestAction[nid] or "Walk"
			if bestAct ~= "Walk" and bestNextId and nodes[bestNextId] then
				local dir = nodes[bestNextId].Position - node.Position
				self.FlowVectors[nid] = if dir.Magnitude > 1e-4 then dir.Unit else Vector3.zero
			else
				-- Smooth gradient weighted across all lower-cost Walk neighbors (scalar math, zero Vector3 allocs)
				local ax, ay, az = 0, 0, 0
				local np = node.Position
				local npx, npy, npz = np.X, np.Y, np.Z
				for _, e in ipairs(node.Edges) do
					if e.Action == "Walk" then
						local nbDist = self.Integration[e.To]
						if nbDist and nbDist < dist then
							local nbp = nodes[e.To].Position
							local dx = nbp.X - npx
							local dy = nbp.Y - npy
							local dz = nbp.Z - npz
							local dLen = math.sqrt(dx * dx + dy * dy + dz * dz)
							if dLen > 1e-4 then
								local cost = if e.Cost > 0.01 then e.Cost else 0.01
								local w = (dist - nbDist) / (cost * dLen)
								ax += dx * w
								ay += dy * w
								az += dz * w
							end
						end
					end
				end
				local aLen = math.sqrt(ax * ax + ay * ay + az * az)
				if aLen > 1e-4 then
					self.FlowVectors[nid] = Vector3.new(ax / aLen, ay / aLen, az / aLen)
				elseif bestNextId and nodes[bestNextId] then
					local dir = nodes[bestNextId].Position - np
					self.FlowVectors[nid] = if dir.Magnitude > 1e-4 then dir.Unit else Vector3.zero
				else
					self.FlowVectors[nid] = Vector3.zero
				end
			end
		end
	end
end

function FlowField:Sample(position: Vector3): (Vector3, ActionType, number)
	local node = self.NavGraph:GetNearestNode(position, self.NavGraph.CellSize * 4, self.Options.AgentProfile)
	if not node then
		return Vector3.zero, "Walk", math.huge
	end
	local cost = self.Integration[node.Id]
	if cost == nil then
		return Vector3.zero, "Walk", math.huge
	end
	local vec = self.FlowVectors[node.Id] or Vector3.zero
	local act: ActionType = self.BestAction[node.Id] or "Walk"
	return vec, act, cost
end

function FlowField:GetNextNode(position: Vector3): NavNode?
	local node = self.NavGraph:GetNearestNode(position, self.NavGraph.CellSize * 4, self.Options.AgentProfile)
	if not node then
		return nil
	end
	local nextId = self.BestNext[node.Id]
	if not nextId then
		return nil
	end
	return self.NavGraph.Nodes[nextId]
end

return FlowField
