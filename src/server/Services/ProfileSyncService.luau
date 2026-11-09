--!strict
-- [서버 서비스 · Priority 12] ProfileSyncService: 프로필 보기(ClientView)를 **본인에게만** 보낸다. 계약: docs/stages/stage-2a.md §3.10, §6.
--
-- 포인트·해금·업그레이드는 Player Attribute 나 FireAllClients 로 복제하지 않는다(다른 플레이어에게 보인다, D-035).
--   · Data.GetProfile (RemoteFunction, C→S): 호출한 본인의 ClientView, 프로필이 로드되기 전·실패면 nil. 인자는 무시한다.
--   · Data.ProfileChanged (RemoteEvent, S→본인): DataService.ProfileLoaded / ProfileChanged 가 있으면 그 플레이어를 dirty 로 표시하고,
--     Heartbeat 에서 플레이어마다 ClientSyncInterval 간격으로 합쳐서 FireClient 한다(조용했다면 첫 변경은 바로 나가고, 간격 안의 변경은 모아서 나간다).
--   · Seq 는 플레이어별로 보기를 만들 때마다 1 증가한다(GetProfile 응답도 포함). 클라이언트는 더 큰 Seq 만 채택하므로 순서가 뒤바뀌어 도착해도 안전하다.
-- 프로필 테이블은 DataService 밖으로 나오지 않는다: DataService.query 안에서 깊은 복사본(ProfileSchema.clientView)만 만든다.
-- 서비스끼리 require 하지 않는다: DataService 는 Init 에서 ctx.Services 로 받는다(Priority 10 이 먼저 Init 된다).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 플레이어마다 하나. 한 번이라도 보기를 만든 플레이어에게만 생긴다.
type Sync = {
	Seq: number, -- 마지막으로 만든 보기의 번호(처음 만들면 1)
	LastSentAt: number, -- 마지막으로 이벤트를 보낸 시각(os.clock). 아직 안 보냈으면 -무한대
}

local ProfileSyncService = {}
ProfileSyncService.Name = "ProfileSyncService"
ProfileSyncService.Priority = 12

local syncs: { [Player]: Sync } = {}
local dirty: { [Player]: boolean } = {} -- 아직 보내지 않은 변경이 있는 플레이어
local dataService: any = nil -- Init 에서 채운다
local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)

-- 프로필이 Loaded 일 때만 새 보기를 만든다(Seq 를 하나 올린다). 아니면 nil(Seq 는 그대로).
local function buildView(player: Player): ProfileSchema.ClientView?
	local sync = syncs[player]
	local nextSeq = if sync ~= nil then sync.Seq + 1 else 1
	local ok, view = dataService.query(player, function(profile: ProfileSchema.Profile)
		return ProfileSchema.clientView(profile, nextSeq)
	end)
	if not ok or view == nil then
		return nil
	end
	if sync == nil then
		sync = { Seq = 0, LastSentAt = -math.huge }
		syncs[player] = sync
	end
	sync.Seq = nextSeq
	return view
end

local function markDirty(player: Player)
	-- 나가는 플레이어에게는 보내지 않는다(Heartbeat 에서도 한 번 더 거른다)
	if player.Parent == Players then
		dirty[player] = true
	end
end

local function onProfileLoaded(player: Player)
	markDirty(player)
end

local function onProfileChanged(player: Player, _reason: string)
	markDirty(player)
end

local function onPlayerRemoving(player: Player)
	syncs[player] = nil
	dirty[player] = nil
end

-- Data.GetProfile: 호출한 본인의 보기만 돌려준다(인자는 받지 않는다). 레이트 리밋·pcall 은 Net 이 이미 처리했다.
local function handleGetProfile(player: Player): ProfileSchema.ClientView?
	return buildView(player)
end

local function sendView(player: Player, now: number)
	dirty[player] = nil
	local view = buildView(player)
	if view == nil then
		return -- 그 사이 해제·실패로 프로필이 Loaded 가 아니다. 보낼 것이 없다
	end
	local sync = syncs[player]
	if sync ~= nil then
		sync.LastSentAt = now
	end
	-- 본인에게만(FireClient). 클라이언트가 나가는 도중이어도 다른 플레이어의 전송이 막히지 않게 격리한다.
	local ok, err = pcall(Net.fireClient, Names.Remote.DataProfileChanged, player, view)
	if not ok then
		Log.warn("ProfileSync", "%s 에게 프로필 보기 전송 실패: %s", player.Name, tostring(err))
	end
end

-- 변경을 모아서 보낸다: 플레이어마다 직전 전송 이후 ClientSyncInterval 이 지났을 때만 보낸다.
-- 한동안 조용했다면 첫 변경은 기다리지 않고 바로 나간다. 변경이 없으면 시간이 지나도 보내지 않는다.
local function onHeartbeat(_deltaTime: number)
	if next(dirty) == nil then
		return
	end
	local now = os.clock()
	local interval: number = Config.Data.ClientSyncInterval
	for player in dirty do
		if player.Parent ~= Players then
			dirty[player] = nil
			syncs[player] = nil
		else
			local sync = syncs[player]
			if sync == nil or now - sync.LastSentAt >= interval then
				sendView(player, now)
			end
		end
	end
end

function ProfileSyncService.Init(ctx: Context)
	local service = ctx.Services.DataService
	assert(
		service ~= nil
			and service.ProfileLoaded ~= nil
			and service.ProfileChanged ~= nil
			and type(service.query) == "function",
		"ProfileSyncService: DataService 가 필요하다(Priority 10 이 먼저 Init 되어야 한다)"
	)
	dataService = service

	-- 클라이언트가 WaitForChild 로 기다리는 이벤트는 첫 전송 전에 미리 만들어 둔다(없으면 DataController 가 첫 변경까지 멈춘다)
	Net.event(Names.Remote.DataProfileChanged)
	Net.onServerInvoke(Names.Remote.DataGetProfile, handleGetProfile)

	janitor:Cleanup()
	janitor:Add(service.ProfileLoaded:Connect(onProfileLoaded))
	janitor:Add(service.ProfileChanged:Connect(onProfileChanged))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))
end

return ProfileSyncService
