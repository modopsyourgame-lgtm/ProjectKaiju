--!strict
-- [서버 서비스 · Priority 48] ClanService: 클랜(진영별 슬롯 · 서버 간 공유 저장 · 같은 클랜 판정 · 무전 하위 채널 데이터)의 Roblox 연결부.
-- 계약: docs/stages/stage-2b.md §3.7, §6, §7 (D-042 ~ D-053). 규칙은 전부 순수 모듈이 한다:
--   Logic/ClanName(이름·키) · ClanRules(레코드 변경 규칙) · ClanOps(순서·보상·재시도) · ClanSync(캐시·재조회 시점·발행·포인터 검증·클라이언트 상태).
-- 이 파일은 얇은 연결부다: Roblox 이벤트(PlayerAdded 대신 DataService.ProfileLoaded, FactionChanged, Heartbeat, 리모트, MessagingService) ↔ 순수 규칙 호출 + 결과 적용
-- (Attribute, 시그널, 프로필 포인터 변경(DataService.mutate), 클라이언트 전송).
--
-- [핵심 불변식]
--   1) 소속의 권위는 클랜 레코드(DataStore)이고 프로필 ClanIds[진영] 은 "검증되는 포인터"다(D-042). 슬롯은 검증(Verified)된 것만 활성 클랜(=같은 클랜 보호·Attribute)이 된다.
--      검증은 재조회 결과마다 다시 하고, 작업 중(Busy)인 플레이어는 건너뛰었다가 작업이 끝나면 다시 한다(가입 도중 포인터를 지우는 경쟁 방지).
--   2) 프로필은 DataService.query/mutate 로만 읽고 바꾼다(포인터는 ProfileSchema.setClanId). DataStore 는 직접 부르지 않고 DataService.openStore 로 얻는다.
--   3) 플레이어마다 클랜 작업은 한 번에 하나(Busy 직렬화). 만들기는 CreateCooldown(UserId 별, 실패도 센다).
--   4) areSameClan 은 메모리만 읽는 O(1) 동기 함수다(데미지 판정 중에 불린다). 정확성은 TTL 재조회가, 메시지는 가속이다.
--   5) 서버 권한: 클라이언트가 보내는 값은 진영·이름·클랜 ID·채널 ID 문자열뿐이다. UserId·권한은 서버가 Player 와 레코드로 안다.
--   6) 구독·발행 실패와 모든 재조회 오류는 게임을 막지 않는다(로그만). 필터(TextService)는 fail closed.
--   7) Init 에는 yield 가 없다(저장소 열기·구독은 Start).
--
-- 서비스끼리 require 하지 않는다: DataService · FactionService · RelationService 는 Init 에서 ctx.Services 로 받는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local FactionRegistry = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local ClanName = require(Shared:WaitForChild("Logic"):WaitForChild("ClanName"))
local ClanOps = require(Shared:WaitForChild("Logic"):WaitForChild("ClanOps"))
local ClanRules = require(Shared:WaitForChild("Logic"):WaitForChild("ClanRules"))
local ClanSync = require(Shared:WaitForChild("Logic"):WaitForChild("ClanSync"))
local DataSession = require(Shared:WaitForChild("Logic"):WaitForChild("DataSession"))
local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local TableUtil = require(Shared:WaitForChild("Util"):WaitForChild("TableUtil"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

-- 진영 슬롯 하나: 프로필 포인터가 가리키는 클랜. Verified 는 클랜 레코드와 대조해 내가 멤버임을 확인했는가.
type Slot = { ClanId: string, Verified: boolean }

-- 플레이어 한 명의 클랜 상태(메모리 전용). 프로필 불러오기(ProfileLoaded) 때 만들고 해제(ProfileReleasing/PlayerRemoving) 때 지운다.
type PlayerState = {
	Player: Player,
	UserId: number,
	Name: string, -- 로그용
	Slots: { [string]: Slot },
	SlotsLoaded: boolean, -- 프로필에서 슬롯을 읽었는가
	Active: string?, -- 활성 클랜 ID(검증된 현재 진영의 슬롯)
	ActiveName: string?, -- Attribute 로 내보낸 이름(필터 통과본)
	Busy: boolean, -- 클랜 작업이 진행 중인가(플레이어별 직렬화)
	StateSeq: number, -- 본인에게 보낸(또는 GetState 로 만든) 상태의 번호
	StateDirty: boolean,
	LastSentAt: number, -- 마지막으로 StateChanged 를 보낸 시각(단조 시계)
	Removed: boolean, -- 정리됨(진행 중이던 작업이 끝나도 슬롯·활성을 건드리지 않는다)
}

local ClanService = {}
ClanService.Name = "ClanService"
ClanService.Priority = 48

-- 시그널은 모듈 로드 시점에 만들어 둔다(다른 서비스가 Init 에서 바로 :Connect 해도 된다). 핸들러는 Signal 이 task.spawn 으로 실행한다.
--   ActiveClanChanged:   :Connect(function(player: Player, newClanId: string?, oldClanId: string?) end)  활성 클랜(현재 진영 슬롯의 검증된 클랜)이 바뀔 때(이탈 포함, new == nil)
--   ClanChanged:         :Connect(function(clanId: string) end)  캐시된 클랜의 이름·클랜장·멤버·삭제 상태가 바뀜(로컬 변경·원격 갱신 모두)
--   ClanChannelsChanged: :Connect(function(clanId: string) end)  채널 목록이 바뀜
ClanService.ActiveClanChanged = Signal.new()
ClanService.ClanChanged = Signal.new()
ClanService.ClanChannelsChanged = Signal.new()

local cfg: any = Config.Clan
local Code = ClanRules.Code
local Kind = ClanSync.Kind

-- 진영 목록(레지스트리 순서)과 집합(리모트 인자 검증용)
local factionList: { string } = FactionRegistry.List
local factionSet: { [string]: boolean } = {}
for _, factionName in Names.Faction do
	factionSet[factionName] = true
end

local players: { [Player]: PlayerState } = {}
local dirtyStates: { [PlayerState]: boolean } = {}
local lastCreateAt: { [number]: number } = {} -- UserId → 마지막 만들기 시도 시각(단조 시계, CreateCooldown)
local sync: ClanSync.State = ClanSync.newState()
local ops: ClanOps.Ops? = nil -- Start 에서 저장소를 연 뒤에 채운다(그 전의 요청은 NotLoaded)
local messaging: any = nil -- MessagingService(Start 에서 얻는다). nil 이면 구독·발행 없음(TTL 재조회만)
local dataService: any = nil -- Init 에서 채운다
local factionService: any = nil
local tickElapsed = 0
local janitor = Janitor.new() -- 서비스 수명 동안 유지되는 연결(Init 을 다시 불러도 겹치지 않게 모아 둔다)

----------------------------------------------------------------------
-- 작은 도우미
----------------------------------------------------------------------

-- 단조 시계 하나(ClanSync 의 모든 시각 · 쿨다운 · 전송 간격). DataStore 의 epoch 와 섞지 않는다.
local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function verbose(fmt: string, ...: any)
	if Config.Debug.ClanVerboseLog == true then
		Log.debug("Clan", fmt, ...)
	end
end

local function isPresent(player: Player): boolean
	return player.Parent == Players
end

local function getOrCreateState(player: Player): PlayerState
	local existing = players[player]
	if existing ~= nil then
		return existing
	end
	local state: PlayerState = {
		Player = player,
		UserId = player.UserId,
		Name = player.Name,
		Slots = {},
		SlotsLoaded = false,
		Active = nil,
		ActiveName = nil,
		Busy = false,
		StateSeq = 0,
		StateDirty = false,
		LastSentAt = -math.huge,
		Removed = false,
	}
	players[player] = state
	return state
end

local function markDirty(state: PlayerState)
	state.StateDirty = true
	dirtyStates[state] = true
end

-- 프로필의 ClanIds[faction](읽기 전용 복사). 프로필이 없거나 포인터가 없으면 nil.
local function readPointer(player: Player, faction: string): string?
	local ok, pointer = dataService.query(player, function(profile: ProfileSchema.Profile): string?
		return profile.ClanIds[faction]
	end)
	if ok and type(pointer) == "string" then
		return pointer
	end
	return nil
end

----------------------------------------------------------------------
-- 활성 클랜 · Attribute
----------------------------------------------------------------------

-- 활성 클랜 = 현재 진영 슬롯의 검증된 클랜. FactionChanged · ProfileLoaded · 검증 · 작업 어느 것이 먼저 와도 갖춰진 시점에 부르면 같은 결과다.
-- 바뀌면 Attribute(ClanId · ClanName)를 먼저 설정·삭제하고 ActiveClanChanged 를 마지막에 발화한다(핸들러가 읽는 상태는 이미 최신).
local function recomputeActive(state: PlayerState)
	if state.Removed then
		return
	end
	local faction: string? = factionService.getFaction(state.Player)
	local newId = ClanSync.activeClanId(state.Slots, faction)
	local newName: string? = nil
	if newId ~= nil then
		local entry = ClanSync.get(sync, newId)
		if entry ~= nil and entry.Summary ~= nil then
			newName = entry.Summary.Name
		end
	end

	local oldId = state.Active
	if newId == oldId then
		-- 이름만 바뀌었을 수 있다(ClanChanged)
		if newId ~= nil and newName ~= state.ActiveName then
			state.ActiveName = newName
			state.Player:SetAttribute(Names.Attr.ClanName, newName)
		end
		return
	end
	state.Active = newId
	state.ActiveName = newName
	state.Player:SetAttribute(Names.Attr.ClanName, newName)
	state.Player:SetAttribute(Names.Attr.ClanId, newId)
	Log.info("Clan", "%s 활성 클랜: %s -> %s", state.Name, tostring(oldId), tostring(newId))
	ClanService.ActiveClanChanged:Fire(state.Player, newId, oldId)
end

----------------------------------------------------------------------
-- 슬롯 · 포인터 검증(D-042)
----------------------------------------------------------------------

-- 슬롯을 프로필의 포인터에 맞춘다(관심 등록·해제 포함). 형식이 틀린 ID 는 슬롯으로 쓰지 않는다(프로필은 건드리지 않는다, D-032).
local function reloadSlot(state: PlayerState, faction: string)
	local pointer = readPointer(state.Player, faction)
	local slot = state.Slots[faction]
	if pointer ~= nil and not ClanName.isClanId(cfg, pointer) then
		pointer = nil
	end
	if slot ~= nil and slot.ClanId == pointer then
		return
	end
	if slot ~= nil then
		state.Slots[faction] = nil
		ClanSync.untrack(sync, slot.ClanId, state.UserId)
	end
	if pointer ~= nil and not state.Removed then
		state.Slots[faction] = { ClanId = pointer, Verified = false }
		ClanSync.track(sync, pointer, state.UserId, serverNow())
	end
end

-- 포인터를 지운다(프로필 ClanIds + 슬롯 + 관심). 프로필이 없으면(이탈 중) 아무 것도 하지 않고 false.
local function clearSlot(state: PlayerState, faction: string, slot: Slot): boolean
	local ok, _changed, cleared = dataService.mutate(
		state.Player,
		function(profile: ProfileSchema.Profile): (boolean, boolean)
			local success, changed = ProfileSchema.setClanId(profile, faction, slot.ClanId, nil)
			return changed, success
		end,
		{ Reason = "Clan", Priority = false, Transactional = true }
	)
	if not ok then
		return false
	end
	Log.info(
		"Clan",
		"%s 의 %s 클랜 포인터를 지웠다(레코드와 맞지 않음): %s",
		state.Name,
		faction,
		slot.ClanId
	)
	state.Slots[faction] = nil
	ClanSync.untrack(sync, slot.ClanId, state.UserId)
	if cleared ~= true then
		reloadSlot(state, faction) -- 포인터가 이미 다른 값이었다: 프로필에 맞춘다
	end
	return true
end

-- 읽기 결과(status, record)를 캐시에 반영한다(정의는 아래, 신선 확인 스레드가 쓴다).
local applyRead: (clanId: string, status: string, record: any?) -> ()

-- 신선한 확인이 진행 중인 슬롯(같은 슬롯에 확인 스레드를 겹쳐 띄우지 않는다).
local confirming: { [Slot]: boolean } = {}

-- 캐시가 "포인터를 지워라"(Live 인데 내가 멤버가 아님 · 진영 불일치 · 레코드 없음)고 할 때, 지우기 전에 신선한 읽기(ops.fetch(.., true))로 한 번 더 확인한다.
-- 캐시는 최대 RefreshInterval + GetAsync 4초 낡을 수 있어서, 다른 서버에서 방금 가입한 사람의 포인터를 낡은 캐시로 지우면 유령 멤버가 생긴다.
-- (같은 서버의 다른 클랜원 때문에 캐시가 이미 있는 클랜에 접속 직후 들어오는 흐름이 가장 흔하다.) 읽기 실패는 지우지 않고 미검증으로 둔다.
-- 확인 스레드는 yield 하므로 돌아오면 상태가 바뀌었을 수 있다(나감 · 슬롯 교체 · 작업 시작): 같은 슬롯이고 Busy 가 아닐 때만 결과를 적용한다.
local function confirmClearFresh(state: PlayerState, faction: string, slot: Slot)
	local activeOps = ops
	if activeOps == nil or confirming[slot] then
		return
	end
	confirming[slot] = true
	task.spawn(function()
		local clanId = slot.ClanId
		local ok, status, record = pcall(activeOps.fetch, clanId, true)
		if not ok then
			Log.warn("Clan", "포인터 확인 읽기 오류(%s): %s", clanId, tostring(status))
		end
		-- 캐시에도 반영한다(이 슬롯은 아직 confirming 이라 이 안에서 다시 확인하지 않는다). 이름·멤버 변경 알림도 여기서 나간다.
		if ok and status ~= "Error" then
			applyRead(clanId, status, record)
		end
		confirming[slot] = nil
		if not ok or status == "Error" then
			return -- 미검증으로 둔다(다음 재조회·이벤트에서 다시 대조한다)
		end
		if state.Removed or state.Busy or state.Slots[faction] ~= slot then
			return -- 그사이 나갔거나, 작업이 시작됐거나(끝나면 verifyPlayer 가 다시 한다), 슬롯이 바뀜
		end
		local summary: ClanRules.Summary? = nil
		if status == "Live" and record ~= nil then
			summary = ClanRules.summarize(cfg, record)
		end
		local action = ClanSync.reconcilePointer(state.UserId, faction, status, summary)
		local changed = false
		if action == "Keep" then
			if not slot.Verified then
				slot.Verified = true
				verbose("%s 의 %s 슬롯 검증됨(신선한 읽기): %s", state.Name, faction, clanId)
				changed = true
			end
		elseif action == "Clear" then
			changed = clearSlot(state, faction, slot)
		end
		if changed then
			recomputeActive(state)
			markDirty(state)
		end
	end)
end

-- 슬롯 하나를 클랜 캐시와 대조한다(ClanSync.reconcilePointer). 작업 중(Busy)이면 건너뛴다. 바뀐 것이 있으면 true.
-- Keep 은 캐시로 바로 확정하지만 Clear 는 (삭제 표시를 뺀) 신선한 읽기로 확인한 뒤에만 한다(confirmClearFresh). 그래서 Clear 판정은 true 를 돌려주지 않는다(비동기).
local function verifySlot(state: PlayerState, faction: string): boolean
	if state.Busy or state.Removed then
		return false
	end
	local slot = state.Slots[faction]
	if slot == nil then
		return false
	end
	local entry = ClanSync.get(sync, slot.ClanId)
	local status = if entry ~= nil then entry.Status else "Unknown"
	local summary = if entry ~= nil then entry.Summary else nil
	local action = ClanSync.reconcilePointer(state.UserId, faction, status, summary)
	if action == "Keep" then
		if not slot.Verified then
			slot.Verified = true
			verbose("%s 의 %s 슬롯 검증됨: %s", state.Name, faction, slot.ClanId)
			return true
		end
		return false
	elseif action == "Clear" then
		if status == "Deleted" then
			return clearSlot(state, faction, slot) -- 삭제 표시는 되돌아가지 않는다(낡은 캐시여도 안전)
		end
		confirmClearFresh(state, faction, slot)
		return false
	end
	return false -- Unknown: 지우지도 확정하지도 않는다(다음 재조회에서 다시)
end

-- 플레이어의 모든 슬롯을 검증하고 바뀌었으면 활성 클랜을 다시 계산한다.
local function verifyPlayer(state: PlayerState)
	local changed = false
	for _, faction in factionList do
		if verifySlot(state, faction) then
			changed = true
		end
	end
	if changed then
		recomputeActive(state)
		markDirty(state)
	end
end

-- 프로필의 ClanIds 로 슬롯을 만든다(미검증). 프로필이 Loaded 가 아니면 false.
local function loadSlots(state: PlayerState): boolean
	local ok, ids = dataService.query(state.Player, function(profile: ProfileSchema.Profile): { [string]: string }
		return table.clone(profile.ClanIds)
	end)
	if not ok or type(ids) ~= "table" then
		return false
	end
	local now = serverNow()
	state.Slots = {}
	for _, faction in factionList do
		local clanId = ids[faction]
		if ClanName.isClanId(cfg, clanId) then
			state.Slots[faction] = { ClanId = clanId, Verified = false }
			ClanSync.track(sync, clanId, state.UserId, now)
		end
	end
	state.SlotsLoaded = true
	return true
end

-- 프로필이 Loaded 인 플레이어의 상태를 준비한다(슬롯 읽기 + 활성 계산). ProfileLoaded · Start · 리모트 어느 쪽이 먼저 와도 한 번만 한다.
local function ensureLoaded(player: Player): PlayerState?
	if not isPresent(player) or not dataService.isLoaded(player) then
		return nil
	end
	local state = getOrCreateState(player)
	if not state.SlotsLoaded then
		if not loadSlots(state) then
			return nil
		end
		-- 이미 캐시된 클랜(같은 서버의 다른 멤버가 소속)이면 재조회를 기다리지 않고 바로 대조한다. 캐시가 "내가 멤버가 아님"이라 해도
		-- 낡았을 수 있으므로 포인터는 신선한 읽기로 확인한 뒤에만 지운다(verifySlot → confirmClearFresh).
		verifyPlayer(state)
		recomputeActive(state)
		markDirty(state)
	end
	return state
end

----------------------------------------------------------------------
-- 클랜 캐시 변경의 후속 처리(재조회 · 로컬 변경 · 원격 메시지 공통)
----------------------------------------------------------------------

local function onClanCacheChanged(clanId: string, change: ClanSync.Change)
	if change.InfoChanged or change.StatusChanged then
		ClanService.ClanChanged:Fire(clanId)
	end
	if change.ChannelsChanged then
		ClanService.ClanChannelsChanged:Fire(clanId)
	end
	if not (change.Applied or change.StatusChanged) then
		return
	end
	-- 순회 중 시그널 핸들러·포인터 지우기가 players 를 건드려도 안전하도록 복사본으로 순회한다
	local snapshot: { PlayerState } = {}
	for _, state in players do
		table.insert(snapshot, state)
	end
	for _, state in snapshot do
		if not state.Removed then
			local verified = false
			for _, faction in factionList do
				local slot = state.Slots[faction]
				if slot ~= nil and slot.ClanId == clanId and verifySlot(state, faction) then
					verified = true
				end
			end
			if verified or state.Active == clanId then
				recomputeActive(state) -- 검증 결과 · 이름 변경 반영
			end
			if verified or change.InfoChanged or change.ChannelsChanged or change.StatusChanged then
				markDirty(state) -- 클랜 목록·내 클랜 정보가 바뀌었을 수 있다
			end
		end
	end
end

-- 읽기 결과(status, record)를 캐시에 반영한다.
function applyRead(clanId: string, status: string, record: any?)
	local summary: ClanRules.Summary? = nil
	if status == "Live" and record ~= nil then
		summary = ClanRules.summarize(cfg, record)
	end
	local change = ClanSync.applyRecord(cfg, sync, clanId, status, summary, serverNow())
	verbose("재조회 %s: %s (채택=%s)", clanId, status, tostring(change.Applied))
	onClanCacheChanged(clanId, change)
end

-- 재조회 한 건(Heartbeat 가 별도 스레드로 시작). 어떤 경우에도 applyRecord 를 불러 InFlight 를 끈다.
local function refreshClan(clanId: string)
	local activeOps = ops
	if activeOps == nil then
		applyRead(clanId, "Error", nil)
		return
	end
	local ok, status, record = pcall(activeOps.fetch, clanId, false)
	if not ok then
		Log.warn("Clan", "클랜 재조회 오류(%s): %s", clanId, tostring(status))
		applyRead(clanId, "Error", nil)
		return
	end
	applyRead(clanId, status, record)
end

----------------------------------------------------------------------
-- 발행 · 수신(MessagingService). 메시지는 가속용이다: 실패는 로그만, 정확성은 TTL 재조회가 보장한다.
----------------------------------------------------------------------

local function publishPayload(payload: ClanSync.Payload)
	local service = messaging
	if service == nil then
		return
	end
	local ok, err = pcall(function()
		service:PublishAsync(cfg.MessagingTopic, payload)
	end)
	if not ok then
		Log.warn("Clan", "클랜 변경 알림 발행 실패(TTL 재조회가 대신한다): %s", tostring(err))
	else
		verbose("발행 %s %s Rev %d", payload.K, payload.C, payload.R)
	end
end

local function onMessage(message: any)
	local data: any = nil
	if type(message) == "table" then
		data = message.Data
	end
	local payload = ClanSync.decode(cfg, data)
	if payload == nil then
		verbose("형식이 틀린 클랜 메시지를 버렸다")
		return
	end
	if ClanSync.onMessage(cfg, sync, payload, serverNow()) then
		verbose("클랜 메시지 수신 %s %s Rev %d", payload.K, payload.C, payload.R)
	end
end

-- 로컬 변경 결과를 캐시에 반영하고 발행을 예약한다. record 가 삭제 표시면 Deleted.
local function noteLocalChange(clanId: string, record: any?, changeKind: string, publish: boolean)
	local status: string? = nil
	local summary: ClanRules.Summary? = nil
	if changeKind == "Deleted" then
		status = "Deleted"
	elseif record ~= nil then
		local live, reason = ClanRules.isLive(record)
		if live then
			status = "Live"
			summary = ClanRules.summarize(cfg, record)
		elseif reason == "Deleted" then
			status = "Deleted"
		end
	end
	if status == nil then
		return
	end
	local now = serverNow()
	if ClanSync.get(sync, clanId) ~= nil then
		local change = ClanSync.applyRecord(cfg, sync, clanId, status, summary, now)
		onClanCacheChanged(clanId, change)
	end
	if publish and messaging ~= nil then
		local rev = 0
		if type(record) == "table" and type(record.Rev) == "number" then
			rev = record.Rev
		end
		local payloadKind = if status == "Deleted" then Kind.Deleted else Kind.Updated
		ClanSync.queuePublish(cfg, sync, clanId, payloadKind, rev, now)
	end
end

----------------------------------------------------------------------
-- 필터(TextService, fail closed)
----------------------------------------------------------------------

-- ClanOps 의 deps.Filter: (성공 여부, 필터 통과 문자열). 작성자가 서버에 없거나 호출·결과 실패·시간 초과는 (false, nil).
-- 시간 제한은 스레드를 따로 띄워 task.delay 와 경쟁시킨다(늦게 끝난 결과는 버린다).
local function filterText(text: string, userId: number): (boolean, string?)
	local authorPresent = false
	for _, candidate in Players:GetPlayers() do
		if candidate.UserId == userId then
			authorPresent = true
			break
		end
	end
	if not authorPresent then
		return false, nil
	end

	local finished = false
	local parked = false
	local resultOk = false
	local resultText: string? = nil
	local waiting = coroutine.running()

	task.spawn(function()
		local ok, value = pcall(function(): string
			local filtered = game:GetService("TextService")
				:FilterStringAsync(text, userId, Enum.TextFilterContext.PublicChat)
			return filtered:GetNonChatStringForBroadcastAsync()
		end)
		if finished then
			return -- 시간 초과로 이미 거절했다: 늦게 끝난 결과는 버린다
		end
		finished = true
		if ok and type(value) == "string" then
			resultOk = true
			resultText = value
		else
			Log.warn("Clan", "텍스트 필터 실패: %s", tostring(value))
		end
		if parked then
			task.spawn(waiting)
		end
	end)

	if not finished then
		local timer = task.delay(cfg.FilterTimeout, function()
			if finished then
				return
			end
			finished = true
			Log.warn(
				"Clan",
				"텍스트 필터가 %s초 안에 끝나지 않아 거절한다",
				tostring(cfg.FilterTimeout)
			)
			if parked then
				task.spawn(waiting)
			end
		end)
		parked = true
		coroutine.yield()
		parked = false
		pcall(task.cancel, timer) -- 이미 끝났어도 오류 없이 무시한다
	end
	return resultOk, resultText
end

----------------------------------------------------------------------
-- 클랜 작업(만들기 · 가입 · 탈퇴 · 삭제 · 채널): 인자 검증 → 로드 → Busy → 쿨다운 → ClanOps → 결과 적용
----------------------------------------------------------------------

local function isFaction(value: any): boolean
	return type(value) == "string" and Validate.inSet(value, factionSet)
end

-- 클라이언트가 보낸 이름 문자열: 문자열이고 MaxInputBytes 바이트 이하(그 안의 검증은 ClanName 이 한다)
local function isInputName(value: any): boolean
	return type(value) == "string" and #value <= cfg.MaxInputBytes
end

local function makeContext(state: PlayerState, faction: string): ClanOps.Context
	local player = state.Player
	return {
		UserId = state.UserId,
		Faction = faction,
		GetPointer = function(): string?
			return readPointer(player, faction)
		end,
		SetPointer = function(expected: string?, new: string?): boolean
			local ok, _changed, success = dataService.mutate(
				player,
				function(profile: ProfileSchema.Profile): (boolean, boolean)
					local setOk, changed = ProfileSchema.setClanId(profile, faction, expected, new)
					return changed, setOk
				end,
				{ Reason = "Clan", Priority = true, Transactional = true }
			)
			return ok == true and success == true
		end,
	}
end

-- 작업이 끝난 뒤: 슬롯 동기화 → 변경(캐시·발행) → Busy 해제 → 검증 → 활성 재계산 → 상태 dirty.
-- result 가 nil 이면(작업 중 오류) 슬롯만 프로필에 다시 맞춘다.
local function finishOperation(state: PlayerState, faction: string, result: ClanOps.Result?)
	if not state.Removed then
		reloadSlot(state, faction)
	end
	if result ~= nil then
		for _, change in result.Changes do
			noteLocalChange(change.ClanId, change.Record, change.Kind, true)
		end
		if #result.Changes == 0 and result.Ok and result.ClanId ~= nil and result.Record ~= nil then
			-- 쓰기 없이 성공(이미 멤버 등): 방금 읽은 레코드로 캐시만 맞춘다(낡은 GetAsync 캐시가 포인터를 잘못 지우지 않게)
			noteLocalChange(result.ClanId, result.Record, "Joined", false)
		end
	end
	state.Busy = false
	if not state.Removed then
		verifyPlayer(state) -- Busy 때문에 건너뛴 검증을 지금 한다
		recomputeActive(state)
		markDirty(state)
	end
end

local function perform(
	player: Player,
	faction: string,
	isCreate: boolean,
	run: (activeOps: ClanOps.Ops, ctx: ClanOps.Context) -> ClanOps.Result
): (boolean, string)
	local activeOps = ops
	if activeOps == nil then
		return false, Code.NotLoaded
	end
	local state = ensureLoaded(player)
	if state == nil then
		return false, Code.NotLoaded
	end
	if state.Busy then
		return false, Code.Busy
	end
	if isCreate then
		local now = serverNow()
		local last = lastCreateAt[state.UserId]
		if last ~= nil and now - last < cfg.CreateCooldown then
			return false, Code.Cooldown
		end
		lastCreateAt[state.UserId] = now -- 검증을 통과한 직후부터 센다(실패한 시도도 센다)
	end

	state.Busy = true
	local ok, result = pcall(run, activeOps, makeContext(state, faction))
	if not ok then
		Log.error("Clan", "%s 클랜 작업 중 예기치 않은 오류: %s", state.Name, tostring(result))
		finishOperation(state, faction, nil)
		return false, Code.StoreError
	end
	finishOperation(state, faction, result)
	if result.Ok then
		Log.info("Clan", "%s 클랜 작업 성공(%s %s)", state.Name, faction, tostring(result.Outcome))
	else
		Log.debug("Clan", "%s 클랜 작업 거절(%s %s)", state.Name, faction, result.Code)
	end
	return result.Ok, result.Code
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

-- 두 플레이어의 활성 클랜 ID 가 같고 nil 이 아니다. 메모리만 조회(O(1), yield 없음). RelationService 가 데미지 판정 중에 부른다.
function ClanService.areSameClan(a: Player, b: Player): boolean
	local stateA = players[a]
	local stateB = players[b]
	if stateA == nil or stateB == nil then
		return false
	end
	local activeA = stateA.Active
	return activeA ~= nil and activeA == stateB.Active
end

function ClanService.getActiveClanId(player: Player): string?
	local state = players[player]
	if state == nil then
		return nil
	end
	return state.Active
end

-- 검증된 슬롯만(미검증·없음은 nil)
function ClanService.getClanId(player: Player, faction: string): string?
	local state = players[player]
	if state == nil then
		return nil
	end
	local slot = state.Slots[faction]
	if slot ~= nil and slot.Verified then
		return slot.ClanId
	end
	return nil
end

-- 캐시된 클랜 요약의 복사본(읽기 전용). 접속자가 속하지 않은 클랜·삭제된 클랜은 nil.
function ClanService.getClanInfo(clanId: string): ClanRules.Summary?
	local entry = ClanSync.get(sync, clanId)
	if entry == nil or entry.Status ~= "Live" or entry.Summary == nil then
		return nil
	end
	return TableUtil.deepCopy(entry.Summary)
end

-- 채널 목록(생성 순). 없으면 {}.
function ClanService.getChannels(clanId: string): { { Id: string, Name: string, CreatedBy: number } }
	local entry = ClanSync.get(sync, clanId)
	if entry == nil or entry.Status ~= "Live" or entry.Summary == nil then
		return {}
	end
	return TableUtil.deepCopy(entry.Summary.Channels)
end

-- 이 서버에서 그 클랜을 (검증된) 슬롯으로 가진 접속자. activeOnly 면 현재 진영이 그 클랜의 진영인 사람(= 활성 클랜이 그 클랜인 사람)만.
function ClanService.getOnlineMembers(clanId: string, activeOnly: boolean?): { Player }
	local result: { Player } = {}
	for _, player in Players:GetPlayers() do
		local state = players[player]
		if state ~= nil and not state.Removed then
			if activeOnly == true then
				if state.Active == clanId then
					table.insert(result, player)
				end
			else
				for _, slot in state.Slots do
					if slot.Verified and slot.ClanId == clanId then
						table.insert(result, player)
						break
					end
				end
			end
		end
	end
	return result
end

-- 모든 작업은 (boolean, code: string) 을 돌려주고 yield 할 수 있다. 리모트 핸들러가 부르는 같은 경로다.
function ClanService.create(player: Player, faction: any, name: any): (boolean, string)
	if not isFaction(faction) or not isInputName(name) then
		return false, Code.Invalid
	end
	return perform(player, faction, true, function(activeOps, ctx)
		return activeOps.create(ctx, name)
	end)
end

function ClanService.join(player: Player, faction: any, clanId: any): (boolean, string)
	if not isFaction(faction) or not ClanName.isClanId(cfg, clanId) then
		return false, Code.Invalid
	end
	return perform(player, faction, false, function(activeOps, ctx)
		return activeOps.join(ctx, clanId)
	end)
end

function ClanService.joinByName(player: Player, faction: any, name: any): (boolean, string)
	if not isFaction(faction) or not isInputName(name) then
		return false, Code.Invalid
	end
	return perform(player, faction, false, function(activeOps, ctx)
		return activeOps.joinByName(ctx, name)
	end)
end

function ClanService.leave(player: Player, faction: any): (boolean, string)
	if not isFaction(faction) then
		return false, Code.Invalid
	end
	return perform(player, faction, false, function(activeOps, ctx)
		return activeOps.leave(ctx)
	end)
end

function ClanService.delete(player: Player, faction: any): (boolean, string)
	if not isFaction(faction) then
		return false, Code.Invalid
	end
	return perform(player, faction, false, function(activeOps, ctx)
		return activeOps.delete(ctx)
	end)
end

function ClanService.addChannel(player: Player, faction: any, name: any): (boolean, string)
	if not isFaction(faction) or not isInputName(name) then
		return false, Code.Invalid
	end
	return perform(player, faction, false, function(activeOps, ctx)
		return activeOps.addChannel(ctx, name)
	end)
end

function ClanService.removeChannel(player: Player, faction: any, channelId: any): (boolean, string)
	if not isFaction(faction) or not ClanName.isChannelId(cfg, channelId) then
		return false, Code.Invalid
	end
	return perform(player, faction, false, function(activeOps, ctx)
		return activeOps.removeChannel(ctx, channelId)
	end)
end

----------------------------------------------------------------------
-- 클라이언트 상태(본인에게만)
----------------------------------------------------------------------

-- 이 서버에서 그 클랜을 (검증된) 슬롯으로 가진 접속자 수(클랜 ID → 수). 목록의 OnlineCount 에 쓴다.
local function onlineCounts(): { [string]: number }
	local counts: { [string]: number } = {}
	for _, state in players do
		if not state.Removed then
			for _, slot in state.Slots do
				if slot.Verified then
					counts[slot.ClanId] = (counts[slot.ClanId] or 0) + 1
				end
			end
		end
	end
	return counts
end

-- 본인의 상태를 만든다(Seq 를 하나 올린다). GetState 응답도 포함해서 클라이언트가 더 큰 Seq 만 채택하게 한다.
local function buildState(state: PlayerState): ClanSync.ClientState
	state.StateSeq += 1
	state.StateDirty = false
	dirtyStates[state] = nil
	return ClanSync.buildClientState(cfg, {
		Seq = state.StateSeq,
		UserId = state.UserId,
		Factions = factionList,
		Slots = state.Slots,
		State = sync,
		OnlineCounts = onlineCounts(),
	})
end

-- Clan.GetState (RemoteFunction, C→S). 호출한 본인의 상태, 프로필이 로드되기 전이면 nil. 인자는 무시한다(레이트 리밋·pcall 은 Net 이 이미 처리했다).
local function handleGetState(player: Player): ClanSync.ClientState?
	local state = ensureLoaded(player)
	if state == nil then
		return nil
	end
	return buildState(state)
end

-- Clan.StateChanged 로 dirty 인 플레이어에게 보낸다: 플레이어마다 직전 전송 이후 ClientSyncInterval 이 지났을 때만(조용했다면 첫 변경은 바로).
local function flushClientStates(now: number)
	if next(dirtyStates) == nil then
		return
	end
	local interval: number = cfg.ClientSyncInterval
	local snapshot: { PlayerState } = {}
	for state in dirtyStates do
		table.insert(snapshot, state)
	end
	for _, state in snapshot do
		if state.Removed or not isPresent(state.Player) or not state.SlotsLoaded then
			dirtyStates[state] = nil
			state.StateDirty = false
		elseif now - state.LastSentAt >= interval then
			local payload = buildState(state)
			state.LastSentAt = now
			local ok, err = pcall(Net.fireClient, Names.Remote.ClanStateChanged, state.Player, payload)
			if not ok then
				Log.warn("Clan", "%s 에게 클랜 상태 전송 실패: %s", state.Name, tostring(err))
			end
		end
	end
end

----------------------------------------------------------------------
-- 이벤트: 프로필 · 진영 · 이탈 · Heartbeat
----------------------------------------------------------------------

local function onProfileLoaded(player: Player)
	ensureLoaded(player)
end

local function onFactionChanged(player: Player, _newFaction: string?, _oldFaction: string?, _reason: string?)
	local state = players[player]
	if state == nil then
		return -- 아직 프로필이 없다: ProfileLoaded 가 그때의 진영으로 계산한다
	end
	recomputeActive(state)
	markDirty(state)
end

-- 정리(ProfileReleasing · PlayerRemoving 어느 쪽이 먼저 와도 한 번만): 관심 제거, 활성 클랜이 있었으면 ActiveClanChanged(nil), 상태 삭제.
-- 이 안에는 yield 가 없다(ProfileReleasing 핸들러는 첫 yield 전에 끝나야 한다).
local function cleanupPlayer(player: Player)
	local state = players[player]
	if state == nil then
		return
	end
	players[player] = nil
	dirtyStates[state] = nil
	state.Removed = true
	ClanSync.untrackUser(sync, state.UserId)
	local old = state.Active
	if old ~= nil then
		state.Active = nil
		state.ActiveName = nil
		player:SetAttribute(Names.Attr.ClanName, nil)
		player:SetAttribute(Names.Attr.ClanId, nil)
		ClanService.ActiveClanChanged:Fire(player, nil, old)
	end
end

local function onPlayerRemoving(player: Player)
	cleanupPlayer(player)
	-- 만들기 쿨다운 기록은 지나간 것만 정리한다(나갔다 들어와서 쿨다운을 피하지 못하게 남은 것은 둔다)
	local last = lastCreateAt[player.UserId]
	if last ~= nil and serverNow() - last >= cfg.CreateCooldown then
		lastCreateAt[player.UserId] = nil
	end
end

-- Heartbeat 한 곳: TickInterval 마다 (1) 재조회 (2) 발행, 그리고 매 프레임 (3) 본인 전송(플레이어별 ClientSyncInterval 로 합침).
local function onHeartbeat(deltaTime: number)
	local now = serverNow()
	tickElapsed += deltaTime
	if tickElapsed >= cfg.TickInterval then
		tickElapsed = 0
		if ops ~= nil then
			for _, clanId in ClanSync.due(cfg, sync, now) do
				task.spawn(refreshClan, clanId)
			end
			if messaging ~= nil then
				for _, payload in ClanSync.takePublishes(cfg, sync, now) do
					task.spawn(publishPayload, payload)
				end
			end
		end
	end
	flushClientStates(now)
end

----------------------------------------------------------------------
-- 리모트 핸들러(레이트 리밋·pcall 은 Net 이 처리한다. 호출 시점에 ClanService.* 를 찾아서 부른다)
----------------------------------------------------------------------

local function handleCreate(player: Player, faction: any, name: any): (boolean, string)
	return ClanService.create(player, faction, name)
end

local function handleJoin(player: Player, faction: any, clanId: any): (boolean, string)
	return ClanService.join(player, faction, clanId)
end

local function handleJoinByName(player: Player, faction: any, name: any): (boolean, string)
	return ClanService.joinByName(player, faction, name)
end

local function handleLeave(player: Player, faction: any): (boolean, string)
	return ClanService.leave(player, faction)
end

local function handleDelete(player: Player, faction: any): (boolean, string)
	return ClanService.delete(player, faction)
end

local function handleAddChannel(player: Player, faction: any, name: any): (boolean, string)
	return ClanService.addChannel(player, faction, name)
end

local function handleRemoveChannel(player: Player, faction: any, channelId: any): (boolean, string)
	return ClanService.removeChannel(player, faction, channelId)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

function ClanService.Init(ctx: Context)
	local data = ctx.Services.DataService
	local factions = ctx.Services.FactionService
	local relation = ctx.Services.RelationService
	assert(
		data ~= nil
			and type(data.mutate) == "function"
			and type(data.query) == "function"
			and type(data.openStore) == "function"
			and data.ProfileLoaded ~= nil
			and data.ProfileReleasing ~= nil,
		"ClanService: DataService 가 필요하다(Priority 10 이 먼저 Init 되어야 한다)"
	)
	assert(
		factions ~= nil and type(factions.getFaction) == "function" and factions.FactionChanged ~= nil,
		"ClanService: FactionService 가 필요하다(Priority 20 이 먼저 Init 되어야 한다)"
	)
	assert(
		relation ~= nil and type(relation.setClanResolver) == "function",
		"ClanService: RelationService 가 필요하다(Priority 25 가 먼저 Init 되어야 한다)"
	)
	dataService = data
	factionService = factions

	-- 설정 점검(키 길이가 Roblox 한도를 넘으면 모든 클랜 저장·발행이 실패하므로 시작할 때 크게 알린다)
	assert(
		#cfg.MessagingTopic >= 1 and #cfg.MessagingTopic <= cfg.TopicMaxLength,
		"Config.Clan: MessagingTopic 길이가 1~TopicMaxLength 를 벗어난다"
	)
	assert(
		#cfg.RecordKeyPrefix + cfg.GuidLength <= cfg.MaxKeyLength,
		"Config.Clan: 클랜 ID(RecordKeyPrefix + GUID)가 MaxKeyLength 를 넘는다"
	)
	assert(
		#cfg.StoreName + #cfg.StudioStoreSuffix <= cfg.MaxKeyLength,
		"Config.Clan: 저장소 이름(StoreName + StudioStoreSuffix)이 MaxKeyLength 를 넘는다"
	)
	assert(cfg.ClaimGrace > cfg.OpDeadline, "Config.Clan: ClaimGrace 는 OpDeadline 보다 길어야 한다")

	-- 클라이언트가 WaitForChild 로 기다리는 이벤트는 첫 전송 전에 미리 만들어 둔다(없으면 ClanController 가 첫 변경까지 멈춘다)
	Net.event(Names.Remote.ClanStateChanged)
	Net.onServerInvoke(Names.Remote.ClanGetState, handleGetState)
	Net.onServerInvoke(Names.Remote.ClanCreate, handleCreate)
	Net.onServerInvoke(Names.Remote.ClanJoin, handleJoin)
	Net.onServerInvoke(Names.Remote.ClanJoinByName, handleJoinByName)
	Net.onServerInvoke(Names.Remote.ClanLeave, handleLeave)
	Net.onServerInvoke(Names.Remote.ClanDelete, handleDelete)
	Net.onServerInvoke(Names.Remote.ClanAddChannel, handleAddChannel)
	Net.onServerInvoke(Names.Remote.ClanRemoveChannel, handleRemoveChannel)

	janitor:Cleanup()
	janitor:Add(data.ProfileLoaded:Connect(onProfileLoaded))
	janitor:Add(data.ProfileReleasing:Connect(cleanupPlayer))
	janitor:Add(factions.FactionChanged:Connect(onFactionChanged))
	janitor:Add(Players.PlayerRemoving:Connect(onPlayerRemoving))
	janitor:Add(RunService.Heartbeat:Connect(onHeartbeat))

	-- 같은 클랜 판정을 피아 판정에 주입한다(오류는 "같은 클랜 아님", D-017)
	relation.setClanResolver(ClanService.areSameClan)
end

function ClanService.Start(_ctx: Context)
	local adapter, mode = dataService.openStore(cfg.StoreName, cfg.StudioStoreSuffix) -- yield: 저장소 준비(Studio 프로브)를 기다린다
	local httpService = game:GetService("HttpService")
	local deps: ClanOps.Deps = {
		Config = cfg,
		Adapter = adapter,
		Rules = ClanRules,
		Name = ClanName,
		Now = os.time,
		Clock = os.clock,
		Sleep = function(seconds: number)
			task.wait(seconds)
		end,
		Random = function(): number
			return math.random()
		end,
		NewGuid = function(): string
			return httpService:GenerateGUID(false)
		end,
		Filter = filterText,
		ClassifyError = DataSession.classifyError,
		RetryDelay = function(kind: string, attempt: number, random: number): number
			return DataSession.retryDelay(Config.Data, kind, attempt, random)
		end,
		Log = function(level: string, message: string)
			if level == "Debug" then
				Log.debug("Clan", "%s", message)
			elseif level == "Info" then
				Log.info("Clan", "%s", message)
			elseif level == "Warn" then
				Log.warn("Clan", "%s", message)
			else
				Log.error("Clan", "%s", message)
			end
		end,
	}
	ops = ClanOps.new(deps)
	Log.info("Clan", "클랜 저장소 준비 완료(%s)", mode)

	-- MessagingService 구독(가속용): 실패해도 TTL 재조회로 동작한다(로그만)
	if Config.Debug.ClanDisableMessaging ~= true then
		local gotService, serviceOrError = pcall(function()
			return game:GetService("MessagingService")
		end)
		if gotService then
			local subscribed, subscribeError = pcall(function()
				serviceOrError:SubscribeAsync(cfg.MessagingTopic, onMessage)
			end)
			if subscribed then
				messaging = serviceOrError
			else
				messaging = serviceOrError -- 발행은 시도해 본다(구독만 실패했을 수 있다)
				Log.warn(
					"Clan",
					"MessagingService 구독 실패(TTL 재조회로만 동작한다): %s",
					tostring(subscribeError)
				)
			end
		else
			Log.warn(
				"Clan",
				"MessagingService 를 얻지 못했다(TTL 재조회로만 동작한다): %s",
				tostring(serviceOrError)
			)
		end
	else
		Log.info("Clan", "Debug.ClanDisableMessaging: 메시징 없이 TTL 재조회로만 동작한다")
	end

	-- Init 과 Start 사이에(또는 저장소를 여는 동안) 이미 불러온 플레이어의 슬롯을 읽는다
	for _, player in Players:GetPlayers() do
		ensureLoaded(player)
	end
end

return ClanService
