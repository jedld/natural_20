# typed: false
# Ruby port of tests/test_shove_action.py (2014 contested-check RAW; the
# 2024 saving-throw ruleset class is python-only for now).
RSpec.describe 'Shove action' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(7000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @battle = Natural20::Battle.new(session, @battle_map)
    @shover = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @target = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'elf_rogue.yml'))
    @blocker = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'human_fighter.yml'))
    @battle.add(@shover, :a, position: [1, 3], token: 'S')
    @battle.add(@target, :b, position: [2, 3], token: 'T')
    @battle.start
    @battle.set_current_turn(@shover)
    @shover.reset_turn!(@battle)
    @target.reset_turn!(@battle)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  def commit(action)
    action.resolve(session, @battle_map, battle: @battle)
    action.result.each { |item| ShoveAction.apply!(@battle, item) }
  end

  def win_contest(action)
    action.target = @target
    allow(@shover).to receive(:athletics_check!).and_return(OpenStruct.new(result: 18))
    allow(@target).to receive(:athletics_check!).and_return(OpenStruct.new(result: 5))
    allow(@target).to receive(:acrobatics_check!).and_return(OpenStruct.new(result: 5))
    commit(action)
  end

  it 'available actions offer prone and push' do
    names = @shover.available_actions(session, @battle).map(&:to_s)
    expect(names).to include('Shove')
    expect(names).to include('Push')
    shove = @shover.available_actions(session, @battle).find { |a| a.instance_of?(ShoveAction) }
    push = @shover.available_actions(session, @battle).find { |a| a.is_a?(PushAction) }
    expect(shove.knock_prone).to be true
    expect(push.knock_prone).to be false
  end

  it 'knock prone on success' do
    action = ShoveAction.new(session, @shover, :shove)
    win_contest(action)
    expect(@target.prone?).to be true
    expect(@battle_map.entity_or_object_pos(@target)).to eq [2, 3]
  end

  it 'push five feet on success' do
    action = PushAction.new(session, @shover, :push)
    win_contest(action)
    expect(@target.prone?).to be false
    expect(@battle_map.entity_or_object_pos(@target)).to eq [3, 3]
  end

  it 'tie goes to defender' do
    action = ShoveAction.new(session, @shover, :shove)
    action.target = @target
    allow(@shover).to receive(:athletics_check!).and_return(OpenStruct.new(result: 12))
    allow(@target).to receive(:athletics_check!).and_return(OpenStruct.new(result: 12))
    allow(@target).to receive(:acrobatics_check!).and_return(OpenStruct.new(result: 12))
    commit(action)
    expect(@target.prone?).to be false
    expect(@battle_map.entity_or_object_pos(@target)).to eq [2, 3]
  end

  it 'size limit one size larger' do
    action = ShoveAction.new(session, @shover, :shove)
    action.target = @target
    base = @shover.size_identifier
    allow(@target).to receive(:size_identifier).and_return(base + 2)
    action.validate(@battle_map, target: @target)
    expect(action.errors).to include I18n.t('validation.shove.invalid_target_size')
    action.resolve(session, @battle_map, battle: @battle)
    expect(action.result).to eq []
  end

  it 'out of reach' do
    @battle_map.move_to(@target, 4, 3, @battle)
    action = ShoveAction.new(session, @shover, :shove)
    action.target = @target
    action.validate(@battle_map, target: @target)
    expect(action.errors).to include I18n.t('validation.targeting.out_of_range', distance_ft: 15,
                                                                             range_ft: 5)
  end

  it 'cannot target self' do
    action = ShoveAction.new(session, @shover, :shove)
    action.validate(@battle_map, target: @shover)
    expect(action.errors).to include I18n.t('validation.targeting.self')
  end

  it 'blocked push does not knock prone' do
    @battle.add(@blocker, :a, position: [3, 3], token: 'B')
    action = PushAction.new(session, @shover, :push)
    win_contest(action)
    expect(@target.prone?).to be false
    expect(@battle_map.entity_or_object_pos(@target)).to eq [2, 3]
  end

  it 'incapacitated target auto fails' do
    @target.statuses << :incapacitated
    action = ShoveAction.new(session, @shover, :shove)
    action.target = @target
    commit(action)
    expect(@target.prone?).to be true
  end

  it 'consumes action' do
    before = @shover.total_actions(@battle)
    action = ShoveAction.new(session, @shover, :shove)
    win_contest(action)
    expect(@shover.total_actions(@battle)).to eq before - 1
  end
end
