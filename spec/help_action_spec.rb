# typed: false
# Ruby port of tests/test_help_action.py (autobuild replaced by the
# engine's valid_targets_for / explicit action construction).
RSpec.describe 'Help action' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(7000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @battle = Natural20::Battle.new(session, @battle_map)
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @rogue = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'halfling_rogue.yml'))
    @skeleton = session.npc(:skeleton)
    @battle.add(@fighter, :a, position: [2, 3], token: 'G')
    @battle.add(@rogue, :a, position: [1, 3], token: 'g')
    @battle.add(@skeleton, :b, position: [3, 3], token: '$')
    @battle.start
    @rogue.reset_turn!(@battle)
    @fighter.reset_turn!(@battle)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  def help_action(source, target)
    action = HelpAction.new(session, source, :help)
    action.target = target
    @battle.action!(action)
    @battle.commit(action)
    action
  end

  def rapier_attack(source, target)
    action = @battle.action(source, :attack, target: target, using: 'vicious_rapier')
    @battle.commit(action)
    action
  end

  it 'can' do
    expect(HelpAction.can?(@fighter, @battle)).to be true
  end

  it 'help action' do
    help_action(@fighter, @rogue)
    expect(@rogue.has_help?(@battle)).to be true
  end

  it 'help available actions' do
    @battle.set_current_turn(@fighter)
    available = @fighter.available_actions(session, @battle).map(&:to_s)
    expect(available).to include('Help')
  end

  it 'help cannot target self' do
    action = HelpAction.new(session, @fighter, :help)
    targets = @battle.valid_targets_for(@fighter, action, target_types: [:allies])
    expect(targets).not_to include(@fighter)
  end

  it 'advantage on ability check' do
    @rogue.stealth_check!(@battle)
    expect(Natural20::DieRoll.last_roll.advantage).to be false

    help_action(@fighter, @rogue)
    expect(@rogue.has_help?(@battle)).to be true

    @rogue.stealth_check!(@battle)
    expect(Natural20::DieRoll.last_roll.advantage).to be true

    # consumed on use
    @rogue.stealth_check!(@battle)
    expect(Natural20::DieRoll.last_roll.advantage).to be false
  end

  it 'advantage on attack rolls' do
    @skeleton.properties[:max_hp] = 100
    @skeleton.instance_variable_set(:@hp, 100)

    attack = rapier_attack(@fighter, @skeleton)
    item = attack.result.find { |r| %i[damage miss].include?(r[:type]) }
    expect(item[:attack_roll].advantage).to be false

    # let the rogue distract the skeleton
    help_action(@rogue, @skeleton)

    # (top up the fighter's action for the exercise; the rogue's distraction
    # survives the fighter's reset)
    @fighter.reset_turn!(@battle)
    attack = rapier_attack(@fighter, @skeleton)
    item = attack.result.find { |r| %i[damage miss].include?(r[:type]) }
    expect(item[:attack_roll].advantage).to be true

    # the distraction is used up by the attack
    @fighter.reset_turn!(@battle)
    attack = rapier_attack(@fighter, @skeleton)
    item = attack.result.find { |r| %i[damage miss].include?(r[:type]) }
    expect(item[:attack_roll].advantage).to be false
  end

  it 'distracting target does not help self attack' do
    @battle.do_distract(@fighter, @skeleton)
    advantages, disadvantages = @battle_map.send(:compute_advantages_and_disadvantages,
                                                 @battle, @fighter, @skeleton, { type: 'melee_attack', range: 5 })
    expect(advantages).not_to include(:being_helped)
    expect(disadvantages).to eq []
  end
end
