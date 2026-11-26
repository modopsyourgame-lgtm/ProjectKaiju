--!strict
-- [Roblox · 클라이언트] 전투 컨트롤러 (Priority 62).
-- 하는 일: 입력(PC 마우스·키보드, 모바일 버튼)을 받아 "발사 의도"만 서버에 보낸다. 조준은 화면 가운데 카메라 레이로 방향(단위 벡터)을 만들어 보내고,
--          탄약은 순수 규칙 WeaponRules 로 "예측"한 뒤 서버 스냅샷(Combat.State)이 오면 서버 값으로 정정한다(미확인 발사 수 = 보낸 seq - 스냅샷의 LastFireSeq).
--          화면 상태는 순수 규칙 CombatUiState.compute 로 계산해 View(CombatHudView)에 그려 달라고 하고, 로컬 사격 이펙트·타인의 사격 이펙트는 CombatFx 가 그린다.
-- 하지 않는 일: 피해·명중·탄약 확정·포인트(전부 서버). 클라이언트가 서버에 보내는 것은 (슬롯 번호, 방향, 시각, 발사 번호) 뿐이고 원점·맞은 대상·피해량은 없다.
--          서버가 거절한 발사도 발사 번호는 소비되므로 LastFireSeq 로 자연히 정정된다.
-- 외부에 공개하는 함수는 없다(getView/getFx 는 시험·점검용 읽기 전용). 계약: docs/stages/stage-4.md §3.9·§6.
--
-- 입력 규칙: 살아 있을 때(Player Attribute SpawnPhase == "Alive")만, gameProcessed 가 아니고 채팅 같은 텍스트 칸에 포커스가 없을 때만 받아들인다(canAct 한 곳).
--   PC: 마우스 왼쪽 누름 = 발사(Auto 는 누르고 있는 동안 연사, Semi 는 누를 때마다 한 번), R = 재장전, 숫자 키 = 슬롯, 휠 = 이전/다음 슬롯.
--   모바일: View 의 버튼 신호(발사 누르고 있기·재장전·교체·슬롯 탭). 카메라는 Roblox 기본 터치 카메라.
-- 수명주기: Init 에서 View·Fx 를 만들고(PlayerGui 가 이미 있을 때. 없으면 Start 가 기다려서) 이벤트·입력·Heartbeat 를 연결한다(대기 금지).
--   Start 에서 Combat.GetState 로 첫 스냅샷을 받을 때까지 StateRetrySeconds 간격으로 재시도한다(서버가 아직 준비 전이거나 호출 제한이어도 멈추지 않는다).
-- 갱신은 변경이 있을 때(스냅샷·입력·히트·화면 크기)와 움직이는 것이 있을 때(재장전 막대·히트 마커 수명·연사 퍼짐 회복)만 한다. Heartbeat 연결은 이 컨트롤러에 하나뿐이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Ballistics = require(Shared:WaitForChild("Logic"):WaitForChild("Ballistics"))
local BallisticRules = require(Shared:WaitForChild("Logic"):WaitForChild("BallisticRules"))
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local InfantryRocket = require(Shared:WaitForChild("Logic"):WaitForChild("InfantryRocket"))
local MonsterHudState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterHudState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local WeaponRules = require(Shared:WaitForChild("Logic"):WaitForChild("WeaponRules"))
local WeaponRegistry = require(Shared:WaitForChild("EquipmentData")).Rifles
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local AimPointer = require(Shared:WaitForChild("Util"):WaitForChild("AimPointer"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local CombatHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("CombatHudView"))
local CombatFx = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("CombatFx"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

-- 서버 스냅샷(Combat.State)을 검사해서 복사한 것
type SlotInfo = { WeaponId: string, Source: string, Mag: number, Reserve: number, ReloadEndsAt: number? }
type Snap = {
	Seq: number,
	LastFireSeq: number,
	Equipped: number?,
	Slots: { SlotInfo },
	ServerTime: number,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	config: any, -- 집계 Config
	combat: any, -- Config.Combat
	client: any, -- Config.Combat.Client
	weapons: any, -- Config.Weapons
	controllers: { [string]: any }, -- ctx.Controllers(ProjectileController.spawnLocal 로 로켓 로컬 탄을 보여 준다, D-398)
	view: CombatHudView.View?,
	fx: CombatFx.Fx?,
	snapshot: Snap?, -- 마지막으로 채택한 서버 스냅샷
	snapshotSeq: number, -- 채택한 가장 큰 Seq(더 작거나 같은 것은 낡은 것이라 버린다)
	slots: { [number]: WeaponRules.Slot }, -- 예측 슬롯(발사 간격·퍼짐·재장전 같은 클라이언트 쪽 상태)
	equipped: number?, -- 예측한 장착 슬롯
	equipAskedAt: number?, -- 장착을 요청한 서버 시각(스냅샷이 그보다 먼저 만든 것이면 내 선택을 유지)
	reloadAskedAt: { [number]: number }, -- 슬롯별 재장전을 요청한 서버 시각(같은 이유)
	fireSeq: number, -- 지금까지 보낸 발사 번호
	hit: CombatUiState.HitMarker?,
	firing: boolean, -- 발사 버튼을 누르고 있다
	alive: boolean,
	mobile: boolean,
	dirty: boolean, -- 다음 Heartbeat 에서 화면을 다시 계산해야 한다
	animating: boolean, -- 시간이 흐르면 저절로 바뀌는 것(재장전·마커·퍼짐)이 있어 매 프레임 다시 계산한다
	moving: boolean, -- 클라이언트 추정 "이동 중"(퍼짐 가산)
	recoil: number, -- 지금 카메라에 덧씌우는 시각 반동(도)
	recoilRate: number, -- 반동이 돌아오는 속도(도/초)
	recoilBound: boolean,
	recoilCamera: Camera?,
	recoilBase: CFrame?,
	recoilFrame: CFrame?,
	gotState: boolean, -- 첫 스냅샷을 받았다(재시도 중단)
	retryThread: thread?, -- Start 의 첫 스냅샷 재시도 루프(대기 중일 수 있다)
	rayParams: RaycastParams,
	cameraConnection: RBXScriptConnection?,
	keySlots: { [any]: number }, -- 숫자 키 → 슬롯 번호
	destroyed: boolean,
}

local LOG_TAG = "Combat"
local RECOIL_BIND_NAME = "CombatRecoil"
local RECOIL_RESTORE_BIND_NAME = "CombatRecoilRestore"

-- 클라이언트의 발사 허용 오차: 서버(FireIntervalTolerance)보다 느슨하지 않게 0. 지터는 서버 쪽 여유가 흡수한다.
local CLIENT_FIRE_TOLERANCE = 0

-- 숫자 키 이름(KeyCode.One ...). 슬롯 번호 = 순서. 실제로 쓰는 것은 Config.Combat.MaxSlots 개까지다.
local NUMBER_KEY_NAMES = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }

-- 반동 덧씌우기를 카메라 갱신(Enum.RenderPriority.Camera) 바로 뒤에 두는 간격. 우선순위 값은 정수이고 클수록 늦게 실행된다.
local RENDER_PRIORITY_AFTER_CAMERA = 1
-- Enum 값을 읽을 수 없을 때(시험 환경)의 카메라 우선순위
local FALLBACK_CAMERA_PRIORITY = 200

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

local function requiredNumber(table_: any, key: string, minimum: number, label: string): number
	local value = table_[key]
	assert(
		Validate.number(value, minimum),
		"CombatController: " .. label .. "." .. key .. " 는 " .. tostring(minimum) .. " 이상의 숫자여야 한다"
	)
	return value :: number
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI(발사·재장전·교체 버튼)를 켤지 판정한다: 터치가 가능하면 키보드·마우스 연결 여부와 관계없이 표시.
-- 블루투스 입력 장치를 붙여도 화면의 터치 조작은 유지한다.
-- 키보드·마우스 입력도 함께 지원한다. CombatHudView.computeScale 도 같은 규칙.
local function isMobile(): boolean
	return UserInputService.TouchEnabled
end

local function textBoxFocused(): boolean
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function toVec(v: Vector3): Ballistics.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

local function fromVec(v: Ballistics.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

-- 카메라 갱신 바로 뒤의 렌더 우선순위
local function recoilPriority(): number
	local item: any = Enum.RenderPriority.Camera
	if typeof(item) == "EnumItem" then
		return item.Value + RENDER_PRIORITY_AFTER_CAMERA
	end
	return FALLBACK_CAMERA_PRIORITY + RENDER_PRIORITY_AFTER_CAMERA
end

-- 장착한 슬롯과 그 무기 설정(없으면 nil)
local function equippedSlot(s: State): (WeaponRules.Slot?, any?)
	local index = s.equipped
	if index == nil then
		return nil, nil
	end
	local slot = s.slots[index]
	if slot == nil then
		return nil, nil
	end
	return slot, s.weapons[slot.WeaponId]
end

-- 첫 스냅샷 재시도 루프가 대기 중이면 깨우지 않고 끝낸다(자기 자신은 건드리지 않는다).
local function cancelRetry(s: State)
	local thread = s.retryThread
	s.retryThread = nil
	if thread ~= nil and thread ~= coroutine.running() then
		task.cancel(thread)
	end
end

-- 아직 서버가 처리 확인(LastFireSeq)을 하지 않은 내 발사 수. 서버가 거절한 발사도 번호는 소비되므로 이 값이 줄어드는 것이 곧 정정이다.
local function pendingShots(s: State): number
	local snapshot = s.snapshot
	if snapshot == nil then
		return 0
	end
	return math.max(0, s.fireSeq - snapshot.LastFireSeq)
end

----------------------------------------------------------------------
-- 서버 스냅샷 채택(예측 정정)
----------------------------------------------------------------------

-- 리모트로 온 값은 믿지 않는다: 모양을 검사하고 복사한다. 이상하면 nil.
local function cleanSnapshot(raw: any): Snap?
	if type(raw) ~= "table" or not Validate.finite(raw.Seq) or not Validate.number(raw.LastFireSeq, 0) then
		return nil
	end
	if type(raw.Slots) ~= "table" or not Validate.finite(raw.ServerTime) then
		return nil
	end
	local slots: { SlotInfo } = {}
	for index, entry in raw.Slots do
		if
			not Validate.integer(index, 1)
			or type(entry) ~= "table"
			or not Validate.string(entry.WeaponId, nil, 1)
			or not Validate.string(entry.Source, nil, 1)
			or not Validate.number(entry.Mag, 0)
			or not Validate.number(entry.Reserve, 0)
			or (entry.ReloadEndsAt ~= nil and not Validate.finite(entry.ReloadEndsAt))
		then
			return nil
		end
		slots[index] = {
			WeaponId = entry.WeaponId,
			Source = entry.Source,
			Mag = entry.Mag,
			Reserve = entry.Reserve,
			ReloadEndsAt = entry.ReloadEndsAt,
		}
	end
	if #slots ~= #raw.Slots then
		return nil -- 번호에 빈틈이 있다
	end
	local equipped = raw.Equipped
	if equipped ~= nil and not Validate.integer(equipped, 1, #slots) then
		return nil
	end
	return {
		Seq = raw.Seq,
		LastFireSeq = raw.LastFireSeq,
		Equipped = equipped,
		Slots = slots,
		ServerTime = raw.ServerTime,
	}
end

-- 새 스냅샷을 서버 값으로 채택한다(Seq 가 더 클 때만). 예측 슬롯을 서버 값 + 미확인 발사 수로 다시 만든다.
local function adopt(s: State, raw: any): boolean
	local snap = cleanSnapshot(raw)
	if snap == nil then
		Log.warn(LOG_TAG, "형식이 이상한 무기 상태를 버렸다")
		return false
	end
	if snap.Seq <= s.snapshotSeq then
		return false
	end
	local now = serverNow()
	local previousEquipped = s.equipped
	local previousSlots = s.slots

	-- 서버가 아직 모르는 내 장착 요청이면(스냅샷이 요청보다 먼저 만들어졌다) 내 선택을 유지한다.
	local equipped = snap.Equipped
	local askedAt = s.equipAskedAt
	if
		askedAt ~= nil
		and askedAt > snap.ServerTime
		and (previousEquipped == nil or previousEquipped <= #snap.Slots)
	then
		equipped = previousEquipped
	else
		s.equipAskedAt = nil
	end

	-- 서버가 처리한 발사는 서버 탄창에 이미 들어 있고, 나머지(미확인)는 장착 슬롯 탄창에서 뺀다.
	s.snapshot = snap
	s.snapshotSeq = snap.Seq
	local pending = pendingShots(s)

	local rebuilt: { [number]: WeaponRules.Slot } = {}
	for index, info in snap.Slots do
		local cfg = s.weapons[info.WeaponId]
		if cfg ~= nil then
			local old = previousSlots[index]
			local sameWeapon = old ~= nil and old.WeaponId == info.WeaponId
			local slot =
				table.clone(if sameWeapon and old ~= nil then old else WeaponRules.newSlot(cfg, info.WeaponId, now))
			slot.Mag = if index == equipped then CombatUiState.displayMag(info.Mag, pending) else info.Mag
			slot.Reserve = info.Reserve
			local endsAt = info.ReloadEndsAt
			local askedReload = s.reloadAskedAt[index]
			if
				endsAt == nil
				and sameWeapon
				and old ~= nil
				and old.ReloadEndsAt ~= nil
				and askedReload ~= nil
				and askedReload > snap.ServerTime
			then
				endsAt = old.ReloadEndsAt -- 내 재장전 요청이 서버에 닿기 전의 스냅샷: 예측을 유지
			end
			slot.ReloadEndsAt = endsAt
			-- 서버가 정한 새 장착(스폰·다른 곳에서 바뀜)이면 장착 대기를 적용한다
			if index == equipped and (index ~= previousEquipped or not sameWeapon) then
				slot = WeaponRules.onEquip(cfg, slot, now)
			end
			rebuilt[index] = slot
		end
	end
	for index, askedReload in s.reloadAskedAt do
		if askedReload <= snap.ServerTime then
			s.reloadAskedAt[index] = nil
		end
	end
	s.slots = rebuilt
	s.equipped = equipped
	s.gotState = true
	cancelRetry(s)
	s.dirty = true
	return true
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

-- 현재 연사 퍼짐(도)과 쌓인 연사 퍼짐(도). 무기가 없으면 둘 다 0.
local function currentSpread(s: State, now: number): (number, number)
	local slot, cfg = equippedSlot(s)
	if slot == nil or cfg == nil then
		return 0, 0
	end
	local bloom = WeaponRules.currentBloom(cfg, slot, now)
	return Ballistics.currentSpread(cfg, bloom, s.moving), bloom
end

-- 서버 스냅샷에 내 예측(장착·재장전)과 시간 경과(재장전 완료)를 덧씌운 HUD 용 스냅샷
local function hudSnapshot(s: State, now: number): CombatUiState.Snapshot?
	local snap = s.snapshot
	if snap == nil then
		return nil
	end
	local pending = pendingShots(s)
	local slots: { CombatUiState.SlotView } = {}
	for index, info in snap.Slots do
		local mine = s.slots[index]
		local endsAt = if mine ~= nil then mine.ReloadEndsAt else info.ReloadEndsAt
		local mag, reserve = info.Mag, info.Reserve
		local cfg = s.weapons[info.WeaponId]
		if endsAt ~= nil and now >= endsAt and cfg ~= nil then
			-- 재장전 시간이 지났다: 서버의 새 스냅샷이 오기 전에도 같은 규칙으로 완료를 보여 준다.
			-- 재장전은 미확인 발사를 뺀 탄창에서 시작하므로 먼저 빼고 완료한 뒤, compute 가 다시 빼는 만큼 더해 둔다.
			local owed = if index == s.equipped then pending else 0
			local done = WeaponRules.update(cfg, {
				WeaponId = info.WeaponId,
				Mag = CombatUiState.displayMag(mag, owed),
				Reserve = reserve,
				ReloadEndsAt = endsAt,
				LastFireAt = -math.huge,
				ReadyAt = 0,
				Bloom = 0,
				BloomAt = now,
			}, now)
			mag, reserve, endsAt = done.Mag + owed, done.Reserve, done.ReloadEndsAt
		end
		slots[index] =
			{ WeaponId = info.WeaponId, Source = info.Source, Mag = mag, Reserve = reserve, ReloadEndsAt = endsAt }
	end
	return { Seq = snap.Seq, LastFireSeq = snap.LastFireSeq, Equipped = s.equipped, Slots = slots }
end

local function render(s: State, now: number)
	local view = s.view
	if view == nil or s.destroyed then
		return
	end
	local spread, bloom = currentSpread(s, now)
	local vm = CombatUiState.compute({
		Ui = s.config.Ui.Combat,
		Combat = s.combat,
		Weapons = s.weapons,
		Registry = WeaponRegistry,
		Strings = s.config.Strings,
	}, {
		Snapshot = hudSnapshot(s, now),
		PendingShots = pendingShots(s),
		Alive = s.alive,
		Now = now,
		Hit = s.hit,
		Mobile = s.mobile,
		Spread = spread,
	})
	view:Render(vm)
	s.dirty = false
	s.animating = vm.Visible and (vm.Reloading or vm.MarkerVisible or bloom > 0)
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
	s.dirty = true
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
-- 시각 반동(카메라에 덧씌움)
----------------------------------------------------------------------

-- 기본 카메라가 반동이 붙은 시점에서 다시 계산하지 않게 덧씌운 값만 먼저 걷어낸다.
local function restoreRecoil(s: State)
	local camera, base = s.recoilCamera, s.recoilBase
	if camera and base and camera.CFrame == s.recoilFrame then
		camera.CFrame = base
	end
	s.recoilCamera, s.recoilBase, s.recoilFrame = nil, nil, nil
end

local function unbindRecoil(s: State)
	restoreRecoil(s)
	if s.recoilBound then
		s.recoilBound = false
		RunService:UnbindFromRenderStep(RECOIL_BIND_NAME)
		RunService:UnbindFromRenderStep(RECOIL_RESTORE_BIND_NAME)
	end
	s.recoil = 0
end

local function bindRecoil(s: State)
	if s.recoilBound or s.destroyed then
		return
	end
	s.recoilBound = true
	local priority = recoilPriority()
	RunService:BindToRenderStep(RECOIL_RESTORE_BIND_NAME, priority - 2 * RENDER_PRIORITY_AFTER_CAMERA, function()
		restoreRecoil(s)
	end)
	RunService:BindToRenderStep(RECOIL_BIND_NAME, priority, function(dt: number)
		if s.destroyed or s.recoil <= 0 then
			unbindRecoil(s)
			return
		end
		local camera = workspace.CurrentCamera
		if camera ~= nil then
			local base = camera.CFrame
			camera.CFrame = base * CFrame.Angles(math.rad(s.recoil), 0, 0)
			s.recoilCamera, s.recoilBase, s.recoilFrame = camera, base, camera.CFrame
		end
		s.recoil = math.max(0, s.recoil - s.recoilRate * dt)
	end)
end

-- 발사 한 번의 시각 반동(RecoilEnabled 일 때만)
local function kickRecoil(s: State, cfg: any)
	if s.client.RecoilEnabled ~= true or s.destroyed or cfg.RecoilPitch <= 0 then
		return
	end
	s.recoil = cfg.RecoilPitch
	s.recoilRate = cfg.RecoilRecoverPerSecond
	bindRecoil(s)
end

----------------------------------------------------------------------
-- 조준 · 발사
----------------------------------------------------------------------

type Aim = { Direction: Vector3, Muzzle: Vector3, Target: Vector3 }

-- 화면 가운데 레이로 목표 지점을 찾고, 총구 추정에서 목표로 가는 단위 방향을 만든다. 카메라·캐릭터가 없으면 nil.
local function computeAim(s: State, cfg: any): Aim?
	local camera = workspace.CurrentCamera
	local character = s.player.Character
	if camera == nil or character == nil then
		return nil
	end
	local ray = AimPointer.ray(camera, s.config.DesktopControls, s.mobile)
	local rayDirection = ray.Direction.Unit
	local base, kicked = s.recoilBase, s.recoilFrame
	if camera == s.recoilCamera and base and kicked and camera.CFrame == kicked then
		rayDirection = base:VectorToWorldSpace(kicked:VectorToObjectSpace(rayDirection))
	end

	s.rayParams.FilterType = Enum.RaycastFilterType.Exclude
	s.rayParams.FilterDescendantsInstances = { character }
	s.rayParams.IgnoreWater = s.combat.IgnoreWater == true
	local maxDistance = s.client.AimMaxDistance
	local result = workspace:Raycast(ray.Origin, rayDirection * maxDistance, s.rayParams)
	local target = if result ~= nil then result.Position else ray.Origin + rayDirection * maxDistance

	-- 눈 위치: Head, 없으면 루트 + EyeHeightFallback (서버와 같은 규칙. 서버는 자기가 아는 값만 쓴다)
	local eye: Vector3
	local head = character:FindFirstChild("Head")
	local root = character:FindFirstChild("HumanoidRootPart")
	if head ~= nil and head:IsA("BasePart") then
		eye = head.Position
	elseif root ~= nil and root:IsA("BasePart") then
		eye = root.Position + Vector3.new(0, s.combat.EyeHeightFallback, 0)
	else
		return nil
	end

	local muzzle = fromVec(Ballistics.muzzleOrigin(toVec(eye), toVec(rayDirection), cfg.MuzzleOffset))
	local offset = target - muzzle
	local direction = rayDirection
	if offset.Magnitude > 0 then
		local candidate = offset.Unit
		-- 목표가 총구보다 뒤라면(벽에 바짝 붙은 경우) 카메라 방향을 그대로 쓴다
		if candidate:Dot(rayDirection) > 0 then
			direction = candidate
		end
	end
	return { Direction = direction, Muzzle = muzzle, Target = target }
end

local function startReloadLocal(s: State, index: number, now: number): boolean
	local slot = s.slots[index]
	local cfg = if slot ~= nil then s.weapons[slot.WeaponId] else nil
	if slot == nil or cfg == nil then
		return false
	end
	local code, updated = WeaponRules.startReload(cfg, slot, now)
	s.slots[index] = updated
	if code ~= WeaponRules.Code.Ok then
		return false
	end
	s.reloadAskedAt[index] = now
	s.dirty = true
	return true
end

-- D-398: 투사체로 쏘는 휴대 무기(휴대용 로켓 발사기)의 로컬 표시. 서버(CombatService.launchRocket)와 같은 순수 규칙(InfantryRocket.projectileSpec)·같은 중력 입구(BallisticRules.gravityFor)로
-- 발사 정의를 만들어 ProjectileController.spawnLocal 로 즉시 보여 준다. 그 탄은 서버 Projectile.Ended 의 FireSeq 로 짝을 지어 지워진다(발사자는 Projectile.Spawned 를 받지 않는다).
local function showRocket(s: State, weaponId: string, cfg: any, aim: Aim)
	local info = (WeaponRegistry.Info :: any)[weaponId]
	local gravity = BallisticRules.gravityFor(s.config.Ballistics, info, cfg.Projectile.Gravity)
	local spec = InfantryRocket.projectileSpec(cfg, s.combat, toVec(aim.Muzzle), toVec(aim.Direction), gravity)
	local projectileController: any = s.controllers.ProjectileController
	if spec ~= nil and projectileController ~= nil and type(projectileController.spawnLocal) == "function" then
		projectileController.spawnLocal({
			Seq = s.fireSeq,
			WeaponId = weaponId,
			Origin = aim.Muzzle,
			Velocity = fromVec(spec.Velocity),
			Gravity = spec.Gravity,
			Lifetime = spec.Lifetime,
		})
	end
	local fx = s.fx
	if fx ~= nil then
		fx:Flash(aim.Muzzle)
	end
end

-- 발사 한 번(예측 + 서버에 의도 전송 + 로컬 이펙트). 쏘지 못하면 false.
local function tryShoot(s: State, now: number): boolean
	local index = s.equipped
	local slot, cfg = equippedSlot(s)
	if index == nil or slot == nil or cfg == nil then
		return false
	end
	local code, updated = WeaponRules.tryFire(cfg, slot, now, CLIENT_FIRE_TOLERANCE)
	if code ~= WeaponRules.Code.Ok then
		s.slots[index] = updated -- 실패해도 시간 경과(재장전 완료)는 반영한다
		return false
	end
	local aim = computeAim(s, cfg)
	if aim == nil then
		s.slots[index] = WeaponRules.update(cfg, slot, now) -- 쏘지 못했으니 발사 예측은 하지 않는다(시간 경과만 반영)
		return false
	end
	s.slots[index] = updated

	s.fireSeq += 1
	Net.fireServer(Names.Remote.CombatFire, index, aim.Direction, now, s.fireSeq)

	-- 로컬 이펙트: 총구 섬광 + 탄도 선(목표가 사거리 안이면 목표까지, 아니면 사거리 끝까지)
	local fx = s.fx
	if InfantryRocket.isProjectile(cfg) then
		showRocket(s, slot.WeaponId, cfg, aim) -- D-398: 투사체 무기는 탄도 선 대신 로컬 탄(서버가 같은 규칙으로 날린다)
	elseif fx ~= nil then
		local range = Ballistics.effectiveRange(cfg, s.combat)
		local toTarget = (aim.Target - aim.Muzzle).Magnitude
		local finish = if toTarget <= range then aim.Target else aim.Muzzle + aim.Direction * range
		fx:Flash(aim.Muzzle)
		fx:Tracer(aim.Muzzle, finish)
	end
	kickRecoil(s, cfg)

	-- 탄창이 비면 서버가 자동 재장전을 시작한다(같은 규칙을 예측)
	if s.combat.Loadout.AutoReloadWhenEmpty == true and WeaponRules.needsAutoReload(updated) then
		startReloadLocal(s, index, now)
	end
	s.dirty = true
	return true
end

----------------------------------------------------------------------
-- 입력 해석
----------------------------------------------------------------------

-- 입력을 받아들일 수 있는 상태인가: 살아 있고, 다른 UI 가 처리한 입력이 아니고, 텍스트 칸(채팅 등)에 포커스가 없다.
local function canAct(s: State, gameProcessed: boolean): boolean
	return not s.destroyed
		and s.alive
		and not s.player:GetAttribute(Names.Attr.DevToolsInputActive)
		and not gameProcessed
		and not textBoxFocused()
end

local function requestReload(s: State)
	local index = s.equipped
	if index == nil then
		return
	end
	if startReloadLocal(s, index, serverNow()) then
		Net.fireServer(Names.Remote.CombatReload, index)
	end
end

local function requestEquip(s: State, index: number, toggle: boolean?)
	local snapshot = s.snapshot
	if snapshot == nil or not Validate.integer(index, 1, #snapshot.Slots) then
		return
	end
	local old = s.equipped
	if index == old and not toggle then
		return
	end
	local nextSlot = if index == old then nil else index
	local now = serverNow()
	if old ~= nil and s.slots[old] ~= nil then
		s.slots[old] = WeaponRules.cancelReload(s.slots[old]) -- 장전 도중 교체하면 취소
	end
	if nextSlot ~= nil then
		local slot = s.slots[nextSlot]
		local cfg = if slot ~= nil then s.weapons[slot.WeaponId] else nil
		if slot ~= nil and cfg ~= nil then
			s.slots[nextSlot] = WeaponRules.onEquip(cfg, slot, now)
		end
	end
	s.equipped = nextSlot
	s.firing = false
	s.equipAskedAt = now
	s.dirty = true
	Net.fireServer(Names.Remote.CombatEquip, nextSlot or 0)
end

-- 휠·교체 버튼: direction(+1 다음, -1 이전) 방향으로 steps 칸 옮긴 슬롯을 장착한다.
local function stepSlot(s: State, direction: number, steps: number)
	local snapshot = s.snapshot
	if snapshot == nil then
		return
	end
	local cursor: CombatUiState.Snapshot = {
		Seq = snapshot.Seq,
		LastFireSeq = snapshot.LastFireSeq,
		Equipped = s.equipped,
		Slots = snapshot.Slots,
	}
	for _ = 1, math.max(1, math.floor(steps)) do
		local nextIndex = CombatUiState.nextSlot(cursor, direction)
		if nextIndex == nil then
			return
		end
		cursor.Equipped = nextIndex
	end
	if cursor.Equipped ~= nil then
		requestEquip(s, cursor.Equipped)
	end
end

-- 발사 시작(마우스 누름·발사 버튼 누름). Auto 는 이후 Heartbeat 가 이어서 쏘고, Semi 는 이 한 번뿐이다.
local function beginFire(s: State)
	s.firing = true
	tryShoot(s, serverNow())
end

local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if not canAct(s, gameProcessed) then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		beginFire(s)
	elseif input.UserInputType == Enum.UserInputType.Keyboard then
		if input.KeyCode == Enum.KeyCode.R then
			requestReload(s)
		else
			local slot = s.keySlots[input.KeyCode]
			if slot ~= nil then
				requestEquip(s, slot, true)
			end
		end
	end
end

local function onInputEnded(s: State, input: InputObject)
	-- 뗌은 막지 않는다(채팅을 열면서 놓아도 연사가 멈춰야 한다)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		s.firing = false
	end
end

local function onInputChanged(s: State, input: InputObject, gameProcessed: boolean)
	if
		input.UserInputType ~= Enum.UserInputType.MouseWheel
		or s.player:GetAttribute(Names.Attr.BinocularInUse) == true
		or not canAct(s, gameProcessed)
	then
		return
	end
	local wheel = input.Position.Z -- 앞으로(위로) 굴리면 +1
	if wheel == 0 or wheel ~= wheel then
		return
	end
	-- 아래로 굴리면 다음 슬롯, 위로 굴리면 이전 슬롯
	stepSlot(s, if wheel < 0 then 1 else -1, s.client.WheelStep)
end

----------------------------------------------------------------------
-- 서버 이벤트
----------------------------------------------------------------------

local function onHit(s: State, payload: any)
	if type(payload) ~= "table" or not Validate.finite(payload.Effective) or payload.Effective <= 0 then
		return
	end
	local kind = "Hit"
	if payload.Killed == true then
		kind = "Kill"
	elseif payload.Head == true then
		kind = "Head"
	end
	s.hit = { At = serverNow(), Kind = kind }
	s.dirty = true
end

local function onFx(s: State, payload: any)
	local fx = s.fx
	if
		fx == nil
		or type(payload) ~= "table"
		or not Validate.vector3(payload.Origin)
		or type(payload.Ends) ~= "table"
	then
		return
	end
	if payload.Shooter ~= nil and payload.Shooter == s.player.UserId then
		return -- 내 이펙트는 발사할 때 이미 로컬로 그렸다
	end
	local origin: Vector3 = payload.Origin
	fx:Flash(origin)
	local limit = s.combat.Fx.MaxEnds
	for index, finish in payload.Ends do
		if index > limit then
			break
		end
		if Validate.vector3(finish) then
			fx:Tracer(origin, finish)
		end
	end
end

----------------------------------------------------------------------
-- 살아 있음 판정
----------------------------------------------------------------------

-- 내가 어떤 좌석이든 앉아 있는가(6a: 탑승 중에는 전투 HUD·입력을 막는다. 서버도 소지품 무기 사격을 거절한다, D-137)
local function isSeated(player: Player): boolean
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	return humanoid ~= nil and humanoid.SeatPart ~= nil
end

-- 전투 HUD·입력을 받을 상태인가 = 살아 있고(서버가 정한 스폰 단계) 괴수 진영이 아니고(괴수는 무기가 없다. 괴수 공격은 MonsterController 가 받는다, 5a) 차량 좌석에 앉아 있지 않다(6a).
local function readAlive(player: Player): boolean
	local faction = player:GetAttribute(Names.Attr.Faction)
	return player:GetAttribute(Names.Attr.SpawnPhase) == SpawnFlow.Phase.Alive
		and not MonsterHudState.shouldHideCombatHud(
			if type(faction) == "string" then faction else nil,
			Names.Faction.Monster
		)
		and not VehicleUiState.shouldHideCombatHud(isSeated(player))
end

-- 살아 있음 판정을 다시 해서 바뀌었으면 반영한다(좌석 변화는 Attribute 가 아니라서 VehicleController 가 CombatController.refreshAlive 로 알린다).
local function syncAlive(s: State)
	local alive = readAlive(s.player)
	if alive == s.alive then
		return
	end
	s.alive = alive
	if not alive then
		s.firing = false
		unbindRecoil(s)
	end
	s.dirty = true
end

----------------------------------------------------------------------
-- Heartbeat
----------------------------------------------------------------------

-- 로컬 캐릭터 루트의 수평 속도로 "이동 중"을 추정한다(서버가 쓰는 규칙과 같은 임계값).
local function estimateMoving(s: State): boolean
	local character = s.player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		return false
	end
	local velocity: any = root.AssemblyLinearVelocity
	if typeof(velocity) ~= "Vector3" then
		return false
	end
	return Ballistics.isMoving(s.combat, math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z))
end

local function onHeartbeat(s: State)
	if s.destroyed then
		return
	end
	local now = serverNow()

	-- 연사: 누르고 있는 동안 Auto 무기는 규칙이 허락하는 만큼 쏜다
	if s.firing then
		if not canAct(s, false) then
			s.firing = false
		else
			local _, cfg = equippedSlot(s)
			if cfg ~= nil and cfg.FireMode == "Auto" then
				tryShoot(s, now)
			end
		end
	end

	local moving = estimateMoving(s)
	if moving ~= s.moving then
		s.moving = moving
		s.dirty = true
	end
	if isMobile() ~= s.mobile then
		applyLayout(s)
	end
	if s.dirty or s.animating then
		render(s, now)
	elseif s.alive and s.view then
		s.view:UpdateAim()
	end
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View·Fx 를 만들고 버튼 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupViews(s: State, playerGui: Instance)
	local view = CombatHudView.new({ Parent = playerGui, Config = s.config })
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
	s.janitor:Add(view.SwitchPressed:Connect(function()
		if canAct(s, false) then
			stepSlot(s, 1, 1)
		end
	end))
	s.janitor:Add(view.SlotPressed:Connect(function(index: any)
		if canAct(s, false) and type(index) == "number" then
			requestEquip(s, index, true)
		end
	end))
	watchCamera(s)
	render(s, serverNow()) -- 접속 직후: 숨김 상태
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	cancelRetry(s)
	unbindRecoil(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.janitor:Cleanup()
	s.view = nil
	s.fx = nil
end

local CombatController = {
	Name = "CombatController",
	Priority = 62,
}

function CombatController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "CombatController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local combat: any = config.Combat
	assert(
		type(combat) == "table" and type(combat.Client) == "table",
		"CombatController: Config.Combat.Client 가 없다"
	)
	local client: any = combat.Client
	requiredNumber(client, "AimMaxDistance", 0, "Config.Combat.Client")
	requiredNumber(client, "WheelStep", 0, "Config.Combat.Client")
	requiredNumber(client, "WaitForChildTimeout", 0, "Config.Combat.Client")
	requiredNumber(client, "StateRetrySeconds", 0, "Config.Combat.Client")

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		combat = combat,
		client = client,
		weapons = config.Weapons,
		controllers = ctx.Controllers,
		view = nil,
		fx = nil,
		snapshot = nil,
		snapshotSeq = -math.huge,
		slots = {},
		equipped = nil,
		equipAskedAt = nil,
		reloadAskedAt = {},
		fireSeq = 0,
		hit = nil,
		firing = false,
		alive = readAlive(player),
		mobile = isMobile(),
		dirty = true,
		animating = false,
		moving = false,
		recoil = 0,
		recoilRate = 0,
		recoilBound = false,
		gotState = false,
		retryThread = nil,
		rayParams = RaycastParams.new(),
		cameraConnection = nil,
		keySlots = {},
		destroyed = false,
	}
	state = s

	local maxSlots: number = requiredNumber(combat, "MaxSlots", 1, "Config.Combat")
	for index, name in NUMBER_KEY_NAMES do
		if index <= maxSlots then
			s.keySlots[(Enum.KeyCode :: any)[name]] = index
		end
	end

	-- 입력
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))
	s.janitor:Add(UserInputService.InputEnded:Connect(function(input: InputObject)
		onInputEnded(s, input)
	end))
	s.janitor:Add(UserInputService.InputChanged:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputChanged(s, input, gameProcessed)
	end))

	-- 살아 있음(서버가 정한 스폰 단계)·괴수 진영 여부(Faction). 죽거나 스폰 중이거나 괴수이면 입력·HUD 를 막고 연사를 끝낸다.
	for _, attribute in { Names.Attr.SpawnPhase, Names.Attr.Faction } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			s.alive = readAlive(player)
			if not s.alive then
				s.firing = false
				unbindRecoil(s)
			end
			s.dirty = true
		end))
	end
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.DevToolsInputActive):Connect(function()
		if player:GetAttribute(Names.Attr.DevToolsInputActive) then
			s.firing = false
		end
	end))
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))
	s.janitor:Add(RunService.Heartbeat:Connect(function()
		onHeartbeat(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	s.fx = CombatFx.new({ Config = config })
	s.janitor:Add(s.fx)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupViews(s, playerGui)
	end
end

function CombatController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	-- 서버 이벤트(Net.* 는 클라이언트에서 리모트가 나타날 때까지 대기하므로 Init 이 아니라 Start 에서 연결한다)
	s.janitor:Add(Net.onClientEvent(Names.Remote.CombatState, function(snapshot: any)
		adopt(s, snapshot)
	end))
	s.janitor:Add(Net.onClientEvent(Names.Remote.CombatHit, function(payload: any)
		onHit(s, payload)
	end))
	s.janitor:Add(Net.onClientEvent(Names.Remote.CombatFx, function(payload: any)
		onFx(s, payload)
	end))
	if s.destroyed then
		return
	end
	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.client.WaitForChildTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 전투 화면을 만들 수 없다")
		elseif not s.destroyed then
			setupViews(s, playerGui)
		end
	end

	s.retryThread = coroutine.running()
	-- 첫 스냅샷: 서버가 아직 준비 전이거나(nil) 호출 제한·통신 오류여도 StateRetrySeconds 간격으로 다시 묻는다. 이벤트로 먼저 받으면 멈춘다.
	while not s.destroyed and not s.gotState do
		local called, snapshot = pcall(Net.invokeServer, Names.Remote.CombatGetState)
		if s.destroyed then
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
end

-- 6a: 차량 좌석에 앉거나 내려서 전투 HUD·입력을 받을 수 있는 상태가 바뀌었을 수 있다(VehicleController 가 좌석 변화 때 부른다). 판정은 readAlive 가 다시 한다.
function CombatController.refreshAlive()
	local s = state
	if s ~= nil and not s.destroyed then
		syncAlive(s)
	end
end

-- 시험·점검용 읽기 전용 접근
function CombatController.getView(): CombatHudView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

function CombatController.getFx(): CombatFx.Fx?
	local s = state
	return if s ~= nil then s.fx else nil
end

return CombatController
