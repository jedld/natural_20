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
      @vampire.instance_variable_set(:@hp, 5)
      @vampire.take_damage!(40, battle: @battle, damage_type: 'slashing')
      expect(@vampire.hp).to eq 1
      expect(@vampire.dead?).to be false
      @vampire.take_damage!(40, battle: @battle, damage_type: 'slashing')
      expect(@vampire.dead?).to be true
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
end
