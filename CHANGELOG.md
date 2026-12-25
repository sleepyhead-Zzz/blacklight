# Changelog

All notable changes to **Blacklight** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Open-source repository standardization: root MIT `LICENSE`, dual code/asset licensing policy (`MIT` / `CC0 1.0`), bilingual `README.md` & `README.zh-CN.md`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `.editorconfig`, `.gitattributes`, and curated showcase screenshots in `docs/media/`.
- GitHub Actions headless CI workflow (`.github/workflows/ci.yml`) running `bash tools/verify.sh` on Ubuntu with Godot 4.8, plus structured Issue and Pull Request templates.
- Cross-platform Godot 4.8 tool definitions in `mise.toml` (macOS arm64/x64, Linux x64/arm64, Windows x64) and `GODOT_BIN` override support in `tools/verify.sh`.

### Changed
- Moved `SLICE_PLAN.md` to `docs/SLICE_PLAN.md` to keep the repository root focused on standard project files.
- Sanitized hardcoded local machine paths across `docs/` and `tools/remodel_assets/`, and added an OS guard to macOS-only `tools/capture_window.sh`.

## [0.4.0] - 2026-12-25

### Added
- Prototype (2009) gameplay feel parity pass, vision modes (Thermal & Infected), enhanced HUD/minimap polish, and streetscape visual refinement (`a4d4382`).
- Complete gameplay loop with 8 shapeshifting powers (Fists, Claws, Blade, Hammerfist, Whipfist, Musclemass, Shield, Armor), radial Power Wheel, Devastator groundspike, Consume/Disguise/Alert/Strike Team stealth loop, 12-node Web of Intrigue, multi-faction AI (Civilians, Walkers, Hunter Brawlers, Blackwatch), Infected Hives, Military Bases, hijackable vehicles (Tank, APC, Attack Helicopter), 5 missions, side events, 18 upgrades, and save/load support (`cf0f9f6`).
- Reproducible headless Blender (`bpy`) and Python DSP CC0 1.0 asset remastering pipeline (`tools/remodel_assets/`) generating rigged characters, weapons, modular Manhattan buildings, vehicles, props, and 40 mastered `.wav` audio files.

## [0.3.0] - 2026-12-20

### Added
- Daylight Manhattan open vertical slice (`scenes/manhattan_slice.tscn`) with 24m four-lane avenues, setback NYC architecture, sky-reflective zero-emission glass shaders, drop-in asset loader, and `F6` dual-scene hot-swap (`e8e8515`).
- Rain-dusk Manhattan visual remaster (`scenes/gym_movement.tscn`), parallax interior mapping shaders, and motion-sickness Comfort Mode (`F4`).

## [0.2.0] - 2026-12-19

### Added
- Aerial glide, double air-dash, heavy landing shockwaves, and Prototype-style vertical momentum feel (`501dc4e`).

## [0.1.0] - 2026-12-18

### Added
- Initial Godot 4.8 vertical slice foundation: node-based player FSM, `EventBus` architecture, sprint, charge super jump, vertical wall-run, ledge mantle, and headless `tools/verify.sh` automated testing loop (`2e318f0`).
