-- Tests for ReplicatedStorage.AdvancedPathfinding.Core.NavGraph.
-- Covers synthetic graph construction plus real Workspace.PathfindingArena multi-layer baking,
-- clearance, hazard costs, jump edges, one-way drop edges, dynamic chunk updates, and OffMeshLinks.
return function(t)
	local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
	local expect = t.expect

	local function bakeArenaGraph()
		local arena = workspace:WaitForChild("PathfindingArena")
		local markers = arena:WaitForChild("Markers")
		local portalA = arena:WaitForChild("PortalA")
		local portalB = arena:WaitForChild("PortalB")
		local ignore = { markers, portalA, portalB }
		local npcs = workspace:FindFirstChild("PathfindingDemoNPCs")
		if npcs then table.insert(ignore, npcs) end
		local dbg = workspace:FindFirstChild("__PathfindingDebug")
		if dbg then table.insert(ignore, dbg) end

		local g = AP.CreateNavGraph({
			BoundsMin = Vector3.new(-66, -2, -144),
			BoundsMax = Vector3.new(66, 32, -14),
			CellSize = 4,
			ChunkSize = 10,
			AgentRadius = 1.4,
			AgentHeight = 5,
			StepHeight = 2.2,
			MaxSlopeAngle = 45,
			MaxJumpDistance = 14,
			MaxJumpHeight = 7.0,
			MaxDropHeight = 22,
			MoveSpeed = 16,
			MaxJumpHorizSpeed = 24,
			IgnoreInstances = ignore,
			TagCosts = { NavCost_Hazard = 15 },
			BakeYieldInterval = 0,
		})
		g:Bake(false)
		return g, arena
	end

	-- Synthetic graph supports AddNode, AddEdge, and tracks incoming/outgoing references.
	t.test("synthetic graph wires directed edges cleanly", function()
		local g = AP.CreateEmptyNavGraph(4, 10)
		local n1 = g:AddNode(Vector3.new(0, 0, 0), 0, 0)
		local n2 = g:AddNode(Vector3.new(4, 0, 0), 1, 0)
		g:AddEdge(n1.Id, n2.Id, "Walk", 4)
		expect.equal(g.NodeCount, 2)
		expect.equal(#n1.Edges, 1)
		expect.equal(#n2.IncomingEdges, 1)
		expect.equal(#n2.Edges, 0)
	end)

	-- Multi-layer bridge column contains both ground (Y ~= 0) and bridge deck (Y ~= 10.75).
	t.test("bakes multi-layer bridge overpass and underpass", function()
		local g = bakeArenaGraph()
		local gx, gz = g:WorldToGrid(Vector3.new(0, 0, -50))
		local col = g:GetColumn(gx, gz)
		expect.truthy(col ~= nil and #col >= 2)
		local foundGround, foundDeck = false, false
		for _, node in ipairs(col) do
			if math.abs(node.Position.Y - 0) < 0.5 then foundGround = true end
			if math.abs(node.Position.Y - 10.75) < 0.5 then foundDeck = true end
		end
		expect.truthy(foundGround)
		expect.truthy(foundDeck)
	end)

	-- Hazard zone receives elevated BaseCost compared to normal floor.
	t.test("applies elevated NavCost to hazard zone", function()
		local g = bakeArenaGraph()
		local hazardNode = g:GetNearestNode(Vector3.new(0, 0, -96), 6)
		local safeNode = g:GetNearestNode(Vector3.new(0, 0, -112), 6)
		expect.truthy(hazardNode ~= nil and safeNode ~= nil)
		expect.truthy(hazardNode.BaseCost >= 10)
		expect.near(safeNode.BaseCost, 1, 0.01)
	end)

	-- Auto-jump edge exists across JumpPlatformA -> JumpPlatformB gap with ballistic metadata.
	t.test("generates ballistic jump edge across chasm", function()
		local g = bakeArenaGraph()
		local a = g:GetNearestNode(Vector3.new(28, 5, -32), 6)
		local b = g:GetNearestNode(Vector3.new(28, 5, -48), 6)
		expect.truthy(a ~= nil and b ~= nil)
		local res = AP.FindPath(g, a.Position, b.Position, { Algorithm = "AStar", SmoothPath = false })
		expect.equal(res.Status, "Success")
		local jumpWp = nil
		for _, wp in ipairs(res.RawWaypoints) do
			if wp.Action == "Jump" then
				jumpWp = wp
				break
			end
		end
		expect.truthy(jumpWp ~= nil)
		expect.truthy(jumpWp.Metadata ~= nil)
		expect.truthy(jumpWp.Metadata.FlightTime > 0)
		expect.truthy(jumpWp.Metadata.LaunchVelocity.Y > 10)
	end)

	-- Drop ledge produces one-way Drop edge going down and not straight back up.
	t.test("generates one-way drop edge down cliff", function()
		local g = bakeArenaGraph()
		local top = g:GetNearestNode(Vector3.new(28, 8, -84), 6)
		local bot = g:GetNearestNode(Vector3.new(28, 0, -88), 6)
		expect.truthy(top ~= nil and bot ~= nil)
		local hasDownDrop = false
		for _, e in ipairs(top.Edges) do
			if e.Action == "Drop" and g.Nodes[e.To] and g.Nodes[e.To].Position.Y < 2 then
				hasDownDrop = true
			end
		end
		local hasUpEdge = false
		for _, e in ipairs(bot.Edges) do
			if g.Nodes[e.To] and g.Nodes[e.To].Position.Y > 6 then
				hasUpEdge = true
			end
		end
		expect.truthy(hasDownDrop)
		expect.falsy(hasUpEdge)
	end)

	-- Complete Sky Obby route connects ObbyStart -> ObbySummit via jumps and ObbySummit -> ObbyFinish via drops.
	t.test("solves complete Sky Obby ascent jumps and cascading drops", function()
		local g, arena = bakeArenaGraph()
		local markers = arena:WaitForChild("Markers")
		local pStart = markers:WaitForChild("ObbyStart").Position
		local pSummit = markers:WaitForChild("ObbySummit").Position
		local pFinish = markers:WaitForChild("ObbyFinish").Position

		local rUp = AP.FindPath(g, pStart, pSummit, { Algorithm = "AStar", SmoothPath = true })
		expect.equal(rUp.Status, "Success")
		local upJumps = 0
		for _, wp in ipairs(rUp.Waypoints) do
			if wp.Action == "Jump" then upJumps += 1 end
		end
		expect.truthy(upJumps >= 4)

		local rDown = AP.FindPath(g, pSummit, pFinish, { Algorithm = "AStar", SmoothPath = true })
		expect.equal(rDown.Status, "Success")
		local drops = 0
		for _, wp in ipairs(rDown.Waypoints) do
			if wp.Action == "Drop" then drops += 1 end
		end
		expect.truthy(drops >= 2)
	end)

	-- Off-Mesh Link attaches bidirectional Link edges across portals.
	t.test("attaches and removes OffMeshLink edges", function()
		local g = bakeArenaGraph()
		local vBefore = g.Version
		g:AddOffMeshLink({
			Id = "TestPortal",
			StartPosition = Vector3.new(-44, 0, -132),
			EndPosition = Vector3.new(56, 0, -132),
			Bidirectional = true,
			Cost = 5,
			Action = "Link",
		})
		expect.truthy(g.Version > vBefore)
		local nA = g:GetNearestNode(Vector3.new(-44, 0, -132), 8)
		local foundLink = false
		for _, e in ipairs(nA.Edges) do
			if e.Action == "Link" and e.LinkId == "TestPortal" then
				foundLink = true
			end
		end
		expect.truthy(foundLink)
		g:RemoveOffMeshLink("TestPortal")
		local stillThere = false
		for _, e in ipairs(nA.Edges) do
			if e.LinkId == "TestPortal" then stillThere = true end
		end
		expect.falsy(stillThere)
	end)

	-- MarkDirtyBounds + UpdateDirtyChunks increments Version cleanly.
	t.test("incremental chunk update refreshes graph version", function()
		local g, arena = bakeArenaGraph()
		local door = arena:WaitForChild("DynamicDoor")
		local v1 = g.Version
		g:MarkDirtyBounds(door.CFrame, door.Size)
		local updated = g:UpdateDirtyChunks(false)
		expect.truthy(updated >= 1)
		expect.truthy(g.Version > v1)
	end)
end
