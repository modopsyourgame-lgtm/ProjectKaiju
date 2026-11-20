--!nonstrict
-- D-394 전투기·폭격기 플레어의 순수 규칙(Logic/Flare)과 설정(Config.Flare) 스펙.
-- 사양(사용자 요청 2026-11-20): 키 하나(모바일 버튼)로 플레어를 쏜다. 기체당 개수(Config)·재사용 대기(Config)·남은 개수 표시. 재소환·재보급 때 채워진다.
--   효과: 기체를 쫓는 유도 미사일의 추적을 확률(Config)로 끊는다. 탐색기 종류(적외선/레이더)가 데이터에 있으면 적외선만, 없으면 모든 유도 미사일. 모습: 밝은 주황빛 점들이 연기 꼬리를 남기며 2~3초 안에 사라진다(동시 상한·풀).
-- 확인하는 것: 개수·대기·거절 코드·불변 상태·표시 값과 문구·미사일 고르기(반경 경계·난수 주입·확률 0/1·탐색기 종류)·연출 수신자·설정 구조(전투기/폭격기 로스터 전체·키 충돌 없음·호출 제한).
-- 확인하지 못하는 것: 실제 화면 모양·감각 → PROGRESS.md 의 사용자 직접 확인 목록.
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local Flare = t.load("shared/Logic/Flare")
	local Cfg = t.load("shared/Config/Flare")
	local Strings = t.load("shared/Config/Strings")

	local FIGHTER, BOMBER = "Mil_Fighter_T1", "Mil_Bomber_T1"

	local function clone(section, patch)
		local copy = table.clone(section)
		for key, value in patch or {} do
			copy[key] = value
		end
		return copy
	end

	-- 순서대로 값을 돌려주는 난수(roll)
	local function sequence(values)
		local index = 0
		return function()
			index += 1
			return values[math.min(index, #values)]
		end
	end

	local function missile(id, x, y, z, weaponId)
		return { Id = id, Position = { x = x, y = y, z = z }, WeaponId = weaponId }
	end

	local ORIGIN = { x = 0, y = 100, z = 0 }

	t.describe("대상 기종과 개수", function()
		t.test(
			"전투기·폭격기 기본 ID 만 대상이다(초계기·헬기·지상 차량·함선은 아니다)",
			function()
				expect(Flare.supports(Cfg, FIGHTER, nil)).toBe(true)
				expect(Flare.supports(Cfg, BOMBER, nil)).toBe(true)
				for _, id in
					{ "Mil_PatrolPlane_T1", "Mil_Heli_T1", "Mil_Tank_T1", "Mil_Apc_T1", "Mil_Destroyer_T1", "Nope" }
				do
					expect(Flare.supports(Cfg, id, nil)).toBe(false)
				end
				expect(Flare.supports(Cfg, nil, nil)).toBe(false)
				expect(Flare.supports(nil, FIGHTER, nil)).toBe(false)
			end
		)

		t.test("장비 ID 는 EquipmentBase 로 본다", function()
			expect(Flare.supports(Cfg, "Eq_Fighter_03", FIGHTER)).toBe(true)
			expect(Flare.supports(Cfg, "Eq_Bomber_10", BOMBER)).toBe(true)
			expect(Flare.supports(Cfg, "Eq_Helicopter_03", "Mil_Heli_T1")).toBe(false)
			-- 장비 기본 ID 가 있으면 그것이 우선이다(장비 ID 자체가 표에 없어도 기본이 전투기면 대상)
			expect(Flare.supports(Cfg, "Whatever", FIGHTER)).toBe(true)
		end)

		t.test("Enabled 를 끄면 어떤 기체도 대상이 아니다", function()
			expect(Flare.supports(clone(Cfg, { Enabled = false }), FIGHTER, nil)).toBe(false)
		end)

		t.test("개수는 기본 ID 의 Counts, 장비 ID 별 CountOverrides 가 있으면 그것을 쓴다", function()
			expect(Flare.countFor(Cfg, FIGHTER, nil)).toBe(Cfg.Counts[FIGHTER])
			expect(Flare.countFor(Cfg, "Eq_Bomber_10", BOMBER)).toBe(Cfg.Counts[BOMBER])
			local patched = clone(Cfg, { CountOverrides = { Eq_Fighter_03 = 4 } })
			expect(Flare.countFor(patched, "Eq_Fighter_03", FIGHTER)).toBe(4)
			expect(Flare.countFor(patched, "Eq_Fighter_04", FIGHTER)).toBe(Cfg.Counts[FIGHTER])
			expect(Flare.countFor(Cfg, "Mil_Heli_T1", nil)).toBeNil()
		end)

		t.test("새 상태는 가득이고 바로 쏠 수 있다(ReadyAt 0)", function()
			local state = Flare.newState(Cfg, FIGHTER, nil)
			expect(state).toEqual({ Count = Cfg.Counts[FIGHTER], Max = Cfg.Counts[FIGHTER], ReadyAt = 0 })
			expect(Flare.newState(Cfg, "Mil_Tank_T1", nil)).toBeNil()
		end)
	end)

	t.describe("쏘기·재사용 대기·재보급", function()
		local function state(count, readyAt)
			return { Count = count, Max = 5, ReadyAt = readyAt or 0 }
		end

		t.test("쏘면 개수 -1, ReadyAt = 지금 + Cooldown. 원래 상태 표는 바뀌지 않는다", function()
			local before = state(5)
			local code, after = Flare.tryLaunch(Cfg, before, 100)
			expect(code).toBe("Ok")
			expect(after).toEqual({ Count = 4, Max = 5, ReadyAt = 100 + Cfg.Cooldown })
			expect(before).toEqual({ Count = 5, Max = 5, ReadyAt = 0 })
		end)

		t.test(
			"재사용 대기 중이면 Cooldown 으로 거절하고 상태는 그대로다. 정확히 끝나는 순간은 쏠 수 있다",
			function()
				local before = state(3, 100 + Cfg.Cooldown)
				local code, after = Flare.tryLaunch(Cfg, before, 100 + Cfg.Cooldown - 0.01)
				expect(code).toBe("Cooldown")
				expect(after).toBe(before)
				expect((Flare.tryLaunch(Cfg, before, 100 + Cfg.Cooldown))).toBe("Ok")
			end
		)

		t.test(
			"개수가 0 이면 Empty(대기가 끝났어도). 개수 검사가 대기 검사보다 앞선다",
			function()
				local code, after = Flare.tryLaunch(Cfg, state(0), 1000)
				expect(code).toBe("Empty")
				expect(after.Count).toBe(0)
				expect((Flare.tryLaunch(Cfg, state(0, 5000), 1000))).toBe("Empty")
			end
		)

		t.test("개수만큼 쏘면 정확히 그만큼 성공하고 그 뒤는 Empty", function()
			local current = Flare.newState(Cfg, FIGHTER, nil)
			local now = 10
			local okCount = 0
			for _ = 1, Cfg.Counts[FIGHTER] + 3 do
				local code
				code, current = Flare.tryLaunch(Cfg, current, now)
				if code == "Ok" then
					okCount += 1
				end
				now += Cfg.Cooldown
			end
			expect(okCount).toBe(Cfg.Counts[FIGHTER])
			expect(current.Count).toBe(0)
		end)

		t.test("재보급은 개수만 가득 채우고 재사용 대기는 그대로 둔다", function()
			local refilled = Flare.refill({ Count = 1, Max = 7, ReadyAt = 55 })
			expect(refilled).toEqual({ Count = 7, Max = 7, ReadyAt = 55 })
		end)

		t.test("남은 대기는 0 이상이다", function()
			expect(Flare.cooldownLeft(state(1, 10), 4)).toBe(6)
			expect(Flare.cooldownLeft(state(1, 10), 99)).toBe(0)
		end)
	end)

	t.describe("화면 표시 값과 문구", function()
		local function display(count, readyAt, now, id, base)
			return Flare.display(Cfg, id or FIGHTER, base, count, readyAt, now or 100)
		end

		t.test("서버 값이 아직 없으면 가득·대기 없음(쏠 수 있음)으로 본다", function()
			local d = display(nil, nil)
			expect(d).toEqual({
				Supported = true,
				Count = Cfg.Counts[FIGHTER],
				Max = Cfg.Counts[FIGHTER],
				Cooldown = 0,
				Ready = true,
				Empty = false,
			})
		end)

		t.test("대상 기종이 아니면 Supported = false", function()
			expect(display(3, 0, 100, "Mil_Tank_T1").Supported).toBe(false)
			expect(display(3, 0, 100, "Mil_Tank_T1").Ready).toBe(false)
		end)

		t.test("개수·대기: 대기 중이면 Ready 아님, 0 개면 Empty", function()
			local cooling = display(4, 100 + 1.2, 100)
			expect(cooling.Count).toBe(4)
			expect(cooling.Cooldown).toBeNear(1.2, 1e-9)
			expect(cooling.Ready).toBe(false)
			expect(cooling.Empty).toBe(false)
			local empty = display(0, 0, 100)
			expect(empty.Empty).toBe(true)
			expect(empty.Ready).toBe(false)
			local ready = display(2, 100, 100)
			expect(ready.Ready).toBe(true)
			expect(ready.Cooldown).toBe(0)
		end)

		t.test(
			"이상한 서버 값은 범위 안으로 자른다(개수 최대 초과·음수·먼 미래 시각·NaN)",
			function()
				expect(display(999, 0).Count).toBe(Cfg.Counts[FIGHTER])
				expect(display(-4, 0).Count).toBe(0)
				expect(display(3, 100 + 9999).Cooldown).toBe(Cfg.Cooldown)
				expect(display(0 / 0, 0 / 0).Count).toBe(Cfg.Counts[FIGHTER])
				expect(display("x", "y").Cooldown).toBe(0)
			end
		)

		t.test("문구: PC 는 키 이름이 앞에 붙고 터치는 붙지 않는다", function()
			local s = Strings.Flare
			local ready = display(7, 0)
			local cooling = display(7, 100 + 1.5)
			local empty = display(0, 0)
			expect(Flare.label(s, ready, false, "C")).toBe("[C] 플레어 7")
			expect(Flare.label(s, cooling, false, "C")).toBe("[C] 플레어 7 · 1.5초")
			expect(Flare.label(s, empty, false, "C")).toBe("[C] 플레어 없음")
			expect(Flare.label(s, ready, true, "C")).toBe("플레어\n7")
			expect(Flare.label(s, cooling, true, "C")).toBe("플레어\n7 · 1.5")
			expect(Flare.label(s, empty, true, "C")).toBe("플레어\n없음")
		end)
	end)

	t.describe("탐색기 종류", function()
		t.test("데이터에 탐색기 종류가 없으면 모든 유도 미사일이 대상이다", function()
			expect(next(Cfg.SeekerKinds)).toBeNil()
			expect(Flare.seekerOf(Cfg, "VWpn_AirMissile_T1")).toBe("Unknown")
			expect(Flare.affects(Cfg, "VWpn_AirMissile_T1")).toBe(true)
			expect(Flare.affects(Cfg, "VWpn_Missile_T1")).toBe(true)
			expect(Flare.affects(Cfg, nil)).toBe(true)
		end)

		t.test(
			"종류가 적힌 무기는 AffectedSeeker(적외선)만 속고, 적히지 않은 무기는 그대로 속는다",
			function()
				local patched = clone(Cfg, {
					SeekerKinds = { VWpn_AirMissile_T1 = "Infrared", VWpn_Missile_T1 = "Radar" },
				})
				expect(Flare.seekerOf(patched, "VWpn_AirMissile_T1")).toBe("Infrared")
				expect(Flare.affects(patched, "VWpn_AirMissile_T1")).toBe(true)
				expect(Flare.affects(patched, "VWpn_Missile_T1")).toBe(false)
				expect(Flare.affects(patched, "VWpn_ShipMissile_T1")).toBe(true)
				-- 모르는 종류 문자열은 '없음'으로 본다
				local junk = clone(Cfg, { SeekerKinds = { VWpn_AirMissile_T1 = "Magic" } })
				expect(Flare.seekerOf(junk, "VWpn_AirMissile_T1")).toBe("Unknown")
			end
		)

		t.test(
			"이 저장소의 무기 데이터에는 탐색기 종류 필드가 없다(생기면 SeekerKinds 연결을 고쳐야 한다)",
			function()
				local Weapons = t.load("shared/Data/VehicleWeapons")
				local Vehicles = t.load("shared/Data/Vehicles")
				local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
				local function hasSeekerField(tbl)
					for key, value in tbl do
						local name = string.lower(tostring(key))
						if string.find(name, "seeker", 1, true) or string.find(name, "infrared", 1, true) then
							return true
						end
						if type(value) == "table" and hasSeekerField(value) then
							return true
						end
					end
					return false
				end
				expect(hasSeekerField(Weapons.Info)).toBe(false)
				expect(hasSeekerField(Vehicles.Info)).toBe(false)
				expect(hasSeekerField(VehicleWeapons)).toBe(false)
			end
		)
	end)

	t.describe("쫓는 미사일 고르기(pickBroken)", function()
		local function pick(cfg, missiles, roll, origin)
			return Flare.pickBroken(cfg, origin or ORIGIN, missiles, roll)
		end

		t.test(
			"BreakChance 1 이면 반경 안 미사일은 모두 끊긴다(굴림은 미사일마다 한 번)",
			function()
				local cfg = clone(Cfg, { Effect = clone(Cfg.Effect, { BreakChance = 1 }) })
				local result = pick(
					cfg,
					{ missile(1, 0, 100, -300), missile(2, 100, 100, 0), missile(3, 0, 50, 50) },
					sequence({ 0.999 })
				)
				expect(result.Broken).toEqual({ 1, 2, 3 })
				expect(result.Kept).toEqual({})
				expect(result.Rolled).toBe(3)
			end
		)

		t.test("BreakChance 0 이면 하나도 끊기지 않는다", function()
			local cfg = clone(Cfg, { Effect = clone(Cfg.Effect, { BreakChance = 0 }) })
			local result = pick(cfg, { missile(1, 0, 100, -300), missile(2, 100, 100, 0) }, sequence({ 0 }))
			expect(result.Broken).toEqual({})
			expect(result.Kept).toEqual({ 1, 2 })
			expect(result.Rolled).toBe(2)
		end)

		t.test(
			"주입한 난수 순서대로 굴린다: roll < BreakChance 이면 끊김, 같거나 크면 유지",
			function()
				local cfg = clone(Cfg, { Effect = clone(Cfg.Effect, { BreakChance = 0.5 }) })
				local result = pick(cfg, {
					missile("a", 0, 100, -10),
					missile("b", 0, 100, -20),
					missile("c", 0, 100, -30),
					missile("d", 0, 100, -40),
				}, sequence({ 0.49, 0.5, 0.9, 0 }))
				expect(result.Broken).toEqual({ "a", "d" })
				expect(result.Kept).toEqual({ "b", "c" })
			end
		)

		t.test(
			"반경 밖 미사일은 굴리지 않고 유지한다. 경계(정확히 Radius)는 안이다",
			function()
				local radius = Cfg.Effect.Radius
				local cfg = clone(Cfg, { Effect = clone(Cfg.Effect, { BreakChance = 1 }) })
				local rolls = 0
				local result = pick(cfg, { missile(1, 0, 100, -radius), missile(2, 0, 100, -radius - 0.01) }, function()
					rolls += 1
					return 0
				end)
				expect(result.Broken).toEqual({ 1 })
				expect(result.Kept).toEqual({ 2 })
				expect(rolls).toBe(1)
				expect(result.Rolled).toBe(1)
			end
		)

		t.test(
			"탐색기 종류가 레이더로 적힌 무기는 굴리지 않고 유지한다(적외선만 속는다)",
			function()
				local cfg = clone(Cfg, {
					Effect = clone(Cfg.Effect, { BreakChance = 1 }),
					SeekerKinds = { VWpn_Missile_T1 = "Radar", VWpn_AirMissile_T1 = "Infrared" },
				})
				local result = pick(cfg, {
					missile(1, 0, 100, -50, "VWpn_Missile_T1"),
					missile(2, 0, 100, -50, "VWpn_AirMissile_T1"),
					missile(3, 0, 100, -50, "VWpn_ShipMissile_T1"),
				}, sequence({ 0 }))
				expect(result.Broken).toEqual({ 2, 3 })
				expect(result.Kept).toEqual({ 1 })
				expect(result.Rolled).toBe(2)
			end
		)

		t.test("위치가 비정상인 미사일·비정상 기체 위치는 굴리지 않는다", function()
			local cfg = clone(Cfg, { Effect = clone(Cfg.Effect, { BreakChance = 1 }) })
			local bad = pick(
				cfg,
				{ { Id = 1, Position = { x = 0 / 0, y = 0, z = 0 } }, { Id = 2, Position = nil } },
				sequence({ 0 })
			)
			expect(bad.Broken).toEqual({})
			expect(bad.Kept).toEqual({ 1, 2 })
			local badOrigin = pick(cfg, { missile(1, 0, 100, -10) }, sequence({ 0 }), { x = math.huge, y = 0, z = 0 })
			expect(badOrigin.Broken).toEqual({})
			expect(badOrigin.Kept).toEqual({ 1 })
			expect(badOrigin.Rolled).toBe(0)
		end)

		t.test("미사일이 없으면 빈 결과", function()
			local result = pick(Cfg, {}, sequence({ 0 }))
			expect(result).toEqual({ Broken = {}, Kept = {}, Rolled = 0 })
		end)

		t.test(
			"설정 오류(BreakChance 가 숫자가 아님)는 조용히 넘기지 않고 오류를 낸다",
			function()
				local broken = clone(Cfg, { Effect = clone(Cfg.Effect, { BreakChance = "x" }) })
				local ok = pcall(Flare.pickBroken, broken, ORIGIN, { missile(1, 0, 100, 0) }, sequence({ 0 }))
				expect(ok).toBe(false)
			end
		)

		t.test("플레어 지점은 쏜 자리 바로 아래 DecoyDrop 만큼이다", function()
			local decoy = Flare.decoyPoint(Cfg, { x = 10, y = 200, z = -30 })
			expect(decoy).toEqual({ x = 10, y = 200 - Cfg.Effect.DecoyDrop, z = -30 })
		end)
	end)

	t.describe("연출 수신자(recipients)", function()
		t.test("Fx.Radius 안(경계 포함)의 사람만, 입력 순서의 번호로", function()
			local radius = Cfg.Fx.Radius
			local positions = {
				{ x = 0, y = 100, z = 0 },
				{ x = radius, y = 100, z = 0 },
				{ x = radius + 0.5, y = 100, z = 0 },
				{ x = 0, y = 100 + radius * 2, z = 0 },
				{ x = 0 / 0, y = 0, z = 0 },
			}
			expect(Flare.recipients(ORIGIN, positions, radius)).toEqual({ 1, 2 })
			expect(Flare.recipients(ORIGIN, positions, 0 / 0)).toEqual({})
			expect(Flare.recipients({ x = 0 / 0, y = 0, z = 0 }, positions, radius)).toEqual({})
		end)
	end)

	t.describe("Config.Flare 구조", function()
		t.test("개수·재사용 대기·확률·반경이 정상 범위다", function()
			for base in Cfg.Bases do
				local count = Cfg.Counts[base]
				expect(count).never.toBeNil()
				expect(count).toBeGreaterThan(0)
				expect(count).toBe(math.floor(count))
			end
			for base in Cfg.Counts do
				expect(Cfg.Bases[base]).toBe(true)
			end
			expect(Cfg.Cooldown).toBeGreaterThan(0)
			expect(Cfg.Effect.BreakChance).toBeGreaterThanOrEqual(0)
			expect(Cfg.Effect.BreakChance).toBeLessThanOrEqual(1)
			expect(Cfg.Effect.Radius).toBeGreaterThan(0)
			expect(Cfg.Effect.DecoyDrop).toBeGreaterThan(0)
		end)

		t.test("연출: 점은 2~3초 안에 사라지고 상한·풀·꼬리 시간이 서로 맞는다", function()
			local fx = Cfg.Fx
			expect(fx.LifetimeMin).toBeGreaterThan(0)
			expect(fx.LifetimeMax).toBeGreaterThanOrEqual(fx.LifetimeMin)
			expect(fx.LifetimeMax).toBeLessThanOrEqual(3)
			expect(fx.FadeSeconds).toBeLessThanOrEqual(fx.LifetimeMin)
			expect(fx.Smoke.Seconds).toBeLessThanOrEqual(fx.LifetimeMin)
			expect(fx.Smoke.Particle.Lifetime).toBeLessThanOrEqual(fx.Smoke.Seconds)
			expect(fx.MaxActive).toBeGreaterThanOrEqual(fx.PerLaunch)
			expect(fx.PoolMax).toBeGreaterThanOrEqual(fx.MaxActive)
			-- 밝은 주황: 빨강이 가장 세고 파랑이 가장 약하다
			expect(fx.Color[1]).toBeGreaterThan(fx.Color[2])
			expect(fx.Color[2]).toBeGreaterThan(fx.Color[3])
		end)

		t.test(
			"플레어 키는 항공기·헬기 키와 겹치지 않는 영문자 한 글자이고 호출 제한이 대기보다 넉넉하다",
			function()
				local Aircraft = t.load("shared/Config/Aircraft")
				local Helicopter = t.load("shared/Config/Helicopter")
				local Net = t.load("shared/Config/Net")
				local used = {}
				local function collect(value)
					if type(value) == "string" then
						used[value] = true
					elseif type(value) == "table" then
						for _, item in value do
							collect(item)
						end
					end
				end
				collect(Aircraft.Fighter.Keys)
				collect(Aircraft.Client.Keys)
				collect(Helicopter.Keys)
				expect(string.match(Cfg.Key, "^%u$")).never.toBeNil()
				expect(used[Cfg.Key]).toBeNil()
				local limit = Net.RateLimitOverrides["Flare.Launch"]
				expect(limit).never.toBeNil()
				expect(limit.PerSecond).toBeGreaterThanOrEqual(1 / Cfg.Cooldown)
				expect(limit.Burst).toBeGreaterThanOrEqual(1)
			end
		)

		t.test(
			"Bases 의 기본 ID 는 실제 고정익 항공기이고 로스터의 모든 전투기·폭격기 장비가 대상(개수 있음)이다",
			function()
				local Vehicles = t.load("shared/Data/Vehicles")
				for base in Cfg.Bases do
					local info = Vehicles.Info[base]
					expect(info).never.toBeNil()
					expect(info.Class).toBe("Air")
					expect(info.FlightModel).toBe("FixedWing")
				end
				local world = ServiceWorld.new({ services = {}, vehicle = true })
				local roster = world.load("Shared/Data/EquipmentRoster")
				local EquipmentData = world.load("Shared/EquipmentData")
				local counts = { Fighter = 0, Bomber = 0, Other = 0 }
				for _, entry in roster do
					if entry.Group == "Rifle" then
						continue
					end
					local info = EquipmentData.Vehicles.Info[entry.Id]
					expect(info).never.toBeNil()
					local expected = entry.Group == "Fighter" or entry.Group == "Bomber"
					expect(Flare.supports(Cfg, entry.Id, info.EquipmentBase)).toBe(expected)
					if expected then
						expect(Flare.countFor(Cfg, entry.Id, info.EquipmentBase)).toBeGreaterThan(0)
					end
					counts[if expected then entry.Group else "Other"] += 1
				end
				expect(counts.Fighter).toBeGreaterThan(0)
				expect(counts.Bomber).toBeGreaterThan(0)
				expect(counts.Other).toBeGreaterThan(0)
			end
		)
	end)
end
