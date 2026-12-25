-- Tests for ReplicatedStorage.AdvancedPathfinding.DataStructures.SpatialHash.
-- Covers insert, radius queries, 3D vertical separation, update across cells, and removal.
return function(t)
	local SpatialHash = require(game.ReplicatedStorage.AdvancedPathfinding.DataStructures.SpatialHash)
	local expect = t.expect

	-- Finds items within query radius and excludes far items.
	t.test("queries nearby items accurately", function()
		local sh = SpatialHash.new(8)
		sh:Insert("a", Vector3.new(0, 0, 0), 1)
		sh:Insert("b", Vector3.new(4, 0, 0), 1)
		sh:Insert("far", Vector3.new(50, 0, 0), 1)
		local res = sh:QueryRadius(Vector3.new(0, 0, 0), 6)
		table.sort(res)
		expect.deepEqual(res, { "a", "b" })
	end)

	-- Separates vertically stacked objects in 3D space.
	t.test("separates objects across Y layers", function()
		local sh = SpatialHash.new(8)
		sh:Insert("ground", Vector3.new(0, 0, 0), 1)
		sh:Insert("bridge", Vector3.new(0, 12, 0), 1)
		local res = sh:QueryRadius(Vector3.new(0, 12, 0), 3)
		expect.deepEqual(res, { "bridge" })
	end)

	-- Updating an item moves it cleanly between hash cells.
	t.test("updates item position across cells", function()
		local sh = SpatialHash.new(4)
		sh:Insert("unit", Vector3.new(0, 0, 0), 0.5)
		sh:Update("unit", Vector3.new(40, 0, 40), 0.5)
		expect.equal(#sh:QueryRadius(Vector3.new(0, 0, 0), 5), 0)
		expect.deepEqual(sh:QueryRadius(Vector3.new(40, 0, 40), 2), { "unit" })
	end)

	-- Removing an item prevents it from appearing in future queries.
	t.test("removes item cleanly", function()
		local sh = SpatialHash.new(8)
		sh:Insert("x", Vector3.new(2, 0, 2), 1)
		sh:Remove("x")
		expect.equal(#sh:QueryRadius(Vector3.new(2, 0, 2), 10), 0)
	end)
end
