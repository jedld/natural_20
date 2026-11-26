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
- Combat turn rules: `Battle#skip_dead_turns`, dead combatants get no turn, start-of-turn
  death skips the action phase, `end_of_round` fires once per turn, melee hits on unconscious
  creatures within 5 ft auto-crit, NPC `additional_damage` riders share one hit instance
  (one death-save failure, pooled massive-damage overflow) (ported `test_combat_turn_rules.py`,
  `test_death_save_damage_hits.py`)
- Ready (Hold) action: `Natural20::ReadyActionState` + normalizers, `ReadyAction`, battle
  ready-state store / pluggable resolver / trigger dispatch, cleared at the readier's turn
  start (ported `test_ready_action.py` engine cases)
- Grappler-side rules: `Natural20::Grappling` (drag penalty with two-sizes-smaller exception,
  release with reason, `prune_invalid_grapples` at turn start, AI releases worthless holds),
  grapples end on death/incapacitation/out-of-reach (ported `test_grapple_action.py`,
  `test_grappler_rules.py` engine subset, `test_stand_action.py`)
- RAW shove/push: `knock_prone` defaults per action type, contested ties go to the defender,
  a blocked push moves no one and does not knock prone, self/out-of-range/size validation
  (ported `test_shove_action.py` 2014 cases)
- Help action parity: ally help grants advantage on the next ability check (consumed on use),
  enemy help distracts and grants the attacker advantage only from a conscious ally other
  than the attacker; distractions are used up by the attack. `DieRoll.last_roll` added
  (ported `test_help_action.py`, `test_first_aid_action.py`)
- Monster traits batch 2: Misty Escape (`misty_escape:` YAML; turns to mist at 0 HP, destroyed
  when blocked, `tick_misty_escape` recovery), multiattack combos (`multiattack:` YAML with
  combo narrowing via `Multiattack.narrow_multiattack_groups`), NPC attack riders
  `grapple_instead` (escape DC stored in `attributes[:grapple_escape_dcs]`), `force_hit` /
  `no_damage` attacks, `target_if` / `target_creature_types` validation, `life_drain`
  (max-HP reduction restored on long rest, attacker heals), and source-linked Charm
  (`apply_charm` / `is_charmed_by?` / repeat save when the charmer's side harms you)
  (ported `test_monster_traits.py` misty-escape + vampire-attack cases)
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