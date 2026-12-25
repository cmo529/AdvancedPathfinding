--!strict
--!native
--[[
	AdvancedPathfinding.DataStructures.BinaryHeap
	Indexed binary min-heap with O(log n) Push, Pop, DecreaseKey, and UpdateOrPush.
	Uses an internal index map to guarantee zero duplicate entries per item key.
]]

export type BinaryHeap = {
	Push: (self: BinaryHeap, item: number, priority: number) -> (),
	Pop: (self: BinaryHeap) -> (number?, number?),
	Peek: (self: BinaryHeap) -> (number?, number?),
	DecreaseKey: (self: BinaryHeap, item: number, newPriority: number) -> boolean,
	UpdateOrPush: (self: BinaryHeap, item: number, priority: number) -> (),
	Contains: (self: BinaryHeap, item: number) -> boolean,
	Size: (self: BinaryHeap) -> number,
	IsEmpty: (self: BinaryHeap) -> boolean,
	Clear: (self: BinaryHeap) -> (),
}

local BinaryHeap = {}
BinaryHeap.__index = BinaryHeap

function BinaryHeap.new(): BinaryHeap
	local self = setmetatable({
		_items = {} :: { number },
		_priorities = {} :: { number },
		_indexMap = {} :: { [number]: number },
		_size = 0,
	}, BinaryHeap)
	return (self :: any) :: BinaryHeap
end

local function siftUp(self: any, idx: number)
	local items = self._items
	local priorities = self._priorities
	local indexMap = self._indexMap

	local item = items[idx]
	local priority = priorities[idx]

	while idx > 1 do
		local parentIdx = idx // 2
		local parentPriority = priorities[parentIdx]
		if priority >= parentPriority then
			break
		end
		local parentItem = items[parentIdx]
		items[idx] = parentItem
		priorities[idx] = parentPriority
		indexMap[parentItem] = idx
		idx = parentIdx
	end

	items[idx] = item
	priorities[idx] = priority
	indexMap[item] = idx
end

local function siftDown(self: any, idx: number)
	local items = self._items
	local priorities = self._priorities
	local indexMap = self._indexMap
	local size = self._size

	local item = items[idx]
	local priority = priorities[idx]

	while true do
		local left = idx * 2
		if left > size then
			break
		end
		local right = left + 1
		local smallest = left
		local smallestPriority = priorities[left]
		if right <= size and priorities[right] < smallestPriority then
			smallest = right
			smallestPriority = priorities[right]
		end
		if priority <= smallestPriority then
			break
		end
		local childItem = items[smallest]
		items[idx] = childItem
		priorities[idx] = smallestPriority
		indexMap[childItem] = idx
		idx = smallest
	end

	items[idx] = item
	priorities[idx] = priority
	indexMap[item] = idx
end

function BinaryHeap:Push(item: number, priority: number)
	if self._indexMap[item] ~= nil then
		self:UpdateOrPush(item, priority)
		return
	end
	local size = self._size + 1
	self._size = size
	self._items[size] = item
	self._priorities[size] = priority
	self._indexMap[item] = size
	siftUp(self, size)
end

function BinaryHeap:Pop(): (number?, number?)
	local size = self._size
	if size == 0 then
		return nil, nil
	end
	local items = self._items
	local priorities = self._priorities
	local indexMap = self._indexMap

	local topItem = items[1]
	local topPriority = priorities[1]
	indexMap[topItem] = nil

	if size == 1 then
		items[1] = nil
		priorities[1] = nil
		self._size = 0
		return topItem, topPriority
	end

	local lastItem = items[size]
	local lastPriority = priorities[size]
	items[size] = nil
	priorities[size] = nil
	self._size = size - 1

	items[1] = lastItem
	priorities[1] = lastPriority
	indexMap[lastItem] = 1
	siftDown(self, 1)

	return topItem, topPriority
end

function BinaryHeap:Peek(): (number?, number?)
	if self._size == 0 then
		return nil, nil
	end
	return self._items[1], self._priorities[1]
end

function BinaryHeap:DecreaseKey(item: number, newPriority: number): boolean
	local idx = self._indexMap[item]
	if idx == nil then
		return false
	end
	if newPriority < self._priorities[idx] then
		self._priorities[idx] = newPriority
		siftUp(self, idx)
		return true
	end
	return false
end

function BinaryHeap:UpdateOrPush(item: number, priority: number)
	local idx = self._indexMap[item]
	if idx == nil then
		self:Push(item, priority)
		return
	end
	local oldPriority = self._priorities[idx]
	if priority == oldPriority then
		return
	end
	self._priorities[idx] = priority
	if priority < oldPriority then
		siftUp(self, idx)
	else
		siftDown(self, idx)
	end
end

function BinaryHeap:Contains(item: number): boolean
	return self._indexMap[item] ~= nil
end

function BinaryHeap:Size(): number
	return self._size
end

function BinaryHeap:IsEmpty(): boolean
	return self._size == 0
end

function BinaryHeap:Clear()
	table.clear(self._items)
	table.clear(self._priorities)
	table.clear(self._indexMap)
	self._size = 0
end

return BinaryHeap
