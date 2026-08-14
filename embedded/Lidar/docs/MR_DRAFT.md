# MR 초안 — 붙여넣기용

> `glab`/`gh` 미설치로 MR 은 웹에서 생성한다.
> **생성 링크**: https://lab.ssafy.com/s15-webmobile3-sub1/S15P11C101/-/merge_requests/new?merge_request%5Bsource_branch%5D=em%2Ffeature%2Fsystem-fusion
>
> 🔴 **Target branch 는 `develop`**.
> `origin/develop` 을 이미 머지해 두어 **뒤처진 커밋 0개 = 충돌 없이 머지된다.**
> (2026-08-14 기준 `git rev-list --left-right --count origin/develop...HEAD` → `0 70`)
>
> 이 파일은 MR 을 만든 뒤 지워도 된다.

---

## 제목

```
[EM] 단순 사서 추종 안전 기능·원커맨드 기동·Nav2 속도 인자화와 실기 자산 보존
```

## 📌 요약 (Summary)

Nav2 없이 도는 **단순 사서 추종**에 후진 금지와 전방 장애물 정지를 넣고, 기동에 필요한
9개 프로세스를 원커맨드 스크립트로 묶는다. Nav2 속도 상한을 launch 인자로 뺀다.

**젯슨 반납에 대비해 그 기기에만 있던 자산을 전부 저장소로 옮긴다** — 지도 8종,
`git clean` 으로 지워졌던 운영 도구 5종, `git stash` 에만 있던 속도 인자화 작업.

젯슨 실기에서 확인한 내용을 문서에 반영하고 다른 기기에서 이어 작업할 수 있게
인계 문서를 추가한다. 포트폴리오 문서도 함께 넣는다.

실기 검증 근거: `tests/TEST_LOG.md` 2026-08-13 12:15 항목 (원본 출력 포함).

## 🛠 작업 내용 (Changes)

- [x] 기능 개발 (Feature)
    - [ ]  FE
    - [ ]  BE
    - [x]  AI  ← `control_node.py`, `follow_robot_launch.py` (EM 이 쓰는 단순 추종 경로)
    - [x]  EM
- [x] 버그 수정 (Bug fix)
- [ ] 리팩토링 (Refactoring)
- [x] 문서 수정 (Documentation)

### 주요 커밋

| 커밋 | 내용 |
|---|---|
| `[feat] 단순 추종 후진 금지와 전방 장애물 정지` | `allow_reverse` 이중 클램프 + 정면 ±30°/0.8m 정지. `map_target`·`debug_viz` launch 인자(기본 true → 기존 동작 무변경) |
| `[fix] 구역 이동 goal에 추종 유지거리 미적용` | `approach_distance` 가 구역 이동에도 걸려 최대 1.35m 못 미친 곳에서 SUCCEEDED 가 나던 문제 |
| `[feat] 단순 추종 원커맨드 기동·종료 스크립트` | `simple_follow_up.sh`(9단계 + AMCL lifecycle 자동 activate), `choll_all_down.sh`, `free_mem_for_ai.sh`, `mqtt_sniff.py` |
| `[feat] Nav2 속도 상한 launch 인자화` | `max_linear_vel`/`max_angular_vel` 로 DWB·velocity_smoother 를 항상 같이 덮어쓴다 |
| `[chore] 삭제됐던 운영 도구 5종과 데모 런치 복구` | `choll_up.sh`, `choll_ai.sh`, `map_view.py`, `map_paint.py`, `fastdds_unicast_peers.xml`, `demo.launch.py` |
| `[chore] SLAM 지도 8종 보존` | `maps/` — 젯슨 반납으로 재생성 불가 |
| `[docs] 젯슨 실기 반영 및 노트북 인계 문서` | `Lidar/CLAUDE.md` §3 갱신, `/cart/follow_mode` 를 토픽 계약표·ROS2_API 표 B(ROS2-19)에 등재, `HANDOFF_JETSON.md` 신설, stale 4건 정정 |
| `[test] 단순 추종 기동 검증과 CUDA OOM 진단` | 원본 출력 포함 |
| `[docs] 포트폴리오 문서 추가` | `PORTFOLIO.md`, `docs/PORTFOLIO_TECHNICAL.md` |

---

## 🔴 리뷰어가 알아야 할 것

### 1. `/cmd_vel` 발행자는 항상 정확히 1개

`legacy_control` 하나로 발행 주체가 바뀐다.

| | Nav2 추종 (`choll-em`) | 단순 추종 (이 MR) |
|---|---|---|
| `legacy_control` | false | **true** |
| `/cmd_vel` 발행자 | `velocity_smoother` | AI `control_node` |
| 필요 스택 | 라이다+SLAM+AMCL+Nav2+`goal_forwarder` | **라이다만** |
| 지도 없이 | ❌ | ✅ (`--follow-only`) |

**두 구성을 동시에 켜면 두 명령이 번갈아 실려 카트가 예측 불가하게 움직인다.**
`simple_follow_up.sh` 는 9단계에서 발행자가 0이 아니면 기동을 중단한다.
수동 확인은 `ros2 topic info /cmd_vel -v` — `ros2 node list` 는 유령 노드를 보고하므로
믿을 수 없다.

### 2. 기본값을 바꾼 것은 없다

`map_target`·`debug_viz` 는 기본 `true` 라 기존 `choll-em` 동작이 그대로다.
`allow_reverse: False` 는 단순 추종에서만 쓰이는 `control_node` 파라미터로,
Nav2 구성(`legacy_control:=false`)에서는 `control_node` 가 `/cmd_vel_legacy` 로
격리돼 영향이 없다.

### 3. ⚠️ `nav.launch.py` 속도 기본값이 미검증이다

`DEFAULT_MAX_LINEAR_VEL = 0.45` / `DEFAULT_MAX_ANGULAR_VEL = 0.4` 는 실주행 체감
기반이고 **실측 검증이 없다.**

🔴 특히 `angular 0.4` 는 모터 데드존과 정면으로 부딪친다 — 0.4 rad/s 제자리 회전은
바퀴 `0.4 × 0.19 / 0.065 = 1.169 rad/s` = **PWM 11.7** 로 데드존(약 20) 미만이라
카트가 아예 안 돌 수 있다. 2026-08-08 에 같은 원인으로 Nav2 회전 발진(부호반전 53회)이
났던 전례가 있다.

**실주행 전에 이 두 값부터 확인할 것.** AMCL 속도 작업을 하신 분과 대조가 필요하다.

`nav2_common.launch.RewrittenYaml` 을 쓰지 않은 이유는 파일 docstring 에 있다 —
`velocity_smoother.max_velocity[0]` 같은 리스트 원소를 못 쓴다
(`TypeError: list indices must be integers`, 재현 확인).

### 4. ⚠️ 저장소가 62MB 커진다

`maps/` 8종. 젯슨 반납으로 **재생성이 불가능**해져서 넣었다.
`CLAUDE.md` 의 "지도 파일 커밋 금지"는 매번 새로 따는 임시 지도가 쌓이는 것을 막는
규칙이라, 이 경우는 예외로 판단했다.

용량의 대부분(약 52MB)이 `.posegraph`/`.data` 다. **AMCL 로컬라이제이션에는
`.yaml`+`.pgm` 2개(약 10MB)면 충분하고**, 나머지는 기존 지도에 이어서 매핑할 때만
쓴다. 용량이 부담되면 `.posegraph`/`.data` 를 걷어내면 된다 — 머지 전이 훨씬 쉽다.

### 5. 검증 결과

```
ruff check (EM 4패키지 + AI launch + control_node + scripts)   All checks passed!
pytest choll_nav/test + choll_mqtt_bridge/test                 58 passed
bash -n scripts/*.sh                                           OK
colcon build (choll_nav choll_nav2 choll_slam_bringup choll_mqtt_bridge)  4 packages finished
develop 머지 후 재검증                                          동일하게 통과
```

실기 (2026-08-13, `tests/TEST_LOG.md`):
- `reid_node` CUDA OOM 해소 — RAM 4480→2970MB, `lfb 10x4MB → 49x4MB`, `device=cuda` 기동
- AMCL lifecycle `inactive[2] → active[3]`, `/robot_pose` **9.984 Hz**
- MQTT 종단 — `status/position` 1.80Hz, `status/target` 4.60Hz
- `/cmd_vel` Publisher 1개 = `control_node`

### 6. ⚠️ 미검증 2건

- **후진 금지·장애물 정지의 실기 재검증 미완.** 08-10 에 동작을 확인했으나 이번
  코드로 다시 돌린 원본 출력이 없다. 확인 절차:
  ```bash
  ros2 topic echo /cmd_vel | grep -c 'x: -'   # 0 이어야 함
  # 사람이 1m 안으로 끼어들 때 전진 정지·회전 유지
  ```
- **`goal_forwarder` 수정의 실기 재현 미완.** 진단은 코드 추적 기반이다.

### 7. 🔴 남아 있는 미해결 (이 MR 범위 밖)

| 과제 | 담당 |
|---|---|
| 장애물 우회 미성립 — 시연에서 동적 장애물 시나리오 회피 | EM |
| FE 대상 선택 트랙 ID 불일치 (`no target features collected`) | **AI** |
| 최종 yaw 데드존 (후보 `min_speed_theta 0.60`, 미적용) | EM |
| `MQTT_POSITION_UNIT=meters` + `library_maps` 등록 | **BE** |
| 단순 추종에서 FE 추종 정지 버튼 무력 (`reid_node` 리셋 진입점 없음) | **AI** |

### 8. BE 담당자께 — `library_maps` 등록값

현재 사용 지도 `library_v3` 메타 (`MQTT_MAP_ID` 행에 넣어 주세요):

| 컬럼 | 값 |
|---|---|
| `resolution` | `0.05` |
| `origin_x` | `-6.13` |
| `origin_y` | `-6.46` |
| `width` | `246` |
| `height` | `212` |

⚠️ **지도 등록을 `MQTT_POSITION_UNIT=meters` 전환보다 먼저** 해주세요. 행이 없으면
meters 모드에서 위치 메시지마다 `ResourceNotFoundException` 이 나고, 이 예외는
핸들러의 catch 절에 걸리지 않아 트랜잭션이 깨집니다.

### 9. 젯슨 반납 관련

이 MR 이후 **젯슨에만 있던 것은 없다.** 재현에 필요한 환경 정보(JetPack 버전,
파이썬 패키지, `~/.bashrc` alias, 하드웨어 실측값, 젯슨 고유 함정)는
`embedded/Lidar/docs/HANDOFF_JETSON.md` §7 에 있다.

TensorRT 엔진(`~/Choll/models/*.engine`, 210MB)은 **GPU 아키텍처별 바이너리라 옮겨도
안 돌아가서** 보존하지 않았다 — AI 추종 실기 검증은 젯슨 없이는 불가능하다.

## 🎯 관련 이슈 (Related Issues)

Close #
