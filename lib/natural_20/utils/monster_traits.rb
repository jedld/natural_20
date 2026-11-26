# typed: strict
# SRD monster traits: Legendary Resistance, Regeneration and Undead Fortitude.
#
# NPC YAML keys (all optional):
#
#   legendary_resistance: 3          # uses per long rest
#   legendary_resistance_policy:     # when to burn a use on a concentration check
#     concentration: auto            # auto | always | never
#     concentration_min_level: 3     # auto: only protect spells of this level or higher
#     concentration_reserve: 1       # auto: uses always kept back for real saves
#     concentration_per_round: 1     # auto: max concentration rescues per round
#   magic_resistance: true           # advantage on saving throws against spells/magical effects
#   undead_fortitude: true           # once per rest, stay at 1 HP when reduced to 0
#   regeneration:
#     hp: 20                         # regained at the start of the creature's turn
#     suppressed_by: [radiant]       # damage types that stop it at the next turn start
#     blocked_by: [sunlight]         # environment blockers
#   misty_escape:                    # at 0 HP turn to mist instead of dying
#     blocked_by: [sunlight, running_water]
#     recovery_seconds: 3600         # HP returns to 1 after this much game time
#
# NPC `actions` entries also support `target_if` / `target_creature_types`
# (validated by `attack_target_issue`), `force_hit`, `no_damage`,
# `grapple_instead: {escape_dc: N}` and `life_drain: true` riders.
#
# A creature is *in sunlight* when it has the :in_sunlight status or its map
# sets `sunlight: true`.
module Natural20
  module MonsterTraits
    DEFAULT_LEGENDARY_RESISTANCE_USES = 3

    MIST_FORM_STATUS = :mist_form
    DEFAULT_CHARM_SECONDS = 86_400

    DEFAULT_LEGENDARY_RESISTANCE_POLICY = {
      concentration: 'auto',
      concentration_min_level: 3,
      concentration_reserve: 1,
      concentration_per_round: 1
    }.freeze

    class << self
      # ------------------------------------------------------------------
      # Environment
      # ------------------------------------------------------------------

      def in_sunlight?(entity, battle = nil)
        return true if entity.statuses.include?(:in_sunlight)

        current_map = battle&.map
        setting = current_map.try(:properties)&.[](:sunlight)
        setting == true
      end

      # A creature is *in running water* when it has the :in_running_water
      # status or its map sets `running_water: true`.
      def in_running_water?(entity, battle = nil)
        return true if entity.statuses.include?(:in_running_water)

        current_map = battle&.map
        setting = current_map.try(:properties)&.[](:running_water)
        setting == true
      end

      def _blocked(entity, blockers, battle = nil)
        (blockers || []).each do |blocker|
          case blocker.to_s
          when 'sunlight'
            return 'sunlight' if in_sunlight?(entity, battle)
          when 'running_water'
            return 'running_water' if in_running_water?(entity, battle)
          end
        end
        nil
      end

      # ------------------------------------------------------------------
      # Legendary Resistance
      # ------------------------------------------------------------------

      def legendary_resistance_max(entity)
        value = entity.properties[:legendary_resistance]
        return value.to_i.clamp(0, 999) if value && value != true && value != false
        return DEFAULT_LEGENDARY_RESISTANCE_USES if value == true

        0
      end

      def legendary_resistance_remaining(entity)
        maximum = legendary_resistance_max(entity)
        used = entity.attributes[:legendary_resistance_used].to_i
        [0, maximum - used].max
      end

      def reset_legendary_resistance(entity)
        entity.attributes[:legendary_resistance_used] = 0
      end

      def legendary_resistance_policy(entity)
        DEFAULT_LEGENDARY_RESISTANCE_POLICY.merge(
          (entity.properties[:legendary_resistance_policy] || {})
        )
      end

      def _effect_spell_level(effect)
        props = effect.try(:properties)
        return props[:level].to_i if props.is_a?(Hash) && !props[:level].nil?

        0
      end

      def _effect_targets(effect)
        target = effect.try(:action)&.target
        members = target.is_a?(Array) ? target : [target]
        members.compact
      end

      def _affects_enemy?(entity, effect, battle)
        targets = _effect_targets(effect)
        return true if targets.empty? || battle.nil?

        targets.each do |t|
          next if t == entity
          return true unless battle.allies?(entity, t) || t.dead?
        end
        false
      end

      def _concentration_uses_this_round(entity, battle)
        record = entity.attributes[:legendary_resistance_concentration] || {}
        return 0 if record[:round] != battle&.round

        record[:count].to_i
      end

      def _note_concentration_use(entity, battle)
        return if battle.nil?

        count = _concentration_uses_this_round(entity, battle) + 1
        entity.attributes[:legendary_resistance_concentration] = { round: battle.round, count: count }
      end

      # Whether a concentration check on +effect+ deserves a Legendary
      # Resistance use. Burning a limited daily pool to keep a minor buff
      # up is a waste.
      def worth_resisting_concentration?(entity, effect, battle = nil)
        policy = legendary_resistance_policy(entity)
        mode = policy[:concentration].to_s.downcase
        return true if mode == 'always'
        return false if mode == 'never'

        reserve = policy[:concentration_reserve].to_i
        min_level = policy[:concentration_min_level].to_i
        return false if legendary_resistance_remaining(entity) <= reserve

        per_round = policy[:concentration_per_round].to_i
        if per_round >= 0 && battle && _concentration_uses_this_round(entity, battle) >= per_round
          return false
        end

        return false if effect.nil? || _effect_spell_level(effect) < min_level

        _affects_enemy?(entity, effect, battle)
      end

      # Turn a failed save into a success by spending a Legendary
      # Resistance use. Returns the (possibly replaced) roll.
      # Saves against effects always use it when available; concentration
      # checks (+concentration+ = the effect at stake) follow the policy.
      def try_legendary_resistance(entity, save_roll, dc, save_type, battle: nil, concentration: nil)
        return save_roll if dc.nil? || save_roll.result >= dc
        return save_roll if legendary_resistance_remaining(entity) <= 0
        return save_roll if entity.respond_to?(:conscious?) && !entity.conscious?

        if !concentration.nil? && !worth_resisting_concentration?(entity, concentration, battle)
          return save_roll
        end

        entity.attributes[:legendary_resistance_used] = entity.attributes[:legendary_resistance_used].to_i + 1
        _note_concentration_use(entity, battle) unless concentration.nil?
        Natural20::EventManager.received_event({ source: entity, event: :legendary_resistance,
                                                 save: save_type, dc: dc,
                                                 concentration: !concentration.nil? })
        Natural20::DieRoll.new([dc], 0, 20)
      end

      # ------------------------------------------------------------------
      # Regeneration
      # ------------------------------------------------------------------

      def regeneration_config(entity)
        config = entity.properties[:regeneration]
        return nil if config.blank?
        return { hp: config.to_i } unless config.is_a?(Hash)

        config
      end

      # Note damage that suppresses regeneration at the next turn start.
      def note_damage_for_regeneration(entity, damage_type)
        config = regeneration_config(entity)
        return if config.blank?

        suppressed_by = (config[:suppressed_by] || []).map(&:to_s)
        return unless damage_type && suppressed_by.include?(damage_type.to_s)

        entity.attributes[:regeneration_suppressed] = damage_type.to_s
      end

      # Regain hit points at the start of the creature's turn. Returns the
      # amount regained (0 when suppressed/blocked).
      def apply_regeneration(entity, battle = nil)
        config = regeneration_config(entity)
        return 0 if config.blank?
        return 0 if entity.dead?

        blocked = _blocked(entity, config[:blocked_by], battle)
        if blocked
          Natural20::EventManager.received_event({ source: entity, event: :regeneration_blocked,
                                                   reason: "in #{blocked}" })
          return 0
        end

        suppressed = entity.attributes[:regeneration_suppressed]
        if suppressed
          entity.attributes[:regeneration_suppressed] = nil
          Natural20::EventManager.received_event({ source: entity, event: :regeneration_blocked,
                                                   reason: "took #{suppressed} damage" })
          return 0
        end

        hp = entity.hp
        return 0 if hp.nil? || hp >= entity.max_hp

        regained = [config[:hp].to_i, entity.max_hp - hp].min
        entity.heal!(regained)
        Natural20::EventManager.received_event({ source: entity, event: :regeneration, value: regained })
        regained
      end

      # ------------------------------------------------------------------
      # Misty Escape
      # ------------------------------------------------------------------

      # YAML:
      #   misty_escape:
      #     blocked_by: [sunlight, running_water]
      #     recovery_seconds: 3600
      def misty_escape_config(entity)
        config = entity.properties[:misty_escape]
        return nil unless config

        config = {} if config == true
        return nil unless config.is_a?(Hash)

        {
          blocked_by: (config[:blocked_by] || %w[sunlight running_water]).map(&:to_s),
          coffin: config[:coffin],
          recovery_seconds: (config[:recovery_seconds] || 3600).to_i
        }
      end

      def in_mist_form?(entity)
        entity.statuses.include?(MIST_FORM_STATUS)
      end

      # Called when +entity+ drops to 0 HP. Returns true when the trait handled
      # it (turned to mist, or was destroyed because it could not transform).
      def try_misty_escape(entity, battle: nil, session: nil)
        config = misty_escape_config(entity)
        return false if config.nil? || in_mist_form?(entity) || entity.dead?

        session ||= entity.session
        blocked = _blocked(entity, config[:blocked_by], battle)
        if blocked
          Natural20::EventManager.received_event({ source: entity, event: :misty_escape_failed,
                                                   reason: blocked })
          entity.dead!
          return true
        end

        entity.hp = 0
        entity.concentration = nil if entity.respond_to?(:concentration=)
        entity.statuses.add(MIST_FORM_STATUS)
        %i[unconscious prone stable].each { |s| entity.statuses.delete(s) }

        # Grapples cannot be kept while in mist form.
        entity.grapples.dup.each { |grappler| Natural20::Grappling.release(grappler, entity, battle) }
        entity.grappling_targets.dup.each { |target| Natural20::Grappling.release(entity, target, battle) }

        battle.remove(entity) if battle && battle.entity_state_for(entity)
        current_map = battle&.map
        current_map.remove(entity, battle: battle) if current_map && current_map.entity_or_object_pos(entity)

        game_time = session ? session.game_time.to_i : 0
        entity.attributes[:misty_escape] = {
          state: 'coffin',
          recover_at: game_time + config[:recovery_seconds]
        }
        Natural20::EventManager.received_event({ source: entity, event: :misty_escape, coffin_map: nil })
        true
      end

      # Advance a creature recovering from Misty Escape. Returns true once it
      # has regained its first hit point.
      def tick_misty_escape(entity, game_time)
        state = entity.attributes[:misty_escape]
        return false unless state.is_a?(Hash)
        return false if entity.dead?
        return false if game_time < state[:recover_at].to_i

        entity.attributes.delete(:misty_escape)
        [MIST_FORM_STATUS, :paralyzed, :incapacitated].each { |s| entity.statuses.delete(s) }
        entity.hp = [1, entity.hp.to_i].max
        Natural20::EventManager.received_event({ source: entity, event: :misty_escape_recovered })
        true
      end

      # ------------------------------------------------------------------
      # Hit point maximum reduction (life drain)
      # ------------------------------------------------------------------

      def max_hp_reduction(entity)
        (entity.attributes[:max_hp_reduction] || 0).to_i
      end

      # Lower +entity+'s hit point maximum until it finishes a long rest.
      # Returns true when the reduction drops the maximum to 0 and kills it.
      def reduce_max_hp(entity, amount, battle = nil)
        amount = (amount || 0).to_i
        return false if amount <= 0 || entity.dead?

        entity.attributes[:max_hp_reduction] = max_hp_reduction(entity) + amount
        if entity.max_hp <= 0
          entity.hp = 0
          entity.dead!
          return true
        end
        entity.hp = entity.max_hp if entity.hp > entity.max_hp
        false
      end

      def clear_max_hp_reduction(entity)
        entity.attributes.delete(:max_hp_reduction)
      end

      # ------------------------------------------------------------------
      # Charmed (source-linked condition)
      # ------------------------------------------------------------------

      def _charm_table(entity)
        table = entity.attributes[:charmed_by]
        table.is_a?(Hash) ? table : {}
      end

      # Charmer uids currently holding +entity+; expired charms and charms
      # whose charmer has died are pruned.
      def active_charmers(entity)
        table = _charm_table(entity)
        return [] if table.empty?

        session = entity.session
        now = session ? session.game_time.to_i : 0
        table.keys.each do |uid|
          info = table[uid] || {}
          charmer = info[:charmer]
          table.delete(uid) if (!info[:until].nil? && now >= info[:until].to_i) || (charmer && charmer.dead?)
        end
        entity.attributes.delete(:charmed_by) if table.empty?
        table.keys
      end

      def _sync_charm_status(entity)
        if active_charmers(entity).any?
          entity.statuses.add(:charmed)
        else
          entity.statuses.delete(:charmed)
        end
      end

      def is_charmed_by?(entity, charmer)
        uid = charmer.respond_to?(:entity_uid) ? charmer.entity_uid : charmer
        !uid.nil? && active_charmers(entity).include?(uid)
      end

      # Validation key when +source+ is charmed by +target+ (PHB Charmed: no
      # attacks or harmful effects against the charmer).
      def charmed_by_target_issue(source, target)
        return nil if source.nil? || target.nil?
        return nil unless target.respond_to?(:entity_uid)

        'validation.attack.charmed_by_target' if is_charmed_by?(source, target)
      end

      # Charm +target+ unless immune. Returns true when the charm took hold.
      def apply_charm(target, charmer, save_dc: nil, duration: nil, repeat_save_when_harmed: true)
        return false if target.nil? || charmer.nil? || target.dead?
        return false if target.respond_to?(:immune_to_condition?) && target.immune_to_condition?(:charmed)

        save_type, dc = nil, nil
        if save_dc
          parts = save_dc.to_s.split(':')
          save_type = parts[0]
          dc = parts[1]
        end
        session = target.session
        now = session ? session.game_time.to_i : 0
        seconds = (duration.nil? ? DEFAULT_CHARM_SECONDS : duration).to_i
        table = _charm_table(target).dup
        table[charmer.entity_uid] = {
          until: seconds > 0 ? now + seconds : nil,
          save_type: save_type,
          dc: dc ? dc.to_i : nil,
          repeat_save_when_harmed: !!repeat_save_when_harmed,
          charmer: charmer
        }
        target.attributes[:charmed_by] = table
        _sync_charm_status(target)
        Natural20::EventManager.received_event({ source: charmer, target: target, event: :charmed })
        true
      end

      def end_charm(target, charmer_uid)
        table = _charm_table(target)
        return false unless table.key?(charmer_uid)

        table.delete(charmer_uid)
        target.attributes.delete(:charmed_by) if table.empty?
        _sync_charm_status(target)
        Natural20::EventManager.received_event({ source: charmer_uid, target: target, event: :charm_ended })
        true
      end

      def _harm_from_charmer_side?(charmer, attacker, battle)
        return false if attacker.nil? || charmer.nil?
        return true if attacker.equal?(charmer)
        return false if battle.nil?

        !battle.opposing?(attacker, charmer)
      rescue StandardError
        false
      end

      # Repeat the charm save when the charmer (or its companions) harms the target.
      def on_harmed_while_charmed(entity, attacker, battle = nil)
        return if attacker.nil? || attacker.equal?(entity)

        table = _charm_table(entity)
        active_charmers(entity).each do |uid|
          info = table[uid] || {}
          next unless info.fetch(:repeat_save_when_harmed, true)

          charmer = info[:charmer]
          next unless _harm_from_charmer_side?(charmer, attacker, battle)

          save_type, dc = info[:save_type], info[:dc]
          if save_type.nil? || dc.nil?
            end_charm(entity, uid)
            next
          end
          roll = entity.saving_throw!(save_type, battle: battle)
          end_charm(entity, uid) if roll.result >= dc.to_i
        end
      end

      # ------------------------------------------------------------------
      # NPC attack target restrictions and riders
      # ------------------------------------------------------------------

      def _target_condition(source, target, condition)
        condition = condition.to_s.strip.downcase
        return is_charmed_by?(target, source) if %w[willing charmed_by_source].include?(condition)
        return target.grapples.include?(source) if condition == 'grappled_by_source'
        return target.grappled? if condition == 'grappled'

        if %w[incapacitated restrained unconscious paralyzed stunned prone].include?(condition)
          return true if target.respond_to?("#{condition}?") && target.send("#{condition}?")

          return target.statuses.include?(condition.to_sym)
        end
        false
      end

      # Lower-cased creature type descriptors (PCs are humanoids).
      def _creature_types_of(target)
        found = []
        found << 'humanoid' unless target.npc? || target.object?
        props = target.properties || {}
        %i[kind race creature_type].each do |key|
          value = props[key]
          if value.is_a?(Array)
            found.concat(value.map { |v| v.to_s.downcase })
          elsif value
            found << value.to_s.downcase
          end
        end
        found
      end

      # Validation key when +target+ cannot be targeted by +npc_action+:
      #
      # * target_if: [grappled_by_source, incapacitated, restrained, willing]
      #   any-of conditions (willing = charmed by the attacker)
      # * target_creature_types: [humanoid]
      def attack_target_issue(source, target, npc_action)
        return nil if target.nil? || source.nil?
        return nil if target.object?

        issue = charmed_by_target_issue(source, target)
        return issue if issue
        return nil unless npc_action.is_a?(Hash)

        conditions = npc_action[:target_if]
        if conditions
          conditions = conditions.to_s.tr('|', ',').split(',').map(&:strip) if conditions.is_a?(String)
          unless conditions.any? { |c| _target_condition(source, target, c) }
            return 'validation.attack.target_condition'
          end
        end
        types = npc_action[:target_creature_types]
        if types
          allowed = types.map { |t| t.to_s.downcase }
          descriptors = _creature_types_of(target)
          unless allowed.any? { |a| descriptors.any? { |d| d.include?(a) } }
            return 'validation.attack.target_creature_type'
          end
        end
        nil
      end

      # YAML: `grapple_instead: {escape_dc: 18}` on an NPC attack.
      def grapple_instead_config(npc_action)
        config = npc_action.is_a?(Hash) ? npc_action[:grapple_instead] : nil
        return nil unless config

        config = {} if config == true
        return nil unless config.is_a?(Hash)

        { escape_dc: config[:escape_dc] }
      end

      # ------------------------------------------------------------------
      # Undead Fortitude
      # ------------------------------------------------------------------

      # When reduced to 0 HP (and not destroyed by massive damage), an undead
      # with this trait instead drops to 1 HP. Once per long rest.
      def try_undead_fortitude(entity, total_damage, damage_type: nil, critical: false, battle: nil)
        return false unless entity.properties[:undead_fortitude]
        return false if entity.attributes[:undead_fortitude_used]
        return false if total_damage <= 0
        return false if critical && damage_type.to_s == 'radiant'

        entity.attributes[:undead_fortitude_used] = true
        Natural20::EventManager.received_event({ source: entity, event: :undead_fortitude })
        true
      end

      def reset_undead_fortitude(entity)
        entity.attributes[:undead_fortitude_used] = false
      end

      # Reset all once-per-rest trait pools (call from long rest).
      def reset_pools(entity)
        reset_legendary_resistance(entity)
        reset_undead_fortitude(entity)
      end
    end
  end
end
