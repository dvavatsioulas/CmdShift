<div align="center">

<img src="Resources/icon.png" width="128" alt="CmdShift app icon">

# CmdShift

**Switch keyboard language on your Mac with ⌘ Cmd + ⇧ Shift, just like Alt + Shift on Windows.**

A tiny, native menu bar app for macOS. One Swift file. Zero idle CPU.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20·%20latest%20macOS-blue)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native-black)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
![Download](https://img.shields.io/badge/download-105%20KB-brightgreen)
![License](https://img.shields.io/badge/license-GPL--3.0-lightgrey)

[**⬇ Download CmdShift**](../../releases/latest)

</div>

---

## Coming from Windows?

On Windows you change language with **Alt + Shift**. macOS wants **Ctrl + Space**, and it won't let you set a shortcut made only of modifier keys.

CmdShift fixes that. Press and release your combo, and the language changes. Your muscle memory just works.

Pick the shortcut you like:

| ⇧ + ⌘ Command | ⇧ + ⌥ Option | ⇧ + ⌃ Control | ⇧ + Fn |
|:-:|:-:|:-:|:-:|

## Why CmdShift

- 🪶 **Featherweight.** ~10 MB of memory, **0% CPU** and **zero wake-ups** while idle. It sleeps until you press a modifier key.
- 📦 **Tiny.** 105 KB download, about 300 KB installed.
- 🧑‍💻 **About 550 lines of Swift 6 in one file.** Easy to read, easy to audit, nothing hidden.
- ⚡ **Native everywhere.** Universal binary, runs natively on Apple Silicon (M1, M2, M3, M4 and newer) and Intel.
- 🍏 **Up to date.** Built for the latest macOS, works on macOS 14 Sonoma and newer.
- 🌍 **All your languages.** Cycles through every input source you have enabled (English, Greek, Ukrainian, Hebrew, Arabic, Chinese and more), not just the last two.
- 🎯 **No accidental switches.** Only fires when you press and release the combo on its own. ⌘⇧T, ⌘⇧F and other shortcuts never change your language.
- 🔠 **Keeps Caps Lock on.** macOS normally turns Caps Lock off when you switch language. CmdShift turns it back on within ~2 ms. Prefer the macOS behaviour? Untick **Keep Caps Lock On** in the menu.
- 🚀 **Open at Login** with one click. You can also hide the menu bar icon.
- 🔒 **Private.** No analytics, no accounts. It only watches modifier keys, and its only network request is the daily update check.

## Install

### Option 1: one command (recommended)

Paste this in **Terminal**:

```bash
curl -fsSL https://raw.githubusercontent.com/dvavatsioulas/CmdShift/main/Scripts/install.sh | sh
```

It downloads the latest release, checks its signature, puts CmdShift in **Applications** and opens it.

### Option 2: download it yourself

1. [Download the latest release](../../releases/latest), unzip it and drag **CmdShift** to **Applications**.
2. Open CmdShift. macOS says it **could not verify** the app. Click **Done**.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

> **Why the warning?** CmdShift is free and open source, and is not sold through Apple's paid developer program, so macOS asks you to confirm apps downloaded with a browser. Prefer Terminal? `xattr -cr /Applications/CmdShift.app` does the same as step 3.

### Then

1. Allow **Input Monitoring** when macOS asks (System Settings › Privacy & Security).
2. Press **⌘ + ⇧** to switch language. Done.

## FAQ

#### How do I change keyboard language on Mac with Cmd + Shift or Alt + Shift?

Install CmdShift, click **⌘⇧** in the menu bar and pick your shortcut.

#### Does it work with three or more languages?

Yes. Each press moves to the next language, through all of them.

#### Will ⌘⇧T or other shortcuts change my language by mistake?

No. CmdShift only reacts when you press and release the combo on its own.

#### I hid the menu bar icon. How do I get it back?

Open CmdShift again from Spotlight or Applications.

#### How do updates work?

CmdShift checks for a new version once a day. When there is one, it asks you first, then installs it and restarts. You can also choose **Check for Updates…** from the menu.

#### What is the difference between “Direct” and “Via macOS Shortcut”?

- **Direct** (default) switches the language itself. It needs no extra permission.
- **Via macOS Shortcut** presses the macOS “Select next source in Input menu” shortcut for you, so you also get the macOS language pop-up. It needs the Accessibility permission.

## Build from source

Needs only the Xcode Command Line Tools (`xcode-select --install`):

```bash
Scripts/build.sh
```

The app is written to `build/CmdShift.app`.

---

<sub>Made by **Dimitris Vavatsioulas** · GPL-3.0 · Keywords: change keyboard language Mac, switch input source shortcut macOS, Alt Shift language switch Mac, Cmd Shift change language, Windows-style language switcher for macOS.</sub>
