class ShoveAction < Natural20::Action
  include Natural20::ActionDamage

  # Unarmed / natural reach. Weapon Reach does not extend shove (Sage Advice).
  SHOVE_REACH_FT = 5

  attr_accessor :target, :knock_prone

  def initialize(session, source, action_type, opts = {})
    super
    # Default matches the action button: shove = knock prone, push = 5 ft away.
    @knock_prone = action_type.to_sym != :push
  end

  def self.can?(entity, battle, _options = {})
    (battle.nil? || entity.total_actions(battle).positive?)
  end

  def shove_reach_ft
    props = @source.properties || {}
    value = props[:natural_reach] || props[:shove_reach]
    return [5, value.to_i].max unless value.nil?

    SHOVE_REACH_FT
  end

  def validate(battle_map = nil, target: nil)
    target ||= @target
    @errors << "target is a required option for :attack" if target.nil?
    return if target.nil?

    @errors << t('validation.targeting.self') if target.equal?(@source)
    @errors << t("validation.shove.invalid_target_size") if (target.size_identifier - @source.size_identifier) > 1
    if battle_map
      distance_ft = battle_map.distance(@source, target) * (battle_map.feet_per_grid || 5)
      if distance_ft > shove_reach_ft
        @errors << t('validation.targeting.out_of_range', distance_ft: distance_ft, range_ft: shove_reach_ft)
      end
    end
  end

  def to_s
    @action_type.to_s.humanize
  end

  def build_map
    OpenStruct.new({
                     action: self,
                     param: [
                       {
                         type: :select_target,
                         range: 5,
                         target_types: %i[enemies],
                         num: 1,
                       },
                     ],
                     next: lambda { |target|
                       self.target = target
                       OpenStruct.new({
                                        param: nil,
                                        next: -> { self },
                                      })
                     },
                   })
  end

  def self.build(session, source)
    action = new(session, source, self == PushAction ? :push : :shove)
    action.build_map
  end

  # Build the attack roll information
  # @param session [Natural20::Session]
  # @param map [Natural20::BattleMap]
  # @option opts battle [Natural20::Battle]
  # @option opts target [Natural20::Entity]
  def resolve(_session, map, opts = {})
    target = opts[:target] || @target
    battle = opts[:battle]
    raise "target is a required option for :attack" if target.nil?

    return if (target.size_identifier - @source.size_identifier) > 1

    if map && (map.distance(@source, target) * (map.feet_per_grid || 5)) > shove_reach_ft
      return
    end

    strength_roll = nil
    contested_roll = nil
    shove_success = false
    if target.incapacitated?
      shove_success = true
    else
      strength_roll = @source.athletics_check!(battle)
      athletics_stats = (target.athletics_proficient? ? target.proficiency_bonus : 0) + target.str_mod
      acrobatics_stats = (target.acrobatics_proficient? ? target.proficiency_bonus : 0) + target.dex_mod

      contested_roll = if athletics_stats > acrobatics_stats
          target.athletics_check!(battle,
                                   description: t("die_roll.contest"))
        else
          target.acrobatics_check!(
            opts[:battle], description: t("die_roll.contest"),
          )
        end
      # Contests: a tie leaves the situation unchanged (defender wins).
      shove_success = strength_roll.result > contested_roll.result
    end

    shove_loc = nil
    additional_effects = []
    if shove_success && !knock_prone
      source_pos = map&.entity_or_object_pos(@source)
      target_pos = map&.entity_or_object_pos(target)
      if source_pos && target_pos
        begin
          shove_loc = target.push_from(map, *source_pos)
        rescue StandardError
          shove_loc = nil
        end
        shove_loc = nil if shove_loc == target_pos
        if shove_loc
          trigger_results = map.area_trigger!(target, shove_loc, false)
          additional_effects += trigger_results
        end
      end
    end
    @result = if shove_success
        [{
          source: @source,
          target: target,
          type: :shove,
          success: true,
          battle: battle,
          shove_loc: shove_loc,
          knock_prone: knock_prone,
          source_roll: strength_roll,
          target_roll: contested_roll,
        }] + additional_effects
      else
        [{
          source: @source,
          target: target,
          type: :shove,
          success: false,
          battle: battle,
          knock_prone: knock_prone,
          source_roll: strength_roll,
          target_roll: contested_roll,
        }]
      end
  end

  def self.apply!(battle, item)
    case (item[:type])
    when :shove
      if item[:success]
        if item[:knock_prone]
          item[:target].prone!
        elsif item[:shove_loc]
          item[:battle].map.move_to!(item[:target], *item[:shove_loc], battle)
        end

        Natural20::EventManager.received_event(event: :shove_success,
                                               knock_prone: item[:knock_prone],
                                               target: item[:target], source: item[:source],
                                               source_roll: item[:source_roll],
                                               target_roll: item[:target_roll])
      else
        Natural20::EventManager.received_event(event: :shove_failure,
                                               target: item[:target], source: item[:source],
                                               source_roll: item[:source_roll],
                                               target_roll: item[:target_roll])
      end

      battle.entity_state_for(item[:source])[:action] -= 1
    end
  end
end

class PushAction < ShoveAction
end
