//
//  MainMenu.swift
//  Browserino
//

import AppKit

extension NSMenu {
    /// The menu bar of Browserino. An item doesn't have a target, so macOS asks
    /// the text field, the window, the app and the app delegate in this order.
    static func browserinoMenuBar() -> NSMenu {
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            menu.items = items

            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            return item
        }

        func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }

        let menuBar = NSMenu()
        menuBar.items = [
            menu("Browserino", [
                item("About Browserino", #selector(AppDelegate.openAbout)),
                .separator(),
                item("Settings…", #selector(AppDelegate.openPreferences), ","),
                .separator(),
                item("Hide Browserino", #selector(NSApplication.hide(_:)), "h"),
                .separator(),
                item("Quit Browserino", #selector(NSApplication.terminate(_:)), "q"),
            ]),
            menu("File", [
                item("New Rule", #selector(AppDelegate.newRule), "n"),
                .separator(),
                item("Close", #selector(NSWindow.performClose(_:)), "w"),
            ]),
            menu("Edit", [
                item("Undo", Selector(("undo:")), "z"),
                // The capital letter stands for Shift.
                item("Redo", Selector(("redo:")), "Z"),
                .separator(),
                item("Cut", #selector(NSText.cut(_:)), "x"),
                item("Copy", #selector(NSText.copy(_:)), "c"),
                item("Paste", #selector(NSText.paste(_:)), "v"),
                item("Select All", #selector(NSText.selectAll(_:)), "a"),
            ]),
            menu("Window", [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                item("Zoom", #selector(NSWindow.performZoom(_:))),
            ]),
        ]

        return menuBar
    }
}
