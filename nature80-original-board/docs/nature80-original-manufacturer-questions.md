# IQUNIX 문의 초안 — Nature80 초기형 원보드 소스·구조·복구

**초안이며 발송하지 않았다.** 개인정보·계정·자격증명을 포함하지 않는다. 문의 시 정확한 제품 라벨/PCB revision은 사용자 확인 후 필요한 최소 정보만 추가한다. 현재 확보되지 않은 revision을 임의로 채우지 않는다.

제목: Nature80 Original Tri-Mode 초기형의 펌웨어 확장 및 공식 복구 자료 문의

안녕하세요. Nature80 Original Tri-Mode 초기형의 기존 메인보드를 유지하면서, 개인 환경에서 스마트폰의 인증된 BLE 데이터를 받아 기존 USB HID 경로로 타이핑하는 기능을 연구하고 있습니다. 기본 키보드 기능과 정상 복구 가능성을 보존하는 것이 우선이며, 현재 키보드의 펌웨어 변경·부트로더 진입·임의 HID 명령 전송은 하지 않았습니다.

읽기 전용 USB descriptor에서 확인한 식별값은 VID:PID `C815:0001`, 제품 문자열 `IQUNIX N80 Mechanical Keyboard`, HID interface 3개입니다. `bcdDevice=1.00`은 확인했으나 실제 펌웨어 버전이라고 단정하지 않습니다. 이 식별값만으로 초기형/Aura 또는 PCB revision을 구분할 수 없음을 이해하고 있습니다.

아래 항목에 대해 **Nature80 Original Tri-Mode 초기형의 정확한 PCB revision에 적용되는 자료**를 안내해 주실 수 있을까요? Aura·유선형·다른 IQUNIX 모델 자료라면 적용 범위도 함께 부탁드립니다.

1. **정확한 보드 식별:** 사용자가 firmware를 변경하지 않고 제품/PCB revision을 확인할 수 있는 공식 방법은 무엇인가요? 제품 라벨 또는 PCB 실크에서 필요한 표기 위치와 revision별 차이를 알려주세요.
2. **MCU 역할과 연결:** USB HID, BLE/2.4 GHz, 키 매트릭스를 각각 어느 MCU가 담당하나요? 같은 MCU인지 분리 MCU인지, 분리됐다면 내부 연결의 공식 인터페이스·프로토콜 문서 또는 확장 API가 있나요? 공개된 다른 Nature80 분해 사진의 nRF52833이 이 초기형에도 적용되는지 확인 부탁드립니다.
3. **전체 소스와 빌드:** 해당 revision의 firmware 소스 또는 공식 확장 SDK가 제공되나요? 저장소/정확한 commit, toolchain/SDK 버전, board 설정, RF 라이브러리와 사용 라이선스, 재현 빌드 절차를 요청드립니다. 키맵 JSON만으로는 보드 firmware를 만들 수 없어 전체 빌드 자료의 제공 여부를 알고 싶습니다.
4. **기존 기능 확장점:** 물리 key scan/Fn, USB boot/NKRO report 생성과 전송 완료, LED/RGB, 배터리·충전, 모드 전환을 보존하며 합성 키 소스를 추가할 공식 hook이 있나요? 관련 회로도/핀맵 또는 driver API도 제공 가능한지 궁금합니다.
5. **USB와 BLE 동시 운용:** USB 유선 모드에서 기존 USB HID를 유지하면서 자체 authenticated GATT service를 추가할 수 있나요? 기존 BLE HID/bond 슬롯 및 2.4 GHz 동작과의 제약, 사용 가능한 RAM/flash, stack 구성 제한이 있나요?
6. **허용된 설치 경로:** 사용자 확장 firmware를 설치하는 공식 방법이 있나요? 적용 MCU 범위, image 형식, 서명 요구, 허용되는 application 영역, 보호해야 할 bootloader/RF/settings 영역을 설명하는 문서가 필요합니다. 임의 서명 우회나 보호 해제 방법을 요청하는 것은 아닙니다.
7. **정상 firmware와 복구:** 이 revision용 정식 원본 image, 공식 출처/검증 방법, application 부팅 실패 및 업데이트 중 전원 상실에 대응하는 offline 복구 문서가 있나요? 복구가 정상 application 실행에 의존하는지와 bootloader 손상 시 공식 수리 범위도 알려주세요.
8. **설정 보존:** 복구/업데이트 시 키맵·pairing/bond·RF calibration·제품 고유 설정 중 무엇이 보존되나요? 보호 해제 없이 가능한 공식 백업/복원 기능이 있다면 문서를 부탁드립니다. MCU가 여러 개라면 각 firmware 버전의 호환 조합도 필요합니다.
9. **지원 범위:** 공식 확장이 지원되지 않는다면, 소스/SDK·사용자 image 설치·복구 중 어느 부분이 지원되지 않는지 명확히 알려주시면 원보드를 변경하지 않고 연구 범위를 정하는 데 도움이 됩니다.

가능한 자료는 해당 PCB revision과 적용 버전, 공식 URL 또는 문서명과 함께 회신 부탁드립니다. 감사합니다.

## 회신을 받은 뒤 확인할 항목

자료의 revision·MCU 역할·빌드·설치·복구 범위를 [G0~G6 증거 gate](nature80-original-board-astra-implementation-plan.md)와 대조한다. 단순 업데이트 프로그램/키맵 JSON/다른 모델의 복구 안내를 원보드 확장 허용으로 해석하지 않는다. 회신 자체로 하드웨어 쓰기 권한이 생기지 않으며, 이번 작업에서는 외부 연락과 장치 변경을 실행하지 않는다.
