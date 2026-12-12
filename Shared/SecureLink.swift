import Crypto
import Foundation
import Network
import SRP

enum Packet: UInt8 {
    case format = 1
    case video = 2
    case input = 3
    case control = 4
}

struct InputMessage: Codable {
    var kind: String
    var x: Double? = nil
    var y: Double? = nil
    var down: Bool? = nil
    var text: String? = nil
    var modifiers: Int? = nil
    var delta: Double? = nil
}

// SRP-6a authenticates the short out-of-band code before any app packet is accepted.
// The code is never put on the wire. A fresh salt and ephemeral key pair are used per connection.
final class SecureLink {
    enum Role: Equatable { case host, receiver }
    private enum Stage: Equatable {
        case clientHello, serverHello, clientProof, serverProof, clientAck, serverAck, ready
    }

    var onReady: (() -> Void)?
    var onMessage: ((Data) -> Void)?
    var onClose: ((String) -> Void)?
    let diagnosticID = String(UUID().uuidString.prefix(8))

    private static let username = "SecVisual pairing v2"
    private let connection: NWConnection
    private let role: Role
    private let pairingCode: String
    private let queue = DispatchQueue(label: "SecVisual.SecureLink")
    private let config = SRPConfiguration<SHA256>(.N2048)
    private var stage: Stage
    private var buffer = Data()
    private var key: SymmetricKey?
    private var closed = false
    private var clientKeys: SRPKeyPair?
    private var serverKeys: SRPKeyPair?
    private var clientPublic: SRPKey?
    private var salt: [UInt8]?
    private var secret: SRPKey?

    init(connection: NWConnection, role: Role, pairingCode: String) {
        self.connection = connection
        self.role = role
        self.pairingCode = pairingCode
        stage = role == .host ? .clientHello : .serverHello
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if self.role == .receiver { self.beginClientHandshake() }
            case .failed(let error): self.close("Connection failed: \(error)")
            case .cancelled: self.close("Connection closed")
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    func send(_ payload: Data, completion: ((Bool) -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self, self.stage == .ready, !self.closed else {
                completion?(false)
                return
            }
            self.sendEncrypted(payload, completion: completion)
        }
    }

    func stop() { queue.async { [weak self] in self?.close("Stopped") } }

    private func beginClientHandshake() {
        guard stage == .serverHello else { return }
        let keys = SRPClient(configuration: config).generateKeys()
        clientKeys = keys
        sendFrame(Data([1] + keys.public.bytes))
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let data { self.buffer.append(data) }
            while self.buffer.count >= 4 {
                let length = self.buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
                if length == 0 || length > 16_777_216 { self.close("Invalid packet length"); return }
                if self.buffer.count < 4 + length { break }
                let frame = Data(self.buffer.prefix(4 + length).dropFirst(4))
                self.buffer.removeFirst(4 + length)
                self.handle(frame)
                if self.closed { return }
            }
            if complete || error != nil { self.close("Connection ended") }
            else { self.receive() }
        }
    }

    private func handle(_ frame: Data) {
        do {
            switch stage {
            case .clientHello:
                guard role == .host, frame.count == 257, frame.first == 1 else {
                    close("Invalid pairing handshake"); return
                }
                let publicKey = SRPKey(Array(frame.dropFirst()))
                let client = SRPClient(configuration: config)
                let values = client.generateSaltAndVerifier(username: Self.username, password: pairingCode)
                let keys = SRPServer(configuration: config).generateKeys(verifier: values.verifier)
                let shared = try SRPServer(configuration: config).calculateSharedSecret(
                    clientPublicKey: publicKey, serverKeys: keys, verifier: values.verifier)
                clientPublic = publicKey
                salt = values.salt
                serverKeys = keys
                secret = shared
                stage = .clientProof
                sendFrame(Data([2] + values.salt + keys.public.bytes))
            case .serverHello:
                guard role == .receiver, frame.count == 289, frame.first == 2,
                      let clientKeys else { close("Invalid pairing handshake"); return }
                let salt = Array(frame[1..<33])
                let serverPublic = SRPKey(Array(frame[33...]))
                serverPublicForClient = serverPublic
                let client = SRPClient(configuration: config)
                let shared = try client.calculateSharedSecret(username: Self.username,
                    password: pairingCode, salt: salt, clientKeys: clientKeys,
                    serverPublicKey: serverPublic)
                let proof = client.calculateClientProof(username: Self.username, salt: salt,
                    clientPublicKey: clientKeys.public, serverPublicKey: serverPublic,
                    sharedSecret: shared)
                self.secret = shared
                self.salt = salt
                stage = .serverProof
                sendFrame(Data([3] + proof))
            case .clientProof:
                guard role == .host, frame.count == 33, frame.first == 3,
                      let clientPublic, let serverKeys, let salt, let secret else {
                    close("Invalid pairing handshake"); return
                }
                let proof = Array(frame.dropFirst())
                let response = try SRPServer(configuration: config).verifyClientProof(
                    proof: proof, username: Self.username, salt: salt,
                    clientPublicKey: clientPublic, serverPublicKey: serverKeys.public,
                    sharedSecret: secret)
                key = deriveKey(secret: secret, clientPublic: clientPublic, serverPublic: serverKeys.public)
                stage = .clientAck
                sendFrame(Data([4] + response))
            case .serverProof:
                guard role == .receiver, frame.count == 33, frame.first == 4,
                      let clientKeys, let secret, let salt else {
                    close("Invalid pairing handshake"); return
                }
                // Recompute the client proof from the same transcript.
                // The server public key is retained from the previous frame.
                guard let serverPublic = serverPublicForClient else {
                    close("Invalid pairing handshake"); return
                }
                let client = SRPClient(configuration: config)
                let proof = client.calculateClientProof(username: Self.username, salt: salt,
                    clientPublicKey: clientKeys.public, serverPublicKey: serverPublic,
                    sharedSecret: secret)
                try client.verifyServerProof(serverProof: Array(frame.dropFirst()),
                    clientProof: proof, clientPublicKey: clientKeys.public,
                    sharedSecret: secret)
                key = deriveKey(secret: secret, clientPublic: clientKeys.public, serverPublic: serverPublic)
                sendEncrypted(Data([0xAC]))
                stage = .serverAck
            case .clientAck:
                guard role == .host, let key,
                      let plaintext = try? AES.GCM.open(AES.GCM.SealedBox(combined: frame), using: key),
                      plaintext == Data([0xAC]) else {
                    close("Invalid pairing acknowledgement"); return
                }
                sendEncrypted(Data([0xAD]))
                stage = .ready
                RuntimeTrace.event(.linkReady, session: diagnosticID)
                onReady?()
            case .serverAck:
                guard role == .receiver, let key,
                      let plaintext = try? AES.GCM.open(AES.GCM.SealedBox(combined: frame), using: key),
                      plaintext == Data([0xAD]) else {
                    close("Invalid pairing acknowledgement"); return
                }
                stage = .ready
                RuntimeTrace.event(.linkReady, session: diagnosticID)
                onReady?()
            case .ready:
                guard let key else { close("Missing session key"); return }
                let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: frame), using: key)
                onMessage?(plaintext)
            }
        } catch {
            close(stage == .clientProof ? "Pairing code rejected" : "Pairing authentication failed")
        }
    }

    private var serverPublicForClient: SRPKey?
    private func deriveKey(secret: SRPKey, clientPublic: SRPKey, serverPublic: SRPKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(secret.bytes)),
            salt: Data("SecVisual SRP v2".utf8),
            info: Data(clientPublic.bytes + serverPublic.bytes), outputByteCount: 32)
    }

    private func sendEncrypted(_ payload: Data, completion: ((Bool) -> Void)? = nil) {
        guard let key else { completion?(false); return }
        do {
            let sealed = try AES.GCM.seal(payload, using: key)
            guard let combined = sealed.combined else {
                completion?(false)
                close("Encryption failed")
                return
            }
            sendFrame(combined, completion: completion)
        } catch {
            completion?(false)
            close("Encryption failed")
        }
    }

    private func sendFrame(_ data: Data, completion: ((Bool) -> Void)? = nil) {
        guard !closed, data.count <= 16_777_216 else { completion?(false); return }
        let count = UInt32(data.count)
        let header = Data([UInt8(truncatingIfNeeded: count >> 24),
                           UInt8(truncatingIfNeeded: count >> 16),
                           UInt8(truncatingIfNeeded: count >> 8),
                           UInt8(truncatingIfNeeded: count)])
        connection.send(content: header + data, completion: .contentProcessed { [weak self] error in
            completion?(error == nil)
            if let error { self?.close("Send failed: \(error)") }
        })
    }

    private func close(_ reason: String) {
        guard !closed else { return }
        closed = true
        let detail: RuntimeTrace.Detail
        if reason == "Stopped" { detail = .stopped }
        else if reason.hasPrefix("Connection failed") { detail = .connectionFailed }
        else if reason == "Connection ended" || reason == "Connection closed" { detail = .connectionEnded }
        else if reason.hasPrefix("Pairing") { detail = .authenticationFailed }
        else if reason.hasPrefix("Send failed") { detail = .sendFailed }
        else { detail = .protocolFailure }
        RuntimeTrace.event(.linkClosed, session: diagnosticID, detail: detail)
        key = nil
        secret = nil
        connection.cancel()
        onClose?(reason)
    }
}
