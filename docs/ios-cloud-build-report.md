# iPhone 클라우드 빌드 결과 — 2026-11-16

**실제 iPhone용 Release 빌드와 시뮬레이터 XCTest 9개가 성공했다.**
이전 보고서의 'Xcode 빌드 미실시' 상태를 이 체크포인트에서 갱신한다.
사용자가 알려준 기존 AutoLobby의 GitHub macOS 빌드 방식을 재사용했다.

- 저장소: `aski-p/SHome-AutoLobby` (기존 private 저장소).
- 작업 브랜치: `codex/nature80-ai-keyboard`.
- 실제 빌드 커밋: `ffa3de64a3d536e33ec4d6b86ef19949644c4b21`.
- [빌드 실행 및 산출물](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43843940755).
- Artifact: `Nature80-iPhone-26`, ID `14215110461`, 30일 보관.
- 원래 AutoLobby 앱 소스와 main 브랜치는 수정하지 않았다. 작업 브랜치의
  `nature80-ios/`와 빌드 workflow만 사용했다.

## 실제 실행 결과

| 단계 | 결과 |
|---|---|
| GitHub macos-latest / XcodeGen 프로젝트 생성 | 성공 |
| Xcode | 26.6 |
| Swift compiler / language mode | 6.3.3 / Swift 5 |
| iPhone 17 Pro 시뮬레이터 컴파일·XCTest | **9개 통과, 실패0** |
| generic iOS / iphoneos Release 빌드 | **BUILD SUCCEEDED** |
| IPA 구성·Info.plist·실행 바이너리 검증 | 성공 |
| GitHub artifact 다운로드·SHA256 비교 | 성공 |

산출물: `output/nature80-ai-keyboard/Nature80Client-unsigned.ipa`.
앱 표시 이름 `Code Keyboard Lab`, bundle ID `org.nature80.experimental.client`,
버전0.1.0, iOS17+용. IPA 크기190,522바이트.
SHA256 `9572d8f33074587b23c713f662c2b18c56efb19720f2466ac8b676612fd81f0c`.
전체 artifact ZIP은288,751바이트이며
SHA256 `c7f102af148b2c71d153ec8473633076447c61f2fde1ed8fdd1525d917a4238b`.
IPA, 소스 ZIP, BUILD_INFO, 빌드 로그, XCTest result bundle을 포함한다.

XCTest는 프레이밍·ACK 일치·허용 문자·정확한 코드 승인·수정 시 승인 무효화·
HTTPS URL 검사·demo 전송 금지를 검사한다. 실제 휴대폰 BLE/HID 테스트가 아니다.

## 설치와 남은 검증

이 IPA는 기존 AutoLobby workflow와 같은 **미서명 빌드**다.
아이폰에 설치하기 전에 사용자에게 허용된 서명·프로비저닝·설치 절차가 필요하다.
이번 작업에서는 Apple 계정/서명 인증서/provisioning profile을 읽거나 업로드하지
않았고, TestFlight/App Store 배포나 실제 아이폰 설치를 수행하지 않았다.

앱 설치 후 오프라인 미리보기와 코드 선택 UI를 확인할 수 있다.
실제 AI 생성은 승인된 HTTPS relay와 공식 API key 설정이 필요하다.
실제 자동 타이핑은 자체 GATT를 구현한 별도 승인 보드 또는 확인된 Nature80
수신 펌웨어가 있어야 한다. 현재 Nature80 이식과 실제 타이핑은 계속 미검증이다.

컴파일러 경고: 현재 Swift5 모드에서는 성공했지만 CoreBluetooth delegate의
MainActor conformance에 Swift6 전환 관련 경고가 있다. 명시적인 main queue를
사용하나 실제 Bluetooth callback/생명주기 동작은 iPhone에서 검증해야 한다.
AppIntents 메타데이터 생략과 orientation 경고도 로그에 보존했다.
이 빌드를 무경고·실기기 검증 완료로 표현하지 않는다.

증거: `evidence/ios-cloud-build-43843940755.log`,
`evidence/ios-cloud-build.json`, 배포 폴더의 `BUILD_INFO.json`.
