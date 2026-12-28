# PowerPlan for the Anbernic RG Rotate

Longer battery life on GammaOS. PowerPlan gives each game only the power it needs, and makes sure the Rotate really sleeps when you put it down.

[<img src="https://raw.githubusercontent.com/ImranR98/Obtainium/main/assets/graphics/badge_obtainium.png" alt="Get it on Obtainium" height="60">](https://apps.obtainium.imranr.dev/redirect?r=obtainium://add/https://github.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan)

| Now | Battery test | Sleep |
|---|---|---|
| ![Charge left and hours of play](https://raw.githubusercontent.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan/screenshots/01-now.png) | ![Hours of play on each setting](https://raw.githubusercontent.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan/screenshots/02-test.png) | ![Battery used by each sleep](https://raw.githubusercontent.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan/screenshots/03-sleep.png) |

## What it gets you

Measured on one RG Rotate running mGBA, at backlight 25 of 255 with Wi-Fi on. Every setting ran at 60 fps.

| | Draw | Full charge |
|---|---|---|
| No limits, like GammaOS Balanced | 361 mA | 5.2 h |
| PowerPlan's Light setting | 275 mA | 6.9 h |

A night of 10 h 18 min asleep used 39 mAh, about 2% of the battery.

Expect less from PSP, Dreamcast, GameCube and PS2. They need most of the power they use. Your numbers will differ, so the app has a battery test built in.

## Install

You need an RG Rotate running **GammaOS**. You don't need a computer, and you don't need to know what root is.

1. **Get the app.** Use the Obtainium button above on your Rotate, so updates arrive by themselves. Or download the APK from [Releases](https://github.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan/releases/latest).
2. **Open PowerPlan and choose Set up.** It takes about 5 minutes, one step per screen. PowerPlan notices when each step is done.
3. **Answer one question:** do your games need Wi-Fi?

If Magisk asks about superuser rights, choose Grant before its timer runs out and you skip straight to step 3. If you miss it, PowerPlan opens Magisk so you can switch it on.

Without Magisk set up, PowerPlan walks you through [Shizuku](https://github.com/RikkaApps/Shizuku), a free app that lets other apps use access the Rotate already has. It downloads Shizuku from its developers and refuses any file they didn't sign.

### New to Obtainium?

[Obtainium](https://github.com/ImranR98/Obtainium) installs apps straight from their developers and tells you about updates. Install it first, then tap the button at the top of this page. To add PowerPlan by hand, choose **Add App** and paste:

```
https://github.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan
```

Every release is signed with the same key. Its certificate's SHA-256 is:

```
4488416971f0cd7d256e6bef9ab79275a0af7ef2fac354657ac7972f8f163d22
```

## Using it

There's nothing you have to do. PowerPlan picks a setting whenever you open a game.

- **Now** shows whether it's saving, and lists what it did and when: settings per game, Wi-Fi off and back on, and so on.
- **Plugged in**, Now shows roughly how many watts the charger supplies. Above 10 W, or above 5 V, you get a warning, because the Rotate is rated for a 5 V, 2 A charger. The Rotate can't measure its input current, so the watts are an estimate worked out from the battery.
- **The Quick Settings tile** shows the same from inside a game. Tap it to turn saving on or off.
- **Test** compares four settings while you play for 5 minutes, then keeps the longest-lasting one that stays smooth.
- **Sleep** shows what each sleep used.
- **Games** lets you choose a setting for an emulator yourself.
- **L1/R1** switches tabs, **A** selects, **B** goes back. Everything works by touch too.

Leave GammaOS's own Performance tile on Normal. If you change it during a game, PowerPlan leaves the clocks alone until your next game.

Don't use another sleep manager alongside PowerPlan. Both would switch Wi-Fi.

It has no permanent notification. GammaOS closes apps when you leave them, which would remove it. The part that saves power runs separately and keeps going.

## Removing it

**If you used the Rotate Battery Magisk module:** don't remove it yourself. PowerPlan's setup stops it, undoes its settings, keeps what it learned and deletes it. Restart once afterwards to clear it from Magisk's list.

Uninstall the app. The part that runs in the background notices within a minute or two of screen time, puts every setting back and deletes itself. Restarting the Rotate does the same.

## Questions

**Do I have to start Shizuku after every restart?**
Not if your GammaOS includes Magisk's boot support, whether or not the Magisk app is set up. PowerPlan checks this at the end of setup and tells you. Shizuku can't restart itself reliably here: when it was started with root, it expects to find a root manager at boot.

**What does it change?**
The highest speed the processor, graphics and memory may reach, whether the two big cores are on, and, in sleep or during games, Wi-Fi, Bluetooth, background scanning and Android's Doze. Android's background Wi-Fi scanning, which otherwise carries on with Wi-Fi off, is stopped in every game. It writes no firmware. If it fails to stay running for two minutes on three starts in a row, it stays off until you run setup again.

**Does it collect anything?**
No. It uses the internet once, in setup, to download Shizuku. A report leaves your Rotate only when you share it.

**Does it work on other handhelds?**
It's built and measured for the RG Rotate. Other T618 devices are untested.

## How it works

| Setting | Small cores (A55) | Big cores (A75) | Graphics | Meant for |
|---|---|---|---|---|
| Light | up to 1,536 MHz | off | 614 MHz | Game Boy, GBA, SNES, arcade, PS1 in PCSX ReARMed |
| Light+ | up to 2,002 MHz | off | 768 MHz | Light games that need more |
| Medium | up to 1,820 MHz | up to 1,536 MHz | 768 MHz | N64, DS, SwanStation |
| Full | up to 2,002 MHz | up to 2,002 MHz | 850 MHz | PSP, Dreamcast, Saturn, PS2, unknown apps |

These are ceilings. Clocks still follow the load on every setting. GammaOS locks the memory at its top speed of 1,866 MHz even in Balanced, so PowerPlan lowers that too where a game allows it.

The app is a thin layer over one shell script, [`powerplan.sh`](app/src/main/assets/engine/powerplan.sh), which runs as root. They exchange messages through the app's private folder, so nothing else on the device can give the script orders, and the app needs no root after setup.

### Building

`./gradlew assembleDebug` builds the app and `tests/run.sh` tests the script on a simulated T618 (it needs `mksh`). Every push also runs the app on an Android 14 emulator at 720 x 720, including the whole Shizuku setup.

To publish, raise `versionCode` and `versionName`, add the version to `CHANGELOG.md`, then press **Run workflow** on the [Release workflow](https://github.com/UpdogUpdogUpdog/RG-Rotate-PowerPlan/actions/workflows/release.yml).

## Credits

- [beebono/rg-rotate-linux](https://github.com/beebono/rg-rotate-linux) and [thwonp/base618](https://github.com/thwonp/base618) for hardware measurements and the stock power tables
- [GammaOS](https://github.com/TheGammaSqueeze/GammaOSNext) by TheGammaSqueeze
- [Shizuku](https://github.com/RikkaApps/Shizuku) by RikkaApps
- [BetterSuspend](https://github.com/acrylicus/BetterSuspend) and [SleepManager](https://github.com/Baggio94/SleepManager) for ideas about sleep. No code was copied.
