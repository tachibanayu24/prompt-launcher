import AppKit
import Testing
@testable import PromptLauncher

/// On pasteboards of their own: the clipboard of whoever runs the tests is left alone.
@MainActor @Suite struct SelectionTests {
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    func withPasteboard(_ body: (NSPasteboard) -> Void) {
        let pasteboard = NSPasteboard(name: .init("PromptLauncherTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        body(pasteboard)
    }

    func put(_ text: String, marks: [NSPasteboard.PasteboardType] = [], on pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for mark in marks { item.setString("", forType: mark) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    @Test func aCopiedSelectionIsTakenAndTheClipboardPutBack() {
        withPasteboard { pasteboard in
            put("before", on: pasteboard)
            let saved = Selection.Snapshot(pasteboard)
            put("selected", on: pasteboard)
            #expect(Selection.takeCopy(from: pasteboard, restoring: saved) == "selected")
            #expect(pasteboard.string(forType: .string) == "before")
        }
    }

    @Test func aSecretIsNotTakenAsASelection() {
        withPasteboard { pasteboard in
            put("before", on: pasteboard)
            let saved = Selection.Snapshot(pasteboard)
            put("secret", marks: [Self.concealed], on: pasteboard)
            #expect(Selection.takeCopy(from: pasteboard, restoring: saved) == nil)
            #expect(pasteboard.string(forType: .string) == "before")
        }
    }

    /// The clipboard changes hands between the look at its marks and the reading of its text.
    @Test func aCopyThatChangesWhileItIsReadIsNotTaken() {
        final class Late: NSObject, NSPasteboardTypeOwner {
            func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
                sender.clearContents()
                sender.setString("secret", forType: .string)
            }
        }
        withPasteboard { pasteboard in
            let saved = Selection.Snapshot(pasteboard)
            let owner = Late()
            pasteboard.declareTypes([.string], owner: owner)
            #expect(Selection.takeCopy(from: pasteboard, restoring: saved) == nil)
            #expect(pasteboard.string(forType: .string) == "secret")
        }
    }

    @Test func whatWasMarkedIsPutBackMarked() {
        withPasteboard { pasteboard in
            put("secret", marks: [Self.concealed], on: pasteboard)
            let saved = Selection.Snapshot(pasteboard)
            put("selected", on: pasteboard)
            saved.restore(to: pasteboard)
            #expect(pasteboard.string(forType: .string) == "secret")
            #expect(pasteboard.types?.contains(Self.concealed) == true)
        }
    }

    /// Some apps only declare the mark, and never put anything behind it.
    @Test func aMarkWithNothingBehindItIsKeptToo() {
        withPasteboard { pasteboard in
            pasteboard.declareTypes([.string, Self.concealed], owner: nil)
            pasteboard.setString("secret", forType: .string)
            let saved = Selection.Snapshot(pasteboard)
            put("selected", on: pasteboard)
            saved.restore(to: pasteboard)
            #expect(pasteboard.string(forType: .string) == "secret")
            #expect(pasteboard.types?.contains(Self.concealed) == true)
        }
    }
}
