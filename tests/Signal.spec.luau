local statModifier = game:GetService("ReplicatedStorage"):WaitForChild("StatModifier")
local StatContainer = require(statModifier)

local stats = StatContainer.new({ Attack = 10 })

local received = nil
stats.Changed:Connect(function(stat, newValue, oldValue)
	received = { stat, newValue, oldValue }
end)
stats:Apply("Test", { { stat = "Attack", kind = "Add", value = 5 } })
assert(received ~= nil, "Changed should fire when a stat value changes")
assert(received[1] == "Attack" and received[2] == 15 and received[3] == 10, "Changed should pass stat, new value, and old value")

local onceCount = 0
stats.Changed:Once(function()
	onceCount += 1
end)
stats:Remove("Test")
stats:Apply("Test", { { stat = "Attack", kind = "Add", value = 1 } })
assert(onceCount == 1, "Once listeners should only fire once")

stats:Destroy()
print("Signal.spec passed")
return true
