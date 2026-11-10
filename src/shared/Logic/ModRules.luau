--!strict
-- [순수] 차량 개조 설치 검증과 효과 계산(10b단계 bm-logic). 계약: docs/stages/stage-10b.md §3.4, 결정 D-273~D-276.
-- 사양: "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량): 체력 증가·속도 증가·차량 위 무기 거치(민간인이 얻을 수 있는 무기만)·반사판·위장막", "군대는 건설과 개조를 할 수 없다", "서버 권한: 개조는 서버에서만 확정한다."
-- 포인트로 해금한 부품은 영구(소모 없음), 파밍한 부품은 설치하면 1개 소모한다(사양: 파밍한 것은 잃으면 사라진다). 해금이 있으면 해금을 우선한다(파밍 부품을 아낀다 — 10a FarmSummon 과 같은 원칙).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). cfg = Config.Mod, registry = Data/Mods. 설정 오류는 error, 외부 값(리모트 인자)은 오류 없이 코드로 거절한다.
--
-- ■ Code: Ok · Invalid · WrongFaction · NotAlive · NotReady · NoTarget · WrongVehicle · NotYours · Seated · TooFar · Cooldown · Already · NoPart · BadOption · Failed(서비스 전용: 효과 적용 실패 등).
--     Strings.Mod.Results 가 Ok 를 뺀 전부 + Error 를 덮어야 한다.
-- ■ vehicleCheck(cfg, target, requesterUserId) → Code: **차량이 개조 대상인가**(NoTarget → WrongVehicle → NotYours 순, 통과하면 Ok). target = { Alive: boolean, VehicleFaction: string?, IsDefault: boolean, OwnerUserId: number? }? (nil = 차량이 아님).
--     NoTarget(target 이 nil 이거나 Alive ~= true) → WrongVehicle(VehicleFaction ~= cfg.Install.TargetFaction) → NotYours(IsDefault ~= true 이고 OwnerUserId ~= requesterUserId 이고 cfg.Install.AllowOthersVehicles ~= true) → Ok.
--     대상 고르기(가장 가까운 개조 가능 차량)와 설치 검증이 같은 규칙을 쓰도록 분리했다.
-- ■ resolveOption(cfg, registry, modId, option, owned) → (boolean, string?): 설치 옵션 해석. Options 가 있는 개조(Data/Mods.Info[modId].Options == true = 무기 거치)는 option 이 cfg.WeaponMount.Allowed 의 키(문자열)여야 하고,
--     cfg.WeaponMount.RequireOwned == true 이면 owned[option] == true 여야 한다(owned = 그 무기를 해금했거나 지금 소지품에 가진 표 { [Wpn_* 상품 ID] = true }). 통과하면 (true, Allowed[option] = 차량 무기 ID). 실패하면 (false, nil).
--     Options 가 없는 개조는 option 이 nil 이어야 한다((true, nil), 값이 있으면 (false, nil)). modId 를 모르면 (false, nil).
-- ■ check(cfg, registry, input) → (Code, Source?, Resolved?): 설치 검증. 첫 실패에서 멈춘다. 순서:
--     1) Invalid       ModId 가 문자열이 아니거나 registry.Info 에 없다
--     2) WrongFaction  Faction ~= "Civilian"(Names.Faction.Civilian)        (사양: 군대는 개조 불가)
--     3) NotAlive      Alive ~= true
--     4) NotReady      Ready ~= true
--     5) 차량 검사     vehicleCheck(cfg, Target, UserId) 의 NoTarget·WrongVehicle·NotYours
--     6) Seated        cfg.Install.RequireEmpty == true 이고 (Seated == true 또는 Target.Occupied == true)
--     7) TooFar        Distance(플레이어 루트와 차량 PrimaryPart 의 수평 거리)가 유한하지 않거나 > cfg.Install.Range (경계 포함 = 통과)
--     8) Cooldown      LastInstallAt ~= nil 이고 Now - LastInstallAt < cfg.Install.Cooldown
--     9) Already       Installed == true(그 차량에 그 개조가 이미 있다)
--     10) NoPart       Unlocked ~= true 이고 FarmCount < 1 (해금도 파밍 부품도 없다. Debug.Mod.FreeInstall 이면 서비스가 이 검사를 건너뛴다 — 입력 FreeInstall == true 면 통과)
--     11) BadOption    resolveOption 이 false
--   통과하면 (Ok, Source, Resolved). Source = "Unlocked"(Unlocked == true — 해금이 있으면 항상 이것, 소모 없음) | "Farmed"(해금이 없고 FarmCount >= 1 — 서비스가 FarmService.consumeMod 로 1개 소모) | FreeInstall 이면 "Unlocked". Resolved = 거치할 차량 무기 ID(무기 거치만, 아니면 nil).
--   input = { ModId: any, Faction: string?, Alive: boolean, Ready: boolean, UserId: number, Target: TargetInput?(+ Occupied: boolean), Seated: boolean, Distance: number, Now: number, LastInstallAt: number?, Installed: boolean,
--             Unlocked: boolean, FarmCount: number, Option: any, Owned: { [string]: boolean }, FreeInstall: boolean? }.
-- ■ pickTarget(cfg, candidates) → string?: candidates = { { Key: string, Distance: number, Eligible: boolean } }. Eligible 이고 Distance <= cfg.Install.Range 인 것 중 Distance 가 가장 작은 Key(같으면 Key 사전순). 없으면 nil. 서버가 스냅샷 대상을 고르는 규칙이다.
-- ■ effects(cfg, registry, modIds, mountedWeapon) → Effects: 설치된 개조 목록(중복 무시)으로 { HealthScale, SpeedScale, DetectionScale, MountedWeapon, Camo }. 스케일은 해당 개조가 있으면 cfg.Effects.*, 없으면 1. MountedWeapon = Mod_WeaponMount 가 있을 때 인자 mountedWeapon(없으면 nil). Camo = Effect "Camo" 가 있는가.
--     한 종류당 1개이므로 곱셈 누적은 없다. 모르는 ID 는 무시한다.
-- ■ modsAttr(registry, modIds) → string?: Attr.VehicleMods 값 = registry.List 순서로 쉼표(",")로 이은 ID. 비어 있으면 nil(Attribute 를 지운다). parseModsAttr(value, maxLength) → { [string]: boolean }: 쉼표로 나눠 길이 1..maxLength 문자열만 true 로(비문자열이면 빈 표). 클라이언트가 읽는다.

local ModRules = {}

export type TargetInput = {
	Alive: boolean,
	VehicleFaction: string?,
	IsDefault: boolean,
	OwnerUserId: number?,
	Occupied: boolean?,
}
export type CheckInput = {
	ModId: any,
	Faction: string?,
	Alive: boolean,
	Ready: boolean,
	UserId: number,
	Target: TargetInput?,
	Seated: boolean,
	Distance: number,
	Now: number,
	LastInstallAt: number?,
	Installed: boolean,
	Unlocked: boolean,
	FarmCount: number,
	Option: any,
	Owned: { [string]: boolean },
	FreeInstall: boolean?,
}
export type Candidate = { Key: string, Distance: number, Eligible: boolean }
export type Effects = {
	HealthScale: number,
	SpeedScale: number,
	DetectionScale: number,
	MountedWeapon: string?,
	Camo: boolean,
}

ModRules.FACTION = "Civilian" -- Names.Faction.Civilian 과 같다(build_config.spec 가 일치를 검사)
ModRules.Code = {
	Ok = "Ok",
	Invalid = "Invalid",
	WrongFaction = "WrongFaction",
	NotAlive = "NotAlive",
	NotReady = "NotReady",
	NoTarget = "NoTarget",
	WrongVehicle = "WrongVehicle",
	NotYours = "NotYours",
	Seated = "Seated",
	TooFar = "TooFar",
	Cooldown = "Cooldown",
	Already = "Already",
	NoPart = "NoPart",
	BadOption = "BadOption",
	Failed = "Failed",
}
ModRules.Source = { Unlocked = "Unlocked", Farmed = "Farmed" } -- FarmSummon.SourceKind 와 같은 문자열

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- cfg[section][key] (설정 오류는 error)
local function setting(cfg: any, section: string, key: string): any
	local tbl = if type(cfg) == "table" then cfg[section] else nil
	local value = if type(tbl) == "table" then tbl[key] else nil
	if value == nil then
		error("ModRules: cfg." .. section .. "." .. key .. " 가 없다", 3)
	end
	return value
end

local function numberSetting(cfg: any, section: string, key: string): number
	local value = setting(cfg, section, key)
	if not isFinite(value) then
		error("ModRules: cfg." .. section .. "." .. key .. " 는 유한한 수여야 한다", 3)
	end
	return value
end

function ModRules.vehicleCheck(cfg: any, target: TargetInput?, requesterUserId: number): string
	local code = ModRules.Code
	if target == nil or target.Alive ~= true then
		return code.NoTarget
	end
	if target.VehicleFaction ~= setting(cfg, "Install", "TargetFaction") then
		return code.WrongVehicle
	end
	if
		target.IsDefault ~= true
		and target.OwnerUserId ~= requesterUserId
		and setting(cfg, "Install", "AllowOthersVehicles") ~= true
	then
		return code.NotYours
	end
	return code.Ok
end

function ModRules.resolveOption(
	cfg: any,
	registry: any,
	modId: any,
	option: any,
	owned: { [string]: boolean }
): (boolean, string?)
	local info = if type(modId) == "string" then registry.Info[modId] else nil
	if type(info) ~= "table" then
		return false, nil
	end
	if info.Options ~= true then
		return option == nil, nil
	end
	if type(option) ~= "string" then
		return false, nil
	end
	local resolved = setting(cfg, "WeaponMount", "Allowed")[option]
	if type(resolved) ~= "string" then
		return false, nil
	end
	if setting(cfg, "WeaponMount", "RequireOwned") == true and (type(owned) ~= "table" or owned[option] ~= true) then
		return false, nil
	end
	return true, resolved
end

function ModRules.check(cfg: any, registry: any, input: CheckInput): (string, string?, string?)
	local code = ModRules.Code
	local modId = input.ModId
	if type(modId) ~= "string" or type(registry.Info[modId]) ~= "table" then
		return code.Invalid, nil, nil
	end
	if input.Faction ~= ModRules.FACTION then
		return code.WrongFaction, nil, nil
	end
	if input.Alive ~= true then
		return code.NotAlive, nil, nil
	end
	if input.Ready ~= true then
		return code.NotReady, nil, nil
	end
	local targetCode = ModRules.vehicleCheck(cfg, input.Target, input.UserId)
	if targetCode ~= code.Ok then
		return targetCode, nil, nil
	end
	local target = input.Target :: TargetInput
	if setting(cfg, "Install", "RequireEmpty") == true and (input.Seated == true or target.Occupied == true) then
		return code.Seated, nil, nil
	end
	if not isFinite(input.Distance) or input.Distance > numberSetting(cfg, "Install", "Range") then
		return code.TooFar, nil, nil
	end
	local lastAt = input.LastInstallAt
	if lastAt ~= nil and input.Now - lastAt < numberSetting(cfg, "Install", "Cooldown") then
		return code.Cooldown, nil, nil
	end
	if input.Installed == true then
		return code.Already, nil, nil
	end
	local free = input.FreeInstall == true
	local farmed = isFinite(input.FarmCount) and input.FarmCount >= 1
	if input.Unlocked ~= true and not farmed and not free then
		return code.NoPart, nil, nil
	end
	local ok, resolved = ModRules.resolveOption(cfg, registry, modId, input.Option, input.Owned)
	if not ok then
		return code.BadOption, nil, nil
	end
	-- 해금이 있으면 항상 해금(소모 없음). 해금이 없고 파밍 부품만 있을 때만 Farmed(FreeInstall 은 소모하지 않는다)
	local source = ModRules.Source.Unlocked
	if input.Unlocked ~= true and not free and farmed then
		source = ModRules.Source.Farmed
	end
	return code.Ok, source, resolved
end

function ModRules.pickTarget(cfg: any, candidates: { Candidate }): string?
	local range = numberSetting(cfg, "Install", "Range")
	local best: Candidate? = nil
	for _, candidate in candidates do
		if
			type(candidate) == "table"
			and type(candidate.Key) == "string"
			and candidate.Eligible == true
			and isFinite(candidate.Distance)
			and candidate.Distance <= range
		then
			if
				best == nil
				or candidate.Distance < best.Distance
				or (candidate.Distance == best.Distance and candidate.Key < best.Key)
			then
				best = candidate
			end
		end
	end
	return if best ~= nil then best.Key else nil
end

function ModRules.effects(cfg: any, registry: any, modIds: { string }, mountedWeapon: string?): Effects
	local result: Effects = { HealthScale = 1, SpeedScale = 1, DetectionScale = 1, MountedWeapon = nil, Camo = false }
	local seen: { [string]: boolean } = {}
	for _, modId in modIds do
		local info = if type(modId) == "string" then registry.Info[modId] else nil
		if type(info) == "table" and not seen[modId] then
			seen[modId] = true
			local effect = info.Effect
			if effect == "HealthScale" then
				result.HealthScale = numberSetting(cfg, "Effects", "HealthScale")
			elseif effect == "SpeedScale" then
				result.SpeedScale = numberSetting(cfg, "Effects", "SpeedScale")
			elseif effect == "DetectionScale" then
				result.DetectionScale = numberSetting(cfg, "Effects", "DetectionScale")
			elseif effect == "WeaponMount" then
				result.MountedWeapon = mountedWeapon
			elseif effect == "Camo" then
				result.Camo = true
			end
		end
	end
	return result
end

function ModRules.modsAttr(registry: any, modIds: { string }): string?
	local present: { [string]: boolean } = {}
	for _, modId in modIds do
		if type(modId) == "string" then
			present[modId] = true
		end
	end
	local ordered: { string } = {}
	for _, modId in registry.List do
		if present[modId] then
			table.insert(ordered, modId)
		end
	end
	if #ordered == 0 then
		return nil
	end
	return table.concat(ordered, ",")
end

function ModRules.parseModsAttr(value: any, maxLength: number): { [string]: boolean }
	local result: { [string]: boolean } = {}
	if type(value) ~= "string" then
		return result
	end
	for piece in string.gmatch(value, "[^,]+") do
		if #piece >= 1 and #piece <= maxLength then
			result[piece] = true
		end
	end
	return result
end

return ModRules
