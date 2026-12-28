# Changelog

## 1.0.3

- A normal 5 V, 2 A charger no longer sets off the 10 W warning. The estimate counted more current than the charging chip lets through
- The warning about a charger above 5 V now works on the Rotate. It was looking for the voltage in the wrong place

## 1.0.2

- Android's background Wi-Fi scanning is off in every game, even if you turned Wi-Fi off yourself or the charger is in. It comes back when you leave the game, if it was on before
- The Quick Settings tile no longer goes grey and says "Not running" while a battery test is measuring. It says "Battery test running"
- Warns you when a charger puts in more than 10 W, or more than 5 V: the Rotate is rated for 5 V, 2 A. The Now tab shows roughly how many watts are going in

## 1.0.1

- Quick Settings tile that shows whether power is being saved and with which setting, and turns it on or off
- Activity list on the Now tab: when a game got its setting, and when Wi-Fi, Bluetooth and scanning went off and came back
- Turning power saving off now also leaves Wi-Fi, Bluetooth and scanning alone in sleep
- Turns Wi-Fi off in a game as well if you unplug the charger after starting it
- Notices when Magisk is blocking PowerPlan, opens Magisk's Superuser list for you and checks again when you come back
- Warns you before Magisk's timed prompt appears
- The "Battery test finished" notification arrives even after GammaOS has fully closed the app, and so do engine updates
- Asks about notifications when you start a battery test, which is when it needs them, instead of at the end of setup
- Says "Checking…" instead of "Not running" for the first seconds after opening the app
- Permission boxes and other Android screens count as menus and no longer show up under Games

## 1.0.0

First release as an app.

- Sets clock limits for each emulator, down to the RetroArch core, and turns the two big cores off for 2D systems
- Battery test that compares four settings while you play and keeps the longest-lasting smooth one
- Turns Wi-Fi off during games, and Wi-Fi, Bluetooth and scanning off in sleep
- Records every sleep, how much it used and how often it woke
- Guided setup through Shizuku or Magisk, with a check that each control really works
- Removes the older Rotate Battery Magisk module during setup, undoes its settings and keeps what it learned
