# CapsLockLED for Antigravity & Codex 💡

**Turn your MacBook's or Keychron's Caps Lock light into a status indicator for Antigravity (`agy`) and OpenAI Codex CLI (`codex`).**

While an agent works on your code, the Caps Lock key's light blinks. When it needs your input or finishes, it signals differently — so you can look away from the screen and still know what's happening at a glance!

| The Caps Lock light does this… | State | …when |
| --- | --- | --- |
| 🔵 **Slow blink** (`0.5s`) | `active` | The agent is working on your request |
| 🟠 **Fast blink** (`0.15s`) | `waiting` | The agent is waiting for you (a permission prompt, a question, or input) |
| 🟢 **Two quick flashes, then off** | `done` | The agent finished responding |

> Your actual Caps Lock software state stays off the whole time — only the *light* is used. The app never reads what you type.

---

## 🌟 Credits & Acknowledgements
This project is a modified and enhanced version of an incredible original idea:
* **Original Idea & Concept:** [@escutarian on X/Twitter](https://x.com/escutarian/status/2078041595882922361?s=46)
* **Original Source Code (Claude version):** [devkriter/capsOS-Agent-Tracker](https://github.com/devkriter/capsOS-Agent-Tracker)

**Enhancements in this version:**
This version was adapted by the repository owner with the help of **Antigravity AI**. Key modifications made by Antigravity AI include:
1. **Native Antigravity (`agy`) & Codex (`codex`) Lifecycle Hooks:** Installs native JSON hooks directly into `~/.gemini/config/hooks.json` and `~/.codex/hooks.json` (and cleans up legacy `~/.zshrc` shell wrappers automatically) for accurate, low-latency status tracking without slowing down your shell.
2. **Keychron & External Keyboard Support:** Enhanced IOKit HID matching with hot-plug callbacks, stale-handle retry, and wake-from-sleep LED resync for 3rd-party external keyboards (like Keychron K2 Max) via 2.4GHz wireless dongles or wired USB.
3. **`waiting` State & Stability Hardening:** Added a fast-blink `waiting` state (`0.15s` interval, orange menu bar indicator) for user prompts/permissions, smooth blink deduplication, a 15-minute stuck-LED watchdog, single-instance guard, App Nap prevention (`ProcessInfo.beginActivity`), and a **Test Blink** submenu.
4. **UI & Code Refactoring:** Rebranded menus, dialogs, and cleaned up the codebase for both Antigravity and Codex.

---

## 🚀 Install (the easy way)

1. **Build the app:** Run `./build.sh` in the terminal to compile `CapsLockLED.app`.
2. **Move to Applications:** Move `CapsLockLED.app` to your `/Applications` folder and open it.
3. **Grant permission:** The first time it runs, click the menu bar icon → **"Open Input Monitoring Settings…"**, turn **CapsLockLED** on in the list.
   * *Note: If macOS bugs out and still says no LED is found, use the minus (`-`) button to remove the app from Input Monitoring, then use the plus (`+`) button to add it back, and restart the app.*
4. **Connect to Antigravity & Codex:** Click the menu bar icon → **"Set Up Agent Hooks (Antigravity & Codex)"**. This writes native hooks to `~/.gemini/config/hooks.json` and `~/.codex/hooks.json` (and removes any legacy `~/.zshrc` `agy`/`tkm` wrappers).
5. **Run `agy` or `codex`** and watch the Caps Lock light react! In Codex CLI, run `/hooks` once if prompted to trust the new hooks. 🎉

---

## ⚙️ How it fits together (For Developers)

- `CapsLockLED.app` — a menu bar app (`LSUIElement`). Talks to the keyboard's HID LED element via IOKit (`IOHIDDeviceSetValue`) to toggle the Caps Lock light without changing the software Caps Lock state.
- `caps-signal` — a tiny CLI inside the bundle (`Contents/MacOS/caps-signal`). Usage: `caps-signal <active|waiting|done|idle> [--json]` (with aliases `active`/`working`/`run`, `waiting`/`wait`/`input`/`prompt`, `done`/`finish`/`finished`, `idle`/`off`). Pass `--json` to emit `{}` on stdout for strict JSON lifecycle hook parsers.
- `HookInstaller.swift` — The logic behind "Set Up Agent Hooks (Antigravity & Codex)" (`--setup-hooks` / `--remove-hooks`). It safely merges/removes entries in `~/.gemini/config/hooks.json` (Antigravity) and `~/.codex/hooks.json` (Codex) while preserving unrelated hooks, and automatically cleans legacy `~/.zshrc` wrappers.

---

## 🤝 Contributors
* **[Chakarin](https://github.com/BeamingM)** - Project Owner & Adapter
* **Antigravity CLI (AGY)** - AI Pair Programmer & Code Contributor
