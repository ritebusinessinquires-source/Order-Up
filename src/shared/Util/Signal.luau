--!strict
-- Minimal signal for module-to-module events (no Instances, no yielding surprises).

local Signal = {}
Signal.__index = Signal

export type Connection = { Disconnect: (self: Connection) -> (), connected: boolean }

export type Signal<T...> = {
	Connect: (self: Signal<T...>, handler: (T...) -> ()) -> Connection,
	Fire: (self: Signal<T...>, T...) -> (),
	handlers: { (T...) -> () },
}

function Signal.new<T...>(): Signal<T...>
	return (setmetatable({ handlers = {} }, Signal) :: any) :: Signal<T...>
end

function Signal.Connect(self: any, handler: (...any) -> ()): Connection
	table.insert(self.handlers, handler)
	local connection = { connected = true } :: any
	function connection.Disconnect(conn: any)
		if not conn.connected then
			return
		end
		conn.connected = false
		local index = table.find(self.handlers, handler)
		if index then
			table.remove(self.handlers, index)
		end
	end
	return connection
end

function Signal.Fire(self: any, ...: any)
	for _, handler in table.clone(self.handlers) do
		task.spawn(handler, ...)
	end
end

return Signal
