--!strict
-- [Roblox · 클라이언트] 감지 공유 컨트롤러 (Priority 66). 계약: docs/stages/stage-5b.md §3.8·§6, 결정 D-120~D-122.
-- 사양: "어떤 괴수든 감지 범위 안에 인간이 들어오면 그 인간(차량에 타고 있으면 차량 전체)에 빨간 테두리(Highlight)가 생기고, 접속 중인 모든 괴수 화면에 보인다. 인간 화면에는 보이지 않는다.
--        벽 너머로도 보인다(Config 토글). Roblox의 동시 Highlight 표시 한도(약 31개)를 넘으면 각 괴수 기준 가까운 순으로 우선 표시한다."
-- 하는 일: 서버가 괴수 진영 클라이언트에게만 보내는 감지 목록(Detection.State)을 받아서, 내가 괴수일 때만 대상 Model 에 로컬 Highlight 를 만든다·지운다.
--          규칙(낡은 Seq 버리기·페이로드 정규화·가까운 순 선택·만들고 지울 목록·스타일)은 전부 Logic/DetectionUiState 가 정하고, 이 컨트롤러는 Instance 를 만들고 지우는 일만 한다.
-- 하지 않는 일: 감지 범위·유지 시간·대상 해석(서버 DetectionService 가 전부 정한다. 클라이언트는 받은 목록을 그릴 뿐이다).
-- 외부에 공개하는 함수는 없다(시험용 getState 만).
--
-- 수명주기: Init 에서 Player Attribute Faction 구독과 정리 연결만 한다(대기 금지). Net.onClientEvent 는 Start 맨 앞에서 연결한다(Net.* 는 서버가 리모트를 만들 때까지 대기한다).
-- Highlight 는 클라이언트 로컬 폴더 Workspace/DetectionHighlights(처음 필요할 때 만든다. 복제되지 않는다)에 둔다. 속성을 다 정한 뒤 Parent 를 지정한다.
-- 갱신: 새 메시지가 오면 즉시 한 번, 그 뒤에는 ClientRefreshInterval 마다(Heartbeat 는 "괴수 ∧ 대상 있음"일 때만 하나 연결). 존재하는 Highlight 수가 limit 를 넘는 순간이 없다(지우기 먼저).
-- 괴수 진영이 아니게 되면(진영 전환·인간으로 부활) 받은 목록·마지막 Seq 를 비우고 모든 Highlight 를 즉시 파괴한다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local DetectionUiState = require(Shared:WaitForChild("Logic"):WaitForChild("DetectionUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 지금 Highlight 가 붙어 있는 대상 하나
type Shown = {
	Highlight: Highlight,
	Adornee: Instance,
	Nameplate: BillboardGui?,
	Humanoid: Humanoid?,
	DisplayDistanceType: Enum.HumanoidDisplayDistanceType?,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	cfg: any, -- Config.Detection
	enabled: boolean, -- 내가 괴수 진영이다(DetectionUiState.enabled)
	lastSeq: number?, -- 마지막으로 받아들인 Seq
	targets: { [string]: Instance }, -- 서버가 보낸 대상(Id → Instance. 스트리밍되지 않은 것은 이미 빠져 있다)
	shown: { [string]: Shown }, -- 지금 만들어 둔 Highlight(Id → ...)
	folder: Folder?, -- 로컬 폴더(처음 필요할 때 만든다)
	heartbeat: RBXScriptConnection?, -- 괴수이고 대상이 있는 동안만 연결
	accumulator: number, -- 마지막 재계산 뒤 흐른 시간
	destroyed: boolean,
}

-- 클라이언트 로컬 폴더·Highlight 이름(복제되지 않는다 — 계약 §5)
local FOLDER_NAME = "DetectionHighlights"
local HIGHLIGHT_NAME = "DetectionHighlight"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function readFaction(player: Player): string?
	local value = player:GetAttribute(Names.Attr.Faction)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

local function colorOf(rgb: { number }): Color3
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function positionOf(instance: Instance): Vector3?
	local ok, pivot = pcall(function()
		return (instance :: any):GetPivot()
	end)
	if not ok or pivot == nil then
		return nil
	end
	return (pivot :: CFrame).Position
end

-- 가까운 순의 기준점 = 내 캐릭터 루트(없으면 카메라 위치, 그것도 없으면 원점)
local function originOf(s: State): DetectionUiState.Vec3
	local character = s.player.Character
	local root: Instance? = nil
	if character ~= nil then
		root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	end
	local position: Vector3? = nil
	if root ~= nil and root:IsA("BasePart") then
		position = (root :: BasePart).Position
	else
		local camera = workspace.CurrentCamera
		if camera ~= nil then
			position = camera.CFrame.Position
		end
	end
	if position == nil then
		return { x = 0, y = 0, z = 0 }
	end
	return { x = position.X, y = position.Y, z = position.Z }
end

----------------------------------------------------------------------
-- Highlight 만들고 지우기
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

local function destroyShown(s: State, id: string)
	local entry = s.shown[id]
	if entry ~= nil then
		s.shown[id] = nil
		entry.Highlight:Destroy()
		if entry.Nameplate then
			entry.Nameplate:Destroy()
		end
		if entry.Humanoid and entry.DisplayDistanceType then
			entry.Humanoid.DisplayDistanceType = entry.DisplayDistanceType
		end
	end
end

local function destroyAll(s: State)
	for id in table.clone(s.shown) do
		destroyShown(s, id)
	end
end

local function localFolder(s: State): Folder
	local existing = s.folder
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = workspace
	s.folder = folder
	return folder
end

-- 후보 하나의 Highlight 를 만든다: 속성을 다 정한 뒤 Parent 를 지정한다.
local function createHighlight(s: State, candidate: DetectionUiState.Candidate, style: DetectionUiState.Style)
	local highlight = Instance.new("Highlight")
	highlight.Name = HIGHLIGHT_NAME
	highlight.Adornee = candidate.Instance
	highlight.FillColor = colorOf(style.FillColor)
	highlight.OutlineColor = colorOf(style.OutlineColor)
	highlight.FillTransparency = style.FillTransparency
	highlight.OutlineTransparency = style.OutlineTransparency
	highlight.DepthMode = (Enum.HighlightDepthMode :: any)[style.DepthMode]
	highlight.Enabled = true
	highlight.Parent = localFolder(s)
	s.shown[candidate.Id] = { Highlight = highlight, Adornee = candidate.Instance }
end

-- 캐릭터와 머리·진영 속성이 서로 다른 시점에 복제될 수 있다.
local function showNameplate(s: State, shown: Shown)
	if shown.Nameplate ~= nil then
		return
	end
	local character = shown.Adornee
	local faction = character:GetAttribute(Names.Attr.Faction)
	if character:IsA("Model") and (faction == Names.Faction.Military or faction == Names.Faction.Civilian) then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local head = character:FindFirstChild("Head")
		if humanoid and head and head:IsA("BasePart") then
			shown.Humanoid = humanoid
			shown.DisplayDistanceType = humanoid.DisplayDistanceType
			humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			local cfg = s.cfg.Nameplate
			local gui = Instance.new("BillboardGui")
			gui.Name = "DetectedName"
			gui.Adornee = head
			gui.Size = UDim2.fromOffset(cfg.Width, cfg.Height)
			gui.StudsOffsetWorldSpace = Vector3.new(0, cfg.Offset, 0)
			gui.AlwaysOnTop = shown.Highlight.DepthMode == Enum.HighlightDepthMode.AlwaysOnTop
			local text = Instance.new("TextLabel")
			text.BackgroundTransparency = 1
			text.TextSize = cfg.TextSize
			text.TextTruncate = Enum.TextTruncate.AtEnd
			text.TextColor3 = Color3.new(1, 1, 1)
			text.TextStrokeTransparency = 0
			text.Size = UDim2.fromScale(1, 1)
			text.Text = if humanoid.DisplayName ~= "" then humanoid.DisplayName else character.Name
			text.Parent = gui
			gui.Parent = head
			shown.Nameplate = gui
		end
	end
end

-- 서버가 보낸 대상 중 지금 보이는(스트리밍되어 있고 workspace 안에 있는) 것을 가까운 순으로 골라 Highlight 를 맞춘다.
local function update(s: State)
	if s.destroyed then
		return
	end
	if not s.enabled then
		destroyAll(s)
		stopTicking(s)
		return
	end

	-- 밖에서 파괴된 Highlight 는 없는 것으로 본다(다시 만들어진다)
	for id, entry in table.clone(s.shown) do
		if entry.Highlight.Parent == nil then
			destroyShown(s, id)
		end
	end

	local candidates: { DetectionUiState.Candidate } = {}
	for id, instance in s.targets do
		if instance:IsDescendantOf(workspace) then
			local position = positionOf(instance)
			if position ~= nil then
				table.insert(candidates, {
					Id = id,
					Instance = instance,
					Position = { x = position.X, y = position.Y, z = position.Z },
				})
			end
		end
	end
	local wanted = DetectionUiState.rank(originOf(s), candidates, DetectionUiState.limit(s.cfg))

	local shownMap: { [string]: any } = {}
	for id, entry in s.shown do
		shownMap[id] = entry.Adornee
	end
	local plan = DetectionUiState.plan(shownMap, wanted)

	-- 지우기 먼저(동시에 존재하는 Highlight 수가 한도를 넘는 순간이 없게)
	for _, id in plan.Destroy do
		destroyShown(s, id)
	end
	if #plan.Create > 0 then
		local style = DetectionUiState.style(s.cfg)
		for _, candidate in plan.Create do
			createHighlight(s, candidate, style)
		end
	end
	for _, shown in s.shown do
		showNameplate(s, shown)
	end
end

local function onHeartbeat(s: State, dt: number)
	s.accumulator += dt
	if s.accumulator >= s.cfg.ClientRefreshInterval then
		s.accumulator = 0
		update(s)
	end
end

-- "괴수 ∧ 대상 있음"일 때만 Heartbeat 를 하나 연결한다.
local function syncTicking(s: State)
	if s.enabled and not s.destroyed and next(s.targets) ~= nil then
		if s.heartbeat == nil then
			s.accumulator = 0
			s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
				onHeartbeat(s, dt)
			end)
		end
	else
		stopTicking(s)
	end
end

----------------------------------------------------------------------
-- 수신
----------------------------------------------------------------------

-- 외부 페이로드 방어: Instance 가 아닌 값은 nil 로 바꾼 사본을 만든다(normalize 가 nil 대상을 건너뛴다).
local function sanitize(payload: any): any
	if type(payload) ~= "table" or type(payload.Targets) ~= "table" then
		return payload
	end
	local targets: { any } = {}
	for index = 1, #payload.Targets do
		local entry = payload.Targets[index]
		if type(entry) == "table" then
			local instance = entry.Instance
			table.insert(targets, {
				Id = entry.Id,
				Instance = if typeof(instance) == "Instance" then instance else nil,
				IsVehicle = entry.IsVehicle,
			})
		else
			table.insert(targets, entry)
		end
	end
	return { Seq = payload.Seq, Targets = targets }
end

local function onDetectionState(s: State, payload: any)
	if s.destroyed or not s.enabled then
		return -- 인간(또는 진영 미선택)에게는 보이지 않는다. 서버도 괴수에게만 보내지만 여기서도 거른다.
	end
	local normalized = DetectionUiState.normalize(sanitize(payload))
	if normalized == nil or not DetectionUiState.accept(s.lastSeq, normalized.Seq) then
		return
	end
	s.lastSeq = normalized.Seq
	local targets: { [string]: Instance } = {}
	for _, target in normalized.Targets do
		targets[target.Id] = target.Instance
	end
	s.targets = targets
	update(s)
	syncTicking(s)
end

-- 내 진영이 바뀌었다. 괴수가 아니게 되면 받은 목록·마지막 Seq 를 비우고 Highlight 를 전부 즉시 파괴한다.
local function onFactionChanged(s: State)
	if s.destroyed then
		return
	end
	local enabled = DetectionUiState.enabled(readFaction(s.player), Names.Faction.Monster)
	if enabled == s.enabled then
		return
	end
	s.enabled = enabled
	if not enabled then
		s.targets = {}
		s.lastSeq = nil
		destroyAll(s)
	end
	syncTicking(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopTicking(s)
	destroyAll(s)
	local folder = s.folder
	if folder ~= nil then
		folder:Destroy()
		s.folder = nil
	end
	s.targets = {}
	s.janitor:Cleanup()
end

local DetectionController = {
	Name = "DetectionController",
	Priority = 66,
}

function DetectionController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "DetectionController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.Detection
	assert(type(cfg) == "table", "DetectionController: Config.Detection 이 없다")

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		cfg = cfg,
		enabled = DetectionUiState.enabled(readFaction(player), Names.Faction.Monster),
		lastSeq = nil,
		targets = {},
		shown = {},
		folder = nil,
		heartbeat = nil,
		accumulator = 0,
		destroyed = false,
	}
	state = s

	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		onFactionChanged(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
end

function DetectionController.Start(_ctx: Context)
	-- 서버 이벤트(Net.* 는 서버가 리모트를 만들 때까지 대기하므로 Init 이 아니라 Start 맨 앞에서 연결한다)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	s.janitor:Add(Net.onClientEvent(Names.Remote.DetectionState, function(payload: any)
		onDetectionState(s, payload)
	end))
end

-- 시험·점검용 읽기 전용 접근
function DetectionController.getState(): {
	Enabled: boolean,
	LastSeq: number?,
	TargetCount: number,
	HighlightCount: number,
	Ticking: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	local targetCount, highlightCount = 0, 0
	for _ in s.targets do
		targetCount += 1
	end
	for _ in s.shown do
		highlightCount += 1
	end
	return {
		Enabled = s.enabled,
		LastSeq = s.lastSeq,
		TargetCount = targetCount,
		HighlightCount = highlightCount,
		Ticking = s.heartbeat ~= nil,
	}
end

return DetectionController
