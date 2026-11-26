# typed: false
# Ruby port of tests/test_first_aid_action.py (autobuild case ported against
# FirstAidAction.unconscious_targets).
RSpec.describe 'First aid action' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(7000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @rogue = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'halfling_rogue.yml'))
    @battle.add(@fighter, :a, position: [1, 2], token: 'G')
    @battle.add(@rogue, :b, position: [1, 1], token: 'g')
    @rogue.reset_turn!(@battle)
    @fighter.reset_turn!(@battle)
    @rogue.unconscious!
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  it 'can' do
    expect(FirstAidAction.can?(@fighter, @battle)).to be true
  end

  it 'perform first aid' do
    expect(@rogue.stable?).to be false
    action = FirstAidAction.new(session, @fighter, :first_aid)
    action.target = @rogue
    Natural20::DieRoll.fudge(20)
    @battle.action!(action)
    @battle.commit(action)
    expect(@rogue.stable?).to be true
  end

  it 'targets only unconscious adjacent creatures' do
    expect(FirstAidAction.unconscious_targets(@fighter, @battle)).to eq([@rogue])
  end
end
