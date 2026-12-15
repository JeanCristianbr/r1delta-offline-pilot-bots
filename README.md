# Titanfall 1 (R1Delta v5.1.2) — Offline Pilot Bots (6v6) & 60 FPS Optimizer

![R1Delta](https://img.shields.io/badge/R1Delta-v5.1.2-orange)
![Platform](https://img.shields.io/badge/Server--Side-Autorun%20VScript-blue)
![License](https://img.shields.io/badge/License-MIT-green)

Two lightweight, 100% server-side addons for **Titanfall 1 / R1Delta v5.1.2** created and tested by **Jean Cristian** (`JeanCristianbr`):

1. **Offline Pilot Bots (`v4.0`)** — Full 6v6 offline/private matches with dropship intro, smooth 60Hz Pilot & Titan AI, parkour/rooftops, Stim/Cloak/Grenades/Anti-Titan SMR, Titan Dash, Doomed Titan Eject, Evac Ship runs, lobby roster presence, and proper map respawns.
2. **Performance Optimizer (`v1.0`)** — 60 FPS stabilizer + CPU/GPU saver tuned for integrated GPUs (tested on Intel UHD Graphics 620) and intense 6v6 bot matches.

---

## 1. Offline Pilot Bots (6v6) — `v4.0`

### Features
- **100% Server-Side (`autorun/sv_*.nut`)**: Never touches Client/UI scripts — zero risk of `Internal Client/UI script error` or breaking the main menu **PLAY** button.
- **Private Match Lobby Presence**: Automatically fills solo Private Match lobbies with `Corpsenia_AI_01`–`Corpsenia_AI_11` (5 allies + 6 enemies) and auto-rebalances if you switch teams (IMC ↔ Militia).
- **Real Dropship Intro + Fixed Respawns**: Spawns early in Prematch so bots ride the intro dropship with you; on every respawn after death, relocates bots via native `FindSpawnPoint()` + enemy-distance scoring (fixing stock respawn-on-death-spot).
- **Pilot Gear, Abilities & Anti-Titan Combat**:
  - Uses **Stim** (speed + heal) and **Cloak** tactically when flanking, low HP, or facing Titans.
  - Throws **Frag Grenades** at mid-range targets and switches to **Sidewinder SMR** anti-Titan missiles against enemy Titans while keeping a safe distance.
- **Titan AI — Call-In, Dash & Doomed Eject**:
  - Calls in Titanfall, embarks automatically, performs evasive **Titan Dashes** in combat, and **ejects from doomed Titans** (including Nuclear Eject!).
- **Full Map Usage & Parkour (60Hz)**:
  - Smooth 60Hz movement countering Source ground friction, air-control, boids separation, rooftop/elevated route preference, 3-tier obstacle vaulting & double-jump, 5-second last-known-position chasing, Hardpoint/enemy roaming, and **Epilogue Evac Ship** runs!

### Installation
1. Download `OfflinePilotBots_v4.3.zip` from [Releases](../../releases) (or copy `addons/OfflinePilotBots` from this repo).
2. Place the folder at:
   ```text
   <Titanfall>\r1\addons\OfflinePilotBots\
   ```
3. Open `<Titanfall>\r1\addonlist.txt` and add:
   ```vdf
   "OfflinePilotBots"	"1"
   ```
4. Launch R1Delta and start a **Private Match**!

---

## 2. Performance Optimizer (60 FPS / CPU & GPU Saver) — `v1.0`

### Features
- **60 FPS Frame Pacing**: Locks `fps_max 60` (`mat_vsync 0`) to prevent 100% GPU spikes and stuttering.
- **Overrides Heavy R1Delta Defaults**: Restores normal LOD (`r_lod_switch_scale 1.0`) and prop fade distances, sets medium textures (`mat_picmip 1`), and disables heavy CSM shadows, bloom, motion blur, and water reflections.
- **CPU Savings for 6v6 Bot Matches**: Lightweight particles/ragdolls/decals, safe multithreading (`mat_queue_mode 2`, `cl_threaded_bone_setup 1`), and periodic server-side cleanup of excess dropped weapons.

### Installation
1. Copy `addons/PerformanceOptimizer60FPS` to:
   ```text
   <Titanfall>\r1\addons\PerformanceOptimizer60FPS\
   ```
2. Add to `<Titanfall>\r1\addonlist.txt`:
   ```vdf
   "PerformanceOptimizer60FPS"	"1"
   ```
3. Copy `cfg/perf_60fps.cfg` to:
   ```text
   <R1Delta>\r1delta\cfg\perf_60fps.cfg
   ```
4. Add this line to `<R1Delta>\r1delta\cfg\autoexec_user.cfg`:
   ```cfg
   exec perf_60fps.cfg
   ```

---

## Português (Resumo Rápido)

Dois addons leves para **Titanfall 1 / R1Delta v5.1.2** (100% servidor, sem alterar Client/UI):
- **OfflinePilotBots (v4.3)**: preenche o lobby de Partida Privada com `Corpsenia_AI_01` a `Corpsenia_AI_11`, spawna automaticamente os 11 Pilotos no dropship intro, corrige o respawn no lugar da morte, traz movimentação fluida 60Hz com parkour/wallrun, habilidades (Stim, Cloak, Granadas, Anti-Titã SMR), Titan Dash, ejeção de Titã doomed e corrida para o Evac Ship.
- **PerformanceOptimizer60FPS (v1.0)**: estabiliza em 60 FPS e economiza CPU/GPU (testado na Intel UHD Graphics 620), com limpeza periódica de armas soltas no servidor.

**Instalação:** copie as pastas de `addons/` para `<Titanfall>\r1\addons\`, registre em `r1\addonlist.txt`, copie `cfg/perf_60fps.cfg` para `r1delta\cfg\` e adicione `exec perf_60fps.cfg` no `autoexec_user.cfg`.

---

## Author & License
Created by **Jean Cristian** (`@JeanCristianbr`). Licensed under the [MIT License](LICENSE).
