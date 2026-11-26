# typed: false
# NPC multiattack: allowed attack combinations from the NPC `multiattack`
# YAML list, tracked per battle turn on the entity state.
#
# Entries are comma-separated name lists ("claws,claws2"; a name may repeat)
# or {any_of: [blade, axe], count: 3}, which expands to every combination of
# `count` attacks drawn from `any_of` ("three attacks in any combination").
module Multiattack
  def self.expand_multiattack_entries(raw)
    raw = [raw] if raw.is_a?(String) || raw.is_a?(Hash)
    combos = []
    (raw || []).each do |entry|
      if entry.is_a?(Hash)
        options = (entry[:any_of] || []).map { |n| n.to_s.strip }.reject(&:empty?)
        count = (entry[:count] || 2).to_i
        combos.concat(options.repeated_combination(count).map(&:dup)) if options.any? && count.positive?
        next
      end
      names = entry.to_s.split(',').map(&:strip).reject(&:empty?)
      combos << names if names.any?
    end
    combos
  end

  # Allowed attack combinations from the NPC `multiattack` YAML list.
  # Combos are only enforced when every name refers to a `multiattack_group`
  # action and there is more than one combo or a name repeats; otherwise
  # group membership alone applies.
  def self.multiattack_combos(entity)
    props = entity.properties || {}
    raw = props[:multiattack] || []
    group_names = (props[:actions] || []).select { |a| a[:multiattack_group] }.map { |a| a[:name] }
    combos = expand_multiattack_entries(raw)
    return [] if combos.any? { |combo| combo.any? { |n| !group_names.include?(n) } }

    repeats = combos.any? { |combo| combo.uniq.length < combo.length }
    (combos.length > 1 || repeats) ? combos : []
  end

  # Consume +used_name+ from the combos and restrict groups to what is still
  # possible. Group lists hold one entry per attack still available.
  def self.narrow_multiattack_groups(entity_state, used_name = nil)
    combos = entity_state[:multiattack_combos] || []
    return if combos.empty?

    if used_name
      remaining = []
      combos.each do |combo|
        if combo.include?(used_name)
          combo = combo.dup
          combo.delete_at(combo.index(used_name))
          remaining << combo
        end
      end
      combos = remaining
      entity_state[:multiattack_combos] = combos
    end

    allowed = Hash.new(0)
    combos.each do |combo|
      combo.tally.each { |name, n| allowed[name] = [allowed[name], n].max }
    end
    (entity_state[:multiattack] || {}).each_value do |attacks|
      names = attacks.uniq
      attacks.replace(names.flat_map { |name| Array.new(allowed[name], name) })
    end
  end

  def setup_attributes
    super
  end

  # Get available multiattack actions
  # @param session [Natural20::Session]
  # @param battle [Natural20::Battle]
  # @return [Array]
  def multi_attack_actions(session, battle)
  end

  # @param battle [Natural20::Battle]
  def reset_turn!(battle)
    entity_state = super battle

    return entity_state unless class_feature?("multiattack") || @properties[:multiattack]

    actions = (@properties[:actions] || []).select { |a| a[:multiattack_group] }
    combos = Multiattack.multiattack_combos(self)
    multiattack_groups = {}

    if combos.any?
      allowed = Hash.new(0)
      combos.each do |combo|
        combo.tally.each { |name, n| allowed[name] = [allowed[name], n].max }
      end
      actions.each { |a| multiattack_groups[a[:multiattack_group]] ||= [] }
      actions.each do |a|
        allowed[a[:name]].times { multiattack_groups[a[:multiattack_group]] << a[:name] }
      end
    else
      actions.each do |a|
        (multiattack_groups[a[:multiattack_group]] ||= []) << a[:name]
      end
    end

    entity_state[:multiattack] = multiattack_groups
    entity_state[:multiattack_combos] = combos.map(&:dup)

    entity_state
  end

  # @param battle [Natural20::Battle]
  def clear_multiattack!(battle)
    entity_state = battle.entity_state_for(self)
    entity_state[:multiattack] = {}
    entity_state[:multiattack_combos] = []
  end

  # @param battle [Natural20::Battle]
  # @param npc_action [Hash]
  def multiattack?(battle, npc_action)
    return false unless npc_action
    return false unless class_feature?("multiattack") || @properties[:multiattack]

    entity_state = battle.entity_state_for(self)

    return false unless entity_state[:multiattack]
    return false unless npc_action[:multiattack_group]

    entity_state[:multiattack].each do |_group, attacks|
      return true if attacks.include?(npc_action[:name])
    end

    false
  end
end
