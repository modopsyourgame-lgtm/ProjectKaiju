--!nonstrict
-- 괴수 선택 클라이언트(Controllers/MonsterSelectController + Ui/MonsterSelectView) 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.9·§6·§9.2.
-- 이 파일들은 Roblox GUI 를 직접 만지는 연결부라서 Lune 에서 그대로는 돌릴 수 없다. 그래서 tests/support/ClientWorld 의 가짜 Roblox 세계에서 진짜 소스를 실행한다.
-- 순수 규칙(MonsterSelectState·Catalog·ProfileSchema)도 진짜를 쓴다. 서버는 world.server 의 핸들러로 흉내 낸다.
--
-- 확인하는 것: Init 은 대기·Net 호출이 없고 Start 가 상태 리스너를 먼저 연결한 뒤 상태를 조회·재시도, 선택 창 자동 표시·카운트다운·확인 흐름,
--             카드 강조는 서버 호출 없음·확인이 Monster.Select 하나만 보냄, 결과 코드 메시지·nil 응답 = Throttled, 낡은 Seq 무시, 열기 버튼, 해금 표시,
--             ResetOnSpawn=false·PC/모바일 배율·터치 크기·화면 안 배치, Heartbeat 연결 수, 정리.
-- 확인하지 못하는 것: 실제 렌더링(글자 모양·겹침·색)·실제 터치·복제 타이밍 → PROGRESS.md 의 "사용자 직접 확인 목록".
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local TableUtil = t.load("shared/Util/TableUtil")
	local MonsterSelectState = t.load("shared/Logic/MonsterSelectState")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local STATE, GET_STATE, SELECT = Names.Remote.MonsterState, Names.Remote.MonsterGetState, Names.Remote.MonsterSelect
	local GET_PROFILE = Names.Remote.DataGetProfile
	local PROFILE_CHANGED = Names.Remote.DataProfileChanged
	local PENDING = ClientWorld.PENDING
	local GUI, OPEN_GUI = "MonsterSelect", "MonsterSelectOpen"
	local BIO_LAND, BIO_SEA, NONBIO_LAND = Names.Item.Bio_Land_T1, Names.Item.Bio_Sea_T1, Names.Item.NonBio_Land_T1
	local MONSTER_COUNT = 6
	local PICK_SECONDS = 15 -- Config.Monster.Select.PickSeconds 와 같은 값(스냅샷 만들 때만 쓴다)

	local SCREENS = {
		{ name = "휴대폰 세로 360x640", touch = true, size = { 360, 640 } },
		{ name = "휴대폰 가로 844x390", touch = true, size = { 844, 390 } },
		{ name = "PC 1280x720", touch = false, size = { 1280, 720 } },
		{ name = "PC 1920x1080", touch = false, size = { 1920, 1080 } },
	}

	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "DataController", "MonsterSelectController" },
			monster = true,
			screen = opts.screen,
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = opts.config,
			-- UnlockCatalog 는 Roblox 전용 집계(폴더 순회)라서 같은 규칙(Catalog.build)으로 직접 만들어 넣는다
			overrides = function(w)
				local sections = {
					Monsters = TableUtil.deepCopy(MonstersData),
					Military = TableUtil.deepCopy(MilitaryData),
					Civilian = TableUtil.deepCopy(CivilianData),
				}
				local built, reason = w.loadShared("Logic/Catalog")
					.build(sections, w.loadShared("Data/Factions"), w.config.Shop.Prices)
				assert(built ~= nil, tostring(reason))
				return { UnlockCatalog = TableUtil.deepFreeze(built) }
			end,
		})
		world.unlocked = {}
		world.serverState = nil -- Monster.GetState 의 응답(nil = 아직 준비 전)
		world.server[GET_PROFILE] = function()
			return {
				Seq = 1,
				Points = 0,
				Unlocked = TableUtil.deepCopy(world.unlocked),
				MonsterUpgrades = {},
				ClanIds = {},
			}
		end
		world.server[GET_STATE] = function()
			return world.serverState
		end
		world.server[SELECT] = function()
			return true, "Ok"
		end
		return world
	end

	-- 서버가 보내는 선택 상태. holdSeconds > 0 이면 선택 창 대기 중(PickEndsAt = 지금 + holdSeconds), 0 이면 대기 창 없음.
	local function snap(world, seq, selected, holdSeconds)
		return {
			Seq = seq,
			Selected = selected or BIO_LAND,
			PickEndsAt = if (holdSeconds or 0) > 0 then world.serverTime() + holdSeconds else 0,
			ServerTime = world.serverTime(),
		}
	end

	-- 부팅하고 괴수 진영이 된 세계(스냅샷은 GetState 응답으로 받는다)
	local function bootMonster(world, snapshot)
		world.serverState = snapshot
		world.boot()
		world.setAttr(Names.Attr.Faction, "Monster")
		return world
	end

	-- 세계를 만들고 스냅샷(selected·holdSeconds)을 GetState 응답으로 준 뒤 괴수 진영으로 부팅한다
	local function monsterWorld(opts, selected, holdSeconds)
		local world = buildWorld(opts)
		return bootMonster(world, snap(world, 1, selected, holdSeconds))
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	local function visible(instance)
		return instance.Visible == true
	end

	local function card(world, id)
		return world.get(GUI, "Card_" .. id)
	end

	local function status(world, id)
		return card(world, id):FindFirstChild("Status").Text
	end

	local function message(world)
		return world.get(GUI, "Message").Text
	end

	local function cardCount(world)
		local count = 0
		for _, descendant in world.gui(GUI):GetDescendants() do
			if string.sub(descendant.Name, 1, 5) == "Card_" then
				count += 1
			end
		end
		return count
	end

	local function selectRequests(world)
		return world.requestsTo(SELECT)
	end

	t.describe("부팅: Init 은 대기·서버 호출이 없고 Start 가 상태를 받는다", function()
		t.test(
			"Init 만 하면 화면(ResetOnSpawn=false)이 있고 Net 은 건드리지 않는다. 처음에는 아무것도 보이지 않는다",
			function()
				local world = buildWorld()
				world.init()
				expect(#world.requests).toBe(0)
				expect(world.clientEvents[STATE]).toBeNil()
				for _, name in { GUI, OPEN_GUI } do
					expect(world.gui(name).ResetOnSpawn).toBe(false)
				end
				expect(world.gui(GUI).DisplayOrder).toBe(world.config.Ui.MonsterSelect.DisplayOrder)
				expect(world.gui(OPEN_GUI).DisplayOrder).toBe(world.config.Ui.MonsterSelect.OpenButtonDisplayOrder)
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"Start: 상태 리스너를 연결하고 조회한다. 응답이 없으면 StateRetrySeconds 간격으로 재시도하고 받으면 멈춘다",
			function()
				local world = buildWorld()
				world.boot()
				expect(world.clientEvents[STATE] ~= nil).toBe(true)
				expect(#world.requestsTo(GET_STATE)).toBe(1)
				local retry = world.config.Ui.MonsterSelect.StateRetrySeconds
				world.step(retry * 2.5)
				expect(#world.requestsTo(GET_STATE)).toBe(3)
				world.serverState = snap(world, 1, BIO_SEA)
				world.step(retry)
				local after = #world.requestsTo(GET_STATE)
				world.step(retry * 3)
				expect(#world.requestsTo(GET_STATE)).toBe(after)
				expect(world.logCount("Warn", "괴수 선택 상태를 받지 못했다")).toBe(1) -- 같은 경고를 반복하지 않는다
			end
		)

		t.test("푸시 이벤트가 먼저 오면 재시도를 멈춘다", function()
			local world = buildWorld()
			world.boot()
			world.fire(STATE, snap(world, 1, BIO_LAND))
			local count = #world.requestsTo(GET_STATE)
			world.step(world.config.Ui.MonsterSelect.StateRetrySeconds * 3)
			expect(#world.requestsTo(GET_STATE)).toBe(count)
		end)

		t.test("PlayerGui 가 늦게 생겨도 Start 가 기다려서 화면을 만든다", function()
			local world = buildWorld({ noPlayerGui = true })
			world.init()
			expect(world.gui(GUI)).toBeNil()
			world.start()
			world.playerGui.Parent = world.player
			world.step(0.5)
			expect(world.gui(GUI) ~= nil).toBe(true)
			noProblems(world)
		end)
	end)

	t.describe("선택 창: 괴수 진영이면 대기 창이 자동으로 뜬다", function()
		t.test(
			"괴수가 아닌 진영이거나 진영이 없으면 창도 열기 버튼도 보이지 않는다",
			function()
				local world = buildWorld()
				world.serverState = snap(world, 1, BIO_LAND, PICK_SECONDS)
				world.boot()
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(false)
				world.setAttr(Names.Attr.Faction, "Military")
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(false)
			end
		)

		t.test(
			"대기 창: 카드 6장·카운트다운·닫기 없음·확인 문구. 현재 선택은 서버 스냅샷",
			function()
				local world = monsterWorld(nil, BIO_SEA, PICK_SECONDS)
				expect(visible(world.get(GUI, "Backdrop"))).toBe(true)
				expect(cardCount(world)).toBe(MONSTER_COUNT)
				expect(world.get(GUI, "Countdown").Text).toBe(string.format(Strings.Monster.Countdown, PICK_SECONDS))
				expect(visible(world.get(GUI, "Close"))).toBe(false)
				expect(world.get(GUI, "Confirm").Text).toBe(Strings.Monster.ConfirmCurrent)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(false)
				expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
				expect(card(world, BIO_SEA):FindFirstChildOfClass("UIStroke").Enabled).toBe(true)
				expect(card(world, BIO_LAND):FindFirstChildOfClass("UIStroke").Enabled).toBe(false)
				expect(card(world, BIO_LAND):FindFirstChild("Name").Text).toBe(Strings.Items[BIO_LAND].Name)
				expect(status(world, NONBIO_LAND)).toBe(Strings.Monster.LockedHint)
				noProblems(world)
			end
		)

		t.test(
			"카운트다운은 Heartbeat 하나로 줄어들고 시간이 끝나면 창이 닫히며 연결도 끊어진다",
			function()
				local world = bootMonster(buildWorld(), nil)
				world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
				expect(world.heartbeatCount()).toBe(1)
				world.step(1.5)
				expect(world.get(GUI, "Countdown").Text).toBe(
					string.format(Strings.Monster.Countdown, PICK_SECONDS - 1)
				)
				expect(world.heartbeatCount()).toBe(1)
				world.step(PICK_SECONDS)
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
				noProblems(world)
			end
		)

		t.test("확정되면(서버가 PickEndsAt = 0 을 보내면) 창이 닫힌다", function()
			local world = bootMonster(buildWorld(), nil)
			world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
			world.fire(STATE, snap(world, 2, BIO_LAND, 0))
			expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
			expect(world.heartbeatCount()).toBe(0)
		end)
	end)

	t.describe(
		"카드·확인: 카드는 로컬 강조뿐이고 확인이 서버에 Monster.Select 를 보낸다",
		function()
			t.test(
				"잠긴 카드를 눌러도 아무 일도 없고, 해금된 카드는 서버 호출 없이 강조만 된다",
				function()
					local world = bootMonster(buildWorld(), nil)
					world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
					world.click(card(world, NONBIO_LAND))
					expect(status(world, NONBIO_LAND)).toBe(Strings.Monster.LockedHint)
					world.click(card(world, BIO_SEA))
					expect(status(world, BIO_SEA)).toBe(Strings.Monster.PendingMarker)
					expect(status(world, BIO_LAND)).toBe(Strings.Monster.CurrentMarker) -- 현재 선택은 서버가 확정한 것 그대로
					expect(#selectRequests(world)).toBe(0)
				end
			)

			t.test(
				"강조한 카드로 확인하면 그 ID 하나만 보내고, 서버 상태가 와야 현재 선택이 바뀐다",
				function()
					local world = bootMonster(buildWorld(), nil)
					world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
					world.click(card(world, BIO_SEA))
					world.click(world.get(GUI, "Confirm"))
					expect(#selectRequests(world)).toBe(1)
					expect(selectRequests(world)[1].args.n).toBe(1)
					expect(selectRequests(world)[1].args[1]).toBe(BIO_SEA)
					expect(message(world)).toBe(Strings.Monster.Result.Ok)
					expect(status(world, BIO_LAND)).toBe(Strings.Monster.CurrentMarker) -- 응답만으로는 바뀌지 않는다(서버 푸시를 기다린다)
					world.fire(STATE, snap(world, 2, BIO_SEA, 0))
					expect(visible(world.get(GUI, "Backdrop"))).toBe(false) -- 확정: 대기 창이 닫힌다
					world.click(world.get(OPEN_GUI, "OpenButton"))
					expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
					expect(status(world, BIO_LAND)).toBe("")
				end
			)

			t.test(
				"강조 없이 확인하면 서버가 확정한 현재 선택을 보낸다. 서버 선택을 다시 누르면 강조가 풀린다",
				function()
					local world = bootMonster(buildWorld(), nil)
					world.fire(STATE, snap(world, 1, BIO_SEA, PICK_SECONDS))
					world.click(card(world, BIO_LAND))
					world.click(card(world, BIO_SEA))
					expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
					world.click(world.get(GUI, "Confirm"))
					expect(selectRequests(world)[1].args[1]).toBe(BIO_SEA)
				end
			)

			t.test(
				"해금 보기가 오면 구매한 괴수 카드가 눌러진다(비생물형 구매 → 해금)",
				function()
					local world = bootMonster(buildWorld(), nil)
					world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
					world.click(card(world, NONBIO_LAND))
					expect(status(world, NONBIO_LAND)).toBe(Strings.Monster.LockedHint)
					world.fire(PROFILE_CHANGED, {
						Seq = 5,
						Points = 0,
						Unlocked = { [NONBIO_LAND] = true },
						MonsterUpgrades = {},
						ClanIds = {},
					})
					expect(status(world, NONBIO_LAND)).toBe("")
					world.click(card(world, NONBIO_LAND))
					world.click(world.get(GUI, "Confirm"))
					expect(selectRequests(world)[1].args[1]).toBe(NONBIO_LAND)
				end
			)

			t.test("응답 코드마다 정해진 문구를 보이고, 성공(Ok·Same)만 창을 닫는다", function()
				local expectClosed = { Ok = true, Same = true }
				for _, code in { "Ok", "Same", "NotFound", "NotUnlocked", "WrongFaction", "Invalid" } do
					local world = bootMonster(buildWorld(), nil)
					world.fire(STATE, snap(world, 1, BIO_LAND, 0))
					world.click(world.get(OPEN_GUI, "OpenButton"))
					expect(visible(world.get(GUI, "Backdrop"))).toBe(true)
					world.server[SELECT] = function()
						return expectClosed[code] == true, code
					end
					world.click(world.get(GUI, "Confirm"))
					expect(message(world)).toBe(Strings.Monster.Result[code])
					expect(visible(world.get(GUI, "Backdrop"))).toBe(expectClosed[code] ~= true)
				end
			end)

			t.test(
				"응답이 없거나(nil) 통신 오류면 '잠시 후 다시' 문구. 메시지는 MessageClearSeconds 뒤에 사라진다",
				function()
					local world = bootMonster(buildWorld(), nil)
					world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
					world.server[SELECT] = function()
						return nil
					end
					world.click(world.get(GUI, "Confirm"))
					expect(message(world)).toBe(Strings.Monster.Result.Throttled)
					world.step(world.config.Ui.MonsterSelect.MessageClearSeconds + 0.5)
					expect(message(world)).toBe("")
					world.server[SELECT] = function()
						error("통신 오류")
					end
					world.click(world.get(GUI, "Confirm"))
					expect(message(world)).toBe(Strings.Monster.Result.Throttled)
					expect(world.logCount("Warn", "괴수 선택 요청 실패")).toBe(1)
				end
			)

			t.test("응답을 기다리는 동안 다시 눌러도 요청은 하나뿐이다", function()
				local world = bootMonster(buildWorld(), nil)
				world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
				world.server[SELECT] = function()
					coroutine.yield(PENDING)
					return true, "Ok"
				end
				world.click(world.get(GUI, "Confirm"))
				world.click(world.get(GUI, "Confirm"))
				expect(#selectRequests(world)).toBe(1)
				world.respond(true, "Ok")
				world.click(world.get(GUI, "Confirm"))
				expect(#selectRequests(world)).toBe(2)
			end)

			t.test(
				"상태를 받기 전에는 카드도 확인도 눌러도 서버에 아무것도 보내지 않는다(불러오는 중)",
				function()
					local world = bootMonster(buildWorld(), nil)
					expect(visible(world.get(GUI, "Backdrop"))).toBe(false) -- 대기 창 정보가 없으니 열기 버튼만
					world.click(world.get(OPEN_GUI, "OpenButton"))
					expect(visible(world.get(GUI, "Backdrop"))).toBe(true)
					expect(message(world)).toBe(Strings.Monster.Loading)
					world.click(card(world, BIO_SEA))
					world.click(world.get(GUI, "Confirm"))
					expect(#selectRequests(world)).toBe(0)
				end
			)
		end
	)

	t.describe("서버 상태 병합: Seq 가 큰 것만 채택한다", function()
		t.test("낡은(작은·같은 Seq) 스냅샷과 형식이 틀린 값은 무시한다", function()
			local world = bootMonster(buildWorld(), nil)
			world.fire(STATE, snap(world, 5, BIO_SEA, 0))
			world.click(world.get(OPEN_GUI, "OpenButton"))
			expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
			world.fire(STATE, snap(world, 4, BIO_LAND, 0)) -- 낡음
			world.fire(STATE, snap(world, 5, BIO_LAND, 0)) -- 같은 번호
			expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
			for _, bad in { "문자열", {}, { Seq = 9 }, { Seq = 9, Selected = 7, PickEndsAt = 0, ServerTime = 1 } } do
				world.fire(STATE, bad)
			end
			world.fire(STATE, { Seq = 10, Selected = BIO_LAND, PickEndsAt = -1, ServerTime = 1 }) -- 음수 시각
			expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
			world.fire(STATE, snap(world, 6, BIO_LAND, 0))
			expect(status(world, BIO_LAND)).toBe(Strings.Monster.CurrentMarker)
			noProblems(world)
		end)

		t.test("조회 응답이 푸시보다 늦게 와도(낡은 Seq) 덮어쓰지 않는다", function()
			local world = buildWorld()
			world.server[GET_STATE] = function()
				coroutine.yield(PENDING)
				return snap(world, 1, BIO_LAND, 0)
			end
			world.boot()
			world.setAttr(Names.Attr.Faction, "Monster")
			world.fire(STATE, snap(world, 2, BIO_SEA, 0))
			world.respond(snap(world, 1, BIO_LAND, 0))
			world.click(world.get(OPEN_GUI, "OpenButton"))
			expect(status(world, BIO_SEA)).toBe(Strings.Monster.CurrentMarker)
		end)
	end)

	t.describe("'괴수 선택' 열기 버튼", function()
		t.test(
			"대기 창이 아닐 때 위쪽 가운데 버튼으로 열고 닫을 수 있다. 다음 출격부터 적용된다는 안내가 보인다",
			function()
				local world = bootMonster(buildWorld(), nil)
				world.fire(STATE, snap(world, 1, BIO_LAND, 0))
				local open = world.get(OPEN_GUI, "OpenButton")
				expect(visible(open)).toBe(true)
				expect(open.Text).toBe(Strings.Monster.OpenButton)
				world.click(open)
				expect(visible(world.get(GUI, "Backdrop"))).toBe(true)
				expect(visible(open)).toBe(false)
				expect(visible(world.get(GUI, "Close"))).toBe(true)
				expect(world.get(GUI, "Countdown").Text).toBe(Strings.Monster.NextSpawnHint)
				expect(world.get(GUI, "Confirm").Text).toBe(Strings.Monster.Confirm)
				world.click(world.get(GUI, "Close"))
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(open)).toBe(true)
			end
		)

		t.test("열린 창은 막을 눌러도 닫히지만 대기 창 동안은 닫히지 않는다", function()
			local world = bootMonster(buildWorld(), nil)
			world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
			world.click(world.get(GUI, "Backdrop"))
			expect(visible(world.get(GUI, "Backdrop"))).toBe(true)
			world.fire(STATE, snap(world, 2, BIO_LAND, 0))
			world.click(world.get(OPEN_GUI, "OpenButton"))
			world.click(world.get(GUI, "Backdrop"))
			expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
		end)

		t.test(
			"진영을 바꾸면 열려 있던 창도 강조도 사라지고 괴수 진영으로 돌아오면 처음부터다",
			function()
				local world = bootMonster(buildWorld(), nil)
				world.fire(STATE, snap(world, 1, BIO_LAND, 0))
				world.click(world.get(OPEN_GUI, "OpenButton"))
				world.click(card(world, BIO_SEA))
				world.setAttr(Names.Attr.Faction, "Military")
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(false)
				world.setAttr(Names.Attr.Faction, "Monster")
				expect(visible(world.get(GUI, "Backdrop"))).toBe(false)
				expect(visible(world.get(OPEN_GUI, "OpenButton"))).toBe(true)
				world.click(world.get(OPEN_GUI, "OpenButton"))
				expect(status(world, BIO_SEA)).toBe("")
			end
		)
	end)

	t.describe("화면: 배율·크기·배치", function()
		t.test(
			"같은 프레임의 여러 변경(진영·프로필·스냅샷)은 갱신 한 번으로 모인다",
			function()
				local world = monsterWorld(nil, BIO_LAND, 0)
				world.flush()
				local before = world.deferCalls
				world.player:SetAttribute(Names.Attr.Faction, "Civilian")
				world.player:SetAttribute(Names.Attr.Faction, "Monster")
				world.player:SetAttribute(Names.Attr.Faction, "Military")
				expect(world.deferCalls - before).toBe(1)
				world.flush()
			end
		)

		for _, screen in SCREENS do
			t.test(
				"패널·열기 버튼이 화면 안에 있고 계약 규칙(panelRect·openButtonRect)과 같다: "
					.. screen.name,
				function()
					local world = buildWorld({ screen = screen.size, touchOnly = screen.touch })
					bootMonster(world, snap(world, 1, BIO_LAND, PICK_SECONDS))
					local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
					expect(scale).toBe(
						if screen.touch then world.config.Platform.Mobile.UiScale else world.config.Platform.Pc.UiScale
					)
					expect(world.gui(OPEN_GUI):FindFirstChild("UIScale").Scale).toBe(scale)
					local logical = { w = screen.size[1] / scale, h = screen.size[2] / scale }
					local expected = MonsterSelectState.panelRect(world.config.Ui.MonsterSelect, logical, MONSTER_COUNT)
					local panel = world.get(GUI, "Panel")
					expect(panel.Position.XOffset).toBeNear(expected.x, 1e-6)
					expect(panel.Position.YOffset).toBeNear(expected.y, 1e-6)
					expect(panel.Size.XOffset).toBeNear(expected.w, 1e-6)
					expect(panel.Size.YOffset).toBeNear(expected.h, 1e-6)
					expect(panel.Position.XOffset >= 0 and panel.Position.YOffset >= 0).toBe(true)
					expect(panel.Position.XOffset + panel.Size.XOffset <= logical.w + 1e-6).toBe(true)
					expect(panel.Position.YOffset + panel.Size.YOffset <= logical.h + 1e-6).toBe(true)
					-- 카드 스크롤은 패널 안에 있고(높이 ≥ 0) 카드 높이 ≥ 100·버튼 높이 ≥ 60(터치)
					expect(world.get(GUI, "Scroll").Size.YOffset >= 0).toBe(true)
					expect(world.get(GUI, "Scroll").Size.YOffset <= panel.Size.YOffset).toBe(true)
					expect(card(world, BIO_LAND).Size.YOffset >= 100).toBe(true)
					expect(world.get(GUI, "Confirm").Size.YOffset >= 60).toBe(true)
					expect(world.get(GUI, "Close").Size.YOffset >= 60).toBe(true)
					-- 열기 버튼 = 위쪽 가운데, y 는 openButtonRect
					local openRect = MonsterSelectState.openButtonRect(world.config.Ui, logical)
					local open = world.get(OPEN_GUI, "OpenButton")
					expect(open.Position.XScale).toBe(0.5)
					expect(open.Position.YOffset).toBeNear(openRect.y, 1e-6)
					expect(open.Size.XOffset).toBeNear(openRect.w, 1e-6)
					expect(open.Size.YOffset).toBeNear(openRect.h, 1e-6)
					noProblems(world)
				end
			)
		end

		t.test("화면 크기가 바뀌면(카메라 ViewportSize) 패널 자리를 다시 맞춘다", function()
			local world = buildWorld({ screen = { 1280, 720 } })
			bootMonster(world, snap(world, 1, BIO_LAND, PICK_SECONDS))
			local before = world.get(GUI, "Panel").Position.XOffset
			world.setViewport(640, 720)
			local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
			local expected = MonsterSelectState.panelRect(
				world.config.Ui.MonsterSelect,
				{ w = 640 / scale, h = 720 / scale },
				MONSTER_COUNT
			)
			expect(world.get(GUI, "Panel").Position.XOffset).toBeNear(expected.x, 1e-6)
			expect(world.get(GUI, "Panel").Position.XOffset ~= before).toBe(true)
		end)
	end)

	t.describe("정리", function()
		t.test(
			"플레이어가 나가면 화면이 사라지고 Heartbeat 연결도 끊기며 이후 이벤트는 오류를 내지 않는다",
			function()
				local world = bootMonster(buildWorld(), nil)
				world.fire(STATE, snap(world, 1, BIO_LAND, PICK_SECONDS))
				expect(world.heartbeatCount()).toBe(1)
				world.player:Destroy()
				world.flush()
				expect(world.heartbeatCount()).toBe(0)
				expect(world.isDestroyed(world.playerGui)).toBe(true)
				world.fire(STATE, snap(world, 2, BIO_SEA, 0))
				world.step(1)
				noProblems(world)
			end
		)
	end)
end
