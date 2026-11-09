--!strict
-- [순수] 테이블 유틸. Roblox API 없이 동작한다(Lune 테스트 가능).

local TableUtil = {}

-- 깊은 복사. 메타테이블은 복사하지 않는다(순수 데이터용).
function TableUtil.deepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end
	local copy: any = {}
	for k, v in value :: any do
		copy[k] = TableUtil.deepCopy(v)
	end
	return copy
end

-- 깊은 동결. 이미 얼어 있는 테이블은 건드리지 않는다.
function TableUtil.deepFreeze<T>(value: T): T
	if type(value) == "table" and not table.isfrozen(value :: any) then
		for _, child in value :: any do
			TableUtil.deepFreeze(child)
		end
		table.freeze(value :: any)
	end
	return value
end

-- 깊은 비교(순환 참조는 지원하지 않는다).
function TableUtil.deepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not TableUtil.deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- 키-값 쌍의 개수(배열이 아닌 테이블도 센다).
function TableUtil.count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- 문자열 키를 정렬해서 반환한다. 순회 순서를 항상 같게 만들어야 할 때(결정적 결과) 사용한다.
function TableUtil.sortedKeys(t: { [string]: any }): { string }
	local keys = {}
	for k in t do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys
end

-- 얕은 병합. override 가 base 를 덮어쓴 새 테이블을 반환한다.
function TableUtil.merge(base: { [any]: any }, override: { [any]: any }?): { [any]: any }
	local result = table.clone(base)
	if override then
		for k, v in override do
			result[k] = v
		end
	end
	return result
end

-- 배열에서 첫 번째로 value 가 나오는 위치(없으면 nil).
function TableUtil.indexOf<T>(list: { T }, value: T): number?
	for i, v in list do
		if v == value then
			return i
		end
	end
	return nil
end

-- 배열에서 value 의 첫 번째 항목을 제거한다. 제거했으면 true.
function TableUtil.removeValue<T>(list: { T }, value: T): boolean
	local index = TableUtil.indexOf(list, value)
	if index == nil then
		return false
	end
	table.remove(list, index)
	return true
end

return TableUtil
