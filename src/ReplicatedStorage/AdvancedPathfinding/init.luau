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
