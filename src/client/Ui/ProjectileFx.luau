--!strict
-- [Roblox · 클라이언트] 투사체·폭발 표시(6b단계). 계약: docs/stages/stage-6b.md §3.7, 결정 D-150.
-- 판단은 하지 않는다: 언제·어디에 보일지는 ProjectileController(투사체 이동·삭제)와 VehicleWeaponController(포구 섬광)가 정한다. 소리는 없다.
-- 디자인을 추측하지 않는다: 투사체 = 탄 종류별 기본 파트 조합(D-382: Data/VehicleWeapons.Info[무기].Ammo → Logic/ProjectileLook 계획, 수치는 Config.Projectile.Look),
--   탄 종류가 없는 무기는 예전처럼 회색 상자(Config.VehicleWeapons[무기].VisualSize/VisualColor, 모르는 무기는 섬광 크기·색으로 대신), 폭발 = 밝은 구(Ball), 섬광 = 밝은 작은 상자.
-- 탄 모양은 풀(pool)로 재사용한다: Remove 하면 파괴하지 않고 무기별 보관함에 되돌리고(Look.PoolMax 까지), 다음 Spawn 이 꺼내 쓴다. 발사마다 Instance 를 새로 만들지 않는다.
-- 연기(D-383): 미사일·로켓은 Trail + 약한 ParticleEmitter 를 단다. 동시 상한(Config.Projectile.Smoke.MaxActive × 품질 배율, 넘으면 오래된 흔적부터 정리)·거리 생략(LodDistance)·낮은 품질에서는 입자 없이 Trail 만.
--   Remove 된 연기 탄은 Smoke 초 동안 제자리에 남았다가(Step 이 거둠) 풀로 돌아간다. 연기는 첫 Move 뒤에 켜진다(Trail:Clear 로 순간 이동 줄 방지).
-- 탄 모양은 눈에 안 보이는 작은 뿌리 파트(이름 Projectile, Anchored) 하나에 나머지 파트를 WeldConstraint 로 붙인 것이고, Move 는 뿌리 파트만 옮긴다.
-- 전부 로컬 파트(Anchored, CanCollide/CanQuery/CanTouch = false: 조준 레이·카메라·투사체 선분을 막지 않는다)이고 폴더 Workspace/<Names.Folder.ProjectileFx> 에 둔다(복제되지 않는다).
-- 수명: 투사체 = 호출한 쪽이 Remove 한다. 폭발 = Fx:Step(dt) 로 나이를 먹여 ExplosionLifetime 이 지나면 거둔다(Logic/Projectile.explosionVisual). 섬광 = task.delay 한 번(FlashLifetime).
--   동시 폭발·섬광은 MaxLiveExplosions 까지이고 넘으면 가장 오래된 것을 거둬서 다시 쓴다(대기 중인 task.delay 는 task.cancel). Heartbeat 연결은 만들지 않는다. Destroy 하면 파트·폴더·예약을 전부 정리한다.
--
-- 공개: ProjectileFx.new({ Config }) → Fx / Fx:Spawn(weaponId) → handle(파트) / Fx:Move(handle, cframe) / Fx:Remove(handle) / Fx:Explode(position, radius) /
--   Fx:Step(dt) → boolean(아직 자라는 폭발이 있다) / Fx:Flash(position) / Fx:LiveProjectiles() / Fx:LiveExplosions() / Fx:Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Projectile = require(Shared:WaitForChild("Logic"):WaitForChild("Projectile"))
local ProjectileLook = require(Shared:WaitForChild("Logic"):WaitForChild("ProjectileLook"))
-- 실제 게임의 무기 ID 는 장비별로 확장된다(예: VWpn_TankCannon_T1_Tank_1). 확장 표는 EquipmentData.Weapons 에만 있고 Data/VehicleWeapons 는 기본 ID 만 가진다(D-387).
local VehicleWeaponData = require(Shared:WaitForChild("EquipmentData")).Weapons

export type Options = {
	Config: any, -- 집계 Config. Projectile.Client · VehicleWeapons 를 읽는다
	EffectCap: ((base: number) -> number)?, -- 12단계: 기본 상한(MaxLiveExplosions) → 품질 배율을 곱한 상한. 없으면 기본 상한 그대로
}

type Explosion = {
	Part: BasePart,
	Radius: number,
	Age: number,
}

type SmokeRig = {
	Trail: Trail,
	Emitter: ParticleEmitter,
	Seconds: number,
}

type Lingering = {
	Root: BasePart,
	Age: number,
	Seconds: number,
}

type Flash = {
	Part: BasePart,
	Thread: thread?,
}

type FxFields = {
	_folder: Folder,
	_weapons: any, -- Config.VehicleWeapons
	_look: any, -- Config.Projectile.Look
	_plans: { [string]: any }, -- 무기 ID → ProjectileLook.Plan 또는 false(탄 종류 없음)
	_pool: { [string]: { BasePart } }, -- 무기 ID → 반납된 탄 모양(뿌리 파트)
	_handleWeapon: { [BasePart]: string }, -- 뿌리 파트 → 무기 ID(풀 키)
	_smoke: any, -- Config.Projectile.Smoke
	_rigs: { [BasePart]: SmokeRig }, -- 연기 장치가 있는 뿌리 파트
	_smokeState: { [BasePart]: string }, -- "pending"(첫 Move 전) | "on" | "far"(LOD 로 꺼짐) | "lingering"(사라지는 중)
	_smokeEmitting: number, -- pending·on·far 인 연기 수
	_lingering: { Lingering }, -- 사라지는 연기 흔적(오래된 것이 앞)
	_projectiles: { [BasePart]: boolean },
	_projectileCount: number,
	_explosions: { Explosion }, -- 오래된 것이 앞
	_flashes: { Flash }, -- 오래된 것이 앞
	_maxExplosions: number,
	_effectCap: ((base: number) -> number)?,
	_visual: { Lifetime: number, StartScale: number, Transparency: number }, -- Logic/Projectile.VisualCfg
	_explosionColor: Color3,
	_flashSize: number,
	_flashLifetime: number,
	_flashColor: Color3,
	_destroyed: boolean,
}

local ProjectileFx = {}
ProjectileFx.__index = ProjectileFx

export type Fx = typeof(setmetatable({} :: FxFields, ProjectileFx))

----------------------------------------------------------------------
-- Config 읽기 (수치는 전부 Config.Projectile.Client 에 있다)
----------------------------------------------------------------------

local function numberOf(client: any, key: string, minimum: number): number
	local value = client[key]
	assert(
		type(value) == "number" and value == value and value >= minimum,
		"ProjectileFx: Config.Projectile.Client."
			.. key
			.. " 는 "
			.. tostring(minimum)
			.. " 이상의 숫자여야 한다"
	)
	return value
end

local function colorFromRgb(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"ProjectileFx: " .. label .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

local function isFiniteVector(value: any): boolean
	if typeof(value) ~= "Vector3" then
		return false
	end
	local v = value :: Vector3
	local sum = v.X + v.Y + v.Z
	return sum == sum and sum ~= math.huge and sum ~= -math.huge
end

----------------------------------------------------------------------
-- 파트
----------------------------------------------------------------------

local function newPart(name: string): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false -- 조준 레이·투사체 선분·카메라를 막지 않는다
	part.CanTouch = false
	part.CastShadow = false
	return part
end

-- 지금의 폭발·섬광 동시 상한: 기본 MaxLiveExplosions 에 품질 프리셋 배율을 곱한다(사용 시점마다 읽는다). 항상 1 이상.
local function currentCap(self: Fx): number
	local cap = self._maxExplosions
	local provider = self._effectCap
	if provider ~= nil then
		local scaled = provider(cap)
		if type(scaled) == "number" and scaled == scaled then
			cap = scaled
		end
	end
	return math.max(1, cap)
end

-- 가장 오래된 폭발을 거둔다(상한일 때 새 것을 위해 자리를 만든다)
local function evictExplosion(self: Fx)
	local oldest = table.remove(self._explosions, 1)
	if oldest ~= nil then
		oldest.Part:Destroy()
	end
end

local function evictFlash(self: Fx)
	local oldest = table.remove(self._flashes, 1)
	if oldest ~= nil then
		if oldest.Thread ~= nil then
			task.cancel(oldest.Thread)
			oldest.Thread = nil
		end
		oldest.Part:Destroy()
	end
end

local function applyExplosionVisual(self: Fx, entry: Explosion): boolean
	local scale, transparency = Projectile.explosionVisual(self._visual, entry.Age)
	if scale == nil or transparency == nil then
		return false
	end
	local diameter = 2 * entry.Radius * scale
	entry.Part.Size = Vector3.new(diameter, diameter, diameter)
	entry.Part.Transparency = transparency
	return true
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function ProjectileFx.new(options: Options): Fx
	local config: any = options.Config
	local projectileConfig: any = if type(config) == "table" then config.Projectile else nil
	local client: any = if type(projectileConfig) == "table" then projectileConfig.Client else nil
	assert(type(client) == "table", "ProjectileFx: Config.Projectile.Client 가 없다")
	assert(type(config.VehicleWeapons) == "table", "ProjectileFx: Config.VehicleWeapons 가 없다")
	assert(type(projectileConfig.Look) == "table", "ProjectileFx: Config.Projectile.Look 이 없다")
	assert(type(projectileConfig.Smoke) == "table", "ProjectileFx: Config.Projectile.Smoke 가 없다")

	local maxExplosions = numberOf(client, "MaxLiveExplosions", 1)
	assert(
		maxExplosions == math.floor(maxExplosions),
		"ProjectileFx: Config.Projectile.Client.MaxLiveExplosions 는 정수여야 한다"
	)

	local folder = Instance.new("Folder")
	folder.Name = Names.Folder.ProjectileFx

	local self: Fx = setmetatable({
		_folder = folder,
		_weapons = config.VehicleWeapons,
		_look = projectileConfig.Look,
		_plans = {},
		_pool = {},
		_handleWeapon = {},
		_smoke = projectileConfig.Smoke,
		_rigs = {},
		_smokeState = {},
		_smokeEmitting = 0,
		_lingering = {},
		_projectiles = {},
		_projectileCount = 0,
		_explosions = {},
		_flashes = {},
		_maxExplosions = maxExplosions,
		_effectCap = options.EffectCap,
		_visual = {
			Lifetime = numberOf(client, "ExplosionLifetime", 0),
			StartScale = numberOf(client, "ExplosionStartScale", 0),
			Transparency = numberOf(client, "ExplosionTransparency", 0),
		},
		_explosionColor = colorFromRgb(client.ExplosionColor, "Config.Projectile.Client.ExplosionColor"),
		_flashSize = numberOf(client, "FlashSize", 0),
		_flashLifetime = numberOf(client, "FlashLifetime", 0),
		_flashColor = colorFromRgb(client.FlashColor, "Config.Projectile.Client.FlashColor"),
		_destroyed = false,
	}, ProjectileFx)

	-- 같은 이름의 낡은 폴더가 남아 있으면(스크립트 재실행 등) 정리하고 붙인다.
	local previous = workspace:FindFirstChild(Names.Folder.ProjectileFx)
	if previous ~= nil then
		previous:Destroy()
	end
	folder.Parent = workspace
	return self
end

-- 무기의 탄 모양 계획(없으면 false). 한 번 계산해 둔다.
local function planOf(self: Fx, weaponId: string): any
	local cached = self._plans[weaponId]
	if cached ~= nil then
		return cached
	end
	local plan = ProjectileLook.forId(self._look, weaponId, VehicleWeaponData.Info, self._weapons)
	if plan == nil then
		self._plans[weaponId] = false
		return false
	end
	self._plans[weaponId] = plan
	return plan
end

local SHAPES = {
	Cylinder = Enum.PartType.Cylinder,
	Block = Enum.PartType.Block,
}

-- 연기 장치(Trail + ParticleEmitter)를 뿌리 파트에 붙인다. 꺼 둔 채로 만든다(Spawn/Move 가 켠다).
local function buildSmoke(root: BasePart, smoke: any): SmokeRig
	local half = smoke.Width / 2
	local top = Instance.new("Attachment")
	top.Name = "SmokeTop"
	top.Position = Vector3.new(0, half, smoke.AnchorZ)
	top.Parent = root
	local bottom = Instance.new("Attachment")
	bottom.Name = "SmokeBottom"
	bottom.Position = Vector3.new(0, -half, smoke.AnchorZ)
	bottom.Parent = root
	local trail = Instance.new("Trail")
	trail.Name = "Smoke"
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Lifetime = smoke.Seconds
	trail.MinLength = 0.05
	trail.FaceCamera = true
	trail.LightEmission = 0
	trail.Color = ColorSequence.new(Color3.fromRGB(smoke.Color[1], smoke.Color[2], smoke.Color[3]))
	trail.Transparency = NumberSequence.new(smoke.StartTransparency, 1)
	trail.WidthScale = NumberSequence.new(1, smoke.EndWidthScale)
	trail.Enabled = false
	trail.Parent = root
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "SmokePuff"
	emitter.Rate = smoke.Particle.Rate
	emitter.Lifetime = NumberRange.new(smoke.Particle.Lifetime * 0.7, smoke.Particle.Lifetime)
	emitter.Speed = NumberRange.new(0, 0)
	emitter.Size = NumberSequence.new(smoke.Particle.Size, smoke.Particle.Size * 2.2)
	emitter.Transparency = NumberSequence.new(smoke.Particle.Transparency, 1)
	emitter.Color = ColorSequence.new(Color3.fromRGB(smoke.Color[1], smoke.Color[2], smoke.Color[3]))
	emitter.LightEmission = 0
	emitter.Enabled = false
	emitter.Parent = top
	return { Trail = trail, Emitter = emitter, Seconds = smoke.Seconds }
end

-- 탄 모양 하나를 만든다: 눈에 안 보이는 뿌리 파트 + 계획의 파트들(WeldConstraint 로 붙임) + 연기 장치. 풀에서 꺼낼 게 없을 때만 부른다.
local function buildRoot(plan: any): (BasePart, SmokeRig?)
	local root = newPart("Projectile")
	root.Size = Vector3.new(0.2, 0.2, 0.2)
	root.Transparency = 1
	root.CFrame = CFrame.new(0, 0, 0)
	for _, spec in plan.Parts do
		local part: BasePart
		if spec.Shape == "Wedge" then
			part = Instance.new("WedgePart")
		else
			part = Instance.new("Part")
			local plain = part :: Part
			plain.Shape = SHAPES[spec.Shape] or Enum.PartType.Block
		end
		part.Name = spec.Name
		part.Anchored = false
		part.Massless = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Size = Vector3.new(spec.Size[1], spec.Size[2], spec.Size[3])
		part.Color = Color3.fromRGB(spec.Color[1], spec.Color[2], spec.Color[3])
		part.Material = if spec.Material == "Neon" then Enum.Material.Neon else Enum.Material.SmoothPlastic
		part.Transparency = spec.Transparency
		part.CFrame = CFrame.new(spec.Offset[1], spec.Offset[2], spec.Offset[3])
			* CFrame.Angles(math.rad(spec.Rot[1]), math.rad(spec.Rot[2]), math.rad(spec.Rot[3]))
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = part
		weld.Parent = part
		part.Parent = root
	end
	local rig: SmokeRig? = nil
	if plan.Smoke ~= nil then
		rig = buildSmoke(root, plan.Smoke)
	end
	return root, rig
end

-- 연기 동시 상한(품질 프리셋 배율 적용) · 입자 허용 여부(품질이 낮으면 Trail 만)
local function smokeCap(self: Fx): number
	local base = self._smoke.MaxActive
	local provider = self._effectCap
	if provider ~= nil then
		local scaled = provider(base)
		if type(scaled) == "number" and scaled == scaled then
			base = scaled
		end
	end
	return math.max(1, math.floor(base))
end

local function particlesAllowed(self: Fx): boolean
	local provider = self._effectCap
	if provider == nil then
		return true
	end
	local scaled = provider(100)
	return type(scaled) ~= "number" or scaled ~= scaled or scaled >= 100 * self._smoke.ParticleMinScale
end

local function smokeSwitch(self: Fx, root: BasePart, on: boolean)
	local rig = self._rigs[root]
	if rig == nil then
		return
	end
	if on then
		rig.Trail:Clear() -- 순간 이동한 자리에서 긴 줄이 그어지지 않게
		rig.Trail.Enabled = true
		rig.Emitter.Enabled = particlesAllowed(self)
	else
		rig.Trail.Enabled = false
		rig.Emitter.Enabled = false
	end
end

-- 거둔 탄 모양을 보관함에 되돌린다(PoolMax 를 넘으면 파괴). 연기 상태도 초기화한다.
local function returnToPool(self: Fx, handle: BasePart)
	local weaponId = self._handleWeapon[handle]
	self._smokeState[handle] = nil
	if weaponId ~= nil and not self._destroyed then
		local pool = self._pool[weaponId]
		if pool == nil then
			pool = {}
			self._pool[weaponId] = pool
		end
		if #pool < self._look.PoolMax and table.find(pool, handle) == nil then
			smokeSwitch(self, handle, false)
			handle.Parent = nil
			table.insert(pool, handle)
			return
		end
	end
	self._handleWeapon[handle] = nil
	self._rigs[handle] = nil
	handle:Destroy()
end

-- 가장 오래 남은 연기 흔적을 지운다(상한일 때 새 연기를 위해 자리를 만든다). 지울 흔적이 없으면 false.
local function evictLingering(self: Fx): boolean
	local oldest = table.remove(self._lingering, 1)
	if oldest == nil then
		return false
	end
	returnToPool(self, oldest.Root)
	return true
end

-- 투사체 하나를 내보낸다. 탄 종류가 있는 무기는 풀에서 꺼낸(없으면 만든) 탄 모양, 없으면 예전 회색 상자(모르는 무기는 섬광 크기·색).
-- 돌려준 파트(뿌리)가 handle 이다. 연기가 있는 탄(미사일·로켓)은 상한 안에서만 연기를 켠다(첫 Move 때 켜져서 순간 이동 줄이 안 생긴다).
function ProjectileFx.Spawn(self: Fx, weaponId: string): BasePart
	local plan = planOf(self, weaponId)
	local part: BasePart
	if plan ~= false then
		local pool = self._pool[weaponId]
		if pool ~= nil and #pool > 0 then
			part = table.remove(pool) :: BasePart
		else
			local rig
			part, rig = buildRoot(plan)
			self._rigs[part] = rig
		end
		self._handleWeapon[part] = weaponId
	else
		part = newPart("Projectile")
		local cfg: any = self._weapons[weaponId]
		if type(cfg) == "table" and type(cfg.VisualSize) == "table" and type(cfg.VisualColor) == "table" then
			part.Size = Vector3.new(cfg.VisualSize[1], cfg.VisualSize[2], cfg.VisualSize[3])
			part.Color = colorFromRgb(cfg.VisualColor, "Config.VehicleWeapons." .. tostring(weaponId) .. ".VisualColor")
		else
			part.Size = Vector3.new(self._flashSize, self._flashSize, self._flashSize)
			part.Color = self._flashColor
		end
		part.Material = Enum.Material.SmoothPlastic
	end
	if self._destroyed then
		return part -- 정리된 뒤에는 폴더에 붙이지 않는다(호출한 쪽이 곧바로 Remove 한다)
	end
	if self._rigs[part] ~= nil and self._smoke.Enabled then
		local cap = smokeCap(self)
		while self._smokeEmitting + #self._lingering >= cap do
			if not evictLingering(self) then
				break -- 정리할 흔적이 없다: 이 탄은 연기 없이 난다
			end
		end
		if self._smokeEmitting + #self._lingering < cap then
			self._smokeState[part] = "pending"
			self._smokeEmitting += 1
		end
	end
	part.Parent = self._folder
	self._projectiles[part] = true
	self._projectileCount += 1
	return part
end

local function nearCamera(self: Fx, position: Vector3): boolean
	local camera = workspace.CurrentCamera
	if camera == nil then
		return true
	end
	return (camera.CFrame.Position - position).Magnitude <= self._smoke.LodDistance
end

function ProjectileFx.Move(self: Fx, handle: BasePart, cframe: CFrame)
	if self._destroyed or self._projectiles[handle] ~= true then
		return
	end
	handle.CFrame = cframe
	local state = self._smokeState[handle]
	if state ~= nil then
		-- 거리별 생략(LOD): 멀면 연기를 끄고(자리는 계속 센다), 가까워지면 다시 켠다
		local near = nearCamera(self, cframe.Position)
		if near and state ~= "on" then
			self._smokeState[handle] = "on"
			smokeSwitch(self, handle, true)
		elseif not near and state == "on" then
			self._smokeState[handle] = "far"
			smokeSwitch(self, handle, false)
		elseif not near and state == "pending" then
			self._smokeState[handle] = "far"
		end
	end
end

-- 투사체를 거둔다. 연기가 켜져 있던 탄은 연기가 사라질 때까지(Seconds) 그 자리에 두었다가(Step 이 거둠) 보관함에 돌려보낸다.
function ProjectileFx.Remove(self: Fx, handle: BasePart)
	if self._projectiles[handle] == true then
		self._projectiles[handle] = nil
		self._projectileCount -= 1
	end
	local state = self._smokeState[handle]
	if state == "lingering" then
		return -- 이미 사라지는 중이다(Step 이 거둔다)
	end
	if state ~= nil then
		self._smokeEmitting -= 1
		if state == "on" and not self._destroyed then
			smokeSwitch(self, handle, false) -- 새 연기는 멈추고 이미 그려진 줄은 천천히 사라진다
			table.insert(self._lingering, { Root = handle, Age = 0, Seconds = self._rigs[handle].Seconds })
			self._smokeState[handle] = "lingering"
			return
		end
		self._smokeState[handle] = nil
	end
	returnToPool(self, handle)
end

-- 지금 보관함에 있는 탄 모양 수(시험·측정용)
function ProjectileFx.Pooled(self: Fx): number
	local total = 0
	for _, pool in self._pool do
		total += #pool
	end
	return total
end

-- 연기를 내는 중인 투사체 수 / 사라지는 중인 연기 흔적 수(시험·측정용)
function ProjectileFx.SmokeEmitting(self: Fx): number
	return self._smokeEmitting
end

function ProjectileFx.LingeringSmoke(self: Fx): number
	return #self._lingering
end

-- 폭발 구(밝은 공): position 에서 반경 radius 까지 커지며 투명해진다. 나이는 Step 이 먹인다. 좌표·반경이 비정상이면 무시.
function ProjectileFx.Explode(self: Fx, position: Vector3, radius: number)
	if
		self._destroyed
		or not isFiniteVector(position)
		or type(radius) ~= "number"
		or radius ~= radius
		or radius <= 0
		or radius == math.huge
	then
		return
	end
	local cap = currentCap(self)
	while #self._explosions >= cap do -- 상한이 줄었으면 넘치는 만큼 거둔다
		evictExplosion(self)
	end
	local part = newPart("Explosion")
	part.Shape = Enum.PartType.Ball
	part.Material = Enum.Material.Neon
	part.Color = self._explosionColor
	part.CFrame = CFrame.new(position)
	local entry: Explosion = { Part = part, Radius = radius, Age = 0 }
	applyExplosionVisual(self, entry)
	table.insert(self._explosions, entry)
	part.Parent = self._folder
end

-- 폭발 나이를 dt 만큼 먹이고 수명이 끝난 것을 거둔다. 반환 = 아직 자라는 폭발이 있는가(없으면 호출한 쪽이 Heartbeat 를 끈다).
function ProjectileFx.Step(self: Fx, dt: number): boolean
	if self._destroyed or type(dt) ~= "number" or dt ~= dt or dt < 0 then
		return false
	end
	for index = #self._lingering, 1, -1 do
		local entry = self._lingering[index]
		entry.Age += dt
		if entry.Age >= entry.Seconds + 0.1 then
			table.remove(self._lingering, index)
			returnToPool(self, entry.Root)
		end
	end
	local explosions = self._explosions
	for index = #explosions, 1, -1 do
		local entry = explosions[index]
		entry.Age += dt
		if not applyExplosionVisual(self, entry) then
			table.remove(explosions, index)
			entry.Part:Destroy()
		end
	end
	return #explosions > 0 or #self._lingering > 0
end

-- 포구 섬광(position 에 FlashSize 짜리 밝은 상자, FlashLifetime 초). 좌표가 비정상이면 무시.
function ProjectileFx.Flash(self: Fx, position: Vector3)
	if self._destroyed or not isFiniteVector(position) then
		return
	end
	local cap = currentCap(self)
	while #self._flashes >= cap do
		evictFlash(self)
	end
	local part = newPart("Flash")
	part.Material = Enum.Material.Neon
	part.Color = self._flashColor
	part.Size = Vector3.new(self._flashSize, self._flashSize, self._flashSize)
	part.CFrame = CFrame.new(position)
	local entry: Flash = { Part = part, Thread = nil }
	table.insert(self._flashes, entry)
	part.Parent = self._folder
	entry.Thread = task.delay(self._flashLifetime, function()
		entry.Thread = nil
		if self._destroyed then
			return
		end
		local index = table.find(self._flashes, entry)
		if index ~= nil then
			table.remove(self._flashes, index)
		end
		part:Destroy()
	end)
end

function ProjectileFx.LiveProjectiles(self: Fx): number
	return self._projectileCount
end

-- 살아 있는 폭발 구 수(섬광은 세지 않는다)
function ProjectileFx.LiveExplosions(self: Fx): number
	return #self._explosions
end

-- 모든 파트·폴더·대기 중인 예약을 정리한다. 이후 호출은 무시된다.
function ProjectileFx.Destroy(self: Fx)
	if self._destroyed then
		return
	end
	self._destroyed = true
	for _, flash in self._flashes do
		if flash.Thread ~= nil then
			task.cancel(flash.Thread)
			flash.Thread = nil
		end
	end
	table.clear(self._flashes)
	table.clear(self._explosions)
	table.clear(self._projectiles)
	self._projectileCount = 0
	for _, pool in self._pool do
		for _, root in pool do
			root:Destroy()
		end
	end
	table.clear(self._pool)
	table.clear(self._handleWeapon)
	table.clear(self._lingering)
	table.clear(self._smokeState)
	table.clear(self._rigs)
	self._smokeEmitting = 0
	self._folder:Destroy()
end

return ProjectileFx
