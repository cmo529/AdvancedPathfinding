-- Tests for ReplicatedStorage.AdvancedPathfinding.DataStructures.BinaryHeap.
-- Covers ordering, DecreaseKey, UpdateOrPush, empty pops, and large stress ordering.
return function(t)
	local BinaryHeap = require(game.ReplicatedStorage.AdvancedPathfinding.DataStructures.BinaryHeap)
	local expect = t.expect

	-- Returns nil on empty pop and reports IsEmpty accurately.
	t.test("handles empty heap cleanly", function()
		local h = BinaryHeap.new()
		expect.truthy(h:IsEmpty())
		expect.equal(h:Size(), 0)
		local item, prio = h:Pop()
		expect.equal(item, nil)
		expect.equal(prio, nil)
	end)

	-- Pops pushed entries in ascending priority order.
	t.test("pops items in min-priority order", function()
		local h = BinaryHeap.new()
		h:Push(10, 50)
		h:Push(20, 10)
		h:Push(30, 30)
		h:Push(40, 20)
		local order = {}
		while not h:IsEmpty() do
			local id = h:Pop()
			table.insert(order, id)
		end
		expect.deepEqual(order, { 20, 40, 30, 10 })
	end)

	-- DecreaseKey promotes item without creating duplicates.
	t.test("DecreaseKey updates position with no duplicates", function()
		local h = BinaryHeap.new()
		h:Push(1, 100)
		h:Push(2, 50)
		h:Push(3, 75)
		expect.truthy(h:DecreaseKey(1, 10))
		expect.equal(h:Size(), 3)
		expect.falsy(h:DecreaseKey(2, 999)) -- higher priority ignored
		local top, topP = h:Pop()
		expect.equal(top, 1)
		expect.equal(topP, 10)
		expect.equal(h:Size(), 2)
	end)

	-- UpdateOrPush handles both inserting new items and shifting priorities up or down.
	t.test("UpdateOrPush handles upward and downward updates", function()
		local h = BinaryHeap.new()
		h:UpdateOrPush(5, 20)
		h:UpdateOrPush(6, 10)
		h:UpdateOrPush(6, 40)
		local top = h:Pop()
		expect.equal(top, 5)
		expect.equal(h:Pop(), 6)
	end)

	-- 500-element deterministic stress test stays strictly non-decreasing.
	t.test("maintains invariant across 500 elements", function()
		local h = BinaryHeap.new()
		local rng = Random.new(12345)
		for i = 1, 500 do
			h:Push(i, rng:NextNumber(0, 1000))
		end
		for i = 1, 200 do
			h:DecreaseKey(i * 2, rng:NextNumber(-50, 50))
		end
		local prev = -math.huge
		local popped = 0
		while not h:IsEmpty() do
			local _, p = h:Pop()
			expect.truthy(p >= prev)
			prev = p
			popped += 1
		end
		expect.equal(popped, 500)
	end)
end
