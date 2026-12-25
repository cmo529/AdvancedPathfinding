#!/usr/bin/env python3
"""
Bundles AdvancedPathfinding into a single self-contained loadstring-ready Luau file:
  dist/FollowCharacter.luau

Includes a built-in structural Luau validator checking:
  - Balanced (), [], {} delimiters (ignoring strings and comments)
  - Zero `export type` inside embedded closures
  - Zero deprecated Roblox APIs (`wait(`, `spawn(`, `delay(`, `Ray.new`, `BodyVelocity`, `PathfindingService`)
  - All virtual module require() paths resolve cleanly
"""

from __future__ import annotations

import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC_ROOT = REPO_ROOT / "src" / "ReplicatedStorage" / "AdvancedPathfinding"
DIST_OUT = REPO_ROOT / "dist" / "FollowCharacter.luau"

# (virtual_path, source_file)
MODULES: list[tuple[str, pathlib.Path]] = [
    ("Types", SRC_ROOT / "Types.luau"),
    ("Signal", SRC_ROOT / "Signal.luau"),
    ("DataStructures.BinaryHeap", SRC_ROOT / "DataStructures" / "BinaryHeap.luau"),
    ("DataStructures.SpatialHash", SRC_ROOT / "DataStructures" / "SpatialHash.luau"),
    ("Core.NavGraph", SRC_ROOT / "Core" / "NavGraph.luau"),
    ("Solvers.AStar", SRC_ROOT / "Solvers" / "AStar.luau"),
    ("Solvers.HPASolver", SRC_ROOT / "Solvers" / "HPASolver.luau"),
    ("PostProcess.PathSmoother", SRC_ROOT / "PostProcess" / "PathSmoother.luau"),
    ("Movement.PathAgent", SRC_ROOT / "Movement" / "PathAgent.luau"),
    ("Debug.DebugVisualizer", SRC_ROOT / "Debug" / "DebugVisualizer.luau"),
]

DEPRECATED_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("PathfindingService", re.compile(r"\bPathfindingService\b")),
    ("Ray.new", re.compile(r"\bRay\.new\b")),
    ("BodyVelocity", re.compile(r"\bBodyVelocity\b")),
    ("FindPartOnRay", re.compile(r"\bFindPartOnRay\b")),
    ("bare wait(", re.compile(r"(?<![.\w:])wait\s*\(")),
    ("bare spawn(", re.compile(r"(?<![.\w:])spawn\s*\(")),
    ("bare delay(", re.compile(r"(?<![.\w:])delay\s*\(")),
]


def strip_comments_and_strings(src: str) -> str:
    """Replaces Lua/Luau comments and string literals with spaces to allow safe structural checks."""
    out: list[str] = []
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        # Long comment --[=*[ ... ]=*]
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            if i + 2 < n and src[i + 2] == "[":
                m = re.match(r"\[(=*)\[", src[i + 2 :])
                if m:
                    close = "]" + m.group(1) + "]"
                    end = src.find(close, i + 2 + len(m.group(0)))
                    if end == -1:
                        out.append("\n" * src[i:].count("\n"))
                        break
                    out.append("\n" * src[i : end + len(close)].count("\n"))
                    i = end + len(close)
                    continue
            # Single-line comment
            nl = src.find("\n", i)
            if nl == -1:
                break
            out.append("\n")
            i = nl + 1
            continue
        # Long string [=*[ ... ]=*]
        if ch == "[":
            m = re.match(r"\[(=*)\[", src[i:])
            if m:
                close = "]" + m.group(1) + "]"
                end = src.find(close, i + len(m.group(0)))
                if end == -1:
                    out.append("\n" * src[i:].count("\n"))
                    break
                out.append("\n" * src[i : end + len(close)].count("\n"))
                i = end + len(close)
                continue
        # Quoted string
        if ch in ('"', "'"):
            quote = ch
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == quote:
                    j += 1
                    break
                if src[j] == "\n":
                    out.append("\n")
                j += 1
            out.append(" ")
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def validate_luau(label: str, src: str, allow_export_type: bool = True) -> list[str]:
    errors: list[str] = []
    cleaned = strip_comments_and_strings(src)

    # 1. Delimiter balance
    stack: list[tuple[str, int]] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    line = 1
    for ch in cleaned:
        if ch == "\n":
            line += 1
        elif ch in "([{":
            stack.append((ch, line))
        elif ch in ")]}":
            if not stack or stack[-1][0] != pairs[ch]:
                errors.append(f"{label}: line {line}: unmatched '{ch}'")
            else:
                stack.pop()
    for ch, ln in stack:
        errors.append(f"{label}: line {ln}: unclosed '{ch}'")

    # 2. Disallow export type inside embedded closures
    if not allow_export_type:
        if re.search(r"^\s*export\s+type\b", cleaned, re.MULTILINE):
            errors.append(f"{label}: contains `export type` inside embedded closure")

    # 3. Deprecated API / PathfindingService checks
    for name, pat in DEPRECATED_PATTERNS:
        m = pat.search(cleaned)
        if m:
            ln = cleaned.count("\n", 0, m.start()) + 1
            errors.append(f"{label}: line {ln}: forbidden API `{name}`")

    return errors


def sanitize_for_closure(src: str) -> str:
    # Remove file-level --!strict / --!native directives inside closures
    lines = src.splitlines()
    filtered = [ln for ln in lines if not re.match(r"^\s*--!(strict|nonstrict|native|optimize)\b", ln)]
    text = "\n".join(filtered)
    # Luau forbids `export type` inside function bodies / closures; convert cleanly to `type`
    text = re.sub(r"^(\s*)export\s+type\b", r"\1type", text, flags=re.MULTILINE)
    return text


def build_bundle() -> str:
    header = """--[[
	AdvancedPathfinding — Standalone FollowCharacter Loadstring Bundle
	Zero PathfindingService · Zero deprecated Roblox APIs · Universal Whole-Map Streaming

	Usage:
		local Follow = loadstring(game:HttpGet("https://raw.githubusercontent.com/cmo529/AdvancedPathfinding/main/dist/FollowCharacter.luau"))()
		-- Or locally:
		-- local Follow = loadstring(readfile("dist/FollowCharacter.luau"))()

		local handle = Follow("TargetPlayerName", {
			StopDistance = 4.5,
			FaceTarget = false,
			ShowPath = true,
			HorizonDistance = 128,
			CorridorWidth = 32,
		})

		-- Control methods:
		-- handle.SetTarget("OtherPlayer")
		-- handle.SetFaceTarget(true)
		-- handle.Pause() / handle.Resume()
		-- handle.Destroy()
		-- Follow.StopAll()
]]

local __AP_MODULES = {}
local __AP_CACHE = {}
local __AP_NODES = {}

local function __apEnsureNode(path)
	if __AP_NODES[path] then
		return __AP_NODES[path]
	end
	local segs = string.split(path, ".")
	local cur = __AP_NODES[""]
	local built = ""
	for i, seg in ipairs(segs) do
		built = if built == "" then seg else (built .. "." .. seg)
		if not cur[seg] then
			local node = setmetatable({
				Name = seg,
				Parent = cur,
				__path = built,
			}, {
				__index = function(self, key)
					return rawget(self, key)
				end,
			})
			cur[seg] = node
			__AP_NODES[built] = node
		end
		cur = cur[seg]
	end
	return cur
end

__AP_NODES[""] = { Name = "AdvancedPathfinding", __path = "" }

local function __apRequire(target)
	local path = if type(target) == "table" then target.__path else tostring(target)
	if __AP_CACHE[path] ~= nil then
		return __AP_CACHE[path]
	end
	local loader = __AP_MODULES[path]
	assert(loader, "[AdvancedPathfinding] Missing embedded module: " .. tostring(path))
	local result = loader(__apEnsureNode(path), __apRequire)
	__AP_CACHE[path] = result
	return result
end
"""

    module_blocks: list[str] = []
    known_paths = {p for p, _ in MODULES}

    for vpath, fpath in MODULES:
        raw = fpath.read_text(encoding="utf-8")
        sanitized = sanitize_for_closure(raw)
        # Validate sanitized closure source
        errs = validate_luau(f"bundle:{vpath}", sanitized, allow_export_type=False)
        if errs:
            raise SystemExit("\n".join(errs))

        # Check all require(Root.X) or require(script.Parent.X) targets exist in MODULES
        for m in re.finditer(r"require\((Root|script\.Parent)\.([A-Za-z0-9_.]+)\)", sanitized):
            ref = m.group(2)
            if m.group(1) == "script.Parent":
                parent_prefix = ".".join(vpath.split(".")[:-1])
                ref = f"{parent_prefix}.{ref}" if parent_prefix else ref
            if ref not in known_paths:
                raise SystemExit(f"bundle:{vpath}: unresolved require target `{ref}`")

        block = f'\n__apEnsureNode("{vpath}")\n__AP_MODULES["{vpath}"] = function(script, require)\n{sanitized}\nend\n'
        module_blocks.append(block)

    footer = """
local Players = game:GetService("Players")

local Types = __apRequire("Types")
local Signal = __apRequire("Signal")
local BinaryHeap = __apRequire("DataStructures.BinaryHeap")
local SpatialHash = __apRequire("DataStructures.SpatialHash")
local NavGraph = __apRequire("Core.NavGraph")
local AStar = __apRequire("Solvers.AStar")
local HPASolver = __apRequire("Solvers.HPASolver")
local PathSmoother = __apRequire("PostProcess.PathSmoother")
local PathAgent = __apRequire("Movement.PathAgent")
local DebugVisualizer = __apRequire("Debug.DebugVisualizer")

local globalEnv = (type(getgenv) == "function" and getgenv()) or _G
if type(globalEnv.__AP_FollowHandles) == "table" then
	for _, oldHandle in ipairs(globalEnv.__AP_FollowHandles) do
		pcall(function()
			oldHandle.Destroy()
		end)
	end
end
globalEnv.__AP_FollowHandles = {}

local function resolveTargetPosition(target)
	if target == nil then
		return nil
	end
	local t = typeof(target)
	if t == "Vector3" then
		return target
	elseif t == "function" then
		return target()
	elseif t == "Instance" then
		if target:IsA("Player") then
			local ch = target.Character
			if ch then
				local rp = ch.PrimaryPart or ch:FindFirstChild("HumanoidRootPart")
				if rp and rp:IsA("BasePart") then
					return rp.Position
				end
				return ch:GetPivot().Position
			end
			return nil
		elseif target:IsA("BasePart") then
			return target.Position
		elseif target:IsA("Model") then
			local rp = target.PrimaryPart or target:FindFirstChild("HumanoidRootPart")
			if rp and rp:IsA("BasePart") then
				return rp.Position
			end
			return target:GetPivot().Position
		end
	elseif t == "string" then
		local q = string.lower(target)
		local exact = nil
		local partial = nil
		for _, plr in ipairs(Players:GetPlayers()) do
			local n = string.lower(plr.Name)
			local dn = string.lower(plr.DisplayName)
			if n == q or dn == q then
				exact = plr
				break
			elseif (string.find(n, q, 1, true) or string.find(dn, q, 1, true)) and not partial then
				partial = plr
			end
		end
		local chosen = exact or partial
		if chosen and chosen.Character then
			local ch = chosen.Character
			local rp = ch.PrimaryPart or ch:FindFirstChild("HumanoidRootPart")
			if rp and rp:IsA("BasePart") then
				return rp.Position
			end
			return ch:GetPivot().Position
		end
	end
	return nil
end

local function startFollow(followerOrTarget, targetOrOptions, maybeOptions)
	local followerRig = nil
	local rawTarget = nil
	local opts = {}

	if typeof(followerOrTarget) == "Instance" and followerOrTarget:IsA("Model") and targetOrOptions ~= nil and typeof(targetOrOptions) ~= "table" then
		followerRig = followerOrTarget
		rawTarget = targetOrOptions
		if type(maybeOptions) == "table" then
			opts = maybeOptions
		end
	else
		rawTarget = followerOrTarget
		if type(targetOrOptions) == "table" then
			opts = targetOrOptions
		end
		if opts.Follower and typeof(opts.Follower) == "Instance" and opts.Follower:IsA("Model") then
			followerRig = opts.Follower
		else
			local lp = Players.LocalPlayer
			assert(lp and lp.Character, "[FollowCharacter] Pass opts.Follower or run on a client with LocalPlayer.Character")
			followerRig = lp.Character
		end
	end

	local vis = if opts.ShowPath ~= false
		then DebugVisualizer.new({ Enabled = true, FolderName = "__APFollowDebug" })
		else nil

	local function buildIgnoreList()
		local list = {}
		if opts.IgnoreInstances then
			for _, inst in ipairs(opts.IgnoreInstances) do
				table.insert(list, inst)
			end
		end
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr.Character then
				table.insert(list, plr.Character)
			end
		end
		if followerRig then
			table.insert(list, followerRig)
		end
		if vis and vis.Folder then
			table.insert(list, vis.Folder)
		end
		return list
	end

	local graph = NavGraph.new({
		Streaming = true,
		CellSize = opts.CellSize or 4,
		ChunkSize = opts.ChunkSize or 8,
		MaxCachedChunks = opts.MaxCachedChunks or 80,
		StreamVerticalPadding = opts.StreamVerticalPadding or 60,
		AgentRadius = opts.AgentRadius or 1.4,
		AgentHeight = opts.AgentHeight or 5,
		StepHeight = opts.StepHeight or 2.2,
		MaxJumpDistance = opts.MaxJumpDistance or 14,
		MaxJumpHeight = opts.MaxJumpHeight or 7.0,
		MaxDropHeight = opts.MaxDropHeight or 22,
		BakeYieldInterval = 0,
		IgnoreInstances = buildIgnoreList(),
	})

	local function refreshIgnore()
		local ig = buildIgnoreList()
		graph.RaycastParams.FilterDescendantsInstances = ig
		graph.OverlapParams.FilterDescendantsInstances = ig
	end

	local charConns = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		table.insert(charConns, plr.CharacterAdded:Connect(refreshIgnore))
	end
	table.insert(charConns, Players.PlayerAdded:Connect(function(plr)
		table.insert(charConns, plr.CharacterAdded:Connect(refreshIgnore))
	end))

	local agent = PathAgent.new({
		Rig = followerRig,
		NavGraph = graph,
		GoalReachRadius = opts.StopDistance or 4.5,
		RepathDistance = opts.RepathDistance or 4.0,
		StreamHorizon = opts.HorizonDistance or 128,
		StreamCorridorWidth = opts.CorridorWidth or 32,
	})

	if vis then
		agent.PathRecomputed:Connect(function(res)
			vis:DrawPath(res, "FollowPath", Color3.fromRGB(56, 189, 248))
		end)
	end

	local currentTarget = rawTarget
	local function setTarget(newTarget)
		currentTarget = newTarget
		agent:FollowTarget(function()
			return resolveTargetPosition(currentTarget)
		end, {
			Algorithm = opts.Algorithm or "AStar",
			SmoothPath = opts.SmoothPath ~= false,
			AllowPartialPath = true,
		})
		if opts.FaceTarget then
			agent:SetFaceTarget(function()
				return resolveTargetPosition(currentTarget)
			end)
		end
	end

	setTarget(rawTarget)

	local destroyed = false
	local handle
	handle = {
		Agent = agent,
		Graph = graph,
		Visualizer = vis,
		SetTarget = setTarget,
		SetFaceTarget = function(enabled)
			if enabled then
				agent:SetFaceTarget(function()
					return resolveTargetPosition(currentTarget)
				end)
			else
				agent:SetFaceTarget(nil)
			end
		end,
		Pause = function()
			agent:Pause()
		end,
		Resume = function()
			agent:Resume()
		end,
		GetState = function()
			return agent:GetState()
		end,
		Destroy = function()
			if destroyed then
				return
			end
			destroyed = true
			for _, c in ipairs(charConns) do
				c:Disconnect()
			end
			table.clear(charConns)
			agent:Destroy()
			if vis then
				vis:Destroy()
			end
			graph:Destroy()
		end,
	}

	table.insert(globalEnv.__AP_FollowHandles, handle)
	return handle
end

local function stopAll()
	if type(globalEnv.__AP_FollowHandles) == "table" then
		for _, h in ipairs(globalEnv.__AP_FollowHandles) do
			pcall(function()
				h.Destroy()
			end)
		end
		table.clear(globalEnv.__AP_FollowHandles)
	end
end

local FollowAPI = setmetatable({
	Version = "1.1.0-universal",
	Start = startFollow,
	StopAll = stopAll,
	Engine = {
		Types = Types,
		Signal = Signal,
		BinaryHeap = BinaryHeap,
		SpatialHash = SpatialHash,
		NavGraph = NavGraph,
		AStar = AStar,
		HPASolver = HPASolver,
		PathSmoother = PathSmoother,
		PathAgent = PathAgent,
		DebugVisualizer = DebugVisualizer,
	},
}, {
	__call = function(_, ...)
		return startFollow(...)
	end,
})

return FollowAPI
"""

    return header + "".join(module_blocks) + footer


def main() -> int:
    # Validate all modified repo files first
    all_errors: list[str] = []
    check_files = [
        SRC_ROOT / "init.luau",
        SRC_ROOT / "Types.luau",
        SRC_ROOT / "Core" / "NavGraph.luau",
        SRC_ROOT / "Solvers" / "AStar.luau",
        SRC_ROOT / "Movement" / "PathAgent.luau",
        SRC_ROOT / "Movement" / "ThreatMap.luau",
        REPO_ROOT / "src" / "ServerStorage" / "UnitTest" / "Cases" / "NavGraph_Test.luau",
        REPO_ROOT / "src" / "ServerStorage" / "UnitTest" / "Cases" / "SteeringAndAgent_Test.luau",
        REPO_ROOT / "src" / "ServerStorage" / "UnitTest" / "Cases" / "BossAvoidance_Test.luau",
    ]
    for fp in check_files:
        all_errors.extend(validate_luau(str(fp.relative_to(REPO_ROOT)), fp.read_text(encoding="utf-8")))

    bundle = build_bundle()
    all_errors.extend(validate_luau("dist/FollowCharacter.luau", bundle, allow_export_type=False))

    if all_errors:
        print("VALIDATION FAILED:", file=sys.stderr)
        for err in all_errors:
            print("  - " + err, file=sys.stderr)
        return 1

    DIST_OUT.parent.mkdir(parents=True, exist_ok=True)
    DIST_OUT.write_text(bundle, encoding="utf-8")
    print(f"Built {DIST_OUT.relative_to(REPO_ROOT)} ({len(bundle):,} bytes, {bundle.count(chr(10)) + 1} lines)")
    print(f"Validated {len(check_files)} source files + dist/FollowCharacter.luau: 0 errors")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
