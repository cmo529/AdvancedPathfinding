--!strict
--[[
	AdvancedPathfinding.Types
	Shared strict Luau type definitions for the entire pathfinding system.
]]

export type ActionType = "Walk" | "Jump" | "Drop" | "Link" | "Climb"
export type AlgorithmType = "AStar" | "WeightedAStar" | "BidirectionalAStar" | "ThetaStar" | "HPA"
export type PathStatus = "Success" | "Partial" | "NoPath" | "Cancelled" | "InvalidEndpoints"

export type AgentProfile = {
	Radius: number,
	Height: number,
	StepHeight: number,
	MaxSlopeAngle: number,
	MaxJumpDistance: number,
	MaxJumpHeight: number,
	MaxDropHeight: number,
	CanJump: boolean,
	CanDrop: boolean,
	CanUseLinks: boolean,
	WallClearanceWeight: number,
	CostMultipliers: { [string]: number }?,
}

export type NavEdge = {
	From: number,
	To: number,
	Cost: number,
	Distance: number,
	Action: ActionType,
	LinkId: string?,
	Metadata: { [string]: any }?,
}

export type NavNode = {
	Id: number,
	GX: number,
	GZ: number,
	Layer: number,
	ChunkKey: number,
	Position: Vector3,
	Normal: Vector3,
	BaseCost: number,
	CostTag: string?,
	Clearance: number,
	Edges: { NavEdge },
	IncomingEdges: { NavEdge },
}

export type OffMeshLink = {
	Id: string,
	StartPosition: Vector3,
	EndPosition: Vector3,
	Bidirectional: boolean,
	Cost: number?,
	Action: ActionType,
	Tag: string?,
	Metadata: { [string]: any }?,
}

export type CostModifierVolume = {
	Id: string,
	CFrame: CFrame,
	Size: Vector3,
	CostMultiplier: number,
	Tag: string?,
	Impassable: boolean?,
}

export type Waypoint = {
	Position: Vector3,
	Action: ActionType,
	NodeId: number?,
	LinkId: string?,
	Metadata: { [string]: any }?,
}

export type QueryOptions = {
	Algorithm: AlgorithmType?,
	Weight: number?,
	AgentProfile: AgentProfile?,
	MaxNodesExpanded: number?,
	AllowPartialPath: boolean?,
	SmoothPath: boolean?,
	SmoothCorners: boolean?,
	CornerSubdivisions: number?,
	TimeBudgetMs: number?,
	YieldOnBudget: boolean?,
	ExcludeTags: { [string]: boolean }?,
	MoveSpeed: number?,
	DynamicCostFn: ((node: NavNode, edge: NavEdge, arrivalTime: number?) -> number?)?,
	HierarchicalGraph: any?,
	CancelToken: { IsCancelled: boolean }?,
}

export type QueryStats = {
	Algorithm: string,
	Status: PathStatus,
	NodesExpanded: number,
	SearchTimeMs: number,
	SmoothTimeMs: number,
	PathLength: number,
	RawWaypointCount: number,
	FinalWaypointCount: number,
	UsedHPA: boolean,
}

export type PathResult = {
	Status: PathStatus,
	Waypoints: { Waypoint },
	RawWaypoints: { Waypoint },
	TotalCost: number,
	Stats: QueryStats,
}

export type NavGraphConfig = {
	BoundsMin: Vector3?,
	BoundsMax: Vector3?,
	CellSize: number?,
	ChunkSize: number?,
	AgentRadius: number?,
	AgentHeight: number?,
	StepHeight: number?,
	MaxSlopeAngle: number?,
	MaxJumpDistance: number?,
	MaxJumpHeight: number?,
	MaxDropHeight: number?,
	MaxLayersPerColumn: number?,
	Gravity: number?,
	MoveSpeed: number?,
	MaxJumpHorizSpeed: number?,
	RaycastParams: RaycastParams?,
	OverlapParams: OverlapParams?,
	IgnoreInstances: { Instance }?,
	MaterialCosts: { [Enum.Material]: number }?,
	TagCosts: { [string]: number }?,
	ImpassableTags: { [string]: boolean }?,
	BakeYieldInterval: number?,
	Streaming: boolean?,
	MaxCachedChunks: number?,
	StreamVerticalPadding: number?,
}

export type MoverAdapter = {
	GetPosition: () -> Vector3,
	GetVelocity: () -> Vector3,
	MoveTo: (targetPos: Vector3) -> (),
	Jump: () -> (),
	Teleport: (targetPos: Vector3) -> (),
	Stop: () -> (),
	LaunchBallistic: ((velocity: Vector3) -> ())?,
	SteerAirborne: ((targetPos: Vector3, desiredVel: Vector3) -> ())?,
	IsGrounded: (() -> boolean)?,
	SetFaceDirection: ((flatDir: Vector3?) -> ())?,
}

local Types = {}

Types.Actions = {
	Walk = "Walk" :: ActionType,
	Jump = "Jump" :: ActionType,
	Drop = "Drop" :: ActionType,
	Link = "Link" :: ActionType,
	Climb = "Climb" :: ActionType,
}

Types.Algorithms = {
	AStar = "AStar" :: AlgorithmType,
	WeightedAStar = "WeightedAStar" :: AlgorithmType,
	BidirectionalAStar = "BidirectionalAStar" :: AlgorithmType,
	ThetaStar = "ThetaStar" :: AlgorithmType,
	HPA = "HPA" :: AlgorithmType,
}

Types.Statuses = {
	Success = "Success" :: PathStatus,
	Partial = "Partial" :: PathStatus,
	NoPath = "NoPath" :: PathStatus,
	Cancelled = "Cancelled" :: PathStatus,
	InvalidEndpoints = "InvalidEndpoints" :: PathStatus,
}

return Types
