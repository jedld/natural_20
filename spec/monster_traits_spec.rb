# typed: false
# Ruby port of the Legendary Resistance / Regeneration suites from
# tests/test_monster_traits.py in the python engine.
RSpec.describe Natural20::MonsterTraits do
  let(:session) { Natural20::Session.new }

  def dummy_effect(level, target = nil)
    effect = OpenStruct.new(name: "effect_#{level}")
    effect.properties = { level: level }
    effect.action = OpenStruct.new(target: target)
    effect
  end

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
    srand(4321)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @battle = Natural20::Battle.new(session, @battle_map)
    @pc = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @battle.add(@pc, :a, position: :spawn_point_1, token: 'G')
    @vampire = session.npc(:vampire_lord)
    @battle.add(@vampire, :b, position: :spawn_point_2, token: 'V')
    @battle.start
    @vampire.reset_turn!(@battle)
    @pc.reset_turn!(@battle)
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  describe 'Legendary Resistance' do
    it 'failed save becomes success' do
      Natural20::DieRoll.fudge(1)
      roll = @vampire.saving_throw!(:strength, battle: @battle, dc: 25)
      expect(roll.result).to be >= 25
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 2
    end

    it 'save without dc does not spend a use' do
      Natural20::DieRoll.fudge(1)
      @vampire.saving_throw!(:strength, battle: @battle)
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 3
    end

    it 'uses run out and reset on long rest' do
      @vampire.attributes[:legendary_resistance_used] = 3
      Natural20::DieRoll.fudge(1)
      roll = @vampire.saving_throw!(:strength, battle: @battle, dc: 25)
      expect(roll.result).to be < 25
      @vampire.long_rest!
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 3
    end
  end

  describe 'Legendary Resistance concentration policy' do
    def check(effect)
      Natural20::DieRoll.fudge(1)
      @vampire.saving_throw!(:constitution, battle: @battle, dc: 10, concentration: effect)
    end

    it 'minor spell is not worth a use' do
      expect(check(dummy_effect(1, @pc)).result).to be < 10
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 3
    end

    it 'major spell on an enemy is protected' do
      expect(check(dummy_effect(4, @pc)).result).to be >= 10
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 2
    end

    it 'last use is kept for real saves' do
      @vampire.attributes[:legendary_resistance_used] = 2
      expect(check(dummy_effect(4, @pc)).result).to be < 10
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 1
    end

    it 'only one concentration rescue per round' do
      expect(check(dummy_effect(4, @pc)).result).to be >= 10
      expect(check(dummy_effect(4, @pc)).result).to be < 10
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 2
      @battle.round += 1
      expect(check(dummy_effect(4, @pc)).result).to be >= 10
    end

    it 'self buff is not protected' do
      check(dummy_effect(4, @vampire))
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 3
    end

    it 'yaml policy always' do
      @vampire.properties[:legendary_resistance_policy] = { concentration: 'always' }
      expect(check(dummy_effect(1, @pc)).result).to be >= 10
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 2
    end

    it 'damage concentration check uses policy' do
      effect = dummy_effect(1, @pc)
      @battle.start_concentration(@vampire, effect)
      Natural20::DieRoll.fudge(1)
      @vampire.take_damage!(4, battle: @battle)
      expect(described_class.legendary_resistance_remaining(@vampire)).to eq 3
      expect(@vampire.concentration).to be_nil
    end
  end

  describe 'Regeneration' do
    it 'regains hit points at start of turn' do
      @vampire.instance_variable_set(:@hp, 100)
      expect(described_class.apply_regeneration(@vampire, @battle)).to eq 20
      expect(@vampire.hp).to eq 120
    end

    it 'radiant damage suppresses next regeneration only' do
      @vampire.instance_variable_set(:@hp, 100)
      @vampire.take_damage!(10, battle: @battle, damage_type: 'radiant')
      expect(described_class.apply_regeneration(@vampire, @battle)).to eq 0
      expect(described_class.apply_regeneration(@vampire, @battle)).to eq 20
    end

    it 'sunlight blocks regeneration' do
      @vampire.instance_variable_set(:@hp, 100)
      @vampire.statuses.add(:in_sunlight)
      expect(described_class.apply_regeneration(@vampire, @battle)).to eq 0
    end

    it 'start_turn triggers regeneration' do
      @vampire.instance_variable_set(:@hp, 100)
      @battle.set_current_turn(@vampire)
      @battle.start_turn
      expect(@vampire.hp).to eq 120
    end

    it 'regeneration reaches the session events' do
      events = []
      Natural20::EventManager.register_event_listener([:regeneration, :regeneration_blocked],
                                                      ->(event) { events << event })

      @vampire.instance_variable_set(:@hp, 100)
      @battle.set_current_turn(@vampire)
      @battle.start_turn
      @vampire.take_damage!(10, battle: @battle, damage_type: 'radiant')
      described_class.apply_regeneration(@vampire, @battle)

      expect(events.map { |e| e[:event] }).to eq [:regeneration, :regeneration_blocked]
      expect(events[0][:value]).to eq 20
      expect(events[1][:reason]).to eq 'took radiant damage'
    end
  end

  describe 'Undead Fortitude' do
    it 'drops to 1 hp instead of 0, once per rest' do
      zombie = session.npc(:sunken_zombie)
      @battle.add(zombie, :b, position: [4, 3], token: 'Z')
      zombie.instance_variable_set(:@hp, 5)
      zombie.take_damage!(40, battle: @battle, damage_type: 'slashing')
      expect(zombie.hp).to eq 1
      expect(zombie.dead?).to be false
      zombie.take_damage!(40, battle: @battle, damage_type: 'slashing')
      expect(zombie.dead?).to be true
    end
  end

  describe 'Magic Resistance' do
    it 'gives advantage on saves against magical effects (dc given)' do
      rolls = nil
      allow(Natural20::DieRoll).to receive(:roll).and_wrap_original do |m, *args, **opts|
        rolls = opts
        m.call(*args, **opts)
      end
      @vampire.saving_throw!(:wisdom, battle: @battle, dc: 13)
      expect(rolls[:advantage]).to be true
    end
  end

  describe 'Misty Escape' do
    it 'turns to mist instead of dying' do
      @vampire.take_damage!(400, battle: @battle, damage_type: 'slashing')
      expect(@vampire.dead?).to be false
      expect(described_class.in_mist_form?(@vampire)).to be true
      expect(@battle.entity_state_for(@vampire)).to be_nil
      expect(@battle_map.entity_or_object_pos(@vampire)).to be_nil

      session.increment_game_time!(3600)
      described_class.tick_misty_escape(@vampire, session.game_time)
      expect(@vampire.hp).to eq 1
      expect(described_class.in_mist_form?(@vampire)).to be false
    end

    it 'is destroyed in sunlight' do
      @vampire.statuses.add(:in_sunlight)
      @vampire.take_damage!(400, battle: @battle, damage_type: 'slashing')
      expect(@vampire.dead?).to be true
    end
  end

  describe 'Vampire attacks' do
    def npc_action(name)
      @vampire.npc_actions.detect { |a| a[:name] == name.to_s }
    end

    def attack(name, target: nil, grapple_instead: false, d20: 15)
      action = AttackAction.new(session, @vampire, :attack)
      action.npc_action = npc_action(name)
      action.target = target || @pc
      action.grapple_instead = grapple_instead
      Natural20::DieRoll.fudge(d20) unless d20.nil?
      @battle.action!(action)
      @battle.commit(action)
      action
    end

    it 'multiattack combo narrows follow-ups' do
      state = @battle.entity_state_for(@vampire)
      expect(state[:multiattack][1].sort).to eq %w[bite unarmed_strike unarmed_strike2]

      attack(:unarmed_strike)
      expect(state[:multiattack][1].sort).to eq %w[bite unarmed_strike2]

      @pc.grappled_by!(@vampire)
      attack(:bite)
      expect(state[:multiattack].values).to all be_empty
      expect(AttackAction.can?(@vampire, @battle, npc_action: npc_action(:unarmed_strike2))).to be false
    end

    it 'additional damage rider' do
      hp_before = @pc.hp
      action = attack(:unarmed_strike2)
      riders = action.result.select { |r| r[:type] == :additional_damage }
      expect(riders.length).to eq 1
      expect(riders[0][:damage_type]).to eq 'necrotic'
      expect(@pc.hp).to be < hp_before
    end

    it 'grapple instead of primary damage' do
      action = attack(:unarmed_strike, grapple_instead: true)
      expect(@pc.grappled?).to be true
      expect(@pc.attributes[:grapple_escape_dcs][@vampire.entity_uid]).to eq 18
      damage_item = action.result.find { |r| r[:type] == :damage }
      expect(damage_item[:damage].result).to eq 0
    end

    it 'bite requires grappled or willing target' do
      bite = AttackAction.new(session, @vampire, :attack)
      bite.npc_action = npc_action(:bite)
      bite.validate(@battle_map, target: @pc, battle: @battle)
      expect(bite.errors).to include I18n.t('validation.attack.target_condition')

      @pc.grappled_by!(@vampire)
      bite.validate(@battle_map, target: @pc, battle: @battle)
      expect(bite.errors).to eq []
    end

    it 'bite drains hit point maximum and heals' do
      @pc.grappled_by!(@vampire)
      @vampire.hp = 100
      max_before = @pc.max_hp
      attack(:bite)
      drained = max_before - @pc.max_hp
      expect(drained).to be > 0
      expect(@vampire.hp).to eq 100 + drained
      @pc.long_rest!
      expect(@pc.max_hp).to eq max_before
    end

    it 'charm then repeat save when harmed' do
      Natural20::DieRoll.fudge(1)
      attack(:charm, d20: nil)
      expect(described_class.is_charmed_by?(@pc, @vampire)).to be true
      expect(@pc.statuses).to include(:charmed)

      strike = AttackAction.new(session, @pc, :attack)
      strike.using = 'longsword'
      strike.validate(@battle_map, target: @vampire, battle: @battle)
      expect(strike.errors).to include I18n.t('validation.attack.charmed_by_target')

      Natural20::DieRoll.fudge(20)
      @pc.take_damage!(1, battle: @battle, damage_type: 'slashing', item: { source: @vampire })
      expect(described_class.is_charmed_by?(@pc, @vampire)).to be false
      expect(@pc.statuses).not_to include(:charmed)
    end

    it 'charmed target is a willing bite target' do
      Natural20::DieRoll.fudge(1)
      attack(:charm, d20: nil)
      bite = AttackAction.new(session, @vampire, :attack)
      bite.npc_action = npc_action(:bite)
      bite.validate(@battle_map, target: @pc, battle: @battle)
      expect(bite.errors).to eq []
    end
  end
end
