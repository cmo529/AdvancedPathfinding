--!strict
-- Studio Command Bar script: rebuilds Workspace.MegaObby
-- (10-stage vertical-serpentine 3D parkour tower from Y = 0 -> 50 -> 0).

local CollectionService = game:GetService("CollectionService")

local oldMega = workspace:FindFirstChild("MegaObby")
if oldMega then
	oldMega:Destroy()
end

local mega = Instance.new("Folder")
mega.Name = "MegaObby"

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
	p.Parent = mega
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
	w.Parent = mega
	return w
end

local function makeSupport(name: string, topCenter: Vector3, height: number)
	if height <= 0.5 then
		return
	end
	makePart(
		name,
		Vector3.new(topCenter.X, topCenter.Y - height * 0.5, topCenter.Z),
		Vector3.new(1.4, height, 1.4),
		Color3.fromRGB(48, 54, 68),
		Enum.Material.Metal,
		{ CanCollide = false, Transparency = 0.45 }
	)
end

local function makeHurdle(name: string, centerXZ: Vector3, deckTopY: number, width: number)
	makePart(name, Vector3.new(centerXZ.X, deckTopY + 1.4, centerXZ.Z), Vector3.new(width, 2.8, 1.2), Color3.fromRGB(244, 63, 94), Enum.Material.Neon)
end

local cStart = Color3.fromRGB(34, 211, 238)
local cStep = Color3.fromRGB(14, 165, 233)
local cDeck = Color3.fromRGB(59, 130, 246)
local cBeam = Color3.fromRGB(99, 102, 241)
local cIsland = Color3.fromRGB(129, 140, 248)
local cLavaDeck = Color3.fromRGB(71, 85, 105)
local cMazeWall = Color3.fromRGB(100, 116, 139)
local cCP = Color3.fromRGB(16, 185, 129)
local cCanyon = Color3.fromRGB(139, 92, 246)
local cSkyMaze = Color3.fromRGB(168, 85, 247)
local cSpire = Color3.fromRGB(217, 70, 239)
local cSummit = Color3.fromRGB(250, 204, 21)
local cDrop = Color3.fromRGB(249, 115, 22)

-- Stage 1: Grand Entrance Archway & Ascending Step-Up Staircase (Y = 0 -> 14.5)
makePart("ArchPostL", Vector3.new(82.5, 5, -24), Vector3.new(1.5, 10, 1.5), cStart, Enum.Material.Neon, { CanCollide = false })
makePart("ArchPostR", Vector3.new(93.5, 5, -24), Vector3.new(1.5, 10, 1.5), cStart, Enum.Material.Neon, { CanCollide = false })
makePart("ArchTop", Vector3.new(88, 10.5, -24), Vector3.new(12.5, 1.5, 1.5), cStart, Enum.Material.Neon, { CanCollide = false })

makeWedge("MegaEntryRamp", Vector3.new(88, 2, -32), Vector3.new(8, 4, 8), 180, cStart, Enum.Material.Concrete)
makePart("MegaPad1A", Vector3.new(88, 2, -40), Vector3.new(8, 4, 8), cStart, Enum.Material.SmoothPlastic)
makePart("MegaStep1B", Vector3.new(88, 3.75, -50), Vector3.new(8, 7.5, 8), cStep, Enum.Material.SmoothPlastic)
makePart("MegaStep1C", Vector3.new(88, 5.5, -58), Vector3.new(8, 11, 8), cStep, Enum.Material.SmoothPlastic)
makePart("MegaStep1D", Vector3.new(88, 7.25, -68), Vector3.new(8, 14.5, 8), cDeck, Enum.Material.SmoothPlastic)

-- Stage 2: Laser Hurdle Gauntlet (Y = 14.5)
makePart("MegaHurdleDeck2", Vector3.new(88, 13.75, -94), Vector3.new(8, 1.5, 44), cDeck, Enum.Material.Metal)
makeSupport("Sup2A", Vector3.new(88, 13, -82), 13)
makeSupport("Sup2B", Vector3.new(88, 13, -106), 13)
makeHurdle("MegaHurdle2A", Vector3.new(88, 0, -84), 14.5, 8)
makeHurdle("MegaHurdle2B", Vector3.new(88, 0, -96), 14.5, 8)
makeHurdle("MegaHurdle2C", Vector3.new(88, 0, -108), 14.5, 8)

-- Stage 3: Narrow Sky-Beam & Staggered Side-Hop Islands (Y = 14.5 -> 17.5)
makePart("MegaBeam3", Vector3.new(88, 13.75, -128), Vector3.new(6, 1.5, 20), cBeam, Enum.Material.Metal)
makeSupport("Sup3Beam", Vector3.new(88, 13, -134), 13)
makePart("MegaIsland3A", Vector3.new(96, 15.25, -148), Vector3.new(8, 1.5, 8), cIsland)
makeSupport("Sup3A", Vector3.new(96, 14.5, -148), 14.5)
makePart("MegaIsland3B", Vector3.new(84, 16.75, -160), Vector3.new(8, 1.5, 8), cIsland)
makeSupport("Sup3B", Vector3.new(84, 16, -160), 16)
makePart("MegaIsland3C", Vector3.new(96, 16.75, -172), Vector3.new(8, 1.5, 8), cIsland)
makeSupport("Sup3C", Vector3.new(96, 16, -172), 16)

-- Stage 4: Elevated Sky-Lava Split Deck & Mini-Maze (Y = 17.5)
makePart("MegaLavaDeck4", Vector3.new(128, 16.75, -180), Vector3.new(48, 1.5, 24), cLavaDeck, Enum.Material.Concrete)
makeSupport("Sup4A", Vector3.new(112, 16, -180), 16)
makeSupport("Sup4B", Vector3.new(144, 16, -180), 16)
local skyLava = makePart("MegaSkyLava", Vector3.new(128, 17.55, -180), Vector3.new(32, 0.1, 8), Color3.fromRGB(239, 68, 35), Enum.Material.CrackedLava)
skyLava:SetAttribute("NavCost", 18)
CollectionService:AddTag(skyLava, "NavCost_Hazard")
makePart("MegaMaze4WallA", Vector3.new(120, 20.5, -172), Vector3.new(2, 6, 8), cMazeWall, Enum.Material.Brick)
makePart("MegaMaze4WallB", Vector3.new(136, 20.5, -172), Vector3.new(2, 6, 8), cMazeWall, Enum.Material.Brick)

-- Stage 5: East-Rising Ramp to Checkpoint 1 (Y = 17.5 -> 24)
makeWedge("MegaRamp5", Vector3.new(160, 20.75, -180), Vector3.new(12, 6.5, 16), 90, cCP, Enum.Material.Concrete)
makePart("MegaCP1Deck", Vector3.new(176, 23.25, -180), Vector3.new(16, 1.5, 16), cCP, Enum.Material.Neon)
makeSupport("Sup5CP1", Vector3.new(176, 22.5, -180), 22.5)

-- Stage 6: 6-Island Zig-Zag Canyon Run (Y = 24 -> 32)
local canyonDefs = {
	{ "MegaCanyon6A", Vector3.new(180, 26.25, -160), Vector3.new(8, 1.5, 8) },
	{ "MegaCanyon6B", Vector3.new(168, 24.75, -148), Vector3.new(8, 1.5, 8) },
	{ "MegaCanyon6C", Vector3.new(180, 28.25, -136), Vector3.new(8, 1.5, 8) },
	{ "MegaCanyon6D", Vector3.new(168, 28.25, -124), Vector3.new(8, 1.5, 8) },
	{ "MegaCanyon6E", Vector3.new(180, 31.25, -112), Vector3.new(8, 1.5, 8) },
	{ "MegaCanyon6F", Vector3.new(172, 31.25, -96), Vector3.new(16, 1.5, 12) },
}
for _, def in ipairs(canyonDefs) do
	makePart(def[1], def[2], def[3], cCanyon)
	makeSupport("Sup_" .. def[1], def[2] - Vector3.new(0, 0.75, 0), def[2].Y - 0.75)
end

-- Stage 7: Elevated Sky-Maze with Dynamic Energy Gate (Y = 32)
makePart("MegaMazeDeck7", Vector3.new(170, 31.25, -69), Vector3.new(32, 1.5, 42), cSkyMaze, Enum.Material.Concrete)
makeSupport("Sup7A", Vector3.new(158, 30.5, -69), 30.5)
makeSupport("Sup7B", Vector3.new(182, 30.5, -69), 30.5)
makePart("MegaWall7L", Vector3.new(160, 36, -70), Vector3.new(12, 8, 2), cMazeWall, Enum.Material.Brick)
makePart("MegaWall7R", Vector3.new(177, 36, -70), Vector3.new(6, 8, 2), cMazeWall, Enum.Material.Brick)
local megaGate = makePart("MegaDynamicGate", Vector3.new(170, 36, -70), Vector3.new(8, 8, 2), Color3.fromRGB(220, 38, 38), Enum.Material.ForceField)
megaGate.Transparency = 0.25
makePart("MegaWall7Baffle", Vector3.new(180, 36, -58), Vector3.new(12, 8, 2), cMazeWall, Enum.Material.Brick)

-- Stage 8: Warp Portal Spire (Off-Mesh Link Y = 32 -> 40)
local mpA = makePart("MegaPortalA", Vector3.new(168, 32.25, -52), Vector3.new(5, 0.5, 5), Color3.fromRGB(34, 211, 238), Enum.Material.Neon, { CanCollide = false, Transparency = 0.15 })
makePart("MegaSpirePad", Vector3.new(128, 39.25, -44), Vector3.new(12, 1.5, 12), cSpire, Enum.Material.SmoothPlastic)
makeSupport("Sup8Spire", Vector3.new(128, 38.5, -44), 38.5)
local mpB = makePart("MegaPortalB", Vector3.new(128, 40.25, -44), Vector3.new(5, 0.5, 5), Color3.fromRGB(232, 121, 249), Enum.Material.Neon, { CanCollide = false, Transparency = 0.15 })
mpA.CastShadow = false
mpB.CastShadow = false

-- Stage 9: High-Altitude Sky-Spiral & Dual-Hurdle Bridge (Y = 40 -> 50)
makePart("MegaSpiral9A", Vector3.new(128, 42.75, -60), Vector3.new(8, 1.5, 8), cSpire)
makeSupport("Sup9A", Vector3.new(128, 42, -60), 42)
makePart("MegaSpiral9B", Vector3.new(140, 46.25, -72), Vector3.new(8, 1.5, 8), cSpire)
makeSupport("Sup9B", Vector3.new(140, 45.5, -72), 45.5)
makePart("MegaSpiral9CDeck", Vector3.new(140, 46.25, -94), Vector3.new(8, 1.5, 36), Color3.fromRGB(192, 38, 211), Enum.Material.Metal)
makeSupport("Sup9C", Vector3.new(140, 45.5, -98), 45.5)
makeHurdle("MegaHurdle9A", Vector3.new(140, 0, -88), 47, 8)
makeHurdle("MegaHurdle9B", Vector3.new(140, 0, -100), 47, 8)

makePart("MegaSummit", Vector3.new(128, 49.25, -124), Vector3.new(16, 1.5, 16), cSummit, Enum.Material.Neon)
makeSupport("SupSummit", Vector3.new(128, 48.5, -124), 48.5)

-- Stage 10: 5-Tier Sky-Drop Freefall Gauntlet (Y = 50 -> 0)
local dropDefs = {
	{ "MegaDrop10A", Vector3.new(112, 39.25, -124), cDrop },
	{ "MegaDrop10B", Vector3.new(112, 29.25, -112), Color3.fromRGB(234, 88, 12) },
	{ "MegaDrop10C", Vector3.new(124, 19.25, -112), Color3.fromRGB(217, 70, 6) },
	{ "MegaDrop10D", Vector3.new(124, 9.25, -100), Color3.fromRGB(194, 65, 12) },
}
for _, def in ipairs(dropDefs) do
	makePart(def[1], def[2], Vector3.new(8, 1.5, 8), def[3])
	makeSupport("Sup_" .. def[1], def[2] - Vector3.new(0, 0.75, 0), def[2].Y - 0.75)
end
makePart("MegaFinishPad", Vector3.new(124, 0.05, -84), Vector3.new(16, 0.1, 16), Color3.fromRGB(34, 197, 94), Enum.Material.Neon, { CanCollide = false })

-- Elevated Spectator Sky-Deck
makePart("MegaSpectator", Vector3.new(112, 33.5, -76), Vector3.new(14, 1, 14), Color3.fromRGB(30, 41, 59), Enum.Material.Metal)
makePart("SpecRailN", Vector3.new(112, 35.5, -82.8), Vector3.new(14, 3, 0.4), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePart("SpecRailS", Vector3.new(112, 35.5, -69.2), Vector3.new(14, 3, 0.4), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePart("SpecRailE", Vector3.new(118.8, 35.5, -76), Vector3.new(0.4, 3, 14), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makePart("SpecRailW", Vector3.new(105.2, 35.5, -76), Vector3.new(0.4, 3, 14), Color3.fromRGB(148, 163, 184), Enum.Material.Glass, { Transparency = 0.55 })
makeSupport("SupSpec", Vector3.new(112, 33, -76), 33)

-- Named Markers Folder
local markers = Instance.new("Folder")
markers.Name = "Markers"
markers.Parent = mega

local markerDefs = {
	MegaStart = Vector3.new(88, 0.5, -24),
	MegaCheckpoint1 = Vector3.new(176, 24.5, -180),
	MegaCheckpoint2 = Vector3.new(128, 40.5, -44),
	MegaSummit = Vector3.new(128, 50.5, -124),
	MegaFinish = Vector3.new(124, 0.5, -84),
	MegaSpectator = Vector3.new(112, 34.5, -76),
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

mega.Parent = workspace
print("[BuildMegaObby] Created Workspace.MegaObby")
