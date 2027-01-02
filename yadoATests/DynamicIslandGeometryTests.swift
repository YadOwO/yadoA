import CoreGraphics
import Testing
@testable import yadoA

/// 灵动岛位置的换算：落款要一直躲在岛下面，算错就会露出来。
@MainActor
@Suite("灵动岛位置")
struct DynamicIslandGeometryTests {
    /// 18 Pro 的灵动岛比其他机型窄。
    @Test func narrowIslandOnEighteenPro() throws {
        let frame = try #require(DynamicIslandGeometry.frame(machine: "iPhone19,2", nativeWidth: 1206, pointWidth: 402))
        #expect(abs(frame.width - 94.67) < 0.01)
        #expect(abs(frame.midX - 201) < 0.01)
        #expect(frame.minY == 14)
    }

    /// iPhone Air 的灵动岛离屏幕顶部更远。
    @Test func lowerIslandOnAir() throws {
        let frame = try #require(DynamicIslandGeometry.frame(machine: "iPhone18,4", nativeWidth: 1260, pointWidth: 420))
        #expect(frame.minY == 20)
    }

    /// 开了「放大显示」时 pt 变大，换算后的位置要跟着变小，仍然左右居中。
    @Test func followsDisplayZoom() throws {
        let frame = try #require(DynamicIslandGeometry.frame(machine: "iPhone19,2", nativeWidth: 1206, pointWidth: 375))
        #expect(abs(frame.midX - 187.5) < 0.01)
        #expect(abs(frame.width - 284 * 375 / 1206) < 0.01)
    }

    /// 没有灵动岛、不认识的机型、iPad 和 iPhone Duo（`iPhone19,4`）都不显示。
    @Test(arguments: ["iPhone14,5", "iPhone99,1", "iPhone19,4", "iPad16,3", ""])
    func hidesOnUnknownMachines(machine: String) {
        #expect(DynamicIslandGeometry.frame(machine: machine, nativeWidth: 1206, pointWidth: 402) == nil)
    }
}
