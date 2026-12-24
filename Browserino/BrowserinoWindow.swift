//
//  BrowserinoWindow.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 06.06.2024.
//

import Foundation
import AppKit

class BrowserinoWindow: NSPanel {
    static let selectorWidth: CGFloat = 250
    static let selectorHeight: CGFloat = 200

    /// .nonactivatingPanel would otherwise refuse key status, which the
    /// keyboard-driven picker depends on.
    override var canBecomeKey: Bool { true }

    public convenience init() {
        self.init(
            contentRect: .init(x: 0, y: 0, width: Self.selectorWidth, height: Self.selectorHeight),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        
        self.titlebarAppearsTransparent = true
        self.titleVisibility = .hidden
        self.minSize = NSSize(width: Self.selectorWidth, height: Self.selectorHeight)
        
        self.standardWindowButton(.miniaturizeButton)?.isHidden = true
        self.standardWindowButton(.closeButton)?.isHidden = true
        self.standardWindowButton(.zoomButton)?.isHidden = true
        
        self.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllSpaces]
        self.isOpaque = false
        self.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
        self.isMovable = false
        self.deactivateDelay()
    }
    
    /// The size the user gave the picker by dragging its edge, `nil` before that.
    static var userSize: NSSize? {
        get {
            if let size = UserDefaults.standard.string(forKey: "pickerSize") {
                return NSSizeFromString(size)
            }

            // Earlier versions saved the frame of every picker, as "x y width
            // height" and the screen. The user didn't set a frame that still
            // has the default size.
            let frame = (UserDefaults.standard.string(forKey: "NSWindow Frame prompt_Size") ?? "")
                .split(separator: " ")
                .compactMap { Double($0) }

            guard frame.count >= 4, frame[2] != selectorWidth || frame[3] != selectorHeight else {
                return nil
            }

            return NSSize(width: frame[2], height: frame[3])
        }
        set {
            UserDefaults.standard.set(newValue.map(NSStringFromSize), forKey: "pickerSize")
        }
    }

    func deactivateDelay() {
        self.hidesOnDeactivate = false
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
            // A picker answered this fast is closed and must not come back.
            guard self.isVisible else {
                return
            }

            NSApplication.shared.activate(ignoringOtherApps: true)
            self.makeKeyAndOrderFront(nil)
            self.hidesOnDeactivate = true
        }
    }
}
