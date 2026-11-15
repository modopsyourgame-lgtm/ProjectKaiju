--!nonstrict
local World = require("../../support/ServiceWorld")
local V = require("../../support/MapWorld").Vector3
return function(t)
	local coord = t.load("shared/Logic/ClanCoordinate")
	local cfg = t.load("shared/Config/ClanCoordination")
	t.test("XYZ 좌표는 유한한 정수이며 격자·고도 범위를 서버가 검증한다", function()
		t.expect(coord.valid(cfg, 1000, 0, -10, 999)).toBe(true)
		for _, p in { { 1000, 0, 0 }, { 0, 0 / 0, 0 }, { 0, math.huge, 0 }, { 0, cfg.MaxY + 1, 0 }, { 0, 0, 1.5 } } do
			t.expect(coord.valid(cfg, 1000, table.unpack(p))).toBe(false)
		end
		t.expect(coord.canShare(nil, true, 1, 100)).toBe(false)
		t.expect(coord.canShare("Clan", false, 1, 100)).toBe(false)
		t.expect(coord.canShare("Clan", true, 101, 100)).toBe(false)
	end)
	t.test(
		"같은 서버의 활성 클랜에만 XYZ 전달하고 탈퇴한 멤버·다른 팀은 제외한다",
		function()
			local w = World.new({
				scheduler = true,
				radio = true,
				combat = true,
				services = { "FactionService", "RelationService", "ClanService", "ClanCoordinationService" },
			})
			t.expect(w.init()).toBeNil()
			t.expect(w.start()).toBeNil()
			local a, b, c = w.addPlayer("Owner", 100), w.addPlayer("Member", 101), w.addPlayer("Other", 102)
			for _, p in { a, b, c } do
				w.select(p, "Military")
				w.spawnCharacter(p, "Military", { position = V.new(0, 22, 0) })
			end
			t.expect(w.clanCall(a, "Create", "Military", "Alpha")).toBe(true)
			local id = w.Services.ClanService.getActiveClanId(a)
			t.expect(w.clanCall(b, "Join", "Military", id)).toBe(true)
			t.expect(w.Services.ClanCoordinationService.share(a, 500, 75, 500)).toBe(true)
			t.expect(#w.firedTo(b, "ClanPosition")).toBe(1)
			t.expect(w.firedTo(b, "ClanPosition")[1].args[1].Y).toBe(75)
			t.expect(#w.firedTo(c, "ClanPosition")).toBe(0)
			t.expect(w.clanCall(b, "Leave", "Military")).toBe(true)
			t.expect(w.Services.ClanCoordinationService.share(a, 500, 75, 500)).toBe(true)
			t.expect(#w.firedTo(b, "ClanPosition")).toBe(1)
			t.expect(w.Services.ClanCoordinationService.share(b, 500, 75, 500)).toBe(false)
			w.removePlayer(a)
			w.advance(1)
			t.expect(w.Services.ClanService.getClanInfo(id)).toBeNil()
			t.expect(w.taskErrors).toEqual({})
		end
	)
end
