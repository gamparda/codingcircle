# Asset sources

## Unit character sheets

The four source sprite sheets under `assets/source/role_sheets/` were supplied directly by the project owner on 2026-08-29 for use in this game:

- `tanker_sheet.jpg`
- `healer_sheet.png`
- `archer_sheet.png`
- `swordsman_sheet.png`

Transparent gameplay sprites under `assets/units/` are derived from those sheets by `tools/extract_sprites.py`.

Before public redistribution or commercial use, the repository owner should confirm that the original artwork license permits it.

The demon lord sheets `demon_lord_sheet.png` and `demon_lord_effects_sheet.png` (transparent) were supplied by the project owner on 2026-10-28; `tools/extract_new_units.py` cuts their gameplay frames and effects.

## Fonts

- `assets/fonts/BlackHanSans-Regular.ttf` — Black Han Sans, © 2015 The Black Han Sans Project Authors
  (https://github.com/zesstype/Black-Han-Sans), SIL Open Font License 1.1 (`assets/fonts/OFL-BlackHanSans.txt`).
- `assets/fonts/CinzelDecorative-Black.ttf` — Cinzel Decorative, © 2012 Natanael Gama
  (https://github.com/google/fonts/tree/main/ofl/cinzeldecorative), SIL Open Font License 1.1
  (`assets/fonts/OFL-CinzelDecorative.txt`). The game title on the lobby plank.
  Downloaded from the Google Fonts repository (`ofl/blackhansans`). Used only for titles and big numbers; body text uses the system font.
- `assets/ui/frame_board.png`, `plate_wood.png`, `plate_ember.png`, `plate_pressed.png`, `card_wood.png` — cut and
  composed from the project's own lobby art (`assets/lobby/lobby_panel.png`, `lobby_plank.png`) for the UI theme.

## Result music

- `assets/audio/result_victory.wav` (100 BPM) and `result_defeat.wav` (90 BPM) — made by 박준서, a member of the team,
  for this game and supplied on 2026-12-23. `tools/boost_wav.py` made them louder (+6 dB and +2.5 dB, peaks limited to -1 dB).
