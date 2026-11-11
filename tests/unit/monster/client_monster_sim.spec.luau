--!nonstrict
-- 괴수 공격 클라이언트(Controllers/MonsterController + Ui/MonsterHudView, 그리고 CombatController 의 괴수 HUD 숨김) 시뮬레이션 스펙. 계약: docs/stages/stage-5a.md §3.9·§6·§9.2.
-- 진짜 컨트롤러·View·순수 규칙(MonsterHudState·MonsterStats)을 ClientWorld 의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계).
-- 확인하는 것: PC 마우스 왼쪽 공격(살아 있는 괴수일 때만, 채팅 중·처리된 입력·살아 있지 않음·괴수 아님은 무시), 쿨다운 안에는 보내지 않음(연사 간격),
--   모바일 공격 버튼(≥Hud.MinButtonPx·점프 영역 회피·누르고 있으면 연사), 쿨다운 막대·물 밖 경고, 공격 이펙트는 서버가 확정한 MonsterAttackSeq 증가에만 반응(거리·개수·수명),
--   카메라 줌 설정·복원, 전투 HUD 가 괴수에게 숨겨짐, Heartbeat 연결 수, 정리.
-- 확인하지 못하는 것: 실제 렌더링·실제 터치·Humanoid 카메라와의 상호작용 → PROGRESS.md 의 "사용자 직접 확인 목록".
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local MonsterStats = t.load("shared/Logic/MonsterStats")
	local HudCtx = require("../hud/hudctx")
	local hudCtx, HudLayout = HudCtx.new(t)
	local MIN_BUTTON = t.load("shared/Config/Hud").MinButtonPx

	local ATTACK = Names.Remote.MonsterAttack
	local SEQ = Names.Attr.MonsterAttackSeq
	local COOLDOWN = 0.5 -- 시험용 쿨다운(초). 서버가 알려 주는 값 흉내
	local BIO_LAND, BIO_SEA = Names.Item.Bio_Land_T1, Names.Item.Bio_Sea_T1
	local GUI = "MonsterHud"
	local WARN_GUI = "MonsterHudTop" -- 물 밖 경고 알약 전용 ScreenGui(CoreUISafeInsets: 위쪽 가운데 버튼들과 같은 안전 영역)

	local TOUCH_SCREENS = {
		{ 360, 640 },
		{ 667, 375 },
		{ 844, 390 },
		{ 932, 430 },
	}

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- 괴수 컨트롤러가 든 세계. 카메라는 (0,10,0)에서 -Z 를 본다.
	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = opts.controllers or { "MonsterController" },
			monster = true,
			screen = opts.screen or { 1280, 720 },
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = opts.config,
		})
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		if opts.beforeBoot ~= nil then
			opts.beforeBoot(world)
		end
		world.boot()
		return world
	end

	-- 괴수 진영 + 내 괴수 몸 + (기본) 살아 있음
	local function becomeMonster(world, o)
		o = o or {}
		world.setAttr(Names.Attr.Faction, "Monster")
		local attrs = { [Names.Attr.MonsterAttackCooldown] = COOLDOWN }
		for name, value in o.attrs or {} do
			attrs[name] = value
		end
		local model =
			world.addLocalMonster({ monsterId = o.monsterId or BIO_LAND, position = o.position, attrs = attrs })
		if o.alive ~= false then
			world.setAlive(true)
		end
		return model
	end

	local function attacks(world)
		return world.firedServer(ATTACK)
	end

	local function visible(instance)
		return instance.Visible == true
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe(
		"공격 입력(PC): 살아 있는 괴수가 마우스 왼쪽을 누르면 카메라 방향으로 Monster.Attack 하나",
		function()
			t.test(
				"방향 = 카메라가 보는 방향. 서버로는 방향 하나뿐이다(쿨다운·사거리·대상은 보내지 않는다)",
				function()
					local world = buildWorld()
					becomeMonster(world)
					world.aimCamera(Vector3.new(0.6, 0, -0.8))
					world.mouse1Down()
					local calls = attacks(world)
					expect(#calls).toBe(1)
					expect(calls[1].args.n).toBe(1)
					near(calls[1].args[1], 0.6, 0, -0.8)
					noProblems(world)
				end
			)

			t.test("쿨다운 안에는 보내지 않고 끝나면 다시 보낸다(클릭 반복)", function()
				local world = buildWorld()
				becomeMonster(world)
				world.mouse1Click()
				world.step(COOLDOWN * 0.6)
				world.mouse1Click()
				expect(#attacks(world)).toBe(1)
				world.step(COOLDOWN * 0.6)
				world.mouse1Click()
				expect(#attacks(world)).toBe(2)
			end)

			t.test(
				"누르고 있으면 쿨다운 간격보다 빠르지 않게 이어서 보내고, 떼면 멈춘다",
				function()
					local world = buildWorld()
					becomeMonster(world)
					world.mouse1Down()
					world.step(COOLDOWN * 3.5)
					local count = #attacks(world)
					expect(count >= 3 and count <= 4).toBe(true)
					for index = 2, count do
						expect(attacks(world)[index].time - attacks(world)[index - 1].time >= COOLDOWN - 1e-6).toBe(
							true
						)
					end
					world.mouse1Up()
					world.step(COOLDOWN * 3)
					expect(#attacks(world)).toBe(count)
				end
			)

			t.test("괴수가 아니면(다른 진영·인간 캐릭터) 보내지 않는다", function()
				local world = buildWorld()
				world.setAttr(Names.Attr.Faction, "Military")
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				world.setAlive(true)
				world.mouse1Click()
				world.mouse1Down()
				world.step(COOLDOWN * 2)
				expect(#attacks(world)).toBe(0)
				noProblems(world)
			end)

			t.test(
				"괴수 진영이어도 괴수 몸이 없으면(캐릭터 없음·인간 몸) 보내지 않는다",
				function()
					local world = buildWorld()
					world.setAttr(Names.Attr.Faction, "Monster")
					world.setAlive(true)
					world.mouse1Click()
					world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
					world.mouse1Click()
					expect(#attacks(world)).toBe(0)
				end
			)

			t.test(
				"살아 있지 않으면(죽음·스폰 중) 받지 않고, 죽는 순간 누르고 있던 연사도 끝난다",
				function()
					local world = buildWorld()
					becomeMonster(world, { alive = false })
					world.mouse1Click()
					expect(#attacks(world)).toBe(0)
					world.setAlive(true)
					world.mouse1Down()
					expect(#attacks(world)).toBe(1)
					world.setAlive(false)
					world.step(COOLDOWN * 3)
					expect(#attacks(world)).toBe(1)
					world.setAlive(true) -- 되살아나도 아직 누르고 있다고 이어서 쏘지 않는다
					world.step(COOLDOWN * 3)
					expect(#attacks(world)).toBe(1)
				end
			)

			t.test(
				"살아 있지 않은 동안 누른 입력이 나중에 살아났을 때 몰래 이어지지 않는다",
				function()
					local world = buildWorld()
					becomeMonster(world, { alive = false })
					world.mouse1Down()
					world.setAlive(true)
					world.step(COOLDOWN * 2)
					expect(#attacks(world)).toBe(0)
				end
			)

			t.test(
				"채팅 입력 중이거나 다른 UI 가 처리한 입력(gameProcessed)이면 받지 않는다",
				function()
					local world = buildWorld()
					becomeMonster(world)
					world.input.focusTextBox(world.newInstance("TextBox"))
					world.mouse1Click()
					world.input.focusTextBox(nil)
					world.mouse1Click(true)
					world.step(COOLDOWN * 2)
					expect(#attacks(world)).toBe(0)
					world.mouse1Click()
					expect(#attacks(world)).toBe(1)
				end
			)

			t.test("채팅을 열면서 놓은 마우스도 연사를 끝낸다(뗌은 막지 않는다)", function()
				local world = buildWorld()
				becomeMonster(world)
				world.mouse1Down()
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.mouse1Up(true)
				world.input.focusTextBox(nil)
				local count = #attacks(world)
				world.step(COOLDOWN * 3)
				expect(#attacks(world)).toBe(count)
			end)
		end
	)

	t.describe("모바일 공격 버튼", function()
		local function touchInput(world)
			return { UserInputType = world.runSource("return Enum.UserInputType.Touch") }
		end

		for _, size in TOUCH_SCREENS do
			t.test(
				string.format(
					"버튼이 화면 안·점프 영역 밖에 있고 높이·너비 ≥ Hud.MinButtonPx 이다: %dx%d",
					size[1],
					size[2]
				),
				function()
					local world = buildWorld({ touchOnly = true, screen = size })
					becomeMonster(world)
					local button = world.get(GUI, "AttackButton")
					expect(visible(button)).toBe(true)
					expect(button.Active).toBe(true)
					local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
					expect(scale).toBe(world.config.Platform.Mobile.UiScale)
					local screen = { w = size[1] / scale, h = size[2] / scale }
					local rect = {
						x = button.Position.XOffset,
						y = button.Position.YOffset,
						w = button.Size.XOffset,
						h = button.Size.YOffset,
					}
					expect(rect.w >= MIN_BUTTON and rect.h >= MIN_BUTTON).toBe(true)
					expect(rect.x >= 0 and rect.y >= 0).toBe(true)
					expect(rect.x + rect.w <= screen.w + 1e-6 and rect.y + rect.h <= screen.h + 1e-6).toBe(true)
					local jump = world.config.Ui.Combat.JumpReserve
					local overlapX = rect.x < screen.w and rect.x + rect.w > screen.w - jump[1]
					local overlapY = rect.y < screen.h and rect.y + rect.h > screen.h - jump[2]
					expect(overlapX and overlapY).toBe(false)
					-- 12단계: 장면 점검과 같은 계산(고정 HUD·쿨다운 막대·점프 영역 회피 — HudLayout.monsterRects)과 같은 자리
					local expected = HudLayout.monsterRects(hudCtx, screen, true, scale).Attack
					expect(rect.x).toBeNear(expected.x, 1e-6)
					expect(rect.y).toBeNear(expected.y, 1e-6)
					noProblems(world)
				end
			)
		end

		t.test("PC 에서는 공격 버튼이 보이지 않고 눌러도 아무 일도 없다", function()
			local world = buildWorld()
			becomeMonster(world)
			expect(visible(world.get(GUI, "AttackButton"))).toBe(false)
			local View = world.loadClient("Ui/MonsterHudView")
			View.AttackInputBegan(world.controllers.MonsterController.getView(), touchInput(world))
			world.flush()
			expect(#attacks(world)).toBe(0)
		end)

		t.test(
			"버튼을 누르면 보내고 누르고 있으면 쿨다운마다 이어 보내며 같은 입력이 끝나면 멈춘다",
			function()
				local world = buildWorld({ touchOnly = true })
				becomeMonster(world)
				local View = world.loadClient("Ui/MonsterHudView")
				local view = world.controllers.MonsterController.getView()
				local input = touchInput(world)
				View.AttackInputBegan(view, input)
				world.flush()
				expect(#attacks(world)).toBe(1)
				View.AttackInputBegan(view, touchInput(world)) -- 다른 손가락은 무시
				world.step(COOLDOWN * 2.5)
				local count = #attacks(world)
				expect(count >= 3 and count <= 4).toBe(true)
				world.uis.InputEnded:Fire(input, false) -- 손가락이 버튼 밖에서 떼어져도 끝난다
				world.flush()
				world.step(COOLDOWN * 3)
				expect(#attacks(world)).toBe(count)
			end
		)

		t.test(
			"살아 있지 않거나 괴수가 아니면 버튼이 숨겨지고 눌러도 보내지 않는다. 채팅 중에도 보내지 않는다",
			function()
				local world = buildWorld({ touchOnly = true })
				becomeMonster(world, { alive = false })
				expect(visible(world.get(GUI, "Hud"))).toBe(false)
				local View = world.loadClient("Ui/MonsterHudView")
				local view = world.controllers.MonsterController.getView()
				View.AttackInputBegan(view, touchInput(world))
				world.flush()
				expect(#attacks(world)).toBe(0)
				world.uis.InputEnded:Fire(touchInput(world), false)
				world.setAlive(true)
				expect(visible(world.get(GUI, "Hud"))).toBe(true)
				world.input.focusTextBox(world.newInstance("TextBox"))
				local input = touchInput(world)
				View.AttackInputBegan(view, input)
				world.flush()
				expect(#attacks(world)).toBe(0)
			end
		)
	end)

	t.describe("HUD: 쿨다운 막대·물 밖 경고", function()
		t.test("공격하면 쿨다운 막대가 차오르고 줄어들다가 끝나면 사라진다", function()
			local world = buildWorld()
			becomeMonster(world)
			local bar = world.get(GUI, "CooldownBar")
			expect(visible(bar)).toBe(false)
			world.mouse1Click()
			expect(visible(bar)).toBe(true)
			local fill = world.get(GUI, "Fill")
			expect(fill.Size.XScale).toBeNear(1, 1e-6)
			world.step(COOLDOWN * 0.5)
			expect(fill.Size.XScale).toBeNear(0.5, 0.11)
			world.step(COOLDOWN * 0.6)
			expect(visible(bar)).toBe(false)
			noProblems(world)
		end)

		t.test(
			"MonsterOffWater 가 켜진 동안만 물 밖 경고가 보이고, 인간·죽은 괴수에게는 보이지 않는다",
			function()
				local world = buildWorld()
				local model = becomeMonster(world)
				local warning = world.get(WARN_GUI, "Warning")
				expect(visible(warning)).toBe(false)
				world.setMonsterAttr(model, Names.Attr.MonsterOffWater, true)
				expect(visible(warning)).toBe(true)
				expect(warning.Text).toBe(world.config.Strings.Monster.OffWaterWarning)
				world.setAlive(false)
				expect(visible(world.get(GUI, "Hud"))).toBe(false) -- 죽으면 HUD 틀째로 숨는다
				expect(visible(warning)).toBe(false) -- 경고 알약은 안전 영역 ScreenGui 라 따로 숨는다
				world.setAlive(true)
				expect(visible(world.get(GUI, "Hud"))).toBe(true)
				world.setMonsterAttr(model, Names.Attr.MonsterOffWater, false)
				expect(visible(warning)).toBe(false)
			end
		)

		t.test("쿨다운 막대·경고는 화면 안, 가운데 아래와 위쪽에 놓인다", function()
			local world = buildWorld({ screen = { 1280, 720 } })
			becomeMonster(world)
			local ui = world.config.Ui.MonsterHud
			local bar, warning = world.get(GUI, "CooldownBar"), world.get(WARN_GUI, "Warning")
			expect(bar.Position.XOffset + bar.Size.XOffset / 2).toBeNear(640, 1e-6)
			expect(bar.Position.YOffset + bar.Size.YOffset / 2).toBeNear(360 + ui.CooldownBarOffsetY, 1e-6)
			-- 경고 알약은 안전 영역 ScreenGui 라 화면 높이에서 위쪽 inset 을 뺀 화면 안에 있고 HudLayout.monsterRects 와 같은 자리다
			local expectedWarning = HudLayout.monsterRects(hudCtx, { w = 1280, h = 720 }, false, 1).Warning
			expect(warning.Position.YOffset).toBeNear(expectedWarning.y, 1e-6)
			expect(warning.Position.YOffset >= 0).toBe(true)
			expect(
				warning.Position.YOffset + warning.Size.YOffset <= 720 - HudLayout.topInset(hudCtx.Hud, false, 1) + 1e-6
			).toBe(true)
			expect(world.gui(WARN_GUI).DisplayOrder).toBe(ui.DisplayOrder)
			expect(world.gui(WARN_GUI).ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
		end)

		t.test(
			"물 밖 경고 알약은 여러 화면 크기에서 '진영 변경'·카운트다운·'괴수 선택' 버튼과 겹치지 않고 화면 안이다",
			function()
				local MonsterSelectState = t.load("shared/Logic/MonsterSelectState")
				for _, size in { { 360, 640 }, { 667, 375 }, { 844, 390 }, { 932, 430 }, { 1280, 720 } } do
					local world = buildWorld({ touchOnly = size[1] < 1000, screen = size })
					local model = becomeMonster(world)
					world.setMonsterAttr(model, Names.Attr.MonsterOffWater, true)
					local warning = world.get(WARN_GUI, "Warning")
					expect(visible(warning)).toBe(true)
					local scale = world.gui(WARN_GUI):FindFirstChild("UIScale").Scale
					local screen = { w = size[1] / scale, h = size[2] / scale }
					-- 가운데 정렬(AnchorPoint 0.5 / Position 0.5)이므로 x 는 폭으로 계산한다
					local rect = {
						x = (screen.w - warning.Size.XOffset) / 2,
						y = warning.Position.YOffset,
						w = warning.Size.XOffset,
						h = warning.Size.YOffset,
					}
					expect(warning.Position.XScale).toBeNear(0.5, 1e-9)
					expect(rect.y >= 0 and rect.y + rect.h <= screen.h + 1e-6).toBe(true)
					-- 12단계: 진영 변경 버튼은 왼쪽 아래 열, 카운트다운은 사망 중에만 보인다 → 위쪽 가운데에는 '괴수 선택' 열기 버튼 줄만 있고 경고는 그 아래로 비킨다
					-- (경고 알약은 안전 영역 좌표 — 열기 버튼도 같은 좌표계)
					local isTouch = size[1] < 1000
					local safeScreen =
						{ w = screen.w, h = screen.h - HudLayout.topInset(world.config.Hud, isTouch, scale) }
					local blocker = MonsterSelectState.openButtonRect(world.config.Ui, safeScreen)
					local overlapX = rect.x < blocker.x + blocker.w and blocker.x < rect.x + rect.w
					local overlapY = rect.y < blocker.y + blocker.h and blocker.y < rect.y + rect.h
					expect(overlapX and overlapY).toBe(false)
					noProblems(world)
				end
			end
		)

		t.test("ScreenGui 는 ResetOnSpawn=false 이고 표시 순서·PC 배율이 Config 와 같다", function()
			local world = buildWorld()
			expect(world.gui(GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(GUI).DisplayOrder).toBe(world.config.Ui.MonsterHud.DisplayOrder)
			expect(world.gui(GUI):FindFirstChild("UIScale").Scale).toBe(world.config.Platform.Pc.UiScale)
		end)
	end)

	t.describe("공격 이펙트: 서버가 확정한 MonsterAttackSeq 증가에만 반응한다", function()
		local function effects(world)
			local folder = world.workspace:FindFirstChild("MonsterFx")
			return if folder ~= nil then folder:GetChildren() else {}
		end

		t.test(
			"내가 공격 요청을 보내는 것만으로는 이펙트가 없고, 서버가 Seq 를 올리면 모두에게 한 개 생긴다",
			function()
				local world = buildWorld()
				local mine = becomeMonster(world)
				world.mouse1Click()
				expect(#effects(world)).toBe(0)
				world.setMonsterAttr(mine, SEQ, 1)
				expect(#effects(world)).toBe(1)
				local other =
					world.addMonster({ name = "Other", monsterId = BIO_SEA, position = Vector3.new(100, 30, 0) })
				world.setMonsterAttr(other, SEQ, 1)
				expect(#effects(world)).toBe(2)
				noProblems(world)
			end
		)

		t.test(
			"원판 파트: Anchored·충돌/질의/접촉 끔·크기 = 사거리 × 서식지 배율·위치 = 괴수 루트·수명 뒤 사라짐",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local other =
					world.addMonster({ name = "Other", monsterId = BIO_SEA, position = Vector3.new(100, 30, 0) })
				world.setMonsterAttr(other, SEQ, 1)
				local part = effects(world)[1]
				expect(part.Anchored).toBe(true)
				expect(part.CanCollide).toBe(false)
				expect(part.CanQuery).toBe(false)
				expect(part.CanTouch).toBe(false)
				local cfg = world.config
				local radius = cfg.Monster.Melee.Range * cfg.Monster.Habitat.Sea.AttackRange
				expect(part.Size.Y).toBeNear(radius * 2, 1e-6)
				expect(part.Size.Z).toBeNear(radius * 2, 1e-6)
				expect(part.Size.X).toBeNear(cfg.Ui.MonsterHud.AttackFxThickness, 1e-6)
				expect(part.Transparency).toBe(cfg.Ui.MonsterHud.AttackFxTransparency)
				near(part.CFrame.Position, 100, 30, 0)
				world.step(cfg.Ui.MonsterHud.AttackFxLifetime + 0.2)
				expect(#effects(world)).toBe(0)
				expect(world.isDestroyed(part)).toBe(true)
			end
		)

		t.test(
			"처음 보는 괴수의 기존 Seq 는 그리지 않고, 같거나 줄어든 값에도 그리지 않는다",
			function()
				local world = buildWorld()
				becomeMonster(world)
				local other =
					world.addMonster({ name = "Other", position = Vector3.new(100, 30, 0), attrs = { [SEQ] = 5 } })
				expect(#effects(world)).toBe(0)
				world.setMonsterAttr(other, SEQ, 5)
				world.setMonsterAttr(other, SEQ, 3)
				expect(#effects(world)).toBe(0)
				world.setMonsterAttr(other, SEQ, 4) -- 3 보다는 늘었다(최근 값 기준)
				expect(#effects(world)).toBe(1)
			end
		)

		t.test(
			"너무 먼 괴수(AttackFxMaxDistance 밖)는 생략하고, 동시에 AttackFxMaxLive 개까지만 남긴다",
			function()
				local world = buildWorld({
					config = function(cfg)
						cfg.Ui.MonsterHud.AttackFxMaxLive = 3
					end,
				})
				becomeMonster(world)
				local far = world.addMonster({
					name = "Far",
					position = Vector3.new(world.config.Ui.MonsterHud.AttackFxMaxDistance + 500, 30, 0),
				})
				world.setMonsterAttr(far, SEQ, 1)
				expect(#effects(world)).toBe(0)
				local near_ = world.addMonster({ name = "Near", position = Vector3.new(100, 30, 0) })
				local first
				for seq = 1, 5 do
					world.setMonsterAttr(near_, SEQ, seq)
					first = first or effects(world)[1]
				end
				expect(#effects(world)).toBe(3)
				expect(world.isDestroyed(first)).toBe(true) -- 가장 오래된 것부터 지운다
			end
		)

		t.test("괴수 몸이 사라지면 더 이상 추적하지 않는다(오류 없음)", function()
			local world = buildWorld()
			becomeMonster(world)
			local other = world.addMonster({ name = "Other", position = Vector3.new(100, 30, 0) })
			world.removeMonster(other)
			world.step(1)
			expect(#effects(world)).toBe(0)
			noProblems(world)
		end)
	end)

	t.describe("카메라: 몸 크기에 맞춰 줌을 정하고 괴수가 아니게 되면 되돌린다", function()
		t.test(
			"괴수 몸이 되면 MonsterStats.cameraDistances 대로 설정하고(최대 ≥ 최소를 항상 지킨다) 몸이 사라지면 원래 값",
			function()
				local world = buildWorld()
				expect(world.zoomLog).toEqual({})
				local model = becomeMonster(world, { monsterId = BIO_SEA })
				local expected = MonsterStats.cameraDistances(world.config.Monster, model:GetExtentsSize().Y)
				expect(world.player.CameraMaxZoomDistance).toBeNear(expected.Max, 1e-6)
				expect(world.player.CameraMinZoomDistance).toBeNear(expected.Min, 1e-6)
				world.removeMonster(model)
				expect(world.player.CameraMaxZoomDistance).toBe(128)
				expect(world.player.CameraMinZoomDistance).toBe(0.5)
				-- 설정·복원 중 어느 순간에도 최대 < 최소 가 되지 않았다
				local maxZoom, minZoom = 128, 0.5
				for _, entry in world.zoomLog do
					if entry.Name == "CameraMaxZoomDistance" then
						maxZoom = entry.Value
					else
						minZoom = entry.Value
					end
					expect(minZoom <= maxZoom).toBe(true)
				end
				noProblems(world)
			end
		)

		t.test(
			"인간 캐릭터에게는 줌을 건드리지 않는다. 다른 괴수로 바뀌면 그 몸에 맞춘다",
			function()
				local world = buildWorld()
				world.setAttr(Names.Attr.Faction, "Military")
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				expect(world.zoomLog).toEqual({})
				local first = world.addLocalMonster({ monsterId = BIO_LAND })
				local second = world.addLocalMonster({ monsterId = BIO_SEA, position = Vector3.new(0, 60, 0) })
				world.removeMonster(first)
				local expected = MonsterStats.cameraDistances(world.config.Monster, second:GetExtentsSize().Y)
				expect(world.player.CameraMaxZoomDistance).toBeNear(expected.Max, 1e-6)
			end
		)

		t.test("플레이어가 나갈 때도 원래 값으로 되돌린다", function()
			local world = buildWorld()
			becomeMonster(world)
			expect(world.player.CameraMaxZoomDistance ~= 128).toBe(true)
			world.player:Destroy()
			world.flush()
			expect(world.player.CameraMaxZoomDistance).toBe(128)
			expect(world.player.CameraMinZoomDistance).toBe(0.5)
		end)
	end)

	t.describe("전투 HUD 는 괴수에게 숨겨지고 인간에게는 그대로다(CombatController)", function()
		local STATE_NAME = Names.Remote.CombatState
		local function combatWorld()
			local world = buildWorld({
				controllers = { "CombatController", "MonsterController" },
				beforeBoot = function(w)
					w.server[Names.Remote.CombatGetState] = function()
						return nil
					end
				end,
			})
			world.fire(STATE_NAME, {
				Seq = 1,
				LastFireSeq = 0,
				Equipped = 1,
				Slots = { { WeaponId = "Wpn_Rifle_T1", Source = "Default", Mag = 30, Reserve = 120 } },
				ServerTime = world.serverTime(),
			})
			world.step(0.5)
			return world
		end

		t.test(
			"인간 진영: 전투 HUD 가 보이고 클릭은 총을 쏘지 괴수 공격을 보내지 않는다",
			function()
				local world = combatWorld()
				world.setAttr(Names.Attr.Faction, "Military")
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				world.setAlive(true)
				world.step(0.1) -- 전투 HUD 는 다음 Heartbeat 에서 다시 그린다
				expect(visible(world.get("Combat", "Hud"))).toBe(true)
				world.mouse1Click()
				expect(#world.firedServer(Names.Remote.CombatFire)).toBe(1)
				expect(#attacks(world)).toBe(0)
			end
		)

		t.test(
			"괴수 진영: 전투 HUD 가 숨겨지고 클릭은 괴수 공격만 보낸다. 진영을 바꾸면 되돌아온다",
			function()
				local world = combatWorld()
				world.setAttr(Names.Attr.Faction, "Military")
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				world.setAlive(true)
				world.setAttr(Names.Attr.Faction, "Monster")
				world.addLocalMonster({
					monsterId = BIO_LAND,
					attrs = { [Names.Attr.MonsterAttackCooldown] = COOLDOWN },
				})
				world.step(0.1)
				expect(visible(world.get("Combat", "Hud"))).toBe(false)
				world.mouse1Click()
				expect(#world.firedServer(Names.Remote.CombatFire)).toBe(0)
				expect(#attacks(world)).toBe(1)
				world.setAttr(Names.Attr.Faction, "Military")
				world.step(0.1)
				expect(visible(world.get("Combat", "Hud"))).toBe(true)
				noProblems(world)
			end
		)
	end)

	t.describe("Heartbeat 연결·정리", function()
		t.test("연결은 살아 있는 내 괴수 몸이 있는 동안만 하나다", function()
			local world = buildWorld()
			expect(world.heartbeatCount()).toBe(0)
			world.setAttr(Names.Attr.Faction, "Military")
			world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
			world.setAlive(true)
			expect(world.heartbeatCount()).toBe(0)
			local model = becomeMonster(world)
			expect(world.heartbeatCount()).toBe(1)
			world.mouse1Click()
			world.step(COOLDOWN * 2)
			expect(world.heartbeatCount()).toBe(1)
			world.setAlive(false)
			expect(world.heartbeatCount()).toBe(0)
			world.setAlive(true)
			expect(world.heartbeatCount()).toBe(1)
			world.removeMonster(model)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test(
			"플레이어가 나가면 화면·이펙트 폴더·연결이 모두 정리되고 이후 입력은 오류 없이 무시된다",
			function()
				local world = buildWorld()
				local mine = becomeMonster(world)
				world.setMonsterAttr(mine, SEQ, 1)
				expect(world.workspace:FindFirstChild("MonsterFx") ~= nil).toBe(true)
				world.player:Destroy()
				world.flush()
				expect(world.heartbeatCount()).toBe(0)
				expect(world.workspace:FindFirstChild("MonsterFx")).toBeNil()
				world.mouse1Click()
				world.setMonsterAttr(mine, SEQ, 2)
				world.step(1)
				noProblems(world)
			end
		)

		t.test("PlayerGui 가 늦게 생겨도 Start 가 기다려서 HUD 를 만든다", function()
			local world = ClientWorld.new({ controllers = { "MonsterController" }, monster = true, noPlayerGui = true })
			world.init()
			expect(world.gui(GUI)).toBeNil()
			world.start()
			world.playerGui.Parent = world.player
			world.step(0.5)
			expect(world.gui(GUI) ~= nil).toBe(true)
			noProblems(world)
		end)
	end)
end
