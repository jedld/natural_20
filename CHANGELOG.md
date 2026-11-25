# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - 2026-11-26

Revived in parity with the python engine (`jedld/natural_20.py`); web layer excluded.

### Added

- 5e knockout rule: `take_damage!(knock_unconscious:)`, `AttackAction#can_knock_unconscious?`,
  Kill/Knock prompt in the TUI (ported `test_knock_unconscious.py`)
- Death saving throw tracker (`death_save_info` / `death_save_tooltip`) and stable/unstable
  semantics (ported `test_death_save_info.py` engine cases)
- SRD monster traits (`Natural20::MonsterTraits`): Legendary Resistance with
  `legendary_resistance_policy`, Regeneration (suppressed_by/blocked_by), Undead Fortitude,
  Magic Resistance; `Entity#long_rest!` resets per-rest pools (ported `test_monster_traits.py` core)
- Battle concentration tracker: `start_concentration` / `end_concentration` /
  `concentration_owner_for`; concentration breaks on damage (DC 10 or half damage)
  (ported `test_concentration_tracker.py`)
- Generic entity modifier registry: `add_modifier` / `collect_modifiers` / `remove_modifier`,
  wired into saving throws and attack rolls (ported `test_modifier_stacking.py`)
- Opposing-group validation: `Battle.opponents_of`, `Battle.build_opposing_groups`,
  `validate_opposing_groups!` (ported `test_roll_initiative_validation.py` engine cases)
- `Battle#set_current_turn`, `BattleMap#move_to`, `DieRoll.fudge/unfudge` (python-parity helpers)
- TUI: death-save and concentration status lines, dying/stable token colors
- GitHub Actions CI for Ruby 3.2 / 3.4 / 4.0

### Changed

- Ruby >= 3.2 required; runs on Ruby 4.0 (`ostruct`/`logger` now explicit deps)
- `rake ~> 13`, `rspec ~> 3.13`, `activesupport >= 7.1`; `pry-byebug` replaced by `debug`
- `Transaction#commit` passes trailing parameter hashes as keyword arguments (Ruby 3 kwargs)
- Blocked moves are now a no-op with an impediment instead of raising

## [0.2.0] - 2021-02-12

### Added

- Added support for the Wizard class
- Rudimentary support for spells