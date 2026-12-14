import CoreGraphics
import CrabMonCore
import Testing

@Suite struct ItemVisibilityTests {
  let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
  let rightOfNotch = CGRect(x: 840, y: 950, width: 672, height: 32)

  @Test func itemRightOfTheNotchIsVisible() {
    let frame = CGRect(x: 1200, y: 950, width: 60, height: 24)
    #expect(!ItemVisibility.isHidden(frame: frame, screen: screen, rightOfNotch: rightOfNotch))
    #expect(!ItemVisibility.isHidden(frame: frame, screen: screen, rightOfNotch: nil))
  }

  @Test func itemUnderTheNotchIsHidden() {
    let frame = CGRect(x: 700, y: 950, width: 60, height: 24)
    #expect(ItemVisibility.isHidden(frame: frame, screen: screen, rightOfNotch: rightOfNotch))
  }

  @Test func itemOffTheScreenOrWithoutAWindowIsHidden() {
    #expect(ItemVisibility.isHidden(frame: nil, screen: screen, rightOfNotch: nil))
    #expect(ItemVisibility.isHidden(frame: .zero, screen: screen, rightOfNotch: nil))
    let off = CGRect(x: -200, y: 950, width: 60, height: 24)
    #expect(ItemVisibility.isHidden(frame: off, screen: screen, rightOfNotch: nil))
  }

  @Test func itemOnASecondScreenUsesThatScreen() {
    let second = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
    let frame = CGRect(x: 3800, y: 1410, width: 60, height: 24)
    #expect(!ItemVisibility.isHidden(frame: frame, screen: second, rightOfNotch: nil))
  }
}
