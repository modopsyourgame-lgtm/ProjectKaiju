--!nonstrict
-- 시험 지원 ClientWorld 의 8단계 확장 스펙: opts.base(기본 동작 불변·다른 부품을 강제하지 않음)·Base.StatusChanged 수신 흉내(fireBaseStatus)·
-- 가짜 Workspace.Map.Bases.<BaseId> Attribute(setBaseFolder)·진영 설정(setFaction)·뷰 줄 읽기(toastRows)·가짜 시계(stepClient).
-- 기지 토스트 클라이언트 시뮬레이션 스펙(client_basetoast_*)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-8.md §9.1. 서버는 serviceworld_base, 세계와 무관한 부분은 baseworld 스펙.)
-- 이 스펙은 BaseController·BaseToastView 구현에 기대지 않는다: 뷰는 손으로 만든 가짜 ScreenGui 로 대신한다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local expect = t.expect

	local REMOTE = "Base.StatusChanged"
	local HELPERS = { "baseStatusPayload", "fireBaseStatus", "setBaseFolder", "toastRows", "stepClient", "baseOpts" }
	local Names = t.load("shared/Names")

	local function newWorld(extra)
		local opts = { base = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러 대신 이벤트를 받는 구독자(world.fire 는 구독이 있어야 한다)
	local function subscribe(world)
		local received = {}
		world.net.onClientEvent(REMOTE, function(payload)
			table.insert(received, payload)
		end)
		return received
	end

	-- 뷰가 만들 모양의 가짜 ScreenGui "BaseToast": 줄 = Frame + TextLabel
	local function buildGui(world, rows)
		local gui = world.newInstance("ScreenGui")
		gui.Name = BaseWorld.GUI_NAME
		for _, row in rows do
			local frame = world.newInstance("Frame")
			frame.Name = "Row"
			frame.Visible = row.visible ~= false
			frame.BackgroundTransparency = row.transparency or 0
			local label = world.newInstance("TextLabel")
			label.Text = row.text
			label.TextTransparency = 0.25
			label.Parent = frame
			frame.Parent = gui
		end
		gui.Parent = world.playerGui
		return gui
	end

	t.describe("opts.base 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("8단계 도우미가 없다(다른 부품만 켠 세계 포함)", function()
			for _, opts in { {}, { monster = true }, { vehicle = true }, { base = false } } do
				local world = ClientWorld.new(opts)
				for _, key in HELPERS do
					expect(world[key]).toBeNil()
				end
			end
		end)
	end)

	t.describe("opts.base 는 다른 부품을 강제로 켜지 않는다", function()
		t.test("도우미가 있고 5a 괴수·6b 투사체 도우미는 없다", function()
			local world = newWorld()
			for _, key in HELPERS do
				expect(world[key]).never.toBeNil()
			end
			expect(world.addLocalMonster).toBeNil()
			expect(world.addDrivenVehicle).toBeNil()
		end)

		t.test("다른 부품과 함께 켜도 된다(5b 의 setFaction 은 그대로)", function()
			local plain = newWorld({ detectflight = true })
			local before = plain.setFaction
			expect(type(before)).toBe("function")
			plain.setFaction("Military")
			expect(plain.player:GetAttribute(Names.Attr.Faction)).toBe("Military")
		end)
	end)

	t.describe("서버 이벤트 흉내: fireBaseStatus·baseStatusPayload", function()
		t.test("fireBaseStatus 는 Base.StatusChanged 구독자에게 페이로드를 그대로 준다", function()
			local world = newWorld()
			local received = subscribe(world)
			local payload = { BaseId = "BaseA", Event = "Rebuilt", RebuildAt = 0, ServerTime = 5 }
			world.fireBaseStatus(payload)
			expect(#received).toBe(1)
			expect(rawequal(received[1], payload)).toBe(true)
		end)

		t.test("구독하지 않았으면 시험 오류", function()
			local world = newWorld()
			expect(function()
				world.fireBaseStatus({})
			end).toThrow("구독하지 않은")
		end)

		t.test("baseStatusPayload: 기본값(지상 기지·반파·지금 서버 시각)과 덮어쓰기", function()
			local world = newWorld()
			local payload = world.baseStatusPayload()
			expect(payload.BaseId).toBe(BaseWorld.IDS.Ground)
			expect(payload.Event).toBe(Names.BaseEvent.HalfDestroyed)
			expect(payload.RebuildAt).toBe(0)
			expect(payload.ServerTime).toBe(world.serverTime())
			local custom = world.baseStatusPayload({ BaseId = "X", Event = "Rebuilt", RebuildAt = 9, ServerTime = 3 })
			expect(custom).toEqual({ BaseId = "X", Event = "Rebuilt", RebuildAt = 9, ServerTime = 3 })
		end)

		t.test("리모트 이름은 Names.Remote.BaseStatusChanged 와 같다", function()
			expect(BaseWorld.REMOTE_STATUS).toBe(Names.Remote.BaseStatusChanged)
			expect(REMOTE).toBe(Names.Remote.BaseStatusChanged)
		end)
	end)

	t.describe("setBaseFolder: 가짜 Workspace.Map.Bases.<BaseId>", function()
		t.test("폴더를 만들고 Attribute 를 쓴다(같은 기지를 다시 부르면 같은 폴더)", function()
			local world = newWorld()
			local folder = world.setBaseFolder("BaseA", { BaseState = "HalfDestroyed", BaseRebuildAt = 123 })
			local found = world.workspace:FindFirstChild("Map"):FindFirstChild("Bases"):FindFirstChild("BaseA")
			expect(folder).toBe(found)
			expect(found:GetAttribute(Names.Attr.BaseState)).toBe("HalfDestroyed")
			expect(found:GetAttribute(Names.Attr.BaseRebuildAt)).toBe(123)
			expect(world.setBaseFolder("BaseA", { BaseState = "Intact" })).toBe(found)
			expect(found:GetAttribute(Names.Attr.BaseState)).toBe("Intact")
			expect(found:GetAttribute(Names.Attr.BaseRebuildAt)).toBe(123) -- 안 준 값은 그대로
			expect(#world.workspace:FindFirstChild("Map"):FindFirstChild("Bases"):GetChildren()).toBe(1)
		end)

		t.test("기지 여러 곳·속성 없이 부르기·시간제한 있는 WaitForChild 로 찾힌다", function()
			local world = newWorld()
			world.setBaseFolder("BaseA")
			world.setBaseFolder("BaseB", { BaseState = "Intact" })
			local map = world.workspace:WaitForChild("Map", 1)
			expect(map).never.toBeNil()
			expect(#map:WaitForChild("Bases", 1):GetChildren()).toBe(2)
		end)

		t.test("Attribute 변경 시그널이 간다(구독자가 새 값을 읽는다)", function()
			local world = newWorld()
			local folder = world.setBaseFolder("BaseA")
			folder:GetAttributeChangedSignal(Names.Attr.BaseState):Connect(function()
				world.workspace:SetAttribute("Seen", folder:GetAttribute(Names.Attr.BaseState))
			end)
			world.setBaseFolder("BaseA", { BaseState = "HalfDestroyed" })
			expect(world.workspace:GetAttribute("Seen")).toBe("HalfDestroyed")
		end)
	end)

	t.describe("setFaction·stepClient", function()
		t.test("setFaction 은 내 Player Attribute Faction 을 쓰고 변경 시그널이 간다", function()
			local world = newWorld()
			local seen = {}
			world.player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
				table.insert(seen, world.player:GetAttribute(Names.Attr.Faction))
			end)
			world.setFaction("Military")
			world.setFaction("Civilian")
			expect(seen).toEqual({ "Military", "Civilian" })
		end)

		t.test("stepClient(초) 는 가짜 시계와 Heartbeat 를 흘린다(걸음 선택)", function()
			local world = newWorld()
			local beats = 0
			world.heartbeat:Connect(function()
				beats += 1
			end)
			local start = world.now
			world.stepClient(1)
			expect(world.now - start).toBeNear(1, 1e-9)
			expect(beats).toBe(10) -- 기본 걸음 0.1
			world.stepClient(1, 0.5)
			expect(beats).toBe(12)
		end)
	end)

	t.describe("toastRows: 뷰에 보이는 줄", function()
		t.test("뷰가 없으면 빈 목록", function()
			local world = newWorld()
			expect(#world.toastRows()).toBe(0)
		end)

		t.test("줄마다 글자·프레임·라벨·투명도가 그려진 순서로 나온다", function()
			local world = newWorld()
			local gui = buildGui(world, {
				{ text = "기지 A 반파 — 30분 뒤 재건", transparency = 0.1 },
				{ text = "기지 B 재건 완료" },
			})
			local rows = world.toastRows()
			expect(#rows).toBe(2)
			expect(rows[1].Text).toBe("기지 A 반파 — 30분 뒤 재건")
			expect(rows[2].Text).toBe("기지 B 재건 완료")
			expect(rows[1].BackgroundTransparency).toBe(0.1)
			expect(rows[1].TextTransparency).toBe(0.25)
			expect(rows[1].Frame.Parent).toBe(gui)
			expect(rows[1].Label.Parent).toBe(rows[1].Frame)
		end)

		t.test("Visible = false 인 줄은 빠진다(includeHidden = true 면 포함)", function()
			local world = newWorld()
			buildGui(world, { { text = "보임" }, { text = "숨김", visible = false } })
			expect(#world.toastRows()).toBe(1)
			expect(world.toastRows()[1].Text).toBe("보임")
			expect(#world.toastRows({ includeHidden = true })).toBe(2)
		end)

		t.test("TextLabel 이 없는 Frame(배경만)은 줄이 아니다", function()
			local world = newWorld()
			local gui = buildGui(world, { { text = "줄" } })
			local decor = world.newInstance("Frame")
			decor.Parent = gui
			expect(#world.toastRows()).toBe(1)
		end)
	end)
end
