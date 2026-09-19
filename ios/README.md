# AutoLobby iOS BLE 진단 빌드

이 디렉터리는 QR 등록값을 바탕으로 주변 BLE 장치와 GATT service/characteristic을 **읽기 전용으로 진단**하기 위한 SwiftUI/CoreBluetooth 코드입니다.

## Xcode 설정
1. iOS App 프로젝트를 만들고 `AutoLobbyApp.swift`를 타깃에 추가합니다.
2. Info.plist에 `NSBluetoothAlwaysUsageDescription` = `공동현관 로비폰을 감지하기 위해 Bluetooth를 사용합니다.` 를 추가합니다.
3. Signing & Capabilities > Background Modes에서 **Uses Bluetooth LE accessories**를 켭니다.
4. 본인 iPhone에서 실행하고 QR 원문을 입력한 뒤 **근접 스캔**을 켭니다.
5. 로비폰 앞에서 표시되는 SERVICE / CHAR / READ 값을 캡처합니다.

## 현재 단계
이 빌드는 임의의 문열림 패킷을 쓰지 않습니다. QR 마지막 UUID가 실제 BLE service UUID인지 먼저 검증하고, 발견된 GATT 구조와 읽을 수 있는 값을 수집합니다. 실제 자동 문열림은 정식/허용된 인증 방식과 쓰기 characteristic이 확인된 뒤 연결해야 합니다.
