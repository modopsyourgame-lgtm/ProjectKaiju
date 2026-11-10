--!strict
-- [순수] 항공모함 갑판 배치(7b단계 deck-logic). 계약: docs/stages/stage-7b.md §3.1, 결정 D-188~D-195. 서버 VehicleService(갑판 항공 패드)와 SpawnChoiceService(갑판 부활 위치)가 쓴다.
-- 사양: "항공모함: 모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다." — 이 모듈은 갑판의 로컬 오프셋(Data/Vehicles.Info[ID].Deck)을 항모의 "현재" 위치·방향의 월드 좌표로 바꾼다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). cfg = Config.Carrier(섹션 전체), deck = Data/Vehicles.Info[Mil_Carrier_T1].Deck. 설정 오류(키 누락·유한하지 않은 값)는 error, 외부 값(항모 위치·속도)이 유한하지 않으면 안전한 값으로 처리한다.
--
-- ■ 좌표. 항모 몸체(PrimaryPart) 중심 월드 위치 Position = {x, y, z}, 방위 Yaw(라디안) = CFrame.Angles(0, Yaw, 0) 와 같은 방향(앞 = (-sin Yaw, -cos Yaw)). 항모는 yaw 만 돈다고 본다(피치·롤 무시: 서버가 AlignOrientation yaw 로만 구동 — 7a).
--   로컬 오프셋 {x(오른쪽), y(위), z(앞은 -Z)} → 월드: x' = Position.x + ox·cos(Yaw) + oz·sin(Yaw), z' = Position.z - ox·sin(Yaw) + oz·cos(Yaw), y' = Position.y + oy. (CFrame.Angles(0, Yaw, 0) 회전과 같다.)
--   Carrier = { Id: string, Position: Vec3, Yaw: number, Speed: number }. Speed = 수평 속력(studs/초, 부호 없음 — 연결부가 AssemblyLinearVelocity 의 x·z 로 구한다).
--
-- ■ yawOf(lookX, lookZ): LookVector 의 수평 성분으로 Yaw(라디안) = atan2(-lookX, -lookZ). 둘 다 0 이거나 유한하지 않으면 0.
-- ■ carrierId(serial): 서버가 차량 생성 때 매기는 일련번호(양의 정수, 아니면 error) → 항모 식별자 문자열 "C" .. 정수. 소유자·차량 ID 와 무관(플레이어당 1척이라는 규칙이 바뀌어도 유일하다). 클라이언트는 이 문자열을 그대로 서버에 되돌려 보낸다.
-- ■ isStill(cfg, speed): speed 가 유한하고 <= cfg.Deck.MaxSummonSpeed 이면 true. 유한하지 않으면 false(모르면 못 쓴다).
-- ■ worldPads(cfg, deck, carrier) → { WorldPad }: deck.Pads 순서 그대로. 각 항목 = VehicleRules.Pad 의 갑판 모양
--     { Id = carrier.Id .. "/" .. pad.Id, Kind = "Air", x, z(월드), Yaw = 도(carrier.Yaw 를 도로 바꾼 값 + pad.Yaw), Y = carrier.Position.y + deck.TopY + cfg.Deck.PadThickness, Deck = true, Carrier = carrier.Id,
--       Moving = not isStill(cfg, carrier.Speed), Range = cfg.Deck.SummonRange, MaxVerticalGap = cfg.Deck.MaxVerticalGap }
--   carrier 의 위치·방위가 유한하지 않으면 빈 목록(NaN 패드를 만들지 않는다). 항모가 살아 있는지·아군인지는 호출자가 거른다(이 모듈은 모른다).
-- ■ worldSpawns(cfg, deck, carrier) → { WorldSpawn }: deck.Spawns 순서 그대로. 각 항목 { Id = carrier.Id .. "/" .. spawn.Id, Position = 월드 {x, y, z}(y = carrier.Position.y + deck.TopY + cfg.Spawn.HeightOffset — 캐릭터 루트 높이), Yaw = carrier.Yaw + rad(spawn.Yaw) }. 위치가 유한하지 않으면 빈 목록.
-- ■ occupiedSpawns(cfg, spawns, positions) → { boolean }: spawns 와 같은 길이·순서. positions(월드 {x,y,z} 목록 — 살아 있는 다른 캐릭터 루트) 중 하나라도 그 지점과 수평 거리 <= cfg.Spawn.OccupyRadius ∧ |높이 차| <= cfg.Spawn.OccupyVerticalGap 이면 true(경계 포함). 유한하지 않은 위치는 무시.
-- ■ pickSpawnIndex(count, cursor, occupied) → (index?, nextCursor): 순환 + 비어 있는 지점 우선. cursor(0 이상 정수, 아니면 0 으로 본다)에서 시작해 count 칸을 한 바퀴 돌며 occupied[i] ~= true 인 첫 칸의 번호(1~count)를 돌려주고, 모두 사용 중이면 cursor 차례의 칸을 그대로 돌려준다.
--   nextCursor = (고른 칸 번호) % count(다음 차례 = 고른 칸의 다음). count 가 양의 정수가 아니면 (nil, 0). occupied 가 nil 이면 모두 비어 있다고 본다.
-- ■ takeoffRun(model, stats) → number: 이륙 활주에 필요한 거리(studs). FixedWing = TakeoffSpeed^2 / (2 × Acceleration)(정지에서 이륙 속도까지 등가속), Rotary 는 0(수직 이착륙). stats = Config.Aircraft.Stats[ID], model = Data/Vehicles.Info[ID].FlightModel. 설정 오류면 error.
-- ■ runToBow(deck, hullHalfLength, pad) → number: 패드 중심에서 선수 끝(앞 = -Z, 로컬 z = -hullHalfLength)까지의 거리 = pad.Offset[3] + hullHalfLength(선수 쪽으로 활주). 설정 스펙이 takeoffRun × cfg.Deck.TakeoffMarginRatio <= runToBow 를 검사한다.

local CarrierDeck = {}

export type Vec3 = { x: number, y: number, z: number }
export type Carrier = { Id: string, Position: Vec3, Yaw: number, Speed: number }
export type DeckEntry = { Id: string, Offset: { number }, Yaw: number }
export type Deck = { TopY: number, Pads: { DeckEntry }, Spawns: { DeckEntry } }
export type WorldPad = {
	Id: string,
	Kind: string,
	x: number,
	z: number,
	Yaw: number,
	Y: number,
	Deck: boolean,
	Carrier: string,
	Moving: boolean,
	Range: number,
	MaxVerticalGap: number,
}
export type WorldSpawn = { Id: string, Position: Vec3, Yaw: number }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 설정 값 읽기(설정 오류면 error)
local function configNumber(cfg: any, section: string, key: string): number
	local tbl: any = if type(cfg) == "table" then cfg[section] else nil
	local value: any = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("CarrierDeck: cfg." .. section .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function deckEntries(deck: any, key: string): { DeckEntry }
	local list: any = if type(deck) == "table" then deck[key] else nil
	if type(list) ~= "table" then
		error("CarrierDeck: deck." .. key .. " 배열이 없다", 3)
	end
	if not isFinite(deck.TopY) then
		error("CarrierDeck: deck.TopY 는 유한한 숫자여야 한다", 3)
	end
	return list
end

local function entryOffset(entry: any, where: string): (number, number)
	local offset: any = if type(entry) == "table" then entry.Offset else nil
	if type(offset) ~= "table" or not isFinite(offset[1]) or not isFinite(offset[2]) or not isFinite(offset[3]) then
		error("CarrierDeck: " .. where .. ".Offset 은 유한한 숫자 3개여야 한다", 3)
	end
	if type(entry.Id) ~= "string" or not isFinite(entry.Yaw) then
		error("CarrierDeck: " .. where .. " 의 Id(문자열)·Yaw(숫자)가 필요하다", 3)
	end
	return offset[1], offset[3]
end

-- 항모의 위치·방위가 유한한가(아니면 NaN 패드를 만들지 않는다)
local function carrierUsable(carrier: any): boolean
	local position: any = if type(carrier) == "table" then carrier.Position else nil
	return type(position) == "table"
		and isFinite(position.x)
		and isFinite(position.y)
		and isFinite(position.z)
		and isFinite(carrier.Yaw)
end

function CarrierDeck.carrierId(serial: number): string
	if not isFinite(serial) or serial < 1 or serial ~= math.floor(serial) then
		error("CarrierDeck.carrierId: serial 은 양의 정수여야 한다", 2)
	end
	return string.format("C%d", serial)
end

function CarrierDeck.yawOf(lookX: number, lookZ: number): number
	if not isFinite(lookX) or not isFinite(lookZ) or (lookX == 0 and lookZ == 0) then
		return 0
	end
	return math.atan2(-lookX, -lookZ)
end

function CarrierDeck.isStill(cfg: any, speed: number): boolean
	local limit = configNumber(cfg, "Deck", "MaxSummonSpeed")
	return isFinite(speed) and speed <= limit
end

function CarrierDeck.worldPads(cfg: any, deck: Deck, carrier: Carrier): { WorldPad }
	local range = configNumber(cfg, "Deck", "SummonRange")
	local gap = configNumber(cfg, "Deck", "MaxVerticalGap")
	local thickness = configNumber(cfg, "Deck", "PadThickness")
	local entries = deckEntries(deck, "Pads")
	local moving = not CarrierDeck.isStill(cfg, carrier.Speed)
	local pads: { WorldPad } = {}
	if not carrierUsable(carrier) then
		return pads
	end
	local cosYaw, sinYaw = math.cos(carrier.Yaw), math.sin(carrier.Yaw)
	for index, pad in entries do
		local ox, oz = entryOffset(pad, "deck.Pads[" .. index .. "]")
		table.insert(pads, {
			Id = carrier.Id .. "/" .. pad.Id,
			Kind = "Air",
			x = carrier.Position.x + ox * cosYaw + oz * sinYaw,
			z = carrier.Position.z - ox * sinYaw + oz * cosYaw,
			Yaw = math.deg(carrier.Yaw) + pad.Yaw,
			Y = carrier.Position.y + deck.TopY + thickness,
			Deck = true,
			Carrier = carrier.Id,
			Moving = moving,
			Range = range,
			MaxVerticalGap = gap,
		})
	end
	return pads
end

function CarrierDeck.worldSpawns(cfg: any, deck: Deck, carrier: Carrier): { WorldSpawn }
	local heightOffset = configNumber(cfg, "Spawn", "HeightOffset")
	local entries = deckEntries(deck, "Spawns")
	local spawns: { WorldSpawn } = {}
	if not carrierUsable(carrier) then
		return spawns
	end
	local cosYaw, sinYaw = math.cos(carrier.Yaw), math.sin(carrier.Yaw)
	for index, spawn in entries do
		local ox, oz = entryOffset(spawn, "deck.Spawns[" .. index .. "]")
		table.insert(spawns, {
			Id = carrier.Id .. "/" .. spawn.Id,
			Position = {
				x = carrier.Position.x + ox * cosYaw + oz * sinYaw,
				y = carrier.Position.y + deck.TopY + heightOffset,
				z = carrier.Position.z - ox * sinYaw + oz * cosYaw,
			},
			Yaw = carrier.Yaw + math.rad(spawn.Yaw),
		})
	end
	return spawns
end

function CarrierDeck.occupiedSpawns(cfg: any, spawns: { WorldSpawn }, positions: { Vec3 }): { boolean }
	local radius = configNumber(cfg, "Spawn", "OccupyRadius")
	local verticalGap = configNumber(cfg, "Spawn", "OccupyVerticalGap")
	local result: { boolean } = {}
	for _, spawn in spawns do
		local occupied = false
		for _, position in positions do
			if type(position) == "table" and isFinite(position.x) and isFinite(position.y) and isFinite(position.z) then
				local dx, dz = position.x - spawn.Position.x, position.z - spawn.Position.z
				if
					math.sqrt(dx * dx + dz * dz) <= radius
					and math.abs(position.y - spawn.Position.y) <= verticalGap
				then
					occupied = true
					break
				end
			end
		end
		table.insert(result, occupied)
	end
	return result
end

function CarrierDeck.pickSpawnIndex(count: number, cursor: number?, occupied: { boolean }?): (number?, number)
	if not isFinite(count) or count < 1 or count ~= math.floor(count) then
		return nil, 0
	end
	local start = 0
	if cursor ~= nil and isFinite(cursor) and cursor >= 0 and cursor == math.floor(cursor) then
		start = cursor % count
	end
	local picked = start + 1 -- 모두 사용 중이면 순환 차례의 칸
	if occupied ~= nil then
		for step = 0, count - 1 do
			local index = (start + step) % count + 1
			if occupied[index] ~= true then
				picked = index
				break
			end
		end
	end
	return picked, picked % count
end

function CarrierDeck.takeoffRun(model: string, stats: any): number
	if model == "Rotary" then
		return 0
	end
	if model ~= "FixedWing" then
		error("CarrierDeck.takeoffRun: 모르는 FlightModel: " .. tostring(model), 2)
	end
	local speed: any = if type(stats) == "table" then stats.TakeoffSpeed else nil
	local acceleration: any = if type(stats) == "table" then stats.Acceleration else nil
	if not isFinite(speed) or speed < 0 or not isFinite(acceleration) or acceleration <= 0 then
		error("CarrierDeck.takeoffRun: stats.TakeoffSpeed(0 이상)·Acceleration(양수)이 필요하다", 2)
	end
	return speed * speed / (2 * acceleration)
end

function CarrierDeck.runToBow(_deck: Deck, hullHalfLength: number, pad: DeckEntry): number
	local offset: any = if type(pad) == "table" then pad.Offset else nil
	if type(offset) ~= "table" or not isFinite(offset[3]) then
		error("CarrierDeck.runToBow: pad.Offset[3] 이 필요하다", 2)
	end
	if not isFinite(hullHalfLength) then
		error("CarrierDeck.runToBow: hullHalfLength 는 유한한 숫자여야 한다", 2)
	end
	return offset[3] + hullHalfLength
end

return CarrierDeck
