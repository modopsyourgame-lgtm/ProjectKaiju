# ProjectKaiju

Roblox 게임 프로젝트입니다(코드는 Luau, Rojo 로 Studio 와 동기화). 개발 진행 상황은 `PROGRESS.md`, 사양은 `docs/SPEC.md` 에 있습니다.

## Studio 에서 열어 보기 (Rojo 연결)

1. 터미널(PowerShell)을 **새로** 열고 프로젝트 폴더로 이동합니다.
   ```
   cd C:\roblox\ProjectKaiju
   ```
2. Rojo 서버를 켭니다(이 창은 켜 둡니다).
   ```
   rojo serve
   ```
3. Roblox Studio 를 열고 **빈 Baseplate 템플릿**을 만든 뒤, 위쪽 **Plugins(플러그인) 탭 → Rojo → Connect** 를 누릅니다.
4. 코드가 Studio 에 들어옵니다. **Play(플레이)** 로 테스트합니다.
5. Studio 의 **Output(출력) 창**에 `[Kaiju] ... 부팅 완료` 가 보이면 정상입니다. 빨간 오류가 보이면 그 내용을 Claude 에게 알려 주세요.

> 새 터미널에서 `rojo` 명령을 찾지 못하면, 터미널을 완전히 닫았다가 다시 여세요(Rokit 이 PATH 를 추가했습니다).

지형 장식은 프로젝트 빌드에서 기본 꺼짐이며, Studio 편집 모드의 **Explorer(탐색기) → Workspace → Terrain → Properties(속성) → Appearance(모양) → Decoration**에서 바꿉니다(빈 Baseplate를 Rojo에 연결한 경우 이곳에서 직접 체크를 해제합니다).

## 개발자용 명령 (Claude 가 사용)

```
lune run scripts/check          # 포맷 검사 → 린트 → 단위 테스트 → 정적 점검(requires·apinames) → rojo build (모두 통과해야 함)
lune run scripts/check fix      # 포맷 자동 정리 후 검사
lune run tests/run              # 단위 테스트만(전체 실행은 기본 병렬: 스펙 파일마다 자식 프로세스, 약 30초)
lune run tests/run util/rng      # 경로에 util/rng 가 든 스펙만 한 프로세스에서 순차 실행(빠른 부분 실행). -v 는 테스트 이름까지 출력
lune run tests/run --serial      # 전체를 한 프로세스에서 순차 실행(예전 방식, 약 5분)
lune run tests/run --parallel 8  # 병렬 실행 강제 + 동시 8개(생략하면 min(코어 수, 12)). 필터와 함께 써도 됨. 코어 수보다 크게 주면 시간 상한을 단언하는 성능 시험이 간헐적으로 실패할 수 있다(경고를 출력)
lune run tests/run --exact util/rng.spec   # 필터를 부분 일치가 아니라 스펙 경로 정확 일치로 해석
lune run tools/map/preview   # 맵 계획 PNG 미리보기 → docs/map/map-preview.png (옵션: -- --out 경로 / --seed N / --fast, 읽는 법: docs/map/README.md)
rojo build -o build/ProjectKaiju.rbxl   # 장소 파일 빌드
```

## 실제 3D 모델로 교체

`docs/ASSET_GUIDE.md` 참고.
