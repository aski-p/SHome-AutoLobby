# Nature80 하드웨어 증거

수집: 2026-11-16 09:22:23 UTC (18:22:23 KST), 실제 호스트
`thinkstationpgx-11d3`, Linux aarch64. Desktop Commander 연결 장치에서 실행.
원본: `evidence/pgx-usb-readonly.json`. 사용자 제공 과거 기록과 이번 실측을 비교했다.

| 항목 | 이번 확인 결과 | 상태 |
|---|---|---|
| USB 제품명 | IQUNIX N80 Mechanical Keyboard | 확인됨: sysfs/lsusb |
| VID:PID | C815:0001 | 확인됨 |
| 제조사 | MM | 확인됨 |
| USB / bcdDevice | 2.00 / 0x0100 (표시 1.00) | 확인됨; 펌웨어 버전 의미 미확인 |
| USB 위치 | /sys/bus/usb/devices/5-1, Bus005 Device004 | 이번 연결에서 확인됨 |
| 인터페이스0 | boot keyboard, EP81 IN 8바이트, Report Descriptor 68바이트 | 확인됨 |
| 인터페이스1 | vendor HID, EP82 IN / EP02 OUT 각각32바이트 | 확인됨 |
| 인터페이스2 | mouse/consumer/system/extended keyboard, EP83 IN32바이트, descriptor182바이트 | 확인됨 |
| 제조사 HID 경로 | /dev/hidraw4에 대응하는 sysfs 노드 | 확인됨; 재연결 시 변경 가능 |
| MCU/PCB/USB 담당칩 | 식별하지 않음 | 미확인 |
| BLE 사용자 GATT / USB 동시동작 | 조회하지 않음 | 미확인 |
| 정상 키 입력 유지 | reset/unbind/점유/주입을 수행하지 않음 | 사후 사용자 타이핑 기능시험은 미실시 |

제조사 descriptor 원문:

```
06 60 ff 09 61 a1 01 09 62 15 00 26 ff 00 95 20 75 08
81 02 09 63 15 00 26 ff 00 95 20 75 08 91 02 c0
```

Usage Page=FF60, application usage=61, Input usage=62, Output usage=63,
Report Count=0x20, Report Size=8, 각각256bit=32byte, Report ID 항목 없음.
USB interrupt endpoint 크기와 HID report 크기를 별도로 확인했으며 이번에는 둘 다32바이트다.
이는 QMK 사용 여부, 임의 명령 의미, 업데이트 허용 또는 BLE 입력 서비스의 증거가 아니다.

`lsusb`는 종료0이지만 `Couldn't open device, some information will be missing`와
Report Descriptor `UNAVAILABLE`를 출력했다. 권한을 올리거나 드라이버를 떼지 않고,
커널이 이미 노출한 sysfs `report_descriptor`에서 원문을 확보했다.
`/dev/hidraw*`, `/dev/input/*`, `/dev/bus/usb/*`를 직접 열지 않았다.

공개 자료의 nRF52833 후보, 설정 앱에 내장된 칩 이름, MCU 자체의 USB/BLE 사양은
사용자 실물 리비전과 배선 확인을 대신하지 않는다. 분해, SWD, flash readback,
페어링 변경, BLE 스캔, 전원/연결 모드 전환을 하지 않았다.

재현(소프트웨어 증거 파일만 저장):

```bash
cd ~/nature80-ai-keyboard
python3 tools/collect_readonly.py
```
