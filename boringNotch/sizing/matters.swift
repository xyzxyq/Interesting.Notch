//
//  sizeMatters.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 05/08/24.
//

import Defaults
import Foundation
import SwiftUI

let downloadSneakSize: CGSize = .init(width: 65, height: 1)
let batterySneakSize: CGSize = .init(width: 160, height: 1)

let shadowPadding: CGFloat = 20
let openNotchSize: CGSize = .init(width: 580, height: 190)
// Keep the full 82-point fish area inside the window while the notch expands
// and the fish retracts. Shadow padding also leaves room for spring overshoot.
let windowSize: CGSize = .init(width: openNotchSize.width + 208, height: openNotchSize.height + shadowPadding + 82)
let cornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 19, bottom: 24), closed: (top: 6, bottom: 14))

enum MusicPlayerImageSizes {
    static let cornerRadiusInset: (opened: CGFloat, closed: CGFloat) = (opened: 13.0, closed: 4.0)
    static let size = (opened: CGSize(width: 90, height: 90), closed: CGSize(width: 20, height: 20))
}

@MainActor func getScreenFrame(_ screenUUID: String? = nil) -> CGRect? {
    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }
    
    if let screen = selectedScreen {
        return screen.frame
    }
    
    return nil
}

@MainActor func getClosedNotchGeometry(screenUUID: String? = nil) -> (size: CGSize, housing: CGSize) {
    let display = if let screenUUID { NSScreen.screen(withUUID: screenUUID) } else { NSScreen.main }
    guard let screen = display else {
        return (CGSize(width: 185, height: 32), .zero)
    }
    let cutout = screen.safeAreaInsets.top
    var width: CGFloat = 185
    if cutout > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
       left.width > 0, right.width > 0, left.width + right.width < screen.frame.width {
        width = screen.frame.width - left.width - right.width + 4
    }

    let mode = cutout > 0 ? Defaults[.notchHeightMode] : Defaults[.nonNotchHeightMode]
    let height: CGFloat
    switch mode {
    case .matchRealNotchSize:
        height = cutout > 0 ? cutout : NSScreen.screens.first { $0.safeAreaInsets.top > 0 }?.safeAreaInsets.top ?? 32
    case .matchMenuBar:
        // An auto-hidden menu bar reports zero inset even when this display should show the notch.
        let menu = screen.frame.maxY - screen.visibleFrame.maxY
        height = max(cutout, menu > 0 ? menu : NSStatusBar.system.thickness)
    case .custom:
        height = cutout > 0 ? min(45, max(15, Defaults[.notchHeight])) : min(40, max(0, Defaults[.nonNotchHeight]))
    }
    let housing = cutout > 0 ? CGSize(width: width - 4, height: cutout) : .zero
    return (CGSize(width: width, height: height), housing)
}
