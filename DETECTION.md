# How RippleType detects where to type

RippleType 1.4

**In WeChat, click the message box, check for a blinking line, then press your dictation shortcut.** If the preview says **Window focus**, keep that conversation open. RippleType can verify the window, but a keyboard shortcut could switch chats inside it without RippleType noticing.

## The three layers

When you start dictation with the global shortcut, RippleType looks for a destination for **Continuous typing** or **Paste on stop**. It prefers a specific field. When an app hides its editor, either a recent I-beam click or a compatibility setting can let RippleType use the window instead.

| Layer | What RippleType checks | What it can verify |
| --- | --- | --- |
| 1. Focused field | Does macOS report an editor or an insertion point? | The specific field |
| 2. I-beam click | Did you click with the text pointer in this window within 15 seconds? | The app and window |
| 3. App compatibility | Have you allowed this app to use window focus without an I-beam click? | The app and window |

### 1. Focused field and insertion caret

The **caret** is the blinking line where the next character will appear. RippleType asks macOS Accessibility about the focused control. It recognizes standard text fields, text areas, search boxes and combo boxes.

Custom editors can also qualify by reporting that text is editable, that the selection can be replaced, or that the control has a writable value and a text range. For some controls, RippleType can infer a caret from an insertion line number and a zero-length selection. It uses this information without taking screenshots or reading the field’s contents.

### 2. I-beam click

The **I-beam** is the mouse pointer shaped like a capital I. It can appear over selectable, read-only text too, so hovering alone never qualifies.

With **Settings → Compatibility → Detect clicks with the I-beam pointer** enabled, click once without holding modifier keys. RippleType checks the control under the pointer and remembers the app process, window and click time in memory. It discards the coordinates.

Press your shortcut within **15 seconds** in the same window. Another click in an external app replaces or clears the hint. Switching away clears it. Once dictation starts, you can move the pointer and dictate past the 15-second mark.

### 3. App compatibility

WeChat can display a blinking caret while reporting only its window to Accessibility. RippleType includes WeChat by default under **Settings → Compatibility → Allow window focus even without an I-beam**. Use **Add app…** for another trusted app or **Remove** to withdraw that exception. I-beam detection is a separate setting.

Both window-based layers require the active app’s focused window to be its standard, non-modal main window. A known button or other non-text control blocks this fallback. RippleType also rejects secure keyboard input and controls identified as protected, disabled or read-only. Avoid sensitive fields in apps that hide their controls.

## If focus changes

RippleType rechecks the original destination before each batch of text or automatic paste. When using window focus, an external click or switching away interrupts delivery, even if you return to the same window.

| Mode | No destination at startup | Delivery interrupted |
| --- | --- | --- |
| **Continuous typing** | RippleType shows an error. Click the intended field and start again. | Transcription continues. Click the original field, then **Resume** on the preview or click the orange waveform to insert queued words. |
| **Paste on stop** | Recording starts. The finished transcript goes to the clipboard. | If window focus is interrupted, the preview changes to **Copy on stop**. Press **⌘V** in the intended field when ready. |
| **Window only** | No external field is needed. | The transcript stays in RippleType. |

If you stop while typing is paused, the full transcript remains in RippleType. Automatic typing and pasting require Accessibility permission. Clipboard copying works without it.

## Implementation

- [Integration.swift](Sources/Integration.swift) handles field checks, I-beam clicks and window identity. Alfred’s floating search panel has a separate check because another app can remain frontmost.
- [Studio.swift](Sources/Studio.swift) manages recording, queued text, Resume and clipboard delivery.
- [Settings.swift](Sources/Settings.swift) contains the compatibility controls.
