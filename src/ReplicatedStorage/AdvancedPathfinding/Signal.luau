--!strict
--[[
	AdvancedPathfinding.Signal
	Lightweight, re-entrant-safe pure Luau signal implementation.
]]

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

export type Signal<T...> = {
	Connect: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Once: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Wait: (self: Signal<T...>) -> T...,
	Fire: (self: Signal<T...>, T...) -> (),
	DisconnectAll: (self: Signal<T...>) -> (),
	Destroy: (self: Signal<T...>) -> (),
}

type InternalConnection = {
	Connected: boolean,
	Fn: (...any) -> (),
	Signal: any,
	Disconnect: (self: InternalConnection) -> (),
}

local Signal = {}
Signal.__index = Signal

function Signal.new<T...>(): Signal<T...>
	local self = setmetatable({
		_connections = {} :: { InternalConnection },
		_destroyed = false,
	}, Signal)
	return (self :: any) :: Signal<T...>
end

function Signal:Connect(fn: (...any) -> ()): Connection
	assert(type(fn) == "function", "Signal:Connect expects a function")
	local conn: InternalConnection
	conn = {
		Connected = true,
		Fn = fn,
		Signal = self,
		Disconnect = function(c: InternalConnection)
			if not c.Connected then
				return
			end
			c.Connected = false
			local list = c.Signal._connections
			if list then
				for i = #list, 1, -1 do
					if list[i] == c then
						table.remove(list, i)
						break
					end
				end
			end
		end,
	}
	if not self._destroyed then
		table.insert(self._connections, conn)
	else
		conn.Connected = false
	end
	return (conn :: any) :: Connection
end

function Signal:Once(fn: (...any) -> ()): Connection
	local conn: Connection
	conn = self:Connect(function(...)
		if conn.Connected then
			conn:Disconnect()
		end
		fn(...)
	end)
	return conn
end

function Signal:Wait(): ...any
	local thread = coroutine.running()
	local conn: Connection
	conn = self:Connect(function(...)
		if conn.Connected then
			conn:Disconnect()
		end
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

function Signal:Fire(...: any)
	if self._destroyed or #self._connections == 0 then
		return
	end
	-- Snapshot listeners so disconnecting inside callbacks never skips elements.
	local snapshot = table.clone(self._connections)
	for i = 1, #snapshot do
		local conn = snapshot[i]
		if conn.Connected then
			task.spawn(conn.Fn, ...)
		end
	end
end

function Signal:DisconnectAll()
	local list = self._connections
	for i = #list, 1, -1 do
		list[i].Connected = false
		list[i] = nil
	end
end

function Signal:Destroy()
	self._destroyed = true
	self:DisconnectAll()
end

return Signal
