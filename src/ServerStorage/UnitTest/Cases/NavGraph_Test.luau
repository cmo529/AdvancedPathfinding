-- Tests for ReplicatedStorage.AdvancedPathfinding.Core.NavGraph.
-- Covers synthetic graphs plus Workspace.BossArena baking, escape ledges, one-way drops,
-- OffMeshLink attachment, and incremental chunk updates.
return function(t)
	local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
	local expect = t.expect

	local function bakeArenaGraph()
		local arena = workspace:WaitForChild("BossArena")
		local markers = arena:WaitForChild("Markers")
		local ignore = { markers }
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
			AgentRadius = 1.4,
			AgentHeight = 5,
			StepHeight = 2.2,
			MaxSlopeAngle = 45,
			MaxJumpDistance = 14,
			MaxJumpHeight = 7.0,
			MaxDropHeight = 14,
			IgnoreInstances = ignore,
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

	-- BossArena escape ledge bakes cleanly with ramp access and top layer Y = 5.
	t.test("bakes elevated escape ledges inside BossArena", function()
		local g = bakeArenaGraph()
		local ledgeNode = g:GetNearestNode(Vector3.new(-52, 5, -88), 6)
		expect.truthy(ledgeNode ~= nil)
		expect.near(ledgeNode.Position.Y, 5, 0.5)
	end)

	-- Escape ledge produces a one-way Drop edge off the north edge down to Y = 0.
	t.test("generates one-way drop edge off escape ledge", function()
		local g = bakeArenaGraph()
		local top = g:GetNearestNode(Vector3.new(-52, 5, -96), 6)
		expect.truthy(top ~= nil)
		local hasDrop = false
		for _, e in ipairs(top.Edges) do
			if e.Action == "Drop" and g.Nodes[e.To] and g.Nodes[e.To].Position.Y < 1.5 then
				hasDrop = true
			end
		end
		expect.truthy(hasDrop)
	end)

	-- Off-Mesh Link attaches and removes cleanly across BossArena.
	t.test("attaches and removes OffMeshLink edges", function()
		local g = bakeArenaGraph()
		local vBefore = g.Version
		g:AddOffMeshLink({
			Id = "BossLink",
			StartPosition = Vector3.new(-40, 0, -120),
			EndPosition = Vector3.new(40, 0, -56),
			Bidirectional = true,
			Cost = 5,
			Action = "Link",
		})
		expect.truthy(g.Version > vBefore)
		local nA = g:GetNearestNode(Vector3.new(-40, 0, -120), 8)
		local found = false
		for _, e in ipairs(nA.Edges) do
			if e.Action == "Link" and e.LinkId == "BossLink" then found = true end
		end
		expect.truthy(found)
		g:RemoveOffMeshLink("BossLink")
		local stillThere = false
		for _, e in ipairs(nA.Edges) do
			if e.LinkId == "BossLink" then stillThere = true end
		end
		expect.falsy(stillThere)
	end)

	-- Impassable perimeter walls and pillars must never produce walkable nodes.
	t.test("does not bake walkable nodes on impassable walls or pillars", function()
		local g = bakeArenaGraph()
		expect.truthy(g.NodeCount >= 800)
		for _, node in pairs(g.Nodes) do
			local p = node.Position
			expect.truthy(p.Y <= 6.0)
			expect.truthy(math.abs(p.X) <= 71)
			expect.truthy(p.Z >= -159 and p.Z <= -17)
		end
	end)

	-- Jump edges must never pass through solid CoverPillars or hop over flat walkable floor.
	t.test("does not generate Jump edges through solid pillars or over flat floor", function()
		local g, arena = bakeArenaGraph()
		local pillars = {}
		for i = 1, 4 do
			table.insert(pillars, arena:WaitForChild("CoverPillar" .. i))
		end
		for _, node in pairs(g.Nodes) do
			for _, e in ipairs(node.Edges) do
				if e.Action == "Jump" then
					local tn = g.Nodes[e.To]
					if tn then
						local mid = (node.Position + tn.Position) * 0.5
						-- Must not clip through any pillar interior
						for _, pil in ipairs(pillars) do
							local lp = pil.CFrame:PointToObjectSpace(mid)
							local inside = math.abs(lp.X) < pil.Size.X * 0.45 and math.abs(lp.Z) < pil.Size.Z * 0.45
							expect.falsy(inside)
						end
						-- Must not jump flat Y=0 -> Y=0 across unobstructed flat floor
						if math.abs(node.Position.Y) < 0.5 and math.abs(tn.Position.Y) < 0.5 then
							local flatClear = g:_isTorsoClear(node.Position, tn.Position)
							local midHit = workspace:Raycast(Vector3.new(mid.X, 2.0, mid.Z), Vector3.new(0, -4.0, 0), g.RaycastParams)
							if flatClear and midHit and math.abs(midHit.Position.Y) < 0.5 then
								error(string.format("Unexpected open flat-floor Jump edge: (%.1f,%.1f,%.1f)->(%.1f,%.1f,%.1f)",
									node.Position.X, node.Position.Y, node.Position.Z,
									tn.Position.X, tn.Position.Y, tn.Position.Z))
							end
						end
					end
				end
			end
		end
	end)

	-- MarkDirtyBounds + UpdateDirtyChunks increments Version cleanly.
	t.test("incremental chunk update refreshes graph version", function()
		local g, arena = bakeArenaGraph()
		local pillar = arena:WaitForChild("CoverPillar1")
		local v1 = g.Version
		g:MarkDirtyBounds(pillar.CFrame, pillar.Size)
		local updated = g:UpdateDirtyChunks(false)
		expect.truthy(updated >= 1)
		expect.truthy(g.Version > v1)
	end)

	-- Universal streaming NavGraph bakes corridors on demand across 300+ studs without fixed bounds.
	t.test("Streaming NavGraph bakes on-demand corridors across 300+ studs with no fixed bounds", function()
		local ignore = {}
		local arena = workspace:FindFirstChild("BossArena")
		if arena then table.insert(ignore, arena) end
		local g = AP.CreateUniversalNavGraph({
			CellSize = 4,
			ChunkSize = 8,
			IgnoreInstances = ignore,
		})
		local startPos = Vector3.new(120, 0, 120)
		local goalPos = Vector3.new(120, 0, 440)
		local effectiveGoal, baked = g:EnsureCorridorBaked(startPos, goalPos, 24, 340)
		expect.truthy(baked > 0)
		expect.truthy((effectiveGoal - goalPos).Magnitude <= 8)
		local res = AP.FindPath(g, startPos, effectiveGoal, { Algorithm = "AStar", SmoothPath = true })
		expect.equal(res.Status, "Success")
		g:Destroy()
	end)
end
