--!strict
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
