# 0.2.2 생성 버튼·응답 형식 수정 — 2026-11-16

## 관찰과 원인 범위

사용자 사진1은 질문이 입력됐지만 생성 버튼이 비활성화된 상태다. 소스상 재시작 시 Keychain 계정은 복원되지만 메모리 전용 모델 목록/선택은 빈 값이고 자동 조회가 없어 버튼이 잠긴다. 이 경로를 합성 저장 계정으로 재현했다. 특정 사진의 내부 상태를 직접 읽었다고 주장하지 않는다.

후속 사용자 사진에서는 실제 요청 후 ‘ChatGPT 서버가 필요한 스트리밍 응답을 반환하지 않았습니다’가 표시됐다. 이 메시지는 HTTP200을 받은 뒤 Content-Type 검사에서 발생하며 본문은 읽기 전이다. 따라서 실응답이 JSON인지 HTML인지, 어떤 완료 상태인지 아직 알 수 없다. 기존 앱이 헤더만으로 결과를 거부하는 것은 확인됐다.

## 변경

- 앱 첫 표시/활성화 시 연결된 계정의 누락 모델 목록을 공식 API에서 읽고 표시 가능한 첫 모델을 선택한다. 이미 정상인 목록은 다시 요청하지 않는다. 동일 계정/세션의 중복 로드는 합치고 계정 전환 시 이전 목록 응답이 새 목록을 덮어쓰지 못하게 한다.
- 생성 버튼 비활성화 이유, 모델 조회 진행/실패와 재시도, 생성 모델 선택을 질문 근처에 표시한다. 모델 선택·계정·언어·질문 등 실제 준비 조건을 버튼과 실행 경로에서 함께 검사한다.
- 요청은 공식 Responses, stream:true/store:false를 유지한다. 응답은 Content-Type만으로 거부하지 않고 제한된 SSE 또는 JSON으로 판별한다. 정상 response.completed 이벤트 또는 object=response/status=completed JSON과 비어 있지 않은 메시지 출력이 있어야 코드를 사용한다. JSON의 최상위 완료 상태를 기준으로 하며 메시지 status 필드 생략은 호환성상 허용한다. 문자열 status가 명시되면 completed여야 한다. HTML·오류·미완료·다른 응답 객체·거절은 코드를 생성한 것으로 처리하지 않는다. 출력 크기와 코드블록 검증을 유지한다.
- 정상 JSON의 error:null을 오류로 오해하지 않는다. 실패 시 실제 HTTP 상태·안전한 Content-Type·요청ID를 표시하고 원문 오류 본문/자격 증명은 표시하지 않는다.

## 재현 기록

- 모델 복원 RED: 커밋 b292e182b0d1818831a860235ce1395cd1e182ca, 실행43872791948. 기존 소스에서 모델 조회0회/빈 선택과 중복 조회2회를 확인해 새 검사4개가 실패했다.
- 완료 JSON RED: 커밋 facbb331469b691ac23bfbcfc71d7b15f6e5ad89, 실행43873673709. 정상 완료 JSON을 기존 디코더가 거부해 긍정 테스트1개가 실패했다.
- RED 실행은 관련 단위 테스트만 선택했다. 최종 실행은 선택 필터를 제거해 전체 단위/UI 테스트와 iPhone Release 빌드를 수행한다.

실계정 토큰이나 사용자 계정 식별정보는 수집하지 않았다. JSON 처리와 HTTP 전 구간 테스트는 모든 요청을 URLProtocol로 가로채는 주입 세션을 사용한다. 실제 사용자 응답 본문 확인이나 실계정의 코드 생성 성공과 혼동하지 않는다. 실물 Nature80 쓰기는 수행하지 않았다.

독립 검토: `generation-0.2.2-review.md`. 완료 계약 표현의 P2 지적은 위와 같이 최상위 완료 상태를 기준으로 명확히 정리했다. 본문/계정/토큰이 검증되지 않았는데 완료됐다고 표시하는 경로를 의도하지 않는다.

## 최종 검증

[GitHub Mac 실행43874861791](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43874861791), 최종 소스 `ab3b75440523940d9b98041f070746c28cd691c6`:

- 필터 없는 전체 단위51개·UI5개 통과, 실패0개. iPhone arm64 Release 빌드·unsigned IPA 패키징 성공.
- 모델 복원/중복 로드/진행 중 계정 전환 격리와 생성 준비 조건 복구를 검증했다.
- 실제 URLSession.bytes 경로를 주입 URLProtocol로 실행해 HTTP200 application/json의 정상 완료 응답→JavaScript 코드 블록 표시 데이터 변환을 확인했다. 같은 경로에서 HTML은 거부하고 원문/토큰을 노출하지 않는지 확인했다. 실계정 API 호출이 아니다.
- 버튼 비활성 이유 화면을 시뮬레이터에서 내보내 직접 열어 확인했다. 화면7장 보관.
- 다운로드한 소스20개 파일이 로컬과 UTF-8/LF 기준으로 일치했다. IPA 버전0.2.2/build5, 기존 bundle ID, 한글 앱명과 arm64 Mach-O를 검사했다. Apple provisioning profile은 없으며 SideStore에서 서명해야 한다.
- 로컬 IPA: `output/nature80-ai-keyboard/Nature80Client-ko-0.2.2-unsigned.ipa` (상위 작업공간 기준),448,270바이트.
- IPA SHA256 `884c94c8d62b0cfce82aa87a8bdab4aba72bbf80fdb2c827b055f9a7ccaf2eda`.
- artifact ZIP SHA256 `eee2b6af73b5d2edb71a3d98fb20108f74f475a68395865a359f6b0b10561b0a`.
- artifact Nature80-iPhone-36, ID14230361206. [GitHub 다운로드](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43874861791/artifacts/14230361206).

로그/무결성/소스 해시: `evidence/ios/generation-0.2.2-final-ci.log`, `generation-0.2.2-artifact-verification.json`, `generation-0.2.2-source-sha256.json`. 기존 BLE delegate의 Swift6 격리 및 화면 방향 경고는 남아 있으며 현재 Swift5 모드의 빌드·테스트는 통과했다.

실제 사용자 응답 본문·MIME 값은 여전히 관찰하지 못했고, 새 버전 실계정의 코드 생성 성공은 사용자 재시험이 필요하다. 이 제한과 모의 테스트 결과를 구별한다.

공식 근거: [모델/추론](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference), [오류/복구](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery). 정규 요청의 stream:true/store:false와 공식 엔드포인트는 유지했다. JSON 수용은 완료 증거를 검사하는 클라이언트 호환 처리이며, 실제 사용자 응답이 JSON이었다거나 서버가 명세와 다르게 동작했다고 단정하지 않는다.
