# typed: false
# Ruby port of the engine-side tests in tests/test_death_save_info.py
# (the renderer/map-state tests belong to the python web layer).
RSpec.describe 'Death save info' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @npc = session.npc(:goblin)
    @battle.add(@fighter, :a, position: :spawn_point_1, token: 'G')
    @battle.add(@npc, :b, position: :spawn_point_2, token: 'g')
    @battle_map.move_to(@fighter, 1, 2, @battle)
    @battle_map.move_to(@npc, 1, 1, @battle)
  end

  def drop(entity)
    entity.take_damage!(entity.hp, battle: @battle)
    expect(entity.unconscious?).to be true
  end

  it 'conscious creature has no tracker' do
    expect(@fighter.death_save_info).to be_nil
    expect(@fighter.death_save_tooltip).to be_nil
  end

  it 'dying pc reports tallies' do
    drop(@fighter)
    @fighter.death_saves = 2
    @fighter.death_fails = 1
    info = @fighter.death_save_info
    expect(info).to eq({ successes: 2, failures: 1, stable: false, target: 3 })
    expect(@fighter.death_save_tooltip).to include('2/3 successes')
    expect(@fighter.death_save_tooltip).to include('1/3 failures')
  end

  it 'stable pc' do
    drop(@fighter)
    @fighter.stable!
    info = @fighter.death_save_info
    expect(info[:stable]).to be true
    expect([info[:successes], info[:failures]]).to eq [0, 0]
  end

  it 'dead pc and knocked out npc have no tracker' do
    @npc.take_damage!(@npc.hp, battle: @battle, knock_unconscious: true)
    expect(@npc.death_save_info).to be_nil
    @fighter.take_damage!(@fighter.hp, battle: @battle)
    @fighter.dead!
    expect(@fighter.death_save_info).to be_nil
  end
end
