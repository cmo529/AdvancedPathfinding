-- Source template for the generated one-file FollowCharacter.luau client script.
-- The build step inserts the standalone AdvancedPathfinding bundle at the marker below.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer

local function loadBundle(url, moduleName)
	if type(loadstring) == "function" then
		local source = game:HttpGet(url)
		local chunk, compileError = loadstring(source)
		if not chunk then
			error(string.format("Could not compile %s bundle: %s", moduleName, tostring(compileError)))
		end
		return chunk()
	end

	local module = ReplicatedStorage:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		return require(module)
	end
	error(string.format("Add the %s ModuleScript to ReplicatedStorage to run this in Studio.", moduleName))
end

-- @ADVANCED_PATHFINDING_BUNDLE@
local Obsidian = loadBundle(
	"https://raw.githubusercontent.com/cmo529/ObsidianAtelier/main/dist/ObsidianAtelier.lua",
	"ObsidianAtelier"
)
local Window = Obsidian:CreateWindow({
	Title = "Pathfinder",
	Subtitle = "Character follow",
	Icon = "map",
	Id = "AdvancedPathfinding_CharacterFollow",
	Folder = "AdvancedPathfinding",
	Theme = "Slate",
	Accent = Color3.fromRGB(83, 205, 182),
	Size = UDim2.fromOffset(460, 360),
	MinSize = Vector2.new(300, 260),
	AutoShow = true,
})

local tab = Window:Tab("Follow", "target")
local section = tab:Section("Living characters", "map", 1)
section:Paragraph({
	Title = "Choose a target",
	Content = "Other characters are listed while they have a living Humanoid. The list updates as they change.",
	Variant = "Info",
	Icon = "info",
})

local targetDropdown
local statusLabel
local characterByLabel = {}
local labelByCharacter = {}
local selectedCharacter = nil
local following = false
local statusText = "Preparing navigation graph..."
local livingCount = 0
local graph = nil
local agent = nil
local visualizer = nil
local faceTarget = false
local showPath = true
local attachedCharacter = nil
local shuttingDown = false
local refreshQueued = false
local healthConnections = {}
local worldConnections = {}
local excludedCharacters = {}
local lastOptionsSignature = nil

local function getDistanceText(model)
	if not model or not attachedCharacter then
		return ""
	end
	local a = attachedCharacter.PrimaryPart or attachedCharacter:FindFirstChild("HumanoidRootPart")
	local b = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if a and b and a:IsA("BasePart") and b:IsA("BasePart") then
		return string.format(" · %.0f st", (b.Position - a.Position).Magnitude)
	end
	return ""
end

local function renderStatus()
	statusLabel:SetText(string.format("%s  |  %d living", statusText, livingCount))
end

local function isLivingCharacter(model)
	if not model or not model:IsA("Model") or not model:IsDescendantOf(Workspace) then
		return false
	end
	local humanoid = model:FindFirstChildWhichIsA("Humanoid", true)
	local root = model:FindFirstChild("HumanoidRootPart", true) or model.PrimaryPart
	return humanoid ~= nil and humanoid.Health > 0 and root ~= nil and root:IsA("BasePart")
end

local function getCharacterLabel(model)
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return string.format("%s (@%s)", player.DisplayName, player.Name)
	end
	return model:GetFullName()
end

local function updateGraphFilters()
	if not graph then
		return
	end
	local filters = table.clone(excludedCharacters)
	if visualizer and visualizer.Folder then
		table.insert(filters, visualizer.Folder)
	end
	graph.RaycastParams.FilterDescendantsInstances = filters
	graph.OverlapParams.FilterDescendantsInstances = filters
end

local function stopFollowing(clearSelection, message)
	following = false
	if agent then
		agent:SetFaceTarget(nil)
		agent:Cancel()
	end
	if visualizer then
		visualizer:Clear()
	end
	if clearSelection then
		selectedCharacter = nil
		targetDropdown:Set(nil, true)
	end
	statusText = message
	renderStatus()
end

local function beginFollowing()
	if not isLivingCharacter(selectedCharacter) then
		stopFollowing(true, "Choose a living character first")
		return
	end
	if not agent then
		stopFollowing(false, "Your character is not ready")
		return
	end

	following = true
	statusText = "Following " .. (labelByCharacter[selectedCharacter] or selectedCharacter.Name) .. getDistanceText(selectedCharacter)
	renderStatus()
	agent:SetFaceTarget(if faceTarget then selectedCharacter else nil)
	agent:FollowTarget(selectedCharacter, {
		Algorithm = "AStar",
		SmoothPath = true,
		AllowPartialPath = true,
	})
end

local function refreshCharacters()
	if shuttingDown then
		return
	end

	local modelsWithHumanoids = {}
	local seenHumanoids = {}
	for _, descendant in ipairs(Workspace:GetDescendants()) do
		if descendant:IsA("Humanoid") then
			seenHumanoids[descendant] = true
			local model = descendant.Parent
			while model and model ~= Workspace and not model:IsA("Model") do
				model = model.Parent
			end
			if model and model:IsA("Model") then
				modelsWithHumanoids[model] = descendant
			end
			if not healthConnections[descendant] then
				healthConnections[descendant] = descendant.HealthChanged:Connect(function()
					if refreshQueued or shuttingDown then
						return
					end
					refreshQueued = true
					task.delay(0.1, function()
						refreshQueued = false
						refreshCharacters()
					end)
				end)
			end
		end
	end

	for humanoid, connection in pairs(healthConnections) do
		if not seenHumanoids[humanoid] then
			connection:Disconnect()
			healthConnections[humanoid] = nil
		end
	end

	table.clear(excludedCharacters)
	for model in pairs(modelsWithHumanoids) do
		table.insert(excludedCharacters, model)
	end
	local localCharacter = localPlayer.Character
	if localCharacter and not table.find(excludedCharacters, localCharacter) then
		table.insert(excludedCharacters, localCharacter)
	end
	updateGraphFilters()

	local nextByLabel = {}
	local nextByCharacter = {}
	local labels = {}
	for model, humanoid in pairs(modelsWithHumanoids) do
		local root = model:FindFirstChild("HumanoidRootPart", true) or model.PrimaryPart
		if model ~= localCharacter and humanoid.Health > 0 and root and root:IsA("BasePart") then
			local label = getCharacterLabel(model)
			nextByLabel[label] = model
			nextByCharacter[model] = label
			table.insert(labels, label)
		end
	end
	table.sort(labels, function(a, b)
		return string.lower(a) < string.lower(b)
	end)

	characterByLabel = nextByLabel
	labelByCharacter = nextByCharacter
	livingCount = #labels
	local optionsSignature = table.concat(labels, "\0")
	if optionsSignature ~= lastOptionsSignature then
		targetDropdown:SetValues(labels)
		lastOptionsSignature = optionsSignature
	end

	if selectedCharacter then
		local currentLabel = labelByCharacter[selectedCharacter]
		if currentLabel then
			targetDropdown:Set(currentLabel, true)
		else
			stopFollowing(true, "Target is no longer living or available")
		end
	end
	renderStatus()
end

local function queueRefresh()
	if refreshQueued or shuttingDown then
		return
	end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		refreshCharacters()
	end)
end

local function attachCharacter(character)
	if shuttingDown or (attachedCharacter == character and agent) then
		return
	end
	attachedCharacter = character
	if agent then
		agent:Destroy()
		agent = nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 10)
	local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 10)
	if not humanoid or not root then
		statusText = "Your character is missing a Humanoid or root part"
		renderStatus()
		return
	end

	agent = AP.CreateAgent({
		Rig = character,
		NavGraph = graph,
		Profile = AP.DefaultProfile({ Radius = 1.4 }),
		MoveSpeed = humanoid.WalkSpeed,
		GoalReachRadius = 4.5,
		RepathDistance = 4,
		StreamHorizon = 128,
		StreamCorridorWidth = 32,
	})
	agent.PathRecomputed:Connect(function(pathResult)
		if visualizer and showPath and (pathResult.Status == "Success" or pathResult.Status == "Partial") then
			visualizer:DrawPath(pathResult, "FollowPath", Color3.fromRGB(83, 205, 182))
		end
		if following and selectedCharacter and (pathResult.Status == "Success" or pathResult.Status == "Partial") then
			statusText = "Following " .. (labelByCharacter[selectedCharacter] or selectedCharacter.Name) .. getDistanceText(selectedCharacter)
			renderStatus()
		end
	end)
	agent.Failed:Connect(function(pathStatus)
		statusText = "No route: " .. tostring(pathStatus)
		renderStatus()
	end)
	agent.Stuck:Connect(function()
		statusText = "Detouring around obstacle..."
		renderStatus()
	end)
	if following and isLivingCharacter(selectedCharacter) then
		beginFollowing()
	else
		statusText = "Ready"
		renderStatus()
	end
end

targetDropdown = section:Dropdown({
	Title = "Character",
	Desc = "Other players and NPCs with a living Humanoid",
	Values = {},
	Placeholder = "Select a character...",
	Searchable = true,
	AllowNone = true,
	Callback = function(label)
		local model = if type(label) == "string" then characterByLabel[label] else nil
		if not model then
			selectedCharacter = nil
			if following then
				stopFollowing(false, "Follow stopped")
			else
				statusText = "No target selected"
				renderStatus()
			end
			return
		end

		selectedCharacter = model
		if following then
			beginFollowing()
		else
			statusText = "Selected " .. (labelByCharacter[model] or model.Name)
			renderStatus()
		end
	end,
})

statusLabel = section:Label({ Text = statusText })

section:Button({
	Title = "Follow selected",
	Variant = "Primary",
	Icon = "target",
	Callback = beginFollowing,
})

section:Button({
	Title = "Stop following",
	Variant = "Danger",
	Icon = "close",
	Callback = function()
		stopFollowing(false, "Follow stopped")
	end,
})

section:Toggle({
	Title = "Face target",
	Desc = "Keep your character oriented toward the target while pursuing.",
	Default = faceTarget,
	Callback = function(value)
		faceTarget = value == true
		if agent and following and isLivingCharacter(selectedCharacter) then
			agent:SetFaceTarget(if faceTarget then selectedCharacter else nil)
		end
	end,
})

section:Toggle({
	Title = "Show path",
	Desc = "Draw the live streamed path and jump/drop arcs.",
	Default = showPath,
	Callback = function(value)
		showPath = value == true
		if visualizer then
			visualizer:SetEnabled(showPath)
			if not showPath then
				visualizer:Clear()
			end
		end
	end,
})

local function connect(connection)
	table.insert(worldConnections, connection)
end

connect(Workspace.DescendantAdded:Connect(function(instance)
	if instance:IsA("Model") or instance:IsA("Humanoid") or instance.Name == "HumanoidRootPart" then
		queueRefresh()
	end
end))
connect(Workspace.DescendantRemoving:Connect(function(instance)
	if instance:IsA("Model") or instance:IsA("Humanoid") or instance.Name == "HumanoidRootPart" then
		queueRefresh()
	end
end))
connect(localPlayer.CharacterAdded:Connect(function(character)
	task.defer(function()
		attachCharacter(character)
	end)
end))
connect(localPlayer.CharacterRemoving:Connect(function()
	attachedCharacter = nil
	if agent then
		agent:Destroy()
		agent = nil
	end
	if following then
		statusText = "Waiting for your character to respawn"
		renderStatus()
	end
end))

Window:OnUnload(function()
	shuttingDown = true
	for _, connection in ipairs(worldConnections) do
		connection:Disconnect()
	end
	for _, connection in pairs(healthConnections) do
		connection:Disconnect()
	end
	if agent then
		agent:Destroy()
		agent = nil
	end
	if visualizer then
		visualizer:Destroy()
		visualizer = nil
	end
	if graph then
		graph:Destroy()
		graph = nil
	end
end)

visualizer = AP.CreateVisualizer({
	Enabled = showPath,
	FolderName = "__APFollowDebug",
})
graph = AP.CreateUniversalNavGraph({
	CellSize = 4,
	ChunkSize = 8,
	MaxCachedChunks = 80,
	StreamVerticalPadding = 60,
	AgentRadius = 1.4,
	AgentHeight = 5,
	StepHeight = 2.2,
	IgnoreInstances = excludedCharacters,
})
refreshCharacters()
updateGraphFilters()

local initialCharacter = localPlayer.Character or localPlayer.CharacterAdded:Wait()
attachCharacter(initialCharacter)
statusText = "Ready · Universal whole-map streaming"
renderStatus()
Window:Notify("Pathfinder ready", "Whole-map streaming active. Choose any living character, then select Follow.", "Success", 4)
