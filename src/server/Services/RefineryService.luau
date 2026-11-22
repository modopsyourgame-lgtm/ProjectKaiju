--!strict
-- [서버 서비스 · Priority 89] RefineryService: 민간인 정제소(D-403)의 서버 상태·요청 처리. 규칙은 순수 모듈 Logic/Refinery(장부·모금·해금·북마크·비용), 설정은 Config.Refinery, 문구는 Config.Strings.Refinery.
--
-- 이 파일은 얇은 연결부다. 정제소의 건물(모델·HP·피해·파괴)은 BuildService 가 맡는다(Kind "Refinery", Class "Facility" — 기존 건설물 HP·피해 규칙을 그대로 쓴다: 괴수 근접·중화기 폭발만 깎고,
-- 설치자·같은 클랜원의 피해는 무시한다). 여기서는 (1) 건설 전후의 훅(개수 상한·포인트 확인·건설비 차감) (2) 정제소가 만들어지고 사라질 때 장부 정리와 알림 (3) 상호작용 프롬프트·이름표
-- (4) 창용 스냅샷과 기부·북마크·소환 요청 처리를 한다.
--
-- [핵심 불변식]
--   - 정제소 상태(해금·모금·북마크)는 서버 메모리에만 있다. 영속 저장 없음(서버가 꺼지면 사라진다, 클랜과 같은 방식).
--   - 정제소가 부서지거나(BuildService.Removed reason "Destroyed") 맵이 다시 만들어져 사라지면 그 정제소의 해금·모금·북마크(마지막 사용 포함)가 모두 사라진다. 기지처럼 재건되지 않는다.
--     모금한 포인트는 돌려주지 않는다. 같은 정제소 Id 는 다시 쓰이지 않는다(BuildService Id 는 서버 전역 단조 증가).
--   - 건설비는 모든 검사를 통과하고 모델을 만든 뒤 마지막에 낸다(BuildService.place 가 charge 를 부른다). 못 내면 BuildService 가 모델·장부를 되돌린다.
--   - 기부·북마크 추가·직접 소환은 정제소 곁(Config.Refinery.Interact.MaxDistance 안)에서만 된다. 북마크 해제와 북마크한 정제소에서의 원격 소환은 어디서든 된다. 거리·진영·잔액·해금·상한은 전부 서버가 정한다.
--   - 기부는 quote → 포인트 차감 → donate 가 한 동기 구간이라 동시에 기부해도 목표를 넘겨 받지 않는다(남은 금액으로 잘린 만큼만 낸다). 차감이 실패하면 장부를 바꾸지 않는다.
--   - 정제소 소환은 VehicleService.summonRefinery 가 한다(소환 규칙·쿨다운·최근 1대·자리 점검·포인트 차감은 기존 소환과 같다 — 자리는 내 위치, 항공기는 이착륙 거리 규칙). 소환비 = Logic/Refinery.summonFee.
--     정제소 곁에서 직접 소환하면 그 정제소가 "마지막 사용" 북마크가 된다.
--   - 진영을 민간인 밖으로 바꾸거나 서버를 나가면 그 사람의 북마크(마지막 사용 포함)를 지운다. 정제소 자체와 그 사람이 낸 모금은 그대로다.
--   - 서비스끼리 require 하지 않는다(ctx.Services). BuildService·FactionService 가 필수고, DataService 가 없으면 건설비·기부금을 낼 수 없다.
--
-- 시그널(모듈 로드 시점에 만든다):
--   Added:   :Connect(function(id, ownerUserId, position) end)            정제소가 장부에 올랐을 때
--   Removed: :Connect(function(id, removal, reason) end)                  정제소가 사라졌을 때. removal = Logic/Refinery.remove 의 기록(해금·모금·북마크한 사람·기부자), reason = BuildService.Removed 의 이유
--   Donated: :Connect(function(player, id, vehicleId, accepted, unlocked) end)  기부가 장부에 반영된 직후

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Logic = Shared:WaitForChild("Logic")
local ProfileSchema = require(Logic:WaitForChild("ProfileSchema"))
local Refinery = require(Logic:WaitForChild("Refinery"))
local Util = Shared:WaitForChild("Util")
local Janitor = require(Util:WaitForChild("Janitor"))
local Log = require(Util:WaitForChild("Log"))
local Signal = require(Util:WaitForChild("Signal"))
local Validate = require(Util:WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Record = {
	Id: string,
	OwnerUserId: number,
	Position: Vector3,
	Status: TextLabel?,
	Connections: { RBXScriptConnection },
	LastFundingBroadcast: { [string]: number },
}

local RefineryService = {}
RefineryService.Name = "RefineryService"
RefineryService.Priority = 89

RefineryService.Added = Signal.new()
RefineryService.Removed = Signal.new()
RefineryService.Donated = Signal.new()

local LOG_TAG = "Refinery"
local KIND_REFINERY: string = Names.BuildKind.Refinery
local FACTION_CIVILIAN: string = Names.Faction.Civilian
local REASON_SERVER = "Server"
local PHASE_ALIVE = "Alive"
local ROOT_PART = "HumanoidRootPart"
local CODE_OK = "Ok"
local CODE_LIMIT = "RefineryLimit"
local CODE_NO_POINTS = "NotEnoughPoints"
local CODE_TOO_FAR = "TooFar"
local CODE_WRONG_FACTION = "WrongFaction"
local CODE_NOT_ALIVE = "NotAlive"
local CODE_INVALID = "Invalid"
local CODE_NOT_READY = "NotReady"

local janitor = Janitor.new()
local services: { [string]: any } = {}
local ledger: Refinery.Ledger = Refinery.new()
local records: { [string]: Record } = {}
local snapshotSeq = 0
local lastSnapshotAt: { [Player]: number } = {}
local lastBroadcastAt: { [string]: number } = {}
local counters = {
	Added = 0,
	Removed = 0,
	Charged = 0,
	ChargeRejected = 0,
	BookmarksCleared = 0,
	Donations = 0,
	DonatedPoints = 0,
	Unlocks = 0,
	Summons = 0,
	Opened = 0,
	Broadcasts = 0,
	Rejected = {} :: { [string]: number },
}

-- 해금 대상 차량(군 지상 차량·헬기·전투기·폭격기. 함선·항모·초계기·기본 차량 제외 — Logic/Refinery.eligible)을 화면 순서(묶음 순서 → 레지스트리 순서)로
local eligibleSet: { [string]: boolean } = {}
local eligibleOrder: { string } = {}
for _, id in Refinery.eligibleList(Config.Refinery, VehiclesData) do
	eligibleSet[id] = true
end
for _, group in Config.Refinery.GroupOrder do
	for _, id in VehiclesData.List do
		local info: any = VehiclesData.Info[id]
		if eligibleSet[id] and info.Group == group then
			table.insert(eligibleOrder, id)
		end
	end
end

function RefineryService.getCounters(): any
	local copy = table.clone(counters)
	copy.Rejected = table.clone(counters.Rejected)
	return copy
end

local function reject(code: string): (boolean, string)
	counters.Rejected[code] = (counters.Rejected[code] or 0) + 1
	return false, code
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function userKey(player: Player): string
	return tostring(player.UserId)
end

----------------------------------------------------------------------
-- 서버 사실(진영·생존·거리·가격)
----------------------------------------------------------------------

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
end

local function rootPosition(player: Player): Vector3?
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild(ROOT_PART) else nil
	return if root ~= nil and root:IsA("BasePart") then (root :: BasePart).Position else nil
end

local function isCivilian(player: Player): boolean
	return player.Parent == Players and services.FactionService.getFaction(player) == FACTION_CIVILIAN
end

local function isAlive(player: Player): boolean
	local humanoid = humanoidOf(player)
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end
	local spawnService = services.SpawnService
	return spawnService == nil or spawnService.getPhase(player) == PHASE_ALIVE
end

-- 정제소 곁(상호작용 거리 안)인가: 수평 거리 ≤ Interact.MaxDistance 이고 높이 차 ≤ MaxHeightGap
local function isNear(player: Player, record: Record): boolean
	local position = rootPosition(player)
	if position == nil then
		return false
	end
	local dx, dz = position.X - record.Position.X, position.Z - record.Position.Z
	local interact = Config.Refinery.Interact
	return math.sqrt(dx * dx + dz * dz) <= interact.MaxDistance
		and math.abs(position.Y - record.Position.Y) <= interact.MaxHeightGap
end

local function priceOf(vehicleId: string): number?
	local price = (Config.Shop.Prices :: any)[vehicleId]
	return if type(price) == "number" then price else nil
end

local function vehicleName(vehicleId: string): string
	local entry = (Config.Strings.Items :: any)[vehicleId]
	return if type(entry) == "table" and type(entry.Name) == "string" then entry.Name else vehicleId
end

local function userName(key: string): string
	local number = tonumber(key)
	local player = if number ~= nil then Players:GetPlayerByUserId(number) else nil
	return if player ~= nil then player.Name else "?"
end

local function hpRatio(id: string): number
	local structure = services.BuildService.getStructure(id)
	if structure == nil or type(structure.MaxHp) ~= "number" or structure.MaxHp <= 0 then
		return 0
	end
	return math.clamp(structure.Hp / structure.MaxHp, 0, 1)
end

local function percent(total: number, target: number): number
	if target <= 0 then
		return 100
	end
	return math.clamp(math.floor(total / target * 100), 0, 100)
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

-- 포인트를 쓴다(한 동기 구간에서 잔액 확인 뒤에 부른다). 성공하면 true.
local function spend(player: Player, amount: number, reason: string): boolean
	local data = services.DataService
	if data == nil then
		return false
	end
	local ok, paid = data.mutate(player, function(profile: any): boolean
		return ProfileSchema.spendPoints(profile, amount)
	end, { Reason = reason, Priority = true })
	return ok == true and paid == true
end

local function balanceOf(player: Player): number?
	local data = services.DataService
	if data == nil then
		return nil
	end
	local ok, balance = data.query(player, function(profile: any): number
		return profile.Points
	end)
	return if ok and type(balance) == "number" then balance else nil
end

-- 건설비를 낸다. 성공하면 true.
function RefineryService.charge(player: Player): boolean
	if spend(player, Config.Refinery.Build.Cost, "RefineryBuild") then
		counters.Charged += 1
		return true
	end
	counters.ChargeRejected += 1
	return false
end

----------------------------------------------------------------------
-- 알림·이름표
----------------------------------------------------------------------

local function civilians(): { Player }
	local list: { Player } = {}
	for _, player in Players:GetPlayers() do
		if services.FactionService.getFaction(player) == FACTION_CIVILIAN then
			table.insert(list, player)
		end
	end
	return list
end

-- 모든 민간인에게 변화를 알린다(Refinery.Changed). 클라이언트는 알림을 받으면 스냅샷을 다시 읽는다.
local function broadcast(payload: { [string]: any }, only: { [string]: boolean }?)
	counters.Broadcasts += 1
	for _, player in civilians() do
		local message = payload
		if only ~= nil then
			message = table.clone(payload)
			message.Affected = only[userKey(player)] == true
		end
		Net.fireClient(Names.Remote.RefineryChanged, player, message)
	end
end

-- 정제소 위 이름표: 가장 많이 모인 모금(없으면 해금 수)을 모든 플레이어에게 보인다
local function refreshStatus(record: Record)
	local label = record.Status
	if label == nil then
		return
	end
	local text = Config.Strings.Refinery.Status
	local bestPercent, bestId = -1, nil
	for _, vehicleId in eligibleOrder do
		local progress = Refinery.progress(ledger, record.Id, vehicleId)
		local price = priceOf(vehicleId)
		local target = if price ~= nil then Refinery.unlockCost(Config.Refinery, price) else nil
		if progress ~= nil and target ~= nil then
			local value = percent(progress.Total, target)
			if value > bestPercent then
				bestPercent, bestId = value, vehicleId
			end
		end
	end
	label.Text = if bestId ~= nil
		then string.format(text.Funding, vehicleName(bestId), bestPercent)
		else string.format(text.Idle, Refinery.unlockedCount(ledger, record.Id))
end

----------------------------------------------------------------------
-- 장부 맞추기(정제소가 생기고 사라질 때)
----------------------------------------------------------------------

local function onInteract(player: Player, id: string)
	local record = records[id]
	if record == nil or not isCivilian(player) or not isAlive(player) or not isNear(player, record) then
		return
	end
	counters.Opened += 1
	Net.fireClient(Names.Remote.RefineryOpen, player, { Id = id })
end

local function attachInterface(record: Record, model: Instance?)
	local body = if model ~= nil and model:IsA("Model") then (model :: Model).PrimaryPart else nil
	if body == nil then
		return
	end
	local interact = Config.Refinery.Interact
	local text = Config.Strings.Refinery.Prompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "RefineryPrompt"
	prompt.ActionText = text.Action
	prompt.ObjectText = text.Object
	prompt.HoldDuration = interact.PromptHoldSeconds
	prompt.MaxActivationDistance = interact.PromptActivationDistance
	prompt.KeyboardKeyCode = Enum.KeyCode[interact.PromptKey]
	prompt.RequiresLineOfSight = false
	prompt.Parent = body
	table.insert(
		record.Connections,
		prompt.Triggered:Connect(function(player: Player)
			onInteract(player, record.Id)
		end)
	)

	local status = Config.Refinery.Status
	local gui = Instance.new("BillboardGui")
	gui.Name = "RefineryStatus"
	gui.Size = UDim2.fromOffset(status.Size[1], status.Size[2])
	gui.StudsOffsetWorldSpace = Vector3.new(0, status.Height, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = status.MaxDistance
	gui.Adornee = body
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.4
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextSize = status.TextSize
	label.Text = ""
	label.Parent = gui
	gui.Parent = body
	record.Status = label
	refreshStatus(record)
end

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
	local record: Record = {
		Id = id,
		OwnerUserId = ownerUserId,
		Position = position,
		Status = nil,
		Connections = {},
		LastFundingBroadcast = {},
	}
	records[id] = record
	counters.Added += 1
	attachInterface(record, if structure ~= nil then structure.Instance else nil)
	RefineryService.Added:Fire(id, ownerUserId, position)
	broadcast({ Kind = "Added", Id = id })
end

local function onRemoved(id: string, kind: string, _ownerUserId: number, reason: string)
	if kind ~= KIND_REFINERY then
		return
	end
	local record = records[id]
	if record ~= nil then
		for _, connection in record.Connections do
			connection:Disconnect()
		end
	end
	local removal = Refinery.remove(ledger, id)
	records[id] = nil
	lastBroadcastAt[id] = nil
	if removal == nil then
		return
	end
	counters.Removed += 1
	RefineryService.Removed:Fire(id, removal, reason)
	local affected: { [string]: boolean } = {}
	for _, key in removal.Bookmarkers do
		affected[key] = true
	end
	for _, key in removal.Donors do
		affected[key] = true
	end
	broadcast({ Kind = "Removed", Id = id }, affected)
end

local function clearBookmarks(player: Player)
	counters.BookmarksCleared += Refinery.clearUser(ledger, userKey(player))
end

local function onFactionChanged(player: Player, newFaction: string?, _oldFaction: string?, _reason: string)
	if newFaction ~= FACTION_CIVILIAN then
		clearBookmarks(player)
	end
end

local function onPlayerRemoving(player: Player)
	clearBookmarks(player)
	lastSnapshotAt[player] = nil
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

-- 정제소 Id 목록(문자열 오름차순 — 표시 순서는 호출한 쪽이 정한다)
function RefineryService.getIds(): { string }
	return Refinery.ids(ledger)
end

function RefineryService.getRecord(id: any): { Id: string, OwnerUserId: number, Position: Vector3 }?
	local record = if type(id) == "string" then records[id] else nil
	return if record ~= nil
		then { Id = record.Id, OwnerUserId = record.OwnerUserId, Position = record.Position }
		else nil
end

-- 시험·진단용: 순수 장부(읽기 전용으로 쓸 것)
function RefineryService.getLedger(): Refinery.Ledger
	return ledger
end

----------------------------------------------------------------------
-- 스냅샷(Refinery.GetState)
----------------------------------------------------------------------

local function detailOf(player: Player, record: Record): any
	local key = userKey(player)
	local rows: { any } = {}
	for _, vehicleId in eligibleOrder do
		local price = priceOf(vehicleId)
		local target = if price ~= nil then Refinery.unlockCost(Config.Refinery, price) else nil
		local fee = if price ~= nil then Refinery.summonFee(Config.Refinery, price) else nil
		if target ~= nil and fee ~= nil then
			local progress = Refinery.progress(ledger, record.Id, vehicleId)
			local donors: { any } = {}
			for _, donor in Refinery.donorsOf(ledger, record.Id, vehicleId, Config.Refinery.Unlock.MaxDonorsShown) do
				table.insert(
					donors,
					{ Name = userName(donor.UserKey), Amount = donor.Amount, Mine = donor.UserKey == key }
				)
			end
			table.insert(rows, {
				VehicleId = vehicleId,
				Unlocked = Refinery.isUnlocked(ledger, record.Id, vehicleId),
				Target = target,
				Total = if progress ~= nil then progress.Total else 0,
				DonorCount = if progress ~= nil then progress.DonorCount else 0,
				Donors = donors,
				SummonFee = fee,
			})
		end
	end
	return { Id = record.Id, Near = isNear(player, record), HpRatio = hpRatio(record.Id), Rows = rows }
end

-- Refinery.GetState: 민간인(살아 있지 않아도 됨 — 창을 닫는 동안 읽을 수 있다)에게만. refineryId 를 주면 그 정제소의 상세(차량 줄·모금)를 더한다.
-- 같은 플레이어의 너무 잦은 호출은 nil(클라이언트는 마지막 스냅샷을 유지한다).
function RefineryService.getSnapshot(player: Player, refineryId: any): any?
	if not isCivilian(player) then
		return nil
	end
	local now = serverNow()
	local last = lastSnapshotAt[player]
	if last ~= nil and now - last < Config.Refinery.Server.SnapshotMinInterval then
		return nil
	end
	lastSnapshotAt[player] = now
	snapshotSeq += 1
	local key = userKey(player)
	local list: { any } = {}
	local detail: any = nil
	for _, id in Refinery.ids(ledger) do
		local record = records[id]
		if record ~= nil then
			local saved, lastUsed = false, false
			for _, mark in Refinery.bookmarksOf(ledger, key) do
				if mark.Id == id then
					saved, lastUsed = mark.Saved, mark.Last
				end
			end
			table.insert(list, {
				Id = id,
				X = record.Position.X,
				Y = record.Position.Y,
				Z = record.Position.Z,
				HpRatio = hpRatio(id),
				UnlockedCount = Refinery.unlockedCount(ledger, id),
				Saved = saved,
				Last = lastUsed,
				Near = isNear(player, record),
			})
			if refineryId == id then
				detail = detailOf(player, record)
			end
		end
	end
	-- 소환 탭용: 북마크한 정제소별 해금된 차량(소환비 포함)
	local bookmarks: { any } = {}
	for _, mark in Refinery.bookmarksOf(ledger, key) do
		local unlocked: { any } = {}
		for _, vehicleId in eligibleOrder do
			if Refinery.isUnlocked(ledger, mark.Id, vehicleId) then
				local price = priceOf(vehicleId)
				local fee = if price ~= nil then Refinery.summonFee(Config.Refinery, price) else nil
				table.insert(unlocked, { VehicleId = vehicleId, SummonFee = fee or 0 })
			end
		end
		table.insert(bookmarks, { Id = mark.Id, Saved = mark.Saved, Last = mark.Last, Unlocked = unlocked })
	end
	local summonInfo = if services.VehicleService ~= nil and services.VehicleService.getSummonInfo ~= nil
		then services.VehicleService.getSummonInfo(player)
		else nil
	return {
		Seq = snapshotSeq,
		ServerTime = now,
		Refineries = list,
		Detail = detail,
		Bookmarks = bookmarks,
		CooldownEndsAt = if summonInfo ~= nil then summonInfo.CooldownEndsAt else 0,
		MaxBookmarks = Config.Refinery.Bookmarks.MaxPerPlayer,
	}
end

----------------------------------------------------------------------
-- 기부 · 북마크 · 소환
----------------------------------------------------------------------

-- 공통 검사: 민간인·살아 있음·정제소 존재. 통과하면 (nil, record)
local function gate(player: Player, refineryId: any): (string?, Record?)
	if not isCivilian(player) then
		return CODE_WRONG_FACTION, nil
	end
	if not isAlive(player) then
		return CODE_NOT_ALIVE, nil
	end
	local record = if type(refineryId) == "string" then records[refineryId] else nil
	if record == nil then
		return "NoRefinery", nil
	end
	return nil, record
end

function RefineryService.donate(
	player: Player,
	refineryId: any,
	vehicleId: any,
	amount: any
): (boolean, string, number?)
	if
		not Validate.string(refineryId, Config.Refinery.Client.MaxIdLength)
		or not Validate.string(vehicleId, Config.Refinery.Client.MaxIdLength)
		or not Validate.finite(amount)
	then
		local _, code = reject(CODE_INVALID)
		return false, code, nil
	end
	local failure, record = gate(player, refineryId)
	if failure ~= nil or record == nil then
		local _, code = reject(failure or CODE_INVALID)
		return false, code, nil
	end
	if not isNear(player, record) then
		local _, code = reject(CODE_TOO_FAR)
		return false, code, nil
	end
	local price = priceOf(vehicleId)
	local target = if price ~= nil then Refinery.unlockCost(Config.Refinery, price) else nil
	local input = {
		RefineryId = refineryId,
		VehicleId = vehicleId,
		UserKey = userKey(player),
		Amount = amount,
		Target = target,
		Eligible = eligibleSet[vehicleId] == true,
	}
	local code, accepted = Refinery.quote(Config.Refinery, ledger, input)
	if code ~= Refinery.Code.Ok then
		local _, rejected = reject(code)
		return false, rejected, nil
	end
	if accepted > 0 then
		local balance = balanceOf(player)
		if balance == nil or balance < accepted or not spend(player, accepted, "RefineryDonate") then
			local _, rejected = reject(CODE_NO_POINTS)
			return false, rejected, nil
		end
	end
	local donateCode, taken, unlocked = Refinery.donate(Config.Refinery, ledger, input)
	if donateCode ~= Refinery.Code.Ok then
		-- 같은 동기 구간이라 quote 와 달라질 수 없다(닫는 쪽 방어). 이미 낸 포인트가 있으면 돌려준다
		Log.warn(LOG_TAG, "기부 반영이 quote 와 달랐다: %s", donateCode)
		local _, rejected = reject(donateCode)
		return false, rejected, nil
	end
	counters.Donations += 1
	counters.DonatedPoints += taken
	local progress = Refinery.progress(ledger, refineryId, vehicleId)
	local total = if progress ~= nil then progress.Total else (target or 0)
	if unlocked then
		counters.Unlocks += 1
	end
	refreshStatus(record)
	RefineryService.Donated:Fire(player, refineryId, vehicleId, taken, unlocked)
	-- 알림: 해금은 바로, 모금은 같은 (정제소, 차량)에 대해 BroadcastMinInterval 마다 한 번(몰려도 도배하지 않는다)
	local slot = refineryId .. "|" .. vehicleId
	local now = serverNow()
	if
		unlocked
		or lastBroadcastAt[slot] == nil
		or now - lastBroadcastAt[slot] >= Config.Refinery.Server.BroadcastMinInterval
	then
		lastBroadcastAt[slot] = now
		broadcast({
			Kind = if unlocked then "Unlocked" else "Funding",
			Id = refineryId,
			VehicleId = vehicleId,
			Total = total,
			Target = target,
			Donor = player.Name,
			Amount = taken,
		})
	end
	return true, CODE_OK, taken
end

function RefineryService.bookmark(player: Player, refineryId: any, on: any): (boolean, string)
	if not Validate.string(refineryId, Config.Refinery.Client.MaxIdLength) or type(on) ~= "boolean" then
		return reject(CODE_INVALID)
	end
	if not isCivilian(player) then
		return reject(CODE_WRONG_FACTION)
	end
	local key = userKey(player)
	if on ~= true then
		local code = Refinery.unbookmark(ledger, key, refineryId)
		if code ~= Refinery.Code.Ok then
			return reject(code)
		end
		return true, CODE_OK
	end
	if not isAlive(player) then
		return reject(CODE_NOT_ALIVE)
	end
	local record = records[refineryId]
	if record == nil then
		return reject("NoRefinery")
	end
	if not isNear(player, record) then
		return reject(CODE_TOO_FAR)
	end
	local code = Refinery.bookmark(Config.Refinery, ledger, key, refineryId)
	if code ~= Refinery.Code.Ok then
		return reject(code)
	end
	return true, CODE_OK
end

function RefineryService.summon(player: Player, refineryId: any, vehicleId: any): (boolean, string)
	if
		not Validate.string(refineryId, Config.Refinery.Client.MaxIdLength)
		or not Validate.string(vehicleId, Config.Refinery.Client.MaxIdLength)
	then
		return reject(CODE_INVALID)
	end
	local failure, record = gate(player, refineryId)
	if failure ~= nil or record == nil then
		return reject(failure or CODE_INVALID)
	end
	local near = isNear(player, record)
	local code = Refinery.canSummon(ledger, {
		UserKey = userKey(player),
		RefineryId = refineryId,
		VehicleId = vehicleId,
		AtRefinery = near,
	})
	if code ~= Refinery.Code.Ok then
		return reject(code)
	end
	local price = priceOf(vehicleId)
	local fee = if price ~= nil then Refinery.summonFee(Config.Refinery, price) else nil
	local vehicleService = services.VehicleService
	if fee == nil or vehicleService == nil or vehicleService.summonRefinery == nil then
		return reject(CODE_NOT_READY)
	end
	local ok, result = vehicleService.summonRefinery(player, vehicleId, fee)
	if not ok then
		return reject(result)
	end
	counters.Summons += 1
	if near then
		Refinery.touchLastUsed(ledger, userKey(player), refineryId) -- 정제소에서 직접 소환하면 자동으로 "마지막 사용" 북마크
	end
	return true, CODE_OK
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
	for _, record in records do
		for _, connection in record.Connections do
			connection:Disconnect()
		end
	end
	table.clear(records)
	table.clear(lastSnapshotAt)
	table.clear(lastBroadcastAt)

	-- 클라이언트가 WaitForChild 하는 이벤트는 첫 사용 전에 미리 만든다
	Net.event(Names.Remote.RefineryOpen)
	Net.event(Names.Remote.RefineryChanged)
	Net.onServerInvoke(Names.Remote.RefineryGetState, function(player: Player, refineryId: any): any?
		return RefineryService.getSnapshot(player, refineryId)
	end)
	Net.onServerInvoke(
		Names.Remote.RefineryDonate,
		function(player: Player, refineryId: any, vehicleId: any, amount: any): (boolean, string, number?)
			return RefineryService.donate(player, refineryId, vehicleId, amount)
		end
	)
	Net.onServerInvoke(
		Names.Remote.RefineryBookmark,
		function(player: Player, refineryId: any, on: any): (boolean, string)
			return RefineryService.bookmark(player, refineryId, on)
		end
	)
	Net.onServerInvoke(
		Names.Remote.RefinerySummon,
		function(player: Player, refineryId: any, vehicleId: any): (boolean, string)
			return RefineryService.summon(player, refineryId, vehicleId)
		end
	)

	janitor:Add(services.BuildService.Placed:Connect(onPlaced))
	janitor:Add(services.BuildService.Removed:Connect(onRemoved))
	janitor:Add(services.FactionService.FactionChanged:Connect(onFactionChanged))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
end

return RefineryService
