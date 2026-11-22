--!strict
-- [순수] 에셋 명세(Spec) 형식과 검증. Assets/*.luau 섹션의 모든 항목이 이 규칙을 지켜야 한다(tests/unit/assets.spec 가 검사).
--
-- 에셋 = "ID 하나에 모델 하나". 지금은 전부 회색 박스/원기둥 플레이스홀더이고, 나중에 실제 3D 모델로 교체된다.
-- 실제 모델은 ServerStorage/Models/<ID> 에 같은 이름으로 넣으면 플레이스홀더 대신 사용된다(docs/ASSET_GUIDE.md).
-- 실제 모델도 Spec.Parts 에 적힌 이름의 하위 파트(좌석·부착점 등)를 가져야 게임 로직이 동작한다.

local AssetSpec = {}

export type PartSpec = {
	Name: string, -- 하위 파트 이름(모델 안에서 유일, "Body" 금지)
	Kind: "Part" | "Attachment" | "Seat" | "VehicleSeat",
	Offset: { number }, -- {x, y, z} Body 중심(세워진 기준 좌표계) 기준 위치(studs)
	Size: { number }?, -- Part/Seat 크기 {x, y, z}. 생략하면 기본값
	Yaw: number?, -- 좌석의 회전(도)
	CanCollide: boolean?, -- (7b) Part 만: false 면 충돌 없음(항모 갑판 패드·표식처럼 이륙·보행을 방해하지 않는 표시용 박스). 생략하면 엔진 기본(충돌 있음)
	Shape: ("Box" | "Cylinder")?, -- (D-403) Part 만: "Cylinder" 면 세운 원통(Size = {지름, 높이, 지름}). 생략·"Box" = 상자
	Label: string?, -- (7b) Part 만: 있으면 그 파트에 이름표(BillboardGui)를 단다(항모 갑판 패드 "항공 패드"). 생략하면 이름표 없음
}

export type Spec = {
	Label: string, -- 이름표(BillboardGui)에 표시할 글자
	ShowLabel: boolean?, -- false 면 이름표(BillboardGui)를 만들지 않는다(건물·나무처럼 수가 많은 것). 생략하면 true(3a단계 추가)
	Shape: "Box" | "Cylinder", -- 몸체 모양. Cylinder 는 Size = {지름, 높이, 지름} 으로 세워서 만든다(Axis = "Z" 면 앞뒤로 눕힌다)
	Axis: ("Y" | "Z")?, -- (D-399) Cylinder 만: 원통의 긴 축. 생략·"Y" = 세운 원통(Size = {지름, 높이, 지름}). "Z" = 앞뒤(-Z 가 앞)로 누운 원통(Size = {지름, 지름, 길이}, 무기 발사관처럼 길쭉한 것)
	Size: { number }, -- {x, y, z} 몸체 크기(studs)
	Color: { number }?, -- {r, g, b} 0~255. 생략하면 회색
	Parts: { PartSpec }?, -- 몸체 외 필수 하위 파트
	ModelId: string?, -- 선택: "rbxassetid://..." (Studio 에 업로드한 실제 모델)
}

local VALID_SHAPES = { Box = true, Cylinder = true }
local VALID_KINDS = { Part = true, Attachment = true, Seat = true, VehicleSeat = true }

local function isVec3(v: any, positive: boolean): boolean
	if type(v) ~= "table" or #v ~= 3 then
		return false
	end
	for i = 1, 3 do
		local n = v[i]
		if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
			return false
		end
		if positive and n <= 0 then
			return false
		end
	end
	return true
end

local function isColor(v: any): boolean
	if type(v) ~= "table" or #v ~= 3 then
		return false
	end
	for i = 1, 3 do
		local n = v[i]
		if type(n) ~= "number" or n < 0 or n > 255 or math.floor(n) ~= n then
			return false
		end
	end
	return true
end

-- 유효하면 true, 아니면 false 와 이유(문자열)
function AssetSpec.validate(id: string, spec: any): (boolean, string?)
	if type(id) ~= "string" or string.match(id, "^[A-Za-z][A-Za-z0-9_]*$") == nil then
		return false, "ID 는 영문자로 시작하고 영문/숫자/_ 만 쓸 수 있다: " .. tostring(id)
	end
	if type(spec) ~= "table" then
		return false, id .. ": 명세가 테이블이 아니다"
	end
	if type(spec.Label) ~= "string" or spec.Label == "" then
		return false, id .. ": Label 이 비어 있다"
	end
	if spec.ShowLabel ~= nil and type(spec.ShowLabel) ~= "boolean" then
		return false, id .. ": ShowLabel 은 불리언이어야 한다"
	end
	if VALID_SHAPES[spec.Shape] == nil then
		return false, id .. ": Shape 는 Box 또는 Cylinder 여야 한다"
	end
	if not isVec3(spec.Size, true) then
		return false, id .. ": Size 는 양수 3개 {x, y, z} 여야 한다"
	end
	if spec.Axis ~= nil and ((spec.Axis ~= "Y" and spec.Axis ~= "Z") or spec.Shape ~= "Cylinder") then
		return false, id .. ": Axis 는 Cylinder 에서만 쓰고 Y 또는 Z 여야 한다"
	end
	if spec.Color ~= nil and not isColor(spec.Color) then
		return false, id .. ": Color 는 0~255 정수 3개 {r, g, b} 여야 한다"
	end
	if spec.ModelId ~= nil and type(spec.ModelId) ~= "string" then
		return false, id .. ": ModelId 는 문자열이어야 한다"
	end
	if spec.Parts ~= nil then
		if type(spec.Parts) ~= "table" then
			return false, id .. ": Parts 는 배열이어야 한다"
		end
		local seen: { [string]: boolean } = { Body = true }
		for index, part in spec.Parts do
			local where = string.format("%s.Parts[%s]", id, tostring(index))
			if type(part) ~= "table" or type(part.Name) ~= "string" or part.Name == "" then
				return false, where .. ": Name 이 없다"
			end
			if seen[part.Name] then
				return false, where .. ": 이름이 중복되었거나 예약어(Body)다: " .. part.Name
			end
			seen[part.Name] = true
			if VALID_KINDS[part.Kind] == nil then
				return false, where .. ": Kind 가 올바르지 않다"
			end
			if not isVec3(part.Offset, false) then
				return false, where .. ": Offset 은 숫자 3개여야 한다"
			end
			if part.Size ~= nil and not isVec3(part.Size, true) then
				return false, where .. ": Size 는 양수 3개여야 한다"
			end
			if part.CanCollide ~= nil and type(part.CanCollide) ~= "boolean" then
				return false, where .. ": CanCollide 는 불리언이어야 한다"
			end
			if part.Shape ~= nil and ((part.Shape ~= "Box" and part.Shape ~= "Cylinder") or part.Kind ~= "Part") then
				return false, where .. ": Shape 는 Part 에서만 쓰고 Box 또는 Cylinder 여야 한다"
			end
			if part.Label ~= nil and (type(part.Label) ~= "string" or part.Label == "") then
				return false, where .. ": Label 은 비어 있지 않은 문자열이어야 한다"
			end
		end
	end
	return true, nil
end

return AssetSpec
