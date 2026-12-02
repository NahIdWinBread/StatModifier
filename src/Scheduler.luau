--!strict

local Scheduler = {}

type Expirable = {
	_expireDue: (self: any, now: number) -> (),
}

type Dependencies = {
	clock: () -> number,
	heartbeat: any,
}

local defaultHeartbeat: any = nil
if game ~= nil then
	defaultHeartbeat = game:GetService("RunService").Heartbeat
end

local defaults: Dependencies = {
	clock = os.clock,
	heartbeat = defaultHeartbeat,
}
Scheduler._deps = table.clone(defaults)
local activeContainers: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local heartbeatConnection: any = nil

function Scheduler.now(): number
	return Scheduler._deps.clock()
end

local function disconnectHeartbeat()
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
end

local function onHeartbeat()
	local now = Scheduler.now()
	local owners = {}
	for owner in activeContainers do
		table.insert(owners, owner)
	end
	for _, owner in owners do
		if activeContainers[owner] then
			(owner :: Expirable):_expireDue(now)
		end
	end
end

function Scheduler.register(owner: Expirable)
	if activeContainers[owner] then
		return
	end
	if heartbeatConnection == nil then
		assert(Scheduler._deps.heartbeat ~= nil, "Scheduler requires a heartbeat dependency")
	end
	activeContainers[owner] = true
	if heartbeatConnection == nil then
		heartbeatConnection = Scheduler._deps.heartbeat:Connect(onHeartbeat)
	end
end

function Scheduler.unregister(owner: Expirable)
	activeContainers[owner] = nil
	if next(activeContainers) == nil then
		disconnectHeartbeat()
	end
end

function Scheduler._reset()
	disconnectHeartbeat()
	table.clear(activeContainers)
	Scheduler._deps = table.clone(defaults)
end

return Scheduler
