--!strict
-- [Roblox · 클라이언트] 플레어 빛 점 표시(D-394). 계약: docs/DECISIONS.md D-394, 설정 Config.Flare.Fx. 서버 판정과 무관한 표시 전용이다.
-- 판단은 하지 않는다: 언제·어디에 보일지는 FlareController(서버 Flare.Launched 이벤트)가 정한다. 소리는 없다.
-- 디자인을 추측하지 않는다: 밝은 주황빛 작은 구 파트(Neon) + 둘레 빛(PointLight) + 연기 꼬리(Trail + 약한 ParticleEmitter)뿐이다. 점은 기체 속도를 조금 물려받아 흩어지고 공기 저항으로 뒤처지며 중력으로 아래로 떨어지다 LifetimeMin~LifetimeMax 초 안에 사라진다.
-- 풀(pool): 사라진 점은 파괴하지 않고 보관함에 되돌리고(Fx.PoolMax 까지), 다음 Launch 가 꺼내 쓴다. 발사마다 Instance 를 새로 만들지 않는다.
-- 상한: 동시에 떠 있는 점은 Fx.MaxActive(품질 프리셋 배율 적용)까지이고, 넘으면 가장 오래된 점부터 거둔다. 카메라에서 Fx.LodDistance 보다 멀면 만들지 않는다. 품질이 낮으면(EffectCapScale < ParticleMinScale) 입자는 끄고 꼬리만 쓴다.
-- 전부 로컬 파트(Anchored, CanCollide/CanQuery/CanTouch = false: 조준 레이·카메라·투사체 선분을 막지 않는다)이고 폴더 Workspace/<Names.Folder.FlareFx> 에 둔다(복제되지 않는다).
-- Heartbeat 연결은 만들지 않는다: Step(dt) 를 부르는 쪽(FlareController)이 점이 남아 있는 동안만 부른다.
--
-- 공개: FlareFx.new({ Config, EffectCap?, Random? }) → Fx / Fx:Launch(position, velocity) → 만든 점 수 / Fx:Step(dt) → boolean(아직 떠 있는 점이 있다) /
--   Fx:Active() / Fx:Pooled() / Fx:Created() / Fx:Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))

export type Options = {
	Config: any, -- 집계 Config. Flare.Fx 를 읽는다
	EffectCap: ((base: number) -> number)?, -- 12단계: 기본 상한(MaxActive) → 품질 배율을 곱한 상한. 없으면 기본 상한 그대로
	Random: (() -> number)?, -- 난수 주입(연출 전용 — 없으면 math.random. 시험 환경에는 Random 클래스가 없다)
}

type Rig = {
	Trail: Trail,
	Emitter: ParticleEmitter,
	Light: PointLight?,
}

type Point = {
	Part: BasePart,
	Position: Vector3,
	Velocity: Vector3,
	Age: number,
	Life: number,
	Tail: boolean, -- 꼬리(Trail·입자)를 아직 만들고 있다
}

type FxFields = {
	_folder: Folder,
	_cfg: any, -- Config.Flare.Fx
	_active: { Point }, -- 오래된 것이 앞
	_pool: { BasePart },
	_rigs: { [BasePart]: Rig },
	_created: number,
	_effectCap: ((base: number) -> number)?,
	_random: () -> number,
	_color: Color3,
	_smokeColor: Color3,
	_tailSeconds: number, -- 꼬리(Trail·입자)를 점 수명이 끝나기 이 시간 전에 끈다
	_destroyed: boolean,
}

local FlareFx = {}
FlareFx.__index = FlareFx

export type Fx = typeof(setmetatable({} :: FxFields, FlareFx))

----------------------------------------------------------------------
-- Config 읽기
----------------------------------------------------------------------

local function numberOf(tbl: any, key: string, minimum: number, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "number" and value == value and value >= minimum,
		"FlareFx: Config.Flare."
			.. where
			.. "."
			.. key
			.. " 는 "
			.. tostring(minimum)
			.. " 이상의 숫자여야 한다"
	)
	return value
end

local function colorOf(rgb: any, label: string): Color3
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"FlareFx: Config.Flare." .. label .. " 는 { r, g, b } 여야 한다"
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
-- 파트(풀에서 꺼낼 게 없을 때만 만든다)
----------------------------------------------------------------------

local function buildPoint(self: Fx): (BasePart, Rig)
	local cfg = self._cfg
	local part = Instance.new("Part")
	part.Name = "Flare"
	part.Shape = Enum.PartType.Ball
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false -- 조준 레이·투사체 선분·카메라를 막지 않는다
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = self._color
	part.Transparency = cfg.Transparency
	part.Size = Vector3.new(cfg.Size, cfg.Size, cfg.Size)

	local smoke = cfg.Smoke
	local half = smoke.Width / 2
	local top = Instance.new("Attachment")
	top.Name = "SmokeTop"
	top.Position = Vector3.new(0, half, 0)
	top.Parent = part
	local bottom = Instance.new("Attachment")
	bottom.Name = "SmokeBottom"
	bottom.Position = Vector3.new(0, -half, 0)
	bottom.Parent = part
	local trail = Instance.new("Trail")
	trail.Name = "Smoke"
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Lifetime = smoke.Seconds
	trail.MinLength = 0.05
	trail.FaceCamera = true
	trail.LightEmission = 0
	trail.Color = ColorSequence.new(self._smokeColor)
	trail.Transparency = NumberSequence.new(smoke.StartTransparency, 1)
	trail.WidthScale = NumberSequence.new(1, smoke.EndWidthScale)
	trail.Enabled = false
	trail.Parent = part
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "SmokePuff"
	emitter.Rate = smoke.Particle.Rate
	emitter.Lifetime = NumberRange.new(smoke.Particle.Lifetime * 0.7, smoke.Particle.Lifetime)
	emitter.Speed = NumberRange.new(0, 0)
	emitter.Size = NumberSequence.new(smoke.Particle.Size, smoke.Particle.Size * 2.2)
	emitter.Transparency = NumberSequence.new(smoke.Particle.Transparency, 1)
	emitter.Color = ColorSequence.new(self._smokeColor)
	emitter.LightEmission = 0
	emitter.Enabled = false
	emitter.Parent = part

	local light: PointLight? = nil
	if cfg.Light.Range > 0 then
		local pointLight = Instance.new("PointLight")
		pointLight.Name = "Glow"
		pointLight.Color = self._color
		pointLight.Range = cfg.Light.Range
		pointLight.Brightness = cfg.Light.Brightness
		pointLight.Parent = part
		light = pointLight
	end
	self._created += 1
	return part, { Trail = trail, Emitter = emitter, Light = light }
end

-- 현재 동시 상한: 기본 MaxActive 에 품질 프리셋 배율을 곱한다(사용 시점마다 읽는다). 항상 1 이상.
local function currentCap(self: Fx): number
	local base = self._cfg.MaxActive
	local provider = self._effectCap
	if provider ~= nil then
		local scaled = provider(base)
		if type(scaled) == "number" and scaled == scaled then
			base = scaled
		end
	end
	return math.max(1, math.floor(base))
end

-- 입자 허용 여부(품질이 낮으면 꼬리만)
local function particlesAllowed(self: Fx): boolean
	local provider = self._effectCap
	if provider == nil then
		return true
	end
	local scaled = provider(100)
	return type(scaled) ~= "number" or scaled ~= scaled or scaled >= 100 * self._cfg.Smoke.ParticleMinScale
end

local function tailSwitch(self: Fx, part: BasePart, on: boolean)
	local rig = self._rigs[part]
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

-- 사라진 점을 보관함에 되돌린다(PoolMax 를 넘으면 파괴)
local function recycle(self: Fx, point: Point)
	local part = point.Part
	tailSwitch(self, part, false)
	if not self._destroyed and #self._pool < self._cfg.PoolMax then
		part.Parent = nil
		table.insert(self._pool, part)
		return
	end
	self._rigs[part] = nil
	part:Destroy()
end

----------------------------------------------------------------------
-- 공개 함수
----------------------------------------------------------------------

function FlareFx.new(options: Options): Fx
	local config: any = options.Config
	local flare: any = if type(config) == "table" then config.Flare else nil
	local cfg: any = if type(flare) == "table" then flare.Fx else nil
	assert(type(cfg) == "table", "FlareFx: Config.Flare.Fx 가 없다")
	assert(
		type(cfg.Smoke) == "table" and type(cfg.Smoke.Particle) == "table",
		"FlareFx: Config.Flare.Fx.Smoke 가 없다"
	)
	assert(type(cfg.Light) == "table", "FlareFx: Config.Flare.Fx.Light 가 없다")
	for _, key in
		{
			"Radius",
			"PerLaunch",
			"MaxActive",
			"PoolMax",
			"LifetimeMin",
			"LifetimeMax",
			"FadeSeconds",
			"Gravity",
			"Drag",
			"InheritVelocity",
			"DownSpeed",
			"Spread",
			"Size",
			"Transparency",
			"LodDistance",
		}
	do
		numberOf(cfg, key, 0, "Fx")
	end
	assert(
		cfg.LifetimeMax >= cfg.LifetimeMin and cfg.LifetimeMin > 0,
		"FlareFx: Config.Flare.Fx.LifetimeMax 는 LifetimeMin(> 0) 이상이어야 한다"
	)
	numberOf(cfg.Light, "Range", 0, "Fx.Light")
	numberOf(cfg.Light, "Brightness", 0, "Fx.Light")
	numberOf(cfg.Smoke, "Seconds", 0, "Fx.Smoke")
	numberOf(cfg.Smoke, "Width", 0, "Fx.Smoke")
	numberOf(cfg.Smoke, "EndWidthScale", 0, "Fx.Smoke")
	numberOf(cfg.Smoke, "StartTransparency", 0, "Fx.Smoke")
	numberOf(cfg.Smoke, "ParticleMinScale", 0, "Fx.Smoke")
	for _, key in { "Rate", "Size", "Lifetime", "Transparency" } do
		numberOf(cfg.Smoke.Particle, key, 0, "Fx.Smoke.Particle")
	end

	local folder = Instance.new("Folder")
	folder.Name = Names.Folder.FlareFx
	local self: Fx = setmetatable({
		_folder = folder,
		_cfg = cfg,
		_active = {},
		_pool = {},
		_rigs = {},
		_created = 0,
		_effectCap = options.EffectCap,
		_random = options.Random or math.random,
		_color = colorOf(cfg.Color, "Fx.Color"),
		_smokeColor = colorOf(cfg.Smoke.Color, "Fx.Smoke.Color"),
		_tailSeconds = math.max(cfg.Smoke.Seconds, cfg.Smoke.Particle.Lifetime),
		_destroyed = false,
	}, FlareFx)

	-- 같은 이름의 낡은 폴더가 남아 있으면(스크립트 재실행 등) 정리하고 붙인다.
	local previous = workspace:FindFirstChild(Names.Folder.FlareFx)
	if previous ~= nil then
		previous:Destroy()
	end
	folder.Parent = workspace
	return self
end

-- 한 점을 띄운다(상한이면 가장 오래된 점을 거두고 그 자리에).
local function spawnPoint(self: Fx, position: Vector3, velocity: Vector3)
	local cfg = self._cfg
	local cap = currentCap(self)
	while #self._active >= cap do
		recycle(self, table.remove(self._active, 1) :: Point)
	end
	local part: BasePart
	local pooled = table.remove(self._pool)
	if pooled ~= nil then
		part = pooled
	else
		local rig
		part, rig = buildPoint(self)
		self._rigs[part] = rig
	end
	local random = self._random
	local spread = Vector3.new(random() * 2 - 1, random() * 2 - 1, random() * 2 - 1) * cfg.Spread
	local initial = velocity * cfg.InheritVelocity + Vector3.new(0, -cfg.DownSpeed, 0) + spread
	local life = cfg.LifetimeMin + (cfg.LifetimeMax - cfg.LifetimeMin) * random()
	part.Transparency = cfg.Transparency
	part.CFrame = CFrame.new(position)
	part.Parent = self._folder
	local rig = self._rigs[part]
	if rig ~= nil and rig.Light ~= nil then
		rig.Light.Brightness = cfg.Light.Brightness
	end
	tailSwitch(self, part, true)
	table.insert(self._active, {
		Part = part,
		Position = position,
		Velocity = initial,
		Age = 0,
		Life = life,
		Tail = true,
	})
end

-- 플레어 한 번(position = 기체 위치, velocity = 기체 속도)에 PerLaunch 개의 점을 띄운다. 카메라에서 LodDistance 보다 멀거나 값이 비정상이면 0. 만든 점 수를 돌려준다.
function FlareFx.Launch(self: Fx, position: Vector3, velocity: Vector3): number
	if self._destroyed or not isFiniteVector(position) or not isFiniteVector(velocity) then
		return 0
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil and (camera.CFrame.Position - position).Magnitude > self._cfg.LodDistance then
		return 0
	end
	local count = math.max(0, math.floor(self._cfg.PerLaunch))
	for _ = 1, count do
		spawnPoint(self, position, velocity)
	end
	return count
end

-- 시간을 흘린다: 점을 중력·공기 저항으로 움직이고 꼬리를 끄고 투명하게 만들고 수명이 다한 점을 거둔다. 아직 떠 있는 점이 있으면 true.
function FlareFx.Step(self: Fx, dt: number): boolean
	if self._destroyed then
		return false
	end
	if type(dt) ~= "number" or dt ~= dt or dt <= 0 then
		return #self._active > 0
	end
	local cfg = self._cfg
	local fade = cfg.FadeSeconds
	local gravity = Vector3.new(0, -cfg.Gravity, 0)
	local keep = math.max(0, 1 - cfg.Drag * dt)
	local write = 0
	local active = self._active
	local count = #active
	for index = 1, count do
		local point = active[index]
		point.Age += dt
		if point.Age >= point.Life then
			recycle(self, point)
		else
			point.Velocity = (point.Velocity + gravity * dt) * keep
			point.Position += point.Velocity * dt
			local part = point.Part
			part.CFrame = CFrame.new(point.Position)
			local remaining = point.Life - point.Age
			if point.Tail and remaining <= self._tailSeconds then
				point.Tail = false -- 점이 사라질 때 꼬리가 뚝 끊기지 않게 미리 만들기를 멈춘다(남은 꼬리는 스스로 사라진다)
				local rig = self._rigs[part]
				if rig ~= nil then
					rig.Trail.Enabled = false
					rig.Emitter.Enabled = false
				end
			end
			if remaining < fade and fade > 0 then
				local alpha = 1 - remaining / fade
				part.Transparency = cfg.Transparency + (1 - cfg.Transparency) * alpha
				local rig = self._rigs[part]
				if rig ~= nil and rig.Light ~= nil then
					rig.Light.Brightness = cfg.Light.Brightness * (1 - alpha)
				end
			end
			write += 1
			active[write] = point
		end
	end
	for index = write + 1, count do
		active[index] = nil
	end
	return write > 0
end

function FlareFx.Active(self: Fx): number
	return #self._active
end

function FlareFx.Pooled(self: Fx): number
	return #self._pool
end

-- 지금까지 새로 만든 파트 수(풀 재사용 확인용)
function FlareFx.Created(self: Fx): number
	return self._created
end

-- 파트·폴더를 전부 정리한다. 이후 호출은 무시된다.
function FlareFx.Destroy(self: Fx)
	if self._destroyed then
		return
	end
	self._destroyed = true
	table.clear(self._active)
	table.clear(self._pool)
	table.clear(self._rigs)
	self._folder:Destroy()
end

return FlareFx
