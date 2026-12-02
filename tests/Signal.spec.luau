local statContainer = game:GetService("ReplicatedStorage"):WaitForChild("StatContainer")
local Signal = require(statContainer:WaitForChild("Signal"))

local signal = Signal.new()
local receivedValue = nil
signal:Connect(function(value)
	receivedValue = value
end)
signal:Fire("native Luau")
assert(receivedValue == "native Luau", "Fire should pass arguments to listeners")

local onceCount = 0
signal:Once(function()
	onceCount += 1
end)
signal:Fire()
signal:Fire()
assert(onceCount == 1, "Once listeners should only fire once")

signal:Destroy()
print("Signal.spec passed")
return true
