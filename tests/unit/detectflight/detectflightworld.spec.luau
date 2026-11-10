--!nonstrict
-- 5b 시험 지원 DetectFlightWorld 의 세계와 무관한 부분 스펙: 닫힌 가짜 Enum·속성 쓰기 기록(silently)·서버→클라이언트 이벤트 묶음·CFrame 보강(.Rotation/lookAt)·옵션 변환.
-- 서버·클라이언트 시험(detectionservice_*·flightservice_*·client_*)이 이 부품을 믿고 쓰므로 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-5b.md §9.1. 세계에 설치되는 부분은 serviceworld_detectflight·clientworld_detectflight 스펙.)
return function(t)
	local DetectFlightWorld = require("../../support/DetectFlightWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	t.describe("닫힌 가짜 Enum", function()
		t.test(
			"있는 항목은 '열거형.항목' 문자열이고 없는 항목은 오류(오타를 잡는다)",
			function()
				local enum = DetectFlightWorld.closedEnum("HighlightDepthMode", { "AlwaysOnTop", "Occluded" })
				t.expect(enum.AlwaysOnTop).toBe("HighlightDepthMode.AlwaysOnTop")
				t.expect(enum.Occluded).toBe("HighlightDepthMode.Occluded")
				t.expect(function()
					return enum.Bogus
				end).toThrow("HighlightDepthMode")
			end
		)

		t.test("5b 클라이언트가 쓰는 열거형 5종의 항목 목록(공식 이름)", function()
			local enums = DetectFlightWorld.ClientEnums
			t.expect(enums.HighlightDepthMode).toEqual({ "AlwaysOnTop", "Occluded" })
			t.expect(enums.ActuatorRelativeTo).toEqual({ "World", "Attachment0", "Attachment1" })
			t.expect(enums.VelocityConstraintMode).toEqual({ "Line", "Plane", "Vector" })
			t.expect(enums.ForceLimitMode).toEqual({ "Magnitude", "PerAxis" })
			t.expect(enums.OrientationAlignmentMode).toEqual({ "OneAttachment", "TwoAttachment" })
		end)

		t.test("DetectionUiState.style 이 돌려주는 DepthMode 이름은 모두 닫힌 목록에 있다", function()
			local ServiceWorld = require("../../support/ServiceWorld")
			local world = ServiceWorld.new({ services = {} })
			local state = world.load("Shared/Logic/DetectionUiState")
			local enum =
				DetectFlightWorld.closedEnum("HighlightDepthMode", DetectFlightWorld.ClientEnums.HighlightDepthMode)
			for _, seeThrough in { true, false } do
				local config = table.clone(world.Config.Detection)
				config.SeeThroughWalls = seeThrough
				t.expect(enum[state.style(config).DepthMode]).toBeType("string")
			end
		end)
	end)

	t.describe("속성 쓰기 기록(newWriteLog)", function()
		t.test(
			"쓴 순서대로 { Name, Value, Time }. 이름으로 거르고, 마지막 값을 읽고, 지운다",
			function()
				local log = DetectFlightWorld.newWriteLog()
				local part = {}
				log.record(part, "A", 1, 10)
				log.record(part, "B", 2, 11)
				log.record(part, "A", 3, 12)
				t.expect(#log.list(part)).toBe(3)
				t.expect(log.list(part)[2]).toEqual({ Name = "B", Value = 2, Time = 11 })
				t.expect(#log.list(part, "A")).toBe(2)
				t.expect(log.last(part, "A")).toBe(3)
				t.expect(log.last(part, "Z")).toBeNil()
				log.clear(part)
				t.expect(#log.list(part)).toBe(0)
			end
		)

		t.test("list 는 사본이다(돌려받은 목록을 고쳐도 기록은 그대로)", function()
			local log = DetectFlightWorld.newWriteLog()
			local part = {}
			log.record(part, "A", 1, 0)
			table.clear(log.list(part))
			t.expect(#log.list(part)).toBe(1)
		end)

		t.test(
			"silently 안의 쓰기는 기록하지 않고 반환값을 그대로 돌려준다. 중첩해도 바깥이 끝나야 다시 켜진다",
			function()
				local log = DetectFlightWorld.newWriteLog()
				local part = {}
				local a, b = log.silently(function(x, y)
					log.record(part, "Quiet", 1, 0)
					log.silently(function()
						log.record(part, "Nested", 1, 0)
					end)
					log.record(part, "StillQuiet", 1, 0)
					return x, y
				end, "p", "q")
				t.expect(a).toBe("p")
				t.expect(b).toBe("q")
				t.expect(#log.list(part)).toBe(0)
				log.record(part, "Loud", 1, 0)
				t.expect(#log.list(part)).toBe(1)
			end
		)

		t.test(
			"silently 안에서 오류가 나도 기록은 다시 켜지고 오류는 그대로 던진다",
			function()
				local log = DetectFlightWorld.newWriteLog()
				local part = {}
				t.expect(function()
					log.silently(function()
						error("boom", 0)
					end)
				end).toThrow("boom")
				log.record(part, "Loud", 1, 0)
				t.expect(#log.list(part)).toBe(1)
			end
		)

		t.test("인스턴스마다 따로 센다", function()
			local log = DetectFlightWorld.newWriteLog()
			local first, second = {}, {}
			log.record(first, "A", 1, 0)
			t.expect(#log.list(second)).toBe(0)
		end)
	end)

	t.describe("서버→클라이언트 이벤트 묶음(newSendLog)", function()
		local function pack(...)
			return table.pack(...)
		end

		t.test(
			"같은 리모트·같은 페이로드 표를 이어서 FireClient 하면 한 번 보낸 것(수신자·진영이 순서대로)",
			function()
				local log = DetectFlightWorld.newSendLog()
				local payload = { Seq = 1 }
				log.recordClient("Detection.State", "P1", "Monster", pack(payload))
				log.recordClient("Detection.State", "P2", "Monster", pack(payload))
				log.recordClient("Detection.State", "P3", "Military", pack(payload))
				local sends = log.list("Detection.State")
				t.expect(#sends).toBe(1)
				t.expect(sends[1].Recipients).toEqual({ "P1", "P2", "P3" })
				t.expect(sends[1].Factions).toEqual({ "Monster", "Monster", "Military" })
				t.expect(sends[1].FactionSet).toEqual({ Monster = 2, Military = 1 })
				t.expect(rawequal(sends[1].Payload, payload)).toBe(true)
				t.expect(sends[1].All).toBe(false)
			end
		)

		t.test(
			"페이로드 표가 다르면 다른 번호. 같은 플레이어에게 같은 표를 또 보내면 새 번호",
			function()
				local log = DetectFlightWorld.newSendLog()
				local payload = { Seq = 1 }
				log.recordClient("R", "P1", "Monster", pack(payload))
				log.recordClient("R", "P2", "Monster", pack({ Seq = 1 })) -- 값이 같아도 다른 표
				log.recordClient("R", "P2", "Monster", pack(payload))
				log.recordClient("R", "P2", "Monster", pack(payload)) -- P2 가 이미 있는 묶음
				t.expect(#log.list("R")).toBe(4)
				t.expect(log.list("R")[3].Index).toBe(3)
			end
		)

		t.test(
			"리모트가 다르면 묶지 않는다. list(리모트)는 그 리모트만, 생략하면 전부",
			function()
				local log = DetectFlightWorld.newSendLog()
				local payload = {}
				log.recordClient("A", "P1", "Monster", pack(payload))
				log.recordClient("B", "P1", "Monster", pack(payload))
				t.expect(#log.list("A")).toBe(1)
				t.expect(#log.list("B")).toBe(1)
				t.expect(#log.list()).toBe(2)
				t.expect(#log.list("C")).toBe(0)
			end
		)

		t.test("진영을 모르면(nil) false 로 남고 FactionSet 에는 None 으로 센다", function()
			local log = DetectFlightWorld.newSendLog()
			log.recordClient("R", "P1", nil, pack({}))
			local send = log.list("R")[1]
			t.expect(send.Factions[1]).toBe(false)
			t.expect(send.FactionSet.None).toBe(1)
		end)

		t.test(
			"FireAllClients 는 그 순간의 접속자 전원이고 All 이다. 뒤따르는 FireClient 와 묶이지 않는다",
			function()
				local log = DetectFlightWorld.newSendLog()
				local payload = {}
				log.recordAll("R", pack(payload), { "P1", "P2" }, { "Monster", "Civilian" })
				log.recordClient("R", "P3", "Monster", pack(payload))
				local sends = log.list("R")
				t.expect(#sends).toBe(2)
				t.expect(sends[1].All).toBe(true)
				t.expect(sends[1].Recipients).toEqual({ "P1", "P2" })
				t.expect(sends[2].All).toBe(false)
			end
		)

		t.test("clear 가 비운다", function()
			local log = DetectFlightWorld.newSendLog()
			log.recordClient("R", "P1", "Monster", pack({}))
			log.clear()
			t.expect(#log.list()).toBe(0)
		end)
	end)

	t.describe("MapWorld CFrame 보강", function()
		t.test(
			"CFrame.Rotation: 위치만 0 이고 회전은 그대로(루트 회전을 지키는 강제 착륙 시험용)",
			function()
				local frame = CFrame.new(5, 6, 7) * CFrame.Angles(0, math.rad(90), 0)
				local rotation = frame.Rotation
				near(rotation.Position, 0, 0, 0)
				near(rotation.LookVector, frame.LookVector.X, frame.LookVector.Y, frame.LookVector.Z)
				local moved = CFrame.new(Vector3.new(1, 2, 3)) * rotation
				near(moved.Position, 1, 2, 3)
				near(moved.LookVector, frame.LookVector.X, frame.LookVector.Y, frame.LookVector.Z)
			end
		)

		t.test("CFrame.lookAt(at, target): at 에 있고 target 을 본다(롤 없음)", function()
			local frame = CFrame.lookAt(Vector3.new(1, 2, 3), Vector3.new(1, 2, -7))
			near(frame.Position, 1, 2, 3)
			near(frame.LookVector, 0, 0, -1)
			local sideways = CFrame.lookAt(Vector3.zero, Vector3.new(3, 0, 0))
			near(sideways.LookVector, 1, 0, 0)
			near(sideways.UpVector, 0, 1, 0)
		end)

		t.test("보강이 기존 CFrame 읽기(Position·X·LookVector·메서드)를 해치지 않는다", function()
			local frame = CFrame.new(1, 2, 3)
			near(frame.Position, 1, 2, 3)
			t.expect(frame.X).toBe(1)
			near(frame.LookVector, 0, 0, -1)
			near(frame:Inverse().Position, -1, -2, -3)
			t.expect(frame.NoSuchMember).toBeNil()
		end)
	end)

	t.describe("옵션 변환", function()
		t.test("monsterOptions: 가짜 서비스·스폰 점 기본값, 주면 그 값", function()
			local defaults = DetectFlightWorld.monsterOptions({})
			t.expect(defaults.spawnPoints).toBe("default")
			t.expect(table.find(defaults.fakes, "SpawnService") ~= nil).toBe(true)
			t.expect(table.find(defaults.fakes, "MapService") ~= nil).toBe(true)
			local custom = DetectFlightWorld.monsterOptions({ fakes = "all", diedMode = "manual", spawnPoints = {} })
			t.expect(custom.fakes).toBe("all")
			t.expect(custom.diedMode).toBe("manual")
			t.expect(#custom.spawnPoints).toBe(0)
		end)

		t.test("isFinite: 유한한 숫자만 참", function()
			t.expect(DetectFlightWorld.isFinite(1)).toBe(true)
			t.expect(DetectFlightWorld.isFinite(0 / 0)).toBe(false)
			t.expect(DetectFlightWorld.isFinite(math.huge)).toBe(false)
			t.expect(DetectFlightWorld.isFinite("1")).toBe(false)
			t.expect(DetectFlightWorld.isFinite(nil)).toBe(false)
		end)
	end)
end
