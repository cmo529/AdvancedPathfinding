-- Tests for LocalAvoidance, PathScheduler, and PathAgent.
-- Uses deterministic mock movers and manual stepping (zero real waits).
return function(t)
	local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
	local expect = t.expect

	local function makeSimpleLineGraph(count, spacing)
		local g = AP.CreateEmptyNavGraph(spacing, 10)
		local prev = nil
		for i = 0, count - 1 do
			local n = g:AddNode(Vector3.new(i * spacing, 0, 0), i, 0, 1)
			if prev then
				g:AddEdge(prev.Id, n.Id, "Walk")
				g:AddEdge(n.Id, prev.Id, "Walk")
			end
			prev = n
		end
		g:RebuildClearance()
		return g
	end

	-- LocalAvoidance deflects head-on agents laterally without returning NaN or zero.
	t.test("LocalAvoidance resolves head-on collision course", function()
		local la = AP.CreateLocalAvoidance({ NeighborRadius = 12, TimeHorizon = 2.0 })
		la:RegisterAgent("A", Vector3.new(0, 0, 0), 2, 16)
		la:RegisterAgent("B", Vector3.new(6, 0, 0), 2, 16)
		la:UpdateAgentState("A", Vector3.new(0, 0, 0), Vector3.new(10, 0, 0))
		la:UpdateAgentState("B", Vector3.new(6, 0, 0), Vector3.new(-10, 0, 0))

		local safeA = la:ComputeSafeVelocity("A", Vector3.new(10, 0, 0))
		expect.truthy(safeA.X == safeA.X and safeA.Z == safeA.Z)
		expect.truthy(safeA.Magnitude > 0.5)
		-- Lateral steering component should deflect off pure head-on X axis.
		expect.truthy(math.abs(safeA.Z) > 0.5 or safeA.X < 9.5)
	end)

	-- PathScheduler processes higher-priority requests before lower-priority ones and respects cancellation.
	t.test("PathScheduler respects priority ordering and cancellation", function()
		local g = makeSimpleLineGraph(6, 4)
		local sched = AP.CreateScheduler({ FrameBudgetMs = 50, AutoStep = false })
		local order = {}

		sched:Enqueue({
			NavGraph = g,
			Start = Vector3.new(0, 0, 0),
			Goal = Vector3.new(20, 0, 0),
			Priority = AP.Priority.Low,
			Callback = function() table.insert(order, "low") end,
		})
		local cancelHandle = sched:Enqueue({
			NavGraph = g,
			Start = Vector3.new(0, 0, 0),
			Goal = Vector3.new(20, 0, 0),
			Priority = AP.Priority.High,
			Callback = function() table.insert(order, "cancelled") end,
		})
		cancelHandle.Cancel()
		sched:Enqueue({
			NavGraph = g,
			Start = Vector3.new(0, 0, 0),
			Goal = Vector3.new(20, 0, 0),
			Priority = AP.Priority.High,
			Callback = function() table.insert(order, "high") end,
		})

		sched:ProcessBudget(50)
		task.wait() -- allow task.spawn callbacks to flush
		expect.deepEqual(order, { "high", "low" })
		sched:Destroy()
	end)

	-- PathAgent with mock mover fires WaypointReached and GoalReached cleanly.
	t.test("PathAgent traverses waypoints and reaches goal", function()
		local g = makeSimpleLineGraph(5, 4)
		local curPos = Vector3.new(0, 0, 0)
		local mover = {
			GetPosition = function() return curPos end,
			GetVelocity = function() return Vector3.zero end,
			MoveTo = function(target)
				local delta = target - curPos
				if delta.Magnitude > 0.1 then
					curPos += delta.Unit * math.min(delta.Magnitude, 3.0)
				end
			end,
			Jump = function() end,
			Teleport = function(target) curPos = target end,
			Stop = function() end,
		}

		local agent = AP.CreateAgent({
			Mover = mover,
			NavGraph = g,
			AutoStep = false,
			WaypointReachRadius = 2.0,
			GoalReachRadius = 2.0,
		})

		local wpHits = 0
		local goalHit = false
		agent.WaypointReached:Connect(function() wpHits += 1 end)
		agent.GoalReached:Connect(function() goalHit = true end)

		agent:MoveTo(Vector3.new(16, 0, 0), { SmoothPath = false })
		for _ = 1, 20 do
			agent:Step(0.1)
			if goalHit then break end
		end
		task.wait()
		expect.truthy(wpHits >= 1)
		expect.truthy(goalHit)
		agent:Destroy()
	end)

	-- PathAgent triggers OffMeshLinkReached and teleports across Link waypoints.
	t.test("PathAgent handles OffMeshLink transitions", function()
		local g = AP.CreateEmptyNavGraph(4, 10)
		local a = g:AddNode(Vector3.new(0, 0, 0), 0, 0)
		local b = g:AddNode(Vector3.new(40, 0, 0), 10, 0)
		g:AddEdge(a.Id, b.Id, "Link", 2, "PortalX")

		local curPos = a.Position
		local teleportedTo = nil
		local mover = {
			GetPosition = function() return curPos end,
			GetVelocity = function() return Vector3.zero end,
			MoveTo = function() end,
			Jump = function() end,
			Teleport = function(target)
				teleportedTo = target
				curPos = target
			end,
			Stop = function() end,
		}

		local agent = AP.CreateAgent({
			Mover = mover,
			NavGraph = g,
			AutoStep = false,
		})

		local linkIdSeen = nil
		agent.OffMeshLinkReached:Connect(function(wp)
			linkIdSeen = wp.LinkId
		end)

		agent:MoveTo(b.Position, { SmoothPath = false })
		agent:Step(0.1)
		agent:Step(0.1)
		task.wait()

		expect.equal(linkIdSeen, "PortalX")
		expect.truthy(teleportedTo ~= nil)
		expect.near((teleportedTo - b.Position).Magnitude, 0, 0.1)
		agent:Destroy()
	end)

	-- PathAgent detects Stuck when position fails to advance.
	t.test("PathAgent fires Stuck signal when immovable", function()
		local g = makeSimpleLineGraph(6, 4)
		local mover = {
			GetPosition = function() return Vector3.new(0, 0, 0) end,
			GetVelocity = function() return Vector3.zero end,
			MoveTo = function() end,
			Jump = function() end,
			Teleport = function() end,
			Stop = function() end,
		}

		local agent = AP.CreateAgent({
			Mover = mover,
			NavGraph = g,
			AutoStep = false,
			StuckTimeout = 0.5,
			AutoReplan = false,
		})

		local stuckFired = false
		agent.Stuck:Connect(function() stuckFired = true end)
		agent:MoveTo(Vector3.new(20, 0, 0))
		for _ = 1, 8 do
			agent:Step(0.1)
		end
		task.wait()
		expect.truthy(stuckFired)
		agent:Destroy()
	end)

	-- Universal streaming PathAgent pursues a distant target 260+ studs away across multiple horizons.
	t.test("Streaming PathAgent pursues a distant target 260+ studs away across multiple horizons", function()
		local ignore = {}
		local arena = workspace:FindFirstChild("BossArena")
		if arena then table.insert(ignore, arena) end
		local g = AP.CreateUniversalNavGraph({
			CellSize = 4,
			ChunkSize = 8,
			IgnoreInstances = ignore,
		})
		local curPos = Vector3.new(160, 0, 160)
		local targetPos = Vector3.new(160, 0, 420)
		local mover = {
			GetPosition = function() return curPos end,
			GetVelocity = function() return Vector3.zero end,
			MoveTo = function(target)
				local delta = Vector3.new(target.X - curPos.X, 0, target.Z - curPos.Z)
				if delta.Magnitude > 0.05 then
					curPos += delta.Unit * math.min(delta.Magnitude, 2.4)
				end
			end,
			Jump = function() end,
			Teleport = function(target) curPos = target end,
			Stop = function() end,
		}
		local agent = AP.CreateAgent({
			Mover = mover,
			NavGraph = g,
			AutoStep = false,
			MoveSpeed = 24,
			StreamHorizon = 80,
			StreamCorridorWidth = 24,
			GoalReachRadius = 4.0,
		})
		local reached = false
		agent.GoalReached:Connect(function() reached = true end)
		agent:MoveTo(targetPos, { SmoothPath = false })
		for _ = 1, 200 do
			agent:Step(0.1)
			if reached then break end
		end
		task.wait()
		expect.truthy(reached)
		expect.truthy((curPos - targetPos).Magnitude <= 4.5)
		agent:Destroy()
		g:Destroy()
	end)
end
