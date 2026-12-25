--!strict
--[[
	AdvancedPathfinding.Debug.DebugVisualizer
	Zero-physics debug rendering using HandleAdornments attached to a single anchor Part.
	Visualizes NavGraph nodes/layers/edges, HierarchicalGraph portals, paths, and FlowFields.
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)

type PathResult = Types.PathResult
type ActionType = Types.ActionType

local ACTION_COLORS: { [ActionType]: Color3 } = {
	Walk = Color3.fromRGB(60, 235, 110),
	Jump = Color3.fromRGB(45, 220, 255),
	Drop = Color3.fromRGB(255, 145, 45),
	Link = Color3.fromRGB(235, 80, 255),
	Climb = Color3.fromRGB(255, 230, 70),
}

local DebugVisualizer = {}
DebugVisualizer.__index = DebugVisualizer

function DebugVisualizer.new(options: { Enabled: boolean?, FolderName: string? }?)
	local opts = options or {}
	local folderName = opts.FolderName or "__PathfindingDebug"
	local existing = workspace:FindFirstChild(folderName)
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = folderName
		folder.Parent = workspace
	end

	local anchor = folder:FindFirstChild("Anchor") :: Part?
	if not anchor then
		local p = Instance.new("Part")
		p.Name = "Anchor"
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Transparency = 1
		p.Size = Vector3.new(1, 1, 1)
		p.Position = Vector3.zero
		p.Parent = folder
		anchor = p
	end

	local self = setmetatable({
		Enabled = if opts.Enabled ~= nil then opts.Enabled else true,
		Folder = folder,
		Anchor = anchor :: Part,
		_tags = {} :: { [string]: { Instance } },
	}, DebugVisualizer)
	return self
end

function DebugVisualizer:_register(tag: string, inst: Instance)
	local list = self._tags[tag]
	if not list then
		list = {}
		self._tags[tag] = list
	end
	table.insert(list, inst)
end

function DebugVisualizer:_drawSphere(tag: string, pos: Vector3, radius: number, color: Color3, transparency: number?)
	local ad = Instance.new("SphereHandleAdornment")
	ad.Adornee = self.Anchor
	ad.CFrame = CFrame.new(pos)
	ad.Radius = radius
	ad.Color3 = color
	ad.Transparency = transparency or 0.25
	ad.AlwaysOnTop = false
	ad.ZIndex = 1
	ad.Visible = self.Enabled
	ad.Parent = self.Folder
	self:_register(tag, ad)
end

function DebugVisualizer:_drawLine(tag: string, posA: Vector3, posB: Vector3, thickness: number, color: Color3, transparency: number?)
	local delta = posB - posA
	local len = delta.Magnitude
	if len < 0.05 then
		return
	end
	local ad = Instance.new("LineHandleAdornment")
	ad.Adornee = self.Anchor
	ad.CFrame = CFrame.lookAt(posA, posB)
	ad.Length = len
	ad.Thickness = thickness
	ad.Color3 = color
	ad.Transparency = transparency or 0.2
	ad.AlwaysOnTop = false
	ad.ZIndex = 2
	ad.Visible = self.Enabled
	ad.Parent = self.Folder
	self:_register(tag, ad)
end

function DebugVisualizer:_drawJumpArc(tag: string, posA: Vector3, posB: Vector3, meta: { [string]: any }?, thickness: number, color: Color3, transparency: number?)
	local launch = (meta and meta.LaunchPosition) or posA
	local land = (meta and meta.LandingPosition) or posB
	local offset = Vector3.new(0, 0.75, 0)
	local apexY = (meta and meta.ApexY) or (math.max(launch.Y, land.Y) + 4.2)
	local mid = Vector3.new((launch.X + land.X) * 0.5, apexY + (apexY - math.max(launch.Y, land.Y)) * 0.35, (launch.Z + land.Z) * 0.5)
	local segs = 6
	local prev = launch + offset
	for s = 1, segs do
		local t = s / segs
		local omt = 1 - t
		local pt = (omt * omt) * launch + (2 * omt * t) * mid + (t * t) * land + offset
		self:_drawLine(tag, prev, pt, thickness, color, transparency)
		prev = pt
	end
end

function DebugVisualizer:DrawNavGraph(navGraph: any, options: { Tag: string?, DrawWalkEdges: boolean?, MaxNodes: number? }?)
	local opts = options or {}
	local tag = opts.Tag or "NavGraph"
	self:Clear(tag)

	local maxNodes = opts.MaxNodes or 1400
	local drawWalk = opts.DrawWalkEdges == true
	local drawn = 0

	for _, node in pairs(navGraph.Nodes) do
		drawn += 1
		if drawn > maxNodes then
			break
		end
		local color = if node.BaseCost > 2
			then Color3.fromRGB(255, 80, 40)
			elseif node.Position.Y > 12
			then Color3.fromRGB(255, 220, 80)
			elseif node.Layer > 1
			then Color3.fromRGB(80, 175, 255)
			else Color3.fromRGB(115, 220, 130)
		self:_drawSphere(tag, node.Position + Vector3.new(0, 0.25, 0), 0.2, color, 0.5)

		for _, edge in ipairs(node.Edges) do
			if edge.Action ~= "Walk" or drawWalk then
				local target = navGraph.Nodes[edge.To]
				if target then
					local eColor = ACTION_COLORS[edge.Action] or Color3.new(1, 1, 1)
					if edge.Action == "Jump" then
						-- Lightweight 2-segment arc preview for graph overlay (full 6-segment arcs are drawn on active paths!)
						local launch = (edge.Metadata and edge.Metadata.LaunchPosition) or node.Position
						local land = (edge.Metadata and edge.Metadata.LandingPosition) or target.Position
						local apexY = (edge.Metadata and edge.Metadata.ApexY) or (math.max(launch.Y, land.Y) + 3.5)
						local mid = Vector3.new((launch.X + land.X) * 0.5, apexY + 0.5, (launch.Z + land.Z) * 0.5)
						self:_drawLine(tag, launch + Vector3.new(0, 0.35, 0), mid, 1.5, eColor, 0.55)
						self:_drawLine(tag, mid, land + Vector3.new(0, 0.35, 0), 1.5, eColor, 0.55)
					elseif edge.Action == "Drop" then
						local lip = (edge.Metadata and edge.Metadata.LaunchPosition) or node.Position
						local dropTop = Vector3.new(target.Position.X, lip.Y + 0.35, target.Position.Z)
						self:_drawLine(tag, lip + Vector3.new(0, 0.35, 0), dropTop, 2.2, eColor, 0.35)
						self:_drawLine(tag, dropTop, target.Position + Vector3.new(0, 0.35, 0), 2.2, eColor, 0.35)
					else
						local offset = Vector3.new(0, 0.45, 0)
						self:_drawLine(tag, node.Position + offset, target.Position + offset, if edge.Action == "Walk" then 1 else 2.5, eColor, 0.35)
					end
				end
			end
		end
	end
end

function DebugVisualizer:DrawHierarchicalGraph(hpaGraph: any, tag: string?)
	local t = tag or "HPA"
	self:Clear(t)
	for _, portal in pairs(hpaGraph.Portals) do
		self:_drawSphere(t, portal.Position + Vector3.new(0, 0.6, 0), 0.45, Color3.fromRGB(255, 230, 80), 0.2)
		for _, ae in ipairs(portal.Edges) do
			if not ae.IsIntra then
				local target = hpaGraph.Portals[ae.To]
				if target then
					self:_drawLine(t, portal.Position + Vector3.new(0, 0.6, 0), target.Position + Vector3.new(0, 0.6, 0), 2, Color3.fromRGB(255, 200, 50), 0.3)
				end
			end
		end
	end
end

function DebugVisualizer:DrawPath(pathResult: PathResult, tag: string?, color: Color3?)
	local t = tag or "Path"
	self:Clear(t)
	local wps = pathResult.Waypoints
	if #wps == 0 then
		return
	end
	local offset = Vector3.new(0, 0.85, 0)
	for i = 1, #wps do
		local wp = wps[i]
		local wpColor = if i == 1
			then Color3.fromRGB(90, 255, 90)
			elseif i == #wps
			then Color3.fromRGB(255, 70, 70)
			else (ACTION_COLORS[wp.Action] or color or Color3.fromRGB(255, 255, 255))
		self:_drawSphere(t, wp.Position + offset, if wp.Action == "Walk" then 0.35 else 0.55, wpColor, 0.15)
		if i > 1 then
			local prev = wps[i - 1]
			local lineColor = if wp.Action ~= "Walk" then ACTION_COLORS[wp.Action] else (color or Color3.fromRGB(60, 235, 110))
			if wp.Action == "Jump" then
				self:_drawJumpArc(t, prev.Position, wp.Position, wp.Metadata, 3.2, lineColor, 0.08)
			elseif wp.Action == "Drop" then
				local lip = (wp.Metadata and wp.Metadata.LaunchPosition) or prev.Position
				local dropTop = Vector3.new(wp.Position.X, lip.Y + 0.85, wp.Position.Z)
				self:_drawLine(t, prev.Position + offset, lip + offset, 3, lineColor, 0.1)
				self:_drawLine(t, lip + offset, dropTop, 3.2, lineColor, 0.08)
				self:_drawLine(t, dropTop, wp.Position + offset, 3.2, lineColor, 0.08)
			else
				self:_drawLine(t, prev.Position + offset, wp.Position + offset, 3, lineColor, 0.1)
			end
		end
	end
end

function DebugVisualizer:DrawFlowField(flowField: any, stride: number?, tag: string?)
	local t = tag or "FlowField"
	self:Clear(t)
	local step = stride or 1
	local idx = 0
	for nid, vec in pairs(flowField.FlowVectors) do
		idx += 1
		if step == 1 or idx % step == 0 then
			local node = flowField.NavGraph.Nodes[nid]
			if node and vec.Magnitude > 0.05 then
				local p = node.Position + Vector3.new(0, 0.6, 0)
				self:_drawLine(t, p, p + vec * 2.2, 2, Color3.fromRGB(100, 195, 255), 0.35)
			end
		end
	end
end

function DebugVisualizer:SetEnabled(enabled: boolean)
	self.Enabled = enabled
	for _, list in pairs(self._tags) do
		for i = 1, #list do
			local inst = list[i]
			if inst:IsA("HandleAdornment") then
				inst.Visible = enabled
			end
		end
	end
end

function DebugVisualizer:Clear(tag: string?)
	if tag then
		local list = self._tags[tag]
		if list then
			for i = 1, #list do
				list[i]:Destroy()
			end
			self._tags[tag] = nil
		end
		return
	end
	for tName, list in pairs(self._tags) do
		for i = 1, #list do
			list[i]:Destroy()
		end
		self._tags[tName] = nil
	end
end

function DebugVisualizer:Destroy()
	self:Clear()
	if self.Folder then
		self.Folder:Destroy()
	end
end

return DebugVisualizer
