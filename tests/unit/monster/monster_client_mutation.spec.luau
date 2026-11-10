--!nonstrict
-- 5a단계 monster-client 변이 시험(계약 §9.2): 컨트롤러의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   괴수 아닐 때 공격 허용 · 살아 있지 않을 때 누른 입력이 나중에 이어짐 · 채팅 중 공격 허용 · 처리된 입력(gameProcessed) 허용 · 쿨다운 무시 ·
--   이펙트가 Seq 감소·기존 값에도 반응 · 카메라 줌 복원 삭제 · 낡은 Seq(Monster.State) 채택 · 전투 HUD 숨김 삭제(진영 변경 구독 삭제 포함).
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다.
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 한 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local TableUtil = t.load("shared/Util/TableUtil")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local MONSTER_FILE = "src/client/Controllers/MonsterController.luau"
	local SELECT_FILE = "src/client/Controllers/MonsterSelectController.luau"
	local COMBAT_FILE = "src/client/Controllers/CombatController.luau"
	local ATTACK, SEQ = Names.Remote.MonsterAttack, Names.Attr.MonsterAttackSeq
	local STATE, GET_STATE = Names.Remote.MonsterState, Names.Remote.MonsterGetState
	local COOLDOWN = 0.5
	local BIO_LAND, BIO_SEA = Names.Item.Bio_Land_T1, Names.Item.Bio_Sea_T1

	-- runSource 가 형제 모듈을 찾을 수 있게 View require 경로를 모듈 경로 표로 바꾼다(변이와 무관한 시험 장치)
	local function siblings(...)
		local list = {}
		for _, name in { ... } do
			table.insert(list, {
				string.format('script.Parent.Parent:WaitForChild("Ui"):WaitForChild("%s")', name),
				string.format('{ __path = "Client/Ui/%s" }', name),
			})
		end
		return list
	end

	-- finds = { { 찾을 문자열, 바꿀 문자열 }, ... } (nil 이면 원본). 컨트롤러 모듈을 돌려준다.
	local function loadSource(world, file, finds, siblingNames)
		local source = fs.readFile(file)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, pair in siblings(table.unpack(siblingNames)) do
			source = Mutate.source(source, pair[1], pair[2])
		end
		return world.runSource(source)
	end

	local function start(world, controller)
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
	end

	local function baseWorld(extra)
		local o = { controllers = {}, monster = true, screen = { 1280, 720 } }
		for key, value in extra or {} do
			o[key] = value
		end
		local world = ClientWorld.new(o)
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		return world
	end

	----------------------------------------------------------------------
	-- MonsterController(공격 입력·이펙트·카메라)
	----------------------------------------------------------------------
	local function buildMonster(finds)
		local world = baseWorld()
		local controller = loadSource(world, MONSTER_FILE, finds, { "MonsterHudView" })
		start(world, controller)
		return world
	end

	local function becomeMonster(world, alive)
		world.setAttr(Names.Attr.Faction, "Monster")
		local model =
			world.addLocalMonster({ monsterId = BIO_LAND, attrs = { [Names.Attr.MonsterAttackCooldown] = COOLDOWN } })
		if alive ~= false then
			world.setAlive(true)
		end
		return model
	end

	local function attacks(world)
		return #world.firedServer(ATTACK)
	end

	local CHECK_NOT_MONSTER = "괴수가 아니면 공격을 보내지 않는다(괴수일 때는 보낸다)"
	local CHECK_HELD_DEAD =
		"살아 있지 않은 동안 누른 입력이 나중에 살아났을 때 몰래 이어지지 않는다"
	local CHECK_CHAT = "채팅 입력 중에는 공격하지 않는다(아닐 때는 한다)"
	local CHECK_PROCESSED = "다른 UI 가 처리한 입력(gameProcessed)으로는 공격하지 않는다"
	local CHECK_COOLDOWN = "쿨다운 안에는 다시 보내지 않는다(끝나면 보낸다)"
	local CHECK_FX_SEQ =
		"이펙트는 서버가 올린 MonsterAttackSeq 에만 반응한다(기존 값·줄어든 값에는 그리지 않는다)"
	local CHECK_ZOOM = "괴수가 아니게 되면 카메라 줌을 원래 값으로 되돌린다"

	local monsterChecks = {
		{
			CHECK_NOT_MONSTER,
			function(build)
				local world = build()
				world.setAttr(Names.Attr.Faction, "Military")
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				world.setAlive(true)
				world.mouse1Click()
				if attacks(world) ~= 0 then
					return false
				end
				becomeMonster(world)
				world.mouse1Click()
				return attacks(world) == 1
			end,
		},
		{
			CHECK_HELD_DEAD,
			function(build)
				local world = build()
				becomeMonster(world, false)
				world.mouse1Down()
				world.setAlive(true)
				world.step(COOLDOWN * 2)
				if attacks(world) ~= 0 then
					return false
				end
				world.mouse1Up()
				world.mouse1Click()
				return attacks(world) == 1
			end,
		},
		{
			CHECK_CHAT,
			function(build)
				local world = build()
				becomeMonster(world)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.mouse1Click()
				if attacks(world) ~= 0 then
					return false
				end
				world.input.focusTextBox(nil)
				world.mouse1Click()
				return attacks(world) == 1
			end,
		},
		{
			CHECK_PROCESSED,
			function(build)
				local world = build()
				becomeMonster(world)
				world.mouse1Click(true)
				if attacks(world) ~= 0 then
					return false
				end
				world.mouse1Click()
				return attacks(world) == 1
			end,
		},
		{
			CHECK_COOLDOWN,
			function(build)
				local world = build()
				becomeMonster(world)
				world.mouse1Click()
				world.step(COOLDOWN * 0.4)
				world.mouse1Click()
				if attacks(world) ~= 1 then
					return false
				end
				world.step(COOLDOWN * 0.8)
				world.mouse1Click()
				return attacks(world) == 2
			end,
		},
		{
			CHECK_FX_SEQ,
			function(build)
				local world = build()
				becomeMonster(world)
				local other =
					world.addMonster({ name = "Other", position = Vector3.new(100, 30, 0), attrs = { [SEQ] = 5 } })
				local function count()
					local folder = world.workspace:FindFirstChild("MonsterFx")
					return if folder ~= nil then #folder:GetChildren() else 0
				end
				if count() ~= 0 then
					return false
				end
				world.setMonsterAttr(other, SEQ, 3) -- 줄어듦
				if count() ~= 0 then
					return false
				end
				world.setMonsterAttr(other, SEQ, 4) -- 늘어남
				return count() == 1
			end,
		},
		{
			CHECK_ZOOM,
			function(build)
				local world = build()
				local model = becomeMonster(world)
				if world.player.CameraMaxZoomDistance == 128 then
					return false
				end
				world.removeMonster(model)
				return world.player.CameraMaxZoomDistance == 128 and world.player.CameraMinZoomDistance == 0.5
			end,
		},
	}

	local CAN_ACT = "and not textBoxFocused() and computeViewModel(s, serverNow()).Visible"
	local TRY_ATTACK = "if not computeViewModel(s, now).AttackEnabled then"

	local function failed(checks, build, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function()
				return build(finds)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local function expectCaught(checks, build, finds, name)
		local list = failed(checks, build, finds)
		expect(#list).toBeGreaterThan(0)
		expect(table.find(list, name) ~= nil).toBe(true)
	end

	t.describe("변이 시험(괴수 공격 클라이언트): 원본은 모든 검사를 통과한다", function()
		t.test("원본 MonsterController 는 검사 일곱 개를 모두 통과", function()
			expect(failed(monsterChecks, buildMonster, nil)).toEqual({})
		end)
	end)

	t.describe("변이 시험(괴수 공격 클라이언트): 핵심 줄을 망가뜨리면 잡힌다", function()
		t.test(
			"괴수 아닐 때 공격 허용: 입력 검사와 전송 직전 검사에서 괴수 여부를 모두 없앤다",
			function()
				expectCaught(monsterChecks, buildMonster, {
					{ CAN_ACT, "and not textBoxFocused()" },
					{ TRY_ATTACK, "if computeViewModel(s, now).CooldownVisible then" },
				}, CHECK_NOT_MONSTER)
			end
		)

		t.test(
			"입력 검사에서 살아 있는 괴수 여부를 없애면 누른 채 살아났을 때 공격이 몰래 이어진다",
			function()
				expectCaught(monsterChecks, buildMonster, { { CAN_ACT, "and not textBoxFocused()" } }, CHECK_HELD_DEAD)
			end
		)

		t.test("채팅 중 공격 허용", function()
			expectCaught(monsterChecks, buildMonster, {
				{ CAN_ACT, "and computeViewModel(s, serverNow()).Visible" },
			}, CHECK_CHAT)
		end)

		t.test("처리된 입력(gameProcessed) 허용", function()
			expectCaught(monsterChecks, buildMonster, {
				{ "return not s.destroyed and not gameProcessed and", "return not s.destroyed and" },
			}, CHECK_PROCESSED)
		end)

		t.test("쿨다운 무시: 전송 직전 검사를 없앤다", function()
			expectCaught(monsterChecks, buildMonster, { { TRY_ATTACK, "if false then" } }, CHECK_COOLDOWN)
		end)

		t.test("이펙트가 Seq 가 달라지기만 하면(줄어도) 그린다", function()
			expectCaught(
				monsterChecks,
				buildMonster,
				{ { "local increased = seq > entry.Seq", "local increased = seq ~= entry.Seq" } },
				CHECK_FX_SEQ
			)
		end)

		t.test(
			"이미 일어난 공격(기존 Seq)을 처음 볼 때 기준으로 삼지 않으면 그려 버린다",
			function()
				expectCaught(monsterChecks, buildMonster, {
					{
						"Seq = if Validate.finite(initial) then initial :: number else 0",
						"Seq = 0",
					},
				}, CHECK_FX_SEQ)
			end
		)

		t.test("카메라 줌 복원 삭제", function()
			expectCaught(
				monsterChecks,
				buildMonster,
				{ { "if body == nil then\n\t\trestoreZoom(s)", "if body == nil then\n\t\tlocal _ = s" } },
				CHECK_ZOOM
			)
		end)
	end)

	----------------------------------------------------------------------
	-- MonsterSelectController(낡은 Seq)
	----------------------------------------------------------------------
	local function buildSelect(finds)
		local world = baseWorld({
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
		world.server[GET_STATE] = function()
			return nil
		end
		local controller = loadSource(world, SELECT_FILE, finds, { "MonsterSelectView" })
		start(world, controller)
		world.setAttr(Names.Attr.Faction, "Monster")
		return world
	end

	local function snap(world, seq, selected)
		return { Seq = seq, Selected = selected, PickEndsAt = 0, ServerTime = world.serverTime() }
	end

	local CHECK_STALE = "Seq 가 같거나 작은 낡은 선택 상태는 버린다(큰 것만 채택한다)"
	local selectChecks = {
		{
			CHECK_STALE,
			function(build)
				local world = build()
				world.fire(STATE, snap(world, 5, BIO_SEA))
				world.click(world.get("MonsterSelectOpen", "OpenButton"))
				world.fire(STATE, snap(world, 4, BIO_LAND))
				world.fire(STATE, snap(world, 5, BIO_LAND))
				local status = world.get("MonsterSelect", "Card_" .. BIO_SEA):FindFirstChild("Status").Text
				if status ~= world.config.Strings.Monster.CurrentMarker then
					return false
				end
				world.fire(STATE, snap(world, 6, BIO_LAND))
				return world.get("MonsterSelect", "Card_" .. BIO_LAND):FindFirstChild("Status").Text
					== world.config.Strings.Monster.CurrentMarker
			end,
		},
	}

	t.describe("변이 시험(괴수 선택 클라이언트)", function()
		t.test("원본은 검사를 통과한다", function()
			expect(failed(selectChecks, buildSelect, nil)).toEqual({})
		end)

		t.test("낡은 Seq 채택: 비교를 없앤다", function()
			expectCaught(
				selectChecks,
				buildSelect,
				{ { "snapshot.Seq <= s.snapshot.Seq", "snapshot.Seq < -1" } },
				CHECK_STALE
			)
		end)
	end)

	----------------------------------------------------------------------
	-- CombatController(전투 HUD 가 괴수에게 숨겨진다)
	----------------------------------------------------------------------
	local function buildCombat(finds)
		local world = baseWorld()
		world.server[Names.Remote.CombatGetState] = function()
			return nil
		end
		local controller = loadSource(world, COMBAT_FILE, finds, { "CombatHudView", "CombatFx" })
		start(world, controller)
		world.fire(Names.Remote.CombatState, {
			Seq = 1,
			LastFireSeq = 0,
			Equipped = 1,
			Slots = { { WeaponId = "Wpn_Rifle_T1", Source = "Default", Mag = 30, Reserve = 120 } },
			ServerTime = world.serverTime(),
		})
		world.step(0.5)
		return world
	end

	local CHECK_HIDE = "전투 HUD 는 괴수에게 숨겨지고(진영이 바뀌는 즉시) 인간에게는 보인다"
	local combatChecks = {
		{
			CHECK_HIDE,
			function(build)
				local world = build()
				world.setAttr(Names.Attr.Faction, "Military")
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				world.setAlive(true)
				world.step(0.1)
				if world.get("Combat", "Hud").Visible ~= true then
					return false
				end
				world.setAttr(Names.Attr.Faction, "Monster") -- 스폰 단계는 그대로, 진영만 바뀐다
				world.step(0.1)
				if world.get("Combat", "Hud").Visible ~= false then
					return false
				end
				world.setAttr(Names.Attr.Faction, "Military")
				world.step(0.1)
				return world.get("Combat", "Hud").Visible == true
			end,
		},
	}

	t.describe("변이 시험(전투 HUD 숨김)", function()
		t.test("원본은 검사를 통과한다", function()
			expect(failed(combatChecks, buildCombat, nil)).toEqual({})
		end)

		t.test("전투 HUD 숨김 삭제: 괴수 판정을 무시한다", function()
			expectCaught(
				combatChecks,
				buildCombat,
				{ { "MonsterHudState.shouldHideCombatHud(", "(function(...)\n\t\treturn false\n\tend)(" } },
				CHECK_HIDE
			)
		end)

		t.test("Faction Attribute 구독 삭제: 스폰 단계 변경 때만 다시 계산한다", function()
			expectCaught(
				combatChecks,
				buildCombat,
				{ { "{ Names.Attr.SpawnPhase, Names.Attr.Faction }", "{ Names.Attr.SpawnPhase }" } },
				CHECK_HIDE
			)
		end)
	end)
end
