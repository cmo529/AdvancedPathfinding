-- Tests for Workspace.MegaObby (12-stage vertical-serpentine parkour course).
-- Verifies multi-layer baking, jump ascent, sky-lava avoidance, Off-Mesh portal warp,
-- summit spiral, 5-tier freefall drop gauntlet, and dynamic energy gate chunk invalidation.
return function(t)
	local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
	local expect = t.expect

	local function bakeMegaGraph()
		local mega = workspace:WaitForChild("MegaObby")
		local markers = mega:WaitForChild("Markers")
		local pA = mega:WaitForChild("MegaPortalA")
		local pB = mega:WaitForChild("MegaPortalB")
		local ignore = { markers, pA, pB }
		local npcs = workspace:FindFirstChild("PathfindingDemoNPCs")
		if npcs then table.insert(ignore, npcs) end
		local dbg = workspace:FindFirstChild("__PathfindingDebug")
		if dbg then table.insert(ignore, dbg) end

		local g = AP.CreateNavGraph({
			BoundsMin = Vector3.new(74, -2, -200),
			BoundsMax = Vector3.new(192, 56, -18),
			CellSize = 4,
			ChunkSize = 12,
			AgentRadius = 1.4,
			AgentHeight = 5,
			StepHeight = 2.2,
			MaxSlopeAngle = 45,
			MaxJumpDistance = 15,
			MaxJumpHeight = 7.2,
			MaxDropHeight = 14,
			MoveSpeed = 16,
			MaxJumpHorizSpeed = 25,
			IgnoreInstances = ignore,
			TagCosts = { NavCost_Hazard = 18 },
			BakeYieldInterval = 0,
		})
		g:Bake(false)
		g:AddOffMeshLink({
			Id = "MegaPortal",
			StartPosition = pA.Position,
			EndPosition = pB.Position,
			Bidirectional = false,
			Cost = 5,
			Action = "Link",
		})
		return g, mega, markers
	end

	-- Bakes multi-layer vertical nodes across ground and Y=50 sky layers.
	t.test("bakes multi-layer sky layers above ground", function()
		local g = bakeMegaGraph()
		local gx, gz = g:WorldToGrid(Vector3.new(128, 50, -124))
		local col = g:GetColumn(gx, gz)
		expect.truthy(col ~= nil and #col >= 2)
		local hasGround, hasSummit = false, false
		for _, n in ipairs(col) do
			if n.Position.Y < 1 then hasGround = true end
			if n.Position.Y > 48 then hasSummit = true end
		end
		expect.truthy(hasGround)
		expect.truthy(hasSummit)
	end)

	-- Stage 1-5: MegaStart -> MegaCheckpoint1 jumps up obstacles and avoids sky-lava hazard.
	t.test("solves MegaStart to Checkpoint1 avoiding sky lava", function()
		local g, _, markers = bakeMegaGraph()
		local res = AP.FindPath(g, markers.MegaStart.Position, markers.MegaCheckpoint1.Position, {
			Algorithm = "AStar",
			SmoothPath = true,
		})
		expect.equal(res.Status, "Success")
		local jumps = 0
		for _, wp in ipairs(res.Waypoints) do
			if wp.Action == "Jump" then jumps += 1 end
			if wp.NodeId then
				expect.truthy(g.Nodes[wp.NodeId].BaseCost < 10)
			end
		end
		expect.truthy(jumps >= 5)
	end)

	-- Stage 6-8: MegaCheckpoint1 -> MegaCheckpoint2 crosses canyon islands and MegaPortal warp link.
	t.test("solves Checkpoint1 to Checkpoint2 via canyon jumps and portal", function()
		local g, _, markers = bakeMegaGraph()
		local res = AP.FindPath(g, markers.MegaCheckpoint1.Position, markers.MegaCheckpoint2.Position, {
			Algorithm = "AStar",
			SmoothPath = true,
		})
		expect.equal(res.Status, "Success")
		local jumps, links = 0, 0
		for _, wp in ipairs(res.Waypoints) do
			if wp.Action == "Jump" then jumps += 1 end
			if wp.Action == "Link" then links += 1 end
		end
		expect.truthy(jumps >= 4)
		expect.truthy(links >= 1)
	end)

	-- Stage 9: MegaCheckpoint2 -> MegaSummit climbs sky spiral and hurdles to Y=50.
	t.test("solves Checkpoint2 to Summit spiral and hurdles", function()
		local g, _, markers = bakeMegaGraph()
		local res = AP.FindPath(g, markers.MegaCheckpoint2.Position, markers.MegaSummit.Position, {
			Algorithm = "AStar",
			SmoothPath = true,
		})
		expect.equal(res.Status, "Success")
		local jumps = 0
		for _, wp in ipairs(res.Waypoints) do
			if wp.Action == "Jump" then jumps += 1 end
		end
		expect.truthy(jumps >= 4)
		expect.truthy(res.Waypoints[#res.Waypoints].Position.Y > 48)
	end)

	-- Stage 10: MegaSummit -> MegaFinish cascades down all 5 sky-drop tiers (50 -> 0).
	t.test("solves Summit to Finish 5-tier freefall drop gauntlet", function()
		local g, _, markers = bakeMegaGraph()
		local res = AP.FindPath(g, markers.MegaSummit.Position, markers.MegaFinish.Position, {
			Algorithm = "AStar",
			SmoothPath = true,
		})
		expect.equal(res.Status, "Success")
		local drops = 0
		for _, wp in ipairs(res.Waypoints) do
			if wp.Action == "Drop" then drops += 1 end
		end
		expect.truthy(drops >= 4)
		expect.truthy(res.Waypoints[#res.Waypoints].Position.Y < 2)
	end)

	-- Dynamic energy gate chunk update increments graph version cleanly.
	t.test("MegaDynamicGate incremental update refreshes version", function()
		local g, mega = bakeMegaGraph()
		local gate = mega:WaitForChild("MegaDynamicGate")
		local v1 = g.Version
		g:MarkDirtyBounds(gate.CFrame, gate.Size)
		local updated = g:UpdateDirtyChunks(false)
		expect.truthy(updated >= 1)
		expect.truthy(g.Version > v1)
	end)
end
