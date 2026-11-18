import SwiftUI

struct UsageGuideView: View {
    let onStop: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "keyboard").font(.largeTitle).foregroundStyle(KeyboardPalette.accent)
                        Text("GPT의 계획을 확인하고,\n한 단계씩 입력하세요.").font(.title2.weight(.semibold))
                        Text("GPT는 작업을 제안하고, 확인한 내용만 키보드가 입력합니다.")
                            .font(.subheadline).foregroundStyle(KeyboardPalette.secondaryInk)
                    }.padding(4)
                    KeyboardSection(number: 1, title: "오프라인 예제", subtitle: "로그인 없이 편집 화면부터 확인") {
                        Text("사용법을 닫고 ‘오프라인 예제 보기’를 누르세요. 예제 코드를 선택하고 수정하거나 복사할 수 있습니다.")
                        Text("‘Aura 매크로 연습’에서는 원문을 가상 키보드에 저장한 뒤 USB 전환을 선택하세요. 가상 매크로 키를 누르면 아이폰 화면에서 입력 결과를 확인할 수 있습니다. 실제 Aura와 PC에는 데이터가 전송되지 않습니다.")
                        KeyboardNotice(text: "예제는 미리보기 전용입니다. 전송 승인과 키보드 입력은 사용할 수 없습니다.", symbol: "eye")
                    }
                    KeyboardSection(number: 2, title: "GPT에 작업 요청", subtitle: "계정 연결 후 질문을 작성") {
                        Text("설정에서 ChatGPT 공식 로그인을 완료하고 사용할 GPT 모델을 선택하세요. 사용 권한과 한도는 ChatGPT ‘사용량 관리’에서 확인합니다.")
                        Text("원하는 작업을 설명하고 ‘작업 계획 제안받기’를 누르세요. GPT의 요약과 단계별 사전 조건을 확인합니다. 단축키·앱 전환은 지원하지 않습니다. 코드 생성 모드도 선택할 수 있습니다.")
                        DisclosureGroup("Claude 및 기존 API 서버") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Claude의 앱 내 구독 OAuth 연결은 제공하지 않습니다. 연결하지 않은 계정을 연결된 것으로 표시하지 않습니다.")
                                Text("기존 API 서버를 사용하려면 설정에서 연결 방식을 바꾸고 실제 HTTPS 주소와 서버 접속 토큰을 입력하세요. 공급자 API 인증은 서버에서 관리합니다.")
                            }.font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk).padding(.top, 8)
                        }
                    }
                    KeyboardSection(number: 3, title: "키보드 수신 준비", subtitle: "기존 Aura 보드의 수신 펌웨어 필요") {
                        Text("키보드를 USB로 PC에 연결하고, 앱의 전송 프로토콜을 지원하는 수신 펌웨어의 물리 등록 절차를 진행하세요. 앱에서 ‘수신 장치 찾기’로 연결합니다.")
                        KeyboardNotice(text: "원보드 펌웨어 이식은 진행 중입니다. 기존 블루투스 페어링만으로 코드 수신 기능이 생기지는 않습니다.")
                    }
                    KeyboardSection(number: 4, title: "검토하고 승인", subtitle: "코드와 PC의 입력 상태를 함께 확인") {
                        Text("입력할 단계를 선택하고 실제 입력 내용을 검토하세요. PC 화면은 읽지 않으며 다음 단계는 자동 실행하지 않습니다. 현재 전송 범위는 영문 ASCII·줄바꿈·탭입니다. 한글 주석이나 문자열을 자동 변환하지 않습니다. 줄바꿈과 탭은 실제 Enter·Tab 키이므로 대상 프로그램과 커서를 확인하세요.")
                        Text("PC에서 영어(미국) 입력, Caps Lock 꺼짐, 커서 위치를 확인하세요. 자동 괄호·자동 들여쓰기·자동 서식을 끄고 확인 항목에 체크합니다.")
                        Text("‘이 내용 입력 승인’을 누르세요. 이후 코드를 수정하거나 선택을 바꾸면 승인이 취소됩니다.")
                    }
                    KeyboardSection(number: 5, title: "전송 후 입력 시작", subtitle: "물리 확인과 앱 시작을 모두 거침") {
                        Text("‘승인한 내용을 장치로 전송’을 누르면 코드가 저장·검증됩니다. 키보드의 물리 확인 절차를 진행한 뒤 5초 안에 ‘입력 시작’을 누르세요.")
                        Text("재개할 때도 같은 코드와 커서를 확인하고 물리 확인·재개 동의를 다시 진행합니다. 이미 입력한 문자는 자동 반복하지 않습니다.")
                        KeyboardNotice(text: "‘입력 전송 완료’는 장치가 키 입력 신호를 보냈다는 뜻입니다. 편집기의 결과를 원문과 직접 비교하세요.")
                    }
                    Label("문제가 생기면 하단 ‘긴급 중지’", systemImage: "stop.circle.fill")
                        .font(.headline).foregroundStyle(KeyboardPalette.danger)
                    Text("앱을 벗어나거나 연결이 끊겨도 중단하고 승인을 취소합니다. 이미 입력된 내용은 남아 있을 수 있으며, 자동 재시작하지 않습니다.")
                        .font(.footnote).foregroundStyle(KeyboardPalette.secondaryInk)
                }.padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
            }.background(KeyboardPalette.canvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(role: .destructive, action: onStop) {
                    Label("긴급 중지", systemImage: "stop.circle.fill")
                }.buttonStyle(KeyboardActionStyle(destructive: true))
                    .accessibilityIdentifier("emergencyStopButton")
                    .accessibilityHint("전송과 연결을 끊고 승인을 취소합니다")
                    .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
            }
            .navigationTitle("사용법").navigationBarTitleDisplayMode(.inline)
            .tint(KeyboardPalette.accent)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }.accessibilityIdentifier("closeUsageGuide")
                }
            }
        }
    }
}
