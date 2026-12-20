import Foundation
import Testing
@testable import MusicCore

@Suite("Batch E: AutoEQ & Gapless")
struct BatchEAutoEQAndGaplessTests {
    @Test("AutoEQParser parses GraphicEQ log-frequency interpolation and auto preamp")
    func parseGraphicEQ() {
        let txt = "GraphicEQ: 25 2.0; 63 4.0; 250 0.0; 1000 -2.0; 4000 3.0; 16000 1.0"
        let profile = AutoEQParser.parse(txt, name: "Test Graphic")
        #expect(profile != nil)
        #expect(profile?.tenBandGains.count == 10)
        // 62 Hz is very close to 63 Hz -> ~4.0 dB
        #expect((profile?.tenBandGains[1] ?? 0) > 3.5)
        // 1000 Hz -> -2.0 dB
        #expect(abs((profile?.tenBandGains[5] ?? 0) - (-2.0)) < 0.2)
        // Preamp automatically negative to prevent clipping
        #expect((profile?.preampDB ?? 0) < 0)
    }

    @Test("AutoEQParser parses ParametricEQ RBJ filters and explicit Preamp")
    func parseParametricEQ() {
        let txt = """
        Preamp: -4.5 dB
        Filter 1: ON PK Fc 125 Hz Gain 4.0 dB Q 1.41
        Filter 2: ON PK Fc 4000 Hz Gain -3.0 dB Q 1.00
        Filter 3: OFF PK Fc 1000 Hz Gain 9.0 dB Q 1.00
        """
        let profile = AutoEQParser.parse(txt, name: "HD600 Custom")
        #expect(profile != nil)
        #expect(profile?.preampDB == -4.5)
        // Band 2 = 125 Hz should be boosted ~+4 dB
        #expect((profile?.tenBandGains[2] ?? 0) > 3.0)
        // Band 7 = 4000 Hz should be cut ~-3 dB
        #expect((profile?.tenBandGains[7] ?? 0) < -2.0)
        // OFF filter at 1000 Hz must be ignored
        #expect(abs(profile?.tenBandGains[5] ?? 99) < 0.6)
    }

    @Test("AutoEQCatalog matches connected Bluetooth device preferring most specific model")
    func matchBluetoothDevice() {
        let pro2 = AutoEQCatalog.matchConnectedDevice("小明 的 AirPods Pro 2")
        #expect(pro2?.id == "apple-airpods-pro-2")
        let xm5 = AutoEQCatalog.matchConnectedDevice("WH-1000XM5")
        #expect(xm5?.id == "sony-wh1000xm5")
        let none = AutoEQCatalog.matchConnectedDevice("iPhone 扬声器")
        #expect(none == nil)
    }
}
