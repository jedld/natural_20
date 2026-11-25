# typed: false
# Ruby port of tests/test_grapple_action.py
RSpec.describe 'Grapple action' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(7000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @npc = session.npc(:goblin)
    @battle.add(@fighter, :a, position: [1, 2], token: 'G')
    @battle.add(@npc, :b, position: [1, 1], token: 'g')
    @npc.reset_turn!(@battle)
    @fighter.reset_turn!(@battle)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  it 'validate' do
    action = GrappleAction.new(session, @fighter, :grapple); action.target = @npc
    action.validate
    expect(action.errors).to eq []
  end

  it 'grappling' do
    action = GrappleAction.new(session, @fighter, :grapple); action.target = @npc
    Natural20::DieRoll.fudge(20)
    Natural20::DieRoll.fudge(1)
    @battle.action!(action)
    @battle.commit(action)
    expect(@npc.grappled?).to be true
  end

  it 'escape grappling' do
    @npc.grappled_by!(@fighter)
    action = EscapeGrappleAction.new(session, @npc, :escape_grapple); action.target = @fighter
    Natural20::DieRoll.fudge(1)
    Natural20::DieRoll.fudge(20)
    @battle.action!(action)
    @battle.commit(action)
    expect(@npc.grappled?).to be false
  end

  it 'movement and grappling drags the target' do
    @npc.grappled_by!(@fighter)
    action = MoveAction.new(session, @fighter, :move)
    action.move_path = [[1, 2], [1, 3]]
    @battle.action!(action)
    @battle.commit(action)
    expect(@battle_map.entity_or_object_pos(@npc)).to eq [1, 2]
  end

  it 'incapacitated grappler releases the grappled' do
    @npc.grappled_by!(@fighter)
    @fighter.unconscious!
    expect(@npc.grappled?).to be false
  end

  it 'drop grapple' do
    @npc.grappled_by!(@fighter)
    expect(@fighter.grappling?).to be true
    action = DropGrappleAction.new(session, @fighter, :drop_grapple); action.target = @npc
    action.resolve(session, @battle_map, battle: @battle)
    @battle.commit(action)
    expect(@fighter.grappling?).to be false
    expect(@npc.grappled?).to be false
  end

  it 'resolve incapacitated target auto success' do
    @npc.unconscious!
    action = GrappleAction.new(session, @fighter, :grapple); action.target = @npc
    @battle.action!(action)
    item = action.result[0]
    expect(item[:success]).to be true
    expect(item[:target_roll]).to be_nil
  end

  it 'resolve same side target auto success' do
    ally = session.npc(:goblin)
    @battle.add(ally, :a, position: [0, 5], token: 'g2')
    action = GrappleAction.new(session, @fighter, :grapple)
    action.target = ally
    @battle.action!(action)
    item = action.result[0]
    expect(item[:success]).to be true
    expect(item[:target_roll]).to be_nil
  end
end
