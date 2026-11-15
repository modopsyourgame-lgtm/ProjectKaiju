--!nonstrict
-- RadioService 클랜 하위 채널 시뮬레이션 스펙(실제 RadioService + 실제 ClanService·DataService·FactionService·RelationService 소스를 가짜 저장소 위에서 실행, D-020). 계약: docs/stages/stage-11.md §3.6·§6·§9.2, 결정 D-297.
-- 사양 문장: "클랜 하위 채널은 클랜 섹션 규칙을 따른다." / "민간인·군대 클랜은 클랜 전용 무전 하위 채널을 여러 개 만들 수 있다"(데이터는 2b). 채널 만들기·지우기는 클랜 패널(ClanService) 몫이고, 여기서는 참가·대상·정리를 본다.
-- 규칙(checkJoinClan 순서·syncClan)은 radiorules/radioledger 스펙이 시험한다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local RADIO = t.load("shared/Config/Radio")
	local ClanConfig = t.load("shared/Config/Clan")
	local CODE = t.load("shared/Logic/RadioRules").Code
	local SERVICES = { "DataService", "FactionService", "RelationService", "ClanService", "RadioService" }
	local STEP = 0.25

	local function newWorld(config)
		config = config or {}
		config.Clan = function(c)
			c.SubchannelsEnabled = true
		end -- 부팅하지 않는 구 무전의 회귀 검사
		local world = ServiceWorld.new({
			services = SERVICES,
			combat = { fakes = { "SpawnService" } },
			radio = true,
			config = config,
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.advance(1)
		return world
	end

	-- 접속 → 프로필 로드까지 시간을 흘림 → 진영 → 살아 있음 → 마이크
	local function person(world, name, faction)
		local player = world.addPlayer(name)
		for _ = 1, 400 do
			if world.Services.DataService.isLoaded(player) then
				break
			end
			world.advance(STEP)
		end
		expect(world.Services.DataService.isLoaded(player)).toBe(true)
		expect((world.select(player, faction))).toBe(true)
		world.Services.SpawnService.setPhase(player, "Alive")
		world.voice.addMic(player)
		return player
	end

	local function paced(world)
		world.advance(1.1) -- 리모트 호출 제한 충전
	end

	local function createClan(world, owner, faction, name)
		world.advance(ClanConfig.CreateCooldown + 1)
		local ok, code = world.clanCall(owner, "Create", faction, name)
		expect({ ok, code }).toEqual({ true, "Ok" })
		return world.Services.ClanService.getClanId(owner, faction)
	end

	local function joinClan(world, player, faction, clanId)
		local ok, code = world.clanCall(player, "Join", faction, clanId)
		expect({ ok, code }).toEqual({ true, "Ok" })
		world.advance(2) -- 무전 텍스트 채널 동기화
	end

	local function addChannel(world, owner, faction, name)
		paced(world)
		expect({ world.clanCall(owner, "AddChannel", faction, name) }).toEqual({ true, "Ok" })
		world.advance(0.5)
	end

	-- 클랜장 + 멤버가 있는 민간인 클랜(채널 Ch1 "무전1", Ch2 "무전2")
	local function clanWorld(config)
		local world = newWorld(config)
		local owner = person(world, "주인", "Civilian")
		local member = person(world, "멤버", "Civilian")
		local clanId = createClan(world, owner, "Civilian", "알파팀")
		joinClan(world, member, "Civilian", clanId)
		addChannel(world, owner, "Civilian", "무전1")
		addChannel(world, owner, "Civilian", "무전2")
		return world, owner, member, clanId
	end

	local function radio(world)
		return world.Services.RadioService
	end

	local function clanChannelName(clanId, channelId)
		return RADIO.Text.ClanNamePrefix .. clanId .. "_" .. channelId
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	t.describe("클랜 하위 채널 참가는 활성 클랜 구성원만", function()
		t.test(
			"멤버가 참가하면 클랜 전용 TextChannel 이 생기고 Snapshot 에 채널 목록·참가 표시가 담긴다",
			function()
				local world, owner, member, clanId = clanWorld()
				local events = record(radio(world).MembershipChanged)
				expect({ radio(world).joinClanChannel(member, "Ch1") }).toEqual({ true, CODE.Ok })
				local name = clanChannelName(clanId, "Ch1")
				expect(world.text.membersOf(name)).toEqual({ member.UserId })
				expect(world.text.channel(name).AddPlayersOnJoin).toBe(false)
				expect(radio(world).getClanChannel(member)).toEqual({ ClanId = clanId, ChannelId = "Ch1" })
				expect(radio(world).getTarget(member)).toBe("C:" .. clanId .. "/Ch1")
				expect(events[1][2]).toBe("C:" .. clanId .. "/Ch1")
				expect(events[1][3]).toBe(true)
				local snapshot = radio(world).getSnapshot(member)
				expect(snapshot.ClanSupported).toBe(true)
				expect(snapshot.HasClan).toBe(true)
				expect(snapshot.ClanChannelId).toBe("Ch1")
				expect(snapshot.ClanCount).toBe(1)
				expect(snapshot.Target).toBe("Clan")
				expect(snapshot.TargetChannelName).toBe(name)
				expect(snapshot.ClanChannels).toEqual({
					{ Id = "Ch1", Name = "무전1" },
					{ Id = "Ch2", Name = "무전2" },
				})
				-- 클랜장도 같은 채널에 참가하면 인원이 2명
				expect({ world.radioCall(owner, "JoinClanChannel", "Ch1") }).toEqual({ true, CODE.Ok })
				expect(world.text.membersOf(name)).toEqual({ owner.UserId, member.UserId })
				expect(radio(world).getSnapshot(member).ClanCount).toBe(2)
			end
		)

		t.test(
			"하위 채널은 한 번에 하나: 다른 채널로 참가하면 이전 채널에서 빠진다. 나가기(nil)도 된다",
			function()
				local world, _, member, clanId = clanWorld()
				radio(world).joinClanChannel(member, "Ch1")
				radio(world).joinClanChannel(member, "Ch2")
				expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({})
				expect(world.text.membersOf(clanChannelName(clanId, "Ch2"))).toEqual({ member.UserId })
				expect({ radio(world).joinClanChannel(member, nil) }).toEqual({ true, CODE.Ok })
				expect(world.text.membersOf(clanChannelName(clanId, "Ch2"))).toEqual({})
				expect(radio(world).getClanChannel(member)).toBeNil()
				expect(radio(world).getTarget(member)).toBeNil()
				expect({ radio(world).joinClanChannel(member, nil) }).toEqual({ true, CODE.Ok }) -- 이미 나갔어도 오류가 아니다
			end
		)

		t.test(
			"클랜이 없으면 NoClan, 없는 채널은 NoChannel, 모양이 틀리면 Invalid, 괴수는 WrongFaction",
			function()
				local world, _, member = clanWorld()
				local loner = person(world, "혼자", "Civilian")
				local monster = person(world, "괴수", "Monster")
				expect({ radio(world).joinClanChannel(loner, "Ch1") }).toEqual({ false, CODE.NoClan })
				expect({ radio(world).joinClanChannel(loner, nil) }).toEqual({ true, CODE.Ok })
				expect({ radio(world).joinClanChannel(member, "Ch9") }).toEqual({ false, CODE.NoChannel })
				for _, bad in
					{
						5,
						true,
						"",
						"Ch",
						"bad id",
						"Ch1/../x",
						string.rep("C", RADIO.Service.MaxIdLength + 1),
						{ "Ch1" },
					}
				do
					expect({ radio(world).joinClanChannel(member, bad) }).toEqual({ false, CODE.Invalid })
				end
				expect({ radio(world).joinClanChannel(monster, "Ch1") }).toEqual({ false, CODE.WrongFaction })
				expect({ radio(world).joinClanChannel(monster, nil) }).toEqual({ false, CODE.WrongFaction })
				expect({ radio(world).joinClanChannel(monster, 5) }).toEqual({ false, CODE.Invalid }) -- 모양이 먼저
				expect(radio(world).getClanChannel(loner)).toBeNil()
				expect(radio(world).getClanChannel(member)).toBeNil()
			end
		)

		t.test(
			"다른 클랜원은 들어오지 못한다: 같은 채널 ID 라도 자기 클랜의 채널만 보고, 서로 다른 TextChannel 이다",
			function()
				local world, _, member, clanId = clanWorld()
				local rival = person(world, "라이벌장", "Civilian")
				local rivalClanId = createClan(world, rival, "Civilian", "베타팀")
				expect({ radio(world).joinClanChannel(rival, "Ch1") }).toEqual({ false, CODE.NoChannel }) -- 베타팀엔 채널이 없다
				addChannel(world, rival, "Civilian", "베타무전")
				expect({ radio(world).joinClanChannel(rival, "Ch1") }).toEqual({ true, CODE.Ok })
				radio(world).joinClanChannel(member, "Ch1")
				expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({ member.UserId })
				expect(world.text.membersOf(clanChannelName(rivalClanId, "Ch1"))).toEqual({ rival.UserId })
				expect(radio(world).getMembers("C:" .. clanId .. "/Ch1")).toEqual({ member })
				expect(radio(world).getMembers("C:" .. rivalClanId .. "/Ch1")).toEqual({ rival })
			end
		)

		t.test(
			"주파수와 클랜 채널은 함께 가질 수 있고(각 하나), 대상 선택으로 송신 대상을 고른다",
			function()
				local world, _, member, clanId = clanWorld()
				radio(world).tune(member, 300)
				radio(world).joinClanChannel(member, "Ch1")
				expect(radio(world).getTarget(member)).toBe("F300") -- 이미 있는 대상은 유지
				expect({ radio(world).setTarget(member, "Clan") }).toEqual({ true, CODE.Ok })
				expect(radio(world).getTarget(member)).toBe("C:" .. clanId .. "/Ch1")
				expect(radio(world).getSnapshot(member).TargetChannelName).toBe(clanChannelName(clanId, "Ch1"))
				expect({ radio(world).setTarget(member, "Frequency") }).toEqual({ true, CODE.Ok })
				expect(radio(world).getTarget(member)).toBe("F300")
				expect({ radio(world).setTarget(member, "Bogus") }).toEqual({ false, CODE.Invalid })
				-- 둘 다 TextChannel 멤버
				expect(world.text.membersOf(RADIO.Text.FrequencyNamePrefix .. 300)).toEqual({ member.UserId })
				expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({ member.UserId })
				-- 클랜 채널을 나가면 대상은 주파수로 돌아간다
				radio(world).setTarget(member, "Clan")
				radio(world).joinClanChannel(member, nil)
				expect(radio(world).getTarget(member)).toBe("F300")
			end
		)

		t.test(
			"송신 대상이 클랜 채널이면 클랜 채널 멤버에게만 들린다(주파수 사람에게는 안 들린다)",
			function()
				local world, owner, member, clanId = clanWorld()
				local fan = person(world, "팬", "Civilian")
				radio(world).tune(member, 300)
				radio(world).tune(fan, 300)
				radio(world).joinClanChannel(member, "Ch1")
				radio(world).joinClanChannel(owner, "Ch1")
				world.stepRadio(3)
				radio(world).setTarget(member, "Clan")
				expect({ radio(world).setTransmit(member, true) }).toEqual({ true, CODE.Ok })
				expect(world.audio.audibleTo(owner.UserId)).toEqual({ member.UserId })
				expect(world.audio.audibleTo(fan.UserId)).toEqual({})
				-- 송신 중에 대상을 바꾸면 끊기고(알림 없음) 새 대상으로 다시 눌러야 한다
				local events = record(radio(world).TransmitChanged)
				expect({ radio(world).setTarget(member, "Frequency") }).toEqual({ true, CODE.Ok })
				expect(radio(world).isTransmitting(member)).toBe(false)
				expect(events[1][4]).toBe("Retarget")
				expect(#world.audio.wires()).toBe(0)
				world.stepRadio(RADIO.Service.TickInterval * 2)
				local states = world.radioStates(member)
				expect(states[#states].Notice).toBeNil()
				radio(world).setTransmit(member, true)
				expect(world.audio.audibleTo(fan.UserId)).toEqual({ member.UserId })
				expect(world.audio.audibleTo(owner.UserId)).toEqual({})
				expect(clanId).never.toBeNil()
			end
		)
	end)

	t.describe(
		"채널 삭제·클랜 탈퇴·교체 시 정리된다(ClanChannelsChanged · ActiveClanChanged)",
		function()
			t.test(
				"클랜장이 채널을 지우면 멤버가 빠지고, 송신 중이면 끊긴다(알림 ChannelGone). 빈 TextChannel 은 정리된다",
				function()
					local world, owner, member, clanId = clanWorld()
					radio(world).tune(member, 300)
					radio(world).joinClanChannel(member, "Ch1")
					radio(world).setTarget(member, "Clan")
					world.stepRadio(3)
					radio(world).setTransmit(member, true)
					local events = record(radio(world).TransmitChanged)
					paced(world)
					expect({ world.clanCall(owner, "RemoveChannel", "Civilian", "Ch1") }).toEqual({ true, "Ok" })
					world.advance(0.5)
					expect(radio(world).getClanChannel(member)).toBeNil()
					expect(radio(world).isTransmitting(member)).toBe(false)
					expect(events[1][4]).toBe("ChannelGone")
					expect(radio(world).getTarget(member)).toBe("F300") -- 대상은 주파수로
					expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({})
					world.stepRadio(RADIO.Service.TickInterval * 2)
					local states = world.radioStates(member)
					expect(states[#states].Notice.Code).toBe("ChannelGone")
					expect(states[#states].ClanChannelId).toBeNil()
					expect(#states[#states].ClanChannels).toBe(1) -- 남은 채널 Ch2 만
					world.advance(RADIO.Text.DestroyEmptyDelay + 1)
					expect(world.text.channel(clanChannelName(clanId, "Ch1"))).toBeNil()
					expect({ radio(world).joinClanChannel(member, "Ch1") }).toEqual({ false, CODE.NoChannel })
				end
			)

			t.test("다른 채널을 지워도 참가 중인 채널은 그대로다", function()
				local world, owner, member, clanId = clanWorld()
				radio(world).joinClanChannel(member, "Ch1")
				paced(world)
				expect({ world.clanCall(owner, "RemoveChannel", "Civilian", "Ch2") }).toEqual({ true, "Ok" })
				world.advance(0.5)
				expect(radio(world).getClanChannel(member)).toEqual({ ClanId = clanId, ChannelId = "Ch1" })
				expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({ member.UserId })
			end)

			t.test(
				"클랜을 탈퇴하면(ActiveClanChanged) 클랜 채널에서 빠진다. 주파수는 그대로",
				function()
					local world, _, member, clanId = clanWorld()
					radio(world).tune(member, 300)
					radio(world).joinClanChannel(member, "Ch1")
					paced(world)
					expect({ world.clanCall(member, "Leave", "Civilian") }).toEqual({ true, "Ok" })
					world.advance(2)
					expect(radio(world).getClanChannel(member)).toBeNil()
					expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({})
					expect(radio(world).getFrequency(member)).toBe(300)
					expect(radio(world).getSnapshot(member).HasClan).toBe(false)
					expect({ radio(world).joinClanChannel(member, "Ch1") }).toEqual({ false, CODE.NoClan })
				end
			)

			t.test(
				"다른 클랜으로 옮기면(활성 클랜 교체) 이전 클랜 채널에서 빠진다",
				function()
					local world, _, member, clanId = clanWorld()
					local rival = person(world, "라이벌장", "Civilian")
					local rivalClanId = createClan(world, rival, "Civilian", "베타팀")
					radio(world).joinClanChannel(member, "Ch1")
					paced(world)
					world.clanCall(member, "Leave", "Civilian")
					world.advance(2)
					joinClan(world, member, "Civilian", rivalClanId)
					expect(radio(world).getClanChannel(member)).toBeNil()
					expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({})
					expect(radio(world).getSnapshot(member).ClanChannels).toEqual({})
				end
			)

			t.test(
				"진영을 바꾸면 클랜 채널·주파수가 모두 정리된다(이전 진영의 클랜은 쓸 수 없다)",
				function()
					local world, _, member, clanId = clanWorld()
					radio(world).tune(member, 300)
					radio(world).joinClanChannel(member, "Ch1")
					world.advance(2)
					expect((world.select(member, "Military"))).toBe(true)
					expect(radio(world).getClanChannel(member)).toBeNil()
					expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({})
					expect(radio(world).getFrequency(member)).toBe(RADIO.Frequency.Military)
					expect({ radio(world).joinClanChannel(member, "Ch1") }).toEqual({ false, CODE.NoClan })
				end
			)
		end
	)

	t.describe("사망 시 클랜 채널(Config.Radio.Death.KeepClanChannel)", function()
		t.test("기본은 유지(송신만 끊긴다)", function()
			local world, _, member = clanWorld()
			radio(world).joinClanChannel(member, "Ch1")
			world.Services.SpawnService.died(member, nil, "Civilian")
			expect(radio(world).getClanChannel(member)).toEqual({
				ClanId = world.Services.ClanService.getActiveClanId(member),
				ChannelId = "Ch1",
			})
		end)

		t.test("KeepClanChannel = false 면 죽을 때 빠진다", function()
			local world, _, member, clanId = clanWorld({
				Radio = function(section)
					section.Death.KeepClanChannel = false
				end,
			})
			radio(world).joinClanChannel(member, "Ch1")
			world.Services.SpawnService.died(member, nil, "Civilian")
			expect(radio(world).getClanChannel(member)).toBeNil()
			expect(world.text.membersOf(clanChannelName(clanId, "Ch1"))).toEqual({})
		end)
	end)
end
