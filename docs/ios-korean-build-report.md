# 한글판 iPhone 앱 0.1.1 빌드 결과

2026-11-16. 요청에 따라 화면·상태·안내·오류·블루투스 권한 문구를 한글로
바꾸고 앱 안에 ‘사용법’과 첫 화면 ‘오프라인 예제 보기’를 추가했다.
앱 이름은 ‘코드 키보드’, 기존 bundle ID는 유지했다.

- 실제 빌드 commit: `d043828bee1811a9434413b439e10f07a90018b9`.
- [성공한 빌드](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43847155972).
- Xcode26.6, GitHub macos-latest, Swift5 language mode.
- 단위 XCTest10개 및 UI XCTest1개 **모두 통과**.
- 실제 iphoneos arm64 Release 빌드와 IPA 검증 **성공**.
- UI 시험에서 사용법 열기, 예제 불러오기, 예제의 전송 승인 비활성화를 확인.
- 시뮬레이터 한글 첫 화면·사용법·예제 화면3장을 내보내 시각 검토함.

파일: `output/nature80-ai-keyboard/Nature80Client-ko-0.1.1-unsigned.ipa`.
크기206,364바이트, SHA256
`d1c94203742bf1bd5cb93ddec6b8f872296c159b9542e7d3cd4cdff95fd4fddb`.
미서명 IPA다. 같은 SideStore 계정과 동일 app ID로 기존 앱을 업데이트한다.
서명 도구 설정에 따라 별도 설치가 될 수 있으므로 app ID를 임의로 바꾸지 않는다.

전체 artifact ZIP 크기1,897,102바이트, SHA256
`a1e29e2550293636e3dc46873c43f9b88593df8682e904aafc51f97ef70ccea3`.
GitHub artifact `Nature80-iPhone-27` (ID14216700428).
source ZIP·BUILD_INFO·XCTest result bundle·화면·로그를 포함한다.

변경 범위: 사용자 문구, 도움말과 예제 진입 버튼, OS 오류의 한국어 표시,
UI 검사, 버전 metadata. BLE UUID·wire opcode·승인/물리 확인·키 해제·
timeout·자동 재시도 금지·bundle ID·Keychain service ID는 유지했다.

로컬 Windows의 optional tree-sitter 구문 검사는 패키지 부재로 실행하지
못했다. 실제 컴파일·단위/UI 검증은 GitHub macOS에서 수행한 결과다.
기존 Swift6 전환 관련 CoreBluetooth delegate 경고는 로그에 남아 있다.

실제 새 버전의 iPhone 설치, 실물 BLE/HID, 실제 API 호출은 미검증이다.
기본 Nature80의 코드 수신 firmware도 미확인이다. 실물 장치 쓰기·플래싱은
수행하지 않았다. 실제 AI 생성에는 승인된 HTTPS 서버와 공급자 API 설정이 필요하다.

사용법: [한글 안내](ios-korean-guide.md).
원본 증거: `evidence/ios-ko-build-43847155972.log`, `evidence/ios-ko-build.json`,
`evidence/ios-ko-source-sha256.json`. 실제 화면은 배포 폴더의 `korean-screenshots/`.
