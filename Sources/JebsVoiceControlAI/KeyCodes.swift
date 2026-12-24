import Carbon

/// Key codes for named keys, and for characters on the user's current keyboard layout.
enum KeyCodes {
    private static let named: [String: Int] = [
        "return": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "home": kVK_Home, "end": kVK_End,
        "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
    ]

    static func code(for key: String) -> (CGKeyCode, shifted: Bool)? {
        if let code = named[key] { return (CGKeyCode(code), false) }
        // Search the active layout, so "command z" is right on AZERTY and Dvorak too.
        for shifted in [false, true] {
            for code in 0..<UInt16(51) where character(code, shifted: shifted) == key { return (code, shifted) }
        }
        return nil
    }

    private static func character(_ code: UInt16, shifted: Bool) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> String? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var dead: UInt32 = 0, length = 0
            var units = [UniChar](repeating: 0, count: 4)
            let modifiers: UInt32 = shifted ? UInt32(shiftKey >> 8) & 0xFF : 0
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &units)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: units, count: length).lowercased()
        }
    }
}
