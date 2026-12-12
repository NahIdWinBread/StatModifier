--!strict

export type ModifierKind = "Add" | "Mul" | "Override"
export type RemoveReason = "Manual" | "Expired" | "Replaced" | "Cleared"

export type StatConfig = number | {
	base: number,
	min: number?,
	max: number?,
}

export type StatEntry = {
	stat: string,
	kind: ModifierKind,
	value: number,
}

export type ApplyOptions = {
	duration: number?,
	priority: number?,
	tags: { string }?,
	paused: boolean?,
}

export type Contribution = {
	kind: ModifierKind,
	value: number,
	priority: number,
	seq: number,
}

export type CalcResult = {
	value: number,
	addTotal: number,
	mulTotal: number,
}

export type Connection = {
	Connected: boolean?,
	Disconnect: (self: Connection) -> (),
}

export type Event<T...> = {
	Connect: (self: Event<T...>, callback: (T...) -> ()) -> Connection,
	Once: (self: Event<T...>, callback: (T...) -> ()) -> Connection,
	Wait: (self: Event<T...>) -> T...,
}

export type StatContainer = {
	Changed: Event<string, number, number>,
	Applied: Event<string, { string }>,
	Removed: Event<string, RemoveReason, { string }>,
	Get: (self: StatContainer, stat: string) -> number,
	GetBase: (self: StatContainer, stat: string) -> number,
	GetAddTotal: (self: StatContainer, stat: string) -> number,
	GetMulTotal: (self: StatContainer, stat: string) -> number,
	Has: (self: StatContainer, sourceId: string) -> boolean,
	IsPaused: (self: StatContainer, sourceId: string) -> boolean,
	GetRemaining: (self: StatContainer, sourceId: string) -> number?,
	GetSourceIdsByTag: (self: StatContainer, tag: string) -> { string },
	Apply: (self: StatContainer, sourceId: string, entries: { StatEntry }, options: ApplyOptions?) -> (),
	Remove: (self: StatContainer, sourceId: string) -> boolean,
	Clear: (self: StatContainer) -> (),
	SetBase: (self: StatContainer, stat: string, value: number) -> (),
	Pause: (self: StatContainer, sourceId: string) -> boolean,
	Resume: (self: StatContainer, sourceId: string) -> boolean,
	Refresh: (self: StatContainer, sourceId: string, duration: number?) -> boolean,
	Extend: (self: StatContainer, sourceId: string, seconds: number) -> boolean,
	Destroy: (self: StatContainer) -> (),
}

return {}
