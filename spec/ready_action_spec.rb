# typed: false
# Ruby port of the engine-level cases from tests/test_ready_action.py
# (webapp/LLM resolvers and battle serialization cases excluded).
RSpec.describe 'Ready (Hold) action' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    srand(7000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @battle = Natural20::Battle.new(session, @battle_map)
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @goblin = session.npc(:goblin, { name: 'g' })
    @battle.add(@fighter, :a, position: [0, 0], token: 'F')
    @battle.add(@goblin, :b, position: [0, 5], token: 'g')
    @fighter.reset_turn!(@battle)
    @goblin.reset_turn!(@battle)
    @battle.start
  end

  def declare_ready(trigger: nil, action_spec: nil)
    opts = {
      description: 'if a goblin steps next to me, attack',
      trigger: trigger || { 'event' => 'movement', 'condition' => 'adjacent_to_self',
                            'subject_filter' => 'enemies' },
      action_spec: action_spec || { 'kind' => 'attack', 'weapon': 'vicious_rapier' }
    }
    ready = ReadyAction.new(session, @fighter, :ready, opts)
    ready.resolve(session, @battle_map, battle: @battle)
    @battle.commit(ready)
    ready
  end

  describe 'state helpers' do
    it 'normalize trigger defaults' do
      trig = Natural20::ReadyActionState.normalize_trigger(nil)
      expect(trig['event']).to eq 'movement'
      expect(trig['condition']).to eq 'always'
      expect(trig['subject_filter']).to eq 'enemies'
      expect(trig['range_ft']).to eq 5
    end

    it 'normalize trigger unknown event falls back' do
      trig = Natural20::ReadyActionState.normalize_trigger('event' => 'nuclear_strike',
                                                          'subject_filter' => 'space')
      expect(trig['event']).to eq 'movement'
      expect(trig['subject_filter']).to eq 'enemies'
    end

    it 'normalize action spec attack' do
      spec = Natural20::ReadyActionState.normalize_action_spec('kind' => 'attack', 'weapon' => 'longsword')
      expect(spec['kind']).to eq 'attack'
      expect(spec['weapon']).to eq 'longsword'
    end

    it 'normalize action spec use_item' do
      spec = Natural20::ReadyActionState.normalize_action_spec('kind' => 'use_item', 'item' => 'healing_potion',
                                                              'target' => 'ally-uid-1')
      expect(spec['kind']).to eq 'use_item'
      expect(spec['item']).to eq 'healing_potion'
      expect(spec['target_uid']).to eq 'ally-uid-1'
    end

    it 'state round trip' do
      state = Natural20::ReadyActionState.new(
        entity_uid: 'u1', description: 'if goblin nears me, swing',
        trigger: { 'event' => 'movement', 'condition' => 'adjacent_to_self',
                   'subject_filter' => 'enemies', 'subject_uids' => [], 'range_ft' => 5,
                   'description' => '' },
        action_spec: { 'kind' => 'attack', 'weapon' => 'vicious_rapier',
                       'description' => '', 'target_uid' => nil },
        declared_round: 2
      )
      restored = Natural20::ReadyActionState.new(**state.to_h)
      expect(restored).to eq state
    end
  end

  describe 'in battle' do
    it 'declare consumes action and registers state' do
      actions_before = @fighter.total_actions(@battle)
      expect(actions_before).to be > 0
      declare_ready
      expect(@fighter.total_actions(@battle)).to eq actions_before - 1
      state = @battle.ready_action_for(@fighter)
      expect(state).not_to be_nil
      expect(state.trigger['event']).to eq 'movement'
      expect(state.action_spec['kind']).to eq 'attack'
    end

    it 'can requires action and reaction' do
      expect(ReadyAction.can?(@fighter, @battle)).to be true
      @battle.consume(@fighter, :reaction)
      expect(ReadyAction.can?(@fighter, @battle)).to be false
    end

    it 'movement trigger fires attack and consumes reaction' do
      declare_ready
      fired = {}
      @battle.set_ready_action_resolver(lambda { |state, event_name, payload, _battle, _owner|
        fired['state'] = state
        fired['event'] = event_name
        fired['source'] = payload[:source]
        nil
      })

      @battle_map.move_to(@goblin, 1, 0, @battle)
      @battle.trigger_event!(:movement, @goblin, { move_path: [[0, 5], [1, 0]] })

      expect(fired).to have_key('state')
      expect(fired['source']).to equal(@goblin)
      expect(@battle.ready_action_for(@fighter)).to be_nil
    end

    it 'default resolver executes attack as reaction' do
      @battle_map.move_to(@goblin, 1, 0, @battle)
      declare_ready
      reactions_before = @fighter.total_reactions(@battle)
      expect(reactions_before).to be >= 1

      srand(1337)
      @battle.trigger_event!(:movement, @goblin, { move_path: [[1, 0]] })

      expect(@fighter.total_reactions(@battle)).to eq reactions_before - 1
      expect(@battle.ready_action_for(@fighter)).to be_nil
    end

    it 'subject filter enemies skips allies' do
      ally = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))
      @battle.add(ally, :a, position: [2, 2], token: 'M')
      ally.reset_turn!(@battle)
      declare_ready(trigger: { 'event' => 'movement', 'condition' => 'adjacent_to_self',
                                'subject_filter' => 'enemies' })
      called = []
      @battle.set_ready_action_resolver(lambda { |*args| called << args; nil })

      @battle_map.move_to(ally, 1, 1, @battle)
      @battle.trigger_event!(:movement, ally, { move_path: [[1, 1]] })

      expect(called).to eq []
      expect(@battle.ready_action_for(@fighter)).not_to be_nil
    end

    it 'start of owner turn clears ready' do
      declare_ready
      expect(@battle.ready_action_for(@fighter)).not_to be_nil
      @battle.current_turn_index = @battle.combat_order.index(@fighter)
      @battle.start_turn
      expect(@battle.ready_action_for(@fighter)).to be_nil
    end
  end
end
