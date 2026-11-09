--!strict
-- [순수] 정리 도구. 연결(Connection)·Instance·함수·정리 가능한 테이블을 모아 두었다가 한 번에 정리한다.
-- 서비스/컨트롤러가 플레이어별·차량별 자원을 정리할 때 사용한다(메모리 누수 방지).
--   local janitor = Janitor.new()
--   janitor:Add(part.Touched:Connect(...))
--   janitor:Add(function() ... end)
--   janitor:Cleanup()   -- 추가한 역순으로 정리

local Janitor = {}
Janitor.__index = Janitor

export type Janitor = typeof(setmetatable({} :: { _items: { any } }, Janitor))

local function dispose(item: any)
	local kind = typeof(item)
	if kind == "function" then
		item()
	elseif kind == "RBXScriptConnection" then
		item:Disconnect()
	elseif kind == "Instance" then
		item:Destroy()
	elseif kind == "table" then
		if type(item.Disconnect) == "function" then
			item:Disconnect()
		elseif type(item.Destroy) == "function" then
			item:Destroy()
		elseif type(item.Cleanup) == "function" then
			item:Cleanup()
		end
	end
end

-- 정리 중 오류가 났을 때 호출되는 보고 함수(기본: warn). 테스트에서 교체할 수 있다.
Janitor.onError = function(message: string)
	warn(message)
end

function Janitor.new(): Janitor
	return setmetatable({ _items = {} }, Janitor)
end

-- 정리할 대상을 등록하고 그대로 돌려준다.
function Janitor.Add<T>(self: Janitor, item: T): T
	table.insert(self._items, item)
	return item
end

-- 등록된 모든 대상을 역순으로 정리한다. 하나가 실패해도 나머지는 계속 정리한다.
function Janitor.Cleanup(self: Janitor)
	local items = self._items
	self._items = {}
	for i = #items, 1, -1 do
		local ok, err = pcall(dispose, items[i])
		if not ok then
			Janitor.onError("Janitor: 정리 중 오류: " .. tostring(err))
		end
	end
end

return Janitor
