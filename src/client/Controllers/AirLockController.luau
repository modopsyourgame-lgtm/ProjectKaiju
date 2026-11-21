--!strict
-- [Roblox · 클라이언트] 공중 표적 유도탄 고정 컨트롤러 (Priority 110). 계약: docs/DECISIONS.md D-400, 설정 Config.AirLock, 판단 Logic/AirLock, 화면 Ui/AirLockView, 서버 Services/AirLockService.
-- 하는 일:
--   (1) 선택 알림 — 지금 고른 무기가 공중 표적 유도탄(Config.VehicleWeapons[무기].AirLock 이 있는 슬롯)이면 Config.AirLock.Ui.SendInterval 마다 서버로 AirLock.Select(true)를 보낸다. 다른 무기로 바꾸거나 내리면 AirLock.Select(false)를 한 번 보낸다.
--       보내는 것은 boolean 하나뿐이다(표적·위치·시간을 보내지 않는다) — 어떤 표적을 고정할지·고정됐는지는 서버가 정한다.
--   (2) 표시 — 서버가 그 조종사에게만 보내는 AirLock.State(단계·표적·시작 시각)로 한 줄 안내(탐색 중·락온 중 %·락온 완료)와 표적 위 사각 표시를 그린다. 만료 시간이 지나도록 새 알림이 없으면 탐색 중으로 되돌린다.
-- 하지 않는 일: 판정·피해·고정 계산 — 이 컨트롤러가 보이는 것은 서버가 정한 상태의 표시일 뿐이다(틀려도 어떤 판정도 이 값에 기대지 않는다).
-- 입력: 새 키·버튼이 없다. 공중 표적 유도탄 선택은 기존 항공 무기 선택(PC 슬롯 키 3 · Q · 휠, 터치 무기 전환 버튼 — AircraftController)이다. 발사는 기존 발사(Space · 터치 발사 버튼).
-- 수명주기: Init 에서 상태·Heartbeat 를 연결하고 PlayerGui 가 있으면 화면도 만든다(대기 금지·서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다. Start 는 서버 이벤트를 연결한다.
-- 공개: 시험·점검용 getState() 하나뿐이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local AirLock = require(Shared:WaitForChild("Logic"):WaitForChild("AirLock"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local Ui = script.Parent.Parent:WaitForChild("Ui")
local AirLockView = require(Ui:WaitForChild("AirLockView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 서버가 마지막으로 알린 고정 상태
type Snapshot = {
	Phase: string,
	Target: Model?,
	Since: number?,
	LockSeconds: number?,
	ReceivedAt: number,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	config: any, -- 집계 Config
	cfg: any, -- Config.AirLock
	controllers: { [string]: any },
	view: AirLockView.View?,
	selected: boolean, -- 공중 표적 유도탄을 골랐다고 서버에 알린 상태
	lastSentAt: number, -- 마지막으로 선택 알림을 보낸 시각(서버 시계)
	snapshot: Snapshot?,
	sent: number, -- 보낸 선택 알림 수(시험·점검용)
	received: number, -- 받아들인 상태 알림 수(시험·점검용)
	kind: string?, -- 지금 보이는 안내 종류(시험·점검용)
	text: string, -- 지금 안내 글자(시험·점검용)
	destroyed: boolean,
}

local LOG_TAG = "AirLock"
local PHASES: { [string]: boolean } = {
	[AirLock.Phase.None] = true,
	[AirLock.Phase.Acquiring] = true,
	[AirLock.Phase.Locked] = true,
}

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function finiteNumber(value: any): number?
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

-- 지금 고른 무기가 공중 표적 유도탄인가(Config.VehicleWeapons[무기].AirLock). 운전석 항공기에서 무기 컨트롤러가 활성일 때만 무기 ID 가 있다.
local function airLockWeaponSelected(s: State): boolean
	local weapons: any = s.controllers.VehicleWeaponController
	local weaponId: any = if weapons ~= nil and weapons.getActiveWeaponId ~= nil
		then weapons.getActiveWeaponId()
		else nil
	if type(weaponId) ~= "string" then
		return false
	end
	local cfg: any = (s.config.VehicleWeapons :: any)[weaponId]
	return type(cfg) == "table" and cfg.AirLock ~= nil
end

-- 표적 위치(항공기 차체 또는 괴수 몸통)
local function targetPosition(target: Model): Vector3?
	if target.Parent == nil then
		return nil
	end
	local root = target.PrimaryPart or target:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return (root :: BasePart).Position
	end
	return nil
end

----------------------------------------------------------------------
-- 판단·화면
----------------------------------------------------------------------

local function sendSelect(s: State, on: boolean, now: number)
	Net.fireServer(Names.Remote.AirLockSelect, on)
	s.sent += 1
	if on then
		s.lastSentAt = now
	end
end

local function refresh(s: State)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local now = serverNow()
	local selected = s.cfg.Enabled == true and airLockWeaponSelected(s)
	if selected then
		if not s.selected or now - s.lastSentAt >= s.cfg.Ui.SendInterval then
			sendSelect(s, true, now)
		end
		s.selected = true
	elseif s.selected then
		s.selected = false
		s.snapshot = nil
		sendSelect(s, false, now) -- 다른 무기로 바꿨거나 내렸다: 서버가 고정을 놓게 한 번 알린다
	end

	local snapshot = s.snapshot
	local hud = AirLock.hud(s.cfg, {
		Selected = selected,
		Phase = if snapshot ~= nil then snapshot.Phase else nil,
		Since = if snapshot ~= nil then snapshot.Since else nil,
		LockSeconds = if snapshot ~= nil then snapshot.LockSeconds else nil,
		ReceivedAt = if snapshot ~= nil then snapshot.ReceivedAt else nil,
		Now = now,
	})
	local strings: any = s.config.Strings.AirLock
	local text = ""
	if hud.Visible then
		text = if hud.Kind == AirLock.HudKind.Acquiring
			then string.format(strings.Acquiring, hud.Percent)
			elseif hud.Kind == AirLock.HudKind.Locked then strings.Locked
			else strings.Searching
	end
	s.kind = if hud.Visible then hud.Kind else nil
	s.text = text

	local marker: Vector2? = nil
	local camera = workspace.CurrentCamera
	if hud.Marker and snapshot ~= nil and snapshot.Target ~= nil and camera ~= nil then
		local position = targetPosition(snapshot.Target)
		if position ~= nil then
			local viewport, onScreen = camera:WorldToViewportPoint(position)
			if onScreen and viewport.Z > 0 then
				marker = Vector2.new(viewport.X, viewport.Y)
			end
		end
	end
	view:Render({
		Visible = hud.Visible,
		Text = text,
		Locked = hud.Kind == AirLock.HudKind.Locked,
		Marker = marker,
	})
end

----------------------------------------------------------------------
-- 서버 이벤트
----------------------------------------------------------------------

-- AirLock.State = { Phase, Target?, Since, LockSeconds, ServerTime }. 모양이 틀리면 버린다.
local function onState(s: State, payload: any)
	if s.destroyed or type(payload) ~= "table" then
		return
	end
	local phase = payload.Phase
	if type(phase) ~= "string" or not PHASES[phase] then
		return
	end
	local target: Model? = nil
	if payload.Target ~= nil then
		if typeof(payload.Target) ~= "Instance" or not (payload.Target :: Instance):IsA("Model") then
			return
		end
		target = payload.Target
	end
	s.received += 1
	if phase == AirLock.Phase.None then
		s.snapshot = nil
		return
	end
	s.snapshot = {
		Phase = phase,
		Target = target,
		Since = finiteNumber(payload.Since),
		LockSeconds = finiteNumber(payload.LockSeconds),
		ReceivedAt = serverNow(),
	}
end

----------------------------------------------------------------------
-- 화면
----------------------------------------------------------------------

local function buildView(s: State, playerGui: Instance)
	local view = AirLockView.new({ Parent = playerGui, Config = s.config })
	s.janitor:Add(function()
		view:Destroy()
	end)
	s.view = view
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

local AirLockController = {
	Name = "AirLockController",
	Priority = 110,
}

function AirLockController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "AirLockController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.AirLock
	assert(type(cfg) == "table" and type(cfg.Ui) == "table", "AirLockController: Config.AirLock(Ui 포함)가 없다")
	assert(
		type(config.Strings) == "table" and type(config.Strings.AirLock) == "table",
		"AirLockController: Config.Strings.AirLock 이 없다"
	)

	local janitor = Janitor.new()
	local s: State = {
		player = player,
		janitor = janitor,
		config = config,
		cfg = cfg,
		controllers = ctx.Controllers or {},
		view = nil,
		selected = false,
		lastSentAt = -math.huge,
		snapshot = nil,
		sent = 0,
		received = 0,
		kind = nil,
		text = "",
		destroyed = false,
	}
	state = s
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
	janitor:Add(RunService.Heartbeat:Connect(function()
		if not s.destroyed then
			refresh(s)
		end
	end))
	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		buildView(s, playerGui)
	end
end

function AirLockController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.config.Aircraft.Client.WaitForChildTimeout)
		if s.destroyed then
			return
		end
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 공중 표적 고정 화면을 만들 수 없다")
		else
			buildView(s, playerGui)
		end
	end
	local connection = Net.onClientEvent(Names.Remote.AirLockState, function(payload: any)
		onState(s, payload)
	end)
	if s.destroyed then
		connection:Disconnect() -- 리모트를 기다리는 사이 정리됐다
		return
	end
	s.janitor:Add(connection)
end

-- 시험·점검용 읽기 전용 접근
function AirLockController.getState(): {
	Selected: boolean,
	Kind: string?,
	Text: string,
	Phase: string?,
	Sent: number,
	Received: number,
}?
	local s = state
	if s == nil then
		return nil
	end
	return {
		Selected = s.selected,
		Kind = s.kind,
		Text = s.text,
		Phase = if s.snapshot ~= nil then s.snapshot.Phase else nil,
		Sent = s.sent,
		Received = s.received,
	}
end

return AirLockController
