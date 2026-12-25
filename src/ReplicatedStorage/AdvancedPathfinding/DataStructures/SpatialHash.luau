--!strict
--!native
--[[
	AdvancedPathfinding.DataStructures.SpatialHash
	Fast 3D spatial hash using nested integer buckets (no string allocations).
]]

type Entry = {
	Id: any,
	Position: Vector3,
	Radius: number,
	MinCX: number,
	MaxCX: number,
	MinCY: number,
	MaxCY: number,
	MinCZ: number,
	MaxCZ: number,
}

export type SpatialHash = {
	CellSize: number,
	Insert: (self: SpatialHash, id: any, position: Vector3, radius: number?) -> (),
	Update: (self: SpatialHash, id: any, newPosition: Vector3, radius: number?) -> (),
	Remove: (self: SpatialHash, id: any) -> (),
	QueryRadius: (self: SpatialHash, position: Vector3, radius: number, outBuffer: { any }?) -> { any },
	QueryAABB: (self: SpatialHash, minPos: Vector3, maxPos: Vector3, outBuffer: { any }?) -> { any },
	Clear: (self: SpatialHash) -> (),
}

local SpatialHash = {}
SpatialHash.__index = SpatialHash

function SpatialHash.new(cellSize: number?): SpatialHash
	local cs = cellSize or 8
	assert(cs > 0, "SpatialHash cellSize must be > 0")
	local self = setmetatable({
		CellSize = cs,
		_invCell = 1 / cs,
		_buckets = {} :: { [number]: { [number]: { [number]: { [any]: Entry } } } },
		_entries = {} :: { [any]: Entry },
		_queryStamp = 0,
		_seen = {} :: { [any]: number },
	}, SpatialHash)
	return (self :: any) :: SpatialHash
end

local function insertIntoCells(self: any, entry: Entry)
	local buckets = self._buckets
	local id = entry.Id
	for cx = entry.MinCX, entry.MaxCX do
		local by = buckets[cx]
		if not by then
			by = {}
			buckets[cx] = by
		end
		for cy = entry.MinCY, entry.MaxCY do
			local bz = by[cy]
			if not bz then
				bz = {}
				by[cy] = bz
			end
			for cz = entry.MinCZ, entry.MaxCZ do
				local cell = bz[cz]
				if not cell then
					cell = {}
					bz[cz] = cell
				end
				cell[id] = entry
			end
		end
	end
end

local function removeFromCells(self: any, entry: Entry)
	local buckets = self._buckets
	local id = entry.Id
	for cx = entry.MinCX, entry.MaxCX do
		local by = buckets[cx]
		if by then
			for cy = entry.MinCY, entry.MaxCY do
				local bz = by[cy]
				if bz then
					for cz = entry.MinCZ, entry.MaxCZ do
						local cell = bz[cz]
						if cell then
							cell[id] = nil
							if next(cell) == nil then
								bz[cz] = nil
							end
						end
					end
					if next(bz) == nil then
						by[cy] = nil
					end
				end
			end
			if next(by) == nil then
				buckets[cx] = nil
			end
		end
	end
end

function SpatialHash:Insert(id: any, position: Vector3, radius: number?)
	if self._entries[id] ~= nil then
		self:Update(id, position, radius)
		return
	end
	local r = math.max(radius or 0, 0)
	local inv = self._invCell
	local entry: Entry = {
		Id = id,
		Position = position,
		Radius = r,
		MinCX = math.floor((position.X - r) * inv),
		MaxCX = math.floor((position.X + r) * inv),
		MinCY = math.floor((position.Y - r) * inv),
		MaxCY = math.floor((position.Y + r) * inv),
		MinCZ = math.floor((position.Z - r) * inv),
		MaxCZ = math.floor((position.Z + r) * inv),
	}
	self._entries[id] = entry
	insertIntoCells(self, entry)
end

function SpatialHash:Update(id: any, newPosition: Vector3, radius: number?)
	local existing: Entry? = self._entries[id]
	if not existing then
		self:Insert(id, newPosition, radius)
		return
	end
	local r = if radius ~= nil then math.max(radius, 0) else existing.Radius
	local inv = self._invCell
	local minCX = math.floor((newPosition.X - r) * inv)
	local maxCX = math.floor((newPosition.X + r) * inv)
	local minCY = math.floor((newPosition.Y - r) * inv)
	local maxCY = math.floor((newPosition.Y + r) * inv)
	local minCZ = math.floor((newPosition.Z - r) * inv)
	local maxCZ = math.floor((newPosition.Z + r) * inv)

	existing.Position = newPosition
	existing.Radius = r

	if minCX == existing.MinCX and maxCX == existing.MaxCX
		and minCY == existing.MinCY and maxCY == existing.MaxCY
		and minCZ == existing.MinCZ and maxCZ == existing.MaxCZ then
		return
	end

	removeFromCells(self, existing)
	existing.MinCX = minCX
	existing.MaxCX = maxCX
	existing.MinCY = minCY
	existing.MaxCY = maxCY
	existing.MinCZ = minCZ
	existing.MaxCZ = maxCZ
	insertIntoCells(self, existing)
end

function SpatialHash:Remove(id: any)
	local existing: Entry? = self._entries[id]
	if not existing then
		return
	end
	removeFromCells(self, existing)
	self._entries[id] = nil
end

function SpatialHash:QueryRadius(position: Vector3, radius: number, outBuffer: { any }?): { any }
	local results = outBuffer or {}
	table.clear(results)
	local r = math.max(radius, 0)
	local inv = self._invCell
	local minCX = math.floor((position.X - r) * inv)
	local maxCX = math.floor((position.X + r) * inv)
	local minCY = math.floor((position.Y - r) * inv)
	local maxCY = math.floor((position.Y + r) * inv)
	local minCZ = math.floor((position.Z - r) * inv)
	local maxCZ = math.floor((position.Z + r) * inv)

	local stamp = self._queryStamp + 1
	self._queryStamp = stamp
	local seen = self._seen
	local buckets = self._buckets
	local px, py, pz = position.X, position.Y, position.Z

	for cx = minCX, maxCX do
		local by = buckets[cx]
		if by then
			for cy = minCY, maxCY do
				local bz = by[cy]
				if bz then
					for cz = minCZ, maxCZ do
						local cell = bz[cz]
						if cell then
							for id, entry in pairs(cell) do
								if seen[id] ~= stamp then
									seen[id] = stamp
									local ep = entry.Position
									local dx = ep.X - px
									local dy = ep.Y - py
									local dz = ep.Z - pz
									local maxD = r + entry.Radius
									if dx * dx + dy * dy + dz * dz <= maxD * maxD then
										table.insert(results, id)
									end
								end
							end
						end
					end
				end
			end
		end
	end
	return results
end

function SpatialHash:QueryAABB(minPos: Vector3, maxPos: Vector3, outBuffer: { any }?): { any }
	local results = outBuffer or {}
	table.clear(results)
	local inv = self._invCell
	local minCX = math.floor(minPos.X * inv)
	local maxCX = math.floor(maxPos.X * inv)
	local minCY = math.floor(minPos.Y * inv)
	local maxCY = math.floor(maxPos.Y * inv)
	local minCZ = math.floor(minPos.Z * inv)
	local maxCZ = math.floor(maxPos.Z * inv)

	local stamp = self._queryStamp + 1
	self._queryStamp = stamp
	local seen = self._seen
	local buckets = self._buckets

	for cx = minCX, maxCX do
		local by = buckets[cx]
		if by then
			for cy = minCY, maxCY do
				local bz = by[cy]
				if bz then
					for cz = minCZ, maxCZ do
						local cell = bz[cz]
						if cell then
							for id, entry in pairs(cell) do
								if seen[id] ~= stamp then
									seen[id] = stamp
									local p = entry.Position
									local er = entry.Radius
									if p.X + er >= minPos.X and p.X - er <= maxPos.X
										and p.Y + er >= minPos.Y and p.Y - er <= maxPos.Y
										and p.Z + er >= minPos.Z and p.Z - er <= maxPos.Z then
										table.insert(results, id)
									end
								end
							end
						end
					end
				end
			end
		end
	end
	return results
end

function SpatialHash:Clear()
	table.clear(self._buckets)
	table.clear(self._entries)
	table.clear(self._seen)
	self._queryStamp = 0
end

return SpatialHash
