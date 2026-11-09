--!strict
-- [순수] 클랜 작업의 순서·보상(롤백)·재시도 규칙. 계약: docs/stages/stage-2b.md §3.3 (D-046, D-047).
-- 저장소 어댑터·시계·sleep·난수·GUID·텍스트 필터·포인터 읽기/쓰기를 전부 인자(Deps, Context)로 받는다 → Roblox 없이 FakeDataStore 두 서버로 경쟁·유실 시나리오를 시험한다.
-- require 금지(ClanRules·ClanName 은 아래 ClanOps.new 가 deps.Rules / deps.Name 으로 주입받는다 — 서비스가 require 해서 넘긴다).
-- 이 모듈의 함수는 어댑터·필터를 부르므로 yield 한다(순수하지만 "대기 가능"). 호출자(ClanService)가 플레이어별로 직렬화한다(진행 중이면 Busy).
--
-- ■ 두 저장소(DataStore 의 클랜 레코드·이름 선점, 프로필의 포인터) 사이에는 원자성이 없다 → 자가 치유로 설계한다(D-046).
--   · 소속의 권위 = 클랜 레코드의 Members. 프로필 ClanIds[진영] 는 "검증되는 포인터"다(ClanSync.reconcilePointer 가 지운다).
--   · 가입 = 포인터 먼저(프로필 메모리, 호출자가 우선 저장) → 레코드에 멤버 추가 → 실패하면 포인터 되돌림. 서버가 중간에 죽으면 "레코드에 없는 포인터"가 남고 다음 검증이 지운다.
--   · 탈퇴 = 레코드에서 멤버 제거(권위) → 포인터 지움. 중간에 죽으면 "멤버 목록엔 없는데 포인터가 있음" → 검증이 지운다.
--   · 생성 = 필터 → 이름 선점 → 레코드 생성 → 선점 확인 → 포인터 설정. 어느 단계든 실패하면 역순으로 되돌린다(되돌리기도 실패하면 로그만 — 낡은 선점 인계가 치유).
--
-- ■ 공통: 모든 변경은 adapter.update(key, 변환 함수, userIds) 하나로 한다(변환 함수 = ClanRules.* 에 인자를 묶은 클로저, 마지막 호출의 decision 을 지역 변수에 저장).
--   adapter.update 가 (false, 오류)면 deps.ClassifyError(err): "Throttle"/"Transient" → deps.RetryDelay 만큼 deps.Sleep 하고 재시도(최대 cfg.OpMaxRetries 회, 전체 cfg.OpDeadline 초 안에서),
--   "ApiDisabled"/"Fatal"/재시도 소진/시간 초과 → Code.StoreError. 응답 유실(쓰기는 반영됐는데 오류)에 대비해 모든 규칙이 멱등이다(ClanRules 머리말).
--   userIds(UserIds 메타데이터): 클랜 레코드·이름 선점 레코드에는 "클랜장(레코드의 현재 OwnerUserId)" 한 명만 새로 붙인다(만들 때 만든 사람, 탈퇴로 이양되면 새 클랜장 — 이양 때는
--   변환 함수가 userIds 표를 채워 어댑터가 합치게 한다). 이미 붙은 전 클랜장은 어댑터가 보존한다(떠난 사람의 기록도 삭제 요청 대상이다). 공식 문서는 UserIds 개수 한도 숫자를 밝히지 않고(초과 시 오류 512)
--   기존 UserIds 는 어댑터가 합쳐서 보존하므로(DataStoreAdapter.wrap) 멤버 전원을 붙이지 않는다 — 알려진 한계(삭제 요청 때 일반 멤버의 레코드 조각은 UserIds 로 찾지 못함).
--
-- ■ 신선한 읽기: adapter.update(key, function(current) captured = current; return nil end, {}) — 쓰지 않는 UpdateAsync 로 GetAsync 4초 캐시를 피한다(이름 선점 확인·이름으로 가입·낡은 선점 판정).
--   재조회(캐시 갱신)는 비용이 낮은 adapter.get 을 쓴다(fetch(clanId, false)). get 은 4초 캐시라 방금 쓴 값보다 낡을 수 있다(ClanSync 가 Rev 로 재시도).
--
-- ■ create(ctx, rawName) 순서
--   0. 시작 시각 기록(deadline = clock() + cfg.OpDeadline). ctx.GetPointer() ~= nil → AlreadyInClan.
--   1. Name.validate(cfg, rawName, "Clan") 실패 코드 그대로(NameEmpty/TooShort/TooLong/BadChar/Invalid).
--   2. deps.Filter(cleaned, ctx.UserId) 를 **한 번만** 부른다(재시도·되돌리기에서 다시 부르지 않는다). (false, _) 이거나 돌려준 문자열 ≠ cleaned → NameFiltered(fail closed).
--   3. clanId = Name.newClanId(cfg, deps.NewGuid()), nameKey = Name.key(cleaned), claimKey = Name.claimKey(cfg, faction, nameKey).
--   4. 선점: update(claimKey, claimName). 판정 Ok → 다음 / NameUnavailable → 그대로 반환 / NameTaken →
--        holder = decision.HolderClanId 의 레코드를 신선하게 읽어 holderState(Live·Deleted·Missing·Unknown) 결정 → ClanRules.isStaleClaim(holderState, claimedAt, now, cfg.ClaimGrace) 이면
--        claimName 을 TakeoverFrom = holder 로 다시(한 번) 시도, 아니면 NameTaken. 인계 시도가 또 NameTaken 이면(그사이 다른 클랜이 선점) NameTaken(가로채지 않는다).
--   5. 레코드 생성: update(clanId, ClanRules.create, { ctx.UserId }). 실패 → 선점 조건부 반납(releaseName)하고 그 코드 반환.
--   6. 선점 확인: claimKey 를 신선하게 읽어 Claim.ClanId == clanId 이고 Released 가 아님을 확인(ClaimGrace 보다 오래 걸려 낡은 선점으로 인계됐다면 NameTaken).
--      아니면(또는 읽기 실패) 레코드를 delete 규칙으로 삭제(되돌리기)하고 NameTaken/StoreError 반환.
--   7. 포인터: ctx.SetPointer(nil, clanId) → false(프로필 미로드·이탈·이미 채워짐)면 레코드 삭제 + 선점 반납으로 되돌리고 NotLoaded.
--   8. 성공: { Ok = true, Code = "Ok", ClanId, Record, Changes = { {ClanId, Record, Kind = "Created"} } }.
--
-- ■ join(ctx, clanId): ctx.GetPointer() ~= nil → AlreadyInClan. ctx.SetPointer(nil, clanId) false → NotLoaded.
--   update(clanId, join{UserId, Faction = ctx.Faction}). 판정 Ok(Already 포함) → 성공. 거부(NotFound/WrongFaction/Full/…) → ctx.SetPointer(clanId, nil) 로 되돌리고 그 코드.
--   StoreError(응답 유실로 이미 멤버가 됐을 수 있음) → 보상으로 leave 규칙을 한 번 더 시도(실패하면 로그만 — 유령 멤버는 알려진 한계) 후 포인터를 되돌리고 StoreError.
-- ■ joinByName(ctx, rawName): validate → Name.key → claimKey 를 신선하게 읽어 Claim.ClanId(없거나 Released 면 NotFound) → join(ctx, 그 ID).
-- ■ leave(ctx): clanId = ctx.GetPointer() 없으면 NotInClan. update(clanId, leave). StoreError → 포인터 유지하고 StoreError(다시 시도하면 된다).
--   그 외 성공(Outcome Left/Transferred/Deleted/NotMember) → ctx.SetPointer(clanId, nil). Outcome Deleted 이면 선점을 조건부 반납(실패해도 로그만).
-- ■ delete(ctx): 포인터 없으면 NotInClan. update(clanId, delete). NotOwner → 그대로. NotFound → 포인터를 지우고(낡은 포인터) NotFound. Ok → 선점 조건부 반납 + 포인터 지움.
-- ■ addChannel(ctx, rawName) / removeChannel(ctx, channelId): 포인터 없으면 NotInClan. addChannel 은 Name.validate(..., "Channel") + deps.Filter 한 번(같은 규칙) 뒤 update(clanId, addChannel).
--   레코드 쪽 거부 코드 그대로(NotOwner/Unsupported/ChannelsFull/ChannelNameTaken/NotMember/NotFound). NotFound·NotMember 는 포인터가 낡은 것이므로 지운다.
-- ■ fetch(clanId, fresh): (status, record?) — status "Live" | "Deleted" | "Missing" | "Error". fresh = true 면 신선한 읽기, false 면 adapter.get.
--
-- ■ 남용 방지(저장소·필터 예산을 거절될 작업에 쓰지 않는다 — DataStore 요청 예산은 프로필 저장과 공유한다, D-048):
--   1) 메모리 사전 점검: 저장소·TextService 를 부르기 **전에** 메모리만으로 알 수 있는 거절을 낸다. 최종 판정은 레코드 규칙이 그대로 한다(사전 점검은 거절만 앞당기고 허가는 하지 않는다).
--        · addChannel/removeChannel: cfg.RadioFactions[ctx.Faction] 아니면 Unsupported(클랜의 진영 = 슬롯의 진영, 가입 규칙이 보장).
--        · ctx.Peek(clanId)(서비스 캐시의 살아 있는 요약, 없으면 nil = 점검 생략)가 있으면: delete/addChannel/removeChannel 은 클랜장이 아닌 것(ChannelManageOwnerOnly 면 채널도)·멤버가 아닌 것을
--          NotOwner/NotMember 로, join 은 진영이 다른 것을 WrongFaction 으로. (캐시가 잠깐 낡아도 거절만 늦거나 빠르다 — 쓰기는 항상 레코드 규칙이 막는다. 낡은 포인터 지우기는 검증(ClanSync)이 한다.)
--        · addChannel 은 이 점검을 통과한 뒤에만 필터를 부른다.
--   2) 플레이어별 토큰 버킷(cfg.StoreOpBurst 개, cfg.StoreOpRefill 초에 1개 충전): 사전 점검을 통과해 저장소를 부르게 될 join/joinByName/leave/delete/addChannel/removeChannel 이 1개씩 쓴다
--      (만들기는 서비스의 CreateCooldown). 비면 Code.Cooldown. 서로 다른 리모트를 번갈아 보내도 한 명이 보낼 수 있는 저장소 작업 총량이 제한된다. 서버 메모리, 가득 찬 버킷은 지운다.

local ClanOps = {}

export type Adapter = {
	update: (key: string, transform: (current: any?) -> any?, userIds: { number }) -> (boolean, any),
	get: (key: string) -> (boolean, any),
}

export type Deps = {
	Config: any, -- Config.Clan
	Adapter: Adapter,
	Rules: any, -- Logic/ClanRules
	Name: any, -- Logic/ClanName
	Now: () -> number, -- epoch 초
	Clock: () -> number, -- 단조 시계(초, os.clock) — 작업 제한 시간용
	Sleep: (seconds: number) -> (),
	Random: () -> number, -- [0,1)
	NewGuid: () -> string, -- 중괄호 없는 GUID
	Filter: (text: string, userId: number) -> (boolean, string?), -- (성공 여부, 필터 통과 문자열). 호출·반환 실패·시간 초과는 (false, nil)
	ClassifyError: (err: any) -> string, -- DataSession.classifyError
	RetryDelay: (kind: string, attempt: number, random: number) -> number, -- 서비스가 Config.Data 를 묶어 만든 DataSession.retryDelay
	Log: ((level: string, message: string) -> ())?, -- "Debug" | "Info" | "Warn" | "Error"
}

-- 플레이어·진영 하나에 대한 작업 문맥(서비스가 만든다)
export type Context = {
	UserId: number,
	Faction: string, -- 서비스가 Names.Faction 3값 중 하나임을 이미 검증했다
	GetPointer: () -> string?, -- 프로필 ClanIds[Faction]
	SetPointer: (expected: string?, new: string?) -> boolean, -- 비교 후 교체(DataService.mutate 안에서 ProfileSchema.setClanId). false = 프로필 미로드·이탈·기대값 불일치
	Peek: ((clanId: string) -> PeekSummary?)?, -- 서비스 캐시의 살아 있는 클랜 요약(메모리만, yield 없음). nil 이면 사전 점검을 건너뛴다(없는·삭제된·모르는 클랜도 nil)
}

-- 사전 점검에 쓰는 요약(ClanRules.Summary 의 일부)
export type PeekSummary = {
	Faction: string,
	OwnerUserId: number,
	Members: { [string]: boolean }, -- 문자열 UserId → true
}

export type Change = { ClanId: string, Record: any?, Kind: string } -- Kind: "Created" | "Joined" | "Left" | "Deleted" | "Channels" | "Owner"

export type Result = {
	Ok: boolean,
	Code: string, -- ClanRules.Code
	ClanId: string?,
	Record: any?, -- 성공 후의 레코드(ClanRules.Record, 삭제됐으면 삭제 표시 레코드)
	Outcome: string?,
	ChannelId: string?,
	Changes: { Change }, -- 서비스가 캐시를 즉시 갱신하고 메시지로 발행할 변경(비어 있을 수 있다)
}

export type Ops = {
	create: (ctx: Context, rawName: any) -> Result,
	join: (ctx: Context, clanId: string) -> Result,
	joinByName: (ctx: Context, rawName: any) -> Result,
	leave: (ctx: Context) -> Result,
	delete: (ctx: Context) -> Result,
	addChannel: (ctx: Context, rawName: any) -> Result,
	removeChannel: (ctx: Context, channelId: string) -> Result,
	fetch: (clanId: string, fresh: boolean) -> (string, any?),
}

-- 저장소 호출 한 번의 결과(update 가 만든다)
type Run = {
	Ok: boolean, -- false = 저장소 오류·시간 초과(StoreError)
	Decision: any?, -- 변환 함수의 마지막 호출이 남긴 판정(ClanRules.Decision)
	Value: any?, -- 변환 함수의 마지막 호출이 돌려준 새 값(쓰지 않았으면 nil)
	Current: any?, -- 변환 함수의 마지막 호출이 본 현재 값
	Retried: boolean, -- 오류 뒤 다시 시도했다(앞 시도가 실제로는 써졌을 수 있다 — 응답 유실)
}

-- 작업 하나(한 번의 create/join/…)의 제한 시각
type Op = { Deadline: number }

function ClanOps.new(deps: Deps): Ops
	local cfg = deps.Config
	local adapter = deps.Adapter
	local Rules = deps.Rules
	local Name = deps.Name
	local Code = Rules.Code

	local function log(level: string, message: string)
		local logger = deps.Log
		if logger ~= nil then
			logger(level, message)
		end
	end

	local function newOp(): Op
		return { Deadline = deps.Clock() + cfg.OpDeadline }
	end

	-- 규칙 함수(ClanRules.*)를 UpdateAsync 변환 함수로 돌린다. 오류 분류·재시도·전체 시간 제한을 여기서 한 번에 처리한다.
	--   rule(current) → (newValue?, decision). 변환 함수 안에서는 yield 하지 않는다(규칙·Now 만 부른다).
	--   rollback = true 면 시작 전 시간 검사를 건너뛴다(되돌리기는 시간이 다 됐어도 첫 시도는 한다. 재시도는 여전히 제한 시간 안에서만).
	local function update(
		op: Op,
		key: string,
		rule: (current: any) -> (any?, any),
		userIds: { number },
		rollback: boolean?
	): Run
		local run: Run = { Ok = false, Retried = false }
		if rollback ~= true and deps.Clock() >= op.Deadline then
			log("Warn", "클랜 작업 제한 시간 초과: " .. key)
			return run
		end
		local retries = 0
		while true do
			local lastDecision: any = nil
			local lastValue: any = nil
			local lastCurrent: any = nil
			local function transform(current: any): any?
				local newValue, decision = rule(current)
				lastDecision, lastValue, lastCurrent = decision, newValue, current
				return newValue
			end
			local called, ok, err = pcall(adapter.update, key, transform, userIds)
			local success = called and ok == true
			local failure: any = if called then err else ok
			if success and lastDecision ~= nil then
				run.Ok = true
				run.Decision, run.Value, run.Current = lastDecision, lastValue, lastCurrent
				return run
			end
			if success then
				failure = "변환 함수가 불리지 않았다" -- 어댑터가 성공이라면서 변환 함수를 한 번도 안 부른 경우(이상 — 일시 오류로 취급)
			end
			local kind = deps.ClassifyError(failure)
			if kind == "ApiDisabled" or kind == "Fatal" then
				log("Warn", "클랜 저장소 오류(" .. kind .. ") " .. key .. ": " .. tostring(failure))
				return run
			end
			retries += 1
			if retries > cfg.OpMaxRetries then
				log("Warn", "클랜 저장소 재시도 소진 " .. key .. ": " .. tostring(failure))
				return run
			end
			local delay = deps.RetryDelay(kind, retries, deps.Random())
			if deps.Clock() + delay > op.Deadline then
				log(
					"Warn",
					"클랜 작업 제한 시간 초과(재시도 대기 전) " .. key .. ": " .. tostring(failure)
				)
				return run
			end
			run.Retried = true
			deps.Sleep(delay)
		end
	end

	-- 플레이어별 저장소 작업 토큰 버킷(서버 메모리). cfg.StoreOpBurst 가 없으면 제한 없음.
	local buckets: { [number]: { Tokens: number, At: number } } = {}

	-- 토큰 하나를 쓴다. 없으면 false(Cooldown). 가득 찬(= 없는 것과 같은) 버킷은 지워 표가 커지지 않게 한다.
	local function takeStoreToken(userId: number): boolean
		local burst = cfg.StoreOpBurst
		local refill = cfg.StoreOpRefill
		if type(burst) ~= "number" or type(refill) ~= "number" or refill <= 0 then
			return true
		end
		local now = deps.Clock()
		for id, bucket in buckets do
			if bucket.Tokens + (now - bucket.At) / refill >= burst then
				buckets[id] = nil
			end
		end
		local bucket = buckets[userId]
		if bucket == nil then
			bucket = { Tokens = burst, At = now }
		else
			bucket.Tokens = math.min(burst, bucket.Tokens + (now - bucket.At) / refill)
			bucket.At = now
		end
		buckets[userId] = bucket
		if bucket.Tokens < 1 then
			return false
		end
		bucket.Tokens -= 1
		return true
	end

	-- 캐시된 요약(없으면 nil). 서비스의 오류는 점검 생략으로 취급한다.
	local function peek(ctx: Context, clanId: string): PeekSummary?
		local peeker = ctx.Peek
		if peeker == nil then
			return nil
		end
		local ok, summary = pcall(peeker, clanId)
		if not ok or type(summary) ~= "table" then
			return nil
		end
		return summary
	end

	-- 클랜장만 하는 작업(삭제)의 메모리 사전 점검. 거절 코드 또는 nil(통과 — 최종 판정은 레코드 규칙).
	local function precheckOwner(ctx: Context, clanId: string): string?
		local summary = peek(ctx, clanId)
		if summary ~= nil and summary.OwnerUserId ~= ctx.UserId then
			return Code.NotOwner
		end
		return nil
	end

	-- 채널 변경의 메모리 사전 점검(레코드 규칙 checkChannelAccess 와 같은 순서: Unsupported → NotMember → NotOwner)
	local function precheckChannel(ctx: Context, clanId: string): string?
		if cfg.RadioFactions[ctx.Faction] ~= true then
			return Code.Unsupported
		end
		local summary = peek(ctx, clanId)
		if summary == nil then
			return nil
		end
		if summary.Members[tostring(ctx.UserId)] ~= true then
			return Code.NotMember
		end
		if cfg.ChannelManageOwnerOnly and summary.OwnerUserId ~= ctx.UserId then
			return Code.NotOwner
		end
		return nil
	end

	-- 신선한 읽기(쓰지 않는 UpdateAsync). 반환: (성공 여부, 값)
	local function freshRead(op: Op, key: string, rollback: boolean?): (boolean, any)
		local run = update(op, key, function(_current)
			return nil, { Ok = true, Code = Code.Ok, Changed = false }
		end, {}, rollback)
		if not run.Ok then
			return false, nil
		end
		return true, run.Current
	end

	local function fail(code: string, changes: { Change }?): Result
		return { Ok = false, Code = code, Changes = changes or {} }
	end

	-- 서비스가 캐시에 즉시 반영할 변경. 쓰지 않았으면 없다 — 단, 앞 시도가 써졌을 수 있는 재시도(응답 유실)는 지금 레코드를 알린다.
	local function changesOf(kind: string, clanId: string, run: Run): { Change }
		local record = run.Value
		if record == nil and run.Retried then
			record = run.Current
		end
		if record == nil then
			return {}
		end
		return { { ClanId = clanId, Record = record, Kind = kind } }
	end

	local function isDeletedRecord(record: any): boolean
		return type(record) == "table" and type(record.Clan) == "table" and record.Clan.Deleted == true
	end

	-- 탈퇴 결과 레코드의 종류: 삭제 표시면 "Deleted"
	local function removalKind(record: any): string
		if isDeletedRecord(record) then
			return "Deleted"
		end
		return "Left"
	end

	local function getPointer(ctx: Context): string?
		local ok, pointer = pcall(ctx.GetPointer)
		if not ok then
			log("Warn", "포인터 읽기 오류: " .. tostring(pointer))
			return nil
		end
		return pointer
	end

	local function setPointer(ctx: Context, expected: string?, new: string?): boolean
		local ok, changed = pcall(ctx.SetPointer, expected, new)
		if not ok then
			log("Warn", "포인터 쓰기 오류: " .. tostring(changed))
			return false
		end
		return changed == true
	end

	-- 필터는 작업당 한 번. 호출 실패·반환 실패·입력과 다른 결과는 모두 거절(fail closed)
	local function passesFilter(cleaned: string, userId: number): boolean
		local called, ok, filtered = pcall(deps.Filter, cleaned, userId)
		if not called or ok ~= true or filtered ~= cleaned then
			return false
		end
		return true
	end

	-- 이름 선점 조건부 반납(내 클랜의 선점일 때만). 실패는 로그만 — 낡은 선점 인계가 치유한다.
	local function releaseClaim(op: Op, faction: string, nameKey: string, clanId: string)
		local key = Name.claimKey(cfg, faction, nameKey)
		local run = update(op, key, function(current)
			return Rules.releaseName(cfg, current, { ClanId = clanId })
		end, {}, true)
		if not run.Ok then
			log("Warn", "이름 선점 반납 실패(낡은 선점 인계가 치유): " .. key)
		end
	end

	-- 방금 만든 레코드를 소유자 권한으로 삭제 표시한다(되돌리기). 실패는 로그만.
	local function rollbackRecord(op: Op, clanId: string, userId: number)
		local run = update(op, clanId, function(current)
			return Rules.delete(cfg, current, { UserId = userId, Now = deps.Now() })
		end, {}, true)
		if not run.Ok then
			log("Warn", "클랜 레코드 되돌리기 실패(낡은 선점 인계가 치유): " .. clanId)
		end
	end

	-- 선점한 클랜 레코드의 상태 → ClanRules.isStaleClaim 의 holderState
	local function holderStateOf(op: Op, holderClanId: string): string
		local ok, value = freshRead(op, Name.recordKey(cfg, holderClanId))
		if not ok then
			return "Unknown"
		end
		local live, reason = Rules.isLive(value)
		if live then
			return "Live"
		end
		if reason == "Deleted" then
			return "Deleted"
		end
		if reason == "Missing" then
			return "Missing"
		end
		return "Unknown" -- 손상·모르는 형식은 인계하지 않는다
	end

	----------------------------------------------------------------------
	-- 만들기
	----------------------------------------------------------------------
	local function create(ctx: Context, rawName: any): Result
		local op = newOp()
		if getPointer(ctx) ~= nil then
			return fail(Code.AlreadyInClan)
		end
		local valid, cleaned, nameCode = Name.validate(cfg, rawName, "Clan")
		if not valid or cleaned == nil then
			return fail(nameCode)
		end
		if not passesFilter(cleaned, ctx.UserId) then
			return fail(Code.NameFiltered)
		end

		local faction = ctx.Faction
		local userId = ctx.UserId
		local clanId = Name.newClanId(cfg, deps.NewGuid())
		local nameKey = Name.key(cleaned)
		local claimKey = Name.claimKey(cfg, faction, nameKey)

		local function claim(takeoverFrom: string?): Run
			return update(op, claimKey, function(current)
				return Rules.claimName(cfg, current, {
					ClanId = clanId,
					Faction = faction,
					NameKey = nameKey,
					ClaimedBy = userId,
					Now = deps.Now(),
					TakeoverFrom = takeoverFrom,
				})
			end, { userId })
		end

		-- 4. 이름 선점(낡은 선점이면 한 번 인계)
		local run = claim(nil)
		if not run.Ok then
			releaseClaim(op, faction, nameKey, clanId) -- 응답 유실로 선점이 써졌을 수 있다
			return fail(Code.StoreError)
		end
		local decision = run.Decision
		if not decision.Ok and decision.Code == Code.NameTaken then
			local holder = decision.HolderClanId
			if holder == nil or decision.HolderClaimedAt == nil then
				return fail(Code.NameTaken)
			end
			local state = holderStateOf(op, holder)
			if not Rules.isStaleClaim(state, decision.HolderClaimedAt, deps.Now(), cfg.ClaimGrace) then
				return fail(Code.NameTaken)
			end
			run = claim(holder)
			if not run.Ok then
				releaseClaim(op, faction, nameKey, clanId)
				return fail(Code.StoreError)
			end
			decision = run.Decision
		end
		if not decision.Ok then
			return fail(decision.Code) -- NameUnavailable(해시 충돌·손상) 또는 인계 중 다시 NameTaken
		end

		-- 5. 레코드 만들기
		local created = update(op, clanId, function(current)
			return Rules.create(cfg, current, {
				ClanId = clanId,
				Faction = faction,
				Name = cleaned,
				NameKey = nameKey,
				OwnerUserId = userId,
				Now = deps.Now(),
			})
		end, { userId })
		if not created.Ok then
			rollbackRecord(op, clanId, userId) -- 응답 유실로 써졌을 수 있다
			releaseClaim(op, faction, nameKey, clanId)
			return fail(Code.StoreError)
		end
		if not created.Decision.Ok then
			releaseClaim(op, faction, nameKey, clanId)
			return fail(created.Decision.Code)
		end
		local record = created.Value or created.Current

		-- 6. 선점 확인: 만드는 동안 낡은 선점으로 오해받아 인계됐다면 되돌린다
		local readOk, claimRecord = freshRead(op, claimKey, true) -- 이미 써진 뒤의 안전 확인이므로 제한 시간이 지났어도 첫 시도는 한다
		if not readOk then
			rollbackRecord(op, clanId, userId)
			releaseClaim(op, faction, nameKey, clanId)
			return fail(Code.StoreError)
		end
		local stillMine = type(claimRecord) == "table"
			and claimRecord.Released ~= true
			and type(claimRecord.Claim) == "table"
			and claimRecord.Claim.ClanId == clanId
		if not stillMine then
			rollbackRecord(op, clanId, userId)
			return fail(Code.NameTaken)
		end

		-- 7. 포인터
		if not setPointer(ctx, nil, clanId) then
			rollbackRecord(op, clanId, userId)
			releaseClaim(op, faction, nameKey, clanId)
			return fail(Code.NotLoaded)
		end

		return {
			Ok = true,
			Code = Code.Ok,
			ClanId = clanId,
			Record = record,
			Changes = { { ClanId = clanId, Record = record, Kind = "Created" } },
		}
	end

	----------------------------------------------------------------------
	-- 가입
	----------------------------------------------------------------------
	-- prepaid = true 면 호출자가 이미 토큰을 썼다(joinByName)
	local function joinWith(op: Op, ctx: Context, clanId: string, prepaid: boolean): Result
		if getPointer(ctx) ~= nil then
			return fail(Code.AlreadyInClan)
		end
		if not Name.isClanId(cfg, clanId) then
			return fail(Code.Invalid)
		end
		local summary = peek(ctx, clanId)
		if summary ~= nil and summary.Faction ~= ctx.Faction then
			return fail(Code.WrongFaction) -- 진영은 바뀌지 않는다: 저장소·포인터를 건드리지 않는다
		end
		if not prepaid and not takeStoreToken(ctx.UserId) then
			return fail(Code.Cooldown)
		end
		if not setPointer(ctx, nil, clanId) then
			return fail(Code.NotLoaded)
		end
		local key = Name.recordKey(cfg, clanId)
		local run = update(op, key, function(current)
			return Rules.join(cfg, current, { UserId = ctx.UserId, Faction = ctx.Faction, Now = deps.Now() })
		end, {})
		if not run.Ok then
			-- 응답 유실이면 이미 멤버가 됐을 수 있다 → 보상 탈퇴를 한 번 시도하고 포인터를 되돌린다
			local undo = update(op, key, function(current)
				return Rules.leave(cfg, current, { UserId = ctx.UserId, Now = deps.Now() })
			end, {}, true)
			local changes: { Change } = {}
			if undo.Ok then
				changes = changesOf(removalKind(undo.Value or undo.Current), clanId, undo)
			else
				log("Warn", "가입 보상 탈퇴 실패(유령 멤버 가능): " .. clanId)
			end
			setPointer(ctx, clanId, nil)
			return fail(Code.StoreError, changes)
		end
		local decision = run.Decision
		if not decision.Ok then
			setPointer(ctx, clanId, nil)
			return fail(decision.Code)
		end
		return {
			Ok = true,
			Code = Code.Ok,
			ClanId = clanId,
			Record = run.Value or run.Current,
			Outcome = decision.Outcome,
			Changes = changesOf("Joined", clanId, run),
		}
	end

	local function join(ctx: Context, clanId: string): Result
		return joinWith(newOp(), ctx, clanId, false)
	end

	local function joinByName(ctx: Context, rawName: any): Result
		local op = newOp()
		if getPointer(ctx) ~= nil then
			return fail(Code.AlreadyInClan)
		end
		local valid, cleaned, nameCode = Name.validate(cfg, rawName, "Clan")
		if not valid or cleaned == nil then
			return fail(nameCode)
		end
		local nameKey = Name.key(cleaned)
		if not takeStoreToken(ctx.UserId) then
			return fail(Code.Cooldown)
		end
		local readOk, claimRecord = freshRead(op, Name.claimKey(cfg, ctx.Faction, nameKey))
		if not readOk then
			return fail(Code.StoreError)
		end
		local claim = if type(claimRecord) == "table" then claimRecord.Claim else nil
		if
			type(claimRecord) ~= "table"
			or claimRecord.Released == true
			or type(claim) ~= "table"
			or type(claim.ClanId) ~= "string"
			or claim.NameKey ~= nameKey -- 해시 충돌(같은 키의 다른 이름)은 이 이름의 클랜이 아니다
		then
			return fail(Code.NotFound)
		end
		return joinWith(op, ctx, claim.ClanId, true)
	end

	----------------------------------------------------------------------
	-- 탈퇴·삭제
	----------------------------------------------------------------------
	local function leave(ctx: Context): Result
		local op = newOp()
		local clanId = getPointer(ctx)
		if clanId == nil then
			return fail(Code.NotInClan)
		end
		if not takeStoreToken(ctx.UserId) then
			return fail(Code.Cooldown)
		end
		-- 클랜장이 이양되면 새 클랜장을 UserIds 에 붙인다(D-053 "현재 OwnerUserId"). 이양 여부는 규칙이 변환 함수 안에서 정하므로 userIds 표를 같은 표로
		-- 넘기고 변환 함수가 (호출마다 비우고) 채운다 — 어댑터는 변환 함수가 돌아온 뒤에 이 표를 읽어 기존 UserIds 와 합친다(DataStoreAdapter.wrap).
		local attachIds: { number } = {}
		local run = update(op, Name.recordKey(cfg, clanId), function(current)
			local newValue, decision = Rules.leave(cfg, current, { UserId = ctx.UserId, Now = deps.Now() })
			table.clear(attachIds)
			if
				newValue ~= nil
				and decision ~= nil
				and decision.Ok
				and decision.Outcome == Rules.Outcome.Transferred
				and type(decision.NewOwnerUserId) == "number"
			then
				table.insert(attachIds, decision.NewOwnerUserId)
			end
			return newValue, decision
		end, attachIds)
		if not run.Ok then
			return fail(Code.StoreError) -- 포인터는 그대로: 다시 시도하면 된다
		end
		local decision = run.Decision
		if not decision.Ok then
			return fail(decision.Code)
		end
		local record = run.Value or run.Current
		-- 삭제됐다면 이름 선점을 반납한다(삭제 표시 레코드는 이름·진영·NameKey 를 보존한다)
		if isDeletedRecord(record) then
			releaseClaim(op, record.Clan.Faction, record.Clan.NameKey, clanId)
		end
		setPointer(ctx, clanId, nil)
		return {
			Ok = true,
			Code = Code.Ok,
			ClanId = clanId,
			Record = record,
			Outcome = decision.Outcome,
			Changes = changesOf(removalKind(record), clanId, run),
		}
	end

	local function delete(ctx: Context): Result
		local op = newOp()
		local clanId = getPointer(ctx)
		if clanId == nil then
			return fail(Code.NotInClan)
		end
		local denied = precheckOwner(ctx, clanId)
		if denied ~= nil then
			return fail(denied) -- 클랜장이 아니면 저장소를 부르지 않는다
		end
		if not takeStoreToken(ctx.UserId) then
			return fail(Code.Cooldown)
		end
		local run = update(op, Name.recordKey(cfg, clanId), function(current)
			return Rules.delete(cfg, current, { UserId = ctx.UserId, Now = deps.Now() })
		end, {})
		if not run.Ok then
			return fail(Code.StoreError)
		end
		local decision = run.Decision
		if not decision.Ok then
			if decision.Code == Code.NotFound then
				setPointer(ctx, clanId, nil) -- 낡은 포인터
			end
			return fail(decision.Code)
		end
		local record = run.Value or run.Current
		if isDeletedRecord(record) then
			releaseClaim(op, record.Clan.Faction, record.Clan.NameKey, clanId)
		end
		setPointer(ctx, clanId, nil)
		return {
			Ok = true,
			Code = Code.Ok,
			ClanId = clanId,
			Record = record,
			Outcome = decision.Outcome,
			Changes = changesOf("Deleted", clanId, run),
		}
	end

	----------------------------------------------------------------------
	-- 무전 하위 채널
	----------------------------------------------------------------------
	-- 레코드 쪽 거부 결과. NotFound·NotMember 는 포인터가 낡은 것이므로 지운다.
	local function channelRejected(ctx: Context, clanId: string, code: string): Result
		if code == Code.NotFound or code == Code.NotMember then
			setPointer(ctx, clanId, nil)
		end
		return fail(code)
	end

	local function addChannel(ctx: Context, rawName: any): Result
		local op = newOp()
		local clanId = getPointer(ctx)
		if clanId == nil then
			return fail(Code.NotInClan)
		end
		local valid, cleaned, nameCode = Name.validate(cfg, rawName, "Channel")
		if not valid or cleaned == nil then
			return fail(nameCode)
		end
		local denied = precheckChannel(ctx, clanId)
		if denied ~= nil then
			return fail(denied) -- 권한·진영 점검을 통과한 뒤에만 필터(TextService)·저장소를 부른다
		end
		if not takeStoreToken(ctx.UserId) then
			return fail(Code.Cooldown)
		end
		if not passesFilter(cleaned, ctx.UserId) then
			return fail(Code.NameFiltered)
		end
		local nameKey = Name.key(cleaned)
		local run = update(op, Name.recordKey(cfg, clanId), function(current)
			return Rules.addChannel(
				cfg,
				current,
				{ UserId = ctx.UserId, Name = cleaned, NameKey = nameKey, Now = deps.Now() }
			)
		end, {})
		if not run.Ok then
			return fail(Code.StoreError)
		end
		local decision = run.Decision
		if not decision.Ok then
			return channelRejected(ctx, clanId, decision.Code)
		end
		return {
			Ok = true,
			Code = Code.Ok,
			ClanId = clanId,
			Record = run.Value or run.Current,
			Outcome = decision.Outcome,
			ChannelId = decision.ChannelId,
			Changes = changesOf("Channels", clanId, run),
		}
	end

	local function removeChannel(ctx: Context, channelId: string): Result
		local op = newOp()
		local clanId = getPointer(ctx)
		if clanId == nil then
			return fail(Code.NotInClan)
		end
		if not Name.isChannelId(cfg, channelId) then
			return fail(Code.Invalid)
		end
		local denied = precheckChannel(ctx, clanId)
		if denied ~= nil then
			return fail(denied)
		end
		if not takeStoreToken(ctx.UserId) then
			return fail(Code.Cooldown)
		end
		local run = update(op, Name.recordKey(cfg, clanId), function(current)
			return Rules.removeChannel(cfg, current, { UserId = ctx.UserId, ChannelId = channelId })
		end, {})
		if not run.Ok then
			return fail(Code.StoreError)
		end
		local decision = run.Decision
		if not decision.Ok then
			return channelRejected(ctx, clanId, decision.Code)
		end
		return {
			Ok = true,
			Code = Code.Ok,
			ClanId = clanId,
			Record = run.Value or run.Current,
			Outcome = decision.Outcome,
			ChannelId = channelId,
			Changes = changesOf("Channels", clanId, run),
		}
	end

	----------------------------------------------------------------------
	-- 조회
	----------------------------------------------------------------------
	-- 값 → (status, record). 손상은 없는 것(Missing)으로, 더 새로운 형식은 Error(지우지도 확정하지도 않는다)로 본다.
	local function statusOf(value: any): (string, any?)
		local live, reason = Rules.isLive(value)
		if live then
			return "Live", value
		end
		if reason == "Deleted" then
			return "Deleted", nil
		end
		if reason == "Future" then
			return "Error", nil
		end
		return "Missing", nil
	end

	local function fetch(clanId: string, fresh: boolean): (string, any?)
		local key = Name.recordKey(cfg, clanId)
		if fresh then
			local ok, value = freshRead(newOp(), key)
			if not ok then
				return "Error", nil
			end
			return statusOf(value)
		end
		-- 캐시 갱신용 읽기는 재시도하지 않는다(다음 점검이 다시 읽는다 — ClanSync 가 시점을 잡는다)
		local called, ok, value = pcall(adapter.get, key)
		if not called or not ok then
			log("Debug", "클랜 재조회 실패 " .. clanId .. ": " .. tostring(value))
			return "Error", nil
		end
		return statusOf(value)
	end

	return {
		create = create,
		join = join,
		joinByName = joinByName,
		leave = leave,
		delete = delete,
		addChannel = addChannel,
		removeChannel = removeChannel,
		fetch = fetch,
	}
end

return ClanOps
