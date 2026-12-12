--!strict

local Types = require(script.Types)
local Packages = script:FindFirstChild("Packages") or script.Parent
local Signal = require(Packages.signalplus)

local Calculator = require(script.Calculator)
local Scheduler = require(script.Scheduler)

export type ModifierKind = Types.ModifierKind
export type RemoveReason = Types.RemoveReason
export type StatConfig = Types.StatConfig
export type StatEntry = Types.StatEntry
export type ApplyOptions = Types.ApplyOptions
export type StatContainer = Types.StatContainer

type StatState = {
	base: number,
	min: number?,
	max: number?,
	value: number,
	addTotal: number,
	mulTotal: number,
}

type SourceRecord = {
	id: string,
	entries: { StatEntry },
	priority: number,
	tags: { string },
	seq: number,
	duration: number?,
	expiresAt: number?,
	paused: boolean,
	pausedRemaining: number?,
}

type PendingEvent = {
	kind: "Changed" | "Applied" | "Removed",
	args: { any },
}

type ContainerObject = {
	_stats: { [string]: StatState },
	_sources: { [string]: SourceRecord },
	_tagIndex: { [string]: { [string]: boolean } },
	_seqCounter: number,
	_timedCount: number,
	_eventQueue: { PendingEvent },
	_dispatching: boolean,
	_destroyed: boolean,
	Changed: any,
	Applied: any,
	Removed: any,
}

local StatContainer = {}
local ContainerMethods = {}
ContainerMethods.__index = ContainerMethods

local function fail(functionName: string, cause: string): never
	error("StatContainer." .. functionName .. ": " .. cause, 3)
end

local function isNumber(value: any): boolean
	return type(value) == "number" and value == value
end

local function ensureAlive(self: ContainerObject, functionName: string)
	if self._destroyed then
		fail(functionName, "container has been destroyed")
	end
end

local function ensureStat(self: ContainerObject, stat: string, functionName: string): StatState
	local state = self._stats[stat]
	if state == nil then
		fail(functionName, "unknown stat '" .. tostring(stat) .. "'")
	end
	return state
end

local function validateArray(value: any, functionName: string, fieldName: string): number
	if type(value) ~= "table" then
		fail(functionName, fieldName .. " must be an array")
	end
	local count = 0
	local maxIndex = 0
	for key in value do
		if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
			fail(functionName, fieldName .. " must be an array")
		end
		count += 1
		if key > maxIndex then
			maxIndex = key
		end
	end
	if count ~= maxIndex then
		fail(functionName, fieldName .. " must not contain gaps")
	end
	return count
end

local function copyTags(tags: { string }): { string }
	return table.clone(tags)
end

local function validateTags(tagsValue: any, functionName: string): { string }
	if tagsValue == nil then
		return {}
	end
	local count = validateArray(tagsValue, functionName, "tags")
	local result = {}
	local seen: { [string]: boolean } = {}
	for index = 1, count do
		local tag = tagsValue[index]
		if type(tag) ~= "string" or tag == "" then
			fail(functionName, "tags must contain only non-empty strings")
		end
		if not seen[tag] then
			seen[tag] = true
			table.insert(result, tag)
		end
	end
	return result
end

local function addAffected(target: { [string]: boolean }, entries: { StatEntry })
	for _, entry in entries do
		target[entry.stat] = true
	end
end

local function snapshotValues(self: ContainerObject, affected: { [string]: boolean }): { [string]: number }
	local values = {}
	for stat in affected do
		local state = self._stats[stat]
		if state ~= nil then
			values[stat] = state.value
		end
	end
	return values
end

local function recompute(
	self: ContainerObject,
	affected: { [string]: boolean },
	oldValues: { [string]: number }
): { PendingEvent }
	local changed = {}
	local names = {}
	for stat in affected do
		table.insert(names, stat)
	end
	table.sort(names)

	for _, stat in names do
		local state = self._stats[stat]
		if state ~= nil then
			local contributions = {}
			for _, source in self._sources do
				if not source.paused then
					for _, entry in source.entries do
						if entry.stat == stat then
							table.insert(contributions, {
								kind = entry.kind,
								value = entry.value,
								priority = source.priority,
								seq = source.seq,
							})
						end
					end
				end
			end
			local result = Calculator.compute(state.base, state.min, state.max, contributions)
			state.value = result.value
			state.addTotal = result.addTotal
			state.mulTotal = result.mulTotal
			local oldValue = oldValues[stat]
			if oldValue ~= nil and oldValue ~= result.value then
				table.insert(changed, { kind = "Changed", args = { stat, result.value, oldValue } })
			end
		end
	end
	return changed
end

local function dispatch(self: ContainerObject)
	if self._dispatching then
		return
	end
	self._dispatching = true
	while #self._eventQueue > 0 do
		local event = table.remove(self._eventQueue, 1)
		local signal = if event.kind == "Changed"
			then self.Changed
			elseif event.kind == "Applied" then self.Applied
			else self.Removed
		signal:Fire(table.unpack(event.args))
	end
	self._dispatching = false
end

local function emit(self: ContainerObject, events: { PendingEvent })
	for _, event in events do
		table.insert(self._eventQueue, event)
	end
	dispatch(self)
end

local function changedEvents(changed: { PendingEvent }): { PendingEvent }
	return changed
end

local function removeTagIndex(self: ContainerObject, source: SourceRecord)
	for _, tag in source.tags do
		local ids = self._tagIndex[tag]
		if ids ~= nil then
			ids[source.id] = nil
			if next(ids) == nil then
				self._tagIndex[tag] = nil
			end
		end
	end
end

local function removeSource(self: ContainerObject, sourceId: string): SourceRecord?
	local source = self._sources[sourceId]
	if source == nil then
		return nil
	end
	self._sources[sourceId] = nil
	removeTagIndex(self, source)
	return source
end

function ContainerMethods:_syncScheduler()
	local selfObject = self :: ContainerObject
	if selfObject._destroyed then
		return
	end
	local count = 0
	for _, source in selfObject._sources do
		if not source.paused and source.expiresAt ~= nil then
			count += 1
		end
	end
	local previous = selfObject._timedCount
	selfObject._timedCount = count
	if previous == 0 and count > 0 then
		Scheduler.register(selfObject :: any)
	elseif previous > 0 and count == 0 then
		Scheduler.unregister(selfObject :: any)
	end
end

function ContainerMethods:_expireDue(now: number)
	local selfObject = self :: ContainerObject
	if selfObject._destroyed then
		return
	end
	local expired = {}
	for _, source in selfObject._sources do
		if not source.paused and source.expiresAt ~= nil and source.expiresAt <= now then
			table.insert(expired, source)
		end
	end
	if #expired == 0 then
		return
	end
	table.sort(expired, function(left: SourceRecord, right: SourceRecord)
		return left.seq < right.seq
	end)
	local affected: { [string]: boolean } = {}
	for _, source in expired do
		addAffected(affected, source.entries)
	end
	local oldValues = snapshotValues(selfObject, affected)
	local events: { PendingEvent } = {}
	for _, source in expired do
		removeSource(selfObject, source.id)
		table.insert(events, { kind = "Removed", args = { source.id, "Expired", copyTags(source.tags) } })
	end
	selfObject:_syncScheduler()
	for _, event in changedEvents(recompute(selfObject, affected, oldValues)) do
		table.insert(events, event)
	end
	emit(selfObject, events)
end

local function expireBeforeMutation(self: ContainerObject)
	(self :: any):_expireDue(Scheduler.now())
end

local function validateEntries(self: ContainerObject, entriesValue: any, functionName: string): { StatEntry }
	local count = validateArray(entriesValue, functionName, "entries")
	if count == 0 then
		fail(functionName, "entries must not be empty")
	end
	local entries = {}
	for index = 1, count do
		local entry = entriesValue[index]
		if type(entry) ~= "table" then
			fail(functionName, "each entry must be a table")
		end
		if type(entry.stat) ~= "string" then
			fail(functionName, "entry stat must be a string")
		end
		ensureStat(self, entry.stat, functionName)
		if entry.kind ~= "Add" and entry.kind ~= "Mul" and entry.kind ~= "Override" then
			fail(functionName, "entry kind must be Add, Mul, or Override")
		end
		if not isNumber(entry.value) then
			fail(functionName, "entry value must be a number and not NaN")
		end
		table.insert(entries, { stat = entry.stat, kind = entry.kind, value = entry.value })
	end
	return entries
end

function StatContainer.new(configs: { [string]: StatConfig }): StatContainer
	if type(configs) ~= "table" then
		fail("new", "configs must be a table")
	end
	local stats: { [string]: StatState } = {}
	for stat, config in configs do
		if type(stat) ~= "string" or stat == "" then
			fail("new", "stat names must be non-empty strings")
		end
		local base: any
		local minValue: any = nil
		local maxValue: any = nil
		if type(config) == "number" then
			base = config
		elseif type(config) == "table" then
			base = config.base
			minValue = config.min
			maxValue = config.max
		else
			fail("new", "each stat config must be a number or config table")
		end
		if not isNumber(base) then
			fail("new", "base for stat '" .. stat .. "' must be a number and not NaN")
		end
		if minValue ~= nil and not isNumber(minValue) then
			fail("new", "min for stat '" .. stat .. "' must be a number and not NaN")
		end
		if maxValue ~= nil and not isNumber(maxValue) then
			fail("new", "max for stat '" .. stat .. "' must be a number and not NaN")
		end
		if minValue ~= nil and maxValue ~= nil and minValue > maxValue then
			fail("new", "min must not exceed max for stat '" .. stat .. "'")
		end
		local value = base
		if minValue ~= nil and value < minValue then
			value = minValue
		end
		if maxValue ~= nil and value > maxValue then
			value = maxValue
		end
		stats[stat] = { base = base, min = minValue, max = maxValue, value = value, addTotal = 0, mulTotal = 1 }
	end

	local container = setmetatable({
		_stats = stats,
		_sources = {},
		_tagIndex = {},
		_seqCounter = 0,
		_timedCount = 0,
		_eventQueue = {},
		_dispatching = false,
		_destroyed = false,
		Changed = Signal(),
		Applied = Signal(),
		Removed = Signal(),
	}, ContainerMethods) :: any
	return container
end

function ContainerMethods:Get(stat: string): number
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Get")
	return ensureStat(selfObject, stat, "Get").value
end

function ContainerMethods:GetBase(stat: string): number
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "GetBase")
	return ensureStat(selfObject, stat, "GetBase").base
end

function ContainerMethods:GetAddTotal(stat: string): number
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "GetAddTotal")
	return ensureStat(selfObject, stat, "GetAddTotal").addTotal
end

function ContainerMethods:GetMulTotal(stat: string): number
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "GetMulTotal")
	return ensureStat(selfObject, stat, "GetMulTotal").mulTotal
end

function ContainerMethods:Has(sourceId: string): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Has")
	return selfObject._sources[sourceId] ~= nil
end

function ContainerMethods:IsPaused(sourceId: string): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "IsPaused")
	local source = selfObject._sources[sourceId]
	return source ~= nil and source.paused
end

function ContainerMethods:GetRemaining(sourceId: string): number?
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "GetRemaining")
	local source = selfObject._sources[sourceId]
	if source == nil then
		return nil
	end
	if source.paused then
		return source.pausedRemaining
	end
	if source.expiresAt == nil then
		return nil
	end
	return math.max(0, source.expiresAt - Scheduler.now())
end

function ContainerMethods:GetSourceIdsByTag(tag: string): { string }
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "GetSourceIdsByTag")
	if type(tag) ~= "string" then
		fail("GetSourceIdsByTag", "tag must be a string")
	end
	local ids = selfObject._tagIndex[tag]
	local sources = {}
	if ids == nil then
		return sources
	end
	for sourceId in ids do
		local source = selfObject._sources[sourceId]
		if source ~= nil then
			table.insert(sources, source)
		end
	end
	table.sort(sources, function(left: SourceRecord, right: SourceRecord)
		return left.seq < right.seq
	end)
	local result = {}
	for _, source in sources do
		table.insert(result, source.id)
	end
	return result
end

function ContainerMethods:Apply(sourceId: string, entriesValue: { StatEntry }, options: ApplyOptions?)
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Apply")
	if type(sourceId) ~= "string" or sourceId == "" then
		fail("Apply", "sourceId must be a non-empty string")
	end
	local entries = validateEntries(selfObject, entriesValue, "Apply")
	if options ~= nil and type(options) ~= "table" then
		fail("Apply", "options must be a table")
	end
	local duration = if options ~= nil then options.duration else nil
	local priority = if options ~= nil and options.priority ~= nil then options.priority else 0
	local paused = if options ~= nil and options.paused ~= nil then options.paused else false
	local tags = validateTags(if options ~= nil then options.tags else nil, "Apply")
	if duration ~= nil and (not isNumber(duration) or duration <= 0) then
		fail("Apply", "duration must be a positive number and not NaN")
	end
	if not isNumber(priority) then
		fail("Apply", "priority must be a number and not NaN")
	end
	if type(paused) ~= "boolean" then
		fail("Apply", "paused must be a boolean")
	end

	expireBeforeMutation(selfObject)
	local oldSource = selfObject._sources[sourceId]
	local affected: { [string]: boolean } = {}
	if oldSource ~= nil then
		addAffected(affected, oldSource.entries)
	end
	addAffected(affected, entries)
	local oldValues = snapshotValues(selfObject, affected)
	local events: { PendingEvent } = {}
	if oldSource ~= nil then
		removeSource(selfObject, sourceId)
		addAffected(affected, oldSource.entries)
		table.insert(events, { kind = "Removed", args = { sourceId, "Replaced", copyTags(oldSource.tags) } })
	end
	selfObject._seqCounter += 1
	local now = Scheduler.now()
	local source: SourceRecord = {
		id = sourceId,
		entries = entries,
		priority = priority,
		tags = tags,
		seq = selfObject._seqCounter,
		duration = duration,
		expiresAt = if duration ~= nil and not paused then now + duration else nil,
		paused = paused,
		pausedRemaining = if duration ~= nil and paused then duration else nil,
	}
	selfObject._sources[sourceId] = source
	for _, tag in tags do
		local ids = selfObject._tagIndex[tag]
		if ids == nil then
			ids = {}
			selfObject._tagIndex[tag] = ids
		end
		ids[sourceId] = true
	end
	selfObject:_syncScheduler()
	table.insert(events, { kind = "Applied", args = { sourceId, copyTags(tags) } })
	for _, event in recompute(selfObject, affected, oldValues) do
		table.insert(events, event)
	end
	emit(selfObject, events)
end

function ContainerMethods:Remove(sourceId: string): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Remove")
	expireBeforeMutation(selfObject)
	local source = selfObject._sources[sourceId]
	if source == nil then
		return false
	end
	local affected: { [string]: boolean } = {}
	addAffected(affected, source.entries)
	local oldValues = snapshotValues(selfObject, affected)
	removeSource(selfObject, sourceId)
	selfObject:_syncScheduler()
	local events: { PendingEvent } = {
		{ kind = "Removed", args = { sourceId, "Manual", copyTags(source.tags) } },
	}
	for _, event in recompute(selfObject, affected, oldValues) do
		table.insert(events, event)
	end
	emit(selfObject, events)
	return true
end

function ContainerMethods:Clear()
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Clear")
	expireBeforeMutation(selfObject)
	local sources = {}
	for _, source in selfObject._sources do
		table.insert(sources, source)
	end
	if #sources == 0 then
		return
	end
	table.sort(sources, function(left: SourceRecord, right: SourceRecord)
		return left.seq < right.seq
	end)
	local affected: { [string]: boolean } = {}
	for _, source in sources do
		addAffected(affected, source.entries)
	end
	local oldValues = snapshotValues(selfObject, affected)
	local events: { PendingEvent } = {}
	for _, source in sources do
		removeSource(selfObject, source.id)
		table.insert(events, { kind = "Removed", args = { source.id, "Cleared", copyTags(source.tags) } })
	end
	selfObject:_syncScheduler()
	for _, event in recompute(selfObject, affected, oldValues) do
		table.insert(events, event)
	end
	emit(selfObject, events)
end

function ContainerMethods:SetBase(stat: string, value: number)
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "SetBase")
	if not isNumber(value) then
		fail("SetBase", "value must be a number and not NaN")
	end
	expireBeforeMutation(selfObject)
	local state = ensureStat(selfObject, stat, "SetBase")
	local oldValues = { [stat] = state.value }
	state.base = value
	local events = recompute(selfObject, { [stat] = true }, oldValues)
	emit(selfObject, events)
end

function ContainerMethods:Pause(sourceId: string): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Pause")
	expireBeforeMutation(selfObject)
	local source = selfObject._sources[sourceId]
	if source == nil or source.paused then
		return false
	end
	local affected: { [string]: boolean } = {}
	addAffected(affected, source.entries)
	local oldValues = snapshotValues(selfObject, affected)
	if source.expiresAt ~= nil then
		source.pausedRemaining = math.max(0, source.expiresAt - Scheduler.now())
		source.expiresAt = nil
	end
	source.paused = true
	selfObject:_syncScheduler()
	emit(selfObject, recompute(selfObject, affected, oldValues))
	return true
end

function ContainerMethods:Resume(sourceId: string): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Resume")
	expireBeforeMutation(selfObject)
	local source = selfObject._sources[sourceId]
	if source == nil or not source.paused then
		return false
	end
	local affected: { [string]: boolean } = {}
	addAffected(affected, source.entries)
	local oldValues = snapshotValues(selfObject, affected)
	if source.pausedRemaining ~= nil then
		source.expiresAt = Scheduler.now() + source.pausedRemaining
		source.pausedRemaining = nil
	end
	source.paused = false
	selfObject:_syncScheduler()
	emit(selfObject, recompute(selfObject, affected, oldValues))
	return true
end

function ContainerMethods:Refresh(sourceId: string, duration: number?): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Refresh")
	if duration ~= nil and (not isNumber(duration) or duration <= 0) then
		fail("Refresh", "duration must be a positive number and not NaN")
	end
	expireBeforeMutation(selfObject)
	local source = selfObject._sources[sourceId]
	if source == nil then
		return false
	end
	local nextDuration = duration or source.duration
	if nextDuration == nil then
		return false
	end
	source.duration = nextDuration
	if source.paused then
		source.pausedRemaining = nextDuration
		source.expiresAt = nil
	else
		source.expiresAt = Scheduler.now() + nextDuration
	end
	selfObject:_syncScheduler()
	return true
end

function ContainerMethods:Extend(sourceId: string, seconds: number): boolean
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Extend")
	if not isNumber(seconds) then
		fail("Extend", "seconds must be a number and not NaN")
	end
	expireBeforeMutation(selfObject)
	local source = selfObject._sources[sourceId]
	if source == nil or source.duration == nil then
		return false
	end
	local currentRemaining = if source.paused
		then source.pausedRemaining
		else (source.expiresAt :: number) - Scheduler.now()
	if currentRemaining == nil then
		return false
	end
	local remaining = currentRemaining + seconds
	if remaining <= 0 then
		local affected: { [string]: boolean } = {}
		addAffected(affected, source.entries)
		local oldValues = snapshotValues(selfObject, affected)
		removeSource(selfObject, sourceId)
		selfObject:_syncScheduler()
		local events: { PendingEvent } = {
			{ kind = "Removed", args = { sourceId, "Expired", copyTags(source.tags) } },
		}
		for _, event in recompute(selfObject, affected, oldValues) do
			table.insert(events, event)
		end
		emit(selfObject, events)
		return true
	end
	if source.paused then
		source.pausedRemaining = remaining
	else
		source.expiresAt = (source.expiresAt :: number) + seconds
	end
	selfObject:_syncScheduler()
	return true
end

function ContainerMethods:Destroy()
	local selfObject = self :: ContainerObject
	ensureAlive(selfObject, "Destroy")
	if selfObject._timedCount > 0 then
		Scheduler.unregister(selfObject :: any)
	end
	selfObject._timedCount = 0
	selfObject._destroyed = true
	selfObject.Changed:Destroy()
	selfObject.Applied:Destroy()
	selfObject.Removed:Destroy()
	table.clear(selfObject._sources)
	table.clear(selfObject._tagIndex)
	table.clear(selfObject._stats)
	table.clear(selfObject._eventQueue)
end

return StatContainer
