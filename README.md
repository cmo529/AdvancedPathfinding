# AdvancedPathfinding

Custom 3D pathfinding engine for Roblox Luau built from scratch (**zero `PathfindingService`**, **zero deprecated Roblox APIs**), featuring **Space-Time A\***, a predictive **Boss PvP `ThreatMap`**, lock-on strafing (`SetFaceTarget`), and a full interactive Boss PvP testbed.

## Universal Whole-Map Streaming & `FollowCharacter` Loadstring

No fixed `BoundsMin`/`BoundsMax` needed—`NavGraph` can stream chunks on demand anywhere across the map with LRU caching (`MaxCachedChunks`) and seamless multi-horizon pursuit (`StreamHorizon`, automatic detour widening around obstacles/U-walls):

```lua
-- One-line loadstring (private repo URL or local readfile):
local Follow = loadstring(game:HttpGet("https://raw.githubusercontent.com/cmo529/AdvancedPathfinding/main/dist/FollowCharacter.luau"))()
-- Or from local executor workspace:
-- local Follow = loadstring(readfile("dist/FollowCharacter.luau"))()

-- Pursue any player (exact or partial Name/DisplayName), Player, Model, BasePart, or Vector3
local handle = Follow("TargetPlayerName", {
	StopDistance = 4.5,
	FaceTarget = false,
	ShowPath = true,
	HorizonDistance = 128,
	CorridorWidth = 32,
	-- Follower = customRigModel, -- optional; defaults to LocalPlayer.Character
})

handle.SetTarget("AnotherPlayer")
handle.SetFaceTarget(true)
handle.Pause()
handle.Resume()
handle.Destroy()
Follow.StopAll()
```

Re-running the `loadstring` automatically cleans up previous active handles (`_G.__AP_FollowHandles`), and players' characters are ignored dynamically on join/respawn. Rebuild `dist/FollowCharacter.luau` anytime with:

```bash
python scripts/BuildFollowBundle.py
```

## Core Engine (`src/ReplicatedStorage/AdvancedPathfinding`)

- **Data Structures (`--!native`):** `BinaryHeap` (indexed `O(log n)` min-heap), `SpatialHash` (3D integer-bucket spatial hash).
- **Navigation (`Core/`):**
  - `NavGraph`: Multi-layer vertical raycasting, `WedgePart`-safe headroom, ballistic jump arcs with horizontal lip checks + takeoff overlap validation (no pillar/flat-floor bogus jumps), one-way drops, `OffMeshLink`s, clearance BFS, dirty-chunk incremental rebuilds, and zero-raycast Bresenham `HasWalkLineOfSight`.
  - `HierarchicalGraph`: Connected-component clustering, portal compression, incremental cluster updates.
- **Solvers (`Solvers/`):**
  - **Space-Time `AStar` / `WeightedAStar` / `BidirectionalAStar` / `ThetaStar`:** Tracks physical path distance (`DistA`) to pass predicted `arrivalTime` into `DynamicCostFn(node, edge, arrivalTime)` so agents can route through expiring hazards and avoid delayed combos landing on arrival.
  - `HPASolver`, `FlowField`.
- **Post-Processing & Movement (`PostProcess/`, `Movement/`):**
  - `PathSmoother`: LOS string-pulling + optional clamped Catmull-Rom corner smoothing (preserves `Jump`/`Drop`/`Link` and skips smoothing when `DynamicCostFn` is active).
  - `ThreatMap`: Supports `Circle`, rotated `Box` (OBB), hollow `Ring`, `SweepingBeam` (rotating laser), `Nova` (pillar line-of-sight shadow safe cones), persistent `LavaPool`s, `Velocity` / `AngularSpeed` / `ExpandSpeed`, `SpatialHash` local candidate pruning, temporal imminent-vs-delayed priority, and sub-cell `RefineSafePosition`.
  - `PathAgent`: Humanoid/custom `MoverAdapter` controller with ballistic `Jump`/`Drop` transitions and `AlignOrientation` lock-on facing (`SetFaceTarget`).
  - `LocalAvoidance` (scalar RVO/TTC) & `PathScheduler` (priority-queued frame-budgeted async planner).

## Boss PvP Simulation (`src/ServerScriptService/BossSimulation.server.luau`)

- **Arena:** `144×144` `Workspace.BossArena` (rebuild with `scripts/BuildBossArena.luau`), `H = 36` impassable perimeter walls, 4 `H = 28` impassable cover pillars, 2 elevated escape ledges, elevated spectator balcony.
- **4 Difficulties:** `Normal`, `Hard` *(default)*, `Nightmare`, `Apex`.
- **Evader AI:** Pure standard Roblox **`WalkSpeed = 16`** (**zero dashes**), locked facing onto the Boss, Space-Time A\* + `RefineSafePosition` + threat-aware straight-line shortcutting, strict `1.2`-stud capsule hitbox (`hit` when `margin < 1.2`).
- **8 Boss Skills + Combos:** `CleaveSwing`, `MeteorBarrage` (+ persistent `LavaPool`s), `CrossBeam`, `RingShockwave`, `SweepingBeam`, `TitanCharge` (chains `CleaveSwing` on `Hard+`), `StarburstVolley`, `SolarNova` (hide behind pillar shadows), plus concurrent `ComboMeteor` overlaps.
- **Interactive Modes (`src/StarterGui/PathfindingSimUI/SimController.client.luau`):**
  - **Play as the Boss** (`👑 Play Boss`, keys `1–8` to cast skills yourself against the AI).
  - **Automated Multi-Tier Endurance Stress Test** (`🧪 Stress Test` across `Hard → Nightmare → Apex` with `p50/p95/p99` replan latency).
  - **Copyable Markdown Bug Report** (`📋 Report`) with per-skill stats, worst margin, facing error, and incident diagnostics.

## Verified Results

- **Unit Tests (`src/ServerStorage/UnitTest`):** **`44/44` passed, `0` failed** (`0.437s`, bake `42.9 ms`, `1,221` nodes, `9,314` edges).
- **Pure `WalkSpeed = 16` (No Dash) Benchmarks:**
  - Classic center-point hitbox (6 skills + `ComboMeteor`, 42s/tier): **`Hard` `23/23` (`100%`, `0` hits)**, **`Nightmare` `34/34` (`100%`, `0` hits)**, **`Apex` `38/38` (`100%`, `0` hits)** — **`95/95` dodged (`100.0%`)**, avg facing error `3.7°–3.8°`.
  - 75s Multi-Tier Stress Test (strict `1.2`-stud capsule hitbox, all 8 skills including `SolarNova` + `SweepingBeam` + `LavaPool` + chains): **`42/44` dodged (`95.5%`)**, **`Nightmare` `16/16` (`100%`)**, `SolarNova` & `SweepingBeam` `100%` dodged, avg replan `0.75–0.97 ms`, avg facing error `2.7°–3.6°`.

## Client Character Follow

`scripts/FollowCharacter.luau` is a client-side Obsidian Atelier panel for selecting a living Humanoid character and following it with the local character's `PathAgent`. The dropdown updates as characters spawn, leave, die, or regain health. In Studio, run it as a `LocalScript` and add the AdvancedPathfinding and Obsidian Atelier bundles as ModuleScripts in `ReplicatedStorage`.

The graph uses the simulation's known `Workspace.BossArena` bounds when present. Without that arena it uses the engine's default bounds (`-64..64` X/Z, `-10..40` Y); edit the bounds in `FollowCharacter.luau` for another map.

## Single-Script Bundle

Build a self-contained AdvancedPathfinding chunk with Node.js:

```powershell
node scripts/build-bundle.mjs
```

This writes `dist/AdvancedPathfinding.lua` and regenerates `scripts/FollowCharacter.luau` from `scripts/FollowCharacter.template.luau`. The generated controller embeds the complete engine bundle and loads it with `loadstring`, so it does not need the AdvancedPathfinding ModuleScript or a published copy of the `dist` file. It then loads Obsidian Atelier's public bundle and initializes the graph, agent, and GUI.

Run the generated `scripts/FollowCharacter.luau` as the single client-side script. Its executor mode still needs HTTP access for Obsidian Atelier and `loadstring`; for Studio, copy the generated file into a `LocalScript` and add both library ModuleScripts to `ReplicatedStorage`.
