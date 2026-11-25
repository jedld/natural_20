# typed: strict
class ReadyAction < Natural20::Action
  attr_reader :state

  # @param entity [Natural20::Entity]
  # @param battle [Natural20::Battle]
  # @return [Boolean]
  def self.can?(entity, battle, options = {})
    battle.nil? || (entity.total_actions(battle).positive? && entity.total_reactions(battle).positive?)
  end

  def build_map
    OpenStruct.new({ action: self, param: nil, next: -> { self } })
  end

  def resolve(_session, _map, opts = {})
    opts = @opts.merge(opts)
    battle = opts[:battle]
    @state = Natural20::ReadyActionState.new(
      entity_uid: @source.entity_uid,
      description: opts[:description] || '',
      trigger: opts[:trigger],
      action_spec: opts[:action_spec] || { 'kind' => 'attack' },
      declared_round: battle&.round || 0
    )
    @result << { type: :ready, source: @source, state: @state }
    self
  end

  # @param battle [Natural20::Battle]
  # @param item [Hash]
  def self.apply!(battle, item)
    return unless item[:type] == :ready

    battle.consume(item[:source], :action)
    battle.register_ready_action(item[:source], item[:state])
  end
end
