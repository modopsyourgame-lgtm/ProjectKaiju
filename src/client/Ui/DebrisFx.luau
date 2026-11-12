--!strict
-- [Roblox · 클라이언트] 건물 잔해 연출(9a단계). 계약: docs/stages/stage-9a.md §3.11·§6, 결정 D-222.
-- 사양: "잔해는 일정 시간 뒤 제거한다." 이 모듈은 판단하지 않는다 — 몇 개를 띄울지·언제 띄울지는 DebrisController(Logic/DebrisPlan.budget)가 정하고, 낙하 계산·페이드는 Logic/DebrisPlan(state·transparency)이 한다.
-- 서버 상태를 확정하지 않는다: 건물 조각의 제거·붕괴·복구는 서버가 정하고, 여기 파트는 보이기만 하는 로컬 연출이다(물리 엔진 없음 — 해석적 낙하).
-- 디자인을 추측하지 않는다: 잔해 = 서버가 알려 준 조각 크기·건물 색의 회색 상자(재질 SmoothPlastic).
-- 전부 로컬 파트(Anchored, CanCollide/CanQuery/CanTouch = false, Massless, CastShadow = false: 조준 레이·카메라·캐릭터 이동을 막지 않는다)이고 폴더 Workspace/<Names.Folder.DebrisFx> 에 둔다(복제되지 않는다).
-- 수명: step(dt) 로 나이를 먹여 cfg.Seconds 가 지나면 거둔다(마지막 Client.FadeSeconds 동안 점점 투명). 착지한 잔해는 더 움직이지 않는다. Heartbeat 연결은 만들지 않는다(DebrisController 가 잔해가 있는 동안만 연결하고 step 을 부른다).
--
-- 공개: DebrisFx.new({ Config }) → Fx / Fx:spawn(parsed, index, launch) → boolean / Fx:step(dt) → boolean(아직 살아 있는 잔해가 있다) / Fx:liveCount() / Fx:totalSpawned() / Fx:Destroy()(Janitor 가 알아본다)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local DebrisPlan = require(Shared:WaitForChild("Logic"):WaitForChild("DebrisPlan"))

export type Options = {
	Config: any, -- 집계 Config. Destruction.Debris 를 읽는다
}

-- 살아 있는 잔해 하나
type Debris = {
	Part: BasePart,
	Launch: DebrisPlan.Launch,
	Pos0: DebrisPlan.Vec3, -- 처음 중심(월드)
	Size: DebrisPlan.Vec3,
	GroundY: number,
	YawRadians: number, -- 건물 Yaw(조각의 방향)
	Age: number,
	Landed: boolean, -- 착지 자리를 이미 적용했다(이후 CFrame 은 바꾸지 않는다)
}

type FxFields = {
	_folder: Folder,
	_cfg: any, -- Config.Destruction.Debris
	_live: { Debris }, -- 오래된 것이 앞
	_spawned: number, -- 지금까지 만든 잔해 수(시험·점검용)
	_destroyed: boolean,
}

local DebrisFx = {}
DebrisFx.__index = DebrisFx

export type Fx = typeof(setmetatable({} :: FxFields, DebrisFx))

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 잔해 하나의 자리: 위치 × 건물 방향 × 낙하 중 회전
local function frameOf(entry: Debris, state: DebrisPlan.State): CFrame
	local axis = entry.Launch.SpinAxis
	return CFrame.new(Vector3.new(state.Pos.x, state.Pos.y, state.Pos.z))
		* CFrame.Angles(0, entry.YawRadians, 0)
		* CFrame.fromAxisAngle(Vector3.new(axis.x, axis.y, axis.z), math.rad(state.AngleDegrees))
end

local function removeAt(self: Fx, index: number)
	local entry = table.remove(self._live, index)
	if entry ~= nil then
		entry.Part:Destroy()
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function DebrisFx.new(options: Options): Fx
	local config: any = options.Config
	local destruction: any = if type(config) == "table" then config.Destruction else nil
	local cfg: any = if type(destruction) == "table" then destruction.Debris else nil
	assert(
		type(cfg) == "table" and type(cfg.Client) == "table",
		"DebrisFx: Config.Destruction.Debris(Client 포함)가 없다"
	)
	assert(
		isFinite(cfg.Seconds) and cfg.Seconds >= 0,
		"DebrisFx: Config.Destruction.Debris.Seconds 는 0 이상의 숫자여야 한다"
	)
	assert(
		isFinite(cfg.Client.FadeSeconds) and cfg.Client.FadeSeconds >= 0,
		"DebrisFx: Config.Destruction.Debris.Client.FadeSeconds 는 0 이상의 숫자여야 한다"
	)

	local folder = Instance.new("Folder")
	folder.Name = Names.Folder.DebrisFx
	local self: Fx = setmetatable({
		_folder = folder,
		_cfg = cfg,
		_live = {},
		_spawned = 0,
		_destroyed = false,
	}, DebrisFx)

	-- 같은 이름의 낡은 폴더가 남아 있으면(스크립트 재실행 등) 정리하고 붙인다.
	local previous = workspace:FindFirstChild(Names.Folder.DebrisFx)
	if previous ~= nil then
		previous:Destroy()
	end
	folder.Parent = workspace
	return self
end

-- parsed.Pieces[index] 모양의 잔해 파트를 하나 만든다(처음 자리 = 조각 중심 × 건물 Yaw). launch 는 DebrisPlan.launch 의 결과. 만들었으면 true(정리된 뒤나 없는 번호면 false).
function DebrisFx.spawn(self: Fx, parsed: DebrisPlan.Parsed, index: number, launch: DebrisPlan.Launch): boolean
	local piece = parsed.Pieces[index]
	if self._destroyed or piece == nil then
		return false
	end
	local yaw = math.rad(parsed.Yaw)
	local color = parsed.Color
	local part = Instance.new("Part")
	part.Name = "Debris"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false -- 조준 레이·카메라를 막지 않는다
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = false
	part.Transparency = 0
	part.Material = Enum.Material.SmoothPlastic
	part.Color = Color3.fromRGB(color[1], color[2], color[3])
	part.Size = Vector3.new(piece.Size.x, piece.Size.y, piece.Size.z)
	part.CFrame = CFrame.new(Vector3.new(piece.Pos.x, piece.Pos.y, piece.Pos.z)) * CFrame.Angles(0, yaw, 0)
	part.Parent = self._folder -- 부모는 마지막

	table.insert(self._live, {
		Part = part,
		Launch = launch,
		Pos0 = piece.Pos,
		Size = piece.Size,
		GroundY = parsed.GroundY,
		YawRadians = yaw,
		Age = 0,
		Landed = false,
	})
	self._spawned += 1
	return true
end

-- 잔해 나이를 dt 만큼 먹이고, 떨어지는 것은 자리를 갱신하고, 수명이 끝난 것은 거둔다. 반환 = 아직 살아 있는 잔해가 있는가(없으면 호출한 쪽이 Heartbeat 를 끈다).
function DebrisFx.step(self: Fx, dt: number): boolean
	if self._destroyed then
		return false
	end
	if not isFinite(dt) or dt < 0 then
		return #self._live > 0
	end
	local cfg = self._cfg
	for index = #self._live, 1, -1 do
		local entry = self._live[index]
		entry.Age += dt
		local transparency = DebrisPlan.transparency(cfg, entry.Age)
		if transparency == nil then
			removeAt(self, index)
		else
			entry.Part.Transparency = transparency
			if not entry.Landed then
				local state = DebrisPlan.state(cfg, entry.Launch, entry.Pos0, entry.Size, entry.GroundY, entry.Age)
				entry.Part.CFrame = frameOf(entry, state)
				entry.Landed = state.Landed -- 착지한 잔해는 이후 움직이지 않는다
			end
		end
	end
	return #self._live > 0
end

function DebrisFx.clearNear(self: Fx, center: Vector3, radius: number)
	for index = #self._live, 1, -1 do
		if (self._live[index].Part.Position - center).Magnitude <= radius then
			removeAt(self, index)
		end
	end
end

function DebrisFx.liveCount(self: Fx): number
	return #self._live
end

function DebrisFx.totalSpawned(self: Fx): number
	return self._spawned
end

-- 모든 잔해 파트와 폴더를 정리한다. 이후 호출은 무시된다.
function DebrisFx.Destroy(self: Fx)
	if self._destroyed then
		return
	end
	self._destroyed = true
	table.clear(self._live)
	self._folder:Destroy()
end

return DebrisFx
