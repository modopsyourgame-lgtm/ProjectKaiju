--!strict
-- [Roblox · 클라이언트] 괴수 공격 컨트롤러 (Priority 64).
-- 하는 일: (1) 공격 입력: PC 는 마우스 왼쪽(누르고 있으면 연사), 모바일은 화면의 공격 버튼. 살아 있는 괴수일 때만 받는다.
--          로컬 쿨다운(MonsterHudState.attackReady, 서버가 알려 준 Attr.MonsterAttackCooldown)이 끝났을 때만 Monster.Attack(카메라 방향)을 보낸다.
--          (2) HUD: 쿨다운 막대·물 밖 경고·터치 공격 버튼(Ui/MonsterHudView)을 MonsterHudState.compute 결과대로 그린다.
--          (3) 공격 이펙트: 서버가 받아들인 공격(괴수 캐릭터의 Attr.MonsterAttackSeq 증가)에 반응해 모든 클라이언트가 같은 코드로 얇은 반투명 원판을 잠깐 보인다.
--          (4) 카메라: 내 캐릭터가 괴수이면 몸 높이에 맞춰 Player.CameraMax/MinZoomDistance 를 설정하고, 괴수가 아니게 되면 원래 값으로 되돌린다.
-- 하지 않는 일: 쿨다운·사거리·피해·대상 판정(서버 MonsterService 가 전부 다시 검증한다. 클라이언트 쿨다운은 표시·전송 절약용일 뿐), 표시 규칙(Logic/MonsterHudState).
--          4단계 전투 HUD(조준선·탄약)는 CombatController 가 괴수에게 숨긴다(MonsterHudState.shouldHideCombatHud).
-- 외부에 공개하는 함수는 없다(시험용 getView 만). 계약: docs/stages/stage-5a.md §3.9.
--
-- 수명주기: Init 에서 View 를 만들고 입력·Attribute·태그·카메라를 연결한다(대기 금지). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
-- 갱신은 이벤트가 있을 때만 한다(진영·스폰 단계·내 캐릭터·쿨다운 Attribute 변경은 task.defer 로 모아서 한 번).
-- Heartbeat 연결은 "살아 있는 내 괴수 몸이 있는 동안만" 하나 연결한다(연사·쿨다운 막대 갱신용). 그 밖에는 연결이 없다.
-- 이펙트 파트는 클라이언트 로컬 폴더 Workspace/MonsterFx 에 둔다(복제되지 않는다). Anchored·CanCollide/CanQuery/CanTouch = false.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local MonsterHudState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterHudState"))
local MonsterStats = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterStats"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local MonsterHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("MonsterHudView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 추적 중인 괴수 캐릭터 하나(공격 이펙트용): 마지막으로 본 MonsterAttackSeq 와 그 Attribute 변경 연결
type Tracked = {
	Seq: number,
	Connection: RBXScriptConnection,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모아서 정리한다
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터에 붙인 Attribute 연결(캐릭터가 바뀔 때마다 새로)
	config: any, -- 집계 Config
	monsterConfig: any, -- Config.Monster
	hudConfig: any, -- Config.Ui.MonsterHud
	waitTimeout: number, -- WaitForChild 대기 한도
	view: MonsterHudView.View?,
	mobile: boolean, -- 터치 UI 판정(CombatController.isMobile 과 같은 규칙)
	held: boolean, -- 공격 입력(마우스 왼쪽·터치 버튼)을 누르고 있다
	lastAttackAt: number?, -- 마지막으로 공격 요청을 보낸 서버 시각(로컬 쿨다운 기준)
	lastDirection: Vector3?, -- 마지막으로 보낸 공격 방향(내 이펙트 방향에 쓴다)
	heartbeat: RBXScriptConnection?, -- 살아 있는 괴수 몸이 있는 동안만 연결
	wasAnimating: boolean, -- 지난번 그렸을 때 쿨다운 막대가 보였다(끝나는 순간 한 번 더 그리려고)
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	tracked: { [Instance]: Tracked }, -- Tag.Monster 가 붙은 괴수 캐릭터 → 공격 Seq 추적
	fxFolder: Folder?, -- 이펙트 파트를 두는 로컬 폴더(처음 필요할 때 만든다)
	fxLive: { BasePart }, -- 지금 살아 있는 이펙트(오래된 것부터)
	originalMaxZoom: number?, -- Init 에서 저장한 원래 Player.CameraMaxZoomDistance
	originalMinZoom: number?,
	zoomApplied: boolean, -- 괴수 몸에 맞춘 줌을 설정해 둔 상태(복원할 것이 있다)
	destroyed: boolean,
}

local LOG_TAG = "Monster"

-- 이펙트 파트 폴더 이름(클라이언트 로컬. 복제되지 않는다 — 계약 §5)
local FX_FOLDER_NAME = "MonsterFx"
local FX_PART_NAME = "MonsterAttackFx"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"MonsterController: Config.Ui.MonsterHud." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI(공격 버튼)를 켤지 판정한다: 터치가 가능하면 키보드·마우스 연결 여부와 관계없이 표시. CombatController.isMobile 과 같은 규칙.
local function isMobile(): boolean
	return UserInputService.TouchEnabled
end

local function textBoxFocused(): boolean
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function readString(instance: Instance, attribute: string): string?
	local value = instance:GetAttribute(attribute)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- 내 캐릭터가 괴수 몸이면 그 Model(Attr.MonsterId 가 있다), 아니면 nil
local function monsterBody(player: Player): Model?
	local character = player.Character
	if character ~= nil and readString(character, Names.Attr.MonsterId) ~= nil then
		return character
	end
	return nil
end

-- 지금 HUD 상태(MonsterHudState.compute). 서버 값(진영·스폰 단계·캐릭터 Attribute)과 로컬 값(마지막 공격 시각·터치 여부)으로 계산한다.
local function computeViewModel(s: State, now: number): MonsterHudState.ViewModel
	local player = s.player
	local character = player.Character
	local cooldown: any = if character ~= nil then character:GetAttribute(Names.Attr.MonsterAttackCooldown) else nil
	local offWater: any = if character ~= nil then character:GetAttribute(Names.Attr.MonsterOffWater) else nil
	return MonsterHudState.compute({
		Faction = readString(player, Names.Attr.Faction),
		MonsterFaction = Names.Faction.Monster,
		Phase = readString(player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		HasMonsterBody = monsterBody(player) ~= nil,
		Now = now,
		LastAttackAt = s.lastAttackAt,
		Cooldown = if Validate.finite(cooldown) then cooldown :: number else nil,
		OffWater = if type(offWater) == "boolean" then offWater else nil,
		IsTouch = s.mobile,
		Strings = s.config.Strings,
	})
end

----------------------------------------------------------------------
-- 카메라 줌 (몸 크기에 맞춤 · 복원)
----------------------------------------------------------------------

-- Player 의 줌 거리를 설정한다. 최대 < 최소 가 되는 순간이 없도록 늘릴 때는 최대를, 줄일 때는 최소를 먼저 바꾼다.
local function setZoom(player: Player, minZoom: number, maxZoom: number)
	if maxZoom >= player.CameraMaxZoomDistance then
		player.CameraMaxZoomDistance = maxZoom
		player.CameraMinZoomDistance = minZoom
	else
		player.CameraMinZoomDistance = minZoom
		player.CameraMaxZoomDistance = maxZoom
	end
end

local function restoreZoom(s: State)
	if not s.zoomApplied then
		return
	end
	s.zoomApplied = false
	local maxZoom, minZoom = s.originalMaxZoom, s.originalMinZoom
	if maxZoom ~= nil and minZoom ~= nil then
		setZoom(s.player, minZoom, maxZoom)
	end
end

-- 실제 외형은 서버가 잰 크기로 줌 거리를 정하고, 괴수에서 나가면 원래 값으로 되돌린다.
local function updateZoom(s: State)
	if s.destroyed or s.originalMaxZoom == nil then
		return -- 줌 거리를 다룰 수 없는 환경(원래 값을 못 읽었다)
	end
	local body = monsterBody(s.player)
	if body == nil then
		restoreZoom(s)
		return
	end
	local size = body:GetAttribute(Names.Attr.MonsterBodySize)
	local height = if typeof(size) == "Vector3" then size.Y else body:GetExtentsSize().Y
	if not Validate.number(height) or height <= 0 then
		return -- 몸이 아직 완전하지 않다(파트가 없음). 다음 변경 때 다시 계산한다.
	end
	local diagonal = if typeof(size) == "Vector3" then size.Magnitude else nil
	local ok, distances = pcall(MonsterStats.cameraDistances, s.monsterConfig, height, diagonal)
	if not ok then
		Log.warn(LOG_TAG, "카메라 줌 계산 실패: %s", tostring(distances))
		return
	end
	s.zoomApplied = true
	setZoom(s.player, distances.Min, distances.Max)
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

local onHeartbeat -- 아래에서 정의(refresh 가 연결한다)

-- 서버 값 + 로컬 상태로 HUD 상태를 계산해서 View 에 반영하고, 살아 있는 괴수 몸이 있는 동안만 Heartbeat 를 연결한다.
local function refresh(s: State)
	if s.destroyed then
		return
	end
	local viewModel = computeViewModel(s, serverNow())
	local view = s.view
	if view ~= nil then
		view:Render(viewModel)
	end
	s.wasAnimating = viewModel.CooldownVisible

	if viewModel.Visible then
		if s.heartbeat == nil then
			s.heartbeat = RunService.Heartbeat:Connect(function()
				onHeartbeat(s)
			end)
		end
	else
		s.held = false -- 죽거나 괴수가 아니게 되면 누르고 있던 공격은 끝난다
		stopTicking(s)
	end
end

-- 같은 프레임에 여러 번 일어난 변경(Attribute 여러 개 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refresh(s)
	end)
end

-- 화면 크기·터치 여부를 View 에 알린다.
local function applyLayout(s: State)
	local view = s.view
	local camera = workspace.CurrentCamera
	if view == nil or camera == nil then
		return
	end
	local size = camera.ViewportSize
	s.mobile = isMobile()
	view:SetLayout({ w = size.X, h = size.Y }, s.mobile)
	requestRefresh(s)
end

-- 현재 카메라의 화면 크기 변경을 지켜본다(카메라가 바뀌면 다시 연결).
local function watchCamera(s: State)
	local previous = s.cameraConnection
	if previous ~= nil then
		previous:Disconnect()
		s.cameraConnection = nil
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		s.cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyLayout(s)
		end)
	end
	applyLayout(s)
end

----------------------------------------------------------------------
-- 공격 입력
----------------------------------------------------------------------

-- 지금 공격 입력을 받아도 되는가: 살아 있는 괴수 몸이 있고(HUD 가 보이는 상태와 같다), 다른 UI 가 처리한 입력이 아니고, 채팅 입력 중이 아닐 때.
local function canAct(s: State, gameProcessed: boolean): boolean
	return not s.destroyed and not gameProcessed and not textBoxFocused() and computeViewModel(s, serverNow()).Visible
end

-- 쿨다운이 끝났으면 서버에 공격 의도(카메라가 보는 방향)를 보낸다. 서버가 쿨다운·방향을 다시 검증한다. 보냈으면 true.
local function tryAttack(s: State, now: number): boolean
	local camera = workspace.CurrentCamera
	if camera == nil then
		return false
	end
	if not computeViewModel(s, now).AttackEnabled then
		return false
	end
	local look = camera.CFrame.LookVector
	Net.fireServer(Names.Remote.MonsterAttack, look)
	s.lastAttackAt = now
	s.lastDirection = look
	refresh(s) -- 쿨다운 막대를 바로 채운다
	return true
end

-- 공격 시작(마우스 왼쪽 누름·공격 버튼 누름). 누르고 있는 동안은 Heartbeat 가 쿨다운이 끝날 때마다 이어서 보낸다.
local function beginAttack(s: State)
	s.held = true
	tryAttack(s, serverNow())
end

local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	if canAct(s, gameProcessed) then
		beginAttack(s)
	end
end

local function onInputEnded(s: State, input: InputObject)
	-- 뗌은 막지 않는다(채팅을 열면서 놓아도 연사가 멈춰야 한다)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		s.held = false
	end
end

function onHeartbeat(s: State)
	if s.destroyed then
		return
	end
	local now = serverNow()
	if s.held then
		tryAttack(s, now)
	end
	-- 쿨다운 막대가 움직이는 동안(그리고 끝나는 순간 한 번 더)만 매 프레임 그린다. 그 밖의 변경은 이벤트로 갱신된다.
	-- 몸이 사라졌다면(보이지 않음) 여기서 연결을 끊고 숨긴다.
	local viewModel = computeViewModel(s, now)
	if not viewModel.Visible or viewModel.CooldownVisible or s.wasAnimating then
		refresh(s)
	end
end

----------------------------------------------------------------------
-- 공격 이펙트 (서버가 받아들인 공격 = Attr.MonsterAttackSeq 증가)
----------------------------------------------------------------------

local function removeFx(s: State, part: BasePart)
	local index = table.find(s.fxLive, part)
	if index ~= nil then
		table.remove(s.fxLive, index)
	end
	part:Destroy()
end

local function fxFolder(s: State): Folder
	local folder = s.fxFolder
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = FX_FOLDER_NAME
		folder.Parent = workspace
		s.fxFolder = folder
	end
	return folder :: Folder
end

-- 괴수 캐릭터 하나의 공격 이펙트를 만든다. 너무 멀면(AttackFxMaxDistance) 생략, 동시에 AttackFxMaxLive 개까지(넘으면 가장 오래된 것부터 지운다).
local function spawnFx(s: State, model: Model)
	local ui = s.hudConfig
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end
	local origin = root.Position
	local camera = workspace.CurrentCamera
	if camera ~= nil and (origin - camera.CFrame.Position).Magnitude > ui.AttackFxMaxDistance then
		return
	end
	-- 방향: 내 괴수는 마지막으로 보낸 방향, 남의 괴수는 몸이 바라보는 방향(서버가 받아들인 방향은 복제되지 않는다)
	local look: Vector3 = root.CFrame.LookVector
	if model == s.player.Character and s.lastDirection ~= nil then
		look = s.lastDirection
	end
	local habitat = readString(model, Names.Attr.MonsterHabitat) or ""
	local plan = MonsterHudState.attackFx(
		s.monsterConfig,
		habitat,
		{ x = origin.X, y = origin.Y, z = origin.Z },
		{ x = look.X, y = look.Y, z = look.Z }
	)

	local part = Instance.new("Part")
	part.Name = FX_PART_NAME
	part.Shape = Enum.PartType.Cylinder -- 원판: 원기둥의 축(X)을 위로 눕힌다
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	local rgb: { number } = ui.AttackFxColor
	part.Color = Color3.fromRGB(rgb[1], rgb[2], rgb[3])
	part.Transparency = ui.AttackFxTransparency
	local diameter = plan.Radius * 2
	part.Size = Vector3.new(ui.AttackFxThickness, diameter, diameter)
	part.CFrame = CFrame.new(Vector3.new(plan.Position.x, plan.Position.y, plan.Position.z))
		* CFrame.Angles(0, math.rad(plan.Yaw), math.rad(90))
	part.Parent = fxFolder(s)

	table.insert(s.fxLive, part)
	while #s.fxLive > ui.AttackFxMaxLive do
		removeFx(s, s.fxLive[1])
	end
	task.delay(ui.AttackFxLifetime, function()
		removeFx(s, part) -- 이미 지워졌으면 아무 일도 없다(Destroy 는 여러 번 불러도 안전)
	end)
end

-- 추적 중인 괴수의 MonsterAttackSeq 가 바뀌었다. 늘어났을 때만(서버가 받아들인 공격) 이펙트를 만든다.
local function onAttackSeq(s: State, model: Model)
	local entry = s.tracked[model]
	if entry == nil or s.destroyed then
		return
	end
	local value = model:GetAttribute(Names.Attr.MonsterAttackSeq)
	if not Validate.finite(value) then
		return
	end
	local seq = value :: number
	local increased = seq > entry.Seq
	entry.Seq = seq
	if increased then
		spawnFx(s, model)
	end
end

-- Tag.Monster 가 붙은 괴수 캐릭터를 추적한다. 지금 Seq 를 기준으로 삼아서(이미 일어난 공격은 그리지 않는다) 늘어날 때만 반응한다.
local function trackMonster(s: State, instance: Instance)
	if s.destroyed or s.tracked[instance] ~= nil or not instance:IsA("Model") then
		return
	end
	local model = instance :: Model
	local initial = model:GetAttribute(Names.Attr.MonsterAttackSeq)
	local connection = model:GetAttributeChangedSignal(Names.Attr.MonsterAttackSeq):Connect(function()
		onAttackSeq(s, model)
	end)
	s.tracked[instance] = { Seq = if Validate.finite(initial) then initial :: number else 0, Connection = connection }
end

local function untrackMonster(s: State, instance: Instance)
	local entry = s.tracked[instance]
	if entry ~= nil then
		entry.Connection:Disconnect()
		s.tracked[instance] = nil
	end
end

----------------------------------------------------------------------
-- 내 캐릭터
----------------------------------------------------------------------

-- 내 캐릭터가 바뀌었다(또는 처음): 그 캐릭터의 Attribute 변화(괴수 여부·쿨다운·물 밖)를 지켜보고 줌을 다시 정한다.
local function bindCharacter(s: State)
	s.characterJanitor:Cleanup()
	local character = s.player.Character
	if character ~= nil then
		s.characterJanitor:Add(character:GetAttributeChangedSignal(Names.Attr.MonsterId):Connect(function()
			updateZoom(s)
			requestRefresh(s)
		end))
		s.characterJanitor:Add(character:GetAttributeChangedSignal(Names.Attr.MonsterBodySize):Connect(function()
			updateZoom(s)
		end))
		for _, attribute in { Names.Attr.MonsterAttackCooldown, Names.Attr.MonsterOffWater } do
			s.characterJanitor:Add(character:GetAttributeChangedSignal(attribute):Connect(function()
				requestRefresh(s)
			end))
		end
	end
	updateZoom(s)
	requestRefresh(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = MonsterHudView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.AttackPressed:Connect(function()
		if canAct(s, false) then
			beginAttack(s)
		end
	end))
	s.janitor:Add(view.AttackReleased:Connect(function()
		s.held = false
	end))
	watchCamera(s)
	refresh(s)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	restoreZoom(s)
	s.destroyed = true
	stopTicking(s)
	for instance in table.clone(s.tracked) do
		untrackMonster(s, instance)
	end
	for _, part in table.clone(s.fxLive) do
		part:Destroy()
	end
	table.clear(s.fxLive)
	local folder = s.fxFolder
	if folder ~= nil then
		folder:Destroy()
		s.fxFolder = nil
	end
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	s.view = nil
end

local MonsterController = {
	Name = "MonsterController",
	Priority = 64,
}

function MonsterController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "MonsterController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ui: any = config.Ui.MonsterHud

	local originalMax: any = player.CameraMaxZoomDistance
	local originalMin: any = player.CameraMinZoomDistance
	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		config = config,
		monsterConfig = config.Monster,
		hudConfig = ui,
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		view = nil,
		mobile = isMobile(),
		held = false,
		lastAttackAt = nil,
		lastDirection = nil,
		heartbeat = nil,
		wasAnimating = false,
		refreshQueued = false,
		cameraConnection = nil,
		tracked = {},
		fxFolder = nil,
		fxLive = {},
		originalMaxZoom = if Validate.finite(originalMax) then originalMax :: number else nil,
		originalMinZoom = if Validate.finite(originalMin) then originalMin :: number else nil,
		zoomApplied = false,
		destroyed = false,
	}
	state = s

	-- 입력(마우스 왼쪽). 모바일 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))
	s.janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		onInputEnded(s, input)
	end))

	-- 내 진영·스폰 단계가 바뀔 때, 내 캐릭터가 바뀔 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			requestRefresh(s)
		end))
	end
	s.janitor:Add(player:GetPropertyChangedSignal("Character"):Connect(function()
		bindCharacter(s)
	end))
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))

	-- 공격 이펙트: 괴수 캐릭터(Tag.Monster)를 모두 추적한다
	local tag = Names.Tag.Monster
	s.janitor:Add(CollectionService:GetInstanceAddedSignal(tag):Connect(function(instance: Instance)
		trackMonster(s, instance)
	end))
	s.janitor:Add(CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance: Instance)
		untrackMonster(s, instance)
	end))
	for _, instance in CollectionService:GetTagged(tag) do
		trackMonster(s, instance)
	end

	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	bindCharacter(s) -- 이미 괴수 캐릭터가 있다면(접속 직후 재시작 등) 줌을 맞춘다

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupView(s, playerGui)
	end
end

function MonsterController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 괴수 HUD 를 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function MonsterController.getView(): MonsterHudView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

return MonsterController
