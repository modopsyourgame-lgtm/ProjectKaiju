--!strict
-- [순수] 간단한 시그널(이벤트). 서비스끼리 "무슨 일이 일어났다"를 알릴 때 쓴다.
-- Roblox 에서는 task.spawn 으로 핸들러를 따로 실행해서 한 핸들러의 오류·대기가 다른 핸들러에 영향을 주지 않는다.
-- (Lune 에는 task 전역이 없으므로 pcall 로 직접 호출한다.)

local Signal = {}
Signal.__index = Signal

type Handler = (...any) -> ()

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

type Entry = { fn: Handler?, connection: Connection }

local function disconnected(_connection: Connection) end

local function detach(entry: Entry)
	entry.fn = nil
	entry.connection.Connected = false
	entry.connection.Disconnect = disconnected
end

export type Signal = typeof(setmetatable({} :: { _entries: { Entry } }, Signal))

-- 핸들러가 오류를 냈을 때 호출되는 보고 함수(기본: warn). 테스트에서 교체할 수 있다.
Signal.onError = function(err: any)
	warn(err)
end

local function dispatch(fn: Handler, ...: any)
	local spawner = task :: any -- requires:ignore (Lune 에는 task 가 없어 있을 때만 쓴다)
	if spawner ~= nil and spawner.spawn ~= nil then
		spawner.spawn(fn, ...)
	else
		local ok, err = pcall(fn, ...)
		if not ok then
			Signal.onError(err)
		end
	end
end

function Signal.new(): Signal
	return setmetatable({ _entries = {} }, Signal)
end

function Signal.Connect(self: Signal, fn: Handler): Connection
	local connection: Connection = { Connected = true, Disconnect = disconnected }
	local entry: Entry = { fn = fn, connection = connection }
	connection.Disconnect = function()
		local index = table.find(self._entries, entry)
		if index then
			table.remove(self._entries, index)
		end
		detach(entry)
	end
	table.insert(self._entries, entry)
	return connection
end

-- 한 번만 호출되는 핸들러
function Signal.Once(self: Signal, fn: Handler): Connection
	local connection: Connection
	connection = Signal.Connect(self, function(...: any)
		if connection.Connected then
			connection:Disconnect()
			fn(...)
		end
	end)
	return connection
end

function Signal.Fire(self: Signal, ...: any)
	-- 순회 중 Connect/Disconnect 가 일어나도 안전하도록 복사본으로 순회한다.
	local snapshot = table.clone(self._entries)
	for _, entry in snapshot do
		local fn = entry.fn
		if fn then
			dispatch(fn, ...)
		end
	end
end

function Signal.DisconnectAll(self: Signal)
	for _, entry in self._entries do
		detach(entry)
	end
	self._entries = {}
end

return Signal
