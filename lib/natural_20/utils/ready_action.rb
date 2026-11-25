# typed: strict
# Engine support for the 5e Ready (a.k.a. Hold) action.
#
# A ReadyActionState records that a creature spent its action to declare a
# *trigger* and a *prepared action*. When the trigger fires the creature
# spends its reaction to take that action. Higher-level resolvers (AI/LLM)
# plug in through Battle#set_ready_action_resolver; the built-in resolver
# executes attack specs deterministically.
module Natural20
  class ReadyActionState
    # Recognised trigger events (kept deliberately small).
    SUPPORTED_TRIGGER_EVENTS = %w[
      movement
      start_of_turn
      attacked
      becomes_visible
      goes_down
    ].freeze

    # Recognised prepared-action kinds.
    SUPPORTED_ACTION_KINDS = %w[attack spell move use_item dodge].freeze

    VALID_SUBJECT_FILTERS = %w[enemies allies all any].freeze

    attr_accessor :entity_uid, :description, :trigger, :action_spec, :declared_round

    def initialize(entity_uid:, description: '', trigger: {}, action_spec: {}, declared_round: 0)
      @entity_uid = entity_uid.to_s
      @description = description.to_s
      @trigger = self.class.normalize_trigger(trigger)
      @action_spec = self.class.normalize_action_spec(action_spec)
      @declared_round = declared_round
    end

    # Trigger defaults: an enemy finishing movement within 5 ft of the owner.
    def self.normalize_trigger(trigger)
      trig = {
        'event' => 'movement',
        'condition' => 'always',
        'subject_filter' => 'enemies',
        'subject_uids' => [],
        'range_ft' => 5,
        'description' => ''
      }
      (trigger || {}).each { |k, v| trig[k.to_s] = v }
      trig['event'] = 'movement' unless SUPPORTED_TRIGGER_EVENTS.include?(trig['event'].to_s)
      trig['subject_filter'] = 'enemies' unless VALID_SUBJECT_FILTERS.include?(trig['subject_filter'].to_s)
      trig
    end

    def self.normalize_action_spec(spec)
      spec = (spec || {}).transform_keys(&:to_s)
      out = {
        'kind' => spec['kind'].to_s,
        'weapon' => spec['weapon'],
        'item' => spec['item'],
        'description' => spec['description'].to_s,
        'target_uid' => spec['target_uid'] || spec['target']
      }
      out['kind'] = 'attack' unless SUPPORTED_ACTION_KINDS.include?(out['kind'])
      out
    end

    def to_h
      {
        entity_uid: entity_uid,
        description: description,
        trigger: trigger,
        action_spec: action_spec,
        declared_round: declared_round
      }
    end

    def ==(other)
      other.is_a?(ReadyActionState) && to_h == other.to_h
    end
  end
end
