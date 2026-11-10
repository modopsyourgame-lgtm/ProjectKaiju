--!nonstrict
-- 6b단계 projectile-logic: Logic/Projectile.validate·checkCaps. 사양: "서버 권한: 데미지는 서버에서만 확정" — 투사체 정의는 서버가 한도 안으로 거르고, 동시 상한(전체 먼저 → 발사자별)을 둔다.
-- 한도는 Config.Projectile.Limits 에서 읽는다(값을 조정해도 시험이 깨지지 않게 경계는 한도에서 계산). 계약: docs/stages/stage-6b.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local ProjectileConfig = t.load("shared/Config/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local TableUtil = t.load("shared/Util/TableUtil")

	local Limits = ProjectileConfig.Limits
	local OK, INVALID = Projectile.Code.Ok, Projectile.Code.Invalid

	-- 유효한 기준 정의: 실제 전차 포 설정으로 만든다(서비스가 spawn 에 넘기는 모양 그대로)
	local function validSpec()
		local spec = VehicleWeapon.projectileSpec(
			VehicleWeapons.VWpn_TankCannon_T1,
			{ x = 10, y = 5, z = -20 },
			{ x = 0, y = 0.2, z = -1 }
		)
		assert(spec ~= nil, "유효한 기준 정의를 만들지 못했다")
		return spec
	end

	-- 지정한 필드만 바꾼 정의를 만들어 검증 코드를 돌려준다
	local function codeWith(change)
		local spec = validSpec()
		change(spec)
		local code = Projectile.validate(Limits, spec)
		return code
	end

	t.describe("validate: 유효한 정의", function()
		t.test("실제 두 차량 무기의 정의는 한도 안이라 Ok 이고 이유가 없다", function()
			for _, cfg in VehicleWeapons do
				local spec = VehicleWeapon.projectileSpec(cfg, { x = 0, y = 3, z = 0 }, { x = 1, y = 0.3, z = 0 })
				local code, reason = Projectile.validate(Limits, spec)
				expect(code).toBe(OK)
				expect(reason).toBeNil()
			end
		end)

		t.test("입력 표를 바꾸지 않는다", function()
			local spec = validSpec()
			local before = TableUtil.deepCopy(spec)
			Projectile.validate(Limits, spec)
			expect(spec).toEqual(before)
		end)
	end)

	t.describe("validate: 경계값(한도 값은 통과, 한도를 넘으면 Invalid)", function()
		-- { 이름, 필드를 한도 값으로 바꾸는 함수, 한도를 넘기는 함수 }
		local boundaries = {
			{
				"Origin 좌표 MaxCoordinate",
				function(s)
					s.Origin.x = Limits.MaxCoordinate
					s.Origin.y = -Limits.MaxCoordinate
				end,
				function(s)
					s.Origin.z = Limits.MaxCoordinate * 1.0001
				end,
			},
			{
				"속도 크기 MaxSpeed",
				function(s)
					s.Velocity = { x = Limits.MaxSpeed, y = 0, z = 0 }
				end,
				function(s)
					s.Velocity = { x = Limits.MaxSpeed * 1.001, y = 0, z = 0 }
				end,
			},
			{
				"Gravity MaxGravity",
				function(s)
					s.Gravity = Limits.MaxGravity
				end,
				function(s)
					s.Gravity = Limits.MaxGravity * 1.001
				end,
			},
			{
				"Lifetime MaxLifetime",
				function(s)
					s.Lifetime = Limits.MaxLifetime
				end,
				function(s)
					s.Lifetime = Limits.MaxLifetime * 1.001
				end,
			},
			{
				"MaxRange Limits.MaxRange",
				function(s)
					s.MaxRange = Limits.MaxRange
				end,
				function(s)
					s.MaxRange = Limits.MaxRange * 1.001
				end,
			},
			{
				"폭발 반경 MaxExplosionRadius",
				function(s)
					s.Explosion.Radius = Limits.MaxExplosionRadius
				end,
				function(s)
					s.Explosion.Radius = Limits.MaxExplosionRadius * 1.001
				end,
			},
			{
				"폭발 피해 MaxExplosionDamage",
				function(s)
					s.Explosion.Damage = Limits.MaxExplosionDamage
				end,
				function(s)
					s.Explosion.Damage = Limits.MaxExplosionDamage * 1.001
				end,
			},
			{
				"FullRadius = Radius(감쇠 없는 폭발)",
				function(s)
					s.Explosion.FullRadius = s.Explosion.Radius
				end,
				function(s)
					s.Explosion.FullRadius = s.Explosion.Radius * 1.001
				end,
			},
			{
				"EdgeRatio 1",
				function(s)
					s.Explosion.EdgeRatio = 1
				end,
				function(s)
					s.Explosion.EdgeRatio = 1.001
				end,
			},
		}
		for _, row in boundaries do
			t.test(row[1] .. " 는 통과하고 넘으면 Invalid", function()
				expect(codeWith(row[2])).toBe(OK)
				expect(codeWith(row[3])).toBe(INVALID)
			end)
		end

		t.test("0 이 허용되는 필드(Gravity 0·FullRadius 0·EdgeRatio 0·Damage 0)는 Ok", function()
			expect(codeWith(function(s)
				s.Gravity = 0
				s.Explosion.FullRadius = 0
				s.Explosion.EdgeRatio = 0
				s.Explosion.Damage = 0
			end)).toBe(OK)
		end)
	end)

	t.describe("validate: 형식·범위 위반은 Invalid(이유 문자열 포함)", function()
		local bad = {
			{
				"속도 0",
				function(s)
					s.Velocity = { x = 0, y = 0, z = 0 }
				end,
			},
			{
				"Gravity 음수",
				function(s)
					s.Gravity = -1
				end,
			},
			{
				"Lifetime 0",
				function(s)
					s.Lifetime = 0
				end,
			},
			{
				"Lifetime 음수",
				function(s)
					s.Lifetime = -1
				end,
			},
			{
				"MaxRange 0",
				function(s)
					s.MaxRange = 0
				end,
			},
			{
				"폭발 반경 0",
				function(s)
					s.Explosion.Radius = 0
				end,
			},
			{
				"FullRadius 음수",
				function(s)
					s.Explosion.FullRadius = -1
				end,
			},
			{
				"EdgeRatio 음수",
				function(s)
					s.Explosion.EdgeRatio = -0.01
				end,
			},
			{
				"피해 음수",
				function(s)
					s.Explosion.Damage = -1
				end,
			},
			{
				"Origin 없음",
				function(s)
					s.Origin = nil
				end,
			},
			{
				"Velocity 가 숫자",
				function(s)
					s.Velocity = 5
				end,
			},
			{
				"Origin 성분 누락",
				function(s)
					s.Origin = { x = 1, y = 2 }
				end,
			},
			{
				"Origin 성분이 문자열",
				function(s)
					s.Origin = { x = "1", y = 2, z = 3 }
				end,
			},
			{
				"Explosion 없음",
				function(s)
					s.Explosion = nil
				end,
			},
			{
				"Explosion 이 숫자",
				function(s)
					s.Explosion = 3
				end,
			},
			{
				"Lifetime 이 문자열",
				function(s)
					s.Lifetime = "6"
				end,
			},
		}
		for _, field in { "x", "y", "z" } do
			for label, value in { NaN = 0 / 0, Inf = math.huge, NegInf = -math.huge } do
				table.insert(bad, {
					"Origin." .. field .. " " .. label,
					function(s)
						s.Origin[field] = value
					end,
				})
				table.insert(bad, {
					"Velocity." .. field .. " " .. label,
					function(s)
						s.Velocity[field] = value
					end,
				})
			end
		end
		for _, key in { "Gravity", "Lifetime", "MaxRange" } do
			for label, value in { NaN = 0 / 0, Inf = math.huge } do
				table.insert(bad, {
					key .. " " .. label,
					function(s)
						s[key] = value
					end,
				})
			end
		end
		for _, key in { "Radius", "FullRadius", "EdgeRatio", "Damage" } do
			for label, value in { NaN = 0 / 0, Inf = math.huge } do
				table.insert(bad, {
					"Explosion." .. key .. " " .. label,
					function(s)
						s.Explosion[key] = value
					end,
				})
			end
		end
		for _, row in bad do
			t.test(row[1] .. " → Invalid", function()
				local spec = validSpec()
				row[2](spec)
				local code, reason = Projectile.validate(Limits, spec)
				expect(code).toBe(INVALID)
				expect(type(reason)).toBe("string")
			end)
		end

		t.test("표가 아닌 입력(nil·숫자·문자열·불리언)은 오류 없이 Invalid", function()
			for _, value in { "nil", 5, "text", true } do
				local code = Projectile.validate(Limits, if value == "nil" then nil else value)
				expect(code).toBe(INVALID)
			end
		end)
	end)

	t.describe("checkCaps: 동시 상한(전체 먼저 → 발사자별)", function()
		t.test("둘 다 상한 아래면 Ok(상한 - 1 까지)", function()
			expect(Projectile.checkCaps(Limits, 0, 0)).toBe(OK)
			expect(Projectile.checkCaps(Limits, Limits.MaxTotal - 1, Limits.MaxPerOwner - 1)).toBe(OK)
		end)

		t.test("전체 수가 MaxTotal 에 닿으면 TotalCap", function()
			expect(Projectile.checkCaps(Limits, Limits.MaxTotal, 0)).toBe(Projectile.Code.TotalCap)
			expect(Projectile.checkCaps(Limits, Limits.MaxTotal + 5, 0)).toBe(Projectile.Code.TotalCap)
		end)

		t.test("발사자 수가 MaxPerOwner 에 닿으면 OwnerCap", function()
			expect(Projectile.checkCaps(Limits, 1, Limits.MaxPerOwner)).toBe(Projectile.Code.OwnerCap)
			expect(Projectile.checkCaps(Limits, 1, Limits.MaxPerOwner + 3)).toBe(Projectile.Code.OwnerCap)
		end)

		t.test("둘 다 넘으면 전체(TotalCap)가 먼저다", function()
			expect(Projectile.checkCaps(Limits, Limits.MaxTotal, Limits.MaxPerOwner)).toBe(Projectile.Code.TotalCap)
		end)

		t.test("상한은 인자로 받은 한도를 따른다(Config 값에 묶이지 않는다)", function()
			local small = { MaxTotal = 2, MaxPerOwner = 1 }
			expect(Projectile.checkCaps(small, 1, 0)).toBe(OK)
			expect(Projectile.checkCaps(small, 1, 1)).toBe(Projectile.Code.OwnerCap)
			expect(Projectile.checkCaps(small, 2, 0)).toBe(Projectile.Code.TotalCap)
		end)
	end)
end
