# typed: false
module Natural20
  class Battle
    include Natural20::Weapons
    
    attr_accessor :combat_order, :round, :current_party, :current_turn_index
    attr_reader :map, :entities, :session, :battle_log, :started, :in_combat, :current_turn_index

    # Create an instance of a battle
    # @param session [Natural20::Session]
    # @param map [Natural20::BattleMap]
    # @param standard_controller [AiController::Standard]
    def initialize(session, map, standard_controller = nil)
      @session = session
      @entities = {}
      @groups = {}
      @battle_field_events = {}
      @battle_log = []
      @combat_order = []
      @late_comers = []
      @current_turn_index = 0
      @round = 0
      @map = map
      @in_combat = false
      @standard_controller = standard_controller

      @opposing_groups = {
        a: [:b],
        b: [:a],
        c: [:c]
      }

      standard_controller&.register_battle_listeners(self)
    end

    # Registers a player party
    # @param party [Array<Natural20::Entity>] Initial Player character party
    # @param controller [Natural20::Controller] An object to be used as callback controller
    def register_players(party, controller)
      return if party.blank?

      party.each_with_index do |pc, index|
        add(pc, :a, position: "spawn_point_#{index + 1}", controller: controller)
      end
      @current_party = party
      @combat_order = party
    end

    # Updates opposing player groups to determine who is the enemy of who
    # @param opposing_groups [Hash{Symbol=>Array<Symbol>}]
    def update_group_dynamics(opposing_groups)
      @opposing_groups = opposing_groups
    end

    def add_battlefield_event_listener(event, object, handler)
      @battle_field_events[event.to_sym] ||= []
      @battle_field_events[event.to_sym] << [object, handler]
    end

    def two_weapon_attack?(entity)
      !!entity_state_for(entity)[:two_weapon]
    end

    def first_hand_weapon(entity)
      entity_state_for(entity)[:two_weapon]
    end

    # Adds an entity to the battle
    # @param entity [Natural20::Entity] The entity to add to the battle
    # @param group [Symbol] A symbol denoting which opposing group this entity belongs to
    # @param controller [AiController::Standard] Ai controller to use
    # @param position [Array, Symbol] Starting location in the map can be a position or a spawn point
    # @param token [String, Symbol] The token to use
    def add(entity, group, controller: nil, position: nil, token: nil, add_to_initiative: false)
      return if @entities[entity]

      raise 'entity cannot be nil' if entity.nil?

      state = {
        group: group,
        action: 0,
        bonus_action: 0,
        reaction: 0,
        movement: 0,
        stealth: 0,
        statuses: Set.new,
        active_perception: 0,
        active_perception_disadvantage: 0,
        free_object_interaction: 0,
        target_effect: {},
        two_weapon: nil,
        controller: controller || @standard_controller
      }

      @entities[entity] = state

      battle_defaults = entity.try(:battle_defaults)
      if battle_defaults
        battle_defaults[:statuses].each { |s| state[:statuses].add(s.to_sym) }
        unless state[:stealth].blank?
          state[:stealth] =
            DieRoll.roll(battle_defaults[:stealth], description: t('dice_roll.stealth'), entity: entity,
                                                    battle: self).result
        end
      end

      @groups[group] ||= Set.new
      @groups[group].add(entity)

      # battle already ongoing...
      if add_to_initiative
        @combat_order << entity
      elsif started
        @late_comers << entity
        @entities[entity][:initiative] = entity.initiative!(self)
      end

      return if position.nil?
      return if @map.nil?

      if position.is_a?(Array)
        @map.place(*position, entity, token,
                   self)
      else
        @map.place_at_spawn_point(position, entity, token)
      end
    end

    # remove an entity from the battle and from the map
    def remove(entity)
      @entities.delete(entity)
      @late_comers.delete(entity)
      @combat_order.delete(entity)
      @map.remove(entity, battle: self) if @map
    end

    def in_battle?(entity)
      @entities.key?(entity)
    end

    def move_for(entity)
      @entities[entity][:controller].move_for(entity, self)
    end

    def controller_for(entity)
      return nil unless @entities.key? entity

      @entities[entity][:controller]
    end

    def roll_for(entity, die_type, number_of_times, description, advantage: false, disadvantage: false, controller: nil)
      controller ||= if @entities[entity] && @entities[entity][:controller]
                       @entities[entity][:controller]
                     else
                       @standard_controller
                     end
      rolls = controller.try(:roll_for, entity, die_type, number_of_times, description,
                             advantage: advantage, disadvantage: disadvantage)
      return rolls if rolls

      if advantage || disadvantage
        number_of_times.times.map { [(1..die_type).to_a.sample, (1..die_type).to_a.sample] }
      else
        number_of_times.times.map { (1..die_type).to_a.sample }
      end
    end

    # @param entity [Natural20::Entity]
    # @return [Hash]
    def entity_state_for(entity)
      @entities[entity]
    end

    def entity_group_for(entity)
      return :none unless @entities[entity]

      @entities[entity][:group]
    end

    def dismiss_help_actions_for(source)
      @entities.each do |_k, entity|
        entity[:target_effect]&.delete(source) if %i[help help_ability_check].include?(entity[:target_effect][source])
      end
    end

    def do_distract(source, target)
      @entities[target][:target_effect][source] = :help
    end

    def help_with?(target)
      return @entities[target][:target_effect].values.include?(:help) if @entities[target]

      false
    end

    # Helpers currently distracting +target+ (helper => :distract).
    def help_with(target)
      return {} unless @entities[target]

      @entities[target][:target_effect].select { |_k, v| v == :help }
    end

    # A pending ally Help grants advantage on the next ability check; consumed
    # on use.
    def helped_for_check?(entity)
      state = @entities[entity]
      return false unless state

      helpers = state[:target_effect].select { |_k, v| v == :help_ability_check }
      return false if helpers.empty?

      state[:target_effect].delete_if { |_k, v| v == :help_ability_check }
      true
    end

    # Dismiss all distractions provided by +source+.
    def dismiss_distract(source)
      @entities.each_value do |entity_state|
        entity_state[:target_effect]&.delete_if { |k, v| k == source && v == :help }
      end
    end

    def dismiss_help_for(target)
      return unless @entities[target]

      @entities[target][:target_effect].delete_if { |_k, v| v == :help }
    end

    # --- Concentration tracker -------------------------------------------
    # Tracks the single concentration effect per creature, replacing any
    # prior concentration when a new one starts (5e rule).

    # @param entity [Natural20::Entity]
    # @param effect [Object] the effect at stake
    # @param save_dc [Integer] save DC that would break the concentration
    # @return [Object] the effect
    def start_concentration(entity, effect, save_dc: nil)
      end_concentration(entity)
      effect.concentration_save_dc = save_dc unless save_dc.nil?
      effect.concentration_auto_break = true
      entity.concentration = effect
      @concentration_effects ||= {}
      @concentration_effects[effect] = entity
      effect
    end

    def end_concentration(entity)
      effect = entity.concentration
      return nil if effect.nil?

      @concentration_effects&.delete(effect)
      entity.concentration = nil
      effect
    end

    # @return [Natural20::Entity, nil] who is concentrating on +effect+
    def concentration_owner_for(effect)
      @concentration_effects&.[](effect)
    end

    def action(source, action_type, opts = {})
      action = source.available_actions(@session, self).detect { |act| act.action_type == action_type }
      opts[:battle] = self
      return action.resolve(@session, @map, opts) if action

      nil
    end

    def action!(action)
      opts = {
        battle: self
      }
      action.resolve(@session, @map, opts)
    end

    def active_perception_for(entity)
      @entities[entity][:active_perception] || 0
    end

    # Generates targets that make sense for a given action
    # @param entity [Natural20::Entity]
    # @param action [Natural20::Action]
    # @param filter [String]
    # @option target_types [Array<Symbol>]
    # @return [Natural20::Entity]
    def valid_targets_for(entity, action, target_types: [:enemies], range: nil, active_perception: nil, include_objects: false, filter: nil)
      raise 'not an action' unless action.is_a?(Natural20::Action)

      active_perception = active_perception.nil? ? active_perception_for(entity) : 0
      target_types = target_types&.map(&:to_sym) || [:enemies]
      entity_group = @entities[entity][:group]
      attack_range = compute_max_weapon_range(session, action, range)

      raise 'attack range cannot be nil' if attack_range.nil?

      targets = @entities.map do |k, prop|
        next if !target_types.include?(:self) && k == entity
        next if !target_types.include?(:allies) && prop[:group] == entity_group && k != entity
        next if !target_types.include?(:enemies) && opposing?(entity, k)
        next if k.dead?
        next if k.hp.nil?
        next if !target_types.include?(:ignore_los) && !can_see?(entity, k, active_perception: active_perception)
        next if @map.distance(k, entity) * @map.feet_per_grid > attack_range
        next if filter && !k.eval_if(filter)

        action.target = k
        action.validate
        next unless action.errors.empty?

        k
      end.compact

      if include_objects
        targets += @map.interactable_objects.map do |object, _position|
          next if object.dead?
          next if !target_types.include?(:ignore_los) && !can_see?(entity, object, active_perception: active_perception)
          next if @map.distance(object, entity) * @map.feet_per_grid > attack_range
          next if filter && !k.eval_if(filter)

          object
        end.compact
      end

      targets
    end

    # Determines if an entity can see someone in battle
    # @param entity1 [Natural20::Entity] observer
    # @param entity2 [Natural20::Entity] entity being observed
    # @return [Boolean]
    def can_see?(entity1, entity2, active_perception: 0, entity_1_pos: nil, entity_2_pos: nil)
      return true if entity1 == entity2
      return false unless @map.can_see?(entity1, entity2, entity_1_pos: entity_1_pos, entity_2_pos: entity_2_pos)
      return true unless entity2.hiding?(self)

      cover_value = @map.cover_calculation(@map, entity1, entity2, entity_1_pos: entity_1_pos,
                                                                   naturally_stealthy: entity2.class_feature?('naturally_stealthy'))

      if cover_value.positive?
        entity_2_state = entity_state_for(entity2)
        return false if entity_2_state[:stealth] > [active_perception, entity1.passive_perception].max
      end

      true
    end

    # Retruns opponents of entity
    # @param entity [Natural20::Entity] target entity
    # @return [Array<Natrual20::Entity>]
    def opponents_of?(entity)
      (@entities.keys + @late_comers).reject(&:dead?).select do |k|
        opposing?(k, entity)
      end
    end
    alias_method :opponents_of, :opponents_of?

    # Derives the default opposing-group map from the session config.
    # @param session [Natural20::Session]
    # @return [Hash{Symbol=>Array<Symbol>}]
    def self.build_opposing_groups(session)
      configured = session.try(:game_properties)&.dig(:opposing_groups)
      return configured if configured.is_a?(Hash) && !configured.empty?

      { a: [:b], b: [:a], c: [:c] }
    end

    # Raises when no opposing entity groups exist in the battle, preventing
    # accidental "friendly-only" combats.
    def validate_opposing_groups!
      has_opposition = @entities.keys.any? { |e| opponents_of(e).any? }
      raise "battle must contain at least one opposing entity group" unless has_opposition

      true
    end

    # Determines if two entities are opponents of each other
    # @param entity1 [Natural20::Entity]
    # @param entity2 [Natural20::Entity]
    # @return [Boolean]
    def opposing?(entity1, entity2)
      source_state1 = entity_state_for(entity1)
      source_state2 = entity_state_for(entity2)
      return false if source_state1.nil? || source_state2.nil?

      source_group1 = source_state1[:group]
      source_group2 = source_state2[:group]

      @opposing_groups[source_group1]&.include?(source_group2)
    end

    # Determines if two entities are allies of each other
    # @param entity1 [Natural20::Entity]
    # @param entity2 [Natural20::Entity]
    # @return [Boolean]
    def allies?(entity1, entity2)
      source_state1 = entity_state_for(entity1)
      source_state2 = entity_state_for(entity2)
      return false if source_state1.nil? || source_state2.nil?

      source_group1 = source_state1[:group]
      source_group2 = source_state2[:group]

      source_group1 == source_group2
    end

    # Checks if this entity is controlled by AI or Person
    # @param entity [Natural20::Entity]
    # @return [Boolean]
    def has_controller_for?(entity)
      raise 'unknown entity in battle' unless @entities.key?(entity)

      @entities[entity][:controller] != :manual
    end

    # consume action resource and return if something changed
    def consume!(entity, resource, qty = 1)
      current_qty = entity_state_for(entity)[resource.to_sym]
      new_qty = [0, current_qty - qty].max
      entity_state_for(entity)[resource.to_sym] = new_qty

      current_qty != new_qty
    end

    # @param combat_order [Array] If specified will use this array as the initiative order
    def start(combat_order = nil)
      if combat_order
        @combat_order = combat_order
        return
      end

      # roll for initiative
      @combat_order = @entities.map do |entity, v|
        next if entity.dead?

        v[:initiative] = entity.initiative!(self)

        entity
      end.compact

      @started = true
      @current_turn_index = 0
      @combat_order = @combat_order.sort_by { |a| @entities[a][:initiative] || a.name }.reverse
    end

    # @return [Natural20::Entity]
    def current_turn
      @combat_order[@current_turn_index]
    end

    # Move the initiative cursor to +entity+ (mirrors the python engine API).
    # @param entity [Natural20::Entity]
    def set_current_turn(entity)
      index = @combat_order.index(entity)
      raise 'entity not in combat order' unless index

      @current_turn_index = index
    end

    def check_combat
      if !@started && !battle_ends?
        start
        Natural20::EventManager.received_event(source: self, event: :start_of_combat, target: current_turn,
                                               combat_order: @combat_order.map { |e| [e, @entities[e][:initiative]] })
        return true
      end
      false
    end

    def start_turn
      Natural20::EventManager.received_event(source: self, event: :start_of_round, in_battle: ongoing?)

      # A readied action lapses at the start of the readier's own turn.
      clear_ready_action(current_turn)
      Natural20::MonsterTraits.apply_regeneration(current_turn, self) if current_turn.respond_to?(:properties)

      # Grapples that no longer hold (incapacitated grappler, dead or
      # out-of-reach target) end at the start of the turn.
      Natural20::Grappling.prune_invalid_grapples(current_turn, self)
      current_turn.grapples.dup.each do |grappler|
        Natural20::Grappling.prune_invalid_grapples(grappler, self)
      end

      current_turn.death_saving_throw!(self) if current_turn.unconscious? && !current_turn.stable?
    end

    def end_turn
      @end_of_turn_fired_for = current_turn
      trigger_event!(:end_of_round, self, target: current_turn)
    end
   
    def next_turn(max_rounds = nil)
      return :tpk if tpk?

      # Engine loops that skip end_turn() still get the event here; a turn
      # that already had end_turn() must not fire it twice.
      unless @end_of_turn_fired_for == current_turn
        trigger_event!(:end_of_round, self, target: current_turn)
      end
      @end_of_turn_fired_for = nil

      if @started && battle_ends?
        Natural20::EventManager.received_event(source: self, event: :end_of_combat)
        @started = false
      end

      @current_turn_index += 1
      return false unless @current_turn_index >= @combat_order.length

      @current_turn_index = 0
      @round += 1

      # top of the round
      unless @late_comers.empty?
        @combat_order += @late_comers
        @late_comers.clear
        @combat_order = @combat_order.sort_by { |a| @entities[a][:initiative] || a.name }.reverse
      end
      session.increment_game_time!

      Natural20::EventManager.received_event({ source: self, event: :top_of_the_round, round: @round,
                                               target: current_turn })

      return true if !max_rounds.nil? && @round > max_rounds
    end

    # Advances the turn cursor past dead combatants; dead creatures have no
    # turn at all (no start-of-turn, no death saves, no end-of-turn).
    # @return [Natural20::Entity, nil] the next living current_turn
    def skip_dead_turns(max_rounds = nil)
      guard = @combat_order.length
      while @combat_order.any? && current_turn&.dead? && guard.positive?
        guard -= 1
        @current_turn_index += 1
        if @current_turn_index >= @combat_order.length
          @current_turn_index = 0
          @round += 1
          break if !max_rounds.nil? && @round > max_rounds
        end
      end
      current_turn
    end

    def while_active(max_rounds = nil, &block)
      loop do
        skip_dead_turns(max_rounds)
        return true if !max_rounds.nil? && @round > max_rounds

        start_turn

        # A start-of-turn hook or death save may have killed the creature;
        # then there is no action phase and no end-of-turn triggers.
        if current_turn.conscious?
          current_turn.reset_turn!(self)
          next if !current_turn.dead? && block.call(current_turn)
        end
        current_turn.send(:resolve_trigger, :end_of_turn) unless current_turn.dead?

        result =  next_turn(max_rounds)
        return :tpk if result == :tpk
        return result if result
      end
    end

    # Determines if there is a conscious enemey within melee range
    # @param source [Natural20::Entity]
    # @return [Boolean]
    def enemy_in_melee_range?(source, exclude = [], source_pos: nil)
      objects_around_me = map.look(source)

      objects_around_me.detect do |object, _|
        next if exclude.include?(object)

        state = entity_state_for(object)
        next unless state
        next unless object.conscious?

        return true if opposing?(source, object) && (map.distance(source,
                                                                  object, entity_1_pos: source_pos) <= (object.melee_distance / map.feet_per_grid))
      end

      false
    end

    # Determines if there is a conscious ally within melee range of target
    # @param source [Natural20::Entity]
    # @return [Boolean]
    def ally_within_enemey_melee_range?(source, target, exclude = [], source_pos: nil)
      objects_around_me = map.look(target)

      objects_around_me.detect do |object, _|
        next if exclude.include?(object)
        next if object == source

        state = entity_state_for(object)
        next unless state
        next unless object.conscious?

        return true if allies?(source, object) && (map.distance(target,
                                                                object, entity_1_pos: source_pos) <= (object.melee_distance / map.feet_per_grid))
      end

      false
    end

    def ongoing?
      @started
    end

    def combat?
      ongoing?
    end

    def tpk?
      @current_party && !@current_party.detect(&:conscious?)
    end

    def available_party_members
      @current_party.select(&:conscious?)
    end

    def battle_ends?
      groups_present = @entities.keys.reject do |a|
                         a.dead? || a.unconscious?
                       end.map { |e| @entities[e][:group] }.uniq
      groups_present.each do |g|
        groups_present.each do |h|
          next if g == h
          raise "warning unknown group #{g}" unless @opposing_groups[g]
          return false if @opposing_groups[g].include?(h)
        end
      end
      true
    end

    def trigger_opportunity_attack(entity, target, cur_x, cur_y)
      event = {
        target: target,
        position: [cur_x, cur_y]
      }
      action = entity.trigger_event(:opportunity_attack, self, @session, @map, event)
      if action
        action.resolve(@session, @map, battle: self)
        commit(action)
      end
    end

    def commit(action)
      transactions = []
      return if action.nil?

      # check_action_serialization(action)
      action.result.each do |item|
        Natural20::Action.descendants.each do |klass|
          transactions << klass.apply!(self, item)
        end
      end

      case action.action_type
      when :move
        trigger_event!(:movement, action.source, move_path: action.move_path)
      when :interact
        trigger_event!(:interact, action)
      end
      @battle_log << action

      transactions.flatten.compact
    end

    def trigger_event!(event, source, opt = {})
      evaluate_ready_actions(event, source, opt)
      @battle_field_events[event.to_sym]&.each do |object, handler|
        object.send(handler, self, source, opt.merge(ui_controller: controller_for(source)))
      end
      @map.activate_map_triggers(event, source, opt.merge(ui_controller: controller_for(source)))
    end

    # --- Ready (Hold) actions --------------------------------------------

    # @param entity [Natural20::Entity]
    # @param state [Natural20::ReadyActionState]
    def register_ready_action(entity, state)
      @ready_actions ||= {}
      @ready_actions[entity] = state
    end

    # @return [Natural20::ReadyActionState, nil]
    def ready_action_for(entity)
      @ready_actions&.[](entity)
    end

    def clear_ready_action(entity)
      @ready_actions&.delete(entity)
    end

    # Pluggable resolver: call(state, event_name, payload, battle, owner).
    # The deterministic default executes 'attack' specs as a reaction.
    def set_ready_action_resolver(resolver)
      @ready_action_resolver = resolver
    end

    def evaluate_ready_actions(event, source, payload = {})
      return if @ready_actions.nil? || @ready_actions.empty?

      @ready_actions.dup.each do |owner, state|
        next if owner == source || owner.dead?
        next unless ready_trigger_match?(state, event, source, payload, owner)

        payload = payload.merge(source: source)
        if @ready_action_resolver
          @ready_action_resolver.call(state, event.to_s, payload, self, owner)
        else
          execute_ready_action(state, event, source, owner)
        end
        @ready_actions.delete(owner)
      end
    end

    def ready_trigger_match?(state, event, source, payload, owner)
      trig = state.trigger
      return false unless trig['event'].to_s == event.to_s
      return false unless ready_subject_match?(trig['subject_filter'], source, owner)

      uids = trig['subject_uids']
      return false if uids && !uids.empty? && !uids.map(&:to_s).include?(source.entity_uid.to_s)

      case trig['condition'].to_s
      when 'adjacent_to_self'
        range = (trig['range_ft'] || 5).to_i
        @map && @map.distance(source, owner) * @map.feet_per_grid <= range
      else
        true
      end
    end

    def ready_subject_match?(filter, source, owner)
      case filter.to_s
      when 'all', 'any' then true
      when 'allies' then allies?(owner, source)
      else opposing?(owner, source)
      end
    end

    def execute_ready_action(state, event, source, owner)
      spec = state.action_spec
      case spec['kind']
      when 'attack'
        action = AttackAction.new(session, owner, :attack)
        action.using = spec['weapon']
        action.as_reaction = true
        action.resolve(session, @map, battle: self, target: source)
        commit(action)
      end
    end

    # Consumes an action resource
    # @param entity [Natural20::Entity]
    # @param resouce [Symbol]
    def consume(entity, resource, qty = 1)
      raise 'invalid resource' unless %i[action reaction bonus_action movement].include?(resource.to_sym)
      return unless entity_state_for(entity)

      entity_state_for(entity)[resource.to_sym] = [0, entity_state_for(entity)[resource.to_sym] - qty].max
    end

    protected

    def t(key, options = {})
      I18n.t(key, **options)
    end

    def check_action_serialization(action)
      action.result.each do |r|
        r.each do |k, v|
          next if v.is_a?(String)
          next if v.is_a?(Integer)
          next if [true, false].include?(v)
          next if v.is_a?(Numeric)

          raise "#{action.action_type} value #{k} -> #{v} not serializable!"
        end
      end
    end
  end
end
