# 코드 키보드 0.2.0 — 구독 OAuth 구현·검증

## 제공 범위

- 사용자가 요청한 구독 계정 로그인에 맞춰 기본 연결 방식을 구독 OAuth로 변경했다.
- ChatGPT: 공식 동적 클라이언트 등록, PKCE S256, state/nonce, RS256 서명·클레임 검증, 계정별 등록 보존, Keychain, 직렬 토큰 갱신·로그아웃을 구현했다.
- 모델 목록은 해당 계정의 공식 API에서 읽는다. 코드는 공식 Responses 스트리밍의 성공 완료 이후에만 미리보기에 반영한다.
- Claude: 자체 앱의 Claude.ai 구독 OAuth는 제공하지 않는다. 공식 정책 제한을 한글 UI에 표시한다. Claude Code 세션 복사·토큰 수집·인증 우회를 구현하지 않았다.
- 기존 공식 API 중계 서버 모드는 선택 사항으로 유지했다. GPT 구독 연결에 서버 접속 토큰을 요구하지 않는다.
- 앱 표시 이름 ‘코드 키보드’, bundle ID `org.nature80.experimental.client`, 버전0.2.0. 영어 로그인 버튼은 공식 표기 `Continue with ChatGPT`를 사용한다.

## 실제 실행한 검증

첫 Mac CI [43853817553](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43853817553), 소스 `8045f5c1c26692134aa59f1f7cc9ae6424eca488`:

- iOS 시뮬레이터 앱/테스트 코드 컴파일 성공.
- 단위 테스트36개 중35개 통과,1개 실패. 한글 UI 테스트2개 통과.
- 실패는 토큰 갱신과 로그아웃이 겹칠 때 늦은 오류가 로그아웃 안내를 덮어쓰는 상태 경쟁이다. 자격 증명 삭제·전송 토큰에 대한 같은 테스트의 검사는 통과했다. 실패를 숨기거나 기대값을 완화하지 않고 세션 변경 뒤 늦은 상태 갱신을 차단한다.
- 실패 실행의 iPhone Release 패키징은 실행하지 않았다. 로그는 `evidence/ios/oauth-first-ci.log`에 보관한다.

보안 저장소 초기화 실패 후 재시도가 영구 차단되는 문제도 수정했다. 실패한 읽기를 ‘기존 기록 없음’으로 취급하지 않으며, 다시 로그인할 때 기존 등록을 안전하게 복구하거나 새 호스트를 실제 저장한 뒤에만 인증을 시작한다. 실제 Keychain 접근 오류 자체가 해결됐다는 뜻은 아니다.

## 최종 결과 — 실제 Mac 실행 성공

[최종 CI 43855870742](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43855870742), 소스 `6e9f256d7f78e61af9c2e9bc13781238569a095d`:

- Xcode26.6 / Swift6.3.3, 프로젝트 언어 모드Swift5.
- 단위 테스트 **41개**, 한글 UI 테스트 **2개** 모두 통과. 실패0개.
- PKCE·서명/클레임·콜백 거부, 실제 로컬 TCP 수신기, 갱신/로그아웃 경쟁, 재시작 후 불확실성 보존, 저장소 복구, Responses 완료 처리, 예제 전송 차단을 검증했다.
- iPhone arm64 Release 빌드·unsigned IPA 패키징 성공.
- artifact **Nature80-iPhone-30**, ID `14221043447`. [GitHub 다운로드](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43855870742/artifacts/14221043447).
- artifact ZIP SHA256 `9f0c74d47035c57a9d95bdb5baaa093faef14e79bf74584dd7a6f6d0345ace16`.
- IPA SHA256 `ca47f0f859e46124211f9609582681c8b317e01b1bf9bcf29625e9827a50a826`.
- IPA의 버전·bundle ID·한글 표시 이름·arm64 Mach-O·provisioning profile 미포함을 직접 검사했다. 다운로드한 소스19개 파일이 로컬 소스와 UTF-8/LF 기준으로 일치했다.
- 화면4장을 내보냈으며 최신 로그인 화면과 예제의 승인·전송 차단 화면을 직접 열어 확인했다.

로컬 설치 파일: `output/nature80-ai-keyboard/Nature80Client-ko-0.2.0-oauth-unsigned.ipa` (상위 작업공간 기준). SideStore에서 본인 계정으로 서명해야 한다. 원본 AutoLobby 앱의 기본 브랜치는 수정하지 않았으며 전용 `codex/nature80-ai-keyboard` 브랜치에 반영했다.

전체 최종 로그: `evidence/ios/oauth-final-ci.log`. 무결성 결과: `evidence/ios/oauth-artifact-verification.json`. 소스 해시: `evidence/ios/oauth-source-sha256.json`.

unsigned 시뮬레이터의 실제 앱 화면에는 ‘기기의 보안 저장소를 사용할 수 없습니다’가 표시됐다. 정확한 OSStatus/원인은 확인하지 않았다. 따라서 이 CI의 합성 저장소 테스트를 실제 Keychain 접근 성공으로 주장하지 않는다. 올바르게 서명한 iPhone 설치에서 저장소와 공식 로그인 완료를 확인해야 한다.

기존 BLE delegate의 Swift6 격리 경고와 화면 방향 경고는 남아 있다. 현재 Swift5 모드의 빌드·테스트는 통과했으며, 향후 Swift6 전환 시 별도 정리가 필요하다.

## 검증하지 않은 항목

- 실제 iPhone에서 시스템 로그인 창이 HTTP127.0.0.1 콜백에 도달하는지, 앱 수명주기와 함께 정상 완료되는지.
- 사용자 본인의 로그인/동의, 계정·플랜 사용 자격, 실제 토큰 발급, 모델 조회 및 첫 코드 생성.
- 실제 Keychain 장애/기기 잠금/프로세스 종료 상황과 실계정의 세션 해제 확인.
- SideStore 재서명·실제 iPhone 설치, BLE 보드와 실물 Nature80/USB HID 입력.

단위 테스트는 합성 자격 증명, 주입한 HTTP 응답, 임시 RSA 키를 사용한다. 로컬 수신기 통합 테스트는 실제 시뮬레이터 TCP 루프백을 사용하지만 OpenAI 로그인이나 외부 추론 요청을 보내지 않는다. 테스트 통과를 실제 OAuth 로그인 성공으로 해석하지 않는다. Nature80에 HID Output/Feature 또는 펌웨어 쓰기를 수행하지 않았다.

## 사용법

1. 새 unsigned IPA를 SideStore에서 본인 계정으로 서명해 기존 ‘코드 키보드’ 앱을 업데이트한다.
2. 앱의 **1. AI 계정 연결 → 구독 OAuth → Continue with ChatGPT**를 누른다.
3. 공식 창에서 로그인하고 구독 사용 권한을 허용한다. 완료될 때까지 앱을 열어 둔다.
4. 검증 후 모델을 선택하고 GPT·언어·질문을 입력해 **코드 생성**을 누른다.
5. 생성 코드 확인은 수신 보드 없이 가능하다. 실제 PC 타이핑에는 검증된 별도 BLE/USB 수신 보드가 필요하다. 현재 기본 Nature80 페어링만으로 작동한다고 주장하지 않는다.

자세한 한글 사용법: `ios-korean-guide.md`. 소스 검토: `oauth-security-review.md`.

## 공식 근거

- [OpenAI 등록·로그인](https://developers.openai.com/siwc/token-sharing-open-source/sign-in)
- [계정과 세션](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions)
- [모델·추론](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)
- [Claude 인증 정책](https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use)
