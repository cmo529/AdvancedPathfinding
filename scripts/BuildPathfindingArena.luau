--!strict
-- Studio Command Bar script: rebuilds Workspace.PathfindingArena
-- (West Maze, Multi-Layer Bridge, Hazard Zone, Dynamic Door, Classic Jump/Drop,
--  5-stage Sky Obby, Portals, Spectator Balcony, and Markers).

local CollectionService = game:GetService("CollectionService")

local oldArena = workspace:FindFirstChild("PathfindingArena")
if oldArena then
	oldArena:Destroy()
end

local arena = Instance.new("Folder")
arena.Name = "PathfindingArena"

local function makePart(name: string, pos: Vector3, size: Vector3, color: Color3, material: Enum.Material?, opts: { [string]: any }?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Position = pos
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if opts then
		for k, v in pairs(opts) do
			(p :: any)[k] = v
		end
	end
	p.Parent = arena
	return p
end

local function makeWedge(name: string, pos: Vector3, size: Vector3, rotY: number, color: Color3, material: Enum.Material?): WedgePart
	local w = Instance.new("WedgePart")
	w.Name = name
	w.Anchored = true
	w.CFrame = CFrame.new(pos) * CFrame.Angles(0, math.rad(rotY), 0)
	w.Size = size
	w.Color = color
	w.Material = material or Enum.Material.Concrete
	w.TopSurface = Enum.SurfaceType.Smooth
	w.BottomSurface = Enum.SurfaceType.Smooth
	w.Parent = arena
	return w
end

local function makePillarSupport(name: string, topCenter: Vector3, height: number, color: Color3)
	makePart(name, Vector3.new(topCenter.X, topCenter.Y - height * 0.5, topCenter.Z), Vector3.new(1.2, height, 1.2), color, Enum.Material.Metal, { CanCollide = false, Transparency = 0.5 })
end

local wallColor = Color3.fromRGB(64, 70, 84)
local mazeColor = Color3.fromRGB(92, 114, 146)
local bridgeColor = Color3.fromRGB(168, 144, 112)
local rampColor = Color3.fromRGB(140, 125, 102)
local jumpColor = Color3.fromRGB(72, 178, 136)
local dropColor = Color3.fromRGB(206, 132, 68)
local obbyAscendColor = Color3.fromRGB(56, 189, 248)
local obbyIslandColor = Color3.fromRGB(129, 140, 248)
local obbySummitColor = Color3.fromRGB(250, 204, 21)
local obbyDropColor = Color3.fromRGB(249, 115, 22)
local supportColor = Color3.fromRGB(50, 56, 68)

-- Outer perimeter walls (X in [-66, 66], Z in [-144, -14])
makePart("WallNorth", Vector3.new(0, 5, -145), Vector3.new(136, 10, 2), wallColor, Enum.Material.Concrete)
makePart("WallSouth", Vector3.new(0, 5, -13), Vector3.new(136, 10, 2), wallColor, Enum.Material.Concrete)
makePart("WallWest", Vector3.new(-67, 5, -79), Vector3.new(2, 10, 134), wallColor, Enum.Material.Concrete)
makePart("WallEast", Vector3.new(67, 5, -79), Vector3.new(2, 10, 134), wallColor, Enum.Material.Concrete)

-- West Maze / Corridor section
makePart("MazeWall1", Vector3.new(-41, 4, -34), Vector3.new(30, 8, 2), mazeColor, Enum.Material.Brick)
makePart("MazeWall2", Vector3.new(-34, 4, -48), Vector3.new(32, 8, 2), mazeColor, Enum.Material.Brick)
makePart("MazeDivider", Vector3.new(-17, 4, -43), Vector3.new(2, 8, 30), mazeColor, Enum.Material.Brick)

-- Center Multi-Layer Overpass / Bridge (deck top Y = 10.75, underpass Y = 0)
makePart("BridgeDeck", Vector3.new(0, 10, -50), Vector3.new(12, 1.5, 16), bridgeColor, Enum.Material.WoodPlanks)
makePart("BridgePillarSW", Vector3.new(-5.5, 4.625, -42.5), Vector3.new(1, 9.25, 1), wallColor, Enum.Material.Concrete)
makePart("BridgePillarSE", Vector3.new(5.5, 4.625, -42.5), Vector3.new(1, 9.25, 1), wallColor, Enum.Material.Concrete)
makePart("BridgePillarNW", Vector3.new(-5.5, 4.625, -57.5), Vector3.new(1, 9.25, 1), wallColor, Enum.Material.Concrete)
makePart("BridgePillarNE", Vector3.new(5.5, 4.625, -57.5), Vector3.new(1, 9.25, 1), wallColor, Enum.Material.Concrete)
makePart("BridgeRailW", Vector3.new(-5.75, 11.75, -50), Vector3.new(0.5, 2, 16), wallColor, Enum.Material.Metal)
makePart("BridgeRailE", Vector3.new(5.75, 11.75, -50), Vector3.new(0.5, 2, 16), wallColor, Enum.Material.Metal)
makeWedge("BridgeRampSouth", Vector3.new(0, 5.375, -32), Vector3.new(12, 10.75, 20), 180, rampColor, Enum.Material.Concrete)
makeWedge("BridgeRampNorth", Vector3.new(0, 5.375, -68), Vector3.new(12, 10.75, 20), 0, rampColor, Enum.Material.Concrete)

-- High-Cost Hazard Zone (North-Center, X in [-14, 14], Z in [-106, -86])
local hazard = makePart("HazardZone", Vector3.new(0, 0.05, -96), Vector3.new(28, 0.1, 20), Color3.fromRGB(235, 86, 40), Enum.Material.CrackedLava)
hazard:SetAttribute("NavCost", 15)
CollectionService:AddTag(hazard, "NavCost_Hazard")

-- Dynamic Barrier Door Corridor (West-North)
makePart("DoorWallLeft", Vector3.new(-48, 4, -82), Vector3.new(16, 8, 2), wallColor, Enum.Material.Concrete)
makePart("DoorWallRight", Vector3.new(-26, 4, -82), Vector3.new(12, 8, 2), wallColor, Enum.Material.Concrete)
local door = makePart("DynamicDoor", Vector3.new(-36, 4, -82), Vector3.new(8, 8, 2), Color3.fromRGB(210, 55, 65), Enum.Material.ForceField)
door.Transparency = 0.25

-- Dedicated Classic Parkour Section (X = 28)
makeWedge("JumpRampA", Vector3.new(28, 2.5, -23), Vector3.new(8, 5, 10), 180, jumpColor, Enum.Material.Concrete)
makePart("JumpPlatformA", Vector3.new(28, 2.5, -32), Vector3.new(8, 5, 8), jumpColor, Enum.Material.SmoothPlastic)
makePart("JumpPlatformB", Vector3.new(28, 2.5, -48), Vector3.new(8, 5, 8), jumpColor, Enum.Material.SmoothPlastic)
makeWedge("DropRampSouth", Vector3.new(28, 4, -68), Vector3.new(8, 8, 16), 180, dropColor, Enum.Material.Concrete)
makePart("DropPlatform", Vector3.new(28, 4, -80), Vector3.new(8, 8, 8), dropColor, Enum.Material.SmoothPlastic)

-- Multi-Stage Sky Obby Course (East Wing, Y = 0 -> 24 -> 0)
makeWedge("ObbyEntryRamp", Vector3.new(48, 2, -18), Vector3.new(8, 4, 8), 180, obbyAscendColor, Enum.Material.Concrete)
makePart("ObbyStartPad", Vector3.new(48, 2, -26), Vector3.new(8, 4, 8), obbyAscendColor, Enum.Material.SmoothPlastic)
makePart("ObbyStep1", Vector3.new(48, 3.75, -36), Vector3.new(8, 7.5, 8), Color3.fromRGB(45, 165, 230), Enum.Material.SmoothPlastic)
makePart("ObbyStep2", Vector3.new(48, 5.5, -44), Vector3.new(8, 11, 8), Color3.fromRGB(35, 140, 210), Enum.Material.SmoothPlastic)

makePart("ObbyIsland1", Vector3.new(56, 11.75, -56), Vector3.new(8, 1.5, 8), obbyIslandColor, Enum.Material.SmoothPlastic)
makePillarSupport("ObbyIsland1Sup", Vector3.new(56, 11, -56), 11, supportColor)
makePart("ObbyIsland2", Vector3.new(48, 13.25, -68), Vector3.new(8, 1.5, 8), obbyIslandColor, Enum.Material.SmoothPlastic)
makePillarSupport("ObbyIsland2Sup", Vector3.new(48, 12.5, -68), 12.5, supportColor)
makePart("ObbyIsland3", Vector3.new(56, 11.75, -80), Vector3.new(8, 1.5, 8), obbyIslandColor, Enum.Material.SmoothPlastic)
makePillarSupport("ObbyIsland3Sup", Vector3.new(56, 11, -80), 11, supportColor)
makePart("ObbyIsland4", Vector3.new(48, 14.25, -92), Vector3.new(8, 1.5, 8), obbyIslandColor, Enum.Material.SmoothPlastic)
makePillarSupport("ObbyIsland4Sup", Vector3.new(48, 13.5, -92), 13.5, supportColor)

makePart("ObbyHurdleDeck", Vector3.new(48, 14.25, -106), Vector3.new(8, 1.5, 20), Color3.fromRGB(99, 102, 241), Enum.Material.Metal)
makePillarSupport("ObbyHurdleSup", Vector3.new(48, 13.5, -112), 13.5, supportColor)
makePart("ObbyHurdle1", Vector3.new(48, 16.4, -104), Vector3.new(8, 2.8, 1.2), Color3.fromRGB(244, 63, 94), Enum.Material.Neon)

makePart("ObbyPillarA", Vector3.new(48, 17.25, -124), Vector3.new(8, 1.5, 8), Color3.fromRGB(168, 85, 247), Enum.Material.SmoothPlastic)
makePillarSupport("ObbyPillarASup", Vector3.new(48, 16.5, -124), 16.5, supportColor)
makePart("ObbyPillarB", Vector3.new(36, 20.25, -124), Vector3.new(8, 1.5, 8), Color3.fromRGB(217, 70, 239), Enum.Material.SmoothPlastic)
makePillarSupport("ObbyPillarBSup", Vector3.new(36, 19.5, -124), 19.5, supportColor)
makePart("ObbySummit", Vector3.new(20, 23.25, -124), Vector3.new(12, 1.5, 12), obbySummitColor, Enum.Material.Neon)
makePillarSupport("ObbySummitSup", Vector3.new(20, 22.5, -124), 22.5, supportColor)

makePart("DropTier1", Vector3.new(20, 16.25, -112), Vector3.new(8, 1.5, 8), obbyDropColor, Enum.Material.SmoothPlastic)
makePillarSupport("DropTier1Sup", Vector3.new(20, 15.5, -112), 15.5, supportColor)
makePart("DropTier2", Vector3.new(20, 9.25, -100), Vector3.new(8, 1.5, 8), Color3.fromRGB(234, 88, 12), Enum.Material.SmoothPlastic)
makePillarSupport("DropTier2Sup", Vector3.new(20, 8.5, -100), 8.5, supportColor)
makePart("ObbyFinishPad", Vector3.new(20, 0.05, -88), Vector3.new(8, 0.1, 8), Color3.fromRGB(34, 197, 94), Enum.Material.Neon, { CanCollide = false })

-- Elevated Spectator Balcony
makePart("SpectatorBalcony", Vector3.new(8, 17.5, -72), Vector3.new(10, 1, 10), Color3.fromRGB(30, 41, 59), Enum.Material.Metal)
makePart("BalconyRailE", Vector3.new(12.75, 19.5, -72), Vector3.new(0.4, 3, 10), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePart("BalconyRailN", Vector3.new(8, 19.5, -76.75), Vector3.new(10, 3, 0.4), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePart("BalconyRailS", Vector3.new(8, 19.5, -67.25), Vector3.new(10, 3, 0.4), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePart("BalconyRailW", Vector3.new(3.25, 19.5, -72), Vector3.new(0.4, 3, 10), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePillarSupport("BalconySup", Vector3.new(8, 17, -72), 17, supportColor)

-- Off-Mesh Link Portal Pads
local portalA = makePart("PortalA", Vector3.new(-44, 0.25, -132), Vector3.new(5, 0.5, 5), Color3.fromRGB(40, 220, 255), Enum.Material.Neon, { CanCollide = false, Transparency = 0.15 })
local portalB = makePart("PortalB", Vector3.new(56, 0.25, -132), Vector3.new(5, 0.5, 5), Color3.fromRGB(235, 70, 255), Enum.Material.Neon, { CanCollide = false, Transparency = 0.15 })
portalA.CastShadow = false
portalB.CastShadow = false

-- Named Markers Folder
local markers = Instance.new("Folder")
markers.Name = "Markers"
markers.Parent = arena

local markerDefs = {
	StartMaze = Vector3.new(-48, 0.5, -24),
	EndMaze = Vector3.new(-48, 0.5, -58),
	UnderBridgeStart = Vector3.new(-12, 0.5, -50),
	UnderBridgeEnd = Vector3.new(12, 0.5, -50),
	OverBridgeStart = Vector3.new(0, 0.5, -18),
	OverBridgeEnd = Vector3.new(0, 0.5, -81),
	JumpStart = Vector3.new(28, 5.5, -32),
	JumpEnd = Vector3.new(28, 5.5, -48),
	DropStart = Vector3.new(28, 8.5, -80),
	DropEnd = Vector3.new(28, 0.5, -92),
	HazardStart = Vector3.new(-20, 0.5, -96),
	HazardEnd = Vector3.new(20, 0.5, -96),
	DoorStart = Vector3.new(-36, 0.5, -72),
	DoorEnd = Vector3.new(-36, 0.5, -92),
	SwarmGoal = Vector3.new(56, 0.5, -132),
	SwarmSpawn1 = Vector3.new(-10, 0.5, -132),
	SwarmSpawn2 = Vector3.new(0, 0.5, -134),
	SwarmSpawn3 = Vector3.new(10, 0.5, -132),
	ObbyStart = Vector3.new(48, 4.5, -26),
	ObbyMid = Vector3.new(48, 15.5, -92),
	ObbySummit = Vector3.new(20, 24.5, -124),
	ObbyFinish = Vector3.new(20, 0.5, -88),
	SpectatorBalcony = Vector3.new(8, 18.5, -72),
}

for mName, mPos in pairs(markerDefs) do
	local mp = Instance.new("Part")
	mp.Name = mName
	mp.Anchored = true
	mp.CanCollide = false
	mp.CanQuery = false
	mp.CanTouch = false
	mp.CastShadow = false
	mp.Size = Vector3.new(1.5, 1, 1.5)
	mp.Position = mPos
	mp.Color = Color3.fromRGB(255, 240, 120)
	mp.Material = Enum.Material.Neon
	mp.Transparency = 0.65
	mp.Parent = markers
end

arena.Parent = workspace
print("[BuildPathfindingArena] Created Workspace.PathfindingArena")
