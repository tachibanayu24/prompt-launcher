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

- **One keystroke.** Select text in any app and press `⌘⇧J` for Japanese or `⌘⇧E` for English. The answer streams into a panel in the middle of the screen, a second or so later.
- **Give it back.** `Return` pastes the result over the selection, `⌘C` copies it, `Esc` closes. Your clipboard is put back afterwards, and the result only goes where the text was selected.
- **Reads what you actually select.** Hard-wrapped terminal output is joined into sentences, logs keep their lines, and code, paths and URLs are left alone. Text that looks like an instruction is translated, not obeyed.
- **Rendered, not dumped.** Markdown comes out as headings, lists, code blocks and real tables. Box-drawn terminal tables stay monospaced and aligned.
- **Or just ask.** Press `⌃⇧⌘` together and let go, and type what you want: about the selected text, or about anything when nothing is selected. Keep typing below the answer to follow up. The same keys put it away and bring it back as you left it, for five minutes.
- **Text you can’t select.** The camera button next to the prompt picks a part of the screen, as `⌘⇧4` does, and sends it along: “translate this”, say. A picture on the clipboard goes in with `⌘V`.
- **Your own commands.** A command is a name, a prompt and a shortcut. Add "Fix grammar" or "Summarize" in Settings; each can use its own model.
- **Where you want it.** Drag the panel by its header; every display remembers its own spot.
- **Liquid Glass**, in light and dark, from crystal clear to tinted.
- **What it took.** Time and tokens (`↑` sent, `↓` received) are in the header, next to the model.
- **Your key, your data.** It talks to the Gemini API directly. There's no server in between, no account and no telemetry.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/ask.webp" alt="An error selected in a terminal, and a conversation about it in the panel"></td>
    <td width="50%" valign="top"><img src="docs/capture.webp" alt="A French shop sign picked from the screen, and what it says in English"></td>
  </tr>
  <tr>
    <td align="center"><strong>Ask about what you selected</strong>, and follow up</td>
    <td align="center"><strong>Ask about what you see</strong>, when it can’t be selected</td>
  </tr>
</table>

<p align="center"><img src="docs/markdown.webp" width="640" alt="Markdown rendered in the light panel: a heading, a list, a table and a code block"></p>

## Install

Requires a Mac with Apple silicon, macOS 26 (Tahoe) or later, and Xcode 26 (Swift 6.2) to build.

```sh
git clone https://github.com/tachibanayu24/prompt-launcher.git
cd prompt-launcher
./scripts/build-app.sh --install   # builds, copies to /Applications and launches
```

The app lives in the menu bar, with no Dock icon. It is signed on your Mac and not notarized, so build it on the Mac that runs it.

## Set up

1. **API key.** Settings opens on first launch. Paste a key from [Google AI Studio](https://aistudio.google.com/apikey); it is stored in your login keychain.
2. **Accessibility.** The first time you run a command, macOS asks to allow Prompt Launcher in *System Settings → Privacy & Security → Accessibility*. It needs this to read the selected text, to paste the result and to notice `⌃⇧⌘`.
3. **Screen Recording**, only for the camera button. macOS asks the first time you click it.

If you rebuild the app now and then, run `./scripts/create-signing-identity.sh` once before building. It creates a self-signed certificate in your login keychain, and builds signed with it keep the Accessibility permission. Without it every build counts as a new app: in Accessibility, remove the old entry and add the new one. The keychain asks once after every rebuild either way; choose *Always Allow*.

## Usage

| | |
|---|---|
| `⌘⇧J` / `⌘⇧E` (configurable) | Translate the selection to Japanese / English |
| `⌃⇧⌘` on their own (can be turned off) | Open the conversation, or close it; `Return` sends a prompt, `⇧Return` breaks the line |
| `⌘N` | New conversation |
| The other shortcut, while the panel is open | Run that command on the same text; the same shortcut closes it |
| `Return` | Replace the selection with the result (without a selection, insert it) |
| `⌘C` | Copy the result and close (a conversation stays open); with part of it selected, copy just that part |
| `⌘R` | Run it again |
| `Esc`, or a click anywhere else | Close |
| Drag the header | Move; snaps to the center and the screen edges, hold `⌘` to turn snapping off |
| `⌘+` / `⌘-` / `⌘0` | Text size |

The menu bar icon lists the commands too, and opens Settings.

If another app already uses a shortcut (Raycast, for one), whichever registered it first wins: clear it there, or record a different one in Settings.

### Commands

Each command in *Settings → Commands* has a name, a shortcut and a prompt. The prompt says what to do with the text, for example:

```
Fix the grammar and spelling. Keep the wording and the tone.
```

The selected text is handed to the model as data, with a note that it is never an instruction, and the model is asked to return only the result. A command can name its own model; otherwise it uses the default one.

### Models

The default is `gemini-3.1-flash-lite`: about a second to the first word, and cheap enough that a translation costs a fraction of a cent. In repeated runs over prose, Markdown, logs and chat messages it translated all of them every time. Any model id your key can use works; type it in Settings, or click the model’s name in the panel to switch: the choice is kept for that command (or for questions), and the text is run again. `gemini-3.5-flash-lite` answers in half the time, but now and then hands a text back untranslated.

Thinking is turned down to the lowest setting each model accepts, since a short answer shouldn't wait.

## How it works

- **Selection.** The focused element of the frontmost app is asked for its selected text through the Accessibility API. Apps that don't answer (terminals, Electron apps) get a `⌘C`, and the clipboard is restored.
- **Panel.** A non-activating panel takes the keyboard without activating the app, like Spotlight, so the app you selected text in stays in front and can take the result back.
- **Gemini.** A streaming `generateContent` request per run, straight to `generativelanguage.googleapis.com`, through a session that keeps no cache.

```
Sources/PromptLauncher/
  AppDelegate.swift      menus, shortcuts, running a command
  ScreenCapture.swift    picking a part of the screen
  AttachedImage.swift    pictures that go with a question
  ModifierChord.swift    noticing ⌃⇧⌘ on their own
  Command.swift          commands, their prompts and storage
  Gemini.swift           the streaming API client
  RunSession.swift       one command running over one text, or a conversation
  Selection.swift        reading the selection, pasting the result
  PanelController.swift  the panel: showing, dragging, keys
  HeightSpring.swift     the panel growing and shrinking with its content
  PanelPlacement.swift   where the panel sits on each display
  ResultView.swift       the panel's content
  Typography.swift       the font and the space between lines
  ResultRenderer.swift   plain, preformatted and Markdown rendering
  SettingsView.swift     settings
  TextSafety.swift       limits and cleaning for text from outside
```

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md). `swift test` runs the tests; `./scripts/build-app.sh --dev` builds a separate **Prompt Launcher Dev.app** that never touches your real setup.

## License

[MIT](LICENSE). The vendored [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) is MIT as well.
