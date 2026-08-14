# 젯슨 → 노트북 인계 (2026-08-13)

> 젯슨 실기에서만 존재하는 상태와, 다른 기기에서 이어 작업할 때 필요한 맥락을 모았다.
> 규칙은 [../CLAUDE.md](../CLAUDE.md), 절차는 [../README.md](../README.md),
> 스크립트는 [../scripts/README.md](../scripts/README.md) 가 정본.

## 다음 세션에서 가장 먼저 이해해야 하는 것

**추종이 두 가지 구성으로 존재한다.** 이걸 혼동하면 하루를 날린다.

| | Nav2 추종 | 단순 추종 |
|---|---|---|
| 기동 | `choll-em` (`~/.bashrc:145` alias) | `scripts/simple_follow_up.sh` |
| `legacy_control` | **false** | **true** |
| `/cmd_vel` 발행자 | `velocity_smoother` (Nav2) | AI `control_node` |
| 필요 스택 | 라이다+rf2o+EKF+AMCL+Nav2+`goal_forwarder` | **라이다 + STM 브릿지만** |
| 지도 없이 | ❌ | ✅ (`--follow-only`) |
| 상태 | 구역 이동(P2P) 동작, **장애물 우회 미성립** | **실주행 관통 확인** |

🔴 **`/cmd_vel` 발행자는 항상 정확히 1개.** 두 구성을 동시에 켜면 두 명령이 번갈아
실려 카트가 예측 불가하게 움직인다. `ros2 topic info /cmd_vel -v` 가 유일한 확인 수단.

## 지금 동작하는 명령

```bash
# 지도 없는 곳에서 추종 시연 (가장 가볍고 확실)
bash ~/S15P11C101/embedded/Lidar/scripts/simple_follow_up.sh --follow-only

# 지도 안 — 추종 + 위치를 BE 로 발행 (FE 지도에 카트 표시)
bash ~/S15P11C101/embedded/Lidar/scripts/simple_follow_up.sh --fe --init 0 0 0

# 안전 순서 종료
bash ~/S15P11C101/embedded/Lidar/scripts/choll_all_down.sh
```

---

## 1. 저장소 밖에 있는 것 (노트북에 없다)

### 1-1. 지도 — `~/maps/` (저장소에 커밋하지 않는다)

현재 사용 지도 **`library_v3`**:

| 항목 | 값 |
|---|---|
| 격자 | **246 × 212** (`P5` raw PGM) |
| resolution | `0.05` m/셀 → 실측 **12.30 × 10.60 m** |
| origin | `[-6.13, -6.46, 0]` |
| occupied_thresh / free_thresh | 0.65 / 0.25 |
| 부속 파일 | `library_v3.pgm`, `.data`, `.posegraph` (slam_toolbox 직렬화) |

다른 지도: `library_map`, `library_v2`(+GIMP 편집 백업 2개), `map_home`~`map_home_v5`.
`map_home_v5` 는 79×80 = 3.95×4.00 m 로, 집에서 딴 소형 지도다.

🔴 **BE 에 넘겨야 하는 값** — `library_maps` 테이블 id=`MQTT_MAP_ID`(기본 2)에
`resolution 0.05` / `origin_x -6.13` / `origin_y -6.46` / `width 246` / `height 212`.
이 행이 없으면 `MQTT_POSITION_UNIT=meters` 모드에서 위치 메시지마다
`ResourceNotFoundException` 이 나 트랜잭션이 깨진다. **지도 등록을 meters 전환보다 먼저.**

### 1-2. AI 배포 클론 — `~/Choll` (별도 git clone, 브랜치 `develop`)

저장소(`~/S15P11C101`)와 **다른 클론**이다. AI 실행은 여기서 한다 (모델을
`models/*.engine` 상대경로로 찾으므로 `cd ~/Choll` 필수).

```
~/Choll/models/yolov10s.engine   ← TensorRT 엔진 (저장소 models/ 는 gitignore)
~/Choll/ai/install|build|log
```

🔴 **launch 파일은 `install → build → src` 전부 심링크라 수정이 즉시 반영되지만,
`control_node.py` 등 노드 소스는 `build/` 에 실제 사본이다.** 소스를 고치면 반드시:

```bash
cp ~/S15P11C101/ai/src/person_follow_robot/{launch/follow_robot_launch.py,person_follow_robot/control_node.py} \
   ~/Choll/ai/src/person_follow_robot/...          # 경로 맞춰 개별 복사
cd ~/Choll/ai && colcon build --symlink-install --packages-select person_follow_robot
```

### 1-3. 그 밖에

- `~/choll_logs/<MMDD_HHMMSS>/` — `simple_follow_up.sh` 의 단계별 로그
- `~/.bashrc:143-158` — alias `choll-em` / `choll-fe` / `choll-auto` / `choll-up` / `choll-down`,
  `export ROS_DOMAIN_ID=42`
  ⚠️ `choll-up` / `choll-down` 은 `scripts/choll_up.sh` 를 가리키는데 **그 파일이 없다**
  (`git clean` 으로 삭제됨). 지금 치면 "No such file" 이 난다 → `simple_follow_up.sh` 로
  대체하거나 alias 를 고칠 것.
- `~/S15P11C101/ros2_ws` — STM 시리얼 브릿지 워크스페이스 (같은 저장소 안, 별도 colcon)

---

## 2. 환경 재구성 (노트북에서)

```bash
# 1) 두 워크스페이스 빌드
cd ~/S15P11C101/embedded/Lidar && colcon build --symlink-install
cd ~/S15P11C101/ros2_ws        && colcon build --symlink-install

# 2) upstream 2개는 setup_jetson.sh 가 클론한다 (gitignore 대상, 직접 수정 금지)
#    src/ydlidar_ros2_driver, src/rf2o_laser_odometry

# 3) ROS 미설치 환경에서도 되는 검증 (58개)
cd ~/S15P11C101 && python3 -m pytest \
  embedded/Lidar/src/choll_nav/test/test_nav_logic.py \
  embedded/Lidar/src/choll_mqtt_bridge/test/ -q
```

`nav_logic.py` / `bridge_logic.py` 는 `rclpy` 를 임포트하지 않는 순수 모듈이라
**ROS 없이 로직 검증이 가능하다.** 실기가 없는 날에도 이쪽은 계속 작업할 수 있다.

---

## 3. 미해결 과제 (우선순위 순)

### 3-1. 🔴 장애물 우회 미성립
P2P goal 도달은 SUCCEEDED 로 되지만, 경로 위 박스를 **비켜가지 않고 통과하려 한다**.
근거: `tests/TEST_LOG.md` 2026-08-10 항목 ③. **시연에서 동적 장애물 시나리오는 피할 것.**

### 3-2. 🔴 FE 대상 선택 트랙 ID 불일치
FE 가 보낸 `/select_target` 의 ID 와 현재 ByteTrack ID 가 달라 2초 등록 창에서 특징
수집이 0건이 된다.

```
[reid_node] Target selected: ID=1
[reid_node] Memory Bank initialization failed: no target features collected
```
같은 시각 MQTT `status/target` 의 실제 트랙은 `id: 44`. 08-10 에는 FE 모달이 97 을
보여줬는데 실제는 103 이었고(사람이 카메라에 너무 가까워 ID 가 드리프트), 이번엔
FE 가 `1` 을 보냈다. **AI 파트 영역.** 우회: `auto_select:=true`(= `--follow-only` 기본).

### 3-3. 🔴 최종 yaw 데드존
목표 도달 후 제자리 회전이 안 된다 — 명령 `wz 0.316 rad/s`(18.1 °/s) vs 실측 **−0.02 °/s**.
후보 `min_speed_theta 0.0 → 0.60`, **미적용**.

### 3-4. ⚠️ `nav.launch.py` 개선안이 `git stash@{0}` 에 갇혀 있다
```bash
git stash show --stat stash@{0}
#  embedded/Lidar/src/choll_nav2/launch/nav.launch.py   | 308 +++++---   (120 → 324줄)
#  embedded/Lidar/src/choll_nav2/config/nav2_params.yaml |  14 +
```
`nav2_common.launch.RewrittenYaml` 이 `velocity_smoother.max_velocity[0]` 같은
**리스트 원소를 치환하지 못한다** (`pathify()` 는 인덱스까지 경로화하는데
`updateYamlPathVals()` 종단이 `yaml[key]` 를 문자열 키로 써
`TypeError: list indices must be integers`). stash 판은 DWB 와 velocity_smoother 를
항상 같이 덮어쓰는 `_VELOCITY_PATHS` 로 우회한다.

🔴 **팀원이 AMCL 속도 작업 중인 파일이라 보류했다.** 꺼내기 전에 `cb721bb`(제한
recovery BackUp)와의 양립을 검토하고 팀원과 합의할 것.

### 3-5. ⚠️ BE 측 전제 2개 미확인 (EM 이 못 고침)
`embedded/CLAUDE.md` 의 "BE 측 전제" 절 참조. `MQTT_POSITION_UNIT=meters` 가 아니면
BE 가 `x=1.235` 를 **픽셀 1.235** 로 읽어 구역 판정이 전부 실패한다(→ LED 안 켜짐).
같은 설정이 MOVE 의 `target` 도 `null` 로 만들어 EM 이 명령을 거부한다.

### 3-6. ⚠️ 단순 추종에서 FE 추종 정지 버튼이 무력하다
FOLLOW 게이트는 `goal_forwarder` 에 있고, 단순 추종은 그걸 경유하지 않는다.
AI `fe_bridge_logic.py` 는 FOLLOW_* 를 무시하고 `reid_node` 에 외부 리셋 진입점이 없다.

### 3-7. 선택 — `cmd_vel` 중재자(mux)
추종과 구역 이동을 동시에 살리려면 필요하다. 설계는 합의됨:
AI→`/cmd_vel_follow`, Nav2→`/cmd_vel_nav`, mux 가 유일한 `/cmd_vel` 발행자,
모드는 `/cart/follow_mode` + `/cart/nav_status`. 소스 타임아웃 시 0, 모드 전환 시 0,
후진 클램프, 고정 20 Hz 발행. **미구현.**

---

## 4. 안전 수칙 (실기 작업 시)

- 🔴 **ROS 비상정지는 없다.** 현재 모터 전원 물리 차단도 불가한 상태이므로
  **`Ctrl-C` 가 유일한 정지 수단**이다. 주행 중에는 터미널에 손을 올려 둔다.
- 종료 순서: 구동 명령 발행자(AI/Nav2/teleop) → `/stm/pwm` 0 확인 → 시리얼 브릿지
  → 라이다. 바퀴를 굴리는 쪽을 먼저 끊지 않으면 마지막 명령이 STM 에 남는다.
- 첫 주행 전 **NUCLEO RESET** 한 번.
- `/cmd_vel` 발행자는 항상 정확히 1개.
- 배터리를 보드에 직결 금지. Jetson 은 PD 트리거 케이블(15V/20V)로 급전.
- 라이다 USB 전류 부족 시 어댑터보드 **USB_PWR** 에 5V 보조 급전(벅컨버터).

## 5. 팀원 작업 영역 — 건드리지 말 것

- `embedded/Lidar/src/choll_nav2/launch/nav.launch.py` (속도 인자)
- `embedded/Lidar/src/choll_nav2/config/nav2_params.yaml` (AMCL·속도 파라미터)
- `embedded/Lidar/src/ydlidar_ros2_driver`, `src/rf2o_laser_odometry` — upstream,
  **직접 수정·커밋 금지**. 설정은 항상 `choll_*` 쪽 yaml/launch 에서.

## 6. 관측된 정상 수치 (기준선)

이 값들과 다르면 뭔가 잘못된 것이다.

| 항목 | 정상값 | 비정상일 때 |
|---|---|---|
| `/scan` | 6~12 Hz (실측 11.4) | 라이다 USB 전류 부족 |
| `/odom_rf2o` | 10 Hz | — |
| `/odom_zupt` | **10 Hz** | 18.9 Hz = `zupt_node` 중복 기동 |
| `/odometry/filtered` | 20 Hz | — |
| `/robot_pose` | 10 Hz | 무발행 = `map→odom` TF 없음 → AMCL lifecycle 확인 |
| `odom→base_link` 발행자 | **1개** (EKF) | 2개 = rf2o `publish_tf` 가 안 내려갔다 |
| `/cmd_vel` 발행자 | **1개** | 2개 = Nav2 와 AI 동시 구동 |
| MQTT `status/position` | 1.8 Hz | — |
| MQTT `status/target` | 4.6 Hz | — |
| 정지 90초 yaw 표류 | < 3° (실측 2.91°) | ZUPT 미동작 |
| `tegrastats` lfb | 40x4MB 이상 | 10x4MB = CUDA OOM 위험 |

⚠️ `ros2 node list` 로 중복을 판단하지 말 것 — 유령 노드가 잡힌다. 권위 있는 확인은
**`ros2 topic info <토픽> -v` 의 Publisher count** 다.

---

## 7. 젯슨 반납 기록 (2026-08-14)

젯슨을 반납하면서 그 기기에만 있던 것을 전부 원격에 올렸다. **저장소 밖에 남은 것은
없다.** 아래는 재현에 필요한 환경 정보다.

### 7-1. 브랜치 배치

**`em/feature/system-fusion` 하나에 전부 들어 있다.** 작업 중에는 셋으로 나눠 두었으나
팀원의 AMCL 속도 작업이 끝나 2026-08-14 에 통합했다.

| 브랜치 | 내용 | 상태 |
|---|---|---|
| **`em/feature/system-fusion`** | **전부** (코드·문서·스크립트·지도) | 정본 |
| `em/feature/nav-velocity-args` | `nav.launch.py` 속도 인자화 | 통합됨 — 되돌릴 때 대비해 남겨 둠 |
| `em/assets/maps` | 지도 8종 62MB | 통합됨 — 위와 동일 |

지도는 `maps/` 에 있다. 실행 시에는 `~/maps/` 로 복사해야 한다 — 런치·스크립트가
거기서 찾는다(`simple_follow_up.sh` 기본값 `~/maps/library_v3.yaml`).

```bash
cp -a maps/library_v3.* ~/maps/
```

### 7-2. 젯슨 사양

```
JetPack   R36 (release) REVISION 4.7   (JetPack 6.x)
OS        Ubuntu 22.04.5 LTS  aarch64
RAM       7.6 GB 통합 메모리 (GPU/CPU 공유) + zram 스왑 3.8 GB
ROS       Humble,  ROS_DOMAIN_ID=42
```

주요 파이썬 패키지 (노트북에서 맞춰야 할 것):

```
torch 2.11.0        torchreid 0.2.5      ultralytics 8.4.102
tensorrt 10.3.0     numpy 1.26.4         opencv-python 4.8.1.78
paho-mqtt 2.1.0     pyserial 3.5         supervision 0.29.1
```

⚠️ `paho-mqtt 2.1.0` 이라 콜백 API v1/v2 분기가 필요하다 — `mqtt_bridge.py` 가
`hasattr(mqtt, "CallbackAPIVersion")` 로 처리한다. apt 의 1.5.1 을 추가로 깔면
import 우선순위가 꼬인다.

⚠️ **TensorRT 엔진은 GPU 아키텍처별 바이너리라 다른 기기로 옮겨도 안 돌아간다.**
`~/Choll/models/*.engine`(210 MB)은 보존하지 않았다 — 노트북에서 AI 를 돌리려면
그쪽 GPU 로 재빌드해야 한다. 즉 **AI 추종 실기 검증은 젯슨 없이는 불가능하다.**

### 7-3. `~/.bashrc` 설정 (젯슨에 있던 것 — 노트북에 옮길 때 참고)

```bash
source /opt/ros/humble/setup.bash
[ -f ~/ydlidar_ros2_ws/install/setup.bash ] && source ~/ydlidar_ros2_ws/install/setup.bash
[ -f ~/Choll/ai/install/setup.bash ]        && source ~/Choll/ai/install/setup.bash

export ROS_DOMAIN_ID=42

# Nav2 모드 (legacy_control:=false — AI 는 /cmd_vel_legacy 로 격리)
alias choll-em='cd ~/Choll && ros2 launch person_follow_robot follow_robot_launch.py \
  fe_bridge:=true auto_select:=false \
  be_video_ws_url:=ws://i15c101.p.ssafy.io/ws/carts/1/video/publish \
  mqtt_host:=i15c101.p.ssafy.io mqtt_username:=choll mqtt_password:=choll \
  legacy_control:=false'
alias choll-fe='...'      # choll-em 과 내용 동일
alias choll-auto='cd ~/Choll && ros2 launch person_follow_robot follow_robot_launch.py'

alias choll-up='bash ~/S15P11C101/embedded/Lidar/scripts/choll_up.sh'
alias choll-down='bash ~/S15P11C101/embedded/Lidar/scripts/choll_up.sh --down'
```

⚠️ `choll-em` 은 **`legacy_control:=false`** 라 **Nav2 구성**이다. 단순 추종에는 쓸 수
없다 — 그건 `scripts/simple_follow_up.sh` 다. 이름이 헷갈려 실제로 시간을 버린 적이 있다.

### 7-4. 하드웨어 배선 메모

| 항목 | 값 |
|---|---|
| 라이다 | YDLIDAR X4 Pro, baud **128000**(115200 아님), 싱글채널 |
| 라이다 TF | `base_link → laser_frame` = x +0.05, y 0, **z 0.32**(실측) |
| 차체 | `base_link`(구동륜 차축 정중앙) 기준 front +0.10 / rear −0.50 / 좌우 ±0.22 |
| 구동륜 중심간 | **0.42 m** (실측. yaml 의 0.38 과 4 cm 차이) |
| 바퀴 유효반지름 | 0.0587 m (스펀지 타이어 — 하중·속도에 따라 변함) |
| 엔코더 | 68160 counts/rev, 184809 counts/m |
| STM 개루프 | `PWM = 10 x wheel_rad/s`, **데드존 ≈ PWM 17~20** |
| 전원 | 배터리 직결 금지. Jetson 은 PD 트리거 케이블(15V/20V) |
| 라이다 전류 부족 시 | 어댑터보드 **USB_PWR** 에 5V 보조 급전 (벅컨버터, 보조배터리 비권장) |

### 7-5. 젯슨 고유 함정 (노트북에서는 안 나올 것들)

- **통합 메모리 `lfb`** — CUDA 할당은 연속 물리 블록이 필요하고 zram 스왑은 못 쓴다.
  `tegrastats` 의 `lfb` 가 4MB 급이면 총 RAM 이 남아도 `reid_node` 가 죽는다.
- **VS Code + Claude Code 확장이 1.7 GB** 를 쓴다 — AI 스택(1.9 GB)과 맞먹는다.
  실기 검증 시에는 순수 SSH 터미널을 쓰는 편이 낫다.
- **무선 멀티캐스트 차단** — 공유기가 클라이언트 간 멀티캐스트를 막아 노트북 RViz 가
  젯슨을 못 찾는다. `scripts/fastdds_unicast_peers.xml` 로 우회한다.
- **이미지 편집기가 하나도 없다**(gimp/krita/pinta 전부 미설치) — 지도 편집은
  `scripts/map_view.py`(렌더) + `scripts/map_paint.py`(좌표로 칠하기)로 했다.
  노트북에서는 GIMP 를 쓰면 된다 (⚠️ PGM/Raw 로 **내보내기**, XCF 저장 금지).
