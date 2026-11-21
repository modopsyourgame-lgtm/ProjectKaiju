--!strict
-- [Roblox · 클라이언트] 지상 발사차 무기 전환 컨트롤러 (Priority 112). 계약: docs/DECISIONS.md D-401, 설정 Config.GroundWeaponSwitch, 판단 Logic/GroundWeaponSwitch, 화면 Ui/GroundWeaponSwitchView.
-- 하는 일: 슬롯이 둘 이상인 지상 차량(Patriot·S-400: 지상 미사일 + 지대공 유도탄)의 운전석에서 PC 키(Config.GroundWeaponSwitch.Key)나 터치 버튼을 누르면
--   기존 VehicleWeaponController.cycleSlot(1) 로 다음 무기로 넘긴다. 새 서버 통신은 없다(슬롯 번호는 기존 발사·재장전 요청이 싣는다 — 서버가 슬롯·탄·진영을 다시 검증한다).
-- 하지 않는 일: 항공기·함선(각자의 컨트롤러가 무기 전환을 맡는다)·승객석·슬롯 하나인 차량(전차·자주포 등)에서는 아무 일도 없다.
-- 수명주기: Init 에서 입력·Heartbeat 를 연결하고 PlayerGui 가 있으면 화면도 만든다(대기 금지). 없으면 Start 가 기다려서 만든다. 공개: 시험·점검용 getState() 하나뿐이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local GroundWeaponSwitch = require(Shared:WaitForChild("Logic"):WaitForChild("GroundWeaponSwitch"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local Ui = script.Parent.Parent:WaitForChild("Ui")
local GroundWeaponSwitchView = require(Ui:WaitForChild("GroundWeaponSwitchView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	config: any,
	cfg: any, -- Config.GroundWeaponSwitch
	controllers: { [string]: any },
	view: GroundWeaponSwitchView.View?,
	key: Enum.KeyCode?,
	available: boolean, -- 지금 무기 전환이 동작하는 상황인가(시험·점검용)
	buttonVisible: boolean, -- 터치 버튼이 보이는가(시험·점검용)
	switches: number, -- 무기를 넘긴 횟수(시험·점검용)
	destroyed: boolean,
}

local LOG_TAG = "GroundWeaponSwitch"

local state: State? = nil

local function stringAttr(instance: Instance, name: string): string?
	local value = instance:GetAttribute(name)
	return if type(value) == "string" then value else nil
end

-- 내가 앉은 차량의 (역할, 종류). 앉지 않았으면 nil.
local function seatInfo(player: Player): (string?, string?)
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	if seat == nil or not seat:IsA("BasePart") then
		return nil, nil
	end
	local vehicle: Instance? = seat
	while vehicle ~= nil and vehicle ~= workspace and stringAttr(vehicle, Names.Attr.VehicleId) == nil do
		vehicle = vehicle.Parent
	end
	local vehicleId = if vehicle ~= nil and vehicle ~= workspace then stringAttr(vehicle, Names.Attr.VehicleId) else nil
	local info: any = if vehicleId ~= nil then (VehiclesData.Info :: any)[vehicleId] else nil
	if vehicleId == nil or type(info) ~= "table" then
		return nil, nil
	end
	return stringAttr(seat, Names.Attr.VehicleSeatRole), info.Class
end

-- 지금 타는 차량의 무기 슬롯 수(무기 컨트롤러가 아는 값: 장비 확장 무기 표 기준). 컨트롤러가 없거나 활성이 아니면 0.
local function slotCountOf(s: State): number
	local weapons: any = s.controllers.VehicleWeaponController
	if weapons == nil or type(weapons.getState) ~= "function" then
		return 0
	end
	local weaponState: any = weapons.getState()
	local count: any = if type(weaponState) == "table" then weaponState.SlotCount else nil
	return if type(count) == "number" then count else 0
end

local function callCycle(s: State)
	local weapons: any = s.controllers.VehicleWeaponController
	if weapons ~= nil and type(weapons.cycleSlot) == "function" then
		weapons.cycleSlot(1)
		s.switches += 1
	end
end

local function evaluate(s: State, touch: boolean)
	local role, class = seatInfo(s.player)
	local input = { Role = role, Class = class, SlotCount = if role ~= nil then slotCountOf(s) else 0, Touch = touch }
	s.available = GroundWeaponSwitch.available(s.cfg, input)
	s.buttonVisible = GroundWeaponSwitch.buttonVisible(s.cfg, input)
end

local function refresh(s: State)
	if s.destroyed then
		return
	end
	evaluate(s, UserInputService.TouchEnabled)
	local view = s.view
	if view ~= nil then
		view:Render(s.buttonVisible)
	end
end

-- PC 키: 다른 UI 가 처리한 입력·글자 입력 중이면 무시한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if s.destroyed or input.UserInputType ~= Enum.UserInputType.Keyboard or gameProcessed then
		return
	end
	if s.key == nil or input.KeyCode ~= s.key or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end
	evaluate(s, UserInputService.TouchEnabled)
	if s.available then
		callCycle(s)
	end
end

local function buildView(s: State, playerGui: Instance)
	local view = GroundWeaponSwitchView.new({ Parent = playerGui, Config = s.config })
	s.janitor:Add(function()
		view:Destroy()
	end)
	s.janitor:Add(view.SwitchPressed:Connect(function()
		if s.destroyed then
			return
		end
		evaluate(s, true)
		if s.available then
			callCycle(s)
		end
	end))
	s.view = view
	refresh(s)
end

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

local GroundWeaponSwitchController = {
	Name = "GroundWeaponSwitchController",
	Priority = 112,
}

function GroundWeaponSwitchController.Init(ctx: Context)
	if state ~= nil then
		teardown(state)
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "GroundWeaponSwitchController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local cfg: any = config.GroundWeaponSwitch
	assert(
		type(cfg) == "table" and type(cfg.Ui) == "table",
		"GroundWeaponSwitchController: Config.GroundWeaponSwitch 가 없다"
	)
	local keyName: any = cfg.Key
	local key: Enum.KeyCode? = if type(keyName) == "string" then (Enum.KeyCode :: any)[keyName] else nil
	assert(
		key ~= nil,
		"GroundWeaponSwitchController: Config.GroundWeaponSwitch.Key 는 Enum.KeyCode 이름이어야 한다"
	)

	local janitor = Janitor.new()
	local s: State = {
		player = player,
		janitor = janitor,
		config = config,
		cfg = cfg,
		controllers = ctx.Controllers or {},
		view = nil,
		key = key,
		available = false,
		buttonVisible = false,
		switches = 0,
		destroyed = false,
	}
	state = s
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
	janitor:Add(RunService.Heartbeat:Connect(function()
		refresh(s)
	end))
	janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		buildView(s, playerGui)
	end
end

function GroundWeaponSwitchController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.view ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.config.Aircraft.Client.WaitForChildTimeout)
	if s.destroyed then
		return
	end
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 무기 전환 버튼을 만들 수 없다")
	else
		buildView(s, playerGui)
	end
end

-- 시험·점검용 읽기 전용 접근
function GroundWeaponSwitchController.getState(): { Available: boolean, ButtonVisible: boolean, Switches: number }?
	local s = state
	if s == nil then
		return nil
	end
	return { Available = s.available, ButtonVisible = s.buttonVisible, Switches = s.switches }
end

return GroundWeaponSwitchController
