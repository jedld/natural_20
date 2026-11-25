# typed: false
# Ruby port of tests/test_modifier_stacking.py from the python engine.
RSpec.describe 'Entity modifier registry' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    srand(7000)
    @entity = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @battle.add(@entity, :a, position: [0, 5])
  end

  it 'add and collect int modifier' do
    @entity.add_modifier('attack_roll', 'inspiration', 2)
    mods = @entity.collect_modifiers('attack_roll')
    expect(mods.size).to eq 1
    expect(mods[0][:value]).to eq 2
    expect(mods[0][:source]).to eq 'inspiration'
  end

  it 'add and collect dice modifier' do
    @entity.add_modifier('save_roll', 'bardic', '1d6')
    mods = @entity.collect_modifiers('save_roll', { ability: 'wisdom' })
    expect(mods[0][:value]).to eq '1d6'
  end

  it 'kind filter' do
    @entity.add_modifier('attack_roll', 'a', 1)
    @entity.add_modifier('save_roll', 'b', 2)
    expect(@entity.collect_modifiers('attack_roll').size).to eq 1
    expect(@entity.collect_modifiers('save_roll').size).to eq 1
    expect(@entity.collect_modifiers('damage_roll')).to eq []
  end

  it 'remove modifier by source' do
    @entity.add_modifier('attack_roll', 'a', 1)
    @entity.add_modifier('attack_roll', 'b', 2)
    @entity.remove_modifier('a')
    remaining = @entity.collect_modifiers('attack_roll')
    expect(remaining.size).to eq 1
    expect(remaining[0][:source]).to eq 'b'
  end

  it 'callable value' do
    computed = lambda { |ent, ctx| ctx[:ability] == 'wisdom' ? 1 : 0 }
    @entity.add_modifier('save_roll', 'computed', computed)
    wis = @entity.collect_modifiers('save_roll', { ability: 'wisdom' })
    cha = @entity.collect_modifiers('save_roll', { ability: 'charisma' })
    expect(wis[0][:value]).to eq 1
    # Callable returned 0; still included (nil would be filtered).
    expect(cha[0][:value]).to eq 0
  end

  it 'callable returning nil is filtered' do
    @entity.add_modifier('save_roll', 'maybe', ->(_e, _c) { nil })
    expect(@entity.collect_modifiers('save_roll')).to eq []
  end

  it 'condition gates modifier' do
    @entity.add_modifier('attack_roll', 'situational', 3,
                         condition: ->(_e, ctx) { !ctx[:battle].nil? })
    expect(@entity.collect_modifiers('attack_roll', { battle: @battle }).size).to eq 1
    expect(@entity.collect_modifiers('attack_roll', {})).to eq []
  end

  it 'saving throw includes registry modifier' do
    # Add a +5 save_roll modifier and verify the resulting roll is at least
    # 5 higher than the base. Same seed twice.
    srand(7000)
    baseline = @entity.saving_throw!(:wisdom, battle: @battle)
    srand(7000)
    @entity.add_modifier('save_roll', 'aura', 5)
    boosted = @entity.saving_throw!(:wisdom, battle: @battle)
    expect(boosted.result).to be >= baseline.result + 5
  end
end
