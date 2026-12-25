--!strict
--[[
	PathfindingDemo
	Interactive showcase of AdvancedPathfinding inside Workspace.PathfindingArena
	including the Multi-Stage Sky Obby Course (ascending steps, zig-zag floating islands,
	hurdle jump, summit spiral, 3-tier cascading drop-down gauntlet).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AP = require(ReplicatedStorage:WaitForChild("AdvancedPathfinding"))

local remotes = ReplicatedStorage:WaitForChild("PathfindingSimRemotes")
local simAction = remotes:WaitForChild("SimAction") :: RemoteEvent
local simState = remotes:WaitForChild("SimState") :: RemoteEvent

local arena = workspace:WaitForChild("PathfindingArena")
local markers = arena:WaitForChild("Markers")
local door = arena:WaitForChild("DynamicDoor") :: BasePart
local portalA = arena:WaitForChild("PortalA") :: BasePart
local portalB = arena:WaitForChild("PortalB") :: BasePart

local megaObby = workspace:WaitForChild("MegaObby")
local megaMarkers = megaObby:WaitForChild("Markers")
local megaGate = megaObby:WaitForChild("MegaDynamicGate") :: BasePart
local megaPortalA = megaObby:WaitForChild("MegaPortalA") :: BasePart
local megaPortalB = megaObby:WaitForChild("MegaPortalB") :: BasePart

local npcFolder = workspace:FindFirstChild("PathfindingDemoNPCs")
if npcFolder then
	npcFolder:Destroy()
end
npcFolder = Instance.new("Folder")
npcFolder.Name = "PathfindingDemoNPCs"
npcFolder.Parent = workspace

local visualizer = AP.CreateVisualizer({ Enabled = true, FolderName = "__PathfindingDebug" })

-- Build NavGraph covering the entire arena + Sky Obby (up to Y = 32)
local navGraph = AP.CreateNavGraph({
	BoundsMin = Vector3.new(-66, -2, -144),
	BoundsMax = Vector3.new(66, 32, -14),
	CellSize = 4,
	ChunkSize = 10,
	AgentRadius = 1.4,
	AgentHeight = 5,
	StepHeight = 2.2,
	MaxSlopeAngle = 45,
	MaxJumpDistance = 14,
	MaxJumpHeight = 7.0,
	MaxDropHeight = 22,
	MoveSpeed = 16,
	MaxJumpHorizSpeed = 24,
	IgnoreInstances = { markers, portalA, portalB, npcFolder, visualizer.Folder },
	TagCosts = { NavCost_Hazard = 15 },
	BakeYieldInterval = 600,
})

local bakeMs = navGraph:Bake(true)

-- Register PortalA <-> PortalB Off-Mesh Link
navGraph:AddOffMeshLink({
	Id = "ArenaPortal",
	StartPosition = portalA.Position,
	EndPosition = portalB.Position,
	Bidirectional = true,
	Cost = 6,
	Action = "Link",
})

local hpaGraph = AP.CreateHierarchicalGraph(navGraph)
hpaGraph:Rebuild()

local gStats = navGraph:GetStats()
local hStats = hpaGraph:GetStats()

-- Bake separate NavGraph + HPA* for the 12-stage MegaObby tower (Y = 0 -> 50 -> 0)
local megaGraph = AP.CreateNavGraph({
	BoundsMin = Vector3.new(74, -2, -200),
	BoundsMax = Vector3.new(192, 56, -18),
	CellSize = 4,
	ChunkSize = 12,
	AgentRadius = 1.4,
	AgentHeight = 5,
	StepHeight = 2.2,
	MaxSlopeAngle = 45,
	MaxJumpDistance = 15,
	MaxJumpHeight = 7.2,
	MaxDropHeight = 14,
	MoveSpeed = 16,
	MaxJumpHorizSpeed = 25,
	IgnoreInstances = { megaMarkers, megaPortalA, megaPortalB, npcFolder, visualizer.Folder },
	TagCosts = { NavCost_Hazard = 18 },
	BakeYieldInterval = 800,
})

local megaBakeMs = megaGraph:Bake(true)
megaGraph:AddOffMeshLink({
	Id = "MegaPortal",
	StartPosition = megaPortalA.Position,
	EndPosition = megaPortalB.Position,
	Bidirectional = false,
	Cost = 5,
	Action = "Link",
})
local megaHPA = AP.CreateHierarchicalGraph(megaGraph)
megaHPA:Rebuild()

local mStats = megaGraph:GetStats()
local mhStats = megaHPA:GetStats()
local bakeSummary = string.format(
	"Arena %d nodes · MegaObby %d nodes · %d portals",
	gStats.NodeCount, mStats.NodeCount, hStats.PortalCount + mhStats.PortalCount
)
print(string.format(
	"[PathfindingDemo] Arena baked %.1fms (%d nodes, %d edges) | MegaObby baked %.1fms (%d nodes, %d edges, %d clusters, %d portals)",
	bakeMs, gStats.NodeCount, gStats.EdgeCount,
	megaBakeMs, mStats.NodeCount, mStats.EdgeCount, mhStats.ClusterCount, mhStats.PortalCount
))

visualizer:DrawNavGraph(navGraph, { Tag = "NavGraph", DrawWalkEdges = false, MaxNodes = 1400 })
visualizer:DrawHierarchicalGraph(hpaGraph, "HPA")
visualizer:DrawNavGraph(megaGraph, { Tag = "MegaNav", DrawWalkEdges = false, MaxNodes = 1800 })

local avoidance = AP.CreateLocalAvoidance({ NeighborRadius = 9, TimeHorizon = 1.6 })
local scheduler = AP.CreateScheduler({ FrameBudgetMs = 3.0 })

local function markerPos(name: string): Vector3
	return (markers:WaitForChild(name) :: BasePart).Position
end

local swarmGoal = markerPos("SwarmGoal")
local swarmField = AP.CreateFlowField(navGraph, swarmGoal)
visualizer:DrawFlowField(swarmField, 4, "FlowField")

local closedCFrame = door.CFrame
local openCFrame = closedCFrame + Vector3.new(0, 14, 0)
local megaGateClosedCF = megaGate.CFrame
local megaGateOpenCF = megaGateClosedCF + Vector3.new(0, 14, 0)

local isSimulating = false
local debugEnabled = true
local doorOpen = false
local megaGateOpen = false
local simSessionId = 0
local activeAgents: { any } = {}

local PATH_TAGS = { "Path_Obby1", "Path_Obby2", "Path_Obby3", "Path_Theta", "Path_Door", "Path_Portal", "Path_Mega1", "Path_Mega2", "Path_Mega3" }

local function megaMarkerPos(name: string): Vector3
	return (megaMarkers:WaitForChild(name) :: BasePart).Position
end

local function setMegaGateOpen(open: boolean)
	if megaGateOpen == open then
		return
	end
	megaGateOpen = open
	megaGate.CFrame = if open then megaGateOpenCF else megaGateClosedCF
	megaGate.Transparency = if open then 0.8 else 0.25
	megaGate.CanCollide = not open
	megaGraph:MarkDirtyBounds(megaGateClosedCF, megaGate.Size)
	megaGraph:UpdateDirtyChunks(true)
end

local function buildStatePayload()
	local statusText = if isSimulating
		then string.format("Simulating · %d bots active · %s", #activeAgents, if doorOpen then "Door Open" else "Door Closed")
		else string.format("Ready · %s", bakeSummary)
	return {
		Running = isSimulating,
		DebugEnabled = debugEnabled,
		DoorOpen = doorOpen,
		StatusText = statusText,
	}
end

local function broadcastState(targetPlayer: Player?)
	local payload = buildStatePayload()
	if targetPlayer then
		simState:FireClient(targetPlayer, payload)
	else
		simState:FireAllClients(payload)
	end
end

local function setDoorOpen(open: boolean)
	if doorOpen == open then
		return
	end
	doorOpen = open
	door.CFrame = if open then openCFrame else closedCFrame
	door.Transparency = if open then 0.8 else 0.25
	door.CanCollide = not open
	navGraph:MarkDirtyBounds(closedCFrame, door.Size)
	navGraph:UpdateDirtyChunks(true)
	if isSimulating then
		broadcastState()
	end
end

local function addVisualLimb(model: Model, hrp: Part, name: string, size: Vector3, offset: CFrame, color: Color3, shape: Enum.PartType?)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = hrp.CFrame * offset
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	if shape then
		p.Shape = shape
	end
	p.Parent = model

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = hrp
	weld.Part1 = p
	weld.Parent = hrp
	return p
end

local function createBotRig(name: string, spawnPos: Vector3, color: Color3, scale: number?): Model
	local s = scale or 1
	local model = Instance.new("Model")
	model.Name = name

	-- Streamlined collidable torso/root so bots never snag feet on platform lips!
	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(1.8 * s, 2.0 * s, 1.3 * s)
	hrp.Position = spawnPos + Vector3.new(0, 3.0 * s, 0)
	hrp.Color = color
	hrp.Material = Enum.Material.SmoothPlastic
	hrp.TopSurface = Enum.SurfaceType.Smooth
	hrp.BottomSurface = Enum.SurfaceType.Smooth
	hrp.Parent = model

	local head = addVisualLimb(model, hrp, "Head", Vector3.new(1.25 * s, 1.25 * s, 1.25 * s), CFrame.new(0, 1.65 * s, 0), Color3.fromRGB(240, 224, 195), Enum.PartType.Ball)
	addVisualLimb(model, hrp, "LeftArm", Vector3.new(0.65 * s, 1.7 * s, 0.65 * s), CFrame.new(-1.25 * s, 0.05 * s, 0), color:Lerp(Color3.new(1, 1, 1), 0.15))
	addVisualLimb(model, hrp, "RightArm", Vector3.new(0.65 * s, 1.7 * s, 0.65 * s), CFrame.new(1.25 * s, 0.05 * s, 0), color:Lerp(Color3.new(1, 1, 1), 0.15))
	addVisualLimb(model, hrp, "LeftLeg", Vector3.new(0.75 * s, 1.6 * s, 0.75 * s), CFrame.new(-0.48 * s, -1.75 * s, 0), Color3.fromRGB(36, 42, 56))
	addVisualLimb(model, hrp, "RightLeg", Vector3.new(0.75 * s, 1.6 * s, 0.75 * s), CFrame.new(0.48 * s, -1.75 * s, 0), Color3.fromRGB(36, 42, 56))

	local hum = Instance.new("Humanoid")
	hum.UseJumpPower = true
	hum.WalkSpeed = 16
	hum.JumpPower = 60
	hum.HipHeight = 1.6 * s
	hum.Parent = model

	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(0, 165, 0, 28)
	bb.StudsOffset = Vector3.new(0, 2.5 * s, 0)
	bb.AlwaysOnTop = false
	bb.Parent = head

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundTransparency = 0.3
	lbl.BackgroundColor3 = Color3.fromRGB(16, 19, 26)
	lbl.TextColor3 = color
	lbl.TextScaled = true
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = name
	lbl.Parent = bb

	model.PrimaryPart = hrp
	model.Parent = npcFolder
	hrp:SetNetworkOwner(nil)
	return model
end

local function spawnPatrolBot(
	sessionId: number,
	name: string,
	color: Color3,
	route: { Vector3 },
	queryOpts: any,
	visTag: string,
	useAvoidance: boolean?,
	customGraph: any?,
	customHPA: any?
)
	local graph = customGraph or navGraph
	local hpa = customHPA or hpaGraph
	local rig = createBotRig(name, route[1], color, 1.0)
	local agent = AP.CreateAgent({
		Rig = rig,
		NavGraph = graph,
		HierarchicalGraph = hpa,
		Scheduler = scheduler,
		LocalAvoidance = if useAvoidance ~= false then avoidance else nil,
		Profile = AP.DefaultProfile({
			Radius = 1.2,
			MaxJumpDistance = 15,
			MaxJumpHeight = 7.2,
			MaxDropHeight = 22,
		}),
		MoveSpeed = 16,
	})

	local routeIdx = 2
	agent.PathRecomputed:Connect(function(res)
		if sessionId ~= simSessionId then
			return
		end
		visualizer:DrawPath(res, visTag, color)
	end)
	agent.GoalReached:Connect(function()
		task.delay(0.5, function()
			if sessionId ~= simSessionId then
				return
			end
			routeIdx = (routeIdx % #route) + 1
			agent:MoveTo(route[routeIdx], queryOpts)
		end)
	end)
	agent.Failed:Connect(function()
		task.delay(0.8, function()
			if sessionId ~= simSessionId then
				return
			end
			routeIdx = (routeIdx % #route) + 1
			agent:MoveTo(route[routeIdx], queryOpts)
		end)
	end)

	agent:MoveTo(route[routeIdx], queryOpts)
	table.insert(activeAgents, agent)
	return agent
end

local function startSimulation()
	if isSimulating then
		return
	end
	simSessionId += 1
	local mySession = simSessionId
	isSimulating = true
	table.clear(activeAgents)

	-- 1. Obby Runner #1: Full Sky Obby Course (Ascend -> Hurdle -> Summit -> 3-Tier Drop Gauntlet!)
	spawnPatrolBot(
		mySession,
		"Obby Runner #1",
		Color3.fromRGB(56, 224, 255),
		{ markerPos("ObbyStart"), markerPos("ObbySummit"), markerPos("ObbyFinish") },
		{ Algorithm = "AStar", SmoothPath = true },
		"Path_Obby1",
		false
	)

	-- 2. Obby Runner #2: Classic Parkour Chasm Jump & 8-stud Drop Loop
	spawnPatrolBot(
		mySession,
		"Jump & Drop",
		Color3.fromRGB(90, 255, 140),
		{ markerPos("JumpStart"), markerPos("JumpEnd"), markerPos("DropStart"), markerPos("DropEnd") },
		{ Algorithm = "AStar", SmoothPath = true },
		"Path_Obby2",
		false
	)

	-- 3. Obby Runner #3: Skywalk Mid -> Summit -> Finish -> ObbyStart (Theta*)
	spawnPatrolBot(
		mySession,
		"Sky Theta*",
		Color3.fromRGB(250, 204, 21),
		{ markerPos("ObbyMid"), markerPos("ObbySummit"), markerPos("ObbyFinish"), markerPos("ObbyStart") },
		{ Algorithm = "ThetaStar", SmoothPath = true },
		"Path_Obby3",
		false
	)

	-- 4. Bridge & Maze (Theta* any-angle smoothing)
	spawnPatrolBot(
		mySession,
		"Theta* (Bridge)",
		Color3.fromRGB(125, 211, 252),
		{ markerPos("StartMaze"), markerPos("OverBridgeEnd"), markerPos("UnderBridgeStart") },
		{ Algorithm = "ThetaStar", SmoothPath = true, SmoothCorners = true },
		"Path_Theta",
		true
	)

	-- 5. Dynamic Door Corridor (HPA*)
	spawnPatrolBot(
		mySession,
		"HPA* (Door)",
		Color3.fromRGB(255, 175, 55),
		{ markerPos("DoorStart"), markerPos("DoorEnd") },
		{ Algorithm = "HPA", HierarchicalGraph = hpaGraph, SmoothPath = true },
		"Path_Door",
		true
	)

	-- 6. Hazard Avoidance + OffMeshLink Portal (Bidirectional A*)
	spawnPatrolBot(
		mySession,
		"BiA* (Portal)",
		Color3.fromRGB(240, 100, 255),
		{ markerPos("HazardStart"), markerPos("HazardEnd"), portalA.Position, portalB.Position },
		{ Algorithm = "BidirectionalAStar", SmoothPath = true },
		"Path_Portal",
		true
	)

	-- 7-8. Swarm Bots driven by shared FlowField + LocalAvoidance
	local swarmSpawns = {
		markerPos("SwarmSpawn1"),
		markerPos("SwarmSpawn3"),
	}
	for i, sPos in ipairs(swarmSpawns) do
		local bot = createBotRig("Swarm #" .. tostring(i), sPos, Color3.fromRGB(255, 110, 110), 0.78)
		local agent = AP.CreateAgent({
			Rig = bot,
			NavGraph = navGraph,
			LocalAvoidance = avoidance,
			Profile = AP.DefaultProfile({ Radius = 1.1 }),
			MoveSpeed = 13,
		})
		agent.GoalReached:Connect(function()
			task.delay(1.5, function()
				if mySession ~= simSessionId then
					return
				end
				bot:PivotTo(CFrame.new(sPos + Vector3.new(0, 3, 0)))
				agent:FollowFlowField(swarmField)
			end)
		end)
		agent:FollowFlowField(swarmField)
		table.insert(activeAgents, agent)
	end

	-- 9-11. Three Staggered Mega Obby Racers (12-stage tower Y = 0 -> 50 -> 0)
	local mStart = megaMarkerPos("MegaStart")
	local mCP1 = megaMarkerPos("MegaCheckpoint1")
	local mCP2 = megaMarkerPos("MegaCheckpoint2")
	local mSummit = megaMarkerPos("MegaSummit")
	local mFinish = megaMarkerPos("MegaFinish")

	spawnPatrolBot(
		mySession,
		"Mega Racer #1",
		Color3.fromRGB(34, 211, 238),
		{ mStart, mCP1, mCP2, mSummit, mFinish },
		{ Algorithm = "AStar", SmoothPath = true },
		"Path_Mega1",
		false,
		megaGraph,
		megaHPA
	)
	spawnPatrolBot(
		mySession,
		"Mega Racer #2",
		Color3.fromRGB(232, 121, 249),
		{ mCP1, mCP2, mSummit, mFinish, mStart },
		{ Algorithm = "ThetaStar", SmoothPath = true },
		"Path_Mega2",
		false,
		megaGraph,
		megaHPA
	)
	spawnPatrolBot(
		mySession,
		"Mega Racer #3",
		Color3.fromRGB(250, 204, 21),
		{ mCP2, mSummit, mFinish, mStart, mCP1 },
		{ Algorithm = "HPA", HierarchicalGraph = megaHPA, SmoothPath = true },
		"Path_Mega3",
		false,
		megaGraph,
		megaHPA
	)

	-- DynamicDoor open/close loop demonstrating live MarkDirtyBounds + UpdateDirtyChunks
	task.spawn(function()
		while mySession == simSessionId and door.Parent do
			task.wait(8)
			if mySession ~= simSessionId then
				break
			end
			setDoorOpen(not doorOpen)
		end
	end)

	-- MegaDynamicGate 10s open/close loop on Stage 7 sky-maze
	task.spawn(function()
		while mySession == simSessionId and megaGate.Parent do
			task.wait(10)
			if mySession ~= simSessionId then
				break
			end
			setMegaGateOpen(not megaGateOpen)
		end
	end)

	broadcastState()
end

local function stopSimulation()
	if not isSimulating then
		return
	end
	simSessionId += 1
	isSimulating = false

	for _, agent in ipairs(activeAgents) do
		agent:Destroy()
	end
	table.clear(activeAgents)

	scheduler:Clear()
	npcFolder:ClearAllChildren()

	for _, tag in ipairs(PATH_TAGS) do
		visualizer:Clear(tag)
	end

	if doorOpen then
		setDoorOpen(false)
	end
	if megaGateOpen then
		setMegaGateOpen(false)
	end

	broadcastState()
end

local function teleportPlayerToMegaBalcony(player: Player)
	local char = player.Character
	if not char then
		return
	end
	local specPos = megaMarkerPos("MegaSpectator")
	local lookTarget = Vector3.new(145, 32, -110)
	local cf = CFrame.lookAt(specPos + Vector3.new(0, 3.5, 0), lookTarget)
	char:PivotTo(cf)
end

local function teleportPlayerToBalcony(player: Player)
	local char = player.Character
	if not char then
		return
	end
	local balconyPos = markerPos("SpectatorBalcony")
	local lookTarget = Vector3.new(46, 15, -80)
	local cf = CFrame.lookAt(balconyPos + Vector3.new(0, 3.5, 0), lookTarget)
	char:PivotTo(cf)
end

simAction.OnServerEvent:Connect(function(player: Player, action: any)
	if type(action) ~= "string" then
		return
	end
	if action == "Toggle" then
		if isSimulating then
			stopSimulation()
		else
			startSimulation()
		end
	elseif action == "Start" then
		startSimulation()
	elseif action == "Stop" then
		stopSimulation()
	elseif action == "ToggleDebug" then
		debugEnabled = not debugEnabled
		visualizer:SetEnabled(debugEnabled)
		broadcastState()
	elseif action == "ToggleDoor" then
		setDoorOpen(not doorOpen)
		broadcastState()
	elseif action == "TeleportObby" then
		teleportPlayerToBalcony(player)
	elseif action == "TeleportMegaObby" then
		teleportPlayerToMegaBalcony(player)
	elseif action == "RequestState" then
		broadcastState(player)
	end
end)

Players.PlayerAdded:Connect(function(player)
	broadcastState(player)
end)

broadcastState()
