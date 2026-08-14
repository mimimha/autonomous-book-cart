# maps/ — SLAM 지도 보존본

> 🔴 **이 브랜치(`em/assets/maps`)에만 있는 자산이다. `develop`/`main` 에 머지하지 않는다.**
> 저장소를 62 MB 불리므로 필요한 사람이 이 브랜치에서 꺼내 쓴다.
>
> 보존 시점: 2026-08-14 (Jetson Orin Nano 반납 전)

## 왜 커밋했는가 — 팀 규칙의 예외

`CLAUDE.md` 는 "지도 파일 커밋 금지"를 규칙으로 둔다. 그 규칙의 취지는 **매번 새로
따는 임시 지도가 저장소에 쌓이는 것**을 막는 것이다.

지금은 사정이 다르다. **젯슨을 반납하면 이 지도들은 재생성이 불가능하다** —
라이다·카트·매핑 환경이 전부 사라진다. 여기 담긴 것은 2026-08-07 ~ 08-12 사이의
실측 결과물이고, `library_v3` 는 마지막까지 실주행에 쓴 지도다.

그래서 `develop` 을 오염시키지 않는 **별도 자산 브랜치**에 남긴다.

## 쓰는 법

```bash
git fetch origin em/assets/maps
git checkout origin/em/assets/maps -- maps/           # 필요한 것만 꺼내기
cp -a maps/library_v3.* ~/maps/                       # 실행 시엔 ~/maps 에 둔다

ros2 launch choll_nav2 localization.launch.py map:=$HOME/maps/library_v3.yaml
```

⚠️ 런치·스크립트는 지도를 `~/maps/` 에서 찾는다(`simple_follow_up.sh` 의 기본값은
`~/maps/library_v3.yaml`). 저장소 안 `maps/` 를 직접 가리키지 않는다.

## 목록

| 지도 | 격자 | resolution | origin [x, y] | 실측 크기 |
|---|---|---|---|---|
| `library_map` | 366x319 | 0.05 | [-8.14, -4.75] | 18.30 x 15.95 m |
| `library_v2` | 289x207 | 0.05 | [-8.34, -6.94] | 14.45 x 10.35 m |
| **`library_v3`** | **246x212** | **0.05** | **[-6.13, -6.46]** | **12.30 x 10.60 m** |
| `map_home` | 87x73 | 0.05 | [-2.43, -1.97] | 4.35 x 3.65 m |
| `map_home_v2` | 78x88 | 0.05 | [-0.807, -2.52] | 3.90 x 4.40 m |
| `map_home_v3` | 71x72 | 0.05 | [-1.3, -2.23] | 3.55 x 3.60 m |
| `map_home_v4` | 67x70 | 0.05 | [-1.72, -1.78] | 3.35 x 3.50 m |
| `map_home_v5` | 79x80 | 0.05 | [-2.83, -1.49] | 3.95 x 4.00 m |

**`library_v3` 가 마지막까지 쓴 지도다.** `library_*` 는 데모장(SSAFY 교육장),
`map_home_*` 는 집에서 딴 소형 지도다.

## 파일 4종의 역할

| 확장자 | 내용 | 없으면 |
|---|---|---|
| `.yaml` | 지도 메타 (image·resolution·origin·threshold) | `map_server` 가 못 뜬다 |
| `.pgm` | 점유 격자 이미지 (P5 raw, 0=점유 / 205=미관측 / 254=자유) | 위와 동일 |
| `.posegraph` | slam_toolbox 포즈 그래프 | **재매핑을 이어붙일 수 없다** (localization 에는 불필요) |
| `.data` | slam_toolbox 직렬화 부속 | 위와 동일 |

**AMCL·Nav2 로컬라이제이션만 하려면 `.yaml` + `.pgm` 2개면 충분하다.**
`.posegraph`+`.data` 는 `serialize_map` 결과로, 기존 지도에 이어서 매핑할 때만 쓴다.
용량의 대부분(62 MB 중 약 52 MB)이 이 둘이다.

## 부속 파일

- `library_v2.pgm.edited.bak` / `.edited2.bak` — GIMP 로 벽 구멍을 메우기 전 백업.
  구멍은 SLAM 오류가 아니라 **라이다 미관측**이었다(2026-08-10 실측: 애매한 셀 0%,
  미관측 65.3%). 유리·거울·검은 벽은 몇 번을 지나가도 반사가 안 와 원리적으로
  안 채워지므로, 사람이 벽을 찍어 주는 것이 표준 관행이다.
  편집은 `scripts/map_paint.py`(좌표 기반) 또는 GIMP 로 한다 — PGM/Raw 로 **내보내기**
  (Shift+Ctrl+E) 해야 하고, XCF 로 저장하면 `map_server` 가 못 읽는다.
- `library_v2_view.png` — `scripts/map_view.py` 로 렌더한 확인용 이미지.

## 🔴 BE 담당자에게 — `library_maps` 등록값

`MQTT_POSITION_UNIT=meters` 로 전환하려면 **먼저** `library_maps` 테이블
id=`MQTT_MAP_ID`(기본 2)에 아래를 등록해야 한다.

| 컬럼 | 값 (`library_v3` 기준) |
|---|---|
| `resolution` | `0.05` |
| `origin_x` | `-6.13` |
| `origin_y` | `-6.46` |
| `width` | `246` |
| `height` | `212` |

⚠️ **등록을 meters 전환보다 먼저** 할 것. 행이 없으면 meters 모드에서 위치 메시지마다
`ResourceNotFoundException("지도", 2)` 가 나고, 이 예외는 핸들러의 catch 절에 걸리지
않아 트랜잭션이 깨진다.

⚠️ `pixels`(기본값) 로 두면 BE 가 SLAM 미터 `x=1.235` 를 **픽셀 1.235** 로 읽어
지도 좌상단 구석으로 판정한다 → 구역 판정 전부 실패 → LED 가 안 켜진다.
같은 설정이 MOVE 명령의 `target` 도 `null` 로 만들어 EM 이 명령을 거부한다.
