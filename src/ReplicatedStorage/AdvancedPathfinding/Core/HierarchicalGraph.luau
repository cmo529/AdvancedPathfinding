--!strict
--!native
--[[
	AdvancedPathfinding.Core.HierarchicalGraph
	Two-level HPA* (Hierarchical Pathfinding A*) abstraction over NavGraph chunks.
	  - Splits each chunk into connected walkable clusters (so bridge deck & underpass are distinct!)
	  - Detects contiguous inter-cluster border portals & mirrors OffMeshLinks
	  - Uses single-source multi-target Dijkstra (with reusable generation-stamped workspace)
	  - True incremental UpdateDirtyClusters() touching only dirty chunks + 1-chunk seam ring
]]

local Root = script.Parent.Parent
local Types = require(Root.Types)
local BinaryHeap = require(Root.DataStructures.BinaryHeap)

type NavNode = Types.NavNode
type NavEdge = Types.NavEdge
type ActionType = Types.ActionType

export type AbstractEdge = {
	From: number, -- portal id
	To: number,   -- portal id
	Cost: number,
	IsIntra: boolean,
	Action: ActionType,
	LinkId: string?,
	CachedNodeIds: { number }?,
}

export type Portal = {
	Id: number,
	NodeId: number,
	ClusterId: number,
	ChunkKey: number,
	Position: Vector3,
	Edges: { AbstractEdge },
}

export type Cluster = {
	Id: number,
	ChunkKey: number,
	NodeIds: { [number]: boolean },
	PortalIds: { number },
}

local HierarchicalGraph = {}
HierarchicalGraph.__index = HierarchicalGraph

function HierarchicalGraph.new(navGraph: any)
	local self = setmetatable({
		NavGraph = navGraph,
		Clusters = {} :: { [number]: Cluster },
		NodeCluster = {} :: { [number]: number },
		ChunkClusters = {} :: { [number]: { number } },
		Portals = {} :: { [number]: Portal },
		NodePortal = {} :: { [number]: number },
		_dirtyChunks = {} :: { [number]: boolean },
		_needsFullRebuild = true,
		_nextClusterId = 1,
		_nextPortalId = 1,
		_conn = nil :: any,
		-- Reusable generation-stamped intra-cluster search workspace
		_heap = BinaryHeap.new(),
		_stamp = 0,
		_seen = {} :: { [number]: number },
		_closed = {} :: { [number]: number },
		_gScore = {} :: { [number]: number },
		_parent = {} :: { [number]: number? },
	}, HierarchicalGraph)

	self._conn = navGraph.OnChunksUpdated:Connect(function(chunkKeys: { number })
		if not chunkKeys or #chunkKeys == 0 then
			self._needsFullRebuild = true
			return
		end
		for _, ck in ipairs(chunkKeys) do
			self._dirtyChunks[ck] = true
		end
	end)

	return self
end

local function reconstructPath(parent: { [number]: number? }, startId: number, targetId: number): { number }
	local path: { number } = {}
	local step: number? = targetId
	while step ~= nil do
		table.insert(path, step)
		if step == startId then
			break
		end
		step = parent[step]
	end
	local lo, hi = 1, #path
	while lo < hi do
		path[lo], path[hi] = path[hi], path[lo]
		lo += 1
		hi -= 1
	end
	return path
end

local function reconstructReversePath(parent: { [number]: number? }, goalId: number, sourceId: number): { number }
	local path: { number } = {}
	local step: number? = sourceId
	while step ~= nil do
		table.insert(path, step)
		if step == goalId then
			break
		end
		step = parent[step]
	end
	return path
end

-- Single-source multi-target forward Dijkstra strictly inside clusterId.
function HierarchicalGraph:FindPathsToClusterPortals(
	clusterId: number,
	startNodeId: number,
	targetNodeIds: { number }
): { [number]: { Cost: number, Path: { number } } }
	local results: { [number]: { Cost: number, Path: { number } } } = {}
	local cluster = self.Clusters[clusterId]
	if not cluster or not cluster.NodeIds[startNodeId] then
		return results
	end

	local remaining = 0
	local targetSet: { [number]: boolean } = {}
	for i = 1, #targetNodeIds do
		local tid = targetNodeIds[i]
		if tid == startNodeId then
			results[tid] = { Cost = 0, Path = { startNodeId } }
		elseif cluster.NodeIds[tid] and not targetSet[tid] then
			targetSet[tid] = true
			remaining += 1
		end
	end
	if remaining == 0 then
		return results
	end

	local nodes = self.NavGraph.Nodes
	local clusterNodes = cluster.NodeIds
	self._stamp += 1
	local stamp = self._stamp
	local heap = self._heap
	local seen = self._seen
	local closed = self._closed
	local gScore = self._gScore
	local parent = self._parent
	heap:Clear()

	seen[startNodeId] = stamp
	gScore[startNodeId] = 0
	parent[startNodeId] = nil
	heap:Push(startNodeId, 0)

	while not heap:IsEmpty() do
		local curId = heap:Pop() :: number
		if closed[curId] == stamp then
			continue
		end
		closed[curId] = stamp

		if targetSet[curId] then
			results[curId] = {
				Cost = gScore[curId],
				Path = reconstructPath(parent, startNodeId, curId),
			}
			remaining -= 1
			if remaining == 0 then
				break
			end
		end

		local curNode = nodes[curId]
		local curG = gScore[curId]
		for _, e in ipairs(curNode.Edges) do
			local nbId = e.To
			if e.Action ~= "Link" and clusterNodes[nbId] and closed[nbId] ~= stamp then
				local tentG = curG + e.Cost
				if seen[nbId] ~= stamp or tentG < gScore[nbId] then
					seen[nbId] = stamp
					gScore[nbId] = tentG
					parent[nbId] = curId
					heap:UpdateOrPush(nbId, tentG)
				end
			end
		end
	end

	return results
end

-- Single-source multi-target reverse Dijkstra over IncomingEdges strictly inside clusterId.
function HierarchicalGraph:FindPathsFromClusterPortals(
	clusterId: number,
	goalNodeId: number,
	sourceNodeIds: { number }
): { [number]: { Cost: number, Path: { number } } }
	local results: { [number]: { Cost: number, Path: { number } } } = {}
	local cluster = self.Clusters[clusterId]
	if not cluster or not cluster.NodeIds[goalNodeId] then
		return results
	end

	local remaining = 0
	local sourceSet: { [number]: boolean } = {}
	for i = 1, #sourceNodeIds do
		local sid = sourceNodeIds[i]
		if sid == goalNodeId then
			results[sid] = { Cost = 0, Path = { goalNodeId } }
		elseif cluster.NodeIds[sid] and not sourceSet[sid] then
			sourceSet[sid] = true
			remaining += 1
		end
	end
	if remaining == 0 then
		return results
	end

	local nodes = self.NavGraph.Nodes
	local clusterNodes = cluster.NodeIds
	self._stamp += 1
	local stamp = self._stamp
	local heap = self._heap
	local seen = self._seen
	local closed = self._closed
	local gScore = self._gScore
	local parent = self._parent
	heap:Clear()

	seen[goalNodeId] = stamp
	gScore[goalNodeId] = 0
	parent[goalNodeId] = nil
	heap:Push(goalNodeId, 0)

	while not heap:IsEmpty() do
		local curId = heap:Pop() :: number
		if closed[curId] == stamp then
			continue
		end
		closed[curId] = stamp

		if sourceSet[curId] then
			results[curId] = {
				Cost = gScore[curId],
				Path = reconstructReversePath(parent, goalNodeId, curId),
			}
			remaining -= 1
			if remaining == 0 then
				break
			end
		end

		local curNode = nodes[curId]
		local curG = gScore[curId]
		for _, e in ipairs(curNode.IncomingEdges) do
			local prevId = e.From
			if e.Action ~= "Link" and clusterNodes[prevId] and closed[prevId] ~= stamp then
				local tentG = curG + e.Cost
				if seen[prevId] ~= stamp or tentG < gScore[prevId] then
					seen[prevId] = stamp
					gScore[prevId] = tentG
					parent[prevId] = curId
					heap:UpdateOrPush(prevId, tentG)
				end
			end
		end
	end

	return results
end

-- Backwards-compatible single-pair wrapper
function HierarchicalGraph:FindIntraClusterPath(
	clusterId: number,
	startNodeId: number,
	goalNodeId: number
): (number?, { number }?)
	if startNodeId == goalNodeId then
		return 0, { startNodeId }
	end
	local res = self:FindPathsToClusterPortals(clusterId, startNodeId, { goalNodeId })
	local info = res[goalNodeId]
	if info then
		return info.Cost, info.Path
	end
	return nil, nil
end

function HierarchicalGraph:_getOrCreatePortal(nodeId: number): Portal?
	local existingId = self.NodePortal[nodeId]
	if existingId then
		return self.Portals[existingId]
	end
	local node = self.NavGraph.Nodes[nodeId]
	local clusterId = self.NodeCluster[nodeId]
	if not node or not clusterId then
		return nil
	end
	local pId = self._nextPortalId
	self._nextPortalId = pId + 1
	local portal: Portal = {
		Id = pId,
		NodeId = nodeId,
		ClusterId = clusterId,
		ChunkKey = node.ChunkKey,
		Position = node.Position,
		Edges = {},
	}
	self.Portals[pId] = portal
	self.NodePortal[nodeId] = pId
	local cluster = self.Clusters[clusterId]
	if cluster then
		table.insert(cluster.PortalIds, pId)
	end
	return portal
end

function HierarchicalGraph:_removeChunkClusters(chunkKey: number)
	local cIds = self.ChunkClusters[chunkKey]
	if not cIds then
		return
	end
	local removedPortals: { [number]: boolean } = {}
	for _, cid in ipairs(cIds) do
		local cluster = self.Clusters[cid]
		if cluster then
			for nid in pairs(cluster.NodeIds) do
				self.NodeCluster[nid] = nil
			end
			for _, pid in ipairs(cluster.PortalIds) do
				local portal = self.Portals[pid]
				if portal then
					self.NodePortal[portal.NodeId] = nil
				end
				self.Portals[pid] = nil
				removedPortals[pid] = true
			end
			self.Clusters[cid] = nil
		end
	end
	self.ChunkClusters[chunkKey] = nil
	-- Clean inter-cluster references pointing to removed portals
	if next(removedPortals) ~= nil then
		for _, p in pairs(self.Portals) do
			local edges = p.Edges
			for i = #edges, 1, -1 do
				if removedPortals[edges[i].To] then
					edges[i] = edges[#edges]
					edges[#edges] = nil
				end
			end
		end
	end
end

function HierarchicalGraph:_buildChunkClusters(chunkKey: number)
	local chunk = self.NavGraph.Chunks[chunkKey]
	if not chunk then
		return
	end
	local nodes = self.NavGraph.Nodes
	local cIds: { number } = {}
	self.ChunkClusters[chunkKey] = cIds

	local visited: { [number]: boolean } = {}
	for startId in pairs(chunk) do
		if not visited[startId] then
			local cid = self._nextClusterId
			self._nextClusterId = cid + 1
			local clusterNodes: { [number]: boolean } = {}
			local queue: { number } = { startId }
			local qHead = 1
			visited[startId] = true
			clusterNodes[startId] = true
			self.NodeCluster[startId] = cid

			while qHead <= #queue do
				local curId = queue[qHead]
				qHead += 1
				local curNode = nodes[curId]
				if curNode then
					for _, e in ipairs(curNode.Edges) do
						if e.Action ~= "Link" then
							local nb = nodes[e.To]
							if nb and nb.ChunkKey == chunkKey and not visited[e.To] then
								visited[e.To] = true
								clusterNodes[e.To] = true
								self.NodeCluster[e.To] = cid
								table.insert(queue, e.To)
							end
						end
					end
					for _, e in ipairs(curNode.IncomingEdges) do
						if e.Action ~= "Link" then
							local nb = nodes[e.From]
							if nb and nb.ChunkKey == chunkKey and not visited[e.From] then
								visited[e.From] = true
								clusterNodes[e.From] = true
								self.NodeCluster[e.From] = cid
								table.insert(queue, e.From)
							end
						end
					end
				end
			end

			self.Clusters[cid] = {
				Id = cid,
				ChunkKey = chunkKey,
				NodeIds = clusterNodes,
				PortalIds = {},
			}
			table.insert(cIds, cid)
		end
	end
end

function HierarchicalGraph:_buildIntraForCluster(cluster: Cluster)
	local pIds = cluster.PortalIds
	local n = #pIds
	if n < 2 then
		return
	end
	local portals = self.Portals
	-- Clear existing intra-cluster edges only (preserve inter-cluster edges)
	local nodeIds: { number } = table.create(n)
	local nodeToPortal: { [number]: Portal } = {}
	for i = 1, n do
		local p = portals[pIds[i]]
		if p then
			nodeIds[i] = p.NodeId
			nodeToPortal[p.NodeId] = p
			local edges = p.Edges
			for k = #edges, 1, -1 do
				if edges[k].IsIntra then
					edges[k] = edges[#edges]
					edges[#edges] = nil
				end
			end
		end
	end

	-- One single-source multi-target Dijkstra per portal instead of P*(P-1) A* calls!
	for i = 1, n do
		local pA = portals[pIds[i]]
		if pA then
			local paths = self:FindPathsToClusterPortals(cluster.Id, pA.NodeId, nodeIds)
			for targetNodeId, info in pairs(paths) do
				if targetNodeId ~= pA.NodeId then
					local pB = nodeToPortal[targetNodeId]
					if pB then
						table.insert(pA.Edges, {
							From = pA.Id,
							To = pB.Id,
							Cost = info.Cost,
							IsIntra = true,
							Action = "Walk",
							CachedNodeIds = info.Path,
						})
					end
				end
			end
		end
	end
end

function HierarchicalGraph:_extractInterEdges(onlyFromChunks: { [number]: boolean }?)
	local nodes = self.NavGraph.Nodes
	local nodeCluster = self.NodeCluster
	local pairGroups: { [string]: { NavEdge } } = {}

	local function scanNode(node: NavNode)
		local cidA = nodeCluster[node.Id]
		if not cidA then
			return
		end
		for _, e in ipairs(node.Edges) do
			local cidB = nodeCluster[e.To]
			if cidB and (cidB ~= cidA or e.Action == "Link") then
				if e.Action == "Link" then
					local pA = self:_getOrCreatePortal(e.From)
					local pB = self:_getOrCreatePortal(e.To)
					if pA and pB then
						table.insert(pA.Edges, {
							From = pA.Id,
							To = pB.Id,
							Cost = e.Cost,
							IsIntra = false,
							Action = e.Action,
							LinkId = e.LinkId,
							CachedNodeIds = { e.From, e.To },
						})
					end
				else
					local key = cidA .. ":" .. cidB .. ":" .. e.Action
					local list = pairGroups[key]
					if not list then
						list = {}
						pairGroups[key] = list
					end
					table.insert(list, e)
				end
			end
		end
	end

	if onlyFromChunks then
		for ck in pairs(onlyFromChunks) do
			local chunk = self.NavGraph.Chunks[ck]
			if chunk then
				for _, node in pairs(chunk) do
					scanNode(node)
				end
			end
		end
	else
		for _, node in pairs(nodes) do
			scanNode(node)
		end
	end

	for _, edgeList in pairs(pairGroups) do
		table.sort(edgeList, function(a, b)
			local na, nb = nodes[a.From], nodes[b.From]
			if na.Position.X ~= nb.Position.X then
				return na.Position.X < nb.Position.X
			end
			if na.Position.Z ~= nb.Position.Z then
				return na.Position.Z < nb.Position.Z
			end
			return na.Position.Y < nb.Position.Y
		end)

		local count = #edgeList
		if count <= 6 then
			local e = edgeList[math.ceil(count * 0.5)]
			local pA = self:_getOrCreatePortal(e.From)
			local pB = self:_getOrCreatePortal(e.To)
			if pA and pB then
				table.insert(pA.Edges, {
					From = pA.Id,
					To = pB.Id,
					Cost = e.Cost,
					IsIntra = false,
					Action = e.Action,
					LinkId = e.LinkId,
					CachedNodeIds = { e.From, e.To },
				})
			end
		else
			for _, idx in ipairs({ 1, count }) do
				local e = edgeList[idx]
				local pA = self:_getOrCreatePortal(e.From)
				local pB = self:_getOrCreatePortal(e.To)
				if pA and pB then
					table.insert(pA.Edges, {
						From = pA.Id,
						To = pB.Id,
						Cost = e.Cost,
						IsIntra = false,
						Action = e.Action,
						LinkId = e.LinkId,
						CachedNodeIds = { e.From, e.To },
					})
				end
			end
		end
	end
end

function HierarchicalGraph:Rebuild()
	table.clear(self.Clusters)
	table.clear(self.NodeCluster)
	table.clear(self.ChunkClusters)
	table.clear(self.Portals)
	table.clear(self.NodePortal)
	table.clear(self._dirtyChunks)
	self._nextClusterId = 1
	self._nextPortalId = 1
	self._needsFullRebuild = false

	for ck in pairs(self.NavGraph.Chunks) do
		self:_buildChunkClusters(ck)
	end
	self:_extractInterEdges(nil)
	for _, cluster in pairs(self.Clusters) do
		self:_buildIntraForCluster(cluster)
	end
end

function HierarchicalGraph:UpdateDirtyClusters(): number
	if self._needsFullRebuild then
		self:Rebuild()
		return 1
	end
	if next(self._dirtyChunks) == nil then
		return 0
	end

	-- Expand affected set by 1 chunk ring so untouched clusters & portals remain cached!
	local dirtySet: { [number]: boolean } = {}
	local rebuildSet: { [number]: boolean } = {}
	local unpackKey = self.NavGraph.UnpackKey
	local packKey = self.NavGraph.PackKey

	for ck in pairs(self._dirtyChunks) do
		dirtySet[ck] = true
		rebuildSet[ck] = true
		local cx, cz = unpackKey(ck)
		for dx = -1, 1 do
			for dz = -1, 1 do
				local nck = packKey(cx + dx, cz + dz)
				if self.NavGraph.Chunks[nck] or self.ChunkClusters[nck] then
					rebuildSet[nck] = true
				end
			end
		end
	end
	table.clear(self._dirtyChunks)

	-- 1. Remove and rebuild clusters for dirty chunks
	local dirtyCount = 0
	for ck in pairs(dirtySet) do
		self:_removeChunkClusters(ck)
		if self.NavGraph.Chunks[ck] then
			self:_buildChunkClusters(ck)
		end
		dirtyCount += 1
	end

	-- 2. Drop only inter-cluster outgoing edges inside rebuildSet chunks (keep untouched chunks intact!)
	for ck in pairs(rebuildSet) do
		local cIds = self.ChunkClusters[ck]
		if cIds then
			for _, cid in ipairs(cIds) do
				local cluster = self.Clusters[cid]
				if cluster then
					for _, pid in ipairs(cluster.PortalIds) do
						local p = self.Portals[pid]
						if p then
							local edges = p.Edges
							for i = #edges, 1, -1 do
								if not edges[i].IsIntra then
									edges[i] = edges[#edges]
									edges[#edges] = nil
								end
							end
						end
					end
				end
			end
		end
	end

	-- 3. Re-extract inter-cluster edges originating in rebuildSet
	self:_extractInterEdges(rebuildSet)

	-- 4. Rebuild intra-cluster shortest paths ONLY for clusters in rebuildSet
	for ck in pairs(rebuildSet) do
		local cIds = self.ChunkClusters[ck]
		if cIds then
			for _, cid in ipairs(cIds) do
				local cluster = self.Clusters[cid]
				if cluster then
					self:_buildIntraForCluster(cluster)
				end
			end
		end
	end

	return dirtyCount
end

function HierarchicalGraph:GetStats()
	local clusterCount = 0
	for _ in pairs(self.Clusters) do
		clusterCount += 1
	end
	local portalCount = 0
	local absEdgeCount = 0
	for _, p in pairs(self.Portals) do
		portalCount += 1
		absEdgeCount += #p.Edges
	end
	return {
		ClusterCount = clusterCount,
		PortalCount = portalCount,
		AbstractEdgeCount = absEdgeCount,
	}
end

function HierarchicalGraph:Destroy()
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
	table.clear(self.Clusters)
	table.clear(self.NodeCluster)
	table.clear(self.ChunkClusters)
	table.clear(self.Portals)
	table.clear(self.NodePortal)
	table.clear(self._dirtyChunks)
	self._heap:Clear()
end

return HierarchicalGraph
