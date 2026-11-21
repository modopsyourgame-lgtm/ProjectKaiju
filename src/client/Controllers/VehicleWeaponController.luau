--!strict
-- [Roblox · 클라이언트] 차량 무기 컨트롤러 (Priority 71). 계약: docs/stages/stage-6b.md §3.7·§6, 결정 D-146·D-149·D-151.
-- 사양: "서버 권한: 데미지는 서버에서만 확정" "PC·모바일 모두 지원" "승객은 사격하지 않는다(DriverOnly, 사용자가 바꿀 수 있음)".
-- 하는 일: (1) 내가 운전석(DriverOnly 가 꺼져 있으면 승객석도)에 앉은 무기 있는 차량을 알아채고 그때만 입력·Heartbeat·HUD 를 켠다.
--          (2) 입력(PC 마우스 왼쪽 누름·R, 모바일 HUD 버튼)을 받아 "발사 의도"만 서버에 보낸다: Vehicle.Fire(슬롯, 조준 방향, 서버 시각, 발사 번호)·Vehicle.Reload(슬롯)·Vehicle.Aim(조준 방향, 포탑 시각용).
--          (3) 조준 = 화면 가운데 카메라 레이로 목표 지점을 찾고, 중력이 있는 무기는 Logic/Projectile.launchDirection 으로 고각을 보정하고, 포탑 가동 범위(Logic/VehicleWeapon.clampAim)로 자른다.
--          (4) 탄약은 4단계처럼 WeaponRules 로 "예측"하고 서버 스냅샷(Vehicle.WeaponState)이 오면 서버 값으로 정정한다(표시 탄창 = 서버 탄창 - 서버가 아직 처리 확인하지 않은 내 발사 수).
--          (5) 로컬 즉시 표시: 발사 순간 ProjectileController.spawnLocal(로컬 투사체)·포구 섬광·카메라 반동. (6) HUD(Ui/VehicleWeaponHudView, 순수 규칙 VehicleWeaponHudState).
--          (7) 포탑 시각: 포탑 파트가 있는 모든 차량(Tag.Vehicle)에 Ui/VehicleTurretRig 를 붙이고, 서버의 포탑 각도를 목표로 질량 등급에 따라 부드럽게 돌린다.
-- 하지 않는 일: 피해·명중·탄약 확정·원점·탄속·폭발 반경(전부 서버). 서버로 보내는 것은 슬롯 번호·방향·시각·번호뿐이고, 서버는 거절한 발사의 번호도 소비하므로 LastFireSeq 로 자연히 정정된다.
--          4단계 CombatController 는 탑승 중 숨는다(6a) — 건드리지 않는다.
--
-- (10b 추가 — 동작 보존. 계약: docs/stages/stage-10b.md §3.9, 결정 D-274) 거치 무기: 정적 무기가 없는 민간 차량은 차량 Model 의 Attr MountedWeapon 이 슬롯 1 이다.
--   슬롯 정의·활성 맥락의 무기 조회만 VehicleWeapon.weaponsOfMounted/weaponAtMounted 로 바꿨다(새 입력·리모트·포탑 회전 없음 — 거치대는 고정 박스).
--
-- (D-393 추가 — 전차·자주포 포신 방향 표시와 자유 시점. 순수 규칙 Logic/GunReticle, 화면 Ui/GunReticleView, 설정 Config.GunReticle) 대상 = Config.GunReticle.Bases(전차·자주포)의 포탑 무기 좌석.
--   (1) 조준을 "시선"(computeSight: 카메라 레이·맞은 점)과 "조준"(aimFromSight: 포구·고각 보정·포탑 한계 자르기)으로 나눴다. 계산식은 그대로다.
--   (2) 자유 시점(PC 우클릭을 누르는 동안 / 모바일 '자유 시점' 버튼을 누르는 동안)에는 누른 순간 직전 프레임의 시선을 얼려 그것으로 조준을 만든다: 카메라가 돌아도 포탑·포신 목표(Vehicle.Aim)와 발사 방향(Vehicle.Fire)은
--       마지막 목표 방향 그대로다(아직 못 닿은 포탑은 그 목표로 계속 돈다). 떼면 다시 카메라 시선을 따른다. 서버는 이 기능을 모른다 — 얼린 방향도 기존 Aim·Fire 검사를 그대로 지난다.
--   (3) 두 원: 큰 원 = 조준 좌표(AimPointer.position), 작은 원 = 포신(회전 장치의 현재 각도, 없으면 서버 Attribute)이 향한 곳을 포구에서 탄도로 쏜 레이캐스트의 첫 충돌점을 화면에 옮긴 것.
--
-- 입력 규칙(canAct 한 곳): 활성이고, gameProcessed 가 아니고, 채팅 같은 텍스트 칸에 포커스가 없을 때만. 뗌(마우스·버튼)은 막지 않는다(연사가 멈춰야 한다).
-- 수명주기: Init 에서 Humanoid·SeatPart·태그 구독, 입력, View 를 만든다(대기 금지. PlayerGui 가 없으면 Start 가 기다려서 만든다). Start 에서 Net.onClientEvent(Vehicle.WeaponState)를 연결하고
--   이미 활성이면 첫 상태 조회를 시작한다. 활성이 되면 Vehicle.WeaponGetState 를 조회하고 실패하면(서버 미준비·호출 제한) StateRetrySeconds 뒤 다시 묻는다. 비활성이 되면 입력·HUD·조회를 끈다.
-- Heartbeat 연결은 이 컨트롤러에 "하나"뿐이고, 활성인 동안(조준·연사·HUD)과 돌고 있는 포탑이 있는 동안에만 연결된다.
--
-- (6c 추가 — 동작 보존. 계약: docs/stages/stage-6c.md §3.8, 결정 D-165) 활성 슬롯: 차량 무기 슬롯이 둘인 항공기를 위해 s.activeSlot(기본 1, 활성 해제·차량 바뀜에서 1)을 두고,
--   지금 하나뿐이던 슬롯 번호·무기·설정·포탑 여부(s.weaponId/wcfg/isTurret)를 활성 슬롯에서 파생시킨다. 예측 탄창은 슬롯별(s.slots[번호])이고 재장전 요청 시각도 슬롯별이다.
--   발사·재장전 = 활성 슬롯 번호로 Vehicle.Fire/Reload, 조준 = VehicleWeapon.clamp(포탑 여부, …)(고정 무기는 조준 원뿔, AimLimited 는 Clamped), 포탑 조준 전송·Rig 는 포탑 무기일 때만.
--   서버가 처리하지 않은 발사 수는 슬롯별로 센다(발사 번호 → 슬롯 기록 s.fireSlots). 슬롯이 하나인 차량(전차·발사대)은 6b 와 똑같이 동작한다.
--   공개: setActiveSlot(slot) · cycleSlot(step) · getActiveSlot() — 항공 입력(AircraftController: 1/2/Q 키, 터치 전환 버튼)이 부른다.

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local VehicleWeaponsData = require(Shared:WaitForChild("EquipmentData")).Weapons
local Projectile = require(Shared:WaitForChild("Logic"):WaitForChild("Projectile"))
local VehicleGeometry = require(Shared:WaitForChild("Util"):WaitForChild("VehicleGeometry"))
local AimPointer = require(Shared:WaitForChild("Util"):WaitForChild("AimPointer"))
local VehicleWeapon = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeapon"))
local BallisticRules = require(Shared:WaitForChild("Logic"):WaitForChild("BallisticRules"))
local GunReticle = require(Shared:WaitForChild("Logic"):WaitForChild("GunReticle"))
local VehicleWeaponHudState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeaponHudState"))
local WeaponRules = require(Shared:WaitForChild("Logic"):WaitForChild("WeaponRules"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local VehicleWeaponHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("VehicleWeaponHudView"))
local GunReticleView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("GunReticleView"))
local VehicleDynamics = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleDynamics"))
local VehicleTurretRig = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("VehicleTurretRig"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 서버 스냅샷(Vehicle.WeaponState)을 검사해서 복사한 것
type SlotInfo = { WeaponId: string, Mag: number, Reserve: number, ReloadEndsAt: number? }
type Snap = {
	Seq: number,
	VehicleId: string,
	LastFireSeq: number,
	Slots: { SlotInfo },
	ServerTime: number,
}

-- 차량 무기 슬롯 하나의 정의(슬롯 번호 순). Config.VehicleWeapons[무기] · Data/VehicleWeapons.Info[무기].Turret
type SlotDef = { WeaponId: string, Cfg: any, IsTurret: boolean }

-- 조준 결과(월드 좌표). Dir = 포탑 가동 범위(고정 무기는 조준 원뿔) 안으로 자른 단위 방향, Yaw/Pitch = 차체 기준 도
type Aim = { Dir: Vector3, Yaw: number, Pitch: number, Clamped: boolean, Muzzle: Vector3, Target: Vector3 }

-- 조준 시선(월드 좌표): 화면 조준 좌표의 카메라 레이 방향(단위)·그 레이가 맞은 점(없으면 최대 거리의 점)·맞았는가. 자유 시점은 이것을 얼린다.
type Sight = { Direction: Vector3, Target: Vector3, Hit: boolean }

-- 포탑이 있는 차량 하나(Tag.Vehicle)의 시각 상태
type VehicleEntry = {
	Vehicle: Model,
	Janitor: Janitor.Janitor, -- Attribute 연결
	Rig: VehicleTurretRig.Rig?,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	characterJanitor: Janitor.Janitor, -- 내 현재 Humanoid 에 붙인 연결
	vehicleJanitor: Janitor.Janitor, -- 지금 앉은 차량 Attribute(VehicleId) 연결
	config: any, -- 집계 Config
	projectile: any, -- Config.Projectile
	client: any, -- Config.Projectile.Client
	vehicleCfg: any, -- Config.Projectile.Vehicle
	weapons: any, -- Config.VehicleWeapons
	controllers: { [string]: any },
	reloadKey: any, -- Enum.KeyCode
	view: VehicleWeaponHudView.View?,
	reticleCfg: any?, -- Config.GunReticle(없으면 포신 표시·자유 시점 없음)
	reticleView: GunReticleView.View?,
	reticleShown: boolean, -- 두 원을 그리고 있는가(숨길 때 한 번만 Render)
	freeLookInput: any?, -- Enum.UserInputType(Config.GunReticle.FreeLookMouseButton)
	freeLook: GunReticle.FreeLook, -- 자유 시점 상태(얼린 시선)
	touchFreeLook: boolean, -- 모바일 '자유 시점' 버튼을 누르고 있다
	rayFresh: boolean, -- 이번 프레임 조준 레이 제외 목록을 이미 만들었다
	probeCache: { Yaw: number, Pitch: number, Frame: CFrame, Gravity: number, At: number, Point: Vector3 }?, -- 포신 탄도 검사 결과(입력이 같으면 잠시 재사용)
	-- 활성 상태(운전석 + 무기 있는 차량)
	active: boolean,
	token: number, -- 활성 구간마다 바뀌는 번호(낡은 조회 스레드를 멈춘다)
	vehicle: Model?,
	watched: Model?, -- vehicleJanitor 가 지켜보는 차량
	role: string?,
	vehicleId: string?,
	weaponKey: string?, -- 이 차량의 슬롯별 무기 ID 를 이은 값(같은 차량·무기인지 비교)
	defs: { SlotDef }, -- 이 차량의 무기 슬롯 정의(슬롯 번호 순, 활성이 아니면 빈 표)
	activeSlot: number, -- 지금 쏘는 슬롯 번호(기본 1)
	weaponId: string?, -- 활성 슬롯의 무기 ID(defs[activeSlot] 에서 파생)
	wcfg: any?, -- Config.VehicleWeapons[weaponId]
	isTurret: boolean, -- Data/VehicleWeapons.Info[weaponId].Turret
	-- 무기 상태(서버 스냅샷 + 예측)
	slots: { [number]: WeaponRules.Slot }, -- 슬롯별 예측 탄창·재장전
	snapshotSeq: number, -- 채택한 가장 큰 Seq(더 작거나 같은 것은 낡은 것이라 버린다)
	gotState: boolean, -- 이번 활성 구간에서 첫 스냅샷을 받았다
	reloadAsked: { [number]: number }, -- 슬롯별 내 재장전 요청 서버 시각(그보다 먼저 만든 스냅샷이면 내 예측 유지)
	retryThread: thread?,
	fireSeq: number, -- 컨트롤러 수명 동안 단조 증가하는 발사 번호
	fireSlots: { [number]: number }, -- 발사 번호 → 그 발사의 슬롯(서버가 확인한 번호까지는 지운다)
	firing: boolean,
	-- 조준
	aimLimited: boolean,
	aimSentAt: number,
	aimSentYaw: number?,
	aimSentPitch: number?,
	rayParams: RaycastParams,
	bombImpact: Vector3?,
	bombPredictionAt: number,
	-- 반동
	recoil: number,
	recoilBound: boolean,
	-- 화면
	mobile: boolean,
	dirty: boolean,
	animating: boolean,
	cameraConnection: RBXScriptConnection?,
	-- 포탑 시각
	entries: { [Model]: VehicleEntry },
	moving: { [Model]: boolean }, -- 아직 목표에 닿지 못한 포탑
	heartbeat: RBXScriptConnection?,
	started: boolean,
	destroyed: boolean,
}

local LOG_TAG = "VehicleWeapon"
local RECOIL_BIND_NAME = "VehicleWeaponRecoil"
local PRIMARY_SLOT = 1 -- 차량 무기 슬롯 번호(6b 는 슬롯 하나, D-154)
local AIM_REFINE_PASSES = 3 -- 포구 추정은 방향에, 방향은 포구에 의존한다: 몇 번 다듬으면 수렴한다(알고리즘 상수, 3 번이면 오차가 1cm 아래)
-- 반동 덧씌우기를 카메라 갱신(Enum.RenderPriority.Camera) 바로 뒤에 두는 간격(CombatController 와 같다)
local RENDER_PRIORITY_AFTER_CAMERA = 1
local FALLBACK_CAMERA_PRIORITY = 200

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function requiredNumber(section: any, key: string, minimum: number, label: string): number
	local value = section[key]
	assert(
		Validate.number(value, minimum),
		"VehicleWeaponController: "
			.. label
			.. "."
			.. key
			.. " 는 "
			.. tostring(minimum)
			.. " 이상의 숫자여야 한다"
	)
	return value :: number
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI 를 켤지 판정: 터치가 가능하면 키보드·마우스 연결 여부와 관계없이 표시(다른 컨트롤러와 같은 규칙)
local function isMobile(): boolean
	return UserInputService.TouchEnabled
end

local function textBoxFocused(): boolean
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function toVec(v: Vector3): Projectile.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: Projectile.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

local function readString(instance: Instance, attribute: string): string?
	local value = instance:GetAttribute(attribute)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

local function readNumber(instance: Instance, attribute: string, default: number): number
	local value = instance:GetAttribute(attribute)
	if Validate.finite(value) then
		return value :: number
	end
	return default
end

-- 좌석의 조상 중 Tag.Vehicle 이 붙은 Model(차량). 없으면 nil.
local function vehicleOf(seat: Instance): Model?
	local current = seat.Parent
	while current ~= nil do
		if current:IsA("Model") and CollectionService:HasTag(current, Names.Tag.Vehicle) then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- 내가 앉은 좌석과 그 차량. 앉아 있지 않거나 차량 좌석이 아니면 (nil, nil).
local function seatedVehicle(player: Player): (BasePart?, Model?)
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	if seat == nil or not seat:IsA("BasePart") then
		return nil, nil
	end
	local vehicle = vehicleOf(seat)
	if vehicle == nil then
		return nil, nil
	end
	return seat, vehicle
end

-- Config.VehicleWeapons[무기].Mount.PivotOffset → 몸체 기준 포탑 자리
local function pivotOf(mount: any): Vector3
	local offset = mount.PivotOffset
	return Vector3.new(offset[1], offset[2], offset[3])
end

local function weaponConfig(s: State, weaponId: string): any?
	local cfg: any = s.weapons[weaponId]
	if type(cfg) == "table" and type(cfg.Mount) == "table" and type(cfg.Projectile) == "table" then
		return cfg
	end
	return nil
end

-- D-397 탄도 규칙: 이 무기가 발사에 쓰는 중력. 서버(VehicleWeaponService.gravityOf)와 같은 함수(Logic/BallisticRules.gravityFor)·같은 규칙표(Config.Ballistics)를 쓴다.
-- 직선 군은 0(화면 조준점으로 곧장 겨눈다), 포물선 군은 설정 중력(낮은 호로 고각을 더한다).
local function shotGravityOf(s: State, weaponId: string?, cfg: any): number
	local info = if weaponId ~= nil then (VehicleWeaponsData.Info :: any)[weaponId] else nil
	return BallisticRules.gravityFor(s.config.Ballistics, info, cfg.Projectile.Gravity)
end

-- 활성 슬롯의 예측 상태(아직 서버 상태를 못 받았으면 nil)
local function currentSlot(s: State): WeaponRules.Slot?
	return s.slots[s.activeSlot]
end

local function setCurrentSlot(s: State, slot: WeaponRules.Slot)
	s.slots[s.activeSlot] = slot
end

-- 활성 슬롯을 정하고 그 슬롯의 무기·설정·포탑 여부를 파생시킨다(defs 에 없는 번호면 비운다)
local function selectSlot(s: State, index: number)
	s.activeSlot = index
	local def = s.defs[index]
	s.weaponId = if def ~= nil then def.WeaponId else nil
	s.wcfg = if def ~= nil then def.Cfg else nil
	s.isTurret = def ~= nil and def.IsTurret
end

----------------------------------------------------------------------
-- 하트비트 연결(활성인 동안 + 포탑이 도는 동안)
----------------------------------------------------------------------

local onHeartbeat -- 아래에서 정의

local function stopHeartbeat(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		s.heartbeat = nil
		connection:Disconnect()
	end
end

local function syncHeartbeat(s: State)
	local needed = not s.destroyed and (s.active or next(s.moving) ~= nil)
	if needed and s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			onHeartbeat(s, dt)
		end)
	elseif not needed and s.heartbeat ~= nil then
		stopHeartbeat(s)
	end
end

----------------------------------------------------------------------
-- 시각 반동(카메라에 덧씌움, 4단계 CombatController 와 같은 방식)
----------------------------------------------------------------------

local function recoilPriority(): number
	local item: any = Enum.RenderPriority.Camera
	if typeof(item) == "EnumItem" then
		return item.Value + RENDER_PRIORITY_AFTER_CAMERA
	end
	return FALLBACK_CAMERA_PRIORITY + RENDER_PRIORITY_AFTER_CAMERA
end

local function unbindRecoil(s: State)
	if s.recoilBound then
		s.recoilBound = false
		RunService:UnbindFromRenderStep(RECOIL_BIND_NAME)
	end
	s.recoil = 0
end

local function bindRecoil(s: State)
	if s.recoilBound or s.destroyed then
		return
	end
	s.recoilBound = true
	RunService:BindToRenderStep(RECOIL_BIND_NAME, recoilPriority(), function(dt: number)
		if s.destroyed or s.recoil <= 0 then
			unbindRecoil(s)
			return
		end
		local camera = workspace.CurrentCamera
		if camera ~= nil then
			camera.CFrame = camera.CFrame * CFrame.Angles(math.rad(s.recoil), 0, 0)
		end
		s.recoil = math.max(0, s.recoil - s.client.RecoilRecoverPerSecond * dt)
		if s.recoil <= 0 then
			unbindRecoil(s)
		end
	end)
end

local function kickRecoil(s: State)
	if s.client.RecoilEnabled ~= true or s.destroyed or s.client.RecoilPitch <= 0 then
		return
	end
	local camera = s.config.VehicleDynamics and s.config.VehicleDynamics.Camera
	if camera and (not camera.Enabled or GuiService.ReducedMotionEnabled) then
		return
	end
	s.recoil += s.client.RecoilPitch * (if camera then camera.ShotMultiplier else 1)
	bindRecoil(s)
end

----------------------------------------------------------------------
-- 포탑 시각(Tag.Vehicle 차량마다 Rig)
----------------------------------------------------------------------

local function isOwnDrivenVehicle(s: State, vehicle: Model): boolean
	return s.active and s.vehicle == vehicle and s.role == "Driver"
end

-- Attribute 의 서버 각도를 Rig 목표로 준다(snap = true 면 바로 맞춘다).
local function followAttributes(s: State, entry: VehicleEntry, snap: boolean)
	local rig = entry.Rig
	local rate = VehicleDynamics.turretRate(s.config.VehicleDynamics, readString(entry.Vehicle, Names.Attr.VehicleId))
	if rig == nil or (not rate and isOwnDrivenVehicle(s, entry.Vehicle)) then
		return
	end
	rig:SetTarget(
		readNumber(entry.Vehicle, Names.Attr.TurretYaw, 0),
		readNumber(entry.Vehicle, Names.Attr.TurretPitch, 0),
		snap
	)
	if not snap and not rig:IsSettled() then
		s.moving[entry.Vehicle] = true
		syncHeartbeat(s)
	end
end

-- 차량의 포탑 무기 설정(Data/VehicleWeapons.Turret = true 인 첫 슬롯)과 포탑 파트 이름. 없으면 nil.
local function turretOf(s: State, vehicleId: string): (string?, any?)
	local info = VehiclesData.Info[vehicleId]
	if info == nil or info.TurretPart == nil then
		return nil, nil
	end
	for _, slotInfo in VehicleWeapon.weaponsOf(VehiclesData, vehicleId) do
		local weaponData = VehicleWeaponsData.Info[slotInfo.WeaponId]
		local cfg = weaponConfig(s, slotInfo.WeaponId)
		if weaponData ~= nil and weaponData.Turret == true and cfg ~= nil then
			return info.TurretPart, cfg.Mount
		end
	end
	return nil, nil
end

local function tryAttachRig(s: State, entry: VehicleEntry)
	if entry.Rig ~= nil or s.destroyed then
		return
	end
	local vehicleId = readString(entry.Vehicle, Names.Attr.VehicleId)
	if vehicleId == nil then
		return -- Attribute 가 아직 안 왔다. VehicleId 변경 신호가 다시 부른다
	end
	local partName, mount = turretOf(s, vehicleId)
	if partName == nil or mount == nil then
		return
	end
	local pivot = VehicleGeometry.point(entry.Vehicle, pivotOf(mount))
	local rig = VehicleTurretRig.attach(entry.Vehicle, partName, CFrame.new(pivot), s.client.WaitForChildTimeout)
	entry.Rig = rig
	followAttributes(s, entry, true)
end

local function bindVehicle(s: State, model: Instance)
	if s.destroyed or not model:IsA("Model") or s.entries[model] ~= nil then
		return
	end
	local entry: VehicleEntry = { Vehicle = model, Janitor = Janitor.new(), Rig = nil }
	s.entries[model] = entry
	entry.Janitor:Add(model:GetAttributeChangedSignal(Names.Attr.VehicleId):Connect(function()
		tryAttachRig(s, entry)
	end))
	for _, attribute in { Names.Attr.TurretYaw, Names.Attr.TurretPitch } do
		entry.Janitor:Add(model:GetAttributeChangedSignal(attribute):Connect(function()
			followAttributes(s, entry, false)
		end))
	end
	tryAttachRig(s, entry)
end

local function unbindVehicle(s: State, model: Instance)
	local entry = s.entries[model :: Model]
	if entry == nil then
		return
	end
	s.entries[model :: Model] = nil
	s.moving[model :: Model] = nil
	entry.Janitor:Cleanup()
	local rig = entry.Rig
	if rig ~= nil then
		entry.Rig = nil
		rig:Destroy()
	end
	syncHeartbeat(s)
end

----------------------------------------------------------------------
-- 서버 스냅샷 채택(예측 정정)
----------------------------------------------------------------------

-- 리모트로 온 값은 믿지 않는다: 모양을 검사하고 복사한다. 이상하면 nil.
local function cleanSnapshot(raw: any): Snap?
	if type(raw) ~= "table" or not Validate.finite(raw.Seq) or not Validate.number(raw.LastFireSeq, 0) then
		return nil
	end
	if
		not Validate.string(raw.VehicleId, nil, 1)
		or type(raw.Slots) ~= "table"
		or not Validate.finite(raw.ServerTime)
	then
		return nil
	end
	local slots: { SlotInfo } = {}
	for index, entry in raw.Slots do
		if
			not Validate.integer(index, 1)
			or type(entry) ~= "table"
			or not Validate.string(entry.WeaponId, nil, 1)
			or not Validate.number(entry.Mag, 0)
			or not Validate.number(entry.Reserve, 0)
			or (entry.ReloadEndsAt ~= nil and not Validate.finite(entry.ReloadEndsAt))
		then
			return nil
		end
		slots[index] = {
			WeaponId = entry.WeaponId,
			Mag = entry.Mag,
			Reserve = entry.Reserve,
			ReloadEndsAt = entry.ReloadEndsAt,
		}
	end
	if #slots ~= #raw.Slots then
		return nil -- 번호에 빈틈이 있다
	end
	return {
		Seq = raw.Seq,
		VehicleId = raw.VehicleId,
		LastFireSeq = raw.LastFireSeq,
		Slots = slots,
		ServerTime = raw.ServerTime,
	}
end

local function cancelRetry(s: State)
	local thread = s.retryThread
	s.retryThread = nil
	if thread ~= nil and thread ~= coroutine.running() then
		task.cancel(thread)
	end
end

-- 서버가 아직 처리 확인하지 않은 내 발사(번호가 마지막 pending 개)를 슬롯별로 센다. 슬롯이 하나뿐이면 그 슬롯에 pending 전부가 모인다.
local function unackedBySlot(s: State, pending: number): { [number]: number }
	local counts: { [number]: number } = {}
	local firstUnacked = s.fireSeq - pending
	for seq, slotIndex in s.fireSlots do
		if seq > firstUnacked then
			counts[slotIndex] = (counts[slotIndex] or 0) + 1
		end
	end
	return counts
end

-- 서버가 확인한 발사 번호(lastFireSeq 이하)의 슬롯 기록은 더 필요 없다
local function pruneFireSlots(s: State, lastFireSeq: number)
	for seq in s.fireSlots do
		if seq <= lastFireSeq then
			s.fireSlots[seq] = nil
		end
	end
end

-- 한 슬롯의 예측을 서버 값으로 맞춘다: 표시 탄창 = 서버 탄창 - 이 슬롯의 미확인 발사 수(pending), 예비탄·재장전 = 서버 값. 돌려주는 값 = 새 슬롯 상태.
local function adoptSlot(
	s: State,
	index: number,
	def: SlotDef,
	info: SlotInfo,
	snap: Snap,
	pending: number,
	now: number
): WeaponRules.Slot
	local old = s.slots[index]
	local slot: WeaponRules.Slot
	if old == nil then
		slot = WeaponRules.newSlot(def.Cfg, def.WeaponId, now)
		slot.ReadyAt = WeaponRules.onEquip(def.Cfg, slot, now).ReadyAt -- 서버가 처음 앉을 때 장착 대기를 거는 것을 예측(재장전은 취소하지 않는다)
	else
		slot = table.clone(old)
	end
	slot.Mag = math.max(0, info.Mag - pending)
	slot.Reserve = info.Reserve
	local endsAt = info.ReloadEndsAt
	local asked = s.reloadAsked[index]
	if endsAt == nil and old ~= nil and old.ReloadEndsAt ~= nil and asked ~= nil and asked > snap.ServerTime then
		endsAt = old.ReloadEndsAt -- 내 재장전 요청이 서버에 닿기 전의 스냅샷: 예측을 유지
	end
	if asked ~= nil and asked <= snap.ServerTime then
		s.reloadAsked[index] = nil
	end
	slot.ReloadEndsAt = endsAt
	return slot
end

-- 새 스냅샷을 서버 값으로 채택한다(Seq 가 더 크고, 지금 타는 차량·무기의 것일 때만). 예측 슬롯 = 서버 값 + 미확인 발사 수 반영(슬롯마다).
local function adopt(s: State, raw: any): boolean
	if s.destroyed or not s.active then
		return false -- 타고 있지 않다: 늦게 온 것은 버린다(다음 탑승 때 다시 조회한다)
	end
	local snap = cleanSnapshot(raw)
	if snap == nil then
		Log.warn(LOG_TAG, "형식이 이상한 차량 무기 상태를 버렸다")
		return false
	end
	if snap.Seq <= s.snapshotSeq or snap.VehicleId ~= s.vehicleId then
		return false -- 낡은 것·다른 차량의 것
	end
	for index, def in s.defs do
		local info = snap.Slots[index]
		if info == nil or info.WeaponId ~= def.WeaponId then
			return false -- 이 차량의 슬롯 무기와 다르다
		end
	end

	local now = serverNow()
	s.snapshotSeq = snap.Seq
	local pending = math.max(0, s.fireSeq - snap.LastFireSeq) -- 서버가 아직 처리 확인하지 않은 내 발사(모든 슬롯의 합)
	local unacked = unackedBySlot(s, pending)
	for index, def in s.defs do
		s.slots[index] = adoptSlot(s, index, def, snap.Slots[index], snap, unacked[index] or 0, now)
	end
	pruneFireSlots(s, snap.LastFireSeq)
	s.gotState = true
	cancelRetry(s)
	s.dirty = true
	return true
end

-- 활성 구간 동안 첫 스냅샷을 받을 때까지 StateRetrySeconds 간격으로 조회한다(서버 미준비·호출 제한이어도 멈추지 않는다). 이벤트로 먼저 받으면 멈춘다.
local function runStateRequest(s: State, token: number)
	s.retryThread = coroutine.running()
	while not s.destroyed and s.active and s.token == token and not s.gotState do
		local called, snapshot = pcall(Net.invokeServer, Names.Remote.VehicleWeaponGetState)
		if s.destroyed or not s.active or s.token ~= token then
			return
		end
		if called and snapshot ~= nil then
			adopt(s, snapshot)
		end
		if s.gotState then
			break
		end
		task.wait(s.client.StateRetrySeconds)
	end
	if s.retryThread == coroutine.running() then
		s.retryThread = nil
	end
end

local function requestState(s: State)
	if not s.started then
		return -- Start 가 시작한다
	end
	task.spawn(runStateRequest, s, s.token)
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

local function hudInput(s: State, now: number): VehicleWeaponHudState.HudInput
	local slot = currentSlot(s)
	local cfg = s.wcfg
	local visible = s.active and slot ~= nil and cfg ~= nil
	local bloom = 0
	if visible and slot ~= nil and cfg ~= nil then
		bloom = WeaponRules.currentBloom(cfg, slot, now)
	end
	return {
		Role = if visible then s.role else nil,
		WeaponId = if visible then s.weaponId else nil,
		Mag = if slot ~= nil then slot.Mag else nil,
		Reserve = if slot ~= nil then slot.Reserve else nil,
		ReloadEndsAt = if slot ~= nil then slot.ReloadEndsAt else nil,
		Now = now,
		Bloom = bloom,
		AimLimited = s.aimLimited,
		IsTouch = s.mobile,
		DriverOnly = s.vehicleCfg.DriverOnly == true,
		WeaponCfg = cfg,
		Ui = s.config.Ui.VehicleWeaponHud,
		Strings = s.config.Strings,
	}
end

local function render(s: State, now: number)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local input = hudInput(s, now)
	local vm = VehicleWeaponHudState.compute(input)
	view:Render(vm)
	s.dirty = false
	s.animating = vm.Visible and (vm.Reloading or input.Bloom > 0)
end

-- 화면 크기·터치 여부를 View 에 알린다(View 가 배율로 나누고 다른 HUD 자리를 모아서 겹침 없이 배치한다).
local function applyLayout(s: State)
	local view = s.view
	local camera = workspace.CurrentCamera
	if view == nil or camera == nil then
		return
	end
	local size = camera.ViewportSize
	s.mobile = isMobile()
	view:SetLayout({ w = size.X, h = size.Y }, s.mobile, nil)
	s.dirty = true
end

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
-- 조준 · 발사
----------------------------------------------------------------------

-- 조준 레이 제외 목록 = 내 차량 + 내 캐릭터 + 이 차량 좌석에 앉은 모든 탑승자의 캐릭터.
-- 승객 캐릭터는 차량 Model 의 자식이 아니라 workspace 의 별도 Model 이다. 빼지 않으면 운전석 바로 뒤 승객 몸이 화면 가운데 레이를 먼저 막아 목표가 가까운 점이 된다
-- (서버는 VehicleWeaponService 가 모든 탑승자를 IgnoreInstances 에 넣으므로 둘이 어긋난다). Seat.Occupant 는 클라이언트에도 보인다.
local function aimExclusions(s: State, vehicle: Model): { Instance }
	local excluded: { Instance } = { vehicle }
	local character = s.player.Character
	if character ~= nil then
		table.insert(excluded, character)
	end
	for _, descendant in vehicle:GetDescendants() do
		if descendant:IsA("Seat") or descendant:IsA("VehicleSeat") then
			local occupant: any = (descendant :: any).Occupant
			local occupantCharacter = if occupant ~= nil then occupant.Parent else nil
			if occupantCharacter ~= nil and occupantCharacter ~= character then
				table.insert(excluded, occupantCharacter)
			end
		end
	end
	return excluded
end

-- 조준 레이 제외 목록·물 무시를 s.rayParams 에 맞춘다(카메라 시선과 포신 탄도 검사가 같은 것을 쓴다). 한 프레임에 한 번이면 충분해서 onHeartbeat 가 rayFresh 를 비운다.
local function prepareRayParams(s: State, vehicle: Model)
	s.rayParams.FilterType = Enum.RaycastFilterType.Exclude
	s.rayParams.FilterDescendantsInstances = aimExclusions(s, vehicle)
	s.rayParams.IgnoreWater = s.projectile.Collision.IgnoreWater == true
	s.rayFresh = true
end

-- 카메라 시선: 화면 조준 좌표(AimPointer)의 레이를 쏴서 맞은 점을 찾는다. 카메라·차체·무기가 없으면 nil.
local function computeSight(s: State): Sight?
	local camera = workspace.CurrentCamera
	local vehicle = s.vehicle
	local body = if vehicle ~= nil then vehicle.PrimaryPart else nil
	local cfg = s.wcfg
	if camera == nil or vehicle == nil or body == nil or cfg == nil then
		return nil
	end
	local ray = AimPointer.ray(camera, s.config.DesktopControls, s.mobile)
	local rayDirection = ray.Direction.Unit

	prepareRayParams(s, vehicle)
	local maxDistance = if cfg.Targeting
		then math.max(cfg.Targeting.Range, s.client.AimMaxDistance)
		else s.client.AimMaxDistance
	local result = workspace:Raycast(ray.Origin, rayDirection * maxDistance, s.rayParams)
	local target = if result ~= nil then result.Position else ray.Origin + rayDirection * maxDistance
	return { Direction = rayDirection, Target = target, Hit = result ~= nil }
end

-- 시선으로 조준을 만든다: 포구 추정 → 고각 보정 → 포탑 한계 자르기로 월드 방향. 차체·무기가 없으면 nil.
local function aimFromSight(s: State, sight: Sight): Aim?
	local vehicle = s.vehicle
	local body = if vehicle ~= nil then vehicle.PrimaryPart else nil
	local cfg = s.wcfg
	if vehicle == nil or body == nil or cfg == nil then
		return nil
	end
	local rayDirection, target = sight.Direction, sight.Target

	local mount = cfg.Mount
	local speed, gravity = cfg.Projectile.Speed, shotGravityOf(s, s.weaponId, cfg)
	local artillery = cfg.Targeting ~= nil and cfg.Targeting.HighArc == true
	if artillery then
		gravity = Projectile.artilleryGravity(gravity, toVec(body.Position), toVec(target), cfg.Targeting.StraightRange)
	end
	local frame = body.CFrame
	local muzzle = frame:PointToWorldSpace(VehicleGeometry.point(vehicle, pivotOf(mount))) -- 첫 추정: 회전축
	local aim: Aim? = nil
	for _ = 1, AIM_REFINE_PASSES do
		local direction = rayDirection
		if gravity > 0 then
			local lofted = Projectile.launchDirection(speed, gravity, toVec(muzzle), toVec(target))
			if lofted ~= nil then
				direction = fromVec(lofted)
			end
		else
			local offset = target - muzzle
			if offset.Magnitude > 0 then
				direction = offset.Unit
			end
		end
		local clamped = VehicleWeapon.clamp(s.isTurret, mount, toVec(frame:VectorToObjectSpace(direction)))
		if artillery and (not sight.Hit or not clamped or clamped.Clamped) then
			local localRay = frame:VectorToObjectSpace(rayDirection)
			clamped = VehicleWeapon.clamp(true, mount, { x = localRay.X, y = 0, z = localRay.Z })
			if clamped then
				clamped.Clamped = true
			end
		end
		if clamped == nil then
			return nil
		end
		local _, localMuzzle = VehicleGeometry.muzzle(
			vehicle,
			pivotOf(mount),
			fromVec(VehicleWeapon.muzzleLocal(mount, clamped.Dir)),
			clamped.Yaw,
			clamped.Pitch
		)
		muzzle = frame:PointToWorldSpace(localMuzzle)
		aim = {
			Dir = frame:VectorToWorldSpace(fromVec(clamped.Dir)),
			Yaw = clamped.Yaw,
			Pitch = clamped.Pitch,
			Clamped = clamped.Clamped,
			Muzzle = muzzle,
			Target = target,
		}
	end
	return aim
end

----------------------------------------------------------------------
-- 포신 방향 표시와 자유 시점(D-393)
----------------------------------------------------------------------

-- 지금 좌석이 포신 표시·자유 시점 대상인가: 활성 + 포탑 무기 + Config.GunReticle.Bases(전차·자주포. 장비는 EquipmentBase 로 본다). 함선·헬기·항공기·장갑차는 false.
local function reticleApplies(s: State): boolean
	local cfg = s.reticleCfg
	local vehicleId = s.vehicleId
	if cfg == nil or not s.active or not s.isTurret or vehicleId == nil then
		return false
	end
	local info = VehiclesData.Info[vehicleId]
	return GunReticle.supports(cfg, vehicleId, if info ~= nil then info.EquipmentBase else nil)
end

-- 자유 시점 입력을 누르고 있는가(PC 우클릭 · 모바일 버튼). 대상 좌석이 아니거나 F8 도구·채팅이 입력을 쓰는 중이면 false.
local function freeLookHeld(s: State): boolean
	if not reticleApplies(s) or s.player:GetAttribute(Names.Attr.DevToolsInputActive) or textBoxFocused() then
		return false
	end
	if s.touchFreeLook then
		return true
	end
	local input = s.freeLookInput
	return input ~= nil and UserInputService:IsMouseButtonPressed(input)
end

-- 지금 쓸 조준. 반환 (조준, 얼려 있는가). 자유 시점 중이면 누른 순간 직전의 시선(얼린 시선)으로 조준을 만든다 — 카메라가 돌아도 목표·발사 방향이 그대로다. 아니면 카메라 시선.
local function computeAim(s: State): (Aim?, boolean)
	if not reticleApplies(s) then
		GunReticle.resetFreeLook(s.freeLook)
		local sight = computeSight(s)
		if sight == nil then
			return nil, false
		end
		return aimFromSight(s, sight), false
	end
	local held = freeLookHeld(s)
	local fresh = if GunReticle.needsFresh(s.freeLook, held) then computeSight(s) else nil
	local sight, frozen = GunReticle.stepFreeLook(s.freeLook, held, fresh)
	if sight == nil then
		return nil, false
	end
	return aimFromSight(s, sight :: Sight), frozen
end

-- 포신이 지금 향한 각도(도): 회전 장치(포탑 파트)가 있으면 그것의 현재 각도(눈에 보이는 포신), 없으면 서버가 쓴 Attribute.
local function barrelAngles(s: State, vehicle: Model): (number, number)
	local entry = s.entries[vehicle]
	local rig = if entry ~= nil then entry.Rig else nil
	if rig ~= nil and rig:IsBound() then
		return rig:Current()
	end
	return readNumber(vehicle, Names.Attr.TurretYaw, 0), readNumber(vehicle, Names.Attr.TurretPitch, 0)
end

-- 포신이 향한 곳: 포구에서 포신 방향으로 탄도(중력 포함)를 따라 쏜 레이캐스트의 첫 충돌점(없으면 비행이 끝난 점). 탄도라야 고각 보정한 조준과 두 원이 겹친다.
local function probeBarrel(
	s: State,
	vehicle: Model,
	body: BasePart,
	yaw: number,
	pitch: number,
	target: Vector3
): Vector3?
	local cfg = s.wcfg
	local reticle = s.reticleCfg
	if cfg == nil or reticle == nil then
		return nil
	end
	local mount = cfg.Mount
	local frame = body.CFrame
	local gravity = shotGravityOf(s, s.weaponId, cfg)
	if cfg.Targeting ~= nil and cfg.Targeting.HighArc == true then
		-- 곡사포는 가까운 목표(StraightRange 안)를 직선으로 쏜다: 조준 계산과 같은 중력을 쓴다
		gravity = Projectile.artilleryGravity(gravity, toVec(body.Position), toVec(target), cfg.Targeting.StraightRange)
	end
	local now = serverNow()
	local cache = s.probeCache
	if
		cache ~= nil
		and cache.Yaw == yaw
		and cache.Pitch == pitch
		and cache.Gravity == gravity
		and cache.Frame == frame
		and now - cache.At < reticle.ProbeRefreshSeconds
	then
		return cache.Point -- 포신·차체가 그대로다: 몇 십 번의 레이캐스트를 다시 하지 않는다
	end
	local localDirection = VehicleWeapon.dirOf(yaw, pitch)
	local worldDirection = frame:VectorToWorldSpace(fromVec(localDirection))
	local pivot, localMuzzle = VehicleGeometry.muzzle(
		vehicle,
		pivotOf(mount),
		fromVec(VehicleWeapon.muzzleLocal(mount, localDirection)),
		yaw,
		pitch
	)
	if not s.rayFresh then
		prepareRayParams(s, vehicle)
	end
	local muzzle =
		VehicleGeometry.clearMuzzle(frame:PointToWorldSpace(pivot), frame:PointToWorldSpace(localMuzzle), s.rayParams)
	local spec = VehicleWeapon.projectileSpec(cfg, toVec(muzzle), toVec(worldDirection), nil)
	if spec == nil then
		return nil
	end
	spec.Gravity = gravity
	local params = s.rayParams
	local point = GunReticle.impactPoint(
		Projectile,
		spec,
		reticle.ProbeStep,
		reticle.ProbeMaxSegments,
		reticle.ProbeRefine,
		function(start, finish)
			local from = fromVec(start)
			local offset = fromVec(finish) - from
			local result = if offset.Magnitude > 0 then workspace:Raycast(from, offset, params) else nil
			return if result ~= nil then toVec(result.Position) else nil
		end
	)
	local result = fromVec(point)
	s.probeCache = { Yaw = yaw, Pitch = pitch, Frame = frame, Gravity = gravity, At = now, Point = result }
	return result
end

local function hideReticle(s: State)
	local view = s.reticleView
	if view ~= nil and s.reticleShown then
		s.reticleShown = false
		view:Render(GunReticle.blank(), s.mobile)
	end
end

-- 두 원을 갱신한다(매 프레임, 활성인 동안). 대상 좌석이 아니거나 조준을 못 만들면 숨긴다.
local function updateReticle(s: State, aim: Aim?, frozen: boolean)
	local view, cfg = s.reticleView, s.reticleCfg
	local camera = workspace.CurrentCamera
	local vehicle = s.vehicle
	local body = if vehicle ~= nil then vehicle.PrimaryPart else nil
	if
		view == nil
		or cfg == nil
		or camera == nil
		or vehicle == nil
		or body == nil
		or aim == nil
		or not reticleApplies(s)
	then
		hideReticle(s)
		return
	end
	local size = camera.ViewportSize
	local pointer = AimPointer.position(camera, s.config.DesktopControls, s.mobile)
	local yaw, pitch = barrelAngles(s, vehicle)
	local barrel = nil
	local point = probeBarrel(s, vehicle, body, yaw, pitch, aim.Target)
	if point ~= nil then
		local screen = camera:WorldToViewportPoint(point)
		barrel = { x = screen.X, y = screen.Y, Behind = screen.Z <= 0 }
	end
	local vm = GunReticle.compute({
		Active = true,
		Target = { x = pointer.X, y = pointer.Y },
		Barrel = barrel,
		Screen = { w = size.X, h = size.Y },
		Limited = GunReticle.limited(aim.Clamped, yaw, pitch, aim.Yaw, aim.Pitch, cfg.LimitTolerance),
		FreeLook = frozen,
		Cfg = cfg,
	})
	s.reticleShown = vm.Visible
	view:Render(vm, s.mobile)
end

-- 조준 결과를 반영한다. 포탑이 조준점에 닿을 때까지 Vehicle.Aim 을 정해진 간격으로 전송한다.
local function updateBombImpact(s: State, now: number): boolean
	local vehicle, cfg, view = s.vehicle, s.wcfg, s.view
	local body = if vehicle then vehicle.PrimaryPart else nil
	local info = if s.weaponId then (VehicleWeaponsData.Info :: any)[s.weaponId] else nil
	local dropping = body ~= nil and cfg ~= nil and info ~= nil and info.Release == "Drop"
	if not dropping then
		if s.bombPredictionAt ~= -math.huge and view ~= nil then
			view:ShowBombImpact(nil, false)
		end
		s.bombImpact = nil
		s.bombPredictionAt = -math.huge
		return false
	end
	if body and vehicle and now - s.bombPredictionAt >= s.client.BombPredictionInterval then
		s.bombPredictionAt = now
		local frame, mount = body.CFrame, cfg.Mount
		local drop = VehicleWeapon.dirOf(0, mount.ConeAxisPitch)
		local pivot = frame:PointToWorldSpace(VehicleGeometry.point(vehicle, pivotOf(mount)))
		local muzzle =
			frame:PointToWorldSpace(VehicleGeometry.point(vehicle, fromVec(VehicleWeapon.muzzleLocal(mount, drop))))
		local params = s.rayParams
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = aimExclusions(s, vehicle)
		params.IgnoreWater = s.projectile.Collision.IgnoreWater == true
		local origin = VehicleGeometry.clearMuzzle(pivot, muzzle, params)
		local direction = frame:VectorToWorldSpace(fromVec(drop))
		local spec =
			VehicleWeapon.projectileSpec(cfg, toVec(origin), toVec(direction), toVec(body.AssemblyLinearVelocity))
		if spec then
			local hit = Projectile.firstContact(spec, s.client.BombPredictionStep, function(start, finish)
				local from = fromVec(start)
				local offset = fromVec(finish) - from
				local result = if offset.Magnitude > 0 then workspace:Raycast(from, offset, params) else nil
				return if result then toVec(result.Position) else nil
			end)
			s.bombImpact = if hit then fromVec(hit) else nil
		end
	end
	if view then
		view:ShowBombImpact(s.bombImpact, true)
	end
	return true
end

local function applyAim(s: State, aim: Aim, now: number)
	if aim.Clamped ~= s.aimLimited then
		s.aimLimited = aim.Clamped
		s.dirty = true
	end
	if
		not s.isTurret
		or s.role ~= "Driver"
		or s.vehicle == nil
		or s.vehicle:GetAttribute("CoordinateFirePending") == true
	then
		return
	end
	local entry = s.entries[s.vehicle]
	local rate = VehicleDynamics.turretRate(s.config.VehicleDynamics, s.vehicleId)
	if not rate and entry ~= nil and entry.Rig ~= nil then
		entry.Rig:SetTarget(aim.Yaw, aim.Pitch, true)
	end
	if now - s.aimSentAt < s.client.AimSendInterval then
		return
	end
	local epsilon = s.vehicleCfg.TurretAttrEpsilon
	local lastYaw, lastPitch = s.aimSentYaw, s.aimSentPitch
	if rate then
		lastYaw = readNumber(s.vehicle, Names.Attr.TurretYaw, 0)
		lastPitch = readNumber(s.vehicle, Names.Attr.TurretPitch, 0)
	end
	if
		lastYaw ~= nil
		and lastPitch ~= nil
		and not VehicleWeapon.angleChanged(aim.Yaw, lastYaw, epsilon)
		and math.abs(aim.Pitch - lastPitch) <= epsilon
	then
		return
	end
	s.aimSentAt = now
	s.aimSentYaw, s.aimSentPitch = aim.Yaw, aim.Pitch
	Net.fireServer(Names.Remote.VehicleAim, aim.Dir)
end

local function startReloadLocal(s: State, now: number): boolean
	local slot, cfg = currentSlot(s), s.wcfg
	if slot == nil or cfg == nil then
		return false
	end
	local code, updated = WeaponRules.startReload(cfg, slot, now)
	setCurrentSlot(s, updated)
	if code ~= WeaponRules.Code.Ok then
		return false
	end
	s.reloadAsked[s.activeSlot] = now
	s.dirty = true
	return true
end

-- 발사 한 번(예측 + 서버에 의도 전송 + 로컬 표시). 쏘지 못하면 false.
local function tryShoot(s: State, now: number): boolean
	local slot, cfg = currentSlot(s), s.wcfg
	if not s.active or slot == nil or cfg == nil then
		return false
	end
	local prep = s.config.FirePreparation
	local profile = if prep ~= nil and s.vehicleId ~= nil then prep.Vehicles[s.vehicleId] else nil
	if profile ~= nil and s.vehicle ~= nil and s.vehicle:GetAttribute("DeploymentState") ~= "Deployed" then
		return false
	end
	local targeting: any = s.controllers.TargetingController
	local mode, first, second, height = nil, nil, nil, nil
	if cfg.Targeting ~= nil and targeting ~= nil then
		mode, first, second, height = targeting.getShot(s.weaponId)
		if mode == "Pending" then
			return false
		end
	end
	local code, updated = WeaponRules.tryFire(cfg, slot, now, s.client.FireTolerance)
	if code ~= WeaponRules.Code.Ok then
		setCurrentSlot(s, updated) -- 실패해도 시간 경과(재장전 완료)는 반영한다
		return false
	end
	local aim = computeAim(s)
	if aim == nil then
		setCurrentSlot(s, WeaponRules.update(cfg, slot, now)) -- 쏘지 못했으니 발사 예측은 하지 않는다(시간 경과만 반영)
		return false
	end
	setCurrentSlot(s, updated)
	applyAim(s, aim, now)

	s.fireSeq += 1
	s.fireSlots[s.fireSeq] = s.activeSlot
	local direct = mode == nil or mode == "Direct"
	local pointerShot = direct and cfg.Targeting ~= nil and (cfg.Targeting.HighArc or profile ~= nil)
	if pointerShot then
		Net.fireServer(Names.Remote.VehicleFire, s.activeSlot, aim.Dir, now, s.fireSeq, "Pointer", aim.Target)
	elseif direct then
		Net.fireServer(Names.Remote.VehicleFire, s.activeSlot, aim.Dir, now, s.fireSeq)
	elseif mode == "Coordinate" and workspace.CurrentCamera ~= nil then
		local frame = workspace.CurrentCamera.CFrame
		Net.fireServer(
			Names.Remote.VehicleFire,
			s.activeSlot,
			frame.LookVector,
			now,
			s.fireSeq,
			mode,
			first,
			second,
			height,
			frame.Position
		)
	else
		Net.fireServer(Names.Remote.VehicleFire, s.activeSlot, aim.Dir, now, s.fireSeq, mode, first, second, height)
	end

	-- 로컬 즉시 표시: 투사체(포구 추정에서 탄속으로)·포구 섬광·카메라 반동
	local projectileController: any = s.controllers.ProjectileController
	local release = (VehicleWeaponsData.Info :: any)[s.weaponId].Release
	if
		direct
		and not pointerShot
		and not (cfg.WaitForAlignment and VehicleDynamics.turretRate(s.config.VehicleDynamics, s.vehicleId))
		and profile == nil
		and release ~= "Drop"
		and projectileController ~= nil
		and type(projectileController.spawnLocal) == "function"
	then
		local p = cfg.Projectile
		local direction, muzzle = aim.Dir, aim.Muzzle
		local vehicle = s.vehicle
		local body = if vehicle then vehicle.PrimaryPart else nil
		if s.isTurret and vehicle and body and VehicleDynamics.turretRate(s.config.VehicleDynamics, s.vehicleId) then
			local yaw = readNumber(vehicle, Names.Attr.TurretYaw, 0)
			local pitch = readNumber(vehicle, Names.Attr.TurretPitch, 0)
			local localDirection = VehicleWeapon.dirOf(yaw, pitch)
			direction = body.CFrame:VectorToWorldSpace(fromVec(localDirection))
			local pivot, localMuzzle = VehicleGeometry.muzzle(
				vehicle,
				pivotOf(cfg.Mount),
				fromVec(VehicleWeapon.muzzleLocal(cfg.Mount, localDirection)),
				yaw,
				pitch
			)
			muzzle = VehicleGeometry.clearMuzzle(
				body.CFrame:PointToWorldSpace(pivot),
				body.CFrame:PointToWorldSpace(localMuzzle),
				s.rayParams
			)
		end
		projectileController.spawnLocal({
			Seq = s.fireSeq,
			WeaponId = s.weaponId,
			Origin = muzzle,
			Velocity = direction * p.Speed,
			Gravity = shotGravityOf(s, s.weaponId, cfg),
			Lifetime = p.Lifetime,
		})
		local fx = if type(projectileController.getFx) == "function" then projectileController.getFx() else nil
		if fx ~= nil then
			fx:Flash(muzzle)
		end
	end
	kickRecoil(s)

	-- 탄창이 비면 서버가 자동 재장전을 시작한다(같은 규칙을 예측)
	if s.vehicleCfg.AutoReloadWhenEmpty == true and WeaponRules.needsAutoReload(updated) then
		startReloadLocal(s, now)
	end
	s.dirty = true
	return true
end

----------------------------------------------------------------------
-- 입력 해석
----------------------------------------------------------------------

-- 입력을 받아들일 수 있는 상태인가: 활성이고, 다른 UI 가 처리한 입력이 아니고, 텍스트 칸(채팅 등)에 포커스가 없다.
local function canAct(s: State, gameProcessed: boolean): boolean
	return not s.destroyed
		and s.active
		and not s.player:GetAttribute(Names.Attr.DevToolsInputActive)
		and not gameProcessed
		and not textBoxFocused()
end

-- 발사 시작(마우스 누름·발사 버튼 누름). Auto 는 이후 Heartbeat 가 이어서 쏘고, Semi 는 이 한 번뿐이다.
local function beginFire(s: State)
	s.firing = true
	tryShoot(s, serverNow())
end

local function requestReload(s: State)
	if startReloadLocal(s, serverNow()) then
		Net.fireServer(Names.Remote.VehicleReload, s.activeSlot)
	end
end

local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if not canAct(s, gameProcessed) then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		beginFire(s)
	elseif input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == s.reloadKey then
		requestReload(s)
	end
end

local function onInputEnded(s: State, input: InputObject)
	-- 뗌은 막지 않는다(채팅을 열면서 놓아도 연사가 멈춰야 한다)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		s.firing = false
	end
end

----------------------------------------------------------------------
-- 활성 판정(운전석 + 무기 있는 차량)
----------------------------------------------------------------------

type ActiveContext = {
	Vehicle: Model,
	Role: string,
	VehicleId: string,
	WeaponId: string, -- 슬롯 1 의 무기 ID
	Cfg: any, -- 슬롯 1 의 설정
	Defs: { SlotDef }, -- 모든 슬롯(번호 순)
	WeaponKey: string, -- 슬롯별 무기 ID 를 이은 값
}

-- 이 차량의 모든 무기 슬롯 정의(Data/Vehicles.Info[ID].Weapons 순서, 슬롯 번호는 1 부터 연속). 정적 무기가 없는 차량은 차량 Model 의 Attr MountedWeapon(10b 거치 무기)이 슬롯 1 이다
-- (VehicleWeapon.weaponsOfMounted). 설정이 없는 무기가 있으면 nil.
local function slotDefsOf(s: State, vehicleId: string, mountedWeaponId: string?): ({ SlotDef }?, string)
	local defs: { SlotDef } = {}
	local ids: { string } = {}
	for _, entry in VehicleWeapon.weaponsOfMounted(VehiclesData, vehicleId, mountedWeaponId) do
		local cfg = weaponConfig(s, entry.WeaponId)
		if cfg == nil then
			Log.error(LOG_TAG, "Config.VehicleWeapons 에 설정이 없는 무기다: %s", entry.WeaponId)
			return nil, ""
		end
		local weaponData = VehicleWeaponsData.Info[entry.WeaponId]
		defs[entry.Slot] =
			{ WeaponId = entry.WeaponId, Cfg = cfg, IsTurret = weaponData ~= nil and weaponData.Turret == true }
		ids[entry.Slot] = entry.WeaponId
	end
	return defs, table.concat(ids, ",")
end

-- 지금 내가 쏠 수 있는 자리(운전석·무기 있는 차량)인가. 아니면 nil. 판정은 순수 규칙 VehicleWeaponHudState.compute 의 "보임" 과 같다.
local function readContext(s: State): ActiveContext?
	local seat, vehicle = seatedVehicle(s.player)
	if seat == nil or vehicle == nil then
		return nil
	end
	local role = readString(seat, Names.Attr.VehicleSeatRole)
	local vehicleId = readString(vehicle, Names.Attr.VehicleId)
	if role == nil or vehicleId == nil then
		return nil
	end
	local mountedWeaponId = readString(vehicle, Names.Attr.MountedWeapon) -- 10b 거치 무기(없으면 nil)
	local weaponId = VehicleWeapon.weaponAtMounted(VehiclesData, vehicleId, mountedWeaponId, PRIMARY_SLOT)
	if weaponId == nil then
		return nil
	end
	local cfg = weaponConfig(s, weaponId)
	if cfg == nil then
		Log.error(LOG_TAG, "Config.VehicleWeapons 에 설정이 없는 무기다: %s", weaponId)
		return nil
	end
	local visible = VehicleWeaponHudState.compute({
		Role = role,
		WeaponId = weaponId,
		Mag = nil,
		Reserve = nil,
		ReloadEndsAt = nil,
		Now = serverNow(),
		Bloom = 0,
		AimLimited = false,
		IsTouch = s.mobile,
		DriverOnly = s.vehicleCfg.DriverOnly == true,
		WeaponCfg = cfg,
		Ui = s.config.Ui.VehicleWeaponHud,
		Strings = s.config.Strings,
	}).Visible
	if not visible then
		return nil
	end
	local defs, weaponKey = slotDefsOf(s, vehicleId, mountedWeaponId)
	if defs == nil or defs[PRIMARY_SLOT] == nil then
		return nil
	end
	return {
		Vehicle = vehicle,
		Role = role,
		VehicleId = vehicleId,
		WeaponId = weaponId,
		Cfg = cfg,
		Defs = defs,
		WeaponKey = weaponKey,
	}
end

local function deactivate(s: State)
	if not s.active then
		return
	end
	if s.view and s.bombPredictionAt ~= -math.huge then
		s.view:ShowBombImpact(nil, false)
	end
	s.bombImpact = nil
	s.bombPredictionAt = -math.huge
	local vehicle = s.vehicle
	s.active = false
	s.token += 1
	cancelRetry(s)
	s.firing = false
	hideReticle(s)
	GunReticle.resetFreeLook(s.freeLook)
	s.touchFreeLook = false
	s.probeCache = nil
	s.slots = {}
	s.gotState = false
	s.reloadAsked = {}
	s.aimLimited = false
	s.aimSentAt = -math.huge
	s.aimSentYaw, s.aimSentPitch = nil, nil
	s.vehicle, s.role, s.vehicleId, s.weaponKey = nil, nil, nil, nil
	s.defs = {}
	selectSlot(s, PRIMARY_SLOT) -- 활성 해제에서 슬롯은 1 로(defs 가 비어 무기·설정은 비워진다)
	unbindRecoil(s)
	-- 내려도 그 차량의 포탑은 서버 각도로 돌아간다(부드럽게)
	local entry = if vehicle ~= nil then s.entries[vehicle] else nil
	if entry ~= nil then
		followAttributes(s, entry, false)
	end
	s.dirty = true
	syncHeartbeat(s)
	render(s, serverNow()) -- 숨김 상태
end

local function activate(s: State, context: ActiveContext)
	s.active = true
	s.token += 1
	s.vehicle, s.role, s.vehicleId, s.weaponKey = context.Vehicle, context.Role, context.VehicleId, context.WeaponKey
	s.defs = context.Defs
	selectSlot(s, PRIMARY_SLOT) -- 차량이 바뀌면 활성 슬롯은 1 에서 시작한다
	s.slots, s.gotState, s.reloadAsked, s.firing = {}, false, {}, false
	GunReticle.resetFreeLook(s.freeLook)
	s.touchFreeLook = false
	s.probeCache = nil
	s.aimLimited = false
	s.aimSentAt = -math.huge
	s.aimSentYaw, s.aimSentPitch = nil, nil
	s.dirty = true
	syncHeartbeat(s)
	requestState(s)
	render(s, serverNow())
end

-- 좌석·차량이 바뀌었을 수 있다: 활성 여부를 다시 판정해서 맞춘다.
local function evaluate(s: State)
	if s.destroyed then
		return
	end
	local _, seated = seatedVehicle(s.player)
	if seated ~= s.watched then
		s.watched = seated
		s.vehicleJanitor:Cleanup()
		if seated ~= nil then
			-- 차량 Attribute 가 좌석보다 늦게 오는 경우(스트리밍)를 위해 VehicleId 변경을 지켜본다
			s.vehicleJanitor:Add(seated:GetAttributeChangedSignal(Names.Attr.VehicleId):Connect(function()
				evaluate(s)
			end))
			-- 거치 무기(10b)가 늦게 복제되거나 바뀌는 경우도 같다
			s.vehicleJanitor:Add(seated:GetAttributeChangedSignal(Names.Attr.MountedWeapon):Connect(function()
				evaluate(s)
			end))
		end
	end
	local context = readContext(s)
	if context == nil then
		deactivate(s)
		return
	end
	if s.active and s.vehicle == context.Vehicle and s.weaponKey == context.WeaponKey and s.role == context.Role then
		return
	end
	deactivate(s)
	activate(s, context)
end

-- 내 캐릭터가 바뀌었다(또는 처음): 그 Humanoid 의 좌석 변화를 지켜본다.
local function bindHumanoid(s: State, humanoid: Humanoid)
	s.characterJanitor:Add(humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
		evaluate(s)
	end))
	s.characterJanitor:Add(humanoid.Seated:Connect(function()
		evaluate(s)
	end))
end

local function bindCharacter(s: State)
	s.characterJanitor:Cleanup()
	local character = s.player.Character
	if character ~= nil then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			bindHumanoid(s, humanoid)
		else
			-- Humanoid 가 아직 복제 전일 수 있다: 별도 스레드에서 기다렸다가 연결한다(Init 은 대기 금지)
			task.spawn(function()
				local found = character:WaitForChild("Humanoid", s.client.WaitForChildTimeout)
				if found ~= nil and found:IsA("Humanoid") and not s.destroyed and s.player.Character == character then
					bindHumanoid(s, found)
					evaluate(s)
				end
			end)
		end
	end
	evaluate(s)
end

----------------------------------------------------------------------
-- Heartbeat
----------------------------------------------------------------------

function onHeartbeat(s: State, dt: number)
	if s.destroyed then
		return
	end
	if s.active then
		local now = serverNow()
		local cfg = s.wcfg
		for index, def in s.defs do
			-- 재장전 완료 반영(활성이 아닌 슬롯의 재장전도 흐른다)
			local slot = s.slots[index]
			if slot ~= nil then
				local updated = WeaponRules.update(def.Cfg, slot, now)
				if updated ~= slot then
					s.slots[index] = updated
					s.dirty = true
				end
			end
		end

		-- 연사: 누르고 있는 동안 Auto 무기는 규칙이 허락하는 만큼 쏜다
		if s.firing then
			if not canAct(s, false) then
				s.firing = false
			elseif cfg ~= nil and cfg.FireMode == "Auto" then
				tryShoot(s, now)
			end
		end

		-- 매 프레임 조준한다(HUD 한계 표시. 포탑 무기는 Vehicle.Aim 도 — applyAim 이 포탑 무기만 처리한다)
		s.rayFresh = false
		if s.active and not updateBombImpact(s, now) then
			local aim, frozen = computeAim(s)
			if aim ~= nil then
				applyAim(s, aim, now)
			end
			updateReticle(s, aim, frozen) -- 전차·자주포: 큰 원(조준)·작은 원(포신)·자유 시점 문구
		end

		if isMobile() ~= s.mobile then
			applyLayout(s)
		end
		if s.dirty or s.animating then
			render(s, now)
		elseif s.active and s.view then
			s.view:UpdateAim()
		end
	end

	-- 돌고 있는 포탑(다른 차량 + 내렸을 때의 내 차량)
	for model in table.clone(s.moving) do
		local entry = s.entries[model]
		local rig = if entry ~= nil then entry.Rig else nil
		local rate = VehicleDynamics.turretRate(s.config.VehicleDynamics, readString(model, Names.Attr.VehicleId))
		if rig == nil or not rig:Step(dt, rate or s.client.TurretTurnRate) then
			s.moving[model] = nil
		end
	end
	syncHeartbeat(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 버튼 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupView(s: State, playerGui: Instance)
	local view = VehicleWeaponHudView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.FirePressed:Connect(function()
		if canAct(s, false) then
			beginFire(s)
		end
	end))
	s.janitor:Add(view.FireReleased:Connect(function()
		s.firing = false
	end))
	s.janitor:Add(view.ReloadPressed:Connect(function()
		if canAct(s, false) then
			requestReload(s)
		end
	end))
	if s.reticleCfg ~= nil then
		-- 전차·자주포의 두 원과 모바일 '자유 시점' 버튼(내 PlayerGui 에만 있다 = 해당 좌석 플레이어에게만 보인다)
		local reticleView = GunReticleView.new({ Parent = playerGui, Config = s.config })
		s.reticleView = reticleView
		s.janitor:Add(reticleView)
		s.janitor:Add(reticleView.FreeLookPressed:Connect(function()
			s.touchFreeLook = true
		end))
		s.janitor:Add(reticleView.FreeLookReleased:Connect(function()
			s.touchFreeLook = false
		end))
	end
	watchCamera(s)
	render(s, serverNow()) -- 접속 직후: 숨김 상태(또는 이미 탄 상태)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	cancelRetry(s)
	unbindRecoil(s)
	stopHeartbeat(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	for model in table.clone(s.entries) do
		unbindVehicle(s, model)
	end
	s.vehicleJanitor:Cleanup()
	s.characterJanitor:Cleanup()
	s.janitor:Cleanup()
	s.view = nil
	s.reticleView = nil
	if state == s then
		state = nil
	end
end

local VehicleWeaponController = {
	Name = "VehicleWeaponController",
	Priority = 71,
}

function VehicleWeaponController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "VehicleWeaponController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local projectile: any = config.Projectile
	assert(
		type(projectile) == "table"
			and type(projectile.Client) == "table"
			and type(projectile.Vehicle) == "table"
			and type(projectile.Collision) == "table",
		"VehicleWeaponController: Config.Projectile.Client·Vehicle·Collision 이 없다"
	)
	local client: any = projectile.Client
	local vehicleCfg: any = projectile.Vehicle
	for _, key in
		{
			"AimMaxDistance",
			"AimSendInterval",
			"TurretTurnRate",
			"StateRetrySeconds",
			"WaitForChildTimeout",
			"RecoilPitch",
			"RecoilRecoverPerSecond",
		}
	do
		requiredNumber(client, key, 0, "Config.Projectile.Client")
	end
	requiredNumber(client, "FireTolerance", 0, "Config.Projectile.Client")
	requiredNumber(vehicleCfg, "TurretAttrEpsilon", 0, "Config.Projectile.Vehicle")
	assert(
		type(config.VehicleWeapons) == "table"
			and type(config.Ui) == "table"
			and type(config.Ui.VehicleWeaponHud) == "table"
			and type(config.Strings) == "table"
			and type(config.Strings.VehicleWeapon) == "table",
		"VehicleWeaponController: Config.VehicleWeapons·Ui.VehicleWeaponHud·Strings.VehicleWeapon 이 없다"
	)
	-- 재장전 키: Strings.VehicleWeapon.ReloadKey 는 Enum.KeyCode 이름이다
	local reloadKeyName = config.Strings.VehicleWeapon.ReloadKey
	local found, reloadKey = pcall(function()
		return (Enum.KeyCode :: any)[reloadKeyName]
	end)
	assert(
		found and reloadKey ~= nil,
		"VehicleWeaponController: Strings.VehicleWeapon.ReloadKey 가 Enum.KeyCode 이름이 아니다"
	)

	-- 전차·자주포 포신 방향 표시(D-393): 설정이 없으면 이 기능만 없다. 자유 시점 마우스 버튼 이름은 Enum.UserInputType 이름이어야 한다.
	local reticleCfg: any = if type(config.GunReticle) == "table" and config.GunReticle.Enabled == true
		then config.GunReticle
		else nil
	local freeLookInput: any = nil
	if reticleCfg ~= nil then
		local foundInput, inputType = pcall(function()
			return (Enum.UserInputType :: any)[reticleCfg.FreeLookMouseButton]
		end)
		assert(
			foundInput and inputType ~= nil,
			"VehicleWeaponController: Config.GunReticle.FreeLookMouseButton 이 Enum.UserInputType 이름이 아니다"
		)
		freeLookInput = inputType
		assert(
			type(config.Strings.GunReticle) == "table",
			"VehicleWeaponController: Config.Strings.GunReticle 이 없다"
		)
	end

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		characterJanitor = Janitor.new(),
		vehicleJanitor = Janitor.new(),
		config = config,
		projectile = projectile,
		client = client,
		vehicleCfg = vehicleCfg,
		weapons = config.VehicleWeapons,
		controllers = ctx.Controllers,
		reloadKey = reloadKey,
		view = nil,
		reticleCfg = reticleCfg,
		reticleView = nil,
		reticleShown = false,
		freeLookInput = freeLookInput,
		freeLook = GunReticle.newFreeLook(),
		touchFreeLook = false,
		rayFresh = false,
		probeCache = nil,
		active = false,
		token = 0,
		vehicle = nil,
		watched = nil,
		role = nil,
		vehicleId = nil,
		weaponKey = nil,
		defs = {},
		activeSlot = PRIMARY_SLOT,
		weaponId = nil,
		wcfg = nil,
		isTurret = false,
		slots = {},
		snapshotSeq = -math.huge,
		gotState = false,
		reloadAsked = {},
		retryThread = nil,
		fireSeq = 0,
		fireSlots = {},
		firing = false,
		aimLimited = false,
		aimSentAt = -math.huge,
		aimSentYaw = nil,
		aimSentPitch = nil,
		rayParams = RaycastParams.new(),
		bombImpact = nil,
		bombPredictionAt = -math.huge,
		recoil = 0,
		recoilBound = false,
		mobile = isMobile(),
		dirty = true,
		animating = false,
		cameraConnection = nil,
		entries = {},
		moving = {},
		heartbeat = nil,
		started = false,
		destroyed = false,
	}
	state = s

	-- 입력
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))
	s.janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		onInputEnded(s, input)
	end))
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.DevToolsInputActive):Connect(function()
		if player:GetAttribute(Names.Attr.DevToolsInputActive) then
			s.firing = false
		end
	end))

	-- 포탑이 있는 차량(Tag.Vehicle)마다 Rig 를 붙이고 뗀다
	s.janitor:Add(CollectionService:GetInstanceAddedSignal(Names.Tag.Vehicle):Connect(function(instance: Instance)
		bindVehicle(s, instance)
	end))
	s.janitor:Add(CollectionService:GetInstanceRemovedSignal(Names.Tag.Vehicle):Connect(function(instance: Instance)
		unbindVehicle(s, instance)
	end))
	for _, instance in CollectionService:GetTagged(Names.Tag.Vehicle) do
		bindVehicle(s, instance)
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

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupView(s, playerGui)
	end
	bindCharacter(s) -- 이미 캐릭터가 있다면(접속 직후 재시작 등) 지켜보기 시작한다
end

function VehicleWeaponController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	-- 서버 이벤트(Net.* 는 클라이언트에서 리모트가 나타날 때까지 대기하므로 Init 이 아니라 Start 에서 연결한다)
	s.janitor:Add(Net.onClientEvent(Names.Remote.VehicleWeaponState, function(snapshot: any)
		adopt(s, snapshot)
	end))
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.client.WaitForChildTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 차량 무기 화면을 만들 수 없다")
		elseif not s.destroyed then
			setupView(s, playerGui)
		end
	end
	if s.destroyed then
		return
	end
	s.started = true
	if s.active and not s.gotState then
		requestState(s) -- 이미 타고 있었다: 첫 상태 조회
	end
end

-- 시험·점검용 읽기 전용 접근
function VehicleWeaponController.getView(): VehicleWeaponHudView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function VehicleWeaponController.getState(): {
	Active: boolean,
	Ticking: boolean,
	FireSeq: number,
	SnapshotSeq: number,
	Firing: boolean,
	Mag: number?,
	Reserve: number?,
	AimLimited: boolean,
	Rigs: number,
	MovingRigs: number,
	ActiveSlot: number,
	SlotCount: number,
	FreeLook: boolean,
	Reticle: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	local slot = currentSlot(s)
	local rigs, movingRigs = 0, 0
	for _, entry in s.entries do
		if entry.Rig ~= nil then
			rigs += 1
		end
	end
	for _ in s.moving do
		movingRigs += 1
	end
	return {
		Active = s.active,
		Ticking = s.heartbeat ~= nil,
		FireSeq = s.fireSeq,
		SnapshotSeq = s.snapshotSeq,
		Firing = s.firing,
		Mag = if slot ~= nil then slot.Mag else nil,
		Reserve = if slot ~= nil then slot.Reserve else nil,
		AimLimited = s.aimLimited,
		Rigs = rigs,
		MovingRigs = movingRigs,
		ActiveSlot = s.activeSlot,
		SlotCount = #s.defs,
		FreeLook = GunReticle.isFrozen(s.freeLook),
		Reticle = s.reticleShown,
	}
end

-- 활성 슬롯(6c): 지금 쏘고 재장전하는 슬롯 번호. 활성이 아니면(탑승 중이 아님) 1.
function VehicleWeaponController.getActiveSlot(): number
	local s = state
	if s == nil then
		return PRIMARY_SLOT
	end
	return s.activeSlot
end

function VehicleWeaponController.getActiveWeaponId(): string?
	local s = state
	return if s and s.active then s.weaponId else nil
end

-- 활성 슬롯을 정한다. 지금 타는 차량에 있는 슬롯 번호(정수)일 때만 바뀌고 성공(이미 그 슬롯이어도)하면 true. 활성이 아니거나 없는 번호면 false 로 아무것도 바꾸지 않는다.
-- 슬롯을 바꾸면 연사는 멈춘다(누르고 있던 입력으로 다른 무기가 나가지 않게). 서버에는 아무것도 보내지 않는다(슬롯 번호는 발사·재장전 요청이 싣는다).
function VehicleWeaponController.setActiveSlot(slot: number): boolean
	local s = state
	if s == nil or s.destroyed or not s.active then
		return false
	end
	if not Validate.integer(slot, 1) or s.defs[slot] == nil then
		return false
	end
	if slot == s.activeSlot then
		return true
	end
	selectSlot(s, slot)
	s.firing = false
	s.aimLimited = false -- 새 무기의 한계는 다음 프레임 조준이 다시 정한다
	s.dirty = true
	render(s, serverNow())
	return true
end

-- 다음(+1)·이전(-1) 슬롯으로 한 바퀴 돌린다(VehicleWeapon.cycleSlot). 돌아간 뒤의 활성 슬롯 번호를 돌려준다(슬롯이 하나뿐이거나 활성이 아니면 1).
function VehicleWeaponController.cycleSlot(step: number): number
	local s = state
	if s == nil or s.destroyed or not s.active then
		return PRIMARY_SLOT
	end
	VehicleWeaponController.setActiveSlot(VehicleWeapon.cycleSlot(#s.defs, s.activeSlot, step))
	return s.activeSlot
end

-- 항공 입력의 Space 및 터치 발사도 기존 서버 사격 검증을 통과한다.
function VehicleWeaponController.setFiring(pressed: boolean)
	local s = state
	if not s then
		return
	end
	if not pressed then
		s.firing = false
	elseif canAct(s, false) then
		beginFire(s)
	end
end

return VehicleWeaponController
