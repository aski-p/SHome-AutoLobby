# Nature80 원보드 이식·복구 실행 계획

2026-11-16. [설계](nature80-original-board-astra-design.md)의 실행 표다. 대상은 사용자 초기형 원보드이며 새 개발 보드를 필수 구매 조건으로 두지 않는다. 지금 허용된 작업은 파일 작성·정적 분석·host 시험·읽기 증거 확인이다. firmware flash/erase/DFU 진입/보호해제, 임의 HID Output/Feature, 실제 키 입력 주입, 제조사 실행파일 실행은 하지 않는다.

## 1. 근거 gate

| Gate | 통과에 필요한 구체적 증거 | 현재 상태 | 실패/미확인 시 행동 |
|---|---|---|---|
| G0 대상 일치 | 사용자 PCB revision, 양면 chip marking과 USB/RF 부품의 동일 보드 자료 | 미확인 | Aura 사진을 대용하지 않고 조사 계속 |
| G1 USB/BLE 소유권 | USB D+/D− 종단 MCU, BLE MCU, 매트릭스 소유권, MCU간 연결도 | 미확인 | 설계 A/B 유지; 내부 링크 종류·핀 추측 안 함 |
| G2 재현 빌드 | 정확한 revision 소스 commit, SDK/toolchain, RF 라이브러리/라이선스, map, native 기능 설정 | 미확보 | portable 코드와 mock만 빌드; 가짜 board target 안 만듦 |
| G3 설치 계약 | 제조사 허용 이미지 형식·서명 정책·주소 범위·boot 보존 규칙·확인된 설치 경로 | 미확인 | 업데이트 UI 존재를 임의 이미지 수용 근거로 쓰지 않음 |
| G4 복구 | 해당 revision 정상 이미지와 출처/무결성, offline 복구 문서, 실패 상태별 복구 가능 범위 | 미확인 | backup 가능을 추측하지 않음; 현재 원보드 변경 금지 |
| G5 기능 보존 | scan/diode/Fn/LED/배터리/충전/RF/USB mode 인터페이스 및 회귀 계획 | 논리 키맵만 일부 존재 | GPIO와 전원회로를 JSON에서 추측하지 않음 |
| G6 자원·동시성 | target map/stack 측정, USB+BLE/RF scheduling 검토, 인증 등록 UI 경로 | 미확인 | link 가능한 것과 실제 동작 가능을 구분 |
| G7 실물 시험 권한·환경 | G0~G6 충족, 복구 가능한 시험 절차, 해당 쓰기/실키시험에 대한 별도 명시적 허용 | 현 작업 범위 밖 | 승인된 offline 작업은 계속; 하드웨어 조작 안 함 |
| G8 최종 검증 | 실제 원보드 기본 기능·USB/BLE·STOP·장문 입력·복구 시험 기록 | 미실시 | 원보드 완료/설치 가능으로 보고 안 함 |

G0~G6을 문서로 통과하면 '조건부 가능' 검토가 가능하다. G7/G8 이전에는 '원보드에서 실행됨'이라고 말하지 않는다. 제조사 서명키가 필요한데 정식 확장 경로가 없다면 그 조건은 현재 경로의 차단 사유로 남긴다. 보호 해제로 우회하지 않는다.

## 2. 구체적인 후속 작업표

| 우선 | 작업 | 산출물/수락 기준 | 선행 조건·현재 수행 가능 |
|---|---|---|---|
| 1 | 기존 PGX sysfs 증거와 descriptor 재대조 | 시각·장치 경로·3 HID 원본, 모델 일치와 MCU 미확인 분리 | 완료: 14:28 UTC sysfs만 재확인, descriptor 동일 |
| 2 | 원보드 역할 자료 확보 | revision과 MCU 역할을 한 장의 topology 표로 고정; 원본 URL/사진 대응 | 공개 자료/사용자 제공 자료; 실물 분해를 자동 실행하지 않음 |
| 3 | 제조사 자료 요청 항목 작성 | 초기형 소스/빌드/USB-RF 역할/정상 이미지/서명/복구 질문 초안 | [초안 작성 완료](nature80-original-manufacturer-questions.md); 발송하지 않음 |
| 4 | portable ownership 정책 구현 | `firmware/nature80/n80_hid_policy.{h,c}`; Ctrl 유지·AI STOP·no auto-resume | 작성 완료, hardware access 없음 |
| 5 | 정책과 기존 mapping host 시험 | `test_hid_policy.c`; strict warnings, ASan/UBSan; 결과 기록 | 완료: PGX strict·sanitizer·CMake/CTest 7항목 통과 |
| 6 | 원보드 native call graph 식별 | scan→keymap→boot/NKRO→USB submit/completion, RF mode/power map | G2 자료 필요; 지금 가짜 binding 작성하지 않음 |
| 7 | topology A/B 확정 | 설계의 선택 분기와 증거 링크, 분리 MCU면 내부 ACK/취소 책임 | G0/G1 |
| 8 | 기존 source branch에 adapter 작성 | 정확한 `nk_platform` binding, native report arbiter, IRQ latch, session generation, FIFO | G2/G5; 기존 파일 수정 전 source 확정 |
| 9 | 원보드 build-only 검증 | ELF/map, 원본 대비 RAM/flash, 스택·스케줄 budget, 변경된 기능 목록 | G2/G6; 이미지 생성과 설치를 분리 |
| 10 | transport fake 경합 시험 | 지연 completion, STOP during press, late callback, overflow, stale generation, held keys | 실제 adapter interface 확정 후 host에서 수행 |
| 11 | 복구 절차 사전 검토 | revision별 정상 이미지와 실패 상태별 복구 decision table; 명령은 검증 자료에서만 | G3/G4; 현 단계 flash 명령 생성 안 함 |
| 12 | 원보드 개인 PC 실물 검증 | 아래 회귀 표를 기록, 입력 문자열 비교, 동시성 측정 | G0~G7; 이번에 실행하지 않음 |

## 3. 복구 증거의 최소 수준

정상 파일을 다운로드했다는 사실만으로 복구 가능하지 않다. image가 application-only인지 bootloader/RF/settings까지 포함하는지, revision과 서명이 맞는지, 기존 pairing/calibration/config가 어디에 저장되는지, 업데이트 실패 후 통신 경로가 남는지 알아야 한다. flash readback 가능성도 미확인이다. 읽기 보호가 있어 백업을 못 얻는 경우 원본 복구 파일을 다른 자료로 확보해야 하며 보호해제를 복구 계획에 넣지 않는다.

| 실패 상태 | 확보할 답 | 현재 판단 |
|---|---|---|
| 새 application 부팅 실패 | application에 의존하지 않는 공식 복구 진입, 원본 image restore 방법 | 미확인 |
| 업데이트 중 전원 상실 | 원자적 update/rollback 유무, boot 영역 생존 조건 | 미확인 |
| 설정/bond/calibration 손상 | 보존·복원 범위, 제조사 데이터 재생성 가능 여부 | 미확인 |
| USB MCU만/무선 MCU만 실패 | 각 MCU 업데이트·복구 의존성 및 버전 호환 조합 | 분리 구조 자체 미확인 |
| bootloader 손상 | 공식 수리/복구 범위, 사용자 복구 가능 여부 | 미확인; 명령 추측 안 함 |

G4는 같은 이름의 다른 모델 복구 글이나 제조사 앱의 update 버튼으로 통과하지 않는다. 자료가 끝내 확보되지 않으면 정상 사용 중인 원보드를 유지하고 미확인/차단 상태를 정확히 보고한다.

## 4. 시험 수락 기준

| 시험 | 확인할 동작 | 현재 증명 범위 |
|---|---|---|
| host policy | 물리 Ctrl+키를 AI zero/STOP이 해제하지 않음; physical 우선; 재개는 새 grant | PGX C11 strict 및 ASan/UBSan 실행 통과 |
| 문자 mapping | 기존 `nk_us_report` 97문자 모두 정책이 press/release 수락 | USB 없는 host 시험 97문자 통과 |
| transport 경합 | in-flight STOP 후 새 AI press 없음; late callback 오귀속 없음; 실패 press 재전송 없음 | 원보드 adapter 미구현, 아직 시험 안 함 |
| native HID | boot/NKRO/Fn/consumer/mouse/LED·한글 평상 입력 그대로 | 실물 미실시 |
| USB+BLE | 유선 타이핑 중 BLE 수신·인증·heartbeat 유지, scan deadline 준수 | 실물 미실시 |
| RF/전원 | BT 슬롯/2.4 GHz/충전/배터리/절전·모드 전환 회귀 | 실물 미실시 |
| 안전 중단 | STOP/인간키/단절/CCC off/USB suspend/queue full 시 중단 및 키 소유권 | 엔진 host 시험과 정책 시험만 일부 존재; 실물 별도 |
| 실제 코드 | 개인 PC 1,000자 이상 기호/LF/TAB 비교, 자동완성 영향 확인 | 실물 미실시 |
| 복구 | 공식 절차로 정확한 초기형 정상상태 회복, 기존 설정 보존 범위 기록 | 자료도 미확보, 실행 안 함 |

host test 통과를 real-time 성능, USB 완료, RF 보존 또는 하드웨어 설치 성공으로 확대 해석하지 않는다. 테스트 command와 대상 파일은 [firmware/nature80 README](../firmware/nature80/README.md)에 있다. 실제 실행 명령·출력·소스 해시는 [검증 JSON](../evidence/nature80-astra-host-validation.json)에 보존했다. 2026-11-16 14:34 UTC PGX aarch64/GNU C 13.3.0에서 strict compile/run, sanitizer compile/run, CMake configure/build, CTest 7항목이 모두 exit 0이었다. CTest 2개가 통과했고 host ABI 크기는 engine 16808 B, policy 17 B였다. target 메모리 측정은 아직 없다. [14:28 UTC 읽기 기록](../evidence/pgx-nature80-astra-readonly.json)은 기존 USB/3 HID descriptor와 일치하며 G0~G6의 미확보 증거를 대체하지 않는다.
