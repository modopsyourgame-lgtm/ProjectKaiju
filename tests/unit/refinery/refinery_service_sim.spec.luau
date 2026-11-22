--!nonstrict
-- D-403 3단계 서버: RefineryService 의 상호작용·이름표·기부·북마크·소환·스냅샷·알림 시뮬레이션(진짜 BuildService·RefineryService·VehicleService 를 ServiceWorld 의 가짜 세계에서 실행).
-- 확인하는 것: 상호작용(ProximityPrompt)이 곁에 있는 살아 있는 민간인에게만 창 열기 알림을 보냄·이름표 문구·기부(포인트 차감·남은 금액으로 잘림·동시 기부·해금·목표 초과 없음·최소 금액·잔액 부족·거리·진영·대상 차량 제한)·
--   알림 방송(모든 민간인에게, 군인에게는 안 감, 모금 알림 간격 제한)·북마크(곁에서만 추가·상한·어디서든 해제)·소환(해금·북마크·정제소 앞 규칙, 소환비, 마지막 사용 북마크, 내 위치에 나옴, 최근 1대)·스냅샷 모양·파괴 시 정리 알림.
-- 확인하지 못하는 것: 실제 ProximityPrompt 표시·모델·화면 → PROGRESS.md 의 사용자 직접 확인 목록.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local Cfg = t.load("shared/Config/Refinery")
	local Refinery = t.load("shared/Logic/Refinery")
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local KIND = Names.BuildKind.Refinery
	local FRONT = 15
	local TANK = "Eq_Tank_01" -- 해금가 1,200P → 정제소 해금 12,000P
	local TANK2 = "Eq_Tank_02"
	local PLANE = "Eq_Fighter_06"

	local DONATE, BOOKMARK, SUMMON, STATE =
		"Refinery.Donate", "Refinery.Bookmark", "Refinery.Summon", "Refinery.GetState"
	local CHANGED, OPEN = "Refinery.Changed", "Refinery.Open"

	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BuildService",
		"RefineryService",
	}

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, build = true })
		expect(world.init()).toBeNil()
		world.start()
		world.installBases({ BuildWorld.simpleBase("Far", SX + 20000, SZ + 20000, { w = 20, d = 20 }) })
		return world
	end

	-- 정제소를 하나 짓는다(설치자는 자리 FRONT 앞에 선다). 돌려주는 값: 정제소 Id, 설치자
	local function buildRefinery(world, owner, dx, dz)
		owner = owner or world.addBuilder("Owner", 60, 60)
		local x, z = SX + (dx or 0), SZ + (dz or 0)
		world.standAt(owner, x, z + FRONT)
		local ok, code, id = world.buildPlace(owner, KIND, x, z, 0)
		expect({ ok, code }).toEqual({ true, "Ok" })
		return id, owner
	end

	-- 정제소 곁에 서 있는 민간인
	local function nearCivilian(world, name, id)
		local record = world.Services.RefineryService.getRecord(id)
		local player = world.addBuilder(name, 200, 200)
		world.standAt(player, record.Position.X + 20, record.Position.Z + 20)
		return player
	end

	local function stepSnapshot(world)
		world.step(Cfg.Server.SnapshotMinInterval + 0.1)
	end

	local function changedTo(world, player)
		return world.firedTo(player, CHANGED)
	end

	t.describe("상호작용과 이름표", function()
		t.test("프롬프트와 이름표가 본관에 붙고 문구가 Config 와 같다", function()
			local world = newWorld()
			local id = buildRefinery(world)
			local body = world.buildModel(id).PrimaryPart
			local prompt = body:FindFirstChild("RefineryPrompt")
			expect(prompt).never.toBeNil()
			expect(prompt.ActionText).toBe(world.Config.Strings.Refinery.Prompt.Action)
			expect(prompt.MaxActivationDistance).toBe(Cfg.Interact.PromptActivationDistance)
			local label = body:FindFirstChild("RefineryStatus"):FindFirstChild("Text")
			expect(label.Text).toBe(string.format(world.Config.Strings.Refinery.Status.Idle, 0))
		end)

		t.test(
			"곁에 있는 살아 있는 민간인이 누르면 창 열기 알림이 본인에게만 간다",
			function()
				local world = newWorld()
				local id = buildRefinery(world)
				local prompt = world.buildModel(id).PrimaryPart:FindFirstChild("RefineryPrompt")
				local near = nearCivilian(world, "N", id)
				local far = world.addBuilder("F", 300, 300)
				local soldier = world.addSoldier("S", 0, 0)
				world.standAt(soldier, SX + 20, SZ + 20)
				world.trigger(prompt, near)
				world.trigger(prompt, far)
				world.trigger(prompt, soldier)
				expect(#world.firedTo(near, OPEN)).toBe(1)
				expect(world.firedTo(near, OPEN)[1].args[1]).toEqual({ Id = id })
				expect(#world.firedTo(far, OPEN)).toBe(0) -- 멀리서는 안 열린다(서버가 거리를 잰다)
				expect(#world.firedTo(soldier, OPEN)).toBe(0) -- 군인은 안 열린다
			end
		)
	end)

	t.describe("기부: 모금과 해금", function()
		t.test(
			"기부하면 포인트가 빠지고 모금이 쌓이며 모든 민간인에게 알리고 군인에게는 알리지 않는다",
			function()
				local world = newWorld()
				local id = buildRefinery(world)
				local donor = nearCivilian(world, "D", id)
				local watcher = world.addBuilder("W", 300, 300)
				local soldier = world.addSoldier("S", 400, 400)
				local before = world.getSummonPoints(donor)
				local ok, code, accepted = world.invoke(donor, DONATE, id, TANK, 3000)
				expect({ ok, code, accepted }).toEqual({ true, "Ok", 3000 })
				expect(world.getSummonPoints(donor)).toBe(before - 3000)
				local ledger = world.Services.RefineryService.getLedger()
				expect(Refinery.progress(ledger, id, TANK).Total).toBe(3000)
				local note = changedTo(world, watcher)
				expect(#note >= 1).toBe(true)
				local last = note[#note].args[1]
				expect(last.Kind).toBe("Funding")
				expect(last.Id).toBe(id)
				expect(last.VehicleId).toBe(TANK)
				expect(last.Total).toBe(3000)
				expect(last.Target).toBe(12000)
				expect(last.Donor).toBe(donor.Name)
				expect(#changedTo(world, soldier)).toBe(0)
				local label = world.buildModel(id).PrimaryPart:FindFirstChild("RefineryStatus"):FindFirstChild("Text")
				expect(string.find(label.Text, "25%", 1, true) ~= nil).toBe(true) -- 3000/12000
			end
		)

		t.test(
			"여러 명이 나누어 목표에 닿으면 해금되고, 마지막 기부는 남은 금액으로 잘린다(목표를 넘겨 받지 않는다)",
			function()
				local world = newWorld()
				local id = buildRefinery(world)
				local a, b, c = nearCivilian(world, "A", id), nearCivilian(world, "B", id), nearCivilian(world, "C", id)
				expect({ world.invoke(a, DONATE, id, TANK, 7000) }).toEqual({ true, "Ok", 7000 })
				local pointsB = world.getSummonPoints(b)
				local ok, code, accepted = world.invoke(b, DONATE, id, TANK, 7000)
				expect({ ok, code, accepted }).toEqual({ true, "Ok", 5000 })
				expect(world.getSummonPoints(b)).toBe(pointsB - 5000)
				local ledger = world.Services.RefineryService.getLedger()
				expect(Refinery.isUnlocked(ledger, id, TANK)).toBe(true)
				expect(Refinery.progress(ledger, id, TANK)).toBeNil()
				expect(world.invoke(c, DONATE, id, TANK, 1000)).toBe(false) -- 이미 해금
				local pointsC = world.getSummonPoints(c)
				local _, again = world.invoke(c, DONATE, id, TANK, 1000)
				expect(again).toBe("AlreadyUnlocked")
				expect(world.getSummonPoints(c)).toBe(pointsC)
				local notes = changedTo(world, c)
				expect(notes[#notes].args[1].Kind).toBe("Unlocked")
				local label = world.buildModel(id).PrimaryPart:FindFirstChild("RefineryStatus"):FindFirstChild("Text")
				expect(label.Text).toBe(string.format(world.Config.Strings.Refinery.Status.Idle, 1))
				-- 다른 정제소는 영향 없다
				world.step(BuildCfg.Place.Cooldown + 0.5)
				local otherId =
					buildRefinery(world, world.addBuilder("O2", 90, 60), Cfg.Build.MinRefinerySpacing + 100, 0)
				expect(Refinery.isUnlocked(ledger, otherId, TANK)).toBe(false)
			end
		)

		t.test(
			"모금 알림은 같은 차량에 대해 BroadcastMinInterval 마다 한 번(해금은 바로)",
			function()
				local world = newWorld()
				local id = buildRefinery(world)
				local donor = nearCivilian(world, "D", id)
				local watcher = world.addBuilder("W", 300, 300)
				for _ = 1, 4 do
					expect((world.invoke(donor, DONATE, id, TANK, 100))).toBe(true)
				end
				expect(#changedTo(world, watcher)).toBe(1) -- 네 번 기부해도 모금 알림은 한 번
				world.step(Cfg.Server.BroadcastMinInterval + 0.1)
				world.invoke(donor, DONATE, id, TANK, 100)
				expect(#changedTo(world, watcher)).toBe(2)
			end
		)

		t.test(
			"거절: 멀리·군인·잘못된 인자·대상이 아닌 차량·너무 적은 금액·잔액 부족은 포인트와 장부를 바꾸지 않는다",
			function()
				local world = newWorld()
				local id = buildRefinery(world)
				local near = nearCivilian(world, "N", id)
				local far = world.addBuilder("F", 300, 300)
				local soldier = world.addSoldier("S", 0, 0)
				world.standAt(soldier, SX + 20, SZ + 20)
				local ledger = world.Services.RefineryService.getLedger()
				local function code(player, ...)
					world.step(0.6) -- 호출 제한 토큰
					local ok, result = world.invoke(player, DONATE, ...)
					expect(ok).toBe(false)
					return result
				end
				expect(code(far, id, TANK, 1000)).toBe("TooFar")
				expect(code(soldier, id, TANK, 1000)).toBe("WrongFaction")
				expect(code(near, id, TANK, 0 / 0)).toBe("Invalid")
				expect(code(near, 5, TANK, 1000)).toBe("Invalid")
				expect(code(near, "R999", TANK, 1000)).toBe("NoRefinery")
				expect(code(near, id, "Eq_Ship_02", 1000)).toBe("NotEligible") -- 함선 제외
				expect(code(near, id, "Mil_Tank_T1", 1000)).toBe("NotEligible") -- 기본 군 차량 제외
				expect(code(near, id, "Mil_PatrolPlane_T1", 1000)).toBe("NotEligible") -- 초계기 제외
				expect(code(near, id, "Civ_Vehicle_1", 1000)).toBe("NotEligible")
				expect(code(near, id, TANK, Cfg.Unlock.MinDonation - 1)).toBe("TooSmall")
				expect(code(near, id, TANK, 100.5)).toBe("BadAmount")
				world.setSummonPoints(near, 500)
				expect(code(near, id, TANK, 1000)).toBe("NotEnoughPoints")
				expect(world.getSummonPoints(near)).toBe(500)
				expect(Refinery.progress(ledger, id, TANK)).toBeNil()
				expect(world.Services.RefineryService.getCounters().Donations).toBe(0)
			end
		)
	end)

	t.describe("북마크", function()
		t.test("곁에서만 추가하고 상한까지만 되며 어디서든 해제할 수 있다", function()
			local world = newWorld()
			local ids = {}
			local owners = {}
			for index = 1, 4 do
				owners[index] = world.addBuilder("O" .. index, 60 * index, 60)
				ids[index] = buildRefinery(world, owners[index], (index - 1) * (Cfg.Build.MinRefinerySpacing + 100), 0)
			end
			local player = world.addBuilder("P", 300, 300)
			local function bookmark(index, on)
				return world.invoke(player, BOOKMARK, ids[index], on)
			end
			expect({ bookmark(1, true) }).toEqual({ false, "TooFar" }) -- 멀리서는 추가 못 한다
			local ledger = world.Services.RefineryService.getLedger()
			for index = 1, Cfg.Bookmarks.MaxPerPlayer do
				local record = world.Services.RefineryService.getRecord(ids[index])
				world.standAt(player, record.Position.X + 20, record.Position.Z + 20)
				expect({ bookmark(index, true) }).toEqual({ true, "Ok" })
				world.step(0.6) -- 호출 제한 토큰
			end
			expect({ bookmark(1, true) }).toEqual({ false, "TooFar" }) -- 마지막 정제소 곁에 서 있어서 1번은 멀다
			local record4 = world.Services.RefineryService.getRecord(ids[4])
			world.standAt(player, record4.Position.X + 20, record4.Position.Z + 20)
			world.step(0.6)
			expect({ bookmark(4, true) }).toEqual({ false, "BookmarkLimit" })
			world.step(0.6)
			local record3 = world.Services.RefineryService.getRecord(ids[3])
			world.standAt(player, record3.Position.X + 20, record3.Position.Z + 20)
			world.step(0.6)
			expect({ bookmark(3, true) }).toEqual({ false, "AlreadyBookmarked" })
			-- 해제는 어디서든(지금 4번 곁이지만 멀리 떨어져도 된다)
			world.standAt(player, SX + 4000, SZ + 4000)
			world.step(0.6)
			expect({ bookmark(1, false) }).toEqual({ true, "Ok" })
			world.step(0.6)
			expect({ bookmark(1, false) }).toEqual({ false, "NotBookmarked" })
			expect(Refinery.isBookmarked(ledger, tostring(player.UserId), ids[1])).toBe(false)
			world.step(0.6)
			expect({ world.invoke(player, BOOKMARK, ids[1], "yes") }).toEqual({ false, "Invalid" })
		end)
	end)

	t.describe("스냅샷(Refinery.GetState)", function()
		t.test(
			"정제소 목록·상세(대상 차량 81대)·북마크·소환 쿨다운이 들어 있고 군인은 nil 이다",
			function()
				local world = newWorld()
				local id = buildRefinery(world)
				local donor = nearCivilian(world, "D", id)
				world.invoke(donor, DONATE, id, TANK, 12000)
				world.invoke(donor, BOOKMARK, id, true)
				stepSnapshot(world)
				local snapshot = world.invoke(donor, STATE, id)
				expect(snapshot.Seq > 0).toBe(true)
				expect(snapshot.MaxBookmarks).toBe(Cfg.Bookmarks.MaxPerPlayer)
				expect(#snapshot.Refineries).toBe(1)
				local entry = snapshot.Refineries[1]
				expect({ entry.Id, entry.Saved, entry.Near, entry.UnlockedCount, entry.HpRatio }).toEqual({
					id,
					true,
					true,
					1,
					1,
				})
				expect(snapshot.Detail.Id).toBe(id)
				expect(#snapshot.Detail.Rows).toBe(81)
				local row
				for _, candidate in snapshot.Detail.Rows do
					if candidate.VehicleId == TANK then
						row = candidate
					end
				end
				expect(row.Unlocked).toBe(true)
				expect(row.Target).toBe(12000)
				expect(row.SummonFee).toBe(Refinery.summonFee(Cfg, 1200))
				expect(snapshot.Bookmarks[1].Id).toBe(id)
				expect(#snapshot.Bookmarks[1].Unlocked).toBe(1)
				expect(snapshot.Bookmarks[1].Unlocked[1].VehicleId).toBe(TANK)
				expect(type(snapshot.CooldownEndsAt)).toBe("number")
				-- 상세는 refineryId 를 줄 때만
				stepSnapshot(world)
				expect(world.invoke(donor, STATE).Detail).toBeNil()
				-- 군인은 nil, 너무 잦은 호출도 nil
				local soldier = world.addSoldier("S", 0, 0)
				expect(world.invoke(soldier, STATE)).toBeNil()
				expect(world.invoke(donor, STATE)).toBeNil()
			end
		)

		t.test("모금 중인 차량의 진행·기부자(많이 낸 순)가 상세에 보인다", function()
			local world = newWorld()
			local id = buildRefinery(world)
			local a, b = nearCivilian(world, "A", id), nearCivilian(world, "B", id)
			world.invoke(a, DONATE, id, TANK, 1000)
			world.invoke(b, DONATE, id, TANK, 3000)
			stepSnapshot(world)
			local detail = world.invoke(a, STATE, id).Detail
			local row
			for _, candidate in detail.Rows do
				if candidate.VehicleId == TANK then
					row = candidate
				end
			end
			expect({ row.Total, row.DonorCount, row.Unlocked }).toEqual({ 4000, 2, false })
			expect(row.Donors[1].Name).toBe(b.Name)
			expect(row.Donors[2].Mine).toBe(true)
		end)
	end)

	t.describe("소환", function()
		-- 정제소 곁에서 TANK 를 해금해 둔다
		local function unlocked(world)
			local id, owner = buildRefinery(world)
			local donor = nearCivilian(world, "D", id)
			world.invoke(donor, DONATE, id, TANK, 12000)
			world.invoke(donor, DONATE, id, TANK2, 1) -- 최소 기부 미만이라 거절(해금 안 됨)
			return id, donor, owner
		end

		t.test(
			"정제소 앞에서 소환하면 내 위치에 군 차량이 나오고 소환비만 내며 마지막 사용 북마크가 생긴다",
			function()
				local world = newWorld()
				local id, donor = unlocked(world)
				local before = world.getSummonPoints(donor)
				local ok, code = world.invoke(donor, SUMMON, id, TANK)
				expect({ ok, code }).toEqual({ true, "Ok" })
				expect(world.getSummonPoints(donor)).toBe(before - Refinery.summonFee(Cfg, 1200))
				local owned = world.Services.VehicleService.getOwnedVehicles(donor)
				expect(#owned).toBe(1)
				expect(owned[1]:GetAttribute(Names.Attr.RefineryVehicle)).toBe(true)
				local root = donor.Character.PrimaryPart.Position
				local at = owned[1].PrimaryPart.Position
				expect(math.sqrt((at.X - root.X) ^ 2 + (at.Z - root.Z) ^ 2) < 60).toBe(true) -- 내 위치 가까이
				local ledger = world.Services.RefineryService.getLedger()
				expect(Refinery.isBookmarked(ledger, tostring(donor.UserId), id)).toBe(true)
				expect(Refinery.bookmarksOf(ledger, tostring(donor.UserId))[1].Saved).toBe(false) -- 직접 북마크가 아니라 마지막 사용
			end
		)

		t.test("군인보다 훨씬 싸다(소환비 비율)", function()
			local world = newWorld()
			local id, donor = unlocked(world)
			local before = world.getSummonPoints(donor)
			world.invoke(donor, SUMMON, id, TANK)
			local paid = before - world.getSummonPoints(donor)
			local soldierFee = math.floor(1200 * world.Config.Vehicle.Summon.CostFraction + 0.5)
			expect(paid < soldierFee).toBe(true)
			expect(paid).toBe(Refinery.summonFee(Cfg, 1200))
		end)

		t.test(
			"해금되지 않은 차량·함선은 NotUnlocked, 포인트 부족은 NotEnoughPoints(차량도 안 나온다)",
			function()
				local world = newWorld()
				local id, donor = unlocked(world)
				expect({ world.invoke(donor, SUMMON, id, TANK2) }).toEqual({ false, "NotUnlocked" })
				world.step(1.1)
				expect({ world.invoke(donor, SUMMON, id, "Eq_Ship_02") }).toEqual({ false, "NotUnlocked" })
				world.setSummonPoints(donor, 0)
				world.step(1.1)
				expect({ world.invoke(donor, SUMMON, id, TANK) }).toEqual({ false, "NotEnoughPoints" })
				expect(#world.Services.VehicleService.getOwnedVehicles(donor)).toBe(0)
			end
		)

		t.test(
			"정제소에서 멀고 북마크하지 않았으면 NotAccessible, 북마크하면 어디서든(내 위치에) 소환한다",
			function()
				local world = newWorld()
				local id, donor = unlocked(world)
				world.invoke(donor, BOOKMARK, id, true)
				local other = world.addBuilder("Other", 300, 300)
				expect({ world.invoke(other, SUMMON, id, TANK) }).toEqual({ false, "NotAccessible" })
				-- 북마크한 사람이 멀리 가서 소환(내 위치에 나온다)
				world.standAt(donor, SX + 3000, SZ + 3000)
				world.step(1.1)
				expect({ world.invoke(donor, SUMMON, id, TANK) }).toEqual({ true, "Ok" })
				local owned = world.Services.VehicleService.getOwnedVehicles(donor)
				local at = owned[1].PrimaryPart.Position
				expect(math.abs(at.X - (SX + 3000)) < 60 and math.abs(at.Z - (SZ + 3000)) < 60).toBe(true)
			end
		)

		t.test(
			"원격 소환은 마지막 사용 북마크를 바꾸지 않는다(정제소 앞 직접 소환만 바꾼다)",
			function()
				local world = newWorld()
				local id, donor = unlocked(world)
				world.invoke(donor, BOOKMARK, id, true)
				local ledger = world.Services.RefineryService.getLedger()
				local key = tostring(donor.UserId)
				world.standAt(donor, SX + 3000, SZ + 3000)
				world.step(1.1)
				world.invoke(donor, SUMMON, id, TANK)
				expect(Refinery.bookmarksOf(ledger, key)[1].Last).toBe(false)
			end
		)

		t.test(
			"플레이어당 최근 소환 1대만 남는다(다시 소환하면 이전 차량이 사라진다)",
			function()
				local world = newWorld()
				local id, donor = unlocked(world)
				expect((world.invoke(donor, SUMMON, id, TANK))).toBe(true)
				local first = world.Services.VehicleService.getOwnedVehicles(donor)[1]
				world.step(world.Config.Vehicle.Summon.Cooldown + 1)
				expect((world.invoke(donor, SUMMON, id, TANK))).toBe(true)
				local owned = world.Services.VehicleService.getOwnedVehicles(donor)
				expect(#owned).toBe(1)
				expect(owned[1] ~= first).toBe(true)
				-- 쿨다운 안에 또 소환하면 Cooldown
				expect({ world.invoke(donor, SUMMON, id, TANK) }).toEqual({ false, "Cooldown" })
			end
		)

		t.test("진영을 바꾸면 정제소 소환 차량이 사라지고 북마크도 지워진다", function()
			local world = newWorld()
			local id, donor = unlocked(world)
			world.invoke(donor, BOOKMARK, id, true)
			world.invoke(donor, SUMMON, id, TANK)
			expect(#world.Services.VehicleService.getOwnedVehicles(donor)).toBe(1)
			world.Services.FactionService.FactionChanged:Fire(donor, "Military", "Civilian", "Switch")
			expect(#world.Services.VehicleService.getOwnedVehicles(donor)).toBe(0)
			local ledger = world.Services.RefineryService.getLedger()
			expect(Refinery.isBookmarked(ledger, tostring(donor.UserId), id)).toBe(false)
		end)

		t.test("군인은 정제소로 소환할 수 없다", function()
			local world = newWorld()
			local id = unlocked(world)
			local soldier = world.addSoldier("S", 0, 0)
			world.standAt(soldier, SX + 20, SZ + 20)
			expect({ world.invoke(soldier, SUMMON, id, TANK) }).toEqual({ false, "WrongFaction" })
		end)

		t.test(
			"헬기는 내 위치에 소환되고, 고정익은 기존 이착륙 거리 규칙(ShortRunway)을 따른다",
			function()
				local world = newWorld()
				local id, donor = unlocked(world)
				-- 헬기(Eq_Helicopter_03, 해금가 1,400P → 14,000P)와 프로펠러 전투기(Eq_Fighter_06)를 해금한다
				world.invoke(donor, DONATE, id, "Eq_Helicopter_03", 14000)
				for _ = 1, 3 do
					world.step(0.6)
					world.invoke(donor, DONATE, id, PLANE, 50000)
				end
				local ledger = world.Services.RefineryService.getLedger()
				expect(Refinery.isUnlocked(ledger, id, "Eq_Helicopter_03")).toBe(true)
				expect({ world.invoke(donor, SUMMON, id, "Eq_Helicopter_03") }).toEqual({ true, "Ok" })
				expect(#world.Services.VehicleService.getOwnedVehicles(donor)).toBe(1)
				if Refinery.isUnlocked(ledger, id, PLANE) then
					world.step(world.Config.Vehicle.Summon.Cooldown + 1)
					local ok, code = world.invoke(donor, SUMMON, id, PLANE)
					-- 고정익은 활주 방향·이륙 거리(MinTakeoffDistance)가 모자라면 ShortRunway 로 거절된다(규칙은 FieldPlacement 가 소유, 문구는 Strings.Refinery.Results)
					expect(code == "Ok" or code == "ShortRunway").toBe(true)
					expect(ok).toBe(code == "Ok")
					expect(type(world.Config.Strings.Refinery.Results.ShortRunway)).toBe("string")
				end
			end
		)
	end)

	t.describe("파괴", function()
		t.test(
			"부서지면 모든 민간인에게 알리고(해금·모금·북마크한 사람은 Affected) 장부에서 사라지며 이미 소환한 차량은 남는다",
			function()
				local world = newWorld()
				local id, donor = (function()
					local ref, _ = buildRefinery(world)
					local d = nearCivilian(world, "D", ref)
					world.invoke(d, DONATE, ref, TANK, 12000)
					world.invoke(d, SUMMON, ref, TANK)
					world.invoke(d, BOOKMARK, ref, true)
					return ref, d
				end)()
				local bystander = world.addBuilder("B", 300, 300)
				local monster = world.addBuildMonster(SX, SZ + 40)
				world.monsterAttack(monster, {
					Origin = Vector3.new(SX, world.buildGroundY() + 15, SZ + 8),
					Range = 30,
					AttackDamage = BuildCfg.Structures.Refinery.Hp / BuildCfg.Melee.DamageMultiplier,
				})
				expect(world.Services.RefineryService.has(id)).toBe(false)
				local donorNotes = changedTo(world, donor)
				local bystanderNotes = changedTo(world, bystander)
				expect(donorNotes[#donorNotes].args[1]).toEqual({ Kind = "Removed", Id = id, Affected = true })
				expect(bystanderNotes[#bystanderNotes].args[1]).toEqual({ Kind = "Removed", Id = id, Affected = false })
				expect(#world.Services.VehicleService.getOwnedVehicles(donor)).toBe(1) -- 이미 꺼낸 차량은 그대로
				world.step(1.1)
				expect({ world.invoke(donor, SUMMON, id, TANK) }).toEqual({ false, "NoRefinery" })
				expect({ world.invoke(donor, DONATE, id, TANK2, 1000) }).toEqual({ false, "NoRefinery" })
			end
		)
	end)
end
