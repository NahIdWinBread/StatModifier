--!strict

local Signal = {}
local SignalMethods = {}
SignalMethods.__index = SignalMethods

type Listener = {
	callback: (...any) -> (),
	connected: boolean,
}

type SignalObject = {
	_listeners: { Listener },
	_destroyed: boolean,
}

type ConnectionObject = {
	_signal: SignalObject?,
	_listener: Listener?,
}

local ConnectionMethods = {}
ConnectionMethods.__index = ConnectionMethods

function ConnectionMethods:Disconnect()
	local selfObject = self :: ConnectionObject
	local listener = selfObject._listener
	local signal = selfObject._signal
	if listener ~= nil then
		listener.connected = false
		if signal ~= nil then
			local index = table.find(signal._listeners, listener)
			if index ~= nil then
				table.remove(signal._listeners, index)
			end
		end
	end
	selfObject._listener = nil
	selfObject._signal = nil
end

function Signal.new()
	local signal: SignalObject = setmetatable({
		_listeners = {},
		_destroyed = false,
	}, SignalMethods) :: any
	return signal
end

function SignalMethods:Connect(callback: (...any) -> ())
	local selfObject = self :: SignalObject
	assert(not selfObject._destroyed, "Signal.Connect: signal is destroyed")
	assert(type(callback) == "function", "Signal.Connect: callback must be a function")
	local listener: Listener = { callback = callback, connected = true }
	table.insert(selfObject._listeners, listener)
	local connection: ConnectionObject = setmetatable({
		_signal = selfObject,
		_listener = listener,
	}, ConnectionMethods) :: any
	return connection
end

function SignalMethods:Once(callback: (...any) -> ())
	local connection: any = nil
	connection = self:Connect(function(...: any)
		connection:Disconnect()
		callback(...)
	end)
	return connection
end

function SignalMethods:Fire(...: any)
	local selfObject = self :: SignalObject
	if selfObject._destroyed then
		return
	end
	local snapshot = table.clone(selfObject._listeners)
	for _, listener in snapshot do
		if listener.connected then
			local ok, message = pcall(listener.callback, ...)
			if not ok then
				warn("Signal.Fire listener failed: " .. tostring(message))
			end
		end
	end
	local remaining = {}
	for _, listener in selfObject._listeners do
		if listener.connected then
			table.insert(remaining, listener)
		end
	end
	selfObject._listeners = remaining
end

function SignalMethods:DisconnectAll()
	local selfObject = self :: SignalObject
	for _, listener in selfObject._listeners do
		listener.connected = false
	end
	table.clear(selfObject._listeners)
end

function SignalMethods:Destroy()
	local selfObject = self :: SignalObject
	self:DisconnectAll()
	selfObject._destroyed = true
end

return Signal
