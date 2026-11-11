--!nonstrict
-- 12-다 품질 설정(Controllers/QualityController + Ui/QualitySettingsView + 소비자 상한 배율) 시뮬레이션 스펙. 계약: docs/stages/stage-12-13.md §3.4·§7·§9.
-- 사양: "모바일은 그래픽 품질과 표시 거리를 낮추는 설정을 Config로 둔다." / 12단계: "모바일 자동 감지 시 기본 Low, PC 는 High", 서버 권한 상태는 건드리지 않는다.
-- 진짜 컨트롤러·View·순수 규칙을 ClientWorld(opts.quality)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계, Lighting·Terrain 쓰기 실패는 world.qualityFail).
-- 확인하는 것: 모바일 Low·PC High 기본 · setLevel(유효하지 않으면 false·바뀐 키만 씀·FogEnd 0 은 원래 값 복원·Changed) · 쓰기 실패 pcall 재시도와 경고 한 번 · 설정 버튼 자리(otherHudRects.SettingsButton)·층 ·
--   패널 열기/닫기/줄 선택 · 소비자(잔해 개수·전투 이펙트 파트·투사체) 상한이 사용 시점마다 프리셋 배율을 따른다 · 컨트롤러 없으면 기본값 · 서버 통신 없음.
-- 확인하지 못하는 것: 엔진에서 Lighting·Terrain 클라이언트 쓰기가 실제로 먹는지·실제 렌더링 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local expect = t.expect
	local Vector3 = MapWorld.Vector3
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")
	local DebrisPlan = t.load("shared/Logic/DebrisPlan")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local PRESETS = Platform.Quality.Presets

	local BUTTON_GUI, PANEL_GUI = "QualitySettingsButton", "QualitySettings"
	local ORIGINAL_FOG = 100000 -- ClientWorld 가짜 Lighting 의 처음 FogEnd

	-- o = { touch, config, extraControllers, extra(ClientWorld 옵션 덮어쓰기), fail = { 키 = 횟수 } }
	local function newWorld(o)
		o = o or {}
		local controllers = { "QualityController" }
		for _, name in o.controllers or {} do
			table.insert(controllers, name)
		end
		local options = { controllers = controllers, quality = true, touchOnly = o.touch, config = o.config }
		for key, value in o.options or {} do
			options[key] = value
		end
		local world = ClientWorld.new(options)
		for key, count in o.fail or {} do
			world.qualityFail[key] = count
		end
		world.boot()
		return world
	end

	local function controller(world)
		return world.controllers.QualityController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Warn", "")).toBe(0)
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("기본 레벨과 프리셋 적용", function()
		t.test("모바일(터치만)은 Low 로 시작하고 Lighting 에 Low 값을 쓴다", function()
			local world = newWorld({ touch = true })
			expect(controller(world).getLevel()).toBe("Low")
			expect(world.lighting.GlobalShadows).toBe(PRESETS.Low.ShadowsEnabled)
			expect(world.lighting.FogEnd).toBe(PRESETS.Low.FogEnd)
			expect(controller(world).getDebrisScale()).toBe(PRESETS.Low.DebrisScale)
			noProblems(world)
		end)

		t.test(
			"PC 는 High 로 시작하고 안개 거리는 원래 값 그대로 복원한다(0 = 원래 값 유지)",
			function()
				local world = newWorld()
				expect(controller(world).getLevel()).toBe("High")
				expect(world.lighting.GlobalShadows).toBe(true)
				expect(world.lighting.FogEnd).toBe(ORIGINAL_FOG)
				for _, write in world.qualityWritesOf("FogEnd") do
					expect(write.value).never.toBe(0) -- 0 을 그대로 쓰면 안개가 눈앞에 끼는 사고
				end
				noProblems(world)
			end
		)

		t.test(
			"기본 적용과 프리셋 전환에서 Studio의 지형 장식 설정을 건드리지 않는다",
			function()
				local world = newWorld({ touch = true })
				controller(world).setLevel("Medium")
				controller(world).setLevel("High")
				world.step(world.config.Quality.ApplyRetrySeconds * (world.config.Quality.ApplyRetryAttempts + 1))
				expect(#world.qualityWritesOf("Decoration")).toBe(0)
				expect(world.terrain.Decoration).toBe(true)
				noProblems(world)
			end
		)

		t.test("Config.Platform.Quality 가 망가졌으면 경고 후 High 로 둔다", function()
			local world = newWorld({
				touch = true,
				config = function(config)
					config.Platform.Quality.Presets.Low.DebrisScale = 0
				end,
			})
			expect(controller(world).getLevel()).toBe("High")
			expect(world.logCount("Warn", "Config.Platform.Quality")).toBe(1)
		end)

		t.test("getPreset 은 복사본이다(고쳐도 다음 값은 그대로)", function()
			local world = newWorld({ touch = true })
			local preset = controller(world).getPreset()
			preset.DebrisScale = 99
			expect(controller(world).getPreset().DebrisScale).toBe(PRESETS.Low.DebrisScale)
		end)

		t.test("서버와 통신하지 않는다(리모트 호출 0)", function()
			local world = newWorld({ touch = true })
			controller(world).setLevel("High")
			expect(#world.requests).toBe(0)
		end)
	end)

	t.describe("setLevel", function()
		t.test("유효하지 않은 레벨은 false 이고 아무것도 바뀌지 않는다", function()
			local world = newWorld({ touch = true })
			local writes = #world.qualityWrites
			for _, bad in { "Ultra", "low", "", 1, true } do
				expect(controller(world).setLevel(bad)).toBe(false)
			end
			expect(controller(world).setLevel(nil)).toBe(false)
			expect(controller(world).getLevel()).toBe("Low")
			expect(#world.qualityWrites).toBe(writes)
		end)

		t.test(
			"유효한 레벨이면 true, 값이 바뀌고 Changed 가 (레벨, 프리셋)으로 한 번 불린다",
			function()
				local world = newWorld({ touch = true })
				local seen = {}
				controller(world).Changed:Connect(function(level, preset)
					table.insert(seen, { level, preset })
				end)
				expect(controller(world).setLevel("High")).toBe(true)
				world.flush()
				expect(#seen).toBe(1)
				expect(seen[1][1]).toBe("High")
				expect(seen[1][2].EffectCapScale).toBe(PRESETS.High.EffectCapScale)
				expect(world.lighting.GlobalShadows).toBe(true)
				expect(world.lighting.FogEnd).toBe(ORIGINAL_FOG) -- High: 처음 값으로 복원
				expect(controller(world).getDebrisScale()).toBe(PRESETS.High.DebrisScale)
				expect(controller(world).getLevel()).toBe("High")
			end
		)

		t.test("같은 레벨을 다시 고르면 true 이지만 쓰기도 Changed 도 없다", function()
			local world = newWorld({ touch = true })
			local fired = 0
			controller(world).Changed:Connect(function()
				fired += 1
			end)
			local writes = #world.qualityWrites
			expect(controller(world).setLevel("Low")).toBe(true)
			world.flush()
			expect(fired).toBe(0)
			expect(#world.qualityWrites).toBe(writes)
		end)

		t.test("바뀐 키만 쓴다: Low → Medium 은 그림자와 안개만 쓴다", function()
			local world = newWorld({ touch = true })
			local writes = #world.qualityWrites
			controller(world).setLevel("Medium")
			expect(#world.qualityWrites).toBe(writes + 2)
			expect(world.lighting.GlobalShadows).toBe(PRESETS.Medium.ShadowsEnabled)
			expect(world.lighting.FogEnd).toBe(PRESETS.Medium.FogEnd)
		end)

		t.test("High → Low → High 를 거치면 안개는 처음 값으로 돌아온다", function()
			local world = newWorld()
			controller(world).setLevel("Low")
			expect(world.lighting.FogEnd).toBe(PRESETS.Low.FogEnd)
			controller(world).setLevel("High")
			expect(world.lighting.FogEnd).toBe(ORIGINAL_FOG)
		end)
	end)

	t.describe("Lighting 쓰기 실패(클라이언트에서 막힐 수 있다)", function()
		t.test(
			"쓰기가 오류를 내도 컨트롤러는 죽지 않고, ApplyRetrySeconds 뒤 다시 시도해 성공한다",
			function()
				local world = newWorld({ touch = true, fail = { GlobalShadows = 2 } })
				local config = world.config.Quality
				expect(world.lighting.GlobalShadows).toBe(true) -- 아직 못 썼다
				expect(world.lighting.FogEnd).toBe(PRESETS.Low.FogEnd) -- 다른 키는 영향 없음
				expect(controller(world).getState().Pending).toBe(1)
				world.step(config.ApplyRetrySeconds * 3 + 0.5)
				expect(world.lighting.GlobalShadows).toBe(false)
				local writes = world.qualityWritesOf("GlobalShadows")
				expect(#writes).toBe(3)
				expect(writes[1].ok).toBe(false)
				expect(writes[2].ok).toBe(false)
				expect(writes[3].ok).toBe(true)
				expect(controller(world).getState().Pending).toBe(0)
				noProblems(world)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test(
			"계속 실패하면 ApplyRetryAttempts 번 시도한 뒤 경고를 한 번만 남기고 멈춘다",
			function()
				local world = newWorld({ touch = true, fail = { FogEnd = math.huge } })
				local config = world.config.Quality
				world.step(config.ApplyRetrySeconds * (config.ApplyRetryAttempts + 5))
				expect(#world.qualityWritesOf("FogEnd")).toBe(1 + config.ApplyRetryAttempts)
				expect(world.logCount("Warn", "FogEnd")).toBe(1)
				expect(world.logCount("Warn", "")).toBe(1)
				expect(world.pendingTimers()).toBe(0)
				-- 다른 키(Debris·EffectCap 배율)는 항상 동작한다
				expect(controller(world).getDebrisScale()).toBe(PRESETS.Low.DebrisScale)
				expect(controller(world).getEffectCap(100)).toBe(math.floor(100 * PRESETS.Low.EffectCapScale))
			end
		)

		t.test("포기한 뒤에도 레벨을 바꾸면 새로 시도한다", function()
			local world = newWorld({ touch = true, fail = { FogEnd = math.huge } })
			local config = world.config.Quality
			world.step(config.ApplyRetrySeconds * (config.ApplyRetryAttempts + 2))
			world.qualityFail.FogEnd = 0
			controller(world).setLevel("Medium")
			expect(world.lighting.FogEnd).toBe(PRESETS.Medium.FogEnd)
		end)

		t.test(
			"레벨을 바꾸면 낡은 재시도는 새 값 기준으로 대체된다(옛 값을 뒤늦게 쓰지 않는다)",
			function()
				local world = newWorld({ touch = true, fail = { GlobalShadows = 1 } })
				controller(world).setLevel("High") -- Low 의 false 는 못 썼고, 이제 High 의 true 가 맞다
				world.step(world.config.Quality.ApplyRetrySeconds * 3)
				expect(world.lighting.GlobalShadows).toBe(true)
				for _, write in world.qualityWritesOf("GlobalShadows") do
					if write.ok then
						expect(write.value).toBe(true)
					end
				end
			end
		)

		t.test(
			"Lighting 서비스를 못 얻는 환경(opts.quality 없음)에서도 오류 없이 재시도 후 경고 한 번",
			function()
				local world = ClientWorld.new({ controllers = { "QualityController" }, touchOnly = true })
				world.boot()
				local config = world.config.Quality
				world.step(config.ApplyRetrySeconds * (config.ApplyRetryAttempts + 2))
				expect(world.errors[1]).toBeNil()
				expect(world.logCount("Warn", "")).toBe(1)
				expect(controller(world).getLevel()).toBe("Low")
			end
		)
	end)

	t.describe("설정 버튼과 패널", function()
		-- 설정 버튼 자리 = MapLoadingState.otherHudRects(...).SettingsButton (배율 적용 전 px)
		local function expectedButton(world, scale)
			local screen = world.screen
			local others = MapLoadingState.otherHudRects(
				world.config.Ui,
				{ w = screen[1] / scale, h = screen[2] / scale },
				#Factions.List
			)
			return others.SettingsButton
		end

		local function checkButtonRect(world, scale)
			local rect = expectedButton(world, scale)
			expect(rect).never.toBeNil()
			local button = world.get(BUTTON_GUI, "Button")
			expect(button.Position.XOffset).toBeNear(rect.x, 1e-6)
			expect(button.Position.YScale).toBe(1)
			expect(button.Position.YOffset + world.screen[2] / scale).toBeNear(rect.y, 1e-6)
			expect(button.Size.XOffset).toBeNear(rect.w, 1e-6)
			expect(button.Size.YOffset).toBeNear(rect.h, 1e-6)
			expect(button.Text).toBe(Strings.Quality.ButtonText)
		end

		t.test(
			"PC: 버튼이 otherHudRects.SettingsButton 자리에 있고 층·ResetOnSpawn 이 계약대로",
			function()
				local world = newWorld()
				checkButtonRect(world, 1)
				local gui = world.gui(BUTTON_GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(world.config.Quality.ButtonDisplayOrder)
				expect(gui.ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
				local modal = world.gui(PANEL_GUI)
				expect(modal.ResetOnSpawn).toBe(false)
				expect(modal.DisplayOrder).toBe(world.config.Quality.DisplayOrder)
				expect(modal.DisplayOrder).toBeGreaterThan(gui.DisplayOrder)
			end
		)

		t.test(
			"모바일 3화면: 배율(Platform.Mobile.UiScale)을 나눈 화면에서의 자리와 같다",
			function()
				for _, size in { { 360, 640 }, { 667, 375 }, { 844, 390 } } do
					local world = newWorld({ touch = true })
					world.setViewport(size[1], size[2])
					world.flush()
					checkButtonRect(world, world.config.Platform.Mobile.UiScale)
				end
			end
		)

		t.test("화면 크기가 바뀌면 버튼 자리를 다시 구한다", function()
			local world = newWorld()
			world.setViewport(1000, 600)
			world.flush()
			checkButtonRect(world, 1)
		end)

		t.test(
			"처음엔 패널이 닫혀 있고, 버튼을 누르면 열리고 닫기·막을 누르면 닫힌다",
			function()
				local world = newWorld()
				local backdrop = world.get(PANEL_GUI, "Backdrop")
				expect(backdrop.Visible).toBe(false)
				world.click(world.get(BUTTON_GUI, "Button"))
				expect(backdrop.Visible).toBe(true)
				expect(controller(world).getState().Open).toBe(true)
				world.click(world.get(PANEL_GUI, "Close"))
				expect(backdrop.Visible).toBe(false)
				world.click(world.get(BUTTON_GUI, "Button"))
				expect(backdrop.Visible).toBe(true)
				world.click(backdrop)
				expect(backdrop.Visible).toBe(false)
			end
		)

		t.test(
			"패널 줄은 프리셋 3개이고 줄을 누르면 setLevel 이 불려 현재 줄 표시가 바뀐다",
			function()
				local world = newWorld({ touch = true })
				world.click(world.get(BUTTON_GUI, "Button"))
				for _, level in Platform.Quality.Order do
					local row = world.get(PANEL_GUI, "Row_" .. level)
					expect(row.Text).toBe(Strings.Quality.Levels[level])
				end
				local selectedColor = world.config.Quality.RowSelectedColor
				local function isSelected(level)
					local color = world.get(PANEL_GUI, "Row_" .. level).BackgroundColor3
					return color.R == selectedColor[1] and color.G == selectedColor[2] and color.B == selectedColor[3]
				end
				expect(isSelected("Low")).toBe(true)
				expect(isSelected("High")).toBe(false)
				world.click(world.get(PANEL_GUI, "Row_High"))
				expect(controller(world).getLevel()).toBe("High")
				expect(isSelected("High")).toBe(true)
				expect(isSelected("Low")).toBe(false)
				expect(world.get(PANEL_GUI, "Current").Text).toBe(
					string.format(Strings.Quality.Current, Strings.Quality.Levels.High)
				)
				expect(world.get(PANEL_GUI, "Backdrop").Visible).toBe(true) -- 고른 뒤에도 열려 있다
				noProblems(world)
			end
		)

		t.test(
			"버튼은 한 번만 만들어지고(중복 ScreenGui 없음) 컨트롤러 재초기화 뒤에도 하나다",
			function()
				local world = newWorld()
				world.init()
				world.start()
				local count = 0
				for _, child in world.playerGui:GetChildren() do
					if child.Name == BUTTON_GUI or child.Name == PANEL_GUI then
						count += 1
					end
				end
				expect(count).toBe(2)
			end
		)

		t.test("Heartbeat 연결을 만들지 않는다(재시도는 task.delay 만)", function()
			local world = newWorld({ touch = true })
			expect(world.heartbeatCount()).toBe(0)
		end)
	end)

	-- DestructionWorld 의 유효한 페이로드(색은 서버와 같은 0~255 배열로 덮는다: client_debris_sim 과 같은 방식)
	local function debrisPayload(world, count)
		local payload = world.debrisPayload({ count = count })
		payload.Color = { 100, 110, 120 }
		return payload
	end

	t.describe("소비자: 사용 시점마다 프리셋 배율을 곱한다", function()
		t.test(
			"잔해(DebrisController): 레벨을 올리면 같은 이벤트의 잔해 개수가 늘어난다",
			function()
				local function debrisCount(level)
					local world = newWorld({
						touch = true,
						controllers = { "DebrisController" },
						options = { destruction = true },
					})
					controller(world).setLevel(level)
					world.fireDebris(debrisPayload(world, 24))
					return #world.debrisParts(), world
				end
				local low, world = debrisCount("Low")
				local high = debrisCount("High")
				local debris = world.config.Destruction.Debris
				expect(low).toBe(DebrisPlan.budget(debris, PRESETS.Low.DebrisScale, 0, 24))
				expect(high).toBe(DebrisPlan.budget(debris, PRESETS.High.DebrisScale, 0, 24))
				expect(low).toBeLessThan(high)
			end
		)

		t.test("잔해: 같은 세계에서 레벨을 바꾸면 다음 이벤트부터 바로 반영된다", function()
			local world = newWorld({ controllers = { "DebrisController" }, options = { destruction = true } })
			local debris = world.config.Destruction.Debris
			controller(world).setLevel("Low")
			world.fireDebris(debrisPayload(world, 24))
			local afterLow = #world.debrisParts()
			expect(afterLow).toBe(DebrisPlan.budget(debris, PRESETS.Low.DebrisScale, 0, 24))
			controller(world).setLevel("High")
			world.fireDebris(debrisPayload(world, 24))
			local added = #world.debrisParts() - afterLow
			expect(added).toBe(DebrisPlan.budget(debris, PRESETS.High.DebrisScale, afterLow, 24))
		end)

		t.test(
			"잔해: QualityController 가 없으면 옛 Platform 모바일/PC 배율을 그대로 쓴다",
			function()
				local world =
					ClientWorld.new({ controllers = { "DebrisController" }, destruction = true, touchOnly = true })
				world.boot()
				world.fireDebris(debrisPayload(world, 24))
				local debris = world.config.Destruction.Debris
				expect(#world.debrisParts()).toBe(
					DebrisPlan.budget(debris, world.config.Platform.Mobile.DebrisScale, 0, 24)
				)
			end
		)

		t.test(
			"전투 이펙트(CombatFx): 동시 파트 상한 = floor(MaxLiveParts × 배율), 레벨 변경이 바로 반영",
			function()
				local world = newWorld({
					config = function(config)
						config.Combat.Fx.MaxLiveParts = 20
					end,
				})
				local fx = world.loadClient("Ui/CombatFx").new({ Config = world.config })
				local function flashN(n)
					for i = 1, n do
						fx:Flash(Vector3.new(i, 5, 0))
					end
				end
				controller(world).setLevel("Low")
				flashN(30)
				expect(fx:LiveCount()).toBe(math.floor(20 * PRESETS.Low.EffectCapScale))
				controller(world).setLevel("High")
				flashN(30)
				expect(fx:LiveCount()).toBe(20)
				controller(world).setLevel("Low") -- 상한이 줄면 넘치는 파트를 거둔다
				flashN(1)
				expect(fx:LiveCount()).toBe(math.floor(20 * PRESETS.Low.EffectCapScale))
				fx:Destroy()
			end
		)

		t.test("전투 이펙트: QualityController 가 없으면 기본 상한 그대로", function()
			local world = ClientWorld.new({
				controllers = {},
				config = function(config)
					config.Combat.Fx.MaxLiveParts = 8
				end,
			})
			world.boot()
			local fx = world.loadClient("Ui/CombatFx").new({ Config = world.config })
			for i = 1, 20 do
				fx:Flash(Vector3.new(i, 5, 0))
			end
			expect(fx:LiveCount()).toBe(8)
			fx:Destroy()
		end)

		t.test(
			"투사체(ProjectileController): 동시 투사체 상한과 폭발 상한에 배율이 곱해진다",
			function()
				local world = newWorld({
					touch = true,
					controllers = { "ProjectileController" },
					options = { projectile = true },
					config = function(config)
						config.Projectile.Client.MaxLiveProjectiles = 10
						config.Projectile.Client.MaxLiveExplosions = 8
					end,
				})
				for id = 1, 20 do
					world.sendProjectileSpawned({ Id = id, Origin = Vector3.new(id, 5, 0) })
				end
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(
					math.floor(10 * PRESETS.Low.EffectCapScale)
				)
				controller(world).setLevel("High")
				for id = 21, 40 do
					world.sendProjectileSpawned({ Id = id, Origin = Vector3.new(id, 5, 0) })
				end
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(10)
				controller(world).setLevel("Low")
				for id = 1, 12 do
					world.sendProjectileEnded({ Id = 100 + id, Position = Vector3.new(id, 0, 0), Radius = 5 })
				end
				local explosions = 0
				for _, child in world.workspace:FindFirstChild("ProjectileFx"):GetChildren() do
					if child.Name == "Explosion" then
						explosions += 1
					end
				end
				expect(explosions).toBe(math.floor(8 * PRESETS.Low.EffectCapScale))
			end
		)
	end)
end
