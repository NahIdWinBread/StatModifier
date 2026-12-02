local self = script
for i, v in self:GetChildren() do
	require(v)
end
