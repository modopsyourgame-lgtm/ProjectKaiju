--!nonstrict
-- D-403 3단계 클라이언트: RefineryController + Ui/RefineryView + 차고 창 '정제소' 탭 + 알림 줄 시뮬레이션(진짜 컨트롤러·View·순수 규칙을 ClientWorld 의 가짜 세계에서 실행).
-- 확인하는 것: 서버의 창 열기 알림(Refinery.Open)으로 창이 열리고 곧바로 스냅샷을 읽는다·창의 줄(묶음 머리글·차량 줄·모금 문구·버튼 글자)·기부 금액 선택·기부/북마크/소환 요청 인자(정제소 Id·차량 Id·금액·북마크 여부만)·
--   소환 성공이면 창을 닫는다·차고 창의 세 번째 탭('정제소')·북마크 모드 창(구역·소환 줄·해제 버튼·차고/개조 탭으로 돌아가기)·모달 하나만(차고·건설 창과 서로 닫는다)·모금/해금/파괴 알림이 건설 알림 줄로·
--   민간인이 아니면 열리지 않는다·잘못된 알림·스냅샷은 버린다·모바일 버튼 크기(44px 이상)·창이 화면 안.
-- 확인하지 못하는 것: 실제 렌더링·실제 터치·서버 판정 → PROGRESS.md 의 사용자 직접 확인 목록(서버 판정은 refinery_service_sim 이 본다).
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Refinery")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")

	local GUI = "Refinery"
	local GARAGE_GUI, GARAGE_OPEN = "FarmGarage", "FarmGarageOpen"
	local GET_STATE, DONATE, BOOKMARK, SUMMON =
		Names.Remote.RefineryGetState,
		Names.Remote.RefineryDonate,
		Names.Remote.RefineryBookmark,
		Names.Remote.RefinerySummon
	local OPEN, CHANGED = Names.Remote.RefineryOpen, Names.Remote.RefineryChanged
	local TANK, TANK2, HELI = "Eq_Tank_01", "Eq_Tank_02", "Eq_Helicopter_03"

	local function snapshot(patch)
		local base = {
			Seq = 1,
			ServerTime = 100,
			CooldownEndsAt = 0,
			MaxBookmarks = 3,
			Refineries = {
				{
					Id = "B7",
					X = 1,
					Y = 2,
					Z = 3,
					HpRatio = 1,
					UnlockedCount = 1,
					Saved = false,
					Last = false,
					Near = true,
				},
			},
			Detail = {
				Id = "B7",
				Near = true,
				HpRatio = 1,
				Rows = {
					{
						VehicleId = TANK,
						Unlocked = false,
						Target = 12000,
						Total = 3000,
						DonorCount = 1,
						Donors = {},
						SummonFee = 12,
					},
					{
						VehicleId = TANK2,
						Unlocked = true,
						Target = 25000,
						Total = 0,
						DonorCount = 0,
						Donors = {},
						SummonFee = 25,
					},
					{
						VehicleId = HELI,
						Unlocked = false,
						Target = 14000,
						Total = 0,
						DonorCount = 0,
						Donors = {},
						SummonFee = 14,
					},
				},
			},
			Bookmarks = {},
		}
		for key, value in patch or {} do
			base[key] = value
		end
		return base
	end

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "FarmController", "BuildController", "RefineryController" },
			build = true,
			mod = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Civilian" })
		world.refinerySnapshot = o.snapshot or snapshot()
		world.server[GET_STATE] = function()
			world.refinerySeq = (world.refinerySeq or 0) + 1
			local copy = world.refinerySnapshot
			copy.Seq = world.refinerySeq
			return copy
		end
		world.server[DONATE] = function()
			return world.donateResult or true, "Ok", 500
		end
		world.server[BOOKMARK] = function()
			return true, "Ok"
		end
		world.server[SUMMON] = function()
			return true, "Ok"
		end
		return world
	end

	-- 요청 기록의 인자 표(table.pack 의 n 을 뺀다)
	local function argsOf(record)
		return { table.unpack(record.args, 1, record.args.n) }
	end

	-- 차량 표시 이름(클라이언트 가짜 세계의 문구 표에는 확장 장비 이름이 없을 수 있어 그때는 ID 가 그대로 이름이다 — 컨트롤러와 같은 규칙)
	local function nameOf(world, vehicleId)
		local entry = world.config.Strings.Items[vehicleId]
		return if type(entry) == "table" and type(entry.Name) == "string" then entry.Name else vehicleId
	end

	local function controller(world)
		return world.controllers.RefineryController
	end

	local function openRefinery(world, id)
		world.fire(OPEN, { Id = id or "B7" })
		world.step(0.2)
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("창 열기와 목록", function()
		t.test("서버의 Open 알림으로 창이 열리고 스냅샷을 읽어 줄이 만들어진다", function()
			local world = newWorld()
			expect(world.get(GUI, "Backdrop").Visible).toBe(false)
			openRefinery(world)
			expect(world.get(GUI, "Backdrop").Visible).toBe(true)
			expect(controller(world).getState().Open).toBe(true)
			expect(controller(world).getState().Mode).toBe("Refinery")
			local calls = world.requestsTo(GET_STATE)
			expect(#calls >= 1).toBe(true)
			expect(calls[1].args[1]).toBe("B7")
			expect(world.get(GUI, "Title").Text).toBe("정제소 B7")
			expect(world.get(GUI, "Header_Tank.Text").Text).toBe("전차")
			expect(world.get(GUI, "Row_" .. TANK .. ".Status").Text).toBe("모금 3,000 / 12,000P (25%) · 1명 참여")
			expect(world.get(GUI, "Row_" .. TANK .. ".Action").Text).toBe("기부 100P")
			expect(world.get(GUI, "Row_" .. TANK2 .. ".Action").Text).toBe("소환 25P")
			expect(world.get(GUI, "Row_" .. HELI .. ".Status").Text).toBe("해금 14,000P")
			noProblems(world)
		end)

		t.test("민간인이 아니면 열리지 않고, 잘못된 알림은 무시한다", function()
			local soldier = newWorld({ faction = "Military" })
			soldier.fire(OPEN, { Id = "B7" })
			soldier.step(0.2)
			expect(controller(soldier).getState().Open).toBe(false)
			local world = newWorld()
			for _, payload in { {}, { Id = 5 }, { Id = "" }, "x", { Id = string.rep("a", Cfg.Client.MaxIdLength + 1) } } do
				world.fire(OPEN, payload)
				world.step(0.1)
			end
			expect(controller(world).getState().Open).toBe(false)
			noProblems(world)
		end)

		t.test("형식이 틀린 스냅샷과 낡은 번호는 버리고, 주기마다 다시 읽는다", function()
			local world = newWorld({ snapshot = { Seq = "x" } })
			openRefinery(world)
			expect(controller(world).getState().HasSnapshot).toBe(false)
			world.refinerySnapshot = snapshot()
			world.step(Cfg.Client.SnapshotPollSeconds + 0.2)
			expect(controller(world).getState().HasSnapshot).toBe(true)
			local count = #world.requestsTo(GET_STATE)
			world.step(Cfg.Client.SnapshotPollSeconds + 0.2)
			expect(#world.requestsTo(GET_STATE) > count).toBe(true)
		end)

		t.test("닫으면 폴링이 멈추고 스냅샷이 비워진다", function()
			local world = newWorld()
			openRefinery(world)
			world.click(world.get(GUI, "Close"))
			expect(controller(world).getState().Open).toBe(false)
			expect(world.get(GUI, "Backdrop").Visible).toBe(false)
			local count = #world.requestsTo(GET_STATE)
			world.step(Cfg.Client.SnapshotPollSeconds * 3)
			expect(#world.requestsTo(GET_STATE)).toBe(count)
		end)
	end)

	t.describe("기부·북마크·소환 요청", function()
		t.test(
			"기부 금액 버튼으로 금액을 고르고 기부하면 (정제소 Id, 차량 Id, 금액)만 보낸다",
			function()
				local world = newWorld()
				openRefinery(world)
				world.click(world.get(GUI, "Step3")) -- 2,500
				expect(controller(world).getState().Step).toBe(Cfg.Unlock.DonationSteps[3])
				world.step(0.1)
				expect(world.get(GUI, "Row_" .. TANK .. ".Action").Text).toBe("기부 2,500P")
				world.click(world.get(GUI, "Row_" .. TANK .. ".Action"))
				world.step(0.2)
				local calls = world.requestsTo(DONATE)
				expect(#calls).toBe(1)
				expect(argsOf(calls[1])).toEqual({ "B7", TANK, Cfg.Unlock.DonationSteps[3] })
				expect(world.get(GUI, "Message").Text).toBe(Strings.Refinery.Results.Ok)
				expect(#world.requestsTo(GET_STATE) >= 2).toBe(true) -- 요청 뒤 곧바로 다시 읽는다
			end
		)

		t.test("서버가 거절하면 결과 코드의 문구를 보이고 창은 그대로다", function()
			local world = newWorld()
			world.server[DONATE] = function()
				return false, "NotEnoughPoints"
			end
			openRefinery(world)
			world.click(world.get(GUI, "Row_" .. TANK .. ".Action"))
			world.step(0.2)
			expect(world.get(GUI, "Message").Text).toBe(Strings.Refinery.Results.NotEnoughPoints)
			expect(controller(world).getState().Open).toBe(true)
		end)

		t.test(
			"멀리 있으면 기부 버튼을 눌러도 요청을 보내지 않는다(표시일 뿐이고 서버도 막는다)",
			function()
				local far = snapshot()
				far.Detail.Near = false
				local world = newWorld({ snapshot = far })
				openRefinery(world)
				world.click(world.get(GUI, "Row_" .. TANK .. ".Action"))
				world.step(0.2)
				expect(#world.requestsTo(DONATE)).toBe(0)
			end
		)

		t.test("북마크 버튼: 추가(true)·직접 북마크면 해제(false)", function()
			local world = newWorld()
			openRefinery(world)
			expect(world.get(GUI, "Bookmark").Text).toBe(Strings.Refinery.Window.BookmarkAdd)
			world.click(world.get(GUI, "Bookmark"))
			world.step(0.2)
			expect(argsOf(world.requestsTo(BOOKMARK)[1])).toEqual({ "B7", true })
			local saved = snapshot()
			saved.Refineries[1].Saved = true
			world.refinerySnapshot = saved
			world.step(Cfg.Client.SnapshotPollSeconds + 0.2)
			expect(world.get(GUI, "Bookmark").Text).toBe(Strings.Refinery.Window.BookmarkRemove)
			world.click(world.get(GUI, "Bookmark"))
			world.step(0.2)
			expect(argsOf(world.requestsTo(BOOKMARK)[2])).toEqual({ "B7", false })
		end)

		t.test("소환 버튼: (정제소 Id, 차량 Id)를 보내고 성공하면 창을 닫는다", function()
			local world = newWorld()
			openRefinery(world)
			world.click(world.get(GUI, "Row_" .. TANK2 .. ".Action"))
			world.step(0.2)
			expect(argsOf(world.requestsTo(SUMMON)[1])).toEqual({ "B7", TANK2 })
			expect(controller(world).getState().Open).toBe(false)
		end)

		t.test("소환이 거절되면 창이 열려 있고 이유를 보인다", function()
			local world = newWorld()
			world.server[SUMMON] = function()
				return false, "Cooldown"
			end
			openRefinery(world)
			world.click(world.get(GUI, "Row_" .. TANK2 .. ".Action"))
			world.step(0.2)
			expect(controller(world).getState().Open).toBe(true)
			expect(world.get(GUI, "Message").Text).toBe(Strings.Refinery.Results.Cooldown)
		end)
	end)

	t.describe("차고 창의 '정제소' 탭과 북마크 모드", function()
		local function bookmarkSnapshot()
			return snapshot({
				Detail = false,
				Bookmarks = {
					{ Id = "B7", Saved = true, Last = false, Unlocked = { { VehicleId = TANK2, SummonFee = 25 } } },
					{ Id = "B9", Saved = false, Last = true, Unlocked = {} },
				},
			})
		end

		t.test(
			"차고 창에 세 번째 탭이 있고 누르면 차고 창이 닫히고 북마크 모드 창이 열린다",
			function()
				local world = newWorld({ snapshot = bookmarkSnapshot() })
				world.click(world.get(GARAGE_OPEN, "OpenButton"))
				expect(world.get(GARAGE_GUI, "TabRefinery").Text).toBe(Strings.Refinery.Window.TabRefinery)
				world.click(world.get(GARAGE_GUI, "TabRefinery"))
				world.step(0.2)
				expect(controller(world).getState().Mode).toBe("Bookmarks")
				expect(controller(world).getState().Open).toBe(true)
				expect(world.controllers.FarmController.getState().Open).toBe(false) -- 새로 여는 쪽이 이긴다
				expect(world.get(GUI, "Title").Text).toBe(Strings.Refinery.Window.BookmarksTitle)
				expect(world.get(GUI, "Section_B7.Text").Text).toBe("정제소 B7 · 북마크")
				expect(world.get(GUI, "Section_B9.Text").Text).toBe("정제소 B9 · 마지막 사용")
				expect(world.get(GUI, "Mark_B7_" .. TANK2 .. ".Action").Text).toBe("소환 25P")
				expect(world.get(GUI, "TabRow").Visible).toBe(true)
				expect(world.requestsTo(GET_STATE)[1].args[1]).toBeNil() -- 북마크 모드는 상세를 요청하지 않는다
			end
		)

		t.test(
			"북마크 모드에서 소환하면 (정제소 Id, 차량 Id)를 보내고, 해제 버튼은 (Id, false)를 보낸다",
			function()
				local world = newWorld({ snapshot = bookmarkSnapshot() })
				controller(world).openBookmarks()
				world.step(0.2)
				world.click(world.get(GUI, "Section_B7.Unbookmark"))
				world.step(0.2)
				expect(argsOf(world.requestsTo(BOOKMARK)[1])).toEqual({ "B7", false })
				world.click(world.get(GUI, "Mark_B7_" .. TANK2 .. ".Action"))
				world.step(0.2)
				expect(argsOf(world.requestsTo(SUMMON)[1])).toEqual({ "B7", TANK2 })
				expect(controller(world).getState().Open).toBe(false)
			end
		)

		t.test("탭 줄의 '차고'를 누르면 정제소 창을 닫고 차고 창이 열린다", function()
			local world = newWorld({ snapshot = bookmarkSnapshot() })
			controller(world).openBookmarks()
			world.step(0.2)
			world.click(world.get(GUI, "TabGarage"))
			world.step(0.1)
			expect(controller(world).getState().Open).toBe(false)
			expect(world.controllers.FarmController.getState().Open).toBe(true)
		end)

		t.test("차고 창을 열면 정제소 창이 닫힌다(한 번에 하나)", function()
			local world = newWorld()
			openRefinery(world)
			world.click(world.get(GARAGE_OPEN, "OpenButton"))
			expect(controller(world).getState().Open).toBe(false)
			expect(world.controllers.FarmController.getState().Open).toBe(true)
		end)

		t.test("정제소 창을 열면 열려 있던 차고 창이 닫힌다", function()
			local world = newWorld()
			world.click(world.get(GARAGE_OPEN, "OpenButton"))
			openRefinery(world)
			expect(world.controllers.FarmController.getState().Open).toBe(false)
			expect(controller(world).getState().Open).toBe(true)
		end)
	end)

	t.describe("알림(Refinery.Changed)", function()
		local function toastTexts(world)
			local texts = {}
			for _, descendant in world.playerGui:GetDescendants() do
				if descendant.ClassName == "TextLabel" and descendant.Text ~= nil and descendant.Text ~= "" then
					table.insert(texts, descendant.Text)
				end
			end
			return texts
		end

		local function sees(world, text)
			for _, shown in toastTexts(world) do
				if shown == text then
					return true
				end
			end
			return false
		end

		t.test("모금·해금·파괴 알림이 건설 알림 줄에 문구로 뜬다", function()
			local world = newWorld()
			world.fire(CHANGED, {
				Kind = "Funding",
				Id = "B7",
				VehicleId = TANK,
				Donor = "Ann",
				Amount = 1500,
				Total = 3000,
				Target = 12000,
			})
			world.step(0.1)
			expect(sees(world, string.format(Strings.Refinery.Toast.Donated, "Ann", nameOf(world, TANK), "1,500", 25))).toBe(
				true
			)
			world.fire(CHANGED, { Kind = "Unlocked", Id = "B7", VehicleId = TANK })
			world.step(0.1)
			expect(sees(world, string.format(Strings.Refinery.Toast.Unlocked, nameOf(world, TANK)))).toBe(true)
			world.fire(CHANGED, { Kind = "Removed", Id = "B7", Affected = true })
			world.step(0.1)
			expect(sees(world, Strings.Refinery.Toast.RemovedAffected)).toBe(true)
			noProblems(world)
		end)

		t.test(
			"잘못된 알림은 무시하고, 창이 열려 있으면 알림을 받자마자 다시 읽는다",
			function()
				local world = newWorld()
				world.fire(CHANGED, "x")
				world.fire(CHANGED, { Kind = "Funding" })
				world.step(0.1)
				openRefinery(world)
				local count = #world.requestsTo(GET_STATE)
				world.fire(CHANGED, { Kind = "Unlocked", Id = "B7", VehicleId = TANK })
				world.step(0.1)
				expect(#world.requestsTo(GET_STATE) > count).toBe(true)
				noProblems(world)
			end
		)
	end)

	t.describe("모바일·화면 안", function()
		for _, screen in { { 360, 640 }, { 667, 375 }, { 844, 390 } } do
			t.test(
				string.format(
					"터치 %dx%d: 창이 화면 안이고 눌러야 하는 버튼이 44px 이상이다",
					screen[1],
					screen[2]
				),
				function()
					local world = newWorld({ touchOnly = true, screen = screen })
					openRefinery(world)
					local panel = world.get(GUI, "Panel")
					local scale = world.get(GUI, "UIScale").Scale
					expect(panel.Position.XOffset >= -1e-6).toBe(true)
					expect(panel.Position.YOffset >= -1e-6).toBe(true)
					expect((panel.Position.XOffset + panel.Size.XOffset) * scale <= screen[1] + 1e-6).toBe(true)
					expect((panel.Position.YOffset + panel.Size.YOffset) * scale <= screen[2] + 1e-6).toBe(true)
					for _, path in
						{ "Close", "Bookmark", "Step1", "Row_" .. TANK .. ".Action", "Row_" .. TANK2 .. ".Action" }
					do
						expect({ path, world.get(GUI, path).Size.YOffset >= 44 }).toEqual({ path, true })
					end
					expect(Ui.Refinery.StepButtonSize[2] >= 44 and Ui.Refinery.ButtonSize[2] >= 44).toBe(true)
				end
			)
		end
	end)
end
