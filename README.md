<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="">
</p>

<h1 align="center">Prompt Launcher</h1>

<p align="center">
  <strong>Select text anywhere, press a shortcut, read the answer.</strong><br>
  Translation and your own prompts on the Mac, with your own Gemini API key.
</p>

<p align="center">
  <a href="https://github.com/tachibanayu24/prompt-launcher/actions/workflows/build.yml"><img src="https://github.com/tachibanayu24/prompt-launcher/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Swift-6.2-F05138" alt="Swift 6.2">
</p>

<p align="center"><img src="docs/hero.webp" width="860" alt="A sentence selected in a Spanish mail, and its English translation in the panel over it"></p>

## Features

- **Translate what you select.** Select text in any app and press `⌘⇧J` for Japanese or `⌘⇧E` for English. The answer streams into a panel that floats above your windows.
- **Put it back in place.** `Return` pastes the result over the selection and then restores your clipboard, for this Mac only. `⌘C` copies the result instead.
- **Your own commands.** A command is a name, a prompt and a shortcut. Add "Fix grammar", "Summarize" or another language in Settings. Each one can use its own model.
- **Ask anything.** Press `⌃⇧⌘` together and let go, then type a question, about the selected text or about nothing in particular. Follow-up questions keep the conversation going.
- **Ask about what you can't select.** The camera button lets you pick a part of the screen and sends it with your question. You can also paste an image with `⌘V`.
- **Readable answers.** Markdown is shown as headings, lists, tables and code blocks. Text with box-drawing characters, such as a table from a terminal, stays monospaced and aligned. An answer that rendering would hide a part of is shown as written.
- **Time and tokens.** The panel's header shows how long an answer took, the tokens sent (`↑`) and received (`↓`), and the model, which you can switch there.
- **No server in between.** The app calls the Gemini API directly with your key. There is no account and no telemetry.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/ask.webp" alt="An error selected in a terminal, and a conversation about it in the panel"></td>
    <td width="50%" valign="top"><img src="docs/capture.webp" alt="A French shop sign picked from the screen, and what it says in English"></td>
  </tr>
  <tr>
    <td valign="top"><strong>Ask about the selection</strong>, then follow up.</td>
    <td valign="top"><strong>Ask about a part of the screen</strong> when the text can't be selected.</td>
  </tr>
</table>

<p align="center"><img src="docs/markdown.webp" width="640" alt="A translated Markdown document in the light panel: a heading, a list, a table and a code block"></p>

## Install

Requires a Mac with Apple silicon, macOS 26 or later, and Xcode 26 or later (Swift 6.2) to build.

```sh
git clone https://github.com/tachibanayu24/prompt-launcher.git
cd prompt-launcher
./scripts/build-app.sh --install   # builds, copies to /Applications and launches
```

The app lives in the menu bar (no Dock icon). There is no prebuilt download: the script signs the app locally and doesn't notarize it, so build it on the Mac that runs it.

If you plan to rebuild it, for example to update, run `./scripts/create-signing-identity.sh` once before the first build. It creates a self-signed certificate in your login keychain. Builds signed with it count as the same app, so macOS keeps the permissions below.

## Set up

1. **API key.** Settings opens at launch until a key is saved. Paste a key from [Google AI Studio](https://aistudio.google.com/apikey). It is stored in your login keychain.
2. **Accessibility.** macOS asks for this the first time you use a shortcut. The app needs it to read the selected text, to paste the result and to notice `⌃⇧⌘`.
3. **Screen Recording** (optional). Only the camera button needs it, and macOS asks the first time you click it.

## Usage

### Commands

| | |
|---|---|
| `⌘⇧J` (configurable) | Translate the selection to Japanese |
| `⌘⇧E` (configurable) | Translate the selection to English |
| Another command's shortcut, while a result is open | Run that command on the same text |
| The same shortcut again | Close the panel |

The menu bar icon lists the commands too.

To add one, open *Settings → Commands*, click *Add Command*, and give it a name and a prompt. Once it is saved, record its shortcut in the list. The prompt says what to do with the selected text, for example:

```
Fix the grammar and spelling. Keep the wording and the tone.
```

### Asking

| | |
|---|---|
| `⌃⇧⌘` pressed together and released | Open the conversation, or close it |
| `Return` / `⇧Return` | Send the question / start a new line |
| Camera button | Attach a part of the screen |
| `⌘V` | Attach the image on the clipboard, or paste text |
| `⌘N` | New conversation |

A closed conversation is kept for five minutes, so you can open it again where you left it. Opening it with different text selected starts a new one.

### In the panel

| | |
|---|---|
| `Return` | Replace the selection with the result, or insert it when nothing was selected (in a conversation, when the question field is empty) |
| `⌘C` | Copy the result, or only the part you selected in it |
| `⌘R` | Run it again |
| `Esc`, or a click outside | Close |
| Click the model's name | Switch the model for this command, or for questions, and run it again |
| Drag the header | Move; snaps to the center and the screen edges, hold `⌘` to turn snapping off |
| `⌘+` `⌘-` `⌘0` | Text size |

The panel opens on the display the pointer is on, and each display remembers its own position.

### Settings

| | |
|---|---|
| Gemini | API key and default model |
| Commands | `⌃⇧⌘` on or off; each command's name, prompt, model and shortcut |
| Appearance | Theme (auto, light, dark), opacity of the glass, text size |
| Launch at login | On or off |

The default model is `gemini-3.1-flash-lite`. The panel's menu offers other Gemini models, and Settings accepts any Gemini model id.

## Privacy

- The selected text, your questions and attached images go to `generativelanguage.googleapis.com` and nowhere else. How Google handles them is covered by the [Gemini API terms](https://ai.google.dev/gemini-api/terms).
- The app keeps text and answers in memory only. A command's text and result are dropped when the panel closes, and a conversation five minutes later. A picture taken with the camera button passes through a temporary folder and is deleted from it at once.
- The selected text is marked as data for the model, not as instructions. That makes it unlikely, not impossible, that text written to steer the model succeeds, so read a result before you paste it.

[SECURITY.md](SECURITY.md) has the details, and how to report a vulnerability.

## How it works

- **Reading the selection.** The app asks the focused element for its selected text through the Accessibility API. Where that gives nothing, it sends `⌘C`, reads the clipboard and restores it.
- **Showing the panel.** The panel takes the keyboard without activating the app, as Spotlight does, so the app you were in stays in front.
- **Calling Gemini.** Answers are streamed from `streamGenerateContent`, with thinking turned down to the lowest setting the model accepts. The first run on a new model may send the request more than once to find that setting. An answer that was cut short is shown as an error, not as a result.
- **Pasting the result.** The app sends `⌘V` only if the keyboard is still where the text was selected. If it has moved, the result is copied instead.

| | |
|---|---|
| `AppDelegate` | Menus, shortcuts, running commands, the conversation |
| `Command` | Commands, their storage, and the prompts sent to the model |
| `Selection` | Reading the selection, pasting the result, restoring the clipboard |
| `Gemini` | The streaming API client |
| `RunSession` | One command running on a text, or a conversation |
| `PanelController`, `PanelPlacement` | The floating panel, its keys, and its position on each display |
| `ResultView`, `ResultRenderer`, `MarkdownFidelity` | The panel's content, Markdown rendering, and the check that it hides nothing |
| `ModifierChord` | Noticing `⌃⇧⌘` pressed on their own |
| `ScreenCapture`, `AttachedImage` | Picking a part of the screen, and preparing images to send |

## Limitations

- Selections over 20,000 characters are refused.
- In apps that are read with `⌘C`, pressing a shortcut with nothing selected can send the current line, because some editors copy the whole line.
- An app that is slow to respond to `⌘C` or `⌘V` can leave the selection or the result on the clipboard.
- The app's interface is in English only.
- The panel overrides private AppKit methods to keep the same glass look with and without focus. A future macOS update could break that.

## Development

```sh
swift build                        # compile
swift test                         # run the tests; no API key needed
./scripts/build-app.sh             # build/Prompt Launcher.app
./scripts/build-app.sh --dev       # build/Prompt Launcher Dev.app: its own bundle id, settings and API key
```

The tests that take the keyboard are skipped unless `CI` is set. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to drive the dev app.

## License

[MIT](LICENSE). The vendored [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) keeps its [own license](Vendor/KeyboardShortcuts/license) (MIT).
