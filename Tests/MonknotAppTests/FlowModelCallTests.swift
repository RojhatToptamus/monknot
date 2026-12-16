import Foundation
import XCTest
@testable import MonknotApp

/// Both services ask the on-device model through one call: at most one at a time, never for a language
/// it does not write, and never waited for longer than its deadline.
final class FlowModelCallTests: XCTestCase {
    /// A service over a stand-in for the model, and what a call of it gives.
    private struct Service {
        let name: String
        /// An answer the service accepts, and how it reports it.
        let answer: String
        let success: String
        let make: (_ deadline: UInt64, _ model: @escaping @Sendable () async throws -> String?) -> Call
    }

    private struct Call {
        let isAvailable: (Locale) -> Bool
        let result: @Sendable (Locale) async -> String
    }

    private let services = [
        Service(name: "completion", answer: "can become clearer.", success: #"success(" can become clearer.")"#) { deadline, model in
            let service = FlowProseCompletionService(
                isAvailable: { $0.identifier == "en_US" },
                timeoutNanoseconds: deadline,
                admissionWaitNanoseconds: 20_000_000,
                client: { _, _ in try await model() }
            )
            return Call(isAvailable: service.isAvailable(for:)) { locale in
                "\(await service.completion(for: FlowProseCompletionRequest(context: "A draft", locale: locale)!))"
            }
        },
        Service(name: "repair", answer: "The lanterns are flickering.", success: #"success("The lanterns are flickering.")"#) { deadline, model in
            let service = FlowSentenceRepairService(
                isAvailable: { $0.identifier == "en_US" },
                timeoutNanoseconds: deadline,
                admissionWaitNanoseconds: 20_000_000,
                client: { _, _ in try await model() }
            )
            return Call(isAvailable: service.isAvailable(for:)) { locale in
                "\(await service.repair(for: FlowSentenceRepairRequest(sentence: "The lanterns is flickring.", locale: locale)!))"
            }
        },
    ]

    private static let english = Locale(identifier: "en_US")

    func testTheModelIsNotAskedForALanguageItDoesNotWrite() async {
        for service in services {
            let calls = CallCounter()
            let call = service.make(1_000_000_000) { await calls.next(); return service.answer }
            let french = Locale(identifier: "fr_FR")
            XCTAssertTrue(call.isAvailable(Self.english), service.name)
            XCTAssertFalse(call.isAvailable(french), service.name)
            let result = await call.result(french)
            let count = await calls.count
            XCTAssertEqual(result, "unavailable", service.name)
            XCTAssertEqual(count, 0, service.name)
        }
    }

    func testNoAnswerAndAnErrorAreFailures() async {
        struct ModelError: Error {}
        for service in services {
            let silent = await service.make(1_000_000_000) { () -> String? in nil }.result(Self.english)
            let broken = await service.make(1_000_000_000) { () -> String? in throw ModelError() }.result(Self.english)
            XCTAssertEqual([silent, broken], ["failed", "failed"], service.name)
        }
    }

    /// A model that ignores the deadline still holds the one call there can be, so the next asks for
    /// nothing until it is done.
    func testACallPastItsDeadlineKeepsOthersOutUntilTheModelIsDone() async {
        for service in services {
            let calls = CallCounter()
            let gate = Gate()
            let call = service.make(10_000_000) {
                if await calls.next() == 1 { await gate.wait() }
                return service.answer
            }
            let late = await call.result(Self.english)
            let next = await call.result(Self.english)
            let countWhileBusy = await calls.count
            XCTAssertEqual([late, next], ["timedOut", "unavailable"], service.name)
            XCTAssertEqual(countWhileBusy, 1, service.name)

            await gate.open()
            var later = "unavailable"
            for _ in 0..<100 where later == "unavailable" { later = await call.result(Self.english) }
            let count = await calls.count
            XCTAssertEqual(later, service.success, service.name)
            XCTAssertEqual(count, 2, service.name)
        }
    }

    func testACancelledCallReturnsWithoutWaitingForTheModel() async {
        for service in services {
            let started = Gate()
            let gate = Gate()
            let call = service.make(60_000_000_000) {
                await started.open()
                await gate.wait()
                return service.answer
            }
            let task = Task { await call.result(Self.english) }
            await started.wait()
            task.cancel()
            let result = await task.value
            XCTAssertEqual(result, "failed", service.name)
            await gate.open()
        }
    }
}

private actor CallCounter {
    private(set) var count = 0

    @discardableResult
    func next() -> Int {
        count += 1
        return count
    }
}

/// Holds whoever waits, cancelled or not, until it opens.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
