--!nonstrict
-- 5b단계 detect-flight-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   Detection         : 유지 시간 삭제·경계 변경 / 배율 무시·클램프 삭제 / 경계 포함 반전 / 대상 소멸 즉시 삭제 / Version 증가 삭제 / 전송 간격 경계 / 인간에게 전송(진영 검사 삭제) / 차량 태그 검사 삭제 / Range 검사 삭제
--   DetectionUiState  : 낡은 Seq 채택 / Highlight 상한 무시(rank·limit) / 인간 진영 활성 / 가까운 순 반전 / 동순위 Id 반전 / nil 대상 건너뛰기 삭제 / 교체 삭제 / 벽 너머 토글 무시
--   Flight            : 속도 점검 삭제·연속 위반 횟수 무시·기준 갱신(순간 이동 소멸) / 고도 점검 삭제 / 토글 검사(권한·생존·스폰·비활성·서식지·잠금·쿨다운) 삭제 / 속도 상한·대각선 정규화·고도 제한 삭제 / 지상 배율
--   FlightHudState    : 비행 중 아님에도 알약·상하 버튼 표시
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Strings = t.load("shared/Config/Strings")

	local LOGIC = "src/shared/Logic/"

	local function pos(x, y, z)
		return { x = x, y = y or 0, z = z or 0 }
	end
	local function same(a, b)
		if #a ~= #b then
			return false
		end
		for index, value in a do
			if b[index] ~= value then
				return false
			end
		end
		return true
	end

	----------------------------------------------------------------------
	-- Detection
	----------------------------------------------------------------------
	local DCFG = { SendInterval = 0.25, ResendInterval = 2, Linger = 3, ScaleMin = 0.1, ScaleMax = 1 }
	local function src(x, range)
		return { Position = pos(x), Range = range }
	end
	local function subj(key, x, scale, y)
		return { Key = key, Position = pos(x, y), Scale = scale }
	end
	local function stateWith(active, version, sentVersion, sentAt)
		return { LastSeen = {}, Active = active, Version = version, SentVersion = sentVersion, SentAt = sentAt }
	end

	local detectionChecks = {
		["마지막으로 범위 안에 있던 뒤 Linger 가 지나는 순간(>=) 사라진다"] = function(M)
			local state = M.step(DCFG, M.newState(), 10, { src(0, 100) }, { subj("a", 50) })
			local keep = M.step(DCFG, state, 12.999, { src(0, 100) }, { subj("a", 500) })
			local gone = M.step(DCFG, keep, 13, { src(0, 100) }, { subj("a", 500) })
			return same(keep.Active, { "a" }) and same(gone.Active, {})
		end,
		["대상이 사라지면 유지 시간 없이 즉시 빠진다"] = function(M)
			local state = M.step(DCFG, M.newState(), 10, { src(0, 100) }, { subj("a", 50) })
			local gone, result = M.step(DCFG, state, 10.1, { src(0, 100) }, {})
			return same(gone.Active, {}) and same(result.Removed, { "a" })
		end,
		["감지 거리에 대상 배율이 곱해진다"] = function(M)
			return M.inRange(DCFG, src(0, 100), subj("a", 40, 0.5)) == true
				and M.inRange(DCFG, src(0, 100), subj("a", 80, 0.5)) == false
				and M.inRange(DCFG, src(0, 100), subj("a", 80)) == true
		end,
		["배율은 [ScaleMin, ScaleMax] 로 자르고 잘못된 값은 1"] = function(M)
			return M.scale(DCFG, 5) == 1 and M.scale(DCFG, 0.01) == 0.1 and M.scale(DCFG, nil) == 1
		end,
		["범위 경계(3-4-5 = 50)는 포함"] = function(M)
			return M.inRange(DCFG, src(0, 50), { Key = "a", Position = pos(30, 40, 0) }) == true
				and M.inRange(DCFG, src(0, 50), { Key = "a", Position = pos(30, 40.01, 0) }) == false
		end,
		["Range 가 유한한 양수가 아닌 괴수는 감지하지 않는다"] = function(M)
			return M.inRange(DCFG, src(0, 0), subj("a", 0)) == false
				and M.inRange(DCFG, src(0, -5), subj("a", 0)) == false
		end,
		["감지 집합이 바뀌면 Version 이 늘고 안 바뀌면 그대로"] = function(M)
			local first = M.step(DCFG, M.newState(), 1, { src(0, 100) }, { subj("a", 1) })
			local second = M.step(DCFG, first, 2, { src(0, 100) }, { subj("a", 1) })
			return first.Version == 1 and second.Version == 1
		end,
		["바뀐 뒤 전송은 SendInterval 경계(>=)부터"] = function(M)
			local state = stateWith({ "a" }, 2, 1, 10)
			return M.dueToSend(DCFG, state, 10.24) == false and M.dueToSend(DCFG, state, 10.25) == true
		end,
		["변화 없는 재전송은 ResendInterval 경계(>=)부터"] = function(M)
			local state = stateWith({ "a" }, 4, 4, 10)
			return M.dueToSend(DCFG, state, 11.99) == false and M.dueToSend(DCFG, state, 12) == true
		end,
		["차량 태그가 붙은 첫 칸만 대상으로 해석한다"] = function(M)
			local chain = { { Id = "seat", Tagged = false }, { Id = "car", Tagged = true } }
			return M.firstTagged(chain) == "car" and M.firstTagged({ { Id = "seat", Tagged = false } }) == nil
		end,
		["인간 진영·진영 없음에게는 보내지 않는다(괴수 진영만 수신자)"] = function(M)
			local entries = {
				{ Id = "m1", Faction = "Monster" },
				{ Id = "h1", Faction = "Military" },
				{ Id = "h2", Faction = "Civilian" },
				{ Id = "n1", Faction = nil },
				{ Id = "m2", Faction = "Monster" },
			}
			return same(M.recipients(entries, "Monster"), { "m1", "m2" })
		end,
	}

	----------------------------------------------------------------------
	-- DetectionUiState
	----------------------------------------------------------------------
	local function cand(id, x, instance)
		return { Id = id, Instance = instance or {}, Position = pos(x) }
	end
	local function ids(list)
		local result = {}
		for _, entry in list do
			table.insert(result, entry.Id)
		end
		return result
	end
	local uiChecks = {
		["낡은 Seq(같거나 작은 번호)는 버린다"] = function(M)
			return M.accept(5, 6) == true and M.accept(5, 5) == false and M.accept(5, 4) == false
		end,
		["rank 는 max 개까지만 돌려준다(Highlight 상한)"] = function(M)
			local list = { cand("a", 1), cand("b", 2), cand("c", 3) }
			return #M.rank(pos(0), list, 2) == 2 and #M.rank(pos(0), list, 0) == 0
		end,
		["limit = min(MaxHighlights, HardLimit)"] = function(M)
			return M.limit({ MaxHighlights = 50, HardLimit = 31 }) == 31
				and M.limit({ MaxHighlights = 10, HardLimit = 31 }) == 10
		end,
		["괴수 진영일 때만 표시(인간 화면에는 보이지 않는다)"] = function(M)
			return M.enabled("Monster", "Monster") == true
				and M.enabled("Military", "Monster") == false
				and M.enabled(nil, "Monster") == false
		end,
		["가까운 것부터 우선 표시"] = function(M)
			return same(
				ids(M.rank(pos(0), { cand("far", 90), cand("near", 10), cand("mid", 50) }, 3)),
				{ "near", "mid", "far" }
			)
		end,
		["거리가 같으면 Id 사전순"] = function(M)
			return same(ids(M.rank(pos(0), { cand("b", 10), cand("a", -10) }, 2)), { "a", "b" })
		end,
		["Instance 가 nil 인 대상(스트리밍 안 됨)은 건너뛴다"] = function(M)
			local result = M.normalize({
				Seq = 1,
				Targets = { { Id = "gone", Instance = nil }, { Id = "ok", Instance = {} } },
			})
			return result ~= nil and same(ids(result.Targets), { "ok" })
		end,
		["Instance 가 바뀌면(리스폰) 교체: Destroy 와 Create"] = function(M)
			local old, new = {}, {}
			local plan = M.plan({ p = old }, { cand("p", 1, new) })
			return same(plan.Destroy, { "p" }) and #plan.Create == 1 and #plan.Keep == 0
		end,
		["같은 Instance 는 Keep"] = function(M)
			local same1 = {}
			local plan = M.plan({ p = same1 }, { cand("p", 1, same1) })
			return same(plan.Keep, { "p" }) and #plan.Create == 0 and #plan.Destroy == 0
		end,
		["벽 너머 토글: SeeThroughWalls true = AlwaysOnTop, false = Occluded"] = function(M)
			local highlight =
				{ FillColor = { 1, 2, 3 }, OutlineColor = { 4, 5, 6 }, FillTransparency = 0, OutlineTransparency = 0 }
			return M.style({ SeeThroughWalls = true, Highlight = highlight }).DepthMode == "AlwaysOnTop"
				and M.style({ SeeThroughWalls = false, Highlight = highlight }).DepthMode == "Occluded"
		end,
	}

	----------------------------------------------------------------------
	-- Flight (걷는 속도 30 → 수평 한도 60, 수직 80, 합 100, 허용 1.5 → 점검 한도 150)
	----------------------------------------------------------------------
	local FCFG = {
		Enabled = true,
		SpeedMultiplier = 2,
		VerticalSpeed = 80,
		MaxSpeed = 160,
		MaxAltitude = 700,
		AltitudeMargin = 25,
		ToggleCooldown = 0.75,
		GroundSpeedMultiplier = 0.5,
		SpeedTolerance = 1.5,
		ViolationTicks = 3,
		StallAllowanceSeconds = 2,
		ForcedLockSeconds = 3,
	}
	local function toggle(M, inputExtra, state, cfgExtra)
		local cfg = table.clone(FCFG)
		for key, value in cfgExtra or {} do
			cfg[key] = value
		end
		local input = {
			HasBody = true,
			Faction = "Monster",
			MonsterFaction = "Monster",
			Alive = true,
			SpawnHeld = false,
			CanFly = true,
			Now = 100,
		}
		for key, value in inputExtra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return (M.tryToggle(cfg, state or { Flying = false }, input))
	end
	local function checkInput(position, now, baseY)
		return { Position = position, Now = now, WalkSpeed = 30, BaseY = baseY or 0 }
	end
	local function vel(M, extra)
		local input = { MoveX = 0, MoveZ = 0, Up = 0, Speed = 100, Altitude = 50 }
		for key, value in extra do
			input[key] = value
		end
		return M.targetVelocity(FCFG, input)
	end
	local flightChecks = {
		["속도가 한도(Total × 허용)를 넘으면 위반으로 센다"] = function(M)
			local start = M.newCheck(pos(0, 100, 0), 0)
			local _, ok = M.checkStep(FCFG, start, checkInput(pos(75, 100, 0), 0.5))
			local _, over = M.checkStep(FCFG, start, checkInput(pos(75.1, 100, 0), 0.5))
			return ok.Violations == 0 and over.Violations == 1
		end,
		["연속 ViolationTicks 번 위반해야 속도로 강제 착륙"] = function(M)
			local check = M.newCheck(pos(0, 100, 0), 0)
			local verdict
			check, verdict = M.checkStep(FCFG, check, checkInput(pos(5000, 100, 0), 0.5))
			local firstLanded = verdict.ForceLand
			check, verdict = M.checkStep(FCFG, check, checkInput(pos(5000, 100, 0), 1))
			local secondLanded = verdict.ForceLand
			check, verdict = M.checkStep(FCFG, check, checkInput(pos(5000, 100, 0), 1.5))
			return firstLanded == false
				and secondLanded == false
				and verdict.ForceLand == true
				and verdict.Reason == "Speed"
		end,
		["위반해도 마지막 정상 위치를 갱신하지 않는다(순간 이동이 사라지지 않는다)"] = function(
			M
		)
			local check = M.newCheck(pos(0, 100, 0), 0)
			local verdict
			for tick = 1, 3 do
				check, verdict = M.checkStep(FCFG, check, checkInput(pos(900, 100, 0), tick * 0.5))
			end
			return verdict.ForceLand == true and verdict.ReturnTo.x == 0
		end,
		["정지 후 따라잡기: 예산 상한(한도 × StallAllowanceSeconds)을 넘는 순간 이동은 위반"] = function(
			M
		)
			local check = M.newCheck(pos(0, 100, 0), 0)
			for tick = 1, 40 do
				check = M.checkStep(FCFG, check, checkInput(pos(0, 100, 0), tick * 0.5))
			end
			local _, atCap = M.checkStep(FCFG, check, checkInput(pos(300, 100, 0), 20.5))
			local _, over = M.checkStep(FCFG, check, checkInput(pos(300.1, 100, 0), 20.5))
			return atCap.Violations == 0 and over.Violations == 1
		end,
		["정지 후 따라잡기: 쓴 거리는 예산에서 빠진다"] = function(M)
			local check = M.newCheck(pos(0, 100, 0), 0)
			check = M.checkStep(FCFG, check, checkInput(pos(50, 100, 0), 0.5))
			return math.abs(check.Budget - 25) < 1e-9
		end,
		["정지 후 따라잡기: 경과 시간만큼 예산이 찬다"] = function(M)
			local check = M.newCheck(pos(0, 100, 0), 0)
			check = M.checkStep(FCFG, check, checkInput(pos(0, 100, 0), 0.5))
			check = M.checkStep(FCFG, check, checkInput(pos(0, 100, 0), 1))
			return math.abs(check.Budget - 150) < 1e-9
		end,
		["고도가 MaxAltitude + AltitudeMargin 을 넘으면 즉시 Altitude(경계는 정상)"] = function(M)
			local start = M.newCheck(pos(0, 100, 0), 0)
			local _, edge = M.checkStep(FCFG, start, checkInput(pos(0, 725, 0), 100))
			local _, over = M.checkStep(FCFG, start, checkInput(pos(0, 725.01, 0), 100))
			return edge.ForceLand == false and over.ForceLand == true and over.Reason == "Altitude"
		end,
		["위치가 유한하지 않으면 Invalid"] = function(M)
			local _, verdict = M.checkStep(FCFG, M.newCheck(pos(0, 0, 0), 0), checkInput(pos(0 / 0, 0, 0), 1))
			return verdict.ForceLand == true and verdict.Reason == "Invalid"
		end,
		["경과 시간이 0 이하면 점검하지 않는다"] = function(M)
			local _, verdict = M.checkStep(FCFG, M.newCheck(pos(0, 100, 0), 5), checkInput(pos(9999, 9999, 0), 5))
			return verdict.ForceLand == false
		end,
		["토글: 몸이 없으면 NoBody"] = function(M)
			return toggle(M, { HasBody = false }) == "NoBody"
		end,
		["토글: 괴수 진영이 아니면 WrongFaction"] = function(M)
			return toggle(M, { Faction = "Military" }) == "WrongFaction"
				and toggle(M, { Faction = "<nil>" }) == "WrongFaction"
		end,
		["토글: 살아 있지 않으면 NotAlive"] = function(M)
			return toggle(M, { Alive = false }) == "NotAlive"
		end,
		["토글: 스폰 게이트가 닫혀 있으면 SpawnHeld"] = function(M)
			return toggle(M, { SpawnHeld = true }) == "SpawnHeld"
		end,
		["토글: 비행이 꺼져 있으면 Disabled"] = function(M)
			return toggle(M, nil, nil, { Enabled = false }) == "Disabled"
		end,
		["토글: 비행 불가 서식지는 NotFlyer"] = function(M)
			return toggle(M, { CanFly = false }) == "NotFlyer"
		end,
		["토글: 강제 착륙 잠금 중 이륙은 Locked"] = function(M)
			return toggle(M, nil, { Flying = false, LockedUntil = 110 }) == "Locked"
				and toggle(M, nil, { Flying = false, LockedUntil = 100 }) == "Ok"
		end,
		["토글: 쿨다운 안이면 Cooldown"] = function(M)
			return toggle(M, nil, { Flying = false, LastToggleAt = 99.9 }) == "Cooldown"
				and toggle(M, nil, { Flying = false, LastToggleAt = 99.25 }) == "Ok"
		end,
		["토글은 비행 ↔ 착륙으로 뒤집힌다"] = function(M)
			local _, state = M.tryToggle(FCFG, { Flying = false }, {
				HasBody = true,
				Faction = "Monster",
				MonsterFaction = "Monster",
				Alive = true,
				SpawnHeld = false,
				CanFly = true,
				Now = 5,
			})
			return state.Flying == true and state.LastToggleAt == 5
		end,
		["수평 속도 한도는 MaxSpeed 로 자른다"] = function(M)
			return M.limits(FCFG, 1000).Horizontal == 160 and M.limits(FCFG, 30).Horizontal == 60
		end,
		["대각선 입력도 수평 속도가 Speed 를 넘지 않는다"] = function(M)
			local v = vel(M, { MoveX = 1, MoveZ = 1 })
			return math.abs(math.sqrt(v.x * v.x + v.z * v.z) - 100) < 1e-9
		end,
		["상승 입력은 clamp(-1, 1)"] = function(M)
			return vel(M, { Up = 9 }).y == 80 and vel(M, { Up = -9 }).y == -80
		end,
		["목표 수평 속도는 MaxSpeed 로 자른다"] = function(M)
			return vel(M, { MoveX = 1, Speed = 999 }).x == 160
		end,
		["MaxAltitude 이상에서는 상승이 0 이고 하강은 허용"] = function(M)
			return vel(M, { Up = 1, Altitude = 700 }).y == 0
				and vel(M, { Up = -1, Altitude = 700 }).y == -80
				and vel(M, { Up = 1, Altitude = 699 }).y == 80
		end,
		["강제 착륙 뒤 ForcedLockSeconds 동안 이륙 잠금"] = function(M)
			local state = M.forceLand(FCFG, { Flying = true }, 50)
			return state.Flying == false and state.LockedUntil == 53
		end,
		["지상 속도 배율은 비행 가능 서식지에만"] = function(M)
			return M.groundWalkSpeed(FCFG, true, 40) == 20 and M.groundWalkSpeed(FCFG, false, 40) == 40
		end,
		["클라이언트 비행 제약은 생존·몸이 있을 때만"] = function(M)
			return M.shouldBeFlying(true, true, true) == true
				and M.shouldBeFlying(true, false, true) == false
				and M.shouldBeFlying(true, true, false) == false
		end,
	}

	----------------------------------------------------------------------
	-- FlightHudState
	----------------------------------------------------------------------
	local function hudInput(extra)
		local input = {
			Faction = "Monster",
			MonsterFaction = "Monster",
			Phase = "Alive",
			AlivePhase = "Alive",
			HasMonsterBody = true,
			CanFly = true,
			FlightEnabled = true,
			Flying = false,
			IsTouch = true,
			Now = 100,
			Cooldown = 0.75,
			Keys = { Toggle = "F", Ascend = "Space", Descend = "LeftShift" },
			Strings = Strings,
		}
		for key, value in extra or {} do
			input[key] = value
		end
		return input
	end
	local hudChecks = {
		["비행 중이 아니면 상태 알약이 없다"] = function(M)
			return M.compute(hudInput()).StatusVisible == false
				and M.compute(hudInput({ Flying = true })).StatusVisible == true
				and M.compute(hudInput({ Flying = true, CanFly = false })).StatusVisible == false
		end,
		["상승·하강 버튼은 비행 중 터치에서만"] = function(M)
			return M.compute(hudInput()).UpDownVisible == false
				and M.compute(hudInput({ Flying = true })).UpDownVisible == true
		end,
	}

	local GROUPS = {
		{ Module = "Detection", Checks = detectionChecks },
		{ Module = "DetectionUiState", Checks = uiChecks },
		{ Module = "Flight", Checks = flightChecks },
		{ Module = "FlightHudState", Checks = hudChecks },
	}

	-- 변이 목록: 모듈, 바꿀 문자열(소스에 정확히 한 번), 바꾼 문자열, 이 변이가 잡혀야 하는 검사
	local MUTATIONS = {
		-- Detection
		{
			"Detection",
			"if not seenNow[key] and math.max(0, now - at) >= linger then",
			"if not seenNow[key] then",
			"마지막으로 범위 안에 있던 뒤 Linger 가 지나는 순간(>=) 사라진다",
		},
		{
			"Detection",
			"now - at) >= linger",
			"now - at) > linger",
			"마지막으로 범위 안에 있던 뒤 Linger 가 지나는 순간(>=) 사라진다",
		},
		{
			"Detection",
			"if exists[key] then",
			"if true then",
			"대상이 사라지면 유지 시간 없이 즉시 빠진다",
		},
		{
			"Detection",
			"local reach = range * Detection.scale(cfg, subject.Scale)",
			"local reach = range",
			"감지 거리에 대상 배율이 곱해진다",
		},
		{
			"Detection",
			"return math.clamp(raw, minScale, maxScale)",
			"return raw",
			"배율은 [ScaleMin, ScaleMax] 로 자르고 잘못된 값은 1",
		},
		{ "Detection", "<= reach * reach", "< reach * reach", "범위 경계(3-4-5 = 50)는 포함" },
		{
			"Detection",
			"if not isFinite(range) or range <= 0 then",
			"if false then",
			"Range 가 유한한 양수가 아닌 괴수는 감지하지 않는다",
		},
		{
			"Detection",
			"Version = if changed then state.Version + 1 else state.Version,",
			"Version = state.Version,",
			"감지 집합이 바뀌면 Version 이 늘고 안 바뀌면 그대로",
		},
		{
			"Detection",
			"Version = if changed then state.Version + 1 else state.Version,",
			"Version = state.Version + 1,",
			"감지 집합이 바뀌면 Version 이 늘고 안 바뀌면 그대로",
		},
		{
			"Detection",
			"now - sentAt >= cfg.SendInterval",
			"now - sentAt > cfg.SendInterval",
			"바뀐 뒤 전송은 SendInterval 경계(>=)부터",
		},
		{
			"Detection",
			"now - sentAt >= cfg.ResendInterval",
			"now - sentAt > cfg.ResendInterval",
			"변화 없는 재전송은 ResendInterval 경계(>=)부터",
		},
		{
			"Detection",
			"if ancestor.Tagged == true then",
			"if true then",
			"차량 태그가 붙은 첫 칸만 대상으로 해석한다",
		},
		{
			"Detection",
			"if entry.Faction ~= nil and entry.Faction == monsterFaction then",
			"if true then",
			"인간 진영·진영 없음에게는 보내지 않는다(괴수 진영만 수신자)",
		},
		{
			"Detection",
			"if entry.Faction ~= nil and entry.Faction == monsterFaction then",
			"if entry.Faction ~= monsterFaction then",
			"인간 진영·진영 없음에게는 보내지 않는다(괴수 진영만 수신자)",
		},
		-- DetectionUiState
		{
			"DetectionUiState",
			"return lastSeq == nil or seq > lastSeq",
			"return true",
			"낡은 Seq(같거나 작은 번호)는 버린다",
		},
		{
			"DetectionUiState",
			"return lastSeq == nil or seq > lastSeq",
			"return lastSeq == nil or seq >= lastSeq",
			"낡은 Seq(같거나 작은 번호)는 버린다",
		},
		{
			"DetectionUiState",
			"for index = 1, math.min(#entries, max) do",
			"for index = 1, #entries do",
			"rank 는 max 개까지만 돌려준다(Highlight 상한)",
		},
		{
			"DetectionUiState",
			"math.floor(math.min(cfg.MaxHighlights, cfg.HardLimit))",
			"math.floor(cfg.MaxHighlights)",
			"limit = min(MaxHighlights, HardLimit)",
		},
		{
			"DetectionUiState",
			"return faction ~= nil and faction == monsterFaction",
			"return true",
			"괴수 진영일 때만 표시(인간 화면에는 보이지 않는다)",
		},
		{
			"DetectionUiState",
			"return a.Distance < b.Distance",
			"return a.Distance > b.Distance",
			"가까운 것부터 우선 표시",
		},
		{
			"DetectionUiState",
			"return a.Candidate.Id < b.Candidate.Id",
			"return a.Candidate.Id > b.Candidate.Id",
			"거리가 같으면 Id 사전순",
		},
		{
			"DetectionUiState",
			"entry.Instance ~= nil and ",
			"",
			"Instance 가 nil 인 대상(스트리밍 안 됨)은 건너뛴다",
		},
		{
			"DetectionUiState",
			"if current ~= nil and current == candidate.Instance then",
			"if current ~= nil then",
			"Instance 가 바뀌면(리스폰) 교체: Destroy 와 Create",
		},
		{
			"DetectionUiState",
			"if want == nil or want.Instance ~= adornee then",
			"if want == nil then",
			"Instance 가 바뀌면(리스폰) 교체: Destroy 와 Create",
		},
		{
			"DetectionUiState",
			"if current ~= nil and current == candidate.Instance then",
			"if false then",
			"같은 Instance 는 Keep",
		},
		{
			"DetectionUiState",
			'DepthMode = if cfg.SeeThroughWalls == true then "AlwaysOnTop" else "Occluded",',
			'DepthMode = "Occluded",',
			"벽 너머 토글: SeeThroughWalls true = AlwaysOnTop, false = Occluded",
		},
		{
			"DetectionUiState",
			'DepthMode = if cfg.SeeThroughWalls == true then "AlwaysOnTop" else "Occluded",',
			'DepthMode = "AlwaysOnTop",',
			"벽 너머 토글: SeeThroughWalls true = AlwaysOnTop, false = Occluded",
		},
		-- Flight
		{
			"Flight",
			"if distance > credit then",
			"if false then",
			"속도가 한도(Total × 허용)를 넘으면 위반으로 센다",
		},
		{
			"Flight",
			"if distance > credit then",
			"if distance >= credit then",
			"속도가 한도(Total × 허용)를 넘으면 위반으로 센다",
		},
		{
			"Flight",
			'limit * numberOf(cfg, "StallAllowanceSeconds"))',
			"math.huge)",
			"정지 후 따라잡기: 예산 상한(한도 × StallAllowanceSeconds)을 넘는 순간 이동은 위반",
		},
		{
			"Flight",
			"Budget = credit - distance,",
			"Budget = credit,",
			"정지 후 따라잡기: 쓴 거리는 예산에서 빠진다",
		},
		{
			"Flight",
			"math.max(check.Budget, 0) + limit * elapsed",
			"math.max(check.Budget, 0)",
			"정지 후 따라잡기: 경과 시간만큼 예산이 찬다",
		},
		{
			"Flight",
			'if violations >= numberOf(cfg, "ViolationTicks") then',
			"if true then",
			"연속 ViolationTicks 번 위반해야 속도로 강제 착륙",
		},
		{
			"Flight",
			"LastGood = lastGood, LastGoodAt = check.LastGoodAt, Violations = violations }",
			"LastGood = position, LastGoodAt = input.Now, Violations = violations }",
			"위반해도 마지막 정상 위치를 갱신하지 않는다(순간 이동이 사라지지 않는다)",
		},
		{
			"Flight",
			'if altitude ~= nil and altitude > numberOf(cfg, "MaxAltitude") + numberOf(cfg, "AltitudeMargin") then',
			"if false then",
			"고도가 MaxAltitude + AltitudeMargin 을 넘으면 즉시 Altitude(경계는 정상)",
		},
		{
			"Flight",
			'if altitude ~= nil and altitude > numberOf(cfg, "MaxAltitude") + numberOf(cfg, "AltitudeMargin") then',
			'if altitude ~= nil and altitude > numberOf(cfg, "MaxAltitude") then',
			"고도가 MaxAltitude + AltitudeMargin 을 넘으면 즉시 Altitude(경계는 정상)",
		},
		{
			"Flight",
			"if not (isFinite(position.x) and isFinite(position.y) and isFinite(position.z)) then",
			"if false then",
			"위치가 유한하지 않으면 Invalid",
		},
		{
			"Flight",
			"if not (elapsed > 0) then",
			"if false then",
			"경과 시간이 0 이하면 점검하지 않는다",
		},
		{ "Flight", "if not input.HasBody then", "if false then", "토글: 몸이 없으면 NoBody" },
		{
			"Flight",
			"if input.Faction == nil or input.Faction ~= input.MonsterFaction then",
			"if false then",
			"토글: 괴수 진영이 아니면 WrongFaction",
		},
		{ "Flight", "if not input.Alive then", "if false then", "토글: 살아 있지 않으면 NotAlive" },
		{
			"Flight",
			"if input.SpawnHeld then",
			"if false then",
			"토글: 스폰 게이트가 닫혀 있으면 SpawnHeld",
		},
		{ "Flight", "if cfg.Enabled ~= true then", "if false then", "토글: 비행이 꺼져 있으면 Disabled" },
		{ "Flight", "if not input.CanFly then", "if false then", "토글: 비행 불가 서식지는 NotFlyer" },
		{
			"Flight",
			"if not state.Flying and lockedUntil ~= nil and input.Now < lockedUntil then",
			"if false then",
			"토글: 강제 착륙 잠금 중 이륙은 Locked",
		},
		{
			"Flight",
			'if lastToggleAt ~= nil and input.Now - lastToggleAt < numberOf(cfg, "ToggleCooldown") then',
			"if false then",
			"토글: 쿨다운 안이면 Cooldown",
		},
		{
			"Flight",
			'if lastToggleAt ~= nil and input.Now - lastToggleAt < numberOf(cfg, "ToggleCooldown") then',
			'if lastToggleAt ~= nil and input.Now - lastToggleAt <= numberOf(cfg, "ToggleCooldown") then',
			"토글: 쿨다운 안이면 Cooldown",
		},
		{
			"Flight",
			"Flying = not state.Flying, LastToggleAt = input.Now",
			"Flying = state.Flying, LastToggleAt = input.Now",
			"토글은 비행 ↔ 착륙으로 뒤집힌다",
		},
		{
			"Flight",
			'math.min(walk * numberOf(cfg, "SpeedMultiplier"), numberOf(cfg, "MaxSpeed"))',
			'walk * numberOf(cfg, "SpeedMultiplier")',
			"수평 속도 한도는 MaxSpeed 로 자른다",
		},
		{
			"Flight",
			"if length > 1 then",
			"if false then",
			"대각선 입력도 수평 속도가 Speed 를 넘지 않는다",
		},
		{ "Flight", "math.clamp(input.Up, -1, 1)", "input.Up", "상승 입력은 clamp(-1, 1)" },
		{
			"Flight",
			'math.min(math.max(input.Speed, 0), numberOf(cfg, "MaxSpeed"))',
			"math.max(input.Speed, 0)",
			"목표 수평 속도는 MaxSpeed 로 자른다",
		},
		{
			"Flight",
			'if altitude ~= nil and altitude >= numberOf(cfg, "MaxAltitude") and vertical > 0 then',
			"if false then",
			"MaxAltitude 이상에서는 상승이 0 이고 하강은 허용",
		},
		{
			"Flight",
			'if altitude ~= nil and altitude >= numberOf(cfg, "MaxAltitude") and vertical > 0 then',
			'if altitude ~= nil and altitude > numberOf(cfg, "MaxAltitude") and vertical > 0 then',
			"MaxAltitude 이상에서는 상승이 0 이고 하강은 허용",
		},
		{
			"Flight",
			'LockedUntil = now + numberOf(cfg, "ForcedLockSeconds")',
			"LockedUntil = nil",
			"강제 착륙 뒤 ForcedLockSeconds 동안 이륙 잠금",
		},
		{
			"Flight",
			"if cfg.Enabled == true and canFly then",
			"if true then",
			"지상 속도 배율은 비행 가능 서식지에만",
		},
		{
			"Flight",
			"return flag == true and alive and hasBody",
			"return flag == true",
			"클라이언트 비행 제약은 생존·몸이 있을 때만",
		},
		-- FlightHudState
		{
			"FlightHudState",
			"local flying = visible and input.Flying == true",
			"local flying = input.Flying == true",
			"비행 중이 아니면 상태 알약이 없다",
		},
		{
			"FlightHudState",
			"UpDownVisible = flying and input.IsTouch,",
			"UpDownVisible = visible and input.IsTouch,",
			"상승·하강 버튼은 비행 중 터치에서만",
		},
	}

	local function checksOf(moduleName)
		for _, group in GROUPS do
			if group.Module == moduleName then
				return group.Checks
			end
		end
		error("모듈 없음: " .. moduleName)
	end

	-- 검사가 통과(true)하면 true, false 이거나 오류로 죽으면 false
	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	t.describe("변이 시험: 원본은 모든 검사를 통과한다", function()
		for _, group in GROUPS do
			t.test(group.Module .. " 원본이 자기 검사를 전부 통과", function()
				local original = Mutate.original(LOGIC .. group.Module .. ".luau")
				for name, check in group.Checks do
					local ok, result = pcall(check, original)
					if not ok or result ~= true then
						error("원본이 검사를 통과하지 못함: " .. name .. " (" .. tostring(result) .. ")")
					end
				end
				expect(true).toBe(true)
			end)
		end
	end)

	t.describe("변이 시험: 핵심 줄을 망가뜨리면 해당 규칙 검사가 실패한다", function()
		for _, mutation in MUTATIONS do
			local moduleName, find, replace, checkName = mutation[1], mutation[2], mutation[3], mutation[4]
			t.test(moduleName .. " 변이 [" .. checkName .. "]: " .. string.sub(find, 1, 40), function()
				local mutant = Mutate.load(LOGIC .. moduleName .. ".luau", find, replace)
				local check = checksOf(moduleName)[checkName]
				expect(check ~= nil).toBe(true)
				expect(passes(check, mutant)).toBe(false)
			end)
		end
	end)
end
