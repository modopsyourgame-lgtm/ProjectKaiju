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

## 차량 탑승

장비 가까이에서 화면 중앙으로 차체의 어느 부분이든 가리키면 **E 운전석 / F 승객석**이 나타납니다. 운전석이 차 있으면 `사용 중`, 승객석은 전체 좌석 수와 빈자리 수를 표시합니다. 탑승 중 **F**는 다음 빈 승객석(사수석 포함)으로 이동하며 항공기는 **X**, 지상 차량·함선은 **Space**로 하차합니다. 모바일은 같은 조건에서 **운전석 / 승객석** 버튼을 누릅니다.

## 테스트 도구

Studio에서 **F8**을 누르거나 모바일 화면의 **테스트** 버튼을 눌러 엽니다. 게시된 서버에서는 `Config.Debug.DevTools.AllowedUserIds`에 등록된 UserId `11966953940`, `2392673440`과 게임 소유자의 UserId를 허용합니다. 그룹 게임은 그룹 소유자의 UserId를 확인합니다.

- 플레이어 옆으로 이동하거나 내 옆으로 불러오기, 지도 좌표 `000~999`로 이동, 기지 5곳·대도시 2곳·해군기지 앞바다·활주로·강 하구로 이동
- 인원 상한을 건너뛰는 진영 변경, 즉시 부활, 포인트 지급, 모든 장비·괴수 해금, 구매 해금 초기화. 포인트와 해금 변경은 계정에 저장됩니다.
- 캐릭터 무적 전환, 캐릭터와 탑승 중인 차량 회복, 무료 소환 전환 및 선택 차량 소환. 무료 소환 중에도 고정익 항공기의 이륙로를 확인합니다.
- 움직이지 않는 레이더·락온 시험용 괴수 표적 생성·제거, 서버의 복구·재건·재충전 시간 배율 조정, 주변 차량·잔해·플레이어 건설물 정리
- 내 지도 좌표·FPS·서버 메모리·클라이언트에서 로드된 근처 파트 수 표시 전환
- **장비 보정**. 실제 외형 차량을 소환하고 가까이 서거나, 군 소총을 장착한 뒤 **F8 → 장비 보정 시작/종료**를 누릅니다. **R**은 90° 회전, **− / =**는 크기 조정입니다. 좌석이 표시되는 경우에만 화살표와 Page Up/Down을 씁니다. **보정값 저장**을 누른 다음 Codex에 **보정 반영해**라고 하면 Studio 로그에서 모델마다 마지막으로 저장한 값을 읽습니다.
- **순회 모드**. 빈 공터를 바라보고 F8의 장비 보정에서 **순회 모드**를 누릅니다. **N / B** 또는 **다음 / 이전**으로 이동합니다. 노란 화살표는 차체 앞 방향, 옆 막대는 1.75 m 기준입니다. **저장**을 누르면 로그에 남기고 다음 외형을 엽니다.
- 이름표 표시 전환. 주변 150스터드 이내의 플레이스홀더 이름표를 내 화면에 표시합니다.

출시 전 `Config.Debug.DevTools.Enabled`를 `false`로 바꾸면 공용 테스트 스폰도 꺼집니다. `src` 아래의 `DevTools` 폴더를 모두 제거한 뒤 `lune run scripts/release_check`를 실행합니다. `lune run scripts/check`는 별도 복사본에서 폴더가 빠진 빌드와 게임 테스트도 실행합니다.

## 개발자용 명령 (Claude 가 사용)

노트북에서 검사 중 시간 초과가 반복되면 PowerShell에서 `$env:PROJECTKAIJU_TEST_WORKERS = '4'`로 동시 검사 수를 낮춥니다. 검사 항목과 제한 시간은 바뀌지 않습니다.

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
