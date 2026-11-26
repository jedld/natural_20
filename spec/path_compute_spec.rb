# typed: false
# Ruby port of tests/test_path_compute.py (door-navigation cases live with
# the door-object feature and are pending here).
RSpec.describe 'Path compute' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
  end

  # The two engines' priority queues break equal-cost ties differently, so
  # assert path shape (endpoints + length + adjacency) instead of the exact
  # squares python rendered.
  def assert_equivalent_path(path, expected)
    expect(path.first).to eq(expected.first)
    expect(path.last).to eq(expected.last)
    expect(path.length).to eq(expected.length)
    path.each_cons(2) do |(x1, y1), (x2, y2)|
      expect([(x2 - x1).abs, (y2 - y1).abs].max).to eq(1)
    end
  end

  it 'compute path' do
    map = Natural20::BattleMap.new(session, 'fixtures/path_finding_test')
    fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    pc = AiController::PathCompute.new(nil, map, fighter)

    expected = [[0, 0], [1, 1], [2, 2], [3, 3], [4, 4], [5, 4], [6, 4], [7, 5], [6, 6]]
    assert_equivalent_path(pc.compute_path(0, 0, 6, 6), expected)

    expected2 = [[1, 3], [2, 3], [3, 4], [4, 4], [5, 4], [6, 4], [7, 4]]
    assert_equivalent_path(pc.compute_path(1, 3, 7, 4), expected2)
  end

  it 'compute paths to multiple destinations' do
    map = Natural20::BattleMap.new(session, 'fixtures/path_finding_test')
    fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    pc = AiController::PathCompute.new(nil, map, fighter)

    destinations = [[6, 6], [7, 4], [3, 3]]
    paths = pc.compute_paths_to_multiple_destinations(0, 0, destinations)
    expect(paths.length).to eq(destinations.length)

    expected1 = [[0, 0], [1, 1], [2, 2], [3, 3], [4, 4], [5, 4], [6, 4], [7, 5], [6, 6]]
    expected2 = [[0, 0], [1, 1], [2, 2], [3, 3], [4, 4], [5, 4], [6, 4], [7, 4]]
    expected3 = [[0, 0], [1, 1], [2, 2], [3, 3]]

    assert_equivalent_path(paths[[6, 6]], expected1)
    assert_equivalent_path(paths[[7, 4]], expected2)
    expect(paths[[3, 3]]).to eq(expected3)

    # unreachable destination
    paths2 = pc.compute_paths_to_multiple_destinations(0, 0, [[6, 6], [4, 5], [3, 3]])
    expect(paths2.length).to eq(3)
    expect(paths2[[4, 5]]).to be_nil
    assert_equivalent_path(paths2[[6, 6]], expected1)
    expect(paths2[[3, 3]]).to eq(expected3)

    # movement cost limit (feet)
    limited = pc.compute_paths_to_multiple_destinations(0, 0, destinations, 20)
    expect(limited[[6, 6]].length).to be < expected1.length
    expect(limited[[7, 4]].length).to be < expected2.length
    expect(limited[[3, 3]]).to eq(expected3)
  end

  it 'difficult terrain' do
    map = Natural20::BattleMap.new(session, 'fixtures/path_finding_test_2')
    fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    pc = AiController::PathCompute.new(nil, map, fighter)
    expected = [[2, 2], [1, 3], [1, 4], [2, 5], [3, 5]]
    expect(pc.compute_path(2, 2, 3, 5)).to eq(expected)
  end

  it 'no path' do
    map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_4')
    npc = session.npc(:ogre)
    map.place(0, 1, npc, 'O')
    pc = AiController::PathCompute.new(nil, map, npc)
    expect(pc.compute_path(0, 1, 0, 4)).to be_nil
  end
end
