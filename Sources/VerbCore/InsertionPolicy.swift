import Foundation

/// Whether the element in front can take text, judged from what Accessibility reports about it.
public enum InsertionPolicy {
    /// Apps that hold passwords: nothing typed or read there.
    private static let passwordManagers: Set<String> = ["com.agilebits.onepassword7", "com.1password.1password", "com.apple.Passwords", "com.apple.keychainaccess", "com.bitwarden.desktop",
                                                        "org.keepassxc.keepassxc", "com.lastpass.LastPass", "in.sinew.Enpass-Desktop"]
    public static func holdsPasswords(_ bundleID: String?) -> Bool { bundleID.map(passwordManagers.contains) ?? false }

    public enum Verdict: Equatable, Sendable {
        /// A text field, text area or editor: paste into it.
        case textField
        /// Something is focused but may not take text, as in some web and Electron apps.
        /// Paste anyway, and leave the text on the clipboard in case nothing arrived.
        case unknown
        /// Nothing can take text here, such as the desktop: copy the text for ⌘V instead.
        case none
    }

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    /// Roles of things that show or hold other things but take no text: a page, a list, a window.
    /// AXGroup and a missing role are not here: apps that expose little, such as Electron's, still get the paste.
    public static let noTextRoles: Set<String> = ["AXWebArea", "AXList", "AXOutline", "AXTable", "AXScrollArea", "AXImage", "AXButton", "AXWindow", "AXApplication", "AXSplitGroup"]

    /// `editable` is whether Accessibility says the element or one above it can be edited.
    public static func verdict(hasElement: Bool, role: String?, hasTextRange: Bool, bundleID: String, isVerb: Bool, editable: Bool = false) -> Verdict {
        guard hasElement, !isVerb else { return .none }
        if hasTextRange || textRoles.contains(role ?? "") { return .textField }
        // A page or a list with nothing editable in it, as after Show Desktop: nowhere to type. A terminal or a
        // code editor that draws its own text shows only its window: there the paste is tried.
        if !editable, noTextRoles.contains(role ?? ""), !(role == "AXWindow" && CodeBundles.isCode(bundleID)) { return .none }
        // The desktop and Finder windows take files, not text.
        if bundleID == "com.apple.finder" { return .none }
        return .unknown
    }
}
