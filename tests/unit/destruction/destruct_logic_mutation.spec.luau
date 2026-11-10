--!nonstrict
-- 9a destruct-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   Support        : 접지 판정 반전(접지 조각 시작 조건) · 붕괴 삭제(접지와 끊긴 조각을 안 죽임)
--   PieceSelect    : byBlast 경계(<=)를 < · forHpRatio 반올림 반대(가장 가까운 쪽 → 내림) · byBox 접촉 경계 · byFan 수직 도달 경계
--   RestorePlan    : 복구 경계(>=)를 > · Evict 삭제(분할 상한) · 타이머 연장 허용(이미 있는 건물 재등록) · 시계 뒤로 점프 보정 삭제
--   DebrisPlan     : parsePayload 크기 검사 삭제 · budget 동시 상한 삭제 · flush 이벤트당 상한 삭제 · push 대기열 상한 삭제 · 제거 시각(transparency nil) 삭제 · recipients 반경 경계
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표·건물은 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local LOGIC = "src/shared/Logic/"
	local Manifest = t.load("shared/Logic/BuildingManifest")
	local OriginalSupport = t.load("shared/Logic/Support")

	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	-- 원본은 통과하고 변이체는 실패해야 한다
	local function expectKilled(file, find, replace, check)
		expect(passes(check, Mutate.original(LOGIC .. file))).toBe(true)
		expect(passes(check, Mutate.load(LOGIC .. file, find, replace))).toBe(false)
	end

	-- 16x16 3층(층당 7조각: 둘레 1~6 + 코어 7, 둘레 부피 384·코어 768, 전체 9216)
	local function build(spread)
		local cfg = { PieceWidth = 8, WallThickness = 4, SupportSpread = spread }
		return Manifest.index(
			Manifest.generateBox(cfg, { Name = "T", Width = 16, Depth = 16, Floors = 3, FloorHeight = 12 })
		)
	end

	local function list(hits)
		local out = {}
		for _, hit in hits do
			table.insert(out, hit.Index)
		end
		return out
	end

	local function sameList(a, b)
		if #a ~= #b then
			return false
		end
		for i = 1, #a do
			if a[i] ~= b[i] then
				return false
			end
		end
		return true
	end

	----------------------------------------------------------------------
	-- Support
	----------------------------------------------------------------------
	t.describe("Support 변이", function()
		t.test(
			"접지 판정 반전: 서 있는 접지 조각이 아니라 죽은 조각에서 탐색을 시작하면 멀쩡한 건물이 무너진다",
			function()
				expectKilled(
					"Support.luau",
					"for _, i in index.Grounded do\n\t\tif alive[i] == true and not visited[i] then",
					"for _, i in index.Grounded do\n\t\tif alive[i] ~= true and not visited[i] then",
					function(S)
						local idx = build(1)
						local alive = S.newAlive(idx)
						local collapsed = S.remove(idx, alive, { 1 }) -- 좌우 받침이 있으니 아무것도 안 무너진다
						return #collapsed == 0
							and alive[1] == false
							and S.aliveCount(alive) == 20
							and #S.unsupported(idx, S.newAlive(idx)) == 0
					end
				)
			end
		)

		t.test(
			"붕괴 삭제: 접지와 끊긴 조각을 죽이지 않으면 허공에 뜬 조각이 남는다",
			function()
				expectKilled(
					"Support.luau",
					"if alive[i] == true and not visited[i] then\n\t\t\talive[i] = false\n\t\t\ttable.insert(collapsed, i)",
					"if false then\n\t\t\talive[i] = false\n\t\t\ttable.insert(collapsed, i)",
					function(S)
						local idx = build(0)
						local alive = S.newAlive(idx)
						local collapsed = S.remove(idx, alive, { 1 })
						return sameList(collapsed, { 8, 15 })
							and alive[8] == false
							and alive[15] == false
							and S.aliveCount(alive) == 18
					end
				)
			end
		)
	end)

	----------------------------------------------------------------------
	-- PieceSelect
	----------------------------------------------------------------------
	t.describe("PieceSelect 변이", function()
		t.test("byBlast 반경 경계(<=)를 <로 바꾸면 정확히 반경 거리의 조각이 빠진다", function()
			expectKilled(
				"PieceSelect.luau",
				"if distSq <= radius * radius then",
				"if distSq < radius * radius then",
				function(P)
					local idx = build(1)
					local center = { x = 0, y = 6, z = -12 } -- 조각 1·2 까지 정확히 4
					return sameList(list(P.byBlast(idx, nil, center, 4, 100)), { 1, 2 })
						and #P.byBlast(idx, nil, center, 3.999, 100) == 0
				end
			)
		end)

		t.test(
			"forHpRatio 반올림 반대: 가장 가까운 쪽이 아니라 목표 이하가 될 때까지 떼면 99% 에서도 조각이 떨어진다",
			function()
				expectKilled(
					"PieceSelect.luau",
					"if remaining - index.Volumes[p] / 2 <= target then",
					"if remaining <= target then",
					function(P)
						local idx = build(1)
						local alive = OriginalSupport.newAlive(idx)
						local deps = { remove = OriginalSupport.remove }
						local nothing = P.forHpRatio(idx, alive, 0.99, nil, deps, 96)
						local one = P.forHpRatio(idx, alive, 0.97, nil, deps, 96)
						local all = P.forHpRatio(idx, alive, 0, nil, deps, 96)
						return #nothing.Removed == 0
							and sameList(one.Removed, { 15 })
							and one.RemainingVolume == 8832
							and all.RemainingVolume == 0
					end
				)
			end
		)

		t.test(
			"byBox 접촉 경계(닿기만 해도 선택)를 안쪽 겹침으로 바꾸면 변이 닿은 조각이 빠진다",
			function()
				expectKilled("PieceSelect.luau", "lo.z <= hiZ and hi.z >= loZ", "lo.z < hiZ and hi.z > loZ", function(P)
					local idx = build(1)
					local box = { Center = { x = 0, y = 6, z = -9 }, Size = { x = 2, y = 2, z = 2 } } -- z[-10,-8] 와 조각 z[-8,-4] 가 닿는다
					return sameList(list(P.byBox(idx, nil, box, 0, 100)), { 1, 2 })
				end)
			end
		)

		t.test(
			"byFan 수직 도달 경계(>)를 >=로 바꾸면 정확히 VerticalReach 높이 차의 조각이 빠진다",
			function()
				expectKilled(
					"PieceSelect.luau",
					"if verticalGap > attack.VerticalReach then",
					"if verticalGap >= attack.VerticalReach then",
					function(P)
						local idx = build(1)
						local attack = {
							Origin = { x = 0, y = 6, z = -14 },
							Direction = { x = 0, y = 0, z = 1 },
							Range = 6,
							AngleDegrees = 90,
							VerticalReach = 6, -- 2층 벽까지 높이 차 6 = 경계
						}
						return sameList(list(P.byFan(idx, nil, attack, { RangePadding = 2 }, 100)), { 1, 2, 8, 9 })
					end
				)
			end
		)
	end)

	----------------------------------------------------------------------
	-- RestorePlan
	----------------------------------------------------------------------
	local RESTORE_CFG = { RestoreSeconds = 1800, MaxFractured = 3, MaxWeight = 1000 }
	local TIMED = { Timed = true, Evictable = true, Weight = 1 }

	t.describe("RestorePlan 변이", function()
		t.test("복구 경계(>=)를 >로 바꾸면 정확히 30분째에 복구되지 않는다", function()
			expectKilled(
				"RestorePlan.luau",
				"now >= entry.FirstDamageAt + seconds",
				"now > entry.FirstDamageAt + seconds",
				function(R)
					local plan = R.new()
					R.markDamaged(plan, RESTORE_CFG, "b1", 100, TIMED)
					local early = R.due(plan, RESTORE_CFG, 1899.999)
					local exact = R.due(plan, RESTORE_CFG, 1900)
					return #early == 0 and #exact == 1 and exact[1] == "b1"
				end
			)
		end)

		t.test(
			"Evict 삭제(분할 상한 없음): 상한을 넘겨도 가장 오래된 건물을 복구하라고 알리지 않는다",
			function()
				expectKilled(
					"RestorePlan.luau",
					"while RestorePlan.evictableCount(plan) > maxFractured or RestorePlan.evictableWeight(plan) > maxWeight do",
					"while false do",
					function(R)
						local plan = R.new()
						R.markDamaged(plan, RESTORE_CFG, "a", 30, TIMED)
						R.markDamaged(plan, RESTORE_CFG, "b", 10, TIMED)
						R.markDamaged(plan, RESTORE_CFG, "c", 20, TIMED)
						local result = R.markDamaged(plan, RESTORE_CFG, "d", 40, TIMED)
						return #result.Evict == 1
							and result.Evict[1] == "b"
							and R.has(plan, "d")
							and not R.has(plan, "b")
					end
				)
			end
		)

		t.test(
			"타이머 연장 허용: 이미 파괴된 건물의 추가 피해가 복구 시각을 늦춘다",
			function()
				expectKilled(
					"RestorePlan.luau",
					"if plan.Entries[id] ~= nil or not isFinite(now) then",
					"if not isFinite(now) then",
					function(R)
						local plan = R.new()
						R.markDamaged(plan, RESTORE_CFG, "b1", 100, TIMED)
						local again = R.markDamaged(plan, RESTORE_CFG, "b1", 1500, TIMED)
						return again.IsNew == false
							and R.restoreAt(plan, RESTORE_CFG, "b1") == 1900
							and R.count(plan) == 1
					end
				)
			end
		)

		t.test(
			"시계 뒤로 점프 보정 삭제: 서버 시계가 되돌아가면 복구가 한없이 늦어진다",
			function()
				expectKilled("RestorePlan.luau", "if entry.FirstDamageAt > now then", "if false then", function(R)
					local plan = R.new()
					R.markDamaged(plan, RESTORE_CFG, "b1", 1000, TIMED)
					R.due(plan, RESTORE_CFG, 200)
					return R.restoreAt(plan, RESTORE_CFG, "b1") == 2000
				end)
			end
		)
	end)

	----------------------------------------------------------------------
	-- DebrisPlan
	----------------------------------------------------------------------
	local DEBRIS_CFG = {
		Seconds = 10,
		FlushInterval = 0.5,
		MaxPiecesPerEvent = 4,
		MaxEventsPerFlush = 2,
		MaxPendingPieces = 10,
		RecipientRadius = 100,
		MaxRecipientsPerEvent = 2,
		Client = {
			MaxLiveParts = 20,
			MaxPieceSize = 50,
			Gravity = 100,
			ImpulseSpeed = 20,
			SpeedScaleMin = 0.5,
			SpeedScaleMax = 1.5,
			UpSpeed = 10,
			SpreadSpeed = 6,
			SpinDegPerSecond = 200,
			FadeSeconds = 2,
		},
	}

	local function debrisItem(site, n)
		local pieces = {}
		for k = 1, n do
			table.insert(pieces, { Pos = { x = k, y = 0, z = 0 }, Size = { x = 1, y = 2, z = 3 } })
		end
		return { SiteId = site, Yaw = 0, Color = { 1, 2, 3 }, Dir = { x = 1, y = 0, z = 0 }, Pieces = pieces }
	end

	t.describe("DebrisPlan 변이", function()
		t.test(
			"parsePayload 크기 검사 삭제: 0 이거나 상한(MaxPieceSize)을 넘는 조각 크기를 받아들인다",
			function()
				expectKilled(
					"DebrisPlan.luau",
					"if not (sx > 0 and sy > 0 and sz > 0 and sx <= maxSize and sy <= maxSize and sz <= maxSize) then",
					"if false then",
					function(D)
						local function payload(sizeX)
							return {
								Seq = 1,
								Yaw = 0,
								GroundY = 0,
								Color = { 1, 2, 3 },
								Dir = { x = 0, y = 0, z = 0 },
								Total = 1,
								Pieces = { 0, 0, 0, sizeX, 1, 1 },
							}
						end
						return D.parsePayload(DEBRIS_CFG, payload(50)) ~= nil
							and D.parsePayload(DEBRIS_CFG, payload(50.01)) == nil
							and D.parsePayload(DEBRIS_CFG, payload(0)) == nil
							and D.parsePayload(DEBRIS_CFG, payload(-1)) == nil
					end
				)
			end
		)

		t.test(
			"budget 동시 상한 삭제: 이미 떠 있는 잔해가 상한이어도 계속 늘어난다",
			function()
				expectKilled(
					"DebrisPlan.luau",
					"local room = math.max(0, math.floor(maxLive * scale) - live)",
					"local room = math.huge",
					function(D)
						return D.budget(DEBRIS_CFG, 1, 0, 4) == 4
							and D.budget(DEBRIS_CFG, 1, 18, 4) == 2
							and D.budget(DEBRIS_CFG, 1, 20, 4) == 0
							and D.budget(DEBRIS_CFG, 0.5, 9, 4) == 1
					end
				)
			end
		)

		t.test("flush 이벤트당 상한 삭제: 조각을 솎지 않고 전부 한 이벤트에 담는다", function()
			expectKilled(
				"DebrisPlan.luau",
				"local take = math.min(total, math.floor(maxPieces))",
				"local take = total",
				function(D)
					local queue = D.newQueue()
					D.push(queue, DEBRIS_CFG, debrisItem("a", 10))
					local event = D.flush(queue, DEBRIS_CFG, 0)[1]
					return #event.Pieces == 4 and event.Total == 10 and event.Pieces[2].Pos.x == 3
				end
			)
		end)

		t.test("push 대기열 상한 삭제: 대기열이 무한히 쌓인다", function()
			expectKilled(
				"DebrisPlan.luau",
				"local accepted = math.min(#item.Pieces, room)",
				"local accepted = #item.Pieces",
				function(D)
					local queue = D.newQueue()
					return D.push(queue, DEBRIS_CFG, debrisItem("a", 6)) == 6
						and D.push(queue, DEBRIS_CFG, debrisItem("b", 6)) == 4
						and D.push(queue, DEBRIS_CFG, debrisItem("c", 1)) == 0
						and queue.PendingPieces == 10
				end
			)
		end)

		t.test(
			"제거 시각 삭제: Seconds 가 지나도 잔해가 사라지지 않는다(transparency 가 nil 을 안 돌려준다)",
			function()
				expectKilled("DebrisPlan.luau", "if t >= seconds then", "if t > seconds * 1000 then", function(D)
					return D.transparency(DEBRIS_CFG, 9.99) ~= nil
						and D.transparency(DEBRIS_CFG, 10) == nil
						and D.transparency(DEBRIS_CFG, 11) == nil
				end)
			end
		)

		t.test(
			"recipients 반경 경계(<=)를 <로 바꾸면 정확히 반경 거리의 플레이어가 빠진다",
			function()
				expectKilled(
					"DebrisPlan.luau",
					"if distSq <= radius * radius then",
					"if distSq < radius * radius then",
					function(D)
						local event = { Center = { x = 0, y = 0, z = 0 } }
						local players = {
							{ Key = "edge", Position = { x = 100, y = 0, z = 0 } },
							{ Key = "out", Position = { x = 100.001, y = 0, z = 0 } },
						}
						local keys = D.recipients(DEBRIS_CFG, event, players)
						return #keys == 1 and keys[1] == "edge"
					end
				)
			end
		)
	end)
end
