--!strict
-- [순수] 군인 스폰 지점 선택 규칙(7b단계 deck-logic). 계약: docs/stages/stage-7b.md §3.5, 결정 D-192~D-195. 서버 SpawnChoiceService 가 쓴다(클라이언트는 표시용 목록만 받는다 — 판정은 서버).
-- 사양: "항공모함: 모든 군인이 항모 갑판을 스폰 지점으로 골라 …", "군대는 기지에서 스폰한다." — 선택값은 nil(= 기지, 기존 기지 스폰 그대로) 또는 아군 항모 식별자 문자열(CarrierDeck.carrierId 가 만든 값).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). cfg = Config.Carrier(섹션 전체: SpawnChoice·Deck 를 읽는다). 설정 오류는 error, 외부 값(리모트 인자)은 오류 대신 코드로 처리한다.
--
-- ■ 입력 CarrierEntry = { Id: string, Faction: string, Alive: boolean, OwnerUserId: number?, OwnerName: string?, Speed: number }  — 서버가 VehicleService.getCarriers() 로 모은 항모 목록(생성 순서). Faction = 항모 진영(Data/Vehicles.Info[ID].Faction).
-- ■ Code = { Ok, Invalid, WrongFaction, NotFound } (Strings.SpawnChoice.Results 가 모두 가진다. 클라이언트 전용 Error 는 Code 에 없다)
-- ■ validate(cfg, input) → (code, choice?): input = { Choice: any, Faction: string?, MilitaryFaction: string, Carriers: { CarrierEntry } }. 검사 순서(첫 실패에서 멈춘다):
--     1) WrongFaction  Faction 이 nil 이거나 MilitaryFaction 과 다르다(군대만 고를 수 있다)
--     2) Invalid       Choice 가 nil 도 문자열도 아니다 / 빈 문자열 / 길이 > cfg.SpawnChoice.MaxIdLength
--     3) NotFound      Choice 가 문자열인데 Carriers 중 Id 가 같고 Alive == true 이고 Faction == MilitaryFaction 인 항목이 없다(없는 항모·파괴된 항모·다른 진영 차량)
--     4) Ok            Choice == nil → (Ok, nil)(기지), 아니면 (Ok, Choice)
-- ■ listChoices(cfg, carriers, viewerUserId, militaryFaction) → { ChoiceEntry }: ChoiceEntry = { Id: string, OwnerName: string?, IsMine: boolean, DeckUsable: boolean }.
--     Alive ∧ Faction == militaryFaction 인 항모만. IsMine = OwnerUserId ~= nil ∧ OwnerUserId == viewerUserId. DeckUsable = CarrierDeck.isStill 와 같은 규칙(속력 <= cfg.Deck.MaxSummonSpeed, 유한). 정렬: IsMine 인 항목 먼저, 나머지는 입력 순서. 개수 상한 cfg.SpawnChoice.MaxListed(넘으면 뒤를 자른다).
-- ■ resolve(current, carriers, militaryFaction) → (effective: string?, reason: string?): 부활 시점의 최종 선택. current == nil → (nil, nil). 목록에 Alive ∧ 아군 항목이 있으면 (current, nil). 없으면(사라졌거나 죽음) (nil, Reason.CarrierGone) — 서버는 선택을 지우고 기지로 스폰한다(오류 없음).
-- ■ shouldNotify(cfg, reason) → boolean: cfg.SpawnChoice.NoticeReasons[reason] == true.

local SpawnChoice = {}

export type CarrierEntry = {
	Id: string,
	Faction: string,
	Alive: boolean,
	OwnerUserId: number?,
	OwnerName: string?,
	Speed: number,
}
export type ChoiceEntry = { Id: string, OwnerName: string?, IsMine: boolean, DeckUsable: boolean }
export type ValidateInput = { Choice: any, Faction: string?, MilitaryFaction: string, Carriers: { CarrierEntry } }

SpawnChoice.Code = { Ok = "Ok", Invalid = "Invalid", WrongFaction = "WrongFaction", NotFound = "NotFound" }
SpawnChoice.Reason = { CarrierGone = "CarrierGone", Faction = "Faction" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function sectionOf(cfg: any, name: string): any
	local section: any = if type(cfg) == "table" then cfg[name] else nil
	if type(section) ~= "table" then
		error("SpawnChoice: cfg." .. name .. " 표가 없다", 3)
	end
	return section
end

local function numberOf(section: any, key: string, where: string): number
	local value: any = section[key]
	if not isFinite(value) then
		error("SpawnChoice: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

-- 살아 있는 아군 항모인가
local function usable(entry: any, militaryFaction: string): boolean
	return type(entry) == "table" and entry.Alive == true and entry.Faction == militaryFaction
end

function SpawnChoice.validate(cfg: any, input: ValidateInput): (string, string?)
	local code = SpawnChoice.Code
	local maxLength = numberOf(sectionOf(cfg, "SpawnChoice"), "MaxIdLength", "SpawnChoice")
	local choice: any = input.Choice

	-- 1) WrongFaction
	if input.Faction == nil or input.Faction ~= input.MilitaryFaction then
		return code.WrongFaction, nil
	end
	-- 2) Invalid
	if choice ~= nil and (type(choice) ~= "string" or choice == "" or #choice > maxLength) then
		return code.Invalid, nil
	end
	-- 3) NotFound
	if choice ~= nil then
		local found = false
		for _, entry in input.Carriers do
			if entry.Id == choice and usable(entry, input.MilitaryFaction) then
				found = true
				break
			end
		end
		if not found then
			return code.NotFound, nil
		end
	end
	-- 4) Ok
	return code.Ok, choice
end

function SpawnChoice.listChoices(
	cfg: any,
	carriers: { CarrierEntry },
	viewerUserId: number,
	militaryFaction: string
): { ChoiceEntry }
	local maxListed = math.max(0, math.floor(numberOf(sectionOf(cfg, "SpawnChoice"), "MaxListed", "SpawnChoice")))
	local maxSpeed = numberOf(sectionOf(cfg, "Deck"), "MaxSummonSpeed", "Deck")
	local mine: { ChoiceEntry } = {}
	local others: { ChoiceEntry } = {}
	for _, entry in carriers do
		if usable(entry, militaryFaction) then
			local isMine = entry.OwnerUserId ~= nil and entry.OwnerUserId == viewerUserId
			local item: ChoiceEntry = {
				Id = entry.Id,
				OwnerName = entry.OwnerName,
				IsMine = isMine,
				DeckUsable = isFinite(entry.Speed) and entry.Speed <= maxSpeed,
			}
			table.insert(if isMine then mine else others, item)
		end
	end
	local result: { ChoiceEntry } = {}
	for _, list in { mine, others } do
		for _, item in list do
			if #result >= maxListed then
				return result
			end
			table.insert(result, item)
		end
	end
	return result
end

function SpawnChoice.resolve(current: string?, carriers: { CarrierEntry }, militaryFaction: string): (string?, string?)
	if current == nil then
		return nil, nil
	end
	for _, entry in carriers do
		if entry.Id == current and usable(entry, militaryFaction) then
			return current, nil
		end
	end
	return nil, SpawnChoice.Reason.CarrierGone
end

function SpawnChoice.shouldNotify(cfg: any, reason: string): boolean
	local reasons: any = sectionOf(cfg, "SpawnChoice").NoticeReasons
	if type(reasons) ~= "table" then
		error("SpawnChoice: cfg.SpawnChoice.NoticeReasons 표가 없다", 2)
	end
	return reasons[reason] == true
end

return SpawnChoice
