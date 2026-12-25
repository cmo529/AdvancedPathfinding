--!strict
--[[
	SimController
	Compact floating HUD controlling the AdvancedPathfinding arena simulation.
	Provides Simulate/Stop toggle, Debug overlay toggle, Dynamic Door toggle, and live status.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local screenGui = script.Parent :: ScreenGui
local remotes = ReplicatedStorage:WaitForChild("PathfindingSimRemotes")
local simAction = remotes:WaitForChild("SimAction") :: RemoteEvent
local simState = remotes:WaitForChild("SimState") :: RemoteEvent

-- Clear any previous UI if hot-reloaded
local existingPanel = screenGui:FindFirstChild("ControlPanel")
if existingPanel then
	existingPanel:Destroy()
end

local COLOR_BG = Color3.fromRGB(18, 21, 30)
local COLOR_STROKE = Color3.fromRGB(56, 65, 88)
local COLOR_START = Color3.fromRGB(34, 197, 94)
local COLOR_STOP = Color3.fromRGB(239, 68, 68)
local COLOR_SECONDARY = Color3.fromRGB(40, 47, 64)
local COLOR_SECONDARY_ON = Color3.fromRGB(59, 130, 246)
local COLOR_DOOR_OPEN = Color3.fromRGB(217, 119, 6)
local COLOR_TEXT = Color3.fromRGB(241, 245, 249)
local COLOR_MUTED = Color3.fromRGB(148, 163, 184)

local panel = Instance.new("Frame")
panel.Name = "ControlPanel"
panel.AnchorPoint = Vector2.new(0.5, 1)
panel.Position = UDim2.new(0.5, 0, 1, -24)
panel.Size = UDim2.fromOffset(0, 0)
panel.AutomaticSize = Enum.AutomaticSize.XY
panel.BackgroundColor3 = COLOR_BG
panel.BackgroundTransparency = 0.12
panel.BorderSizePixel = 0
panel.Parent = screenGui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 12)
panelCorner.Parent = panel

local panelStroke = Instance.new("UIStroke")
panelStroke.Color = COLOR_STROKE
panelStroke.Thickness = 1
panelStroke.Transparency = 0.3
panelStroke.Parent = panel

local panelPadding = Instance.new("UIPadding")
panelPadding.PaddingTop = UDim.new(0, 10)
panelPadding.PaddingBottom = UDim.new(0, 10)
panelPadding.PaddingLeft = UDim.new(0, 12)
panelPadding.PaddingRight = UDim.new(0, 12)
panelPadding.Parent = panel

local panelLayout = Instance.new("UIListLayout")
panelLayout.FillDirection = Enum.FillDirection.Vertical
panelLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
panelLayout.VerticalAlignment = Enum.VerticalAlignment.Center
panelLayout.Padding = UDim.new(0, 6)
panelLayout.SortOrder = Enum.SortOrder.LayoutOrder
panelLayout.Parent = panel

local buttonRow = Instance.new("Frame")
buttonRow.Name = "ButtonRow"
buttonRow.LayoutOrder = 1
buttonRow.Size = UDim2.fromOffset(0, 0)
buttonRow.AutomaticSize = Enum.AutomaticSize.XY
buttonRow.BackgroundTransparency = 1
buttonRow.Parent = panel

local rowLayout = Instance.new("UIListLayout")
rowLayout.FillDirection = Enum.FillDirection.Horizontal
rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
rowLayout.Padding = UDim.new(0, 8)
rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
rowLayout.Parent = buttonRow

local function makeButton(name: string, text: string, width: number, bgColor: Color3, layoutOrder: number): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.LayoutOrder = layoutOrder
	btn.Size = UDim2.fromOffset(width, 40)
	btn.BackgroundColor3 = bgColor
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = true
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 14
	btn.TextColor3 = COLOR_TEXT
	btn.Text = text
	btn.Parent = buttonRow

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = btn

	return btn
end

local simulateButton = makeButton("SimulateButton", "▶ Simulate", 156, COLOR_START, 1)
local debugButton = makeButton("DebugButton", "Debug: ON", 104, COLOR_SECONDARY_ON, 2)
local doorButton = makeButton("DoorButton", "Door: Closed", 116, COLOR_SECONDARY, 3)
local viewObbyButton = makeButton("ViewObbyButton", "View Obby", 96, Color3.fromRGB(14, 116, 144), 4)
local megaObbyButton = makeButton("MegaObbyButton", "Mega Obby", 104, Color3.fromRGB(139, 92, 246), 5)

local statusLabel = Instance.new("TextLabel")
statusLabel.Name = "StatusLabel"
statusLabel.LayoutOrder = 2
statusLabel.Size = UDim2.new(1, 0, 0, 16)
statusLabel.BackgroundTransparency = 1
statusLabel.Font = Enum.Font.GothamMedium
statusLabel.TextSize = 12
statusLabel.TextColor3 = COLOR_MUTED
statusLabel.TextXAlignment = Enum.TextXAlignment.Center
statusLabel.Text = "Baking NavGraph..."
statusLabel.Parent = panel

type SimStatePayload = {
	Running: boolean,
	DebugEnabled: boolean,
	DoorOpen: boolean,
	StatusText: string?,
}

local function applyState(state: SimStatePayload)
	if state.Running then
		simulateButton.Text = "■ Stop Simulation"
		simulateButton.BackgroundColor3 = COLOR_STOP
	else
		simulateButton.Text = "▶ Simulate"
		simulateButton.BackgroundColor3 = COLOR_START
	end

	if state.DebugEnabled then
		debugButton.Text = "Debug: ON"
		debugButton.BackgroundColor3 = COLOR_SECONDARY_ON
	else
		debugButton.Text = "Debug: OFF"
		debugButton.BackgroundColor3 = COLOR_SECONDARY
	end

	if state.DoorOpen then
		doorButton.Text = "Door: Open"
		doorButton.BackgroundColor3 = COLOR_DOOR_OPEN
	else
		doorButton.Text = "Door: Closed"
		doorButton.BackgroundColor3 = COLOR_SECONDARY
	end

	if state.StatusText then
		statusLabel.Text = state.StatusText
	end
end

simulateButton.Activated:Connect(function()
	simAction:FireServer("Toggle")
end)

debugButton.Activated:Connect(function()
	simAction:FireServer("ToggleDebug")
end)

doorButton.Activated:Connect(function()
	simAction:FireServer("ToggleDoor")
end)

viewObbyButton.Activated:Connect(function()
	simAction:FireServer("TeleportObby")
end)

megaObbyButton.Activated:Connect(function()
	simAction:FireServer("TeleportMegaObby")
end)

simState.OnClientEvent:Connect(function(payload)
	if type(payload) == "table" then
		applyState(payload :: SimStatePayload)
	end
end)

-- Request initial server state once UI is ready
simAction:FireServer("RequestState")
