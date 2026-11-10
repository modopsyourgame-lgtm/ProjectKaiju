--!nonstrict
-- 10b단계 AlarmTrigger(경보 장치 발동 판정) 스펙. 계약: docs/stages/stage-10b.md §3.3, 결정 D-271·D-272.
-- 사양: "경보 장치 2종(밟으면 울리는 감압판, 지나가면 울리는 레이저 트립와이어). 경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다."
-- 좌표: 수평 = (x, z). 발판 W=4·D=4 이면 사람(Radius 1)은 중심에서 3 안이면 접촉이다. 규칙 시험은 고정 설정 표로 한다.
return function(t)
	local expect = t.expect
	local AlarmTrigger = t.load("shared/Logic/AlarmTrigger")
	local RealConfig = t.load("shared/Config/Build")
	local BuildPlacement = t.load("shared/Logic/BuildPlacement")

	local HUMAN = { Radius = 1, ReachAbove = 7, ReachBelow = 1.5 }
	local MONSTER = { Radius = 4, ReachAbove = 40, ReachBelow = 6 }
	local CFG = { Alarm = { Candidates = { Human = HUMAN, Monster = MONSTER } } }

	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end
	local function plate(extra)
		return overlay({ Id = "P1", Mode = "Plate", X = 0, Z = 0, Yaw = 0, W = 4, D = 4, MinY = 0, MaxY = 0.4 }, extra)
	end
	local function wire(extra)
		return overlay({
			Id = "T1",
			Mode = "Wire",
			X = 0,
			Z = 0,
			Yaw = 0,
			W = 10,
			D = 1,
			MinY = 0,
			MaxY = 3,
			Wire = { x1 = -4.5, z1 = 0, x2 = 4.5, z2 = 0 },
		}, extra)
	end
	-- 후보: 두 점(x, y, z)을 잇는 선분. 기본은 사람
	local function cand(from, to, extra)
		return overlay({
			Key = "u1",
			From = { x = from[1], y = from[2], z = from[3] },
			To = { x = to[1], y = to[2], z = to[3] },
			Radius = HUMAN.Radius,
			ReachAbove = HUMAN.ReachAbove,
			ReachBelow = HUMAN.ReachBelow,
		}, extra)
	end
	local function stand(x, y, z, extra)
		return cand({ x, y, z }, { x, y, z }, extra)
	end

	t.describe("plateHit — 밟으면 울리는 감압판", function()
		t.test("정지해서 발판 위에 서 있어도 접촉이다(밟고 있음)", function()
			expect(AlarmTrigger.plateHit(plate(), stand(0, 3, 0))).toBe(true)
			expect(AlarmTrigger.plateHit(plate(), stand(1.9, 3, -1.9))).toBe(true)
		end)

		t.test("발판 밖에 서 있으면 접촉이 아니다", function()
			expect(AlarmTrigger.plateHit(plate(), stand(10, 3, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(plate(), stand(0, 3, -10))).toBe(false)
		end)

		t.test(
			"경계: 발판 + 후보 반경(1) 안쪽 끝은 접촉(경계 포함), 한 끗 밖은 접촉 아님",
			function()
				expect(AlarmTrigger.plateHit(plate(), stand(3, 3, 0))).toBe(true)
				expect(AlarmTrigger.plateHit(plate(), stand(3.01, 3, 0))).toBe(false)
				expect(AlarmTrigger.plateHit(plate(), stand(0, 3, -3))).toBe(true)
				expect(AlarmTrigger.plateHit(plate(), stand(3, 3, 3))).toBe(true) -- 부풀린 모서리
				expect(AlarmTrigger.plateHit(plate(), stand(3.01, 3, 3.01))).toBe(false)
			end
		)

		t.test(
			"두 점검 사이에 빠르게 달려 지나가도(양쪽 끝이 모두 발판 밖) 접촉이다(swept)",
			function()
				expect(AlarmTrigger.plateHit(plate(), cand({ -50, 3, 0.5 }, { 50, 3, 0.5 }))).toBe(true)
				expect(AlarmTrigger.plateHit(plate(), cand({ 0, 3, 40 }, { 0, 3, -40 }))).toBe(true)
			end
		)

		t.test("발판을 비껴가는 선분은 접촉이 아니다", function()
			expect(AlarmTrigger.plateHit(plate(), cand({ -50, 3, 3.5 }, { 50, 3, 3.5 }))).toBe(false)
			expect(AlarmTrigger.plateHit(plate(), cand({ -50, 3, 0 }, { -10, 3, 0 }))).toBe(false) -- 도착 전에 멈춤
			expect(AlarmTrigger.plateHit(plate(), cand({ 20, 3, 20 }, { 0, 3, 40 }))).toBe(false)
		end)

		t.test("회전한 발판: 긴 쪽이 돌아간다(Yaw 90 = 로컬 X 가 월드 -Z)", function()
			local long = plate({ Yaw = 90, W = 10, D = 2 }) -- 월드에서 x 는 ±1, z 는 ±5
			expect(AlarmTrigger.plateHit(long, stand(0, 3, 5.9))).toBe(true)
			expect(AlarmTrigger.plateHit(long, stand(0, 3, 6.1))).toBe(false)
			expect(AlarmTrigger.plateHit(long, stand(1.9, 3, 0))).toBe(true)
			expect(AlarmTrigger.plateHit(long, stand(2.1, 3, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(long, stand(5.9, 3, 0))).toBe(false)
			local diagonal = plate({ Yaw = 45, W = 10, D = 2 })
			expect(AlarmTrigger.plateHit(diagonal, stand(3, 3, -3))).toBe(true) -- 대각선 위
			expect(AlarmTrigger.plateHit(diagonal, stand(3, 3, 3))).toBe(false)
		end)

		t.test(
			"높이: 접촉 지점 y 가 [MinY - ReachBelow, MaxY + ReachAbove] 안이어야 한다(경계 포함)",
			function()
				expect(AlarmTrigger.plateHit(plate(), stand(0, 7.4, 0))).toBe(true)
				expect(AlarmTrigger.plateHit(plate(), stand(0, 7.41, 0))).toBe(false)
				expect(AlarmTrigger.plateHit(plate(), stand(0, -1.5, 0))).toBe(true)
				expect(AlarmTrigger.plateHit(plate(), stand(0, -1.51, 0))).toBe(false)
			end
		)

		t.test(
			"높이는 '처음 들어가는 지점'에서 보간한다: 위에서 내려와 도착점만 낮은 선분은 위를 지난 것",
			function()
				-- x -10 → 0, y 100 → 3. 발판(부풀림 ±3)에 처음 들어가는 지점은 x = -3 (t = 0.7), 그때 y = 32.1
				expect(AlarmTrigger.plateHit(plate(), cand({ -10, 100, 0 }, { 0, 3, 0 }))).toBe(false)
				expect(AlarmTrigger.plateHit(plate(), cand({ -10, 3, 0 }, { 0, 9, 0 }))).toBe(true) -- 도착점(9)은 높아도 들어갈 때(7.2)는 낮다
				-- 이미 안에서 시작하면 t = 0: 시작 높이가 기준
				expect(AlarmTrigger.plateHit(plate(), cand({ 0, 3, 0 }, { 0, 100, 0 }))).toBe(true)
			end
		)

		t.test("괴수는 반경이 커서 멀리서도 밟는다(Radius 4 → 중심에서 6 안)", function()
			local monster = { Radius = 4, ReachAbove = 40, ReachBelow = 6 }
			expect(AlarmTrigger.plateHit(plate(), stand(6, 20, 0, monster))).toBe(true)
			expect(AlarmTrigger.plateHit(plate(), stand(6.01, 20, 0, monster))).toBe(false)
			expect(AlarmTrigger.plateHit(plate(), stand(6, 20, 0))).toBe(false) -- 같은 자리 사람은 아님
			expect(AlarmTrigger.plateHit(plate(), stand(0, 40.4, 0, monster))).toBe(true)
			expect(AlarmTrigger.plateHit(plate(), stand(0, 40.5, 0, monster))).toBe(false)
		end)

		t.test("Mode 가 Plate 가 아니거나 비유한 값이 있으면 false", function()
			expect(AlarmTrigger.plateHit(wire(), stand(0, 1, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(plate({ Mode = "<nil>" }), stand(0, 3, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(plate({ X = 0 / 0 }), stand(0, 3, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(plate(), stand(math.huge, 3, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(plate(), stand(0, 0 / 0, 0))).toBe(false)
			expect(AlarmTrigger.plateHit(plate(), stand(0, 3, 0, { Radius = "<nil>" }))).toBe(false)
		end)
	end)

	t.describe("wireHit — 지나가면 울리는 레이저 트립와이어(선을 가로지를 때만)", function()
		t.test("선의 한쪽에서 반대쪽으로 가로지르면 울린다(양방향)", function()
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, -3 }, { 0, 1.5, 3 }))).toBe(true)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, 3 }, { 0, 1.5, -3 }))).toBe(true)
			expect(AlarmTrigger.wireHit(wire(), cand({ -2, 1.5, -3 }, { 3, 1.5, 3 }))).toBe(true) -- 비스듬히
		end)

		t.test("두 점검 사이에 멀리서 빠르게 달려 지나가도 울린다(swept)", function()
			expect(AlarmTrigger.wireHit(wire(), cand({ 1, 1.5, -60 }, { 1, 1.5, 60 }))).toBe(true)
		end)

		t.test(
			"서 있다고 다시 울리지 않는다: 선 위에 정지 / 한쪽에만 머무름 / 선 위에서 출발",
			function()
				expect(AlarmTrigger.wireHit(wire(), stand(0, 1.5, 0))).toBe(false) -- s0 = s1 = 0
				expect(AlarmTrigger.wireHit(wire(), stand(0, 1.5, 2))).toBe(false)
				expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, 2 }, { 3, 1.5, 5 }))).toBe(false)
				expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, 0 }, { 0, 1.5, 3 }))).toBe(false) -- 이미 선 위였다
				expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, 0 }, { 0, 1.5, -3 }))).toBe(false)
			end
		)

		t.test("도착점이 정확히 선 위이면 가로지른 것으로 본다(s1 == 0, s0 ≠ 0)", function()
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, -3 }, { 0, 1.5, 0 }))).toBe(true)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, 3 }, { 0, 1.5, 0 }))).toBe(true)
		end)

		t.test(
			"가로지른 지점이 선분 끝에서 후보 반경(1)까지 연장한 범위 안이어야 한다",
			function()
				expect(AlarmTrigger.wireHit(wire(), cand({ 5.4, 1.5, -3 }, { 5.4, 1.5, 3 }))).toBe(true)
				expect(AlarmTrigger.wireHit(wire(), cand({ 5.5, 1.5, -3 }, { 5.5, 1.5, 3 }))).toBe(true) -- 4.5 + 1
				expect(AlarmTrigger.wireHit(wire(), cand({ 5.6, 1.5, -3 }, { 5.6, 1.5, 3 }))).toBe(false)
				expect(AlarmTrigger.wireHit(wire(), cand({ -5.5, 1.5, -3 }, { -5.5, 1.5, 3 }))).toBe(true)
				expect(AlarmTrigger.wireHit(wire(), cand({ -5.6, 1.5, -3 }, { -5.6, 1.5, 3 }))).toBe(false)
				expect(AlarmTrigger.wireHit(wire(), cand({ 8, 1.5, -3 }, { 8, 1.5, 3 }))).toBe(false)
			end
		)

		t.test("높이: 가로지른 지점 y 가 [MinY - ReachBelow, MaxY + ReachAbove] 안(경계 포함)", function()
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 10, -3 }, { 0, 10, 3 }))).toBe(true)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 10.01, -3 }, { 0, 10.01, 3 }))).toBe(false)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, -1.5, -3 }, { 0, -1.5, 3 }))).toBe(true)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, -1.51, -3 }, { 0, -1.51, 3 }))).toBe(false)
			-- 가로지른 순간(t = 0.5)의 y = 25 → 위를 지난 것
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 50, -3 }, { 0, 0, 3 }))).toBe(false)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 3, -3 }, { 0, 15, 3 }))).toBe(true) -- 가로지른 순간 y = 9
		end)

		t.test("회전한 선(세로 선)도 가로질러야 한다", function()
			local vertical = wire({ Wire = { x1 = 0, z1 = -4.5, x2 = 0, z2 = 4.5 } })
			expect(AlarmTrigger.wireHit(vertical, cand({ -3, 1.5, 0 }, { 3, 1.5, 0 }))).toBe(true)
			expect(AlarmTrigger.wireHit(vertical, cand({ -3, 1.5, 0 }, { -1, 1.5, 0 }))).toBe(false)
		end)

		t.test("선의 길이가 0·Wire 없음·Mode 가 Wire 가 아님·비유한이면 false", function()
			local crossing = cand({ 0, 1.5, -3 }, { 0, 1.5, 3 })
			expect(AlarmTrigger.wireHit(wire({ Wire = { x1 = 1, z1 = 1, x2 = 1, z2 = 1 } }), crossing)).toBe(false)
			expect(AlarmTrigger.wireHit(wire({ Wire = "<nil>" }), crossing)).toBe(false)
			expect(AlarmTrigger.wireHit(plate(), crossing)).toBe(false)
			expect(AlarmTrigger.wireHit(wire({ Wire = { x1 = 0 / 0, z1 = 0, x2 = 4, z2 = 0 } }), crossing)).toBe(false)
			expect(AlarmTrigger.wireHit(wire(), cand({ 0, 1.5, -3 }, { 0, 1.5, math.huge }))).toBe(false)
		end)

		t.test("hit 은 Mode 에 따라 갈라진다", function()
			expect(AlarmTrigger.hit(plate(), stand(0, 3, 0))).toBe(true)
			expect(AlarmTrigger.hit(wire(), stand(0, 1.5, 0))).toBe(false)
			expect(AlarmTrigger.hit(wire(), cand({ 0, 1.5, -3 }, { 0, 1.5, 3 }))).toBe(true)
			expect(AlarmTrigger.hit(plate({ Mode = "Other" }), stand(0, 3, 0))).toBe(false)
		end)
	end)

	t.describe("bounds", function()
		t.test(
			"deviceBounds: 발판은 회전 경계, 선은 두 끝점 경계, 둘 다 maxRadius 만큼 넓힌다",
			function()
				expect(AlarmTrigger.deviceBounds(plate({ X = 10, Z = 20 }), 4)).toEqual({
					MinX = 4,
					MinZ = 14,
					MaxX = 16,
					MaxZ = 26,
				})
				local rotated = AlarmTrigger.deviceBounds(plate({ Yaw = 90, W = 10, D = 2 }), 1)
				expect(rotated.MinX).toBeNear(-2, 1e-9)
				expect(rotated.MaxZ).toBeNear(6, 1e-9)
				expect(AlarmTrigger.deviceBounds(wire({ X = 50 }), 4)).toEqual({
					MinX = -8.5,
					MinZ = -4,
					MaxX = 8.5,
					MaxZ = 4,
				})
				expect(pcall(AlarmTrigger.deviceBounds, plate(), 0)).toBe(false)
				expect(pcall(AlarmTrigger.deviceBounds, plate(), 0 / 0)).toBe(false)
			end
		)

		t.test("candidateBounds: 선분의 경계를 Radius 만큼 넓힌다", function()
			expect(AlarmTrigger.candidateBounds(cand({ 5, 0, -3 }, { -2, 9, 8 }))).toEqual({
				MinX = -3,
				MinZ = -4,
				MaxX = 6,
				MaxZ = 9,
			})
		end)
	end)

	t.describe(
		"scan — 장치 × 근처 후보만(격자 질의), 장치마다 쿨다운·한 번만 발동",
		function()
			-- 후보 표로 질의 함수를 만든다(SpatialGrid 가 하는 일: 경계가 겹치는 후보의 Key). 부르는 범위를 기록한다.
			local function world(devices, candidates, extra)
				local byKey = {}
				for _, c in candidates do
					byKey[c.Key] = c
				end
				local calls = {}
				local input = {
					Devices = devices,
					Candidates = byKey,
					Query = function(minX, minZ, maxX, maxZ)
						table.insert(calls, { minX, minZ, maxX, maxZ })
						local keys = {}
						for key, c in byKey do
							local b = AlarmTrigger.candidateBounds(c)
							if b.MaxX >= minX and b.MinX <= maxX and b.MaxZ >= minZ and b.MinZ <= maxZ then
								table.insert(keys, key)
							end
						end
						return keys
					end,
					Excluded = function()
						return false
					end,
					Now = 100,
					LastTriggerAt = {},
					Cooldown = 8,
				}
				return overlay(input, extra), calls
			end

			t.test(
				"밟고 있는 후보가 있으면 그 장치가 발동하고 Checked 는 질의에 잡힌 (장치, 후보) 쌍 수",
				function()
					local input = world({ plate() }, { stand(0, 3, 0, { Key = "u1" }) })
					local result = AlarmTrigger.scan(CFG, input)
					expect(result.Triggers).toEqual({ { DeviceId = "P1", CandidateKey = "u1" } })
					expect(result.Checked).toBe(1)
					expect(result.Skipped).toBe(0)
				end
			)

			t.test(
				"멀리 있는 후보는 질의에 안 잡혀 점검 비용이 들지 않는다(전수 비교 금지)",
				function()
					local far = {}
					for index = 1, 20 do
						table.insert(far, stand(1000 + index * 50, 3, 0, { Key = "far" .. index }))
					end
					table.insert(far, stand(0, 3, 5, { Key = "near" })) -- 근처지만 발판 밖
					local input = world({ plate() }, far)
					local result = AlarmTrigger.scan(CFG, input)
					expect(result.Triggers).toEqual({})
					expect(result.Checked).toBe(1) -- near 만 비교
				end
			)

			t.test("질의 범위 = deviceBounds(device, 후보 Radius 최댓값)", function()
				local input, calls = world({ plate({ X = 10, Z = 20 }) }, {})
				AlarmTrigger.scan(CFG, input)
				expect(calls).toEqual({ { 4, 14, 16, 26 } }) -- 발판 ±2 에 괴수 반경 4 를 더한 것: 10 ± 2 ± 4
			end)

			t.test(
				"장치 쿨다운 중이면 건너뛰고(Skipped) Checked 에도 세지 않는다. 경계: 정확히 Cooldown 이 지나면 다시 점검",
				function()
					local input = world({ plate() }, { stand(0, 3, 0) }, { LastTriggerAt = { P1 = 92.01 } })
					local result = AlarmTrigger.scan(CFG, input)
					expect(result.Triggers).toEqual({})
					expect(result.Skipped).toBe(1)
					expect(result.Checked).toBe(0)
					input.LastTriggerAt.P1 = 92 -- 100 - 92 = 8 = Cooldown
					result = AlarmTrigger.scan(CFG, input)
					expect(#result.Triggers).toBe(1)
					expect(result.Skipped).toBe(0)
					input.LastTriggerAt.P1 = 200 -- 시계가 되감기면(Now < last) Now - last 가 음수라 쿨다운 중으로 본다
					expect(AlarmTrigger.scan(CFG, input).Skipped).toBe(1)
				end
			)

			t.test(
				"Excluded(설치자·같은 클랜원)는 발동시키지 않고 비교 비용에도 세지 않는다",
				function()
					local input = world(
						{ plate() },
						{ stand(0, 3, 0, { Key = "owner" }), stand(1, 3, 0, { Key = "other" }) }
					)
					input.Excluded = function(deviceId, key)
						return deviceId == "P1" and key == "owner"
					end
					local result = AlarmTrigger.scan(CFG, input)
					expect(result.Triggers).toEqual({ { DeviceId = "P1", CandidateKey = "other" } })
					expect(result.Checked).toBe(1)
				end
			)

			t.test(
				"같은 장치는 한 틱에 한 번만 — 첫 후보 Key(사전순)가 발동하고 더 보지 않는다",
				function()
					local input = world({ plate() }, {
						stand(0, 3, 0, { Key = "b" }),
						stand(1, 3, 0, { Key = "a" }),
						stand(-1, 3, 0, { Key = "c" }),
					})
					local result = AlarmTrigger.scan(CFG, input)
					expect(result.Triggers).toEqual({ { DeviceId = "P1", CandidateKey = "a" } })
					expect(result.Checked).toBe(1)
					-- 앞선 후보가 접촉하지 않으면 다음 후보를 본다
					input = world({ plate() }, { stand(0, 3, 20, { Key = "a" }), stand(0, 3, 0, { Key = "b" }) })
					input.Query = function()
						return { "b", "a" } -- 질의 결과 순서와 무관하게 사전순으로 본다
					end
					result = AlarmTrigger.scan(CFG, input)
					expect(result.Triggers).toEqual({ { DeviceId = "P1", CandidateKey = "b" } })
					expect(result.Checked).toBe(2)
				end
			)

			t.test(
				"장치는 Id 오름차순으로 점검하고 Triggers 도 그 순서다(입력 순서와 무관)",
				function()
					local devices = {
						plate({ Id = "P2", X = 100 }),
						plate({ Id = "P1" }),
						wire({ Id = "P0", Z = -50, Wire = { x1 = -4.5, z1 = -50, x2 = 4.5, z2 = -50 } }),
					}
					local input = world(devices, {
						stand(100, 3, 0, { Key = "u2" }),
						stand(0, 3, 0, { Key = "u1" }),
						cand({ 0, 1.5, -53 }, { 0, 1.5, -47 }, { Key = "u0" }),
					})
					local result = AlarmTrigger.scan(CFG, input)
					local ids = {}
					for _, trigger in result.Triggers do
						table.insert(ids, trigger.DeviceId .. ":" .. trigger.CandidateKey)
					end
					expect(ids).toEqual({ "P0:u0", "P1:u1", "P2:u2" })
					expect(devices[1].Id).toBe("P2") -- 입력 표는 바뀌지 않는다
				end
			)

			t.test("두 점검 사이를 달려 지나간 후보(선분)도 질의에 잡혀 발동한다", function()
				local input = world({ plate() }, { cand({ -40, 3, 0 }, { 40, 3, 0 }) })
				expect(#AlarmTrigger.scan(CFG, input).Triggers).toBe(1)
			end)

			t.test("질의가 모르는 Key·중복 Key 를 주면 무시하거나 한 번만 센다", function()
				local input = world({ plate() }, { stand(0, 3, 20, { Key = "u1" }) })
				input.Query = function()
					return { "ghost", "u1", "u1", 5 }
				end
				local result = AlarmTrigger.scan(CFG, input)
				expect(result.Checked).toBe(1)
				expect(result.Triggers).toEqual({})
			end)

			t.test("장치가 없으면 점검할 것이 없다", function()
				local input, calls = world({}, { stand(0, 3, 0) })
				local result = AlarmTrigger.scan(CFG, input)
				expect(result).toEqual({ Triggers = {}, Checked = 0, Skipped = 0 })
				expect(#calls).toBe(0)
			end)

			t.test("설정 오류는 error: Candidates 가 없거나 Cooldown 이 비유한", function()
				local input = world({ plate() }, {})
				expect(pcall(AlarmTrigger.scan, { Alarm = {} }, input)).toBe(false)
				input.Cooldown = 0 / 0
				expect(pcall(AlarmTrigger.scan, CFG, input)).toBe(false)
			end)
		end
	)

	t.describe("teleported·recipients·notifyDue·candidateClass", function()
		t.test(
			"teleported: 수평 거리가 maxStep 을 넘을 때만(경계 포함 = 아님), 높이는 보지 않고 비유한은 true",
			function()
				local from = { x = 0, y = 0, z = 0 }
				expect(AlarmTrigger.teleported(from, { x = 80, y = 0, z = 0 }, 80)).toBe(false)
				expect(AlarmTrigger.teleported(from, { x = 80.01, y = 0, z = 0 }, 80)).toBe(true)
				expect(AlarmTrigger.teleported(from, { x = 0, y = 500, z = 0 }, 80)).toBe(false)
				expect(AlarmTrigger.teleported(from, { x = 0 / 0, y = 0, z = 0 }, 80)).toBe(true)
				expect(AlarmTrigger.teleported(from, { x = 1, y = 0, z = 1 }, 0 / 0)).toBe(true)
			end
		)

		t.test(
			"recipients: 설치자가 맨 앞, 나머지는 사전순, 중복·빈 값·비문자열 제거",
			function()
				expect(AlarmTrigger.recipients("20", { "30", "10", "20", "", 5, "10" })).toEqual({ "20", "10", "30" })
				expect(AlarmTrigger.recipients("20", nil)).toEqual({ "20" }) -- 클랜 없음
				expect(AlarmTrigger.recipients("20", {})).toEqual({ "20" })
				expect(AlarmTrigger.recipients("", { "b", "a" })).toEqual({ "a", "b" })
				expect(AlarmTrigger.recipients(5, { "a" })).toEqual({ "a" })
			end
		)

		t.test(
			"notifyDue: 처음이거나 간격이 지났거나 시계가 되감기면 true, 간격 전이면 false(경계 포함)",
			function()
				expect(AlarmTrigger.notifyDue(nil, 10, 3)).toBe(true)
				expect(AlarmTrigger.notifyDue(7, 10, 3)).toBe(true)
				expect(AlarmTrigger.notifyDue(7.01, 10, 3)).toBe(false)
				expect(AlarmTrigger.notifyDue(11, 10, 3)).toBe(true)
			end
		)

		t.test("candidateClass: 비행 괴수는 설정이 켜져 있을 때만 후보가 아니다", function()
			expect(AlarmTrigger.candidateClass(false, false, true)).toBe("Human")
			expect(AlarmTrigger.candidateClass(false, true, true)).toBe("Human") -- 사람은 비행 속성을 보지 않는다
			expect(AlarmTrigger.candidateClass(true, false, true)).toBe("Monster")
			expect(AlarmTrigger.candidateClass(true, true, true)).toBeNil()
			expect(AlarmTrigger.candidateClass(true, true, false)).toBe("Monster")
		end)
	end)

	t.describe("실제 Config.Build 연결", function()
		t.test(
			"실제 후보 크기로 발판·트립와이어를 만들면 사람이 서 있는 발판과 가로지르는 선이 맞는다",
			function()
				local Candidates = RealConfig.Alarm.Candidates
				local plateBox = BuildPlacement.footprint(RealConfig, "PressurePlate", 0, 0, 0, 0)
				local device = overlay({ Id = "P", Mode = AlarmTrigger.Mode.Plate }, plateBox)
				local human = stand(0, 3, 0, Candidates.Human)
				expect(AlarmTrigger.hit(device, human)).toBe(true)
				local wireBox = BuildPlacement.footprint(RealConfig, "Tripwire", 0, 0, 0, 0)
				local x1, z1, x2, z2 = BuildPlacement.wireEnds(RealConfig, wireBox)
				local line = overlay(
					{ Id = "T", Mode = AlarmTrigger.Mode.Wire, Wire = { x1 = x1, z1 = z1, x2 = x2, z2 = z2 } },
					wireBox
				)
				expect(AlarmTrigger.hit(line, cand({ 0, 1.5, -5 }, { 0, 1.5, 5 }, Candidates.Human))).toBe(true)
				expect(AlarmTrigger.hit(line, stand(0, 1.5, 0, Candidates.Human))).toBe(false)
			end
		)
	end)
end
