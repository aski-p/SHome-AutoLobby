# Nature80 원보드 Astra 설계 독립 검토

검토일: 2026-11-16. 범위는 원보드 설계·실행 계획, `firmware/nature80/n80_hid_policy.{h,c}`, `test_hid_policy.c`, 두 README, `nk_engine.h`와 호출 구현, 정적 조사 findings 및 `evidence/pgx-nature80-astra-readonly.json`이다. 파일 정적 검토만 수행했다. 장치 노드를 열거나 HID/USB/BLE 명령, 리셋, 플래시, 제조사 프로그램 실행을 하지 않았다. 이 검토자는 테스트를 실행하지 않았으며 실제 실행 결과는 root의 별도 검증 기록을 따른다.

## 판정

조건부 원보드 확장 설계와 재사용 가능한 host 정책 코드로는 수락 가능하다. 정책 코드에서 현재 명시된 단일 owner·offline 범위 내 Critical/Important 결함을 발견하지 못했다. 실물용 firmware/driver가 완성되었다는 판정은 아니다. 최초 README 불일치는 수정 후 재확인하여 해결했다. 현재 열린 Critical/Important 항목은 없다.

### 해결됨 — 최상위 README의 별도 개발보드 기본 경로 안내

최초 검토 시점 `README.md`의 Mermaid는 새 GATT → 별도 개발보드 → USB를 주 경로로, Nature80 Original을 점선 옆 경로로 표시한다. 사용 흐름 5번도 별도 개발보드 전송을 지시하며 새 원보드 설계/실행 계획 링크가 없다. 새 설계의 원보드 목표 및 개발보드 구매 비필수 원칙과 충돌하므로 독자는 잘못된 하드웨어를 필수 조건으로 받아들일 수 있다.

수정 기준: 최상위 안내와 사용 흐름에서 원보드가 최종 목표이며 아직 G0~G6 증거가 미확보임을 밝히고 새 설계/실행 계획/정책 코드로 연결한다. 기존 개발보드 코드는 선택적 실험 adapter로 설명한다. 원보드 실기기 성공을 새로 주장하지 않는다. 2026-11-16 재확인: root가 수정한 최상위 README에서 원보드 목표·조건부 설계·미확보 근거를 명시하고 Mermaid 주 경로와 사용 흐름 5/6을 원보드로 정리했으며 새 설계/계획/정책 링크를 추가했다. `firmware/README.md`도 개발보드를 선택적 실험으로 분리한다. 수정 기준을 충족하므로 이 항목을 닫는다.

## 확인한 설계 경계

- 원래 source 확장이 우선이다. 동일 MCU와 분리 MCU를 증거가 나올 때까지 조건부로 유지하며 핀·flash 주소·부트로더 명령을 만들어 넣지 않는다. 분리 MCU 경로는 실제 USB owner의 수정 가능성 또는 문서화된 안전한 명령/완료/취소 확장점 없이는 막힌다.
- source/SDK/RF 라이브러리, 설치 서명 계약, 정확한 revision의 정상 이미지와 독립 복구 경로가 각각 별도 gate다. 새 sysfs 증거는 C815:0001과 3 HID descriptor를 뒷받침하지만 MCU, 내부 링크, 임의 이미지 설치나 복구 가능성을 입증하지 않는다.
- 기존 scan/Fn/NKRO/consumer/mouse/LED/배터리/충전/RF/USB mode 보존이 요구된다. 8-byte 정책을 새 단일 boot USB 장치로 대체하지 않으며 NKRO packing/중복 report 문제는 실제 source에서 해결하도록 남겨 둔다.
- `n80_hid_ai()` true는 수락이다. `nk_platform.hid_send()` true는 실제 완료다. 문서가 이를 명확히 분리하며 ISR/USB/BLE callback에서 엔진 재진입을 금지한다. 늦은 completion, 세션 generation, 버퍼 수명, 비영 report 재시도 금지와 물리 transition FIFO 책임도 명시되어 있다.
- 정책은 physical snapshot을 AI보다 우선하고 STOP/zero release에서 물리 Ctrl/키를 유지한다. physical-up은 허가를 되살리지 않는다. Fn/consumer 등 boot projection 밖의 activity는 별도 hook과 모든 물리키 해제 확인이 필요하며 API 계약이 이를 명시한다.
- 인증/MITM/bond/enrollment와 물리 확인은 이 정책 모듈 밖의 필수 조건이다. grant 자체를 인증으로 오인할 설명은 없다. 등록 수단이 확인되지 않을 때 Just Works로 낮추지 않는다.
- RAM/flash 값은 target ABI/linker/stack 측정 전 조건부 추정으로 표시되며 host sizeof를 실물값으로 주장하지 않는다.

## 시험 범위와 남은 검증

현재 host test는 97개 mapping 호환성, 물리 Ctrl/일반키 보존, STOP, 비영 반복 거부, 허가 철회 및 자동 재개 금지를 검증하는 유효한 재사용 시험이다. USB 완료/시간 제한/RF 동시 동작을 검증하는 시험은 아니다. 이 한계는 설계와 계획에 공개되어 있으므로 지금 가상의 핀맵이나 driver를 만들어 채울 결함이 아니다.

추가로 `grant` 중 합성키가 유지되는 경우, reserved byte·두 번째 key slot·범위 밖 usage 거부를 직접 테스트하면 작은 분기 회귀를 더 잘 잡을 수 있다(낮은 우선순위). 실제 adapter가 생기면 계획된 fake transport 경합 시험에서 STOP 중 in-flight press, 늦은 callback, 완료 불명, physical tap FIFO, stale generation, USB suspend를 검증해야 한다. 그 전에는 이 host 정책 통과를 실제 보드 안전성으로 확대할 수 없다.

현재 승인된 로컬 설계/host 작업을 위해 추가 허가를 요구할 이유는 없다. 미래 실물 쓰기/실제 키 주입은 현재 범위 밖이며 문서의 G7/G8 절차를 별도로 따른다.

## 실행 증거 후속 확인

root가 PGX에서 실행하여 저장한 [host 검증 JSON](../evidence/nature80-astra-host-validation.json)을 읽어 확인했다. strict C11 compile/run, ASan+UBSan compile/run, CMake configure/build, CTest의 7개 check가 모두 returncode 0이며 CTest 2개가 통과했다. 정책 실행 출력은 97개 문자와 host `sizeof(nk_engine)=16808`, `sizeof(n80_hid_policy)=17`을 기록한다. 이는 Linux aarch64 host ABI 결과이며 원보드 target 결과가 아니다. 이 검토자가 실행한 시험은 없으며, 실행 증거 검토와 직접 실행을 구분한다. 실물 동작 항목은 JSON에서도 `NOT RUN`이다.
