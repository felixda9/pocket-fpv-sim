<h1 align="center">Pocket FPV Sim</h1>

<p align="center">An FPV drone simulator that runs on the RadioMaster Pocket's own screen.</p>

<p align="center">
  <img src="https://img.shields.io/badge/radio-RadioMaster%20Pocket-0078D4?style=flat-square" alt="RadioMaster Pocket">
  <img src="https://img.shields.io/badge/EdgeTX-Lua%20tool-30d158?style=flat-square" alt="EdgeTX Lua tool">
  <img src="https://img.shields.io/badge/license-MIT-lightgrey?style=flat-square" alt="MIT license">
</p>

<p align="center"><img src="docs/flight.gif" alt="A lap of the Figure 8 track on the Pocket's screen" width="548"></p>

- Flies like a BETAFPV Meteor75 Pro: motors, battery sag, prop wash and crashes
- Betaflight-style PID loop and rates, with Liftoff: Micro Drones rates by default
- Acro, Angle and Horizon
- Four gate tracks with lap times, plus free fly
- Bold graphics that stay clear on the Pocket's slow screen
- Transmitter is off while you play
- No custom firmware

## Install

1. Plug the radio in by USB and choose **USB Storage**.
2. Run `install.bat`, or copy the `SCRIPTS` folder from `SDCARD` to the SD card.
3. Eject the drive, press **SYS** and open **FPV Sim**. The first start takes a few seconds.

> [!NOTE]
> The sim switches the transmitter off and back on by itself on EdgeTX 2.8 to 2.10. On newer versions, pick a model with its RF module set to OFF first.

## Controls

| Input | Action |
|---|---|
| Sticks | Fly, using your radio's stick mode |
| Throttle down | Start |
| SE or ENTER | Restart |
| RTN | Pause |

Fly through the thick black gate. The dashed line on the floor leads to the next one. Grey things are solid, and they get darker when you are about to hit them.

<p align="center"><img src="docs/screens.png" alt="Main menu and the Oval, Depot and House tracks" width="640"></p>

## Settings

Graphics presets (Clean, Bold, Detailed, Fast), crosshair, rates, throttle curve, camera tilt, field of view, gate size, gate arrow, arm switch, battery, sound and vibration.

## License

MIT
