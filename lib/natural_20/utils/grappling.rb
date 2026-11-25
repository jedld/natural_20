# typed: strict
# Shared grappler-side grapple rules (PHB 2014):
#
# * Dragging or carrying a grappled creature halves the grappler's speed
#   (each square costs one extra square) unless the creature is two or more
#   sizes smaller than the grappler.
# * The grappler may release a grapple whenever it likes (no action required).
# * The grapple ends when the grappler is incapacitated, the grappled
#   creature dies, or the creature ends up out of the grappler's reach.
module Natural20
  module Grappling
    SIZE_ORDER = %w[tiny small medium large huge gargantuan].freeze

    def self.size_index(entity)
      SIZE_ORDER.index((entity.properties[:size] || 'medium').to_s) || 2
    end

    # True when moving with +target+ in tow costs the grappler extra movement.
    def self.drag_slows(grappler, target)
      size_index(target) - size_index(grappler) >= -1
    end

    def self.dragged_targets_slowing(grappler)
      return [] unless grappler.grappling?

      grappler.grappling_targets.select { |t| drag_slows(grappler, t) }
    end

    # True when the grappler's speed is halved by what it is holding.
    def self.drag_penalty(grappler)
      !dragged_targets_slowing(grappler).empty?
    end

    # Movement cost multiplier per square (2 while dragging, else 1).
    def self.drag_cost_multiplier(grappler)
      drag_penalty(grappler) ? 2 : 1
    end

    # Free release of +target+ (no action) with a combat-log event.
    def self.release(grappler, target, battle = nil, reason = nil)
      unless grappler.grappling_targets.include?(target) || target.grapples.include?(grappler)
        return
      end
      target.escape_grapple_from!(grappler)
      event = { source: grappler, target: target, event: :drop_grapple }
      event[:reason] = reason if reason
      Natural20::EventManager.received_event(event)
    end

    def self.out_of_reach?(grappler, target, battle)
      return false if battle.nil?

      map = battle.map
      return false if map.nil?

      reach_ft = [5, (grappler.melee_distance || 5)].max
      map.distance(grappler, target) * map.feet_per_grid > reach_ft
    end

    # Release grapples the rules say have ended. Returns released targets.
    def self.prune_invalid_grapples(entity, battle = nil)
      released = []
      return released unless entity.grappling?

      entity.grappling_targets.dup.each do |target|
        reason =
          if entity.incapacitated?
            'grappler incapacitated'
          elsif target.dead?
            'target died'
          elsif out_of_reach?(entity, target, battle)
            'out of reach'
          end
        next if reason.nil?

        release(entity, target, battle, reason)
        released << target
      end
      released
    end

    # Held creatures a combat AI has no reason to keep holding. Holding a
    # dead, unconscious, or non-hostile creature only halves our speed.
    def self.ai_release_candidates(entity, battle)
      out = []
      return out unless entity.grappling?

      entity.grappling_targets.each do |target|
        if target.dead? || target.unconscious?
          out << target
        elsif battle && !battle.opposing?(entity, target)
          out << target
        end
      end
      out
    end

    # One-line description for AI prompts (empty when not grappling/grappled).
    def self.grapple_status_text(entity)
      parts = []
      if entity.grappling?
        names = entity.grappling_targets.map(&:name)
        if drag_penalty(entity)
          parts << "grappling #{names.join(', ')} (speed halved)"
        else
          parts << "grappling #{names.join(', ')}"
        end
      end
      parts << "grappled by #{entity.grapples.map(&:name).join(', ')}" unless entity.grapples.empty?
      parts.join('; ')
    end
  end
end
