--!strict
--[[
	AdvancedPathfinding
	Complete custom 3D pathfinding engine for Roblox built from scratch (zero PathfindingService).

	Quick start:
		local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
		local graph = AP.CreateNavGraph({ BoundsMin = ..., BoundsMax = ..., CellSize = 4 })
		graph:Bake()
		local result = AP.FindPath(graph, startPos, goalPos, { Algorithm = "ThetaStar", SmoothPath = true })
]]

local Types = require(script.Types)
local Signal = require(script.Signal)
local BinaryHeap = require(script.DataStructures.BinaryHeap)
local SpatialHash = require(script.DataStructures.SpatialHash)
local NavGraph = require(script.Core.NavGraph)
local HierarchicalGraph = require(script.Core.HierarchicalGraph)
local AStar = require(script.Solvers.AStar)
local HPASolver = require(script.Solvers.HPASolver)
local FlowField = require(script.Solvers.FlowField)
local PathSmoother = require(script.PostProcess.PathSmoother)
local LocalAvoidance = require(script.Movement.LocalAvoidance)
local PathScheduler = require(script.Movement.PathScheduler)
local PathAgent = require(script.Movement.PathAgent)
local ThreatMap = require(script.Movement.ThreatMap)
local DebugVisualizer = require(script.Debug.DebugVisualizer)

local AdvancedPathfinding = {}

AdvancedPathfinding.Version = "1.0.0"

-- Enum-like constants
AdvancedPathfinding.Actions = Types.Actions
AdvancedPathfinding.Algorithms = Types.Algorithms
AdvancedPathfinding.Statuses = Types.Statuses
AdvancedPathfinding.Priority = PathScheduler.Priority

-- Submodule exports
AdvancedPathfinding.Types = Types
AdvancedPathfinding.Signal = Signal
AdvancedPathfinding.BinaryHeap = BinaryHeap
AdvancedPathfinding.SpatialHash = SpatialHash
AdvancedPathfinding.NavGraph = NavGraph
AdvancedPathfinding.HierarchicalGraph = HierarchicalGraph
AdvancedPathfinding.AStar = AStar
AdvancedPathfinding.HPASolver = HPASolver
AdvancedPathfinding.FlowField = FlowField
AdvancedPathfinding.PathSmoother = PathSmoother
AdvancedPathfinding.LocalAvoidance = LocalAvoidance
AdvancedPathfinding.PathScheduler = PathScheduler
AdvancedPathfinding.PathAgent = PathAgent
AdvancedPathfinding.ThreatMap = ThreatMap
AdvancedPathfinding.DebugVisualizer = DebugVisualizer

function AdvancedPathfinding.DefaultProfile(overrides: { [string]: any }?): Types.AgentProfile
	local profile: Types.AgentProfile = {
		Radius = 2,
		Height = 5,
		StepHeight = 2.2,
		MaxSlopeAngle = 45,
		MaxJumpDistance = 14,
		MaxJumpHeight = 7.0,
		MaxDropHeight = 22,
		CanJump = true,
		CanDrop = true,
		CanUseLinks = true,
		WallClearanceWeight = 0.25,
		CostMultipliers = nil,
	}
	if overrides then
		for k, v in pairs(overrides) do
			(profile :: any)[k] = v
		end
	end
	return profile
end

function AdvancedPathfinding.CreateNavGraph(config: Types.NavGraphConfig?)
	return NavGraph.new(config)
end

function AdvancedPathfinding.CreateUniversalNavGraph(config: Types.NavGraphConfig?)
	local cfg: Types.NavGraphConfig = if config then table.clone(config) else {}
	if cfg.Streaming == nil then cfg.Streaming = true end
	if cfg.CellSize == nil then cfg.CellSize = 4 end
	if cfg.ChunkSize == nil then cfg.ChunkSize = 8 end
	if cfg.MaxCachedChunks == nil then cfg.MaxCachedChunks = 80 end
	if cfg.StreamVerticalPadding == nil then cfg.StreamVerticalPadding = 60 end
	if cfg.BakeYieldInterval == nil then cfg.BakeYieldInterval = 0 end
	return NavGraph.new(cfg)
end

local function resolveFollowTarget(target: any): Vector3?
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
		local Players = game:GetService("Players")
		local q = string.lower(target)
		local exact: Player? = nil
		local partial: Player? = nil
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

function AdvancedPathfinding.FollowCharacter(followerOrTarget: any, targetOrOptions: any, maybeOptions: any?)
	local Players = game:GetService("Players")
	local followerRig: Model? = nil
	local rawTarget: any = nil
	local opts: { [string]: any } = {}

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
			assert(lp and lp.Character, "FollowCharacter requires a Follower rig or Players.LocalPlayer.Character")
			followerRig = lp.Character
		end
	end

	local vis = if opts.ShowPath ~= false
		then DebugVisualizer.new({ Enabled = true, FolderName = "__APFollowDebug" })
		else nil

	local function buildIgnoreList(): { Instance }
		local list: { Instance } = {}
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

	local graph = AdvancedPathfinding.CreateUniversalNavGraph({
		CellSize = opts.CellSize or 4,
		ChunkSize = opts.ChunkSize or 8,
		MaxCachedChunks = opts.MaxCachedChunks or 80,
		StreamVerticalPadding = opts.StreamVerticalPadding or 60,
		IgnoreInstances = buildIgnoreList(),
	})

	local function refreshIgnore()
		local ig = buildIgnoreList()
		graph.RaycastParams.FilterDescendantsInstances = ig
		graph.OverlapParams.FilterDescendantsInstances = ig
	end

	local charConns: { RBXScriptConnection } = {}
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
	local function setTarget(newTarget: any)
		currentTarget = newTarget
		agent:FollowTarget(function()
			return resolveFollowTarget(currentTarget)
		end, {
			Algorithm = opts.Algorithm or "AStar",
			SmoothPath = opts.SmoothPath ~= false,
			AllowPartialPath = true,
		})
		if opts.FaceTarget then
			agent:SetFaceTarget(function()
				return resolveFollowTarget(currentTarget)
			end)
		end
	end

	setTarget(rawTarget)

	return {
		Agent = agent,
		Graph = graph,
		Visualizer = vis,
		SetTarget = setTarget,
		SetFaceTarget = function(enabled: boolean)
			if enabled then
				agent:SetFaceTarget(function()
					return resolveFollowTarget(currentTarget)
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
end

function AdvancedPathfinding.CreateEmptyNavGraph(cellSize: number?, chunkSize: number?)
	return NavGraph.CreateEmpty(cellSize, chunkSize)
end

function AdvancedPathfinding.CreateHierarchicalGraph(navGraph: any)
	return HierarchicalGraph.new(navGraph)
end

function AdvancedPathfinding.CreateFlowField(navGraph: any, goals: { Vector3 } | Vector3, options: any?)
	return FlowField.new(navGraph, goals, options)
end

function AdvancedPathfinding.CreateScheduler(options: any?)
	return PathScheduler.new(options)
end

function AdvancedPathfinding.CreateLocalAvoidance(options: any?)
	return LocalAvoidance.new(options)
end

function AdvancedPathfinding.CreateAgent(config: any)
	return PathAgent.new(config)
end

function AdvancedPathfinding.CreateThreatMap()
	return ThreatMap.new()
end

function AdvancedPathfinding.CreateVisualizer(options: any?)
	return DebugVisualizer.new(options)
end

function AdvancedPathfinding.FindPath(
	navGraph: any,
	startPos: Vector3,
	goalPos: Vector3,
	options: Types.QueryOptions?
): Types.PathResult
	local opts: Types.QueryOptions = options or {}
	local hpa = opts.HierarchicalGraph
	local result: Types.PathResult

	if (opts.Algorithm == "HPA" or (opts.Algorithm == nil and hpa ~= nil)) and hpa ~= nil then
		result = HPASolver.FindPath(hpa, startPos, goalPos, opts)
	else
		result = AStar.FindPath(navGraph, startPos, goalPos, opts)
	end

	if (result.Status == "Success" or result.Status == "Partial") and opts.SmoothPath ~= false then
		local smoothStart = os.clock()
		result.Waypoints = PathSmoother.Smooth(navGraph, result.RawWaypoints, opts)
		result.Stats.SmoothTimeMs = (os.clock() - smoothStart) * 1000
		result.Stats.FinalWaypointCount = #result.Waypoints
	end

	return result
end

return AdvancedPathfinding
