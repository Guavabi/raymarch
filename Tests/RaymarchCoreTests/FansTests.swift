import Foundation
import Testing
@testable import RaymarchCore
import SMC

@Suite struct FansTests {
    @Test func parsesTypedSpeeds() {
        #expect(Fans.parse("3000") == .rpm(3000))
        #expect(Fans.parse(" 3,500 RPM ") == .rpm(3500))
        #expect(Fans.parse("2400rpm") == .rpm(2400))
        #expect(Fans.parse("60%") == .percent(60))
        #expect(Fans.parse("100%") == .maximum)
        #expect(Fans.parse("Max") == .maximum)
        #expect(Fans.parse("auto") == .automatic)
        for bad in ["", "fast", "-5", "120%", "99999", "nan", "%"] { #expect(Fans.parse(bad) == nil) }
    }

    @Test func clampsToTheFansRange() {
        #expect(Fans.rpm(.rpm(1000), minimum: 2317, maximum: 6800) == 2317)
        #expect(Fans.rpm(.rpm(9000), minimum: 2317, maximum: 6800) == 6800)
        #expect(Fans.rpm(.percent(50), minimum: 2000, maximum: 6000) == 4000)
        #expect(Fans.rpm(.maximum, minimum: 2000, maximum: 6000) == 6000)
        #expect(Fans.rpm(.automatic, minimum: 2000, maximum: 6000) == nil)
    }

    @Test func describesFans() {
        #expect(Fans.title(.rpm(3000), fans: 2) == "Set fans to 3,000 rpm")
        #expect(Fans.title(.percent(60), fans: 1) == "Set the fan to 60%")
        #expect(Fans.label(actual: 2401.6, target: 0, manual: false) == "2,402 rpm · auto")
        #expect(Fans.label(actual: 3000, target: 3000, manual: true) == "3,000 rpm · manual, 3,000 rpm")
    }

    @Test func smcNumbersRoundTrip() {
        // F0Mn on an M3 Pro: 2317 as a little-endian float.
        #expect(SMCValue.decode(type: "flt ", bytes: [0, 208, 16, 69]) == 2317)
        #expect(SMCValue.encode(2317, type: "flt ", size: 4) == [0, 208, 16, 69])
        #expect(SMCValue.decode(type: "fpe2", bytes: [0x17, 0x70]) == 1500)
        #expect(SMCValue.encode(1500, type: "fpe2", size: 2) == [0x17, 0x70])
        #expect(SMCValue.encode(1, type: "ui8 ", size: 1) == [1])
        #expect(SMCValue.decode(type: "ui8 ", bytes: [3]) == 3)
        #expect(SMCValue.encode(1, type: "ui8 ", size: 2) == nil)
        #expect(SMCValue.encode(-1, type: "flt ", size: 4) == nil)
        #expect(SMCValue.decode(type: "ch8*", bytes: [65]) == nil)
    }

    @Test func extensionIsDocumentedAndOff() {
        #expect(Config.standard.extensions["fans"]?.enabled == false)
        for id in ["fans:control", "fans:auto", "fans:max"] {
            #expect(CommandDescriptions.all[id] != nil)
            #expect(Config.standard.commandSymbols[id] != nil)
        }
    }
}
