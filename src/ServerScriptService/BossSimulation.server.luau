--!strict
--[[
	BossSimulation (Next-Gen Boss PvP Testbed)
	Centered at Workspace.BossArena (0, 0, -88), 144x144 interior, Walls H=36, Pillars H=28:
	  - Difficulty presets: Normal, Hard (default), Nightmare, Apex
	  - Stricter capsule hitbox: AGENT_RADIUS = 1.2 (hit when margin < 1.2)
	  - 8 Boss skills + chained/overlapping hazards:
	      1) CleaveSwing (frontal OBB, chained after TitanCharge on Hard+)
	      2) MeteorBarrage (predicted center + ring + persistent LavaPools on Hard+)
	      3) CrossBeam (giant rotated X-beam OBBs, aimed on Nightmare/Apex)
	      4) RingShockwave (hollow donut Ring AOE — escape inward OR outward!)
	      5) SweepingBeam (continuous rotating laser beam around Boss)
	      6) TitanCharge (locked corridor charge + endpoint slam -> chains CleaveSwing!)
	      7) StarburstVolley (6 radiating laser spokes)
	      8) SolarNova (raid wipe — hide inside CoverPillar1..4 shadow cones!)
	      + ComboMeteor (concurrent overlapping follow-up meteors on Hard+)
	  - Pure standard WalkSpeed 16 (ZERO dashes!) + Space-Time A* + RefineSafePosition
	  - Play-as-the-Boss mode (keys 1-8) + Automated Multi-Tier Endurance Stress Test
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local PhysicsService = game:GetService("PhysicsService")

local CHAR_GROUP = "BossPvPChars"
pcall(function()
	PhysicsService:RegisterCollisionGroup(CHAR_GROUP)
end)
PhysicsService:CollisionGroupSetCollidable(CHAR_GROUP, CHAR_GROUP, false)

local AP = require(ReplicatedStorage:WaitForChild("AdvancedPathfinding"))

local remotes = ReplicatedStorage:WaitForChild("PathfindingSimRemotes")
local bossAction = remotes:WaitForChild("BossAction") :: RemoteEvent
local bossState = remotes:WaitForChild("BossState") :: RemoteEvent
local bossReport = remotes:WaitForChild("BossReport") :: RemoteEvent

local arena = workspace:WaitForChild("BossArena")
local markers = arena:WaitForChild("Markers")
local bossSpawn = (markers:WaitForChild("BossSpawn") :: BasePart).Position
local playerSpawn = (markers:WaitForChild("PlayerSpawn") :: BasePart).Position
local specPos = (markers:WaitForChild("BossSpectator") :: BasePart).Position

local coverPillars: { BasePart } = {}
for i = 1, 4 do
	local p = arena:FindFirstChild("CoverPillar" .. tostring(i))
	if p and p:IsA("BasePart") then
		table.insert(coverPillars, p)
	end
end

local entityFolder = workspace:FindFirstChild("BossSimEntities")
if entityFolder then entityFolder:Destroy() end
entityFolder = Instance.new("Folder")
entityFolder.Name = "BossSimEntities"
entityFolder.Parent = workspace

local telegraphFolder = workspace:FindFirstChild("__BossTelegraphs")
if telegraphFolder then telegraphFolder:Destroy() end
telegraphFolder = Instance.new("Folder")
telegraphFolder.Name = "__BossTelegraphs"
telegraphFolder.Parent = workspace

local visualizer = AP.CreateVisualizer({ Enabled = true, FolderName = "__BossDebug" })

local ARENA_CENTER = Vector3.new(0, 0, -88)
local ARENA_CLAMP_X = 64
local ARENA_CLAMP_Z_MIN = -152
local ARENA_CLAMP_Z_MAX = -24
local EVADER_SPEED = 16
local AGENT_RADIUS = 1.2
local NEAR_MISS_BUFFER = 2.2

local SKILL_ORDER = {
	"CleaveSwing",
	"MeteorBarrage",
	"CrossBeam",
	"RingShockwave",
	"SweepingBeam",
	"TitanCharge",
	"StarburstVolley",
	"SolarNova",
	"ComboMeteor",
	"LavaPool",
}

-- Bake NavGraph over expanded centered BossArena (Y max=9 strictly below walls/pillars)
local bossGraph = AP.CreateNavGraph({
	BoundsMin = Vector3.new(-70, -2, -158),
	BoundsMax = Vector3.new(70, 9, -18),
	CellSize = 4,
	ChunkSize = 10,
	AgentRadius = 1.4,
	AgentHeight = 5,
	StepHeight = 2.2,
	MaxSlopeAngle = 45,
	MaxJumpDistance = 14,
	MaxJumpHeight = 7.0,
	MaxDropHeight = 14,
	MoveSpeed = EVADER_SPEED,
	IgnoreInstances = { markers, entityFolder, telegraphFolder, visualizer.Folder },
	BakeYieldInterval = 0,
})
local bakeMs = bossGraph:Bake(false)
print(string.format("[BossSimulation] Baked expanded BossArena (144x144, H=36) in %.1fms | Nodes=%d Edges=%d", bakeMs, bossGraph:GetStats().NodeCount, bossGraph:GetStats().EdgeCount))

local DIFFICULTIES = {
	Normal = { BossSpeed = 11.5, TelegraphScale = 1.15, CastCooldown = 0.95, MeteorCount = 4, BodyRadius = 10.5, ComboChance = 0.0, LavaCount = 0, SweepDegPerSec = 32 },
	Hard = { BossSpeed = 12.8, TelegraphScale = 0.98, CastCooldown = 0.65, MeteorCount = 5, BodyRadius = 11.0, ComboChance = 0.30, LavaCount = 2, SweepDegPerSec = 38 },
	Nightmare = { BossSpeed = 14.0, TelegraphScale = 0.86, CastCooldown = 0.45, MeteorCount = 6, BodyRadius = 11.5, ComboChance = 0.60, LavaCount = 3, SweepDegPerSec = 42 },
	Apex = { BossSpeed = 15.0, TelegraphScale = 0.78, CastCooldown = 0.30, MeteorCount = 7, BodyRadius = 12.0, ComboChance = 0.85, LavaCount = 3, SweepDegPerSec = 46 },
}
local DIFF_ORDER = { "Normal", "Hard", "Nightmare", "Apex" }
local difficultyName = "Hard"
local debugEnabled = true

local threatMap = AP.CreateThreatMap()
local threatCostFn = threatMap:MakeDynamicCostFn(0.75, 1800)

-- Live run state & telemetry flight recorder
local isRunning = false
local isStressTesting = false
local playAsBossPlayer: Player? = nil
local bossCrown: BasePart? = nil
local playerCastClock = 0
local playerCastingSkill = false
local sessionId = 0
local runStartTime = 0
local casts = 0
local dodged = 0
local hits = 0
local nearMisses = 0
local lastSkillName = "Idle"
local minBossDist = math.huge
local worstMargin = math.huge
local maxEvaderY = 0
local replanCount = 0
local totalReplanMs = 0
local maxReplanMs = 0
local replanSamples: { number } = {}
local faceErrSamples = 0
local faceErrSum = 0
local faceErrMax = 0
local skillStats: { [string]: { Casts: number, Dodged: number, Hits: number, NearMisses: number } } = {}
local incidents: { string } = {}

local bossRig: Model? = nil
local evaderRig: Model? = nil
local bossAgent: any = nil
local evaderAgent: any = nil
local evaderLabel: TextLabel? = nil
local bossLabel: TextLabel? = nil
local brainConn: RBXScriptConnection? = nil
local evaderCurrentPath: any = nil
local evaderGoalPos: Vector3? = nil
local lastEvaderPlanClock = 0

local function resetTelemetry()
	casts = 0
	dodged = 0
	hits = 0
	nearMisses = 0
	minBossDist = math.huge
	worstMargin = math.huge
	maxEvaderY = 0
	replanCount = 0
	totalReplanMs = 0
	maxReplanMs = 0
	table.clear(replanSamples)
	faceErrSamples = 0
	faceErrSum = 0
	faceErrMax = 0
	table.clear(skillStats)
	table.clear(incidents)
	for _, sName in ipairs(SKILL_ORDER) do
		skillStats[sName] = { Casts = 0, Dodged = 0, Hits = 0, NearMisses = 0 }
	end
end
resetTelemetry()

local function getAvgFacingErr(): number
	return if faceErrSamples > 0 then faceErrSum / faceErrSamples else 0
end

local function computePercentiles(samples: { number }): (number, number, number)
	local n = #samples
	if n == 0 then return 0, 0, 0 end
	local sorted = table.clone(samples)
	table.sort(sorted)
	local function pick(p: number): number
		local idx = math.clamp(math.ceil(n * p), 1, n)
		return sorted[idx]
	end
	return pick(0.50), pick(0.95), pick(0.99)
end

local function listActiveThreats(): string
	local names: { string } = {}
	for id in pairs(threatMap.Threats) do
		table.insert(names, id)
	end
	table.sort(names)
	return "[" .. table.concat(names, ", ") .. "]"
end

local function computeFacingErrorDeg(): number
	if not bossRig or not evaderRig then return 0 end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return 0 end
	local toBoss = Vector3.new(bHrp.Position.X - eHrp.Position.X, 0, bHrp.Position.Z - eHrp.Position.Z)
	if toBoss.Magnitude < 0.1 then return 0 end
	local fwd = Vector3.new(eHrp.CFrame.LookVector.X, 0, eHrp.CFrame.LookVector.Z)
	if fwd.Magnitude < 0.1 then return 0 end
	local dot = math.clamp(fwd.Unit:Dot(toBoss.Unit), -1, 1)
	return math.deg(math.acos(dot))
end

local function diagnoseEvent(ePos: Vector3, bDist: number, clearance: number, activeCount: number, isHit: boolean, timeLeftHint: number?): string
	if clearance <= 3.0 then
		return "WallTrapped"
	elseif activeCount >= 5 and bDist < 20 then
		return "OverlapPinch"
	elseif isHit and timeLeftHint ~= nil and timeLeftHint < 0.0 then
		return "InfeasibleTime"
	elseif bDist < 14 then
		return "TooCloseToBoss"
	elseif isHit then
		return "LateReactionOrSpeed"
	else
		return "TightDodge"
	end
end

local function buildBugReport(): string
	local duration = if isRunning then (os.clock() - runStartTime) else (arena:GetAttribute("LastRunDuration") or 0)
	local dodgeRate = if casts > 0 then (dodged / casts) * 100 else 100
	local avgReplan = if replanCount > 0 then totalReplanMs / replanCount else 0
	local p50, p95, p99 = computePercentiles(replanSamples)
	local avgFaceErr = getAvgFacingErr()

	local lines: { string } = {
		"## Boss PvP Simulation Bug Report",
		string.format("- **Arena:** `144x144` (Walls `H=36`, Pillars `H=28`) | **Difficulty:** `%s` | **Duration:** `%.1fs` | **Mode:** `%s`", difficultyName, duration, if playAsBossPlayer then "PlayAsBoss" elseif isStressTesting then "StressTest" else "AutoPvP"),
		string.format("- **Score:** `%d/%d` dodged (`%.1f%%`) | **Hits (margin<%.1f):** `%d` | **Near-Misses (<%.1f):** `%d` | **Speed:** `%d st/s (No Dash)`", dodged, casts, dodgeRate, AGENT_RADIUS, hits, AGENT_RADIUS + NEAR_MISS_BUFFER, nearMisses, EVADER_SPEED),
		string.format("- **Worst Margin:** `%.2f st` | **Facing Error:** avg `%.1f°` | max `%.1f°`", if worstMargin < math.huge then worstMargin else 0, avgFaceErr, faceErrMax),
		string.format("- **Min Boss Dist:** `%.1f st` | **Max Evader Y:** `%.1f st` | **Replans:** `%d` (avg `%.2f ms`, p50 `%.2f`, p95 `%.2f`, p99 `%.2f`, max `%.2f ms`)", if minBossDist < math.huge then minBossDist else 0, maxEvaderY, replanCount, avgReplan, p50, p95, p99, maxReplanMs),
		"",
		"### Per-Skill Breakdown",
		"| Skill | Casts | Dodged | Hits | Near-Miss |",
		"| :--- | ---: | ---: | ---: | ---: |",
	}

	for _, sName in ipairs(SKILL_ORDER) do
		local st = skillStats[sName]
		if st then
			table.insert(lines, string.format("| `%s` | %d | %d | %d | %d |", sName, st.Casts, st.Dodged, st.Hits, st.NearMisses))
		end
	end

	table.insert(lines, "")
	table.insert(lines, "### Incidents (Hits & Near-Misses)")
	if #incidents == 0 then
		table.insert(lines, "- None! Zero hits and zero near-misses recorded.")
	else
		local startIdx = math.max(1, #incidents - 24)
		for i = startIdx, #incidents do
			table.insert(lines, "- " .. incidents[i])
		end
	end

	return table.concat(lines, "\n")
end

local function publishReport(fireClients: boolean?)
	local report = buildBugReport()
	arena:SetAttribute("LastBugReport", report)
	if fireClients then
		bossReport:FireAllClients(report)
	end
	return report
end

local function syncAttributes()
	arena:SetAttribute("BossRunning", isRunning)
	arena:SetAttribute("BossCasts", casts)
	arena:SetAttribute("AttacksDodged", dodged)
	arena:SetAttribute("HitsTaken", hits)
	arena:SetAttribute("Difficulty", difficultyName)
	arena:SetAttribute("PlayAsBoss", playAsBossPlayer ~= nil)
	arena:SetAttribute("StressTesting", isStressTesting)
	arena:SetAttribute("AvgFacingErrorDeg", math.floor(getAvgFacingErr() * 10 + 0.5) / 10)
	if evaderLabel then
		evaderLabel.Text = string.format("Evader AI | Dodged: %d/%d | Hits: %d", dodged, casts, hits)
	end
	if bossLabel then
		bossLabel.Text = string.format("Titan Boss [%s] | %s", difficultyName, lastSkillName)
	end
end

local function broadcastState(target: Player?)
	local payload = {
		Running = isRunning,
		Difficulty = difficultyName,
		DebugEnabled = debugEnabled,
		PlayAsBoss = playAsBossPlayer ~= nil,
		StressTesting = isStressTesting,
		Casts = casts,
		Dodged = dodged,
		Hits = hits,
		NearMisses = nearMisses,
		LastSkill = lastSkillName,
		AvgFacingErrorDeg = math.floor(getAvgFacingErr() * 10 + 0.5) / 10,
	}
	if target then
		bossState:FireClient(target, payload)
	else
		bossState:FireAllClients(payload)
	end
end

local function addLimb(model: Model, hrp: Part, name: string, size: Vector3, offset: CFrame, color: Color3, shape: Enum.PartType?, material: Enum.Material?)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = hrp.CFrame * offset
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	if shape then p.Shape = shape end
	p.Parent = model
	local w = Instance.new("WeldConstraint")
	w.Part0 = hrp
	w.Part1 = p
	w.Parent = hrp
	return p
end

local function createBossRig(pos: Vector3): (Model, TextLabel)
	local s = 1.85
	local diff = DIFFICULTIES[difficultyName]
	local m = Instance.new("Model")
	m.Name = "Titan Boss"

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2.2 * s, 2.2 * s, 1.4 * s)
	hrp.Position = pos + Vector3.new(0, 3.8 * s, 0)
	hrp.Color = Color3.fromRGB(36, 20, 26)
	hrp.Material = Enum.Material.Metal
	hrp.CollisionGroup = CHAR_GROUP
	hrp.Parent = m

	local head = addLimb(m, hrp, "Head", Vector3.new(1.3 * s, 1.3 * s, 1.3 * s), CFrame.new(0, 1.75 * s, 0), Color3.fromRGB(24, 16, 20), Enum.PartType.Block, Enum.Material.Metal)
	addLimb(m, hrp, "Visor", Vector3.new(1.0 * s, 0.32 * s, 0.25 * s), CFrame.new(0, 1.78 * s, -0.62 * s), Color3.fromRGB(255, 45, 45), Enum.PartType.Block, Enum.Material.Neon)
	addLimb(m, hrp, "LeftArm", Vector3.new(0.75 * s, 1.9 * s, 0.75 * s), CFrame.new(-1.5 * s, 0.05 * s, 0), Color3.fromRGB(120, 22, 30))
	addLimb(m, hrp, "RightArm", Vector3.new(0.75 * s, 1.9 * s, 0.75 * s), CFrame.new(1.5 * s, 0.05 * s, 0), Color3.fromRGB(120, 22, 30))
	addLimb(m, hrp, "Greatsword", Vector3.new(0.35 * s, 4.2 * s, 0.85 * s), CFrame.new(1.8 * s, -0.4 * s, -1.6 * s) * CFrame.Angles(math.rad(-75), 0, 0), Color3.fromRGB(255, 65, 45), Enum.PartType.Block, Enum.Material.Neon)
	addLimb(m, hrp, "LeftLeg", Vector3.new(0.85 * s, 1.8 * s, 0.85 * s), CFrame.new(-0.55 * s, -1.9 * s, 0), Color3.fromRGB(24, 24, 32))
	addLimb(m, hrp, "RightLeg", Vector3.new(0.85 * s, 1.8 * s, 0.85 * s), CFrame.new(0.55 * s, -1.9 * s, 0), Color3.fromRGB(24, 24, 32))

	local hum = Instance.new("Humanoid")
	hum.UseJumpPower = true
	hum.WalkSpeed = diff.BossSpeed
	hum.JumpPower = 58
	hum.HipHeight = 1.9 * s
	hum.Parent = m

	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(0, 230, 0, 34)
	bb.StudsOffset = Vector3.new(0, 3.2 * s, 0)
	bb.AlwaysOnTop = true
	bb.Parent = head

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundTransparency = 0.25
	lbl.BackgroundColor3 = Color3.fromRGB(35, 12, 16)
	lbl.TextColor3 = Color3.fromRGB(255, 95, 95)
	lbl.TextScaled = true
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = "Titan Boss"
	lbl.Parent = bb

	m.PrimaryPart = hrp
	m.Parent = entityFolder
	hrp:SetNetworkOwner(nil)
	return m, lbl
end

local function createEvaderRig(pos: Vector3): (Model, TextLabel)
	local m = Instance.new("Model")
	m.Name = "Evader AI"

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(1.8, 2.0, 1.3)
	hrp.Position = pos + Vector3.new(0, 3.0, 0)
	hrp.Color = Color3.fromRGB(34, 211, 238)
	hrp.Material = Enum.Material.SmoothPlastic
	hrp.CollisionGroup = CHAR_GROUP
	hrp.Parent = m

	local head = addLimb(m, hrp, "Head", Vector3.new(1.25, 1.25, 1.25), CFrame.new(0, 1.65, 0), Color3.fromRGB(240, 224, 195), Enum.PartType.Ball)
	addLimb(m, hrp, "HeroVisor", Vector3.new(0.95, 0.25, 0.22), CFrame.new(0, 1.68, -0.58), Color3.fromRGB(16, 255, 190), Enum.PartType.Block, Enum.Material.Neon)
	addLimb(m, hrp, "LeftArm", Vector3.new(0.65, 1.7, 0.65), CFrame.new(-1.25, 0.05, 0), Color3.fromRGB(165, 243, 252))
	addLimb(m, hrp, "RightArm", Vector3.new(0.65, 1.7, 0.65), CFrame.new(1.25, 0.05, 0), Color3.fromRGB(165, 243, 252))
	addLimb(m, hrp, "LeftLeg", Vector3.new(0.75, 1.6, 0.75), CFrame.new(-0.48, -1.75, 0), Color3.fromRGB(30, 41, 59))
	addLimb(m, hrp, "RightLeg", Vector3.new(0.75, 1.6, 0.75), CFrame.new(0.48, -1.75, 0), Color3.fromRGB(30, 41, 59))

	local hum = Instance.new("Humanoid")
	hum.UseJumpPower = true
	hum.WalkSpeed = EVADER_SPEED
	hum.JumpPower = 62
	hum.HipHeight = 1.6
	hum.Parent = m

	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(0, 240, 0, 32)
	bb.StudsOffset = Vector3.new(0, 3.1, 0)
	bb.AlwaysOnTop = true
	bb.Parent = head

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundTransparency = 0.25
	lbl.BackgroundColor3 = Color3.fromRGB(12, 24, 34)
	lbl.TextColor3 = Color3.fromRGB(103, 232, 249)
	lbl.TextScaled = true
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = "Evader AI | Dodged: 0/0 | Hits: 0"
	lbl.Parent = bb

	m.PrimaryPart = hrp
	m.Parent = entityFolder
	hrp:SetNetworkOwner(nil)
	return m, lbl
end

local function makeCircleVisual(pos: Vector3, radius: number, color: Color3, transparency: number): Part
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Cylinder
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Size = Vector3.new(0.25, radius * 2, radius * 2)
	p.CFrame = CFrame.new(pos.X, 0.16, pos.Z) * CFrame.Angles(0, 0, math.rad(90))
	p.Color = color
	p.Material = Enum.Material.Neon
	p.Transparency = transparency
	p.Parent = telegraphFolder
	return p
end

local function makeBoxVisual(cf: CFrame, size: Vector3, color: Color3, transparency: number): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.Neon
	p.Transparency = transparency
	p.Parent = telegraphFolder
	return p
end

local function makeRingVisual(center: Vector3, innerR: number, outerR: number, color: Color3, transparency: number): { Part }
	local segs = 16
	local midR = (innerR + outerR) * 0.5
	local thickness = outerR - innerR
	local segLen = 2 * math.pi * midR / segs + 1.2
	local parts: { Part } = {}
	for i = 1, segs do
		local ang = (i / segs) * math.pi * 2
		local px = center.X + math.cos(ang) * midR
		local pz = center.Z + math.sin(ang) * midR
		local cf = CFrame.lookAt(Vector3.new(px, 0.18, pz), Vector3.new(center.X, 0.18, center.Z))
		table.insert(parts, makeBoxVisual(cf, Vector3.new(segLen, 0.28, thickness), color, transparency))
	end
	return parts
end

local function pathCrossesLethal(pathResult: any, startIdx: number): boolean
	if not pathResult or not pathResult.Waypoints then
		return true
	end
	local wps = pathResult.Waypoints
	for i = math.max(1, startIdx), #wps do
		if threatMap:GetLethalStatus(wps[i].Position, 0.35) then
			return true
		end
	end
	return false
end

local function shortcutSafePath(res: any, ePos: Vector3)
	local wps = res.Waypoints
	if not wps or #wps < 2 then
		return
	end
	local startInLethal, _, startLethalCost = threatMap:GetLethalStatus(ePos, 0.35)
	local alphas = { 0.2, 0.4, 0.6, 0.8, 0.95 }
	local bestK = 1

	local maxWalkK = 1
	for i = 1, #wps do
		if wps[i].Action ~= "Walk" or math.abs(wps[i].Position.Y - ePos.Y) > 1.2 then
			break
		end
		maxWalkK = i
	end

	local fromNode = bossGraph:GetNearestNode(ePos, 8)
	for k = maxWalkK, 2, -1 do
		local targetPos = wps[k].Position
		local toNode = if wps[k].NodeId then bossGraph.Nodes[wps[k].NodeId] else bossGraph:GetNearestNode(targetPos, 8)
		local losOk = fromNode ~= nil and toNode ~= nil and bossGraph:HasWalkLineOfSight(fromNode, toNode) and bossGraph:_isTorsoClear(ePos, targetPos)
		if losOk then
			local ok = true
			local exitedLethal = not startInLethal
			for _, a in ipairs(alphas) do
				local sx = ePos.X + (targetPos.X - ePos.X) * a
				local sz = ePos.Z + (targetPos.Z - ePos.Z) * a
				local _, _, sampleCost = threatMap:GetLethalStatus(Vector3.new(sx, targetPos.Y, sz), 0.4)
				if not startInLethal then
					if sampleCost > 0 then
						ok = false
						break
					end
				else
					-- Allow walking toward safety through lower/equal imminent cost; never re-enter after exiting
					if sampleCost == 0 then
						exitedLethal = true
					elseif exitedLethal or sampleCost > startLethalCost + 400 then
						ok = false
						break
					end
				end
			end
			if ok then
				bestK = k
				break
			end
		end
	end

	if bestK > 1 then
		local trimmed = {}
		for i = bestK, #wps do
			table.insert(trimmed, wps[i])
		end
		res.Waypoints = trimmed
		if res.Stats then
			res.Stats.FinalWaypointCount = #trimmed
		end
	end
end

local function triggerEvaderReplan(force: boolean?)
	if not isRunning or not evaderAgent or not evaderRig or not bossRig then
		return
	end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end

	local now = os.clock()
	if not force and (now - lastEvaderPlanClock) < 0.05 then
		return
	end
	lastEvaderPlanClock = now

	local t0 = os.clock()
	local ePos = eHrp.Position
	local bPos = bHrp.Position
	local bFwd = bHrp.CFrame.LookVector

	local safeNode = threatMap:FindSafestNode(bossGraph, ePos, bPos, bFwd, {
		MinChaserDist = 18,
		IdealMinDist = 24,
		IdealMaxDist = 46,
		ForwardConeWeight = 90,
		ClearanceWeight = 3.0,
		DistanceWeight = 0.55,
		MoveSpeed = EVADER_SPEED,
		ArenaCenter = ARENA_CENTER,
		ArenaSoftRadius = 36,
		PreferGroundY = 0,
		ElevationPenalty = 360,
		CurrentGoal = evaderGoalPos,
	})
	if not safeNode then return end

	local res = AP.FindPath(bossGraph, ePos, safeNode.Position, {
		Algorithm = "AStar",
		SmoothPath = false,
		MoveSpeed = EVADER_SPEED,
		DynamicCostFn = threatCostFn,
		AllowPartialPath = true,
	})
	if (res.Status == "Success" or res.Status == "Partial") and #res.Waypoints > 0 then
		-- Sub-cell continuous exit refinement for tight WalkSpeed=16 safe pockets
		local refinedGoal = threatMap:RefineSafePosition(bossGraph, safeNode.Position, ePos, 2.2)
		if (refinedGoal - safeNode.Position).Magnitude > 0.25 then
			local lastWp = res.Waypoints[#res.Waypoints]
			if bossGraph:_isTorsoClear(lastWp.Position, refinedGoal) and bossGraph:_isTorsoClear(refinedGoal, lastWp.Position) then
				res.Waypoints[#res.Waypoints] = {
					Position = refinedGoal,
					Action = lastWp.Action,
					NodeId = lastWp.NodeId,
				}
			end
		end
		shortcutSafePath(res, ePos)
	end
	local planMs = (os.clock() - t0) * 1000
	replanCount += 1
	totalReplanMs += planMs
	table.insert(replanSamples, planMs)
	if planMs > maxReplanMs then maxReplanMs = planMs end

	if (res.Status == "Success" or res.Status == "Partial") and #res.Waypoints > 0 then
		evaderCurrentPath = res
		evaderGoalPos = res.Waypoints[#res.Waypoints].Position
		evaderAgent:SetPath(res, evaderGoalPos)
		visualizer:DrawPath(res, "BossEvaderPath", Color3.fromRGB(52, 211, 153))
	end
end

local function flashEvaderHit()
	if not evaderRig or not evaderRig.PrimaryPart then return end
	local hrp = evaderRig.PrimaryPart
	local old = hrp.Color
	hrp.Color = Color3.fromRGB(255, 40, 40)
	task.delay(0.25, function()
		if hrp.Parent then hrp.Color = old end
	end)
end

local function recordOutcome(skillName: string, hit: boolean, margin: number)
	casts += 1
	local st = skillStats[skillName]
	if st then st.Casts += 1 end
	if margin < worstMargin then worstMargin = margin end

	local eHrp = evaderRig and evaderRig.PrimaryPart
	local bHrp = bossRig and bossRig.PrimaryPart
	local ePos = if eHrp then eHrp.Position else Vector3.zero
	local bPos = if bHrp then bHrp.Position else Vector3.zero
	local eSpeed = if eHrp then eHrp.AssemblyLinearVelocity.Magnitude else 0
	local bDist = (Vector3.new(bPos.X - ePos.X, 0, bPos.Z - ePos.Z)).Magnitude
	local nearest = bossGraph:GetNearestNode(ePos, 8)
	local clearance = if nearest then nearest.Clearance else 0
	local faceErr = computeFacingErrorDeg()
	local threatStr = listActiveThreats()
	local tSec = os.clock() - runStartTime
	local threatCount = 0
	for _ in pairs(threatMap.Threats) do threatCount += 1 end

	if hit then
		hits += 1
		if st then st.Hits += 1 end
		flashEvaderHit()
		local diag = diagnoseEvent(ePos, bDist, clearance, threatCount, true)
		table.insert(incidents, string.format(
			"`[HIT]` t=%.1fs | `%s` | Margin=`%.2fst` (<%.1f) | E=`(%.0f,%.1f,%.0f)` v=%.1f | B=`(%.0f,%.1f,%.0f)` d=%.1f | Clr=`%.1f` | FaceErr=`%.1f°` | `%s` | %s",
			tSec, skillName, margin, AGENT_RADIUS, ePos.X, ePos.Y, ePos.Z, eSpeed, bPos.X, bPos.Y, bPos.Z, bDist, clearance, faceErr, diag, threatStr
		))
	else
		dodged += 1
		if st then st.Dodged += 1 end
		if margin < AGENT_RADIUS + NEAR_MISS_BUFFER then
			nearMisses += 1
			if st then st.NearMisses += 1 end
			local diag = diagnoseEvent(ePos, bDist, clearance, threatCount, false)
			table.insert(incidents, string.format(
				"`[NEAR]` t=%.1fs | `%s` | Margin=`%.2fst` | E=`(%.0f,%.1f,%.0f)` v=%.1f | B=`(%.0f,%.1f,%.0f)` d=%.1f | Clr=`%.1f` | FaceErr=`%.1f°` | `%s` | %s",
				tSec, skillName, margin, ePos.X, ePos.Y, ePos.Z, eSpeed, bPos.X, bPos.Y, bPos.Z, bDist, clearance, faceErr, diag, threatStr
			))
		end
	end

	syncAttributes()
	broadcastState()
end

local function measureMarginForIds(pos: Vector3, ids: { string }, evalTime: number?): number
	return threatMap:MeasureMarginForIds(pos, ids, evalTime)
end

local function castCleaveSwing(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 1.05 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "CleaveSwing"
	syncAttributes()
	broadcastState()

	local boxSize = Vector3.new(18, 0.35, 16)
	local function computeSwingCF(): CFrame
		local flatDir = Vector3.new(eHrp.Position.X - bHrp.Position.X, 0, eHrp.Position.Z - bHrp.Position.Z)
		if flatDir.Magnitude < 0.1 then flatDir = bHrp.CFrame.LookVector end
		flatDir = flatDir.Unit
		local boxCenter = Vector3.new(bHrp.Position.X, 0.2, bHrp.Position.Z) + flatDir * 9.5
		return CFrame.lookAt(boxCenter, boxCenter + flatDir)
	end

	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	local boxCF = computeSwingCF()
	local vis = makeBoxVisual(boxCF, boxSize, Color3.fromRGB(255, 45, 45), 0.55)
	threatMap:AddBox("BossSwing", boxCF, boxSize, 940, 3.2, false, expiresAt)
	triggerEvaderReplan(true)

	local trackWindow = if difficultyName ~= "Normal" and not playAsBossPlayer then 0.10 else 0
	local locked = trackWindow <= 0
	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.05)
		if not locked then
			if elapsed < trackWindow then
				boxCF = computeSwingCF()
				vis.CFrame = boxCF
				threatMap:AddBox("BossSwing", boxCF, boxSize, 940, 3.2, false, expiresAt)
			else
				locked = true
				triggerEvaderReplan(true)
			end
		end
		vis.Transparency = 0.55 - math.min(elapsed / windup, 1) * 0.35
	end
	if mySession ~= sessionId then
		vis:Destroy()
		threatMap:Remove("BossSwing")
		return
	end

	vis.Color = Color3.fromRGB(255, 220, 120)
	vis.Size = Vector3.new(boxSize.X, 3.2, boxSize.Z)
	vis.Transparency = 0.2
	local margin = measureMarginForIds(eHrp.Position, { "BossSwing" })
	recordOutcome("CleaveSwing", margin < AGENT_RADIUS, margin)

	threatMap:Remove("BossSwing")
	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	task.delay(0.22, function() if vis.Parent then vis:Destroy() end end)
end

local function spawnLavaPools(mySession: number, targets: { Vector3 })
	local diff = DIFFICULTIES[difficultyName]
	local count = math.min(diff.LavaCount, #targets)
	if count <= 0 then return end
	task.spawn(function()
		local now = os.clock()
		local armAt = now + 0.40
		local duration = 4.6
		local expiresAt = now + duration
		local poolR = 5.6
		local ids: { string } = {}
		local visuals: { Part } = {}

		for i = 1, count do
			local p = targets[i]
			local id = "Lava_" .. tostring(i) .. "_" .. tostring(math.floor(now * 100))
			table.insert(ids, id)
			threatMap:AddCircle(id, Vector3.new(p.X, 0.2, p.Z), poolR, 920, 2.4, false, expiresAt, {
				StartsAt = armAt,
				Continuous = true,
			})
			local vis = makeCircleVisual(p, poolR, Color3.fromRGB(234, 88, 12), 0.62)
			vis.Material = Enum.Material.CrackedLava
			table.insert(visuals, vis)
		end
		triggerEvaderReplan(true)

		local bestMargin = math.huge
		local elapsed = 0
		while elapsed < duration and mySession == sessionId do
			elapsed += task.wait(0.20)
			if os.clock() >= armAt then
				for _, v in ipairs(visuals) do
					if v.Parent then v.Transparency = 0.28 end
				end
				local eHrp = evaderRig and evaderRig.PrimaryPart
				if eHrp then
					local m = measureMarginForIds(eHrp.Position, ids)
					if m < bestMargin then bestMargin = m end
				end
			end
		end

		for i, v in ipairs(visuals) do
			threatMap:Remove(ids[i])
			if v.Parent then v:Destroy() end
		end
		if mySession == sessionId and bestMargin < math.huge then
			recordOutcome("LavaPool", bestMargin < AGENT_RADIUS, bestMargin)
		end
	end)
end

local function spawnComboMeteors(mySession: number, count: number)
	task.spawn(function()
		task.wait(0.35)
		if mySession ~= sessionId or not bossRig or not evaderRig then return end
		local eHrp = evaderRig.PrimaryPart
		if not eHrp then return end
		local diff = DIFFICULTIES[difficultyName]
		local windup = 1.25 * diff.TelegraphScale
		local expiresAt = os.clock() + windup

		local ePos = eHrp.Position
		local eVel = eHrp.AssemblyLinearVelocity
		local pred = Vector3.new(
			math.clamp(ePos.X + eVel.X * 0.22, -ARENA_CLAMP_X + 6, ARENA_CLAMP_X - 6),
			0.2,
			math.clamp(ePos.Z + eVel.Z * 0.22, ARENA_CLAMP_Z_MIN + 6, ARENA_CLAMP_Z_MAX - 6)
		)
		local radius = 7.5
		local ids: { string } = {}
		local visuals: { Part } = {}
		local targets: { Vector3 } = {}
		local baseAngle = math.random() * math.pi * 2

		for i = 1, count do
			local off = Vector3.zero
			if i > 1 then
				local ang = baseAngle + ((i - 2) / math.max(count - 1, 1)) * math.pi * 2
				off = Vector3.new(math.cos(ang) * 24, 0, math.sin(ang) * 24)
			end
			local tPos = Vector3.new(
				math.clamp(pred.X + off.X, -ARENA_CLAMP_X, ARENA_CLAMP_X),
				0.2,
				math.clamp(pred.Z + off.Z, ARENA_CLAMP_Z_MIN, ARENA_CLAMP_Z_MAX)
			)
			local id = "ComboM_" .. tostring(i)
			table.insert(ids, id)
			table.insert(targets, tPos)
			threatMap:AddCircle(id, tPos, radius, 960, 3.4, false, expiresAt)
			table.insert(visuals, makeCircleVisual(tPos, radius, Color3.fromRGB(251, 113, 133), 0.56))
		end
		triggerEvaderReplan(true)

		local elapsed = 0
		while elapsed < windup and mySession == sessionId do
			elapsed += task.wait(0.06)
			local tr = 0.56 - math.min(elapsed / windup, 1) * 0.36
			for _, v in ipairs(visuals) do v.Transparency = tr end
		end
		if mySession ~= sessionId then
			for i, v in ipairs(visuals) do
				v:Destroy()
				threatMap:Remove(ids[i])
			end
			return
		end

		local margin = measureMarginForIds(eHrp.Position, ids)
		for i, tPos in ipairs(targets) do
			threatMap:Remove(ids[i])
			local v = visuals[i]
			v.Color = Color3.fromRGB(255, 228, 120)
			v.Size = Vector3.new(16, radius * 2, radius * 2)
			v.CFrame = CFrame.new(tPos.X, 8, tPos.Z) * CFrame.Angles(0, 0, math.rad(90))
			v.Transparency = 0.3
		end
		recordOutcome("ComboMeteor", margin < AGENT_RADIUS, margin)

		task.delay(0.26, function()
			for _, v in ipairs(visuals) do if v.Parent then v:Destroy() end end
		end)
	end)
end

local function castMeteorBarrage(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local eHrp = evaderRig.PrimaryPart
	if not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 1.32 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "MeteorBarrage"
	syncAttributes()
	broadcastState()

	local ePos = eHrp.Position
	local eVel = eHrp.AssemblyLinearVelocity
	local pred = Vector3.new(
		math.clamp(ePos.X + eVel.X * 0.22, -ARENA_CLAMP_X + 8, ARENA_CLAMP_X - 8),
		0.2,
		math.clamp(ePos.Z + eVel.Z * 0.22, ARENA_CLAMP_Z_MIN + 8, ARENA_CLAMP_Z_MAX - 8)
	)
	local radius = 8.5
	local ringCount = math.max(diff.MeteorCount - 1, 0)
	local baseAngle = math.random() * math.pi * 2
	local ids: { string } = {}
	local visuals: { Part } = {}
	local targets: { Vector3 } = {}

	for i = 1, diff.MeteorCount do
		local off = Vector3.zero
		if i > 1 and ringCount > 0 then
			local ang = baseAngle + ((i - 2) / ringCount) * math.pi * 2
			local ringR = 24
			off = Vector3.new(math.cos(ang) * ringR, 0, math.sin(ang) * ringR)
		end
		local tPos = Vector3.new(
			math.clamp(pred.X + off.X, -ARENA_CLAMP_X, ARENA_CLAMP_X),
			0.2,
			math.clamp(pred.Z + off.Z, ARENA_CLAMP_Z_MIN, ARENA_CLAMP_Z_MAX)
		)
		local id = "Meteor_" .. tostring(i)
		table.insert(ids, id)
		table.insert(targets, tPos)
		threatMap:AddCircle(id, tPos, radius, 940, 3.9, false, expiresAt)
		table.insert(visuals, makeCircleVisual(tPos, radius, Color3.fromRGB(255, 85, 30), 0.55))
	end
	triggerEvaderReplan(true)

	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.06)
		local tr = 0.55 - math.min(elapsed / windup, 1) * 0.35
		for _, v in ipairs(visuals) do v.Transparency = tr end
	end
	if mySession ~= sessionId then
		for i, v in ipairs(visuals) do
			v:Destroy()
			threatMap:Remove(ids[i])
		end
		return
	end

	local margin = measureMarginForIds(eHrp.Position, ids)
	for i, tPos in ipairs(targets) do
		threatMap:Remove(ids[i])
		local v = visuals[i]
		v.Color = Color3.fromRGB(255, 215, 70)
		v.Size = Vector3.new(18, radius * 2, radius * 2)
		v.CFrame = CFrame.new(tPos.X, 9, tPos.Z) * CFrame.Angles(0, 0, math.rad(90))
		v.Transparency = 0.3
	end
	recordOutcome("MeteorBarrage", margin < AGENT_RADIUS, margin)
	spawnLavaPools(mySession, targets)

	task.delay(0.28, function()
		for _, v in ipairs(visuals) do if v.Parent then v:Destroy() end end
	end)
end

local function maybeTriggerCombo(mySession: number)
	local diff = DIFFICULTIES[difficultyName]
	if diff.ComboChance > 0 and math.random() < diff.ComboChance then
		local count = if difficultyName == "Hard" then 2 else 3
		spawnComboMeteors(mySession, count)
	end
end

local function castCrossBeam(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 1.25 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "CrossBeam"
	syncAttributes()
	broadcastState()

	local center = Vector3.new(bHrp.Position.X, 0.2, bHrp.Position.Z)
	local beamSize = Vector3.new(120, 0.35, 8.0)
	local baseYaw = math.rad(45)
	if difficultyName == "Nightmare" or difficultyName == "Apex" then
		local dx = eHrp.Position.X - bHrp.Position.X
		local dz = eHrp.Position.Z - bHrp.Position.Z
		baseYaw = math.atan2(-dz, dx)
	end
	local cfA = CFrame.new(center) * CFrame.Angles(0, baseYaw, 0)
	local cfB = CFrame.new(center) * CFrame.Angles(0, baseYaw + math.rad(90), 0)

	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	local vA = makeBoxVisual(cfA, beamSize, Color3.fromRGB(232, 45, 255), 0.58)
	local vB = makeBoxVisual(cfB, beamSize, Color3.fromRGB(232, 45, 255), 0.58)
	threatMap:AddBox("CrossA", cfA, beamSize, 960, 3.2, false, expiresAt)
	threatMap:AddBox("CrossB", cfB, beamSize, 960, 3.2, false, expiresAt)
	triggerEvaderReplan(true)
	maybeTriggerCombo(mySession)

	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.06)
		local tr = 0.58 - math.min(elapsed / windup, 1) * 0.38
		vA.Transparency = tr
		vB.Transparency = tr
	end
	if mySession ~= sessionId then
		vA:Destroy()
		vB:Destroy()
		threatMap:Remove("CrossA")
		threatMap:Remove("CrossB")
		return
	end

	vA.Color = Color3.fromRGB(255, 195, 255)
	vB.Color = Color3.fromRGB(255, 195, 255)
	vA.Size = Vector3.new(beamSize.X, 5, beamSize.Z)
	vB.Size = Vector3.new(beamSize.X, 5, beamSize.Z)
	vA.Transparency = 0.2
	vB.Transparency = 0.2
	local margin = measureMarginForIds(eHrp.Position, { "CrossA", "CrossB" })
	recordOutcome("CrossBeam", margin < AGENT_RADIUS, margin)

	threatMap:Remove("CrossA")
	threatMap:Remove("CrossB")
	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	task.delay(0.26, function()
		if vA.Parent then vA:Destroy() end
		if vB.Parent then vB:Destroy() end
	end)
end

local function castRingShockwave(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 1.32 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "RingShockwave"
	syncAttributes()
	broadcastState()

	local center = Vector3.new(bHrp.Position.X, 0.2, bHrp.Position.Z)
	local innerR, outerR = 11, 26
	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	local ringParts = makeRingVisual(center, innerR, outerR, Color3.fromRGB(245, 158, 11), 0.55)
	threatMap:AddRing("RingAOE", center, innerR, outerR, 950, 3.7, false, expiresAt)
	triggerEvaderReplan(true)
	maybeTriggerCombo(mySession)

	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.06)
		local tr = 0.55 - math.min(elapsed / windup, 1) * 0.35
		for _, p in ipairs(ringParts) do p.Transparency = tr end
	end
	if mySession ~= sessionId then
		for _, p in ipairs(ringParts) do p:Destroy() end
		threatMap:Remove("RingAOE")
		return
	end

	for _, p in ipairs(ringParts) do
		p.Color = Color3.fromRGB(254, 240, 138)
		p.Size = Vector3.new(p.Size.X, 4.0, p.Size.Z)
		p.Transparency = 0.2
	end
	local margin = measureMarginForIds(eHrp.Position, { "RingAOE" })
	recordOutcome("RingShockwave", margin < AGENT_RADIUS, margin)

	threatMap:Remove("RingAOE")
	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	task.delay(0.26, function()
		for _, p in ipairs(ringParts) do if p.Parent then p:Destroy() end end
	end)
end

local function castTitanCharge(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 1.18 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "TitanCharge"
	syncAttributes()
	broadcastState()

	local startPos = bHrp.Position
	local flatDir = Vector3.new(eHrp.Position.X - startPos.X, 0, eHrp.Position.Z - startPos.Z)
	if flatDir.Magnitude < 0.1 then flatDir = bHrp.CFrame.LookVector end
	flatDir = flatDir.Unit

	local chargeLen = 54
	local endX = math.clamp(startPos.X + flatDir.X * chargeLen, -ARENA_CLAMP_X, ARENA_CLAMP_X)
	local endZ = math.clamp(startPos.Z + flatDir.Z * chargeLen, ARENA_CLAMP_Z_MIN, ARENA_CLAMP_Z_MAX)
	local endPos = Vector3.new(endX, startPos.Y, endZ)
	local actualVec = Vector3.new(endPos.X - startPos.X, 0, endPos.Z - startPos.Z)
	local actualLen = math.max(actualVec.Magnitude, 12)
	if actualVec.Magnitude > 0.1 then flatDir = actualVec.Unit end

	local midPos = Vector3.new(startPos.X + flatDir.X * (actualLen * 0.5), 0.2, startPos.Z + flatDir.Z * (actualLen * 0.5))
	local laneCF = CFrame.lookAt(midPos, midPos + flatDir)
	local laneSize = Vector3.new(10, 0.35, actualLen)
	local slamR = 9.5

	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	local laneVis = makeBoxVisual(laneCF, laneSize, Color3.fromRGB(255, 64, 96), 0.58)
	local slamVis = makeCircleVisual(Vector3.new(endPos.X, 0.2, endPos.Z), slamR, Color3.fromRGB(255, 64, 96), 0.55)
	threatMap:AddBox("ChargeLane", laneCF, laneSize, 960, 3.2, false, expiresAt)
	threatMap:AddCircle("ChargeSlam", Vector3.new(endPos.X, 0.2, endPos.Z), slamR, 960, 3.2, false, expiresAt)
	triggerEvaderReplan(true)

	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.06)
		local tr = 0.58 - math.min(elapsed / windup, 1) * 0.38
		laneVis.Transparency = tr
		slamVis.Transparency = tr
	end
	if mySession ~= sessionId then
		laneVis:Destroy()
		slamVis:Destroy()
		threatMap:Remove("ChargeLane")
		threatMap:Remove("ChargeSlam")
		return
	end

	-- Dash boss along locked corridor over 0.28s
	local dashDur = 0.28
	local dElapsed = 0
	local bestMargin = math.huge
	local startRot = CFrame.lookAt(Vector3.zero, flatDir).Rotation
	while dElapsed < dashDur and mySession == sessionId and bossRig.Parent do
		dElapsed += task.wait(0.025)
		local alpha = math.min(dElapsed / dashDur, 1)
		local p = startPos:Lerp(endPos, alpha)
		bossRig:PivotTo(CFrame.new(p) * startRot)
		local m = measureMarginForIds(eHrp.Position, { "ChargeLane", "ChargeSlam" })
		if m < bestMargin then bestMargin = m end
	end
	if mySession ~= sessionId then
		laneVis:Destroy()
		slamVis:Destroy()
		threatMap:Remove("ChargeLane")
		threatMap:Remove("ChargeSlam")
		return
	end

	laneVis.Color = Color3.fromRGB(255, 210, 140)
	laneVis.Size = Vector3.new(laneSize.X, 3.6, laneSize.Z)
	laneVis.Transparency = 0.2
	slamVis.Color = Color3.fromRGB(255, 210, 140)
	slamVis.Size = Vector3.new(6, slamR * 2, slamR * 2)
	slamVis.CFrame = CFrame.new(endPos.X, 3, endPos.Z) * CFrame.Angles(0, 0, math.rad(90))
	slamVis.Transparency = 0.2
	recordOutcome("TitanCharge", bestMargin < AGENT_RADIUS, bestMargin)

	threatMap:Remove("ChargeLane")
	threatMap:Remove("ChargeSlam")
	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	task.delay(0.26, function()
		if laneVis.Parent then laneVis:Destroy() end
		if slamVis.Parent then slamVis:Destroy() end
	end)

	-- Chain gap-closer into immediate CleaveSwing on Hard+!
	if not playAsBossPlayer and difficultyName ~= "Normal" and mySession == sessionId and bossRig and evaderRig then
		local b2, e2 = bossRig.PrimaryPart, evaderRig.PrimaryPart
		if b2 and e2 then
			local dAfter = (Vector3.new(b2.Position.X - e2.Position.X, 0, b2.Position.Z - e2.Position.Z)).Magnitude
			if dAfter <= 28 then
				task.wait(0.12)
				castCleaveSwing(mySession)
			end
		end
	end
end

local function castSweepingBeam(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]

	lastSkillName = "SweepingBeam"
	syncAttributes()
	broadcastState()

	local pivot = Vector3.new(bHrp.Position.X, 0.25, bHrp.Position.Z)
	local dx = eHrp.Position.X - pivot.X
	local dz = eHrp.Position.Z - pivot.Z
	local aimYaw = math.atan2(-dx, -dz)
	local startYaw = aimYaw - math.rad(55)
	local beamLen = 68
	local beamW = 5.2
	local angSpeed = math.rad(diff.SweepDegPerSec)
	local windup = 1.20 * diff.TelegraphScale
	local sweepDur = 2.8
	local startsAt = os.clock() + windup
	local expiresAt = startsAt + sweepDur

	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	local startCF = CFrame.new(pivot) * CFrame.Angles(0, startYaw, 0) * CFrame.new(0, 0, -beamLen * 0.5)
	local vis = makeBoxVisual(startCF, Vector3.new(beamW, 0.35, beamLen), Color3.fromRGB(249, 115, 22), 0.6)
	threatMap:AddSweepingBeam("SweepBeam", pivot, startYaw, beamLen, beamW, angSpeed, startsAt, expiresAt, 1020, 3.0)
	triggerEvaderReplan(true)

	-- Windup phase
	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.05)
		vis.Transparency = 0.6 - math.min(elapsed / windup, 1) * 0.35
	end
	if mySession ~= sessionId then
		vis:Destroy()
		threatMap:Remove("SweepBeam")
		return
	end

	-- Active sweeping phase
	vis.Color = Color3.fromRGB(255, 220, 80)
	vis.Size = Vector3.new(beamW, 4.2, beamLen)
	vis.Transparency = 0.18
	local bestMargin = math.huge
	local sElapsed = 0
	while sElapsed < sweepDur and mySession == sessionId do
		local now = os.clock()
		local curYaw = startYaw + angSpeed * math.max(now - startsAt, 0)
		vis.CFrame = CFrame.new(pivot.X, 2.1, pivot.Z) * CFrame.Angles(0, curYaw, 0) * CFrame.new(0, 0, -beamLen * 0.5)
		local m = measureMarginForIds(eHrp.Position, { "SweepBeam" }, now)
		if m < bestMargin then bestMargin = m end
		sElapsed += task.wait(0.03)
	end
	threatMap:Remove("SweepBeam")
	vis:Destroy()
	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	if mySession == sessionId and bestMargin < math.huge then
		recordOutcome("SweepingBeam", bestMargin < AGENT_RADIUS, bestMargin)
	end
end

local function castSolarNova(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 4.0 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "SolarNova"
	syncAttributes()
	broadcastState()

	local center = Vector3.new(bHrp.Position.X, 0.2, bHrp.Position.Z)
	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	-- Growing sun orb above Boss + faint golden arena telegraph
	local sunOrb = Instance.new("Part")
	sunOrb.Shape = Enum.PartType.Ball
	sunOrb.Anchored = true
	sunOrb.CanCollide = false
	sunOrb.CanQuery = false
	sunOrb.CanTouch = false
	sunOrb.Material = Enum.Material.Neon
	sunOrb.Color = Color3.fromRGB(251, 191, 36)
	sunOrb.Size = Vector3.new(3, 3, 3)
	sunOrb.Position = bHrp.Position + Vector3.new(0, 12, 0)
	sunOrb.Transparency = 0.25
	sunOrb.Parent = telegraphFolder

	local arenaWash = makeCircleVisual(center, 115, Color3.fromRGB(245, 158, 11), 0.86)
	local shadowParts: { Part } = {}
	for _, pil in ipairs(coverPillars) do
		local tx = pil.Position.X - center.X
		local tz = pil.Position.Z - center.Z
		local dP = math.sqrt(tx * tx + tz * tz)
		if dP > 1 then
			local ux, uz = tx / dP, tz / dP
			local perpHalf = math.abs(uz) * pil.Size.X * 0.5 + math.abs(ux) * pil.Size.Z * 0.5
			local alongHalf = math.abs(ux) * pil.Size.X * 0.5 + math.abs(uz) * pil.Size.Z * 0.5
			local shadowStart = dP + alongHalf + 1.0
			local sLen = 30
			local mid = Vector3.new(center.X + ux * (shadowStart + sLen * 0.5), 0.22, center.Z + uz * (shadowStart + sLen * 0.5))
			local dir = Vector3.new(ux, 0, uz)
			local sp = makeBoxVisual(CFrame.lookAt(mid, mid + dir), Vector3.new(math.max(perpHalf * 2 - 1.2, 4), 0.25, sLen), Color3.fromRGB(16, 185, 129), 0.45)
			table.insert(shadowParts, sp)
		end
	end

	threatMap:AddNova("SolarNova", center, 130, coverPillars, 1400, 2.0, false, expiresAt)
	triggerEvaderReplan(true)

	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.06)
		local prog = math.min(elapsed / windup, 1)
		local orbR = 3 + prog * 11
		sunOrb.Size = Vector3.new(orbR, orbR, orbR)
		arenaWash.Transparency = 0.88 - prog * 0.40
	end
	if mySession ~= sessionId then
		sunOrb:Destroy()
		arenaWash:Destroy()
		for _, sp in ipairs(shadowParts) do sp:Destroy() end
		threatMap:Remove("SolarNova")
		return
	end

	arenaWash.Color = Color3.fromRGB(254, 240, 138)
	arenaWash.Transparency = 0.25
	local margin = measureMarginForIds(eHrp.Position, { "SolarNova" })
	recordOutcome("SolarNova", margin < AGENT_RADIUS, margin)

	threatMap:Remove("SolarNova")
	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	task.delay(0.32, function()
		if sunOrb.Parent then sunOrb:Destroy() end
		if arenaWash.Parent then arenaWash:Destroy() end
		for _, sp in ipairs(shadowParts) do if sp.Parent then sp:Destroy() end end
	end)
end

local function castStarburstVolley(mySession: number)
	if mySession ~= sessionId or not bossRig or not evaderRig then return end
	local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
	if not bHrp or not eHrp then return end
	local diff = DIFFICULTIES[difficultyName]
	local windup = 1.25 * diff.TelegraphScale
	local expiresAt = os.clock() + windup

	lastSkillName = "StarburstVolley"
	syncAttributes()
	broadcastState()

	local center = Vector3.new(bHrp.Position.X, 0.2, bHrp.Position.Z)
	local dx = eHrp.Position.X - bHrp.Position.X
	local dz = eHrp.Position.Z - bHrp.Position.Z
	local aimYaw = math.atan2(-dz, dx)
	local beamSize = Vector3.new(116, 0.35, 6.5)

	local hum = bossRig:FindFirstChildOfClass("Humanoid")
	if hum then hum.WalkSpeed = 0 end

	local ids: { string } = {}
	local visuals: { Part } = {}
	-- 3 full-diameter beams spaced by 60° = 6 radiating spokes with clean safe wedges
	for i = 1, 3 do
		local yaw = aimYaw + math.rad((i - 1) * 60)
		local cf = CFrame.new(center) * CFrame.Angles(0, yaw, 0)
		local id = "Star_" .. tostring(i)
		table.insert(ids, id)
		threatMap:AddBox(id, cf, beamSize, 960, 3.2, false, expiresAt)
		table.insert(visuals, makeBoxVisual(cf, beamSize, Color3.fromRGB(168, 85, 247), 0.58))
	end
	triggerEvaderReplan(true)
	maybeTriggerCombo(mySession)

	local elapsed = 0
	while elapsed < windup and mySession == sessionId do
		elapsed += task.wait(0.06)
		local tr = 0.58 - math.min(elapsed / windup, 1) * 0.38
		for _, v in ipairs(visuals) do v.Transparency = tr end
	end
	if mySession ~= sessionId then
		for i, v in ipairs(visuals) do
			v:Destroy()
			threatMap:Remove(ids[i])
		end
		return
	end

	for i, v in ipairs(visuals) do
		threatMap:Remove(ids[i])
		v.Color = Color3.fromRGB(233, 213, 255)
		v.Size = Vector3.new(beamSize.X, 4.5, beamSize.Z)
		v.Transparency = 0.2
	end
	local margin = measureMarginForIds(eHrp.Position, ids)
	recordOutcome("StarburstVolley", margin < AGENT_RADIUS, margin)

	if hum and not playAsBossPlayer then hum.WalkSpeed = diff.BossSpeed end
	task.delay(0.26, function()
		for _, v in ipairs(visuals) do if v.Parent then v:Destroy() end end
	end)
end

local function teleportPlayerToBossSpectator(player: Player)
	local char = player.Character
	if not char then return end
	local cf = CFrame.lookAt(specPos + Vector3.new(0, 3.5, 0), Vector3.new(0, 4, -88))
	char:PivotTo(cf)
end

local function cleanupPlayAsBoss()
	if bossCrown and bossCrown.Parent then
		bossCrown:Destroy()
	end
	bossCrown = nil
	if playAsBossPlayer and playAsBossPlayer.Character then
		local char = playAsBossPlayer.Character
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum then hum.WalkSpeed = 16 end
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then hrp.CollisionGroup = "Default" end
		teleportPlayerToBossSpectator(playAsBossPlayer)
	end
	playAsBossPlayer = nil
	playerCastingSkill = false
end

local function stopBossFight(suppressReport: boolean?)
	if not isRunning then return end
	local duration = os.clock() - runStartTime
	arena:SetAttribute("LastRunDuration", duration)
	sessionId += 1
	isRunning = false
	lastSkillName = "Idle"

	if brainConn then
		brainConn:Disconnect()
		brainConn = nil
	end
	if bossAgent then
		bossAgent:Destroy()
		bossAgent = nil
	end
	if evaderAgent then
		evaderAgent:Destroy()
		evaderAgent = nil
	end
	cleanupPlayAsBoss()
	threatMap:Clear()
	entityFolder:ClearAllChildren()
	telegraphFolder:ClearAllChildren()
	visualizer:Clear()
	bossRig = nil
	evaderRig = nil
	bossLabel = nil
	evaderLabel = nil
	evaderCurrentPath = nil
	evaderGoalPos = nil

	if not suppressReport then
		local report = publishReport(true)
		print("\n" .. report)
	end
	syncAttributes()
	broadcastState()
end

local function startBossFight(bossPlayer: Player?)
	if isRunning then return end
	sessionId += 1
	local mySession = sessionId
	isRunning = true
	runStartTime = os.clock()
	lastSkillName = if bossPlayer then "PlayerControlled" else "Chasing"
	resetTelemetry()
	threatMap:Clear()
	entityFolder:ClearAllChildren()
	telegraphFolder:ClearAllChildren()
	visualizer:Clear()

	local diff = DIFFICULTIES[difficultyName]
	local bModel: Model
	local bLbl: TextLabel? = nil
	if bossPlayer and bossPlayer.Character and bossPlayer.Character.PrimaryPart then
		playAsBossPlayer = bossPlayer
		bModel = bossPlayer.Character
		local hrp = bModel.PrimaryPart :: BasePart
		hrp.CollisionGroup = CHAR_GROUP
		local hum = bModel:FindFirstChildOfClass("Humanoid")
		if hum then hum.WalkSpeed = diff.BossSpeed end
		bModel:PivotTo(CFrame.new(bossSpawn + Vector3.new(0, 3.5, 0)))

		local head = bModel:FindFirstChild("Head") :: BasePart?
		if head then
			local crown = Instance.new("Part")
			crown.Name = "BossCrown"
			crown.Size = Vector3.new(2.2, 0.7, 2.2)
			crown.Color = Color3.fromRGB(239, 68, 68)
			crown.Material = Enum.Material.Neon
			crown.CanCollide = false
			crown.CanQuery = false
			crown.CanTouch = false
			crown.Massless = true
			crown.CFrame = head.CFrame * CFrame.new(0, 1.3, 0)
			crown.Parent = bModel
			local w = Instance.new("WeldConstraint")
			w.Part0 = head
			w.Part1 = crown
			w.Parent = crown
			bossCrown = crown
		end
	else
		bModel, bLbl = createBossRig(bossSpawn)
	end

	local eModel, eLbl = createEvaderRig(playerSpawn)
	bossRig = bModel
	evaderRig = eModel
	bossLabel = bLbl
	evaderLabel = eLbl

	if not bossPlayer then
		bossAgent = AP.CreateAgent({
			Rig = bModel,
			NavGraph = bossGraph,
			Profile = AP.DefaultProfile({ Radius = 1.4, MaxJumpDistance = 14, MaxJumpHeight = 7.0, MaxDropHeight = 14 }),
			MoveSpeed = diff.BossSpeed,
			RepathDistance = 3.0,
		})
	end
	evaderAgent = AP.CreateAgent({
		Rig = eModel,
		NavGraph = bossGraph,
		Profile = AP.DefaultProfile({ Radius = AGENT_RADIUS, MaxJumpDistance = 14, MaxJumpHeight = 7.0, MaxDropHeight = 14 }),
		MoveSpeed = EVADER_SPEED,
		AutoReplan = false,
		GoalReachRadius = 1.1,
	})

	-- Lock-on: Evader ALWAYS faces the Boss while strafing/backpedaling!
	evaderAgent:SetFaceTarget(bModel.PrimaryPart)
	if bossAgent then
		bossAgent:FollowTarget(eModel.PrimaryPart, { Algorithm = "AStar", SmoothPath = true })
	end
	triggerEvaderReplan(true)

	local accum = 0
	brainConn = RunService.Heartbeat:Connect(function(dt)
		if mySession ~= sessionId or not bossRig or not evaderRig then return end
		local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
		if not bHrp or not eHrp then return end

		accum += dt
		if accum < 0.05 then return end
		accum = 0

		local dCfg = DIFFICULTIES[difficultyName]
		threatMap:AddCircle("BossBody", bHrp.Position, dCfg.BodyRadius, 220, 1.5, true)

		local fErr = computeFacingErrorDeg()
		faceErrSamples += 1
		faceErrSum += fErr
		if fErr > faceErrMax then faceErrMax = fErr end

		local bossDist = (Vector3.new(bHrp.Position.X - eHrp.Position.X, 0, bHrp.Position.Z - eHrp.Position.Z)).Magnitude
		if bossDist < minBossDist then minBossDist = bossDist end
		if eHrp.Position.Y > maxEvaderY then maxEvaderY = eHrp.Position.Y end

		local inLethal = threatMap:GetLethalStatus(eHrp.Position, 0.5)
		local st = evaderAgent:GetState()
		local crossedLethal = pathCrossesLethal(evaderCurrentPath, st.WaypointIndex)
		local goalInLethal = if evaderGoalPos then threatMap:GetLethalStatus(evaderGoalPos, 0.4) else true
		local now = os.clock()

		if inLethal or crossedLethal or goalInLethal or not st.HasPath or (bossDist < 20 and (now - lastEvaderPlanClock) >= 0.14) then
			triggerEvaderReplan(false)
		end
	end)

	-- Autonomous 8-skill Boss rotation (+ Chains, LavaPools, SweepingBeam, SolarNova!)
	if not bossPlayer then
		task.spawn(function()
			local cycle = 0
			task.wait(0.6)
			while mySession == sessionId do
				if not bossRig or not evaderRig then break end
				local bHrp, eHrp = bossRig.PrimaryPart, evaderRig.PrimaryPart
				if bHrp and eHrp then
					local dist = (Vector3.new(bHrp.Position.X - eHrp.Position.X, 0, bHrp.Position.Z - eHrp.Position.Z)).Magnitude
					cycle = (cycle % 8) + 1
					if cycle == 1 then
						if dist <= 22 then
							castCleaveSwing(mySession)
						else
							castTitanCharge(mySession)
						end
					elseif cycle == 2 then
						castMeteorBarrage(mySession)
					elseif cycle == 3 then
						castCrossBeam(mySession)
					elseif cycle == 4 then
						castRingShockwave(mySession)
					elseif cycle == 5 then
						castSweepingBeam(mySession)
					elseif cycle == 6 then
						castTitanCharge(mySession)
					elseif cycle == 7 then
						castStarburstVolley(mySession)
					elseif cycle == 8 then
						castSolarNova(mySession)
					end
					lastSkillName = "Chasing"
					syncAttributes()
					broadcastState()
				end
				task.wait(DIFFICULTIES[difficultyName].CastCooldown)
			end
		end)
	end

	syncAttributes()
	broadcastState()
end

local function handlePlayerCast(player: Player, skillIdx: any)
	if playAsBossPlayer ~= player or not isRunning or playerCastingSkill then return end
	if type(skillIdx) ~= "number" then return end
	local now = os.clock()
	if (now - playerCastClock) < 0.35 then return end
	playerCastClock = now
	playerCastingSkill = true
	local mySession = sessionId
	task.spawn(function()
		if skillIdx == 1 then
			castCleaveSwing(mySession)
		elseif skillIdx == 2 then
			castMeteorBarrage(mySession)
		elseif skillIdx == 3 then
			castCrossBeam(mySession)
		elseif skillIdx == 4 then
			castRingShockwave(mySession)
		elseif skillIdx == 5 then
			castTitanCharge(mySession)
		elseif skillIdx == 6 then
			castStarburstVolley(mySession)
		elseif skillIdx == 7 then
			castSweepingBeam(mySession)
		elseif skillIdx == 8 then
			castSolarNova(mySession)
		end
		if mySession == sessionId then
			lastSkillName = "PlayerControlled"
			playerCastingSkill = false
			syncAttributes()
			broadcastState()
		end
	end)
end

local function runEnduranceStressTest(secondsPerTier: number?)
	if isStressTesting then return end
	isStressTesting = true
	local perTier = math.clamp(secondsPerTier or 20, 10, 90)
	local tiers = { "Hard", "Nightmare", "Apex" }
	local lines: { string } = {
		"## Boss PvP Multi-Tier Endurance Stress Test",
		string.format("- **Arena:** `144x144` (Walls `H=36`, Pillars `H=28`) | **Evader:** `16 st/s (No Dash)` | **Capsule Radius:** `%.1f st`", AGENT_RADIUS),
		string.format("- **Per-Tier Duration:** `%ds` | **Total:** `~%ds`", perTier, perTier * #tiers),
		"",
		"| Tier | Dodged | Hits | Near-Miss | Worst Margin | Avg FaceErr | Max Y | Avg / p95 / p99 Replan |",
		"| :--- | :---: | :---: | :---: | ---: | ---: | ---: | :---: |",
	}
	local allIncidents: { string } = {}
	local totalDodged, totalCasts, totalHits = 0, 0, 0

	task.spawn(function()
		for _, tier in ipairs(tiers) do
			stopBossFight(true)
			difficultyName = tier
			startBossFight(nil)
			local tEnd = os.clock() + perTier
			while os.clock() < tEnd and isRunning do
				task.wait(0.25)
			end
			-- Wait briefly for any mid-cast skill to resolve cleanly
			local p50, p95, p99 = computePercentiles(replanSamples)
			local avgR = if replanCount > 0 then totalReplanMs / replanCount else 0
			local rate = if casts > 0 then (dodged / casts) * 100 else 100
			table.insert(lines, string.format(
				"| `%s` | `%d/%d (%.1f%%)` | `%d` | `%d` | `%.2fst` | `%.1f°` | `%.1fst` | `%.2f / %.2f / %.2f ms` |",
				tier, dodged, casts, rate, hits, nearMisses,
				if worstMargin < math.huge then worstMargin else 0,
				getAvgFacingErr(), maxEvaderY, avgR, p95, p99
			))
			totalDodged += dodged
			totalCasts += casts
			totalHits += hits
			for _, inc in ipairs(incidents) do
				table.insert(allIncidents, "[" .. tier .. "] " .. inc)
			end
			stopBossFight(true)
		end

		table.insert(lines, "")
		table.insert(lines, string.format("**Grand Total:** `%d/%d` dodged (`%.1f%%`) | **Total Hits:** `%d`", totalDodged, totalCasts, if totalCasts > 0 then (totalDodged / totalCasts) * 100 else 100, totalHits))
		table.insert(lines, "")
		table.insert(lines, "### Incidents")
		if #allIncidents == 0 then
			table.insert(lines, "- None! Zero hits and zero near-misses across all tiers!")
		else
			local startIdx = math.max(1, #allIncidents - 29)
			for i = startIdx, #allIncidents do
				table.insert(lines, "- " .. allIncidents[i])
			end
		end

		isStressTesting = false
		local report = table.concat(lines, "\n")
		arena:SetAttribute("LastBugReport", report)
		bossReport:FireAllClients(report)
		print("\n" .. report)
		syncAttributes()
		broadcastState()
	end)
end

local function cycleDifficulty()
	local idx = table.find(DIFF_ORDER, difficultyName) or 2
	idx = (idx % #DIFF_ORDER) + 1
	difficultyName = DIFF_ORDER[idx]
	if bossRig then
		local hum = bossRig:FindFirstChildOfClass("Humanoid")
		if hum and (lastSkillName == "Chasing" or lastSkillName == "PlayerControlled") then
			hum.WalkSpeed = DIFFICULTIES[difficultyName].BossSpeed
		end
	end
	if bossAgent then
		bossAgent.MoveSpeed = DIFFICULTIES[difficultyName].BossSpeed
	end
	syncAttributes()
	broadcastState()
end

bossAction.OnServerEvent:Connect(function(player: Player, action: any, arg: any)
	if type(action) ~= "string" then return end
	if action == "Toggle" then
		if isRunning then
			stopBossFight(false)
		else
			startBossFight(nil)
			teleportPlayerToBossSpectator(player)
		end
	elseif action == "Start" then
		startBossFight(nil)
	elseif action == "Stop" then
		stopBossFight(false)
	elseif action == "TogglePlayAsBoss" then
		if playAsBossPlayer == player then
			stopBossFight(false)
		else
			stopBossFight(true)
			startBossFight(player)
		end
	elseif action == "PlayerCast" then
		handlePlayerCast(player, arg)
	elseif action == "RunStressTest" then
		runEnduranceStressTest(if type(arg) == "number" then arg else 20)
	elseif action == "Teleport" then
		teleportPlayerToBossSpectator(player)
	elseif action == "ToggleDebug" then
		debugEnabled = not debugEnabled
		visualizer:SetEnabled(debugEnabled)
		broadcastState()
	elseif action == "CycleDifficulty" then
		cycleDifficulty()
	elseif action == "GetReport" then
		local report = publishReport(false)
		bossReport:FireClient(player, report)
	elseif action == "RequestState" then
		broadcastState(player)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	if playAsBossPlayer == player then
		stopBossFight(true)
	end
end)

Players.PlayerAdded:Connect(function(player)
	broadcastState(player)
end)

syncAttributes()
broadcastState()


