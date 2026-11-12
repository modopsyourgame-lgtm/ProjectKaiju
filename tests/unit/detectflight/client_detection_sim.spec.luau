--!nonstrict
-- 감지 공유 클라이언트(Controllers/DetectionController) 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.8·§6·§9.2.
-- 진짜 컨트롤러·순수 규칙(DetectionUiState)을 ClientWorld(opts.detectflight)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계).
-- 사양: "어떤 괴수든 감지 범위 안에 인간이 들어오면 그 인간(차량이면 차량 전체)에 빨간 테두리(Highlight)가 생기고, 접속 중인 모든 괴수 화면에 보인다. 인간 화면에는 보이지 않는다.
--        벽 너머로도 보인다(Config 토글). Roblox의 동시 Highlight 표시 한도(약 31개)를 넘으면 각 괴수 기준 가까운 순으로 우선 표시한다."
-- 확인하는 것: 괴수일 때만 Highlight·속성(스타일)과 Parent 를 마지막에 지정·로컬 폴더·가까운 순 31개(기준점 = 내 캐릭터 루트/카메라)·벽 너머 토글(DepthMode)·낡은 Seq 무시와 외부 값 방어·
--   nil 대상 건너뜀·진영이 괴수가 아니게 되면 즉시 전부 정리·대상 사라짐/스트리밍 아웃/리스폰 교체·Net 연결은 Start·Heartbeat 연결 수·정리.
-- 확인하지 못하는 것: 실제 Highlight 렌더링·동시 표시 한도 자체 → PROGRESS.md 의 "사용자 직접 확인 목록".
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local DetectionConfig = t.load("shared/Config/Detection")
	local DetectionUiState = t.load("shared/Logic/DetectionUiState")

	local REMOTE = Names.Remote.DetectionState
	local FOLDER = "DetectionHighlights"
	local HARD_LIMIT = DetectionConfig.HardLimit
	local REFRESH = DetectionConfig.ClientRefreshInterval

	-- 감지 컨트롤러가 든 세계. 카메라는 (0,10,0)에서 -Z 를 본다.
	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "DetectionController" },
			detectflight = true,
			config = opts.config,
		})
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.boot()
		return world
	end

	local function controller(world)
		return world.controllers.DetectionController
	end

	local function becomeMonster(world)
		world.setFaction("Monster")
	end

	local function human(world, name, x)
		return world.addTargetModel({ name = name, position = Vector3.new(x or 10, 5, 0) })
	end

	local function entry(id, model, isVehicle)
		return { Id = id, Instance = model, IsVehicle = isVehicle == true }
	end

	-- 지금 살아 있는 Highlight 의 Adornee 이름 목록(사전순)
	local function adornees(world)
		local names = {}
		for _, highlight in world.liveHighlights() do
			table.insert(names, highlight.Adornee.Name)
		end
		table.sort(names)
		return names
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("괴수일 때만 Highlight 가 생긴다(인간 화면에는 보이지 않는다)", function()
		t.test(
			"괴수 진영: 대상마다 Highlight 하나, 속성은 Config.Detection 값, Parent 는 마지막에 지정",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local target = human(world, "H1")
				world.sendDetection({ entry("P1", target) })
				local highlights = world.liveHighlights()
				expect(#highlights).toBe(1)
				local highlight = highlights[1]
				local cfg = DetectionConfig.Highlight
				expect(highlight.Adornee == target).toBe(true)
				expect(highlight.Name).toBe("DetectionHighlight")
				expect(highlight.Enabled).toBe(true)
				expect(highlight.FillColor.R).toBe(cfg.FillColor[1])
				expect(highlight.OutlineColor.G).toBe(cfg.OutlineColor[2])
				expect(highlight.FillTransparency).toBe(cfg.FillTransparency)
				expect(highlight.OutlineTransparency).toBe(cfg.OutlineTransparency)
				expect(highlight.DepthMode).toBe("HighlightDepthMode.AlwaysOnTop")
				local writes = world.writesOf(highlight)
				expect(writes[#writes].Name).toBe("Parent") -- 속성을 다 정한 뒤에 부모에 붙인다
				expect(#world.writesOf(highlight, "Parent")).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"인간(군인·민간인)·진영 미선택은 목록을 받아도 만들지 않는다. 괴수가 되면 그 뒤 메시지부터 그린다",
			function()
				local world = buildWorld()
				local target = human(world, "H1")
				world.sendDetection({ entry("P1", target) }) -- 진영 없음
				for _, faction in { "Military", "Civilian" } do
					world.setFaction(faction)
					world.sendDetection({ entry("P1", target) })
				end
				expect(#world.createdInstances("Highlight")).toBe(0)
				expect(controller(world).getState().Enabled).toBe(false)
				expect(controller(world).getState().LastSeq).toBeNil()
				expect(world.heartbeatCount()).toBe(0)
				becomeMonster(world)
				world.sendDetection({ entry("P1", target) })
				expect(#world.liveHighlights()).toBe(1)
			end
		)

		t.test(
			"빨간 테두리의 인간 이름은 작게 머리 위에 표시하고 감지 종료 시 원래 표시를 복구한다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local target = human(world, "H1")
				target:SetAttribute(Names.Attr.Faction, "Military")
				local head = world.newInstance("Part")
				head.Name = "Head"
				head.Parent = target
				local humanoid = world.newInstance("Humanoid")
				humanoid.DisplayDistanceType = "HumanoidDisplayDistanceType.Viewer"
				humanoid.DisplayName = "테스트 플레이어"
				humanoid.Parent = target
				world.sendDetection({ entry("P1", target) })
				local plate = head:FindFirstChild("DetectedName")
				expect(plate:FindFirstChildOfClass("TextLabel").TextSize).toBe(DetectionConfig.Nameplate.TextSize)
				expect(humanoid.DisplayDistanceType).toBe("HumanoidDisplayDistanceType.None")
				world.setFaction("Civilian")
				expect(head:FindFirstChild("DetectedName")).toBeNil()
				expect(humanoid.DisplayDistanceType).toBe("HumanoidDisplayDistanceType.Viewer")
			end
		)

		t.test("이미 괴수로 시작한 세계(Init 때 진영이 괴수)도 그린다", function()
			local world = ClientWorld.new({ controllers = { "DetectionController" }, detectflight = true })
			world.setFaction("Monster")
			world.boot()
			world.sendDetection({ entry("P1", human(world, "H1")) })
			expect(#world.liveHighlights()).toBe(1)
		end)

		t.test(
			"진영이 괴수가 아니게 되면 받은 목록·Seq 를 비우고 모든 Highlight 를 즉시 파괴한다(시간이 흐르지 않아도)",
			function()
				local world = buildWorld()
				becomeMonster(world)
				world.sendDetection({ entry("P1", human(world, "H1", 10)), entry("P2", human(world, "H2", 20)) })
				expect(#world.liveHighlights()).toBe(2)
				expect(world.heartbeatCount()).toBe(1)
				world.setFaction("Military") -- 사망 후 인간으로 부활 등
				expect(#world.liveHighlights()).toBe(0)
				expect(world.liveCount("Highlight")).toBe(0)
				local state = controller(world).getState()
				expect(state.TargetCount).toBe(0)
				expect(state.LastSeq).toBeNil()
				expect(world.heartbeatCount()).toBe(0)
				-- 다시 괴수가 되면 Seq 를 처음부터 받아들인다
				becomeMonster(world)
				world.sendDetection({ entry("P1", human(world, "H3")) }, 1)
				expect(#world.liveHighlights()).toBe(1)
			end
		)

		t.test(
			"진영 Attribute 가 값만 같게 다시 쓰여도(변경 없음) 아무것도 지우지 않는다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				world.sendDetection({ entry("P1", human(world, "H1")) })
				becomeMonster(world)
				expect(#world.liveHighlights()).toBe(1)
			end
		)
	end)

	t.describe("가까운 순으로 최대 31개만 그린다", function()
		local function manyTargets(world, count, firstX)
			local list = {}
			for index = 1, count do
				local id = string.format("P%03d", index)
				table.insert(list, entry(id, human(world, id, (firstX or 0) + index * 10)))
			end
			return list
		end

		t.test("대상이 40개면 Highlight 는 31개(Config.Detection.HardLimit), 가까운 31개", function()
			local world = buildWorld()
			becomeMonster(world)
			world.sendDetection(manyTargets(world, 40))
			expect(HARD_LIMIT).toBe(31)
			expect(#world.liveHighlights()).toBe(31)
			local names = adornees(world)
			expect(names[1]).toBe("P001")
			expect(names[31]).toBe("P031")
			expect(world.peakLive("Highlight")).toBe(31)
		end)

		t.test(
			"더 가까운 대상이 생기면 가장 먼 것을 먼저 지우고(31개를 넘는 순간이 없다) 새로 만든다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local list = manyTargets(world, 31, 100)
				world.sendDetection(list)
				expect(#world.liveHighlights()).toBe(31)
				local near = human(world, "NEAR", 1)
				table.insert(list, entry("NEAR", near))
				world.sendDetection(list)
				expect(#world.liveHighlights()).toBe(31)
				expect(world.peakLive("Highlight")).toBe(31)
				local names = adornees(world)
				expect(table.find(names, "NEAR")).never.toBeNil()
				expect(table.find(names, "P031")).toBeNil() -- 가장 먼 것이 빠졌다
			end
		)

		t.test(
			"Config.Detection.MaxHighlights 는 줄일 수 있지만 HardLimit(31)을 넘기지는 못한다",
			function()
				local small = buildWorld({
					config = function(config)
						config.Detection.MaxHighlights = 2
					end,
				})
				becomeMonster(small)
				small.sendDetection(manyTargets(small, 5))
				expect(adornees(small)).toEqual({ "P001", "P002" })
				local large = buildWorld({
					config = function(config)
						config.Detection.MaxHighlights = 100
					end,
				})
				becomeMonster(large)
				large.sendDetection(manyTargets(large, 40))
				expect(#large.liveHighlights()).toBe(DetectionUiState.limit(DetectionConfig))
				expect(#large.liveHighlights()).toBe(31)
			end
		)

		t.test(
			"가까운 순의 기준점 = 내 캐릭터 루트(없으면 카메라). 내가 움직이면 갱신 간격 뒤 다시 고른다",
			function()
				local world = buildWorld({
					config = function(config)
						config.Detection.MaxHighlights = 1
					end,
				})
				becomeMonster(world)
				local left = human(world, "LEFT", -50)
				local right = human(world, "RIGHT", 60)
				world.sendDetection({ entry("L", left), entry("R", right) })
				expect(adornees(world)).toEqual({ "LEFT" }) -- 카메라 (0,10,0) 기준: 50 < 60
				local me = world.addLocalMonster({ position = Vector3.new(200, 5, 0) })
				world.step(REFRESH + 0.1)
				expect(adornees(world)).toEqual({ "RIGHT" }) -- 내 루트 (200,5,0) 기준: 140 < 250
				expect(me ~= nil).toBe(true)
				expect(world.peakLive("Highlight")).toBe(1)
			end
		)
	end)

	t.describe("벽 너머로도 보인다(Config 토글)", function()
		t.test("SeeThroughWalls = true → AlwaysOnTop, false → Occluded", function()
			for _, case in { { true, "HighlightDepthMode.AlwaysOnTop" }, { false, "HighlightDepthMode.Occluded" } } do
				local world = buildWorld({
					config = function(config)
						config.Detection.SeeThroughWalls = case[1]
					end,
				})
				becomeMonster(world)
				world.sendDetection({ entry("P1", human(world, "H1")) })
				expect(world.liveHighlights()[1].DepthMode).toBe(case[2])
			end
		end)
	end)

	t.describe("서버 메시지 방어: 낡은 Seq 는 무시하고 외부 값은 건너뛴다", function()
		t.test("Seq 가 더 크지 않은 메시지는 버린다(같은 번호·낡은 번호)", function()
			local world = buildWorld()
			becomeMonster(world)
			local a, b = human(world, "A", 10), human(world, "B", 20)
			world.sendDetection({ entry("A", a) }, 5)
			world.sendDetection({ entry("B", b) }, 3)
			world.sendDetection({ entry("B", b) }, 5)
			expect(adornees(world)).toEqual({ "A" })
			expect(controller(world).getState().LastSeq).toBe(5)
			world.sendDetection({ entry("B", b) }, 6)
			expect(adornees(world)).toEqual({ "B" })
			expect(controller(world).getState().LastSeq).toBe(6)
		end)

		t.test(
			"잘못된 Seq(문자열·NaN·소수·무한대)·표가 아닌 페이로드·Targets 없음은 버리고 오류 없이 지나간다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local a = human(world, "A")
				world.sendDetection({ entry("A", a) }, 1)
				for _, seq in { "x", 0 / 0, 2.5, math.huge } do
					world.sendDetection({ entry("B", human(world, "B")) }, seq)
				end
				world.fire(REMOTE, nil)
				world.fire(REMOTE, "string")
				world.fire(REMOTE, { Seq = 9 })
				world.fire(REMOTE, { Seq = 9, Targets = "x" })
				expect(adornees(world)).toEqual({ "A" })
				expect(controller(world).getState().LastSeq).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"nil(스트리밍되지 않은)·Instance 가 아닌 값·Id 가 이상한 대상은 건너뛰고 나머지는 그린다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local good = human(world, "GOOD")
				world.sendDetection({
					{ Id = "N1", IsVehicle = false }, -- Instance = nil
					{ Id = "N2", Instance = "not an instance", IsVehicle = false },
					{ Id = "N3", Instance = { Name = "fake table" }, IsVehicle = false },
					{ Id = "", Instance = good },
					{ Id = 7, Instance = good },
					"junk",
					entry("OK", good),
				})
				expect(adornees(world)).toEqual({ "GOOD" })
				expect(#world.createdInstances("Highlight")).toBe(1)
				noProblems(world)
			end
		)

		t.test("같은 Id 가 두 번 오면 먼저 온 것만 그린다", function()
			local world = buildWorld()
			becomeMonster(world)
			world.sendDetection({ entry("P", human(world, "FIRST", 10)), entry("P", human(world, "SECOND", 20)) })
			expect(adornees(world)).toEqual({ "FIRST" })
		end)

		t.test("차량 대상(IsVehicle)도 Instance 하나에 Highlight 하나", function()
			local world = buildWorld()
			becomeMonster(world)
			local vehicle = human(world, "Truck", 30)
			world.sendDetection({ entry("V1", vehicle, true) })
			expect(adornees(world)).toEqual({ "Truck" })
		end)
	end)

	t.describe("대상이 바뀌면 따라간다(갱신 간격마다)", function()
		t.test(
			"대상이 사라진 새 목록(또는 빈 목록)이 오면 그 Highlight 를 즉시 지우고 Heartbeat 도 끊는다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local a, b = human(world, "A", 10), human(world, "B", 20)
				world.sendDetection({ entry("A", a), entry("B", b) })
				expect(world.heartbeatCount()).toBe(1)
				world.sendDetection({ entry("B", b) })
				expect(adornees(world)).toEqual({ "B" })
				world.sendDetection({})
				expect(#world.liveHighlights()).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				expect(world.liveCount("Highlight")).toBe(0)
			end
		)

		t.test(
			"대상 Model 이 파괴되거나 스트리밍에서 빠지면 갱신 간격 뒤 지우고, 돌아오면 다시 만든다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local a, b = human(world, "A", 10), human(world, "B", 20)
				world.sendDetection({ entry("A", a), entry("B", b) })
				world.streamOut(a)
				b:Destroy()
				world.step(REFRESH + 0.1)
				expect(#world.liveHighlights()).toBe(0)
				world.streamIn(a)
				world.step(REFRESH + 0.1)
				expect(adornees(world)).toEqual({ "A" })
				noProblems(world)
			end
		)

		t.test(
			"같은 Id 의 Instance 가 바뀌면(리스폰) 옛 Highlight 를 지우고 새 Model 에 만든다(동시에 둘이 있지 않다)",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local old = human(world, "OLD", 10)
				world.sendDetection({ entry("P1", old) })
				local newer = human(world, "NEW", 12)
				world.sendDetection({ entry("P1", newer) })
				expect(adornees(world)).toEqual({ "NEW" })
				expect(world.peakLive("Highlight")).toBe(1)
				expect(#world.createdInstances("Highlight")).toBe(2)
			end
		)

		t.test(
			"바뀐 것이 없으면 시간이 흘러도 Highlight 를 다시 만들거나 쓰지 않는다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				world.sendDetection({ entry("P1", human(world, "H1")) })
				local highlight = world.liveHighlights()[1]
				local writes = #world.writesOf(highlight)
				world.step(REFRESH * 6)
				world.sendDetection({ entry("P1", world.liveHighlights()[1].Adornee) }) -- 재전송(같은 내용)
				expect(#world.createdInstances("Highlight")).toBe(1)
				expect(#world.writesOf(highlight)).toBe(writes)
				expect(world.liveHighlights()[1] == highlight).toBe(true)
			end
		)

		t.test("Highlight 가 밖에서 파괴되어도 다음 갱신에서 다시 만든다", function()
			local world = buildWorld()
			becomeMonster(world)
			world.sendDetection({ entry("P1", human(world, "H1")) })
			world.liveHighlights()[1]:Destroy()
			world.step(REFRESH + 0.1)
			expect(#world.liveHighlights()).toBe(1)
		end)
	end)

	t.describe("로컬 폴더·연결·정리", function()
		t.test("Highlight 는 Workspace/DetectionHighlights(처음 필요할 때 만든다)에 둔다", function()
			local world = buildWorld()
			becomeMonster(world)
			expect(world.highlightFolder()).toBeNil()
			world.sendDetection({ entry("P1", human(world, "H1")) })
			local folder = world.highlightFolder()
			expect(folder ~= nil).toBe(true)
			expect(folder.Name).toBe(FOLDER)
			expect(folder.Parent == world.workspace).toBe(true)
			expect(world.liveHighlights()[1].Parent == folder).toBe(true)
		end)

		t.test(
			"Net 연결은 Start 에서(Init 에는 없다). Heartbeat 는 괴수이고 대상이 있을 때만 하나",
			function()
				local world = ClientWorld.new({ controllers = { "DetectionController" }, detectflight = true })
				world.init()
				expect(world.clientEvents[REMOTE]).toBeNil()
				expect(world.heartbeatCount()).toBe(0)
				world.start()
				expect(world.clientEvents[REMOTE] ~= nil).toBe(true)
				expect(world.clientEvents[REMOTE]:Count()).toBe(1)
				becomeMonster(world)
				expect(world.heartbeatCount()).toBe(0) -- 괴수여도 대상이 없으면 연결 없음
				world.sendDetection({ entry("P1", human(world, "H1")) })
				expect(world.heartbeatCount()).toBe(1)
				world.sendDetection({ entry("P1", human(world, "H2")) })
				expect(world.heartbeatCount()).toBe(1) -- 여러 번 받아도 하나
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test("플레이어가 사라지면 Highlight·폴더·연결을 모두 정리한다", function()
			local world = buildWorld()
			becomeMonster(world)
			world.sendDetection({ entry("P1", human(world, "H1")), entry("P2", human(world, "H2")) })
			local folder = world.highlightFolder()
			world.player.Destroying:Fire()
			world.flush()
			expect(world.liveCount("Highlight")).toBe(0)
			expect(world.isDestroyed(folder)).toBe(true)
			expect(world.heartbeatCount()).toBe(0)
			expect(world.clientEvents[REMOTE]:Count()).toBe(0)
			noProblems(world)
		end)
	end)
end
