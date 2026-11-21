--!strict
-- [도구 · 순수] 항공기 경고음(D-395) 합성기. 단순한 사인파·사각파 비프를 16-bit 모노 WAV 바이트로 만든다. 사람 목소리 없음. Roblox 와 파일을 모른다(문자열 바이트만 돌려준다).
-- 같은 입력 = 같은 바이트(난수·시간 없음)라서 생성된 파일이 저장소와 같은지 시험이 비교한다(tests/unit/tools/warning_sounds.spec).
-- 경고마다 높이·박자가 다르다(귀로 구별): 미사일 = 높은 사각파 빠른 3연타, 지형 = 올라가는 사인파 스윕, 기체 손상 = 낮은 사각파 2연타, 플레어 소진 = 내려가는 두 음 차임,
-- 락온(D-400) = 쉼 없이 이어지는 가운데 높이의 사인파 연속음(게임이 Sound.Looped 로 이어서 반복한다).
-- 소리 이름은 Config.AircraftWarning.Kinds 의 종류 이름과 같다(파일 assets_raw/sounds/warnings/<이름>.wav — 시험이 둘이 일치함을 확인한다).
-- 이 값들은 게임 수치가 아니라 소리 파일을 만드는 도구의 입력이다. 게임 안 볼륨·반복 간격은 Config.AircraftWarning.Kinds 가 정한다.

local WarningTones = {}

WarningTones.SAMPLE_RATE = 22050 -- Hz (16-bit 모노라 1초 약 43 KB)
WarningTones.AMPLITUDE = 0.6 -- 최대 진폭(0~1). 여유를 두고 Config 의 Volume 으로 키운다
WarningTones.FADE_SECONDS = 0.004 -- 음 시작·끝의 짧은 페이드(딸깍 소리 방지)

export type Segment = {
	Kind: string, -- "tone" | "rest"
	Seconds: number,
	Freq: number?, -- tone: 시작 주파수(Hz)
	FreqEnd: number?, -- tone: 끝 주파수(Hz, 스윕. 없으면 Freq 그대로)
	Wave: string?, -- tone: "sine" | "square"
}

-- 이름 → 구간 목록. 이름 순서는 WarningTones.names() 가 정한다.
WarningTones.Tones = {
	-- 미사일 접근: 높은 사각파 3연타(0.12초 소리 + 0.08초 쉼), 총 0.6초. 가장 급한 소리라 높고 빠르다.
	MissileApproach = {
		{ Kind = "tone", Seconds = 0.12, Freq = 1800, Wave = "square" },
		{ Kind = "rest", Seconds = 0.08 },
		{ Kind = "tone", Seconds = 0.12, Freq = 1800, Wave = "square" },
		{ Kind = "rest", Seconds = 0.08 },
		{ Kind = "tone", Seconds = 0.12, Freq = 1800, Wave = "square" },
		{ Kind = "rest", Seconds = 0.08 },
	},
	-- 지형 접근: 600 → 1200 Hz 로 올라가는 사인파 스윕 0.45초 + 쉼 0.35초, 총 0.8초. "올려라" 느낌의 상승음.
	TerrainPullUp = {
		{ Kind = "tone", Seconds = 0.45, Freq = 600, FreqEnd = 1200, Wave = "sine" },
		{ Kind = "rest", Seconds = 0.35 },
	},
	-- 기체 손상: 낮은 사각파 2연타(0.25초 소리 + 0.12초 쉼), 총 0.74초. 낮고 거친 경고음.
	HullDamage = {
		{ Kind = "tone", Seconds = 0.25, Freq = 320, Wave = "square" },
		{ Kind = "rest", Seconds = 0.12 },
		{ Kind = "tone", Seconds = 0.25, Freq = 320, Wave = "square" },
		{ Kind = "rest", Seconds = 0.12 },
	},
	-- 플레어 소진: 내려가는 두 음 사인 차임(1000 Hz 0.15초 → 700 Hz 0.25초), 총 0.4초. 한 번만 울리는 부드러운 알림.
	FlareEmpty = {
		{ Kind = "tone", Seconds = 0.15, Freq = 1000, Wave = "sine" },
		{ Kind = "tone", Seconds = 0.25, Freq = 700, Wave = "sine" },
	},
	-- 락온 경고(D-400): 1400 Hz 사인파 1.0초, 쉼 없음. 게임이 Sound.Looped 로 이어서 반복해 연속음이 된다(고정이 풀리거나 미사일 접근 경고가 소리를 가져갈 때까지). 구간 양끝의 4ms 페이드로 딸깍 소리는 없다.
	LockOn = {
		{ Kind = "tone", Seconds = 1.0, Freq = 1400, Wave = "sine" },
	},
} :: { [string]: { Segment } }

-- 이름 목록(사전순, 결정적)
function WarningTones.names(): { string }
	local list: { string } = {}
	for name in WarningTones.Tones do
		table.insert(list, name)
	end
	table.sort(list)
	return list
end

-- 구간 목록의 총 길이(초)
function WarningTones.duration(segments: { Segment }): number
	local total = 0
	for _, segment in segments do
		total += segment.Seconds
	end
	return total
end

-- 샘플(정수 -32767..32767) 목록. 구간마다 sample 수 = round(Seconds × SAMPLE_RATE). 위상은 구간 안에서 이어진다(스윕은 순간 주파수를 적분).
function WarningTones.render(segments: { Segment }): { number }
	local rate = WarningTones.SAMPLE_RATE
	local fade = math.floor(WarningTones.FADE_SECONDS * rate + 0.5)
	local peak = math.floor(32767 * WarningTones.AMPLITUDE + 0.5)
	local samples: { number } = {}
	for _, segment in segments do
		local count = math.floor(segment.Seconds * rate + 0.5)
		if segment.Kind == "rest" then
			for _ = 1, count do
				table.insert(samples, 0)
			end
		else
			local freq = segment.Freq :: number
			local freqEnd = segment.FreqEnd or freq
			local square = segment.Wave == "square"
			local phase = 0
			for index = 0, count - 1 do
				local progress = if count > 1 then index / (count - 1) else 0
				local instant = freq + (freqEnd - freq) * progress
				phase += 2 * math.pi * instant / rate
				local value = math.sin(phase)
				if square then
					value = if value >= 0 then 1 else -1
				end
				-- 짧은 페이드 인·아웃
				local envelope = 1
				if fade > 0 then
					if index < fade then
						envelope = index / fade
					elseif index >= count - fade then
						envelope = (count - 1 - index) / fade
					end
				end
				table.insert(samples, math.floor(value * envelope * peak + 0.5))
			end
		end
	end
	return samples
end

-- 16-bit 모노 PCM WAV 바이트(문자열). 44바이트 헤더 + 샘플.
function WarningTones.encodeWav(samples: { number }, rate: number): string
	local dataBytes = #samples * 2
	local parts: { string } = {
		"RIFF",
		string.pack("<I4", 36 + dataBytes),
		"WAVE",
		"fmt ",
		string.pack("<I4", 16), -- fmt 덩어리 크기
		string.pack("<I2", 1), -- PCM
		string.pack("<I2", 1), -- 모노
		string.pack("<I4", rate),
		string.pack("<I4", rate * 2), -- 초당 바이트
		string.pack("<I2", 2), -- 샘플 하나 바이트(블록 정렬)
		string.pack("<I2", 16), -- 비트 수
		"data",
		string.pack("<I4", dataBytes),
	}
	-- 샘플을 한 번에 이어 붙인다(수만 개를 한 조각씩 pack 하면 느리다)
	local chunk: { string } = {}
	for index, sample in samples do
		table.insert(chunk, string.pack("<i2", sample))
		if index % 4096 == 0 then
			table.insert(parts, table.concat(chunk))
			table.clear(chunk)
		end
	end
	table.insert(parts, table.concat(chunk))
	return table.concat(parts)
end

-- 이름 하나의 WAV 바이트. 알 수 없는 이름은 error.
function WarningTones.generate(name: string): string
	local segments = WarningTones.Tones[name]
	if segments == nil then
		error("WarningTones.generate: 알 수 없는 소리 이름: " .. tostring(name), 2)
	end
	return WarningTones.encodeWav(WarningTones.render(segments), WarningTones.SAMPLE_RATE)
end

export type Header = {
	Riff: boolean,
	Wave: boolean,
	Format: number, -- 1 = PCM
	Channels: number,
	SampleRate: number,
	ByteRate: number,
	BlockAlign: number,
	Bits: number,
	DataBytes: number, -- data 덩어리가 말하는 길이
	TotalBytes: number, -- 실제 전체 바이트 수
	Seconds: number, -- 데이터 길이 ÷ (초당 바이트)
	Peak: number, -- 샘플 절댓값의 최대(0 이면 무음)
}

-- WAV 바이트의 머리 정보와 샘플 최댓값. 형식이 틀리면 nil(시험·--check 가 쓴다).
function WarningTones.parse(bytes: string): Header?
	if #bytes < 44 then
		return nil
	end
	local riff = string.sub(bytes, 1, 4) == "RIFF"
	local wave = string.sub(bytes, 9, 12) == "WAVE"
	if not riff or not wave or string.sub(bytes, 13, 16) ~= "fmt " or string.sub(bytes, 37, 40) ~= "data" then
		return nil
	end
	local format, channels, rate, byteRate, blockAlign, bits = string.unpack("<I2I2I4I4I2I2", bytes, 21)
	local dataBytes = string.unpack("<I4", bytes, 41)
	local peak = 0
	local available = math.min(dataBytes, #bytes - 44)
	local position = 45
	for _ = 1, available // 2 do
		local value = string.unpack("<i2", bytes, position)
		peak = math.max(peak, math.abs(value))
		position += 2
	end
	return {
		Riff = riff,
		Wave = wave,
		Format = format,
		Channels = channels,
		SampleRate = rate,
		ByteRate = byteRate,
		BlockAlign = blockAlign,
		Bits = bits,
		DataBytes = dataBytes,
		TotalBytes = #bytes,
		Seconds = if byteRate > 0 then dataBytes / byteRate else 0,
		Peak = peak,
	}
end

return WarningTones
