<p align="center"><img src="docs/images/icon.png" width="128" alt="Vane app icon"></p>
<h1 align="center">Vane</h1>
<p align="center">See how hot your Mac is, and decide how fast its fan runs.<br>Free, open source, and native to macOS.</p>

![Vane's main window: air flowing past the CPU, GPU, SoC and battery, with history and modes below](docs/images/main-light.png)

Vane shows the air moving through your Mac. It flows around the chips on the logic board, through their heat sink fins and between the battery cells, and warms up as it passes the hot ones. Drag the intake on the left to set the speed, and watch the air widen and quicken as the fan catches up.

*Screenshots use sample readings.*

## What it does

### Pick a mode, or set a speed by hand

| Mode | What happens |
|---|---|
| **Auto** | macOS decides, exactly as it does without Vane |
| **Silent** | Stays slow until your Mac gets hot |
| **Boost** | Runs at full speed |
| **Custom** | Follows a curve you draw |
| **Cool down** | Full speed for 60 seconds, then back to what you had |

### Draw your own fan curve

Drag the four points to choose how hard the fan works at each temperature. The curve can follow the CPU, GPU, SoC or whichever is hottest, and it can never slow the fan down as your Mac heats up. Save up to six curves and switch between them from the menu bar.

![The fan curve, with four draggable points and a marker for the current temperature](docs/images/curve.png)

### See what's heating your Mac

**Busy apps** lists the apps working hardest right now. **Today** shows the last 24 hours of heat and fan speed. Point at any moment to see which app was busiest.

![The last 24 hours, with a gap where the Mac was asleep](docs/images/today.png)

### Let it work by itself

- **App modes:** use Boost while your video editor is open, then go back to your own mode when it closes.
- **Quiet hours:** stay in Silent at night.
- **Heat alerts:** get a notification when Vane hands the fan back to macOS because of heat.

Choosing a mode yourself always wins.

<img src="docs/images/automatic.png" width="480" alt="The Automatic page in Settings, with app modes and quiet hours">

### Check your fan

Vane can run the fan at three speeds and tell you if it doesn't reach them, which can mean it's blocked or worn.

### Watch it at rest

When the fan is off, the intake shuts and warm air rises from the hottest parts.

![Vane with the fan off](docs/images/off.png)

### Control it from the menu bar

<img src="docs/images/panel.png" width="350" alt="The menu bar panel with speed, airflow, modes and cool down">

### Make it yours

Choose what the menu bar shows, °C or °F, and when Vane hands the fan back to macOS.

<img src="docs/images/settings.png" width="480" alt="The Settings window">

### Light and dark

![Vane in dark appearance](docs/images/main-dark.png)

## Install

**You need** macOS 14 or later on a Mac with Apple silicon and a fan. On a Mac without a fan, such as a MacBook Air, Vane shows sample readings only.

1. Download the `.zip` from the [latest release](../../releases/latest) and open it.
2. Move **Vane** to your Applications folder.
3. Open it once. macOS will say it can't check the app, so follow the next section.

### Opening Vane the first time

Vane isn't notarized by Apple, so macOS blocks it until you approve it yourself:

1. Open Vane, then close the warning.
2. Go to **System Settings > Privacy & Security** and scroll down to the message about Vane.
3. Click **Open Anyway** and confirm.

On macOS 14 you can also Control-click Vane, choose **Open**, then **Open** again. You only do this once per version.

Only approve apps you trust. You can read all of Vane's code here, compare the download with its published SHA-256, or [build it yourself](docs/DEVELOPMENT.md).

### Why it asks for your password

macOS only lets an administrator change fan speed. The first time you change it, Vane asks for your password once and installs:

- `/Library/Application Support/Vane/vane-smc-helper`, a small tool that can only set a fan's speed or return it to automatic
- `/etc/sudoers.d/vane-smc-helper`, a rule that lets administrator accounts run that one tool without a password

macOS handles the password; Vane never sees it. Reading temperatures needs no password.

## Is it safe?

- Speeds always stay within the range your Mac's own hardware reports.
- At 92 °C, Vane hands the fan back to macOS if you're in Silent or Custom, including during quiet hours. This is on by default.
- If Vane loses your Mac's temperature readings, it hands the fan back to macOS.
- When you quit, Vane returns the fan to macOS. This is on by default too.
- Vane makes no network connections. The last 24 hours of readings, with the name of the busiest app, stay in a file on your Mac.

If Vane is force-quit or crashes, the fan stays at its last speed. Open Vane and choose **Auto**, or restart your Mac. A fan that runs slower than macOS wants lets your Mac get hotter, so use Vane at your own risk.

## Tested on

Vane has only been tested on an M5 MacBook Pro (`Mac17,2`) with macOS 27.3. Other Apple silicon Macs with fans may work, but sensor names differ between models. The code has some support for Intel Macs, but it's untested and the download doesn't include it. [Tell us how it works on your Mac](../../issues/new/choose).

## Uninstall

1. In Vane, open **Settings** and click **Remove** next to **Fan access is on**.
2. Quit Vane and move it to the Trash.
3. To delete the last 24 hours of readings too, remove the `Vane` folder in `~/Library/Application Support`.

If you already deleted Vane, remove its helper in Terminal:

```bash
sudo rm -rf "/Library/Application Support/Vane" /etc/sudoers.d/vane-smc-helper
```

## Contributing

Reports from different Mac models help most. To work on the code, start with the [developer guide](docs/DEVELOPMENT.md).

## Did you pay for Vane?

Vane is free, and the original is always here. If someone sold you Vane, or a renamed app based on it, that sale didn't come from me, and you can get the original for nothing from this page. Sellers must also give you the source code and keep the credit to Puttapaka visible.

## Licence

Copyright © 2026 [Puttapaka](https://github.com/Puttapaka). Vane is available under the [GNU GPL, version 3 or later](LICENSE), with [additional terms](NOTICE.md) that keep the original author's credit visible in every version, including renamed ones.

Vane isn't affiliated with Apple.
