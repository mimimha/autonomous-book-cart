# CLAUDE.md — embedded/Lidar (Jetson Orin Nano SLAM/NAV 작업)

> Jetson Orin Nano에서 VS Code SSH 원격 + Claude Code로 작업할 때의 기준 컨텍스트.
> **사람용 셋업·검증 절차의 정본은 [README.md](README.md)** — 작업은 README의 STEP
> 순서를 따라가며, 각 단계 완료 시 README 체크리스트 기준으로 검증한다.
> 마지막 갱신: 2026-08-13 / 주요 결정이 바뀌면 이 파일도 갱신할 것.
> 노트북에서 이어 작업할 때는 [docs/HANDOFF_JETSON.md](docs/HANDOFF_JETSON.md) 를 먼저 읽는다.

## 0. 작업 원칙

- **한국어 고정**: 모든 대답을 한국어로 답장하시오.
- 해결책 설계 전에 기존 코드/문서(README, docs/ROS2_API.md, 각 패키지 README)가
  같은 문제를 어떻게 다루는지 먼저 확인 — 접근 방식을 새로 발명하지 말 것.
- 현재 요구사항을 충족하는 가장 단순한 구현 선택. 추측에 근거한 추상화·설정값·
  가정 계층 금지. **TODO-실측/미확정 값은 임의로 확정하지 말고 팀 확인 후 진행.**
- 동작하는 결과물 위에 기능을 하나씩 쌓을 것 — 동작하는 코드를 미완성 복잡도와
  맞바꾸지 말 것.
- 직접 구현/패키지 추가 전에 이미 설치된 의존성부터 확인.

## 1. 여기가 어디인가

- 프로젝트: **쫄래쫄래** (SSAFY C101) — 사서와 동행하며 구역별 도서 정리를 돕는
  자율주행 북카트. 핵심 기능: ①사서 추종(AI) ②RFID 슬롯 인식(RPi) ③구역 안내.
- 이 폴더 = **SLAM/NAV colcon 워크스페이스 루트** (여기서 `colcon build`).
  노트북(Ubuntu 22.04+Humble)에서 검증 완료된 것을 Jetson에 이식한 것.
- 구성: `src/choll_slam_bringup`(라이다+rf2o+slam_toolbox 설정/런치),
  `src/choll_nav`(cart_pose_publisher + goal_forwarder), `src/choll_nav2`
  (Nav2 파라미터·제한 BackUp BT·런치), `src/choll_mqtt_bridge`(MQTT↔ROS2
  브릿지 — BE 브로커 연동, python3-paho-mqtt 필요). upstream 2종은
  setup_jetson.sh가 클론.
- 카트 3보드 분산 제어 중 **Jetson 담당**: AI 추종 연산 + LiDAR/SLAM/Nav2 처리.
  `/cmd_vel` → (예정) 시리얼 브릿지 → STM32 차동구동. RPi는 RFID/LED/MQTT.

## 2. Jetson 환경 특성 (노트북과 다른 점)

- JetPack 6.x = Ubuntu 22.04 arm64 + ROS2 Humble — 패키지 이름·명령은 노트북과 동일.
- **VS Code SSH 원격 작업**: RViz 같은 GUI는 SSH 터미널로 못 띄움 —
  Jetson에 모니터(7" HDMI LCD) 연결해 로컬 세션에서 실행하거나,
  같은 네트워크의 노트북에서 `ROS_DOMAIN_ID`를 맞추고 RViz만 원격 구동.
- 라이다 USB 전류 부족 가능 — 데이터 끊김/모터 정지 시 어댑터보드 **USB_PWR**에
  5V 보조 급전 (벅컨버터, 보조배터리는 리플 때문에 비권장).
- 전원 안전 (§공통): 배터리를 보드에 직결 절대 금지, Jetson은 PD 트리거
  케이블(15V/20V)로 급전. 극성 확인 후 통전.
- 현재 탑재체: **오링카**(RC카) — 모터는 `/cmd_vel`과 연결돼 있지 않으므로
  실주행이 아니라 "지도 품질 + goal→경로→cmd_vel 발행" 검증까지가 목표.

## 3. 지금 단계와 다음 작업 (2026-08-13 기준)

**동작 확인된 것 (실기, 근거는 `tests/TEST_LOG.md`)**
- 센서: `/scan` 11.4Hz + `scan_mask_node` 자기차폐 마스킹(83/430빔 = 19.3%)
- 오도메트리: rf2o + 휠 + ZUPT → EKF 융합. 정지 90초 yaw 표류 **24° → 2.91°**
- 지도: `~/maps/library_v3.yaml` (289×207 아님 — 79×80 계열은 `map_home_v5`).
  정합 median 0.031m, 1셀 이내 73.9% / 2셀 이내 98.6%
- 로컬라이제이션: AMCL. `map→odom` → `/robot_pose` 10Hz
- BE 연동: `status/position` 1.8Hz, `status/nav-result` 상태 전이 시 QoS1
- Nav2 P2P: goal 도달 SUCCEEDED. 제한 recovery BackUp 검증
- **단순 사서 추종: 실주행 관통** — AI `control_node` 가 `/cmd_vel` 직접 발행
  (`legacy_control:=true`), 후진 금지 + 전방 1m 장애물 정지

**원커맨드 기동** (정본: [scripts/README.md](scripts/README.md))
```bash
bash scripts/simple_follow_up.sh --follow-only        # 지도 없는 곳 시연
bash scripts/simple_follow_up.sh --fe --init 0 0 0    # 지도 안, 위치 발행
bash scripts/choll_all_down.sh                        # 안전 순서 종료
```

**미해결 (다음 작업)**
- 🔴 **장애물 우회 미성립** — P2P goal 도달은 되지만 박스를 비켜가지 않는다.
  시연에서 동적 장애물 시나리오는 피할 것.
- 🔴 **FE 대상 선택 트랙 ID 불일치** — FE 가 보낸 `/select_target` ID 와 현재
  ByteTrack ID 가 달라 등록이 0건으로 실패한다(`no target features collected`).
  `auto_select:=true`(=`--follow-only` 기본) 로 우회 가능. AI 파트 영역.
- 🔴 **최종 yaw 데드존** — 목표 도달 후 제자리 회전이 안 된다(명령 18.1°/s vs
  실측 −0.02°/s). 후보는 `min_speed_theta 0.0 → 0.60`, 미적용.
- ⚠️ `nav.launch.py` 속도 인자 개선안(`RewrittenYaml` 우회)이 `git stash@{0}` 에
  있다. 팀원 AMCL 작업과 겹쳐 보류 중.
- ⚠️ BE 전제 미확인: `MQTT_POSITION_UNIT=meters` + `library_maps` 등록
  (`embedded/CLAUDE.md` 참조). 안 되어 있으면 위치가 도달해도 구역 판정이 죽는다.

## 4. 토픽 계약 (임의 변경 금지 — 정본: docs/ROS2_API.md)

| 토픽 | 타입 | 방향 | 비고 |
|---|---|---|---|
| `/robot_pose` | PoseStamped | 발행 10Hz | 명세 ROS2-08. frame=map, RELIABLE (BestEffort 금지) |
| `/target_position` | PointStamped | 구독 | 명세 ROS2-09 (AI 발행). 스로틀 적용 |
| `/cart/target_pose` | PoseStamped | 구독 | 단발 명령. frame_id 필수, 스로틀 없음 (제안 ROS2-14) |
| `/cart/cancel` / `/cart/nav_status` | String / String | 구독/발행(래치) | 제안 ROS2-15/16. cancel data=requestId(선택) |
| `/cart/follow_mode` | String | 구독(래치) | 제안 ROS2-19. `FOLLOW_START\|PAUSE\|STOP`. `mqtt_bridge` 발행 → `goal_forwarder` 게이트. 래치라 늦게 떠도 현재 모드를 즉시 받는다 |
| `/scan` | LaserScan | 발행 ~11Hz | `scan_mask_node`가 자기차폐 7섹터를 NaN으로. 구독 측 **BestEffort** 필수 |
| `/scan_raw` | LaserScan | 발행 ~11Hz | 드라이버 원본. **rf2o 전용** — 마스킹된 `/scan`을 주면 정지 드리프트 −0.4°/s |
| `/odom_rf2o` | Odometry | 발행 10Hz | ⚠️ **공분산 전부 0** (upstream이 안 채움) → EKF엔 `odom_covariance_node` 중계본 `/odom_rf2o_cov`를 준다 |
| `/wheel/odom` | Odometry | 구독 | 휠 오도메트리 (`ros2_ws`의 `wheel_odometry_node`). EKF가 **vx만** 융합 — yaw는 좌측 슬립으로 못 씀 |
| `/odometry/filtered` | Odometry | EKF 발행 20Hz | `ekf:=true`일 때. 융합 설계 정본은 `config/ekf.yaml` 상단 주석 |
| `/cmd_vel` | Twist | Nav2 발행 20Hz | ⚠ AI control_node와 발행 주체 충돌 — 동시 구동 금지 |

TF: `map→(slam_toolbox|AMCL 중 하나만)→odom→(rf2o **또는** EKF 중 하나만)→base_link
→(정적, z=0.32 실측)→laser_frame`. odom→base_link 발행자는 항상 하나 —
`bringup.launch.py ekf:=true`가 rf2o `publish_tf`를 자동으로 내린다. 카메라 장착 시
`base_link→camera_frame` 정적 TF 추가.

MQTT 연동(`choll_mqtt_bridge`, 정본: 패키지 README): 브로커
`i15c101.p.ssafy.io:1883`(choll/choll). `cmd/move/cart`의 MOVE→
`/cart/target_pose`, CANCEL→`/cart/cancel` 변환 + `/robot_pose`→
`status/position`(`{"x","y","yaw","timestamp"}`, BE 파서 실측 계약) 발행.
`/cart/nav_status`(래치) → `status/nav-result`(`{"status"}`, 상태 전이 시에만 QoS1)
발행 — BE `applyCartNavResult`의 7종과 같은 집합이라 **모르는 값을 보내면 BE가
조용히 버려 이동 세션이 안 끝난다**(브릿지가 계약 밖 값을 걸러 낸다).
SELECT_TARGET은 AI `fe_bridge_node` 담당 — 이 브릿지에서 처리 금지.
`FOLLOW_START|PAUSE|STOP` → `/cart/follow_mode`(래치) 발행 (2026-08-10 신설).

### 4-1. 두 가지 추종 구성 — `/cmd_vel` 발행자는 항상 정확히 1개

| | Nav2 추종 (`choll-em`) | 단순 추종 (`simple_follow_up.sh`) |
|---|---|---|
| `legacy_control` | **false** | **true** |
| `/cmd_vel` 발행자 | `velocity_smoother` (Nav2) | AI `control_node` |
| AI 역할 | `/target_position` 발행까지 | 방위각·거리 → PID → 직접 구동 |
| 필요 스택 | 라이다+SLAM+AMCL+Nav2+`goal_forwarder` | **라이다만** |
| 후진 방어 | `approach_distance 1.0` + DWB `min_vel_x 0.0` | `control_node` 의 `allow_reverse: False` |
| 장애물 정지 | Nav2 `ObstacleFootprint` critic | `min_obstacle_distance_m 0.8` + 정면 ±30° |
| 지도 없이 | ❌ | ✅ (`--follow-only`) |

🔴 **두 구성을 동시에 켜지 말 것.** 발행자가 2개가 되면 두 명령이 번갈아 실려
카트가 예측 불가하게 움직인다. `ros2 topic info /cmd_vel -v` 로 항상 확인한다.

단순 추종에서 `control_node` 는 `/target_person` 과 `/scan` **두 개만** 구독한다 —
TF·지도·오도메트리를 쓰지 않으므로 지도 밖에서도 그대로 동작한다. 반대로 지도 밖에서
AMCL 을 켜 두면 스캔이 지도와 안 맞아 발산하므로 켜는 게 해롭다.

## 5. 절대 규칙

- `src/ydlidar_ros2_driver`, `src/rf2o_laser_odometry`는 upstream — **직접 수정
  금지, 커밋 금지**(.gitignore 처리). 설정 변경은 항상 choll_* 쪽 yaml/launch에서.
- YDLIDAR X4 Pro: baud **128000**(115200 아님), 싱글채널(시리얼 회전속도 제어 불가).
- 자기차폐 마스킹은 **`x4pro.yaml`의 `ignore_array`가 아니라 `scan_mask_node`에서** 한다.
  드라이버에서 자르면 rf2o가 정지 상태에서 yaw −0.4°/s로 단조 드리프트한다
  (2026-08-07 실측). `ignore_array`는 빈 문자열로 유지할 것.
- `bench:=true` 파라미터는 모터리스 검증 전용 — **실주행은 기본 nav2_params.yaml**.
- 후진 정책 (2026-08-09 개정 — 이전의 "후진 절대 금지"가 아니다):
  - **정상 주행(FollowPath) 후진 금지** — DWB `min_vel_x: 0.0` 이 유일한 방어다.
    이 값을 음수로 바꾸지 말 것.
  - **recovery BackUp 만 제한적으로 허용** — `navigate_to_pose_no_backup.xml` 의
    `<BackUp backup_dist="0.10" backup_speed="0.10"/>` (ClearingActions 다음, Spin 앞).
    RoundRobin 자식 4개 + retries 6 이라 1회 주행당 최대 2회 = 누적 0.20 m 로 유계.
  - 이를 위해 `velocity_smoother.min_velocity[x] = -0.10` 이 필요하다. `0.0` 이면
    BackUp 의 음수 vx 가 clamp 되어 카트가 안 움직이고 time_allowance 까지 헛돈다
    (behavior_server 도 `SetRemap("cmd_vel","cmd_vel_nav")` 로 smoother 를 통과한다).
  - 안전은 Nav2 의 collision prediction 이 담당한다 — `simulate_ahead_time 2.0` x
    `cycle_frequency 10.0` = 예견 0.19 m, footprint 가 **LETHAL(254)** 에 닿으면
    `vel_pub_->publish()` **전에** FAILED 로 거부한다(253 INSCRIBED 는 거부 아님).
  - 검증: 빈 공간 0.10 m 후진 성공 / 후방 장애물 시 2 ms 만에 거부·음수 명령 0건.
    근거와 원본 출력은 `tests/TEST_LOG.md` 2026-08-09 항목 2건.
  ⚠️ 위 3개(`min_vel_x` / BT BackUp / `min_velocity[x]`)는 한 세트다. 하나만 바꾸면
     조용히 무력화되거나 의도치 않은 후진이 열린다.
- **단순 추종의 후진 금지는 Nav2 와 다른 경로다** — AI `control_node` 의
  `allow_reverse: False` 가 오차 단계와 PID 출력 단계에서 **이중 클램프** 한다.
  `obstacle_stop_enabled` 는 정면 ±30° 에서 `min_obstacle_distance_m`(0.8) 안에
  물체가 있으면 전진만 0으로 하고 회전은 유지한다.
  ⚠️ 임계값은 `target_distance_m`(1.0)보다 **작아야** 한다 — 같거나 크면 추종 대상
     본인이 걸려 카트가 영원히 전진하지 못한다.
- **AMCL lifecycle 이 `inactive` 에서 멈추는 일이 있다** (2026-08-13 실측).
  `autostart:=true` 인데도 `map_server`/`amcl` 둘 다 `inactive [2]` 로 남으면
  `map→odom` TF 가 없어 `/robot_pose` 가 영영 안 나온다. 확인·복구:
  `ros2 lifecycle get /amcl` → `ros2 lifecycle set /amcl activate`.
  `simple_follow_up.sh` 5단계가 자동으로 밀어 올린다.
- **Orin Nano 통합 메모리 — CUDA 할당은 연속 물리 블록이 필요하다.**
  `tegrastats` 의 `lfb`(최대 연속 빈 블록)가 4MB 급으로 떨어지면 `reid_node` 가
  OSNet 을 GPU 로 올리다 `NvMapMemAllocInternalTagged: error 12` 로 죽는다.
  총 RAM 이 남아 있어도, zram 스왑이 3.8GB 있어도 실패한다.
  → `scripts/free_mem_for_ai.sh` 로 확보(실측 `lfb 10x4MB → 49x4MB`).
- Git: 피처 브랜치(`em/feature/*`) 커밋·푸시·MR 생성까지만. develop/main 직접
  푸시·로컬 머지 금지. 커밋 `[type] subject` (≤50자, 명사형, 마침표 없음).
- 임시 산출물(build/ install/ log/ 지도 파일) 커밋 금지.
- 🔴 **배포본 `~/Choll/ai` 는 별도 클론이다** (브랜치 `develop`). launch 파일은
  `install → build → src` 전부 심링크라 수정이 즉시 반영되지만,
  `control_node.py` 등 노드 소스는 `build/` 에 **실제 사본**이라
  `colcon build --symlink-install --packages-select person_follow_robot` 가 필수다.

## 6. 검증 루틴 (모든 변경 후)

`colcon build` 통과 → `ruff check`(repo pyproject 기준) →
`pytest src/choll_nav/test/ src/choll_mqtt_bridge/test/`(**58개** = 31+27,
ROS 소싱 불필요) → `ros2 topic hz /scan`(6~12Hz) →
`ros2 run tf2_tools view_frames` → `ros2 topic info /cmd_vel -v`(발행자 1개) →
RViz 육안. 결과는 통과/실패 모두 `tests/TEST_LOG.md`에 원본 출력 포함 기록.
