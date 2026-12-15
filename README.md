# Titanfall 1 (R1Delta v5.1.2) — Offline Pilot Bots (6v6) & 60 FPS Optimizer

![R1Delta](https://img.shields.io/badge/R1Delta-v5.1.2-orange)
![Platform](https://img.shields.io/badge/Server--Side-Autorun%20VScript-blue)
![License](https://img.shields.io/badge/License-MIT-green)

Two lightweight, 100% server-side addons for **Titanfall 1 / R1Delta v5.1.2** created and tested by **Jean Cristian** (`JeanCristianbr`):

1. **Offline Pilot Bots (`v3.2`)** — Full 6v6 offline/private matches with smooth 60Hz Pilot & Titan AI, parkour/double-jumping, lobby roster presence, and proper map respawns.
2. **Performance Optimizer (`v1.0`)** — 60 FPS stabilizer + CPU/GPU saver tuned for integrated GPUs (tested on Intel UHD Graphics 620) and intense 6v6 bot matches.

---

## 1. Offline Pilot Bots (6v6) — `v3.2`

### Features
- **100% Server-Side (`autorun/sv_*.nut`)**: Never touches Client/UI scripts — zero risk of `Internal Client/UI script error` or breaking the main menu **PLAY** button.
- **Private Match Lobby Presence**: Automatically fills solo Private Match lobbies with `AI_Pilot_01`–`AI_Pilot_11` (5 allies + 6 enemies) and auto-rebalances if you switch teams (IMC ↔ Militia).
- **Automatic Match Spawning**: Auto-spawns all 11 bots as Pilots right after the dropship intro finishes — no manual `F5` needed.
- **Fixed Bot Respawns**: Stock `_base_gametype.nut` skips `FindSpawnPoint()` for bots (causing them to respawn on their death spot). This addon relocates every bot on respawn using native `FindSpawnPoint()` + enemy-distance scoring.
- **Smooth 60Hz Movement & Parkour**:
  - Frame-rate velocity blending counters Source's `CGameMovement::Friction()` (zero stuttering/teleporting).
  - Air-control steering, soft boids separation (no stacking/clipping), 3-tier obstacle vaulting & double-jump, whisker wall avoidance, and LOS-filtered AI Nodegraph patrolling.
- **Balanced Human-Like Combat**:
  - Natural reaction delay, aim sway, short bursts with pauses/reloads, mobility spread penalty (rewards wallrunning/jumping), Titanfall call-in, and Titan embarkation.

### Installation
1. Download `OfflinePilotBots_v3.2.zip` from [Releases](../../releases) (or copy `addons/OfflinePilotBots` from this repo).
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
- **OfflinePilotBots (v3.2)**: preenche o lobby de Partida Privada com `AI_Pilot_01` a `AI_Pilot_11`, spawna automaticamente os 11 Pilotos ao iniciar a partida, corrige o respawn no lugar da morte, traz movimentação fluida 60Hz com parkour/pulo duplo, mira humana balanceada e chamada de Titãs.
- **PerformanceOptimizer60FPS (v1.0)**: estabiliza em 60 FPS e economiza CPU/GPU (testado na Intel UHD Graphics 620), com limpeza periódica de armas soltas no servidor.

**Instalação:** copie as pastas de `addons/` para `<Titanfall>\r1\addons\`, registre em `r1\addonlist.txt`, copie `cfg/perf_60fps.cfg` para `r1delta\cfg\` e adicione `exec perf_60fps.cfg` no `autoexec_user.cfg`.

---

## Author & License
Created by **Jean Cristian** (`@JeanCristianbr`). Licensed under the [MIT License](LICENSE).
