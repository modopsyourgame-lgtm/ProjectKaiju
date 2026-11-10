--!strict
-- [Roblox · 클라이언트] 차량 포탑 회전 장치(6b단계). 계약: docs/stages/stage-6b.md §3.7, 결정 D-149.
-- 차량 Model 의 포탑 파트(Placeholder 가 몸체에 WeldConstraint 로 붙인 회색 박스)를 "로컬에서만" 돌린다: 그 용접을 지우고 Motor6D(Part0 = 몸체, Part1 = 포탑 파트,
-- C0 = 몸체 기준 포탑 자리)로 바꾼 뒤 Transform 으로 방위·고각을 준다. 서버에는 아무 영향이 없다(포탑은 시각 전용 — 서버의 포구 원점은 Config 오프셋으로 계산한다, D-149).
-- 각도 규약(Logic/VehicleWeapon): 방위 0 = 차체 앞, 양수 = 오른쪽(Roblox 의 -Y 회전), 고각 0 = 수평, 양수 = 위. Transform = CFrame.fromOrientation(고각, -방위, 0)
--   (Y → X → Z 순서라 "방위 회전 뒤 그 방향에서 고각"이 된다).
-- Destroy 는 지워 버린 원래 용접을 되돌릴 수 없으므로(복제본이라 스트림 재진입 때 원상으로 돌아온다) 로컬 Motor6D 만 지운다.
-- 스트리밍: 몸체(PrimaryPart)나 포탑 파트가 아직 없으면 만들지 않고 기다렸다가(PrimaryPart 변경 신호·포탑 파트 WaitForChild) 나타나는 순간 붙인다. 이때 현재 각도는 목표로 바로 맞춘다.
-- 이 모듈은 Heartbeat 를 만들지 않는다: 호출한 쪽(VehicleWeaponController)이 Step 을 부르고, Step 이 false(목표에 닿음)이면 부르기를 멈춘다.
--
-- 공개: VehicleTurretRig.attach(vehicle, partName, pivotCFrame, waitTimeout?) → Rig  (waitTimeout = 포탑 파트를 기다리는 한도(초, Config.Projectile.Client.WaitForChildTimeout). 생략하면 기다리지 않는다)
--   Rig:SetTarget(yaw, pitch, snap?) / Rig:Step(dt, turnRate) → boolean(아직 도는 중) / Rig:Current() → (yaw, pitch) / Rig:IsSettled() / Rig:IsBound() / Rig:Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local VehicleWeapon = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeapon"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

type RigFields = {
	_vehicle: Model,
	_partName: string,
	_pivot: CFrame,
	_janitor: Janitor.Janitor,
	_motor: Motor6D?,
	_yaw: number, -- 지금 방위(도)
	_pitch: number, -- 지금 고각(도)
	_targetYaw: number,
	_targetPitch: number,
	_destroyed: boolean,
}

local VehicleTurretRig = {}
VehicleTurretRig.__index = VehicleTurretRig

export type Rig = typeof(setmetatable({} :: RigFields, VehicleTurretRig))

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 현재 각도를 Motor6D.Transform 에 쓴다(바뀌었을 때만 부른다)
local function apply(self: Rig)
	local motor = self._motor
	if motor ~= nil then
		motor.Transform = CFrame.fromOrientation(math.rad(self._pitch), -math.rad(self._yaw), 0)
	end
end

-- 몸체·포탑 파트가 다 있으면 용접을 Motor6D 로 바꾼다. 이미 붙었거나 아직 파트가 없으면 아무 일도 없다.
local function tryBind(self: Rig)
	if self._destroyed or self._motor ~= nil then
		return
	end
	local body = self._vehicle.PrimaryPart
	local turret = self._vehicle:FindFirstChild(self._partName)
	if body == nil or turret == nil or not turret:IsA("BasePart") then
		return
	end
	for _, child in turret:GetChildren() do
		if child:IsA("WeldConstraint") then
			child:Destroy() -- 로컬에서만 지운다(서버·다른 클라이언트에는 영향이 없다)
		end
	end
	local motor = Instance.new("Motor6D")
	motor.Name = "TurretMotor"
	motor.Part0 = body
	motor.Part1 = turret
	motor.C0 = self._pivot
	motor.C1 = CFrame.new()
	-- 늦게 붙었으면 목표 각도로 바로 맞춘다(스트리밍 재진입 때 0 에서 돌아 나오지 않게)
	self._yaw, self._pitch = self._targetYaw, self._targetPitch
	motor.Parent = turret
	self._motor = motor
	self._janitor:Add(motor)
	apply(self)
end

-- vehicle 의 partName 파트를 pivotCFrame(몸체 기준 포탑 자리)에서 도는 포탑으로 만든다. 파트가 아직 없어도 Rig 는 만들어지고 나타날 때 붙는다.
function VehicleTurretRig.attach(vehicle: Model, partName: string, pivotCFrame: CFrame, waitTimeout: number?): Rig
	local self: Rig = setmetatable({
		_vehicle = vehicle,
		_partName = partName,
		_pivot = pivotCFrame,
		_janitor = Janitor.new(),
		_motor = nil,
		_yaw = 0,
		_pitch = 0,
		_targetYaw = 0,
		_targetPitch = 0,
		_destroyed = false,
	}, VehicleTurretRig)

	self._janitor:Add(vehicle:GetPropertyChangedSignal("PrimaryPart"):Connect(function()
		tryBind(self)
	end))
	tryBind(self)
	if self._motor == nil and waitTimeout ~= nil then
		-- 포탑 파트가 아직 스트리밍되지 않았다: 별도 스레드에서 기다렸다가 붙인다(타임아웃이 지나면 포기, Destroy 됐으면 아무것도 안 한다)
		task.spawn(function()
			vehicle:WaitForChild(partName, waitTimeout)
			tryBind(self)
		end)
	end
	return self
end

-- 목표 각도(도). snap = true 면 지금 각도도 바로 그 값으로 맞춘다(운전자 본인의 즉시 회전·처음 맞추기). 비정상 값은 무시.
function VehicleTurretRig.SetTarget(self: Rig, yaw: number, pitch: number, snap: boolean?)
	if self._destroyed or not isFinite(yaw) or not isFinite(pitch) then
		return
	end
	self._targetYaw = VehicleWeapon.normalizeYaw(yaw)
	self._targetPitch = pitch
	if snap == true and (self._yaw ~= self._targetYaw or self._pitch ~= self._targetPitch) then
		self._yaw, self._pitch = self._targetYaw, self._targetPitch
		apply(self)
	end
end

-- dt 초 동안 목표로 turnRate(도/초)만큼 돈다(방위는 가장 짧은 호, 고각은 선형). 반환 = 아직 목표에 닿지 못했는가(계속 불러야 한다).
-- 파트가 아직 붙지 않았으면 돌 것이 없어 false(붙는 순간 목표로 바로 맞춘다).
function VehicleTurretRig.Step(self: Rig, dt: number, turnRate: number): boolean
	if
		self._destroyed
		or self._motor == nil
		or not isFinite(dt)
		or dt < 0
		or not isFinite(turnRate)
		or turnRate <= 0
	then
		return false
	end
	local maxStep = turnRate * dt
	local newYaw = VehicleWeapon.approachAngle(self._yaw, self._targetYaw, maxStep)
	local pitchDiff = self._targetPitch - self._pitch
	local newPitch = if math.abs(pitchDiff) <= maxStep
		then self._targetPitch
		else self._pitch + (if pitchDiff > 0 then maxStep else -maxStep)
	if newYaw ~= self._yaw or newPitch ~= self._pitch then
		self._yaw, self._pitch = newYaw, newPitch
		apply(self)
	end
	return self._yaw ~= self._targetYaw or self._pitch ~= self._targetPitch
end

-- 목표에 이미 닿아 있는가(돌 것이 없다)
function VehicleTurretRig.IsSettled(self: Rig): boolean
	return self._yaw == self._targetYaw and self._pitch == self._targetPitch
end

function VehicleTurretRig.Current(self: Rig): (number, number)
	return self._yaw, self._pitch
end

-- 포탑 파트에 Motor6D 가 붙었는가(스트리밍으로 아직 못 붙었으면 false)
function VehicleTurretRig.IsBound(self: Rig): boolean
	return self._motor ~= nil
end

-- 연결과 Motor6D 를 지운다(원래 용접은 되돌리지 않는다). 이후 호출은 무시된다.
function VehicleTurretRig.Destroy(self: Rig)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._motor = nil
	self._janitor:Cleanup()
end

return VehicleTurretRig
