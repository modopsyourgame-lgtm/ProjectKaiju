--!nonstrict
-- 시험 지원 RadioWorld(서버 부품) 스펙: 가짜 TextChatService·TextChannel(AddUserAsync 의미·주입·Destroy)·VoiceChatService(사용자별 결과·지연·오류)·
-- 오디오 객체 그래프(audibleTo)·리모트 도우미(radioCall/radioFire/radioStates/stepRadio)가 약속대로 도는지 본다. 계약: docs/stages/stage-11.md §9.1.
-- 무전 서버 시뮬레이션 스펙(radioservice_*)이 이 훅을 믿고 쓰므로 훅 자체를 먼저 시험한다. 이 스펙은 RadioService 구현에 기대지 않는다(리모트는 손으로 만든다).
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect
	local Names = t.load("shared/Names")
	local RadioWorld = require("../../support/RadioWorld")

	local function newWorld(extra)
		local opts = { radio = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		return world
	end

	-- 서비스가 하는 것처럼 Instance.new 로 채널을 만들고 TextChatService 아래에 둔다
	local function newChannel(world, name)
		local channel = world.InstanceLib.new("TextChannel")
		channel.Name = name
		channel.Parent = world.TextChatService
		return channel
	end

	-- 비동기로 AddUserAsync 를 부른다(지연이 있으면 시간을 흘려야 끝난다). 돌려주는 표 = { done, source, isNew, error }
	local function addAsync(world, channel, userId)
		local call = { done = false }
		world.task.spawn(function()
			local ok, source, isNew = pcall(function()
				return channel:AddUserAsync(userId)
			end)
			if ok then
				call.source, call.isNew = source, isNew
			else
				call.error = tostring(source)
			end
			call.done = true
		end)
		return call
	end

	t.describe("opts.radio 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("무전 도우미·가짜 서비스가 없고 scheduler 도 켜지지 않는다", function()
			local world = ServiceWorld.new({ services = {} })
			for _, name in
				{
					"voice",
					"audio",
					"radioCall",
					"radioFire",
					"radioState",
					"radioStates",
					"stepRadio",
					"TextChatService",
					"radioOpts",
				}
			do
				expect(world[name]).toBeNil()
			end
			expect(world.text.channels).toBeNil() -- 기존 가짜 TextService 표는 그대로
			expect(world.scheduler).toBe(false)
			expect(function()
				world.game:GetService("TextChatService")
			end).toThrow("없는 서비스")
		end)

		t.test("opts.scheduler = false 와는 함께 쓸 수 없다", function()
			expect(function()
				ServiceWorld.new({ radio = true, scheduler = false })
			end).toThrow("opts.scheduler")
		end)
	end)

	t.describe("가짜 TextChatService·TextChannel", function()
		t.test("game:GetService 가 가짜 서비스를 돌려주고 scheduler 가 켜진다", function()
			local world = newWorld()
			expect(world.scheduler).toBe(true)
			expect(world.game:GetService("TextChatService")).toBe(world.TextChatService)
			expect(world.game:GetService("VoiceChatService")).toBe(world.VoiceChatService)
			expect(world.radioOpts).toBeType("table")
		end)

		t.test(
			"새 채널의 AddPlayersOnJoin 기본은 true 이고 '만들어짐' 기록은 Parent 를 받는 순간의 속성을 담는다",
			function()
				local world = newWorld()
				local channel = world.InstanceLib.new("TextChannel")
				expect(channel.AddPlayersOnJoin).toBe(true)
				channel.Name = "RadioFreq_300"
				channel.AddPlayersOnJoin = false
				expect(#world.text.log()).toBe(0) -- 아직 Parent 가 없다
				channel.Parent = world.TextChatService
				expect(world.text.log()).toEqual({
					{ Kind = "Created", Name = "RadioFreq_300", AddPlayersOnJoin = false },
				})
				expect(world.text.channel("RadioFreq_300")).toBe(channel)
				channel:Destroy()
				expect(world.text.log()[2].Kind).toBe("Destroyed")
				expect(world.text.channels()).toEqual({})
			end
		)

		t.test(
			"AddUserAsync: 새 멤버 (TextSource, true) → 이미 멤버 (같은 TextSource, false), 멤버는 UserId 오름차순",
			function()
				local world = newWorld()
				local channel = newChannel(world, "A")
				local source, isNew = channel:AddUserAsync(30)
				expect(isNew).toBe(true)
				expect(source.ClassName).toBe("TextSource")
				expect(source.UserId).toBe(30)
				expect(source.Parent).toBe(channel)
				local again, isNewAgain = channel:AddUserAsync(30)
				expect(again).toBe(source)
				expect(isNewAgain).toBe(false)
				channel:AddUserAsync(20)
				expect(world.text.membersOf("A")).toEqual({ 20, 30 })
				expect(world.text.membersOf("없는 채널")).toEqual({})
				expect(#world.text.addCalls()).toBe(3)
				expect(#world.text.addCalls(30)).toBe(2)
			end
		)

		t.test(
			"TextSource 를 Destroy 하면 멤버에서 빠지고 채널을 Destroy 하면 전부 사라진다",
			function()
				local world = newWorld()
				local channel = newChannel(world, "A")
				local source = channel:AddUserAsync(1)
				channel:AddUserAsync(2)
				source:Destroy()
				expect(world.text.membersOf("A")).toEqual({ 2 })
				channel:Destroy()
				expect(world.text.membersOf("A")).toEqual({})
				expect(function()
					channel:AddUserAsync(3)
				end).toThrow("파괴된 채널")
			end
		)

		t.test(
			"failAddFor: nochat 은 (nil, false) 오류가 아니다 · error 는 예외 · 횟수만큼만",
			function()
				local world = newWorld()
				local channel = newChannel(world, "A")
				world.text.failAddFor(5, "nochat", 2)
				for _ = 1, 2 do
					local source, isNew = channel:AddUserAsync(5)
					expect(source).toBeNil()
					expect(isNew).toBe(false)
				end
				expect(select(2, channel:AddUserAsync(5))).toBe(true) -- 세 번째는 정상
				world.text.failAddFor(6, "error")
				expect(function()
					channel:AddUserAsync(6)
				end).toThrow("가짜 오류")
				expect(select(2, channel:AddUserAsync(6))).toBe(true) -- 한 번만 실패
				expect(function()
					world.text.failAddFor(7, "weird")
				end).toThrow("nochat")
				expect(function()
					channel:AddUserAsync("7")
				end).toThrow("숫자")
			end
		)

		t.test(
			"setAddDelay: AddUserAsync 가 그 시간만큼 yield 한다(멤버는 끝난 뒤에 생긴다)",
			function()
				local world = newWorld()
				local channel = newChannel(world, "A")
				world.text.setAddDelay(2)
				local call = addAsync(world, channel, 9)
				expect(call.done).toBe(false)
				expect(world.text.membersOf("A")).toEqual({})
				world.advance(1)
				expect(call.done).toBe(false)
				world.advance(1.25)
				expect(call.done).toBe(true)
				expect(call.isNew).toBe(true)
				expect(world.text.membersOf("A")).toEqual({ 9 })
				world.text.clearInjections()
				expect(channel:AddUserAsync(10)).never.toBeNil() -- 지연 없음
			end
		)

		t.test("기다리는 사이 채널이 파괴되면 오류가 난다", function()
			local world = newWorld()
			local channel = newChannel(world, "A")
			world.text.setAddDelay(1)
			local call = addAsync(world, channel, 9)
			channel:Destroy()
			world.advance(1.5)
			expect(call.done).toBe(true)
			expect(call.error).never.toBeNil()
		end)

		t.test(
			"플레이어가 나가면(PlayerRemoving) 그 사람의 TextSource 가 모든 채널에서 사라진다",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				local other = world.addPlayer("B")
				local one, two = newChannel(world, "One"), newChannel(world, "Two")
				one:AddUserAsync(player.UserId)
				two:AddUserAsync(player.UserId)
				two:AddUserAsync(other.UserId)
				world.removePlayer(player)
				expect(world.text.membersOf("One")).toEqual({})
				expect(world.text.membersOf("Two")).toEqual({ other.UserId })
			end
		)

		t.test("SendAsync 는 기록만 한다(서비스가 부르면 안 된다)", function()
			local world = newWorld()
			local channel = newChannel(world, "A")
			expect(#world.text.sendCalls()).toBe(0)
			channel:SendAsync("hi")
			expect(world.text.sendCalls()).toEqual({ { Channel = "A", Message = "hi" } })
		end)
	end)

	t.describe("가짜 VoiceChatService·마이크", function()
		t.test("기본은 음성 가능(true) · 사용자별 true/false/오류 · 호출 기록", function()
			local world = newWorld()
			local voice = world.VoiceChatService
			expect(voice:IsVoiceEnabledForUserIdAsync(1)).toBe(true)
			world.voice.setEnabled(2, false)
			expect(voice:IsVoiceEnabledForUserIdAsync(2)).toBe(false)
			world.voice.setEnabled(3, "error")
			expect(function()
				voice:IsVoiceEnabledForUserIdAsync(3)
			end).toThrow("가짜 오류")
			world.voice.setDefault(false)
			expect(voice:IsVoiceEnabledForUserIdAsync(4)).toBe(false)
			expect(#world.voice.calls()).toBe(4)
			expect(#world.voice.calls(2)).toBe(1)
			expect(function()
				world.voice.setEnabled(1, "maybe")
			end).toThrow("true")
			expect(function()
				voice:IsVoiceEnabledForUserIdAsync("1")
			end).toThrow("숫자")
		end)

		t.test(
			"opts.radio.voiceDefault = false 면 기본이 음성 불가, setDelay 는 그 시간만큼 yield 한다",
			function()
				local world = newWorld({ radio = { voiceDefault = false } })
				expect(world.VoiceChatService:IsVoiceEnabledForUserIdAsync(1)).toBe(false)
				world.voice.setDelay(3)
				local answer
				world.task.spawn(function()
					answer = world.VoiceChatService:IsVoiceEnabledForUserIdAsync(1)
				end)
				expect(answer).toBeNil()
				world.advance(3.25)
				expect(answer).toBe(false)
			end
		)

		t.test(
			"addMic 은 Player 의 자식 AudioDeviceInput(이미 있으면 그것) · removeMic · hasMic",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				expect(world.voice.hasMic(player)).toBe(false)
				local mic = world.voice.addMic(player)
				expect(mic.ClassName).toBe("AudioDeviceInput")
				expect(mic.Parent).toBe(player)
				expect(player:FindFirstChildWhichIsA("AudioDeviceInput")).toBe(mic)
				expect(world.voice.addMic(player)).toBe(mic)
				world.voice.removeMic(player)
				expect(world.voice.hasMic(player)).toBe(false)
				world.voice.removeMic(player) -- 없어도 안전
			end
		)
	end)

	t.describe("오디오 객체 그래프", function()
		local function wire(world, source, target, parent)
			local object = world.InstanceLib.new("Wire")
			object.SourceInstance = source
			object.TargetInstance = target
			object.Parent = parent or world.workspace
			return object
		end

		local function output(world, listener)
			local object = world.InstanceLib.new("AudioDeviceOutput")
			object.Player = listener
			object.Parent = world.workspace
			return object
		end

		t.test(
			"audibleTo: 마이크 → 이퀄라이저 → 출력 Wire 를 따라 들리는 송신자 UserId(오름차순)",
			function()
				local world = newWorld()
				local talkerA, talkerB, listener, bystander =
					world.addPlayer("A"), world.addPlayer("B"), world.addPlayer("L"), world.addPlayer("X")
				local micA, micB = world.voice.addMic(talkerA), world.voice.addMic(talkerB)
				local outL, outX = output(world, listener), output(world, bystander)
				local eqA, eqB = world.InstanceLib.new("AudioEqualizer"), world.InstanceLib.new("AudioEqualizer")
				eqA.Parent, eqB.Parent = world.workspace, world.workspace
				wire(world, micA, eqA)
				wire(world, eqA, outL)
				wire(world, micB, eqB)
				wire(world, eqB, outL)
				expect(world.audio.audibleTo(listener.UserId)).toEqual({ talkerA.UserId, talkerB.UserId })
				expect(world.audio.audibleTo(bystander.UserId)).toEqual({})
				wire(world, eqB, outX)
				expect(world.audio.audibleTo(bystander.UserId)).toEqual({ talkerB.UserId })
				expect(#world.audio.wires()).toBe(5)
				expect(#world.audio.outputs()).toBe(2)
				expect(#world.audio.equalizers()).toBe(2)
				expect(#world.audio.objects()).toBe(9)
			end
		)

		t.test("Wire 나 이퀄라이저를 Destroy 하면 더 이상 들리지 않는다", function()
			local world = newWorld()
			local talker, listener = world.addPlayer("A"), world.addPlayer("L")
			local mic = world.voice.addMic(talker)
			local out = output(world, listener)
			local eq = world.InstanceLib.new("AudioEqualizer")
			eq.Parent = world.workspace
			local input = wire(world, mic, eq)
			local leg = wire(world, eq, out)
			expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
			leg:Destroy()
			expect(world.audio.audibleTo(listener.UserId)).toEqual({})
			leg = wire(world, eq, out)
			input:Destroy()
			expect(world.audio.audibleTo(listener.UserId)).toEqual({})
			input = wire(world, mic, eq)
			eq:Destroy() -- 이퀄라이저가 사라지면 그 Wire 도 객체 목록에서 빠지지 않아도 그래프가 끊긴다(아직 남은 Wire 는 부모가 있다)
			expect(#world.audio.equalizers()).toBe(0)
		end)

		t.test(
			"부모가 Player 아래여도 찾고(위치 변경 대비), 마이크를 직접 출력에 이으면 그것도 들린다",
			function()
				local world = newWorld()
				local talker, listener = world.addPlayer("A"), world.addPlayer("L")
				local mic = world.voice.addMic(talker)
				local out = world.InstanceLib.new("AudioDeviceOutput")
				out.Player = listener
				out.Parent = listener
				wire(world, mic, out, listener)
				expect(world.audio.audibleTo(listener.UserId)).toEqual({ talker.UserId })
				expect(#world.audio.wires()).toBe(1)
				expect(#world.audio.outputs()).toBe(1)
			end
		)

		t.test("순환 Wire 가 있어도 끝난다", function()
			local world = newWorld()
			local listener = world.addPlayer("L")
			local out = output(world, listener)
			local eq = world.InstanceLib.new("AudioEqualizer")
			eq.Parent = world.workspace
			wire(world, eq, out)
			wire(world, out, eq)
			expect(world.audio.audibleTo(listener.UserId)).toEqual({})
		end)
	end)

	t.describe("리모트·시계 도우미", function()
		local function makeRemote(world, className, name)
			local folder = world.ReplicatedStorage:FindFirstChild("Remotes")
			if folder == nil then
				folder = world.newInstance("Folder", "Remotes")
				folder.Parent = world.ReplicatedStorage
			end
			local remote = world.InstanceLib.new(className)
			remote.Name = name
			remote.Parent = folder
			return remote
		end

		t.test("radioCall: 정식 이름·Names 키·짧은 이름 모두 받는다", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			local seen = {}
			for _, name in
				{
					Names.Remote.RadioTune,
					Names.Remote.RadioJoinClan,
					Names.Remote.RadioSetTarget,
					Names.Remote.RadioGetState,
				}
			do
				local remote = makeRemote(world, "RemoteFunction", name)
				remote.OnServerInvoke = function(_player, ...)
					table.insert(seen, { name, ... })
					return true, "Ok"
				end
			end
			expect(world.radioCall(player, "Radio.Tune", 300)).toBe(true)
			expect(select(2, world.radioCall(player, "RadioTune", 301))).toBe("Ok")
			world.radioCall(player, "Tune", 302)
			world.radioCall(player, "RadioJoinClan", "C1")
			world.radioCall(player, "JoinClanChannel", "C2")
			world.radioCall(player, "SetTarget", "Clan")
			expect(seen).toEqual({
				{ "Radio.Tune", 300 },
				{ "Radio.Tune", 301 },
				{ "Radio.Tune", 302 },
				{ "Radio.JoinClanChannel", "C1" },
				{ "Radio.JoinClanChannel", "C2" },
				{ "Radio.SetTarget", "Clan" },
			})
			expect(world.radioState(player)).toBe(true)
		end)

		t.test(
			"radioCall: 서버 콜백이 yield 하면 오류(scheduler 모드라 '기다릴 수 없는 스레드' 오류로 드러난다)",
			function()
				local world = newWorld()
				local player = world.addPlayer("A")
				local remote = makeRemote(world, "RemoteFunction", Names.Remote.RadioTune)
				remote.OnServerInvoke = function()
					world.task.wait(1)
					return true, "Ok"
				end
				expect(function()
					world.radioCall(player, "Tune", 300)
				end).toThrow("서버 콜백 오류")
			end
		)

		t.test("radioFire: OnServerEvent 로 보내고 핸들러가 yield 하면 오류", function()
			local world = newWorld()
			local player = world.addPlayer("A")
			local remote = makeRemote(world, "RemoteEvent", Names.Remote.RadioTransmit)
			local received = {}
			local connection = remote.OnServerEvent:Connect(function(who, active)
				table.insert(received, { who, active })
			end)
			world.radioFire(player, "Radio.Transmit", true)
			world.radioFire(player, "Transmit", false)
			world.radioFire(player, "RadioTransmit", true)
			expect(#received).toBe(3)
			expect(received[1][1]).toBe(player)
			expect(received[1][2]).toBe(true)
			expect(received[2][2]).toBe(false)
			connection:Disconnect()
			remote.OnServerEvent:Connect(function()
				world.task.wait(1)
			end)
			expect(function()
				world.radioFire(player, "Transmit", true)
			end).toThrow("동기 구간")
			expect(function()
				world.radioFire(player, "Tune", 1)
			end).toThrow("대상 없음")
		end)

		t.test("radioStates: 본인에게 푸시된 Radio.State 페이로드만 보낸 순서로", function()
			local world = newWorld()
			local one, two = world.addPlayer("A"), world.addPlayer("B")
			local state = makeRemote(world, "RemoteEvent", Names.Remote.RadioState)
			state:FireClient(one, { Seq = 1 })
			state:FireClient(two, { Seq = 1 })
			state:FireClient(one, { Seq = 2 })
			expect(world.radioStates(one)).toEqual({ { Seq = 1 }, { Seq = 2 } })
			expect(world.radioStates(two)).toEqual({ { Seq = 1 } })
		end)

		t.test(
			"stepRadio: 기본은 Config.Radio.Service.TickInterval 만큼 시간과 Heartbeat 를 흘린다",
			function()
				local world = newWorld()
				local beats = 0
				world.RunService.Heartbeat:Connect(function()
					beats += 1
				end)
				local before = world.serverTime
				world.stepRadio()
				expect(world.serverTime - before).toBeNear(world.Config.Radio.Service.TickInterval, 1e-6)
				expect(beats).toBeGreaterThan(0)
				world.stepRadio(2)
				expect(world.serverTime - before).toBeNear(world.Config.Radio.Service.TickInterval + 2, 1e-6)
			end
		)

		t.test("리모트 이름 상수가 Names.Remote 와 같다", function()
			expect(RadioWorld.REMOTE_GET_STATE).toBe(Names.Remote.RadioGetState)
			expect(RadioWorld.REMOTE_STATE).toBe(Names.Remote.RadioState)
			expect(RadioWorld.REMOTE_TUNE).toBe(Names.Remote.RadioTune)
			expect(RadioWorld.REMOTE_JOIN).toBe(Names.Remote.RadioJoinClan)
			expect(RadioWorld.REMOTE_SET_TARGET).toBe(Names.Remote.RadioSetTarget)
			expect(RadioWorld.REMOTE_TRANSMIT).toBe(Names.Remote.RadioTransmit)
		end)
	end)

	t.describe("src/server/Radio 폴더", function()
		t.test("폴더가 있으면 Server 아래에 마운트된다(없으면 nil)", function()
			local world = newWorld()
			local fs = require("@lune/fs")
			if fs.isDir("src/server/Radio") then
				expect(world.serverRadioFolder).never.toBeNil()
				expect(world.serverRadioFolder.Parent).toBe(world.serverFolder)
			else
				expect(world.serverRadioFolder).toBeNil()
			end
		end)
	end)
end
