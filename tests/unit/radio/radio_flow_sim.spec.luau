--!nonstrict
-- 11단계 무전 통합 시나리오 시뮬레이션 스펙: 진짜 RadioService(서버 가짜 세계, ServiceWorld)와 진짜 RadioController(클라이언트 가짜 세계, ClientWorld)를 시험 코드가 잇는다.
-- 잇는 방법(네트워크 흉내): 클라이언트의 Radio.GetState·Tune·JoinClanChannel·SetTarget 호출 = 서버의 world.radioCall, 클라이언트의 Radio.Transmit = 서버의 world.radioFire,
--   서버가 본인에게 쏜 Radio.State = 클라이언트의 world.fireRadioState, 서버가 만든 TextChannel = 클라이언트의 world.chat.addChannel(복제), 서버의 진영·스폰 단계 = 클라이언트 내 Player Attribute.
-- 사양: "군대는 공용 군 주파수에 자동 참가한다. 민간인은 주파수 번호를 맞춰야 대화할 수 있다." / "클랜 하위 채널은 클랜 섹션 규칙을 따른다." / "송신 키를 누르는 동안만 같은 주파수 전원에게 ..." /
--   "서버 권한": 클라이언트가 보내는 것은 번호·채널 ID·대상 종류·키 눌림뿐이고 멤버십·청취자·송신 상태는 서버가 정한다.
-- 시나리오: 군인(자동 참가·길게 눌러 송신·사망) / 민간인(패널로 번호 맞추기·채팅 대상 전환·끊기·군 번호 거절) / 클랜원(채널 참가·대상 선택·클랜원만 들림).
-- 확인하지 못하는 것: 실제 음성 전달·엔진 채팅·터치(게시 후 계정 2개 확인, PROGRESS.md 의 사용자 직접 확인 목록).
local ServiceWorld = require("../../support/ServiceWorld")
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Radio = t.load("shared/Config/Radio")
	local Strings = t.load("shared/Config/Strings")
	local ClanConfig = t.load("shared/Config/Clan")
	local Names = t.load("shared/Names")

	local FREQ = Radio.Frequency
	local TEXT = Strings.Radio
	local REMOTE = Names.Remote
	local STEP = 0.25
	local HOLD = Radio.Client.TouchHoldSeconds

	local function newServer(withClan)
		local services = { "FactionService", "RelationService", "RadioService" }
		if withClan then
			services = { "DataService", "FactionService", "RelationService", "ClanService", "RadioService" }
		end
		local world = ServiceWorld.new({
			config = {
				Clan = function(c)
					c.SubchannelsEnabled = true
				end,
			},
			services = services,
			combat = { fakes = { "SpawnService" } },
			radio = true,
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.advance(1)
		return world
	end

	-- 서버에 접속(프로필 로드를 기다림) → 진영 선택 → 살아 있음
	local function join(world, name, faction)
		local player = world.addPlayer(name)
		local data = world.Services.DataService
		if data ~= nil then
			for _ = 1, 400 do
				if data.isLoaded(player) then
					break
				end
				world.advance(STEP)
			end
		end
		if faction ~= nil then
			expect((world.select(player, faction))).toBe(true)
			world.Services.SpawnService.setPhase(player, "Alive")
		end
		return player
	end

	-- 서버의 어느 한 플레이어를 이 컴퓨터의 로컬 플레이어로 삼는 클라이언트 세계를 만들어 서버와 잇는다.
	local function attach(server, player, o)
		o = o or {}
		local client = ClientWorld.new({
			controllers = { "RadioController" },
			radio = true,
			projectile = true,
			screen = o.touch and { 360, 640 } or { 1280, 720 },
			touchOnly = o.touch,
		})
		client.player.UserId = player.UserId
		local link = { server = server, player = player, client = client, pushed = 0 }

		-- 서버가 정한 것을 클라이언트로 복제한다: 진영·단계 Attribute, TextChannel, Radio.State
		function link.sync()
			local faction = server.Services.FactionService.getFaction(player)
			client.setRadioFaction(faction)
			client.setRadioPhase(server.Services.SpawnService.getPhase(player))
			local alive = {}
			for _, channel in server.text.channels() do
				alive[channel.Name] = true
				client.chat.addChannel(channel.Name)
			end
			for _, child in client.game:GetService("TextChatService"):GetChildren() do
				if child.ClassName == "TextChannel" and child.Name ~= "RBXGeneral" and not alive[child.Name] then
					client.chat.removeChannel(child.Name)
				end
			end
			local states = server.radioStates(player)
			if client.clientEvents == nil or client.clientEvents[REMOTE.RadioState] ~= nil then
				for index = link.pushed + 1, #states do
					client.fireRadioState(states[index])
				end
				link.pushed = #states
			end
		end

		-- 서버 시계와 클라이언트 시계를 함께 흘린다
		function link.settle(seconds)
			local elapsed = 0
			while elapsed < seconds - 1e-9 do
				server.advance(STEP)
				link.sync()
				client.step(STEP)
				elapsed += STEP
			end
		end

		for _, remote in { REMOTE.RadioGetState, REMOTE.RadioTune, REMOTE.RadioJoinClan, REMOTE.RadioSetTarget } do
			client.server[remote] = function(...)
				return server.radioCall(player, remote, ...)
			end
		end
		client.serverEvents[REMOTE.RadioTransmit] = function(active)
			server.radioFire(player, REMOTE.RadioTransmit, active)
		end

		link.sync()
		link.pushed = #server.radioStates(player)
		client.boot()
		link.settle(1)
		return link
	end

	local function button(link)
		return link.client.get("RadioButton", "Button")
	end

	local function click(link, path)
		link.client.click(link.client.get("RadioPanel", path))
		link.settle(STEP * 2)
	end

	local function pressHold(link)
		local input = link.client.pressButton(button(link))
		link.client.step(HOLD + 0.2)
		link.settle(STEP * 2)
		return input
	end

	local function release(link, input)
		link.client.releaseButton(button(link), input)
		link.settle(STEP * 2)
	end

	local function radio(server)
		return server.Services.RadioService
	end

	local function channelNameOf(frequency)
		return Radio.Text.FrequencyNamePrefix .. frequency
	end

	-- 음성 준비(마이크 + 자격 조회가 끝나 스냅샷이 Yes)
	local function voiceReady(link)
		link.server.voice.addMic(link.player)
		link.settle(Radio.Service.TickInterval * 4 + 2)
	end

	t.describe("군인: 자동 참가 · 길게 눌러 송신 · 사망", function()
		t.test(
			"군대를 고르면 군 공용 주파수에 자동 참가하고 클라이언트 버튼이 군 주파수 글자로 보인다",
			function()
				local server = newServer()
				local one = join(server, "S1", "Military")
				local link = attach(server, one)
				expect(button(link).Visible).toBe(true)
				expect(button(link).Text).toBe(string.format(TEXT.ButtonTextPc, FREQ.Military))
				expect(radio(server).getFrequency(one)).toBe(FREQ.Military)
				expect(server.text.membersOf(channelNameOf(FREQ.Military))).toEqual({ one.UserId })
				-- 패널: 고정 주파수라 튜닝 칸이 없다
				link.client.input.tap(Radio.Client.PanelKey)
				expect(link.client.get("RadioPanel", "TuneRow").Visible).toBe(false)
				expect(link.client.get("RadioPanel", "FreqText").Text).toBe(
					string.format(TEXT.FrequencyFixed, FREQ.Military)
				)
			end
		)

		t.test(
			"길게 누르는 동안만 같은 주파수의 다른 군인에게 들리고(본인 제외), 떼면 사라진다",
			function()
				local server = newServer()
				local talker, listener, other =
					join(server, "T", "Military"), join(server, "L", "Military"), join(server, "C", "Civilian")
				local link = attach(server, talker)
				server.voice.addMic(listener)
				voiceReady(link)
				expect(button(link).Text).toBe(string.format(TEXT.ButtonTextPc, FREQ.Military)) -- 음성 자격 확인됨: 텍스트 전용 글자가 아니다
				expect(server.audio.audibleTo(listener.UserId)).toEqual({})
				local input = pressHold(link)
				expect(radio(server).isTransmitting(talker)).toBe(true)
				expect(server.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
				expect(server.audio.audibleTo(talker.UserId)).toEqual({}) -- 본인 제외
				expect(server.audio.audibleTo(other.UserId)).toEqual({}) -- 다른 진영은 못 듣는다
				expect(button(link).Text).toBe(TEXT.ButtonTalking) -- 서버가 알려 준 Transmitting 이 버튼에 보인다
				release(link, input)
				expect(radio(server).isTransmitting(talker)).toBe(false)
				expect(server.audio.audibleTo(listener.UserId)).toEqual({})
				expect(button(link).Text).toBe(string.format(TEXT.ButtonTextPc, FREQ.Military))
			end
		)

		t.test("PC 송신 키(Z)도 같다: 누르는 동안만 송신", function()
			local server = newServer()
			local talker, listener = join(server, "T", "Military"), join(server, "L", "Military")
			local link = attach(server, talker)
			server.voice.addMic(listener)
			voiceReady(link)
			link.client.input.press(Radio.Client.TalkKey)
			link.settle(STEP * 2)
			expect(radio(server).isTransmitting(talker)).toBe(true)
			expect(server.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
			link.client.input.release(Radio.Client.TalkKey)
			link.settle(STEP * 2)
			expect(radio(server).isTransmitting(talker)).toBe(false)
		end)

		t.test(
			"음성 자격이 없으면 텍스트 무전만: 버튼 글자가 바뀌고 송신 요청은 서버가 거절하며 안내가 온다",
			function()
				local server = newServer()
				local talker = join(server, "T", "Military")
				server.voice.setEnabled(talker.UserId, false)
				local link = attach(server, talker)
				voiceReady(link)
				expect(button(link).Text).toBe(TEXT.ButtonNoVoice)
				link.client.input.press(Radio.Client.TalkKey)
				link.settle(STEP * 2)
				expect(radio(server).isTransmitting(talker)).toBe(false) -- 서버가 거절(클라이언트의 의도는 의도일 뿐)
				expect(#link.client.chat.notifications() >= 1).toBe(true)
				expect(link.client.chat.notifications()[1].Value.Text).toBe(TEXT.Results.NoVoice)
				expect(server.text.membersOf(channelNameOf(FREQ.Military))).toEqual({ talker.UserId }) -- 텍스트 멤버십은 정상
			end
		)

		t.test(
			"송신 중 사망하면 서버가 송신을 끊고 버튼이 숨으며 클라이언트도 송신 의도를 거둔다",
			function()
				local server = newServer()
				local talker, listener = join(server, "T", "Military"), join(server, "L", "Military")
				local link = attach(server, talker)
				server.voice.addMic(listener)
				voiceReady(link)
				pressHold(link)
				expect(radio(server).isTransmitting(talker)).toBe(true)
				server.Services.SpawnService.setPhase(talker, "Dead")
				link.settle(STEP * 2)
				expect(button(link).Visible).toBe(false)
				expect(link.client.radioTransmits()).toEqual({ true, false })
				expect(radio(server).isTransmitting(talker)).toBe(false)
				expect(server.audio.audibleTo(listener.UserId)).toEqual({})
			end
		)
	end)

	t.describe("민간인: 패널로 번호 맞추기 · 채팅 대상 · 끊기", function()
		t.test(
			"처음에는 채널이 없고(버튼은 '채널 없음'), + 로 시작 번호를 맞추면 같은 번호끼리만 대화한다",
			function()
				local server = newServer()
				local me, friend, stranger =
					join(server, "Me", "Civilian"), join(server, "F", "Civilian"), join(server, "X", "Civilian")
				local link = attach(server, me)
				expect(button(link).Visible).toBe(true)
				expect(radio(server).getFrequency(me)).toBeNil()
				expect(#server.text.channels()).toBe(0)
				link.client.input.tap(Radio.Client.PanelKey)
				click(link, "TuneUp")
				expect(radio(server).getFrequency(me)).toBe(FREQ.CivilianStart)
				expect(link.client.get("RadioPanel", "FreqText").Text).toBe(
					string.format(TEXT.FrequencyTuned, FREQ.CivilianStart)
				)
				expect(link.client.get("RadioPanel", "Message").Text).toBe(TEXT.OkTuned)
				radio(server).tune(friend, FREQ.CivilianStart)
				radio(server).tune(stranger, FREQ.CivilianStart + 5)
				link.settle(STEP * 4)
				expect(server.text.membersOf(channelNameOf(FREQ.CivilianStart))).toEqual({ me.UserId, friend.UserId })
				expect(link.client.get("RadioPanel", "CountText").Text).toBe(string.format(TEXT.MemberCount, 2)) -- 인원 수만 보이고 다른 사람은 모른다
			end
		)

		t.test(
			"번호 입력 칸 → 맞추기: 군 번호는 서버가 거절(Reserved)하고, 유효한 번호는 맞춘다",
			function()
				local server = newServer()
				local me = join(server, "Me", "Civilian")
				local link = attach(server, me)
				link.client.input.tap(Radio.Client.PanelKey)
				local box = link.client.get("RadioPanel", "TuneInput")
				box.Text = tostring(FREQ.Military)
				link.client.flush()
				click(link, "TuneSet")
				expect(radio(server).getFrequency(me)).toBeNil()
				expect(link.client.get("RadioPanel", "Message").Text).toBe(TEXT.Results.Reserved)
				box.Text = "412"
				link.client.flush()
				click(link, "TuneSet")
				expect(radio(server).getFrequency(me)).toBe(412)
				expect(server.text.membersOf(channelNameOf(412))).toEqual({ me.UserId })
			end
		)

		t.test(
			"채팅 대상 '무전 채팅': 서버가 만든 채널이 복제되면 입력창이 그 채널로, 끊으면 일반 채팅으로 돌아간다",
			function()
				local server = newServer()
				local me = join(server, "Me", "Civilian")
				local link = attach(server, me)
				link.client.input.tap(Radio.Client.PanelKey)
				click(link, "TuneUp")
				click(link, "Chat_Radio")
				expect(link.client.chat.targetName()).toBe(channelNameOf(FREQ.CivilianStart))
				click(link, "TuneLeave")
				expect(radio(server).getFrequency(me)).toBeNil()
				expect(link.client.chat.targetName()).toBe("RBXGeneral")
				expect(link.client.controllers.RadioController.getState().ChatMode).toBe("General")
			end
		)

		t.test(
			"진영을 군대로 바꾸면 서버가 정리하고 클라이언트 버튼·패널이 군인 모습으로 바뀐다",
			function()
				local server = newServer()
				local me = join(server, "Me", "Civilian")
				local link = attach(server, me)
				link.client.input.tap(Radio.Client.PanelKey)
				click(link, "TuneUp")
				expect(radio(server).getFrequency(me)).toBe(FREQ.CivilianStart)
				expect((server.select(me, "Military"))).toBe(true)
				server.Services.SpawnService.setPhase(me, "Alive")
				link.settle(1)
				expect(radio(server).getFrequency(me)).toBe(FREQ.Military)
				expect(server.text.membersOf(channelNameOf(FREQ.CivilianStart))).toEqual({})
				expect(button(link).Text).toBe(string.format(TEXT.ButtonTextPc, FREQ.Military))
			end
		)

		t.test(
			"괴수는 서버가 스냅샷을 주지 않아(nil) 무전 버튼이 없고 요청은 WrongFaction",
			function()
				local server = newServer()
				local monster = join(server, "M", "Monster")
				local link = attach(server, monster)
				expect(button(link).Visible).toBe(false)
				expect({ server.radioCall(monster, "Tune", 300) }).toEqual({ false, "WrongFaction" })
			end
		)
	end)

	t.describe("클랜원: 하위 채널 참가 · 대상 선택 · 클랜원만 들림", function()
		local function clanOf(server, owner, member)
			local now = server.Services.ClanService
			server.advance(ClanConfig.CreateCooldown + 1)
			expect((select(2, server.clanCall(owner, "Create", "Civilian", "무전반")))).toBe("Ok")
			local clanId = now.getClanId(owner, "Civilian")
			server.advance(2)
			expect((select(2, server.clanCall(owner, "AddChannel", "Civilian", "작전")))).toBe("Ok")
			server.advance(2)
			expect((select(2, server.clanCall(member, "Join", "Civilian", clanId)))).toBe("Ok")
			server.advance(2)
			return clanId, now.getChannels(clanId)[1].Id
		end

		t.test(
			"채널에 참가해 송신 대상을 클랜 채널로 바꾸면 같은 클랜원에게만 들리고 외부인은 못 들어온다",
			function()
				local server = newServer(true)
				local owner, member = join(server, "O", "Civilian"), join(server, "Mb", "Civilian")
				local outsider = join(server, "X", "Civilian")
				local _, channelId = clanOf(server, owner, member)
				local link = attach(server, owner)
				voiceReady(link)
				server.voice.addMic(member)
				server.voice.addMic(outsider)
				radio(server).tune(outsider, FREQ.CivilianStart)
				link.settle(1)
				link.client.input.tap(Radio.Client.PanelKey)
				expect(link.client.get("RadioPanel", "Clan_" .. channelId .. ".Name").Text).toBe("작전")
				click(link, "Clan_" .. channelId .. ".Action") -- 참가
				expect(radio(server).getClanChannel(owner)).toEqual({
					ClanId = radio(server).getClanChannel(owner).ClanId,
					ChannelId = channelId,
				})
				click(link, "Target_Clan") -- 송신 대상 = 클랜 채널
				expect(link.client.get("RadioPanel", "Message").Text).toBe(TEXT.OkTarget)
				expect(radio(server).getTarget(owner)).toBe(
					string.format("C:%s/%s", radio(server).getClanChannel(owner).ClanId, channelId)
				)
				-- 클랜원도 같은 채널에 참가
				expect({ radio(server).joinClanChannel(member, channelId) }).toEqual({ true, "Ok" })
				-- 외부인은 클랜 채널에 들어갈 수 없다(서버 판정)
				expect({ radio(server).joinClanChannel(outsider, channelId) }).toEqual({ false, "NoClan" })
				link.client.input.tap(Radio.Client.PanelKey) -- 패널 닫기
				radio(server).setTarget(member, "Clan")
				link.settle(1)
				local input = pressHold(link)
				expect(radio(server).isTransmitting(owner)).toBe(true)
				expect(server.audio.audibleTo(member.UserId)).toEqual({ owner.UserId })
				expect(server.audio.audibleTo(outsider.UserId)).toEqual({})
				release(link, input)
				expect(server.audio.audibleTo(member.UserId)).toEqual({})
			end
		)

		t.test(
			"채널 나가기: 요청은 인자 없음, 서버 장부에서 빠지고 패널 줄이 '참가' 로 돌아온다",
			function()
				local server = newServer(true)
				local owner, member = join(server, "O", "Civilian"), join(server, "Mb", "Civilian")
				local _, channelId = clanOf(server, owner, member)
				local link = attach(server, owner)
				link.client.input.tap(Radio.Client.PanelKey)
				click(link, "Clan_" .. channelId .. ".Action")
				expect(radio(server).getClanChannel(owner)).never.toBeNil()
				expect(link.client.get("RadioPanel", "Clan_" .. channelId .. ".Action").Text).toBe(TEXT.ClanLeave)
				click(link, "Clan_" .. channelId .. ".Action")
				expect(radio(server).getClanChannel(owner)).toBeNil()
				expect(link.client.get("RadioPanel", "Clan_" .. channelId .. ".Action").Text).toBe(TEXT.ClanJoin)
				expect(link.client.get("RadioPanel", "Message").Text).toBe(TEXT.OkClanLeft)
			end
		)
	end)
end
