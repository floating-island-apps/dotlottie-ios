import XCTest
@testable import DotLottie

/// The fork polls the core's event queue only while something consumes events
/// (see GROW.md). These cover that contract and the upstream delivery it keeps.
final class EventPollingTests: XCTestCase {

    private final class RecordingObserver: Observer {
        var loads = 0
        var plays = 0
        func onLoad() { loads += 1 }
        func onLoadError() {}
        func onPlay() { plays += 1 }
        func onPause() {}
        func onStop() {}
        func onFrame(frameNo: Float) {}
        func onRender(frameNo: Float) {}
        func onLoop(loopCount: UInt32) {}
        func onComplete() {}
    }

    private var buffer = [UInt32](repeating: 0, count: 64 * 64)

    private func makeLoadedPlayer(autoplay: Bool = false) -> DotLottiePlayer {
        let player = DotLottiePlayer(config: Config(autoplay: autoplay))
        buffer.withUnsafeMutableBufferPointer {
            XCTAssertTrue(player.setSoftwareTarget(buffer: $0.baseAddress!, width: 64, height: 64))
        }
        XCTAssertTrue(player.loadAnimationData(animationData: Fixtures.minimalLottieJSON))
        return player
    }

    /// Runs the main run loop until `condition` holds or `timeout` passes.
    private func spin(until condition: () -> Bool, timeout: TimeInterval = 1) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func testPlayerNobodyListensToSchedulesNoTimer() {
        let player = makeLoadedPlayer()
        XCTAssertTrue(player.play())
        _ = player.tick(dt: 16)
        _ = player.render()
        XCTAssertFalse(player.isPollingEvents)
    }

    func testPollingFollowsObservers() {
        let player = makeLoadedPlayer()
        let first = RecordingObserver()
        let second = RecordingObserver()
        player.subscribe(observer: first)
        player.subscribe(observer: second)
        XCTAssertTrue(player.isPollingEvents)
        player.unsubscribe(observer: first)
        XCTAssertTrue(player.isPollingEvents)
        player.unsubscribe(observer: second)
        XCTAssertFalse(player.isPollingEvents)
    }

    /// Upstream's documented flow: load first, then subscribe.
    func testObserverSubscribedAfterLoadReceivesPendingLoadAndPlay() {
        let player = makeLoadedPlayer(autoplay: true)
        let observer = RecordingObserver()
        player.subscribe(observer: observer)
        spin { observer.loads > 0 && observer.plays > 0 }
        XCTAssertEqual(observer.loads, 1)
        XCTAssertEqual(observer.plays, 1)
    }

    func testCallbacksArriveAfterTheCallNotDuringIt() {
        let player = makeLoadedPlayer()
        let observer = RecordingObserver()
        player.subscribe(observer: observer)
        spin { observer.loads > 0 }
        XCTAssertTrue(player.play())
        XCTAssertEqual(observer.plays, 0, "delivered from the timer, as upstream")
        spin { observer.plays > 0 }
        XCTAssertEqual(observer.plays, 1)
    }

    func testRunningStateMachinePollsUntilStopped() throws {
        let player = makeLoadedPlayer()
        try XCTSkipUnless(
            player.stateMachineLoadData(stateMachine: Fixtures.minimalStateMachineJSON),
            "Engine did not accept this state machine JSON – skipping"
        )
        XCTAssertFalse(player.isPollingEvents)
        XCTAssertTrue(player.stateMachineStart(openUrlPolicy: OpenUrlPolicy(requireUserInteraction: false)))
        XCTAssertTrue(player.isPollingEvents)
        XCTAssertTrue(player.stateMachineStop())
        XCTAssertFalse(player.isPollingEvents)
    }

    func testStateMachineStartedOffMainStillPolls() throws {
        let player = makeLoadedPlayer()
        try XCTSkipUnless(
            player.stateMachineLoadData(stateMachine: Fixtures.minimalStateMachineJSON),
            "Engine did not accept this state machine JSON – skipping"
        )
        let started = expectation(description: "started off main")
        DispatchQueue.global().async {
            XCTAssertTrue(player.stateMachineStart(openUrlPolicy: OpenUrlPolicy(requireUserInteraction: false)))
            started.fulfill()
        }
        wait(for: [started], timeout: 1)
        XCTAssertTrue(player.isPollingEvents)
        XCTAssertTrue(player.stateMachineStop())
        XCTAssertFalse(player.isPollingEvents)
    }
}
