import AppKit

/// Modal confirmation for irreversible deletions. Returns true when the user confirms.
@MainActor
func confirmDestructive(title: String, message: String, confirmTitle: String) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = title
    alert.informativeText = message
    let remove = alert.addButton(withTitle: confirmTitle)
    remove.hasDestructiveAction = true
    alert.addButton(withTitle: LT("Отмена"))
    return alert.runModal() == .alertFirstButtonReturn
}
