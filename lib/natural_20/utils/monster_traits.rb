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
#
# A creature is *in sunlight* when it has the :in_sunlight status or its map
# sets `sunlight: true`.
module Natural20
  module MonsterTraits
    DEFAULT_LEGENDARY_RESISTANCE_USES = 3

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

      def _blocked(entity, blockers, battle = nil)
        (blockers || []).each do |blocker|
          case blocker.to_s
          when 'sunlight'
            return 'sunlight' if in_sunlight?(entity, battle)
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
