--!strict
-- [순수] 태그 + 레벨 기반 로거. 기본 출력은 print / warn. 테스트에서는 Log.setSink 로 가로챌 수 있다.
-- 사용: Log.info("Faction", "%s 님이 %s 진영 선택", player.Name, faction)

local Log = {}

export type Level = "Debug" | "Info" | "Warn" | "Error"

local LEVEL_RANK: { [string]: number } = { Debug = 1, Info = 2, Warn = 3, Error = 4 }

local currentLevel: Level = "Info"
local sink: ((level: Level, message: string) -> ())? = nil

function Log.setLevel(level: Level)
	assert(LEVEL_RANK[level] ~= nil, "Log.setLevel: 알 수 없는 레벨 " .. tostring(level))
	currentLevel = level
end

function Log.getLevel(): Level
	return currentLevel
end

-- 출력 함수를 바꾼다(nil 이면 기본 print/warn). 테스트에서 로그를 모을 때 사용.
function Log.setSink(fn: ((level: Level, message: string) -> ())?)
	sink = fn
end

local function emit(level: Level, tag: string, fmt: string, ...: any)
	if LEVEL_RANK[level] < LEVEL_RANK[currentLevel] then
		return
	end
	local ok, text = pcall(string.format, fmt, ...)
	if not ok then
		text = fmt
	end
	local message = string.format("[Kaiju][%s][%s] %s", level, tag, text)
	if sink ~= nil then
		sink(level, message)
	elseif level == "Warn" or level == "Error" then
		warn(message)
	else
		print(message)
	end
end

function Log.debug(tag: string, fmt: string, ...: any)
	emit("Debug", tag, fmt, ...)
end

function Log.info(tag: string, fmt: string, ...: any)
	emit("Info", tag, fmt, ...)
end

function Log.warn(tag: string, fmt: string, ...: any)
	emit("Warn", tag, fmt, ...)
end

function Log.error(tag: string, fmt: string, ...: any)
	emit("Error", tag, fmt, ...)
end

return Log
