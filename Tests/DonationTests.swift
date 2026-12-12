import AppKit
import CoreImage
import Foundation
import XCTest
@testable import SecVisualHost

@MainActor
final class DonationTests: XCTestCase {
    func testEligibilityAndClockChanges() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let eligible = now.addingTimeInterval(-DonationEligibility.firstDelay)
        XCTAssertFalse(DonationEligibility.shouldPrompt(now: now, firstUse: eligible,
            completedUses: 4, lastPrompt: nil, neverPrompt: false))
        XCTAssertFalse(DonationEligibility.shouldPrompt(now: now, firstUse: eligible.addingTimeInterval(1),
            completedUses: 5, lastPrompt: nil, neverPrompt: false))
        XCTAssertTrue(DonationEligibility.shouldPrompt(now: now, firstUse: eligible,
            completedUses: 5, lastPrompt: nil, neverPrompt: false))
        XCTAssertFalse(DonationEligibility.shouldPrompt(now: now, firstUse: eligible,
            completedUses: 5, lastPrompt: now.addingTimeInterval(-DonationEligibility.repeatDelay + 1),
            neverPrompt: false))
        XCTAssertTrue(DonationEligibility.shouldPrompt(now: now, firstUse: eligible,
            completedUses: 5, lastPrompt: now.addingTimeInterval(-DonationEligibility.repeatDelay),
            neverPrompt: false))
        XCTAssertFalse(DonationEligibility.shouldPrompt(now: now, firstUse: eligible,
            completedUses: 5, lastPrompt: now.addingTimeInterval(1), neverPrompt: false))
        XCTAssertFalse(DonationEligibility.shouldPrompt(now: now, firstUse: eligible,
            completedUses: 5, lastPrompt: nil, neverPrompt: true))
    }

    func testDismissalPersistsWithoutChangingFeatures() {
        let suite = "tech.huyluux.SecVisual.DonationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(now.addingTimeInterval(-DonationEligibility.firstDelay), forKey: "donation.firstUse")
        defaults.set(4, forKey: "donation.completedUses")
        let store = DonationStore(defaults: defaults)
        XCTAssertTrue(store.completedUse(now: now))
        XCTAssertFalse(store.completedUse(now: now.addingTimeInterval(1)))
        store.deferPrompt(now: now.addingTimeInterval(DonationEligibility.repeatDelay + 1))
        XCTAssertFalse(store.completedUse(now: now.addingTimeInterval(DonationEligibility.repeatDelay + 2)))
        store.neverPromptAgain()
        XCTAssertFalse(store.completedUse(now: now.addingTimeInterval(3 * DonationEligibility.repeatDelay)))
    }

    func testFirstUseStartsWithCompletedModeUse() {
        let suite = "tech.huyluux.SecVisual.DonationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DonationStore(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "donation.firstUse"))
        let firstSession = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(store.completedUse(now: firstSession))
        XCTAssertEqual(defaults.object(forKey: "donation.firstUse") as? Date, firstSession)
    }

    func testAddressesClipboardAndQR() {
        XCTAssertTrue(DonationAddresses.validBitcoin(DonationAddresses.bitcoin))
        XCTAssertTrue(DonationAddresses.validSolana(DonationAddresses.solana))
        XCTAssertFalse(DonationAddresses.validBitcoin(String(DonationAddresses.bitcoin.dropLast()) + "q"))
        XCTAssertFalse(DonationAddresses.validSolana(DonationAddresses.solana + "0"))
        XCTAssertFalse(DonationAddresses.validSolana("2"))
        XCTAssertFalse(DonationAddresses.validSolana("1" + DonationAddresses.solana))
        let pasteboard = NSPasteboard.withUniqueName()
        for address in [DonationAddresses.bitcoin, DonationAddresses.solana] {
            XCTAssertTrue(DonationClipboard.copy(address, to: pasteboard))
            XCTAssertEqual(pasteboard.string(forType: .string), address)
            let image = DonationQR.image(for: address)!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(),
                                      options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])!
            let decoded = detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
            XCTAssertEqual(decoded.first, address)
        }
    }
}
