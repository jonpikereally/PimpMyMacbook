# PimpMyMacbook

One menu bar app for small quality-of-life tools on Apple silicon MacBooks. Each tool is a **module** that you can turn on or off. Each module can also have its own menu bar item, which you can show or hide.

**Stability comes first.** Modules run in user space and only read information. They use no kernel or system extensions, no admin helpers, no keyboard or mouse hooks, no Accessibility or other privacy permissions, and they never change system settings by themselves. The one exception to "only read" is AI Usage, which runs the Codex client you installed to ask it for your limits: never more than one at a time, and always closed within 17 seconds. The worst a broken module can do is quit PimpMyMacbook itself. A crash guard then keeps it from becoming a nuisance (see below).

## Modules

| Module | What it does |
|---|---|
| **Charger** | Every charger plugged in, by port: which one is in use, which are on standby, the most each can give, who made it, and every voltage step it offers (the one in use is ticked). Also the live watts, volts and amps, what the Mac is using, and what the battery is doing. Its menu bar item shows the live watts. |
| **AI Usage** | Claude, Codex and Google Antigravity plan limits side by side, with when each resets. Its menu bar item shows Week and Session bars for whichever service or services you tick (with a short service prefix when more than one is shown): fill is how much is used (green, orange from 50%, red from 80%), and the white line is how far through the window you are. For Antigravity the bars are Gemini's weekly and 5-hour limits; turn on **Antigravity: Include Claude** to add the Claude and GPT group's two bars (and menu rows). Claude comes from files already on your Mac, with no network and no credentials. Codex comes from the installed Codex client and its own sign-in, checked every 2 minutes. Antigravity comes from Antigravity's own server on this Mac, only while it's open. Each can be switched off. |

## Using it

- The **laptop icon** is PimpMyMacbook itself. Its menu lists the modules. Each module's submenu has:
  - **On**: starts or fully stops the module.
  - **Show in Menu Bar**: gives the module its own menu bar item.
  - The module's own settings, then its live information. Even with its menu bar item hidden, you can still see everything here.
- A module's own menu bar item also has **Hide from Menu Bar** and **Turn Off**.
- Hold ⌘ and drag the menu bar items to rearrange them. macOS remembers where you put them.

## Crash guard and safe mode

- If a module makes the app quit while that module is starting, the module is switched off on the next launch, and the menu shows `PM-301`.
- If the app quits unexpectedly within a minute of opening twice in a row, the next launch is in **safe mode**: every module is paused until you choose **Resume Modules** (`PM-302`). This stops a crash loop at login.
- Hold **⌥ Option** while opening PimpMyMacbook to start in safe mode yourself.

Error codes and what to try: [ERRORS.md](ERRORS.md).

## Build

```bash
./build.sh                                              # local build → PimpMyMacbook.app
./PimpMyMacbook.app/Contents/MacOS/PimpMyMacbook --dump  # print every module's menu as text
./install.sh                                            # install to ~/Applications and open (run in Terminal)
UPDATE_NOTES="…" ./release.sh                           # write updates/ for the in-app updater
```

To add a module, see [AGENTS.md](AGENTS.md).
