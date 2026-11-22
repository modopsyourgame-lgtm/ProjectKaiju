--!strict
-- [순수] 민간인 정제소 규칙(D-403): 정제소 장부(개수 상한·해금·모금·북마크), 해금·소환 비용 계산, 부지 규칙. 설정은 Config.Refinery(인자 cfg). 서버 RefineryService 가 서버 사실(포인트·거리·피해)을 입력으로 바꿔 부른다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 전역 API 금지). Ledger 는 **제자리에서 바뀌는** 상태 객체다(add/remove/donate/bookmark/unbookmark/touchLastUsed/clearUser 만 바꾼다). 설정 오류(cfg 누락·비유한)는 error,
-- 외부 값(클라이언트가 보낸 Id·금액)은 오류 없이 코드로 돌려준다. 한 동기 구간에서 부른다는 전제다: quote → (서버가 포인트 차감) → donate 사이에 다른 요청이 끼어들지 않는다.
--
-- 규칙 요약
--   · 정제소마다 군 차량을 따로 해금한다(해금·모금은 정제소 Id 에 묶인다). 다른 정제소에는 영향이 없고, 새 정제소는 처음부터 다시 모금한다.
--   · 모금: 여러 민간인이 같은 차량에 기부한다. 기부는 남은 금액(목표 − 지금까지)을 넘지 않게 잘린다(동시에 기부해도 목표를 넘겨 받지 않는다). 목표에 닿으면 그 정제소에서 해금되고 모금 기록은 지워진다.
--   · 정제소가 부서지면(remove) 그 정제소의 해금·모금·북마크(마지막 사용 포함)가 모두 사라진다. 모금한 포인트는 돌려주지 않는다(서버가 remove 가 돌려준 기록으로 알림만 보낸다).
--   · 북마크: 한 사람이 직접 북마크한 정제소는 Config.Refinery.Bookmarks.MaxPerPlayer 개까지. 정제소에서 직접 소환하면 "마지막 사용" 북마크 하나가 자동으로 생긴다(직접 북마크 개수에 포함되지 않고 새로 쓰면 교체된다).
--     북마크한(또는 마지막 사용인) 정제소에서 해금된 차량은 어디서든 소환할 수 있다.
--   · 대상 차량: Config.Refinery.Groups 에 있는 장비 묶음의 군 차량(함선·항모 제외).
--
-- ■ new() → Ledger.
-- ■ canAdd(cfg, ledger) → Code: Ok | MaxCount(서버 전체 정제소 수 >= cfg.Build.MaxCount). add(cfg, ledger, id) → Code: BadId(비어 있지 않은 문자열이 아니다) → Duplicate → MaxCount → Ok.
-- ■ remove(ledger, id) → Removal?: 없으면 nil. Removal = { Id, Unlocked = { 차량 Id 오름차순 }, Funding = { { VehicleId, Total, Donors = { { UserKey, Amount } 많이 낸 순 } } }, Bookmarkers = { 사용자 키 오름차순 }, Donors = { 사용자 키 오름차순 } }.
-- ■ has(ledger, id) → boolean / count(ledger) → number / ids(ledger) → { 오름차순 }.
-- ■ eligible(cfg, info) → boolean: info = { Faction?, Group? }. Faction == "Military" 이고 cfg.Groups[Group] == true. / eligibleList(cfg, registry) → { 차량 Id }: registry.List 순서(registry = Data/Vehicles 확장판 — Info[Id].Faction·Group).
-- ■ unlockCost(cfg, price) → number?: price 가 양의 유한한 수일 때 max(1, 반올림(price × cfg.Unlock.PriceMultiplier)), 아니면 nil. summonFee(cfg, price) → number?: max(1, 반올림(price × cfg.Summon.PriceFraction)), 아니면 nil.
-- ■ isUnlocked(ledger, refineryId, vehicleId) → boolean / unlockedList(ledger, refineryId) → { 오름차순 } / unlockedCount(ledger, refineryId) → number.
-- ■ progress(ledger, refineryId, vehicleId) → { Total, DonorCount }?: 모금 중인 차량의 지금까지 금액(없으면 nil). donorsOf(ledger, refineryId, vehicleId, limit?) → { { UserKey, Amount } } 많이 낸 순(같으면 키 순).
-- ■ quote(cfg, ledger, input) → (Code, accepted): 장부를 바꾸지 않고 donate 가 받아들일 금액을 미리 계산한다. input = { RefineryId, VehicleId, UserKey, Amount, Target, Eligible }.
-- ■ donate(cfg, ledger, input) → (Code, accepted, unlocked): quote 와 같은 검사 뒤 장부에 반영한다. 순서(첫 실패에서 멈춘다): BadUser(UserKey 가 비어 있지 않은 문자열이 아니다) → NoRefinery → BadVehicle(VehicleId 가 문자열이 아니다) →
--     NotEligible(input.Eligible ~= true) → BadTarget(Target 이 양의 유한한 정수가 아니다) → AlreadyUnlocked → BadAmount(Amount 가 양의 유한한 정수가 아니다) → TooSmall(Amount < MinDonation 인데 남은 금액보다 작다) → Ok.
--     accepted = min(Amount, 남은 금액)(목표가 이미 채워져 있으면 0). 반영한 뒤 합계가 Target 이상이면 해금하고(unlocked = true) 모금 기록을 지운다.
-- ■ bookmark(cfg, ledger, userKey, refineryId) → Code: BadUser → NoRefinery → AlreadyBookmarked(직접 북마크한 것) → BookmarkLimit → Ok. unbookmark(ledger, userKey, refineryId) → Code: BadUser → NotBookmarked → Ok(직접 북마크만 해제. 마지막 사용은 그대로).
-- ■ touchLastUsed(ledger, userKey, refineryId) → Code: BadUser → NoRefinery → Ok(그 사용자의 마지막 사용을 교체).
-- ■ isBookmarked(ledger, userKey, refineryId) → boolean(직접 또는 마지막 사용) / bookmarksOf(ledger, userKey) → { { Id, Saved, Last } }(직접 북마크 추가 순서, 그 뒤 마지막 사용이 직접 북마크가 아니면 마지막에) / clearUser(ledger, userKey) → 지운 개수.
-- ■ canSummon(ledger, input) → Code: input = { UserKey, RefineryId, VehicleId, AtRefinery }. BadUser → NoRefinery → NotUnlocked(그 정제소에서 해금되지 않았다) → NotAccessible(AtRefinery ~= true 이고 북마크도 아니다) → Ok.
-- ■ checkSite(cfg, input) → Code: input = { BaseDistance, RefineryDistance, Heights = { 지면 높이… } }. TooCloseBase(BaseDistance < cfg.Build.MinBaseDistance) → TooCloseRefinery(RefineryDistance < MinRefinerySpacing) → NotFlat(Heights 가 5개 미만이거나 비유한이거나 최대 − 최소 > MaxHeightDelta) → Ok.
--     BaseDistance 는 기지가 없으면 math.huge, RefineryDistance 는 다른 정제소가 없으면 math.huge 로 넘긴다.
-- ■ sortedKeys 같은 내부 도우미는 공개하지 않는다.

local Refinery = {}

export type Ledger = { [string]: any } -- 불투명 상태 객체
export type Donor = { UserKey: string, Amount: number }
export type Removal = {
	Id: string,
	Unlocked: { string },
	Funding: { { VehicleId: string, Total: number, Donors: { Donor } } },
	Bookmarkers: { string },
	Donors: { string },
}
export type DonateInput = {
	RefineryId: any,
	VehicleId: any,
	UserKey: any,
	Amount: any,
	Target: any,
	Eligible: any,
}

export type SummonInput = { UserKey: any, RefineryId: any, VehicleId: any, AtRefinery: any }
export type SiteInput = { BaseDistance: any, RefineryDistance: any, Heights: any }

Refinery.Code = {
	Ok = "Ok",
	BadId = "BadId",
	Duplicate = "Duplicate",
	MaxCount = "MaxCount",
	BadUser = "BadUser",
	NoRefinery = "NoRefinery",
	BadVehicle = "BadVehicle",
	NotEligible = "NotEligible",
	BadTarget = "BadTarget",
	AlreadyUnlocked = "AlreadyUnlocked",
	BadAmount = "BadAmount",
	TooSmall = "TooSmall",
	AlreadyBookmarked = "AlreadyBookmarked",
	BookmarkLimit = "BookmarkLimit",
	NotBookmarked = "NotBookmarked",
	NotUnlocked = "NotUnlocked",
	NotAccessible = "NotAccessible",
}
Refinery.SiteCode = {
	Ok = "Ok",
	TooCloseBase = "TooCloseBase",
	TooCloseRefinery = "TooCloseRefinery",
	NotFlat = "NotFlat",
}

local CODE = Refinery.Code
local SITE = Refinery.SiteCode
local FACTION_MILITARY = "Military"
local FLAT_SAMPLES = 5

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isKey(value: any): boolean
	return type(value) == "string" and #value >= 1
end

local function isPositiveInteger(value: any): boolean
	return isFinite(value) and value >= 1 and value == math.floor(value)
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error("Refinery: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("Refinery: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function refineries(ledger: Ledger): { [string]: any }
	return (ledger :: any).Refineries
end

local function sortedKeys(map: { [string]: any }): { string }
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- 많이 낸 순(같으면 키 순)
local function donorList(donors: { [string]: number }, limit: number?): { Donor }
	local list: { Donor } = {}
	for key, amount in donors do
		table.insert(list, { UserKey = key, Amount = amount })
	end
	table.sort(list, function(a: Donor, b: Donor)
		if a.Amount ~= b.Amount then
			return a.Amount > b.Amount
		end
		return a.UserKey < b.UserKey
	end)
	if limit ~= nil and limit >= 0 and #list > limit then
		local trimmed: { Donor } = {}
		for index = 1, math.floor(limit) do
			trimmed[index] = list[index]
		end
		return trimmed
	end
	return list
end

----------------------------------------------------------------------
-- 장부
----------------------------------------------------------------------

function Refinery.new(): Ledger
	return { Refineries = {}, Count = 0, Saved = {}, Last = {} }
end

function Refinery.count(ledger: Ledger): number
	return (ledger :: any).Count
end

function Refinery.has(ledger: Ledger, id: any): boolean
	return isKey(id) and refineries(ledger)[id] ~= nil
end

function Refinery.ids(ledger: Ledger): { string }
	return sortedKeys(refineries(ledger))
end

function Refinery.canAdd(cfg: any, ledger: Ledger): string
	local limit = numberOf(tableOf(cfg, "Build", "Config.Refinery"), "MaxCount", "Config.Refinery.Build")
	if (ledger :: any).Count >= limit then
		return CODE.MaxCount
	end
	return CODE.Ok
end

function Refinery.add(cfg: any, ledger: Ledger, id: any): string
	if not isKey(id) then
		return CODE.BadId
	end
	if refineries(ledger)[id] ~= nil then
		return CODE.Duplicate
	end
	local limit = Refinery.canAdd(cfg, ledger)
	if limit ~= CODE.Ok then
		return limit
	end
	refineries(ledger)[id] = { Unlocked = {}, Funding = {} }
	(ledger :: any).Count += 1
	return CODE.Ok
end

function Refinery.remove(ledger: Ledger, id: any): Removal?
	if not isKey(id) then
		return nil
	end
	local entry = refineries(ledger)[id]
	if entry == nil then
		return nil
	end
	refineries(ledger)[id] = nil
	(ledger :: any).Count -= 1

	local donorSet: { [string]: boolean } = {}
	local funding: { { VehicleId: string, Total: number, Donors: { Donor } } } = {}
	for _, vehicleId in sortedKeys(entry.Funding) do
		local record = entry.Funding[vehicleId]
		for userKey in record.Donors do
			donorSet[userKey] = true
		end
		table.insert(funding, { VehicleId = vehicleId, Total = record.Total, Donors = donorList(record.Donors, nil) })
	end

	local bookmarkSet: { [string]: boolean } = {}
	local saved: { [string]: { string } } = (ledger :: any).Saved
	for userKey, list in saved do
		local kept: { string } = {}
		for _, refineryId in list do
			if refineryId ~= id then
				table.insert(kept, refineryId)
			else
				bookmarkSet[userKey] = true
			end
		end
		if #kept == 0 then
			saved[userKey] = nil
		else
			saved[userKey] = kept
		end
	end
	local last: { [string]: string } = (ledger :: any).Last
	for userKey, refineryId in last do
		if refineryId == id then
			last[userKey] = nil
			bookmarkSet[userKey] = true
		end
	end
	return {
		Id = id,
		Unlocked = sortedKeys(entry.Unlocked),
		Funding = funding,
		Bookmarkers = sortedKeys(bookmarkSet),
		Donors = sortedKeys(donorSet),
	}
end

----------------------------------------------------------------------
-- 대상 차량·비용
----------------------------------------------------------------------

function Refinery.eligible(cfg: any, info: any): boolean
	local groups = tableOf(cfg, "Groups", "Config.Refinery")
	if type(info) ~= "table" or info.Faction ~= FACTION_MILITARY or type(info.Group) ~= "string" then
		return false
	end
	return groups[info.Group] == true
end

function Refinery.eligibleList(cfg: any, registry: any): { string }
	local list: { string } = {}
	local infoTable = tableOf(registry, "Info", "registry")
	for _, id in tableOf(registry, "List", "registry") do
		if Refinery.eligible(cfg, infoTable[id]) then
			table.insert(list, id)
		end
	end
	return list
end

local function scaled(price: any, factor: number): number?
	if not isFinite(price) or price <= 0 then
		return nil
	end
	return math.max(1, math.floor(price * factor + 0.5))
end

function Refinery.unlockCost(cfg: any, price: any): number?
	return scaled(
		price,
		numberOf(tableOf(cfg, "Unlock", "Config.Refinery"), "PriceMultiplier", "Config.Refinery.Unlock")
	)
end

function Refinery.summonFee(cfg: any, price: any): number?
	return scaled(price, numberOf(tableOf(cfg, "Summon", "Config.Refinery"), "PriceFraction", "Config.Refinery.Summon"))
end

----------------------------------------------------------------------
-- 해금·모금
----------------------------------------------------------------------

function Refinery.isUnlocked(ledger: Ledger, refineryId: any, vehicleId: any): boolean
	if not isKey(refineryId) or not isKey(vehicleId) then
		return false
	end
	local entry = refineries(ledger)[refineryId]
	return entry ~= nil and entry.Unlocked[vehicleId] == true
end

function Refinery.unlockedList(ledger: Ledger, refineryId: any): { string }
	local entry = if isKey(refineryId) then refineries(ledger)[refineryId] else nil
	return if entry ~= nil then sortedKeys(entry.Unlocked) else {}
end

function Refinery.unlockedCount(ledger: Ledger, refineryId: any): number
	return #Refinery.unlockedList(ledger, refineryId)
end

function Refinery.progress(ledger: Ledger, refineryId: any, vehicleId: any): { Total: number, DonorCount: number }?
	if not isKey(refineryId) or not isKey(vehicleId) then
		return nil
	end
	local entry = refineries(ledger)[refineryId]
	local record = if entry ~= nil then entry.Funding[vehicleId] else nil
	if record == nil then
		return nil
	end
	local donors = 0
	for _ in record.Donors do
		donors += 1
	end
	return { Total = record.Total, DonorCount = donors }
end

function Refinery.donorsOf(ledger: Ledger, refineryId: any, vehicleId: any, limit: number?): { Donor }
	if not isKey(refineryId) or not isKey(vehicleId) then
		return {}
	end
	local entry = refineries(ledger)[refineryId]
	local record = if entry ~= nil then entry.Funding[vehicleId] else nil
	return if record ~= nil then donorList(record.Donors, limit) else {}
end

-- donate 와 quote 의 공통 검사. 통과하면 (Ok, accepted, entry, 이미 낸 합계)
local function checkDonation(cfg: any, ledger: Ledger, input: DonateInput): (string, number, any, number)
	local minimum = numberOf(tableOf(cfg, "Unlock", "Config.Refinery"), "MinDonation", "Config.Refinery.Unlock")
	if type(input) ~= "table" then
		return CODE.BadUser, 0, nil, 0
	end
	if not isKey(input.UserKey) then
		return CODE.BadUser, 0, nil, 0
	end
	local entry = if isKey(input.RefineryId) then refineries(ledger)[input.RefineryId] else nil
	if entry == nil then
		return CODE.NoRefinery, 0, nil, 0
	end
	if not isKey(input.VehicleId) then
		return CODE.BadVehicle, 0, nil, 0
	end
	if input.Eligible ~= true then
		return CODE.NotEligible, 0, nil, 0
	end
	if not isPositiveInteger(input.Target) then
		return CODE.BadTarget, 0, nil, 0
	end
	if entry.Unlocked[input.VehicleId] == true then
		return CODE.AlreadyUnlocked, 0, nil, 0
	end
	if not isPositiveInteger(input.Amount) then
		return CODE.BadAmount, 0, nil, 0
	end
	local record = entry.Funding[input.VehicleId]
	local total = if record ~= nil then record.Total else 0
	local remaining = math.max(0, input.Target - total)
	if remaining <= 0 then
		-- 목표를 이미 채웠는데 해금되지 않은 상태(설정이 바뀌어 목표가 낮아졌다)는 돈을 받지 않고 해금만 마무리한다(accepted 0)
		return CODE.Ok, 0, entry, total
	end
	if input.Amount < minimum and input.Amount < remaining then
		return CODE.TooSmall, 0, nil, 0
	end
	return CODE.Ok, math.min(input.Amount, remaining), entry, total
end

function Refinery.quote(cfg: any, ledger: Ledger, input: DonateInput): (string, number)
	local code, accepted = checkDonation(cfg, ledger, input)
	return code, accepted
end

function Refinery.donate(cfg: any, ledger: Ledger, input: DonateInput): (string, number, boolean)
	local code, accepted, entry, total = checkDonation(cfg, ledger, input)
	if code ~= CODE.Ok then
		return code, 0, false
	end
	local vehicleId: string = input.VehicleId
	local userKey: string = input.UserKey
	local record = entry.Funding[vehicleId]
	if record == nil then
		record = { Total = 0, Donors = {} }
		entry.Funding[vehicleId] = record
	end
	record.Total = total + accepted
	if accepted > 0 then
		record.Donors[userKey] = (record.Donors[userKey] or 0) + accepted
	end
	if record.Total >= input.Target then
		entry.Unlocked[vehicleId] = true
		entry.Funding[vehicleId] = nil
		return CODE.Ok, accepted, true
	end
	return CODE.Ok, accepted, false
end

----------------------------------------------------------------------
-- 북마크
----------------------------------------------------------------------

local function savedOf(ledger: Ledger, userKey: string): { string }
	return (ledger :: any).Saved[userKey] or {}
end

function Refinery.bookmark(cfg: any, ledger: Ledger, userKey: any, refineryId: any): string
	local limit = numberOf(tableOf(cfg, "Bookmarks", "Config.Refinery"), "MaxPerPlayer", "Config.Refinery.Bookmarks")
	if not isKey(userKey) then
		return CODE.BadUser
	end
	if not Refinery.has(ledger, refineryId) then
		return CODE.NoRefinery
	end
	local list = savedOf(ledger, userKey)
	if table.find(list, refineryId) ~= nil then
		return CODE.AlreadyBookmarked
	end
	if #list >= limit then
		return CODE.BookmarkLimit
	end
	local copy = table.clone(list)
	table.insert(copy, refineryId);
	(ledger :: any).Saved[userKey] = copy
	return CODE.Ok
end

function Refinery.unbookmark(ledger: Ledger, userKey: any, refineryId: any): string
	if not isKey(userKey) then
		return CODE.BadUser
	end
	local list = savedOf(ledger, userKey)
	local index = if isKey(refineryId) then table.find(list, refineryId) else nil
	if index == nil then
		return CODE.NotBookmarked
	end
	local copy = table.clone(list)
	table.remove(copy, index);
	(ledger :: any).Saved[userKey] = if #copy == 0 then nil else copy
	return CODE.Ok
end

function Refinery.touchLastUsed(ledger: Ledger, userKey: any, refineryId: any): string
	if not isKey(userKey) then
		return CODE.BadUser
	end
	if not Refinery.has(ledger, refineryId) then
		return CODE.NoRefinery
	end
	(ledger :: any).Last[userKey] = refineryId
	return CODE.Ok
end

function Refinery.isBookmarked(ledger: Ledger, userKey: any, refineryId: any): boolean
	if not isKey(userKey) or not isKey(refineryId) then
		return false
	end
	return table.find(savedOf(ledger, userKey), refineryId) ~= nil or (ledger :: any).Last[userKey] == refineryId
end

function Refinery.bookmarksOf(ledger: Ledger, userKey: any): { { Id: string, Saved: boolean, Last: boolean } }
	local result: { { Id: string, Saved: boolean, Last: boolean } } = {}
	if not isKey(userKey) then
		return result
	end
	local last = (ledger :: any).Last[userKey]
	local sawLast = false
	for _, id in savedOf(ledger, userKey) do
		table.insert(result, { Id = id, Saved = true, Last = last == id })
		if last == id then
			sawLast = true
		end
	end
	if last ~= nil and not sawLast then
		table.insert(result, { Id = last, Saved = false, Last = true })
	end
	return result
end

function Refinery.clearUser(ledger: Ledger, userKey: any): number
	if not isKey(userKey) then
		return 0
	end
	local cleared = #savedOf(ledger, userKey);
	(ledger :: any).Saved[userKey] = nil
	if (ledger :: any).Last[userKey] ~= nil then
		(ledger :: any).Last[userKey] = nil
		cleared += 1
	end
	return cleared
end

----------------------------------------------------------------------
-- 소환 허용·부지
----------------------------------------------------------------------

function Refinery.canSummon(ledger: Ledger, input: SummonInput): string
	if type(input) ~= "table" or not isKey(input.UserKey) then
		return CODE.BadUser
	end
	if not Refinery.has(ledger, input.RefineryId) then
		return CODE.NoRefinery
	end
	if not Refinery.isUnlocked(ledger, input.RefineryId, input.VehicleId) then
		return CODE.NotUnlocked
	end
	if input.AtRefinery ~= true and not Refinery.isBookmarked(ledger, input.UserKey, input.RefineryId) then
		return CODE.NotAccessible
	end
	return CODE.Ok
end

function Refinery.checkSite(cfg: any, input: SiteInput): string
	local build = tableOf(cfg, "Build", "Config.Refinery")
	local baseMin = numberOf(build, "MinBaseDistance", "Config.Refinery.Build")
	local spacing = numberOf(build, "MinRefinerySpacing", "Config.Refinery.Build")
	local maxDelta = numberOf(build, "MaxHeightDelta", "Config.Refinery.Build")
	if type(input) ~= "table" then
		return SITE.NotFlat
	end
	local baseDistance, refineryDistance = input.BaseDistance, input.RefineryDistance
	if type(baseDistance) ~= "number" or baseDistance ~= baseDistance or baseDistance < baseMin then
		return SITE.TooCloseBase
	end
	if type(refineryDistance) ~= "number" or refineryDistance ~= refineryDistance or refineryDistance < spacing then
		return SITE.TooCloseRefinery
	end
	local heights = input.Heights
	if type(heights) ~= "table" or #heights < FLAT_SAMPLES then
		return SITE.NotFlat
	end
	local low, high = math.huge, -math.huge
	for index = 1, #heights do
		local height = heights[index]
		if not isFinite(height) then
			return SITE.NotFlat
		end
		low = math.min(low, height)
		high = math.max(high, height)
	end
	if high - low > maxDelta then
		return SITE.NotFlat
	end
	return SITE.Ok
end

return Refinery
