--!nonstrict
-- 7a단계 ship-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   ShipDrive      : 탐침 삭제·정지 중 선회 삭제·수면 P 제어 삭제·선회 부호 반전·후진 조타 반전 삭제·hullCenterY 흘수 부호
--   ShipCheck      : 항행 불가 점검 삭제·항행 연속 횟수 무시·수면 대역 삭제·대역 경계 포함·수평 속도 점검 삭제·속도 연속 횟수 무시
--   NavPack        : 마스크 비트 반전·좌표 → 셀 규칙 변경·격자 밖 판정 삭제·비트 순서 변경·길이 검사 삭제·maxChars 검사 삭제
--   VehicleRules   : 종류별 범위 무시(rangeFor·pickPad)·갑판 하차 높이 삭제·좌우 반전
--   VehicleUiState : NavBlocked 문구 삭제
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect

	local LOGIC = "src/shared/Logic/"
	local DT = 1 / 60

	local CFG = {
		Nav = { ProbeMargin = 40, ProbeMinSpeed = 0.5 },
		Surface = { HoldGain = 3, MaxVerticalSpeed = 10 },
		Check = {
			SpeedTolerance = 1.5,
			StallAllowanceSeconds = 2,
			ViolationTicks = 4,
			NavViolationTicks = 3,
			WaterBand = { Above = 12, Below = 12 },
		},
	}
	local STATS = {
		MaxSpeed = 55,
		ReverseRatio = 0.4,
		Acceleration = 12,
		Deceleration = 6,
		Brake = 20,
		TurnRate = 28,
		StillTurnRatio = 0.25,
		TurnFullSpeedRatio = 0.5,
		Draft = 4,
	}
	local VEHICLE_CFG = {
		Summon = { Range = 90, RangeByKind = { Ship = 220 }, PadOccupyRadius = 14 },
	}
	local DECK_EXIT = { Candidates = { "Right", "Left", "Back", "Front" }, SideOffset = 3.5, Lift = 3.5 }

	local function vec(x, y, z)
		return { x = x, y = y, z = z }
	end

	-- 검사를 돌려 true 를 돌려주면 통과. 오류로 죽으면 실패
	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	-- 원본은 통과하고 변이체는 실패해야 한다
	local function expectKilled(file, find, replace, check)
		expect(passes(check, Mutate.original(LOGIC .. file))).toBe(true)
		expect(passes(check, Mutate.load(LOGIC .. file, find, replace))).toBe(false)
	end

	----------------------------------------------------------------------
	-- ShipDrive
	----------------------------------------------------------------------
	local function drive(Drive, state, input, ctx, dt)
		return Drive.step(CFG, STATS, 1, state, input, ctx or { X = 0, Z = 0, HalfLength = 50 }, dt or DT)
	end

	t.describe("ShipDrive 변이", function()
		t.test("탐침 삭제: 항행 불가 앞에서 전진 속도가 0 이 되지 않는다", function()
			expectKilled(
				"ShipDrive.luau",
				"if navigable(ctx.X + forwardX * reach, ctx.Z + forwardZ * reach) == false then",
				"if false then",
				function(Drive)
					local ctx = {
						X = 0,
						Z = 0,
						HalfLength = 50,
						Navigable = function()
							return false
						end,
					}
					local state, output = drive(Drive, { Speed = 30, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx)
					return output.Blocked == true and state.Speed == 0 and output.Velocity.z == 0
				end
			)
		end)

		t.test("정지 중 선회 삭제: 정지 상태에서 조타해도 돌지 않는다", function()
			expectKilled("ShipDrive.luau", "(still + (1 - still) *", "((1 - still) *", function(Drive)
				local state = drive(Drive, Drive.newState(0, 0), { Throttle = 0, Steer = -1 })
				return state.Yaw > 0 and Drive.turnRate(STATS, 1, 0) > 0
			end)
		end)

		t.test("수면 P 제어 삭제: 흘수선 아래에 있어도 수직 속도가 0", function()
			expectKilled(
				"ShipDrive.luau",
				"if isFinite(ctx.Y) and isFinite(ctx.SurfaceY) then",
				"if false then",
				function(Drive)
					local ctx = { X = 0, Z = 0, HalfLength = 50, Y = 0, SurfaceY = 2 }
					local _, output = drive(Drive, Drive.newState(0, 0), { Throttle = 0, Steer = 0 }, ctx)
					return math.abs(output.Velocity.y - 6) < 1e-9
				end
			)
		end)

		t.test("선회 부호 반전: 오른쪽 입력이 yaw 를 늘린다", function()
			expectKilled(
				"ShipDrive.luau",
				"change = -steer * turnRateOf",
				"change = steer * turnRateOf",
				function(Drive)
					local state = drive(Drive, { Speed = 20, Yaw = 0 }, { Throttle = 1, Steer = 1 })
					return state.Yaw < 0
				end
			)
		end)

		t.test(
			"후진 조타 반전 삭제: 후진 중 오른쪽 입력이 전진 때와 같은 방향으로 돈다",
			function()
				expectKilled(
					"ShipDrive.luau",
					"local direction = if newSpeed < 0 then -1 else 1",
					"local direction = 1",
					function(Drive)
						local state = drive(Drive, { Speed = -20, Yaw = 0 }, { Throttle = -1, Steer = 1 })
						return state.Yaw > 0
					end
				)
			end
		)

		t.test(
			"반대 방향 허용 삭제: 앞이 막혔어도 뒤로 밀리는 속도(후진)는 0 으로 만들지 않는다",
			function()
				expectKilled("ShipDrive.luau", "if newSpeed * direction > 0 then", "if true then", function(Drive)
					local ctx = {
						X = 0,
						Z = 0,
						HalfLength = 50,
						Navigable = function(_, z)
							return z > -90 + 1 -- 앞(-Z)만 막힘
						end,
					}
					-- 약하게 후진 중(-0.4)에 전진 입력: 제동 뒤에도 느린 후진(< ProbeMinSpeed) → 입력 부호(전진)로 앞을 본다. 앞은 막혔지만 후진 속도는 막을 대상이 아니다
					local state, output = drive(Drive, { Speed = -0.4, Yaw = 0 }, { Throttle = 1, Steer = 0 }, ctx)
					return output.Blocked == true and state.Speed < 0
				end)
			end
		)

		t.test("hullCenterY 흘수 부호 반전: 소환 높이가 틀린다", function()
			expectKilled(
				"ShipDrive.luau",
				'waterY - numberOf(stats, "Draft", "stats", false) + halfHeight',
				'waterY + numberOf(stats, "Draft", "stats", false) + halfHeight',
				function(Drive)
					return Drive.hullCenterY(100, STATS, 7) == 103
				end
			)
		end)
	end)

	----------------------------------------------------------------------
	-- ShipCheck
	----------------------------------------------------------------------
	local TICK = 0.25
	local SPEED = 55

	local function checkStep(Check, check, x, y, now, extra)
		local input = { Position = vec(x, y, 0), Now = now, MaxSpeed = SPEED, SurfaceY = 3, Navigable = true }
		for key, value in extra or {} do
			input[key] = value
		end
		return Check.checkStep(CFG, check, input)
	end

	t.describe("ShipCheck 변이", function()
		t.test("항행 불가 점검 삭제: 연속 항행 불가 틱이 Stop(Nav) 이 되지 않는다", function()
			expectKilled("ShipCheck.luau", "if input.Navigable == false then", "if false then", function(Check)
				local check = Check.newCheck(vec(0, 3, 0), 0)
				local verdict
				for tick = 1, CFG.Check.NavViolationTicks do
					check, verdict = checkStep(Check, check, 0, 3, TICK * tick, { Navigable = false })
				end
				return verdict.Stop == true and verdict.Reason == "Nav" and verdict.ReturnTo.x == 0
			end)
		end)

		t.test("항행 연속 횟수 무시: 한 번의 항행 불가 지터에 강제 정지한다", function()
			expectKilled("ShipCheck.luau", "if navTicks >= navViolationTicks then", "if true then", function(Check)
				local check = Check.newCheck(vec(0, 3, 0), 0)
				local _, verdict = checkStep(Check, check, 0, 3, TICK, { Navigable = false })
				return verdict.Stop == false and verdict.NavTicks == 1
			end)
		end)

		t.test("수면 대역 삭제: 높이가 대역을 벗어나도 Stop(Water) 이 아니다", function()
			expectKilled(
				"ShipCheck.luau",
				"if deviation ~= nil and (deviation > above or deviation < -below) then",
				"if false then",
				function(Check)
					local check = Check.newCheck(vec(0, 3, 0), 0)
					local _, high = checkStep(Check, check, 0, 3 + 12.5, TICK)
					local _, low = checkStep(Check, check, 0, 3 - 12.5, TICK)
					return high.Stop == true and high.Reason == "Water" and low.Reason == "Water"
				end
			)
		end)

		t.test("대역 경계 포함: 딱 경계(Above)에서도 멈추면 정상 항해가 오탐된다", function()
			expectKilled("ShipCheck.luau", "(deviation > above or", "(deviation >= above or", function(Check)
				local check = Check.newCheck(vec(0, 3, 0), 0)
				local _, verdict = checkStep(Check, check, 0, 3 + 12, TICK)
				return verdict.Stop == false
			end)
		end)

		t.test("수평 속도 점검 삭제: 순간 이동이 연속 위반으로 잡히지 않는다", function()
			expectKilled("ShipCheck.luau", "if distance > credit then", "if false then", function(Check)
				local check = Check.newCheck(vec(0, 3, 0), 0)
				local verdict
				for tick = 1, CFG.Check.ViolationTicks do
					check, verdict = checkStep(Check, check, 99999, 3, TICK * tick)
				end
				return verdict.Stop == true and verdict.Reason == "Speed" and verdict.ReturnTo.x == 0
			end)
		end)

		t.test("속도 연속 횟수 무시: 한 번의 위반으로 강제 정지한다", function()
			expectKilled("ShipCheck.luau", "if kept.Violations >= violationTicks then", "if true then", function(Check)
				local check = Check.newCheck(vec(0, 3, 0), 0)
				local after, verdict = checkStep(Check, check, 99999, 3, TICK)
				return verdict.Stop == false and verdict.Violations == 1 and after.LastGood.x == 0
			end)
		end)
	end)

	----------------------------------------------------------------------
	-- NavPack
	----------------------------------------------------------------------
	-- 8열 1행(원점 (0, 0), 셀 10): 셀 0·2·3·7 이 항행 가능 → Data "jQ=="
	local function mask8()
		local classes = { 1, 0, 1, 1, 0, 0, 0, 1 }
		local chars = {}
		for index, class in classes do
			chars[index] = string.char(class)
		end
		return { OriginX = 0, OriginZ = 0, CellSize = 10, Cols = 8, Rows = 1, Class = table.concat(chars) }
	end

	t.describe("NavPack 변이", function()
		t.test("마스크 비트 반전: 항행 가능 셀이 불가로 나온다", function()
			expectKilled(
				"NavPack.luau",
				"return bit32.band(bit32.rshift(byte, bit32.band(n, 7)), 1) == 1",
				"return bit32.band(bit32.rshift(byte, bit32.band(n, 7)), 1) == 0",
				function(Pack)
					local mask = Pack.decode(Pack.encode(mask8(), { 1 }))
					return Pack.isNavigable(mask, 5, 5) == true and Pack.isNavigable(mask, 15, 5) == false
				end
			)
		end)

		t.test(
			"좌표 → 셀 규칙 변경(floor → 반올림): 셀 경계 안쪽이 다음 셀로 읽힌다",
			function()
				expectKilled(
					"NavPack.luau",
					"local col = math.floor((x - mask.OriginX) / mask.CellSize)",
					"local col = math.floor((x - mask.OriginX) / mask.CellSize + 0.5)",
					function(Pack)
						local mask = Pack.decode(Pack.encode(mask8(), { 1 }))
						-- x = 6 은 셀 0(항행 가능), 반올림하면 셀 1(항행 불가)
						return Pack.isNavigable(mask, 6, 5) == true and Pack.isNavigable(mask, 19.9, 5) == false
					end
				)
			end
		)

		t.test("격자 밖 판정 삭제: 밖의 점이 항행 가능으로 나온다", function()
			expectKilled(
				"NavPack.luau",
				"if not (col >= 0 and col < mask.Cols and row >= 0 and row < mask.Rows) then",
				"if false then",
				function(Pack)
					local all = {}
					for index = 1, 16 do
						all[index] = ""
					end
					local mask = Pack.decode(
						Pack.encode(
							{ OriginX = 0, OriginZ = 0, CellSize = 10, Cols = 8, Rows = 2, Class = table.concat(all) },
							{ 1 }
						)
					)
					-- 8열 2행 모두 항행 가능: 오른쪽·왼쪽 밖은 옆 행의 비트로 읽히지 않아야 한다
					return Pack.isNavigable(mask, 5, 5) == true
						and Pack.isNavigable(mask, 75, 15) == true
						and Pack.isNavigable(mask, 85, 5) == false
						and Pack.isNavigable(mask, -5, 15) == false
						and Pack.isNavigable(mask, 5, -5) == false
						and Pack.isNavigable(mask, 5, 25) == false
				end
			)
		end)

		t.test(
			"비트 순서 변경(최하위 먼저 → 최상위 먼저): 형식 문자열이 달라진다",
			function()
				expectKilled(
					"NavPack.luau",
					"bit32.lshift(1, bit32.band(n, 7))",
					"bit32.rshift(128, bit32.band(n, 7))",
					function(Pack)
						return Pack.encode(mask8(), { 1 }).Data == "jQ=="
					end
				)
			end
		)

		t.test("길이 검사 삭제: 길이가 어긋난 Data 가 nil 이 아니거나 오류가 난다", function()
			expectKilled("NavPack.luau", "if #data ~= expectedLength then", "if false then", function(Pack)
				local packed = Pack.encode(mask8(), { 1 })
				packed.Data = "jQ="
				local short = Pack.decode(packed)
				packed.Data = "jQ==AAAA"
				return short == nil and Pack.decode(packed) == nil
			end)
		end)

		t.test("maxChars 검사 삭제: 전송 상한을 넘는 응답이 채택된다", function()
			expectKilled(
				"NavPack.luau",
				"if isFinite(maxChars) and #data > (maxChars :: number) then",
				"if false then",
				function(Pack)
					local packed = Pack.encode(mask8(), { 1 })
					return Pack.decode(packed, 3) == nil and Pack.decode(packed, 4) ~= nil
				end
			)
		end)
	end)

	----------------------------------------------------------------------
	-- VehicleRules·VehicleUiState
	----------------------------------------------------------------------
	local function pad(id, kind, x)
		return { Id = id, Kind = kind, x = x, z = 0, Yaw = 0 }
	end

	t.describe("VehicleRules·VehicleUiState 변이", function()
		t.test("종류별 범위 무시(rangeFor 가 항상 기본 Range)", function()
			expectKilled(
				"VehicleRules.luau",
				"return specific",
				'return numberOf(summon, "Range", "Summon")',
				function(Rules)
					return Rules.rangeFor(VEHICLE_CFG, "Ship") == 220 and Rules.rangeFor(VEHICLE_CFG, "Ground") == 90
				end
			)
		end)

		t.test("pickPad 가 종류별 범위를 안 씀: 함선 지점이 기본 Range 로만 판정된다", function()
			expectKilled(
				"VehicleRules.luau",
				"local range = VehicleRules.rangeFor(cfg, kind)",
				'local range = numberOf(summon, "Range", "Summon")',
				function(Rules)
					local origin = { x = 0, z = 0 }
					local ship = Rules.pickPad(VEHICLE_CFG, "Ship", { pad("S1", "Ship", 200) }, origin, {})
					local ground = Rules.pickPad(VEHICLE_CFG, "Ground", { pad("G1", "Ground", 200) }, origin, {})
					return ship == Rules.PadStatus.Ready and ground == Rules.PadStatus.NoPad
				end
			)
		end)

		t.test(
			"pickPad 가 선체 상자를 무시: 중심이 멀어도 선체가 걸친 함선 아래 지점이 자유로 판정된다",
			function()
				expectKilled(
					"VehicleRules.luau",
					"return outX * outX + outZ * outZ <= occupyRadius * occupyRadius",
					"return false",
					function(Rules)
						local origin = { x = 0, z = 0 }
						local busy = Rules.pickPad(
							VEHICLE_CFG,
							"Ship",
							{ pad("S1", "Ship", 150) },
							origin,
							{ { x = 90, z = 0, Hull = { HalfX = 20, HalfZ = 100, AxisX = 0, AxisZ = 1 } } }
						)
						return busy == Rules.PadStatus.Busy
					end
				)
			end
		)

		t.test("갑판 하차 높이 삭제: 후보가 좌석 높이(발이 갑판 아래)로 나온다", function()
			expectKilled("VehicleRules.luau", "local y = seatPos.y + lift", "local y = seatPos.y", function(Rules)
				local result = Rules.deckExitCandidates(DECK_EXIT, vec(0, 10, 0), { x = 0, z = -1 })
				return result[1].Position.y == 13.5
			end)
		end)

		t.test("갑판 하차 좌우 반전: Right 후보가 왼쪽으로 나온다", function()
			expectKilled(
				"VehicleRules.luau",
				"position = { x = seatPos.x + rx * sideOffset, y = y, z = seatPos.z + rz * sideOffset }",
				"position = { x = seatPos.x - rx * sideOffset, y = y, z = seatPos.z - rz * sideOffset }",
				function(Rules)
					local result = Rules.deckExitCandidates(DECK_EXIT, vec(0, 10, 0), { x = 0, z = -1 })
					return result[1].Name == "Right" and result[1].Position.x == 3.5
				end
			)
		end)

		t.test("NavBlocked 문구 삭제: 막혀도 속도 문구에 경고가 붙지 않는다", function()
			expectKilled(
				"VehicleUiState.luau",
				"if visible and input.NavBlocked == true then",
				"if false then",
				function(State)
					local strings = {
						Vehicle = {
							RoleDriver = "D",
							RolePassenger = "P",
							Speed = "속도 %d",
							Health = "%d/%d",
							HintPc = "[%s]",
							ExitKey = "Space",
							KeyNames = {},
							SpeedWithWarning = "%s · %s",
							ShipNavBlocked = "항행 불가 구간",
						},
					}
					local input = {
						Role = "Driver",
						SpeedStuds = 12,
						Health = 1,
						MaxHealth = 2,
						IsTouch = false,
						Cfg = { Client = { SpeedDisplayScale = 1 } },
						Ui = { HealthLowFraction = 0.25 },
						Strings = strings,
						NavBlocked = true,
					}
					local blocked = State.hudCompute(input)
					input.NavBlocked = false
					return blocked.SpeedText == "속도 12 · 항행 불가 구간"
						and State.hudCompute(input).SpeedText == "속도 12"
				end
			)
		end)
	end)
end
