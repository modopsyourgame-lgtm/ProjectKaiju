--!strict
-- [순수] 민간 차량 소환 규칙과 배치(10a단계 farm-logic). 계약: docs/stages/stage-10a.md §3.4, 결정 D-251~D-253.
-- 사양: "무기, 민간 차량(임시 2종), 개조 부품은 두 가지 방법으로 얻는다 … 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." "소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남는다." "서버 권한: 소환은 서버에서만 확정한다."
-- 군인의 소환(Logic/VehicleRules.checkSummon, 기지 패드)은 그대로고, 민간인은 기지 패드가 없으므로 이 모듈의 검사(check)와 플레이어 앞 지면 배치(candidates/probeBox/evaluate)를 쓴다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 설정·레지스트리는 인자(cfg = Config.Vehicle, farm = Config.Farm.Summon, registry = Data/Vehicles). 설정 오류는 error, 외부 값(리모트 인자)은 코드로.
--
-- ■ Code: VehicleRules.Code 와 같은 문자열 + NoSpace. (Ok·Invalid·Disabled·WrongFaction·NotAlive·NotReady·NotUnlocked·Cooldown·LimitReached·Failed 는 같은 의미)
-- ■ check(cfg, registry, input) → (Code, Source?): 첫 실패에서 멈춘다. 순서(VehicleRules.checkSummon 의 1~7)와 같다:
--     1) Invalid        VehicleId 가 문자열이 아니거나 registry.Info 에 없다
--     2) Disabled       cfg.Summon.EnabledClasses[Info.Class] ~= true
--     3) WrongFaction   Faction 이 nil 이거나 cfg.Summon.SummonFactions[Faction] ~= true 이거나 Info.Faction ~= Faction (민간인이 군 차량을, 군인이 민간 차량을 이 경로로는 못 부른다 — 군인은 군 소환 경로)
--     4) NotAlive       Alive ~= true
--     5) NotReady       Ready ~= true
--     6) NotUnlocked    Unlocked ~= true 이고 HasFarmRight ~= true  (포인트 해금도 파밍 권리도 없다)
--     7) Cooldown       VehicleRules.cooldownLeft 와 같은 식: LastSummonAt ~= nil 이고 Now - LastSummonAt < cfg.Summon.Cooldown
--     8) LimitReached   LiveCount - ReplacedCount >= cfg.Summon.MaxTotalVehicles   (배치 점검보다 먼저 — 배치는 Raycast·공간 질의라 비싸다)
--   통과하면 (Ok, Source). Source = "Unlocked"(Unlocked == true — 해금이 있으면 항상 이것을 쓴다, 파밍 권리를 아끼려고) | "Farmed"(해금이 없고 HasFarmRight == true) | "Refinery"(D-403: RefineryRight == true — 정제소에서 해금된 군 차량, 해금·파밍 권리 불필요). 실패하면 Source 는 nil.
--   NoSpace(배치 실패)는 check 의 몫이 아니다 — 연결부가 candidates 를 점검한 뒤 모두 실패하면 NoSpace 로 거절한다(8 뒤, 9번째 자리).
-- ■ yawDegrees(lookX, lookZ) → number: 차량이 (lookX, lookZ) 방향(수평)을 향하게 하는 Roblox CFrame.Angles(0, rad(yaw), 0) 의 yaw(도) = deg(atan2(-lookX, -lookZ)). 길이 0·비유한이면 0.
-- ■ candidates(farm, origin, look) → { Candidate }: farm = Config.Farm.Summon, origin = { x, y, z }(플레이어 루트), look = { x, z }(수평 시선, 정규화는 이 함수가 한다 — 길이 0·비유한이면 (0, -1) = Roblox 기본 정면).
--     Forward = 시선 단위벡터 f, Right = (-f.z, f.x)(Roblox 에서 시선이 -Z 일 때 +X). Candidate = { Index, x, z, Yaw(도) }, x = origin.x + f.x × Forward + Right.x × Right, z 도 같은 식. Yaw = yawDegrees(f) 로 후보 모두 같다. 순서 = farm.Candidates 순서(첫 빈자리 우선), Index 는 1 부터.
-- ■ probeBox(farm, bodySize) → { Size: { x, y, z }, Lift: number }: bodySize = { x, y, z } 이름 키 또는 Assets/Vehicles[ID].Size 의 { x, y, z } 배열(둘 다 받는다). Size = { x + 2 × farm.BoxClearance, y + farm.BoxExtraHeight, z + 2 × farm.BoxClearance }, Lift = farm.BoxLift.
--     연결부가 후보 위치의 지면 높이 + Lift + Size.y / 2 를 중심 높이로 GetPartBoundsInBox 를 부른다(지형이 상자에 걸리지 않게 Lift).
-- ■ evaluate(farm, probe) → (boolean, string): probe = { OriginFootY: number(플레이어 발밑 높이 = 루트 Y - farm.RootToFoot), HitGround: boolean, GroundY: number?, NormalY: number?, IsWater: boolean?, Overlaps: number(상자와 겹친 CanCollide 파트 수) }.
--     첫 실패에서 멈춘다: "NoGround"(HitGround ~= true 이거나 GroundY·NormalY 가 유한하지 않음) → "Water"(IsWater == true) → "Steep"(NormalY < farm.MinNormalY) → "StepUp"(GroundY - OriginFootY > farm.MaxStepUp) → "StepDown"(OriginFootY - GroundY > farm.MaxStepDown) → "Blocked"(Overlaps > 0) → (true, "Ok"). 경계 값은 통과.
--     (연결부 순서: 후보마다 Raycast → evaluate 의 앞 단계들을 위한 probe 를 만들고, Overlaps 는 앞 단계를 통과했을 때만 공간 질의로 채운다. 그래서 Overlaps 를 아직 모르면 0 으로 넘겨 앞 단계만 판정해도 된다.)

local FarmSummon = {}

export type Source = "Unlocked" | "Farmed" | "Refinery"
export type Candidate = { Index: number, x: number, z: number, Yaw: number }
export type Probe = {
	OriginFootY: number,
	HitGround: boolean,
	GroundY: number?,
	NormalY: number?,
	IsWater: boolean?,
	Overlaps: number,
}

-- VehicleRules.Code 와 같은 문자열(Strings.Farm.Garage.Results 가 Ok 를 뺀 전부 + Error 를 덮어야 한다 — farm_config.spec)
FarmSummon.Code = {
	Ok = "Ok",
	Invalid = "Invalid",
	Disabled = "Disabled",
	WrongFaction = "WrongFaction",
	NotAlive = "NotAlive",
	NotReady = "NotReady",
	NotUnlocked = "NotUnlocked",
	Cooldown = "Cooldown",
	LimitReached = "LimitReached",
	NoSpace = "NoSpace",
	Failed = "Failed",
}
FarmSummon.SourceKind = { Unlocked = "Unlocked", Farmed = "Farmed", Refinery = "Refinery" }

export type SummonInput = {
	VehicleId: any, -- 클라이언트가 보낸 값 그대로(문자열이 아닐 수 있다)
	Faction: string?,
	Alive: boolean,
	Ready: boolean,
	Unlocked: boolean, -- ShopService.isUnlocked(player, VehicleId)
	HasFarmRight: boolean, -- FarmService.hasVehicleRight(player, VehicleId)
	RefineryRight: boolean?, -- D-403: 정제소에서 해금된 군 차량을 소환한다(RefineryService 가 서버에서 이미 검증한 뒤 켠다). 민간인이 군 차량(Info.Faction Military)을 부를 수 있고 해금·파밍 권리는 요구하지 않는다
	Now: number,
	LastSummonAt: number?,
	LiveCount: number,
	ReplacedCount: number,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error("FarmSummon: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function numberOf(tbl: any, key: any, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("FarmSummon: " .. where .. "." .. tostring(key) .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

function FarmSummon.check(cfg: any, registry: any, input: SummonInput): (string, string?)
	local code = FarmSummon.Code
	local summon = tableOf(cfg, "Summon", "cfg")
	local cooldown = numberOf(summon, "Cooldown", "cfg.Summon")
	local maxTotal = numberOf(summon, "MaxTotalVehicles", "cfg.Summon")
	local infos = tableOf(registry, "Info", "registry")

	-- 1) Invalid
	local vehicleId: any = input.VehicleId
	local info = if type(vehicleId) == "string" then infos[vehicleId] else nil
	if info == nil then
		return code.Invalid, nil
	end
	-- 2) Disabled
	local enabled: any = summon.EnabledClasses
	if type(enabled) ~= "table" or enabled[info.Class] ~= true then
		return code.Disabled, nil
	end
	-- 3) WrongFaction
	local faction = input.Faction
	local allowed: any = summon.SummonFactions
	-- D-403: 정제소 권리로는 민간인이 군 차량을 부를 수 있다(그 밖의 경로는 차량 진영 = 소환자 진영이어야 한다)
	local factionOk = info.Faction == faction
		or (input.RefineryRight == true and faction == "Civilian" and info.Faction == "Military")
	if faction == nil or type(allowed) ~= "table" or allowed[faction] ~= true or not factionOk then
		return code.WrongFaction, nil
	end
	-- 4) NotAlive
	if input.Alive ~= true then
		return code.NotAlive, nil
	end
	-- 5) NotReady
	if input.Ready ~= true then
		return code.NotReady, nil
	end
	-- 6) NotUnlocked(해금도 파밍 권리도 없다)
	if input.Unlocked ~= true and input.HasFarmRight ~= true and input.RefineryRight ~= true then
		return code.NotUnlocked, nil
	end
	-- 7) Cooldown
	local last = input.LastSummonAt
	if last ~= nil and input.Now - last < cooldown then
		return code.Cooldown, nil
	end
	-- 8) LimitReached(대체될 이전 차량 몫을 뺀 뒤 비교)
	if input.LiveCount - input.ReplacedCount >= maxTotal then
		return code.LimitReached, nil
	end
	if input.RefineryRight == true then
		return code.Ok, FarmSummon.SourceKind.Refinery
	end
	-- 해금이 있으면 항상 "Unlocked"(파밍 권리를 아낀다)
	if input.Unlocked == true then
		return code.Ok, FarmSummon.SourceKind.Unlocked
	end
	return code.Ok, FarmSummon.SourceKind.Farmed
end

-- 수평 시선의 단위 벡터. 길이 0·비유한이면 nil
local function unitLook(lookX: number, lookZ: number): (number?, number?)
	if not isFinite(lookX) or not isFinite(lookZ) then
		return nil, nil
	end
	local length = math.sqrt(lookX * lookX + lookZ * lookZ)
	if not isFinite(length) or length <= 0 then
		return nil, nil
	end
	return lookX / length, lookZ / length
end

function FarmSummon.yawDegrees(lookX: number, lookZ: number): number
	local fx, fz = unitLook(lookX, lookZ)
	if fx == nil or fz == nil then
		return 0
	end
	return math.deg(math.atan2(-fx, -fz)) + 0 -- + 0: -0 을 0 으로
end

function FarmSummon.candidates(
	farm: any,
	origin: { x: number, y: number, z: number },
	look: { x: number, z: number }
): { Candidate }
	local list: any = if type(farm) == "table" then farm.Candidates else nil
	if type(list) ~= "table" then
		error("FarmSummon: farm.Candidates 표가 없다", 2)
	end
	local fx, fz = unitLook(look.x, look.z)
	local forwardX: number = fx or 0
	local forwardZ: number = fz or -1 -- Roblox 기본 정면
	local rightX, rightZ = -forwardZ, forwardX
	local yaw = FarmSummon.yawDegrees(forwardX, forwardZ)

	local result: { Candidate } = {}
	for index, entry in list do
		local forward = numberOf(entry, "Forward", "farm.Candidates[" .. tostring(index) .. "]")
		local right = numberOf(entry, "Right", "farm.Candidates[" .. tostring(index) .. "]")
		table.insert(result, {
			Index = index,
			x = origin.x + forwardX * forward + rightX * right,
			z = origin.z + forwardZ * forward + rightZ * right,
			Yaw = yaw,
		})
	end
	return result
end

function FarmSummon.probeBox(
	farm: any,
	bodySize: any -- { x, y, z } 또는 Assets/Vehicles[ID].Size 의 { x, y, z } 배열(둘 다 받는다)
): {
	Size: { x: number, y: number, z: number },
	Lift: number,
}
	local clearance = numberOf(farm, "BoxClearance", "farm")
	local extraHeight = numberOf(farm, "BoxExtraHeight", "farm")
	local lift = numberOf(farm, "BoxLift", "farm")
	local bx = numberOf(bodySize, if bodySize.x ~= nil then "x" else 1, "bodySize")
	local by = numberOf(bodySize, if bodySize.y ~= nil then "y" else 2, "bodySize")
	local bz = numberOf(bodySize, if bodySize.z ~= nil then "z" else 3, "bodySize")
	return {
		Size = { x = bx + 2 * clearance, y = by + extraHeight, z = bz + 2 * clearance },
		Lift = lift,
	}
end

function FarmSummon.evaluate(farm: any, probe: Probe): (boolean, string)
	local minNormalY = numberOf(farm, "MinNormalY", "farm")
	local maxStepUp = numberOf(farm, "MaxStepUp", "farm")
	local maxStepDown = numberOf(farm, "MaxStepDown", "farm")

	local groundY: any = probe.GroundY
	local normalY: any = probe.NormalY
	if probe.HitGround ~= true or not isFinite(groundY) or not isFinite(normalY) then
		return false, "NoGround"
	end
	if probe.IsWater == true then
		return false, "Water"
	end
	if normalY < minNormalY then
		return false, "Steep"
	end
	if groundY - probe.OriginFootY > maxStepUp then
		return false, "StepUp"
	end
	if probe.OriginFootY - groundY > maxStepDown then
		return false, "StepDown"
	end
	if probe.Overlaps > 0 then
		return false, "Blocked"
	end
	return true, "Ok"
end

return FarmSummon
