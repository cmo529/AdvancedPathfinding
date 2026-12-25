--!strict
-- Reproducible Studio builder script for the expanded 144x144 Workspace.BossArena.
-- Paste into Roblox Studio Command Bar (Edit mode) to rebuild the arena cleanly.

local old = workspace:FindFirstChild("BossArena")
if old then
	old:Destroy()
end

local arena = Instance.new("Model")
arena.Name = "BossArena"

local function makePart(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, collide: boolean, query: boolean, touch: boolean, transparency: number?, impassable: boolean?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.CanCollide = collide
	p.CanQuery = query
	p.CanTouch = touch
	p.Transparency = transparency or 0
	if shape then p.Shape = shape end
	if impassable then
		p:SetAttribute("NavImpassable", true)
	end
	p.Parent = arena
	return p
end

local function makeWedge(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material): WedgePart
	local w = Instance.new("WedgePart")
	w.Name = name
	w.Anchored = true
	w.Size = size
	w.CFrame = cf
	w.Color = color
	w.Material = material
	w.CanCollide = true
	w.CanQuery = true
	w.CanTouch = true
	w.Parent = arena
	return w
end

local WALL_COLOR = Color3.fromRGB(22, 24, 32)
local TRIM_COLOR = Color3.fromRGB(220, 38, 38)
local FLOOR_COLOR = Color3.fromRGB(28, 31, 42)
local PILLAR_COLOR = Color3.fromRGB(34, 38, 50)
local LEDGE_COLOR = Color3.fromRGB(48, 56, 74)
local GLASS_COLOR = Color3.fromRGB(148, 210, 245)

-- Perimeter Walls (144x144 interior: X in [-72,72], Z in [-160,-16], center (0,0,-88), Height=36, Thickness=4)
makePart("WallN", Vector3.new(152, 36, 4), CFrame.new(0, 18, -162), WALL_COLOR, Enum.Material.SmoothPlastic, true, true, true, 0, true)
makePart("WallS", Vector3.new(152, 36, 4), CFrame.new(0, 18, -14), WALL_COLOR, Enum.Material.SmoothPlastic, true, true, true, 0, true)
makePart("WallW", Vector3.new(4, 36, 152), CFrame.new(-74, 18, -88), WALL_COLOR, Enum.Material.SmoothPlastic, true, true, true, 0, true)
makePart("WallE", Vector3.new(4, 36, 152), CFrame.new(74, 18, -88), WALL_COLOR, Enum.Material.SmoothPlastic, true, true, true, 0, true)

makePart("TrimN", Vector3.new(152, 0.5, 4.2), CFrame.new(0, 36.25, -162), TRIM_COLOR, Enum.Material.Neon, false, false, false, 0, false)
makePart("TrimS", Vector3.new(152, 0.5, 4.2), CFrame.new(0, 36.25, -14), TRIM_COLOR, Enum.Material.Neon, false, false, false, 0, false)
makePart("TrimW", Vector3.new(4.2, 0.5, 152), CFrame.new(-74, 36.25, -88), TRIM_COLOR, Enum.Material.Neon, false, false, false, 0, false)
makePart("TrimE", Vector3.new(4.2, 0.5, 152), CFrame.new(74, 36.25, -88), TRIM_COLOR, Enum.Material.Neon, false, false, false, 0, false)

makePart("ArenaFloor", Vector3.new(144, 0.08, 144), CFrame.new(0, 0.04, -88), FLOOR_COLOR, Enum.Material.Slate, false, false, false, 0, false)
makePart("CenterRing", Vector3.new(0.06, 44, 44), CFrame.new(0, 0.09, -88) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(220, 48, 58), Enum.Material.Neon, false, false, false, 0.78, false, Enum.PartType.Cylinder)
makePart("OuterRing", Vector3.new(0.05, 96, 96), CFrame.new(0, 0.08, -88) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(72, 165, 220), Enum.Material.Neon, false, false, false, 0.85, false, Enum.PartType.Cylinder)

local pillarCoords = {
	Vector3.new(-30, 14, -118),
	Vector3.new(30, 14, -118),
	Vector3.new(-30, 14, -58),
	Vector3.new(30, 14, -58),
}
for i, pos in ipairs(pillarCoords) do
	makePart("CoverPillar" .. i, Vector3.new(8, 28, 8), CFrame.new(pos), PILLAR_COLOR, Enum.Material.SmoothPlastic, true, true, true, 0, true)
	makePart("PillarCap" .. i, Vector3.new(8.6, 0.5, 8.6), CFrame.new(pos.X, 28.25, pos.Z), TRIM_COLOR, Enum.Material.Neon, false, false, false, 0, false)
end

makePart("EscapeLedge1", Vector3.new(10, 5, 16), CFrame.new(-52, 2.5, -88), LEDGE_COLOR, Enum.Material.Concrete, true, true, true, 0, false)
makeWedge("EscapeRamp1", Vector3.new(10, 5, 12), CFrame.new(-52, 2.5, -74) * CFrame.Angles(0, math.pi, 0), LEDGE_COLOR, Enum.Material.Concrete)
makePart("EscapeLedge2", Vector3.new(10, 5, 16), CFrame.new(52, 2.5, -88), LEDGE_COLOR, Enum.Material.Concrete, true, true, true, 0, false)
makeWedge("EscapeRamp2", Vector3.new(10, 5, 12), CFrame.new(52, 2.5, -74) * CFrame.Angles(0, math.pi, 0), LEDGE_COLOR, Enum.Material.Concrete)

makePart("BossSpectator", Vector3.new(24, 1, 12), CFrame.new(0, 41.5, -4), Color3.fromRGB(36, 44, 62), Enum.Material.Metal, true, true, true, 0, true)
makePart("SpecGlassN", Vector3.new(24, 3, 0.4), CFrame.new(0, 43.5, -9.8), GLASS_COLOR, Enum.Material.Glass, true, true, true, 0.65, true)
makePart("SpecGlassS", Vector3.new(24, 3, 0.4), CFrame.new(0, 43.5, 1.8), GLASS_COLOR, Enum.Material.Glass, true, true, true, 0.65, true)
makePart("SpecGlassW", Vector3.new(0.4, 3, 12), CFrame.new(-11.8, 43.5, -4), GLASS_COLOR, Enum.Material.Glass, true, true, true, 0.65, true)
makePart("SpecGlassE", Vector3.new(0.4, 3, 12), CFrame.new(11.8, 43.5, -4), GLASS_COLOR, Enum.Material.Glass, true, true, true, 0.65, true)

local markers = Instance.new("Folder")
markers.Name = "Markers"
markers.Parent = arena
local function makeMarker(name: string, pos: Vector3)
	local m = Instance.new("Part")
	m.Name = name
	m.Anchored = true
	m.Size = Vector3.new(2, 1, 2)
	m.Position = pos
	m.Transparency = 1
	m.CanCollide = false
	m.CanQuery = false
	m.CanTouch = false
	m.Parent = markers
end
makeMarker("BossSpawn", Vector3.new(0, 0.5, -88))
makeMarker("PlayerSpawn", Vector3.new(0, 0.5, -48))
makeMarker("BossSpectator", Vector3.new(0, 42.5, -4))

arena.Parent = workspace
print("[BuildBossArena] Created expanded 144x144 BossArena.")
