# font8x8

- From: https://github.com/dhepper/font8x8 (`font8x8_basic.h`, `font8x8_ext_latin.h`, `README`), downloaded 6 December 2026.
  - `font8x8_basic.h` SHA-256 `49d8df366296b203ca3211bc0672cf2a762135bf12710735b6292756b19dffd5`
  - `font8x8_ext_latin.h` SHA-256 `e0582e9a6b3f85dbb983c72d95c9a50c3547ad5e895d16ef167e20777d053f1b`
- Author: Daniel Hepper, based on Marcel Sondaar's font and IBM's public domain VGA fonts.
- Licence: public domain (stated in the files).
- Unmodified. `tools/mkfontpkg.py` turns them into `rtl/common/osd_font_pkg.vhd` (the font ROM of the on-screen menu): characters 20–7E from the basic set, and æ ø å Æ Ø Å from the extended Latin set at codes 01–06.
