# Nature80 원보드 Astra 설계·호스트 검증 패키지

최종 대상: 사용자의 IQUNIX Nature80 Tri-Mode 초기형 기존 메인보드. 별도 개발보드 구매를 필수 조건으로 두지 않는다.

- [원보드 설계](docs/nature80-original-board-astra-design.md)
- [이식·복구 실행 계획](docs/nature80-original-board-astra-implementation-plan.md)
- [독립 Astra 검토](docs/nature80-original-board-astra-review.md)
- [제조사 문의 초안·미발송](docs/nature80-original-manufacturer-questions.md)
- [호스트 코드](firmware/nature80/README.md)
- [실제 PGX 검증](evidence/nature80-astra-host-validation.json)

이번 패키지는 조건부 설계와 재사용 가능한 정책 코드다. 설치 가능한 Nature80 펌웨어 이미지가 아니며 원보드 MCU/핀맵/소스/서명/복구와 실제 동작은 미확인이다. GPIO·flash주소·복구명령을 추측하지 않았다.

Astra가 원보드 USB/BLE 단일·분리 MCU 분기, 기존 기능 보존, 인증, 메모리 예산과 실제 USB 완료·취소 계약을 설계했다. 물리키/AI키 소유권 정책을 C로 작성했고 root가 PGX에서 C11strict, ASan/UBSan, CMake/CTest2개를 실행해 모든7체크가 통과했다. 97개 엔진 지원 문자를 검사했다. host 구조체 크기는 target MCU 값이 아니다.

호스트 테스트만 재현(장치 접근 없음):

```sh
cmake -S firmware -B build-host
cmake --build build-host
ctest --test-dir build-host --output-on-failure
```

Zephyr 어댑터는 기존 별도 nRF52840 DK용 미빌드 실험이며 원보드 드라이버가 아니다. 기본 하드웨어 gate는 비활성화돼 있다. 이 패키지에는 실물 flash/erase/reset/unlock 명령이 없다. 원본 vendor 실행파일·원본 PCB 사진 등 대용량 조사 자산은 포함하지 않고 로컬 프로젝트의 증거/원본 링크로 참조한다.

PGX sysfs 읽기14:28UTC에서 이전과 동일한3HID/USB descriptor를 재확인했다. hidraw/USB device node를 열거나 Output/Feature를 보내지 않았다. 실제 장문 타이핑·무선·설치·복구 시험은 하지 않았다.
