--!strict
-- [순수] 클라이언트가 보낸 값(리모트 인자)을 검사하는 함수 모음. 서버는 클라이언트 값을 절대 믿지 않는다.
-- vector3 / instanceOf 는 Roblox 전용(Lune 에서는 항상 false).

local Validate = {}

-- NaN, 무한대가 아닌 숫자
function Validate.finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- 유한한 숫자이고 [min, max] 범위 안(범위는 선택)
function Validate.number(v: any, min: number?, max: number?): boolean
	if not Validate.finite(v) then
		return false
	end
	local n = v :: number
	if min ~= nil and n < min then
		return false
	end
	if max ~= nil and n > max then
		return false
	end
	return true
end

-- 정수이고 [min, max] 범위 안(범위는 선택)
function Validate.integer(v: any, min: number?, max: number?): boolean
	if not Validate.number(v, min, max) then
		return false
	end
	return math.floor(v :: number) == v
end

-- 문자열이고 글자 수(UTF-8 기준)가 [minLength, maxLength] 안. 잘못된 UTF-8 은 거부한다.
function Validate.string(v: any, maxLength: number?, minLength: number?): boolean
	if type(v) ~= "string" then
		return false
	end
	local len = utf8.len(v :: string)
	if len == nil then
		return false
	end
	if maxLength ~= nil and len > maxLength then
		return false
	end
	if minLength ~= nil and len < minLength then
		return false
	end
	return true
end

function Validate.boolean(v: any): boolean
	return type(v) == "boolean"
end

-- v 가 allowed(집합: { [값] = true } 또는 { [값] = 임의값 }) 의 키로 존재하는가
function Validate.inSet(v: any, allowed: { [any]: any }): boolean
	return v ~= nil and allowed[v] ~= nil
end

-- v 가 배열 list 안에 있는가
function Validate.inList(v: any, list: { any }): boolean
	return table.find(list, v) ~= nil
end

-- Roblox UserId(양의 정수)
function Validate.userId(v: any): boolean
	return Validate.integer(v, 1)
end

-- [Roblox 전용] 모든 성분이 유한한 Vector3
function Validate.vector3(v: any): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	local vec = v :: Vector3
	return Validate.finite(vec.X) and Validate.finite(vec.Y) and Validate.finite(vec.Z)
end

-- [Roblox 전용] 지정한 클래스의 Instance 인가(IsA)
function Validate.instanceOf(v: any, className: string): boolean
	if typeof(v) ~= "Instance" then
		return false
	end
	return (v :: Instance):IsA(className)
end

return Validate
