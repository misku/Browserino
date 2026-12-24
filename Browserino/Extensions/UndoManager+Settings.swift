//
//  UndoManager+Settings.swift
//  Browserino
//

import AppKit

extension UndoManager {
    /// Lets Undo take back the next change of these settings. The menu shows
    /// the name, e.g. "Undo Move Rule". Undo opens the tab of the change, so
    /// that a person sees what happens.
    func registerChange(_ name: String, of keys: [String]) {
        let defaults = UserDefaults.standard
        let values = defaults.dictionaryWithValues(forKeys: keys)
        let tab = SettingsPane(rawValue: defaults.integer(forKey: "settingsTab"))

        // With the cursor in a text field, Command-Z undoes the text. The next
        // Command-Z is for this change, so the typing ends here.
        if let window = NSApp.mainWindow, window.firstResponder is NSTextView {
            window.makeFirstResponder(nil)
        }

        setActionName(name)
        registerUndo(withTarget: defaults) { [unowned self] defaults in
            if let tab {
                (NSApp.delegate as? AppDelegate)?.show(tab)
            }

            // What is registered during an undo is for Redo.
            registerChange(name, of: keys)
            defaults.setValuesForKeys(values)
        }
    }
}
