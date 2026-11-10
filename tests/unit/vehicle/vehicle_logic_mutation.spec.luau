--!nonstrict
-- 6a단계 vehicle-logic 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   VehicleRules   : 플레이어당 1대 규칙 삭제·항모 예외 삭제·항모끼리만 교체 / 가장 가까운 패드 → 가장 먼 패드·동률 Id 반전 / 패드 거리·점유 검사 삭제(경계 포함) / 쿨다운·해금·생존·준비 검사 삭제
--                    / 진영·소환 종류 검사 삭제 / 상한의 대체 몫 무시 / 교차 탑승 금지·괴수 탑승 허용 / 탑승 거리·점유·파괴·이미 앉음·잠금 검사 삭제 / 운전석 예약 삭제 / 방치·복귀·리스폰 상태 기계 / 기본 차량 점 고르기
--   VehicleDrive   : 후진 조향 반전 삭제·가속 한도 삭제·제동 삭제·제자리 회전 삭제·전차 제자리 회전 삭제·고속 감쇠 삭제·조향 부호 반전·배율 무시·MoveDirection 분해 부호·forwardSpeed 부호·입력 정리·topSpeed
--   VehicleCheck   : 속도 점검 삭제·연속 횟수 무시·경계 변경·위반 중 기준 갱신·예산 상한 삭제·수직 거리 포함·높이 점검 삭제
--   VehicleDamage  : 피아 대상 선정(운전자 우선) 반전·종류 배율 무시·Bullet 배율 1.0·이미 0 인 내구도 재파괴·내구도 자르기 삭제·최소 1 삭제
--   VehicleUiState : 열기 버튼 진영 검사 삭제·낡은 스냅샷 채택·하차 버튼 터치만 삭제·전투 HUD 숨김 삭제·줄 상태 순서(Disabled·Cooldown)·하차 버튼 reserves 회피 삭제·좁은 화면 줄 수
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게).
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Registry = t.load("shared/Data/Vehicles")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local VehicleConfig = t.load("shared/Config/Vehicle")

	local LOGIC = "src/shared/Logic/"

	local function same(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then
			return a == b
		end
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
	local function near(a, b)
		return math.abs(a - b) < 1e-9
	end
	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end

	----------------------------------------------------------------------
	-- VehicleRules
	----------------------------------------------------------------------
	local RCFG = {
		Summon = {
			Cooldown = 10,
			Range = 90,
			PadOccupyRadius = 14,
			MaxTotalVehicles = 5,
			EnabledClasses = { Ground = true, Air = false, Ship = false },
			SummonFactions = { Monster = false, Military = true, Civilian = false },
		},
		Board = {
			AllowedFactions = { Monster = false, Military = true, Civilian = true },
			MaxDistance = 16,
			DriverOwnerOnly = true,
		},
		Default = { AbandonSeconds = 120, ReturnMinDistance = 30, RespawnSeconds = 45 },
	}
	local function info(keep)
		return {
			Class = "Ground",
			Faction = "Military",
			SummonPadKind = "Ground",
			KeepOnResummon = keep,
			Seats = { Driver = "SeatDriver", Passengers = {} },
			Sort = 1,
		}
	end
	local CARRIERS = {
		List = {},
		Classes = {},
		PadKinds = {},
		Info = { A = info(false), B = info(false), C = info(true), D = info(true) },
	}

	local function summon(extra)
		return overlay({
			VehicleId = "Mil_Tank_T1",
			Faction = "Military",
			Alive = true,
			Ready = true,
			Unlocked = true,
			Now = 1000,
			LastSummonAt = nil,
			PlayerPos = { x = 0, z = 0 },
			Pads = { { Id = "G1", Kind = "Ground", x = 20, z = 0, Yaw = 0 } },
			Vehicles = {},
			LiveCount = 0,
			ReplacedCount = 0,
		}, extra)
	end
	local function codeOf(M, extra)
		return (M.checkSummon(RCFG, Registry, summon(extra)))
	end
	local function board(extra)
		return overlay({
			HasBody = true,
			Faction = "Military",
			Alive = true,
			SpawnHeld = false,
			VehicleAlive = true,
			Distance = 5,
			Role = "Driver",
			SeatOccupied = false,
			AlreadySeated = false,
			Now = 100,
			PlayerUserId = 11,
		}, extra)
	end
	local function pad(id, x)
		return { Id = id, Kind = "Ground", x = x, z = 0, Yaw = 0 }
	end

	local rulesChecks = {
		["새 일반 차량을 소환하면 이전 일반 차량이 디스폰 대상이다(플레이어당 1대)"] = function(
			M
		)
			return same(M.planResummon(CARRIERS, { { Key = "a", VehicleId = "A" } }, "B"), { "a" })
		end,
		["항공모함은 일반 차량 소환으로 사라지지 않는다"] = function(M)
			local owned = { { Key = "c", VehicleId = "C" }, { Key = "a", VehicleId = "A" } }
			return same(M.planResummon(CARRIERS, owned, "B"), { "a" })
		end,
		["새 항모는 같은 ID 의 이전 항모만 교체한다(다른 항모·일반 차량은 그대로)"] = function(
			M
		)
			local owned =
				{ { Key = "d", VehicleId = "D" }, { Key = "a", VehicleId = "A" }, { Key = "c", VehicleId = "C" } }
			return same(M.planResummon(CARRIERS, owned, "C"), { "c" })
		end,
		["가장 가까운 자유 패드를 고른다"] = function(M)
			local status, chosen = M.pickPad(RCFG, "Ground", { pad("far", 60), pad("near", 10) }, { x = 0, z = 0 }, {})
			return status == "Ready" and chosen.Id == "near"
		end,
		["거리가 같은 패드는 Id 사전순"] = function(M)
			local _, chosen = M.pickPad(RCFG, "Ground", { pad("B", 10), pad("A", -10) }, { x = 0, z = 0 }, {})
			return chosen.Id == "A"
		end,
		["패드는 범위 안(경계 포함)에서만 쓴다"] = function(M)
			local origin = { x = 0, z = 0 }
			return M.pickPad(RCFG, "Ground", { pad("G", 90) }, origin, {}) == "Ready"
				and M.pickPad(RCFG, "Ground", { pad("G", 90.5) }, origin, {}) == "NoPad"
		end,
		["차량이 올라 있는 패드는 사용 중(반경 경계 포함)"] = function(M)
			local origin = { x = 0, z = 0 }
			return M.pickPad(RCFG, "Ground", { pad("G", 20) }, origin, { { x = 20, z = 0 } }) == "Busy"
				and M.pickPad(RCFG, "Ground", { pad("G", 20) }, origin, { { x = 34, z = 0 } }) == "Busy"
				and M.pickPad(RCFG, "Ground", { pad("G", 20) }, origin, { { x = 34.5, z = 0 } }) == "Ready"
		end,
		["패드 종류가 맞아야 한다"] = function(M)
			local air = { Id = "A", Kind = "Air", x = 5, z = 0, Yaw = 0 }
			return M.pickPad(RCFG, "Ground", { air }, { x = 0, z = 0 }, {}) == "NoPad"
		end,
		["쿨다운 중에는 소환 못 하고 경계(정확히 Cooldown 초)에서 풀린다"] = function(M)
			return codeOf(M, { LastSummonAt = 995 }) == "Cooldown" and codeOf(M, { LastSummonAt = 990 }) == "Ok"
		end,
		["해금하지 않았으면 소환 못 한다"] = function(M)
			return codeOf(M, { Unlocked = false }) == "NotUnlocked"
		end,
		["죽어 있으면 소환 못 한다"] = function(M)
			return codeOf(M, { Alive = false }) == "NotAlive"
		end,
		["맵이 준비되지 않았으면 소환 못 한다"] = function(M)
			return codeOf(M, { Ready = false }) == "NotReady"
		end,
		["소환이 꺼진 종류(항공)는 소환 못 한다"] = function(M)
			return codeOf(M, { VehicleId = "Mil_Fighter_T1" }) == "Disabled"
		end,
		["다른 진영의 차량(군인이 민간 차량)은 소환 못 한다"] = function(M)
			return codeOf(M, { VehicleId = "Civ_Vehicle_1" }) == "WrongFaction"
				and codeOf(M, { Faction = "Monster" }) == "WrongFaction"
		end,
		["소환 진영 허용 표(Civilian = false)를 지킨다"] = function(M)
			return codeOf(M, { Faction = "Civilian", VehicleId = "Civ_Vehicle_1" }) == "WrongFaction"
		end,
		["서버 전체 차량 상한(대체 몫을 뺀 뒤 비교)"] = function(M)
			return codeOf(M, { LiveCount = 4 }) == "Ok"
				and codeOf(M, { LiveCount = 5 }) == "LimitReached"
				and codeOf(M, { LiveCount = 5, ReplacedCount = 1 }) == "Ok"
		end,
		["군인·민간인 모두 탑승 가능(교차 탑승)"] = function(M)
			return M.canBoard(RCFG, board({ Faction = "Civilian" })) == "Ok"
				and M.canBoard(RCFG, board({ Faction = "Military", Role = "Passenger" })) == "Ok"
		end,
		["괴수는 탑승 불가"] = function(M)
			return M.canBoard(RCFG, board({ Faction = "Monster" })) == "WrongFaction"
		end,
		["탑승 거리 검사(경계 포함)"] = function(M)
			return M.canBoard(RCFG, board({ Distance = 16 })) == "Ok"
				and M.canBoard(RCFG, board({ Distance = 16.5 })) == "TooFar"
		end,
		["이미 누가 앉은 좌석은 탑승 불가"] = function(M)
			return M.canBoard(RCFG, board({ SeatOccupied = true })) == "Occupied"
		end,
		["파괴된 차량·이미 앉은 사람은 탑승 불가"] = function(M)
			return M.canBoard(RCFG, board({ VehicleAlive = false })) == "Destroyed"
				and M.canBoard(RCFG, board({ AlreadySeated = true })) == "AlreadySeated"
		end,
		["재탑승 잠금은 모든 좌석, 운전 잠금은 운전석만"] = function(M)
			return M.canBoard(RCFG, board({ ReseatLockedUntil = 101, Role = "Passenger" })) == "Locked"
				and M.canBoard(RCFG, board({ DriveLockedUntil = 101 })) == "Locked"
				and M.canBoard(RCFG, board({ DriveLockedUntil = 101, Role = "Passenger" })) == "Ok"
		end,
		["운전석 예약: 소유자 있는 차량의 운전석은 소유자만(설정을 켰을 때)"] = function(M)
			return M.canBoard(RCFG, board({ OwnerUserId = 99 })) == "DriverReserved"
				and M.canBoard(RCFG, board({ OwnerUserId = 11 })) == "Ok"
		end,
		["죽은 사람·스폰 게이트 닫힘은 탑승 불가"] = function(M)
			return M.canBoard(RCFG, board({ Alive = false })) == "NotAlive"
				and M.canBoard(RCFG, board({ SpawnHeld = true })) == "SpawnHeld"
		end,
		["방치: 빈 채로 AbandonSeconds 가 지나면(경계 포함) 멀리 있는 차량을 되돌린다"] = function(
			M
		)
			local state = M.defaultStep(
				RCFG,
				M.newDefaultState(),
				{ Now = 0, Occupied = false, Destroyed = false, DistanceFromHome = 99 }
			)
			local _, early =
				M.defaultStep(RCFG, state, { Now = 119, Occupied = false, Destroyed = false, DistanceFromHome = 99 })
			local _, due =
				M.defaultStep(RCFG, state, { Now = 120, Occupied = false, Destroyed = false, DistanceFromHome = 99 })
			return early == "None" and due == "ReturnHome"
		end,
		["방치: 제자리 근처(ReturnMinDistance 미만)면 되돌리지 않는다"] = function(M)
			local state = M.defaultStep(
				RCFG,
				M.newDefaultState(),
				{ Now = 0, Occupied = false, Destroyed = false, DistanceFromHome = 5 }
			)
			local _, near_ =
				M.defaultStep(RCFG, state, { Now = 120, Occupied = false, Destroyed = false, DistanceFromHome = 5 })
			local _, edge =
				M.defaultStep(RCFG, state, { Now = 120, Occupied = false, Destroyed = false, DistanceFromHome = 30 })
			return near_ == "None" and edge == "ReturnHome"
		end,
		["탑승하면 방치 타이머가 리셋된다"] = function(M)
			local state = M.defaultStep(
				RCFG,
				M.newDefaultState(),
				{ Now = 0, Occupied = false, Destroyed = false, DistanceFromHome = 99 }
			)
			state = M.defaultStep(RCFG, state, { Now = 100, Occupied = true, Destroyed = false, DistanceFromHome = 99 })
			local _, action =
				M.defaultStep(RCFG, state, { Now = 130, Occupied = false, Destroyed = false, DistanceFromHome = 99 })
			return state.EmptySince == nil and action == "None"
		end,
		["파괴되면 RespawnSeconds 뒤(경계 포함)에 Respawn"] = function(M)
			local state = M.defaultStep(
				RCFG,
				M.newDefaultState(),
				{ Now = 10, Occupied = false, Destroyed = true, DistanceFromHome = 0 }
			)
			local _, early =
				M.defaultStep(RCFG, state, { Now = 54, Occupied = false, Destroyed = true, DistanceFromHome = 0 })
			local _, due =
				M.defaultStep(RCFG, state, { Now = 55, Occupied = false, Destroyed = false, DistanceFromHome = 0 })
			return state.Phase == "Down" and early == "None" and due == "Respawn"
		end,
		["기본 차량 점은 전체에서 고르게 뽑는다"] = function(M)
			local points = {}
			for index = 1, 10 do
				table.insert(points, index)
			end
			return same(M.pickDefaultPoints(points, 5), { 1, 3, 5, 7, 9 })
		end,
	}

	----------------------------------------------------------------------
	-- VehicleDrive
	----------------------------------------------------------------------
	local CAR = {
		MaxSpeed = 40,
		ReverseRatio = 0.5,
		Acceleration = 20,
		Deceleration = 10,
		Brake = 40,
		TurnRate = 90,
		PivotTurn = false,
		MinTurnSpeed = 5,
		TurnSpeedFalloff = 0.5,
	}
	local TANK = table.clone(CAR)
	TANK.PivotTurn = true
	local function drive(M, d, speed, throttle, steer, dt, scale)
		local _, out = M.step(d, scale, { Speed = speed }, { Throttle = throttle, Steer = steer }, dt)
		return out
	end

	local driveChecks = {
		["후진 중에는 조향이 뒤집힌다"] = function(M)
			return drive(M, CAR, -10, -1, 1, 0).YawRate > 0 and drive(M, CAR, 10, 1, 1, 0).YawRate < 0
		end,
		["가속은 Acceleration × dt 이고 목표를 넘지 않는다"] = function(M)
			return near(drive(M, CAR, 0, 1, 0, 0.1).Speed, 2) and drive(M, CAR, 39, 1, 0, 1).Speed == 40
		end,
		["전진 중 후진 입력은 Brake 로 줄고 목표까지 간다"] = function(M)
			return near(drive(M, CAR, 20, -1, 0, 0.25).Speed, 10) and drive(M, CAR, 5, -1, 0, 1).Speed == -20
		end,
		["입력이 없으면 자연 감속하고 0 을 넘지 않는다"] = function(M)
			return near(drive(M, CAR, 20, 0, 0, 0.5).Speed, 15) and drive(M, CAR, 3, 0, 0, 1).Speed == 0
		end,
		["일반 차는 정지 중 제자리 회전을 못 한다"] = function(M)
			return drive(M, CAR, 0, 0, 1, 0.1).YawRate == 0
		end,
		["전차(PivotTurn)는 정지 중에도 제자리 회전한다"] = function(M)
			return near(drive(M, TANK, 0, 0, 1, 0.1).YawRate, -math.rad(90))
		end,
		["최고 속도에서 회전이 줄어든다(고속 감쇠)"] = function(M)
			return near(drive(M, TANK, 40, 1, 1, 0).YawRate, -math.rad(90) * 0.5)
		end,
		["오른쪽 입력은 음수, 왼쪽 입력은 양수 YawRate"] = function(M)
			return drive(M, TANK, 0, 0, 1, 0.1).YawRate < 0 and drive(M, TANK, 0, 0, -1, 0.1).YawRate > 0
		end,
		["속도 배율이 최고 속도에 곱해진다"] = function(M)
			return near(drive(M, CAR, 0, 1, 0, 0.1, 2).TargetSpeed, 80)
		end,
		["MoveDirection 분해: 앞 = 전진, 오른쪽 = 조향 +"] = function(M)
			local throttle, steer = M.inputFromMove(0, -1, 0, -1)
			local throttle2, steer2 = M.inputFromMove(1, 0, 0, -1)
			return near(throttle, 1) and near(steer, 0) and near(throttle2, 0) and near(steer2, 1)
		end,
		["forwardSpeed 는 부호가 있다(후진은 음수)"] = function(M)
			return near(M.forwardSpeed(0, 10, 0, -1), -10) and near(M.forwardSpeed(0, -10, 0, -1), 10)
		end,
		["입력 정리: 범위 밖은 자르고 데드존 미만은 0"] = function(M)
			local throttle, steer = M.sanitizeInput(5, 0.01, 0.05)
			return throttle == 1 and steer == 0
		end,
		["topSpeed 는 전진·후진 중 더 큰 값"] = function(M)
			local reversing = table.clone(CAR)
			reversing.ReverseRatio = 2
			return M.topSpeed(reversing, 1) == 80 and M.topSpeed(CAR, 1.5) == 60
		end,
	}

	----------------------------------------------------------------------
	-- VehicleCheck
	----------------------------------------------------------------------
	local CCFG = { SpeedTolerance = 1.5, StallAllowanceSeconds = 2, ViolationTicks = 3, MaxHeightAboveGround = 60 }
	local function cpos(x, y, z)
		return { x = x, y = y or 0, z = z or 0 }
	end
	local function cstep(M, check, position, now)
		return M.checkStep(CCFG, check, { Position = position, Now = now, MaxSpeed = 40, BaseY = 0 })
	end

	local checkChecks = {
		["순간 이동은 속도 위반으로 멈춘다"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			local verdict
			for tick = 1, 3 do
				check, verdict = cstep(M, check, cpos(500), tick * 0.5)
			end
			return verdict.Stop == true and verdict.Reason == "Speed"
		end,
		["정상 속도(한도 이내)는 위반이 아니다"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			local ok = true
			for tick = 1, 10 do
				local verdict
				check, verdict = cstep(M, check, cpos(tick * 20), tick * 0.5)
				ok = ok and verdict.Stop == false and verdict.Violations == 0
			end
			return ok
		end,
		["연속 ViolationTicks(3) 번째에서 멈춘다(2 번째까지는 아니다)"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			local first, second, third
			check, first = cstep(M, check, cpos(500), 0.5)
			check, second = cstep(M, check, cpos(500), 1)
			check, third = cstep(M, check, cpos(500), 1.5)
			return first.Stop == false and second.Stop == false and second.Violations == 2 and third.Stop == true
		end,
		["위반 중에도 기준(LastGood·LastGoodAt)은 그대로"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			local after = cstep(M, check, cpos(1000), 0.5)
			return after.LastGood.x == 0 and after.LastGoodAt == 0 and after.Violations == 1
		end,
		["예산은 한도 × StallAllowanceSeconds 를 넘지 못한다"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			local _, okJump = cstep(M, check, cpos(120), 1000)
			local _, badJump = cstep(M, check, cpos(121), 1000)
			return okJump.Violations == 0 and badJump.Violations == 1
		end,
		["정상 점검 한 번이면 연속 위반 횟수가 리셋된다"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			check = cstep(M, check, cpos(500), 0.5)
			local reset = cstep(M, check, cpos(10), 1)
			local _, again = cstep(M, reset, cpos(900), 1.5)
			return reset.Violations == 0 and again.Violations == 1
		end,
		["수직 이동(낙하)만으로는 속도 위반이 아니다"] = function(M)
			local check = M.newCheck(cpos(0, 50, 0), 0)
			local _, verdict = cstep(M, check, cpos(0, -400, 0), 0.5)
			return verdict.Violations == 0 and verdict.Stop == false
		end,
		["지면 위 높이 한도를 넘으면 즉시 멈춘다(경계 포함)"] = function(M)
			local check = M.newCheck(cpos(0), 0)
			local _, edge = cstep(M, check, cpos(0, 60, 0), 0.5)
			local _, high = cstep(M, check, cpos(0, 61, 0), 0.5)
			return edge.Stop == false and high.Stop == true and high.Reason == "Height"
		end,
	}

	----------------------------------------------------------------------
	-- VehicleDamage
	----------------------------------------------------------------------
	local DCFG = {
		DamageMultiplier = { Bullet = 0.05, Heavy = 1, Explosion = 1, Melee = 0.5, Environment = 1 },
		Destroy = { OccupantFate = "Kill" },
	}
	local damageChecks = {
		["피해자 선정: 운전자가 있으면 운전자가 우선"] = function(M)
			local kind, id = M.relationTarget(11, 22)
			local ownerKind, ownerId = M.relationTarget(nil, 22)
			return kind == "Driver" and id == 11 and ownerKind == "Owner" and ownerId == 22
		end,
		["종류 배율이 곱해진다(Bullet 은 매우 낮다)"] = function(M)
			return near(M.finalAmount(DCFG, 100, "Bullet", 1), 5) and near(M.finalAmount(DCFG, 100, "Heavy", 1), 100)
		end,
		["Melee 배율은 Bullet 보다 높고 Heavy 보다 낮다"] = function(M)
			local melee = M.finalAmount(DCFG, 100, "Melee", 1)
			return melee > M.finalAmount(DCFG, 100, "Bullet", 1) and melee < M.finalAmount(DCFG, 100, "Heavy", 1)
		end,
		["이미 0 인 차량은 다시 파괴되지 않는다"] = function(M)
			local result = M.apply(100, 0, 50)
			return result.Destroyed == false and result.Effective == 0
		end,
		["남은 내구도만큼만 깎이고 파괴를 알린다"] = function(M)
			local result = M.apply(100, 40, 999)
			return result.Health == 0 and result.Effective == 40 and result.Destroyed == true
		end,
		["내구도가 최대보다 크면 최대로 자른다"] = function(M)
			return M.apply(100, 150, 10).Health == 90
		end,
		["체력 개조: 살아 있으면 최소 1 을 남긴다"] = function(M)
			return M.rescaleHealth(100, 0.001, 100) == 1 and M.rescaleHealth(100, 50, 200) == 100
		end,
	}

	----------------------------------------------------------------------
	-- VehicleUiState
	----------------------------------------------------------------------
	local function summonVm(M, extra)
		local data = overlay({
			Faction = "Military",
			MilitaryFaction = "Military",
			Phase = "Alive",
			AlivePhase = "Alive",
			Registry = Registry,
			Cfg = VehicleConfig,
			Strings = Strings,
			Unlocked = { Mil_Tank_T1 = true, Mil_Fighter_T1 = true },
			Snapshot = { Seq = 1, Pads = { Ground = "Ready", Air = "Ready" }, CooldownEndsAt = 0 },
			Now = 100,
		}, extra)
		return M.summonCompute(data)
	end
	local function rowStatus(vm, id)
		for _, row in vm.Rows do
			if row.VehicleId == id then
				return row.Status
			end
		end
		return nil
	end
	local function overlaps(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end
	local RESERVES = { Jump = { 130, 130 }, Thumbstick = { 230, 230 } }

	local uiChecks = {
		["열기 버튼은 군대 진영에서만 보인다"] = function(M)
			return summonVm(M).ButtonVisible == true
				and summonVm(M, { Faction = "Monster" }).ButtonVisible == false
				and summonVm(M, { Faction = "Civilian" }).ButtonVisible == false
		end,
		["열기 버튼은 살아 있을 때만 보인다"] = function(M)
			return summonVm(M, { Phase = "Dead" }).ButtonVisible == false
		end,
		["줄 상태: 소환이 꺼진 차량은 해금과 무관하게 Disabled"] = function(M)
			-- 7a: 함선도 켜져서 종류 스위치를 끈 설정 사본(함선 Ship = false)으로 확인한다
			local off = table.clone(VehicleConfig)
			off.Summon = table.clone(VehicleConfig.Summon)
			off.Summon.EnabledClasses = { Ground = true, Air = true, Ship = false }
			return rowStatus(summonVm(M, { Cfg = off }), "Mil_Destroyer_T1") == "Disabled"
				and rowStatus(summonVm(M, { Cfg = off, Unlocked = {} }), "Mil_Destroyer_T1") == "Disabled"
		end,
		["줄 상태: 쿨다운 중에는 패드가 비어 있어도 Cooldown"] = function(M)
			local snapshot = { Seq = 1, Pads = { Ground = "Ready" }, CooldownEndsAt = 105 }
			return rowStatus(summonVm(M, { Snapshot = snapshot }), "Mil_Tank_T1") == "Cooldown"
		end,
		["줄 상태: 해금하지 않으면 Locked"] = function(M)
			return rowStatus(summonVm(M, { Unlocked = {} }), "Mil_Tank_T1") == "Locked"
		end,
		["낡은(같거나 이전) 스냅샷은 버린다"] = function(M)
			return M.acceptSnapshot(5, 6) == true
				and M.acceptSnapshot(5, 5) == false
				and M.acceptSnapshot(5, 4) == false
		end,
		["정수가 아닌 스냅샷 번호는 버린다"] = function(M)
			return M.acceptSnapshot(nil, 1.5) == false and M.acceptSnapshot(nil, 1) == true
		end,
		["하차 버튼은 터치에서만, PC 안내는 PC 에서만"] = function(M)
			local function hud(touch)
				return M.hudCompute({
					Role = "Driver",
					SpeedStuds = 10,
					Health = 5,
					MaxHealth = 10,
					IsTouch = touch,
					Cfg = VehicleConfig,
					Ui = Ui.VehicleHud,
					Strings = Strings,
				})
			end
			return hud(true).ExitVisible == true
				and hud(false).ExitVisible == false
				and hud(true).HintVisible == false
				and hud(false).HintVisible == true
		end,
		["탑승 중이면 전투 HUD 를 숨긴다"] = function(M)
			return M.shouldHideCombatHud(true) == true and M.shouldHideCombatHud(false) == false
		end,
		["하차 버튼은 점프·이동 스틱 영역을 피한다"] = function(M)
			local screen = { w = 300, h = 400 }
			local layout = M.hudLayout(Ui, screen, RESERVES, {})
			local jump = { x = screen.w - 130, y = screen.h - 130, w = 130, h = 130 }
			local stick = { x = 0, y = screen.h - 230, w = 230, h = 230 }
			return not overlaps(layout.Exit, jump) and not overlaps(layout.Exit, stick)
		end,
		["좁은 세로 화면에서는 열기 버튼이 카운트다운 두 줄만큼 더 아래"] = function(M)
			local narrow = M.openButtonRect(Ui, { w = 360, h = 640 })
			local wide = M.openButtonRect(Ui, { w = 1280, h = 720 })
			return narrow.y > wide.y
		end,
	}

	----------------------------------------------------------------------
	-- 변이 목록: 한 줄에 "모듈 ||| 설명 ||| 바꿀 문자열 ||| 대체 ||| 검사 이름" (\n·\t 는 줄바꿈·탭, <empty> 는 빈 문자열).
	-- 긴 줄이 포맷터에 의해 여러 줄로 늘어나지 않게 긴 문자열 한 덩어리로 둔다.
	----------------------------------------------------------------------
	local MUTATIONS = [==[
VehicleRules ||| 플레이어당 1대 규칙 삭제(이전 일반 차량이 남는다) ||| replaced = not info.KeepOnResummon ||| replaced = false ||| 새 일반 차량을 소환하면 이전 일반 차량이 디스폰 대상이다(플레이어당 1대)
VehicleRules ||| 항공모함 예외 삭제(항모도 사라진다) ||| replaced = not info.KeepOnResummon ||| replaced = true ||| 항공모함은 일반 차량 소환으로 사라지지 않는다
VehicleRules ||| 새 항모가 다른 ID 항모까지 교체 ||| replaced = info.KeepOnResummon and entry.VehicleId == vehicleId ||| replaced = info.KeepOnResummon ||| 새 항모는 같은 ID 의 이전 항모만 교체한다(다른 항모·일반 차량은 그대로)
VehicleRules ||| 가장 가까운 패드 → 가장 먼 패드 ||| distance < bestDistance or ||| distance > bestDistance or ||| 가장 가까운 자유 패드를 고른다
VehicleRules ||| 동률 Id 순서 반전 ||| pad.Id < best.Id ||| pad.Id > best.Id ||| 거리가 같은 패드는 Id 사전순
VehicleRules ||| 패드 거리 검사 삭제 ||| if distance <= range then ||| if true then ||| 패드는 범위 안(경계 포함)에서만 쓴다
VehicleRules ||| 패드 거리 경계 제외(<) ||| if distance <= range then ||| if distance < range then ||| 패드는 범위 안(경계 포함)에서만 쓴다
VehicleRules ||| 패드 점유 검사 삭제 ||| <= occupyRadius then ||| < 0 then ||| 차량이 올라 있는 패드는 사용 중(반경 경계 포함)
VehicleRules ||| 패드 점유 경계 제외(<) ||| <= occupyRadius then ||| < occupyRadius then ||| 차량이 올라 있는 패드는 사용 중(반경 경계 포함)
VehicleRules ||| 패드 종류 검사 삭제 ||| if pad.Kind == kind then ||| if true then ||| 패드 종류가 맞아야 한다
VehicleRules ||| 쿨다운 검사 삭제 ||| if VehicleRules.cooldownLeft(cfg, input.Now, input.LastSummonAt) > 0 then ||| if false then ||| 쿨다운 중에는 소환 못 하고 경계(정확히 Cooldown 초)에서 풀린다
VehicleRules ||| 해금 검사 삭제 ||| if input.Unlocked ~= true then ||| if false then ||| 해금하지 않았으면 소환 못 한다
VehicleRules ||| 생존 검사 삭제(소환) ||| if input.Alive ~= true then\n\t\treturn code.NotAlive, nil ||| if false then\n\t\treturn code.NotAlive, nil ||| 죽어 있으면 소환 못 한다
VehicleRules ||| 준비 검사 삭제 ||| if input.Ready ~= true then ||| if false then ||| 맵이 준비되지 않았으면 소환 못 한다
VehicleRules ||| 소환 종류(Disabled) 검사 삭제 ||| enabled[info.Class] ~= true ||| false ||| 소환이 꺼진 종류(항공)는 소환 못 한다
VehicleRules ||| 소환 진영 일치(차량 진영) 검사 삭제 ||| or info.Faction ~= faction then ||| then ||| 다른 진영의 차량(군인이 민간 차량)은 소환 못 한다
VehicleRules ||| 소환 진영 허용 표 검사 삭제 ||| factions[faction] ~= true or ||| false or ||| 소환 진영 허용 표(Civilian = false)를 지킨다
VehicleRules ||| 상한에서 대체 몫을 빼지 않음 ||| input.LiveCount - input.ReplacedCount >= ||| input.LiveCount >= ||| 서버 전체 차량 상한(대체 몫을 뺀 뒤 비교)
VehicleRules ||| 상한 경계 변경(>) ||| input.LiveCount - input.ReplacedCount >= ||| input.LiveCount - input.ReplacedCount > ||| 서버 전체 차량 상한(대체 몫을 뺀 뒤 비교)
VehicleRules ||| 교차 탑승 금지(민간인 탑승 불가) ||| allowed[faction] ~= true ||| faction ~= "Military" ||| 군인·민간인 모두 탑승 가능(교차 탑승)
VehicleRules ||| 괴수 탑승 허용 ||| allowed[faction] ~= true ||| false ||| 괴수는 탑승 불가
VehicleRules ||| 탑승 거리 검사 삭제 ||| or input.Distance > numberOf(board, "MaxDistance", "Board") ||| <empty> ||| 탑승 거리 검사(경계 포함)
VehicleRules ||| 탑승 거리 경계 변경(>=) ||| input.Distance > numberOf(board ||| input.Distance >= numberOf(board ||| 탑승 거리 검사(경계 포함)
VehicleRules ||| 좌석 점유 검사 삭제 ||| if input.SeatOccupied == true then ||| if false then ||| 이미 누가 앉은 좌석은 탑승 불가
VehicleRules ||| 파괴된 차량 검사 삭제 ||| if input.VehicleAlive ~= true then ||| if false then ||| 파괴된 차량·이미 앉은 사람은 탑승 불가
VehicleRules ||| 이미 앉음 검사 삭제 ||| if input.AlreadySeated == true then ||| if false then ||| 파괴된 차량·이미 앉은 사람은 탑승 불가
VehicleRules ||| 재탑승 잠금 삭제 ||| if reseatLock ~= nil and now < reseatLock then ||| if false then ||| 재탑승 잠금은 모든 좌석, 운전 잠금은 운전석만
VehicleRules ||| 운전 잠금이 승객석도 막음 ||| if input.Role == "Driver" and driveLock ~= nil ||| if driveLock ~= nil ||| 재탑승 잠금은 모든 좌석, 운전 잠금은 운전석만
VehicleRules ||| 운전석 예약 삭제 ||| and board.DriverOwnerOnly == true ||| and false ||| 운전석 예약: 소유자 있는 차량의 운전석은 소유자만(설정을 켰을 때)
VehicleRules ||| 탑승 생존 검사 삭제 ||| if input.Alive ~= true then\n\t\treturn code.NotAlive\n ||| if false then\n\t\treturn code.NotAlive\n ||| 죽은 사람·스폰 게이트 닫힘은 탑승 불가
VehicleRules ||| 스폰 게이트 검사 삭제 ||| if input.SpawnHeld == true then ||| if false then ||| 죽은 사람·스폰 게이트 닫힘은 탑승 불가
VehicleRules ||| 방치 경계 변경(>) ||| now - emptySince >= numberOf ||| now - emptySince > numberOf ||| 방치: 빈 채로 AbandonSeconds 가 지나면(경계 포함) 멀리 있는 차량을 되돌린다
VehicleRules ||| 복귀 거리 조건 반전 ||| input.DistanceFromHome >= numberOf(default ||| input.DistanceFromHome < numberOf(default ||| 방치: 제자리 근처(ReturnMinDistance 미만)면 되돌리지 않는다
VehicleRules ||| 탑승해도 방치 타이머 유지 ||| if input.Occupied == true then ||| if false then ||| 탑승하면 방치 타이머가 리셋된다
VehicleRules ||| 리스폰 대기 무시(바로 Respawn) ||| if now - downSince >= numberOf(default, "RespawnSeconds", "Default") then ||| if true then ||| 파괴되면 RespawnSeconds 뒤(경계 포함)에 Respawn
VehicleRules ||| 기본 차량 점을 앞에서부터 몰아서 고름 ||| points[math.floor((k - 1) * total / count) + 1] ||| points[k] ||| 기본 차량 점은 전체에서 고르게 뽑는다
VehicleDrive ||| 후진 조향 반전 삭제 ||| local direction = if newSpeed < 0 then -1 else 1 ||| local direction = 1 ||| 후진 중에는 조향이 뒤집힌다
VehicleDrive ||| 가속 한도 삭제(목표 속도로 즉시) ||| newSpeed = math.min(speed + step, target) ||| newSpeed = target ||| 가속은 Acceleration × dt 이고 목표를 넘지 않는다
VehicleDrive ||| 감속이 목표를 넘음 ||| newSpeed = math.max(speed - step, target) ||| newSpeed = speed - step ||| 입력이 없으면 자연 감속하고 0 을 넘지 않는다
VehicleDrive ||| 제동 삭제(Brake 대신 Acceleration) ||| rate = brake ||| rate = acceleration ||| 전진 중 후진 입력은 Brake 로 줄고 목표까지 간다
VehicleDrive ||| 일반 차도 제자리 회전 ||| local pivotFactor = if pivotTurn then 1 else math.min(1, absSpeed / minTurnSpeed) ||| local pivotFactor = 1 ||| 일반 차는 정지 중 제자리 회전을 못 한다
VehicleDrive ||| 전차 제자리 회전 삭제 ||| local pivotFactor = if pivotTurn then 1 else math.min(1, absSpeed / minTurnSpeed) ||| local pivotFactor = math.min(1, absSpeed / (if pivotTurn then 5 else minTurnSpeed)) ||| 전차(PivotTurn)는 정지 중에도 제자리 회전한다
VehicleDrive ||| 고속 감쇠 삭제 ||| local falloff = 1 - falloffRate * math.min(1, absSpeed / maxSpeed) ||| local falloff = 1 ||| 최고 속도에서 회전이 줄어든다(고속 감쇠)
VehicleDrive ||| 조향 부호 반전 ||| yaw = clean(-steer * ||| yaw = clean(steer * ||| 오른쪽 입력은 음수, 왼쪽 입력은 양수 YawRate
VehicleDrive ||| 속도 배율 무시 ||| numberOf(drive, "MaxSpeed", true) * scaleOf(scale)\n\tlocal reverseRatio ||| numberOf(drive, "MaxSpeed", true)\n\tlocal reverseRatio ||| 속도 배율이 최고 속도에 곱해진다
VehicleDrive ||| MoveDirection 분해 오른쪽 부호 반전 ||| moveX * -fz + moveZ * fx ||| moveX * fz + moveZ * fx ||| MoveDirection 분해: 앞 = 전진, 오른쪽 = 조향 +
VehicleDrive ||| forwardSpeed 부호 무시 ||| return clean(velX * fx + velZ * fz) ||| return math.abs(velX * fx + velZ * fz) ||| forwardSpeed 는 부호가 있다(후진은 음수)
VehicleDrive ||| 입력 범위 자르기 삭제 ||| math.clamp(value :: number, -1, 1) ||| (value :: number) ||| 입력 정리: 범위 밖은 자르고 데드존 미만은 0
VehicleDrive ||| 데드존 삭제 ||| if math.abs(clamped) < zone then ||| if false then ||| 입력 정리: 범위 밖은 자르고 데드존 미만은 0
VehicleDrive ||| topSpeed 가 후진 비율을 무시 ||| math.max(maxSpeed, maxSpeed * reverseRatio) ||| maxSpeed ||| topSpeed 는 전진·후진 중 더 큰 값
VehicleCheck ||| 속도 점검 삭제 ||| if distance > credit then ||| if false then ||| 순간 이동은 속도 위반으로 멈춘다
VehicleCheck ||| 연속 횟수 무시(첫 위반에 멈춤) ||| if violations >= violationTicks then ||| if violations >= 1 then ||| 연속 ViolationTicks(3) 번째에서 멈춘다(2 번째까지는 아니다)
VehicleCheck ||| 연속 횟수 경계 변경(>) ||| if violations >= violationTicks then ||| if violations > violationTicks then ||| 순간 이동은 속도 위반으로 멈춘다
VehicleCheck ||| 위반 중 기준 갱신(순간 이동이 사라진다) ||| local kept: Check = {\n\t\t\tLastGood = { x = lastGood.x, y = lastGood.y, z = lastGood.z },\n\t\t\tLastGoodAt = check.LastGoodAt, ||| local kept: Check = {\n\t\t\tLastGood = { x = position.x, y = position.y, z = position.z },\n\t\t\tLastGoodAt = input.Now, ||| 위반 중에도 기준(LastGood·LastGoodAt)은 그대로
VehicleCheck ||| 예산 상한 삭제 ||| math.min(math.max(check.Budget, 0) + limit * elapsed, limit * stallSeconds) ||| math.max(check.Budget, 0) + limit * elapsed ||| 예산은 한도 × StallAllowanceSeconds 를 넘지 못한다
VehicleCheck ||| 수직 거리까지 속도에 포함 ||| math.sqrt(dx * dx + dz * dz) ||| math.sqrt(dx * dx + dz * dz + (position.y - lastGood.y) ^ 2) ||| 수직 이동(낙하)만으로는 속도 위반이 아니다
VehicleCheck ||| 높이 점검 삭제 ||| if height ~= nil and height > maxHeight then ||| if false then ||| 지면 위 높이 한도를 넘으면 즉시 멈춘다(경계 포함)
VehicleCheck ||| 높이 경계 변경(>=) ||| height > maxHeight ||| height >= maxHeight ||| 지면 위 높이 한도를 넘으면 즉시 멈춘다(경계 포함)
VehicleCheck ||| 정상일 때 위반 횟수 리셋 삭제 ||| Violations = 0,\n\t\tBudget = credit - distance, ||| Violations = check.Violations,\n\t\tBudget = credit - distance, ||| 정상 점검 한 번이면 연속 위반 횟수가 리셋된다
VehicleDamage ||| 피아 대상 선정 반전(소유자 우선) ||| if driverUserId ~= nil then ||| if false then ||| 피해자 선정: 운전자가 있으면 운전자가 우선
VehicleDamage ||| 종류 배율 무시 ||| sanitizedAmount * VehicleDamage.multiplier(vcfg, kind) * versus ||| sanitizedAmount * versus ||| 종류 배율이 곱해진다(Bullet 은 매우 낮다)
VehicleDamage ||| 모든 종류 배율 1.0(Bullet 포함) ||| \treturn value\nend ||| \treturn 1\nend ||| 종류 배율이 곱해진다(Bullet 은 매우 낮다)
VehicleDamage ||| 이미 0 인 차량 재파괴 ||| if current <= 0 then ||| if false then ||| 이미 0 인 차량은 다시 파괴되지 않는다
VehicleDamage ||| 남은 내구도 초과 피해를 그대로 기록 ||| local effective = math.min(damage, current) ||| local effective = damage ||| 남은 내구도만큼만 깎이고 파괴를 알린다
VehicleDamage ||| 내구도 최대치 자르기 삭제 ||| math.clamp(health, 0, max) ||| health ||| 내구도가 최대보다 크면 최대로 자른다
VehicleDamage ||| 체력 개조 최소 1 삭제 ||| math.max(1, ratio * newMax) ||| ratio * newMax ||| 체력 개조: 살아 있으면 최소 1 을 남긴다
VehicleUiState ||| 열기 버튼 진영 검사 삭제 ||| faction ~= nil and faction == input.MilitaryFaction and input.Phase == input.AlivePhase ||| faction ~= nil and input.Phase == input.AlivePhase ||| 열기 버튼은 군대 진영에서만 보인다
VehicleUiState ||| 열기 버튼 생존 검사 삭제 ||| faction == input.MilitaryFaction and input.Phase == input.AlivePhase ||| faction == input.MilitaryFaction ||| 열기 버튼은 살아 있을 때만 보인다
VehicleUiState ||| 소환 꺼짐(Disabled) 줄 상태 삭제 ||| if enabledClasses[info.Class] ~= true then ||| if false then ||| 줄 상태: 소환이 꺼진 차량은 해금과 무관하게 Disabled
VehicleUiState ||| 쿨다운 줄 상태 삭제 ||| elseif cooldownLeft > 0 then ||| elseif false then ||| 줄 상태: 쿨다운 중에는 패드가 비어 있어도 Cooldown
VehicleUiState ||| 잠김 줄 상태 삭제 ||| elseif input.Unlocked == nil or input.Unlocked[vehicleId] ~= true then ||| elseif false then ||| 줄 상태: 해금하지 않으면 Locked
VehicleUiState ||| 낡은 스냅샷 채택(같은 번호도) ||| return (seq :: number) > lastSeq ||| return (seq :: number) >= lastSeq ||| 낡은(같거나 이전) 스냅샷은 버린다
VehicleUiState ||| 낡은 스냅샷 채택(이전 번호도) ||| return (seq :: number) > lastSeq ||| return true ||| 낡은(같거나 이전) 스냅샷은 버린다
VehicleUiState ||| 정수 검사 삭제 ||| or (seq :: number) ~= math.floor(seq :: number) ||| <empty> ||| 정수가 아닌 스냅샷 번호는 버린다
VehicleUiState ||| PC 에서도 하차 버튼 표시 ||| ExitVisible = visible and input.IsTouch ||| ExitVisible = visible ||| 하차 버튼은 터치에서만, PC 안내는 PC 에서만
VehicleUiState ||| 터치에서도 PC 안내 표시 ||| HintVisible = visible and not input.IsTouch ||| HintVisible = visible ||| 하차 버튼은 터치에서만, PC 안내는 PC 에서만
VehicleUiState ||| 전투 HUD 숨김 삭제 ||| return seated == true ||| return false ||| 탑승 중이면 전투 HUD 를 숨긴다
VehicleUiState ||| 하차 버튼이 점프·스틱 영역을 피하지 않음 ||| { jumpRect, stickRect }, ||| {}, ||| 하차 버튼은 점프·이동 스틱 영역을 피한다
VehicleUiState ||| 좁은 화면 줄 수 무시 ||| if screen.w < numberOf(monsterUi, "OpenButtonWrapMaxWidth", "Ui.MonsterSelect") then ||| if false then ||| 좁은 세로 화면에서는 열기 버튼이 카운트다운 두 줄만큼 더 아래
]==]

	local checksByFile = {
		VehicleRules = rulesChecks,
		VehicleDrive = driveChecks,
		VehicleCheck = checkChecks,
		VehicleDamage = damageChecks,
		VehicleUiState = uiChecks,
	}

	-- 문자열 목록 → { { 모듈, 설명, 바꿀 문자열, 대체, 검사 이름 } }
	local function parseMutations(text)
		local list = {}
		for line in string.gmatch(text, "[^\n]+") do
			local fields = {}
			local from = 1
			while true do
				local first, last = string.find(line, " ||| ", from, true)
				if first == nil then
					table.insert(fields, string.sub(line, from))
					break
				end
				table.insert(fields, string.sub(line, from, first - 1))
				from = last + 1
			end
			assert(#fields == 5, "변이 줄은 5 칸이어야 한다: " .. line)
			for index = 3, 4 do
				local value = fields[index]
				value = if value == "<empty>" then "" else string.gsub(string.gsub(value, "\\n", "\n"), "\\t", "\t")
				fields[index] = value
			end
			table.insert(list, fields)
		end
		return list
	end

	local function passes(check, module)
		local ok, result = pcall(check, module)
		return ok and result == true
	end

	t.describe("원본은 모든 검사를 통과한다", function()
		for file, checks in checksByFile do
			t.test(file, function()
				local original = Mutate.original(LOGIC .. file .. ".luau")
				for name, check in checks do
					local ok, result = pcall(check, original)
					if not ok then
						error("검사 오류 [" .. name .. "]: " .. tostring(result), 0)
					end
					if result ~= true then
						error("원본이 검사를 통과하지 못했다: " .. name, 0)
					end
				end
			end)
		end
	end)

	t.describe("변이체는 지정한 검사에서 실패한다", function()
		for _, mutation in parseMutations(MUTATIONS) do
			local file, description, find, replace, checkName = table.unpack(mutation)
			t.test(file .. ": " .. description, function()
				local check = checksByFile[file][checkName]
				if check == nil then
					error("검사가 없다: " .. checkName, 0)
				end
				local mutant = Mutate.load(LOGIC .. file .. ".luau", find, replace)
				expect(passes(check, mutant)).toBe(false)
			end)
		end
	end)
end
