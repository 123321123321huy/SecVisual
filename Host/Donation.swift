import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI

enum DonationAddresses {
    static let bitcoin = "bc1qv86eqtxnzz8x3hfsthgts9ftkhkgw88wxmkghc"
    static let solana = "BFqEin2wLAdHPXpy5B5CAftcBKPwVFQy6YxghSaU9dnq"

    static func validBitcoin(_ address: String) -> Bool {
        let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        guard address == address.lowercased(), address.hasPrefix("bc1"),
              let separator = address.lastIndex(of: "1") else { return false }
        let hrp = String(address[..<separator])
        let values = address[address.index(after: separator)...].compactMap { alphabet.firstIndex(of: $0) }
        guard hrp == "bc", values.count == address.distance(from: address.index(after: separator), to: address.endIndex),
              values.count >= 7 else { return false }
        var polymod = 1
        for value in Array(hrp.utf8.map { Int($0 >> 5) }) + [0] +
            Array(hrp.utf8.map { Int($0 & 31) }) + values {
            let top = polymod >> 25
            polymod = ((polymod & 0x1ffffff) << 5) ^ value
            for (bit, generator) in [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3].enumerated()
                where (top >> bit) & 1 != 0 {
                polymod ^= generator
            }
        }
        guard polymod == 1, values.first == 0 else { return false }
        var bits = 0, buffer = 0, decoded = [UInt8]()
        for value in values.dropFirst().dropLast(6) {
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                decoded.append(UInt8((buffer >> bits) & 255))
            }
        }
        return decoded.count == 20 && bits < 5 && ((buffer << (8 - bits)) & 255) == 0
    }

    static func validSolana(_ address: String) -> Bool {
        let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
        var bytes = [UInt8](repeating: 0, count: 32)
        for character in address {
            guard let index = alphabet.firstIndex(of: character) else { return false }
            var carry = index
            for offset in bytes.indices.reversed() {
                let value = Int(bytes[offset]) * 58 + carry
                bytes[offset] = UInt8(value & 255)
                carry = value >> 8
            }
            if carry != 0 { return false }
        }
        guard let firstNonzero = bytes.firstIndex(where: { $0 != 0 }) else { return false }
        let leadingZeros = address.prefix(while: { $0 == "1" }).count
        return leadingZeros + bytes.count - firstNonzero == 32
    }
}

struct DonationEligibility {
    static let firstDelay: TimeInterval = 7 * 24 * 60 * 60
    static let repeatDelay: TimeInterval = 30 * 24 * 60 * 60

    static func shouldPrompt(now: Date, firstUse: Date, completedUses: Int,
                             lastPrompt: Date?, neverPrompt: Bool) -> Bool {
        guard !neverPrompt, completedUses >= 5,
              now.timeIntervalSince(firstUse) >= firstDelay else { return false }
        if let lastPrompt {
            return now.timeIntervalSince(lastPrompt) >= repeatDelay
        }
        return true
    }
}

@MainActor
final class DonationStore {
    private let defaults: UserDefaults
    private let prefix = "donation."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func completedUse(offerPrompt: Bool = true, now: Date = Date()) -> Bool {
        let count = defaults.integer(forKey: prefix + "completedUses") + 1
        defaults.set(count, forKey: prefix + "completedUses")
        let firstUse = defaults.object(forKey: prefix + "firstUse") as? Date ?? now
        if defaults.object(forKey: prefix + "firstUse") == nil {
            defaults.set(firstUse, forKey: prefix + "firstUse")
        }
        let lastPrompt = defaults.object(forKey: prefix + "lastPrompt") as? Date
        let shouldShow = offerPrompt && DonationEligibility.shouldPrompt(now: now, firstUse: firstUse,
            completedUses: count, lastPrompt: lastPrompt,
            neverPrompt: defaults.bool(forKey: prefix + "neverPrompt"))
        if shouldShow { defaults.set(now, forKey: prefix + "lastPrompt") }
        return shouldShow
    }

    func deferPrompt(now: Date = Date()) {
        defaults.set(now, forKey: prefix + "lastPrompt")
    }

    func neverPromptAgain() {
        defaults.set(true, forKey: prefix + "neverPrompt")
    }
}

enum DonationQR {
    static func image(for address: String) -> CIImage? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(address.utf8)
        generator.correctionLevel = "M"
        return generator.outputImage
    }

    static func imageForDisplay(_ address: String) -> NSImage? {
        guard let output = image(for: address) else { return nil }
        let enlarged = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = CIContext().createCGImage(enlarged, from: enlarged.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: enlarged.extent.width, height: enlarged.extent.height))
    }
}

enum DonationClipboard {
    static func copy(_ address: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(address, forType: .string)
    }
}

struct DonationPromptView: View {
    let donate: () -> Void
    let later: () -> Void
    let never: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Support SecVisual Development").font(.title2.weight(.semibold))
            Text("If SecVisual is useful to you, you can support its development. Donations are optional.")
            HStack {
                Button("Support", action: donate).buttonStyle(.borderedProminent)
                Button("Later", action: later)
                Button("Don't Remind Me Again", action: never)
            }
        }
        .padding(24)
        .frame(width: 480)
        .accessibilityIdentifier("donationPrompt")
    }
}

struct DonationDetailsView: View {
    let close: () -> Void
    @State private var copied: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Support SecVisual Development").font(.title2.weight(.semibold))
                Text("Donations are optional. Check the network and address in your own wallet before sending funds.")
                addressCard(name: "Bitcoin (BTC)", network: "Bitcoin mainnet", address: DonationAddresses.bitcoin)
                addressCard(name: "Solana (SOL)", network: "Solana mainnet", address: DonationAddresses.solana)
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
            .padding(24)
            .frame(width: 560, alignment: .leading)
        }
        .frame(maxHeight: 720)
        .accessibilityIdentifier("donationDetails")
    }

    private func addressCard(name: String, network: String, address: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline)
            Text("Network: \(network)").font(.subheadline)
            Text(address).font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Address \(name): \(address)")
            if let qr = DonationQR.imageForDisplay(address) {
                Image(nsImage: qr).interpolation(.none)
                    .resizable().scaledToFit().frame(width: 160, height: 160)
                    .accessibilityLabel("QR code for \(name)")
            }
            Button(copied == address ? "Copied" : "Copy") {
                if DonationClipboard.copy(address) { copied = address }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}
