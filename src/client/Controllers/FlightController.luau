--!strict
-- [Roblox · 클라이언트] 항공형 비행 컨트롤러 (Priority 65). 계약: docs/stages/stage-5b.md §3.8·§6, 결정 D-123~D-126.
-- 사양: "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." "PC 와 모바일 모두 지원."
-- 하는 일: (1) 토글 입력: PC 는 전환 키(기본 F), 모바일은 화면의 전환 버튼 → 서버에 Monster.ToggleFlight(인자 없음). 로컬 쿨다운(FlightHudState.ToggleEnabled)이 끝났을 때만 보낸다.
--          (2) 비행 제약: 서버가 내 캐릭터에 쓴 Attribute MonsterFlying(true)에 반응해 루트에 로컬 Attachment·LinearVelocity·AlignOrientation 을 붙이고
--              Humanoid.PlatformStand = true·AutoRotate = false 로 바꾼다(원래 값은 저장했다가 되돌린다). 사망·진영/스폰 단계 변경·캐릭터 교체·MonsterFlying 해제 때 전부 파괴·복원한다.
--          (3) 매 프레임(비행 제약이 있는 동안만): Humanoid.MoveDirection(카메라 기준 WASD·스틱)과 상승/하강 입력(PC Space/Config.Flight.Keys.Descend(기본 LeftControl) 누르고 있는 동안·터치 버튼)으로 목표 속도(Logic/Flight.targetVelocity)를 정해
--              LinearVelocity 에 쓰고, 카메라가 보는 수평 방향으로 몸을 돌린다. (4) HUD(Ui/FlightHudView)를 FlightHudState.compute 결과대로 그린다.
-- 하지 않는 일: 비행 허가·속도 한도·고도 제한의 최종 판정(서버 FlightService 가 전부 다시 검증한다. 클라이언트의 속도·고도 제한은 표시·조종 편의일 뿐이다), 표시 규칙(Logic/FlightHudState).
-- 외부에 공개하는 함수는 없다(시험용 getView·getState 만).
--
-- 수명주기: Init 에서 View·입력·Attribute 구독을 연결한다(대기 금지). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
-- 갱신은 이벤트가 있을 때만 한다(HUD 는 변경을 task.defer 로 모아서 한 번). Heartbeat 연결은 "비행 제약이 있는 동안만" 하나(속도 갱신·고도 알약 갱신). 그 밖에는 연결이 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local HabitatsData = require(Shared:WaitForChild("Data"):WaitForChild("Habitats"))
local Flight = require(Shared:WaitForChild("Logic"):WaitForChild("Flight"))
local FlightHudState = require(Shared:WaitForChild("Logic"):WaitForChild("FlightHudState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local FlightHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("FlightHudView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 지금 붙어 있는 비행 제약 한 벌(내 캐릭터 하나에 대한 것)과 되돌릴 Humanoid 원래 값
type Rig = {
	Character: Model,
	Root: BasePart,
	Humanoid: Humanoid,
	Attachment: Attachment,
	Velocity: LinearVelocity,
	Align: AlignOrientation,
	SavedPlatformStand: boolean,
	SavedAutoRotate: boolean,
	Direction: { x: number, z: number }, -- 마지막으로 몸을 돌린 수평 방향(카메라가 거의 수직이면 이것을 유지한다)
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	characterJanitor: Janitor.Janitor, -- 내 현재 캐릭터에 붙인 연결(캐릭터가 바뀔 때마다 새로)
	config: any, -- 집계 Config
	flightConfig: any, -- Config.Monster.Flight
	hudConfig: any, -- Config.Ui.FlightHud
	waitTimeout: number,
	view: FlightHudView.View?,
	mobile: boolean, -- 터치 UI 판정(MonsterController.isMobile 과 같은 규칙, D-097)
	lastToggleAt: number?, -- 마지막으로 전환 요청을 보낸 서버 시각(로컬 쿨다운 기준)
	touchAscend: boolean, -- 터치 상승 버튼을 누르고 있다
	touchDescend: boolean,
	rig: Rig?, -- 비행 제약(없으면 비행 중이 아니다)
	heartbeat: RBXScriptConnection?, -- 비행 제약이 있는 동안만 연결
	altitudeAccumulator: number, -- 마지막 HUD 고도 갱신 뒤 흐른 시간
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "Flight"

-- 로컬 제약 이름(내 캐릭터 루트 아래에만 있고 복제되지 않는다)
local ATTACHMENT_NAME = "FlightAttachment"
local VELOCITY_NAME = "FlightVelocity"
local ALIGN_NAME = "FlightAlign"

local REFRESH_SLACK_SECONDS = 0.01 -- 기술적 여유(초): 쿨다운 끝 갱신 예약이 경계에서 일찍 깨는 것을 막는다(게임플레이 수치 아님)

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"FlightController: Config.Ui.FlightHud." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI 를 켤지 판정: 터치가 가능하면 키보드·마우스 연결 여부와 관계없이 표시(MonsterController.isMobile 과 같은 규칙)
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

local function readNumber(instance: Instance, attribute: string): number?
	local value = instance:GetAttribute(attribute)
	if Validate.finite(value) then
		return value :: number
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

local function rootOf(character: Model): BasePart?
	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function humanoidOf(character: Model): Humanoid?
	return character:FindFirstChildOfClass("Humanoid")
end

-- 내 괴수가 항공형(비행 가능 서식지)인가. 서식지를 모르면 false.
local function canFly(character: Model?): boolean
	if character == nil then
		return false
	end
	local habitat = readString(character, Names.Attr.MonsterHabitat)
	local info = if habitat ~= nil then (HabitatsData.Info :: any)[habitat] else nil
	return type(info) == "table" and info.CanFly == true
end

local function isMonsterFaction(player: Player): boolean
	return readString(player, Names.Attr.Faction) == Names.Faction.Monster
end

-- 살아 있는가: 서버가 알려 준 스폰 단계가 Alive 이고 Humanoid 체력이 남아 있다(Humanoid 가 없으면 단계만 본다)
local function isAlive(player: Player): boolean
	if readString(player, Names.Attr.SpawnPhase) ~= SpawnFlow.Phase.Alive then
		return false
	end
	local character = player.Character
	local humanoid = if character ~= nil then humanoidOf(character) else nil
	return humanoid == nil or humanoid.Health > 0
end

-- 고도 = 루트 Y - 서버가 알려 준 기준 높이(Attr.MonsterFlightBaseY). 모르면 nil.
local function currentAltitude(character: Model?): number?
	if character == nil then
		return nil
	end
	local root = rootOf(character)
	if root == nil then
		return nil
	end
	return Flight.altitude(root.Position.Y, readNumber(character, Names.Attr.MonsterFlightBaseY))
end

-- 로컬(버튼·키) 쿨다운 = 서버 ToggleCooldown + 여유(Client.ToggleCooldownMargin). 서버는 받은 시각 간격으로 판정하므로 지터에도 경계 요청이 거절되지 않게 한다.
local function localCooldown(s: State): number
	local client: any = s.flightConfig.Client
	return s.flightConfig.ToggleCooldown + client.ToggleCooldownMargin
end

local function cursorKey(s: State, character: Model?): string?
	local cursor = s.flightConfig.CursorRelease
	local id = if character then readString(character, Names.Attr.MonsterId) else nil
	return if cursor and id and cursor.Monsters[id] then cursor.Key else nil
end

-- 지금 HUD 상태(FlightHudState.compute). 서버 값(진영·스폰 단계·캐릭터 Attribute)과 로컬 값(마지막 전환 시각·터치 여부)으로 계산한다.
local function computeViewModel(s: State, now: number): FlightHudState.ViewModel
	local player = s.player
	local character = player.Character
	local flying: any = if character ~= nil then character:GetAttribute(Names.Attr.MonsterFlying) else nil
	return FlightHudState.compute({
		Faction = readString(player, Names.Attr.Faction),
		MonsterFaction = Names.Faction.Monster,
		Phase = readString(player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		HasMonsterBody = monsterBody(player) ~= nil,
		CanFly = canFly(character),
		FlightEnabled = s.flightConfig.Enabled == true,
		Flying = if type(flying) == "boolean" then flying else nil,
		Altitude = currentAltitude(character),
		IsTouch = s.mobile,
		Now = now,
		LastToggleAt = s.lastToggleAt,
		Cooldown = localCooldown(s),
		Keys = s.flightConfig.Keys,
		CursorKey = cursorKey(s, character),
		Strings = s.config.Strings,
	})
end

----------------------------------------------------------------------
-- 비행 제약 (만들기·파괴하기. 멱등)
----------------------------------------------------------------------

local function stopTicking(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		connection:Disconnect()
		s.heartbeat = nil
	end
end

local function flatDirectionOf(s: State, fallback: { x: number, z: number }?): { x: number, z: number }?
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		local look = camera.CFrame.LookVector
		local direction = Flight.flatDirection(look.X, look.Z, s.flightConfig.Client.MinFlatLength)
		if direction ~= nil then
			return direction
		end
	end
	return fallback
end

-- 정해진 수평 방향을 몸이 바라볼 방향(CFrame.lookAt(0, (x, 0, z)))으로 바꾼다.
local function alignFrame(direction: { x: number, z: number }): CFrame
	return CFrame.lookAt(Vector3.zero, Vector3.new(direction.x, 0, direction.z))
end

-- 비행 제약을 전부 파괴하고 Humanoid 를 원래 값으로 되돌린다. 제약이 없으면 아무 일도 없다.
local function releaseFlight(s: State)
	local rig = s.rig
	if rig == nil then
		return
	end
	s.rig = nil
	rig.Velocity:Destroy()
	rig.Align:Destroy()
	rig.Attachment:Destroy()
	if rig.Humanoid.Parent ~= nil then
		rig.Humanoid.PlatformStand = rig.SavedPlatformStand
		rig.Humanoid.AutoRotate = rig.SavedAutoRotate
	end
	s.touchAscend = false
	s.touchDescend = false
	stopTicking(s)
end

-- 비행 제약을 만든다(루트·Humanoid 가 있을 때만). 원래 Humanoid 값을 저장하고 PlatformStand 를 켜고 AutoRotate 를 끈다.
local function createFlight(s: State, character: Model, root: BasePart, humanoid: Humanoid)
	local client = s.flightConfig.Client

	local attachment = Instance.new("Attachment")
	attachment.Name = ATTACHMENT_NAME
	attachment.Parent = root

	local velocity = Instance.new("LinearVelocity")
	velocity.Name = VELOCITY_NAME
	velocity.Attachment0 = attachment
	velocity.RelativeTo = Enum.ActuatorRelativeTo.World
	velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	velocity.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	velocity.MaxForce = client.VelocityMaxForce
	velocity.VectorVelocity = Vector3.zero
	velocity.Parent = root

	local direction = flatDirectionOf(s, nil)
	if direction == nil then
		local look = root.CFrame.LookVector
		direction = Flight.flatDirection(look.X, look.Z, client.MinFlatLength)
	end
	local startDirection: { x: number, z: number } = direction or { x = 0, z = -1 } -- 방향을 알 수 없으면 월드 앞(-Z). 게임플레이 수치가 아니라 방향 기준

	local align = Instance.new("AlignOrientation")
	align.Name = ALIGN_NAME
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.MaxTorque = client.AlignMaxTorque
	align.Responsiveness = client.AlignResponsiveness
	align.CFrame = alignFrame(startDirection)
	align.Parent = root

	local savedPlatformStand = humanoid.PlatformStand
	local savedAutoRotate = humanoid.AutoRotate
	humanoid.PlatformStand = true
	humanoid.AutoRotate = false

	s.rig = {
		Character = character,
		Root = root,
		Humanoid = humanoid,
		Attachment = attachment,
		Velocity = velocity,
		Align = align,
		SavedPlatformStand = savedPlatformStand,
		SavedAutoRotate = savedAutoRotate,
		Direction = startDirection,
	}
end

local onHeartbeat -- 아래에서 정의(applyFlight 가 연결한다)

-- 비행 제약이 있어야 하는 상태인지 보고 만들거나 파괴한다(멱등). 사망·진영/스폰 단계 변경·캐릭터 교체·MonsterFlying 변경·Destroy 에서 부른다.
local function applyFlight(s: State)
	local character = s.player.Character
	local wanted = false
	local root: BasePart? = nil
	local humanoid: Humanoid? = nil
	if not s.destroyed and character ~= nil then
		local flag: any = character:GetAttribute(Names.Attr.MonsterFlying)
		local hasBody = isMonsterFaction(s.player) and monsterBody(s.player) ~= nil
		local speed = readNumber(character, Names.Attr.MonsterFlightSpeed)
		if Flight.shouldBeFlying(flag, isAlive(s.player), hasBody) and speed ~= nil and speed > 0 then
			root = rootOf(character)
			humanoid = humanoidOf(character)
			wanted = root ~= nil and humanoid ~= nil
		end
	end

	local rig = s.rig
	if rig ~= nil and (not wanted or rig.Character ~= character or rig.Root ~= root or rig.Humanoid ~= humanoid) then
		releaseFlight(s) -- 더 이상 필요 없거나 다른 캐릭터·몸이다
		rig = nil
	end
	if wanted and rig == nil and character ~= nil and root ~= nil and humanoid ~= nil then
		createFlight(s, character, root, humanoid)
		s.altitudeAccumulator = 0
	end
	if s.rig ~= nil and s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			onHeartbeat(s, dt)
		end)
	end
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

-- 서버 값 + 로컬 상태로 HUD 상태를 계산해서 View 에 반영한다.
local function refresh(s: State)
	if s.destroyed then
		return
	end
	local view = s.view
	if view ~= nil then
		view:Render(computeViewModel(s, serverNow()))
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

-- 비행 상태에 영향을 주는 무언가가 바뀌었다: 제약을 맞추고 HUD 를 다시 그린다.
local function onStateChanged(s: State)
	if s.destroyed then
		return
	end
	applyFlight(s)
	requestRefresh(s)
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
-- 입력
----------------------------------------------------------------------

-- 전환 요청을 보낸다. 로컬 쿨다운(HUD 의 ToggleEnabled)이 끝났을 때만. 서버가 허가·쿨다운·잠금을 다시 전부 검증한다. 보냈으면 true.
local function tryToggle(s: State): boolean
	if s.destroyed then
		return false
	end
	local now = serverNow()
	if not computeViewModel(s, now).ToggleEnabled then
		return false
	end
	s.lastToggleAt = now
	Net.fireServer(Names.Remote.MonsterToggleFlight)
	refresh(s) -- 전환 버튼을 바로 흐리게
	-- 쿨다운이 끝나면 버튼이 다시 켜지도록 한 번 더 그린다(비행 중이 아니어도 갱신이 필요하다)
	-- (task.delay 와 서버 시계는 따로 흐르므로 경계에서 한 박자 일찍 깨면 버튼이 흐린 채 남는다: 아주 작은 기술적 여유를 더한다 — 게임 수치가 아니다)
	task.delay(localCooldown(s) + REFRESH_SLACK_SECONDS, function()
		requestRefresh(s)
	end)
	return true
end

local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if input.KeyCode ~= (Enum.KeyCode :: any)[s.flightConfig.Keys.Toggle] then
		return
	end
	if gameProcessed or textBoxFocused() then
		return
	end
	if not computeViewModel(s, serverNow()).Visible then
		return -- 괴수가 아니거나 항공형이 아니거나 죽었다: 키는 아무 일도 하지 않는다
	end
	tryToggle(s)
end

-- 상승(+1)·하강(-1) 입력의 합. PC 는 키를 누르고 있는 동안(텍스트 입력 중이면 무시), 터치는 버튼을 누르고 있는 동안.
local function verticalInput(s: State): number
	local keys = s.flightConfig.Keys
	local up, down = s.touchAscend, s.touchDescend
	if not textBoxFocused() then
		up = up or UserInputService:IsKeyDown((Enum.KeyCode :: any)[keys.Ascend])
		down = down
			or (
				cursorKey(s, s.player.Character) == nil
				and UserInputService:IsKeyDown((Enum.KeyCode :: any)[keys.Descend])
			)
	end
	return (if up then 1 else 0) - (if down then 1 else 0)
end

----------------------------------------------------------------------
-- 매 프레임(비행 제약이 있는 동안만)
----------------------------------------------------------------------

function onHeartbeat(s: State, dt: number)
	local rig = s.rig
	if s.destroyed or rig == nil then
		stopTicking(s)
		return
	end
	-- 캐릭터가 바뀌었거나 몸이 사라졌거나 죽었거나 서버가 비행을 풀었다면 여기서 정리한다(이벤트를 놓쳤을 때의 안전장치)
	local character = s.player.Character
	if
		character == nil
		or character ~= rig.Character
		or rig.Root.Parent == nil
		or not Flight.shouldBeFlying(character:GetAttribute(Names.Attr.MonsterFlying), isAlive(s.player), true)
	then
		onStateChanged(s)
		return
	end

	local config = s.flightConfig
	local move = rig.Humanoid.MoveDirection
	local altitude = currentAltitude(rig.Character)
	local up = verticalInput(s)
	local camera = workspace.CurrentCamera
	local desktop = s.config.DesktopControls
	if desktop and desktop.Enabled and desktop.MouseFlight and camera and not s.mobile then
		local blocked = textBoxFocused() or s.player:GetAttribute(Names.Attr.DevToolsInputActive) == true
		local forward = if not blocked
			then (if UserInputService:IsKeyDown(Enum.KeyCode.W) then 1 else 0) - (if UserInputService:IsKeyDown(
					Enum.KeyCode.S
				)
				then 1
				else 0)
			else 0
		local look = camera.CFrame.LookVector
		move = look * forward
		up = if blocked then 0 else math.clamp(up + look.Y * forward, -1, 1)
	end
	if rig.Character:GetAttribute(Names.Attr.MonsterId) == "Mech_Veil_T1" and (altitude or 0) <= 0 then
		up = math.max(0, up)
	end
	local velocity = Flight.targetVelocity(config, {
		MoveX = move.X,
		MoveZ = move.Z,
		Up = up,
		Speed = readNumber(rig.Character, Names.Attr.MonsterFlightSpeed) or 0,
		Altitude = altitude,
	})
	rig.Velocity.VectorVelocity = Vector3.new(velocity.x, velocity.y, velocity.z)

	-- 몸은 카메라가 보는 수평 방향을 본다(거의 수직으로 보면 이전 방향을 유지한다)
	local direction = flatDirectionOf(s, rig.Direction)
	if direction ~= nil then
		rig.Direction = direction
		rig.Align.CFrame = alignFrame(direction)
	end

	-- HUD 의 고도 숫자는 AltitudeRefreshSeconds 마다 갱신한다
	s.altitudeAccumulator += dt
	if s.altitudeAccumulator >= config.Client.AltitudeRefreshSeconds then
		s.altitudeAccumulator = 0
		refresh(s)
	end
end

----------------------------------------------------------------------
-- 내 캐릭터
----------------------------------------------------------------------

-- 내 캐릭터가 바뀌었다(또는 처음): 그 캐릭터의 Attribute·Humanoid 변화를 지켜보고 제약을 다시 맞춘다.
local function bindCharacter(s: State)
	s.characterJanitor:Cleanup()
	local character = s.player.Character
	if character ~= nil then
		for _, attribute in
			{
				Names.Attr.MonsterFlying,
				Names.Attr.MonsterFlightSpeed,
				Names.Attr.MonsterFlightBaseY,
				Names.Attr.MonsterId,
				Names.Attr.MonsterHabitat,
			}
		do
			s.characterJanitor:Add(character:GetAttributeChangedSignal(attribute):Connect(function()
				onStateChanged(s)
			end))
		end
		local humanoid = humanoidOf(character)
		if humanoid ~= nil then
			s.characterJanitor:Add(humanoid.Died:Connect(function()
				onStateChanged(s)
			end))
		end
	end
	onStateChanged(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = FlightHudView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.TogglePressed:Connect(function()
		tryToggle(s)
	end))
	s.janitor:Add(view.AscendPressed:Connect(function()
		s.touchAscend = true
	end))
	s.janitor:Add(view.AscendReleased:Connect(function()
		s.touchAscend = false
	end))
	s.janitor:Add(view.DescendPressed:Connect(function()
		s.touchDescend = true
	end))
	s.janitor:Add(view.DescendReleased:Connect(function()
		s.touchDescend = false
	end))
	watchCamera(s)
	refresh(s)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	releaseFlight(s)
	s.destroyed = true
	stopTicking(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	s.view = nil
end

local FlightController = {
	Name = "FlightController",
	Priority = 65,
}

function FlightController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "FlightController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local flightConfig: any = config.Monster.Flight
	local ui: any = config.Ui.FlightHud
	assert(type(flightConfig) == "table", "FlightController: Config.Monster.Flight 가 없다")

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		config = config,
		flightConfig = flightConfig,
		hudConfig = ui,
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		view = nil,
		mobile = isMobile(),
		lastToggleAt = nil,
		touchAscend = false,
		touchDescend = false,
		rig = nil,
		heartbeat = nil,
		altitudeAccumulator = 0,
		refreshQueued = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC 전환 키). 터치 버튼은 View 신호로 들어온다. 상승·하강 키는 매 프레임 IsKeyDown 으로 읽는다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))

	-- 내 진영·스폰 단계가 바뀔 때, 내 캐릭터가 바뀔 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			onStateChanged(s)
		end))
	end
	s.janitor:Add(player:GetPropertyChangedSignal("Character"):Connect(function()
		bindCharacter(s)
	end))
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	bindCharacter(s) -- 이미 캐릭터가 있다면(접속 직후 재시작 등) 지켜보기 시작한다

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupView(s, playerGui)
	end
end

function FlightController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 비행 HUD 를 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupView(s, playerGui)
end

-- 시험·점검용 읽기 전용 접근
function FlightController.getView(): FlightHudView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function FlightController.getState(): { Flying: boolean, Ticking: boolean, LastToggleAt: number? }?
	local s = state
	if s == nil then
		return nil
	end
	return { Flying = s.rig ~= nil, Ticking = s.heartbeat ~= nil, LastToggleAt = s.lastToggleAt }
end

return FlightController
