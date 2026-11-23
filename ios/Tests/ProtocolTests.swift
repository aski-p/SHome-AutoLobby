import Foundation

@main enum ProtocolTests {
    static var count = 0
    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else { fatalError("FAIL: " + name) }
        count += 1; print("PASS: " + name)
    }
    static func rejects(_ input: String, _ name: String) {
        do { _ = try LobbyRegistration.parse(input); fatalError("Accepted invalid QR: " + name) }
        catch { count += 1; print("PASS: " + name) }
    }
    static func main() throws {
        let id = "53445348-4F4D-4549-4F54-000000000001"
        let id2 = "53445348-4F4D-4549-4F54-000000000002"
        let r = try LobbyRegistration.parse("0999,0000,not-a-resident,1," + id)
        check(r.dong == "0999" && r.ho == "0000", "preserve leading zeroes")
        check(r.password == "not-a-resident", "password preserved locally")
        check(r.uuids.count == 1, "UUID count")
        check(r.authenticationText == "0999,0000,not-a-resident", "wire field order")
        let multi = try LobbyRegistration.parse("0999,0000,test,2," + id + "," + id2 + ",SHT-5380FR")
        check(multi.uuids.count == 2 && multi.model == "SHT-5380FR", "multiple UUIDs and model")
        let special = try LobbyRegistration.parse("0999,0000, a%2Bb+c%zz%FF ,1," + id)
        check(special.wirePassword == "a+b+c%zz\u{FFFD}", "Android trim, plus and percent decoding")
        rejects("1,2,3,2," + id, "missing UUID")
        rejects("1,2,3,0," + id, "zero UUIDs")
        rejects("1,2,3,1,00000000-0000-0000-0000-000000000000", "wrong vendor prefix")
        rejects("1,,3,1," + id, "empty unit")
        rejects("1,2,,1," + id, "empty password")
        rejects("1,2,3,2," + id + "," + id, "duplicate UUID")
        rejects("1,2,3,1," + id + ",model,extra", "extra fields")
        rejects("1,2,3\n4,1," + id, "control characters")
        let cipher = try LobbyProtocol.encrypt("protocol-self-test-only")
        check(String(decoding: cipher, as: UTF8.self) == "Vj2azh2rbmh3M+mbX2VpTrShmJornqtzLKgNjt6r2kU=", "AES-CBC PKCS7 matches independent implementation")
        let longCipher = try LobbyProtocol.encrypt(String(repeating: "x", count: 90))
        check(String(decoding: longCipher, as: UTF8.self) == "b2ubnp1l2E+cxhCaxnfas3yNbQux6k4Q5KBa3HQymcAId1Ebc9tpWwl/H2bzPxHdULY/JVEpOEyj\nz+wl9cM6bVxKtXn9+cytYBzUNq5yDGVBA4jELE5kgxTMuTOgojL8", "Android Base64 LF wrapping")
        let empty = try LobbyProtocol.encrypt("")
        check(empty.isEmpty, "Android empty string behavior")
        let now = Date(timeIntervalSince1970: 100)
        func gate(_ rssi: Int, enabled: Bool = true, busy: Bool = false, blocked: Bool = false, next: Date = .distantPast) -> Bool {
            LobbyProtocol.shouldOpen(rssi: rssi, threshold: -74, enabled: enabled, busy: busy, blocked: blocked, now: now, nextAllowed: next)
        }
        check(gate(-74), "inclusive -74 threshold")
        check(!gate(-75) && !gate(-91), "reject weak signal")
        check(!gate(0) && !gate(127), "reject unavailable RSSI")
        check(!gate(-60, enabled: false), "auto-off gate")
        check(!gate(-60, busy: true), "single-flight gate")
        check(!gate(-60, blocked: true), "departure gate")
        check(!gate(-60, next: now.addingTimeInterval(1)), "cooldown gate")
        check(gate(-60, next: now), "cooldown boundary")
        print("PROTOCOL_TESTS_PASSED: \(count)")
    }
}
