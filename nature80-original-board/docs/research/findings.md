# Nature80 Original Tri-Mode 공개 자료·제조사 소프트웨어 정적 조사

조사일: 2026-11-16. 판정 대상은 사용자가 보유한 **Nature80 Original Tri-Mode**이다. Aura, 유선 PCB, 이름이 비슷한 Neo80의 결과를 대상 기기의 결과로 대체하지 않았다.

**현 판정: 커스텀 펌웨어 빌드·설치 가능성은 `미확인`이다.** 제조사 설정 프로그램과 논리 키맵 자료는 확보했으나, 대상 PCB에 맞는 전체 소스·핀맵·부트로더 계약·정상 펌웨어 복구 경로는 확보하지 못했다. 이 판정은 기술적으로 불가능하다는 뜻이 아니며, 실제 보드용 증거가 추가되면 바뀔 수 있다.

## 조사 범위와 재현 자료

- 공개 HTTP 자료만 내려받아 SHA256, ZIP/7z 목록, PE 헤더·import·resource·debug 경로, ASCII/UTF-16LE 문자열을 분석했다.
- 제조사 설치 파일·프로그램·DLL을 실행하거나 로드하지 않았다. 파일명 끝의 `.data`는 실행 실수를 줄이기 위한 보관 이름이다.
- 키보드 연결·점유·조회·HID 전송·BLE 탐색·리셋·DFU·플래시·드라이버 설치를 전혀 수행하지 않았다. 이 문서의 USB 실측값은 기존 개발 지시서의 보고값이며 이번 조사에서 재측정하지 않았다.
- 배포 URL·크기·해시·중요 PE/문자열은 검토용 [`manifest.json`](../../evidence/vendor/manifest.json)에 요약했다. 원본·추출 파일 해시와 아카이브 전체 목록·PE import·문자열 오프셋 전체는 [`manifest-full.json`](../../evidence/vendor/manifest-full.json)에 보존했다. 다운로드 경고 HTML은 실행 파일과 별도 항목으로 보존했다.
- [`collect_vendor.py`](collect_vendor.py)는 공개 자료 수집기, [`analyze_vendor.py`](analyze_vendor.py)는 바이트 분석기, [`summarize_vendor.py`](summarize_vendor.py)는 전체 증거를 보존하는 40 KB 이하 색인 생성기다. Python 3.14.7, py7zr 1.1.4, pefile 2024.8.26을 사용했다. 도구 패키지는 `evidence/vendor/analysis-tools`에만 설치했다.

## 제품 구분과 공식 자료의 의미

| 근거 | 확인한 사실 | 대상 기기에 대해 말할 수 없는 것 |
| --- | --- | --- |
| [공식 Nature80 소개](https://iqunix.com/pages/iqunix-super-nature-80) | Tri-Mode PCB에 IQUNIX 소프트웨어를 제공한다고 설명한다. 같은 페이지 사양에는 IQUNIX/QMK가 병기되어 있고 생산 전 변경 가능 안내도 있다. | Original Tri-Mode의 전체 QMK 소스 공개, 빌드 대상, 임의 이미지 설치 가능성 |
| [공식 다운로드 표](https://iqunix.com/pages/iqunix-super-custom-keyboard-kit-user-guide) | 현재 Nature80 행 이름은 **Nature 80 Aura**다. IQUNIX 앱과 Nature80 JSON을 연결한다. Zonex75는 별도로 Tri-Mode 앱/유선 VIA를 구분한다. | 이 표의 JSON이나 타 모델용 VIA 절차가 사용자의 Original PCB와 호환된다는 결론 |
| [공식 NATURE80 설명서](https://docs.iqunix.com/NATURE80_manuals) | 연결 모드 설명과 `IQUNIX_20260106.zip` 다운로드가 있다. 본문의 Bluetooth 이름에는 `IQUNIX 1+1 BT1`이 적혀 있다. | 문구만으로 정확한 PCB 리비전을 판별하거나 부트로더·복구 절차를 정하는 것 |
| [공식 Aura 설명서](https://iqunix.com/blogs/news/nature-80-aura-user-guide) | 2024-03-28 문서이며 Bluetooth 이름은 `IQUNIX N80 BT1`이다. | 위 중국어 설명서와의 차이가 곧 하드웨어 차이라는 결론 |

공식 페이지의 제품명과 사양이 혼재하므로 **제품군 자료**와 **사용자 실물에 대한 증거**를 분리해야 한다. 모델명·VID/PID 일치만으로 PCB 리비전, 프로토콜 버전, 복구 호환성을 보장할 수 없다.

## 확보한 배포물

| 항목 | 실제 크기 | SHA256 | 내용 |
| --- | ---: | --- | --- |
| `IQUNIX_20260106.zip` | 26,721,974 B | `0a0ac3445e043d69e20d92a1a8c055528959e55c9714e45f7eb72641196f5bb6` | ZIP 멤버 1개: `IQUNIX.exe`, 26,749,887 B |
| `IQUNIX Software-20231129.exe` | 41,698,824 B | `2788adf50a1467f04401f90fa5418804e616b1dae9cabc4eb2e6574d6310eee9` | 공식 다운로드 표가 연결하는 Google Drive 실행 파일 |
| `Nature 80.json` | 4,087 B | `b5a7f0e1e95a75abf37894a4be3ca2133ab7d153c0cfa5fccbf56c25faece078` | VIA 형식의 장치·키맵 정의 데이터 |

배포 URL: [2026 ZIP](https://support-assets.iqunix.com/IQUNIX_20260106.zip), [2023 프로그램](https://drive.google.com/file/d/1fkALu585IRCMctK49KhwwV5XQi0QDBAJ/view?usp=sharing), [Nature80 JSON](https://drive.google.com/file/d/1Lp--fJJpUqlbO1s9dtH2By3lqg8efT_L/view?usp=sharing). 파일명의 날짜는 **배포 파일 이름**이며 실제 키보드 펌웨어 버전으로 취급하지 않았다. SHA256은 수집한 바이트의 식별값이며 제조사 서명 검증을 대신하지 않는다.

### 설치 파일 내부

두 배포 실행 파일의 PE Machine은 `0x014c`(Windows x86)이다. `.ndata` 섹션과 `Nullsoft` 문자열을 포함하는 NSIS 계열 설치 파일로 식별했다. 이것은 **PC 설치기의 아키텍처**이지 키보드 MCU의 아키텍처가 아니다.

| 설치 파일 | embedded 7z 시작 오프셋 | 7z 길이 | 아카이브 항목 수 | 내부 앱 크기 / SHA256 |
| --- | ---: | ---: | ---: | --- |
| 2023 파일 | 470,611 | 39,956,497 | 15,263 | 3,406,504 B / `984b59225917e4d8ad6556607069d45eae2a941200342e3c5f2aca8ac3be5f5c` |
| 2026 ZIP 속 파일 | 470,612 | 25,019,596 | 14,891 | 3,408,384 B / `11f84d6a12fc4717c299374006d8930ace3b93916d5b58d653c09c9ed52f5cae` |

7z는 헤더의 next-header offset/size로 길이를 계산해 잘라냈다. 최초 Windows tar 목록은 비ASCII 이름 일부를 처리하지 못했으므로 **완전한 목록·파일 크기는 py7zr 결과**를 사용했다. 위 항목 수는 디렉터리를 포함한다. `compressed_bytes: null`은 솔리드 압축 블록에서 개별 파일의 압축 크기를 분리하지 못한다는 의미이며 0 B라는 뜻이 아니다.

주요 멤버는 `IQUNIX.exe`, `DuiLib.dll`, `HookDLL.dll`, `DefaultData/*`, `Skin/*`이다. 2026 배포에는 `AudioRecord.exe`도 있으며, 2023 배포에는 다른 SDK DLL도 있다. 여러 모델용 스킨과 일반 마우스/헤드셋 기본 데이터가 섞인 통합 앱이다. 이 자료에서 발견한 타 모델 칩 이름을 N80 칩으로 해석하지 않았다.

두 embedded 7z의 전체 이름 목록에서 별도 `.bin`, `.hex`, `.dfu`, `.fw` 펌웨어 파일이나 보드 소스 프로젝트는 찾지 못했다. 앱 PE resource type 목록은 icon/menu/dialog/string/accelerator/group-icon/manifest이며, 별도 RCDATA 펌웨어 resource는 관찰하지 못했다. **정적 배열·압축 blob·온라인 다운로드까지 배제한 분석은 아니므로 “앱에 펌웨어가 없다”고 단정하지 않는다.**

## Nature80 JSON의 실제 내용

원본 내용은 [`Nature80.download`](../../evidence/vendor/Nature80.download)에 보존되어 있다. `.download`는 보관 확장자이며 실제 응답은 `Nature 80.json`이다.

```json
{"name":"N80","vendorId":"0xC815","productId":"0x0001","matrix":{"rows":6,"cols":17}}
```

`customKeycodes`에는 BT DEV1~DEV5, 2.4G, USB가 있고 `layouts.keymap`은 행·열 좌표를 포함한다. 기존 지시서의 `c815:0001`과 일치하는 것은 유용한 제품군 연결 단서다. 그러나 다운로드 표의 Aura 행에서 얻은 파일이며 **논리 6×17 매트릭스는 GPIO 핀맵이 아니다**. BT DEV5 항목이 있다는 사실도 대상 기기에 Bluetooth 슬롯 5개가 실제 구현되었거나 사용자 GATT 입력이 지원된다는 증거가 아니다.

이 JSON은 키보드 실행 펌웨어가 아니다. 매트릭스 스캔 코드, GPIO, USB 초기화, RF 스택, 배터리 관리, 링커 주소, 부트로더 구성, 서명 정책이 들어 있지 않으므로 이것만으로 펌웨어를 빌드하거나 복구할 수 없다.

## 프로토콜 관련 정적 단서

| 관찰 | 의미 | 한계 |
| --- | --- | --- |
| 양쪽 앱 import에 `HidD_SetOutputReport`, `HidD_GetAttributes`, `HidP_GetCaps` 등 | Windows HID를 다루는 앱이라는 정적 증거 | 사용자의 32 B interface로 어떤 명령을 보내는지는 미확인 |
| 양쪽 앱에 `NATURE80`, `ARGB_SEN80` 문자열 | Nature80 계열을 구분하는 코드/데이터 단서 | 분기별 USB 대상·리비전 매칭은 추적하지 못함 |
| `firmware_update_btn`, Skin XML의 Firmware version 표시와 업데이트 버튼 | 제조사 업데이트 UI가 배포물에 포함됨 | 임의 이미지 선택, 서명 없는 이미지 수용, 전원 중단 후 복구 가능성을 입증하지 않음 |
| `Skin/lan_cn.xml`의 `UpdateTiShiText` | 업데이트 시 유선 연결과 전원·프로그램 유지가 필요하다는 UI 설명 | 실제 업데이트 동작을 실행·검증한 결과가 아님 |
| 앱의 `http://acrox.eevision.com/api/` 및 URL format 문자열 | 온라인 기능의 URL 단서 | 서버에 요청하지 않았고 펌웨어 획득 URL/인증/서명 계약은 모름 |

문자열의 전체 바이트 오프셋은 `manifest-full.json`의 `static_analysis[].extracted_files[].observed_strings`에 있다. PE debug 정보를 해석하면 2023 앱의 빌드 경로에는 `IQUNIX-52833`, `52833+VS12L17A2+52820`, `V0108_20231019`, `NeoUsb.pdb`가 포함된다. 이는 **통합 PC 프로그램의 개발 경로**다. 대상 Original 보드에 세 칩이 실장되어 있다는 증거도, V0108이 대상 키보드 펌웨어 버전이라는 증거도 아니다.

추가로 import 호출 위치만 정적으로 찾은 [`protocol-static.json`](../../evidence/vendor/protocol-static.json)을 남겼다. 근처 바이트부터 역어셈블한 탐색 자료여서 일부 시작 위치의 명령어 경계가 모호하다. **프로토콜 사양이나 전송 예제로 사용할 수 없다.** 확인한 일부 `HidD_SetOutputReport` 호출 앞에는 길이 `0x11`이 있어 앱 전체를 단일 32 B 프로토콜로 가정해서도 안 된다. 해당 분기가 어느 모델/interface에 대응하는지는 확인하지 못했다. [Microsoft의 API 정의](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidsdi/nf-hidsdi-hidd_setoutputreport)에서 해당 길이는 report ID 바이트를 포함한 버퍼 길이이므로 HID payload 크기와 바로 동일시하지 않았다.

[QMK Raw HID 문서](https://docs.qmk.fm/features/rawhid)는 기본 Usage Page/ID가 `0xFF60/0x61`, report 크기가 32 B라고 설명한다. 기존 실측 descriptor와 유사하지만 QMK 소스·VIA 명령 호환·플래시 허용을 증명하지 않는다. PC의 USB output interface와 iPhone이 받을 수 있는 BLE GATT endpoint는 별개의 인터페이스다.

**결과:** 제조사 앱이 사용하는 Nature80 Original 전용 32 B 패킷의 opcode, 길이, checksum, ACK, 부작용, 업데이트 상태 전이는 아직 복원하지 못했다. 임의 패킷을 만들어 실물에 시험하지 않았다.

## 공개 PCB 사진과 MCU 근거

[외设堂 2024-05-31 분해 글](https://www.sohu.com/a/782784271_120120774)은 Nature80 삼중 연결 제품을 직접 분해한 사진과 nRF52833 설명을 싣고 있다. 원문은 제품을 **Nature 80 Aura**라고도 표기한다. 따라서 “Original PCB 확정 사진”으로 분류하지 않는다.

| 보존 사진 | 직접 관찰 | 미확인 사항 |
| --- | --- | --- |
| [`teardown-nrf52833.jpeg`](../../evidence/vendor/teardown-nrf52833.jpeg) | 파란색 별도 모듈, RF 안테나와 소형 RF 커넥터, Nordic 계열 로고/`N52833`로 읽히는 칩 각인 | 사용자 실물과 동일 PCB인지, 정확한 실리콘 리비전, 주기판과의 인터페이스 |
| [`teardown-pcb.jpeg`](../../evidence/vendor/teardown-pcb.jpeg) | NATURE 실크 인쇄, 핫스왑 소켓이 있는 PCB 한쪽 면, 가장자리의 별도 모듈, 여러 IC·패드 | 반대면 전체, 정확한 PCB revision 문자열, USB D+/D− 경로, 모든 MCU 역할, row/col 핀맵, SWD 패드 식별 |

사진 원본 URL과 해시도 manifest에 기록했다. 사진만으로 보이는 패드를 SWD로 지정하지 않았다. **현재 사용자 실물의 MCU는 여전히 미확인**이다.

[Nordic 공식 nRF52833 사양](https://www.nordicsemi.com/Products/nRF52833)은 BLE, USB 2.0, Cortex-M4, 512 KB flash, 128 KB RAM을 설명한다. 이 칩이 실물에 있다는 가정이 맞더라도 USB/BLE 동시 동작, 특정 메모리 여유, 자체 GATT 서비스 삽입, 부트로더 교체 가능성은 보드·펌웨어 수준에서 별도로 검증해야 한다.

## 소스·설치·복구 사례 검색의 결과와 한계

확인한 공식 다운로드 표, 제품 소개, 두 설명서, 두 설치 파일에서는 **Original Tri-Mode용 전체 펌웨어 소스 저장소, 재현 빌드 절차, 부트로더 이미지/설정, 원상 복구 절차를 확보하지 못했다**. 공개 웹 검색에서도 대상 모델의 성공 사례를 검증할 원문을 확보하지 못했다. 검색어에는 `Nature80 firmware github`, `Nature 80 original QMK`, `Nature80 SWD`, `Nature80 bootloader`, `Nature80 固件 源码`, `Nature80 刷机`를 사용했다. 검색 범위·결과의 한계이며 공개/비공개 사례의 부재를 증명하지 않는다.

[QMK 공식 API의 keyboard 목록](https://api.qmk.fm/v1/keyboards)을 보존한 `qmk-keyboards.json`은 3,763개 이름을 담고 있었다. 수집 시점 목록에서 `iqunix`, `nature80`, `nature_80` 명칭은 찾지 못했다. 이는 해당 명칭의 **공식 API 등록 대상 확인 실패**이며 다른 이름의 port나 비공식 fork가 없다는 증거가 아니다.

검색에서 자주 나타난 [Neo80 Tri-Mode 원저자 port](https://github.com/C0FFEEC0DE/qmk_firmware_neo_ergo/blob/wireless/keyboards/neo/neo80_trimode/readme.md)는 **다른 제조사·보드**다. 문서상 WB32FQ95/CH582F와 전용 부트로더를 사용한다. 해당 코드·핀맵·진입법을 Nature80에 적용할 근거가 없다. MQ80, Gem80, Zonex75의 QMK/업데이트 정보도 Nature80 Original의 설치 성공으로 집계하지 않았다.

## 이식 전에 채워야 할 증거

| 필수 항목 | 현재 상태 | 필요한 구체적 자료 |
| --- | --- | --- |
| 실물 제품·PCB revision | 미확인 | 사용자의 정확한 모델/구매 정보와 해당 PCB의 앞·뒤 고해상도 사진 또는 제조사 자료 |
| MCU와 각 역할 | 가능성 있음 / 실물 미확인 | 실물 각인, USB·매트릭스·RF 담당 구분, MCU간 연결도 |
| 키 매트릭스와 주변 회로 | 논리 좌표만 확인 | row/col GPIO, diode 방향, LED·전원·배터리·모드 전환 핀과 회로도 |
| 전체 소스·빌드 | 미확인 | 대상 revision과 일치하는 저장소/commit, SDK·RF 라이브러리·라이선스, 링커/flash layout, 빌드 산출물 검증 방법 |
| 앱 업데이트 프로토콜 | UI/import 확인, 패킷 미복원 | 모델 매칭, 이미지 형식, 버전/주소/서명 검증, 명령 및 실패 시 상태 전이 문서 |
| 부트로더 | 미확인 | 실제 bootloader 종류/버전/보호 범위/메모리 맵과 제조사 허용 설치 방법 |
| 임의 이미지 수용·읽기 보호 | 미확인 | 제조사 문서 또는 동일 PCB에서 검증된 읽기/쓰기·서명 정책. 현재 실물에서 탐색하지 않음 |
| 정상 펌웨어 복구 | 미확인 | 해당 revision의 정식 이미지와 검증된 오프라인 복구 경로, 부트로더 손상/업데이트 중단 대응 |
| USB와 BLE 동시 운용 | 미확인 | 유선 HID를 유지하며 자체 GATT 수신이 가능한 firmware 구조와 실제 동작 검증 |

제조사 앱의 업데이트 기능이 존재한다는 사실과 **확장한 사용자 펌웨어를 설치할 수 있다는 사실은 다르다**. 위 핵심 항목이 채워지기 전에는 실물 포팅 완료·설치 가능·복구 가능을 주장할 수 없다. 현 단계에서는 하드웨어와 분리된 BLE 메시지 계층, 가상 키보드, 코드 선택·승인 UI를 계속 개발할 수 있다.

후속 조사는 우선 제조사에 정확한 Original PCB revision의 전체 소스·빌드/업데이트/복구 자료가 있는지 확인하는 것이 정보 가치가 높다. 이 조사에서는 제조사에 연락하거나 제품 구매를 진행하지 않았다.
