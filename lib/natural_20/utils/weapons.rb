# reusable utility methods for weapon calculations
module Natural20::Weapons

  # Resolve targeting range (feet) from a targeting-param dict or a
  # weapon-backed spec (python parity weapons.resolve_targeting_range_ft).
  def resolve_targeting_range_ft(session, spec, default: 5)
    unless spec.is_a?(Hash)
      return spec.to_i if spec.is_a?(Numeric)

      return default
    end

    raw = spec[:max_range] || spec['max_range']
    raw = spec[:range] || spec['range'] if raw.nil?
    raw = spec[:radius] || spec['radius'] if raw.nil?

    if raw.is_a?(String)
      key = raw.strip.downcase
      return 5 if %w[self touch].include?(key)
      return 120 if key == 'sight'
      begin
        return Integer(raw)
      rescue ArgumentError
        raw = nil
      end
    end

    if !raw.nil?
      begin
        return Integer(raw)
      rescue TypeError, ArgumentError
        # fall through to the weapon lookup
      end
    end

    weapon_key = spec[:weapon] || spec['weapon']
    if weapon_key && session
      begin
        weapon = session.load_weapon(weapon_key)
        if (spec[:thrown] || spec['thrown']) && weapon[:thrown]
          thrown = weapon[:thrown]
          return thrown[:range_max] || thrown[:range] || default
        end
        return weapon[:range_max] || weapon[:range] || default
      rescue StandardError
        # fall through
      end
    end

    param_type = (spec[:type] || spec['type']).to_s.downcase
    return (spec[:radius] || spec['radius'] || 15).to_i if param_type == 'select_emanation'
    if %w[select_cone select_cube select_line select_radius select_square].include?(param_type)
      fallback = spec[:range].nil? ? 30 : spec[:range]
      begin
        return Integer(fallback)
      rescue TypeError, ArgumentError
        return 30
      end
    end

    default
  end

  # Compute for the max weapons range
  def compute_max_weapon_range(session, action, range = nil)
    return resolve_targeting_range_ft(session, action, default: nil) if action.is_a?(Hash)

    case action.action_type
    when :grapple
      5
    when :help
      5
    when :attack
      if action.npc_action
        action.npc_action[:range_max].presence || action.npc_action[:range]
      elsif action.using
        weapon = session.load_weapon(action.using)
        if action.thrown
          weapon.dig(:thrown, :range_max) || weapon.dig(:thrown, :range) || weapon[:range]
        else
          weapon[:range_max].presence || weapon[:range]
        end
      end
    else
      range
    end
  end

  # Check all the factors that affect advantage/disadvantage in attack rolls
  def target_advantage_condition(battle, source, target, weapon, source_pos: nil, overrides: {})
    advantages, disadvantages = compute_advantages_and_disadvantages(battle, source, target, weapon,
                                                                     source_pos: source_pos, overrides: overrides)
    advantage_ctr = 0
    advantage_ctr += 1 if !advantages.empty?
    advantage_ctr -= 1 if !disadvantages.empty?

    [advantage_ctr, [advantages, disadvantages]]
  end

  # Compute all advantages and disadvantages
  # @param battle [Natural20::Battle]
  # @param source [Natural20::Entity]
  # @param target [Natural20::Entity]
  # @option weapon type [String]
  # @return [Array]
  def compute_advantages_and_disadvantages(battle, source, target, weapon, source_pos: nil, overrides: {})
    weapon = battle.session.load_weapon(weapon) if weapon.is_a?(String) || weapon.is_a?(Symbol)
    advantage = overrides.fetch(:advantage, [])
    disadvantage = overrides.fetch(:disadvantage, [])

    if source.send(:has_effect?, :attack_advantage_modifier)
      advantage_mod, disadvantage_mod = source.send(:eval_effect, :attack_advantage_modifier, target: target)
      advantage += advantage_mod
      disadvantage += disadvantage_mod
    end
    disadvantage << :prone if source.prone?
    disadvantage << :squeezed if source.squeezed?
    disadvantage << :target_dodge if target.dodge?(battle)
    disadvantage << :armor_proficiency unless source.proficient_with_equipped_armor?
    advantage << :squeezed if target.squeezed?
    distract_helpers = battle ? battle.help_with(target).reject { |helper, _type| helper == source || !helper.conscious? || !battle.allies?(source, helper) } : {}
    advantage << :being_helped unless distract_helpers.empty?
   
    if weapon && weapon[:type] == 'ranged_attack' && battle.map
      disadvantage << :ranged_with_enemy_in_melee if battle.enemy_in_melee_range?(source, source_pos: source_pos)
      disadvantage << :target_is_prone_range if target.prone?
      disadvantage << :target_long_range if battle.map && weapon && weapon[:range] && battle.map.distance(source, target,
      entity_1_pos: source_pos) > weapon[:range]

    end

    if source.class_feature?('pack_tactics') && battle.ally_within_enemey_melee_range?(source, target,
                                                                                       source_pos: source_pos)
      advantage << :pack_tactics
    end

    if weapon && weapon[:properties]&.include?('heavy') && source.size == :small
      disadvantage << :small_creature_using_heavy
    end
    advantage << :target_is_prone if weapon && weapon[:type] == 'melee_attack' && target.prone?

    advantage << :unseen_attacker if battle && battle.map && !battle.can_see?(target, source, entity_2_pos: source_pos)
    disadvantage << :invisible_attacker if battle && battle.map && !battle.can_see?(source, target, entity_1_pos: source_pos)
    [advantage, disadvantage]
  end

  # Calculates weapon damage roll
  # @param entity [Natural20::Entity]
  # @param weapon [Hash] weapon descriptor
  # @param second_hand [Boolean] Second hand to be used for two weapon fighting
  # @return [String]
  def damage_modifier(entity, weapon, second_hand: false)
    damage_mod = entity.attack_ability_mod(weapon)

    damage_mod = [damage_mod, 0].min if second_hand && !entity.class_feature?('two_weapon_fighting')

    # compute damage roll using versatile weapon property
    damage_roll = if weapon[:properties]&.include?('versatile') && entity.used_hand_slots <= 1.0
                    weapon[:damage_2]
                  else
                    weapon[:damage]
                  end

    # duelist class feature
    if entity.class_feature?('dueling') && weapon[:type] == 'melee_attack' && entity.used_hand_slots(weapon_only: true) <= 1.0
      damage_mod += 2
    end

    "#{damage_roll}#{damage_mod >= 0 ? "+#{damage_mod}" : damage_mod}"
  end
end
