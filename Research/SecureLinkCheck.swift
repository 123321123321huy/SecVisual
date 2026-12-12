import Foundation
import Network

@main
enum SecureLinkCheck {
    private enum Scenario: String, CaseIterable { case correct, wrong, premature, interrupted }
    private struct Outcome { let passed: Bool; let elapsedMilliseconds: Double }

    static func main() throws {
        let old = PairingCode(value: "000001", createdAt: Date(timeIntervalSince1970: 100))
        precondition(old.isExpired(at: Date(timeIntervalSince1970: 221)))
        precondition(!old.isExpired(at: Date(timeIntervalSince1970: 219)))
        for scenario in Scenario.allCases {
            guard try run(scenario).passed else {
                fputs("FAIL \(scenario.rawValue)\n", stderr)
                exit(1)
            }
            print("PASS \(scenario.rawValue)")
        }
        print("PASS expiry and no pre-auth payload")
        var samples = [Double]()
        for _ in 0..<15 {
            let outcome = try run(.correct)
            guard outcome.passed else { fputs("FAIL loopback benchmark\n", stderr); exit(1) }
            samples.append(outcome.elapsedMilliseconds)
        }
        samples.sort()
        print(String(format: "LOOPBACK correct-code handshake + 1 encrypted input packet: n=15 p50=%.2f ms p95=%.2f ms",
            samples[7], samples[14]))
    }

    private static func run(_ scenario: Scenario) throws -> Outcome {
        let code = PairingCode().value
        let incorrect = String(format: "%06d", (Int(code)! + 1) % 1_000_000)
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "SecVisual.LinkCheck.\(scenario.rawValue)")
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var host: SecureLink?
        var receiver: SecureLink?
        var raw: NWConnection?
        var hostReady = false
        var receiverReady = false
        var hostClosed = false
        var beforeReady = 0
        var afterReady = 0

        listener.newConnectionHandler = { connection in
            let link = SecureLink(connection: connection, role: .host, pairingCode: code)
            host = link
            link.onReady = {
                lock.lock(); hostReady = true; lock.unlock()
            }
            link.onMessage = { payload in
                lock.lock()
                if hostReady && payload == Data([Packet.input.rawValue, 42]) {
                    afterReady += 1
                } else {
                    beforeReady += 1
                }
                lock.unlock()
                done.signal()
            }
            link.onClose = { _ in
                lock.lock(); hostClosed = true; lock.unlock()
                done.signal()
            }
            link.start()
        }
        listener.stateUpdateHandler = { state in
            guard case .ready = state, let port = listener.port else { return }
            if scenario == .premature {
                let connection = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
                raw = connection
                connection.stateUpdateHandler = { state in
                    guard case .ready = state else { return }
                    // A legacy "confirm" byte before SRP must never authenticate a peer.
                    connection.send(content: Data([0, 0, 0, 1, 0]), completion: .contentProcessed { _ in })
                }
                connection.start(queue: queue)
                return
            }
            let connection = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
            let link = SecureLink(connection: connection, role: .receiver,
                pairingCode: scenario == .wrong ? incorrect : code)
            receiver = link
            link.onReady = {
                lock.lock(); receiverReady = true; lock.unlock()
                link.send(Data([Packet.input.rawValue, 42]))
            }
            link.send(Data([Packet.input.rawValue, 99])) // Must be dropped before SRP completes.
            link.start()
            if scenario == .interrupted { link.stop() }
        }
        let start = DispatchTime.now().uptimeNanoseconds
        listener.start(queue: queue)
        _ = done.wait(timeout: .now() + (scenario == .interrupted ? 2 : 12))
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        lock.lock()
        let result: Bool
        switch scenario {
        case .correct: result = hostReady && receiverReady && afterReady == 1 && beforeReady == 0
        case .wrong, .premature: result = hostClosed && !hostReady && afterReady == 0 && beforeReady == 0
        case .interrupted: result = !hostReady && !receiverReady && afterReady == 0 && beforeReady == 0
        }
        lock.unlock()
        receiver?.stop()
        host?.stop()
        raw?.cancel()
        listener.cancel()
        return Outcome(passed: result, elapsedMilliseconds: elapsed)
    }
}
