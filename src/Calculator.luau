--!strict

local Types = require("./Types")

type Contribution = Types.Contribution
type CalcResult = Types.CalcResult

local Calculator = {}

function Calculator.compute(
	base: number,
	minValue: number?,
	maxValue: number?,
	contributions: { Contribution }
): CalcResult
	local addTotal = 0
	local mulTotal = 1
	local override: Contribution? = nil

	for _, contribution in contributions do
		if contribution.kind == "Add" then
			addTotal += contribution.value
		elseif contribution.kind == "Mul" then
			mulTotal *= contribution.value
		elseif contribution.kind == "Override" then
			local current = override
			if
				current == nil
				or contribution.priority > current.priority
				or (contribution.priority == current.priority and contribution.seq > current.seq)
			then
				override = contribution
			end
		end
	end

	local value = if override ~= nil then override.value else (base + addTotal) * mulTotal
	if minValue ~= nil and value < minValue then
		value = minValue
	end
	if maxValue ~= nil and value > maxValue then
		value = maxValue
	end

	return {
		value = value,
		addTotal = addTotal,
		mulTotal = mulTotal,
	}
end

return Calculator
