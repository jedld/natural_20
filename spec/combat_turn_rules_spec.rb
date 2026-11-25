# typed: false
# Ruby port of tests/test_combat_turn_rules.py from the python engine
# (the NPC cantrip-level case is python-only for now).
RSpec.describe 'Combat turn rules' do
  let(:session) { Natural20::Session.new }

  # handler that kills the creature at the start of its own turn
  class LethalStartOfTurn
    attr_reader :fired

    def initialize
      @fired = []
    end

    def start_of_turn(entity, opts = {})
      @fired << entity
      entity.dead!
    end
  end

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(4321)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  def add_pc(pos)
    pc = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @battle.add(pc, :a, position: pos, add_to_initiative: true)
    pc.reset_turn!(@battle)
    pc
  end

  def add_brute(pos)
    brute = session.npc(:legendary_brute)
    @battle.add(brute, :b, position: pos, add_to_initiative: true)
    brute.reset_turn!(@battle)
    brute
  end

  def knock_out(pc)
    pc.take_damage!(pc.hp, battle: @battle)
    expect(pc.unconscious?).to be true
  end

  def claw(brute, target, natural: 10)
    Natural20::DieRoll.fudge(natural)
    action = @battle.action(brute, :attack, target: target, using: 'claw')
    @battle.commit(action)
    action
  end

  it 'dead combatants have no turn' do
    pc1 = add_pc([5, 3])
    pc2 = add_pc([5, 4])
    brute = add_brute([5, 5])
    @battle.start
    @battle.combat_order = [pc1, pc2, brute]
    pc2.dead!

    @battle.set_current_turn(pc2)
    expect(@battle.skip_dead_turns).to equal(brute)

    @battle.set_current_turn(pc1)
    expect(@battle.skip_dead_turns).to equal(pc1)
  end

  it 'end of turn event fires once per turn' do
    pc = add_pc([5, 3])
    add_brute([5, 5])
    @battle.start
    @battle.set_current_turn(pc)

    spy = Class.new do
      attr_reader :fired

      def initialize
        @fired = []
      end

      def on_end(_battle, _source, opts)
        @fired << opts[:target]
      end
    end.new
    @battle.add_battlefield_event_listener(:end_of_round, spy, :on_end)

    @battle.end_turn
    @battle.next_turn
    expect(spy.fired).to eq [pc]

    # Engine loops that skip end_turn still get the event from next_turn.
    spy.fired.clear
    current = @battle.current_turn
    @battle.next_turn
    expect(spy.fired).to eq [current]
  end

  it 'melee hit on unconscious target is critical' do
    pc = add_pc([5, 4])
    brute = add_brute([5, 5])
    @battle.start
    knock_out(pc)

    claw(brute, pc, natural: 10)

    # Crit = two failures; the necrotic rider is the same hit, so no third.
    expect(pc.dead?).to be false
    expect(pc.death_fails).to eq 2
  end

  it 'damage rider does not add a death save failure' do
    pc = add_pc([5, 4])
    brute = add_brute([5, 5])
    @battle.start

    pc.take_damage!(pc.hp - 1, battle: @battle)
    claw(brute, pc)
    # The slashing part drops the PC; its necrotic rider belongs to the same
    # hit, so it is not damage "while at 0 HP".
    expect(pc.unconscious?).to be true
    expect(pc.death_fails).to eq 0
  end

  it 'massive damage counts rider overflow' do
    pc = add_pc([5, 4])
    brute = add_brute([5, 5])
    @battle.start

    max_hp = pc.max_hp
    pc.take_damage!(pc.hp - 1, battle: @battle)
    Natural20::DieRoll.fudge(10)
    npc_action = { name: 'claw', type: 'melee_attack', range: 5, targets: 1, attack: 30,
                   damage: 2, damage_die: (max_hp / 2 + 1).to_s, damage_type: 'slashing',
                   additional_damage: [{ damage_die: (max_hp / 2 + 1).to_s, damage_type: 'necrotic' }] }
    action = @battle.action(brute, :attack, target: pc, npc_action: npc_action)
    @battle.commit(action)

    # Each part alone leaves less than max HP of overflow; together they kill.
    expect(pc.dead?).to be true
  end

  it 'start of turn death skips action phase' do
    pc1 = add_pc([5, 3])
    pc2 = add_pc([5, 4])
    brute = add_brute([5, 5])
    @battle.start
    @battle.combat_order = [pc1, pc2, brute]
    @battle.set_current_turn(pc1)

    hook = LethalStartOfTurn.new
    pc1.register_event_hook(:start_of_turn, hook, :start_of_turn)
    called = []

    @battle.while_active(0) do |entity|
      called << entity
      false
    end

    expect(hook.fired).to eq [pc1]
    expect(pc1.dead?).to be true
    expect(called).to eq [pc2, brute]
  end
end
