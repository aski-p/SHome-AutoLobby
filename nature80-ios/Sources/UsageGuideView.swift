import SwiftUI

struct UsageGuideView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("지금 바로 해보기") {
                    Text("오프라인 예제").font(.headline)
                    Text("사용법을 닫고 첫 화면의 ‘오프라인 예제 보기’를 누르세요. 아래 ‘4. 코드 선택·수정·승인’에서 예제 코드를 보고 수정할 수 있습니다. 서버나 수신 보드가 없어도 됩니다.")
                    Text("예제는 미리보기 전용입니다. 전송 승인과 키보드 입력은 사용할 수 없습니다.").foregroundStyle(.orange)
                }
                Section("AI로 새 코드를 만들려면") {
                    Text("① ‘1. AI 계정 연결’에서 구독 OAuth를 선택하고 ‘Continue with ChatGPT’를 누르세요. 공식 창에서 본인 계정으로 로그인하고 구독 사용 권한을 허용하세요.")
                    Text("② 로그인과 계정 검증이 끝나면 사용 가능한 GPT 모델을 불러옵니다. 사용할 모델을 선택하세요. ChatGPT ‘사용량 관리’에서 계정·앱의 한도를 확인할 수 있습니다.")
                    Text("③ GPT와 프로그래밍 언어를 선택하고 질문을 한글로 적은 뒤 ‘코드 생성’을 누르세요. 코드 블록을 선택해 검토·수정하세요. 코드 생성에는 수신 보드가 필요하지 않습니다.")
                    Text("Claude는 자체 제작 앱의 Claude.ai 구독 로그인을 공식적으로 허용하지 않습니다. 이 앱에서 Claude OAuth가 연결됐다고 표시하지 않습니다.")
                    Text("기존 API 서버가 있다면 연결 방식을 ‘기존 API 서버’로 바꾸세요. 실제 HTTPS 주소와 서버 접속 토큰, 서버의 공식 API 설정이 필요합니다. relay.example.org는 예시 주소입니다.")
                }
                Section("키보드로 입력하려면") {
                    Text("별도 수신 장치가 필요합니다").font(.headline)
                    Text("이 앱의 BLE 수신 기능을 구현하고 USB로 개인 PC에 연결한 보드가 필요합니다. 현재 기본 Nature80의 코드 수신과 펌웨어 이식은 확인되지 않았습니다. 일반 블루투스 페어링만으로 이 기능을 사용할 수는 없습니다.")
                    Text("① 보드에서 등록을 허용하고 앱의 ‘수신 장치 찾기’로 연결하세요.")
                    Text("② PC에서 영어(미국) 입력·Caps Lock 꺼짐·편집기 커서를 확인하고 자동 괄호·들여쓰기·서식을 끄세요.")
                    Text("③ 코드 확인 항목에 체크하고 ‘이 코드 전송 승인’ → ‘승인한 코드를 장치로 전송’을 누르세요.")
                    Text("④ 보드의 물리 확인 버튼을 누르고 5초 안에 앱의 ‘입력 시작’을 누르세요. 재개할 때도 확인과 동의가 다시 필요합니다.")
                }
                Section("입력 범위와 중단") {
                    Text("질문과 앱 화면은 한글을 사용할 수 있습니다. 현재 키보드에 보낼 코드는 영문 ASCII·줄바꿈·탭만 지원합니다. 한글 주석·문자열이 있으면 전송을 거부하며 자동 변환하지 않습니다.")
                    Text("문제가 생기면 상단 ‘긴급 중지’를 누르세요. 앱을 벗어나거나 연결이 끊겨도 중단합니다. 이미 입력된 내용은 자동 재전송하지 않습니다.")
                    Text("‘입력 전송 완료’는 장치가 키 입력 신호를 보냈다는 뜻입니다. 편집기에 정확히 입력됐는지는 직접 비교하세요.")
                }
            }
            .navigationTitle("사용법").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }.accessibilityIdentifier("closeUsageGuide")
                }
            }
        }
    }
}
