# Nature80 AI Keyboard 프로젝트: Codex 실행 지시서

> **실행 목적:** IQUNIX Nature80 Tri-Mode 키보드를 기반으로, 개인 스마트폰 앱에서 Claude 또는 GPT로 생성한 코드를 키보드로 전송하고, 키보드가 USB HID 입력으로 **개인 PC**에 타이핑하는 시제품을 만든다.
>
> **우선 원칙:** 기존 키보드를 손상시키지 않는다. 회사 보안 정책을 우회하지 않는다. 모든 초기 개발·테스트는 개인 장비와 허가된 데이터로 수행한다.

## 0. Codex에게 요청하는 최종 작업

너는 임베디드 시스템·USB HID·Bluetooth LE·모바일 앱 개발을 담당하는 시니어 엔지니어다. 아래 확인된 증거에 근거하여 **읽기 전용 하드웨어 조사 → 기술 타당성 판정 → 앱 및 프로토콜 구현 → 가상 장치/개발 보드 테스트 → 실제 키보드 이식 가능성 판단** 순으로 작업하라.

- 가능하면 계획만 쓰지 말고, **지금 접근 가능한 PGX 환경에서 실행할 수 있는 실제 소스코드·테스트·문서**까지 작성하라.
- 알려지지 않은 사실을 추정으로 확정하지 말고 `확인됨 / 가능성 있음 / 미확인 / 불가`로 표기하라.
- 기존 Nature80에 **펌웨어 쓰기, DFU 진입, 부트로더 잠금 해제, USB HID Output/Feature Report 전송, 장치 리셋, 키보드 키 입력 주입**을 하지 마라. 이런 동작은 별도 승인 후 진행한다.
- 현재 연결된 키보드를 계속 정상 사용해야 하므로 장치의 점유·분리·드라이버 변경도 하지 마라.
- 이 프로젝트를 보안 우회, 회사 장치 식별정보 복제/위장, 정책 회피, 비인가 코드 반출 수단으로 만들지 마라.
- 불가피하게 하드웨어 자료가 부족하면, 그 지점은 명확히 보류하고 다른 개발 가능한 작업을 계속하라.

## 1. 확정된 요구사항

1. **AI 안경·화면 촬영·PC 소스 읽기 기능은 1차 버전에서 제외**한다.
2. 사용자는 **iPhone 앱**에 질문을 직접 입력한다.
3. 앱에서 **Claude / GPT** 제공자를 선택해 코드를 생성한다.
4. 생성된 **코드 블록만** 미리보기·수동 승인 후 전송한다. AI 답변의 설명 문구가 IDE에 섞여 입력되면 안 된다.
5. 키보드는 휴대폰으로부터 텍스트를 받아, 기존 **USB 케이블로 연결된 PC에 일반 키보드 입력 신호를 발생**시킨다.
6. 회사 PC에는 새 프로그램을 설치하거나 실행하지 않는다. 그러나 **회사에서 개조 키보드·자동 입력·외부 AI 사용을 명시적으로 승인하기 전에는 회사 PC에서 사용하지 않는다.**
7. 사용자 입력은 언제든 중단 가능해야 한다. 긴 텍스트는 블록 단위 전송·검증한다.
8. Nature80에 이식이 불가능하더라도 앱과 BLE 전송 계층은 재사용 가능하게 작성한다.

### 목표 데이터 흐름

```text
iPhone 앱 ──(사용자 질문)──> 승인된 AI API 중계 서버 ──> Claude API / OpenAI API
   ▲                          │
   └──────(코드 생성 결과)────┘
   │
   └──(코드 미리보기 / 수동 승인)
   │
   └──(BLE GATT 전송; 키보드의 확장 펌웨어가 필요함)
                       ↓
              IQUNIX Nature80
                       │
                USB HID 키 입력
                       ↓
                 개인 PC의 IDE
```

**주의:** 키보드가 PC로부터 선택한 코드·클립보드·프로젝트 상태를 읽을 수 있다는 가정을 하지 않는다. 이는 단방향 타이핑 시제품이다.

## 2. PGX에서 이미 실제로 확인한 자료 (읽기 전용 실측)

대상 PC: Linux PGX `thinkstationpgx-11d3`; USB 유선으로 연결된 Nature80.

| 속성 | 실측 값 |
| --- | --- |
| USB 제품 문자열 | `IQUNIX N80 Mechanical Keyboard` |
| 제조사 문자열 | `MM` |
| VID:PID | `c815:0001` |
| USB 연결 경로(당시) | `/sys/bus/usb/devices/5-1` |
| USB 규격 | `2.00` |
| USB bcdDevice | `1.00` (**펌웨어 버전으로 단정 금지**) |
| HID 인터페이스 | 3개 |
| 일반 키보드 HID | 존재 |
| 제조사 정의 HID | Usage Page `0xFF60`, 입력 32바이트, 출력 32바이트, Report ID 없음 |
| 제조사 HID hidraw 경로(당시) | `/dev/hidraw4` (**경로는 재연결 시 바뀔 수 있음**) |
| 기타 HID | 마우스·멀티미디어·확장 키보드 입력 |

제조사 HID Report Descriptor 원본(해당 인터페이스):

```text
06 60 ff 09 61 a1 01 09 62 15 00 26 ff 00
95 20 75 08 81 02 09 63 15 00 26 ff 00
95 20 75 08 91 02 c0
```

해석: Vendor-defined Usage Page 0xFF60, 32바이트 Input/Output Report. **QMK Raw HID 기본 Usage 값과 유사하나, 이 사실은 QMK 펌웨어 사용·QMK 프로토콜 호환·펌웨어 플래싱 가능성을 입증하지 않는다.** PC로 노출된 USB HID 출력 인터페이스는 스마트폰에서 BLE로 키보드에 명령을 보낼 수 있다는 증거도 아니다.

### 외부 공개 자료로 알려진 점과 한계

- 초기 Nature80 분해 리뷰에 **Nordic nRF52833**이 등장한다는 정보가 있음.
- **사용자 실물의 MCU/PCB 리비전은 아직 확인되지 않음.** 무선 MCU와 USB HID 동작 담당 MCU가 같은지 단정하지 않는다.
- Nature80 Tri-Mode 제품은 제조사 전용 펌웨어를 사용하는 것으로 알려져 있음.
- Nature80 무선 모델용 **전체 펌웨어 소스, 사용자가 직접 빌드하는 절차, 임의 펌웨어 설치·복구 절차는 아직 확보하지 못함.**
- QMK, ZMK, Nordic SDK의 하드웨어 지원은 Nature80 펌웨어를 곧바로 교체할 수 있다는 의미가 아니다.

### 공식 자료 조사 출발점

- https://iqunix.com/pages/iqunix-super-nature-80
- https://iqunix.com/pages/iqunix-super-custom-keyboard-kit-user-guide
- https://docs.iqunix.com/NATURE80_manuals
- https://docs.qmk.fm/features/rawhid
- https://www.nordicsemi.com/Products/nRF52833

## 3. Phase 0: Nature80의 펌웨어 접근성 조사 (가장 먼저 실행)

PGX에서 **조회·정적 분석만** 수행해 아래를 확정하라.

1. `lsusb -d c815:0001 -v`, `/sys/bus/usb/devices`, `/sys/bus/hid/devices`를 통해 USB 구성·HID Report Descriptor를 재검증한다.
2. 공개 Nature80 분해 자료에서 PCB 전·후면, 칩 표기, MCU 역할, 키 매트릭스, 테스트 패드 유무, USB 경로를 조사한다. 출처 URL 및 실제 사진에서 확인 가능한 부분을 기록한다.
3. 제조사 공식 사이트에서 **정식 배포 펌웨어 바이너리, 업데이트 프로그램, JSON 설정 자료, 복구 안내** 유무를 확인한다. 공개 다운로드 파일을 분석하더라도 **키보드에 실행·전송·설치하지 않는다.**
4. GitHub/Reddit/Geekhack 등의 **Nature80 Tri-Mode용** 사용자 펌웨어·부트로더·PCB 교체·SWD 접근 성공 사례를 조사한다. 타 IQUNIX 모델의 사례와 엄격히 구분한다.
5. 공식 설정 앱에 있는 32바이트 제조사 HID 전송 프로토콜을 **정적 분석**할 수 있다면 분석하라. 임의의 USB Report를 장치에 보내며 프로토콜을 탐색하지 않는다.
6. 사용자 펌웨어 작성/설치에 필요한 필수 증거를 체크리스트로 정리한다: MCU 실물 확인, 키 매트릭스 핀맵, 부트로더 모드, 서명 요구사항, 플래시 읽기/쓰기 가능성, 정상 펌웨어 복구 경로.
7. **설치 가능 / 조건부 가능 / 미확인 / 사실상 불가** 가운데 한 가지로 판정하고 근거 및 반증 가능성까지 기록한다.

PGX에서 사용할 수 있는 **비파괴 조회 명령 예시**:

```bash
lsusb -d c815:0001 -v
for d in /sys/bus/usb/devices/*; do
  if [ -r "$d/idVendor" ] && [ "$(cat "$d/idVendor")" = "c815" ]; then
    echo "$d"
    cat "$d/idProduct" "$d/product" "$d/manufacturer" 2>/dev/null
  fi
done
```

주의: `hidraw`에 쓰기, `hidapi.write()`, `send_feature_report()`, `dfu-util -D`, `nrfjprog --eraseall`, SWD 잠금 해제, 임의 펌웨어 업로드 등을 수행하지 않는다.

Phase 0 산출물: `docs/hardware-evidence.md`, `docs/flash-feasibility.md`, `docs/references.md`.

## 4. Phase 1: 키보드 하드웨어 없이 AI 앱 기능 먼저 구현

**iPhone 앱:** 장기 목표는 SwiftUI + CoreBluetooth. 현재 PGX가 Linux이므로 Xcode/iOS 실기기 빌드를 수행할 수 없다는 제약을 명시한다. PGX에서 TypeScript/Node.js 또는 Python으로 **API 중계·요청/응답 규격·Mock Keyboard·자동 테스트**를 우선 개발하고, `ios/`에 SwiftUI 앱 프로젝트 소스를 작성한다.

앱 기능:
- AI 제공자: Claude / GPT 선택
- 사용자 질문 작성 및 전송
- 코딩 언어 선택(자동/Java/TypeScript/Python 등)
- 응답에서 코드 블록만 추출. 코드 블록이 여러 개인 경우 선택하도록 표시
- 전송 전 코드 미리보기/명시적 승인
- 전송 시작·일시정지·중단
- 전송 진행 상태·오류 안내
- 연결이 끊겼거나 검증 불가 시 자동 중단

**인증 정책:** 직접 제작 앱에서 Claude 구독 계정의 임의 OAuth 토큰을 재사용하거나 ChatGPT 계정 OAuth를 사설 API 인증에 전용하지 않는다. Claude/OpenAI **공식 API 키 기반 인증**을 사용하며, 가능하면 개인/승인된 서버의 API 프록시에 보관한다. OAuth는 각 업체가 해당 사용자 앱용으로 공식 지원하는 방식일 때만 별도 구현한다. 구독 사용량과 API 사용료는 별개로 취급한다.

**보안·개인정보:** API 비밀키는 키보드 펌웨어에 넣지 말 것. 앱 소스·로그·Git에 기록하지 말 것. 코드/질문 원문은 기본적으로 서버에 영구 저장하지 않고, 회사 코드·자격증명·내부 식별정보를 보내지 않는다.

Phase 1 산출물: `server/`, `ios/`, `shared/`, `tests/`, `README.md`, `.env.example`.

## 5. Phase 2: 키보드 전송 프로토콜 및 Mock 구현

실제 Nature80의 BLE 서비스가 확인되지 않았으므로 **자체 정의 GATT 프로토콜을 먼저 설계하고 Mock Peripheral로 검증**한다. 아래는 프로토콜 초안이며, 실제 BLE UUID/MTU/메모리 제약을 확인한 뒤 조정한다.

상태: `DISCONNECTED → CONNECTED → PREPARED → ARMED → TYPING → COMPLETE`, 오류/취소 시 `ABORTED`.

메시지 유형:
- `HELLO`: 버전 및 기기 기능 확인
- `PREPARE`: 데이터 총 길이, 인코딩, 해시, 요청 ID
- `CHUNK`: 순서 번호가 포함된 분할 페이로드
- `ACK`: 수신 및 누락 청크 확인
- `ARM`: 전체 데이터 해시 확인 후 전송 준비
- `START`: 앱 승인 + 가능하면 물리 키 조합으로 시작
- `PAUSE`, `RESUME`, `ABORT`
- `COMPLETE`: **키보드가 HID 입력을 전송했음**을 의미하며, PC IDE에 정확히 반영됐음을 보장하지 않음

필수 구현:
1. 페어링/본딩 및 연결 상대 인증, 임의 휴대폰 명령 거부.
2. UTF-8 처리와 키보드 레이아웃(영문/한글 IME) 차이 검증.
3. `{}[]()<>;:'"\\` 등 코딩 특수문자의 입력 테스트.
4. 입력 전후 사용자에게 편집기 커서 위치를 직접 확인하도록 안내.
5. IDE의 자동 괄호 완성·자동 들여쓰기·자동 서식화 때문에 중복 입력될 수 있음을 경고.
6. 타이핑 중 사람이 키를 누르면 일시정지 또는 중단하도록 설계.
7. 컨트롤러 단절, 타임아웃, 긴급 중지 시 눌린 HID 키 전부 해제.
8. 전송 오류 발생 시 자동으로 **기존 입력을 다시 덧씌우지 않는다**. 중복 입력 방지를 위해 사용자 확인을 요구.

Phase 2 산출물: `docs/ble-protocol.md`, `shared/protocol/`, `mock-keyboard/`, 통합 테스트.

## 6. Phase 3: 펌웨어 기술 검증 (Nature80 실물에는 아직 쓰지 않음)

다음 두 가지 트랙을 분리한다.

**A안: Nature80 기존 펌웨어 확장 가능**
- 실제 PCB의 MCU, USB 담당, BLE 역할, 핀맵, 복구 경로 및 사용자 커스텀 플래싱이 검증된 경우에만 설계 진행.
- USB 모드에서도 BLE Peripheral로 자체 GATT 서비스를 광고·수신할 수 있는지 확인.
- 기존 키 스캔, 배터리, 무선 연결 등 기본 기능을 보존할 구체적 방법을 수립.

**B안: Nature80 커스텀 펌웨어 설치 불가**
- 키보드 자체를 위험하게 덮어쓰지 않는다.
- 보유한 별도 개발 보드(또는 저가 개발 보드)의 USB HID/BLE 기능을 활용해 **개인 PC에서만** 인터페이스 시제품을 제작한다.
- 이후 내부 보조 MCU, 내부 USB 중계 PCB, 호환되는 대체 메인 PCB 중 필요한 하드웨어 변경과 비용을 비교한다.
- 단순히 외부 MCU에 전원을 연결하는 것만으로 기존 Nature80가 외부 타이핑 명령을 입력할 수 있다고 가정하지 않는다.
- 새로운 USB 장치를 기존 Nature80로 **위장하거나 VID/PID 복제하여 보안 통제를 회피하지 않는다.**

Phase 3 산출물: `firmware/`, `docs/hardware-integration-options.md`, `docs/recovery-plan.md`, 개발 보드 테스트 결과.

## 7. 성공 기준 (개인 PC에서)

- Claude 및 GPT 중 하나를 선택해 예제 코드를 생성할 수 있다.
- 사용자 검토·승인 없이는 키보드로 전송되지 않는다.
- Mock Keyboard에서 1,000자 이상의 코드 전송·청크 누락·재전송·중단 테스트가 통과한다.
- 승인된 별도 HID 테스트 보드에서 기호·줄바꿈·특수키를 포함하는 예제 코드의 입력 정확도를 검증한다.
- 긴급 중단 시 즉시 모든 키가 해제되고 전송이 멈춘다.
- Nature80 개조 가능성을 **증거 기반으로 판정**하며, 단순 칩셋 사양을 이유로 성공을 확정하지 않는다.
- 사용자에게 실제 회사 PC 사용 가능성을 보장한다고 말하지 않는다. 별도 보안 승인 후에만 도입할 수 있다.

## 8. Codex의 실제 실행 우선순위

1. 현재 PGX 환경 및 Nature80 USB 장치를 **읽기 전용으로 재확인**.
2. `docs/hardware-evidence.md`에 실측·공개 자료·불명확한 내용을 구분해 기록.
3. Nature80 공식 펌웨어 및 업데이트 자료를 **정적 분석**하고 설치·복구 가능성 판정.
4. 개인 환경용 Claude/GPT API 중계 서버 + Mock Keyboard + 단위 테스트 구현.
5. SwiftUI 앱 화면/데이터 모델/CoreBluetooth 인터페이스 소스 작성(실기기 빌드는 Mac 필요).
6. BLE 프로토콜 확정 및 모의 통신 테스트.
7. 펌웨어 이식 가능성 판단 및 사용자에게 필요한 추가 하드웨어 증거 정리.

**중간 진행보고는 꼭 실제 산출물 기준으로:** 만든 파일, 통과한 테스트, 연결되어 있는 장치의 근거, 아직 모르는 점, 사용자에게 필요한 확인 사항을 적는다. 없는 장비나 확인하지 않은 작업에 대해 성공했다고 쓰지 않는다.

## 9. 권장 프로젝트 디렉터리

```text
nature80-ai-keyboard/
├── README.md
├── docs/
│   ├── hardware-evidence.md
│   ├── flash-feasibility.md
│   ├── references.md
│   ├── ble-protocol.md
│   ├── hardware-integration-options.md
│   └── recovery-plan.md
├── ios/                 # SwiftUI 앱 소스
├── server/              # Claude/GPT 공식 API 호출 중계
├── shared/              # 메시지 모델 및 프로토콜
├── mock-keyboard/       # 소프트웨어 BLE/입력 시뮬레이터
├── firmware/            # 개발 보드용 펌웨어, 실물 이식은 보류
├── tests/
└── .env.example
```

## 10. 이번 작업에서 절대로 하지 않을 것

- Nature80에 커스텀 펌웨어를 임의로 플래싱하거나 원본 펌웨어를 삭제하기.
- 키보드 HID에 임의의 명령을 보내면서 부트로더를 찾기.
- 디버그 보호 해제나 SWD 복구 작업을 실행하기.
- 회사 PC의 보안 장치를 우회하거나 장치 ID를 복제하기.
- 사내 코드·업무 정보·비밀키를 개인 Claude/GPT 계정으로 전송하기.
- 현 시점에서 Nature80 실물 커스텀 펌웨어 이식이 검증됐다고 보고하기.

**지금 바로 시작하라. 먼저 Phase 0의 안전한 조회 및 정적 분석과 Phase 1/2의 실제 구현을 병행하고, 실행 가능한 테스트 결과를 남겨라.**
