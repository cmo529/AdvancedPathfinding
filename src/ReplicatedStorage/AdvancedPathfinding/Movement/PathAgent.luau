--!strict
--[[
	AdvancedPathfinding.Movement.PathAgent
	Autonomous agent controller supporting:
	  - Humanoid rig wrapper OR custom MoverAdapter (for non-humanoids & deterministic tests)
	  - Path following with Jump, Drop, and Off-Mesh Link transitions
	  - Target tracking with hysteretic replanning (FollowTarget)
	  - FlowField swarm following with LocalAvoidance steering (FollowFlowField)
	  - Dynamic obstacle / NavGraph.Version change detection & auto-replanning
	  - Stuck detection & clean pause/resume/cancel lifecycle
]]

local RunService = game:GetService("RunService")

local Root = script.Parent.Parent
local Types = require(Root.Types)
local Signal = require(Root.Signal)
local AStar = require(Root.Solvers.AStar)
local HPASolver = require(Root.Solvers.HPASolver)
local PathSmoother = require(Root.PostProcess.PathSmoother)

type AgentProfile = Types.AgentProfile
type Waypoint = Types.Waypoint
type QueryOptions = Types.QueryOptions
type PathResult = Types.PathResult
type MoverAdapter = Types.MoverAdapter

export type AgentConfig = {
	Rig: Model?,
	Mover: MoverAdapter?,
	NavGraph: any,
	HierarchicalGraph: any?,
	Scheduler: any?,
	LocalAvoidance: any?,
	Profile: AgentProfile?,
	WaypointReachRadius: number?,
	GoalReachRadius: number?,
	VerticalReachTolerance: number?,
	MoveSpeed: number?,
	StuckTimeout: number?,
	StuckDistanceThreshold: number?,
	LookaheadCheckInterval: number?,
	RepathDistance: number?,
	AutoReplan: boolean?,
	AutoStep: boolean?,
	ManualLinkHandling: boolean?,
	StreamHorizon: number?,
	StreamCorridorWidth: number?,
}

local function wrapHumanoidRig(rig: Model): MoverAdapter
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	assert(humanoid, "PathAgent Rig must contain a Humanoid")
	local rootPart = rig.PrimaryPart or rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	assert(rootPart, "PathAgent Rig must have PrimaryPart or HumanoidRootPart")

	-- Smooth lock-on orientation constraint (used only when SetFaceTarget is active)
	local faceAttach = rootPart:FindFirstChild("PathAgentFaceAttachment") :: Attachment?
	if not faceAttach then
		faceAttach = Instance.new("Attachment")
		faceAttach.Name = "PathAgentFaceAttachment"
		faceAttach.Parent = rootPart
	end
	local alignOrient = rootPart:FindFirstChild("PathAgentAlignOrientation") :: AlignOrientation?
	if not alignOrient then
		alignOrient = Instance.new("AlignOrientation")
		alignOrient.Name = "PathAgentAlignOrientation"
		alignOrient.Mode = Enum.OrientationAlignmentMode.OneAttachment
		alignOrient.Attachment0 = faceAttach
		alignOrient.RigidityEnabled = false
		alignOrient.MaxTorque = 1e6
		alignOrient.Responsiveness = 85
		alignOrient.Enabled = false
		alignOrient.Parent = rootPart
	end

	return {
		GetPosition = function(): Vector3
			return rootPart.Position
		end,
		GetVelocity = function(): Vector3
			return rootPart.AssemblyLinearVelocity
		end,
		MoveTo = function(targetPos: Vector3)
			humanoid:MoveTo(targetPos)
		end,
		Jump = function()
			humanoid.Jump = true
		end,
		Teleport = function(targetPos: Vector3)
			rig:PivotTo(CFrame.new(targetPos + Vector3.new(0, 3.2, 0)))
			rootPart.AssemblyLinearVelocity = Vector3.zero
		end,
		Stop = function()
			humanoid:MoveTo(rootPart.Position)
		end,
		LaunchBallistic = function(velocity: Vector3)
			if not alignOrient.Enabled then
				local flat = Vector3.new(velocity.X, 0, velocity.Z)
				if flat.Magnitude > 0.1 then
					rootPart.CFrame = CFrame.lookAt(rootPart.Position, rootPart.Position + flat)
				end
			end
			humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
			humanoid.Jump = true
			rootPart.AssemblyLinearVelocity = velocity
		end,
		SteerAirborne = function(targetPos: Vector3, desiredVel: Vector3)
			local curVel = rootPart.AssemblyLinearVelocity
			local alpha = 0.25
			local nx = curVel.X + (desiredVel.X - curVel.X) * alpha
			local nz = curVel.Z + (desiredVel.Z - curVel.Z) * alpha
			rootPart.AssemblyLinearVelocity = Vector3.new(nx, curVel.Y, nz)
			humanoid:MoveTo(targetPos)
		end,
		IsGrounded = function(): boolean
			return humanoid.FloorMaterial ~= Enum.Material.Air and math.abs(rootPart.AssemblyLinearVelocity.Y) < 4.5
		end,
		SetFaceDirection = function(flatDir: Vector3?)
			if flatDir then
				local fx, fz = flatDir.X, flatDir.Z
				local fMag = math.sqrt(fx * fx + fz * fz)
				if fMag > 1e-3 then
					humanoid.AutoRotate = false
					local unit = Vector3.new(fx / fMag, 0, fz / fMag)
					alignOrient.CFrame = CFrame.lookAt(Vector3.zero, unit)
					alignOrient.Enabled = true
					return
				end
			end
			alignOrient.Enabled = false
			humanoid.AutoRotate = true
		end,
	}
end

local PathAgent = {}
PathAgent.__index = PathAgent

local _agentCounter = 0

function PathAgent.new(config: AgentConfig)
	assert(config and config.NavGraph, "PathAgent requires config.NavGraph")
	local mover = config.Mover
	if not mover then
		assert(config.Rig, "PathAgent requires either config.Rig or config.Mover")
		mover = wrapHumanoidRig(config.Rig)
	end

	_agentCounter += 1
	local id = "PathAgent_" .. tostring(_agentCounter)
	local radius = if config.Profile then config.Profile.Radius else config.NavGraph.AgentRadius
	local moveSpeed = config.MoveSpeed or 16
	local vertTol = config.VerticalReachTolerance or 4.5
	if config.Rig then
		local hum = config.Rig:FindFirstChildOfClass("Humanoid")
		local rp = config.Rig.PrimaryPart or config.Rig:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hum and config.MoveSpeed == nil then
			moveSpeed = hum.WalkSpeed
		end
		if hum and rp and config.VerticalReachTolerance == nil then
			-- Auto-scale vertical tolerance for tall rigs (e.g. giant bosses)
			vertTol = math.max(4.5, hum.HipHeight + rp.Size.Y * 0.5 + 2.0)
		end
	end

	local self = setmetatable({
		Id = id,
		Rig = config.Rig,
		Mover = mover :: MoverAdapter,
		NavGraph = config.NavGraph,
		HierarchicalGraph = config.HierarchicalGraph,
		Scheduler = config.Scheduler,
		LocalAvoidance = config.LocalAvoidance,
		Profile = config.Profile,
		WaypointReachRadius = config.WaypointReachRadius or 2.8,
		GoalReachRadius = config.GoalReachRadius or 3.0,
		VerticalReachTolerance = vertTol,
		MoveSpeed = moveSpeed,
		StuckTimeout = config.StuckTimeout or 2.2,
		StuckDistanceThreshold = config.StuckDistanceThreshold or 0.75,
		LookaheadCheckInterval = config.LookaheadCheckInterval or 0.4,
		RepathDistance = config.RepathDistance or 4.0,
		AutoReplan = if config.AutoReplan ~= nil then config.AutoReplan else true,
		ManualLinkHandling = config.ManualLinkHandling == true,
		StreamHorizon = config.StreamHorizon or 128,
		StreamCorridorWidth = config.StreamCorridorWidth or 32,

		-- Public signals
		WaypointReached = Signal.new(),
		PathBlocked = Signal.new(),
		PathRecomputed = Signal.new(),
		GoalReached = Signal.new(),
		Failed = Signal.new(),
		OffMeshLinkReached = Signal.new(),
		Stuck = Signal.new(),

		-- Internal state
		_mode = "Idle" :: "Idle" | "Path" | "FollowTarget" | "FlowField",
		_paused = false,
		_destroyed = false,
		_goal = nil :: Vector3?,
		_horizonGoal = nil :: Vector3?,
		_streamDetourBoost = 0,
		_queryOptions = nil :: QueryOptions?,
		_currentPath = nil :: PathResult?,
		_waypointIndex = 1,
		_graphVersionAtPlan = config.NavGraph.Version,
		_pendingHandle = nil :: any,
		_waitingForLink = false,
		_followTarget = nil :: any,
		_followLastGoal = nil :: Vector3?,
		_followCheckTimer = 0,
		_faceTarget = nil :: any,
		_flowField = nil :: any,
		_stuckTimer = 0,
		_lastCheckPos = mover.GetPosition(),
		_lookaheadTimer = 0,
		_jumpTriggeredForIdx = -1,
		_transition = nil :: any,
		_conn = nil :: RBXScriptConnection?,
	}, PathAgent)

	if self.LocalAvoidance then
		self.LocalAvoidance:RegisterAgent(self.Id, mover.GetPosition(), radius, moveSpeed)
	end

	if config.AutoStep ~= false then
		self._conn = RunService.Heartbeat:Connect(function(dt)
			self:Step(dt)
		end)
	end

	return self
end

function PathAgent:_cancelPendingRequest()
	if self._pendingHandle then
		self._pendingHandle.Cancel()
		self._pendingHandle = nil
	end
end

function PathAgent:_applyPathResult(result: PathResult)
	if self._destroyed then
		return
	end
	self._graphVersionAtPlan = self.NavGraph.Version
	self._jumpTriggeredForIdx = -1
	self._transition = nil
	self._stuckTimer = 0
	self._lastCheckPos = self.Mover.GetPosition()

	if (result.Status == "Success" or result.Status == "Partial") and #result.Waypoints > 0 then
		self._currentPath = result
		-- Skip waypoint 1 if already right on top of it or already past it along the Walk segment
		if #result.Waypoints > 1 then
			local pos = self.Mover.GetPosition()
			local wp1Obj = result.Waypoints[1]
			local wp2Obj = result.Waypoints[2]
			local wp1 = wp1Obj.Position
			local wp2 = wp2Obj.Position
			local flatDist = Vector3.new(wp1.X - pos.X, 0, wp1.Z - pos.Z).Magnitude
			if flatDist <= self.WaypointReachRadius and math.abs(wp1.Y - pos.Y) <= self.VerticalReachTolerance then
				self._waypointIndex = 2
			elseif wp1Obj.Action == "Walk" and wp2Obj.Action == "Walk" then
				local v1 = Vector3.new(wp1.X - pos.X, 0, wp1.Z - pos.Z)
				local seg = Vector3.new(wp2.X - wp1.X, 0, wp2.Z - wp1.Z)
				local cellSize = self.NavGraph.CellSize or 4
				if v1.Magnitude <= cellSize * 1.15 and v1:Dot(seg) < 0 and math.abs(wp1.Y - pos.Y) <= self.VerticalReachTolerance then
					self._waypointIndex = 2
				else
					self._waypointIndex = 1
				end
			else
				self._waypointIndex = 1
			end
		else
			self._waypointIndex = 1
		end
		self.PathRecomputed:Fire(result)
	else
		self._currentPath = nil
		if self._mode == "Path" then
			self._mode = "Idle"
		end
		self.Mover.Stop()
		self.Failed:Fire(result.Status, result)
	end
end

function PathAgent:_computePath(goal: Vector3, options: QueryOptions?)
	self:_cancelPendingRequest()
	local startPos = self.Mover.GetPosition()
	local opts: QueryOptions = options and table.clone(options) or {}
	if not opts.AgentProfile and self.Profile then
		opts.AgentProfile = self.Profile
	end

	local planGoal = goal
	if self.NavGraph.Streaming then
		local hw = self.StreamCorridorWidth + self._streamDetourBoost
		local effectiveGoal = self.NavGraph:EnsureCorridorBaked(startPos, goal, hw, self.StreamHorizon)
		planGoal = effectiveGoal
		self._horizonGoal = effectiveGoal
		self._graphVersionAtPlan = self.NavGraph.Version
		if opts.AllowPartialPath == nil then
			opts.AllowPartialPath = true
		end
	else
		self._horizonGoal = goal
	end

	if self.Scheduler then
		self._pendingHandle = self.Scheduler:Enqueue({
			NavGraph = self.NavGraph,
			HierarchicalGraph = self.HierarchicalGraph or opts.HierarchicalGraph,
			Start = startPos,
			Goal = planGoal,
			Options = opts,
			Callback = function(result: PathResult)
				self._pendingHandle = nil
				if self._destroyed or self._mode == "Idle" or self._mode == "FlowField" then
					return
				end
				self:_applyPathResult(result)
			end,
		})
	else
		local hpa = self.HierarchicalGraph or opts.HierarchicalGraph
		local result: PathResult
		if (opts.Algorithm == "HPA" or (opts.Algorithm == nil and hpa ~= nil)) and hpa ~= nil then
			result = HPASolver.FindPath(hpa, startPos, planGoal, opts)
		else
			result = AStar.FindPath(self.NavGraph, startPos, planGoal, opts)
		end
		if (result.Status == "Success" or result.Status == "Partial") and opts.SmoothPath ~= false then
			local sStart = os.clock()
			result.Waypoints = PathSmoother.Smooth(self.NavGraph, result.RawWaypoints, opts)
			result.Stats.SmoothTimeMs = (os.clock() - sStart) * 1000
			result.Stats.FinalWaypointCount = #result.Waypoints
		end
		self:_applyPathResult(result)
	end
end

function PathAgent:SetPath(result: PathResult, goal: Vector3?, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self:_cancelPendingRequest()
	self._mode = "Path"
	self._paused = false
	self._waitingForLink = false
	self._followTarget = nil
	self._flowField = nil
	self._goal = goal or (if #result.Waypoints > 0 then result.Waypoints[#result.Waypoints].Position else nil)
	if options then
		self._queryOptions = options
	end
	self:_applyPathResult(result)
end

function PathAgent:MoveTo(goal: Vector3, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self._mode = "Path"
	self._paused = false
	self._waitingForLink = false
	self._goal = goal
	self._followTarget = nil
	self._flowField = nil
	self._queryOptions = options
	self:_computePath(goal, options)
end

function PathAgent:FollowTarget(target: any, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self._mode = "FollowTarget"
	self._paused = false
	self._waitingForLink = false
	self._followTarget = target
	self._followLastGoal = nil
	self._followCheckTimer = 0
	self._flowField = nil
	self._queryOptions = options

	local pos = self:_resolveTargetPos()
	if pos then
		self._goal = pos
		self._followLastGoal = pos
		self:_computePath(pos, options)
	end
end

function PathAgent:FollowFlowField(flowField: any, options: QueryOptions?)
	if self._destroyed then
		return
	end
	self:_cancelPendingRequest()
	self._mode = "FlowField"
	self._paused = false
	self._waitingForLink = false
	self._flowField = flowField
	self._followTarget = nil
	self._currentPath = nil
	self._queryOptions = options
end

function PathAgent:SetFaceTarget(target: any)
	self._faceTarget = target
	if target == nil and self.Mover.SetFaceDirection then
		self.Mover.SetFaceDirection(nil)
	end
end

function PathAgent:_resolvePointTarget(t: any): Vector3?
	if not t then
		return nil
	end
	local tt = typeof(t)
	if tt == "function" then
		return (t :: () -> Vector3?)()
	elseif tt == "Instance" then
		if t:IsA("BasePart") then
			return t.Position
		elseif t:IsA("Model") then
			return t:GetPivot().Position
		end
	elseif tt == "Vector3" then
		return t :: Vector3
	end
	return nil
end

function PathAgent:_resolveTargetPos(): Vector3?
	return self:_resolvePointTarget(self._followTarget)
end

function PathAgent:_checkLookaheadBlocked(): boolean
	if self.NavGraph._isSynthetic or not self._currentPath then
		return false
	end
	local wps = self._currentPath.Waypoints
	local wp = wps[self._waypointIndex]
	if not wp or wp.Action ~= "Walk" then
		return false
	end
	local curPos = self.Mover.GetPosition()
	local toWp = wp.Position - curPos
	local flat = Vector3.new(toWp.X, 0, toWp.Z)
	local dist = flat.Magnitude
	if dist < 1.5 then
		return false
	end
	local checkDist = math.min(dist, 10)
	local dir = flat.Unit * checkDist
	local origin = Vector3.new(curPos.X, curPos.Y + 0.5, curPos.Z)
	return workspace:Raycast(origin, dir, self.NavGraph.RaycastParams) ~= nil
end

function PathAgent:_computeBallisticFallback(fromPos: Vector3, toPos: Vector3): (Vector3, number)
	local g = self.NavGraph.Gravity or 196.2
	local dx = toPos.X - fromPos.X
	local dz = toPos.Z - fromPos.Z
	local dy = toPos.Y - fromPos.Y
	local hPeak = math.clamp(math.max(dy, 0) + 4.5, 4.8, 7.5)
	local vY = math.sqrt(2 * g * hPeak)
	local tUp = vY / g
	local tDown = math.sqrt(2 * math.max(hPeak - dy, 0.35) / g)
	local tTotal = tUp + tDown
	return Vector3.new(dx / tTotal, vY, dz / tTotal), tTotal
end

function PathAgent:_stepTransition(dt: number, pos: Vector3, wpIdx: number, wp: Waypoint): boolean
	local tr = self._transition
	if not tr then
		local meta = wp.Metadata
		local wps = self._currentPath and self._currentPath.Waypoints
		local prevWp = wps and wps[wpIdx - 1]
		local launchPos = (meta and meta.LaunchPosition) or (prevWp and prevWp.Position) or pos
		local landPos = (meta and meta.LandingPosition) or wp.Position
		local launchVel = meta and meta.LaunchVelocity
		local flightTime = (meta and meta.FlightTime) or 0.55
		if wp.Action == "Jump" and not launchVel then
			launchVel, flightTime = self:_computeBallisticFallback(launchPos, landPos)
		end
		tr = {
			Kind = wp.Action :: string,
			Phase = "Approach",
			LaunchPos = launchPos,
			LandPos = landPos,
			LaunchVel = launchVel,
			FlightTime = flightTime,
			Elapsed = 0,
			StartY = pos.Y,
			BestApproachDist = math.huge,
		}
		self._transition = tr
		self._stuckTimer = 0
		self._lastCheckPos = pos
	end

	tr.Elapsed += dt
	local landPos: Vector3 = tr.LandPos
	local launchPos: Vector3 = tr.LaunchPos
	local flatToLaunch = Vector3.new(launchPos.X - pos.X, 0, launchPos.Z - pos.Z).Magnitude
	local flatToLand = Vector3.new(landPos.X - pos.X, 0, landPos.Z - pos.Z).Magnitude
	local isGrounded = if self.Mover.IsGrounded then self.Mover.IsGrounded() else true

	if tr.Kind == "Jump" then
		if tr.Phase == "Approach" then
			-- Walk precisely onto the launch lip before leaping!
			if flatToLaunch <= 1.65 or tr.Elapsed >= 1.35 then
				tr.Phase = "Airborne"
				tr.Elapsed = 0
				tr.StartY = pos.Y
				-- Recompute live ballistic vector from actual takeoff position for pinpoint landings.
				local g = self.NavGraph.Gravity or 196.2
				local dx = landPos.X - pos.X
				local dz = landPos.Z - pos.Z
				local dy = landPos.Y - pos.Y
				local hPeak = math.clamp(math.max(dy, 0) + 4.4, 4.6, math.max(self.NavGraph.MaxJumpHeight or 7.0, 6.5))
				local vY = math.sqrt(2 * g * hPeak)
				local tUp = vY / g
				local tDown = math.sqrt(2 * math.max(hPeak - dy, 0.35) / g)
				local tTotal = tUp + tDown
				local liveVel = Vector3.new(dx / tTotal, vY, dz / tTotal)
				tr.FlightTime = tTotal
				if self.Mover.LaunchBallistic then
					self.Mover.LaunchBallistic(liveVel)
				else
					self.Mover.Jump()
					self.Mover.MoveTo(landPos)
				end
			else
				self.Mover.MoveTo(Vector3.new(launchPos.X, pos.Y, launchPos.Z))
			end
			return true
		else
			-- Airborne steering & landing check (suppresses Stuck / LookaheadBlocked!)
			local remT = math.max(tr.FlightTime - tr.Elapsed, 0.12)
			local toLand = Vector3.new(landPos.X - pos.X, 0, landPos.Z - pos.Z)
			local desiredSpeed = math.clamp(toLand.Magnitude / remT, 0, math.max(self.MoveSpeed * 1.4, 24))
			local desiredVel = if toLand.Magnitude > 0.1 then toLand.Unit * desiredSpeed else Vector3.zero

			if self.Mover.SteerAirborne then
				self.Mover.SteerAirborne(landPos, desiredVel)
			else
				self.Mover.MoveTo(landPos)
			end

			local landed = (flatToLand <= 2.8 and math.abs(pos.Y - landPos.Y) <= 4.2 and (tr.Elapsed >= math.min(0.22, tr.FlightTime * 0.45) or isGrounded))
			if landed then
				self._transition = nil
				self._stuckTimer = 0
				self._lastCheckPos = pos
				self.WaypointReached:Fire(wpIdx, wp)
				self._waypointIndex = wpIdx + 1
				return true
			end

			-- Missed-jump recovery: replan cleanly if fallen below takeoff/landing or timed out
			local fallenBelow = isGrounded and tr.Elapsed > 0.4 and pos.Y < math.min(tr.StartY, landPos.Y) - 4.0
			if fallenBelow or tr.Elapsed > tr.FlightTime + 1.1 then
				self._transition = nil
				self._stuckTimer = 0
				if self.AutoReplan and self._goal and not self._pendingHandle then
					self.PathBlocked:Fire("MissedJump")
					self:_computePath(self._goal, self._queryOptions)
				end
			end
			return true
		end
	elseif tr.Kind == "Drop" then
		if tr.Phase == "Approach" then
			-- Walk straight off the ledge toward the landing XZ.
			local stepTarget = Vector3.new(landPos.X, pos.Y, landPos.Z)
			self.Mover.MoveTo(stepTarget)
			if pos.Y < tr.StartY - 1.2 or (not isGrounded) or flatToLaunch <= 1.2 or tr.Elapsed >= 1.2 then
				if pos.Y < tr.StartY - 1.2 or (not isGrounded) then
					tr.Phase = "Airborne"
					tr.Elapsed = 0
				end
			end
			-- If already cleanly at landing height/pos (e.g., mock mover teleported/stepped)
			if flatToLand <= 3.0 and math.abs(pos.Y - landPos.Y) <= 3.8 then
				self._transition = nil
				self._stuckTimer = 0
				self._lastCheckPos = pos
				self.WaypointReached:Fire(wpIdx, wp)
				self._waypointIndex = wpIdx + 1
			elseif tr.Elapsed >= 2.2 then
				self._transition = nil
				if self.AutoReplan and self._goal and not self._pendingHandle then
					self.PathBlocked:Fire("MissedDrop")
					self:_computePath(self._goal, self._queryOptions)
				end
			end
			return true
		else
			-- Airborne descent steering toward landing XZ
			local toLand = Vector3.new(landPos.X - pos.X, 0, landPos.Z - pos.Z)
			local desiredVel = if toLand.Magnitude > 0.25 then toLand.Unit * math.min(toLand.Magnitude * 4, self.MoveSpeed) else Vector3.zero
			if self.Mover.SteerAirborne then
				self.Mover.SteerAirborne(landPos, desiredVel)
			else
				self.Mover.MoveTo(landPos)
			end
			if flatToLand <= 3.2 and math.abs(pos.Y - landPos.Y) <= 4.0 and isGrounded then
				self._transition = nil
				self._stuckTimer = 0
				self._lastCheckPos = pos
				self.WaypointReached:Fire(wpIdx, wp)
				self._waypointIndex = wpIdx + 1
				return true
			elseif tr.Elapsed > 2.8 then
				self._transition = nil
				if self.AutoReplan and self._goal and not self._pendingHandle then
					self.PathBlocked:Fire("MissedDrop")
					self:_computePath(self._goal, self._queryOptions)
				end
			end
			return true
		end
	end

	return false
end

function PathAgent:Step(dt: number)
	if self._destroyed or self._paused or self._mode == "Idle" then
		return
	end

	local pos = self.Mover.GetPosition()
	local vel = self.Mover.GetVelocity()
	-- Lock-on facing update (runs every tick even while strafing, backpedaling, or jumping!)
	if self._faceTarget ~= nil and self.Mover.SetFaceDirection then
		local fPos = self:_resolvePointTarget(self._faceTarget)
		if fPos then
			self.Mover.SetFaceDirection(Vector3.new(fPos.X - pos.X, 0, fPos.Z - pos.Z))
		end
	end
	if self.LocalAvoidance then
		local r = if self.Profile then self.Profile.Radius else self.NavGraph.AgentRadius
		self.LocalAvoidance:UpdateAgentState(self.Id, pos, vel, r)
	end

	-- FlowField crowd mode
	if self._mode == "FlowField" then
		local ff = self._flowField
		if not ff then
			self._mode = "Idle"
			return
		end
		local dir, action, remCost = ff:Sample(pos)
		if remCost < self.GoalReachRadius or dir.Magnitude < 1e-3 then
			self.Mover.Stop()
			if remCost <= self.GoalReachRadius then
				self._mode = "Idle"
				self.GoalReached:Fire(pos)
			end
			return
		end
		local prefVel = Vector3.new(dir.X, 0, dir.Z)
		if prefVel.Magnitude > 1e-4 then
			prefVel = prefVel.Unit * self.MoveSpeed
		end
		local safeVel = if self.LocalAvoidance
			then self.LocalAvoidance:ComputeSafeVelocity(self.Id, prefVel)
			else prefVel
		if action == "Jump" then
			self.Mover.Jump()
		end
		local lookAhead = if safeVel.Magnitude > 0.2 then safeVel.Unit * 4.5 else dir * 4.5
		self.Mover.MoveTo(pos + lookAhead)
		return
	end

	-- FollowTarget hysteretic replanning (continues pursuing even stationary distant targets!)
	if self._mode == "FollowTarget" then
		self._followCheckTimer += dt
		if self._followCheckTimer >= 0.25 then
			self._followCheckTimer = 0
			local tPos = self:_resolveTargetPos()
			if tPos then
				local distToT = (tPos - pos).Magnitude
				local needsPlan = (not self._currentPath and distToT > self.GoalReachRadius)
					or not self._followLastGoal
					or (tPos - self._followLastGoal).Magnitude >= self.RepathDistance
				if needsPlan then
					self._goal = tPos
					self._followLastGoal = tPos
					self:_computePath(tPos, self._queryOptions)
				end
			end
		end
	end

	-- Seamless horizon advancement for universal whole-map streaming pursuit
	if self.NavGraph.Streaming and self._goal and self._horizonGoal and not self._transition and not self._pendingHandle then
		local distFinal = (Vector3.new(self._goal.X - pos.X, 0, self._goal.Z - pos.Z)).Magnitude
		local horizonGap = (Vector3.new(self._horizonGoal.X - self._goal.X, 0, self._horizonGoal.Z - self._goal.Z)).Magnitude
		local distHorizon = (Vector3.new(self._horizonGoal.X - pos.X, 0, self._horizonGoal.Z - pos.Z)).Magnitude
		if distFinal > self.GoalReachRadius and horizonGap > 6 and distHorizon <= math.max(self.StreamHorizon * 0.35, 36) then
			self:_computePath(self._goal, self._queryOptions)
			return
		end
	end

	if self._waitingForLink then
		return
	end

	-- Watch NavGraph version changes for live dynamic replanning (skip mid-jump/drop!)
	if self.AutoReplan and not self._transition and self._goal and self.NavGraph.Version ~= self._graphVersionAtPlan and not self._pendingHandle then
		self.PathBlocked:Fire("GraphUpdated")
		self:_computePath(self._goal, self._queryOptions)
		return
	end

	local path = self._currentPath
	if not path or #path.Waypoints == 0 then
		return
	end

	local wps = path.Waypoints
	local idx = self._waypointIndex
	if idx > #wps then
		local finalGoal = self._goal or wps[#wps].Position
		if self.NavGraph.Streaming and self._goal and (Vector3.new(self._goal.X - pos.X, 0, self._goal.Z - pos.Z)).Magnitude > self.GoalReachRadius + 2.0 then
			if self._horizonGoal and (Vector3.new(self._horizonGoal.X - pos.X, 0, self._horizonGoal.Z - pos.Z)).Magnitude <= 12 then
				self._streamDetourBoost = math.min(self._streamDetourBoost + 24, 72)
			end
			self:_computePath(self._goal, self._queryOptions)
			return
		end
		if self._mode == "Path" then
			self._mode = "Idle"
		end
		self._currentPath = nil
		self._transition = nil
		self._streamDetourBoost = 0
		self.Mover.Stop()
		self.GoalReached:Fire(finalGoal)
		return
	end

	local wp: Waypoint = wps[idx]

	-- Dedicated physics-aware Jump / Drop transition state machine
	if wp.Action == "Jump" or wp.Action == "Drop" then
		self:_stepTransition(dt, pos, idx, wp)
		if self._waypointIndex > #wps then
			local finalGoal = self._goal or wp.Position
			if self._mode == "Path" then
				self._mode = "Idle"
			end
			self._currentPath = nil
			self._transition = nil
			self.Mover.Stop()
			self.GoalReached:Fire(finalGoal)
		end
		return
	end

	-- Lookahead obstruction check (only during Walk)
	if self.AutoReplan then
		self._lookaheadTimer += dt
		if self._lookaheadTimer >= self.LookaheadCheckInterval then
			self._lookaheadTimer = 0
			if self:_checkLookaheadBlocked() and self._goal and not self._pendingHandle then
				self.PathBlocked:Fire("Obstructed")
				self:_computePath(self._goal, self._queryOptions)
				return
			end
		end
	end

	-- Stuck detection (only during Walk)
	self._stuckTimer += dt
	if self._stuckTimer >= self.StuckTimeout then
		local moved = (pos - self._lastCheckPos).Magnitude
		self._stuckTimer = 0
		self._lastCheckPos = pos
		if moved < self.StuckDistanceThreshold then
			self.Stuck:Fire(pos, idx)
			if self.NavGraph.Streaming then
				self._streamDetourBoost = math.min(self._streamDetourBoost + 24, 72)
			end
			if self.AutoReplan and self._goal and not self._pendingHandle then
				self:_computePath(self._goal, self._queryOptions)
			end
			return
		end
	end

	local wpPos = wp.Position

	-- Handle Off-Mesh Link transition cleanly
	if wp.Action == "Link" then
		self._waitingForLink = true
		local finished = false
		local function finishFn()
			if finished or self._destroyed then
				return
			end
			finished = true
			self._waitingForLink = false
			self._waypointIndex = idx + 1
			self.WaypointReached:Fire(idx, wp)
		end

		if self.ManualLinkHandling then
			self.OffMeshLinkReached:Fire(wp, finishFn)
			return
		else
			self.OffMeshLinkReached:Fire(wp, finishFn)
			self.Mover.Teleport(wpPos)
			finishFn()
			return
		end
	end

	-- Check waypoint arrival (scalar math, tight vertical tolerance & tighter radius before Jump/Drop!)
	local dx = wpPos.X - pos.X
	local dz = wpPos.Z - pos.Z
	local flatDist = math.sqrt(dx * dx + dz * dz)
	local dy = math.abs(wpPos.Y - pos.Y)
	local nextWp = wps[idx + 1]
	local approachingTransition = nextWp ~= nil and (nextWp.Action == "Jump" or nextWp.Action == "Drop")
	local reachR = if idx == #wps
		then self.GoalReachRadius
		elseif approachingTransition
		then 1.8
		else self.WaypointReachRadius
	if flatDist <= reachR and dy <= self.VerticalReachTolerance then
		self.WaypointReached:Fire(idx, wp)
		self._streamDetourBoost = 0
		self._waypointIndex = idx + 1
		if self._waypointIndex > #wps then
			local finalGoal = self._goal or wpPos
			if self.NavGraph.Streaming and self._goal and (Vector3.new(self._goal.X - pos.X, 0, self._goal.Z - pos.Z)).Magnitude > self.GoalReachRadius + 2.0 then
				self:_computePath(self._goal, self._queryOptions)
				return
			end
			if self._mode == "Path" then
				self._mode = "Idle"
			end
			self._currentPath = nil
			self.Mover.Stop()
			self.GoalReached:Fire(finalGoal)
			return
		end
		wp = wps[self._waypointIndex]
		if wp.Action == "Jump" or wp.Action == "Drop" then
			self:_stepTransition(dt, pos, self._waypointIndex, wp)
			return
		end
		wpPos = wp.Position
		dx = wpPos.X - pos.X
		dz = wpPos.Z - pos.Z
		flatDist = math.sqrt(dx * dx + dz * dz)
	end

	-- Steering with optional LocalAvoidance (disabled when approaching a jump/drop lip!)
	local moveTarget = wpPos
	if self.LocalAvoidance and not approachingTransition and wp.Action == "Walk" and flatDist > 0.2 then
		local inv = 1 / flatDist
		local prefVel = Vector3.new(dx * inv * self.MoveSpeed, 0, dz * inv * self.MoveSpeed)
		local safeVel = self.LocalAvoidance:ComputeSafeVelocity(self.Id, prefVel)
		local sMag = safeVel.Magnitude
		if sMag > 0.2 then
			local stepLen = math.min(flatDist, math.max(sMag * 0.5, 3.0))
			local scale = stepLen / sMag
			moveTarget = Vector3.new(pos.X + safeVel.X * scale, wpPos.Y, pos.Z + safeVel.Z * scale)
		end
	end

	self.Mover.MoveTo(moveTarget)
end

function PathAgent:Pause()
	self._paused = true
	self.Mover.Stop()
end

function PathAgent:Resume()
	self._paused = false
	self._stuckTimer = 0
	self._lastCheckPos = self.Mover.GetPosition()
end

function PathAgent:Cancel()
	self:_cancelPendingRequest()
	self._mode = "Idle"
	self._waitingForLink = false
	self._transition = nil
	self._currentPath = nil
	self._goal = nil
	self._horizonGoal = nil
	self._streamDetourBoost = 0
	self._followTarget = nil
	self._flowField = nil
	self.Mover.Stop()
end

function PathAgent:GetState()
	return {
		Mode = self._mode,
		Paused = self._paused,
		WaypointIndex = self._waypointIndex,
		Goal = self._goal,
		HasPath = self._currentPath ~= nil,
		WaitingForLink = self._waitingForLink,
	}
end

function PathAgent:Destroy()
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._faceTarget = nil
	if self.Mover.SetFaceDirection then
		self.Mover.SetFaceDirection(nil)
	end
	self:Cancel()
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
	if self.LocalAvoidance then
		self.LocalAvoidance:UnregisterAgent(self.Id)
	end
	self.WaypointReached:Destroy()
	self.PathBlocked:Destroy()
	self.PathRecomputed:Destroy()
	self.GoalReached:Destroy()
	self.Failed:Destroy()
	self.OffMeshLinkReached:Destroy()
	self.Stuck:Destroy()
end

return PathAgent

