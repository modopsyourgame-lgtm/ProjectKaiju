--!strict
-- [Roblox · 클라이언트] 스트리밍 지형 보호 컨트롤러 (Priority 56, D-411).
-- 문제: StreamingEnabled 에서 지형(Terrain)은 건물·나무·도로 파트보다 늦게 들어온다(Studio 로컬에서도 스폰 직후 0.6초, 게시 서버는 더 길다).
--       그 사이 먼 건물·나무가 아래 지형 없이 공중에 떠 보인다(공군기지 스폰·다른 기지 스폰·빠른 이동 모두).
-- 하는 일: Workspace.Map 의 보호 폴더(Config.StreamGuard.Folders: Buildings·Trees·Roads·Bases) 아래로 새 파트가 들어오면 그 아래로 레이를 쏴서(지형만 대상) 확인한다.
--          지형이 있으면 그대로 보이고, 없으면 LocalTransparencyModifier = 1 로 숨긴 채 확인한다. 오래 대기한 파트는 확인 간격을 늘린다.
--          충돌·서버 판정에는 영향이 없다.
-- 비용: 한 프레임에 Config.StreamGuard.RaysPerFrame 개까지만 쏘고, 넘치는 파트는 숨긴 채 대기열로 간다. 대기열이 비면 Heartbeat 는 바로 돌아온다.
-- 순수 규칙: Logic/StreamGuard(표시 여부와 대기 간격). 이 컨트롤러는 레이와 속성 쓰기만 한다. 서버로 보내는 요청·서버가 확정하는 값은 없다.
-- 공개: getStats()(시험·측정용 카운터 — Hidden 숨긴 수·Shown 지형이 와서 보인 수·Immediate 처음부터 지형이 있어 숨기지 않은 수·Pending 지금 대기 중인 수).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local StreamGuard = require(Shared:WaitForChild("Logic"):WaitForChild("StreamGuard"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Entry = {
	Kind: StreamGuard.Footprint,
	Sample: number,
	Since: number, -- 처음 본 시각(os.clock)
	NextAt: number, -- 다음 확인 시각
	Original: number, -- 숨기기 전 LocalTransparencyModifier
	Hidden: boolean, -- 지금 우리가 숨겨 두었다
}

type Stats = { Hidden: number, Shown: number, Immediate: number, Pending: number }

type State = {
	janitor: Janitor.Janitor,
	cfg: any, -- Config.StreamGuard
	mapHalf: number,
	map: Instance?, -- Workspace.Map
	params: RaycastParams, -- 지형만 맞히는 레이 설정
	pending: { [BasePart]: Entry },
	queue: { BasePart }, -- 대기열(순서대로 확인)
	used: number, -- 이번 프레임에 쏜 레이 수
	hidden: number,
	shown: number,
	immediate: number,
	destroyed: boolean,
}

local state: State? = nil

----------------------------------------------------------------------
-- 레이·숨김
----------------------------------------------------------------------

local function probeTerrain(
	s: State,
	part: BasePart,
	kind: StreamGuard.Footprint,
	x: number,
	z: number,
	center: boolean
): boolean
	local cf = part.CFrame
	local position = cf.Position
	if kind == "Road" then
		position += cf.LookVector * z
	elseif kind == "Tree" and not center then
		position = Vector3.new(
			StreamGuard.treeProbeAxis(position.X, x, s.mapHalf),
			position.Y,
			StreamGuard.treeProbeAxis(position.Z, z, s.mapHalf)
		)
	end
	local hit =
		Workspace:Raycast(position + Vector3.yAxis * s.cfg.RayStartUp, -Vector3.yAxis * s.cfg.RayLength, s.params)
	local minimumY = nil
	if kind == "Tree" and center then
		-- 원기둥 줄기의 길이 축이 회전돼 있으므로 월드 Y에 투영한 실제 밑면을 쓴다.
		local size = part.Size
		local height = math.abs(cf.RightVector.Y) * size.X
			+ math.abs(cf.UpVector.Y) * size.Y
			+ math.abs(cf.LookVector.Y) * size.Z
		minimumY = position.Y - height / 2 - s.cfg.TreeGroundTolerance
	end
	return StreamGuard.hasGround(if hit then hit.Position.Y else nil, minimumY)
end

local function hide(s: State, part: BasePart, entry: Entry)
	if not entry.Hidden then
		entry.Hidden = true
		part.LocalTransparencyModifier = s.cfg.HiddenModifier
		s.hidden += 1
	end
end

local function restore(part: BasePart, entry: Entry)
	if entry.Hidden then
		entry.Hidden = false
		part.LocalTransparencyModifier = entry.Original
	end
end

-- 파트 하나를 확인한다. 지형이 준비됐으면 true, 계속 기다려야 하면 false.
local function evaluate(s: State, part: BasePart, entry: Entry, now: number): boolean
	local grounded, nextSample, used = StreamGuard.checkFootprint(
		entry.Kind,
		part.Size.Z,
		s.cfg,
		entry.Sample,
		s.cfg.RaysPerFrame - s.used,
		function(x, z, center)
			return probeTerrain(s, part, entry.Kind, x, z, center)
		end
	)
	entry.Sample = nextSample
	s.used += used
	if grounded == nil then
		hide(s, part, entry)
		return false -- 다음 프레임에 나머지 검사점을 확인한다
	end
	local decision = StreamGuard.decide(grounded, entry.Since, now, s.cfg.SlowAfterSeconds)
	if decision ~= "Show" then
		hide(s, part, entry)
		local interval = if decision == "WaitSlow" then s.cfg.SlowRetrySeconds else s.cfg.RetrySeconds
		entry.NextAt = StreamGuard.nextCheck(now, interval)
		return false
	end
	if entry.Hidden then
		s.shown += 1
	else
		s.immediate += 1
	end
	restore(part, entry)
	return true
end

----------------------------------------------------------------------
-- 새 파트 / 매 프레임
----------------------------------------------------------------------

-- Workspace.Map 의 바로 아래 자식(폴더) 이름이 보호 대상인가
local function footprint(s: State, map: Instance, part: Instance): StreamGuard.Footprint?
	local node: Instance = part
	while node.Parent ~= nil and node.Parent ~= map do
		node = node.Parent
	end
	if node.Parent ~= map or not StreamGuard.isGuarded(s.cfg.Folders, node.Name) then
		return nil
	end
	if node.Name == Names.Folder.MapTrees then
		return "Tree"
	elseif node.Name == Names.Folder.MapRoads and part.Parent and part.Parent.Name ~= "Piers" then
		return "Road"
	end
	return "Center"
end

local function onAdded(s: State, map: Instance, instance: Instance)
	if s.destroyed or not instance:IsA("BasePart") then
		return
	end
	local part = instance :: BasePart
	local kind = footprint(s, map, part)
	if not kind or s.pending[part] ~= nil then
		return
	end
	local now = os.clock()
	local entry: Entry = {
		Kind = kind,
		Sample = 1,
		Since = now,
		NextAt = now,
		Original = part.LocalTransparencyModifier,
		Hidden = false,
	}
	if s.used < s.cfg.RaysPerFrame then
		if evaluate(s, part, entry, now) then
			return -- 처음부터 아래에 지형이 있었다: 한 번도 숨기지 않았다
		end
	else
		hide(s, part, entry) -- 이번 프레임 레이 예산이 끝났다: 숨긴 채 다음 프레임에 확인한다
	end
	s.pending[part] = entry
	table.insert(s.queue, part)
end

local function onHeartbeat(s: State)
	s.used = 0
	local queue = s.queue
	if #queue == 0 then
		return
	end
	local now = os.clock()
	local keep: { BasePart } = {}
	for _, part in queue do
		local entry = s.pending[part]
		if entry == nil then
			continue
		end
		-- 끝난 항목: 스트리밍으로 나갔거나, 지형을 확인해 보이게 됐다.
		local done = not part:IsDescendantOf(s.map :: Instance)
		if done then
			restore(part, entry)
		elseif entry.NextAt <= now and s.used < s.cfg.RaysPerFrame then
			done = evaluate(s, part, entry, now)
		end
		if done then
			s.pending[part] = nil
		else
			table.insert(keep, part)
		end
	end
	s.queue = keep
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function watchMap(s: State, map: Instance)
	if s.map ~= nil or s.destroyed then
		return
	end
	s.map = map
	s.janitor:Add(map.DescendantAdded:Connect(function(instance: Instance)
		onAdded(s, map, instance)
	end))
	for _, instance in map:GetDescendants() do
		onAdded(s, map, instance)
	end
end

local TerrainGuardController = {
	Name = "TerrainGuardController",
	Priority = 56,
}

function TerrainGuardController.Init(ctx: Context)
	local cfg: any = ctx.Config.StreamGuard
	assert(type(cfg) == "table", "TerrainGuardController: Config.StreamGuard 가 없다")
	if cfg.Enabled ~= true then
		return
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { Workspace.Terrain }

	local s: State = {
		janitor = Janitor.new(),
		cfg = cfg,
		mapHalf = ctx.Config.Map.Size / 2,
		map = nil,
		params = params,
		pending = {},
		queue = {},
		used = 0,
		hidden = 0,
		shown = 0,
		immediate = 0,
		destroyed = false,
	}
	state = s

	s.janitor:Add(RunService.Heartbeat:Connect(function()
		onHeartbeat(s)
	end))

	-- 맵 폴더는 서버가 맵을 만든 뒤에 생긴다(접속이 더 빠를 수 있다): 있으면 바로, 없으면 생길 때까지 기다리지 않고 자식 추가 신호로 잡는다.
	local map = Workspace:FindFirstChild(Names.Folder.Map)
	if map ~= nil then
		watchMap(s, map)
	else
		s.janitor:Add(Workspace.ChildAdded:Connect(function(child: Instance)
			if child.Name == Names.Folder.Map then
				watchMap(s, child)
			end
		end))
	end
end

function TerrainGuardController.getStats(): Stats
	local s = state
	if s == nil then
		return { Hidden = 0, Shown = 0, Immediate = 0, Pending = 0 }
	end
	local pending = 0
	for _ in s.pending do
		pending += 1
	end
	return { Hidden = s.hidden, Shown = s.shown, Immediate = s.immediate, Pending = pending }
end

return TerrainGuardController
