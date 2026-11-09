--!strict
-- [Roblox · 클라이언트] 프로필 보기 보관 컨트롤러 (Priority 10).
-- 하는 일: 서버가 "본인에게만" 보내 주는 프로필 보기(ClientView: 포인트·해금·업그레이드·클랜)를 받아 보관하고, 새 보기를 채택하면 시그널로 알린다.
--          값이 도착하는 길은 둘이다: (1) 접속 직후 한 번 조회(Net.invokeServer DataGetProfile) (2) 변경 때마다 서버가 보내는 이벤트(DataProfileChanged).
--          두 길이 뒤바뀌어 도착해도 안전하도록 Seq 가 더 큰 것만 채택한다(ProfileSchema.mergeClientView, 진영 인원 집계와 같은 규약).
-- 하지 않는 일: 화면 그리기·표시 규칙(ShopController/ShopUiState), 값의 확정(서버). 보관한 값은 표시 전용이다.
-- 공개: DataController.ProfileChanged(시그널, 새 보기 채택 시) / DataController.getProfile()(아직 못 받았으면 nil, 읽기 전용 — 변경 금지).
-- 계약: docs/stages/stage-2a.md §3.11.
--
-- 수명주기: Init 은 값만 초기화하고 연결(대기 금지). Start(별도 스레드)에서 이벤트를 먼저 구독하고 조회한다(조회가 응답하지 않으면 재시도).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type ClientView = ProfileSchema.ClientView

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	janitor: Janitor.Janitor, -- 이벤트 구독을 모아서 정리한다
	retrySeconds: number, -- 조회 실패 뒤 재시도 간격
	profile: ClientView?, -- 채택한 가장 새로운 보기
	stopped: boolean,
}

local LOG_TAG = "Data"

local state: State? = nil

local DataController = {
	Name = "DataController",
	Priority = 10,
	-- 새 보기를 채택했을 때 (view: ClientView). 모듈 로드 시 만들어 두므로 다른 컨트롤러가 Init 에서 연결할 수 있다.
	ProfileChanged = Signal.new(),
}

-- 새로 받은 보기(조회 응답이든 이벤트든)를 Seq 규칙으로 합친다. 낡거나 형식이 틀린 값은 무시된다(mergeClientView 가 current 를 그대로 돌려준다).
local function adopt(s: State, incoming: any)
	if s.stopped then
		return
	end
	local merged = ProfileSchema.mergeClientView(s.profile, incoming)
	if merged ~= s.profile then
		s.profile = merged
		if merged ~= nil then
			DataController.ProfileChanged:Fire(merged)
		end
	end
end

-- 변경 이벤트 구독. 서버가 리모트를 만들 때까지 기다릴 수 있으므로(Net.event 는 나타날 때까지 대기) 별도 스레드에서 호출한다.
local function subscribe(s: State)
	local ok, connection = pcall(Net.onClientEvent, Names.Remote.DataProfileChanged, function(view: any)
		adopt(s, view)
	end)
	if not ok then
		Log.error(LOG_TAG, "프로필 변경 이벤트를 구독하지 못했다: %s", tostring(connection))
		return
	end
	if s.stopped then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

-- 최초 조회. 서버가 아직 프로필을 불러오지 못했거나(nil) 호출 제한으로 응답하지 않거나 통신 오류면 잠시 뒤 다시 시도한다.
-- 그 사이 이벤트가 먼저 와서 값이 채워졌다면 재시도를 멈춘다.
local function fetch(s: State)
	local failures = 0
	while not s.stopped and s.profile == nil do
		local ok, result = pcall(Net.invokeServer, Names.Remote.DataGetProfile)
		if ok then
			adopt(s, result)
		end
		if s.stopped or s.profile ~= nil then
			return
		end
		failures += 1
		if failures == 1 then
			local reason = if not ok
				then tostring(result)
				elseif result == nil then "응답 없음(아직 불러오는 중이거나 호출 제한)"
				else "형식이 틀린 응답"
			Log.warn(
				LOG_TAG,
				"프로필을 받지 못했다(%s). %.1f초 뒤 다시 시도한다",
				reason,
				s.retrySeconds
			)
		end
		task.wait(s.retrySeconds)
	end
end

local function stop(s: State)
	if s.stopped then
		return
	end
	s.stopped = true
	s.janitor:Cleanup()
end

function DataController.Init(ctx: Context)
	local retrySeconds = (ctx.Config :: any).Ui.Shop.ProfileRetrySeconds
	assert(
		Validate.number(retrySeconds, 0),
		"DataController: Config.Ui.Shop.ProfileRetrySeconds 는 0 이상의 숫자여야 한다"
	)
	local s: State = {
		janitor = Janitor.new(),
		retrySeconds = retrySeconds,
		profile = nil,
		stopped = false,
	}
	state = s

	local player = Players.LocalPlayer
	if player ~= nil then
		s.janitor:Add(player.Destroying:Connect(function()
			stop(s)
		end))
	end
end

function DataController.Start(_ctx: Context)
	local s = state
	if s == nil or s.stopped then
		return
	end
	-- 이벤트를 먼저 연결하고(이미 있는 리모트면 이 줄이 끝나기 전에 연결된다) 그다음 조회한다.
	task.spawn(subscribe, s)
	fetch(s)
end

-- 지금까지 채택한 프로필 보기. 아직 못 받았으면 nil. 읽기 전용이다(변경 금지: 표시 전용이고 확정은 서버).
function DataController.getProfile(): ClientView?
	local s = state
	if s == nil then
		return nil
	end
	return s.profile
end

return DataController
