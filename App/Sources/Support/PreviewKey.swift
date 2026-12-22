import AppKit

extension NSEvent {
    /// Space without Command, Control, or Option, which opens and closes previews. VoiceOver's
    /// Control-Option-Space still presses the focused button.
    var isPreviewKeyDown: Bool {
        type == .keyDown && keyCode == 49
            && modifierFlags.intersection([.command, .control, .option]).isEmpty
    }
}
