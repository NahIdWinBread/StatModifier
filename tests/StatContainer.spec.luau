local statContainer = game:GetService("ReplicatedStorage"):WaitForChild("StatContainer")
local Scheduler = require(statContainer:WaitForChild("Scheduler"))
local StatContainer = require(statContainer)

local callbacks = {}
local heartbeat = {}

function heartbeat:Connect(callback)
	table.insert(callbacks, callback)
	local connected = true
	return {
		Disconnect = function()
			connected = false
		end,
	}
end

function heartbeat:Fire()
	for _, callback in callbacks do
		callback()
	end
end

local now = 0
Scheduler._reset()
Scheduler._deps = {
	clock = function()
		return now
	end,
	heartbeat = heartbeat,
}

local stats = StatContainer.new({ Attack = 10 })
stats:Apply("Test", { { stat = "Attack", kind = "Add", value = 5 } })
assert(stats:Get("Attack") == 15, "Apply should update the stat value")

stats:Remove("Test")
assert(stats:Get("Attack") == 10, "Remove should restore the base stat value")

local removedReason = nil
stats.Removed:Connect(function(_, reason)
	removedReason = reason
end)
stats:Apply("Timed", { { stat = "Attack", kind = "Add", value = 3 } }, { duration = 5 })
assert(stats:Get("Attack") == 13, "Timed sources should be applied")

now = 5
heartbeat:Fire()
assert(stats:Get("Attack") == 10, "Expired sources should be removed")
assert(removedReason == "Expired", "Expired sources should report the Expired reason")

stats:Destroy()
Scheduler._reset()
print("StatContainer.spec passed")
return true
