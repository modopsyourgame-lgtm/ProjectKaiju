--!strict
-- [서버 서비스 · Priority 81] AircraftWarningService: 항공기 미사일 접근 경고(D-395)·고정 경고(D-400). 설정 Config.AircraftWarning(Missile), 순수 규칙 Logic/AircraftWarning, 화면·소리 Controllers/AircraftWarningController.
--
-- 이 파일은 얇은 연결부다. 무엇을 "접근"으로 볼지(반경·개수·보낼지 판단)는 순수 모듈이 하고, 여기는 Roblox 사실(운전석 조종사·쫓는 유도 미사일 기록·리모트)을 그 입력으로 바꿔 결과를 보낸다.
--
-- [핵심 불변식]
--   - 경고는 이미 있는 상태의 표시일 뿐이다: 원천은 ProjectileService.getChasers(targets) = Guidance.Target 이 그 기체 Model 이나 탑승자 캐릭터인 날아가는 유도탄(D-394 가 만든 창구)이다. 새 판정·피해를 만들지 않는다.
--     지금 게임에는 항공기를 쫓는 유도 미사일을 쏘는 무기가 없다(군 유도 미사일은 레이더로 포착한 괴수만 쫓는다) → 실전에서는 아직 이 경고가 켜지지 않는다. 그런 무기가 생기면 그대로 작동한다(시험은 직접 만든 추적탄으로 확인).
--   - (D-400) 고정 경고: 적 전투기가 공중 표적 유도탄으로 이 기체를 고정(AirLockService.getLockersOf — 고정 완료 상태만 센다)하면 같은 방식으로 AircraftWarning.Lock 을 그 조종사 본인에게만 보낸다. 원천은 이미 서버가 가진 고정 상태일 뿐이다.
--   - 받는 사람은 그 항공기의 운전석 본인뿐이다(AircraftWarning.Missile 을 Net.fireClient 로 그 플레이어에게만 보낸다 — 승객·다른 플레이어에게는 가지 않는다). 하차·사망·기체 파괴·퇴장이면 해제를 보내고 조종사 목록에서 뺀다.
--   - 클라이언트는 아무것도 보내지 않는다(클라이언트→서버 리모트 없음). 클라이언트가 "경고 켜짐"을 서버에 알리는 구조가 없다.
--   - 조종사 목록은 VehicleService.Entered/Exited(운전석·항공기)로 관리하고, 스캔은 Heartbeat 누적기 하나가 Missile.ScanInterval 마다 한다. 서비스끼리 require 하지 않는다(ctx.Services). 핸들러에 yield 없음.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local AircraftWarning = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftWarning"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

local AircraftWarningService = {}
AircraftWarningService.Name = "AircraftWarningService"
AircraftWarningService.Priority = 81

local ROLE_DRIVER = "Driver"
local CLASS_AIR = "Air"

local pilots: { [Player]: Model } = {} -- 항공기 운전석에 앉은 사람 → 그 기체
local lastSent: { [Player]: AircraftWarning.LastSent } = {}
local lastLockSent: { [Player]: AircraftWarning.LastSent } = {}
local counters = { Scans = 0, Sent = 0, Cleared = 0, LockSent = 0, LockCleared = 0 }
local accumulator = 0
local janitor = Janitor.new()
local services: { [string]: any } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function toVec(v: Vector3): AircraftWarning.Vec3
	return { x = v.X, y = v.Y, z = v.Z }
end

function AircraftWarningService.getCounters(): {
	Scans: number,
	Sent: number,
	Cleared: number,
	LockSent: number,
	LockCleared: number,
}
	return table.clone(counters)
end

-- 시험·진단용: 지금 이 서비스가 조종사로 보는 사람들(복사본)
function AircraftWarningService.getPilots(): { [Player]: Model }
	return table.clone(pilots)
end

local function send(player: Player, report: AircraftWarning.Report, now: number)
	Net.fireClient(Names.Remote.AircraftWarningMissile, player, AircraftWarning.missilePayload(report, now))
	lastSent[player] = { Active = report.Active, Count = report.Count, SentAt = now }
	counters.Sent += 1
end

-- 경고가 켜져 있었으면 해제를 보내고 기록을 지운다(조종사가 내렸거나 기체가 사라졌을 때). player 가 이미 나갔으면 보내지 않는다.
local function clear(player: Player, now: number)
	local last = lastSent[player]
	lastSent[player] = nil
	if last ~= nil and last.Active and player.Parent == Players then
		Net.fireClient(
			Names.Remote.AircraftWarningMissile,
			player,
			AircraftWarning.missilePayload({ Active = false, Count = 0, Nearest = nil }, now)
		)
		counters.Cleared += 1
	end
end

local function sendLock(player: Player, report: AircraftWarning.Report, now: number)
	Net.fireClient(Names.Remote.AircraftWarningLock, player, AircraftWarning.lockPayload(report, now))
	lastLockSent[player] = { Active = report.Active, Count = report.Count, SentAt = now }
	counters.LockSent += 1
end

-- 고정 경고가 켜져 있었으면 해제를 보내고 기록을 지운다(clear 와 같은 규칙).
local function clearLock(player: Player, now: number)
	local last = lastLockSent[player]
	lastLockSent[player] = nil
	if last ~= nil and last.Active and player.Parent == Players then
		Net.fireClient(
			Names.Remote.AircraftWarningLock,
			player,
			AircraftWarning.lockPayload({ Active = false, Count = 0, Nearest = nil }, now)
		)
		counters.LockCleared += 1
	end
end

local function forget(player: Player)
	pilots[player] = nil
	local now = serverNow()
	clear(player, now)
	clearLock(player, now)
end

-- 쫓는 대상 = 기체 Model 과 모든 탑승자 캐릭터(조종사를 겨눈 추적탄도 같은 기체의 일이다. FlareService 와 같은 규칙)
local function chasersOf(vehicle: Model): { { Position: AircraftWarning.Vec3 } }
	local projectileService = services.ProjectileService
	local vehicleService = services.VehicleService
	local list: { { Position: AircraftWarning.Vec3 } } = {}
	if projectileService == nil or vehicleService == nil then
		return list
	end
	local targets: { Model } = { vehicle }
	for _, occupant in vehicleService.getOccupants(vehicle) do
		local character = occupant.Player.Character
		if character ~= nil then
			table.insert(targets, character)
		end
	end
	for _, chaser in projectileService.getChasers(targets) do
		table.insert(list, { Position = toVec(chaser.Position) })
	end
	return list
end

local function scan()
	counters.Scans += 1
	local now = serverNow()
	local vehicleService = services.VehicleService
	for player, vehicle in table.clone(pilots) do
		local info = if vehicleService ~= nil then vehicleService.getVehicleInfo(vehicle) else nil
		local primary = vehicle.PrimaryPart
		if player.Parent ~= Players or info == nil or not info.Alive then
			forget(player) -- 퇴장·기체 사라짐·파괴: Exited 가 먼저 와도 여기서 한 번 더 정리해 둔다(둘 다 안전하다)
		elseif primary ~= nil then
			local report =
				AircraftWarning.missileReport(Config.AircraftWarning, toVec(primary.Position), chasersOf(vehicle))
			if AircraftWarning.shouldSend(Config.AircraftWarning, lastSent[player], report, now) then
				send(player, report, now)
			end
			-- D-400: 이 기체를 고정한 적(공중 표적 유도탄)이 있는가. 고정 서비스가 없으면(시험·비활성) 0.
			local lockService = services.AirLockService
			local lockers = if lockService ~= nil then lockService.getLockersOf(vehicle) else 0
			local lockReport = AircraftWarning.lockReport(lockers)
			if AircraftWarning.shouldSendLock(Config.AircraftWarning, lastLockSent[player], lockReport, now) then
				sendLock(player, lockReport, now)
			end
		end
	end
end

function AircraftWarningService.Init(ctx: Context)
	services = ctx.Services
	assert(
		services.VehicleService ~= nil,
		"AircraftWarningService: VehicleService 가 필요하다(Priority 76 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	table.clear(pilots)
	table.clear(lastSent)
	table.clear(lastLockSent)
	accumulator = 0

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만들어 둔다
	Net.event(Names.Remote.AircraftWarningMissile)
	Net.event(Names.Remote.AircraftWarningLock)

	janitor:Add(services.VehicleService.Entered:Connect(function(player: Player, vehicle: Model, role: string)
		if role ~= ROLE_DRIVER then
			return -- 승객은 경고를 받지 않는다
		end
		local info = services.VehicleService.getVehicleInfo(vehicle)
		if info ~= nil and info.Class == CLASS_AIR then
			pilots[player] = vehicle
		end
	end))
	janitor:Add(
		services.VehicleService.Exited:Connect(function(player: Player, vehicle: Model, role: string, _reason: string)
			if role == ROLE_DRIVER and pilots[player] == vehicle then
				forget(player)
			end
		end)
	)
	janitor:Add(Players.PlayerRemoving:Connect(function(player: Player)
		pilots[player] = nil
		lastSent[player] = nil
		lastLockSent[player] = nil
	end))
	janitor:Add(RunService.Heartbeat:Connect(function(dt: number)
		if not Config.AircraftWarning.Enabled then
			return
		end
		accumulator += dt
		local interval = Config.AircraftWarning.Missile.ScanInterval
		if accumulator < interval then
			return
		end
		accumulator = 0
		if next(pilots) ~= nil then
			scan()
		end
	end))
end

return AircraftWarningService
