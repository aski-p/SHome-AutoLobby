import Foundation

/// Phone-only rehearsal. The staged bytes and the simulated editor exist for this sheet only.
struct MacroRehearsal {
    enum Phase { case review, stored, wired, playing, complete, stopped }

    static let sample = "n80check"
    private(set) var phase: Phase = .review
    private(set) var staged = Data()
    private(set) var output = Data()
    var matches: Bool { phase == .complete && staged == output }

    mutating func store(_ text: String) throws {
        guard phase == .review else { return }
        staged = try ApprovedCode.validate(text)
        phase = .stored
    }

    mutating func switchToUSB() {
        guard phase == .stored else { return }
        phase = .wired
    }

    mutating func pressMacro() {
        guard phase == .wired else { return }
        phase = .playing
    }

    mutating func advance(upTo count: Int) {
        guard phase == .playing, count > 0 else { return }
        output.append(contentsOf: staged.dropFirst(output.count).prefix(count))
        if output.count == staged.count { phase = .complete }
    }

    mutating func stop() {
        guard phase == .stored || phase == .wired || phase == .playing else { return }
        staged.removeAll()
        phase = .stopped
    }
}
