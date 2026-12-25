-- Tests for A*, WeightedAStar, BidirectionalAStar, Theta*, HPA*, and FlowField solvers.
-- Uses deterministic synthetic grids and real hazard/multi-layer arena scenarios.
return function(t)
	local AP = require(game.ReplicatedStorage.AdvancedPathfinding)
	local expect = t.expect

	-- Helper: builds a clean synthetic 2D grid graph with optional blocked cells or cost overrides.
	local function makeGridGraph(w, h, cellSize, blocked, costMap)
		local g = AP.CreateEmptyNavGraph(cellSize, 5)
		local ids = {}
		for gx = 0, w - 1 do
			ids[gx] = {}
			for gz = 0, h - 1 do
				local key = gx .. ":" .. gz
				if not (blocked and blocked[key]) then
					local c = (costMap and costMap[key]) or 1
					local node = g:AddNode(Vector3.new(gx * cellSize, 0, gz * cellSize), gx, gz, c)
					ids[gx][gz] = node.Id
				end
			end
		end
		for gx = 0, w - 1 do
			for gz = 0, h - 1 do
				local u = ids[gx][gz]
				if u then
					for dx = -1, 1 do
						for dz = -1, 1 do
							if not (dx == 0 and dz == 0) then
								local nx, nz = gx + dx, gz + dz
								if ids[nx] and ids[nx][nz] then
									-- prevent corner cutting
									local okDiag = (dx == 0 or dz == 0)
										or (ids[gx + dx] and ids[gx + dx][gz] and ids[gx][gz + dz])
									if okDiag then
										g:AddEdge(u, ids[nx][nz], "Walk")
									end
								end
							end
						end
					end
				end
			end
		end
		g:RebuildClearance()
		return g, ids
	end

	-- A* finds optimal path avoiding high-cost hazard strip.
	t.test("AStar routes around high-cost hazard cells", function()
		local costs = {}
		for gz = 1, 5 do
			costs["4:" .. gz] = 20
			costs["5:" .. gz] = 20
		end
		local g = makeGridGraph(10, 7, 4, nil, costs)
		local res = AP.FindPath(g, Vector3.new(0, 0, 12), Vector3.new(36, 0, 12), {
			Algorithm = "AStar",
			SmoothPath = false,
		})
		expect.equal(res.Status, "Success")
		for _, wp in ipairs(res.RawWaypoints) do
			local node = g.Nodes[wp.NodeId]
			expect.truthy(node.BaseCost < 10)
		end
	end)

	-- Bidirectional A* matches optimal A* cost on directed graph including a one-way bridge edge.
	t.test("BidirectionalAStar matches AStar cost on directed graph", function()
		local g = AP.CreateEmptyNavGraph(4, 10)
		local a = g:AddNode(Vector3.new(0, 0, 0), 0, 0)
		local b = g:AddNode(Vector3.new(4, 0, 0), 1, 0)
		local c = g:AddNode(Vector3.new(8, 0, 0), 2, 0)
		local d = g:AddNode(Vector3.new(4, 8, 0), 1, 1)
		g:AddEdge(a.Id, b.Id, "Walk", 4)
		g:AddEdge(b.Id, c.Id, "Drop", 5) -- one-way!
		g:AddEdge(a.Id, d.Id, "Walk", 10)
		g:AddEdge(d.Id, c.Id, "Walk", 10)

		local r1 = AP.FindPath(g, a.Position, c.Position, { Algorithm = "AStar", SmoothPath = false })
		local r2 = AP.FindPath(g, a.Position, c.Position, { Algorithm = "BidirectionalAStar", SmoothPath = false })
		expect.equal(r1.Status, "Success")
		expect.equal(r2.Status, "Success")
		expect.near(r2.TotalCost, r1.TotalCost, 0.01)
		expect.near(r2.TotalCost, 9, 0.01)

		-- Reverse direction cannot climb the one-way Drop, must go via d (cost 20? none from c->d -> NoPath!)
		local rRev = AP.FindPath(g, c.Position, a.Position, { Algorithm = "BidirectionalAStar", SmoothPath = false })
		expect.equal(rRev.Status, "NoPath")
	end)

	-- Theta* produces strictly fewer raw waypoints than grid-locked A* in open space.
	t.test("ThetaStar produces shorter any-angle path than grid AStar", function()
		local g = makeGridGraph(12, 12, 4)
		local rA = AP.FindPath(g, Vector3.new(0, 0, 0), Vector3.new(44, 0, 20), {
			Algorithm = "AStar",
			SmoothPath = false,
		})
		local rT = AP.FindPath(g, Vector3.new(0, 0, 0), Vector3.new(44, 0, 20), {
			Algorithm = "ThetaStar",
			SmoothPath = false,
		})
		expect.equal(rA.Status, "Success")
		expect.equal(rT.Status, "Success")
		expect.truthy(#rT.RawWaypoints < #rA.RawWaypoints)
		expect.truthy(rT.Stats.PathLength <= rA.Stats.PathLength + 0.01)
	end)

	-- WeightedAStar returns a valid path.
	t.test("WeightedAStar finds valid path to goal", function()
		local g = makeGridGraph(12, 12, 4)
		local res = AP.FindPath(g, Vector3.new(0, 0, 0), Vector3.new(44, 0, 44), {
			Algorithm = "WeightedAStar",
			Weight = 1.6,
			SmoothPath = false,
		})
		expect.equal(res.Status, "Success")
		expect.truthy(#res.RawWaypoints >= 2)
	end)

	-- HPA* builds clusters across chunks and computes valid multi-chunk path.
	t.test("HPASolver computes connected path across chunks", function()
		local g = makeGridGraph(16, 8, 4)
		local hpa = AP.CreateHierarchicalGraph(g)
		hpa:Rebuild()
		expect.truthy(hpa:GetStats().ClusterCount >= 2)
		expect.truthy(hpa:GetStats().PortalCount >= 1)

		local res = AP.FindPath(g, Vector3.new(0, 0, 0), Vector3.new(60, 0, 28), {
			Algorithm = "HPA",
			HierarchicalGraph = hpa,
			SmoothPath = false,
		})
		expect.equal(res.Status, "Success")
		expect.truthy(res.Stats.UsedHPA)
		expect.truthy(#res.RawWaypoints >= 2)
		expect.near((res.RawWaypoints[#res.RawWaypoints].Position - Vector3.new(60, 0, 28)).Magnitude, 0, 0.1)
	end)

	-- Unreachable goal returns NoPath or Partial based on AllowPartialPath.
	t.test("handles unreachable goal with NoPath and Partial modes", function()
		local blocked = {}
		for gz = 0, 6 do
			blocked["5:" .. gz] = true
		end
		local g = makeGridGraph(10, 7, 4, blocked)
		local rNo = AP.FindPath(g, Vector3.new(0, 0, 12), Vector3.new(36, 0, 12), {
			Algorithm = "AStar",
			AllowPartialPath = false,
		})
		expect.equal(rNo.Status, "NoPath")

		local rPart = AP.FindPath(g, Vector3.new(0, 0, 12), Vector3.new(36, 0, 12), {
			Algorithm = "AStar",
			AllowPartialPath = true,
		})
		expect.equal(rPart.Status, "Partial")
		expect.truthy(#rPart.Waypoints >= 2)
	end)

	-- FlowField points multiple agents toward the goal and reports zero cost at goal.
	t.test("FlowField samples valid directions toward goal", function()
		local g = makeGridGraph(10, 10, 4)
		local goal = Vector3.new(36, 0, 36)
		local ff = AP.CreateFlowField(g, goal)
		local dir, act, cost = ff:Sample(Vector3.new(0, 0, 0))
		expect.equal(act, "Walk")
		expect.truthy(cost > 10)
		expect.truthy(dir:Dot(Vector3.new(1, 0, 1).Unit) > 0.7)

		local _, _, goalCost = ff:Sample(goal)
		expect.near(goalCost, 0, 0.01)
	end)
end
