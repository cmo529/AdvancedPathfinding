# AdvancedPathfinding

A custom multi-layer 3D pathfinding engine for Roblox Luau built from scratch (zero `PathfindingService`, `--!strict` + `--!native` hot paths, zero deprecated APIs).

## Features

- **Multi-layer `NavGraph`** — vertical raycast sampling across bridges, overpasses, and sky towers; slope & wedge-aware headroom validation; midpoint-first floor continuity checks; multi-source BFS clearance field; `NavCost` attributes, `CollectionService` tags, material costs, and dynamic `CostModifierVolume`s.
- **Physics-accurate ballistic Jump & Drop edges** — edge-lip probing, parabolic trajectory metadata (`LaunchPosition`, `LandingPosition`, `ApexY`, `FlightTime`, `LaunchVelocity`), ascending `k = 1` step-ups, diagonal & staggered island hops, hurdle-over jumps, and one-way ledge drops.
- **Off-Mesh Links** — directional or bidirectional portal/ladder/teleport links that automatically re-attach across chunk rebakes.
- **Incremental chunk rebaking** — `MarkDirtyBounds` + surgical border-only `UpdateDirtyChunks` with `Version` tracking and `OnChunksUpdated` signals.
- **Two-level HPA\* (`HierarchicalGraph` + `HPASolver`)** — connected-component chunk clustering, border portal compression, single-source multi-target Dijkstra, and true incremental dirty cluster invalidation.
- **Multiple solvers** — `AStar`, `WeightedAStar`, `BidirectionalAStar` (directed-edge safe over `IncomingEdges`), `ThetaStar` (any-angle zero-raycast Bresenham LOS relaxation), `HPASolver`, and `FlowField` (reverse-edge Dijkstra crowd steering).
- **Post-processing** — `PathSmoother` with LOS string-pulling and optional clamped Catmull-Rom corner smoothing while strictly preserving `Jump`, `Drop`, and `Link` transitions.
- **Movement & crowd stack** — `LocalAvoidance` (RVO-inspired scalar TTC steering via `SpatialHash`), `PathScheduler` (priority queue with per-frame ms budget), `PathAgent` (`Approach → Airborne → Land` state machine, `MissedJump`/`MissedDrop` recovery, dynamic replanning, stuck detection, signals).
- **Zero-physics `DebugVisualizer`** — `HandleAdornments` for nav nodes, 6-segment parabolic Jump arcs, Drop ledges, HPA portals, active paths, and flow fields.
- **Interactive Studio Showcase** — `PathfindingArena` (maze, multi-layer bridge, hazard zone, dynamic door, classic jump/drop, 5-stage Sky Obby), 10-stage `MegaObby` tower (`Y = 0 → 50 → 0`), floating `Simulate` / `Debug` / `Door` / `View Obby` / `Mega Obby` HUD, and 38 unit tests.

## Architecture

```text
src/
├── ReplicatedStorage/AdvancedPathfinding/
│   ├── init.luau                 # Public facade API
│   ├── Types.luau                # Shared strict Luau types & enums
│   ├── Signal.luau               # Re-entrant-safe pure Luau signal
│   ├── DataStructures/
│   │   ├── BinaryHeap.luau       # Indexed min-heap (O(log n) DecreaseKey)
│   │   └── SpatialHash.luau      # 3D nested integer-bucket spatial hash
│   ├── Core/
│   │   ├── NavGraph.luau         # Multi-layer baking, edges, links, dirty chunks
│   │   └── HierarchicalGraph.luau# HPA* clusters, portals, incremental updates
│   ├── Solvers/
│   │   ├── AStar.luau            # A*, WeightedA*, BidirectionalA*, Theta*
│   │   ├── HPASolver.luau        # Hierarchical portal search + stitching
│   │   └── FlowField.luau        # Reverse-edge Dijkstra crowd field
│   ├── PostProcess/
│   │   └── PathSmoother.luau     # String-pulling & Catmull-Rom corners
│   ├── Movement/
│   │   ├── LocalAvoidance.luau   # Scalar RVO/TTC steering
│   │   ├── PathScheduler.luau    # Budgeted priority async scheduler
│   │   └── PathAgent.luau        # Autonomous rig/mover controller
│   └── Debug/
│       └── DebugVisualizer.luau  # HandleAdornment overlays
├── ServerScriptService/
│   ├── PathfindingDemo.server.luau
│   ├── UnitTestRunner.server.luau
│   └── UnitTestRunner.meta.json  # Disabled = true by default
├── StarterGui/PathfindingSimUI/
│   ├── init.meta.json
│   └── SimController.client.luau
└── ServerStorage/UnitTest/
    ├── RunUnitTest.luau
    └── Cases/                    # 7 test suites (38 tests)
scripts/
├── BuildPathfindingArena.luau    # Studio Command Bar builder for PathfindingArena
└── BuildMegaObby.luau            # Studio Command Bar builder for MegaObby
```

## Quick Start

```luau
local AP = require(game.ReplicatedStorage.AdvancedPathfinding)

local graph = AP.CreateNavGraph({
	BoundsMin = Vector3.new(-66, -2, -144),
	BoundsMax = Vector3.new(66, 32, -14),
	CellSize = 4,
	MaxJumpDistance = 14,
	MaxJumpHeight = 7.0,
	MaxDropHeight = 22,
})
graph:Bake()

local result = AP.FindPath(graph, startPos, goalPos, {
	Algorithm = "ThetaStar", -- "AStar" | "WeightedAStar" | "BidirectionalAStar" | "ThetaStar" | "HPA"
	SmoothPath = true,
	SmoothCorners = true,
})
```

## Syncing with Rojo & Building the Test Courses

1. Sync scripts into Roblox Studio with Rojo using `default.project.json`:
   ```bash
   rojo serve default.project.json
   ```
2. Run `scripts/BuildPathfindingArena.luau` and `scripts/BuildMegaObby.luau` in the Roblox Studio Command Bar (in Edit mode) to generate the 3D test courses.
3. Press **Play**, click **Simulate**, and click **View Obby** or **Mega Obby** to watch all 11 live bots run the courses.
4. To run the 38 unit tests in Play mode, run in Server Command Bar (or enable `ServerScriptService.UnitTestRunner`):
   ```luau
   require(game.ServerStorage.UnitTest.RunUnitTest)(nil, 15)
   ```

## Verified Benchmarks (`MegaObby`: 1,874 nodes, 15,707 edges, 33 clusters)

| Metric | Before Opt | After Opt | Speedup |
| :--- | ---: | ---: | ---: |
| `Theta*` per query | `757.00 ms` | **`20.78 ms`** | **36.4x** |
| `PathSmoother` | `0.50 ms` | **`0.031 ms`** | **16.0x** |
| `MegaObby` demo startup bake | `853.20 ms` | **`102.30 ms`** | **8.3x** |
| `NavGraph` dirty chunk (1 door) | `117.95 ms` | **`21.08 ms`** | **5.6x** |
| `HPA` full rebuild | `165.48 ms` | **`35.58 ms`** | **4.7x** |
| `HPA` dirty cluster update | `152.55 ms` | **`35.77 ms`** | **4.3x** |
| `NavGraph` sync bake | `216.36 ms` | **`77.72 ms`** | **2.8x** |
| `HPA*` per query | `1.45 ms` | **`0.63 ms`** | **2.3x** |
| `A*` per query | `3.20 ms` | **`2.87 ms`** | **1.12x** |
| `LocalAvoidance` (30 agents) | `0.047 ms` | **`0.044 ms`** | **1.08x** |
| Full 38-test suite | `2.878 s` | **`1.223 s`** | **2.35x** |
