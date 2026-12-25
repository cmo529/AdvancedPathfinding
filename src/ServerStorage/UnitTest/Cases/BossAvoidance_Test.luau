-- Tests for DynamicCostFn and ThreatMap (Boss chase + AOE/Swing/CrossBeam avoidance).
return function(t)
	local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
	local expect = t.expect

	local function makeOpenGrid(w, h, cellSize)
		local g = AP.CreateEmptyNavGraph(cellSize, 10)
		local ids = {}
		for gx = 0, w - 1 do
			ids[gx] = {}
			for gz = 0, h - 1 do
				ids[gx][gz] = g:AddNode(Vector3.new(gx * cellSize, 0, gz * cellSize), gx, gz, 1).Id
			end
		end
		for gx = 0, w - 1 do
			for gz = 0, h - 1 do
				local u = ids[gx][gz]
				for dx = -1, 1 do
					for dz = -1, 1 do
						if not (dx == 0 and dz == 0) and ids[gx + dx] and ids[gx + dx][gz + dz] then
							g:AddEdge(u, ids[gx + dx][gz + dz], "Walk")
						end
					end
				end
			end
		end
		g:RebuildClearance()
		return g
	end

	-- ThreatMap detects both circular AOEs and rotated OBB swing/cross-beam shapes accurately.
	t.test("ThreatMap detects circles and rotated OBBs accurately", function()
		local tm = AP.CreateThreatMap()
		tm:AddCircle("meteor", Vector3.new(20, 0, 20), 6, 500, 0)
		tm:AddBox("cross", CFrame.new(50, 0, 50) * CFrame.Angles(0, math.rad(45), 0), Vector3.new(20, 1, 4), 500, 0)

		expect.truthy(tm:IsPointInThreat(Vector3.new(23, 0, 20), 0))
		expect.falsy(tm:IsPointInThreat(Vector3.new(30, 0, 20), 0))
		-- Point along the rotated 45-degree beam axis
		expect.truthy(tm:IsPointInThreat(Vector3.new(55, 0, 45), 0))
		-- Point perpendicular far off the beam axis
		expect.falsy(tm:IsPointInThreat(Vector3.new(60, 0, 60), 0))
	end)

	-- AStar with DynamicCostFn routes completely around a circular AOE blocking the direct line.
	t.test("AStar routes around live circular AOE via DynamicCostFn", function()
		local g = makeOpenGrid(13, 9, 4)
		local tm = AP.CreateThreatMap()
		tm:AddCircle("aoe", Vector3.new(24, 0, 16), 8, 800, 1.0)

		local res = AP.FindPath(g, Vector3.new(4, 0, 16), Vector3.new(44, 0, 16), {
			Algorithm = "AStar",
			SmoothPath = true,
			DynamicCostFn = tm:MakeDynamicCostFn(),
		})
		expect.equal(res.Status, "Success")
		for _, wp in ipairs(res.Waypoints) do
			expect.falsy(tm:IsPointInThreat(wp.Position, 0))
		end
	end)

	-- AStar still escapes cleanly when starting INSIDE a newly spawned AOE.
	t.test("AStar escapes cleanly from inside a newly spawned AOE", function()
		local g = makeOpenGrid(11, 11, 4)
		local tm = AP.CreateThreatMap()
		tm:AddCircle("trap", Vector3.new(20, 0, 20), 10, 900, 1.0)

		local res = AP.FindPath(g, Vector3.new(20, 0, 20), Vector3.new(40, 0, 20), {
			Algorithm = "AStar",
			DynamicCostFn = tm:MakeDynamicCostFn(),
		})
		expect.equal(res.Status, "Success")
		expect.falsy(tm:IsPointInThreat(res.Waypoints[#res.Waypoints].Position, 0))
	end)

	-- BossArena bakes cleanly and FindSafestNode picks a threat-free node under simultaneous attacks.
	t.test("FindSafestNode escapes simultaneous Boss aura swing and meteors", function()
		local arena = workspace:WaitForChild("BossArena")
		local ignore = { arena:WaitForChild("Markers") }
		local ent = workspace:FindFirstChild("BossSimEntities")
		if ent then table.insert(ignore, ent) end
		local tel = workspace:FindFirstChild("__BossTelegraphs")
		if tel then table.insert(ignore, tel) end
		local dbg = workspace:FindFirstChild("__BossDebug")
		if dbg then table.insert(ignore, dbg) end

		local g = AP.CreateNavGraph({
			BoundsMin = Vector3.new(-70, -2, -158),
			BoundsMax = Vector3.new(70, 9, -18),
			CellSize = 4,
			ChunkSize = 10,
			IgnoreInstances = ignore,
			BakeYieldInterval = 0,
		})
		g:Bake(false)
		expect.truthy(g.NodeCount >= 800)

		local tm = AP.CreateThreatMap()
		local bossPos = Vector3.new(0, 0, -88)
		tm:AddCircle("BossBody", bossPos, 12.0, 220, 1.5, true)
		tm:AddBox("BossSwing", CFrame.new(0, 0.2, -79), Vector3.new(18, 0.35, 16), 850, 2.5, false, os.clock() + 1.0)
		tm:AddCircle("M1", Vector3.new(0, 0.2, -48), 9.5, 900, 2.5, false, os.clock() + 1.0)
		tm:AddCircle("M2", Vector3.new(20, 0.2, -58), 9.5, 900, 2.5, false, os.clock() + 1.0)
		tm:AddCircle("M3", Vector3.new(-20, 0.2, -58), 9.5, 900, 2.5, false, os.clock() + 1.0)

		local safe = tm:FindSafestNode(g, Vector3.new(0, 0, -48), bossPos, Vector3.new(0, 0, 1), {
			MoveSpeed = 16,
			ArenaCenter = bossPos,
			ArenaSoftRadius = 46,
		})
		expect.truthy(safe ~= nil)
		local inLethal = tm:GetLethalStatus(safe.Position, 0)
		expect.falsy(inLethal)
	end)

	-- ThreatMap hollow Ring AOE leaves inner hole and outer perimeter safe and reports signed margin.
	t.test("ThreatMap Ring AOE and MeasureThreatMargin work accurately", function()
		local tm = AP.CreateThreatMap()
		tm:AddRing("ring", Vector3.new(0, 0, 0), 10, 25, 900, 0)
		expect.falsy(tm:IsPointInThreat(Vector3.new(4, 0, 0), 0))
		expect.truthy(tm:IsPointInThreat(Vector3.new(17, 0, 0), 0))
		expect.falsy(tm:IsPointInThreat(Vector3.new(30, 0, 0), 0))

		local mInside = tm:MeasureThreatMargin(Vector3.new(17, 0, 0))
		local mHole = tm:MeasureThreatMargin(Vector3.new(6, 0, 0))
		local mOut = tm:MeasureThreatMargin(Vector3.new(28, 0, 0))
		expect.truthy(mInside < 0)
		expect.near(mHole, 4, 0.01)
		expect.near(mOut, 3, 0.01)
	end)

	-- PathAgent:SetFaceTarget calls Mover.SetFaceDirection pointing toward the target while moving.
	t.test("PathAgent SetFaceTarget locks orientation toward target", function()
		local g = makeOpenGrid(6, 6, 4)
		local lastFaceDir = nil
		local curPos = Vector3.new(0, 0, 0)
		local mover = {
			GetPosition = function() return curPos end,
			GetVelocity = function() return Vector3.zero end,
			MoveTo = function() end,
			Jump = function() end,
			Teleport = function(p) curPos = p end,
			Stop = function() end,
			SetFaceDirection = function(dir) lastFaceDir = dir end,
		}
		local agent = AP.CreateAgent({ Mover = mover, NavGraph = g, AutoStep = false })
		agent:SetFaceTarget(Vector3.new(0, 0, 20))
		agent:MoveTo(Vector3.new(16, 0, 0))
		agent:Step(0.1)
		expect.truthy(lastFaceDir ~= nil)
		expect.truthy(lastFaceDir.Unit:Dot(Vector3.new(0, 0, 1)) > 0.99)
		agent:Destroy()
	end)

	-- FindSafestNode prioritizes lethal-free time-feasible exit over soft aura.
	t.test("FindSafestNode prioritizes lethal-free time-feasible exit over soft aura", function()
		local g = makeOpenGrid(21, 21, 4)
		local center = Vector3.new(40, 0, 40)
		local tm = AP.CreateThreatMap()
		tm:AddCircle("BossBody", center, 11, 220, 1.0, true)
		tm:AddRing("RingAOE", center, 10, 25, 950, 1.0, false, os.clock() + 0.65)

		local startPos = Vector3.new(52, 0, 40) -- r = 12, inside lethal ring near inner hole
		local safe = tm:FindSafestNode(g, startPos, center, Vector3.new(1, 0, 0), {
			MoveSpeed = 16,
		})
		expect.truthy(safe ~= nil)
		local inLethal = tm:GetLethalStatus(safe.Position, 0)
		expect.falsy(inLethal)
		-- Must be reachable within ~0.65s * 24st/s (not 35 studs away)
		local d = (Vector3.new(safe.Position.X - startPos.X, 0, safe.Position.Z - startPos.Z)).Magnitude
		expect.truthy(d <= 20)
	end)

	-- MakeDynamicCostFn penalizes Jump edges under active lethal threat, not soft aura.
	t.test("MakeDynamicCostFn penalizes Jump edges under active lethal threat", function()
		local tm = AP.CreateThreatMap()
		local costFn = tm:MakeDynamicCostFn(0.25)
		local dummyNode = { Position = Vector3.new(100, 0, 100) }
		local jumpEdge = { Action = "Jump" }
		local walkEdge = { Action = "Walk" }

		tm:AddCircle("BossBody", Vector3.new(0, 0, 0), 10, 220, 1.0, true)
		expect.equal(costFn(dummyNode, jumpEdge), 0)
		expect.equal(costFn(dummyNode, walkEdge), 0)

		tm:AddCircle("Meteor", Vector3.new(0, 0, 0), 8, 900, 1.0, false, os.clock() + 1.0)
		expect.truthy(costFn(dummyNode, jumpEdge) >= 650)
		expect.equal(costFn(dummyNode, walkEdge), 0)
	end)

	-- FindSafestNode dives into RingShockwave inner hole over soft BossBody when inner hole is closer.
	t.test("FindSafestNode dives into RingShockwave inner hole over soft BossBody when closer", function()
		local g = makeOpenGrid(25, 25, 4)
		local center = Vector3.new(40, 0, 40)
		local tm = AP.CreateThreatMap()
		tm:AddCircle("BossBody", center, 11, 220, 1.0, true)
		tm:AddRing("RingAOE", center, 11, 26, 950, 1.0, false, os.clock() + 0.85)

		local startPos = Vector3.new(54, 0, 40) -- r=14: 3 studs from inner hole vs 12 studs from outer edge
		local safe = tm:FindSafestNode(g, startPos, center, Vector3.new(1, 0, 0), {
			MoveSpeed = 16,
		})
		expect.truthy(safe ~= nil)
		local distFromCenter = (Vector3.new(safe.Position.X - center.X, 0, safe.Position.Z - center.Z)).Magnitude
		expect.truthy(distFromCenter < 11)
	end)

	-- Space-Time A* walks straight through a burst threat that expires before arrival.
	t.test("Space-Time AStar routes through a burst threat that expires before arrival", function()
		local g = makeOpenGrid(15, 7, 4)
		local tm = AP.CreateThreatMap()
		local now = os.clock()
		-- Circle at x=32, z=12 (distance 28st from x=4 -> arrival ≈ 1.75s at 16st/s), expires in 0.5s!
		tm:AddCircle("expiring", Vector3.new(32, 0, 12), 6, 950, 1.0, false, now + 0.5)

		local res = AP.FindPath(g, Vector3.new(4, 0, 12), Vector3.new(52, 0, 12), {
			Algorithm = "AStar",
			MoveSpeed = 16,
			DynamicCostFn = tm:MakeDynamicCostFn(0),
		})
		expect.equal(res.Status, "Success")
		-- Should go straight down z=12 without detouring around the already-expired circle
		for _, wp in ipairs(res.Waypoints) do
			expect.near(wp.Position.Z, 12, 0.5)
		end
	end)

	-- AddNova marks pillar shadow cone safe and exposed arena floor lethal.
	t.test("ThreatMap AddNova marks pillar shadow cone safe and exposed floor lethal", function()
		local g = makeOpenGrid(13, 13, 4)
		local tm = AP.CreateThreatMap()
		local cover = { { CX = 20, CZ = 24, HX = 4, HZ = 4 } }
		tm:AddNova("nova", Vector3.new(0, 0, 24), 80, cover, 1400, 1.0, false, os.clock() + 3.0)

		local mShadow = tm:MeasureThreatMargin(Vector3.new(32, 0, 24))
		local mExposed = tm:MeasureThreatMargin(Vector3.new(20, 0, 40))
		expect.truthy(mShadow > 0)
		expect.truthy(mExposed < 0)
		expect.falsy(tm:IsPointInThreat(Vector3.new(32, 0, 24), 0))
		expect.truthy(tm:IsPointInThreat(Vector3.new(20, 0, 40), 0))

		local safe = tm:FindSafestNode(g, Vector3.new(20, 0, 36), Vector3.new(0, 0, 24), Vector3.new(1, 0, 0), { MoveSpeed = 16 })
		expect.truthy(safe ~= nil)
		expect.truthy(tm:MeasureThreatMargin(safe.Position) > 0)
	end)

	-- AddSweepingBeam predicts rotated beam position over time accurately.
	t.test("ThreatMap AddSweepingBeam predicts rotated beam position over time", function()
		local tm = AP.CreateThreatMap()
		local t0 = os.clock()
		-- startYaw=0 points along -Z; +90deg/s rotates CCW toward -X at dt=1s!
		tm:AddSweepingBeam("sweep", Vector3.new(0, 0, 0), 0, 40, 4, math.rad(90), t0, t0 + 3.0, 980, 0)
		expect.truthy(tm:MeasureThreatMargin(Vector3.new(0, 0, -20), t0) < 0)
		expect.truthy(tm:MeasureThreatMargin(Vector3.new(-20, 0, 0), t0) > 0)
		expect.truthy(tm:MeasureThreatMargin(Vector3.new(-20, 0, 0), t0 + 1.0) < 0)
		expect.truthy(tm:MeasureThreatMargin(Vector3.new(0, 0, -20), t0 + 1.0) > 0)
	end)

	-- RefineSafePosition pushes a tight-edge safe point farther away from the threat boundary.
	t.test("ThreatMap RefineSafePosition improves margin near tight threat edge", function()
		local g = makeOpenGrid(11, 11, 4)
		local tm = AP.CreateThreatMap()
		tm:AddCircle("c", Vector3.new(0, 0, 0), 10, 900, 0)
		local edgePos = Vector3.new(11, 0, 0) -- margin = 1.0
		local refined = tm:RefineSafePosition(g, edgePos, edgePos, 2.2)
		expect.truthy(tm:MeasureThreatMargin(refined) > tm:MeasureThreatMargin(edgePos))
	end)
end

