--!strict
--[[
	AdvancedPathfinding.Movement.PathScheduler
	Priority-queued async path request scheduler running within a per-frame millisecond budget.
	Prevents frame spikes when many agents request paths simultaneously.
]]

local RunService = game:GetService("RunService")

local Root = script.Parent.Parent
local Types = require(Root.Types)
local AStar = require(Root.Solvers.AStar)
local HPASolver = require(Root.Solvers.HPASolver)
local PathSmoother = require(Root.PostProcess.PathSmoother)

type QueryOptions = Types.QueryOptions
type PathResult = Types.PathResult

export type Priority = number

export type PathRequest = {
	NavGraph: any,
	HierarchicalGraph: any?,
	Start: Vector3,
	Goal: Vector3,
	Options: QueryOptions?,
	Priority: Priority?,
	Callback: (result: PathResult) -> (),
}

export type RequestHandle = {
	Cancel: () -> (),
	IsCancelled: () -> boolean,
}

type QueuedEntry = {
	Id: number,
	Priority: number,
	Request: PathRequest,
	Cancelled: boolean,
}

local PathScheduler = {}
PathScheduler.__index = PathScheduler

PathScheduler.Priority = {
	High = 1,
	Normal = 2,
	Low = 3,
}

function PathScheduler.new(options: { FrameBudgetMs: number?, AutoStep: boolean? }?)
	local opts = options or {}
	local self = setmetatable({
		FrameBudgetMs = opts.FrameBudgetMs or 2.5,
		_queue = {} :: { QueuedEntry },
		_nextId = 1,
		_conn = nil :: RBXScriptConnection?,
		_completedCount = 0,
	}, PathScheduler)

	if opts.AutoStep ~= false then
		self._conn = RunService.Heartbeat:Connect(function()
			self:ProcessBudget()
		end)
	end

	return self
end

function PathScheduler:Enqueue(request: PathRequest): RequestHandle
	local id = self._nextId
	self._nextId = id + 1
	local entry: QueuedEntry = {
		Id = id,
		Priority = request.Priority or PathScheduler.Priority.Normal,
		Request = request,
		Cancelled = false,
	}

	-- Insert ordered by Priority (lower number = higher priority), FIFO within same priority.
	local q = self._queue
	local insertIdx = #q + 1
	for i = 1, #q do
		if entry.Priority < q[i].Priority then
			insertIdx = i
			break
		end
	end
	table.insert(q, insertIdx, entry)

	local handle: RequestHandle = {
		Cancel = function()
			entry.Cancelled = true
		end,
		IsCancelled = function(): boolean
			return entry.Cancelled
		end,
	}
	return handle
end

function PathScheduler:PendingCount(): number
	local count = 0
	for i = 1, #self._queue do
		if not self._queue[i].Cancelled then
			count += 1
		end
	end
	return count
end

function PathScheduler:ProcessBudget(budgetMs: number?): number
	local limitMs = budgetMs or self.FrameBudgetMs
	local frameStart = os.clock()
	local processed = 0
	local q = self._queue

	while #q > 0 do
		local entry = table.remove(q, 1) :: QueuedEntry
		if not entry.Cancelled then
			local req = entry.Request
			local opts: QueryOptions = req.Options and table.clone(req.Options) or {}
			opts.CancelToken = { IsCancelled = false }
			local hpa = req.HierarchicalGraph or opts.HierarchicalGraph
			local result: PathResult

			if (opts.Algorithm == "HPA" or (opts.Algorithm == nil and hpa ~= nil)) and hpa ~= nil then
				result = HPASolver.FindPath(hpa, req.Start, req.Goal, opts)
			else
				result = AStar.FindPath(req.NavGraph, req.Start, req.Goal, opts)
			end

			if result.Status == "Success" or result.Status == "Partial" then
				if opts.SmoothPath ~= false then
					local sStart = os.clock()
					result.Waypoints = PathSmoother.Smooth(req.NavGraph, result.RawWaypoints, opts)
					result.Stats.SmoothTimeMs = (os.clock() - sStart) * 1000
					result.Stats.FinalWaypointCount = #result.Waypoints
				end
			end

			processed += 1
			self._completedCount += 1
			if not entry.Cancelled then
				task.spawn(req.Callback, result)
			end

			if (os.clock() - frameStart) * 1000 >= limitMs then
				break
			end
		end
	end

	return processed
end

function PathScheduler:Clear()
	for i = 1, #self._queue do
		self._queue[i].Cancelled = true
	end
	table.clear(self._queue)
end

function PathScheduler:Destroy()
	self:Clear()
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
end

return PathScheduler
