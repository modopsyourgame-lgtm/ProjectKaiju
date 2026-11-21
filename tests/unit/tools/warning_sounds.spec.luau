--!nonstrict
-- D-395 항공기 경고음 생성기(tools/sounds) 스펙. 사용자 요청(2026-11-21): 단순한 음(.wav)을 스크립트로 생성해 assets_raw/sounds/warnings/ 에 두고, 경고별 소리 ID 칸을 만든다. 사람 목소리는 만들지 않는다.
-- 확인하는 것: 생성기가 만드는 소리 이름 = Config.AircraftWarning 의 경고 종류 · WAV 머리·길이(0.3~1.5초)·16-bit 모노·진폭(무음 아님·잘림 없음) · 경고마다 소리가 다름(높이·박자) · 결정적(같은 입력 = 같은 바이트) ·
--   저장소에 올라간 파일이 생성기 결과와 같음 · 딸깍 소리 방지(시작·끝이 0) · 머리가 틀린 파일은 거절.
-- 확인하지 못하는 것: 실제 귀로 들은 느낌·Roblox 업로드 → PROGRESS.md 의 사용자 직접 확인 목록.
local fs = require("@lune/fs")
local WarningTones = require("../../../tools/sounds/lib/WarningTones")

return function(t)
	local expect = t.expect
	local CONFIG = t.load("shared/Config/AircraftWarning")

	local DIR = "assets_raw/sounds/warnings"
	-- 출시 구성 검사용 복사본(scripts/check_without_devtools)에는 assets_raw 가 없다. 그때는 파일 비교를 건너뛴다(작업 트리의 검사가 이미 비교한다).
	-- assets_raw 가 있는데 소리 폴더가 없으면 실패한다(조용히 통과하지 않는다).
	local hasRawAssets = fs.isDir("assets_raw")

	local function kindNames()
		local list = {}
		for kind in CONFIG.Kinds do
			table.insert(list, kind)
		end
		table.sort(list)
		return list
	end

	local function samplesOf(bytes)
		local header = WarningTones.parse(bytes)
		local list = {}
		for index = 0, header.DataBytes // 2 - 1 do
			table.insert(list, (string.unpack("<i2", bytes, 45 + index * 2)))
		end
		return list
	end

	-- 0 을 지나는 횟수(대략의 높이 비교용)
	local function zeroCrossings(samples)
		local count = 0
		for index = 2, #samples do
			if (samples[index - 1] < 0) ~= (samples[index] < 0) then
				count += 1
			end
		end
		return count
	end

	t.describe("소리 이름과 설정", function()
		t.test(
			"생성기의 소리 이름은 Config.AircraftWarning.Kinds 의 경고 종류와 같다(경고마다 소리 파일이 하나)",
			function()
				expect(WarningTones.names()).toEqual(kindNames())
			end
		)

		t.test("경고마다 저장소에 .wav 파일이 있다", function()
			if not hasRawAssets then
				return
			end
			for _, name in kindNames() do
				expect(fs.isFile(DIR .. "/" .. name .. ".wav")).toBe(true)
			end
		end)
	end)

	t.describe("WAV 형식", function()
		t.test(
			"16-bit 모노 PCM, 22050 Hz, 길이 0.3~1.5초, 머리 길이와 실제 바이트가 맞는다",
			function()
				for _, name in kindNames() do
					local bytes = WarningTones.generate(name)
					local header = WarningTones.parse(bytes)
					expect(header ~= nil).toBe(true)
					expect(header.Format).toBe(1) -- PCM
					expect(header.Channels).toBe(1)
					expect(header.Bits).toBe(16)
					expect(header.SampleRate).toBe(22050)
					expect(header.BlockAlign).toBe(2)
					expect(header.ByteRate).toBe(22050 * 2)
					expect(header.TotalBytes).toBe(44 + header.DataBytes)
					expect(header.Seconds >= 0.3 and header.Seconds <= 1.5).toBe(true)
					expect(string.unpack("<I4", bytes, 5)).toBe(36 + header.DataBytes) -- RIFF 크기
				end
			end
		)

		t.test("무음이 아니고(최대 진폭 > 0) 잘리지 않는다(최대 진폭 < 32767)", function()
			for _, name in kindNames() do
				local header = WarningTones.parse(WarningTones.generate(name))
				expect(header.Peak > 1000).toBe(true)
				expect(header.Peak < 32767).toBe(true)
			end
		end)

		t.test("시작과 끝 샘플이 0 이라 딸깍 소리가 나지 않는다", function()
			for _, name in kindNames() do
				local samples = samplesOf(WarningTones.generate(name))
				expect(samples[1]).toBe(0)
				expect(samples[#samples]).toBe(0)
			end
		end)

		t.test("머리가 틀린 바이트는 거절한다", function()
			local good = WarningTones.generate("FlareEmpty")
			expect(WarningTones.parse("")).toBeNil()
			expect(WarningTones.parse(string.sub(good, 1, 40))).toBeNil()
			expect(WarningTones.parse("XXXX" .. string.sub(good, 5))).toBeNil()
			expect(WarningTones.parse(string.sub(good, 1, 8) .. "WAVX" .. string.sub(good, 13))).toBeNil()
		end)

		t.test("알 수 없는 이름은 오류", function()
			expect(function()
				WarningTones.generate("Nope")
			end).toThrow()
		end)
	end)

	t.describe("경고마다 소리가 다르다(높이·박자)", function()
		t.test(
			"락온(D-400)은 쉼 없이 이어지는 사인파 연속음이다: 약 1400 Hz, 1초, 100 샘플 넘는 무음이 없다",
			function()
				local samples = samplesOf(WarningTones.generate("LockOn"))
				expect(#samples).toBe(22050) -- 정확히 1.0초
				local longestSilence, run = 0, 0
				for _, sample in samples do
					run = if sample == 0 then run + 1 else 0
					longestSilence = math.max(longestSilence, run)
				end
				expect(longestSilence < 100).toBe(true) -- 쉼이 없다(영점 통과 때의 짧은 0 만)
				local hertz = zeroCrossings(samples) / 2 -- 1초짜리라 영점 통과 수 / 2 = 주파수
				expect(hertz > 1300 and hertz < 1500).toBe(true)
				-- Looped 로 이어 붙이는 소리라서 설정도 연속음이다
				expect(CONFIG.Kinds.LockOn.Looped).toBe(true)
				expect(CONFIG.Kinds.LockOn.RepeatSeconds).toBe(0)
			end
		)

		t.test("파일 내용이 서로 모두 다르다", function()
			local seen = {}
			for _, name in kindNames() do
				local bytes = WarningTones.generate(name)
				expect(seen[bytes]).toBeNil()
				seen[bytes] = name
			end
		end)

		t.test(
			"높이가 다르다: 미사일(높음) > 플레어 소진 > 지형 스윕 > 기체 손상(낮음)의 초당 영점 통과 수(소리 구간만)",
			function()
				local function rate(name)
					-- 쉬는 구간(연속한 0 샘플)을 빼고 소리가 나는 샘플에서만 센다
					local samples = samplesOf(WarningTones.generate(name))
					local active, crossings = 0, 0
					for index = 2, #samples do
						if samples[index] ~= 0 or samples[index - 1] ~= 0 then
							active += 1
							if (samples[index - 1] < 0) ~= (samples[index] < 0) then
								crossings += 1
							end
						end
					end
					return crossings / (active / 22050) / 2 -- 대략의 주파수(Hz)
				end
				local missile, flare, terrain, hull =
					rate("MissileApproach"), rate("FlareEmpty"), rate("TerrainPullUp"), rate("HullDamage")
				expect(missile > 1500 and missile < 2100).toBe(true) -- 1800 Hz 사각파
				expect(hull > 250 and hull < 400).toBe(true) -- 320 Hz 사각파
				expect(flare > 600 and flare < 1100).toBe(true) -- 1000 → 700 Hz
				expect(terrain > 600 and terrain < 1300).toBe(true) -- 600 → 1200 Hz 스윕
				expect(missile > flare and flare > hull).toBe(true)
				expect(missile > terrain and terrain > hull).toBe(true)
			end
		)

		t.test(
			"박자가 다르다: 미사일은 3연타, 기체 손상은 2연타, 지형은 한 번 스윕, 플레어 소진은 이어진 두 음",
			function()
				local function bursts(name)
					-- 쉬는 구간이 100 샘플(약 4.5ms) 넘게 이어지면 새 덩어리
					local samples = samplesOf(WarningTones.generate(name))
					local count, silent, inBurst = 0, 0, false
					for _, sample in samples do
						if sample == 0 then
							silent += 1
							if silent >= 100 then
								inBurst = false
							end
						else
							if not inBurst then
								count += 1
								inBurst = true
							end
							silent = 0
						end
					end
					return count
				end
				expect(bursts("MissileApproach")).toBe(3)
				expect(bursts("HullDamage")).toBe(2)
				expect(bursts("TerrainPullUp")).toBe(1)
				expect(bursts("FlareEmpty")).toBe(1)
				expect(bursts("LockOn")).toBe(1) -- 락온(D-400): 쉼 없이 이어지는 연속음
				expect(zeroCrossings(samplesOf(WarningTones.generate("MissileApproach"))) > 0).toBe(true)
			end
		)

		t.test(
			"소리 길이가 Config 의 반복 간격 이하다(다음 소리가 시작되기 전에 끝난다)",
			function()
				for _, name in kindNames() do
					local entry = CONFIG.Kinds[name]
					local header = WarningTones.parse(WarningTones.generate(name))
					if entry.RepeatSeconds > 0 then
						expect(header.Seconds <= entry.RepeatSeconds + 0.1).toBe(true)
					end
				end
			end
		)
	end)

	t.describe("결정적·저장소와 같음", function()
		t.test("같은 입력은 같은 바이트다", function()
			for _, name in kindNames() do
				expect(WarningTones.generate(name) == WarningTones.generate(name)).toBe(true)
			end
		end)

		t.test(
			"저장소의 파일은 생성기가 지금 만드는 바이트와 같다(소리를 고쳤으면 lune run tools/sounds/generateWarnings 로 다시 만든다)",
			function()
				if not hasRawAssets then
					return
				end
				for _, name in kindNames() do
					local stored = fs.readFile(DIR .. "/" .. name .. ".wav")
					if stored ~= WarningTones.generate(name) then
						error(
							name .. ".wav 가 생성기 결과와 다르다 — lune run tools/sounds/generateWarnings",
							0
						)
					end
				end
			end
		)

		t.test(
			"사람 목소리가 없는 단순한 음이다: 구간은 사인파·사각파 톤과 쉼뿐이다",
			function()
				for _, segments in WarningTones.Tones do
					for _, segment in segments do
						expect(segment.Kind == "tone" or segment.Kind == "rest").toBe(true)
						if segment.Kind == "tone" then
							expect(segment.Wave == "sine" or segment.Wave == "square").toBe(true)
							expect(type(segment.Freq)).toBe("number")
						end
					end
				end
			end
		)
	end)
end
