# typed: false
# Ruby port of tests/test_map_targeting.py (Map.squares_in_* geometry).
RSpec.describe 'Map targeting geometry' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @feet_per_grid = @battle_map.feet_per_grid
  end

  describe 'squares_in_radius' do
    it 'radius zero returns only center' do
      expect(@battle_map.squares_in_radius([3, 3], 0)).to eq([[3, 3]])
    end

    it 'radius one square' do
      sq = @battle_map.squares_in_radius([3, 3], @feet_per_grid)
      expect(sq.length).to eq(9)
      expect(sq).to include([2, 2])
      expect(sq).to include([4, 4])
      expect(sq).to include([3, 3])
    end

    it 'radius excludes center' do
      sq = @battle_map.squares_in_radius([3, 3], @feet_per_grid, include_center: false)
      expect(sq).not_to include([3, 3])
      expect(sq.length).to eq(8)
    end

    it 'radius clipped to map' do
      sq = @battle_map.squares_in_radius([0, 0], @feet_per_grid * 5)
      expect(sq).to all(satisfy { |(x, y)| x >= 0 && y >= 0 })
    end
  end

  describe 'squares_in_emanation' do
    it 'requires entity on map' do
      caster = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))
      expect(@battle_map.squares_in_emanation(caster, @feet_per_grid)).to eq([])
    end

    it 'excludes origin by default' do
      caster = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))
      battle = Natural20::Battle.new(session, @battle_map)
      battle.add(caster, :a, position: [3, 5])
      sq = @battle_map.squares_in_emanation(caster, @feet_per_grid)
      expect(sq).not_to include([3, 5])
    end

    it 'includes origin when requested' do
      caster = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))
      battle = Natural20::Battle.new(session, @battle_map)
      battle.add(caster, :a, position: [3, 5])
      sq = @battle_map.squares_in_emanation(caster, @feet_per_grid, include_origin: true)
      expect(sq).to include([3, 5])
    end
  end

  describe 'squares_in_line' do
    it 'zero length returns empty when same point' do
      expect(@battle_map.squares_in_line([2, 2], [2, 2], @feet_per_grid)).to eq([])
    end

    it 'axial east' do
      sq = @battle_map.squares_in_line([1, 3], [5, 3], @feet_per_grid * 3)
      expect(sq).to include([2, 3])
      expect(sq).to include([3, 3])
      expect(sq).to include([4, 3])
      expect(sq).not_to include([1, 3])
    end

    it 'includes origin when requested' do
      sq = @battle_map.squares_in_line([1, 3], [5, 3], @feet_per_grid * 3, include_origin: true)
      expect(sq).to include([1, 3])
    end
  end
end
