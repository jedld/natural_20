# typed: false
# Ruby port of tests/test_grappler_rules.py (engine subset; the 2024-ruleset
# and JEV leaf-description cases are python-only for now).
RSpec.describe 'Grappler rules' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(7000)
    @events = []
    Natural20::EventManager.register_event_listener([:drop_grapple],
                                                    ->(event) { @events << event })
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @controller = AiController::Standard.new
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @goblin = session.npc(:goblin)
    @battle.add(@fighter, :a, position: [1, 5], token: 'G')
    @battle.add(@goblin, :b, position: [0, 5], token: 'g', controller: @controller)
    @goblin.reset_turn!(@battle)
    @fighter.reset_turn!(@battle)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  it 'grappler released when held creature dies' do
    @fighter.grappled_by!(@goblin)
    @fighter.dead!
    expect(@goblin.grappling?).to be false
    expect(@events.length).to eq 1
    expect(@events[0][:reason]).to eq 'target died'
  end

  it 'drag penalty respects size exception' do
    @goblin.grappled_by!(@fighter)
    expect(Natural20::Grappling.drag_penalty(@fighter)).to be true
    @goblin.properties[:size] = 'tiny'
    expect(Natural20::Grappling.drag_penalty(@fighter)).to be false
    expect(Natural20::Grappling.drag_cost_multiplier(@fighter)).to eq 1
  end

  it 'drag halves movement' do
    path = [[1, 5], [2, 5]]
    free = @battle_map.compute_actual_moves(@fighter, path, @battle_map, @battle, 6)
    @goblin.grappled_by!(@fighter)
    dragging = @battle_map.compute_actual_moves(@fighter, path, @battle_map, @battle, 6)
    expect(free.budget - dragging.budget).to eq 1
  end

  it 'ai releases unconscious target' do
    @fighter.grappled_by!(@goblin)
    @fighter.take_damage!(@fighter.hp, battle: @battle)
    expect(@fighter.unconscious?).to be true

    action = @controller.move_for(@goblin, @battle)
    expect(action).to be_a(DropGrappleAction)
    action.resolve(session, @battle_map, battle: @battle, target: @fighter)
    @battle.commit(action)
    expect(@goblin.grappling?).to be false
    expect(@fighter.grappled?).to be false
    expect(@events.length).to eq 1
  end

  it 'ai keeps conscious enemy grappled' do
    @fighter.grappled_by!(@goblin)
    action = @controller.move_for(@goblin, @battle)
    expect(action).not_to be_a(DropGrappleAction)
  end

  it 'incapacitated grappler releases at turn start' do
    @goblin.grappled_by!(@fighter)
    @fighter.statuses << :paralyzed
    @battle.start
    @battle.next_turn while @battle.current_turn != @goblin
    @battle.start_turn
    expect(@goblin.grappled?).to be false
  end

  it 'out of reach grapple ends' do
    @goblin.grappled_by!(@fighter)
    @battle_map.move_to(@goblin, 7, 1, @battle)
    @battle.start
    @battle.next_turn while @battle.current_turn != @fighter
    @battle.start_turn
    expect(@fighter.grappling?).to be false
  end

  it 'status text tells ai about halved speed' do
    @goblin.grappled_by!(@fighter)
    txt = Natural20::Grappling.grapple_status_text(@fighter)
    expect(txt).to include 'grappling'
    expect(txt).to include 'speed halved'
    expect(Natural20::Grappling.grapple_status_text(@goblin)).to include 'grappled by'
  end
end
