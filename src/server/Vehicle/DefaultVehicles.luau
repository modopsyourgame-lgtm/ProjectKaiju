--!strict
-- [Roblox · 서버] DefaultVehicles: 맵 기본 차량(도시·마을, 소유자 없음, 소환 규칙과 무관)의 스폰·방치 복귀·파괴 뒤 리스폰. 계약: docs/stages/stage-6a.md §3.6 "기본 차량", 결정 D-129~D-140.
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(VehicleService 가 만들어 쓴다). 사양: "차량은 도시와 마을에 기본 스폰된다."
--
-- 규칙(점 고르기·모델 번갈아·방치/리스폰 상태 기계)은 순수 모듈 Logic/VehicleRules 가 한다. 여기서는 그 결과를 적용(만들기·PivotTo·속도 0·수리·제거)할 뿐이다.
-- 차량을 실제로 만들고 등록하는 일은 VehicleService 가 host 로 넘겨 준다(이 모듈은 서비스를 모른다 → 순환 없음).
-- 한 번만 스폰한다(멱등): 맵이 준비됐을 때(MapService.Ready 또는 Start 시점의 isReady) spawnAll 을 별도 스레드에서 부르고, 배치(Default.SpawnBatch)마다 task.wait() 로 양보한다.
-- 타이머는 VehicleService 의 Heartbeat 한 곳이 Default.CheckInterval 마다 step 을 부른다. 파괴는 VehicleService.Destroyed 로 onDestroyed 가 받아 Down 으로 바꾼다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared:WaitForChild("Assets"))
local Config = require(Shared:WaitForChild("Config"))
local VehicleRules = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleRules"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local DefaultVehicles = {}

-- VehicleService 가 넘겨 주는 연결부(전부 동기, 서비스 상태를 건드리는 일은 여기로 모은다)
export type Host = {
	Create: (vehicleId: string, bottom: CFrame, lift: number) -> Model?, -- 차량을 만들고 등록(Default = true). 실패하면 nil
	IsOccupied: (vehicle: Model) -> boolean, -- 좌석에 누가 앉아 있는가
	IsRegistered: (vehicle: Model) -> boolean, -- 아직 등록된(제거되지 않은) 차량인가
	Repair: (vehicle: Model) -> (), -- 내구도를 최대로
	Despawn: (vehicle: Model, reason: string) -> boolean,
	Stop: (vehicle: Model) -> (), -- 모든 파트 속도 0
	GetPlan: () -> any, -- 맵 계획(없으면 nil)
	GetGroundYAt: (x: number, z: number) -> number, -- (x, z) 의 지면 월드 높이(높이 지형: 도시·마을 평탄지 40~88 등. D-377)
}

type Entry = {
	Point: any,
	ModelId: string,
	Bottom: CFrame, -- 바닥 접점(스폰·리스폰 위치, Lift 는 Config 의 HomeLift)
	Home: CFrame?, -- 만들어진 차량의 피벗(복귀 위치)
	Model: Model?,
	State: VehicleRules.DefaultState,
}

export type Controller = {
	spawnAll: () -> boolean,
	step: (now: number) -> (),
	onDestroyed: (vehicle: Model, now: number) -> (),
	getCount: () -> number,
	isStarted: () -> boolean,
	getPartEstimate: () -> { DefaultVehicles: number, PartsPerDefaultVehicle: number, Total: number },
}

local LOG_TAG = "Vehicle"
local ROAD_SURFACE = "Road"
local REASON_WRECK = "Wreck"

local function horizontalDistance(a: Vector3, b: Vector3): number
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function enabled(): boolean
	return Config.Vehicle.Default.Enabled == true and Config.Debug.Vehicle.SkipDefaultVehicles ~= true
end

function DefaultVehicles.new(host: Host): Controller
	local entries: { Entry } = {}
	local byModel: { [Model]: Entry } = {}
	local started = false

	-- 한 칸에 차량을 만든다. 실패하면 Down 으로 두고 RespawnSeconds 뒤에 다시 시도한다.
	local function spawnEntry(entry: Entry, now: number)
		local model = host.Create(entry.ModelId, entry.Bottom, Config.Vehicle.Default.HomeLift)
		if model == nil then
			entry.Model = nil
			entry.State = { Phase = "Down", EmptySince = nil, DownSince = now }
			return
		end
		entry.Model = model
		entry.Home = model:GetPivot()
		entry.State = VehicleRules.newDefaultState()
		byModel[model] = entry
	end

	local function newEntry(point: any, modelId: string): Entry
		local groundY = host.GetGroundYAt(point.x, point.z)
		if point.Surface == ROAD_SURFACE then
			groundY += Config.MapBuild.Parts.RoadTopOffset
		end
		local bottom = CFrame.new(point.x, groundY, point.z) * CFrame.Angles(0, math.rad(point.Yaw), 0)
		return {
			Point = point,
			ModelId = modelId,
			Bottom = bottom,
			Home = nil,
			Model = nil,
			State = VehicleRules.newDefaultState(),
		}
	end

	local controller = {} :: Controller

	-- 계획의 기본 차량 점에 차량을 만든다(한 번만). 배치마다 task.wait() 로 양보한다(yield 한다 — 별도 스레드에서 부른다).
	-- 돌려주는 값: 이번 호출이 스폰을 했는가(꺼져 있거나 이미 했거나 계획이 아직 없으면 false)
	function controller.spawnAll(): boolean
		if started or not enabled() then
			return false
		end
		local plan = host.GetPlan()
		if plan == nil then
			return false
		end
		started = true
		local cfg = Config.Vehicle.Default
		local points = VehicleRules.pickDefaultPoints(plan.Spawn.Vehicles, cfg.MaxVehicles)
		local batch = math.max(1, math.floor(cfg.SpawnBatch))
		for index, point in points do
			local entry = newEntry(point, VehicleRules.defaultModelFor(cfg.Models, index))
			table.insert(entries, entry)
			spawnEntry(entry, workspace:GetServerTimeNow())
			if index % batch == 0 and index < #points then
				task.wait()
			end
		end
		Log.info(LOG_TAG, "맵 기본 차량 %d 대 스폰", #entries)
		return true
	end

	-- Heartbeat 한 곳이 CheckInterval 마다 부른다: 방치 → 제자리 복귀·수리, 파괴 → 리스폰
	function controller.step(now: number)
		local cfg = Config.Vehicle
		for _, entry in entries do
			local model = entry.Model
			local alive = model ~= nil and host.IsRegistered(model)
			local home = entry.Home
			local input = {
				Now = now,
				Occupied = alive and host.IsOccupied(model :: Model),
				Destroyed = not alive and entry.State.Phase == "Active", -- 다른 이유로 사라졌다(Despawned) → 파괴와 같이 다룬다
				DistanceFromHome = if alive and home ~= nil
					then horizontalDistance((model :: Model):GetPivot().Position, home.Position)
					else 0,
			}
			local nextState, action = VehicleRules.defaultStep(cfg, entry.State, input)
			entry.State = nextState
			if action == VehicleRules.DefaultAction.ReturnHome and alive and home ~= nil then
				local vehicle = model :: Model
				vehicle:PivotTo(home)
				host.Stop(vehicle)
				host.Repair(vehicle)
			elseif action == VehicleRules.DefaultAction.Respawn then
				if model ~= nil then
					byModel[model] = nil
					if alive then
						host.Despawn(model, REASON_WRECK)
					end
				end
				spawnEntry(entry, now)
			end
		end
	end

	-- VehicleService.Destroyed 에서 부른다: 맵 기본 차량이면 Down 으로(파괴 순간부터 RespawnSeconds 를 센다)
	function controller.onDestroyed(vehicle: Model, now: number)
		local entry = byModel[vehicle]
		if entry == nil or entry.State.Phase ~= "Active" then
			return
		end
		local nextState = VehicleRules.defaultStep(Config.Vehicle, entry.State, {
			Now = now,
			Occupied = false,
			Destroyed = true,
			DistanceFromHome = 0,
		})
		entry.State = nextState
	end

	function controller.getCount(): number
		return #entries
	end

	function controller.isStarted(): boolean
		return started
	end

	-- 13단계 예산 보고: 기본 차량 수 × 차량 1대의 최대 파트 수(Models 중 가장 큰 것)
	function controller.getPartEstimate()
		local cfg = Config.Vehicle.Default
		local perVehicle = 0
		for _, modelId in cfg.Models do
			if Assets.has(modelId) then
				perVehicle = math.max(perVehicle, VehicleRules.partCount(Assets.get(modelId)))
			end
		end
		local count = 0
		if enabled() then
			if started then
				count = #entries
			else
				local plan = host.GetPlan()
				local available = if plan ~= nil then #plan.Spawn.Vehicles else cfg.MaxVehicles
				count = math.min(cfg.MaxVehicles, available)
			end
		end
		return { DefaultVehicles = count, PartsPerDefaultVehicle = perVehicle, Total = count * perVehicle }
	end

	return controller
end

return DefaultVehicles
