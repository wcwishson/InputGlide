# InputGlide for macOS

**Formerly Mac Input Tweak.** Switch languages per window and make Caps Lock respond to a quick tap.

Write in English in one window and use Pinyin in another, even in the same app. Turn on **window-specific input memory** and InputGlide restores your last input source when you switch back.

If quick taps on Caps Lock get ignored, turn on **instant Caps Lock**. You can use either feature on its own.

**[Download InputGlide 2.1.1](https://github.com/wcwishson/InputGlide/releases/download/v2.1.1/InputGlide-2.1.1.zip)** · [Latest release](https://github.com/wcwishson/InputGlide/releases/latest) · Free

Works on Intel and Apple silicon Macs running macOS 13 or later. Check the [permissions](#permissions) before first use.

## Install or update

1. Download `InputGlide-2.1.1.zip` above and double-click it to unzip. The GitHub **Source code** archives do not contain the app.
2. If Mac Input Tweak or InputGlide is running, right-click its menu bar icon and choose **Quit**.
3. Drag `InputGlide.app` to **Applications**, replacing the older copy if prompted.
4. Open **InputGlide** from **Applications**. Check the permissions below and confirm your startup settings.

Upgrading from Mac Input Tweak? InputGlide uses the same settings. The new name means Finder may keep both apps. Once you’ve checked that InputGlide works, you can move the old Mac Input Tweak app to the Trash. Keep only one running at a time.

This build uses an Apple Development signature and is not notarized by Apple. If macOS blocks the first launch, review [Apple's guide to safely opening apps](https://support.apple.com/en-us/102445) before deciding whether to proceed.

### Permissions

Use the buttons in the app to open **System Settings > Privacy & Security**. Enable **InputGlide** under:

- **Accessibility** for input switching shortcuts, window memory, and instant Caps Lock.
- **Input Monitoring** if you use instant Caps Lock.

If macOS asks you to quit and reopen the app, do so before trying the shortcuts.

## Switching languages

Use the shortcuts you already have under **System Settings > Keyboard > Keyboard Shortcuts > Input Sources**. The app follows the enabled key combinations for the previous and next input sources. It does not change your settings.

Shortcut handling is automatic while InputGlide runs, even with both optional features off. To return to standard macOS behavior, right-click the menu bar icon and choose **Quit**.

### Remember a language for each window

Turn on **Enable window-specific input memory**. For example:

1. Open two separate windows in the same app.
2. Select English in the first window and Pinyin in the second.
3. Switch back to the first window. English should return. If you change that window to another input source, the app remembers your new choice.

Memory lasts while the app and the windows stay open. It depends on how each app reports its windows to macOS. Tabs may share one setting, and apps that report focus changes late may take longer to switch.

### Type in all caps

Turn on **Enable instant Caps Lock**. Tap Caps Lock once to type uppercase English letters, including when you started in Apple Simplified or Traditional Pinyin. Tap again to resume normal typing. Window memory pauses while Caps mode is on.

The menu bar icon shows Caps mode. Some external keyboards may not update their Caps Lock light consistently.

## Startup and menu bar

| Setting | What happens at login |
| --- | --- |
| Both startup options off | Open the app manually when you need it. |
| **Start with macOS** | The control window, Dock icon, and menu bar icon appear. |
| **Start minimized** | Only the menu bar icon appears. This also enables **Start with macOS**. |

Close the window to hide it and the Dock icon without quitting. Click the menu bar icon to reopen the controls. Right-click it to toggle instant Caps Lock, toggle window memory, or quit.

## Build from source

Open `InputGlide.xcodeproj` in Xcode, select the `InputGlide` scheme, and choose your signing team under **Signing & Capabilities**. Choose **Product > Build** or **Product > Run**.

The Xcode project is included. If you change `project.yml`, run `xcodegen generate` to regenerate it.
