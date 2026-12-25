//
//  DesignSystemTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
@testable import siptrack

/// The design system's rules that are not looks: how an avatar reads a person's colour and
/// picks its letter, how a grid of numbers falls into rows, how a control shows its state,
/// and how far a small control takes touches.
struct DesignSystemTests {
    // MARK: - Avatar

    @Test func anAvatarReadsTheColourAProfileStores() throws {
        let orange = try #require(DSAvatarFill(hex: "#FF8000"))
        #expect(orange.red == 1)
        #expect(abs(orange.green - 128.0 / 255) < 0.0001)
        #expect(orange.blue == 0)
        // The "#" and the case of the digits do not matter.
        #expect(DSAvatarFill(hex: "ff8000") == orange)
        #expect(DSAvatarFill(hex: " #FF8000 ") == orange)
    }

    @Test func anAvatarWithoutAColourHasNoFill() {
        // A profile with no colour stores an empty string.
        #expect(DSAvatarFill(hex: "") == nil)
        #expect(DSAvatarFill(hex: "#FFF") == nil)
        #expect(DSAvatarFill(hex: "#GGGGGG") == nil)
        #expect(DSAvatarFill(hex: "#FF80001") == nil)
        // Six characters that an integer parser would take, but not six digits.
        #expect(DSAvatarFill(hex: "+12345") == nil)
    }

    @Test func anAvatarsLetterIsTheOneThatReadsBestOnItsColour() throws {
        // The mockup's light colours take a dark letter.
        for hex in ["#8FD3FF", "#FFD27A", "#C7B8FF", "#9BE5B0", "#FFFFFF", "#F0A830"] {
            let fill = try #require(DSAvatarFill(hex: hex))
            #expect(fill.takesDarkInitial, "\(hex) takes a dark letter")
        }
        // A deep colour takes a white one.
        for hex in ["#000000", "#3A2A8C", "#B71540", "#1C1C2E"] {
            let fill = try #require(DSAvatarFill(hex: hex))
            #expect(!fill.takesDarkInitial, "\(hex) takes a white letter")
        }
    }

    @Test func anAvatarShowsTheFirstLetterOfTheName() {
        #expect(DSAvatarFill.initial(of: "Mariana") == "M")
        #expect(DSAvatarFill.initial(of: "diego ruiz") == "D")
        // A username comes with its "@", or with a stray space.
        #expect(DSAvatarFill.initial(of: "@anapau") == "A")
        #expect(DSAvatarFill.initial(of: "  santi") == "S")
        #expect(DSAvatarFill.initial(of: "élan") == "É")
        #expect(DSAvatarFill.initial(of: "7up") == "7")
        // Nothing to show.
        #expect(DSAvatarFill.initial(of: "") == "")
        #expect(DSAvatarFill.initial(of: "🍺") == "")
    }

    // MARK: - Stat grid

    @Test func aStatGridPutsTwoCellsToARow() {
        #expect(DSStatGridLayout.columns(isAccessibilitySize: false) == 2)
        #expect(DSStatGridLayout.rows(count: 6, columns: 2) == [[0, 1], [2, 3], [4, 5]])
        // An odd count: the last cell has its row to itself, with no empty cell beside it.
        #expect(DSStatGridLayout.rows(count: 5, columns: 2) == [[0, 1], [2, 3], [4]])
        #expect(DSStatGridLayout.rows(count: 1, columns: 2) == [[0]])
        #expect(DSStatGridLayout.rows(count: 0, columns: 2).isEmpty)
    }

    @Test func aStatGridIsOneColumnAtTheAccessibilityTextSizes() {
        #expect(DSStatGridLayout.columns(isAccessibilitySize: true) == 1)
        #expect(DSStatGridLayout.rows(count: 3, columns: 1) == [[0], [1], [2]])
    }

    // MARK: - Controls

    @Test func aDisabledControlDoesNotAnswerAPress() {
        #expect(DSOpacity.control(isPressed: false, isEnabled: true) == 1)
        #expect(DSOpacity.control(isPressed: true, isEnabled: true) == DSOpacity.pressed)
        #expect(DSOpacity.control(isPressed: false, isEnabled: false) == DSOpacity.disabled)
        #expect(DSOpacity.control(isPressed: true, isEnabled: false) == DSOpacity.disabled)
    }

    @Test func aPressShowsInItsFirstFrameAndEasesBack() {
        // Going down nothing animates, so the dim is whole in the frame the finger lands:
        // an ease has done a fifth of its way after one frame, and a quick tap is over.
        #expect(DSMotion.press(true) == nil)
        #expect(DSMotion.press(false) == .easeOut(duration: 0.15))
    }

    @Test func aSmallControlTakesTouchesOutToTheMinimum() {
        // Every control that draws smaller than the target reaches it exactly.
        for side in [DSSize.pill, DSSize.iconButton, DSSize.iconButtonSmall, DSSize.searchField] {
            #expect(side + 2 * DSTouchTarget.outset(forSide: side) == DSSize.touchTarget)
        }
        // One already large enough takes no more.
        #expect(DSTouchTarget.outset(forSide: DSSize.touchTarget) == 0)
        #expect(DSTouchTarget.outset(forSide: DSSize.button) == 0)
    }
}
