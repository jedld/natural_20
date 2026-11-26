# typed: true
class AttackAction < Natural20::Action
  include Natural20::Cover
  include Natural20::Weapons
  include Natural20::AttackHelper
  extend Natural20::ActionDamage

  attr_accessor :target, :using, :npc_action, :as_reaction, :thrown, :second_hand, :knock_unconscious, :grapple_instead
  attr_reader :advantage_mod

  # @param entity [Natural20::Entity]
  # @param battle [Natural20::Battle]
  # @return [Boolean]
  def self.can?(entity, battle, options = {})
    return entity.total_reactions(battle).positive? if battle && options[:opportunity_attack]

    battle.nil? || entity.total_actions(battle).positive? || entity.multiattack?(
      battle, options[:npc_action]
    )
  end

  def to_s
    @action_type.to_s.humanize
  end

  def to_h
    {
      action_type: @action_type,
      target: @target&.entity_uid,
      using: @using,
      grapple_instead: !!grapple_instead,
      npc_action: @npc_action,
      as_reaction: @as_reaction,
      thrown: @thrown,
      second_hand: @second_hand
    }
  end

  def label
    if @npc_action
      t('action.npc_action', name: @action_type.to_s.humanize, action_name: npc_action[:name])
    else
      weapon = session.load_weapon(@opts[:using] || @using)
      attack_mod = @source.attack_roll_mod(weapon)

      i18n_token = thrown ? 'action.attack_action_throw' : 'action.attack_action'

      t(i18n_token, name: @action_type.to_s.humanize, weapon_name: weapon[:name], mod: attack_mod >= 0 ? "+#{attack_mod}" : attack_mod,
                    dmg: damage_modifier(@source, weapon, second_hand: second_hand))
    end
  end

  def ranged_attack?
    weapon = get_attack_info(@opts || {})
    weapon[:type] == 'ranged_attack'
  end

  # True for melee attacks eligible for the 5e knockout rule.
  # Ranged and thrown attacks cannot knock a creature out. The flag may
  # still be set by the UI; resolve ignores it unless this is true.
  def can_knock_unconscious?
    return false if @thrown

    begin
      !ranged_attack?
    rescue StandardError
      false
    end
  end

  def unarmed?
    weapon = get_attack_info(@opts)
    weapon[:properties]&.include?('unarmed')
  end

  def build_map
    OpenStruct.new({
                     action: self,
                     param: [
                       {
                         type: :select_target,
                         num: 1,
                         weapon: using
                       }
                     ],
                     next: lambda { |target|
                       self.target = target
                       OpenStruct.new({
                                        param: [
                                          { type: :select_weapon }
                                        ],
                                        next: lambda { |weapon|
                                                self.using = weapon
                                                OpenStruct.new({
                                                                 param: nil,
                                                                 next: -> { self }
                                                               })
                                              }
                                      })
                     }
                   })
  end

  def self.build(session, source)
    action = AttackAction.new(session, source, :attack)
    action.build_map
  end

  # @param battle [Natural20::Battle]
  def self.apply!(battle, item)
    transaction do

      if item[:flavor]
        Natural20::EventManager.received_event({ event: :flavor, source: item[:source], target: item[:target],
                                                text: item[:flavor] })
      end
      case (item[:type])
      when :prone
        txn(item[:source], :prone!)
      when :damage
        # no_damage attacks (e.g. a vampire's charm) still consume the action
        # but never deal weapon damage.
        damage_event(item, battle) unless item[:npc_action].is_a?(Hash) && item[:npc_action][:no_damage]
        consume_resource(battle, item)
      when :additional_damage
        damage_event(item, battle)
        applied = item[:applied_damage].to_i
        if item[:life_drain] && applied.positive? && !item[:target].object?
          Natural20::EventManager.received_event({ event: :life_drain, source: item[:source],
                                                   target: item[:target], value: applied })
          Natural20::MonsterTraits.reduce_max_hp(item[:target], applied, battle)
          item[:source].heal!(applied) unless item[:source].dead?
        end
      when :grapple_on_hit
        target = item[:target]
        unless target.dead?
          target.grappled_by!(item[:source])
          if item[:escape_dc]
            dcs = (target.attributes[:grapple_escape_dcs] ||= {})
            dcs[item[:source].entity_uid] = item[:escape_dc].to_i
          end
          Natural20::EventManager.received_event({ event: :grappled_on_hit, source: item[:source],
                                                   target: target, escape_dc: item[:escape_dc] || '-',
                                                   damage_type: item[:damage_type] || 'weapon' })
        end
      when :charmed
        context = item[:context] || {}
        Natural20::MonsterTraits.apply_charm(item[:source], context[:source],
                                             save_dc: context[:save_dc], duration: context[:duration])
      when :miss
        consume_resource(battle, item)
        Natural20::EventManager.received_event({ attack_roll: item[:attack_roll],
                                                attack_name: item[:attack_name],
                                                attack_thrown: item[:thrown],
                                                advantage_mod: item[:advantage_mod],
                                                as_reaction: !!item[:as_reaction],
                                                adv_info: item[:adv_info],
                                                source: item[:source], target: item[:target], event: :miss })
      end
    end
  end

  # @param battle [Natural20::Battle]
  # @param item [Hash]
  def self.consume_resource(battle, item)
    # handle ammo
    txn(item[:source], :deduct_item, [item[:ammo], 1]) if item[:ammo]

    # hanle thrown items
    if item[:thrown]
      if item[:source].item_count(item[:weapon]).positive?
        txn(item[:source], :deduct_item, [item[:weapon], 1])
      else
        txn(item[:source], :unequip, [item[:weapon], {transfer_inventory: false}])
      end

      if item[:type] == :damage
        txn(item[:target], :add_item, [item[:weapon]])
      else
        ground_pos = item[:battle].map.entity_or_object_pos(item[:target])
        ground_object = item[:battle].map.objects_at(*ground_pos).detect { |o| o.is_a?(ItemLibrary::Ground) }
        ground_object&.add_item(item[:weapon])
      end
    end

    if item[:as_reaction]
      battle.consume(item[:source], :reaction)
    elsif item[:second_hand]
      battle.consume(item[:source], :bonus_action)
    else
      battle.consume(item[:source], :action)
    end

    item[:source].break_stealth!(battle)

    # handle two-weapon fighting
    weapon = battle.session.load_weapon(item[:weapon]) if item[:weapon]

    if weapon && weapon[:properties]&.include?('light') && !battle.two_weapon_attack?(item[:source]) && !item[:second_hand]
      battle.entity_state_for(item[:source])[:two_weapon] = item[:weapon]
    elsif battle.entity_state_for(item[:source])
      battle.entity_state_for(item[:source])[:two_weapon] = nil
    end

    # handle multiattacks
    if battle.entity_state_for(item[:source])
      state = battle.entity_state_for(item[:source])
      attack_name = item[:attack_name]
      narrowed = false
      if attack_name && state[:multiattack_combos]&.any? &&
         item[:npc_action].is_a?(Hash) && item[:npc_action][:multiattack_group] &&
         !item[:as_reaction] && !item[:second_hand]
        Multiattack.narrow_multiattack_groups(state, attack_name)
        narrowed = true
        item[:source].clear_multiattack!(battle) unless state[:multiattack].values.any?
      end
      unless narrowed
        state[:multiattack]&.each do |_group, attacks|
          if attacks.include?(attack_name)
            attacks.delete(attack_name)
            item[:source].clear_multiattack!(battle) if attacks.empty?
          end
        end
      end
    end

    # dismiss help actions
    battle.dismiss_help_for(item[:target])
  end

  def with_advantage?
    @advantage_mod.positive?
  end

  def with_disadvantage?
    @advantage_mod.negative?
  end

  def compute_hit_probability(battle, opts = {})
    weapon, _, attack_mod, _, _ = get_weapon_info(opts)
    advantage_mod, adv_info = target_advantage_condition(battle, @source, target, weapon)
    target_ac, _cover_ac = effective_ac(battle, target)
    Natural20::DieRoll.roll("1d20+#{attack_mod}", advantage: advantage_mod > 0, disadvantage: advantage_mod < 0).prob(target_ac)
  end

  def avg_damage(battle, opts = {})
    _, _, _, damage_roll, _ = get_weapon_info(opts)
    Natural20::DieRoll.roll(damage_roll).expected
  end

  # Build the attack roll information
  # @param session [Natural20::Session]
  # @param map [Natural20::BattleMap]
  # @option opts battle [Natural20::Battle]
  # @option opts target [Natural20::Entity]
  def resolve(_session, map, opts = {})
    @result.clear
    battle = opts[:battle]
    target = opts[:target] || @target
    raise 'target is a required option for :attack' if target.nil?
    sneak_attack_roll = nil

    weapon, attack_name, attack_mod, damage_roll, ammo_type = get_weapon_info(opts)

    force_hit = !!(weapon && weapon[:force_hit])
    no_damage = !!(weapon && weapon[:no_damage])

    # DnD 5e advantage/disadvantage checks
    if force_hit
      # Forced hits (e.g. a vampire's charm): no attack roll.
      @advantage_mod = 0
      adv_info = [[], []]
    else
      @advantage_mod, adv_info = target_advantage_condition(battle, @source, target, weapon)

      # determine eligibility for the 'Protection' fighting style
      evaluate_feature_protection(battle, map, target, adv_info) if map
    end

    # perform the dice rolls
    attack_roll = nil
    unless force_hit
      attack_roll = Natural20::DieRoll.roll("1d20+#{attack_mod}", disadvantage: with_disadvantage?,
                                                                    advantage: with_advantage?,
                                                                    description: t('dice_roll.attack'), entity: @source, battle: battle)

      @source.send(:resolve_trigger, :attack_resolved, target: target)

      # handle the lucky feat
      attack_roll = attack_roll.reroll(lucky: true) if @source.class_feature?('lucky') && attack_roll.nat_1?
      after_attack_roll_hook(battle, target, source, attack_roll, effective_ac(battle, target).first)
    end
    target_ac, _cover_ac = effective_ac(battle, target)

    # 5e: a melee attack against an unconscious creature is an automatic
    # critical hit (the creature is helpless at melee range).
    auto_crit = target.unconscious? && weapon[:type] != 'ranged_attack' && !thrown &&
                (battle.nil? || battle.map.distance(@source, target) * battle.map.feet_per_grid <= 5)
    crit = !attack_roll.nil? && (attack_roll.nat_20? || auto_crit)

    if @source.class_feature?('sneak_attack') && (weapon[:properties]&.include?('finesse') || weapon[:type] == 'ranged_attack') && (with_advantage? || (battle && battle.enemy_in_melee_range?(
      target, [@source]
    )))
      sneak_attack_roll = Natural20::DieRoll.roll(@source.sneak_attack_level, crit: crit,
                                                                              description: t('dice_roll.sneak_attack'), entity: @source, battle: battle)
    end

    damage = if grapple_instead || no_damage || damage_roll.nil?
               # grappling (or a no-damage effect) deals no weapon damage
               Natural20::DieRoll.new([0], 0)
             else
               Natural20::DieRoll.roll(damage_roll, crit: crit, description: t('dice_roll.damage'),
                                                 entity: @source, battle: battle)
             end

    if @source.class_feature?('great_weapon_fighting') && (weapon[:properties]&.include?('two_handed') || (weapon[:properties]&.include?('versatile') && entity.used_hand_slots <= 1.0))
      damage.rolls.map do |roll|
        if [1, 2].include?(roll)
          r = Natural20::DieRoll.roll("1d#{damage.die_sides}", description: t('dice_roll.great_weapon_fighting_reroll'),
                                                               entity: @source, battle: battle)
          Natural20::EventManager.received_event({ roll: r, prev_roll: roll,
                                                   source: item[:source], event: :great_weapon_fighting_roll })
          r.result
        else
          roll
        end
      end
    end

    # apply weapon bonus attacks
    damage = check_weapon_bonuses(battle, weapon, damage, attack_roll)

    cover_ac_adjustments = 0
    hit = if force_hit
            true
          elsif attack_roll.nat_20?
            true
          elsif attack_roll.nat_1?
            false
          else
            target_ac, cover_ac_adjustments = effective_ac(battle, target)
            attack_roll.result >= target_ac
          end

    if hit
      hit_state = {}
      @result << {
        source: @source,
        target: target,
        type: :damage,
        thrown: thrown,
        weapon: using,
        battle: battle,
        advantage_mod: @advantage_mod,
        damage_roll: damage_roll,
        attack_name: attack_name,
        attack_roll: attack_roll,
        sneak_attack: sneak_attack_roll,
        target_ac: target.armor_class,
        cover_ac: cover_ac_adjustments,
        adv_info: adv_info,
        hit?: hit,
        critical: crit,
        damage_type: weapon[:damage_type],
        damage: damage,
        ammo: ammo_type,
        as_reaction: !!as_reaction,
        second_hand: second_hand,
        npc_action: npc_action,
        knock_unconscious: !!knock_unconscious && can_knock_unconscious?,
        _hit_state: hit_state
      }
      # NPC attack riders (additional_damage): same hit instance, separate
      # damage type (resistances/vulnerabilities apply per rider).
      grapple = @grapple_instead ? Natural20::MonsterTraits.grapple_instead_config(weapon) : nil
      if grapple
        @result << {
          source: @source,
          target: target,
          type: :grapple_on_hit,
          battle: battle,
          escape_dc: grapple[:escape_dc],
          damage_type: weapon[:damage_type]
        }
      end
      unless weapon[:additional_damage].blank?
        weapon[:additional_damage].each do |rider|
          @result << {
            source: @source,
            target: target,
            type: :additional_damage,
            thrown: thrown,
            weapon: using,
            battle: battle,
            attack_name: attack_name,
            attack_roll: attack_roll,
            critical: crit,
            damage_type: rider[:damage_type],
            damage: Natural20::DieRoll.roll(rider[:damage_die], crit: crit,
                                            description: t('dice_roll.damage'), entity: @source, battle: battle),
            as_reaction: !!as_reaction,
            npc_action: npc_action,
            life_drain: !!rider[:life_drain],
            _hit_state: hit_state
          }
        end
      end
      unless weapon[:on_hit].blank?
        weapon[:on_hit].each do |effect|
          next if effect[:if] && !@source.eval_if(effect[:if], weapon: weapon, target: target)

          if effect[:save_dc]
            save_type, dc = effect[:save_dc].split(':')
            raise 'invalid values: save_dc should be of the form <save>:<dc>' if save_type.blank? || dc.blank?
            raise 'invalid save type' unless Natural20::Entity::ATTRIBUTE_TYPES.include?(save_type)

            save_roll = target.saving_throw!(save_type, battle: battle)
            if save_roll.result >= dc.to_i
              if effect[:success]
                @result << target.apply_effect(effect[:success], battle: battle,
                                                                 flavor: effect[:flavor_success])
                attach_on_hit_context(@result.last, effect)
              end
            elsif effect[:fail]
              @result << target.apply_effect(effect[:fail], battle: battle, flavor: effect[:flavor_fail])
              attach_on_hit_context(@result.last, effect)
            end
          else
            target.apply_effect(effect[:effect])
          end
        end
      end
    else
      @result << {
        attack_name: attack_name,
        source: @source,
        target: target,
        weapon: using,
        battle: battle,
        thrown: thrown,
        type: :miss,
        advantage_mod: @advantage_mod,
        adv_info: adv_info,
        second_hand: second_hand,
        damage_roll: damage_roll,
        attack_roll: attack_roll,
        as_reaction: !!as_reaction,
        target_ac: target.armor_class,
        cover_ac: cover_ac_adjustments,
        ammo: ammo_type,
        npc_action: npc_action
      }
    end

    self
  end

  def get_attack_info(opts = {})
    npc_action = opts[:npc_action] || @npc_action

    using = opts[:using] || @using
    raise 'using or npc_action is a required option for :attack' if using.nil? && npc_action.nil?

    npc_action = @source.npc_actions.detect { |a| a[:name].downcase == using.downcase } if @source.npc? && using

    if @source.npc?
      if npc_action.nil?
        npc_action = @source.properties[actions].detect do |action|
          action[:name].downcase == using.to_s.downcase
        end
      end
      weapon = npc_action
    else
      weapon = session.load_weapon(using.to_sym)
    end
  end

  def get_weapon_info(opts)
    npc_action = opts[:npc_action] || @npc_action

    using = opts[:using] || @using
    raise 'using or npc_action is a required option for :attack' if using.nil? && npc_action.nil?

    attack_name = nil
    damage_roll = nil
    ammo_type = nil

    npc_action = @source.npc_actions.detect { |a| a[:name].downcase == using.downcase } if @source.npc? && using

    if @source.npc?
      if npc_action.nil?
        npc_action = @source.properties[actions].detect do |action|
          action[:name].downcase == using.to_s.downcase
        end
      end
      weapon = npc_action
      attack_name = npc_action[:name]
      attack_mod = npc_action[:attack]
      damage_roll = npc_action[:damage_die]
      ammo_type = npc_action[:ammo]
    else
      weapon = session.load_weapon(using.to_sym)
      attack_name = weapon[:name]
      ammo_type = weapon[:ammo]
      attack_mod = @source.attack_roll_mod(weapon)
      damage_roll = damage_modifier(@source, weapon, second_hand: second_hand)
    end

    [weapon, attack_name, attack_mod, damage_roll, ammo_type]
  end

  # Validation: NPC attacks with target_if / target_creature_types keys and
  # charmed creatures attacking their charmer.
  def validate(battle_map = nil, target: nil, battle: nil)
    @errors.clear
    target ||= @target
    return if target.nil? || !target.respond_to?(:entity_uid)

    issue = Natural20::MonsterTraits.attack_target_issue(
      @source, target, npc_action.is_a?(Hash) ? npc_action : nil
    )
    @errors << t(issue) if issue
  end

  protected

  # Carry the on_hit save/attacker context on status effect result items so
  # apply! can rebuild source-linked effects (e.g. a vampire's Charm).
  def attach_on_hit_context(item, effect)
    return if item.nil?

    item[:context] = {
      source: @source,
      save_dc: effect[:save_dc],
      duration: effect[:duration]
    }
  end

  # determine eligibility for the 'Protection' fighting style
  def evaluate_feature_protection(battle, map, target, adv_info)
    melee_sqaures = target.melee_squares(map, adjacent_only: true)
    melee_sqaures.each do |pos|
      entity = map.entity_at(*pos)
      next if entity == @source
      next if entity == target
      next unless entity

      next unless entity.class_feature?('protection') && entity.shield_equipped? && entity.has_reaction?(battle)

      controller = battle.controller_for(entity)
      if controller.respond_to?(:reaction) && !controller.reaction(:feature_protection, target: target,
                                                                                        source: entity, attacker: @source)
        next
      end

      Natural20::EventManager.received_event(event: :feature_protection, target: target, source: entity,
                                             attacker: @source)
      _advantage, disadvantage = adv_info
      disadvantage << :protection
      @advantage_mod = -1
      battle.consume(entity, :reaction)
    end
  end

  def check_weapon_bonuses(battle, weapon, damage_roll, attack_roll)
    if weapon.dig(:bonus, :additional, :restriction) == 'nat20_attack' && attack_roll.nat_20?
      damage_roll += Natural20::DieRoll.roll(weapon.dig(:bonus, :additional, :die),
                                             description: t('dice_roll.special_weapon_damage'), entity: @source, battle: battle)
    end

    damage_roll
  end
end

class TwoWeaponAttackAction < AttackAction
  # @param entity [Natural20::Entity]
  # @param battle [Natural20::Battle]
  def self.can?(entity, battle, options = {})
    battle.nil? || (entity.total_bonus_actions(battle).positive? && battle.two_weapon_attack?(entity) && (options[:weapon] != battle.first_hand_weapon(entity) || entity.equipped_weapons.select do |a|
      a.to_s == battle.first_hand_weapon(entity)
    end.size >= 2))
  end

  def second_hand
    true
  end

  def label
    "Bonus Action -> #{super}"
  end

  def self.apply!(battle, item); end
end
