--!strict
-- [클라이언트 진입점] StarterPlayerScripts/Client (LocalScript)
-- Controllers 폴더의 모든 컨트롤러 모듈을 읽어서 Init → Start 순서로 실행한다. 컨트롤러 추가 = 파일 하나 추가.
--
-- 컨트롤러 모듈 규칙(서버 서비스와 같다):
--   return {
--       Name = "FactionController", Priority = 100,
--       Init = function(ctx) end,   -- 대기(yield) 금지
--       Start = function(ctx) end,  -- 별도 스레드, 대기 가능
--   }
-- 컨트롤러끼리는 서로 require 하지 않고 ctx.Controllers 에서 이름으로 꺼내 쓴다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

Log.setLevel(Config.Debug.LogLevel)

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Entry = {
	name: string,
	priority: number,
	controller: any,
}

local ctx: Context = {
	Config = Config,
	Controllers = {},
}

local failFast: boolean = Config.Debug.FailFastOnServiceError

local function fail(message: string)
	if failFast then
		error(message, 0)
	end
	Log.error("Client", "%s", message)
end

local entries: { Entry } = {}
local controllersFolder = script:FindFirstChild("Controllers")
local folders = { controllersFolder }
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
					controller = result,
				})
			else
				fail(string.format("컨트롤러 %s 로드 실패: %s", module.Name, tostring(result)))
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
	if ctx.Controllers[entry.name] ~= nil then
		fail(string.format("컨트롤러 이름 중복: %s", entry.name))
	end
	ctx.Controllers[entry.name] = entry.controller
end

local initialized: { Entry } = {}
for _, entry in entries do
	local init = entry.controller.Init
	if init == nil then
		table.insert(initialized, entry)
	else
		local ok, err = xpcall(init, debug.traceback, ctx)
		if ok then
			table.insert(initialized, entry)
		else
			fail(string.format("컨트롤러 %s Init 실패: %s", entry.name, tostring(err)))
		end
	end
end

for _, entry in initialized do
	local start = entry.controller.Start
	if start ~= nil then
		task.spawn(function()
			local ok, err = xpcall(start, debug.traceback, ctx)
			if not ok then
				fail(string.format("컨트롤러 %s Start 실패: %s", entry.name, tostring(err)))
			end
		end)
	end
end

Log.info("Client", "부팅 완료: 컨트롤러 %d개", #initialized)
