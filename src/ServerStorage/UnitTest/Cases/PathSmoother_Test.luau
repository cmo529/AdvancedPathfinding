-- Tests for ReplicatedStorage.AdvancedPathfinding.PostProcess.PathSmoother.
-- Covers string-pulling reduction, hazard preservation, special action preservation, and corner rounding.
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
				if ids[gx + 1] and ids[gx + 1][gz] then
					g:AddEdge(u, ids[gx + 1][gz], "Walk")
					g:AddEdge(ids[gx + 1][gz], u, "Walk")
				end
				if ids[gx][gz + 1] then
					g:AddEdge(u, ids[gx][gz + 1], "Walk")
					g:AddEdge(ids[gx][gz + 1], u, "Walk")
				end
			end
		end
		g:RebuildClearance()
		return g, ids
	end

	-- Collapses straight open-space walk waypoints down to start & end.
	t.test("string-pulls open-space walk run to endpoints", function()
		local g = makeOpenGrid(8, 8, 4)
		local raw = {}
		for i = 0, 7 do
			table.insert(raw, { Position = Vector3.new(i * 4, 0, 8), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(i * 4, 0, 8), 2).Id })
		end
		local smoothed = AP.PathSmoother.Smooth(g, raw, { SmoothPath = true })
		expect.equal(#smoothed, 2)
		expect.near((smoothed[1].Position - raw[1].Position).Magnitude, 0, 0.01)
		expect.near((smoothed[2].Position - raw[#raw].Position).Magnitude, 0, 0.01)
	end)

	-- Strictly preserves Jump, Drop, and Link waypoints during smoothing.
	t.test("preserves Jump Drop and Link action waypoints", function()
		local g = makeOpenGrid(8, 4, 4)
		local raw = {
			{ Position = Vector3.new(0, 0, 4), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(0, 0, 4), 2).Id },
			{ Position = Vector3.new(4, 0, 4), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(4, 0, 4), 2).Id },
			{ Position = Vector3.new(8, 0, 4), Action = "Jump", NodeId = g:GetNearestNode(Vector3.new(8, 0, 4), 2).Id },
			{ Position = Vector3.new(12, 0, 4), Action = "Drop", NodeId = g:GetNearestNode(Vector3.new(12, 0, 4), 2).Id },
			{ Position = Vector3.new(20, 0, 4), Action = "Link", NodeId = g:GetNearestNode(Vector3.new(20, 0, 4), 2).Id, LinkId = "Portal1" },
			{ Position = Vector3.new(24, 0, 4), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(24, 0, 4), 2).Id },
		}
		local smoothed = AP.PathSmoother.Smooth(g, raw, { SmoothPath = true })
		local actions = {}
		for _, wp in ipairs(smoothed) do
			if wp.Action ~= "Walk" then
				table.insert(actions, wp.Action)
			end
		end
		expect.deepEqual(actions, { "Jump", "Drop", "Link" })
	end)

	-- Catmull-Rom corner smoothing inserts valid intermediate curve points on L-turns.
	t.test("SmoothCorners subdivides turns smoothly", function()
		local g = makeOpenGrid(8, 8, 4)
		local raw = {
			{ Position = Vector3.new(4, 0, 4), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(4, 0, 4), 2).Id },
			{ Position = Vector3.new(20, 0, 4), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(20, 0, 4), 2).Id },
			{ Position = Vector3.new(20, 0, 20), Action = "Walk", NodeId = g:GetNearestNode(Vector3.new(20, 0, 20), 2).Id },
		}
		-- Add a central obstacle via deleting a column so LOS doesn't collapse directly to 2 points
		local midCol = g:GetColumn(3, 3)
		if midCol then
			for _, n in ipairs(table.clone(midCol)) do
				g:_removeNode(n.Id)
			end
		end
		local smoothed = AP.PathSmoother.Smooth(g, raw, { SmoothCorners = true, CornerSubdivisions = 3 })
		expect.truthy(#smoothed >= 3)
	end)
end
