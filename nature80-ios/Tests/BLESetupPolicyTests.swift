import XCTest
@testable import Nature80Client

final class BLESetupPolicyTests: XCTestCase {
    func testHumanPairingCanCompleteAfterTwelveSecondsWithinBound() {
        var window = BLESetupWindow()
        let attempt = window.begin(now: 100)
        XCTAssertFalse(window.expired(attempt: attempt, now: 113))
        XCTAssertFalse(window.expired(attempt: attempt, now: 134)) // 30s input + discovery/HELLO
        XCTAssertTrue(window.expired(attempt: attempt, now: 145))
        window.cancel()
        XCTAssertFalse(window.expired(attempt: attempt, now: 146))
    }
    func testPreviousAttemptCannotExpireNewConnection() {
        var window = BLESetupWindow()
        let old = window.begin(now: 0)
        let current = window.begin(now: 20)
        XCTAssertFalse(window.expired(attempt: old, now: 80))
        XCTAssertFalse(window.expired(attempt: current, now: 64))
        XCTAssertTrue(window.expired(attempt: current, now: 65))
    }
    func testFirstAuthorizationWaitAllowsOnlyUnapprovedSearchIntentDuringInactive() throws {
        func keepScan(_ scene: ClientSceneState = .inactive, approval: Bool = false, transfer: Bool = false,
                      busy: Bool = false, generating: Bool = false, pending: BLEFrame? = nil) -> Bool {
            BLESetupPolicy.mayKeepConnection(scene: scene, connecting: false, ready: false, pending: pending,
                hasApproval: approval, hasTransfer: transfer, busy: busy, generating: generating,
                awaitingFirstScanAuthorization: true)
        }
        XCTAssertTrue(keepScan())
        XCTAssertFalse(keepScan(.background))
        XCTAssertFalse(keepScan(approval: true))
        XCTAssertFalse(keepScan(transfer: true))
        XCTAssertFalse(keepScan(busy: true))
        XCTAssertFalse(keepScan(generating: true))
        XCTAssertFalse(keepScan(pending: try BLEFrame(opcode: .hello)))
    }
    func testForegroundAndAuthorizationInEitherOrderStartRequestedScanOnce() {
        for activeFirst in [false, true] {
            var request = BLEScanRequest()
            request.begin(needsAuthorization: true)
            XCTAssertTrue(request.awaitingFirstAuthorization)
            XCTAssertFalse(request.takeIfReady(sceneActive: activeFirst, poweredOn: true, authorized: !activeFirst))
            XCTAssertTrue(request.awaitingFirstAuthorization)
            XCTAssertFalse(request.takeIfReady(sceneActive: true, poweredOn: false, authorized: true))
            XCTAssertTrue(request.takeIfReady(sceneActive: true, poweredOn: true, authorized: true))
            XCTAssertFalse(request.awaitingFirstAuthorization)
            XCTAssertFalse(request.takeIfReady(sceneActive: true, poweredOn: true, authorized: true))
        }
    }
    func testCancelledPermissionRequestCannotStartLaterAndOrdinaryScanHasNoPermissionException() {
        var request = BLEScanRequest()
        request.begin(needsAuthorization: true)
        request.cancel()
        XCTAssertFalse(request.awaitingFirstAuthorization)
        XCTAssertFalse(request.takeIfReady(sceneActive: true, poweredOn: true, authorized: true))
        request.begin(needsAuthorization: false)
        XCTAssertFalse(request.awaitingFirstAuthorization)
        XCTAssertTrue(request.takeIfReady(sceneActive: true, poweredOn: true, authorized: true))
    }
    private func keep(_ scene: ClientSceneState = .inactive, pending: BLEFrame? = nil,
                      connecting: Bool = true, ready: Bool = false, approval: Bool = false,
                      transfer: Bool = false, busy: Bool = false, generating: Bool = false) -> Bool {
        BLESetupPolicy.mayKeepConnection(scene: scene, connecting: connecting, ready: ready,
            pending: pending, hasApproval: approval, hasTransfer: transfer, busy: busy, generating: generating)
    }
    func testOnlyUnapprovedPreReadySetupAndBareHelloMaySurviveInactive() throws {
        XCTAssertTrue(keep())
        XCTAssertTrue(keep(pending: try BLEFrame(opcode: .hello)))
        for request in [try BLEFrame(opcode: .hello, transferID: 1), try BLEFrame(opcode: .hello, sequence: 1),
                        try BLEFrame(opcode: .hello, payload: Data([1])), try BLEFrame(opcode: .prepare),
                        try BLEFrame(opcode: .chunk), try BLEFrame(opcode: .start), try BLEFrame(opcode: .resume)] {
            XCTAssertFalse(keep(pending: request))
        }
        XCTAssertFalse(keep(.background))
        XCTAssertFalse(keep(.active))
        XCTAssertFalse(keep(connecting: false)) // ordinary scan has no inactive exception
        XCTAssertFalse(keep(ready: true))
        XCTAssertFalse(keep(approval: true))
        XCTAssertFalse(keep(transfer: true))
        XCTAssertFalse(keep(busy: true))
        XCTAssertFalse(keep(generating: true))
    }
    @MainActor func testInactiveRevokesApprovalAndBlocksNewUserActions() throws {
        let model = ClientModel()
        model.generationKind = .code
        model.connectionMode = .relay
        model.prompt = "test"
        try model.acceptGeneratedResponse(GenerationResponse(blocks: [CodeBlock(language: "text", code: "safe")],
            provider: .gpt, model: "fixture", demo: false))
        model.reviewedSetup = true; model.approve()
        XCTAssertNotNil(model.approval)
        model.sceneChanged(.inactive)
        XCTAssertNil(model.approval)
        model.reviewedSetup = true
        XCTAssertFalse(model.canApprove)
        XCTAssertFalse(model.canBuffer)
        XCTAssertFalse(model.canGenerate)
        model.approve(); model.bufferApprovedCode(); model.start(); model.resume(); model.generate()
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.isGenerating)
        XCTAssertEqual(model.sentBytes, 0)
        model.sceneChanged(.active)
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.isGenerating)
        XCTAssertEqual(model.sentBytes, 0)
    }
    @MainActor func testBackgroundAlwaysStopsAndReturnDoesNotRestoreApproval() throws {
        let model = ClientModel()
        model.sceneChanged(.background)
        XCTAssertFalse(model.isSceneActive)
        XCTAssertFalse(model.canGenerate)
        model.sceneChanged(.active)
        XCTAssertTrue(model.isSceneActive)
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.transport.isReady)
    }
}
