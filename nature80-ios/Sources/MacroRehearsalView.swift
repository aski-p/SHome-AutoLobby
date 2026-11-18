import SwiftUI

struct MacroRehearsalView: View {
    let selectedCode: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var session = MacroRehearsal()
    @State private var useSelected = false
    @State private var validationMessage = ""

    private var text: String {
        useSelected ? selectedCode ?? MacroRehearsal.sample : MacroRehearsal.sample
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !typeSize.isAccessibilitySize {
                        Color.clear.aspectRatio(2.7, contentMode: .fit)
                            .overlay { Image("AuraMacroHero").resizable().scaledToFill() }
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Label("아이폰에서만 실행", systemImage: "iphone")
                            .font(.caption.weight(.semibold)).foregroundStyle(KeyboardPalette.accent)
                        Text("Aura 매크로 리허설").font(.title.bold()).accessibilityAddTraits(.isHeader)
                        Text("순정 Aura의 매크로 수신 기능은 확인되지 않았습니다. 이 연습은 아이폰 안에서만 진행됩니다.")
                            .font(.subheadline).foregroundStyle(KeyboardPalette.secondaryInk)
                    }
                    stageCard
                    if session.phase == .review, selectedCode != nil {
                        Picker("연습할 내용", selection: $useSelected) {
                            Text("기본 예제").tag(false)
                            Text("앱에서 승인한 코드").tag(true)
                        }.pickerStyle(.segmented)
                    }
                    codePanel(title: "저장할 원문", data: text)
                    if session.phase == .playing || session.phase == .complete || session.phase == .stopped {
                        codePanel(title: "가상 편집기", data: String(decoding: session.output, as: UTF8.self))
                        if session.matches {
                            Label("원문과 \(session.output.count)바이트 일치", systemImage: "checkmark.circle.fill")
                                .font(.headline).foregroundStyle(KeyboardPalette.accent)
                                .accessibilityIdentifier("macroExactMatch")
                        }
                    }
                    if !validationMessage.isEmpty {
                        Text(validationMessage).foregroundStyle(KeyboardPalette.danger)
                    }
                }
                .frame(maxWidth: 640).padding(18).frame(maxWidth: .infinity)
            }
            .background(KeyboardPalette.canvas)
            .navigationTitle("매크로 연습").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { session.stop(); dismiss() }.accessibilityIdentifier("closeMacroRehearsal")
                }
                if [.stored, .wired, .playing].contains(session.phase) {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("연습 중지") { session.stop() }.foregroundStyle(KeyboardPalette.danger)
                            .accessibilityIdentifier("stopMacroRehearsal")
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: next) { Label(actionTitle, systemImage: actionSymbol) }
                    .buttonStyle(KeyboardActionStyle(primary: true))
                    .disabled(session.phase == .playing)
                    .accessibilityIdentifier("macroNextAction")
                    .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
            }
            .task(id: session.phase) {
                guard session.phase == .playing else { return }
                // Small samples reveal individual characters. Longer inputs still finish in a few seconds.
                let batch = max(1, (session.staged.count + 63) / 64)
                while session.phase == .playing {
                    do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                    guard !Task.isCancelled, scenePhase == .active else { return }
                    session.advance(upTo: batch)
                }
            }
            .onChange(of: scenePhase) { _, phase in if phase != .active { session.stop() } }
            .onDisappear { session.stop() }
        }
        .tint(KeyboardPalette.accent)
    }

    private var stageCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: stage.symbol).foregroundStyle(KeyboardPalette.accent)
                    .frame(width: 36, height: 36)
                    .background(KeyboardPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                Text(stage.title).font(.headline)
            }
            Text(stage.detail).font(.subheadline).foregroundStyle(KeyboardPalette.secondaryInk)
            if session.phase == .playing {
                ProgressView(value: Double(session.output.count), total: Double(session.staged.count))
                Text("\(session.output.count) / \(session.staged.count)바이트").font(.caption.monospacedDigit())
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(KeyboardPalette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func codePanel(title: String, data: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            ScrollView {
                Text(verbatim: data.isEmpty ? "입력 대기" : data)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(data.isEmpty ? KeyboardPalette.secondaryInk : Color.primary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 164)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(KeyboardPalette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var stage: (title: String, detail: String, symbol: String) {
        switch session.phase {
        case .review: return ("1단계 · BLE 저장", "원문을 확인하고 가상 키보드 메모리에 저장하세요.", "tray.and.arrow.down")
        case .stored: return ("2단계 · USB로 전환", "저장됐습니다. 아래 버튼을 눌러 유선 모드 전환을 재현하세요.", "cable.connector")
        case .wired: return ("3단계 · 매크로 키", "입력을 시작하려면 가상 매크로 키를 한 번 누르세요.", "keyboard")
        case .playing: return ("가상 편집기에 입력 중", "중지하면 지금까지 입력한 내용만 남습니다.", "keyboard")
        case .complete: return ("가상 입력 완료", "저장한 원문과 가상 편집기에 입력된 바이트를 비교했습니다.", "checkmark.circle")
        case .stopped: return ("연습 중지됨", "저장한 매크로를 비웠습니다. 새 연습을 시작할 수 있습니다.", "stop.circle")
        }
    }

    private var actionTitle: String {
        switch session.phase {
        case .review: return "가상 키보드에 저장"
        case .stored: return "USB 전환 시뮬레이션"
        case .wired: return "가상 매크로 키 누르기"
        case .playing: return "가상 입력 중"
        case .complete, .stopped: return "새 연습 시작"
        }
    }

    private var actionSymbol: String {
        switch session.phase {
        case .complete, .stopped: return "arrow.counterclockwise"
        default: return stage.symbol
        }
    }

    private func next() {
        switch session.phase {
        case .review:
            do { try session.store(text); validationMessage = "" }
            catch { validationMessage = error.localizedDescription }
        case .stored: session.switchToUSB()
        case .wired: session.pressMacro()
        case .complete, .stopped: session = MacroRehearsal(); validationMessage = ""
        case .playing: break
        }
    }
}
