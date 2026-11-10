--!nonstrict
-- 시험 지원 ClientWorld 의 11단계 확장 스펙: opts.radio 가 기본 동작을 바꾸지 않는지 · 가짜 TextChatService(RBXGeneral·채널 추가/삭제·TargetTextChannel) ·
-- 가짜 StarterGui:SetCore(기록·실패 주입) · Radio.GetState/Tune/JoinClanChannel/SetTarget 가짜 응답 · radioSnapshot 이 RadioUiState.parseSnapshot 을 통과하는지 ·
-- Radio.State 수신 · Radio.Transmit 기록 · 내 Player Attribute. 계약: docs/stages/stage-11.md §9.1. 이 스펙은 RadioController 구현에 기대지 않는다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local Radio = t.load("shared/Config/Radio")
	local Access = t.load("shared/Data/RadioAccess")
	local RadioUiState = t.load("shared/Logic/RadioUiState")

	local HELPERS = string.split(
		"radioOpts chat radioSnapshot setRadioSnapshot setRadioResult fireRadioState radioTransmits setRadioFaction setRadioPhase",
		" "
	)

	local function newWorld()
		return ClientWorld.new({ radio = true })
	end

	t.describe("opts.radio 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("무전 도우미와 가짜 서비스가 없다", function()
			local world = ClientWorld.new({})
			for _, name in HELPERS do
				expect(world[name]).toBeNil()
			end
			expect(world.server["Radio.GetState"]).toBeNil()
		end)

		t.test("옵션 표는 그대로 world.radioOpts 가 되고 다른 부품은 켜지지 않는다", function()
			local given = { a = 1 }
			local world = ClientWorld.new({ radio = given })
			expect(world.radioOpts).toBe(given)
			expect(world.vehicleSnapshot).toBeNil()
			expect(world.farmOpts).toBeNil()
		end)
	end)

	t.describe("가짜 TextChatService", function()
		t.test("RBXGeneral 채널과 ChatInputBarConfiguration 이 있고 처음 대상은 RBXGeneral", function()
			local world = newWorld()
			local service = world.game:GetService("TextChatService")
			local general = service:FindFirstChild("RBXGeneral")
			expect(general.ClassName).toBe("TextChannel")
			expect(service:FindFirstChildOfClass("ChatInputBarConfiguration").ClassName).toBe(
				"ChatInputBarConfiguration"
			)
			expect(world.chat.target()).toBe(general)
			expect(world.chat.targetName()).toBe("RBXGeneral")
			expect(world.chat.targetSets()).toBe(0)
		end)

		t.test(
			"addChannel: 서버 채널이 복제된 것처럼 TextChatService 아래에 생기고 ChildAdded 가 불린다",
			function()
				local world = newWorld()
				local service = world.game:GetService("TextChatService")
				local seen = {}
				service.ChildAdded:Connect(function(child)
					table.insert(seen, child.Name)
				end)
				local channel = world.chat.addChannel("RadioFreq_300")
				expect(service:FindFirstChild("RadioFreq_300")).toBe(channel)
				expect(world.chat.channel("RadioFreq_300")).toBe(channel)
				expect(seen).toEqual({ "RadioFreq_300" })
				expect(world.chat.addChannel("RadioFreq_300")).toBe(channel) -- 이미 있으면 그것
				world.chat.removeChannel("RadioFreq_300")
				expect(world.chat.channel("RadioFreq_300")).toBeNil()
				world.chat.removeChannel("없는 채널") -- 없어도 안전
			end
		)

		t.test(
			"TargetTextChannel 을 바꾸면 target()·targetName()·targetSets() 가 따라간다(같은 값은 센 횟수에 안 든다)",
			function()
				local world = newWorld()
				local service = world.game:GetService("TextChatService")
				local config = service:FindFirstChildOfClass("ChatInputBarConfiguration")
				local channel = world.chat.addChannel("RadioFreq_300")
				config.TargetTextChannel = channel
				config.TargetTextChannel = channel
				expect(world.chat.target()).toBe(channel)
				expect(world.chat.targetName()).toBe("RadioFreq_300")
				expect(world.chat.targetSets()).toBe(1)
			end
		)
	end)

	t.describe("가짜 StarterGui:SetCore", function()
		t.test("호출을 기록하고 failSetCore 는 그 횟수만큼 오류를 낸다", function()
			local world = newWorld()
			local gui = world.game:GetService("StarterGui")
			gui:SetCore("SendNotification", { Title = "무전", Text = "a" })
			expect(world.chat.notifications()).toEqual({
				{ Name = "SendNotification", Value = { Title = "무전", Text = "a" } },
			})
			world.chat.failSetCore(2, "코어 준비 전")
			for _ = 1, 2 do
				expect(function()
					gui:SetCore("SendNotification", {})
				end).toThrow("코어 준비 전")
			end
			gui:SetCore("SendNotification", { Title = "무전", Text = "b" })
			expect(#world.chat.notifications()).toBe(2)
		end)
	end)

	t.describe("Radio.* 가짜 서버 응답", function()
		t.test(
			"radioSnapshot: 기본은 유효한 민간인 스냅샷이고 RadioUiState.parseSnapshot 을 통과한다",
			function()
				local world = newWorld()
				local snapshot = world.radioSnapshot()
				expect(snapshot.Seq).toBe(1)
				expect(snapshot.Faction).toBe("Civilian")
				expect(snapshot.Mode).toBe("Tunable")
				expect(snapshot.Voice).toBe("Yes")
				expect(RadioUiState.parseSnapshot(Radio, Access, snapshot)).never.toBeNil()
				local military = world.radioSnapshot({
					Faction = "Military",
					Frequency = Radio.Frequency.Military,
					FrequencyCount = 4,
					Target = "Frequency",
				})
				expect(military.Mode).toBe("Fixed")
				expect(RadioUiState.parseSnapshot(Radio, Access, military)).never.toBeNil()
				-- 덮어쓴 필드가 그대로 들어간다(잘못된 값도 시험할 수 있다)
				expect(RadioUiState.parseSnapshot(Radio, Access, world.radioSnapshot({ Voice = "Maybe" }))).toBeNil()
			end
		)

		t.test(
			"radioSnapshot: Seq 를 생략하면 지금까지 번호 + 1, 번호는 줄어들지 않는다",
			function()
				local world = newWorld()
				expect(world.radioSnapshot().Seq).toBe(1)
				expect(world.radioSnapshot().Seq).toBe(2)
				expect(world.radioSnapshot({ Seq = 10 }).Seq).toBe(10)
				expect(world.radioSnapshot().Seq).toBe(11)
				expect(world.radioSnapshot({ Seq = 3 }).Seq).toBe(3)
				expect(world.radioSnapshot().Seq).toBe(12)
			end
		)

		t.test("Radio.GetState: 기본은 호출마다 새 스냅샷 · 표 · 함수 · false(nil 응답)", function()
			local world = newWorld()
			local call = world.server[Names.Remote.RadioGetState]
			expect(call().Seq).toBe(1)
			expect(call().Seq).toBe(2)
			local fixed = world.radioSnapshot({ Seq = 50, Frequency = 300 })
			world.setRadioSnapshot(fixed)
			expect(call()).toBe(fixed)
			world.setRadioSnapshot(function()
				return { Seq = 99 }
			end)
			expect(call().Seq).toBe(99)
			world.setRadioSnapshot(false)
			expect(call()).toBeNil()
			world.setRadioSnapshot(nil)
			expect(call().Seq).toBe(51)
		end)

		t.test(
			"Tune·JoinClanChannel·SetTarget 기본 응답은 (true, Ok) 이고 setRadioResult 로 바꾼다",
			function()
				local world = newWorld()
				for _, name in { Names.Remote.RadioTune, Names.Remote.RadioJoinClan, Names.Remote.RadioSetTarget } do
					expect({ world.server[name]() }).toEqual({ true, "Ok" })
				end
				world.setRadioResult("Tune", false, "Reserved")
				world.setRadioResult("RadioJoinClan", false, "NoClan")
				world.setRadioResult("Radio.SetTarget", false, "NoTarget")
				expect({ world.server[Names.Remote.RadioTune]() }).toEqual({ false, "Reserved" })
				expect({ world.server[Names.Remote.RadioJoinClan]() }).toEqual({ false, "NoClan" })
				expect({ world.server[Names.Remote.RadioSetTarget]() }).toEqual({ false, "NoTarget" })
				expect(function()
					world.setRadioResult("Transmit", true, "Ok")
				end).toThrow("Tune")
			end
		)

		t.test(
			"world.server 에 직접 넣은 함수가 우선하고 요청은 world.requestsTo 에 남는다",
			function()
				local world = newWorld()
				world.server[Names.Remote.RadioTune] = function(frequency)
					return frequency == 300, "Custom"
				end
				expect({ world.net.invokeServer(Names.Remote.RadioTune, 300) }).toEqual({ true, "Custom" })
				expect(#world.requestsTo(Names.Remote.RadioTune)).toBe(1)
				expect(world.server["Unknown.Remote"]).toBeNil()
			end
		)
	end)

	t.describe("서버 → 클라이언트·클라이언트 → 서버", function()
		t.test(
			"fireRadioState 는 구독자에게 페이로드를 준다(구독이 없으면 시험 오류)",
			function()
				local world = newWorld()
				expect(function()
					world.fireRadioState({ Seq = 1 })
				end).toThrow("구독하지 않은")
				local received = {}
				world.net.onClientEvent(Names.Remote.RadioState, function(payload)
					table.insert(received, payload)
				end)
				world.fireRadioState(world.radioSnapshot({ Seq = 7 }))
				expect(#received).toBe(1)
				expect(received[1].Seq).toBe(7)
			end
		)

		t.test(
			"radioTransmits 는 Net.fireServer(Radio.Transmit) 로 보낸 불리언을 순서대로 돌려준다",
			function()
				local world = newWorld()
				world.net.fireServer(Names.Remote.RadioTransmit, true)
				world.net.fireServer(Names.Remote.RadioTransmit, false)
				expect(world.radioTransmits()).toEqual({ true, false })
			end
		)

		t.test("setRadioFaction·setRadioPhase 는 내 Player Attribute 를 바꾼다", function()
			local world = newWorld()
			world.setRadioFaction("Military")
			world.setRadioPhase("Alive")
			expect(world.player:GetAttribute(Names.Attr.Faction)).toBe("Military")
			expect(world.player:GetAttribute(Names.Attr.SpawnPhase)).toBe("Alive")
			world.setRadioFaction(nil)
			expect(world.player:GetAttribute(Names.Attr.Faction)).toBeNil()
		end)
	end)
end
