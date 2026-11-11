--!strict
-- [순수] 건물 조각 manifest: 형식·검증·플레이스홀더 박스 격자 생성기·조회 색인·좌표 변환(9a destruct-logic). 계약: docs/stages/stage-9a.md §3.1, 형식 문서 docs/MANIFEST_FORMAT.md, 결정 D-218·D-220.
-- 사양: "조각 정보는 manifest.json(조각별 이름, 경계 상자, 부피, 층 번호, 인접·지지 관계)으로 관리한다 … 지금은 플레이스홀더 건물을 박스 조각 격자로 만들되, 같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다."
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적, pairs 순서가 출력에 영향 없음). 좌표는 { x, y, z } 순수 표·studs. cfg 는 섹션 표(아래 각 함수). 설정 오류는 error(메시지에 Config 키),
-- 외부 값(JSON 에서 읽은 manifest)이 이상하면 error 가 아니라 validate 의 오류 목록으로 알린다(index 는 검증 통과한 manifest 만 받는다).
--
-- ■ 건물 로컬 좌표계: 원점 = 건물 바닥 중심(발자국 중심, 높이 0), +X = 건물 가로(w), +Y = 위, +Z = 건물 세로(d). 회전 전. 건물 경계 = x∈[-w/2, w/2], y∈[0, h], z∈[-d/2, d/2].
-- ■ Manifest(JSON 으로 그대로 직렬화되는 단순 표 — 함수·메타테이블·nil 구멍 없음):
--     { Version: 1, Name: string, Size: {x=w, y=h, z=d}, Floors: integer>=1, FloorHeight: number>0, Pieces: { Piece } }
--     Piece = { Name: string(유일), Center: Vec3(로컬), Size: Vec3(>0), Volume: number(>0, 실제 부피 — 자르고 합친 조각은 상자 부피보다 작을 수 있다), Floor: integer(0 = 바닥 층),
--               Neighbors: { string }(맞닿은 조각 이름, 대칭), SupportedBy: { string }(바로 아래 층에서 받쳐 주는 조각 이름. 바닥 층(Floor 0)은 빈 표 = 접지) }
--     Pieces 의 순서가 조각 번호(1부터)다. 서비스·순수 모듈은 이름이 아니라 번호로 일한다(index).
-- ■ validate(cfg = Config.Destruction.Manifest, manifest) → (ok: boolean, errors: { string }): 외부 입력 검증(오류 문구는 cfg.MaxErrors 개까지, 어느 조각·어느 필드인지). 규칙:
--     Version == cfg.Version / Name 은 1~MaxNameLength 글자의 [A-Za-z0-9_#-] / Size 세 값이 유한한 양수 / Floors 정수 >= 1 / FloorHeight 유한한 양수 / 조각 수 1..MaxPieces /
--     조각 이름 유일·같은 문자 규칙 / Center·Size 유한, Size > 0 / Volume 유한 > 0 이고 Size 상자 부피 × (1 + VolumeTolerance) 이하 / Floor 정수 0..Floors-1 /
--     조각 상자가 건물 경계 안(BoundsTolerance 여유) / Neighbors·SupportedBy 는 존재하는 조각 이름, 자기 자신 없음, 중복 없음 / Neighbors 대칭 /
--     SupportedBy 의 조각은 모두 더 낮은 Floor / Floor 0 이면 SupportedBy 는 빈 표, Floor >= 1 이면 1개 이상(받침 없이 떠 있는 조각 금지) / Σ Volume > 0.
--     (Floor 순서가 순환을 막으므로 모든 조각이 접지로 이어진다.) 표가 아닌 입력·필드 누락·잘못된 타입도 오류 문구로(error 아님).
--     Pieces·Neighbors·SupportedBy 는 연속 배열(키가 1..#t 뿐)이어야 한다 — JSON 객체({"a":"X"})·구멍 있는 표는 거부(index 가 모든 키를 훑어 비배열에서 터지는 것을 막는다).
-- ■ index(manifest) → Index: 검증 통과한 manifest 의 조회 색인(읽기 전용으로 다룬다). { Manifest, Count, ByName: {[string]: number}, Volumes: {number}, TotalVolume: number,
--     Min: { Vec3 }, Max: { Vec3 }(조각 상자 최소·최대 모서리, 번호 순), Floors: {number}, Neighbors: { {number} }, SupportedBy: { {number} }(번호 목록), Supports: { {number} }(역방향: 이 조각이 받쳐 주는 조각들),
--     Grounded: { number }(SupportedBy 가 빈 조각 번호, 오름차순) }. 번호 목록은 오름차순.
-- ■ generateBox(cfg = Config.Destruction.Grid, spec) → Manifest: spec = { Name, Width, Depth, Floors, FloorHeight }(Width = 로컬 X 길이 w, Depth = 로컬 Z 길이 d, 유한한 양수·Floors 정수 >= 1, 아니면 error).
--     결정적 배치(층 f = 0..Floors-1, 중심 y = (f + 0.5) × FloorHeight): t = min(cfg.WallThickness, min(w, d) / 3).
--       둘레 벽: 북변(z 가 -d/2 쪽, x 전체 w 를 nx = ceil(w / PieceWidth) 등분, 서→동) → 동변(x 가 +w/2 쪽, 두께 t, z 구간 [-d/2+t, d/2-t] 를 nz = ceil((d - 2t) / PieceWidth) 등분, 북→남)
--       → 남변(북변과 같은 구간 수, 동→서) → 서변(동변과 같은 구간 수, 남→북). 한 층의 둘레 조각 수 R = 2 nx + 2 nz. 이어서 코어 1개(x∈[-w/2+t, w/2-t], z∈[-d/2+t, d/2-t]). 번호 순서 = 층 오름차순, 층 안에서 둘레(위 순서) → 코어.
--       이름 = string.format("%s_%02d_%02d", Name, f, 구간 번호 1..R) / 코어 = string.format("%s_%02d_Core", Name, f). Volume = 상자 부피(박스 조각).
--     Neighbors: 같은 층 둘레의 순환 이웃(i ± 1), 코어 ↔ 같은 층 둘레 전부, 위·아래 층의 같은 구간(코어는 코어끼리). SupportedBy: Floor 0 = {}, 위층 둘레 조각 (f, i) ← (f-1, i) 와 (SupportSpread >= 1 이면) (f-1, i ± k)(k = 1..SupportSpread, 순환),
--       코어 (f) ← 코어 (f-1) 만. Size = { x = w, y = Floors × FloorHeight, z = d }. Version = 이 모듈의 MANIFEST_VERSION(1, cfg 에 없으므로 상수).
--     결과는 항상 validate 를 통과해야 한다(스펙이 모든 종류의 크기 범위를 돌려 확인한다). 조각 수는 pieceCount 와 같다.
-- ■ pieceCount(cfg, spec) → number: generateBox 를 만들지 않고 조각 수만 센다(Floors × (R + 1)). 파트 수 예산 계산(13단계)·ImmediateMaxPieces 판단용.
-- ■ signature(spec) → string: 같은 크기·층수가 같은 문자열이 되는 캐시 키(Name 포함, 숫자는 string.format("%.4f") 로 고정). 서비스가 크기별 manifest·index 를 한 번만 만든다.
-- ■ specOfBuilding(building) → spec: 3a Building { Kind, Size = {w, d}, Floors, FloorHeight } → { Name = Kind, Width = w, Depth = d, Floors, FloorHeight }.
-- ■ specOfStructure(cfg = Config.Destruction.Grid, structure) → spec: 3a Structure { Kind, Size = {w, d, h} } → { Name = Kind, Width = w, Depth = d, Floors = max(1, ceil(h / cfg.StructureFloorHeight)), FloorHeight = h / Floors }.
-- ■ Pose = { X, Y, Z, Yaw }: 건물 로컬 원점의 월드 위치(Y = 지면 윗면 높이)와 Yaw(도, 3a 규약 = CFrame.Angles(0, rad(Yaw), 0), 0 = 북(-Z) 을 본다). 로컬 X 축의 월드 방향 = (cos θ, -sin θ)(x, z), 로컬 Z 축 = (sin θ, cos θ), θ = rad(Yaw).
-- ■ toLocal(pose, point) → Vec3: 월드 점 → 로컬 점((dx, dz) → (dx cos θ - dz sin θ, dx sin θ + dz cos θ), y = point.y - pose.Y). toWorld(pose, local) → Vec3: 그 역변환. toLocalDir(pose, dir) → Vec3: 방향 벡터(평행이동 없음, y 그대로).
-- ■ toLocalBox(pose, box) → { Center: Vec3, Size: Vec3 }: 월드 축 정렬 상자 { Center, Size } 를 건물 로컬로 옮긴 **보수적 축 정렬 상자**(회전된 상자를 감싸는 AABB: 반 크기 hx' = |cos| hx + |sin| hz, hz' = |sin| hx + |cos| hz). Yaw 가 90 의 배수면 정확하다.
-- ■ worldBoundsXZ(pose, size) → { MinX, MinZ, MaxX, MaxZ }: 로컬 경계(size = manifest.Size)의 월드 XZ 축 정렬 외접 상자(공간 색인 등록용). 회전 후 반 크기 공식은 toLocalBox 와 같다.
-- ■ boundsDistance(size, localPoint) → number: 로컬 점에서 건물 전체 경계 상자(manifest.Size, 원점 바닥 중심)까지 최단 거리(안이면 0, 비유한이면 math.huge). 기지 구조물이 폭발 반경 안인지 판단하는 데 쓴다.

local BuildingManifest = {}

export type Vec3 = { x: number, y: number, z: number }
export type Piece = {
	Name: string,
	Center: Vec3,
	Size: Vec3,
	Volume: number,
	Floor: number,
	Neighbors: { string },
	SupportedBy: { string },
}
export type Manifest = {
	Version: number,
	Name: string,
	Size: Vec3,
	Floors: number,
	FloorHeight: number,
	Pieces: { Piece },
}
export type Index = {
	Manifest: Manifest,
	Count: number,
	ByName: { [string]: number },
	Volumes: { number },
	TotalVolume: number,
	Min: { Vec3 },
	Max: { Vec3 },
	Floors: { number },
	Neighbors: { { number } },
	SupportedBy: { { number } },
	Supports: { { number } },
	Grounded: { number },
}
export type GridSpec = { Name: string, Width: number, Depth: number, Floors: number, FloorHeight: number }
export type Pose = { X: number, Y: number, Z: number, Yaw: number }
export type Box = { Center: Vec3, Size: Vec3 }
export type BoundsXZ = { MinX: number, MinZ: number, MaxX: number, MaxZ: number }

BuildingManifest.MANIFEST_VERSION = 1 -- 9b 도구가 출력하는 Version 값과 같다(Config.Destruction.Manifest.Version 과 같아야 한다 — 스펙이 검사)

local NAME_PATTERN = "^[A-Za-z0-9_#%-]+$"

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInteger(value: any): boolean
	return isFinite(value) and value == math.floor(value)
end

-- 연속 배열(키가 1..#t 뿐)인가. validate 는 # 와 for k = 1, #t 로 읽고 index 는 모든 키를 훑으므로, 둘이 같은 대상을 보게 비배열 표(JSON 객체·구멍 있는 표)를 걸러낸다.
local function isArray(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	local keys = 0
	for _ in value do
		keys += 1
	end
	return keys == #value
end

local function isVec3(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function cfgNumber(cfg: any, key: string, owner: string): number
	local value = if type(cfg) == "table" then cfg[key] else nil
	if not isFinite(value) then
		error(owner .. "." .. key .. " 는 유한한 수여야 한다")
	end
	return value
end

----------------------------------------------------------------------
-- 검증
----------------------------------------------------------------------

function BuildingManifest.validate(cfg: any, manifest: any): (boolean, { string })
	local maxErrors = cfgNumber(cfg, "MaxErrors", "Config.Destruction.Manifest")
	local maxPieces = cfgNumber(cfg, "MaxPieces", "Config.Destruction.Manifest")
	local maxNameLength = cfgNumber(cfg, "MaxNameLength", "Config.Destruction.Manifest")
	local boundsTolerance = cfgNumber(cfg, "BoundsTolerance", "Config.Destruction.Manifest")
	local volumeTolerance = cfgNumber(cfg, "VolumeTolerance", "Config.Destruction.Manifest")
	local version = cfgNumber(cfg, "Version", "Config.Destruction.Manifest")

	local errors: { string } = {}
	local failed = false
	local function add(message: string)
		failed = true
		if #errors < maxErrors then
			table.insert(errors, message)
		end
	end
	local function finish(): (boolean, { string })
		return not failed, errors
	end

	local function nameProblem(name: any): string?
		if type(name) ~= "string" then
			return "이름이 문자열이 아니다"
		end
		if #name < 1 or #name > maxNameLength then
			return "이름 길이가 1~" .. tostring(maxNameLength) .. " 글자가 아니다"
		end
		if string.match(name, NAME_PATTERN) == nil then
			return "이름에 허용되지 않는 문자가 있다(A-Z a-z 0-9 _ # - 만)"
		end
		return nil
	end

	if type(manifest) ~= "table" then
		add("manifest 가 표가 아니다")
		return finish()
	end
	if manifest.Version ~= version then
		add("Version 이 " .. tostring(version) .. " 이 아니다")
	end
	local nameIssue = nameProblem(manifest.Name)
	if nameIssue ~= nil then
		add("Name: " .. nameIssue)
	end
	local size = manifest.Size
	local sizeOk = isVec3(size) and size.x > 0 and size.y > 0 and size.z > 0
	if not sizeOk then
		add("Size 는 세 값이 유한한 양수인 {x,y,z} 여야 한다")
	end
	local floors = manifest.Floors
	local floorsOk = isInteger(floors) and floors >= 1
	if not floorsOk then
		add("Floors 는 1 이상의 정수여야 한다")
	end
	if not (isFinite(manifest.FloorHeight) and manifest.FloorHeight > 0) then
		add("FloorHeight 는 유한한 양수여야 한다")
	end
	local pieces = manifest.Pieces
	if type(pieces) ~= "table" then
		add("Pieces 가 표가 아니다")
		return finish()
	end
	if not isArray(pieces) then
		add("Pieces 가 연속 배열이 아니다(JSON 객체이거나 번호에 구멍이 있다)")
		return finish() -- index 가 모든 키를 훑으므로 비배열은 더 검사하지 않고 거부
	end
	local count = #pieces
	if count < 1 or count > maxPieces then
		add("조각 수 " .. tostring(count) .. " 가 1~" .. tostring(maxPieces) .. " 범위가 아니다")
	end
	if count > maxPieces then
		return finish() -- 너무 많은 조각은 더 훑지 않는다(검증 비용 상한)
	end

	-- 1단계: 조각별 필드와 이름 → 번호
	local byName: { [string]: number } = {}
	local totalVolume = 0
	for i = 1, count do
		local piece = pieces[i]
		local label = "조각 #" .. tostring(i)
		if type(piece) ~= "table" then
			add(label .. ": 표가 아니다")
			continue
		end
		local pieceIssue = nameProblem(piece.Name)
		if pieceIssue ~= nil then
			add(label .. " Name: " .. pieceIssue)
		else
			label = "조각 " .. piece.Name
			if byName[piece.Name] ~= nil then
				add(label .. ": 이름이 중복이다(#" .. tostring(byName[piece.Name]) .. ")")
			else
				byName[piece.Name] = i
			end
		end
		local boxOk = isVec3(piece.Center) and isVec3(piece.Size)
		if not boxOk then
			add(label .. ": Center·Size 는 유한한 {x,y,z} 여야 한다")
		elseif not (piece.Size.x > 0 and piece.Size.y > 0 and piece.Size.z > 0) then
			add(label .. ": Size 는 0 보다 커야 한다")
			boxOk = false
		end
		if not (isFinite(piece.Volume) and piece.Volume > 0) then
			add(label .. ": Volume 은 유한한 양수여야 한다")
		else
			totalVolume += piece.Volume
			if boxOk then
				local boxVolume = piece.Size.x * piece.Size.y * piece.Size.z
				if piece.Volume > boxVolume * (1 + volumeTolerance) then
					add(label .. ": Volume 이 Size 상자 부피보다 크다")
				end
			end
		end
		if not isInteger(piece.Floor) or piece.Floor < 0 or (floorsOk and piece.Floor > floors - 1) then
			add(label .. ": Floor 는 0..Floors-1 의 정수여야 한다")
		end
		if boxOk and sizeOk then
			local c, s = piece.Center, piece.Size
			local outside = c.x - s.x / 2 < -size.x / 2 - boundsTolerance
				or c.x + s.x / 2 > size.x / 2 + boundsTolerance
				or c.y - s.y / 2 < -boundsTolerance
				or c.y + s.y / 2 > size.y + boundsTolerance
				or c.z - s.z / 2 < -size.z / 2 - boundsTolerance
				or c.z + s.z / 2 > size.z / 2 + boundsTolerance
			if outside then
				add(label .. ": 경계 상자가 건물 경계 밖이다")
			end
		end
		if type(piece.Neighbors) ~= "table" then
			add(label .. ": Neighbors 가 표가 아니다")
		elseif not isArray(piece.Neighbors) then
			add(label .. ": Neighbors 가 연속 배열이 아니다(이름 문자열의 배열이어야 한다)")
		end
		if type(piece.SupportedBy) ~= "table" then
			add(label .. ": SupportedBy 가 표가 아니다")
		elseif not isArray(piece.SupportedBy) then
			add(label .. ": SupportedBy 가 연속 배열이 아니다(이름 문자열의 배열이어야 한다)")
		end
	end
	if not (totalVolume > 0 and totalVolume < math.huge) then
		add("Volume 합이 0 보다 커야 한다")
	end

	-- 2단계: 이웃·받침 참조(이름 → 존재, 자기 자신·중복 없음, 대칭, 층 순서)
	local neighborSets: { [number]: { [number]: boolean } } = {}
	for i = 1, count do
		local piece = pieces[i]
		if type(piece) ~= "table" or not isArray(piece.Neighbors) or type(piece.Name) ~= "string" then
			continue
		end
		local label = "조각 " .. piece.Name
		local set: { [number]: boolean } = {}
		for k = 1, #piece.Neighbors do
			local ref = piece.Neighbors[k]
			local j = if type(ref) == "string" then byName[ref] else nil
			if j == nil then
				add(label .. ": Neighbors 에 존재하지 않는 조각 " .. tostring(ref))
			elseif j == i then
				add(label .. ": Neighbors 에 자기 자신이 있다")
			elseif set[j] then
				add(label .. ": Neighbors 에 중복 " .. tostring(ref))
			else
				set[j] = true
			end
		end
		neighborSets[i] = set
	end
	for i, set in neighborSets do
		for j in set do
			local other = neighborSets[j]
			if other ~= nil and not other[i] then
				add("조각 " .. pieces[i].Name .. " ↔ " .. pieces[j].Name .. ": Neighbors 가 대칭이 아니다")
			end
		end
	end
	for i = 1, count do
		local piece = pieces[i]
		if type(piece) ~= "table" or not isArray(piece.SupportedBy) or type(piece.Name) ~= "string" then
			continue
		end
		local label = "조각 " .. piece.Name
		local seen: { [number]: boolean } = {}
		local supports = #piece.SupportedBy
		for k = 1, supports do
			local ref = piece.SupportedBy[k]
			local j = if type(ref) == "string" then byName[ref] else nil
			if j == nil then
				add(label .. ": SupportedBy 에 존재하지 않는 조각 " .. tostring(ref))
			elseif j == i then
				add(label .. ": SupportedBy 에 자기 자신이 있다")
			elseif seen[j] then
				add(label .. ": SupportedBy 에 중복 " .. tostring(ref))
			else
				seen[j] = true
				local other = pieces[j]
				if
					isInteger(piece.Floor)
					and type(other) == "table"
					and isInteger(other.Floor)
					and other.Floor >= piece.Floor
				then
					add(label .. ": SupportedBy " .. tostring(ref) .. " 는 더 낮은 층이 아니다")
				end
			end
		end
		if isInteger(piece.Floor) then
			if piece.Floor == 0 and supports > 0 then
				add(label .. ": 바닥 층(Floor 0)의 SupportedBy 는 비어 있어야 한다")
			elseif piece.Floor >= 1 and supports < 1 then
				add(label .. ": 받침 없이 떠 있는 조각이다(Floor >= 1 은 SupportedBy 1개 이상)")
			end
		end
	end
	return finish()
end

----------------------------------------------------------------------
-- 색인
----------------------------------------------------------------------

local function sortedList(set: { [number]: boolean }): { number }
	local list = {}
	for key in set do
		table.insert(list, key)
	end
	table.sort(list)
	return list
end

function BuildingManifest.index(manifest: Manifest): Index
	local pieces = manifest.Pieces
	local count = #pieces
	local byName: { [string]: number } = {}
	for i, piece in pieces do
		byName[piece.Name] = i
	end
	local volumes, mins, maxs, floors = {}, {}, {}, {}
	local neighbors, supportedBy, supportSets = {}, {}, {}
	local grounded = {}
	local totalVolume = 0
	for i = 1, count do
		supportSets[i] = {}
	end
	for i, piece in pieces do
		volumes[i] = piece.Volume
		totalVolume += piece.Volume
		floors[i] = piece.Floor
		local c, s = piece.Center, piece.Size
		mins[i] = { x = c.x - s.x / 2, y = c.y - s.y / 2, z = c.z - s.z / 2 }
		maxs[i] = { x = c.x + s.x / 2, y = c.y + s.y / 2, z = c.z + s.z / 2 }
		local neighborSet: { [number]: boolean } = {}
		for _, name in piece.Neighbors do
			neighborSet[byName[name]] = true
		end
		neighbors[i] = sortedList(neighborSet)
		local supportSet: { [number]: boolean } = {}
		for _, name in piece.SupportedBy do
			local j = byName[name]
			supportSet[j] = true
			supportSets[j][i] = true
		end
		supportedBy[i] = sortedList(supportSet)
		if #piece.SupportedBy == 0 then
			table.insert(grounded, i)
		end
	end
	local supports = {}
	for i = 1, count do
		supports[i] = sortedList(supportSets[i])
	end
	return {
		Manifest = manifest,
		Count = count,
		ByName = byName,
		Volumes = volumes,
		TotalVolume = totalVolume,
		Min = mins,
		Max = maxs,
		Floors = floors,
		Neighbors = neighbors,
		SupportedBy = supportedBy,
		Supports = supports,
		Grounded = grounded,
	}
end

----------------------------------------------------------------------
-- 박스 격자 생성기
----------------------------------------------------------------------

local function checkSpec(spec: GridSpec)
	if type(spec) ~= "table" then
		error("BuildingManifest: spec 이 표가 아니다")
	end
	if type(spec.Name) ~= "string" or string.match(spec.Name, NAME_PATTERN) == nil then
		error(
			"BuildingManifest: spec.Name 은 A-Z a-z 0-9 _ # - 로 된 비어 있지 않은 문자열이어야 한다"
		)
	end
	for _, key in { "Width", "Depth", "FloorHeight" } do
		local value = (spec :: any)[key]
		if not (isFinite(value) and value > 0) then
			error("BuildingManifest: spec." .. key .. " 는 유한한 양수여야 한다")
		end
	end
	if not (isInteger(spec.Floors) and spec.Floors >= 1) then
		error("BuildingManifest: spec.Floors 는 1 이상의 정수여야 한다")
	end
end

local function checkGrid(cfg: any)
	local width = cfgNumber(cfg, "PieceWidth", "Config.Destruction.Grid")
	local thickness = cfgNumber(cfg, "WallThickness", "Config.Destruction.Grid")
	local spread = cfgNumber(cfg, "SupportSpread", "Config.Destruction.Grid")
	if width <= 0 or thickness <= 0 or spread < 0 or spread ~= math.floor(spread) then
		error(
			"Config.Destruction.Grid: PieceWidth·WallThickness 는 양수, SupportSpread 는 0 이상의 정수여야 한다"
		)
	end
end

-- 벽 두께 t 와 구간 수 nx(가로 변)·nz(세로 변, 두께 안쪽 구간)
local function layout(cfg: any, spec: GridSpec): (number, number, number)
	local w, d = spec.Width, spec.Depth
	local t = math.min(cfg.WallThickness, math.min(w, d) / 3)
	local nx = math.ceil(w / cfg.PieceWidth)
	local nz = math.ceil((d - 2 * t) / cfg.PieceWidth)
	return t, nx, nz
end

function BuildingManifest.pieceCount(cfg: any, spec: GridSpec): number
	checkGrid(cfg)
	checkSpec(spec)
	local _, nx, nz = layout(cfg, spec)
	return spec.Floors * (2 * nx + 2 * nz + 1)
end

-- 생성된 격자에서 두 층씩 짝지을 수 있는 앞쪽 조각 수. 마지막 홀수 층은 따로 둔다.
function BuildingManifest.pairedPieceCount(
	maxHeight: number,
	count: number,
	floors: number,
	floorHeight: number
): number
	if floorHeight * 2 > maxHeight then
		return 0
	end
	return (floors - floors % 2) * (count / floors)
end

function BuildingManifest.generateBox(cfg: any, spec: GridSpec): Manifest
	checkGrid(cfg)
	checkSpec(spec)
	local w, d, floors, floorHeight = spec.Width, spec.Depth, spec.Floors, spec.FloorHeight
	local t, nx, nz = layout(cfg, spec)
	local perimeter = 2 * nx + 2 * nz
	local perFloor = perimeter + 1
	local spread = cfg.SupportSpread

	-- 한 층의 둘레 구간 상자(중심 x, z, 크기 x, z) — 북 → 동 → 남 → 서
	local ring: { { cx: number, cz: number, sx: number, sz: number } } = {}
	local stepX = w / nx
	for j = 1, nx do
		table.insert(ring, { cx = -w / 2 + (j - 0.5) * stepX, cz = -d / 2 + t / 2, sx = stepX, sz = t })
	end
	local stepZ = (d - 2 * t) / nz
	for j = 1, nz do
		table.insert(ring, { cx = w / 2 - t / 2, cz = -d / 2 + t + (j - 0.5) * stepZ, sx = t, sz = stepZ })
	end
	for j = 1, nx do
		table.insert(ring, { cx = w / 2 - (j - 0.5) * stepX, cz = d / 2 - t / 2, sx = stepX, sz = t })
	end
	for j = 1, nz do
		table.insert(ring, { cx = -w / 2 + t / 2, cz = d / 2 - t - (j - 0.5) * stepZ, sx = t, sz = stepZ })
	end

	local function numberOf(
		f: number,
		slot: number
	): number -- 층 f(0 부터), 구간 slot(1..perimeter, perimeter + 1 = 코어)
		return f * perFloor + slot
	end
	local function nameOf(f: number, slot: number): string
		if slot > perimeter then
			return string.format("%s_%02d_Core", spec.Name, f)
		end
		return string.format("%s_%02d_%02d", spec.Name, f, slot)
	end

	local pieces: { Piece } = {}
	for f = 0, floors - 1 do
		local cy = (f + 0.5) * floorHeight
		for slot = 1, perimeter do
			local r = ring[slot]
			table.insert(pieces, {
				Name = nameOf(f, slot),
				Center = { x = r.cx, y = cy, z = r.cz },
				Size = { x = r.sx, y = floorHeight, z = r.sz },
				Volume = r.sx * floorHeight * r.sz,
				Floor = f,
				Neighbors = {},
				SupportedBy = {},
			})
		end
		local coreX, coreZ = w - 2 * t, d - 2 * t
		table.insert(pieces, {
			Name = nameOf(f, perFloor),
			Center = { x = 0, y = cy, z = 0 },
			Size = { x = coreX, y = floorHeight, z = coreZ },
			Volume = coreX * floorHeight * coreZ,
			Floor = f,
			Neighbors = {},
			SupportedBy = {},
		})
	end

	-- 이웃·받침(번호 오름차순으로 이름을 담는다)
	for f = 0, floors - 1 do
		for slot = 1, perFloor do
			local piece = pieces[numberOf(f, slot)]
			local neighborSet: { [number]: boolean } = {}
			if slot <= perimeter then
				neighborSet[numberOf(f, (slot - 2) % perimeter + 1)] = true
				neighborSet[numberOf(f, slot % perimeter + 1)] = true
				neighborSet[numberOf(f, perFloor)] = true
			else
				for other = 1, perimeter do
					neighborSet[numberOf(f, other)] = true
				end
			end
			if f > 0 then
				neighborSet[numberOf(f - 1, slot)] = true
			end
			if f < floors - 1 then
				neighborSet[numberOf(f + 1, slot)] = true
			end
			for _, id in sortedList(neighborSet) do
				table.insert(piece.Neighbors, pieces[id].Name)
			end
			if f > 0 then
				local supportSet: { [number]: boolean } = {}
				supportSet[numberOf(f - 1, slot)] = true
				if slot <= perimeter then
					for k = 1, spread do
						supportSet[numberOf(f - 1, (slot - 1 - k) % perimeter + 1)] = true
						supportSet[numberOf(f - 1, (slot - 1 + k) % perimeter + 1)] = true
					end
				end
				for _, id in sortedList(supportSet) do
					table.insert(piece.SupportedBy, pieces[id].Name)
				end
			end
		end
	end

	return {
		Version = BuildingManifest.MANIFEST_VERSION,
		Name = spec.Name,
		Size = { x = w, y = floors * floorHeight, z = d },
		Floors = floors,
		FloorHeight = floorHeight,
		Pieces = pieces,
	}
end

function BuildingManifest.signature(spec: GridSpec): string
	return string.format("%s|%.4f|%.4f|%.4f|%.4f", spec.Name, spec.Width, spec.Depth, spec.Floors, spec.FloorHeight)
end

function BuildingManifest.specOfBuilding(building: any): GridSpec
	return {
		Name = building.Kind,
		Width = building.Size.w,
		Depth = building.Size.d,
		Floors = building.Floors,
		FloorHeight = building.FloorHeight,
	}
end

function BuildingManifest.specOfStructure(cfg: any, structure: any): GridSpec
	local base = cfgNumber(cfg, "StructureFloorHeight", "Config.Destruction.Grid")
	if base <= 0 then
		error("Config.Destruction.Grid.StructureFloorHeight 는 양수여야 한다")
	end
	local height = structure.Size.h
	local floors = math.max(1, math.ceil(height / base))
	return {
		Name = structure.Kind,
		Width = structure.Size.w,
		Depth = structure.Size.d,
		Floors = floors,
		FloorHeight = height / floors,
	}
end

----------------------------------------------------------------------
-- 좌표 변환(Yaw 규약 = StructureMelee)
----------------------------------------------------------------------

-- 90 의 배수 Yaw 는 정확한 0·±1 로(부동소수 잔여가 경계 판정을 흔들지 않게)
local function sinCos(yaw: number): (number, number)
	local wrapped = yaw % 360
	if wrapped == 0 then
		return 0, 1
	elseif wrapped == 90 then
		return 1, 0
	elseif wrapped == 180 then
		return 0, -1
	elseif wrapped == 270 then
		return -1, 0
	end
	local theta = math.rad(yaw)
	return math.sin(theta), math.cos(theta)
end

function BuildingManifest.toLocal(pose: Pose, point: Vec3): Vec3
	local s, c = sinCos(pose.Yaw)
	local dx, dz = point.x - pose.X, point.z - pose.Z
	return { x = dx * c - dz * s, y = point.y - pose.Y, z = dx * s + dz * c }
end

function BuildingManifest.toWorld(pose: Pose, localPoint: Vec3): Vec3
	local s, c = sinCos(pose.Yaw)
	return {
		x = pose.X + localPoint.x * c + localPoint.z * s,
		y = pose.Y + localPoint.y,
		z = pose.Z - localPoint.x * s + localPoint.z * c,
	}
end

function BuildingManifest.toLocalDir(pose: Pose, dir: Vec3): Vec3
	local s, c = sinCos(pose.Yaw)
	return { x = dir.x * c - dir.z * s, y = dir.y, z = dir.x * s + dir.z * c }
end

function BuildingManifest.toLocalBox(pose: Pose, box: Box): Box
	local s, c = sinCos(pose.Yaw)
	local absS, absC = math.abs(s), math.abs(c)
	local hx, hz = box.Size.x / 2, box.Size.z / 2
	return {
		Center = BuildingManifest.toLocal(pose, box.Center),
		Size = { x = 2 * (absC * hx + absS * hz), y = box.Size.y, z = 2 * (absS * hx + absC * hz) },
	}
end

function BuildingManifest.worldBoundsXZ(pose: Pose, size: Vec3): BoundsXZ
	local s, c = sinCos(pose.Yaw)
	local hw, hd = size.x / 2, size.z / 2
	local halfX = math.abs(c) * hw + math.abs(s) * hd
	local halfZ = math.abs(s) * hw + math.abs(c) * hd
	return { MinX = pose.X - halfX, MinZ = pose.Z - halfZ, MaxX = pose.X + halfX, MaxZ = pose.Z + halfZ }
end

function BuildingManifest.boundsDistance(size: Vec3, localPoint: Vec3): number
	if not isVec3(localPoint) or not isVec3(size) then
		return math.huge
	end
	local dx = math.max(-size.x / 2 - localPoint.x, 0, localPoint.x - size.x / 2)
	local dy = math.max(0 - localPoint.y, 0, localPoint.y - size.y)
	local dz = math.max(-size.z / 2 - localPoint.z, 0, localPoint.z - size.z / 2)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

return BuildingManifest
