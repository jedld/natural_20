module AiController
  MAX_DISTANCE = 4_000_000
  # Path finding algorithm
  class PathCompute
    # Creates a path finder
    # @param battle [Natural20::Battle]
    # @param map [Natural20::BattleMap]
    # @param entity [Natural20::Entity]
    def initialize(battle, map, entity)
      @entity = entity
      @map = map
      @battle = battle
      @max_x, @max_y = @map.size
    end

    def build_structures(source_x, source_y)
      @pq = PriorityQueue.new
      @visited_nodes = Set.new

      @distances = @max_x.times.map do
        @max_y.times.map do
          MAX_DISTANCE
        end
      end

      @current_node = [source_x, source_y]
      @distances[source_x][source_y] = 0
      @visited_nodes.add(@current_node)
    end

    def backtrace(source_x, source_y, destination_x, destination_y, show_cost: false)
      path = []
      current_node = [destination_x, destination_y]
      return nil if @distances[destination_x][destination_y] == MAX_DISTANCE # no route!

      path << current_node
      cost = @distances[destination_x][destination_y]
      visited_nodes = Set.new
      visited_nodes.add(current_node)
      Kernel.loop do
        adjacent_squares = get_adjacent_from(*current_node)
        adjacent_squares += get_adjacent_from(*current_node, squeeze: true)

        min_node = nil
        min_distance = nil

        adjacent_squares.reject { |n| visited_nodes.include?(n) }.each do |node|
          line_distance = Math.sqrt((destination_x - node[0])**2 + (destination_y - node[1])**2)
          current_distance = @distances[node[0]][node[1]].to_f + line_distance / MAX_DISTANCE.to_f
          if min_node.nil? || current_distance < min_distance
            min_distance = current_distance
            min_node = node
          end
        end

        return nil if min_node.nil?

        path << min_node
        current_node = min_node
        visited_nodes.add(current_node)
        break if current_node == [source_x, source_y]
      end

      show_cost ? [path.reverse, cost] : path.reverse
    end

    def path(destination = nil)
      Kernel.loop do
        distance = @distances[@current_node[0]][@current_node[1]]

        adjacent_squares = get_adjacent_from(*@current_node)
        visit_squares(@pq, adjacent_squares, @visited_nodes, @distances, distance)

        # with squeezing into terrain
        squeeze_adjacent_squares = get_adjacent_from(*@current_node, squeeze: true)

        squeeze_adjacent_squares -= adjacent_squares

        unless squeeze_adjacent_squares.empty?
          visit_squares(@pq, squeeze_adjacent_squares, @visited_nodes, @distances, distance,
                        2)
        end

        break if destination && @current_node == destination

        @visited_nodes.add(@current_node)

        @current_node, node_d = @pq.pop
        break if @current_node.nil?

        return nil if node_d == MAX_DISTANCE
      end
    end

    # compute path using Djikstras shortest path
    def compute_path(source_x, source_y, destination_x, destination_y)
      build_structures(source_x, source_y)
      path([destination_x, destination_y])
      backtrace(source_x, source_y, destination_x, destination_y)
    end

    # Compute paths to multiple destinations in a single Dijkstra pass.
    # Returns { [x, y] => path-or-nil }. +available_movement_cost+ (in feet)
    # trims paths that exceed the movement budget.
    def compute_paths_to_multiple_destinations(source_x, source_y, destinations, available_movement_cost = nil)
      result = {}
      destinations.each { |d| result[d] = nil }
      return result unless source_x.between?(0, @max_x - 1) && source_y.between?(0, @max_y - 1)

      distances = Array.new(@max_x) { Array.new(@max_y, MAX_DISTANCE) }
      parents = Array.new(@max_x) { Array.new(@max_y) }
      pq = PriorityQueue.new
      distances[source_x][source_y] = 0
      pq.add_node [source_x, source_y], 0

      until (entry = pq.pop).nil?
        node, d = entry
        break if d == MAX_DISTANCE

        adjacent = get_adjacent_from(*node)
        squeeze_adjacent = get_adjacent_from(*node, squeeze: true) - adjacent
        visit_squares_with_parents(pq, adjacent, distances, parents, node, d)
        visit_squares_with_parents(pq, squeeze_adjacent, distances, parents, node, d, 2)
      end

      destinations.each do |dx, dy|
        next unless dx.is_a?(Integer) && dy.is_a?(Integer)
        next unless dx.between?(0, @max_x - 1) && dy.between?(0, @max_y - 1)
        next if distances[dx][dy] == MAX_DISTANCE

        p = [[dx, dy]]
        cursor = [dx, dy]
        while parents[cursor[0]][cursor[1]]
          cursor = parents[cursor[0]][cursor[1]]
          p << cursor
        end
        p.reverse!
        result[[dx, dy]] = available_movement_cost ? trim_path_to_cost(p, available_movement_cost) : p
      end
      result
    end

    def visit_squares_with_parents(pq, adjacent_squares, distances, parents, from_node, distance, override_move_cost = nil)
      adjacent_squares.each do |node|
        move_cost = override_move_cost || @map.difficult_terrain?(@entity, node[0], node[1], @battle) ? 2 : 1
        current_distance = distance + move_cost
        if distances[node[0]][node[1]] > current_distance
          distances[node[0]][node[1]] = current_distance
          parents[node[0]][node[1]] = from_node
          pq.add_node node, current_distance
        end
      end
    end
    private :visit_squares_with_parents

    # Trim a path so the cumulative movement cost (in feet) stays within the budget.
    def trim_path_to_cost(path, available_movement_cost)
      budget = available_movement_cost.to_i
      spent = 0
      trimmed = [path.first]
      path.each_cons(2) do |(_x1, _y1), (x2, y2)|
        cost = (@map.difficult_terrain?(@entity, x2, y2, @battle) ? 2 : 1) * @map.feet_per_grid
        break if spent + cost > budget

        spent += cost
        trimmed << [x2, y2]
      end
      trimmed
    end
    private :trim_path_to_cost

    def incremental_path(source_x, source_y, destination_x, destination_y)
      rpath = backtrace(source_x, source_y, destination_x, destination_y, show_cost: true)
      return rpath if rpath && rpath.size > 1

      nil
    end

    # @param pq [PQueue]
    # @param adjacent_squares [Array<Array<Integer,Integer>>]
    def visit_squares(pq, adjacent_squares, visited_nodes, distances, distance, override_move_cost = nil)
      adjacent_squares.reject { |n| visited_nodes.include?(n) }.each do |node|
        move_cost = override_move_cost || @map.difficult_terrain?(@entity, node[0], node[1], @battle) ? 2 : 1
        current_distance = distance + move_cost
        distances[node[0]][node[1]] = current_distance if distances[node[0]][node[1]] > current_distance
        pq.add_node node, distances[node[0]][node[1]]
      end
    end

    def get_adjacent_from(pos_x, pos_y, squeeze: false)
      valid_paths = Set.new
      [-1, 0, 1].each do |x_op|
        [-1, 0, 1].each do |y_op|
          cur_x = pos_x + x_op
          cur_y = pos_y + y_op

          next if cur_x < 0 || cur_y < 0 || cur_x >= @max_x || cur_y >= @max_y
          next if x_op.zero? && y_op.zero?
          next unless @map.passable?(@entity, cur_x, cur_y, @battle, squeeze)

          valid_paths.add([cur_x, cur_y])
        end
      end

      valid_paths
    end
  end
end
