import XCTest
@testable import DotLottie

/// The fork polls the core's event queue only while something consumes events
/// (see GROW.md). These cover that contract and the upstream delivery it keeps.
final class EventPollingTests: XCTestCase {

    private final class RecordingObserver: Observer {
        var loads = 0
        var plays = 0
        var completions = 0
        var loadThread: Thread?
        func onLoad() {
            loads += 1
            loadThread = Thread.current
        }
        func onLoadError() {}
        func onPlay() { plays += 1 }
        func onPause() {}
        func onStop() {}
        func onFrame(frameNo: Float) {}
        func onRender(frameNo: Float) {}
        func onLoop(loopCount: UInt32) {}
        func onComplete() { completions += 1 }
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

    /// Upstream drained events within 16 ms even with no observer, so an
    /// observer subscribing later never saw an earlier run's `onComplete`.
    func testLateFirstObserverDoesNotReceiveStaleEvents() {
        let player = makeLoadedPlayer()
        XCTAssertTrue(player.play())
        for _ in 0..<200 { _ = player.tick(dt: 16) }
        XCTAssertTrue(player.isComplete())
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let observer = RecordingObserver()
        player.subscribe(observer: observer)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(observer.loads, 0)
        XCTAssertEqual(observer.completions, 0)
    }

    /// Upstream's timer gave a subscriber 16 ms after the load, enough for a
    /// main-queue hop.
    func testObserverSubscribedAfterAMainQueueHopReceivesTheLoad() {
        let player = makeLoadedPlayer(autoplay: true)
        let observer = RecordingObserver()
        DispatchQueue.main.async {
            player.subscribe(observer: observer)
        }
        spin { observer.loads > 0 && observer.plays > 0 }
        XCTAssertEqual(observer.loads, 1)
        XCTAssertEqual(observer.plays, 1)
    }

    func testLastUnsubscribeDiscardsWhatTheTimerHadNotDelivered() {
        let player = makeLoadedPlayer()
        let first = RecordingObserver()
        player.subscribe(observer: first)
        spin { first.loads > 0 }
        XCTAssertTrue(player.play())
        for _ in 0..<200 { _ = player.tick(dt: 16) }
        XCTAssertTrue(player.isComplete())
        // The timer has not fired since the completion was queued.
        player.unsubscribe(observer: first)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let second = RecordingObserver()
        player.subscribe(observer: second)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(first.completions, 0)
        XCTAssertEqual(second.completions, 0)
    }

    func testStateMachineObserversAloneDoNotPoll() {
        final class StateObserver: StateMachineObserver {
            func onTransition(previousState: String, newState: String) {}
            func onStateEntered(enteringState: String) {}
            func onStateExit(leavingState: String) {}
        }
        let player = makeLoadedPlayer()
        XCTAssertTrue(player.stateMachineSubscribe(observer: StateObserver()))
        XCTAssertFalse(player.isPollingEvents)
    }

    func testLoadingAnotherStateMachineEndsTheRunningOnesPolling() throws {
        let player = makeLoadedPlayer()
        try XCTSkipUnless(
            player.stateMachineLoadData(stateMachine: Fixtures.minimalStateMachineJSON),
            "Engine did not accept this state machine JSON – skipping"
        )
        XCTAssertTrue(player.stateMachineStart(openUrlPolicy: OpenUrlPolicy(requireUserInteraction: false)))
        XCTAssertTrue(player.isPollingEvents)
        _ = player.stateMachineLoadData(stateMachine: Fixtures.minimalStateMachineJSON)
        XCTAssertFalse(player.isStateMachineRunning)
        XCTAssertFalse(player.isPollingEvents)
    }

    /// As upstream, a player polls on the run loop of the thread that created
    /// it, so a player owned by a background run-loop thread gets its
    /// callbacks there and is never polled from main.
    func testPlayerCreatedOnABackgroundRunLoopPollsThere() {
        let loaded = expectation(description: "onLoad on the owning thread")
        var callbackThread: Thread?
        var ownerThread: Thread?
        let thread = Thread {
            ownerThread = Thread.current
            var buffer = [UInt32](repeating: 0, count: 64 * 64)
            let player = DotLottiePlayer(config: Config())
            let observer = RecordingObserver()
            buffer.withUnsafeMutableBufferPointer {
                _ = player.setSoftwareTarget(buffer: $0.baseAddress!, width: 64, height: 64)
            }
            _ = player.loadAnimationData(animationData: Fixtures.minimalLottieJSON)
            player.subscribe(observer: observer)
            let deadline = Date().addingTimeInterval(1)
            while observer.loads == 0, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            callbackThread = observer.loadThread
            player.unsubscribe(observer: observer)
            loaded.fulfill()
        }
        thread.start()
        wait(for: [loaded], timeout: 2)
        XCTAssertNotNil(callbackThread)
        XCTAssertTrue(callbackThread === ownerThread)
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
