# Blacklight Audio Sound Bank — CC0 License & Provenance Notes (`assets/audio/`)

All 40 audio assets under `assets/audio/sfx/**` and `assets/audio/ambience/**` are mastered 44.1kHz stereo 16-bit PCM `.wav` files generated reproducibly by `tools/remodel_assets/build_audio.py`, combining verified **CC0 1.0 Universal (Public Domain)** OpenGameArt source stems with custom 44.1kHz stereo DSP synthesis, urban canyon early-reflection reverberation, seamless equal-power crossfade looping, and exact `-1.0 dBFS` peak mastering (zero clipping).

Raw upstream downloads and decoded working stems are cached strictly outside `res://assets/` in `.tmp/cc0_cache/ws5_audio/`.

## Upstream CC0 1.0 Sources (OpenGameArt.org)
1. **Explosion (`explosion-0`)** — https://opengameart.org/content/explosion-0 (`explosion.wav`, **CC0 1.0**)
   - Layered into `hammer_slam.wav`, `devastator_groundspike.wav`, `heavy_land_impact.wav`, `car_crash_impact.wav`, `tank_cannon.wav`, `explosion_heavy.wav`.
2. **Synthesized Explosion (`synthesized-explosion`)** — https://opengameart.org/content/synthesized-explosion (`synthetic_explosion_1.flac_.mp3`, **CC0 1.0**)
   - Layered into `devastator_groundspike.wav`, `explosion_heavy.wav`.
3. **Muffled Distant Explosion (`muffled-distant-explosion`)** — https://opengameart.org/content/muffled-distant-explosion (`NenadSimic - Muffled Distant Explosion.wav`, **CC0 1.0**)
   - Layered into `devastator_groundspike.wav`, `tank_cannon.wav`, `explosion_heavy.wav`, `explosion_distant.wav`, `manhattan_red_infected_loop.wav`.
4. **Gunshot Sounds (`gunshot-sounds`)** — https://opengameart.org/content/gunshot-sounds (`guns.mp3`, **CC0 1.0**)
   - Layered into `rifle_burst.wav`, `manhattan_red_infected_loop.wav`.
5. **Storm Siren (`storm-siren`)** — https://opengameart.org/content/storm-siren (`storm_3_siren.mp3`, **CC0 1.0**)
   - Layered into `alert_siren.wav`, `manhattan_green_city_loop.wav`.
6. **Helicopter Sounds (`helicopter-sounds`)** — https://opengameart.org/content/helicopter-sounds (`helicopter.mp3`, **CC0 1.0**)
   - Layered into `heli_rotor_loop.wav`.
7. **Zombie Pain (`zombie-pain`)** — https://opengameart.org/content/zombie-pain (`zombie_pain.wav`, **CC0 1.0**)
   - Layered into `walker_groan.wav`.
8. **Monster Sound Effects 2 (`monster-sound-effects-2`)** — https://opengameart.org/content/monster-sound-effects-2 (`monster2.mp3`, **CC0 1.0**)
   - Layered into `hunter_roar.wav`, `manhattan_red_infected_loop.wav`.
9. **Crash Collision (`crash-collision`)** — https://opengameart.org/content/crash-collision (`qubodup-crash.mp3`, **CC0 1.0**)
   - Layered into `hammer_slam.wav`, `shield_block.wav`, `heavy_land_impact.wav`, `car_crash_impact.wav`.
10. **Wind (`wind`)** — https://opengameart.org/content/wind (`wind.zip` / `Wind.m4a`, `Wind2.m4a`, **CC0 1.0**)
    - Layered into `glide_whoosh_loop.wav`, `manhattan_green_city_loop.wav`, `manhattan_red_infected_loop.wav`.

## Procedural DSP-Authored Sounds (Project-Owned, CC0 / MIT Compatible)
Synthesized in `tools/remodel_assets/build_audio.py` using NumPy/SciPy (wet organic biomass grain synthesis, resonant swept bandpass air tears, sub-bass seismic envelopes, cascading obsidian armor transients, heavy MBT turbine/diesel harmonics, Aegis military klaxon, dark D-minor DNA/cinematic resolution chords, and 120 BPM combat percussion):
- Biomass & Powers (`morph_shift`, `claw_slash_{1..3}`, `blade_cleave_{1,2}`, `whip_lash`, `devastator_charge`, `consume_grab`, `consume_absorb`, `disguise_shift`, `armor_equip`)
- Locomotion (`super_jump_launch`, `air_dash_burst`, `wall_run_step_{1,2}`, `throw_whoosh`)
- Combat/Vehicles/UI (`heli_rocket`, `tank_engine_loop`, `strike_team_klaxon`, `ui_wheel_tick`, `ui_upgrade_unlock`, `mission_complete`, `combat_tension_loop`).

## Audio Specs & Looping Contract
- **Format**: 44,100 Hz, 2-channel Stereo, 16-bit signed Little-Endian PCM `.wav`
- **Mastering**: DC-blocked, soft-saturated, normalized to `-1.0 dBFS` peak with strictly `0` clipped samples and `0` NaN/Inf frames.
- **Seamless Loops** (`glide_whoosh_loop.wav`, `heli_rotor_loop.wav`, `tank_engine_loop.wav`, `manhattan_green_city_loop.wav`, `manhattan_red_infected_loop.wav`, `combat_tension_loop.wav`): Equal-power cosine/sine crossfade folded (max boundary delta `< 0.08`).
