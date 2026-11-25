# Python-parity porting status

The Ruby engine (`natural_20`) tracks the Python engine
[`jedld/natural_20.py`](https://github.com/jedld/natural_20.py). Ported test-cases keep
the file name of the python suite they mirror (`spec/<name>_spec.rb` <-> python
`tests/test_<name>.py`), excluding web-layer cases (no web UI in this repo).

## Ported in 0.3.0

| Python suite | Ruby spec | Notes |
|---|---|---|
| `test_knock_unconscious.py` | `spec/knock_unconscious_spec.rb` | full engine coverage |
| `test_death_save_info.py` | `spec/death_save_info_spec.rb` | engine cases (no web renderer) |
| `test_roll_initiative_validation.py` | `spec/initiative_validation_spec.rb` | engine cases (no Flask blueprint) |
| `test_modifier_stacking.py` | `spec/modifier_stacking_spec.rb` | full |
| `test_concentration_tracker.py` | `spec/concentration_tracker_spec.rb` | tracker cases (bless migration omitted) |
| `test_monster_traits.py` | `spec/monster_traits_spec.rb` | legendary resistance + policy, regeneration, undead fortitude, magic resistance (misty escape, vampire attack riders, JEV/autobuild cases pending) |

Engine support added along the way:

- `Entity#take_damage!` with `knock_unconscious:` / `damage_type:`, concentration checks on damage
- `Natural20::MonsterTraits` (YAML keys: `legendary_resistance`, `legendary_resistance_policy`,
  `regeneration`, `undead_fortitude`, `magic_resistance`) — see the module docstring
- `Battle` concentration tracker + `validate_opposing_groups!` + `build_opposing_groups` + `set_current_turn`
- Entity modifier registry (`add_modifier` / `collect_modifiers` / `remove_modifier`)
- `Entity#attributes`, `Entity#long_rest!`, `BattleMap#move_to`, `DieRoll.fudge`

## Remaining python suites to port (next milestones)

Broad areas, roughly in priority order:

1. Action suites: `test_ready_action`, `test_combat_turn_rules`, `test_grapple_action`,
   `test_shove_action`, `test_help_action`, `test_hide_action`, `test_first_aid_action`,
   `test_pickpocket_*`, `test_stand_action` (Ruby already has several of these actions;
   port the python cases against them and fill rule gaps they expose).
2. Spell framework: `test_spell_action`, slot upcasting + per-turn casting rules,
   then spell suites (`test_thunderwave_spell`, `test_fireball_spell`, `test_sleep_spell`,
   `test_sanctuary_spell`, counterspell reaction, mirror image, ...).
3. `test_monster_traits.py` remainder: misty escape, multiattack combos, attack riders
   (`additional_damage`, `grapple_instead`, life drain), charm source-linking.
4. Map/targeting/pathfinding: `test_map`, `test_targeting_range`, `test_map_targeting`,
   `test_path_compute` (extend existing Ruby specs with the python cases).
5. Serialization/save-load: `test_serialization`, `test_effect_serialization_roundtrip`.
6. Rest/progression: `test_short_rest`, `test_rest_restrictions`, `test_progression`.
7. Controller AI: `test_generic_controller`, `test_npc_battle_ai` vs `AiController::Standard`.

Rules of thumb when porting:

- Keep scenario semantics identical (same fixtures/entities), adapt to Ruby idioms
  (`take_damage!` kwargs instead of `item` dicts, `saving_throw!` instead of `save_throw`).
- Use `DieRoll.fudge(n)` for deterministic d20 rolls where python used `DieRoll.fudge`.
- Web-only test cases are skipped; engine-only features (no web UI here).
