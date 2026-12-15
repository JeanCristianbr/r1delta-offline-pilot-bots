# Titanfall 1 (R1Delta v5.1.2) — Offline Pilot Bots (6v6) & 60 FPS Optimizer

![R1Delta](https://img.shields.io/badge/R1Delta-v5.1.2-orange)
![Platform](https://img.shields.io/badge/Server--Side-Autorun%20VScript-blue)
![License](https://img.shields.io/badge/License-MIT-green)

Two lightweight, 100% server-side addons for **Titanfall 1 / R1Delta v5.1.2** created and tested by **Jean Cristian** (`JeanCristianbr`):

1. **Offline Pilot Bots (`v5.0` — Native Movement Engine)** — Full 6v6 offline/private matches using R1Delta v5.1.2's native Movement API v3 for authentic Wallrun, Mantle climbing, Double-Jump, Titan Walk/Dash, Rodeo Doomed Titan Ejection, Stim/Cloak/Grenades/Anti-Titan SMR, dropship intro, lobby roster presence, and proper map respawns.
2. **Performance Optimizer (`v1.0`)** — 60 FPS stabilizer + CPU/GPU saver tuned for integrated GPUs (tested on Intel UHD Graphics 620) and intense 6v6 bot matches.

---

## 1. Offline Pilot Bots (6v6) — `v5.0` (Native Movement Engine)

### Features
- **100% Pure Server-Side VScript (`autorun/sv_*.nut`)**: No `.exe` installer, no memory-patching DLLs, zero Client/UI edits — zero risk of `Internal Client/UI script error` or breaking the main menu **PLAY** button.
- **Native Movement API v3 Driver (`corpsenia.bot_driver`)**: Feeds real forward/side/button/sprint/jump inputs directly into Titanfall's native `CGameMovement` (with automatic 60Hz fallback):
  - **Authentic Native Wallrun & Wall-Jump** (real tilted wallrun animation, wall footsteps, and acrobatic wall-jumps!).
  - **Clean Native Mantle Climbing**: holds forward while `Move_IsMantling()` so bots climb smoothly onto ledges/roofs and never hang stuck on crates or corners.
  - **Native Sprint, Jump, Double-Jump, Stairs & Titan Walk/Dash**.
- **Private Match Lobby Presence**: Automatically fills solo Private Match lobbies with `Corpsenia_AI_01`–`Corpsenia_AI_11` (5 allies + 6 enemies) and auto-rebalances if you switch teams (IMC ↔ Militia).
- **Real Dropship Intro + Fixed Respawns**: Spawns early in Prematch with visible weapons so bots ride the intro dropship with you; on every respawn after death, relocates bots via native `FindSpawnPoint()` + enemy-distance scoring.
- **Pilot Gear, Abilities & Anti-Titan Combat**:
  - Uses **Stim** and **Cloak** tactically, retreats to cover under 48% HP to regenerate, throws **Frag/EMP Grenades**, and switches to **Sidewinder SMR** anti-Titan missiles against enemy Titans at safe distance.
- **Titan AI — Priority Embark, Native Dash & Rodeo-Safe Doomed Eject**:
  - Top priority to embark dropped Titans, strict `HULL_TITAN` cross-map routing (never clips inside buildings), native **Titan Dash**, and clean **Doomed Titan Ejection (`SafeTitanEject`)** — even while being rodeoed (launches the rodeoing Pilot sky-high via `ThrowRiderIntoAir()` just like real Titanfall 1, with zero immortal or sideways Titans!).
- **Epilogue Evac Ship & 5s Enemy Chasing**: Chases last-known enemy positions for 5s, roams Hardpoints/active enemies, and runs to the Evac Ship during Epilogue!

### Installation
1. Download `OfflinePilotBots_v5.0.zip` from [Releases](../../releases) (or copy `addons/OfflinePilotBots` from this repo).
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
- **OfflinePilotBots (v5.0)**: usa a **Movement API v3 nativa** do R1Delta v5.1.2 para dar inputs reais de corrida, **Wallrun + Wall-Jump nativos**, escalada real de beiradas (**Mantle** sem nunca travar!), pulo duplo e **Titan Dash** nativos; preenche o lobby 6v6 com `Corpsenia_AI_01`–`11`, desce no dropship intro com armas visíveis, ejeta Titã *doomed* inclusive durante Rodeio (lançando você pro céu igual ao Titanfall 1 real!), usa Stim/Cloak/Granadas/Anti-Titã SMR e corre para o Evac Ship.
- **PerformanceOptimizer60FPS (v1.0)**: estabiliza em 60 FPS e economiza CPU/GPU (testado na Intel UHD Graphics 620), com limpeza periódica de armas soltas no servidor.

**Instalação:** copie as pastas de `addons/` para `<Titanfall>\r1\addons\`, registre em `r1\addonlist.txt`, copie `cfg/perf_60fps.cfg` para `r1delta\cfg\` e adicione `exec perf_60fps.cfg` no `autoexec_user.cfg`.

---

## Author & License
Created by **Jean Cristian** (`@JeanCristianbr`). Licensed under the [MIT License](LICENSE).
