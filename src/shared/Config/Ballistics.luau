--!strict
-- [Config 섹션: Ballistics] 탄도 규칙표(D-397). 무기 군(Family)마다 탄도가 직선(Straight)인지 포물선(Arc)인지를 한 곳에서 정한다. 표 자체는 docs/BALLISTICS.md(`lune run tools/ballistics/printTable` 이 데이터에서 만든다).
-- 규칙(사용자 요청 2026-11-21, C 요청 1단계): 직선(중력 낙하 없음) = 총탄·기관포·전차포·보병 로켓 / 포물선 = 미사일(유도·좌표 사격 포함)·좌표 사격(자주포·함포 포함).
--   규칙에 없는 탄(무유도 로켓·폭탄·방공포탄)은 Unruled = "규칙에 없음 — 현행 유지"(중력·발사 방식을 바꾸지 않는다).
-- 무기가 어느 군인지는 데이터 한 줄로 정한다: Data/VehicleWeapons.Info[무기].Family(차량 무기), Data/Weapons.Info[무기].Family(휴대 총기), 아래 Others(그 밖의 투사체).
--   장비 확장 무기 ID(`<기본 ID>_<그룹>_<단계>`)는 기본 무기의 Info 표를 그대로 쓰므로 군이 같다(Logic/Equipment.registries).
-- 규칙을 읽는 곳(서버·클라이언트가 같은 순수 함수 Logic/BallisticRules 를 쓴다): VehicleWeaponService(발사 중력·좌표 조준), VehicleWeaponController(조준 고각·포신 탄도 표시), tools/ballistics/printTable(표).
-- 규칙대로 설정돼 있는지는 tests/unit/projectile/ballistics_rules.spec 이 모든 무기(확장 ID 포함)에서 검사한다.

return {
	-- 규칙 이름 → 뜻(표시용). Straight = 중력 0(조준 방향 그대로 직진), Arc = 중력 > 0(낮은 호로 목표에 닿게 고각을 더한다), Unruled = 규칙에 없음(현행 유지)
	RuleLabels = {
		Straight = "직선",
		Arc = "포물선",
		Unruled = "규칙에 없음 — 현행 유지",
	},

	-- 무기 군 → 규칙. 새 무기는 군만 고르면 된다(새 군이 필요하면 여기에 한 줄 + 표시 이름).
	Families = {
		Bullet = { Rule = "Straight", Label = "총탄(소총·기관총·거치 총기)" },
		AutoCannon = { Rule = "Straight", Label = "기관포" },
		TankGun = { Rule = "Straight", Label = "전차포" },
		InfantryRocket = {
			Rule = "Straight",
			Label = "보병 로켓(D-398 에서 무기가 추가된다 — 지금은 규칙 칸만)",
		},
		Missile = { Rule = "Arc", Label = "미사일(유도·좌표 사격 포함)" },
		Artillery = { Rule = "Arc", Label = "자주포(좌표 사격 곡사)" },
		NavalGun = { Rule = "Arc", Label = "함포(좌표 사격 무기 군 — 지금은 직접 조준만 있다)" },
		Rocket = { Rule = "Unruled", Label = "무유도 로켓" },
		Bomb = { Rule = "Unruled", Label = "폭탄" },
		AntiAirGun = { Rule = "Unruled", Label = "방공포" },
	},

	-- Arc 무기의 중력은 이 값 이상이어야 한다(중력이 0 에 가까운 가짜 포물선을 막는다). 실제 값은 무기마다 Config.VehicleWeapons[무기].Projectile.Gravity.
	MinArcGravity = 4, -- 임시값 (studs/초²)

	-- 차량 무기·휴대 총기가 아닌 투사체: 무기 ID → { Family, Ammo(표시용 탄 종류), Gravity = 중력이 있는 Config 경로 }
	Others = {
		AntiAir_Shell_T1 = {
			Family = "AntiAirGun",
			Ammo = "Tracer_Cannon",
			Gravity = { "AntiAir", "Weapon", "Gravity" },
		},
	},
}
