--!nonstrict
-- 10a단계 FarmSite(파밍 지점 규칙) 스펙. 계약: docs/stages/stage-10a.md §3.1.
-- 사양: "맵의 집에서 파밍한다 … 파밍 지점은 일정 시간 뒤 다시 채워진다(Config)." 파밍은 민간인만, 서버가 진영·거리·지점 상태·쿨다운을 판정한다.
-- 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 스펙이 깨지지 않게). 실제 Config 는 맨 아래 한 곳에서만 확인한다.
return function(t)
	local expect = t.expect
	local FarmSite = t.load("shared/Logic/FarmSite")
	local RealFarm = t.load("shared/Config/Farm")

	local CFG = {
		Site = { Kind = "House", MaxSites = 3, MaxDistance = 28, MaxHeightGap = 14 },
		Refill = { Seconds = 300, CheckInterval = 2 },
		Player = { Cooldown = 2, NoticeInterval = 0.5 },
	}

	local function house(id, x, z)
		return { Id = id, Kind = "House", Center = { x = x, z = z } }
	end

	t.describe("sitesFromPlan: 마을 집 하나당 파밍 지점 1곳", function()
		t.test("Kind 가 House 인 건물만, Id 사전순으로 고른다", function()
			local sites = FarmSite.sitesFromPlan(CFG, {
				house("B2", 5, 6),
				{ Id = "C1", Kind = "Shop", Center = { x = 0, z = 0 } },
				house("A1", 1, 2),
			})
			expect(#sites).toBe(2)
			expect(sites[1]).toEqual({ Id = "A1", x = 1, z = 2 })
			expect(sites[2]).toEqual({ Id = "B2", x = 5, z = 6 })
		end)

		t.test("MaxSites 개까지만(Id 순으로 앞에서 자른다)", function()
			local buildings = {}
			for index = 5, 1, -1 do
				table.insert(buildings, house("H" .. index, index, 0))
			end
			local sites = FarmSite.sitesFromPlan(CFG, buildings)
			expect(#sites).toBe(3)
			expect(sites[3].Id).toBe("H3")
		end)

		t.test(
			"Id 가 문자열이 아니거나 Center 가 유한하지 않거나 Id 가 겹치는 항목은 건너뛴다",
			function()
				local sites = FarmSite.sitesFromPlan(CFG, {
					{ Id = 7, Kind = "House", Center = { x = 0, z = 0 } },
					{ Id = "N", Kind = "House", Center = { x = 0 / 0, z = 0 } },
					{ Id = "I", Kind = "House", Center = { x = math.huge, z = 0 } },
					{ Id = "M", Kind = "House" },
					house("OK", 1, 1),
					house("OK", 9, 9),
				})
				expect(#sites).toBe(1)
				expect(sites[1]).toEqual({ Id = "OK", x = 1, z = 1 })
			end
		)

		t.test("입력 표를 바꾸지 않는다·빈 계획은 빈 목록", function()
			local buildings = { house("B", 1, 1), house("A", 2, 2) }
			FarmSite.sitesFromPlan(CFG, buildings)
			expect(buildings[1].Id).toBe("B")
			expect(#FarmSite.sitesFromPlan(CFG, {})).toBe(0)
		end)

		t.test("설정 오류(Kind·MaxSites 누락)는 error", function()
			expect(function()
				FarmSite.sitesFromPlan({ Site = { MaxSites = 3 } }, {})
			end).toThrow("Kind")
			expect(function()
				FarmSite.sitesFromPlan({ Site = { Kind = "House" } }, {})
			end).toThrow("MaxSites")
			expect(function()
				FarmSite.sitesFromPlan({}, {})
			end).toThrow("Site")
		end)
	end)

	t.describe("지점 상태와 재충전(Config 시간 뒤 다시 채워진다)", function()
		t.test(
			"newState 는 Ready, take 는 now + Refill.Seconds × 배율 에 다시 채워지는 Empty 새 표",
			function()
				local ready = FarmSite.newState("H1")
				expect(ready).toEqual({ Id = "H1", Phase = "Ready", RefillAt = nil })
				local empty = FarmSite.take(CFG, ready, 1000, 1)
				expect(empty).toEqual({ Id = "H1", Phase = "Empty", RefillAt = 1300 })
				expect(ready.Phase).toBe("Ready") -- 원본 불변
				expect(FarmSite.take(CFG, ready, 1000, 0.01).RefillAt).toBeNear(1003, 1e-9)
			end
		)

		t.test("이미 Empty 여도 take 는 새 시각으로 덮어쓴다", function()
			local again = FarmSite.take(CFG, FarmSite.take(CFG, FarmSite.newState("H"), 0, 1), 50, 1)
			expect(again.RefillAt).toBe(350)
		end)

		t.test("take 의 배율이 양의 유한수가 아니면 error", function()
			for _, bad in { 0, -1, 0 / 0, math.huge } do
				expect(function()
					FarmSite.take(CFG, FarmSite.newState("H"), 0, bad)
				end).toThrow("timeScale")
			end
		end)

		t.test("refill 은 Ready 새 표", function()
			local back = FarmSite.refill(FarmSite.take(CFG, FarmSite.newState("H"), 0, 1))
			expect(back).toEqual({ Id = "H", Phase = "Ready", RefillAt = nil })
		end)

		t.test("dueIds: RefillAt 경계 포함(<= now)·Ready 는 제외·사전순", function()
			local states = {
				B = { Id = "B", Phase = "Empty", RefillAt = 100 },
				A = { Id = "A", Phase = "Empty", RefillAt = 99 },
				C = { Id = "C", Phase = "Empty", RefillAt = 100.5 },
				D = { Id = "D", Phase = "Ready" },
			}
			expect(FarmSite.dueIds(CFG, states, 100, 1)).toEqual({ "A", "B" })
		end)

		t.test(
			"dueIds: 시계가 뒤로 갔거나(RefillAt > now + 창) RefillAt 이 비었거나 이상하면 즉시 되살린다",
			function()
				local states = {
					Rewind = { Id = "Rewind", Phase = "Empty", RefillAt = 1000 + 300.5 },
					Edge = { Id = "Edge", Phase = "Empty", RefillAt = 1000 + 300 },
					Nil = { Id = "Nil", Phase = "Empty" },
					Nan = { Id = "Nan", Phase = "Empty", RefillAt = 0 / 0 },
				}
				expect(FarmSite.dueIds(CFG, states, 1000, 1)).toEqual({ "Nan", "Nil", "Rewind" })
			end
		)

		t.test("dueIds: 배율이 창(RefillAt 허용 범위)에도 적용된다", function()
			local states = { A = { Id = "A", Phase = "Empty", RefillAt = 1000 + 30 } }
			expect(#FarmSite.dueIds(CFG, states, 1000, 0.1)).toBe(0) -- 창 30 → 경계는 아직
			states.A.RefillAt = 1000 + 31
			expect(FarmSite.dueIds(CFG, states, 1000, 0.1)).toEqual({ "A" })
		end)

		t.test("dueIds: 비어 있는 표는 빈 목록", function()
			expect(#FarmSite.dueIds(CFG, {}, 0, 1)).toBe(0)
		end)
	end)

	t.describe(
		"check: 검사 순서 Invalid → WrongFaction → NotAlive → NotReady → TooFar → Cooldown → Damaged → Empty → Ok",
		function()
			local function good()
				return {
					Site = { Id = "H", Phase = "Ready" },
					Faction = "Civilian",
					Alive = true,
					Ready = true,
					Now = 100,
					LastFarmAt = nil,
					Distance = 10,
					HeightGap = 3,
					Intact = true,
				}
			end

			t.test("모두 통과하면 Ok", function()
				expect(FarmSite.check(CFG, good())).toBe("Ok")
			end)

			t.test(
				"모든 조건이 어긋난 입력에서 하나씩 고치면 계약 순서대로 코드가 나온다",
				function()
					local input = {
						Site = nil,
						Faction = "Military",
						Alive = false,
						Ready = false,
						Now = 100,
						LastFarmAt = 99.5,
						Distance = 99,
						HeightGap = 99,
						Intact = false,
					}
					local emptySite = { Id = "H", Phase = "Empty" }
					local steps = {
						{
							"Invalid",
							function()
								input.Site = emptySite
							end,
						},
						{
							"WrongFaction",
							function()
								input.Faction = "Civilian"
							end,
						},
						{
							"NotAlive",
							function()
								input.Alive = true
							end,
						},
						{
							"NotReady",
							function()
								input.Ready = true
							end,
						},
						{
							"TooFar",
							function()
								input.Distance, input.HeightGap = 0, 0
							end,
						},
						{
							"Cooldown",
							function()
								input.LastFarmAt = nil
							end,
						},
						{
							"Damaged",
							function()
								input.Intact = true
							end,
						},
						{
							"Empty",
							function()
								emptySite.Phase = "Ready"
							end,
						},
						{ "Ok", function() end },
					}
					for _, step in steps do
						expect(FarmSite.check(CFG, input)).toBe(step[1])
						step[2]()
					end
				end
			)

			t.test("Invalid: 모르는 지점(Site nil)·Now 가 유한하지 않다", function()
				local input = good()
				input.Site = nil
				expect(FarmSite.check(CFG, input)).toBe("Invalid")
				for _, bad in { 0 / 0, math.huge, -math.huge } do
					input = good()
					input.Now = bad
					expect(FarmSite.check(CFG, input)).toBe("Invalid")
				end
			end)

			t.test("진영: 민간인만(nil·군인·괴수 거절)", function()
				for _, faction in { "Military", "Monster", "civilian" } do
					local input = good()
					input.Faction = faction
					expect(FarmSite.check(CFG, input)).toBe("WrongFaction")
				end
				local input = good()
				input.Faction = nil
				expect(FarmSite.check(CFG, input)).toBe("WrongFaction")
			end)

			t.test("Alive·Ready 는 정확히 true 여야 한다", function()
				local input = good()
				input.Alive = nil
				expect(FarmSite.check(CFG, input)).toBe("NotAlive")
				input = good()
				input.Ready = nil
				expect(FarmSite.check(CFG, input)).toBe("NotReady")
			end)

			t.test(
				"TooFar: 거리·높이 경계 포함은 통과, 조금이라도 넘으면 거절, 비유한 값 거절",
				function()
					local input = good()
					input.Distance, input.HeightGap = 28, 14
					expect(FarmSite.check(CFG, input)).toBe("Ok")
					input.Distance = 28.01
					expect(FarmSite.check(CFG, input)).toBe("TooFar")
					input.Distance, input.HeightGap = 28, 14.01
					expect(FarmSite.check(CFG, input)).toBe("TooFar")
					for _, bad in { 0 / 0, math.huge } do
						input = good()
						input.Distance = bad
						expect(FarmSite.check(CFG, input)).toBe("TooFar")
						input = good()
						input.HeightGap = bad
						expect(FarmSite.check(CFG, input)).toBe("TooFar")
					end
				end
			)

			t.test(
				"Cooldown: 정확히 Cooldown 초가 지나면 통과(경계 포함), 직전까지 거절",
				function()
					local input = good()
					input.LastFarmAt = 98.01
					expect(FarmSite.check(CFG, input)).toBe("Cooldown")
					input.LastFarmAt = 98
					expect(FarmSite.check(CFG, input)).toBe("Ok")
				end
			)

			t.test(
				"Damaged: Intact 가 true 가 아니면(부서진 집) 거절하고 Empty 보다 먼저다",
				function()
					local input = good()
					input.Intact = false
					expect(FarmSite.check(CFG, input)).toBe("Damaged")
					input.Site = { Id = "H", Phase = "Empty" }
					expect(FarmSite.check(CFG, input)).toBe("Damaged")
					input.Intact = nil
					expect(FarmSite.check(CFG, input)).toBe("Damaged")
				end
			)

			t.test("Empty: 이미 뒤진 지점", function()
				local input = good()
				input.Site = { Id = "H", Phase = "Empty", RefillAt = 400 }
				expect(FarmSite.check(CFG, input)).toBe("Empty")
			end)

			t.test("설정 오류(MaxDistance 누락)는 error·입력을 바꾸지 않는다", function()
				expect(function()
					FarmSite.check({ Site = { MaxHeightGap = 1 }, Player = { Cooldown = 1 } }, good())
				end).toThrow("MaxDistance")
				local input = good()
				FarmSite.check(CFG, input)
				expect(input.Site.Phase).toBe("Ready")
			end)

			t.test(
				"서비스 전용 코드 NoLoot·Failed 가 Code 에 있고 check 는 돌려주지 않는다",
				function()
					expect(FarmSite.Code.NoLoot).toBe("NoLoot")
					expect(FarmSite.Code.Failed).toBe("Failed")
					expect(FarmSite.FACTION).toBe("Civilian")
				end
			)
		end
	)

	t.describe("cooldownLeft·shouldNotify", function()
		t.test("cooldownLeft: 남은 초(0 이상), nil·비유한이면 0", function()
			expect(FarmSite.cooldownLeft(CFG, 100, 99)).toBeNear(1, 1e-9)
			expect(FarmSite.cooldownLeft(CFG, 100, 98)).toBe(0)
			expect(FarmSite.cooldownLeft(CFG, 100, 90)).toBe(0)
			expect(FarmSite.cooldownLeft(CFG, 100, nil)).toBe(0)
			expect(FarmSite.cooldownLeft(CFG, 100, 0 / 0)).toBe(0)
			expect(FarmSite.cooldownLeft(CFG, 100, 100)).toBe(2)
		end)

		t.test("shouldNotify: nil 이면 true, NoticeInterval 이상 지나야 true(경계 포함)", function()
			expect(FarmSite.shouldNotify(CFG, 10, nil)).toBe(true)
			expect(FarmSite.shouldNotify(CFG, 10, 9.6)).toBe(false)
			expect(FarmSite.shouldNotify(CFG, 10, 9.5)).toBe(true)
			expect(FarmSite.shouldNotify(CFG, 10, 9)).toBe(true)
		end)
	end)

	t.describe("실제 Config.Farm 과 맞물린다", function()
		t.test("기본 설정에서 check·take·dueIds 가 오류 없이 돈다", function()
			local state = FarmSite.take(RealFarm, FarmSite.newState("H"), 0, 1)
			expect(state.RefillAt).toBe(RealFarm.Refill.Seconds)
			expect(FarmSite.dueIds(RealFarm, { H = state }, RealFarm.Refill.Seconds, 1)).toEqual({ "H" })
			expect(FarmSite.check(RealFarm, {
				Site = state,
				Faction = "Civilian",
				Alive = true,
				Ready = true,
				Now = 1,
				Distance = RealFarm.Site.MaxDistance,
				HeightGap = RealFarm.Site.MaxHeightGap,
				Intact = true,
			})).toBe("Empty")
		end)
	end)
end
