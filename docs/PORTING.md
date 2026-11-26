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
| `test_monster_traits.py` | `spec/monster_traits_spec.rb` | legendary resistance + policy, regeneration, undead fortitude, magic resistance, misty escape, multiattack combos, vampire attack riders (`additional_damage`/`grapple_instead`/`life_drain`/charm) — JEV/autobuild/serialization/AI cases pending |
| `test_combat_turn_rules.py` | `spec/combat_turn_rules_spec.rb` | skip_dead_turns, end_of_round dedup, unconscious melee auto-crit, NPC `additional_damage` riders with shared hit-state (NPC cantrip case pending) |
| `test_death_save_damage_hits.py` | `spec/death_save_damage_hits_spec.rb` | full; `attributes[:death_info]` causes |
| `test_ready_action.py` | `spec/ready_action_spec.rb` | engine cases (webapp LLM resolvers + serialization pending) |
| `test_grapple_action.py` | `spec/grapple_action_spec.rb` | full |
| `test_grappler_rules.py` | `spec/grappler_rules_spec.rb` | engine subset (2024-ruleset + JEV leaf-desc cases pending) |
| `test_stand_action.py` | `spec/stand_action_spec.rb` | full |
| `test_shove_action.py` | `spec/shove_action_spec.rb` | 2014 contested-check RAW (2024 saving-throw class pending) |
| `test_help_action.py` | `spec/help_action_spec.rb` | full engine cases (autobuild replaced by `valid_targets_for` / explicit construction) |
| `test_first_aid_action.py` | `spec/first_aid_action_spec.rb` | engine cases (autobuild via `unconscious_targets`) |
| `test_map_targeting.py` | `spec/map_targeting_spec.rb` | `squares_in_radius` / `squares_in_emanation` / `squares_in_line` geometry |
| `test_path_compute.py` | `spec/path_compute_spec.rb` | engine cases; equal-cost tie-breaks asserted as path shape; door-nav cases pending the door feature |
| `test_targeting_range.py` | `spec/targeting_range_spec.rb` | `resolve_targeting_range_ft` + param-dict `compute_max_weapon_range` |

Engine support added along the way:

- `Entity#take_damage!` with `knock_unconscious:` / `damage_type:` / `hit_state:`, concentration checks on damage
- `Natural20::MonsterTraits` (YAML keys: `legendary_resistance`, `legendary_resistance_policy`,
  `regeneration`, `undead_fortitude`, `magic_resistance`, `misty_escape`) — see the module docstring;
  charm table (`attributes[:charmed_by]`), life-drain max-HP reduction
  (`reduce_max_hp` / `clear_max_hp_reduction`, cleared by `long_rest!`),
  `attack_target_issue` (`target_if` / `target_creature_types`) and `grapple_instead_config`
- `Battle` concentration tracker + `validate_opposing_groups!` + `build_opposing_groups` + `set_current_turn`
- Entity modifier registry (`add_modifier` / `collect_modifiers` / `remove_modifier`)
- `Entity#attributes`, `Entity#long_rest!`, `BattleMap#move_to`, `DieRoll.fudge`
- `Battle#skip_dead_turns` + `while_active` dead-turn skipping; `end_of_round` fires once per turn
- Ready (Hold): `Natural20::ReadyActionState`, `ReadyAction`, battle ready store/resolver/dispatch
- `Natural20::Grappling` (drag penalty + size exception, `release` with reason,
  `prune_invalid_grapples` at `start_turn`, `ai_release_candidates`, `grapple_status_text`);
  death/unconsciousness releases grapples both directions
- `ShoveAction`/`PushAction` RAW: `knock_prone` default per action type, tie goes to defender,
  push only on success (blocked push does nothing), self/out-of-range/size validation
- Help: ally help grants advantage on the helped creature's next ability check
  (`Battle#helped_for_check?`, consumed on use); enemy help distracts (`Battle#do_distract`),
  helping the attacker only when the helper is a conscious ally other than the attacker;
  used-up distractions are dismissed on the attack. `DieRoll.last_roll` added

## Remaining python suites to port (next milestones)

Broad areas, roughly in priority order:

1. Action suites (remainder): `test_hide_action` (needs the python hidden-status +
   passive-perception visibility model, best done together with the map/targeting batch),
   `test_pickpocket_*` (4 suites; pickpocket feature not in Ruby yet).
2. Spell framework: `test_spell_action`, slot upcasting + per-turn casting rules,
   then spell suites (`test_thunderwave_spell`, `test_fireball_spell`, `test_sleep_spell`,
   `test_sanctuary_spell`, counterspell reaction, mirror image, ...).
3. `test_monster_traits.py` remainder: JEV/autobuild option filtering, action
   serialization of `grapple_instead`, and the heuristic-multiattack AI cases
   (needs the JEV planner and `autobuild`).
4. Map/targeting/pathfinding (remainder): `test_map` (extend the existing Ruby
   `battle_map_spec` with the python cases).
5. Serialization/save-load: `test_serialization`, `test_effect_serialization_roundtrip`.
6. Rest/progression: `test_short_rest`, `test_rest_restrictions`, `test_progression`.
7. Controller AI: `test_generic_controller`, `test_npc_battle_ai` vs `AiController::Standard`.

Rules of thumb when porting:

- Keep scenario semantics identical (same fixtures/entities), adapt to Ruby idioms
  (`take_damage!` kwargs instead of `item` dicts, `saving_throw!` instead of `save_throw`).
- Use `DieRoll.fudge(n)` for deterministic d20 rolls where python used `DieRoll.fudge`.
- Web-only test cases are skipped; engine-only features (no web UI here).
