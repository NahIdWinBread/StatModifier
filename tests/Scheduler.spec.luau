local statContainer = game:GetService("ReplicatedStorage"):WaitForChild("StatContainer")
local Scheduler = require(statContainer:WaitForChild("Scheduler"))

local callbacks = {}
local disconnectCount = 0
local heartbeat = {}

function heartbeat:Connect(callback)
	table.insert(callbacks, callback)
	local connected = true
	return {
		Disconnect = function()
			if connected then
				connected = false
				disconnectCount += 1
			end
		end,
	}
end

function heartbeat:Fire()
	for _, callback in callbacks do
		callback()
	end
end

Scheduler._reset()
Scheduler._deps = {
	clock = function()
		return 10
	end,
	heartbeat = heartbeat,
}

local expirationCount = 0
local owner = {
	_expireDue = function(_, now)
		assert(now == 10, "Scheduler should pass the injected clock value")
		expirationCount += 1
	end,
}

Scheduler.register(owner)
Scheduler.register(owner)
heartbeat:Fire()
assert(expirationCount == 1, "Registering an owner twice should not duplicate it")

Scheduler.unregister(owner)
heartbeat:Fire()
assert(expirationCount == 1, "Unregistered owners should not receive heartbeat updates")
assert(disconnectCount == 1, "Heartbeat should disconnect after the final owner is removed")

Scheduler._reset()
print("Scheduler.spec passed")
return true
