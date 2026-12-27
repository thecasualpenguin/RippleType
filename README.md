# RippleType

Local English and Chinese dictation for this Apple silicon Mac. The installed app lives in `/Applications/my_applications/RippleType.app`.

## Start

1. Choose **English**, **中文**, or **Auto**, then pick a local model. Chinese and Auto require multilingual weights. Choose **简体** or **繁體** for script conversion, or **Original** to preserve the model output.
2. Click **Start in window**. Allow Microphone access on first use. The level meter follows the default macOS audio input. Change it in System Settings → Sound → Input before starting.
3. Speak normally. Highlighted words are a draft. Updates are requested about every 0.8 seconds during speech. Inference time varies. Pauses and longer stretches of speech finalize phrases while recording continues.
4. Stop with the button or the shortcut shown at the bottom. Each start creates a fresh transcript. RippleType loads the selected speech model in the background and keeps it ready between sessions. The first session may take longer if you start while the model is loading.

The waveform menu bar icon reopens the window. Use the gear or **Command + comma** to open Settings. In **Dictation**, choose **Change** and press the desired shortcut. Esc cancels. Reset restores Control + Option + Space. Choose a language and model between sessions. Each language remembers its last model.

**Settings → Dictation → Hide Dock icon when windows are closed or minimized** keeps the waveform available after you close or minimize the last window. While the main window or Settings is visible, RippleType appears in the Dock so it can own the app menu. If macOS hides your menu bar, move the pointer to the top edge to reveal it. This setting persists across launches. Double-click RippleType in Applications or use **Show RippleType** in the waveform menu to reopen the window.

**Command + W** closes the focused window and keeps the menu bar app running. **Command + M** minimizes the window. **Command + Q** quits RippleType.

## Updates

To update the installed copy on this Mac from source, save your transcript, quit RippleType and double-click **Install RippleType.command**. It builds with the local signing identity, backs up the existing app in `dist`, and swaps in the verified build at `/Applications/my_applications/RippleType.app`. It then reopens the app and checks that RippleType owns the menu bar. Installing locally is independent of GitHub publication.

Starting with 1.5, RippleType checks [GitHub Releases](https://github.com/thecasualpenguin/RippleType/releases) at launch and every 24 hours while running. The waveform menu and the RippleType app menu both offer **Check for Updates…**. Turn off scheduled checks in **Settings → Dictation**.

Starting with 1.5.4, click **Update** in the main window or **Update to RippleType…** in the app or waveform menu. Save any unsaved transcript, then choose **Update and Restart**. **Later** hides that version for 24 hours. A manual check shows it again. Earlier versions open the GitHub page and require one manual upgrade.

RippleType pauses new dictation while updating. It checks the ZIP against GitHub’s SHA-256 digest and verifies the app identifier, version and code signature before replacing the app. The app must be named `RippleType.app` in a writable folder. If macOS refuses to launch the new copy, the helper attempts to restore the previous one. A backup is kept in `~/Library/Application Support/RippleType/Backups/RippleType-previous.zip`. The checksum comes from the same GitHub repository as the download. Ad hoc signing does not authenticate a developer identity.

Automatic checks request release metadata. The ZIP downloads only after confirmation. No recordings, transcripts, model names or file paths are sent. For a private repository, install the GitHub CLI and run `gh auth login` with read access. RippleType uses Homebrew’s `gh` from `/opt/homebrew/bin` or `/usr/local/bin`. Offline checks stay quiet. A manual check reports connection errors.

## Floating preview

Start dictation with the global shortcut to display the preview. In **Settings → Dictation**, turn off **Compact waveform without captions** and set **Preview lines** from 1 to 10. The default is two lines. Older words scroll out as new words arrive, including across phrase boundaries.

Drag the waveform or caption text to position it. RippleType saves the placement when you release the mouse. Both preview styles share that position. The preview stays within the visible display area when you resize it or disconnect a screen. Use **Reset position** between sessions to restore the bottom-center placement. A click on the compact waveform still stops or resumes dictation.

## Dictate into another app

In **Settings → Dictation**, choose an output mode. External typing and pasting require System Settings → Privacy & Security → Accessibility access. Click an editable text field, then press your shortcut to start and again to stop. Try a blank TextEdit document first. Keep that field focused until the floating panel closes. The window's start button always transcribes in RippleType.

- **Window only** keeps text in RippleType.
- **Continuous typing** sends stable words as you speak. Allow a few seconds for matching predictions. If typing pauses, click the original field again and click **Resume** on the floating panel or click the orange waveform. Recognition continues and unsent words queue up. Revised words can differ between the app and the saved transcript. RippleType also checks for Alfred 5’s floating search panel.
- **Paste on stop** puts the completed transcript on the clipboard even when no text field is focused or Accessibility is off. With the shortcut and a detected field, it also attempts one paste if the field still has focus. Press Command + V later to paste manually.
- **Compact waveform without captions** replaces the floating captions with a live audio meter. Click the waveform to stop. Combine it with **Paste on stop** to avoid displaying words in the target app during dictation.

RippleType checks Accessibility silently. **Settings → Dictation** shows the status. To grant access, use **Reveal this copy in Finder**, open **Accessibility**, and add the installed copy using the plus button. Return to RippleType and click **Check**.

The selected app may replace highlighted text. Some editors ignore synthetic events or expose no compatible text field. Avoid password fields and sensitive destinations.

### WeChat and other custom editors

See [How RippleType detects where to type](DETECTION.md) for the three detection layers and what to do when typing pauses.

Click the message box in the intended chat, check for a blinking insertion point and press your shortcut. RippleType first checks for a focused text field, including custom editors that report a writable selection or an insertion point with a collapsed text range.

**Settings → Compatibility → Detect clicks with the I-beam pointer** is on by default. When external delivery and Accessibility are enabled, RippleType checks the pointer on a click and uses macOS Accessibility to identify the clicked window. If the app hides the editor, click once with the I-beam and press your shortcut within 15 seconds. Moving the pointer alone does not qualify. The hint contains the app process, window reference and time. RippleType saves no click locations, screen images or text from other apps.

When WeChat hides its editor, RippleType also allows its active main window without a pointer hint. **Settings → Compatibility** lets you remove WeChat or use **Add app…** for another trusted app with the same problem. To require a recognized field everywhere, turn off I-beam detection and remove the apps in the list.

**Window focus** means RippleType can verify the window but cannot identify the chat or insertion point inside it. Keep the same conversation open. Keyboard navigation within the window can move the cursor without warning. RippleType never presses Return to send a message.

Clicking outside the floating preview or switching away from the app interrupts window-based delivery. During continuous typing, click the original message box and choose **Resume** on the preview to insert queued words. With **Paste on stop**, an interruption changes delivery to **Copy on stop**. Press **Command + V** in the intended chat when ready.

## Saving

The **History** sidebar lists RippleType TXT files in the selected save folder, newest first. Select a timestamped preview for the full transcript, then choose **Current session** to return. The sidebar button hides or shows history. Use the refresh button if files changed in Finder. History reads the original files, so moving them out of the folder removes them from this list.

Each session gets a new timestamped UTF-8 TXT file under `~/Documents/RippleType` by default. **Settings → Saving → Choose** changes the destination. The switches for transcripts and audio are independent. Audio is off by default. Enabling it saves mono 16 kHz WAV files including pauses. **Show in Finder** locates the last session’s files. Clearing the window leaves them intact.

With transcript saving disabled, use **Save As** or **Command + S** before starting again, clearing the window or quitting. Existing recordings from version 1.0 cannot be recovered from disk.

## Model files

RippleType reads its own GGML Whisper models in `~/Library/Application Support/RippleType/Models`. **Settings → Models** lists selections and file locations. Use **••• → Add custom model…** for a trusted whisper.cpp `.bin` file elsewhere. Keep that file in place. **Remove from list** forgets a manually added path without deleting its file. Refresh after moving models.

English defaults to Small English. Chinese and Auto default to Large v3 Turbo. Small Multilingual offers a lighter option. Auto detects the spoken language on each decode and can change its guess for short or mixed-language speech. The app does not load PyTorch `.pt`, Core ML, or arbitrary LLM files.

Audio is processed locally by a bundled whisper.cpp helper using Metal. Synced folders, clipboard services and other applications can have their own syncing policies.

## Build and verify

Run from this directory with Xcode tools, Git, and CMake installed.

- Builds use the checked-in `RippleType.icns`. After changing the artwork, regenerate it with `swift Icon.swift && iconutil -c icns .build/RippleType.iconset -o RippleType.icns` on a Mac with access to the icon services.
- `bash build.sh` builds and signs `.build/RippleType.app` locally. The first build downloads pinned whisper.cpp v1.8.2 to `~/Library/Caches/RippleType`. Set `RIPPLETYPE_CACHE` to use another cache folder. Set `SIGN_IDENTITY` or put the signing identity identifier in the cache’s `signing-identity` file. With neither configured the build uses an ad hoc signature.
- `bash test.sh` checks the audio converter, silence, long continuous input, finalization, stable text handling, window activation policy, and update behavior using simulated GitHub responses.
- `bash test.sh --settings` covers shortcut registration, model migration, saved files, resume, and paste-on-stop with a simulated text field.
- `bash test.sh --typing` tests a standard editor, a custom editor and a simulated I-beam click with real Accessibility hit-testing. It sends an English and Chinese sample only after checking the disposable editor's process. The test process needs Accessibility access.
- `bash test.sh --wechat` checks focus with WeChat’s main chat window open. With RippleType running it switches apps and checks interruption and resume. It does not type into WeChat. The test process needs Accessibility access.
- `bash test.sh --speech` additionally uses ffmpeg, Samantha and Tingting voices, and the three local GGML files to exercise the actual engine, automatic language detection, custom model selection, and real-time replay. Synthetic samples go to `.build`.
- `.build/checks --startup` after speech tests checks a rapid start and stop against the installed helper.
- `Tests/Preview.swift` renders sample windows when compiled with the sources and `-D PREVIEW`.

These tests do not activate the microphone. Only the optional `--typing` test posts keystrokes, exclusively to its own disposable editor.

## Automatic releases

Push to `main` to run [Release RippleType](.github/workflows/release.yml). GitHub Actions tests the project, builds on Apple silicon, and publishes the ZIP as a stable release. The workflow checks that the app can find the uploaded asset in the release feed. No local publishing command is required. If several pushes arrive during a build, the latest commit takes priority.

The workflow increments the highest stable Git tag’s patch version, using the version in Info.plist as a minimum. It updates the build copy only. A retry of an already tagged commit reuses its version. The workflow needs GitHub Actions enabled and write access to repository contents.

GitHub-hosted builds use ad hoc signing without notarization. They do not carry your Mac’s signing identity and macOS may block a downloaded copy or require new permissions. The local installer uses your configured identity and the version in the source checkout. Once a release is published, choose **Check for Updates…** to test it immediately.
