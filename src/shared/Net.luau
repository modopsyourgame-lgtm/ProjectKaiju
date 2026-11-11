--!strict
-- [Roblox] 리모트 이벤트/함수를 한 곳에서 만들고 찾는다. 서버가 처음 요청하면 만들고, 클라이언트는 나타날 때까지 기다린다.
--
-- 서버 핸들러(onServerEvent / onServerInvoke)는 항상 (1) 레이트 리밋 (2) 선택적 인자 검증 (3) pcall 을 거친다.
-- 인자 검증은 최소한이다. 핸들러가 받은 값을 Util/Validate 로 한 번 더 검사하고, 권한(진영·거리·쿨타임 등)은 서버 상태로 판단한다.
-- 이름은 Names.Remote 에 상수로 정의해서 쓴다("영역.동작" 형식).
-- 서버→클라이언트 호출은 이벤트만 쓴다(RemoteFunction:InvokeClient 는 클라이언트가 응답하지 않으면 서버가 멈출 수 있어 금지).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local RateLimiter = require(Shared:WaitForChild("Util"):WaitForChild("RateLimiter"))

local IS_SERVER = RunService:IsServer()

local Net = {}

local remotesFolder: Folder? = nil

local function getFolder(): Folder
	if remotesFolder then
		return remotesFolder
	end
	local folderName: string = Config.Net.RemotesFolderName
	local existing = ReplicatedStorage:FindFirstChild(folderName)
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing
	elseif IS_SERVER then
		folder = Instance.new("Folder")
		folder.Name = folderName
		folder.Parent = ReplicatedStorage
	else
		folder = ReplicatedStorage:WaitForChild(folderName) :: Folder
	end
	remotesFolder = folder
	return folder
end

local function getRemote(className: string, name: string): Instance
	local folder = getFolder()
	local existing = folder:FindFirstChild(name)
	if existing == nil then
		if IS_SERVER then
			existing = Instance.new(className)
			existing.Name = name
			existing.Parent = folder
		else
			existing = folder:WaitForChild(name)
		end
	end
	assert(existing:IsA(className), string.format("Net: '%s' 는 %s 가 아니다", name, className))
	return existing
end

-- 이름으로 RemoteEvent 를 얻는다(서버: 없으면 생성 / 클라이언트: 나타날 때까지 대기).
function Net.event(name: string): RemoteEvent
	return getRemote("RemoteEvent", name) :: RemoteEvent
end

-- 이름으로 RemoteFunction 을 얻는다. 클라이언트→서버 요청/응답 전용.
function Net.func(name: string): RemoteFunction
	return getRemote("RemoteFunction", name) :: RemoteFunction
end

----------------------------------------------------------------------
-- 서버 측
----------------------------------------------------------------------

local limiters: { [string]: RateLimiter.RateLimiter } = {}

local function getLimiter(name: string): RateLimiter.RateLimiter
	local limiter = limiters[name]
	if limiter == nil then
		local override = Config.Net.RateLimitOverrides[name]
		local perSecond: number = (override and override.PerSecond) or Config.Net.RateLimit.DefaultPerSecond
		local burst: number = (override and override.Burst) or Config.Net.RateLimit.DefaultBurst
		limiter = RateLimiter.new(perSecond, burst)
		limiters[name] = limiter
	end
	return limiter
end

-- 13단계 성능 측정용 호출 카운터(서버 전용). 리모트 이름별 { Calls = 받은 호출 수, Limited = 레이트 리밋으로 버린 수, Invalid = 검증 실패로 버린 수 }.
-- 증가는 핸들러 안에서 표 필드 +1 뿐이다(해시 접근은 리모트를 등록할 때 한 번). Config.Debug.Perf 와 무관하게 항상 센다.
type CallCount = { Calls: number, Limited: number, Invalid: number }
local callCounts: { [string]: CallCount } = {}

local function counterOf(name: string): CallCount
	local counter = callCounts[name]
	if counter == nil then
		counter = { Calls = 0, Limited = 0, Invalid = 0 }
		callCounts[name] = counter
	end
	return counter
end

-- 지금까지의 호출 카운터 복사본(읽어도 원본은 바뀌지 않는다). 서버 전용.
function Net.getCallCounts(): { [string]: CallCount }
	assert(IS_SERVER, "Net.getCallCounts 는 서버에서만 사용한다")
	local copy: { [string]: CallCount } = {}
	for name, counter in callCounts do
		copy[name] = { Calls = counter.Calls, Limited = counter.Limited, Invalid = counter.Invalid }
	end
	return copy
end

-- 클라이언트→서버 이벤트 수신. validate 가 있으면 인자를 먼저 검사하고, false 면 호출을 버린다.
-- limitExempt 가 있고 true 를 돌려주는 호출은 호출 제한을 받지 않는다(제한 버킷도 쓰지 않는다).
-- '끝내기·해제' 같은 멱등·저비용 신호가 제한에 걸려 버려져 서버 상태가 남는 것을 막는 용도다.
-- limitExempt 는 인자 모양이 뭐든(검증 전) 오류 없이 불리언을 돌려줘야 하고, 핸들러는 값싸고 멱등이어야 한다.
function Net.onServerEvent(
	name: string,
	handler: (player: Player, ...any) -> (),
	validate: ((...any) -> boolean)?,
	limitExempt: ((...any) -> boolean)?
): RBXScriptConnection
	assert(IS_SERVER, "Net.onServerEvent 는 서버에서만 사용한다")
	local remote = Net.event(name)
	local limiter = getLimiter(name)
	local counter = counterOf(name)
	return remote.OnServerEvent:Connect(function(player: Player, ...: any)
		counter.Calls += 1
		local exempt = limitExempt ~= nil and limitExempt(...) == true
		if not exempt and not limiter:allow(player, workspace:GetServerTimeNow()) then
			counter.Limited += 1
			Log.debug("Net", "%s: 호출 제한 초과 (%s)", name, player.Name)
			return
		end
		if validate ~= nil and not validate(...) then
			counter.Invalid += 1
			Log.warn("Net", "%s: 잘못된 인자 (%s)", name, player.Name)
			return
		end
		local ok, err = pcall(handler, player, ...)
		if not ok then
			Log.error("Net", "%s 핸들러 오류: %s", name, tostring(err))
		end
	end)
end

-- 클라이언트→서버 요청/응답. 한 이름에 핸들러는 하나만 둘 수 있다. 실패하면 nil 을 돌려준다.
function Net.onServerInvoke(name: string, handler: (player: Player, ...any) -> ...any)
	assert(IS_SERVER, "Net.onServerInvoke 는 서버에서만 사용한다")
	local remote = Net.func(name)
	local limiter = getLimiter(name)
	local counter = counterOf(name)
	remote.OnServerInvoke = function(player: Player, ...: any): ...any
		counter.Calls += 1
		if not limiter:allow(player, workspace:GetServerTimeNow()) then
			counter.Limited += 1
			return nil
		end
		local results = table.pack(pcall(handler, player, ...))
		if not results[1] then
			Log.error("Net", "%s 핸들러 오류: %s", name, tostring(results[2]))
			return nil
		end
		return table.unpack(results, 2, results.n)
	end
end

function Net.fireClient(name: string, player: Player, ...: any)
	Net.event(name):FireClient(player, ...)
end

function Net.fireClients(name: string, players: { Player }, ...: any)
	local remote = Net.event(name)
	for _, player in players do
		remote:FireClient(player, ...)
	end
end

function Net.fireAllClients(name: string, ...: any)
	Net.event(name):FireAllClients(...)
end

if IS_SERVER then
	Players.PlayerRemoving:Connect(function(player: Player)
		for _, limiter in limiters do
			limiter:forget(player)
		end
	end)
end

----------------------------------------------------------------------
-- 클라이언트 측
----------------------------------------------------------------------

function Net.onClientEvent(name: string, handler: (...any) -> ()): RBXScriptConnection
	assert(not IS_SERVER, "Net.onClientEvent 는 클라이언트에서만 사용한다")
	return Net.event(name).OnClientEvent:Connect(handler)
end

function Net.fireServer(name: string, ...: any)
	assert(not IS_SERVER, "Net.fireServer 는 클라이언트에서만 사용한다")
	Net.event(name):FireServer(...)
end

function Net.invokeServer(name: string, ...: any): ...any
	assert(not IS_SERVER, "Net.invokeServer 는 클라이언트에서만 사용한다")
	return Net.func(name):InvokeServer(...)
end

return Net
