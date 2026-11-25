# typed: false
# Ruby port of tests/test_concentration_tracker.py from the python engine.
RSpec.describe 'Battle concentration tracker' do
  let(:session) { Natural20::Session.new }

  def dummy_effect(name)
    OpenStruct.new(name: name)
  end

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    srand(7000)
    @cleric = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'human_fighter.yml'))
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @battle.add(@cleric, :a, position: [0, 5])
  end

  it 'start concentration sets effect and records dc' do
    eff = dummy_effect('first')
    out = @battle.start_concentration(@cleric, eff, save_dc: 12)
    expect(out).to equal(eff)
    expect(@cleric.concentration).to equal(eff)
    expect(eff.concentration_save_dc).to eq 12
    expect(eff.concentration_auto_break).to be true
  end

  it 'start concentration replaces prior effect' do
    first = dummy_effect('first')
    second = dummy_effect('second')
    @battle.start_concentration(@cleric, first)
    @battle.start_concentration(@cleric, second)
    expect(@cleric.concentration).to equal(second)
  end

  it 'concentration owner lookup' do
    eff = dummy_effect('lookup')
    @battle.start_concentration(@cleric, eff)
    expect(@battle.concentration_owner_for(eff)).to equal(@cleric)
    expect(@battle.concentration_owner_for(dummy_effect('absent'))).to be_nil
  end

  it 'end concentration clears effect' do
    eff = dummy_effect('clear')
    @battle.start_concentration(@cleric, eff)
    @battle.end_concentration(@cleric)
    expect(@cleric.concentration).to be_nil
  end
end
