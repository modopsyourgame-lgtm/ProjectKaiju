--!strict
-- [Roblox · 클라이언트] 사격 이펙트(총구 섬광·탄도 선). 계약: docs/stages/stage-4.md §3.9.
-- 판단은 하지 않는다: 언제·어디에 보일지는 CombatController 가 정한다(내가 쏠 때 = 로컬 예측, 남이 쏠 때 = 서버의 Combat.Fx).
-- 짧게 사는 밝은 단순 파트(디자인 추측 금지)이고, 소리는 없다. 전부 로컬 파트라서 서버로 복제되지 않는다.
--
-- 파트 규칙: Anchored=true, CanCollide=false, CanQuery=false(총알·카메라 레이를 막지 않는다), CanTouch=false, 폴더 Workspace/<Names.Folder.CombatFx>.
-- 수명: 파트마다 task.delay 한 번(TracerLifetime / FlashLifetime). 동시에 살아 있는 파트는 MaxLiveParts 까지이고, 넘으면 가장 오래된 것을 거둬서 다시 쓴다
--   (대기 중인 task.delay 는 task.cancel 로 취소). Heartbeat 연결은 만들지 않는다. Destroy 하면 파트·폴더·대기 중인 예약을 전부 정리한다.
-- 12단계: 상한은 "쓸 때마다" 품질 프리셋 배율을 곱해 정한다(Options.EffectCap(기본 상한) → 상한, 없으면 QualityController 가 CombatFx.setEffectCapProvider 로 등록한 함수, 그것도 없으면 기본 상한 그대로).
--   상한이 줄었으면(품질 레벨을 낮춤) 넘치는 오래된 파트부터 거둔다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))

export type Options = {
	Config: any, -- 집계 Config. Combat.Fx 를 읽는다
	EffectCap: ((base: number) -> number)?, -- 12단계: 기본 상한 → 품질 배율을 곱한 상한(없으면 QualityController 를 찾는다)
}

type Entry = {
	Part: BasePart,
	Thread: thread?, -- 이 파트를 거두기로 예약한 task.delay 스레드
}

type FxFields = {
	_folder: Folder,
	_live: { Entry }, -- 오래된 것이 앞
	_maxLive: number,
	_effectCap: ((base: number) -> number)?,
	_tracerLifetime: number,
	_tracerWidth: number,
	_tracerColor: Color3,
	_flashLifetime: number,
	_flashSize: number,
	_flashColor: Color3,
	_destroyed: boolean,
}

local CombatFx = {}
CombatFx.__index = CombatFx

export type Fx = typeof(setmetatable({} :: FxFields, CombatFx))

----------------------------------------------------------------------
-- Config 읽기 (수치는 전부 Config.Combat.Fx 에 있다)
----------------------------------------------------------------------

local function numberOf(fx: any, key: string, minimum: number): number
	local value = fx[key]
	assert(
		type(value) == "number" and value == value and value >= minimum,
		"CombatFx: Config.Combat.Fx." .. key .. " 는 " .. tostring(minimum) .. " 이상의 숫자여야 한다"
	)
	return value
end

local function colorOf(fx: any, key: string): Color3
	local rgb = fx[key]
	assert(
		type(rgb) == "table" and type(rgb[1]) == "number" and type(rgb[2]) == "number" and type(rgb[3]) == "number",
		"CombatFx: Config.Combat.Fx." .. key .. " 는 { r, g, b } 여야 한다"
	)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

----------------------------------------------------------------------
-- 파트
----------------------------------------------------------------------

-- 위치 position 에서 direction(단위 벡터)을 바라보는 CFrame(롤 없음). 오일러각(YXZ)으로 만든다.
local function lookCFrame(position: Vector3, direction: Vector3): CFrame
	local yaw = math.atan2(-direction.X, -direction.Z)
	local pitch = math.asin(math.clamp(direction.Y, -1, 1))
	return CFrame.new(position) * CFrame.fromOrientation(pitch, yaw, 0)
end

local function isFiniteVector(value: any): boolean
	if typeof(value) ~= "Vector3" then
		return false
	end
	local v = value :: Vector3
	local sum = v.X + v.Y + v.Z
	return sum == sum and sum ~= math.huge and sum ~= -math.huge
end

local function newPart(): BasePart
	local part = Instance.new("Part")
	part.Name = "CombatFxPart"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	return part
end

-- QualityController 가 등록하는 상한 배율 함수(CombatFx 는 CombatController 가 만들므로 Options 로 받을 수 없다). 모듈 하나가 하나만 갖는다.
local sharedEffectCap: ((base: number) -> number)? = nil

-- 지금의 동시 상한: 기본 MaxLiveParts 에 품질 프리셋 배율을 곱한다(사용 시점마다 읽어 레벨 변경이 바로 반영된다). 항상 1 이상.
local function currentCap(self: Fx): number
	local cap = self._maxLive
	local provider = self._effectCap or sharedEffectCap
	if provider ~= nil then
		local scaled = provider(cap)
		if type(scaled) == "number" and scaled == scaled then
			cap = scaled
		end
	end
	return math.max(1, cap)
end

-- 파트 한 개를 확보한다(상한이면 가장 오래된 것을 거둬서 다시 쓴다). 반환한 Entry 는 live 목록의 맨 뒤에 있다.
local function acquire(self: Fx): Entry
	local live = self._live
	local cap = currentCap(self)
	while #live > cap do -- 상한이 줄었으면 넘치는 오래된 파트를 지운다
		local extra = table.remove(live, 1) :: Entry
		if extra.Thread ~= nil then
			task.cancel(extra.Thread)
			extra.Thread = nil
		end
		extra.Part:Destroy()
	end
	local entry: Entry
	if #live >= cap then
		entry = table.remove(live, 1) :: Entry
		local thread = entry.Thread
		if thread ~= nil then
			task.cancel(thread)
			entry.Thread = nil
		end
	else
		entry = { Part = newPart(), Thread = nil }
	end
	table.insert(live, entry)
	return entry
end

-- 수명이 끝난 파트를 지운다(목록에서 빼고 Destroy)
local function release(self: Fx, entry: Entry)
	entry.Thread = nil
	local index = table.find(self._live, entry)
	if index ~= nil then
		table.remove(self._live, index)
	end
	entry.Part:Destroy()
end

-- 파트를 보여 주고 lifetime 초 뒤에 거두도록 예약한다(Parent 는 마지막에 지정).
local function show(self: Fx, entry: Entry, lifetime: number)
	entry.Part.Parent = self._folder
	entry.Thread = task.delay(lifetime, function()
		if not self._destroyed then
			release(self, entry)
		end
	end)
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 상한 배율 함수를 등록한다(nil = 해제). QualityController 만 부른다.
function CombatFx.setEffectCapProvider(provider: ((base: number) -> number)?)
	sharedEffectCap = provider
end

function CombatFx.new(options: Options): Fx
	local config: any = options.Config
	local fx: any = if type(config) == "table" and type(config.Combat) == "table" then config.Combat.Fx else nil
	assert(type(fx) == "table", "CombatFx: Config.Combat.Fx 가 없다")

	local maxLive = numberOf(fx, "MaxLiveParts", 1)
	assert(maxLive == math.floor(maxLive), "CombatFx: Config.Combat.Fx.MaxLiveParts 는 정수여야 한다")

	local folder = Instance.new("Folder")
	folder.Name = Names.Folder.CombatFx

	local self: Fx = setmetatable({
		_folder = folder,
		_live = {},
		_maxLive = maxLive,
		_effectCap = options.EffectCap,
		_tracerLifetime = numberOf(fx, "TracerLifetime", 0),
		_tracerWidth = numberOf(fx, "TracerWidth", 0),
		_tracerColor = colorOf(fx, "TracerColor"),
		_flashLifetime = numberOf(fx, "FlashLifetime", 0),
		_flashSize = numberOf(fx, "FlashSize", 0),
		_flashColor = colorOf(fx, "FlashColor"),
		_destroyed = false,
	}, CombatFx)

	-- 같은 이름의 낡은 폴더가 남아 있으면(스크립트 재실행 등) 정리하고 붙인다.
	local previous = workspace:FindFirstChild(Names.Folder.CombatFx)
	if previous ~= nil then
		previous:Destroy()
	end
	folder.Parent = workspace
	return self
end

-- 총구 섬광(position 에 FlashSize 짜리 밝은 상자, FlashLifetime 초). 좌표가 비정상이면 무시.
function CombatFx.Flash(self: Fx, position: Vector3)
	if self._destroyed or not isFiniteVector(position) then
		return
	end
	local entry = acquire(self)
	local part = entry.Part
	part.Color = self._flashColor
	part.Size = Vector3.new(self._flashSize, self._flashSize, self._flashSize)
	part.CFrame = CFrame.new(position)
	show(self, entry, self._flashLifetime)
end

-- 탄도 선(from → to 를 잇는 가는 상자, TracerLifetime 초). 두 점이 같거나 비정상이면 무시.
function CombatFx.Tracer(self: Fx, from: Vector3, to: Vector3)
	if self._destroyed or not isFiniteVector(from) or not isFiniteVector(to) then
		return
	end
	local offset = to - from
	local length = offset.Magnitude
	if length <= 0 then
		return
	end
	local entry = acquire(self)
	local part = entry.Part
	part.Color = self._tracerColor
	part.Size = Vector3.new(self._tracerWidth, self._tracerWidth, length)
	part.CFrame = lookCFrame(from + offset * 0.5, offset / length)
	show(self, entry, self._tracerLifetime)
end

-- 지금 살아 있는 이펙트 파트 수(시험·점검용)
function CombatFx.LiveCount(self: Fx): number
	return #self._live
end

-- 모든 파트·폴더·대기 중인 예약을 정리한다. 이후 호출은 무시된다.
function CombatFx.Destroy(self: Fx)
	if self._destroyed then
		return
	end
	self._destroyed = true
	for _, entry in self._live do
		local thread = entry.Thread
		if thread ~= nil then
			task.cancel(thread)
			entry.Thread = nil
		end
	end
	table.clear(self._live)
	self._folder:Destroy()
end

return CombatFx
