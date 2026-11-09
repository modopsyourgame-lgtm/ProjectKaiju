--!nonstrict
-- 4단계 combat-client 변이 시험(계약 §9): CombatController 의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   서버 스냅샷 정정 삭제(미확인 발사 수를 LastFireSeq 로 정정하지 않음 / 낡은 스냅샷 거르기 삭제) · 예측 삭제 ·
--   살아 있지 않을 때 입력 허용 · 채팅 중 발사 허용 · 처리된 입력(gameProcessed) 허용.
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다.
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View·Fx require 두 줄만 모듈 경로 표로 바꿔 끼운다.)
-- 각 검사(check)는 컨트롤러가 든 세계를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")

	local FILE = "src/client/Controllers/CombatController.luau"
	local STATE, FIRE = Names.Remote.CombatState, Names.Remote.CombatFire
	local RIFLE = "Wpn_Rifle_T1"

	-- runSource 가 형제 모듈을 찾을 수 있게 View·Fx require 경로를 모듈 경로 표로 바꾼다(변이와 무관한 시험 장치)
	local SIBLINGS = {
		{
			'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("CombatHudView")',
			'{ __path = "Client/Ui/CombatHudView" }',
		},
		{ 'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("CombatFx")', '{ __path = "Client/Ui/CombatFx" }' },
	}

	-- find 가 nil 이면 원본. 컨트롤러가 든 세계(내 캐릭터·카메라·벽·서버 GetState nil)를 돌려준다.
	local function build(find, replace)
		local source = fs.readFile(FILE)
		if find ~= nil then
			source = Mutate.source(source, find, replace)
		end
		for _, pair in SIBLINGS do
			source = Mutate.source(source, pair[1], pair[2])
		end
		local world = ClientWorld.new({ controllers = {}, screen = { 1280, 720 } })
		world.player.UserId = 1
		world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.addPart(Vector3.new(0, 10, -50), Vector3.new(40, 40, 1), "Wall")
		world.server[Names.Remote.CombatGetState] = function()
			return nil
		end
		local controller = world.runSource(source)
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
		world.setAlive(true)
		return world
	end

	local function snapshot(world, o)
		return {
			Seq = o.Seq,
			LastFireSeq = o.LastFireSeq or 0,
			Equipped = 1,
			Slots = { { WeaponId = RIFLE, Source = "Default", Mag = o.Mag, Reserve = o.Reserve or 120 } },
			ServerTime = world.serverTime(),
		}
	end

	-- 스냅샷을 보내고 장착 대기가 지나게 흘린다
	local function ready(world, o)
		world.fire(STATE, snapshot(world, o))
		world.step(0.5)
	end

	local function ammo(world)
		return world.get("Combat", "Count").Text
	end

	local function fireCount(world)
		return #world.firedServer(FIRE)
	end

	local function tap(world, name, gameProcessed)
		world.input.press(name, gameProcessed)
		world.input.release(name, gameProcessed)
	end

	local function threeShots(world)
		for _ = 1, 3 do
			tap(world, "MouseButton1")
			world.step(0.15)
		end
	end

	local CHECK_PREDICT = "발사하면 서버 확인 전에도 탄창이 줄어 보인다(예측)"
	local CHECK_CORRECT = "서버가 거절한 발사는 LastFireSeq 로 정정되어 서버 탄창으로 돌아간다"
	local CHECK_STALE = "Seq 가 같거나 작은 낡은 스냅샷은 버린다"
	local CHECK_DEAD = "살아 있지 않을 때는 입력을 받지 않는다(살아 있을 때는 받는다)"
	local CHECK_CHAT = "채팅 입력 중에는 발사하지 않는다(아닐 때는 쏜다)"
	local CHECK_PROCESSED = "다른 UI 가 처리한 입력(gameProcessed)으로는 발사하지 않는다"

	local checks = {
		{
			CHECK_PREDICT,
			function(build_)
				local world = build_()
				ready(world, { Seq = 1, Mag = 30 })
				threeShots(world)
				world.step(0.1)
				return fireCount(world) == 3 and ammo(world) == "27 / 120"
			end,
		},
		{
			CHECK_CORRECT,
			function(build_)
				local world = build_()
				ready(world, { Seq = 1, Mag = 30 })
				threeShots(world)
				-- 서버는 세 발의 번호를 모두 소비하고 거절했다(탄창 그대로)
				world.fire(STATE, snapshot(world, { Seq = 2, LastFireSeq = 3, Mag = 30 }))
				world.step(0.1)
				if ammo(world) ~= "30 / 120" then
					return false
				end
				-- 서버가 두 발만 처리한 뒤의 스냅샷: 29 - 미확인 1
				world.fire(STATE, snapshot(world, { Seq = 3, LastFireSeq = 2, Mag = 28 }))
				world.step(0.1)
				return ammo(world) == "27 / 120"
			end,
		},
		{
			CHECK_STALE,
			function(build_)
				local world = build_()
				ready(world, { Seq = 5, Mag = 20, Reserve = 100 })
				world.fire(STATE, snapshot(world, { Seq = 4, Mag = 2, Reserve = 2 }))
				world.fire(STATE, snapshot(world, { Seq = 5, Mag = 1, Reserve = 1 }))
				world.step(0.1)
				return ammo(world) == "20 / 100"
			end,
		},
		{
			CHECK_DEAD,
			function(build_)
				local world = build_()
				ready(world, { Seq = 1, Mag = 30 })
				tap(world, "MouseButton1")
				if fireCount(world) ~= 1 then
					return false
				end
				world.step(0.2)
				world.setAttr(Names.Attr.SpawnPhase, "Dead")
				tap(world, "MouseButton1")
				tap(world, "R")
				return fireCount(world) == 1 and #world.firedServer(Names.Remote.CombatReload) == 0
			end,
		},
		{
			CHECK_CHAT,
			function(build_)
				local world = build_()
				ready(world, { Seq = 1, Mag = 30 })
				world.input.focusTextBox(world.newInstance("TextBox"))
				tap(world, "MouseButton1")
				world.step(0.3)
				if fireCount(world) ~= 0 then
					return false
				end
				world.input.focusTextBox(nil)
				tap(world, "MouseButton1")
				return fireCount(world) == 1
			end,
		},
		{
			CHECK_PROCESSED,
			function(build_)
				local world = build_()
				ready(world, { Seq = 1, Mag = 30 })
				tap(world, "MouseButton1", true)
				world.step(0.3)
				if fireCount(world) ~= 0 then
					return false
				end
				tap(world, "MouseButton1")
				return fireCount(world) == 1
			end,
		},
	}

	-- 검사 묶음을 세계 만들기 함수에 적용해 실패한 검사 이름 목록을 돌려준다(오류도 실패)
	local function failedChecks(find, replace)
		local failed = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function()
				return build(find, replace)
			end)
			if not ok or result ~= true then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	local function expectCaught(find, replace, expectedName)
		local failed = failedChecks(find, replace)
		expect(#failed).toBeGreaterThan(0)
		expect(table.find(failed, expectedName) ~= nil).toBe(true)
	end

	t.describe("변이 시험(클라이언트): 원본은 모든 검사를 통과한다", function()
		t.test("원본 컨트롤러는 검사 여섯 개를 모두 통과", function()
			expect(failedChecks(nil, nil)).toEqual({})
		end)
	end)

	t.describe("변이 시험(클라이언트): 핵심 줄을 망가뜨리면 잡힌다", function()
		t.test("서버 스냅샷 정정 삭제: 미확인 발사 수를 LastFireSeq 로 줄이지 않는다", function()
			expectCaught("return math.max(0, s.fireSeq - snapshot.LastFireSeq)", "return s.fireSeq", CHECK_CORRECT)
		end)

		t.test("예측 삭제: 미확인 발사를 탄창에서 빼지 않는다", function()
			expectCaught("return math.max(0, s.fireSeq - snapshot.LastFireSeq)", "return 0", CHECK_PREDICT)
		end)

		t.test("낡은 스냅샷 거르기 삭제: Seq 비교를 없앤다", function()
			expectCaught("if snap.Seq <= s.snapshotSeq then", "if snap.Seq < -1 then", CHECK_STALE)
		end)

		t.test("살아 있지 않을 때 입력 허용", function()
			expectCaught(
				"return not s.destroyed and s.alive and not gameProcessed and not textBoxFocused()",
				"return not s.destroyed and not gameProcessed and not textBoxFocused()",
				CHECK_DEAD
			)
		end)

		t.test("채팅 중 발사 허용", function()
			expectCaught(
				"return not s.destroyed and s.alive and not gameProcessed and not textBoxFocused()",
				"return not s.destroyed and s.alive and not gameProcessed",
				CHECK_CHAT
			)
		end)

		t.test("처리된 입력(gameProcessed) 허용", function()
			expectCaught(
				"return not s.destroyed and s.alive and not gameProcessed and not textBoxFocused()",
				"return not s.destroyed and s.alive and not textBoxFocused()",
				CHECK_PROCESSED
			)
		end)
	end)
end
