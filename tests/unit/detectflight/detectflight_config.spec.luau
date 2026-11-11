--!nonstrict
-- 5b단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 감지·비행 Config·Names·Net·Strings·Ui·Debug·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-5b.md §4·§5·§6.
return function(t)
	local Names = t.load("shared/Names")
	local Detection = t.load("shared/Config/Detection")
	local Monster = t.load("shared/Config/Monster")
	local Map = t.load("shared/Config/Map")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local Habitats = t.load("shared/Data/Habitats")
	local Monsters = t.load("shared/Data/Unlocks/Monsters")
	local DetectionLogic = t.load("shared/Logic/Detection")
	local DetectionUiState = t.load("shared/Logic/DetectionUiState")
	local FlightLogic = t.load("shared/Logic/Flight")
	local FlightHudState = t.load("shared/Logic/FlightHudState")

	local Flight = Monster.Flight

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	t.describe("5b 이름(Names)", function()
		t.test("Attr·Tag·Remote 가 추가되어 있고 리모트는 '영역.동작' 형식이다", function()
			for _, key in { "MonsterFlying", "MonsterFlightSpeed", "MonsterFlightBaseY", "DetectionScale" } do
				t.expect(Names.Attr[key]).toBe(key)
			end
			t.expect(Names.Tag.Vehicle).toBe("Vehicle")
			t.expect(Names.Remote.MonsterToggleFlight).toBe("Monster.ToggleFlight")
			t.expect(Names.Remote.DetectionState).toBe("Detection.State")
			for _, name in { Names.Remote.MonsterToggleFlight, Names.Remote.DetectionState } do
				t.expect(string.match(name, "^%a+%.%a+$") ~= nil).toBe(true)
			end
		end)
	end)

	t.describe("Config.Detection", function()
		t.test(
			"시간 값은 유한한 양수이고 SendInterval ≥ TickInterval, 재전송은 SendInterval 이상",
			function()
				for _, key in { "TickInterval", "SendInterval", "ResendInterval", "ClientRefreshInterval" } do
					t.expect(isPositive(Detection[key])).toBe(true)
				end
				t.expect(Detection.SendInterval >= Detection.TickInterval).toBe(true)
				t.expect(Detection.ResendInterval >= Detection.SendInterval).toBe(true)
			end
		)

		t.test("유지 시간은 사양대로 0 보다 크고(임시 3초), 벽 너머 토글은 불리언", function()
			t.expect(isPositive(Detection.Linger)).toBe(true)
			t.expect(type(Detection.SeeThroughWalls)).toBe("boolean")
		end)

		t.test("Highlight 개수: 0 < MaxHighlights ≤ HardLimit(Roblox 31), 정수", function()
			t.expect(Detection.HardLimit).toBe(31)
			t.expect(Detection.MaxHighlights > 0).toBe(true)
			t.expect(Detection.MaxHighlights <= Detection.HardLimit).toBe(true)
			t.expect(Detection.MaxHighlights == math.floor(Detection.MaxHighlights)).toBe(true)
		end)

		t.test(
			"배율 범위: 0 < ScaleMin ≤ ScaleMax ≤ 1 (감지를 더 쉽게 만드는 배율은 없다)",
			function()
				t.expect(Detection.ScaleMin > 0).toBe(true)
				t.expect(Detection.ScaleMin <= Detection.ScaleMax).toBe(true)
				t.expect(Detection.ScaleMax <= 1).toBe(true)
			end
		)

		t.test("Highlight 스타일: 빨강 계열 RGB 0~255, 투명도 0~1", function()
			local style = Detection.Highlight
			for _, key in { "FillColor", "OutlineColor" } do
				t.expect(#style[key]).toBe(3)
				for _, channel in style[key] do
					t.expect(channel >= 0 and channel <= 255).toBe(true)
				end
				t.expect(style[key][1] > style[key][2] and style[key][1] > style[key][3]).toBe(true) -- 사양: 빨간 테두리
			end
			for _, key in { "FillTransparency", "OutlineTransparency" } do
				t.expect(style[key] >= 0 and style[key] <= 1).toBe(true)
			end
		end)

		t.test(
			"가장 넓은 감지 범위(비생물형 항공, 업그레이드 최대)는 스트리밍 반경을 넘는다 — 알려진 한계의 근거(PROGRESS 에 기록)",
			function()
				local streaming = t.load("shared/Config/Game").Streaming.TargetRadius
				local widest = 0
				for _, def in Monsters do
					if def.Kind == "Monster" then
						local range = Monster.Family[def.Family].DetectionRange
							* Monster.Tier[def.Tier].DetectionRange
							* Monster.Habitat[def.Habitat].DetectionRange
						widest = math.max(widest, range)
					end
				end
				if streaming ~= nil then
					t.expect(widest > streaming).toBe(true)
				end
			end
		)
	end)

	t.describe("Config.Monster.Flight", function()
		t.test("비행은 켜져 있고(5b) 모든 수치는 유한한 양수(GroundSpeedMultiplier 포함)", function()
			t.expect(Flight.Enabled).toBe(true)
			for _, key in
				{
					"SpeedMultiplier",
					"VerticalSpeed",
					"MaxSpeed",
					"MaxAltitude",
					"AltitudeMargin",
					"ToggleCooldown",
					"GroundSpeedMultiplier",
					"CheckInterval",
					"SpeedTolerance",
					"ViolationTicks",
					"StallAllowanceSeconds",
					"ForcedLockSeconds",
				}
			do
				t.expect(isPositive(Flight[key])).toBe(true)
			end
			for _, key in
				{
					"VelocityMaxForce",
					"AlignMaxTorque",
					"AlignResponsiveness",
					"MinFlatLength",
					"AltitudeRefreshSeconds",
					"ToggleCooldownMargin",
				}
			do
				t.expect(isPositive(Flight.Client[key])).toBe(true)
			end
		end)

		t.test(
			"점검 값: 속도 허용 > 1, 연속 위반 횟수는 정수 ≥ 1, 강제 착륙까지 걸리는 시간 ≥ 1초",
			function()
				t.expect(Flight.SpeedTolerance > 1).toBe(true)
				t.expect(Flight.ViolationTicks == math.floor(Flight.ViolationTicks)).toBe(true)
				t.expect(Flight.CheckInterval * Flight.ViolationTicks >= 1).toBe(true)
			end
		)

		t.test(
			"거리 예산 상한 시간 StallAllowanceSeconds 는 점검 간격의 2배 이상(정상 순항·서버 지연 여유)",
			function()
				t.expect(Flight.StallAllowanceSeconds >= Flight.CheckInterval * 2).toBe(true)
			end
		)

		t.test("비행 가능 서식지는 항공형뿐(CanFly)", function()
			for habitat, info in Habitats.Info do
				t.expect(info.CanFly).toBe(habitat == "Air")
			end
		end)

		t.test(
			"항공형 6종의 비행 수평 속도 = 능력치 WalkSpeed × SpeedMultiplier 가 MaxSpeed 를 넘지 않고, 비행이 지상보다 빠르다",
			function()
				for id, def in Monsters do
					if def.Kind == "Monster" and Habitats.Info[def.Habitat].CanFly then
						local walk = Monster.Family[def.Family].WalkSpeed
							* Monster.Tier[def.Tier].WalkSpeed
							* Monster.Habitat[def.Habitat].WalkSpeed
						t.expect(walk * Flight.SpeedMultiplier <= Flight.MaxSpeed).toBe(true)
						t.expect(walk * Flight.SpeedMultiplier > walk * Flight.GroundSpeedMultiplier).toBe(true)
						t.expect(id == "Bio_Air_T1" or id == "NonBio_Air_T1").toBe(true)
					end
				end
			end
		)

		t.test("최대 고도 > 맵에서 가장 높은 건물(층 높이 × 최대 층수)", function()
			local tallest = 0
			for _, kind in Map.Cities.Kinds do
				tallest = math.max(tallest, kind.FloorsMax * Map.Cities.FloorHeight)
			end
			t.expect(Flight.MaxAltitude > tallest).toBe(true)
		end)

		t.test("키 이름은 문자열이고 서로 다르다", function()
			local seen = {}
			for _, name in { Flight.Keys.Toggle, Flight.Keys.Ascend, Flight.Keys.Descend } do
				t.expect(type(name) == "string" and name ~= "").toBe(true)
				t.expect(seen[name]).toBeNil()
				seen[name] = true
			end
		end)
	end)

	t.describe("Net·Strings·Ui·Debug", function()
		t.test("Monster.ToggleFlight 호출 제한 ≥ 전환 가능 횟수(1/쿨다운) × 1.2", function()
			local limit = Net.RateLimitOverrides[Names.Remote.MonsterToggleFlight]
			t.expect(limit ~= nil).toBe(true)
			t.expect(limit.PerSecond >= (1 / Flight.ToggleCooldown) * 1.2).toBe(true)
			t.expect(limit.Burst >= 1).toBe(true)
			t.expect(Net.RateLimitOverrides[Names.Remote.DetectionState]).toBeNil() -- 서버→클라이언트라 제한 없음
		end)

		t.test("Strings.Flight 키가 빠짐없고 형식 문자열이 맞다", function()
			local s = Strings.Flight
			for _, key in { "ToggleTakeoff", "ToggleLand", "Ascend", "Descend", "Status", "StatusNoAltitude", "HintPc" } do
				t.expect(type(s[key]) == "string" and s[key] ~= "").toBe(true)
			end
			t.expect(type(s.KeyNames)).toBe("table")
			t.expect(string.format(s.Status, 123) ~= s.Status).toBe(true)
			t.expect(string.format(s.HintPc, "F", "Space", "Shift") ~= s.HintPc).toBe(true)
		end)

		t.test(
			"Ui.FlightHud: 터치 버튼 높이 ≥ Hud.MinButtonPx, 표시 순서는 포인트 HUD 와 전투 HUD 사이(상점·클랜 모달보다 아래)",
			function()
				local ui = Ui.FlightHud
				for _, key in { "ToggleButtonSize", "UpDownButtonSize" } do
					t.expect(ui[key][1] >= Hud.MinButtonPx and ui[key][2] >= Hud.MinButtonPx).toBe(true)
				end
				t.expect(ui.DisplayOrder > Ui.PointsHud.DisplayOrder).toBe(true)
				t.expect(ui.DisplayOrder <= Ui.Combat.DisplayOrder).toBe(true)
				t.expect(ui.DisplayOrder < Ui.Shop.DisplayOrder).toBe(true)
				-- 쿨다운 막대와 겹치지 않는다(12단계: 상태 알약을 가운데 위쪽으로 옮겼다 — 세로 중심 거리 ≥ 두 높이의 절반 합)
				t.expect(
					math.abs(ui.StatusOffsetY - Ui.MonsterHud.CooldownBarOffsetY)
						>= (ui.StatusSize[2] + Ui.MonsterHud.CooldownBarSize[2]) / 2
				).toBe(true)
				t.expect(isPositive(ui.TouchMargin) and isPositive(ui.TouchGap)).toBe(true)
			end
		)

		t.test("Debug.Detection·Debug.Flight 스위치는 불리언", function()
			for _, key in { "VerboseLog", "IncludeDummies" } do
				t.expect(type(Debug.Detection[key])).toBe("boolean")
			end
			t.expect(type(Debug.Flight.VerboseLog)).toBe("boolean")
		end)
	end)

	t.describe("순수 모듈 스텁 시그니처(구현자가 채우며 바꾸지 않는다)", function()
		t.test(
			"Logic/Detection·DetectionUiState·Flight·FlightHudState 가 계약의 함수를 갖고 있다",
			function()
				hasFunctions(
					DetectionLogic,
					{ "scale", "inRange", "newState", "step", "dueToSend", "markSent", "firstTagged", "recipients" }
				)
				hasFunctions(DetectionUiState, { "enabled", "accept", "normalize", "rank", "plan", "style", "limit" })
				hasFunctions(FlightLogic, {
					"newState",
					"tryToggle",
					"forceLand",
					"limits",
					"targetVelocity",
					"altitude",
					"flatDirection",
					"newCheck",
					"checkStep",
					"groundWalkSpeed",
					"shouldBeFlying",
				})
				hasFunctions(FlightHudState, { "compute", "layout" })
				for _, key in
					{
						"Ok",
						"NoBody",
						"WrongFaction",
						"NotAlive",
						"SpawnHeld",
						"Disabled",
						"NotFlyer",
						"Locked",
						"Cooldown",
					}
				do
					t.expect(FlightLogic.Code[key]).toBe(key)
				end
				for _, key in { "Speed", "Altitude", "Invalid" } do
					t.expect(FlightLogic.Reason[key]).toBe(key)
				end
			end
		)
	end)
end
