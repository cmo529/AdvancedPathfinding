--!strict
--[[
	SimController
	Dedicated Boss PvP Control HUD + Copyable Simulation Bug Report Modal.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local screenGui = script.Parent :: ScreenGui
local remotes = ReplicatedStorage:WaitForChild("PathfindingSimRemotes")
local bossAction = remotes:WaitForChild("BossAction") :: RemoteEvent
local bossState = remotes:WaitForChild("BossState") :: RemoteEvent
local bossReport = remotes:WaitForChild("BossReport") :: RemoteEvent

-- Rebuild UI cleanly
for _, child in ipairs(screenGui:GetChildren()) do
	if child.Name == "ControlPanel" or child.Name == "ReportModal" or child.Name == "BossHotbar" then
		child:Destroy()
	end
end

local COLOR_BG = Color3.fromRGB(16, 19, 28)
local COLOR_STROKE = Color3.fromRGB(58, 66, 88)
local COLOR_START = Color3.fromRGB(220, 38, 38)
local COLOR_STOP = Color3.fromRGB(127, 29, 29)
local COLOR_DIFF_HARD = Color3.fromRGB(217, 119, 6)
local COLOR_DIFF_NORM = Color3.fromRGB(22, 163, 74)
local COLOR_DIFF_NIGHT = Color3.fromRGB(147, 51, 234)
local COLOR_DIFF_APEX = Color3.fromRGB(225, 29, 72)
local COLOR_SECONDARY = Color3.fromRGB(40, 47, 64)
local COLOR_ON = Color3.fromRGB(59, 130, 246)
local COLOR_TEXT = Color3.fromRGB(241, 245, 249)
local COLOR_MUTED = Color3.fromRGB(148, 163, 184)

-- Bottom control bar
local panel = Instance.new("Frame")
panel.Name = "ControlPanel"
panel.AnchorPoint = Vector2.new(0.5, 1)
panel.Position = UDim2.new(0.5, 0, 1, -22)
panel.Size = UDim2.fromOffset(0, 0)
panel.AutomaticSize = Enum.AutomaticSize.XY
panel.BackgroundColor3 = COLOR_BG
panel.BackgroundTransparency = 0.1
panel.BorderSizePixel = 0
panel.Parent = screenGui

local pc = Instance.new("UICorner")
pc.CornerRadius = UDim.new(0, 12)
pc.Parent = panel

local ps = Instance.new("UIStroke")
ps.Color = COLOR_STROKE
ps.Thickness = 1
ps.Transparency = 0.25
ps.Parent = panel

local pp = Instance.new("UIPadding")
pp.PaddingTop = UDim.new(0, 10)
pp.PaddingBottom = UDim.new(0, 10)
pp.PaddingLeft = UDim.new(0, 12)
pp.PaddingRight = UDim.new(0, 12)
pp.Parent = panel

local pl = Instance.new("UIListLayout")
pl.FillDirection = Enum.FillDirection.Vertical
pl.HorizontalAlignment = Enum.HorizontalAlignment.Center
pl.Padding = UDim.new(0, 6)
pl.SortOrder = Enum.SortOrder.LayoutOrder
pl.Parent = panel

local buttonRow = Instance.new("Frame")
buttonRow.Name = "ButtonRow"
buttonRow.LayoutOrder = 1
buttonRow.Size = UDim2.fromOffset(0, 0)
buttonRow.AutomaticSize = Enum.AutomaticSize.XY
buttonRow.BackgroundTransparency = 1
buttonRow.Parent = panel

local rl = Instance.new("UIListLayout")
rl.FillDirection = Enum.FillDirection.Horizontal
rl.HorizontalAlignment = Enum.HorizontalAlignment.Center
rl.Padding = UDim.new(0, 8)
rl.SortOrder = Enum.SortOrder.LayoutOrder
rl.Parent = buttonRow

local function makeButton(parent: Instance, name: string, text: string, width: number, height: number, bg: Color3, order: number): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.LayoutOrder = order
	b.Size = UDim2.fromOffset(width, height)
	b.BackgroundColor3 = bg
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.TextSize = 13
	b.TextColor3 = COLOR_TEXT
	b.Text = text
	b.Parent = parent
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 8)
	c.Parent = b
	return b
end

local startButton = makeButton(buttonRow, "StartButton", "⚔ Start Boss PvP", 136, 36, COLOR_START, 1)
local diffButton = makeButton(buttonRow, "DiffButton", "Diff: Hard", 98, 36, COLOR_DIFF_HARD, 2)
local playBossButton = makeButton(buttonRow, "PlayBossButton", "👑 Play Boss", 108, 36, Color3.fromRGB(161, 98, 7), 3)
local stressButton = makeButton(buttonRow, "StressButton", "🧪 Stress Test", 112, 36, Color3.fromRGB(124, 58, 237), 4)
local debugButton = makeButton(buttonRow, "DebugButton", "Debug: ON", 88, 36, COLOR_ON, 5)
local tpButton = makeButton(buttonRow, "TPButton", "TP Balcony", 88, 36, COLOR_SECONDARY, 6)
local reportButton = makeButton(buttonRow, "ReportButton", "📋 Report", 88, 36, Color3.fromRGB(14, 116, 144), 7)

-- Play-as-the-Boss skill hotbar (keys 1-8)
local hotbar = Instance.new("Frame")
hotbar.Name = "BossHotbar"
hotbar.AnchorPoint = Vector2.new(0.5, 1)
hotbar.Position = UDim2.new(0.5, 0, 1, -104)
hotbar.Size = UDim2.fromOffset(0, 0)
hotbar.AutomaticSize = Enum.AutomaticSize.XY
hotbar.BackgroundColor3 = COLOR_BG
hotbar.BackgroundTransparency = 0.12
hotbar.BorderSizePixel = 0
hotbar.Visible = false
hotbar.Parent = screenGui

local hc = Instance.new("UICorner")
hc.CornerRadius = UDim.new(0, 10)
hc.Parent = hotbar
local hp = Instance.new("UIPadding")
hp.PaddingTop = UDim.new(0, 6)
hp.PaddingBottom = UDim.new(0, 6)
hp.PaddingLeft = UDim.new(0, 8)
hp.PaddingRight = UDim.new(0, 8)
hp.Parent = hotbar
local hl = Instance.new("UIListLayout")
hl.FillDirection = Enum.FillDirection.Horizontal
hl.Padding = UDim.new(0, 6)
hl.SortOrder = Enum.SortOrder.LayoutOrder
hl.Parent = hotbar

local HOTBAR_SKILLS = {
	{ "[1] Cleave", Color3.fromRGB(220, 38, 38) },
	{ "[2] Meteor", Color3.fromRGB(234, 88, 12) },
	{ "[3] Cross", Color3.fromRGB(192, 38, 211) },
	{ "[4] Ring", Color3.fromRGB(217, 119, 6) },
	{ "[5] Charge", Color3.fromRGB(225, 29, 72) },
	{ "[6] Star", Color3.fromRGB(147, 51, 234) },
	{ "[7] Sweep", Color3.fromRGB(249, 115, 22) },
	{ "[8] Nova", Color3.fromRGB(202, 138, 4) },
}
for i, info in ipairs(HOTBAR_SKILLS) do
	local btn = makeButton(hotbar, "Skill_" .. i, info[1], 80, 32, info[2], i)
	btn.TextSize = 12
	btn.Activated:Connect(function()
		bossAction:FireServer("PlayerCast", i)
	end)
end

local isPlayingBoss = false

local statusLabel = Instance.new("TextLabel")
statusLabel.Name = "StatusLabel"
statusLabel.LayoutOrder = 2
statusLabel.Size = UDim2.new(1, 0, 0, 16)
statusLabel.BackgroundTransparency = 1
statusLabel.Font = Enum.Font.GothamMedium
statusLabel.TextSize = 12
statusLabel.TextColor3 = COLOR_MUTED
statusLabel.Text = "Boss PvP Ready · Goal: 0 Hits Taken"
statusLabel.Parent = panel

-- Copyable Bug Report Modal
local modal = Instance.new("Frame")
modal.Name = "ReportModal"
modal.AnchorPoint = Vector2.new(0.5, 0.5)
modal.Position = UDim2.fromScale(0.5, 0.46)
modal.Size = UDim2.fromOffset(680, 380)
modal.BackgroundColor3 = Color3.fromRGB(14, 17, 24)
modal.BackgroundTransparency = 0.05
modal.BorderSizePixel = 0
modal.Visible = false
modal.Parent = screenGui

local mc = Instance.new("UICorner")
mc.CornerRadius = UDim.new(0, 12)
mc.Parent = modal

local ms = Instance.new("UIStroke")
ms.Color = Color3.fromRGB(72, 85, 112)
ms.Thickness = 1.5
ms.Parent = modal

local header = Instance.new("TextLabel")
header.Name = "Header"
header.Position = UDim2.fromOffset(14, 10)
header.Size = UDim2.new(1, -170, 0, 26)
header.BackgroundTransparency = 1
header.Font = Enum.Font.GothamBold
header.TextSize = 13
header.TextColor3 = COLOR_TEXT
header.TextXAlignment = Enum.TextXAlignment.Left
header.Text = "Boss PvP Bug Report (click box -> Ctrl+A -> Ctrl+C to copy)"
header.Parent = modal

local refreshBtn = makeButton(modal, "RefreshButton", "Refresh", 76, 26, COLOR_ON, 1)
refreshBtn.Position = UDim2.new(1, -148, 0, 10)

local closeBtn = makeButton(modal, "CloseButton", "X", 38, 26, Color3.fromRGB(185, 28, 28), 2)
closeBtn.Position = UDim2.new(1, -50, 0, 10)

local scroll = Instance.new("ScrollingFrame")
scroll.Name = "ReportScroll"
scroll.Position = UDim2.fromOffset(12, 46)
scroll.Size = UDim2.new(1, -24, 1, -58)
scroll.BackgroundColor3 = Color3.fromRGB(9, 11, 16)
scroll.BorderSizePixel = 0
scroll.CanvasSize = UDim2.fromOffset(0, 0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.ScrollBarThickness = 6
scroll.Parent = modal

local sc = Instance.new("UICorner")
sc.CornerRadius = UDim.new(0, 8)
sc.Parent = scroll

local reportBox = Instance.new("TextBox")
reportBox.Name = "ReportTextBox"
reportBox.Position = UDim2.fromOffset(8, 8)
reportBox.Size = UDim2.new(1, -16, 0, 0)
reportBox.AutomaticSize = Enum.AutomaticSize.Y
reportBox.BackgroundTransparency = 1
reportBox.Font = Enum.Font.Code
reportBox.TextSize = 12
reportBox.TextColor3 = Color3.fromRGB(226, 232, 240)
reportBox.TextXAlignment = Enum.TextXAlignment.Left
reportBox.TextYAlignment = Enum.TextYAlignment.Top
reportBox.MultiLine = true
reportBox.ClearTextOnFocus = false
reportBox.TextEditable = true
reportBox.TextWrapped = true
reportBox.Text = "Run a Boss PvP fight to generate a simulation report."
reportBox.Parent = scroll

local function applyBossState(state: any)
	isPlayingBoss = state.PlayAsBoss == true
	hotbar.Visible = isPlayingBoss
	if isPlayingBoss then
		playBossButton.Text = "⏹ Exit Boss"
		playBossButton.BackgroundColor3 = Color3.fromRGB(185, 28, 28)
	else
		playBossButton.Text = "👑 Play Boss"
		playBossButton.BackgroundColor3 = Color3.fromRGB(161, 98, 7)
	end
	if state.StressTesting then
		stressButton.Text = "Testing..."
		stressButton.BackgroundColor3 = Color3.fromRGB(91, 33, 182)
	else
		stressButton.Text = "🧪 Stress Test"
		stressButton.BackgroundColor3 = Color3.fromRGB(124, 58, 237)
	end

	if state.Running then
		startButton.Text = "■ Stop Fight"
		startButton.BackgroundColor3 = COLOR_STOP
		statusLabel.Text = string.format(
			"Boss PvP [%s] · %s · Dodged: %d/%d · Hits: %d · Near: %d · FaceErr: %.1f°",
			tostring(state.Difficulty), tostring(state.LastSkill),
			state.Dodged or 0, state.Casts or 0, state.Hits or 0, state.NearMisses or 0, state.AvgFacingErrorDeg or 0
		)
	else
		startButton.Text = "⚔ Start Boss PvP"
		startButton.BackgroundColor3 = COLOR_START
		if (state.Casts or 0) > 0 then
			statusLabel.Text = string.format(
				"Last Run [%s] · Dodged: %d/%d · Hits: %d · Near: %d · FaceErr: %.1f°",
				tostring(state.Difficulty), state.Dodged or 0, state.Casts or 0, state.Hits or 0, state.NearMisses or 0, state.AvgFacingErrorDeg or 0
			)
		else
			statusLabel.Text = string.format("Boss PvP Ready [%s] · WalkSpeed 16 (No Dash) · Goal: 0 Hits", tostring(state.Difficulty))
		end
	end

	local d = state.Difficulty or "Hard"
	diffButton.Text = "Diff: " .. d
	if d == "Normal" then
		diffButton.BackgroundColor3 = COLOR_DIFF_NORM
	elseif d == "Nightmare" then
		diffButton.BackgroundColor3 = COLOR_DIFF_NIGHT
	elseif d == "Apex" then
		diffButton.BackgroundColor3 = COLOR_DIFF_APEX
	else
		diffButton.BackgroundColor3 = COLOR_DIFF_HARD
	end

	if state.DebugEnabled then
		debugButton.Text = "Debug: ON"
		debugButton.BackgroundColor3 = COLOR_ON
	else
		debugButton.Text = "Debug: OFF"
		debugButton.BackgroundColor3 = COLOR_SECONDARY
	end
end

startButton.Activated:Connect(function()
	bossAction:FireServer("Toggle")
end)

diffButton.Activated:Connect(function()
	bossAction:FireServer("CycleDifficulty")
end)

playBossButton.Activated:Connect(function()
	bossAction:FireServer("TogglePlayAsBoss")
end)

stressButton.Activated:Connect(function()
	bossAction:FireServer("RunStressTest", 20)
end)

local KEY_TO_SKILL = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
	[Enum.KeyCode.Six] = 6,
	[Enum.KeyCode.Seven] = 7,
	[Enum.KeyCode.Eight] = 8,
}
UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or not isPlayingBoss then return end
	local idx = KEY_TO_SKILL[input.KeyCode]
	if idx then
		bossAction:FireServer("PlayerCast", idx)
	end
end)

debugButton.Activated:Connect(function()
	bossAction:FireServer("ToggleDebug")
end)

tpButton.Activated:Connect(function()
	bossAction:FireServer("Teleport")
end)

reportButton.Activated:Connect(function()
	modal.Visible = not modal.Visible
	if modal.Visible then
		bossAction:FireServer("GetReport")
	end
end)

refreshBtn.Activated:Connect(function()
	bossAction:FireServer("GetReport")
end)

closeBtn.Activated:Connect(function()
	modal.Visible = false
end)

bossState.OnClientEvent:Connect(function(payload)
	if type(payload) == "table" then
		applyBossState(payload)
	end
end)

bossReport.OnClientEvent:Connect(function(reportText)
	if type(reportText) == "string" then
		reportBox.Text = reportText
		modal.Visible = true
	end
end)

bossAction:FireServer("RequestState")


