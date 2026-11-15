--!strict
-- [서버 진입점] ServerScriptService/Server (Script)
-- Services 폴더의 모든 서비스 모듈을 읽어서 Init → Start 순서로 실행한다. 서비스 추가 = 파일 하나 추가(별도 등록 불필요).
--
-- 서비스 모듈 규칙:
--   return {
--       Name = "FactionService",   -- 생략하면 파일 이름
--       Priority = 100,            -- 작을수록 먼저 (기본 100). 저장/기반 서비스는 10대, 일반 서비스는 100
--       Init = function(ctx) end,  -- 모든 서비스를 require 한 직후 실행. 대기(yield) 금지. 다른 서비스 객체를 ctx.Services.이름 으로 참조 가능
--       Start = function(ctx) end, -- 모든 Init 이 끝난 뒤 서비스마다 별도 스레드로 실행. 대기 가능
--   }
-- 서비스는 서로를 require 하지 않는다(순환 방지). 필요한 서비스는 ctx.Services 에서 이름으로 꺼내 쓴다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

Log.setLevel(Config.Debug.LogLevel)

if Config.Debug.Uptime.TrackConnections then
	local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
	Janitor.trackConnections()
end

type Context = {
	Config: any,
	Services: { [string]: any },
}

type Entry = {
	name: string,
	priority: number,
	service: any,
}

local ctx: Context = {
	Config = Config,
	Services = {},
}

local failFast: boolean = Config.Debug.FailFastOnServiceError

local function fail(message: string)
	if failFast then
		error(message, 0)
	end
	Log.error("Server", "%s", message)
end

-- 1) 서비스 모듈 로드
local entries: { Entry } = {}
local servicesFolder = script:FindFirstChild("Services")
local folders = { servicesFolder }
if Config.Debug.DevTools.Enabled then
	table.insert(folders, script:FindFirstChild("DevTools"))
end
for _, folder in folders do
	for _, module in folder:GetChildren() do
		if module:IsA("ModuleScript") then
			local ok, result = xpcall(require, debug.traceback, module)
			if ok and type(result) == "table" then
				if result.Enabled == false then
					continue
				end
				local name: string = result.Name or module.Name
				table.insert(entries, {
					name = name,
					priority = result.Priority or 100,
					service = result,
				})
			else
				fail(string.format("서비스 %s 로드 실패: %s", module.Name, tostring(result)))
			end
		end
	end
end

table.sort(entries, function(a: Entry, b: Entry)
	if a.priority ~= b.priority then
		return a.priority < b.priority
	end
	return a.name < b.name
end)

for _, entry in entries do
	if ctx.Services[entry.name] ~= nil then
		fail(string.format("서비스 이름 중복: %s", entry.name))
	end
	ctx.Services[entry.name] = entry.service
end

-- 2) Init (순서대로, 대기 금지)
local initialized: { Entry } = {}
for _, entry in entries do
	local init = entry.service.Init
	if init == nil then
		table.insert(initialized, entry)
	else
		local ok, err = xpcall(init, debug.traceback, ctx)
		if ok then
			table.insert(initialized, entry)
		else
			fail(string.format("서비스 %s Init 실패: %s", entry.name, tostring(err)))
		end
	end
end

-- 3) Start (서비스마다 별도 스레드)
for _, entry in initialized do
	local start = entry.service.Start
	if start ~= nil then
		task.spawn(function()
			local ok, err = xpcall(start, debug.traceback, ctx)
			if not ok then
				fail(string.format("서비스 %s Start 실패: %s", entry.name, tostring(err)))
			end
		end)
	end
end

ReplicatedStorage:SetAttribute("KaijuServerReady", true)
Log.info("Server", "부팅 완료: 서비스 %d개 (최대 인원 %d)", #initialized, Config.Game.MaxPlayers)
