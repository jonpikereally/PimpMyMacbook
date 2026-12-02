# PimpMyMacbook error codes

Every error PimpMyMacbook shows has a code like `PM-201`. Find your code below to see
what happened and what to try.

**Getting help from an AI assistant:** click **Copy Error Details** in the alert, then paste it into your assistant
together with a link to this page (or its plain-text version:
https://raw.githubusercontent.com/jonpikereally/PimpMyMacbook/main/ERRORS.md). The
details include the code, what went wrong, and your PimpMyMacbook and macOS versions.

Where errors show up:

- **Alerts** show the code, plus **Copy Error Details** and **Open Error List**
  buttons. Hovering over the error text points you here.
- **Safe mode** shows at the top of the menu, with **Resume Modules**. Hold ⌥ while opening PimpMyMacbook to start in safe mode yourself.
- **Background problems** appear as a **⚠️ Problem PM-xxx** row in the menu.
- **The installers** (install.sh, Install PimpMyMacbook.command) print their code in
  the Terminal window.
- Every error is also logged to `~/Library/Application Support/PimpMyMacbook/errors.log`.

## Updates (1xx)

| Code | What happened | What to try |
|---|---|---|
| PM-101 | No update source is set. | Set one with **Update Source…** in the menu, or leave it empty to use the built-in source. |
| PM-102 | The update source isn't a web link or a file path. | Fix it with **Update Source…**, or empty it to use the built-in source. |
| PM-103 | Couldn't reach the update source. | Check your internet connection and try again. |
| PM-104 | The update server returned an error. | Try again in a few minutes. If it keeps happening, download the latest version from GitHub. |
| PM-105 | The update information is damaged or in the wrong format. | The published update is broken. Download the latest version from GitHub instead. |
| PM-106 | Couldn't download the update. | Try again in a few minutes, or download the latest version from GitHub. |
| PM-107 | Couldn't unpack the downloaded update. | Download the latest version from GitHub instead. |
| PM-108 | The downloaded update doesn't contain PimpMyMacbook. | Download the latest version from GitHub instead. |
| PM-109 | The downloaded update is a different app. | Download the latest version from GitHub instead. |
| PM-110 | The downloaded update is damaged. | Download the latest version from GitHub instead. |
| PM-111 | Couldn't start installing the update. | Make sure PimpMyMacbook is in ~/Applications and that the folder isn't locked, then try again. |
| PM-112 | Installing the update failed, so the previous version was kept. | Make sure PimpMyMacbook is in ~/Applications and that the folder isn't locked, then try again. |
| PM-113 | The download was an older version than the update announced, so nothing was installed. | GitHub was still serving a cached copy. Wait five minutes and choose Check for Updates again. |

## Charger module (2xx)

| Code | What happened | What to try |
|---|---|---|
| PM-201 | This Mac doesn't report any power information (no battery or charger controller was found). | The Charger module needs a MacBook (Apple silicon). Desktop Macs have no battery or charger ports to report. |
| PM-202 | This Mac doesn't report per-port charger information, so only the charger in use can be shown. | Per-port details come from Apple silicon MacBooks. On this Mac the Charger module can still show the charger in use and the live power draw. |

## Modules and safe mode (3xx)

| Code | What happened | What to try |
|---|---|---|
| PM-301 | A module made PimpMyMacbook quit while it was starting, so that module was turned off. | Turn the module back on from its submenu to try again. If it happens again, leave it off and copy these details so the module can be fixed. |
| PM-302 | PimpMyMacbook quit unexpectedly twice in a row just after opening, so it started in safe mode with every module paused. | Choose **Resume Modules** to start them again. If PimpMyMacbook keeps quitting, turn modules off one at a time to find the cause and copy these details. |

## Login item (4xx)

| Code | What happened | What to try |
|---|---|---|
| PM-401 | Couldn't change Open at Login. | Add PimpMyMacbook yourself in **System Settings → General → Login Items**. |

## Installers (6xx)

| Code | What happened | What to try |
|---|---|---|
| PM-601 | The installer couldn't copy PimpMyMacbook into ~/Applications. | Check that ~/Applications exists and isn't locked, then run the installer again. |
| PM-602 | The installer couldn't sign PimpMyMacbook for this Mac. | Install Apple's Command Line Tools (`xcode-select --install`) and run the installer again. |
| PM-603 | PimpMyMacbook was installed but couldn't be opened. | Open PimpMyMacbook from ~/Applications yourself. |

## Anything else (9xx)

| Code | What happened | What to try |
|---|---|---|
| PM-999 | Something unexpected went wrong. | Try again. If it keeps happening, copy the details and ask for help. |
