# Security

Please report vulnerabilities privately through [GitHub's security advisories](https://github.com/tachibanayu24/prompt-launcher/security/advisories/new), not in public issues.

## What the app handles

- Your Gemini API key, stored in the login keychain and sent only to Google, in a request header.
- The text you select when you run a command. It is sent to the Gemini API with the command's prompt and kept in memory until the panel closes; nothing is written to disk.
- Your clipboard, briefly: apps that don't expose their selection are sent `⌘C`, and `Return` pastes with `⌘V`. What was on the clipboard before is put back.
- The Accessibility permission, used only to read the selected text of the frontmost app and to send those two keystrokes.

The only network traffic is to `generativelanguage.googleapis.com`. Google's handling of what you send depends on your API plan; see the [Gemini API terms](https://ai.google.dev/gemini-api/terms).
