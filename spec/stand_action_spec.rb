# typed: false
# Ruby port of tests/test_stand_action.py
RSpec.describe 'Stand action' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(7000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @battle = Natural20::Battle.new(session, @battle_map)
    @entity = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @battle.add(@entity, :a, position: [0, 3], token: 'G')
    @entity.reset_turn!(@battle)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  it 'can stand' do
    expect(StandAction.can?(@entity, @battle)).to be false

    @entity.prone!
    expect(@entity.prone?).to be true

    expect(StandAction.can?(@entity, @battle)).to be true

    @battle.consume(@entity, :movement, @entity.speed)
    expect(StandAction.can?(@entity, @battle)).to be false
  end

  it 'required movement' do
    expect(StandAction.required_movement(@entity)).to eq(@entity.speed / 2)
  end

  it 'outside of battle' do
    expect(StandAction.can?(@entity, nil)).to be false
    @entity.prone!
    expect(@entity.prone?).to be true
    expect(StandAction.can?(@entity, nil)).to be true

    stand_action = StandAction.new(session, @entity, :stand)
    stand_action.resolve(session, @battle_map)
    StandAction.apply!(nil, stand_action.result[0])
    expect(@entity.prone?).to be false
  end

  it 'apply' do
    @entity.prone!
    expect(@entity.prone?).to be true

    StandAction.apply!(@battle, { type: :stand, source: @entity })

    expect(@entity.prone?).to be false
    expect(@entity.available_movement(@battle)).to eq(@entity.speed - (@entity.speed / 2))
  end
end
