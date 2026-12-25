# Contributing

Thanks for your interest! Issues and pull requests are welcome.

## Setup

- macOS 26 and Xcode 26 (Swift 6.2).
- `swift build` compiles, and `swift test` runs the tests against a scripted stand-in for the Gemini API.
- `./scripts/build-app.sh --dev` builds a separate **Prompt Launcher Dev.app** with its own bundle id, settings and API key. It registers no shortcuts and never takes the keyboard, so testing doesn't get in the way of your real setup.
- The dev app is driven with notifications instead of a selection. Start it with a key in the environment (read from the keychain here, so it stays out of your shell history), then run a command on any text:
  ```sh
  ./scripts/build-app.sh --dev
  PROMPT_LAUNCHER_API_KEY="$(security find-generic-password -s com.tachibanayu24.PromptLauncher -a gemini -w)" "build/Prompt Launcher Dev.app/Contents/MacOS/PromptLauncher" &
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("PromptLauncherDev.run", "translate-ja\nHello, world.", $(), true)'
  ```
  Any local process can post these, which is why only the dev build listens.

  `PromptLauncherDev.ask` (object: the selected text, or nothing) opens the panel to type a prompt, and `.submit` (object: the prompt) sends it. `.stop` ends the answer. `.summon` does what `⌃⇧⌘` does, selection and keyboard included; it needs the terminal the dev app was started from to be allowed in Accessibility.

  `PromptLauncherDev.fail` (object: `missingKey`, `noSelection`, `needsAccessibility` or a message), `.copy`, `.close` and `.settings` work the same way.

## Before opening a pull request

1. `swift build` finishes with no warnings from `Sources/`, and `swift test` passes. Changes to the API client, the prompts' framing, placement or rendering come with a test in `Tests/`.
2. Try the change by hand: in the dev app for anything in the panel, and in the installed app for reading the selection and pasting, which need the Accessibility permission.
3. If the panel's look changed, replace the images in `docs/`.
4. Keep the style of the surrounding code: small focused types, comments that explain *why*, and English UI text.

## Changes to `Vendor/`

The vendored KeyboardShortcuts carries a small patch (marked `Prompt Launcher patch`). Keep it minimal and describe it in the package's `Package.swift` header.
