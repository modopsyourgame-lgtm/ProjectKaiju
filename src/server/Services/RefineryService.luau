--!strict
-- [서버 서비스 · Priority 89] RefineryService: 민간인 정제소(D-403)의 서버 상태. 규칙은 순수 모듈 Logic/Refinery(장부·모금·해금·북마크·비용), 설정은 Config.Refinery.
--
-- 이 파일은 얇은 연결부다. 정제소의 건물(모델·HP·피해·파괴)은 BuildService 가 맡는다(Kind "Refinery", Class "Facility" — 기존 건설물 HP·피해 규칙을 그대로 쓴다: 괴수 근접·중화기 폭발만 깎고,
-- 설치자·같은 클랜원의 피해는 무시한다). 여기서는 건설 전후의 훅(개수 상한·포인트 확인·건설비 차감)과 정제소가 만들어지고 사라질 때 장부를 맞추는 일을 한다.
--
-- [핵심 불변식]
--   - 정제소 상태(해금·모금·북마크)는 서버 메모리에만 있다. 영속 저장 없음(서버가 꺼지면 사라진다, 클랜과 같은 방식).
--   - 정제소가 부서지거나(BuildService.Removed reason "Destroyed") 맵이 다시 만들어져 사라지면 그 정제소의 해금·모금·북마크(마지막 사용 포함)가 모두 사라진다. 기지처럼 재건되지 않는다.
--     모금한 포인트는 돌려주지 않는다. 같은 정제소 Id 는 다시 쓰이지 않는다(BuildService Id 는 서버 전역 단조 증가).
--   - 건설비는 모든 검사를 통과하고 모델을 만든 뒤 마지막에 낸다(BuildService.place 가 charge 를 부른다). 못 내면 BuildService 가 모델·장부를 되돌린다.
--   - 진영을 민간인 밖으로 바꾸거나 서버를 나가면 그 사람의 북마크(마지막 사용 포함)를 지운다. 정제소 자체와 그 사람이 낸 모금은 그대로다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). BuildService·FactionService 가 필수고, DataService 가 없으면 건설비를 낼 수 없어 정제소를 지을 수 없다.
--
-- 시그널(모듈 로드 시점에 만든다):
--   Added:   :Connect(function(id, ownerUserId, position) end)            정제소가 장부에 올랐을 때
--   Removed: :Connect(function(id, removal, reason) end)                  정제소가 사라졌을 때. removal = Logic/Refinery.remove 의 기록(해금·모금·북마크한 사람·기부자), reason = BuildService.Removed 의 이유

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Logic = Shared:WaitForChild("Logic")
local ProfileSchema = require(Logic:WaitForChild("ProfileSchema"))
local Refinery = require(Logic:WaitForChild("Refinery"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Record = {
	Id: string,
	OwnerUserId: number,
	Position: Vector3,
}

local RefineryService = {}
RefineryService.Name = "RefineryService"
RefineryService.Priority = 89

RefineryService.Added = Signal.new()
RefineryService.Removed = Signal.new()

local LOG_TAG = "Refinery"
local KIND_REFINERY: string = Names.BuildKind.Refinery
local FACTION_CIVILIAN: string = Names.Faction.Civilian
local REASON_SERVER = "Server"
local CODE_OK = "Ok"
local CODE_LIMIT = "RefineryLimit"
local CODE_NO_POINTS = "NotEnoughPoints"

local janitor = Janitor.new()
local services: { [string]: any } = {}
local ledger: Refinery.Ledger = Refinery.new()
local records: { [string]: Record } = {}
local counters = {
	Added = 0,
	Removed = 0,
	Charged = 0,
	ChargeRejected = 0,
	BookmarksCleared = 0,
}

function RefineryService.getCounters(): {
	Added: number,
	Removed: number,
	Charged: number,
	ChargeRejected: number,
	BookmarksCleared: number,
}
	return table.clone(counters)
end

local function userKey(player: Player): string
	return tostring(player.UserId)
end

----------------------------------------------------------------------
-- 건설 훅(BuildService.place 가 부른다)
----------------------------------------------------------------------

-- 개수 상한 단계의 코드: "Ok" | "RefineryLimit"(서버 전체 개수) | "NotEnoughPoints"(건설비를 낼 포인트가 모자라거나 잔액을 읽지 못했다)
function RefineryService.checkBuild(player: Player): string
	if Config.Refinery.Enabled ~= true then
		return CODE_LIMIT
	end
	if Refinery.canAdd(Config.Refinery, ledger) ~= Refinery.Code.Ok then
		return CODE_LIMIT
	end
	local data = services.DataService
	if data == nil then
		return CODE_NO_POINTS
	end
	local ok, balance = data.query(player, function(profile: any): number
		return profile.Points
	end)
	if not ok or type(balance) ~= "number" or balance < Config.Refinery.Build.Cost then
		return CODE_NO_POINTS
	end
	return CODE_OK
end

-- 건설비를 낸다. 한 동기 구간에서 checkBuild 뒤에 부른다. 성공하면 true.
function RefineryService.charge(player: Player): boolean
	local data = services.DataService
	if data == nil then
		counters.ChargeRejected += 1
		return false
	end
	local cost: number = Config.Refinery.Build.Cost
	local ok, paid = data.mutate(player, function(profile: any): boolean
		return ProfileSchema.spendPoints(profile, cost)
	end, { Reason = "RefineryBuild", Priority = true })
	if not ok or paid ~= true then
		counters.ChargeRejected += 1
		return false
	end
	counters.Charged += 1
	return true
end

----------------------------------------------------------------------
-- 장부 맞추기
----------------------------------------------------------------------

local function onPlaced(_player: Player, id: string, kind: string, position: Vector3)
	if kind ~= KIND_REFINERY then
		return
	end
	local structure = services.BuildService.getStructure(id)
	local ownerUserId: number = if structure ~= nil then structure.OwnerUserId else 0
	local code = Refinery.add(Config.Refinery, ledger, id)
	if code ~= Refinery.Code.Ok then
		-- 건설 훅이 막았어야 하는 경우(개수 상한 경쟁 등): 장부에 못 올리면 건물도 치운다
		Log.warn(LOG_TAG, "정제소를 장부에 올리지 못했다: %s (%s)", id, code)
		services.BuildService.removeStructure(id, REASON_SERVER)
		return
	end
	records[id] = { Id = id, OwnerUserId = ownerUserId, Position = position }
	counters.Added += 1
	RefineryService.Added:Fire(id, ownerUserId, position)
end

local function onRemoved(id: string, kind: string, _ownerUserId: number, reason: string)
	if kind ~= KIND_REFINERY then
		return
	end
	local removal = Refinery.remove(ledger, id)
	records[id] = nil
	if removal == nil then
		return
	end
	counters.Removed += 1
	RefineryService.Removed:Fire(id, removal, reason)
end

local function clearBookmarks(player: Player)
	counters.BookmarksCleared += Refinery.clearUser(ledger, userKey(player))
end

local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, _reason: string)
	if newFaction ~= FACTION_CIVILIAN then
		clearBookmarks(player)
	end
end

----------------------------------------------------------------------
-- 읽기(복사본)
----------------------------------------------------------------------

function RefineryService.has(id: any): boolean
	return Refinery.has(ledger, id)
end

function RefineryService.getCount(): number
	return Refinery.count(ledger)
end

-- 정제소 Id 목록(Id 번호 순이 아니라 문자열 오름차순 — 표시 순서는 호출한 쪽이 정한다)
function RefineryService.getIds(): { string }
	return Refinery.ids(ledger)
end

function RefineryService.getRecord(id: any): Record?
	local record = if type(id) == "string" then records[id] else nil
	return if record ~= nil then table.clone(record) else nil
end

-- 시험·진단용: 순수 장부(읽기 전용으로 쓸 것)
function RefineryService.getLedger(): Refinery.Ledger
	return ledger
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function RefineryService.Init(ctx: Context)
	services = ctx.Services
	assert(
		services.BuildService ~= nil and services.BuildService.Placed ~= nil,
		"RefineryService: BuildService 가 필요하다(Priority 88 이 먼저 로드되어야 한다)"
	)
	assert(
		services.FactionService ~= nil and services.FactionService.FactionChanged ~= nil,
		"RefineryService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	janitor:Cleanup()
	ledger = Refinery.new()
	table.clear(records)

	janitor:Add(services.BuildService.Placed:Connect(onPlaced))
	janitor:Add(services.BuildService.Removed:Connect(onRemoved))
	janitor:Add(services.FactionService.FactionChanged:Connect(onFactionChanged))
	janitor:Add(Players.PlayerRemoving:Connect(clearBookmarks))
end

return RefineryService
