--!nonstrict
-- 4단계 전투 클라이언트(Controllers/CombatController + Ui/CombatHudView + Ui/CombatFx) 시뮬레이션 스펙.
-- 진짜 컨트롤러·View·순수 규칙(WeaponRules·Ballistics·CombatUiState)을 ClientWorld 의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계).
-- 확인하는 것: 조준(화면 가운데 레이 → 단위 방향, 서버로는 4개 인자뿐), PC 입력(마우스 연사·R·숫자 키·휠)·모바일 버튼, 채팅 중·살아 있지 않을 때 무시,
--   예측 탄약과 서버 스냅샷 정정(LastFireSeq), 장착 대기·재장전 예측, 히트 마커, 로컬/타인 Fx, 시각 반동, ResetOnSpawn=false·모바일 배율·배치, Heartbeat 연결·정리.
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침), 실제 터치·카메라 스크립트와의 상호작용, 네트워크 지연 → PROGRESS.md 의 사용자 직접 확인 목록.
-- 계약: docs/stages/stage-4.md §3.9·§6
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Ui = t.load("shared/Config/Ui")
	local Combat = t.load("shared/Config/Combat")

	local FIRE, RELOAD, EQUIP, GET_STATE =
		Names.Remote.CombatFire, Names.Remote.CombatReload, Names.Remote.CombatEquip, Names.Remote.CombatGetState
	local STATE = Names.Remote.CombatState
	local RIFLE, PISTOL, SMG = "Wpn_Rifle_T1", "Wpn_Pistol_T1", "Wpn_Smg_T1"
	local TICK = 0.01 -- 연사 시험의 걸음(초)

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	-- 전투 컨트롤러가 든 세계: 내 캐릭터(0,5,0), 카메라(0,10,0)에서 -Z 를 봄, 서버 GetState 기본은 nil(준비 전)
	local function newWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "CombatController" },
			screen = opts.screen or { 1280, 720 },
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = opts.config,
		})
		world.player.UserId = 1
		world.addLocalCharacter({ position = Vector3.new(0, 5, 0), rig = opts.rig })
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.server[GET_STATE] = opts.getState or function()
			return nil
		end
		world.boot()
		if opts.alive ~= false then
			world.setAlive(true)
		end
		return world
	end

	local function slotInfo(id, mag, reserve, endsAt)
		return { WeaponId = id, Source = "Default", Mag = mag or 30, Reserve = reserve or 120, ReloadEndsAt = endsAt }
	end

	-- 서버 스냅샷(Combat.State)
	local function snapshot(world, o)
		o = o or {}
		return {
			Seq = o.Seq or 1,
			LastFireSeq = o.LastFireSeq or 0,
			Equipped = if o.Equipped == false then nil else o.Equipped or 1,
			Slots = o.Slots or { slotInfo(RIFLE) },
			ServerTime = o.ServerTime or world.serverTime(),
		}
	end

	-- 스냅샷을 보내고 장착 대기(0.45초)가 지나도록 흘린다
	local function ready(world, o)
		world.fire(STATE, snapshot(world, o))
		world.step(0.5)
	end

	local function wall(world, z)
		return world.addPart(Vector3.new(0, 10, z or -50), Vector3.new(40, 40, 1), "Wall")
	end

	local function fired(world, name)
		return world.firedServer(name or FIRE)
	end

	local function ammoText(world)
		return world.get("Combat", "Count").Text
	end

	local function tap(world, button)
		world.input.press(button)
		world.input.release(button)
	end

	local function sameColor(color, rgb)
		return color.R == rgb[1] and color.G == rgb[2] and color.B == rgb[3]
	end

	t.test(
		"PC 마우스가 화면 중앙에서 벗어나면 조준선과 발사 방향이 함께 따라간다",
		function()
			local world = newWorld()
			ready(world)
			local cross = world.get("Combat", "Crosshair")
			local baseline = cross.Position.XOffset
			world.input.mousePosition = MapWorld.Vector2.new(900, 360)
			world.step(TICK)
			expect(cross.Position.XOffset > baseline).toBe(true)
			world.input.press("MouseButton1")
			expect(fired(world)[1].args[2].X > 0.2).toBe(true)
		end
	)

	t.describe("조준: 화면 가운데 카메라 레이 → 총구에서 목표로 가는 단위 방향", function()
		t.test(
			"서버로는 (슬롯, 방향, 시각, 발사 번호) 4개뿐 — 원점·피해량·대상은 보내지 않는다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				world.input.press("MouseButton1")
				local calls = fired(world)
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(4)
				local slot, direction, clientTime, seq = table.unpack(calls[1].args, 1, 4)
				expect(slot).toBe(1)
				expect(seq).toBe(1)
				expect(clientTime).toBeNear(world.serverTime(), 1e-6)
				expect(direction.Magnitude).toBeNear(1, 1e-9)
			end
		)

		t.test("방향 = 눈(Head) + 총구 오프셋에서 레이가 맞은 점으로 가는 단위 벡터", function()
			local world = newWorld()
			wall(world, -50) -- 앞면 z = -49.5
			ready(world)
			world.input.press("MouseButton1")
			local direction = fired(world)[1].args[2]
			-- 눈 (0, 6.6, 0), 북쪽을 볼 때 오른쪽 +X: 총구 = 눈 + (0.4, -0.3, 1.0 앞) = (0.4, 6.3, -1.0), 목표 (0, 10, -49.5)
			local expected = (Vector3.new(0, 10, -49.5) - Vector3.new(0.4, 6.3, -1.0)).Unit
			near(direction, expected.X, expected.Y, expected.Z, 1e-6)
		end)

		t.test(
			"레이는 화면 가운데·자기 캐릭터 제외·AimMaxDistance·IgnoreWater 로 한 번 쏜다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				world.clearRaycastCalls()
				world.input.press("MouseButton1")
				expect(#world.raycastCalls).toBe(1)
				local call = world.raycastCalls[1]
				near(call.Origin, 0, 10, 0)
				expect(call.Direction.Magnitude).toBeNear(Combat.Client.AimMaxDistance, 1e-6)
				expect(call.Filter[1] == world.player.Character).toBe(true)
				expect(call.IgnoreWater).toBe(Combat.IgnoreWater)
			end
		)

		t.test("맞는 것이 없으면 AimMaxDistance 거리의 점을 향한다", function()
			local world = newWorld()
			ready(world)
			world.input.press("MouseButton1")
			local direction = fired(world)[1].args[2]
			local expected = (Vector3.new(0, 10, -Combat.Client.AimMaxDistance) - Vector3.new(0.4, 6.3, -1.0)).Unit
			near(direction, expected.X, expected.Y, expected.Z, 1e-6)
		end)

		t.test(
			"화면 가운데가 비스듬하게 향해도 방향은 그 레이를 따른다(옆을 볼 때 오른쪽 오프셋 회전)",
			function()
				local world = newWorld()
				world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(50, 10, 0)) -- 동쪽
				ready(world)
				world.input.press("MouseButton1")
				local direction = fired(world)[1].args[2]
				-- 동쪽을 볼 때 오른쪽 = (0,0,+1): 총구 = 눈 + (0,0,0.4) + (0,-0.3,0) + (1,0,0)
				local muzzle = Vector3.new(1.0, 6.3, 0.4)
				local expected = (Vector3.new(Combat.Client.AimMaxDistance, 10, 0) - muzzle).Unit
				near(direction, expected.X, expected.Y, expected.Z, 1e-6)
			end
		)

		t.test("카메라가 없거나 캐릭터가 없으면 쏘지 않고 탄약도 줄이지 않는다", function()
			local world = newWorld()
			ready(world)
			world.player.Character = nil
			world.input.press("MouseButton1")
			expect(#fired(world)).toBe(0)
			expect(ammoText(world)).toBe("30 / 120")
		end)
	end)

	t.describe("PC 입력: 마우스 왼쪽·R·숫자 키·휠", function()
		t.test(
			"Auto 무기: 누르고 있는 동안 발사 간격(60/RPM)을 지키며 연사, 떼면 멈춘다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				world.input.press("MouseButton1")
				world.step(1, TICK)
				world.input.release("MouseButton1")
				local count = #fired(world)
				expect(count).toBeGreaterThanOrEqual(9)
				expect(count).toBeLessThanOrEqual(11)
				local interval = 60 / t.load("shared/Config/Weapons")[RIFLE].RoundsPerMinute
				for index, call in fired(world) do
					expect(call.args[4]).toBe(index) -- 발사 번호는 1, 2, 3 … 단조 증가
					if index > 1 then
						expect(call.args[3] - fired(world)[index - 1].args[3]).toBeGreaterThanOrEqual(interval - 1e-6)
					end
				end
				world.step(1, TICK)
				expect(#fired(world)).toBe(count)
			end
		)

		t.test("F8은 누르고 있던 연사를 취소하고 새 입력 전까지 사격을 막는다", function()
			local world = newWorld()
			wall(world)
			ready(world)
			world.input.press("MouseButton1")
			expect(#fired(world)).toBe(1)
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, true)
			world.step(0.3, TICK)
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, nil)
			world.step(0.3, TICK)
			expect(#fired(world)).toBe(1)
			world.input.release("MouseButton1")
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, true)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(1)
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, nil)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(2)
		end)

		t.test("Semi 무기: 누를 때마다 한 번, 누르고 있어도 연사하지 않는다", function()
			local world = newWorld()
			wall(world)
			ready(world, { Slots = { slotInfo(PISTOL, 12, 48) } })
			world.input.press("MouseButton1")
			world.step(1, TICK)
			expect(#fired(world)).toBe(1)
			world.input.release("MouseButton1")
			world.step(0.2)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(2)
		end)

		t.test("발사 간격보다 빠른 연타는 보내지 않는다(예측 규칙 TooSoon)", function()
			local world = newWorld()
			wall(world)
			ready(world)
			tap(world, "MouseButton1")
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(1)
			world.step(0.11)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(2)
		end)

		t.test("장착 직후 EquipTime 동안은 발사하지 않는다", function()
			local world = newWorld()
			wall(world)
			world.fire(STATE, snapshot(world))
			world.step(0.2) -- 소총 장착 대기 0.45초
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(0)
			world.step(0.3)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(1)
		end)

		t.test(
			"R: 현재 슬롯 번호로 Combat.Reload 한 번. 이미 재장전 중·탄창 가득이면 보내지 않는다",
			function()
				local world = newWorld()
				ready(world, { Slots = { slotInfo(RIFLE, 10, 120) } })
				tap(world, "R")
				tap(world, "R")
				expect(#fired(world, RELOAD)).toBe(1)
				expect(fired(world, RELOAD)[1].args[1]).toBe(1)
				expect(fired(world, RELOAD)[1].args.n).toBe(1)
				world.step(3) -- 재장전 완료(예측): 30 / 100
				tap(world, "R")
				expect(#fired(world, RELOAD)).toBe(1)
				expect(ammoText(world)).toBe("30 / 100")
			end
		)

		t.test(
			"숫자 키: 장착 중인 슬롯을 누르면 맨손이 되고 없는 슬롯은 무시한다",
			function()
				local world = newWorld()
				ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48), slotInfo(SMG, 30, 120) } })
				tap(world, "Two")
				expect(#fired(world, EQUIP)).toBe(1)
				expect(fired(world, EQUIP)[1].args[1]).toBe(2)
				tap(world, "Two") -- 맨손으로 전환
				tap(world, "Four") -- 슬롯 4 는 없다
				tap(world, "Five") -- MaxSlots(4) 밖의 키
				expect(#fired(world, EQUIP)).toBe(2)
				expect(fired(world, EQUIP)[2].args[1]).toBe(0)
				tap(world, "Three")
				expect(fired(world, EQUIP)[3].args[1]).toBe(3)
			end
		)

		t.test("망원경 사용 중 휠은 무기를 바꾸지 않는다", function()
			local world = newWorld()
			ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48) } })
			world.player:SetAttribute(Names.Attr.BinocularInUse, true)
			world.input.scroll(1)
			expect(#fired(world, EQUIP)).toBe(0)
			world.player:SetAttribute(Names.Attr.BinocularInUse, nil)
			world.input.scroll(1)
			expect(#fired(world, EQUIP)).toBe(1)
		end)

		t.test(
			"휠: 아래로 굴리면 다음 슬롯, 위로 굴리면 이전 슬롯, 끝에서 돌아온다",
			function()
				local world = newWorld()
				ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48), slotInfo(SMG, 30, 120) } })
				local targets = {}
				for _, delta in { -1, -1, -1, 1 } do
					world.input.scroll(delta)
					table.insert(targets, fired(world, EQUIP)[#fired(world, EQUIP)].args[1])
				end
				expect(targets).toEqual({ 2, 3, 1, 3 })
			end
		)

		t.test("휠 한 칸의 이동 칸 수는 Config.Combat.Client.WheelStep", function()
			local world = newWorld({
				config = function(config)
					config.Combat.Client.WheelStep = 2
				end,
			})
			ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48), slotInfo(SMG, 30, 120) } })
			world.input.scroll(-1)
			expect(fired(world, EQUIP)[1].args[1]).toBe(3)
		end)

		t.test("슬롯이 하나뿐이면 휠로 교체하지 않는다", function()
			local world = newWorld()
			ready(world)
			world.input.scroll(-1)
			world.input.scroll(1)
			expect(#fired(world, EQUIP)).toBe(0)
		end)
	end)

	t.describe("입력 무시: 채팅 입력 중 · 처리된 입력 · 살아 있지 않을 때", function()
		-- 상황마다 입력을 모두 시도해서 서버로 아무것도 나가지 않아야 한다
		local function tryEverything(world)
			world.input.press("MouseButton1")
			world.step(0.3)
			world.input.release("MouseButton1")
			tap(world, "R")
			tap(world, "Two")
			world.input.scroll(-1)
			world.step(0.3)
			expect(#fired(world, FIRE) + #fired(world, RELOAD) + #fired(world, EQUIP)).toBe(0)
		end

		local function twoSlotWorld()
			local world = newWorld()
			wall(world)
			ready(world, { Slots = { slotInfo(RIFLE, 20, 120), slotInfo(PISTOL, 12, 48) } })
			return world
		end

		t.test("채팅 입력 중(텍스트 칸 포커스)에는 모두 무시", function()
			local world = twoSlotWorld()
			world.input.focusTextBox(world.newInstance("TextBox"))
			tryEverything(world)
		end)

		t.test("gameProcessed(다른 UI 가 처리한 입력)는 무시", function()
			local world = twoSlotWorld()
			world.input.press("MouseButton1", true)
			world.input.press("R", true)
			world.input.press("Two", true)
			world.input.scroll(-1, true)
			world.step(0.3)
			expect(#fired(world, FIRE) + #fired(world, RELOAD) + #fired(world, EQUIP)).toBe(0)
		end)

		t.test("살아 있지 않으면(SpawnPhase ~= Alive) 모두 무시", function()
			for _, phase in { "Dead", "Spawning", "Unselected" } do
				local world = twoSlotWorld()
				world.setAttr(Names.Attr.SpawnPhase, phase)
				tryEverything(world)
			end
		end)

		t.test("연사 중 죽으면(또는 채팅이 열리면) 그 자리에서 멈춘다", function()
			local world = twoSlotWorld()
			world.input.press("MouseButton1")
			world.step(0.35, TICK)
			local before = #fired(world)
			expect(before).toBeGreaterThan(0)
			world.setAlive(false)
			world.step(0.5, TICK)
			expect(#fired(world)).toBe(before)
			world.setAlive(true)
			world.step(0.5, TICK) -- 다시 살아나도 누르고 있던 상태는 이어지지 않는다
			expect(#fired(world)).toBe(before)

			local chat = twoSlotWorld()
			chat.input.press("MouseButton1")
			chat.step(0.35, TICK)
			local chatBefore = #fired(chat)
			chat.input.focusTextBox(chat.newInstance("TextBox"))
			chat.step(0.5, TICK)
			expect(#fired(chat)).toBe(chatBefore)
		end)

		t.test("뗌은 항상 받는다: 채팅을 연 채 놓아도 연사 상태가 풀린다", function()
			local world = twoSlotWorld()
			world.input.press("MouseButton1")
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.input.release("MouseButton1", true)
			world.input.focusTextBox(nil)
			local before = #fired(world)
			world.step(0.5, TICK)
			expect(#fired(world)).toBe(before)
		end)
	end)

	t.describe("예측 탄약과 서버 스냅샷 정정(LastFireSeq)", function()
		local function threeShots(world)
			for _ = 1, 3 do
				tap(world, "MouseButton1")
				world.step(0.15)
			end
			world.step(0.1)
		end

		t.test("발사하면 서버 확인 전에도 탄창이 줄어 보인다(예측)", function()
			local world = newWorld()
			wall(world)
			ready(world)
			expect(ammoText(world)).toBe("30 / 120")
			threeShots(world)
			expect(#fired(world)).toBe(3)
			expect(ammoText(world)).toBe("27 / 120")
		end)

		t.test(
			"서버 스냅샷의 Mag 는 처리한 발사만 반영: 미확인 발사(보낸 번호 - LastFireSeq)를 뺀다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				threeShots(world)
				world.fire(STATE, snapshot(world, { Seq = 2, LastFireSeq = 1, Slots = { slotInfo(RIFLE, 29, 120) } }))
				world.step(0.05)
				expect(ammoText(world)).toBe("27 / 120") -- 29 - 미확인 2
				world.fire(STATE, snapshot(world, { Seq = 3, LastFireSeq = 3, Slots = { slotInfo(RIFLE, 27, 120) } }))
				world.step(0.05)
				expect(ammoText(world)).toBe("27 / 120")
			end
		)

		t.test(
			"서버가 거절한 발사도 LastFireSeq 가 올라가므로 표시 탄약이 서버 값으로 돌아간다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				threeShots(world)
				-- 서버는 3발을 모두 번호만 소비하고 거절(탄창 그대로)
				world.fire(STATE, snapshot(world, { Seq = 2, LastFireSeq = 3, Slots = { slotInfo(RIFLE, 30, 120) } }))
				world.step(0.05)
				expect(ammoText(world)).toBe("30 / 120")
			end
		)

		t.test(
			"Seq 가 같거나 작은 낡은 스냅샷은 버린다. 형식이 이상한 것도 버리고 로그를 남긴다",
			function()
				local world = newWorld()
				ready(world, { Seq = 5, Slots = { slotInfo(RIFLE, 20, 100) } })
				world.fire(STATE, snapshot(world, { Seq = 5, Slots = { slotInfo(RIFLE, 1, 1) } }))
				world.fire(STATE, snapshot(world, { Seq = 4, Slots = { slotInfo(RIFLE, 2, 2) } }))
				world.step(0.05)
				expect(ammoText(world)).toBe("20 / 100")
				world.fire(STATE, { Seq = 6, Slots = "x" })
				world.fire(STATE, {
					Seq = 7,
					LastFireSeq = 0,
					ServerTime = 1,
					Slots = { { WeaponId = RIFLE, Source = "Default", Mag = -1, Reserve = 1 } },
				})
				world.fire(STATE, "garbage")
				world.step(0.05)
				expect(ammoText(world)).toBe("20 / 100")
				expect(world.logCount("Warn", "형식이 이상한")).toBe(3)
			end
		)

		t.test(
			"탄창이 0 이 되면 서버처럼 자동 재장전을 예측한다(재장전 막대·문구)",
			function()
				local world = newWorld()
				wall(world)
				ready(world, { Slots = { slotInfo(RIFLE, 1, 120) } })
				tap(world, "MouseButton1")
				world.step(0.1)
				expect(world.get("Combat", "ReloadBar").Visible).toBe(true)
				expect(world.get("Combat", "Hint").Text).toBe(t.load("shared/Config/Strings").Combat.Reloading)
				world.step(2.5) -- 예측 재장전 완료: 서버 스냅샷이 아직 없어도 같은 규칙으로 30 / 90 처럼 보인다
				expect(world.get("Combat", "ReloadBar").Visible).toBe(false)
				expect(ammoText(world)).toBe("30 / 90")
			end
		)

		t.test(
			"재장전 요청이 서버에 닿기 전의 스냅샷이 와도 예측한 재장전을 유지한다",
			function()
				local world = newWorld()
				ready(world, { Slots = { slotInfo(RIFLE, 10, 120) } })
				local askedAt = world.serverTime()
				tap(world, "R")
				-- 요청보다 먼저 만들어진 스냅샷(ServerTime < 요청 시각): 재장전 중이 아닌 상태
				world.fire(
					STATE,
					snapshot(world, { Seq = 2, ServerTime = askedAt - 0.05, Slots = { slotInfo(RIFLE, 10, 120) } })
				)
				world.step(0.1)
				expect(world.get("Combat", "ReloadBar").Visible).toBe(true)
				-- 요청 뒤에 만든 스냅샷은 서버 값을 따른다(서버가 거절해서 재장전이 없다)
				world.fire(STATE, snapshot(world, { Seq = 3, Slots = { slotInfo(RIFLE, 10, 120) } }))
				world.step(0.1)
				expect(world.get("Combat", "ReloadBar").Visible).toBe(false)
			end
		)

		t.test(
			"장착 요청도 같다: 요청보다 먼저 만든 스냅샷은 내 선택을 유지, 나중 스냅샷은 서버 값",
			function()
				local world = newWorld()
				local slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48) }
				ready(world, { Slots = slots })
				local askedAt = world.serverTime()
				tap(world, "Two")
				world.fire(
					STATE,
					snapshot(world, { Seq = 2, ServerTime = askedAt - 0.05, Equipped = 1, Slots = slots })
				)
				world.step(0.1)
				expect(sameColor(world.get("Combat", "Slot2").BackgroundColor3, Ui.Combat.SlotSelectedColor)).toBe(true)
				world.fire(STATE, snapshot(world, { Seq = 3, Equipped = 1, Slots = slots }))
				world.step(0.1)
				expect(sameColor(world.get("Combat", "Slot1").BackgroundColor3, Ui.Combat.SlotSelectedColor)).toBe(true)
				expect(sameColor(world.get("Combat", "Slot2").BackgroundColor3, Ui.Combat.SlotSelectedColor)).toBe(
					false
				)
			end
		)

		t.test("무기를 바꾸면 그 무기의 EquipTime 이 지나야 쏜다(예측)", function()
			local world = newWorld()
			wall(world)
			ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48) } })
			tap(world, "Two")
			tap(world, "MouseButton1") -- 권총 장착 대기 0.3초
			expect(#fired(world)).toBe(0)
			world.step(0.35)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(1)
			expect(fired(world)[1].args[1]).toBe(2)
		end)
	end)
end
