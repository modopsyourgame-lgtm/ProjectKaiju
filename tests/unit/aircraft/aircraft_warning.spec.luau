--!nonstrict
-- D-395 항공기 경고 순수 규칙(Logic/AircraftWarning) + 설정(Config.AircraftWarning) 스펙.
-- 사용자 요청(2026-11-21, 4단계): 실제로 있는 경고만(미사일 접근·지형 풀업·기체 손상·플레어 소진). 경고마다 빨간 문구, 겹치면 Config 우선순위로 소리는 하나만, SoundId 가 비면 문구만(오류 없음).
-- 지형 풀업은 하드코딩 고도 없이 읽은 지면 높이로 판단한다. 실속은 지금 게임에 없는 시스템이라 만들지 않았다(아래 '제외' 시험이 그 근거를 고정한다).
-- D-400: 락온 경고(LockOn)가 더해졌다(적 전투기가 공중 표적 유도탄으로 고정했을 때, 연속음). 락온 경고 시험은 tests/unit/aircraft/lockon_warning.spec.
-- 확인하는 것: 설정 구조·켜짐/꺼짐 경계·우선순위·소리 하나·빈 SoundId·한 번만 내는 소리·플레어 소진 모드·지형 표본/위협·미사일 보고·입력 불변.
-- 확인하지 못하는 것: 실제 소리·화면 → PROGRESS.md 의 사용자 직접 확인 목록.
return function(t)
	local expect = t.expect
	local W = t.load("shared/Logic/AircraftWarning")
	local CONFIG = t.load("shared/Config/AircraftWarning")
	local Strings = t.load("shared/Config/Strings")
	local FlareConfig = t.load("shared/Config/Flare")
	local AircraftConfig = t.load("shared/Config/Aircraft")
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")

	local KINDS = { "MissileApproach", "LockOn", "TerrainPullUp", "HullDamage", "FlareEmpty" }

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for key, child in value do
			copy[key] = deepCopy(child)
		end
		return copy
	end

	-- 설정 사본. patch(cfg) 로 일부를 고친다. withSounds = true 면 모든 종류에 올바른 SoundId 를 넣는다.
	local function config(patch, withSounds)
		local cfg = deepCopy(CONFIG)
		if withSounds then
			for _, entry in cfg.Kinds do
				entry.SoundId = "100" .. tostring(entry.Order)
				entry.Volume = 0.5
			end
		end
		if patch ~= nil then
			patch(cfg)
		end
		return cfg
	end

	-- 값을 비우라는 표식(표 안의 nil 은 없는 것과 같아서 따로 표시한다)
	local NIL = {}

	-- 정상(경고 없음) 입력. 값은 add 로 덮는다(NIL = 그 값을 비운다).
	local function input(now, add)
		local base = {
			Now = now,
			FlightModel = "FixedWing",
			FlareSupported = true,
			Health = 1000,
			MaxHealth = 1000,
			FlareCount = 5,
		}
		for key, value in add or {} do
			if value == NIL then
				base[key] = nil
			else
				base[key] = value
			end
		end
		return base
	end

	local function kindsOf(result)
		local list = {}
		for _, line in result.Lines do
			table.insert(list, line.Kind)
		end
		return list
	end

	t.describe("설정 구조(Config.AircraftWarning)", function()
		t.test("경고 종류는 5가지이고 이름이 Logic.Kind 와 같다(실속은 없다)", function()
			local names = {}
			for kind in CONFIG.Kinds do
				table.insert(names, kind)
			end
			table.sort(names)
			local expected = { "FlareEmpty", "HullDamage", "LockOn", "MissileApproach", "TerrainPullUp" }
			expect(names).toEqual(expected)
			for _, kind in KINDS do
				expect(W.Kind[kind]).toBe(kind)
			end
		end)

		t.test(
			"모든 경고에 켜짐·우선순위·문구 키·소리 칸·볼륨·반복 간격이 있고 소리 칸은 비어 있다(문구만)",
			function()
				for _, entry in CONFIG.Kinds do
					expect(type(entry.Enabled)).toBe("boolean")
					expect(type(entry.Order)).toBe("number")
					expect(type(entry.TextId)).toBe("string")
					expect(type(entry.SoundId)).toBe("string")
					expect(entry.SoundId).toBe("") -- 사용자가 올린 ID 를 넣기 전까지 비어 있다
					expect(entry.Volume >= 0 and entry.Volume <= 1).toBe(true)
					expect(type(entry.RepeatSeconds)).toBe("number")
					expect(type(Strings.AircraftWarning[entry.TextId])).toBe("string")
					expect(#Strings.AircraftWarning[entry.TextId] > 0).toBe(true)
				end
			end
		)

		t.test(
			"우선순위(Order)는 서로 다르다(같으면 어느 소리가 이기는지 정할 수 없다)",
			function()
				local seen = {}
				for kind, entry in CONFIG.Kinds do
					expect(seen[entry.Order]).toBeNil()
					seen[entry.Order] = kind
				end
				-- 가장 급한 것(미사일)이 가장 먼저, 락온 → 지형 → 손상 → 플레어 소진 순서
				expect(CONFIG.Kinds.MissileApproach.Order < CONFIG.Kinds.LockOn.Order).toBe(true)
				expect(CONFIG.Kinds.LockOn.Order < CONFIG.Kinds.TerrainPullUp.Order).toBe(true)
				expect(CONFIG.Kinds.TerrainPullUp.Order < CONFIG.Kinds.HullDamage.Order).toBe(true)
				expect(CONFIG.Kinds.HullDamage.Order < CONFIG.Kinds.FlareEmpty.Order).toBe(true)
			end
		)

		t.test("문구는 Strings 에 경고 수만큼 있고 서로 달라 구별된다", function()
			local seen = {}
			local count = 0
			for key, text in Strings.AircraftWarning do
				expect(seen[text]).toBeNil()
				seen[text] = key
				count += 1
			end
			expect(count).toBe(5)
		end)

		t.test(
			"미사일 만료 시간이 다시 알림 간격보다 길고, 경고 반경이 플레어 효과 반경 이상이다",
			function()
				expect(CONFIG.Missile.ExpireSeconds > CONFIG.Missile.ResendSeconds).toBe(true)
				expect(CONFIG.Missile.ResendSeconds > CONFIG.Missile.ScanInterval).toBe(true)
				expect(CONFIG.Missile.Radius >= FlareConfig.Effect.Radius).toBe(true)
			end
		)

		t.test(
			"지형 설정: 앞 예상 거리 상한이 스트리밍 반경 안이고, 헬기는 대상이 아니다",
			function()
				local project = t.readFile("default.project.json")
				local radius = tonumber(string.match(project, '"StreamingTargetRadius"%s*:%s*(%d+)'))
				expect(radius ~= nil).toBe(true)
				expect(CONFIG.Terrain.MaxLookAheadStuds <= radius).toBe(true)
				expect(CONFIG.Terrain.SampleStep > 0).toBe(true)
				expect(CONFIG.Terrain.LookAheadSeconds >= CONFIG.Terrain.SampleStep).toBe(true)
				expect(CONFIG.Terrain.FlightModels.FixedWing).toBe(true)
				expect(CONFIG.Terrain.FlightModels.Rotary).toBeNil()
				expect(CONFIG.Terrain.GroundedClearance < CONFIG.Terrain.MinClearance).toBe(true)
			end
		)

		t.test(
			"플레어 소진 모드는 Once 또는 Sustained 이고, 기체 손상 비율은 0~1 사이다",
			function()
				expect(CONFIG.FlareEmpty.Mode == "Once" or CONFIG.FlareEmpty.Mode == "Sustained").toBe(true)
				expect(CONFIG.FlareEmpty.OnceSeconds > 0).toBe(true)
				expect(CONFIG.Hull.HealthFraction > 0 and CONFIG.Hull.HealthFraction < 1).toBe(true)
			end
		)

		t.test("화면 설정: 빨간 글자·글자 크기 범위·한 줄(폭 > 높이)", function()
			local ui = CONFIG.Ui
			expect(ui.TextColor[1] > 200 and ui.TextColor[2] < 100 and ui.TextColor[3] < 100).toBe(true) -- 빨강
			expect(ui.MinTextSize <= ui.TextSize).toBe(true)
			expect(ui.Width > ui.Height).toBe(true)
			expect(type(ui.Separator)).toBe("string")
		end)

		t.test("입력이 없다: 키·버튼 설정이 없어 모바일 버튼이 필요 없다", function()
			local function walk(tbl)
				for key, value in tbl do
					local name = tostring(key)
					expect(string.find(name, "Key", 1, true)).toBeNil()
					expect(string.find(name, "Button", 1, true)).toBeNil()
					if type(value) == "table" then
						walk(value)
					end
				end
			end
			walk(CONFIG)
		end)
	end)

	t.describe("제외한 경고의 근거(지금 게임에 없는 시스템)", function()
		t.test(
			"실속이 없다: 공중 속도는 MinFlightSpeed 아래로 내려가지 않고 출력에 실속 상태가 없다",
			function()
				local stats = AircraftConfig.Stats.Mil_Fighter_T1
				local state = AircraftDrive.newState("FixedWing", 0, 0, 0, stats.MaxSpeed)
				local output
				for _ = 1, 600 do
					state, output = AircraftDrive.step(
						AircraftConfig,
						"FixedWing",
						stats,
						1,
						state,
						{ Throttle = -1, Steer = 0, Lift = 0 },
						{ Clearance = nil, Altitude = 300, X = 0, Z = 0 },
						0.1
					)
				end
				expect(output.Speed).toBe(stats.MinFlightSpeed) -- 60초 감속해도 최저 비행 속도에서 멈춘다
				expect(output.Grounded).toBe(false)
				for key in output do
					expect(string.find(string.lower(key), "stall", 1, true)).toBeNil()
				end
				for key in state do
					expect(string.find(string.lower(key), "stall", 1, true)).toBeNil()
				end
				-- 이 시험이 실패하면(실속 상태가 생기면) 실속 경고 종류를 만들어야 한다
			end
		)

		t.test(
			"락온 상태는 서버 AirLockService 의 메모리 상태이고 Attribute 로 노출하지 않는다(D-400 — 경고는 리모트 AircraftWarning.Lock 이 전한다)",
			function()
				local Names = t.load("shared/Names")
				for key, value in Names.Attr do
					local text = string.lower(key .. tostring(value))
					if string.find(text, "lockon", 1, true) or string.find(text, "targeted", 1, true) then
						error(
							"락온 상태 Attribute 가 생겼다: "
								.. key
								.. " — 락온 상태를 Attribute 로 노출하면 안 된다(경고 원천은 서버 AirLockService.getLockersOf)",
							0
						)
					end
				end
			end
		)
	end)

	t.describe("소리 주소(soundUri)", function()
		t.test(
			"숫자·rbxassetid·내장 소리만 통과하고 빈 칸·이상한 값은 nil(소리 없음)",
			function()
				expect(W.soundUri("")).toBeNil()
				expect(W.soundUri("   ")).toBeNil()
				expect(W.soundUri(nil)).toBeNil()
				expect(W.soundUri(12345)).toBeNil()
				expect(W.soundUri({})).toBeNil()
				expect(W.soundUri("abc")).toBeNil()
				expect(W.soundUri("12 34")).toBeNil()
				expect(W.soundUri("http://example.com/a.wav")).toBeNil()
				expect(W.soundUri("rbxassetid://")).toBeNil()
				expect(W.soundUri("rbxassetid://abc")).toBeNil()
				expect(W.soundUri("12345")).toBe("rbxassetid://12345")
				expect(W.soundUri(" 42 ")).toBe("rbxassetid://42")
				expect(W.soundUri("rbxassetid://777")).toBe("rbxassetid://777")
				expect(W.soundUri("rbxasset://sounds/electronicpingshort.wav")).toBe(
					"rbxasset://sounds/electronicpingshort.wav"
				)
			end
		)
	end)

	t.describe("종류 목록(orderedKinds)·해당 기종(appliesTo)", function()
		t.test("Order 순서, 같으면 이름 순서, 꺼진 종류·꺼진 전체는 빠진다", function()
			expect(W.orderedKinds(CONFIG)).toEqual({
				"MissileApproach",
				"LockOn",
				"TerrainPullUp",
				"HullDamage",
				"FlareEmpty",
			})
			local swapped = config(function(cfg)
				cfg.Kinds.FlareEmpty.Order = 0
			end)
			expect(W.orderedKinds(swapped)[1]).toBe("FlareEmpty")
			local tie = config(function(cfg)
				cfg.Kinds.HullDamage.Order = cfg.Kinds.MissileApproach.Order
			end)
			expect(W.orderedKinds(tie)[1]).toBe("HullDamage") -- 같은 Order 는 이름 순서(HullDamage < MissileApproach)
			local off = config(function(cfg)
				cfg.Kinds.TerrainPullUp.Enabled = false
			end)
			expect(W.orderedKinds(off)).toEqual({ "MissileApproach", "LockOn", "HullDamage", "FlareEmpty" })
			local all = config(function(cfg)
				cfg.Enabled = false
			end)
			expect(W.orderedKinds(all)).toEqual({})
		end)

		t.test(
			"기종별 해당: 미사일·락온·손상은 모든 항공기, 지형은 고정익만, 플레어 소진은 플레어 기종만",
			function()
				local fixed = { FlightModel = "FixedWing", FlareSupported = true }
				local rotary = { FlightModel = "Rotary", FlareSupported = false }
				expect(W.appliesTo(CONFIG, "MissileApproach", fixed)).toBe(true)
				expect(W.appliesTo(CONFIG, "MissileApproach", rotary)).toBe(true)
				expect(W.appliesTo(CONFIG, "HullDamage", rotary)).toBe(true)
				expect(W.appliesTo(CONFIG, "LockOn", fixed)).toBe(true)
				expect(W.appliesTo(CONFIG, "LockOn", rotary)).toBe(true)
				expect(W.appliesTo(CONFIG, "TerrainPullUp", fixed)).toBe(true)
				expect(W.appliesTo(CONFIG, "TerrainPullUp", rotary)).toBe(false)
				expect(W.appliesTo(CONFIG, "FlareEmpty", fixed)).toBe(true)
				expect(W.appliesTo(CONFIG, "FlareEmpty", { FlightModel = "FixedWing", FlareSupported = false })).toBe(
					false
				)
				expect(W.appliesTo(CONFIG, "Nonsense", fixed)).toBe(false)
			end
		)
	end)

	t.describe("step: 켜짐 조건과 경계", function()
		t.test("정상 상태에서는 아무 경고도 없고 소리도 없다", function()
			local state, result = W.step(CONFIG, W.newState(), input(10))
			expect(result.Lines).toEqual({})
			expect(result.Owner).toBeNil()
			expect(result.Play).toBeNil()
			expect(result.Stop).toBeNil()
			expect(state.SoundKind).toBeNil()
		end)

		t.test(
			"미사일 접근: 개수 1 이상이고 받은 지 ExpireSeconds 이하일 때만(경계 포함), 헬기도 대상",
			function()
				local expire = CONFIG.Missile.ExpireSeconds
				local _, fresh = W.step(CONFIG, W.newState(), input(10, { MissileCount = 1, MissileAt = 10 }))
				expect(kindsOf(fresh)).toEqual({ "MissileApproach" })
				local _, edge = W.step(CONFIG, W.newState(), input(10 + expire, { MissileCount = 1, MissileAt = 10 }))
				expect(kindsOf(edge)).toEqual({ "MissileApproach" })
				local _, stale =
					W.step(CONFIG, W.newState(), input(10 + expire + 0.01, { MissileCount = 1, MissileAt = 10 }))
				expect(kindsOf(stale)).toEqual({})
				local _, none = W.step(CONFIG, W.newState(), input(10, { MissileCount = 0, MissileAt = 10 }))
				expect(kindsOf(none)).toEqual({})
				local _, unknown = W.step(CONFIG, W.newState(), input(10, { MissileCount = NIL, MissileAt = NIL }))
				expect(kindsOf(unknown)).toEqual({})
				local _, nan = W.step(CONFIG, W.newState(), input(10, { MissileCount = 0 / 0, MissileAt = 10 }))
				expect(kindsOf(nan)).toEqual({})
				local _, heli = W.step(
					CONFIG,
					W.newState(),
					input(10, { FlightModel = "Rotary", FlareSupported = false, MissileCount = 2, MissileAt = 10 })
				)
				expect(kindsOf(heli)).toEqual({ "MissileApproach" })
			end
		)

		t.test(
			"기체 손상: 내구도가 최대 × 비율 이하(0 초과)일 때만(경계 포함), 파괴(0)·비정상 값은 아니다",
			function()
				local fraction = CONFIG.Hull.HealthFraction
				local function hull(health, max)
					local _, result = W.step(CONFIG, W.newState(), input(10, { Health = health, MaxHealth = max }))
					return kindsOf(result)
				end
				expect(hull(1000 * fraction, 1000)).toEqual({ "HullDamage" }) -- 경계 포함
				expect(hull(1000 * fraction + 0.01, 1000)).toEqual({})
				expect(hull(1, 1000)).toEqual({ "HullDamage" })
				expect(hull(0, 1000)).toEqual({}) -- 파괴된 기체
				expect(hull(100, 0)).toEqual({})
				expect(hull(NIL, 1000)).toEqual({}) -- 아직 값을 모른다
				expect(hull(100, NIL)).toEqual({})
				expect(hull(0 / 0, 1000)).toEqual({})
				expect(hull(-5, 1000)).toEqual({})
				-- 헬기도 대상
				local _, heli = W.step(
					CONFIG,
					W.newState(),
					input(10, { FlightModel = "Rotary", FlareSupported = false, Health = 10 })
				)
				expect(kindsOf(heli)).toEqual({ "HullDamage" })
			end
		)

		t.test(
			"지형 접근: 위협이 읽히면 켜지고 HoldSeconds 동안 유지된 뒤 꺼진다(경계는 끝 시각에서 꺼짐), 헬기는 해당 없음",
			function()
				local hold = CONFIG.Terrain.HoldSeconds
				local state, on = W.step(CONFIG, W.newState(), input(10, { TerrainThreat = true }))
				expect(kindsOf(on)).toEqual({ "TerrainPullUp" })
				-- 이번에는 읽지 않았다(nil): 유지 시간 안에서는 그대로
				local held
				state, held = W.step(CONFIG, state, input(10 + hold - 0.01))
				expect(kindsOf(held)).toEqual({ "TerrainPullUp" })
				-- 위협이 없다고 읽었어도(false) 유지 시간은 채운다(깜빡임 방지)
				state, held = W.step(CONFIG, state, input(10 + hold - 0.01, { TerrainThreat = false }))
				expect(kindsOf(held)).toEqual({ "TerrainPullUp" })
				local off
				state, off = W.step(CONFIG, state, input(10 + hold, { TerrainThreat = false }))
				expect(kindsOf(off)).toEqual({})
				-- 다시 위협이 읽히면 다시 켜진다
				_, on = W.step(CONFIG, state, input(20, { TerrainThreat = true }))
				expect(kindsOf(on)).toEqual({ "TerrainPullUp" })
				-- 헬기(Rotary)는 해당 없음: 위협이 읽혀도 켜지지 않고 낡은 유지 시간도 남지 않는다
				local heliState, heli = W.step(
					CONFIG,
					W.newState(),
					input(10, { FlightModel = "Rotary", FlareSupported = false, TerrainThreat = true })
				)
				expect(kindsOf(heli)).toEqual({})
				expect(heliState.TerrainUntil).toBe(-math.huge)
			end
		)

		t.test(
			"플레어 소진(Once): 1 이상에서 0 이 되는 순간부터 OnceSeconds 동안만, 이미 0 인 기체나 계속 0 은 다시 켜지지 않는다",
			function()
				local seconds = CONFIG.FlareEmpty.OnceSeconds
				local state = W.newState()
				local result
				state, result = W.step(CONFIG, state, input(10, { FlareCount = 2 }))
				expect(kindsOf(result)).toEqual({})
				state, result = W.step(CONFIG, state, input(11, { FlareCount = 1 }))
				expect(kindsOf(result)).toEqual({})
				state, result = W.step(CONFIG, state, input(12, { FlareCount = 0 })) -- 소진 순간
				expect(kindsOf(result)).toEqual({ "FlareEmpty" })
				state, result = W.step(CONFIG, state, input(12 + seconds - 0.01, { FlareCount = 0 }))
				expect(kindsOf(result)).toEqual({ "FlareEmpty" })
				state, result = W.step(CONFIG, state, input(12 + seconds, { FlareCount = 0 })) -- 끝 시각에서 꺼짐
				expect(kindsOf(result)).toEqual({})
				state, result = W.step(CONFIG, state, input(30, { FlareCount = 0 })) -- 계속 0: 다시 켜지지 않는다
				expect(kindsOf(result)).toEqual({})
				-- 재보급되면(5 → 다시 0) 또 한 번 켜진다
				state, result = W.step(CONFIG, state, input(40, { FlareCount = 5 }))
				state, result = W.step(CONFIG, state, input(41, { FlareCount = 0 }))
				expect(kindsOf(result)).toEqual({ "FlareEmpty" })
				-- 이미 0 개인 기체에 처음 앉았을 때는 켜지지 않는다
				local _, fresh = W.step(CONFIG, W.newState(), input(10, { FlareCount = 0 }))
				expect(kindsOf(fresh)).toEqual({})
				-- 아직 개수를 모르면(nil) 켜지지 않는다. 플레어 기종이 아니면 0 이어도 켜지지 않는다
				local _, unknown = W.step(CONFIG, W.newState(), input(10, { FlareCount = NIL }))
				expect(kindsOf(unknown)).toEqual({})
				local unsupported = W.newState()
				local _, before = W.step(CONFIG, unsupported, input(10, { FlareSupported = false, FlareCount = 3 }))
				local _, after = W.step(CONFIG, unsupported, input(11, { FlareSupported = false, FlareCount = 0 }))
				expect(kindsOf(before)).toEqual({})
				expect(kindsOf(after)).toEqual({})
			end
		)

		t.test("플레어 소진(Sustained): 0 개인 동안 계속 켜진다(이미 0 개인 기체도)", function()
			local sustained = config(function(cfg)
				cfg.FlareEmpty.Mode = "Sustained"
			end)
			local state, result = W.step(sustained, W.newState(), input(10, { FlareCount = 0 }))
			expect(kindsOf(result)).toEqual({ "FlareEmpty" })
			_, result = W.step(sustained, state, input(500, { FlareCount = 0 }))
			expect(kindsOf(result)).toEqual({ "FlareEmpty" })
			_, result = W.step(sustained, state, input(501, { FlareCount = 1 }))
			expect(kindsOf(result)).toEqual({})
		end)

		t.test(
			"꺼진 종류는 입력이 있어도 켜지지 않고, 전체를 끄면 아무것도 켜지지 않는다",
			function()
				local off = config(function(cfg)
					cfg.Kinds.HullDamage.Enabled = false
				end)
				local _, result = W.step(off, W.newState(), input(10, { Health = 1 }))
				expect(kindsOf(result)).toEqual({})
				local all = config(function(cfg)
					cfg.Enabled = false
				end)
				_, result = W.step(
					all,
					W.newState(),
					input(10, { Health = 1, MissileCount = 3, MissileAt = 10, TerrainThreat = true })
				)
				expect(kindsOf(result)).toEqual({})
				expect(result.Play).toBeNil()
			end
		)

		t.test("시각이 비정상이면 아무것도 바꾸지 않는다", function()
			local state = W.newState()
			local nextState, result = W.step(CONFIG, state, input(0 / 0, { Health = 1 }))
			expect(result.Lines).toEqual({})
			expect(nextState.TerrainUntil).toBe(state.TerrainUntil)
			local _, inf = W.step(CONFIG, state, input(math.huge, { Health = 1 }))
			expect(inf.Lines).toEqual({})
		end)

		t.test("입력 상태 표를 바꾸지 않는다(새 표를 돌려준다)", function()
			local state = W.newState()
			local before = deepCopy(state)
			local next1 = W.step(
				config(nil, true),
				state,
				input(10, { Health = 1, TerrainThreat = true, MissileCount = 1, MissileAt = 10 })
			)
			expect(state).toEqual(before)
			expect(next1 ~= state).toBe(true)
			expect(next1.Announced ~= state.Announced).toBe(true)
		end)
	end)

	t.describe("문구 줄과 소리 하나(우선순위)", function()
		local function allActive(now, extra)
			local add = { Health = 10, MissileCount = 2, MissileAt = now, TerrainThreat = true, FlareCount = 0 }
			for key, value in extra or {} do
				add[key] = value
			end
			return input(now, add)
		end

		t.test("경고가 겹치면 문구는 모두 Order 순서로 나온다", function()
			-- 플레어 소진은 '순간'에만 켜지므로 먼저 개수가 있는 상태를 한 번 거친다
			local cfg = config(nil, true)
			local state = W.step(cfg, W.newState(), input(9, { FlareCount = 3 }))
			local _, result = W.step(cfg, state, allActive(10))
			expect(kindsOf(result)).toEqual({ "MissileApproach", "TerrainPullUp", "HullDamage", "FlareEmpty" })
			expect(result.Lines[1].TextId).toBe("MissileApproach")
			for _, line in result.Lines do
				expect(Strings.AircraftWarning[line.TextId]).never.toBeNil()
			end
			-- Order 를 바꾸면 줄 순서도 따라간다
			local swapped = config(function(c)
				c.Kinds.FlareEmpty.Order = 0
			end, true)
			state = W.step(swapped, W.newState(), input(9, { FlareCount = 3 }))
			_, result = W.step(swapped, state, allActive(10))
			expect(kindsOf(result)[1]).toBe("FlareEmpty")
		end)

		t.test(
			"소리는 하나: 소리를 쓸 수 있는 활성 경고 중 Order 가 가장 작은 것이 소유자다(Play 도 그 하나뿐)",
			function()
				local cfg = config(nil, true)
				local state = W.step(cfg, W.newState(), input(9, { FlareCount = 3 }))
				local _, result = W.step(cfg, state, allActive(10))
				expect(result.Owner).toBe("MissileApproach")
				expect(result.Play).toBe("MissileApproach")
				expect(result.Stop).toBeNil()
				-- 우선순위를 바꾸면 소유자가 바뀐다(Config 우선순위가 소리를 정한다)
				local swapped = config(function(c)
					c.Kinds.HullDamage.Order = 0
				end, true)
				state = W.step(swapped, W.newState(), input(9, { FlareCount = 3 }))
				_, result = W.step(swapped, state, allActive(10))
				expect(result.Owner).toBe("HullDamage")
				expect(result.Play).toBe("HullDamage")
			end
		)

		t.test(
			"높은 우선순위 경고가 해제되면 다음 경고로 소리가 넘어간다(Stop 이전·Play 새로 함께)",
			function()
				local cfg = config(nil, true)
				local state, result = W.step(cfg, W.newState(), allActive(10, { FlareCount = 3 }))
				expect(result.Owner).toBe("MissileApproach")
				-- 미사일이 사라짐: 지형이 이어받는다
				state, result = W.step(cfg, state, allActive(10.5, { MissileCount = 0, FlareCount = 3 }))
				expect(result.Owner).toBe("TerrainPullUp")
				expect(result.Stop).toBe("MissileApproach")
				expect(result.Play).toBe("TerrainPullUp")
				-- 모두 사라짐: 멈추기만
				state, result = W.step(cfg, state, input(30, { FlareCount = 3 }))
				expect(result.Owner).toBeNil()
				expect(result.Stop).toBe("TerrainPullUp")
				expect(result.Play).toBeNil()
				expect(state.SoundKind).toBeNil()
			end
		)

		t.test(
			"같은 소유자는 RepeatSeconds 마다만 다시 소리를 낸다(그 사이에는 Play 없음)",
			function()
				local cfg = config(nil, true)
				local interval = CONFIG.Kinds.MissileApproach.RepeatSeconds
				local state, result = W.step(cfg, W.newState(), input(10, { MissileCount = 1, MissileAt = 10 }))
				expect(result.Play).toBe("MissileApproach")
				state, result = W.step(
					cfg,
					state,
					input(10 + interval - 0.01, { MissileCount = 1, MissileAt = 10 + interval - 0.01 })
				)
				expect(result.Play).toBeNil()
				expect(result.Owner).toBe("MissileApproach")
				state, result =
					W.step(cfg, state, input(10 + interval, { MissileCount = 1, MissileAt = 10 + interval }))
				expect(result.Play).toBe("MissileApproach")
				state, result =
					W.step(cfg, state, input(10 + interval + 0.1, { MissileCount = 1, MissileAt = 10 + interval }))
				expect(result.Play).toBeNil()
			end
		)

		t.test(
			"SoundId 가 비어 있으면 문구만 나온다: 소유자·Play·Stop 이 없다(오류도 없다)",
			function()
				local state = W.step(CONFIG, W.newState(), input(9, { FlareCount = 3 }))
				local _, result = W.step(CONFIG, state, allActive(10))
				expect(#result.Lines).toBe(4)
				expect(result.Owner).toBeNil()
				expect(result.Play).toBeNil()
				expect(result.Stop).toBeNil()
			end
		)

		t.test("잘못된 SoundId(이상한 주소)도 소리 없음으로 본다", function()
			local cfg = config(function(c)
				c.Kinds.MissileApproach.SoundId = "http://example.com/x.wav"
				c.Kinds.TerrainPullUp.SoundId = "   "
			end)
			local _, result = W.step(cfg, W.newState(), allActive(10, { FlareCount = NIL }))
			expect(result.Owner).toBeNil()
			expect(#result.Lines >= 3).toBe(true)
		end)

		t.test(
			"소리가 없는 높은 우선순위 경고가 소리가 있는 낮은 우선순위 경고를 막지 않는다",
			function()
				local cfg = config(function(c)
					c.Kinds.TerrainPullUp.SoundId = "555"
				end)
				local _, result = W.step(cfg, W.newState(), allActive(10, { FlareCount = NIL }))
				expect(kindsOf(result)[1]).toBe("MissileApproach") -- 문구는 미사일이 먼저
				expect(result.Owner).toBe("TerrainPullUp") -- 소리는 소리가 있는 지형
				expect(result.Play).toBe("TerrainPullUp")
			end
		)

		t.test(
			"한 번만 내는 경고(RepeatSeconds 0)는 켜질 때 한 번만 소리를 내고, 켜진 채 소유자가 바뀌었다 돌아와도 다시 내지 않는다",
			function()
				local cfg = config(nil, true)
				local state, result = W.step(cfg, W.newState(), input(9, { FlareCount = 3 }))
				state, result = W.step(cfg, state, input(10, { FlareCount = 0 }))
				expect(result.Owner).toBe("FlareEmpty")
				expect(result.Play).toBe("FlareEmpty")
				state, result = W.step(cfg, state, input(10.5, { FlareCount = 0 }))
				expect(result.Play).toBeNil() -- 반복 없음
				-- 더 급한 경고가 끼어들었다 사라진다: 플레어 소진은 아직 켜져 있지만 소리는 다시 내지 않는다
				state, result = W.step(cfg, state, input(11, { FlareCount = 0, Health = 1 }))
				expect(result.Owner).toBe("HullDamage")
				expect(result.Stop).toBe("FlareEmpty")
				state, result = W.step(cfg, state, input(11.5, { FlareCount = 0 }))
				expect(result.Owner).toBe("FlareEmpty")
				expect(result.Play).toBeNil()
				-- 꺼졌다가 다시 소진되면 다시 낸다
				state, result = W.step(cfg, state, input(12 + CONFIG.FlareEmpty.OnceSeconds, { FlareCount = 0 }))
				expect(kindsOf(result)).toEqual({})
				state, result = W.step(cfg, state, input(40, { FlareCount = 4 }))
				state, result = W.step(cfg, state, input(41, { FlareCount = 0 }))
				expect(result.Play).toBe("FlareEmpty")
			end
		)
	end)

	t.describe("미사일 보고·전송 판단·수신 검증", function()
		local function missile(x, y, z)
			return { Position = { x = x, y = y, z = z } }
		end
		local ORIGIN = { x = 0, y = 100, z = 0 }

		t.test(
			"반경 안(경계 포함)의 쫓는 미사일만 세고 가장 가까운 거리를 알린다",
			function()
				local radius = CONFIG.Missile.Radius
				local report = W.missileReport(CONFIG, ORIGIN, {
					missile(0, 100, -300),
					missile(radius, 100, 0), -- 경계
					missile(radius + 0.5, 100, 0),
					missile(0, 100, 900),
				})
				expect(report.Active).toBe(true)
				expect(report.Count).toBe(3)
				expect(report.Nearest).toBeNear(300, 1e-6)
				local none = W.missileReport(CONFIG, ORIGIN, {})
				expect(none.Active).toBe(false)
				expect(none.Count).toBe(0)
				expect(none.Nearest).toBeNil()
				local far = W.missileReport(CONFIG, ORIGIN, { missile(radius + 100, 100, 0) })
				expect(far.Active).toBe(false)
			end
		)

		t.test("위치가 이상한 미사일·기체 위치는 세지 않는다", function()
			local report =
				W.missileReport(CONFIG, ORIGIN, { missile(0 / 0, 0, 0), { Position = nil }, missile(10, 100, 0) })
			expect(report.Count).toBe(1)
			local bad = W.missileReport(CONFIG, { x = 0 / 0, y = 0, z = 0 }, { missile(1, 1, 1) })
			expect(bad.Active).toBe(false)
		end)

		t.test(
			"보낼지: 처음엔 켜졌을 때만, 켜짐/꺼짐·개수가 바뀌면 보내고, 켜진 채로는 ResendSeconds 마다",
			function()
				local resend = CONFIG.Missile.ResendSeconds
				local on1 = { Active = true, Count = 1, Nearest = 500 }
				local on2 = { Active = true, Count = 2, Nearest = 400 }
				local off = { Active = false, Count = 0, Nearest = nil }
				expect(W.shouldSend(CONFIG, nil, off, 10)).toBe(false) -- 꺼진 채 시작하면 보낼 것이 없다
				expect(W.shouldSend(CONFIG, nil, on1, 10)).toBe(true)
				local last = { Active = true, Count = 1, SentAt = 10 }
				expect(W.shouldSend(CONFIG, last, on1, 10.5)).toBe(false)
				expect(W.shouldSend(CONFIG, last, on1, 10 + resend - 0.01)).toBe(false)
				expect(W.shouldSend(CONFIG, last, on1, 10 + resend)).toBe(true)
				expect(W.shouldSend(CONFIG, last, on2, 10.1)).toBe(true) -- 개수 변화
				expect(W.shouldSend(CONFIG, last, off, 10.1)).toBe(true) -- 해제는 바로
				local lastOff = { Active = false, Count = 0, SentAt = 10 }
				expect(W.shouldSend(CONFIG, lastOff, off, 100)).toBe(false) -- 꺼진 뒤에는 반복하지 않는다
			end
		)

		t.test(
			"보내는 값과 받은 값 검증: 정상은 개수·거리, 모양이 틀리면 nil, 개수는 MaxCount 로 자른다",
			function()
				local payload = W.missilePayload({ Active = true, Count = 3, Nearest = 640 }, 77)
				expect(payload).toEqual({ Count = 3, Nearest = 640, ServerTime = 77 })
				local count, nearest = W.parseMissile(CONFIG, payload)
				expect(count).toBe(3)
				expect(nearest).toBe(640)
				local cleared = W.parseMissile(CONFIG, { Count = 0 })
				expect(cleared).toBe(0)
				expect((W.parseMissile(CONFIG, { Count = 1e9 }))).toBe(CONFIG.Missile.MaxCount)
				expect((W.parseMissile(CONFIG, { Count = 2.9 }))).toBe(2)
				for _, bad in
					{ "x", 5, true, {}, { Count = "3" }, { Count = -1 }, { Count = 0 / 0 }, { Count = math.huge } }
				do
					expect((W.parseMissile(CONFIG, bad))).toBeNil()
				end
				local _, noDistance = W.parseMissile(CONFIG, { Count = 1, Nearest = -5 })
				expect(noDistance).toBeNil()
			end
		)
	end)

	t.describe("지형 접근: 표본 지점·검사 대상·위협 판단(읽은 지면 높이로)", function()
		local DESCEND = { x = 0, y = -60, z = -150 }
		local LEVEL = { x = 0, y = 0, z = -150 }

		t.test(
			"표본: 지금 + SampleStep 간격으로 LookAheadSeconds 앞까지, 속도 벡터대로 이동한 위치",
			function()
				local samples = W.terrainSamples(CONFIG, { x = 10, y = 200, z = 20 }, { x = 30, y = -10, z = -60 })
				expect(#samples).toBe(1 + math.floor(CONFIG.Terrain.LookAheadSeconds / CONFIG.Terrain.SampleStep))
				expect(samples[1]).toEqual({ T = 0, X = 10, Y = 200, Z = 20 })
				expect(samples[3].T).toBeNear(1, 1e-9)
				expect(samples[3].X).toBeNear(40, 1e-9)
				expect(samples[3].Y).toBeNear(190, 1e-9)
				expect(samples[3].Z).toBeNear(-40, 1e-9)
				expect(samples[#samples].T).toBeNear(CONFIG.Terrain.LookAheadSeconds, 1e-9)
			end
		)

		t.test(
			"표본: 예상 거리가 MaxLookAheadStuds 를 넘는 지점은 뺀다(빠를수록 짧게 본다). 이상한 값은 빈 목록",
			function()
				local fast = W.terrainSamples(CONFIG, { x = 0, y = 500, z = 0 }, { x = 0, y = 0, z = -450 })
				for _, sample in fast do
					expect(math.abs(sample.Z) <= CONFIG.Terrain.MaxLookAheadStuds + 1e-6).toBe(true)
				end
				expect(#fast < 1 + math.floor(CONFIG.Terrain.LookAheadSeconds / CONFIG.Terrain.SampleStep)).toBe(true)
				expect(#fast).toBe(5) -- 450 × 2.0 = 900 까지
				expect(W.terrainSamples(CONFIG, { x = 0 / 0, y = 0, z = 0 }, LEVEL)).toEqual({})
				expect(W.terrainSamples(CONFIG, { x = 0, y = 0, z = 0 }, { x = 0, y = math.huge, z = 0 })).toEqual({})
				expect(W.terrainSamples(CONFIG, nil, LEVEL)).toEqual({})
			end
		)

		t.test(
			"레이 범위: 시작 = 기준면 + 비행 최고 고도 + 여유, 바닥 = 기준면 + 비행 최저 고도 (하드코딩 고도가 아니다)",
			function()
				local extent = W.rayExtent(CONFIG, AircraftConfig.Altitude, 20)
				expect(extent.TopY).toBe(20 + AircraftConfig.Altitude.MaxHeight + CONFIG.Terrain.RayTopMargin)
				expect(extent.FloorY).toBe(20 + AircraftConfig.Altitude.MinHeight)
				expect(extent.Length).toBe(extent.TopY - extent.FloorY + CONFIG.Terrain.RayBottomMargin)
				-- 기준면이 바뀌면 같이 움직인다
				local moved = W.rayExtent(CONFIG, AircraftConfig.Altitude, 120)
				expect(moved.TopY - extent.TopY).toBe(100)
				expect(moved.FloorY - extent.FloorY).toBe(100)
				-- 가장 높은 지형·건물(최고 고도 600 이하)보다 시작점이 위다
				expect(extent.TopY > 20 + AircraftConfig.Altitude.MaxHeight).toBe(true)
			end
		)

		t.test(
			"검사 대상: 고정익·공중·MinSpeed 이상·착륙장치를 직접 내리지 않았을 때만",
			function()
				local base = { FlightModel = "FixedWing", Grounded = false, Speed = 120, GearDown = false }
				local function eligible(change)
					local value = deepCopy(base)
					for key, v in change do
						if v == NIL then
							value[key] = nil
						else
							value[key] = v
						end
					end
					return W.terrainEligible(CONFIG, value)
				end
				expect(eligible({})).toBe(true)
				expect(eligible({ FlightModel = "Rotary" })).toBe(false)
				expect(eligible({ FlightModel = NIL })).toBe(false)
				expect(eligible({ Grounded = true })).toBe(false)
				expect(eligible({ Grounded = NIL })).toBe(true) -- 지상 여부를 모르면 본다(지금 바닥 여유가 따로 막는다)
				expect(eligible({ Speed = CONFIG.Terrain.MinSpeed - 0.1 })).toBe(false)
				expect(eligible({ Speed = CONFIG.Terrain.MinSpeed })).toBe(true)
				expect(eligible({ Speed = NIL })).toBe(false)
				expect(eligible({ Speed = 0 / 0 })).toBe(false)
				expect(eligible({ GearDown = true })).toBe(false) -- 착륙 접근
				local gearOk = config(function(c)
					c.Terrain.InhibitWhenGearDown = false
				end)
				expect(
					W.terrainEligible(
						gearOk,
						{ FlightModel = "FixedWing", Grounded = false, Speed = 120, GearDown = true }
					)
				).toBe(true)
				local off = config(function(c)
					c.Kinds.TerrainPullUp.Enabled = false
				end)
				expect(W.terrainEligible(off, deepCopy(base))).toBe(false)
			end
		)

		-- 지형 함수 ground(x, z) 로 읽은 높이를 표본에 채워 위협을 판단한다
		local function threat(position, velocity, ground, options)
			options = options or {}
			local samples = W.terrainSamples(CONFIG, position, velocity)
			local grounds = {}
			for _, sample in samples do
				table.insert(grounds, { T = sample.T, Y = sample.Y, Ground = ground(sample.X, sample.Z) })
			end
			return W.terrainThreat(
				CONFIG,
				{ HalfHeight = options.half or 5, FloorY = options.floor or -8, Samples = grounds }
			)
		end

		t.test("평평한 땅 위 수평 비행·상승·고고도는 위협이 아니다", function()
			local flat = function()
				return 0
			end
			expect(threat({ x = 0, y = 120, z = 0 }, LEVEL, flat).Threat).toBe(false)
			expect(threat({ x = 0, y = 120, z = 0 }, { x = 0, y = 40, z = -150 }, flat).Threat).toBe(false)
			local result = threat({ x = 0, y = 120, z = 0 }, LEVEL, flat)
			expect(result.TimeToImpact).toBeNil()
			expect(result.ClearanceNow).toBeNear(115, 1e-9)
		end)

		t.test(
			"앞에 산이 있으면 위협이다: 충돌 예상 시간 = 처음 위험해지는 표본 시각, 산이 멀면 아직 아니다",
			function()
				-- z = -300 보다 앞(더 음수)에서 높이 300 의 산
				local mountain = function(_, z)
					return if z < -300 then 300 else 0
				end
				local result = threat({ x = 0, y = 150, z = 0 }, LEVEL, mountain)
				expect(result.Threat).toBe(true)
				expect(result.TimeToImpact).toBeNear(2.5, 1e-9) -- z = -375: 산 윗면 300 + 여유 15 > 기체 바닥 145
				local far = function(_, z)
					return if z < -2000 then 300 else 0
				end
				expect(threat({ x = 0, y = 150, z = 0 }, LEVEL, far).Threat).toBe(false) -- 예상 구간(−600) 안에는 산이 없다
			end
		)

		t.test(
			"같은 비행 경로라도 지형 높이가 바뀌면 판단이 바뀐다(하드코딩 고도 없음 — 새 높이 지형 기준)",
			function()
				-- 기체 바닥 높이 145(중심 150 - 반높이 5)로 수평 비행. 평평한 지형은 높이와 상관없이 위협이 아니다(여유가 줄어들지 않는다).
				local position, velocity = { x = 0, y = 150, z = 0 }, LEVEL
				for _, height in { 0, 60, 100, 134, 140, 200 } do
					local ground = function()
						return height
					end
					expect(threat(position, velocity, ground).Threat).toBe(false)
				end
				-- 앞쪽(z < -200)에 높이 h 의 능선이 있는 지형: 능선 위 예상 여유 = 145 - h. MinClearance(15) 미만이 되는 h > 130 부터 위협이다.
				local clearance = CONFIG.Terrain.MinClearance
				local function ridge(height)
					return function(_, z)
						return if z < -200 then height else 0
					end
				end
				for _, height in { 0, 60, 100, 145 - clearance } do
					expect(threat(position, velocity, ridge(height)).Threat).toBe(false)
				end
				for _, height in { 145 - clearance + 1, 140, 200, 400 } do
					expect(threat(position, velocity, ridge(height)).Threat).toBe(true)
				end
				-- 같은 능선 높이라도 기체가 그만큼 더 높이 날면(바닥 높이가 달라지면) 안전해진다 — 고도는 읽은 지면과의 차이로만 본다
				expect(threat({ x = 0, y = 250, z = 0 }, velocity, ridge(140)).Threat).toBe(false)
			end
		)

		t.test(
			"급강하는 위협이다(하강률): 지금 여유가 충분해도 예상 구간 안에서 지면에 닿는다",
			function()
				local flat = function()
					return 0
				end
				local result = threat({ x = 0, y = 150, z = 0 }, DESCEND, flat)
				expect(result.Threat).toBe(true)
				-- 바닥 = 150 - 5 - 60t. 여유 < 15 가 되는 첫 표본: 145 - 60t < 15 → t > 2.17 → 2.5
				expect(result.TimeToImpact).toBeNear(2.5, 1e-9)
				-- 완만한 하강(초당 10 studs)은 예상 구간(4초) 안에 닿지 않는다
				expect(threat({ x = 0, y = 150, z = 0 }, { x = 0, y = -10, z = -150 }, flat).Threat).toBe(false)
			end
		)

		t.test(
			"저공 수평 비행·이륙 직후 상승은 위협이 아니다(지면에 다가가는 것이 아니다)",
			function()
				local flat = function()
					return 0
				end
				-- 바닥 여유 10(MinClearance 15 미만이지만 줄어들지 않는다)
				expect(threat({ x = 0, y = 15, z = 0 }, LEVEL, flat).Threat).toBe(false)
				-- 이륙 직후: 여유 10 에서 상승
				expect(threat({ x = 0, y = 15, z = 0 }, { x = 0, y = 20, z = -100 }, flat).Threat).toBe(false)
			end
		)

		t.test(
			"지금 바닥 여유가 GroundedClearance 이하면 이착륙·활주로 보고 위협이 아니다",
			function()
				local mountain = function(_, z)
					return if z < -100 then 400 else 0
				end
				local result = threat({ x = 0, y = 5 + CONFIG.Terrain.GroundedClearance, z = 0 }, LEVEL, mountain)
				expect(result.Threat).toBe(false)
				expect(result.ClearanceNow).toBeNear(CONFIG.Terrain.GroundedClearance, 1e-9)
				local above = threat({ x = 0, y = 5 + CONFIG.Terrain.GroundedClearance + 1, z = 0 }, LEVEL, mountain)
				expect(above.Threat).toBe(true)
			end
		)

		t.test(
			"레이가 못 맞춘 곳(스트리밍 밖·바다)은 비행 최저 높이를 지면으로 본다",
			function()
				local nothing = function()
					return nil
				end
				-- 바닥 FloorY = -8: 높이 200 비행은 안전
				expect(threat({ x = 0, y = 200, z = 0 }, LEVEL, nothing).Threat).toBe(false)
				-- 바다 위 급강하는 FloorY 에서 위협(바닥 아래로 내려가면 서버가 위반으로 멈춘다)
				local result = threat({ x = 0, y = 80, z = 0 }, DESCEND, nothing)
				expect(result.Threat).toBe(true)
				-- 지면이 FloorY 보다 낮게 읽혀도(바다 밑) FloorY 아래로는 안 본다
				local seabed = function()
					return -40
				end
				expect(threat({ x = 0, y = 200, z = 0 }, LEVEL, seabed).ClearanceNow).toBeNear(200 - 5 - -8, 1e-9)
			end
		)

		t.test("표본이 없거나 값이 이상하면 위협이 아니다", function()
			expect(W.terrainThreat(CONFIG, { HalfHeight = 5, FloorY = -8, Samples = {} }).Threat).toBe(false)
			expect(
				W.terrainThreat(CONFIG, { HalfHeight = 0 / 0, FloorY = -8, Samples = { { T = 0, Y = 100 } } }).Threat
			).toBe(false)
			expect(W.terrainThreat(CONFIG, { HalfHeight = 5, FloorY = -8, Samples = { { T = 0, Y = 0 / 0 } } }).Threat).toBe(
				false
			)
			local bad =
				{ { T = 0, Y = 100, Ground = 0 }, { T = 1, Y = 0 / 0, Ground = 0 }, { T = 2, Y = -500, Ground = 0 } }
			expect(W.terrainThreat(CONFIG, { HalfHeight = 5, FloorY = -8, Samples = bad }).TimeToImpact).toBe(2) -- 이상한 표본은 건너뛴다
		end)
	end)
end
