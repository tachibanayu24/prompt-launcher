# Security

Please report vulnerabilities privately through [GitHub's security advisories](https://github.com/tachibanayu24/prompt-launcher/security/advisories/new), not in public issues.

## What the app handles

- **Your Gemini API key.** Stored in the login keychain and sent only to Google, in a request header. It is not written to preferences, logs or caches.
- **The text you select.** Sent to the Gemini API with the command's prompt, kept in memory while the panel is open and dropped when it closes. A conversation is kept, in memory only, for five minutes after that, so it can be gone on with. Requests go through a session with no cache, cookies or credential store, so neither the text nor the answer is written to disk. Selections over 20,000 characters are refused.
- **Your clipboard, briefly.** Apps that don't expose their selection are sent `⌘C`, and `Return` pastes with `⌘V`. What was on the clipboard before is put back, unless you copied something else in the meantime — then yours is kept. It is put back with the marks it had, such as a password manager's for a secret, and for this Mac only: macOS doesn't say whether it was before, so Universal Clipboard no longer offers it to your other devices until you copy it again. If `⌘C` yields something marked as a secret, it is not read or sent, and counts as nothing selected. The text the app places there is marked transient and local, which clipboard managers and Universal Clipboard are asked to respect.
- **The Accessibility permission.** Used to read the selected text of the frontmost app, to check that the keyboard is still where the text was selected, and to send those two keystrokes. While “Ask” is on it also covers a listen-only event tap that notices `⌃⇧⌘` pressed on their own: it looks at the modifiers and at whether anything else was pressed, never at which key, and keeps nothing.
- **The Screen Recording permission.** Asked for by the camera button only, and used only for the part of the screen you pick after clicking it. The picture passes through a private temporary folder, is deleted from it at once, and is sent to Google with your question.

The only network traffic is to `generativelanguage.googleapis.com`. Google's handling of what you send depends on your API plan; see the [Gemini API terms](https://ai.google.dev/gemini-api/terms).

## What the selected text can and cannot do

Selected text is untrusted: a web page or a log can contain text written to steer the model.

- It is fenced in a tag that changes every run and the model is told to treat it as data. That makes obeying it unlikely, not impossible: **read a result before you press `Return`**, as you would read anything you paste.
- The answer is stripped of control characters, bidirectional overrides and invisible characters before it is shown or pasted, so it cannot carry terminal escape sequences, text that reads differently from what it is, or text that isn't seen at all.
- What `Return` and `⌘C` hand over is the answer as written, Markdown included. An answer is rendered only if everything in it other than Markdown's punctuation can be seen: the app looks for the rendered text in the original, and shows the original when something is missing, such as a link definition, a link title or the address of an image. Two things are not in the rendered text itself: the address of a web link, which hovering shows, and the name of a well-known language on a code block.
- Only `http` and `https` links are clickable, and hovering shows where one goes. Nothing is fetched or opened on its own.
- `Return` pastes only into the app, and where the app says so the field, the text was selected in. If the keyboard has moved, the result is copied instead.
- An answer that Gemini cut short (length limit, safety filter) is reported as an error rather than offered for pasting.

## Known limits

- With nothing selected, some editors copy the whole line on `⌘C`; that line is then what is sent.
- An app that takes longer than about half a second to answer `⌘C` or `⌘V` can leave the clipboard holding the selection or the result.
- Builds are signed ad hoc, or with a self-signed certificate if you create one, with the hardened runtime. Whatever runs as you could sign with that certificate too, and pass for the app where Accessibility is concerned. Anything running as you can still read your keychain after you approve it, as with any app.
- The model reports a setting it doesn't support with an error; the app then retries with another setting, so the first run on a new model may send the text more than once.
