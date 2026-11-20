--!strict
-- [Roblox · 클라이언트] 전투기·폭격기 플레어 컨트롤러 (Priority 108). 계약: docs/DECISIONS.md D-394, 설정 Config.Flare, 판단 Logic/Flare, 화면 Ui/FlareView·Ui/FlareFx, 서버 Services/FlareService.
-- 하는 일: (1) 고정익 전투기·폭격기 운전석(군 진영)에 앉아 있는 동안 남은 개수·재사용 대기 알약/버튼을 보이고(서버가 차량 Attribute FlareCount·FlareReadyAt 로 알려 준 값),
--          (2) 플레어 키(Config.Flare.Key)나 버튼을 누르면 Flare.Launch 를 인자 없이 서버에 보내고(쏠 수 있어 보일 때만 — 서버가 다시 확인한다), (3) 서버의 Flare.Launched 를 받아 빛 점 연출(Ui/FlareFx)을 띄운다.
-- 하지 않는 일: 개수·대기·효과(미사일 추적 끊기)의 확정 — 전부 서버(FlareService). 이 컨트롤러는 표시와 요청만 한다. 클라이언트는 목표·확률·위치를 보낼 수 없다(인자가 없다).
-- 수명주기: Init 에서 연출(FlareFx, 폴더 Workspace/FlareFx)·상태·입력·Heartbeat 를 연결하고 PlayerGui 가 있으면 화면도 만든다(대기 금지·서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
--          Start 는 서버 이벤트(Flare.Launched)를 연결한다(클라이언트의 Net.* 는 서버가 리모트를 만들 때까지 대기하므로 Init 이 아니라 Start 다).
-- Heartbeat 연결은 하나이고(수명 동안) 매 프레임 하는 일은 떠 있는 점이 있을 때 FlareFx:Step 뿐이다. 화면 문구는 Config.Flare.Ui.RefreshSeconds 마다 다시 계산한다.
-- 공개: 시험·점검용 getState() 하나뿐이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Flare = require(Shared:WaitForChild("Logic"):WaitForChild("Flare"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local Ui = script.Parent.Parent:WaitForChild("Ui")
local FlareFx = require(Ui:WaitForChild("FlareFx"))
local FlareView = require(Ui:WaitForChild("FlareView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 내가 앉은 플레어 기체
type Seat = { Vehicle: Model, VehicleId: string, Base: string? }

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	config: any, -- 집계 Config
	cfg: any, -- Config.Flare
	fx: FlareFx.Fx,
	view: FlareView.View?,
	key: any, -- Enum.KeyCode (Config.Flare.Key)
	keyName: string,
	seat: Seat?, -- 마지막 갱신에서 본 플레어 기체(없으면 nil)
	display: Flare.Display?,
	localReadyAt: number, -- 내가 방금 보낸 요청의 재사용 시각(서버 Attribute 가 따라오기 전의 연타를 막는다)
	localVehicle: Model?, -- localReadyAt 이 속한 기체
	accumulator: number,
	sent: number, -- 보낸 요청 수(시험·점검용)
	launches: number, -- 받은 연출 수(시험·점검용)
	destroyed: boolean,
}

local LOG_TAG = "Flare"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function keyCodeOf(name: any): any
	assert(type(name) == "string", "FlareController: Config.Flare.Key 는 키 이름이어야 한다")
	local found, code = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	assert(found and code ~= nil, "FlareController: Config.Flare.Key 가 Enum.KeyCode 이름이 아니다: " .. name)
	return code
end

local function isFiniteVector(value: any): boolean
	if typeof(value) ~= "Vector3" then
		return false
	end
	local v = value :: Vector3
	local sum = v.X + v.Y + v.Z
	return sum == sum and sum ~= math.huge and sum ~= -math.huge
end

local function isTouch(): boolean
	return UserInputService.TouchEnabled
end

-- 내가 앉은 좌석이 군 진영의 운전석이고 플레어 기종(전투기·폭격기)이면 그 정보, 아니면 nil.
local function seatedFlareVehicle(s: State): Seat?
	if s.player:GetAttribute(Names.Attr.Faction) ~= Names.Faction.Military then
		return nil
	end
	-- 스폰 단계가 알려져 있고 살아 있음이 아니면(죽음·전환 중) 숨긴다. 단계가 아직 복제되지 않았으면(nil) 좌석·체력으로만 본다.
	local phase = s.player:GetAttribute(Names.Attr.SpawnPhase)
	if phase ~= nil and phase ~= SpawnFlow.Phase.Alive then
		return nil
	end
	local character = s.player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	if humanoid == nil or humanoid.Health <= 0 or seat == nil then
		return nil
	end
	if seat:GetAttribute(Names.Attr.VehicleSeatRole) ~= "Driver" then
		return nil
	end
	local node: any = seat
	while node ~= nil and node ~= workspace and node:GetAttribute(Names.Attr.VehicleId) == nil do
		node = node.Parent
	end
	if node == nil or node == workspace or not node:IsA("Model") then
		return nil
	end
	local vehicleId: any = node:GetAttribute(Names.Attr.VehicleId)
	if type(vehicleId) ~= "string" then
		return nil
	end
	local info: any = (VehiclesData.Info :: any)[vehicleId]
	local base: string? = if type(info) == "table" then info.EquipmentBase else nil
	if not Flare.supports(s.cfg, vehicleId, base) then
		return nil
	end
	return { Vehicle = node :: Model, VehicleId = vehicleId, Base = base }
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 서버가 알려 준 값과 내가 방금 보낸 요청의 재사용 시각 중 더 늦은 쪽으로 남은 개수·대기를 계산한다.
local function displayOf(s: State, seat: Seat): Flare.Display
	local vehicle = seat.Vehicle
	local readyAt: any = vehicle:GetAttribute(Names.Attr.FlareReadyAt)
	if s.localVehicle == vehicle and (type(readyAt) ~= "number" or s.localReadyAt > readyAt) then
		readyAt = s.localReadyAt
	end
	return Flare.display(
		s.cfg,
		seat.VehicleId,
		seat.Base,
		vehicle:GetAttribute(Names.Attr.FlareCount),
		readyAt,
		serverNow()
	)
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local seat = seatedFlareVehicle(s)
	s.seat = seat
	if seat == nil then
		s.display = nil
		view:Render({ Visible = false, Text = "", State = "Ready" })
		return
	end
	local display = displayOf(s, seat)
	s.display = display
	local strings: any = s.config.Strings.Flare
	view:Render({
		Visible = true,
		Text = Flare.label(strings, display, isTouch(), s.keyName),
		State = if display.Empty then "Empty" elseif display.Cooldown > 0 then "Cooling" else "Ready",
	})
end

----------------------------------------------------------------------
-- 발사 요청
----------------------------------------------------------------------

-- 지금 쏠 수 있어 보이면 서버에 요청한다. 서버가 다시 확인하므로 여기 검사는 헛된 호출을 줄이는 용도다.
local function requestLaunch(s: State)
	if s.destroyed then
		return
	end
	local seat = seatedFlareVehicle(s)
	if seat == nil then
		return
	end
	local display = displayOf(s, seat)
	if not display.Ready then
		return
	end
	s.sent += 1
	s.localVehicle = seat.Vehicle
	s.localReadyAt = serverNow() + s.cfg.Cooldown
	Net.fireServer(Names.Remote.FlareLaunch)
	refresh(s)
end

local function onInputBegan(s: State, input: InputObject, processed: boolean)
	if
		processed
		or input.KeyCode ~= s.key
		or UserInputService:GetFocusedTextBox() ~= nil
		or s.player:GetAttribute(Names.Attr.DevToolsInputActive)
	then
		return
	end
	requestLaunch(s)
end

----------------------------------------------------------------------
-- 서버 이벤트(표시 전용)
----------------------------------------------------------------------

-- Flare.Launched = { Position: Vector3, Velocity: Vector3, ServerTime: number }. 모양이 틀리면 버린다.
local function onLaunched(s: State, payload: any)
	if s.destroyed or type(payload) ~= "table" then
		return
	end
	if not isFiniteVector(payload.Position) or not isFiniteVector(payload.Velocity) then
		return
	end
	s.launches += 1
	s.fx:Launch(payload.Position, payload.Velocity)
end

----------------------------------------------------------------------
-- 화면
----------------------------------------------------------------------

-- 화면(알약·버튼)을 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function buildView(s: State, playerGui: Instance)
	local view = FlareView.new({ Parent = playerGui, Config = s.config })
	s.janitor:Add(function()
		view:Destroy()
	end)
	s.view = view
	s.janitor:Add(view.Pressed:Connect(function()
		requestLaunch(s)
	end))
	refresh(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local FlareController = {
	Name = "FlareController",
	Priority = 108,
}

function FlareController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "FlareController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.Flare
	assert(type(cfg) == "table" and type(cfg.Ui) == "table", "FlareController: Config.Flare(Ui 포함)가 없다")
	assert(
		type(config.Strings) == "table" and type(config.Strings.Flare) == "table",
		"FlareController: Config.Strings.Flare 가 없다"
	)
	assert(type(cfg.Cooldown) == "number", "FlareController: Config.Flare.Cooldown 은 숫자여야 한다")

	local janitor = Janitor.new()
	local controllers = ctx.Controllers
	local function effectCap(base: number): number
		local quality: any = if controllers ~= nil then controllers.QualityController else nil
		-- Init 실패·teardown 뒤에는 getEffectCap 이 assert 로 터지므로 준비 여부를 먼저 본다
		if quality ~= nil and (quality.isReady == nil or quality.isReady()) then
			return quality.getEffectCap(base)
		end
		return base
	end
	local fx = FlareFx.new({ Config = config, EffectCap = effectCap })
	janitor:Add(function()
		fx:Destroy()
	end)
	local s: State = {
		player = player,
		janitor = janitor,
		config = config,
		cfg = cfg,
		fx = fx,
		view = nil,
		key = keyCodeOf(cfg.Key),
		keyName = cfg.Key,
		seat = nil,
		display = nil,
		localReadyAt = 0,
		localVehicle = nil,
		accumulator = 0,
		sent = 0,
		launches = 0,
		destroyed = false,
	}
	state = s
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
	janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		onInputBegan(s, input, processed)
	end))
	local interval = cfg.Ui.RefreshSeconds
	janitor:Add(RunService.Heartbeat:Connect(function(dt: number)
		if s.destroyed then
			return
		end
		if s.fx:Active() > 0 then
			s.fx:Step(dt)
		end
		s.accumulator += dt
		if s.accumulator >= interval then
			s.accumulator = 0
			refresh(s)
		end
	end))
	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		buildView(s, playerGui)
	end
end

function FlareController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	-- Init 에서 PlayerGui 를 못 찾았으면 여기서 기다려서 화면을 만든다
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.config.Aircraft.Client.WaitForChildTimeout)
		if s.destroyed then
			return
		end
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 플레어 화면을 만들 수 없다")
		else
			buildView(s, playerGui)
		end
	end
	local connection = Net.onClientEvent(Names.Remote.FlareLaunched, function(payload: any)
		onLaunched(s, payload)
	end)
	if s.destroyed then
		connection:Disconnect() -- 리모트를 기다리는 사이 정리됐다
		return
	end
	s.janitor:Add(connection)
end

-- 시험·점검용 읽기 전용 접근
function FlareController.getState(): {
	Seated: boolean,
	Display: Flare.Display?,
	FxActive: number,
	FxPooled: number,
	FxCreated: number,
	Sent: number,
	Launches: number,
}?
	local s = state
	if s == nil then
		return nil
	end
	return {
		Seated = s.seat ~= nil,
		Display = s.display,
		FxActive = s.fx:Active(),
		FxPooled = s.fx:Pooled(),
		FxCreated = s.fx:Created(),
		Sent = s.sent,
		Launches = s.launches,
	}
end

return FlareController
