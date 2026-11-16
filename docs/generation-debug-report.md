# 코드 생성 빈 화면 조사 — 2026-11-16

## 현재 확인된 사실

사용자 iPhone 사진에서 ChatGPT 구독 계정 연결 및 계정별 모델 선택 UI가 보인다. 로그인·모델 조회 이후 생성 결과는0바이트다. 사진에는 실제 생성 오류나 최하단 현재 상태가 보이지 않아 HTTP 오류·모델 출력 형식·앱 비활성화 취소 중 어느 것인지 확정하지 않는다. 계정 식별정보나 토큰은 보고서에 저장하지 않는다.

소스에서 생성 오류는 긴 Form 최하단의 공유 상태 메시지에만 저장되며, 생성 버튼·빈 미리보기에는 실제 실패 원인이 표시되지 않는다. 또한 빈 미리보기에도 전송 승인용1~16,384바이트 검증 문구가 먼저 표시되어 생성 오류로 오해할 수 있다. 기존 HTTP 오류 변환은 실제 HTTP 상태·error.code·error.param·요청ID를 버린다.

생성 실패의 원인 진단과 별개로 이 관찰된 표시/진단 문제를 우선 수정한다. 공식 추론 주소·OAuth·모델 선택·청구 방식은 바꾸지 않으며 자동 재시도하지 않는다. 실제 구독 추론 성공은 아직 확인되지 않았다.

## 검증 방식

Mac CI에서 기존 소스가 새 회귀 테스트에 실패하는지 먼저 확인한다. UI 테스트는 빈 API 서버 주소를 명시적으로 선택해 네트워크·자격 증명·BLE 작업 전에 실패시키고, 사용자에게 즉시 오류가 보이는지 검사한다. 합성 HTTP 오류의 상태·코드·항목은 보존하되 비밀값을 포함할 수 있는 원문 메시지/detail은 표시하지 않는지 검사한다. 이후 수정 소스 전체 테스트와 iPhone arm64 Release 빌드를 실행한다.

## 공식 근거

- [모델·추론](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference): 성공 완료 이벤트가 확인되기 전에는 결과를 성공 처리하지 않는다.
- [오류·복구](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery): 모델 목록 조회와 실제 추론 권한은 구별하며 HTTP 상태·오류 형태·code·param·request ID를 보존한다.

## 재현과 수정

기존 소스에 새 테스트를 추가한 커밋 `93ffcd97cdeb82de71425da88618f4da6f672ffe`, Mac 실행43868359811에서 HTTP 상태/코드/항목 보존 검사4개와 빈 미리보기 UI 검사가 예상대로 실패했다. 추가한 오류 알림 UI 검사는 키보드가 열린 상태의 스크롤로 버튼을 지나치는 테스트 탐색 문제도 발견했다. 이를 오류 알림 재현 성공으로 주장하지 않는다. 실제 질문 입력 완료 버튼을 추가하고 테스트에서 사용하도록 수정했다.

0.2.1 소스 `328dd1c5d8272ad04d30b34dbf4fdebca4a9a3b6`은 생성 진행·오류를 별도 상태로 보존하고 버튼 아래에 표시한다. 오류 발생 알림을 추가했으며 알림을 닫아도 인라인 원인은 유지한다. 미리보기0바이트에는 빈 상태를 안내하고 승인용 빨간 오류는 실제 코드가 있을 때만 표시한다. 비활성화 취소는 실패 알림과 구별한다.

공식 추론 HTTP 상태·기계 판독 코드·항목·요청ID는 길이/문자 제한 후 표시한다. 잠재적으로 비밀값을 포함할 수 있는 error.message/detail·토큰·원문 요청·URL은 표시/저장하지 않는다. 기존 성공 완료·코드블록 파싱·명시적 승인·BLE 제약을 유지한다. 최종 테스트/IPA 검증 결과는 완료 후 덧붙인다.

중간 Mac 실행43869655872에서 단위44개가 통과하고 빈 상태·실패 알림·알림 후 인라인 원인 유지도 확인됐다. UI4개 중1개는 승인 버튼이 화면 밖에 있어 마지막 isEnabled 검사에서 실패했다. 실제 UI 상태를 확인하는 스크롤 절차를 보완한 최종 소스는 `49f7403f02ec05af4c2a698e1150835b4488b815`다. 질문 키보드의 입력 완료 버튼은 해당 질문에 포커스가 있을 때만 표시한다.

## 최종 실행 결과

[Mac 실행43870294218](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43870294218), 소스 `49f7403f02ec05af4c2a698e1150835b4488b815`:

- 단위44개, 화면4개 모두 통과. iPhone arm64 Release 빌드와 unsigned IPA 패키징 성공.
- 실제 시뮬레이터에서 빈 코드 안내와 생성 실패 알림 화면을 내보내 직접 열어 확인했다. 오류 알림을 닫아도 인라인 사유가 유지되고, 빈 코드 승인·전송은 차단된다.
- 원격 소스 ZIP의20개 파일이 로컬 소스와 UTF-8/LF 기준으로 일치한다.
- IPA 버전0.2.1, build4, bundle ID `org.nature80.experimental.client`, arm64 Mach-O 확인. Provisioning profile을 포함하지 않은 unsigned 파일로 SideStore 재서명이 필요하다.
- 로컬 파일: `output/nature80-ai-keyboard/Nature80Client-ko-0.2.1-unsigned.ipa` (상위 작업공간 기준),427,564바이트.
- IPA SHA256 `f827d7760176386a908044b66e065c632964649a9c8ab8757e50450009bd50ac`.
- artifact ZIP SHA256 `44ab66ab3fbac7f59011853065442bd6565f5c5c48be48980536004ccbf97431`.
- artifact **Nature80-iPhone-33**, ID14227127036. [GitHub 다운로드](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43870294218/artifacts/14227127036).

로그: `evidence/ios/generation-final-ci.log`. 무결성: `evidence/ios/generation-artifact-verification.json`. 소스 해시: `evidence/ios/generation-source-sha256.json`. 기존 BLE delegate의 Swift6 격리 경고와 화면 방향 경고는 남아 있으며 현재 Swift5 모드 빌드는 통과했다.

**해결 범위:** 관찰된 오류 숨김·빈 상태 오해·진단정보 유실을 수정했다. 사용자 실계정의 생성 요청 실패 원인과 실제 코드 생성 성공은 아직 확인하지 않았다. 사용자에게 기존 최하단 상태 또는 새 버전의 오류 알림 문구를 요청한 상태다. 사진의 로그인/모델 선택만으로 추론 성공을 주장하지 않으며, 테스트의 로컬 실패를 실제 GPT 서버 실패 재현으로 주장하지 않는다. 실물 키보드 쓰기는 수행하지 않았다.
