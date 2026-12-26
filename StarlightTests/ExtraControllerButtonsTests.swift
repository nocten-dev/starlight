import XCTest
import GameController
@testable import Starlight

final class ExtraControllerButtonsTests: XCTestCase {
    func testEachButtonMapsToItsOwnSunshineFlag() {
        XCTAssertEqual(ExtraControllerButton.paddle1.flag, 0x010000)
        XCTAssertEqual(ExtraControllerButton.paddle2.flag, 0x020000)
        XCTAssertEqual(ExtraControllerButton.paddle3.flag, 0x040000)
        XCTAssertEqual(ExtraControllerButton.paddle4.flag, 0x080000)
        XCTAssertEqual(ExtraControllerButton.misc.flag, 0x200000)
    }

    func testFlagsLiveInTheUpperHalfAndNeverCollideWithTheStandardButtons() {
        let standard = Int32(A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
                             LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG)
        let all = ExtraControllerButton.flags(pressed: Set(ExtraControllerButton.allCases))
        XCTAssertEqual(all & standard, 0)
        XCTAssertEqual(all & Int32(TOUCHPAD_FLAG), 0)
        XCTAssertEqual(all & 0xFFFF, 0)
    }

    func testPressedButtonsAreOredTogether() {
        XCTAssertEqual(ExtraControllerButton.flags(pressed: []), 0)
        XCTAssertEqual(ExtraControllerButton.flags(pressed: [.paddle2]), 0x020000)
        XCTAssertEqual(ExtraControllerButton.flags(pressed: [.paddle1, .paddle4, .misc]), 0x010000 | 0x080000 | 0x200000)
    }

    func testSupportedFlagsOnlyAdvertiseWhatThePadHas() {
        XCTAssertEqual(ExtraControllerButton.supportedFlags(present: []), 0)
        XCTAssertEqual(ExtraControllerButton.supportedFlags(present: [.misc]), UInt32(MISC_FLAG))
        XCTAssertEqual(
            ExtraControllerButton.supportedFlags(present: [.paddle1, .paddle2, .paddle3, .paddle4]),
            UInt32(PADDLE1_FLAG | PADDLE2_FLAG | PADDLE3_FLAG | PADDLE4_FLAG)
        )
    }

    func testPaddlesFollowTheSdlOrderOnTheXboxEliteAndTheBackButtons() {
        XCTAssertEqual(ExtraControllerButton.paddle1.inputNames.first, GCInputXboxPaddleOne)
        XCTAssertEqual(ExtraControllerButton.paddle2.inputNames.first, GCInputXboxPaddleTwo)
        XCTAssertEqual(ExtraControllerButton.paddle3.inputNames.first, GCInputXboxPaddleThree)
        XCTAssertEqual(ExtraControllerButton.paddle4.inputNames.first, GCInputXboxPaddleFour)
        XCTAssertEqual(ExtraControllerButton.misc.inputNames, [GCInputButtonShare])

        // back buttons: right side is odd (1, 3), left side is even (2, 4); position 0 comes first
        let backRight0 = __GCInputBackRightButton(0).rawValue
        let backLeft0 = __GCInputBackLeftButton(0).rawValue
        let backRight1 = __GCInputBackRightButton(1).rawValue
        let backLeft1 = __GCInputBackLeftButton(1).rawValue
        XCTAssertEqual(ExtraControllerButton.paddle1.inputNames.last, backRight0)
        XCTAssertEqual(ExtraControllerButton.paddle2.inputNames.last, backLeft0)
        XCTAssertEqual(ExtraControllerButton.paddle3.inputNames.last, backRight1)
        XCTAssertEqual(ExtraControllerButton.paddle4.inputNames.last, backLeft1)
        XCTAssertEqual(Set([backRight0, backLeft0, backRight1, backLeft1]).count, 4)
    }

    func testNoPhysicalButtonsMeansNoExtraInputsAndNothingPressed() {
        let pressed = ExtraControllerButton.pressed(in: [:])
        XCTAssertTrue(pressed.isEmpty)
    }
}
