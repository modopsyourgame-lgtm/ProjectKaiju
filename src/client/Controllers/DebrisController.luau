--!strict
-- [Roblox · 클라이언트] 건물 잔해 연출 컨트롤러 (Priority 77, BaseController 76 뒤). 계약: docs/stages/stage-9a.md §3.11·§6·§7, 결정 D-222.
-- 사양: "잔해는 일정 시간 뒤 제거한다." 서버는 물리 잔해를 만들지 않는다(떼어낸 조각은 즉시 삭제). 서버가 근처 플레이어에게만 보내는 Destruction.Debris 이벤트를 받아 이 화면에서만 보이는 로컬 잔해 파트를 떨어뜨린다.
-- 서버 권한: 이 컨트롤러는 표시만 한다. 조각의 제거·붕괴·복구는 서버가 정하고, 잔해는 서버 상태를 확정하지도 읽지도 않는다. 이벤트가 안 와도·버려도 게임 상태는 같다.
-- 하는 일: 이벤트 수신 → 형식 검증(Logic/DebrisPlan.parsePayload, 틀리면 이벤트 전체 무시) → 배율(12단계: QualityController.getDebrisScale, 없으면 모바일 판정(D-097)·Config.Platform 의 DebrisScale) → 개수 예산(DebrisPlan.budget: 이벤트당 배율·동시 상한) →
--          앞에서 그 개수만큼 조각마다 DebrisPlan.launch(난수 주입)로 던져 Ui/DebrisFx 가 파트를 만든다. 낙하 계산·페이드·제거(Debris.Seconds)는 Ui/DebrisFx.step 이 한다.
-- 하지 않는 일: 서버 통신(클라이언트→서버 호출 없음)·소리·충돌·피해.
-- 수명주기: Init 에서 Ui/DebrisFx(폴더 Workspace/DebrisFx)·Janitor 를 만든다(대기 금지·서버 통신 없음). Start 에서 Net.onClientEvent 를 연결한다
--          (클라이언트의 Net.* 는 서버가 리모트를 만들 때까지 대기하므로 Init 이 아니라 Start 다 — profile_write_window 가 Init 의 대기를 잡는다. BaseController·ProjectileController 와 같다).
-- Heartbeat 연결은 "살아 있는 잔해가 하나 이상 있는 동안만" 하나이고, 모두 사라지면 끊는다.
-- 난수: 연출 전용이라 결정성이 필요 없다. DebrisPlan.launch 에 math.random 을 주입한다(시험 환경에는 Random 클래스가 없다).
-- 공개: 시험·점검용 getState() 하나뿐이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local DebrisPlan = require(Shared:WaitForChild("Logic"):WaitForChild("DebrisPlan"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local DebrisFx = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("DebrisFx"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	janitor: Janitor.Janitor,
	debris: any, -- Config.Destruction.Debris
	mobileScale: number, -- Config.Platform.Mobile.DebrisScale
	pcScale: number, -- Config.Platform.Pc.DebrisScale
	controllers: { [string]: any }, -- ctx.Controllers (QualityController 가 있으면 그 배율을 쓴다)
	fx: DebrisFx.Fx,
	heartbeat: RBXScriptConnection?,
	events: number, -- 받아들인 이벤트 수(시험·점검용)
	rejected: number, -- 형식이 틀려 버린 이벤트 수(시험·점검용)
	destroyed: boolean,
}

local LOG_TAG = "Debris"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function requiredScale(platform: any, key: string): number
	local section: any = if type(platform) == "table" then platform[key] else nil
	local value: any = if type(section) == "table" then section.DebrisScale else nil
	assert(
		Validate.number(value, 0),
		"DebrisController: Config.Platform." .. key .. ".DebrisScale 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

-- 터치 UI 를 켤지 판정: 터치가 되고, 키보드와 마우스를 "둘 다" 갖춘 PC 형태가 아닐 때(D-097, 다른 컨트롤러와 같은 규칙)
local function isMobile(): boolean
	return UserInputService.TouchEnabled and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
end

-- 12단계: 잔해 개수 배율은 품질 프리셋(QualityController.getDebrisScale)이 정한다. 사용 시점마다 읽는다. 컨트롤러가 없거나 초기화 전이면 옛 Platform 값(모바일/PC).
local function currentScale(s: State): number
	local quality: any = s.controllers.QualityController
	if quality ~= nil and (quality.isReady == nil or quality.isReady()) then
		local scale = quality.getDebrisScale()
		if Validate.number(scale, 0) then
			return scale
		end
	end
	return if isMobile() then s.mobileScale else s.pcScale
end

local function rand(): number
	return math.random()
end

----------------------------------------------------------------------
-- Heartbeat: 살아 있는 잔해가 있는 동안만
----------------------------------------------------------------------

local function stopHeartbeat(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		s.heartbeat = nil
		connection:Disconnect()
	end
end

local function syncHeartbeat(s: State)
	local needed = not s.destroyed and s.fx:liveCount() > 0
	if needed and s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			if s.destroyed then
				return
			end
			s.fx:step(dt)
			syncHeartbeat(s) -- 다 사라졌으면 여기서 끊는다
		end)
	elseif not needed and s.heartbeat ~= nil then
		stopHeartbeat(s)
	end
end

----------------------------------------------------------------------
-- 서버 이벤트
----------------------------------------------------------------------

-- Destruction.Debris = { Seq, Yaw, GroundY, Color, Dir, Total, Pieces(6개씩 평평한 배열) } (계약 §6)
local function onDebris(s: State, payload: any)
	if s.destroyed then
		return
	end
	local parsed = DebrisPlan.parsePayload(s.debris, payload)
	if parsed == nil then
		s.rejected += 1
		Log.warn(LOG_TAG, "형식이 이상한 Destruction.Debris 를 버렸다")
		return
	end
	s.events += 1
	local scale = currentScale(s)
	local count = DebrisPlan.budget(s.debris, scale, s.fx:liveCount(), #parsed.Pieces)
	for index = 1, count do
		s.fx:spawn(parsed, index, DebrisPlan.launch(s.debris, parsed.Dir, rand))
	end
	syncHeartbeat(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopHeartbeat(s)
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local DebrisController = {
	Name = "DebrisController",
	Priority = 77,
}

function DebrisController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "DebrisController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local destruction: any = config.Destruction
	assert(
		type(destruction) == "table"
			and type(destruction.Debris) == "table"
			and type(destruction.Debris.Client) == "table",
		"DebrisController: Config.Destruction.Debris(Client 포함)가 없다"
	)
	local mobileScale = requiredScale(config.Platform, "Mobile")
	local pcScale = requiredScale(config.Platform, "Pc")

	local janitor = Janitor.new()
	local fx = DebrisFx.new({ Config = config })
	janitor:Add(fx)
	local s: State = {
		janitor = janitor,
		debris = destruction.Debris,
		mobileScale = mobileScale,
		pcScale = pcScale,
		controllers = ctx.Controllers or {},
		fx = fx,
		heartbeat = nil,
		events = 0,
		rejected = 0,
		destroyed = false,
	}
	state = s
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
end

function DebrisController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	local connection = Net.onClientEvent(Names.Remote.DestructionDebris, function(payload: any)
		onDebris(s, payload)
	end)
	if s.destroyed then
		connection:Disconnect() -- 리모트를 기다리는 사이 정리됐다
		return
	end
	s.janitor:Add(connection)
end

function DebrisController.clearNear(center: Vector3, radius: number)
	local s = state
	if s ~= nil and not s.destroyed then
		s.fx:clearNear(center, radius)
	end
end

-- 시험·점검용 읽기 전용 접근
function DebrisController.getState(): { Live: number, Spawned: number, Events: number, Rejected: number, Ticking: boolean }?
	local s = state
	if s == nil then
		return nil
	end
	return {
		Live = s.fx:liveCount(),
		Spawned = s.fx:totalSpawned(),
		Events = s.events,
		Rejected = s.rejected,
		Ticking = s.heartbeat ~= nil,
	}
end

return DebrisController
