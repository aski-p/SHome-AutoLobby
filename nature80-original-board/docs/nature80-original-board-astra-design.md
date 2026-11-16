# Nature80 Original 원보드: BLE 코드 수신과 USB 자동 타이핑 설계

작성: 2026-11-16, Astra 설계 작업. 최종 대상은 사용자가 보유한 **IQUNIX Nature80 Tri-Mode 초기형의 기존 메인보드**다. 별도 개발 보드 구매는 이 설계의 필수 단계가 아니다. 현재 결과물은 원보드 확장 설계와 호스트에서 검증할 수 있는 소유권 정책 코드이며, 실물에 설치할 수 있는 펌웨어는 아니다. 원보드 이식·설치 가능성 판정은 **미확인**이다.

## 1. 증거와 설계 가정

원 요구사항은 [전체 개발 지시서](Nature80_Codex_Development_Plan.md), 정적 조사는 [findings](research/findings.md), 설치 제한은 [flash-feasibility](flash-feasibility.md), 실제 읽기 자료는 [PGX USB JSON](../evidence/pgx-usb-readonly.json)을 기준으로 한다. 이 설계 작업은 하드웨어에 쓰거나 제조사 프로그램을 실행하지 않았다.

2026-11-16 14:28 UTC [sysfs 재확인](../evidence/pgx-nature80-astra-readonly.json)에서도 C815:0001과 USB/3 HID descriptor가 기존 자료와 일치했다. 장치 노드를 열거나 USB/HID에 쓰지 않은 조회다. 이 결과는 MCU·PCB revision·복구 경로를 추가로 확정하지 않는다.

| 구분 | 현재 근거 | 설계에 미치는 영향 |
|---|---|---|
| 확인됨 | C815:0001, `IQUNIX N80 Mechanical Keyboard`, HID 3개 | 기존 장치의 인터페이스를 이해하는 기준이며 다른 장치에 ID를 복제하는 설정값이 아님 |
| 확인됨 | interface 0: boot keyboard 8 B, interface 1: FF60 32 B IN/OUT, interface 2: mouse/consumer/system 및 report ID 6 확장 keyboard | 실제 포트는 8 B만 쓰는 새 USB 장치를 만들지 않고 기존 report 경로와 모드 정책을 보존해야 함 |
| 가능성 있음 | 공개 Aura 분해 사진의 nRF52833, 통합 PC 앱의 52833 관련 debug 문자열 | 사용자 초기형 MCU 확인으로 사용할 수 없음 |
| 미확인 | USB 소유 MCU, BLE 소유 MCU, 두 기능의 동일 칩 여부 | 아래 A/B 분기 중 하나를 증거로 선택해야 함 |
| 미확인 | 초기형 정확한 소스, GPIO, 메모리 맵, 설치·서명 계약, 복구 이미지/절차 | 컴파일 가능 코드만으로 실물 설치를 진행할 수 없음 |
| 미확인 | USB 모드에서 BLE GATT 동시 운영 | 기존 모드 스위치가 RF를 끄는지, 스택이 동시 연결을 허용하는지 확인 필요 |

FF60 report는 스마트폰 수신 통로가 아니며 QMK/부트로더 증거도 아니다. `bcdDevice=1.00`은 검증된 펌웨어 버전이 아니다. Aura용 JSON의 논리 6×17 좌표를 GPIO나 초기형 핀맵으로 사용하지 않는다. 모르는 칩 핀, 주소, 부트로더 이름, 복구 명령은 이 문서에 채워 넣지 않는다.

## 2. 원보드 확장 경로와 두 MCU 분기

우선 경로는 **정확한 원보드의 기존 펌웨어 소스를 확장**하는 것이다. 매트릭스, RGB/LED, 배터리·충전, RF, 모드 전환, 기존 HID를 유지한 채 GATT와 합성 키 소스를 추가한다. 소스 없이 새 OS를 통째로 덮어써 동작을 재현하는 접근은 현재 범위에서 실행 가능한 경로로 인정하지 않는다.

### A. USB와 BLE를 같은 MCU가 소유하는 경우

```text
인증된 iPhone
  → 기존 BLE stack + 새 전용 GATT
  → bounded RX queue → nk_engine (단일 worker)
  → synthetic key source ─────────────┐
기존 matrix/Fn/consumer 처리 → physical key source
                                      ↓
                 기존 USB report scheduler의 소유권 중재
                                      ↓
                       원보드 기존 USB peripheral → PC
```

기존 USB 초기화/descriptor를 재사용하며 `firmware/zephyr/src/main.c`의 독립 HID 장치 초기화를 그대로 옮기지 않는다. BLE 스택을 두 개 띄우거나 vendor RF와 경쟁하는 별도 radio ISR을 넣지 않는다. 유선 모드에서 BLE control service를 유지하는 변경은 기존 전력·스케줄러·RF 정책 안에서 수행해야 한다. UART/SPI 등 보드 내 전송은 이 분기에서 불필요하다.

### B. BLE MCU와 USB MCU가 분리된 경우

USB 소유 MCU의 기존 report scheduler가 **최종 타이핑 권한과 물리키 우선권**을 가진다. BLE MCU를 수정하는 것만으로 USB 입력이 생긴다고 가정하지 않는다.

1. 두 MCU의 실물 식별과 기존 연결의 종류·방향·프레이밍·대역폭·오류 처리·업데이트 범위를 확보한다. UART/SPI/I²C 중 어느 것인지도 아직 정하지 않는다.
2. 두 MCU 모두 확장 가능하다면, BLE MCU는 인증·수신을 담당하고 USB MCU는 검증된 명령을 bounded queue로 받아 엔진과 최종 중재를 담당하는 구성을 우선 검토한다. 전체 16 KiB 보관 가능 여부는 USB MCU에서 재산정한다.
3. USB MCU 메모리가 부족해 엔진을 BLE MCU에 둘 경우, 내부 프로토콜은 `session_epoch`, `transfer_id`, `sequence`, 허용된 단일 key press/release, 길이, 오류 검출 및 완료 응답을 갖춰야 한다. 이는 **새 설계 요구사항**이지 발견된 vendor 패킷이 아니다. ACK는 내부 수신과 USB 완료를 구분한다. USB MCU는 재전송된 비영 키를 실행하지 않고, 완료 불명 시 AI session을 폐기한다.
4. USB MCU가 인식한 physical-down/STOP은 BLE MCU 왕복을 기다리지 않고 로컬 AI 허가를 즉시 해제한다. 내부 링크 단절/heartbeat 만료에도 같은 처리를 한다. heartbeat 주기·만료시간은 기존 링크 지연 실측 후 정하며 watchdog은 USB MCU에서 독립적으로 동작한다.
5. USB MCU에 소스 확장점이 없고 기존 링크가 안전한 합성키 주입·완료·취소를 지원한다는 증거도 없다면 B 경로는 막힌다. RF 칩의 BLE capability나 앱의 HID 설정 UI로 이 조건을 대체하지 않는다.

원보드가 이 둘과 다른 구조면 증거에 맞춰 분기를 다시 작성한다. 대체 PCB/외부 동글은 현재 원보드 목표의 완료로 보고하지 않는다.

## 3. GATT·신뢰 경계·수신 흐름

[기존 v1 wire contract](ble-protocol.md)를 원보드 확장에 재사용하는 **제안**이다. 현재 출하된 Nature80에 아래 서비스가 있다고 주장하지 않는다.

| 용도 | UUID / 계약 |
|---|---|
| 전용 service | `9ee10001-7c90-4f43-b8f6-31ed8c6a0001` |
| RX | `9ee10002-7c90-4f43-b8f6-31ed8c6a0001`, authenticated write-with-response |
| TX | `9ee10003-7c90-4f43-b8f6-31ed8c6a0001`, notify, CCC 인증 및 활성 확인 |

이 서비스를 표준 BLE HID로 위장하지 않는다. 기존 BLE 키보드 서비스와 bond 슬롯을 유지하고 AI 제어용 enrolled identity를 별도 관리한다. 기존 키보드에 페어링된 모든 호스트에게 자동 타이핑 권한을 주지 않는다. 신규 등록은 로컬 물리 동작으로 연 짧은 창에서만 허용한다. 암호화·MITM 인증·bond·enrollment가 모두 필요하다. 화면 없는 원보드에서는 개발보드의 UART `printk` passkey 방식을 재사용할 수 없다. 공식 stack의 키보드 입력 passkey 절차 또는 검증 가능한 OOB 방식 중 실제 하드웨어가 지원하는 방식을 확정해야 한다. 그 경로가 없으면 Just Works로 낮추지 않고 AI 등록 기능을 비활성화한다. 기존 키보드 bond와 RF 설정을 지우는 reset 방법은 만들지 않는다.

RX callback은 최소 검증 후 프레임 조각과 연결 generation을 복사한다. 실제 엔진 호출·SHA256·키 생성은 단일 worker에서 한다. 기본 MTU 23의 20 B 조각에서도 동작하고 최대 140 B frame만 누적한다. 16 KiB 전체 수신→SHA256→지원 문자 전수 검사→ARM→새 물리 확인→앱 START 순서이므로 검증 전 부분 타이핑은 없다. v1은 US ANSI ASCII printable/LF/TAB만 지원하며 Unicode/한글/CR은 ARM에서 거부한다. 기존 일반 키보드의 한글 입력 기능을 제거한다는 뜻이 아니다.

BLE reconnect, bond 삭제, 인증 하락, CCC 해제, 앱 중지, timeout, mode 변경은 세션을 폐기하고 자동 재개하지 않는다. 이전 generation의 queued RX/START/USB 완료를 새 세션의 허가로 사용하지 않는다. 전체 승인된 텍스트는 RAM에만 유지하고 종료 시 기존 엔진이 지운다. 앱에는 코드·cursor·영문 입력·편집기 자동완성 확인이 여전히 필요하다. COMPLETE는 HID 완료이며 IDE 내용 일치 확인이 아니다.

## 4. 기존 HID와 합성 입력의 소유권

**원칙: 물리 입력과 AI modifier를 OR로 합치지 않는다.** 사용자가 Ctrl을 누르는 동안 AI의 `c`를 합치면 Ctrl+C가 되기 때문이다. 전체 물리키/Fn/consumer 활동이 없는 동안에만 합성 키가 endpoint를 빌린다. 물리키 activity는 AI 허가를 철회하고 원래 입력을 우선 처리한다.

기존 엔진은 press와 zero-release를 `nk_platform.hid_send`에 보낸다. 원보드 adapter는 zero를 'AI가 소유한 키 해제'로 해석해야 한다. 물리적으로 눌린 Ctrl/키까지 전부 0으로 보내면 안 된다. [새 portable 정책](../firmware/nature80/README.md)은 8-byte boot projection에서 이 구분을 구현한다. 확장 report ID 6 bitmap과 boot report가 같은 물리 상태를 표현하는 경로인지는 실제 소스로 확인하며, 같은 합성키를 두 경로에 중복 전송하지 않는다. NKRO 사용 중 합성키를 어떻게 encode할지는 기존 protocol-mode 선택 경로에 연결해야 한다. mouse/consumer/system report와 host LED output 처리는 기존 기능을 보존한다. 이 작업에서 장치로 Output/Feature report를 보내지 않는다.

| 사건 | 즉시 정책 | owner가 수행할 작업 |
|---|---|---|
| physical-down/Fn/consumer | callback에서 취소 latch, AI 허가 철회 | 스캔의 물리 transition을 기존 FIFO에 보존하고 `nk_human_key`; AI release는 물리 상태를 보존 |
| 일반 physical-up | 물리 상태 갱신 | AI 자동 resume 금지; 새 확인+RESUME 필요 |
| 로컬 STOP | 최우선 latch, 새 비영 AI report 금지 | `nk_emergency_stop`, AI 소유키 해제; 사람의 현재 키는 유지 |
| BLE 단절/권한 상실/overflow | STOP과 동일 | generation 폐기, `nk_disconnected` 또는 emergency stop |
| USB suspend/reset/disconnect/모드 변경 | AI 금지 | 취소·완료불명 표시; 복귀 시 원래 physical baseline 복원, AI 재개 안 함 |
| USB 완료 timeout/short write | AI fault latch | 같은 비영 report 재전송 금지; endpoint idle 확인 후 AI 해제 상태만 복원 |

확인용 키 조합/STOP 키 조합의 실제 위치는 핀맵·Fn 처리·사용자 기존 단축키를 확인한 뒤 선택한다. 임의 GPIO나 개발보드 sw0~sw3를 Nature80 키로 지칭하지 않는다. 확인 조합도 물리 활동으로 먼저 AI를 멈추고, 조합이 모두 해제된 뒤 새 확인을 사용한다. modifier가 눌린 상태로 START를 허용하지 않는다.

### 비동기 USB와 실행 규율

하나의 worker가 엔진과 정책을 소유하고 재진입하지 않는다. ISR/BLE/USB callback은 데이터 복사·원자적 취소 latch·완료 표시만 한다. endpoint 제출은 기존 USB scheduler 한 곳으로 직렬화한다. 제출마다 독립 token/generation을 두고 **동시에 하나의 합성 report만 in-flight**로 둔다. report buffer는 USB 완료 또는 검증된 controller 취소까지 불변·유효해야 한다. timeout 이후 버퍼를 재사용하거나 늦은 callback을 다음 전송 완료로 간주하지 않는다.

이미 USB controller에 제출된 press는 STOP으로 되돌릴 수 없다. 취소 latch 이후 새 press를 막고 완료/idle 후 release를 우선 보낸다. STOP이 언제나 0 ms 이내라는 약속을 하지 않는다. 측정할 지연은 `스캔/IRQ 감지 + scheduler 대기 + in-flight 남은 시간 + release 완료`이며 RF/LED 부하와 suspend 경우를 분리한다. USB가 끊긴 동안에는 host에 release를 전달할 수 없으므로 완료 성공으로 처리하지 않는다.

정책 `n80_hid_ai()`의 true는 **정책 수락**일 뿐이다. `hid_send`의 true는 해당 report가 실제 USB 완료되고 중간 취소가 없을 때만 반환한다. 물리 활동이 완료 대기 중 발생하면 엔진을 재진입시키지 않고 false를 반환하여 현재 문자는 보수적으로 abort한다. 제출된 문자는 일부 입력됐을 수 있으므로 재전송하지 않는다. worker 경계에서 감지한 물리 활동은 `nk_human_key`로 PAUSED가 가능하지만, in-flight 경합은 완료 불명 안전성을 위해 ABORTED가 될 수 있다.

새 정책 모듈은 snapshot을 저장할 뿐 물리 tap FIFO가 아니다. 보드 adapter는 press/release 전이를 보존하는 기존 queue를 유지해야 한다. AI 때문에 스캐너나 물리키 경로를 장시간 block하지 않는다. 현재 엔진의 동기 `hid_send`는 completion 대기 동안 urgent latch와 기존 물리 scheduler를 진행할 수 있는 task 구조가 필요하며, 이를 확보 못하면 비동기 엔진 인터페이스 개편 후 통합한다.

## 5. 재사용 인터페이스와 아직 없는 원보드 연결

| 기존 정확한 인터페이스 | 원보드 재사용 / 남은 작업 |
|---|---|
| `nk_init(nk_engine *, const nk_platform *)` | 하나의 static engine; 원보드 수명·owner 연결 필요 |
| `nk_connected`, `nk_disconnected`, `nk_feed`, `nk_tick` | 인증/CCC 이후 연결, 세션별 RX, tick ≤10 ms 권장. 이 주기는 USB 지연 보장이 아님 |
| `nk_physical_confirm`, `nk_human_key`, `nk_emergency_stop` | 스캔/Fn/STOP에 연결; 현재 원보드 연결 코드 없음 |
| `nk_platform.now_ms`, `authorized_peer`, `notifications_enabled` | 원보드 clock·BLE stack·allowlist callback 구현 필요 |
| `nk_platform.hid_send(ctx, report[8])` | 원보드 native HID scheduler + 정책 + 실제 완료 연결 필요. raw policy true로 대체 금지 |
| `nk_platform.notify(ctx, frame, size)` | 21 B 전체 frame을 복사/소비하고 MTU-3로 분할; 연결 변경·실패는 abort |
| `nk_us_report`, `nk_sha256` | ASCII mapping와 digest 재사용; IME·IDE 정확성을 보장하지 않음 |
| `n80_hid_init/activity/physical/grant/ai/stop/snapshot` | 새 offline boot-report 정책. grant는 기존 승인 후에만; transport/핀맵/인증 구현 아님 |
| `nk_board_human_activity` (Zephyr 실험 adapter) | 예제 취소 hook일 뿐 원보드 scan hook 아님 |

원보드 BSP, USB report packing/NKRO 모드 선택, BLE stack binding, 전원/충전/RGB/Fn 드라이버, 내부 MCU link, 부트로더/링커/복구 구성은 **아직 구현되지 않았다**. 기존 Zephyr 코드는 별도 nRF52840 DK의 미검증 실험 adapter다. 이것을 빌드 대상으로 이름만 바꿔 Nature80 이미지라 할 수 없다.

## 6. nRF52833 가정의 자원 계획

기존 조사에 인용된 [Nordic 공식 제품 사양](https://www.nordicsemi.com/Products/nRF52833)은 512 KiB flash/128 KiB RAM 및 USB/BLE 기능을 설명한다. **실물 칩이 맞는 경우에만** 아래 예산을 적용한다. usable 영역은 bootloader/RF stack/settings 예약량을 확보한 뒤 계산한다. 실물 MCU 확정이나 동시 동작 검증을 칩 사양으로 대체하지 않는다.

| 항목 | 추정/확정 구분 | 계획량 |
|---|---|---:|
| `nk_engine` 내 text | 코드 상수로 확정 | 16,384 B |
| frame + previous + digest | 코드 배열로 확정 | 300 B |
| 엔진 나머지 필드·alignment | target ABI 측정 필요 | 약 100~200 B |
| RX 16개 × 약 156 B | 원보드용 제안, 확정 아님 | 약 2.5 KiB |
| worker stack / SHA 작업 | stack high-water 측정 필요 | 초기 예산 4 KiB |
| HID/상태/작은 TX queue | 설계 예산 | 약 1 KiB |
| 추가 기능 RAM 합계 | BLE 자체 비용 제외한 추정 | 약 24 KiB, 32 KiB 상한 목표 |
| C core/정책 flash | compiler map 필요, 추정 | 초기 16~32 KiB 예약 목표 |
| BLE stack/기존 RF·LED·scan·USB/boot/settings | 현재 모름 | 임의 값 배정 금지 |

flash map, ELF section, `sizeof(nk_engine)`, link map, worst-case stack, queue high-water를 target 빌드에서 기록한다. host `sizeof`는 64-bit pointer 영향 때문에 target 값이 아니다. 원본 peak RAM + 신규 peak + 여유가 usable RAM을 넘으면 기능을 축소하거나 v2를 설계한다. 16 KiB max를 조용히 낮추면 기존 v1 계약과 앱이 어긋나므로 capability/version 변경이 필요하다. 전체 수신 검증 원칙을 포기하고 검증 전 스트리밍 입력하는 방식으로 맞추지 않는다.

PGX aarch64 호스트 측정값은 `sizeof(nk_engine)=16808`, `sizeof(n80_hid_policy)=17` B다. 이것은 64-bit host ABI 결과이며 nRF52833 또는 미확인 USB MCU의 RAM 실측으로 사용하지 않는다.

USB 모드에서도 RF가 살아야 하므로 배터리 소모·충전 발열·suspend·remote wakeup·mode switching을 별도 측정한다. USB suspend 중 AI 때문에 임의 remote wakeup하지 않는다. RF/2.4 GHz 기능의 proprietary 라이브러리와 라이선스가 빠지면 원보드 기능 보존 조건을 충족하지 못한다. USB 1 ms endpoint interval을 타이핑 속도 보장으로 해석하지 않는다.

## 7. 완료 조건과 현재 한계

원보드 완료는 (1) 정확한 revision 소스와 복구 증거, (2) native 기능 회귀 통과, (3) 유선 USB + 인증된 BLE 수신 동시 동작, (4) 물리키/STOP 우선 및 완료불명 재전송 금지, (5) 개인 PC에서 실제 텍스트 비교가 모두 있어야 한다. 현재는 이 중 실물 조건을 충족하지 않았다. 별도 개발 보드 검증 없이도 소스 조사·호스트 모의시험·설계는 계속할 수 있지만, 그 결과로 firmware 접근성 gate가 열리지는 않는다.

구체적인 증거 gate와 다음 작업은 [이식·복구 실행 계획](nature80-original-board-astra-implementation-plan.md)에 있다.

### 이번 호스트 검증 결과

2026-11-16 14:34 UTC PGX GNU C 13.3.0에서 C11 strict compile/run, ASan+UBSan compile/run, CMake configure/build, CTest의 **7개 실행 항목이 모두 exit 0**으로 완료됐다. CTest는 기존 엔진과 새 정책 **2개 테스트 모두 통과**했다. 새 정책은 기존 엔진의 97문자 mapping, 물리키/modifier 보존, STOP, 자동 재개 금지, 허용하지 않은 키 거부를 확인했다. 소스 해시·명령·출력은 [host validation JSON](../evidence/nature80-astra-host-validation.json)에 있다. USB/BLE·실제 입력·원보드 설치 시험은 포함하지 않는다.
