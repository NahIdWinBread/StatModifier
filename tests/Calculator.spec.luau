local statContainer = game:GetService("ReplicatedStorage"):WaitForChild("StatContainer")
local Calculator = require(statContainer:WaitForChild("Calculator"))

local result = Calculator.compute(10, nil, nil, {
	{ kind = "Add", value = 5, priority = 0, seq = 1 },
	{ kind = "Mul", value = 2, priority = 0, seq = 2 },
})
assert(result.value == 30, "Add and Mul contributions should be applied")

result = Calculator.compute(10, nil, nil, {
	{ kind = "Override", value = 20, priority = 1, seq = 1 },
	{ kind = "Override", value = 30, priority = 2, seq = 2 },
})
assert(result.value == 30, "The highest-priority Override should win")

result = Calculator.compute(10, 0, 12, {
	{ kind = "Add", value = 10, priority = 0, seq = 1 },
})
assert(result.value == 12, "The maximum should clamp the result")

print("Calculator.spec passed")
return true
